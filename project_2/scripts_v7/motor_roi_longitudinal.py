#!/usr/bin/env python3
"""PrCO + 运动皮层（F1/M1, F2, F4, F5）纵向 FC/SC。

每张图以一个锚点 ROI 为中心，展示「其它 ROI ↔ 该锚点」的纵向曲线（分开成图）。
例如 fc_vs_F1.png = 所有与 F1 相关的 FC；fc_vs_SII.png = 所有与 SII 相关的 FC。

输出（默认 {subj-root}/motor_roi_long/figures/）:
  fc_vs_PrCO.png / fc_vs_F1.png / fc_vs_F2.png / fc_vs_F4.png / fc_vs_F5.png / fc_vs_SII.png
  sc_vs_*.png（同上 6 张）
"""
from __future__ import annotations

import argparse
import csv
import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from d99_motor_roi_config import (
    ANCHOR_ROIS,
    FIGURE_GROUPS,
    MOTOR_ROIS,
    PARIETAL_ROIS,
    SENSORY_ROIS,
    SHORT,
    all_extract_pairs,
    anchor_pairs,
    pair_key,
    partner_color,
    partner_label,
)

SCRIPT_V6 = Path(__file__).resolve().parent.parent / "scripts_v6"
sys.path.insert(0, str(SCRIPT_V6))
from compare_prco_edges import fisher_z, load_nodes, parse_netcc  # noqa: E402


def _font(size: int = 12):
    for name in ("arial.ttf", r"C:\Windows\Fonts\arial.ttf", "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def ses_num(ses: str) -> int:
    return int(ses.replace("ses-", ""))


def netcc_path(subj: Path, ses: str) -> Path:
    return (
        subj
        / ses
        / "func_pp"
        / f"{subj.name}_epi_D99_atlas_in_NMT_v2.1_sym_05mm_000.netcc"
    )


def _group_for_pair(partner: str, anchor: str) -> str:
    if partner in MOTOR_ROIS:
        return "vs_motor"
    if partner in SENSORY_ROIS:
        return "vs_sensory"
    if partner in PARIETAL_ROIS:
        return "vs_parietal"
    return "vs_other"


def extract_fc(subj: Path, sessions: list[str]) -> list[dict]:
    rows: list[dict] = []
    for ses in sessions:
        p = netcc_path(subj, ses)
        if not p.is_file():
            print(f"[跳过 FC] 缺少 {p}")
            continue
        names, mats = parse_netcc(p)
        idx = {n: i for i, n in enumerate(names)}
        cc = mats["CC"]

        for partner, anchor in all_extract_pairs():
            if partner not in idx or anchor not in idx:
                continue
            r = float(cc[idx[partner], idx[anchor]])
            rows.append(
                {
                    "ses": ses,
                    "ses_num": ses_num(ses),
                    "anchor": anchor,
                    "partner": partner,
                    "roi_a": partner,
                    "roi_b": anchor,
                    "pair": pair_key(partner, anchor),
                    "group": _group_for_pair(partner, anchor),
                    "cc": round(r, 6),
                    "fz": round(fisher_z(r), 6),
                }
            )
    return rows


def read_connectome_total(subj: Path, ses: str) -> float | None:
    p = subj / ses / "dwi" / "connectome" / "connectome_summary.txt"
    if not p.is_file():
        return None
    for ln in p.read_text(encoding="utf-8").splitlines():
        if ln.startswith("streamline_assignments_sum:"):
            return float(ln.split(":", 1)[1].strip())
    count_p = subj / ses / "dwi" / "connectome" / "connectome_count.csv"
    if count_p.is_file():
        m = np.loadtxt(count_p, delimiter=",")
        iu = np.triu_indices(m.shape[0], k=1)
        return float(m[iu].sum())
    return None


def extract_sc(subj: Path, sessions: list[str]) -> list[dict]:
    want = list(dict.fromkeys([*MOTOR_ROIS, *SENSORY_ROIS, *PARIETAL_ROIS]))
    rows: list[dict] = []
    for ses in sessions:
        conn = subj / ses / "dwi" / "connectome"
        labels = conn / "nodes_labels.tsv"
        if not labels.is_file():
            print(f"[跳过 SC] 缺少 {labels}")
            continue
        name2id = load_nodes(labels)
        present = {n: name2id[n] for n in want if n in name2id}
        missing = [n for n in MOTOR_ROIS if n not in name2id]
        if missing:
            print(f"[SC {ses}] 运动区节点缺失: {missing}")
        metrics = {
            "count": conn / "connectome_count.csv",
            "length": conn / "connectome_length.csv",
            "fa": conn / "connectome_fa.csv",
            "md": conn / "connectome_md.csv",
        }
        mats = {k: np.loadtxt(p, delimiter=",") for k, p in metrics.items() if p.is_file()}
        total = read_connectome_total(subj, ses)

        for partner, anchor in all_extract_pairs():
            if partner not in present or anchor not in present:
                continue
            i, j = present[partner] - 1, present[anchor] - 1
            row = {
                "ses": ses,
                "ses_num": ses_num(ses),
                "anchor": anchor,
                "partner": partner,
                "roi_a": partner,
                "roi_b": anchor,
                "pair": pair_key(partner, anchor),
                "group": _group_for_pair(partner, anchor),
                "node_a": present[partner],
                "node_b": present[anchor],
                "sc_total_assigned": total or "",
            }
            for k, m in mats.items():
                row[k] = float(m[i, j])
            cnt = float(row.get("count", 0) or 0)
            if total and total > 0:
                prop = cnt / total
                row["sc_proportion"] = round(prop, 8)
                row["sc_proportion_pct"] = round(prop * 100, 6)
            else:
                row["sc_proportion"] = ""
                row["sc_proportion_pct"] = ""
            rows.append(row)
    return rows


def write_csv(path: Path, rows: list[dict], fields: list[str] | None = None) -> None:
    if not rows:
        return
    fields = fields or list(rows[0].keys())
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
        w.writeheader()
        w.writerows(rows)
    print(f"写表: {path}")


def write_wide(path: Path, rows: list[dict], pair_key_name: str, value_key: str, sessions: list[str]) -> None:
    pairs = sorted({r[pair_key_name] for r in rows})
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["pair", *sessions])
        for pair in pairs:
            vals = []
            for ses in sessions:
                hit = next((r for r in rows if r[pair_key_name] == pair and r["ses"] == ses), None)
                vals.append("" if hit is None else hit.get(value_key, ""))
            w.writerow([pair, *vals])
    print(f"写表: {path}")


