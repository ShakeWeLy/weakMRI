#!/usr/bin/env python3
"""13 ROI 全连接矩阵（motor + sensory + parietal），多 session 横排一张图。

默认 3 个 session → 2 张总图（FC 一张、SC 一张），**共用一条色条**。

- FC：Pearson CC，固定 -1～1
- SC：log10(count+1) 上色，色条刻度为纤维数；上限取所有 session 的全局 max

输出: {subj}/motor_roi_long/group_sessions/figures/
  fc_all_rois_sessions.png
  sc_all_rois_sessions.png
  fc_all_rois_noPrCO_sessions.png
  sc_all_rois_noPrCO_sessions.png
"""
from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

import numpy as np

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))

from d99_motor_roi_config import PARTNER_GROUPS, SHORT  # noqa: E402
from motor_roi_longitudinal import netcc_path, ses_num  # noqa: E402

SCRIPT_V6 = Path(__file__).resolve().parent.parent / "scripts_v6"
sys.path.insert(0, str(SCRIPT_V6))
from compare_prco_edges import load_nodes, parse_netcc  # noqa: E402

DEFAULT_SESSIONS = ["ses-01", "ses-02", "ses-09"]
EXCLUDE_PRCO = frozenset({"PrCO"})


def ordered_rois_and_bounds(
    exclude: frozenset[str] | None = None,
) -> tuple[list[str], list[str], list[int], list[tuple[str, list[str]]]]:
    skip = exclude or frozenset()
    rois: list[str] = []
    gnames: list[str] = []
    bounds: list[int] = []
    groups_plot: list[tuple[str, list[str]]] = []
    for gname, grp in PARTNER_GROUPS:
        kept = [r for r in grp if r not in skip]
        if not kept:
            continue
        groups_plot.append((gname, kept))
        rois.extend(kept)
        gnames.extend([gname] * len(kept))
        bounds.append(len(rois))
    return rois, gnames, bounds[:-1], groups_plot


def fc_matrix_from_netcc(subj: Path, ses: str, rois: list[str]) -> np.ndarray:
    n = len(rois)
    mat = np.full((n, n), np.nan, dtype=np.float64)
    p = netcc_path(subj, ses)
    if not p.is_file():
        print(f"[跳过 FC] 缺少 {p}")
        return mat
    names, mats = parse_netcc(p)
    idx = {name: i for i, name in enumerate(names)}
    cc = mats["CC"]
    for i, ri in enumerate(rois):
        for j, rj in enumerate(rois):
            if ri in idx and rj in idx:
                mat[i, j] = float(cc[idx[ri], idx[rj]])
    return mat


def sc_matrix_from_connectome(subj: Path, ses: str, rois: list[str]) -> np.ndarray:
    n = len(rois)
    mat = np.full((n, n), np.nan, dtype=np.float64)
    conn = subj / ses / "dwi" / "connectome"
    labels = conn / "nodes_labels.tsv"
    count_p = conn / "connectome_count.csv"
    if not labels.is_file() or not count_p.is_file():
        print(f"[跳过 SC] 缺少 {conn}")
        return mat
    name2id = load_nodes(labels)
    count = np.loadtxt(count_p, delimiter=",")
    for i, ri in enumerate(rois):
        for j, rj in enumerate(rois):
            if ri in name2id and rj in name2id:
                a, b = name2id[ri] - 1, name2id[rj] - 1
                mat[i, j] = float(count[a, b])
    return mat


def roi_group_name(roi: str) -> str:
    for gname, grp in PARTNER_GROUPS:
        if roi in grp:
            return gname
    return "other"


def sc_log_transform(mat: np.ndarray) -> np.ndarray:
    return np.log10(np.nan_to_num(mat, nan=0.0, posinf=0.0) + 1.0)


def shared_sc_log_vmax(mats: list[np.ndarray]) -> float:
    peaks: list[float] = []
    for m in mats:
        lm = sc_log_transform(m)
        if np.isfinite(lm).any():
            peaks.append(float(np.nanmax(lm)))
    return max(peaks) if peaks else 1.0


def _fmt_streamline_count(c: float) -> str:
    c = max(0.0, c)
    if c >= 1e6:
        return f"{c / 1e6:.1f}M"
    if c >= 1e3:
        return f"{c / 1e3:.0f}k"
    if c >= 10:
        return f"{int(round(c))}"
    return f"{c:.1f}" if c > 0 else "0"


