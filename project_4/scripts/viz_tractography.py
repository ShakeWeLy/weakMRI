#!/usr/bin/env python3
"""viz_tractography.py — 全脑 3D 纤维追踪可视化（PyVista/VTK，纯 Python，不依赖 MRtrix）

读取 .tck（nibabel），按每条 streamline 的局部切线方向做 RGB 着色
（X→Red，Y→Green，Z→Blue），所有纤维合并成单个 VTK PolyData 渲染，
支持随机抽样、交互式 3D 操作和高清 PNG 导出。

坐标空间：TCK 坐标即 RAS+ 世界坐标（mm）。不做任何轴翻转/交换；
仅当 tractogram.affine_to_rasmm 非单位阵时按其变换到 RAS+ mm 并记录。

用法：
  python viz_tractography.py tracks_200000.tck
  python viz_tractography.py tracks_200000.tck \\
      --max-streamlines 200000 --seed 42 \\
      --views iso,sag,cor,ax --width 2400 --height 1800
  python viz_tractography.py tracks_200000.tck --interactive

依赖：numpy、nibabel、pyvista（pip install numpy nibabel pyvista）
"""

import argparse
import json
import os
import sys
import time

import numpy as np

# 延迟 import pyvista（离屏渲染需在 import 后设置 OFF_SCREEN）
import nibabel as nib


# ---------------------------------------------------------------- 相机视角
# RAS+：+X=右，+Y=前，+Z=上。view_vector 向量 = 相机相对焦点的方位。
VIEW_DIRS = {
    "iso": None,                          # 等轴测（默认）
    "sag": ((-1, 0, 0), (0, 0, 1)),       # 矢状：从左侧看
    "sag_r": ((1, 0, 0), (0, 0, 1)),      # 矢状：从右侧看
    "cor": ((0, 1, 0), (0, 0, 1)),        # 冠状：从前侧看
    "cor_back": ((0, -1, 0), (0, 0, 1)),  # 冠状：从后侧看
    "ax": ((0, 0, 1), (0, 1, 0)),         # 轴位：从上往下
    "ax_bottom": ((0, 0, -1), (0, 1, 0)),  # 轴位：从下往上看
}


def log(msg):
    print(msg, flush=True)


# ---------------------------------------------------------------- TCK 读取
def load_tck(path):
    """读取 .tck → (points float32 (N,3), offsets, lengths, meta)。"""
    t0 = time.perf_counter()
    tck_file = nib.streamlines.load(path, lazy_load=False)  # 返回 TckFile
    tractogram = tck_file.tractogram
    seq = tractogram.streamlines
    # nibabel 版本兼容：ArraySequence 的 data/offsets/lengths 访问方式不统一
    data = np.asarray(seq.get_data() if hasattr(seq, "get_data") else seq.data)
    offsets = np.asarray(seq.offsets if hasattr(seq, "offsets") else seq._offsets, dtype=np.int64)
    lengths = np.asarray(seq.lengths if hasattr(seq, "lengths") else seq._lengths, dtype=np.int64)

    # 坐标空间：TCK 应为 RAS+ mm（affine_to_rasmm = 单位阵）。非单位阵才变换。
    aff = np.asarray(tractogram.affine_to_rasmm, dtype=np.float64)
    transformed = False
    if not np.allclose(aff, np.eye(4), atol=1e-6):
        data = data @ aff[:3, :3].T + aff[:3, 3]
        transformed = True

    pts = np.ascontiguousarray(data, dtype=np.float32)
    load_s = time.perf_counter() - t0

    meta = {
        "tck": os.path.abspath(path),
        "file_size_mb": round(os.path.getsize(path) / 1e6, 2),
        "n_streamlines_file": int(len(lengths)),
        "n_points_file": int(pts.shape[0]),
        "affine_to_rasmm": aff.reshape(-1).tolist(),
        "affine_applied": transformed,
        "header": {str(k): (v if isinstance(v, (int, float, str)) else str(v))
                   for k, v in dict(getattr(tck_file, "header", {}) or {}).items()},
        "load_s": round(load_s, 3),
    }
    return pts, offsets, lengths, meta


