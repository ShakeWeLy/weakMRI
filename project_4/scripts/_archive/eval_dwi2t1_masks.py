# -*- coding: utf-8 -*-
"""快速评估 b0→T1 摆放质量：把 DWI mask 采样到 T1 网格算 Dice/体积/COM。"""
import os
import sys
import numpy as np
import nibabel as nib

T1 = sys.argv[1] if len(sys.argv) > 1 else r"E:\MRI\project_4\100308\ses-post5m\dwi\align_aw\anat_nsu_LPI.nii.gz"
T1MASK = sys.argv[2] if len(sys.argv) > 2 else r"E:\MRI\project_4\100308\ses-post5m\dwi\align_aw\t1_mask_bin.nii.gz"
DMASK = sys.argv[3] if len(sys.argv) > 3 else r"E:\MRI\project_4\100308\ses-post5m\dwi\align_aw\auto_init\dwi_mask_init.nii.gz"


def load(p):
    im = nib.load(p)
    return im, np.asanyarray(im.dataobj)


t1_im, t1_d = load(T1)
tm_im, tm_d = load(T1MASK)
dm_im, dm_d = load(DMASK)
t1_m = tm_d > 0.5
dm_m = dm_d > 0.5

zooms = np.array(t1_im.header.get_zooms()[:3])
vox_vol = float(np.prod(zooms))

print(f"T1 grid: {t1_im.shape} zooms={zooms} orient={nib.aff2axcodes(t1_im.affine)}")
print(f"t1_mask voxels={t1_m.sum()} vol={t1_m.sum()*vox_vol/1000:.1f} cm3")
print(f"dwi_mask (own grid) voxels={dm_m.sum()} zooms={dm_im.header.get_zooms()[:3]} "
      f"vol={dm_m.sum()*float(np.prod(dm_im.header.get_zooms()[:3]))/1000:.1f} cm3")

# 把 dwi mask 采样到 T1 网格（全分辨率 NN）
i, j, k = np.mgrid[0:t1_im.shape[0], 0:t1_im.shape[1], 0:t1_im.shape[2]]
ijk = np.stack([i.ravel(), j.ravel(), k.ravel()], 1).astype(np.float64)
ph = t1_im.affine @ np.hstack([ijk, np.ones((ijk.shape[0], 1))]).T
v = np.linalg.inv(dm_im.affine) @ np.vstack([ph[:3], np.ones((1, ph.shape[1]))])
vi = np.rint(v[:3]).astype(int)
ok = np.all((vi >= 0) & (vi < np.array(dm_im.shape[:3])[:, None]), 0)
pred = np.zeros(vi.shape[1], dtype=bool)
idx = vi[:, ok]
pred[ok] = dm_m[idx[0], idx[1], idx[2]]
pred = pred.reshape(t1_im.shape)
ref = t1_m

inter = np.logical_and(pred, ref).sum()
dice = 2 * inter / (pred.sum() + ref.sum()) if (pred.sum() + ref.sum()) else 0.0
print(f"pred(on T1 grid) voxels={pred.sum()} vol={pred.sum()*vox_vol/1000:.1f} cm3")
print(f"overlap={inter}  Dice={dice:.4f}")

def com_world(im, m):
    c = np.array(np.nonzero(m)).astype(np.float64).mean(1)
    return (im.affine @ np.append(c, 1.0))[:3]

print(f"COM t1_mask RAS = {np.round(com_world(tm_im, ref),2)}")
print(f"COM dwi_mask RAS = {np.round(com_world(t1_im, pred),2)}")
