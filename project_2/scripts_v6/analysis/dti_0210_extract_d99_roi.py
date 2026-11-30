#!/usr/bin/env python3
"""DTI FA/MD/AD/RD × D99：兴趣区 + 可选全部 ~197 分区。"""
from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

import nibabel as nib
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))

from dti_0200_common import (
    D99_ROIS,
    INSULA_IDS,
    METRIC_FILES,
    METRIC_ORDER,
    ROI_ORDER,
    align_aw_dir,
    build_all_d99_ids,
    find_d99,
    load_d99_names,
    nz_stats,
    out_summary_dir,
    ses_num,
)


def extract_session(
    root: Path,
    subj: str,
    ses: str,
    d99: np.ndarray,
    brain: np.ndarray,
    roi_ids: dict[int, str],
    interest_only: bool,
) -> list[dict]:
    rows: list[dict] = []
    for metric in METRIC_ORDER:
        mp = align_aw_dir(root, ses) / METRIC_FILES[metric]
        if not mp.is_file():
            print(f"[警告] {ses} 缺少 {mp.name}")
            continue
        data = np.asanyarray(nib.load(str(mp)).dataobj, dtype=np.float64)
        if data.shape != d99.shape:
            raise SystemExit(f"{ses}: {mp.name} {data.shape} != D99 {d99.shape}")

        roi_map = D99_ROIS if interest_only else roi_ids
        for rid, rname in roi_map.items():
            mean, med, std, nv = nz_stats(data, (d99 == rid) & brain)
            rows.append(
                {
                    "subj": subj,
                    "ses": ses,
                    "ses_num": ses_num(ses),
                    "metric": metric,
                    "roi_id": rid,
                    "roi_name": rname,
                    "nzmean": mean,
                    "nzmedian": med,
                    "nzstd": std,
                    "nzvoxels": nv,
                    "scope": "interest" if interest_only else "all_d99",
                }
            )

        if interest_only:
            mean_u, med_u, std_u, nv_u = nz_stats(data, np.isin(d99, INSULA_IDS) & brain)
            rows.append(
                {
                    "subj": subj,
                    "ses": ses,
                    "ses_num": ses_num(ses),
                    "metric": metric,
                    "roi_id": 0,
                    "roi_name": "Insula_union",
                    "nzmean": mean_u,
                    "nzmedian": med_u,
                    "nzstd": std_u,
                    "nzvoxels": nv_u,
                    "scope": "interest",
                }
            )
    return rows


def write_interest_tables(out_dir: Path, rows: list[dict]) -> None:
    interest = [r for r in rows if r["scope"] == "interest"]
    fields = [
        "subj", "ses", "ses_num", "metric", "roi_id", "roi_name",
        "nzmean", "nzmedian", "nzstd", "nzvoxels", "scope",
    ]
    long_csv = out_dir / "dti_d99_interest_long.csv"
    with long_csv.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
        w.writeheader()
        for r in sorted(interest, key=lambda x: (x["metric"], x["roi_name"], x["ses_num"])):
            rr = dict(r)
            for k in ("nzmean", "nzmedian", "nzstd"):
                rr[k] = "" if not np.isfinite(r[k]) else round(float(r[k]), 8)
            w.writerow(rr)
    print(f"写表: {long_csv}")

    sessions = sorted({r["ses"] for r in interest}, key=ses_num)
    for metric in METRIC_ORDER:
        wide_p = out_dir / f"dti_d99_{metric.lower()}_interest_wide.csv"
        with wide_p.open("w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow(["ses", *ROI_ORDER])
            for ses in sessions:
                vals = []
                for roi in ROI_ORDER:
                    hit = [
                        r["nzmean"] for r in interest
                        if r["ses"] == ses and r["metric"] == metric and r["roi_name"] == roi
                    ]
                    vals.append(f"{hit[0]:.6g}" if hit and np.isfinite(hit[0]) else "")
                w.writerow([ses, *vals])
        print(f"写表: {wide_p}")

    delta_p = out_dir / "dti_d99_interest_delta_vs_ses01.csv"
    with delta_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["metric", "roi_name", "ses", "nzmean", "nzmean_ses01", "delta", "pct_change"])
        for metric in METRIC_ORDER:
            for roi in ROI_ORDER:
                base = next(
                    (
                        r for r in interest
                        if r["ses"] == "ses-01" and r["metric"] == metric
                        and r["roi_name"] == roi and np.isfinite(r["nzmean"])
                    ),
                    None,
                )
                if not base:
                    continue
                b = float(base["nzmean"])
                for r in interest:
                    if (
                        r["metric"] == metric and r["roi_name"] == roi
                        and r["ses"] != "ses-01" and np.isfinite(r["nzmean"])
                    ):
                        v = float(r["nzmean"])
                        pct = (v - b) / b * 100.0 if b != 0 else float("nan")
                        w.writerow([
                            metric, roi, r["ses"], round(v, 8), round(b, 8),
                            round(v - b, 8), round(pct, 4) if np.isfinite(pct) else "",
                        ])
    print(f"写表: {delta_p}")


