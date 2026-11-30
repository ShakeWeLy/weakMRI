"""预处理 QC 可视化 (无 T1 / EPI->MNI 流程)

每人输出到 preproc_results/qc/<sub_id>/ :
  - fd.png              头动 Framewise Displacement
  - mean_epi_mni.png    配准后平均 EPI 轴位切片
  - aal_ts_heatmap.png  AAL116 时序热图
  - overview.png        三联图汇总

用法:
  python scripts/viz/qc_visualize.py              # 全部有 roi 的受试者
  python scripts/viz/qc_visualize.py sub-003S5130
"""
from __future__ import annotations

import csv
import sys
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import nibabel as nib
import numpy as np

PROJ = Path(r"F:/MRI/project_3")
PRE = PROJ / "preproc"
OUT = PROJ / "preproc_results" / "qc"
MNI = PROJ / "resources" / "mni" / "mni_2mm_aal_grid.nii.gz"


def fd_power(m: np.ndarray) -> np.ndarray:
    rot = np.deg2rad(m[:, :3]) * 50.0
    trans = m[:, 3:6]
    d = np.abs(np.diff(np.hstack([rot, trans]), axis=0))
    return np.concatenate([[0.0], d.sum(axis=1)])


def ortho_slices(vol: np.ndarray, n: int = 6) -> np.ndarray:
    """取轴位中间一段等间距切片, 拼成一行。vol: x,y,z"""
    z = vol.shape[2]
    idxs = np.linspace(z * 0.25, z * 0.75, n).astype(int)
    tiles = [np.rot90(vol[:, :, i]) for i in idxs]
    return np.concatenate(tiles, axis=1)


def plot_subject(sid: str) -> Path:
    d = PRE / sid
    qdir = OUT / sid
    qdir.mkdir(parents=True, exist_ok=True)

    mot = np.loadtxt(d / "motion.1D")
    if mot.ndim == 1:
        mot = mot.reshape(1, -1)
    fd = fd_power(mot)
    ts = np.loadtxt(d / "roi_aal116_ts.1D")
    if ts.ndim == 1:
        ts = ts.reshape(1, -1)

    mean_path = d / "mean_mni.nii.gz"
    mask_path = d / "mask_mni.nii.gz"
    has_epi = mean_path.exists() and mask_path.exists()
    mosaic = None
    vmin, vmax = 0, 1
    if has_epi:
        mean_mni = nib.load(str(mean_path)).get_fdata()
        mask = nib.load(str(mask_path)).get_fdata() > 0
        epi_show = mean_mni * mask
        vals = epi_show[mask]
        vmin, vmax = np.percentile(vals, [2, 98]) if vals.size else (0, 1)
        mosaic = ortho_slices(epi_show)

    # --- FD ---
    fig, ax = plt.subplots(figsize=(8, 2.8))
    ax.plot(fd, lw=0.9, color="#1f4e79")
    ax.axhline(0.5, color="#c0392b", ls="--", lw=0.8, label="FD=0.5 mm")
    ax.set_xlabel("Volume (after discard)")
    ax.set_ylabel("FD (mm)")
    ax.set_title(f"{sid}  meanFD={fd[1:].mean():.3f}  maxFD={fd.max():.3f}")
    ax.legend(loc="upper right", fontsize=8)
    fig.tight_layout()
    fig.savefig(qdir / "fd.png", dpi=120)
    plt.close(fig)

    # --- mean EPI MNI (optional; may be cleaned after preproc) ---
    if mosaic is not None:
        fig, ax = plt.subplots(figsize=(10, 2.2))
        ax.imshow(mosaic, cmap="gray", vmin=vmin, vmax=vmax, origin="lower")
        ax.set_axis_off()
        ax.set_title(f"{sid} mean EPI in MNI (masked)")
        fig.tight_layout()
        fig.savefig(qdir / "mean_epi_mni.png", dpi=120)
        plt.close(fig)

    # --- AAL heatmap ---
    zts = (ts - ts.mean(axis=0, keepdims=True)) / (ts.std(axis=0, keepdims=True) + 1e-6)
    fig, ax = plt.subplots(figsize=(9, 4.5))
    im = ax.imshow(zts.T, aspect="auto", cmap="RdBu_r", vmin=-3, vmax=3, interpolation="nearest")
    ax.set_xlabel("Volume")
    ax.set_ylabel("AAL ROI (1-116)")
    ax.set_title(f"{sid} AAL116 z-scored time series")
    fig.colorbar(im, ax=ax, fraction=0.02, pad=0.02)
    fig.tight_layout()
    fig.savefig(qdir / "aal_ts_heatmap.png", dpi=120)
    plt.close(fig)

    # --- overview ---
    nrows = 3 if mosaic is not None else 2
    fig = plt.figure(figsize=(10, 2.4 * nrows))
    ax1 = fig.add_subplot(nrows, 1, 1)
    ax1.plot(fd, lw=0.9, color="#1f4e79")
    ax1.axhline(0.5, color="#c0392b", ls="--", lw=0.8)
    ax1.set_ylabel("FD (mm)")
    ax1.set_title(sid)

    row = 2
    if mosaic is not None:
        ax2 = fig.add_subplot(nrows, 1, row)
        ax2.imshow(mosaic, cmap="gray", vmin=vmin, vmax=vmax, origin="lower")
        ax2.set_axis_off()
        ax2.set_title("mean EPI → MNI")
        row += 1

    ax3 = fig.add_subplot(nrows, 1, row)
    ax3.imshow(zts.T, aspect="auto", cmap="RdBu_r", vmin=-3, vmax=3, interpolation="nearest")
    ax3.set_xlabel("Volume")
    ax3.set_ylabel("AAL ROI")
    ax3.set_title("AAL116 timeseries (z)")
    fig.tight_layout()
    out = qdir / "overview.png"
    fig.savefig(out, dpi=130)
    plt.close(fig)
    print(f"QC -> {out}", flush=True)
    return out


