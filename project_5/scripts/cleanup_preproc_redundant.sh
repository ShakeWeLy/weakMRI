#!/usr/bin/env bash
# 删除单被试冗余预处理产物（保留 DSTFP 所需）
# bash cleanup_preproc_redundant.sh <100005>
set -euo pipefail
SID="${1:?subject id}"
ROOT="${OUT_ROOT:-${PROJ_HOST:-F:/MRI/project_5}/output/ppmi_pd_n7}"
PF="${ROOT}/${SID}/preproc_fmri"
PD="${ROOT}/${SID}/preproc_dwi"

rm -f "${PD}"/*.mif 2>/dev/null || true
rm -f "${PD}/rigid_b02fmri.txt" "${PD}/rigid_b02t1.txt" "${PD}/fa_on_t1.nii.gz" 2>/dev/null || true
rm -f "${PF}/errts_mni.nii.gz" 2>/dev/null || true
find "${PF}" -maxdepth 1 -name 'proc.sub-*' -delete 2>/dev/null || true
rm -rf "${PF}/fa_on_t1_fix.nii.gz" 2>/dev/null || true

# DWI 挂载写失败时仅 preproc_fmri 有 fa_to_fmri；保留一份于 preproc_dwi
if [ -f "${PF}/fa_to_fmri.nii.gz" ] && [ ! -f "${PD}/fa_to_fmri.nii.gz" ]; then
  cp -f "${PF}/fa_to_fmri.nii.gz" "${PD}/fa_to_fmri.nii.gz" 2>/dev/null || true
fi
echo "cleanup ok ${SID}"