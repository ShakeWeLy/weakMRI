# DSTFP 论文预处理 vs project_5 实现

## 论文要求（摘要）

| 模态 | 论文 |
|------|------|
| rs-fMRI | DPABI：STC、头动、剥离、DARTEL、WM/CSF 等回归、**Friston-24**、0.01–0.1 Hz、**平滑**、**MNI 3 mm**、去趋势 |
| DTI | DSI Studio：eddy、头动、QSDR、**FA 与 fMRI 同网格** |
| 训练 | 每人 **20 TR 切段** → weakModelZoo `.pt` |

## 默认管线（唯一主路径）

| 模态 | 目录 | 脚本 |
|------|------|------|
| fMRI | `preproc_fmri/` | `fmri_preproc_afni_ppmi.sh`（T1 + `afni_proc` NL-MNI） |
| DTI | `preproc_dwi/` | `dwi_preproc_mrtrix_ppmi.sh` + `fa_to_fmri_mrtrix.sh` |

旧 EPI-only 管线已移除；`preproc_fmri_paper/` 目录已废弃，统一为 `preproc_fmri/`。

## 论文步 ↔ AFNI 实现

| 论文 | 本仓库 |
|------|--------|
| 切片时间 | `tshift` |
| 头动 | `volreg` |
| 脑提取/分割 | T1：`align` + `mask_epi_anat` |
| DARTEL 归一化 | 仿射 `tlrc` + EPI–T1–MNI（`afni_proc` 的 `-tlrc_NL_warp` 在本镜像下 `anat_ns` 冲突，暂不用） |
| Friston 24 | `-regress_apply_mot_types demean deriv` |
| 0.01–0.1 Hz | `-regress_bandpass 0.01 0.1` |
| 平滑 | `-blur_size 6`（`BLUR_MM=`） |
| 3 mm 网格 | `-volreg_warp_dxyz 3` → `errts_mni_3mm.nii.gz` |
| T1 | `-copy_anat sub-*_T1w.nii.gz` |

## 命令

```bash
cd /f/MRI/project_5
export PROJ_HOST=F:/MRI/project_5

# 单人
ONLY_SUBJECT=100005 bash scripts/run_preproc_n7.sh

# 强制重算
FORCE=1 ONLY_SUBJECT=100005 bash scripts/run_preproc_n7.sh

# 7 人全量
bash scripts/run_preproc_n7.sh
```

## 输出

- `output/ppmi_pd_n7/<ID>/preproc_fmri/errts_mni_3mm.nii.gz`
- `output/ppmi_pd_n7/<ID>/preproc_fmri/mean_errts.nii.gz`
- `output/ppmi_pd_n7/<ID>/preproc_dwi/fa_to_fmri.nii.gz`