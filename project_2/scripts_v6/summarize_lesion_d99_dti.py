#!/usr/bin/env python3
"""病灶 mask ∩ D99 兴趣区 × NMT DTI（FA/MD/RD）跨 session。

两种 lesion：
  1) own   : 各 ses 自己的 lesion ∩ D99_roi
  2) fixed : 固定 ses 的 lesion ∩ D99_roi，叠到所有 ses 的 DTI（纵向可比）

与 dti_d99_trend（整块图谱区）、dti_lesion_trend（整块病灶）并列。
"""
from __future__ import annotations

import argparse
import csv
from pathlib import Path

import nibabel as nib
import numpy as np
from PIL import Image, ImageDraw, ImageFont

D99_ROIS: dict[int, str] = {
    108: "PrCO",
    129: "F5_(6Va/6Vb)",
    63: "SII",
    7: "Ia",
    24: "Ig",
    87: "Id",
    62: "Iam",
    81: "Ial",
    128: "Iai",
    119: "Iapm",
    218: "Iapl",
}
INSULA_IDS = (7, 24, 87, 62, 81, 128, 119, 218)
ROI_ORDER = ["PrCO", "F5_(6Va/6Vb)", "SII", "Insula_union"]
METRIC_ORDER = ["FA", "MD", "RD"]
COLORS = {
    "PrCO": (31, 119, 180),
    "F5_(6Va/6Vb)": (255, 127, 14),
    "SII": (44, 160, 44),
    "Insula_union": (214, 39, 40),
}


