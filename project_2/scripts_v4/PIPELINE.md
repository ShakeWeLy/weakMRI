# scripts_v4 预处理流程总结

**V4 专注 DWI 预处理**（核心：`05_dwi_mrtrix.sh`）。  
正式配方 **V4.2** = **无 eddy** + 收紧 mask；V4.1（eddy）/V4.3 为实验分支。

分工：AW/AP/PP → `scripts_v3`；纤维追踪/连接组 → `scripts_v5`。

## 总览

| 阶段 | 脚本 | 软件 / 镜像 | 主要产物 |
|------|------|-------------|----------|
| （可选）T1 → NMT | `02_animal_warper.sh` | AFNI | `anat_aw/`（正式 AW 在 V3） |
| **DWI（V4.2）** | **`05_dwi_mrtrix.sh`** | MRtrix3 | `dwi_bias`、DTI、FOD |
| DWI↔T1 QC | `06_dwi_qc_aw.sh` | AFNI | `dwi/align_aw/` |

入口：`run_v4_2.sh`（写入 `e:/MRI/project_2_V4.2`）或 `run_one.sh`。  
配置：`_config.sh`（`SESSION_ORIENT_REFIT=RIP`、`MASK_*`；默认 `SKIP_EDDY=1`）。

---

## 1. 解剖：T1 → NMT v2.1（`02_animal_warper.sh`）

相对 demo 的数据侧改动：`deoblique`；可选 `3drefit -orient RIP`；`@animal_warper -align_centers_meth cm`。

| 步骤 | 命令 |
|------|------|
| 去斜切 | `3dWarp -deoblique` |
| 统一朝向 | `3dresample -orient LPI` |
| 本数据朝向校正（可选） | `3drefit -orient RIP` → 再 `3dresample -orient LPI` |
| 配准到 NMT | `@animal_warper`（followers: CHARM、D99、SEG；skullstrip 用 NMT brainmask） |
| QC | `@chauffeur_afni`；Dice：`3dcalc` + `3dBrickStat` |

| 步骤             | orient | obliquity | dims                      |
| :--------------- | :----- | :-------- | :------------------------ |
| 00 base          | LPI    | 2.256°    | 150×160×192               |
| 01 deoblique     | RAI    | 0         | 160×165×197               |
| 02 resample LPI  | LPI    | 0         | 160×165×197               |
| 03 refit RIP→LPI | LPI    | 0         | 160×197×165（轴顺序变了） |

> 原始 LPI（标签不可信）→ deoblique → RAI → resample 成 LPI（仍按错误标签重排）→ `3drefit` 改成正确的 RIP → 再 resample 成真正可用的 LPI
>
> Q:我能不能先 refit RIP→resample LPI 再最后做deoblique? 这样子效果会差一些吗?
> A: 



关键产物：`*_anat_nsu.nii.gz`、`*_warp2std_nsu.nii.gz`、`*_composite_linear_to_template.1D`、`*_shft_WARP.nii.gz`。

---

## 2. 静息态：`afni_proc.py`（`03_afni_proc_rest.sh`）

EPI 与 T1 **同一套** deoblique/RIP（否则 e2a 易失败）。`tshift` 在原生空间完成后再改朝向。

| 步骤 | 命令 |
|------|------|
| 去前若干 TR | `3dTcat ...[${NT_RM}..$]`（默认 `NT_RM=2`） |
| 切片定时 | `3dTshift -tzero 0 -quintic` |
| 朝向 | 同 AW：`3dWarp` / `3dresample` / `3drefit` |
| 预处理管线 | `afni_proc.py`：blocks `align tlrc volreg blur mask scale regress` |

`afni_proc.py` 要点：

- EPI→解剖：`-align_opts_aea -cost lpc+ZZ -giant_move -cmass cmass -partial_coverage`
- 非线性：复用 AW 的 `-tlrc_NL_warped_dsets`
- 运动/异常：`CEN_MOTION=0.1`，`CEN_OUTLIERS=0.02`
- 平滑：`BLUR_SIZE=2.0`；最终体素：`FINAL_DXYZ=1.25`

关键产物：`errts*.HEAD`、`QC_*/index.html`、`out.ss_review.*.txt`。

---

## 3. DWI V4.2（`05_dwi_mrtrix.sh` / `run_v4_2.sh`）

正式配方：**无 eddy + b0 阈值收紧 mask**（`MASK_THR_FRAC=0.50`，`MASK_OPEN_NPASS=3`），再算 DTI / MSMT-CSD。  
实现：本目录 `05_dwi_mrtrix.sh`（默认 `SKIP_EDDY=1`）；写入 `e:/MRI/project_2_V4.2` 用 `run_v4_2.sh`。

| 对照 | 开关 | 含义 |
|------|------|------|
| **V4.2（正式）** | `SKIP_EDDY=1`（默认） | 无 eddy；bias ← `mrdegibbs`；tight mask |
| 旧 V4.1 式 eddy | `SKIP_EDDY=0` | 跑 `dwifslpreproc`；仍可用同一套 tight mask |

