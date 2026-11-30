#!/usr/bin/env bash
# V5 DWI QC：与 AP 同一套朝向，配准到 AW 的 nsu，并复用 AW 的 NL warp
# 依赖: 05_dwi_mrtrix.sh + anat_aw（scripts_v3/02_animal_warper.sh）
#
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v5/06_dwi_qc_aw.sh
#
# 本数据：EPI 与 T1 必须同一套 deoblique/RIP，否则 e2a 失败。
# DWI 原始朝向与 EPI 相同（RPI），因此 b0 先走 AP 的 reorient，再对齐 AW 的 *_nsu。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

ensure_v5_dirs

AW_DIR="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw"
DWI_OUT="${OUT_HOST}/${SUBJ}/${SES}/dwi"
QC_HOST="${DWI_OUT}/align_aw"

if [ ! -d "${AW_DIR}" ]; then
  echo "ERROR: 请先跑 scripts_v3/02_animal_warper.sh（缺少 ${AW_DIR}）" >&2
  exit 1
fi
if [ ! -f "${DWI_OUT}/mean_b0.nii.gz" ] || [ ! -f "${DWI_OUT}/dti_fa.nii.gz" ]; then
  echo "ERROR: 请先跑 scripts_v5/05_dwi_mrtrix.sh（缺少 mean_b0 / FA）" >&2
  exit 1
fi

echo "==== V5 DWI QC ${SUBJ} ${SES} ===="
echo "DWI: ${DWI_OUT}"
echo "AW:  ${AW_DIR}"
echo "orient_refit: ${SESSION_ORIENT_REFIT:-none}"
echo "输出: ${QC_HOST}"

mkdir -p "${QC_HOST}"

docker_afni \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

AW=/opt/workspace/${AW_REL}/${SUBJ}_aw
DWI=/opt/workspace/${DWI_REL}
QC=/opt/workspace/${DWI_REL}/align_aw
NMT=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
BASE=${NMT}/NMT_v2.1_sym_05mm_SS.nii.gz
mkdir -p ${QC}

