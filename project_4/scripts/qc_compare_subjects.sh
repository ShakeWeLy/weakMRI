#!/usr/bin/env bash
# 两个不同个体 同一 session 的 NMT 空间对比图（FA / MD）。
# 用法:
#   SUBJ_A=100308 SUBJ_B=150222 SES=ses-post5m bash project_4/scripts/qc_compare_subjects.sh
# 可选: METRICS="dti_fa dti_md"  OUT_ROOT=/e/MRI/project_4
set -euo pipefail
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PY="${PY:-/f/MRI/.tmp_ppt_venv/Scripts/python.exe}"
OUT_ROOT="${OUT_ROOT:-/e/MRI/project_4}"
NMT_SS="${NMT_SS:-${SCRIPT_DIR}/../atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm/NMT_v2.1_sym_05mm_SS.nii.gz}"
SUBJ_A="${SUBJ_A:-100308}"
SUBJ_B="${SUBJ_B:-150222}"
SES="${SES:-ses-post5m}"
METRICS="${METRICS:-dti_fa dti_md}"
OUTDIR="${OUT_ROOT}/_group_meeting"
mkdir -p "${OUTDIR}"

FA_A="${OUT_ROOT}/${SUBJ_A}/${SES}/dwi/align_aw/dti_fa_in_nmt.nii.gz"
FA_B="${OUT_ROOT}/${SUBJ_B}/${SES}/dwi/align_aw/dti_fa_in_nmt.nii.gz"
[ -f "${FA_A}" ] || { echo "ERROR: 缺少 ${FA_A}" >&2; exit 1; }
[ -f "${FA_B}" ] || { echo "ERROR: 缺少 ${FA_B}" >&2; exit 1; }

W() { cygpath -w "$1"; }
PYCMP="$(W "${SCRIPT_DIR}/qc_compare_before_after.py")"
W_NMT="$(W "${NMT_SS}")"

for MET in ${METRICS}; do
  A="${OUT_ROOT}/${SUBJ_A}/${SES}/dwi/align_aw/${MET}_in_nmt.nii.gz"
  B="${OUT_ROOT}/${SUBJ_B}/${SES}/dwi/align_aw/${MET}_in_nmt.nii.gz"
  [ -f "${A}" ] && [ -f "${B}" ] || { echo "SKIP ${MET}: 文件缺失"; continue; }
  if [ "${MET}" = "dti_fa" ]; then FMAX=0.7; else FMAX=auto; fi
  OUT="${OUTDIR}/qc_compare_${MET}_${SUBJ_A}_vs_${SUBJ_B}_${SES}.png"
  echo "==== ${MET}: ${SUBJ_A} vs ${SUBJ_B} (${SES}) ===="
  "${PY}" "${PYCMP}" \
    "$(W "${OUT}")" \
    "${W_NMT}" "${FMAX}" 4 - shared \
    "sub-${SUBJ_A} ${SES}" "$(W "${A}")" - \
    "sub-${SUBJ_B} ${SES}" "$(W "${B}")" -
  echo "  -> ${OUT}"
done
