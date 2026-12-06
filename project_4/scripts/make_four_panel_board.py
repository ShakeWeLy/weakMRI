# -*- coding: utf-8 -*-
"""把一个 session 的 4 张管线 QC 渲染拼成 PPT 风格四宫格。

用法:
  python make_four_panel_board.py OUT.png SRC_DIR TITLE [SUBTITLE]

SRC_DIR 需含（axi 三切面渲染）:
  qc/anat_t1_on_nmt.axi.png
  qc/epi_on_nmt.axi.png
  dwi/align_aw/qc_fa_on_t1.axi.png
  dwi/align_aw/qc_b0_on_t1.axi.png
"""
import sys
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

matplotlib.rcParams["font.sans-serif"] = [
    "Microsoft YaHei", "SimHei", "DejaVu Sans",
]
matplotlib.rcParams["axes.unicode_minus"] = False

TILES = [
    ("qc/anat_t1_on_nmt.axi.png", "T1 on NMT"),
    ("qc/epi_on_nmt.axi.png", "EPI on NMT"),
    ("dwi/align_aw/qc_fa_on_t1.axi.png", "FA on T1"),
    ("dwi/align_aw/qc_b0_on_t1.axi.png", "b0 in T1"),
]


def main():
    out = Path(sys.argv[1])
    src = Path(sys.argv[2])
    title = sys.argv[3] if len(sys.argv) > 3 else src.name
    subtitle = sys.argv[4] if len(sys.argv) > 4 else ""

    fig, axes = plt.subplots(2, 2, figsize=(11.5, 7.6), dpi=150)
    fig.suptitle(title, fontsize=15, fontweight="bold", y=0.985)
    if subtitle:
        fig.text(0.5, 0.945, subtitle, ha="center", fontsize=10, color="#475569")

    missing = []
    for ax, (rel, name) in zip(axes.ravel(), TILES):
        p = src / rel
        if p.exists():
            ax.imshow(plt.imread(str(p)))
            ax.set_title(name, fontsize=12, pad=6)
        else:
            ax.text(0.5, 0.5, f"{name}\n[缺图: {rel}]", ha="center",
                    va="center", fontsize=10, color="#9CA3AF")
            missing.append(rel)
        ax.axis("off")

    fig.tight_layout(rect=[0, 0, 1, 0.935])
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print(f"written -> {out}" + (f"  (missing: {missing})" if missing else ""))


if __name__ == "__main__":
    main()
