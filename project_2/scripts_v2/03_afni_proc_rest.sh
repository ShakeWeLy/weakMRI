#!/usr/bin/env bash
# 猕猴静息态 AP（体素级，含平滑）— 对应 demo do_20_ap_vox.tcsh
# 解剖依赖: scripts_v2/02（rigid+cm），复用其非线性 warp 到 NMT
# 预处理参数沿用 scripts/04_afni_proc_rest.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
export MSYS_NO_PATHCONV=1

OUT_HOST="${PROJ}/${FUNC_REL}"
AW_DIR="${PROJ}/${AW_REL}/${SUBJ}_aw"
mkdir -p "${OUT_HOST}"

if [ ! -d "${AW_DIR}" ]; then
  echo "ERROR: 请先运行 scripts_v2/02_animal_warper_rigid_cm.sh（缺少 ${AW_DIR}）" >&2
  exit 1
fi

docker run --rm \
  -v "${PROJ}:/opt/workspace" \
  -w /opt/workspace/${FUNC_REL} \
  -e SUBJ="${SUBJ}" \
  -e SES="${SES}" \
  -e AW_REL="${AW_REL}" \
  -e FUNC_REL="${FUNC_REL}" \
  -e REST_ID="${REST_ID}" \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-4}

EPI=/opt/workspace/data/${SUBJ}/${SES}/func/${SUBJ}_${SES}_task-rest_bold.nii.gz
AW=/opt/workspace/${AW_REL}/${SUBJ}_aw
NMT_ROOT=""
if [ -f /opt/workspace/atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm/NMT_v2.0_sym_05mm_SS.nii.gz ]; then
  NMT_ROOT=/opt/workspace/atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm
elif [ -f /opt/workspace/atlas/NMT_v2.0_sym/NMT_v2.0_sym/NMT_v2.0_sym_SS.nii.gz ]; then
  NMT_ROOT=/opt/workspace/atlas/NMT_v2.0_sym/NMT_v2.0_sym
else
  NMT_ROOT=$(find /opt/workspace/atlas -type f -name "NMT_*_SS.nii.gz" | head -1 | xargs -r dirname)
fi
BASE=$(ls ${NMT_ROOT}/NMT_*_SS.nii.gz | head -1)

# demo 20 用 nsu；没有则退回 ns
ANAT_SS=$(ls ${AW}/*_nsu.nii.gz 2>/dev/null | grep -v warp | head -1)
if [ -z "${ANAT_SS}" ]; then
  ANAT_SS=$(ls ${AW}/*_ns.nii.gz | grep -v warp | head -1)
fi
WARP2STD=$(ls ${AW}/*_warp2std_nsu.nii.gz | head -1)
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)

echo "BASE=${BASE}"
echo "ANAT_SS=${ANAT_SS}"
echo "WARP2STD=${WARP2STD}"
echo "AFF=${AFF}"
echo "NLW=${NLW}"
ls ${AW} | head -60

set +e
afni_proc.py \
  -subj_id ${REST_ID} \
  -dsets ${EPI} \
  -copy_anat ${ANAT_SS} \
  -anat_has_skull no \
  -blocks despike tshift align tlrc volreg blur mask scale regress \
  -radial_correlate_blocks tcat volreg \
  -tcat_remove_first_trs 4 \
  -align_unifize_epi local \
  -align_opts_aea -cost lpc+ZZ -giant_move -check_flip \
  -tlrc_base ${BASE} \
  -tlrc_NL_warp \
  -tlrc_NL_warped_dsets ${WARP2STD} ${AFF} ${NLW} \
  -volreg_align_to MIN_OUTLIER \
  -volreg_align_e2a \
  -volreg_tlrc_warp \
  -volreg_warp_dxyz 1.5 \
  -blur_size 2.0 \
  -mask_epi_anat yes \
  -regress_motion_per_run \
  -regress_censor_motion 0.2 \
  -regress_censor_outliers 0.05 \
  -regress_apply_mot_types demean deriv \
  -regress_est_blur_epits \
  -regress_est_blur_errts \
  -html_review_style basic \
  -execute
AP_EXIT=$?
set -e
if [ "${AP_EXIT}" -ne 0 ]; then
  if ls ${REST_ID}.results/errts*.+tlrc.HEAD >/dev/null 2>&1; then
    echo "WARNING: afni_proc 退出码 ${AP_EXIT}，但 errts 已生成，视为成功" >&2
  else
    exit "${AP_EXIT}"
  fi
fi

echo "==== afni_proc 完成 ===="
ls -la ${REST_ID}.results | head -40
echo "结果: ${FUNC_REL}/${REST_ID}.results/"
echo "  errts*.+tlrc   QC_${REST_ID}/   out.ss_review*.txt"
'
