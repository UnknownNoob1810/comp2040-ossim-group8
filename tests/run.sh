#!/bin/sh
# Tests against hand-computed textbook numbers. Extend this file as you
# implement policies (e.g. SJF/SRTF/PRIO/MLFQ on arrivals.txt, your own
# paging and disk workloads).
#
# A check whose command stops with "not implemented yet" prints SKIP: the
# expected value is already here, waiting for your implementation. Every SKIP
# must have become PASS by the deadline of its checkpoint.
BIN=./ossim
fail=0; pass=0; skip=0

check() {   # check <description> <command> <expected-word>
    out=$($2 2>&1) || true
    if echo "$out" | grep -q "not implemented yet"; then
        echo "SKIP  $1"; skip=$((skip + 1))
    elif echo "$out" | grep -qw -- "$3"; then
        echo "PASS  $1"; pass=$((pass + 1))
    else
        echo "FAIL  $1"; echo "      expected: $3"; echo "$out" | sed 's/^/      /'; fail=1
    fi
}

check_fixed() {   # check_fixed <description> <command> <literal-substring>
    out=$($2 2>&1) || true
    if echo "$out" | grep -qF -- "$3"; then
        echo "PASS  $1"; pass=$((pass + 1))
    else
        echo "FAIL  $1"; echo "      expected: $3"; echo "$out" | sed 's/^/      /'; fail=1
    fi
}

# --- reference policies (must pass from day one) --------------------------
check "FCFS textbook example: avg waiting 17.00" \
      "$BIN workloads/basic.txt --sched fcfs --no-paging" "avg_waiting=17.00"

check "RR q=4 textbook example: avg waiting 5.67" \
      "$BIN workloads/basic.txt --sched rr --quantum 4 --no-paging" "avg_waiting=5.67"

check "RR q=4: context switches = 4 (P1,P2,P3,P1)" \
      "$BIN workloads/basic.txt --sched rr --quantum 4 --no-paging" "context_switches=4"

check "Paging: P1 alone, FIFO, 3 frames -> 15 faults (textbook Sec. 10.4.2)" \
      "$BIN workloads/paging_p1.txt --frames 3 --replace fifo" "page_faults=15"

check "Disk: FCFS, head 53 -> 640 cylinders (textbook Sec. 11.2.1)" \
      "$BIN workloads/disk_textbook.txt --no-paging --head 53 --disk fcfs" "head_movement=640"

check "Producer/consumer completes" \
      "$BIN workloads/producer_consumer.txt --sched rr --quantum 2 --no-paging" "finished=2/2"

check "Deadlock workload without detection: A and B stall, C finishes" \
      "$BIN workloads/deadlock.txt --sched rr --quantum 2 --max-ticks 60 --no-paging" "finished=1/3"

check "Mixed workload finishes" \
      "$BIN workloads/mixed.txt --sched rr --quantum 3 --frames 6" "finished=4/4"

check "Mixed workload finishes with 1 frame (faults wait for a frame)" \
      "$BIN workloads/mixed.txt --sched rr --quantum 3 --frames 1" "finished=4/4"

# --- checkpoint 1 ----------------------------------------------------------
check "Deadlock detection reports A and B (pids 1 2)" \
      "$BIN workloads/deadlock.txt --sched rr --quantum 2 --deadlock-every 5 --max-ticks 60 --no-paging" "pids: 1 2"

# --- checkpoint 2: deadlock fixtures for Theme 8 --------------------------
# Textbook Sec. 8.6.2 (hand computation at the top of each file).
DL862="--sched rr --quantum 2 --deadlock-every 1 --max-ticks 80 --no-paging"
check "Sec. 8.6.2: P1..P4 deadlocked, P0 finishes (pids 2 3 4 5)" \
      "$BIN workloads/deadlock_8_6_2.txt $DL862" "pids: 2 3 4 5"
check "Sec. 8.6.2: P0 is the only process that finishes" \
      "$BIN workloads/deadlock_8_6_2.txt $DL862" "finished=1/5"
check "Sec. 8.6.2 with P2's request 0 0 0: no deadlock, all finish" \
      "$BIN workloads/deadlock_8_6_2_safe.txt $DL862" "finished=5/5"

# Two-process cycle for Deadlock Recovery: A (5 CPU ticks) and B (3 CPU
# ticks) block on each other. Recovery tests use the cpu column.
DLREC="$BIN workloads/deadlock_recovery.txt --sched rr --quantum 2 --deadlock-every 1 --max-ticks 60 --no-paging"
check "Recovery workload: detection reports A and B (pids 1 2)" "$DLREC" "pids: 1 2"
TMPCSV=${TMPDIR:-/tmp}/ossim_dl_$$.csv
$DLREC --csv "$TMPCSV" >/dev/null 2>&1 || true
cpus=$(awk -F, 'NR > 1 { printf "%s=%s ", $2, $9 }' "$TMPCSV" 2>/dev/null)
rm -f "$TMPCSV"
if [ "$cpus" = "A=5 B=3 " ]; then
    echo "PASS  Recovery workload: A used 5 CPU ticks, B used 3 before blocking"; pass=$((pass + 1))
else
    echo "FAIL  Recovery workload: CPU ticks before blocking"
    echo "      expected: A=5 B=3"; echo "      got:      $cpus"; fail=1
