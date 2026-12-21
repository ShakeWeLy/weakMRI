#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""对比几种去噪方案对 ROI 功能连接（FC）全局抬高的抑制效果。

用法:
  python fc_denoise_compare.py --sess /e/MRI/project_4/100308/ses-pre_service
  python fc_denoise_compare.py --sess ... [--tr 1.5] [--bp 0.01 0.1]

读取 <sess>/func_pp_gsr/{errts_gsr 之前的 errts, atlas_epi}（04b 产物），
在 ROI 平均时间序列层面做 raw / GSR / 带通 / PCA 的组合，报告各自 mean_r。
"""
from __future__ import annotations

import argparse
from pathlib import Path

import numpy as np
import nibabel as nib


def roi_timeseries(errts: str, atlas: str):
    e = nib.load(errts)
    a = nib.load(atlas)
    d = np.asanyarray(e.dataobj, dtype=np.float32)      # X,Y,Z,T
    lab = np.asanyarray(a.dataobj).astype(np.int32)
    V = d.reshape(-1, d.shape[-1])                       # V,T
    L = lab.reshape(-1)
    keep = L > 0
    V, L = V[keep], L[keep]
    ids = np.unique(L)
    ts = np.zeros((ids.size, V.shape[1]), dtype=np.float64)
    for i, k in enumerate(ids):
        ts[i] = V[L == k].mean(axis=0)
    # 丢掉空 ROI（全 0 / 零方差），否则 np.corrcoef 出 NaN
    ok = ts.std(axis=1) > 1e-8
    ts = ts[ok]
    ids = ids[ok]
    return ids, ts, float(e.header.get_zooms()[3])


def regress(ts: np.ndarray, nuis: np.ndarray) -> np.ndarray:
    """把 nuis（T×p，含常数）从每个 ROI（行）回归掉。"""
    X = np.column_stack([nuis, np.ones(nuis.shape[0])])
    beta, *_ = np.linalg.lstsq(X, ts.T, rcond=None)
    return ts - (X @ beta).T


def bandpass(ts: np.ndarray, tr: float, lo: float, hi: float) -> np.ndarray:
    T = ts.shape[1]
    F = np.fft.rfft(ts, axis=1)
    fr = np.fft.rfftfreq(T, tr)
    F[:, (fr < lo) | (fr > hi)] = 0
    return np.fft.irfft(F, n=T, axis=1)


def pca_nuis(ts: np.ndarray, k: int) -> np.ndarray:
    """ROI×T 的前 k 个主成分（时间维），作为空间共享成分的代理。"""
    X = ts - ts.mean(axis=1, keepdims=True)
    U, S, Vt = np.linalg.svd(X, full_matrices=False)
    return Vt[:k].T          # T×k


def fc_stats(ts: np.ndarray):
    C = np.corrcoef(ts)
    v = C[np.triu_indices_from(C, 1)]
    return v.mean(), np.median(v), 100.0 * np.mean(v < 0)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sess", required=True)
    ap.add_argument("--errts", default="")
    ap.add_argument("--atlas", default="")
    ap.add_argument("--tr", type=float, default=0.0)
    ap.add_argument("--bp", nargs=2, type=float, default=[0.01, 0.1])
    ap.add_argument("--pca", type=int, nargs="*", default=[3, 5])
    args = ap.parse_args()

    sess = Path(args.sess)
    errts = args.errts
    if not errts:
        cands = [sess / "func_pp" / "errts.nii.gz", *sorted((sess / "func_rest").glob("*.results/errts*.HEAD"))]
        errts = next(str(c) for c in cands if Path(c).exists())
    atlas = args.atlas or str(sess / "func_pp_gsr" / "atlas_epi.nii.gz")

    ids, ts, tr = roi_timeseries(errts, atlas)
    tr = args.tr or (tr if tr > 0 else 1.5)
    g = ts.mean(axis=0)                       # 全局（ROI 平均）信号
    gts_path = sess / "func_pp_gsr" / "gts.1D"
    gts = np.loadtxt(gts_path).ravel()[: ts.shape[1]] if gts_path.exists() else None
    lo, hi = args.bp

    variants = {}
    variants["raw"] = ts
    variants["GSR(体素全局)"] = regress(ts, gts[:, None]) if gts is not None else None
    variants["GSR(ROI均值)"] = regress(ts, g[:, None])
    variants[f"BP {lo}-{hi}Hz"] = bandpass(ts, tr, lo, hi)
    variants[f"GSR(体素)+BP"] = bandpass(variants["GSR(体素全局)"], tr, lo, hi) if gts is not None else None
    for k in args.pca:
        variants[f"PCA{k}"] = regress(ts, pca_nuis(ts, k))
        base = variants["GSR(体素全局)"] if gts is not None else ts
        variants[f"GSR(体素)+PCA{k}"] = regress(base, pca_nuis(base, k))
        bp = variants[f"GSR(体素)+BP"]
        if bp is not None:
            variants[f"GSR(体素)+BP+PCA{k}"] = regress(bp, pca_nuis(bp, k))

    print(f"== 去噪方案对比: {sess.name}  ({errts}) ==")
    print(f"ROI 数={ids.size}  T={ts.shape[1]}  TR={tr}s  全局信号 SD={g.std():.4f}"
          f"  gts可用={'yes' if gts is not None else 'no'}")
    print(f"{'variant':<20}{'mean_r':>9}{'med_r':>9}{'neg%':>8}")
    for name, v in variants.items():
        if v is None:
            print(f"{name:<20}{'-':>9}{'-':>9}{'-':>8}")
            continue
        m, md, ng = fc_stats(v)
        print(f"{name:<20}{m:>9.4f}{md:>9.4f}{ng:>8.1f}")


if __name__ == "__main__":
    main()
