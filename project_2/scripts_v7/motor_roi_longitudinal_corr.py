#!/usr/bin/env python3
"""思路 1：ROI × ROI 纵向共变相关矩阵（raw + Δ vs ses-01）+ 功能组均值比较。

每个 ROI 取 session 轨迹（raw 或 Δ=val−ses-01），13 ROI 两两 Spearman → 13×13。

输出（默认 {subj}/motor_roi_long_corr/）:
  corr_spearman_{metric}.csv / figures/...
  corr_spearman_delta_{metric}.csv / figures/...
  group_corr_summary.csv
  figures/group_within_corr_raw.png
  figures/group_within_corr_delta.png
  figures/group_block_compare_{raw|delta}.png
"""
from __future__ import annotations

import argparse
import csv
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy.stats import spearmanr

from d99_motor_roi_config import DTI_METRICS, PARTNER_GROUPS, REST_GROUP_TITLES, REST_METRICS, SHORT

ALL_METRICS = DTI_METRICS + REST_METRICS
GROUP_SIZES = [len(rois) for _, rois in PARTNER_GROUPS]
GROUP_BOUNDARIES = [sum(GROUP_SIZES[: i + 1]) for i in range(len(GROUP_SIZES) - 1)]
GROUP_SLICES: dict[str, tuple[int, int]] = {}
_pos = 0
for gname, grois in PARTNER_GROUPS:
    GROUP_SLICES[gname] = (_pos, _pos + len(grois))
    _pos += len(grois)

WITHIN_KEYS = ("motor", "sensory", "parietal")
BETWEEN_KEYS = (
    ("motor", "sensory"),
    ("motor", "parietal"),
    ("sensory", "parietal"),
)
GROUP_BAR_COLORS = {
    "motor": (31, 119, 180),
    "sensory": (214, 39, 40),
    "parietal": (255, 127, 14),
}


