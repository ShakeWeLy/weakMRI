#!/usr/bin/env bash
# 下载 NMT v2 / CHARM / D99（复用 scripts/02_download_atlas.sh）
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "${SCRIPT_DIR}/../scripts/02_download_atlas.sh"
