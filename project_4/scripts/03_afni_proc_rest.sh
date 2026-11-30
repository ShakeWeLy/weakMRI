#!/usr/bin/env bash
# 03：术前 REST afni_proc（AP），朝向与 01 的 T1 相同
#   tshift 在原生空间做完 → deoblique → LPI → RIP → LPI → afni_proc
# 依赖: 00（REST nifti）、01（AW）
# 输出: E:/MRI/project_4/150222_pre/func_rest/
#
#   bash project_4/scripts/03_afni_proc_rest.sh
#   FORCE=1 bash project_4/scripts/03_afni_proc_rest.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
mkdir_out
ensure_atlas

EPI_BASH="${NIFTI_DIR}/${SUBJ}_${SES}_task-rest_bold.nii.gz"
AW_BASH="${ANAT_DIR}/${SUBJ}_aw"
AP_RES="${FUNC_DIR}/${REST_ID}.results"
LOG="${LOG_DIR}/03_afni_proc_rest_$(date +%Y%m%d_%H%M%S).log"

if [ ! -f "${EPI_BASH}" ]; then
  echo "ERROR: 缺少 REST，请先运行 00_dicom2nifti.sh: ${EPI_BASH}" >&2
  exit 1
fi
if [ ! -f "${AW_BASH}/${SUBJ}_anat_nsu.nii.gz" ] && [ ! -f "${AW_BASH}/${SUBJ}_anat_ns.nii.gz" ]; then
  echo "ERROR: 缺少 AW，请先运行 01_t1_animal_warper.sh: ${AW_BASH}" >&2
  exit 1
fi
if [ ! -f "${NMT_BASH}/NMT_v2.1_sym_05mm_SS.nii.gz" ]; then
  echo "ERROR: 缺少 NMT: ${NMT_BASH}/NMT_v2.1_sym_05mm_SS.nii.gz" >&2
  exit 1
fi

if [ "${FORCE}" != "1" ] && ls "${AP_RES}"/errts*.HEAD >/dev/null 2>&1; then
  echo "[跳过] AP 已有 errts: ${AP_RES}" | tee -a "${LOG}"
  exit 0
fi

{
  echo "==== 03 AP ${SUBJ} ${SES} ===="
  echo "EPI: ${EPI_BASH}"
  echo "AW:  ${AW_BASH}"
  echo "orient_refit: ${SESSION_ORIENT_REFIT:-none}"
  echo "NT_RM=${NT_RM} BLUR=${BLUR_SIZE} dxyz=${FINAL_DXYZ}"
  echo "输出: ${OUT_HOST}/func_rest/"

  docker_afni bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}
export AFNI_COMPRESSOR=GZIP

EPI=/opt/out/nifti/${SUBJ}_${SES}_task-rest_bold.nii.gz
AW=/opt/out/anat_aw/${SUBJ}_aw
FUNC=/opt/out/func_rest
QC=/opt/out/qc
BASE=/opt/nmt/NMT_v2.1_sym_05mm_SS.nii.gz
WORK=${FUNC}/work
mkdir -p ${WORK} ${QC}
cd ${WORK}

ANAT_SS=$(ls ${AW}/*_nsu.nii.gz 2>/dev/null | grep -v warp | head -1)
ANAT_SS=${ANAT_SS:-$(ls ${AW}/*_ns.nii.gz 2>/dev/null | grep -v warp | head -1)}
WARP2STD=$(ls ${AW}/*_warp2std_nsu.nii.gz 2>/dev/null | head -1)
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)
echo "ANAT_SS=${ANAT_SS}"
echo "WARP2STD=${WARP2STD}"

# 与 01 同一套朝向：deoblique → LPI → refit RIP → LPI
reorient_vol() {
  local in=$1 out=$2
  local stem refit_code
  stem=$(basename "${out}" .nii.gz)
  refit_code=${SESSION_ORIENT_REFIT:-}

  3dWarp -overwrite -deoblique -prefix ${stem}_deob.nii.gz "${in}"
  3dresample -overwrite -orient LPI -prefix ${stem}_lpi.nii.gz -input ${stem}_deob.nii.gz
  if [ -n "${refit_code}" ]; then
    rm -f ${stem}_refit.nii.gz ${stem}_refit.nii
    3dcopy ${stem}_lpi.nii.gz ${stem}_refit.nii.gz
    3drefit -orient ${refit_code} ${stem}_refit.nii.gz
    3dresample -overwrite -orient LPI -prefix "${out}" -input ${stem}_refit.nii.gz
  else
    rm -f "${out}"
    3dcopy ${stem}_lpi.nii.gz "${out}"
  fi
}

echo "==== 1) 去前 ${NT_RM} TR → tshift → 朝向对齐 T1 ===="
3dTcat -overwrite -prefix epi_tcat.nii.gz "${EPI}[${NT_RM}..\$]"
EPI_TS=epi_tshift.nii.gz
3dTshift -overwrite -tzero 0 -quintic -prefix ${EPI_TS} epi_tcat.nii.gz \
  || { echo "WARNING: 3dTshift 失败，用 tcat" >&2; EPI_TS=epi_tcat.nii.gz; }
reorient_vol ${EPI_TS} ${WORK}/epi_for_ap.nii.gz
echo "EPI orient=$(3dinfo -orient ${WORK}/epi_for_ap.nii.gz)  T1=$(3dinfo -orient ${ANAT_SS})"

@chauffeur_afni -ulay ${WORK}/epi_for_ap.nii.gz"[0]" -olay ${ANAT_SS} \
  -prefix ${QC}/func_epi_t1_before_ap \
  -opacity 4 -montx 3 -monty 1 -set_xhairs OFF \
  -label_mode 1 -label_size 3 -do_clean || true

if [ -d ${FUNC}/${REST_ID}.results ]; then
  ts=$(date +%Y%m%d_%H%M%S)
  mv ${FUNC}/${REST_ID}.results ${FUNC}/${REST_ID}.results_OLD_${ts} || true
fi

echo "==== 2) afni_proc.py ===="
cd ${FUNC}
set +e
afni_proc.py \
  -subj_id ${REST_ID} \
  -dsets ${WORK}/epi_for_ap.nii.gz \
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

if [ "${AP_EXIT}" -ne 0 ] && ! ls ${REST_ID}.results/errts*.HEAD >/dev/null 2>&1; then
  exit "${AP_EXIT}"
fi
[ "${AP_EXIT}" -ne 0 ] && echo "WARNING: afni_proc 退出码 ${AP_EXIT}，但 errts 已生成" >&2

echo "==== 03 AP 完成 ===="
ls ${REST_ID}.results/errts*.HEAD
grep -E "Dice|TSNR|censor|average motion" \
  ${REST_ID}.results/out.ss_review.${REST_ID}.txt 2>/dev/null || true
echo "QC: ${FUNC}/${REST_ID}.results/QC_${REST_ID}/index.html"
'
} 2>&1 | tee "${LOG}"
