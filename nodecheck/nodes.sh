#!/bin/bash
# Nodes of a partition with whether a probe could start there now: "node startable idle_cpus" per line.
# startable = 1 if the node is idle or mixed, has an idle CPU and enough unallocated memory for a probe (HPC_PROBE_MEM).
# usage: bash nodes.sh <partition>
source "$(dirname "$(readlink -f "$0")")/../lib/hpc.sh"
m=${HPC_PROBE_MEM:-1G}; u=${m: -1}; n=${m%[KMGTkmgt]}
case $u in [Gg]) need=$(( n * 1024 )) ;; [Tt]) need=$(( n * 1048576 )) ;; [Kk]) need=1 ;; [Mm]) need=$n ;; *) need=$m ;; esac
sinfo -h -N -p "$1" -O "NodeHost:40,StateCompact:14,CPUsState:30,Memory:15,AllocMem:15" |
    awk -v need="$need" '{ split($3, c, "/"); ok = ($2 ~ /^(idle|mix)/ && c[2] >= 1 && $4 - $5 >= need); print $1, ok, c[2] }'
