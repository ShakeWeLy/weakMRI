#!/usr/bin/env python3
"""新病灶 mask × NMT 空间 DTI（FA/MD/RD）跨 session 统计。

两种 ROI：
  1) own   : 各 session 自己的 lesion_in_nmt
  2) fixed : 固定参考 mask（默认 ses-05；可改）叠到所有 ses 的 DTI
             —— 纵向更公平：同一解剖区域上的组织属性变化
"""
from __future__ import annotations

import argparse
import csv
from pathlib import Path

import nibabel as nib
import numpy as np
from PIL import Image, ImageDraw, ImageFont


METRICS = ("fa", "md", "rd")


def font(size: int = 14):
    for name in ("arial.ttf", r"C:\Windows\Fonts\arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def load_bin(path: Path) -> np.ndarray:
    return np.asanyarray(nib.load(str(path)).dataobj) > 0


def nz_stats(metric: np.ndarray, mask: np.ndarray, brain: np.ndarray) -> tuple[float, int]:
    m = mask & brain & np.isfinite(metric)
    # FA/MD 在脑外常为 0；再要求 metric 合理
    if metric is not None:
        # MD 量级 ~1e-3；FA ~0-1。排除全零空洞
        vals = metric[m]
        vals = vals[np.isfinite(vals)]
        if vals.size == 0:
            return float("nan"), 0
        return float(vals.mean()), int(vals.size)
    return float("nan"), 0


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--subj-root", required=True)
    ap.add_argument("--lesion-root", required=True)
    ap.add_argument("--sessions", nargs="+", required=True)
    ap.add_argument("--fixed-ses", default="ses-05", help="固定 ROI 参考 session")
    ap.add_argument("--out", default="")
    args = ap.parse_args()

    subj = Path(args.subj_root)
    les_root = Path(args.lesion_root)
    out = Path(args.out) if args.out else les_root / "dti_lesion_trend"
    out.mkdir(parents=True, exist_ok=True)

    fixed_path = les_root / args.fixed_ses / "lesion_in_nmt.nii.gz"
    if not fixed_path.is_file():
        raise SystemExit(f"缺少固定 mask: {fixed_path}")
    fixed = load_bin(fixed_path)
    print(f"fixed ROI {args.fixed_ses}: nvox={int(fixed.sum())}")

    rows: list[dict] = []
    for ses in args.sessions:
        qc = subj / ses / "dwi" / "align_aw"
        brain_p = qc / "dwi_mask_in_nmt_bin.nii.gz"
        if not brain_p.is_file():
            print(f"[跳过] {ses} 无 brain mask")
            continue
        brain = load_bin(brain_p)
        own_p = les_root / ses / "lesion_in_nmt.nii.gz"
        own = load_bin(own_p) if own_p.is_file() else None

        for metric in METRICS:
            mp = qc / f"dti_{metric}_in_nmt.nii.gz"
            if not mp.is_file():
                print(f"[跳过] {ses} 无 {mp.name}")
                continue
            data = np.asanyarray(nib.load(str(mp)).dataobj, dtype=np.float64)
            if data.shape != brain.shape:
                print(f"[警告] {ses} {metric} shape {data.shape} != brain {brain.shape}")
                continue

            # fixed
            mean, nv = nz_stats(data, fixed, brain)
            rows.append(
                {
                    "ses": ses,
                    "ses_num": int(ses.replace("ses-", "")),
                    "roi": f"fixed_{args.fixed_ses}",
                    "metric": metric.upper(),
                    "nzmean": "" if not np.isfinite(mean) else round(mean, 8),
                    "nzvoxels": nv,
                }
            )
            # own
            if own is not None and own.shape == brain.shape:
                mean_o, nv_o = nz_stats(data, own, brain)
                rows.append(
                    {
                        "ses": ses,
                        "ses_num": int(ses.replace("ses-", "")),
                        "roi": "own_lesion",
                        "metric": metric.upper(),
                        "nzmean": "" if not np.isfinite(mean_o) else round(mean_o, 8),
                        "nzvoxels": nv_o,
                    }
                )

    long_p = out / "lesion_dti_long.csv"
    fields = ["ses", "ses_num", "roi", "metric", "nzmean", "nzvoxels"]
    with long_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(sorted(rows, key=lambda r: (r["roi"], r["metric"], r["ses_num"])))
    print(f"写表: {long_p}")

    # wide per roi/metric
    sessions = sorted({r["ses"] for r in rows}, key=lambda s: int(s.replace("ses-", "")))
    for roi in sorted({r["roi"] for r in rows}):
        for metric in ("FA", "MD", "RD"):
            wide = out / f"lesion_dti_{roi}_{metric.lower()}_wide.csv"
            with wide.open("w", newline="", encoding="utf-8") as f:
                w = csv.writer(f)
                w.writerow(["ses", metric, "nzvoxels"])
                for ses in sessions:
                    hit = next(
                        (r for r in rows if r["ses"] == ses and r["roi"] == roi and r["metric"] == metric),
                        None,
                    )
                    if hit:
                        w.writerow([ses, hit["nzmean"], hit["nzvoxels"]])
            print(f"写表: {wide}")

    # delta vs ses-01 for fixed ROI
    delta_p = out / f"lesion_dti_fixed_{args.fixed_ses}_delta_vs_ses01.csv"
    with delta_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["metric", "ses", "value", "value_ses01", "delta"])
        for metric in ("FA", "MD", "RD"):
            base = next(
                (
                    r
                    for r in rows
                    if r["ses"] == "ses-01"
                    and r["roi"].startswith("fixed_")
                    and r["metric"] == metric
                    and r["nzmean"] != ""
                ),
                None,
            )
            if not base:
                continue
            b = float(base["nzmean"])
            for r in rows:
                if r["roi"].startswith("fixed_") and r["metric"] == metric and r["ses"] != "ses-01" and r["nzmean"] != "":
                    v = float(r["nzmean"])
                    w.writerow([metric, r["ses"], v, b, round(v - b, 8)])
    print(f"写表: {delta_p}")

    # plot fixed FA/MD
    plot_fixed(out, rows, args.fixed_ses)

    note = out / "README.txt"
    note.write_text(
        "\n".join(
            [
                "病灶区 DTI 趋势（NMT）",
                f"fixed ROI = {args.fixed_ses} lesion_in_nmt（同一ROI量所有session）",
                "own_lesion = 各session自己的mask（体积在变；纵向解释需谨慎）",
                "ses-01 own 为空；fixed 仍能量到损前该解剖位置的基线组织属性",
                "输入: align_aw/dti_{fa,md,rd}_in_nmt.nii.gz × lesion_nmt/*/lesion_in_nmt.nii.gz",
                "",
            ]
        ),
        encoding="utf-8",
    )
    print(f"输出: {out}")


