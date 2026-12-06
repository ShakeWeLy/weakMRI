# -*- coding: utf-8 -*-
"""诊断 100308/ses-post5m b0↔T1 几何错位：COM / 初始重叠 / affine。"""
import numpy as np
import nibabel as nib

S = r"E:\MRI\project_4\100308\ses-post5m\dwi\align_aw\search"
DWI = r"E:\MRI\project_4\100308\ses-post5m\dwi"

def com_ras(img, mask=None):
    data = np.asanyarray(img.dataobj)
    if data.ndim > 3:
        data = data[..., 0]
    if mask is None:
        w = data.astype(np.float64)
    else:
        w = np.asanyarray(mask.dataobj).astype(np.float64)
        if w.shape != data.shape:
            return None
        w = w * (data > 0)
    if w.sum() <= 0:
        return None
    ijk = np.array(np.nonzero(w)).astype(np.float64)
    wv = w[tuple(ijk.astype(int))]
    c_ijk = (ijk * wv).sum(1) / wv.sum()
    aff = img.affine
    ras = aff @ np.append(c_ijk, 1.0)
    return ras[:3], int(wv.sum())

files = {
    "b0_reor": f"{S}/b0_reor_LPI.nii.gz",
    "mask_reor": f"{S}/mask_reor_LPI.nii.gz",
    "anat_1mm": f"{S}/anat_1mm.nii.gz",
    "t1mask_1mm": f"{S}/t1mask_1mm_bin.nii.gz",
    "mask_al_lpc": f"{S}/mask_al_none_lpc+ZZ_bin.nii.gz",
    "b0_orig": f"{DWI}/mean_b0.nii.gz",
    "mask_orig": f"{DWI}/dwi_mask.nii.gz",
}
imgs = {}
for k, p in files.items():
    try:
        imgs[k] = nib.load(p)
    except Exception as e:
        print(k, "LOAD FAIL", e)

print(f"{'name':<12}{'shape':<18}{'RAS COM':<32}{'nz'}")
for k, im in imgs.items():
    c = com_ras(im)
    if c is None:
        print(f"{k:<12}{str(im.shape):<18}{'EMPTY':<32}0")
    else:
        ras, nz = c
        print(f"{k:<12}{str(im.shape):<18}" + f"({ras[0]:7.1f},{ras[1]:7.1f},{ras[2]:7.1f})".ljust(32) + f"{nz}")

# 头信息
for k in ("b0_orig", "mask_orig", "b0_reor", "anat_1mm"):
    im = imgs.get(k)
    if im is None:
        continue
    zooms = im.header.get_zooms()[:3]
    print(f"\n[{k}] zooms={zooms}")
    print(np.array2string(im.affine, precision=2, suppress_small=True))

# 初始（恒等）重叠：DWI mask 与 T1 mask 在各自世界坐标下的关系
def overlap_world(a_img, a_mask, b_img, b_mask):
    """把 a_mask 按世界坐标贴到 b 网格上，统计重叠。"""
    from nibabel.processing import resample_from_to
    a_m = nib.Nifti1Image(np.asanyarray(a_mask.dataobj).astype(np.float32), a_mask.affine)
    r = resample_from_to(a_m, (b_mask.shape, b_mask.affine), order=0)
    da = np.asanyarray(r.dataobj) > 0.5
    db = np.asanyarray(b_mask.dataobj) > 0.5
    inter = np.logical_and(da, db).sum()
    na, nb = da.sum(), db.sum()
    dice = 2 * inter / (na + nb) if (na + nb) else 0.0
    return int(inter), int(na), int(nb), dice

i, na, nb, d = overlap_world(
    imgs["b0_reor"], imgs["mask_reor"], imgs["anat_1mm"], imgs["t1mask_1mm"]
)
print(f"\n恒等重叠(世界坐标) mask_reor vs t1mask: inter={i} na={na} nb={nb} dice={d:.4f}")
