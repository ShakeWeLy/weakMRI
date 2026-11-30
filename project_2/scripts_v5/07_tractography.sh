#!/usr/bin/env bash
# V5 纤维追踪：基于 05 的归一化 WM FOD
#
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v5/07_tractography.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

N_SELECT="${N_SELECT:-1000000}"
N_VIEW="${N_VIEW:-20000}"
DWI_OUT="${OUT_HOST}/${SUBJ}/${SES}/dwi"

if [ ! -f "${DWI_OUT}/fod_wm_norm.mif" ]; then
  echo "ERROR: 请先运行 scripts_v5/05_dwi_mrtrix.sh" >&2
  exit 1
fi

echo "[1/4] 白质播种掩膜（FA>0.2）..."
docker_mrtrix mrcalc "/opt/workspace/${DWI_REL}/dti_fa.mif" 0.2 -gt \
  "/opt/workspace/${DWI_REL}/dwi_mask.mif" -mul \
  "/opt/workspace/${DWI_REL}/seed_wm.mif" -force

echo "[2/4] tckgen iFOD2 (N=${N_SELECT})..."
docker_mrtrix tckgen "/opt/workspace/${DWI_REL}/fod_wm_norm.mif" \
  "/opt/workspace/${DWI_REL}/tracks_${N_SELECT}.tck" \
  -algorithm iFOD2 \
  -seed_image "/opt/workspace/${DWI_REL}/seed_wm.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" \
  -select "${N_SELECT}" \
  -cutoff 0.05 \
  -minlength 3 \
  -maxlength 150 \
  -force

echo "[3/4] tckmap TDI..."
docker_mrtrix tckmap "/opt/workspace/${DWI_REL}/tracks_${N_SELECT}.tck" \
  "/opt/workspace/${DWI_REL}/tdi.mif" \
  -template "/opt/workspace/${DWI_REL}/dti_fa.mif" \
  -force
docker_mrtrix mrconvert "/opt/workspace/${DWI_REL}/tdi.mif" \
  "/opt/workspace/${DWI_REL}/tdi.nii.gz" -force

echo "[4/4] 可视化子集..."
docker_mrtrix tckedit "/opt/workspace/${DWI_REL}/tracks_${N_SELECT}.tck" \
  "/opt/workspace/${DWI_REL}/tracks_view.tck" \
  -number "${N_VIEW}" -force

docker_mrtrix tckinfo "/opt/workspace/${DWI_REL}/tracks_${N_SELECT}.tck" \
  > "${DWI_OUT}/tckinfo.txt"

echo "追踪完成。可用 mrview 打开 FA + tracks_view.tck"
cat "${DWI_OUT}/tckinfo.txt"
