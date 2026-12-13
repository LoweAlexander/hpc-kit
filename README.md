# hpc-kit

Small helpers for running projects on a SLURM cluster: short job scripts, consistent logs and outputs, safe
self-chaining jobs, packaging results, and a node speed check. Works with any language; a few Python helpers are
included for Python projects.

The defaults are set up for the Iridis clusters (University of Southampton). On another cluster, run `setup.sh` and
enter that cluster's values.

## Install

Clone once into your home directory on the cluster:

```bash
git clone <repo-url> ~/hpc-kit
```

Then run the setup once, on a login node:

```bash
bash ~/hpc-kit/setup.sh
```

It checks the SLURM commands and Python dependencies, offers to create a small Python environment for the kit's tools
if numpy is missing (nothing is installed without asking), and writes the settings to `~/.hpc-kit/config`. Re-run it,
or edit that file, to change them:

| Setting | Default | Meaning |
|---|---|---|
| `HPC_CONDA_MODULE` | `conda/python3` | module that provides conda, loaded when a job names an environment |
| `HPC_DEFAULT_PARTITION` | `batch` | partition assumed when a job does not name one |
| `HPC_PACK_MAX_MB` | `350` | largest file `collect.sh` writes; bigger packs become several parts |
| `HPC_MAX_JOBS` | `20` | most jobs (queued + running, array tasks counted) from one project folder |
| `HPC_PROBE_MEM` | `1G` | memory requested by each node-check probe (the probe uses about 0.5 GB) |
| `HPC_KIT_PYTHON` | (the module's) | Python with numpy used by the node check |
| `HPC_NO_USER_SITE` | `0` | `1`: jobs ignore packages installed with `pip install --user` (`~/.local`), so each environment uses only its own packages |

Settings, node-check results and exclude lists are kept in `~/.hpc-kit` (set `HPC_KIT_STATE` to move it).

## Project layout

```
project/
  src/        code
  hpc/        job scripts (.slurm), one per kind of job
  data/       all outputs, in one folder, with timestamped names: <what>_<tag>_<YYYYmmdd_HHMMSS>.<ext>
  logs/       SLURM logs and logs/jobtimes.csv
  packaged/   packed outputs from collect.sh
```

Uploading new code over an existing project folder leaves `data/`, `logs/` and `packaged/` untouched.

Login nodes are shared: use them to edit, submit, check status and pack files. Run every simulation or analysis as a
job, however short.

## Job scripts

```bash
#!/bin/bash
#SBATCH --job-name=sweep
#SBATCH --nodes=1
#SBATCH --ntasks=24
#SBATCH --time=00:30:00
#SBATCH --mem-per-cpu=1000M
#SBATCH --output=logs/%x_%j.out
source ~/hpc-kit/lib/hpc.sh
hpc_start -e my_env -m openmpi        # environment and extra modules (both optional)
hpc_require_py numpy                  # optional: stop at once if an import fails
mpiexec -n $SLURM_NTASKS python src/sweep.py "$@"
```

`hpc_start [-e conda_env] [-m module]...`
- changes to the submit directory and creates `data/` and `logs/`
- loads `HPC_CONDA_MODULE` (when an environment is named), extra modules, then activates the environment
- sets `PYTHONUNBUFFERED=1` and unsets `DISPLAY` (no graphics on compute nodes; software with its own setting, e.g.
  NEURON's `NEURON_MODULE_OPTIONS=-nogui`, is set in the job script)
- prints a header (job, nodes, partition, resources, time limit, start) and, at exit, a footer (elapsed, exit code)
- appends one line per job to `logs/jobtimes.csv` and exports `HPC_JOB_END` (when the time limit is reached, epoch seconds)
- puts the environment's own `python` first if activation left another one first, and warns if the environment has none

Keep `--output` in `logs/`: SLURM does not create missing folders for its own log, and `submit.sh` creates `logs/`.

## Submitting

From the project folder on a login node, in any conda environment:

```bash
bash ~/hpc-kit/submit.sh hpc/sweep.slurm [args]
bash ~/hpc-kit/submit.sh --array=0-9 -p a100 hpc/train.slurm
```

`submit.sh` prints the job id. It submits as if from the base environment (so the job's own `hpc_start` sets up its
environment), refuses scripts with Windows line endings, excludes nodes listed by the node check for that partition,
and refuses a submission that would put more than `HPC_MAX_JOBS` jobs from this project folder in the queue, so one
project cannot take all of your queue slots.

Inside a script, `hpc_submit` does the same, e.g. for dependent jobs:

```bash
A=$(hpc_submit --array=0-53 hpc/run.slurm)
hpc_submit --dependency=afterany:$A hpc/merge.slurm
```

## Long work lists (lanes)

For many items (conditions, seeds, files) without filling the queue, `lanes.sh` keeps a few jobs queued at a time:
each item is one job, and when any job ends (success, failure or time limit) its exit step queues the next unclaimed
item, so every lane stays busy until the list is empty.

```bash
bash ~/hpc-kit/lanes.sh --then hpc/merge.slurm hpc/run_one.slurm items.txt
bash ~/hpc-kit/lanes.sh --status logs/lanes_<stamp>
bash ~/hpc-kit/lanes.sh --stop logs/lanes_<stamp>     # queue nothing more, cancel its jobs
```

`items.txt` has one item per line; the line's words are passed to the job script as arguments. The job script must
call `hpc_start` (that is what queues the next item). The number of lanes defaults to the free share of `HPC_MAX_JOBS`
(`--max N` to lower it). `--then` submits one more job after every item has run. `--item-opt "--nodelist={}"` adds an
sbatch option per item, with `{}` replaced by the first word of the line. `--pick CMD` chooses which item goes next
instead of list order (it reads `index line` for each unclaimed item and prints one index).

## Self-chaining jobs

For work longer than one job: each job queues its successor first (so the chain survives a time-out or a failed
node), does a chunk of work, and its exit code decides what happens next.

```bash
source ~/hpc-kit/lib/hpc.sh
hpc_start -e my_env
NEXT=$(hpc_submit --dependency=afterany:$SLURM_JOB_ID hpc/chain.slurm "$@")
python src/work.py "$@"
hpc_finish $? "$NEXT"
```

Exit codes of the work step: `0` more to do (successor runs), `3` finished (successor cancelled), anything else an error
(successor cancelled, job fails). The work step should stop in time and save its state:

```python
import os, sys
sys.path.insert(0, os.path.expanduser("~/hpc-kit/lib"))
import hpckit

budget = hpckit.Budget()              # uses the job's time limit
while not finished and not budget.should_stop():
    do_one_chunk(); save_state()
    budget.lap()
sys.exit(hpckit.DONE if finished else hpckit.MORE)
```

Other Python helpers: `hpckit.out(name, ext, tag)` gives `data/<name>_<tag>_<stamp>.<ext>`; `hpckit.progress(iterable)`
is a progress bar that writes one line a minute, readable in a log file. Other languages can read `HPC_JOB_END`.

## Packaging results

```bash
bash ~/hpc-kit/collect.sh                      # files in data/ written since the last collect
bash ~/hpc-kit/collect.sh --since "2026-12-01" --match "rates_*" --logs
```

Writes `packaged/<project>_<stamp>.tar.gz` (any file type) with a `MANIFEST.txt` listing each file, its size and time.
If the files add up to more than `--max-mb` (default `HPC_PACK_MAX_MB`), it writes several parts
(`<project>_<stamp>_part1of3.tar.gz`, ...), each a complete archive that opens on its own; the manifest in each lists
every file and its part. Only a single file larger than the limit is cut into pieces, rejoined with
`cat <part>.piece* > <part>`. Options: `--since`,
`--last N`, `--all`, `--match GLOB`, `--logs`, `--name`, `--max-mb`.

`collect.sh` also lists jobs that took over twice as long as other jobs with the same name, with their nodes.

## Node check

Nodes can differ in speed. The check runs a short single-core probe (memory, compute, interpreter) on each available
node of a partition, a few jobs at a time (lanes), then writes the slow nodes (over 2x the median) to
`~/.hpc-kit/exclude_<partition>.txt`, which `hpc_submit` applies. The check itself probes every available node,
excluded ones included, so a node that has recovered is cleared; a node excluded before and not reached in a run stays
excluded.

Each probe is tied to its node, so it starts only when that node has a free core. Probes go first to nodes that can
start a job now (idle, then partly used), and each probe, as it starts, swaps any probe waiting on a busy node for one
whose node now has a free CPU and enough memory (log: `logs/swap.log` in the run folder). If no probe is running,
`--status` does that swap check itself. Per-user node limits apply: with a limit of 2 nodes,
2 probes run at a time.

```bash
bash ~/hpc-kit/nodecheck/run.sh                     # default partition
bash ~/hpc-kit/nodecheck/run.sh amd --factor 2 --max 10
bash ~/hpc-kit/nodecheck/run.sh --status            # progress of the latest run (or give a run folder)
bash ~/hpc-kit/nodecheck/run.sh --stop              # stop the latest run and summarise the nodes probed so far
```

The summary is in the run folder under `~/.hpc-kit/runs/` (`logs/nodecheck_sum_*.out`); all results are appended to
`~/.hpc-kit/history.csv`. Probe logs are kept only for slow nodes and nodes without a result. Old run folders can be
deleted at any time. If a probe stays queued (e.g. its node is reserved), its lane waits: cancel it and run
`bash ~/hpc-kit/nodecheck/run.sh --summarise` (latest run, or give a run folder).
Nodes are shared, so the probe records the node's load; a node flagged at high load may be busy rather than slow.
Delete the exclude file to stop excluding nodes.

## Checking free resources

Standard SLURM commands, light enough for a login node:

```bash
sinfo -o "%15P %8a %20F %20C"                    # per partition: nodes and CPUs as allocated/idle/other/total
sinfo -N -p batch -o "%10N %8t %15C %10m %10e"   # per node: state, CPUs, memory and free memory (MiB)
squeue -h -t PD -o %P | sort | uniq -c           # jobs waiting, per partition
```

## Line endings

Files edited on Windows can get Windows line endings, which `sbatch` rejects. In a git repo, add to `.gitattributes`:

```
*.sh text eol=lf
*.slurm text eol=lf
*.py text eol=lf
```

To fix a file on the cluster: `sed -i 's/\r$//' <file>`.

## Claude skill

`skill/SKILL.md` describes how to use the kit for Claude (claude.ai or Claude Code). Add it as a skill to have Claude
follow the project layout and job conventions above.

## Licence

MIT; see `LICENSE`.
