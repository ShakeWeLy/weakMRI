#!/usr/bin/env bash
# 06c 附属：生成 sub-100308 ses-post5m "修复前 vs 修复后" 对比图与统计。
# 用法:
#   SUBJ=sub-100308 SES=ses-post5m OUT_TAG=100308/ses-post5m bash project_4/scripts/06c_before_after_qc.sh
set -euo pipefail
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

PY="${PY:-/f/MRI/.tmp_ppt_venv/Scripts/python.exe}"
AW="${ANAT_DIR}/${SUBJ}_aw"
QC="${DWI_DIR}/align_aw"
NMT_SS="${NMT_SS:-${ROOT}/project_4/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm/NMT_v2.1_sym_05mm_SS.nii.gz}"

# Windows Python 需要 Windows 路径
W() { cygpath -w "$1"; }
PYCMP="$(W "${SCRIPT_DIR}/qc_compare_before_after.py")"
W_QC="$(W "${QC}")"
W_NMT="$(W "${NMT_SS}")"

# ---- 1) 容器内生成"修复前" FA→T1→NMT ----
cp -f "${SCRIPT_DIR}/_inner_before_after_afni.sh" "${QC}/_inner_before_after_afni.sh"
docker_afni bash /opt/out/dwi/align_aw/_inner_before_after_afni.sh

# ---- 2) 本机渲染前后对比图 ----
# 图 A：T1 上 b0 + DWI mask（修复前盲配准 vs 修复后 autofix）
"${PY}" "${PYCMP}" \
  "${W_QC}\\qc_compare_b0_on_t1.png" \
  "${W_QC}\\anat_nsu_LPI.nii.gz" auto 4 "${W_QC}\\t1_mask_bin.nii.gz" row \
  "Before (blind -maxrot 90)" \
  "${W_QC}\\search\\b0_al_none_lpc+ZZ.nii.gz" "${W_QC}\\search\\mask_al_none_lpc+ZZ_bin.nii.gz" \
  "After (06c autofix)" \
  "${W_QC}\\mean_b0_in_t1.nii.gz" "${W_QC}\\dwi_mask_in_t1_bin.nii.gz"

# 图 B：NMT 上 FA（修复前发白/空 vs 修复后）
"${PY}" "${PYCMP}" \
  "${W_QC}\\qc_compare_fa_on_nmt.png" \
  "${W_NMT}" 0.7 4 - shared \
  "Before (FA in NMT)" \
  "${W_QC}\\dti_fa_in_nmt_before.nii.gz" - \
  "After (FA in NMT)" \
  "${W_QC}\\dti_fa_in_nmt.nii.gz" -

echo "对比图:"
echo "  ${QC}/qc_compare_b0_on_t1.png"
echo "  ${QC}/qc_compare_fa_on_nmt.png"
