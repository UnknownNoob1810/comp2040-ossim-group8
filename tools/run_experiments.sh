#!/bin/sh
# run_experiments.sh: run the core experiments for the report and write CSV.
#
#   make
#   sh tools/run_experiments.sh [disk|sched|frames|all] [outdir]
#
# Each experiment generates workloads with tools/gen_workload.py for every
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
#
# Everything is fixed by the seeds, so a run can be repeated exactly.
# Settings can be changed from the environment, e.g.
#   SEEDS="1 2 3" sh tools/run_experiments.sh sched
set -eu

BIN=${BIN:-./ossim}
GEN=${GEN:-"python3 tools/gen_workload.py"}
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

case "$WHICH" in
    disk)   exp_disk ;;
    sched)  exp_sched ;;
    frames) exp_frames ;;
    all)    exp_disk; exp_sched; exp_frames ;;
    *)      echo "usage: sh tools/run_experiments.sh [disk|sched|frames|all] [outdir]" >&2; exit 2 ;;
esac
