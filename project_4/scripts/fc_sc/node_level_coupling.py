# -*- coding: utf-8 -*-
"""150222 FC-SC 节点水平耦合 (策略D 共识矩阵, 82 节点)
1) 逐节点剖面耦合: 每节点 i, rho_i = Spearman(SC[i,-i], FC[i,-i]) → 82 个值
2) 节点强度耦合: (SC 强度, FC 强度) 82 对
3) 逐节点显著性: 节点内剖面置换(1000) + BH-FDR
4) 图: 节点耦合柱状(按系统着色) / 耦合 vs 强度 / 节点大小混杂检查
"""
import sys
import numpy as np
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from scipy.stats import spearmanr

sys.path.insert(0, 'f:/MRI/project_4/scripts')
from compare_fc_sessions import parse_netcc

plt.rcParams.update({"font.sans-serif": ["Microsoft YaHei", "SimHei"],
                     "axes.unicode_minus": False, "font.size": 10})
BASE = "e:/MRI/project_4/150222"
SES = ["ses-pre", "ses-post1m", "ses-post2p5m", "ses-post5m",
       "ses-post6m", "ses-post9m", "ses-post11m"]
OUT = "f:/MRI/project_4/qc/150222_sc_fc"

GROUP = {}
def g(sysname, *names):
    for n in names:
        GROUP[n] = sysname
g("视觉", "V1","V2","V3v","V3A","V4","V4v","MT","MST","FST","TEO","V6","V6Ad","V6Av","PIP","TFO","V2_or_v23b?","v23b")
g("听觉", "A1","Bmc","Bpc","CM","Ri","ML","RM","Tpt","TAa","TPO","CPB")
g("体感运动", "3a/b","1-2","F1_(4)","F2_(6DR/6DC)","F3","F4","F5_(6Va/6Vb)","SII","PrCO")
g("顶叶眼区", "5_(PE)","5_(PEc)","5_(PEa)","7a_(Opt/PG)","7b_(PFG/PF)","7m_(PGm)","LIPd","LIPv","VIP","MIP","AIP","IPa","PGa","7op")
g("颞叶高级", "TEav","TEpd","TEpv","TEm","TEa","AL","EI","ECL","R")
g("前额扣带", "23a","23b","23c","24b'","24c'","29","30","31","35","proS","PL","PM","TF","preS","LOP","Sub")
g("内侧颞叶", "CA1","CA3","CA4","DG","EC","PI","OT","36c")
g("皮层下", "Striatum","Claustrum","GPe/GPi","SNr/c","LGNp","ABmc","ABpc","Id","Ig","Bi","CL")
g("小脑", "Cerebellum")
SYS_ORDER = ["视觉","听觉","体感运动","顶叶眼区","颞叶高级","前额扣带","内侧颞叶","皮层下","小脑"]
COLORS = dict(zip(SYS_ORDER, ["#1f77b4","#2ca02c","#d62728","#9467bd",
                              "#8c564b","#e377c2","#7f7f7f","#bcbd22","#17becf"]))


def load(ses):
    nm = [str(l.split("\t")[2]) for l in open(
        f"{BASE}/{ses}/dwi/connectome/nodes_labels.tsv").read().strip().split("\n")[1:]]
    vox = {str(r[2]): int(r[3]) for r in
           (l.split("\t") for l in open(f"{BASE}/{ses}/dwi/connectome/nodes_labels.tsv")
            .read().strip().split("\n")[1:])}
    C = np.loadtxt(f"{BASE}/{ses}/dwi/connectome/connectome_count.csv", delimiter=",")
    lab, R = parse_netcc(f"{BASE}/{ses}/func_pp/sub-150222_epi_D99_atlas_in_NMT_v2.1_sym_05mm_000.netcc")
    return nm, vox, C, lab, R


# ---- 共识矩阵 ----
sets, vox_all = [], {}
for s in SES:
    nm, vox, C, lab, R = load(s)
    sets.append({n for n in nm if n in lab and np.abs(R[lab.index(n)]).sum() > 0})
    for k, v in vox.items():
        vox_all.setdefault(k, []).append(v)
