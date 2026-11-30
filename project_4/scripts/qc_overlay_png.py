#!/usr/bin/env python3
"""无图形界面的 MRI 叠加 QC 图（替代 @chauffeur_afni + Xvfb）。

用法:
  python3 qc_overlay_png.py --ulay t1.nii.gz --out qc.png
  python3 qc_overlay_png.py --ulay epi.nii.gz --olay t1.nii.gz --out qc.png --ulay-vol 0
"""
from __future__ import annotations

import argparse
from pathlib import Path

import nibabel as nib
import numpy as np
from PIL import Image, ImageDraw, ImageFont


def _font(size: int = 14) -> ImageFont.ImageFont:
    for name in ("DejaVuSans.ttf", "arial.ttf", "Arial.ttf"):
        try:
            return ImageFont.truetype(name, size=size)
        except Exception:
            pass
    return ImageFont.load_default()


def _robust(x: np.ndarray, lo: float = 1.0, hi: float = 99.0) -> tuple[float, float]:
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


def _load3d(path: str, vol: int = 0) -> np.ndarray:
    img = nib.load(path)
    data = np.asanyarray(img.dataobj)
    if data.ndim == 4:
        data = data[..., min(vol, data.shape[3] - 1)]
    if data.ndim != 3:
        raise SystemExit(f"需要 3D/4D NIfTI: {path} shape={data.shape}")
    return np.asarray(data, dtype=np.float32)


def _resample_like(src: np.ndarray, src_aff: np.ndarray, ref: np.ndarray, ref_aff: np.ndarray) -> np.ndarray:
    """最近邻把 src 重采样到 ref 网格（简单仿射）。"""
    if src.shape == ref.shape and np.allclose(src_aff, ref_aff, atol=1e-3):
        return src
    # 用 nibabel resampling
    from nibabel.processing import resample_from_to

    src_img = nib.Nifti1Image(src, src_aff)
    ref_img = nib.Nifti1Image(np.zeros(ref.shape, dtype=np.float32), ref_aff)
    out = resample_from_to(src_img, ref_img, order=0)
    return np.asanyarray(out.dataobj).astype(np.float32)


def _slice_rgb(
    base: np.ndarray,
    overlay: np.ndarray | None,
    axis: int,
    idx: int,
    alpha: float = 0.45,
) -> np.ndarray:
    if axis == 0:
        b = np.rot90(base[idx, :, :])
        o = None if overlay is None else np.rot90(overlay[idx, :, :])
    elif axis == 1:
        b = np.rot90(base[:, idx, :])
        o = None if overlay is None else np.rot90(overlay[:, idx, :])
    else:
        b = np.rot90(base[:, :, idx])
        o = None if overlay is None else np.rot90(overlay[:, :, idx])

    vmin, vmax = _robust(base)
    u = _u8(b, vmin, vmax)
    rgb = np.stack([u, u, u], axis=-1).astype(np.float32)

    if o is not None:
        m = o > 0
        if np.any(m):
            ovmin, ovmax = _robust(overlay[overlay > 0]) if overlay is not None else (0.0, 1.0)
            ou = _u8(o, ovmin, ovmax).astype(np.float32)
            # 热色叠加
            hot = np.stack([ou, ou * 0.45, ou * 0.1], axis=-1)
            rgb[m] = (1.0 - alpha) * rgb[m] + alpha * hot[m]
    return np.clip(rgb, 0, 255).astype(np.uint8)


def _fit(im: Image.Image, h: int) -> Image.Image:
    w = max(1, int(im.width * h / im.height))
    return im.resize((w, h), Image.BILINEAR)


def main() -> None:
    ap = argparse.ArgumentParser(description="MRI overlay QC PNG (no Xvfb)")
    ap.add_argument("--ulay", required=True, help="底层图")
    ap.add_argument("--olay", default=None, help="叠加图（可选）")
    ap.add_argument("--out", required=True, help="输出 PNG")
    ap.add_argument("--ulay-vol", type=int, default=0)
    ap.add_argument("--olay-vol", type=int, default=0)
    ap.add_argument("--title", default="")
    ap.add_argument("--alpha", type=float, default=0.45)
    ap.add_argument("--height", type=int, default=320)
    args = ap.parse_args()

    ulay_img = nib.load(args.ulay)
    base = _load3d(args.ulay, args.ulay_vol)
    overlay = None
    if args.olay:
        olay_img = nib.load(args.olay)
        overlay = _load3d(args.olay, args.olay_vol)
        try:
            overlay = _resample_like(overlay, olay_img.affine, base, ulay_img.affine)
        except Exception:
            # 形状不同且重采样失败时，尝试简单裁剪/填充到同尺寸
            if overlay.shape != base.shape:
                raise SystemExit(
                    f"ulay/olay 形状不一致且无法重采样: {base.shape} vs {overlay.shape}"
                )

    nx, ny, nz = base.shape
    panels = [
        (_slice_rgb(base, overlay, 2, nz // 2, args.alpha), "axi"),
        (_slice_rgb(base, overlay, 1, ny // 2, args.alpha), "cor"),
        (_slice_rgb(base, overlay, 0, nx // 2, args.alpha), "sag"),
    ]

    imgs = [_fit(Image.fromarray(p[0]), args.height) for p in panels]
    gap = 8
    pad = 16
    title_h = 28
    total_w = sum(i.width for i in imgs) + gap * (len(imgs) - 1) + pad * 2
    total_h = args.height + title_h + pad * 2 + 18
    canvas = Image.new("RGB", (total_w, total_h), (12, 12, 12))
    draw = ImageDraw.Draw(canvas)
    font = _font(14)
    title = args.title or Path(args.ulay).name
    draw.text((pad, 8), title, fill=(255, 255, 255), font=font)

    x = pad
    y = pad + title_h
    for im, lab in zip(imgs, panels):
        canvas.paste(im, (x, y))
        draw.text((x, y + args.height + 2), lab[1], fill=(160, 160, 160), font=font)
        x += im.width + gap

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    if out.suffix.lower() != ".png":
        out = out.with_suffix(".png")
    canvas.save(out)
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
