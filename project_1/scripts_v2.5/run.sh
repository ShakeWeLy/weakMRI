#!/usr/bin/env bash
# v2.5：v2 T1 配准（复制已有 rigid+cm AW）+ 官方 demo AP
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}/.."
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
mkdir -p "${V25_REL}/logs"

bash scripts_v2.5/02_animal_warper.sh
bash scripts_v2.5/03_afni_proc_rest.sh

echo "==== scripts_v2.5 完成 ===="
echo "解剖: ${AW_REL}/${SUBJ}_aw/"
echo "静息: ${FUNC_REL}/${REST_ID}.results/"
echo "QC  : ${FUNC_REL}/${REST_ID}.results/QC_${REST_ID}/index.html"
