#!/bin/bash
# Run a long work list with only a few jobs in the queue at a time. From the project folder on a login node:
#     bash ~/hpc-kit/lanes.sh [--max N] [--then hpc/merge.slurm] [--item-opt "--nodelist={}"] [--pick CMD] [sbatch options] hpc/task.slurm items.txt
#     bash ~/hpc-kit/lanes.sh --status logs/lanes_<stamp>
#     bash ~/hpc-kit/lanes.sh --stop logs/lanes_<stamp>       (queue nothing more and cancel the list's queued and running jobs)
# items.txt: one item per line; the line's words are the job script's arguments. N lanes (default: the free share of
# HPC_MAX_JOBS) each run one item at a time: when any item's job ends, hpc_start's exit step queues the next unclaimed
# item, so all lanes stay busy until the list is empty. --then: a job submitted once every item has run.
# --item-opt: an sbatch option per item, {} = first word of the line. --pick CMD: chooses the next item instead of list
# order (reads "index line" for each unclaimed item on stdin, prints one index).
source "$(dirname "$(readlink -f "$0")")/lib/hpc.sh"
if [ "${1:-}" = --stop ]; then
    d=$2; touch "$d/stop"
    ids=$(grep -v '^==' "$d/submitted" | awk '{print $2}')
    [ -n "$ids" ] && scancel $ids 2>/dev/null
    echo "$d: stopped; cancelled any of its $(echo "$ids" | grep -c .) jobs still queued or running"
    exit 0
fi
if [ "${1:-}" = --status ]; then
    d=$2; n=$(wc -l < "$d/items"); s=$(wc -l < "$d/claimed")
    echo "$d: $s/$n items queued or run, $(find "$d" -maxdepth 1 -name 'ended_*' | wc -l)/$(cat "$d/lanes") lanes finished"
    [ -d "$d/then.lock" ] && grep '^== then' "$d/submitted"
    exit 0
fi
MAX="" THEN="" ITEMOPT="" PICK="" OPTS=()
while [ $# -gt 2 ]; do
    case $1 in --max) MAX=$2; shift ;; --then) THEN=$2; shift ;; --item-opt) ITEMOPT=$2; shift ;; --pick) PICK=$2; shift ;; *) OPTS+=("$1") ;; esac; shift
done
[ $# -eq 2 ] && [ -f "$1" ] && [ -f "$2" ] || { sed -n 2,7p "$0"; exit 2; }
SCRIPT=$1 ITEMS=$2
N=$(grep -c . "$ITEMS")
FREE=$(( HPC_MAX_JOBS - $(hpc_jobs) - 1 ))                  # keep one slot for the --then job / a successor
MAX=${MAX:-$FREE}; [ "$MAX" -gt "$FREE" ] && MAX=$FREE; [ "$MAX" -gt "$N" ] && MAX=$N
[ "$MAX" -ge 1 ] || { echo "no free job slots (HPC_MAX_JOBS=$HPC_MAX_JOBS, $(hpc_jobs) queued from $PWD)" >&2; exit 1; }
D=$PWD/logs/lanes_$(date +%Y%m%d_%H%M%S)
mkdir -p "$D"
grep . "$ITEMS" > "$D/items"
printf '%s\n' "${OPTS[@]}" | grep . > "$D/opts"
: > "$D/claimed"; printf '%s' "$PICK" > "$D/pick"; echo "$SCRIPT" > "$D/script"; printf '%s' "$THEN" > "$D/then"
printf '%s' "$ITEMOPT" > "$D/itemopt"; echo "$MAX" > "$D/lanes"
echo "$N items in $MAX lanes (at most $MAX jobs queued at once); progress: bash $0 --status $D"
for (( i = 0; i < MAX; i++ )); do hpc_lane_next "$D" || exit 1; done
