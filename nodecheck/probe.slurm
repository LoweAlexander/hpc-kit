#!/bin/bash
# One node's probe. Submitted by run.sh (with --nodelist and --partition); args: <out_dir> <kit_dir>
#SBATCH --job-name=nodecheck
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=2G
#SBATCH --time=00:05:00
source "$2/lib/hpc.sh"
[ -n "$HPC_KIT_PYTHON" ] || module load "$HPC_CONDA_MODULE"
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1
"${HPC_KIT_PYTHON:-python}" "$2/nodecheck/probe.py" "$1"