def plot_fixed(out: Path, rows: list[dict], fixed_ses: str) -> None:
    sessions = sorted(
        {r["ses"] for r in rows if r["roi"].startswith("fixed_")},
        key=lambda s: int(s.replace("ses-", "")),
    )
    if not sessions:
        return
    w, h = 1000, 480
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    ft = font(15)
    ft2 = font(12)
    draw.text((24, 10), f"Lesion-ROI DTI (fixed {fixed_ses} on NMT)", fill=(0, 0, 0), font=ft)

    panels = [("FA", (31, 119, 180), 0), ("MD", (214, 39, 40), 1)]
    for metric, col, pi in panels:
        x0 = 60 + pi * 480
        y0, x1, y1 = 50, x0 + 420, 420
        draw.rectangle([x0, y0, x1, y1], outline=(180, 180, 180))
        pts_v = []
        for ses in sessions:
            hit = next(
                (r for r in rows if r["ses"] == ses and r["roi"].startswith("fixed_") and r["metric"] == metric),
                None,
            )
            if hit and hit["nzmean"] != "":
                pts_v.append(float(hit["nzmean"]))
            else:
                pts_v.append(float("nan"))
        finite = [v for v in pts_v if np.isfinite(v)]
        if not finite:
            continue
        ymin, ymax = min(finite), max(finite)
        pad = (ymax - ymin) * 0.15 + 1e-9
        ymin, ymax = ymin - pad, ymax + pad
        pts = []
        for i, v in enumerate(pts_v):
            if not np.isfinite(v):
                continue
            px = x0 + (i / max(1, len(sessions) - 1)) * (x1 - x0)
            py = y1 - (v - ymin) / (ymax - ymin) * (y1 - y0)
            pts.append((px, py))
            draw.ellipse([px - 4, py - 4, px + 4, py + 4], fill=col)
            draw.text((px - 10, y1 + 8), sessions[i].replace("ses-", "s"), fill=(0, 0, 0), font=ft2)
        if len(pts) >= 2:
            draw.line(pts, fill=col, width=3)
        draw.text((x0 + 8, y0 + 8), metric, fill=col, font=ft)
        draw.text((x0 - 50, y0), f"{ymax:.4g}", fill=(80, 80, 80), font=ft2)
        draw.text((x0 - 50, y1 - 14), f"{ymin:.4g}", fill=(80, 80, 80), font=ft2)

    png = out / "lesion_dti_fixed_fa_md_trend.png"
    img.save(png)
    print(f"写图: {png}")


if __name__ == "__main__":
    main()
