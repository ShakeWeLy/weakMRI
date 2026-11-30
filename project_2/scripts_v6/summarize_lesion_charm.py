#!/usr/bin/env python3
"""病灶@NMT 与 CHARM 交集汇总 + 简易趋势图。"""
from __future__ import annotations

import argparse
import csv
import re
from collections import Counter, defaultdict
from pathlib import Path

import nibabel as nib
import numpy as np
from PIL import Image, ImageDraw, ImageFont


L0_NAMES = {1: "Frontal", 90: "Parietal", 138: "Temporal", 231: "Occipital"}


def parse_labeltable(path: Path) -> dict[int, str]:
    names: dict[int, str] = {}
    if not path.is_file():
        return names
    text = path.read_text(encoding="utf-8", errors="replace")
    for m in re.finditer(r'"(\d+)"\s+"([^"]+)"', text):
        names[int(m.group(1))] = m.group(2)
    return names


def load_bin(path: Path) -> tuple[np.ndarray, nib.Nifti1Image]:
    img = nib.load(str(path))
    data = np.asanyarray(img.dataobj) > 0
    return data, img


def voxel_mm3(img: nib.Nifti1Image) -> float:
    zooms = img.header.get_zooms()[:3]
    return float(zooms[0] * zooms[1] * zooms[2])