common = sorted(set.intersection(*sets))
N = len(common)
vox_arr = np.array([np.median(vox_all[n]) for n in common])

Ssum = np.zeros((N, N)); Fsum = np.zeros((N, N)); Cnt = np.zeros((N, N))
for s in SES:
    nm, vox, C, lab, R = load(s)
    isc = [nm.index(n) for n in common]
    ifc = [lab.index(n) for n in common]
    Sc = np.log1p(C[np.ix_(isc, isc)])
    Fc = np.arctanh(np.clip(R[np.ix_(ifc, ifc)], -.999, .999))
    ok = np.abs(R[ifc]).sum(1) > 0
    E = ok[:, None] & ok[None, :]
    iu = np.triu_indices(N, 1)
    em = E[iu]
    sc_z = (Sc[iu][em] - Sc[iu][em].mean()) / Sc[iu][em].std()
    fc_z = (Fc[iu][em] - Fc[iu][em].mean()) / Fc[iu][em].std()
    ii, jj = iu
    for k, (i, j) in enumerate(zip(ii[em], jj[em])):
        Ssum[i, j] += sc_z[k]; Fsum[i, j] += fc_z[k]; Cnt[i, j] += 1
Scon = Ssum / np.maximum(Cnt, 1); Fcon = Fsum / np.maximum(Cnt, 1)
Scon += Scon.T; Fcon += Fcon.T

# ---- 1) 逐节点剖面耦合 + 节点内置换 p ----
rng = np.random.default_rng(0)
rho_node = np.zeros(N); p_node = np.zeros(N)
for i in range(N):
    mask = np.ones(N, bool); mask[i] = False
    s_i = Scon[i, mask]; f_i = Fcon[i, mask]
    r = spearmanr(s_i, f_i).statistic
    rho_node[i] = r
    null = np.array([spearmanr(s_i, rng.permutation(f_i)).statistic for _ in range(1000)])
    p_node[i] = (np.sum(np.abs(null) >= abs(r)) + 1) / 1001

# BH-FDR
order_p = np.argsort(p_node); q = np.empty(N)
qv = p_node[order_p] * N / (np.arange(N) + 1)
qv = np.minimum.accumulate(qv[::-1])[::-1]
q[order_p] = np.minimum(qv, 1.0)

# ---- 2) 节点强度耦合 ----
sc_deg = Scon.sum(1); fc_deg = Fcon.sum(1)
rho_deg = spearmanr(sc_deg, fc_deg).statistic

print(f"节点剖面耦合: 均值={rho_node.mean():.3f} 中位={np.median(rho_node):.3f} "
      f"范围=[{rho_node.min():.3f},{rho_node.max():.3f}]")
print(f"显著节点(q<0.05): {int((q<0.05).sum())} / {N}")
print(f"节点强度耦合: ρ={rho_deg:.3f}")
print(f"节点耦合 vs 体素数: {spearmanr(rho_node, vox_arr).statistic:.3f}")

sys_of = [GROUP.get(n, "其他") for n in common]
print("\nTop10 耦合节点:")
for i in np.argsort(-rho_node)[:10]:
    print(f"   {common[i]:<14}{sys_of[i]:<6} ρ={rho_node[i]:+.3f} q={q[i]:.3f}")
print("Bottom5:")
for i in np.argsort(rho_node)[:5]:
    print(f"   {common[i]:<14}{sys_of[i]:<6} ρ={rho_node[i]:+.3f} q={q[i]:.3f}")

