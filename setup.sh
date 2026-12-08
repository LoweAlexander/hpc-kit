#!/bin/bash
# One-time setup (re-run any time), on a login node:  bash ~/hpc-kit/setup.sh
# Checks the SLURM commands and Python dependencies, offers to create a small Python environment for the kit's
# tools if numpy is missing, and writes the settings to ~/.hpc-kit/config. Nothing is installed without asking.
# Run it on its own (not pasted together with other commands): it reads its answers from the terminal.
KIT=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
source "$KIT/lib/hpc.sh"
CONF=$HPC_KIT_STATE/config
ok=1
ask() {   # ask "question" default -> answer (default on empty input)
    local a; read -r -p "$1 [$2]: " a; echo "${a:-$2}"
}
echo "== hpc-kit setup (settings: $CONF)"
echo "-- SLURM commands"
for c in sbatch squeue sinfo scancel; do
    if command -v "$c" > /dev/null; then echo "ok   $c"; else echo "FAIL $c not found (is this a SLURM login node?)"; ok=0; fi
done
type module > /dev/null 2>&1 && echo "ok   module" || { echo "FAIL module command not found (environment modules)"; ok=0; }

echo "-- settings (Enter keeps the value shown)"
mod=$(ask "Module that provides conda/python" "$HPC_CONDA_MODULE")
part=$(ask "Default partition" "$HPC_DEFAULT_PARTITION")
maxmb=$(ask "Largest packed file from collect.sh, in MB" "$HPC_PACK_MAX_MB")
maxjobs=$(ask "Most jobs queued at once per project folder" "$HPC_MAX_JOBS")
probemem=$(ask "Memory for each node-check probe" "$HPC_PROBE_MEM")
nouser=$(ask "Jobs ignore packages installed with pip --user in ~/.local (1 = yes, 0 = no)" "$HPC_NO_USER_SITE")
sinfo -h -p "$part" -o %P > /dev/null 2>&1 && [ -n "$(sinfo -h -p "$part" -o %P 2>/dev/null)" ] \
    && echo "ok   partition $part exists" || { echo "FAIL partition '$part' not found (see: sinfo -s)"; ok=0; }

echo "-- Python for the kit's tools (node check needs numpy; tqdm is optional)"
py=$HPC_KIT_PYTHON
if [ -z "$py" ]; then
    module load "$mod" 2> /dev/null || echo "FAIL module load $mod"
    py=$(command -v python3 || command -v python)
fi
have() { "$py" -c "import $1" 2> /dev/null; }
if [ -n "$py" ] && have numpy; then
    echo "ok   $py: numpy$(have tqdm && echo ', tqdm' || echo ' (tqdm missing: progress bars are plain)')"
    [ "$py" = "$HPC_KIT_PYTHON" ] || py=""          # the module's python: no need to record it
else
    echo "FAIL numpy not available in ${py:-any python}"
    yn=$(ask "Create a small environment at $HPC_KIT_STATE/venv with numpy and tqdm?" "y")
    if [ "$yn" = y ] && [ -n "$(command -v python3)" ]; then
        python3 -m venv "$HPC_KIT_STATE/venv" && "$HPC_KIT_STATE/venv/bin/pip" install -q numpy tqdm \
            && py=$HPC_KIT_STATE/venv/bin/python && echo "ok   created $py" || { echo "FAIL environment not created"; ok=0; py=""; }
    else
        ok=0; py=""
    fi
fi

mkdir -p "$HPC_KIT_STATE"
{ echo "# hpc-kit settings, written by setup.sh $(date '+%F %T'); edit or re-run setup.sh"
  printf '%s=%q\n' HPC_CONDA_MODULE "$mod" HPC_DEFAULT_PARTITION "$part" HPC_PACK_MAX_MB "$maxmb" HPC_MAX_JOBS "$maxjobs" \
      HPC_PROBE_MEM "$probemem" HPC_NO_USER_SITE "$nouser" HPC_KIT_PYTHON "$py"; } > "$CONF"
echo "== wrote $CONF"
[ "$ok" = 1 ] && echo "== all checks passed" || echo "== some checks failed (see FAIL above)"
