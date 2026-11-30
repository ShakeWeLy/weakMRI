#!/usr/bin/env bash
# 遍历服务器 output 下所有 个体/session，打包「直接结果」
# （QC 图、FA/MD 统计与轻量图、功能连接 .netcc/SVG、结构连接 CSV 等）
# 排除轨迹 .tck、FOD .mif、errts、原始 BIDS/nifti、大 WARP 等。
#
# 服务器目录约定（与 check_dti_status.sh 一致）:
#   ${SRC_ROOT}/<id>/<ses>/{anat_aw,dwi,func_pp,func_rest,qc,...}
# 例: output/081026/ses-pre/dwi/dti_fa.nii.gz
#
# 用法（在服务器上）:
#   bash project_4/scripts/pack_session_results.sh
#   SRC_ROOT=/path/to/project_4/output DEST=/tmp/pack_out \
#     bash project_4/scripts/pack_session_results.sh
#   IDS="081026 00265" SES_GLOB='ses-pre' bash ...   # 只打指定个体/术前
#   DRY_RUN=1 bash ...                               # 只列将要拷贝的文件
#   MAKE_TAR=0 bash ...                              # 只同步到 DEST，不打 tar
#
# 本地下载示例（打包完成后）:
#   scp user@server:/path/to/macaque_results_*.tar.gz .
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# 支持放在 project_4/scripts/ 或 project_4/ 根目录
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
TAR_OUT="${TAR_OUT:-${PROJ}/output/macaque_session_results_${STAMP}.tar.gz}"
MAKE_TAR="${MAKE_TAR:-1}"
DRY_RUN="${DRY_RUN:-0}"
# 空格分隔；空 = 自动发现 SRC_ROOT 下一级目录（排除 _* 与 bids 等）
IDS="${IDS:-}"
# session 名 glob，默认所有 ses-*
SES_GLOB="${SES_GLOB:-ses-*}"
# 扁平个体（结果直接在 id/ 下、无 ses-*）打进 DEST 时用的伪 session 名
FLAT_SES="${FLAT_SES:-ses-pre}"
# 是否附带轻量指标 NIfTI（FA/MD/AD/RD、mean_b0、对齐后 FA 等；仍排除 errts/FOD/WARP）
INCLUDE_NIFTI="${INCLUDE_NIFTI:-1}"

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

# 目录是否含管线结果子文件夹
is_result_tree() {
  local root="$1"
  [ -d "${root}/anat_aw" ] || [ -d "${root}/dwi" ] || [ -d "${root}/func_pp" ] \
    || [ -d "${root}/func_rest" ] || [ -d "${root}/qc" ]
}

# 扁平：结果直接在 id/ 下
is_flat_subject() { is_result_tree "$1"; }

# OUT_TAG 布局：id/id_pre、id/id_post1m（与本地 150222_pre 同构，挂在个体下）
has_out_tags() {
  local id="$1" root="$2" d
  for d in "${root}/${id}_"*; do
    [ -d "${d}" ] || continue
    if is_result_tree "${d}"; then
      return 0
    fi
  done
  return 1
}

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