fi

# --- final phase: Theme 8, deadlock recovery (--recover) -------------------
# Two-process cycle (hand computation in DESIGN.md and at the top of the file):
#   least-cpu -> B (3 CPU ticks discarded), A gets S and finishes
#   most-held -> A (holds 2 instances), B gets R and finishes
check "Recovery least-cpu: victim is B (pid 2)" "$DLREC --recover least-cpu" "pid=2"
check "Recovery least-cpu: 3 CPU ticks discarded" "$DLREC --recover least-cpu" "discarded_cpu=3"
check "Recovery least-cpu: survivor A gets S after the release" \
      "$DLREC --recover least-cpu --trace" "P1 granted 1 of 'S'"
check "Recovery least-cpu: A finishes" "$DLREC --recover least-cpu" "finished=1/2"
check "Recovery least-cpu: exactly one process aborted" "$DLREC --recover least-cpu" "aborted=1"
check "Recovery most-held: victim is A (pid 1)" "$DLREC --recover most-held" "pid=1"
check "Recovery most-held: 5 CPU ticks discarded" "$DLREC --recover most-held" "discarded_cpu=5"
check "Recovery most-held: survivor B gets R after the release" \
      "$DLREC --recover most-held --trace" "P2 granted 1 of 'R'"
check "Recovery most-held: B finishes" "$DLREC --recover most-held" "finished=1/2"
check "Recovery most-held: exactly one process aborted" "$DLREC --recover most-held" "aborted=1"
for pol in least-cpu most-held; do
    out=$($DLREC --recover $pol 2>&1) || true
    nd=$(echo "$out" | grep -c '^DEADLOCK'); nr=$(echo "$out" | grep -c '^RECOVER')
    if [ "$nd" = 1 ] && [ "$nr" = 1 ]; then
        echo "PASS  Recovery $pol: one deadlock, one victim, none left afterwards"; pass=$((pass + 1))
    else
        echo "FAIL  Recovery $pol: one deadlock, one victim, none left afterwards"
        echo "      expected: 1 DEADLOCK and 1 RECOVER line"; echo "      got:      $nd and $nr"; fail=1
    fi
done

# Textbook Sec. 8.6.2 table: most-held aborts P2 (pid 3, 3 A + 3 C = 6
# instances), then P1, P3 and P4 get their requests and finish.
check "Recovery Sec. 8.6.2 most-held: victim is P2 (pid 3)" \
      "$BIN workloads/deadlock_8_6_2.txt $DL862 --recover most-held" "pid=3"
check "Recovery Sec. 8.6.2 most-held: 6 instances released" \
      "$BIN workloads/deadlock_8_6_2.txt $DL862 --recover most-held" "released=6"
check "Recovery Sec. 8.6.2 most-held: the other four finish" \
      "$BIN workloads/deadlock_8_6_2.txt $DL862 --recover most-held" "finished=4/5"
# least-cpu: P1..P4 have all used 6 CPU ticks, so the tie goes to the lower
# pid, P1 (pid 2).
check "Recovery Sec. 8.6.2 least-cpu: tie goes to P1 (pid 2)" \
      "$BIN workloads/deadlock_8_6_2.txt $DL862 --recover least-cpu" "pid=2"
check "Recovery Sec. 8.6.2 least-cpu: the other four finish" \
      "$BIN workloads/deadlock_8_6_2.txt $DL862 --recover least-cpu" "finished=4/5"
check "Recovery on the safe table: nobody aborted" \
      "$BIN workloads/deadlock_8_6_2_safe.txt $DL862 --recover most-held" "aborted=0"

# Recovery delay on the two-process cycle. The cycle closes at t=7 (A asks
# for S, B already waits for R). Detection runs at the end of every tick
# t > 0 with t % N == 0, so the first check at or after t=7 is at
#   N=1: t=7 (delay 0)   N=5: t=10 (delay 3)   N=20: t=20 (delay 13)
DLRECT="$BIN workloads/deadlock_recovery.txt --sched rr --quantum 2 --max-ticks 60 --no-paging --recover least-cpu"
check "Recovery delay: the cycle closes at t=7" "$DLRECT --deadlock-every 1" "cycle_closed=7"
check "Recovery delay: every 1 tick -> delay 0" "$DLRECT --deadlock-every 1" "delay=0"
check "Recovery delay: every 5 ticks -> recovery at t=10, delay 3" "$DLRECT --deadlock-every 5" "delay=3"
check "Recovery delay: every 20 ticks -> recovery at t=20, delay 13" "$DLRECT --deadlock-every 20" "delay=13"

