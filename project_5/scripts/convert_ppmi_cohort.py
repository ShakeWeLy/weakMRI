#!/usr/bin/env python3
"""PPMI 队列：DICOM → NIfTI（local dcm2niix）。"""
import csv
import os
import shutil
import subprocess
import sys
from pathlib import Path

PROJ = Path(__file__).resolve().parents[1]
cohort = os.environ.get("PPMI_COHORT", "PD")
data_root = Path(os.environ.get("PPMI_DATA_ROOT", PROJ / "data" / "PPMI" / cohort))
out_name = os.environ.get("PPMI_OUT_NAME", "ppmi_pd_n7")
_out = os.environ.get("OUT_ROOT", "").strip()
if _out:
    out_root = Path(_out)
else:
    host = os.environ.get("PROJ_HOST", "E:/MRI/project_5")
    out_root = Path(host) / "output" / out_name
tsv = Path(os.environ.get("SUBJECTS_TSV", PROJ / "scripts" / f"subjects_{cohort.lower()}_n3.tsv"))
if len(sys.argv) > 1:
    tsv = Path(sys.argv[1])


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
    print(f"data_root={data_root} out_root={out_root} tsv={tsv}")
    with open(tsv, newline="", encoding="utf-8") as f:
        subs = list(csv.DictReader(f, delimiter="\t"))
    for row in subs:
        sid = row["subject_id"].strip().replace("\r", "").replace("\n", "")
        o = out_root / sid / "nifti"
        print(f"\n=== {sid} ===")
        for dname, prefix, keep_sc in [
            (row["t1_dir"], f"sub-{sid}_T1w", False),
            (row["fmri_dir"], f"sub-{sid}_task-rest_bold", False),
            (row["dti_dir"], f"sub-{sid}_dwi", True),
        ]:
            final = o / f"{prefix}.nii.gz"
            if final.is_file():
                print(f"  skip {prefix}")
                continue
            dcm = data_root / sid / dname.strip()
            if not dcm.is_dir():
                raise FileNotFoundError(dcm)
            dcm2niix(dcm, o, prefix)
            finalize(o, prefix, keep_sc)
            print(f"  wrote {final.name}")


if __name__ == "__main__":
    main()