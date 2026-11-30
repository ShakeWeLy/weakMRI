#!/usr/bin/env bash
# 批量跑 06（DWI→T1→NMT + CHARM L0 CSV），再汇总画折线
#   SUBJ=sub-092390 bash scripts_v6/run_charm_dti_trend.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SESSIONS="${SESSIONS:-ses-01 ses-02 ses-03 ses-04 ses-05 ses-06 ses-09}"
OUT_ROOT="${OUT_ROOT:-output_v6}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
export SUBJ OUT_ROOT OUT_HOST MSYS_NO_PATHCONV=1

SUMMARY="${OUT_HOST}/${SUBJ}/logs/run_charm_dti_trend_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "${OUT_HOST}/${SUBJ}/logs" "${OUT_HOST}/${SUBJ}/dti_charm_trend"
FAIL=0

{
  echo "==== CHARM DTI trend: ${SUBJ} ===="
  echo "sessions: ${SESSIONS}"
  echo "out: ${OUT_HOST}/${SUBJ}"
} | tee "${SUMMARY}"

for SES in ${SESSIONS}; do
  echo | tee -a "${SUMMARY}"
  echo "######## 06 ${SUBJ} ${SES} $(date) ########" | tee -a "${SUMMARY}"
  AW="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw"
  FA="${OUT_HOST}/${SUBJ}/${SES}/dwi/dti_fa.nii.gz"
  if [ ! -f "${AW}/${SUBJ}_anat_nsu.nii.gz" ] && [ ! -f "${AW}/${SUBJ}_anat_ns.nii.gz" ]; then
    echo "[跳过] 无 AW: ${AW}" | tee -a "${SUMMARY}"
    FAIL=$((FAIL + 1))
    continue
  fi
  if [ ! -f "${FA}" ]; then
    echo "[跳过] 无 DWI FA: ${FA}" | tee -a "${SUMMARY}"
    FAIL=$((FAIL + 1))
    continue
  fi
  if SUBJ="${SUBJ}" SES="${SES}" OUT_ROOT="${OUT_ROOT}" OUT_HOST="${OUT_HOST}" \
      bash "${SCRIPT_DIR}/06_dwi_qc_aw.sh" 2>&1 | tee -a "${SUMMARY}"; then
    echo "######## OK ${SES} ########" | tee -a "${SUMMARY}"
  else
    echo "######## FAIL ${SES} ########" | tee -a "${SUMMARY}"
    FAIL=$((FAIL + 1))
  fi
done

echo | tee -a "${SUMMARY}"
echo "==== 汇总 + 画图 ====" | tee -a "${SUMMARY}"
python "${SCRIPT_DIR}/plot_charm_dti_trend.py" \
  --subj "${SUBJ}" \
  --out-host "${OUT_HOST}" \
  --sessions ${SESSIONS} \
  2>&1 | tee -a "${SUMMARY}"

echo "==== 结束 FAIL=${FAIL} $(date) ====" | tee -a "${SUMMARY}"
echo "图/表: ${OUT_HOST}/${SUBJ}/dti_charm_trend/"
exit "${FAIL}"
