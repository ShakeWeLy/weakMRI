#!/usr/bin/env bash
# D99 兴趣区 FA/MD/RD 跨 session 趋势（对标 run_charm_dti_trend.sh）
# 默认不重跑 06：已有 NMT DTI 则直接汇总；缺则可选补跑
#   SUBJ=sub-092390 bash scripts_v6/run_d99_dti_trend.sh
#   RUN_06=1 SUBJ=sub-092390 bash scripts_v6/run_d99_dti_trend.sh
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
RUN_06="${RUN_06:-0}"
export SUBJ OUT_ROOT OUT_HOST MSYS_NO_PATHCONV=1

SUMMARY="${OUT_HOST}/${SUBJ}/logs/run_d99_dti_trend_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "${OUT_HOST}/${SUBJ}/logs" "${OUT_HOST}/${SUBJ}/dti_d99_trend"
FAIL=0

{
  echo "==== D99 DTI trend: ${SUBJ} ===="
  echo "sessions: ${SESSIONS}"
  echo "RUN_06=${RUN_06}"
  echo "out: ${OUT_HOST}/${SUBJ}/dti_d99_trend"
} | tee "${SUMMARY}"

if [ "${RUN_06}" = "1" ]; then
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
fi

echo | tee -a "${SUMMARY}"
echo "==== 汇总 + 画图（整块 D99） ====" | tee -a "${SUMMARY}"
# 相对 PROJ，避免 Windows Python 路径被 MSYS 二次转换
python scripts_v6/plot_d99_dti_trend.py \
  --subj "${SUBJ}" \
  --out-host "${OUT_HOST}" \
  --sessions ${SESSIONS} \
  2>&1 | tee -a "${SUMMARY}"

echo | tee -a "${SUMMARY}"
echo "==== 病灶 ∩ D99 ====" | tee -a "${SUMMARY}"
python scripts_v6/summarize_lesion_d99_dti.py \
  --subj-root "${OUT_HOST}/${SUBJ}" \
  --lesion-root "${OUT_HOST}/${SUBJ}/lesion_nmt" \
  --sessions ${SESSIONS} \
  --fixed-ses "${FIXED_SES:-ses-05}" \
  2>&1 | tee -a "${SUMMARY}"

echo "==== 结束 FAIL=${FAIL} $(date) ====" | tee -a "${SUMMARY}"
echo "图/表: ${OUT_HOST}/${SUBJ}/dti_d99_trend/"
echo "病灶∩D99: ${OUT_HOST}/${SUBJ}/lesion_nmt/dti_lesion_d99_trend/"
exit "${FAIL}"
