#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ROI 均值 GSR 的 netcc 批量重算（解析法，无需 errts/原始数据）。

原理: 对标准化 ROI 时间序列 z_i，回归其等权均值 g = mean_i(z_i) 后的残差相关阵
（偏相关）可由原始相关阵 R 精确解析计算:
    r   = R @ 1            s = 1' R 1
    R_res  = R - r r' / s        P = D^{-1/2} R_res D^{-1/2},  D = diag(R_res)
P 即 "GSR(标准化 ROI 均值)" 后的相关矩阵。

用法:
  # 1) 用真实 errts 验证解析法 == 直接回归（取 3 个有 TS 的数据集）
  python gsr_matrix_analytic.py --validate

  # 2) 对指定 session 的 netcc 批量生成 GSR 矩阵与前后 mean_r
  python gsr_matrix_analytic.py --netcc <file.netcc> [--tag NAME] ...
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from compare_fc_sessions import parse_netcc  # noqa: E402


def empty_rois(R: np.ndarray) -> np.ndarray:
    """全零行（空 ROI，如 ROI 在该 session EPI 内无体素）的索引。"""
    return np.where(np.abs(R).sum(axis=1) == 0)[0]


def gsr_matrix_from_cc(R: np.ndarray) -> np.ndarray:
    """标准化 ROI 均值 GSR 的解析解: 偏相关矩阵。

    空 ROI（全零行）不参与全局均值，输出保持 0 行/0 列（对角 1）。
    """
    R = np.asarray(R, dtype=float)
    ok = np.abs(R).sum(axis=1) > 0
    P = np.zeros_like(R)
    if ok.sum() < R.shape[0]:
        P[np.where(~ok)[0], np.where(~ok)[0]] = 1.0
    sub = R[np.ix_(ok, ok)].copy()
    one = np.ones(sub.shape[0])
    r1 = sub @ one
    s = float(one @ r1)
    R_res = sub - np.outer(r1, r1) / s
    d = np.sqrt(np.abs(np.diag(R_res)))
    Psub = R_res / np.outer(d, d)
    np.fill_diagonal(Psub, 1.0)
    P[np.ix_(ok, ok)] = Psub
    return P


def mean_r_of(M: np.ndarray) -> float:
    """上三角平均（自动跳过空 ROI：非对角全零的行/列）。"""
    off = np.abs(M).sum(axis=1) - np.abs(np.diag(M))
    ok = off > 0
    M = M[np.ix_(ok, ok)]
    iu = np.triu_indices(M.shape[0], 1)
    return float(M[iu].mean())


def direct_gsr_from_ts(ts: np.ndarray) -> np.ndarray:
    """直接在时序上回归标准化 ROI 均值，返回残差相关阵（对照解析解）。"""
    z = (ts - ts.mean(axis=1, keepdims=True)) / ts.std(axis=1, keepdims=True)
    g = z.mean(axis=0)
    X = np.column_stack([g, np.ones(g.size)])
    beta, *_ = np.linalg.lstsq(X, z.T, rcond=None)
    resid = z - (X @ beta).T
    return np.corrcoef(resid)


def validate() -> None:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from fc_denoise_compare import roi_timeseries

    cases = [
        ("081026/ses-post2p5m(重跑)",
         "f:/MRI/project_4/data/081026_post2p5m_origin/work/func_pp/errts.nii.gz",
         "f:/MRI/project_4/data/081026_post2p5m_origin/work/func_pp/sub-081026_epi_D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz"),
        ("100308/ses-pre(膨胀)",
         "e:/MRI/project_4/100308/ses-pre_service/func_pp/errts.nii.gz",
         "e:/MRI/project_4/100308/ses-pre_service/func_pp_gsr/atlas_epi.nii.gz"),
        ("100308/ses-post5m(对照)",
         "e:/MRI/project_4/100308/ses-post5m_service/func_pp/errts.nii.gz",
         "e:/MRI/project_4/100308/ses-post5m_service/func_pp_gsr/atlas_epi.nii.gz"),
    ]
    print(f"{'dataset':<24}{'raw mean_r':>11}{'直接GSR':>10}{'解析GSR':>10}"
          f"{'max|Δ|':>10}{'mean|Δ|':>10}")
    for name, errts, atlas in cases:
        _, ts, _ = roi_timeseries(errts, atlas)
        R = np.corrcoef(ts)
        P_direct = direct_gsr_from_ts(ts)
        P_ana = gsr_matrix_from_cc(R)
        iu = np.triu_indices(R.shape[0], 1)
        d = np.abs(P_direct[iu] - P_ana[iu])
        print(f"{name:<24}{mean_r_of(R):>11.4f}{mean_r_of(P_direct):>10.4f}"
              f"{mean_r_of(P_ana):>10.4f}{d.max():>10.2e}{d.mean():>10.2e}")


def batch(paths: list[str], outdir: Path) -> None:
    outdir.mkdir(parents=True, exist_ok=True)
    print(f"{'netcc':<38}{'n_roi':>6}{'raw mean_r':>11}{'GSR mean_r':>11}"
          f"{'neg%raw':>9}{'neg%gsr':>9}")
    for p in paths:
        p = Path(p)
        labels, R = parse_netcc(str(p))
        P = gsr_matrix_from_cc(R)
        ok = np.abs(R).sum(axis=1) > 0
        if ok.sum() < R.shape[0]:
            miss = [labels[i] for i in np.where(~ok)[0] if i < len(labels)]
            print(f"  [提示] {p.name}: 空 ROI 已排除 {miss}")
        Ru, Pu = R[np.ix_(ok, ok)], P[np.ix_(ok, ok)]
        iu = np.triu_indices(Ru.shape[0], 1)
        print(f"{p.name[-37:]:<38}{R.shape[0]:>6}{mean_r_of(R):>11.4f}"
              f"{mean_r_of(P):>11.4f}"
              f"{100*np.mean(Ru[iu]<0):>9.1f}{100*np.mean(Pu[iu]<0):>9.1f}")
        np.savetxt(outdir / (p.stem + "_gsr_cc.txt"), P, fmt="%.6f",
                   header=" ".join(f"{i+1}:{l}" for i, l in enumerate(labels)))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--validate", action="store_true")
    ap.add_argument("--netcc", nargs="*", default=[])
    ap.add_argument("--outdir",
                    default="f:/MRI/project_4/qc/081026_gsr_batch")
    args = ap.parse_args()
    if args.validate:
        validate()
    if args.netcc:
        batch(args.netcc, Path(args.outdir))
