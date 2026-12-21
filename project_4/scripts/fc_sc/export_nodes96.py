# -*- coding: utf-8 -*-
"""导出 150222/ses-pre 的 96 个 SC 节点清单, 按功能系统分组"""
import csv

SRC = "e:/MRI/project_4/150222/ses-pre/dwi/connectome/nodes_labels.tsv"
OUT = "f:/MRI/project_4/qc/150222_sc_fc/nodes96_ses-pre.tsv"

# 按名称归入功能系统（D99 命名）
GROUP = {}
def g(sys_, *names):
    for n in names:
        GROUP[n] = sys_

g("视觉", "V1","V2","V3v","V3A","V4","V4v","MT","MST","FST","TEO","V6","V6Ad","V6Av","PIP","TFO","V2_or_v23b?","v23b")
g("听觉", "A1","Bmc","Bpc","CM","Ri","ML","RM","Tpt","TAa","TPO","CPB")
g("体感/运动", "3a/b","1-2","F1_(4)","F2_(6DR/6DC)","F3","F4","F5_(6Va/6Vb)","SII","PrCO","SI?" )
g("顶叶/眼区", "5_(PE)","5_(PEc)","5_(PEa)","7a_(Opt/PG)","7b_(PFG/PF)","7m_(PGm)","LIPd","LIPv","VIP","MIP","AIP","IPa","PGa","7op")
g("颞叶(高级视觉/多模态)", "TEav","TEpd","TEpv","TEm","TEa","AL","EI","ECL","R")
g("前额/扣带/内侧", "23a","23b","23c","24b'","24c'","29","30","31","35","Sub","proS","PL","PM","TF","preS","LOP")
g("内侧颞叶/边缘", "CA1","CA3","CA4","DG","EC","PI","OT","36c","Sub")
g("皮层下", "Striatum","Claustrum","GPe/GPi","SNr/c","LGNp","ABmc","ABpc","Id","Ig","Bi","CL")
g("小脑", "Cerebellum")

rows = [l.rstrip("\n").split("\t") for l in open(SRC).read().strip().split("\n")[1:]]
with open(OUT, "w", newline="", encoding="utf-8") as f:
    w = csv.writer(f, delimiter="\t")
    w.writerow(["node_id", "original_label", "name", "n_voxels", "system"])
    for nid, olab, name, nv in rows:
        w.writerow([nid, olab, name, nv, GROUP.get(name, "未分组")])

from collections import Counter
c = Counter(GROUP.get(r[2], "未分组") for r in rows)
print("saved:", OUT)
for k, v in c.most_common():
    print(f"{k}: {v}")
