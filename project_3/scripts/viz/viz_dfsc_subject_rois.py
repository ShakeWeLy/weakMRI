#!/usr/bin/env python3
"""从 DFSC SE 门控节点嵌入提取个体判别 ROI，并出 Fig.3 风格图。

方法（与 DFSC.py 中 SEattention 一致）:
  1) GAT1 得到 SC + 各时段 FC 节点嵌入；完整模型再经 FSC 耦合图 + GAT2
  2) SE: z=mean_nodes(E), s=MLP(z), gated = E ⊙ s
  3) ROI 贡献 = ||gated||_2；FC 对时间维平均；FSC 用耦合强度
  4) 五折 checkpoint 平均；取 top-K 写 .node / CSV，并用 bnv 渲染 Fig.3 拼图

示例:
  python viz_dfsc_subject_rois.py --subject sub-002S5230
  python viz_dfsc_subject_rois.py --index 2 --top-k 10
"""
from __future__ import annotations

import argparse
import csv
import subprocess
import sys
from pathlib import Path

import numpy as np
import torch

PROJ3 = Path(__file__).resolve().parents[2]
WEAKMODELZOO = Path(r"F:/myproject/weakModelZoo")
DEFAULT_NPZ = PROJ3 / "connectome" / "andi41_dfsc_train.npz"
DEFAULT_RUN = (
    WEAKMODELZOO
    / "experiments/classification/project1_ADNI/DFSC/runs/andi41_48_globalcfg_ep300"
)
AAL_NODE = (
    Path(r"F:/MRI/BrainNet-Viewer/src/python/brainnet_viewer/resources")
    / "Data/ExampleFiles/AtlasNetworks/AAL116_GroupFC.node"
)
AAL_NAMES = PROJ3 / "resources/aal_spm12/aal/atlas/AAL_nodes_1to116.txt"

FEATURES_DIM = 64
GAT_HEADS = 4
SE_DIM = 64
MLP_DIM = 128
TOPK_RATIO = 0.3


def load_aal_coords(node_path: Path) -> tuple[np.ndarray, list[str]]:
    coords, names = [], []
    for line in node_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        coords.append([float(parts[0]), float(parts[1]), float(parts[2])])
        names.append(parts[-1])
    return np.asarray(coords, dtype=np.float64), names


def load_aal_long_names(path: Path) -> list[str]:
    names = []
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        parts = line.split()
        names.append(parts[1] if len(parts) > 1 else parts[0])
    return names


def write_node_file(
    path: Path,
    coords: np.ndarray,
    scores: np.ndarray,
    names: list[str],
    keep_mask: np.ndarray | None = None,
) -> None:
    """BrainNet .node: x y z color size label；size 用归一化分数。"""
    s = scores.astype(np.float64).copy()
    if keep_mask is not None:
        s = np.where(keep_mask, s, 0.0)
    smax = float(s.max()) if s.max() > 0 else 1.0
    size = 2.0 + 10.0 * (s / smax)
    color = s / smax
    lines = []
    for i in range(len(names)):
        if keep_mask is not None and not keep_mask[i]:
            continue
        x, y, z = coords[i]
        lines.append(f"{x:.4f}\t{y:.4f}\t{z:.4f}\t{color[i]:.6f}\t{size[i]:.6f}\t{names[i]}")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


