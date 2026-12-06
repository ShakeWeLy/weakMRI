#!/usr/bin/env bash
# 11：全脑 3D 纤维可视化 —— 批量扫描 output 下所有个体/所有时间点
# 纯 Python（nibabel+pyvista），不依赖 MRtrix / Docker。
#
# 服务器（idp01）：
#   cd ~/MRI/project_4
#   bash scripts/11_viz_tractography.sh                     # 全部个体/时间点（已有结果覆盖重跑）
#   SUBJ=081026 SES=ses-post2p5m bash scripts/11_viz_tractography.sh
#   FORCE=0 bash ...                                        # 跳过已有 viz 的 session
# 本地（有 tck 时）：
#   SRC_ROOT=/f/MRI/project_4/output PYTHON=/f/Pydata/anacondai/python.exe \
#     bash project_4/scripts/11_viz_tractography.sh
#
# 依赖：python3 + numpy/nibabel/pyvista（pip install numpy nibabel pyvista）
# 无显示环境自动用 xvfb-run（若已安装）。
# 输出：每个 dwi/viz/<tracks>_{view}.png + <tracks>_stats.json
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_ROOT="${SRC_ROOT:-$HOME/MRI/project_4/output}"
PYTHON="${PYTHON:-python3}"
MAX_STREAMLINES="${MAX_STREAMLINES:-200000}"
SEED="${SEED:-42}"
WIDTH="${WIDTH:-2400}"
HEIGHT="${HEIGHT:-1800}"
VIEWS="${VIEWS:-iso,sag,cor,ax}"
LINE_WIDTH="${LINE_WIDTH:-1.0}"
OPACITY="${OPACITY:-1.0}"
EDL="${EDL:-0}"
NO_AXES="${NO_AXES:-0}"
SUBJ="${SUBJ:-}"
SES="${SES:-}"
OUT_ROOT="${OUT_ROOT:-}"   # 空=输出到各 dwi/viz/；否则 $OUT_ROOT/<subj>/<ses>/
FORCE="${FORCE:-1}"            # 默认覆盖重跑已有 viz；FORCE=0 才跳过已有的
AUTO_PACK="${AUTO_PACK:-1}"     # 画图全部完成后自动打包（pack_viz_results.sh）
LOG="${LOG:-${SRC_ROOT}/viz_batch_$(date +%Y%m%d_%H%M%S).log}"
SUMMARY="${SUMMARY:-${SRC_ROOT}/viz_batch_summary.csv}"

if [ ! -d "${SRC_ROOT}" ]; then
  echo "ERROR: SRC_ROOT 不存在: ${SRC_ROOT}" >&2
  exit 1
fi

# 依赖自检
if ! "${PYTHON}" -c "import numpy, nibabel, pyvista" >/dev/null 2>&1; then
  echo "ERROR: ${PYTHON} 缺少 numpy/nibabel/pyvista，请先: ${PYTHON} -m pip install numpy nibabel pyvista" >&2
  exit 1
fi

RUN=()
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
  # 虚拟屏必须 >= 导出窗口，否则截图全黑；软件 GL 更稳
  RUN=(xvfb-run -a -s "-screen 0 ${WIDTH}x${HEIGHT}x24")
  export LIBGL_ALWAYS_SOFTWARE=1
fi

# 每个 dwi 目录选一个 tck：优先 tracks_<N>.tck（N 最大），否则 tracks_view.tck
declare -A BEST_N BEST_FILE
while IFS= read -r f; do
  d="$(dirname "$f")"
  b="$(basename "$f")"
  if [[ "${b}" =~ ^tracks_([0-9]+)\.tck$ ]]; then
    n="${BASH_REMATCH[1]}"
    if [ -z "${BEST_N[${d}]:-}" ] || [ "${n}" -gt "${BEST_N[${d}]}" ]; then
      BEST_N[${d}]="${n}"
      BEST_FILE[${d}]="${f}"
    fi
  elif [ "${b}" = "tracks_view.tck" ] && [ -z "${BEST_FILE[${d}]:-}" ]; then
    BEST_FILE[${d}]="${f}"
  fi
