#!/usr/bin/env python3
"""
plot_experiments.py: generate publication-ready figures from ossim CSV outputs.

Usage:
    python3 tools/plot_experiments.py [indir] [outdir]

Defaults: indir = results, outdir = results/plots.
Requires: matplotlib, numpy.
"""
import csv
from decimal import Decimal, ROUND_HALF_UP
import os
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import matplotlib.patches as mpatches
import numpy as np

# Consistent, colorblind-friendly academic palette (Okabe-Ito inspired).
PALETTE = {
    "blue":   "#0072B2",
    "orange": "#D55E00",
    "green":  "#009E73",
    "purple": "#CC79A7",
    "amber":  "#E69F00",
    "sky":    "#56B4E9",
    "gray":   "#555555",
    "dark":   "#1F2937",
}


def setup_style():
    plt.rcParams.update({
        "font.family": "DejaVu Sans",
        "font.size": 9.0,
        "axes.titlesize": 10.0,
        "axes.titleweight": "bold",
        "axes.labelsize": 9.0,
        "axes.edgecolor": "#CBD5E1",
        "axes.linewidth": 0.8,
        "axes.grid": True,
        "axes.axisbelow": True,
        "grid.color": "#E2E8F0",
        "grid.linewidth": 0.6,
        "grid.linestyle": "--",
        "legend.frameon": True,
        "legend.facecolor": "white",
        "legend.edgecolor": "#CBD5E1",
        "legend.fontsize": 7.8,
        "xtick.labelsize": 8.3,
        "ytick.labelsize": 8.3,
        "figure.dpi": 150,
        "savefig.dpi": 300,
        "savefig.bbox": "tight",
        "savefig.pad_inches": 0.08,
    })


