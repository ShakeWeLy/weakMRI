#!/usr/bin/env bash
# 单 session：将 dti_ad 复用既有 align_aw 变换配准到 T1/NMT
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v6/dti_0101_warp_ad_nmt_ses.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SES="${SES:-ses-01}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
export SUBJ SES OUT_HOST OUT_ROOT MSYS_NO_PATHCONV=1

DWI_HOST="${OUT_HOST}/${SUBJ}/${SES}/dwi"
QC_HOST="${DWI_HOST}/align_aw"
AD_NMT="${QC_HOST}/dti_ad_in_nmt.nii.gz"

if [ -f "${AD_NMT}" ]; then
  echo "[跳过] 已有 ${AD_NMT}"
  exit 0
fi
if [ ! -f "${DWI_HOST}/dti_ad.nii.gz" ]; then
  echo "ERROR: 缺少 ${DWI_HOST}/dti_ad.nii.gz（先跑 05_dwi_mrtrix.sh）" >&2
  exit 1
fi
if [ ! -f "${QC_HOST}/dwi2t1.aff12.1D" ]; then
  echo "ERROR: 缺少 ${QC_HOST}/dwi2t1.aff12.1D（先跑 06_dwi_qc_aw.sh）" >&2
  exit 1
fi

echo "==== AD→NMT ${SUBJ} ${SES} ===="
docker_afni \
  -e SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT:-}" \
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
ANAT_SS=$(ls ${AW}/*_nsu.nii.gz 2>/dev/null | grep -v warp | head -1)
[ -n "${ANAT_SS}" ] || ANAT_SS=$(ls ${AW}/*_ns.nii.gz | grep -v warp | head -1)
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)

reorient_vol() {
  local in=$1 out=$2 stem
  stem=$(basename "${out}" .nii.gz)
  3dWarp -overwrite -deoblique -prefix ${QC}/${stem}_deob.nii.gz "${in}"
  3dresample -overwrite -orient LPI -prefix ${QC}/${stem}_lpi.nii.gz -input ${QC}/${stem}_deob.nii.gz
  if [ -n "${SESSION_ORIENT_REFIT:-}" ]; then
    3dcopy ${QC}/${stem}_lpi.nii.gz ${QC}/${stem}_refit.nii.gz
    3drefit -orient ${SESSION_ORIENT_REFIT} ${QC}/${stem}_refit.nii.gz
    3dresample -overwrite -orient LPI -prefix "${out}" -input ${QC}/${stem}_refit.nii.gz
  else
    3dcopy -overwrite ${QC}/${stem}_lpi.nii.gz "${out}"
  fi
}

echo "==== 1) AD reor ===="
reorient_vol ${DWI}/dti_ad.nii.gz ${QC}/dti_ad_reor.nii.gz

echo "==== 2) AD → T1 ===="
3dAllineate -overwrite \
  -base ${ANAT_SS} \
  -source ${QC}/dti_ad_reor.nii.gz \
  -1Dmatrix_apply ${QC}/dwi2t1.aff12.1D \
  -prefix ${QC}/dti_ad_in_t1.nii.gz \
  -master BASE -final wsinc5

echo "==== 3) AD → NMT ===="
3dNwarpApply -overwrite \
  -nwarp "${NLW} ${AFF}" \
  -source ${QC}/dti_ad_in_t1.nii.gz \
  -master ${BASE} \
  -interp wsinc5 \
  -prefix ${QC}/dti_ad_in_nmt.nii.gz

3dcalc -overwrite \
  -a ${QC}/dti_ad_in_nmt.nii.gz \
  -b ${QC}/dwi_mask_in_nmt_bin.nii.gz \
  -expr "a*step(b)" \
  -prefix ${QC}/dti_ad_in_nmt_masked.nii.gz

ls -lh ${QC}/dti_ad_in_nmt.nii.gz ${QC}/dti_ad_in_nmt_masked.nii.gz
'
echo "OK: ${AD_NMT}"
