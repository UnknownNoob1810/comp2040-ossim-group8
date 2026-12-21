# COMP2040 Final Demo Script & Q&A Guide (10 Minutes)

Run all commands from the repository root (`comp2040-ossim-group8/`) on Linux, macOS, or WSL.

> **Before starting:** have `make` already tested once so you can run a clean rebuild live in ~1 second.

---

## Suggested 10-Minute Pacing (4 Members)

| Time | Presenter | Segment | Key takeaway |
|---|---|---|---|
| 0:00 – 1:30 | Member 1 (Core/Disk) | Build + architecture + full test suite | Clean `-std=c99 -Wall -Wextra -Werror` build; all 102 checks pass (0 skipped). |
| 1:30 – 3:30 | Member 2 (Core/Memory) | Core highlights (MLFQ/SRTF, LRU/Clock, Belady, SSTF/SCAN/C-LOOK) | Textbook & hand-computed numbers match; Belady appears on FIFO only. |
| 3:30 – 6:30 | `PTHung-s` (Theme 4) | Stride Scheduling live demo | Exact `A B C A B A` Gantt, 300-tick convergence vs MLFQ, quantum/floor behavior. |
| 6:30 – 9:30 | `Nhi Trinh` (Theme 8) | Deadlock Recovery live demo | Control vs `least-cpu` vs `most-held`, Sec. 8.6.2, and overlapping-hub contrast. |
| 9:30 – 10:00 | All | Wrap-up & backward compatibility | Both themes are opt-in via CLI; ready for Q&A. |

*(Every member should review the Q&A section below, because instructors may ask any member about any subsystem.)*

---

## Live Demo Commands

### 1. Clean Build & Full Test Suite
```bash
make clean && make
make test
```
*(If running on Windows/WSL with CRLF line endings: `tr -d '\r' < tests/run.sh | sh`.)*
**Point out:** zero warnings under `-Werror`; `102 passed, 0 skipped, 0 failed`.

### 2. Core Highlights (Pick 2–3 Quickly)
```bash
# Paging textbook counts + Belady's anomaly (FIFO 9 -> 10, LRU 10 -> 8)
./ossim workloads/paging_p1.txt --frames 3 --replace fifo | grep page_faults
./ossim workloads/paging_p1.txt --frames 3 --replace clock | grep page_faults
./ossim workloads/paging_p1.txt --frames 3 --replace lru | grep page_faults
./ossim workloads/paging_belady.txt --frames 3 --replace fifo | grep page_faults
./ossim workloads/paging_belady.txt --frames 4 --replace fifo | grep page_faults
./ossim workloads/paging_belady.txt --frames 4 --replace lru | grep page_faults

# Disk textbook counts (640, 236, 236, 322)
for d in fcfs sstf scan clook; do
    dir=up; [ "$d" = scan ] && dir=down
    printf "%-6s " "$d"
    ./ossim workloads/disk_textbook.txt --no-paging --head 53 --direction "$dir" --disk "$d" | grep head_movement
done
```

### 3. Theme 4 — Stride Scheduling
```bash
# (a) 6-tick hand-computed trace: A B C A B A, CPU totals 3, 2, 1
./ossim workloads/stride_321.txt --sched stride --quantum 1 --no-paging --max-ticks 6 --gantt

# (b) 7 ticks: all passes tie at tick 6, so A (lowest PID) starts cycle 2 ([5-6] P1)
./ossim workloads/stride_321.txt --sched stride --quantum 1 --no-paging --max-ticks 7 --gantt | grep "P1 |"

# (c) 300-tick convergence: Stride (150/100/50 = exact 3:2:1) vs MLFQ (100/100/100 = 1:1:1)
./ossim workloads/stride_321.txt --sched stride --quantum 1 --no-paging --max-ticks 300 --csv -
./ossim workloads/stride_321.txt --sched mlfq   --quantum 1 --no-paging --max-ticks 300 --csv -
```
**Point out:** `tickets=<n>` defaults to `1`, so existing workloads (`workloads/basic.txt`) still work unchanged without `tickets=`.

### 4. Theme 8 — Deadlock Recovery
```bash
# (a) Detection-only control: A (5 CPU, 2 R) and B (3 CPU, 1 S) stall; no RECOVER line
./ossim workloads/deadlock_recovery.txt --sched rr --quantum 2 --deadlock-every 1 --max-ticks 60 --no-paging

# (b) least-cpu with --trace: aborts B (3 CPU), grants S to A, A finishes
./ossim workloads/deadlock_recovery.txt --sched rr --quantum 2 --deadlock-every 1 --recover least-cpu --max-ticks 60 --no-paging --trace

# (c) most-held with --trace: aborts A (2 instances, 5 CPU), grants R to B, B finishes
./ossim workloads/deadlock_recovery.txt --sched rr --quantum 2 --deadlock-every 1 --recover most-held --max-ticks 60 --no-paging --trace

# (d) Textbook Sec. 8.6.2 (P2 = pid 3 holds 6 instances -> aborted, 4/5 finish)
./ossim workloads/deadlock_8_6_2.txt --sched rr --quantum 2 --deadlock-every 1 --recover most-held --max-ticks 80 --no-paging | grep -E "DEADLOCK|RECOVER|finished="

# (e) Overlapping-hub contrast: most-held kills 1 victim (5 CPU) vs least-cpu kills 2 victims (6 CPU)
./ossim workloads/deadlock_recovery_shared.txt --sched rr --quantum 2 --deadlock-every 1 --recover most-held --max-ticks 40 --no-paging | grep -E "RECOVER|finished=|discarded_cpu"
./ossim workloads/deadlock_recovery_shared.txt --sched rr --quantum 2 --deadlock-every 1 --recover least-cpu --max-ticks 40 --no-paging | grep -E "RECOVER|finished=|discarded_cpu"
```

