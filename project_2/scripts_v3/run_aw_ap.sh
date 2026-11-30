#!/usr/bin/env bash
# V3 入口：AW → AP → PP（ROI）
# 不做 DWI / 纤维追踪（见 scripts_v4 / scripts_v5）
#
#   SUBJ=sub-16093 SES=ses-01 bash scripts_v3/run_aw_ap.sh
#   SKIP_PP=1 bash scripts_v3/run_aw_ap.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

RESUME="${RESUME:-1}"
SKIP_AP="${SKIP_AP:-0}"
SKIP_PP="${SKIP_PP:-0}"
ensure_v3_dirs
resolve_t1
resolve_epi

LOG="${OUT_HOST}/${SUBJ}/${SES}/logs/run_aw_ap_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "$(dirname "${LOG}")"

{
  echo "==== scripts_v3 ${SUBJ} ${SES}（AW + AP + PP）===="
  echo "输出: ${OUT_HOST}/${SUBJ}/${SES}/"
  echo "NMT: ${NMT_HOST}"
  echo "RESUME=${RESUME} SKIP_AP=${SKIP_AP} SKIP_PP=${SKIP_PP}"
  echo "T1: ${T1_HOST:-无}"
  echo "REST: ${EPI_RELS:-无}"
} | tee "${LOG}"

bash "${SCRIPT_DIR}/01_setup_nmt.sh" 2>&1 | tee -a "${LOG}"

AW_DONE="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw/${SUBJ}_anat_nsu.nii.gz"
if [ ! -f "${AW_DONE}" ]; then
  AW_DONE="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw/${SUBJ}_anat_ns.nii.gz"
fi
if [ "${RESUME}" = "1" ] && [ -f "${AW_DONE}" ]; then
  echo "[跳过] AW 已有 ${AW_DONE}" | tee -a "${LOG}"
else
  bash "${SCRIPT_DIR}/02_animal_warper.sh" 2>&1 | tee -a "${LOG}"
fi

ERRTS=""
if [ "${SKIP_AP}" = "1" ]; then
  echo "[跳过] AP（SKIP_AP=1）" | tee -a "${LOG}"
else
  shopt -s nullglob
  _errts=( "${OUT_HOST}/${SUBJ}/${SES}/func_rest/${REST_ID}.results"/errts*.HEAD )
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

shopt -s nullglob
_errts=( "${OUT_HOST}/${SUBJ}/${SES}/func_rest/${REST_ID}.results"/errts*.HEAD )
ERRTS=""
if [ ${#_errts[@]} -gt 0 ]; then
  ERRTS="${_errts[0]}"
fi
shopt -u nullglob

if [ "${SKIP_PP}" = "1" ]; then
  echo "[跳过] PP ROI（SKIP_PP=1）" | tee -a "${LOG}"
else
  PP_DONE="${OUT_HOST}/${SUBJ}/${SES}/func_pp/${SUBJ}_epi_CHARM_in_NMT_v2.1_sym_05mm_000.netcc"
  if [ -z "${ERRTS}" ]; then
    echo "[跳过] PP ROI（没有 errts）" | tee -a "${LOG}"
  elif [ "${RESUME}" = "1" ] && [ -f "${PP_DONE}" ]; then
    echo "[跳过] PP ROI 已有 ${PP_DONE}" | tee -a "${LOG}"
  else
    bash "${SCRIPT_DIR}/04_pp_roi.sh" 2>&1 | tee -a "${LOG}"
  fi
fi

echo "==== scripts_v3 完成 ${SUBJ} ${SES} ====" | tee -a "${LOG}"
echo "解剖: ${OUT_HOST}/${SUBJ}/${SES}/anat_aw/" | tee -a "${LOG}"
echo "静息: ${OUT_HOST}/${SUBJ}/${SES}/func_rest/" | tee -a "${LOG}"
echo "PP  : ${OUT_HOST}/${SUBJ}/${SES}/func_pp/" | tee -a "${LOG}"
