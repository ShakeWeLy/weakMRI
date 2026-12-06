# -*- coding: utf-8 -*-
"""4D BOLD → 3D 平均 EPI（float32）。用法: python mean_epi.py IN_4D OUT_3D"""
import sys
import numpy as np
import nibabel as nib

im = nib.load(sys.argv[1])
d = np.asanyarray(im.dataobj).astype(np.float32)
if d.ndim == 4:
    d = d.mean(axis=3)
out = nib.Nifti1Image(d, im.affine, im.header)
out.set_sform(im.affine, code=2)
out.set_qform(im.affine, code=2)
nib.save(out, sys.argv[2])
print("written ->", sys.argv[2], d.shape)
