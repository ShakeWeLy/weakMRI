#!/usr/bin/env python3
"""兴趣 D99 脑区完整分区 ReHo/fALFF/ALFF 纵向趋势 — 非病灶交集。

mask = D99_roi ∩ func_rsfc brain_mask（EPI 空间，整块脑区）
按功能分组出图（3 张）：motor / sensory / parietal
每张图 3 行子图：ReHo / fALFF / ALFF，组内各 ROI 一条曲线

输出（默认 {subj-root}/motor_roi_reho/）:
  motor_roi_reho_long.csv
  motor_roi_reho_{reho,falff,alff}_wide.csv
  motor_roi_reho_group_mean_long.csv
  figures/{motor,sensory,parietal}_group.png
  figures/{motor,sensory,parietal}_group_mean.png
"""
from __future__ import annotations

import argparse
import csv
from pathlib import Path

import nibabel as nib
import numpy as np

from d99_motor_roi_config import (
    PARTNER_GROUPS,
    REST_METRIC_FILES,
    REST_METRICS,
    REST_ROI_IDS,
    REST_ROIS,
)
from motor_roi_plot_common import plot_partner_group_figures, ses_num


def find_d99_nmt(subj: Path, ref_ses: str) -> Path:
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


def find_epi_d99(subj: Path, ses: str) -> Path | None:
    hits = sorted((subj / ses / "func_pp").glob(f"{subj.name}_epi_D99_atlas_in_NMT*.nii.gz"))
    return hits[0] if hits else None


def nz_stats(metric: np.ndarray, mask: np.ndarray) -> tuple[float, int]:
    m = mask & np.isfinite(metric)
    vals = metric[m]
    if vals.size == 0:
        return float("nan"), 0
    return float(vals.mean()), int(vals.size)


def load_d99_for_session(subj: Path, ses: str, d99_nmt: np.ndarray, ref_ses: str) -> np.ndarray:
    brain_p = subj / ses / "func_rsfc" / "brain_mask.nii.gz"
    brain = np.asanyarray(nib.load(str(brain_p)).dataobj)
    if brain.shape == d99_nmt.shape:
        return d99_nmt
    epi_p = find_epi_d99(subj, ses)
    if epi_p is None:
        raise SystemExit(f"{ses}: brain {brain.shape} != NMT D99 {d99_nmt.shape}，且无 EPI D99")
    d99_epi = np.asanyarray(nib.load(str(epi_p)).dataobj).astype(np.int32)
    if d99_epi.shape != brain.shape:
        raise SystemExit(f"{ses}: EPI D99 {d99_epi.shape} != brain {brain.shape}")
    return d99_epi


def extract_session(
    subj: Path,
    ses: str,
    d99_nmt: np.ndarray,
    ref_ses: str,
    roi_ids: dict[int, str],
    min_voxels: int,
) -> list[dict]:
    rsfc = subj / ses / "func_rsfc"
    brain_p = rsfc / "brain_mask.nii.gz"
    if not brain_p.is_file():
        print(f"[跳过] {ses} 无 brain_mask")
        return []

    brain = np.asanyarray(nib.load(str(brain_p)).dataobj) > 0
    d99 = load_d99_for_session(subj, ses, d99_nmt, ref_ses)

    rows: list[dict] = []
    for metric in REST_METRICS:
        mp = rsfc / REST_METRIC_FILES[metric]
        if not mp.is_file():
            print(f"[跳过] {ses} 无 {mp.name}")
            continue
        data = np.asanyarray(nib.load(str(mp)).dataobj, dtype=np.float64)
        if data.shape != d99.shape:
            print(f"[警告] {ses} {metric} shape {data.shape} != D99 {d99.shape}")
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
    long_p = out / "motor_roi_reho_long.csv"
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
    for metric in REST_METRICS:
        wide_p = out / f"motor_roi_reho_{metric.lower()}_wide.csv"
        with wide_p.open("w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow(["ses", *REST_ROIS, *[f"nvox_{r}" for r in REST_ROIS]])
            for ses in sessions:
                vals, nvoxs = [], []
                for roi in REST_ROIS:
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

    mean_p = out / "motor_roi_reho_group_mean_long.csv"
    with mean_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["ses", "ses_num", "partner_group", "metric", "group_mean", "n_rois"])
        for ses in sessions:
            sn = ses_num(ses)
            for gname, rois in PARTNER_GROUPS:
                for metric in REST_METRICS:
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


def main() -> None:
    ap = argparse.ArgumentParser(description="兴趣 D99 脑区 ReHo/fALFF/ALFF 纵向（按功能分组）")
    ap.add_argument("--subj-root", required=True)
    ap.add_argument(
        "--sessions",
        nargs="+",
        default=["ses-01", "ses-02", "ses-03", "ses-04", "ses-05", "ses-06", "ses-09"],
    )
    ap.add_argument("--ref-session", default="ses-09")
    ap.add_argument("--out", default="")
    ap.add_argument("--min-voxels", type=int, default=3)
    args = ap.parse_args()

    subj = Path(args.subj_root)
    out = Path(args.out) if args.out else subj / "motor_roi_reho"
    out.mkdir(parents=True, exist_ok=True)
    sessions = sorted(set(args.sessions), key=ses_num)

    d99_path = find_d99_nmt(subj, args.ref_session)
    d99_nmt = np.asanyarray(nib.load(str(d99_path)).dataobj).astype(np.int32)
    print(f"D99 NMT ref: {d99_path} shape={d99_nmt.shape}")

    all_rows: list[dict] = []
    missing: list[str] = []
    for ses in sessions:
        rows = extract_session(subj, ses, d99_nmt, args.ref_session, REST_ROI_IDS, args.min_voxels)
        if rows:
            all_rows.extend(rows)
            print(f"OK {ses}: {len(rows)} rows")
        else:
            missing.append(ses)

    if not all_rows:
        raise SystemExit(f"无可用 ReHo/fALFF 数据；缺失 session: {missing}")

    write_tables(out, all_rows)
    plot_partner_group_figures(
        out / "figures",
        subj.name,
        all_rows,
        sessions,
        REST_METRICS,
        None,
        "ReHo / fALFF / ALFF",
        "mask = D99 ROI ∩ EPI brain mask (full region, not lesion overlap)",
    )

    from motor_roi_output_readmes import write_motor_roi_reho_readmes

    write_motor_roi_reho_readmes(out, len(REST_ROIS), args.min_voxels)
    print(f"输出: {out}")


if __name__ == "__main__":
    main()
