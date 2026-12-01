# 组会口播提纲（project_4 · 6 个体）

PPT：`project4_group_meeting.pptx`（约 20 页）  
图与备份：`E:/MRI/project_4/_group_meeting/`

## 开场（1 min）
- 本地已汇总 6 只：`00235/00238/00265`（仅 DTI）+ `081026/100308/150222`（T1+DWI+静息态，多时点）。
- 正式目录是 `id/ses-*`；`100308_pre`、`150222_pre` 是旧扁平冗余，汇报以 ses 结构为准。

## Cohort A · 00*（3–4 min）
- 三人 ses-pre：FA/MD、mask、T1 空间对齐、连接组齐。
- 现场指图：FA on b0 / mask / connectome。
- 点出 **00265**：无 `tckinfo`，赋值 streamline 总和明显偏低 → 建议复查追踪。
- 节点数 98–113，跨个体矩阵需先对齐标签。

## Cohort B · 多模态纵向（5–6 min）
- **对齐**：100308/150222 anat Dice ≈0.93；DWI↔T1 Dice 0.83–0.88。
- **头动**：三人各时点 avg motion ≪ 0.1；仅 100308 pre censor≈1.3%。
- **QC 拼图**：T1–NMT、FA/b0/mask、连接组、FC（081026 有现成 FC PNG）。
- **纵向**：头动稳定；结构连接组 streamΣ 随 session 可看趋势（绝对量受 tracks 参数影响）。

## 可比性（必说，1 min）
| 项 | 现状 |
|---|---|
| tracks | 00*/081026=2e6；100308/150222=1e6 |
| nodes | 081026≈163；其余≈96–113 |
| 结论 | 现阶段适合 **QC + 管线完整性**；跨个体统计前先统一参数/atlas |

## 收尾
- 产物齐、QC 总体可过。
- 下一步：统一追踪与 atlas → 00265 复查 → 纵向 FC/连接组差分。
