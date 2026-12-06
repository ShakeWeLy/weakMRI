#!/usr/bin/env bash
# 检查 b0→T1 是否还有残余旋转/平移（在当前结果上再做一次小范围刚体搜索）。
# 用法:
#   SUBJ=sub-100308 SES=ses-post5m OUT_TAG=100308/ses-post5m bash project_4/scripts/check_residual_dwi2t1.sh
set -euo pipefail
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

QC="${DWI_DIR}/align_aw"
cp -f "${SCRIPT_DIR}/_inner_residual_check.sh" "${QC}/_inner_residual_check.sh"
docker_afni bash /opt/out/dwi/align_aw/_inner_residual_check.sh
