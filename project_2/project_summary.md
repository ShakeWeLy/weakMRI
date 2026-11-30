# 项目方法学摘要（论文 Methods）

命令级脚本汇总见 [`scripts_summary.md`](scripts_summary.md)。

**正式管线**

| 模态 | 脚本目录 | 关键步骤 |
|------|----------|----------|
| 解剖 / FC | `scripts_v3` | `02_animal_warper` → `03_afni_proc_rest` → `04_pp_roi` |
| DWI / SC | `scripts_v4` + `scripts_v5` | `05_dwi_mrtrix` → `06_dwi_qc_aw` → `07_tractography` → `09_connectome` |

**模板与 ROI**：NMT v2.1 symmetric（0.5 mm）；CHARM 与 D99 图谱（Jung et al., 2021）。

**待填占位**（定稿前替换）：AFNI / MRtrix3 版本号、TR、静息态时长、主分析 atlas（D99 或 CHARM 层级）。

---

## 2.4 Functional connectivity (FC)

### English

Resting-state fMRI data were preprocessed using AFNI (Cox, 1996; Cox et al., 2017). For each session, the first two volumes were discarded to allow magnetization stabilization. Slice-timing correction was performed using `3dTshift` with quintic spline interpolation and reference slice at the beginning of the acquisition (`-tzero 0`). Functional images were reoriented to match the skull-stripped structural image using a standardized orientation pipeline (deoblique, resampling to LPI, and axis correction as required for macaque data). Preprocessing was carried out with `afni_proc.py` and included: (i) alignment of functional data to the individual skull-stripped T1-weighted anatomical image using local Pearson correlation plus Z-transform (`lpc+ZZ`), with center-of-mass initialization and partial-coverage handling for the limited EPI field of view in macaques; (ii) nonlinear normalization to the NMT v2.1 symmetric template (0.5 mm; Jung et al., 2021) by applying the composite warps from `@animal_warper` registration of the structural image—the same template used for structural connectivity analysis; (iii) volume registration with alignment to the minimum-outlier volume (`MIN_OUTLIER`), EPI-to-anatomical alignment, and warping to template space; (iv) resampling to 1.25 mm isotropic voxels; (v) spatial smoothing with a Gaussian kernel (FWHM = 2.0 mm); (vi) creation of a brain mask from the intersection of EPI and anatomical masks; and (vii) conversion of BOLD signals to percent signal change. Nuisance signals related to head motion were regressed using six rigid-body motion parameters and their temporal derivatives (12 regressors per run). Time points exceeding a framewise displacement threshold of 0.1 mm or an outlier fraction of 0.02 were censored prior to regression. The residual BOLD time series (`errts`) after motion regression were used for subsequent FC analysis. White-matter, cerebrospinal-fluid, and band-pass filtering were not applied in the current pipeline.

ROI-based FC was computed using the CHARM cortical atlas and the D99 atlas in NMT space (Jung et al., 2021). Each atlas was resampled to the grid of the preprocessed residual time series using nearest-neighbor interpolation. For each atlas, pairwise FC was calculated with `3dNetCorr` (`-fish_z`) as the Pearson correlation between the mean BOLD time series of each pair of ROIs across the entire resting-state session. FC represents the temporal correlation of BOLD signals between ROIs measured during resting-state brain activity. An individual FC matrix was generated for each subject and session. The FC matrix is symmetric, with each row and column corresponding to an ROI; each off-diagonal element was Fisher *z*-transformed to improve normality for group-level statistics.

**Key parameters** (`scripts_v3/_config.sh`): `NT_RM=2`, `BLUR_SIZE=2.0`, `FINAL_DXYZ=1.25`, `CEN_MOTION=0.1`, `CEN_OUTLIERS=0.02`.

### 中文

