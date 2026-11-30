#!/usr/bin/env bash
# ReHo / fALFF 全流程：计算 → D99 ROI 提取 → 单 ses / 跨 ses 可视化
#
#   SUBJ=sub-092390 bash scripts_v6/resting_0110_run_pipeline.sh
#   SKIP_COMPUTE=1 SUBJ=sub-092390 bash scripts_v6/resting_0110_run_pipeline.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SESSIONS="${SESSIONS:-ses-01 ses-02 ses-03 ses-04 ses-05 ses-06 ses-09}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
SKIP_COMPUTE="${SKIP_COMPUTE:-0}"
ALL_D99="${ALL_D99:-1}"
export SUBJ OUT_HOST MSYS_NO_PATHCONV=1

LOG="${OUT_HOST}/${SUBJ}/logs/resting_pipeline_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "${OUT_HOST}/${SUBJ}/logs" "${OUT_HOST}/${SUBJ}/reho_falff"

{
  echo "==== ReHo/fALFF pipeline ${SUBJ} ===="
  echo "sessions: ${SESSIONS}"
  echo "SKIP_COMPUTE=${SKIP_COMPUTE}"
} | tee "${LOG}"

if [ "${SKIP_COMPUTE}" != "1" ]; then
  SUBJ="${SUBJ}" SESSIONS="${SESSIONS}" OUT_HOST="${OUT_HOST}" \
    bash "${SCRIPT_DIR}/resting_0100_compute_rsfc.sh" 2>&1 | tee -a "${LOG}"
fi

echo | tee -a "${LOG}"
echo "==== D99 ROI 提取 ====" | tee -a "${LOG}"
EXTRA=""
if [ "${ALL_D99}" = "1" ]; then
  EXTRA="--all-d99"
fi
cd "${PROJ}"
python scripts_v6/analysis/resting_0210_extract_d99_roi.py \
  --subj "${SUBJ}" \
  --out-host "${OUT_HOST}" \
  --sessions ${SESSIONS} \
  ${EXTRA} \
  2>&1 | tee -a "${LOG}"

echo | tee -a "${LOG}"
echo "==== 跨 session 图 ====" | tee -a "${LOG}"
python scripts_v6/analysis/resting_0220_plot_multises.py \
  --subj "${SUBJ}" \
  --out-host "${OUT_HOST}" \
  2>&1 | tee -a "${LOG}"

echo | tee -a "${LOG}"
echo "==== 单 session 图 ====" | tee -a "${LOG}"
python scripts_v6/analysis/resting_0230_plot_single_ses.py \
  --subj "${SUBJ}" \
  --out-host "${OUT_HOST}" \
  --sessions ${SESSIONS} \
  2>&1 | tee -a "${LOG}"

echo "==== 完成 ====" | tee -a "${LOG}"
echo "汇总: ${OUT_HOST}/${SUBJ}/reho_falff/"
echo "图像: ${OUT_HOST}/${SUBJ}/reho_falff/plots/"
