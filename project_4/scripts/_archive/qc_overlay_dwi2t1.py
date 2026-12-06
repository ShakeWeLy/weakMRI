# -*- coding: utf-8 -*-
"""b0→T1 QC 叠加图（matplotlib）：T1 灰度 + DWI mask 红色轮廓 + b0/FA 半透明热图。

用法:
  python qc_overlay_dwi2t1.py <T1> <MASK_BIN> <B0_in_T1> <FA_in_T1> <out_png>
"""
import sys
import numpy as np
import nibabel as nib
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt


def load(p):
    im = nib.load(p)
    return np.asanyarray(im.dataobj).astype(np.float64)


def main():
    t1_p, mask_p, b0_p, fa_p, out_p = sys.argv[1:6]
    t1 = load(t1_p)
    mask = load(mask_p) > 0.5
    b0 = load(b0_p)
    fa = load(fa_p)

    b0r = np.clip(b0 / (np.percentile(b0[b0 > 0], 99) + 1e-8), 0, 1)
    far = np.clip(fa / 0.7, 0, 1)

    # 三个方向 × 5 个层面
    planes = [
        ("axial", 2),
        ("coronal", 1),
        ("sagittal", 0),
    ]
    fig, axes = plt.subplots(3, 5, figsize=(16, 10))
    for r, (name, ax) in enumerate(planes):
        n = t1.shape[ax]
        sl = np.linspace(0.15, 0.85, 5) * n
        for c, s in enumerate(sl):
            idx = int(s)
            idx = min(max(idx, 0), n - 1)
            def take(vol):
                if ax == 0:
                    return vol[idx].T
                if ax == 1:
                    return vol[:, idx].T
                return vol[:, :, idx]
            A = take(t1)
            M = take(mask)
            B = take(b0r)
            F = take(far)
            vmax = np.percentile(t1[t1 > 0], 99) if (t1 > 0).any() else 1
            axi = axes[r, c]
            axi.imshow(np.clip(A / vmax, 0, 1), cmap="gray", origin="lower")
            axi.imshow(np.ma.masked_where(B < 0.15, B), cmap="autumn", alpha=0.35, origin="lower")
            axi.contour(M.astype(float), levels=[0.5], colors="cyan", linewidths=0.8)
            axi.contour(F, levels=[0.5], colors="lime", linewidths=0.6)
            axi.set_title(f"{name} #{idx}", fontsize=9)
            axi.axis("off")
    fig.suptitle(
        "DWI→T1 QC (sub-100308 ses-post5m): gray=T1, orange=b0, cyan=DWI mask, green=FA=0.5",
        fontsize=12,
    )
    fig.tight_layout()
    fig.savefig(out_p, dpi=110)
    print("written ->", out_p)


if __name__ == "__main__":
    main()
