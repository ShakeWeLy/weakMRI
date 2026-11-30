#!/usr/bin/env bash
# 把 v2 的 rigid+cm @animal_warper 结果放到 v2.5（方法与 scripts_v2/02 相同）
# 默认复制已有 derivatives/v2/anat_aw，避免再跑 20–40 min。
# 若要强制重跑：RERUN_AW=1 bash scripts_v2.5/02_animal_warper.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

mkdir -p "${PROJ}/${AW_REL}" "${PROJ}/${V25_REL}/logs"

SRC="${PROJ}/${SRC_AW_REL}/${SUBJ}_aw"
DST="${PROJ}/${AW_REL}/${SUBJ}_aw"

if [ "${RERUN_AW:-0}" = "1" ]; then
  echo "RERUN_AW=1：调用 scripts_v2/02 后把结果拷到 v2.5"
  bash "${SCRIPT_DIR}/../scripts_v2/02_animal_warper_rigid_cm.sh"
  rm -rf "${DST}"
  cp -a "${PROJ}/derivatives/v2/anat_aw/${SUBJ}_aw" "${DST}"
  cp -a "${PROJ}/derivatives/v2/anat_aw/"qc_init_after_rigid.* "${PROJ}/${AW_REL}/" 2>/dev/null || true
  echo "已写入 ${DST}"
  exit 0
fi

if [ ! -d "${SRC}" ]; then
  echo "ERROR: 缺少 v2 解剖 ${SRC}" >&2
  echo "请先跑 scripts_v2/02_animal_warper_rigid_cm.sh，或 RERUN_AW=1 重跑" >&2
  exit 1
fi

echo "==== v2.5 AW：复制 v2 rigid+cm 解剖 ===="
echo "源: ${SRC}"
echo "目标: ${DST}"
rm -rf "${DST}"
cp -a "${SRC}" "${DST}"
cp -a "${PROJ}/${SRC_AW_REL}/"qc_init_after_rigid.* "${PROJ}/${AW_REL}/" 2>/dev/null || true
ls "${DST}"/*_nsu.nii.gz "${DST}"/*_warp2std_nsu.nii.gz "${DST}"/*_shft_WARP.nii.gz
echo "==== v2.5 AW 就绪 ===="
