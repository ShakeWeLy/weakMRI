#!/usr/bin/env bash
# V4 入口：DWI 预处理（+ 可选 AW 依赖）→ DWI↔T1 QC
# 纤维追踪 / 连接组已迁至 scripts_v5
#
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v4/run_one.sh
#   # 正式 V4.2（无 eddy + tight，写到 V4.2 目录）:
#   bash scripts_v4/run_v4_2.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

RESUME="${RESUME:-1}"
SKIP_AW="${SKIP_AW:-0}"
SKIP_AP="${SKIP_AP:-1}"   # V4 默认不跑 AP；解剖只需 AW
ensure_v4_dirs
resolve_t1
resolve_epi

LOG="${OUT_HOST}/${SUBJ}/${SES}/logs/run_one_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "$(dirname "${LOG}")"

{
  echo "==== V4 DWI ${SUBJ} ${SES} ===="
  echo "T1: ${T1_HOST:-无}"
  echo "输出: ${OUT_HOST}/${SUBJ}/${SES}/"
  echo "重点: 05_dwi_mrtrix.sh（默认 SKIP_EDDY=1 + tight mask）"
} | tee "${LOG}"

if [ "${SKIP_AW}" != "1" ]; then
  AW_DONE="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw/${SUBJ}_anat_nsu.nii.gz"
  if [ ! -f "${AW_DONE}" ]; then
    AW_DONE="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw/${SUBJ}_anat_ns.nii.gz"
  fi
  if [ "${RESUME}" = "1" ] && [ -f "${AW_DONE}" ]; then
    echo "[跳过] AW 已有 ${AW_DONE}" | tee -a "${LOG}"
  else
    bash "${SCRIPT_DIR}/02_animal_warper.sh" 2>&1 | tee -a "${LOG}"
  fi
fi

if [ "${SKIP_AP}" != "1" ]; then
  shopt -s nullglob
  _errts=( "${OUT_HOST}/${SUBJ}/${SES}/func_rest/${REST_ID}.results"/errts*.HEAD )
  ERRTS=""
  if [ ${#_errts[@]} -gt 0 ]; then
    ERRTS="${_errts[0]}"
  fi
  shopt -u nullglob
  if [ -z "${EPI_RELS}" ]; then
    echo "[跳过] AP（没有 REST BOLD）" | tee -a "${LOG}"
  elif [ "${RESUME}" = "1" ] && [ -n "${ERRTS}" ]; then
    echo "[跳过] AP 已有 ${ERRTS}" | tee -a "${LOG}"
  else
    bash "${SCRIPT_DIR}/03_afni_proc_rest.sh" 2>&1 | tee -a "${LOG}"
  fi
fi

FOD="${OUT_HOST}/${SUBJ}/${SES}/dwi/fod_wm_norm.mif"
DWI_NII="${PROJ}/data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.nii.gz"
if [ ! -f "${DWI_NII}" ]; then
  echo "[跳过] DTI（没有 ${DWI_NII}）" | tee -a "${LOG}"
elif [ "${RESUME}" = "1" ] && [ -f "${FOD}" ]; then
  echo "[跳过] DTI 已有 ${FOD}" | tee -a "${LOG}"
else
  bash "${SCRIPT_DIR}/05_dwi_mrtrix.sh" 2>&1 | tee -a "${LOG}"
fi

ALIGN="${OUT_HOST}/${SUBJ}/${SES}/dwi/align_aw/dwi2t1.aff12.1D"
B0="${OUT_HOST}/${SUBJ}/${SES}/dwi/mean_b0.nii.gz"
if [ ! -f "${B0}" ]; then
  echo "[跳过] DWI QC（没有 mean_b0）" | tee -a "${LOG}"
elif [ "${RESUME}" = "1" ] && [ -f "${ALIGN}" ]; then
  echo "[跳过] DWI QC 已有 ${ALIGN}" | tee -a "${LOG}"
else
  bash "${SCRIPT_DIR}/06_dwi_qc_aw.sh" 2>&1 | tee -a "${LOG}"
fi

echo "==== V4 DWI 完成 ${SUBJ} ${SES} ====" | tee -a "${LOG}"
echo "下一步纤维追踪: SUBJ=${SUBJ} SES=${SES} bash scripts_v5/07_tractography.sh" | tee -a "${LOG}"
