#!/usr/bin/env python3
"""若 AFNI 3dTstat 失败，用 nibabel 写 mean_errts.nii.gz。"""
import os
import sys
from pathlib import Path

import nibabel as nib
import numpy as np

sid = sys.argv[1]
_base = os.environ.get("OUT_ROOT")
if _base:
    root = Path(_base) / sid / "preproc_fmri"
else:
    root = Path(__file__).resolve().parents[1] / "output" / "ppmi_pd_n7" / sid / "preproc_fmri"
errts = root / "errts_mni_3mm.nii.gz"
out = root / "mean_errts.nii.gz"
if not errts.is_file() or (out.is_file() and out.stat().st_size > 10000):
    sys.exit(0)
img = nib.load(str(errts))
m = np.mean(img.get_fdata(dtype=np.float32), axis=-1).astype(np.float32)
nib.save(nib.Nifti1Image(m, img.affine, img.header), str(out))
print(f"mean_errts {sid} {m.shape}")