#!/bin/bash
# Swap pass, run at the start of each node-check probe: if a probe waits in the queue for a busy node while an unprobed
# node can start a job now, cancel the waiting probe (only while still pending), put its node back on the list and queue
# the free node instead. Logs swaps to logs/swap.log.   usage: bash swap.sh <run_dir>
KIT=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
source "$KIT/lib/hpc.sh"
cd "$1" || exit 1
D=$(ls -d "$PWD"/logs/lanes_* | tail -1) PART=$(cat partition.txt)
L=$D/swap.lock                                                   # one swap pass at a time (several probes can start together)
[ -d "$L" ] && [ -n "$(find "$L" -maxdepth 0 -mmin +5)" ] && rmdir "$L"
mkdir "$L" 2>/dev/null || exit 0
trap 'rmdir "$L"' EXIT
NODES=$(bash "$KIT/nodecheck/nodes.sh" "$PART")
free() { awk -v n="$1" '$1 == n { print $2; exit }' <<< "$NODES"; }
pend=" $(squeue -h -u "$USER" -t PD -o %i | tr '\n' ' ') "
while read -r i id node; do
    [[ $pend == *" $id "* ]] || continue                         # started or finished
    [ "$(free "$node")" = 1 ] && continue                        # its node can start it: keep waiting
    best=$(awk -v cf="$D/claimed" 'BEGIN { while ((getline l < cf) > 0) c[l] } !((NR - 1) in c) { print NR - 1, $1 }' "$D/items" \
           | bash "$KIT/nodecheck/pick.sh" "$PART")
    [ -n "$best" ] || break                                      # nothing left to swap in
    [ "$(free "$(sed -n "$(( best + 1 ))p" "$D/items")")" = 1 ] || break   # no better node free now
    scancel --state=PENDING "$id"; sleep 2
    squeue -h -j "$id" -o %i 2>/dev/null | grep -q . && continue            # it started meanwhile: leave it
    hpc_lane_release "$D" "$i"
    echo "$(date '+%F %T') swapped waiting probe $node (job $id): $(hpc_lane_next "$D")" >> logs/swap.log
done < <(grep -v '^==' "$D/submitted")
