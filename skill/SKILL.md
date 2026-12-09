---
name: hpc-kit
description: Use when writing, changing or running code for a SLURM cluster with hpc-kit (job scripts, submitting, long work lists, chained jobs, packing results). Use for any HPC or cluster work in a project that uses hpc-kit, even if the kit is not named.
---
# hpc-kit

hpc-kit is a small set of shell and Python helpers for SLURM clusters. The user installs it once on the cluster at
`~/hpc-kit`. Its `README.md` documents every function and option: read it (and `lib/hpc.sh`) before writing job
scripts, rather than guessing behaviour. Do not change the kit or work around it: if it makes a task difficult or lacks
something, tell the user what and why.

## Project layout

```
project/
  src/        code
  hpc/        job scripts (.slurm), one per kind of job, short
  data/       ALL outputs, one flat folder, names <what>_<tag>_<YYYYmmdd_HHMMSS>.<ext>
  logs/       SLURM logs (--output=logs/%x_%j.out) and logs/jobtimes.csv
  packaged/   packs made by collect.sh
```

- Write every output to `data/` with a timestamp in its name (`hpckit.out(name, ext, tag)` in Python). Never one
  folder per run: the user finds files by sorting `data/` by time.
- Code updates are uploaded over the project folder; `data/`, `logs/` and `packaged/` must never be part of them.
- Add `.gitattributes` with `* text=auto eol=lf` to the project, so files edited on Windows keep Unix line endings.

## Login nodes

Login nodes are shared. Use them only to edit, submit, check status and pack files. Anything that runs a model, a
simulation, an analysis or a report goes in a job, however short (a check or smoke test is a small job too).

## Job scripts

Keep each `.slurm` file short: resources, `hpc_start`, one or two commands. The logic lives in `src/`.

```bash
#!/bin/bash
#SBATCH --job-name=<name>
#SBATCH --nodes=1
#SBATCH --ntasks=<n>
#SBATCH --time=<HH:MM:SS>
#SBATCH --mem-per-cpu=<mem>
#SBATCH --output=logs/%x_%j.out
source ~/hpc-kit/lib/hpc.sh
hpc_start -e <conda_env> [-m <module>]...
hpc_require_py <modules the job imports>
<command> "$@"
```

- Always set `--nodes` and `--output=logs/...`.
- `hpc_start` handles the directory, modules, environment, `DISPLAY`, unbuffered output and the log header, footer and
  `logs/jobtimes.csv`. Do not repeat these in the script; add only software-specific settings (e.g. a no-GUI option).
- Python progress: `hpckit.progress(iterable)` (one line a minute), and print with `flush=True` for milestones.

## Sizing jobs

- Measure before scaling: a short smoke job first, then size time and memory from its log (`seff <jobid>`; its
  "Memory Utilized" is the peak per task multiplied by the number of tasks).
- Ask for close to what is needed, with a margin. First runs of new code get a generous time limit: environment and
  MPI start-up alone can take a minute.
- Long work stops itself before the limit: `hpckit.Budget().should_stop()`, saving state as it goes.

## Running many jobs

- Up to `HPC_MAX_JOBS` (default 20) jobs per project folder can be in the queue; `submit.sh` refuses more. Array tasks
  count one each.
- Short lists: a job array (`--array=0-N`) if it fits under the cap.
- Long lists: `lanes.sh` with one item per line, optionally `--then` for a merge job.
- One long computation: a self-chaining job (successor queued first, `hpc_finish $? "$NEXT"`, exit 0 more / 3 done /
  other error).

## Handing over to the user

- Give the exact commands to run on the login node, from the project folder: `bash ~/hpc-kit/submit.sh hpc/<job>.slurm`,
  `squeue -u $USER`, and `bash ~/hpc-kit/collect.sh` when done.
- Say what each job should print or write, so the user can tell success from failure.
- Results come back as the file `collect.sh` writes in `packaged/`: read its `MANIFEST.txt` first.

## Node speed check

The user runs `~/hpc-kit/nodecheck/run.sh` from time to time; `submit.sh` then excludes slow nodes automatically.
Never run, edit or work around the check. If `collect.sh` reports slow jobs, or the user pastes
`~/.hpc-kit/exclude_<partition>.txt` or `history.csv`, use that to explain timings, and suggest re-running the check
when slow nodes keep appearing.
