"""Report jobs that ran much slower than other jobs of the same name (from logs/jobtimes.csv written by hpc_start).
usage: python3 slow_jobs.py logs/jobtimes.csv [--factor 2] [--min-jobs 3]"""
import argparse
import csv
import statistics
from collections import defaultdict

ap = argparse.ArgumentParser()
ap.add_argument("csv")
ap.add_argument("--factor", type=float, default=2.0)
ap.add_argument("--min-jobs", type=int, default=3)
a = ap.parse_args()
by = defaultdict(list)
for r in csv.DictReader(open(a.csv)):
    if r["exit"] == "0" and r["elapsed_s"].isdigit():
        by[r["job_name"]].append(r)
slow = []
for name, rows in by.items():
    if len(rows) < a.min_jobs:
        continue
    med = statistics.median(int(r["elapsed_s"]) for r in rows)
    slow += [(name, r, int(r["elapsed_s"]) / med) for r in rows if med > 0 and int(r["elapsed_s"]) > a.factor * med]
if slow:
    print(f"SLOW JOBS (over {a.factor:g}x the median of jobs with the same name):")
    for name, r, x in slow:
        print(f"  {r['job_id']} {name} on {r['nodes']} ({r['start']}): {x:.1f}x")
    nodes = sorted({r["nodes"] for _, r, _ in slow})
    print(f"  nodes: {', '.join(nodes)}. If these recur, run the node check: bash ~/hpc-kit/nodecheck/run.sh [partition]")
