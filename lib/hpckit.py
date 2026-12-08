"""hpc-kit Python helpers (standard library only; tqdm optional).

    import sys; sys.path.insert(0, os.path.expanduser("~/hpc-kit/lib")); import hpckit

    hpckit.out("rates", "csv", tag="wt")   -> data/rates_wt_20261208_143012.csv
    b = hpckit.Budget()                     # time limit from hpc_start (HPC_JOB_END)
    while work and not b.should_stop(): ...; b.lap()
    sys.exit(hpckit.DONE)                   # finished (see hpc_finish)
"""
import os
import sys
import time
from datetime import datetime

MORE, DONE = 0, 3   # exit codes for self-chaining jobs: more to do / finished


def stamp():
    """Timestamp used in output names, e.g. 20261208_143012."""
    return datetime.now().strftime("%Y%m%d_%H%M%S")


def out(name, ext, tag=None, folder="data"):
    """Path for a new output file: <folder>/<name>[_<tag>]_<stamp>.<ext> (folder created if missing)."""
    os.makedirs(folder, exist_ok=True)
    return os.path.join(folder, f"{name}{'_' + str(tag) if tag else ''}_{stamp()}.{ext.lstrip('.')}")


class Budget:
    """Stops work before the job's time limit. should_stop() is true when the time left is under
    margin_s + factor x the longest lap so far. limit_s overrides the limit (otherwise HPC_JOB_END from hpc_start)."""

    def __init__(self, limit_s=None, margin_s=60, factor=1.5):
        now = time.time()
        end = os.environ.get("HPC_JOB_END")
        self.end = now + limit_s if limit_s else (float(end) if end else None)
        self.margin, self.factor, self.last, self.longest = margin_s, factor, now, 0.0

    def left(self):
        """Seconds until the time limit (inf if unknown)."""
        return float("inf") if self.end is None else self.end - time.time()

    def lap(self):
        """Call after each unit of work (an epoch, a chunk, a condition)."""
        now = time.time()
        self.longest = max(self.longest, now - self.last)
        self.last = now

    def should_stop(self):
        return self.left() < self.margin + self.factor * self.longest


def progress(iterable=None, **kw):
    """tqdm with one line a minute to stdout (readable in a log file); plain iterable if tqdm is missing."""
    try:
        from tqdm import tqdm
    except ImportError:
        return iterable
    return tqdm(iterable, file=sys.stdout, mininterval=kw.pop("mininterval", 60), **kw)
