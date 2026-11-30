#!/usr/bin/env bash
# V4 AP：demo do_20_ap_vox.tcsh
# 本数据：EPI 与 T1 同一套 deoblique/RIP（V3 只改 T1，e2a 失败）
#         tshift 在原生空间做完再改朝向，避免切片轴被置换
#         -partial_coverage（猕猴 EPI FOV 小于 T1）；不做 check_flip
#
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v4/03_afni_proc_rest.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

ensure_v4_dirs
resolve_epi

AW_DIR="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw"
if [ ! -d "${AW_DIR}" ]; then
  echo "ERROR: 请先跑 scripts_v4/02_animal_warper.sh（缺少 ${AW_DIR}）" >&2
  exit 1
fi
if [ -z "${EPI_RELS}" ]; then
  echo "ERROR: 缺少 REST BOLD: ${PROJ}/data/${SUBJ}/${SES}/func/" >&2
  exit 1
fi

echo "==== V4 AP ${SUBJ} ${SES} ===="
echo "EPI: ${EPI_RELS}"
echo "AW:  ${AW_DIR}"
echo "orient_refit: ${SESSION_ORIENT_REFIT:-none}"
echo "输出: ${OUT_HOST}/${SUBJ}/${SES}/func_rest/"

docker_afni \
  -w /opt/workspace/${FUNC_REL} \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}
export AFNI_COMPRESSOR=GZIP

AW=/opt/workspace/${AW_REL}/${SUBJ}_aw
NMT=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
BASE=${NMT}/NMT_v2.1_sym_05mm_SS.nii.gz
WORK=/opt/workspace/${FUNC_REL}/work
mkdir -p ${WORK}
cd ${WORK}

ANAT_SS=$(ls ${AW}/*_nsu.nii.gz 2>/dev/null | grep -v warp | head -1)
if [ -z "${ANAT_SS}" ]; then
  ANAT_SS=$(ls ${AW}/*_ns.nii.gz | grep -v warp | head -1)
fi
WARP2STD=$(ls ${AW}/*_warp2std_nsu.nii.gz 2>/dev/null | head -1)
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)

echo "ANAT_SS=${ANAT_SS}"
echo "WARP2STD=${WARP2STD}"

reorient_vol() {
  local in=$1 out=$2
  local stem
  stem=$(basename "${out}" .nii.gz)
  3dWarp -overwrite -deoblique -prefix ${stem}_deob.nii.gz "${in}"
  3dresample -overwrite -orient LPI -prefix ${stem}_lpi.nii.gz -input ${stem}_deob.nii.gz
  if [ -n "${SESSION_ORIENT_REFIT}" ]; then
    rm -f ${stem}_refit.nii.gz ${stem}_refit.nii
    3dcopy ${stem}_lpi.nii.gz ${stem}_refit.nii.gz
    3drefit -orient ${SESSION_ORIENT_REFIT} ${stem}_refit.nii.gz
    3dresample -overwrite -orient LPI -prefix "${out}" -input ${stem}_refit.nii.gz
  else
    3dcopy -overwrite ${stem}_lpi.nii.gz "${out}"
  fi
}

echo "==== 1-2) 每段 REST：tcat + tshift + 与 T1 同一套朝向 ===="
DSETS=""
ri=0
for rel in ${EPI_RELS}; do
  ri=$((ri+1))
  echo "---- run ${ri}: ${rel} ----"
  3dTcat -overwrite -prefix epi_tcat_r${ri}.nii.gz /opt/workspace/${rel}"[${NT_RM}..\$]"
  if 3dTshift -overwrite -tzero 0 -quintic -prefix epi_tshift_r${ri}.nii.gz epi_tcat_r${ri}.nii.gz; then
    EPI_TS=epi_tshift_r${ri}.nii.gz
  else
    echo "WARNING: 3dTshift 失败，用 tcat 结果" >&2
    EPI_TS=epi_tcat_r${ri}.nii.gz
  fi
  reorient_vol ${EPI_TS} ${WORK}/epi_for_ap_r${ri}.nii.gz
  DSETS="${DSETS} ${WORK}/epi_for_ap_r${ri}.nii.gz"
done
DSETS="${DSETS# }"
echo "EPI orient=$(3dinfo -orient ${WORK}/epi_for_ap_r1.nii.gz)  T1 nsu=$(3dinfo -orient ${ANAT_SS})"

@chauffeur_afni -ulay ${WORK}/epi_for_ap_r1.nii.gz"[0]" -olay ${ANAT_SS} \
  -prefix /opt/workspace/${FUNC_REL}/qc_epi_t1_before_ap \
  -opacity 4 -montx 3 -monty 1 -set_xhairs OFF \
  -label_mode 1 -label_size 3 -do_clean || true

if [ -d /opt/workspace/${FUNC_REL}/${REST_ID}.results ]; then
  ts=$(date +%Y%m%d_%H%M%S)
  mv /opt/workspace/${FUNC_REL}/${REST_ID}.results \
     /opt/workspace/${FUNC_REL}/${REST_ID}.results_OLD_${ts} || true
fi

echo "==== 3) afni_proc.py（demo + partial_coverage）===="
cd /opt/workspace/${FUNC_REL}
set +e
afni_proc.py \
  -subj_id ${REST_ID} \
  -dsets ${DSETS} \
  -copy_anat ${ANAT_SS} \
  -anat_has_skull no \
  -anat_uniform_method none \
  -blocks align tlrc volreg blur mask scale regress \
  -radial_correlate_blocks tcat volreg \
  -radial_correlate_opts -sphere_rad 14 \
  -tcat_remove_first_trs 0 \
  -align_unifize_epi local \
  -align_opts_aea -cost lpc+ZZ -giant_move \
                  -cmass cmass -feature_size 0.5 -partial_coverage \
  -tlrc_base ${BASE} \
  -tlrc_NL_warp \
  -tlrc_NL_warped_dsets ${WARP2STD} ${AFF} ${NLW} \
  -volreg_align_to MIN_OUTLIER \
  -volreg_align_e2a \
  -volreg_tlrc_warp \
  -volreg_warp_dxyz ${FINAL_DXYZ} \
  -volreg_compute_tsnr yes \
  -blur_size ${BLUR_SIZE} \
  -mask_epi_anat yes \
  -regress_motion_per_run \
  -regress_apply_mot_types demean deriv \
  -regress_censor_motion ${CEN_MOTION} \
  -regress_censor_outliers ${CEN_OUTLIERS} \
  -regress_est_blur_errts \
  -regress_est_blur_epits \
  -regress_run_clustsim no \
  -html_review_style pythonic \
  -execute
AP_EXIT=$?
set -e

if [ "${AP_EXIT}" -ne 0 ]; then
  if ls ${REST_ID}.results/errts*.HEAD >/dev/null 2>&1; then
    echo "WARNING: afni_proc 退出码 ${AP_EXIT}，但 errts 已生成" >&2
  else
    exit "${AP_EXIT}"
  fi
fi

echo "==== V4 AP 完成 ===="
ls ${REST_ID}.results/errts*.HEAD
if [ -f ${REST_ID}.results/out.ss_review.${REST_ID}.txt ]; then
  grep -E "Dice|TSNR|censor|average motion" ${REST_ID}.results/out.ss_review.${REST_ID}.txt || true
fi
echo "QC: ${FUNC_REL}/${REST_ID}.results/QC_${REST_ID}/index.html"
'
