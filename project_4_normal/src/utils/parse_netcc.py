#!/usr/bin/env python3
"""AFNI .netcc / MRtrix connectome 读取 + 解析 GSR。

库用法:  from parse_netcc import read_netcc, gsr_from_cc, read_sc, mean_offdiag
命令行:  python parse_netcc.py <func_pp 目录>   → 各图谱 raw/GSR 的 mean r
"""
import sys
from pathlib import Path

import numpy as np


def read_netcc(path) -> tuple[list[str], np.ndarray]:
    """返回 (ROI 标签, CC 矩阵)。只取 '# CC' 块。"""
    labels, rows, in_cc = [], [], False
    for line in Path(path).read_text(encoding="utf-8", errors="replace").splitlines():
        s = line.strip()
        if s.startswith("#"):
            in_cc = s == "# CC"
            continue
        if not s:
            continue
        if not labels and not in_cc:
            labels = [p.strip() for p in s.split("\t") if p.strip()]
        elif in_cc:
            rows.append([float(x) for x in s.split()])
    return labels, np.array(rows)


def gsr_from_cc(R: np.ndarray) -> np.ndarray:
    """标准化 ROI 均值 GSR 的解析解：P = D^-1/2 (R - r r'/s) D^-1/2，r=R·1，s=1'R1。
    空 ROI（全零行）不参与全局均值。与在时间序列上直接回归 ROI 均值等价。"""
    R = np.asarray(R, float)
    ok = np.abs(R).sum(1) > 0
    P = np.eye(len(R))
    sub = R[np.ix_(ok, ok)]
    r = sub.sum(1)
    res = sub - np.outer(r, r) / r.sum()
    d = np.sqrt(np.abs(np.diag(res)))
    Psub = res / np.outer(d, d)
    np.fill_diagonal(Psub, 1.0)
    P[np.ix_(ok, ok)] = Psub
    return P


def read_sc(conn_dir, kind="count") -> tuple[list[str], np.ndarray]:
    """读 ss7 输出：(节点名, 矩阵)；kind = count / length / fa。"""
    conn_dir = Path(conn_dir)
    C = np.loadtxt(conn_dir / f"connectome_{kind}.csv", delimiter=",")
    names = [ln.split("\t")[2] for ln in (conn_dir / "nodes_labels.tsv").read_text(encoding="utf-8").splitlines()[1:]]
    return names, C


def mean_offdiag(M: np.ndarray) -> float:
    iu = np.triu_indices_from(M, 1)
    v = M[iu]
    return float(v[v != 0].mean()) if np.any(v != 0) else float("nan")


def align(names_a, A, names_b, B):
    """按共同 ROI 名对齐两个矩阵 → (A', B', 共同名)。"""
    common = [n for n in names_a if n in names_b]
    ia = [names_a.index(n) for n in common]
    ib = [names_b.index(n) for n in common]
    return A[np.ix_(ia, ia)], B[np.ix_(ib, ib)], common


if __name__ == "__main__":
    pp = Path(sys.argv[1])
    print("atlas\tn_roi\tmean_r_raw\tmean_r_gsr(afni)\tmean_r_gsr(analytic)")
    for f in sorted(pp.glob("*_000.netcc")):
        if "_gsr_" in f.name:
            continue
        lab, R = read_netcc(f)
        g = f.with_name(f.name.replace("_000", "_gsr_000"))
        rg = mean_offdiag(read_netcc(g)[1]) if g.exists() else float("nan")
        print(f"{f.name.split('_')[0]}\t{len(lab)}\t{mean_offdiag(R):.3f}\t{rg:.3f}\t{mean_offdiag(gsr_from_cc(R)):.3f}")
