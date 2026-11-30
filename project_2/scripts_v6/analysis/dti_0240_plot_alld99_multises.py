#!/usr/bin/env python3
"""全 D99 分区 DTI 论文图：热图、Top-N 变异区折线、delta 热图。

默认过滤：各 ROI 在 ≥1 个 session 中 nzvoxels≥min_voxels 且各 session 均有有限均值。
"""
from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from dti_0200_common import D99_ROIS, METRIC_COLORS, METRIC_ORDER, out_summary_dir, ses_num


def _font(size: int = 12):
    for name in ("arial.ttf", "DejaVuSans.ttf", r"C:\Windows\Fonts\arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def load_all_rows(path: Path) -> list[dict]:
    rows: list[dict] = []
    with path.open(encoding="utf-8") as f:
        for r in csv.DictReader(f):
            r["ses_num"] = ses_num(r["ses"])
            r["roi_id"] = int(r["roi_id"])
            for k in ("nzmean", "nzmedian", "nzstd", "nzvoxels"):
                r[k] = float(r[k]) if r.get(k) not in ("", None) else float("nan")
            rows.append(r)
    return rows


def filter_rois(
    rows: list[dict],
    sessions: list[str],
    min_voxels: int,
    require_all_sessions: bool,
) -> list[tuple[int, str]]:
    """返回 [(roi_id, roi_name), ...] 按 roi_id 排序。"""
    by_roi: dict[int, str] = {}
    for r in rows:
        by_roi[r["roi_id"]] = r["roi_name"]

    kept: list[tuple[int, str]] = []
    for rid in sorted(by_roi):
        sub = [r for r in rows if r["roi_id"] == rid]
        if not sub:
            continue
        max_nv = max(r["nzvoxels"] for r in sub)
        if max_nv < min_voxels:
            continue
        if require_all_sessions:
            ok = all(
                any(
                    r["ses"] == ses and np.isfinite(r["nzmean"]) and r["nzvoxels"] >= min_voxels
                    for r in sub
                )
                for ses in sessions
            )
            if not ok:
                continue
        kept.append((rid, by_roi[rid]))
    return kept


def value_matrix(
    rows: list[dict],
    metric: str,
    sessions: list[str],
    rois: list[tuple[int, str]],
) -> np.ndarray:
    mat = np.full((len(rois), len(sessions)), np.nan)
    for i, (rid, _) in enumerate(rois):
        for j, ses in enumerate(sessions):
            hit = [r for r in rows if r["roi_id"] == rid and r["ses"] == ses and r["metric"] == metric]
            if hit and np.isfinite(hit[0]["nzmean"]):
                mat[i, j] = hit[0]["nzmean"]
    return mat


def roi_variance(rows: list[dict], metric: str, rois: list[tuple[int, str]], sessions: list[str]) -> list[tuple[float, int, str]]:
    out: list[tuple[float, int, str]] = []
    for rid, rname in rois:
        vals = []
        for ses in sessions:
            hit = [r for r in rows if r["roi_id"] == rid and r["ses"] == ses and r["metric"] == metric]
            if hit and np.isfinite(hit[0]["nzmean"]):
                vals.append(hit[0]["nzmean"])
        if len(vals) >= 2:
            out.append((float(np.nanstd(vals)), rid, rname))
    out.sort(reverse=True)
    return out


def plot_full_heatmap(
    out_path: Path,
    mat: np.ndarray,
    rois: list[tuple[int, str]],
    sessions: list[str],
    title: str,
    highlight_ids: set[int],
) -> None:
    n_r, n_c = mat.shape
    cell_h, cell_w = 6, 44
    margin_l, margin_t = 120, 50
    w = margin_l + n_c * cell_w + 40
    h = margin_t + n_r * cell_h + 30
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(9), _font(14)
    draw.text((margin_l, 12), title, fill=(0, 0, 0), font=font_t)

    vmin, vmax = np.nanmin(mat), np.nanmax(mat)
    if not np.isfinite(vmin) or vmax <= vmin:
        vmin, vmax = 0.0, 1.0

    for j, ses in enumerate(sessions):
        draw.text((margin_l + j * cell_w + 4, margin_t - 18), ses.replace("ses-", ""), fill=(0, 0, 0), font=font)

    for i, (rid, rname) in enumerate(rois):
        y0 = margin_t + i * cell_h
        label = f"{rid}:{rname[:14]}"
        color_lbl = (180, 40, 40) if rid in highlight_ids else (0, 0, 0)
        draw.text((4, y0), label, fill=color_lbl, font=font)
        for j in range(n_c):
            v = mat[i, j]
            x0 = margin_l + j * cell_w
            if not np.isfinite(v):
                rgb = (230, 230, 230)
            else:
                t = (v - vmin) / (vmax - vmin)
                rgb = (int(255 * (1 - t)), int(200 * (1 - abs(t - 0.5) * 2)), int(255 * t))
            draw.rectangle([x0, y0, x0 + cell_w - 2, y0 + cell_h - 1], fill=rgb, outline=(160, 160, 160))

    img.save(out_path)
    print(f"写图: {out_path}")


def plot_topvar_lines(
    out_path: Path,
    rows: list[dict],
    metric: str,
    sessions: list[str],
    top_rois: list[tuple[float, int, str]],
    subj: str,
    top_n: int,
) -> None:
    ses_nums = [ses_num(s) for s in sessions]
    w, h = 1100, 700
    margin_l, margin_r, margin_t, margin_b = 80, 30, 60, 50
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(11), _font(16)
    draw.text((margin_l, 16), f"{subj}  {metric}  Top-{top_n} variable D99 ROIs", fill=(0, 0, 0), font=font_t)

    x0, x1 = margin_l, w - margin_r
    y0, y1 = h - margin_b, margin_t + 30
    sub = [r for r in rows if r["metric"] == metric]
    ys = [r["nzmean"] for r in sub if np.isfinite(r["nzmean"])]
    ymin, ymax = (min(ys), max(ys)) if ys else (0, 1)
    pad = (ymax - ymin) * 0.08 if ymax > ymin else 0.1
    ymin, ymax = ymin - pad, ymax + pad

    def sx(sn: int) -> float:
        if len(ses_nums) == 1:
            return (x0 + x1) / 2
        return x0 + (sn - ses_nums[0]) / (ses_nums[-1] - ses_nums[0]) * (x1 - x0)

    def sy(v: float) -> float:
        return y1 + (y0 - y1) * (v - ymin) / (ymax - ymin)

    palette = [
        (31, 119, 180), (255, 127, 14), (44, 160, 44), (214, 39, 40),
        (148, 103, 189), (140, 86, 75), (227, 119, 194), (127, 127, 127),
        (188, 189, 34), (23, 190, 207), (174, 199, 232), (255, 187, 120),
        (152, 223, 138), (255, 152, 150), (197, 176, 213), (196, 156, 148),
        (247, 182, 210), (199, 199, 199), (219, 219, 141), (158, 218, 229),
    ]

    for idx, (_, rid, rname) in enumerate(top_rois[:top_n]):
        color = palette[idx % len(palette)]
        pts = sorted(
            [
                (r["ses_num"], r["nzmean"])
                for r in sub
                if r["roi_id"] == rid and np.isfinite(r["nzmean"])
            ],
            key=lambda t: t[0],
        )
        if not pts:
            continue
        xy = [(sx(sn), sy(v)) for sn, v in pts]
        if len(xy) >= 2:
            draw.line(xy, fill=color, width=2)
        for x, y in xy:
            draw.ellipse([x - 3, y - 3, x + 3, y + 3], fill=color)
        lx = margin_l + 10 + (idx % 5) * 200
        ly = margin_t + (idx // 5) * 16
        draw.rectangle([lx, ly, lx + 10, ly + 10], fill=color)
        draw.text((lx + 14, ly - 2), f"{rname[:18]}", fill=(0, 0, 0), font=font)

    for sn in ses_nums:
        draw.text((sx(sn) - 12, y0 + 8), f"{sn:02d}", fill=(0, 0, 0), font=font)

    img.save(out_path)
    print(f"写图: {out_path}")


def plot_delta_heatmap(
    out_path: Path,
    rows: list[dict],
    metric: str,
    sessions: list[str],
    rois: list[tuple[int, str]],
    subj: str,
    ref_ses: str,
) -> None:
    other = [s for s in sessions if s != ref_ses]
    mat = np.full((len(rois), len(other)), np.nan)
    for i, (rid, _) in enumerate(rois):
        base = next(
            (
                r for r in rows
                if r["roi_id"] == rid and r["ses"] == ref_ses and r["metric"] == metric
                and np.isfinite(r["nzmean"])
            ),
            None,
        )
        if not base:
            continue
        b = float(base["nzmean"])
        for j, ses in enumerate(other):
            hit = [r for r in rows if r["roi_id"] == rid and r["ses"] == ses and r["metric"] == metric]
            if hit and np.isfinite(hit[0]["nzmean"]):
                mat[i, j] = hit[0]["nzmean"] - b

    n_r, n_c = mat.shape
    cell_h, cell_w = 6, 52
    margin_l, margin_t = 120, 50
    w = margin_l + n_c * cell_w + 40
    h = margin_t + n_r * cell_h + 30
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(9), _font(14)
    draw.text((margin_l, 12), f"{subj}  {metric}  Δ vs {ref_ses}", fill=(0, 0, 0), font=font_t)

    lim = np.nanmax(np.abs(mat)) if np.any(np.isfinite(mat)) else 1.0
    lim = max(lim, 1e-9)

    for j, ses in enumerate(other):
        draw.text((margin_l + j * cell_w + 2, margin_t - 18), ses.replace("ses-", ""), fill=(0, 0, 0), font=font)
    for i, (rid, rname) in enumerate(rois):
        y0 = margin_t + i * cell_h
        draw.text((4, y0), f"{rid}:{rname[:14]}", fill=(0, 0, 0), font=font)
        for j in range(n_c):
            v = mat[i, j]
            x0 = margin_l + j * cell_w
            if not np.isfinite(v):
                rgb = (230, 230, 230)
            else:
                t = v / lim
                rgb = (int(255 * max(0, -t)), 240, int(255 * max(0, t)))
            draw.rectangle([x0, y0, x0 + cell_w - 2, y0 + cell_h - 1], fill=rgb, outline=(160, 160, 160))

    img.save(out_path)
    print(f"写图: {out_path}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--subj", required=True)
    ap.add_argument("--out-host", required=True)
    ap.add_argument("--min-voxels", type=int, default=30, help="ROI 最小体素数过滤")
    ap.add_argument("--top-n", type=int, default=20, help="Top-N 变异区折线图")
    ap.add_argument("--ref-ses", default="ses-01")
    ap.add_argument("--require-all-sessions", action="store_true", help="要求各 session 均有数据")
    args = ap.parse_args()

    summary = out_summary_dir(Path(args.out_host) / args.subj)
    csv_p = summary / "dti_d99_all_long.csv"
    if not csv_p.is_file():
        raise SystemExit(f"缺少 {csv_p}，请先带 --all-d99 跑 dti_0210")

    rows = load_all_rows(csv_p)
    sessions = sorted({r["ses"] for r in rows}, key=ses_num)
    rois = filter_rois(rows, sessions, args.min_voxels, args.require_all_sessions)
    highlight = set(D99_ROIS.keys())

    plot_dir = summary / "plots" / "alld99"
    plot_dir.mkdir(parents=True, exist_ok=True)

    print(f"过滤后 ROI 数: {len(rois)} / 197 (min_voxels={args.min_voxels})")

    for metric in METRIC_ORDER:
        sub = [r for r in rows if r["metric"] == metric]
        mat = value_matrix(sub, metric, sessions, rois)
        plot_full_heatmap(
            plot_dir / f"fig_alld99_{metric.lower()}_heatmap.png",
            mat, rois, sessions,
            f"{args.subj}  {metric}  all D99 ({len(rois)} ROIs)",
            highlight,
        )
        top = roi_variance(sub, metric, rois, sessions)
        plot_topvar_lines(
            plot_dir / f"fig_alld99_{metric.lower()}_top{args.top_n}_lines.png",
            sub, metric, sessions, top, args.subj, args.top_n,
        )
        plot_delta_heatmap(
            plot_dir / f"fig_alld99_{metric.lower()}_delta_vs_{args.ref_ses.replace('-', '')}.png",
            sub, metric, sessions, rois, args.subj, args.ref_ses,
        )

    # 写过滤 ROI 列表
    list_p = summary / "dti_d99_filtered_roi_list.csv"
    with list_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["roi_id", "roi_name", "is_interest"])
        for rid, rname in rois:
            w.writerow([rid, rname, int(rid in highlight)])
    print(f"写表: {list_p}")
    print(f"输出: {plot_dir}")


if __name__ == "__main__":
    main()
