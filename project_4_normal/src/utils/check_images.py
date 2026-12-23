#!/usr/bin/env python3
"""叠加图 / 多行前后对比图（世界坐标重采样，共用裁剪框，同一组切片）。

单张叠加:   python check_images.py out.png ULAY OLAY
多行对比:   python check_images.py out.png ULAY OLAY1 OLAY2 ... --labels before after --mask brain.nii.gz
每行一个 overlay，列为 axial/coronal/sagittal 各 N 层；--mask 画青色轮廓并打印 Dice。
"""
import argparse

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import nibabel as nib
import numpy as np
from nibabel.processing import resample_from_to

plt.rcParams.update({"font.sans-serif": ["Microsoft YaHei", "SimHei", "DejaVu Sans"], "axes.unicode_minus": False})


def load_on(path, ref, order=1):
    im = nib.load(path)
    d = np.asanyarray(im.dataobj)
    if d.ndim == 4:
        im, d = nib.Nifti1Image(d[..., 0], im.affine), d[..., 0]
    if d.shape[:3] != ref.shape[:3] or not np.allclose(im.affine, ref.affine, atol=1e-3):
        d = np.asanyarray(resample_from_to(im, (ref.shape[:3], ref.affine), order=order).dataobj)
    return d.astype(np.float32)


def dice(a, b):
    return 2 * (a & b).sum() / max(a.sum() + b.sum(), 1)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("ulay")
    ap.add_argument("olays", nargs="+")
    ap.add_argument("--labels", nargs="*")
    ap.add_argument("--mask")
    ap.add_argument("--n", type=int, default=5)
    ap.add_argument("--vmax", type=float, default=None, help="overlay 上限，默认各自 p99")
    a = ap.parse_args()

    ref = nib.load(a.ulay)
    ul = load_on(a.ulay, ref)
    ovs = [load_on(p, ref) for p in a.olays]
    mask = load_on(a.mask, ref, 0) > 0.5 if a.mask else None
    labels = a.labels or [p.split("/")[-1].split("\\")[-1] for p in a.olays]

    # 共用裁剪框 = 所有 overlay 与底图前景的并集
    fg = (ul > np.percentile(ul[ul > 0], 5)) if (ul > 0).any() else np.ones_like(ul, bool)
    for o in ovs:
        fg |= o > 0
    lo = [np.nonzero(fg.any(axis=tuple(j for j in range(3) if j != i)))[0][[0, -1]] for i in range(3)]

    fig, axes = plt.subplots(len(ovs) * 3, a.n, figsize=(2.6 * a.n, 2.4 * 3 * len(ovs)), squeeze=False)
    for r, (o, lab) in enumerate(zip(ovs, labels)):
        vmax = a.vmax or (np.percentile(o[o > 0], 99) if (o > 0).any() else 1)
        tag = f"{lab}\nnonzero {100 * (o > 0).mean():.1f}%"
        if mask is not None:
            tag += f"  Dice {dice(o > 0, mask):.3f}"
        for v in range(3):
            idx = np.linspace(lo[v][0], lo[v][1], a.n + 2)[1:-1].astype(int)
            for c, k in enumerate(idx):
                sl = [slice(lo[0][0], lo[0][1] + 1), slice(lo[1][0], lo[1][1] + 1), slice(lo[2][0], lo[2][1] + 1)]
                sl[v] = k
                ax = axes[r * 3 + v, c]
                ax.imshow(np.rot90(ul[tuple(sl)]), cmap="gray", vmax=np.percentile(ul, 99.5))
                ov = np.rot90(o[tuple(sl)])
                ax.imshow(np.ma.masked_where(ov <= 0, ov), cmap="autumn", vmin=0, vmax=vmax, alpha=0.6)
                if mask is not None:
                    ax.contour(np.rot90(mask[tuple(sl)]), [0.5], colors="cyan", linewidths=0.7)
                ax.set_xticks([]); ax.set_yticks([])
                if r == 0 or v == 0:
                    ax.set_title(f"{['sag', 'cor', 'axi'][v]} #{k}", fontsize=8)
            axes[r * 3 + v, 0].set_ylabel(tag if v == 1 else "", fontsize=9)
    fig.tight_layout()
    fig.savefig(a.out, dpi=110)
    print("written", a.out)


if __name__ == "__main__":
    main()