静息态 fMRI 使用 AFNI 预处理（Cox, 1996; Cox et al., 2017）。每个 session 丢弃前 2 个 TR 以稳定磁化。切片定时校正采用 `3dTshift`（quintic 插值，`-tzero 0`）。功能像经 deoblique → LPI →（本数据）RIP 纠正 → LPI 的朝向流程，与 T1 解剖像一致。`afni_proc.py` 流程包括：（i）EPI 配准至个体去颅骨 T1（`lpc+ZZ`，质心初始化，`-partial_coverage` 适应猕猴有限 FOV）；（ii）复用 `@animal_warper` 的非线性变换，将功能像标准化至 NMT v2.1 symmetric 模板（0.5 mm；与 SC 相同模板）；（iii）体积配准（对齐至 `MIN_OUTLIER`，e2a，warp 至模板空间）；（iv）重采样至 1.25 mm 各向同性；（v）高斯平滑 FWHM = 2.0 mm；（vi）EPI 与解剖交集脑掩膜；（vii）百分信号变化归一化。 nuisance 回归包括 6 个刚体运动参数及其时间导数（每 run 12 个回归量）；FD > 0.1 mm 或 outlier 比例 > 0.02 的 time point 在回归前剔除。运动回归后的残差时序（`errts`）用于 FC 分析。**当前管线未做**白质/CSF 信号回归及带通滤波。

ROI 功能连接：将 NMT 空间的 CHARM 与 D99 图谱最近邻重采样至 `errts` 网格，用 `3dNetCorr`（`-fish_z`）计算各 ROI 平均 BOLD 时间序列在整个静息态 session 内的 Pearson 相关。FC 表示静息态下 ROI 间 BOLD 信号的时间相关性。每个被试、每个 session 生成一个对称 FC 矩阵；非对角元素经 Fisher *z* 变换，便于组水平统计。

**关键参数**：见 `scripts_v3/_config.sh`（`NT_RM=2`，`BLUR_SIZE=2.0`，`FINAL_DXYZ=1.25`，`CEN_MOTION=0.1`，`CEN_OUTLIERS=0.02`）。

**脚本**：`scripts_v3/02_animal_warper.sh` → `03_afni_proc_rest.sh` → `04_pp_roi.sh`（详见 `scripts_summary.md` §1.2–1.3）。

---

## 2.3 Structural connectivity (SC)

### English

Diffusion-weighted imaging (DWI) data were preprocessed using MRtrix3 (Tournier et al., 2019). Raw data were converted to MRtrix format and denoised using `dwidenoise`. Gibbs ringing artifacts were reduced with `mrdegibbs`. Intensity inhomogeneity was corrected using `dwibiascorrect` with the ANTs N4 algorithm. Because no reverse phase-encoding acquisition was available for susceptibility distortion correction, eddy-current and head-motion correction via `dwifslpreproc` was not applied in the main pipeline (`SKIP_EDDY=1`). A brain mask was generated with `dwi2mask` and refined by thresholding on the mean *b* = 0 image (50% of mask median), morphological opening, selection of the largest connected component, and mild dilation/erosion to exclude non-brain tissue. DTI metrics (FA, MD, AD, RD) were computed with `dwi2tensor` and `tensor2metric`. Multi-shell multi-tissue constrained spherical deconvolution (MSMT-CSD) was performed using Dhollander three-tissue response estimation (`dwi2response dhollander`), `dwi2fod msmt_csd`, and `mtnormalise` to obtain normalized white-matter FODs.

Structural images were nonlinearly registered to the NMT v2.1 symmetric macaque template using `@animal_warper` in AFNI, with CHARM and D99 propagated into individual T1 space (Jung et al., 2021; Reveley et al., 2017). For SC, the mean *b* = 0 image was reoriented to match T1/resting-state fMRI conventions, then affinely registered to the skull-stripped T1 using AFNI `3dAllineate` (`lpc+ZZ`, center-of-mass). CHARM and/or D99 parcellations in T1 space were warped into subject DWI space via the inverse affine (`t12dwi`) with nearest-neighbor interpolation, then rigidly transformed to native MRtrix diffusion space (`mrregister`). ROIs with fewer than 10 voxels within the brain mask were excluded and remaining labels renumbered sequentially.

