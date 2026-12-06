# -*- coding: utf-8 -*-
"""残余旋转检查：对 dwi2t1 矩阵施加小扰动旋转，看 b0↔T1 NCC 是否在 0° 处最优。

用法: python check_residual_dwi2t1.py [align_aw_dir]
"""
import sys
import numpy as np
import nibabel as nib

BASE = sys.argv[1] if len(sys.argv) > 1 else r"E:\MRI\project_4\100308\ses-post5m\dwi\align_aw"


def load(p):
    im = nib.load(p)
    return im, np.asanyarray(im.dataobj).astype(np.float64)


def sample_nn(src_im, src_d, dst_im):
    shape = dst_im.shape[:3]
    i, j, k = np.mgrid[0:shape[0]:2, 0:shape[1]:2, 0:shape[2]:2]
    ijk = np.stack([i.ravel(), j.ravel(), k.ravel()], 1).astype(np.float64)
    ph = dst_im.affine @ np.hstack([ijk, np.ones((ijk.shape[0], 1))]).T
    v = np.linalg.inv(src_im.affine) @ np.vstack([ph[:3], np.ones((1, ph.shape[1]))])
    vi = np.rint(v[:3]).astype(int)
    ok = np.all((vi >= 0) & (vi < np.array(src_im.shape[:3])[:, None]), 0)
    out = np.zeros(vi.shape[1], dtype=np.float64)
    idx = vi[:, ok]
    out[ok] = src_d[idx[0], idx[1], idx[2]]
    return out, ok.all()


def resample_with_M(src_im, src_d, dst_im, M):
    """dst 网格 <- src，按 M: src_world -> dst_world（4x4）。"""
    shape = dst_im.shape[:3]
    i, j, k = np.mgrid[0:shape[0]:2, 0:shape[1]:2, 0:shape[2]:2]
    ijk = np.stack([i.ravel(), j.ravel(), k.ravel()], 1).astype(np.float64)
    ph = dst_im.affine @ np.hstack([ijk, np.ones((ijk.shape[0], 1))]).T
    ps = np.linalg.inv(M) @ ph                     # -> src world
    v = np.linalg.inv(src_im.affine) @ ps
    vi = np.rint(v[:3]).astype(int)
    ok = np.all((vi >= 0) & (vi < np.array(src_im.shape[:3])[:, None]), 0)
    out = np.zeros(vi.shape[1], dtype=np.float64)
    idx = vi[:, ok]
    out[ok] = src_d[idx[0], idx[1], idx[2]]
    return out.reshape(i.shape), ok.reshape(i.shape)


def rot_mat(axis, deg):
    a = np.radians(deg)
    c, s = np.cos(a), np.sin(a)
    if axis == 0:
        return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])
    if axis == 1:
        return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def main():
    b0_im, b0 = load(BASE + "/auto_init/mean_b0_init.nii.gz")
    t1_im, t1 = load(BASE + "/anat_nsu_LPI.nii.gz")
    t1m = np.asanyarray(nib.load(BASE + "/t1_mask_bin.nii.gz").dataobj) > 0.5
    dm = np.asanyarray(nib.load(BASE + "/auto_init/dwi_mask_init.nii.gz").dataobj) > 0.5

    M0 = np.loadtxt(BASE + "/dwi2t1.aff12.1D").reshape(3, 4)
    M = np.eye(4)
    M[:3, :] = M0

    # 旋转中心 = b0 mask 在 T1 世界的 COM
    m_i, _ = resample_with_M(b0_im, dm.astype(np.float64), t1_im, M)
    com_ijk = np.array(np.nonzero(m_i > 0.5)).astype(np.float64)
    com = (t1_im.affine @ np.append(com_ijk.mean(1), 1.0))[:3]

    t1c = t1[::2, ::2, ::2]
    mask = np.logical_and(m_i > 0.5, t1m[::2, ::2, ::2])

    def ncc_for(Mx):
        b0r, _ = resample_with_M(b0_im, b0, t1_im, Mx)
        a = b0r[mask]
        b = t1c[mask]
        if a.std() == 0 or b.std() == 0:
            return 0.0
        return float(np.corrcoef(a, b)[0, 1])

    base_ncc = ncc_for(M)
    print(f"当前矩阵 NCC = {base_ncc:.4f}  (roi voxels={int(mask.sum())})")
    print("扰动扫描（绕 b0-COM 旋转）:")
    for axis, name in ((0, "x"), (1, "y"), (2, "z")):
        row = []
        for deg in (-10, -5, -2, 0, 2, 5, 10):
            Mp = np.eye(4)
            Mp[:3, :3] = rot_mat(axis, deg)
            T = np.eye(4)
            T[:3, 3] = com
            Ti = np.eye(4)
            Ti[:3, 3] = -com
            Mx = T @ Mp @ Ti @ M
            row.append(f"{deg:+d}deg:{ncc_for(Mx):.4f}")
        print(f"  {name}-axis: " + "  ".join(row))


if __name__ == "__main__":
    main()