# ---- 3) 可视化 ----
fig, axes = plt.subplots(2, 2, figsize=(16, 11))
# (a) 节点剖面耦合柱状
ax = axes[0, 0]
order = np.argsort(rho_node)
cols = [COLORS.get(sys_of[i], "#999999") for i in order]
ax.barh(range(N), rho_node[order], color=cols, edgecolor="none")
ax.set_yticks(range(N), [common[i] for i in order], fontsize=5.5)
sig = [i for i in order if q[i] < 0.05]
ax.set_title(f"(a) 逐节点剖面耦合 (*q<0.05: {len(sig)}/{N} 个节点)")
ax.axvline(0, color="k", lw=0.7)
ax.set_xlabel("节点剖面 Spearman ρ (SC[i,·] vs FC[i,·])")

# (b) 系统分组箱线
ax = axes[0, 1]
data = [[rho_node[i] for i in range(N) if sys_of[i] == s] for s in SYS_ORDER]
bp = ax.boxplot(data, tick_labels=SYS_ORDER, patch_artist=True, widths=0.6)
for patch, s in zip(bp["boxes"], SYS_ORDER):
    patch.set_facecolor(COLORS[s]); patch.set_alpha(0.6)
for s, d in zip(SYS_ORDER, data):
    if d:
        x = SYS_ORDER.index(s) + 1
        ax.scatter(np.full(len(d), x) + np.random.default_rng(1).normal(0, .05, len(d)),
                   d, s=14, color=COLORS[s], alpha=0.8, edgecolors="none")
ax.axhline(0, color="k", lw=0.7)
ax.set_xticklabels(SYS_ORDER, rotation=25, ha="right")
ax.set_ylabel("节点剖面 ρ")
ax.set_title("(b) 各功能系统的节点耦合")
ax.grid(alpha=0.25, axis="y")

# (c) 节点强度耦合散点
ax = axes[1, 0]
for s in SYS_ORDER:
    idx = [i for i in range(N) if sys_of[i] == s]
    ax.scatter(sc_deg[idx], fc_deg[idx], s=26, color=COLORS[s], label=s,
               alpha=0.85, edgecolors="none")
for i in np.argsort(-rho_node)[:5]:
    ax.annotate(common[i], (sc_deg[i], fc_deg[i]), fontsize=8)
ax.axhline(0, color="k", lw=0.6); ax.axvline(0, color="k", lw=0.6)
ax.set_xlabel("SC 节点强度 (z 和)"); ax.set_ylabel("FC 节点强度 (z 和)")
ax.set_title(f"(c) 节点强度耦合  ρ={rho_deg:.3f}")
ax.legend(fontsize=7, ncol=2)

# (d) 混杂检查: 节点耦合 vs 节点大小
ax = axes[1, 1]
sc2 = np.log10(vox_arr)
ax.scatter(sc2, rho_node, s=26, c=[COLORS.get(x, "#999") for x in sys_of],
           alpha=0.85, edgecolors="none")
b1, b0 = np.polyfit(sc2, rho_node, 1)
xs = np.linspace(sc2.min(), sc2.max(), 30)
ax.plot(xs, b1 * xs + b0, "r--", lw=1.5)
ax.set_xlabel("节点体素数 (log10, DWI 空间)")
ax.set_ylabel("节点剖面 ρ")
ax.set_title(f"(d) 节点大小混杂检查  Spearman={spearmanr(rho_node, vox_arr).statistic:.3f}")

fig.suptitle("150222 FC–SC 节点水平耦合（82 节点共识矩阵）", fontsize=14)
fig.tight_layout(rect=[0, 0, 1, 0.97])
fig.savefig(f"{OUT}/node_level_coupling.png", dpi=130, bbox_inches="tight")

# ---- 数字输出 ----
with open(f"{OUT}/node_level_results.txt", "w", encoding="utf-8") as f:
    f.write("node\tsystem\tprofile_rho\tq_FDR\tn_voxels\tsc_strength\tfc_strength\n")
    for i in np.argsort(-rho_node):
        f.write(f"{common[i]}\t{sys_of[i]}\t{rho_node[i]:.4f}\t{q[i]:.4f}\t"
                f"{int(vox_arr[i])}\t{sc_deg[i]:.3f}\t{fc_deg[i]:.3f}\n")
print("\nsaved:", OUT)
