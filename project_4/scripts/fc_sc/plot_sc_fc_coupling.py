# -*- coding: utf-8 -*-
"""FC-SC 耦合分析（150222，7 ses）:
FC(D99, 按名称取 SC 的 96 节点) 上三角  vs  log1p(SC 流线数) 上三角。
- raw / GSR(解析) 两种 FC
- Spearman(主)/Pearson; 含距离控制(偏相关, 距离=log1p(平均纤维长))
"""
import sys
import numpy as np
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from scipy.stats import spearmanr, pearsonr

sys.path.insert(0, 'f:/MRI/project_4/scripts')
from compare_fc_sessions import parse_netcc
from gsr_matrix_analytic import gsr_matrix_from_cc

plt.rcParams.update({
    "font.sans-serif": ["Microsoft YaHei", "SimHei"],
    "axes.unicode_minus": False,
    "font.size": 10,
})
BASE = "e:/MRI/project_4/150222"
SES = ["ses-pre", "ses-post1m", "ses-post2p5m", "ses-post5m", "ses-post6m",
       "ses-post9m", "ses-post11m"]
OUT = "f:/MRI/project_4/qc/150222_sc_fc"


def resid_on_rank(a, b):
    """a 对 b 的秩回归残差（距离控制用）。"""
    ra = np.argsort(np.argsort(a)).astype(float)
    rb = np.argsort(np.argsort(b)).astype(float)
    A = np.vstack([rb, np.ones_like(rb)]).T
    coef, *_ = np.linalg.lstsq(A, ra, rcond=None)
    return ra - A @ coef


# ---- SC (每个 ses): count / length; 各自 nodes_labels.tsv, 按名称对齐 ----
sc_by_ses, dist_by_ses, names_by_ses = {}, {}, {}
for ses in SES:
    C = np.loadtxt(f"{BASE}/{ses}/dwi/connectome/connectome_count.csv", delimiter=",")
    L = np.loadtxt(f"{BASE}/{ses}/dwi/connectome/connectome_length.csv", delimiter=",")
    names = [str(l.split("\t")[2]) for l in
             open(f"{BASE}/{ses}/dwi/connectome/nodes_labels.tsv").read().strip().split("\n")[1:]]
    sc_by_ses[ses] = C
    dist_by_ses[ses] = L
    names_by_ses[ses] = names
    print("SC 节点:", ses, len(names))

# ---- FC (每个 ses, D99 000): 取 96 节点子阵; raw/GSR ----
rows = []
fig, axes = plt.subplots(2, 4, figsize=(19, 9.5))
axes_flat = axes.ravel()
scatter_data = {"raw": ([], []), "gsr": ([], [])}

for si, ses in enumerate(SES):
    lab, Rfull = parse_netcc(f"{BASE}/{ses}/func_pp/sub-150222_epi_D99_atlas_in_NMT_v2.1_sym_05mm_000.netcc")
    # 名称对齐: 该 ses 的 SC 名称 ∩ 该 ses 的 FC 标签
    names_sc = names_by_ses[ses]
    common = [n for n in names_sc if n in lab]
    i_sc = [names_sc.index(n) for n in common]
    i_fc = [lab.index(n) for n in common]
    N = len(common)
    F_raw = Rfull[np.ix_(i_fc, i_fc)]
    # GSR: 全 190 矩阵解析 GSR 后再取子阵（与此前 GSR netcc 口径一致）
    Gfull = gsr_matrix_from_cc(Rfull)
    F_gsr = Gfull[np.ix_(i_fc, i_fc)]
    C = sc_by_ses[ses][np.ix_(i_sc, i_sc)]
    L = dist_by_ses[ses][np.ix_(i_sc, i_sc)]

    # 有效节点: FC 行非空（非对角非全零）
    ok = np.abs(F_raw).sum(axis=1) - np.abs(np.diag(F_raw)) > 0
    Fg = F_gsr[np.ix_(ok, ok)]
    Fr = F_raw[np.ix_(ok, ok)]
    C = C[np.ix_(ok, ok)]
    L = L[np.ix_(ok, ok)]
    m = ok.sum()
    iu_m = np.triu_indices(m, 1)
    fc_r = Fr[iu_m]
    fc_z = np.arctanh(np.clip(fc_r, -0.999, 0.999))
    fc_zg = np.arctanh(np.clip(Fg[iu_m], -0.999, 0.999))
    sc_w = np.log1p(C[iu_m])          # log1p 流线数
    dl = L[iu_m]
    pos = C[iu_m] > 0                 # 距离只对有流线的边有效
    dist = np.log1p(dl[pos])

    s_raw = spearmanr(sc_w, fc_r).statistic
    p_raw = pearsonr(sc_w, fc_z)[0]
    s_gsr = spearmanr(sc_w, fc_zg).statistic
    # 距离控制: 两边对 log(length) 秩回归后相关
    r_raw_resid = resid_on_rank(fc_r[pos], dist)
    sc_resid = resid_on_rank(sc_w[pos], dist)
    s_raw_dc = pearsonr(sc_resid, r_raw_resid)[0]
    r_gsr_resid = resid_on_rank(fc_zg[pos], dist)
    s_gsr_dc = pearsonr(sc_resid, r_gsr_resid)[0]
    rows.append((ses, m, s_raw, p_raw, s_gsr, s_raw_dc, s_gsr_dc))

    # 散点 (raw)
    ax = axes_flat[si]
    ax.scatter(sc_w, fc_r, s=4, alpha=0.35, color="#1f77b4", edgecolors="none")
    ax.set_title(f"{ses}  ρ={s_raw:.2f} (dc {s_raw_dc:.2f})", fontsize=11)
    ax.set_xlabel("log1p(SC 流线数)")
    if si % 4 == 0:
        ax.set_ylabel("FC (raw r)")
    ax.axhline(0, color="k", lw=0.5)
    scatter_data["raw"][0].append(sc_w)
    scatter_data["raw"][1].append(fc_r)
    scatter_data["gsr"][0].append(sc_w)
    scatter_data["gsr"][1].append(fc_zg)

