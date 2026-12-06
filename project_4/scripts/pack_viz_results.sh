#!/usr/bin/env bash
# 打包 viz 可视化结果：收集 output 下所有 <...>/dwi/viz/（PNG + stats JSON）
# 成 <id>/<ses>/viz/... 结构并打 tar.gz，方便 scp 到本地。
# 排除 .tck/.mif 等大文件；支持标准 ses-*、OUT_TAG（id_pre→ses-pre）与扁平三种布局。
#
# 用法（服务器）:
#   cd ~/MRI/project_4
#   bash project_4/scripts/pack_viz_results.sh
#   IDS="081026 100308" SES_GLOB='ses-*' bash ...
#   DRY_RUN=1 bash ...          # 只列出将要打包的文件
#   MAKE_TAR=0 bash ...         # 只同步到 DEST，不打 tar
#
# 本地下载:
#   scp user@server:~/MRI/project_4/output/viz_results_*.tar.gz .
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -d "${SCRIPT_DIR}/output" ]; then
  PROJ="${SCRIPT_DIR}"
else
  PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
fi

SRC_ROOT="${SRC_ROOT:-${PROJ}/output}"
DEST="${DEST:-${PROJ}/output/_packed_viz}"
STAMP="$(date +%Y%m%d_%H%M%S)"
TAR_OUT="${TAR_OUT:-${PROJ}/output/viz_results_${STAMP}.tar.gz}"
MAKE_TAR="${MAKE_TAR:-1}"
DRY_RUN="${DRY_RUN:-0}"
IDS="${IDS:-}"                 # 空格分隔，空 = 全部个体
SES_GLOB="${SES_GLOB:-ses-*}"  # session 名 glob
FLAT_SES="${FLAT_SES:-ses-pre}"  # 扁平个体（无 session 层）打包用的伪 session 名

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

# 100308_pre → ses-pre ；150222_post2p5m → ses-post2p5m
tag_dir_to_ses() {
  local id="$1" dirname="$2" suffix
  suffix="${dirname#"${id}_"}"
  if [ "${suffix}" = "${dirname}" ] || [ -z "${suffix}" ]; then
    printf '%s\n' "${dirname}"
    return 0
  fi
  printf 'ses-%s\n' "${suffix}"
}

want_id() {
  [ -z "${IDS}" ] && return 0
  local x
  for x in ${IDS}; do
    [ "${x}" = "$1" ] && return 0
  done
  return 1
}

if [ ! -d "${SRC_ROOT}" ]; then
  echo "ERROR: SRC_ROOT 不存在: ${SRC_ROOT}" >&2
  exit 1
fi

log "SRC_ROOT=${SRC_ROOT}"
log "DEST=${DEST}"
log "IDS=${IDS:-全部}  SES_GLOB=${SES_GLOB}  DRY_RUN=${DRY_RUN}"

if [ "${DRY_RUN}" != "1" ]; then
  mkdir -p "${DEST}"
  cat > "${DEST}/PACK_README.txt" <<EOF
打包时间: $(date -Iseconds 2>/dev/null || date)
SRC_ROOT: ${SRC_ROOT}
内容: dwi/viz/ 下的 3D 纤维可视化 PNG 与 stats JSON（viz_tractography.py 产物）
目录: <id>/<ses>/viz/...
布局: id/ses-* | id/id_pre（OUT_TAG→ses-*）| 扁平 id/ → <id>/${FLAT_SES}/
EOF
fi

TOTAL_FILES=0
TOTAL_SES=0
FOUND_ANY=0

while IFS= read -r viz; do
  FOUND_ANY=1
  rel="${viz#"${SRC_ROOT}"/}"
  top="${rel%/dwi/viz}"           # 081026/ses-pre 或 081026
  id="${top%%/*}"
  if [ "${top}" = "${id}" ]; then
    ses="${FLAT_SES}"             # 扁平
  else
    second="${top#*/}"
    case "${second}" in
      "${id}"_*) ses="$(tag_dir_to_ses "${id}" "${second}")" ;;  # OUT_TAG
      *)         ses="${second}" ;;
    esac
  fi

  want_id "${id}" || continue
  case "${ses}" in
    ${SES_GLOB}) ;;
    *) continue ;;
  esac

  dst="${DEST}/${id}/${ses}/viz"
  n=0
  while IFS= read -r -d '' f; do
    relf="${f#"${viz}"/}"
    n=$((n + 1))
    if [ "${DRY_RUN}" = "1" ]; then
      printf '  + %s/%s/viz/%s\n' "${id}" "${ses}" "${relf}"
      continue
    fi
    mkdir -p "${dst}/$(dirname "${relf}")"
    cp -a "${f}" "${dst}/${relf}"
  done < <(find "${viz}" -type f -print0 2>/dev/null)

  log "${id}/${ses}: ${n} 个文件 (src=${top})"
  TOTAL_FILES=$((TOTAL_FILES + n))
  TOTAL_SES=$((TOTAL_SES + 1))
done < <(find -L "${SRC_ROOT}" -type d -path '*/dwi/viz' | sort)

if [ "${FOUND_ANY}" = "0" ]; then
  echo "ERROR: ${SRC_ROOT} 下没有 */dwi/viz 目录（先跑 11_viz_tractography.sh）" >&2
  exit 1
fi

# 批量清单/日志（可选，放归档根）
if [ "${DRY_RUN}" != "1" ]; then
  for f in "${SRC_ROOT}"/viz_batch_summary.csv "${SRC_ROOT}"/viz_batch_*.log; do
    [ -f "${f}" ] && cp -a "${f}" "${DEST}/"
  done
fi

log "合计 session=${TOTAL_SES} 文件=${TOTAL_FILES}"

if [ "${DRY_RUN}" = "1" ]; then
  log "DRY_RUN 结束（未拷贝、未打 tar）"
  exit 0
fi

if [ "${MAKE_TAR}" = "1" ]; then
  mkdir -p "$(dirname "${TAR_OUT}")"
  parent="$(cd "$(dirname "${DEST}")" && pwd)"
  base="$(basename "${DEST}")"
  tar -C "${parent}" -czf "${TAR_OUT}" "${base}"
  log "已生成: ${TAR_OUT}"
  ls -lh "${TAR_OUT}"
  log "下载: scp <user>@<server>:${TAR_OUT} ."
else
  log "MAKE_TAR=0，结果在: ${DEST}"
fi
