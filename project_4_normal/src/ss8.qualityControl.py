#!/usr/bin/env python3
"""ss8：全部 session 的 QC 汇总表 + 指标图 + 每 session 连接图。

python ss8.qualityControl.py [--out-root ../output]
→ <out-root>/qc_summary.tsv、qc_summary.png、<id>/<ses>/qc/connectivity.png
阈值依据 100308/post5m 排障：anat_dice<0.85 = AW 剥颅失败；FA→NMT 覆盖 <50% = 变换链坏。
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import nibabel as nib
import numpy as np

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE / "utils"))
from parse_netcc import gsr_from_cc, mean_offdiag, read_netcc  # noqa: E402

FLAGS = {"anat_dice": (0.85, "<"), "dwi_dice": (0.75, "<"), "fa_nmt_cover": (50, "<"),
         "censor_pct": (30, ">"), "fc_mean_raw": (0.08, ">")}


def num(path):
    try:
        return float(Path(path).read_text().split()[0])
    except (OSError, ValueError, IndexError):
        return np.nan


def ss_review(ses):
    f = ses / "func_rest" / "rest.results" / "out.ss_review.rest.txt"
    out = {"motion": np.nan, "censor_pct": np.nan, "tsnr": np.nan}
    if f.exists():
        t = f.read_text(errors="replace")
        for k, pat in [("motion", r"average motion \(per TR\)\s*:\s*([\d.]+)"),
                       ("censor_pct", r"censor fraction\s*:\s*([\d.]+)"),
                       ("tsnr", r"TSNR average\s*:\s*([\d.]+)")]:
            m = re.search(pat, t)
            if m:
                out[k] = float(m.group(1)) * (100 if k == "censor_pct" else 1)
    return out


def row(ses):
    r = {"subject": ses.parent.name, "session": ses.name,
         "anat_dice": num(ses / "qc" / "anat_dice.txt"), "dwi_dice": num(ses / "qc" / "dwi_dice.txt")}
    fa = ses / "dwi" / "align_t1" / "fa_in_nmt.nii.gz"
    r["fa_nmt_cover"] = 100 * (np.asanyarray(nib.load(fa).dataobj) > 0).mean() if fa.exists() else np.nan
    r.update(ss_review(ses))
    nc = ses / "func_pp" / "D99_000.netcc"
    if nc.exists():
        R = read_netcc(nc)[1]
        r["fc_mean_raw"], r["fc_mean_gsr"] = mean_offdiag(R), mean_offdiag(gsr_from_cc(R))
    lab = ses / "dwi" / "connectome" / "nodes_labels.tsv"
    r["sc_nodes"] = len(lab.read_text().splitlines()) - 1 if lab.exists() else np.nan
    bad = [k for k, (t, op) in FLAGS.items()
           if np.isfinite(r.get(k, np.nan)) and (r[k] < t if op == "<" else r[k] > t)]
    r["flags"] = ",".join(bad) or "ok"
    return r


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out-root", type=Path, default=HERE.parent / "output")
    ap.add_argument("--no-plots", action="store_true")
    a = ap.parse_args()

    sess = sorted(p for p in a.out_root.glob("*/ses-*") if p.is_dir())
    if not sess:
        sys.exit(f"{a.out_root} 下没有 <id>/ses-* 目录")
    rows = [row(s) for s in sess]
    cols = list(rows[0])
    tsv = a.out_root / "qc_summary.tsv"
    with open(tsv, "w", encoding="utf-8") as f:
        f.write("\t".join(cols) + "\n")
        for r in rows:
            f.write("\t".join(f"{r.get(c, ''):.4g}" if isinstance(r.get(c), float) else str(r.get(c, "")) for c in cols) + "\n")
    print(open(tsv, encoding="utf-8").read())

    metrics = ["anat_dice", "dwi_dice", "fa_nmt_cover", "fc_mean_raw", "fc_mean_gsr", "censor_pct"]
    names = [f"{r['subject']}\n{r['session'][4:]}" for r in rows]
    fig, axes = plt.subplots(len(metrics), 1, figsize=(max(8, 0.55 * len(rows)), 2.0 * len(metrics)), sharex=True)
    for ax, m in zip(axes, metrics):
        v = np.array([r.get(m, np.nan) for r in rows], float)
        col = ["#C44E52" if m in r["flags"] else "#4C72B0" for r in rows]
        ax.bar(range(len(v)), np.nan_to_num(v), color=col)
        if m in FLAGS:
            ax.axhline(FLAGS[m][0], ls="--", lw=0.8, color="gray")
        ax.set_ylabel(m, fontsize=8)
    axes[-1].set_xticks(range(len(names)), names, fontsize=7, rotation=90)
    fig.tight_layout()
    fig.savefig(a.out_root / "qc_summary.png", dpi=110)

    if not a.no_plots:
        for s in sess:
            subprocess.run([sys.executable, str(HERE / "utils" / "plot_qc.py"), str(s)], check=False)


if __name__ == "__main__":
    main()