def read_csv(path):
    with open(path, "r", encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def fval(v):
    return float("nan") if v in ("", "NA", None) else float(v)


def fmt_half_up(v, places):
    q = Decimal("1") if places == 0 else Decimal("0." + "0" * (places - 1) + "1")
    return str(Decimal(str(v)).quantize(q, rounding=ROUND_HALF_UP))


def plot_sched(indir, outdir):
    rows = read_csv(os.path.join(indir, "sched_mean.csv"))
    io_order = ["1-2", "2-6", "5-15", "10-30"]
    scheds = ["fcfs", "rr", "sjf", "srtf", "prio", "mlfq"]
    labels = {"fcfs": "FCFS", "rr": "RR (q=2)", "sjf": "SJF",
              "srtf": "SRTF", "prio": "PRIO", "mlfq": "MLFQ"}
    colors = {"fcfs": PALETTE["gray"], "rr": PALETTE["blue"], "sjf": PALETTE["green"],
              "srtf": PALETTE["sky"], "prio": PALETTE["amber"], "mlfq": PALETTE["orange"]}
    markers = {"fcfs": "s", "rr": "o", "sjf": "^", "srtf": "v", "prio": "D", "mlfq": "P"}

    idx = {(r["sched"], r["io_len"]): r for r in rows}
    x = np.arange(len(io_order))

    fig, axes = plt.subplots(1, 2, figsize=(8.2, 3.0))
    for ax, col, title, ylabel in [
        (axes[0], "avg_waiting", "(a) Average Waiting Time", "Mean waiting time (ticks)"),
        (axes[1], "avg_response", "(b) Average Response Time", "Mean response time (ticks)"),
    ]:
        for s in scheds:
            y = [fval(idx[(s, io)][col]) for io in io_order]
            ax.plot(x, y, marker=markers[s], color=colors[s], linewidth=1.7,
                    markersize=5, label=labels[s])
        ax.set_xticks(x)
        ax.set_xticklabels(io_order)
        ax.set_xlabel("I/O burst length range (ticks)")
        ax.set_ylabel(ylabel)
        ax.set_title(title)
        ax.set_ylim(bottom=0)
    axes[0].set_ylim(0, 175)
    axes[1].set_ylim(0, 62)
    axes[1].legend(ncol=3, loc="upper right", fontsize=7.3)
    fig.tight_layout(w_pad=2.0)
    fig.savefig(os.path.join(outdir, "fig1_sched_io.png"))
    plt.close(fig)


def plot_frames(indir, outdir):
    rows = read_csv(os.path.join(indir, "frames_mean.csv"))
    frames = sorted({int(r["frames"]) for r in rows})
    policies = ["fifo", "clock", "lru"]
    labels = {"fifo": "FIFO", "clock": "Clock", "lru": "LRU"}
    colors = {"fifo": PALETTE["orange"], "clock": PALETTE["blue"], "lru": PALETTE["green"]}
    markers = {"fifo": "s", "clock": "^", "lru": "o"}

    idx = {(r["replace"], int(r["frames"])): r for r in rows}
    thrash_x = [f for f in frames if any(int(idx[(p, f)]["unfinished_runs"]) > 0 for p in policies)]

    fig, axes = plt.subplots(1, 2, figsize=(8.2, 3.0))
    for ax, col, scale, title, ylabel in [
        (axes[0], "fault_rate", 100.0, "(a) Page-Fault Rate", "Page-fault rate (%)"),
        (axes[1], "utilization", 1.0, "(b) CPU Utilization", "CPU utilization (%)"),
    ]:
        if thrash_x:
            ax.axvspan(min(frames) - 1, max(thrash_x) + 0.8, color="#FEE2E2",
                       alpha=0.55, zorder=0, label="Unfinished runs (>0)")
        for p in policies:
            y = [fval(idx[(p, f)][col]) * scale for f in frames]
            ax.plot(frames, y, marker=markers[p], color=colors[p], linewidth=1.8,
                    markersize=5, label=labels[p])
        # Every measured point keeps a tick; only some get a label, because
        # the points between 8 and 24 are too close for all the numbers.
        ax.set_xticks(frames)
        ax.set_xticklabels([str(f) if f in (4, 8, 12, 16, 20, 24, 32, 48) else ""
                            for f in frames])
        ax.set_xlabel("Physical frames")
        ax.set_ylabel(ylabel)
        ax.set_title(title)
        ax.set_ylim(bottom=0)
    # Both panels are percentages. Utilization reaches about 78% with the
    # longer reference strings, so the old limit of 42% cut the curves.
    axes[0].set_ylim(0, 100)
    axes[1].set_ylim(0, 100)
    axes[0].legend(loc="upper right")
    axes[1].legend(loc="lower right")
    fig.tight_layout(w_pad=2.0)
    fig.savefig(os.path.join(outdir, "fig2_frames_thrashing.png"))
    plt.close(fig)


def plot_disk(indir, outdir):
    rows = read_csv(os.path.join(indir, "disk_mean.csv"))
    patterns = ["random", "local"]
    pat_labels = ["Random requests", "Localized requests"]
    pols = ["fcfs", "sstf", "scan", "clook"]
    labels = {"fcfs": "FCFS", "sstf": "SSTF", "scan": "SCAN", "clook": "C-LOOK"}
    colors = {"fcfs": PALETTE["gray"], "sstf": PALETTE["green"],
              "scan": PALETTE["blue"], "clook": PALETTE["orange"]}

    idx = {(r["pattern"], r["disk"]): r for r in rows}
    x = np.arange(len(patterns))
    w = 0.19

    fig, axes = plt.subplots(1, 2, figsize=(8.2, 3.0))
    for ax, col, places, title, ylabel in [
        (axes[0], "head_movement", 0, "(a) Total Head Movement", "Cylinders moved (mean)"),
        (axes[1], "avg_disk_wait", 1, "(b) Average Disk Wait Time", "Wait time (ticks, mean)"),
    ]:
        for i, d in enumerate(pols):
            raw_vals = [idx[(p, d)][col] for p in patterns]
            vals = [fval(rv) for rv in raw_vals]
            bars = ax.bar(x + (i - 1.5) * w, vals, width=w, color=colors[d],
                          edgecolor="white", linewidth=0.5, label=labels[d])
            for b, v, rv in zip(bars, vals, raw_vals):
                ax.text(b.get_x() + b.get_width() / 2, v, fmt_half_up(rv, places),
                        ha="center", va="bottom", fontsize=7.0, color=PALETTE["dark"])
        ax.set_xticks(x)
        ax.set_xticklabels(pat_labels)
        ax.set_ylabel(ylabel)
        ax.set_title(title)
        ax.grid(axis="x", visible=False)
        ax.margins(y=0.18)
    handles, lbls = axes[0].get_legend_handles_labels()
    fig.legend(handles, lbls, loc="upper center", bbox_to_anchor=(0.5, 1.03),
               ncol=4, fontsize=8.2)
    fig.tight_layout(w_pad=2.0, rect=(0, 0, 1, 0.94))
    fig.savefig(os.path.join(outdir, "fig3_disk_sched.png"))
    plt.close(fig)


def plot_stride_convergence(indir, outdir):
    rows = read_csv(os.path.join(indir, "stride.csv"))
    cutoffs = sorted({int(r["cutoff"]) for r in rows})
    idx = {(r["sched"], int(r["cutoff"])): r for r in rows}

    fig, axes = plt.subplots(1, 3, figsize=(9.2, 2.85))
    proc_specs = [
        ("a_share", "A (3 tickets, 50.0%)", 50.0, PALETTE["blue"], "o"),
        ("b_share", "B (2 tickets, 33.3%)", 100.0 / 3.0, PALETTE["green"], "s"),
        ("c_share", "C (1 ticket, 16.7%)", 100.0 / 6.0, PALETTE["orange"], "^"),
    ]
    for ax, sched, title in [
        (axes[0], "stride", "(a) Stride (q=1)"),
        (axes[1], "mlfq", "(b) MLFQ (q=1)"),
    ]:
        for col, lbl, tgt, color, mk in proc_specs:
            y = [fval(idx[(sched, c)][col]) * 100.0 for c in cutoffs]
            ax.plot(cutoffs, y, marker=mk, color=color, linewidth=1.8, markersize=5, label=lbl)
            ax.axhline(tgt, color=color, linestyle=":", linewidth=1.0, alpha=0.8)
        ax.set_xscale("log")
        ax.set_xticks(cutoffs)
        ax.get_xaxis().set_major_formatter(matplotlib.ticker.ScalarFormatter())
        ax.set_xlabel("Cutoff (elapsed ticks)")
        ax.set_ylabel("Cumulative CPU share (%)")
        ax.set_title(title)
        ax.set_ylim(0, 68)
    axes[0].legend(loc="upper right", fontsize=6.9)

    ax = axes[2]
    for sched, lbl, color, mk in [
        ("stride", "Stride (q=1)", PALETTE["blue"], "o"),
        ("mlfq", "MLFQ (q=1)", PALETTE["orange"], "s"),
    ]:
        y = [fval(idx[(sched, c)]["max_abs_err_pp"]) for c in cutoffs]
        ax.plot(cutoffs, y, marker=mk, color=color, linewidth=1.9, markersize=5.5, label=lbl)
        for cx, cy in zip(cutoffs, y):
            if sched == "stride" and cx == 10:
                ax.text(cx * 1.15, cy + 0.55, f"{cy:.2f}", ha="left", va="bottom",
                        fontsize=6.8, color=color)
            else:
                ax.text(cx, cy + 0.65, f"{cy:.2f}", ha="center", va="bottom",
                        fontsize=6.8, color=color)
    ax.set_xscale("log")
    ax.set_xticks(cutoffs)
    ax.get_xaxis().set_major_formatter(matplotlib.ticker.ScalarFormatter())
    ax.set_xlabel("Cutoff (elapsed ticks)")
    ax.set_ylabel("Max |share - target| (pp)")
    ax.set_title("(c) Max Absolute Error")
    ax.set_ylim(-0.5, 20.5)
    ax.legend(loc="center right")

    fig.tight_layout(w_pad=1.6)
    fig.savefig(os.path.join(outdir, "fig4_stride_convergence.png"))
    plt.close(fig)


def plot_stride_quantum(indir, outdir):
    rows = read_csv(os.path.join(indir, "stride_quantum.csv"))
    quanta = sorted({int(r["quantum"]) for r in rows})
    cutoffs = sorted({int(r["cutoff"]) for r in rows})
    idx = {(int(r["quantum"]), int(r["cutoff"])): r for r in rows}

    fig, axes = plt.subplots(1, 2, figsize=(8.4, 2.75), gridspec_kw={"width_ratios": [1.05, 1.15]})

    # (a) Deterministic Gantt traces for q=1 and q=2 over ticks 0..11.
    ax = axes[0]
    pcolors = {"A": PALETTE["blue"], "B": PALETTE["green"], "C": PALETTE["orange"]}
    seq_q1 = list("ABCABAABCABA")
    seq_q2 = list("AABBCCAABBAA")
    for row_y, seq in [(1.0, seq_q1), (0.0, seq_q2)]:
        for t, p in enumerate(seq):
            rect = mpatches.Rectangle((t, row_y - 0.32), 1.0, 0.64,
                                      facecolor=pcolors[p], edgecolor="white", linewidth=0.9)
            ax.add_patch(rect)
            ax.text(t + 0.5, row_y, p, ha="center", va="center",
                    color="white", fontsize=8.0, fontweight="bold")
    ax.plot([6, 6], [0.64, 1.40], color=PALETTE["dark"], linestyle="--", linewidth=1.1)
    ax.text(3.0, 1.44, "q=1 cycle 1 (3:2:1)", ha="center", fontsize=7.4, color=PALETTE["dark"])
    ax.text(9.0, 1.44, "q=1 cycle 2 (3:2:1)", ha="center", fontsize=7.4, color=PALETTE["dark"])
    ax.text(6.0, -0.49, "q=2 single cycle (6:4:2)", ha="center", fontsize=7.2, color=PALETTE["gray"])
    ax.set_xlim(0, 12)
    ax.set_ylim(-0.62, 1.62)
    ax.set_xticks(range(0, 13))
    ax.set_yticks([0.0, 1.0])
    ax.set_yticklabels(["q = 2", "q = 1"])
    ax.set_xlabel("Tick")
    ax.set_title("(a) First 12 Ticks on 3:2:1 Workload")
    ax.grid(False)

    # (b) Quantum sensitivity of max absolute error.
    ax = axes[1]
    qcolors = {1: PALETTE["blue"], 2: PALETTE["green"], 4: PALETTE["amber"], 10: PALETTE["orange"]}
    qmarkers = {1: "o", 2: "s", 4: "^", 10: "D"}
    for q in quanta:
        y = [fval(idx[(q, c)]["max_abs_err_pp"]) for c in cutoffs]
        ax.plot(cutoffs, y, marker=qmarkers[q], color=qcolors[q], linewidth=1.7,
                markersize=5, label=f"q = {q}")
    ax.set_xscale("log")
    ax.set_xticks(cutoffs)
    ax.get_xaxis().set_major_formatter(matplotlib.ticker.ScalarFormatter())
    ax.set_xlabel("Cutoff (elapsed ticks)")
    ax.set_ylabel("Max |share - target| (pp)")
    ax.set_title("(b) Quantum Sensitivity (Stride)")
    ax.set_ylim(bottom=-1)
    ax.legend(ncol=2, loc="upper right")

    fig.tight_layout(w_pad=1.8)
    fig.savefig(os.path.join(outdir, "fig5_stride_quantum.png"))
    plt.close(fig)


def plot_recovery(indir, outdir):
    rows = read_csv(os.path.join(indir, "recovery.csv"))
    shared = read_csv(os.path.join(indir, "recovery_shared.csv"))
    idx = {(r["policy"], int(r["interval"])): r for r in rows}
    intervals = [1, 5, 10, 20]
    x = np.arange(len(intervals))

    fig, axes = plt.subplots(1, 3, figsize=(9.2, 2.95), gridspec_kw={"width_ratios": [1.3, 0.95, 0.95]})

    # (a) Recovery delay vs interval + detection check count on twin axis.
    ax = axes[0]
    med = [fval(idx[("least-cpu", iv)]["median_delay"]) for iv in intervals]
    mxd = [fval(idx[("least-cpu", iv)]["max_delay"]) for iv in intervals]
    chk = [int(idx[("least-cpu", iv)]["detection_checks"]) for iv in intervals]

    ax2 = ax.twinx()
    bars = ax2.bar(x, chk, width=0.52, color="#DBEAFE", edgecolor="#93C5FD",
                   linewidth=0.7, zorder=0, label="Detection checks")
    for b, c in zip(bars, chk):
        if c == 16:
            ax2.text(b.get_x() + b.get_width() / 2, c - 2.0, f"{c}",
                     ha="center", va="top", fontsize=7.0, color="#1D4ED8", fontweight="bold")
        else:
            ax2.text(b.get_x() + b.get_width() / 2, c + 1.8, f"{c}",
                     ha="center", va="bottom", fontsize=7.0, color="#1D4ED8", fontweight="bold")
    ax2.set_ylabel("deadlock_check() calls", color="#1D4ED8")
    ax2.tick_params(axis="y", labelcolor="#1D4ED8")
    ax2.set_ylim(0, max(chk) * 1.40)
    ax2.grid(False)

    ax.set_zorder(ax2.get_zorder() + 1)
    ax.patch.set_visible(False)
    l1, = ax.plot(x, med, marker="o", color=PALETTE["blue"], linewidth=1.9,
                  markersize=5.5, label="Median delay")
    l2, = ax.plot(x, mxd, marker="s", color=PALETTE["orange"], linewidth=1.9,
                  markersize=5.5, label="Max delay")
    ax.set_xticks(x)
    ax.set_xticklabels([f"N={iv}" for iv in intervals])
    ax.set_xlabel("Detection interval (--deadlock-every N)")
    ax.set_ylabel("Recovery delay (ticks)")
    ax.set_ylim(-0.5, max(mxd) + 3.0)
    ax.set_title("(a) Delay vs. Check Overhead")
    ax.legend([l1, l2, bars], ["Median delay", "Max delay", "Check calls"],
              loc="upper center", fontsize=6.7)

    # (b) Independent 4-cycle workload: discarded CPU & outcomes.
    ax = axes[1]
    pols = ["detect-only", "least-cpu", "most-held"]
    plbl = ["Detect\nonly", "least-\ncpu", "most-\nheld"]
    pcol = [PALETTE["gray"], PALETTE["green"], PALETTE["orange"]]
    disc = [int(idx[(p, 5 if p != "detect-only" else 1)]["discarded_cpu"]) for p in pols]
    notes = ["0/8 done\n4 unres.", "4/8 done\n4 aborted", "4/8 done\n4 aborted"]
    bx = np.arange(len(pols))
    bs = ax.bar(bx, disc, width=0.56, color=pcol, edgecolor="white")
    for b, d, nt in zip(bs, disc, notes):
        ax.text(b.get_x() + b.get_width() / 2, d + 0.8, f"{d} ticks\n({nt})",
                ha="center", va="bottom", fontsize=6.7, color=PALETTE["dark"])
    ax.set_xticks(bx)
    ax.set_xticklabels(plbl)
    ax.set_ylabel("Total discarded CPU (ticks)")
    ax.set_title("(b) 4 Independent Cycles")
    ax.set_ylim(0, max(disc) * 1.38)
    ax.grid(axis="x", visible=False)

    # (c) Overlapping-hub workload.
    ax = axes[2]
    sidx = {r["policy"]: r for r in shared}
    sdisc = [int(sidx[p]["discarded_cpu"]) for p in pols]
    snotes = [
        f"{sidx[p]['finished']}/{sidx[p]['procs']} done\n{sidx[p]['aborted']} aborted"
        for p in pols
    ]
    bs = ax.bar(bx, sdisc, width=0.56, color=pcol, edgecolor="white")
    for b, d, nt in zip(bs, sdisc, snotes):
        ax.text(b.get_x() + b.get_width() / 2, d + 0.2, f"{d} ticks\n({nt})",
                ha="center", va="bottom", fontsize=6.7, color=PALETTE["dark"])
    ax.set_xticks(bx)
    ax.set_xticklabels(plbl)
    ax.set_ylabel("Total discarded CPU (ticks)")
    ax.set_title("(c) Overlapping-Hub Cycle")
    ax.set_ylim(0, max(sdisc) * 1.45)
    ax.grid(axis="x", visible=False)

    fig.tight_layout(w_pad=1.6)
    fig.savefig(os.path.join(outdir, "fig6_recovery_tradeoff.png"))
    plt.close(fig)


def main():
    indir = sys.argv[1] if len(sys.argv) > 1 else "results"
    outdir = sys.argv[2] if len(sys.argv) > 2 else os.path.join(indir, "plots")
    os.makedirs(outdir, exist_ok=True)
    setup_style()

    plot_sched(indir, outdir)
    plot_frames(indir, outdir)
    plot_disk(indir, outdir)
    plot_stride_convergence(indir, outdir)
    plot_stride_quantum(indir, outdir)
    plot_recovery(indir, outdir)
    print(f"wrote 6 figures to {outdir}")


if __name__ == "__main__":
    main()
