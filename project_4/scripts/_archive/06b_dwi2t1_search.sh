#!/usr/bin/env bash
# 06b：改进版 b0→T1（dwi2t1）——对 [朝向统一 × 配准代价] 做小网格搜索，
#       用 T1 mask 的 Dice 选最优，再统一生成 FA/MD/b0→T1→NMT 与 QC 图。
# 与 06 的差别：
#   - 不假设 SESSION_ORIENT_REFIT 固定；对比 ""(纯 LPI) 与 RIP 两种统一策略
#   - 搜索在 1mm 降采样 T1 上做（快、稳），胜出矩阵按 DICOM 坐标在全分辨率上应用
#   - 全部结果落 align_aw/，搜索明细在 align_aw/search/
#
# 用法:
#   SUBJ=sub-100308 SES=ses-post5m OUT_TAG=100308/ses-post5m bash project_4/scripts/06b_dwi2t1_search.sh
set -euo pipefail
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

AW="${ANAT_DIR}/${SUBJ}_aw"
QC="${DWI_ALIGN_DIR}"
SEARCH="${QC}/search"
LOG="${LOG_DIR}/06b_dwi2t1_search_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "${SEARCH}" "${LOG_DIR}"

for f in "${DWI_DIR}/mean_b0.nii.gz" "${DWI_DIR}/dti_fa.nii.gz" "${DWI_DIR}/dti_md.nii.gz" "${DWI_DIR}/dwi_mask.nii.gz"; do
  [ -f "${f}" ] || { echo "ERROR: 缺少 ${f}" >&2; exit 1; }
done
ANAT_NSU="$(ls "${AW}"/*_anat_nsu.nii.gz 2>/dev/null | grep -v warp | head -1)"
AFF="$(ls "${AW}"/*_composite_linear_to_template.1D | head -1)"
NLW="$(ls "${AW}"/*_shft_WARP.nii.gz | head -1)"
T1MASK="$(ls "${AW}"/*_anat_mask.nii.gz 2>/dev/null | head -1 || true)"
[ -n "${ANAT_NSU}" ] && [ -f "${AFF}" ] && [ -f "${NLW}" ] || {
  echo "ERROR: AW 不完整（nsu/composite_linear/shft_WARP）: ${AW}" >&2; exit 1; }

{
  echo "==== 06b dwi2t1 search ${SUBJ} ${SES} ===="
  echo "AW=${AW}"
  echo "search: orient x cost -> Dice(T1 mask)"
} | tee "${LOG}"

docker_afni bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}
AW=/opt/out/anat_aw/'"${SUBJ}"'_aw
DWI=/opt/out/dwi
QC=/opt/out/dwi/align_aw
SEARCH=${QC}/search
BASE=/opt/nmt/NMT_v2.1_sym_05mm_SS.nii.gz
mkdir -p "${SEARCH}"
cd "${SEARCH}"

