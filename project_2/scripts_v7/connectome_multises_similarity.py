#!/usr/bin/env python3
"""单被试、全 D99 parcellation：跨 session FC/SC connectome 相似性与 delta。

输入（相对 --subj-root）:
  {ses}/func_pp/*D99*000.netcc
  {ses}/dwi/connectome/connectome_count.csv + nodes_labels.tsv

输出（默认 {subj-root}/connectome_multises/）:
  fc_session_similarity.csv / fc_session_similarity.png
  sc_session_similarity.csv / sc_session_similarity.png
  fc_delta_vs_{ref}.csv / sc_delta_vs_{ref}.csv
  summary.txt
"""
from __future__ import annotations

import argparse
import csv
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def _font(size: int = 12):
    for name in ("arial.ttf", r"C:\Windows\Fonts\arial.ttf", "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def ses_num(ses: str) -> int:
    return int(ses.replace("ses-", ""))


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
        raise ValueError(f"无法解析 netcc: {path}")
    return names, data


def find_fc_netcc(subj: Path, ses: str) -> Path | None:
    d = subj / ses / "func_pp"
    hits = sorted(d.glob("*D99*000.netcc"))
    return hits[0] if hits else None


def load_fc(subj: Path, ses: str) -> tuple[list[str], np.ndarray] | None:
    p = find_fc_netcc(subj, ses)
    if p is None:
        print(f"[跳过 FC] 缺少 {subj}/{ses}/func_pp/*D99*000.netcc")
        return None
    names, mats = parse_netcc(p)
    vec_mat = mats.get("FZ", mats["CC"])
    if vec_mat.shape[0] != vec_mat.shape[1]:
        raise ValueError(f"{p}: 非方阵 {vec_mat.shape}")
    return names, vec_mat


def symmetrize(m: np.ndarray) -> np.ndarray:
    return (m + m.T) / 2.0


def align_fc(
    loaded: dict[str, tuple[list[str], np.ndarray]],
) -> tuple[list[str], dict[str, np.ndarray]]:
    common = set.intersection(*(set(names) for names, _ in loaded.values()))
    if len(common) < 3:
        raise SystemExit("FC: 共同 ROI 过少")
    order = sorted(common, key=str)
    idx = {n: i for i, n in enumerate(order)}
    out: dict[str, np.ndarray] = {}
    for ses, (names, mat) in loaded.items():
        src = {n: i for i, n in enumerate(names)}
        n = len(order)
        sub = np.zeros((n, n), dtype=float)
        for i, a in enumerate(order):
            for j, b in enumerate(order):
                sub[i, j] = mat[src[a], src[b]]
        out[ses] = symmetrize(sub)
    return order, out


def load_sc_indexed(subj: Path, ses: str) -> tuple[dict[int, tuple[int, str]], np.ndarray] | None:
    """original_label -> (matrix_index_0based, name)."""
    conn = subj / ses / "dwi" / "connectome"
    labels_p = conn / "nodes_labels.tsv"
    count_p = conn / "connectome_count.csv"
    if not labels_p.is_file() or not count_p.is_file():
        print(f"[跳过 SC] 缺少 {conn}")
        return None
    mapping: dict[int, tuple[int, str]] = {}
    with labels_p.open(encoding="utf-8") as f:
        next(f)
        for ln in f:
            parts = ln.rstrip("\n").split("\t")
            if len(parts) < 3:
                continue
            node_id = int(parts[0])
            orig = int(parts[1])
            mapping[orig] = (node_id - 1, parts[2])
    mat = np.loadtxt(count_p, delimiter=",")
    return mapping, mat


def align_sc(
    loaded: dict[str, tuple[dict[int, tuple[int, str]], np.ndarray]],
) -> tuple[list[int], list[str], dict[str, np.ndarray]]:
    common = set.intersection(*(set(m.keys()) for m, _ in loaded.values()))
    if len(common) < 3:
        raise SystemExit(f"SC: 共同 ROI 仅 {len(common)} 个")
    order_ids = sorted(common)
    ref_map = loaded[next(iter(loaded))][0]
    names = [ref_map[lid][1] for lid in order_ids]
    out: dict[str, np.ndarray] = {}
    for ses, (mapping, mat) in loaded.items():
        n = len(order_ids)
        sub = np.zeros((n, n), dtype=float)
        for i, a in enumerate(order_ids):
            for j, b in enumerate(order_ids):
                ia, ib = mapping[a][0], mapping[b][0]
                sub[i, j] = mat[ia, ib]
        out[ses] = symmetrize(sub)
    return order_ids, names, out


def upper_vec(m: np.ndarray) -> np.ndarray:
    iu = np.triu_indices(m.shape[0], k=1)
    return m[iu].astype(float)


def edge_keys(labels: list[str]) -> list[tuple[str, str]]:
    keys: list[tuple[str, str]] = []
    n = len(labels)
    for i in range(n):
        for j in range(i + 1, n):
            keys.append((labels[i], labels[j]))
    return keys


def edge_keys_ids(ids: list[int], names: list[str]) -> list[tuple[int, int, str, str]]:
    keys = []
    n = len(ids)
    for i in range(n):
        for j in range(i + 1, n):
            keys.append((ids[i], ids[j], names[i], names[j]))
    return keys


def session_similarity(vectors: dict[str, np.ndarray], sessions: list[str]) -> np.ndarray:
    n = len(sessions)
    mat = np.full((n, n), np.nan)
    for i, s1 in enumerate(sessions):
        v1 = vectors[s1]
        for j, s2 in enumerate(sessions):
            v2 = vectors[s2]
            if v1.shape != v2.shape:
                continue
            if np.std(v1) < 1e-12 or np.std(v2) < 1e-12:
                mat[i, j] = 1.0 if i == j else np.nan
            else:
                mat[i, j] = float(np.corrcoef(v1, v2)[0, 1])
    return mat


def write_matrix_csv(path: Path, sessions: list[str], mat: np.ndarray) -> None:
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["session", *sessions])
        for i, ses in enumerate(sessions):
            row = [f"{mat[i, j]:.6f}" if np.isfinite(mat[i, j]) else "" for j in range(len(sessions))]
            w.writerow([ses, *row])
    print(f"写表: {path}")


