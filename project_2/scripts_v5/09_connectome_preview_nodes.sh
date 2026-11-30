#!/usr/bin/env bash
# 仅重建 connectome 节点（步骤 1–3），不跑 tck2connectome（快速验证 PrCO 修复）
#
#   OUT_HOST=e:/MRI/project_2_v6 SUBJ=sub-092390 SES=ses-01 \
#     bash scripts_v5/09_connectome_preview_nodes.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

export SKIP_TCK2CONNECTOME=1
export NODE_MASK_MODE="${NODE_MASK_MODE:-final}"
export PROTECT_USE_UNMASKED="${PROTECT_USE_UNMASKED:-1}"
export OUT_ROOT="${OUT_ROOT:-work}"
export OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
unset AW_REL DWI_REL
bash "${SCRIPT_DIR}/09_connectome.sh"
