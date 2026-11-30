#!/usr/bin/env python3
"""病灶相关 PrCO 子网络：跨 session FC + SC（含比例 SC）+ 病灶重叠，对标文献 §3.2。

依赖各 session 已跑 04_pp_roi、09_connectome；可选 lesion_nmt/lesion_d99_interest.csv。

输出（默认 {subj-root}/prco_subnetwork_long/）:
  prco_subnetwork_long.csv
  sc_prco_proportion_long.csv / sc_prco_proportion_wide.csv
  prco_subnetwork_longitudinal.png
  summary.txt
"""
from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

SCRIPT_V6 = Path(__file__).resolve().parent.parent / "scripts_v6"
sys.path.insert(0, str(SCRIPT_V6))

from compare_prco_edges import extract_fc, extract_sc  # noqa: E402

PLOT_FC_PAIRS = [
    "PrCO<->F5_(6Va/6Vb)",
    "PrCO<->SII",
    "PrCO<->Insula_mean8",
]
# 纵向 SC 主曲线：不依赖 DWI connectome 中 PrCO 节点（各 session 通常都有）
PLOT_SC_LONGITUDINAL = [
    "F5_(6Va/6Vb)<->SII",
]
# 仅当 connectome 保留 PrCO 时才有（本数据多为 ses-04 单点）
PLOT_SC_PRCO_SPARSE = [
    "PrCO<->F5_(6Va/6Vb)",
    "PrCO<->SII",
]


