#!/usr/bin/env python3
"""PPMI PD 7 人：NIfTI 入库 QC（表格 + 矢状面 PNG）。"""
from __future__ import annotations

import csv
import json
from datetime import datetime
from pathlib import Path

import matplotlib.pyplot as plt
import nibabel as nib
import numpy as np

import os

PROJ = Path(__file__).resolve().parents[1]
OUT_ROOT = Path(os.environ.get("OUT_ROOT", str(PROJ / "output" / "ppmi_pd_n7")))
QC_DIR = OUT_ROOT / "qc"
TSV = Path(os.environ.get("SUBJECTS_TSV", str(PROJ / "scripts" / "subjects_pd_n7.tsv")))


def load_subjects() -> list[str]:
    subs = []
    with open(TSV, newline="", encoding="utf-8") as f:
        for row in csv.DictReader(f, delimiter="\t"):
            subs.append(row["subject_id"].strip())
    return subs


def json_tr(p: Path) -> float | None:
    j = p.with_suffix("").with_suffix("")
    jp = Path(str(p).replace(".nii.gz", ".json"))
    if not jp.is_file():
        return None
    try:
        return float(json.load(open(jp, encoding="utf-8")).get("RepetitionTime"))
    except (TypeError, ValueError, json.JSONDecodeError):
        return None


def qc_subject(sid: str) -> dict:
    nifti = OUT_ROOT / sid / "nifti"
    rec: dict = {"subject_id": sid, "ok": True, "issues": []}

    def need(p: Path, name: str) -> bool:
        if p.is_file():
            return True
        rec["issues"].append(f"缺少 {name}")
        rec["ok"] = False
        return False

    t1p = nifti / f"sub-{sid}_T1w.nii.gz"
    boldp = nifti / f"sub-{sid}_task-rest_bold.nii.gz"
    dwip = nifti / f"sub-{sid}_dwi.nii.gz"
    bval = nifti / f"sub-{sid}_dwi.bval"
    bvec = nifti / f"sub-{sid}_dwi.bvec"

    if need(t1p, "T1w"):
        t1 = nib.load(str(t1p))
        rec["t1_shape"] = t1.shape
        rec["t1_vox_mm"] = [round(float(x), 3) for x in t1.header.get_zooms()[:3]]

    if need(boldp, "BOLD"):
        bold = nib.load(str(boldp))
        rec["bold_shape"] = bold.shape
        rec["bold_vox_mm"] = [round(float(x), 3) for x in bold.header.get_zooms()[:3]]
        rec["n_tr"] = bold.shape[3] if bold.ndim == 4 else None
        tr = json_tr(boldp)
        if tr is None:
            z = bold.header.get_zooms()
            tr = float(z[3]) if len(z) > 3 else None
        rec["tr_s"] = tr
        if rec["n_tr"] and rec["n_tr"] < 200:
            rec["issues"].append(f"BOLD TR 数偏少: {rec['n_tr']}")
        if tr and abs(tr - 2.5) > 0.05:
            rec["issues"].append(f"TR={tr}s（非常见 2.5s）")

    if need(dwip, "DWI"):
        dwi = nib.load(str(dwip))
        rec["dwi_shape"] = dwi.shape
        rec["dwi_vox_mm"] = [round(float(x), 3) for x in dwi.header.get_zooms()[:3]]
        rec["dwi_nvol"] = dwi.shape[3] if dwi.ndim == 4 else None
        if bval.is_file() and bvec.is_file():
            bv = np.loadtxt(str(bval))
            rec["b_unique"] = sorted({int(round(float(x))) for x in np.atleast_1d(bv).ravel()})
        else:
            rec["issues"].append("缺 dwi.bval/bvec")
            rec["ok"] = False

    pmri = OUT_ROOT / sid / "preproc_fmri"
    pdwi = OUT_ROOT / sid / "preproc_dwi"
    rec["has_errts"] = (pmri / "errts_mni_3mm.nii.gz").is_file()
    rec["has_fa"] = (pdwi / "fa.nii.gz").is_file()
    rec["has_fa_mni"] = (pdwi / "fa_to_fmri.nii.gz").is_file()
    if rec["has_errts"]:
        rec["errts_path"] = str(pmri / "errts_mni_3mm.nii.gz")
    mot = pmri / "motion.1D"
    if mot.is_file():
        motv = np.loadtxt(str(mot))
        rec["motion_max_mm"] = round(float(np.max(np.abs(motv))), 4)
        if rec["motion_max_mm"] > 2.0:
            rec["issues"].append(f"max motion >2mm: {rec['motion_max_mm']}")
    if not rec["has_errts"]:
        rec["issues"].append("no errts_mni_3mm (fMRI preproc)")
    if not rec["has_fa"]:
        rec["issues"].append("no fa.nii.gz (MRtrix)")
    if rec["has_fa"] and not rec["has_fa_mni"]:
        rec["issues"].append("no fa_to_fmri (register)")

    if rec["issues"]:
        rec["ok"] = rec.get("bold_shape") and rec.get("dwi_shape") and not any(
            i.startswith("缺少") for i in rec["issues"]
        )

    plot_panels(sid, t1p, boldp, dwip, rec)
    if rec.get("has_errts") or rec.get("has_fa_mni"):
        plot_preproc_panels(sid, rec)
    return rec


