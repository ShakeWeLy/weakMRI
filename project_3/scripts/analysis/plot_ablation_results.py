"""汇总消融实验日志并画柱状图（种子间均值 ± 样本标准差）。
日志期望: logs/ablation10/abl10_{none,woF,woS,woC,woD}_s{42..51}.log
含行: 五折结果 (mean ± std): AUC ... | ACC ... | SEN ... | SPE ... | BAC ...
"""
from __future__ import annotations

import re
from pathlib import Path

import matplotlib.pyplot as plt
import numpy as np

LOGDIR = Path(r"F:/MRI/project_3/logs/ablation10")
OUTDIR = Path(r"F:/MRI/project_3/qc/ablation")
SEEDS = list(range(42, 52))
VARIANTS = [
    ("none", "DFSC"),
    ("woF", "w/o F (SC only)"),
    ("woS", "w/o S (FC only)"),
    ("woC", "w/o C (no coupling)"),
    ("woD", "w/o D (static FC)"),
]
METRICS = ["AUC", "ACC", "SEN", "SPE", "BAC"]
PAT = re.compile(
    r"AUC ([\d.]+)±[\d.]+ \| ACC ([\d.]+)±[\d.]+ \| "
    r"SEN ([\d.]+)±[\d.]+ \| SPE ([\d.]+)±[\d.]+ \| BAC ([\d.]+)±[\d.]+"
)


def load_one(abl: str, seed: int) -> dict[str, float] | None:
    p = LOGDIR / f"abl10_{abl}_s{seed}.log"
    if not p.exists():
        return None
    text = p.read_text(encoding="utf-8", errors="ignore")
    lines = [ln for ln in text.splitlines() if "五折结果" in ln]
    if not lines:
        return None
    m = PAT.search(lines[-1])
    if not m:
        return None
    return {k: float(m.group(i + 1)) * 100 for i, k in enumerate(METRICS)}


def aggregate() -> tuple[dict, list[str]]:
    means, stds, missing = {}, {}, []
    for abl, _ in VARIANTS:
        rows = []
        for s in SEEDS:
            r = load_one(abl, s)
            if r is None:
                missing.append(f"{abl}_s{s}")
            else:
                rows.append(r)
        if not rows:
            means[abl] = {k: float("nan") for k in METRICS}
            stds[abl] = {k: float("nan") for k in METRICS}
            continue
        means[abl] = {k: float(np.mean([r[k] for r in rows])) for k in METRICS}
        stds[abl] = {
            k: float(np.std([r[k] for r in rows], ddof=1)) if len(rows) > 1 else 0.0
            for k in METRICS
        }
    return {"mean": means, "std": stds, "n": {a: sum(1 for s in SEEDS if load_one(a, s)) for a, _ in VARIANTS}}, missing


def plot_bars(agg: dict) -> Path:
    OUTDIR.mkdir(parents=True, exist_ok=True)
    labels = [lab for _, lab in VARIANTS]
    x = np.arange(len(VARIANTS))
    width = 0.15
    colors = ["#2c7bb6", "#abd9e9", "#ffffbf", "#fdae61", "#d7191c"]

    fig, ax = plt.subplots(figsize=(10, 5.2), dpi=150)
    for i, metric in enumerate(METRICS):
        vals = [agg["mean"][a][metric] for a, _ in VARIANTS]
        errs = [agg["std"][a][metric] for a, _ in VARIANTS]
        ax.bar(
            x + (i - 2) * width,
            vals,
            width,
            yerr=errs,
            capsize=3,
            label=metric,
            color=colors[i],
            edgecolor="black",
            linewidth=0.4,
            error_kw={"elinewidth": 0.8, "capthick": 0.8},
        )
    ax.set_xticks(x)
    ax.set_xticklabels(labels, rotation=15, ha="right")
    ax.set_ylabel("Score (%)")
    ax.set_ylim(0, 100)
    ax.set_title("DFSC Ablation (10× stratified 5-fold, mean ± seed std)")
    ax.legend(ncols=5, loc="upper right", fontsize=9)
    ax.grid(axis="y", linestyle="--", alpha=0.4)
    fig.tight_layout()
    out = OUTDIR / "ablation_bar.png"
    fig.savefig(out)
    plt.close(fig)
    return out


def write_table(agg: dict) -> Path:
    OUTDIR.mkdir(parents=True, exist_ok=True)
    lines = ["variant," + ",".join(f"{m}_mean,{m}_std" for m in METRICS)]
    for abl, lab in VARIANTS:
        cells = [lab]
        for m in METRICS:
            cells.append(f"{agg['mean'][abl][m]:.1f}")
            cells.append(f"{agg['std'][abl][m]:.1f}")
        lines.append(",".join(cells))
    out = OUTDIR / "ablation_summary.csv"
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return out


def main():
    agg, missing = aggregate()
    if missing:
        print("missing:", ", ".join(missing))
    for abl, lab in VARIANTS:
        n = agg["n"][abl]
        print(f"[{lab}] n={n}/10  " + " | ".join(
            f"{m} {agg['mean'][abl][m]:.1f}±{agg['std'][abl][m]:.1f}" for m in METRICS
        ))
    csv_p = write_table(agg)
    png_p = plot_bars(agg)
    print(f"Wrote {csv_p}")
    print(f"Wrote {png_p}")


if __name__ == "__main__":
    main()