def write_wide_by_anchor(path: Path, rows: list[dict], value_key: str, sessions: list[str]) -> None:
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["anchor", "partner", *sessions])
        for anchor in ANCHOR_ROIS:
            for partner, _ in anchor_pairs(anchor):
                pk = pair_key(partner, anchor)
                vals = []
                for ses in sessions:
                    hit = next((r for r in rows if r["pair"] == pk and r["ses"] == ses), None)
                    vals.append("" if hit is None else hit.get(value_key, ""))
                w.writerow([SHORT[anchor], SHORT.get(partner, partner), *vals])
    print(f"写表: {path}")


def build_combined(fc_rows: list[dict], sc_rows: list[dict], ref_session: str) -> list[dict]:
    sc_by = {(r["ses"], r["pair"]): r for r in sc_rows}
    fc_by = {(r["ses"], r["pair"]): r for r in fc_rows}
    sessions = sorted({r["ses"] for r in fc_rows} | {r["ses"] for r in sc_rows}, key=ses_num)
    pairs = sorted({r["pair"] for r in fc_rows} | {r["pair"] for r in sc_rows})
    out: list[dict] = []
    for ses in sessions:
        for pair in pairs:
            fc = fc_by.get((ses, pair))
            sc = sc_by.get((ses, pair))
            if not fc and not sc:
                continue
            row = {
                "ses": ses,
                "ses_num": ses_num(ses),
                "anchor": (fc or sc)["anchor"],
                "partner": (fc or sc)["partner"],
                "pair": pair,
                "group": (fc or sc)["group"],
                "fc_cc": fc["cc"] if fc else "",
                "fc_fz": fc["fz"] if fc else "",
                "sc_count": sc.get("count", "") if sc else "",
                "sc_proportion_pct": sc.get("sc_proportion_pct", "") if sc else "",
            }
            if ref_session in sessions and fc and ses != ref_session:
                base = fc_by.get((ref_session, pair))
                if base:
                    row["d_fc_cc_vs_ref"] = round(fc["cc"] - base["cc"], 6)
            out.append(row)
    return out


def _nice_ticks(ymin: float, ymax: float, n: int = 5) -> list[float]:
    if ymin == ymax:
        return [ymin]
    span = ymax - ymin
    raw = span / max(1, n - 1)
    mag = 10 ** math.floor(math.log10(raw)) if raw > 0 else 1.0
    step = max(mag, math.ceil(raw / mag) * mag)
    start = math.floor(ymin / step) * step
    ticks = []
    v = start
    while v <= ymax + step * 0.01:
        if v >= ymin - step * 0.01:
            ticks.append(v)
        v += step
    if len(ticks) < 2:
        ticks = [ymin, ymax]
    return ticks[:8]


