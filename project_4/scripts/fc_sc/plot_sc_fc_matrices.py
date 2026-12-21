# -*- coding: utf-8 -*-
"""FC-SC 矩阵图: 每 ses 一行, FC(raw)/FC(GSR)/SC(log1p) 三列。
节点按跨 ses 平均 SC 的层次聚类统一排序。"""
import sys
import numpy as np
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from scipy.cluster.hierarchy import linkage, leaves_list
from scipy.spatial.distance import squareform

sys.path.insert(0, 'f:/MRI/project_4/scripts')
from compare_fc_sessions import parse_netcc
from gsr_matrix_analytic import gsr_matrix_from_cc

plt.rcParams.update({"font.sans-serif": ["Microsoft YaHei", "SimHei"],
                     "axes.unicode_minus": False, "font.size": 9})
BASE = "e:/MRI/project_4/150222"
SES = ["ses-pre", "ses-post1m", "ses-post2p5m", "ses-post5m", "ses-post6m",
       "ses-post9m", "ses-post11m"]
OUT = "f:/MRI/project_4/qc/150222_sc_fc"

# ---- 载入 SC/FC, 名称对齐 ----
data = {}
all_names = set()
for ses in SES:
    C = np.loadtxt(f"{BASE}/{ses}/dwi/connectome/connectome_count.csv", delimiter=",")
    names_sc = [str(l.split("\t")[2]) for l in
                open(f"{BASE}/{ses}/dwi/connectome/nodes_labels.tsv").read().strip().split("\n")[1:]]
    lab, Rfull = parse_netcc(f"{BASE}/{ses}/func_pp/sub-150222_epi_D99_atlas_in_NMT_v2.1_sym_05mm_000.netcc")
    common = [n for n in names_sc if n in lab]
    i_sc = [names_sc.index(n) for n in common]
    i_fc = [lab.index(n) for n in common]
    Gfull = gsr_matrix_from_cc(Rfull)
    data[ses] = dict(names=common,
                     FC=Rfull[np.ix_(i_fc, i_fc)],
                     FCg=Gfull[np.ix_(i_fc, i_fc)],
                     SC=np.log1p(C[np.ix_(i_sc, i_sc)]))
    all_names.update(common)

# ---- 跨 ses 平均 SC (按名称填), 层次聚类得全局顺序 ----
names_all = sorted(all_names)
k = {n: i for i, n in enumerate(names_all)}
M = np.zeros((len(names_all), len(names_all)))
cnt = np.zeros_like(M)
for ses in SES:
    d = data[ses]
    for i, ni in enumerate(d["names"]):
        for j, nj in enumerate(d["names"]):
            M[k[ni], k[nj]] += d["SC"][i, j]
            cnt[k[ni], k[nj]] += 1
M[cnt > 0] /= cnt[cnt > 0]
np.fill_diagonal(M, 0)
D = 1 - np.corrcoef(M)                      # 行模式相似度
D = np.nan_to_num(D, nan=1.0)
order = leaves_list(linkage(squareform(D, checks=False), method="average"))
names_ord = [names_all[i] for i in order]

# ---- 画图: 5 ses x 3 矩阵 ----
fig, axes = plt.subplots(len(SES), 3, figsize=(15.5, 23))
cmap = "RdBu_r"
for r, ses in enumerate(SES):
    d = data[ses]
    sub = [names_ord.index(n) for n in d["names"]]      # 该 ses 在全局顺序中的位置
    order_local = np.argsort(sub)                        # 按全局顺序排
    for c, (key, ttl, sym, vmax) in enumerate([
            ("FC", "FC raw (r)", True, 0.6),
            ("FCg", "FC GSR (r)", True, 0.6),
            ("SC", "SC log1p(流线数)", False, 6.0)]):
        X = d[key][np.ix_(order_local, order_local)]
        im = axes[r, c].imshow(X, cmap=cmap, vmin=-vmax if sym else 0,
                               vmax=vmax, interpolation="nearest")
        if sym:
            im.set_cmap("RdBu_r")
        axes[r, c].set_title(f"{ses}  {ttl}", fontsize=10)
        axes[r, c].set_xticks([]); axes[r, c].set_yticks([])
        if c == 2:
            im.set_cmap("viridis")
fig.suptitle("150222 FC-SC 矩阵对比 (D99 共同节点, 层次聚类排序)\n左: FC raw | 中: FC GSR | 右: SC log1p", fontsize=13)
fig.tight_layout(rect=[0, 0, 1, 0.97])
fig.savefig(f"{OUT}/sc_fc_matrices.png", dpi=120, bbox_inches="tight")

# 各列 colorbar 单独补
fig2, axs = plt.subplots(1, 3, figsize=(9, 1.2))
for ax, (ttl, cm, vmin, vmax) in zip(axs, [
        ("FC raw / GSR", "RdBu_r", -0.6, 0.6),
        ("SC log1p", "viridis", 0, 6), ("", None, 0, 0)]):
    if cm:
        fig2.colorbar(plt.cm.ScalarMappable(plt.Normalize(vmin, vmax), cmap=cm),
                      cax=ax, orientation="horizontal").set_label(ttl)
fig2.savefig(f"{OUT}/sc_fc_matrices_cbar.png", dpi=120, bbox_inches="tight")
print("saved:", OUT)
print("全局节点数:", len(names_all), "| 各 ses:", {s: len(data[s]["names"]) for s in SES})
