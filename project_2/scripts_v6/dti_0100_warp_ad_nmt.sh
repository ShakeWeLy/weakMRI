#!/usr/bin/env bash
# 批量补 AD→NMT
#   SUBJ=sub-092390 bash scripts_v6/dti_0100_warp_ad_nmt.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SESSIONS="${SESSIONS:-ses-01 ses-02 ses-03 ses-04 ses-05 ses-06 ses-09}"
FAIL=0

for SES in ${SESSIONS}; do
  echo "######## ${SES} ########"
  if SUBJ="${SUBJ}" SES="${SES}" bash "${SCRIPT_DIR}/dti_0101_warp_ad_nmt_ses.sh"; then
    echo "OK ${SES}"
  else
    echo "FAIL ${SES}"
    FAIL=$((FAIL + 1))
  fi
done
exit "${FAIL}"
