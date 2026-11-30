"""ANDI4.1: 选择原始 DTI(有 MB_DTI 优先; 多访视取最新; 排除 FA/ADC/TRACE) -> dcm2niix -> nifti/*/dwi/
"""
from __future__ import annotations

import csv
import re
import subprocess
import sys
from datetime import datetime
from pathlib import Path

PROJ = Path(r"F:/MRI/project_3")
RAW = PROJ / "data" / "ANDI4.1"
NIFTI = PROJ / "nifti"
MANIFEST = PROJ / "preproc_results" / "andi41_dti_manifest.csv"
DCM2NIIX = PROJ / "resources" / "dcm2niix_win" / "dcm2niix.exe"


def _parse_cli(argv: list[str]) -> tuple[Path, set[str]]:
    raw = RAW
    args = list(argv)
    if "--root" in args:
        i = args.index("--root")
        raw = Path(args[i + 1])
        if not raw.is_absolute():
            raw = PROJ / raw
        del args[i : i + 2]
    only = {a for a in args if re.match(r"\d{3}_S_\d+", a)}
    return raw, only

DTI_DIR_RE = re.compile(r"(?i)dti")
REJECT_RE = re.compile(r"(?i)(fa|adc|trace|fractional|isotropic|average[_\s-]*dc|ansio)")
MB_RE = re.compile(r"(?i)\bMB\b|_MB_|MB_")


def sub_bids(subj: str) -> str:
    return "sub-" + subj.replace("_", "").replace("-", "")


def list_dti_series(subj_dir: Path) -> list[dict]:
    cands = []
    for ser in sorted(subj_dir.iterdir()):
        if not ser.is_dir() or not DTI_DIR_RE.search(ser.name):
            continue
        if REJECT_RE.search(ser.name):
            continue
        # 目录名是 Axial_DTI_FA 等也排除
        is_mb = bool(MB_RE.search(ser.name))
        for date_dir in sorted(ser.iterdir()):
            if not date_dir.is_dir():
                continue
            img_dirs = [p for p in date_dir.iterdir() if p.is_dir()]
            if not img_dirs:
                continue
            img_dirs.sort(key=lambda p: sum(1 for _ in p.glob("*.dcm")), reverse=True)
            dcm_dir = img_dirs[0]
            n_dcm = sum(1 for _ in dcm_dir.glob("*.dcm"))
            if n_dcm == 0:
                continue
            date_str = date_dir.name.split("_")[0]
            try:
                dt = datetime.strptime(date_str[:10], "%Y-%m-%d")
            except ValueError:
                dt = datetime.min
            score = (2 if is_mb else 0, dt.toordinal(), n_dcm)
            cands.append(
                {
                    "series": ser.name,
                    "date": date_str[:10],
                    "is_mb": is_mb,
                    "dcm_dir": dcm_dir,
                    "n_dcm": n_dcm,
                    "score": score,
                    "image_id": dcm_dir.name,
                }
            )
    cands.sort(key=lambda x: x["score"], reverse=True)
    return cands


def convert_one(subj: str, chosen: dict) -> dict:
    sid = sub_bids(subj)
    out_dir = NIFTI / sid / "dwi"
    out_dir.mkdir(parents=True, exist_ok=True)
    for old in out_dir.glob("*"):
        if old.is_file():
            old.unlink()

    prefix = f"{sid}_ses-{chosen['date']}_dwi"
    cmd = [
        str(DCM2NIIX),
        "-z",
        "y",
        "-b",
        "y",
        "-f",
        prefix,
        "-o",
        str(out_dir),
        str(chosen["dcm_dir"]),
    ]
    print("RUN:", " ".join(cmd), flush=True)
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        print(r.stdout)
        print(r.stderr, file=sys.stderr)
        raise RuntimeError(f"dcm2niix failed for {subj}")

    niis = sorted(out_dir.glob(f"{prefix}*.nii.gz"))
    if not niis:
        niis = sorted(out_dir.glob("*.nii.gz"))
    if not niis:
        raise FileNotFoundError(f"no dwi nifti for {subj}")
    # 优先选带 bval 的主 DWI（排除 ADC 等派生）
    nii = None
    for cand in niis:
        stem = cand.name.replace(".nii.gz", "")
        if (out_dir / f"{stem}.bval").exists():
            nii = cand
            break
    if nii is None:
        nii = niis[0]
    stem = nii.name.replace(".nii.gz", "")
    bval = out_dir / f"{stem}.bval"
    bvec = out_dir / f"{stem}.bvec"
    if not bval.exists() or not bvec.exists():
        raise FileNotFoundError(f"missing bval/bvec for {subj}: {stem}")

    return {
        "subject": subj,
        "sub_id": sid,
        "series": chosen["series"],
        "image_id": chosen["image_id"],
        "date": chosen["date"],
        "is_mb": int(chosen["is_mb"]),
        "n_dcm": chosen["n_dcm"],
        "dcm_dir": str(chosen["dcm_dir"]).replace("\\", "/"),
        "nifti": str(nii).replace("\\", "/"),
        "bval": str(bval).replace("\\", "/"),
        "bvec": str(bvec).replace("\\", "/"),
    }


def main():
    global RAW
    if not DCM2NIIX.exists():
        raise SystemExit(f"missing {DCM2NIIX}")
    MANIFEST.parent.mkdir(parents=True, exist_ok=True)
    RAW, only = _parse_cli(sys.argv[1:])
    print(f"RAW={RAW}", flush=True)
    subjects = sorted(
        p.name for p in RAW.iterdir() if p.is_dir() and re.match(r"\d{3}_S_\d+", p.name)
    )
    if only:
        subjects = [s for s in subjects if s in only]
        print(f"ONLY {subjects}", flush=True)

    by_id: dict[str, dict] = {}
    if MANIFEST.exists():
        with MANIFEST.open(encoding="utf-8-sig") as f:
            for r in csv.DictReader(f):
                by_id[r["subject"]] = r

    for subj in subjects:
        cands = list_dti_series(RAW / subj)
        if not cands:
            print(f"SKIP {subj}: no raw DTI", flush=True)
            continue
        chosen = cands[0]
        print(
            f"SELECT {subj}: {chosen['series']} @ {chosen['date']} "
            f"MB={chosen['is_mb']} n_dcm={chosen['n_dcm']}",
            flush=True,
        )
        try:
            row = convert_one(subj, chosen)
        except Exception as e:
            print(f"FAIL {subj}: {e}", flush=True)
            continue
        by_id[subj] = row
        print(f"  -> {row['nifti']}", flush=True)

    rows = [by_id[k] for k in sorted(by_id)]
    if not rows:
        raise SystemExit("no DTI converted")
    with MANIFEST.open("w", newline="", encoding="utf-8-sig") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    print(f"Wrote {MANIFEST} ({len(rows)} subjects)", flush=True)


if __name__ == "__main__":
    main()
