# -*- coding: utf-8 -*-
"""150222: FC-SC 耦合的节点处理策略对比
A 每 ses 自有节点: 各自最大节点集
B 共同82节点逐 ses: 固定节点集
C 共同82节点边池化: 7 ses 边拼接后算单个 rho
D 共识矩阵: 跨 ses 平均 FC(z) / SC(z) 后单个 rho
"""
import sys
import numpy as np
from scipy.stats import spearmanr

sys.path.insert(0, 'f:/MRI/project_4/scripts')
from compare_fc_sessions import parse_netcc

BASE = "e:/MRI/project_4/150222"
SES = ["ses-pre", "ses-post1m", "ses-post2p5m", "ses-post5m",
       "ses-post6m", "ses-post9m", "ses-post11m"]


def load(ses):
    nm = [str(l.split("\t")[2]) for l in open(
        f"{BASE}/{ses}/dwi/connectome/nodes_labels.tsv").read().strip().split("\n")[1:]]
    C = np.loadtxt(f"{BASE}/{ses}/dwi/connectome/connectome_count.csv", delimiter=",")
    lab, R = parse_netcc(f"{BASE}/{ses}/func_pp/sub-150222_epi_D99_atlas_in_NMT_v2.1_sym_05mm_000.netcc")
    com = [n for n in nm if n in lab]
    isc = [nm.index(n) for n in com]
    ifc = [lab.index(n) for n in com]
    ok = np.abs(R[ifc]).sum(1) > 0                      # 非空 ROI
    return com, C[isc][:, isc], R[ifc][:, ifc], ok


# A: 自有节点
print("A 每 ses 自有节点:")
rhoA = []
for s in SES:
    com, C, R, ok = load(s)
    C, R = C[ok][:, ok], R[ok][:, ok]
    iu = np.triu_indices(ok.sum(), 1)
    r = spearmanr(np.log1p(C[iu]), R[iu]).statistic
    rhoA.append(r)
    print(f"   {s:<14} n={ok.sum():>3}  ρ={r:.3f}")
print(f"   → 均值 {np.mean(rhoA):.3f} ± {np.std(rhoA):.3f}\n")

# 共同节点
sets = [set(load(s)[0]) for s in SES]
common = sorted(set.intersection(*sets))
print(f"共同节点: {len(common)}")

# B: 共同节点逐 ses
print("B 共同节点逐 ses:")
rhoB = []
for s in SES:
    com, C, R, ok = load(s)
    idx = [com.index(n) for n in common]
    C, R = C[idx][:, idx], R[idx][:, idx]
    o = np.abs(R).sum(1) > 0
    C, R = C[o][:, o], R[o][:, o]
    iu = np.triu_indices(o.sum(), 1)
    r = spearmanr(np.log1p(C[iu]), R[iu]).statistic
    rhoB.append(r)
    print(f"   {s:<14} ρ={r:.3f}")
print(f"   → 均值 {np.mean(rhoB):.3f} ± {np.std(rhoB):.3f}\n")

# C: 边池化 (共同节点, 每 ses 边内 z 标准化后拼接)
sc_all, fc_all = [], []
for s in SES:
    com, C, R, ok = load(s)
    idx = [com.index(n) for n in common]
    C, R = C[idx][:, idx], R[idx][:, idx]
    o = np.abs(R).sum(1) > 0
    C, R = C[o][:, o], R[o][:, o]
    iu = np.triu_indices(o.sum(), 1)
    sc = np.log1p(C[iu]); fc = np.arctanh(np.clip(R[iu], -.999, .999))
    sc_all.append((sc - sc.mean()) / sc.std())          # ses 内标准化
    fc_all.append((fc - fc.mean()) / fc.std())
sc_all = np.concatenate(sc_all); fc_all = np.concatenate(fc_all)
rhoC = spearmanr(sc_all, fc_all).statistic
print(f"C 边池化({sc_all.size} 条, ses内z): ρ={rhoC:.3f}\n")

# D: 共识矩阵 (共同节点, 跨 ses 平均)
Sc, Fc, n = [], [], 0
for s in SES:
    com, C, R, ok = load(s)
    idx = [com.index(n) for n in common]
    C, R = C[idx][:, idx], R[idx][:, idx]
    iu = np.triu_indices(len(common), 1)
    sc = np.log1p(C[iu]); fc = np.arctanh(np.clip(R[iu], -.999, .999))
    Sc.append((sc - sc.mean()) / sc.std())
    Fc.append((fc - fc.mean()) / fc.std())
Scm = np.mean(Sc, 0); Fcm = np.mean(Fc, 0)
rhoD = spearmanr(Scm, Fcm).statistic
print(f"D 共识矩阵(7ses平均): ρ={rhoD:.3f}")

print("\n==== 汇总 ====")
print(f"A 自有节点均值:      {np.mean(rhoA):.3f}")
print(f"B 共同82逐ses均值:   {np.mean(rhoB):.3f}")
print(f"C 边池化:            {rhoC:.3f}")
print(f"D 共识矩阵:          {rhoD:.3f}")
