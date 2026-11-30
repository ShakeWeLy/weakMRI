"""生成数据缺口清单：每个被试的组别、原始数据、处理进度、协议、训练集状态与缺口类型。
输出：qc/data_inventory/data_gap_list.csv 与 qc/data_inventory/data_gap_summary.md
"""
import numpy as np
import pandas as pd
from pathlib import Path

ROOT = Path("F:/MRI/project_3")
INV = ROOT / "qc" / "data_inventory"
NPZ = ROOT / "connectome" / "andi41_dfsc_train.npz"


def sid_to_sub(s):
    # 002_S_0413 -> sub-002S0413
    return "sub-" + s.replace("_", "")


def main():
    subj = pd.read_csv(INV / "subject_master.csv", encoding="utf-8-sig")
    fm = pd.read_csv(ROOT / "preproc_results/andi41_fmri_manifest.csv", encoding="utf-8-sig")
    dt = pd.read_csv(ROOT / "preproc_results/andi41_dti_manifest.csv", encoding="utf-8-sig")
    npz = np.load(NPZ, allow_pickle=True)
    in_train = set(str(s) for s in npz["subject_ids"])

    df = subj.copy()
    df["sub_id"] = df["Subject ID"].map(sid_to_sub)
    df = df.merge(fm[["sub_id", "tr_s", "n_volumes"]].drop_duplicates("sub_id"), on="sub_id", how="left")
    df = df.merge(dt[["sub_id", "n_dcm"]].drop_duplicates("sub_id").rename(columns={"n_dcm": "dti_dcm"}),
                  on="sub_id", how="left")
    df["in_train_npz"] = df["sub_id"].isin(in_train)

    def proto(r):
        if pd.isna(r.tr_s) and pd.isna(r.dti_dcm):
            return ""
        tr = "TR0.607MB" if r.tr_s == 0.607 else ("TR3.0" if r.tr_s == 3.0 else "无fMRI")
        return f"{tr}|DTI{int(r.dti_dcm) if not pd.isna(r.dti_dcm) else '无'}"

    df["protocol"] = df.apply(proto, axis=1)

    def gap(r):
        g = []
        has_raw = bool(r.raw_fMRI) or bool(r.raw_DTI)
        if r.Group not in ("CN", "SMC") or pd.isna(r.Group):
            g.append("缺组别")
        if r.in_train_npz:
            if not bool(r.raw_DTI) or not bool(r.raw_fMRI):
                g.append("训练集中但原始数据不全")
            return ";".join(g) if g else "已入训练集"
        if not has_raw:
            g.append("CSV有但无原始数据")
        else:
            if bool(r.raw_fMRI) and not bool(r.proc_fMRI_AAL):
                g.append("待做fMRI预处理")
            if bool(r.raw_DTI) and not bool(r.proc_DTI_dir):
                g.append("待做DTI预处理")
            if bool(r.raw_DTI) and bool(r.raw_fMRI) and not bool(r.conn_FC):
                g.append("待算FC/入库")
            if not bool(r.raw_DTI) and bool(r.raw_fMRI):
                g.append("缺DTI")
            if bool(r.raw_DTI) and not bool(r.raw_fMRI):
                g.append("缺fMRI")
        return ";".join(g) if g else "其他"

    df["gap"] = df.apply(gap, axis=1)
    cols = ["Subject ID", "sub_id", "Group", "group_source", "raw_location", "raw_fMRI", "raw_DTI",
            "proc_fMRI_AAL", "proc_DTI_dir", "conn_SC", "conn_FC", "in_train_npz", "protocol", "gap"]
    out = df[cols].sort_values(["gap", "Group", "Subject ID"])
    out.to_csv(INV / "data_gap_list.csv", index=False, encoding="utf-8-sig")

    # 汇总
    lines = ["# 数据缺口清单", ""]
    lines.append(f"- 被试总数（去重并集）: {len(df)}")
    lines.append(f"- 训练集（npz）: {int(df.in_train_npz.sum())} 人，"
                 f"CN {int(((df.in_train_npz) & (df.Group == 'CN')).sum())}，"
                 f"SMC {int(((df.in_train_npz) & (df.Group == 'SMC')).sum())}")
    lines.append(f"- 有组别标签（CN/SMC）: CN {int((df.Group == 'CN').sum())}，SMC {int((df.Group == 'SMC').sum())}")
    lines.append("")
    lines.append("## 按缺口类型统计")
    lines.append("")
    lines.append("| 缺口类型 | 人数 |")
    lines.append("|---|---|")
    for g, n in df["gap"].value_counts().items():
        lines.append(f"| {g} | {n} |")
    lines.append("")
    lines.append("## 训练集的协议分布（按组）")
    lines.append("")
    tr = df[df.in_train_npz]
    ct = pd.crosstab(tr["protocol"], tr["Group"])
    lines.append("| 协议 | CN | SMC |")
    lines.append("|---|---|---|")
    for p, row in ct.iterrows():
        lines.append(f"| {p} | {int(row.get('CN', 0))} | {int(row.get('SMC', 0))} |")
    lines.append("")
    lines.append("## 明细（需要关注的）")
    for g in sorted(df.gap.unique()):
        if g == "已入训练集":
            continue
        sub = df[df.gap == g]
        lines.append(f"\n### {g}（{len(sub)} 人）\n")
        lines.append(", ".join(f"{r['Subject ID']}({r['Group'] if isinstance(r['Group'], str) else '无标签'})"
                               for _, r in sub.iterrows()))
    (INV / "data_gap_summary.md").write_text("\n".join(lines), encoding="utf-8")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
