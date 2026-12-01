#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""Build group-meeting figures + PPT from project_4 session outputs."""
from __future__ import annotations

import csv
import re
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib import font_manager

# Prefer Chinese-capable fonts on Windows
for _fname in ("Microsoft YaHei", "SimHei", "Noto Sans CJK SC", "Arial Unicode MS"):
    try:
        font_manager.findfont(_fname, fallback_to_default=False)
        plt.rcParams["font.sans-serif"] = [_fname, "DejaVu Sans"]
        break
    except Exception:
        continue
plt.rcParams["axes.unicode_minus"] = False

import nibabel as nib
import numpy as np
from pptx import Presentation
from pptx.dml.color import RGBColor
from pptx.enum.shapes import MSO_SHAPE
from pptx.enum.text import PP_ALIGN
from pptx.util import Inches, Pt


def _rgb(hex_color: str) -> RGBColor:
    h = hex_color.lstrip("#")
    return RGBColor(int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))

# Windows Python: use drive-letter paths (Git Bash /e/... is not reliable here)
OUT = Path("E:/MRI/project_4")
FIG = Path("E:/MRI/project_4/_group_meeting/figs")
PPT_DIR = Path("F:/MRI/project_4/docs/group_meeting")
FIG.mkdir(parents=True, exist_ok=True)
PPT_DIR.mkdir(parents=True, exist_ok=True)

DTI_ONLY = ["00235", "00238", "00265"]
MULTI = ["081026", "100308", "150222"]
ALL_IDS = DTI_ONLY + MULTI

SES_ORDER = ["ses-pre", "ses-post1m", "ses-post2p5m", "ses-post5m", "ses-post6m", "ses-post9m", "ses-post11m"]
SES_LABEL = {
    "ses-pre": "pre",
    "ses-post1m": "1m",
    "ses-post2p5m": "2.5m",
    "ses-post5m": "5m",
    "ses-post6m": "6m",
    "ses-post9m": "9m",
    "ses-post11m": "11m",
}

# Visual style
C_BG = "#F7F5F1"
C_INK = "#1F2A2E"
C_ACCENT = "#0B6E4F"
C_ACCENT2 = "#C45C26"
C_MUTED = "#6B7280"
C_DTI = "#1D4E89"
C_MULTI = "#0B6E4F"


