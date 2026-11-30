# project_1 分析结果摘要

被试：`sub-1908021`（猕猴） | 环境：Docker `afni/afni_make_build` + `mrtrix3/mrtrix3`  
日期：2026-08-03

---

## 1. 数据与 BIDS

已整理为：

```
data/sub-1908021/ses-01/{anat,func,fmap,dwi}/
data/dataset_description.json
```


| 模态        | 关键参数                                          |
| --------- | --------------------------------------------- |
| T1w / T2w | 0.5 mm 各向同性，150×160×192                       |
| 静息态 BOLD  | 64×64×54×**300**，TR=**2 s**，1.5 mm，采集约 10 min |
| fmap (PA) | 同分辨率，10 帧                                     |
| DTI100    | 96×96×86×**100**，b≈0 / 1500 / 3000，1×1×1.2 mm |


机构协议名含 `Stroke_MCK`，符合猕猴卒中相关采集。

---

## 2. 猕猴标准图谱（AFNI）

官方入口：  
[https://afni.nimh.nih.gov/pub/dist/doc/htmldoc/nonhuman/macaque_tempatl/main_toc.html](https://afni.nimh.nih.gov/pub/dist/doc/htmldoc/nonhuman/macaque_tempatl/main_toc.html)


| 资源 | 用途 | 本机状态 |
|------|------|----------|
| **NMT v2 sym** | `@animal_warper` 配准目标 | 已就绪（`data/*.tgz` → `atlas/`） |
| **NMT v2 asym** | 非对称模板（备用） | 已下载 |
| **CHARM / D99** | 皮层与皮层下图谱 | 已就绪 |

标准空间流程已跑通（见 3b）。

---

## 3. 静息态 fMRI（已完成：个体空间）

脚本：`scripts/04b_afni_proc_rest_native.sh`  
输出：`derivatives/func_rest_native/`

流程：`despike → tshift → volreg → blur(2 mm) → mask → scale → regress`

### QC 要点（`out.ss_review.*.txt`）

| 指标 | 数值 | 解读 |
|------|------|------|
| 平均头动 / TR | **0.0086 mm** | 极低 |
| 最大位移 | **0.040 mm** | 远低于 0.2 mm censor |
| 被 censor 的 TR | **0 / 296** | 全部保留 |
| 平均 TSNR | **166.7** | 很高 |
| GCOR | **0.00137** | 全局相关很低 |

APQC：`derivatives/func_rest_native/.../QC_sub-1908021.rest_native/index.html`

### 3b. NMT 标准空间（已完成）

1. `@animal_warper` → `derivatives/anat_aw/sub-1908021_aw/`（NMT v2 0.5 mm + CHARM/D99）
2. `afni_proc.py` → `derivatives/func_rest/sub-1908021.rest.results/`  
   - 残差：`errts.*.tproject+tlrc`  
   - APQC：`QC_sub-1908021.rest/index.html`

| 指标 | 数值 |
|------|------|
| 平均头动 | 0.0086 mm（0 帧 censor） |
| TSNR | **225.3** |
| anat/EPI Dice | 0.699 |
| anat/template Dice | 0.808 |

---

## 4. DTI / 追踪（已完成）

脚本：`scripts/06_dwi_mrtrix.sh`、`07_tractography.sh`  
输出：`derivatives/dwi/`

因无 DWI 反向相位，跳过 topup/eddy，流程为：  
`denoise → degibbs → biascorrect → mask → tensor → MSMT-CSD → tckgen`

### 张量指标（脑掩膜内）


| 指标     | mean      | median    |
| ------ | --------- | --------- |
| **FA** | 0.230     | 0.170     |
| **MD** | 8.31×10⁻⁴ | 6.29×10⁻⁴ |


（全脑掩膜含灰质/CSF，FA 均值低于纯白质 ROI 属正常）

### 纤维追踪

- `tracks_200000.tck`：20 万条 iFOD2 streamline  
- `tracks_view.tck`：2 万条可视化子集  
- `tdi.nii.gz`：追踪密度图  
- 可用 3D Slicer 打开 `dti_fa.nii.gz` / `dti_md.nii.gz`；纤维用 `mrview`

---



## 5. 如何继续

```bash
# 查看静息态 QC（浏览器打开 HTML）
# F:/MRI/project_1/derivatives/func_rest_native/.../QC_.../index.html

# NMT 下完后做标准空间分析
bash scripts/03_animal_warper.sh
bash scripts/04_afni_proc_rest.sh

# 可选：增加追踪条数
N_SELECT=1000000 bash scripts/07_tractography.sh
```



### 3D Slicer

打开 `anat/*_T1w.nii.gz`、`derivatives/dwi/dti_fa.nii.gz` 等即可；注意本数据略斜切（oblique ~1.8°）。

---



## 6. 脚本一览


| 脚本                             | 作用             |
| ------------------------------ | -------------- |
| `01_qc_info.sh`                | 数据尺寸/参数 QC     |
| `02_download_atlas.sh`         | 下载 NMT         |
| `03_animal_warper.sh`          | T1→NMT + 图谱映射  |
| `04_afni_proc_rest.sh`         | NMT 空间静息态      |
| `04b_afni_proc_rest_native.sh` | 个体空间静息态（已跑通）   |
| `05_rest_seedcorr.sh`          | 标准空间种子相关       |
| `06_dwi_mrtrix.sh`             | DTI + CSD（已跑通） |
| `07_tractography.sh`           | 纤维追踪（已跑通）      |
| `run_all.sh`                   | 按依赖顺序全跑        |


