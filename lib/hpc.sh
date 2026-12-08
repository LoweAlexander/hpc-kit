# shellcheck shell=bash
# hpc-kit shell helpers. Source from a job script or a login-node script:
#     source ~/hpc-kit/lib/hpc.sh
# Functions: hpc_start, hpc_require_py, hpc_submit, hpc_finish. See README.md.

export HPC_KIT_DIR; HPC_KIT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
HPC_KIT_STATE=${HPC_KIT_STATE:-$HOME/.hpc-kit}            # config, node-check results and exclude lists (outside the repo)
# shellcheck source=/dev/null
[ -f "$HPC_KIT_STATE/config" ] && source "$HPC_KIT_STATE/config"   # written by setup.sh
HPC_CONDA_MODULE=${HPC_CONDA_MODULE:-conda/python3}        # module providing conda, loaded when an environment is named
HPC_DEFAULT_PARTITION=${HPC_DEFAULT_PARTITION:-batch}
HPC_PACK_MAX_MB=${HPC_PACK_MAX_MB:-500}                   # collect.sh splits packs larger than this
HPC_KIT_PYTHON=${HPC_KIT_PYTHON:-}                        # Python with numpy for the node check (blank: the conda module's)

_hpc_secs() {   # SLURM time (MM:SS, HH:MM:SS, D-HH:MM:SS) -> seconds; empty if unlimited/unknown
    local t=$1 d=0 h=0 m=0 s=0
    [[ $t =~ ^[0-9] ]] || return 0
    [[ $t == *-* ]] && { d=${t%%-*}; t=${t#*-}; }
    IFS=: read -r -a p <<< "$t"
    case ${#p[@]} in 1) m=${p[0]} ;; 2) m=${p[0]}; s=${p[1]} ;; 3) h=${p[0]}; m=${p[1]}; s=${p[2]} ;; esac
    echo $(( 10#$d * 86400 + 10#$h * 3600 + 10#$m * 60 + 10#$s ))
}

# hpc_start [-e conda_env] [-m module]...   Call first in a job script.
#   cd to the submit directory, create data/ and logs/, load modules, activate the environment, run without a display,
#   unbuffered Python output, write a header (job, nodes, resources, start) and, on exit, a footer plus a line in
#   logs/jobtimes.csv. Exports HPC_JOB_END (epoch seconds when the time limit is reached).
hpc_start() {
    local env="" mods=() o
    OPTIND=1
    while getopts "e:m:" o; do
        case $o in e) env=$OPTARG ;; m) mods+=("$OPTARG") ;; *) echo "hpc_start: usage [-e env] [-m module]..." >&2; exit 2 ;; esac
    done
    cd "${SLURM_SUBMIT_DIR:-.}" || exit 1
    mkdir -p data logs
    export PYTHONUNBUFFERED=1 NEURON_MODULE_OPTIONS=-nogui
    unset DISPLAY
    [ -n "$env" ] && module load "$HPC_CONDA_MODULE"
    local m; for m in "${mods[@]}"; do module load "$m" || { echo "hpc_start: module load $m failed" >&2; exit 1; }; done
    if [ -n "$env" ]; then
        source activate "$env" 2>/dev/null || conda activate "$env" || { echo "hpc_start: cannot activate $env" >&2; exit 1; }
    fi
    HPC_JOB_START=$(date +%s); export HPC_JOB_START
    local lim; lim=$(squeue -h -j "${SLURM_JOB_ID:-0}" -o %l 2>/dev/null)
    lim=$(_hpc_secs "$lim"); [ -n "$lim" ] && export HPC_JOB_END=$(( HPC_JOB_START + lim ))
    echo "== job ${SLURM_JOB_ID:-local}${SLURM_ARRAY_TASK_ID:+ task $SLURM_ARRAY_TASK_ID} (${SLURM_JOB_NAME:-}) on ${SLURM_JOB_NODELIST:-$(hostname)}," \
         "partition ${SLURM_JOB_PARTITION:-?}, tasks ${SLURM_NTASKS:-1} x cpus ${SLURM_CPUS_PER_TASK:-1}, limit ${lim:-?} s, start $(date '+%F %T')"
    [ -n "$env" ] && echo "== env $env: $(command -v python 2>/dev/null)"
    trap _hpc_footer EXIT
}

_hpc_footer() {
    local rc=$? end; end=$(date +%s)
    local el=$(( end - ${HPC_JOB_START:-$end} ))
    echo "== end $(date '+%F %T'), elapsed ${el} s, exit $rc"
    local f=logs/jobtimes.csv
    [ -f "$f" ] || echo "job_id,job_name,nodes,partition,start,elapsed_s,exit" >> "$f"
    printf '%s,%s,%s,%s,%s,%s,%s\n' "${SLURM_JOB_ID:-local}${SLURM_ARRAY_TASK_ID:+_$SLURM_ARRAY_TASK_ID}" "${SLURM_JOB_NAME:-}" \
        "${SLURM_JOB_NODELIST:-$(hostname)}" "${SLURM_JOB_PARTITION:-}" "$(date -d @"${HPC_JOB_START:-$end}" '+%F %T')" "$el" "$rc" >> "$f"
}

# hpc_require_py module...   Stop the job at once if a Python module does not import (prints which python was used).
hpc_require_py() {
    local m; for m in "$@"; do
        python -c "import $m" 2>/dev/null || { echo "hpc_require_py: '$m' not importable on $(hostname) with $(command -v python)" >&2; exit 1; }
    done
}

# hpc_submit [sbatch options] script [script args]   Prints the job id.
#   Submits as if from the base environment (an active conda env would otherwise follow the job in), refuses a script
#   with Windows line endings, creates data/ and logs/, and adds the node-check exclude list for the job's partition
#   unless the options already name nodes (--exclude/-x/--nodelist/-w).
hpc_submit() {
    local a script="" part="" named=""
    for a in "$@"; do [ -z "$script" ] && [ -f "$a" ] && script=$a; done
    [ -n "$script" ] || { echo "hpc_submit: no script file in: $*" >&2; return 1; }
    if grep -q $'\r' "$script"; then
        echo "hpc_submit: $script has Windows line endings; fix with: sed -i 's/\r\$//' $script" >&2; return 1
    fi
    local prev=""
    for a in "$@"; do
        [ "$a" = "$script" ] && break
        case $a in --partition=*) part=${a#*=} ;; --exclude*|-x*|--nodelist*|-w*) named=1 ;; esac
        [ "$prev" = "-p" ] && part=$a
        prev=$a
    done
    [ -z "$part" ] && part=$(sed -nE 's/^#SBATCH[[:space:]]+(-p[[:space:]]*|--partition[=[:space:]]+)([^[:space:]]+).*/\2/p' "$script" | head -1)
    part=${part:-$HPC_DEFAULT_PARTITION}
    local ex=() f="$HPC_KIT_STATE/exclude_${part}.txt"
    if [ -z "$named" ] && [ -f "$f" ]; then
        local nodes; nodes=$(grep -v '^#' "$f" | tr -s '\n' ',' | sed 's/^,//; s/,$//')
        [ -n "$nodes" ] && ex=(--exclude="$nodes")
    fi
    mkdir -p data logs
    local out
    out=$( (conda deactivate 2>/dev/null || source deactivate 2>/dev/null; sbatch --parsable "${ex[@]}" "$@") ) || return 1
    echo "${out%%;*}"
}

# hpc_finish rc [successor_id]   For self-chaining jobs. Exit-code contract of the work step:
#   0 = more to do (keep the queued successor), 3 = finished (cancel it, job succeeds), other = error (cancel it, job fails).
hpc_finish() {
    local rc=$1 next=${2:-}
    [ "$rc" -eq 0 ] && return 0
    [ -n "$next" ] && scancel "$next"
    [ "$rc" -eq 3 ] && { echo "== finished: successor ${next:-none} cancelled"; exit 0; }
    echo "== work step failed (exit $rc): successor ${next:-none} cancelled" >&2; exit 1
}
