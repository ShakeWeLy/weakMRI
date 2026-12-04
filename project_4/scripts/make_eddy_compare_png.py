#!/usr/bin/env python3
"""100308/ses-post5m eddy on/off 对比图：FA / mean_b0 三平面并排 + FA 差值。"""
from __future__ import annotations

import sys
from pathlib import Path

import nibabel as nib
import numpy as np
from PIL import Image, ImageDraw, ImageFont

CMP = Path(r"E:\MRI\project_4\100308\ses-post5m\dwi_eddy_cmp")
NO = CMP / "no_eddy" / "dwi"
ED = CMP / "eddy" / "dwi"
QC = CMP / "compare"
QC.mkdir(parents=True, exist_ok=True)


def font(sz=16):
    for n in ("DejaVuSans.ttf", "arial.ttf", "Arial.ttf"):
        try:
            return ImageFont.truetype(n, size=sz)
        except Exception:
            pass
    return ImageFont.load_default()


def load3d(p: Path) -> np.ndarray:
    img = nib.load(str(p))
    d = np.asanyarray(img.dataobj)
    if d.ndim == 4:
        d = d[..., 0]
    return np.asarray(d, dtype=np.float32)


def robust(x, lo=1, hi=99):
    x = x[np.isfinite(x) & (x != 0)]
    if x.size == 0:
        return 0.0, 1.0
    a, b = np.percentile(x, [lo, hi])
    if not np.isfinite(a) or a == b:
        return float(np.nanmin(x)), float(np.nanmax(x) + 1e-6)
    return float(a), float(b)


def to_u8(sl, vmin, vmax):
    y = (sl - vmin) / (vmax - vmin + 1e-8)
    return (np.clip(y, 0, 1) * 255).astype(np.uint8)


def slice_rgb(base, olay, axis, idx, vmin, vmax, ovmax=1.0, alpha=0.45):
    if axis == 0:
        b = np.rot90(base[idx])
        o = np.rot90(olay[idx]) if olay is not None else None
    elif axis == 1:
        b = np.rot90(base[:, idx])
        o = np.rot90(olay[:, idx]) if olay is not None else None
    else:
        b = np.rot90(base[:, :, idx])
        o = np.rot90(olay[:, :, idx]) if olay is not None else None
    bu = to_u8(b, vmin, vmax)
    rgb = np.stack([bu] * 3, -1)
    if o is not None:
        ov = np.clip(o / max(ovmax, 1e-8), 0, 1)
        mask = ov > 0.15
        heat = np.zeros(b.shape + (3,), np.float32)
        heat[..., 0] = ov
        heat[..., 2] = 1 - ov
        rgb = rgb.astype(np.float32)
        rgb[mask] = (1 - alpha) * rgb[mask] + alpha * 255 * heat[mask]
        rgb = rgb.astype(np.uint8)
    return Image.fromarray(rgb)


