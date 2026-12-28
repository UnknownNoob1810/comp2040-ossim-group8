# ossim design and validation notes

`ossim` implements Theme 4 (Stride Scheduling) and Theme 8 (Deadlock Recovery). The sections below document their interfaces, hand checks and measured results.

Clock is checked on the textbook string with three frames (14 faults) and on `workloads/clock4.txt` with four frames (8 faults). The latter checks that a hit restores the reference bit before the next eviction and that the hand wraps after frame 3.

## Original team assignments (planning only)

| Member | Checkpoint 2 (Week 12) | Final submission and demo (Week 15) |
|---|---|---|
| TV1 — Memory | Implement LRU and Clock. Verify 15 FIFO and 12 LRU faults with three frames. Add a Clock test with a hand-computed fault count. | Measure how the number of frames affects page-fault rate and CPU utilization. |
| TV2 — Disk | Implement SSTF, SCAN and C-LOOK. Verify head movements of 236, 236 and 322 cylinders, respectively, and the FCFS baseline of 640. | Integrate the final build, run the full test suite and demonstrate how the head travels under each policy. |
| **PTHung-s — Workload generator and Theme 4** | Build the workload generator and verify its output by running generated files through `ossim`. Finalize the hand-computed 3:2:1 Stride schedule. | Implement Stride Scheduling, check the Gantt trace against `A B C A B A`, and compare per-process CPU shares with MLFQ. |
| **Nhi Trinh (nyla111) — Deadlock and Theme 8** | Prepare the two-process deadlock workload, calculate the victim under each policy and complete the Section 8.6.2 test case. Update the design note with memory and disk results and both theme plans. | Implement Deadlock Recovery, verify that the survivor resumes after resource release, and measure recovery delay and discarded CPU ticks. |

## Checkpoint 2 results

These fixtures were validated at Checkpoint 2, when `make test` passed 55 checks. The final suite passed 148 checks with zero skips or failures.

### Memory (`src/mem.c`)

Textbook reference string (Sec. 10.4), one process, three frames:

| Policy | Page faults | Source |
|---|---:|---|
| FIFO | 15 | textbook Sec. 10.4.2 |
| LRU | 12 | textbook Sec. 10.4.4 |
| Clock | 14 | hand-computed, trace in `workloads/paging_clock.txt` |

Clock lies between FIFO and LRU, as expected for an approximation of LRU. Belady's anomaly (`workloads/paging_belady.txt`): FIFO gets 9 faults with three frames and 10 with four, while LRU gets 10 and 8, so only FIFO gets worse with more frames.

### Disk (`src/disk.c`)

Textbook queue 98, 183, 37, 122, 14, 124, 65, 67 with the head at 53 (Sec. 11.2):

| Policy | Head movement (cylinders) |
|---|---:|
| FCFS | 640 |
| SSTF | 236 |
| SCAN, moving down | 236 |
| C-LOOK, moving up | 322 |

Further hand-computed cases: SCAN moving up 331, C-LOOK moving down 326, and heads that start at an edge. With requests that arrive while the disk is busy (`workloads/disk_staggered.txt`) the movements are FCFS 185, SSTF 130, SCAN 318 and C-LOOK 160. `workloads/disk_starvation.txt` shows SSTF serving a far request last (done at t=45), while FCFS and SCAN serve it by t=10 and t=20.

### Deadlock fixtures (`src/sync.c`)

| Workload | Expected | Result |
|---|---|---|
| `deadlock_8_6_2.txt` (textbook table) | P1..P4 deadlocked, P0 finishes | `DEADLOCK ... pids: 2 3 4 5`, 1/5 finish |
| `deadlock_8_6_2_safe.txt` (P2 requests 0 0 0) | no deadlock | 5/5 finish |
| `deadlock_recovery.txt` (two-process cycle) | A (5 CPU ticks) and B (3 CPU ticks) deadlocked | `pids: 1 2`, cpu 5 and 3 |

A process in ossim waits for one resource at a time, so P1's textbook request (2, 0, 2) is made as 2 of A first and 2 of C after that. With Available (0, 0, 0) this gives the same detection result.

## Theme 4 — Proportional-Share Scheduling

### Plan

Add `--sched stride` to the scheduler registry in `src/sched.c`. Extend the workload parser and process record with an optional positive integer `tickets` attribute (default 1). Tickets set each runnable process's target share of CPU service. Existing workloads and the default FCFS scheduler keep their current behavior.

At each quantum boundary, dispatch the ready process with the smallest virtual service counter (`pass`), breaking ties by lowest PID. Charge the running process for each CPU tick it actually consumes, including a partial quantum before blocking. Its charge per tick is inversely proportional to its tickets. Use a wide fixed-point counter, with a scale divisible by 1, 2 and 3 for the reference test, and bound ticket values so each charge is positive. Simultaneous initial arrivals start at zero. Maintain a virtual-time floor at the lowest active pass, retaining it while the CPU is idle. New arrivals start at that floor and waking processes resume at the greater of their saved pass and the floor.

