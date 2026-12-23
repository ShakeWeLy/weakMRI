#!/usr/bin/env bash
# ss9：按 config/subjects.tsv 批量跑全流程
#   bash ss9.runAll.sh                      # 全部 session，ss1–ss7 + ss8
#   STEPS="1 4 5" bash ss9.runAll.sh        # 只跑指定步骤
#   ONLY=100308 bash ss9.runAll.sh          # 只跑某只动物
#   WITH_BIDS=1 ...                         # 先跑 ss0（需要 raw_dicom）
# 单个 session 失败不影响其他 session；日志在 output/<id>/<ses>/logs/
set -uo pipefail
cd "$(dirname "$0")"
STEPS="${STEPS:-1 2 3 4 5 6 7}"
[ "${WITH_BIDS:-0}" = 1 ] && STEPS="0 ${STEPS}"
OUT_ROOT="${OUT_ROOT:-$(cd .. && pwd)/output}"
declare -A NAME=([0]=convertBIDS [1]=animalWarper [2]=funcPreproc [3]=funcConnectivity
                 [4]=dwiPreproc [5]=dwiRegistration [6]=tractography [7]=structConnectivity)

fail=()
while IFS=$'\t' read -r subj ses _; do
  [ "${subj}" = subject ] && continue
  [ -n "${ONLY:-}" ] && [ "${subj}" != "${ONLY}" ] && continue
  mkdir -p "${OUT_ROOT}/${subj}/${ses}/logs"
  for s in ${STEPS}; do
    lg="${OUT_ROOT}/${subj}/${ses}/logs/ss${s}.${NAME[$s]}.log"
    echo "==== ${subj} ${ses} ss${s}.${NAME[$s]}"
    if ! SUBJ="${subj}" SES="${ses}" bash "ss${s}.${NAME[$s]}.sh" > "${lg}" 2>&1; then
      echo "  ✗ 失败，见 ${lg}"; fail+=("${subj}/${ses}/ss${s}"); break
    fi
  done
done < config/subjects.tsv

"${PY:-python}" ss8.qualityControl.py --out-root "${OUT_ROOT}"
[ ${#fail[@]} -eq 0 ] && echo "全部完成" || { printf '失败: %s\n' "${fail[@]}"; exit 1; }
