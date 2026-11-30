#!/usr/bin/env bash
# V6 DWI QC：DWI → T1(nsu) → NMT；补全 RD 与 NMT 段 QC
# 依赖: 05_dwi_mrtrix.sh + 02_animal_warper.sh（AW 的 AFF/NLW；不必重跑 AP）
#
#   SUBJ=sub-16093 SES=ses-01 bash scripts_v6/06_dwi_qc_aw.sh
#
# 链路：
#   1) b0/FA/MD/RD/mask 与 T1 同一套 deoblique/RIP
#   2) b0 → T1（lpc+ZZ）；指标/mask 套用同一矩阵
#   3) Dice(DWI mask, T1 mask)
#   4) FA/MD/RD/b0/mask → NMT（AW 的 NLW+AFF）
#   5) Dice(DWI mask@NMT, NMT brainmask) + chauffeur QC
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
  echo "ERROR: 请先跑 scripts_v6/02_animal_warper.sh（缺少 ${AW_DIR}）" >&2
  exit 1
fi
for need in mean_b0 dti_fa dti_md dti_ad dti_rd dwi_mask; do
  if [ ! -f "${DWI_OUT}/${need}.nii.gz" ]; then
    echo "ERROR: 请先跑 scripts_v6/05_dwi_mrtrix.sh（缺少 ${need}.nii.gz）" >&2
    exit 1
  fi
done

echo "==== V6 DWI QC ${SUBJ} ${SES} ===="
echo "DWI: ${DWI_OUT}"
echo "AW:  ${AW_DIR}"
echo "orient_refit: ${SESSION_ORIENT_REFIT:-none}"
echo "输出: ${QC_HOST}"

mkdir -p "${QC_HOST}"

docker_afni \
  -e SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT:-}" \
  -e REUSE_DWI_ALIGN_FROM="${REUSE_DWI_ALIGN_FROM:-}" \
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
NMTMASK=${NMT}/NMT_v2.1_sym_05mm_brainmask.nii.gz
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
echo "NMTMASK=${NMTMASK}"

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
reorient_vol ${DWI}/dti_rd.nii.gz  ${QC}/dti_rd_reor.nii.gz
reorient_vol ${DWI}/dti_ad.nii.gz  ${QC}/dti_ad_reor.nii.gz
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

echo "==== 3) FA / MD / RD / mask → T1 ===="
for f in dti_fa dti_md dti_ad dti_rd dwi_mask; do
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

echo "==== 6) 组织 / 脑叶 ROI 的 FA、MD、RD（DWI reor 空间）===="
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,4)" -prefix ${QC}/mask_WM_dwi.nii.gz
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,2)" -prefix ${QC}/mask_GM_dwi.nii.gz
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,3)" -prefix ${QC}/mask_scGM_dwi.nii.gz
3dcalc -overwrite -a ${QC}/SEG_in_dwi.nii.gz -expr "equals(a,1)" -prefix ${QC}/mask_CSF_dwi.nii.gz

{
  echo "# tissue FA/MD/RD in DWI reor space (SEG NN from AW nsu T1)"
  echo "# label  mean  median  std  nzvoxels"
  for lab in WM GM scGM CSF; do
    m=${QC}/mask_${lab}_dwi.nii.gz
    fa_line=$(3dROIstats -quiet -nzmean -nzmedian -nzsigma -nzvoxels -mask ${m} ${QC}/dti_fa_reor.nii.gz)
    md_line=$(3dROIstats -quiet -nzmean -nzmedian -nzsigma -nzvoxels -mask ${m} ${QC}/dti_md_reor.nii.gz)
    rd_line=$(3dROIstats -quiet -nzmean -nzmedian -nzsigma -nzvoxels -mask ${m} ${QC}/dti_rd_reor.nii.gz)
    echo "FA_${lab}  ${fa_line}"
    echo "MD_${lab}  ${md_line}"
    echo "RD_${lab}  ${rd_line}"
  done
  echo
  echo "# CHARM level-0 lobes (1 Frontal, 90 Parietal, 138 Temporal, 231 Occipital)"
  echo "FA_CHARM00"
  3dROIstats -nzmean -nzmedian -nzvoxels -mask ${QC}/CHARM00_in_dwi.nii.gz ${QC}/dti_fa_reor.nii.gz
  echo "MD_CHARM00"
  3dROIstats -nzmean -nzmedian -nzvoxels -mask ${QC}/CHARM00_in_dwi.nii.gz ${QC}/dti_md_reor.nii.gz
  echo "RD_CHARM00"
  3dROIstats -nzmean -nzmedian -nzvoxels -mask ${QC}/CHARM00_in_dwi.nii.gz ${QC}/dti_rd_reor.nii.gz
} | tee ${QC}/stats_roi_fa_md_rd.txt
# 兼容旧文件名
cp -f ${QC}/stats_roi_fa_md_rd.txt ${QC}/stats_roi_fa_md.txt