def _font(size: int = 12):
    for name in ("arial.ttf", r"C:\Windows\Fonts\arial.ttf", "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def ses_num(ses: str) -> int:
    return int(ses.replace("ses-", ""))


def read_connectome_total(subj: Path, ses: str) -> float | None:
    p = subj / ses / "dwi" / "connectome" / "connectome_summary.txt"
    if not p.is_file():
        return None
    for ln in p.read_text(encoding="utf-8").splitlines():
        if ln.startswith("streamline_assignments_sum:"):
            return float(ln.split(":", 1)[1].strip())
    # fallback: sum upper triangle
    count_p = subj / ses / "dwi" / "connectome" / "connectome_count.csv"
    if count_p.is_file():
        m = np.loadtxt(count_p, delimiter=",")
        iu = np.triu_indices(m.shape[0], k=1)
        return float(m[iu].sum())
    return None


def enrich_sc_proportion(subj: Path, sc_rows: list[dict]) -> list[dict]:
    totals: dict[str, float] = {}
    out: list[dict] = []
    for r in sc_rows:
        ses = r["ses"]
        if ses not in totals:
            totals[ses] = read_connectome_total(subj, ses) or float("nan")
        total = totals[ses]
        cnt = float(r.get("count", 0) or 0)
        prop = cnt / total if total and np.isfinite(total) and total > 0 else float("nan")
        row = dict(r)
        row["sc_total_assigned"] = total
        row["sc_proportion"] = round(prop, 8) if np.isfinite(prop) else ""
        row["sc_proportion_pct"] = round(prop * 100, 6) if np.isfinite(prop) else ""
        out.append(row)
    return out


def load_lesion_prco(subj: Path) -> dict[str, dict]:
    """ses -> {overlap_vol_mm3, overlap_nvox, frac_of_lesion}."""
    for rel in ("lesion_nmt/lesion_d99_interest.csv", "lesion_d99_interest.csv"):
        p = subj / rel
        if not p.is_file():
            continue
        out: dict[str, dict] = {}
        with p.open(encoding="utf-8") as f:
            for r in csv.DictReader(f):
                if r.get("roi_name") != "PrCO":
                    continue
                out[r["ses"]] = {
                    "overlap_vol_mm3": float(r["overlap_vol_mm3"]),
                    "overlap_nvox": int(r["overlap_nvox"]),
                    "frac_of_lesion": float(r.get("frac_of_lesion") or 0),
                }
        return out
    return {}


def build_combined_long(
    fc_rows: list[dict],
    sc_rows: list[dict],
    lesion: dict[str, dict],
    ref_session: str,
) -> list[dict]:
    sc_by = {(r["ses"], r["pair"]): r for r in sc_rows}
    fc_by = {(r["ses"], r["pair"]): r for r in fc_rows}
    sessions = sorted({r["ses"] for r in fc_rows} | {r["ses"] for r in sc_rows}, key=ses_num)
    pairs = sorted({r["pair"] for r in fc_rows} | {r["pair"] for r in sc_rows})
    combined: list[dict] = []
    for ses in sessions:
        for pair in pairs:
            fc = fc_by.get((ses, pair))
            sc = sc_by.get((ses, pair))
            if not fc and not sc:
                continue
            row = {
                "ses": ses,
                "ses_num": ses_num(ses),
                "pair": pair,
                "fc_cc": fc["cc"] if fc else "",
                "fc_fz": fc["fz"] if fc else "",
                "sc_count": sc.get("count", "") if sc else "",
                "sc_proportion": sc.get("sc_proportion", "") if sc else "",
                "sc_proportion_pct": sc.get("sc_proportion_pct", "") if sc else "",
                "sc_total_assigned": sc.get("sc_total_assigned", "") if sc else "",
                "lesion_prco_vol_mm3": lesion.get(ses, {}).get("overlap_vol_mm3", ""),
            }
            if ref_session in {r["ses"] for r in fc_rows} and fc and ses != ref_session:
                base = fc_by.get((ref_session, pair))
                if base:
                    row["d_fc_cc_vs_ref"] = round(fc["cc"] - base["cc"], 6)
            combined.append(row)
    return combined


def write_sc_proportion_tables(out: Path, sc_rows: list[dict]) -> None:
    if not sc_rows:
        return
    keys = [
        "ses",
        "ses_num",
        "pair",
        "count",
        "sc_total_assigned",
        "sc_proportion",
        "sc_proportion_pct",
        "length",
        "fa",
        "md",
    ]
    long_p = out / "sc_prco_proportion_long.csv"
    with long_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=keys, extrasaction="ignore")
        w.writeheader()
        for r in sorted(sc_rows, key=lambda x: (x["pair"], x["ses_num"])):
            w.writerow(r)
    print(f"写表: {long_p}")

    sessions = sorted({r["ses"] for r in sc_rows}, key=ses_num)
    pairs = sorted({r["pair"] for r in sc_rows if r["pair"].startswith("PrCO")})
    wide_p = out / "sc_prco_proportion_wide.csv"
    with wide_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["pair", *[f"{s}_count" for s in sessions], *[f"{s}_prop_pct" for s in sessions]])
        for pair in pairs:
            counts, props = [], []
            for ses in sessions:
                hit = next((r for r in sc_rows if r["pair"] == pair and r["ses"] == ses), None)
                counts.append("" if not hit else hit.get("count", ""))
                props.append("" if not hit else hit.get("sc_proportion_pct", ""))
            w.writerow([pair, *counts, *props])
    print(f"写表: {wide_p}")


def _pair_label(pair: str) -> str:
    return pair.replace("PrCO<->", "PrCO-").replace("F5_(6Va/6Vb)<->", "F5-").replace("<->", "-")


