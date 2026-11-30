# 1 结构像

## 1.1 对齐（`02_animal_warper.sh`）

```bash
# 1. 朝向预处理
3dWarp -deoblique -prefix sub-092390_T1w_deob.nii.gz sub-092390_ses-01_T1w.nii.gz
3dresample -orient LPI -prefix sub-092390_T1w_LPI.nii.gz -input sub-092390_T1w_deob.nii.gz

3dcopy sub-092390_T1w_LPI.nii.gz sub-092390_T1w_refit.nii.gz
3drefit -orient RIP sub-092390_T1w_refit.nii.gz
3dresample -orient LPI -prefix sub-092390_T1w_LPI.nii.gz -input sub-092390_T1w_refit.nii.gz

# 2. QC
@chauffeur_afni -ulay sub-092390_T1w_LPI.nii.gz -olay NMT_v2.1_sym_05mm_SS.nii.gz \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1

# 3. 配准到 NMT
@animal_warper \
  -input            sub-092390_T1w_LPI.nii.gz \
  -input_abbrev     sub-092390_anat \
  -base             NMT_v2.1_sym_05mm_SS.nii.gz \
  -base_abbrev      NMT2 \
  -atlas_followers  CHARM_in_NMT_v2.1_sym_05mm.nii.gz D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz \
  -atlas_abbrevs    CHARM D99 \
  -seg_followers    NMT_v2.1_sym_05mm_segmentation.nii.gz \
  -seg_abbrevs      SEG \
  -skullstrip       NMT_v2.1_sym_05mm_brainmask.nii.gz \
  -align_centers_meth cm \
  -outdir           sub-092390_aw

# 4. QC
@chauffeur_afni -ulay sub-092390_anat_warp2std_nsu.nii.gz -olay NMT_v2.1_sym_05mm_SS.nii.gz \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1
```

## 1.2 AP（`03_afni_proc_rest.sh`）

```bash
# 1. EPI 预处理 + 朝向对齐
3dTcat -prefix epi_tcat_r1.nii.gz sub-092390_ses-01_task-rest_bold.nii.gz"[2..\$]"
3dTshift -tzero 0 -quintic -prefix epi_tshift_r1.nii.gz epi_tcat_r1.nii.gz

3dWarp -deoblique -prefix epi_for_ap_r1_deob.nii.gz epi_tshift_r1.nii.gz
3dresample -orient LPI -prefix epi_for_ap_r1_lpi.nii.gz -input epi_for_ap_r1_deob.nii.gz
3dcopy epi_for_ap_r1_lpi.nii.gz epi_for_ap_r1_refit.nii.gz
3drefit -orient RIP epi_for_ap_r1_refit.nii.gz
3dresample -orient LPI -prefix epi_for_ap_r1.nii.gz -input epi_for_ap_r1_refit.nii.gz

# 2. QC
@chauffeur_afni -ulay epi_for_ap_r1.nii.gz"[0]" -olay sub-092390_anat_nsu.nii.gz \
  -opacity 4 -montx 3 -monty 1

# 3. afni_proc
afni_proc.py \
  -subj_id sub-092390_ses-01.rest \
  -dsets epi_for_ap_r1.nii.gz \
  -copy_anat sub-092390_anat_nsu.nii.gz \
  -anat_has_skull no \
  -blocks align tlrc volreg blur mask scale regress \
  -align_opts_aea -cost lpc+ZZ -giant_move -cmass cmass -partial_coverage \
  -tlrc_base NMT_v2.1_sym_05mm_SS.nii.gz \
  -tlrc_NL_warp \
  -tlrc_NL_warped_dsets sub-092390_anat_warp2std_nsu.nii.gz \
                       sub-092390_anat_composite_linear_to_template.1D \
                       sub-092390_anat_shft_WARP.nii.gz \
  -volreg_align_to MIN_OUTLIER \
  -volreg_align_e2a \
  -volreg_tlrc_warp \
  -volreg_warp_dxyz 1.25 \
  -blur_size 2.0 \
  -mask_epi_anat yes \
  -regress_motion_per_run \
  -regress_censor_motion 0.1 \
  -regress_censor_outliers 0.02 \
  -execute
```

## 1.3 PP（`04_pp_roi.sh`）

