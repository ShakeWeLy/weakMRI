#!/usr/bin/env python3
"""汇总各 session 的 CHARM L0 NMT ROI CSV，画 FA/MD/RD 随时间折线（stdlib + PIL）。"""
from __future__ import annotations

import argparse
import csv
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont


ROI_ORDER = ["Frontal", "Parietal", "Temporal", "Occipital"]
METRIC_ORDER = ["FA", "MD", "RD"]
COLORS = {
    "Frontal": (31, 119, 180),
    "Parietal": (255, 127, 14),
    "Temporal": (44, 160, 44),
    "Occipital": (214, 39, 40),
}


def load_rows(root: Path, sessions: list[str]) -> tuple[list[dict], list[str]]:
    rows: list[dict] = []
    missing: list[str] = []
    for ses in sessions:
        csv_path = root / ses / "dwi" / "align_aw" / "stats_charm_l0_nmt.csv"
        if not csv_path.is_file():
            missing.append(ses)
            continue
        with csv_path.open(newline="", encoding="utf-8") as f:
            for r in csv.DictReader(f):
                r["nzmean"] = float(r["nzmean"])
                r["nzvoxels"] = int(float(r["nzvoxels"]))
                r["ses_num"] = int(r["ses"].replace("ses-", ""))
                rows.append(r)
    return rows, missing


