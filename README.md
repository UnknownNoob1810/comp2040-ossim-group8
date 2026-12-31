# ossim

The starting code of the COMP2040 group project: a small simulator in which processes, CPU scheduling, paging, a disk and semaphores run together, one tick at a time. The tasks are in the project handout on Canvas. This file is only about the code.

## Build and run

```
make
make test
./ossim --help
./ossim workloads/basic.txt --sched rr --quantum 4 --no-paging --gantt
```

`--trace` prints every change of state, `--gantt` the CPU timeline, and
`--csv out.csv` the numbers of each process.

## Where you work

| File | What to write |
|---|---|
| `src/sched.c` | SJF, SRTF, PRIO, MLFQ (FCFS and RR are given) |
| `src/sync.c` | `deadlock_check()` |
| `src/mem.c` | LRU and Clock (FIFO is given) |
| `src/disk.c` | SSTF, SCAN and C-LOOK (FCFS is given) |
| `tests/run.sh` | a check for every policy you write |
| `workloads/` | your own workloads |

Read `src/kernel.c` first, the tick loop is there. You normally do not change
the other files. The workload format is in `include/workload.h`.

`make test` prints SKIP for a policy that is not written yet, and PASS or
FAIL once it is.

## Status

| Part | What | State |
|---|---|---|
| Checkpoint 1 | SJF, SRTF, PRIO, MLFQ in `src/sched.c` | done, tests pass |
| Checkpoint 1 | `deadlock_check()` in `src/sync.c` (Sec. 8.6.2 detection algorithm) | done, tests pass |
| Checkpoint 2 | LRU and Clock in `src/mem.c` | done, tests pass |
| Checkpoint 2 | SSTF, SCAN, C-LOOK in `src/disk.c` | done, tests pass |
| Checkpoint 2 | workload generator `gen/gen_workload.py` | done, tests pass |
| Checkpoint 2 | experiment runner `tools/run_experiments.sh` | done |
| Checkpoint 2 | sample generated workloads in `workloads/gen/`, 100-seed check | done, tests pass |
| Checkpoint 2 | deadlock fixtures: Sec. 8.6.2 table and two-process recovery workload | done, tests pass |
| Final, Theme 8 | deadlock recovery `--recover least-cpu\|most-held` in `src/sync.c` | done, tests pass |
| Final, Theme 8 | recovery experiment `tools/run_experiments.sh recovery` | done, tests pass |
| Final, Theme 4 | Stride scheduling (`--sched stride`, `tickets=<n>`) in `src/sched.c` | done, tests pass |
| Final, Theme 4 | Stride share experiment `tools/run_experiments.sh stride` | done, tests pass |
| Final | live demo in the browser, `demo/` | done |

Scheduler checks use `workloads/arrivals.txt` with `--quantum 2 --no-paging`.
The hand-computed Clock trace is in `workloads/paging_clock.txt`.

## Live demo

```
make
python3 demo/server.py      # then open http://localhost:8000
```

The page runs `./ossim` and shows its trace step by step: CPU timeline,
resource-allocation graph, frames, disk head and CPU shares. The parts to
show are listed in `DEMO.md`.

## Checkpoint 2 submission

Changes made on 2026-12-19 to follow the Checkpoint 2 sheet on Canvas
(COMP2040_Checkpoint2.pdf):

- the generator moved from `tools/` to `gen/gen_workload.py`;
- three generated workloads are in `workloads/gen/`, each with the command
  that makes it again in its second line;
- `make test` checks that seeds 1..100 all finish under three settings
  (sheet Sec. 3.3), and that the files in `workloads/gen/` are made again
  exactly;
- `deadlock-recovery.txt`, a patch file committed by mistake, was removed.

The zip holds the report and `ossim/` without `.git` or build files.
`git archive` takes only the committed files, so no `make clean` is needed:

```
git archive --prefix=ossim/ -o Group08_CP2.zip HEAD
zip Group08_CP2.zip Group08_CP2.pdf
```

Check it on a fresh copy before submitting:

```
mkdir /tmp/zipcheck && cd /tmp/zipcheck && unzip ~/path/to/Group08_CP2.zip
cd ossim && make && make test
```

## Stride scheduling

