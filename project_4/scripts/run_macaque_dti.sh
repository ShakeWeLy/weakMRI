#!/usr/bin/env bash
# 猕猴个体通用 DTI 流程（Linux 服务器）
# 1) DICOM → BIDS（仅 T1 + DWI）
# 2) AW → DWI 预处理 → QC → 纤维追踪（默认 200 万）
# 3) 可选连接组（STEPS 含 conn）
#
# 用法:
#   bash project_4/scripts/run_macaque_dti.sh 00265
#   bash project_4/scripts/run_macaque_dti.sh 00235
#   SUB=00238 bash project_4/scripts/run_macaque_dti.sh
#   DRY_RUN=1 bash project_4/scripts/run_macaque_dti.sh 00265
#   STEPS="bids aw dwi qc track conn" bash ... 00265   # 加连接组
#   T1_SERIES=901 DTI_SERIES=1601 bash ... 00265       # 手动指定序号
#
# 数据布局（自动兼容）:
#   data/<ID>/M-<ID>_PID-.../
#   data/<ID>/<时间点>/M-<ID>_PID-.../
set -euo pipefail

# ---------- 服务器环境 ----------
if ! command -v module >/dev/null 2>&1; then
  for f in /etc/profile.d/modules.sh /usr/share/Modules/init/bash; do
    [ -f "$f" ] && { source "$f"; break; }
  done
fi
if command -v module >/dev/null 2>&1; then
  module load afni/25.0.11 dcm2niix/1.0.20230411 ancPython/1.1.0 2>/dev/null || \
    echo "WARN: module load 失败，使用当前 PATH" >&2
  module load gcc/14.2 2>/dev/null || echo "WARN: module load gcc/14.2 失败" >&2
fi
MRTRIX_BIN="${MRTRIX_BIN:-${HOME}/software/mrtrix3/bin}"
if [ -x "${MRTRIX_BIN}/mrconvert" ]; then
  export PATH="${MRTRIX_BIN}:${PATH}"
fi
if [ -n "${LD_LIBRARY_PATH:-}" ]; then
  LD_LIBRARY_PATH="$(echo "${LD_LIBRARY_PATH}" | tr ':' '\n' | grep -v 'pysurfer' | paste -sd: - || true)"
fi
_gcc_lib=""
if command -v g++ >/dev/null 2>&1; then
  _gcc_root="$(cd "$(dirname "$(command -v g++)")/.." && pwd)"
  for _d in "${_gcc_root}/lib64" "${_gcc_root}/lib"; do
    [ -f "${_d}/libstdc++.so.6" ] && { _gcc_lib="${_d}"; break; }
  done
fi
_mrtx_lib="$(cd "${MRTRIX_BIN}/../lib" 2>/dev/null && pwd || true)"
export LD_LIBRARY_PATH="${_mrtx_lib:+${_mrtx_lib}:}${_gcc_lib:+${_gcc_lib}:}${LD_LIBRARY_PATH:-}"
unset _gcc_lib _gcc_root _d _mrtx_lib
if command -v mrconvert >/dev/null 2>&1 && ! mrconvert -version >/dev/null 2>&1; then
  echo "ERROR: mrconvert 无法运行（libstdc++）。请 module load gcc/14.2" >&2
  [ "${DRY_RUN:-0}" = "1" ] || exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJ="${PROJ:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# 个体 ID：命令行优先，其次环境变量 SUB / PART
PART="${1:-${SUB:-${PART:-}}}"
PART="${PART#sub-}"
[ -n "${PART}" ] || {
  echo "用法: bash $0 <个体ID>   例如: bash $0 00265" >&2
  echo "  或: SUB=00265 bash $0" >&2
  exit 1
}
SUBJ="sub-${PART}"

RAW_ROOT="${RAW_ROOT:-${PROJ}/data/${PART}}"
OUT_ROOT="${OUT_ROOT:-${PROJ}/output/${PART}}"
BIDS_DIR="${BIDS_DIR:-${OUT_ROOT}/bids}"
NMT_DIR="${NMT_DIR:-${PROJ}/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm}"
SES="${SES:-ses-pre}"

# 默认到纤维追踪；连接组需显式加 conn
STEPS="${STEPS:-bids aw dwi qc track}"
DRY_RUN="${DRY_RUN:-0}"
FORCE="${FORCE:-0}"

