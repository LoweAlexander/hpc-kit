#!/bin/bash
# Node-check helper job (queued by run.sh): one pass of watch.sh, then its successor runs a minute after it ends, until
# every node has been given a probe. Small and short so it can start almost anywhere.  args: <run_dir>
#SBATCH --job-name=nodecheck_watch
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=200M
#SBATCH --time=00:02:00
#SBATCH --output=logs/%x_%j.out
source "$HPC_KIT_DIR/lib/hpc.sh"
hpc_start
D=$(ls -d "$PWD"/logs/lanes_* | tail -1)
left=$(( $(wc -l < "$D/items") - $(wc -l < "$D/claimed") ))
[ "$left" -gt 0 ] || { echo "== every node has a probe: helper stops"; exit 0; }
HPC_NO_CAP=1 hpc_submit --dependency=afterany:"$SLURM_JOB_ID" --begin=now+60 "$HPC_KIT_DIR/nodecheck/watch.slurm" "$1" > /dev/null
bash "$HPC_KIT_DIR/nodecheck/watch.sh" "$1" | tee -a logs/watch.log
