#!/usr/bin/env bash
# 检查猕猴 DTI / 全流程关键产物是否齐全
# 用法:
#   bash project_4/scripts/check_dti_status.sh
#   bash project_4/scripts/check_dti_status.sh 00235 00238 00265
#   bash project_4/scripts/check_dti_status.sh 081026
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJ="${PROJ:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
OUT="${PROJ}/output"

# 默认检查这些个体；也可命令行传入
if [ "$#" -gt 0 ]; then
  IDS=("$@")
else
  IDS=(00235 00238 00265 081026)
fi

ok()   { printf "  OK   %s\n" "$*"; }
miss() { printf "  MISS %s\n" "$*"; FAIL=1; }
have() { [ -f "$1" ]; }

check_file() {
  local f="$1" label="$2"
  if have "$f"; then ok "$label"; else miss "$label"; fi
}

# 单会话 DTI 管线（run_macaque_dti.sh）产物
check_dti_ses() {
  local id="$1" ses="$2"
  local root="${OUT}/${id}/${ses}"
  local bids="${OUT}/${id}/bids/sub-${id}/${ses}"
  local aw="${root}/anat_aw/sub-${id}_aw"
  local dwi="${root}/dwi"
  local conn="${dwi}/connectome"
  FAIL=0

  echo "----- ${id} / ${ses} -----"
  if [ ! -d "${root}" ] && [ ! -d "${bids}" ]; then
    miss "无输出目录 ${root}"
    echo "  => 未开始或失败"
    return 1
  fi

  check_file "${bids}/anat/sub-${id}_${ses}_T1w.nii.gz" "BIDS T1"
  check_file "${bids}/dwi/sub-${id}_${ses}_dwi.nii.gz"  "BIDS DWI"
  # AW：任意 *_anat_nsu.nii.gz
  if ls "${aw}"/*_anat_nsu.nii.gz >/dev/null 2>&1; then
    ok "AW nsu"
  else
    miss "AW nsu (${aw})"
  fi
  check_file "${dwi}/fod_wm_norm.mif" "DWI FOD"
  check_file "${dwi}/dti_fa.nii.gz"   "DWI FA"
  check_file "${dwi}/align_aw/t12dwi.aff12.1D" "QC t12dwi"
  if have "${dwi}/tracks_2000000.tck"; then
    local cnt
    cnt="$(grep -E '^[[:space:]]*count:' "${dwi}/tckinfo.txt" 2>/dev/null | awk '{print $2}' || true)"
    if [ "${cnt}" = "2000000" ]; then
      ok "tracks 2000000 (count=${cnt})"
    elif have "${dwi}/tckinfo.txt"; then
      miss "tracks 存在但 count=${cnt:-?}（期望 2000000）"
    else
      ok "tracks_2000000.tck（无 tckinfo，未核 count）"
    fi
  else
    miss "tracks_2000000.tck"
  fi
  check_file "${conn}/connectome_count.csv" "connectome_count.csv"

  if [ "${FAIL}" = "0" ]; then
    echo "  => 完成"
    return 0
  else
    echo "  => 未完成"
    return 1
  fi
}

# 081026 多时间点：额外看 fMRI
check_081026_ses() {
  local ses="$1"
  local id=081026
  local root="${OUT}/${id}/${ses}"
  local bids="${OUT}/${id}/bids/sub-${id}/${ses}"
  local aw="${root}/anat_aw/sub-${id}_aw"
  local dwi="${root}/dwi"
  local conn="${dwi}/connectome"
  local fr="${root}/func_rest"
  FAIL=0

  echo "----- ${id} / ${ses} -----"
  if [ ! -d "${root}" ] && [ ! -d "${bids}" ]; then
    miss "无输出目录"
    echo "  => 未开始"
    return 1
  fi

  check_file "${bids}/anat/sub-${id}_${ses}_T1w.nii.gz" "BIDS T1"
  if ls "${aw}"/*_anat_nsu.nii.gz >/dev/null 2>&1; then ok "AW nsu"; else miss "AW nsu"; fi
  if ls "${aw}"/D99_in_*_anat.nii.gz >/dev/null 2>&1; then ok "AW D99 atlas"
  else miss "AW D99 atlas（conn 依赖）"; fi
  if ls "${fr}"/*.results/errts*.HEAD >/dev/null 2>&1; then ok "fMRI errts"; else miss "fMRI errts"; fi
  if have "${bids}/dwi/sub-${id}_${ses}_dwi.nii.gz"; then ok "BIDS DWI"; else miss "BIDS DWI"; fi
  check_file "${dwi}/fod_wm_norm.mif" "DWI FOD"
  check_file "${dwi}/dti_fa.nii.gz" "DWI FA"
  check_file "${dwi}/align_aw/t12dwi.aff12.1D" "QC"
  if have "${dwi}/tracks_2000000.tck"; then ok "tracks 2000000"; else miss "tracks"; fi
  check_file "${conn}/connectome_count.csv" "connectome"

  if [ "${FAIL}" = "0" ]; then echo "  => 完成"; return 0
  else echo "  => 未完成"; return 1; fi
}

main() {
  echo "PROJ=${PROJ}"
  echo "检查个体: ${IDS[*]}"
  echo
  local id n_ok=0 n_bad=0
  for id in "${IDS[@]}"; do
    if [ ! -d "${OUT}/${id}" ] && [ ! -d "${PROJ}/data/${id}" ]; then
      echo "===== ${id} ====="
      miss "data/output 均不存在"
      echo
      n_bad=$((n_bad + 1))
      continue
    fi
    echo "===== ${id} ====="
    if [ "${id}" = "081026" ]; then
      local ses rc_ses=0
      for ses in ses-pre ses-post1m ses-post2p5m ses-post5m ses-post6m ses-post9m; do
        check_081026_ses "${ses}" || rc_ses=1
      done
      if [ "${rc_ses}" = "0" ]; then n_ok=$((n_ok + 1)); else n_bad=$((n_bad + 1)); fi
    else
      if check_dti_ses "${id}" "ses-pre"; then n_ok=$((n_ok + 1)); else n_bad=$((n_bad + 1)); fi
    fi
    echo
  done
  echo "汇总: 完成 ${n_ok} / 未完成 ${n_bad} （个体级）"
  [ "${n_bad}" = "0" ]
}

main