N_SELECT="${N_SELECT:-2000000}"
N_VIEW="${N_VIEW:-20000}"
SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT-RIP}"
SKIP_EDDY="${SKIP_EDDY:-1}"
MASK_THR_FRAC="${MASK_THR_FRAC:-0.50}"
MASK_OPEN_NPASS="${MASK_OPEN_NPASS:-3}"
ATLAS="${ATLAS:-D99}"
ATLAS_LEVEL="${ATLAS_LEVEL:-0}"
RADIAL_SEARCH="${RADIAL_SEARCH:-2}"
MIN_VOXELS="${MIN_VOXELS:-10}"
PROTECT_ROI_LABELS="${PROTECT_ROI_LABELS:-108}"
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}"
export AFNI_COMPRESSOR=GZIP

# 可选手动覆盖；留空则自动探测
T1_SERIES="${T1_SERIES:-}"
DTI_SERIES="${DTI_SERIES:-}"
T1_DIR="${T1_DIR:-}"
DTI_DIR="${DTI_DIR:-}"

log() { echo "[$(date '+%F %T')] $*"; }
skip() { log "[跳过] $*"; }

raw_session_dir() {
  find "${RAW_ROOT}" -maxdepth 4 -type d -name "M-${PART}_PID-*" 2>/dev/null | head -1 || true
}

series_num_from_dir() {
  basename "$1" | grep -oE '[0-9]+$' || true
}

# 自动选 T1：优先 t1_gre_fsp_3d_sag_<纯数字>（排除 MPR / 2.0mm）
detect_t1() {
  local sess="$1" d best="" best_n=-1 n
  while IFS= read -r d; do
    [ -d "$d" ] || continue
    case "$(basename "$d")" in
      *MPR*|*2.0mm*|*mpr*) continue ;;
    esac
    n="$(find "$d" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')"
    if [ "${n}" -gt "${best_n}" ]; then best="$d"; best_n="$n"; fi
  done < <(find "${sess}" -maxdepth 1 -type d -regex '.*/t1_gre_fsp_3d_sag_[0-9]+' 2>/dev/null)
  # 回退：任意 t1_gre_fsp_3d_sag_* 非 MPR，按文件数
  if [ -z "${best}" ]; then
    while IFS= read -r d; do
      case "$(basename "$d")" in *MPR*|*mpr*) continue ;; esac
      n="$(find "$d" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')"
      if [ "${n}" -gt "${best_n}" ]; then best="$d"; best_n="$n"; fi
    done < <(find "${sess}" -maxdepth 1 -type d -name 't1_gre_fsp_3d_sag_*' 2>/dev/null)
  fi
  echo "${best}"
}

# 自动选 DTI：epi_dti100_*_<数字>
detect_dti() {
  local sess="$1" d best="" best_n=-1 n
  while IFS= read -r d; do
    n="$(find "$d" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')"
    if [ "${n}" -gt "${best_n}" ]; then best="$d"; best_n="$n"; fi
  done < <(find "${sess}" -maxdepth 1 -type d -name 'epi_dti100_*' 2>/dev/null | grep -E '_[0-9]+$' || true)
  echo "${best}"
}

resolve_series() {
  # 设置全局 T1_DIR DTI_DIR T1_SERIES DTI_SERIES
  local sess="$1"
  if [ -n "${T1_DIR}" ]; then
    [ -d "${T1_DIR}" ] || { echo "ERROR: T1_DIR 不存在 ${T1_DIR}" >&2; return 1; }
  elif [ -n "${T1_SERIES}" ]; then
    T1_DIR="$(find "${sess}" -maxdepth 1 -type d -name "t1_gre_fsp_3d_sag*_${T1_SERIES}" ! -name '*MPR*' 2>/dev/null | head -1 || true)"
    [ -n "${T1_DIR}" ] || T1_DIR="$(find "${sess}" -maxdepth 1 -type d -name "*_${T1_SERIES}" -name 't1_*' 2>/dev/null | head -1 || true)"
  else
    T1_DIR="$(detect_t1 "${sess}")"
    T1_SERIES="$(series_num_from_dir "${T1_DIR}")"
  fi
  if [ -n "${DTI_DIR}" ]; then
    [ -d "${DTI_DIR}" ] || { echo "ERROR: DTI_DIR 不存在 ${DTI_DIR}" >&2; return 1; }
  elif [ -n "${DTI_SERIES}" ]; then
    DTI_DIR="$(find "${sess}" -maxdepth 1 -type d -name "epi_dti100_*_${DTI_SERIES}" 2>/dev/null | head -1 || true)"
  else
    DTI_DIR="$(detect_dti "${sess}")"
    DTI_SERIES="$(series_num_from_dir "${DTI_DIR}")"
  fi
  [ -n "${T1_DIR}" ] && [ -n "${T1_SERIES}" ] || { echo "ERROR: 无法确定 T1 序列（可用 T1_SERIES= 或 T1_DIR=）" >&2; return 1; }
  [ -n "${DTI_DIR}" ] && [ -n "${DTI_SERIES}" ] || { echo "ERROR: 无法确定 DTI 序列（可用 DTI_SERIES= 或 DTI_DIR=）" >&2; return 1; }
}

