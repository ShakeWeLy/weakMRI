#!/usr/bin/env bash
# V4.1：只重跑问题 session 的 DWI（开 eddy），不跑追踪/连接组（见 V5）。
#
#   bash scripts_v4/run_problem_v4_1.sh
#   SESSIONS="ses-02" bash scripts_v4/run_problem_v4_1.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"

REQUESTED_SUBJ="${SUBJ:-sub-16093}"
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${REQUESTED_SUBJ}"
SESSIONS="${SESSIONS:-ses-01}"
OUT_ROOT="${V41_OUT_ROOT}"
OUT_HOST="${V41_OUT_HOST}"
AW_SOURCE_HOST="${V41_AW_SOURCE_HOST:-e:/MRI/project_2_v4}"
AP_SOURCE_HOST="${V41_AP_SOURCE_HOST:-e:/MRI/project_2_v4}"
SKIP_AP=1
SKIP_AW=0
RESUME="${RESUME:-1}"
export SUBJ OUT_ROOT OUT_HOST SKIP_AP SKIP_AW RESUME
# V4.1 = 有 eddy
export DWI_EDDY_OPTIONS="${V41_EDDY_OPTIONS}"
export DWI_PE_DIR="${V41_DWI_PE_DIR}"
export DWI_READOUT_TIME="${V41_DWI_READOUT_TIME}"
export DWI_REVERSE_PE="${V41_DWI_REVERSE_PE:-}"
export SKIP_EDDY=0

SUMMARY="${OUT_HOST}/${SUBJ}/run_problem_v4_1_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "$(dirname "${SUMMARY}")"

FAIL=0
{
  echo "==== V4.1 DWI problem-session rerun ===="
  echo "subject: ${SUBJ}"
  echo "sessions: ${SESSIONS}"
  echo "output: ${OUT_HOST}"
  echo "eddy_options: ${V41_EDDY_OPTIONS}"
  echo "reverse_pe: ${V41_DWI_REVERSE_PE:-none; topup skipped}"
} | tee "${SUMMARY}"

for SES in ${SESSIONS}; do
  # AW 本身不是本次 DWI 重跑对象，复用已完成的 V4 AW，避免重复执行
  # 代价很高的 @animal_warper；DWI/QC/追踪仍全部写入 V4.1。
  AW_SRC="${AW_SOURCE_HOST}/${SUBJ}/${SES}/anat_aw"
  AW_DST="${OUT_HOST}/${SUBJ}/${SES}/anat_aw"
  AW_DONE="${AW_SRC}/${SUBJ}_aw/${SUBJ}_anat_nsu.nii.gz"
  if [ ! -f "${AW_DONE}" ]; then
    AW_DONE="${AW_SRC}/${SUBJ}_aw/${SUBJ}_anat_ns.nii.gz"
  fi
  if [ -d "${AW_DST}" ] && [ -f "${AW_DONE}" ] && \
      [ ! -f "${AW_DST}/${SUBJ}_aw/${SUBJ}_anat_nsu.nii.gz" ] && \
      [ ! -f "${AW_DST}/${SUBJ}_aw/${SUBJ}_anat_ns.nii.gz" ]; then
    mv "${AW_DST}" "${AW_DST}_INCOMPLETE_$(date +%Y%m%d_%H%M%S)"
  fi
  if [ -f "${AW_DONE}" ] && [ ! -e "${AW_DST}/${SUBJ}_aw" ]; then
    mkdir -p "$(dirname "${AW_DST}")"
    cmd //c "mklink /J $(cygpath -w "${AW_DST}") $(cygpath -w "${AW_SRC}")" \
      >/dev/null 2>&1 || true
    if [ ! -e "${AW_DST}/${SUBJ}_aw" ]; then
      mkdir -p "${AW_DST}"
      cp -a "${AW_SRC}/." "${AW_DST}/"
    fi
  fi
  AP_SRC="${AP_SOURCE_HOST}/${SUBJ}/${SES}/func_rest"
  AP_DST="${OUT_HOST}/${SUBJ}/${SES}/func_rest"
  AP_DONE="$(ls "${AP_SRC}"/output.proc.* 2>/dev/null | head -1 || true)"
  if [ -n "${AP_DONE}" ] && [ ! -e "${AP_DST}/$(basename "${AP_DONE}")" ]; then
    if [ -d "${AP_DST}" ]; then
      mv "${AP_DST}" "${AP_DST}_INCOMPLETE_$(date +%Y%m%d_%H%M%S)"
    fi
    mkdir -p "$(dirname "${AP_DST}")"
    cmd //c "mklink /J $(cygpath -w "${AP_DST}") $(cygpath -w "${AP_SRC}")" \
      >/dev/null 2>&1 || true
    if [ ! -e "${AP_DST}/$(basename "${AP_DONE}")" ]; then
      mkdir -p "${AP_DST}"
      cp -a "${AP_SRC}/." "${AP_DST}/"
    fi
    if [ ! -e "${AP_DST}/$(basename "${AP_DONE}")" ]; then
      echo "ERROR: 无法复用旧 V4 AP 目录: ${AP_SRC}" | tee -a "${SUMMARY}"
      exit 1
    fi
  fi
  DWI_ALIGN_SRC="${AW_SOURCE_HOST}/${SUBJ}/${SES}/dwi/align_aw"
  DWI_ALIGN_SEED="${OUT_HOST}/${SUBJ}/${SES}/dwi/align_aw_seed"
  if [ -f "${DWI_ALIGN_SRC}/dwi2t1.aff12.1D" ]; then
    mkdir -p "${DWI_ALIGN_SEED}"
    cp "${DWI_ALIGN_SRC}/dwi2t1.aff12.1D" "${DWI_ALIGN_SEED}/dwi2t1.aff12.1D"
  fi
  echo | tee -a "${SUMMARY}"
  echo "######## START ${SUBJ} ${SES} $(date) ########" | tee -a "${SUMMARY}"
  if SUBJ="${SUBJ}" SES="${SES}" OUT_ROOT="${OUT_ROOT}" OUT_HOST="${OUT_HOST}" \
      SKIP_AP=1 SKIP_AW=0 RESUME="${RESUME}" SKIP_EDDY=0 \
      DWI_EDDY_OPTIONS="${DWI_EDDY_OPTIONS}" \
      DWI_PE_DIR="${DWI_PE_DIR}" DWI_READOUT_TIME="${DWI_READOUT_TIME}" \
      DWI_REVERSE_PE="${DWI_REVERSE_PE:-}" \
      REUSE_DWI_ALIGN_FROM="/opt/workspace/${OUT_ROOT}/${SUBJ}/${SES}/dwi/align_aw_seed" \
      bash "${SCRIPT_DIR}/run_one.sh" 2>&1 | tee -a "${SUMMARY}"; then
    echo "######## OK ${SUBJ} ${SES} ########" | tee -a "${SUMMARY}"
  else
    status=${PIPESTATUS[0]}
    echo "######## FAIL ${SUBJ} ${SES} exit=${status} ########" | tee -a "${SUMMARY}"
    FAIL=$((FAIL + 1))
  fi
done

echo | tee -a "${SUMMARY}"
echo "==== V4.1 完成 FAIL=${FAIL} $(date) ====" | tee -a "${SUMMARY}"
exit "${FAIL}"