def plot_sim_matrix(
    path: Path,
    sessions: list[str],
    mat: np.ndarray,
    title: str,
) -> None:
    n = len(sessions)
    cell = 52
    margin = 72
    w = margin + n * cell + 60
    h = margin + n * cell + 80
    img = Image.new("RGB", (w, h), (255, 255, 255))
    draw = ImageDraw.Draw(img)
    font, font_t = _font(11), _font(15)
    draw.text((margin, 14), title, fill=(0, 0, 0), font=font_t)
    for i, ses in enumerate(sessions):
        draw.text((8, margin + i * cell + 14), ses.replace("ses-", ""), fill=(0, 0, 0), font=font)
        draw.text((margin + i * cell + 8, margin - 22), ses.replace("ses-", ""), fill=(0, 0, 0), font=font)
        for j in range(n):
            v = mat[i, j]
            x0, y0 = margin + j * cell, margin + i * cell
            if not np.isfinite(v):
                rgb = (220, 220, 220)
            else:
                t = (v + 1) / 2
                rgb = (int(255 * (1 - t)), int(160 * (1 - abs(v))), int(255 * t))
            draw.rectangle([x0, y0, x0 + cell - 2, y0 + cell - 2], fill=rgb, outline=(100, 100, 100))
            if np.isfinite(v):
                draw.text((x0 + 8, y0 + 16), f"{v:.2f}", fill=(0, 0, 0), font=font)
    img.save(path)
    print(f"写图: {path}")


def write_delta_csv(
    path: Path,
    ref: str,
    sessions: list[str],
    edge_meta: list[tuple],
    mats: dict[str, np.ndarray],
    use_log_sc: bool = False,
) -> None:
    if ref not in mats:
        raise SystemExit(f"参考 session 不在数据中: {ref}")
    ref_m = mats[ref]
    if use_log_sc:
        ref_v = upper_vec(np.log1p(ref_m))
    else:
        ref_v = upper_vec(ref_m)
    fields = ["roi_a", "roi_b"]
    if edge_meta and len(edge_meta[0]) == 4:
        fields = ["label_a", "label_b", "roi_a", "roi_b"]
    fields += [f"delta_{s}_vs_{ref}" for s in sessions if s != ref]
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for ei, meta in enumerate(edge_meta):
            row = {}
            if len(meta) == 4:
                row["label_a"], row["label_b"], row["roi_a"], row["roi_b"] = meta
            else:
                row["roi_a"], row["roi_b"] = meta
            for ses in sessions:
                if ses == ref:
                    continue
                if use_log_sc:
                    v = upper_vec(np.log1p(mats[ses]))[ei] - ref_v[ei]
                else:
                    v = upper_vec(mats[ses])[ei] - ref_v[ei]
                row[f"delta_{ses}_vs_{ref}"] = round(float(v), 6)
            w.writerow(row)
    print(f"写表: {path}")


