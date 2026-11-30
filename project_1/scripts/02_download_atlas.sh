#!/usr/bin/env bash
# 下载 AFNI 猕猴标准模板 NMT v2（对称版）及 CHARM/D99 图谱
# 文档: https://afni.nimh.nih.gov/pub/dist/doc/htmldoc/nonhuman/macaque_tempatl/template_nmtv2.html
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
ATLAS="${PROJ}/atlas"
mkdir -p "${ATLAS}"
cd "${ATLAS}"

NMT_TGZ="NMT_v2.0_sym.tgz"
NMT_URL="https://afni.nimh.nih.gov/pub/dist/atlases/macaque/nmt/NMT_v2.0_sym.tgz"

if [ ! -d NMT_v2.0_sym ]; then
  if [ ! -f "${NMT_TGZ}" ]; then
    echo "下载 ${NMT_URL} ..."
    curl -L --fail --retry 5 --retry-delay 5 -o "${NMT_TGZ}" "${NMT_URL}"
  fi
  echo "解压 ${NMT_TGZ} ..."
  tar -xf "${NMT_TGZ}"
fi

# 列出关键文件
echo
echo "=== NMT 目录内容 ==="
find NMT_v2.0_sym -maxdepth 2 -type f \( -name "*.nii.gz" -o -name "README*" -o -name "*.txt" \) | sort
echo
echo "图谱就绪: ${ATLAS}/NMT_v2.0_sym"
