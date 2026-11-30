#!/usr/bin/env python3
"""各 session NMT 空间 DTI × D99 兴趣区：CSV + FA/MD/RD 折线（对标 plot_charm_dti_trend）。

默认兴趣区：PrCO / F5 / SII / 岛叶子区；另写 Insula_union（8 子区并集）。
不重跑配准；要求已有 align_aw/dti_{fa,md,rd}_in_nmt.nii.gz。
"""
from __future__ import annotations

import argparse
import csv
import re
from pathlib import Path

import nibabel as nib
import numpy as np
from PIL import Image, ImageDraw, ImageFont

# D99 interest（与 summarize_lesion_d99 / compare_prco_edges 一致）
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
# 主图 ROI（含并集）
ROI_ORDER = ["PrCO", "F5_(6Va/6Vb)", "SII", "Insula_union"]
METRIC_ORDER = ["FA", "MD", "RD"]
COLORS = {
    "PrCO": (31, 119, 180),
    "F5_(6Va/6Vb)": (255, 127, 14),
    "SII": (44, 160, 44),
    "Insula_union": (214, 39, 40),
}


def _font(size: int = 14):
    for name in ("arial.ttf", "DejaVuSans.ttf", r"C:\Windows\Fonts\arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def parse_labeltable(path: Path) -> dict[int, str]:
    names: dict[int, str] = {}
    if not path.is_file():
        return names
    text = path.read_text(encoding="utf-8", errors="replace")
    for m in re.finditer(r'"(\d+)"\s+"([^"]+)"', text):
        names[int(m.group(1))] = m.group(2).replace("&apos;", "'")
    return names


def load_d99_names(root: Path) -> dict[int, str]:
    names = parse_labeltable(root / "lesion_nmt" / "d99_labeltable.txt")
    if names:
        return names
    tsv = root / "lesion_nmt" / "d99_labels.tsv"
    if tsv.is_file():
        for ln in tsv.read_text(encoding="utf-8").splitlines():
            parts = ln.split("\t")
            if len(parts) >= 2 and parts[0].isdigit():
                names[int(parts[0])] = parts[1]
    return names


def find_d99(root: Path, subj: str, ref_ses: str) -> Path:
    cands = [
        root / "lesion_nmt" / "D99_in_NMT.nii.gz",
        root / ref_ses / "anat_aw" / f"{subj}_aw" / "D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz",
    ]
    aw = root / ref_ses / "anat_aw" / f"{subj}_aw"
    if aw.is_dir():
        cands.extend(sorted(aw.glob("D99*NMT*.nii.gz")))
    for p in cands:
        if p.is_file():
            return p
    raise SystemExit(f"找不到 D99 NMT 图谱（试过 lesion_nmt 与 {ref_ses} AW）")


def nz_stats(metric: np.ndarray, mask: np.ndarray) -> tuple[float, int]:
    m = mask & np.isfinite(metric)
    vals = metric[m]
    if vals.size == 0:
        return float("nan"), 0
    return float(vals.mean()), int(vals.size)


def extract_session(
    root: Path,
    subj: str,
    ses: str,
    d99: np.ndarray,
    roi_ids: dict[int, str],
) -> list[dict]:
    qc = root / ses / "dwi" / "align_aw"
    brain_p = qc / "dwi_mask_in_nmt_bin.nii.gz"
    if not brain_p.is_file():
        return []
    brain = np.asanyarray(nib.load(str(brain_p)).dataobj) > 0
    if brain.shape != d99.shape:
        raise SystemExit(f"{ses}: brain {brain.shape} != D99 {d99.shape}")

    rows: list[dict] = []
    for metric in METRIC_ORDER:
        mp = qc / f"dti_{metric.lower()}_in_nmt.nii.gz"
        if not mp.is_file():
            continue
        data = np.asanyarray(nib.load(str(mp)).dataobj, dtype=np.float64)
        if data.shape != d99.shape:
            raise SystemExit(f"{ses}: {mp.name} {data.shape} != D99 {d99.shape}")

        for rid, rname in roi_ids.items():
            mean, nv = nz_stats(data, (d99 == rid) & brain)
            rows.append(
                {
                    "subj": subj,
                    "ses": ses,
                    "ses_num": int(ses.replace("ses-", "")),
                    "metric": metric,
                    "roi_id": rid,
                    "roi_name": rname,
                    "nzmean": mean,
                    "nzvoxels": nv,
                }
            )

        # Insula_union
        union = np.isin(d99, INSULA_IDS) & brain
        mean_u, nv_u = nz_stats(data, union)
        rows.append(
            {
                "subj": subj,
                "ses": ses,
                "ses_num": int(ses.replace("ses-", "")),
                "metric": metric,
                "roi_id": 0,
                "roi_name": "Insula_union",
                "nzmean": mean_u,
                "nzvoxels": nv_u,
            }
        )

    # 每 ses 一份 CSV（对标 stats_charm_l0_nmt.csv）
    if rows:
        out_csv = qc / "stats_d99_interest_nmt.csv"
        fields = ["subj", "ses", "metric", "roi_id", "roi_name", "nzmean", "nzvoxels"]
        with out_csv.open("w", newline="", encoding="utf-8") as f:
            w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
            w.writeheader()
            for r in rows:
                w.writerow(
                    {
                        **r,
                        "nzmean": "" if not np.isfinite(r["nzmean"]) else f"{r['nzmean']:.8g}",
                    }
                )
        print(f"写表: {out_csv}")
    return rows


def write_tables(out_dir: Path, rows: list[dict]) -> None:
    long_csv = out_dir / "d99_interest_fa_md_rd_long.csv"
    fields = ["subj", "ses", "ses_num", "metric", "roi_id", "roi_name", "nzmean", "nzvoxels"]
    with long_csv.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
        w.writeheader()
        for r in sorted(rows, key=lambda x: (x["metric"], x["roi_name"], x["ses_num"])):
            rr = dict(r)
            rr["nzmean"] = "" if not np.isfinite(r["nzmean"]) else round(float(r["nzmean"]), 8)
            w.writerow(rr)
    print(f"写表: {long_csv}")

    sessions = sorted({r["ses"] for r in rows}, key=lambda s: int(s.replace("ses-", "")))
    for metric in METRIC_ORDER:
        wide_path = out_dir / f"d99_interest_{metric.lower()}_wide.csv"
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
                    if hit and np.isfinite(hit[0]):
                        vals.append(f"{hit[0]:.6g}")
                    else:
                        vals.append("")
                w.writerow([ses, *vals])
        print(f"写表: {wide_path}")

    # delta vs ses-01（主 ROI）
    delta_p = out_dir / "d99_interest_delta_vs_ses01.csv"
    with delta_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["metric", "roi_name", "ses", "value", "value_ses01", "delta"])
        for metric in METRIC_ORDER:
            for roi in ROI_ORDER:
                base = next(
                    (
                        r
                        for r in rows
                        if r["ses"] == "ses-01"
                        and r["metric"] == metric
                        and r["roi_name"] == roi
                        and np.isfinite(r["nzmean"])
                    ),
                    None,
                )
                if not base:
                    continue
                b = float(base["nzmean"])
                for r in rows:
                    if (
                        r["metric"] == metric
                        and r["roi_name"] == roi
                        and r["ses"] != "ses-01"
                        and np.isfinite(r["nzmean"])
                    ):
                        v = float(r["nzmean"])
                        w.writerow([metric, roi, r["ses"], round(v, 8), round(b, 8), round(v - b, 8)])
    print(f"写表: {delta_p}")