def _line_panel(
    draw: ImageDraw.ImageDraw,
    box: tuple[int, int, int, int],
    sessions: list[str],
    series: dict[str, list[tuple[str, float]]],
    title: str,
    ylabel: str,
    colors: list[tuple[int, int, int]],
    sparse_series: dict[str, list[tuple[str, float]]] | None = None,
) -> None:
    x0, y0, x1, y1 = box
    ft, ft2 = _font(13), _font(10)
    draw.text((x0, y0 - 22), title, fill=(0, 0, 0), font=ft)
    draw.rectangle([x0, y0, x1, y1], outline=(160, 160, 160))
    all_y = [v for pts in series.values() for _, v in pts]
    if sparse_series:
        all_y += [v for pts in sparse_series.values() for _, v in pts]
    if not all_y:
        draw.text((x0 + 8, y0 + 8), "无数据", fill=(120, 120, 120), font=ft2)
        return
    ymin, ymax = min(all_y), max(all_y)
    pad = (ymax - ymin) * 0.12 + 1e-9
    ymin, ymax = ymin - pad, ymax + pad
    if ymin < 0 < ymax:
        zy = y1 - (0 - ymin) / (ymax - ymin) * (y1 - y0)
        draw.line([(x0, zy), (x1, zy)], fill=(210, 210, 210))
    for pi, (label, pts) in enumerate(series.items()):
        col = colors[pi % len(colors)]
        valid = [(si, v) for si, (ses, v) in enumerate(pts) if ses in sessions]
        if not valid:
            continue
        xy = []
        for si, v in valid:
            ses = pts[si][0]
            sj = sessions.index(ses)
            px = x0 + (sj / max(1, len(sessions) - 1)) * (x1 - x0)
            py = y1 - (v - ymin) / (ymax - ymin) * (y1 - y0)
            xy.append((px, py))
            draw.ellipse([px - 3, py - 3, px + 3, py + 3], fill=col)
        if len(xy) >= 2:
            draw.line(xy, fill=col, width=2)
        draw.text((x1 + 6, y0 + pi * 16), label[:22], fill=col, font=ft2)
    if sparse_series:
        base_y = y0 + len(series) * 16
        for pi, (label, pts) in enumerate(sparse_series.items()):
            col = (160, 80, 160)
            for si, (ses, v) in enumerate(pts):
                if ses not in sessions:
                    continue
                sj = sessions.index(ses)
                px = x0 + (sj / max(1, len(sessions) - 1)) * (x1 - x0)
                py = y1 - (v - ymin) / (ymax - ymin) * (y1 - y0)
                draw.rectangle([px - 4, py - 4, px + 4, py + 4], outline=col, width=2)
            draw.text((x1 + 6, base_y + pi * 16), f"{label[:20]} (sparse)", fill=col, font=ft2)
    for sj, ses in enumerate(sessions):
        px = x0 + (sj / max(1, len(sessions) - 1)) * (x1 - x0)
        draw.text((px - 10, y1 + 4), ses.replace("ses-", "s"), fill=(0, 0, 0), font=ft2)
    draw.text((x0 - 46, y0), ylabel, fill=(80, 80, 80), font=ft2)


