#!/bin/bash
# Node speed check: a small single-core probe on every available node of a partition, a few jobs at a time
# (HPC_MAX_JOBS), nodes that can start a job now first, then a summary that writes the exclude list used by hpc_submit.
# Each probe, as it starts, swaps probes waiting on busy nodes for ones that can start (swap.sh). Run on a login node:
#     bash ~/hpc-kit/nodecheck/run.sh [partition=batch] [--factor 2] [--max N]
#     bash ~/hpc-kit/nodecheck/run.sh --status [run_dir]       (progress; default: the latest run)
#     bash ~/hpc-kit/nodecheck/run.sh --summarise [run_dir]    (summarise now, e.g. if some probes never started)
#     bash ~/hpc-kit/nodecheck/run.sh --stop [run_dir]         (stop: cancel its probes, then summarise what ran)
# Results: ~/.hpc-kit/runs/<partition>_<stamp>/, exclude list: ~/.hpc-kit/exclude_<partition>.txt, history: ~/.hpc-kit/history.csv
KIT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
source "$KIT/lib/hpc.sh"
PART=$HPC_DEFAULT_PARTITION FACTOR=2 MAX=() SUM="" ST=""
while [ $# -gt 0 ]; do
    case $1 in
        --factor) FACTOR=$2; shift ;; --max) MAX=(--max "$2"); shift ;; --summarise|--status|--stop)
            o=$1
            if [ -d "${2:-}" ]; then d=$2; shift; else d=$(ls -d "$HPC_KIT_STATE"/runs/*/ 2>/dev/null | sort | tail -1); d=${d%/}; fi
            [ -n "$d" ] || { echo "no node-check runs in $HPC_KIT_STATE/runs" >&2; exit 1; }
            echo "run: $d"
            case $o in --status) ST=$d ;; --summarise) SUM=$d ;; --stop) bash "$KIT/lanes.sh" --stop "$(ls -d "$d"/logs/lanes_* | tail -1)"; SUM=$d ;; esac ;;
        -h|--help) sed -n 2,8p "$0"; exit 0 ;; *) PART=$1 ;;
    esac; shift
done
if [ -n "$ST" ]; then
    bash "$KIT/lanes.sh" --status "$(ls -d "$ST"/logs/lanes_* | tail -1)"
    run=$(squeue -h -u "$USER" -t R -n nodecheck | wc -l); pend=$(squeue -h -u "$USER" -t PD -n nodecheck | wc -l)
    echo "probes running: $run, waiting: $pend"
    if [ "$run" -eq 0 ] && [ "$pend" -gt 0 ]; then              # nothing running to do the swap pass: do it here (light)
        before=$(wc -l < "$ST/logs/swap.log" 2>/dev/null || echo 0)
        bash "$KIT/nodecheck/swap.sh" "$ST"
        echo "no probe running, so checked for swaps here: $(( $(wc -l < "$ST/logs/swap.log" 2>/dev/null || echo 0) - before )) made (see $ST/logs/swap.log)"
    fi
    exit 0
fi
[ -n "$SUM" ] && { python3 "$KIT/nodecheck/summarise.py" "$SUM" --factor "$FACTOR" --state "$HPC_KIT_STATE" | tee "$SUM/summary.txt"; exit; }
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
bash "$KIT/lanes.sh" "${MAX[@]}" --then summary.slurm --item-opt "--nodelist={}" --pick "bash $KIT/nodecheck/pick.sh $PART" \
    -p "$PART" --mem="$HPC_PROBE_MEM" --output=logs/%x_%N_%j.out "$KIT/nodecheck/probe.slurm" nodes.txt || exit 1
echo "progress: bash $0 --status $RUN    summary when done: $RUN/logs/nodecheck_sum_*.out and $HPC_KIT_STATE/exclude_${PART}.txt"
