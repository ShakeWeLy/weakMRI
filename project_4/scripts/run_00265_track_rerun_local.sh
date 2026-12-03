#!/usr/bin/env bash
# 本地 Docker 重跑 00265 ses-pre：AW → DWI → QC → 2M 追踪 → 连接组
# 用法: bash project_4/scripts/run_00265_track_rerun_local.sh
set -euo pipefail
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_ROOT="/e/MRI/project_4/00265/ses-pre/logs"
mkdir -p "${LOG_ROOT}"
MASTER_LOG="${LOG_ROOT}/rerun_track_local_$(date +%Y%m%d_%H%M%S).log"

export SUBJ=sub-00265
export SES=ses-pre
export OUT_TAG=00265/ses-pre
export OUT_BASH=/e/MRI/project_4/00265/ses-pre
export OUT_HOST=e:/MRI/project_4/00265/ses-pre
export N_SELECT="${N_SELECT:-2000000}"
export N_VIEW="${N_VIEW:-20000}"
export SKIP_EDDY="${SKIP_EDDY:-1}"
export FORCE="${FORCE:-1}"
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}"
export ATLAS="${ATLAS:-D99}"

log() { echo "[$(date '+%F %T')] $*" | tee -a "${MASTER_LOG}"; }

cd "${PROJ}/.."
log "START 00265 local rerun N_SELECT=${N_SELECT} OUT=${OUT_HOST}"
log "cwd=$(pwd)"

run_step() {
  local name="$1"; shift
  log "==== ${name} ===="
  if "$@" >>"${MASTER_LOG}" 2>&1; then
    log "OK ${name}"
  else
    log "FAIL ${name} (exit $?)"
    exit 1
  fi
}

run_step "01_AW" bash "${SCRIPT_DIR}/01_t1_animal_warper.sh"
run_step "05_DWI" bash "${SCRIPT_DIR}/05_dwi_mrtrix.sh"
run_step "06_QC" bash "${SCRIPT_DIR}/06_dwi_qc_aw.sh"
run_step "07_TRACK" bash "${SCRIPT_DIR}/07_tractography.sh"
run_step "09_CONN" bash "${SCRIPT_DIR}/09_connectome.sh"

log "tckinfo:"
if [ -f "${OUT_BASH}/dwi/tckinfo.txt" ]; then
  tee -a "${MASTER_LOG}" < "${OUT_BASH}/dwi/tckinfo.txt"
fi
log "connectome_summary:"
if [ -f "${OUT_BASH}/dwi/connectome/connectome_summary.txt" ]; then
  tee -a "${MASTER_LOG}" < "${OUT_BASH}/dwi/connectome/connectome_summary.txt"
fi
log "DONE 00265 local rerun"
echo "${MASTER_LOG}"