def _font(size: int = 11):
    for name in ("arial.ttf", r"C:\Windows\Fonts\arial.ttf", "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def ses_num(ses: str) -> int:
    return int(ses.replace("ses-", ""))


def ordered_rois() -> list[str]:
    out: list[str] = []
    for _, rois in PARTNER_GROUPS:
        out.extend(rois)
    return out


def load_long_csv(path: Path) -> list[dict]:
    rows: list[dict] = []
    with path.open(encoding="utf-8") as f:
        for r in csv.DictReader(f):
            r["ses_num"] = ses_num(r["ses"])
            v = r.get("nzmean", "")
            r["nzmean"] = float(v) if v not in ("", None) else float("nan")
            rows.append(r)
    return rows


def load_all_rows(subj: Path) -> tuple[list[dict], list[str]]:
    dti_p = subj / "motor_roi_dti" / "dti_roi_long.csv"
    reho_p = subj / "motor_roi_reho" / "motor_roi_reho_long.csv"
    if not dti_p.is_file():
        raise SystemExit(f"缺少 {dti_p}，请先跑 motor_roi_dti_longitudinal.py")
    if not reho_p.is_file():
        raise SystemExit(f"缺少 {reho_p}，请先跑 motor_roi_reho_longitudinal.py")
    rows = load_long_csv(dti_p) + load_long_csv(reho_p)
    sessions = sorted({r["ses"] for r in rows}, key=ses_num)
    return rows, sessions


def trajectory_matrix(
    rows: list[dict],
    rois: list[str],
    metric: str,
    sessions: list[str],
) -> np.ndarray:
    mat = np.full((len(rois), len(sessions)), np.nan, dtype=np.float64)
    idx = {s: i for i, s in enumerate(sessions)}
    for r in rows:
        if r["metric"] != metric or r["roi_name"] not in rois:
            continue
        j = idx.get(r["ses"])
        if j is None:
            continue
        i = rois.index(r["roi_name"])
        if np.isfinite(r["nzmean"]):
            mat[i, j] = float(r["nzmean"])
    return mat


def delta_trajectory_matrix(
    mat: np.ndarray,
    sessions: list[str],
    ref_ses: str = "ses-01",
) -> tuple[np.ndarray, list[str]] | tuple[None, list[str]]:
    if ref_ses not in sessions:
        return None, []
    j0 = sessions.index(ref_ses)
    follow = [s for s in sessions if s != ref_ses]
    out = np.full((mat.shape[0], len(follow)), np.nan, dtype=np.float64)
    for i in range(mat.shape[0]):
        base = mat[i, j0]
        if not np.isfinite(base):
            continue
        for j, ses in enumerate(follow):
            sj = sessions.index(ses)
            if np.isfinite(mat[i, sj]):
                out[i, j] = mat[i, sj] - base
    return out, follow


def spearman_matrix(mat: np.ndarray, min_sessions: int) -> tuple[np.ndarray, np.ndarray]:
    n = mat.shape[0]
    corr = np.full((n, n), np.nan)
    npairs = np.zeros((n, n), dtype=int)
    for i in range(n):
        corr[i, i] = 1.0
        npairs[i, i] = int(np.isfinite(mat[i]).sum())
        for j in range(i + 1, n):
            m = np.isfinite(mat[i]) & np.isfinite(mat[j])
            k = int(m.sum())
            npairs[i, j] = npairs[j, i] = k
            if k >= min_sessions:
                r, _ = spearmanr(mat[i, m], mat[j, m])
                corr[i, j] = corr[j, i] = float(r)
    return corr, npairs


def block_values(corr: np.ndarray, i0: int, i1: int, j0: int, j1: int) -> np.ndarray:
    sub = corr[i0:i1, j0:j1]
    if i0 == j0 and i1 == j1:
        iu = np.triu_indices(sub.shape[0], k=1)
        vals = sub[iu]
    else:
        vals = sub.ravel()
    return vals[np.isfinite(vals)]


def summarize_groups(corr: np.ndarray) -> dict[str, tuple[float, int]]:
    out: dict[str, tuple[float, int]] = {}
    for g in WITHIN_KEYS:
        i0, i1 = GROUP_SLICES[g]
        vals = block_values(corr, i0, i1, i0, i1)
        out[f"within_{g}"] = (float(vals.mean()) if vals.size else float("nan"), int(vals.size))
    for ga, gb in BETWEEN_KEYS:
        i0, i1 = GROUP_SLICES[ga]
        j0, j1 = GROUP_SLICES[gb]
        vals = block_values(corr, i0, i1, j0, j1)
        out[f"between_{ga}_{gb}"] = (float(vals.mean()) if vals.size else float("nan"), int(vals.size))
    all_vals = corr[np.triu_indices(corr.shape[0], k=1)]
    all_vals = all_vals[np.isfinite(all_vals)]
    out["all_pairs"] = (float(all_vals.mean()) if all_vals.size else float("nan"), int(all_vals.size))
    return out


def write_matrix_csv(out: Path, rois: list[str], corr: np.ndarray) -> None:
    with out.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["roi", *[SHORT.get(r, r) for r in rois]])
        for i, roi in enumerate(rois):
            row = []
            for j in range(len(rois)):
                v = corr[i, j]
                row.append("" if not np.isfinite(v) else f"{v:.6g}")
            w.writerow([SHORT.get(roi, roi), *row])
    print(f"写表: {out}")


def write_pairs_long(
    out: Path,
    rois: list[str],
    corr: np.ndarray,
    npairs: np.ndarray,
    metric: str,
    version: str,
) -> None:
    with out.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["version", "metric", "roi_a", "roi_b", "spearman_r", "n_sessions"])
        for i in range(len(rois)):
            for j in range(i + 1, len(rois)):
                r = corr[i, j]
                w.writerow(
                    [
                        version,
                        metric,
                        rois[i],
                        rois[j],
                        "" if not np.isfinite(r) else round(float(r), 6),
                        int(npairs[i, j]),
                    ]
                )
    print(f"写表: {out}")


def _diverging_rgb(t: float) -> tuple[int, int, int]:
    t = float(np.clip(t, -1.0, 1.0))
    if t >= 0:
        return (int(255 * (1 - t)), int(255 * (1 - t * 0.3)), 255)
    u = -t
    return (255, int(255 * (1 - u * 0.3)), int(255 * (1 - u)))


