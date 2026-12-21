#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""用 FC 矩阵 + corr_brain 估算 GSR 后的功能连接（无需 errts）。

原理: 把全局信号 g 当作观测协变量，ROI i 对 g 的载荷 r_ig 用
corr_brain（体素与全脑均值信号的相关）在 ROI 内平均来估计，
再用偏相关公式去掉 g 的一阶贡献:

    r_ij|g = (r_ij - r_ig * r_jg) / sqrt((1-r_ig^2)(1-r_jg^2))

在有 errts 的 session 上可校验: --errts 时直接算精确 r_ig，与 AFNI
3dTproject-GSR 的 netcc 对照（二者应几乎一致）。

用法:
  python fc_gsr_estimate.py --netcc x.netcc --corr-brain corr_brain+tlrc --atlas epi_D99.nii.gz
  python fc_gsr_estimate.py ... --errts errts.nii.gz     # 精确载荷（校验用）
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import numpy as np
import nibabel as nib

sys.path.insert(0, str(Path(__file__).resolve().parent))
from compare_fc_sessions import parse_netcc  # noqa: E402


def load_on_grid(ref_img, path):
    img = nib.load(path)
    data = np.asanyarray(img.dataobj)
    if img.shape[:3] != ref_img.shape[:3] or not np.allclose(img.affine, ref_img.affine, atol=1e-3):
        raise SystemExit(f"网格不一致: {path} vs 参考")
    return np.asarray(data, dtype=np.float64)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--netcc", required=True)
    ap.add_argument("--corr-brain", required=True, help="AFNI proc 的 corr_brain+tlrc（体素与全脑均值的相关）")
    ap.add_argument("--atlas", required=True, help="errts 网格上的 ROI 图谱（如 *_epi_D99*.nii.gz）")
    ap.add_argument("--errts", default="", help="可选：errts（4D），用精确 r_ig 校验")
    args = ap.parse_args()

    labels, R = parse_netcc(args.netcc)
    atlas_img = nib.load(args.atlas)
    lab = np.asanyarray(atlas_img.dataobj).astype(np.int32).reshape(-1)
    cb = load_on_grid(atlas_img, args.corr_brain).reshape(-1)

    ids = np.unique(lab)
    ids = ids[ids > 0]
    if args.errts:
        e = nib.load(args.errts)
        d = np.asanyarray(e.dataobj, dtype=np.float64)
        V = d.reshape(-1, d.shape[-1])
        gts = V[lab > 0].mean(axis=0) if False else V.mean(axis=0)   # 全脑体素平均
        r_ig = np.zeros(ids.size)
        for i, k in enumerate(ids):
            y = V[lab == k].mean(axis=0)
            r_ig[i] = np.corrcoef(y, gts)[0, 1]
        how = "精确(errts)"
    else:
        r_ig = np.array([np.nanmean(cb[lab == k]) for k in ids])
        how = "corr_brain ROI 平均(估计)"

    # 空 ROI / 越界载荷保护
    r_ig = np.nan_to_num(r_ig, nan=0.0)
    r_ig = np.clip(r_ig, -0.999, 0.999)

    iu = np.triu_indices(R.shape[0], 1)
    num = R - np.outer(r_ig, r_ig)
    den = np.sqrt(np.outer(1 - r_ig**2, 1 - r_ig**2))
    Rg = num / den
    np.fill_diagonal(Rg, 1.0)
    v0, v1 = R[iu], Rg[iu]

    print(f"== GSR 估算: {args.netcc} ==")
    print(f"载荷 r_ig 来源: {how}   (mean={r_ig.mean():.3f}, p95={np.percentile(r_ig,95):.3f})")
    print(f"{'':<16}{'mean_r':>9}{'med_r':>9}{'neg%':>8}")
    print(f"{'GSR 前':<14}{v0.mean():>9.4f}{np.median(v0):>9.4f}{100*np.mean(v0<0):>8.1f}")
    print(f"{'GSR 后(估算)':<13}{v1.mean():>9.4f}{np.median(v1):>9.4f}{100*np.mean(v1<0):>8.1f}")


if __name__ == "__main__":
    main()
