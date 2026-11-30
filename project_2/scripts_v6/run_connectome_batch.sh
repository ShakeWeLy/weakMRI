#!/usr/bin/env bash
# 批量补跑缺失的 D99 结构连接组
#   bash scripts_v6/run_connectome_batch.sh
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SESSIONS="${SESSIONS:-ses-02 ses-03 ses-04 ses-06 ses-09}"
ATLAS="${ATLAS:-D99}"
N_SELECT="${N_SELECT:-200000}"
export SUBJ ATLAS N_SELECT OUT_HOST OUT_ROOT MSYS_NO_PATHCONV=1

LOGDIR="${OUT_HOST}/${SUBJ}/logs"
mkdir -p "${LOGDIR}"
MASTER="${LOGDIR}/connectome_batch_$(date +%Y%m%d_%H%M%S).log"

{
  echo "==== connectome batch ${SUBJ} ===="
  echo "sessions: ${SESSIONS}"
  echo "atlas=${ATLAS} N_SELECT=${N_SELECT}"
} | tee "${MASTER}"

for SES in ${SESSIONS}; do
  export SES
  CSV="${OUT_HOST}/${SUBJ}/${SES}/dwi/connectome/connectome_count.csv"
  TRACKS="${OUT_HOST}/${SUBJ}/${SES}/dwi/tracks_${N_SELECT}.tck"
  if [ -f "${CSV}" ]; then
    echo "[跳过] ${SES} 已有 connectome" | tee -a "${MASTER}"
    continue
  fi
  if [ ! -f "${TRACKS}" ]; then
    echo "[跳过] ${SES} 缺少 ${TRACKS}" | tee -a "${MASTER}"
    continue
  fi
  echo "==== RUN ${SES} $(date) ====" | tee -a "${MASTER}"
  SESLOG="${LOGDIR}/connectome_${SES}_$(date +%Y%m%d_%H%M%S).log"
  if bash "${SCRIPT_DIR}/09_connectome.sh" >"${SESLOG}" 2>&1; then
    echo "[OK] ${SES} -> ${SESLOG}" | tee -a "${MASTER}"
  else
    echo "[FAIL] ${SES} -> ${SESLOG}" | tee -a "${MASTER}"
    tail -n 30 "${SESLOG}" | tee -a "${MASTER}" || true
  fi
done

echo "BATCH DONE $(date)" | tee -a "${MASTER}"
echo "log: ${MASTER}"
