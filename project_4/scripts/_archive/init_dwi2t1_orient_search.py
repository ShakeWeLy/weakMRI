# -*- coding: utf-8 -*-
"""
改进前半段·朝向自动判定：
对 DWI→T1 的 48 种轴置换/翻转候选（3×3 签名置换矩阵）逐一评估
mask Dice（COM 平移 + 最近邻采样），输出最优初始矩阵(aff12.1D)。
用法: python init_dwi2t1_orient_search.py
"""
import itertools
import numpy as np
import nibabel as nib

DWI_MASK = r"E:\MRI\project_4\100308\ses-post5m\dwi\dwi_mask.nii.gz"
T1_MASK = r"E:\MRI\project_4\100308\ses-post5m\anat_aw\sub-100308_aw\sub-100308_anat_mask.nii.gz"
OUT_M = r"E:\MRI\project_4\100308\ses-post5m\dwi\align_aw\search\init_dwi2t1.aff12.1D"


def load_mask(p):
    im = nib.load(p)
    d = np.asanyarray(im.dataobj)
    if d.ndim > 3:
        d = d[..., 0]
    return im, (d > 0.5)


def com_world(im, mask):
    ijk = np.array(np.nonzero(mask)).astype(np.float64)
    if ijk.size == 0:
        raise ValueError("empty mask")
    c_ijk = ijk.mean(1)
    return (im.affine @ np.append(c_ijk, 1.0))[:3]


def signed_perms():
    for perm in itertools.permutations(range(3)):
        for signs in itertools.product([1.0, -1.0], repeat=3):
            S = np.zeros((3, 3))
            for r, (c, s) in enumerate(zip(perm, signs)):
                S[r, c] = s
            yield S


def dice_score(dwi_im, dwi_mask, t1_im, t1_mask, S, t, step=2):
    """把 dwi_mask 变换到 t1 网格(抽样)后算 Dice。p_t1 = S p_dwi + t"""
    Sinv = S.T  # 正交
    i, j, k = np.mgrid[0:t1_im.shape[0]:step, 0:t1_im.shape[1]:step, 0:t1_im.shape[2]:step]
    ijk = np.stack([i.ravel(), j.ravel(), k.ravel()], 1).astype(np.float64)
    ph = t1_im.affine @ np.hstack([ijk, np.ones((ijk.shape[0], 1))]).T  # 4×N 世界
    p = ph[:3] - t[:, None]
    pd = Sinv @ p
    v = np.linalg.inv(dwi_im.affine) @ np.vstack([pd, np.ones((1, pd.shape[1]))])
    vi = np.rint(v[:3]).astype(int)
    ok = np.all((vi >= 0) & (vi < np.array(dwi_im.shape[:3])[:, None]), 0)
    pred = np.zeros(vi.shape[1], dtype=bool)
    idx = vi[:, ok]
    pred[ok] = dwi_mask[idx[0], idx[1], idx[2]]
    ref = t1_mask[i, j, k].ravel()
    inter = np.logical_and(pred, ref).sum()
    na, nb = pred.sum(), ref.sum()
    return 2 * inter / (na + nb) if (na + nb) else 0.0


def main():
    dwi_im, dwi_mask = load_mask(DWI_MASK)
    t1_im, t1_mask = load_mask(T1_MASK)
    com_d = com_world(dwi_im, dwi_mask)
    com_t = com_world(t1_im, t1_mask)
    print(f"dwi COM={np.round(com_d,2)}  t1 COM={np.round(com_t,2)}  delta={np.round(com_t-com_d,2)}")

    results = []
    for S in signed_perms():
        t = com_t - S @ com_d
        d = dice_score(dwi_im, dwi_mask, t1_im, t1_mask, S, t)
        results.append((d, S, t))
    results.sort(key=lambda x: -x[0])
    print("\nTop 6 (Dice, S@axes, t):")
    for d, S, t in results[:6]:
        print(f"  dice={d:.4f}  S={S.astype(int).tolist()}  t={np.round(t,2).tolist()}")

    d, S, t = results[0]
    # 平移微调（±5mm, 2.5mm 步进）
    best = (d, t)
    for dx in (-5, -2.5, 0, 2.5, 5):
        for dy in (-5, -2.5, 0, 2.5, 5):
            for dz in (-5, -2.5, 0, 2.5, 5):
                tt = t + np.array([dx, dy, dz])
                dd = dice_score(dwi_im, dwi_mask, t1_im, t1_mask, S, tt, step=3)
                if dd > best[0]:
                    best = (dd, tt)
    d, t = best
    print(f"\n最佳: dice={d:.4f}  S={S.astype(int).tolist()}  t={np.round(t,2).tolist()}")

    M = np.hstack([S, t.reshape(3, 1)])
    with open(OUT_M, "w") as f:
        f.write(f"# init dwi->t1 (DICOM-to-DICOM, row-by-row) dice={d:.4f}\n")
        f.write(("%13.6f" * 4 + "\n") % tuple(M[0]))
        f.write(("%13.6f" * 4 + "\n") % tuple(M[1]))
        f.write(("%13.6f" * 4 + "\n") % tuple(M[2]))
    print(f"写出 {OUT_M}")
    # 同时打印 z 翻转变体（AFNI RAI vs RAS 坐标约定差异）
    F = np.diag([1.0, 1.0, -1.0])
    M2 = F @ M @ np.diag([1, 1, 1, 1])
    M2[:3, 3] = F @ t
    with open(OUT_M.replace(".aff12.1D", "_zflip.aff12.1D"), "w") as f:
        f.write("# z-flip variant\n")
        for r in range(3):
            f.write(("%13.6f" * 4 + "\n") % tuple(M2[r]))
    print("同时写出 z-flip 变体")


if __name__ == "__main__":
    main()
