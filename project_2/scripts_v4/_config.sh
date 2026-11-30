# V4：专注 DWI 预处理（核心 05_dwi_mrtrix.sh = V4.2 无 eddy + tight mask）
# 可选保留 02/03 作 AW/AP 补跑；纤维追踪见 scripts_v5

SUBJ="${SUBJ:-sub-092390}"
SES="${SES:-ses-01}"

OUT_ROOT="${OUT_ROOT:-output_v4}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v4}"
AW_REL="${OUT_ROOT}/${SUBJ}/${SES}/anat_aw"
FUNC_REL="${OUT_ROOT}/${SUBJ}/${SES}/func_rest"
DWI_REL="${OUT_ROOT}/${SUBJ}/${SES}/dwi"
REST_ID="${REST_ID:-${SUBJ}_${SES}.rest}"

# V4.1 默认输出与 DWI 校正参数。由 run_problem_v4_1.sh 显式启用，
# 保持旧 V4 入口的默认输出不变，避免覆盖已有结果。
V41_OUT_ROOT="${V41_OUT_ROOT:-output_v4.1}"
V41_OUT_HOST="${V41_OUT_HOST:-e:/MRI/project_2_V4.1}"
V41_EDDY_OPTIONS="${V41_EDDY_OPTIONS:- --repol --cnr_maps}"
V41_DWI_PE_DIR="${V41_DWI_PE_DIR:-j}"
V41_DWI_READOUT_TIME="${V41_DWI_READOUT_TIME:-0.03359375}"
V41_DWI_REVERSE_PE="${V41_DWI_REVERSE_PE:-}"

# dwi2mask 收紧：相对 mask 内 mean_b0 中位数的阈值比例 + 开运算迭代次数
# V4.2：无 eddy + MASK_THR_FRAC=0.50 / MASK_OPEN_NPASS=3（正式目录）
# V4.3：更严 mask 实验（默认 0.55 / 4）
MASK_THR_FRAC="${MASK_THR_FRAC:-0.50}"
MASK_OPEN_NPASS="${MASK_OPEN_NPASS:-3}"

# 05_dwi_mrtrix.sh 使用的 eddy 参数（SKIP_EDDY=0 时）
DWI_EDDY_OPTIONS="${DWI_EDDY_OPTIONS:- --repol --cnr_maps}"
DWI_PE_DIR="${DWI_PE_DIR:-j}"
DWI_READOUT_TIME="${DWI_READOUT_TIME:-0.03359375}"
DWI_REVERSE_PE="${DWI_REVERSE_PE:-}"

V42_OUT_ROOT="${V42_OUT_ROOT:-output_v4.2}"
V42_OUT_HOST="${V42_OUT_HOST:-e:/MRI/project_2_V4.2}"
V42_MASK_THR_FRAC="${V42_MASK_THR_FRAC:-0.50}"
V42_MASK_OPEN_NPASS="${V42_MASK_OPEN_NPASS:-3}"
# V4.2 正式入口：scripts_v4/run_v4_2.sh（SKIP_EDDY=1）
V43_OUT_ROOT="${V43_OUT_ROOT:-output_v4.3}"
V43_OUT_HOST="${V43_OUT_HOST:-e:/MRI/project_2_V4.3}"
V43_MASK_THR_FRAC="${V43_MASK_THR_FRAC:-0.55}"
V43_MASK_OPEN_NPASS="${V43_MASK_OPEN_NPASS:-4}"

# demo do_20_ap_vox.tcsh
NT_RM="${NT_RM:-2}"
BLUR_SIZE="${BLUR_SIZE:-2.0}"
FINAL_DXYZ="${FINAL_DXYZ:-1.25}"
CEN_MOTION="${CEN_MOTION:-0.1}"
CEN_OUTLIERS="${CEN_OUTLIERS:-0.02}"

NMT_HOST="${NMT_HOST:-f:/MRI/AFNI_learn/demo/MACAQUE_DEMO_REST/NMT_v2.1_sym}"

# 本数据：轴位/冠状对调 + 左右翻转。空=不 3drefit（更接近 demo）
SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT:-RIP}"

export MSYS_NO_PATHCONV=1

ensure_v4_dirs() {
  mkdir -p "${OUT_HOST}/${SUBJ}/${SES}/logs" \
           "${OUT_HOST}/${SUBJ}/${SES}/anat_aw" \
           "${OUT_HOST}/${SUBJ}/${SES}/func_rest" \
           "${OUT_HOST}/${SUBJ}/${SES}/dwi"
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
    -e DWI_REL="${DWI_REL}" \
    -e REUSE_DWI_ALIGN_FROM="${REUSE_DWI_ALIGN_FROM:-}" \
    -e OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}" \
    "$@"
}

docker_mrtrix() {
  docker run --rm \
    -v "${PROJ}:/opt/workspace" \
    -v "${OUT_HOST}:/opt/workspace/${OUT_ROOT}" \
    -w /opt/workspace \
    "${MRTRIX_IMAGE:-mrtrix3/mrtrix3:latest}" \
    "$@"
}