# Four independent cycles (hand computation at the top of the file):
#   least-cpu aborts Y1 X2 Y3 X4, 3+3+3+3 = 12 CPU ticks discarded
#   most-held aborts X1 X2 X3 X4, 5+3+5+3 = 16 CPU ticks discarded
# and in both cases the other 6 processes finish.
CYC="$BIN workloads/deadlock_cycles.txt --sched rr --quantum 2 --no-paging --max-ticks 400 --deadlock-every 5"
for case in "least-cpu Y1,X2,Y3,X4 12" "most-held X1,X2,X3,X4 16"; do
    set -- $case
    out=$($CYC --recover "$1" 2>&1) || true
    victims=$(echo "$out" | sed -n 's/^RECOVER .* name=\([^ ]*\) .*/\1/p' | paste -sd, -)
    total=$(echo "$out" | sed -n 's/^RECOVER .* discarded_cpu=\([0-9]*\).*/\1/p' | awk '{ s += $1 } END { print s + 0 }')
    if [ "$victims" = "$2" ] && [ "$total" = "$3" ]; then
        echo "PASS  Four cycles, $1: victims $2, $3 CPU ticks discarded"; pass=$((pass + 1))
    else
        echo "FAIL  Four cycles, $1: victims and CPU ticks discarded"
        echo "      expected: $2 and $3"; echo "      got:      $victims and $total"; fail=1
    fi
    check "Four cycles, $1: the other 6 processes finish" "$CYC --recover $1" "finished=6/10"
done
check "Four cycles, detection only: only the 2 bg processes finish" "$CYC" "finished=2/10"

check "Four cycles, least-cpu: summary totals" "$CYC --recover least-cpu" \
      "recover=least-cpu released_instances=6 discarded_cpu=12"
check "Four cycles, most-held: summary totals" "$CYC --recover most-held" \
      "recover=most-held released_instances=8 discarded_cpu=16"

# Two more recovery workloads (hand computation at the top of each file).
# deadlock_recovery_exp.txt: four cycles, one after another.
#   least-cpu aborts B1 A2 B3 A4, 2+3+1+4 = 10 CPU ticks discarded
#   most-held aborts A1 A2 A3 B4, 8+3+10+9 = 30 CPU ticks discarded
# deadlock_recovery_shared.txt: Hub holds R and S, A and B hold one T each,
# and Hub waits for both T.
#   most-held aborts Hub, 5 CPU ticks; A and B finish
#   least-cpu aborts A, which is not enough, then B, 3+3 = 6; Hub finishes
for case in "exp least-cpu B1,A2,B3,A4 10 4/8" "exp most-held A1,A2,A3,B4 30 4/8" \
            "shared least-cpu A,B 6 1/3" "shared most-held Hub 5 2/3"; do
    set -- $case
    for n in 1 5 20; do
        out=$($BIN workloads/deadlock_recovery_$1.txt --sched rr --quantum 2 --no-paging \
              --deadlock-every $n --recover "$2" --max-ticks 400 2>&1) || true
        victims=$(echo "$out" | sed -n 's/^RECOVER .* name=\([^ ]*\) .*/\1/p' | paste -sd, -)
        got="$victims $(echo "$out" | sed -n 's/.*recover=.* discarded_cpu=\([0-9]*\).*/\1/p') \
$(echo "$out" | sed -n 's/.*finished=\([0-9/]*\).*/\1/p')"
        if [ "$got" = "$3 $4 $5" ]; then
            echo "PASS  Recovery $1, $2, every $n: victims $3, $4 CPU ticks, finished $5"; pass=$((pass + 1))
        else
            echo "FAIL  Recovery $1, $2, every $n"
            echo "      expected: $3 $4 $5"; echo "      got:      $got"; fail=1
        fi
    done
done

# Recovery runs at the end of a tick, so what a woken survivor does in zero
# time happens at now + 1, the same as when the CPU ends an op.
#   A: acquire R, cpu 2, acquire S (blocks), release S, release R
#   B: acquire S, cpu 1, acquire R (blocks), release R, release S
# RR q=1: A runs ticks 0 and 2, B tick 1. A blocks at the end of tick 2 and
# closes the cycle; least-cpu aborts B (1 CPU tick) in that check, A gets S,
# releases and terminates at the end of tick 2: finish = 3.
RT=${TMPDIR:-/tmp}/ossim_rec_$$
cat > "$RT.a.txt" <<'EOF'
resource R 1
resource S 1
process A arrive=0 pages=1
    acquire R
    cpu 2
    acquire S
    release S
    release R
end
process B arrive=0 pages=1
    acquire S
    cpu 1
    acquire R
    release R
    release S
end
EOF
$BIN "$RT.a.txt" --sched rr --quantum 1 --deadlock-every 1 --recover least-cpu --max-ticks 20 \
     --no-paging --csv "$RT.csv" >/dev/null 2>&1 || true
afin=$(awk -F, '$2 == "A" { print $5 }' "$RT.csv" 2>/dev/null)
if [ "$afin" = 3 ]; then
    echo "PASS  Recovery: survivor with no CPU op left finishes at the end of the tick (finish=3)"; pass=$((pass + 1))
else
    echo "FAIL  Recovery: survivor with no CPU op left finishes at the end of the tick"
    echo "      expected: finish=3"; echo "      got:      finish=$afin"; fail=1
fi

# The same cycle, but A makes a disk request right after it gets S. The
# request is made at the end of tick 2 and starts at once, so it waits 0.
cat > "$RT.d.txt" <<'EOF'
resource R 1
resource S 1
process A arrive=0 pages=1
    acquire R
    cpu 2
    acquire S
    disk 0
    release S
    release R
end
process B arrive=0 pages=1
    acquire S
    cpu 1
    acquire R
    release R
    release S