@torch.no_grad()
def se_roi_scores(
    model,
    x: torch.Tensor,
) -> dict[str, np.ndarray]:
    """单样本 x: [1, T+1, N, N] -> SC/FC/FSC 各 [N] ROI 分数。"""
    from src.models.classification.DFSC.DFSC import FSC_Personalized, filter_topk_global

    b, t, n, _ = x.shape
    assert b == 1
    adj = filter_topk_global(x, ratio=TOPK_RATIO)
    g1 = model.gat_1(
        x.reshape(b * t, n, n),
        adj.reshape(b * t, n, n),
    ).reshape(b, t, n, model.d)

    # SE 门控后的节点 L2：用于 SC / FC（GAT1 嵌入）
    z = g1.mean(dim=2)
    s = model.se.mlp(z)
    gated = g1 * s.unsqueeze(2)
    node_l2 = torch.linalg.vector_norm(gated, dim=-1).squeeze(0)  # [t, N]

    t_fc = t - 1
    sc = node_l2[0].cpu().numpy()
    fc = node_l2[1 : 1 + t_fc].mean(dim=0).cpu().numpy()

    # FSC：当前 GAT2(pers,pers) 会把各节点嵌入塌缩成同一向量，SE 无法区分 ROI。
    # 改用耦合图节点强度 mean_j |FSC_ij|（时间平均），更贴近“FSC 图上的 ROI 贡献”。
    if model.ablation in ("none", "woD"):
        pers = FSC_Personalized(g1)  # [1, T, N, N]
        fsc = pers.abs().mean(dim=-1).mean(dim=1).squeeze(0).cpu().numpy()
    else:
        fsc = np.zeros(n, dtype=np.float32)
    return {"SC": sc, "FC": fc, "FSC": fsc}


