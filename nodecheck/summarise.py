"""Summarise a node-check run: flag nodes slower than --factor x the median on any probe test, write the exclude list
for the partition (nodes excluded before and not probed this time stay excluded), append to the history, and remove the
probe logs of nodes with normal results. usage: python3 summarise.py <run_dir> [--factor 2] [--state ~/.hpc-kit]"""
import argparse
import csv
import glob
import os
import statistics
import time

ap = argparse.ArgumentParser()
ap.add_argument("run")
ap.add_argument("--factor", type=float, default=2.0)
ap.add_argument("--state", default=os.path.expanduser("~/.hpc-kit"))
a = ap.parse_args()
part = open(os.path.join(a.run, "partition.txt")).read().strip()
rows = [r for f in sorted(glob.glob(os.path.join(a.run, "*.csv"))) for r in csv.DictReader(open(f))]
if not rows:
    raise SystemExit(f"no probe results in {a.run}")
tests = ("mem_s", "cpu_s", "py_s")
med = {t: statistics.median(float(r[t]) for r in rows) for t in tests}
for r in rows:
    r["ratio"] = max(float(r[t]) / med[t] for t in tests)
    r["flagged"] = r["ratio"] > a.factor
slow = sorted((r for r in rows if r["flagged"]), key=lambda r: -r["ratio"])
listed = [n.strip() for n in open(os.path.join(a.run, "nodes.txt")) if n.strip()]
missing = sorted(set(listed) - {r["node"] for r in rows})
today = time.strftime("%Y-%m-%d %H:%M")
os.makedirs(a.state, exist_ok=True)
ex = os.path.join(a.state, f"exclude_{part}.txt")
before = [l.strip() for l in open(ex) if l.strip() and not l.startswith("#")] if os.path.exists(ex) else []
probed = {r["node"] for r in rows}
carried = [n for n in before if n not in probed]        # excluded before and not probed this time: stays excluded
with open(ex, "w") as f:
    f.write(f"# node check {today}, partition {part}, {len(rows)} nodes probed, slower than {a.factor:g}x median; run {a.run}\n")
    f.writelines(r["node"] + "\n" for r in slow)
    if carried:
        f.write(f"# kept from the previous list (not probed in this run): {', '.join(carried)}\n")
        f.writelines(n + "\n" for n in carried)
hist = os.path.join(a.state, "history.csv")
run = os.path.basename(os.path.normpath(a.run))
keep_rows = [l for l in open(hist)][1:] if os.path.exists(hist) else []
keep_rows = [l for l in keep_rows if l.split(",")[1] != run]          # re-summarising a run replaces its rows
with open(hist, "w") as f:
    f.write("date,run,partition,node,mem_s,cpu_s,py_s,load1,ratio,flagged\n")
    f.writelines(keep_rows)
    f.writelines(f"{today},{run},{part},{r['node']},{r['mem_s']},{r['cpu_s']},{r['py_s']},{r['load1']},{r['ratio']:.2f},{int(r['flagged'])}\n" for r in rows)
print(f"{len(rows)} nodes probed on '{part}'; median mem {med['mem_s']:.3f} s, cpu {med['cpu_s']:.3f} s, python {med['py_s']:.3f} s")
print(f"excluded ({len(slow)}, over {a.factor:g}x median): " + (", ".join(f"{r['node']} {r['ratio']:.1f}x (load {r['load1']})" for r in slow) or "none"))
if carried:
    print(f"still excluded from before (not probed this time): {', '.join(carried)}")
if missing:
    print(f"no result ({len(missing)}): {', '.join(missing)}")
keep = {r["node"] for r in slow}                       # probe logs kept only for slow nodes and nodes without a result
done = {r["node"] for r in rows} - keep
ids = [l.split()[1] for d in glob.glob(os.path.join(a.run, "logs", "lanes_*")) for l in open(os.path.join(d, "submitted"))
       if not l.startswith("==") and len(l.split()) >= 3 and l.split()[2] in done]
gone = [f for i in ids for f in glob.glob(os.path.join(a.run, "logs", f"*_{i}.out"))]
for f in gone:
    os.remove(f)
print(f"removed {len(gone)} probe logs of nodes with normal results")