end
EOF
check "Recovery: a disk request of the survivor starts at once (avg_disk_wait=0.00)" \
      "$BIN $RT.d.txt --sched rr --quantum 1 --deadlock-every 1 --recover least-cpu --no-paging --seek-cost 0 --transfer-cost 2 --max-ticks 20" \
      "avg_disk_wait=0.00"

# most-held adds the instances of every resource in 64 bits: A holds
# 3 x 10^9 instances, more than INT_MAX. B holds R4 and asks for 1 of R1.
cat > "$RT.b.txt" <<'EOF'
resource R1 1000000000
resource R2 1000000000
resource R3 1000000000
resource R4 1
process A arrive=0 pages=1
    acquire R1 1000000000
    acquire R2 1000000000
    acquire R3 1000000000
    cpu 2
    acquire R4 1
    cpu 1
end
process B arrive=0 pages=1
    acquire R4 1
    cpu 3
    acquire R1 1
    cpu 1
end
EOF
check "Recovery most-held: 3 x 10^9 held instances do not overflow" \
      "$BIN $RT.b.txt --sched rr --quantum 1 --deadlock-every 1 --recover most-held --no-paging --max-ticks 20" \
      "released=3000000000"
# Victim guard. Jobs X and Y run three times (pids 1-2, 3-4, 5-6), and each
# time they deadlock with equal CPU (2 ticks) and one instance each, so the
# score is always a tie:
#   episode 1: nobody was chosen before -> lower pid, X (pid 1)
#   episode 2: X was chosen once        -> Y (pid 4)
#   episode 3: both were chosen once    -> lower pid, X (pid 5)
{
    echo "resource R 1"; echo "resource S 1"
    for t in 0 20 40; do
        printf 'process X arrive=%d pages=1\n acquire R\n cpu 2\n acquire S\n cpu 1\n release S\n release R\nend\n' $t
        printf 'process Y arrive=%d pages=1\n acquire S\n cpu 2\n acquire R\n cpu 1\n release R\n release S\nend\n' $t
    done
} > "$RT.g.txt"
# Two cycles at the same time: P1-P2 on R and S, P3-P4 on T and U. One check
# has to break both.
cat > "$RT.t.txt" <<'EOF'
resource R 1
resource S 1
resource T 1
resource U 1
process A arrive=0 pages=1
    acquire R
    cpu 1
    acquire S
    cpu 1
end
process B arrive=0 pages=1
    acquire S
    cpu 1
    acquire R
    cpu 1
end
process C arrive=0 pages=1
    acquire T
    cpu 1
    acquire U
    cpu 1
end
process D arrive=0 pages=1
    acquire U
    cpu 1
    acquire T
    cpu 1
end
EOF
for pol in least-cpu most-held; do
    for case in "g 1,4,5 3/6 rr" "t 1,3 2/4 rr" "t 1,3 2/4 stride"; do
        set -- $case
        case $1 in
            g) what="X and Y deadlock three times, victims alternate (pids 1 4 5)" ;;
            t) what="two cycles broken in one check, --sched $4 (pids 1 3)" ;;
        esac
        out=$($BIN "$RT.$1.txt" --sched $4 --quantum 1 --no-paging --deadlock-every 10 \
              --recover $pol --max-ticks 100 2>&1) || true
        got="$(echo "$out" | sed -n 's/^RECOVER .* pid=\([0-9]*\) .*/\1/p' | paste -sd, -) \
$(echo "$out" | sed -n 's/.*finished=\([0-9/]*\).*/\1/p')"
        if [ "$got" = "$2 $3" ]; then
            echo "PASS  Recovery $pol: $what"; pass=$((pass + 1))
        else
            echo "FAIL  Recovery $pol: $what"
            echo "      expected: $2 $3"; echo "      got:      $got"; fail=1
        fi
    done
done
rm -f "$RT.a.txt" "$RT.d.txt" "$RT.b.txt" "$RT.g.txt" "$RT.t.txt" "$RT.csv"

# Command line: --recover needs a positive --deadlock-every and a known
# policy, and --deadlock-every cannot be negative.
for bad in "--recover least-cpu" "--deadlock-every 0 --recover least-cpu" \
           "--deadlock-every 5 --recover bogus" "--deadlock-every -1"; do
    if $BIN workloads/deadlock_recovery.txt $bad --no-paging >/dev/null 2>&1; then
        echo "FAIL  Command line: '$bad' should be rejected"; fail=1
    else
        echo "PASS  Command line: '$bad' is rejected"; pass=$((pass + 1))
    fi
done

for s in fcfs sjf srtf prio mlfq; do
    check "Producer/consumer completes under $s" \
          "$BIN workloads/producer_consumer.txt --sched $s --quantum 2 --no-paging" "finished=2/2"
done
# Expected avg_waiting / avg_response / avg_turnaround for every
# scheduler on workloads/arrivals.txt (quantum 2).

# SJF
check "SJF: average waiting = 10.00" \
      "$BIN workloads/arrivals.txt --sched sjf --quantum 2 --no-paging" "avg_waiting=10.00"

check "SJF: average response = 9.00" \
      "$BIN workloads/arrivals.txt --sched sjf --quantum 2 --no-paging" "avg_response=9.00"

check "SJF: average turnaround = 17.83" \
      "$BIN workloads/arrivals.txt --sched sjf --quantum 2 --no-paging" "avg_turnaround=17.83"