def average_fold_scores(
    x_np: np.ndarray,
    run_dir: Path,
    device: str,
) -> tuple[dict[str, np.ndarray], list[str], np.ndarray]:
    if str(WEAKMODELZOO) not in sys.path:
        sys.path.insert(0, str(WEAKMODELZOO))
    from src.models.classification.DFSC.DFSC import DFSC

    ckpts = sorted(run_dir.glob("checkpoints/fold*_last.pth"))
    if not ckpts:
        raise FileNotFoundError(f"无 checkpoint: {run_dir}/checkpoints/fold*_last.pth")

    x = torch.from_numpy(x_np.astype(np.float32)[None]).to(device)
    n = x_np.shape[-1]
    acc = {k: None for k in ("SC", "FC", "FSC")}
    used = []
    logits_acc = None

    for ckpt_path in ckpts:
        ckpt = torch.load(ckpt_path, map_location="cpu")
        state = ckpt["model_state_dict"] if isinstance(ckpt, dict) and "model_state_dict" in ckpt else ckpt
        model = DFSC(
            in_features=n,
            features_dim=FEATURES_DIM,
            se_dim=SE_DIM,
            gat_heads=GAT_HEADS,
            num_classes=2,
            transformer_embed_dim=FEATURES_DIM,
            transformer_heads=1,
            mlp_dim=MLP_DIM,
            dropout=0.0,
        )
        model.load_state_dict(state, strict=False)
        model.eval().to(device)
        with torch.no_grad():
            scores = se_roi_scores(model, x)
            logits = model(x).softmax(dim=-1).detach().cpu().numpy()[0]
        logits_acc = logits if logits_acc is None else logits_acc + logits
        for k, v in scores.items():
            acc[k] = v if acc[k] is None else acc[k] + v
        used.append(ckpt_path.name)
        model.cpu()
        del model
        if device.startswith("cuda"):
            torch.cuda.empty_cache()

    nfold = float(len(used))
    out = {k: (acc[k] / nfold).astype(np.float32) for k in acc}
    return out, used, (logits_acc / nfold).astype(np.float32)


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--npz", type=Path, default=DEFAULT_NPZ)
    p.add_argument("--run-dir", type=Path, default=DEFAULT_RUN)
    p.add_argument("--subject", type=str, default=None, help="如 sub-002S5230")
    p.add_argument("--index", type=int, default=None, help="npz 中的被试下标")
    p.add_argument("--group", type=str, default="SMC", help="未指定 subject/index 时选该组第一个")
    p.add_argument("--top-k", type=int, default=10)
    p.add_argument("--out-dir", type=Path, default=None)
    p.add_argument("--device", type=str, default=None)
    args = p.parse_args()

    d = np.load(args.npz, allow_pickle=True)
    X, y = d["X"], d["y"]
    sids = np.array([str(s) for s in d["subject_ids"]])
    groups = np.array([str(g) for g in d["groups"]])

    if args.subject is not None:
        hits = np.where(sids == args.subject)[0]
        if len(hits) == 0:
            raise SystemExit(f"未找到 subject={args.subject}")
        idx = int(hits[0])
    elif args.index is not None:
        idx = int(args.index)
    else:
        hits = np.where(groups == args.group)[0]
        if len(hits) == 0:
            raise SystemExit(f"组 {args.group} 无被试")
        idx = int(hits[0])

    sid = sids[idx]
    grp = groups[idx]
    out_dir = args.out_dir or (PROJ3 / "fsc_analysis" / "outputs" / "roi_activation" / sid)
    out_dir.mkdir(parents=True, exist_ok=True)

    device = args.device or ("cuda" if torch.cuda.is_available() else "cpu")
    print(f"subject={sid} group={grp} y={int(y[idx])} idx={idx} device={device}")

    scores, used, probs = average_fold_scores(X[idx], args.run_dir, device)
    print(f"folds={used}")
    print(f"P(CN)={probs[0]:.3f}  P(SMC)={probs[1]:.3f}")

    coords, short_names = load_aal_coords(AAL_NODE)
    long_names = load_aal_long_names(AAL_NAMES) if AAL_NAMES.exists() else short_names
    if len(long_names) != 116:
        long_names = short_names

    # CSV + node
    csv_path = out_dir / f"{sid}_roi_scores.csv"
    with csv_path.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["roi_1based", "short_name", "aal_name", "SC", "FC", "FSC"])
        for i in range(116):
            w.writerow([i + 1, short_names[i], long_names[i], scores["SC"][i], scores["FC"][i], scores["FSC"][i]])

    top_summary = out_dir / f"{sid}_top{args.top_k}.txt"
    lines = [f"subject={sid} group={grp} P(CN)={probs[0]:.4f} P(SMC)={probs[1]:.4f}", ""]
    for mod in ("FC", "SC", "FSC"):
        order = np.argsort(scores[mod])[::-1][: args.top_k]
        mask = np.zeros(116, dtype=bool)
        mask[order] = True
        write_node_file(out_dir / f"{sid}_{mod}_top{args.top_k}.node", coords, scores[mod], short_names, mask)
        write_node_file(out_dir / f"{sid}_{mod}_all.node", coords, scores[mod], short_names, None)
        lines.append(f"=== {mod} top-{args.top_k} ===")
        for rank, i in enumerate(order, 1):
            lines.append(f"{rank:2d}. {long_names[i]:28s} ({short_names[i]:10s})  score={scores[mod][i]:.4f}")
        lines.append("")
    top_summary.write_text("\n".join(lines), encoding="utf-8")
    print(top_summary.read_text(encoding="utf-8"))

    # 论文 Fig.3 风格（半透明脑 + 分色 AAL 色块 + 横拼）；需 bnv 的 pyvista
    fig3 = out_dir / f"{sid}_fig3_style.png"
    bnv_py = Path(r"F:/Pydata/anacondai/envs/bnv/python.exe")
    plot_script = Path(__file__).with_name("plot_fig3_style_rois.py")
    if not bnv_py.exists() or not plot_script.exists():
        raise SystemExit("缺少 bnv 环境或 plot_fig3_style_rois.py，无法渲染 Fig.3 风格图")
    cmd = [
        str(bnv_py),
        str(plot_script),
        "--subject-dir",
        str(out_dir),
        "--top-k",
        str(args.top_k),
        "--out",
        str(fig3),
    ]
    print("渲染 Fig.3 风格:", " ".join(cmd))
    subprocess.check_call(cmd)

    print(f"输出目录: {out_dir}")
    print(f"拼图: {fig3}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