write_bids_config() {
  local cfg="$1" t1="$2" dti="$3"
  cat > "${cfg}" <<EOF
{
  "descriptions": [
    {"datatype": "anat", "suffix": "T1w",
     "criteria": {"SeriesNumber": "${t1}"}},
    {"datatype": "dwi", "suffix": "dwi",
     "criteria": {"SeriesNumber": "${dti}"}}
  ]
}
EOF
}

bids_path() { echo "${BIDS_DIR}/${SUBJ}/$1/$2"; }

sess_dirs() {
  O="${OUT_ROOT}/$1"
  AW_DIR="${O}/anat_aw/${SUBJ}_aw"
  DWI="${O}/dwi"
  QC="${O}/dwi/align_aw"
  CONN="${O}/dwi/connectome"
  mkdir -p "${O}/anat_aw" "${DWI}" "${QC}" "${CONN}" "${O}/logs" "${OUT_ROOT}/config"
}

ensure_atlas_files() {
  local f
  for f in NMT_v2.1_sym_05mm_SS.nii.gz NMT_v2.1_sym_05mm_brainmask.nii.gz \
           CHARM_in_NMT_v2.1_sym_05mm.nii.gz D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz; do
    [ -f "${NMT_DIR}/${f}" ] || { echo "ERROR: 缺少 NMT ${NMT_DIR}/${f}" >&2; return 1; }
  done
}

reorient_t1_lpi() {
  local in="$1" out="$2" stem
  stem="$(basename "${out}" .nii.gz)"
  3dWarp -overwrite -deoblique -prefix "${stem}_deob.nii.gz" "${in}"
  3dresample -overwrite -orient LPI -prefix "${stem}_lpi.nii.gz" -input "${stem}_deob.nii.gz"
  if [ -n "${SESSION_ORIENT_REFIT}" ]; then
    rm -f "${stem}_refit.nii.gz"
    3dcopy -overwrite "${stem}_lpi.nii.gz" "${stem}_refit.nii.gz"
    3drefit -orient "${SESSION_ORIENT_REFIT}" "${stem}_refit.nii.gz"
    3dresample -overwrite -orient LPI -prefix "${out}" -input "${stem}_refit.nii.gz"
  else
    cp -f "${stem}_lpi.nii.gz" "${out}"
  fi
}

aw_file() { ls ${AW_DIR}/$1 2>/dev/null | grep -v warp | head -1 || true; }