def _font(size: int = 14):
    for name in ("arial.ttf", r"C:\Windows\Fonts\arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def load_bin(path: Path) -> np.ndarray:
    return np.asanyarray(nib.load(str(path)).dataobj) > 0


def nz_stats(metric: np.ndarray, mask: np.ndarray) -> tuple[float, int]:
    m = mask & np.isfinite(metric)
    vals = metric[m]
    if vals.size == 0:
        return float("nan"), 0
    return float(vals.mean()), int(vals.size)


def roi_masks(d99: np.ndarray) -> dict[str, np.ndarray]:
    out: dict[str, np.ndarray] = {}
    for rid, name in D99_ROIS.items():
        out[name] = d99 == rid
    out["Insula_union"] = np.isin(d99, INSULA_IDS)
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--subj-root", required=True)
    ap.add_argument("--lesion-root", required=True)
    ap.add_argument("--sessions", nargs="+", required=True)
    ap.add_argument("--fixed-ses", default="ses-05")
    ap.add_argument("--d99", default="", help="默认 lesion-root/D99_in_NMT.nii.gz")
    ap.add_argument("--out", default="")
    ap.add_argument("--min-voxels", type=int, default=5, help="低于此体素数的均值记为缺失")
    args = ap.parse_args()

    subj = Path(args.subj_root)
    les_root = Path(args.lesion_root)
    out = Path(args.out) if args.out else les_root / "dti_lesion_d99_trend"
    out.mkdir(parents=True, exist_ok=True)

    d99_path = Path(args.d99) if args.d99 else les_root / "D99_in_NMT.nii.gz"
    if not d99_path.is_file():
        raise SystemExit(f"缺少 D99: {d99_path}")
    d99 = np.asanyarray(nib.load(str(d99_path)).dataobj).astype(np.int32)
    rois = roi_masks(d99)
    print(f"D99: {d99_path} shape={d99.shape}")

    fixed_p = les_root / args.fixed_ses / "lesion_in_nmt.nii.gz"
    if not fixed_p.is_file():
        raise SystemExit(f"缺少固定 mask: {fixed_p}")
    fixed_les = load_bin(fixed_p)
    if fixed_les.shape != d99.shape:
        raise SystemExit(f"fixed lesion {fixed_les.shape} != D99 {d99.shape}")
    print(f"fixed lesion {args.fixed_ses}: nvox={int(fixed_les.sum())}")
    for name in ROI_ORDER:
        print(f"  fixed∩{name}: {int((fixed_les & rois[name]).sum())} vox")

    rows: list[dict] = []
    for ses in args.sessions:
        qc = subj / ses / "dwi" / "align_aw"
        brain_p = qc / "dwi_mask_in_nmt_bin.nii.gz"
        if not brain_p.is_file():
            print(f"[跳过] {ses} 无 brain mask")
            continue
        brain = load_bin(brain_p)
        if brain.shape != d99.shape:
            print(f"[跳过] {ses} brain shape {brain.shape}")
            continue

        own_p = les_root / ses / "lesion_in_nmt.nii.gz"
        own_les = load_bin(own_p) if own_p.is_file() else None
        if own_les is not None and own_les.shape != d99.shape:
            print(f"[警告] {ses} own lesion shape 不一致，跳过 own")
            own_les = None

        for metric in ("fa", "md", "rd"):
            mp = qc / f"dti_{metric}_in_nmt.nii.gz"
            if not mp.is_file():
                print(f"[跳过] {ses} 无 {mp.name}")
                continue
            data = np.asanyarray(nib.load(str(mp)).dataobj, dtype=np.float64)
            if data.shape != d99.shape:
                print(f"[警告] {ses} {metric} shape 不一致")
                continue

            for rname, rmask in rois.items():
                # fixed ∩ D99
                mean_f, nv_f = nz_stats(data, fixed_les & rmask & brain)
                if nv_f < args.min_voxels:
                    mean_f, nv_f = float("nan"), nv_f
                rows.append(
                    {
                        "ses": ses,
                        "ses_num": int(ses.replace("ses-", "")),
                        "lesion_mode": f"fixed_{args.fixed_ses}",
                        "roi_name": rname,
                        "metric": metric.upper(),
                        "nzmean": mean_f,
                        "nzvoxels": nv_f,
                    }
                )
                # own ∩ D99
                if own_les is not None:
                    mean_o, nv_o = nz_stats(data, own_les & rmask & brain)
                    if nv_o < args.min_voxels:
                        mean_o, nv_o = float("nan"), nv_o
                    rows.append(
                        {
                            "ses": ses,
                            "ses_num": int(ses.replace("ses-", "")),
                            "lesion_mode": "own_lesion",
                            "roi_name": rname,
                            "metric": metric.upper(),
                            "nzmean": mean_o,
                            "nzvoxels": nv_o,
                        }
                    )

    if not rows:
        raise SystemExit("无可用行")

    write_tables(out, rows, args.fixed_ses)
    plot_fixed(out, rows, args.fixed_ses, subj.name if hasattr(subj, "name") else "subj")

    note = out / "README.txt"
    note.write_text(
        "\n".join(
            [
                "病灶 ∩ D99 兴趣区 DTI（NMT）",
                f"fixed = {args.fixed_ses} lesion ∩ D99_roi（同一交集测所有 session）",
                "own_lesion = 各 session 病灶 ∩ D99_roi（体积随病灶变；纵向慎用）",
                f"min_voxels={args.min_voxels}：交集体素数不足则 nzmean 为空",
                "主图 ROI: PrCO / F5 / SII / Insula_union；长表含岛叶子区",
                "",
            ]
        ),
        encoding="utf-8",
    )
    print(f"输出: {out}")


def write_tables(out: Path, rows: list[dict], fixed_ses: str) -> None:
    long_p = out / "lesion_d99_dti_long.csv"
    fields = ["ses", "ses_num", "lesion_mode", "roi_name", "metric", "nzmean", "nzvoxels"]
    with long_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for r in sorted(
            rows, key=lambda x: (x["lesion_mode"], x["metric"], x["roi_name"], x["ses_num"])
        ):
            w.writerow(
                {
                    **r,
                    "nzmean": "" if not np.isfinite(r["nzmean"]) else round(float(r["nzmean"]), 8),
                }
            )
    print(f"写表: {long_p}")

    sessions = sorted({r["ses"] for r in rows}, key=lambda s: int(s.replace("ses-", "")))
    for mode in sorted({r["lesion_mode"] for r in rows}):
        tag = "fixed" if mode.startswith("fixed_") else "own"
        for metric in METRIC_ORDER:
            wide = out / f"lesion_d99_dti_{tag}_{metric.lower()}_wide.csv"
            with wide.open("w", newline="", encoding="utf-8") as f:
                w = csv.writer(f)
                w.writerow(["ses", *ROI_ORDER, *[f"nvox_{r}" for r in ROI_ORDER]])
                for ses in sessions:
                    vals, nvoxs = [], []
                    for roi in ROI_ORDER:
                        hit = next(
                            (
                                r
                                for r in rows
                                if r["ses"] == ses
                                and r["lesion_mode"] == mode
                                and r["roi_name"] == roi
                                and r["metric"] == metric
                            ),
                            None,
                        )
                        if hit and np.isfinite(hit["nzmean"]):
                            vals.append(f"{hit['nzmean']:.6g}")
                        else:
                            vals.append("")
                        nvoxs.append(hit["nzvoxels"] if hit else 0)
                    w.writerow([ses, *vals, *nvoxs])
            print(f"写表: {wide}")

    # delta vs ses-01（仅 fixed，主 ROI）
    delta_p = out / f"lesion_d99_dti_fixed_{fixed_ses}_delta_vs_ses01.csv"
    mode = f"fixed_{fixed_ses}"
    with delta_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["metric", "roi_name", "ses", "value", "value_ses01", "delta", "nzvoxels"])
        for metric in METRIC_ORDER:
            for roi in ROI_ORDER:
                base = next(
                    (
                        r
                        for r in rows
                        if r["ses"] == "ses-01"
                        and r["lesion_mode"] == mode
                        and r["roi_name"] == roi
                        and r["metric"] == metric
                        and np.isfinite(r["nzmean"])
                    ),
                    None,
                )
                if not base:
                    continue
                b = float(base["nzmean"])
                for r in rows:
                    if (
                        r["lesion_mode"] == mode
                        and r["roi_name"] == roi
                        and r["metric"] == metric
                        and r["ses"] != "ses-01"
                        and np.isfinite(r["nzmean"])
                    ):
                        v = float(r["nzmean"])
                        w.writerow(
                            [
                                metric,
                                roi,
                                r["ses"],
                                round(v, 8),
                                round(b, 8),
                                round(v - b, 8),
                                r["nzvoxels"],
                            ]
                        )
    print(f"写表: {delta_p}")