def write_index(subs: list[str]):
    lines = [
        "<!DOCTYPE html><html><head><meta charset='utf-8'>",
        "<title>ANDI4.1 fMRI QC</title>",
        "<style>body{font-family:sans-serif;margin:24px} "
        "img{max-width:100%;border:1px solid #ddd;margin:8px 0} "
        "h2{margin-top:32px;border-bottom:1px solid #ccc}</style></head><body>",
        "<h1>fMRI preprocessing QC (EPI→MNI, no T1)</h1>",
    ]
    sum_csv = PROJ / "preproc_results" / "preproc_summary.csv"
    if sum_csv.exists():
        lines.append("<h2>Summary</h2><pre>")
        lines.append(sum_csv.read_text(encoding="utf-8-sig"))
        lines.append("</pre>")
    for s in subs:
        ov = OUT / s / "overview.png"
        if ov.exists():
            rel = ov.relative_to(OUT.parent).as_posix()
            lines.append(f"<h2>{s}</h2><img src='../{rel}'/>")
    lines.append("</body></html>")
    index = OUT / "index.html"
    index.write_text("\n".join(lines), encoding="utf-8")
    print(f"Index -> {index}", flush=True)


def main():
    only = sys.argv[1] if len(sys.argv) > 1 else None
    subs = sorted(p.name for p in PRE.iterdir() if p.is_dir() and p.name.startswith("sub-"))
    if only:
        subs = [s for s in subs if s == only]
    done = []
    for s in subs:
        if not (PRE / s / "roi_aal116_ts.1D").exists():
            print(f"skip {s}: not preprocessed", flush=True)
            continue
        plot_subject(s)
        done.append(s)
    if done:
        write_index(done)
    else:
        print("nothing to plot", flush=True)


if __name__ == "__main__":
    main()
