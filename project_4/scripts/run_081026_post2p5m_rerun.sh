#!/usr/bin/env bash
# 081026/ses-post2p5m 本机全链重跑（T1→AW→fMRI→PP），用于 errts+GSR 定量验证。
# 输入: data/081026_post2p5m_origin/M-081026_PID-20241227-gyl-GXY_143745/{t1_gre_fsp_3d_sag_1001, epi_bold_cor_iso1.5_rs_401}
# 输出: data/081026_post2p5m_origin/work/{anat_aw,func_rest,func_pp}/
#
#   bash project_4/scripts/run_081026_post2p5m_rerun.sh        # 01 AW
#   STEP=03 bash project_4/scripts/run_081026_post2p5m_rerun.sh
#   STEP=04 bash project_4/scripts/run_081026_post2p5m_rerun.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export SUBJ=sub-081026
export SES=ses-post2p5m
export OUT_BASH=/f/MRI/project_4/data/081026_post2p5m_origin/work
export OUT_HOST=f:/MRI/project_4/data/081026_post2p5m_origin/work
export NMT_BASH=/f/MRI/project_4/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
export NMT_HOST=f:/MRI/project_4/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
export ATLAS_PRE_BASH=/f/MRI/project_4/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
export NT_RM=10 BLUR_SIZE=2.0 FINAL_DXYZ=1.25
export CEN_MOTION=0.1 CEN_OUTLIERS=0.02
export SESSION_ORIENT_REFIT=RIP

STEP="${STEP:-01}"
case "${STEP}" in
  01) bash "${SCRIPT_DIR}/01_t1_animal_warper.sh" ;;
  03) bash "${SCRIPT_DIR}/03_afni_proc_rest.sh" ;;
  04) bash "${SCRIPT_DIR}/04_pp_roi.sh" ;;
  *)  echo "ERROR: STEP=01|03|04" >&2; exit 1 ;;
esac
