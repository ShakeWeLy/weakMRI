#!/usr/bin/env bash
# 对一个或多个 SES 跑到 PP：00 → 01 → 03 → 04（不做 DTI）
#
#   bash project_4/scripts/run_to_pp.sh ses-post2p5m
#   bash project_4/scripts/run_to_pp.sh ses-post2p5m ses-post5m ses-post6m ses-post9m ses-post11m
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export MSYS_NO_PATHCONV=1

if [ "$#" -lt 1 ]; then
  echo "用法: $0 SES [SES ...]" >&2
  exit 1
fi

FAIL=0
for ses in "$@"; do
  echo
  echo "########################################"
  echo "# SES=${ses}  → PP"
  echo "########################################"
  export SES="${ses}"
  # 每个 session 独立日志目录由各脚本写入 OUT/logs
  if ! bash "${SCRIPT_DIR}/00_dicom2nifti.sh"; then
    echo "ERROR: ${ses} 00 失败" >&2
    FAIL=1
    continue
  fi
  if ! bash "${SCRIPT_DIR}/01_t1_animal_warper.sh"; then
    echo "ERROR: ${ses} 01 失败" >&2
    FAIL=1
    continue
  fi
  if ! bash "${SCRIPT_DIR}/03_afni_proc_rest.sh"; then
    echo "ERROR: ${ses} 03 失败" >&2
    FAIL=1
    continue
  fi
  if ! bash "${SCRIPT_DIR}/04_pp_roi.sh"; then
    echo "ERROR: ${ses} 04 失败" >&2
    FAIL=1
    continue
  fi
  echo "==== ${ses} 到 PP 完成 ===="
done

if [ "${FAIL}" -ne 0 ]; then
  echo "有 session 失败，见上方 ERROR" >&2
  exit 1
fi
echo "全部完成: $*"