# SRTF
check "SRTF: average waiting = 9.83" \
      "$BIN workloads/arrivals.txt --sched srtf --quantum 2 --no-paging" "avg_waiting=9.83"

check "SRTF: average response = 9.00" \
      "$BIN workloads/arrivals.txt --sched srtf --quantum 2 --no-paging" "avg_response=9.00"

check "SRTF: average turnaround = 17.67" \
      "$BIN workloads/arrivals.txt --sched srtf --quantum 2 --no-paging" "avg_turnaround=17.67"

# PRIO
check "PRIO: average waiting = 12.83" \
      "$BIN workloads/arrivals.txt --sched prio --quantum 2 --no-paging" "avg_waiting=12.83"

check "PRIO: average response = 8.33" \
      "$BIN workloads/arrivals.txt --sched prio --quantum 2 --no-paging" "avg_response=8.33"

check "PRIO: average turnaround = 20.67" \
      "$BIN workloads/arrivals.txt --sched prio --quantum 2 --no-paging" "avg_turnaround=20.67"

# MLFQ
check "MLFQ: average waiting = 15.33" \
      "$BIN workloads/arrivals.txt --sched mlfq --quantum 2 --no-paging" "avg_waiting=15.33"

check "MLFQ: average response = 0.00" \
      "$BIN workloads/arrivals.txt --sched mlfq --quantum 2 --no-paging" "avg_response=0.00"

check "MLFQ: average turnaround = 23.17" \
      "$BIN workloads/arrivals.txt --sched mlfq --quantum 2 --no-paging" "avg_turnaround=23.17"


# --- final: hand-computed scheduling tie cases ------------------------------
# 4 CPU-only processes; P2 and P3 have the same burst and priority.
# Expected values calculated independently with quantum=2.

TIES="$BIN workloads/sched_ties.txt --quantum 2 --no-paging"

# SJF
check "Ties SJF: average waiting = 5.00 (hand-computed)" \
      "$TIES --sched sjf" "avg_waiting=5.00"
check "Ties SJF: average response = 5.00 (hand-computed)" \
      "$TIES --sched sjf" "avg_response=5.00"
check "Ties SJF: average turnaround = 9.00 (hand-computed)" \
      "$TIES --sched sjf" "avg_turnaround=9.00"

# SRTF
check "Ties SRTF: average waiting = 4.25 (hand-computed)" \
      "$TIES --sched srtf" "avg_waiting=4.25"
check "Ties SRTF: average response = 1.75 (hand-computed)" \
      "$TIES --sched srtf" "avg_response=1.75"
check "Ties SRTF: average turnaround = 8.25 (hand-computed)" \
      "$TIES --sched srtf" "avg_turnaround=8.25"

# PRIO
check "Ties PRIO: average waiting = 4.75 (hand-computed)" \
      "$TIES --sched prio" "avg_waiting=4.75"
check "Ties PRIO: average response = 0.75 (hand-computed)" \
      "$TIES --sched prio" "avg_response=0.75"
check "Ties PRIO: average turnaround = 8.75 (hand-computed)" \
      "$TIES --sched prio" "avg_turnaround=8.75"

# --- checkpoint 2 ----------------------------------------------------------
check "Paging: LRU, 3 frames -> 12 faults (textbook Sec. 10.4.4)" \
      "$BIN workloads/paging_p1.txt --frames 3 --replace lru" "page_faults=12"

# Clock: hand-computed, the trace is in workloads/paging_clock.txt.
check "Paging: Clock, 3 frames -> 14 faults (hand-computed)" \
      "$BIN workloads/paging_clock.txt --frames 3 --replace clock" "page_faults=14"

check "Paging: Clock, 4 frames -> 8 faults (second chance and wrap)" \
      "$BIN workloads/clock4.txt --frames 4 --replace clock" "page_faults=8"

# The textbook string with 4 frames, counted by hand (first loads included):
#   FIFO evicts 7 0 1 2 3 4 at refs 3 4 0 1 2 7          -> 4 + 6 = 10 faults
#   LRU  evicts 7 1 4 3     at refs 3 4 1 7              -> 4 + 4 =  8 faults
check "Paging: FIFO, 4 frames -> 10 faults (hand-computed)" \
      "$BIN workloads/paging_p1.txt --frames 4 --replace fifo" "page_faults=10"
check "Paging: LRU, 4 frames -> 8 faults (hand-computed)" \
      "$BIN workloads/paging_p1.txt --frames 4 --replace lru" "page_faults=8"

# Belady's anomaly (Sec. 10.4.2): FIFO gets MORE faults with 4 frames than
# with 3 on 1,2,3,4,1,2,5,1,2,3,4,5. LRU is a stack algorithm and cannot.
check "Belady: FIFO, 3 frames -> 9 faults" \
      "$BIN workloads/paging_belady.txt --frames 3 --replace fifo" "page_faults=9"
check "Belady: FIFO, 4 frames -> 10 faults (more frames, more faults)" \
      "$BIN workloads/paging_belady.txt --frames 4 --replace fifo" "page_faults=10"
check "Belady: LRU, 3 frames -> 10 faults" \
      "$BIN workloads/paging_belady.txt --frames 3 --replace lru" "page_faults=10"
