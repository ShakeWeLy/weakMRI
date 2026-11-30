#!/usr/bin/env bash
# scripts_v2 全流程：rigid+cm 解剖 → 标准空间静息态 → DTI → DWI-T1-NMT QC
# 输出: output/${SUBJ}/${SES}/
#
# 跳过种子相关（静息种子相关 / 纤维追踪）：
#   SKIP_SEED=1 bash scripts_v2/run_all.sh
#
# 指定被试与 session：
#   SUBJ=sub-16093 SES=ses-02 bash scripts_v2/run_all.sh
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}/.."
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

echo "==== scripts_v2 ${SUBJ} ${SES} ===="
echo "输出根目录: ${OUT_ROOT}/${SUBJ}/${SES}/"

PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
RESUME="${RESUME:-1}"

bash scripts_v2/00_qc_info.sh

AW_DONE="${PROJ}/${AW_REL}/${SUBJ}_aw/${SUBJ}_anat_ns.nii.gz"
if [ "${RESUME}" = "1" ] && [ -f "${AW_DONE}" ]; then
  echo "[跳过] 02_animal_warper_rigid_cm.sh（已有 ${AW_DONE}）"
else
  bash scripts_v2/02_animal_warper_rigid_cm.sh
fi

ERRTS=""
shopt -s nullglob
_errts_heads=( "${PROJ}/${FUNC_REL}/${REST_ID}.results"/errts*.HEAD )
if [ ${#_errts_heads[@]} -gt 0 ]; then
  ERRTS="${_errts_heads[0]}"
fi
shopt -u nullglob
if [ "${RESUME}" = "1" ] && [ -n "${ERRTS}" ]; then
  echo "[跳过] 03_afni_proc_rest.sh（已有 errts: ${ERRTS}）"
else
  bash scripts_v2/03_afni_proc_rest.sh
fi
if [ "${SKIP_SEED:-0}" != "1" ]; then
  bash scripts_v2/04_rest_seedcorr.sh
else
  echo "[跳过] 04_rest_seedcorr.sh（SKIP_SEED=1）"
fi
bash scripts_v2/05_dwi_mrtrix.sh
if [ "${SKIP_SEED:-0}" != "1" ]; then
  bash scripts_v2/06_tractography.sh
else
  echo "[跳过] 06_tractography.sh（SKIP_SEED=1）"
fi
bash scripts_v2/07_dwi_qc_aw.sh

echo "==== scripts_v2 完成 ${SUBJ} ${SES} ===="
echo "解剖: ${AW_REL}/"
echo "静息: ${FUNC_REL}/"
echo "DTI : ${DWI_REL}/"
echo "DWI QC: ${DWI_REL}/qc_aw/"
