#!/bin/bash
# Submit a job from the project folder on a login node (any conda environment, or none):
#     bash ~/hpc-kit/submit.sh [sbatch options] hpc/<job>.slurm [job args]
# Prints the job id. See README.md.
source "$(dirname "$(readlink -f "$0")")/lib/hpc.sh"
[ $# -gt 0 ] || { sed -n 2,4p "$0"; exit 2; }
id=$(hpc_submit "$@") || exit 1
echo "$id"
echo "submitted $id; check with: squeue -u $USER   log: logs/" >&2
