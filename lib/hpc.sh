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
HPC_MAX_JOBS=${HPC_MAX_JOBS:-20}                          # most jobs (queued + running) per project folder
HPC_PROBE_MEM=${HPC_PROBE_MEM:-1G}                        # memory requested by each node-check probe
HPC_NO_USER_SITE=${HPC_NO_USER_SITE:-0}                   # 1: jobs ignore packages installed with pip --user (~/.local)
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
        if [[ $(command -v python) != "$CONDA_PREFIX"/* ]] && [ -x "$CONDA_PREFIX/bin/python" ]; then
            export PATH="$CONDA_PREFIX/bin:$PATH"; hash -r           # activation left another python first
        fi
        case $(command -v python) in "$CONDA_PREFIX"/*) ;;
            *) echo "hpc_start: WARNING: python is $(command -v python), not from $env ($CONDA_PREFIX); is Python installed in $env?" >&2 ;;
        esac
    fi
    [ "$HPC_NO_USER_SITE" = 1 ] && export PYTHONNOUSERSITE=1
    HPC_JOB_START=$(date +%s); export HPC_JOB_START
    local lim; lim=$(squeue -h -j "${SLURM_JOB_ID:-0}" -o %l 2>/dev/null)
    lim=$(_hpc_secs "$lim"); [ -n "$lim" ] && export HPC_JOB_END=$(( HPC_JOB_START + lim ))
    echo "== job ${SLURM_JOB_ID:-local}${SLURM_ARRAY_TASK_ID:+ task $SLURM_ARRAY_TASK_ID} (${SLURM_JOB_NAME:-}) on ${SLURM_JOB_NODELIST:-$(hostname)}," \
         "partition ${SLURM_JOB_PARTITION:-?}, tasks ${SLURM_NTASKS:-1} x cpus ${SLURM_CPUS_PER_TASK:-1}, limit ${lim:-?} s, start $(date '+%F %T')"
    [ -n "$env" ] && echo "== env $env: $(command -v python 2>/dev/null)"
    trap _hpc_footer EXIT
    trap 'exit 143' TERM                       # time limit: still write the footer (and continue a lane)
}

_hpc_footer() {
    local rc=$? end; end=$(date +%s)
    local el=$(( end - ${HPC_JOB_START:-$end} ))
    echo "== end $(date '+%F %T'), elapsed ${el} s, exit $rc"
    local f=logs/jobtimes.csv
    [ -f "$f" ] || echo "job_id,job_name,nodes,partition,start,elapsed_s,exit" >> "$f"
    printf '%s,%s,%s,%s,%s,%s,%s\n' "${SLURM_JOB_ID:-local}${SLURM_ARRAY_TASK_ID:+_$SLURM_ARRAY_TASK_ID}" "${SLURM_JOB_NAME:-}" \
        "${SLURM_JOB_NODELIST:-$(hostname)}" "${SLURM_JOB_PARTITION:-}" "$(date -d @"${HPC_JOB_START:-$end}" '+%F %T')" "$el" "$rc" >> "$f"
    [ -n "${HPC_LANE_DIR:-}" ] && hpc_lane_next "$HPC_LANE_DIR"
}

_hpc_lock() {   # hold a lock folder (a stale one is broken after 2 minutes)
    local t=0
    until mkdir "$1" 2>/dev/null; do sleep 1; t=$(( t + 1 )); [ $t -ge 120 ] && { rmdir "$1" 2>/dev/null; t=0; }; done
}

_hpc_claim() {   # claim an unclaimed item of a lanes.sh list: the first, or the one chosen by the list's pick command
    local d=$1 i n; n=$(wc -l < "$d/items")
    _hpc_lock "$d/claim.lock"
    i=$(awk -v cf="$d/claimed" 'BEGIN { while ((getline l < cf) > 0) c[l] } !((NR - 1) in c) { print NR - 1, $0 }' "$d/items" |
        if [ -s "$d/pick" ]; then bash -c "$(cat "$d/pick")"; else head -1 | cut -d' ' -f1; fi)
    i=${i:-$n}
    [ "$i" -lt "$n" ] && echo "$i" >> "$d/claimed"
    rmdir "$d/claim.lock"
    echo "$i"
}

# hpc_lane_release lane_dir item   Put a claimed item back on the list (its job was cancelled before it started).
hpc_lane_release() {
    _hpc_lock "$1/claim.lock"
    grep -vx "$2" "$1/claimed" > "$1/claimed.tmp"; mv "$1/claimed.tmp" "$1/claimed"
    rmdir "$1/claim.lock"
}

# hpc_lane_next lane_dir   Queue an unclaimed item of a lanes.sh work list (used by lanes.sh, and by hpc_start's exit
#   step in each item's job), so every lane stays busy until the list is empty. A lane with nothing left ends; when the
#   last lane ends the --then job (if any) is submitted once.
hpc_lane_next() {
    local d=$1 i n
    [ -e "$d/stop" ] && return 0                                  # lanes.sh --stop: queue nothing more
    n=$(wc -l < "$d/items"); i=$(_hpc_claim "$d")
    if [ "$i" -ge "$n" ]; then
        mktemp "$d/ended_XXXXXX" > /dev/null
        if [ "$(find "$d" -maxdepth 1 -name 'ended_*' | wc -l)" -ge "$(cat "$d/lanes")" ] && mkdir "$d/then.lock" 2>/dev/null; then
            echo "== all $n items run"
            local nxt; nxt=$(cat "$d/then")
            [ -n "$nxt" ] && echo "== then: job $(HPC_NO_CAP=1 HPC_LANE_DIR='' hpc_submit "$nxt")" | tee -a "$d/submitted"
        fi
        return 0
    fi
    local line opts=() args=() id
    line=$(sed -n "$(( i + 1 ))p" "$d/items")
    mapfile -t opts < "$d/opts"
    [ -s "$d/itemopt" ] && opts+=("$(sed "s/{}/${line%% *}/g" "$d/itemopt")")
    read -r -a args <<< "$line"
    id=$(export HPC_LANE_DIR="$d" HPC_ITEM="$i" HPC_NO_CAP=1; hpc_submit "${opts[@]}" "$(cat "$d/script")" "${args[@]}") || return 1
    echo "$i $id $line" >> "$d/submitted"
    echo "queued item $(( i + 1 ))/$n ($line): job $id"
}

# hpc_require_py module...   Stop the job at once if a Python module does not import (prints which python was used).
hpc_require_py() {
    local m; for m in "$@"; do
        local err; err=$(python -c "import $m" 2>&1) || {
            echo "hpc_require_py: '$m' not importable on $(hostname) with $(command -v python):" >&2
            echo "$err" | tail -3 >&2; exit 1; }
    done
}

_hpc_ntasks() {   # number of tasks in an --array spec (1 if none), e.g. 0-53, 1,3,5, 0-99:10, 0-9%2
    local spec=${1%%%*} n=0 r a b st
    [ -z "$spec" ] && { echo 1; return; }
    IFS=, read -r -a rs <<< "$spec"
    for r in "${rs[@]}"; do
        st=1; [[ $r == *:* ]] && { st=${r#*:}; r=${r%%:*}; }
        if [[ $r == *-* ]]; then a=${r%-*}; b=${r#*-}; n=$(( n + (b - a) / st + 1 )); else n=$(( n + 1 )); fi
    done
    echo "$n"
}

# hpc_jobs   Jobs (queued + running, array tasks counted) submitted from this folder.
hpc_jobs() {   # SLURM may report the physical path (e.g. /home linked elsewhere): match either form
    squeue -h -r -u "$USER" -o %Z 2>/dev/null | grep -cxF -e "$PWD" -e "$(pwd -P)"
}

# hpc_submit [sbatch options] script [script args]   Prints the job id.
#   Submits as if from the base environment (an active conda env would otherwise follow the job in), refuses a script
#   with Windows line endings, creates data/ and logs/, and adds the node-check exclude list for the job's partition
#   unless the options already name nodes (--exclude/-x/--nodelist/-w). Refuses if this folder would have more than
#   HPC_MAX_JOBS jobs in the queue (use lanes.sh for long work lists).
hpc_submit() {
    local a script="" part="" named="" arr=""
    for a in "$@"; do [ -z "$script" ] && [ -f "$a" ] && script=$a; done
    [ -n "$script" ] || { echo "hpc_submit: no script file in: $*" >&2; return 1; }
    if grep -q $'\r' "$script"; then
        echo "hpc_submit: $script has Windows line endings; fix with: sed -i 's/\r\$//' $script" >&2; return 1
    fi
    local prev=""
    for a in "$@"; do
        [ "$a" = "$script" ] && break
        case $a in --partition=*) part=${a#*=} ;; --array=*) arr=${a#*=} ;; --exclude*|-x*|--nodelist*|-w*) named=1 ;; esac
        [ "$prev" = "-p" ] && part=$a
        [ "$prev" = "--array" ] || [ "$prev" = "-a" ] && arr=$a
        prev=$a
    done
    [ -z "$part" ] && part=$(sed -nE 's/^#SBATCH[[:space:]]+(-p[[:space:]]*|--partition[=[:space:]]+)([^[:space:]]+).*/\2/p' "$script" | head -1)
    part=${part:-$HPC_DEFAULT_PARTITION}
    [ -z "$arr" ] && arr=$(sed -nE 's/^#SBATCH[[:space:]]+(-a[[:space:]]*|--array[=[:space:]]+)([^[:space:]]+).*/\2/p' "$script" | head -1)
    if [ -z "${HPC_NO_CAP:-}" ]; then
        local have want; have=$(hpc_jobs); want=$(_hpc_ntasks "$arr")
        if [ $(( have + want )) -gt "$HPC_MAX_JOBS" ]; then
            echo "hpc_submit: $have job(s) from $PWD in the queue + $want would exceed HPC_MAX_JOBS=$HPC_MAX_JOBS; wait, or use lanes.sh" >&2
            return 1
        fi
    fi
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
