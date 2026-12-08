"""Node speed probe: fixed single-core work, timed. Writes one CSV row to <out_dir>/<node>.csv.
Tests: memory (STREAM-like triad on large arrays), compute (matrix product), interpreter (pure Python loop).
usage: python probe.py <out_dir>"""
import os
import socket
import sys
import time

import numpy as np

REPEATS = 5


def best(fn):
    t = []
    for _ in range(REPEATS):
        t0 = time.perf_counter(); fn(); t.append(time.perf_counter() - t0)
    return min(t)


n = 32 * 1024 * 1024                                    # 3 arrays x 256 MB
a, b, c = np.ones(n), np.ones(n), np.empty(n)
mem_s = best(lambda: [np.add(a, 2.5 * b, out=c) for _ in range(5)])
m = np.random.default_rng(0).random((800, 800))
cpu_s = best(lambda: [m @ m for _ in range(10)])
py_s = best(lambda: sum(i * i for i in range(5_000_000)))
load = open("/proc/loadavg").read().split()[0] if os.path.exists("/proc/loadavg") else ""
node = os.environ.get("SLURMD_NODENAME") or socket.gethostname().split(".")[0]
os.makedirs(sys.argv[1], exist_ok=True)
with open(os.path.join(sys.argv[1], f"{node}.csv"), "w") as f:
    f.write("node,mem_s,cpu_s,py_s,load1,time\n")
    f.write(f"{node},{mem_s:.4f},{cpu_s:.4f},{py_s:.4f},{load},{time.strftime('%Y-%m-%d %H:%M:%S')}\n")
print(f"{node}: mem {mem_s:.3f} s, cpu {cpu_s:.3f} s, python {py_s:.3f} s, load {load}")
