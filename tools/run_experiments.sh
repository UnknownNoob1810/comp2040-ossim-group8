#!/bin/sh
# run_experiments.sh: run the core experiments for the report and write CSV.
#
#   make
#   sh tools/run_experiments.sh [disk|sched|quantum|frames|stride|recovery|all] [outdir]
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
#   quantum Effect of time quantum on context switches and response time
#           for RR and MLFQ with I/O length fixed at 2-6.
#   frames  Page-fault rate and CPU utilization as the number of frames
#           shrinks, for FIFO, LRU and Clock (onset of thrashing).
#   stride  (Theme 4) Cumulative CPU shares of Stride vs MLFQ on tickets
#           3:2:1 at cutoffs 5..300 ticks, plus Stride quantum sensitivity.
#   recovery  (Theme 8) Recovery delay and CPU work discarded for the two
#           victim policies at detection intervals 1, 5, 10 and 20, with a
#           detection-only control. Uses independent cycles, a tight cutoff,
#           and an overlapping-hub workload. No seeds.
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

    # Same workloads with 1, 2, 5 and 20 processes. The local pattern is
    # local per process (each one has a home cylinder), so it should help
    # only while few processes share the disk. Divide head_movement by
    # disk_requests in disk_procs_mean.csv to compare per request.
    raw="$OUT/disk_procs.csv"
    echo "pattern,procs,disk,seed,$METRICS" > "$raw"
    for pattern in random local; do
        for n in 1 2 5 20; do
            for seed in $SEEDS; do
                w="$TMP/diskp_${pattern}_${n}_$seed.txt"
                $GEN --seed "$seed" --procs "$n" --interarrival 1 --bursts 4-6 --cpu 1-3 \
                     --disk-frac 1 --disk-pattern "$pattern" --disk-spread 15 --no-refs > "$w"
                for d in fcfs sstf scan clook; do
                    echo "$pattern,$n,$d,$seed,$(metrics "$w" --no-paging --sched fcfs --disk "$d")" >> "$raw"
                done
            done
        done
    done
    mean "$raw" 3 > "$OUT/disk_procs_mean.csv"
    echo "disk:   $raw, $OUT/disk_procs_mean.csv"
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


# --- quantum: effect of time quantum on RR and MLFQ -------------------------
exp_quantum() {
    METRICS="avg_waiting,avg_response,avg_turnaround,utilization,context_switches,ticks,finished,procs"
    raw="$OUT/quantum.csv"
    echo "sched,quantum,seed,$METRICS" > "$raw"

    for seed in $SEEDS; do
        w="$TMP/quantum_$seed.txt"

        # Match exp_sched with I/O length fixed at 2-6.
        # Only the scheduling policy and quantum vary.
        $GEN --seed "$seed" --procs 10 --interarrival 3 \
             --bursts 3-5 --cpu 2-10 --io-len 2-6 \
             --disk-frac 0 --no-refs > "$w"

        for s in rr mlfq; do
            for q in 1 2 4 8 16; do
                echo "$s,$q,$seed,$(metrics "$w" --no-paging --sched "$s" --quantum "$q")" >> "$raw"
            done
        done
    done

    mean "$raw" 2 > "$OUT/quantum_mean.csv"
    echo "quantum: $raw, $OUT/quantum_mean.csv"
}

