#!/usr/bin/env bash
# 数据质量概览
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
export MSYS_NO_PATHCONV=1

OUT="${PROJ}/${OUT_ROOT}/${SUBJ}/${SES}/qc/01_data_info.txt"
mkdir -p "$(dirname "${OUT}")"

docker run --rm \
  -v "${PROJ}:/opt/workspace" \
  -w /opt/workspace \
  -e SUBJ="${SUBJ}" \
  -e SES="${SES}" \
  -e OUT_ROOT="${OUT_ROOT}" \
  afni/afni_make_build \
  bash -lc '
SUB=data/${SUBJ}/${SES}
OUT=${OUT_ROOT}/${SUBJ}/${SES}/qc/01_data_info.txt
mkdir -p $(dirname ${OUT})
{
  echo "======== 数据概览 ${SUBJ} ${SES} ========"
  echo "时间: $(date)"
  echo
  echo "--- T1w ---"
  3dinfo -n4 -ad3 -orient -obliquity ${SUB}/anat/${SUBJ}_${SES}_T1w.nii.gz
  echo
  echo "--- REST BOLD ---"
  3dinfo -n4 -tr -ad3 -orient ${SUB}/func/${SUBJ}_${SES}_task-rest_bold.nii.gz
  echo
  echo "--- DTI100 ---"
  3dinfo -n4 -tr -ad3 -orient ${SUB}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.nii.gz
  echo
  echo "--- DTI bval ---"
  cat ${SUB}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.bval
  echo
} > ${OUT}
'

echo "已写入: ${OUT}"
cat "${OUT}"