def plot_metric_panels(out_dir: Path, rows: list[dict], subj: str) -> None:
    ses_nums = sorted({r["ses_num"] for r in rows})
    w, h = 1100, 1000
    margin_l, margin_r, margin_t, margin_b = 80, 40, 60, 50
    panel_h = (h - margin_t - margin_b) // 3
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(14)
    font_t = _font(18)

    draw.text((margin_l, 16), f"{subj}  D99 interest (NMT)  DTI trends", fill=(0, 0, 0), font=font_t)

    for i, metric in enumerate(METRIC_ORDER):
        y0 = margin_t + i * panel_h
        y1 = y0 + panel_h - 30
        x0, x1 = margin_l, w - margin_r
        draw.rectangle([x0, y0, x1, y1], outline=(180, 180, 180))
        draw.text((x0 + 8, y0 + 4), metric, fill=(0, 0, 0), font=font)

        sub = [r for r in rows if r["metric"] == metric and r["roi_name"] in ROI_ORDER]
        ys = [r["nzmean"] for r in sub if np.isfinite(r["nzmean"])]
        if not ys:
            continue
        ymin, ymax = min(ys), max(ys)
        pad = (ymax - ymin) * 0.08 if ymax > ymin else (abs(ymax) * 0.05 + 1e-6)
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
                    for r in sub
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

    png = out_dir / "d99_interest_fa_md_rd_trend.png"
    img.save(png)
    print(f"写图: {png}")


