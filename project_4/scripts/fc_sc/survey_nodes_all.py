# -*- coding: utf-8 -*-
"""盘点全部个体/SES 的 connectome 节点数与跨个体交集"""
import glob

BASE = "e:/MRI/project_4"
info = []
for ts in glob.glob(BASE + "/*/dwi/connectome/nodes_labels.tsv") + \
          glob.glob(BASE + "/*/*/dwi/connectome/nodes_labels.tsv"):
    p = ts.replace("\\", "/").split("/")
    aid, ses = p[-5], p[-4]
    names = {str(l.split("\t")[2]) for l in open(ts).read().strip().split("\n")[1:]}
    info.append((aid, ses, names))

info.sort()
for aid, ses, names in info:
    isd99 = "V1" in names and "CA1" in names
    print(f"{aid:<8}{ses:<22}{len(names):>4}  {'D99' if isd99 else '非D99/CHARM'}")

# 三个主个体(多 ses) 各自的并/交
print()
for aid in ["081026", "100308", "150222"]:
    ss = [n for a, s, n in info if a == aid and "_service" not in s]
    if not ss:
        continue
    inter = set.intersection(*ss)
    union = set.union(*ss)
    print(f"{aid}: ses={len(ss)} 交集={len(inter)} 并集={len(union)}")
inter3 = set()
for aid in ["081026", "100308", "150222"]:
    ss = [n for a, s, n in info if a == aid and "_service" not in s]
    inter3 |= set()
allses = [n for a, s, n in info if "_service" not in s and a in
          ("081026", "100308", "150222")]
print(f"\n三个体所有 ses 共同节点: {len(set.intersection(*allses))}  并集: {len(set.union(*allses))}")

# 全部个体(含幼龄单ses) 共同
allev = [n for a, s, n in info if "_service" not in s]
print(f"全部个体/ses 共同节点: {len(set.intersection(*allev))}  并集: {len(set.union(*allev))}")
