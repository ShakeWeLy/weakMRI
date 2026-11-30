#!/usr/bin/env python3
"""三组兴趣 D99 ROI 空间分布图（Motor / Sensory / Parietal）。

类似论文 Figure 2A 的「多网络脑图」版式，但本图是 **D99 解剖分区 ROI 叠加**，
不是 ICA 静息态网络，色标为 ROI 内=1（属于该组），非 Z 分数。

输出（默认 {subj}/motor_roi_long/figures/）:
  roi_groups_fig2a_style.png      — 1×3 横排
  roi_groups_combined_overlay.png — 三组同色叠在同一脑模板
  nifti/group_{motor,sensory,parietal}_mask.nii.gz
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import nibabel as nib
import numpy as np

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))

from d99_motor_roi_config import DTI_ROI_IDS, GROUP_TITLES, PARTNER_GROUPS, SHORT  # noqa: E402
from motor_roi_plot_common import GROUP_MEAN_COLORS  # noqa: E402


def find_d99_nmt(subj: Path, ref_ses: str = "ses-01") -> Path:
    cands = [
        subj / "lesion_nmt" / "D99_in_NMT.nii.gz",
        subj / ref_ses / "anat_aw" / f"{subj.name}_aw" / "D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz",
    ]
    aw = subj / ref_ses / "anat_aw" / f"{subj.name}_aw"
    if aw.is_dir():
        cands.extend(sorted(aw.glob("D99*NMT*.nii.gz")))
    for p in cands:
        if p.is_file():
            return p
    raise SystemExit(f"找不到 D99 NMT atlas: {subj}")


def find_charm_template(subj: Path, ref_ses: str = "ses-01") -> Path | None:
    aw = subj / ref_ses / "anat_aw" / f"{subj.name}_aw"
    for p in (
        aw / "CHARM_in_NMT_v2.1_sym_05mm.nii.gz",
        subj / "lesion_nmt" / "CHARM_in_NMT.nii.gz",
    ):
        if p.is_file():
            return p
    return None


def name_to_label_ids() -> dict[str, int]:
    return {name: lid for lid, name in DTI_ROI_IDS.items()}


def build_group_mask(d99: np.ndarray, rois: list[str], idmap: dict[str, int]) -> np.ndarray:
    m = np.zeros(d99.shape, dtype=np.float32)
    for r in rois:
        lid = idmap.get(r)
        if lid is None:
            print(f"[警告] 无 D99 label: {r}")
            continue
        m[d99 == lid] = 1.0
    return m


def centroid_ijk(mask: np.ndarray) -> tuple[int, int, int]:
    pts = np.argwhere(mask > 0)
    if len(pts) == 0:
        c = np.array(mask.shape) // 2
        return int(c[0]), int(c[1]), int(c[2])
    c = pts.mean(axis=0)
    return int(c[0]), int(c[1]), int(c[2])


def _norm_bg(vol: np.ndarray, pct: tuple[float, float] = (2, 98)) -> np.ndarray:
    v = vol.astype(np.float64)
    pos = v[v > 0]
    if pos.size == 0:
        return np.zeros_like(v)
    lo, hi = np.percentile(pos, pct)
    if hi <= lo:
        hi = lo + 1
    out = np.clip((v - lo) / (hi - lo), 0, 1)
    return out


def _overlay_slice(bg2d: np.ndarray, mask2d: np.ndarray, rgb: tuple[float, float, float], alpha: float = 0.72):
    import matplotlib.pyplot as plt

    base = np.stack([bg2d, bg2d, bg2d], axis=-1)
    over = base.copy()
    sel = mask2d > 0.5
    for k in range(3):
        over[..., k] = np.where(sel, (1 - alpha) * base[..., k] + alpha * rgb[k], base[..., k])
    return over


def save_fig2a_style(
    out_path: Path,
    subj_name: str,
    bg: np.ndarray,
    group_masks: list[tuple[str, str, np.ndarray]],
) -> None:
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.colors import ListedColormap
    from matplotlib.patches import Patch

    bg_n = _norm_bg(bg)
    fig, axes = plt.subplots(1, 3, figsize=(11, 4.2), dpi=160)

    for ax, (gkey, gtitle, mask) in zip(axes, group_masks):
        cx, cy, cz = centroid_ijk(mask)
        rgb = tuple(c / 255 for c in GROUP_MEAN_COLORS[gkey])
        axial = _overlay_slice(bg_n[:, :, cz], mask[:, :, cz], rgb)
        sag = _overlay_slice(bg_n[cx, :, :], mask[cx, :, :], rgb)
        ax.imshow(axial, origin="lower", aspect="auto")
        inset = ax.inset_axes([0.62, 0.55, 0.36, 0.42])
        inset.imshow(sag, origin="lower", aspect="auto")
        inset.set_xticks([])
        inset.set_yticks([])
        for sp in inset.spines.values():
            sp.set_visible(True)
        rois = [SHORT.get(r, r) for r in dict(PARTNER_GROUPS)[gkey]]
        ax.set_title(f"{gtitle}\n({', '.join(rois)})", fontsize=9)
        ax.set_xticks([])
        ax.set_yticks([])
        ax.set_xlabel("axial @ group centroid", fontsize=8)

    cmap = ListedColormap([(0, 0, 0, 0), (0.85, 0.85, 0.85)])
    sm = plt.cm.ScalarMappable(cmap=cmap, norm=plt.Normalize(0, 1))
    sm.set_array([])
    cbar = fig.colorbar(sm, ax=axes, fraction=0.02, pad=0.02, shrink=0.7)
    cbar.set_label("ROI membership (1 = in group)", fontsize=9)
    cbar.set_ticks([0, 1])
    cbar.set_ticklabels(["background", "D99 ROI"])

    fig.suptitle(
        f"{subj_name}  Interest ROI groups on NMT (D99 parcellation)\n"
        "Not ICA/R SN — anatomical ROIs for motor / somatosensory / parietal analyses",
        fontsize=10,
        y=1.02,
    )
    legend_handles = [
        Patch(facecolor=tuple(c / 255 for c in GROUP_MEAN_COLORS[g]), label=GROUP_TITLES[g])
        for g, _ in PARTNER_GROUPS
    ]
    fig.legend(handles=legend_handles, loc="lower center", ncol=3, fontsize=8, frameon=False)

    fig.savefig(out_path, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print(f"写图: {out_path}")


def save_combined_overlay(
    out_path: Path,
    subj_name: str,
    bg: np.ndarray,
    group_masks: list[tuple[str, str, np.ndarray]],
) -> None:
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    bg_n = _norm_bg(bg)
    combined = np.zeros((*bg.shape, 3), dtype=np.float32)
    base = np.stack([bg_n, bg_n, bg_n], axis=-1)
    combined[:] = base
    for gkey, _, mask in group_masks:
        rgb = np.array(GROUP_MEAN_COLORS[gkey], dtype=np.float32) / 255.0
        sel = mask > 0.5
        combined[sel] = 0.35 * base[sel] + 0.65 * rgb

    cz = int(np.mean([centroid_ijk(m)[2] for _, _, m in group_masks]))
    sl = combined[:, :, cz, :]
    fig, ax = plt.subplots(figsize=(6, 5), dpi=160)
    ax.imshow(np.swapaxes(sl, 0, 1), origin="lower", aspect="auto")
    ax.set_title(f"{subj_name}  Combined ROI groups (axial)", fontsize=10)
    ax.axis("off")
    fig.savefig(out_path, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print(f"写图: {out_path}")


def run_group_brain_maps(subj: Path, ref_session: str = "ses-01", out_dir: Path | None = None) -> None:
    out_dir = out_dir or subj / "motor_roi_long" / "figures"
    nii_dir = out_dir / "nifti"
    out_dir.mkdir(parents=True, exist_ok=True)
    nii_dir.mkdir(parents=True, exist_ok=True)

    d99_p = find_d99_nmt(subj, ref_session)
    d99_img = nib.load(str(d99_p))
    d99 = np.asanyarray(d99_img.dataobj).astype(np.int32)
    charm_p = find_charm_template(subj, ref_session)
    if charm_p:
        bg = np.squeeze(np.asanyarray(nib.load(str(charm_p)).dataobj)).astype(np.float32)
        if bg.ndim != 3:
            bg = bg[..., 0].astype(np.float32)
        if bg.shape != d99.shape:
            print(f"[警告] CHARM {bg.shape} != D99 {d99.shape}，用 D99>0 作背景")
            bg = (d99 > 0).astype(np.float32)
    else:
        bg = (d99 > 0).astype(np.float32)

    idmap = name_to_label_ids()
    group_masks: list[tuple[str, str, np.ndarray]] = []
    for gkey, rois in PARTNER_GROUPS:
        mask = build_group_mask(d99, rois, idmap)
        vox = int((mask > 0).sum())
        print(f"{gkey}: {vox} voxels, ROIs={len(rois)}")
        group_masks.append((gkey, GROUP_TITLES[gkey], mask))
        nib.save(nib.Nifti1Image(mask, d99_img.affine, d99_img.header), nii_dir / f"group_{gkey}_mask.nii.gz")

    save_fig2a_style(out_dir / "roi_groups_fig2a_style.png", subj.name, bg, group_masks)
    save_combined_overlay(out_dir / "roi_groups_combined_overlay.png", subj.name, bg, group_masks)

    readme = out_dir / "README_roi_brain_maps.txt"
    readme.write_text(
        "\n".join(
            [
                "roi_groups_fig2a_style.png — 三组 ROI 空间位置（版式类似 Fig 2A，非 ICA）",
                "roi_groups_combined_overlay.png — 三组叠在同一轴位切片",
                "nifti/group_*_mask.nii.gz — 各组二值 mask（NMT 空间）",
                "",
                "与文献 Fig 2A 的区别:",
                "  文献: ICA 静息态网络 (DMN/SMN/SN/VSN)，色标为 Z 分数",
                "  本图: D99 解剖标签 ROI，按 motor/sensory/parietal 分组，色标=是否属于该组",
                "",
                f"D99 atlas: {d99_p}",
                f"Background: {charm_p or 'D99>0'}",
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    print(f"写说明: {readme}")


def main() -> None:
    ap = argparse.ArgumentParser(description="三组 D99 ROI 脑图（Fig 2A 风格版式）")
    ap.add_argument("--subj-root", required=True)
    ap.add_argument("--ref-session", default="ses-01")
    ap.add_argument("--out-dir", default="")
    args = ap.parse_args()
    subj = Path(args.subj_root)
    out_dir = Path(args.out_dir) if args.out_dir else None
    run_group_brain_maps(subj, args.ref_session, out_dir)


if __name__ == "__main__":
    main()
