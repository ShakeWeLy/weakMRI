#!/usr/bin/env python3
"""DTI (FA/MD/AD/RD) × D99 分析共用。"""
from __future__ import annotations

import re
from pathlib import Path

import numpy as np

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
METRIC_ORDER = ["FA", "MD", "AD", "RD"]
METRIC_FILES = {m: f"dti_{m.lower()}_in_nmt.nii.gz" for m in METRIC_ORDER}

COLORS = {
    "PrCO": (31, 119, 180),
    "F5_(6Va/6Vb)": (255, 127, 14),
    "SII": (44, 160, 44),
    "Insula_union": (214, 39, 40),
}
METRIC_COLORS = {
    "FA": (31, 119, 180),
    "MD": (148, 103, 189),
    "AD": (214, 39, 40),
    "RD": (140, 86, 75),
}


def ses_num(ses: str) -> int:
    return int(ses.replace("ses-", ""))


def roi_label(name: str) -> str:
    if name.startswith("F5"):
        return "F5"
    if name == "Insula_union":
        return "Insula"
    return name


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
        for ln in tsv.read_text(encoding="utf-8").splitlines()[1:]:
            parts = ln.split("\t")
            if len(parts) >= 2 and parts[0].isdigit():
                names[int(parts[0])] = parts[1].replace("&apos;", "'")
    return names


def build_all_d99_ids(d99: np.ndarray, labeltable: dict[int, str]) -> dict[int, str]:
    return {
        int(i): labeltable.get(int(i), f"D99_{int(i)}")
        for i in np.unique(d99)
        if int(i) > 0
    }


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
    raise FileNotFoundError(f"找不到 D99 NMT 图谱")


def align_aw_dir(root: Path, ses: str) -> Path:
    return root / ses / "dwi" / "align_aw"


def out_summary_dir(root: Path) -> Path:
    return root / "dti_d99_paper"


def nz_stats(metric: np.ndarray, mask: np.ndarray) -> tuple[float, float, float, int]:
    m = mask & np.isfinite(metric)
    vals = metric[m]
    if vals.size == 0:
        return float("nan"), float("nan"), float("nan"), 0
    return (
        float(vals.mean()),
        float(np.median(vals)),
        float(vals.std(ddof=1) if vals.size > 1 else 0.0),
        int(vals.size),
    )