def filter_streamlines(pts, offsets, lengths):
    """剔除异常纤维：点数 < 2、含非有限坐标。返回 (keep_mask, n_short, n_nonfinite)。"""
    short = lengths < 2
    bad_pt = ~np.isfinite(pts).all(axis=1)
    nonfinite = np.zeros_like(short)
    if bad_pt.any():
        # 每条纤维内坏点计数（reduceat 区间含跨界段，跨界段不影响此判断）
        cnt = np.add.reduceat(bad_pt.astype(np.int64), offsets)
        nonfinite = cnt > 0
    keep = ~(short | nonfinite)
    return keep, int(short.sum()), int(nonfinite.sum())


def sample_indices(n, max_streamlines, sample_frac, seed, use_all):
    """随机均匀抽样（可复现）；返回排序后的纤维下标。"""
    if use_all:
        return np.arange(n, dtype=np.int64), 1.0
    if sample_frac is not None:
        k = int(round(n * sample_frac))
        k = min(max(k, 1), n)
    else:
        k = min(max_streamlines, n) if max_streamlines else n
    if k >= n:
        return np.arange(n, dtype=np.int64), 1.0
    rng = np.random.default_rng(seed)
    sel = np.sort(rng.choice(n, size=k, replace=False))
    return sel.astype(np.int64), k / n


def gather_points(pts, offsets, lengths, sel):
    """按选中纤维下标收集点坐标（全向量化）。sel 为空(=全量)时直接切片。"""
    if sel is not None and len(sel) != len(lengths):
        lengths_s = lengths[sel]
        offsets_s = offsets[sel]
    else:
        lengths_s, offsets_s = lengths, offsets
    starts = np.zeros(len(lengths_s), dtype=np.int64)
    if len(lengths_s) > 1:
        np.cumsum(lengths_s[:-1], out=starts[1:])
    if sel is not None and len(sel) != len(lengths):
        total = int(lengths_s.sum())
        pos = np.arange(total, dtype=np.int64) - np.repeat(starts, lengths_s)
        idx = np.repeat(offsets_s, lengths_s) + pos
        pts_s = pts[idx]
    else:
        pts_s = pts
    return pts_s, starts, lengths_s


# ------------------------------------------------------------ RGB 方向着色
def direction_rgb_points(pts, starts, lengths):
    """按局部切线方向给每个点上色（X→R, Y→G, Z→B）。

    - 每段颜色 = |方向向量|（逐段计算，同一条纤维可变色）；
    - 零长度段用同纤维最近有效段颜色填充（避免黑点）；
    - 纤维末点取该纤维末段颜色（避免跨界伪段污染）。
    返回 uint8 (N,3)。
    """
    n_pts = pts.shape[0]
    seg_count = n_pts - 1
    d = np.diff(pts, axis=0)
    seg_len = np.sqrt(np.einsum("ij,ij->i", d, d))
    good = seg_len > 1e-8
    rgb = np.zeros((seg_count, 3), dtype=np.float32)
    np.divide(np.abs(d), seg_len[:, None], out=rgb, where=good[:, None])

    # 跨纤维边界伪段：第 k 条纤维末点引出的段（index = starts[k+1]-1）
    crossing = np.zeros(seg_count, dtype=bool)
    if len(starts) > 1:
        crossing[starts[1:] - 1] = True
    valid = good & ~crossing

    # 坏段（零长度）→ 用同纤维内最近有效段颜色填充（全向量化）
    n_bad = int((~good & ~crossing).sum())
    if n_bad and valid.any():
        j = np.arange(seg_count, dtype=np.int64)
        fid = np.searchsorted(starts[1:] - 1, j, side="right")
        fid = np.where(crossing, -1, fid)
        m = seg_count + 1
        base = (fid + 1) * m
        # 向前找（前缀 max）
        key = np.where(valid, j + base, 0)
        ka = np.maximum.accumulate(key)
        f_idx, f_fid = ka % m, ka // m - 1
        ok_f = (f_fid == fid) & valid[f_idx]
        # 向后找（后缀 min）
        key_r = np.where(valid, j + base, np.iinfo(np.int64).max)
        kb = np.minimum.accumulate(key_r[::-1])[::-1]
        b_idx, b_fid = kb % m, kb // m - 1
        ok_b = (b_fid == fid) & valid[b_idx]
        fill = np.where(ok_f, f_idx, np.where(ok_b, b_idx, 0))
        rgb[~valid] = rgb[fill[~valid]]

    # 段颜色 → 点颜色；末点取本纤维末段颜色
    rgb_pts = np.empty((n_pts, 3), dtype=np.float32)
    rgb_pts[:-1] = rgb
    last_pt = starts + lengths - 1
    rgb_pts[last_pt] = rgb[last_pt - 1]

    # 全退化纤维（所有点重合）→ 黑色；统计供报告
    valid_cnt = np.add.reduceat(valid.astype(np.int64), starts)
    n_degen = int((valid_cnt == 0).sum())

    rgb_u8 = np.clip(rgb_pts * 255.0 + 0.5, 0, 255).astype(np.uint8)
    return rgb_u8, n_bad, n_degen


