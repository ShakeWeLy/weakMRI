# project_1：猕猴 MRI 分析说明

## 数据概况

- **被试**：`sub-1908021`（猕猴，协议 Stroke_MCK）
- **扫描仪**：联影 uMR 790，3T
- **BIDS 路径**：`data/sub-1908021/ses-01/`

| 模态 | 文件 | 尺寸 / 参数 |
|------|------|-------------|
| T1w | `anat/*_T1w.nii.gz` | 0.5 mm 各向同性 |
| T2w | `anat/*_T2w.nii.gz` | 结构像 |
| SWI | `anat/*_swi.nii.gz` | mag / phase / imag |
| 静息态 BOLD | `func/*_task-rest_bold.nii.gz` | 64×64×54×**300**，TR=2 s，1.5 mm |
| 反向相位 fmap | `fmap/*_dir-PA_bold.nii.gz` | 10 帧，用于畸变参考 |
| DTI | `dwi/*_acq-DTI100_dwi.nii.gz` | 96×96×86×**100**，b≈0/1500/3000 |

另有 `acq-microV_b0` / `b1000` 微结构相关序列（本流水线主分析用 DTI100）。

## BIDS 与 3D Slicer

- 数据已按 BIDS 命名；本项目把 `ses-01` 归入 `sub-1908021/`，并补充了 `dataset_description.json`。
- **3D Slicer**（https://www.slicer.org）：可直接打开 `.nii.gz` 查看 T1/T2/FA/MD；纤维追踪 `.tck` 需配合 MRtrix `mrview` 或相关扩展。

## 猕猴标准图谱（AFNI）

官方文档：https://afni.nimh.nih.gov/pub/dist/doc/htmldoc/nonhuman/macaque_tempatl/main_toc.html

| 资源 | 说明 | 安装 |
|------|------|------|
| **NMT v2** | NIMH 猕猴组模板（推荐配准目标） | `@Install_NMT -nmt_ver 2.0 -sym sym` |
| **CHARM** | 分层皮层图谱（随 NMT） | 含在 NMT 包内 |
| **D99 v2** | Saleem 皮层+皮层下图谱 | `@Install_D99_macaque` |

文献：Jung et al. 2021 NeuroImage；Seidlitz et al. 2018 NeuroImage。

## 分析流水线（Docker）

环境与学习目录一致：

- AFNI：`afni/afni_make_build`
- MRtrix3：`mrtrix3/mrtrix3:latest`

**结果摘要见 [ANALYSIS_RESULTS.md](ANALYSIS_RESULTS.md)。**

```bash
cd F:/MRI/project_1

# 已跑通：个体空间静息态 + DTI + 追踪
bash scripts/04b_afni_proc_rest_native.sh
bash scripts/06_dwi_mrtrix.sh
bash scripts/07_tractography.sh

# 图谱下载完成后：NMT 标准空间分析
bash scripts/02_download_atlas.sh
bash scripts/03_animal_warper.sh      # ~20–40 min
bash scripts/04_afni_proc_rest.sh
bash scripts/05_rest_seedcorr.sh
```

### 静息态要点

1. `@animal_warper`：去颅骨 + 非线性配准到 NMT，并把 CHARM/D99 映射到个体空间  
2. `afni_proc.py`：despike → tshift → align → tlrc（复用 AW warp）→ volreg → blur(2 mm) → regress（运动+导数，censor 0.2）  
3. 输出残差 `errts` 可做种子相关 / ROI 相关矩阵（`3dNetCorr` + CHARM）

### DTI 要点

本数据 **无 DWI 反向相位**，故跳过 `dwifslpreproc`（topup/eddy），流程为：

`denoise → degibbs → biascorrect → mask → tensor(FA/MD/AD/RD) → MSMT-CSD`

## 输出目录

```
derivatives/
  anat_aw/          # @animal_warper
  func_rest/        # afni_proc + 种子相关
  dwi/              # FA/MD/FOD 等
atlas/NMT_v2.0_sym/
qc/
```

## 注意

- UIH 的 JSON 中部分字段（如 `TotalReadoutTime`、BOLD `EchoTime`）单位可能异常，畸变校正参数需人工核对后再启用 topup。
- 单被试演示流水线；组分析需多样本与统一模板空间。
- 运动 censor、平滑核、种子坐标应按研究设计调整。
