#!/usr/bin/env bash
# 批量重建 connectome 节点（步骤 1–3），用于修复 PrCO 等小 ROI
#
# 适用于 OUT_HOST 下直接 sub-092390/ses-XX 布局（无 output_v6 子目录）:
#
#   OUT_HOST=e:/MRI/project_2_v6 SUBJ=sub-092390 \
#     bash scripts_v5/09_connectome_batch_nodes.sh
#
# 可选 SESSIONS="ses-01 ses-04"
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
SESSIONS="${SESSIONS:-ses-01 ses-02 ses-03 ses-04 ses-05 ses-06 ses-09}"
NODE_MASK_MODE="${NODE_MASK_MODE:-final}"
PROTECT_USE_UNMASKED="${PROTECT_USE_UNMASKED:-1}"

# Docker 挂载：OUT_HOST → /opt/workspace/${OUT_ROOT}（v6 数据用 OUT_ROOT=output_v5）
export OUT_ROOT="${OUT_ROOT:-output_v5}"
export NODE_MASK_MODE PROTECT_USE_UNMASKED SKIP_TCK2CONNECTOME=1

for SES in ${SESSIONS}; do
  export SES
  unset AW_REL DWI_REL
  echo "==== ${SUBJ} ${SES} NODE_MASK_MODE=${NODE_MASK_MODE} ===="
  bash "${SCRIPT_DIR}/09_connectome.sh"
done

python "$(win_py_path "${SCRIPT_DIR}/09_connectome_roi_audit.py")" \
  --subj-root "$(win_py_path "${OUT_HOST}/${SUBJ}")"
