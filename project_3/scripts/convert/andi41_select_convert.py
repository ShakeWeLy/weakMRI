"""ANDI4.1: 选择 fMRI 序列(有 MB 用 MB; 多访视取最新) -> dcm2niix -> nifti/
无 T1。输出 manifest CSV 供后续 AFNI 预处理使用。
"""
from __future__ import annotations

import csv
import json
import os
import re
import shutil
import subprocess
import sys
from datetime import datetime
from pathlib import Path

PROJ = Path(r"F:/MRI/project_3")
RAW = PROJ / "data" / "ANDI4.1"
NIFTI = PROJ / "nifti"
MANIFEST = PROJ / "preproc_results" / "andi41_fmri_manifest.csv"
DCM2NIIX = PROJ / "resources" / "dcm2niix_win" / "dcm2niix.exe"


def _parse_cli(argv: list[str]) -> tuple[Path, set[str]]:
    """支持: python script.py [--root data/ADNI4] [002_S_0413 ...]"""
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

FMRI_DIR_RE = re.compile(r"(?i)(rsfmri|fcmri)")
MB_RE = re.compile(r"(?i)\bMB\b|_MB_|MB_")


def sub_bids(subj: str) -> str:
    return "sub-" + subj.replace("_", "").replace("-", "")


def list_fmri_series(subj_dir: Path) -> list[dict]:
    """返回候选序列: score 越高越优先 (MB优先, 再按日期新)。"""
    cands = []
    for ser in sorted(subj_dir.iterdir()):
        if not ser.is_dir() or not FMRI_DIR_RE.search(ser.name):
            continue
        is_mb = bool(MB_RE.search(ser.name))
        for date_dir in sorted(ser.iterdir()):
            if not date_dir.is_dir():
                continue
            # ADNI 结构: Series/Date/Ixxxxxx/*.dcm
            img_dirs = [p for p in date_dir.iterdir() if p.is_dir()]
            if not img_dirs:
                continue
            # 取含 dcm 最多的子目录
            img_dirs.sort(key=lambda p: sum(1 for _ in p.glob("*.dcm")), reverse=True)
            dcm_dir = img_dirs[0]
            n_dcm = sum(1 for _ in dcm_dir.glob("*.dcm"))
            if n_dcm == 0:
                continue
            date_str = date_dir.name.split("_")[0]  # 2019-10-24_...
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
    out_dir = NIFTI / sid / "func"
    out_dir.mkdir(parents=True, exist_ok=True)
    # 清掉该受试者旧转换, 避免混序列
    for old in out_dir.glob("*"):
        if old.is_file():
            old.unlink()

    prefix = f"{sid}_ses-{chosen['date']}_task-rest_bold"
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
        # 有时会多出 _e1 等后缀
        niis = sorted(out_dir.glob("*.nii.gz"))
    if not niis:
        raise FileNotFoundError(f"no nifti for {subj}")
    nii = niis[0]
    js = Path(str(nii).replace(".nii.gz", ".json"))
    tr = None
    n_vols = None
    if js.exists():
        meta = json.loads(js.read_text(encoding="utf-8"))
        tr = meta.get("RepetitionTime")
        # NumberOfVolumes 不一定有; 用 nibabel 读
    try:
        import nibabel as nib

        img = nib.load(str(nii))
        shape = img.shape
        n_vols = int(shape[3]) if len(shape) > 3 else 1
        if tr is None:
            zooms = img.header.get_zooms()
            if len(zooms) > 3:
                tr = float(zooms[3])
    except Exception as e:
        print(f"warn nibabel: {e}", flush=True)

    # MB 短 TR 兜底
    if tr is None:
        tr = 0.607 if chosen["is_mb"] else 3.0

    return {
        "subject": subj,
        "sub_id": sid,
        "series": chosen["series"],
        "image_id": chosen["image_id"],
        "date": chosen["date"],
        "is_mb": int(chosen["is_mb"]),
        "skip_stc": int(chosen["is_mb"]),  # MB 跳过切片时序校正
        "tr_s": round(float(tr), 4),
        "n_volumes": n_vols,
        "n_dcm": chosen["n_dcm"],
        "dcm_dir": str(chosen["dcm_dir"]).replace("\\", "/"),
        "nifti": str(nii).replace("\\", "/"),
        "json": str(js).replace("\\", "/") if js.exists() else "",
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

    # 合并旧清单，避免 --only 时覆盖
    by_id: dict[str, dict] = {}
    if MANIFEST.exists():
        with MANIFEST.open(encoding="utf-8-sig") as f:
            for r in csv.DictReader(f):
                by_id[r["subject"]] = r

    for subj in subjects:
        cands = list_fmri_series(RAW / subj)
        if not cands:
            print(f"SKIP {subj}: no fMRI series", flush=True)
            continue
        chosen = cands[0]
        print(
            f"SELECT {subj}: {chosen['series']} @ {chosen['date']} "
            f"MB={chosen['is_mb']} n_dcm={chosen['n_dcm']} "
            f"(candidates={len(cands)})",
            flush=True,
        )
        row = convert_one(subj, chosen)
        by_id[subj] = row
        print(
            f"  -> {row['nifti']} TR={row['tr_s']} n_vols={row['n_volumes']}",
            flush=True,
        )

    rows = [by_id[k] for k in sorted(by_id)]
    if not rows:
        raise SystemExit("no subjects converted")
    fields = list(rows[0].keys())
    with MANIFEST.open("w", newline="", encoding="utf-8-sig") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(rows)
    print(f"Wrote {MANIFEST} ({len(rows)} subjects)", flush=True)


if __name__ == "__main__":
    main()
