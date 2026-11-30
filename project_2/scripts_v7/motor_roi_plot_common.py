"""motor_roi DTI / ReHo 共用绘图与组均值计算。"""
from __future__ import annotations

import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from d99_motor_roi_config import (
    PARTNER_GROUPS,
    REST_GROUP_TITLES,
    SHORT,
    group_roi_color,
)

GROUP_MEAN_COLORS: dict[str, tuple[int, int, int]] = {
    "motor": (31, 119, 180),
    "sensory": (214, 39, 40),
    "parietal": (255, 127, 14),
}


def _font(size: int = 12):
    for name in ("arial.ttf", r"C:\Windows\Fonts\arial.ttf", "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def ses_num(ses: str) -> int:
    return int(ses.replace("ses-", ""))


def nice_ticks(ymin: float, ymax: float, n: int = 5) -> list[float]:
    if ymin == ymax:
        return [ymin]
    span = ymax - ymin
    raw = span / max(1, n - 1)
    mag = 10 ** math.floor(math.log10(raw)) if raw > 0 else 1.0
    step = max(mag, math.ceil(raw / mag) * mag)
    start = math.floor(ymin / step) * step
    ticks: list[float] = []
    v = start
    while v <= ymax + step * 0.01:
        if v >= ymin - step * 0.01:
            ticks.append(v)
        v += step
    if len(ticks) < 2:
        ticks = [ymin, ymax]
    return ticks[:8]


def fmt_tick(v: float) -> str:
    if abs(v) >= 100:
        return f"{v:.0f}"
    if abs(v) >= 10:
        return f"{v:.1f}"
    if abs(v) >= 1:
        return f"{v:.2f}"
    return f"{v:.4f}"


def group_mean_points(
    rows: list[dict],
    rois: list[str],
    metric: str,
    sessions: list[str],
) -> list[tuple[int, float, int]]:
    """返回 [(ses_num, mean, n_rois), ...]。"""
    out: list[tuple[int, float, int]] = []
    for ses in sessions:
        sn = ses_num(ses)
        vals = [
            float(r["nzmean"])
            for r in rows
            if r["ses"] == ses and r["metric"] == metric and r["roi_name"] in rois and np.isfinite(r["nzmean"])
        ]
        if vals:
            out.append((sn, float(np.mean(vals)), len(vals)))
    return out


def save_metric_panels_multi_roi(
    out_path: Path,
    subj_name: str,
    group_name: str,
    rois: list[str],
    rows: list[dict],
    sessions: list[str],
    metrics: list[str],
    metric_colors: dict[str, tuple[int, int, int]] | None,
    modality_label: str,
    mask_note: str,
) -> None:
    """组内多 ROI 曲线（ReHo/DTI 合并图）。"""
    ses_nums = [ses_num(s) for s in sessions]
    title = REST_GROUP_TITLES.get(group_name, group_name)
    w, h = 980, 780
    margin_l, margin_r, margin_t, margin_b = 72, 24, 58, 52
    panel_h = (h - margin_t - margin_b) // len(metrics)
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(12)
    font_t = _font(15)
    font_s = _font(10)

    draw.text((margin_l, 10), f"{subj_name}  {title}  {modality_label}", fill=(0, 0, 0), font=font_t)
    draw.text((margin_l, 32), mask_note, fill=(100, 100, 100), font=font_s)

    for i, metric in enumerate(metrics):
        y0 = margin_t + i * panel_h
        y1 = y0 + panel_h - 26
        x0, x1 = margin_l, w - margin_r
        mcol = (metric_colors or {}).get(metric, (0, 0, 0))
        draw.rectangle([x0, y0, x1, y1], outline=(180, 180, 180))
        draw.text((x0 + 8, y0 + 4), metric, fill=mcol, font=font)

        panel_rows = [r for r in rows if r["metric"] == metric and r["roi_name"] in rois]
        ys = [float(r["nzmean"]) for r in panel_rows if np.isfinite(r["nzmean"])]
        if not ys:
            draw.text((x0 + 12, y0 + 24), "无数据", fill=(140, 140, 140), font=font)
            continue

        ymin, ymax = min(ys), max(ys)
        pad = (ymax - ymin) * 0.12 if ymax > ymin else abs(ymax) * 0.05 + 1e-6
        ymin, ymax = ymin - pad, ymax + pad
        yspan = ymax - ymin

        for tv in nice_ticks(ymin, ymax, 5):
            py = y1 - (tv - ymin) / yspan * (y1 - y0)
            draw.line([(x0, py), (x1, py)], fill=(235, 235, 235), width=1)
            draw.text((6, py - 7), fmt_tick(tv), fill=(70, 70, 70), font=font_s)

        def sx(sn: int) -> float:
            if len(ses_nums) == 1:
                return (x0 + x1) / 2
            return x0 + (sn - ses_nums[0]) / (ses_nums[-1] - ses_nums[0]) * (x1 - x0)

        def sy(v: float) -> float:
            return y1 - (v - ymin) / yspan * (y1 - y0)

        for roi in rois:
            pts = sorted(
                [
                    (r["ses_num"], float(r["nzmean"]))
                    for r in panel_rows
                    if r["roi_name"] == roi and np.isfinite(r["nzmean"])
                ],
                key=lambda t: t[0],
            )
            if not pts:
                continue
            color = group_roi_color(group_name, roi)
            xy = [(sx(sn), sy(v)) for sn, v in pts]
            if len(xy) >= 2:
                draw.line(xy, fill=color, width=2)
            for x, y in xy:
                draw.ellipse([x - 3, y - 3, x + 3, y + 3], fill=color, outline=(255, 255, 255))

        if i == len(metrics) - 1:
            for sn in ses_nums:
                draw.text((sx(sn) - 14, y1 + 4), f"s{sn:02d}", fill=(0, 0, 0), font=font_s)

    lx, ly = margin_l, h - 28
    for roi in rois:
        col = group_roi_color(group_name, roi)
        draw.line([(lx, ly + 7), (lx + 16, ly + 7)], fill=col, width=3)
        draw.text((lx + 20, ly - 1), SHORT.get(roi, roi), fill=col, font=font_s)
        lx += 78

    img.save(out_path)
    print(f"写图: {out_path}")


def save_metric_panels_group_mean(
    out_path: Path,
    subj_name: str,
    group_name: str,
    rois: list[str],
    rows: list[dict],
    sessions: list[str],
    metrics: list[str],
    metric_colors: dict[str, tuple[int, int, int]] | None,
    modality_label: str,
    mask_note: str,
) -> None:
    """组内 ROI 算术平均，每指标一条曲线。"""
    ses_nums = [ses_num(s) for s in sessions]
    title = REST_GROUP_TITLES.get(group_name, group_name)
    line_color = GROUP_MEAN_COLORS.get(group_name, (60, 60, 60))
    w, h = 980, 780
    margin_l, margin_r, margin_t, margin_b = 72, 24, 58, 52
    panel_h = (h - margin_t - margin_b) // len(metrics)
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(12)
    font_t = _font(15)
    font_s = _font(10)

    draw.text(
        (margin_l, 10),
        f"{subj_name}  {title}  group mean  {modality_label}",
        fill=(0, 0, 0),
        font=font_t,
    )
    draw.text(
        (margin_l, 32),
        f"{mask_note} | mean of {len(rois)} ROIs per session",
        fill=(100, 100, 100),
        font=font_s,
    )

    for i, metric in enumerate(metrics):
        y0 = margin_t + i * panel_h
        y1 = y0 + panel_h - 26
        x0, x1 = margin_l, w - margin_r
        mcol = (metric_colors or {}).get(metric, (0, 0, 0))
        draw.rectangle([x0, y0, x1, y1], outline=(180, 180, 180))
        draw.text((x0 + 8, y0 + 4), metric, fill=mcol, font=font)

        pts = group_mean_points(rows, rois, metric, sessions)
        if not pts:
            draw.text((x0 + 12, y0 + 24), "无数据", fill=(140, 140, 140), font=font)
            continue

        ys = [v for _, v, _ in pts]
        ymin, ymax = min(ys), max(ys)
        pad = (ymax - ymin) * 0.12 if ymax > ymin else abs(ymax) * 0.05 + 1e-6
        ymin, ymax = ymin - pad, ymax + pad
        yspan = ymax - ymin

        for tv in nice_ticks(ymin, ymax, 5):
            py = y1 - (tv - ymin) / yspan * (y1 - y0)
            draw.line([(x0, py), (x1, py)], fill=(235, 235, 235), width=1)
            draw.text((6, py - 7), fmt_tick(tv), fill=(70, 70, 70), font=font_s)

        def sx(sn: int) -> float:
            if len(ses_nums) == 1:
                return (x0 + x1) / 2
            return x0 + (sn - ses_nums[0]) / (ses_nums[-1] - ses_nums[0]) * (x1 - x0)

        def sy(v: float) -> float:
            return y1 - (v - ymin) / yspan * (y1 - y0)

        xy = [(sx(sn), sy(v)) for sn, v, _ in pts]
        if len(xy) >= 2:
            draw.line(xy, fill=line_color, width=3)
        for x, y in xy:
            draw.ellipse([x - 4, y - 4, x + 4, y + 4], fill=line_color, outline=(255, 255, 255))

        if i == len(metrics) - 1:
            for sn in ses_nums:
                draw.text((sx(sn) - 14, y1 + 4), f"s{sn:02d}", fill=(0, 0, 0), font=font_s)

    lx, ly = margin_l, h - 28
    draw.line([(lx, ly + 7), (lx + 16, ly + 7)], fill=line_color, width=3)
    draw.text((lx + 20, ly - 1), f"{title} mean (n={len(rois)})", fill=line_color, font=font_s)

    img.save(out_path)
    print(f"写图: {out_path}")


def plot_partner_group_figures(
    fig_dir: Path,
    subj_name: str,
    rows: list[dict],
    sessions: list[str],
    metrics: list[str],
    metric_colors: dict[str, tuple[int, int, int]] | None,
    modality_label: str,
    mask_note: str,
    *,
    multi_suffix: str = "_group",
    mean_suffix: str = "_group_mean",
    multi_only: bool = False,
    mean_only: bool = False,
) -> None:
    fig_dir.mkdir(parents=True, exist_ok=True)
    for gname, rois in PARTNER_GROUPS:
        if not mean_only:
            save_metric_panels_multi_roi(
                fig_dir / f"{gname}{multi_suffix}.png",
                subj_name,
                gname,
                rois,
                rows,
                sessions,
                metrics,
                metric_colors,
                modality_label,
                mask_note,
            )
        if not multi_only:
            save_metric_panels_group_mean(
                fig_dir / f"{gname}{mean_suffix}.png",
                subj_name,
                gname,
                rois,
                rows,
                sessions,
                metrics,
                metric_colors,
                modality_label,
                mask_note,
            )
