#!/usr/bin/env bash
# DWI 质量检查：把 dwi_repro 配准到 rigid+cm 解剖（T1 / NMT），并提取 SEG / CHARM ROI 指标
# 依赖: 06_dwi_mrtrix_repro.sh  +  05_animal_warper_rigid_cm_repro.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MSYS_NO_PATHCONV=1

SUBJ="sub-1908021"
DWI_REL="derivatives/dwi_repro"
AW_REL="derivatives/anat_aw_rigid_cm_repro/${SUBJ}_aw"
QC_REL="${DWI_REL}/qc_aw"
DWI_HOST="${PROJ}/${DWI_REL}"
AW_HOST="${PROJ}/${AW_REL}"
QC_HOST="${PROJ}/${QC_REL}"

if [ ! -f "${DWI_HOST}/dti_fa.nii.gz" ] || [ ! -f "${DWI_HOST}/mean_b0.nii.gz" ]; then
  echo "ERROR: 请先运行 06_dwi_mrtrix_repro.sh（缺少 FA / mean_b0）" >&2
  exit 1
fi
if [ ! -f "${AW_HOST}/${SUBJ}_anat_ns.nii.gz" ]; then
  echo "ERROR: 缺少解剖去颅骨结果: ${AW_HOST}/${SUBJ}_anat_ns.nii.gz" >&2
  exit 1
fi

mkdir -p "${QC_HOST}"

docker run --rm \
  -v "${PROJ}:/opt/workspace" \
  -w //opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

SUBJ=sub-1908021
DWI=derivatives/dwi_repro
AW=derivatives/anat_aw_rigid_cm_repro/${SUBJ}_aw
QC=${DWI}/qc_aw
mkdir -p ${QC}

T1=${AW}/${SUBJ}_anat_ns.nii.gz
T1MASK=${AW}/${SUBJ}_anat_mask.nii.gz
SEG=${AW}/SEG_in_${SUBJ}_anat.nii.gz
CHARM=${AW}/CHARM_in_${SUBJ}_anat.nii.gz
WARP2STD=${AW}/${SUBJ}_anat_warp2std_nsu.nii.gz
AFF=${AW}/${SUBJ}_anat_composite_linear_to_template.1D
NLW=${AW}/${SUBJ}_anat_shft_WARP.nii.gz
NMT=$(ls atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm/NMT_*_SS.nii.gz | head -1)

echo "T1=${T1}"
echo "SEG=${SEG}"
echo "NMT=${NMT}"

echo "==== 1) mean b0 → T1（affine, lpc+ZZ）===="
3dAllineate -overwrite \
  -base ${T1} \
  -source ${DWI}/mean_b0.nii.gz \
  -prefix ${QC}/mean_b0_in_t1.nii.gz \
  -1Dmatrix_save ${QC}/dwi2t1.aff12.1D \
  -cost lpc+ZZ -warp affine_general -cmass \
  -twopass -twoblur 3 -fineblur 1 \
  -maxrot 90 -maxshf 50 -source_automask+2 \
  -final wsinc5

cat_matvec ${QC}/dwi2t1.aff12.1D -I > ${QC}/t12dwi.aff12.1D
echo "dwi2t1 matrix:"
cat ${QC}/dwi2t1.aff12.1D

echo "==== 2) 把 FA / MD / mask 变到 T1 ===="
for f in dti_fa dti_md dwi_mask; do
  FINAL=wsinc5
  if [ "${f}" = "dwi_mask" ]; then FINAL=NN; fi
  3dAllineate -overwrite \
    -base ${T1} \
    -source ${DWI}/${f}.nii.gz \
    -1Dmatrix_apply ${QC}/dwi2t1.aff12.1D \
    -prefix ${QC}/${f}_in_t1.nii.gz \
    -master BASE -final ${FINAL}
done
3dcalc -overwrite -a ${QC}/dwi_mask_in_t1.nii.gz -expr "step(a-0.5)" \
  -prefix ${QC}/dwi_mask_in_t1_bin.nii.gz