def mid_slices(vol: np.ndarray):
    z, y, x = [s // 2 for s in vol.shape]
    return vol[:, :, x], vol[:, y, :], vol[z, :, :]


def robust_lim(a: np.ndarray, p=(2, 98)):
    a = a[np.isfinite(a)]
    if a.size == 0:
        return 0.0, 1.0
    lo, hi = np.percentile(a, p)
    if hi <= lo:
        hi = lo + 1e-6
    return float(lo), float(hi)


def save_ortho(path: Path, under: np.ndarray, over: np.ndarray | None, title: str, cmap="gray", ocmap="hot", alpha=0.45):
    fig, axes = plt.subplots(1, 3, figsize=(10.5, 3.6), facecolor=C_BG)
    titles = ["sag", "cor", "axi"]
    u_views = mid_slices(under)
    o_views = mid_slices(over) if over is not None else (None, None, None)
    ulo, uhi = robust_lim(under)
    for ax, uv, ov, t in zip(axes, u_views, o_views, titles):
        ax.set_facecolor(C_BG)
        ax.imshow(np.rot90(uv), cmap=cmap, vmin=ulo, vmax=uhi, origin="lower")
        if ov is not None:
            m = np.rot90(ov)
            if np.nanmax(m) > 0:
                if np.nanmax(m) <= 1.5 and np.nanmin(m) >= 0:
                    # mask-like
                    masked = np.ma.masked_where(m < 0.5, m)
                    ax.imshow(masked, cmap=ocmap, alpha=alpha, origin="lower", vmin=0, vmax=1)
                else:
                    masked = np.ma.masked_where(~np.isfinite(m) | (m <= 0), m)
                    olo, ohi = robust_lim(m[m > 0]) if np.any(m > 0) else (0, 1)
                    ax.imshow(masked, cmap=ocmap, alpha=alpha, origin="lower", vmin=olo, vmax=ohi)
        ax.set_title(t, fontsize=10, color=C_INK)
        ax.axis("off")
    fig.suptitle(title, fontsize=12, color=C_INK, y=1.02)
    fig.tight_layout()
    fig.savefig(path, dpi=140, bbox_inches="tight", facecolor=C_BG)
    plt.close(fig)


def load_nii(p: Path):
    if not p.exists():
        return None
    return np.asanyarray(nib.load(str(p)).dataobj, dtype=np.float32)


def parse_connectome_summary(p: Path) -> dict:
    d = {}
    if not p.exists():
        return d
    for line in p.read_text(encoding="utf-8", errors="ignore").splitlines():
        if ":" not in line:
            continue
        k, v = line.split(":", 1)
        d[k.strip()] = v.strip()
    return d


def parse_shape(s: str) -> int | None:
    m = re.search(r"\((\d+)", s or "")
    return int(m.group(1)) if m else None


def parse_tck_count(p: Path) -> int | None:
    if not p.exists():
        return None
    txt = p.read_text(encoding="utf-8", errors="ignore")
    m = re.search(r"count:\s+(\d+)", txt)
    return int(m.group(1)) if m else None


def parse_ss_review(p: Path) -> dict:
    out = {}
    if not p.exists():
        return out
    for line in p.read_text(encoding="utf-8", errors="ignore").splitlines():
        if ":" not in line:
            continue
        k, v = line.split(":", 1)
        out[k.strip()] = v.strip()
    return out


def find_ss_review(ses_dir: Path) -> Path | None:
    fr = ses_dir / "func_rest"
    if not fr.exists():
        return None
    hits = list(fr.rglob("out.ss_review*.txt"))
    return hits[0] if hits else None


def fa_stats(fa: np.ndarray, mask: np.ndarray | None) -> dict:
    if fa is None:
        return {}
    m = np.isfinite(fa) & (fa > 0)
    if mask is not None:
        m &= mask > 0.5
    vals = fa[m]
    if vals.size == 0:
        return {}
    return {
        "fa_mean": float(np.mean(vals)),
        "fa_median": float(np.median(vals)),
        "fa_p95": float(np.percentile(vals, 95)),
        "n_vox": int(vals.size),
    }


def parse_netcc_cc(path: Path) -> tuple[np.ndarray | None, list[str]]:
    if not path.exists():
        return None, []
    lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
    labels: list[str] = []
    i = 0
    while i < len(lines):
        if lines[i].strip().startswith("# WITH_ROI_LABELS"):
            if i + 1 < len(lines):
                labels = [x.strip() for x in lines[i + 1].split("\t") if x.strip()]
            i += 2
            continue
        if lines[i].strip() == "# CC":
            i += 1
            rows = []
            while i < len(lines) and not lines[i].strip().startswith("#"):
                vals = [float(x) for x in lines[i].replace("\t", " ").split() if x.strip()]
                if vals:
                    rows.append(vals)
                i += 1
            if rows:
                return np.asarray(rows, dtype=np.float32), labels
            return None, labels
        i += 1
    return None, labels


def fc_heatmap_from_netcc(netcc: Path, out_png: Path, title: str):
    mat, labels = parse_netcc_cc(netcc)
    if mat is None:
        return False
    fig, ax = plt.subplots(figsize=(5.0, 4.4), facecolor=C_BG)
    ax.set_facecolor(C_BG)
    im = ax.imshow(mat, cmap="RdBu_r", vmin=-1, vmax=1, interpolation="nearest")
    ax.set_title(title, fontsize=11, color=C_INK)
    if len(labels) == mat.shape[0] and mat.shape[0] <= 8:
        ax.set_xticks(range(len(labels)))
        ax.set_yticks(range(len(labels)))
        ax.set_xticklabels(labels, rotation=45, ha="right", fontsize=8)
        ax.set_yticklabels(labels, fontsize=8)
    else:
        ax.set_xlabel("ROI")
        ax.set_ylabel("ROI")
    fig.colorbar(im, ax=ax, fraction=0.046, pad=0.04)
    fig.tight_layout()
    fig.savefig(out_png, dpi=140, bbox_inches="tight", facecolor=C_BG)
    plt.close(fig)
    return True


def connectome_heatmap(csv_path: Path, out_png: Path, title: str):
    if not csv_path.exists():
        return False
    mat = np.loadtxt(csv_path, delimiter=",")
    if mat.ndim != 2:
        return False
    fig, ax = plt.subplots(figsize=(5.2, 4.6), facecolor=C_BG)
    ax.set_facecolor(C_BG)
    show = np.log1p(mat)
    im = ax.imshow(show, cmap="magma", interpolation="nearest")
    ax.set_title(title, fontsize=11, color=C_INK)
    ax.set_xlabel("node")
    ax.set_ylabel("node")
    cb = fig.colorbar(im, ax=ax, fraction=0.046, pad=0.04)
    cb.set_label("log1p(count)")
    n = mat.shape[0]
    dens = (mat > 0).sum() / max(n * (n - 1), 1)
    ax.text(
        0.02,
        -0.12,
        f"nodes={n}  nonzero={(mat > 0).sum()}  dens≈{dens:.3f}",
        transform=ax.transAxes,
        fontsize=8,
        color=C_MUTED,
    )
    fig.tight_layout()
    fig.savefig(out_png, dpi=140, bbox_inches="tight", facecolor=C_BG)
    plt.close(fig)
    return True


def make_dti_only_qc():
    rows = []
    for sid in DTI_ONLY:
        ses = OUT / sid / "ses-pre"
        dwi = ses / "dwi"
        fa = load_nii(dwi / "dti_fa.nii.gz")
        md = load_nii(dwi / "dti_md.nii.gz")
        b0 = load_nii(dwi / "mean_b0.nii.gz")
        mask = load_nii(dwi / "dwi_mask.nii.gz")
        fa_t1 = load_nii(dwi / "align_aw" / "dti_fa_in_t1.nii.gz")
        b0_t1 = load_nii(dwi / "align_aw" / "mean_b0_in_t1.nii.gz")
        mask_t1 = load_nii(dwi / "align_aw" / "dwi_mask_in_t1_bin.nii.gz")

        if b0 is not None and fa is not None:
            save_ortho(FIG / f"{sid}_fa_on_b0.png", b0, fa, f"{sid} ses-pre  FA on b0", ocmap="hot", alpha=0.5)
        if b0 is not None and mask is not None:
            save_ortho(FIG / f"{sid}_mask_on_b0.png", b0, mask, f"{sid} ses-pre  DWI mask on b0", ocmap="cool", alpha=0.35)
        if b0_t1 is not None and fa_t1 is not None:
            save_ortho(FIG / f"{sid}_fa_in_t1.png", b0_t1, fa_t1, f"{sid} ses-pre  FA in T1 space", ocmap="hot", alpha=0.5)
        if b0_t1 is not None and mask_t1 is not None:
            save_ortho(FIG / f"{sid}_mask_in_t1.png", b0_t1, mask_t1, f"{sid} ses-pre  mask in T1", ocmap="cool", alpha=0.35)

        connectome_heatmap(
            dwi / "connectome" / "connectome_count.csv",
            FIG / f"{sid}_connectome.png",
            f"{sid} structural connectome (count)",
        )

        # FA histogram
        st = fa_stats(fa, mask)
        if fa is not None and st:
            fig, ax = plt.subplots(figsize=(4.8, 3.2), facecolor=C_BG)
            ax.set_facecolor(C_BG)
            vals = fa[(mask > 0.5) & np.isfinite(fa) & (fa > 0)] if mask is not None else fa[np.isfinite(fa) & (fa > 0)]
            ax.hist(vals, bins=60, color=C_DTI, alpha=0.85)
            ax.axvline(st["fa_mean"], color=C_ACCENT2, ls="--", label=f"mean={st['fa_mean']:.3f}")
            ax.set_xlabel("FA")
            ax.set_ylabel("voxels")
            ax.set_title(f"{sid} FA in DWI mask")
            ax.legend(fontsize=8)
            fig.tight_layout()
            fig.savefig(FIG / f"{sid}_fa_hist.png", dpi=140, bbox_inches="tight", facecolor=C_BG)
            plt.close(fig)

        summ = parse_connectome_summary(dwi / "connectome" / "connectome_summary.txt")
        tck = parse_tck_count(dwi / "tckinfo.txt")
        rows.append(
            {
                "id": sid,
                "group": "DTI-only",
                "tracks": tck,
                "nodes": parse_shape(summ.get("matrix_shape", "")),
                "nonzero_edges": _to_float(summ.get("nonzero_edges")),
                "stream_sum": _to_float(summ.get("streamline_assignments_sum")),
                "edge_mean": _to_float(summ.get("edge_mean_nonzero")),
                **st,
            }
        )
    return rows


def _to_float(x):
    if x is None:
        return None
    try:
        return float(str(x).replace(",", ""))
    except Exception:
        return None


def make_multi_metrics():
    rows = []
    long_rows = []
    for sid in MULTI:
        ses = OUT / sid / "ses-pre"
        dwi = ses / "dwi"
        fa = load_nii(dwi / "dti_fa.nii.gz")
        mask = load_nii(dwi / "dwi_mask.nii.gz")
        st = fa_stats(fa, mask)
        summ = parse_connectome_summary(dwi / "connectome" / "connectome_summary.txt")
        tck = parse_tck_count(dwi / "tckinfo.txt")
        connectome_heatmap(
            dwi / "connectome" / "connectome_count.csv",
            FIG / f"{sid}_connectome.png",
            f"{sid} structural connectome (count)",
        )
        # FC CHARM level 000 (4 nets) + 003 (54)
        fpp = ses / "func_pp"
        for lv, tag in [("000", "CHARM0"), ("003", "CHARM3")]:
            hits = sorted(fpp.glob(f"*CHARM*{lv}.netcc"))
            if hits:
                fc_heatmap_from_netcc(hits[0], FIG / f"{sid}_fc_{tag}.png", f"{sid} FC {tag} (ses-pre)")

        anat_dice = None
        ad = ses / "qc" / "anat_dice.txt"
        if ad.exists():
            try:
                anat_dice = float(ad.read_text().strip().split()[0])
            except Exception:
                pass
        dwi_dice = None
        dd = dwi / "align_aw" / "dice_dwi_t1.txt"
        if dd.exists():
            for line in dd.read_text().splitlines():
                if "Dice_dwi_vs_t1" in line:
                    dwi_dice = float(line.split("=")[-1])

        ss = find_ss_review(ses)
        ss_d = parse_ss_review(ss) if ss else {}
        rows.append(
            {
                "id": sid,
                "group": "multi",
                "tracks": tck,
                "nodes": parse_shape(summ.get("matrix_shape", "")),
                "nonzero_edges": _to_float(summ.get("nonzero_edges")),
                "stream_sum": _to_float(summ.get("streamline_assignments_sum")),
                "edge_mean": _to_float(summ.get("edge_mean_nonzero")),
                "density": _to_float(summ.get("density")),
                "anat_dice": anat_dice,
                "dwi_dice": dwi_dice,
                "avg_mot": _to_float(ss_d.get("average motion (per TR)")),
                "censor_frac": _to_float(ss_d.get("censor fraction")),
                "df_frac": _to_float(ss_d.get("final DF fraction")),
                **st,
            }
        )

        # longitudinal
        for ses_name in SES_ORDER:
            sdir = OUT / sid / ses_name
            if not sdir.exists():
                continue
            ss = find_ss_review(sdir)
            if not ss:
                continue
            ss_d = parse_ss_review(ss)
            long_rows.append(
                {
                    "id": sid,
                    "ses": ses_name,
                    "label": SES_LABEL[ses_name],
                    "avg_mot": _to_float(ss_d.get("average motion (per TR)")),
                    "censor_frac": _to_float(ss_d.get("censor fraction")),
                    "max_disp": _to_float(ss_d.get("max motion displacement")),
                }
            )

        # longitudinal connectome stream sum if available
        for ses_name in SES_ORDER:
            sdir = OUT / sid / ses_name
            summ = parse_connectome_summary(sdir / "dwi" / "connectome" / "connectome_summary.txt")
            if summ:
                long_rows.append(
                    {
                        "id": sid,
                        "ses": ses_name,
                        "label": SES_LABEL[ses_name],
                        "stream_sum": _to_float(summ.get("streamline_assignments_sum")),
                        "nonzero_edges": _to_float(summ.get("nonzero_edges")),
                        "nodes": parse_shape(summ.get("matrix_shape", "")),
                    }
                )
    return rows, long_rows


def plot_summary_bars(dti_rows, multi_rows):
    all_rows = dti_rows + multi_rows
    ids = [r["id"] for r in all_rows]
    colors = [C_DTI if r["group"] == "DTI-only" else C_MULTI for r in all_rows]

    # tracks
    fig, ax = plt.subplots(figsize=(7.2, 3.6), facecolor=C_BG)
    ax.set_facecolor(C_BG)
    vals = [r.get("tracks") or 0 for r in all_rows]
    ax.bar(ids, vals, color=colors)
    ax.set_ylabel("streamlines (tckgen)")
    ax.set_title("纤维追踪条数（注意参数不一致）")
    ax.tick_params(axis="x", rotation=0)
    for i, v in enumerate(vals):
        ax.text(i, v, f"{v/1e6:.1f}M" if v else "NA", ha="center", va="bottom", fontsize=8)
    fig.tight_layout()
    fig.savefig(FIG / "summary_tracks.png", dpi=140, bbox_inches="tight", facecolor=C_BG)
    plt.close(fig)

    # stream assignment sum
    fig, ax = plt.subplots(figsize=(7.2, 3.6), facecolor=C_BG)
    ax.set_facecolor(C_BG)
    vals = [r.get("stream_sum") or 0 for r in all_rows]
    ax.bar(ids, vals, color=colors)
    ax.set_ylabel("assigned streamlines (sum)")
    ax.set_title("连接组赋值 streamline 总和（ses-pre）")
    fig.tight_layout()
    fig.savefig(FIG / "summary_stream_sum.png", dpi=140, bbox_inches="tight", facecolor=C_BG)
    plt.close(fig)

    # FA mean
    fig, ax = plt.subplots(figsize=(7.2, 3.6), facecolor=C_BG)
    ax.set_facecolor(C_BG)
    vals = [r.get("fa_mean") or np.nan for r in all_rows]
    ax.bar(ids, vals, color=colors)
    ax.set_ylabel("mean FA (DWI mask)")
    ax.set_title("全脑 mask 内平均 FA（ses-pre）")
    ax.set_ylim(0, max([v for v in vals if np.isfinite(v)] + [0.4]) * 1.25)
    fig.tight_layout()
    fig.savefig(FIG / "summary_fa_mean.png", dpi=140, bbox_inches="tight", facecolor=C_BG)
    plt.close(fig)

    # nodes
    fig, ax = plt.subplots(figsize=(7.2, 3.6), facecolor=C_BG)
    ax.set_facecolor(C_BG)
    vals = [r.get("nodes") or 0 for r in all_rows]
    ax.bar(ids, vals, color=colors)
    ax.set_ylabel("connectome nodes")
    ax.set_title("结构连接组节点数（atlas/覆盖差异）")
    for i, v in enumerate(vals):
        ax.text(i, v, str(v), ha="center", va="bottom", fontsize=8)
    fig.tight_layout()
    fig.savefig(FIG / "summary_nodes.png", dpi=140, bbox_inches="tight", facecolor=C_BG)
    plt.close(fig)


def plot_longitudinal(long_rows):
    # motion
    fig, ax = plt.subplots(figsize=(8.2, 4.0), facecolor=C_BG)
    ax.set_facecolor(C_BG)
    for sid, color in zip(MULTI, [C_MULTI, C_DTI, C_ACCENT2]):
        pts = [r for r in long_rows if r["id"] == sid and r.get("avg_mot") is not None]
        # unique by ses
        seen = {}
        for r in pts:
            seen[r["ses"]] = r
        ordered = [seen[s] for s in SES_ORDER if s in seen]
        if not ordered:
            continue
        xs = [SES_LABEL[r["ses"]] for r in ordered]
        ys = [r["avg_mot"] for r in ordered]
        ax.plot(xs, ys, marker="o", label=sid, color=color, lw=2)
    ax.axhline(0.1, color=C_MUTED, ls=":", label="motion limit 0.1")
    ax.set_ylabel("avg motion / TR")
    ax.set_title("纵向静息态头动（average motion per TR）")
    ax.legend(fontsize=8)
    fig.tight_layout()
    fig.savefig(FIG / "long_motion.png", dpi=140, bbox_inches="tight", facecolor=C_BG)
    plt.close(fig)

    # stream sum longitudinal
    fig, ax = plt.subplots(figsize=(8.2, 4.0), facecolor=C_BG)
    ax.set_facecolor(C_BG)
    for sid, color in zip(MULTI, [C_MULTI, C_DTI, C_ACCENT2]):
        pts = [r for r in long_rows if r["id"] == sid and r.get("stream_sum") is not None]
        seen = {}
        for r in pts:
            seen[r["ses"]] = r
        ordered = [seen[s] for s in SES_ORDER if s in seen]
        if not ordered:
            continue
        xs = [SES_LABEL[r["ses"]] for r in ordered]
        ys = [r["stream_sum"] for r in ordered]
        ax.plot(xs, ys, marker="o", label=sid, color=color, lw=2)
    ax.set_ylabel("assigned streamline sum")
    ax.set_title("纵向结构连接组：赋值 streamline 总和")
    ax.legend(fontsize=8)
    fig.tight_layout()
    fig.savefig(FIG / "long_stream_sum.png", dpi=140, bbox_inches="tight", facecolor=C_BG)
    plt.close(fig)


def plot_qc_dice(multi_rows):
    ids = [r["id"] for r in multi_rows if r.get("anat_dice") or r.get("dwi_dice")]
    if not ids:
        return
    fig, ax = plt.subplots(figsize=(6.5, 3.8), facecolor=C_BG)
    ax.set_facecolor(C_BG)
    x = np.arange(len(ids))
    anat = [next(r["anat_dice"] for r in multi_rows if r["id"] == i) for i in ids]
    dwi = [next(r["dwi_dice"] for r in multi_rows if r["id"] == i) for i in ids]
    w = 0.35
    ax.bar(x - w / 2, [a if a else 0 for a in anat], w, label="T1-NMT Dice", color=C_MULTI)
    ax.bar(x + w / 2, [d if d else 0 for d in dwi], w, label="DWI mask-T1 Dice", color=C_DTI)
    ax.set_xticks(x)
    ax.set_xticklabels(ids)
    ax.set_ylim(0, 1.05)
    ax.set_ylabel("Dice")
    ax.set_title("对齐质量（有定量 Dice 的个体）")
    ax.legend(fontsize=8)
    ax.axhline(0.8, color=C_MUTED, ls=":")
    fig.tight_layout()
    fig.savefig(FIG / "summary_dice.png", dpi=140, bbox_inches="tight", facecolor=C_BG)
    plt.close(fig)


def plot_cohort_overview():
    fig, ax = plt.subplots(figsize=(9.5, 4.2), facecolor=C_BG)
    ax.set_facecolor(C_BG)
    ax.set_xlim(0, 10)
    ax.set_ylim(0, 5)
    ax.axis("off")
    ax.text(0.3, 4.3, "Cohort A · DTI-only（00*）", fontsize=14, color=C_DTI, fontweight="bold")
    ax.text(0.3, 3.6, "00235 · 00238 · 00265", fontsize=12, color=C_INK)
    ax.text(0.3, 3.0, "ses-pre  ·  anat_aw + DTI → FA/MD + tractography + connectome", fontsize=10, color=C_MUTED)
    ax.text(0.3, 2.4, "无纵向 session / 无静息态", fontsize=10, color=C_MUTED)

    ax.text(5.2, 4.3, "Cohort B · 多模态纵向", fontsize=14, color=C_MULTI, fontweight="bold")
    ax.text(5.2, 3.6, "081026 · 100308 · 150222", fontsize=12, color=C_INK)
    ax.text(5.2, 3.0, "T1/NMT · DWI · 静息态 · CHARM/D99 FC", fontsize=10, color=C_MUTED)
    ax.text(5.2, 2.4, "pre + 术后多时点（~1–11m）", fontsize=10, color=C_MUTED)

    ax.add_patch(plt.Rectangle((0.15, 1.9), 4.5, 2.8, fill=False, ec=C_DTI, lw=2))
    ax.add_patch(plt.Rectangle((5.0, 1.9), 4.6, 2.8, fill=False, ec=C_MULTI, lw=2))
    ax.text(0.3, 1.2, "组会重点：管线完整性 · QC 对齐 · 连接组可比性注意点", fontsize=11, color=C_INK)
    fig.savefig(FIG / "cohort_overview.png", dpi=140, bbox_inches="tight", facecolor=C_BG)
    plt.close(fig)


# ---------------- PPT helpers ----------------
def set_run(run, text, size=18, bold=False, color=C_INK):
    run.text = text
    run.font.size = Pt(size)
    run.font.bold = bold
    run.font.color.rgb = _rgb(color)
    run.font.name = "Microsoft YaHei"


def add_title_slide(prs, title, subtitle):
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    fill = slide.shapes.add_shape(MSO_SHAPE.RECTANGLE, 0, 0, prs.slide_width, prs.slide_height)
    fill.fill.solid()
    fill.fill.fore_color.rgb = _rgb("0F2C24")
    fill.line.fill.background()
    tb = slide.shapes.add_textbox(Inches(0.7), Inches(2.2), Inches(12), Inches(1.2))
    p = tb.text_frame.paragraphs[0]
    r = p.add_run()
    set_run(r, title, size=36, bold=True, color="F7F5F1")
    tb2 = slide.shapes.add_textbox(Inches(0.7), Inches(3.5), Inches(12), Inches(1.2))
    p2 = tb2.text_frame.paragraphs[0]
    r2 = p2.add_run()
    set_run(r2, subtitle, size=16, color="B7C9C1")
    return slide


def add_section(prs, title, blurb=""):
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    _bg(slide, prs)
    tb = slide.shapes.add_textbox(Inches(0.7), Inches(2.6), Inches(12), Inches(1))
    p = tb.text_frame.paragraphs[0]
    r = p.add_run()
    set_run(r, title, size=32, bold=True)
    if blurb:
        tb2 = slide.shapes.add_textbox(Inches(0.7), Inches(3.6), Inches(12), Inches(1))
        p2 = tb2.text_frame.paragraphs[0]
        r2 = p2.add_run()
        set_run(r2, blurb, size=16, color=C_MUTED)
    return slide


def _bg(slide, prs, color="F7F5F1"):
    sh = slide.shapes.add_shape(MSO_SHAPE.RECTANGLE, 0, 0, prs.slide_width, prs.slide_height)
    sh.fill.solid()
    sh.fill.fore_color.rgb = _rgb(color)
    sh.line.fill.background()


def add_bullets(prs, title, bullets, note=None):
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    _bg(slide, prs)
    tb = slide.shapes.add_textbox(Inches(0.6), Inches(0.35), Inches(12), Inches(0.7))
    r = tb.text_frame.paragraphs[0].add_run()
    set_run(r, title, size=26, bold=True)
    body = slide.shapes.add_textbox(Inches(0.8), Inches(1.2), Inches(11.5), Inches(5.5))
    tf = body.text_frame
    tf.word_wrap = True
    for i, b in enumerate(bullets):
        p = tf.paragraphs[0] if i == 0 else tf.add_paragraph()
        p.level = 0
        r = p.add_run()
        set_run(r, "•  " + b, size=16)
        p.space_after = Pt(10)
    if note:
        nb = slide.shapes.add_textbox(Inches(0.8), Inches(6.7), Inches(11.5), Inches(0.5))
        r = nb.text_frame.paragraphs[0].add_run()
        set_run(r, note, size=12, color=C_MUTED)
    return slide


def add_image_slide(prs, title, image_paths, captions=None, cols=2):
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    _bg(slide, prs)
    tb = slide.shapes.add_textbox(Inches(0.5), Inches(0.25), Inches(12), Inches(0.55))
    r = tb.text_frame.paragraphs[0].add_run()
    set_run(r, title, size=22, bold=True)

    paths = [Path(p) for p in image_paths if p and Path(p).exists()]
    if not paths:
        body = slide.shapes.add_textbox(Inches(0.8), Inches(2.5), Inches(10), Inches(1))
        r = body.text_frame.paragraphs[0].add_run()
        set_run(r, "（本页图片缺失）", size=16, color=C_MUTED)
        return slide

    n = len(paths)
    cols = min(cols, n)
    rows = int(np.ceil(n / cols))
    left0, top0 = 0.45, 0.95
    gap_x, gap_y = 0.25, 0.35
    usable_w = 12.4 - gap_x * (cols - 1)
    usable_h = 6.2 - gap_y * (rows - 1)
    w = usable_w / cols
    h = usable_h / rows
    for i, p in enumerate(paths):
        r_i, c_i = divmod(i, cols)
        left = left0 + c_i * (w + gap_x)
        top = top0 + r_i * (h + gap_y)
        # keep aspect by limiting height a bit for caption
        img_h = h - 0.28 if captions else h
        slide.shapes.add_picture(str(p), Inches(left), Inches(top), width=Inches(w), height=Inches(img_h))
        if captions and i < len(captions):
            cap = slide.shapes.add_textbox(Inches(left), Inches(top + img_h), Inches(w), Inches(0.28))
            rr = cap.text_frame.paragraphs[0].add_run()
            set_run(rr, captions[i], size=10, color=C_MUTED)
            cap.text_frame.paragraphs[0].alignment = PP_ALIGN.CENTER
    return slide


def add_table_slide(prs, title, headers, rows):
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    _bg(slide, prs)
    tb = slide.shapes.add_textbox(Inches(0.5), Inches(0.3), Inches(12), Inches(0.55))
    r = tb.text_frame.paragraphs[0].add_run()
    set_run(r, title, size=22, bold=True)

    nrows = len(rows) + 1
    ncols = len(headers)
    table = slide.shapes.add_table(nrows, ncols, Inches(0.5), Inches(1.1), Inches(12.3), Inches(0.42 * nrows)).table
    for j, h in enumerate(headers):
        cell = table.cell(0, j)
        cell.text = h
        for p in cell.text_frame.paragraphs:
            for run in p.runs:
                run.font.bold = True
                run.font.size = Pt(11)
                run.font.name = "Microsoft YaHei"
    for i, row in enumerate(rows):
        for j, val in enumerate(row):
            cell = table.cell(i + 1, j)
            cell.text = "" if val is None else str(val)
            for p in cell.text_frame.paragraphs:
                for run in p.runs:
                    run.font.size = Pt(11)
                    run.font.name = "Microsoft YaHei"
    return slide


def first_existing(cands):
    for c in cands:
        p = Path(c)
        if p.exists():
            return p
    return None


def build_ppt(dti_rows, multi_rows):
    prs = Presentation()
    prs.slide_width = Inches(13.333)
    prs.slide_height = Inches(7.5)

    add_title_slide(
        prs,
        "猕猴 MRI 预处理结果汇报",
        "project_4 · 6 个体（3 DTI-only + 3 多模态纵向）· 组会",
    )

    add_bullets(
        prs,
        "今日内容",
        [
            "数据分群：00* 仅 DTI（00235/00238/00265） vs 多模态纵向（081026/100308/150222）",
            "Cohort A：FA/mask 对齐 QC + 结构连接组一览",
            "Cohort B：T1–NMT / DWI–T1 / 静息态头动 / FC 矩阵 + 纵向趋势",
            "跨个体可比性注意：追踪条数、atlas 节点数不完全一致",
            "小结与下一步",
        ],
    )

    add_image_slide(prs, "队列分群一览", [FIG / "cohort_overview.png"], cols=1)

    # summary tables
    def fmt(x, nd=3):
        if x is None:
            return "—"
        if isinstance(x, float):
            if abs(x) >= 1000:
                return f"{x:,.0f}"
            return f"{x:.{nd}f}"
        return str(x)

    headers = ["ID", "组", "tracks", "nodes", "edge≠0", "streamΣ", "FA mean"]
    table_rows = []
    for r in dti_rows + multi_rows:
        table_rows.append(
            [
                r["id"],
                r["group"],
                fmt(r.get("tracks"), 0),
                fmt(r.get("nodes"), 0),
                fmt(r.get("nonzero_edges"), 0),
                fmt(r.get("stream_sum"), 0),
                fmt(r.get("fa_mean"), 3),
            ]
        )
    add_table_slide(prs, "ses-pre 结构结果总表", headers, table_rows)

    add_image_slide(
        prs,
        "跨个体关键指标对比",
        [FIG / "summary_tracks.png", FIG / "summary_stream_sum.png", FIG / "summary_fa_mean.png", FIG / "summary_nodes.png"],
        captions=["追踪条数", "连接组赋值总和", "mask 内 mean FA", "连接组节点数"],
        cols=2,
    )

    # ===== Cohort A =====
    add_section(prs, "Cohort A · 00* 仅 DTI", "00235 / 00238 / 00265 · ses-pre")

    add_bullets(
        prs,
        "Cohort A 要点",
        [
            "三人均完成：DWI 预处理、FA/MD、iFOD2 追踪、CHARM 节点连接组",
            "本地打包无 anat NIfTI 体数据，QC 用 b0/FA/mask 及 T1 空间重采样结果",
            "00235/00238：tracks=2e6；00265：tckinfo 缺失（连接组仍在，streamΣ 偏低）",
            "节点数 98–113：覆盖/有效节点不完全一致，跨个体矩阵需对齐标签后再比",
        ],
        note="蓝=DTI-only；后续跨个体统计建议统一 atlas 与追踪参数。",
    )

    for sid in DTI_ONLY:
        imgs = [
            FIG / f"{sid}_fa_on_b0.png",
            FIG / f"{sid}_mask_on_b0.png",
            FIG / f"{sid}_fa_in_t1.png",
            FIG / f"{sid}_connectome.png",
        ]
        add_image_slide(
            prs,
            f"{sid} · DTI QC + 连接组",
            imgs,
            captions=["FA on b0", "mask on b0", "FA in T1 space", "connectome"],
            cols=2,
        )

    # ===== Cohort B =====
    add_section(prs, "Cohort B · 多模态纵向", "081026 / 100308 / 150222 · pre + 术后时点")

    mh = ["ID", "anat Dice", "DWI↔T1 Dice", "avg mot", "censor", "DF frac", "tracks"]
    mr = []
    for r in multi_rows:
        mr.append(
            [
                r["id"],
                fmt(r.get("anat_dice"), 3),
                fmt(r.get("dwi_dice"), 3),
                fmt(r.get("avg_mot"), 4),
                fmt(r.get("censor_frac"), 4),
                fmt(r.get("df_frac"), 3),
                fmt(r.get("tracks"), 0),
            ]
        )
    add_table_slide(prs, "Cohort B · ses-pre QC 定量", mh, mr)

    add_image_slide(prs, "对齐 Dice（有定量者）", [FIG / "summary_dice.png"], cols=1)

    # existing QC images
    for sid in MULTI:
        if sid == "081026":
            imgs = [
                first_existing([OUT / sid / "ses-pre" / "qc_png" / "qc_aw_t1_on_nmt.png"]),
                first_existing([OUT / sid / "ses-pre" / "qc_png" / "qc_fa_on_t1.png"]),
                first_existing([OUT / sid / "ses-pre" / "qc_png" / "qc_b0_on_t1.png"]),
                first_existing([OUT / sid / "ses-pre" / "qc_png" / "qc_fmri_epi_on_t1.png"]),
                first_existing([OUT / sid / "ses-pre" / "dwi" / "connectome" / "qc_connectome.png"]),
                first_existing(
                    [
                        OUT / sid / "ses-pre" / "func_pp" / "qc_fc_CHARM_000.png",
                        FIG / f"{sid}_fc_CHARM0.png",
                    ]
                ),
            ]
            caps = ["T1 on NMT", "FA on T1", "b0 on T1", "EPI on T1", "connectome", "FC CHARM0"]
        else:
            imgs = [
                first_existing([OUT / sid / "ses-pre" / "qc" / "anat_t1_on_nmt.axi.png"]),
                first_existing([OUT / sid / "ses-pre" / "dwi" / "align_aw" / "qc_fa_on_t1.axi.png"]),
                first_existing([OUT / sid / "ses-pre" / "dwi" / "align_aw" / "qc_b0_on_t1.axi.png"]),
                first_existing([OUT / sid / "ses-pre" / "dwi" / "align_aw" / "qc_dwimask_on_t1.axi.png"]),
                first_existing([OUT / sid / "ses-pre" / "dwi" / "connectome" / "qc_connectome.png"]),
                first_existing([FIG / f"{sid}_fc_CHARM0.png", FIG / f"{sid}_connectome.png"]),
            ]
            caps = ["T1 on NMT", "FA on T1", "b0 on T1", "DWI mask", "connectome", "FC CHARM0"]
        add_image_slide(prs, f"{sid} ses-pre · 多模态 QC 拼图", imgs, captions=caps, cols=3)

    add_image_slide(
        prs,
        "Cohort B · 静息态 FC（CHARM level-3，54 ROI）",
        [FIG / f"{sid}_fc_CHARM3.png" for sid in MULTI],
        captions=MULTI,
        cols=3,
    )

    add_image_slide(
        prs,
        "纵向：头动与结构连接组",
        [FIG / "long_motion.png", FIG / "long_stream_sum.png"],
        captions=["静息态头动", "连接组赋值总和"],
        cols=2,
    )

    # connectome gallery all six
    add_image_slide(
        prs,
        "六个体结构连接组矩阵（ses-pre，log1p count）",
        [FIG / f"{sid}_connectome.png" for sid in ALL_IDS],
        captions=ALL_IDS,
        cols=3,
    )

    add_bullets(
        prs,
        "可比性与局限（汇报时主动说明）",
        [
            "追踪参数：00*/081026 多为 2e6 tracks；100308/150222 为 1e6 — 绝对边权不可直接比",
            "节点数：081026≈163（CHARM 更全），其余≈96–113 — 矩阵尺寸不同",
            "00265：无 tckinfo，streamΣ 明显偏低，建议复查追踪/赋值步骤",
            "本地 100308_pre / 150222_pre 为旧扁平冗余；正式结果以 id/ses-* 为准",
            "081026 的 QC PNG 风格与后两人略异（早期打包），结论看定量指标更稳",
        ],
    )

    add_bullets(
        prs,
        "小结与下一步",
        [
            "六个体核心产物齐：DTI 指标 + 连接组；三人另有静息态预处理与 FC",
            "对齐 QC：100308/150222 anat Dice>0.92，DWI↔T1 Dice>0.82；头动整体良好",
            "下一步建议：① 统一 tracks/atlas 再做跨个体统计 ② 00265 追踪复核 ③ 纵向 FC/连接组差分数理",
            "本 PPT 与图：project_4/docs/group_meeting/ 与 E 盘 _group_meeting/figs/",
        ],
    )

    out_pptx = PPT_DIR / "project4_group_meeting.pptx"
    prs.save(str(out_pptx))
    out2 = OUT / "_group_meeting" / "project4_group_meeting.pptx"
    out2.write_bytes(out_pptx.read_bytes())
    return out_pptx


def write_metrics_csv(dti_rows, multi_rows, long_rows):
    path = PPT_DIR / "ses_pre_metrics.csv"
    keys = [
        "id",
        "group",
        "tracks",
        "nodes",
        "nonzero_edges",
        "stream_sum",
        "edge_mean",
        "fa_mean",
        "fa_median",
        "anat_dice",
        "dwi_dice",
        "avg_mot",
        "censor_frac",
        "df_frac",
        "density",
    ]
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=keys, extrasaction="ignore")
        w.writeheader()
        for r in dti_rows + multi_rows:
            w.writerow(r)
    path2 = PPT_DIR / "longitudinal_metrics.csv"
    with path2.open("w", newline="", encoding="utf-8") as f:
        keys2 = ["id", "ses", "label", "avg_mot", "censor_frac", "max_disp", "stream_sum", "nonzero_edges", "nodes"]
        w = csv.DictWriter(f, fieldnames=keys2, extrasaction="ignore")
        w.writeheader()
        for r in long_rows:
            w.writerow(r)
    return path, path2


def main():
    print("Generating Cohort A QC...")
    dti_rows = make_dti_only_qc()
    print("Generating Cohort B metrics...")
    multi_rows, long_rows = make_multi_metrics()
    print("Summary plots...")
    plot_cohort_overview()
    plot_summary_bars(dti_rows, multi_rows)
    plot_longitudinal(long_rows)
    plot_qc_dice(multi_rows)
    write_metrics_csv(dti_rows, multi_rows, long_rows)
    print("Building PPT...")
    ppt = build_ppt(dti_rows, multi_rows)
    print("DONE", ppt)
    print("FIGS", FIG)


if __name__ == "__main__":
    main()
