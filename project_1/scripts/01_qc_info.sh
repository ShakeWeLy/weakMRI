#!/usr/bin/env bash
# 数据质量概览：用 AFNI Docker 检查各模态尺寸、朝向、时间点
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MSYS_NO_PATHCONV=1

OUT="${PROJ}/qc/01_data_info.txt"
mkdir -p "${PROJ}/qc"

docker run --rm \
  -v "${PROJ}:/opt/workspace" \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
SUB=data/sub-1908021/ses-01
{
  echo "======== project_1 数据概览 ========"
  echo "时间: $(date)"
  echo
  echo "--- T1w ---"
  3dinfo -n4 -ad3 -orient -obliquity ${SUB}/anat/sub-1908021_ses-01_T1w.nii.gz
  echo
  echo "--- T2w ---"
  3dinfo -n4 -ad3 -orient ${SUB}/anat/sub-1908021_ses-01_T2w.nii.gz
  echo
  echo "--- REST BOLD ---"
  3dinfo -n4 -tr -ad3 -orient ${SUB}/func/sub-1908021_ses-01_task-rest_bold.nii.gz
  echo
  echo "--- FMAP (PA) ---"
  3dinfo -n4 -tr -ad3 -orient ${SUB}/fmap/sub-1908021_ses-01_task-rest_dir-PA_bold.nii.gz
  echo
  echo "--- DTI100 ---"
  3dinfo -n4 -tr -ad3 -orient ${SUB}/dwi/sub-1908021_ses-01_acq-DTI100_dwi.nii.gz
  echo
  echo "--- DTI bval 概览 ---"
  cat ${SUB}/dwi/sub-1908021_ses-01_acq-DTI100_dwi.bval
  echo
} > qc/01_data_info.txt

# 写一份简短的静息态全局信号统计，便于快速 QC
3dTstat -mean -prefix qc/rest_tmean.nii.gz ${SUB}/func/sub-1908021_ses-01_task-rest_bold.nii.gz
3dTstat -stdev -prefix qc/rest_tstdev.nii.gz ${SUB}/func/sub-1908021_ses-01_task-rest_bold.nii.gz
echo "QC 图像已写入 qc/rest_tmean.nii.gz 与 qc/rest_tstdev.nii.gz" >> qc/01_data_info.txt
'

echo "已写入: ${OUT}"
cat "${OUT}"