# ========== 1) BIDS ==========
step_bids() {
  local ses="$1" sess cfg
  sess="$(raw_session_dir)"
  [ -n "${sess}" ] || { echo "ERROR: ${RAW_ROOT} 下找不到 M-${PART}_PID-*" >&2; return 1; }
  resolve_series "${sess}" || return 1
  log "BIDS ${ses}: ${sess}"
  log "  T1  #${T1_SERIES} -> $(basename "${T1_DIR}") ($(find "${T1_DIR}" -maxdepth 1 -type f | wc -l) files)"
  log "  DTI #${DTI_SERIES} -> $(basename "${DTI_DIR}") ($(find "${DTI_DIR}" -maxdepth 1 -type f | wc -l) files)"

  mkdir -p "${OUT_ROOT}/config" "${BIDS_DIR}"
  cfg="${OUT_ROOT}/config/config_${ses}.json"
  write_bids_config "${cfg}" "${T1_SERIES}" "${DTI_SERIES}"

  if [ "${DRY_RUN}" = "1" ]; then
    log "  [DRY_RUN] 仅检查，不转换"
    return 0
  fi
  if [ "${FORCE}" != "1" ] \
     && [ -f "$(bids_path "${ses}" "anat/${SUBJ}_${ses}_T1w.nii.gz")" ] \
     && [ -f "$(bids_path "${ses}" "dwi/${SUBJ}_${ses}_dwi.nii.gz")" ]; then
    skip "BIDS 已存在 ${ses}"; return 0
  fi

  dcm2bids -d "${sess}" -p "${PART}" -s "${ses#ses-}" -c "${cfg}" -o "${BIDS_DIR}" --clobber
  if [ ! -f "${BIDS_DIR}/dataset_description.json" ]; then
    cat > "${BIDS_DIR}/dataset_description.json" <<EOF
{
  "Name": "project_4 macaque MRI (${PART} DTI)",
  "BIDSVersion": "1.9.0",
  "DatasetType": "raw",
  "Authors": ["weakliy"]
}
EOF
  fi
  [ -f "${BIDS_DIR}/README" ] || echo "Macaque ${PART} DTI pipeline (T1+DWI)." > "${BIDS_DIR}/README"
  rm -rf "${BIDS_DIR}/tmp_dcm2bids"
  [ -f "$(bids_path "${ses}" "anat/${SUBJ}_${ses}_T1w.nii.gz")" ] || { echo "ERROR: 未生成 T1" >&2; return 1; }
  [ -f "$(bids_path "${ses}" "dwi/${SUBJ}_${ses}_dwi.nii.gz")" ] || { echo "ERROR: 未生成 DWI" >&2; return 1; }
  log "BIDS 完成: ${BIDS_DIR}/${SUBJ}/${ses}"
}

# ========== AW ==========
step_aw() {
  local ses="$1" t1 aw_work WIN
  sess_dirs "${ses}"
  t1="$(bids_path "${ses}" "anat/${SUBJ}_${ses}_T1w.nii.gz")"
  [ -f "${t1}" ] || { echo "ERROR: 缺少 BIDS T1（先跑 bids）" >&2; return 1; }
  ensure_atlas_files || return 1
  if [ "${FORCE}" != "1" ] && [ -f "${AW_DIR}/${SUBJ}_anat_nsu.nii.gz" ]; then
    skip "AW ${ses}"; return 0
  fi
  [ "${DRY_RUN}" = "1" ] && return 0
  aw_work="${O}/anat_aw/work"; mkdir -p "${aw_work}"; cd "${aw_work}"
  [ -d "${AW_DIR}" ] && mv "${AW_DIR}" "${AW_DIR}_OLD_$(date +%Y%m%d_%H%M%S)"
  reorient_t1_lpi "${t1}" "${aw_work}/${SUBJ}_T1w_LPI.nii.gz"
  WIN="${aw_work}/${SUBJ}_T1w_LPI.nii.gz"
  log "@animal_warper ${ses}"
  if [ -f "${NMT_DIR}/NMT_v2.1_sym_05mm_segmentation.nii.gz" ]; then
    @animal_warper -echo \
      -input "${WIN}" -input_abbrev "${SUBJ}_anat" \
      -base "${NMT_DIR}/NMT_v2.1_sym_05mm_SS.nii.gz" -base_abbrev NMT2 \
      -atlas_followers "${NMT_DIR}/CHARM_in_NMT_v2.1_sym_05mm.nii.gz" "${NMT_DIR}/D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz" \
      -atlas_abbrevs CHARM D99 \
      -seg_followers "${NMT_DIR}/NMT_v2.1_sym_05mm_segmentation.nii.gz" -seg_abbrevs SEG \
      -skullstrip "${NMT_DIR}/NMT_v2.1_sym_05mm_brainmask.nii.gz" \
      -align_centers_meth cm -outdir "${AW_DIR}" -ok_to_exist
  else
    @animal_warper -echo \
      -input "${WIN}" -input_abbrev "${SUBJ}_anat" \
      -base "${NMT_DIR}/NMT_v2.1_sym_05mm_SS.nii.gz" -base_abbrev NMT2 \
      -atlas_followers "${NMT_DIR}/CHARM_in_NMT_v2.1_sym_05mm.nii.gz" "${NMT_DIR}/D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz" \
      -atlas_abbrevs CHARM D99 \
      -skullstrip "${NMT_DIR}/NMT_v2.1_sym_05mm_brainmask.nii.gz" \
      -align_centers_meth cm -outdir "${AW_DIR}" -ok_to_exist
  fi
}

