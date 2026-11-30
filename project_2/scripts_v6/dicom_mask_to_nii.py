#!/usr/bin/env python3
"""把 Slicer 导出的 ScalarVolume DICOM 二值 mask 转成 NIfTI（RAS）。"""
from __future__ import annotations

import argparse
from pathlib import Path

import nibabel as nib
import numpy as np
import pydicom


def load_dicom_mask(folder: Path) -> tuple[np.ndarray, np.ndarray]:
    files = sorted(folder.glob("*.dcm"))
    if not files:
        raise SystemExit(f"无 DICOM: {folder}")
    items = []
    for f in files:
        ds = pydicom.dcmread(str(f), force=True)
        ipp = np.array([float(x) for x in ds.ImagePositionPatient], dtype=float)
        iop = np.array([float(x) for x in ds.ImageOrientationPatient], dtype=float)
        row_d, col_d = iop[:3], iop[3:]
        pix = np.array([float(x) for x in ds.PixelSpacing], dtype=float)  # row, col
        arr = np.asarray(ds.pixel_array)
        items.append((ipp, arr, row_d, col_d, pix))
    # 沿切片法向排序
    nrm = np.cross(items[0][2], items[0][3])
    items.sort(key=lambda t: float(np.dot(t[0], nrm)))
    vol = np.stack([t[1] for t in items], axis=-1)  # (row, col, slice)
    vol = (vol > 0).astype(np.uint8)

    ipp0, _, row_d, col_d, pix = items[0]
    ipp1 = items[1][0]
    slice_d = ipp1 - ipp0
    # DICOM LPS affine: columns = col, row, slice
    A_lps = np.eye(4)
    A_lps[:3, 0] = col_d * pix[1]
    A_lps[:3, 1] = row_d * pix[0]
    A_lps[:3, 2] = slice_d
    A_lps[:3, 3] = ipp0
    # 数据目前是 (row, col, slice)，nibabel 期望 (i,j,k) 对应 affine 列；
    # 将数据转为 (col, row, slice) 以匹配上面列向量顺序。
    vol = np.transpose(vol, (1, 0, 2))
    lps2ras = np.diag([-1.0, -1.0, 1.0, 1.0])
    A_ras = lps2ras @ A_lps
    return vol, A_ras


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dicom-dir", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    vol, aff = load_dicom_mask(Path(args.dicom_dir))
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    img = nib.Nifti1Image(vol, aff)
    img.set_data_dtype(np.uint8)
    nib.save(img, str(out))
    print(f"wrote {out} shape={vol.shape} nz={int(vol.sum())}")


if __name__ == "__main__":
    main()