check "Belady: LRU, 4 frames -> 8 faults (no anomaly)" \
      "$BIN workloads/paging_belady.txt --frames 4 --replace lru" "page_faults=8"

check "Disk: SSTF, head 53 -> 236" \
      "$BIN workloads/disk_textbook.txt --no-paging --head 53 --disk sstf" "head_movement=236"
check "Disk: SCAN moving down, head 53 -> 236" \
      "$BIN workloads/disk_textbook.txt --no-paging --head 53 --direction down --disk scan" "head_movement=236"
check "Disk: C-LOOK moving up, head 53 -> 322" \
      "$BIN workloads/disk_textbook.txt --no-paging --head 53 --direction up --disk clook" "head_movement=322"

# The other direction of the same queue, computed by hand:
#   SCAN up:     53 -> 65 67 98 122 124 183 -> edge 199 -> 37 14
#                = 130 + 16 + 162 + 23 = 331
#   C-LOOK down: 53 -> 37 14 -> jump 183 -> 124 122 98 67 65
#                = 39 + 169 + 118 = 326
check "Disk: SCAN moving up, head 53 -> 331 (hand-computed)" \
      "$BIN workloads/disk_textbook.txt --no-paging --head 53 --direction up --disk scan" "head_movement=331"
check "Disk: C-LOOK moving down, head 53 -> 326 (hand-computed)" \
      "$BIN workloads/disk_textbook.txt --no-paging --head 53 --direction down --disk clook" "head_movement=326"

# The head starts at an edge, computed by hand:
#   SCAN up from 199:     already at the edge, turn, 199 -> 14      = 185
#   SCAN down from 0:     already at the edge, turn, 0 -> 183       = 183
#   C-LOOK down from 0:   nothing below 0, jump 0 -> 183, -> 14     = 183 + 169 = 352
check "Disk: SCAN up, head at the top edge 199 -> 185 (hand-computed)" \
      "$BIN workloads/disk_textbook.txt --no-paging --head 199 --direction up --disk scan" "head_movement=185"
check "Disk: SCAN down, head at the bottom edge 0 -> 183 (hand-computed)" \
      "$BIN workloads/disk_textbook.txt --no-paging --head 0 --direction down --disk scan" "head_movement=183"
check "Disk: C-LOOK down, head at 0 -> 352 (hand-computed)" \
      "$BIN workloads/disk_textbook.txt --no-paging --head 0 --direction down --disk clook" "head_movement=352"

# Requests that arrive while the disk is busy (workloads/disk_staggered.txt,
# hand computation in the file). Each request takes 5 ticks.
STAG="$BIN workloads/disk_staggered.txt --no-paging --head 50 --direction up --seek-cost 0 --transfer-cost 5"
check "Disk staggered: FCFS -> 185 (hand-computed)"   "$STAG --disk fcfs"  "head_movement=185"
check "Disk staggered: SSTF -> 130 (hand-computed)"   "$STAG --disk sstf"  "head_movement=130"
check "Disk staggered: SCAN -> 318 (hand-computed)"   "$STAG --disk scan"  "head_movement=318"
check "Disk staggered: C-LOOK -> 160 (hand-computed)" "$STAG --disk clook" "head_movement=160"

# SSTF starvation (workloads/disk_starvation.txt): the far request at
# cylinder 10, submitted at t=1, is served last under SSTF and early under
# FCFS and SCAN. The check looks for the exact trace line.
STARVE="$BIN workloads/disk_starvation.txt --no-paging --head 100 --seek-cost 0 --transfer-cost 5 --trace"
check "SSTF starvation: far request served last, done at t=45" \
      "$STARVE --disk sstf" "DISK start file-io P2 cyl 10 (move 94, done at t=45)"
check "SSTF starvation: FCFS serves it second, done at t=10" \
      "$STARVE --disk fcfs" "DISK start file-io P2 cyl 10 (move 95, done at t=10)"
check "SSTF starvation: SCAN serves it within one sweep, done at t=20" \
      "$STARVE --disk scan" "DISK start file-io P2 cyl 10 (move 85, done at t=20)"