def _draw_matrix_on_ax(
    ax,
    plot_mat: np.ndarray,
    norm,
    cmap,
    rois: list[str],
    group_bounds: list[int],
    groups_plot: list[tuple[str, list[str]]],
    *,
    show_y_labels: bool,
    show_x_labels: bool,
    show_group_brackets: bool,
) -> None:
    from matplotlib.patches import Rectangle
    from matplotlib.transforms import blended_transform_factory

    labels = [SHORT.get(r, r) for r in rois]
    n = len(rois)
    group_short = {"motor": "Motor", "sensory": "Sensory", "parietal": "Parietal"}

    ax.imshow(plot_mat, cmap=cmap, norm=norm, aspect="equal", interpolation="nearest")

    ax.set_xticks(np.arange(n))
    ax.set_yticks(np.arange(n))
    if show_x_labels:
        ax.set_xticklabels(labels, rotation=45, fontsize=7, ha="right")
    else:
        ax.set_xticklabels([])
    if show_y_labels:
        ax.set_yticklabels(labels, fontsize=7)
    else:
        ax.set_yticklabels([])
    ax.tick_params(length=0)

    for k in range(n + 1):
        ax.axhline(k - 0.5, color=(0.85, 0.85, 0.85), lw=0.35, zorder=2)
        ax.axvline(k - 0.5, color=(0.85, 0.85, 0.85), lw=0.35, zorder=2)
    for b in group_bounds:
        ax.axhline(b - 0.5, color="black", lw=2.0, zorder=3)
        ax.axvline(b - 0.5, color="black", lw=2.0, zorder=3)

    if show_group_brackets:
        starts = [0] + group_bounds
        ends = group_bounds + [n]
        trans_bottom = blended_transform_factory(ax.transData, ax.transAxes)
        for gname, s, e in zip([g[0] for g in groups_plot], starts, ends):
            cx = (s + e - 1) / 2.0
            width = e - s
            gtitle = group_short.get(gname, gname)
            x0, x1 = cx - width / 2 + 0.5, cx + width / 2 - 0.5
            yb = -0.12
            ax.plot([x0, x1], [yb, yb], transform=trans_bottom, color="black", lw=0.9, clip_on=False)
            ax.plot([x0, x0], [yb, yb - 0.04], transform=trans_bottom, color="black", lw=0.9, clip_on=False)
            ax.plot([x1, x1], [yb, yb - 0.04], transform=trans_bottom, color="black", lw=0.9, clip_on=False)
            ax.text(cx, yb - 0.06, gtitle, transform=trans_bottom, ha="center", va="top", fontsize=7, clip_on=False)

    ax.add_patch(Rectangle((-0.5, -0.5), n, n, fill=False, edgecolor="black", lw=1.0, zorder=4))


def save_sessions_panel_figure(
    out_path: Path,
    subj_name: str,
    modality: str,
    sessions: list[str],
    mats_by_ses: dict[str, np.ndarray],
    rois: list[str],
    group_bounds: list[int],
    groups_plot: list[tuple[str, list[str]]],
    sc_log_vmax: float,
    roi_blurb: str,
) -> None:
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.cm import ScalarMappable
    from matplotlib.colors import Normalize

    n_ses = len(sessions)
    panel = 4.2
    fig_w = panel * n_ses + 1.2
    fig_h = panel + 1.0
    fig, axes = plt.subplots(1, n_ses, figsize=(fig_w, fig_h), dpi=150, squeeze=False)
    axes_row = axes[0]

    if modality == "fc":
        cmap = plt.cm.RdBu_r
        norm = Normalize(vmin=-1.0, vmax=1.0)
        cbar_label = "Pearson CC (FC)"
        title_mod = "Functional connectivity"
        plot_fn = lambda m: m.copy()
    else:
        cmap = plt.cm.hot.reversed()  # 深=多，浅=少（与常见纤维热图一致）
        vmax = max(sc_log_vmax, 0.5)
        norm = Normalize(vmin=0.0, vmax=vmax)
        cbar_label = "Streamline count"
        title_mod = "Structural connectivity (SC)"
        plot_fn = sc_log_transform

    for i, ses in enumerate(sessions):
        ax = axes_row[i]
        mat = mats_by_ses[ses]
        _draw_matrix_on_ax(
            ax,
            plot_fn(mat),
            norm,
            cmap,
            rois,
            group_bounds,
            groups_plot,
            show_y_labels=(i == 0),
            show_x_labels=True,
            show_group_brackets=True,
        )
        ax.set_title(ses, fontsize=10, pad=8)

    fig.subplots_adjust(left=0.06, right=0.88, bottom=0.22, top=0.88, wspace=0.08)

    sm = ScalarMappable(norm=norm, cmap=cmap)
    sm.set_array([])
    cax = fig.add_axes([0.90, 0.22, 0.018, 0.66])
    cbar = fig.colorbar(sm, cax=cax)
    cbar.set_label(cbar_label, fontsize=9)
    if modality == "fc":
        cbar.set_ticks([-1.0, -0.5, 0.0, 0.5, 1.0])
    else:
        ticks = np.linspace(0.0, norm.vmax, 6)
        cbar.set_ticks(ticks)
        cbar.set_ticklabels([_fmt_streamline_count(10**t - 1.0) for t in ticks], fontsize=8)

    ses_list = ", ".join(sessions)
    scale_note = (
        f"one shared colorbar (max≈{_fmt_streamline_count(10**norm.vmax - 1.0)} streamlines)"
        if modality == "sc"
        else "one shared colorbar (-1 to 1)"
    )
    fig.suptitle(
        f"{subj_name}  {title_mod}  —  {ses_list}\n"
        f"{roi_blurb}; {scale_note}",
        fontsize=10,
        y=0.98,
    )

    fig.savefig(out_path, facecolor="white")
    plt.close(fig)
    print(f"写图: {out_path}")


