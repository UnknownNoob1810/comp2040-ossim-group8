#!/bin/sh
# run_experiments.sh: run the core experiments for the report and write CSV.
#
#   make
#   sh tools/run_experiments.sh [disk|sched|frames|stride|recovery|all] [outdir]
#
# Each experiment generates workloads with gen/gen_workload.py for every
# seed in $SEEDS, runs ossim on them, and writes two files to outdir
# (default results/, CSV files are not committed):
#   <exp>.csv        one row per run: parameters, seed, metrics
#   <exp>_mean.csv   the mean of every metric over the seeds, the number of
#                    runs, and how many of them did not finish
#
# Experiments (the questions are in the handout's list of core experiments):
#   disk    Head movement and disk waiting time of FCFS, SSTF, SCAN and
#           C-LOOK under random and localized requests.
#   sched   Waiting and response time of the six schedulers as I/O gets
#           longer (I/O intensity).
#   frames  Page-fault rate and CPU utilization as the number of frames
#           shrinks, for FIFO, LRU and Clock (onset of thrashing).
#   stride  (Theme 4) Cumulative CPU shares of Stride vs MLFQ on tickets
#           3:2:1 at cutoffs 5..300 ticks, plus Stride quantum sensitivity.
#   recovery  (Theme 8) Recovery delay and CPU work discarded for the two
#           victim policies at detection intervals 1, 5, 10 and 20, with a
#           detection-only control. One fixed workload, no seeds.
#
# Everything is fixed by the seeds, so a run can be repeated exactly.
# Settings can be changed from the environment, e.g.
#   SEEDS="1 2 3" sh tools/run_experiments.sh sched
set -eu

BIN=${BIN:-./ossim}
GEN=${GEN:-"python3 gen/gen_workload.py"}
SEEDS=${SEEDS:-"1 2 3 4 5 6 7 8 9 10"}
WHICH=${1:-all}
OUT=${2:-results}

[ -x "$BIN" ] || { echo "run 'make' first ($BIN not found)" >&2; exit 1; }
mkdir -p "$OUT"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/ossim_exp.XXXXXX")
trap 'rm -rf "$TMP"' EXIT INT TERM

# metrics <ossim arguments...>
# Runs ossim and prints the summary values named in $METRICS (comma-separated)
# as one CSV line. "finished=8/10" gives finished=8 and procs=10, and a
# trailing % is dropped. A missing value is printed as NA.
metrics() {
    "$BIN" "$@" 2>&1 | awk -v keys="$METRICS" '
        /^summary/ { s = 1; next }
        s {
            for (i = 1; i <= NF; i++) {
                if (split($i, kv, "=") != 2) continue
                v = kv[2]; sub(/%$/, "", v)
                if (kv[1] == "finished") { split(v, f, "/"); m["finished"] = f[1]; m["procs"] = f[2] }
                else m[kv[1]] = v
            }
        }
        END {
            n = split(keys, k, ",")
            for (i = 1; i <= n; i++) printf "%s%s", (i > 1 ? "," : ""), ((k[i] in m) ? m[k[i]] : "NA")
            printf "\n"
        }'
}

# mean <raw.csv> <number of parameter columns> > <mean.csv>
# Groups the rows by the parameter columns (the seed column comes right
# after them) and averages every metric column.
mean() {
    awk -F, -v g="$2" '
        NR == 1 {
            nf = NF; line = $1
            for (i = 2; i <= g; i++) line = line "," $i
            for (i = g + 2; i <= NF; i++) { line = line "," $i; if ($i == "finished") fi = i; if ($i == "procs") pi = i }
            print line ",runs,unfinished_runs"; next
        }
        {
            key = $1; for (i = 2; i <= g; i++) key = key "," $i
            if (!(key in cnt)) order[++n] = key
            cnt[key]++
            for (i = g + 2; i <= NF; i++) if ($i != "NA") { sum[key, i] += $i; num[key, i]++ }
            if (fi && pi && $fi < $pi) bad[key]++
        }
        END {
            for (j = 1; j <= n; j++) {
                k = order[j]; line = k
                for (i = g + 2; i <= nf; i++)
                    line = line "," (num[k, i] ? sprintf("%.2f", sum[k, i] / num[k, i]) : "NA")
                print line "," cnt[k] "," (bad[k] + 0)
            }
        }' "$1"
}