# $1 = 相对 session 根的路径，如 dwi/stats_fa.txt
want_path() {
  local rel="$1"
  local base="${rel##*/}"

  # 排除目录型大块
  case "${rel}" in
    nifti/*|bids/*|logs/*|atlas/*) return 1 ;;
    func_rest/work/*) return 1 ;;
  esac

  case "${base}" in
    *.tck|*.mif) return 1 ;;
    errts.nii.gz|errts*.BRIK.gz|errts*.BRIK|errts*.HEAD) return 1 ;;
    *_shft_WARP.nii.gz|*_shft_WARPINV.nii.gz) return 1 ;;
    sub-*_anat.nii.gz|sub-*_anat_ns.nii.gz|sub-*_anat_nsu.nii.gz) return 1 ;;
    sub-*_anat_warp2std*.nii.gz|NMT_v2.1*.nii.gz) return 1 ;;
    CHARM_in_NMT*.nii.gz|D99_atlas_in_NMT*.nii.gz|NMT2_in_*.nii.gz) return 1 ;;
    CHARM_in_sub-*.nii.gz|D99_in_sub-*.nii.gz|SEG_in_sub-*.nii.gz) return 1 ;;
    *+orig.BRIK.gz|*+orig.HEAD|*+tlrc.BRIK.gz|*+tlrc.HEAD)
      # func_rest 里只保留摘要文本，不打整套 BRIK；TSNR 可选
      case "${base}" in
        TSNR.*+tlrc.*|corr_brain+tlrc.*|final_epi_vr_base*) 
          [ "${INCLUDE_NIFTI}" = "1" ] && return 0
          return 1 ;;
        *) return 1 ;;
      esac
      ;;
  esac

  case "${base}" in
    *.txt|*.tsv|*.csv|*.json|*.1D|*.netcc|*.roidat|*.svg|*.html|*.md|*.png|*.jpg|*.jpeg|*.gif|*.xls|*.xlsx)
      return 0 ;;
    *.aff12.1D) return 0 ;;
    orient_choice.txt|orient.txt) return 0 ;;
  esac

  if [ "${INCLUDE_NIFTI}" = "1" ]; then
    case "${rel}" in
      dwi/dti_*.nii.gz|dwi/mean_b0.nii.gz|dwi/dwi_mask.nii.gz|dwi/tdi.nii.gz) return 0 ;;
      dwi/align_aw/*.nii.gz) return 0 ;;
      func_pp/mean_epi*.nii.gz|func_pp/tsnr*.nii.gz|func_pp/brainmask*.nii.gz) return 0 ;;
      func_pp/*_epi_CHARM*.nii.gz|func_pp/*_epi_D99*.nii.gz) return 0 ;;
      qc/*.nii.gz) return 0 ;;
    esac
  fi

  return 1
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
    # A) id/ses-*  B) id/id_pre（OUT_TAG）  C) 扁平 id/{anat_aw,...}
    if compgen -G "${d}/${SES_GLOB}" >/dev/null 2>&1; then
      ID_ARR+=("${name}")
    elif has_out_tags "${name}" "${d}"; then
      ID_ARR+=("${name}")
    elif is_flat_subject "${d}"; then
      ID_ARR+=("${name}")
    fi
  done
}

# $1 id  $2 ses标签  $3 实际源目录（可为 id/ses 或扁平的 id/）
pack_one_ses() {
  local id="$1" ses="$2" src="$3"
  local dst="${DEST}/${id}/${ses}"
  local rel f n=0

  if [ ! -d "${src}" ]; then
    log "跳过（无目录）: ${id}/${ses} <- ${src}"
    return 0
  fi

  while IFS= read -r -d '' f; do
    rel="${f#"${src}"/}"
    if ! want_path "${rel}"; then
      continue
    fi
    n=$((n + 1))
    if [ "${DRY_RUN}" = "1" ]; then
      printf '  + %s/%s/%s\n' "${id}" "${ses}" "${rel}"
      continue
    fi
    mkdir -p "${dst}/$(dirname "${rel}")"
    cp -a "${f}" "${dst}/${rel}"
  done < <(find "${src}" -type f -print0 2>/dev/null)

  log "${id}/${ses}: 选中 ${n} 个文件  (src=$(basename "${src}")$( [ "$(basename "${src}")" = "${ses}" ] || echo " [flat→${ses}]" ))"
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
  echo "ERROR: 在 ${SRC_ROOT} 下未发现 个体/${SES_GLOB} 或扁平结果目录" >&2
  exit 1
fi

log "SRC_ROOT=${SRC_ROOT}"
log "DEST=${DEST}"
log "个体数=${#ID_ARR[@]}  SES_GLOB=${SES_GLOB}  FLAT_SES=${FLAT_SES}  INCLUDE_NIFTI=${INCLUDE_NIFTI}  DRY_RUN=${DRY_RUN}"
log "IDs: ${ID_ARR[*]}"

if [ "${DRY_RUN}" != "1" ]; then
  mkdir -p "${DEST}"
  cat > "${DEST}/PACK_README.txt" <<EOF
打包时间: $(date -Iseconds 2>/dev/null || date)
SRC_ROOT: ${SRC_ROOT}
内容: QC 图、文本统计、.netcc/.svg、connectome CSV、轻量 FA/MD 等
排除: tracks*.tck, *.mif, errts, 原始 nifti/bids, 大 WARP/nsu 解剖体积
目录: <id>/<ses>/...
布局: id/ses-* | id/id_pre（OUT_TAG→ses-*）| 扁平 id/ → <id>/${FLAT_SES}/
EOF
fi

TOTAL_FILES=0
TOTAL_SES=0

for id in "${ID_ARR[@]}"; do
  root="${SRC_ROOT}/${id}"
  found=0
  # A) 标准 ses-*
  for ses_dir in "${root}"/${SES_GLOB}; do
    [ -d "${ses_dir}" ] || continue
    found=1
    ses="$(basename "${ses_dir}")"
    pack_one_ses "${id}" "${ses}" "${ses_dir}"
  done
  # B) OUT_TAG：100308/100308_pre → 打成 100308/ses-pre/
  for tag_dir in "${root}/${id}_"*; do
    [ -d "${tag_dir}" ] || continue
    is_result_tree "${tag_dir}" || continue
    found=1
    tag_base="$(basename "${tag_dir}")"
    ses="$(tag_dir_to_ses "${id}" "${tag_base}")"
    log "OUT_TAG: ${id}/${tag_base} → ${id}/${ses}/"
    pack_one_ses "${id}" "${ses}" "${tag_dir}"
  done
  # C) 扁平
  if [ "${found}" = "0" ] && is_flat_subject "${root}"; then
    log "注意: ${id} 无 ses/OUT_TAG，按扁平打入 ${id}/${FLAT_SES}/"
    pack_one_ses "${id}" "${FLAT_SES}" "${root}"
  elif [ "${found}" = "0" ]; then
    log "跳过 ${id}: 无 ${SES_GLOB}、无 ${id}_* 结果目录、也不扁平"
  fi
done

log "合计 session=${TOTAL_SES} 文件=${TOTAL_FILES}"

if [ "${DRY_RUN}" = "1" ]; then
  log "DRY_RUN 结束（未拷贝、未打 tar）"
  exit 0
fi

if [ "${MAKE_TAR}" = "1" ]; then
  mkdir -p "$(dirname "${TAR_OUT}")"
  # 在 DEST 父目录打 tar，归档名为 DEST 的 basename
  parent="$(cd "$(dirname "${DEST}")" && pwd)"
  base="$(basename "${DEST}")"
  tar -C "${parent}" -czf "${TAR_OUT}" "${base}"
  log "已生成: ${TAR_OUT}"
  ls -lh "${TAR_OUT}"
  log "下载: scp <user>@<server>:${TAR_OUT} ."
else
  log "MAKE_TAR=0，结果在: ${DEST}"
fi
