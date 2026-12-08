#!/bin/bash
# Pick the node to probe next: reads "index node" lines (unclaimed items) on stdin, prints the index of the node most
# likely to start a job now (idle, then partly used with the most idle CPUs, then full, then anything else).
# usage: ... | bash pick.sh <partition>
awk -v info="$(sinfo -h -N -p "$1" -o "%N %t %C")" '
    BEGIN { n = split(info, L, "\n"); for (k = 1; k <= n; k++) { split(L[k], f, " "); split(f[3], c, "/")
            s = f[2] ~ /^idle/ ? 0 : f[2] ~ /^mix/ ? 1 : f[2] ~ /^alloc/ ? 2 : 3; score[f[1]] = s * 100000 - c[2] } }
    { v = ($2 in score) ? score[$2] : 400000; if (best == "" || v < bv) { best = $1; bv = v } }
    END { print best }'
