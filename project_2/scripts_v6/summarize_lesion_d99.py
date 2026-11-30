#!/usr/bin/env python3
"""病灶@NMT × D99 交集汇总（与 summarize_lesion_charm.py 并列）。"""
from __future__ import annotations

import argparse
import csv
import re
from collections import Counter, defaultdict
from pathlib import Path

import nibabel as nib
import numpy as np

# 仅 PrCO / F5 / SII / 岛叶子区（避免 Striatum 等误匹配）
INTEREST_NAMES = {
    "PrCO",
    "F1_(4)",
    "F2_(6DR/6DC)",
    "F4",
    "F5_(6Va/6Vb)",
    "SII",
    "Ia",
    "Ig",
    "Id",
    "Iam",
    "Ial",
    "Iai",
    "Iapm",
    "Iapl",
    "Ri",
    "Pi",
}


def parse_labeltable(path: Path) -> dict[int, str]:
    names: dict[int, str] = {}
    if not path.is_file():
        return names
    text = path.read_text(encoding="utf-8", errors="replace")
    for m in re.finditer(r'"(\d+)"\s+"([^"]+)"', text):
        names[int(m.group(1))] = m.group(2).replace("&apos;", "'")
    return names


def voxel_mm3(img: nib.Nifti1Image) -> float:
    zooms = img.header.get_zooms()[:3]
    return float(zooms[0] * zooms[1] * zooms[2])


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True, help="lesion_nmt 目录")
    ap.add_argument("--sessions", nargs="+", required=True)
    ap.add_argument(
        "--d99",
        default="",
        help="D99_in_NMT nii；默认用 root 同级 ses-09 AW 或 root/D99_in_NMT.nii.gz",
    )
    ap.add_argument("--ref-ses", default="ses-09")
    args = ap.parse_args()

    root = Path(args.root)
    names = parse_labeltable(root / "d99_labeltable.txt")
    if not names:
        # fallback from tsv
        tsv = root / "d99_labels.tsv"
        if tsv.is_file():
            for ln in tsv.read_text(encoding="utf-8").splitlines():
                parts = ln.split("\t")
                if len(parts) >= 2 and parts[0].isdigit():
                    names[int(parts[0])] = parts[1]

    d99_path = Path(args.d99) if args.d99 else root / "D99_in_NMT.nii.gz"
    if not d99_path.is_file():
        # try sibling AW
        cand = root.parent / args.ref_ses / "anat_aw" / f"{root.parent.name}_aw"
        hits = list(cand.glob("D99_atlas_in_NMT*.nii.gz")) + list(cand.glob("D99*NMT*.nii.gz"))
        if hits:
            d99_path = hits[0]
    if not d99_path.is_file():
        raise SystemExit(f"找不到 D99 NMT 图谱: {d99_path}")

    d99_img = nib.load(str(d99_path))
    d99 = np.asanyarray(d99_img.dataobj).astype(np.int32)
    vox = voxel_mm3(d99_img)
    # 缓存一份到 lesion_nmt 便于复查
    out_atlas = root / "D99_in_NMT.nii.gz"
    if not out_atlas.is_file():
        import shutil

        shutil.copy2(d99_path, out_atlas)
        print(f"复制图谱: {out_atlas}")

    overlap_rows: list[dict] = []
    interest_rows: list[dict] = []

    for ses in args.sessions:
        les_path = root / ses / "lesion_in_nmt.nii.gz"
        if not les_path.is_file():
            print(f"[跳过] {les_path}")
            continue
        les = np.asanyarray(nib.load(str(les_path)).dataobj) > 0
        if les.shape != d99.shape:
            raise SystemExit(f"形状不一致 {ses}: lesion {les.shape} vs D99 {d99.shape}")
        nvox = int(les.sum())
        counts = Counter(int(x) for x in d99[les] if int(x) > 0)
        print(f"\n{ses}: lesion {nvox} vox ({nvox * vox:.1f} mm³)  mapped={sum(counts.values())}")
        for rid, ov in sorted(counts.items(), key=lambda kv: -kv[1]):
            row = {
                "ses": ses,
                "roi_id": rid,
                "roi_name": names.get(rid, f"ROI{rid}"),
                "overlap_nvox": ov,
                "overlap_vol_mm3": round(ov * vox, 3),
                "frac_of_lesion": round(ov / max(1, nvox), 4),
            }
            overlap_rows.append(row)
            if row["roi_name"] in INTEREST_NAMES:
                interest_rows.append(row)
        # top 8
        for r in [x for x in overlap_rows if x["ses"] == ses][:8]:
            print(f"  {r['roi_id']:4d} {r['roi_name']:22s} {r['frac_of_lesion']*100:5.1f}%")
        ints = [x for x in interest_rows if x["ses"] == ses]
        if ints:
            print("  interest:")
            for r in ints:
                print(f"    {r['roi_id']:4d} {r['roi_name']:22s} {r['frac_of_lesion']*100:5.1f}%")

    ov_csv = root / "lesion_d99_overlap.csv"
    fields = ["ses", "roi_id", "roi_name", "overlap_nvox", "overlap_vol_mm3", "frac_of_lesion"]
    with ov_csv.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(overlap_rows)
    print(f"写表: {ov_csv}")

    int_csv = root / "lesion_d99_interest.csv"
    with int_csv.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(interest_rows)
    print(f"写表: {int_csv}")

    # 跨 session 稳定 interest
    by_roi: dict[int, list[str]] = defaultdict(list)
    for r in interest_rows:
        if r["frac_of_lesion"] >= 0.01:
            by_roi[int(r["roi_id"])].append(r["ses"])

    report = root / "lesion_d99_report.txt"
    lines = [
        f"{root.parent.name} 梗死灶 × D99 分析",
        f"D99: {d99_path}",
        f"sessions: {' '.join(args.sessions)}",
        "",
        "== 各 session 病灶与 D99 交集（interest: PrCO/F5/SII/Insula*）==",
    ]
    for ses in args.sessions:
        rows = [r for r in interest_rows if r["ses"] == ses]
        if not rows:
            top = [r for r in overlap_rows if r["ses"] == ses][:5]
            lines.append(f"{ses}: (interest 无) top=" + ", ".join(f"{r['roi_name']} {r['frac_of_lesion']*100:.1f}%" for r in top))
            continue
        parts = [f"{r['roi_name']} {r['frac_of_lesion']*100:.1f}%" for r in rows]
        lines.append(f"{ses}: " + ", ".join(parts))
    lines += ["", "== interest 且占病灶≥1% 的跨 session 出现 =="]
    for rid, ses_list in sorted(by_roi.items(), key=lambda x: -len(set(x[1]))):
        lines.append(f"{rid} {names.get(rid, '')}: sessions={sorted(set(ses_list))}")
    report.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"写报告: {report}")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