def plot_heatmap(
    out_path: Path,
    subj_name: str,
    metric: str,
    version_label: str,
    subtitle: str,
    rois: list[str],
    corr: np.ndarray,
    n_sessions: int,
) -> None:
    n = len(rois)
    cell = 42
    margin = 108
    w = margin + n * cell + 60
    h = margin + n * cell + 80
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(10)
    font_t = _font(14)
    font_s = _font(9)

    draw.text(
        (margin, 12),
        f"{subj_name}  ROI×ROI  {metric}  {version_label}  (Spearman)",
        fill=(0, 0, 0),
        font=font_t,
    )
    draw.text((margin, 34), subtitle, fill=(90, 90, 90), font=font_s)

    labels = [SHORT.get(r, r) for r in rois]
    for j, lab in enumerate(labels):
        draw.text((margin + j * cell + 8, margin - 18), lab[:8], fill=(0, 0, 0), font=font)
    for i, lab in enumerate(labels):
        draw.text((8, margin + i * cell + 12), lab[:8], fill=(0, 0, 0), font=font)

    for i in range(n):
        for j in range(n):
            v = corr[i, j]
            x0 = margin + j * cell
            y0 = margin + i * cell
            rgb = (230, 230, 230) if not np.isfinite(v) else _diverging_rgb(v)
            draw.rectangle([x0, y0, x0 + cell - 2, y0 + cell - 2], fill=rgb, outline=(120, 120, 120))
            if np.isfinite(v):
                draw.text((x0 + 8, y0 + 12), f"{v:.2f}", fill=(20, 20, 20), font=font_s)

    for b in GROUP_BOUNDARIES:
        y = margin + b * cell
        x = margin + b * cell
        draw.line([(margin, y), (margin + n * cell, y)], fill=(40, 40, 40), width=2)
        draw.line([(x, margin), (x, margin + n * cell)], fill=(40, 40, 40), width=2)

    lx, ly = margin, h - 28
    draw.text((lx, ly), f"n_sessions={n_sessions}", fill=(100, 100, 100), font=font_s)
    img.save(out_path)
    print(f"写图: {out_path}")


def plot_within_group_bars(
    out_path: Path,
    subj_name: str,
    version: str,
    summary_rows: list[dict],
) -> None:
    """每个 metric 三根柱：motor/sensory/parietal 组内平均 r。"""
    metrics = [m for m in ALL_METRICS if any(r["metric"] == m and r["version"] == version for r in summary_rows)]
    if not metrics:
        return

    n_met = len(metrics)
    group_w = 26
    gap = 8
    cluster = len(WITHIN_KEYS) * group_w + gap
    w = 80 + n_met * cluster + 60
    h = 420
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(10)
    font_t = _font(14)

    title = "Δ vs ses-01" if version == "delta" else "raw session values"
    draw.text((20, 10), f"{subj_name}  within-group mean Spearman r  ({title})", fill=(0, 0, 0), font=font_t)

    vals_all = [
        r["mean_r"]
        for r in summary_rows
        if r["version"] == version and r["comparison"].startswith("within_") and np.isfinite(r["mean_r"])
    ]
    ymax = max(vals_all) if vals_all else 1.0
    ymin = min(vals_all) if vals_all else -1.0
    pad = 0.08 * (ymax - ymin + 1e-6)
    ymin, ymax = ymin - pad, ymax + pad

    y0, y1 = 340, 50

    def sy(v: float) -> float:
        return y0 - (v - ymin) / (ymax - ymin) * (y0 - y1)

    zero_y = sy(0)
    draw.line([(60, zero_y), (w - 20, zero_y)], fill=(120, 120, 120), width=1)

    for mi, metric in enumerate(metrics):
        cx = 70 + mi * cluster
        draw.text((cx, y0 + 8), metric, fill=(0, 0, 0), font=font)
        for gi, g in enumerate(WITHIN_KEYS):
            hit = next(
                (
                    r
                    for r in summary_rows
                    if r["version"] == version and r["metric"] == metric and r["comparison"] == f"within_{g}"
                ),
                None,
            )
            if not hit or not np.isfinite(hit["mean_r"]):
                continue
            v = float(hit["mean_r"])
            bx = cx + gi * group_w
            by = sy(v)
            col = GROUP_BAR_COLORS[g]
            draw.rectangle([bx, min(by, zero_y), bx + group_w - 4, max(by, zero_y)], fill=col, outline=(80, 80, 80))
            draw.text((bx, min(by, zero_y) - 14), f"{v:.2f}", fill=(0, 0, 0), font=font)

    lx, ly = 70, h - 28
    for g in WITHIN_KEYS:
        col = GROUP_BAR_COLORS[g]
        draw.rectangle([lx, ly, lx + 12, ly + 12], fill=col)
        draw.text((lx + 16, ly - 2), REST_GROUP_TITLES.get(g, g), fill=(0, 0, 0), font=font)
        lx += 160

    img.save(out_path)
    print(f"写图: {out_path}")


