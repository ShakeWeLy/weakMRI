# scripts_v6 — 全流程

在同一输出目录跑完整管线：AW → AP → **PP（ROI）** → DWI → QC → 追踪 → 连接组，以及病灶/CHARM 等分析脚本。

默认输出：`e:/MRI/project_2_v6`。

## 核心脚本

| 脚本 | 作用 |
|------|------|
| `02_animal_warper.sh` | T1 → NMT |
| `03_afni_proc_rest.sh` | REST `afni_proc.py` |
| `04_pp_roi.sh` | ROI 后处理（`3dNetCorr` + 热图） |
| `05_dwi_mrtrix.sh` | DWI（V4.2；默认无 eddy + tight） |
| `06_dwi_qc_aw.sh` | DWI↔T1/NMT QC + CHARM DTI |
| `07_tractography.sh` | iFOD2 追踪 |
| `09_connectome.sh` | 连接组 |
| `run_one.sh` | 单 session 入口 |
| `compare_prco_edges.py` | PrCO↔F5/Insula/SII 跨 session FC/SC |
| `summarize_lesion_d99.py` | 病灶×D99 重叠（由 `run_lesion_charm_overlap.sh` 调用） |
| `run_lesion_scalarvolume.sh` | 新版：Slicer ScalarVolume DICOM mask → 各 ses AW → NMT |
| `run_connectome_batch.sh` | 批量补跑缺失 D99 结构连接组 |
| `run_charm_dti_trend.sh` / `plot_charm_dti_trend.py` | CHARM L0 FA/MD/RD 跨 ses 趋势 |
| `run_d99_dti_trend.sh` / `plot_d99_dti_trend.py` | D99 兴趣区（整块 PrCO/F5/SII/Insula）FA/MD/RD 趋势 |
| `summarize_lesion_dti.py` | 病灶 mask 内 FA/MD/RD 趋势 |
| `summarize_lesion_d99_dti.py` | 病灶 ∩ D99 兴趣区 FA/MD/RD 趋势 |
| `resting_0110_run_pipeline.sh` | ReHo/fALFF 全流程（计算 + D99 ROI + 可视化） |
| `resting_0100_compute_rsfc.sh` / `resting_0101_compute_rsfc_ses.sh` | errts → ReHo / fALFF / ALFF |
| `analysis/resting_0210_extract_d99_roi.py` | D99 兴趣区（及可选全图谱）统计 |
| `analysis/resting_0220_plot_multises.py` | 跨 session 折线/热图/柱图/相关 |
| `analysis/resting_0230_plot_single_ses.py` | 单 session 切片/柱图/直方图 |
| `dti_0110_run_pipeline.sh` | DTI FA/MD/AD/RD 论文可视化全流程 |
| `dti_0100_warp_ad_nmt.sh` / `dti_0101_warp_ad_nmt_ses.sh` | 补 AD→NMT 配准 |
| `analysis/dti_0210_extract_d99_roi.py` | D99 兴趣区 FA/MD/AD/RD 统计 |
| `analysis/dti_0220_plot_multises.py` | 跨 session DTI 折线/热图/柱图 |
| `analysis/dti_0230_plot_single_ses.py` | 单 session DTI 切片/柱图/直方图 |
| `analysis/dti_0240_plot_alld99_multises.py` | 全 D99（~197）热图 / Top-N 折线 / delta |
| `resting_0120_overlay_qc.sh` | ReHo/fALFF 叠 NMT 模板（AFNI chauffeur PNG） |
| `dti_0120_overlay_qc.sh` | DTI FA/MD/AD/RD 叠 NMT/T1/b0（AFNI chauffeur PNG） |
| `view_afni.sh` | **交互式 AFNI GUI** 查看 DTI / ReHo / fALFF（需 VcXsrv） |

## PP 批量示例

```bash
SUBJ=sub-092390 SES=ses-01 bash scripts_v6/04_pp_roi.sh
```
