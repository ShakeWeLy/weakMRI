#!/usr/bin/env python3
"""7 人 DICOM → 统一 NIfTI 命名（本地 dcm2niix）。"""
import csv
import shutil
import subprocess
from pathlib import Path

PROJ = Path(__file__).resolve().parents[1]
PD_ROOT = PROJ / "data" / "PPMI" / "PD"
OUT_ROOT = PROJ / "output" / "ppmi_pd_n7"
TSV = PROJ / "scripts" / "subjects_pd_n7.tsv"


def dcm2niix(dicom_dir: Path, out_dir: Path, prefix: str) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ["dcm2niix", "-ba", "y", "-z", "y", "-f", prefix, "-o", str(out_dir), str(dicom_dir)],
        check=True,
    )


def finalize(out_dir: Path, prefix: str, keep_sidecars: bool) -> None:
    nii = sorted(out_dir.glob(f"{prefix}*.nii.gz"))
    if not nii:
        raise FileNotFoundError(f"无 NIfTI: {prefix}")
    target = out_dir / f"{prefix}.nii.gz"
    if nii[0] != target:
        if target.is_file():
            target.unlink()
        shutil.move(nii[0], target)
    for extra in out_dir.glob(f"{prefix}*.nii.gz"):
        if extra != target:
            extra.unlink()

    for ext in (".json", ".bval", ".bvec"):
        side = sorted(out_dir.glob(f"{prefix}*{ext}"))
        if not side:
            continue
        dest = out_dir / f"{prefix}{ext}"
        if side[0] != dest:
            if dest.is_file():
                dest.unlink()
            shutil.move(side[0], dest)
        for s in side[1:]:
            s.unlink()
        if not keep_sidecars and dest.is_file():
            dest.unlink()


def main() -> None:
    with open(TSV, newline="", encoding="utf-8") as f:
        subs = list(csv.DictReader(f, delimiter="\t"))

    for row in subs:
        sid = row["subject_id"].strip()
        o = OUT_ROOT / sid / "nifti"
        print(f"\n=== {sid} ===")
        tasks = [
            (row["t1_dir"], f"sub-{sid}_T1w", False),
            (row["fmri_dir"], f"sub-{sid}_task-rest_bold", False),
            (row["dti_dir"], f"sub-{sid}_dwi", True),
        ]
        for dname, prefix, keep_sc in tasks:
            final = o / f"{prefix}.nii.gz"
            if final.is_file():
                print(f"  skip {prefix}")
                continue
            dcm = PD_ROOT / sid / dname
            dcm2niix(dcm, o, prefix)
            finalize(o, prefix, keep_sc)
            print(f"  wrote {final.name}")


if __name__ == "__main__":
    main()