echo "==== 7) FA/MD/RD/b0/mask → NMT（复用 AW 的 NLW + AFF）===="
for f in dti_fa dti_md dti_ad dti_rd mean_b0; do
  3dNwarpApply -overwrite \
    -nwarp "${NLW} ${AFF}" \
    -source ${QC}/${f}_in_t1.nii.gz \
    -master ${BASE} \
    -interp wsinc5 \
    -prefix ${QC}/${f}_in_nmt.nii.gz
done
3dNwarpApply -overwrite \
  -nwarp "${NLW} ${AFF}" \
  -source ${QC}/dwi_mask_in_t1_bin.nii.gz \
  -master ${BASE} \
  -interp NN \
  -prefix ${QC}/dwi_mask_in_nmt.nii.gz
3dcalc -overwrite -a ${QC}/dwi_mask_in_nmt.nii.gz -expr "step(a-0.5)" \
  -prefix ${QC}/dwi_mask_in_nmt_bin.nii.gz

echo "==== 7b) Dice: DWI mask@NMT vs NMT brainmask ===="
if [ -f "${NMTMASK}" ]; then
  3dcalc -overwrite -a ${NMTMASK} -expr "step(a)" -prefix ${QC}/nmt_mask_bin.nii.gz
  ov=$(3dBrickStat -non-zero -count -mask ${QC}/dwi_mask_in_nmt_bin.nii.gz ${QC}/nmt_mask_bin.nii.gz | awk "{print \$1}")
  na=$(3dBrickStat -non-zero -count ${QC}/dwi_mask_in_nmt_bin.nii.gz | awk "{print \$1}")
  nb=$(3dBrickStat -non-zero -count ${QC}/nmt_mask_bin.nii.gz | awk "{print \$1}")
  dice=$(awk -v ov="$ov" -v na="$na" -v nb="$nb" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
  {
    echo "overlap_voxels=${ov}"
    echo "dwi_mask_nmt_voxels=${na}"
    echo "nmt_mask_voxels=${nb}"
    echo "Dice_dwi_vs_nmt=${dice}"
  } | tee ${QC}/dice_dwi_nmt.txt
  echo "Dice(DWI mask@NMT, NMT brainmask)=${dice}"
else
  echo "WARNING: 无 NMT brainmask，跳过 NMT Dice" >&2
fi

echo "==== 8) @chauffeur_afni QC（T1 段 + NMT 段）===="
# --- T1 ---
@chauffeur_afni -ulay ${ANAT_SS} -olay ${QC}/mean_b0_in_t1.nii.gz \
  -prefix ${QC}/qc_b0_on_t1 \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${ANAT_SS} -olay ${QC}/dti_fa_in_t1.nii.gz \
  -prefix ${QC}/qc_fa_on_t1 \
  -func_range 0.6 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${ANAT_SS} -olay ${QC}/dti_md_in_t1.nii.gz \
  -prefix ${QC}/qc_md_on_t1 \
  -func_range 0.0015 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${ANAT_SS} -olay ${QC}/dti_rd_in_t1.nii.gz \
  -prefix ${QC}/qc_rd_on_t1 \
  -func_range 0.0015 -cbar hot_col \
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

# --- NMT ---
@chauffeur_afni -ulay ${BASE} -olay ${QC}/mean_b0_in_nmt.nii.gz \
  -prefix ${QC}/qc_b0_on_nmt \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${BASE} -olay ${QC}/dti_fa_in_nmt.nii.gz \
  -prefix ${QC}/qc_fa_on_nmt \
  -func_range 0.6 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${BASE} -olay ${QC}/dti_md_in_nmt.nii.gz \
  -prefix ${QC}/qc_md_on_nmt \
  -func_range 0.0015 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${BASE} -olay ${QC}/dti_rd_in_nmt.nii.gz \
  -prefix ${QC}/qc_rd_on_nmt \
  -func_range 0.0015 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${BASE} -olay ${QC}/dwi_mask_in_nmt_bin.nii.gz \
  -prefix ${QC}/qc_dwimask_on_nmt \
  -func_range 1 -cbar Reds_and_Blues_Inv \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 9) CHARM@NMT ROI 统计 → CSV（方案 B：指标已在 NMT）===="
