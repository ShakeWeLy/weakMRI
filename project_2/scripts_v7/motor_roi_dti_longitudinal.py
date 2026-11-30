#!/usr/bin/env python3
"""兴趣 D99 脑区完整分区 DTI（FA/MD/RD）纵向趋势 — 非病灶交集。

与 lesion_nmt/dti_lesion_d99_trend 的区别：
  - mask = D99_roi ∩ dwi_brain（整块脑区）
  - 每个 ROI 单独一张图（3 行子图：FA / MD / RD）

输出（默认 {subj-root}/motor_roi_dti/）:
  dti_roi_long.csv
  dti_roi_{fa,md,rd}_wide.csv
  dti_group_mean_long.csv
  figures/dti_{short}_fa_md_rd.png  × 13 ROI
  figures/{motor,sensory,parietal}_group.png      — 组内多 ROI（同 reho）
  figures/{motor,sensory,parietal}_group_mean.png — 组内 ROI 平均
"""
from __future__ import annotations

import argparse
import csv
import math
from pathlib import Path

import nibabel as nib
import numpy as np
from PIL import Image, ImageDraw, ImageFont

from d99_motor_roi_config import (
    DTI_METRIC_COLORS,
    DTI_METRICS,
    DTI_ROI_IDS,
    DTI_ROIS,
    PARTNER_GROUPS,
    SHORT,
)
from motor_roi_plot_common import plot_partner_group_figures, ses_num


