#!/usr/bin/env bash
# 07：iFOD2 纤维追踪（= project_2/scripts_v5/07；默认 N_SELECT=200000）
# 依赖: 05_dwi_mrtrix.sh
#
#   SES=ses-pre bash project_4/scripts/07_tractography.sh
#   N_SELECT=1000000 SES=ses-pre bash ...
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
mkdir_out

LOG="${LOG_DIR}/07_tractography_$(date +%Y%m%d_%H%M%S).log"
TRACKS="${DWI_DIR}/tracks_${N_SELECT}.tck"

if [ ! -f "${DWI_DIR}/fod_wm_norm.mif" ]; then
  echo "ERROR: 请先运行 05_dwi_mrtrix.sh" >&2
  exit 1
fi

if [ "${FORCE}" != "1" ] && [ -f "${TRACKS}" ]; then
  echo "[跳过] 已有轨迹: ${TRACKS}" | tee -a "${LOG}"
  exit 0
fi

{
  echo "==== 07 tractography ${SUBJ} ${SES} ===="
  echo "N_SELECT=${N_SELECT}  N_VIEW=${N_VIEW}"
} | tee "${LOG}"

echo "[1/4] 白质播种掩膜（FA>0.2）..." | tee -a "${LOG}"
docker_mrtrix mrcalc "/opt/out/dwi/dti_fa.mif" 0.2 -gt \
  "/opt/out/dwi/dwi_mask.mif" -mul \
  "/opt/out/dwi/seed_wm.mif" -force

echo "[2/4] tckgen iFOD2 (N=${N_SELECT})..." | tee -a "${LOG}"
docker_mrtrix tckgen "/opt/out/dwi/fod_wm_norm.mif" \
  "/opt/out/dwi/tracks_${N_SELECT}.tck" \
  -algorithm iFOD2 \
  -seed_image "/opt/out/dwi/seed_wm.mif" \
  -mask "/opt/out/dwi/dwi_mask.mif" \
  -select "${N_SELECT}" \
  -cutoff 0.05 \
  -minlength 3 \
  -maxlength 150 \
  -force 2>&1 | tee -a "${LOG}"

echo "[3/4] tckmap TDI..." | tee -a "${LOG}"
docker_mrtrix tckmap "/opt/out/dwi/tracks_${N_SELECT}.tck" \
  "/opt/out/dwi/tdi.mif" \
  -template "/opt/out/dwi/dti_fa.mif" \
  -force
docker_mrtrix mrconvert "/opt/out/dwi/tdi.mif" \
  "/opt/out/dwi/tdi.nii.gz" -force

echo "[4/4] 可视化子集..." | tee -a "${LOG}"
docker_mrtrix tckedit "/opt/out/dwi/tracks_${N_SELECT}.tck" \
  "/opt/out/dwi/tracks_view.tck" \
  -number "${N_VIEW}" -force

docker_mrtrix tckinfo "/opt/out/dwi/tracks_${N_SELECT}.tck" \
  > "${DWI_DIR}/tckinfo.txt"

{
  echo "==== 07 完成 ===="
  cat "${DWI_DIR}/tckinfo.txt"
  echo "下一步: SES=${SES} bash project_4/scripts/09_connectome.sh"
} | tee -a "${LOG}"
