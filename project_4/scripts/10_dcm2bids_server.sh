#!/usr/bin/env bash
# 服务器：原始 DICOM → BIDS（dcm2bids）
# 从 run_macaque_dti.sh / run_081026_full.sh 的 BIDS 段抽出，可单独跑。
#
# 数据布局（自动找）:
#   ~/MRI/project_4/data/<ID>/M-<ID>_PID-.../
#   ~/MRI/project_4/data/<ID>/<时间点>/M-<ID>_PID-.../
#
# 用法:
#   cd ~/MRI/project_4
#   bash scripts/10_dcm2bids_server.sh 00265                 # 默认 MODE=dti（T1+DWI）
#   MODE=full bash scripts/10_dcm2bids_server.sh 081026      # T1+rest+PA+DWI
#   SES=ses-pre MODE=dti bash scripts/10_dcm2bids_server.sh 00238
#   LIST=1 bash scripts/10_dcm2bids_server.sh 00265          # 只列序列，不转换
#   DRY_RUN=1 bash scripts/10_dcm2bids_server.sh 00265       # 探测序列号，不跑 dcm2bids
#   FORCE=1 bash scripts/10_dcm2bids_server.sh 00265         # 已有 BIDS 也重转
#   T1_SERIES=901 DTI_SERIES=1601 bash scripts/10_dcm2bids_server.sh 00265
#   RAW_SESS=/path/to/M-00265_PID-... bash scripts/10_dcm2bids_server.sh 00265
#
# 输出:
#   output/<ID>/bids/sub-<ID>/<ses>/{anat,dwi[,func,fmap]}/
#   output/<ID>/config/config_<ses>.json

# 先定路径（在 set -u / module 之前；部分环境下 BASH_SOURCE 会 unbound）
_SELF="${BASH_SOURCE[0]:-$0}"
SCRIPT_DIR="$(cd "$(dirname "${_SELF}")" && pwd)"
unset _SELF

# 工程根 = scripts/ 的上一级；若不像 project_4 则回退 $HOME/MRI/project_4
_resolve_proj() {
  local cand
  cand="$(cd "${SCRIPT_DIR}/.." && pwd)"
  if [ -d "${cand}/scripts" ] && { [ -d "${cand}/data" ] || [ -d "${cand}/output" ]; }; then
    printf '%s\n' "${cand}"
    return 0
  fi
  if [ -d "${HOME}/MRI/project_4/scripts" ]; then
    printf '%s\n' "${HOME}/MRI/project_4"
    return 0
  fi
  printf '%s\n' "${cand}"
}
PROJ="${PROJ:-$(_resolve_proj)}"

set -euo pipefail

# ---------- 服务器环境（module 脚本常不兼容 nounset，短暂关闭 -u）----------
set +u
if ! command -v module >/dev/null 2>&1; then
  for f in /etc/profile.d/modules.sh /usr/share/Modules/init/bash; do
    [ -f "$f" ] && { # shellcheck disable=SC1090
      source "$f"; break; }
  done
fi
if command -v module >/dev/null 2>&1; then
  module load dcm2niix/1.0.20230411 ancPython/1.1.0 2>/dev/null || \
    echo "WARN: module load 失败，使用当前 PATH" >&2
fi
set -u

PART="${1:-${SUB:-${PART:-}}}"
PART="${PART#sub-}"
[ -n "${PART}" ] || {
  echo "用法: bash $0 <个体ID>   例: bash $0 00265" >&2
  exit 1
}
SUBJ="sub-${PART}"

SES="${SES:-ses-pre}"
# dti = 仅 T1+DWI；full = T1+rest+PA+DWI
MODE="${MODE:-dti}"
RAW_ROOT="${RAW_ROOT:-${PROJ}/data/${PART}}"
OUT_ROOT="${OUT_ROOT:-${PROJ}/output/${PART}}"
BIDS_DIR="${BIDS_DIR:-${OUT_ROOT}/bids}"
RAW_SESS="${RAW_SESS:-}"

