#!/usr/bin/env bash
# 兼容入口：转发到通用脚本 run_macaque_dti.sh
# 推荐直接用: bash project_4/scripts/run_macaque_dti.sh 00265
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec bash "${SCRIPT_DIR}/run_macaque_dti.sh" 00265 "$@"
