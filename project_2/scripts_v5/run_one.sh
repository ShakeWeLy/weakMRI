#!/usr/bin/env bash
# V5 入口：DWI（可跳过）→ QC → 纤维追踪 → 连接组
# AW/AP/PP 见 scripts_v3；DWI 正式配方见 scripts_v4
#
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v5/run_one.sh
#   SKIP_CONNECTOME=1 bash scripts_v5/run_one.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

RESUME="${RESUME:-1}"
SKIP_DWI="${SKIP_DWI:-0}"
SKIP_QC="${SKIP_QC:-0}"
SKIP_TCK="${SKIP_TCK:-0}"
SKIP_CONNECTOME="${SKIP_CONNECTOME:-0}"
ensure_v5_dirs
resolve_t1
resolve_epi

LOG="${OUT_HOST}/${SUBJ}/${SES}/logs/run_one_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "$(dirname "${LOG}")"

{
  echo "==== V5 追踪 ${SUBJ} ${SES} ===="
  echo "输出: ${OUT_HOST}/${SUBJ}/${SES}/"
  echo "N_SELECT 默认见 07_tractography.sh（100 万）"
} | tee "${LOG}"

FOD="${OUT_HOST}/${SUBJ}/${SES}/dwi/fod_wm_norm.mif"
DWI_NII="${PROJ}/data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.nii.gz"

if [ "${SKIP_DWI}" = "1" ]; then
  echo "[跳过] DWI（SKIP_DWI=1）" | tee -a "${LOG}"
elif [ ! -f "${DWI_NII}" ]; then
  echo "[跳过] DTI（没有 ${DWI_NII}）" | tee -a "${LOG}"
elif [ "${RESUME}" = "1" ] && [ -f "${FOD}" ]; then
  echo "[跳过] DTI 已有 ${FOD}" | tee -a "${LOG}"
else
  bash "${SCRIPT_DIR}/05_dwi_mrtrix.sh" 2>&1 | tee -a "${LOG}"
fi

if [ "${SKIP_QC}" = "1" ]; then
  echo "[跳过] DWI QC（SKIP_QC=1）" | tee -a "${LOG}"
else
  ALIGN="${OUT_HOST}/${SUBJ}/${SES}/dwi/align_aw/dwi2t1.aff12.1D"
  B0="${OUT_HOST}/${SUBJ}/${SES}/dwi/mean_b0.nii.gz"
  if [ ! -f "${B0}" ]; then
    echo "[跳过] DWI QC（没有 mean_b0）" | tee -a "${LOG}"
  elif [ "${RESUME}" = "1" ] && [ -f "${ALIGN}" ]; then
    echo "[跳过] DWI QC 已有 ${ALIGN}" | tee -a "${LOG}"
  else
    bash "${SCRIPT_DIR}/06_dwi_qc_aw.sh" 2>&1 | tee -a "${LOG}"
  fi
fi

TCK="${OUT_HOST}/${SUBJ}/${SES}/dwi/tracks_${N_SELECT:-1000000}.tck"
if [ "${SKIP_TCK}" = "1" ]; then
  echo "[跳过] 追踪（SKIP_TCK=1）" | tee -a "${LOG}"
elif [ ! -f "${FOD}" ]; then
  echo "[跳过] 追踪（没有 FOD）" | tee -a "${LOG}"
elif [ "${RESUME}" = "1" ] && [ -f "${TCK}" ]; then
  echo "[跳过] 追踪已有 ${TCK}" | tee -a "${LOG}"
else
  bash "${SCRIPT_DIR}/07_tractography.sh" 2>&1 | tee -a "${LOG}"
fi

CONN="${OUT_HOST}/${SUBJ}/${SES}/dwi/connectome/connectome_count.csv"
if [ "${SKIP_CONNECTOME}" = "1" ]; then
  echo "[跳过] 连接组（SKIP_CONNECTOME=1）" | tee -a "${LOG}"
elif [ ! -f "${TCK}" ]; then
  echo "[跳过] 连接组（没有 tracks）" | tee -a "${LOG}"
elif [ "${RESUME}" = "1" ] && [ -f "${CONN}" ]; then
  echo "[跳过] 连接组已有 ${CONN}" | tee -a "${LOG}"
else
  bash "${SCRIPT_DIR}/09_connectome.sh" 2>&1 | tee -a "${LOG}"
fi

echo "==== V5 完成 ${SUBJ} ${SES} ====" | tee -a "${LOG}"