DRY_RUN="${DRY_RUN:-0}"
FORCE="${FORCE:-0}"
LIST="${LIST:-0}"

T1_SERIES="${T1_SERIES:-}"
DTI_SERIES="${DTI_SERIES:-}"
REST_SERIES="${REST_SERIES:-}"
PA_SERIES="${PA_SERIES:-}"
T1_DIR="${T1_DIR:-}"
DTI_DIR="${DTI_DIR:-}"
REST_DIR="${REST_DIR:-}"
PA_DIR="${PA_DIR:-}"

log() { echo "[$(date '+%F %T')] $*"; }

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "ERROR: 找不到命令 $1（请 module load dcm2niix / ancPython，或把 dcm2bids 放进 PATH）" >&2
    exit 1
  }
}

find_raw_session() {
  if [ -n "${RAW_SESS}" ]; then
    [ -d "${RAW_SESS}" ] || { echo "ERROR: RAW_SESS 不存在 ${RAW_SESS}" >&2; return 1; }
    printf '%s\n' "${RAW_SESS}"
    return 0
  fi
  [ -d "${RAW_ROOT}" ] || {
    echo "ERROR: 原始数据目录不存在 ${RAW_ROOT}" >&2
    echo "  可用 RAW_ROOT= 或 RAW_SESS= 指定" >&2
    return 1
  }
  local hit
  hit="$(find "${RAW_ROOT}" -maxdepth 4 -type d -name "M-${PART}_PID-*" 2>/dev/null | head -1 || true)"
  [ -n "${hit}" ] || {
    echo "ERROR: ${RAW_ROOT} 下找不到 M-${PART}_PID-*" >&2
    return 1
  }
  printf '%s\n' "${hit}"
}

series_num_from_dir() {
  basename "$1" | grep -oE '[0-9]+$' || true
}

list_series() {
  local sess="$1" d n
  echo "==== 序列目录: ${sess} ===="
  printf '%-6s  %-8s  %s\n' "files" "Series#" "dirname"
  while IFS= read -r d; do
    [ -d "$d" ] || continue
    n="$(find "$d" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')"
    printf '%-6s  %-8s  %s\n' "${n}" "$(series_num_from_dir "$d")" "$(basename "$d")"
  done < <(find "${sess}" -maxdepth 1 -mindepth 1 -type d | sort)
}

detect_t1() {
  local sess="$1" d best="" best_n=-1 n
  while IFS= read -r d; do
    [ -d "$d" ] || continue
    case "$(basename "$d")" in *MPR*|*2.0mm*|*mpr*) continue ;; esac
    n="$(find "$d" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')"
    if [ "${n}" -gt "${best_n}" ]; then best="$d"; best_n="$n"; fi
  done < <(find "${sess}" -maxdepth 1 -type d -regex '.*/t1_gre_fsp_3d_sag_[0-9]+' 2>/dev/null)
  if [ -z "${best}" ]; then
    while IFS= read -r d; do
      case "$(basename "$d")" in *MPR*|*mpr*) continue ;; esac
      n="$(find "$d" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')"
      if [ "${n}" -gt "${best_n}" ]; then best="$d"; best_n="$n"; fi
    done < <(find "${sess}" -maxdepth 1 -type d -name 't1_gre_fsp_3d_sag_*' 2>/dev/null)
  fi
  echo "${best}"
}

detect_by_prefix() {
  # $1 sess  $2 glob 如 epi_dti100_* 或 epi_bold_cor_iso1.5_rs_*
  local sess="$1" pat="$2" d best="" best_n=-1 n
  while IFS= read -r d; do
    [ -d "$d" ] || continue
    echo "$(basename "$d")" | grep -qE '_[0-9]+$' || continue
    n="$(find "$d" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')"
    if [ "${n}" -gt "${best_n}" ]; then best="$d"; best_n="$n"; fi
  done < <(find "${sess}" -maxdepth 1 -type d -name "${pat}" 2>/dev/null)
  echo "${best}"
}

