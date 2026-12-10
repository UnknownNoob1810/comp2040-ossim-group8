# Checkpoint 2 design note

The group will extend `ossim` with Stride Scheduling and Deadlock Recovery. The options below are proposed interfaces.

## Team assignments

| Member | Checkpoint 2 (Week 12) | Final submission and demo (Week 15) |
|---|---|---|
| TV1 — Memory | Implement LRU and Clock. Verify 15 FIFO and 12 LRU faults with three frames. Add a Clock test with a hand-computed fault count. | Measure how the number of frames affects page-fault rate and CPU utilization. |
| TV2 — Disk | Implement SSTF, SCAN and C-LOOK. Verify head movements of 236, 236 and 322 cylinders, respectively, and the FCFS baseline of 640. | Integrate the final build, run the full test suite and demonstrate how the head travels under each policy. |
| **PTHung-s — Workload generator and Theme 4** | Build the workload generator and verify its output by running generated files through `ossim`. Finalize the hand-computed 3:2:1 Stride schedule. | Implement Stride Scheduling, check the Gantt trace against `A B C A B A`, and compare per-process CPU shares with MLFQ. |
| TV4 — Deadlock and Theme 8 | Prepare the two-process deadlock workload, calculate the victim under each policy and complete the Section 8.6.2 test case. Update the design note with memory and disk results and both theme plans. | Implement Deadlock Recovery, verify that the survivor resumes after resource release, and measure recovery delay and discarded CPU ticks. |

## Theme 4 — Proportional-Share Scheduling

### Plan

Add `--sched stride` to the scheduler registry in `src/sched.c`. Extend the workload parser and process record with an optional positive integer `tickets` attribute (default 1). Tickets set each runnable process's target share of CPU service. Existing workloads and the default FCFS scheduler keep their current behavior.

At each quantum boundary, dispatch the ready process with the smallest virtual service counter (`pass`), breaking ties by lowest PID. Charge the running process for each CPU tick it actually consumes, including a partial quantum before blocking. Its charge per tick is inversely proportional to its tickets. Use a wide fixed-point counter, with a scale divisible by 1, 2 and 3 for the reference test, and bound ticket values so each charge is positive. Simultaneous initial arrivals start at zero. Maintain a virtual-time floor at the lowest active pass, retaining it while the CPU is idle. New arrivals start at that floor and waking processes resume at the greater of their saved pass and the floor.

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

## Theme 8 — Deadlock Recovery

### Plan

Add an optional `--recover least-cpu|most-held` used with a positive `--deadlock-every N`. With recovery disabled, retain the existing detection and reporting behavior. At each scheduled check, obtain the deadlocked set from `deadlock_check()` in `src/sync.c`. Select a blocked resource holder from that set. The least-CPU policy minimizes CPU ticks already consumed. The most-held policy maximizes the total number of allocated resource instances across types.

Use `kernel_abort()` to terminate one victim and release its allocations. Recompute the deadlocked set after the releases and wakeups before choosing another victim. A terminated PID is ineligible thereafter. For equal policy scores, prefer the workload name with fewer previous victim selections in this run, then the lower PID. This also avoids repeatedly penalizing the same named job on ties if it appears in several episodes. Trace the detection tick, victim, policy, released instances and discarded CPU ticks.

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