---

## Likely Q&A Questions & Crisp Answers

### Theme 4 — Stride Scheduling
1. **Why is `STRIDE_SCALE = 7,207,200,000` instead of a small number like `10,000`?**
   `720,720 = lcm(1..16)` multiplied by `10,000`. It divides evenly by `1..16` and `10,000` (so `3:2:1` has zero rounding error), keeps every stride strictly positive (`>= 7,207`) up to `MAX_TICKETS = 1,000,000`, and still fits inside `uint64_t` even if a 1-ticket process ran for `INT_MAX` ticks (`2.15e9 * 7.21e9 < 1.84e19`).
2. **What happens if a process arrives late or wakes up after sleeping on I/O?**
   We maintain a virtual-time floor `stride_floor` equal to the minimum `pass` among active (`RUNNING` + `READY`) processes, retained while the CPU is idle. New arrivals start at `stride_floor` (so they cannot monopolize the CPU by starting at `0`), and waking processes resume at `max(saved_pass, stride_floor)` (so a long sleeper cannot hoard CPU credit, and a high-pass short sleeper cannot reset its pass downward to cheat).
3. **Why wasn't a process charged for a page fault?**
   In `src/kernel.c`, `execute_tick()` returns early on a page fault before calling `sched->on_tick(p)`, charging the tick to `cpu_kernel_ticks` instead of `p->cpu_time`. Stride increments `p->pass` only in `stride_on_tick()`, so processes are charged strictly for CPU ticks actually consumed (including partial quanta before blocking).
4. **Why did you implement Stride instead of Lottery (or both)?**
   The handout allows one or both. Stride is deterministic with bounded short-run error (`O(quantum)`), making it easy to verify by hand (`A B C A B A`) and giving tight convergence without the variance of random draws.
5. **What does `stride_should_preempt()` do if the running process still has the smallest `pass` (or ties with the lowest PID) when its quantum ends?**
   It resets `quantum_used = 0` and returns `false`, avoiding a spurious preempt/re-dispatch of the same process (matching `rr_should_preempt` and `prio_should_preempt`). If a ready process ties on `pass` with a *lower* PID, `stride_before()` returns `true` and the running process yields.

### Theme 8 — Deadlock Recovery
6. **How do you guarantee the same process isn't picked as victim every time?**
   A terminated PID is permanently ineligible because `state == P_TERMINATED`. Across repeated episodes, `src/sync.c` counts prior victim selections keyed by workload `name`. Whenever two candidates tie on the policy score (`cpu_time` for `least-cpu`, total `allocated` instances for `most-held`), we pick the name with fewer prior selections first, then break remaining ties by lowest PID.
7. **Why did `discarded_cpu` stay constant (`10` and `30`) across detection intervals `1, 5, 10, 20`?**
   In `ossim`, a blocked process (`P_WAITING`) stops consuming CPU while waiting, and recovery aborts only the victim (it does not roll back other running processes to a checkpoint). Therefore, in independent cycles, longer intervals trade **higher recovery delay, higher block time, and risk of leaving cycles unresolved at `--max-ticks`** against **fewer `deadlock_check()` invocations** (`79 → 16 → 8 → 4`), rather than increasing discarded CPU.
8. **Is `least-cpu` always better than `most-held`?**
   No. `least-cpu` is locally greedy. On `workloads/deadlock_recovery_shared.txt`, `Hub` holds both `R` and `S` (2 instances, 5 CPU) while `A` and `B` each hold `1` unit of `T` (3 CPU each) and `Hub` wants `2` of `T`. `least-cpu` aborts both `A` and `B` (`6` CPU lost, `1/3` finished), whereas `most-held` aborts only `Hub` (`5` CPU lost, `2/3` finished).
9. **Why do you recompute `find_deadlocked()` inside a `while` loop after each abort?**
   Aborting one victim may not break a deadlock (either because two independent cycles coexist at the same tick, or because a hub still needs another instance as in `deadlock_recovery_shared.txt`). Recomputing after `kernel_abort()` ensures all synchronous releases and wakeups settle before deciding whether another victim is required. Termination is guaranteed because each iteration terminates one distinct process (`<= MAX_PROCS`).
10. **What about `P1` in Sec. 8.6.2 needing `(2, 0, 2)` when `ossim` only waits on one resource at a time?**
    `P1` runs `acquire A 2` followed by `acquire C 2`. With `Available = (0, 0, 0)` (and `(0, 1, 0)` after `P0` finishes), `P1` blocks on `A 2`, producing the exact same deadlocked set `{P1, P2, P3, P4}` (PIDs `2 3 4 5`). When `P2` is aborted, `P1` receives `A 2` and briefly blocks on `C 2` until `P4` finishes and releases `C`.