def plot_longitudinal(
    out: Path,
    subj_name: str,
    fc_rows: list[dict],
    sc_rows: list[dict],
    lesion: dict[str, dict],
    sessions: list[str],
) -> None:
    colors = [(31, 119, 180), (255, 127, 14), (44, 160, 44), (214, 39, 40)]
    w, h = 1280, 820
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    draw.text((20, 10), f"{subj_name}  PrCO subnetwork longitudinal (vs lesion study §3.2 analog)", fill=(0, 0, 0), font=_font(16))

    fc_series: dict[str, list[tuple[str, float]]] = {}
    for pair in PLOT_FC_PAIRS:
        short = pair.replace("PrCO<->", "").replace("_(6Va/6Vb)", "")
        fc_series[short] = [
            (r["ses"], float(r["cc"]))
            for r in sorted(fc_rows, key=lambda x: x["ses_num"])
            if r["pair"] == pair
        ]

    def _sc_series(pair: str, field: str) -> list[tuple[str, float]]:
        return [
            (r["ses"], float(r[field]))
            for r in sorted(sc_rows, key=lambda x: x["ses_num"])
            if r["pair"] == pair and r.get(field) not in ("", None)
        ]

    sc_count_series = {_pair_label(p): _sc_series(p, "count") for p in PLOT_SC_LONGITUDINAL}
    sc_prop_series = {_pair_label(p): _sc_series(p, "sc_proportion_pct") for p in PLOT_SC_LONGITUDINAL}
    sc_count_sparse = {_pair_label(p): _sc_series(p, "count") for p in PLOT_SC_PRCO_SPARSE}
    sc_prop_sparse = {_pair_label(p): _sc_series(p, "sc_proportion_pct") for p in PLOT_SC_PRCO_SPARSE}

    lesion_series = {
        "PrCO overlap": [(ses, lesion[ses]["overlap_vol_mm3"]) for ses in sessions if ses in lesion],
    }

    _line_panel(draw, (60, 50, 620, 360), sessions, fc_series, "A  FC (Pearson CC)", "CC", colors)
    _line_panel(
        draw,
        (680, 50, 1240, 360),
        sessions,
        sc_count_series,
        "B  SC count (F5-SII, all sessions)",
        "count",
        colors,
        sparse_series=sc_count_sparse,
    )
    _line_panel(
        draw,
        (60, 430, 620, 740),
        sessions,
        sc_prop_series,
        "C  SC proportion % (F5-SII)",
        "%",
        colors,
        sparse_series=sc_prop_sparse,
    )
    _line_panel(
        draw,
        (680, 430, 1240, 740),
        sessions,
        lesion_series,
        "D  Lesion ∩ PrCO volume (mm³)",
        "mm3",
        [(180, 40, 40)],
    )

    prco_ses = sorted({r["ses"] for r in sc_rows if r["pair"].startswith("PrCO")}, key=ses_num)
    note = (
        "B/C solid lines: F5-SII (PrCO not required in DWI connectome). "
        f"Purple squares: PrCO edges only at {', '.join(prco_ses) or 'none'} "
        "(PrCO ROI often dropped by MIN_VOXELS in SC)."
    )
    draw.text((60, 760), note, fill=(100, 100, 100), font=_font(11))

    png = out / "prco_subnetwork_longitudinal.png"
    img.save(png)
    print(f"写图: {png}")


def main() -> None:
    ap = argparse.ArgumentParser(description="PrCO 子网络纵向 FC/SC/病灶")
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
    out = Path(args.out) if args.out else subj / "prco_subnetwork_long"
    out.mkdir(parents=True, exist_ok=True)
    sessions = sorted(set(args.sessions), key=ses_num)

    fc_rows = extract_fc(subj, sessions)
    sc_rows = enrich_sc_proportion(subj, extract_sc(subj, sessions))
    lesion = load_lesion_prco(subj)
    combined = build_combined_long(fc_rows, sc_rows, lesion, args.ref_session)

    long_p = out / "prco_subnetwork_long.csv"
    if combined:
        fields = list(combined[0].keys())
        with long_p.open("w", newline="", encoding="utf-8") as f:
            w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
            w.writeheader()
            w.writerows(sorted(combined, key=lambda r: (r["pair"], r["ses_num"])))
        print(f"写表: {long_p}")

    write_sc_proportion_tables(out, sc_rows)
    plot_longitudinal(out, subj.name, fc_rows, sc_rows, lesion, sessions)

    prco_sc_sessions = sorted({r["ses"] for r in sc_rows if r["pair"].startswith("PrCO")}, key=ses_num)
    summary = "\n".join(
        [
            f"subject: {subj.name}",
            f"sessions: {' '.join(sessions)}",
            f"ref_session: {args.ref_session}",
            f"FC PrCO-edge rows: {len(fc_rows)}",
            f"SC rows: {len(sc_rows)}",
            f"SC sessions with PrCO node: {' '.join(prco_sc_sessions) or 'none'}",
            f"lesion PrCO overlap sessions: {' '.join(sorted(lesion.keys(), key=ses_num))}",
            "",
            "SC proportion = edge streamline count / connectome_summary streamline_assignments_sum",
            "Analog to Ouchi et al. §3.2: RSN -> PrCO subnetwork; age -> session (longitudinal).",
        ]
    )
    (out / "summary.txt").write_text(summary + "\n", encoding="utf-8")
    print(summary)
    print(f"输出目录: {out}")


if __name__ == "__main__":
    main()
