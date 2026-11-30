"""D99 运动皮层兴趣区（PrCO + M1/F2/F4/F5）共用定义。

绘图：以锚点 ROI 为中心，按 partner 类别分图：
  fc_vs_F1_motor.png    — 运动/前运动 ↔ F1
  fc_vs_F1_sensory.png  — 体感/躯体感觉 ↔ F1
  fc_vs_F1_parietal.png — 顶叶/顶内沟 VIP/MIP/AIP ↔ F1
"""
from __future__ import annotations

MOTOR_ROI_IDS: dict[int, str] = {
    61: "F1_(4)",
    108: "PrCO",
    129: "F5_(6Va/6Vb)",
    146: "F4",
    153: "F2_(6DR/6DC)",
    63: "SII",
}

# 完整 D99 分区 DTI（FA/MD/RD），不含病灶交集
DTI_ROI_IDS: dict[int, str] = {
    **MOTOR_ROI_IDS,
    43: "5_(PE)",
    77: "5_(PEc)",
    134: "5_(PEa)",
    91: "7b_(PFG/PF)",
    30: "VIP",
    89: "MIP",
    111: "AIP",
}

DTI_METRICS = ["FA", "MD", "RD"]
DTI_METRIC_COLORS = {
    "FA": (31, 119, 180),
    "MD": (148, 103, 189),
    "RD": (140, 86, 75),
}

MOTOR_ROIS = ["PrCO", "F1_(4)", "F2_(6DR/6DC)", "F4", "F5_(6Va/6Vb)"]
ANCHOR_ROIS = ["PrCO", "F1_(4)", "F2_(6DR/6DC)", "F4", "F5_(6Va/6Vb)", "SII"]

# 1. 运动 / 前运动
# 2. 体感 / 躯体感觉（含 area 5 PE* 与 7b PF/PFG）
SENSORY_ROIS = [
    "SII",
    "5_(PE)",
    "5_(PEc)",
    "5_(PEa)",
    "7b_(PFG/PF)",  # D99 合并标签：area 7b，PF + PFG
]

SHORT = {
    "F1_(4)": "F1",
    "F2_(6DR/6DC)": "F2",
    "F4": "F4",
    "F5_(6Va/6Vb)": "F5",
    "PrCO": "PrCO",
    "SII": "SII",
    "5_(PE)": "PE",
    "5_(PEc)": "PEc",
    "5_(PEa)": "PEa",
    "7b_(PFG/PF)": "PF/PFG",
    "VIP": "VIP",
    "MIP": "MIP",
    "AIP": "AIP",
}

# 3. 顶叶 / 顶内沟
PARIETAL_ROIS = ["VIP", "MIP", "AIP"]

GROUP_TITLES = {
    "motor": "motor / premotor partners",
    "sensory": "somatosensory partners",
    "parietal": "parietal / intraparietal partners",
}

# 图例顺序 motor → sensory → parietal
PARTNER_GROUPS: list[tuple[str, list[str]]] = [
    ("motor", MOTOR_ROIS),
    ("sensory", SENSORY_ROIS),
    ("parietal", PARIETAL_ROIS),
]

PAIR_PALETTE: list[tuple[int, int, int]] = [
    (31, 119, 180), (214, 39, 40), (44, 160, 44), (148, 103, 189), (255, 127, 14),
    (23, 190, 207), (188, 189, 34), (227, 119, 194), (127, 127, 127), (188, 127, 12),
    (57, 59, 121), (82, 84, 163), (107, 110, 207), (156, 158, 222), (99, 121, 57),
    (140, 162, 82), (181, 207, 107), (206, 219, 156), (152, 78, 163), (175, 122, 197),
]

# 分组出图专用：组内高对比色（避免全局 palette 尾部全是蓝系）
GROUP_PALETTES: dict[str, list[tuple[int, int, int]]] = {
    "motor": [
        (31, 119, 180),   # PrCO blue
        (214, 39, 40),    # F1 red
        (44, 160, 44),    # F2 green
        (255, 127, 14),   # F4 orange
        (148, 103, 189),  # F5 purple
    ],
    "sensory": [
        (214, 39, 40),    # SII red
        (44, 160, 44),    # PE green
        (255, 127, 14),   # PEc orange
        (148, 103, 189),  # PEa purple
        (23, 190, 207),   # PF/PFG cyan
    ],
    "parietal": [
        (214, 39, 40),    # VIP red
        (44, 160, 44),    # MIP green
        (255, 127, 14),   # AIP orange
    ],
}