resolve_one() {
  # 设置：用已有 *_DIR / *_SERIES，否则 detect
  # args: kind sess
  local kind="$1" sess="$2" dir_var series_var pat
  case "${kind}" in
    t1)   dir_var=T1_DIR;   series_var=T1_SERIES;   pat="" ;;
    dti)  dir_var=DTI_DIR;  series_var=DTI_SERIES;  pat="epi_dti100_*" ;;
    rest) dir_var=REST_DIR; series_var=REST_SERIES; pat="epi_bold_cor_iso1.5_rs_*" ;;
    pa)   dir_var=PA_DIR;   series_var=PA_SERIES;   pat="epi_bold_cor_iso1.5_PA_*" ;;
    *) echo "ERROR: unknown kind ${kind}" >&2; return 1 ;;
  esac
  local dir="${!dir_var}" series="${!series_var}"
  if [ -n "${dir}" ]; then
    [ -d "${dir}" ] || { echo "ERROR: ${dir_var} 不存在 ${dir}" >&2; return 1; }
  elif [ -n "${series}" ]; then
    if [ "${kind}" = "t1" ]; then
      dir="$(find "${sess}" -maxdepth 1 -type d -name "t1_gre_fsp_3d_sag*_${series}" ! -name '*MPR*' 2>/dev/null | head -1 || true)"
    else
      dir="$(find "${sess}" -maxdepth 1 -type d -name "*_${series}" 2>/dev/null | head -1 || true)"
    fi
  else
    if [ "${kind}" = "t1" ]; then
      dir="$(detect_t1 "${sess}")"
    else
      dir="$(detect_by_prefix "${sess}" "${pat}")"
    fi
  fi
  [ -n "${dir}" ] || {
    echo "ERROR: 无法确定 ${kind} 目录（可用 ${series_var}= 或 ${dir_var}=；或 LIST=1 查看）" >&2
    return 1
  }
  # DIR 已知时一律从目录名补 SeriesNumber（手动 SERIES 优先保留）
  if [ -z "${series}" ]; then
    series="$(series_num_from_dir "${dir}")"
  fi
  [ -n "${series}" ] || {
    echo "ERROR: 无法从目录名解析 ${kind} SeriesNumber: $(basename "${dir}")" >&2
    return 1
  }
  printf -v "${dir_var}" '%s' "${dir}"
  printf -v "${series_var}" '%s' "${series}"
}

write_config_dti() {
  local cfg="$1"
  cat > "${cfg}" <<EOF
{
  "descriptions": [
    {"datatype": "anat", "suffix": "T1w",
     "criteria": {"SeriesNumber": "${T1_SERIES}"}},
    {"datatype": "dwi", "suffix": "dwi",
     "criteria": {"SeriesNumber": "${DTI_SERIES}"}}
  ]
}
EOF
}

write_config_full() {
  local cfg="$1"
  cat > "${cfg}" <<EOF
{
  "descriptions": [
    {"datatype": "anat", "suffix": "T1w",
     "criteria": {"SeriesNumber": "${T1_SERIES}"}},
    {"datatype": "func", "suffix": "bold", "custom_entities": "task-rest",
     "sidecar_changes": {"TaskName": "rest"},
     "criteria": {"SeriesNumber": "${REST_SERIES}"}},
    {"datatype": "fmap", "suffix": "epi", "custom_entities": "dir-PA",
     "criteria": {"SeriesNumber": "${PA_SERIES}"}},
    {"datatype": "dwi", "suffix": "dwi",
     "criteria": {"SeriesNumber": "${DTI_SERIES}"}}
  ]
}
EOF
}

bids_has_core() {
  local ses="$1"
  [ -f "${BIDS_DIR}/${SUBJ}/${ses}/anat/${SUBJ}_${ses}_T1w.nii.gz" ] || return 1
  [ -f "${BIDS_DIR}/${SUBJ}/${ses}/dwi/${SUBJ}_${ses}_dwi.nii.gz" ] || return 1
  if [ "${MODE}" = "full" ]; then
    [ -f "${BIDS_DIR}/${SUBJ}/${ses}/func/${SUBJ}_${ses}_task-rest_bold.nii.gz" ] || return 1
  fi
  return 0
}