# --- frames: page-fault rate and utilization as frames shrink --------------
exp_frames() {
    METRICS="fault_rate,page_faults,utilization,avg_turnaround,ticks,finished,procs"
    raw="$OUT/frames.csv"
    echo "frames,replace,seed,$METRICS" > "$raw"
    for seed in $SEEDS; do
        w="$TMP/frames_$seed.txt"
        # 6 processes with 6-10 pages each (36-60 pages in all). Each burst is
        # 10-20 references and a process has 4-6 bursts (about 75 references),
        # so most faults are not first touches and the policies can differ.
        # 90% of the references fall in a window of 3 pages that moves at each
        # burst: the 6 windows together are 18 pages.
        $GEN --seed "$seed" --procs 6 --interarrival 2 --pages 6-10 \
             --cpu 10-20 --bursts 4-6 --locality 0.9 --window 3 --disk-frac 0 > "$w"
        # More points between 8 and 24 frames, where the fault rate drops
        # fastest. 48 frames already hold every page, so 64 adds nothing.
        for f in 4 6 8 10 12 14 16 18 20 24 32 48; do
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

# --- recovery: Theme 8, interval vs delay and discarded CPU ----------------
exp_recovery_one() {
    pol="$1"
    interval="$2"
    maxt="$3"
    out_raw="$4"
    cycles_csv="$5"
    log="$TMP/rec_${pol}_${interval}_${maxt}.log"
    pcsv="$TMP/rec_${pol}_${interval}_${maxt}.csv"
    if [ "$pol" = "detect-only" ]; then
        "$BIN" workloads/deadlock_recovery_exp.txt --sched rr --quantum 2 \
            --no-paging --deadlock-every "$interval" --max-ticks "$maxt" \
            --csv "$pcsv" --trace > "$log" 2>&1
    else
        "$BIN" workloads/deadlock_recovery_exp.txt --sched rr --quantum 2 \
            --no-paging --deadlock-every "$interval" --recover "$pol" \
            --max-ticks "$maxt" --csv "$pcsv" --trace > "$log" 2>&1
    fi
    tot_blk=$(awk -F, 'NR > 1 { s += $10 } END { print s + 0 }' "$pcsv")
    awk -v pol="$pol" -v iv="$interval" -v maxt="$maxt" -v tblk="$tot_blk" -v cfile="$cycles_csv" '
        function abs_cycle(pid) { return int((pid + 1) / 2) }
        /^\[t=/ && /acquire\(/ && /blocks/ {
            t = $0; sub(/^\[t= */, "", t); sub(/\].*$/, "", t); t += 0
            pid = $0; sub(/^.*\] P/, "", pid); sub(/ .*$/, "", pid); pid += 0
            cyc = abs_cycle(pid)
            blk_cnt[cyc]++
            if (blk_cnt[cyc] == 2) closed[cyc] = t
        }
        /^RECOVER / {
            t = pid = disc = -1; name = ""
            for (i = 2; i <= NF; i++) {
                split($i, kv, "=")
                if (kv[1] == "t") t = kv[2] + 0
                else if (kv[1] == "pid") pid = kv[2] + 0
                else if (kv[1] == "name") name = kv[2]
                else if (kv[1] == "discarded_cpu") disc = kv[2] + 0
            }
            cyc = abs_cycle(pid)
            rec_t[cyc] = t; rec_v[cyc] = name; rec_d[cyc] = disc; rec_ok[cyc] = 1
        }
        /^summary/ { insum = 1; next }
        insum {
            for (i = 1; i <= NF; i++) {
                if (split($i, kv, "=") != 2) continue
                if (kv[1] == "finished") { split(kv[2], f, "/"); fin = f[1]; procs = f[2] }
                else if (kv[1] == "aborted") ab = kv[2]
                else if (kv[1] == "ticks") ticks = kv[2]
                else if (kv[1] == "avg_turnaround") avg_ta = kv[2]
                else if (kv[1] == "discarded_cpu") tot_disc = kv[2]
                else if (kv[1] == "released_instances") tot_rel = kv[2]
            }
        }
        END {
            ncyc = 4; res = 0; unres = 0; nd = 0; maxd = -1
            for (c = 1; c <= ncyc; c++) {
                ct = (c in closed) ? closed[c] : "NA"
                if (rec_ok[c] && ct != "NA") {
                    d = rec_t[c] - ct
                    delays[++nd] = d
                    if (d > maxd) maxd = d
                    res++
                    if (cfile != "")
                        printf "%s,%d,%d,%s,%d,%d,%s,%d,yes\n",
                               pol, iv, c, ct, rec_t[c], d, rec_v[c], rec_d[c] >> cfile
                } else {
                    unres++
                    if (cfile != "")
                        printf "%s,%d,%d,%s,NA,NA,none,0,no\n", pol, iv, c, ct >> cfile
                }
            }
            for (i = 2; i <= nd; i++) {
                key = delays[i]; j = i - 1
                while (j >= 1 && delays[j] > key) { delays[j + 1] = delays[j]; j-- }
                delays[j + 1] = key
            }
            if (nd == 0) { med = "NA"; maxs = "NA" }
            else {
                med = (nd % 2 == 1) ? sprintf("%.1f", delays[(nd + 1) / 2]) \
                                    : sprintf("%.1f", (delays[nd / 2] + delays[nd / 2 + 1]) / 2.0)
                maxs = sprintf("%d", maxd)
            }
            if (tot_disc == "") tot_disc = 0
            if (tot_rel == "") tot_rel = 0
            if (avg_ta == "") avg_ta = "NA"
            checks = (ticks > 1 && iv > 0) ? int((ticks - 1) / iv) : 0
            printf "%s,%d,%d,%d,%d,%d,%s,%s,%d,%d,%d,%d,%d,%d,%s,%d\n",
                   pol, iv, maxt, ncyc, res, unres, med, maxs, checks,
                   ab + 0, fin + 0, procs + 0, tot_rel + 0, tot_disc + 0, avg_ta, tblk + 0
        }' "$log" >> "$out_raw"
}

exp_recovery() {
    raw="$OUT/recovery.csv"
    cycles="$OUT/recovery_cycles.csv"
    cut="$OUT/recovery_cutoff.csv"
    shared="$OUT/recovery_shared.csv"
    hdr="policy,interval,max_ticks,cycles,resolved,unresolved,median_delay,max_delay,detection_checks,aborted,finished,procs,released_instances,discarded_cpu,avg_turnaround,total_block_time"
    echo "$hdr" > "$raw"
    echo "$hdr" > "$cut"
    echo "policy,interval,cycle,closed_t,recovered_t,delay,victim,discarded_cpu,resolved" > "$cycles"
    exp_recovery_one "detect-only" 1 120 "$raw" "$cycles"
    for pol in least-cpu most-held; do
        for iv in 1 5 10 20; do
            exp_recovery_one "$pol" "$iv" 120 "$raw" "$cycles"
        done
    done
    # Tight cutoff (79 ticks): cycle 4 closes at t=78, so only interval=1 resolves all 4.
    exp_recovery_one "detect-only" 1 79 "$cut" ""
    for pol in least-cpu most-held; do
        for iv in 1 5 10 20; do
            exp_recovery_one "$pol" "$iv" 79 "$cut" ""
        done
    done
    # Overlapping-hub deadlock (workloads/deadlock_recovery_shared.txt).
    echo "policy,aborted,finished,procs,released_instances,discarded_cpu,ticks" > "$shared"
    for pol in detect-only least-cpu most-held; do
        METRICS="aborted,finished,procs,released_instances,discarded_cpu,ticks"
        if [ "$pol" = "detect-only" ]; then
            row=$(metrics workloads/deadlock_recovery_shared.txt --sched rr --quantum 2 --no-paging --deadlock-every 1 --max-ticks 40 | sed 's/NA/0/g')
        else
            row=$(metrics workloads/deadlock_recovery_shared.txt --sched rr --quantum 2 --no-paging --deadlock-every 1 --recover "$pol" --max-ticks 40)
        fi
        echo "$pol,$row" >> "$shared"
    done
    echo "recovery: $raw, $cycles, $cut, $shared"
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
    quantum)  exp_quantum ;;
    frames)   exp_frames ;;
    stride)   exp_stride ;;
    recovery) exp_recovery ;;
    all)      exp_disk; exp_sched; exp_quantum; exp_frames; exp_stride; exp_recovery ;;
    *)        echo "usage: sh tools/run_experiments.sh [disk|sched|quantum|frames|stride|recovery|all] [outdir]" >&2; exit 2 ;;
esac