def plot_block_compare(
    out_path: Path,
    subj_name: str,
    version: str,
    summary_rows: list[dict],
) -> None:
    """每个 metric 比较 within×3 + between×3 平均 r。"""
    metrics = [m for m in ALL_METRICS if any(r["metric"] == m and r["version"] == version for r in summary_rows)]
    if not metrics:
        return

    comparisons = [f"within_{g}" for g in WITHIN_KEYS] + [f"between_{a}_{b}" for a, b in BETWEEN_KEYS]
    comp_labels = {
        "within_motor": "W-motor",
        "within_sensory": "W-sens",
        "within_parietal": "W-par",
        "between_motor_sensory": "M-S",
        "between_motor_parietal": "M-P",
        "between_sensory_parietal": "S-P",
    }
    colors = [
        GROUP_BAR_COLORS["motor"],
        GROUP_BAR_COLORS["sensory"],
        GROUP_BAR_COLORS["parietal"],
        (120, 120, 120),
        (120, 120, 120),
        (120, 120, 120),
    ]

    bar_w = 14
    cluster = len(comparisons) * bar_w + 6
    w = 80 + len(metrics) * cluster + 40
    h = 440
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(9)
    font_t = _font(14)

    title = "Δ vs ses-01" if version == "delta" else "raw"
    draw.text((20, 10), f"{subj_name}  group block mean r  ({title})", fill=(0, 0, 0), font=font_t)

    vals = [r["mean_r"] for r in summary_rows if r["version"] == version and np.isfinite(r["mean_r"])]
    ymax = max(vals) if vals else 1.0
    ymin = min(vals) if vals else -1.0
    pad = 0.1 * (ymax - ymin + 1e-6)
    ymin, ymax = ymin - pad, ymax + pad
    y0, y1 = 360, 55

    def sy(v: float) -> float:
        return y0 - (v - ymin) / (ymax - ymin) * (y0 - y1)

    zy = sy(0)
    draw.line([(60, zy), (w - 20, zy)], fill=(120, 120, 120))

    for mi, metric in enumerate(metrics):
        cx = 70 + mi * cluster
        draw.text((cx, y0 + 6), metric, fill=(0, 0, 0), font=font)
        for ci, comp in enumerate(comparisons):
            hit = next(
                (
                    r
                    for r in summary_rows
                    if r["version"] == version and r["metric"] == metric and r["comparison"] == comp
                ),
                None,
            )
            if not hit or not np.isfinite(hit["mean_r"]):
                continue
            v = float(hit["mean_r"])
            bx = cx + ci * bar_w
            by = sy(v)
            draw.rectangle(
                [bx, min(by, zy), bx + bar_w - 2, max(by, zy)],
                fill=colors[ci],
                outline=(80, 80, 80),
            )

    lx, ly = 70, h - 52
    for ci, comp in enumerate(comparisons):
        draw.rectangle([lx, ly + ci * 14, lx + 10, ly + ci * 14 + 10], fill=colors[ci])
        draw.text((lx + 14, ly + ci * 14 - 1), comp_labels.get(comp, comp), fill=(0, 0, 0), font=font)

    img.save(out_path)
    print(f"写图: {out_path}")


