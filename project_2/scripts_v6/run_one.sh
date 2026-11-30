#!/usr/bin/env bash
# V6 全流程单 session：AW → AP → PP → DWI → QC → 追踪 → 连接组
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v6/run_one.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

RESUME="${RESUME:-1}"
SKIP_TCK="${SKIP_TCK:-0}"
SKIP_AP="${SKIP_AP:-0}"
SKIP_PP="${SKIP_PP:-0}"
SKIP_CONNECTOME="${SKIP_CONNECTOME:-0}"
ensure_v6_dirs
resolve_t1
resolve_epi

LOG="${OUT_HOST}/${SUBJ}/${SES}/logs/run_one_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "$(dirname "${LOG}")"

{
  echo "==== V6 ${SUBJ} ${SES} ===="
  echo "T1: ${T1_HOST:-无}"
  echo "REST: ${EPI_RELS:-无}"
  echo "输出: ${OUT_HOST}/${SUBJ}/${SES}/"
} | tee "${LOG}"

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

if [ "${SKIP_TCK}" = "1" ]; then
  echo "[跳过] DTI/追踪（SKIP_TCK=1）" | tee -a "${LOG}"
else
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
  TCK="${OUT_HOST}/${SUBJ}/${SES}/dwi/tracks_${N_SELECT:-1000000}.tck"
  if [ ! -f "${FOD}" ]; then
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
fi

echo "==== V6 完成 ${SUBJ} ${SES} ====" | tee -a "${LOG}"
