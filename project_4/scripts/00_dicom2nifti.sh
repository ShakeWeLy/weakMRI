#!/usr/bin/env bash
# 00：术前 DICOM -> NIfTI（T1w + REST + PA + DTI）
# 输出: E:/MRI/project_4/150222_pre/nifti
#
#   bash project_4/scripts/00_dicom2nifti.sh
#   FORCE=1 bash project_4/scripts/00_dicom2nifti.sh   # 强制重转
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
mkdir_out

LOG="${LOG_DIR}/00_dicom2nifti_$(date +%Y%m%d_%H%M%S).log"

convert_series() {
  local series="$1"
  local name="$2"
  local src="${RAW_SESS}/${series}"
  local out="${NIFTI_DIR}/${name}.nii.gz"

  if [ ! -d "${src}" ]; then
    echo "ERROR: 找不到序列目录 ${src}" >&2
    exit 1
  fi
  if [ "${FORCE}" != "1" ] && [ -f "${out}" ]; then
    echo "[跳过] ${name} 已存在: ${out}"
    return 0
  fi

  echo "[转换] ${series} -> ${name}"
  "${DCM2NIIX}" -z y -b y -ba y -f "${name}" \
    -o "$(cygpath -w "${NIFTI_DIR}")" \
    "$(cygpath -w "${src}")"

  if [ ! -f "${out}" ]; then
    echo "ERROR: 转换失败，未生成 ${out}" >&2
    exit 1
  fi
}

{
  echo "==== 00 DICOM -> NIfTI ${SUBJ} ${SES} ===="
  echo "原始: ${RAW_SESS}"
  echo "T1:   ${T1_SERIES}"
  echo "REST: ${REST_SERIES}"
  echo "PA:   ${PA_SERIES}"
  echo "DTI:  ${DTI_SERIES}"
  echo "输出: ${OUT_HOST}/nifti/"

  convert_series "${T1_SERIES}" "${SUBJ}_${SES}_T1w"
  convert_series "${REST_SERIES}" "${SUBJ}_${SES}_task-rest_bold"
  convert_series "${PA_SERIES}" "${SUBJ}_${SES}_task-rest_dir-PA_bold"
  convert_series "${DTI_SERIES}" "${SUBJ}_${SES}_dwi"

  echo "---- 结果 ----"
  ls -la "${NIFTI_DIR}"
  echo "==== 00 完成 ===="
} 2>&1 | tee "${LOG}"
