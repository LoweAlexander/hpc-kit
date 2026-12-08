#!/bin/bash
# Node speed check: a small single-core probe on every available node of a partition, a few jobs at a time
# (HPC_MAX_JOBS), nodes that can start a job now first, then a summary that writes the exclude list used by hpc_submit.
# A small helper job (watch.slurm, one pass a minute) swaps probes waiting on busy nodes for ones that can start.
# Run on a login node:
#     bash ~/hpc-kit/nodecheck/run.sh [partition=batch] [--factor 2] [--max N] [--no-watch]
#     bash ~/hpc-kit/nodecheck/run.sh --status [run_dir]       (progress; default: the latest run)
#     bash ~/hpc-kit/nodecheck/run.sh --summarise [run_dir]    (summarise now, e.g. if some probes never started)
# Results: ~/.hpc-kit/runs/<partition>_<stamp>/, exclude list: ~/.hpc-kit/exclude_<partition>.txt, history: ~/.hpc-kit/history.csv
KIT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
source "$KIT/lib/hpc.sh"
PART=$HPC_DEFAULT_PARTITION FACTOR=2 MAX=() SUM="" ST="" WATCH=1
while [ $# -gt 0 ]; do
    case $1 in
        --factor) FACTOR=$2; shift ;; --max) MAX=(--max "$2"); shift ;; --summarise|--status)
            if [ -d "${2:-}" ]; then d=$2; shift; else d=$(ls -d "$HPC_KIT_STATE"/runs/*/ 2>/dev/null | sort | tail -1); d=${d%/}; fi
            [ -n "$d" ] || { echo "no node-check runs in $HPC_KIT_STATE/runs" >&2; exit 1; }
            echo "run: $d"; [ "$1" = --status ] && ST=$d || SUM=$d ;; --no-watch) WATCH="" ;;
        -h|--help) sed -n 2,8p "$0"; exit 0 ;; *) PART=$1 ;;
    esac; shift
done
[ -n "$ST" ] && exec bash "$KIT/lanes.sh" --status "$(ls -d "$ST"/logs/lanes_* | tail -1)"
[ -n "$SUM" ] && exec python3 "$KIT/nodecheck/summarise.py" "$SUM" --factor "$FACTOR" --state "$HPC_KIT_STATE"
echo "listing available nodes in '$PART'..."
sinfo -h -N -p "$PART" -t idle,mix,alloc -o %N | sort -u > /tmp/nodecheck_$$.txt
N=$(grep -c . /tmp/nodecheck_$$.txt)
[ "$N" -gt 0 ] || { echo "no available nodes in partition '$PART'" >&2; exit 1; }
RUN=$HPC_KIT_STATE/runs/${PART}_$(date +%Y%m%d_%H%M%S)
mkdir -p "$RUN" && cd "$RUN" || exit 1
mv /tmp/nodecheck_$$.txt nodes.txt
echo "$PART" > partition.txt
cat > summary.slurm <<EOS
#!/bin/bash
#SBATCH --job-name=nodecheck_sum
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --mem=1G
#SBATCH --time=00:05:00
#SBATCH --output=logs/%x_%j.out
source "\$HPC_KIT_DIR/lib/hpc.sh"
hpc_start
python3 "\$HPC_KIT_DIR/nodecheck/summarise.py" "$RUN" --factor $FACTOR --state "$HPC_KIT_STATE"
EOS
echo "$N nodes; run folder $RUN"
[ ${#MAX[@]} -gt 0 ] || MAX=(--max $(( HPC_MAX_JOBS - $(hpc_jobs) - 3 )))   # slots kept: summary, helper and its successor
bash "$KIT/lanes.sh" "${MAX[@]}" --then summary.slurm --item-opt "--nodelist={}" --pick "bash $KIT/nodecheck/pick.sh $PART" \
    -p "$PART" --mem="$HPC_PROBE_MEM" --output=logs/%x_%N_%j.out "$KIT/nodecheck/probe.slurm" nodes.txt || exit 1
if [ -n "$WATCH" ]; then
    W=$(HPC_NO_CAP=1 hpc_submit -p "$PART" --begin=now+60 "$KIT/nodecheck/watch.slurm" "$RUN") \
        && echo "helper job $W queued: each minute it swaps probes waiting on busy nodes (log $RUN/logs/watch.log)"
fi
echo "progress: bash $0 --status $RUN    summary when done: $RUN/logs/nodecheck_sum_*.out and $HPC_KIT_STATE/exclude_${PART}.txt"
