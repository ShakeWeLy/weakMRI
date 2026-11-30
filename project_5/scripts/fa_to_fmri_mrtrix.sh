#!/usr/bin/env bash
# FA：b0→静息态 EPI(mean_d)，再 epi2mni（与 fMRI 同源）→ errts 网格
# 用法: bash fa_to_fmri_mrtrix.sh <100005>
set -euo pipefail
SID="${1:?subject id}"
FORCE="${FORCE:-0}"
PROJ_HOST="${PROJ_HOST:-E:/MRI/project_5}"
PPMI_OUT_NAME="${PPMI_OUT_NAME:-ppmi_pd_n7}"
MRTRIX_IMG="${MRTRIX_IMG:-mrtrix3/mrtrix3:latest}"
AFNI_IMG="${AFNI_IMG:-afni/afni_make_build:latest}"
DWI_HOST="${PROJ_HOST}/output/${PPMI_OUT_NAME}/${SID}/preproc_dwi"
FMRI_HOST="${PROJ_HOST}/output/${PPMI_OUT_NAME}/${SID}/preproc_fmri"
if [ "${FORCE}" = "1" ]; then
  rm -f "${FMRI_HOST}/fa_to_fmri.nii.gz" "${FMRI_HOST}/fa2mni.aff12.1D" \
    "${FMRI_HOST}/b02epi.aff12.1D" "${DWI_HOST}/fa_to_fmri.nii.gz" 2>/dev/null || true
fi

docker run --rm -v "${PROJ_HOST}:/w" -e SID="${SID}" -e PPMI_OUT_NAME="${PPMI_OUT_NAME}" "${MRTRIX_IMG}" bash -c '
set -euo pipefail
BATCH="${PPMI_OUT_NAME}"
D=/w/output/${BATCH}/${SID}/preproc_dwi
cd "${D}"
[ -f fa.nii.gz ] && [ -f b0.nii.gz ] || { echo missing dwi; exit 1; }
mrconvert b0.nii.gz b0_3d.nii.gz -coord 3 0 -axes 0,1,2 -force
'

docker run --rm -v "${PROJ_HOST}:/w" -e SID="${SID}" -e FORCE="${FORCE}" -e PPMI_OUT_NAME="${PPMI_OUT_NAME}" "${AFNI_IMG}" bash -c '
set -euo pipefail
export AFNI_COMPRESSOR=GZIP
BATCH="${PPMI_OUT_NAME}"
D=/w/output/${BATCH}/${SID}/preproc_dwi
F=/w/output/${BATCH}/${SID}/preproc_fmri
BOLD=/w/output/${BATCH}/${SID}/nifti/sub-${SID}_task-rest_bold.nii.gz
MNI=/w/resources/mni/mni_2mm_aal_grid.nii.gz
MASTER="${F}/errts_mni_3mm.nii.gz"
TMP=/tmp/fa_align_${SID}
mkdir -p "${TMP}"
[ -f "${MASTER}" ] && [ -f "${D}/b0_3d.nii.gz" ] && [ -f "${D}/fa.nii.gz" ] \
  || { echo "need errts + dwi — run fmri_preproc_afni_ppmi.sh"; exit 1; }
if [ -f "${F}/fa_to_fmri.nii.gz" ] && [ "${FORCE}" != "1" ]; then echo skip; exit 0; fi

ensure_mean_d() {
  local out="${F}/mean_d.nii.gz"
  [ -f "${out}" ] && return 0
  [ -f "${BOLD}" ] || { echo "missing BOLD for mean_d"; exit 1; }
  echo "derive mean_d from BOLD (volreg+deoblique)"
  3dTshift -overwrite -tpattern alt+z -prefix "${TMP}/ts.nii.gz" "${BOLD}"
  3dvolreg -overwrite -base 0 -zpad 4 -prefix "${TMP}/vr.nii.gz" "${TMP}/ts.nii.gz"
  3dTstat -overwrite -mean -prefix "${TMP}/mean_vr.nii.gz" "${TMP}/vr.nii.gz"
  3dWarp -overwrite -deoblique -prefix "${out}" "${TMP}/mean_vr.nii.gz"
}

ensure_anat_d() {
  local out="${F}/anat_d.nii.gz"
  if [ ! -f "${out}" ]; then
    local T1=/w/output/${BATCH}/${SID}/nifti/sub-${SID}_T1w.nii.gz
    echo "deoblique T1 → anat_d"
    3dWarp -overwrite -deoblique -prefix "${out}" "${T1}"
  fi
}

ensure_epi2mni() {
  if [ -f "${F}/epi2mni.aff12.1D" ]; then return 0; fi
  [ -f "${F}/epi2anat.aff12.1D" ] && [ -f "${F}/anat2mni.aff12.1D" ] || {
    ensure_anat_d
    ensure_mean_d
    echo "estimate epi2anat (mean_d→anat_d)"
    3dAllineate -overwrite -base "${F}/anat_d.nii.gz" -source "${F}/mean_d.nii.gz" \
      -prefix "${TMP}/mean_epi2anat.nii.gz" -1Dmatrix_save "${TMP}/epi2anat" \
      -cost nmi -cmass -twopass -maxrot 25 -maxshf 20 -source_automask+2 -float
    cp -f "${TMP}/epi2anat.aff12.1D" "${F}/epi2anat.aff12.1D"
  }
  [ -f "${F}/anat2mni.aff12.1D" ] || { echo "missing anat2mni from fMRI"; exit 1; }
  cat_matvec -ONELINE "${F}/anat2mni.aff12.1D" "${F}/epi2anat.aff12.1D" > "${F}/epi2mni.aff12.1D"
}

ensure_mean_d
ensure_epi2mni

echo "b0 → mean_d (NMI)"
3dAllineate -overwrite -base "${F}/mean_d.nii.gz" -source "${D}/b0_3d.nii.gz" \
  -prefix "${TMP}/b0_on_epi.nii.gz" -1Dmatrix_save "${TMP}/b02epi" \
  -cost nmi -cmass -twopass -maxrot 25 -maxshf 20 -source_automask+2 -final wsinc5 -float
cp -f "${TMP}/b02epi.aff12.1D" "${F}/b02epi.aff12.1D"
cat_matvec -ONELINE "${F}/epi2mni.aff12.1D" "${F}/b02epi.aff12.1D" > "${TMP}/fa2mni.aff12.1D"
cp -f "${TMP}/fa2mni.aff12.1D" "${F}/fa2mni.aff12.1D"

3dAllineate -overwrite -base "${MNI}" -source "${D}/fa.nii.gz" -master "${MNI}" \
  -1Dmatrix_apply "${F}/fa2mni.aff12.1D" -prefix "${TMP}/fa_mni.nii.gz" -final cubic -float
3dresample -overwrite -master "${MASTER}" -input "${TMP}/fa_mni.nii.gz" \
  -prefix "${TMP}/fa_to_fmri.nii.gz" -rmode Cu
cp -f "${TMP}/fa_to_fmri.nii.gz" "${F}/fa_to_fmri.nii.gz"
3dinfo -verb "${F}/fa_to_fmri.nii.gz" | head -6
rm -rf "${TMP}"
echo done fa_to_fmri ${SID}
'

FMRI_FA="${FMRI_HOST}/fa_to_fmri.nii.gz"
if [ -f "${FMRI_FA}" ]; then
  cp -f "${FMRI_FA}" "${DWI_HOST}/fa_to_fmri.nii.gz"
  echo "copied to preproc_dwi/fa_to_fmri.nii.gz"
fi