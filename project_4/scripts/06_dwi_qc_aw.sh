#!/usr/bin/env bash
# 06：DWI QC + b0→T1→NMT（与 project_2/scripts_v5/06 相同逻辑）
# 依赖: 05_dwi_mrtrix.sh + 01 AW
# 输出: E:/MRI/project_4/<tag>/dwi/align_aw/
#
#   SES=ses-pre bash project_4/scripts/06_dwi_qc_aw.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
mkdir_out
ensure_atlas

AW_BASH="${ANAT_DIR}/${SUBJ}_aw"
QC_HOST="${DWI_DIR}/align_aw"
LOG="${LOG_DIR}/06_dwi_qc_aw_$(date +%Y%m%d_%H%M%S).log"

if [ ! -d "${AW_BASH}" ]; then
  echo "ERROR: 缺少 AW: ${AW_BASH}" >&2
  exit 1
fi
if [ ! -f "${DWI_DIR}/mean_b0.nii.gz" ] || [ ! -f "${DWI_DIR}/dti_fa.nii.gz" ]; then
  echo "ERROR: 缺少 05 产物 mean_b0 / FA: ${DWI_DIR}" >&2
  exit 1
fi

if [ "${FORCE}" != "1" ] && [ -f "${QC_HOST}/dwi2t1.aff12.1D" ] && [ -f "${QC_HOST}/dti_fa_in_nmt.nii.gz" ]; then
  echo "[跳过] DWI QC 已有结果: ${QC_HOST}" | tee -a "${LOG}"
  exit 0
fi

echo "==== 06 DWI QC ${SUBJ} ${SES} ====" | tee "${LOG}"
echo "orient_refit: ${SESSION_ORIENT_REFIT:-none}" | tee -a "${LOG}"
mkdir -p "${QC_HOST}"

docker_afni bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

AW=/opt/out/anat_aw/${SUBJ}_aw
DWI=/opt/out/dwi
QC=/opt/out/dwi/align_aw
BASE=/opt/nmt/NMT_v2.1_sym_05mm_SS.nii.gz
mkdir -p ${QC}