Probabilistic tractography was performed in native DWI space using iFOD2 (`tckgen`). Streamlines were seeded in a white-matter mask (FA > 0.2 within the brain mask). One million streamlines were generated per subject and session (`N_SELECT=1000000`), with FOD cutoff 0.05, minimum length 3 mm, and maximum length 150 mm. Structural connectivity was quantified with `tck2connectome` using a radial search assignment radius of 2 mm. The primary SC matrix was the number of streamlines connecting each ROI pair (`connectome_count.csv`); the matrix is symmetric with zero diagonal. Supplementary matrices included summed streamline length, mean edge FA, and mean edge MD. Normalized SC (proportion SC) can be computed by dividing each edge count by the total number of assigned streamlines in the whole-brain connectome. This pipeline did not use SIFT/tcksift2, anatomically constrained tractography (ACT), or dynamic seeding.

**Key parameters** (`scripts_v5`): `N_SELECT=1000000`, `RADIAL_SEARCH=2`, `MIN_VOXELS=10`, `MASK_THR_FRAC=0.50`, `MASK_OPEN_NPASS=3`.

### 中文

DWI 使用 MRtrix3 预处理（Tournier et al., 2019）：`mrconvert` → `dwidenoise` → `mrdegibbs` → `dwibiascorrect ants`（ANTs N4 偏场校正）。主分析管线**默认跳过** eddy/畸变校正（无反向相位编码数据，`SKIP_EDDY=1`）。脑掩膜由 `dwi2mask` 生成，再经 b0 阈值（mask 内 b0 中位数的 50%）、开运算、最大连通域及轻微膨胀/腐蚀收紧，以去除颌/颈等非脑组织。DTI 指标（FA、MD、AD、RD）由 `dwi2tensor` / `tensor2metric` 计算；白质 FOD 采用 MSMT-CSD（Dhollander 三组织响应 + `mtnormalise`）。

T1 经 AFNI `@animal_warper` 非线性配准至 NMT v2.1，CHARM / D99 同步进入个体 T1 空间（与 FC 相同模板与图谱）。SC 分析中，mean b0 经与 EPI/T1 相同的朝向预处理后，仿射配准至去颅骨 T1（`3dAllineate`，`lpc+ZZ`）；图谱自 T1 空间经逆仿射（`t12dwi`，最近邻）warp 至 DWI reor 空间，再经 `mrregister` 刚性变换至 MRtrix 原生 DWI 网格。脑掩膜内体素数 < 10 的 ROI 剔除，其余标签连续重编号。

纤维追踪在个体 native DWI 空间进行：iFOD2（`tckgen`），种子为 FA > 0.2 的白质掩膜，每被试每 session 生成 **100 万**条 streamlines（cutoff 0.05，长度 3–150 mm）。`tck2connectome`（径向搜索半径 2 mm）计算 ROI 间纤维条数矩阵（`connectome_count.csv`）；矩阵对称、对角为零。另可导出长度加权、边平均 FA/MD 矩阵。比例 SC 可将各边纤维数除以全脑 assigned streamlines 总数。**未使用** SIFT/tcksift2、ACT 约束追踪或 dynamic seeding。

**关键参数**：`N_SELECT=1000000`，`RADIAL_SEARCH=2`，`MIN_VOXELS=10`（`scripts_v5/09_connectome.sh`）；mask 收紧见 `scripts_v4`/`scripts_v5/05_dwi_mrtrix.sh`（`MASK_THR_FRAC=0.50`，`MASK_OPEN_NPASS=3`）。

**脚本**：`scripts_v4/05_dwi_mrtrix.sh`（或 `scripts_v5/05`）→ `scripts_v5/06_dwi_qc_aw.sh` → `07_tractography.sh` → `09_connectome.sh`（详见 `scripts_summary.md` §2.1–2.3、§3.3）。

---

## FC 与 SC 的一致性

| 项目 | FC | SC |
|------|----|----|
| 标准模板 | NMT v2.1 symmetric | 同左 |
| ROI 图谱 | CHARM、D99（NMT 空间） | 同左（warp 至个体 DWI 空间） |
| 分析空间 | NMT 标准空间 `errts` | 个体 native DWI 空间（追踪 + connectome） |
| 矩阵元素 | Fisher *z* 变换的 Pearson 相关 | 纤维条数（及可选长度/FA/MD） |

---

## 3.2 病灶相关子网络纵向变化（对标文献 §3.2，scripts_v7）

