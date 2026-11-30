#!/usr/bin/env bash
# 批量计算各 session ReHo / fALFF / ALFF
#   SUBJ=sub-092390 bash scripts_v6/resting_0100_compute_rsfc.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SESSIONS="${SESSIONS:-ses-01 ses-02 ses-03 ses-04 ses-05 ses-06 ses-09}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
FAIL=0

{
  echo "==== ReHo/fALFF 批量计算 ${SUBJ} ===="
  echo "sessions: ${SESSIONS}"
} | tee "${OUT_HOST}/${SUBJ}/logs/resting_compute_rsfc_$(date +%Y%m%d_%H%M%S).log"

for SES in ${SESSIONS}; do
  echo
  echo "######## ${SES} ########"
  if SUBJ="${SUBJ}" SES="${SES}" OUT_HOST="${OUT_HOST}" \
      bash "${SCRIPT_DIR}/resting_0101_compute_rsfc_ses.sh"; then
    echo "OK ${SES}"
  else
    echo "FAIL ${SES}"
    FAIL=$((FAIL + 1))
  fi
done

echo "==== 结束 FAIL=${FAIL} ===="
exit "${FAIL}"
