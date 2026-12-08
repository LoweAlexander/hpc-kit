#!/bin/bash
# One node's probe, run by nodecheck/run.sh through lanes.sh (--nodelist set per item). Writes <node>.csv in the run folder.
#SBATCH --job-name=nodecheck
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=1G
#SBATCH --time=00:05:00
source "$HPC_KIT_DIR/lib/hpc.sh"
hpc_start
bash "$HPC_KIT_DIR/nodecheck/swap.sh" "$PWD"     # while holding a slot: swap waiting probes on busy nodes for free ones
[ -n "$HPC_KIT_PYTHON" ] || module load "$HPC_CONDA_MODULE"
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1
timeout 240 "${HPC_KIT_PYTHON:-python}" "$HPC_KIT_DIR/nodecheck/probe.py" "$PWD"
