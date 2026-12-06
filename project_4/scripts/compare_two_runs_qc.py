#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""两套 DWI→T1 结果并排对比图组（本地 vs 服务器旧跑等）。

对每个模态生成 2 列对比图（左 RUN_A，右 RUN_B），每列为 axi/cor/sag 三切面。
叠加渲染复用 scripts/qc_overlay_png.py（世界坐标重采样）。

用法:
  python compare_two_runs_qc.py \
      --run-a-label LOCAL --run-a-root .../ses-post5m \
      --run-b-label SERVER_OLD --run-b-root .../ses-post5m_service \
      --out-dir .../figs/compare_100308_post5m_local_vs_service

每个 run 的根目录需含 dwi/align_aw/{mean_b0_in_t1,dti_fa_in_t1,dti_fa_in_nmt,dwi_mask_in_t1_bin}.nii.gz
T1 底图依次尝试: dwi/align_aw/anat_nsu_LPI.nii.gz → anat_aw/*_aw/*_anat_nsu.nii.gz
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

import numpy as np
import nibabel as nib
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
OVERLAY_PY = HERE / "qc_overlay_png.py"
NMT_SS = HERE.parent / "atlas" / "NMT_v2.1_sym" / "NMT_v2.1_sym_05mm" / "NMT_v2.1_sym_05mm_SS.nii.gz"


def _font(size: int = 15) -> ImageFont.ImageFont:
    for name in (
        "C:/Windows/Fonts/msyh.ttc", "C:/Windows/Fonts/simhei.ttf",
        "DejaVuSans.ttf", "arial.ttf", "Arial.ttf",
    ):
        try:
            return ImageFont.truetype(name, size=size)
        except Exception:
            pass
    return ImageFont.load_default()


def find_t1(root: Path) -> Path | None:
    cand = root / "dwi" / "align_aw" / "anat_nsu_LPI.nii.gz"
    if cand.exists():
        return cand
    hits = sorted((root / "anat_aw").glob("*_aw/*_anat_nsu.nii.gz")) if (root / "anat_aw").exists() else []
    return hits[0] if hits else None


def render(ulay: Path, out: Path, title: str, olay: Path | None, alpha: float = 0.5) -> Path | None:
    if not ulay.exists() or not OVERLAY_PY.exists():
        return None
    if olay is not None and not olay.exists():
        return None
    cmd = [
        sys.executable, str(OVERLAY_PY),
        "--ulay", str(ulay), "--out", str(out),
        "--title", title, "--alpha", str(alpha), "--height", "300",
    ]
    if olay is not None:
        cmd += ["--olay", str(olay)]
    try:
        subprocess.run(cmd, check=True, capture_output=True, text=True)
    except Exception as exc:
        print(f"  WARN render fail {out.name}: {exc}")
        return None
    return out if out.exists() else None


def side_by_side(img_a: Path | None, img_b: Path | None, out: Path,
                 head_a: str, head_b: str, main_title: str) -> Path:
    pad, gap, head_h = 16, 20, 34
    panels = []
    for p in (img_a, img_b):
        panels.append(Image.open(p).convert("RGB") if p and p.exists() else None)
    h = max(im.height for im in panels if im) if any(panels) else 300
    w_list = [im.width if im else 480 for im in panels]
    total_w = sum(w_list) + gap + pad * 2
    total_h = h + head_h + pad * 2 + 18
    canvas = Image.new("RGB", (total_w, total_h), (12, 12, 12))
    draw = ImageDraw.Draw(canvas)
    font = _font(15)
    draw.text((pad, 6), main_title, fill=(255, 255, 255), font=font)

    x = pad
    for im, w, head in zip(panels, w_list, (head_a, head_b)):
        draw.text((x, pad + head_h - 22), head, fill=(120, 220, 255), font=font)
        if im is not None:
            canvas.paste(im, (x, pad + head_h))
        else:
            draw.text((x + 8, pad + head_h + 8), "[缺文件]", fill=(150, 150, 150), font=font)
        x += w + gap
    out.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out)
    print(f"wrote {out}")
    return out


def dice_vs_t1(root: Path) -> dict:
    """dwi_mask_in_t1_bin 与 T1 (nsu>0) 的 Dice。"""
    aw = root / "dwi" / "align_aw"
    mask_p = aw / "dwi_mask_in_t1_bin.nii.gz"
    t1_p = find_t1(root)
    out = {"dice": None, "mask_vox": None, "t1_vox": None, "note": ""}
    if not mask_p.exists() or t1_p is None:
        out["note"] = "缺 mask 或 T1"
        return out
    m_img = nib.load(mask_p)
    m = np.asanyarray(m_img.dataobj) > 0.5
    t_img = nib.load(t1_p)
    t = np.asanyarray(t_img.dataobj)
    if t.shape != m.shape or not np.allclose(t_img.affine, m_img.affine, atol=1e-3):
        from nibabel.processing import resample_from_to
        t = np.asanyarray(
            resample_from_to(nib.Nifti1Image(t, t_img.affine), m_img, order=0).dataobj
        )
    tv = t > 0
    inter = int(np.logical_and(m, tv).sum())
    mv, tvn = int(m.sum()), int(tv.sum())
    out.update(
        dice=round(2 * inter / max(1, mv + tvn), 4),
        mask_vox=mv, t1_vox=tvn,
        note=f"inter={inter}",
    )
    return out


def main() -> None:
    ap = argparse.ArgumentParser(description="两套 DWI→T1 结果并排对比图组")
    ap.add_argument("--run-a-root", required=True)
    ap.add_argument("--run-b-root", required=True)
    ap.add_argument("--run-a-label", default="RUN_A")
    ap.add_argument("--run-b-label", default="RUN_B")
    ap.add_argument("--out-dir", required=True)
    ap.add_argument("--sid-ses", default="100308 ses-post5m")
    args = ap.parse_args()

    ra, rb = Path(args.run_a_root), Path(args.run_b_root)
    out_dir = Path(args.out_dir)
    tmp = out_dir / "_panels"
    tmp.mkdir(parents=True, exist_ok=True)

    t1_a, t1_b = find_t1(ra), find_t1(rb)
    aw_a, aw_b = ra / "dwi" / "align_aw", rb / "dwi" / "align_aw"
    sid = args.sid_ses

    rows = [
        ("b0_in_t1", "b0 in T1", t1_a, t1_b,
         aw_a / "mean_b0_in_t1.nii.gz", aw_b / "mean_b0_in_t1.nii.gz", 0.55),
        ("fa_in_t1", "FA in T1", t1_a, t1_b,
         aw_a / "dti_fa_in_t1.nii.gz", aw_b / "dti_fa_in_t1.nii.gz", 0.5),
        ("fa_on_nmt", "FA on NMT", NMT_SS, NMT_SS,
         aw_a / "dti_fa_in_nmt.nii.gz", aw_b / "dti_fa_in_nmt.nii.gz", 0.5),
        ("dwi_mask_in_t1", "DWI mask in T1", t1_a, t1_b,
         aw_a / "dwi_mask_in_t1_bin.nii.gz", aw_b / "dwi_mask_in_t1_bin.nii.gz", 0.35),
    ]

    boards = []
    for key, lab, ulay_a, ulay_b, olay_a, olay_b, alpha in rows:
        pa = pb = None
        if ulay_a is not None:
            pa = render(ulay_a, tmp / f"{key}_A.png", f"{args.run_a_label} · {lab}", olay_a, alpha)
        if ulay_b is not None:
            pb = render(ulay_b, tmp / f"{key}_B.png", f"{args.run_b_label} · {lab}", olay_b, alpha)
        boards.append(
            side_by_side(pa, pb, out_dir / f"{key}.png",
                         args.run_a_label, args.run_b_label,
                         f"{sid} | {lab} | left={args.run_a_label} right={args.run_b_label}")
        )

    # 指标
    da, db = dice_vs_t1(ra), dice_vs_t1(rb)
    lines = [
        f"{sid}  DWI-mask vs T1  Dice",
        f"  {args.run_a_label}: dice={da['dice']} mask_vox={da['mask_vox']} t1_vox={da['t1_vox']} ({da['note']})",
        f"  {args.run_b_label}: dice={db['dice']} mask_vox={db['mask_vox']} t1_vox={db['t1_vox']} ({db['note']})",
    ]
    (out_dir / "dice_compare.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))

    # 总板：4 张对比图纵向拼接
    imgs = [Image.open(p).convert("RGB") for p in boards if p and p.exists()]
    if imgs:
        w = max(im.width for im in imgs)
        h = sum(im.height for im in imgs) + 12 * (len(imgs) - 1)
        canvas = Image.new("RGB", (w, h), (12, 12, 12))
        y = 0
        for im in imgs:
            canvas.paste(im, (0, y))
            y += im.height + 12
        canvas.save(out_dir / "summary_board.png")
        print(f"wrote {out_dir / 'summary_board.png'}")


if __name__ == "__main__":
    main()
