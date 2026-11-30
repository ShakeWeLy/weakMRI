#!/usr/bin/env bash
# 数据质量概览（复用 scripts/01_qc_info.sh）
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "${SCRIPT_DIR}/../scripts/01_qc_info.sh"
