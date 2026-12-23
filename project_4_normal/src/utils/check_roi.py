#!/usr/bin/env python3
"""SC 节点 ROI 重编号 + 小 ROI 保护 + 掉点审计（ss7 第 2 步）。

输入 <conn>/nodes_masked.nii.gz、nodes_unmasked.nii.gz、../mask.nii.gz
输出 nodes.nii.gz（1..N 连续编号）、nodes_labels.tsv、roi_audit.tsv
受保护 ROI（如 D99 PrCO=108）体积小、常被 DWI 掩膜切掉：掩膜后不足时从未掩膜版本恢复。
"""
import argparse
import re
from pathlib import Path

import nibabel as nib
import numpy as np


def labeltable(path: Path) -> dict[int, str]:
    if not path.is_file():
        return {}
    txt = path.read_text(encoding="utf-8", errors="replace")
    return {int(v): n.replace("&apos;", "'") for v, n in re.findall(r'"(\d+)"\s+"([^"]+)"', txt)}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("conn", type=Path)
    ap.add_argument("--labeltable", type=Path, default=None)
    ap.add_argument("--min-voxels", type=int, default=10)
    ap.add_argument("--protect", default="108", help="逗号分隔的标签号")
    a = ap.parse_args()

    img = nib.load(a.conn / "nodes_masked.nii.gz")
    data = np.asanyarray(img.dataobj).astype(np.int64)
    unmasked = np.asanyarray(nib.load(a.conn / "nodes_unmasked.nii.gz").dataobj).astype(np.int64)
    names = labeltable(a.labeltable or a.conn / "atlas_labeltable.txt")
    protect = {int(x) for x in a.protect.split(",") if x.strip()}

    audit = []
    for lid in sorted(protect):
        n_m, n_u = int((data == lid).sum()), int((unmasked == lid).sum())
        if n_m < 1 <= n_u:
            data[unmasked == lid] = lid
        audit.append((lid, names.get(lid, ""), n_u, n_m, int((data == lid).sum())))

    out = np.zeros(data.shape, np.uint32)
    rows, dropped = [], []
    for old in (int(x) for x in np.unique(data) if x > 0):
        vox = int((data == old).sum())
        need = 1 if old in protect else a.min_voxels
        if vox < need:
            dropped.append((old, names.get(old, f"label_{old}"), vox))
            continue
        rows.append((len(rows) + 1, old, names.get(old, f"label_{old}"), vox))
        out[data == old] = len(rows)
    if not rows:
        raise SystemExit("无有效 ROI：检查图谱配准或降低 --min-voxels")

    nib.save(nib.Nifti1Image(out, img.affine, img.header), a.conn / "nodes.nii.gz")
    with open(a.conn / "nodes_labels.tsv", "w", encoding="utf-8") as f:
        f.write("node_id\toriginal_label\tname\tn_voxels\n")
        f.writelines(f"{n}\t{o}\t{nm}\t{v}\n" for n, o, nm, v in rows)
    with open(a.conn / "roi_audit.tsv", "w", encoding="utf-8") as f:
        f.write("label\tname\tunmasked\tmasked\tfinal\n")
        f.writelines("\t".join(map(str, r)) + "\n" for r in audit)
        f.writelines(f"{o}\t{nm}\tdropped\t{v}\t0\n" for o, nm, v in dropped)
    print(f"节点 {len(rows)}，丢弃 {len(dropped)}（<{a.min_voxels} 体素），保护 {sorted(protect)}")


if __name__ == "__main__":
    main()
