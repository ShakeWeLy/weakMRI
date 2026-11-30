"""数据盘点与清单整合（只读原始数据，不移动/删除任何文件）。

输出 (project_3/qc/data_inventory/):
  - image_master.csv   : 所有 temp*.csv 合并、按 Image Data ID 去重，记录来源文件
  - subject_master.csv : 被试级总表（组别、性别、年龄、原始数据所在目录、模态、处理进度）
  - summary.txt        : 分布统计

用法: python build_data_inventory.py
"""
from __future__ import annotations

import os
import re
from pathlib import Path

import pandas as pd

PROJ = Path(__file__).resolve().parents[2]
DATA = PROJ / "data"
ADNI3 = DATA / "ADNI3"
OUT = PROJ / "qc" / "data_inventory"
OUT.mkdir(parents=True, exist_ok=True)

# 含影像清单的 CSV（有 Group 列）。idaSearch_* 为检索结果，只用于补充被试信息
IMG_CSVS = [
    "temp2_10_14_2026.csv",
    "temp22_10_16_2026.csv",
    "temp_new_10_26_2026.csv",
    "temp_new2_10_26_2026.csv",
    "temp_new22_10_26_2026.csv",
]
IDA_CSVS = ["idaSearch_10_13_2026.csv", "idaSearch_10_26_2026.csv"]


def sid_to_proc(sid: str) -> str:
    """002_S_0413 -> 002S0413（与 preproc/connectome 目录命名一致）"""
    return sid.replace("_S_", "S").replace("_", "")


def scan_raw_dirs(root: Path) -> dict[str, list[str]]:
    """返回 {subject_id: [series目录名, ...]}"""
    res: dict[str, list[str]] = {}
    if not root.exists():
        return res
    # 同时扫描根目录和分类子目录(NC / SMC / 不完整)
    for base in [root] + [root / c for c in ("NC", "SMC", "不完整")]:
        if not base.is_dir():
            continue
        for d in base.iterdir():
            if d.is_dir() and re.match(r"\d{3}_S_\d{4}$", d.name):
                res[d.name] = sorted(x.name for x in d.iterdir() if x.is_dir())
    return res


def find_subject_dir(root: Path, sid: str) -> Path:
    """在 root 根目录或 NC/SMC/不完整 子目录中查找被试文件夹"""
    for base in [root] + [root / c for c in ("NC", "SMC", "不完整")]:
        if (base / sid).is_dir():
            return base / sid
    return root / sid


def count_files(p: Path) -> int:
    return sum(len(files) for _, _, files in os.walk(p)) if p.exists() else 0


def classify_modality(series: list[str]) -> tuple[bool, bool, bool]:
    """返回 (fMRI, 原始DTI, 仅ADC/派生DTI)"""
    fmri = any(re.search(r"rsfmri|fcmri|resting", s, re.I) for s in series)
    raw_dti = any(
        re.search(r"dti|diffus", s, re.I) and not re.search(r"adc|_fa|trace", s, re.I)
        for s in series
    )
    derived = any(re.search(r"dti", s, re.I) and re.search(r"adc|_fa|trace", s, re.I) for s in series)
    return fmri, raw_dti, derived and not raw_dti