With `--sched stride` (reusing `--quantum`), each process accepts an optional
`tickets=<n>` attribute (default `1`, max `1,000,000`) and receives a stride
`STRIDE_SCALE / tickets` (`STRIDE_SCALE = 7,207,200,000`). At each quantum
boundary the ready process with the smallest `pass` runs (ties to lowest PID),
charging only CPU ticks actually consumed. A virtual-time floor tracks the
lowest active `pass` and is retained while the CPU is idle; new arrivals start
at the floor and waking processes resume at `max(saved_pass, floor)`.

```
./ossim workloads/stride_321.txt --sched stride --quantum 1 --no-paging --max-ticks 6 --gantt
sh tools/run_experiments.sh stride
```

## Deadlock recovery

With `--recover least-cpu` or `--recover most-held` (and `--deadlock-every N`)
each detection pass that finds a deadlock aborts one victim, recomputes the
deadlocked set and repeats until none is left. least-cpu picks the process
with the fewest CPU ticks used, most-held the one holding the most instances;
ties go to the name chosen less often, then the lower pid. Each victim is
printed as

```
RECOVER t=10 pid=2 name=B policy=least-cpu released=1 discarded_cpu=3 cycle_closed=7 delay=3
```

`cycle_closed` is the tick at which the last process of the victim's cycle
blocked, and `delay` is how long the deadlock lasted before it was broken.
With `--recover` the summary also gives the totals of the run, e.g.
`recover=least-cpu released_instances=6 discarded_cpu=12`.
`sh tools/run_experiments.sh recovery` runs both policies and a
detection-only control:

| Workload | Detection interval | Output |
|---|---|---|
| `workloads/deadlock_recovery_exp.txt` (four independent cycles) | 1, 5, 10, 20 | `results/recovery.csv`, one row per cycle in `results/recovery_cycles.csv` |
| the same, stopped at 79 ticks | 1, 5, 10, 20 | `results/recovery_cutoff.csv` |
| `workloads/deadlock_recovery_shared.txt` (one hub in two cycles) | 1 | `results/recovery_shared.csv` |

```
./ossim workloads/deadlock_recovery.txt --sched rr --quantum 2 --deadlock-every 1 --no-paging --recover least-cpu
```

## Workload generator

`gen/gen_workload.py` (Python 3, standard library only) writes a random
workload to stdout. The same arguments and seed always give the same file.

```
python3 gen/gen_workload.py --seed 1 --procs 10 > workloads/gen/gen_s1.txt
python3 gen/gen_workload.py --help
```

## Experiments

`tools/run_experiments.sh` runs the core experiments over 10 seeds and writes
CSV files to `results/` (one row per run, and `<exp>_mean.csv` averaged over
the seeds):

```
make
sh tools/run_experiments.sh all            # or: disk | sched | quantum | frames | stride | recovery
SEEDS="1 2 3" sh tools/run_experiments.sh sched
```

| Experiment | Question | Varied |
|---|---|---|
| `disk` | head movement and disk wait of the four disk schedulers | random vs localized requests |
| `sched` | waiting and response time of the six CPU schedulers | I/O length (I/O intensity) |
| `quantum` | context switches and response time of RR and MLFQ | time quantum q = 1, 2, 4, 8, 16 |
| `frames` | page-fault rate and CPU utilization, onset of thrashing | number of frames, FIFO/LRU/Clock |
| `stride` | cumulative CPU share convergence on tickets 3:2:1 (Theme 4) | Stride vs MLFQ, quantum 1..10, cutoffs 5..300 |
| `recovery` | recovery delay and CPU work discarded (Theme 8) | detection interval, victim policy |

## Extra disk tests

Besides the textbook queue, `tests/run.sh` checks hand-computed cases in
`workloads/disk_staggered.txt` (requests that arrive while the disk is busy:
FCFS 185, SSTF 130, SCAN 318, C-LOOK 160) and `workloads/disk_starvation.txt`
(SSTF serves a far request last, FCFS and SCAN do not), plus heads that start
at an edge. The hand computation is written at the top of each file.

## Generator options

The options set the arrival rate, CPU burst lengths, I/O intensity
(`--io-len`, `--disk-frac`), random or localized disk requests
(`--disk-pattern`, `--disk-spread`) and the locality of page references
(`--locality`, `--window`). With many processes and few frames, global
replacement can thrash so badly that nobody finishes before `--max-ticks`:
a page is evicted before its owner gets the CPU to use it.