# ========== 2) DTI 预处理 ==========
step_dwi() {
  local ses="$1" dwi_nii bval bvec
  sess_dirs "${ses}"
  dwi_nii="$(bids_path "${ses}" "dwi/${SUBJ}_${ses}_dwi.nii.gz")"
  bval="${dwi_nii%.nii.gz}.bval"; bvec="${dwi_nii%.nii.gz}.bvec"
  [ -f "${dwi_nii}" ] || { echo "ERROR: 缺少 DWI ${dwi_nii}" >&2; return 1; }
  [ -f "${bval}" ] && [ -f "${bvec}" ] || { echo "ERROR: 缺少 bval/bvec" >&2; return 1; }
  if [ "${FORCE}" != "1" ] && [ -f "${DWI}/fod_wm_norm.mif" ] && [ -f "${DWI}/dti_fa.nii.gz" ]; then
    skip "DWI ${ses}"; return 0
  fi
  [ "${DRY_RUN}" = "1" ] && return 0
  mrconvert -version >/dev/null 2>&1 || { echo "ERROR: mrconvert 无法运行" >&2; return 1; }
  cd "${DWI}"
  log "DWI ${ses}: denoise -> unring -> bias -> mask -> tensor -> CSD"
  mrconvert "${dwi_nii}" dwi_raw.mif -fslgrad "${bvec}" "${bval}" -force || return 1
  dwidenoise dwi_raw.mif dwi_denoised.mif -noise dwi_noise.mif -force || return 1
  mrdegibbs dwi_denoised.mif dwi_unring.mif -force
  dwibiascorrect ants dwi_unring.mif dwi_bias.mif -bias bias_field.mif -force
  dwi2mask dwi_bias.mif dwi_mask_raw.mif -force
  dwiextract dwi_bias.mif b0s.mif -bzero -force
  mrmath b0s.mif mean mean_b0.mif -axis 3 -force
  local b0_med thr
  b0_med="$(mrstats mean_b0.mif -mask dwi_mask_raw.mif -output median | tr -d '\r')"
  thr="$(awk -v m="${b0_med}" -v f="${MASK_THR_FRAC}" 'BEGIN { printf "%.8f", m*f }')"
  mrcalc mean_b0.mif "${thr}" -gt dwi_mask_raw.mif -mult dwi_mask_b0thr.mif -force
  maskfilter dwi_mask_b0thr.mif erode dwi_mask_erode.mif -npass "${MASK_OPEN_NPASS}" -force
  maskfilter dwi_mask_erode.mif dilate dwi_mask_open.mif -npass "${MASK_OPEN_NPASS}" -force
  maskfilter dwi_mask_open.mif connect dwi_mask_cc.mif -largest -force
  maskfilter dwi_mask_cc.mif dilate dwi_mask_dil.mif -npass 2 -force
  maskfilter dwi_mask_dil.mif erode dwi_mask_tight.mif -npass 2 -force
  mrconvert dwi_mask_tight.mif dwi_mask.mif -datatype bit -force
  dwi2tensor dwi_bias.mif dti_tensor.mif -mask dwi_mask.mif -force
  tensor2metric dti_tensor.mif -fa dti_fa.mif -adc dti_md.mif -ad dti_ad.mif -rd dti_rd.mif -vector dti_vec.mif -force
  dwi2response dhollander dwi_bias.mif response_wm.txt response_gm.txt response_csf.txt \
    -voxels response_voxels.mif -mask dwi_mask.mif -force
  dwi2fod msmt_csd dwi_bias.mif response_wm.txt fod_wm.mif response_gm.txt fod_gm.mif \
    response_csf.txt fod_csf.mif -mask dwi_mask.mif -force
  mtnormalise fod_wm.mif fod_wm_norm.mif fod_gm.mif fod_gm_norm.mif fod_csf.mif fod_csf_norm.mif \
    -mask dwi_mask.mif -force
  local f
  for f in dti_fa dti_md dti_ad dti_rd dwi_mask mean_b0; do
    mrconvert "${f}.mif" "${f}.nii.gz" -force
  done
  rm -f dwi_raw.mif dwi_denoised.mif dwi_unring.mif dwi_noise.mif b0s.mif fod_wm.mif fod_gm.mif \
        fod_csf.mif dti_tensor.mif dti_vec.mif bias_field.mif response_voxels.mif \
        dwi_mask_b0thr.mif dwi_mask_erode.mif dwi_mask_open.mif dwi_mask_cc.mif dwi_mask_dil.mif
}