def build_lines_cellarray(lengths):
    """VTK lines cell array：[n, i0..in-1, n, i0..]（全向量化）。"""
    n_fib = len(lengths)
    starts = np.zeros(n_fib, dtype=np.int64)
    if n_fib > 1:
        np.cumsum(lengths[:-1] + 1, out=starts[1:])
    total = int(starts[-1] + lengths[-1] + 1)
    cell = np.empty(total, dtype=np.int64)
    cell[starts] = lengths
    mask = np.ones(total, dtype=bool)
    mask[starts] = False
    cell[mask] = np.arange(int(lengths.sum()), dtype=np.int64)
    return cell


# ---------------------------------------------------------------- 渲染导出
def set_view(pl, name):
    if name not in VIEW_DIRS:
        raise ValueError(f"未知视角: {name}（可选: {', '.join(VIEW_DIRS)}）")
    spec = VIEW_DIRS[name]
    if spec is None:
        pl.view_isometric()
    else:
        pl.view_vector(spec[0], spec[1])
    pl.reset_camera()


def render_export(pts, starts, lengths, rgb_u8, args, out_dir, prefix, stats):
    import pyvista as pv

    t0 = time.perf_counter()
    cell = build_lines_cellarray(lengths)
    poly = pv.PolyData(pts, lines=cell)
    poly.point_data["rgb"] = rgb_u8
    stats["timings_s"]["polydata"] = round(time.perf_counter() - t0, 3)

    t0 = time.perf_counter()
    off_screen = not args.interactive
    pl = pv.Plotter(off_screen=off_screen,
                    window_size=[args.width, args.height],
                    title=f"Whole-brain tractography: {prefix}")
    try:
        pl.render_window.SetMultiSamples(args.multisamples)  # MSAA
    except Exception:
        pass
    pl.set_background("black")
    pl.add_mesh(poly, scalars="rgb", rgb=True,
                line_width=args.line_width, opacity=args.opacity)
    if args.edl:
        pl.enable_eye_dome_lighting()
    if not args.no_axes:
        pl.show_axes()
    stats["timings_s"]["render_init"] = round(time.perf_counter() - t0, 3)

    views = [v.strip() for v in args.views.split(",") if v.strip()]
    t0 = time.perf_counter()
    pngs = []
    for view in views:
        set_view(pl, view)
        png = os.path.join(out_dir, f"{prefix}_{view}.png")
        img = pl.screenshot(png, window_size=[args.width, args.height],
                            transparent_background=False, return_img=True)
        pngs.append(png)
        log(f"  已导出: {png}")
        # 全黑自检：无头渲染环境（Xvfb/GL）问题最常见
        if img is not None and int(np.max(img)) == 0:
            log("  警告: 该 PNG 全黑！多为无头渲染问题，可试："
                "xvfb-run -a -s \"-screen 0 ${WIDTH}x${HEIGHT}x24\"、"
                "export LIBGL_ALWAYS_SOFTWARE=1、或加 --multisamples 0")
    stats["timings_s"]["screenshot"] = round(time.perf_counter() - t0, 3)

    if args.interactive:
        state = {"axes": not args.no_axes}

        def toggle_axes():
            state["axes"] = not state["axes"]
            if state["axes"]:
                pl.show_axes()
            else:
                pl.hide_axes()

        pl.add_key_event("c", toggle_axes)  # c：坐标轴开关；r：恢复默认视角（内置）
        log("  交互模式：左键旋转 / 滚轮缩放 / 中键平移 / r 恢复视角 / c 开关坐标轴 / q 退出")
        pl.show()
    pl.close()
    return pngs


