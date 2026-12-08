#!/bin/bash
# Pack outputs from data/ into one file in packaged/ (run from the project folder; light work, fine on a login node):
#     bash ~/hpc-kit/collect.sh [--since "YYYY-MM-DD[ HH:MM]" | --last N | --all] [--match GLOB] [--logs] [--name NAME] [--max-mb MB]
# Default selection: files written since the previous collect (all files the first time).
# Writes packaged/<name>_<stamp>.tar.gz with MANIFEST.txt inside; split into parts of --max-mb (default from setup, 500) if larger.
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
OUT=packaged/${NAME}_${STAMP}.tar.gz
TMP=$(mktemp -d)
{ echo "$NAME, packed $(date '+%F %T') from $PWD"; echo "modified             bytes  file"
  for f in "${FILES[@]}"; do printf '%s %10s  %s\n' "$(date -r "$f" '+%F %T')" "$(stat -c %s "$f")" "$f"; done; } > "$TMP/MANIFEST.txt"
tar czf "$OUT" -C "$TMP" MANIFEST.txt -C "$PWD" "${FILES[@]}" || { rm -rf "$TMP"; exit 1; }
rm -rf "$TMP"
touch "$MARK"
MB=$(( ($(stat -c %s "$OUT") + 1048575) / 1048576 ))
if [ "$MB" -gt "$MAXMB" ]; then
    split -b "${MAXMB}M" -d -a 2 "$OUT" "$OUT.part" && rm "$OUT"
    N=$(ls "$OUT".part* | wc -l)
    echo "packed ${#FILES[@]} file(s) into $N parts: $OUT.part00..  (rejoin: cat $OUT.part* > $(basename "$OUT"))"
    [ "$N" -le 20 ] || echo "WARNING: more than 20 parts; narrow the selection (--since / --match)" >&2
else
    echo "packed ${#FILES[@]} file(s): $OUT (${MB} MB)"
fi
[ -f logs/jobtimes.csv ] && python3 "$KIT/nodecheck/slow_jobs.py" logs/jobtimes.csv
exit 0
