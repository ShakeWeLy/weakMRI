#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""跨 session 的 FC（3dNetCorr .netcc）对比分析。

用途：某只动物某 session 的 FC 与其他 session 不一致时，快速定位差异来源。
输出：终端摘要 + qc/<id>_fc_review/ 下的对比图（相似度热图、分布、差异矩阵、top ROI）。

用法:
  python compare_fc_sessions.py --id 081026 --root E:/MRI/project_4 --flag ses-post2p5m
"""
from __future__ import annotations

import argparse
import glob
import os
from pathlib import Path

import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt


def parse_netcc(path: str) -> tuple[list[str], np.ndarray]:
    """返回 (roi_labels, CC 相关矩阵)。只取第一块矩阵（# CC = 全相关）。"""
    labels: list[str] = []
    rows: list[list[float]] = []
    n_roi = None
    in_cc = False
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            s = line.strip()
            if s.startswith("#"):
                if "Number of network ROIs" in s:
                    n_roi = int(s.split()[1])
                if s == "# CC":
                    in_cc = True
                    rows = []
                elif in_cc:
                    in_cc = False   # 第二块矩阵（# FZ 等）开始，收工
                continue
            if not s:
                continue
            if not in_cc and not labels:
                parts = s.split("\t")
                if len(parts) > 1:
                    labels = [p.strip() for p in parts if p.strip()]
                continue
            if in_cc:
                vals = [float(x) for x in s.split()]
                if len(vals) > 1:
                    rows.append(vals)
    M = np.array(rows, dtype=float)
    if M.ndim != 2:
        raise ValueError(f"矩阵解析失败: {path}")
    if n_roi and M.shape[0] != n_roi:
        raise ValueError(f"矩阵尺寸异常 {M.shape} != {n_roi}: {path}")
    return labels, M


def offdiag_z(M: np.ndarray) -> np.ndarray:
    iu = np.triu_indices_from(M, k=1)
    z = np.arctanh(np.clip(M[iu], -0.999999, 0.999999))
    return z


