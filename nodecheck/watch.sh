#!/bin/bash
# Background helper for a node check (started by run.sh; light: one sinfo and one squeue a minute). While probes wait in
# the queue for busy nodes, it swaps a waiting probe for one whose node can start now, until every probe has run.
# usage: bash watch.sh <run_dir> [interval_s=60] [max_hours=12]      stop: kill $(cat <run_dir>/watch.pid)
KIT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
source "$KIT/lib/hpc.sh"
cd "$1" || exit 1
D=$(ls -d "$PWD"/logs/lanes_* | tail -1) PART=$(cat partition.txt) INT=${2:-60} END=$(( $(date +%s) + ${3:-12} * 3600 ))
echo $$ > watch.pid
free() { sinfo -h -N -p "$PART" -o "%N %t" | awk -v n="$1" '$1 == n { print ($2 ~ /^(idle|mix)/) ? 1 : 0; exit }'; }
while [ ! -d "$D/then.lock" ] && [ "$(date +%s)" -lt "$END" ]; do
    sleep "$INT"
    pend=" $(squeue -h -u "$USER" -t PD -o %i | tr '\n' ' ') "
    while read -r i id node; do
        [[ $pend == *" $id "* ]] || continue                     # started or finished
        [ "$(free "$node")" = 1 ] && continue                    # its node can start it: keep waiting
        best=$(awk -v cf="$D/claimed" 'BEGIN { while ((getline l < cf) > 0) c[l] } !((NR - 1) in c) { print NR - 1, $1 }' "$D/items" \
               | bash "$KIT/nodecheck/pick.sh" "$PART")
        [ -n "$best" ] || break                                  # nothing left to swap in
        [ "$(free "$(sed -n "$(( best + 1 ))p" "$D/items")")" = 1 ] || break   # no better node free now
        scancel --state=PENDING "$id"; sleep 2
        squeue -h -j "$id" -o %i 2>/dev/null | grep -q . && continue            # it started meanwhile: leave it
        hpc_lane_release "$D" "$i"
        echo "$(date '+%F %T') swapped waiting probe $node (job $id): $(hpc_lane_next "$D")"
    done < <(grep -v '^==' "$D/submitted")
done >> logs/watch.log 2>&1
echo "$(date '+%F %T') watch ended" >> logs/watch.log; rm -f watch.pid