step_qc() {
  local ses="$1" ANAT_SS AFF NLW
  sess_dirs "${ses}"
  [ -f "${DWI}/mean_b0.nii.gz" ] || { skip "QC 无 DWI"; return 0; }
  [ -d "${AW_DIR}" ] || { echo "ERROR: 缺少 AW" >&2; return 1; }
  if [ "${FORCE}" != "1" ] && [ -f "${QC}/t12dwi.aff12.1D" ]; then skip "QC ${ses}"; return 0; fi
  [ "${DRY_RUN}" = "1" ] && return 0
  ANAT_SS="$(aw_file '*_nsu.nii.gz')"
  [ -n "${ANAT_SS}" ] || { echo "ERROR: 无 *_nsu.nii.gz" >&2; return 1; }
  cd "${QC}"
  reorient_t1_lpi "${DWI}/mean_b0.nii.gz" "${QC}/mean_b0_reor.nii.gz"
  reorient_t1_lpi "${DWI}/dti_fa.nii.gz" "${QC}/dti_fa_reor.nii.gz"
  reorient_t1_lpi "${DWI}/dwi_mask.nii.gz" "${QC}/dwi_mask_reor_raw.nii.gz"
  3dcalc -overwrite -a dwi_mask_reor_raw.nii.gz -expr "step(a-0.5)" -prefix dwi_mask_reor.nii.gz
  3dAllineate -overwrite -base "${ANAT_SS}" -source mean_b0_reor.nii.gz \
    -prefix mean_b0_in_t1.nii.gz -1Dmatrix_save dwi2t1.aff12.1D \
    -cost lpc+ZZ -warp affine_general -cmass -twopass -twoblur 3 -fineblur 1 \
    -maxrot 90 -maxshf 50 -source_automask+2 -final wsinc5
  cat_matvec dwi2t1.aff12.1D -I > t12dwi.aff12.1D
  3dAllineate -overwrite -base "${ANAT_SS}" -source dti_fa_reor.nii.gz \
    -1Dmatrix_apply dwi2t1.aff12.1D -prefix dti_fa_in_t1.nii.gz -master BASE -final wsinc5
  3dAllineate -overwrite -base "${ANAT_SS}" -source dwi_mask_reor.nii.gz \
    -1Dmatrix_apply dwi2t1.aff12.1D -prefix dwi_mask_in_t1.nii.gz -master BASE -final NN
  3dcalc -overwrite -a dwi_mask_in_t1.nii.gz -expr "step(a-0.5)" -prefix dwi_mask_in_t1_bin.nii.gz
  AFF="$(ls ${AW_DIR}/*_composite_linear_to_template.1D 2>/dev/null | head -1 || true)"
  NLW="$(ls ${AW_DIR}/*_shft_WARP.nii.gz 2>/dev/null | head -1 || true)"
  if [ -n "${AFF}" ] && [ -n "${NLW}" ]; then
    3dNwarpApply -overwrite -nwarp "${NLW} ${AFF}" -source dti_fa_in_t1.nii.gz \
      -master "${NMT_DIR}/NMT_v2.1_sym_05mm_SS.nii.gz" -interp wsinc5 -prefix dti_fa_in_nmt.nii.gz
  fi
  echo "QC ${ses}: $(3dinfo -orient mean_b0_reor.nii.gz)" | tee orient.txt
}

