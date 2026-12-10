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
| Checkpoint 2 | workload generator `tools/gen_workload.py` | done, tests pass |

Scheduler checks use `workloads/arrivals.txt` with `--quantum 2 --no-paging`.
The hand-computed Clock trace is in `workloads/paging_clock.txt`.

## Workload generator

`tools/gen_workload.py` (Python 3, standard library only) writes a random
workload to stdout. The same arguments and seed always give the same file.

```
python3 tools/gen_workload.py --seed 1 --procs 10 > workloads/gen_s1.txt
python3 tools/gen_workload.py --help
```

The options set the arrival rate, CPU burst lengths, I/O intensity
(`--io-len`, `--disk-frac`), random or localized disk requests
(`--disk-pattern`, `--disk-spread`) and the locality of page references
(`--locality`, `--window`). With many processes and few frames, global
replacement can thrash so badly that nobody finishes before `--max-ticks`:
a page is evicted before its owner gets the CPU to use it.