Status: implemented in `src/sched.c`, `src/workload.c` and `include/process.h` with `STRIDE_SCALE = 7,207,200,000` (`lcm(1..16) * 10000`) and `MAX_TICKETS = 1,000,000`. All 19 Stride checks pass in `make test`, including the 3:2:1 Gantt trace (`A B C A B A`), late arrivals, partial quanta, wakeups above/below the floor, idle floor retention and page-fault non-charging. The experiment is done; its results are below.

### Hand-computed test

A, B and C arrive at tick 0 in PID order with 3, 2 and 1 tickets. Give each a CPU burst longer than six ticks. Disable paging and use a one-tick quantum. In normalized units with scale 6, each dispatch adds 2, 3 or 6 respectively.

| CPU tick | Selected process | Pass after tick (A, B, C) |
|---|---|---|
| 1 | A | 2, 0, 0 |
| 2 | B | 2, 3, 0 |
| 3 | C | 2, 3, 6 |
| 4 | A | 4, 3, 6 |
| 5 | B | 4, 6, 6 |
| 6 | A | 6, 6, 6 |

Assert the Gantt order `A B C A B A` and CPU service totals `3, 2, 1`. At the next decision all passes are equal, so A starts the next cycle.

### Experiment

How quickly does each process's cumulative CPU share approach its ticket share? Run the same three CPU-only processes under Stride and MLFQ, with paging off, base quantum 1 and bursts of 1,000 ticks each. Stop separate runs at 5, 10, 30, 100 and 300 elapsed ticks so all three processes remain runnable. From the per-process CSV, divide each process's `cpu_time` by total CPU service. Plot each share against its target (1/2, 1/3 or 1/6) and report the largest absolute error in percentage points at each cutoff. Use the six-tick trace to explain the short-run deviations in the demo.

### Experiment results

`sh tools/run_experiments.sh stride` on `workloads/stride_321.txt` (A=3, B=2, C=1 tickets; target shares 50.00%, 33.33%, 16.67%; `--no-paging`, base quantum 1):

| Cutoff | Stride CPU (A, B, C) | Stride shares (%) | Stride max err (pp) | MLFQ CPU (A, B, C) | MLFQ max err (pp) |
|---:|---|---|---:|---|---:|
| 5 | 2, 2, 1 | 40.0 / 40.0 / 20.0 | 10.00 | 3, 1, 1 | 13.33 |
| 10 | 5, 3, 2 | 50.0 / 30.0 / 20.0 | 3.33 | 4, 3, 3 | 13.33 |
| 30 | 15, 10, 5 | 50.0 / 33.3 / 16.7 | 0.00 | 10, 10, 10 | 16.67 |
| 100 | 50, 33, 17 | 50.0 / 33.0 / 17.0 | 0.33 | 34, 33, 33 | 16.33 |
| 300 | 150, 100, 50 | 50.0 / 33.3 / 16.7 | 0.00 | 100, 100, 100 | 16.67 |

Stride hits 0.00 pp error at every multiple of the 6-tick cycle (30 and 300 ticks) and stays within 0.33 pp at tick 100 (bounded by integer tick rounding). MLFQ ignores tickets and converges toward equal 1/3 shares, leaving a 16.67 pp error. Sweeping quantum `q` across 1, 2, 4 and 10 stretches the period to `6q` ticks, increasing short-run quantization error (up to 50.00 pp at tick 10 for `q=10`), while still reaching 0.00 pp (`q=1, 2, 10`) or 0.67 pp (`q=4`) by tick 300 (`results/stride_quantum.csv`).

## Theme 8 — Deadlock Recovery

### Plan

Add an optional `--recover least-cpu|most-held` used with a positive `--deadlock-every N`. With recovery disabled, retain the existing detection and reporting behavior. At each scheduled check, obtain the deadlocked set from `deadlock_check()` in `src/sync.c`. Select a blocked resource holder from that set. The least-CPU policy minimizes CPU ticks already consumed. The most-held policy maximizes the total number of allocated resource instances across types.

Use `kernel_abort()` to terminate one victim and release its allocations. Recompute the deadlocked set after the releases and wakeups before choosing another victim. A terminated PID is ineligible thereafter. For equal policy scores, prefer the workload name with fewer previous victim selections in this run, then the lower PID. This also avoids repeatedly penalizing the same named job on ties if it appears in several episodes. Trace the detection tick, victim, policy, released instances and discarded CPU ticks.

Status: implemented in `src/sync.c`. All hand-computed cases below pass in `make test`, including the least-cpu tie on the Sec. 8.6.2 table (P1..P4 have each used 6 CPU ticks, so P1, the lowest pid, is aborted). The experiment is done; its results are at the end of this section.

### Hand-computed tests

Use the five-process detection example from textbook Section 8.6.2 as a detector fixture. Each triple is ordered by resource type (A, B, C). Available starts at (0, 0, 0).