def plot_by_region(out_dir: Path, rows: list[dict], subj: str) -> None:
    ses_nums = sorted({r["ses_num"] for r in rows})
    w, h = 1200, 900
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font = _font(13)
    font_t = _font(18)
    draw.text((40, 14), f"{subj}  D99 interest by region", fill=(0, 0, 0), font=font_t)

    panel_w, panel_h = (w - 80) // 2, (h - 80) // 2
    metric_colors = {"FA": (31, 119, 180), "MD": (148, 103, 189), "RD": (140, 86, 75)}

    for idx, roi in enumerate(ROI_ORDER):
        col, row = idx % 2, idx // 2
        x0 = 50 + col * panel_w
        y0 = 50 + row * panel_h
        x1, y1 = x0 + panel_w - 40, y0 + panel_h - 50
        draw.rectangle([x0, y0, x1, y1], outline=(180, 180, 180))
        title = "F5_(6Va/6Vb)" if roi.startswith("F5") else roi
        draw.text((x0 + 8, y0 + 4), title, fill=(0, 0, 0), font=font)

        sub = [r for r in rows if r["roi_name"] == roi]
        for metric in METRIC_ORDER:
            pts = sorted(
                [
                    (r["ses_num"], r["nzmean"])
                    for r in sub
                    if r["metric"] == metric and np.isfinite(r["nzmean"])
                ],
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

    png = out_dir / "d99_interest_by_region_trend.png"
    img.save(png)
    print(f"写图: {png}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--subj", required=True)
    ap.add_argument("--out-host", required=True)
    ap.add_argument("--sessions", nargs="+", required=True)
    ap.add_argument("--ref-ses", default="ses-09")
    ap.add_argument("--d99", default="", help="可选：指定 D99_in_NMT.nii.gz")
    args = ap.parse_args()

    root = Path(args.out_host) / args.subj
    out_dir = root / "dti_d99_trend"
    out_dir.mkdir(parents=True, exist_ok=True)

    d99_path = Path(args.d99) if args.d99 else find_d99(root, args.subj, args.ref_ses)
    d99 = np.asanyarray(nib.load(str(d99_path)).dataobj).astype(np.int32)
    print(f"D99: {d99_path} shape={d99.shape}")

    # 名称以内置兴趣表为准；labeltable 仅作核对
    _lt = load_d99_names(root)
    for rid, rname in D99_ROIS.items():
        if rid in _lt and _lt[rid] != rname:
            print(f"警告: id {rid} labeltable={_lt[rid]!r} vs 内置={rname!r}，用内置")

    all_rows: list[dict] = []
    missing: list[str] = []
    for ses in args.sessions:
        rows = extract_session(root, args.subj, ses, d99, D99_ROIS)
        if not rows:
            missing.append(ses)
            print(f"[跳过] {ses} 无 NMT DTI/mask")
            continue
        all_rows.extend(rows)

    if not all_rows:
        raise SystemExit(f"没有可用数据；缺失: {missing}")
    if missing:
        print(f"警告: 缺少 session: {', '.join(missing)}")

    write_tables(out_dir, all_rows)
    plot_metric_panels(out_dir, all_rows, args.subj)
    plot_by_region(out_dir, all_rows, args.subj)

    note = out_dir / "README.txt"
    note.write_text(
        "\n".join(
            [
                "D99 兴趣区 DTI 趋势（NMT）",
                f"图谱: {d99_path}",
                "主图 ROI: PrCO, F5_(6Va/6Vb), SII, Insula_union（Ia/Ig/Id/Iam/Ial/Iai/Iapm/Iapl 并集）",
                "长表含全部岛叶子区；每 ses 另写 align_aw/stats_d99_interest_nmt.csv",
                "输入: dwi/align_aw/dti_{fa,md,rd}_in_nmt.nii.gz + dwi_mask_in_nmt_bin",
                "",
            ]
        ),
        encoding="utf-8",
    )
    print(f"输出: {out_dir}")


if __name__ == "__main__":
    main()