# ========== 纤维追踪 ==========
step_track() {
  local ses="$1" tracks
  sess_dirs "${ses}"
  [ -f "${DWI}/fod_wm_norm.mif" ] || { skip "追踪无 FOD"; return 0; }
  tracks="${DWI}/tracks_${N_SELECT}.tck"
  if [ "${FORCE}" != "1" ] && [ -f "${tracks}" ]; then skip "轨迹 ${N_SELECT}"; return 0; fi
  [ "${DRY_RUN}" = "1" ] && return 0
  cd "${DWI}"
  mrcalc dti_fa.mif 0.2 -gt dwi_mask.mif -mult seed_wm.mif -force
  log "tckgen iFOD2 N=${N_SELECT}"
  tckgen fod_wm_norm.mif "tracks_${N_SELECT}.tck" -algorithm iFOD2 \
    -seed_image seed_wm.mif -mask dwi_mask.mif -select "${N_SELECT}" \
    -cutoff 0.05 -minlength 3 -maxlength 150 -force
  tckmap "tracks_${N_SELECT}.tck" tdi.mif -template dti_fa.mif -force
  mrconvert tdi.mif tdi.nii.gz -force
  tckedit "tracks_${N_SELECT}.tck" tracks_view.tck -number "${N_VIEW}" -force
  tckinfo "tracks_${N_SELECT}.tck" | tee tckinfo.txt
}

# ========== 可选连接组 ==========
step_conn() {
  local ses="$1" tracks ATLAS_T1 f
  sess_dirs "${ses}"
  tracks="${DWI}/tracks_${N_SELECT}.tck"
  [ -f "${tracks}" ] || { skip "连接组无轨迹"; return 0; }
  [ -f "${QC}/t12dwi.aff12.1D" ] || { echo "ERROR: 先跑 qc" >&2; return 1; }
  [ -f "${SCRIPT_DIR}/09_connectome_renumber.py" ] || { echo "ERROR: 缺 09_connectome_renumber.py" >&2; return 1; }
  [ "${DRY_RUN}" = "1" ] && return 0
  mkdir -p "${CONN}"; cd "${CONN}"
  if [ "${ATLAS}" = "CHARM" ]; then
    ATLAS_T1="$(ls ${AW_DIR}/CHARM_in_*_anat.nii.gz 2>/dev/null | head -1 || true)"
    3dTcat -overwrite -prefix atlas_t1.nii.gz "${ATLAS_T1}[${ATLAS_LEVEL}]"
  else
    ATLAS_T1="$(ls ${AW_DIR}/D99_in_*_anat.nii.gz 2>/dev/null | head -1 || true)"
    3dcopy -overwrite "${ATLAS_T1}" atlas_t1.nii.gz
  fi
  3dAllineate -overwrite -base "${QC}/mean_b0_reor.nii.gz" -source atlas_t1.nii.gz \
    -1Dmatrix_apply "${QC}/t12dwi.aff12.1D" -prefix nodes_reor.nii.gz -master BASE -final NN
  mrconvert "${DWI}/mean_b0.mif" mean_b0.mif -force
  mrconvert "${QC}/mean_b0_reor.nii.gz" mean_b0_reor.mif -force
  mrregister mean_b0.mif mean_b0_reor.mif -type rigid -rigid b0_to_reor.txt -force
  grep -v '^#' b0_to_reor.txt > b0_to_reor_mat.txt
  transformcalc b0_to_reor_mat.txt invert b0_to_orig.txt -force
  mrconvert nodes_reor.nii.gz nodes_reor_int.mif -datatype uint32 -force
  mrconvert "${QC}/dwi_mask_reor.nii.gz" mask_reor.mif -datatype uint8 -force
  mrcalc nodes_reor_int.mif mask_reor.mif -mult nodes_reor_masked.mif -datatype uint32 -force
  mrtransform nodes_reor_int.mif -linear b0_to_orig.txt nodes_dwi_unmasked.mif \
    -template "${DWI}/mean_b0.mif" -interp nearest -datatype uint32 -force
  mrconvert "${DWI}/dwi_mask.mif" nodes_assign_mask.mif -force
  mrcalc nodes_dwi_unmasked.mif nodes_assign_mask.mif -mult nodes_dwi_masked.mif -datatype uint32 -force
  for f in nodes_reor_masked nodes_dwi_unmasked nodes_dwi_masked; do
    mrconvert "${f}.mif" "${f}.nii.gz" -datatype uint32 -force
  done
  echo "node_mask_mode=final" > node_mask_mode.txt
  python3 "${SCRIPT_DIR}/09_connectome_renumber.py" "${CONN}" --min-voxels "${MIN_VOXELS}" \
    --min-voxels-protect 1 --protect-labels "${PROTECT_ROI_LABELS}" --protect-use-unmasked 1
  mrconvert nodes.nii.gz nodes.mif -datatype uint32 -force
  tck2connectome "${tracks}" nodes.mif connectome_count.csv \
    -assignment_radial_search "${RADIAL_SEARCH}" -symmetric -zero_diagonal \
    -out_assignments assignments.txt -force
  tck2connectome "${tracks}" nodes.mif connectome_length.csv -scale_length -stat_edge sum \
    -assignment_radial_search "${RADIAL_SEARCH}" -symmetric -zero_diagonal -force
  tcksample "${tracks}" "${DWI}/dti_fa.mif" mean_fa_per_streamline.csv -stat_tck mean -force
  tcksample "${tracks}" "${DWI}/dti_md.mif" mean_md_per_streamline.csv -stat_tck mean -force
  tck2connectome "${tracks}" nodes.mif connectome_fa.csv -scale_file mean_fa_per_streamline.csv \
    -stat_edge mean -assignment_radial_search "${RADIAL_SEARCH}" -symmetric -zero_diagonal -force
  tck2connectome "${tracks}" nodes.mif connectome_md.csv -scale_file mean_md_per_streamline.csv \
    -stat_edge mean -assignment_radial_search "${RADIAL_SEARCH}" -symmetric -zero_diagonal -force
  python3 - connectome_count.csv <<'PY' | tee connectome_summary.txt
import sys, numpy as np
m = np.loadtxt(sys.argv[1], delimiter=",")
n = m.shape[0]; iu = np.triu_indices(n, k=1); e = m[iu]; pos = e[e > 0]
print(f"matrix_shape: {m.shape}")
print(f"nonzero_edges: {pos.size}")
print(f"streamline_assignments_sum: {e.sum():.1f}")
print(f"edge_mean_nonzero: {pos.mean():.3f}" if pos.size else "edge_mean_nonzero: nan")
PY
  log "连接组完成: ${CONN}/connectome_count.csv"
}

