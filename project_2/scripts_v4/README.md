# scripts_v4

**专注：DWI 预处理（核心脚本 `05_dwi_mrtrix.sh`）。**

正式配方 **V4.2** = **无 eddy** + **tight mask**（`MASK_THR_FRAC=0.50`，`MASK_OPEN_NPASS=3`）→ DTI + MSMT-CSD FOD。

- 解剖 / 静息 / PP → `scripts_v3`
- 纤维追踪 / 连接组 → `scripts_v5`

## 文件

| 脚本 | 作用 |
|------|------|
| **`05_dwi_mrtrix.sh`** | **主流程**：denoise → degibbs →（可选 eddy）→ bias → tight mask → tensor / FOD |
| `06_dwi_qc_aw.sh` | b0/FA/MD → T1（依赖已有 `anat_aw`） |
| `run_v4_2.sh` | 正式 V4.2 入口（写入 `e:/MRI/project_2_V4.2`） |
| `run_one.sh` | 本目录 DWI + QC（默认不跑 AP） |
| `02_animal_warper.sh` | 可选：本目录缺 AW 时补跑（正式 AW 在 V3） |
| `03_afni_proc_rest.sh` | 保留；`run_one` 默认 `SKIP_AP=1` |
| `run_dwi_v4_v41_preproc_viz.sh` 等 | 对比 / 实验分支 |

已删除：`07_tractography.sh`、`09_connectome.sh`（改用 V5）。

细节与命令表见 `PIPELINE.md`。

## 运行

```bash
# 正式 V4.2（推荐）
SUBJ=sub-16093 SES=ses-01 bash scripts_v4/run_v4_2.sh

# 或写到默认 output_v4
SUBJ=sub-16093 SES=ses-01 bash scripts_v4/run_one.sh

# 需要 eddy 时
SKIP_EDDY=0 SUBJ=... SES=... bash scripts_v4/05_dwi_mrtrix.sh
```

## 下一步

```bash
# 纤维追踪（默认 100 万条）
SUBJ=... SES=... OUT_HOST=e:/MRI/project_2_V4.2 OUT_ROOT=output_v4.2 \
  bash scripts_v5/07_tractography.sh
```
