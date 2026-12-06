#!/usr/bin/env python3
"""100308/ses-post5m: eddy on/off mean_b0 -> BIDS T1w affine + overlay PNGs.

Base is BIDS T1w (no local AW nsu). Registration via SimpleITK MI+affine
(faster than 3dAllineate full search). Same intent as 06_dwi_qc_aw.sh.
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
import SimpleITK as sitk
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(r"E:\MRI\project_4\100308\ses-post5m")
BIDS_T1 = Path(
    r"F:\MRI\project_4\data\bids\sub-100308\ses-post5m\anat\sub-100308_ses-post5m_T1w.nii.gz"
)
OUT = ROOT / "dwi_eddy_cmp" / "b0t1"
OUT.mkdir(parents=True, exist_ok=True)


def font(sz=15):
    for n in ("DejaVuSans.ttf", "arial.ttf", "Arial.ttf"):
        try:
            return ImageFont.truetype(n, size=sz)
        except Exception:
            pass
    return ImageFont.load_default()


def load_sitk(p: Path) -> sitk.Image:
    return sitk.ReadImage(str(p))


def to_numpy(img: sitk.Image) -> np.ndarray:
    return sitk.GetArrayFromImage(img).astype(np.float32)


def robust(x, lo=1, hi=99):
    x = x[np.isfinite(x)]
    if x.size == 0:
        return 0.0, 1.0
    m = x != 0
    xx = x[m] if m.any() else x
    a, b = np.percentile(xx, [lo, hi])
    if not np.isfinite(a) or a == b:
        return float(np.nanmin(xx)), float(np.nanmax(xx) + 1e-6)
    return float(a), float(b)


def to_u8(sl, vmin, vmax):
    y = (sl.astype(np.float32) - vmin) / (vmax - vmin + 1e-8)
    return (np.clip(y, 0, 1) * 255).astype(np.uint8)


def slice_rgb(base, olay, axis, idx, vmin, vmax, ovmax=1.0, alpha=0.5):
    if axis == 0:
        b = np.rot90(base[idx, :, :])
        o = np.rot90(olay[idx, :, :])
        lab = "sag"
    elif axis == 1:
        b = np.rot90(base[:, idx, :])
        o = np.rot90(olay[:, idx, :])
        lab = "cor"
    else:
        b = np.rot90(base[:, :, idx])
        o = np.rot90(olay[:, :, idx])
        lab = "axi"
    bu = to_u8(b, vmin, vmax)
    rgb = np.stack([bu] * 3, -1).astype(np.float32)
    ov = np.clip(o / max(ovmax, 1e-8), 0, 1)
    mask = ov > 0.2
    heat = np.zeros(b.shape + (3,), np.float32)
    heat[..., 0] = ov
    heat[..., 2] = 1 - ov
    rgb[mask] = (1 - alpha) * rgb[mask] + alpha * 255 * heat[mask]
    im = Image.fromarray(rgb.astype(np.uint8))
    d = ImageDraw.Draw(im)
    d.text((4, 4), lab, fill=(255, 255, 0), font=font(13))
    return im


def panel(base, olay, title, vmin, vmax, ovmax=1.0):
    z, y, x = base.shape
    idxs = [x // 2, y // 2, z // 2]
    ims = [
        slice_rgb(base, olay, 0, idxs[0], vmin, vmax, ovmax),
        slice_rgb(base, olay, 1, idxs[1], vmin, vmax, ovmax),
        slice_rgb(base, olay, 2, idxs[2], vmin, vmax, ovmax),
    ]
    w, h = ims[0].size
    pad = 6
    out = Image.new("RGB", (w * 3 + pad * 4, h + pad * 2 + 20), (18, 18, 18))
    d = ImageDraw.Draw(out)
    d.text((pad, 3), title, fill=(255, 255, 255), font=font(15))
    for i, im in enumerate(ims):
        out.paste(im, (pad + i * (w + pad), pad + 18))
    return out


def register_b0_to_t1(b0_path: Path, t1_path: Path, tag: str):
    fixed = sitk.Cast(load_sitk(t1_path), sitk.sitkFloat32)
    moving = sitk.Cast(load_sitk(b0_path), sitk.sitkFloat32)

    init = sitk.CenteredTransformInitializer(
        fixed,
        moving,
        sitk.AffineTransform(3),
        sitk.CenteredTransformInitializerFilter.GEOMETRY,
    )

    reg = sitk.ImageRegistrationMethod()
    reg.SetMetricAsMattesMutualInformation(numberOfHistogramBins=50)
    reg.SetMetricSamplingStrategy(reg.RANDOM)
    reg.SetMetricSamplingPercentage(0.2, seed=42)
    reg.SetInterpolator(sitk.sitkLinear)
    reg.SetOptimizerAsGradientDescent(
        learningRate=1.0,
        numberOfIterations=200,
        convergenceMinimumValue=1e-6,
        convergenceWindowSize=10,
    )
    reg.SetOptimizerScalesFromPhysicalShift()
    reg.SetShrinkFactorsPerLevel([4, 2, 1])
    reg.SetSmoothingSigmasPerLevel([2, 1, 0])
    reg.SmoothingSigmasAreSpecifiedInPhysicalUnitsOn()
    reg.SetInitialTransform(init, inPlace=False)

    out_tx = reg.Execute(fixed, moving)
    resampled = sitk.Resample(
        moving, fixed, out_tx, sitk.sitkLinear, 0.0, sitk.sitkFloat32
    )
    sitk.WriteImage(resampled, str(OUT / f"b0_{tag}_in_t1.nii.gz"))
    sitk.WriteTransform(out_tx, str(OUT / f"dwi2t1_{tag}.tfm"))

    mask_p = ROOT / "dwi_eddy_cmp" / tag / "dwi" / "dwi_mask.nii.gz"
    if mask_p.exists():
        m = sitk.Cast(load_sitk(mask_p), sitk.sitkFloat32)
        mres = sitk.Resample(
            m, fixed, out_tx, sitk.sitkNearestNeighbor, 0.0, sitk.sitkFloat32
        )
        sitk.WriteImage(mres, str(OUT / f"mask_{tag}_in_t1.nii.gz"))

    return resampled


def dice_masks(t1: sitk.Image, mask_tag: str):
    t1a = to_numpy(t1)
    nz = t1a[t1a > 0]
    thr = 0.25 * np.percentile(nz, 98)
    t1m = t1a > thr
    mp = OUT / f"mask_{mask_tag}_in_t1.nii.gz"
    if not mp.exists():
        return None
    ma = to_numpy(sitk.ReadImage(str(mp))) > 0.5
    inter = int(np.logical_and(ma, t1m).sum())
    d = 2.0 * inter / (ma.sum() + t1m.sum() + 1e-9)
    return float(d), int(ma.sum()), int(t1m.sum()), inter


def main():
    t1 = load_sitk(BIDS_T1)
    print("T1 size", t1.GetSize(), "spacing", t1.GetSpacing())

    results = {}
    for tag in ("no_eddy", "eddy"):
        b0p = ROOT / "dwi_eddy_cmp" / tag / "dwi" / "mean_b0.nii.gz"
        print(f"register {tag} ...")
        resampled = register_b0_to_t1(b0p, BIDS_T1, tag)
        results[tag] = to_numpy(resampled)
        st = dice_masks(t1, tag)
        if st:
            print(f"Dice_{tag}={st[0]:.4f} dwi={st[1]} t1={st[2]} ov={st[3]}")
            results[f"dice_{tag}"] = st[0]

    t1a = to_numpy(t1)
    both = np.concatenate(
        [results["no_eddy"].ravel()[::5], results["eddy"].ravel()[::5]]
    )
    vmin, vmax = robust(both, 2, 98)

    rows = []
    for tag, title in (
        ("no_eddy", "mean_b0 NO eddy -> T1"),
        ("eddy", "mean_b0 WITH eddy -> T1"),
    ):
        rows.append(panel(t1a, results[tag], title, vmin, vmax, ovmax=vmax))
    ad = np.abs(results["eddy"] - results["no_eddy"])
    rows.append(
        panel(
            t1a,
            ad,
            "|eddy - no_eddy| on T1",
            vmin,
            vmax,
            ovmax=float(np.percentile(ad, 99)),
        )
    )

    w = max(r.size[0] for r in rows)
    h = sum(r.size[1] for r in rows) + 8
    canvas = Image.new("RGB", (w, h), (8, 8, 8))
    y = 0
    for r in rows:
        canvas.paste(r, (0, y))
        y += r.size[1] + 4
    outp = OUT / "compare_b0_on_T1_eddy_vs_noeddy.png"
    canvas.save(outp)
    print("wrote", outp)

    lines = [
        f"base={BIDS_T1}",
        "note=BIDS T1w (local no AW nsu); SimpleITK MI+affine",
    ]
    for tag in ("no_eddy", "eddy"):
        if f"dice_{tag}" in results:
            lines.append(f"Dice_{tag}={results[f'dice_{tag}']:.4f}")
    (OUT / "summary_b0t1.txt").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