def append_long_rows(
    long_rows: list[dict],
    ses: str,
    rois: list[str],
    mat_fc: np.ndarray,
    mat_sc: np.ndarray,
) -> None:
    for i, ri in enumerate(rois):
        for j, rj in enumerate(rois):
            vfc, vsc = mat_fc[i, j], mat_sc[i, j]
            if not (np.isfinite(vfc) or np.isfinite(vsc)):
                continue
            long_rows.append(
                {
                    "ses": ses,
                    "roi_a": ri,
                    "roi_b": rj,
                    "roi_a_short": SHORT.get(ri, ri),
                    "roi_b_short": SHORT.get(rj, rj),
                    "group_a": roi_group_name(ri),
                    "group_b": roi_group_name(rj),
                    "fc_cc": "" if not np.isfinite(vfc) else vfc,
                    "sc_count": "" if not np.isfinite(vsc) else vsc,
                }
            )


def emit_variant(
    subj: Path,
    subj_name: str,
    sessions: list[str],
    fig_dir: Path,
    rois: list[str],
    bounds: list[int],
    groups_plot: list[tuple[str, list[str]]],
    sc_log_vmax: float,
    stem: str,
    roi_blurb: str,
    long_csv: Path,
) -> None:
    fc_by_ses = {ses: fc_matrix_from_netcc(subj, ses, rois) for ses in sessions}
    sc_by_ses = {ses: sc_matrix_from_connectome(subj, ses, rois) for ses in sessions}
    save_sessions_panel_figure(
        fig_dir / f"fc_{stem}_sessions.png",
        subj_name,
        "fc",
        sessions,
        fc_by_ses,
        rois,
        bounds,
        groups_plot,
        sc_log_vmax,
        roi_blurb,
    )
    save_sessions_panel_figure(
        fig_dir / f"sc_{stem}_sessions.png",
        subj_name,
        "sc",
        sessions,
        sc_by_ses,
        rois,
        bounds,
        groups_plot,
        sc_log_vmax,
        roi_blurb,
    )
    long_rows: list[dict] = []
    for ses in sessions:
        append_long_rows(long_rows, ses, rois, fc_by_ses[ses], sc_by_ses[ses])
    with long_csv.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(long_rows[0].keys()) if long_rows else [])
        if long_rows:
            w.writeheader()
            w.writerows(long_rows)
    print(f"写表: {long_csv}")


def main() -> None:
    ap = argparse.ArgumentParser(description="13 ROI 全矩阵 FC/SC 多 session 拼图（2 张，共用色条）")
    ap.add_argument("--subj-root", required=True)
    ap.add_argument("--sessions", nargs="+", default=DEFAULT_SESSIONS)
    ap.add_argument("--out", default="")
    args = ap.parse_args()

    subj = Path(args.subj_root)
    sessions = sorted(set(args.sessions), key=ses_num)
    out = Path(args.out) if args.out else subj / "motor_roi_long" / "group_sessions"
    fig_dir = out / "figures"
    out.mkdir(parents=True, exist_ok=True)
    fig_dir.mkdir(parents=True, exist_ok=True)

    rois_all, _, bounds_all, groups_all = ordered_rois_and_bounds()
    sc_for_scale = [sc_matrix_from_connectome(subj, ses, rois_all) for ses in sessions]
    sc_log_vmax = shared_sc_log_vmax(sc_for_scale)
    sc_count_at_max = 10**sc_log_vmax - 1.0
    print(
        f"SC 统一色标: log10(count+1) ∈ [0, {sc_log_vmax:.4f}]  "
        f"(≈ count 0 ~ {_fmt_streamline_count(sc_count_at_max)})"
    )

    emit_variant(
        subj,
        subj.name,
        sessions,
        fig_dir,
        rois_all,
        bounds_all,
        groups_all,
        sc_log_vmax,
        "all_rois",
        "13 D99 ROIs (motor | sensory | parietal)",
        out / "matrices_all_rois_long.csv",
    )

    rois_np, _, bounds_np, groups_np = ordered_rois_and_bounds(EXCLUDE_PRCO)
    emit_variant(
        subj,
        subj.name,
        sessions,
        fig_dir,
        rois_np,
        bounds_np,
        groups_np,
        sc_log_vmax,
        "all_rois_noPrCO",
        "12 D99 ROIs (motor w/o PrCO | sensory | parietal)",
        out / "matrices_all_rois_noPrCO_long.csv",
    )

    from motor_roi_output_readmes import write_motor_roi_long_group_sessions_readmes

    write_motor_roi_long_group_sessions_readmes(
        out,
        sessions,
        _fmt_streamline_count(sc_count_at_max),
    )
    print(f"输出: {out}  (全 ROI + 无 PrCO，各 FC/SC 拼图)")


if __name__ == "__main__":
    main()
