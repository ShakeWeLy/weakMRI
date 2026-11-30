#!/usr/bin/env python3
"""从 ReHo/fALFF/ALFF 体素图提取 D99 ROI 统计（兴趣区 + 全图谱）。

输入：各 ses/func_rsfc/{reho,falff,alff}.nii.gz + D99 atlas
输出：{subj}/reho_falff/ 下长表/宽表 CSV
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import nibabel as nib
import numpy as np

from resting_0200_common import (
    D99_ROIS,
    INSULA_IDS,
    METRIC_FILES,
    METRIC_ORDER,
    ROI_ORDER,
    find_d99,
    find_epi_d99,
    load_brain_mask,
    nz_stats,
    out_summary_dir,
    rsfc_ses_dir,
    ses_num,
    write_csv,
)


def load_metric(root: Path, ses: str, metric: str) -> np.ndarray:
    p = rsfc_ses_dir(root, ses) / METRIC_FILES[metric]
    if not p.is_file():
        raise FileNotFoundError(p)
    return np.asanyarray(nib.load(str(p)).dataobj, dtype=np.float64)


def extract_session(
    root: Path,
    subj: str,
    ses: str,
    d99: np.ndarray,
    brain: np.ndarray,
    all_d99_ids: dict[int, str],
    interest_only: bool,
) -> list[dict]:
    rows: list[dict] = []
    for metric in METRIC_ORDER:
        data = load_metric(root, ses, metric)
        if data.shape != d99.shape:
            raise SystemExit(f"{ses} {metric}: shape {data.shape} != D99 {d99.shape}")

        roi_map = D99_ROIS if interest_only else all_d99_ids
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


def build_all_d99_ids(d99: np.ndarray, labeltable: dict[int, str]) -> dict[int, str]:
    ids = sorted(int(x) for x in np.unique(d99) if x > 0)
    out: dict[int, str] = {}
    for i in ids:
        out[i] = labeltable.get(i, f"D99_{i}")
    return out


def write_summary_tables(out_dir: Path, rows: list[dict]) -> None:
    fields = [
        "subj",
        "ses",
        "ses_num",
        "metric",
        "roi_id",
        "roi_name",
        "nzmean",
        "nzmedian",
        "nzstd",
        "nzvoxels",
        "scope",
    ]
    interest = [r for r in rows if r["scope"] == "interest"]
    write_csv(out_dir / "reho_falff_d99_interest_long.csv", interest, fields)

    sessions = sorted({r["ses"] for r in interest}, key=ses_num)
    for metric in METRIC_ORDER:
        wide_p = out_dir / f"reho_falff_{metric.lower()}_interest_wide.csv"
        with wide_p.open("w", newline="", encoding="utf-8") as f:
            import csv

            w = csv.writer(f)
            w.writerow(["ses", *ROI_ORDER])
            for ses in sessions:
                vals = []
                for roi in ROI_ORDER:
                    hit = [
                        r["nzmean"]
                        for r in interest
                        if r["ses"] == ses and r["metric"] == metric and r["roi_name"] == roi
                    ]
                    vals.append(f"{hit[0]:.6g}" if hit and np.isfinite(hit[0]) else "")
                w.writerow([ses, *vals])
        print(f"写表: {wide_p}")

    # delta vs ses-01
    delta_p = out_dir / "reho_falff_interest_delta_vs_ses01.csv"
    with delta_p.open("w", newline="", encoding="utf-8") as f:
        import csv

        w = csv.writer(f)
        w.writerow(["metric", "roi_name", "ses", "nzmean", "nzmean_ses01", "delta", "pct_change"])
        for metric in METRIC_ORDER:
            for roi in ROI_ORDER:
                base = next(
                    (
                        r
                        for r in interest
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
                for r in interest:
                    if (
                        r["metric"] == metric
                        and r["roi_name"] == roi
                        and r["ses"] != "ses-01"
                        and np.isfinite(r["nzmean"])
                    ):
                        v = float(r["nzmean"])
                        pct = (v - b) / b * 100.0 if b != 0 else float("nan")
                        w.writerow(
                            [
                                metric,
                                roi,
                                r["ses"],
                                round(v, 8),
                                round(b, 8),
                                round(v - b, 8),
                                round(pct, 4) if np.isfinite(pct) else "",
                            ]
                        )
    print(f"写表: {delta_p}")

    all_rows = [r for r in rows if r["scope"] == "all_d99"]
    if all_rows:
        write_csv(out_dir / "reho_falff_d99_all_long.csv", all_rows, fields)
        print(f"写表: {out_dir / 'reho_falff_d99_all_long.csv'}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--subj", required=True)
    ap.add_argument("--out-host", required=True)
    ap.add_argument("--sessions", nargs="+", required=True)
    ap.add_argument("--ref-ses", default="ses-09")
    ap.add_argument("--all-d99", action="store_true", help="同时输出全部 D99 分区")
    args = ap.parse_args()

    root = Path(args.out_host) / args.subj
    out_dir = out_summary_dir(root)
    out_dir.mkdir(parents=True, exist_ok=True)

    d99_path = find_d99(root, args.subj, args.ref_ses)
    d99 = np.asanyarray(nib.load(str(d99_path)).dataobj).astype(np.int32)
    print(f"D99: {d99_path} shape={d99.shape}")

    from resting_0200_common import parse_labeltable

    labeltable = parse_labeltable(root / "lesion_nmt" / "d99_labeltable.txt")
    all_d99_ids = build_all_d99_ids(d99, labeltable)

    all_rows: list[dict] = []
    missing: list[str] = []
    for ses in args.sessions:
        try:
            brain = np.asanyarray(nib.load(str(load_brain_mask(root, ses))).dataobj) > 0
        except FileNotFoundError:
            missing.append(ses)
            print(f"[跳过] {ses} 无 func_rsfc/brain_mask")
            continue
        if brain.shape != d99.shape:
            epi_d99 = find_epi_d99(root, args.subj, ses)
            if epi_d99:
                d99_ses = np.asanyarray(nib.load(str(epi_d99)).dataobj).astype(np.int32)
                if d99_ses.shape == brain.shape:
                    d99_use = d99_ses
                else:
                    raise SystemExit(f"{ses}: brain {brain.shape} != D99 {d99.shape}")
            else:
                raise SystemExit(f"{ses}: brain {brain.shape} != D99 {d99.shape}")
        else:
            d99_use = d99

        try:
            rows_i = extract_session(root, args.subj, ses, d99_use, brain, all_d99_ids, True)
            if args.all_d99:
                rows_i.extend(
                    extract_session(root, args.subj, ses, d99_use, brain, all_d99_ids, False)
                )
            per_ses = out_dir / ses
            per_ses.mkdir(parents=True, exist_ok=True)
            write_csv(
                per_ses / "stats_d99_interest.csv",
                [r for r in rows_i if r["scope"] == "interest"],
                [
                    "subj",
                    "ses",
                    "ses_num",
                    "metric",
                    "roi_id",
                    "roi_name",
                    "nzmean",
                    "nzmedian",
                    "nzstd",
                    "nzvoxels",
                    "scope",
                ],
            )
            all_rows.extend(rows_i)
            print(f"OK {ses}: {len(rows_i)} rows")
        except FileNotFoundError as e:
            missing.append(ses)
            print(f"[跳过] {ses}: {e}")

    if not all_rows:
        raise SystemExit(f"没有可用数据；缺失: {missing}")
    if missing:
        print(f"警告: 缺少 session: {', '.join(missing)}")

    write_summary_tables(out_dir, all_rows)
    (out_dir / "README.txt").write_text(
        "\n".join(
            [
                "ReHo / fALFF / ALFF × D99 兴趣区汇总",
                f"D99 参考: {d99_path}",
                "兴趣 ROI: PrCO, F5, SII, Insula_union + 8 岛叶子区（长表）",
                "输入: {ses}/func_rsfc/{reho,falff,alff}.nii.gz",
                "",
            ]
        ),
        encoding="utf-8",
    )
    print(f"输出: {out_dir}")


if __name__ == "__main__":
    main()