# --- disk: four disk schedulers, random vs localized requests -------------
exp_disk() {
    METRICS="head_movement,avg_disk_wait,disk_requests,ticks,finished,procs"
    raw="$OUT/disk.csv"
    echo "pattern,disk,seed,$METRICS" > "$raw"
    for pattern in random local; do
        for seed in $SEEDS; do
            w="$TMP/disk_${pattern}_$seed.txt"
            # Many short CPU bursts, every block is a disk request, so the
            # disk queue is long and the policies have something to choose.
            $GEN --seed "$seed" --procs 20 --interarrival 1 --bursts 4-6 --cpu 1-3 \
                 --disk-frac 1 --disk-pattern "$pattern" --disk-spread 15 --no-refs > "$w"
            for d in fcfs sstf scan clook; do
                echo "$pattern,$d,$seed,$(metrics "$w" --no-paging --sched fcfs --disk "$d")" >> "$raw"
            done
        done
    done
    mean "$raw" 2 > "$OUT/disk_mean.csv"
    echo "disk:   $raw, $OUT/disk_mean.csv"
}

# --- sched: six CPU schedulers under growing I/O intensity -----------------
exp_sched() {
    METRICS="avg_waiting,avg_response,avg_turnaround,utilization,context_switches,ticks,finished,procs"
    raw="$OUT/sched.csv"
    echo "io_len,sched,seed,$METRICS" > "$raw"
    for io in 1-2 2-6 5-15 10-30; do
        for seed in $SEEDS; do
            w="$TMP/sched_${io}_$seed.txt"
            # Only generic I/O (no disk, no paging), so the CPU policy is the
            # only thing that changes between runs.
            $GEN --seed "$seed" --procs 10 --interarrival 3 --bursts 3-5 --cpu 2-10 \
                 --io-len "$io" --disk-frac 0 --no-refs > "$w"
            for s in fcfs rr sjf srtf prio mlfq; do
                echo "$io,$s,$seed,$(metrics "$w" --no-paging --sched "$s" --quantum 2)" >> "$raw"
            done
        done
    done
    mean "$raw" 2 > "$OUT/sched_mean.csv"
    echo "sched:  $raw, $OUT/sched_mean.csv"
}

# --- frames: page-fault rate and utilization as frames shrink --------------
exp_frames() {
    METRICS="fault_rate,page_faults,utilization,avg_turnaround,ticks,finished,procs"
    raw="$OUT/frames.csv"
    echo "frames,replace,seed,$METRICS" > "$raw"
    for seed in $SEEDS; do
        w="$TMP/frames_$seed.txt"
        # 6 processes with 6-10 pages each (36-60 pages in all) and good
        # locality: a window of 3 pages, 80% of the references.
        $GEN --seed "$seed" --procs 6 --interarrival 2 --pages 6-10 \
             --locality 0.8 --window 3 --disk-frac 0 > "$w"
        for f in 4 6 8 12 16 24 32 48 64; do
            for r in fifo lru clock; do
                # A thrashing run can livelock; --max-ticks stops it and the
                # run then counts as unfinished in frames_mean.csv.
                echo "$f,$r,$seed,$(metrics "$w" --sched rr --quantum 3 --frames "$f" \
                                            --replace "$r" --max-ticks 20000)" >> "$raw"
            done
        done
    done
    mean "$raw" 2 > "$OUT/frames_mean.csv"
    echo "frames: $raw, $OUT/frames_mean.csv"
}

