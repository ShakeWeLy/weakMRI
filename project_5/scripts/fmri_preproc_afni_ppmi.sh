#!/usr/bin/env bash
# PPMI 静息态 fMRI：T1 引导仿射 MNI + 带通/头动回归（替代易失败的 afni_proc tlrc）
# 用法: bash fmri_preproc_afni_ppmi.sh <100005> [TR=2.5]
set -euo pipefail

SID="${1:?subject id}"
TR="${2:-2.5}"
PROJ_HOST="${PROJ_HOST:-E:/MRI/project_5}"
PPMI_OUT_NAME="${PPMI_OUT_NAME:-ppmi_pd_n7}"
IMG="${AFNI_IMG:-afni/afni_make_build:latest}"
BLUR="${BLUR_MM:-6}"
FORCE="${FORCE:-0}"
OUT_HOST="${PROJ_HOST}/output/${PPMI_OUT_NAME}/${SID}/preproc_fmri"
if [ "${FORCE}" = "1" ] || [ ! -f "${OUT_HOST}/errts_mni_3mm.nii.gz" ]; then
  rm -rf "${OUT_HOST}"
  mkdir -p "${OUT_HOST}"
fi

docker run --rm \
  -v "${PROJ_HOST}:/w" \
  -e SID="${SID}" -e TR="${TR}" -e BLUR="${BLUR}" -e FORCE="${FORCE}" -e PPMI_OUT_NAME="${PPMI_OUT_NAME}" \
  "${IMG}" bash -c '
set -euo pipefail
export AFNI_COMPRESSOR=GZIP
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-4}"
BATCH="${PPMI_OUT_NAME}"
BOLD=/w/output/${BATCH}/${SID}/nifti/sub-${SID}_task-rest_bold.nii.gz
T1=/w/output/${BATCH}/${SID}/nifti/sub-${SID}_T1w.nii.gz
OUT=/w/output/${BATCH}/${SID}/preproc_fmri
MNI=/w/resources/mni/mni_2mm_aal_grid.nii.gz
WM=/w/resources/mni/wm_prob_2mm.nii.gz
WORKDIR=/tmp/afni_ppmi_${SID}
mkdir -p "${OUT}"
[ -f "${BOLD}" ] && [ -f "${T1}" ] || { echo "missing bold/t1"; exit 1; }

if [ "${FORCE}" != "1" ] && [ -f "${OUT}/errts_mni_3mm.nii.gz" ]; then
  echo "cached errts"
  exit 0
fi

rm -rf "${WORKDIR}"
mkdir -p "${WORKDIR}"
cp -f "${BOLD}" "${WORKDIR}/bold.nii.gz"
cp -f "${T1}" "${WORKDIR}/anat.nii.gz"
cd "${WORKDIR}"

echo "== STC + volreg"
3dTshift -overwrite -tpattern alt+z -prefix bold_ts.nii.gz bold.nii.gz
3dvolreg -overwrite -base 0 -zpad 4 -1Dfile motion.1D -prefix bold_vr.nii.gz bold_ts.nii.gz
3dTstat -overwrite -mean -prefix mean_vr.nii.gz bold_vr.nii.gz

echo "== deoblique + orient (EPI oblique ~7deg in prior runs)"
3dWarp -overwrite -deoblique -prefix anat_d.nii.gz anat.nii.gz
3dWarp -overwrite -deoblique -prefix mean_d.nii.gz mean_vr.nii.gz
echo "anat orient=$(3dinfo -orient anat_d.nii.gz) epi=$(3dinfo -orient mean_d.nii.gz)"

echo "== EPI -> T1 -> MNI (affine, nmi + automask)"
3dAllineate -overwrite -base anat_d.nii.gz -source mean_d.nii.gz -prefix mean_epi2anat.nii.gz \
  -1Dmatrix_save epi2anat -cost nmi -cmass -twopass -maxrot 25 -maxshf 20 \
  -source_automask+2 -float
3dAllineate -overwrite -base "${MNI}" -source anat_d.nii.gz -prefix anat_mni.nii.gz \
  -1Dmatrix_save anat2mni -cost lpc+ZZ -cmass -twopass -maxrot 25 -maxshf 20
cat_matvec -ONELINE anat2mni.aff12.1D epi2anat.aff12.1D > epi2mni.aff12.1D
3dAllineate -overwrite -base "${MNI}" -source bold_vr.nii.gz -master "${MNI}" \
  -1Dmatrix_apply epi2mni.aff12.1D -prefix bold_mni.nii.gz -final cubic -float

echo "== blur + mask + nuisance regression"
3dBlurToFWHM -overwrite -FWHM "${BLUR}" -input bold_mni.nii.gz -prefix bold_blur.nii.gz
3dTstat -overwrite -mean -prefix mean_mni.nii.gz bold_blur.nii.gz
3dAutomask -overwrite -prefix brain_mask.nii.gz mean_mni.nii.gz
1d_tool.py -overwrite -infile motion.1D -derivative -write motion_deriv.1D
if [ -f "${WM}" ]; then
  3dcalc -overwrite -a "${WM}" -b brain_mask.nii.gz -expr "step(a-0.9)*b" -prefix wm_bin.nii.gz
  3dmask_tool -overwrite -input wm_bin.nii.gz -dilate_input -1 -prefix wm_ero.nii.gz
  3dmaskave -quiet -mask wm_ero.nii.gz bold_blur.nii.gz > wm_ts.1D
  1dcat motion.1D motion_deriv.1D wm_ts.1D > ort.1D
else
  echo "WARN: no WM template, motion-only regression" >&2
  1dcat motion.1D motion_deriv.1D > ort.1D
fi
3dTproject -overwrite -input bold_blur.nii.gz -mask brain_mask.nii.gz \
  -polort 2 -ort ort.1D -passband 0.01 0.1 -TR "${TR}" -prefix errts_mni.nii.gz

3dresample -overwrite -dxyz 3 3 3 -rmode Bk -input errts_mni.nii.gz -prefix errts_mni_3mm.nii.gz
3dTstat -overwrite -mean -prefix mean_errts.nii.gz errts_mni_3mm.nii.gz

cp -f errts_mni.nii.gz errts_mni_3mm.nii.gz mean_errts.nii.gz "${OUT}/"
cp -f anat_d.nii.gz mean_d.nii.gz "${OUT}/"
cp -f epi2anat.aff12.1D anat2mni.aff12.1D epi2mni.aff12.1D "${OUT}/"
cp -f mean_mni.nii.gz "${OUT}/ref_fmri_mni.nii.gz"
3dTstat -overwrite -stdev -prefix "${OUT}/ref_fmri_stdev.nii.gz" errts_mni_3mm.nii.gz
3dinfo "${OUT}/errts_mni_3mm.nii.gz" | head -8
rm -rf "${WORKDIR}"
'