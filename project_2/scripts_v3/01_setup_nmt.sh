#!/usr/bin/env bash
# 确认 NMT v2.1 可用（优先用 demo 里已解压的图谱）
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SS="${NMT_HOST}/NMT_v2.1_sym_05mm/NMT_v2.1_sym_05mm_SS.nii.gz"
if [ ! -f "${SS}" ]; then
  echo "ERROR: 未找到 NMT v2.1: ${SS}" >&2
  echo "请确认 demo 图谱存在，或设置 NMT_HOST=... 指向 NMT_v2.1_sym 根目录" >&2
  exit 1
fi
echo "NMT v2.1 OK: ${SS}"
ls "${NMT_HOST}/NMT_v2.1_sym_05mm/"*SS.nii.gz \
   "${NMT_HOST}/NMT_v2.1_sym_05mm/"*brainmask.nii.gz \
   "${NMT_HOST}/NMT_v2.1_sym_05mm/"CHARM*.nii.gz \
   "${NMT_HOST}/NMT_v2.1_sym_05mm/"D99*.nii.gz
