#!/usr/bin/env bash
# 续跑剩余 session 的 06，再画 CHARM 折线
set -u
cd /f/MRI/project_2
SUBJ=sub-092390
OUT_ROOT=output_v6
OUT_HOST=e:/MRI/project_2_v6
export SUBJ OUT_ROOT OUT_HOST MSYS_NO_PATHCONV=1
mkdir -p "${OUT_HOST}/${SUBJ}/logs"
LOG="${OUT_HOST}/${SUBJ}/logs/run_charm_remain_$(date +%Y%m%d_%H%M%S).log"
FAIL=0
{
  echo "==== remain start $(date) ===="
  echo "log=$LOG"
} | tee "$LOG"

for SES in ses-04 ses-05 ses-06 ses-09; do
  echo "######## 06 ${SUBJ} ${SES} $(date) ########" | tee -a "$LOG"
  set +e
  SUBJ="${SUBJ}" SES="${SES}" OUT_ROOT="${OUT_ROOT}" OUT_HOST="${OUT_HOST}" \
    bash scripts_v6/06_dwi_qc_aw.sh >>"$LOG" 2>&1
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    echo "######## OK ${SES} ########" | tee -a "$LOG"
  else
    echo "######## FAIL ${SES} rc=${rc} ########" | tee -a "$LOG"
    FAIL=$((FAIL + 1))
  fi
done

# 修正可能列错的 ses-02 CSV
set +e
SUBJ=sub-092390 SES=ses-02 bash scripts_v6/extract_charm_l0_csv.sh >>"$LOG" 2>&1
set -e

echo "==== plot $(date) ====" | tee -a "$LOG"
python scripts_v6/plot_charm_dti_trend.py \
  --subj sub-092390 \
  --out-host e:/MRI/project_2_v6 \
  --sessions ses-01 ses-02 ses-03 ses-04 ses-05 ses-06 ses-09 \
  2>&1 | tee -a "$LOG"

echo "==== DONE FAIL=${FAIL} $(date) ====" | tee -a "$LOG"
exit "${FAIL}"