def plot_panels(sid: str, t1p: Path, boldp: Path, dwip: Path, rec: dict) -> None:
    QC_DIR.mkdir(parents=True, exist_ok=True)
    fig, axes = plt.subplots(1, 3, figsize=(12, 4))
    fig.suptitle(f"sub-{sid}  QC")

    def sagittal_mean(img_path: Path, ax, title: str) -> None:
        if not img_path.is_file():
            ax.text(0.5, 0.5, "N/A", ha="center", va="center")
            ax.set_title(title)
            ax.axis("off")
            return
        img = nib.as_closest_canonical(nib.load(str(img_path)))
        data = np.asarray(img.dataobj)
        if data.ndim == 4:
            data = data.mean(axis=-1)
        mid = data.shape[0] // 2
        sl = np.rot90(data[mid, :, :])
        vmin, vmax = np.percentile(sl, [1, 99])
        ax.imshow(sl, cmap="gray", aspect="equal", vmin=vmin, vmax=vmax)
        ax.set_title(title)
        ax.axis("off")

    sagittal_mean(t1p, axes[0], "T1 sagittal (RAS)")
    sagittal_mean(boldp, axes[1], "BOLD mean sagittal")
    if dwip.is_file():
        img = nib.as_closest_canonical(nib.load(str(dwip)))
        dwi = np.asarray(img.dataobj)
        bvp = dwip.parent / f"sub-{sid}_dwi.bval"
        if bvp.is_file():
            bv = np.loadtxt(str(bvp))
            b0_idx = np.where(np.atleast_1d(bv).ravel() < 50)[0]
            b0 = dwi[..., b0_idx].mean(axis=-1) if len(b0_idx) else dwi[..., 0]
            b0_note = f"b0×{len(b0_idx)}" if len(b0_idx) != 1 else "b0 vol0"
        else:
            b0 = dwi[..., 0]
            b0_note = "vol0"
        # DTI 矢状面常呈「圆盘」假象；QC 用轴位中层面更直观
        mid = b0.shape[2] // 2
        sl = np.rot90(b0[:, :, mid])
        vmin, vmax = np.percentile(sl, [2, 98])
        axes[2].imshow(sl, cmap="gray", aspect="equal", vmin=vmin, vmax=vmax)
        axes[2].set_title(f"DWI {b0_note} axial (#vol={dwi.shape[-1]})")
    else:
        axes[2].text(0.5, 0.5, "N/A", ha="center", va="center")
        axes[2].set_title("DWI")
    axes[2].axis("off")
    note = "; ".join(rec.get("issues", [])[:3]) or "nifti OK"
    if rec.get("motion_max_mm") is not None:
        note = f"maxMot={rec['motion_max_mm']}mm; " + note
    fig.text(0.5, 0.02, note, ha="center", fontsize=8)
    fig.tight_layout(rect=(0, 0.04, 1, 0.95))
    fig.savefig(QC_DIR / f"sub-{sid}_qc.png", dpi=120)
    plt.close(fig)


def _sagittal_slice(vol: np.ndarray, axis: int = 0) -> np.ndarray:
    mid = vol.shape[axis] // 2
    if axis == 0:
        return np.rot90(vol[mid, :, :])
    if axis == 1:
        return np.rot90(vol[:, mid, :])
    return np.rot90(vol[:, :, mid])


