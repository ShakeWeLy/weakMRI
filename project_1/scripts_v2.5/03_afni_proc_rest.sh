#!/usr/bin/env bash
# v2.5 AP：官方 MACAQUE_DEMO_REST scripts/do_20_ap_vox.tcsh
# 解剖用 v2.5/v2 的 rigid+cm AW（NMT v2.0）；不做 check_flip
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

OUT_HOST="${PROJ}/${FUNC_REL}"
AW_DIR="${PROJ}/${AW_REL}/${SUBJ}_aw"
mkdir -p "${OUT_HOST}" "${PROJ}/${V25_REL}/logs"

if [ ! -d "${AW_DIR}" ]; then
  echo "ERROR: 请先跑 scripts_v2.5/02_animal_warper.sh（缺少 ${AW_DIR}）" >&2
  exit 1
fi

echo "==== v2.5 AP ${SUBJ} ${SES}（demo do_20_ap_vox）===="
echo "输出: ${OUT_HOST}"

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
export AFNI_COMPRESSOR=GZIP

EPI=/opt/workspace/data/${SUBJ}/${SES}/func/${SUBJ}_${SES}_task-rest_bold.nii.gz
AW=/opt/workspace/${AW_REL}/${SUBJ}_aw
NMT_ROOT=/opt/workspace/atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm
BASE=${NMT_ROOT}/NMT_v2.0_sym_05mm_SS.nii.gz

ANAT_SS=$(ls ${AW}/*_nsu.nii.gz 2>/dev/null | grep -v warp | head -1)
if [ -z "${ANAT_SS}" ]; then
  ANAT_SS=$(ls ${AW}/*_ns.nii.gz | grep -v warp | head -1)
fi
WARP2STD=$(ls ${AW}/*_warp2std_nsu.nii.gz 2>/dev/null | head -1)
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)

echo "BASE=${BASE}"
echo "ANAT_SS=${ANAT_SS}"
echo "WARP2STD=${WARP2STD}"
echo "AFF=${AFF}"
echo "NLW=${NLW}"

if [ -d ${REST_ID}.results ]; then
  ts=$(date +%Y%m%d_%H%M%S)
  mv ${REST_ID}.results ${REST_ID}.results_OLD_${ts}
  echo "已归档旧 results -> ${REST_ID}.results_OLD_${ts}"
fi

set +e
afni_proc.py \
  -subj_id ${REST_ID} \
  -dsets ${EPI} \
  -copy_anat ${ANAT_SS} \
  -anat_has_skull no \
  -anat_uniform_method none \
  -blocks tshift align tlrc volreg blur mask scale regress \
  -radial_correlate_blocks tcat volreg \
  -radial_correlate_opts -sphere_rad 14 \
  -tcat_remove_first_trs 2 \
  -align_unifize_epi yes \
  -align_opts_aea -cost lpc+ZZ -giant_move -cmass cmass -feature_size 0.5 \
  -tlrc_base ${BASE} \
  -tlrc_NL_warp \
  -tlrc_NL_warped_dsets ${WARP2STD} ${AFF} ${NLW} \
  -volreg_align_to MIN_OUTLIER \
  -volreg_align_e2a \
  -volreg_tlrc_warp \
  -volreg_warp_dxyz 1.25 \
  -volreg_compute_tsnr yes \
  -blur_size 2.0 \
  -regress_motion_per_run \
  -regress_apply_mot_types demean deriv \
  -regress_censor_motion 0.1 \
  -regress_censor_outliers 0.02 \
  -regress_est_blur_errts \
  -regress_est_blur_epits \
  -regress_run_clustsim no \
  -html_review_style pythonic \
  -execute
AP_EXIT=$?
set -e

if [ "${AP_EXIT}" -ne 0 ]; then
  if ls ${REST_ID}.results/errts*.HEAD >/dev/null 2>&1; then
    echo "WARNING: afni_proc 退出码 ${AP_EXIT}，但 errts 已生成，视为成功" >&2
  else
    exit "${AP_EXIT}"
  fi
fi

if [ ! -f ${REST_ID}.results/QC_${REST_ID}/index.html ]; then
  echo "WARNING: 缺少 QC HTML，尝试补生成（跳过 check_flip）" >&2
  (
    cd ${REST_ID}.results
    python3 - <<PY
import json
from pathlib import Path
p = Path("out.ss_review_uvars.json")
if p.exists():
    d = json.loads(p.read_text())
    d.pop("flip_check_dset", None)
    d.pop("flip_guess", None)
    Path("out.ss_review_uvars.noflip.json").write_text(json.dumps(d, indent=3) + "\n")
PY
    if [ -f aea_checkflip_results.txt ]; then
      mv -f aea_checkflip_results.txt aea_checkflip_results.txt.broken
    fi
    UVAR=out.ss_review_uvars.json
    [ -f out.ss_review_uvars.noflip.json ] && UVAR=out.ss_review_uvars.noflip.json
    apqc_make_tcsh.py -review_style pythonic -subj_dir . -uvar_json ${UVAR}
    apqc_make_html.py -qc_dir QC_${REST_ID}
    if [ -f aea_checkflip_results.txt.broken ]; then
      mv -f aea_checkflip_results.txt.broken aea_checkflip_results.txt
    fi
  )
fi

echo "==== v2.5 AP 完成 ===="
ls ${REST_ID}.results/errts*.HEAD
if [ -f ${REST_ID}.results/out.ss_review.${REST_ID}.txt ]; then
  grep -E "Dice|TSNR|censor|motion limit|flip" ${REST_ID}.results/out.ss_review.${REST_ID}.txt || true
fi
echo "QC: ${FUNC_REL}/${REST_ID}.results/QC_${REST_ID}/index.html"
'
