#!/usr/bin/env python3
"""单 session QC 图：FC(raw/GSR) 矩阵 + SC 矩阵 + 节点叠 FA。

python plot_qc.py <session 输出目录> [--atlas D99]  → <ses>/qc/connectivity.png
"""
import argparse
import sys
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import nibabel as nib
import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
from parse_netcc import gsr_from_cc, mean_offdiag, read_netcc, read_sc  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ses", type=Path)
    ap.add_argument("--atlas", default="D99")
    a = ap.parse_args()
    ses = a.ses

    panels = []
    fc = ses / "func_pp" / f"{a.atlas}_000.netcc"
    if fc.exists():
        _, R = read_netcc(fc)
        panels += [("FC raw", R, "RdBu_r", (-0.3, 0.3)), ("FC GSR", gsr_from_cc(R), "RdBu_r", (-0.3, 0.3))]
    conn = ses / "dwi" / "connectome"
    if (conn / "connectome_count.csv").exists():
        _, C = read_sc(conn)
        panels.append(("SC log1p(count)", np.log1p(C), "viridis", (0, None)))
    nodes, fa = conn / "nodes.nii.gz", ses / "dwi" / "fa.nii.gz"
    if not panels:
        sys.exit(f"{ses} 无 FC/SC 结果")

    n = len(panels) + (nodes.exists() and fa.exists())
    fig, axes = plt.subplots(1, n, figsize=(4.2 * n, 4))
    axes = np.atleast_1d(axes)
    for ax, (t, M, cm, (lo, hi)) in zip(axes, panels):
        im = ax.imshow(M, cmap=cm, vmin=lo, vmax=hi)
        ax.set_title(f"{t}\nmean={mean_offdiag(M):.3f}  N={len(M)}", fontsize=10)
        fig.colorbar(im, ax=ax, fraction=0.046)
    if n > len(panels):
        f, nd = np.asanyarray(nib.load(fa).dataobj), np.asanyarray(nib.load(nodes).dataobj)
        k = f.shape[2] // 2
        axes[-1].imshow(np.rot90(f[:, :, k]), cmap="gray")
        axes[-1].imshow(np.rot90(np.ma.masked_equal(nd[:, :, k], 0)), cmap="tab20", alpha=0.5)
        axes[-1].set_title(f"nodes on FA  ({int(nd.max())} ROI)", fontsize=10)
    for ax in axes:
        ax.set_xticks([]); ax.set_yticks([])
    fig.suptitle(ses.as_posix().rsplit("/", 2)[-2] + " " + ses.name)
    fig.tight_layout()
    out = ses / "qc" / "connectivity.png"
    out.parent.mkdir(exist_ok=True)
    fig.savefig(out, dpi=110)
    print("written", out)


if __name__ == "__main__":
    main()