main() {
  need_cmd dcm2niix
  need_cmd dcm2bids

  local sess cfg
  sess="$(find_raw_session)" || exit 1
  log "个体=${PART}  MODE=${MODE}  SES=${SES}"
  log "原始会话=${sess}"
  log "输出 BIDS=${BIDS_DIR}"

  if [ "${LIST}" = "1" ]; then
    list_series "${sess}"
    exit 0
  fi

  resolve_one t1 "${sess}" || exit 1
  resolve_one dti "${sess}" || exit 1
  log "  T1  #${T1_SERIES} -> $(basename "${T1_DIR}") ($(find "${T1_DIR}" -maxdepth 1 -type f | wc -l | tr -d ' ') files)"
  log "  DTI #${DTI_SERIES} -> $(basename "${DTI_DIR}") ($(find "${DTI_DIR}" -maxdepth 1 -type f | wc -l | tr -d ' ') files)"

  if [ "${MODE}" = "full" ]; then
    resolve_one rest "${sess}" || exit 1
    resolve_one pa "${sess}" || exit 1
    log "  REST#${REST_SERIES} -> $(basename "${REST_DIR}") ($(find "${REST_DIR}" -maxdepth 1 -type f | wc -l | tr -d ' ') files)"
    log "  PA  #${PA_SERIES} -> $(basename "${PA_DIR}") ($(find "${PA_DIR}" -maxdepth 1 -type f | wc -l | tr -d ' ') files)"
  elif [ "${MODE}" != "dti" ]; then
    echo "ERROR: MODE 只能是 dti 或 full（当前 MODE=${MODE}）" >&2
    exit 1
  fi

  mkdir -p "${OUT_ROOT}/config" "${BIDS_DIR}"
  cfg="${OUT_ROOT}/config/config_${SES}.json"
  if [ "${MODE}" = "full" ]; then
    write_config_full "${cfg}"
  else
    write_config_dti "${cfg}"
  fi
  log "配置已写: ${cfg}"

  if [ "${DRY_RUN}" = "1" ]; then
    log "[DRY_RUN] 不执行 dcm2bids"
    exit 0
  fi

  if [ "${FORCE}" != "1" ] && bids_has_core "${SES}"; then
    log "[跳过] BIDS 已存在 ${BIDS_DIR}/${SUBJ}/${SES}"
    find "${BIDS_DIR}/${SUBJ}/${SES}" -type f | sort
    exit 0
  fi

  dcm2bids -d "${sess}" -p "${PART}" -s "${SES#ses-}" -c "${cfg}" -o "${BIDS_DIR}" --clobber

  if [ ! -f "${BIDS_DIR}/dataset_description.json" ]; then
    cat > "${BIDS_DIR}/dataset_description.json" <<EOF
{
  "Name": "project_4 macaque MRI (${PART})",
  "BIDSVersion": "1.9.0",
  "DatasetType": "raw",
  "Authors": ["weakliy"]
}
EOF
  fi
  [ -f "${BIDS_DIR}/README" ] || \
    echo "Macaque ${PART} converted from DICOM with dcm2bids (MODE=${MODE})." > "${BIDS_DIR}/README"
  rm -rf "${BIDS_DIR}/tmp_dcm2bids"

  bids_has_core "${SES}" || {
    echo "ERROR: 转换后缺少核心 NIfTI，请检查 SeriesNumber / LIST=1 看序列" >&2
    find "${BIDS_DIR}/${SUBJ}/${SES}" -type f 2>/dev/null | sort || true
    exit 1
  }

  log "BIDS 完成: ${BIDS_DIR}/${SUBJ}/${SES}"
  find "${BIDS_DIR}/${SUBJ}/${SES}" -type f | sort
}

main "$@"