ANAT_SS=$(ls ${AW}/*_anat_nsu.nii.gz | grep -v warp | head -1)
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)
T1MASK=$(ls ${AW}/*_anat_mask.nii.gz 2>/dev/null | head -1 || true)

# ---- 1) 朝向统一：T1 nsu/mask -> LPI（与 DWI reor 同规则）----
ORI=$(3dinfo -orient "${ANAT_SS}" | tr -d "\r")
if [ "${ORI}" != "LPI" ]; then
  echo "NOTE: ANAT_SS orient=${ORI} -> resample LPI"
  3dresample -overwrite -orient LPI -prefix ${SEARCH}/anat_nsu_LPI.nii.gz -input "${ANAT_SS}"
  ANAT_SS=${SEARCH}/anat_nsu_LPI.nii.gz
fi
if [ -n "${T1MASK}" ] && [ -f "${T1MASK}" ]; then
  MORI=$(3dinfo -orient "${T1MASK}" | tr -d "\r")
  if [ "${MORI}" != "LPI" ]; then
    3dresample -overwrite -orient LPI -prefix ${SEARCH}/anat_mask_LPI.nii.gz -input "${T1MASK}"
    T1MASK=${SEARCH}/anat_mask_LPI.nii.gz
  fi
  3dcalc -overwrite -a "${T1MASK}" -expr "step(a)" -prefix ${SEARCH}/t1_mask_bin.nii.gz
else
  3dautomask -overwrite -prefix ${SEARCH}/t1_mask_bin.nii.gz "${ANAT_SS}"
fi

# 1mm 降采样搜索底板（矩阵是 DICOM->DICOM，可直接用于全分辨率应用）
3dresample -overwrite -dxyz 1 1 1 -prefix ${SEARCH}/anat_1mm.nii.gz -input "${ANAT_SS}"
3dresample -overwrite -dxyz 1 1 1 -prefix ${SEARCH}/t1mask_1mm.nii.gz -input ${SEARCH}/t1_mask_bin.nii.gz
3dcalc -overwrite -a ${SEARCH}/t1mask_1mm.nii.gz -expr "step(a-0.5)" -prefix ${SEARCH}/t1mask_1mm_bin.nii.gz

# ---- 2) DWI reor（与 06 相同的 deoblique->LPI[->refit]）----
reor() {  # $1 in $2 out；用全局 ORIREF 决定是否 3drefit
  local in=$1 out=$2
  3dWarp -overwrite -deoblique -prefix ${SEARCH}/_deob.nii.gz "${in}"
  3dresample -overwrite -orient LPI -prefix ${SEARCH}/_lpi.nii.gz -input ${SEARCH}/_deob.nii.gz
  if [ -n "${ORIREF:-}" ]; then
    3dcopy -overwrite ${SEARCH}/_lpi.nii.gz ${SEARCH}/_refit.nii.gz
    3drefit -orient ${ORIREF} ${SEARCH}/_refit.nii.gz
    3dresample -overwrite -orient LPI -prefix "${out}" -input ${SEARCH}/_refit.nii.gz
  else
    3dcopy -overwrite ${SEARCH}/_lpi.nii.gz "${out}"
  fi
}

echo "==== 2) 朝向 x 代价 网格搜索 ===="
: > ${SEARCH}/search_results.tsv
printf "orient_refit\tcost\tdice\n" >> ${SEARCH}/search_results.tsv

for ORIREF in "" "RIP"; do
  # 每种朝向统一各重做一次 reor
  reor ${DWI}/mean_b0.nii.gz ${SEARCH}/b0_reor_${ORIREF:-LPI}.nii.gz
  3dcalc -overwrite -a ${DWI}/dwi_mask.nii.gz -expr "step(a-0.5)" -prefix ${SEARCH}/mask_r0.nii.gz
  3dWarp -overwrite -deoblique -prefix ${SEARCH}/mask_deob.nii.gz ${SEARCH}/mask_r0.nii.gz
  3dresample -overwrite -orient LPI -prefix ${SEARCH}/mask_lpi.nii.gz -input ${SEARCH}/mask_deob.nii.gz
  if [ -n "${ORIREF}" ]; then
    3dcopy -overwrite ${SEARCH}/mask_lpi.nii.gz ${SEARCH}/mask_refit.nii.gz
    3drefit -orient ${ORIREF} ${SEARCH}/mask_refit.nii.gz
    3dresample -overwrite -orient LPI -prefix ${SEARCH}/mask_reor_${ORIREF}.nii.gz -input ${SEARCH}/mask_refit.nii.gz
  else
    3dcopy -overwrite ${SEARCH}/mask_lpi.nii.gz ${SEARCH}/mask_reor_LPI.nii.gz
  fi
  MASK=${SEARCH}/mask_reor_${ORIREF:-LPI}.nii.gz
  B0=${SEARCH}/b0_reor_${ORIREF:-LPI}.nii.gz

  for COST in lpc+ZZ lpa+ZZ mi; do
    TAG="${ORIREF:-none}_${COST}"
    echo "---- try ${TAG} ----"
    set +e
    3dAllineate -overwrite \
      -base ${SEARCH}/anat_1mm.nii.gz \
      -source "${B0}" \
      -prefix ${SEARCH}/b0_al_${TAG}.nii.gz \
      -1Dmatrix_save ${SEARCH}/mat_${TAG}.aff12.1D \
      -cost ${COST} -warp affine_general -cmass \
      -twopass -twoblur 3 -fineblur 1 \
      -maxrot 60 -maxshf 50 -source_automask+2 \
      -final NN > ${SEARCH}/al_${TAG}.log 2>&1
    rc=$?
    set -e
    if [ ${rc} -ne 0 ] || [ ! -s ${SEARCH}/mat_${TAG}.aff12.1D ]; then
      echo -e "${ORIREF:-none}\t${COST}\tFAIL" >> ${SEARCH}/search_results.tsv
      continue
    fi
    3dAllineate -overwrite \
      -base ${SEARCH}/anat_1mm.nii.gz \
      -source "${MASK}" \
      -1Dmatrix_apply ${SEARCH}/mat_${TAG}.aff12.1D \
      -prefix ${SEARCH}/mask_al_${TAG}.nii.gz -master BASE -final NN >> ${SEARCH}/al_${TAG}.log 2>&1
    3dcalc -overwrite -a ${SEARCH}/mask_al_${TAG}.nii.gz -expr "step(a-0.5)" \
      -prefix ${SEARCH}/mask_al_${TAG}_bin.nii.gz
    ov=$(3dBrickStat -non-zero -count -mask ${SEARCH}/mask_al_${TAG}_bin.nii.gz ${SEARCH}/t1mask_1mm_bin.nii.gz | tr -d "\r")
    na=$(3dBrickStat -non-zero -count ${SEARCH}/mask_al_${TAG}_bin.nii.gz | tr -d "\r")
    nb=$(3dBrickStat -non-zero -count ${SEARCH}/t1mask_1mm_bin.nii.gz | tr -d "\r")
    dice=$(awk -v ov="${ov:-0}" -v na="${na:-0}" -v nb="${nb:-0}" "BEGIN{ if(na+nb==0){print 0} else {printf \"%.4f\", 2*ov/(na+nb)} }")
    echo -e "${ORIREF:-none}\t${COST}\t${dice}" >> ${SEARCH}/search_results.tsv
    echo "  ${TAG}: dice=${dice}"
  done
done

echo "==== 3) 选最优 ===="
BEST=$(awk -F"\t" "NR>1 && \$3+0>0 {print \$3\"\t\"\$1\"\t\"\$2}" ${SEARCH}/search_results.tsv | sort -rn | head -1)
BEST_DICE=$(echo "${BEST}" | cut -f1)
BEST_ORI=$(echo "${BEST}" | cut -f2)
BEST_COST=$(echo "${BEST}" | cut -f3)
BEST_TAG="${BEST_ORI}_${BEST_COST}"
echo "BEST: orient=${BEST_ORI} cost=${BEST_COST} dice=${BEST_DICE}"
cp -f ${SEARCH}/mat_${BEST_TAG}.aff12.1D ${QC}/dwi2t1.aff12.1D
cat_matvec ${QC}/dwi2t1.aff12.1D -I > ${QC}/t12dwi.aff12.1D
echo -e "best_orient\t${BEST_ORI}\nbest_cost\t${BEST_COST}\nbest_dice_1mm\t${BEST_DICE}" > ${SEARCH}/best_choice.tsv

# ---- 4) 全分辨率应用：FA/MD/b0/mask -> T1 ----
echo "==== 4) 全分辨率 FA/MD/b0/mask -> T1 ===="
# 全分辨率 reor（按最优朝向）
ORIREF="${BEST_ORI}"
[ "${ORIREF}" = "none" ] && ORIREF=""
reor ${DWI}/mean_b0.nii.gz ${QC}/mean_b0_reor.nii.gz
reor ${DWI}/dti_fa.nii.gz  ${QC}/dti_fa_reor.nii.gz
reor ${DWI}/dti_md.nii.gz  ${QC}/dti_md_reor.nii.gz
reor ${DWI}/dwi_mask.nii.gz ${QC}/dwi_mask_reor_raw.nii.gz NN
3dcalc -overwrite -a ${QC}/dwi_mask_reor_raw.nii.gz -expr "step(a-0.5)" -prefix ${QC}/dwi_mask_reor.nii.gz

3dAllineate -overwrite -base "${ANAT_SS}" -source ${QC}/mean_b0_reor.nii.gz \
  -1Dmatrix_apply ${QC}/dwi2t1.aff12.1D -prefix ${QC}/mean_b0_in_t1.nii.gz \
  -master BASE -final wsinc5
for f in dti_fa dti_md; do
  3dAllineate -overwrite -base "${ANAT_SS}" -source ${QC}/${f}_reor.nii.gz \
    -1Dmatrix_apply ${QC}/dwi2t1.aff12.1D -prefix ${QC}/${f}_in_t1.nii.gz \
    -master BASE -final wsinc5
done
3dAllineate -overwrite -base "${ANAT_SS}" -source ${QC}/dwi_mask_reor.nii.gz \
  -1Dmatrix_apply ${QC}/dwi2t1.aff12.1D -prefix ${QC}/dwi_mask_in_t1.nii.gz \
  -master BASE -final NN
3dcalc -overwrite -a ${QC}/dwi_mask_in_t1.nii.gz -expr "step(a-0.5)" -prefix ${QC}/dwi_mask_in_t1_bin.nii.gz

# ---- 5) 全分辨率 Dice ----
ov=$(3dBrickStat -non-zero -count -mask ${QC}/dwi_mask_in_t1_bin.nii.gz ${SEARCH}/t1_mask_bin.nii.gz | tr -d "\r")
na=$(3dBrickStat -non-zero -count ${QC}/dwi_mask_in_t1_bin.nii.gz | tr -d "\r")
nb=$(3dBrickStat -non-zero -count ${SEARCH}/t1_mask_bin.nii.gz | tr -d "\r")
dice=$(awk -v ov="${ov:-0}" -v na="${na:-0}" -v nb="${nb:-0}" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
{
  echo "overlap_voxels=${ov}"
  echo "dwi_mask_voxels=${na}"
  echo "t1_mask_voxels=${nb}"
  echo "Dice_dwi_vs_t1=${dice}"
  echo "best_orient=${BEST_ORI} best_cost=${BEST_COST} dice_1mm=${BEST_DICE}"
} | tee ${QC}/dice_dwi_t1.txt

# ---- 6) FA/MD/b0 -> NMT ----
echo "==== 6) -> NMT ===="
for f in dti_fa dti_md mean_b0; do
  3dNwarpApply -overwrite -nwarp "${NLW} ${AFF}" \
    -source ${QC}/${f}_in_t1.nii.gz -master ${BASE} -interp wsinc5 \
    -prefix ${QC}/${f}_in_nmt.nii.gz
done

# ---- 7) QC 图 ----
echo "==== 7) QC ===="
@chauffeur_afni -ulay ${QC}/mean_b0_reor.nii.gz -olay "${ANAT_SS}" \
  -prefix ${QC}/qc_b0_t1_before_al -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay "${ANAT_SS}" -olay ${QC}/mean_b0_in_t1.nii.gz \
  -prefix ${QC}/qc_b0_on_t1 -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay "${ANAT_SS}" -olay ${QC}/dti_fa_in_t1.nii.gz \
  -prefix ${QC}/qc_fa_on_t1 -func_range 0.6 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay "${ANAT_SS}" -olay ${QC}/dwi_mask_in_t1_bin.nii.gz \
  -prefix ${QC}/qc_dwimask_on_t1 -func_range 1 -cbar Reds_and_Blues_Inv \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${BASE} -olay ${QC}/dti_fa_in_nmt.nii.gz \
  -prefix ${QC}/qc_fa_on_nmt -func_range 0.6 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 06b 完成 ===="
cat ${QC}/dice_dwi_t1.txt
ls ${QC}/dti_fa_in_t1.nii.gz ${QC}/dti_fa_in_nmt.nii.gz ${QC}/dwi2t1.aff12.1D
' 2>&1 | tee -a "${LOG}"

echo "搜索明细: ${SEARCH}/search_results.tsv"
echo "QC: ${QC}"
