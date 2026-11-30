#!/usr/bin/env bash
# 静息态后处理：视觉/听觉种子相关 + 运动报告
# 依赖: scripts_v2/03_afni_proc_rest.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
export MSYS_NO_PATHCONV=1

RES_HOST="${PROJ}/${FUNC_REL}/${REST_ID}.results"
OUT_HOST="${PROJ}/${FUNC_REL}/postproc"
mkdir -p "${OUT_HOST}"

if [ ! -d "${RES_HOST}" ]; then
  echo "ERROR: 缺少 ${RES_HOST}，请先跑 scripts_v2/03_afni_proc_rest.sh" >&2
  exit 1
fi

docker run --rm \
  -v "${PROJ}:/opt/workspace" \
  -w /opt/workspace/${FUNC_REL} \
  -e REST_ID="${REST_ID}" \
  afni/afni_make_build \
  bash /opt/workspace/scripts_v2/_rest_seedcorr_inner.sh