# 第8格: 汇总散点 + 耦合柱状
ax = axes_flat[7]
sc_all = np.concatenate(scatter_data["raw"][0])
fc_all = np.concatenate(scatter_data["raw"][1])
ax.scatter(sc_all, fc_all, s=3, alpha=0.15, color="#1f77b4", edgecolors="none")
s_all = spearmanr(sc_all, fc_all).statistic
ax.set_title(f"{len(SES)} ses 汇总  ρ={s_all:.2f}", fontsize=11)
ax.set_xlabel("log1p(SC 流线数)")
fig.suptitle("150222 FC-SC 耦合: 96 共同节点 (D99), FC(raw) × log1p(SC)", fontsize=14)
fig.tight_layout(rect=[0, 0.02, 1, 0.97])
fig.savefig(f"{OUT}/sc_fc_scatter.png", dpi=130, bbox_inches="tight")

# ---- 柱状图: 各 ses 耦合强度 ----
fig2, ax2 = plt.subplots(figsize=(11, 5))
x = np.arange(len(SES))
w = 0.2
b1 = ax2.bar(x - 1.5*w, [r[2] for r in rows], w, label="Spearman(raw FC)", color="#1f77b4")
b2 = ax2.bar(x - 0.5*w, [r[4] for r in rows], w, label="Spearman(GSR FC)", color="#ff7f0e")
b3 = ax2.bar(x + 0.5*w, [r[5] for r in rows], w, label="距离控制(raw)", color="#2ca02c")
b4 = ax2.bar(x + 1.5*w, [r[6] for r in rows], w, label="距离控制(GSR)", color="#d62728")
for bs in (b1, b2, b3, b4):
    ax2.bar_label(bs, fmt="%.2f", fontsize=8, padding=1)
ax2.set_xticks(x, SES, rotation=15)
ax2.set_ylabel("FC-SC 相关 (Spearman ρ)")
ax2.set_title("150222 各 session 的 FC-SC 耦合强度（96 节点）")
ax2.legend(ncol=4, fontsize=9)
ax2.axhline(0, color="k", lw=0.6)
ax2.grid(alpha=0.25, axis="y")
fig2.tight_layout()
fig2.savefig(f"{OUT}/sc_fc_coupling_bars.png", dpi=130, bbox_inches="tight")

print(f"\n{'ses':<12}{'n':>4}{'ρraw':>8}{'Pear':>8}{'ρgsr':>8}{'dc_raw':>8}{'dc_gsr':>8}")
for r in rows:
    print(f"{r[0]:<12}{r[1]:>4}{r[2]:>8.3f}{r[3]:>8.3f}{r[4]:>8.3f}{r[5]:>8.3f}{r[6]:>8.3f}")
means = np.array([[r[2], r[4], r[5], r[6]] for r in rows]).mean(axis=0)
print(f"{'平均':<12}{'':>4}{means[0]:>8.3f}{'':>8}{means[1]:>8.3f}{means[2]:>8.3f}{means[3]:>8.3f}")
print("saved:", OUT)