def _fmt_tick(v: float) -> str:
    if abs(v) >= 100:
        return f"{v:.0f}"
    if abs(v) >= 10:
        return f"{v:.1f}"
    if abs(v) >= 1:
        return f"{v:.2f}"
    return f"{v:.3f}"


def _rows_to_series(
    rows: list[dict],
    anchor: str,
    pairs: list[tuple[str, str]],
    value_key: str,
    sessions: list[str],
) -> tuple[list[tuple[str, str, list[tuple[str, float]]]], list[tuple[str, str, list[tuple[str, float]]]]]:
    """返回 [(partner, label, pts), ...]；仅包含 pairs 指定的 partner。"""
    full: list[tuple[str, str, list[tuple[str, float]]]] = []
    sparse: list[tuple[str, str, list[tuple[str, float]]]] = []
    min_full = min(4, len(sessions))
    for partner, anc in pairs:
        if anc != anchor:
            continue
        pk = pair_key(partner, anchor)
        pts = [
            (r["ses"], float(r[value_key]))
            for r in sorted(rows, key=lambda x: x["ses_num"])
            if r["pair"] == pk and r.get(value_key) not in ("", None)
        ]
        if not pts:
            continue
        label = partner_label(partner, anchor)
        item = (partner, label, pts)
        if len(pts) < min_full:
            sparse.append(item)
        else:
            full.append(item)
    return full, sparse


def save_line_figure(
    out_path: Path,
    subj_name: str,
    sessions: list[str],
    anchor: str,
    full: list[tuple[str, str, list[tuple[str, float]]]],
    sparse: list[tuple[str, str, list[tuple[str, float]]]],
    title: str,
    ylabel: str,
) -> None:
    n_lines = len(full) + len(sparse)
    legend_w = 180
    plot_h = max(420, 80 + n_lines * 15)
    w = 900 + legend_w
    h = plot_h + 100
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    ft_title, ft_tick, ft_leg = _font(14), _font(11), _font(10)

    draw.text((20, 12), f"{subj_name}  {title}", fill=(0, 0, 0), font=ft_title)
    draw.text((20, 32), "each line = one partner ROI correlated with anchor", fill=(100, 100, 100), font=_font(10))

    left, top, right, bottom = 70, 58, w - legend_w - 20, h - 62
    draw.rectangle([left, top, right, bottom], outline=(160, 160, 160))

    all_y = [v for _, _, pts in full + sparse for _, v in pts]
    if not all_y:
        draw.text((left + 10, top + 10), "无数据", fill=(120, 120, 120), font=ft_tick)
        img.save(out_path)
        print(f"写图: {out_path}")
        return

    ymin, ymax = min(all_y), max(all_y)
    pad = (ymax - ymin) * 0.1 + 1e-9
    ymin, ymax = ymin - pad, ymax + pad
    yspan = ymax - ymin

    for tv in _nice_ticks(ymin, ymax, 6):
        py = bottom - (tv - ymin) / yspan * (bottom - top)
        draw.line([(left, py), (right, py)], fill=(230, 230, 230), width=1)
        draw.text((8, py - 7), _fmt_tick(tv), fill=(60, 60, 60), font=ft_tick)

    if ymin < 0 < ymax:
        zy = bottom - (0 - ymin) / yspan * (bottom - top)
        draw.line([(left, zy), (right, zy)], fill=(180, 180, 180), width=1)

    draw.text((12, top - 18), ylabel, fill=(80, 80, 80), font=ft_tick)

    def _draw_lines(items: list[tuple[str, str, list[tuple[str, float]]]], leg_offset: int, use_sparse: bool) -> int:
        for pi, (partner, label, pts) in enumerate(items):
            col = partner_color(partner)
            xy = []
            for ses, v in pts:
                if ses not in sessions:
                    continue
                sj = sessions.index(ses)
                px = left + (sj / max(1, len(sessions) - 1)) * (right - left)
                py = bottom - (v - ymin) / yspan * (bottom - top)
                xy.append((px, py))
                if use_sparse:
                    draw.rectangle([px - 5, py - 5, px + 5, py + 5], outline=col, width=2)
                else:
                    draw.ellipse([px - 4, py - 4, px + 4, py + 4], fill=col, outline=(255, 255, 255))
            if not use_sparse and len(xy) >= 2:
                draw.line(xy, fill=col, width=2)
            lx = right + 10
            ly = top + (leg_offset + pi) * 15
            if use_sparse:
                draw.rectangle([lx, ly + 2, lx + 14, ly + 10], outline=col, width=2)
            else:
                draw.line([(lx, ly + 6), (lx + 14, ly + 6)], fill=col, width=3)
            draw.text((lx + 18, ly), label[:22], fill=col, font=ft_leg)
        return len(items)

    n_full = _draw_lines(full, 0, False)
    if sparse:
        draw.text((right + 10, top + n_full * 15 + 4), "incomplete:", fill=(120, 60, 120), font=ft_leg)
        _draw_lines(sparse, n_full + 1, True)

    for sj, ses in enumerate(sessions):
        px = left + (sj / max(1, len(sessions) - 1)) * (right - left)
        draw.text((px - 12, bottom + 6), ses.replace("ses-", "s"), fill=(0, 0, 0), font=ft_tick)

    img.save(out_path)
    print(f"写图: {out_path}")