# ---------------------------------------------------------------- 主流程
def process_one(tck_path, args):
    t_all = time.perf_counter()
    prefix = args.prefix or os.path.splitext(os.path.basename(tck_path))[0]
    out_dir = args.out_dir or os.path.join(os.path.dirname(os.path.abspath(tck_path)), "viz")
    os.makedirs(out_dir, exist_ok=True)

    log(f"== {tck_path}")
    pts, offsets, lengths, stats = load_tck(tck_path)
    stats["timings_s"] = {"load": stats.pop("load_s")}
    log(f"  文件: {stats['n_streamlines_file']} 条纤维 / "
        f"{stats['n_points_file']} 点 / {stats['file_size_mb']} MB / "
        f"加载 {stats['timings_s']['load']} s")

    if len(lengths) == 0:
        raise SystemExit(f"错误: {tck_path} 为空文件（0 条 streamline）")

    t0 = time.perf_counter()
    keep, n_short, n_nonfinite = filter_streamlines(pts, offsets, lengths)
    stats["timings_s"]["filter"] = round(time.perf_counter() - t0, 3)
    stats["n_skipped_short"] = n_short
    stats["n_skipped_nonfinite"] = n_nonfinite
    if not keep.all():
        # 只保留有效纤维（向量化重建）
        sel_keep = np.flatnonzero(keep)
        pts, offsets, lengths = gather_points(pts, offsets, lengths, sel_keep)
        log(f"  过滤异常纤维: 点数<2 = {n_short}, 非有限坐标 = {n_nonfinite}")
    stats["n_streamlines_valid"] = int(len(lengths))
    stats["n_points_valid"] = int(pts.shape[0])

    t0 = time.perf_counter()
    sel, frac = sample_indices(len(lengths), args.max_streamlines,
                               args.sample_frac, args.seed, args.all_streamlines)
    pts, starts, lengths = gather_points(pts, offsets, lengths, sel)
    stats["timings_s"]["sample"] = round(time.perf_counter() - t0, 3)
    stats["sample_frac"] = round(float(frac), 4)
    stats["seed"] = args.seed
    stats["n_streamlines_rendered"] = int(len(lengths))
    stats["n_points_rendered"] = int(pts.shape[0])
    log(f"  渲染: {stats['n_streamlines_rendered']} 条纤维 "
        f"({frac * 100:.1f}%) / {stats['n_points_rendered']} 点")

    t0 = time.perf_counter()
    rgb_u8, n_bad_seg, n_degen_fib = direction_rgb_points(pts, starts, lengths)
    stats["timings_s"]["color"] = round(time.perf_counter() - t0, 3)
    stats["n_zero_length_segments_filled"] = n_bad_seg
    stats["n_degenerate_streamlines"] = n_degen_fib

    stats["bbox_min"] = [round(float(x), 3) for x in pts.min(axis=0)]
    stats["bbox_max"] = [round(float(x), 3) for x in pts.max(axis=0)]
    stats["streamline_len_pts_min"] = int(lengths.min())
    stats["streamline_len_pts_max"] = int(lengths.max())
    stats["streamline_len_pts_mean"] = round(float(lengths.mean()), 1)

    try:
        import pyvista as pv
        import vtk
        stats["pyvista"] = pv.__version__
        stats["vtk"] = vtk.VTK_VERSION
    except ImportError:
        raise SystemExit("缺少 pyvista：pip install pyvista")
    stats["nibabel"] = nib.__version__
    stats["numpy"] = np.__version__

    pngs = render_export(pts, starts, lengths, rgb_u8, args,
                         out_dir, prefix, stats)

    stats["window"] = [args.width, args.height]
    stats["views"] = [v.strip() for v in args.views.split(",") if v.strip()]
    stats["line_width"] = args.line_width
    stats["opacity"] = args.opacity
    stats["png"] = pngs
    stats["timings_s"]["total"] = round(time.perf_counter() - t_all, 3)

    stats_path = os.path.join(out_dir, f"{prefix}_stats.json")
    with open(stats_path, "w", encoding="utf-8") as f:
        json.dump(stats, f, ensure_ascii=False, indent=2)
    log(f"  统计: {stats_path}")
    log(f"  完成（{stats['timings_s']['total']} s）")
    return stats


