#!/usr/bin/env python3
"""单 session DTI 论文图：FA/MD/AD/RD 正交切片 + ROI 柱图 + 直方图。"""
from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import nibabel as nib
import numpy as np
from PIL import Image, ImageDraw, ImageFont

from dti_0200_common import (
    COLORS,
    METRIC_COLORS,
    METRIC_FILES,
    METRIC_ORDER,
    ROI_ORDER,
    align_aw_dir,
    out_summary_dir,
    roi_label,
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


def apply_cmap(norm: np.ndarray, metric: str) -> np.ndarray:
    if metric == "FA":
        r, g, b = np.clip(norm * 2.5, 0, 1), np.clip(norm * 2.5 - 0.5, 0, 1), np.clip(norm * 2.5 - 1.5, 0, 1)
    else:
        r = norm
        g = 1 - norm * 0.5
        b = 1 - norm
    return (np.stack([r, g, b], axis=-1) * 255).astype(np.uint8)


def best_slice_index(vol: np.ndarray, mask: np.ndarray, axis: int) -> int:
    return int(np.argmax([int(np.take(mask, i, axis=axis).sum()) for i in range(vol.shape[axis])]))


def render_montage(data: np.ndarray, mask: np.ndarray, title: str, metric: str) -> Image.Image:
    tiles = []
    for axis in (2, 1, 0):
        idx = best_slice_index(data, mask, axis)
        if axis == 2:
            sl_d, sl_m = data[:, :, idx], mask[:, :, idx]
        elif axis == 1:
            sl_d, sl_m = data[:, idx, :], mask[:, idx, :]
        else:
            sl_d, sl_m = data[idx, :, :], mask[idx, :, :]
        rgb = apply_cmap(normalize_slice(sl_d, sl_m), metric)
        tiles.append(Image.fromarray(rgb).transpose(Image.ROTATE_90))

    tile_h = max(im.height for im in tiles)
    tile_w = max(im.width for im in tiles)
    canvases = []
    for im in tiles:
        c = Image.new("RGB", (tile_w, tile_h), (0, 0, 0))
        c.paste(im, ((tile_w - im.width) // 2, (tile_h - im.height) // 2))
        canvases.append(c)

    gap = 8
    w = tile_w * 3 + gap * 2
    h = tile_h + 36
    out = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(out)
    draw.text((8, 6), title, fill=METRIC_COLORS.get(metric, (0, 0, 0)), font=_font(16))
    for i, im in enumerate(canvases):
        out.paste(im, (i * (tile_w + gap), 30))
    return out


def plot_roi_bars(rows: list[dict], subj: str, ses: str) -> Image.Image:
    w, h = 1000, 460
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(12), _font(17)
    draw.text((40, 12), f"{subj} {ses}  D99 interest DTI means", fill=(0, 0, 0), font=font_t)
    y0, y1 = 380, 55
    block_w = (w - 80) // len(METRIC_ORDER)

    for mi, metric in enumerate(METRIC_ORDER):
        sub = [r for r in rows if r["metric"] == metric]
        vals = [float(r["nzmean"]) for r in sub if np.isfinite(float(r["nzmean"]))]
        if not vals:
            continue
        vmin, vmax = min(vals), max(vals)
        pad = (vmax - vmin) * 0.2 if vmax > vmin else abs(vmax) * 0.1 + 1e-6
        vmin, vmax = vmin - pad, vmax + pad
        bx = 50 + mi * block_w
        draw.text((bx + block_w // 2 - 16, 38), metric, fill=METRIC_COLORS[metric], font=font)

        def sy(v: float) -> float:
            return y1 + (y0 - y1) * (v - vmin) / (vmax - vmin)

        bar_w = block_w // (len(ROI_ORDER) + 2)
        for ri, roi in enumerate(ROI_ORDER):
            hit = [r for r in sub if r["roi_name"] == roi]
            if not hit:
                continue
            v = float(hit[0]["nzmean"])
            x = bx + 16 + ri * bar_w
            y = sy(v)
            draw.rectangle([x, min(y, y0), x + bar_w - 6, max(y, y0)], fill=COLORS[roi], outline=(60, 60, 60))
            draw.text((x, y0 + 6), roi_label(roi)[:5], fill=(0, 0, 0), font=font)
    return img


def plot_histograms(data_maps: dict[str, np.ndarray], mask: np.ndarray, subj: str, ses: str) -> Image.Image:
    w, h = 1100, 360
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(11), _font(16)
    draw.text((30, 10), f"{subj} {ses}  masked-voxel DTI distributions", fill=(0, 0, 0), font=font_t)
    panel_w = (w - 80) // len(METRIC_ORDER)
    top, bottom = 50, 300

    for mi, metric in enumerate(METRIC_ORDER):
        if metric not in data_maps:
            continue
        vals = data_maps[metric][mask & np.isfinite(data_maps[metric])].ravel()
        if vals.size == 0:
            continue
        hist, _ = np.histogram(vals, bins=40)
        hist = hist.astype(float) / hist.max() if hist.max() > 0 else hist
        x0 = 40 + mi * panel_w
        draw.text((x0 + panel_w // 2 - 12, 32), metric, fill=METRIC_COLORS[metric], font=font)
        draw.rectangle([x0, top, x0 + panel_w - 20, bottom], outline=(180, 180, 180))
        bw = (panel_w - 24) / len(hist)
        for i, hv in enumerate(hist):
            bx = x0 + 2 + i * bw
            bh = hv * (bottom - top)
            draw.rectangle([bx, bottom - bh, bx + bw - 1, bottom], fill=METRIC_COLORS[metric])
        draw.text((x0, bottom + 8), f"med={np.median(vals):.3g}", fill=(60, 60, 60), font=font)
    return img


def load_roi_rows(root: Path, ses: str) -> list[dict]:
    p2 = align_aw_dir(root, ses) / "stats_d99_interest_fa_md_ad_rd.csv"
    if p2.is_file():
        with p2.open(encoding="utf-8") as f:
            return [r for r in csv.DictReader(f) if r["roi_name"] in ROI_ORDER]
    return []


def process_session(root: Path, subj: str, ses: str, plot_dir: Path) -> None:
    qc = align_aw_dir(root, ses)
    mask_p = qc / "dwi_mask_in_nmt_bin.nii.gz"
    if not mask_p.is_file():
        print(f"[跳过] {ses} 无 mask")
        return
    mask = np.asanyarray(nib.load(str(mask_p)).dataobj) > 0
    data_maps: dict[str, np.ndarray] = {}
    montages: list[Image.Image] = []

    for metric in METRIC_ORDER:
        p = qc / METRIC_FILES[metric]
        if not p.is_file():
            print(f"[跳过] {ses} 缺 {p.name}")
            continue
        data = np.asanyarray(nib.load(str(p)).dataobj, dtype=np.float64)
        data_maps[metric] = data
        montages.append(render_montage(data, mask, f"{subj} {ses}  {metric}", metric))

    if not data_maps:
        return

    ses_dir = plot_dir / ses
    ses_dir.mkdir(parents=True, exist_ok=True)

    if montages:
        gap = 10
        mw = max(m.width for m in montages)
        total_h = sum(m.height for m in montages) + gap * (len(montages) - 1)
        combo = Image.new("RGB", (mw, total_h), (255, 255, 255))
        y = 0
        for m in montages:
            combo.paste(m, (0, y))
            y += m.height + gap
        combo.save(ses_dir / "fig_single_ses_dti_ortho_montage.png")
        print(f"写图: {ses_dir / 'fig_single_ses_dti_ortho_montage.png'}")

    rows = load_roi_rows(root, ses)
    if rows:
        plot_roi_bars(rows, subj, ses).save(ses_dir / "fig_single_ses_dti_roi_bars.png")
        print(f"写图: {ses_dir / 'fig_single_ses_dti_roi_bars.png'}")

    plot_histograms(data_maps, mask, subj, ses).save(ses_dir / "fig_single_ses_dti_histograms.png")
    print(f"写图: {ses_dir / 'fig_single_ses_dti_histograms.png'}")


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
