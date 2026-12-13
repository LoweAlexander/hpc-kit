#!/bin/bash
# Pack outputs from data/ into one file in packaged/ (run from the project folder; light work, fine on a login node):
#     bash ~/hpc-kit/collect.sh [--since "YYYY-MM-DD[ HH:MM]" | --last N | --all] [--match GLOB] [--logs] [--name NAME] [--max-mb MB]
# Default selection: files written since the previous collect (all files the first time).
# Writes packaged/<name>_<stamp>.tar.gz with MANIFEST.txt inside. Over --max-mb (default from setup, 350) it writes several
# parts, <name>_<stamp>_part1of3.tar.gz ..., each a complete archive that opens on its own; MANIFEST lists every file's part.
# Also reports jobs that ran much slower than others of the same name (logs/jobtimes.csv), with their nodes.
KIT=$(dirname "$(readlink -f "$0")")
source "$KIT/lib/hpc.sh"
SINCE="" LAST="" ALL="" MATCH="*" LOGS="" NAME=$(basename "$PWD") MAXMB=$HPC_PACK_MAX_MB
while [ $# -gt 0 ]; do
    case $1 in
        --since) SINCE=$2; shift ;; --last) LAST=$2; shift ;; --all) ALL=1 ;; --match) MATCH=$2; shift ;;
        --logs) LOGS=1 ;; --name) NAME=$2; shift ;; --max-mb) MAXMB=$2; shift ;;
        *) sed -n 2,6p "$0"; exit 2 ;;
    esac; shift
done
[ -d data ] || { echo "no data/ folder here ($PWD): run from the project folder" >&2; exit 1; }
mkdir -p packaged
MARK=packaged/.last_collect
sel() {   # files of one folder, by the chosen selection, newest first
    local d=$1 f=(-type f -name "$MATCH")
    if [ -n "$LAST" ]; then find "$d" "${f[@]}" -printf '%T@ %p\n' | sort -rn | head -n "$LAST" | cut -d' ' -f2-
    elif [ -n "$SINCE" ]; then find "$d" "${f[@]}" -newermt "$SINCE" -printf '%T@ %p\n' | sort -rn | cut -d' ' -f2-
    elif [ -z "$ALL" ] && [ -f "$MARK" ]; then find "$d" "${f[@]}" -newer "$MARK" -printf '%T@ %p\n' | sort -rn | cut -d' ' -f2-
    else find "$d" "${f[@]}" -printf '%T@ %p\n' | sort -rn | cut -d' ' -f2-; fi
}
mapfile -t FILES < <(sel data; [ -n "$LOGS" ] && MATCH="*" sel logs)
[ ${#FILES[@]} -gt 0 ] || { echo "nothing to pack (no matching files; try --all or --since)" >&2; exit 1; }
STAMP=$(date +%Y%m%d_%H%M%S)
LIM=$(( MAXMB * 1048576 ))
mapfile -t PART < <(for f in "${FILES[@]}"; do stat -c %s "$f"; done |      # part per file: first part with room (first fit)
    awk -v lim="$LIM" '{ for (p = 1; p <= n; p++) if (used[p] + $1 <= lim) break
                         if (p > n) n = p; used[p] += $1; print p }')
N=$(printf '%s\n' "${PART[@]}" | sort -n | tail -1)
TMP=$(mktemp -d)
{ echo "$NAME, packed $(date '+%F %T') from $PWD, $N part(s) of at most $MAXMB MB"; echo "part modified             bytes  file"
  for k in "${!FILES[@]}"; do f=${FILES[$k]}
      printf '%4s %s %10s  %s\n' "${PART[$k]}" "$(date -r "$f" '+%F %T')" "$(stat -c %s "$f")" "$f"; done; } > "$TMP/MANIFEST.txt"
OUTS=()
for (( p = 1; p <= N; p++ )); do
    [ "$N" -gt 1 ] && OUT=packaged/${NAME}_${STAMP}_part${p}of${N}.tar.gz || OUT=packaged/${NAME}_${STAMP}.tar.gz
    sel_p=(); for k in "${!FILES[@]}"; do [ "${PART[$k]}" = "$p" ] && sel_p+=("${FILES[$k]}"); done
    tar czf "$OUT" -C "$TMP" MANIFEST.txt -C "$PWD" "${sel_p[@]}" || { rm -rf "$TMP"; exit 1; }
    if [ "$(stat -c %s "$OUT")" -gt "$LIM" ]; then           # one file alone over the limit: byte pieces, rejoined with cat
        split -b "${MAXMB}M" -d -a 2 "$OUT" "$OUT.piece" && rm "$OUT"
        echo "  part $p ($(basename "${sel_p[0]}")) is over $MAXMB MB on its own: split into $(ls "$OUT".piece* | wc -l) pieces; rejoin: cat $(basename "$OUT").piece* > $(basename "$OUT")"
        OUTS+=("$OUT".piece*)
    else
        OUTS+=("$OUT")
    fi
done
rm -rf "$TMP"
touch "$MARK"
echo "packed ${#FILES[@]} file(s) into ${#OUTS[@]} file(s) of at most $MAXMB MB:"
for o in "${OUTS[@]}"; do printf '  %s (%s MB)\n' "$o" $(( ($(stat -c %s "$o") + 1048575) / 1048576 )); done
[ ${#OUTS[@]} -le 20 ] || echo "WARNING: more than 20 files to send; narrow the selection (--since / --match)" >&2
[ -f logs/jobtimes.csv ] && python3 "$KIT/nodecheck/slow_jobs.py" logs/jobtimes.csv
exit 0