def parse_args(argv=None):
    p = argparse.ArgumentParser(
        description="全脑 3D 纤维追踪可视化（TCK → RGB 方向着色 → PNG）",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter)
    p.add_argument("tck", nargs="+", help=".tck 文件（可多个）")
    p.add_argument("--out-dir", default=None,
                   help="输出目录（默认 <tck 所在目录>/viz）")
    p.add_argument("--prefix", default=None,
                   help="输出文件名前缀（默认 tck 文件名去扩展名）")
    p.add_argument("--max-streamlines", type=int, default=200000,
                   help="最多渲染的 streamline 数")
    p.add_argument("--sample-frac", type=float, default=None,
                   help="按比例抽样（如 0.25/0.5/0.75），优先于 --max-streamlines")
    p.add_argument("--all", action="store_true", dest="all_streamlines",
                   help="全量渲染（忽略 max-streamlines / sample-frac）")
    p.add_argument("--seed", type=int, default=42, help="抽样随机种子")
    p.add_argument("--width", type=int, default=2400, help="导出 PNG 宽")
    p.add_argument("--height", type=int, default=1800, help="导出 PNG 高")
    p.add_argument("--views", default="iso",
                   help=f"导出视角，逗号分隔：{','.join(VIEW_DIRS)}")
    p.add_argument("--line-width", type=float, default=1.0, help="线宽")
    p.add_argument("--opacity", type=float, default=1.0, help="不透明度 0-1")
    p.add_argument("--interactive", action="store_true",
                   help="交互窗口（旋转/缩放/平移），而非只导出 PNG")
    p.add_argument("--no-axes", action="store_true", help="隐藏坐标轴")
    p.add_argument("--edl", action="store_true",
                   help="Eye-Dome Lighting（立体感更好，大渲染慢）")
    p.add_argument("--multisamples", type=int, default=8,
                   help="MSAA 采样数；无头渲染导出全黑时设为 0")
    args = p.parse_args(argv)
    if args.sample_frac is not None and not (0 < args.sample_frac <= 1):
        p.error("--sample-frac 需在 (0, 1] 内")
    if args.max_streamlines < 1 and not args.all_streamlines:
        p.error("--max-streamlines 需 >= 1")
    return args


def main(argv=None):
    args = parse_args(argv)
    for tck in args.tck:
        if not os.path.isfile(tck):
            raise SystemExit(f"找不到 tck: {tck}")
        process_one(tck, args)
    return 0


if __name__ == "__main__":
    sys.exit(main())
