# -*- coding: utf-8 -*-
"""150222 FC-SC 耦合主分析 — 策略 D: 跨 ses 共识矩阵
- 共同 82 节点(7 ses 交集), 每 ses 内 z 标准化后平均 → 共识 SC/FC
- Spearman/Pearson 耦合 + 置换检验 + 距离控制 + 节点强度耦合
- 图: 散点(按距离着色) / 逐 ses 耦合柱状 / 共识矩阵热图 / 节点强度散点
"""
import sys
import numpy as np
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from scipy.stats import spearmanr, pearsonr
from scipy.cluster.hierarchy import linkage, leaves_list
from scipy.spatial.distance import squareform

sys.path.insert(0, 'f:/MRI/project_4/scripts')
from compare_fc_sessions import parse_netcc

plt.rcParams.update({"font.sans-serif": ["Microsoft YaHei", "SimHei"],
                     "axes.unicode_minus": False, "font.size": 10})
BASE = "e:/MRI/project_4/150222"
SES = ["ses-pre", "ses-post1m", "ses-post2p5m", "ses-post5m",
       "ses-post6m", "ses-post9m", "ses-post11m"]
OUT = "f:/MRI/project_4/qc/150222_sc_fc"


def load(ses):
    nm = [str(l.split("\t")[2]) for l in open(
        f"{BASE}/{ses}/dwi/connectome/nodes_labels.tsv").read().strip().split("\n")[1:]]
    C = np.loadtxt(f"{BASE}/{ses}/dwi/connectome/connectome_count.csv", delimiter=",")
    L = np.loadtxt(f"{BASE}/{ses}/dwi/connectome/connectome_length.csv", delimiter=",")
    lab, R = parse_netcc(f"{BASE}/{ses}/func_pp/sub-150222_epi_D99_atlas_in_NMT_v2.1_sym_05mm_000.netcc")
    return nm, C, L, lab, R


# ---- 1. 共同节点 ----
sets = []
for s in SES:
    nm, C, L, lab, R = load(s)
    sets.append({n for n in nm if n in lab and np.abs(R[lab.index(n)]).sum() > 0})
common = sorted(set.intersection(*sets))
N = len(common)
print(f"共同节点: {N}")

# ---- 2. 逐 ses z 标准化后累积 → 共识 ----
Ssum = np.zeros((N, N)); Fsum = np.zeros((N, N))
Lsum = np.zeros((N, N)); Cnt = np.zeros((N, N))
Psum = np.zeros((N, N))                                  # 有流线的 ses 数
rho_ses = []
edge_pool = {"sc": [], "fc": []}
for ses in SES:
    nm, C, L, lab, R = load(ses)
    isc = [nm.index(n) for n in common]
    ifc = [lab.index(n) for n in common]
    Sc = np.log1p(C[np.ix_(isc, isc)])
    Fc = np.arctanh(np.clip(R[np.ix_(ifc, ifc)], -.999, .999))
    # 距离 = 每条流线平均长度 (length_sum / count); 无流线边取 0 但会在有效边掩码外
    Cc = C[np.ix_(isc, isc)].astype(float)
    Lsum_ = L[np.ix_(isc, isc)].astype(float)
    with np.errstate(divide="ignore", invalid="ignore"):
        Lc = np.log1p(np.where(Cc > 0, Lsum_ / np.maximum(Cc, 1), 0.0))
    ok = np.abs(R[ifc]).sum(1) > 0
    E = ok[:, None] & ok[None, :]                       # 有效边掩码
    iu = np.triu_indices(N, 1)
    em = E[iu]                                          # 上三角有效边
    # ses 内标准化 (仅有效边)
    s_, f_, l_ = Sc[iu][em], Fc[iu][em], Lc[iu][em]
    pos_ = (Cc[iu] > 0)[em]                              # 该边本 ses 是否有流线
    sc_z = (s_ - s_.mean()) / s_.std()
    fc_z = (f_ - f_.mean()) / f_.std()
    l_z = np.where(pos_, (l_ - l_[pos_].mean()) / max(l_[pos_].std(), 1e-8), 0.0)
    rho_ses.append(spearmanr(s_, f_).statistic)
    edge_pool["sc"].append(sc_z); edge_pool["fc"].append(fc_z)
    # 累积到 N x N
    iu_i, iu_j = iu
    for k, (i, j) in enumerate(zip(iu_i[em], iu_j[em])):
        Ssum[i, j] += sc_z[k]; Fsum[i, j] += fc_z[k]; Lsum[i, j] += l_z[k]
        Cnt[i, j] += 1
        Psum[i, j] += int(pos_[k])
