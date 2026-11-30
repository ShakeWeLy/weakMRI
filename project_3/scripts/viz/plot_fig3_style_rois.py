#!/usr/bin/env python3
"""论文 Fig.3 风格：半透明脑表面 + 分色 AAL ROI 块 + 标签（轴位俯视）。

依赖：conda env `bnv`（pyvista / vtk / nibabel）。
输入：viz_dfsc_subject_rois.py 生成的 *_topK.node 或直接给 subject 目录。

示例:
  conda activate bnv
  python plot_fig3_style_rois.py --subject-dir f:/MRI/project_3/fsc_analysis/outputs/roi_activation/sub-002S5230
"""
from __future__ import annotations

import argparse
import re
from pathlib import Path

import nibabel as nib
import numpy as np
import pyvista as pv
from PIL import Image

pv.OFF_SCREEN = True
pv.set_plot_theme("document")

BNV_RES = Path(
    r"F:/Pydata/anacondai/envs/bnv/Lib/site-packages/brainnet_viewer/resources"
)
MESH_CEREB = BNV_RES / "Data/SurfTemplate/BrainMesh_Ch2withCerebellum.nv"
MESH_ICBM = BNV_RES / "Data/SurfTemplate/BrainMesh_ICBM152_smoothed.nv"
AAL_NII = Path(r"F:/MRI/project_3/resources/aal_spm12/aal/atlas/AAL.nii")
AAL_IDX = Path(r"F:/MRI/project_3/resources/aal_spm12/aal/atlas/AAL_indices.txt")
AAL_ORDER = Path(r"F:/MRI/project_3/resources/aal_spm12/aal/atlas/AAL_nodes_1to116.txt")

# 论文风格：高饱和分类色（循环用于 top-K）
CAT_COLORS = [
    "#e41a1c", "#377eb8", "#4daf4a", "#984ea3", "#ff7f00",
    "#a65628", "#f781bf", "#66c2a5", "#fc8d62", "#8da0cb",
    "#e78ac3", "#a6d854",
]


def read_nv(path: Path) -> pv.PolyData:
    from brainnet_viewer.io import read_surface

    surf = read_surface(path)
    # pyvista faces: [3, i, j, k, 3, ...]
    faces = np.hstack(
        [np.full((len(surf.faces), 1), 3, dtype=np.int64), surf.faces]
    ).ravel()
    return pv.PolyData(surf.points, faces)


def parse_node(path: Path) -> tuple[np.ndarray, list[str]]:
    coords, labels = [], []
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        coords.append([float(parts[0]), float(parts[1]), float(parts[2])])
        labels.append(parts[-1])
    return np.asarray(coords, dtype=float), labels


def load_ref_aal_labels() -> list[str]:
    node = BNV_RES / "Data/ExampleFiles/AtlasNetworks/AAL116_GroupFC.node"
    _, labels = parse_node(node)
    return labels


def load_short_to_spm() -> dict[str, int]:
    """BrainNet 短名 (PreCG.L) -> AAL.nii 体素标签 (2001)。"""
    short = load_ref_aal_labels()
    long_names: list[str] = []
    for line in AAL_ORDER.read_text(encoding="utf-8").splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        long_names.append(line.split()[1])
    if len(short) != len(long_names):
        raise RuntimeError(f"短名{len(short)} vs 长名{len(long_names)} 不一致")
    name_to_spm: dict[str, int] = {}
    for line in AAL_IDX.read_text(encoding="utf-8").splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        parts = line.split()
        name_to_spm[parts[1]] = int(parts[0])
    out = {}
    for s, lng in zip(short, long_names):
        if lng not in name_to_spm:
            raise KeyError(f"AAL_indices 缺少 {lng}")
        out[s] = name_to_spm[lng]
    return out


def _roi_mesh_affine(
    atlas_data: np.ndarray,
    affine: np.ndarray,
    spm_id: int,
    decimate: float = 0.45,
) -> pv.PolyData | None:
    """用 SPM AAL 编码 + affine 生成 ROI 表面色块。"""
    import scipy.ndimage as ndi
    from skimage.measure import marching_cubes

    mask = atlas_data == spm_id
    if int(mask.sum()) < 8:
        return None
    # 略膨胀，色块更接近论文观感
    mask = ndi.binary_dilation(mask, iterations=2)
    vol = mask.astype(np.float32)
    verts, faces, *_ = marching_cubes(vol, level=0.5, step_size=1)
    xyz = nib.affines.apply_affine(affine, verts)
    faces_pv = np.hstack([np.full((len(faces), 1), 3), faces]).ravel()
    mesh = pv.PolyData(xyz, faces_pv)
    if decimate > 0 and mesh.n_points > 300:
        mesh = mesh.decimate(decimate)
    mesh = mesh.smooth(n_iter=25, relaxation_factor=0.15)
    return mesh