def font(size: int = 14):
    for name in ("arial.ttf", r"C:\Windows\Fonts\arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True)
    ap.add_argument("--sessions", nargs="+", required=True)
    ap.add_argument("--ref-ses", default="ses-09")
    args = ap.parse_args()

    root = Path(args.root)
    names = parse_labeltable(root / "charm_labeltable.txt")
    names.update(L0_NAMES)

    charm_l0 = root / "CHARM_L0_nmt.nii.gz"
    charm_l2 = root / "CHARM_L2_nmt.nii.gz"
    if not charm_l0.is_file() or not charm_l2.is_file():
        raise SystemExit(f"缺少 CHARM NMT: {charm_l0} / {charm_l2}")

    l0_lab = np.asanyarray(nib.load(str(charm_l0)).dataobj).astype(np.int32)
    l2_lab = np.asanyarray(nib.load(str(charm_l2)).dataobj).astype(np.int32)
    vox = voxel_mm3(nib.load(str(charm_l0)))

    summary_rows = []
    overlap_rows = []
    ref_mask = None

    for ses in args.sessions:
        les_path = root / ses / "lesion_in_nmt.nii.gz"
        if not les_path.is_file():
            print(f"[跳过] {les_path}")
            continue
        les, les_img = load_bin(les_path)
        nvox = int(les.sum())
        vol = nvox * vox
        dice = None
        if ref_mask is not None:
            inter = int(np.logical_and(les, ref_mask).sum())
            dice = 2 * inter / max(1, nvox + int(ref_mask.sum()))
        if ses == args.ref_ses:
            ref_mask = les.copy()
            dice = 1.0
        summary_rows.append(
            {
                "ses": ses,
                "lesion_nvox_nmt": nvox,
                "lesion_vol_mm3": round(vol, 3),
                "dice_vs_ref_nmt": "" if dice is None else f"{dice:.4f}",
            }
        )

        # L0
        for rid, rname in L0_NAMES.items():
            ov = int(np.logical_and(les, l0_lab == rid).sum())
            if ov <= 0:
                continue
            overlap_rows.append(
                {
                    "ses": ses,
                    "charm_level": "L0",
                    "roi_id": rid,
                    "roi_name": rname,
                    "overlap_nvox": ov,
                    "overlap_vol_mm3": round(ov * vox, 3),
                    "frac_of_lesion": round(ov / max(1, nvox), 4),
                }
            )

        # L2
        masked = l2_lab[les]
        counts = Counter(int(x) for x in masked if int(x) > 0)
        for rid, ov in sorted(counts.items(), key=lambda kv: -kv[1]):
            overlap_rows.append(
                {
                    "ses": ses,
                    "charm_level": "L2",
                    "roi_id": rid,
                    "roi_name": names.get(rid, f"ROI{rid}"),
                    "overlap_nvox": ov,
                    "overlap_vol_mm3": round(ov * vox, 3),
                    "frac_of_lesion": round(ov / max(1, nvox), 4),
                }
            )

        # per-session top labels
        top = [r for r in overlap_rows if r["ses"] == ses and r["charm_level"] == "L2"][:8]
        print(f"\n{ses}: lesion {nvox} vox ({vol:.1f} mm³)")
        l0s = [r for r in overlap_rows if r["ses"] == ses and r["charm_level"] == "L0"]
        for r in l0s:
            print(f"  L0 {r['roi_name']}: {r['frac_of_lesion']*100:.1f}%")
        print("  L2 top:")
        for r in top:
            print(f"    {r['roi_id']} {r['roi_name']}: {r['frac_of_lesion']*100:.1f}% ({r['overlap_nvox']} vox)")

    sum_csv = root / "lesion_summary.csv"
    with sum_csv.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=["ses", "lesion_nvox_nmt", "lesion_vol_mm3", "dice_vs_ref_nmt"])
        w.writeheader()
        w.writerows(summary_rows)
    print(f"写表: {sum_csv}")

    ov_csv = root / "lesion_charm_overlap.csv"
    fields = ["ses", "charm_level", "roi_id", "roi_name", "overlap_nvox", "overlap_vol_mm3", "frac_of_lesion"]
    with ov_csv.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(overlap_rows)
    print(f"写表: {ov_csv}")

    # 跨 session 稳定出现的 L2 标签
    by_roi: dict[int, list[str]] = defaultdict(list)
    for r in overlap_rows:
        if r["charm_level"] == "L2" and r["frac_of_lesion"] >= 0.02:
            by_roi[int(r["roi_id"])].append(r["ses"])
    stable = sorted(
        ((rid, ses_list) for rid, ses_list in by_roi.items() if len(set(ses_list)) >= 3),
        key=lambda x: -len(set(x[1])),
    )
    report = root / "lesion_report.txt"
    lines = [
        "sub-092390 梗死灶 × CHARM 分析",
        f"几何说明: 全部 Slicer seg 的 reference geometry = {args.ref_ses} T1；",
        f"因此 mask→NMT 使用 {args.ref_ses} 的 AW 变换。",
        "",
        "== 体积随时间 ==",
    ]
    for r in summary_rows:
        lines.append(
            f"{r['ses']}: {r['lesion_vol_mm3']} mm³  (nvox={r['lesion_nvox_nmt']}, dice_vs_{args.ref_ses}={r['dice_vs_ref_nmt']})"
        )
    lines += ["", "== 各 session 病灶与 CHARM L0 交集 =="]
    for ses in args.sessions:
        rows = [r for r in overlap_rows if r["ses"] == ses and r["charm_level"] == "L0"]
        if not rows:
            continue
        parts = [f"{r['roi_name']} {r['frac_of_lesion']*100:.1f}%" for r in rows]
        lines.append(f"{ses}: " + ", ".join(parts))
    lines += ["", "== 跨 ≥3 个 session 且占病灶≥2% 的 CHARM L2 标签 =="]
    for rid, ses_list in stable:
        lines.append(f"{rid} {names.get(rid, '')}: sessions={sorted(set(ses_list))}")
    report.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"写报告: {report}")
    print("\n".join(lines))

    # 体积折线
    if summary_rows:
        w, h = 900, 420
        img = Image.new("RGB", (w, h), (255, 255, 255))
        draw = ImageDraw.Draw(img)
        ft = font(16)
        draw.text((40, 16), "Lesion volume on NMT (mm³)", fill=(0, 0, 0), font=ft)
        xs = list(range(len(summary_rows)))
        ys = [float(r["lesion_vol_mm3"]) for r in summary_rows]
        ymin, ymax = min(ys), max(ys)
        pad = (ymax - ymin) * 0.1 + 1e-6
        ymin, ymax = ymin - pad, ymax + pad
        x0, y0, x1, y1 = 70, 50, w - 40, h - 60
        draw.rectangle([x0, y0, x1, y1], outline=(180, 180, 180))
        pts = []
        for i, y in enumerate(ys):
            px = x0 + (i / max(1, len(xs) - 1)) * (x1 - x0)
            py = y1 - (y - ymin) / (ymax - ymin) * (y1 - y0)
            pts.append((px, py))
            draw.ellipse([px - 4, py - 4, px + 4, py + 4], fill=(214, 39, 40))
            draw.text((px - 18, y1 + 8), summary_rows[i]["ses"].replace("ses-", ""), fill=(0, 0, 0), font=ft)
        if len(pts) >= 2:
            draw.line(pts, fill=(214, 39, 40), width=3)
        draw.text((8, y0), f"{ymax:.0f}", fill=(80, 80, 80), font=ft)
        draw.text((8, y1 - 14), f"{ymin:.0f}", fill=(80, 80, 80), font=ft)
        png = root / "lesion_volume_trend.png"
        img.save(png)
        print(f"写图: {png}")


if __name__ == "__main__":
    main()