ANAT_SS=$(ls ${AW}/*_nsu.nii.gz 2>/dev/null | grep -v warp | head -1)
if [ -z "${ANAT_SS}" ]; then
  ANAT_SS=$(ls ${AW}/*_ns.nii.gz | grep -v warp | head -1)
fi
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)
T1MASK=$(ls ${AW}/*_anat_mask.nii.gz 2>/dev/null | head -1 || true)
SEG=$(ls ${AW}/SEG_in_*_anat.nii.gz 2>/dev/null | head -1 || true)
CHARM=$(ls ${AW}/CHARM_in_*_anat.nii.gz 2>/dev/null | head -1 || true)

if [ -z "${ANAT_SS}" ] || [ ! -f "${ANAT_SS}" ]; then
  echo "ERROR: 缺少 AW 去颅骨解剖 (*_nsu / *_ns)" >&2
  exit 1
fi
if [ -z "${AFF}" ] || [ -z "${NLW}" ]; then
  echo "ERROR: 缺少 AW 线性/非线性变换" >&2
  exit 1
fi

# 关键：AW 输出偶发 RAI，而 DWI reor 为 LPI → 不统一则 Dice≈0
# 对齐前把 T1 nsu 重采样到 LPI，与 mean_b0_reor 一致。
# AW 的 *_anat_mask 是将 NMT brainmask 逆变换到原生空间得到的；个别 session 的
# 逆变换会膨胀该 mask，导致 DWI/T1 Dice 失真。改用已去颅骨 ANAT_SS 派生的独立
# automask，供 DWI 配准权重、Dice 和反向 overlay 共用。
ANAT_ORI=$(3dinfo -orient "${ANAT_SS}" | tr -d "\r")
if [ "${ANAT_ORI}" != "LPI" ]; then
  echo "NOTE: ANAT_SS orient=${ANAT_ORI} → resample to LPI for DWI-T1"
  3dresample -overwrite -orient LPI -prefix ${QC}/anat_nsu_LPI.nii.gz -input "${ANAT_SS}"
  ANAT_SS=${QC}/anat_nsu_LPI.nii.gz
fi

T1MASK=${QC}/anat_mask_dwiqc.nii.gz
3dAutomask -overwrite -prefix "${T1MASK}" "${ANAT_SS}"
echo "DWI QC T1 mask=${T1MASK} (3dAutomask from skull-stripped T1)"

echo "ANAT_SS=${ANAT_SS} orient=$(3dinfo -orient ${ANAT_SS})"
echo "SEG=${SEG:-none}"
echo "CHARM=${CHARM:-none}"

reorient_vol() {
  local in=$1 out=$2
  local stem
  stem=$(basename "${out}" .nii.gz)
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

echo "==== 1) deoblique/RIP（与 T1/EPI 同规则）===="
reorient_vol ${DWI}/mean_b0.nii.gz ${QC}/mean_b0_reor.nii.gz
reorient_vol ${DWI}/dti_fa.nii.gz  ${QC}/dti_fa_reor.nii.gz
reorient_vol ${DWI}/dti_md.nii.gz  ${QC}/dti_md_reor.nii.gz
reorient_vol ${DWI}/dwi_mask.nii.gz ${QC}/dwi_mask_reor_raw.nii.gz
3dcalc -overwrite -a ${QC}/dwi_mask_reor_raw.nii.gz -expr "step(a-0.5)" \
  -prefix ${QC}/dwi_mask_reor.nii.gz

{
  echo "SESSION_ORIENT_REFIT=${SESSION_ORIENT_REFIT:-none}"
  echo "reor_b0 $(3dinfo -orient -obliquity ${QC}/mean_b0_reor.nii.gz)"
  echo "T1_nsu  $(3dinfo -orient -obliquity ${ANAT_SS})"
} | tee ${QC}/orient.txt

@chauffeur_afni -ulay ${QC}/mean_b0_reor.nii.gz -olay ${ANAT_SS} \
  -prefix ${QC}/qc_b0_t1_before_al \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 2) mean b0 → T1 nsu ===="
WEIGHT_OPT=""
if [ -n "${T1MASK}" ] && [ -f "${T1MASK}" ]; then
  WEIGHT_OPT="-weight ${T1MASK}"
fi
if [ -n "${REUSE_DWI_ALIGN_FROM:-}" ] && [ -f "${REUSE_DWI_ALIGN_FROM}/dwi2t1.aff12.1D" ]; then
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
  min_dice="${DWI_QC_MIN_DICE:-0.10}"
  if [ "$(awk -v d="${dice}" -v m="${min_dice}" "BEGIN {print (d < m) ? 1 : 0}")" = "1" ]; then
    echo "ERROR: DWI/T1 Dice ${dice} is below DWI_QC_MIN_DICE=${min_dice}; stopping before NMT propagation." >&2
    exit 20
  fi
else
  echo "WARNING: 无 T1 mask，跳过 Dice" >&2
fi

echo "==== 5) SEG / CHARM / T1mask → DWI ===="
if [ -n "${SEG}" ] && [ -f "${SEG}" ]; then
  3dAllineate -overwrite \
    -base ${QC}/mean_b0_reor.nii.gz \
    -source ${SEG} \
    -1Dmatrix_apply ${QC}/t12dwi.aff12.1D \
    -prefix ${QC}/SEG_in_dwi.nii.gz \
    -master BASE -final NN
  3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,4)" -prefix ${QC}/mask_WM_dwi.nii.gz
  3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,2)" -prefix ${QC}/mask_GM_dwi.nii.gz
  3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,3)" -prefix ${QC}/mask_scGM_dwi.nii.gz
  3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,1)" -prefix ${QC}/mask_CSF_dwi.nii.gz
else
  echo "WARNING: 无 SEG，跳过组织 ROI 统计"
fi

if [ -n "${CHARM}" ] && [ -f "${CHARM}" ]; then
  3dTcat -overwrite -prefix ${QC}/CHARM00_t1.nii.gz "${CHARM}[0]"
  3dAllineate -overwrite \
    -base ${QC}/mean_b0_reor.nii.gz \
    -source ${QC}/CHARM00_t1.nii.gz \
    -1Dmatrix_apply ${QC}/t12dwi.aff12.1D \
    -prefix ${QC}/CHARM00_in_dwi.nii.gz \
    -master BASE -final NN
fi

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

echo "==== 6) 组织 / 脑叶 ROI FA MD ===="
{
  echo "# tissue FA/MD in DWI reor space"
  if [ -f ${QC}/mask_WM_dwi.nii.gz ]; then
    for lab in WM GM scGM CSF; do
      m=${QC}/mask_${lab}_dwi.nii.gz
      fa_line=$(3dROIstats -quiet -nzmean -nzmedian -nzsigma -nzvoxels -mask ${m} ${QC}/dti_fa_reor.nii.gz)
      md_line=$(3dROIstats -quiet -nzmean -nzmedian -nzsigma -nzvoxels -mask ${m} ${QC}/dti_md_reor.nii.gz)
      echo "FA_${lab}  ${fa_line}"
      echo "MD_${lab}  ${md_line}"
    done
  fi
  if [ -f ${QC}/CHARM00_in_dwi.nii.gz ]; then
    echo "# CHARM level-0"
    echo "FA_CHARM00"
    3dROIstats -nzmean -nzmedian -nzvoxels -mask ${QC}/CHARM00_in_dwi.nii.gz ${QC}/dti_fa_reor.nii.gz
    echo "MD_CHARM00"
    3dROIstats -nzmean -nzmedian -nzvoxels -mask ${QC}/CHARM00_in_dwi.nii.gz ${QC}/dti_md_reor.nii.gz
  fi
} | tee ${QC}/stats_roi_fa_md.txt

echo "==== 7) FA/MD/b0 → NMT ===="
3dNwarpApply -overwrite \
  -nwarp "${NLW} ${AFF}" \
  -source ${QC}/dti_fa_in_t1.nii.gz \
  -master ${BASE} -interp wsinc5 \
  -prefix ${QC}/dti_fa_in_nmt.nii.gz
3dNwarpApply -overwrite \
  -nwarp "${NLW} ${AFF}" \
  -source ${QC}/dti_md_in_t1.nii.gz \
  -master ${BASE} -interp wsinc5 \
  -prefix ${QC}/dti_md_in_nmt.nii.gz
3dNwarpApply -overwrite \
  -nwarp "${NLW} ${AFF}" \
  -source ${QC}/mean_b0_in_t1.nii.gz \
  -master ${BASE} -interp wsinc5 \
  -prefix ${QC}/mean_b0_in_nmt.nii.gz

echo "==== 8) QC 图 ===="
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

echo "==== 06 DWI QC 完成 ===="
ls ${QC}/mean_b0_in_t1.nii.gz ${QC}/dti_fa_in_t1.nii.gz ${QC}/dti_fa_in_nmt.nii.gz
' 2>&1 | tee -a "${LOG}"

echo "QC: ${QC_HOST}"
cat "${QC_HOST}/dice_dwi_t1.txt" 2>/dev/null || true
echo "下一步: SES=${SES} bash project_4/scripts/07_tractography.sh"