REF_ROI = "SII"
MOTOR_TO_SII = [(m, REF_ROI) for m in MOTOR_ROIS]
COMPARISON_ROIS = SENSORY_ROIS + PARIETAL_ROIS


def all_roi_names() -> list[str]:
    out: list[str] = []
    for _, rois in PARTNER_GROUPS:
        for r in rois:
            if r not in out:
                out.append(r)
    return out


DTI_ROIS = all_roi_names()

# ReHo / fALFF / ALFF（与 DTI 相同 13 ROI，EPI 空间完整分区）
REST_ROI_IDS = DTI_ROI_IDS
REST_ROIS = DTI_ROIS
REST_METRICS = ["ReHo", "fALFF", "ALFF"]
REST_METRIC_FILES = {"ReHo": "reho.nii.gz", "fALFF": "falff.nii.gz", "ALFF": "alff.nii.gz"}
REST_GROUP_TITLES = {
    "motor": "motor / premotor",
    "sensory": "somatosensory",
    "parietal": "parietal / intraparietal",
}


def partners_for_anchor(anchor: str, group: str | None = None) -> list[str]:
    out: list[str] = []
    for gname, rois in PARTNER_GROUPS:
        if group is not None and gname != group:
            continue
        for r in rois:
            if r != anchor and r not in out:
                out.append(r)
    return out


def anchor_pairs(anchor: str, group: str | None = None) -> list[tuple[str, str]]:
    return [(p, anchor) for p in partners_for_anchor(anchor, group)]


def all_extract_pairs() -> list[tuple[str, str]]:
    pairs: list[tuple[str, str]] = []
    seen: set[tuple[str, str]] = set()
    for anchor in ANCHOR_ROIS:
        for p in anchor_pairs(anchor):
            if p not in seen:
                seen.add(p)
                pairs.append(p)
    return pairs


def partner_color(partner: str) -> tuple[int, int, int]:
    names = all_roi_names()
    idx = names.index(partner) if partner in names else abs(hash(partner)) % len(PAIR_PALETTE)
    return PAIR_PALETTE[idx % len(PAIR_PALETTE)]


def group_roi_color(group: str, roi: str) -> tuple[int, int, int]:
    """组内 ROI 颜色：按组内顺序取 GROUP_PALETTES，保证同组曲线易区分。"""
    palette = GROUP_PALETTES.get(group)
    if palette:
        rois = dict(PARTNER_GROUPS).get(group, [])
        if roi in rois:
            return palette[rois.index(roi) % len(palette)]
    return partner_color(roi)


def build_figure_groups() -> dict[str, dict]:
    groups: dict[str, dict] = {}
    for anchor in ANCHOR_ROIS:
        short = SHORT[anchor]
        for gname, _ in PARTNER_GROUPS:
            pairs = anchor_pairs(anchor, gname)
            if not pairs:
                continue
            base = f"{gname[0].upper()}{gname[1:3]}"  # Motor / Sen - use full gname
            for metric, ext, ylabel, vkey in (
                ("fc", "fc", "Pearson CC", "cc"),
                ("sc", "sc", "streamline count", "count"),
            ):
                fname = f"{metric}_vs_{short}_{gname}.png"
                groups[fname] = {
                    "title": f"{metric.upper()} with {short} — {GROUP_TITLES[gname]}",
                    "ylabel": ylabel,
                    "metric": ext,
                    "value_key": vkey,
                    "anchor": anchor,
                    "partner_group": gname,
                    "pairs": pairs,
                }
    return groups


FIGURE_GROUPS = build_figure_groups()


def pair_key(a: str, b: str) -> str:
    return f"{a}<->{b}"


def short_pair(pair: str) -> str:
    if "<->" not in pair:
        return pair
    a, b = pair.split("<->", 1)
    return f"{SHORT.get(a, a)}-{SHORT.get(b, b)}"


def partner_label(partner: str, anchor: str) -> str:
    return SHORT.get(partner, partner)
