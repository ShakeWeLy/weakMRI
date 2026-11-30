#!/usr/bin/env python3
"""跨 session 抽取 D99 PrCO 相关边：fMRI(.netcc) + 可选结构连接组。

输出（默认写到 OUT_HOST/SUBJ/prco_edge_compare/）:
  fc_prco_edges_long.csv / fc_prco_edges_wide.csv / fc_prco_edges.png
  sc_prco_edges_long.csv（若存在 connectome）
"""
from __future__ import annotations

import argparse
import csv
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont


INSULA = ["Ia", "Ig", "Id", "Iam", "Ial", "Iai", "Iapm", "Iapl"]
CORE_PAIRS = [
    ("PrCO", "F5_(6Va/6Vb)"),
    ("PrCO", "SII"),
]
# 额外：各岛叶子区
INSULA_PAIRS = [("PrCO", x) for x in INSULA]


def font(size: int = 14):
    for name in ("arial.ttf", r"C:\Windows\Fonts\arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def fisher_z(r: float) -> float:
    r = float(np.clip(r, -0.999999, 0.999999))
    return 0.5 * math.log((1 + r) / (1 - r))


def parse_netcc(path: Path) -> tuple[list[str], dict[str, np.ndarray]]:
    names: list[str] | None = None
    ids_seen = False
    mode: str | None = None
    rows: list[list[float]] = []
    data: dict[str, np.ndarray] = {}
    for ln in path.read_text(encoding="utf-8", errors="replace").splitlines():
        s = ln.strip()
        if not s:
            continue
        if s.startswith("#"):
            if s.startswith("# CC") or s.startswith("# FZ"):
                if mode and rows:
                    data[mode] = np.asarray(rows, dtype=float)
                mode = s[2:].strip()
                rows = []
            continue
        parts = s.split()
        if names is None:
            names = parts
            continue
        if not ids_seen:
            ids_seen = True
            continue
        if mode:
            rows.append([float(x) for x in parts])
    if mode and rows:
        data[mode] = np.asarray(rows, dtype=float)
    if not names or "CC" not in data:
        raise SystemExit(f"无法解析 netcc: {path}")
    return names, data


def extract_fc(subj: Path, sessions: list[str]) -> list[dict]:
    rows: list[dict] = []
    for ses in sessions:
        netcc = (
            subj
            / ses
            / "func_pp"
            / f"{subj.name}_epi_D99_atlas_in_NMT_v2.1_sym_05mm_000.netcc"
        )
        if not netcc.is_file():
            print(f"[跳过 FC] 缺少 {netcc}")
            continue
        names, mats = parse_netcc(netcc)
        idx = {n: i for i, n in enumerate(names)}
        cc = mats["CC"]
        pairs = CORE_PAIRS + INSULA_PAIRS
        vals_insula = []
        for a, b in pairs:
            if a not in idx or b not in idx:
                print(f"[警告] {ses}: 缺少 ROI {a} 或 {b}")
                continue
            r = float(cc[idx[a], idx[b]])
            group = "core" if (a, b) in CORE_PAIRS else "insula"
            rows.append(
                {
                    "ses": ses,
                    "ses_num": int(ses.replace("ses-", "")),
                    "roi_a": a,
                    "roi_b": b,
                    "pair": f"{a}<->{b}",
                    "group": group,
                    "cc": round(r, 6),
                    "fz": round(fisher_z(r), 6),
                }
            )
            if group == "insula":
                vals_insula.append(r)
        if vals_insula:
            mean_r = float(np.mean(vals_insula))
            rows.append(
                {
                    "ses": ses,
                    "ses_num": int(ses.replace("ses-", "")),
                    "roi_a": "PrCO",
                    "roi_b": "Insula_mean8",
                    "pair": "PrCO<->Insula_mean8",
                    "group": "insula_summary",
                    "cc": round(mean_r, 6),
                    "fz": round(fisher_z(mean_r), 6),
                }
            )
    return rows


def load_nodes(labels_tsv: Path) -> dict[str, int]:
    """name -> node_id (1-based matrix index)."""
    out: dict[str, int] = {}
    with labels_tsv.open(encoding="utf-8") as f:
        next(f)
        for ln in f:
            parts = ln.rstrip("\n").split("\t")
            if len(parts) < 3:
                continue
            out[parts[2]] = int(parts[0])
    return out


def extract_sc(subj: Path, sessions: list[str]) -> list[dict]:
    want = ["PrCO", "F5_(6Va/6Vb)", "SII", *INSULA]
    # PrCO 常因 DWI mask 体素过少被滤掉；仍输出邻区相关边便于对照
    extra_pairs = [
        ("F5_(6Va/6Vb)", "SII"),
        ("F5_(6Va/6Vb)", "Ia"),
        ("F5_(6Va/6Vb)", "Ial"),
        ("SII", "Ia"),
        ("SII", "Ig"),
    ]
    rows: list[dict] = []
    for ses in sessions:
        conn = subj / ses / "dwi" / "connectome"
        labels = conn / "nodes_labels.tsv"
        if not labels.is_file():
            print(f"[跳过 SC] 缺少 {labels}")
            continue
        name2id = load_nodes(labels)
        present = {n: name2id[n] for n in want if n in name2id}
        missing = [n for n in ["PrCO", "F5_(6Va/6Vb)", "SII"] if n not in name2id]
        if missing:
            print(f"[SC {ses}] 节点缺失: {missing}（可能被 mask/MIN_VOXELS 滤掉）")
        metrics = {
            "count": conn / "connectome_count.csv",
            "length": conn / "connectome_length.csv",
            "fa": conn / "connectome_fa.csv",
            "md": conn / "connectome_md.csv",
        }
        mats = {}
        for k, p in metrics.items():
            if p.is_file():
                mats[k] = np.loadtxt(p, delimiter=",")
        pairs = CORE_PAIRS + INSULA_PAIRS + extra_pairs
        for a, b in pairs:
            if a not in present or b not in present:
                continue
            i, j = present[a] - 1, present[b] - 1
            row = {
                "ses": ses,
                "ses_num": int(ses.replace("ses-", "")),
                "roi_a": a,
                "roi_b": b,
                "pair": f"{a}<->{b}",
                "node_a": present[a],
                "node_b": present[b],
            }
            for k, m in mats.items():
                row[k] = float(m[i, j])
            rows.append(row)
    return rows


def write_fc_tables(out: Path, rows: list[dict]) -> None:
    long_p = out / "fc_prco_edges_long.csv"
    fields = ["ses", "ses_num", "roi_a", "roi_b", "pair", "group", "cc", "fz"]
    with long_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(sorted(rows, key=lambda r: (r["pair"], r["ses_num"])))
    print(f"写表: {long_p}")

    sessions = sorted({r["ses"] for r in rows}, key=lambda s: int(s.replace("ses-", "")))
    pairs = []
    for p in ["PrCO<->F5_(6Va/6Vb)", "PrCO<->SII", "PrCO<->Insula_mean8", *[f"PrCO<->{x}" for x in INSULA]]:
        if any(r["pair"] == p for r in rows):
            pairs.append(p)
    wide_p = out / "fc_prco_edges_wide.csv"
    with wide_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["pair", *[f"{s}_cc" for s in sessions], *[f"{s}_fz" for s in sessions]])
        for pair in pairs:
            cc_vals, fz_vals = [], []
            for ses in sessions:
                hit = next((r for r in rows if r["pair"] == pair and r["ses"] == ses), None)
                cc_vals.append("" if hit is None else hit["cc"])
                fz_vals.append("" if hit is None else hit["fz"])
            w.writerow([pair, *cc_vals, *fz_vals])
    print(f"写表: {wide_p}")

    # delta ses-01 -> ses-05 if both exist
    delta_p = out / "fc_prco_edges_delta_ses01_to_ses05.csv"
    with delta_p.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["pair", "cc_ses01", "cc_ses05", "d_cc", "fz_ses01", "fz_ses05", "d_fz"])
        for pair in pairs:
            a = next((r for r in rows if r["pair"] == pair and r["ses"] == "ses-01"), None)
            b = next((r for r in rows if r["pair"] == pair and r["ses"] == "ses-05"), None)
            if not a or not b:
                continue
            w.writerow(
                [
                    pair,
                    a["cc"],
                    b["cc"],
                    round(b["cc"] - a["cc"], 6),
                    a["fz"],
                    b["fz"],
                    round(b["fz"] - a["fz"], 6),
                ]
            )
    print(f"写表: {delta_p}")

    # 相对 ses-01 基线的多 session 差值（宽表）
    if any(r["ses"] == "ses-01" for r in rows):
        base = {r["pair"]: r for r in rows if r["ses"] == "ses-01"}
        others = [s for s in sessions if s != "ses-01"]
        dwide = out / "fc_prco_edges_delta_vs_ses01_wide.csv"
        with dwide.open("w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow(["pair", *[f"d_cc_{s}" for s in others], *[f"d_fz_{s}" for s in others]])
            for pair in pairs:
                if pair not in base:
                    continue
                dcc, dfz = [], []
                for ses in others:
                    hit = next((r for r in rows if r["pair"] == pair and r["ses"] == ses), None)
                    if hit is None:
                        dcc.append("")
                        dfz.append("")
                    else:
                        dcc.append(round(hit["cc"] - base[pair]["cc"], 6))
                        dfz.append(round(hit["fz"] - base[pair]["fz"], 6))
                w.writerow([pair, *dcc, *dfz])
        print(f"写表: {dwide}")


def write_sc_table(out: Path, rows: list[dict]) -> None:
    if not rows:
        print("无结构边可写（节点缺失或未跑 connectome）")
        return
    keys = ["ses", "ses_num", "roi_a", "roi_b", "pair", "node_a", "node_b", "count", "length", "fa", "md"]
    p = out / "sc_prco_edges_long.csv"
    with p.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=keys, extrasaction="ignore")
        w.writeheader()
        for r in sorted(rows, key=lambda x: (x["pair"], x["ses_num"])):
            w.writerow(r)
    print(f"写表: {p}")

    sessions = sorted({r["ses"] for r in rows}, key=lambda s: int(s.replace("ses-", "")))
    pairs = sorted({r["pair"] for r in rows})
    for metric in ("count", "fa", "md"):
        wide = out / f"sc_prco_edges_{metric}_wide.csv"
        with wide.open("w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow(["pair", *sessions])
            for pair in pairs:
                vals = []
                for ses in sessions:
                    hit = next((r for r in rows if r["pair"] == pair and r["ses"] == ses), None)
                    vals.append("" if hit is None or metric not in hit else hit[metric])
                w.writerow([pair, *vals])
        print(f"写表: {wide}")


def plot_fc(out: Path, rows: list[dict]) -> None:
    plot_pairs = [
        "PrCO<->F5_(6Va/6Vb)",
        "PrCO<->SII",
        "PrCO<->Insula_mean8",
        "PrCO<->Ia",
        "PrCO<->Ial",
        "PrCO<->Ig",
    ]
    plot_pairs = [p for p in plot_pairs if any(r["pair"] == p for r in rows)]
    sessions = sorted({r["ses"] for r in rows}, key=lambda s: int(s.replace("ses-", "")))
    if not plot_pairs or not sessions:
        return
    colors = [
        (31, 119, 180),
        (255, 127, 14),
        (44, 160, 44),
        (214, 39, 40),
        (148, 103, 189),
        (140, 86, 75),
    ]
    w, h = 1000, 520
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    ft = font(15)
    ft2 = font(12)
    draw.text((30, 12), "D99 FC: PrCO edges (Pearson CC)", fill=(0, 0, 0), font=ft)
    x0, y0, x1, y1 = 70, 50, w - 220, h - 70
    draw.rectangle([x0, y0, x1, y1], outline=(180, 180, 180))
    # y range
    ys = [r["cc"] for r in rows if r["pair"] in plot_pairs]
    ymin, ymax = min(ys + [-0.5]), max(ys + [0.5])
    pad = (ymax - ymin) * 0.1 + 1e-6
    ymin, ymax = ymin - pad, ymax + pad
    # zero line
    if ymin < 0 < ymax:
        zy = y1 - (0 - ymin) / (ymax - ymin) * (y1 - y0)
        draw.line([(x0, zy), (x1, zy)], fill=(200, 200, 200), width=1)
    for pi, pair in enumerate(plot_pairs):
        col = colors[pi % len(colors)]
        pts = []
        for si, ses in enumerate(sessions):
            hit = next((r for r in rows if r["pair"] == pair and r["ses"] == ses), None)
            if hit is None:
                continue
            px = x0 + (si / max(1, len(sessions) - 1)) * (x1 - x0)
            py = y1 - (hit["cc"] - ymin) / (ymax - ymin) * (y1 - y0)
            pts.append((px, py))
            draw.ellipse([px - 4, py - 4, px + 4, py + 4], fill=col)
        if len(pts) >= 2:
            draw.line(pts, fill=col, width=3)
        short = pair.replace("PrCO<->", "").replace("_(6Va/6Vb)", "")
        draw.text((x1 + 12, 60 + pi * 28), short, fill=col, font=ft2)
    for si, ses in enumerate(sessions):
        px = x0 + (si / max(1, len(sessions) - 1)) * (x1 - x0)
        draw.text((px - 16, y1 + 10), ses.replace("ses-", "s"), fill=(0, 0, 0), font=ft2)
    draw.text((8, y0), f"{ymax:.2f}", fill=(80, 80, 80), font=ft2)
    draw.text((8, y1 - 14), f"{ymin:.2f}", fill=(80, 80, 80), font=ft2)
    png = out / "fc_prco_edges.png"
    img.save(png)
    print(f"写图: {png}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--subj-root", required=True, help="e.g. e:/MRI/project_2_v6/sub-092390")
    ap.add_argument("--sessions", nargs="+", default=["ses-01", "ses-05", "ses-09"])
    ap.add_argument("--out", default="")
    args = ap.parse_args()
    subj = Path(args.subj_root)
    out = Path(args.out) if args.out else subj / "prco_edge_compare"
    out.mkdir(parents=True, exist_ok=True)

    fc = extract_fc(subj, args.sessions)
    write_fc_tables(out, fc)
    plot_fc(out, fc)

    sc = extract_sc(subj, args.sessions)
    write_sc_table(out, sc)

    note = out / "README.txt"
    note.write_text(
        "\n".join(
            [
                "PrCO 相关边跨 session 对比",
                f"sessions: {' '.join(args.sessions)}",
                "",
                "fc_*: D99 静息态 3dNetCorr Pearson CC + Fisher-z",
                "sc_*: DWI tck2connectome（需各 ses 已跑 09_connectome）",
                "",
                "注意: Insula 在 D99 为多个子区；Insula_mean8 为 8 个子区 CC 算术平均。",
                "若 sc 缺 PrCO，通常是 DWI 空间图谱掩膜后该 ROI 体素为 0。",
                "",
            ]
        ),
        encoding="utf-8",
    )
    print(f"输出目录: {out}")


if __name__ == "__main__":
    main()