main() {
  [ -d "${RAW_ROOT}" ] || { echo "ERROR: 数据目录不存在 ${RAW_ROOT}" >&2; exit 1; }
  if [ "${DRY_RUN}" != "1" ]; then
    local miss=0 c
    for c in dcm2bids dcm2niix 3dinfo 3dAllineate 3dNwarpApply 3dresample 3dWarp 3drefit \
             @animal_warper mrconvert mrtransform mrcalc dwidenoise mrdegibbs dwibiascorrect \
             dwi2mask dwi2tensor tensor2metric dwi2response dwi2fod mtnormalise tckgen tckmap \
             tckedit python3; do
      command -v "$c" >/dev/null 2>&1 || { echo "ERROR: 缺少命令 $c" >&2; miss=1; }
    done
    echo " ${STEPS} " | grep -q ' conn ' && for c in tck2connectome tcksample; do
      command -v "$c" >/dev/null 2>&1 || { echo "ERROR: 缺少命令 $c" >&2; miss=1; }
    done
    [ "${miss}" = "0" ] || exit 1
  fi
  mkdir -p "${OUT_ROOT}"
  log "个体=${PART}  RAW=${RAW_ROOT}  OUT=${OUT_ROOT}  N_SELECT=${N_SELECT}"
  log "STEPS=${STEPS}  DRY_RUN=${DRY_RUN}"
  local st rc=0
  for st in ${STEPS}; do
    if [ "${DRY_RUN}" = "1" ] && [ "${st}" != "bids" ]; then continue; fi
    case "${st}" in
      bids)  step_bids "${SES}" ;;
      aw)    step_aw "${SES}" ;;
      dwi)   step_dwi "${SES}" ;;
      qc)    step_qc "${SES}" ;;
      track) step_track "${SES}" ;;
      conn)  step_conn "${SES}" ;;
      *) echo "ERROR: 未知步骤 ${st}" >&2; exit 1 ;;
    esac || { log "ERROR: 步骤 ${st} 失败"; rc=1; break; }
  done
  log "完成 ${PART}，退出码 ${rc}"
  exit "${rc}"
}

main