def plot_fixed(out: Path, rows: list[dict], fixed_ses: str, subj: str) -> None:
    mode = f"fixed_{fixed_ses}"
    sub = [r for r in rows if r["lesion_mode"] == mode and r["roi_name"] in ROI_ORDER]
    sessions = sorted({r["ses"] for r in sub}, key=lambda s: int(s.replace("ses-", "")))
    ses_nums = [int(s.replace("ses-", "")) for s in sessions]
    if not sessions:
        return

    w, h = 1100, 1000
    margin_l, margin_r, margin_t, margin_b = 80, 40, 60, 50
    panel_h = (h - margin_t - margin_b) // 3
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(14)
    font_t = _font(17)
    draw.text(
        (margin_l, 14),
        f"{subj}  lesion∩D99 (fixed {fixed_ses})  DTI",
        fill=(0, 0, 0),
        font=font_t,
    )

    for i, metric in enumerate(METRIC_ORDER):
        y0 = margin_t + i * panel_h
        y1 = y0 + panel_h - 30
        x0, x1 = margin_l, w - margin_r
        draw.rectangle([x0, y0, x1, y1], outline=(180, 180, 180))
        draw.text((x0 + 8, y0 + 4), metric, fill=(0, 0, 0), font=font)

        panel = [r for r in sub if r["metric"] == metric and np.isfinite(r["nzmean"])]
        if not panel:
            continue
        ys = [r["nzmean"] for r in panel]
        ymin, ymax = min(ys), max(ys)
        pad = (ymax - ymin) * 0.08 if ymax > ymin else abs(ymax) * 0.05 + 1e-6
        ymin, ymax = ymin - pad, ymax + pad

        def sx(sn: int) -> float:
            if len(ses_nums) == 1:
                return (x0 + x1) / 2
            return x0 + (sn - ses_nums[0]) / (ses_nums[-1] - ses_nums[0]) * (x1 - x0)

        def sy(v: float) -> float:
            return y1 - (v - ymin) / (ymax - ymin) * (y1 - y0)

        for g in range(5):
            yy = y0 + g * (y1 - y0) / 4
            draw.line([(x0, yy), (x1, yy)], fill=(235, 235, 235))

        for roi in ROI_ORDER:
            pts = sorted(
                [
                    (r["ses_num"], r["nzmean"])
                    for r in panel
                    if r["roi_name"] == roi and np.isfinite(r["nzmean"])
                ],
                key=lambda t: t[0],
            )
            if not pts:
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

    lx, ly = margin_l, h - 28
    for roi in ROI_ORDER:
        draw.rectangle([lx, ly, lx + 14, ly + 14], fill=COLORS[roi])
        label = "F5" if roi.startswith("F5") else roi
        draw.text((lx + 18, ly - 2), label, fill=(0, 0, 0), font=font)
        lx += 160

    png = out / "lesion_d99_dti_fixed_fa_md_rd_trend.png"
    img.save(png)
    print(f"写图: {png}")


if __name__ == "__main__":
    main()
