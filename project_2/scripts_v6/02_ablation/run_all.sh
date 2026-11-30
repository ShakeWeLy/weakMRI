#!/usr/bin/env bash
# 依次跑 00→04，并汇总 info + QC 路径
#   SUBJ=sub-16093 SES=ses-01 bash scripts_v5/02_ablation/run_all.sh
#   STEPS="00 01 02 03" bash ...   # 跳过耗时的 04
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_common.sh
source "${SCRIPT_DIR}/_common.sh"

STEPS="${STEPS:-00 01 02 03 04}"
ensure_v5_dirs
resolve_t1
mkdir -p "${AB_ROOT_HOST}"

SUMMARY="${AB_ROOT_HOST}/SUMMARY_$(date +%Y%m%d_%H%M%S).txt"
{
  echo "==== AW ablation ${SUBJ} ${SES} ===="
  echo "T1: ${T1_HOST}"
  echo "steps: ${STEPS}"
  echo "root: ${AB_ROOT_HOST}"
} | tee "${SUMMARY}"

FAIL=0
for s in ${STEPS}; do
  case "${s}" in
    00|00_base)           scr=00_base.sh ;;
    01|01_deoblique)      scr=01_deoblique.sh ;;
    02|02_resample_lpi)   scr=02_resample_lpi.sh ;;
    03|03_refit_rip)      scr=03_refit_rip.sh ;;
    04|04_animal_warper)  scr=04_animal_warper.sh ;;
    *) echo "未知 step: ${s}" >&2; FAIL=$((FAIL+1)); continue ;;
  esac
  echo | tee -a "${SUMMARY}"
  echo "######## ${scr} ########" | tee -a "${SUMMARY}"
  if SUBJ="${SUBJ}" SES="${SES}" bash "${SCRIPT_DIR}/${scr}" 2>&1 | tee -a "${SUMMARY}"; then
    echo "OK ${scr}" | tee -a "${SUMMARY}"
  else
    echo "FAIL ${scr}" | tee -a "${SUMMARY}"
    FAIL=$((FAIL+1))
  fi
done

{
  echo
  echo "==== 对比清单（同一视角 xyz=0,-6,17）===="
  for d in 00_base 01_deoblique 02_resample_lpi 03_refit_rip 04_animal_warper; do
    dir="${AB_ROOT_HOST}/${d}"
    [ -d "${dir}" ] || continue
    echo "--- ${d} ---"
    [ -f "${dir}/info.txt" ] && cat "${dir}/info.txt"
    ls "${dir}"/qc_*.jpg 2>/dev/null || true
    echo
  done
  echo "建议并排打开各步的 qc_t1_vs_nmt*.jpg（04 另看 qc_aw_t1_on_nmt*.jpg）"
  echo "FAIL=${FAIL}"
} | tee -a "${SUMMARY}"

exit "${FAIL}"