def plot_preproc_panels(sid: str, rec: dict) -> None:
    """预处理后：MNI 参考 + errts 时间标准差 + FA 叠加。"""
    pmri = OUT_ROOT / sid / "preproc_fmri"
    pdwi = OUT_ROOT / sid / "preproc_dwi"
    fa_p = pdwi / "fa_to_fmri.nii.gz"
    errts_p = pmri / "errts_mni_3mm.nii.gz"
    if not fa_p.is_file() and not errts_p.is_file():
        return

    ref_p = pmri / "ref_fmri_mni.nii.gz"
    std_p = pmri / "ref_fmri_stdev.nii.gz"
    if std_p.is_file():
        ref_vol = np.asarray(nib.load(str(std_p)).dataobj, dtype=np.float32)
        ref_title = "errts stdev (MNI)"
    elif ref_p.is_file():
        ref_vol = np.asarray(nib.load(str(ref_p)).dataobj, dtype=np.float32)
        ref_title = "ref mean BOLD (MNI)"
    elif errts_p.is_file():
        errts = np.asarray(nib.load(str(errts_p)).dataobj, dtype=np.float32)
        ref_vol = np.std(errts, axis=-1)
        ref_title = "errts stdev (computed)"
    else:
        return

    fig, axes = plt.subplots(1, 3, figsize=(12, 4))
    fig.suptitle(f"sub-{sid}  preproc QC (MNI 3mm)")

    ref_sl = _sagittal_slice(ref_vol, 0)
    vmin, vmax = np.percentile(ref_sl, [2, 98])
    axes[0].imshow(ref_sl, cmap="gray", aspect="equal", vmin=vmin, vmax=vmax)
    axes[0].set_title(ref_title)
    axes[0].axis("off")

    if fa_p.is_file():
        fa = np.asarray(nib.load(str(fa_p)).dataobj, dtype=np.float32)
        if fa.shape != ref_vol.shape:
            rec.setdefault("issues", []).append("fa_to_fmri shape != errts grid")
        else:
            fa_sl = _sagittal_slice(fa, 0)
            axes[1].imshow(ref_sl, cmap="gray", aspect="equal", vmin=vmin, vmax=vmax)
            fa_mask = fa_sl > 0.08
            axes[1].imshow(np.ma.masked_where(~fa_mask, fa_sl), cmap="hot", aspect="equal", alpha=0.65, vmin=0, vmax=0.8)
            axes[1].set_title("FA overlay on ref (sagittal)")
            axes[1].axis("off")

            axes[2].imshow(fa_sl, cmap="viridis", aspect="equal", vmin=0, vmax=np.percentile(fa_sl[fa_sl > 0], 95) if (fa_sl > 0).any() else 0.8)
            fa_max = float(fa.max())
            n_ok = int((fa > 0.15).sum())
            axes[2].set_title(f"fa_to_fmri sagittal (max={fa_max:.2f}, vox>0.15={n_ok})")
            axes[2].axis("off")
    else:
        for ax in axes[1:]:
            ax.text(0.5, 0.5, "no fa_to_fmri", ha="center", va="center")
            ax.axis("off")

    note = []
    if rec.get("has_errts"):
        note.append("errts OK")
    if rec.get("has_fa_mni"):
        note.append("fa_to_fmri OK")
    fig.text(0.5, 0.02, "; ".join(note) or "preproc", ha="center", fontsize=8)
    fig.tight_layout(rect=(0, 0.04, 1, 0.95))
    out = QC_DIR / f"sub-{sid}_preproc_qc.png"
    fig.savefig(out, dpi=120)
    plt.close(fig)


def write_report(rows: list[dict]) -> Path:
    QC_DIR.mkdir(parents=True, exist_ok=True)
    md = QC_DIR / "qc_summary.md"
    lines = [
        f"# PPMI PD N7 QC",
        f"",
        f"生成时间: {datetime.now().isoformat(timespec='seconds')}",
        f"",
        f"| 被试 | T1 | BOLD (nxTR) | DWI volumes | errts | FA | 问题 |",
        f"|------|-----|--------------|-------------|-------|-----|------|",
    ]
    for r in rows:
        bs = r.get("bold_shape", "-")
        ntr = r.get("n_tr", "")
        dv = r.get("dwi_nvol", "")
        issues = "; ".join(r.get("issues", [])) or "—"
        lines.append(
            f"| {r['subject_id']} | {r.get('t1_shape','-')} | {bs} ({ntr} TR) | {dv} | "
            f"{'Y' if r.get('has_errts') else 'N'} | {'Y' if r.get('has_fa') else 'N'} | {issues} |"
        )
    lines += [
        "",
        "图：`qc/sub-XXXX_qc.png`（入库）、`qc/sub-XXXX_preproc_qc.png`（预处理后）",
        "",
        "**说明**：errts/FA 依赖 AFNI+MRtrix（Docker 或服务器）。仅 dcm2niix 完成时上表后两列为 N。",
    ]
    md.write_text("\n".join(lines), encoding="utf-8")

    csv_path = QC_DIR / "qc_summary.csv"
    keys = [
        "subject_id", "t1_shape", "bold_shape", "n_tr", "tr_s", "dwi_shape", "dwi_nvol",
        "b_unique", "has_errts", "has_fa", "has_fa_mni", "issues",
    ]
    with open(csv_path, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=keys, extrasaction="ignore")
        w.writeheader()
        for r in rows:
            r2 = dict(r)
            r2["issues"] = "|".join(r.get("issues", []))
            w.writerow(r2)
    return md


def main() -> None:
    rows = [qc_subject(s) for s in load_subjects()]
    report = write_report(rows)
    print(f"QC 报告: {report}")
    n_ok = sum(1 for r in rows if r.get("bold_shape") and r.get("dwi_shape"))
    print(f"NIfTI 齐全: {n_ok}/{len(rows)}")


if __name__ == "__main__":
    main()