#!/usr/bin/env bash
# PPMI PD N7：T1+fMRI → MRtrix FA → FA 配 fMRI（论文对齐默认）
# PROJ_HOST=E:/MRI/project_5 bash run_preproc_n7.sh
# SKIP_DONE=1  跳过已有 errts+fa_to_fmri
# FORCE=1 覆盖已有 errts
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_SUBS=(100005 101330 101384 101476 102305 102419 112729)
if [ -n "${ONLY_SUBJECT:-}" ]; then
  SUBS=("${ONLY_SUBJECT}")
else
  SUBS=("${DEFAULT_SUBS[@]}")
fi

export PROJ_HOST="${PROJ_HOST:-E:/MRI/project_5}"
export FORCE="${FORCE:-0}"
export SKIP_DONE="${SKIP_DONE:-1}"
QC_LOG="${PROJ_HOST}/output/ppmi_pd_n7/qc/run_preproc_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "${PROJ_HOST}/output/ppmi_pd_n7/qc"

for s in "${SUBS[@]}"; do
  FMR="${PROJ_HOST}/output/ppmi_pd_n7/${s}/preproc_fmri/errts_mni_3mm.nii.gz"
  FA="${PROJ_HOST}/output/ppmi_pd_n7/${s}/preproc_fmri/fa_to_fmri.nii.gz"
  if [ "${SKIP_DONE}" = "1" ] && [ "${FORCE}" != "1" ] && [ -f "${FMR}" ] && [ -f "${FA}" ]; then
    echo "======== skip ${s} (done) ========"
    continue
  fi
  echo "======== $s fMRI (T1+AFNI) ========" | tee -a "${QC_LOG}"
  bash "${SCRIPT_DIR}/fmri_preproc_afni_ppmi.sh" "$s" 2.5 2>&1 | tee -a "${QC_LOG}" || echo "FAIL fmri $s" | tee -a "${QC_LOG}" >&2
  OUT_ROOT="${PROJ_HOST}/output/ppmi_pd_n7" python "${SCRIPT_DIR}/post_mean_errts.py" "$s" || true
  echo "======== $s DWI ========" | tee -a "${QC_LOG}"
  bash "${SCRIPT_DIR}/dwi_preproc_mrtrix_ppmi.sh" "$s" 2>&1 | tee -a "${QC_LOG}" || echo "FAIL dwi $s" | tee -a "${QC_LOG}" >&2
  bash "${SCRIPT_DIR}/fa_to_fmri_mrtrix.sh" "$s" 2>&1 | tee -a "${QC_LOG}" || echo "FAIL fa $s" | tee -a "${QC_LOG}" >&2
  OUT_ROOT="${PROJ_HOST}/output/ppmi_pd_n7" bash "${SCRIPT_DIR}/cleanup_preproc_redundant.sh" "$s"
done
OUT_ROOT="${PROJ_HOST}/output/ppmi_pd_n7" python "${SCRIPT_DIR}/qc_ppmi_pd_n7.py"