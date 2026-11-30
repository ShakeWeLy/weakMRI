# scripts_v5

**专注：纤维束追踪（与连接组）。**

默认 `tckgen`：**100 万** 条（`N_SELECT=1000000`）。

- AW / AP / PP → `scripts_v3`
- DWI 正式预处理 → `scripts_v4`（`05_dwi_mrtrix.sh` / `run_v4_2.sh`）

本目录仍保留 `05`/`06` 便于在同一输出目录补跑 DWI 后再追踪；正式 DWI 配方以 V4 为准。

## 文件

| 脚本 | 作用 |
|------|------|
| **`07_tractography.sh`** | **主流程**：iFOD2 追踪 + TDI + `tracks_view.tck` |
| `09_connectome.sh` | 结构性连接组 |
| `09_connectome_renumber.py` | 节点重编号 + ROI 体素审计 |
| `09_connectome_roi_audit.py` | 跨 session 诊断 PrCO 等 ROI 丢失阶段 |
| `09_connectome_roi_audit.sh` | 批量审计 wrapper |
| `09_connectome_preview_nodes.sh` | 仅重建节点（步骤 1–3），快速验证修复 |
| `qc_connectome.py` | 连接组 QC 图 |
| `05_dwi_mrtrix.sh` | 可选：本目录补跑 DWI（= V4.2 配方） |
| `06_dwi_qc_aw.sh` | 可选：DWI↔T1 QC（需已有 `anat_aw`） |
| `run_one.sh` | DWI（可跳）→ QC → 追踪 → 连接组 |
| `run_dwi_tck_batch.sh` | 多 session 批量 DWI+追踪 |

已迁出：`02_animal_warper` / `03_afni_proc` / `04_pp_roi` / `02_ablation` → **V3**。

## 运行

```bash
# 仅追踪（已有 fod_wm_norm.mif）
SUBJ=sub-16093 SES=ses-01 bash scripts_v5/07_tractography.sh

# DWI + 追踪（跳过连接组）
SKIP_CONNECTOME=1 SUBJ=sub-092390 SES=ses-01 bash scripts_v5/run_one.sh

# 批量
SUBJ=sub-092390 bash scripts_v5/run_dwi_tck_batch.sh
```

默认输出：`e:/MRI/project_2_v5`。若用 V4.2 产物：

```bash
OUT_HOST=e:/MRI/project_2_V4.2 OUT_ROOT=output_v4.2 \
  SUBJ=... SES=... bash scripts_v5/07_tractography.sh
```

## Connectome：PrCO 等小 ROI 丢失

**原因**（已由 `09_connectome_roi_audit.py` 验证）：

1. **legacy 流程**：reor 空间先乘 `dwi_mask_reor` 再 `mrtransform`，小 ROI 在变换中大量丢失  
2. **dwi_mask 裁剪**：即使 `NODE_MASK_MODE=final` 保留 73 vox，严格 `dwi_mask` 仍可能把 PrCO 全部裁掉（PrCO 在 mask 外缘）  
3. **align_aw 的 1529 vox** 在 NMT QC 空间，与 connectome reor 网格不可直接对比（reor 中 PrCO 约 65–151 vox）

**修复（默认已写入 `09_connectome.sh`）**：

- `NODE_MASK_MODE=final` — 先变换，再 mask  
- `PROTECT_ROI_LABELS=108` + `MIN_VOXELS_PROTECT=1`  
- `PROTECT_USE_UNMASKED=1` — PrCO 被 mask 裁空时，从 `nodes_dwi_unmasked` 恢复体素  

```bash
# 审计现状
OUT_HOST=e:/MRI/project_2_v6 SUBJ=sub-092390 bash scripts_v5/09_connectome_roi_audit.sh

# 单 session 快速重建节点（约 1–2 分钟）
OUT_HOST=e:/MRI/project_2_v6 SUBJ=sub-092390 SES=ses-01 \
  bash scripts_v5/09_connectome_preview_nodes.sh

# 批量 7 session
OUT_HOST=e:/MRI/project_2_v6 SUBJ=sub-092390 \
  bash scripts_v5/09_connectome_batch_nodes.sh

# 确认 roi_voxel_audit.tsv 后，完整重连（含 tck2connectome，较慢）
OUT_HOST=e:/MRI/project_2_v6 OUT_ROOT=work AW_REL=../sub-092390/ses-01/anat_aw \
  DWI_REL=../sub-092390/ses-01/dwi SUBJ=sub-092390 SES=ses-01 \
  SKIP_TCK2CONNECTOME=0 bash scripts_v5/09_connectome.sh
```

可选：`NODE_MASK_DILATE=1` 对节点赋 mask 膨胀 1 层（不恢复 unmasked 时尝试）。