依赖：已完成的 AW 目录。

### 3.1 预处理

| 步骤 | 命令 |
|------|------|
| 导入 | `mrconvert` + `-fslgrad` → `dwi_raw.mif` |
| 降噪 | `dwidenoise` → `dwi_denoised.mif`（噪声图 `dwi_noise.mif`） |
| Gibbs | `mrdegibbs` → `dwi_unring.mif` |
| 畸变/涡流 | **V4.2 默认跳过**。仅当 `SKIP_EDDY=0`：`dwifslpreproc`（`-rpe_none` 或有反向 PE 时 `-rpe_pair`）→ `dwi_preproc.mif` |
| 偏置场 | `dwibiascorrect ants`：V4.2 输入 `dwi_unring.mif`；有 eddy 时输入 `dwi_preproc.mif` → `dwi_bias.mif` |

可选 eddy 参数（仅 `SKIP_EDDY=0`）：`DWI_PE_DIR=j`，`DWI_READOUT_TIME≈0.0336 s`，`DWI_EDDY_OPTIONS=" --repol --cnr_maps"`。

### 3.2 Mask 收紧（V4.2 核心）

| 步骤 | 命令 |
|------|------|
| 初 mask | `dwi2mask` → `dwi_mask_raw.mif` |
| mean b0 | `dwiextract -bzero` + `mrmath mean -axis 3` |
| b0 阈值 | `mrstats -output median`；`mrcalc mean_b0 thr -gt` × raw mask |
| 开运算 | `maskfilter erode` → `dilate`（`npass=3`） |
| 最大连通域 | `maskfilter connect -largest` |
| 闭边 | `dilate`/`erode` `npass=2` → `dwi_mask_tight.mif` → 复制为 `dwi_mask.mif` |

目的：去掉颌/颈等低 b0 非脑区，减轻 `FA>1` / `MD<0`（负特征值）污染。

### 3.3 DTI + MSMT-CSD

| 步骤 | 命令 |
|------|------|
| Tensor | `dwi2tensor -mask dwi_mask` |
| 指标 | `tensor2metric` → FA / MD(ADC) / AD / RD / vec |
| 响应函数 | `dwi2response dhollander` |
| FOD | `dwi2fod msmt_csd`（WM/GM/CSF） |
| 强度归一 | `mtnormalise` → `fod_*_norm.mif` |
| 导出/QC | `mrconvert`、`mrstats` → `stats_*.txt`、`metric_qc.txt` |

正式入口：`05_dwi_mrtrix.sh` / `run_v4_2.sh`；批量追踪：`scripts_v5/run_dwi_tck_batch.sh`。

---

## 4. DWI QC 与空间对齐（`06_dwi_qc_aw.sh`）

| 步骤 | 命令 |
|------|------|
| 朝向对齐 EPI/T1 | 同 AP 的 `reorient_vol`（deoblique + RIP） |
| b0 → T1 nsu | `3dAllineate -cost lpc+ZZ -cmass` → `dwi2t1.aff12.1D` |
| FA/MD/mask → T1 | `3dAllineate -1Dmatrix_apply` |
| Dice | DWI mask vs T1 mask：`3dBrickStat` |
| SEG/CHARM → DWI | 逆矩阵 `t12dwi` + NN |
| 组织 ROI 统计 | `3dROIstats`（WM/GM/scGM/CSF、CHARM 脑叶） |
| → NMT | `3dNwarpApply`（复用 AW 的 NLW + AFF） |
| 拼图 QC | `@chauffeur_afni` |

| 图                         | 看什么                                   |
| :------------------------- | :--------------------------------------- |
| `qc_b0_t1_before_al.*.png` | 配准前：朝向对不对（RIP 后应大致同姿态） |
| `qc_b0_on_t1.*.png`        | 配准后：b0 叠在 T1 上，轮廓/脑室是否对齐 |
| `qc_fa_on_t1.*.png`        | FA 高亮是否落在 T1 白质位置              |
| `qc_dwimask_on_t1.*.png`   | DWI mask 是否盖住脑、有没有大块偏出      |



---

## 软件与 Docker

| 用途 | 镜像 / 工具 |
|------|-------------|
| DWI-QC /（可选）AW | `afni/afni_make_build` |
| DWI 全流程 | `mrtrix3/mrtrix3:latest`（内含 FSL `eddy`、ANTs bias） |
| 模板 | NMT v2.1 sym 0.5 mm（`NMT_HOST`） |

封装函数：`docker_afni`、`docker_mrtrix`（见 `_config.sh`）。

纤维追踪 / 连接组见 **`../scripts_v5/`**。

---

## 推荐运行顺序

```bash
# V4.2 DWI（无 eddy + tight → e:/MRI/project_2_V4.2）
SUBJ=sub-XXXX SES=ses-01 bash scripts_v4/run_v4_2.sh

# 纤维追踪（V5）
OUT_HOST=e:/MRI/project_2_V4.2 OUT_ROOT=output_v4.2 \
  SUBJ=sub-XXXX SES=ses-01 bash scripts_v5/07_tractography.sh
```
