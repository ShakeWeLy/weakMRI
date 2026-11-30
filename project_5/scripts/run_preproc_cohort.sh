#!/usr/bin/env bash
# 通用队列：dcm2niix（可选）→ fMRI → DWI → FA
# PPMI_COHORT=NC PPMI_OUT_NAME=ppmi_nc_n3 SUBJECTS_TSV=... PROJ_HOST=E:/MRI/project_5 bash run_preproc_cohort.sh
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export MSYS_NO_PATHCONV=1
export PROJ_HOST="${PROJ_HOST:-E:/MRI/project_5}"
export PPMI_OUT_NAME="${PPMI_OUT_NAME:-ppmi_pd_n7}"
export PPMI_COHORT="${PPMI_COHORT:-PD}"
export FORCE="${FORCE:-0}"
export SKIP_DONE="${SKIP_DONE:-1}"
SUBJECTS_TSV="${SUBJECTS_TSV:-${SCRIPT_DIR}/subjects_pd_n7.tsv}"
OUT_ROOT="${PROJ_HOST}/output/${PPMI_OUT_NAME}"
QC_LOG="${OUT_ROOT}/qc/run_preproc_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "${OUT_ROOT}/qc"

PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
if [ "${RUN_DCM2NIIX:-1}" = "1" ]; then
  PPMI_DATA_ROOT="${PPMI_DATA_ROOT:-F:/MRI/project_5/data/PPMI/${PPMI_COHORT}}"
  export PPMI_DATA_ROOT
  export OUT_ROOT="${OUT_ROOT}" SUBJECTS_TSV PPMI_DATA_ROOT PPMI_OUT_NAME PROJ_HOST
  python "F:/MRI/project_5/scripts/convert_ppmi_cohort.py" "${SUBJECTS_TSV}"
fi

SUBS=()
while IFS= read -r sid; do
  sid="${sid//$'\r'/}"
  sid="${sid//$'\n'/}"
  [ -n "${sid}" ] && SUBS+=("${sid}")
done < <(python -c "
import csv; from pathlib import Path
with open(Path(r'${SUBJECTS_TSV}'), encoding='utf-8') as f:
    for r in csv.DictReader(f, delimiter='\t'):
        print(r['subject_id'].strip())
")

for s in "${SUBS[@]}"; do
  FMR="${OUT_ROOT}/${s}/preproc_fmri/errts_mni_3mm.nii.gz"
  FA="${OUT_ROOT}/${s}/preproc_fmri/fa_to_fmri.nii.gz"
  if [ "${SKIP_DONE}" = "1" ] && [ "${FORCE}" != "1" ] && [ -f "${FMR}" ] && [ -f "${FA}" ]; then
    echo "skip ${s}" | tee -a "${QC_LOG}"
    continue
  fi
  echo "======== ${s} fMRI ========" | tee -a "${QC_LOG}"
  bash "${SCRIPT_DIR}/fmri_preproc_afni_ppmi.sh" "$s" 2.5 2>&1 | tee -a "${QC_LOG}" || true
  OUT_ROOT="${OUT_ROOT}" python "F:/MRI/project_5/scripts/post_mean_errts.py" "$s" || true
  echo "======== ${s} DWI ========" | tee -a "${QC_LOG}"
  bash "${SCRIPT_DIR}/dwi_preproc_mrtrix_ppmi.sh" "$s" 2>&1 | tee -a "${QC_LOG}" || true
  bash "${SCRIPT_DIR}/fa_to_fmri_mrtrix.sh" "$s" 2>&1 | tee -a "${QC_LOG}" || true
  OUT_ROOT="${OUT_ROOT}" bash "${SCRIPT_DIR}/cleanup_preproc_redundant.sh" "$s"
done

SUBJECTS_TSV="${SUBJECTS_TSV}" OUT_ROOT="${OUT_ROOT}" python "F:/MRI/project_5/scripts/qc_ppmi_pd_n7.py"