def render_panel(
    brain: pv.PolyData,
    atlas_data: np.ndarray,
    affine: np.ndarray,
    coords: np.ndarray,
    labels: list[str],
    short_to_spm: dict[str, int],
    title: str,
    out_png: Path,
    window_size=(1100, 850),
) -> Path:
    plotter = pv.Plotter(off_screen=True, window_size=window_size)
    plotter.set_background("white")
    plotter.add_mesh(
        brain,
        color="#b0b0b0",
        opacity=0.22,
        smooth_shading=True,
        specular=0.05,
        show_edges=False,
    )

    for i, (xyz, lab) in enumerate(zip(coords, labels)):
        color = CAT_COLORS[i % len(CAT_COLORS)]
        spm_id = short_to_spm.get(lab)
        mesh = None
        if spm_id is not None:
            try:
                mesh = _roi_mesh_affine(atlas_data, affine, spm_id)
            except Exception as e:
                print(f"  [warn] ROI mesh {lab}({spm_id}): {e}")
        if mesh is None or mesh.n_points == 0:
            print(f"  [fallback sphere] {lab}")
            mesh = pv.Sphere(radius=5.5, center=xyz)
        plotter.add_mesh(
            mesh,
            color=color,
            opacity=0.95,
            smooth_shading=True,
            specular=0.25,
            show_edges=False,
        )
        # 标签放在 ROI 质心上方
        center = np.asarray(mesh.center)
        offset = np.array([0.0, 0.0, 10.0])
        offset[0] = -8.0 if center[0] < 0 else 8.0
        plotter.add_point_labels(
            [center + offset],
            [lab],
            font_size=16,
            text_color="black",
            point_size=0,
            shape=None,
            always_visible=True,
            shadow=True,
        )

    if title:
        plotter.add_text(title, font_size=12, color="black", position="upper_edge")
    # 轴位俯视（论文 Fig.3）
    plotter.view_xy()
    plotter.camera.zoom(1.2)
    plotter.screenshot(str(out_png), transparent_background=False)
    plotter.close()
    return out_png


def stitch_row(paths: list[Path], out_path: Path, labels: list[str]) -> Path:
    """把 Fig.3 风格分面板横拼成一张图（纯 PIL，不二次压缩画质）。"""
    from PIL import ImageDraw, ImageFont

    imgs = [Image.open(p).convert("RGB") for p in paths]
    h = max(im.height for im in imgs)
    resized = []
    for im in imgs:
        if im.height != h:
            w = int(im.width * h / im.height)
            im = im.resize((w, h), Image.Resampling.LANCZOS)
        resized.append(im)
    gap = 12
    bar = 48
    total_w = sum(im.width for im in resized) + gap * (len(resized) - 1)
    canvas = Image.new("RGB", (total_w, h + bar), (255, 255, 255))
    draw = ImageDraw.Draw(canvas)
    try:
        font = ImageFont.truetype("arial.ttf", 28)
    except OSError:
        font = ImageFont.load_default()
    x = 0
    for im, lab in zip(resized, labels):
        canvas.paste(im, (x, bar))
        # 标题居中
        bbox = draw.textbbox((0, 0), lab, font=font)
        tw = bbox[2] - bbox[0]
        draw.text((x + (im.width - tw) / 2, 10), lab, fill=(0, 0, 0), font=font)
        x += im.width + gap
    canvas.save(out_path, format="PNG")
    return out_path


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument(
        "--subject-dir",
        type=Path,
        required=True,
        help="含 *_FC_top10.node / *_SC_top10.node / *_FSC_top10.node 的目录",
    )
    ap.add_argument("--top-k", type=int, default=10)
    ap.add_argument("--out", type=Path, default=None)
    args = ap.parse_args()

    subj_dir = args.subject_dir
    # 推断 subject id
    nodes = sorted(subj_dir.glob(f"*_FC_top{args.top_k}.node"))
    if not nodes:
        raise SystemExit(f"未找到 *_FC_top{args.top_k}.node in {subj_dir}")
    sid = nodes[0].name.split("_FC_")[0]
    out = args.out or (subj_dir / f"{sid}_fig3_style.png")

    mesh_path = MESH_CEREB if MESH_CEREB.exists() else MESH_ICBM
    print(f"surface={mesh_path.name}")
    brain = read_nv(mesh_path)

    atlas_img = nib.load(str(AAL_NII))
    atlas = np.asanyarray(atlas_img.dataobj)
    affine = atlas_img.affine
    short_to_spm = load_short_to_spm()
    print(f"mapped {len(short_to_spm)} short names -> SPM AAL ids")

    panel_pngs = []
    panel_titles = []
    for letter, mod in zip("abc", ("FC", "SC", "FSC")):
        node_path = subj_dir / f"{sid}_{mod}_top{args.top_k}.node"
        coords, labels = parse_node(node_path)
        panel = subj_dir / f"{sid}_fig3_{mod}.png"
        title = f"({letter}) {mod}"
        print(f"render {title} n={len(labels)}")
        render_panel(
            brain,
            atlas,
            affine,
            coords,
            labels,
            short_to_spm,
            title="",
            out_png=panel,
        )
        panel_pngs.append(panel)
        panel_titles.append(f"({letter}) {mod}")

    stitch_row(panel_pngs, out, panel_titles)
    print(f"saved {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
