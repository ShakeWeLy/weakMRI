#!/usr/bin/env bash
# 单独打包 anat_aw 的「关键缺失文件」——主脚本 pack_session_results.sh 因体积
# 排除了它们，导致本地跑 06_dwi_qc_aw / run_macaque_dti 时报缺 shft_WARP / anat_mask。
#
# 打包内容（相对 <id>/<ses>/anat_aw/<sub>_aw/）:
#   必打:  *_anat_mask.nii.gz                     (~42K,  Dice 用脑掩膜)
#          *_composite_linear_to_template.1D      (~168B, 线性到模板)
#          *_composite_linear_to_template_inv.1D  (~168B, 逆矩阵)
#          *_shft_WARP.nii.gz                     (~35M,  非线性 warp 场)
#   可选:  *_shft_WARPINV.nii.gz                  (~35M,  默认不打; INCLUDE_WARPINV=1)
#   补缺:  *_anat_nsu.nii.gz / *_anat_warp2std_nsu.nii.gz（DEST 里已存在则跳过）
#
# 用法（服务器上）:
#   cd ~/MRI/project_4
#   bash scripts/pack_anat_aw_keyfiles.sh
#   IDS="100308" SES_GLOB='ses-post5m' bash scripts/pack_anat_aw_keyfiles.sh   # 只补一个 session
#   DRY_RUN=1 bash scripts/pack_anat_aw_keyfiles.sh                            # 只列出
#   INCLUDE_WARPINV=1 bash scripts/pack_anat_aw_keyfiles.sh                    # 连逆 warp 一起
#   MAKE_TAR=0 bash scripts/pack_anat_aw_keyfiles.sh                           # 不打 tar
#
# 本地下载:
#   scp <user>@<server>:~/MRI/project_4/output/anat_aw_keyfiles_*.tar.gz .
#   或直接把 tar 解到 F:/MRI/project_4/_packed_results/
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -d "${SCRIPT_DIR}/output" ]; then
  PROJ="${SCRIPT_DIR}"
elif [ -d "${SCRIPT_DIR}/../output" ]; then
  PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
else
  PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
fi

SRC_ROOT="${SRC_ROOT:-${PROJ}/output}"
DEST="${DEST:-${PROJ}/output/_packed_results}"
STAMP="$(date +%Y%m%d_%H%M%S)"
TAR_OUT="${TAR_OUT:-${PROJ}/output/anat_aw_keyfiles_${STAMP}.tar.gz}"
MAKE_TAR="${MAKE_TAR:-1}"
DRY_RUN="${DRY_RUN:-0}"
INCLUDE_WARPINV="${INCLUDE_WARPINV:-0}"
SKIP_EXISTING="${SKIP_EXISTING:-1}"
IDS="${IDS:-}"
SES_GLOB="${SES_GLOB:-ses-*}"
FLAT_SES="${FLAT_SES:-ses-pre}"

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

# 与 pack_session_results.sh 相同的三种布局判定
is_result_tree() {
  local root="$1"
  [ -d "${root}/anat_aw" ] || [ -d "${root}/dwi" ] || [ -d "${root}/func_pp" ] \
    || [ -d "${root}/func_rest" ] || [ -d "${root}/qc" ]
}
has_out_tags() {
  local id="$1" root="$2" d
  for d in "${root}/${id}_"*; do
    [ -d "${d}" ] || continue
    is_result_tree "${d}" && return 0
  done
  return 1
}
tag_dir_to_ses() {
  local id="$1" dirname="$2" suffix
  suffix="${dirname#"${id}_"}"
  if [ "${suffix}" = "${dirname}" ] || [ -z "${suffix}" ]; then
    printf '%s\n' "${dirname}"; return 0
  fi
  printf 'ses-%s\n' "${suffix}"
}

# $1 = 文件 basename → 是否属于关键文件
want_base() {
  local base="$1"
  case "${base}" in
    *_anat_mask.nii.gz) return 0 ;;
    *_composite_linear_to_template.1D) return 0 ;;
    *_composite_linear_to_template_inv.1D) return 0 ;;
    *_shft_WARP.nii.gz) return 0 ;;
    *_shft_WARPINV.nii.gz)
      [ "${INCLUDE_WARPINV}" = "1" ] && return 0
      return 1 ;;
    *_anat_nsu.nii.gz|*_anat_warp2std_nsu.nii.gz) return 0 ;;
    *) return 1 ;;
  esac
}

