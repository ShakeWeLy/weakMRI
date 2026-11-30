#!/usr/bin/env bash
# 批量完整 connectome（节点 + tck2connectome），修复 PrCO 后更新 SC 矩阵
#
#   OUT_HOST=e:/MRI/project_2_v6 SUBJ=sub-092390 bash scripts_v5/09_connectome_batch_full.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
SESSIONS="${SESSIONS:-ses-01 ses-02 ses-03 ses-04 ses-05 ses-06 ses-09}"

export OUT_HOST OUT_ROOT="${OUT_ROOT:-output_v5}"
export NODE_MASK_MODE="${NODE_MASK_MODE:-final}"
export PROTECT_USE_UNMASKED="${PROTECT_USE_UNMASKED:-1}"
export SKIP_TCK2CONNECTOME=0

_nselect_for() {
  local ses="$1"
  local d="${OUT_HOST}/${SUBJ}/${ses}/dwi"
  if [ -f "${d}/tracks_1000000.tck" ]; then
    echo 1000000
  elif [ -f "${d}/tracks_200000.tck" ]; then
    echo 200000
  else
    echo ""
  fi
}

for SES in ${SESSIONS}; do
  NSEL="$(_nselect_for "${SES}")"
  if [ -z "${NSEL}" ]; then
    echo "[跳过] ${SES}: 无 tracks_*.tck" >&2
    continue
  fi
  export SES N_SELECT="${NSEL}"
  unset AW_REL DWI_REL
  echo "==== ${SUBJ} ${SES} N_SELECT=${N_SELECT} full connectome ===="
  bash "${SCRIPT_DIR}/09_connectome.sh"
done

python "$(win_py_path "${SCRIPT_DIR}/09_connectome_roi_audit.py")" \
  --subj-root "$(win_py_path "${OUT_HOST}/${SUBJ}")"

echo "==== connectome 批量完成 ===="