Scon = Ssum / np.maximum(Cnt, 1); Fcon = Fsum / np.maximum(Cnt, 1)
Lcon = Lsum / np.maximum(Cnt, 1)
Scon += Scon.T; Fcon += Fcon.T; Lcon += Lcon.T

# ---- 3. 耦合统计 ----
iu = np.triu_indices(N, 1)
sc_e = Scon[iu]; fc_e = Fcon[iu]; dl_e = Lcon[iu]
dmask = Psum[iu] >= 4                                # ≥4 ses 有流线 → 距离分析可用
print(f"距离分析可用边: {int(dmask.sum())} / {len(dmask)}")
rho = spearmanr(sc_e, fc_e).statistic
pear = pearsonr(sc_e, fc_e)[0]
rng = np.random.default_rng(0)
perm = [spearmanr(sc_e, fc_e[rng.permutation(len(fc_e))]).statistic for _ in range(2000)]
p_perm = (np.sum(np.abs(perm) >= abs(rho)) + 1) / 2001


def resid_rank(a, b):
    ra = np.argsort(np.argsort(a)).astype(float)
    rb = np.argsort(np.argsort(b)).astype(float)
    A = np.vstack([rb, np.ones_like(rb)]).T
    return ra - A @ np.linalg.lstsq(A, ra, rcond=None)[0]


rho_dc = pearsonr(resid_rank(sc_e[dmask], dl_e[dmask]),
                  resid_rank(fc_e[dmask], dl_e[dmask]))[0]
rho_dist = spearmanr(sc_e[dmask], dl_e[dmask]).statistic   # SC-距离(混杂检查)
rho_pos = spearmanr(sc_e[dmask], fc_e[dmask]).statistic    # 仅有流线的边
# 节点强度
sc_deg = np.mean(Scon, 1); fc_deg = np.mean(Fcon, 1)
rho_deg = spearmanr(sc_deg, fc_deg).statistic
print(f"共识耦合: Spearman ρ={rho:.3f} (置换 p={p_perm:.4f})  Pearson r={pear:.3f}")
print(f"仅有流线的边: ρ={rho_pos:.3f}   距离控制后: {rho_dc:.3f}   SC-距离(混杂): {rho_dist:.3f}")
print(f"节点强度耦合: ρ={rho_deg:.3f}")
print(f"逐 ses ρ: {[round(x,3) for x in rho_ses]}")

# ---- 4. 可视化 ----
fig = plt.figure(figsize=(15, 11))
gs = fig.add_gridspec(2, 2, hspace=0.3, wspace=0.28)

# (a) 共识散点, 按距离着色
ax = fig.add_subplot(gs[0, 0])
sc_plot = np.expm1(sc_e * np.std(np.log1p(1)) )  # 显示用: 保持 z 单位即可
q = ax.scatter(sc_e, fc_e, c=dl_e, cmap="viridis", s=14, alpha=0.75, edgecolors="none")
cb = fig.colorbar(q, ax=ax, shrink=0.85); cb.set_label("纤维长 (z)")
b1, b0 = np.polyfit(sc_e, fc_e, 1)
xs = np.linspace(sc_e.min(), sc_e.max(), 50)
ax.plot(xs, b1 * xs + b0, "r-", lw=2,
        label=f"线性拟合\nSpearman ρ={rho:.3f}\n置换 p={p_perm:.4f}")
ax.axhline(0, color="k", lw=0.6); ax.axvline(0, color="k", lw=0.6)
ax.set_xlabel("SC: log1p(流线数) 共识 (z)")
ax.set_ylabel("FC: Fisher-z 共识 (z)")
ax.set_title(f"(a) 150222 共识 SC–FC 耦合 (82 节点 × 3321 边)")
ax.legend(fontsize=9)

# (b) 逐 ses 柱状 + 共识线
ax = fig.add_subplot(gs[0, 1])
bars = ax.bar(range(len(SES)), rho_ses, color="#9ecae1", edgecolor="#3182bd",
              label="逐 ses ρ (各自节点)")
ax.axhline(rho, color="#d62728", lw=2, label=f"共识 ρ={rho:.3f} (策略D)")
ax.axhline(0, color="k", lw=0.6)
ax.bar_label(bars, fmt="%.2f", fontsize=8, padding=1)
ax.set_xticks(range(len(SES)), [s.replace("ses-", "") for s in SES], rotation=20)
ax.set_ylabel("Spearman ρ (SC–FC)")
ax.set_title("(b) 逐 session 耦合 vs 共识耦合")
ax.legend(fontsize=9); ax.grid(alpha=0.25, axis="y")

