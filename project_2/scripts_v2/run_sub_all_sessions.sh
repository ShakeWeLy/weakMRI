#!/usr/bin/env bash
# 跑指定被试的全部 session（默认 sub-16093，跳过种子步骤）
#
#   bash scripts_v2/run_sub_all_sessions.sh
#   SUBJ=sub-180389 bash scripts_v2/run_sub_all_sessions.sh
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"

SUBJ="${SUBJ:-sub-16093}"
SKIP_SEED="${SKIP_SEED:-1}"
RESUME="${RESUME:-1}"
export SKIP_SEED

DATA_DIR="${PROJ}/data/${SUBJ}"
if [ ! -d "${DATA_DIR}" ]; then
  echo "ERROR: 缺少数据目录 ${DATA_DIR}" >&2
  exit 1
fi

SESSIONS=()
for d in "${DATA_DIR}"/ses-*; do
  [ -d "$d" ] || continue
  SESSIONS+=("$(basename "$d")")
done
IFS=$'\n' SESSIONS=($(printf '%s\n' "${SESSIONS[@]}" | sort))
if [ ${#SESSIONS[@]} -eq 0 ]; then
  echo "ERROR: ${DATA_DIR} 下未找到 ses-*" >&2
  exit 1
fi

LOG_DIR="${PROJ}/output/${SUBJ}/logs"
mkdir -p "${LOG_DIR}"
MASTER_LOG="${LOG_DIR}/run_all_sessions_$(date +%Y%m%d_%H%M%S).log"

echo "被试: ${SUBJ}"
echo "sessions: ${SESSIONS[*]}"
echo "SKIP_SEED=${SKIP_SEED}"
echo "主日志: ${MASTER_LOG}"

bash scripts_v2/01_download_atlas.sh 2>&1 | tee -a "${MASTER_LOG}"

for SES in "${SESSIONS[@]}"; do
  DONE_MARK="${PROJ}/output/${SUBJ}/${SES}/dwi/qc_aw/dice_dwi_t1.txt"
  if [ "${RESUME}" = "1" ] && [ -f "${DONE_MARK}" ]; then
    echo "SKIP ${SUBJ} ${SES}（已完成，见 ${DONE_MARK}）" | tee -a "${MASTER_LOG}"
    continue
  fi
  echo | tee -a "${MASTER_LOG}"
  echo "========== ${SUBJ} ${SES} $(date) ==========" | tee -a "${MASTER_LOG}"
  if SUBJ="${SUBJ}" SES="${SES}" SKIP_SEED="${SKIP_SEED}" \
    bash scripts_v2/run_all.sh 2>&1 | tee -a "${LOG_DIR}/${SUBJ}_${SES}.log"; then
    echo "OK ${SUBJ} ${SES}" | tee -a "${MASTER_LOG}"
  else
    echo "FAIL ${SUBJ} ${SES} — 见 ${LOG_DIR}/${SUBJ}_${SES}.log" | tee -a "${MASTER_LOG}" >&2
    exit 1
  fi
done

echo "==== 全部 session 完成 ${SUBJ} ====" | tee -a "${MASTER_LOG}"
