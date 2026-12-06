# -*- coding: utf-8 -*-
"""多行对比 QC 图（大图排版、自动裁剪到脑区）：N 行数据逐层并排。

用法:
  python qc_compare_before_after.py out.png UNDERLAY FUNC_MAX N_SLICES REF_MASK CROP \
      LABEL VOL MASK [LABEL VOL MASK ...]

  FUNC_MAX : 数值 或 auto（取所有行非零体素 p99）
  N_SLICES : 每个方向的层数
  REF_MASK : 参考 mask（算 Dice/inside_frac 用），可写 "-"
  CROP     : shared = 所有行共用一个裁剪框（空间可比，适合同空间对比）
             row    = 每行按自身内容裁剪（各行放大显示，适合内容位置相差极远的场景）
  MASK     : 每行的 mask（画青色轮廓），可写 "-"

行标签会自动附加 nonzero%/p99；与 REF_MASK 的 Dice 也打印。
"""
import sys
import numpy as np
import nibabel as nib
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt


def load(p):
    im = nib.load(p)
    return im, np.asanyarray(im.dataobj).astype(np.float64)


def sample_to(src_im, src_d, dst_im):
    """把 src 体数据按世界坐标 NN 采样到 dst 网格。"""
    shape = dst_im.shape[:3]
    i, j, k = np.mgrid[0:shape[0], 0:shape[1], 0:shape[2]]
    ijk = np.stack([i.ravel(), j.ravel(), k.ravel()], 1).astype(np.float64)
    ph = dst_im.affine @ np.hstack([ijk, np.ones((ijk.shape[0], 1))]).T
    v = np.linalg.inv(src_im.affine) @ np.vstack([ph[:3], np.ones((1, ph.shape[1]))])
    vi = np.rint(v[:3]).astype(int)
    ok = np.all((vi >= 0) & (vi < np.array(src_im.shape[:3])[:, None]), 0)
    out = np.zeros(vi.shape[1], dtype=np.float64)
    idx = vi[:, ok]
    out[ok] = src_d[idx[0], idx[1], idx[2]]
    return out.reshape(shape)


def take(vol, ax, idx):
    if ax == 0:
        return vol[idx].T
    if ax == 1:
        return vol[:, idx].T
    return vol[:, :, idx]


def bbox_of(masks, vols, margin=10):
    region = None
    for m in masks:
        if m is not None and m.any():
            region = m if region is None else (region | m)
    for v in vols:
        nz = np.abs(v) > 0
        if nz.any():
            region = nz if region is None else (region | nz)
    if region is None or not region.any():
        return None
    ijk = np.array(np.nonzero(region))
    lo = np.maximum(ijk.min(1) - margin, 0)
    hi = np.minimum(ijk.max(1) + margin + 1, region.shape)
    return [slice(int(lo[d]), int(hi[d])) for d in range(3)]


def apply_crop(crop, *arrs):
    if crop is None:
        return arrs
    return tuple(a[crop[0], crop[1], crop[2]] if a is not None else None for a in arrs)


def main():
    out_png = sys.argv[1]
    ulay_p = sys.argv[2]
    func_max = sys.argv[3]
    nsl = int(sys.argv[4])
    ref_p = sys.argv[5]
    crop_mode = sys.argv[6]
    rest = sys.argv[7:]
    assert len(rest) % 3 == 0, "行参数必须是 LABEL VOL MASK 三元组"
    rows = [(rest[i], rest[i + 1], rest[i + 2]) for i in range(0, len(rest), 3)]

    ulay_im, ulay = load(ulay_p)
    ref = sample_to(*load(ref_p), ulay_im) > 0.5 if ref_p != "-" else None

    vols, masks, stats = [], [], []
    for label, vol_p, mask_p in rows:
        v = sample_to(*load(vol_p), ulay_im)
        m = sample_to(*load(mask_p), ulay_im) > 0.5 if mask_p != "-" else None
        vols.append(v)
        masks.append(m)
        nz = v[np.abs(v) > 0]
        p99 = float(np.percentile(nz, 99)) if nz.size else 0.0
        s = f"{label}\nnz={100 * (np.abs(v) > 0).mean():.1f}%  p99={p99:.3f}"
        if m is not None and ref is not None and m.sum() and ref.sum():
            inter = np.logical_and(m, ref).sum()
            dice = 2 * inter / (m.sum() + ref.sum())
            s += f"\nDice={dice:.3f}"
        stats.append(s)
        print(f"{label}: nonzero={100 * (np.abs(v) > 0).mean():.1f}%  p99={p99:.4f}")

    # ---- 裁剪 ----
    if crop_mode == "row":
        pairs = []
        for v, m in zip(vols, masks):
            crop = bbox_of([m], [v])
            u, vv, mm = apply_crop(crop, ulay, v, m)
            pairs.append((u, vv, mm))
    else:
        crop = bbox_of(masks, vols)
        u = apply_crop(crop, ulay)[0]
        vv_all = list(apply_crop(crop, *vols))
        mm_all = list(apply_crop(crop, *masks)) if masks else [None] * len(vols)
        pairs = [(u, vv_all[i], mm_all[i]) for i in range(len(vols))]
        if ref is not None:
            ref = apply_crop(crop, ref)[0]

    if func_max == "auto":
        vals = np.concatenate([np.abs(v[np.abs(v) > 0]) for _, v, _ in pairs if v is not None])
        fmax = float(np.percentile(vals, 99)) if vals.size else 1.0
    else:
        fmax = float(func_max)

    planes = [("axial", 2), ("coronal", 1), ("sagittal", 0)]
    n_rows = len(planes) * len(rows)
    cell = 5.0
    fig, axes = plt.subplots(n_rows, nsl, figsize=(cell * nsl, cell * n_rows), squeeze=False)
    colors = ["red", "green", "blue", "purple", "orange"]

    for r, (pname, ax) in enumerate(planes):
        for sub, (u, v, m) in enumerate(pairs):
            n = u.shape[ax]
            sl = (np.linspace(0.15, 0.85, nsl) * n).astype(int)
            vmax = float(np.percentile(u[u > 0], 99)) if (u > 0).any() else 1.0
            for c, idx in enumerate(sl):
                axi = axes[len(rows) * r + sub, c]
                axi.imshow(np.clip(take(u, ax, idx) / vmax, 0, 1), cmap="gray", origin="lower")
                o = take(v, ax, idx)
                om = np.ma.masked_where(np.abs(o) <= 0.05 * fmax, np.clip(np.abs(o) / fmax, 0, 1))
                axi.imshow(om, cmap="autumn", alpha=0.55, origin="lower", vmin=0, vmax=1)
                if m is not None and m.any():
                    axi.contour(take(m.astype(float), ax, idx), levels=[0.5], colors="cyan", linewidths=1.2)
                if sub == 0:
                    axi.set_title(f"{pname} #{idx}", fontsize=13)
                axi.set_xticks([])
                axi.set_yticks([])
                if c == 0:
                    axi.set_ylabel(stats[sub], fontsize=12, color=colors[sub % len(colors)])

    crop_note = "每行按自身内容裁剪" if crop_mode == "row" else "所有行共用同一视野"
    fig.suptitle(
        f"gray=underlay  orange=overlay  cyan=mask | {crop_note} | "
        f"{out_png.split(chr(92))[-1].split('/')[-1]}",
        fontsize=15,
    )
    fig.tight_layout(rect=(0, 0, 1, 0.98))
    fig.savefig(out_png, dpi=110)
    print("written ->", out_png)


if __name__ == "__main__":
    main()