# 与 03_afni_proc_rest.sh 相同的 AW 产物
ANAT_SS=$(ls ${AW}/*_nsu.nii.gz 2>/dev/null | grep -v warp | head -1)
if [ -z "${ANAT_SS}" ]; then
  ANAT_SS=$(ls ${AW}/*_ns.nii.gz | grep -v warp | head -1)
fi
WARP2STD=$(ls ${AW}/*_warp2std_nsu.nii.gz 2>/dev/null | head -1)
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)
T1MASK=$(ls ${AW}/*_anat_mask.nii.gz | head -1)
SEG=$(ls ${AW}/SEG_in_*_anat.nii.gz | head -1)
CHARM=$(ls ${AW}/CHARM_in_*_anat.nii.gz | head -1)

if [ -z "${ANAT_SS}" ] || [ ! -f "${ANAT_SS}" ]; then
  echo "ERROR: 缺少 AW 去颅骨解剖 (*_nsu / *_ns)" >&2
  exit 1
fi
if [ -z "${AFF}" ] || [ -z "${NLW}" ]; then
  echo "ERROR: 缺少 AW 线性/非线性变换" >&2
  exit 1
fi

echo "ANAT_SS=${ANAT_SS}"
echo "T1MASK=${T1MASK}"
echo "SEG=${SEG}"
echo "CHARM=${CHARM}"
echo "WARP2STD=${WARP2STD}"
echo "AFF=${AFF}"
echo "NLW=${NLW}"
echo "NMT=${BASE}"

reorient_vol() {
  local in=$1 out=$2
  local stem
  stem=$(basename "${out}" .nii.gz)
  # 与 02_animal_warper 同一套：deoblique → LPI →（可选）refit → LPI
  3dWarp -overwrite -deoblique -prefix ${QC}/${stem}_deob.nii.gz "${in}"
  3dresample -overwrite -orient LPI -prefix ${QC}/${stem}_lpi.nii.gz -input ${QC}/${stem}_deob.nii.gz
  if [ -n "${SESSION_ORIENT_REFIT}" ]; then
    rm -f ${QC}/${stem}_refit.nii.gz ${QC}/${stem}_refit.nii
    3dcopy ${QC}/${stem}_lpi.nii.gz ${QC}/${stem}_refit.nii.gz
    3drefit -orient ${SESSION_ORIENT_REFIT} ${QC}/${stem}_refit.nii.gz
    3dresample -overwrite -orient LPI -prefix "${out}" -input ${QC}/${stem}_refit.nii.gz
  else
    3dcopy -overwrite ${QC}/${stem}_lpi.nii.gz "${out}"
  fi
}

echo "==== 1) DWI 与 T1/EPI 同一套 deoblique/RIP ===="
reorient_vol ${DWI}/mean_b0.nii.gz ${QC}/mean_b0_reor.nii.gz
reorient_vol ${DWI}/dti_fa.nii.gz  ${QC}/dti_fa_reor.nii.gz
reorient_vol ${DWI}/dti_md.nii.gz  ${QC}/dti_md_reor.nii.gz
reorient_vol ${DWI}/dwi_mask.nii.gz ${QC}/dwi_mask_reor_raw.nii.gz
3dcalc -overwrite -a ${QC}/dwi_mask_reor_raw.nii.gz -expr "step(a-0.5)" \
  -prefix ${QC}/dwi_mask_reor.nii.gz

{
  echo "SESSION_ORIENT_REFIT=${SESSION_ORIENT_REFIT:-none}"
  echo "raw_b0  $(3dinfo -orient -obliquity ${DWI}/mean_b0.nii.gz)"
  echo "reor_b0 $(3dinfo -orient -obliquity ${QC}/mean_b0_reor.nii.gz)"
  echo "T1_nsu  $(3dinfo -orient -obliquity ${ANAT_SS})"
} | tee ${QC}/orient.txt
echo "DWI reor=$(3dinfo -orient ${QC}/mean_b0_reor.nii.gz)  T1 nsu=$(3dinfo -orient ${ANAT_SS})"

@chauffeur_afni -ulay ${QC}/mean_b0_reor.nii.gz -olay ${ANAT_SS} \
  -prefix ${QC}/qc_b0_t1_before_al \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 2) mean b0 → T1 nsu（lpc+ZZ，与 AP e2a 同 cost / cmass）===="
WEIGHT_OPT=""
if [ -n "${T1MASK}" ] && [ -f "${T1MASK}" ]; then
  WEIGHT_OPT="-weight ${T1MASK}"
fi
if [ -n "${REUSE_DWI_ALIGN_FROM:-}" ] && \
    [ -f "${REUSE_DWI_ALIGN_FROM}/dwi2t1.aff12.1D" ]; then
  echo "复用既有 DWI→T1 矩阵: ${REUSE_DWI_ALIGN_FROM}/dwi2t1.aff12.1D"
  cp "${REUSE_DWI_ALIGN_FROM}/dwi2t1.aff12.1D" "${QC}/dwi2t1.aff12.1D"
else
  3dAllineate -overwrite \
    -base ${ANAT_SS} \
    -source ${QC}/mean_b0_reor.nii.gz \
    -prefix ${QC}/mean_b0_in_t1.nii.gz \
    -1Dmatrix_save ${QC}/dwi2t1.aff12.1D \
    -cost lpc+ZZ -warp affine_general -cmass \
    -twopass -twoblur 3 -fineblur 1 \
    -maxrot 90 -maxshf 50 -source_automask+2 \
    ${WEIGHT_OPT} \
    -final wsinc5
fi

3dAllineate -overwrite \
  -base ${ANAT_SS} \
  -source ${QC}/mean_b0_reor.nii.gz \
  -1Dmatrix_apply ${QC}/dwi2t1.aff12.1D \
  -prefix ${QC}/mean_b0_in_t1.nii.gz \
  -master BASE -final wsinc5

cat_matvec ${QC}/dwi2t1.aff12.1D -I > ${QC}/t12dwi.aff12.1D
echo "dwi2t1 matrix:"
cat ${QC}/dwi2t1.aff12.1D

echo "==== 3) FA / MD / mask → T1 ===="
for f in dti_fa dti_md dwi_mask; do
  FINAL=wsinc5
  SRC=${QC}/${f}_reor.nii.gz
  if [ "${f}" = "dwi_mask" ]; then FINAL=NN; fi
  3dAllineate -overwrite \
    -base ${ANAT_SS} \
    -source ${SRC} \
    -1Dmatrix_apply ${QC}/dwi2t1.aff12.1D \
    -prefix ${QC}/${f}_in_t1.nii.gz \
    -master BASE -final ${FINAL}
done
3dcalc -overwrite -a ${QC}/dwi_mask_in_t1.nii.gz -expr "step(a-0.5)" \
  -prefix ${QC}/dwi_mask_in_t1_bin.nii.gz

echo "==== 4) Dice: DWI mask vs T1 mask ===="
if [ -n "${T1MASK}" ] && [ -f "${T1MASK}" ]; then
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
else
  echo "WARNING: 无 T1 mask，跳过 Dice" >&2
fi

echo "==== 5) SEG / CHARM / T1mask → DWI（reor 网格，最近邻）===="
3dAllineate -overwrite \
  -base ${QC}/mean_b0_reor.nii.gz \
  -source ${SEG} \
  -1Dmatrix_apply ${QC}/t12dwi.aff12.1D \
  -prefix ${QC}/SEG_in_dwi.nii.gz \
  -master BASE -final NN
3dTcat -overwrite -prefix ${QC}/CHARM00_t1.nii.gz "${CHARM}[0]"
3dAllineate -overwrite \
  -base ${QC}/mean_b0_reor.nii.gz \
  -source ${QC}/CHARM00_t1.nii.gz \
  -1Dmatrix_apply ${QC}/t12dwi.aff12.1D \
  -prefix ${QC}/CHARM00_in_dwi.nii.gz \
  -master BASE -final NN
if [ -n "${T1MASK}" ] && [ -f "${T1MASK}" ]; then
  3dAllineate -overwrite \
    -base ${QC}/mean_b0_reor.nii.gz \
    -source ${T1MASK} \
    -1Dmatrix_apply ${QC}/t12dwi.aff12.1D \
    -prefix ${QC}/t1mask_in_dwi.nii.gz \
    -master BASE -final NN
  3dcalc -overwrite -a ${QC}/t1mask_in_dwi.nii.gz -expr "step(a-0.5)" \
    -prefix ${QC}/t1mask_in_dwi_bin.nii.gz
fi

echo "==== 6) 组织 / 脑叶 ROI 的 FA、MD（DWI reor 空间）===="
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,4)" -prefix ${QC}/mask_WM_dwi.nii.gz
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,2)" -prefix ${QC}/mask_GM_dwi.nii.gz
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,3)" -prefix ${QC}/mask_scGM_dwi.nii.gz
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,1)" -prefix ${QC}/mask_CSF_dwi.nii.gz

{
  echo "# tissue FA/MD in DWI reor space (SEG NN from V5 AW nsu T1)"
  echo "# label  mean  median  std  nzvoxels"
  for lab in WM GM scGM CSF; do
    m=${QC}/mask_${lab}_dwi.nii.gz
    fa_line=$(3dROIstats -quiet -nzmean -nzmedian -nzsigma -nzvoxels -mask ${m} ${QC}/dti_fa_reor.nii.gz)
    md_line=$(3dROIstats -quiet -nzmean -nzmedian -nzsigma -nzvoxels -mask ${m} ${QC}/dti_md_reor.nii.gz)
    echo "FA_${lab}  ${fa_line}"
    echo "MD_${lab}  ${md_line}"
  done
  echo
  echo "# CHARM level-0 lobes (1 Frontal, 90 Parietal, 138 Temporal, 231 Occipital)"
  echo "FA_CHARM00"
  3dROIstats -nzmean -nzmedian -nzvoxels -mask ${QC}/CHARM00_in_dwi.nii.gz ${QC}/dti_fa_reor.nii.gz
  echo "MD_CHARM00"
  3dROIstats -nzmean -nzmedian -nzvoxels -mask ${QC}/CHARM00_in_dwi.nii.gz ${QC}/dti_md_reor.nii.gz
} | tee ${QC}/stats_roi_fa_md.txt

echo "==== 7) FA/MD/b0 → NMT（复用 AP 的 tlrc_NL_warped_dsets: NLW + AFF）===="
3dNwarpApply -overwrite \
  -nwarp "${NLW} ${AFF}" \
  -source ${QC}/dti_fa_in_t1.nii.gz \
  -master ${BASE} \
  -interp wsinc5 \
  -prefix ${QC}/dti_fa_in_nmt.nii.gz
3dNwarpApply -overwrite \
  -nwarp "${NLW} ${AFF}" \
  -source ${QC}/dti_md_in_t1.nii.gz \
  -master ${BASE} \
  -interp wsinc5 \
  -prefix ${QC}/dti_md_in_nmt.nii.gz
3dNwarpApply -overwrite \
  -nwarp "${NLW} ${AFF}" \
  -source ${QC}/mean_b0_in_t1.nii.gz \
  -master ${BASE} \
  -interp wsinc5 \
  -prefix ${QC}/mean_b0_in_nmt.nii.gz

echo "==== 8) @chauffeur_afni QC ===="
@chauffeur_afni -ulay ${ANAT_SS} -olay ${QC}/mean_b0_in_t1.nii.gz \
  -prefix ${QC}/qc_b0_on_t1 \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${ANAT_SS} -olay ${QC}/dti_fa_in_t1.nii.gz \
  -prefix ${QC}/qc_fa_on_t1 \
  -func_range 0.6 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${BASE} -olay ${QC}/dti_fa_in_nmt.nii.gz \
  -prefix ${QC}/qc_fa_on_nmt \
  -func_range 0.6 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${ANAT_SS} -olay ${QC}/dwi_mask_in_t1_bin.nii.gz \
  -prefix ${QC}/qc_dwimask_on_t1 \
  -func_range 1 -cbar Reds_and_Blues_Inv \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${QC}/mean_b0_reor.nii.gz -olay ${QC}/mask_WM_dwi.nii.gz \
  -prefix ${QC}/qc_WMmask_on_b0 \
  -func_range 1 \
  -set_dicom_xyz 0 -6 17 -opacity 5 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== V5 DWI QC 完成 ===="
ls ${QC}/mean_b0_in_t1.nii.gz ${QC}/dti_fa_in_t1.nii.gz ${QC}/dti_fa_in_nmt.nii.gz
'
echo "QC 输出: ${QC_HOST}"
cat "${QC_HOST}/dice_dwi_t1.txt" 2>/dev/null || true
echo "ROI 统计: ${QC_HOST}/stats_roi_fa_md.txt"
echo "下一步: bash scripts_v5/07_tractography.sh"
