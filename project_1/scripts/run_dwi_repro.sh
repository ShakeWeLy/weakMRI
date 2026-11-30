#!/usr/bin/env bash
# 基于 anat_aw_rigid_cm_repro 重跑 MRtrix3 + 质检（不覆盖旧 derivatives/dwi）
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}/.."

bash scripts/06_dwi_mrtrix_repro.sh
bash scripts/07_tractography_repro.sh
bash scripts/08_dwi_qc_aw_repro.sh

echo "==== dwi_repro 全流程完成 ===="
echo "输出: derivatives/dwi_repro/"
echo "QC : derivatives/dwi_repro/qc_aw/"
