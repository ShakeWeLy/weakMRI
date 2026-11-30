#!/usr/bin/env bash
# 对一个或多个 SES 跑 DTI：05 → 06 → 07 → 09（默认 N_SELECT=1000000）
#
#   N_SELECT=1000000 bash project_4/scripts/run_dti.sh ses-post1m
#   bash project_4/scripts/run_dti.sh ses-pre ses-post1m ses-post2p5m ...
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export MSYS_NO_PATHCONV=1
export N_SELECT="${N_SELECT:-1000000}"
export CLEAN_DWI_INTERMEDIATE="${CLEAN_DWI_INTERMEDIATE:-1}"

if [ "$#" -lt 1 ]; then
  echo "用法: $0 SES [SES ...]" >&2
  exit 1
fi

need_space_gb() {
  local avail
  avail=$(df -BG /e 2>/dev/null | awk 'NR==2{gsub(/G/,"",$4); print $4}')
  echo "E: 剩余约 ${avail}G"
  if [ -n "${avail}" ] && [ "${avail}" -lt 3 ] 2>/dev/null; then
    echo "WARNING: E: 剩余 <3G，可能不够写 1M 轨迹" >&2
  fi
}

FAIL=0
for ses in "$@"; do
  echo
  echo "########################################"
  echo "# SES=${ses}  DTI N_SELECT=${N_SELECT}"
  echo "########################################"
  need_space_gb
  export SES="${ses}"

  if ! bash "${SCRIPT_DIR}/05_dwi_mrtrix.sh"; then
    echo "ERROR: ${ses} 05 失败" >&2
    FAIL=1
    continue
  fi
  if ! bash "${SCRIPT_DIR}/06_dwi_qc_aw.sh"; then
    echo "ERROR: ${ses} 06 失败" >&2
    FAIL=1
    continue
  fi
  # 07：若已有同 N_SELECT 轨迹则跳过；换 N_SELECT 会自动新文件名
  if ! bash "${SCRIPT_DIR}/07_tractography.sh"; then
    echo "ERROR: ${ses} 07 失败" >&2
    FAIL=1
    continue
  fi
  if ! bash "${SCRIPT_DIR}/09_connectome.sh"; then
    echo "ERROR: ${ses} 09 失败" >&2
    FAIL=1
    continue
  fi

  # 再清一轮 align_aw 朝向中间
  # shellcheck source=./_config.sh
  source "${SCRIPT_DIR}/_config.sh"
  rm -f "${DWI_DIR}/align_aw/"*_deob.nii.gz \
        "${DWI_DIR}/align_aw/"*_lpi.nii.gz \
        "${DWI_DIR}/align_aw/"*_refit.nii.gz \
        "${DWI_DIR}/align_aw/"*_reor_raw.nii.gz 2>/dev/null || true

  echo "==== ${ses} DTI(1M)+connectome 完成 ===="
  need_space_gb
done

if [ "${FAIL}" -ne 0 ]; then
  echo "有 session 失败，见上方 ERROR" >&2
  exit 1
fi
echo "全部完成: $*  (N_SELECT=${N_SELECT})"