CHARM_NMT=$(ls ${AW}/CHARM_in_NMT*.nii.gz 2>/dev/null | head -1)
if [ -z "${CHARM_NMT}" ] || [ ! -f "${CHARM_NMT}" ]; then
  echo "WARNING: 无 CHARM_in_NMT，跳过 NMT ROI CSV" >&2
else
  # brick0 = CHARM level-1 / 叶级：1 Frontal, 90 Parietal, 138 Temporal, 231 Occipital
  3dTcat -overwrite -prefix ${QC}/CHARM00_nmt.nii.gz "${CHARM_NMT}[0]"
  for metric in fa md ad rd; do
    3dcalc -overwrite \
      -a ${QC}/dti_${metric}_in_nmt.nii.gz \
      -b ${QC}/dwi_mask_in_nmt_bin.nii.gz \
      -expr "a*step(b)" \
      -prefix ${QC}/dti_${metric}_in_nmt_masked.nii.gz
  done
  {
    echo "subj,ses,metric,roi_id,roi_name,nzmean,nzvoxels"
    for metric in FA MD AD RD; do
      m=$(echo "${metric}" | tr "A-Z" "a-z")
      # 逐 ROI 提取，保证 CSV 稳定（L0: 1/90/138/231）
      for rid in 1 90 138 231; do
        case "${rid}" in
          1)   rname=Frontal ;;
          90)  rname=Parietal ;;
          138) rname=Temporal ;;
          231) rname=Occipital ;;
          *)   rname=ROI${rid} ;;
        esac
        3dcalc -overwrite -a ${QC}/CHARM00_nmt.nii.gz -expr "equals(a,${rid})" \
          -prefix ${QC}/tmp_roi_${rid}.nii.gz
        vals=$(3dROIstats -quiet -nzmean -nzvoxels \
          -mask ${QC}/tmp_roi_${rid}.nii.gz \
          ${QC}/dti_${m}_in_nmt_masked.nii.gz)
        # quiet 输出: Mean  NZMean  NZcount  → 用 NZMean + NZcount
        mean=$(echo "${vals}" | awk "{print \$2}")
        nvox=$(echo "${vals}" | awk "{print \$3}")
        echo "${SUBJ},${SES},${metric},${rid},${rname},${mean},${nvox}"
      done
    done
  } | tee ${QC}/stats_charm_l0_nmt.csv
  rm -f ${QC}/tmp_roi_*.nii.gz
  echo "CHARM L0 CSV: ${QC}/stats_charm_l0_nmt.csv"
fi

echo "==== V6 DWI QC 完成 ===="
ls ${QC}/mean_b0_in_t1.nii.gz \
   ${QC}/dti_fa_in_t1.nii.gz ${QC}/dti_rd_in_t1.nii.gz \
   ${QC}/dti_fa_in_nmt.nii.gz ${QC}/dti_rd_in_nmt.nii.gz \
   ${QC}/mean_b0_in_nmt.nii.gz ${QC}/dwi_mask_in_nmt_bin.nii.gz
ls ${QC}/qc_*.png 2>/dev/null | head -40
ls ${QC}/stats_charm_l0_nmt.csv 2>/dev/null || true
'

echo "QC 输出: ${QC_HOST}"
echo "--- Dice T1 ---"
cat "${QC_HOST}/dice_dwi_t1.txt" 2>/dev/null || true
echo "--- Dice NMT ---"
cat "${QC_HOST}/dice_dwi_nmt.txt" 2>/dev/null || true
echo "ROI 统计: ${QC_HOST}/stats_roi_fa_md_rd.txt"
echo "CHARM L0: ${QC_HOST}/stats_charm_l0_nmt.csv"
echo "下一步: bash scripts_v6/07_tractography.sh"