```bash
# 1. 复制残差时序
3dcopy sub-092390_ses-01.rest.results/errts.sub-092390_ses-01.rest+tlrc errts.nii.gz

# 2. 图谱重采样 + 功能连接
3dresample -input CHARM_in_NMT_v2.1_sym_05mm.nii.gz \
  -rmode NN -master errts.nii.gz \
  -prefix sub-092390_epi_CHARM_in_NMT_v2.1_sym_05mm.nii.gz

3dNetCorr -fish_z \
  -inset   errts.nii.gz \
  -in_rois sub-092390_epi_CHARM_in_NMT_v2.1_sym_05mm.nii.gz \
  -prefix  sub-092390_epi_CHARM_in_NMT_v2.1_sym_05mm

# 3. 相关矩阵可视化
fat_mat2d_plot.py \
  -input sub-092390_epi_CHARM_in_NMT_v2.1_sym_05mm_000.netcc \
  -pars  CC -vmin -0.8 -vmax 0.8 -cbar RdBu_r -ftype svg
```

---

# 2 DWI

## 2.1 预处理（`05_dwi_mrtrix.sh`）

```bash
# NIfTI → MIF
mrconvert sub-092390_ses-01_acq-DTI100_dwi.nii.gz dwi_raw.mif \
  -fslgrad sub-092390_ses-01_acq-DTI100_dwi.bvec \
           sub-092390_ses-01_acq-DTI100_dwi.bval

# 去噪 / 去 Gibbs / 偏场校正
dwidenoise dwi_raw.mif dwi_denoised.mif -noise dwi_noise.mif
mrdegibbs dwi_denoised.mif dwi_unring.mif
dwibiascorrect ants dwi_unring.mif dwi_bias.mif -bias bias_field.mif

# 脑掩膜（tight mask）
dwi2mask dwi_bias.mif dwi_mask_raw.mif
dwiextract dwi_bias.mif b0s.mif -bzero
mrmath b0s.mif mean mean_b0.mif -axis 3

mrcalc mean_b0.mif 0.5 -gt dwi_mask_raw.mif -mult dwi_mask_b0thr.mif
maskfilter dwi_mask_b0thr.mif erode dwi_mask_erode.mif -npass 3
maskfilter dwi_mask_erode.mif dilate dwi_mask_open.mif -npass 3
maskfilter dwi_mask_open.mif connect dwi_mask_cc.mif -largest
maskfilter dwi_mask_cc.mif dilate dwi_mask_dil.mif -npass 2
maskfilter dwi_mask_dil.mif erode dwi_mask.mif -npass 2

# DTI 指标
dwi2tensor dwi_bias.mif dti_tensor.mif -mask dwi_mask.mif
tensor2metric dti_tensor.mif \
  -fa dti_fa.mif -adc dti_md.mif -ad dti_ad.mif -rd dti_rd.mif

# MSMT-CSD
dwi2response dhollander dwi_bias.mif \
  response_wm.txt response_gm.txt response_csf.txt \
  -mask dwi_mask.mif
dwi2fod msmt_csd dwi_bias.mif \
  response_wm.txt fod_wm.mif \
  response_gm.txt fod_gm.mif \
  response_csf.txt fod_csf.mif \
  -mask dwi_mask.mif
mtnormalise \
  fod_wm.mif fod_wm_norm.mif \
  fod_gm.mif fod_gm_norm.mif \
  fod_csf.mif fod_csf_norm.mif \
  -mask dwi_mask.mif
```

## 2.2 DWI 配准到 T1（`06_dwi_qc_aw.sh`）

```bash
# 1. DWI 指标朝向对齐（与 T1/EPI 一致）
3dWarp -deoblique -prefix mean_b0_deob.nii.gz mean_b0.nii.gz
3dresample -orient LPI -prefix mean_b0_lpi.nii.gz -input mean_b0_deob.nii.gz
3dcopy mean_b0_lpi.nii.gz mean_b0_refit.nii.gz
3drefit -orient RIP mean_b0_refit.nii.gz
3dresample -orient LPI -prefix mean_b0_reor.nii.gz -input mean_b0_refit.nii.gz
# dti_fa / dti_md / dti_rd / dwi_mask 同理 → *_reor.nii.gz

# 2. mean b0 → T1
3dAllineate \
  -base sub-092390_anat_nsu.nii.gz \
  -source mean_b0_reor.nii.gz \
  -prefix mean_b0_in_t1.nii.gz \
  -1Dmatrix_save dwi2t1.aff12.1D \
  -cost lpc+ZZ -cmass

# 3. FA / MD / RD / mask → T1
3dAllineate \
  -base sub-092390_anat_nsu.nii.gz \
  -source dti_fa_reor.nii.gz \
  -1Dmatrix_apply dwi2t1.aff12.1D \
  -prefix dti_fa_in_t1.nii.gz

# 4. FA / MD / RD / b0 / mask → NMT（复用 AW 非线性变换）
3dNwarpApply \
  -nwarp "sub-092390_anat_shft_WARP.nii.gz sub-092390_anat_composite_linear_to_template.1D" \
  -source dti_fa_in_t1.nii.gz \
  -master NMT_v2.1_sym_05mm_SS.nii.gz \
  -prefix dti_fa_in_nmt.nii.gz

# 5. 组织 ROI 统计（DWI reor 空间）
3dcalc -a SEG_in_dwi.nii.gz -expr "equals(a,4)" -prefix mask_WM_dwi.nii.gz
3dROIstats -nzmean -nzmedian -mask mask_WM_dwi.nii.gz dti_fa_reor.nii.gz
```