def motion_stats(res_dir: Path) -> dict:
    out = {}
    enf = sorted(res_dir.glob("motion_*enorm.1D"))
    if enf:
        e = np.loadtxt(enf[0]).ravel()
        out["n_tr"] = int(e.size)
        out["FD_mean"] = float(np.mean(e))
        out["FD_median"] = float(np.median(e))
        out["FD_p95"] = float(np.percentile(e, 95))
        out["FD_frac_gt0.3"] = float(np.mean(e > 0.3))
    cen = sorted(res_dir.glob("censor_*combined*.1D"))
    if cen:
        c = np.loadtxt(cen[0]).ravel()
        out["kept_tr"] = int(c.sum())
        out["censored_tr"] = int((c < 0.5).sum())
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--id", default="081026")
    ap.add_argument("--root", default="E:/MRI/project_4")
    ap.add_argument("--atlas-tag", default="D99_atlas_in_NMT_v2.1_sym_05mm_000")
    ap.add_argument("--flag", default="", help="重点 session（如 ses-post2p5m）")
    ap.add_argument("--outdir", default="")
    args = ap.parse_args()

    root = Path(args.root) / args.id
    ses_dirs = sorted([d for d in root.glob("ses-*") if (d / "func_pp").is_dir()])
    if not ses_dirs:
        raise SystemExit(f"没找到 session: {root}")

    labels = None
    mats: dict[str, np.ndarray] = {}
    motion: dict[str, dict] = {}
    for d in ses_dirs:
        nc = sorted((d / "func_pp").glob(f"*_{args.atlas_tag}.netcc"))
        if not nc:
            print(f"[WARN] {d.name}: 无 netcc")
            continue
        labels, M = parse_netcc(str(nc[0]))
        mats[d.name] = M
        rd = sorted((d / "func_rest").glob("*.results"))
        if rd:
            motion[d.name] = motion_stats(rd[0])

    names = list(mats.keys())
    print(f"== {args.id} FC 对比（{args.atlas_tag}, {M.shape[0]} ROI，{len(names)} 个 session）==")

    print("\n-- 基本量 --")
    print(f"{'session':<14}{'mean_r':>9}{'med_r':>9}{'std_r':>9}{'neg%':>8}{'FD_mean':>9}{'FD_p95':>8}{'kept':>7}{'n_tr':>7}")
    for n in names:
        M = mats[n]
        iu = np.triu_indices_from(M, k=1)
        v = M[iu]
        mo = motion.get(n, {})
        print(f"{n:<14}{v.mean():>9.4f}{np.median(v):>9.4f}{v.std():>9.4f}"
              f"{100*np.mean(v<0):>8.1f}{mo.get('FD_mean', float('nan')):>9.4f}"
              f"{mo.get('FD_p95', float('nan')):>8.3f}{mo.get('kept_tr', -1):>7d}{mo.get('n_tr', -1):>7d}")

    # session 间相似度（Fisher z off-diag 相关）
    zs = {n: offdiag_z(mats[n]) for n in names}
    K = len(names)
    S = np.eye(K)
    for i in range(K):
        for j in range(i + 1, K):
            r = float(np.corrcoef(zs[names[i]], zs[names[j]])[0, 1])
            S[i, j] = S[j, i] = r
    print("\n-- session 间 FC 相似度（off-diag Fisher-z 相关）--")
    print(" " * 12 + "".join(f"{n.replace('ses-',''):>11}" for n in names))
    for i, n in enumerate(names):
        print(f"{n:<12}" + "".join(f"{S[i, j]:>11.4f}" for j in range(K)))

    # 重点 session vs 其他
    flag = args.flag or ""
    if flag not in mats:
        # 默认挑与其余平均相似度最低的
        mean_s = [(S[i, np.arange(K) != i].mean(), names[i]) for i in range(K)]
        mean_s.sort()
        flag = mean_s[0][1]
        print(f"\n（未指定 --flag，自动选与其他 session 平均相似度最低的：{flag}）")
    others = [n for n in names if n != flag]
    z_others = np.mean([zs[n] for n in others], axis=0)
    d = zs[flag] - z_others
    print(f"\n-- {flag} vs 其他均值 --")
    print(f"差异 z: mean={d.mean():+.4f}  |d|mean={np.abs(d).mean():.4f}  p99|d|={np.percentile(np.abs(d),99):.4f}")

    # ROI 级：每个 ROI 的平均 |Δz|
    n_roi = mats[flag].shape[0]
    iu = np.triu_indices(n_roi, k=1)
    D = np.zeros((n_roi, n_roi))
    D[iu] = d
    D = D + D.T
    roi_score = np.abs(D).mean(axis=1)
    order = np.argsort(-roi_score)[:15]
    print("\n差异最大的 15 个 ROI（|Δz| 对其余 ROI 平均）:")
    for r in order:
        lab = labels[r] if labels and r < len(labels) else str(r)
        print(f"  {lab:<14} {roi_score[r]:.4f}")

    # 出图
    outdir = Path(args.outdir) if args.outdir else Path("F:/MRI/project_4/qc") / f"{args.id}_fc_review"
    outdir.mkdir(parents=True, exist_ok=True)

    fig, axes = plt.subplots(1, 2, figsize=(13, 5))
    im = axes[0].imshow(S, vmin=0.6, vmax=1.0, cmap="viridis")
    axes[0].set_xticks(range(K)); axes[0].set_xticklabels([n.replace("ses-", "") for n in names], rotation=45, ha="right")
    axes[0].set_yticks(range(K)); axes[0].set_yticklabels([n.replace("ses-", "") for n in names])
    axes[0].set_title(f"{args.id}: FC similarity (Fisher-z off-diag)")
    fig.colorbar(im, ax=axes[0], fraction=0.046)
    for i in range(K):
        for j in range(K):
            axes[0].text(j, i, f"{S[i,j]:.3f}", ha="center", va="center", fontsize=8,
                         color="white" if S[i, j] < 0.85 else "black")

    for n in names:
        v = mats[n][np.triu_indices_from(mats[n], k=1)]
        axes[1].hist(v, bins=80, histtype="step", density=True,
                     label=n.replace("ses-", "") + ("  <<FLAG" if n == flag else ""))
    axes[1].set_xlabel("r"); axes[1].set_ylabel("density"); axes[1].legend(fontsize=8)
    axes[1].set_title("FC value distributions")
    plt.tight_layout()
    fig.savefig(outdir / "fc_sessions_overview.png", dpi=140, bbox_inches="tight")
    plt.close(fig)

    fig, axes = plt.subplots(1, 2, figsize=(13, 5.5))
    im = axes[0].imshow(D, vmin=-0.4, vmax=0.4, cmap="RdBu_r")
    axes[0].set_title(f"{flag} - others(mean)  Δz")
    fig.colorbar(im, ax=axes[0], fraction=0.046)
    axes[1].barh([labels[r] if labels else str(r) for r in order][::-1], roi_score[order][::-1], color="#c44")
    axes[1].set_title(f"top ROI |Δz| ({flag})")
    plt.tight_layout()
    fig.savefig(outdir / f"fc_{flag}_diff.png", dpi=140, bbox_inches="tight")
    plt.close(fig)

    np.savetxt(outdir / "fc_similarity.csv", S, delimiter=",", header=",".join(names), comments="")
    print(f"\n图与矩阵 -> {outdir}")


if __name__ == "__main__":
    main()