**English (Results outline):** For macaque sub-092390, we examined longitudinal changes in a priori D99 subnetwork connectivity (PrCO, **F1/M1 (area 4), F2, F4, F5**, SII, insular subregions) across sessions following focal lesion, analogous to age-related RSN analyses in Ouchi et al. Functional connectivity (Pearson CC from `3dNetCorr`) was computed for PrCO-related edges at all sessions. Structural connectivity streamline counts and **proportional SC** (edge count divided by total assigned streamlines in the whole-brain connectome) were derived from `tck2connectome`. Lesion overlap with PrCO (mm³) was obtained from registered lesion masks. Analyses were descriptive and longitudinal (single subject, multiple sessions); statistical correlation with age was not applicable.

**中文：** 以 **PrCO + 运动皮层（F1/M1、F2、F4、F5）** 为先验 D99 子网络，替代 ICA 的 DMN/SMN/SN；以 **session 纵向** 替代跨被试年龄。FC 在各 session 均可算；**比例 SC** = 该边纤维数 / 全脑 `streamline_assignments_sum`。病灶重叠来自 `lesion_nmt/lesion_d99_overlap.csv`。

**脚本与输出：**

```bash
bash scripts_v7/run_sub092390.sh
```

| 目录 | 内容 |
|------|------|
| `prco_subnetwork_long/` | `sc_prco_proportion_*.csv`、`prco_subnetwork_longitudinal.png`（FC / SC / SC% / 病灶） |
| `connectome_multises/` | 全 D99 矩阵 session 相似性 |
| `prco_edge_compare/` | PrCO 边明细（v6 `compare_prco_edges.py`） |
| `motor_roi_long/` | **F1/M1、F2、F4、F5 + PrCO** FC/SC 纵向 + 病灶（`motor_roi_longitudinal.py`） |

**sub-092390 运动区结果摘要（ses-01→09）：** F1/F2/F4/F5 在 DWI connectome **7 个 session 均存在**；PrCO SC 仅 ses-04。病灶仅累及 PrCO（峰值 ~68 mm³ @ ses-06）与 F5（峰值 ~25 mm³ @ ses-05），F1/F2/F4 无重叠。FC：PrCO–F5 ses-01 CC≈0.48 → ses-05 ≈0.07 → ses-09 ≈0.44；F1–SII 由负相关转为弱正相关（Δ≈+0.15）。

**数据注意：** DWI connectome 中 PrCO 节点常因 `MIN_VOXELS` 仅在部分 session 存在（如 sub-092390 的 SC 仅 ses-04 含 PrCO）；FC 仍可用全 D99 parcellation。论文中 SC 比例需注明该限制，或降低 `MIN_VOXELS` 后重跑 `09_connectome`。

---

## 与常见文献流程的差异（如实报告）

| 项目 | 本管线 | 常见猕猴 SC/FC 文献（如 CONN + SIFT/ACT） |
|------|--------|---------------------------------------------|
| FC 软件 | AFNI `afni_proc` + `3dNetCorr` | SPM + CONN |
| FC  nuisance | 仅运动（6+6） | 运动 + WM + CSF + 带通 |
| SC 去颅骨 | MRtrix `dwi2mask` + tight mask | FSL BET |
| SC 畸变校正 | 默认无 eddy | topup + eddy |
| SC 追踪 | iFOD2 + 静态 WM 种子（FA>0.2） | SIFT + ACT + dynamic seed |
| SC 纤维数 | 100 万 | 常报道 1 亿（需与计算资源一致） |

---

## 建议参考文献

- Cox RW (1996). AFNI. *Comput Biomed Res*.
- Cox RW et al. (2017). FMRI clustering and false-positive rates. *PNAS*.
- Jung B et al. (2021). Macaque FMRI pipeline and hierarchical atlas. *NeuroImage* — NMT v2.1, CHARM, `@animal_warper`.
- Reveley C et al. (2017). CHARM. *NeuroImage*.
- Seidlitz J et al. (2018). NMT. *NeuroImage*.
- Tournier JD et al. (2019). MRtrix3. *NeuroImage*.
