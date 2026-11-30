#!/usr/bin/env bash
# scripts_v2 全流程：rigid+cm 解剖 → 标准空间静息态 → DTI → DWI-T1-NMT QC
# 输出全部在 derivatives/v2/，不覆盖旧的 anat_aw / func_rest / dwi
#
# 若已有 scripts/05_animal_warper_rigid_cm.sh 结果，可跳过重跑 AW：
#   REUSE_EXISTING_AW=1 bash scripts_v2/run_all.sh
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}/.."

bash scripts_v2/00_qc_info.sh
bash scripts_v2/01_download_atlas.sh
bash scripts_v2/02_animal_warper_rigid_cm.sh
bash scripts_v2/03_afni_proc_rest.sh
bash scripts_v2/04_rest_seedcorr.sh
bash scripts_v2/05_dwi_mrtrix.sh
# 追踪可选、较慢：
# bash scripts_v2/06_tractography.sh
bash scripts_v2/07_dwi_qc_aw.sh

echo "==== scripts_v2 完成 ===="
echo "解剖: derivatives/v2/anat_aw/"
echo "静息: derivatives/v2/func_rest/"
echo "DTI : derivatives/v2/dwi/"
echo "DWI QC: derivatives/v2/dwi/qc_aw/"
