#!/usr/bin/env python3
"""把 Slicer .seg.nrrd（LPS）转成 NIfTI（RAS）。"""
from __future__ import annotations

import argparse
from pathlib import Path

import nibabel as nib
import numpy as np
import nrrd


def nrrd_affine_ras(hdr: dict) -> np.ndarray:
    sd = np.array(hdr["space directions"], dtype=float)
    origin = np.array(hdr["space origin"], dtype=float)
    space = str(hdr.get("space", "")).lower()
    A = np.eye(4)
    if "left-posterior-superior" in space or space == "lps":
        lps2ras = np.diag([-1.0, -1.0, 1.0])
        for i in range(3):
            A[:3, i] = lps2ras @ sd[i]
        A[:3, 3] = lps2ras @ origin
    else:
        for i in range(3):
            A[:3, i] = sd[i]
        A[:3, 3] = origin
    return A


def convert(nrrd_path: Path, out_nii: Path) -> dict:
    data, hdr = nrrd.read(str(nrrd_path))
    data = np.asarray(data)
    # Slicer 偶发 label=2；统一成二值
    bin_data = (data > 0).astype(np.uint8)
    affine = nrrd_affine_ras(hdr)
    img = nib.Nifti1Image(bin_data, affine)
    img.set_data_dtype(np.uint8)
    out_nii.parent.mkdir(parents=True, exist_ok=True)
    nib.save(img, str(out_nii))
    return {
        "nz": int(bin_data.sum()),
        "shape": tuple(bin_data.shape),
        "uniq_raw": [int(x) for x in np.unique(data)],
    }


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--nrrd", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    info = convert(Path(args.nrrd), Path(args.out))
    print(f"wrote {args.out} nz={info['nz']} shape={info['shape']} raw_uniq={info['uniq_raw']}")


if __name__ == "__main__":
    main()
