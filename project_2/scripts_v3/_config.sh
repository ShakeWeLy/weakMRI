# V3：专注 AW 对齐 + AP + PP（ROI 功能连接）
# DWI / 纤维追踪见 scripts_v4（预处理）与 scripts_v5（追踪）。

SUBJ="${SUBJ:-sub-16093}"
SES="${SES:-ses-01}"

OUT_ROOT="${OUT_ROOT:-output_v3}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v3}"
AW_REL="${OUT_ROOT}/${SUBJ}/${SES}/anat_aw"
FUNC_REL="${OUT_ROOT}/${SUBJ}/${SES}/func_rest"
REST_ID="${REST_ID:-${SUBJ}_${SES}.rest}"

# afni_proc（demo do_20_ap_vox）
NT_RM="${NT_RM:-2}"
BLUR_SIZE="${BLUR_SIZE:-2.0}"
FINAL_DXYZ="${FINAL_DXYZ:-1.25}"
CEN_MOTION="${CEN_MOTION:-0.1}"
CEN_OUTLIERS="${CEN_OUTLIERS:-0.02}"

NMT_HOST="${NMT_HOST:-f:/MRI/AFNI_learn/demo/MACAQUE_DEMO_REST/NMT_v2.1_sym}"
# 本数据朝向纠正；空字符串 = 不做 3drefit
SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT:-RIP}"
# 兼容旧变量名
T1_ORIENT_REFIT="${T1_ORIENT_REFIT:-${SESSION_ORIENT_REFIT}}"

export MSYS_NO_PATHCONV=1

ensure_v3_dirs() {
  mkdir -p "${OUT_HOST}/${SUBJ}/${SES}/logs" \
           "${OUT_HOST}/${SUBJ}/${SES}/anat_aw" \
           "${OUT_HOST}/${SUBJ}/${SES}/func_rest" \
           "${OUT_HOST}/${SUBJ}/${SES}/func_pp"
  local link="${PROJ}/${OUT_ROOT}"
  if [ ! -e "${link}" ]; then
    cmd //c "mklink /J $(cygpath -w "${link}") $(cygpath -w "${OUT_HOST}")" \
      >/dev/null 2>&1 || ln -s "${OUT_HOST}" "${link}" 2>/dev/null || true
  fi
}

resolve_t1() {
  local anat_dir="${PROJ}/data/${SUBJ}/${SES}/anat"
  T1_HOST=""
  if [ -f "${anat_dir}/${SUBJ}_${SES}_T1w.nii.gz" ]; then
    T1_HOST="${anat_dir}/${SUBJ}_${SES}_T1w.nii.gz"
  elif [ -f "${anat_dir}/${SUBJ}_${SES}_run-01_T1w.nii.gz" ]; then
    T1_HOST="${anat_dir}/${SUBJ}_${SES}_run-01_T1w.nii.gz"
  else
    T1_HOST="$(ls "${anat_dir}"/${SUBJ}_${SES}*T1w.nii.gz 2>/dev/null | grep -v '/[.]_' | grep -v '/._' | head -1 || true)"
  fi
  T1_REL=""
  if [ -n "${T1_HOST}" ]; then
    T1_REL="data/${SUBJ}/${SES}/anat/$(basename "${T1_HOST}")"
  fi
}

resolve_epi() {
  local func_dir="${PROJ}/data/${SUBJ}/${SES}/func"
  local fmap_dir="${PROJ}/data/${SUBJ}/${SES}/fmap"
  local f
  local -a epi_hosts=()
  if [ -f "${func_dir}/${SUBJ}_${SES}_task-rest_bold.nii.gz" ]; then
    epi_hosts+=("${func_dir}/${SUBJ}_${SES}_task-rest_bold.nii.gz")
  else
    for f in $(ls "${func_dir}"/${SUBJ}_${SES}_task-rest*_bold.nii.gz 2>/dev/null | grep -v dir-PA | grep -v '/[.]_' | grep -v '/._' | sort); do
      epi_hosts+=("${f}")
    done
  fi
  EPI_HOST="${epi_hosts[0]:-}"
  EPI_REL=""
  EPI_RELS=""
  for f in "${epi_hosts[@]+"${epi_hosts[@]}"}"; do
    EPI_RELS="${EPI_RELS} data/${SUBJ}/${SES}/func/$(basename "${f}")"
  done
  EPI_RELS="${EPI_RELS# }"
  if [ -n "${EPI_HOST}" ]; then
    EPI_REL="data/${SUBJ}/${SES}/func/$(basename "${EPI_HOST}")"
  fi
  FMAP_HOST=""
  if [ -f "${func_dir}/${SUBJ}_${SES}_task-rest_dir-PA_bold.nii.gz" ]; then
    FMAP_HOST="${func_dir}/${SUBJ}_${SES}_task-rest_dir-PA_bold.nii.gz"
  elif [ -f "${fmap_dir}/${SUBJ}_${SES}_task-rest_dir-PA_bold.nii.gz" ]; then
    FMAP_HOST="${fmap_dir}/${SUBJ}_${SES}_task-rest_dir-PA_bold.nii.gz"
  fi
  FMAP_REL=""
  if [ -n "${FMAP_HOST}" ]; then
    case "${FMAP_HOST}" in
      */fmap/*) FMAP_REL="data/${SUBJ}/${SES}/fmap/$(basename "${FMAP_HOST}")" ;;
      *)        FMAP_REL="data/${SUBJ}/${SES}/func/$(basename "${FMAP_HOST}")" ;;
    esac
  fi
}

# 兼容旧入口
resolve_v3_inputs() {
  resolve_t1
  resolve_epi
}

docker_afni() {
  docker run --rm \
    -v "${PROJ}:/opt/workspace" \
    -v "${OUT_HOST}:/opt/workspace/${OUT_ROOT}" \
    -v "${NMT_HOST}:/opt/workspace/atlas/NMT_v2.1_sym:ro" \
    -e SUBJ="${SUBJ}" \
    -e SES="${SES}" \
    -e OUT_ROOT="${OUT_ROOT}" \
    -e AW_REL="${AW_REL}" \
    -e T1_REL="${T1_REL:-}" \
    -e EPI_REL="${EPI_REL:-}" \
    -e EPI_RELS="${EPI_RELS:-}" \
    -e FMAP_REL="${FMAP_REL:-}" \
    -e FUNC_REL="${FUNC_REL}" \
    -e REST_ID="${REST_ID}" \
    -e NT_RM="${NT_RM}" \
    -e BLUR_SIZE="${BLUR_SIZE}" \
    -e FINAL_DXYZ="${FINAL_DXYZ}" \
    -e CEN_MOTION="${CEN_MOTION}" \
    -e CEN_OUTLIERS="${CEN_OUTLIERS}" \
    -e SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT}" \
    -e T1_ORIENT_REFIT="${T1_ORIENT_REFIT}" \
    -e OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}" \
    "$@"
}