done < <(find -L "${SRC_ROOT}" -type f -path '*/dwi/tracks*.tck' | sort)

if [ "${#BEST_FILE[@]}" -eq 0 ]; then
  echo "ERROR: ${SRC_ROOT} 下没有找到 */dwi/tracks*.tck" >&2
  exit 1
fi

mapfile -t DIRS < <(printf '%s\n' "${!BEST_FILE[@]}" | sort)
echo "subj,ses,tck,status,png_dir" > "${SUMMARY}"
: > "${LOG}"

n_ok=0; n_skip=0; n_fail=0
for d in "${DIRS[@]}"; do
  f="${BEST_FILE[${d}]}"
  rel="${d#"${SRC_ROOT}"/}"
  rel="${rel%/dwi}"
  subj="${rel%%/*}"
  if [ "${rel}" = "${subj}" ]; then
    ses=""
  else
    ses="${rel#*/}"
  fi

  if [ -n "${SUBJ}" ] && [ "${subj}" != "${SUBJ}" ]; then continue; fi
  if [ -n "${SES}" ] && [ "${ses}" != "${SES}" ]; then continue; fi

  prefix="$(basename "${f}" .tck)"
  if [ -n "${OUT_ROOT}" ]; then
    out="${OUT_ROOT}/${subj}/${ses:-flat}"
  else
    out="${d}/viz"
  fi
  mkdir -p "${out}"

  if [ "${FORCE}" != "1" ] && [ -f "${out}/${prefix}_stats.json" ]; then
    echo "[跳过] ${subj}/${ses} 已有 ${out}/${prefix}_stats.json" | tee -a "${LOG}"
    echo "${subj},${ses},${f},SKIP,${out}" >> "${SUMMARY}"
    n_skip=$((n_skip + 1))
    continue
  fi

  echo "== ${subj}/${ses} : ${f}" | tee -a "${LOG}"
  cmd=("${PYTHON}" "${SCRIPT_DIR}/viz_tractography.py" "${f}"
       --out-dir "${out}"
       --max-streamlines "${MAX_STREAMLINES}"
       --seed "${SEED}"
       --width "${WIDTH}" --height "${HEIGHT}"
       --views "${VIEWS}"
       --line-width "${LINE_WIDTH}" --opacity "${OPACITY}")
  if [ "${EDL}" = "1" ]; then cmd+=(--edl); fi
  if [ "${NO_AXES}" = "1" ]; then cmd+=(--no-axes); fi

  # ${RUN[@]+...}：RUN 为空数组时避免旧 bash + set -u 报 unbound variable
  if ${RUN[@]+"${RUN[@]}"} "${cmd[@]}" >> "${LOG}" 2>&1; then
    echo "${subj},${ses},${f},OK,${out}" >> "${SUMMARY}"
    n_ok=$((n_ok + 1))
  else
    echo "[失败] ${subj}/${ses}（详见 ${LOG}）" | tee -a "${LOG}"
    echo "${subj},${ses},${f},FAIL,${out}" >> "${SUMMARY}"
    n_fail=$((n_fail + 1))
  fi
done

{
  echo "==== 完成: OK=${n_ok} SKIP=${n_skip} FAIL=${n_fail} ===="
  echo "清单: ${SUMMARY}"
  echo "日志: ${LOG}"
} | tee -a "${LOG}"

# 画图全部跑完后自动打包
if [ "${AUTO_PACK}" = "1" ] && [ "${DRY_RUN:-0}" != "1" ]; then
  echo "---- 自动打包 viz 结果 ----" | tee -a "${LOG}"
  SRC_ROOT="${SRC_ROOT}" bash "${SCRIPT_DIR}/pack_viz_results.sh" 2>&1 | tee -a "${LOG}"
fi