def process_version(
    version: str,
    rows: list[dict],
    rois: list[str],
    sessions: list[str],
    ref_ses: str,
    min_sessions: int,
    subj_name: str,
    out: Path,
    fig_dir: Path,
    summary_accum: list[dict],
) -> None:
    prefix = "corr_spearman" if version == "raw" else "corr_spearman_delta"
    for metric in ALL_METRICS:
        raw_mat = trajectory_matrix(rows, rois, metric, sessions)
        if not np.isfinite(raw_mat).any():
            continue

        if version == "raw":
            mat = raw_mat
            use_sessions = sessions
            subtitle = f"raw values; n_sessions={len(sessions)}; motor | sensory | parietal"
            version_label = "longitudinal"
        else:
            delta_mat, follow = delta_trajectory_matrix(raw_mat, sessions, ref_ses)
            if delta_mat is None or not follow:
                print(f"[跳过 delta] {metric}: 无 {ref_ses}")
                continue
            mat = delta_mat
            use_sessions = follow
            subtitle = f"Δ vs {ref_ses}; follow-up n={len(follow)}; motor | sensory | parietal"
            version_label = f"Δ vs {ref_ses}"

        corr, npairs = spearman_matrix(mat, min_sessions)
        tag = f"{prefix}_{metric.lower()}"
        write_matrix_csv(out / f"{tag}.csv", rois, corr)
        write_pairs_long(out / f"{tag}_pairs_long.csv", rois, corr, npairs, metric, version)
        plot_heatmap(
            fig_dir / f"{tag}.png",
            subj_name,
            metric,
            version_label,
            subtitle,
            rois,
            corr,
            len(use_sessions),
        )

        stats = summarize_groups(corr)
        for comp, (mean_r, n_pairs) in stats.items():
            summary_accum.append(
                {
                    "version": version,
                    "metric": metric,
                    "comparison": comp,
                    "mean_r": mean_r,
                    "n_pairs": n_pairs,
                }
            )


def write_group_summary(out: Path, summary_rows: list[dict]) -> None:
    fields = ["version", "metric", "comparison", "mean_r", "n_pairs"]
    with out.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for r in summary_rows:
            w.writerow(
                {
                    **r,
                    "mean_r": "" if not np.isfinite(r["mean_r"]) else round(float(r["mean_r"]), 6),
                }
            )
    print(f"写表: {out}")


def main() -> None:
    ap = argparse.ArgumentParser(description="ROI×ROI 纵向共变 Spearman（raw + Δ）+ 功能组比较")
    ap.add_argument("--subj-root", required=True)
    ap.add_argument("--out", default="")
    ap.add_argument("--ref-session", default="ses-01")
    ap.add_argument("--min-sessions", type=int, default=4)
    args = ap.parse_args()

    subj = Path(args.subj_root)
    out = Path(args.out) if args.out else subj / "motor_roi_long_corr"
    fig_dir = out / "figures"
    out.mkdir(parents=True, exist_ok=True)
    fig_dir.mkdir(parents=True, exist_ok=True)

    rows, sessions = load_all_rows(subj)
    rois = ordered_rois()
    subj_name = subj.name
    summary_rows: list[dict] = []

    process_version("raw", rows, rois, sessions, args.ref_session, args.min_sessions, subj_name, out, fig_dir, summary_rows)
    process_version(
        "delta", rows, rois, sessions, args.ref_session, args.min_sessions, subj_name, out, fig_dir, summary_rows
    )

    write_group_summary(out / "group_corr_summary.csv", summary_rows)
    plot_within_group_bars(fig_dir / "group_within_corr_raw.png", subj_name, "raw", summary_rows)
    plot_within_group_bars(fig_dir / "group_within_corr_delta.png", subj_name, "delta", summary_rows)
    plot_block_compare(fig_dir / "group_block_compare_raw.png", subj_name, "raw", summary_rows)
    plot_block_compare(fig_dir / "group_block_compare_delta.png", subj_name, "delta", summary_rows)

    from motor_roi_output_readmes import write_motor_roi_long_corr_readmes

    write_motor_roi_long_corr_readmes(out, subj_name, sessions, args.ref_session, args.min_sessions)
    print(f"输出: {out}")


if __name__ == "__main__":
    main()