# --- recovery: detection interval and victim policy (Theme 8) ------------
# A fixed workload, workloads/deadlock_cycles.txt: four independent
# two-process cycles that close at different ticks, and two processes that
# never deadlock. The run is deterministic, so there are no seeds. For every
# policy (none = detection only, the control) and detection interval, one row:
#   recoveries        RECOVER lines (victims aborted)
#   delay_median/max  ticks from the close of a cycle to its recovery
#   discarded_cpu     CPU ticks the victims had used, summed
#   unresolved        cycles still deadlocked at --max-ticks (every cycle has
#                     two processes, so this is the unfinished, not aborted,
#                     processes divided by 2)
exp_recovery() {
    W=workloads/deadlock_cycles.txt
    raw="$OUT/recovery.csv"
    echo "policy,interval,recoveries,delay_median,delay_max,discarded_cpu,aborted,finished,procs,unresolved,avg_turnaround,ticks" > "$raw"
    for policy in none least-cpu most-held; do
        for n in 1 5 10 20; do
            rec=""; [ "$policy" = none ] || rec="--recover $policy"
            out=$("$BIN" "$W" --sched rr --quantum 2 --no-paging --deadlock-every "$n" \
                  --max-ticks 400 $rec 2>&1)
            delays=$(echo "$out" | sed -n 's/^RECOVER .* delay=\([0-9]*\).*/\1/p' | sort -n)
            stats=$(echo "$delays" | awk 'NF { d[++k] = $1 }
                END {
                    if (k == 0) { print "0,NA,NA"; exit }
                    med = (k % 2) ? d[(k + 1) / 2] : (d[k / 2] + d[k / 2 + 1]) / 2
                    print k "," med "," d[k]
                }')
            cpu=$(echo "$out" | sed -n 's/^RECOVER .* discarded_cpu=\([0-9]*\).*/\1/p' |
                  awk '{ s += $1 } END { print s + 0 }')
            sum=$(echo "$out" | awk '/^summary/ { s = 1; next }
                s { for (i = 1; i <= NF; i++) { split($i, kv, "="); m[kv[1]] = kv[2] } }
                END { split(m["finished"], f, "/")
                      un = (f[2] - f[1] - m["aborted"]) / 2
                      at = ("avg_turnaround" in m) ? m["avg_turnaround"] : "NA"
                      print m["aborted"] "," f[1] "," f[2] "," un "," at "," m["ticks"] }')
            echo "$policy,$n,$stats,$cpu,$sum" >> "$raw"
        done
    done
    echo "recovery: $raw"
}

# --- stride: Theme 4, Stride vs MLFQ on 3:2:1 ticket share -----------------
exp_stride_row() {
    label="$1"; s="$2"; q="$3"; cutoff="$4"; outcsv="$5"
    pcsv="$TMP/stride_${s}_q${q}_${cutoff}.csv"
    "$BIN" workloads/stride_321.txt --sched "$s" --quantum "$q" \
        --no-paging --max-ticks "$cutoff" --csv "$pcsv" >/dev/null 2>&1
    awk -F, -v lbl="$label" -v c="$cutoff" '
        NR == 1 { next }
        { cpu[$2] = $9; total += $9 }
        END {
            ta = 3.0 / 6.0; tb = 2.0 / 6.0; tc = 1.0 / 6.0
            sa = total ? cpu["A"] / total : 0
            sb = total ? cpu["B"] / total : 0
            sc = total ? cpu["C"] / total : 0
            ea = sa - ta; if (ea < 0) ea = -ea
            eb = sb - tb; if (eb < 0) eb = -eb
            ec = sc - tc; if (ec < 0) ec = -ec
            me = ea; if (eb > me) me = eb; if (ec > me) me = ec
            printf "%s,%d,%d,%d,%d,%d,%.4f,%.4f,%.4f,%.2f\n",
                   lbl, c, cpu["A"], cpu["B"], cpu["C"], total,
                   sa, sb, sc, me * 100.0
        }' "$pcsv" >> "$outcsv"
}

exp_stride() {
    raw="$OUT/stride.csv"
    qraw="$OUT/stride_quantum.csv"
    echo "sched,cutoff,a_cpu,b_cpu,c_cpu,total_cpu,a_share,b_share,c_share,max_abs_err_pp" > "$raw"
    echo "quantum,cutoff,a_cpu,b_cpu,c_cpu,total_cpu,a_share,b_share,c_share,max_abs_err_pp" > "$qraw"
    for s in stride mlfq; do
        for cutoff in 5 10 30 100 300; do
            exp_stride_row "$s" "$s" 1 "$cutoff" "$raw"
        done
    done
    for q in 1 2 4 10; do
        for cutoff in 5 10 30 100 300; do
            exp_stride_row "$q" stride "$q" "$cutoff" "$qraw"
        done
    done
    echo "stride: $raw, $qraw"
}

case "$WHICH" in
    disk)     exp_disk ;;
    sched)    exp_sched ;;
    frames)   exp_frames ;;
    stride)   exp_stride ;;
    recovery) exp_recovery ;;
    all)      exp_disk; exp_sched; exp_frames; exp_stride; exp_recovery ;;
    *)        echo "usage: sh tools/run_experiments.sh [disk|sched|frames|stride|recovery|all] [outdir]" >&2; exit 2 ;;
esac