def plot_figures(
    fig_dir: Path,
    subj_name: str,
    fc_rows: list[dict],
    sc_rows: list[dict],
    sessions: list[str],
) -> None:
    fig_dir.mkdir(parents=True, exist_ok=True)
    for fname, spec in FIGURE_GROUPS.items():
        anchor = spec["anchor"]
        metric = spec["metric"]
        rows = fc_rows if metric == "fc" else sc_rows
        full, sparse = _rows_to_series(rows, anchor, spec["pairs"], spec["value_key"], sessions)
        save_line_figure(
            fig_dir / fname,
            subj_name,
            sessions,
            anchor,
            full,
            sparse,
            spec["title"],
            spec["ylabel"],
        )


def main() -> None:
    ap = argparse.ArgumentParser(description="运动皮层 ROI 纵向 FC/SC（按锚点分图）")
    ap.add_argument("--subj-root", required=True)
    ap.add_argument(
        "--sessions",
        nargs="+",
        default=["ses-01", "ses-02", "ses-03", "ses-04", "ses-05", "ses-06", "ses-09"],
    )
    ap.add_argument("--ref-session", default="ses-01")
    ap.add_argument("--out", default="")
    args = ap.parse_args()

    subj = Path(args.subj_root)
    out = Path(args.out) if args.out else subj / "motor_roi_long"
    out.mkdir(parents=True, exist_ok=True)
    sessions = sorted(set(args.sessions), key=ses_num)

    fc_rows = extract_fc(subj, sessions)
    sc_rows = extract_sc(subj, sessions)

    write_csv(out / "motor_roi_fc_long.csv", sorted(fc_rows, key=lambda r: (r["anchor"], r["partner"], r["ses_num"])))
    write_csv(out / "motor_roi_sc_long.csv", sorted(sc_rows, key=lambda r: (r["anchor"], r["partner"], r["ses_num"])))
    write_wide(out / "motor_roi_fc_wide.csv", fc_rows, "pair", "cc", sessions)
    write_wide_by_anchor(out / "motor_roi_fc_by_anchor_wide.csv", fc_rows, "cc", sessions)
    write_wide(out / "motor_roi_sc_count_wide.csv", sc_rows, "pair", "count", sessions)
    write_wide_by_anchor(out / "motor_roi_sc_by_anchor_wide.csv", sc_rows, "count", sessions)
    write_wide(out / "motor_roi_sc_prop_wide.csv", sc_rows, "pair", "sc_proportion_pct", sessions)

    combined = build_combined(fc_rows, sc_rows, args.ref_session)
    write_csv(out / "motor_roi_combined_long.csv", sorted(combined, key=lambda r: (r["anchor"], r["partner"], r["ses_num"])))

    plot_figures(out / "figures", subj.name, fc_rows, sc_rows, sessions)
    try:
        from motor_roi_group_brain_maps import run_group_brain_maps

        run_group_brain_maps(subj, args.ref_session, out / "figures")
    except Exception as exc:
        print(f"[跳过 ROI 脑图] {exc}")

    prco_sc = sorted({r["ses"] for r in sc_rows if "PrCO" in (r["anchor"], r["partner"])}, key=ses_num)
    summary = "\n".join(
        [
            f"subject: {subj.name}",
            f"sessions: {' '.join(sessions)}",
            f"FC rows: {len(fc_rows)}",
            f"SC rows: {len(sc_rows)}",
            "",
            "Figure layout: one PNG per anchor ROI (partner curves only in legend):",
            *[f"  figures/{k}" for k in FIGURE_GROUPS],
            "",
            "Anchors: PrCO, F1(M1), F2, F4, F5, SII",
            "Partner groups: motor | somatosensory | parietal (VIP/MIP/AIP)",
            "Excluded: insula 8 subregions, Ri/Pi",
            f"SC sessions with PrCO node: {' '.join(prco_sc) or 'none'}",
        ]
    )
    (out / "summary.txt").write_text(summary + "\n", encoding="utf-8")
    from motor_roi_output_readmes import write_motor_roi_long_readmes

    write_motor_roi_long_readmes(out, sessions)
    print(summary)
    print(f"输出目录: {out}")


if __name__ == "__main__":
    main()
