#!/bin/bash
# Pick the node to probe next: reads "index node" lines (unclaimed items) on stdin, prints the index of the node most
# likely to start a job now (a free CPU and enough memory, most idle CPUs first), else the first remaining node.
# usage: ... | bash pick.sh <partition>
awk -v info="$(bash "$(dirname "$(readlink -f "$0")")/nodes.sh" "$1")" '
    BEGIN { n = split(info, L, "\n"); for (k = 1; k <= n; k++) { split(L[k], f, " "); score[f[1]] = f[2] ? -f[3] : 1000000 } }
    { v = ($2 in score) ? score[$2] : 2000000; if (best == "" || v < bv) { best = $1; bv = v } }
    END { print best }'