| Textbook process | Allocation | Outstanding request |
|---|---|---|
| P0 | 0, 1, 0 | 0, 0, 0 |
| P1 | 2, 0, 0 | 2, 0, 2 |
| P2 | 3, 0, 3 | 0, 0, 1 |
| P3 | 2, 1, 1 | 1, 0, 0 |
| P4 | 0, 0, 2 | 0, 0, 2 |

First set P2's request to (0, 0, 0). A valid simulated completion order is P0, P2, P1, P3, P4, so expect no victim. Restore the table's P2 request. Only P0 can finish, leaving work (0, 1, 0) and a deadlocked set of P1, P2, P3 and P4. Most-held selects P2 (six instances). Releasing its allocation allows the remaining requests to complete. Use textbook labels in the assertion and map them to the simulator's one-based PIDs.

For an end-to-end policy test, construct a reachable two-process cycle. A has consumed 5 CPU ticks, holds two units of R and waits for S. B has consumed 3 CPU ticks, holds the only unit of S and waits for one unit of R. Both units of R are allocated. Give each process enough instructions to release its resources after its pending request succeeds.

| Policy | Victim | CPU ticks discarded | Expected survivor |
|---|---|---:|---|
| least-cpu | B | 3 | A obtains S and finishes |
| most-held | A | 5 | B obtains R and finishes |

Check that exactly one process is aborted, that the survivor finishes, and that the next detection pass finds no deadlock.

### Experiment

How does detection frequency affect recovery delay, and which policy discards less CPU work? Use fixed workloads with several independent two-process cycles. Vary which holder has consumed more CPU before blocking. Hold workload, RR scheduler, quantum 2 and disabled paging constant. Run both policies with detection intervals of 1, 5, 10 and 20 ticks. Include a detection-only control with a fixed tick limit.

For each cycle, record when the last request closes the cycle and when recovery breaks it. Report median and maximum delay in ticks, total victim CPU ticks discarded, number aborted and number successfully completed. Mark unresolved cycles at the cutoff. For the demo, replay the two-process test under both policies and show the release that lets the survivor proceed.

### Experiment results

`sh tools/run_experiments.sh recovery` on `workloads/deadlock_recovery_exp.txt`: four independent two-process cycles that close at ticks 9, 31, 52 and 78. RR, quantum 2, no paging, `--max-ticks 120`. Delay is the tick of the abort minus the tick the cycle closed.

| Policy | Interval | Median delay | Max delay | Checks | CPU discarded | Aborted | Finished | Unresolved cycles |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| detection only | 1 | - | - | 119 | 0 | 0 | 0/8 | 4 |
| least-cpu | 1 | 0 | 0 | 79 | 10 | 4 | 4/8 | 0 |
| least-cpu | 5 | 2.5 | 4 | 16 | 10 | 4 | 4/8 | 0 |
| least-cpu | 10 | 5 | 9 | 8 | 10 | 4 | 4/8 | 0 |
| least-cpu | 20 | 8.5 | 11 | 4 | 10 | 4 | 4/8 | 0 |
| most-held | 1 | 0 | 0 | 79 | 30 | 4 | 4/8 | 0 |
| most-held | 5 | 2.5 | 4 | 16 | 30 | 4 | 4/8 | 0 |
| most-held | 10 | 5 | 9 | 8 | 30 | 4 | 4/8 | 0 |
| most-held | 20 | 8.5 | 11 | 4 | 30 | 4 | 4/8 | 0 |

The delay depends only on the detection interval: a cycle waits until the next check, so the delay is below the interval and grows with it. The policy decides only the victim. A deadlocked process uses no CPU while it waits, so the discarded CPU is the same at every interval.

In independent cycles one victim is always enough, so least-cpu discards the least work. In `workloads/deadlock_recovery_shared.txt` it does not: aborting A leaves Hub and B deadlocked, so B is aborted as well (6 CPU ticks, 1/3 finish), while most-held breaks both cycles with Hub alone (5 CPU ticks, 2/3 finish).

Hand-computed checks (in `make test`), at intervals 1, 5 and 20:

| Workload | Policy | Victims | CPU discarded | Finished |
|---|---|---|---:|---:|
| `deadlock_recovery_exp.txt` | least-cpu | B1, A2, B3, A4 | 2+3+1+4 = 10 | 4/8 |
| | most-held | A1, A2, A3, B4 | 8+3+10+9 = 30 | 4/8 |
| `deadlock_recovery_shared.txt` | least-cpu | A, B | 3+3 = 6 | 1/3 |
| | most-held | Hub | 5 | 2/3 |

`workloads/deadlock_cycles.txt` is a second set of four cycles, checked at interval 5: least-cpu discards 12 CPU ticks and most-held 16. On the two-process cycle, which closes at t=7, detection every 1, 5 and 20 ticks gives delays 0, 3 and 13. The guard is checked with two jobs that deadlock three times with equal scores: the victims are pids 1, 4 and 5.
