#!/usr/bin/env python3
"""将 E 盘 PPMI 预处理结果导出为 weakModelZoo / DSTFP MultimodalDataset 目录布局。"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

import nibabel as nib
import numpy as np
import torch

PROJ = Path(r"E:/MRI/project_5")
OUT_ROOT = Path(r"F:/myproject/weakModelZoo/data/PPMI_DSTFP")

COHORTS = (
    ("PD", ("ppmi_pd_n7", "ppmi_pd_p3"), 1),
    ("CN", ("ppmi_nc_n3",), 0),
    ("Prodromal", ("ppmi_prodromal_n3",), 2),
)


def _minmax_brain(vol: torch.Tensor) -> torch.Tensor:
    bg = vol == 0
    if bg.all():
        return vol
    nb = vol[~bg]
    vmin, vmax = nb.min(), nb.max()
    if (vmax - vmin).abs() < 1e-8:
        vmax = vmin + 1e-6
    out = vol.clone()
    out[~bg] = (nb - vmin) / (vmax - vmin)
    out[bg] = out[~bg].min() if nb.numel() else 0
    return out


def export_fmri(nii: Path, out_dir: Path, *, force: bool) -> int:
    out_dir.mkdir(parents=True, exist_ok=True)
    existing = list(out_dir.glob("frame_*.pt"))
    if existing and not force:
        return len(existing)

    data = torch.from_numpy(np.asanyarray(nib.load(str(nii)).dataobj, dtype=np.float32))
    if data.ndim != 4:
        raise ValueError(f"expect 4D errts, got {data.shape} @ {nii}")
    data = _minmax_brain(data)
    data = data.type(torch.float16)
    n = data.shape[-1]
    for i in range(n):
        torch.save(data[..., i].clone(), out_dir / f"frame_{i}.pt")
    return n


def export_fa(nii: Path, out_dir: Path, *, force: bool) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    fa_pt = out_dir / "fa.pt"
    if fa_pt.is_file() and not force:
        return

    data = torch.from_numpy(np.asanyarray(nib.load(str(nii)).dataobj, dtype=np.float32))
    if data.ndim != 3:
        raise ValueError(f"expect 3D FA, got {data.shape} @ {nii}")
    data = _minmax_brain(data)
    torch.save(data.type(torch.float16).clone(), fa_pt)


def collect_subjects(proj: Path) -> list[dict]:
    rows: list[dict] = []
    for group, batches, label in COHORTS:
        for batch in batches:
            root = proj / "output" / batch
            if not root.is_dir():
                continue
            for sid_dir in sorted(root.iterdir()):
                if not sid_dir.is_dir() or not sid_dir.name.isdigit():
                    continue
                sid = sid_dir.name
                errts = sid_dir / "preproc_fmri" / "errts_mni_3mm.nii.gz"
                fa = sid_dir / "preproc_fmri" / "fa_to_fmri.nii.gz"
                if not errts.is_file() or not fa.is_file():
                    continue
                rows.append(
                    {
                        "subject_id": sid,
                        "group": group,
                        "label": label,
                        "batch": batch,
                        "errts": str(errts),
                        "fa": str(fa),
                    }
                )
    return rows


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--proj", type=Path, default=PROJ)
    ap.add_argument("--out", type=Path, default=OUT_ROOT)
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--limit", type=int, default=0, help="仅导出前 N 人（调试用）")
    args = ap.parse_args()

    subjects = collect_subjects(args.proj)
    if args.limit > 0:
        subjects = subjects[: args.limit]

    manifest = []
    for rec in subjects:
        g, sid = rec["group"], rec["subject_id"]
        fmri_dir = args.out / f"{g}_MNI_to_TRs_minmax" / sid
        fa_dir = args.out / f"{g}_FA_processed" / "img" / sid
        n_tr = export_fmri(Path(rec["errts"]), fmri_dir, force=args.force)
        export_fa(Path(rec["fa"]), fa_dir, force=args.force)
        manifest.append({**rec, "n_tr": n_tr})
        print(f"OK {g}/{sid}  TR={n_tr}")

    args.out.mkdir(parents=True, exist_ok=True)
    meta_path = args.out / "manifest.json"
    meta_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"\n导出 {len(manifest)} 人 → {args.out}")
    print(f"清单: {meta_path}")


if __name__ == "__main__":
    main()