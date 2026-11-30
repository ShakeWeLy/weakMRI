#!/usr/bin/env bash
# 复现版纤维追踪：基于 dwi_repro 的归一化 WM FOD
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MSYS_NO_PATHCONV=1

IMAGE="mrtrix3/mrtrix3:latest"
OUT_REL="derivatives/dwi_repro"
N_SELECT="${N_SELECT:-200000}"
N_VIEW="${N_VIEW:-20000}"

if [ ! -f "${PROJ}/${OUT_REL}/fod_wm_norm.mif" ]; then
  echo "ERROR: 请先运行 06_dwi_mrtrix_repro.sh" >&2
  exit 1
fi

run_mr() {
  docker run --rm \
    -v "${PROJ}:/opt/workspace" \
    -w /opt/workspace \
    "${IMAGE}" \
    "$@"
}

echo "[1/4] 白质播种掩膜（FA>0.2）..."
run_mr mrcalc "/opt/workspace/${OUT_REL}/dti_fa.mif" 0.2 -gt \
  "/opt/workspace/${OUT_REL}/dwi_mask.mif" -mul \
  "/opt/workspace/${OUT_REL}/seed_wm.mif" -force

echo "[2/4] tckgen iFOD2 (N=${N_SELECT})..."
run_mr tckgen "/opt/workspace/${OUT_REL}/fod_wm_norm.mif" \
  "/opt/workspace/${OUT_REL}/tracks_${N_SELECT}.tck" \
  -algorithm iFOD2 \
  -seed_image "/opt/workspace/${OUT_REL}/seed_wm.mif" \
  -mask "/opt/workspace/${OUT_REL}/dwi_mask.mif" \
  -select "${N_SELECT}" \
  -cutoff 0.05 \
  -minlength 3 \
  -maxlength 150 \
  -force

echo "[3/4] tckmap TDI..."
run_mr tckmap "/opt/workspace/${OUT_REL}/tracks_${N_SELECT}.tck" \
  "/opt/workspace/${OUT_REL}/tdi.mif" \
  -template "/opt/workspace/${OUT_REL}/dti_fa.mif" \
  -force
run_mr mrconvert "/opt/workspace/${OUT_REL}/tdi.mif" \
  "/opt/workspace/${OUT_REL}/tdi.nii.gz" -force

echo "[4/4] 可视化子集..."
run_mr tckedit "/opt/workspace/${OUT_REL}/tracks_${N_SELECT}.tck" \
  "/opt/workspace/${OUT_REL}/tracks_view.tck" \
  -number "${N_VIEW}" -force

run_mr tckinfo "/opt/workspace/${OUT_REL}/tracks_${N_SELECT}.tck" \
  > "${PROJ}/${OUT_REL}/tckinfo.txt"

echo "追踪完成。可用 mrview 打开 FA + tracks_view.tck"
cat "${PROJ}/${OUT_REL}/tckinfo.txt"
echo "下一步: bash scripts/08_dwi_qc_aw_repro.sh"