def write_all_d99_table(out_dir: Path, rows: list[dict]) -> None:
    all_rows = [r for r in rows if r["scope"] == "all_d99"]
    if not all_rows:
        return
    fields = [
        "subj", "ses", "ses_num", "metric", "roi_id", "roi_name",
        "nzmean", "nzmedian", "nzstd", "nzvoxels", "scope",
    ]
    path = out_dir / "dti_d99_all_long.csv"
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
        w.writeheader()
        for r in sorted(all_rows, key=lambda x: (x["metric"], x["roi_id"], x["ses_num"])):
            rr = dict(r)
            for k in ("nzmean", "nzmedian", "nzstd"):
                rr[k] = "" if not np.isfinite(r[k]) else round(float(r[k]), 8)
            w.writerow(rr)
    print(f"写表: {path} ({len(all_rows)} rows)")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--subj", required=True)
    ap.add_argument("--out-host", required=True)
    ap.add_argument("--sessions", nargs="+", required=True)
    ap.add_argument("--ref-ses", default="ses-09")
    ap.add_argument("--all-d99", action="store_true", help="同时输出全部 D99 分区（~197）")
    args = ap.parse_args()

    root = Path(args.out_host) / args.subj
    out_dir = out_summary_dir(root)
    out_dir.mkdir(parents=True, exist_ok=True)

    d99_path = find_d99(root, args.subj, args.ref_ses)
    d99 = np.asanyarray(nib.load(str(d99_path)).dataobj).astype(np.int32)
    print(f"D99: {d99_path} shape={d99.shape} n_labels={len(np.unique(d99[d99 > 0]))}")

    labeltable = load_d99_names(root)
    all_d99_ids = build_all_d99_ids(d99, labeltable)
    print(f"全图谱分区数: {len(all_d99_ids)}")

    all_rows: list[dict] = []
    missing: list[str] = []
    for ses in args.sessions:
        qc = align_aw_dir(root, ses)
        brain_p = qc / "dwi_mask_in_nmt_bin.nii.gz"
        if not brain_p.is_file():
            missing.append(ses)
            print(f"[跳过] {ses} 无 mask")
            continue
        brain = np.asanyarray(nib.load(str(brain_p)).dataobj) > 0
        if brain.shape != d99.shape:
            raise SystemExit(f"{ses}: brain {brain.shape} != D99 {d99.shape}")

        rows_i = extract_session(root, args.subj, ses, d99, brain, all_d99_ids, True)
        if args.all_d99:
            rows_i.extend(extract_session(root, args.subj, ses, d99, brain, all_d99_ids, False))

        if rows_i:
            per = qc / "stats_d99_interest_fa_md_ad_rd.csv"
            fields = [
                "subj", "ses", "metric", "roi_id", "roi_name",
                "nzmean", "nzmedian", "nzstd", "nzvoxels", "scope",
            ]
            with per.open("w", newline="", encoding="utf-8") as f:
                w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
                w.writeheader()
                for r in [x for x in rows_i if x["scope"] == "interest"]:
                    rr = dict(r)
                    for k in ("nzmean", "nzmedian", "nzstd"):
                        rr[k] = "" if not np.isfinite(r[k]) else f"{r[k]:.8g}"
                    w.writerow(rr)
            if args.all_d99:
                per_all = qc / "stats_d99_all_fa_md_ad_rd.csv"
                with per_all.open("w", newline="", encoding="utf-8") as f:
                    w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
                    w.writeheader()
                    for r in [x for x in rows_i if x["scope"] == "all_d99"]:
                        rr = dict(r)
                        for k in ("nzmean", "nzmedian", "nzstd"):
                            rr[k] = "" if not np.isfinite(r[k]) else f"{r[k]:.8g}"
                        w.writerow(rr)
                print(f"写表: {per_all}")
            all_rows.extend(rows_i)
            print(f"OK {ses}: {len(rows_i)} rows")
        else:
            missing.append(ses)

    if not all_rows:
        raise SystemExit(f"没有可用数据；缺失: {missing}")

    write_interest_tables(out_dir, all_rows)
    if args.all_d99:
        write_all_d99_table(out_dir, all_rows)

    note = [
        "DTI FA/MD/AD/RD × D99（NMT 0.5mm）",
        f"D99: {d99_path}",
        "兴趣区: PrCO/F5/SII/Insula_union + 8 岛叶子区（interest 长表）",
    ]
    if args.all_d99:
        note.append(f"全图谱: dti_d99_all_long.csv（{len(all_d99_ids)} 分区）")
    (out_dir / "README.txt").write_text("\n".join(note) + "\n", encoding="utf-8")
    print(f"输出: {out_dir}")


if __name__ == "__main__":
    main()
