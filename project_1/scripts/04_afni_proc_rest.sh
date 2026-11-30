#!/usr/bin/env bash
# 猕猴静息态：afni_proc.py（体素级，含平滑）
# 依赖: 03_animal_warper.sh 输出
# 参考: https://afni.nimh.nih.gov/pub/dist/doc/htmldoc/nonhuman/macaque_demos/demo_rest_fmri.html
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MSYS_NO_PATHCONV=1

SUBJ="sub-1908021"
OUT_HOST="${PROJ}/derivatives/func_rest"
mkdir -p "${OUT_HOST}"

AW_DIR="${PROJ}/derivatives/anat_aw/${SUBJ}_aw"
if [ ! -d "${AW_DIR}" ]; then
  echo "ERROR: 请先运行 03_animal_warper.sh（缺少 ${AW_DIR}）" >&2
  exit 1
fi

docker run --rm \
  -v "${PROJ}:/opt/workspace" \
  -w /opt/workspace/derivatives/func_rest \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-4}

SUBJ=sub-1908021
SES=ses-01
EPI=/opt/workspace/data/${SUBJ}/${SES}/func/${SUBJ}_${SES}_task-rest_bold.nii.gz
AW=/opt/workspace/derivatives/anat_aw/${SUBJ}_aw
NMT_ROOT=""
if [ -f /opt/workspace/atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm/NMT_v2.0_sym_05mm_SS.nii.gz ]; then
  NMT_ROOT=/opt/workspace/atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm
elif [ -f /opt/workspace/atlas/NMT_v2.0_sym/NMT_v2.0_sym/NMT_v2.0_sym_SS.nii.gz ]; then
  NMT_ROOT=/opt/workspace/atlas/NMT_v2.0_sym/NMT_v2.0_sym
else
  NMT_ROOT=$(find /opt/workspace/atlas -type f -name "NMT_*_SS.nii.gz" | head -1 | xargs -r dirname)
fi
BASE=$(ls ${NMT_ROOT}/NMT_*_SS.nii.gz | head -1)

# animal_warper 输出命名：*_ns.nii.gz / *_warp2std_nsu.nii.gz / *_composite_linear_to_template.1D / *_shft_WARP.nii.gz
ANAT_SS=$(ls ${AW}/*_ns.nii.gz | grep -v warp | head -1)
WARP2STD=$(ls ${AW}/*_warp2std_nsu.nii.gz | head -1)
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)

echo "BASE=${BASE}"
echo "ANAT_SS=${ANAT_SS}"
echo "WARP2STD=${WARP2STD}"
echo "AFF=${AFF}"
echo "NLW=${NLW}"
ls ${AW} | head -60

# 复用 @animal_warper 的非线性配准（-tlrc_NL_warped_dsets）
afni_proc.py \
  -subj_id ${SUBJ}.rest \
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
  -html_review_style pythonic \
  -execute

echo "==== afni_proc 完成 ===="
ls -la ${SUBJ}.rest.results | head -40
'