def write_tables(out_dir: Path, rows: list[dict]) -> None:
    long_csv = out_dir / "charm_l0_fa_md_rd_long.csv"
    fields = ["subj", "ses", "ses_num", "metric", "roi_id", "roi_name", "nzmean", "nzvoxels"]
    with long_csv.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
        w.writeheader()
        for r in sorted(rows, key=lambda x: (x["metric"], x["roi_name"], x["ses_num"])):
            w.writerow(r)
    print(f"写表: {long_csv}")

    sessions = sorted({r["ses"] for r in rows}, key=lambda s: int(s.replace("ses-", "")))
    for metric in METRIC_ORDER:
        wide_path = out_dir / f"charm_l0_{metric.lower()}_wide.csv"
        with wide_path.open("w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow(["ses", *ROI_ORDER])
            for ses in sessions:
                vals = []
                for roi in ROI_ORDER:
                    hit = [
                        r["nzmean"]
                        for r in rows
                        if r["ses"] == ses and r["metric"] == metric and r["roi_name"] == roi
                    ]
                    vals.append(f"{hit[0]:.6g}" if hit else "")
                w.writerow([ses, *vals])
        print(f"写表: {wide_path}")


def _font(size: int = 14):
    for name in ("arial.ttf", "DejaVuSans.ttf", "C:/Windows/Fonts/arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def plot_metric_panels(out_dir: Path, rows: list[dict], subj: str) -> None:
    ses_nums = sorted({r["ses_num"] for r in rows})
    w, h = 1100, 1000
    margin_l, margin_r, margin_t, margin_b = 80, 40, 60, 50
    panel_h = (h - margin_t - margin_b) // 3
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(14)
    font_t = _font(18)

    draw.text((margin_l, 16), f"{subj}  CHARM L0 (NMT)  DTI trends", fill=(0, 0, 0), font=font_t)

    for i, metric in enumerate(METRIC_ORDER):
        y0 = margin_t + i * panel_h
        y1 = y0 + panel_h - 30
        x0, x1 = margin_l, w - margin_r
        draw.rectangle([x0, y0, x1, y1], outline=(180, 180, 180))
        draw.text((x0 + 8, y0 + 4), metric, fill=(0, 0, 0), font=font)

        sub = [r for r in rows if r["metric"] == metric]
        ys = [r["nzmean"] for r in sub]
        ymin, ymax = min(ys), max(ys)
        pad = (ymax - ymin) * 0.08 if ymax > ymin else (abs(ymax) * 0.05 + 1e-6)
        ymin, ymax = ymin - pad, ymax + pad

        def sx(sn: int) -> float:
            if len(ses_nums) == 1:
                return (x0 + x1) / 2
            return x0 + (sn - ses_nums[0]) / (ses_nums[-1] - ses_nums[0]) * (x1 - x0)

        def sy(v: float) -> float:
            return y1 - (v - ymin) / (ymax - ymin) * (y1 - y0)

        # grid
        for g in range(5):
            yy = y0 + g * (y1 - y0) / 4
            draw.line([(x0, yy), (x1, yy)], fill=(235, 235, 235))

        for roi in ROI_ORDER:
            pts = sorted(
                [(r["ses_num"], r["nzmean"]) for r in sub if r["roi_name"] == roi],
                key=lambda t: t[0],
            )
            if len(pts) < 1:
                continue
            xy = [(sx(sn), sy(v)) for sn, v in pts]
            if len(xy) >= 2:
                draw.line(xy, fill=COLORS[roi], width=3)
            for x, y in xy:
                draw.ellipse([x - 4, y - 4, x + 4, y + 4], fill=COLORS[roi])

        draw.text((8, (y0 + y1) / 2), f"{ymin:.3g}", fill=(80, 80, 80), font=font)
        draw.text((8, y0 + 20), f"{ymax:.3g}", fill=(80, 80, 80), font=font)

        if i == 2:
            for sn in ses_nums:
                draw.text((sx(sn) - 18, y1 + 8), f"ses-{sn:02d}", fill=(0, 0, 0), font=font)

    # legend
    lx = margin_l
    ly = h - 28
    for roi in ROI_ORDER:
        draw.rectangle([lx, ly, lx + 14, ly + 14], fill=COLORS[roi])
        draw.text((lx + 18, ly - 2), roi, fill=(0, 0, 0), font=font)
        lx += 140

    png = out_dir / "charm_l0_fa_md_rd_trend.png"
    img.save(png)
    print(f"写图: {png}")


def plot_by_region(out_dir: Path, rows: list[dict], subj: str) -> None:
    ses_nums = sorted({r["ses_num"] for r in rows})
    w, h = 1200, 900
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(13)
    font_t = _font(18)
    draw.text((40, 14), f"{subj}  CHARM L0 by region", fill=(0, 0, 0), font=font_t)

    panel_w, panel_h = (w - 80) // 2, (h - 80) // 2
    metric_colors = {"FA": (31, 119, 180), "MD": (148, 103, 189), "RD": (140, 86, 75)}

    for idx, roi in enumerate(ROI_ORDER):
        col, row = idx % 2, idx // 2
        x0 = 50 + col * panel_w
        y0 = 50 + row * panel_h
        x1, y1 = x0 + panel_w - 40, y0 + panel_h - 50
        draw.rectangle([x0, y0, x1, y1], outline=(180, 180, 180))
        draw.text((x0 + 8, y0 + 4), roi, fill=(0, 0, 0), font=font)

        sub = [r for r in rows if r["roi_name"] == roi]
        # normalize each metric to 0-1 within panel for overlay readability
        for metric in METRIC_ORDER:
            pts = sorted(
                [(r["ses_num"], r["nzmean"]) for r in sub if r["metric"] == metric],
                key=lambda t: t[0],
            )
            if not pts:
                continue
            vals = [v for _, v in pts]
            vmin, vmax = min(vals), max(vals)
            pad = (vmax - vmin) * 0.1 if vmax > vmin else abs(vmax) * 0.05 + 1e-9
            vmin, vmax = vmin - pad, vmax + pad

            def sx(sn: int) -> float:
                if len(ses_nums) == 1:
                    return (x0 + x1) / 2
                return x0 + (sn - ses_nums[0]) / (ses_nums[-1] - ses_nums[0]) * (x1 - x0)

            def sy(v: float) -> float:
                return y1 - (v - vmin) / (vmax - vmin) * (y1 - y0 - 24) - 12

            xy = [(sx(sn), sy(v)) for sn, v in pts]
            if len(xy) >= 2:
                draw.line(xy, fill=metric_colors[metric], width=3)
            for x, y in xy:
                draw.ellipse([x - 3, y - 3, x + 3, y + 3], fill=metric_colors[metric])

        if row == 1:
            for sn in ses_nums:
                xx = x0 + (sn - ses_nums[0]) / max(1, ses_nums[-1] - ses_nums[0]) * (x1 - x0)
                draw.text((xx - 10, y1 + 6), f"{sn:02d}", fill=(0, 0, 0), font=font)

    lx = 50
    for metric, color in metric_colors.items():
        draw.rectangle([lx, h - 28, lx + 14, h - 14], fill=color)
        draw.text((lx + 18, h - 30), f"{metric} (panel-scaled)", fill=(0, 0, 0), font=font)
        lx += 220

    png = out_dir / "charm_l0_by_region_trend.png"
    img.save(png)
    print(f"写图: {png}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--subj", required=True)
    ap.add_argument("--out-host", required=True)
    ap.add_argument("--sessions", nargs="+", required=True)
    args = ap.parse_args()

    root = Path(args.out_host) / args.subj
    out_dir = root / "dti_charm_trend"
    out_dir.mkdir(parents=True, exist_ok=True)

    rows, missing = load_rows(root, args.sessions)
    if not rows:
        raise SystemExit(f"没有可用的 stats_charm_l0_nmt.csv；缺失: {missing}")
    if missing:
        print(f"警告: 缺少 CSV 的 session: {', '.join(missing)}")

    write_tables(out_dir, rows)
    plot_metric_panels(out_dir, rows, args.subj)
    plot_by_region(out_dir, rows, args.subj)


if __name__ == "__main__":
    main()
