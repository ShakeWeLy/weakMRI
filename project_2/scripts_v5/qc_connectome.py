#!/usr/bin/env python3
"""V5 connectome QC：连接矩阵热图 + 节点叠在 FA 上。"""

import argparse
from pathlib import Path

import nibabel as nib
import numpy as np
from PIL import Image, ImageDraw, ImageFont


def _try_font(size: int = 16) -> ImageFont.ImageFont:
    for name in ["arial.ttf", "Arial.ttf", "DejaVuSans.ttf"]:
        try:
            return ImageFont.truetype(name, size=size)
        except Exception:
            pass
    return ImageFont.load_default()


def _robust_range(x: np.ndarray, p_low: float = 1.0, p_high: float = 99.0) -> tuple[float, float]:
    x = x[np.isfinite(x)]
    if x.size == 0:
        return 0.0, 1.0
    lo, hi = np.percentile(x, [p_low, p_high])
    if not np.isfinite(lo) or not np.isfinite(hi) or lo == hi:
        return float(np.nanmin(x)), float(np.nanmax(x))
    return float(lo), float(hi)


def _to_u8(img2d: np.ndarray, vmin: float, vmax: float) -> np.ndarray:
    x = img2d.astype(np.float32, copy=False)
    if not np.isfinite(vmin) or not np.isfinite(vmax) or vmin == vmax:
        return np.zeros_like(x, dtype=np.uint8)
    x = (x - vmin) / (vmax - vmin)
    x = np.clip(x, 0.0, 1.0)
    return (x * 255.0 + 0.5).astype(np.uint8)


def _heatmap(matrix: np.ndarray, size: int = 480) -> Image.Image:
    m = matrix.astype(np.float64)
    vis = np.log1p(m)
    vmin, vmax = _robust_range(vis[vis > 0]) if np.any(vis > 0) else (0.0, 1.0)
    u8 = _to_u8(vis, vmin, vmax)
    r = np.clip(2.0 * u8.astype(np.float32) - 255.0, 0, 255).astype(np.uint8)
    g = u8
    b = np.clip(255.0 - 2.0 * np.abs(u8.astype(np.float32) - 128.0), 0, 255).astype(np.uint8)
    rgb = np.stack([r, g, b], axis=-1)
    im = Image.fromarray(rgb, mode="RGB")
    return im.resize((size, size), resample=Image.NEAREST)


def _nodes_on_fa(fa: np.ndarray, nodes: np.ndarray, z: int) -> Image.Image:
    fa_sl = np.rot90(fa[:, :, z])
    nd_sl = np.rot90(nodes[:, :, z])
    vmin, vmax = _robust_range(fa)
    base = _to_u8(fa_sl, vmin, vmax)
    rgb = np.stack([base, base, base], axis=-1)

    mask = nd_sl > 0
    if np.any(mask):
        hue = (nd_sl.astype(np.float32) % 20) / 20.0
        overlay = np.zeros_like(rgb)
        overlay[..., 0] = (55 + 200 * hue).astype(np.uint8)
        overlay[..., 1] = (80 + 140 * (1.0 - hue)).astype(np.uint8)
        overlay[..., 2] = (200 - 120 * hue).astype(np.uint8)
        alpha = 0.55
        rgb = rgb.astype(np.float32)
        rgb[mask] = (1 - alpha) * rgb[mask] + alpha * overlay[mask].astype(np.float32)
        rgb = np.clip(rgb, 0, 255).astype(np.uint8)

    return Image.fromarray(rgb, mode="RGB")


def main() -> None:
    ap = argparse.ArgumentParser(description="V5 connectome QC")
    ap.add_argument("--connectome", required=True)
    ap.add_argument("--nodes", required=True)
    ap.add_argument("--fa", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--labels", default=None)
    ap.add_argument("--title", default="V5 connectome")
    args = ap.parse_args()

    conn = np.loadtxt(args.connectome, delimiter=",")
    if conn.ndim != 2 or conn.shape[0] != conn.shape[1]:
        raise SystemExit(f"连接矩阵应为方阵: {conn.shape}")

    fa = np.asanyarray(nib.load(args.fa).dataobj).astype(np.float32)
    nodes = np.asanyarray(nib.load(args.nodes).dataobj)
    if fa.ndim != 3 or nodes.ndim != 3:
        raise SystemExit("FA / nodes 均需为 3D")
    if fa.shape != nodes.shape:
        raise SystemExit(f"形状不一致: FA {fa.shape} vs nodes {nodes.shape}")

    z = fa.shape[2] // 2
    heat = _heatmap(conn, size=480)
    overlay = _nodes_on_fa(fa, nodes, z)
    target_h = 480
    ow, oh = overlay.size
    overlay = overlay.resize((int(ow * target_h / oh), target_h), resample=Image.BILINEAR)

    n = conn.shape[0]
    iu = np.triu_indices(n, k=1)
    edges = conn[iu]
    pos = edges[edges > 0]
    density = float(pos.size / edges.size) if edges.size else 0.0
    title = f"{args.title}  {n}x{n}  density={density:.3f}  max={edges.max():.0f}"

    pad = 20
    title_h = 36
    gap = 24
    total_w = heat.size[0] + overlay.size[0] + pad * 3 + gap
    total_h = target_h + title_h + pad * 2 + 28
    canvas = Image.new("RGB", (total_w, total_h), (12, 12, 12))
    draw = ImageDraw.Draw(canvas)
    font = _try_font(16)
    draw.text((pad, 10), title, fill=(255, 255, 255), font=font)

    y = pad + title_h
    canvas.paste(heat, (pad, y))
    draw.text((pad, y + heat.size[1] + 4), "Connectivity matrix (log1p)", fill=(180, 180, 180), font=font)
    x2 = pad + heat.size[0] + gap
    canvas.paste(overlay, (x2, y))
    draw.text((x2, y + overlay.size[1] + 4), "Nodes on FA (axial mid)", fill=(180, 180, 180), font=font)

    if args.labels and Path(args.labels).exists():
        draw.text(
            (pad, total_h - 22),
            f"labels: {Path(args.labels).name}",
            fill=(140, 140, 140),
            font=font,
        )

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out)


if __name__ == "__main__":
    main()
