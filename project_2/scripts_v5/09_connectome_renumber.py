#!/usr/bin/env python3
"""Connectome ROI 重编号 + 体素审计 + 保护小 ROI（如 PrCO）。

由 09_connectome.sh 第 3 步调用。
"""
from __future__ import annotations

import argparse
import csv
import re
import sys
from pathlib import Path

import nibabel as nib
import numpy as np


DEFAULT_PROTECT = ("108",)  # D99 PrCO
DEFAULT_INTEREST = (
    (108, "PrCO"),
    (61, "F1_(4)"),
    (153, "F2_(6DR/6DC)"),
    (146, "F4"),
    (129, "F5_(6Va/6Vb)"),
)


def parse_protect_labels(raw: str) -> set[str]:
    return {x.strip() for x in raw.split(",") if x.strip()}


def protect_label_ids(protect: set[str], name_map: dict[int, str]) -> set[int]:
    ids: set[int] = set()
    for token in protect:
        if token.isdigit():
            ids.add(int(token))
        for lid, name in name_map.items():
            if name == token:
                ids.add(lid)
    return ids


def apply_unmasked_fallback(
    data: np.ndarray,
    mask: np.ndarray,
    unmasked_path: Path,
    protect_ids: set[int],
    min_protect: int,
) -> tuple[np.ndarray, list[str]]:
    """保护 ROI 在 dwi_mask 后体素不足时，从 nodes_dwi_unmasked 恢复。"""
    if not protect_ids or not unmasked_path.is_file():
        return data, []
    unmasked = np.asanyarray(nib.load(str(unmasked_path)).dataobj).astype(np.int64)
    notes: list[str] = []
    out = data.copy()
    for lid in sorted(protect_ids):
        m_cnt = int(np.sum((out == lid) & mask))
        u_cnt = int(np.sum(unmasked == lid))
        if m_cnt >= min_protect or u_cnt < min_protect:
            continue
        out[unmasked == lid] = lid
        new_cnt = int(np.sum(out == lid))
        notes.append(
            f"protect_unmasked_fallback: label {lid} masked={m_cnt} unmasked={u_cnt} kept={new_cnt}"
        )
    return out, notes


def parse_labeltable(path: Path) -> dict[int, str]:
    name_map: dict[int, str] = {}
    if not path.is_file():
        return name_map
    text = path.read_text(encoding="utf-8", errors="replace")
    for val, name in re.findall(r'"(\d+)"\s+"([^"]+)"', text):
        name_map[int(val)] = name.replace("&apos;", "'")
    return name_map


def count_label_voxels(data: np.ndarray, mask: np.ndarray | None, label: int) -> int:
    m = data == label
    if mask is not None:
        m = m & mask
    return int(m.sum())


def load_mask(path: Path) -> np.ndarray | None:
    if not path.is_file():
        return None
    return np.asanyarray(nib.load(str(path)).dataobj) > 0


