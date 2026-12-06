# -*- coding: utf-8 -*-
"""
前半段改进·朝向自动判定 + 无损初始摆放（b0→T1 前置）。

原理：post5m 的 T1 在 AW 链条里带有一个轴置换/翻转的“世界坐标错标”
（BIDS T1w COM=[6.6,37.9,-5.9]，AW anat COM=[-6.6,-5.9,37.9]，正好差一个
签名置换 S）。盲目 -maxrot 90 搜索会掉进局部极小（Dice≈0.006）。
这里对 48 个签名置换 × COM 平移打分，选出最优 (S,t) 后**只改 NIfTI affine**
（体数据不动、无插值误差）把 DWI 摆到 T1 世界坐标，后续 3dAllineate
只需小范围精修。

输出（写到 <DWI>/align_aw/auto_init/）：
  mean_b0_init.nii.gz, dti_fa_init.nii.gz, dti_md_init.nii.gz, dwi_mask_init.nii.gz
  orient_choice.json   (S, t, dice, 各候选排名)
"""
import itertools
import json
import os
import numpy as np
import nibabel as nib

DWI = os.environ.get("DWI_DIR", r"E:\MRI\project_4\100308\ses-post5m\dwi")
T1_MASK = os.environ.get(
    "T1_MASK",
    r"E:\MRI\project_4\100308\ses-post5m\anat_aw\sub-100308_aw\sub-100308_anat_mask.nii.gz",
)
OUTDIR = os.path.join(DWI, "align_aw", "auto_init")

VOLS = ["mean_b0", "dti_fa", "dti_md", "dwi_mask"]


def load(p):
    im = nib.load(p)
    d = np.asanyarray(im.dataobj)
    return im, d


def mask_of(d):
    if d.ndim > 3:
        d = d[..., 0]
    return d > 0.5


def com_world(im, m):
    ijk = np.array(np.nonzero(m)).astype(np.float64)
    c = ijk.mean(1)
    return (im.affine @ np.append(c, 1.0))[:3]


def dice_nn(dwi_im, dwi_m, t1_im, t1_m, S, t, step=2):
    Sinv = S.T
    i, j, k = np.mgrid[0:t1_im.shape[0]:step, 0:t1_im.shape[1]:step, 0:t1_im.shape[2]:step]
    ijk = np.stack([i.ravel(), j.ravel(), k.ravel()], 1).astype(np.float64)
    ph = t1_im.affine @ np.hstack([ijk, np.ones((ijk.shape[0], 1))]).T
    pd = Sinv @ (ph[:3] - t[:, None])
    v = np.linalg.inv(dwi_im.affine) @ np.vstack([pd, np.ones((1, pd.shape[1]))])
    vi = np.rint(v[:3]).astype(int)
    ok = np.all((vi >= 0) & (vi < np.array(dwi_im.shape[:3])[:, None]), 0)
    pred = np.zeros(vi.shape[1], dtype=bool)
    idx = vi[:, ok]
    pred[ok] = dwi_m[idx[0], idx[1], idx[2]]
    ref = t1_m[i, j, k].ravel()
    inter = np.logical_and(pred, ref).sum()
    na, nb = pred.sum(), ref.sum()
    return 2 * inter / (na + nb) if (na + nb) else 0.0


def main():
    os.makedirs(OUTDIR, exist_ok=True)
    ref_im, ref_d = load(os.path.join(DWI, "dwi_mask.nii.gz"))
    dwi_m = mask_of(ref_d)
    t1_im, t1_d = load(T1_MASK)
    t1_m = mask_of(t1_d)

    com_d = com_world(ref_im, dwi_m)
    com_t = com_world(t1_im, t1_m)

    results = []
    for perm in itertools.permutations(range(3)):
        for signs in itertools.product([1.0, -1.0], repeat=3):
            S = np.zeros((3, 3))
            for r, (c, s) in enumerate(zip(perm, signs)):
                S[r, c] = s
            t = com_t - S @ com_d
            d = dice_nn(ref_im, dwi_m, t1_im, t1_m, S, t)
            results.append((d, S, t))
    results.sort(key=lambda x: -x[0])
    d, S, t = results[0]

    # 平移微调（±5mm, 2.5 步进）
    best = (d, t)
    for dx in (-5, -2.5, 0, 2.5, 5):
        for dy in (-5, -2.5, 0, 2.5, 5):
            for dz in (-5, -2.5, 0, 2.5, 5):
                tt = t + np.array([dx, dy, dz])
                dd = dice_nn(ref_im, dwi_m, t1_im, t1_m, S, tt, step=3)
                if dd > best[0]:
                    best = (dd, tt)
    d, t = best

    T4 = np.eye(4)
    T4[:3, :3] = S
    T4[:3, 3] = t

    for name in VOLS:
        im, _ = load(os.path.join(DWI, f"{name}.nii.gz"))
        hdr = im.header.copy()
        new_aff = T4 @ im.affine
        out = nib.Nifti1Image(np.asanyarray(im.dataobj), new_aff, hdr)
        out.set_sform(new_aff, code=2)
        out.set_qform(new_aff, code=2)
        nib.save(out, os.path.join(OUTDIR, f"{name}_init.nii.gz"))

    summary = {
        "dice_init": float(d),
        "S": S.astype(int).tolist(),
        "t": [round(float(x), 3) for x in t],
        "det_S": float(np.linalg.det(S)),
        "com_dwi_ras": [round(float(x), 2) for x in com_d],
        "com_t1_ras": [round(float(x), 2) for x in com_t],
        "top6": [
            {
                "dice": round(float(dd), 4),
                "S": SS.astype(int).tolist(),
                "t": [round(float(x), 2) for x in tt],
            }
            for dd, SS, tt in results[:6]
        ],
    }
    with open(os.path.join(OUTDIR, "orient_choice.json"), "w") as f:
        json.dump(summary, f, indent=2)

    print(f"dice_init={d:.4f}  S={S.astype(int).tolist()}  t={np.round(t,2).tolist()}")
    print(f"det(S)={np.linalg.det(S):.1f}")
    print("top3:")
    for dd, SS, tt in results[:3]:
        print(f"  {dd:.4f}  {SS.astype(int).tolist()}  {np.round(tt,2).tolist()}")
    print(f"written -> {OUTDIR}")


if __name__ == "__main__":
    main()
