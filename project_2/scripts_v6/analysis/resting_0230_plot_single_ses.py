#!/usr/bin/env python3
"""单 session ReHo/fALFF 论文图：正交切片、ROI 柱图、全脑直方图。"""
from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import nibabel as nib
import numpy as np
from PIL import Image, ImageDraw, ImageFont

from resting_0200_common import (
    COLORS,
    METRIC_COLORS,
    METRIC_FILES,
    METRIC_ORDER,
    ROI_ORDER,
    load_brain_mask,
    out_summary_dir,
    roi_label,
    rsfc_ses_dir,
)


def _font(size: int = 14):
    for name in ("arial.ttf", "DejaVuSans.ttf", r"C:\Windows\Fonts\arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def normalize_slice(img2d: np.ndarray, mask2d: np.ndarray, pct: tuple[float, float] = (2, 98)) -> np.ndarray:
    m = mask2d & np.isfinite(img2d)
    if not np.any(m):
        return np.zeros_like(img2d, dtype=np.float32)
    lo, hi = np.percentile(img2d[m], pct)
    if hi <= lo:
        hi = lo + 1e-6
    out = np.clip((img2d - lo) / (hi - lo), 0, 1)
    out[~m] = 0
    return out.astype(np.float32)


def apply_cmap(norm: np.ndarray, cmap: str = "hot") -> np.ndarray:
    """RGB uint8."""
    if cmap == "hot":
        r = np.clip(norm * 3, 0, 1)
        g = np.clip(norm * 3 - 1, 0, 1)
        b = np.clip(norm * 3 - 2, 0, 1)
    else:
        r = norm
        g = 1 - norm
        b = 0.5 * np.ones_like(norm)
    rgb = np.stack([r, g, b], axis=-1)
    return (rgb * 255).astype(np.uint8)


def best_slice_index(vol: np.ndarray, mask: np.ndarray, axis: int) -> int:
    sums = []
    for i in range(vol.shape[axis]):
        sl = np.take(mask, i, axis=axis)
        sums.append(int(sl.sum()))
    return int(np.argmax(sums))


def render_ortho_montage(
    data: np.ndarray,
    mask: np.ndarray,
    title: str,
    cmap: str = "hot",
) -> Image.Image:
    ax_slices = []
    for axis in (2, 1, 0):  # axial, coronal, sagittal
        idx = best_slice_index(data, mask, axis)
        if axis == 2:
            sl_d = data[:, :, idx]
            sl_m = mask[:, :, idx]
        elif axis == 1:
            sl_d = data[:, idx, :]
            sl_m = mask[:, idx, :]
        else:
            sl_d = data[idx, :, :]
            sl_m = mask[idx, :, :]
        norm = normalize_slice(sl_d, sl_m)
        rgb = apply_cmap(norm, cmap)
        ax_slices.append(Image.fromarray(rgb).transpose(Image.ROTATE_90))

    tile_h = max(im.height for im in ax_slices)
    tile_w = max(im.width for im in ax_slices)
    tiles = []
    for im in ax_slices:
        canvas = Image.new("RGB", (tile_w, tile_h), (0, 0, 0))
        canvas.paste(im, ((tile_w - im.width) // 2, (tile_h - im.height) // 2))
        tiles.append(canvas)

    gap = 8
    w = tile_w * 3 + gap * 2
    h = tile_h + 36
    out = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(out)
    draw.text((8, 6), title, fill=(0, 0, 0), font=_font(16))
    labels = ["Axial", "Coronal", "Sagittal"]
    for i, (im, lab) in enumerate(zip(tiles, labels)):
        out.paste(im, (i * (tile_w + gap), 30))
        draw.text((i * (tile_w + gap) + 8, h - 18), lab, fill=(80, 80, 80), font=_font(11))
    return out


def plot_roi_bars(rows: list[dict], subj: str, ses: str) -> Image.Image:
    w, h = 900, 420
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(12)
    font_t = _font(17)
    draw.text((40, 12), f"{subj} {ses}  D99 interest ROI means", fill=(0, 0, 0), font=font_t)

    y0, y1 = 340, 60
    block_w = (w - 100) // len(METRIC_ORDER)
    for mi, metric in enumerate(METRIC_ORDER):
        sub = [r for r in rows if r["metric"] == metric]
        vals = [float(r["nzmean"]) for r in sub if np.isfinite(float(r["nzmean"]))]
        if not vals:
            continue
        vmin, vmax = min(vals), max(vals)
        pad = (vmax - vmin) * 0.2 if vmax > vmin else abs(vmax) * 0.1 + 1e-6
        vmin, vmax = vmin - pad, vmax + pad
        bx = 50 + mi * block_w
        draw.text((bx + block_w // 2 - 30, 38), metric, fill=METRIC_COLORS[metric], font=font)

        def sy(v: float) -> float:
            return y1 + (y0 - y1) * (v - vmin) / (vmax - vmin)

        bar_w = block_w // (len(ROI_ORDER) + 2)
        for ri, roi in enumerate(ROI_ORDER):
            hit = [r for r in sub if r["roi_name"] == roi]
            if not hit:
                continue
            v = float(hit[0]["nzmean"])
            x = bx + 20 + ri * bar_w
            y = sy(v)
            draw.rectangle([x, min(y, y0), x + bar_w - 6, max(y, y0)], fill=COLORS[roi], outline=(60, 60, 60))
            draw.text((x, y0 + 6), roi_label(roi)[:5], fill=(0, 0, 0), font=font)

    p_legend_y = h - 24
    lx = 50
    for roi in ROI_ORDER:
        draw.rectangle([lx, p_legend_y, lx + 12, p_legend_y + 12], fill=COLORS[roi])
        draw.text((lx + 16, p_legend_y - 2), roi_label(roi), fill=(0, 0, 0), font=font)
        lx += 110
    return img


def plot_histograms(data_maps: dict[str, np.ndarray], mask: np.ndarray, subj: str, ses: str) -> Image.Image:
    w, h = 1000, 340
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(11)
    font_t = _font(16)
    draw.text((30, 10), f"{subj} {ses}  whole-brain distribution (masked voxels)", fill=(0, 0, 0), font=font_t)

    panel_w = (w - 80) // len(METRIC_ORDER)
    for mi, metric in enumerate(METRIC_ORDER):
        if metric not in data_maps:
            continue
        vals = data_maps[metric][mask & np.isfinite(data_maps[metric])].ravel()
        if vals.size == 0:
            continue
        hist, edges = np.histogram(vals, bins=40)
        hist = hist.astype(float) / hist.max() if hist.max() > 0 else hist
        x0 = 40 + mi * panel_w
        y0, y1 = 300, 50
        draw.text((x0 + panel_w // 2 - 20, 30), metric, fill=METRIC_COLORS[metric], font=font)
        top, bottom = y1, y0
        draw.rectangle([x0, top, x0 + panel_w - 20, bottom], outline=(180, 180, 180))
        bw = (panel_w - 24) / len(hist)
        for i, hv in enumerate(hist):
            bx = x0 + 2 + i * bw
            bh = hv * (bottom - top)
            draw.rectangle([bx, bottom - bh, bx + bw - 1, bottom], fill=METRIC_COLORS[metric])
        draw.text((x0, bottom + 8), f"med={np.median(vals):.3g}", fill=(60, 60, 60), font=font)
    return img


def load_roi_rows(summary: Path, ses: str) -> list[dict]:
    p = summary / ses / "stats_d99_interest.csv"
    if not p.is_file():
        p = summary / "reho_falff_d99_interest_long.csv"
        rows = []
        with p.open(encoding="utf-8") as f:
            for r in csv.DictReader(f):
                if r["ses"] == ses and r["roi_name"] in ROI_ORDER:
                    rows.append(r)
        return rows
    with p.open(encoding="utf-8") as f:
        return [r for r in csv.DictReader(f) if r["roi_name"] in ROI_ORDER]


def process_session(root: Path, subj: str, ses: str, plot_dir: Path) -> None:
    rsfc = rsfc_ses_dir(root, ses)
    mask = np.asanyarray(nib.load(str(load_brain_mask(root, ses))).dataobj) > 0
    data_maps: dict[str, np.ndarray] = {}
    montages: list[Image.Image] = []

    for metric in METRIC_ORDER:
        p = rsfc / METRIC_FILES[metric]
        if not p.is_file():
            print(f"[跳过] {ses} 缺少 {p.name}")
            continue
        data = np.asanyarray(nib.load(str(p)).dataobj, dtype=np.float64)
        data_maps[metric] = data
        cmap = "hot" if metric == "ReHo" else "hot"
        montages.append(render_ortho_montage(data, mask, f"{subj} {ses}  {metric}", cmap=cmap))

    if not data_maps:
        print(f"[跳过] {ses} 无可用体素图")
        return

    ses_dir = plot_dir / ses
    ses_dir.mkdir(parents=True, exist_ok=True)

    # 三指标切片拼图
    if montages:
        gap = 10
        mw = max(m.width for m in montages)
        total_h = sum(m.height for m in montages) + gap * (len(montages) - 1)
        combo = Image.new("RGB", (mw, total_h), (255, 255, 255))
        y = 0
        for m in montages:
            combo.paste(m, (0, y))
            y += m.height + gap
        combo.save(ses_dir / "fig_single_ses_ortho_montage.png")
        print(f"写图: {ses_dir / 'fig_single_ses_ortho_montage.png'}")

    rows = load_roi_rows(out_summary_dir(root), ses)
    if rows:
        plot_roi_bars(rows, subj, ses).save(ses_dir / "fig_single_ses_roi_bars.png")
        print(f"写图: {ses_dir / 'fig_single_ses_roi_bars.png'}")

    plot_histograms(data_maps, mask, subj, ses).save(ses_dir / "fig_single_ses_histograms.png")
    print(f"写图: {ses_dir / 'fig_single_ses_histograms.png'}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--subj", required=True)
    ap.add_argument("--out-host", required=True)
    ap.add_argument("--sessions", nargs="+", required=True)
    args = ap.parse_args()

    root = Path(args.out_host) / args.subj
    plot_dir = out_summary_dir(root) / "plots"
    plot_dir.mkdir(parents=True, exist_ok=True)

    for ses in args.sessions:
        process_session(root, args.subj, ses, plot_dir)

    print(f"输出: {plot_dir}")


if __name__ == "__main__":
    main()
