#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""T1→NMT QC 带模板脑轮廓线 + 量化图注（破解"看着还行"错觉）。

背景：@chauffeur 的 anat_t1_on_nmt 只能看"位置"，看不出"覆盖缺口"——
skull-strip 故障的形态是"位置对、体积缩"。本脚本固定给出：
  - 模板脑轮廓线（青色）：缺口与背景一眼可分
  - 图注 Dice / 体积上限 cap / 覆盖率 cover / 双方体积
  - 切面沿脑 bbox 均匀铺开（不是 3 张正中切面），外周缺口藏不住

用法:
  python qc_t1_on_nmt_contour.py \
      --warped  .../sub-XXX_anat_warp2std_nsu.nii.gz \
      --template .../NMT_v2.1_sym_05mm_SS.nii.gz \
      --brainmask .../NMT_v2.1_sym_05mm_brainmask.nii.gz \
      --out qc/anat_t1_on_nmt_contour.png --label "sub-XXX ses-YYY"
"""
from __future__ import annotations

import argparse
from pathlib import Path

import nibabel as nib
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy.ndimage import binary_erosion


def _font(size: int = 15) -> ImageFont.ImageFont:
    for name in ("DejaVuSans.ttf", "arial.ttf", "Arial.ttf"):
        try:
            return ImageFont.truetype(name, size=size)
        except Exception:
            pass
    return ImageFont.load_default()


def _robust(x: np.ndarray, lo: float = 1.0, hi: float = 99.5) -> tuple[float, float]:
    x = x[np.isfinite(x)]
    if x.size == 0:
        return 0.0, 1.0
    a, b = np.percentile(x, [lo, hi])
    if not np.isfinite(a) or not np.isfinite(b) or a == b:
        return float(np.nanmin(x)), float(np.nanmax(x) + 1e-6)
    return float(a), float(b)


def _u8(sl: np.ndarray, vmin: float, vmax: float) -> np.ndarray:
    y = (sl.astype(np.float32) - vmin) / (vmax - vmin + 1e-8)
    return (np.clip(y, 0, 1) * 255.0 + 0.5).astype(np.uint8)


def _load3d(path: str) -> nib.Nifti1Image:
    img = nib.load(path)
    data = np.asanyarray(img.dataobj)
    if data.ndim == 4:
        data = data[..., 0]
    return nib.Nifti1Image(np.asarray(data, dtype=np.float32), img.affine)


def _like(img: nib.Nifti1Image, ref: nib.Nifti1Image) -> np.ndarray:
    if img.shape == ref.shape and np.allclose(img.affine, ref.affine, atol=1e-3):
        return np.asanyarray(img.dataobj).astype(np.float32)
    from nibabel.processing import resample_from_to
    out = resample_from_to(img, (ref.shape, ref.affine), order=1)
    return np.asanyarray(out.dataobj).astype(np.float32)


def _slice_rgb(base_sl, olay_sl, edge_sl):
    vmin, vmax = _robust(base_sl)
    u = _u8(base_sl, vmin, vmax)
    rgb = np.stack([u, u, u], axis=-1).astype(np.float32)
    if olay_sl is not None:
        m = olay_sl > 0
        if np.any(m):
            ovmin, ovmax = _robust(olay_sl[olay_sl > 0])
            ou = _u8(olay_sl, ovmin, ovmax).astype(np.float32)
            hot = np.stack([ou, ou * 0.45, ou * 0.1], axis=-1)
            rgb[m] = 0.45 * rgb[m] + 0.55 * hot[m]
    if edge_sl is not None:
        rgb[edge_sl] = (0.0, 255.0, 255.0)
    return np.clip(rgb, 0, 255).astype(np.uint8)


def _row(base, olay, edge, axis, idxs, h):
    ims = []
    for i in idxs:
        sl = [slice(None)] * 3
        sl[axis] = i
        b = np.rot90(base[tuple(sl)])
        o = None if olay is None else np.rot90(olay[tuple(sl)])
        e = None if edge is None else np.rot90(edge[tuple(sl)])
        ims.append(Image.fromarray(_slice_rgb(b, o, e)))
    w = max(1, int(ims[0].width * h / ims[0].height))
    ims = [im.resize((w, h), Image.BILINEAR) for im in ims]
    return ims


def main() -> None:
    ap = argparse.ArgumentParser(description="T1->NMT QC with template brain contour")
    ap.add_argument("--warped", required=True, help="warped T1 SS (warp2std_nsu)")
    ap.add_argument("--template", required=True, help="NMT SS")
    ap.add_argument("--brainmask", required=True, help="NMT brainmask")
    ap.add_argument("--out", required=True)
    ap.add_argument("--label", default="")
    ap.add_argument("--thr", type=float, default=0.02, help="warped 二值化阈值")
    ap.add_argument("--nslices", default="6,4,4", help="axi,cor,sag 切面数")
    ap.add_argument("--height", type=int, default=170)
    ap.add_argument("--plain", action="store_true",
                    help="不画模板脑轮廓线、不写图注（对照用）")
    args = ap.parse_args()

    w_img = _load3d(args.warped)
    t_img = _load3d(args.template)
    b_img = _load3d(args.brainmask)

    tmpl = np.asanyarray(t_img.dataobj).astype(np.float32)
    warped = _like(w_img, t_img)
    bm = _like(b_img, t_img) > 0.5
    wbin = warped > args.thr

    vvox = float(np.prod(t_img.header.get_zooms()[:3])) / 1000.0  # cm3
    na, nb, ov = int(wbin.sum()), int(bm.sum()), int((wbin & bm).sum())
    dice = 2.0 * ov / (na + nb) if (na + nb) else 0.0
    cap = 2.0 * na / (na + nb) if (na + nb) else 0.0   # 完全落入时的上限
    cover = ov / nb if nb else 0.0

    edge = None if args.plain else (bm & ~binary_erosion(bm, iterations=1))

    n_axi, n_cor, n_sag = (int(x) for x in args.nslices.split(","))
    bb = np.array(np.nonzero(bm))
    rows = []
    for axis, n in ((2, n_axi), (1, n_cor), (0, n_sag)):
        lo, hi = int(bb[axis].min()), int(bb[axis].max())
        idxs = np.linspace(lo, hi, n).astype(int).tolist()
        rows.append(_row(tmpl, warped, edge, axis, idxs, args.height))

    gap, pad = 6, 10
    title_h = 46
    row_w = max(sum(i.width for i in r) + gap * (len(r) - 1) for r in rows)
    total_w = row_w + pad * 2
    total_h = sum(r[0].height for r in rows) + gap * (len(rows) - 1) + title_h + pad * 2 + 22 * len(rows)
    canvas = Image.new("RGB", (total_w, total_h), (12, 12, 12))
    draw = ImageDraw.Draw(canvas)
    f1, f2 = _font(16), _font(13)

    title = args.label or Path(args.warped).name
    draw.text((pad, 6), title, fill=(255, 255, 255), font=f1)
    if not args.plain:
        draw.text(
            (pad, 26),
            "Dice=%.4f   cap=%.4f (perfect-containment max)   cover=%.1f%%   "
            "warped=%.1f cm3 / template brain=%.1f cm3" % (dice, cap, 100 * cover, na * vvox, nb * vvox),
            fill=(255, 220, 120),
            font=f2,
        )

    y = pad + title_h
    for (axis_lab, r) in zip(("axi", "cor", "sag"), rows):
        x = pad
        draw.text((pad, y), axis_lab, fill=(160, 160, 160), font=f2)
        y += 18
        for im in r:
            canvas.paste(im, (x, y))
            x += im.width + gap
        y += r[0].height + gap

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    if out.suffix.lower() != ".png":
        out = out.with_suffix(".png")
    canvas.save(out)
    print("wrote %s" % out)
    print("Dice=%.4f cap=%.4f cover=%.1f%% warped=%.1fcm3 template=%.1fcm3"
          % (dice, cap, 100 * cover, na * vvox, nb * vvox))


if __name__ == "__main__":
    main()