def main() -> None:
    ap = argparse.ArgumentParser(description="单被试全 parcellation 跨 session FC/SC 相似性")
    ap.add_argument("--subj-root", required=True, help="e.g. e:/MRI/project_2_v6/sub-092390")
    ap.add_argument(
        "--sessions",
        nargs="+",
        default=["ses-01", "ses-02", "ses-03", "ses-04", "ses-05", "ses-06", "ses-09"],
    )
    ap.add_argument("--ref-session", default="ses-01")
    ap.add_argument("--out", default="", help="默认 {subj-root}/connectome_multises")
    args = ap.parse_args()

    subj = Path(args.subj_root)
    out = Path(args.out) if args.out else subj / "connectome_multises"
    out.mkdir(parents=True, exist_ok=True)
    sessions = sorted(set(args.sessions), key=ses_num)

    # --- FC ---
    fc_loaded: dict[str, tuple[list[str], np.ndarray]] = {}
    for ses in sessions:
        hit = load_fc(subj, ses)
        if hit:
            fc_loaded[ses] = hit
    fc_sessions = sorted(fc_loaded.keys(), key=ses_num)
    if len(fc_sessions) < 2:
        raise SystemExit("FC: 可用 session < 2")

    fc_labels, fc_mats = align_fc(fc_loaded)
    fc_vecs = {ses: upper_vec(m) for ses, m in fc_mats.items()}
    fc_sim = session_similarity(fc_vecs, fc_sessions)
    write_matrix_csv(out / "fc_session_similarity.csv", fc_sessions, fc_sim)
    plot_sim_matrix(
        out / "fc_session_similarity.png",
        fc_sessions,
        fc_sim,
        f"{subj.name}  D99 FC (FZ upper-tri) session similarity",
    )
    fc_edges = edge_keys(fc_labels)
    if args.ref_session in fc_mats:
        write_delta_csv(
            out / f"fc_delta_vs_{args.ref_session}.csv",
            args.ref_session,
            fc_sessions,
            fc_edges,
            fc_mats,
            use_log_sc=False,
        )

    # --- SC ---
    sc_loaded: dict[str, tuple[dict[int, tuple[int, str]], np.ndarray]] = {}
    for ses in sessions:
        hit = load_sc_indexed(subj, ses)
        if hit:
            sc_loaded[ses] = hit
    sc_sessions = sorted(sc_loaded.keys(), key=ses_num)
    sc_summary = ""
    if len(sc_sessions) >= 2:
        sc_ids, sc_names, sc_mats = align_sc(sc_loaded)
        sc_vecs = {ses: upper_vec(np.log1p(m)) for ses, m in sc_mats.items()}
        sc_sim = session_similarity(sc_vecs, sc_sessions)
        write_matrix_csv(out / "sc_session_similarity.csv", sc_sessions, sc_sim)
        plot_sim_matrix(
            out / "sc_session_similarity.png",
            sc_sessions,
            sc_sim,
            f"{subj.name}  D99 SC (log1p count) session similarity",
        )
        sc_edges = edge_keys_ids(sc_ids, sc_names)
        if args.ref_session in sc_mats:
            write_delta_csv(
                out / f"sc_delta_vs_{args.ref_session}.csv",
                args.ref_session,
                sc_sessions,
                sc_edges,
                sc_mats,
                use_log_sc=True,
            )
        sc_summary = (
            f"SC sessions={len(sc_sessions)} common_ROIs={len(sc_ids)} "
            f"edges={len(sc_edges)}"
        )
    else:
        sc_summary = f"SC sessions={len(sc_sessions)} (skipped similarity)"

    summary = "\n".join(
        [
            f"subject: {subj.name}",
            f"sessions_requested: {' '.join(sessions)}",
            f"ref_session: {args.ref_session}",
            f"FC sessions={len(fc_sessions)} ROIs={len(fc_labels)} edges={len(fc_edges)}",
            sc_summary,
            "",
            "FC vector: Fisher-Z from 3dNetCorr (.netcc FZ), upper triangle.",
            "SC vector: log1p(streamline count), common ROIs by D99 original_label.",
            "Session similarity: Pearson r between edge vectors.",
        ]
    )
    (out / "summary.txt").write_text(summary + "\n", encoding="utf-8")
    print(summary)
    print(f"输出目录: {out}")


if __name__ == "__main__":
    main()
