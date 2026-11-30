#!/usr/bin/env python3
"""跨 session DTI (FA/MD/AD/RD) 论文图。"""
from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from dti_0200_common import (
    COLORS,
    METRIC_COLORS,
    METRIC_ORDER,
    ROI_ORDER,
    out_summary_dir,
    roi_label,
    ses_num,
)


def _font(size: int = 14):
    for name in ("arial.ttf", "DejaVuSans.ttf", r"C:\Windows\Fonts\arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def load_rows(path: Path) -> list[dict]:
    rows: list[dict] = []
    with path.open(encoding="utf-8") as f:
        for r in csv.DictReader(f):
            r["ses_num"] = ses_num(r["ses"])
            for k in ("nzmean", "nzmedian", "nzstd"):
                r[k] = float(r[k]) if r.get(k) not in ("", None) else float("nan")
            r["roi_id"] = int(r["roi_id"])
            rows.append(r)
    return [r for r in rows if r["roi_name"] in ROI_ORDER]


def plot_metric_panels(out_dir: Path, rows: list[dict], subj: str) -> None:
    ses_nums = sorted({r["ses_num"] for r in rows})
    n_met = len(METRIC_ORDER)
    w, h = 1200, 200 + n_met * 240
    margin_l, margin_r, margin_t, margin_b = 90, 40, 70, 55
    panel_h = (h - margin_t - margin_b) // n_met
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(14), _font(20)
    draw.text((margin_l, 18), f"{subj}  D99 interest  DTI (FA/MD/AD/RD)", fill=(0, 0, 0), font=font_t)

    for i, metric in enumerate(METRIC_ORDER):
        y0 = margin_t + i * panel_h
        y1 = y0 + panel_h - 24
        x0, x1 = margin_l, w - margin_r
        draw.rectangle([x0, y0, x1, y1], outline=(190, 190, 190))
        draw.text((x0 + 8, y0 + 4), metric, fill=METRIC_COLORS[metric], font=font)
        sub = [r for r in rows if r["metric"] == metric]
        ys = [r["nzmean"] for r in sub if np.isfinite(r["nzmean"])]
        if not ys:
            continue
        ymin, ymax = min(ys), max(ys)
        pad = (ymax - ymin) * 0.1 if ymax > ymin else abs(ymax) * 0.05 + 1e-6
        ymin, ymax = ymin - pad, ymax + pad

        def sx(sn: int) -> float:
            if len(ses_nums) == 1:
                return (x0 + x1) / 2
            return x0 + (sn - ses_nums[0]) / (ses_nums[-1] - ses_nums[0]) * (x1 - x0)

        def sy(v: float) -> float:
            return y1 - (v - ymin) / (ymax - ymin) * (y1 - y0)

        for g in range(5):
            draw.line([(x0, y0 + g * (y1 - y0) / 4), (x1, y0 + g * (y1 - y0) / 4)], fill=(240, 240, 240))
        for roi in ROI_ORDER:
            pts = sorted(
                [(r["ses_num"], r["nzmean"]) for r in sub if r["roi_name"] == roi and np.isfinite(r["nzmean"])],
                key=lambda t: t[0],
            )
            if not pts:
                continue
            xy = [(sx(sn), sy(v)) for sn, v in pts]
            if len(xy) >= 2:
                draw.line(xy, fill=COLORS[roi], width=3)
            for x, y in xy:
                draw.ellipse([x - 4, y - 4, x + 4, y + 4], fill=COLORS[roi])
        if i == n_met - 1:
            for sn in ses_nums:
                draw.text((sx(sn) - 16, y1 + 6), f"{sn:02d}", fill=(0, 0, 0), font=font)

    lx, ly = margin_l, h - 28
    for roi in ROI_ORDER:
        draw.rectangle([lx, ly, lx + 14, ly + 14], fill=COLORS[roi])
        draw.text((lx + 18, ly - 2), roi_label(roi), fill=(0, 0, 0), font=font)
        lx += 150
    p = out_dir / "fig_multises_dti_metric_trends.png"
    img.save(p)
    print(f"写图: {p}")


def plot_by_region(out_dir: Path, rows: list[dict], subj: str) -> None:
    ses_nums = sorted({r["ses_num"] for r in rows})
    w, h = 1200, 920
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(13), _font(18)
    draw.text((40, 12), f"{subj}  DTI by D99 ROI", fill=(0, 0, 0), font=font_t)
    panel_w, panel_h = (w - 80) // 2, (h - 80) // 2

    for idx, roi in enumerate(ROI_ORDER):
        col, row = idx % 2, idx // 2
        x0 = 50 + col * panel_w
        y0 = 50 + row * panel_h
        x1, y1 = x0 + panel_w - 40, y0 + panel_h - 50
        draw.rectangle([x0, y0, x1, y1], outline=(190, 190, 190))
        draw.text((x0 + 8, y0 + 4), roi_label(roi), fill=(0, 0, 0), font=font)
        sub = [r for r in rows if r["roi_name"] == roi]
        for metric in METRIC_ORDER:
            pts = sorted(
                [(r["ses_num"], r["nzmean"]) for r in sub if r["metric"] == metric and np.isfinite(r["nzmean"])],
                key=lambda t: t[0],
            )
            if not pts:
                continue
            vals = [v for _, v in pts]
            vmin, vmax = min(vals), max(vals)
            pad = (vmax - vmin) * 0.12 if vmax > vmin else abs(vmax) * 0.05 + 1e-9
            vmin, vmax = vmin - pad, vmax + pad

            def sx(sn: int) -> float:
                if len(ses_nums) == 1:
                    return (x0 + x1) / 2
                return x0 + (sn - ses_nums[0]) / (ses_nums[-1] - ses_nums[0]) * (x1 - x0)

            def sy(v: float) -> float:
                return y1 - (v - vmin) / (vmax - vmin) * (y1 - y0 - 24) - 12

            xy = [(sx(sn), sy(v)) for sn, v in pts]
            if len(xy) >= 2:
                draw.line(xy, fill=METRIC_COLORS[metric], width=3)
            for x, y in xy:
                draw.ellipse([x - 3, y - 3, x + 3, y + 3], fill=METRIC_COLORS[metric])
        if row == 1:
            for sn in ses_nums:
                xx = x0 + (sn - ses_nums[0]) / max(1, ses_nums[-1] - ses_nums[0]) * (x1 - x0)
                draw.text((xx - 8, y1 + 6), f"{sn:02d}", fill=(0, 0, 0), font=font)

    lx = 50
    for metric, color in METRIC_COLORS.items():
        draw.rectangle([lx, h - 28, lx + 14, h - 14], fill=color)
        draw.text((lx + 18, h - 30), metric, fill=(0, 0, 0), font=font)
        lx += 120
    p = out_dir / "fig_multises_dti_by_region.png"
    img.save(p)
    print(f"写图: {p}")


def plot_heatmap(out_dir: Path, rows: list[dict], subj: str) -> None:
    sessions = sorted({r["ses"] for r in rows}, key=ses_num)
    cell = 48
    margin_l, margin_t = 130, 80
    block_w = margin_l + len(ROI_ORDER) * cell + 30
    h = margin_t + len(sessions) * cell + 100
    w = block_w * len(METRIC_ORDER) + 30
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(11), _font(14)

    for mi, metric in enumerate(METRIC_ORDER):
        sub = [r for r in rows if r["metric"] == metric]
        vals = [r["nzmean"] for r in sub if np.isfinite(r["nzmean"])]
        if not vals:
            continue
        vmin, vmax = min(vals), max(vals)
        if vmax <= vmin:
            vmax = vmin + 1e-6
        ox = 15 + mi * block_w
        draw.text((ox + margin_l, 18), f"{subj}  {metric}", fill=(0, 0, 0), font=font_t)
        for j, roi in enumerate(ROI_ORDER):
            draw.text((ox + margin_l + j * cell + 6, margin_t - 20), roi_label(roi)[:6], fill=(0, 0, 0), font=font)
        for i, ses in enumerate(sessions):
            draw.text((ox + 8, margin_t + i * cell + 14), ses.replace("ses-", ""), fill=(0, 0, 0), font=font)
            for j, roi in enumerate(ROI_ORDER):
                hit = [r["nzmean"] for r in sub if r["ses"] == ses and r["roi_name"] == roi]
                v = hit[0] if hit and np.isfinite(hit[0]) else float("nan")
                if np.isfinite(v):
                    t = (v - vmin) / (vmax - vmin)
                    rgb = (int(255 * (1 - t)), int(255 * (1 - abs(t - 0.5) * 2)), int(255 * t))
                else:
                    rgb = (220, 220, 220)
                x0 = ox + margin_l + j * cell
                y0 = margin_t + i * cell
                draw.rectangle([x0, y0, x0 + cell - 2, y0 + cell - 2], fill=rgb, outline=(120, 120, 120))
    p = out_dir / "fig_multises_dti_heatmap.png"
    img.save(p)
    print(f"写图: {p}")


def plot_grouped_bars(out_dir: Path, rows: list[dict], subj: str) -> None:
    sessions = sorted({r["ses"] for r in rows}, key=ses_num)
    n_ses = len(sessions)
    roi_w = 260
    w = 60 + len(METRIC_ORDER) * (roi_w * len(ROI_ORDER) + 40)
    h = 440
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(11), _font(16)
    draw.text((40, 10), f"{subj}  DTI grouped bars", fill=(0, 0, 0), font=font_t)
    y0, y1 = 360, 55

    for mi, metric in enumerate(METRIC_ORDER):
        sub = [r for r in rows if r["metric"] == metric]
        vals = [r["nzmean"] for r in sub if np.isfinite(r["nzmean"])]
        if not vals:
            continue
        ymin, ymax = min(vals), max(vals)
        pad = (ymax - ymin) * 0.15 if ymax > ymin else abs(ymax) * 0.1 + 1e-6
        ymin, ymax = ymin - pad, ymax + pad
        block_x = 50 + mi * (len(ROI_ORDER) * roi_w + 50)
        draw.text((block_x + 20, 35), metric, fill=METRIC_COLORS[metric], font=font_t)
        bar_w = max(8, (roi_w - 20) // max(1, n_ses) - 2)

        def sy(v: float) -> float:
            return y1 + (y0 - y1) * (v - ymin) / (ymax - ymin)

        for ri, roi in enumerate(ROI_ORDER):
            rx = block_x + ri * roi_w
            draw.text((rx + roi_w // 2 - 20, y0 + 8), roi_label(roi), fill=(0, 0, 0), font=font)
            for si, ses in enumerate(sessions):
                hit = [r["nzmean"] for r in sub if r["ses"] == ses and r["roi_name"] == roi]
                if not hit or not np.isfinite(hit[0]):
                    continue
                v = float(hit[0])
                bx = rx + 10 + si * (bar_w + 2)
                by = sy(v)
                color = tuple(int(c * (0.65 + 0.35 * si / max(1, n_ses - 1))) for c in COLORS[roi])
                draw.rectangle([bx, min(by, y0), bx + bar_w, max(by, y0)], fill=color, outline=(80, 80, 80))
    p = out_dir / "fig_multises_dti_grouped_bars.png"
    img.save(p)
    print(f"写图: {p}")


def plot_delta_bars(out_dir: Path, delta_csv: Path, subj: str) -> None:
    if not delta_csv.is_file():
        return
    data: dict[str, dict[str, dict[str, float]]] = {m: {} for m in METRIC_ORDER}
    with delta_csv.open(encoding="utf-8") as f:
        for r in csv.DictReader(f):
            m, roi, ses = r["metric"], r["roi_name"], r["ses"]
            if roi in ROI_ORDER and m in METRIC_ORDER:
                data[m].setdefault(roi, {})[ses] = float(r["delta"])

    sessions = sorted({s for m in data for roi in data[m] for s in data[m][roi]}, key=ses_num)
    n_met = len(METRIC_ORDER)
    w, h = 1100, 200 + n_met * 220
    margin_l, margin_t = 80, 60
    panel_h = (h - margin_t - 40) // n_met
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(12), _font(17)
    draw.text((margin_l, 12), f"{subj}  DTI Δ vs ses-01", fill=(0, 0, 0), font=font_t)

    for mi, metric in enumerate(METRIC_ORDER):
        y0 = margin_t + mi * panel_h
        y1 = y0 + panel_h - 40
        x0, x1 = margin_l, w - 40
        draw.rectangle([x0, y0, x1, y1], outline=(200, 200, 200))
        draw.text((x0 + 6, y0 + 4), metric, fill=METRIC_COLORS[metric], font=font)
        all_d = [v for roi in data[metric] for v in data[metric][roi].values()]
        if not all_d:
            continue
        lim = max(abs(min(all_d)), abs(max(all_d))) * 1.15 + 1e-9
        mid_y = (y0 + y1) / 2
        draw.line([(x0, mid_y), (x1, mid_y)], fill=(100, 100, 100))
        group_w = (x1 - x0) / len(ROI_ORDER)
        bar_w = group_w / (len(sessions) + 1)
        for ri, roi in enumerate(ROI_ORDER):
            gx = x0 + ri * group_w + group_w * 0.1
            draw.text((gx, y1 + 4), roi_label(roi), fill=(0, 0, 0), font=font)
            for si, ses in enumerate(sessions):
                d = data[metric].get(roi, {}).get(ses)
                if d is None:
                    continue
                bx = gx + si * bar_w
                by = mid_y - d / lim * (y1 - y0) * 0.42
                color = (200, 60, 60) if d < 0 else (60, 140, 60)
                draw.rectangle([bx, min(by, mid_y), bx + bar_w * 0.8, max(by, mid_y)], fill=color)
    p = out_dir / "fig_multises_dti_delta_vs_ses01.png"
    img.save(p)
    print(f"写图: {p}")


def plot_session_corr(out_dir: Path, rows: list[dict], subj: str) -> None:
    sessions = sorted({r["ses"] for r in rows}, key=ses_num)
    if len(sessions) < 3:
        return
    cell = 42
    margin = 68
    block_w = margin + len(sessions) * cell + 30
    h = margin + len(sessions) * cell + 80
    w = block_w * len(METRIC_ORDER) + 30
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(10), _font(14)

    for mi, metric in enumerate(METRIC_ORDER):
        sub = [r for r in rows if r["metric"] == metric]
        n = len(sessions)
        mat = np.full((n, n), np.nan)
        for i, s1 in enumerate(sessions):
            v1 = [r["nzmean"] for r in sub if r["ses"] == s1 and np.isfinite(r["nzmean"])]
            for j, s2 in enumerate(sessions):
                v2 = [r["nzmean"] for r in sub if r["ses"] == s2 and np.isfinite(r["nzmean"])]
                if len(v1) >= 3 and len(v1) == len(v2):
                    mat[i, j] = float(np.corrcoef(v1, v2)[0, 1])
        ox = 15 + mi * block_w
        draw.text((ox + margin, 14), f"{subj}  {metric}", fill=(0, 0, 0), font=font_t)
        for i in range(n):
            draw.text((ox + 6, margin + i * cell + 12), sessions[i].replace("ses-", ""), fill=(0, 0, 0), font=font)
            for j in range(n):
                v = mat[i, j]
                rgb = (220, 220, 220) if not np.isfinite(v) else (
                    int(255 * (1 - (v + 1) / 2)), int(180 * (1 - abs(v))), int(255 * (v + 1) / 2)
                )
                x0 = ox + margin + j * cell
                y0 = margin + i * cell
                draw.rectangle([x0, y0, x0 + cell - 2, y0 + cell - 2], fill=rgb, outline=(100, 100, 100))
                if np.isfinite(v):
                    draw.text((x0 + 6, y0 + 12), f"{v:.2f}", fill=(0, 0, 0), font=font)
    p = out_dir / "fig_multises_dti_session_correlation.png"
    img.save(p)
    print(f"写图: {p}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--subj", required=True)
    ap.add_argument("--out-host", required=True)
    args = ap.parse_args()

    summary = out_summary_dir(Path(args.out_host) / args.subj)
    plot_dir = summary / "plots"
    plot_dir.mkdir(parents=True, exist_ok=True)
    csv_p = summary / "dti_d99_interest_long.csv"
    if not csv_p.is_file():
        raise SystemExit(f"缺少 {csv_p}")

    rows = load_rows(csv_p)
    plot_metric_panels(plot_dir, rows, args.subj)
    plot_by_region(plot_dir, rows, args.subj)
    plot_heatmap(plot_dir, rows, args.subj)
    plot_grouped_bars(plot_dir, rows, args.subj)
    plot_delta_bars(plot_dir, summary / "dti_d99_interest_delta_vs_ses01.csv", args.subj)
    plot_session_corr(plot_dir, rows, args.subj)
    print(f"输出: {plot_dir}")


if __name__ == "__main__":
    main()
