# project_3/scripts

ADNI SMC vs NC（DFSC）相关脚本。默认在项目根目录 `F:/MRI/project_3` 下执行。

## 目录结构

```
scripts/
├── inventory/    数据盘点与缺口清单
├── convert/      DICOM → NIfTI
├── preproc/      fMRI / DTI 预处理与批量调度
├── connectome/   SC/FC 整理与训练 npz
├── analysis/     消融结果汇总与作图
├── viz/          AFNI 查看与 ROI 可视化
└── output/       可视化结果摘录（见 output/README.md）
```

推荐流水线顺序：`inventory` → `convert` → `preproc` → `connectome` →（训练在 weakModelZoo）→ `analysis` / `viz`。

---

## inventory/ — 数据盘点

| 脚本 | 作用 |
|---|---|
| `build_data_inventory.py` | 只读扫描 ADNI/ADNI2/ADNI3，合并 CSV，写 `qc/data_inventory/` |
| `build_data_gap_list.py` | 生成缺口清单 `data_gap_list.csv` / `data_gap_summary.md` |

```bash
python scripts/inventory/build_data_inventory.py
python scripts/inventory/build_data_gap_list.py
```

---

## convert/ — DICOM 转换

| 脚本 | 作用 |
|---|---|
| `andi41_select_convert.py` | 选 fMRI（优先 MB、最新访视）→ dcm2niix → `nifti/*/func/`，写 fMRI manifest |
| `andi41_dti_convert.py` | 选原始 DTI（排除 FA/ADC）→ dcm2niix → `nifti/*/dwi/`，写 DTI manifest |

```bash
python scripts/convert/andi41_select_convert.py --root data/ADNI3/NC
python scripts/convert/andi41_dti_convert.py --root data/ADNI3/NC
# 可追加被试 ID：002_S_0413 ...
```

清单输出：`preproc_results/andi41_fmri_manifest.csv`、`andi41_dti_manifest.csv`。

---

## preproc/ — 预处理

| 脚本 | 作用 |
|---|---|
| `fmri_preproc_afni.sh` | 单人 fMRI（AFNI Docker）：去前 10 体积、STC、头动、EPI→MNI、带通、AAL116 时序 |
| `dti_connectome_mrtrix.sh` | 单人 DTI（MRtrix3+AFNI）：去噪、FOD、追踪、AAL 连接组 |
| `run_andi41_preproc.sh` / `.py` | 按 fMRI manifest 批量调用 AFNI 预处理 |
| `run_andi41_dti_connectome.py` | 按 DTI manifest 批量调用连接组，并写 SC npy/QC 图 |
| `extract_summary.py` | 汇总预处理结果与头动 QC |

```bash
bash scripts/preproc/fmri_preproc_afni.sh sub-003S5130 3.0 0
bash scripts/preproc/dti_connectome_mrtrix.sh sub-003S5130 1000000
bash scripts/preproc/run_andi41_preproc.sh
python scripts/preproc/run_andi41_preproc.py
python scripts/preproc/run_andi41_dti_connectome.py
python scripts/preproc/extract_summary.py
```

输出：`preproc/sub-*/roi_aal116_ts.1D`、`preproc_dti/sub-*/`、`connectome/*_SC_streamcount.*`。

---

## connectome/ — 连接组与训练集

| 脚本 | 作用 |
|---|---|
| `compute_fc_aal.py` | 由 AAL 时序算 Pearson FC + Fisher-z |
| `finalize_connectome.py` | SC csv→npy，并算 FC |
| `build_andi41_train_npz.py` | 组装 DFSC 训练 npz（SC + T=6 段 FC） |
| `qc_connectome.py` | 连接组 QC |

```bash
python scripts/connectome/finalize_connectome.py sub-009S4612 ...
python scripts/connectome/compute_fc_aal.py
python scripts/connectome/build_andi41_train_npz.py --T 6
python scripts/connectome/qc_connectome.py
```

输出：`connectome/andi41_dfsc_train.npz`（并复制到 weakModelZoo）。

---

## analysis/ — 分析与检验

| 脚本 | 作用 |
|---|---|
| `plot_ablation_results.py` | 汇总消融日志并画柱状图 |

```bash
python scripts/analysis/plot_ablation_results.py
```

消融图输出：`qc/ablation/ablation_bar.png`、`ablation_summary.csv`。

---

## viz/ — 可视化

| 脚本 | 作用 |
|---|---|
| `view_mean_epi_mask.sh` | AFNI 打开平均 EPI + 脑掩膜（需 XLaunch） |
| `qc_visualize.py` | 预处理 QC 图 |
| `viz_dfsc_subject_rois.py` | 从 DFSC SE 门控提取个体判别 ROI |
| `plot_fig3_style_rois.py` | Fig.3 风格脑表面 + ROI |

```bash
bash scripts/viz/view_mean_epi_mask.sh sub-003S5130
python scripts/viz/qc_visualize.py sub-003S5130
python scripts/viz/viz_dfsc_subject_rois.py --subject sub-002S5230
# conda activate bnv
python scripts/viz/plot_fig3_style_rois.py --subject-dir f:/MRI/project_3/fsc_analysis/outputs/roi_activation/sub-002S5230
```

---

## 相关文档

- `MRI处理流程报告.md`：从 DICOM 到 npz 的步骤与取舍
- `问题与结果报告.md`：训练结果、协议混杂与消融结论
- `qc/data_inventory/`：被试与缺口明细
