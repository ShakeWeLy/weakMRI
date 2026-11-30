#!/usr/bin/env bash
# 猕猴个体空间静息态（不依赖 NMT，避免 3dSkullStrip）
# 流程：despike → tshift → volreg → blur → mask → scale → regress
# 配准到 NMT 请另跑 03 + 04（需图谱下载完成）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MSYS_NO_PATHCONV=1

SUBJ="sub-1908021"
OUT="${PROJ}/derivatives/func_rest_native"
mkdir -p "${OUT}"

docker run --rm \
  -v "${PROJ}:/opt/workspace" \
  -w /opt/workspace/derivatives/func_rest_native \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-4}

SUBJ=sub-1908021
SES=ses-01
EPI=/opt/workspace/data/${SUBJ}/${SES}/func/${SUBJ}_${SES}_task-rest_bold.nii.gz

# 无 align/tlrc：猕猴不宜用人类 3dSkullStrip；先做稳健的运动校正+回归
afni_proc.py \
  -subj_id ${SUBJ}.rest_native \
  -dsets ${EPI} \
  -blocks despike tshift volreg blur mask scale regress \
  -radial_correlate_blocks tcat volreg \
  -tcat_remove_first_trs 4 \
  -volreg_align_to MIN_OUTLIER \
  -blur_size 2.0 \
  -regress_motion_per_run \
  -regress_censor_motion 0.2 \
  -regress_censor_outliers 0.05 \
  -regress_apply_mot_types demean deriv \
  -regress_est_blur_epits \
  -regress_est_blur_errts \
  -html_review_style pythonic \
  -execute

echo "==== 个体空间静息态完成 ===="
RES=${SUBJ}.rest_native.results
ls -la ${RES} | head -40

ERRTS=$(ls ${RES}/errts.*.HEAD ${RES}/errts.*.nii* 2>/dev/null | head -1)
MASK=$(ls ${RES}/full_mask.*.HEAD ${RES}/mask_epi_anat.*.HEAD ${RES}/full_mask.*.nii* 2>/dev/null | head -1)
MOT=$(ls ${RES}/motion_*enorm.1D ${RES}/enorm*.1D 2>/dev/null | head -1)
mkdir -p postproc
cp -f ${MOT} postproc/ 2>/dev/null || true

# 脑掩膜质心种子相关（QC）
3dCM ${MASK} > postproc/brain_cm.1D
CM=$(cat postproc/brain_cm.1D | tr -s " " | sed "s/^ //")
echo "brain CM: ${CM}"
3dUndump -prefix postproc/seed_cm -master ${ERRTS} -srad 3 -xyz <<< "${CM}"
3dmaskave -quiet -mask postproc/seed_cm+orig ${ERRTS} > postproc/seed_cm_ts.1D
3dTcorr1D -prefix postproc/corr_cm -mask ${MASK} ${ERRTS} postproc/seed_cm_ts.1D
3dcalc -a postproc/corr_cm+orig -expr "atanh(a)" -prefix postproc/zcorr_cm

1d_tool.py -infile ${MOT} -show_max_extent > postproc/motion_max.txt || true
# 写出被 censor 的比例
if [ -f ${RES}/outcount_rall.1D ]; then
  cp ${RES}/outcount_rall.1D postproc/
fi
ls ${RES}/*censor* ${RES}/censor* 2>/dev/null | head -5 || true
cp -f ${RES}/*censor*.1D postproc/ 2>/dev/null || true

echo "运动 max enorm:"
cat postproc/motion_max.txt || true
echo "==== postproc ===="
ls -la postproc
'
