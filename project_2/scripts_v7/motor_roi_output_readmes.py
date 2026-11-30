"""各 motor_roi_* 输出目录与 figures/ 子目录的 README 文案（中文）。由对应分析脚本在结束时写入。"""
from __future__ import annotations

from pathlib import Path


def _write(path: Path, lines: list[str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def write_motor_roi_long_readmes(out: Path, sessions: list[str]) -> None:
    ses = " ".join(sessions)
    _write(
        out / "README.txt",
        [
            "motor_roi_long — 运动相关 D99 ROI 的静息态 FC 与 DWI SC 纵向",
            "",
            "脚本: scripts_v7/motor_roi_longitudinal.py",
            f"sessions（折线图）: {ses}",
            "",
            "子目录:",
            "  figures/     — 按「锚点 ROI」分的 FC/SC 折线图（见 figures/README.txt）",
            "  group_sessions/ — 13/12 ROI 全矩阵热图拼图（见 group_sessions/README.txt）",
            "",
            "根目录 CSV（边级别，非全矩阵）:",
            "  motor_roi_fc_long.csv   — 锚点↔partner 的 Pearson CC",
            "  motor_roi_sc_long.csv   — 锚点↔partner 的 streamline count 等",
            "  motor_roi_combined_long.csv — FC+SC 合并",
            "  motor_roi_*_wide.csv    — 宽表便于 Excel",
            "  motor_roi_lesion_long.csv — 各 ROI 与病灶重叠（若有）",
            "  summary.txt             — 运行摘要",
            "",
            "锚点 ROI: PrCO, F1, F2, F4, F5, SII",
            "伙伴分组: motor | somatosensory | parietal（VIP/MIP/AIP）",
        ],
    )
    _write(
        out / "figures" / "README.txt",
        [
            "figures/ — 锚点分组的 FC/SC 纵向折线图",
            "",
            "命名: {fc|sc}_vs_{锚点短名}_{motor|sensory|parietal}.png",
            "  例: sc_vs_F1_parietal.png",
            "",
            "这张图是什么:",
            "  固定一个「锚点」ROI（如 F1），只画该锚点与某一类 partner ROI 之间的连接，",
            "  在不同扫描 session 上如何变化。一张图里每条彩色线 = 一个 partner（图例为 VIP、MIP 等）。",
            "",
            "坐标轴:",
            "  X 轴 — 扫描 session（如 s01…s09），按时间/访视顺序排列",
            "  Y 轴 — FC 图: Pearson CC（静息态 .netcc），约 -1~1",
            "         SC 图: streamline count（tck2connectome 纤维条数，整数）",
            "",
            "怎么看:",
            "  · 线往上/往下 = 该边随访视增强或减弱",
            "  · motor/sensory/parietal 三张图把伙伴拆开，避免一张图过于拥挤",
            "  · 虚线方点（若有）表示该边部分 session 缺数据（如 PrCO 节点缺失）",
            "",
            "与 group_sessions 热图的区别:",
            "  折线图 = 单锚点 + 少数几条边 × 多 session",
            "  热图   = 无锚点，13 ROI 两两全矩阵，常只展示 3 个 session",
            "",
            "FC 共 18 张 + SC 共 18 张（6 锚点 × 3 组）。",
            "",
            "空间分布（类似论文 Fig 2A 版式，非 ICA）:",
            "  roi_groups_fig2a_style.png — motor | sensory | parietal 三组 D99 ROI 叠加 CHARM/NMT",
            "  roi_groups_combined_overlay.png — 三组同色叠在同一轴位",
            "  README_roi_brain_maps.txt — 与文献 ICA 网络图的区别说明",
            "  nifti/group_*_mask.nii.gz — 各组 mask 体积",
        ],
    )


def write_motor_roi_long_group_sessions_readmes(
    out: Path,
    sessions: list[str],
    sc_vmax_label: str,
) -> None:
    ses = " ".join(sessions)
    _write(
        out / "README.txt",
        [
            "group_sessions/ — 13（或 12）个 ROI 的 FC/SC 连接矩阵热图",
            "",
            "脚本: scripts_v7/motor_roi_group_fc_sc_sessions.py",
            f"sessions（拼图）: {ses}",
            f"SC 共用色标上限（纤维数）: {sc_vmax_label}",
            "",
            "figures/ 内文件:",
            "  fc_all_rois_sessions.png — 13 ROI，FC，三 session 横排，一条色条",
            "  sc_all_rois_sessions.png — 同上，SC",
            "  fc_all_rois_noPrCO_sessions.png / sc_* — 去掉 PrCO，12×12",
            "",
            "详见 figures/README.txt",
            "边表: matrices_all_rois_long.csv / matrices_all_rois_noPrCO_long.csv",
        ],
    )
    _write(
        out / "figures" / "README.txt",
        [
            "figures/ — 多 session 横排的 ROI×ROI 热图（共用色条）",
            "",
            "每张图:",
            "  左→右三个子图 = 三个 session（如 ses-01 / ses-02 / ses-09）",
            "  右侧一条 colorbar，三个子图共用，便于跨 session 比颜色",
            "",
            "矩阵含义:",
            "  行、列均为 ROI（顺序: motor | sensory | parietal，粗黑线为组界）",
            "  每个格子 = 这一对 ROI 在该 session 的连接强度",
            "",
            "坐标轴 / 色标:",
            "  FC — 颜色 = Pearson CC，固定 -1（蓝）~ +1（红）",
            "  SC — 颜色 = log10(count+1) 映射；色条刻度为 streamline 条数（深=多，浅=少）",
            "       上限取所有拼图 session 的全局最大，避免每张图尺度不一致",
            "",
            "怎么看:",
            "  · 对角线 = 自连接（通常 FC≈1，SC 常较高）",
            "  · 同组块（对角附近方块）= 组内 ROI 之间",
            "  · 非对角块 = 组间连接",
            "  · 三列并排: 同一色标下比较 ses-02 是否整体比 ses-01 更暗/更亮",
            "",
            "noPrCO 版: motor 组仅 F1/F2/F4/F5，用于 PrCO 缺节点或全零 SC 时的对照。",
        ],
    )


def write_motor_roi_long_corr_readmes(
    out: Path,
    subj_name: str,
    sessions: list[str],
    ref_session: str,
    min_sessions: int,
) -> None:
    ses = " ".join(sessions)
    _write(
        out / "README.txt",
        [
            "motor_roi_long_corr — 13 个 ROI 在多种影像指标上的「纵向轨迹共变」",
            "",
            "脚本: scripts_v7/motor_roi_longitudinal_corr.py",
            f"subject: {subj_name}",
            f"sessions: {ses}",
            f"Δ 基线: {ref_session}（delta 版 = 各访视值 − {ref_session}）",
            f"Spearman 相关至少需 {min_sessions} 个有效配对 session",
            "",
            "数据来源（合并）:",
            "  motor_roi_dti/dti_roi_long.csv — FA/MD/RD",
            "  motor_roi_reho/motor_roi_reho_long.csv — ReHo/fALFF/ALFF",
            "",
            "矩阵 CSV:",
            "  corr_spearman_{metric}.csv — 用各 session 原始 nzmean 轨迹",
            "  corr_spearman_delta_{metric}.csv — 用相对基线的变化量轨迹",
            "  group_corr_summary.csv — 组内/组间 ROI 对的平均 Spearman r",
            "",
            "图见 figures/README.txt",
        ],
    )
    _write(
        out / "figures" / "README.txt",
        [
            "figures/ — ROI×ROI Spearman 共变热图与组汇总柱状图",
            "",
            "一、corr_spearman_{fa|md|rd|reho|falff|alff}.png",
            "    corr_spearman_delta_{metric}.png",
            "",
            "  是什么:",
            "    13×13 矩阵。行/列都是 ROI（motor|sensory|parietal 顺序，粗线分组）。",
            "    格子 (i,j) = ROI i 与 ROI j 的「跨 session 轨迹」有多同步。",
            "",
            "  轨迹怎么来:",
            "    raw 版: 每个 ROI 在每个 session 有一个标量（如 FA 的 nzmean），",
            "            7 个点连成序列；两个 ROI 的序列做 Spearman → 一个 r",
            "    delta 版: 序列改为 (值 − 基线 session)，再看两条变化是否同向",
            "",
            "  坐标轴:",
            "    X/Y — ROI 名称（不是 session）",
            "    颜色/格内数字 — Spearman r，约 -1~1（蓝负红正）",
            "",
            "  怎么看:",
            "    · 高正相关 = 两个脑区指标一起升/一起降",
            "    · 与 FC/SC 边矩阵不同：这里不是功能连接，是微结构/自发活动指标共变",
            "",
            "二、group_within_corr_{raw|delta}.png",
            "  每个指标三根柱: motor / sensory / parietal 组「组内」ROI 对的平均 r",
            "  Y 轴 — 平均 Spearman r",
            "  X 轴 — 指标名（FA, MD, …）",
            "",
            "三、group_block_compare_{raw|delta}.png",
            "  每个指标多根柱: 三组组内 + 三组组间（motor-sensory 等）平均 r",
            "  用于比较「组内同步变化」是否强于「组间」",
        ],
    )


def write_motor_roi_dti_readmes(out: Path, n_rois: int, min_voxels: int) -> None:
    _write(
        out / "README.txt",
        [
            "motor_roi_dti — 兴趣 D99 脑区完整分区 DTI（非病灶交集）",
            "",
            "脚本: scripts_v7/motor_roi_dti_longitudinal.py",
            f"ROI 数: {n_rois}（与 motor 分析同套 D99 标签）",
            "mask = D99 标签 ∩ DWI brain mask（整块脑区体素，不是 lesion∩ROI）",
            f"min_voxels={min_voxels}",
            "",
            "CSV:",
            "  dti_roi_long.csv — 长表: session × ROI × FA/MD/RD",
            "  dti_roi_{fa,md,rd}_wide.csv — 宽表",
            "  dti_group_mean_long.csv — 三组算术平均",
            "",
            "图见 figures/README.txt",
        ],
    )
    _write(
        out / "figures" / "README.txt",
        [
            "figures/ — DTI 纵向折线图",
            "",
            "1) dti_{短名}_fa_md_rd.png（每个 ROI 一张，共 13 张）",
            "   是什么: 单个 ROI 在 FA、MD、RD 三个指标上随 session 的变化",
            "   布局: 上中下三行子图，分别 FA / MD / RD",
            "   X 轴 — session（s01, s02, …）",
            "   Y 轴 — 该 ROI mask 内体素的 nzmean（FA 无量纲 0~1；MD/RD 为扩散指标，单位与预处理一致）",
            "   怎么看: 每条线只有一个 ROI；看损伤后 FA 是否降、MD 是否升等",
            "",
            "2) motor_group.png / sensory_group.png / parietal_group.png",
            "   是什么: 该功能组内多个 ROI 在同一指标上的纵向曲线（图例区分 ROI）",
            "   布局: 三行 = FA / MD / RD",
            "   X 轴 — session",
            "   Y 轴 — 各 ROI 的 nzmean",
            "",
            "3) motor_group_mean.png 等（*_group_mean.png）",
            "   是什么: 组内 ROI 在每个 session、每个指标上算术平均后的一条线",
            "   X/Y 同上，线更少，看组整体趋势",
        ],
    )


def write_motor_roi_reho_readmes(out: Path, n_rois: int, min_voxels: int) -> None:
    _write(
        out / "README.txt",
        [
            "motor_roi_reho — 兴趣 D99 脑区 ReHo / fALFF / ALFF（EPI 空间，非病灶交集）",
            "",
            "脚本: scripts_v7/motor_roi_reho_longitudinal.py",
            f"ROI 数: {n_rois}",
            "mask = D99 ROI ∩ 静息态 EPI brain mask",
            f"min_voxels={min_voxels}",
            "",
            "CSV:",
            "  motor_roi_reho_long.csv",
            "  motor_roi_reho_{reho,falff,alff}_wide.csv",
            "  motor_roi_reho_group_mean_long.csv",
            "",
            "图见 figures/README.txt",
        ],
    )
    _write(
        out / "figures" / "README.txt",
        [
            "figures/ — 静息态局部指标纵向折线图",
            "",
            "1) motor_group.png / sensory_group.png / parietal_group.png",
            "   是什么: 组内各 ROI 的 ReHo、fALFF、ALFF 随 session 变化",
            "   布局: 三行子图 = ReHo / fALFF / ALFF",
            "   X 轴 — session（s01…）",
            "   Y 轴 — ROI mask 内 nzmean（ReHo 为局部一致性；fALFF/ALFF 为低频振幅相关指标）",
            "   图例 — 组内不同 ROI 不同颜色",
            "",
            "2) motor_group_mean.png 等",
            "   是什么: 组内 ROI 在每个 session、每个指标上的算术平均一条曲线",
            "   X/Y 含义同上",
            "",
            "怎么看:",
            "  · 与 DTI 图类似，但数据来自 func_pp/rsfc，反映自发活动而非白质微结构",
            "  · 组内多线分散 = 组内异质性；组 mean 线 = 组整体水平",
        ],
    )