def audit_interest_rois(
    conn_dir: Path,
    interest: list[tuple[int, str]],
    min_voxels: int,
    protect_labels: set[str],
    min_protect: int,
) -> list[dict]:
    """统计各阶段体素；缺文件则留空。"""
    name_map = parse_labeltable(conn_dir / "atlas_labeltable.txt")
    rows: list[dict] = []

    reor = conn_dir / "nodes_reor.nii.gz"
    reor_masked = conn_dir / "nodes_reor_masked.nii.gz"
    dwi_unmasked = conn_dir / "nodes_dwi_unmasked.nii.gz"
    dwi_masked = conn_dir / "nodes_dwi_masked.nii.gz"
    mask_reor = conn_dir.parent / "align_aw" / "dwi_mask_reor.nii.gz"
    dwi_mask = conn_dir.parent / "dwi_mask.nii.gz"
    labels_tsv = conn_dir / "nodes_labels.tsv"

    final_by_old: dict[int, int] = {}
    if labels_tsv.is_file():
        with labels_tsv.open(encoding="utf-8") as f:
            for r in csv.DictReader(f, delimiter="\t"):
                final_by_old[int(r["original_label"])] = int(r["n_voxels"])

    reor_data = np.asanyarray(nib.load(str(reor)).dataobj).astype(np.int64) if reor.is_file() else None
    reor_m_data = (
        np.asanyarray(nib.load(str(reor_masked)).dataobj).astype(np.int64) if reor_masked.is_file() else None
    )
    dwi_u_data = (
        np.asanyarray(nib.load(str(dwi_unmasked)).dataobj).astype(np.int64) if dwi_unmasked.is_file() else None
    )
    dwi_data = (
        np.asanyarray(nib.load(str(dwi_masked)).dataobj).astype(np.int64) if dwi_masked.is_file() else None
    )
    m_reor = load_mask(mask_reor)
    m_dwi = load_mask(dwi_mask)

    align_csv = conn_dir.parent / "align_aw" / "stats_d99_all_fa_md_ad_rd.csv"
    align_vox: dict[int, int] = {}
    if align_csv.is_file():
        with align_csv.open(encoding="utf-8") as f:
            for r in csv.DictReader(f):
                if r.get("metric") == "FA":
                    align_vox[int(r["roi_id"])] = int(float(r["nzvoxels"]))

    for label, default_name in interest:
        name = name_map.get(label, default_name)
        row = {
            "label": label,
            "name": name,
            "align_aw_vox": align_vox.get(label, ""),
            "reor_vox": count_label_voxels(reor_data, None, label) if reor_data is not None else "",
            "reor_mask_vox": count_label_voxels(reor_m_data, None, label)
            if reor_m_data is not None
            else (count_label_voxels(reor_data, m_reor, label) if reor_data is not None and m_reor is not None else ""),
            "dwi_unmasked_vox": count_label_voxels(dwi_u_data, None, label) if dwi_u_data is not None else "",
            "dwi_masked_vox": count_label_voxels(dwi_data, m_dwi, label) if dwi_data is not None else "",
            "final_vox": final_by_old.get(label, ""),
            "min_voxels": min_voxels,
            "protected": str(label) in protect_labels or name in protect_labels,
            "status": "",
            "drop_stage": "",
        }

        req = min_protect if row["protected"] else min_voxels
        dwi_v = row["dwi_masked_vox"]
        fin_v = row["final_vox"]

        if fin_v != "" and int(fin_v) >= req:
            row["status"] = "ok"
        elif dwi_v != "" and int(dwi_v) >= req:
            row["status"] = "filtered_at_renumber"
            row["drop_stage"] = "min_voxels"
        elif dwi_v != "" and int(dwi_v) > 0:
            row["status"] = "below_threshold"
            row["drop_stage"] = "min_voxels"
        elif dwi_v == 0 or dwi_v == "":
            dwi_u = row.get("dwi_unmasked_vox", "")
            if dwi_u != "" and int(dwi_u) > 0 and (dwi_v == 0 or dwi_v == ""):
                row["status"] = "lost_at_dwi_mask"
                row["drop_stage"] = "dwi_mask"
            elif dwi_u != "" and int(dwi_u) == 0:
                reor_v = row["reor_mask_vox"] if row["reor_mask_vox"] != "" else row["reor_vox"]
                if reor_v != "" and int(reor_v) > 0:
                    row["status"] = "lost_in_mrtrix_transform"
                    row["drop_stage"] = "reor_to_dwi"
                elif row["align_aw_vox"] != "" and int(row["align_aw_vox"]) > 0:
                    row["status"] = "lost_before_connectome"
                    row["drop_stage"] = "reor_or_mask_reor"
                else:
                    row["status"] = "missing_in_atlas"
                    row["drop_stage"] = "atlas"
            else:
                reor_v = row["reor_mask_vox"] if row["reor_mask_vox"] != "" else row["reor_vox"]
                if reor_v != "" and int(reor_v) > 0:
                    row["status"] = "lost_in_mrtrix_transform"
                    row["drop_stage"] = "reor_to_dwi"
                elif row["align_aw_vox"] != "" and int(row["align_aw_vox"]) > 0:
                    row["status"] = "lost_before_connectome"
                    row["drop_stage"] = "reor_or_mask_reor"
                else:
                    row["status"] = "missing_in_atlas"
                    row["drop_stage"] = "atlas"
        rows.append(row)
    return rows


def write_audit_tsv(path: Path, rows: list[dict]) -> None:
    fields = [
        "label",
        "name",
        "align_aw_vox",
        "reor_vox",
        "reor_mask_vox",
        "dwi_unmasked_vox",
        "dwi_masked_vox",
        "final_vox",
        "min_voxels",
        "protected",
        "status",
        "drop_stage",
    ]
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
        w.writeheader()
        w.writerows(rows)
    print(f"ROI 审计: {path}")