# (c) 节点强度散点
ax = fig.add_subplot(gs[1, 0])
ax.scatter(sc_deg, fc_deg, s=22, alpha=0.8, color="#ff7f0e", edgecolors="none")
for i, n in enumerate(common):
    if abs(fc_deg[i]) > 1.3 or abs(sc_deg[i]) > 1.5:
        ax.annotate(n, (sc_deg[i], fc_deg[i]), fontsize=7)
ax.axhline(0, color="k", lw=0.6); ax.axvline(0, color="k", lw=0.6)
ax.set_xlabel("SC 节点强度 (z)"); ax.set_ylabel("FC 节点强度 (z)")
ax.set_title(f"(c) 节点强度耦合 (枢纽层面)  ρ={rho_deg:.3f}")

# (d) 距离分层耦合
ax = fig.add_subplot(gs[1, 1])
q3 = np.quantile(dl_e[dmask], [0, 1/3, 2/3, 1.0])
strata = [(dmask & (dl_e >= q3[i]) & (dl_e < q3[i+1] if i < 2 else dl_e <= q3[i+1]))
          for i in range(3)]
lab_s = ["短程", "中程", "长程"]
rs = [spearmanr(sc_e[m], fc_e[m]).statistic for m in strata]
bars = ax.bar(lab_s, rs, color=["#3182bd", "#6baed6", "#9ecae1"], edgecolor="#2171b5")
ax.bar_label(bars, fmt="%.3f", fontsize=10, padding=2)
ax.set_ylabel("Spearman ρ (SC–FC)")
ax.set_title(f"(d) 距离分层耦合 (距离控制后 ρ={rho_dc:.3f})")
ax.grid(alpha=0.25, axis="y")

fig.suptitle("150222 FC–SC 耦合分析（策略 D: 7 ses 共识矩阵）", fontsize=14, y=0.995)
fig.savefig(f"{OUT}/consensus_d_summary.png", dpi=130, bbox_inches="tight")

# ---- 共识矩阵热图 ----
D = 1 - np.corrcoef(Scon)
order = leaves_list(linkage(squareform(np.nan_to_num(D, nan=1.0), checks=False),
                            method="average"))
fig2, axes = plt.subplots(1, 3, figsize=(16.5, 5.6))
axes[0].imshow(Scon[np.ix_(order, order)], cmap="viridis", interpolation="nearest")
axes[0].set_title("共识 SC (log1p 流线数, z)")
axes[1].imshow(Fcon[np.ix_(order, order)], cmap="RdBu_r", vmin=-1.2, vmax=1.2,
               interpolation="nearest")
axes[1].set_title("共识 FC (Fisher-z, z)")
axes[2].scatter(sc_e, fc_e, s=8, c=dl_e, cmap="viridis", alpha=0.5, edgecolors="none")
axes[2].set_title(f"SC–FC 边散点 ρ={rho:.3f}")
axes[2].set_xlabel("SC (z)"); axes[2].set_ylabel("FC (z)")
for a in axes[:2]:
    a.set_xticks([]); a.set_yticks([])
fig2.suptitle("150222 共识矩阵（82 节点, 层次聚类排序）", fontsize=13)
fig2.tight_layout(rect=[0, 0, 1, 0.95])
fig2.savefig(f"{OUT}/consensus_d_matrices.png", dpi=130, bbox_inches="tight")

# ---- 保存数字 ----
with open(f"{OUT}/consensus_d_results.txt", "w", encoding="utf-8") as f:
    f.write(f"150222 FC-SC 耦合 (策略D 共识矩阵, {N} 节点)\n")
    f.write(f"Spearman rho = {rho:.4f}  (permutation p = {p_perm:.4f})\n")
    f.write(f"Pearson  r   = {pear:.4f}\n")
    f.write(f"distance-controlled rho = {rho_dc:.4f}\n")
    f.write(f"rho on structural-positive edges = {rho_pos:.4f}\n")
    f.write(f"SC-distance rho = {rho_dist:.4f}\n")
    f.write(f"node-strength rho = {rho_deg:.4f}\n")
    f.write(f"per-ses rho: {[round(x, 3) for x in rho_ses]}\n")
print("saved:", OUT)
