#!/usr/bin/env bash
# 跨 session 审计 connectome ROI 体素（PrCO 等）
#
#   OUT_HOST=e:/MRI/project_2_v6 SUBJ=sub-092390 bash scripts_v5/09_connectome_roi_audit.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ_ROOT="${OUT_HOST}/${SUBJ}"
PY_AUDIT="$(win_py_path "${SCRIPT_DIR}/09_connectome_roi_audit.py")"
SUBJ_ROOT_PY="$(win_py_path "${SUBJ_ROOT}")"
python "${PY_AUDIT}" --subj-root "${SUBJ_ROOT_PY}" "$@"