echo "==== 3) Dice: DWI mask vs T1 mask ===="
3dcalc -overwrite -a ${T1MASK} -expr "step(a)" -prefix ${QC}/t1_mask_bin.nii.gz
ov=$(3dBrickStat -non-zero -count -mask ${QC}/dwi_mask_in_t1_bin.nii.gz ${QC}/t1_mask_bin.nii.gz | awk "{print \$1}")
na=$(3dBrickStat -non-zero -count ${QC}/dwi_mask_in_t1_bin.nii.gz | awk "{print \$1}")
nb=$(3dBrickStat -non-zero -count ${QC}/t1_mask_bin.nii.gz | awk "{print \$1}")
dice=$(awk -v ov="$ov" -v na="$na" -v nb="$nb" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
{
  echo "overlap_voxels=${ov}"
  echo "dwi_mask_voxels=${na}"
  echo "t1_mask_voxels=${nb}"
  echo "Dice_dwi_vs_t1=${dice}"
} | tee ${QC}/dice_dwi_t1.txt
echo "Dice(DWI mask, T1 mask)=${dice}"

echo "==== 4) 把 SEG / CHARM / T1mask 变到 DWI（最近邻）===="
3dAllineate -overwrite \
  -base ${DWI}/mean_b0.nii.gz \
  -source ${SEG} \
  -1Dmatrix_apply ${QC}/t12dwi.aff12.1D \
  -prefix ${QC}/SEG_in_dwi.nii.gz \
  -master BASE -final NN
3dTcat -overwrite -prefix ${QC}/CHARM00_t1.nii.gz "${CHARM}[0]"
3dAllineate -overwrite \
  -base ${DWI}/mean_b0.nii.gz \
  -source ${QC}/CHARM00_t1.nii.gz \
  -1Dmatrix_apply ${QC}/t12dwi.aff12.1D \
  -prefix ${QC}/CHARM00_in_dwi.nii.gz \
  -master BASE -final NN
3dAllineate -overwrite \
  -base ${DWI}/mean_b0.nii.gz \
  -source ${T1MASK} \
  -1Dmatrix_apply ${QC}/t12dwi.aff12.1D \
  -prefix ${QC}/t1mask_in_dwi.nii.gz \
  -master BASE -final NN
3dcalc -overwrite -a ${QC}/t1mask_in_dwi.nii.gz -expr "step(a-0.5)" \
  -prefix ${QC}/t1mask_in_dwi_bin.nii.gz

echo "==== 5) 组织 / 脑叶 ROI 的 FA、MD ===="
# SEG: 1=CSF 2=GM 3=scGM 4=WM 5=BV
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,4)" -prefix ${QC}/mask_WM_dwi.nii.gz
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,2)" -prefix ${QC}/mask_GM_dwi.nii.gz
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,3)" -prefix ${QC}/mask_scGM_dwi.nii.gz
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,1)" -prefix ${QC}/mask_CSF_dwi.nii.gz
3dcalc -overwrite -a ${QC}/mask_WM_dwi.nii.gz -b ${DWI}/dwi_mask.nii.gz \
  -expr "step(a)*step(b)" -prefix ${QC}/mask_WM_in_dwimask.nii.gz

{
  echo "# tissue FA/MD in native DWI space (SEG warped NN from rigid+cm T1)"
  echo "# label  mean  median  std  nzvoxels"
  for lab in WM GM scGM CSF; do
    m=${QC}/mask_${lab}_dwi.nii.gz
    fa_line=$(3dROIstats -quiet -nzmean -nzmedian -nzsigma -nzvoxels -mask ${m} ${DWI}/dti_fa.nii.gz)
    md_line=$(3dROIstats -quiet -nzmean -nzmedian -nzsigma -nzvoxels -mask ${m} ${DWI}/dti_md.nii.gz)
    echo "FA_${lab}  ${fa_line}"
    echo "MD_${lab}  ${md_line}"
  done
  echo
  echo "# CHARM level-0 lobes (1 Frontal, 90 Parietal, 138 Temporal, 231 Occipital)"
  echo "FA_CHARM00"
  3dROIstats -nzmean -nzmedian -nzvoxels -mask ${QC}/CHARM00_in_dwi.nii.gz ${DWI}/dti_fa.nii.gz
  echo "MD_CHARM00"
  3dROIstats -nzmean -nzmedian -nzvoxels -mask ${QC}/CHARM00_in_dwi.nii.gz ${DWI}/dti_md.nii.gz
} | tee ${QC}/stats_roi_fa_md.txt

echo "==== 6) FA 变到 NMT（复用 @animal_warper warp）===="
3dNwarpApply -overwrite \
  -nwarp "${NLW} ${AFF}" \
  -source ${QC}/dti_fa_in_t1.nii.gz \
  -master ${NMT} \
  -interp wsinc5 \
  -prefix ${QC}/dti_fa_in_nmt.nii.gz
3dNwarpApply -overwrite \
  -nwarp "${NLW} ${AFF}" \
  -source ${QC}/dti_md_in_t1.nii.gz \
  -master ${NMT} \
  -interp wsinc5 \
  -prefix ${QC}/dti_md_in_nmt.nii.gz
3dNwarpApply -overwrite \
  -nwarp "${NLW} ${AFF}" \
  -source ${QC}/mean_b0_in_t1.nii.gz \
  -master ${NMT} \
  -interp wsinc5 \
  -prefix ${QC}/mean_b0_in_nmt.nii.gz

echo "==== 7) @chauffeur_afni QC 图 ===="
# b0 on T1
@chauffeur_afni -ulay ${T1} -olay ${QC}/mean_b0_in_t1.nii.gz \
  -prefix ${QC}/qc_b0_on_t1 \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
# FA on T1
@chauffeur_afni -ulay ${T1} -olay ${QC}/dti_fa_in_t1.nii.gz \
  -prefix ${QC}/qc_fa_on_t1 \
  -func_range 0.6 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
# FA on NMT
@chauffeur_afni -ulay ${NMT} -olay ${QC}/dti_fa_in_nmt.nii.gz \
  -prefix ${QC}/qc_fa_on_nmt \
  -func_range 0.6 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
# DWI mask on T1
@chauffeur_afni -ulay ${T1} -olay ${QC}/dwi_mask_in_t1_bin.nii.gz \
  -prefix ${QC}/qc_dwimask_on_t1 \
  -func_range 1 -cbar Reds_and_Blues_Inv \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
# WM mask on mean b0 (native DWI)
@chauffeur_afni -ulay ${DWI}/mean_b0.nii.gz -olay ${QC}/mask_WM_dwi.nii.gz \
  -prefix ${QC}/qc_WMmask_on_b0 \
  -func_range 1 \
  -set_dicom_xyz 0 -6 17 -opacity 5 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== DWI QC 完成 ===="
ls -la ${QC} | head -50
'
echo "QC 输出: ${QC_HOST}"
cat "${QC_HOST}/dice_dwi_t1.txt" 2>/dev/null || true
echo "ROI 统计: ${QC_HOST}/stats_roi_fa_md.txt"
