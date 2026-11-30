#!/usr/bin/env bash
# DTI FA/MD/AD/RD 论文可视化全流程
#   SUBJ=sub-092390 bash scripts_v6/dti_0110_run_pipeline.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SESSIONS="${SESSIONS:-ses-01 ses-02 ses-03 ses-04 ses-05 ses-06 ses-09}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
SKIP_AD_WARP="${SKIP_AD_WARP:-0}"
ALL_D99="${ALL_D99:-1}"
TOP_N="${TOP_N:-20}"
MIN_VOXELS="${MIN_VOXELS:-30}"
export SUBJ OUT_HOST MSYS_NO_PATHCONV=1

LOG="${OUT_HOST}/${SUBJ}/logs/dti_paper_pipeline_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "${OUT_HOST}/${SUBJ}/logs" "${OUT_HOST}/${SUBJ}/dti_d99_paper"

{
  echo "==== DTI paper pipeline ${SUBJ} ===="
  echo "sessions: ${SESSIONS}"
} | tee "${LOG}"

if [ "${SKIP_AD_WARP}" != "1" ]; then
  echo | tee -a "${LOG}"
  echo "==== AD → NMT ====" | tee -a "${LOG}"
  SUBJ="${SUBJ}" SESSIONS="${SESSIONS}" OUT_HOST="${OUT_HOST}" \
    bash "${SCRIPT_DIR}/dti_0100_warp_ad_nmt.sh" 2>&1 | tee -a "${LOG}"
fi

echo | tee -a "${LOG}"
echo "==== D99 ROI 提取 ====" | tee -a "${LOG}"
cd "${PROJ}"
if [ "${ALL_D99}" = "1" ]; then
  python scripts_v6/analysis/dti_0210_extract_d99_roi.py \
    --subj "${SUBJ}" --out-host "${OUT_HOST}" --sessions ${SESSIONS} --all-d99 \
    2>&1 | tee -a "${LOG}"
else
  python scripts_v6/analysis/dti_0210_extract_d99_roi.py \
    --subj "${SUBJ}" --out-host "${OUT_HOST}" --sessions ${SESSIONS} \
    2>&1 | tee -a "${LOG}"
fi

echo | tee -a "${LOG}"
echo "==== 跨 session 图 ====" | tee -a "${LOG}"
python scripts_v6/analysis/dti_0220_plot_multises.py \
  --subj "${SUBJ}" --out-host "${OUT_HOST}" \
  2>&1 | tee -a "${LOG}"

echo | tee -a "${LOG}"
echo "==== 单 session 图 ====" | tee -a "${LOG}"
python scripts_v6/analysis/dti_0230_plot_single_ses.py \
  --subj "${SUBJ}" --out-host "${OUT_HOST}" --sessions ${SESSIONS} \
  2>&1 | tee -a "${LOG}"

if [ "${ALL_D99}" = "1" ]; then
  echo | tee -a "${LOG}"
  echo "==== 全 D99 分区图 ====" | tee -a "${LOG}"
  python scripts_v6/analysis/dti_0240_plot_alld99_multises.py \
    --subj "${SUBJ}" --out-host "${OUT_HOST}" \
    --top-n "${TOP_N}" --min-voxels "${MIN_VOXELS}" \
    2>&1 | tee -a "${LOG}"
fi

echo "==== 完成 ====" | tee -a "${LOG}"
echo "汇总: ${OUT_HOST}/${SUBJ}/dti_d99_paper/"
echo "图像: ${OUT_HOST}/${SUBJ}/dti_d99_paper/plots/"