def mid_slices(shape):
    return [shape[0] // 2, shape[1] // 2, shape[2] // 2]


def panel_row(base, olay, vmin, vmax, ovmax, labels, title):
    axes = [2, 0, 1]  # axi, sag, cor-ish
    names = ["axi", "sag", "cor"]
    ims = []
    for ax, nm, idx in zip(axes, names, mid_slices(base.shape)):
        im = slice_rgb(base, olay, ax, idx, vmin, vmax, ovmax)
        d = ImageDraw.Draw(im)
        d.text((4, 4), nm, fill=(255, 255, 0), font=font(14))
        ims.append(im)
    w, h = ims[0].size
    pad = 8
    out = Image.new("RGB", (w * 3 + pad * 4, h + pad * 2 + 22), (20, 20, 20))
    d = ImageDraw.Draw(out)
    d.text((pad, 4), title, fill=(255, 255, 255), font=font(16))
    for i, im in enumerate(ims):
        out.paste(im, (pad + i * (w + pad), pad + 20))
    return out


def save_fa_compare():
    fa_n = load3d(NO / "dti_fa.nii.gz")
    fa_e = load3d(ED / "dti_fa.nii.gz")
    fa_d = load3d(QC / "fa_absdiff.nii.gz")
    # common display range
    lo, hi = robust(fa_n, 2, 98)
    hi = min(hi, 1.0)
    rows = [
        panel_row(fa_n, None, 0, hi, 1, None, "FA  NO eddy"),
        panel_row(fa_e, None, 0, hi, 1, None, "FA  WITH eddy"),
        panel_row(fa_n, fa_d, 0, hi, float(np.percentile(fa_d, 99)), None,
                  "FA no_eddy  +  |diff| overlay (hot)"),
    ]
    w = max(r.size[0] for r in rows)
    h = sum(r.size[1] for r in rows) + 12
    out = Image.new("RGB", (w, h), (10, 10, 10))
    y = 0
    for r in rows:
        out.paste(r, (0, y))
        y += r.size[1] + 4
    path = QC / "compare_fa_eddy_vs_noeddy.png"
    out.save(path)
    print(f"wrote {path}")


def save_b0_compare():
    b_n = load3d(NO / "mean_b0.nii.gz")
    b_e = load3d(ED / "mean_b0.nii.gz")
    lo, hi = robust(np.concatenate([b_n.ravel()[::7], b_e.ravel()[::7]]), 2, 98)
    rows = [
        panel_row(b_n, None, lo, hi, 1, None, "mean_b0  NO eddy"),
        panel_row(b_e, None, lo, hi, 1, None, "mean_b0  WITH eddy"),
    ]
    w = max(r.size[0] for r in rows)
    h = sum(r.size[1] for r in rows) + 12
    out = Image.new("RGB", (w, h), (10, 10, 10))
    y = 0
    for r in rows:
        out.paste(r, (0, y))
        y += r.size[1] + 4
    path = QC / "compare_meanb0_eddy_vs_noeddy.png"
    out.save(path)
    print(f"wrote {path}")


def save_md_compare():
    md_n = load3d(NO / "dti_md.nii.gz")
    md_e = load3d(ED / "dti_md.nii.gz")
    lo, hi = robust(md_n, 2, 98)
    rows = [
        panel_row(md_n, None, lo, hi, 1, None, "MD  NO eddy"),
        panel_row(md_e, None, lo, hi, 1, None, "MD  WITH eddy"),
    ]
    w = max(r.size[0] for r in rows)
    h = sum(r.size[1] for r in rows) + 12
    out = Image.new("RGB", (w, h), (10, 10, 10))
    y = 0
    for r in rows:
        out.paste(r, (0, y))
        y += r.size[1] + 4
    path = QC / "compare_md_eddy_vs_noeddy.png"
    out.save(path)
    print(f"wrote {path}")


def fa_stats():
    fa_n = load3d(NO / "dti_fa.nii.gz")
    fa_e = load3d(ED / "dti_fa.nii.gz")
    m = (fa_n > 0.05) & np.isfinite(fa_n) & np.isfinite(fa_e)
    diff = fa_e[m] - fa_n[m]
    lines = [
        f"voxels FA_no>0.05: {int(m.sum())}",
        f"FA_no  mean={fa_n[m].mean():.4f} med={np.median(fa_n[m]):.4f}",
        f"FA_ed  mean={fa_e[m].mean():.4f} med={np.median(fa_e[m]):.4f}",
        f"dFA(ed-no) mean={diff.mean():+.4f} med={np.median(diff):+.4f} std={diff.std():.4f}",
        f"|dFA| mean={np.abs(diff).mean():.4f} p95={np.percentile(np.abs(diff),95):.4f} max={np.abs(diff).max():.4f}",
        f"corr={np.corrcoef(fa_n[m], fa_e[m])[0,1]:.4f}",
    ]
    text = "\n".join(lines) + "\n"
    (QC / "fa_compare_stats.txt").write_text(text)
    print(text)


if __name__ == "__main__":
    fa_stats()
    save_fa_compare()
    save_b0_compare()
    save_md_compare()
    print("done")