# Workload generator: the same seed gives the same file, and a generated
# workload runs to the end under every policy. Needs python3.
if command -v python3 >/dev/null 2>&1; then
    GEN="python3 gen/gen_workload.py"
    TMP=${TMPDIR:-/tmp}/ossim_gen_$$
    if $GEN --seed 7 --procs 8 > "$TMP.a.txt" &&
       $GEN --seed 7 --procs 8 > "$TMP.b.txt"; then
        if cmp -s "$TMP.a.txt" "$TMP.b.txt"; then
            echo "PASS  Generator: same seed, same workload"; pass=$((pass + 1))
        else
            echo "FAIL  Generator: same seed gave different workloads"; fail=1
        fi
        check "Generator: workload finishes (mlfq, clock, scan, 8 frames)" \
              "$BIN $TMP.a.txt --sched mlfq --quantum 2 --frames 8 --replace clock --disk scan" "finished=8/8"
        check "Generator: workload finishes (srtf, lru, clook, 4 frames)" \
              "$BIN $TMP.a.txt --sched srtf --frames 4 --replace lru --disk clook" "finished=8/8"
    else
        echo "FAIL  Generator: workload generation failed"; fail=1
    fi
    rm -f "$TMP.a.txt" "$TMP.b.txt"

    # The files in workloads/gen/ come out the same when made again with the
    # command written in their second line.
    for f in workloads/gen/*.txt; do
        cmd=$(sed -n 's/^# Repeat with: //p' "$f")
        if [ -n "$cmd" ] && $cmd 2>/dev/null | cmp -s - "$f"; then
            echo "PASS  Generator: $f is made again exactly"; pass=$((pass + 1))
        else
            echo "FAIL  Generator: $f is not made again by: $cmd"; fail=1
        fi
        n=$(grep -c '^process' "$f")
        check "Generator: $f finishes (rr, lru, scan, 16 frames)" \
              "$BIN $f --sched rr --quantum 2 --replace lru --disk scan --frames 16" "finished=$n/$n"
    done

    # Checkpoint 2 sheet, Sec. 3.3: files from many seeds all run to the end.
    # 100 seeds with the default options, each under three settings.
    seedfail=""
    for seed in $(seq 1 100); do
        if ! $GEN --seed "$seed" > "$TMP.s.txt"; then
            seedfail="$seedfail $seed(gen)"; continue
        fi
        n=$(grep -c '^process' "$TMP.s.txt")
        for opts in "" \
                    "--sched rr --quantum 2 --replace lru --disk scan --frames 16" \
                    "--sched mlfq --quantum 2 --replace clock --disk clook --frames 8"; do
            $BIN "$TMP.s.txt" $opts 2>&1 | grep -qw "finished=$n/$n" ||
                seedfail="$seedfail $seed"
        done
    done
    rm -f "$TMP.s.txt"
    if [ -z "$seedfail" ]; then
        echo "PASS  Generator: seeds 1..100, every process finishes under 3 settings"; pass=$((pass + 1))
    else
        echo "FAIL  Generator: seeds 1..100, every process finishes under 3 settings"
        echo "      failed seeds:$seedfail"; fail=1
    fi
else
    echo "SKIP  Generator checks (python3 not found)"; skip=$((skip + 1))
fi

# --- final phase: Theme 4, Stride Scheduling (--sched stride) ------------
STRIDE_CMD="$BIN workloads/stride_321.txt --sched stride --quantum 1 --no-paging"
check_fixed "Stride 3:2:1: first 6 ticks Gantt is A B C A B A" \
      "$STRIDE_CMD --max-ticks 6 --gantt" \
      "[0-0] P1 | [1-1] P2 | [2-2] P3 | [3-3] P1 | [4-4] P2 | [5-5] P1 |"
check_fixed "Stride 3:2:1: tick 6 starts next cycle with A (tie -> lowest PID)" \
      "$STRIDE_CMD --max-ticks 7 --gantt" \
      "[0-0] P1 | [1-1] P2 | [2-2] P3 | [3-3] P1 | [4-4] P2 | [5-6] P1 |"

TMPST=${TMPDIR:-/tmp}/ossim_stride_$$
$STRIDE_CMD --max-ticks 6 --csv "$TMPST.csv" >/dev/null 2>&1 || true
scpus=$(awk -F, 'NR > 1 { printf "%s=%s ", $2, $9 }' "$TMPST.csv" 2>/dev/null)
if [ "$scpus" = "A=3 B=2 C=1 " ]; then
    echo "PASS  Stride 3:2:1: CPU totals after 6 ticks are A=3 B=2 C=1"; pass=$((pass + 1))
else
    echo "FAIL  Stride 3:2:1: CPU totals after 6 ticks"
    echo "      expected: A=3 B=2 C=1 "; echo "      got:      $scpus"; fail=1
fi

$STRIDE_CMD --max-ticks 12 --csv "$TMPST.csv" >/dev/null 2>&1 || true
scpus=$(awk -F, 'NR > 1 { printf "%s=%s ", $2, $9 }' "$TMPST.csv" 2>/dev/null)
if [ "$scpus" = "A=6 B=4 C=2 " ]; then
    echo "PASS  Stride 3:2:1: CPU totals after 12 ticks are A=6 B=4 C=2"; pass=$((pass + 1))
else
    echo "FAIL  Stride 3:2:1: CPU totals after 12 ticks"
    echo "      expected: A=6 B=4 C=2 "; echo "      got:      $scpus"; fail=1
fi

$BIN workloads/stride_321.txt --sched stride --quantum 4 --no-paging --max-ticks 24 --csv "$TMPST.csv" >/dev/null 2>&1 || true
scpus=$(awk -F, 'NR > 1 { printf "%s=%s ", $2, $9 }' "$TMPST.csv" 2>/dev/null)
if [ "$scpus" = "A=12 B=8 C=4 " ]; then
    echo "PASS  Stride 3:2:1 (q=4): CPU totals after 24 ticks are A=12 B=8 C=4"; pass=$((pass + 1))
else
    echo "FAIL  Stride 3:2:1 (q=4): CPU totals after 24 ticks"
    echo "      expected: A=12 B=8 C=4 "; echo "      got:      $scpus"; fail=1
fi

check "Stride: producer/consumer completes (default tickets=1)" \
      "$BIN workloads/producer_consumer.txt --sched stride --quantum 2 --no-paging" "finished=2/2"
check "Stride: arrivals completes (default tickets=1)" \
      "$BIN workloads/arrivals.txt --sched stride --quantum 2 --no-paging" "finished=6/6"

# Late arrival starts at the virtual-time floor (not 0), so B does not starve A.
cat > "$TMPST.w.txt" <<'EOF'
process A arrive=0 pages=1 tickets=1
    cpu 10
end
process B arrive=2 pages=1 tickets=1
    cpu 10
end
EOF
check_fixed "Stride: late arrival starts at virtual-time floor" \
      "$BIN $TMPST.w.txt --sched stride --quantum 1 --no-paging --max-ticks 6 --gantt" \
      "[0-2] P1 | [3-3] P2 | [4-4] P1 | [5-5] P2 |"

# Partial quantum charge before blocking: only consumed ticks are charged.
cat > "$TMPST.w.txt" <<'EOF'
process A arrive=0 pages=1 tickets=1
    cpu 1
    io 1
    cpu 10
end
process B arrive=0 pages=1 tickets=1
    cpu 10
end
EOF
check_fixed "Stride: charges only consumed ticks on partial quantum before blocking" \
      "$BIN $TMPST.w.txt --sched stride --quantum 4 --no-paging --max-ticks 9 --gantt" \
      "[0-0] P1 | [1-4] P2 | [5-8] P1 |"

# Waking process with saved pass > floor keeps its saved pass.
cat > "$TMPST.w.txt" <<'EOF'
process A arrive=0 pages=1 tickets=1
    cpu 1
    io 2
    cpu 10
end
process B arrive=0 pages=1 tickets=6
    cpu 10
end
EOF
check_fixed "Stride: waking process retains saved pass when above floor" \
      "$BIN $TMPST.w.txt --sched stride --quantum 1 --no-paging --max-ticks 8 --gantt" \
      "[0-0] P1 | [1-6] P2 | [7-7] P1 |"

# Waking process with saved pass < floor clamps up to floor.
cat > "$TMPST.w.txt" <<'EOF'
process A arrive=0 pages=1 tickets=1
    cpu 1
    io 4
    cpu 10
end
process B arrive=0 pages=1 tickets=1
    cpu 10
end
EOF
check_fixed "Stride: waking process clamps saved pass up to floor" \
      "$BIN $TMPST.w.txt --sched stride --quantum 1 --no-paging --max-ticks 8 --gantt" \
      "[0-0] P1 | [1-4] P2 | [5-5] P1 | [6-6] P2 | [7-7] P1 |"

# Virtual-time floor is retained while the CPU is idle.
cat > "$TMPST.w.txt" <<'EOF'
process B arrive=0 pages=1 tickets=1
    cpu 3
    io 3
    cpu 5
end
process C arrive=5 pages=1 tickets=1
    cpu 5
end
EOF
check_fixed "Stride: virtual-time floor retained across idle ticks" \
      "$BIN $TMPST.w.txt --sched stride --quantum 1 --no-paging --max-ticks 8 --gantt" \
      "[0-2] P1 | [3-4] idle | [5-5] P2 | [6-6] P1 | [7-7] P2 |"

# Page-fault kernel tick must not charge the faulting process's pass.
cat > "$TMPST.w.txt" <<'EOF'
process B arrive=0 pages=1 tickets=1
    cpu 4 refs=0
end
process A arrive=0 pages=2 tickets=1
    cpu 4 refs=0,1,0,0
end
EOF
check_fixed "Stride: page-fault kernel tick does not charge pass" \
      "$BIN $TMPST.w.txt --sched stride --quantum 1 --frames 4 --seek-cost 0 --transfer-cost 1 --max-ticks 7 --gantt" \
      "[0-0] K | [1-1] P1 | [2-2] K | [3-3] P1 | [4-4] P2 | [5-5] P1 | [6-6] K |"
check "Stride: finishes cleanly with demand paging enabled" \
      "$BIN $TMPST.w.txt --sched stride --quantum 1 --frames 1 --seek-cost 0 --transfer-cost 1" \
      "finished=2/2"

# Higher-PID runner yields on a pass tie to lower PID at quantum boundary.
cat > "$TMPST.w.txt" <<'EOF'
process A arrive=1 pages=1 tickets=1
    cpu 5
end
process B arrive=0 pages=1 tickets=1
    cpu 5
end
EOF
check_fixed "Stride: running process yields on tie to lower PID at quantum boundary" \
      "$BIN $TMPST.w.txt --sched stride --quantum 1 --no-paging --max-ticks 4 --gantt" \
      "[0-0] P2 | [1-1] P1 | [2-2] P2 | [3-3] P1 |"

# Parser rejects invalid tickets values.
for bad in 0 -3 1000001 abc; do
    printf "process A arrive=0 tickets=%s\n    cpu 1\nend\n" "$bad" > "$TMPST.w.txt"
    if $BIN "$TMPST.w.txt" --sched stride --no-paging >/dev/null 2>&1; then
        echo "FAIL  Stride: rejected tickets=$bad"; fail=1
    else
        echo "PASS  Stride: rejected tickets=$bad"; pass=$((pass + 1))
    fi
done
rm -f "$TMPST.csv" "$TMPST.w.txt"

echo "---"
echo "$pass passed, $skip skipped (not implemented yet), $([ $fail = 0 ] && echo 0 || echo some) failed"
exit $fail
