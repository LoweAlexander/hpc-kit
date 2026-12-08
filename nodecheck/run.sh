#!/bin/bash
# Node speed check: one small single-core probe job on every available node of a partition, then a summary job that
# writes the exclude list used by hpc_submit. Run on a login node:
#     bash ~/hpc-kit/nodecheck/run.sh [partition=batch] [--factor 2]
#     bash ~/hpc-kit/nodecheck/run.sh --summarise <run_dir> [--factor 2]    (re-summarise, e.g. if some probes never started)
# Results: ~/.hpc-kit/runs/<partition>_<stamp>/, exclude list: ~/.hpc-kit/exclude_<partition>.txt, history: ~/.hpc-kit/history.csv
KIT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
source "$KIT/lib/hpc.sh"
PART=$HPC_DEFAULT_PARTITION FACTOR=2 SUM=""
while [ $# -gt 0 ]; do
    case $1 in --factor) FACTOR=$2; shift ;; --summarise) SUM=$2; shift ;; -h|--help) sed -n 2,7p "$0"; exit 0 ;; *) PART=$1 ;; esac; shift
done
if [ -n "$SUM" ]; then
    python3 "$KIT/nodecheck/summarise.py" "$SUM" --factor "$FACTOR" --state "$HPC_KIT_STATE"; exit
fi
mapfile -t NODES < <(sinfo -h -N -p "$PART" -t idle,mix,alloc -o %N | sort -u)
[ ${#NODES[@]} -gt 0 ] || { echo "no available nodes in partition '$PART'" >&2; exit 1; }
RUN=$HPC_KIT_STATE/runs/${PART}_$(date +%Y%m%d_%H%M%S)
mkdir -p "$RUN/logs" && cd "$RUN" || exit 1
printf '%s\n' "${NODES[@]}" > nodes.txt
echo "$PART" > partition.txt
IDS=()
for n in "${NODES[@]}"; do
    id=$(hpc_submit -p "$PART" --nodelist="$n" --output="logs/%N_%j.out" "$KIT/nodecheck/probe.slurm" "$RUN" "$KIT") && IDS+=("$id")
done
cat > summary.slurm <<EOF
#!/bin/bash
#SBATCH --job-name=nodecheck_sum
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --mem=1G
#SBATCH --time=00:05:00
source "$KIT/lib/hpc.sh"
module load "\$HPC_CONDA_MODULE"
python3 "$KIT/nodecheck/summarise.py" "$RUN" --factor $FACTOR --state "$HPC_KIT_STATE"
EOF
DEP=$(IFS=:; echo "${IDS[*]}")
S=$(hpc_submit -p "$PART" --dependency=afterany:"$DEP" --output="logs/summary_%j.out" summary.slurm)
echo "submitted ${#IDS[@]} probes on '$PART' (of ${#NODES[@]} nodes) and summary job $S"
echo "summary will be in $RUN/logs/summary_$S.out; exclude list: $HPC_KIT_STATE/exclude_${PART}.txt"
echo "if some probes stay queued for long: scancel them, then: bash $0 --summarise $RUN"
