#!/usr/bin/env python3
"""跨 session 审计 connectome ROI 体素（重点 PrCO）。

用法:
  python scripts_v5/09_connectome_roi_audit.py --subj-root e:/MRI/project_2_v6/sub-092390
  python scripts_v5/09_connectome_roi_audit.py --subj-root ... --sessions ses-01 ses-04
"""
from __future__ import annotations

import argparse
import csv
import importlib.util
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
_spec = importlib.util.spec_from_file_location("renumber", SCRIPT_DIR / "09_connectome_renumber.py")
_mod = importlib.util.module_from_spec(_spec)
assert _spec.loader is not None
_spec.loader.exec_module(_mod)
audit_interest_rois = _mod.audit_interest_rois
DEFAULT_INTEREST = _mod.DEFAULT_INTEREST


def ses_num(ses: str) -> int:
    return int(ses.split("-")[-1])


def discover_sessions(subj_root: Path) -> list[str]:
    return sorted(
        (p.name for p in subj_root.iterdir() if p.is_dir() and p.name.startswith("ses-")),
        key=ses_num,
    )


def summarize(all_rows: list[tuple[str, list[dict]]]) -> None:
    print("\n=== 汇总（PrCO / label 108）===\n")
    hdr = f"{'session':<8} {'align_aw':>8} {'reor':>6} {'reor_m':>7} {'dwi_m':>7} {'final':>6}  status"
    print(hdr)
    print("-" * len(hdr))
    for ses, group in all_rows:
        prco = next((r for r in group if int(r["label"]) == 108), None)
        if not prco:
            continue
        print(
            f"{ses:<8} "
            f"{str(prco['align_aw_vox']):>8} "
            f"{str(prco['reor_vox']):>6} "
            f"{str(prco['reor_mask_vox']):>7} "
            f"{str(prco['dwi_masked_vox']):>7} "
            f"{str(prco['final_vox']):>6}  "
            f"{prco['status']}/{prco['drop_stage']}"
        )


def write_long_csv(out: Path, all_rows: list[tuple[str, list[dict]]]) -> None:
    fields = [
        "ses",
        "label",
        "name",
        "align_aw_vox",
        "reor_vox",
        "reor_mask_vox",
        "dwi_masked_vox",
        "final_vox",
        "status",
        "drop_stage",
    ]
    with out.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for ses, group in all_rows:
            for r in group:
                w.writerow({"ses": ses, **{k: r.get(k, "") for k in fields if k != "ses"}})
    print(f"\n写表: {out}")


def main() -> None:
    ap = argparse.ArgumentParser(description="跨 session connectome ROI 体素审计")
    ap.add_argument("--subj-root", required=True, help="被试根目录，如 .../sub-092390")
    ap.add_argument("--sessions", nargs="*", default=[], help="默认自动发现 ses-*")
    ap.add_argument("--min-voxels", type=int, default=10)
    ap.add_argument("--out", default="", help="汇总 CSV（默认 subj-root/connectome_roi_audit.csv）")
    args = ap.parse_args()

    subj_root = Path(args.subj_root)
    sessions = args.sessions or discover_sessions(subj_root)
    if not sessions:
        raise SystemExit(f"未找到 session: {subj_root}")

    all_rows: list[tuple[str, list[dict]]] = []
    for ses in sessions:
        conn = subj_root / ses / "dwi" / "connectome"
        if not conn.is_dir():
            print(f"[跳过] {ses}: 无 connectome 目录")
            continue
        rows = audit_interest_rois(conn, list(DEFAULT_INTEREST), args.min_voxels, {"108", "PrCO"}, 1)
        all_rows.append((ses, rows))
        prco = next(r for r in rows if int(r["label"]) == 108)
        print(
            f"{ses}: PrCO align={prco['align_aw_vox']} reor={prco['reor_vox']} "
            f"dwi={prco['dwi_masked_vox']} final={prco['final_vox']} -> {prco['status']}"
        )

    summarize(all_rows)
    out = Path(args.out) if args.out else subj_root / "connectome_roi_audit.csv"
    write_long_csv(out, all_rows)

    print("\n建议:")
    print("  1) 重跑节点: OUT_HOST=... SUBJ=... SES=... NODE_MASK_MODE=final \\")
    print("       bash scripts_v5/09_connectome_preview_nodes.sh")
    print("  2) 查看 ses-XX/dwi/connectome/roi_voxel_audit.tsv")
    print("  3) 完整重连: FORCE_CONNECTOME=1 NODE_MASK_MODE=final bash scripts_v5/09_connectome.sh")


if __name__ == "__main__":
    main()