def renumber_nodes(
    conn_dir: Path,
    min_voxels: int,
    protect_labels: set[str],
    min_protect: int,
    audit_path: Path | None,
    protect_use_unmasked: bool = True,
) -> int:
    nodes_path = conn_dir / "nodes_dwi_masked.nii.gz"
    unmasked_path = conn_dir / "nodes_dwi_unmasked.nii.gz"
    mask_path = conn_dir.parent / "dwi_mask.nii.gz"
    out_nii = conn_dir / "nodes.nii.gz"
    labels_tsv = conn_dir / "nodes_labels.tsv"
    lookup_txt = conn_dir / "nodes_lookup.txt"

    img = nib.load(str(nodes_path))
    data = np.asanyarray(img.dataobj).astype(np.int64)
    mask = np.asanyarray(nib.load(str(mask_path)).dataobj) > 0
    name_map = parse_labeltable(conn_dir / "atlas_labeltable.txt")

    fallback_notes: list[str] = []
    if protect_use_unmasked:
        pids = protect_label_ids(protect_labels, name_map)
        data, fallback_notes = apply_unmasked_fallback(
            data, mask, unmasked_path, pids, min_protect
        )
        for note in fallback_notes:
            print(note)

    new_data = np.zeros(data.shape, dtype=np.uint32)
    rows: list[tuple[int, int, str, int]] = []
    dropped: list[tuple[int, str, int, int]] = []
    new_id = 1

    for old in sorted(int(x) for x in np.unique(data) if x > 0):
        name = name_map.get(old, f"label_{old}")
        is_protected = str(old) in protect_labels or name in protect_labels
        req = min_protect if is_protected else min_voxels
        if is_protected:
            vox = int(np.sum(data == old))
        else:
            vox = int(np.sum((data == old) & mask))
        if vox < req:
            dropped.append((old, name, vox, req))
            continue
        new_data[data == old] = new_id
        rows.append((new_id, old, name, vox))
        new_id += 1

    if not rows:
        raise SystemExit("ERROR: 无有效 ROI，请检查图谱配准或降低 MIN_VOXELS")

    nib.save(nib.Nifti1Image(new_data, img.affine, img.header), str(out_nii))

    with labels_tsv.open("w", encoding="utf-8") as f:
        f.write("node_id\toriginal_label\tname\tn_voxels\n")
        for nid, old, name, vox in rows:
            f.write(f"{nid}\t{old}\t{name}\t{vox}\n")

    with lookup_txt.open("w", encoding="utf-8") as f:
        f.write(f"n_nodes={len(rows)}\n")
        f.write(f"min_voxels={min_voxels}\n")
        f.write(f"min_voxels_protect={min_protect}\n")
        f.write(f"protect_labels={','.join(sorted(protect_labels))}\n")
        for nid, old, name, vox in rows:
            f.write(f"{nid}: {old} {name} ({vox} vox)\n")
        if dropped:
            f.write("\n# dropped (below threshold)\n")
            for old, name, vox, req in dropped:
                f.write(f"drop: {old} {name} ({vox} vox, need>={req})\n")
        if fallback_notes:
            f.write("\n# protect unmasked fallback\n")
            for note in fallback_notes:
                f.write(f"{note}\n")

    print(f"ROI 数: {len(rows)}")
    if dropped:
        print(f"丢弃 ROI: {len(dropped)}（见 nodes_lookup.txt）")
    print(f"节点图: {out_nii}")
    print(f"标签表: {labels_tsv}")

    if audit_path is not None:
        audit_rows = audit_interest_rois(conn_dir, list(DEFAULT_INTEREST), min_voxels, protect_labels, min_protect)
        # 刷新 final_vox
        final_map = {old: vox for _, old, _, vox in rows}
        for r in audit_rows:
            lbl = int(r["label"])
            r["final_vox"] = final_map.get(lbl, 0)
            req = min_protect if r["protected"] else min_voxels
            if r["final_vox"] and int(r["final_vox"]) >= req:
                r["status"] = "ok"
        write_audit_tsv(audit_path, audit_rows)

    return len(rows)


def main() -> None:
    ap = argparse.ArgumentParser(description="Connectome ROI 重编号 + 审计")
    ap.add_argument("conn_dir", type=Path, help=".../dwi/connectome 目录")
    ap.add_argument("--min-voxels", type=int, default=10)
    ap.add_argument("--min-voxels-protect", type=int, default=1)
    ap.add_argument("--protect-labels", default=",".join(DEFAULT_PROTECT))
    ap.add_argument("--protect-use-unmasked", type=int, default=1, choices=[0, 1])
    ap.add_argument("--audit-only", action="store_true", help="仅写 roi_voxel_audit.tsv")
    ap.add_argument("--audit-out", default="", help="审计表路径（默认 conn_dir/roi_voxel_audit.tsv）")
    args = ap.parse_args()

    conn_dir = args.conn_dir
    protect = parse_protect_labels(args.protect_labels)
    audit_path = Path(args.audit_out) if args.audit_out else conn_dir / "roi_voxel_audit.tsv"
    use_unmasked = bool(args.protect_use_unmasked)

    if args.audit_only:
        rows = audit_interest_rois(conn_dir, list(DEFAULT_INTEREST), args.min_voxels, protect, args.min_voxels_protect)
        write_audit_tsv(audit_path, rows)
        return

    renumber_nodes(
        conn_dir,
        args.min_voxels,
        protect,
        args.min_voxels_protect,
        audit_path,
        protect_use_unmasked=use_unmasked,
    )


if __name__ == "__main__":
    main()