collect_ids() {
  if [ -n "${IDS}" ]; then
    # shellcheck disable=SC2206
    ID_ARR=(${IDS})
    return 0
  fi
  ID_ARR=()
  local d name
  for d in "${SRC_ROOT}"/*; do
    [ -d "${d}" ] || continue
    name="$(basename "${d}")"
    case "${name}" in
      _*|bids|config|atlas|nifti|logs) continue ;;
    esac
    if compgen -G "${d}/${SES_GLOB}" >/dev/null 2>&1; then
      ID_ARR+=("${name}")
    elif has_out_tags "${name}" "${d}"; then
      ID_ARR+=("${name}")
    elif is_result_tree "${d}"; then
      ID_ARR+=("${name}")
    fi
  done
}

# $1 id  $2 ses  $3 session 源目录
pack_one_ses() {
  local id="$1" ses="$2" src="$3"
  local dst="${DEST}/${id}/${ses}"
  local aw awdir f base rel n=0 skip=0

  [ -d "${src}" ] || { log "跳过（无目录）: ${id}/${ses}"; return 0; }

  # anat_aw/<sub>_aw：可能多层，取第一个含关键文件模式的目录
  aw=""
  if [ -d "${src}/anat_aw" ]; then
    aw="$(find "${src}/anat_aw" -mindepth 1 -maxdepth 2 -type d -name '*_aw' 2>/dev/null | head -1 || true)"
    [ -z "${aw}" ] && aw="${src}/anat_aw"
  fi
  if [ -z "${aw}" ] || [ ! -d "${aw}" ]; then
    log "跳过（无 anat_aw）: ${id}/${ses}"
    return 0
  fi
  awdir="${dst}/anat_aw/$(basename "${aw}")"

  while IFS= read -r -d '' f; do
    base="$(basename "${f}")"
    want_base "${base}" || continue
    if [ "${SKIP_EXISTING}" = "1" ] && [ -f "${awdir}/${base}" ]; then
      skip=$((skip + 1))
      continue
    fi
    n=$((n + 1))
    if [ "${DRY_RUN}" = "1" ]; then
      printf '  + %s/%s/anat_aw/%s/%s (%s)\n' \
        "${id}" "${ses}" "$(basename "${aw}")" "${base}" \
        "$(du -h "${f}" | cut -f1)"
      continue
    fi
    mkdir -p "${awdir}"
    cp -a "${f}" "${awdir}/${base}"
  done < <(find "${aw}" -maxdepth 1 -type f -print0 2>/dev/null)

  log "${id}/${ses}: 打包 ${n} 个关键文件$( [ "${skip}" -gt 0 ] && echo "，跳过已存在 ${skip}" )  src=$(basename "${aw}")"
  TOTAL_FILES=$((TOTAL_FILES + n))
  TOTAL_SES=$((TOTAL_SES + 1))
}

# ---------- main ----------
if [ ! -d "${SRC_ROOT}" ]; then
  echo "ERROR: SRC_ROOT 不存在: ${SRC_ROOT}" >&2
  exit 1
fi

collect_ids
if [ "${#ID_ARR[@]}" -eq 0 ]; then
  echo "ERROR: 在 ${SRC_ROOT} 下未发现个体/${SES_GLOB}" >&2
  exit 1
fi

log "SRC_ROOT=${SRC_ROOT}"
log "DEST=${DEST}"
log "IDs=${ID_ARR[*]}  SES_GLOB=${SES_GLOB}  INCLUDE_WARPINV=${INCLUDE_WARPINV}  DRY_RUN=${DRY_RUN}"

TOTAL_FILES=0
TOTAL_SES=0

for id in "${ID_ARR[@]}"; do
  root="${SRC_ROOT}/${id}"
  found=0
  for ses_dir in "${root}"/${SES_GLOB}; do
    [ -d "${ses_dir}" ] || continue
    found=1
    pack_one_ses "${id}" "$(basename "${ses_dir}")" "${ses_dir}"
  done
  for tag_dir in "${root}/${id}_"*; do
    [ -d "${tag_dir}" ] || continue
    is_result_tree "${tag_dir}" || continue
    found=1
    ses="$(tag_dir_to_ses "${id}" "$(basename "${tag_dir}")")"
    log "OUT_TAG: ${id}/$(basename "${tag_dir}") → ${id}/${ses}/"
    pack_one_ses "${id}" "${ses}" "${tag_dir}"
  done
  if [ "${found}" = "0" ] && is_result_tree "${root}"; then
    log "扁平: ${id} → ${id}/${FLAT_SES}/"
    pack_one_ses "${id}" "${FLAT_SES}" "${root}"
  fi
done

log "合计 session=${TOTAL_SES} 新拷文件=${TOTAL_FILES}"

if [ "${DRY_RUN}" = "1" ]; then
  log "DRY_RUN 结束（未拷贝）"
  exit 0
fi

if [ "${TOTAL_FILES}" -eq 0 ]; then
  log "无新文件需要打包（可能已齐全）"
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