## 2.3 纤维束追踪（`07_tractography.sh`）

```bash
# 白质播种掩膜（FA > 0.2）
mrcalc dti_fa.mif 0.2 -gt dwi_mask.mif -mul seed_wm.mif

# iFOD2 追踪
tckgen fod_wm_norm.mif tracks_200000.tck \
  -algorithm iFOD2 \
  -seed_image seed_wm.mif \
  -mask dwi_mask.mif \
  -select 1000000 \
  -cutoff 0.05 \
  -minlength 3 \
  -maxlength 150

# TDI 密度图
tckmap tracks_1000000.tck tdi.mif -template dti_fa.mif
mrconvert tdi.mif tdi.nii.gz

# 可视化子集
tckedit tracks_1000000.tck tracks_view.tck -number 20000
```

---

# 3 数据分析

## 3.1 计算 ReHo / fALFF 指标

```bash
# 1. 掩膜对齐到 errts 网格
3dresample -rmode NN -master errts.nii.gz \
  -input full_mask.sub-092390_ses-01.rest+tlrc \
  -prefix brain_mask.nii.gz

# 2. fALFF / ALFF（0.01–0.08 Hz）
3dRSFC -nodetrend -mask brain_mask.nii.gz \
  -prefix rsfc -no_rs_out 0.01 0.08 errts.nii.gz

# 3. ReHo
3dReHo -prefix reho_afni -mask brain_mask.nii.gz -nneigh 27 -inset errts.nii.gz

# 4. 导出
3dcopy rsfc_fALFF+tlrc falff.nii.gz
3dcopy rsfc_ALFF+tlrc alff.nii.gz
3dcopy reho_afni+tlrc reho.nii.gz
```

## 3.2 计算 DTI FA / MD / AD / RD 指标

```bash
# 组织 ROI（SEG，DWI reor 空间）— 见 06_dwi_qc_aw.sh
3dROIstats -nzmean -nzmedian -mask mask_WM_dwi.nii.gz dti_fa_reor.nii.gz
3dROIstats -nzmean -nzmedian -mask mask_GM_dwi.nii.gz dti_md_reor.nii.gz

# CHARM 脑叶 ROI（NMT 空间）
3dROIstats -nzmean -nzvoxels \
  -mask CHARM00_nmt.nii.gz dti_fa_in_nmt.nii.gz

# 病灶 ROI 跨 session 统计
python summarize_lesion_dti.py \
  --subj-root output_v6/sub-092390 \
  --lesion-root lesion_masks/sub-092390 \
  --sessions ses-01 ses-02 ses-03 ses-04 ses-05 ses-06 ses-09
```

## 3.3 结构连接组

```bash
# 图谱 → DWI reor 空间
3dAllineate \
  -base mean_b0_reor.nii.gz \
  -source CHARM_in_sub-092390_anat.nii.gz \
  -1Dmatrix_apply t12dwi.aff12.1D \
  -prefix nodes_reor.nii.gz -final NN

# reor → MRtrix 轨迹空间
mrregister mean_b0.mif mean_b0_reor.mif -type rigid -rigid b0_to_reor.txt
mrtransform nodes_reor_masked.mif \
  -linear b0_to_orig.txt nodes_dwi_masked.mif \
  -template mean_b0.mif -interp nearest

# 连接矩阵
tck2connectome tracks_200000.tck nodes.mif connectome_count.csv \
  -assignment_radial_search 2 -symmetric -zero_diagonal
tck2connectome tracks_200000.tck nodes.mif connectome_length.csv \
  -scale_length -stat_edge sum -assignment_radial_search 2
```
