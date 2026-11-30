#!/usr/bin/env bash
# 按依赖顺序运行全流程（耗时长：图谱下载 + AW + afni_proc + DTI）
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}/.."

bash scripts/01_qc_info.sh
bash scripts/02_download_atlas.sh
bash scripts/03_animal_warper.sh
bash scripts/04_afni_proc_rest.sh
bash scripts/05_rest_seedcorr.sh
bash scripts/06_dwi_mrtrix.sh
# 追踪可选：
# bash scripts/07_tractography.sh

echo "==== project_1 全流程完成 ===="
