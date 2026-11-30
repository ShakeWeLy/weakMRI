#!/usr/bin/env python3
"""ReHo / fALFF 分析共用：路径、D99 ROI、统计与绘图工具。"""
from __future__ import annotations

import csv
import re
from pathlib import Path

import numpy as np

# 与 plot_d99_dti_trend / compare_prco_edges 一致的兴趣区
D99_ROIS: dict[int, str] = {
    61: "F1_(4)",
    108: "PrCO",
    129: "F5_(6Va/6Vb)",
    146: "F4",
    153: "F2_(6DR/6DC)",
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
ROI_ORDER = ["PrCO", "F1_(4)", "F2_(6DR/6DC)", "F4", "F5_(6Va/6Vb)", "SII", "Insula_union"]
METRIC_ORDER = ["ReHo", "fALFF", "ALFF"]
METRIC_FILES = {"ReHo": "reho.nii.gz", "fALFF": "falff.nii.gz", "ALFF": "alff.nii.gz"}

COLORS = {
    "PrCO": (31, 119, 180),
    "F5_(6Va/6Vb)": (255, 127, 14),
    "SII": (44, 160, 44),
    "Insula_union": (214, 39, 40),
}
METRIC_COLORS = {"ReHo": (31, 119, 180), "fALFF": (214, 39, 40), "ALFF": (44, 160, 44)}


def ses_num(ses: str) -> int:
    return int(ses.replace("ses-", ""))


def parse_labeltable(path: Path) -> dict[int, str]:
    names: dict[int, str] = {}
    if not path.is_file():
        return names
    text = path.read_text(encoding="utf-8", errors="replace")
    for m in re.finditer(r'"(\d+)"\s+"([^"]+)"', text):
        names[int(m.group(1))] = m.group(2).replace("&apos;", "'")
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
    raise FileNotFoundError(f"找不到 D99 NMT 图谱（试过 lesion_nmt 与 {ref_ses} AW）")


def find_epi_d99(root: Path, subj: str, ses: str) -> Path | None:
    pp = root / ses / "func_pp"
    hits = sorted(pp.glob(f"{subj}_epi_D99_atlas_in_NMT*.nii.gz"))
    if hits:
        return hits[0]
    return None


def rsfc_ses_dir(root: Path, ses: str) -> Path:
    return root / ses / "func_rsfc"


def out_summary_dir(root: Path) -> Path:
    return root / "reho_falff"


def nz_stats(metric: np.ndarray, mask: np.ndarray) -> tuple[float, float, float, int]:
    m = mask & np.isfinite(metric)
    vals = metric[m]
    if vals.size == 0:
        return float("nan"), float("nan"), float("nan"), 0
    return float(vals.mean()), float(np.median(vals)), float(vals.std(ddof=1) if vals.size > 1 else 0.0), int(vals.size)


def load_brain_mask(root: Path, ses: str) -> Path:
    p = rsfc_ses_dir(root, ses) / "brain_mask.nii.gz"
    if p.is_file():
        return p
    raise FileNotFoundError(f"缺少 brain mask: {p}")


def write_csv(path: Path, rows: list[dict], fields: list[str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
        w.writeheader()
        for r in rows:
            w.writerow(r)


def roi_label(name: str) -> str:
    if name.startswith("F5"):
        return "F5"
    if name == "Insula_union":
        return "Insula"
    return name
