#!/usr/bin/env bash
# PPMI DTI -> FA + FA 仿射到 fMRI MNI 网格（参考 project_3）
# 用法: bash dwi_preproc_mrtrix_ppmi.sh <100005>
set -euo pipefail

SID="${1:?need subject id}"
FORCE="${FORCE:-0}"
PROJ_HOST="${PROJ_HOST:-E:/MRI/project_5}"
PPMI_OUT_NAME="${PPMI_OUT_NAME:-ppmi_pd_n7}"
MRTRIX_IMG="${MRTRIX_IMG:-mrtrix3/mrtrix3:latest}"

docker run --rm -v "${PROJ_HOST}:/w" -e SID="${SID}" -e FORCE="${FORCE}" -e PPMI_OUT_NAME="${PPMI_OUT_NAME}" "${MRTRIX_IMG}" bash -c '
set -euo pipefail
BATCH="${PPMI_OUT_NAME}"
OUT=/w/output/${BATCH}/${SID}/preproc_dwi
mkdir -p "${OUT}"; cd "${OUT}"
DWI=/w/output/${BATCH}/${SID}/nifti/sub-${SID}_dwi.nii.gz
STEM=${DWI%.nii.gz}
[ -f "${DWI}" ] || { echo missing dwi; exit 1; }

if [ "${FORCE}" = "1" ]; then rm -f fa.nii.gz b0.nii.gz fa_to_fmri.nii.gz *.mif 2>/dev/null || true; fi
if [ ! -f fa.nii.gz ]; then
  mrconvert "${DWI}" dwi.mif -fslgrad "${STEM}.bvec" "${STEM}.bval" -force
  dwidenoise dwi.mif dwi_den.mif -force
  mrdegibbs dwi_den.mif dwi_unr.mif -force
  dwi2mask dwi_unr.mif mask.mif -force
  dwi2tensor dwi_unr.mif dt.mif -mask mask.mif -force
  tensor2metric dt.mif -fa fa.nii.gz -force
  dwiextract dwi_unr.mif -bzero b0.nii.gz -force
  rm -f dwi.mif dwi_den.mif dwi_unr.mif mask.mif dt.mif 2>/dev/null || true
fi
echo "MRtrix FA ok ${SID}"
'