def main() -> None:
    # ---- 1) 影像级清单 ----
    frames = []
    # 额外的 NC 清单位于 ADNI3/NC/ 下（用户新增，格式与 temp*.csv 一致）
    extra = sorted((DATA / "ADNI3" / "NC").glob("NC_*.csv"))
    paths = [DATA / "ADNI3" / f for f in IMG_CSVS] + extra
    for p in paths:
        df = pd.read_csv(p, dtype=str)
        df["Subject"] = df["Subject"].str.strip()
        df["source_csv"] = p.name
        frames.append(df)
    img = pd.concat(frames, ignore_index=True)
    img["Image Data ID"] = img["Image Data ID"].str.strip()
    # 有 Image ID 的行：同一 ID 出现在多个 CSV 时去重并合并来源
    has_id = img[img["Image Data ID"].notna()].copy()
    no_id = img[img["Image Data ID"].isna()].copy()  # 用户手动确认的新增 NC（无 Image ID），原样保留
    src = has_id.groupby("Image Data ID")["source_csv"].apply(lambda s: ";".join(sorted(set(s))))
    has_id = has_id.drop_duplicates("Image Data ID", keep="first")
    has_id["source_csv"] = has_id["Image Data ID"].map(src)
    no_id["source_csv"] = no_id["source_csv"].astype(str)
    img = pd.concat([has_id, no_id], ignore_index=True)
    img = img.sort_values(["Group", "Subject", "Modality", "Acq Date"], na_position="last").reset_index(drop=True)
    img.to_csv(OUT / "image_master.csv", index=False, encoding="utf-8-sig")

    # ---- 2) 被试级：CSV 信息 ----
    sub_csv = (
        img.groupby("Subject")
        .agg(
            Group=("Group", "first"),
            Sex=("Sex", "first"),
            Age_csv=("Age", "first"),
            n_images_csv=("Image Data ID", "nunique"),
            csv_modalities=("Modality", lambda s: "/".join(sorted(set(s)))),
            csv_sources=("source_csv", lambda s: ";".join(sorted(set(x for v in s for x in v.split(";"))))),
        )
        .reset_index()
        .rename(columns={"Subject": "Subject ID"})
    )

    # idaSearch（无 Group 列，只补充 Sex/Age）
    ida_ids: set[str] = set()
    for f in IDA_CSVS:
        p = DATA / "ADNI3" / f
        if p.exists():
            d = pd.read_csv(p, dtype=str)
            ida_ids |= set(d["Subject ID"].str.strip())

    # ---- 3) 原始目录分布（ADNI / ADNI2 / ADNI3）----
    dirs = {"ADNI": scan_raw_dirs(DATA / "ADNI"),
            "ADNI2": scan_raw_dirs(DATA / "ADNI2"),
            "ADNI3": scan_raw_dirs(DATA / "ADNI3")}
    all_subj = set(sub_csv["Subject ID"]) | ida_ids
    for v in dirs.values():
        all_subj |= set(v)

    # ---- 4) 处理进度 ----
    pre_dir = PROJ / "preproc"
    dti_dir = PROJ / "preproc_dti"
    conn_dir = PROJ / "connectome"
    # 人工确认的组别（temp CSV 中没有组别的被试，例如用户手动确认的新增 NC）
    manual_path = OUT / "manual_labels.csv"
    manual = {}
    if manual_path.exists():
        md = pd.read_csv(manual_path, dtype=str, keep_default_na=False)
        manual = dict(zip(md["Subject"].str.strip(), md["Group"].str.strip()))

    rows = []
    for sid in sorted(all_subj):
        p = sid_to_proc(sid)
        loc = [k for k in ("ADNI", "ADNI2", "ADNI3") if sid in dirs[k]]
        series_all = []
        for k in ("ADNI", "ADNI2", "ADNI3"):
            series_all += dirs[k].get(sid, [])
        fmri_raw, dti_raw, dti_adc_only = classify_modality(series_all)
        csv_row = sub_csv[sub_csv["Subject ID"] == sid]
        rec = {
            "Subject ID": sid,
            "Group": csv_row["Group"].iloc[0] if len(csv_row) else manual.get(sid, ""),
            "group_source": "temp_csv" if len(csv_row) else ("manual" if sid in manual else ""),
            "Sex": csv_row["Sex"].iloc[0] if len(csv_row) else "",
            "Age": csv_row["Age_csv"].iloc[0] if len(csv_row) else "",
            "in_temp_csv": bool(len(csv_row)),
            "in_idaSearch": sid in ida_ids,
            "raw_location": "+".join(loc),
            "n_dicom_files": sum(count_files(find_subject_dir(DATA / k, sid)) for k in loc),
            "raw_fMRI": fmri_raw,
            "raw_DTI": dti_raw,
            "DTI_ADC_only": dti_adc_only,
            "n_images_csv": int(csv_row["n_images_csv"].iloc[0]) if len(csv_row) else 0,
            "csv_sources": csv_row["csv_sources"].iloc[0] if len(csv_row) else "",
            "proc_fMRI_AAL": (pre_dir / f"sub-{p}" / "roi_aal116_ts.1D").exists(),
            "proc_DTI_dir": (dti_dir / f"sub-{p}").exists(),
            "conn_SC": (conn_dir / f"sub-{p}_SC_streamcount.csv").exists(),
            "conn_FC": (conn_dir / f"sub-{p}_FC_fisherz.csv").exists(),
        }
        rows.append(rec)
    sub = pd.DataFrame(rows)
    sub.to_csv(OUT / "subject_master.csv", index=False, encoding="utf-8-sig")

    # ---- 5) 统计 ----
    lines = []
    lines.append(f"被试总数(去重并集): {len(sub)}")
    lines.append(f"  其中有 temp CSV 组别: {sub['in_temp_csv'].sum()}")
    lines.append("组别分布(temp CSV): " + str(sub.loc[sub['Group'] != '', 'Group'].value_counts().to_dict()))
    lines.append("")
    lines.append("原始数据位置:")
    lines.append(sub["raw_location"].value_counts().to_string())
    lines.append("")
    lines.append("有原始数据的被试(有 fMRI/DTI 目录):")
    lines.append(f"  raw_fMRI: {sub['raw_fMRI'].sum()}  raw_DTI: {sub['raw_DTI'].sum()}  "
                 f"两者皆有: {(sub['raw_fMRI'] & sub['raw_DTI']).sum()}")
    lines.append("")
    lines.append("处理进度:")
    for c in ["proc_fMRI_AAL", "proc_DTI_dir", "conn_SC", "conn_FC"]:
        lines.append(f"  {c}: {sub[c].sum()}")
    lines.append("")
    lines.append("被试有 CSV 但无原始目录(需确认):")
    miss_raw = sub[sub["in_temp_csv"] & (sub["raw_location"] == "")]["Subject ID"].tolist()
    lines.append("  " + ", ".join(miss_raw) if miss_raw else "  无")
    lines.append("目录存在但不在任何 CSV 中:")
    not_csv = sub[(~sub["in_temp_csv"]) & (sub["raw_location"] != "")]["Subject ID"].tolist()
    lines.append("  " + ", ".join(not_csv) if not_csv else "  无")
    lines.append("")
    dup = sorted(set(sub[sub["raw_location"].str.count(r"\+") > 0]["Subject ID"]))
    lines.append("同时存在于多个目录的被试(ADNI/ADNI2/ADNI3 重复):")
    lines.append("  " + (", ".join(dup) if dup else "无"))

    text = "\n".join(lines)
    (OUT / "summary.txt").write_text(text, encoding="utf-8")
    print(text)


if __name__ == "__main__":
    main()