def _font(size: int = 12):
    for name in ("arial.ttf", r"C:\Windows\Fonts\arial.ttf", "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def roi_file_tag(roi_name: str) -> str:
    return SHORT.get(roi_name, roi_name).replace("/", "-").replace(" ", "_")


def find_d99(subj: Path, ref_ses: str) -> Path:
    cands = [
        subj / "lesion_nmt" / "D99_in_NMT.nii.gz",
        subj / ref_ses / "anat_aw" / f"{subj.name}_aw" / "D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz",
    ]
    aw = subj / ref_ses / "anat_aw" / f"{subj.name}_aw"
    if aw.is_dir():
        cands.extend(sorted(aw.glob("D99*NMT*.nii.gz")))
    for p in cands:
        if p.is_file():
            return p
    raise SystemExit(f"找不到 D99 NMT 图谱: {subj}")


def nz_stats(metric: np.ndarray, mask: np.ndarray) -> tuple[float, int]:
    m = mask & np.isfinite(metric)
    vals = metric[m]
    if vals.size == 0:
        return float("nan"), 0
    return float(vals.mean()), int(vals.size)


def _nice_ticks(ymin: float, ymax: float, n: int = 5) -> list[float]:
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


def _fmt_tick(v: float) -> str:
    if abs(v) >= 100:
        return f"{v:.0f}"
    if abs(v) >= 10:
        return f"{v:.1f}"
    if abs(v) >= 1:
        return f"{v:.2f}"
    return f"{v:.4f}"


def extract_session(
    subj: Path,
    ses: str,
    d99: np.ndarray,
    roi_ids: dict[int, str],
    min_voxels: int,
) -> list[dict]:
    qc = subj / ses / "dwi" / "align_aw"
    brain_p = qc / "dwi_mask_in_nmt_bin.nii.gz"
    if not brain_p.is_file():
        print(f"[跳过] {ses} 无 brain mask")
        return []

    brain = np.asanyarray(nib.load(str(brain_p)).dataobj) > 0
    if brain.shape != d99.shape:
        print(f"[跳过] {ses} brain shape {brain.shape} != D99 {d99.shape}")
        return []

    rows: list[dict] = []
    for metric in DTI_METRICS:
        mp = qc / f"dti_{metric.lower()}_in_nmt.nii.gz"
        if not mp.is_file():
            print(f"[跳过] {ses} 无 {mp.name}")
            continue
        data = np.asanyarray(nib.load(str(mp)).dataobj, dtype=np.float64)
        if data.shape != d99.shape:
            print(f"[警告] {ses} {metric} shape 不一致")
            continue

        for rid, rname in roi_ids.items():
            mean, nv = nz_stats(data, (d99 == rid) & brain)
            if nv < min_voxels:
                mean = float("nan")
            rows.append(
                {
                    "ses": ses,
                    "ses_num": ses_num(ses),
                    "metric": metric,
                    "roi_id": rid,
                    "roi_name": rname,
                    "nzmean": mean,
                    "nzvoxels": nv,
                }
            )
    return rows


def write_tables(out: Path, rows: list[dict]) -> None:
    fields = ["ses", "ses_num", "metric", "roi_id", "roi_name", "nzmean", "nzvoxels"]
    long_p = out / "dti_roi_long.csv"
    with long_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for r in sorted(rows, key=lambda x: (x["roi_name"], x["metric"], x["ses_num"])):
            w.writerow(
                {
                    **r,
                    "nzmean": "" if not np.isfinite(r["nzmean"]) else round(float(r["nzmean"]), 8),
                }
            )
    print(f"写表: {long_p}")

    sessions = sorted({r["ses"] for r in rows}, key=ses_num)
    for metric in DTI_METRICS:
        wide_p = out / f"dti_roi_{metric.lower()}_wide.csv"
        with wide_p.open("w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow(["ses", *DTI_ROIS, *[f"nvox_{r}" for r in DTI_ROIS]])
            for ses in sessions:
                vals, nvoxs = [], []
                for roi in DTI_ROIS:
                    hit = next(
                        (
                            r
                            for r in rows
                            if r["ses"] == ses and r["metric"] == metric and r["roi_name"] == roi
                        ),
                        None,
                    )
                    if hit and np.isfinite(hit["nzmean"]):
                        vals.append(f"{hit['nzmean']:.6g}")
                    else:
                        vals.append("")
                    nvoxs.append(hit["nzvoxels"] if hit else 0)
                w.writerow([ses, *vals, *nvoxs])
        print(f"写表: {wide_p}")

    mean_p = out / "dti_group_mean_long.csv"
    with mean_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["ses", "ses_num", "partner_group", "metric", "group_mean", "n_rois"])
        for ses in sessions:
            sn = ses_num(ses)
            for gname, rois in PARTNER_GROUPS:
                for metric in DTI_METRICS:
                    vals = [
                        float(r["nzmean"])
                        for r in rows
                        if r["ses"] == ses
                        and r["metric"] == metric
                        and r["roi_name"] in rois
                        and np.isfinite(r["nzmean"])
                    ]
                    if vals:
                        w.writerow([ses, sn, gname, metric, round(float(np.mean(vals)), 8), len(vals)])
                    else:
                        w.writerow([ses, sn, gname, metric, "", 0])
    print(f"写表: {mean_p}")


def save_roi_figure(
    out_path: Path,
    subj_name: str,
    roi_name: str,
    rows: list[dict],
    sessions: list[str],
) -> None:
    ses_nums = [ses_num(s) for s in sessions]
    short = SHORT.get(roi_name, roi_name.replace("/", "-"))
    w, h = 900, 720
    margin_l, margin_r, margin_t, margin_b = 72, 30, 56, 44
    panel_h = (h - margin_t - margin_b) // 3
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(12)
    font_t = _font(15)
    font_s = _font(10)

    draw.text(
        (margin_l, 10),
        f"{subj_name}  {roi_name}  full D99 ROI  DTI",
        fill=(0, 0, 0),
        font=font_t,
    )
    draw.text(
        (margin_l, 32),
        "mask = D99 label ∩ dwi brain mask (not lesion overlap)",
        fill=(100, 100, 100),
        font=font_s,
    )

    sub = [r for r in rows if r["roi_name"] == roi_name]

    for i, metric in enumerate(DTI_METRICS):
        y0 = margin_t + i * panel_h
        y1 = y0 + panel_h - 28
        x0, x1 = margin_l, w - margin_r
        color = DTI_METRIC_COLORS[metric]
        draw.rectangle([x0, y0, x1, y1], outline=(180, 180, 180))
        draw.text((x0 + 8, y0 + 4), metric, fill=color, font=font)

        pts = sorted(
            [
                (r["ses_num"], float(r["nzmean"]))
                for r in sub
                if r["metric"] == metric and np.isfinite(r["nzmean"])
            ],
            key=lambda t: t[0],
        )
        if not pts:
            draw.text((x0 + 12, y0 + 24), "无数据", fill=(140, 140, 140), font=font)
            continue

        ys = [v for _, v in pts]
        ymin, ymax = min(ys), max(ys)
        pad = (ymax - ymin) * 0.12 if ymax > ymin else abs(ymax) * 0.05 + 1e-6
        ymin, ymax = ymin - pad, ymax + pad
        yspan = ymax - ymin

        for tv in _nice_ticks(ymin, ymax, 5):
            py = y1 - (tv - ymin) / yspan * (y1 - y0)
            draw.line([(x0, py), (x1, py)], fill=(235, 235, 235), width=1)
            draw.text((6, py - 7), _fmt_tick(tv), fill=(70, 70, 70), font=font_s)

        def sx(sn: int) -> float:
            if len(ses_nums) == 1:
                return (x0 + x1) / 2
            return x0 + (sn - ses_nums[0]) / (ses_nums[-1] - ses_nums[0]) * (x1 - x0)

        def sy(v: float) -> float:
            return y1 - (v - ymin) / yspan * (y1 - y0)

        xy = [(sx(sn), sy(v)) for sn, v in pts]
        if len(xy) >= 2:
            draw.line(xy, fill=color, width=3)
        for x, y in xy:
            draw.ellipse([x - 4, y - 4, x + 4, y + 4], fill=color, outline=(255, 255, 255))

        if i == 2:
            for sn in ses_nums:
                draw.text((sx(sn) - 16, y1 + 6), f"s{sn:02d}", fill=(0, 0, 0), font=font_s)

    img.save(out_path)
    print(f"写图: {out_path}")


def plot_all_figures(
    fig_dir: Path,
    subj_name: str,
    rows: list[dict],
    sessions: list[str],
) -> None:
    fig_dir.mkdir(parents=True, exist_ok=True)
    for roi in DTI_ROIS:
        save_roi_figure(
            fig_dir / f"dti_{roi_file_tag(roi)}_fa_md_rd.png",
            subj_name,
            roi,
            rows,
            sessions,
        )
    plot_partner_group_figures(
        fig_dir,
        subj_name,
        rows,
        sessions,
        DTI_METRICS,
        DTI_METRIC_COLORS,
        "FA / MD / RD",
        "mask = D99 label ∩ dwi brain mask (not lesion overlap)",
    )


def main() -> None:
    ap = argparse.ArgumentParser(description="兴趣 D99 脑区完整分区 DTI 纵向（FA/MD/RD）")
    ap.add_argument("--subj-root", required=True)
    ap.add_argument(
        "--sessions",
        nargs="+",
        default=["ses-01", "ses-02", "ses-03", "ses-04", "ses-05", "ses-06", "ses-09"],
    )
    ap.add_argument("--ref-session", default="ses-09")
    ap.add_argument("--out", default="")
    ap.add_argument("--min-voxels", type=int, default=5)
    args = ap.parse_args()

    subj = Path(args.subj_root)
    out = Path(args.out) if args.out else subj / "motor_roi_dti"
    out.mkdir(parents=True, exist_ok=True)
    sessions = sorted(set(args.sessions), key=ses_num)

    d99_path = find_d99(subj, args.ref_session)
    d99 = np.asanyarray(nib.load(str(d99_path)).dataobj).astype(np.int32)
    print(f"D99: {d99_path} shape={d99.shape}")

    all_rows: list[dict] = []
    missing: list[str] = []
    for ses in sessions:
        rows = extract_session(subj, ses, d99, DTI_ROI_IDS, args.min_voxels)
        if rows:
            all_rows.extend(rows)
            print(f"OK {ses}: {len(rows)} rows")
        else:
            missing.append(ses)

    if not all_rows:
        raise SystemExit(f"无可用 DTI 数据；缺失 session: {missing}")

    write_tables(out, all_rows)
    plot_all_figures(out / "figures", subj.name, all_rows, sessions)

    from motor_roi_output_readmes import write_motor_roi_dti_readmes

    write_motor_roi_dti_readmes(out, len(DTI_ROIS), args.min_voxels)
    print(f"输出: {out}")


if __name__ == "__main__":
    main()
