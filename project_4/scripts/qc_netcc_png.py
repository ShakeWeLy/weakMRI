#!/usr/bin/env python3
"""从 AFNI .netcc 提取 CC（皮尔逊相关）矩阵并画热图 PNG。"""
from __future__ import annotations

import argparse
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def _font(size: int = 14) -> ImageFont.ImageFont:
    for name in ("DejaVuSans.ttf", "arial.ttf", "Arial.ttf"):
        try:
            return ImageFont.truetype(name, size=size)
        except Exception:
            pass
    return ImageFont.load_default()


def read_netcc_cc(path: Path) -> np.ndarray:
    """解析 .netcc 中 # CC 块，返回 (N, N) float 矩阵。"""
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    n = None
    for ln in lines[:5]:
        if "Number of network ROIs" in ln:
            # "# 190  # Number of network ROIs"
            parts = ln.lstrip("#").strip().split()
            n = int(parts[0])
            break
    if n is None:
        raise SystemExit(f"无法解析 ROI 数: {path}")

    try:
        i_cc = next(i for i, ln in enumerate(lines) if ln.strip() == "# CC")
    except StopIteration as e:
        raise SystemExit(f"缺少 # CC 块: {path}") from e

    mat = []
    for ln in lines[i_cc + 1 : i_cc + 1 + n]:
        if ln.startswith("#"):
            break
        row = [float(x) for x in ln.split()]
        if len(row) != n:
            raise SystemExit(f"CC 行长度 {len(row)} != {n}: {path}")
        mat.append(row)
    if len(mat) != n:
        raise SystemExit(f"CC 行数 {len(mat)} != {n}: {path}")
    return np.asarray(mat, dtype=np.float64)


def heatmap(cc: np.ndarray, size: int, vmin: float, vmax: float) -> Image.Image:
    n = cc.shape[0]
    x = np.clip(cc, vmin, vmax)
    span = max(abs(vmin), abs(vmax), 1e-6)
    xn = x / span
    flat = xn.ravel()
    out = np.empty((flat.size, 3), dtype=np.uint8)
    pos = flat >= 0
    neg = ~pos
    out[pos, 0] = 255
    out[pos, 1] = (255 * (1 - flat[pos])).astype(np.uint8)
    out[pos, 2] = out[pos, 1]
    out[neg, 2] = 255
    out[neg, 0] = (255 * (1 + flat[neg])).astype(np.uint8)
    out[neg, 1] = out[neg, 0]
    rgb = out.reshape(n, n, 3)
    return Image.fromarray(rgb).resize((size, size), Image.NEAREST)


def main() -> None:
    ap = argparse.ArgumentParser(description="Plot Pearson CC from AFNI .netcc")
    ap.add_argument("--netcc", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--title", default="")
    ap.add_argument("--vmin", type=float, default=-0.8)
    ap.add_argument("--vmax", type=float, default=0.8)
    ap.add_argument("--size", type=int, default=480)
    args = ap.parse_args()

    path = Path(args.netcc)
    cc = read_netcc_cc(path)
    n = cc.shape[0]
    iu = np.triu_indices(n, k=1)
    off = cc[iu]
    heat = heatmap(cc, args.size, args.vmin, args.vmax)

    title = args.title or path.name
    title = f"{title}  {n}x{n}  mean|r|={np.mean(np.abs(off)):.3f}"
    pad, title_h = 16, 32
    canvas = Image.new("RGB", (args.size + pad * 2, args.size + title_h + pad * 2 + 20), (12, 12, 12))
    draw = ImageDraw.Draw(canvas)
    font = _font(14)
    draw.text((pad, 8), title, fill=(255, 255, 255), font=font)
    canvas.paste(heat, (pad, pad + title_h))
    draw.text(
        (pad, pad + title_h + args.size + 2),
        f"Pearson CC  clip=[{args.vmin},{args.vmax}]  RdBu_r",
        fill=(160, 160, 160),
        font=font,
    )
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out)
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
