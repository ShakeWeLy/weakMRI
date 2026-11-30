#!/usr/bin/env bash
# 只重跑 DWI(05) + 纤维追踪(07)，跳过 AW/AP/QC对齐/连接组
#   SUBJ=sub-092390 bash scripts_v5/run_dwi_tck_batch.sh
#   SESSIONS="ses-01 ses-02" bash scripts_v5/run_dwi_tck_batch.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SESSIONS="${SESSIONS:-ses-01 ses-02 ses-03 ses-04 ses-05 ses-06 ses-09}"
OUT_ROOT="${OUT_ROOT:-output_v5}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v5}"
export SUBJ OUT_ROOT OUT_HOST MSYS_NO_PATHCONV=1

SUMMARY="${OUT_HOST}/${SUBJ}/run_dwi_tck_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "$(dirname "${SUMMARY}")"

FAIL=0
SKIP=0
{
  echo "==== V5 DWI + tractography batch ===="
  echo "subject: ${SUBJ}"
  echo "sessions: ${SESSIONS}"
  echo "output: ${OUT_HOST}"
  echo "mask: frac=${MASK_THR_FRAC} open=${MASK_OPEN_NPASS}"
  echo "eddy: ${DWI_EDDY_OPTIONS}"
} | tee "${SUMMARY}"

for SES in ${SESSIONS}; do
  echo | tee -a "${SUMMARY}"
  echo "######## START ${SUBJ} ${SES} $(date) ########" | tee -a "${SUMMARY}"

  DWI_NII="${PROJ}/data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.nii.gz"
  AW_NSU="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw/${SUBJ}_anat_nsu.nii.gz"
  AW_NS="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw/${SUBJ}_anat_ns.nii.gz"

  if [ ! -f "${DWI_NII}" ]; then
    echo "[跳过] 无原始 DWI: ${DWI_NII}" | tee -a "${SUMMARY}"
    SKIP=$((SKIP + 1))
    continue
  fi
  if [ ! -f "${AW_NSU}" ] && [ ! -f "${AW_NS}" ]; then
    echo "[跳过] 无 AW: ${OUT_HOST}/${SUBJ}/${SES}/anat_aw/" | tee -a "${SUMMARY}"
    SKIP=$((SKIP + 1))
    continue
  fi

  # 清掉旧 FOD/tracks，避免与新 mask 混用；05 会 -force 覆盖其余
  DWI_OUT="${OUT_HOST}/${SUBJ}/${SES}/dwi"
  mkdir -p "${DWI_OUT}"
  rm -f "${DWI_OUT}"/fod_*.mif "${DWI_OUT}"/tracks_*.tck \
        "${DWI_OUT}"/tdi.mif "${DWI_OUT}"/tdi.nii.gz \
        "${DWI_OUT}"/seed_wm.mif "${DWI_OUT}"/tckinfo.txt \
        "${DWI_OUT}"/response_*.txt "${DWI_OUT}"/response_voxels.mif 2>/dev/null || true

  status=0
  if ! SUBJ="${SUBJ}" SES="${SES}" OUT_ROOT="${OUT_ROOT}" OUT_HOST="${OUT_HOST}" \
      bash "${SCRIPT_DIR}/05_dwi_mrtrix.sh" 2>&1 | tee -a "${SUMMARY}"; then
    status=${PIPESTATUS[0]:-1}
  elif ! SUBJ="${SUBJ}" SES="${SES}" OUT_ROOT="${OUT_ROOT}" OUT_HOST="${OUT_HOST}" \
      bash "${SCRIPT_DIR}/07_tractography.sh" 2>&1 | tee -a "${SUMMARY}"; then
    status=${PIPESTATUS[0]:-1}
  fi

  if [ "${status}" -eq 0 ]; then
    echo "######## OK ${SUBJ} ${SES} ########" | tee -a "${SUMMARY}"
  else
    echo "######## FAIL ${SUBJ} ${SES} exit=${status} ########" | tee -a "${SUMMARY}"
    FAIL=$((FAIL + 1))
  fi
done

{
  echo
  echo "==== 全部结束 FAIL=${FAIL} SKIP=${SKIP} $(date) ===="
} | tee -a "${SUMMARY}"
exit "${FAIL}"
