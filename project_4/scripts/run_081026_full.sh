#!/usr/bin/env bash
# 猕猴 081026 全流程（Linux 服务器，原生 AFNI / MRtrix3 / dcm2niix / dcm2bids / python）
# 原始 DICOM -> BIDS -> AW(NMT) -> fMRI(AP/PP) -> DWI(MRtrix) -> DWI QC -> 纤维追踪(默认 200 万) -> 连接组
#
# 用法（在服务器上，项目根目录下）:
#   bash project_4/scripts/run_081026_full.sh                       # 全部时间点、全部步骤
#   SES_LIST="ses-pre ses-post1m" bash project_4/scripts/run_081026_full.sh
#   STEPS="bids aw" bash project_4/scripts/run_081026_full.sh       # 只跑指定步骤
#   DRY_RUN=1 bash project_4/scripts/run_081026_full.sh             # 只检查原始数据和序列映射
#
# 依赖: dcm2niix, dcm2bids, AFNI, MRtrix3(默认 MRTRIX_BIN=~/software/mrtrix3/bin), python3
# 目录: RAW_ROOT 默认自动选 data/081026 或 data/macaque/081026；NMT_DIR=<项目>/atlas/...
set -euo pipefail

# ---------- 服务器环境 ----------
# 服务器 module（已确认存在）: afni/25.0.11 dcm2niix/1.0.20230411 ancPython/1.1.0
# MRtrix3 从源码编译，默认 bin: ~/software/mrtrix3/bin（可用 MRTRIX_BIN 覆盖）
if ! command -v module >/dev/null 2>&1; then
  for f in /etc/profile.d/modules.sh /usr/share/Modules/init/bash; do
    [ -f "$f" ] && { source "$f"; break; }
  done
fi
if command -v module >/dev/null 2>&1; then
  module load afni/25.0.11 dcm2niix/1.0.20230411 ancPython/1.1.0 2>/dev/null || \
    echo "WARN: module load 失败，使用当前 PATH" >&2
  # MRtrix3 用 gcc/14.2 编译；必须加载同版本运行时，否则会命中 pysurfer 旧 libstdc++
  module load gcc/14.2 2>/dev/null || echo "WARN: module load gcc/14.2 失败" >&2
fi
MRTRIX_BIN="${MRTRIX_BIN:-${HOME}/software/mrtrix3/bin}"
if [ -x "${MRTRIX_BIN}/mrconvert" ]; then
  export PATH="${MRTRIX_BIN}:${PATH}"
elif [ -d "${MRTRIX_BIN}" ]; then
  echo "WARN: ${MRTRIX_BIN} 存在但没有可执行的 mrconvert" >&2
else
  echo "WARN: 找不到 MRtrix3 目录 ${MRTRIX_BIN}（可 export MRTRIX_BIN=...）" >&2
fi
# 去掉 pysurfer 旧 libstdc++，并把 gcc-14 / mrtrix lib 放到最前
if [ -n "${LD_LIBRARY_PATH:-}" ]; then
  LD_LIBRARY_PATH="$(echo "${LD_LIBRARY_PATH}" | tr ':' '\n' | grep -v 'pysurfer' | paste -sd: -)"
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
# 启动前自检：能找到命令还不够，必须真正能跑起来
if command -v mrconvert >/dev/null 2>&1; then
  if ! mrconvert -version >/dev/null 2>&1; then
    echo "ERROR: mrconvert 无法运行（多半是 libstdc++ 版本冲突）。请确认 module load gcc/14.2" >&2
    echo "  LD_LIBRARY_PATH=${LD_LIBRARY_PATH}" >&2
    ldd "$(command -v mrconvert)" 2>&1 | grep -E 'libstdc|not found' >&2 || true
    [ "${DRY_RUN:-0}" = "1" ] || exit 1
  fi
fi

# 用 $0（不用 BASH_SOURCE），避免 set -u 下部分 bash 报 unbound variable
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJ="${PROJ:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
if [ -z "${RAW_ROOT:-}" ]; then
  if [ -d "${PROJ}/data/081026" ]; then
    RAW_ROOT="${PROJ}/data/081026"
  elif [ -d "${PROJ}/data/macaque/081026" ]; then
    RAW_ROOT="${PROJ}/data/macaque/081026"
  else
    RAW_ROOT="${PROJ}/data/081026"
  fi
fi
OUT_ROOT="${OUT_ROOT:-${PROJ}/output/081026}"
BIDS_DIR="${BIDS_DIR:-${OUT_ROOT}/bids}"
NMT_DIR="${NMT_DIR:-${PROJ}/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm}"
SUBJ="${SUBJ:-sub-081026}"
PART="${SUBJ#sub-}"

SES_LIST="${SES_LIST:-ses-pre ses-post1m ses-post2p5m ses-post5m ses-post6m ses-post9m}"
STEPS="${STEPS:-bids aw fmri dwi qc track conn}"
DRY_RUN="${DRY_RUN:-0}"
FORCE="${FORCE:-0}"

N_SELECT="${N_SELECT:-2000000}"     # 200 万条流线
N_VIEW="${N_VIEW:-20000}"
NT_RM="${NT_RM:-10}"                # fMRI 去掉前 N 个 TR（AP 中 tcat）
BLUR_SIZE="${BLUR_SIZE:-2.0}"
FINAL_DXYZ="${FINAL_DXYZ:-1.25}"
CEN_MOTION="${CEN_MOTION:-0.1}"
CEN_OUTLIERS="${CEN_OUTLIERS:-0.02}"
SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT-RIP}"   # 与 150222 一致；须用 QC 图确认
SKIP_EDDY="${SKIP_EDDY:-1}"
MASK_THR_FRAC="${MASK_THR_FRAC:-0.50}"
MASK_OPEN_NPASS="${MASK_OPEN_NPASS:-3}"
ATLAS="${ATLAS:-D99}"               # 连接组图谱: D99 或 CHARM
ATLAS_LEVEL="${ATLAS_LEVEL:-0}"
RADIAL_SEARCH="${RADIAL_SEARCH:-2}"
MIN_VOXELS="${MIN_VOXELS:-10}"
PROTECT_ROI_LABELS="${PROTECT_ROI_LABELS:-108}"
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}"
export AFNI_COMPRESSOR=GZIP

# ---------------- 序列表（与 081026 各时间点目录一致）----------------
# 字段: 时间点目录名 | T1 序号 | rs-fMRI 序号 | PA 序号 | DTI 序号
ses_spec() {
  case "$1" in
    ses-pre)       echo "术前 1001 401 501 1301" ;;
    ses-post1m)    echo "术后1个月 1201 601 701 1501" ;;
    ses-post2p5m)  echo "术后2.5个月 1001 401 501 1201" ;;
    ses-post5m)    echo "术后5个月 901 401 501 1201" ;;
    ses-post6m)    echo "术后6个月 1001 401 501 1301" ;;
    ses-post9m)    echo "术后9个月 1101 501 601 1301" ;;
    *) echo "ERROR: 未知 session $1" >&2; return 1 ;;
  esac
}

log() { echo "[$(date '+%F %T')] $*"; }
skip() { log "[跳过] $*"; }
need_cmd() { command -v "$1" >/dev/null 2>&1 || { echo "ERROR: 缺少命令 $1" >&2; exit 1; }; }

# 找到某时间点下的 DICOM 会话目录（081026/术后9个月 有嵌套，用 find 兼容）
raw_session_dir() {
  local tp="$1" base="${RAW_ROOT}/${tp}"
  [ -d "${base}" ] || return 0
  find "${base}" -maxdepth 4 -type d -name "M-${PART}_PID-*" 2>/dev/null | head -1
}

# 按序号找序列目录: 前缀 + "_" + 序号
raw_series_dir() {
  local sess="$1" prefix="$2" num="$3"
  find "${sess}" -maxdepth 1 -type d -name "${prefix}_${num}" | head -1
}

# ---------------- BIDS ----------------
write_bids_config() {  # $1 ses, $2 t1 $3 rest $4 pa $5 dti (序号)
  local cfg="$1" t1="$2" rest="$3" pa="$4" dti="$5"
  cat > "${cfg}" <<EOF
{
  "descriptions": [
    {"datatype": "anat", "suffix": "T1w",
     "criteria": {"SeriesNumber": "${t1}"}},
    {"datatype": "func", "suffix": "bold", "custom_entities": "task-rest",
     "sidecar_changes": {"TaskName": "rest"},
     "criteria": {"SeriesNumber": "${rest}"}},
    {"datatype": "fmap", "suffix": "epi", "custom_entities": "dir-PA",
     "criteria": {"SeriesNumber": "${pa}"}},
    {"datatype": "dwi", "suffix": "dwi",
     "criteria": {"SeriesNumber": "${dti}"}}
  ]
}
EOF
}

step_bids() {
  local ses="$1" tp t1 rest pa dti sess cfg
  read -r tp t1 rest pa dti < <(ses_spec "${ses}")
  sess="$(raw_session_dir "${tp}")"
  [ -n "${sess}" ] || { echo "ERROR: 找不到 ${tp} 的原始会话目录" >&2; return 1; }
  log "BIDS ${ses}: ${sess}  T1=${t1} REST=${rest} PA=${pa} DTI=${dti}"

  cfg="${OUT_ROOT}/config/config_${ses}.json"
  mkdir -p "${OUT_ROOT}/config" "${BIDS_DIR}"
  write_bids_config "${cfg}" "${t1}" "${rest}" "${pa}" "${dti}"

  if [ "${DRY_RUN}" = "1" ]; then
    # 检查每个序号能否在原始目录中唯一找到对应序列
    local spec name p n d
    for spec in "t1_gre_fsp_3d_sag:${t1}" "epi_bold_cor_iso1.5_rs:${rest}" \
                "epi_bold_cor_iso1.5_PA:${pa}" "epi_dti100_D1.2_B3000_cor:${dti}"; do
      p="${spec%%:*}"; n="${spec##*:}"
      d="$(raw_series_dir "${sess}" "${p}" "${n}")"
      if [ -n "${d}" ]; then
        log "  [OK] ${p}_${n} -> $(basename "${d}") ($(ls "${d}" | wc -l) files)"
      else
        log "  [缺失] ${p}_${n}"
      fi
    done
    return 0
  fi
  if [ "${FORCE}" != "1" ] && [ -f "${BIDS_DIR}/${SUBJ}/${ses}/anat/${SUBJ}_${ses}_T1w.nii.gz" ]; then
    skip "BIDS 已存在 ${ses}"; return 0
  fi

  dcm2bids -d "${sess}" -p "${PART}" -s "${ses#ses-}" -c "${cfg}" -o "${BIDS_DIR}" --clobber

  # dcm2bids 不生成 dataset_description.json / README
  if [ ! -f "${BIDS_DIR}/dataset_description.json" ]; then
    cat > "${BIDS_DIR}/dataset_description.json" <<'EOF'
{
  "Name": "project_4 macaque MRI (081026)",
  "BIDSVersion": "1.9.0",
  "DatasetType": "raw",
  "Authors": ["weakliy"]
}
EOF
  fi
  [ -f "${BIDS_DIR}/README" ] || echo "Macaque MRI 081026, converted from raw DICOM with dcm2bids." > "${BIDS_DIR}/README"
  rm -rf "${BIDS_DIR}/tmp_dcm2bids"
}

bids_path() {  # $1 ses, $2 相对路径模板（用 SES 替换）
  echo "${BIDS_DIR}/${SUBJ}/$1/$2"
}

# ---------------- 通用：输出目录 ----------------
sess_dirs() {  # $1 ses -> 设置全局 O / AW_DIR 等
  O="${OUT_ROOT}/$1"
  AW_DIR="${O}/anat_aw/${SUBJ}_aw"
  FD="${O}/func_rest"
  PP="${O}/func_pp"
  DWI="${O}/dwi"
  QC="${O}/dwi/align_aw"
  CONN="${O}/dwi/connectome"
  mkdir -p "${O}/anat_aw" "${FD}" "${PP}" "${DWI}" "${QC}" "${O}/logs" "${O}/atlas"
}

# 把 NMT 相关图谱复制到本 session（AW 之后用 AW 版本，缺失则用 NMT 原版）
ensure_atlas_files() {
  local f
  for f in NMT_v2.1_sym_05mm_SS.nii.gz NMT_v2.1_sym_05mm_brainmask.nii.gz \
           CHARM_in_NMT_v2.1_sym_05mm.nii.gz D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz; do
    [ -f "${NMT_DIR}/${f}" ] || { echo "ERROR: 缺少 NMT 文件 ${NMT_DIR}/${f}" >&2; return 1; }
  done
}

# ---------------- 01：T1 -> NMT（@animal_warper）----------------
reorient_t1_lpi() {  # $1 in $2 out （deob -> LPI -> RIP refit -> LPI）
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

step_aw() {
  local ses="$1" t1 aw_work WIN
  sess_dirs "${ses}"
  t1="$(bids_path "${ses}" "anat/${SUBJ}_${ses}_T1w.nii.gz")"
  [ -f "${t1}" ] || { echo "ERROR: 缺少 BIDS T1 ${t1}（先跑 bids）" >&2; return 1; }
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
  # 不用空数组 SEG_ARG（set -u 下 "${arr[@]}" 会报 unbound variable）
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

aw_file() {  # $1 = glob 模板（在 AW_DIR 下），取第一个
  ls ${AW_DIR}/$1 2>/dev/null | grep -v warp | head -1
}

# ---------------- 03：rest fMRI AP ----------------
step_fmri() {
  local ses="$1" rest run_id ep_in ep_out ANAT_SS WARP2STD AFF NLW
  sess_dirs "${ses}"
  read -r _ _ rest _ _ < <(ses_spec "${ses}")
  ep_in="$(bids_path "${ses}" "func/${SUBJ}_${ses}_task-rest_bold.nii.gz")"
  [ -f "${ep_in}" ] || { skip "无 rest BOLD ${ses}"; return 0; }
  [ -d "${AW_DIR}" ] || { echo "ERROR: 缺少 AW ${AW_DIR}（先跑 aw）" >&2; return 1; }
  run_id="${SUBJ}_${ses}.rest"
  if [ "${FORCE}" != "1" ] && ls "${FD}/${run_id}.results/errts"*.HEAD >/dev/null 2>&1; then
    skip "fMRI AP ${ses}"; return 0
  fi
  [ "${DRY_RUN}" = "1" ] && return 0

  ANAT_SS="$(aw_file '*_nsu.nii.gz')"
  WARP2STD="$(ls ${AW_DIR}/*_warp2std_nsu.nii.gz | head -1)"
  AFF="$(ls ${AW_DIR}/*_composite_linear_to_template.1D | head -1)"
  NLW="$(ls ${AW_DIR}/*_shft_WARP.nii.gz | head -1)"
  local BASE="${NMT_DIR}/NMT_v2.1_sym_05mm_SS.nii.gz"

  cd "${FD}"; mkdir -p work; cd work
  # 1) 去前 TR -> tshift -> 与 T1 同朝向
  3dTcat -overwrite -prefix epi_tcat.nii.gz "${ep_in}[${NT_RM}..\$]"
  3dTshift -overwrite -tzero 0 -quintic -prefix epi_tshift.nii.gz epi_tcat.nii.gz \
    || { log "WARNING: 3dTshift 失败，用 tcat"; cp -f epi_tcat.nii.gz epi_tshift.nii.gz; }
  reorient_t1_lpi epi_tshift.nii.gz "${FD}/work/epi_for_ap.nii.gz"

  cd "${FD}"
  [ -d "${run_id}.results" ] && mv "${run_id}.results" "${run_id}.results_OLD_$(date +%Y%m%d_%H%M%S)"
  afni_proc.py \
    -subj_id "${run_id}" \
    -dsets "${FD}/work/epi_for_ap.nii.gz" \
    -copy_anat "${ANAT_SS}" \
    -anat_has_skull no -anat_uniform_method none \
    -blocks align tlrc volreg blur mask scale regress \
    -radial_correlate_blocks tcat volreg -radial_correlate_opts -sphere_rad 14 \
    -tcat_remove_first_trs 0 \
    -align_unifize_epi local \
    -align_opts_aea -cost lpc+ZZ -giant_move -cmass cmass -feature_size 0.5 -partial_coverage \
    -tlrc_base "${BASE}" -tlrc_NL_warp \
    -tlrc_NL_warped_dsets "${WARP2STD}" "${AFF}" "${NLW}" \
    -volreg_align_to MIN_OUTLIER -volreg_align_e2a -volreg_tlrc_warp \
    -volreg_warp_dxyz "${FINAL_DXYZ}" -volreg_compute_tsnr yes \
    -blur_size "${BLUR_SIZE}" -mask_epi_anat yes \
    -regress_motion_per_run -regress_apply_mot_types demean deriv \
    -regress_censor_motion "${CEN_MOTION}" -regress_censor_outliers "${CEN_OUTLIERS}" \
    -regress_est_blur_errts -regress_est_blur_epits \
    -regress_run_clustsim no -html_review_style pythonic \
    -execute || log "WARNING: afni_proc 非零退出，检查 errts 是否生成"
  ls "${FD}/${run_id}.results/errts"*.HEAD >/dev/null
}

# ---------------- 04：ROI 功能连接（PP）----------------
step_pp() {
  local ses="$1" errts ff base name
  sess_dirs "${ses}"
  local run_id="${SUBJ}_${ses}.rest"
  errts="$(ls "${FD}/${run_id}.results/errts"*.HEAD 2>/dev/null | head -1 || true)"
  [ -n "${errts}" ] || { skip "PP 无 errts ${ses}"; return 0; }
  [ "${DRY_RUN}" = "1" ] && return 0
  cd "${PP}"
  3dcopy -overwrite "${errts}" "${PP}/errts.nii.gz"
  # GSR：全局信号（脑内平均）从每个体素回归掉 -> errts_gsr。
  # 全局慢波会把 FC 整体抬高（如 081026/ses-post2p5m mean_r=0.093），
  # 跨 session 比较绝对相关强度用 *_gsr.netcc。
  3dAutomask -overwrite -prefix "${PP}/msk.nii.gz" "${PP}/errts.nii.gz"
  3dmaskave -quiet -mask "${PP}/msk.nii.gz" "${PP}/errts.nii.gz" > "${PP}/gts.1D"
  3dTproject -overwrite -input "${PP}/errts.nii.gz" -ort "${PP}/gts.1D" -polort 0 \
    -prefix "${PP}/errts_gsr.nii.gz"
  for ff in CHARM_in_NMT_v2.1_sym_05mm.nii.gz D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz; do
    name="$(basename "${ff}" .nii.gz)"
    3dresample -overwrite -rmode NN -master "${PP}/errts.nii.gz" \
      -input "${NMT_DIR}/${ff}" -prefix "${PP}/${SUBJ}_${ses}_epi_${name}.nii.gz"
    3drefit -copytables "${NMT_DIR}/${ff}" "${PP}/${SUBJ}_${ses}_epi_${name}.nii.gz" || true
    3dNetCorr -overwrite -allow_roi_zeros -push_thru_many_zeros -fish_z \
      -inset "${PP}/errts.nii.gz" -in_rois "${PP}/${SUBJ}_${ses}_epi_${name}.nii.gz" \
      -prefix "${PP}/${SUBJ}_${ses}_${name}"
    3dNetCorr -overwrite -allow_roi_zeros -push_thru_many_zeros -fish_z \
      -inset "${PP}/errts_gsr.nii.gz" -in_rois "${PP}/${SUBJ}_${ses}_epi_${name}.nii.gz" \
      -prefix "${PP}/${SUBJ}_${ses}_${name}_gsr"
  done
}

# ---------------- 05：DWI MRtrix ----------------
step_dwi() {
  local ses="$1" dwi_nii bval bvec aw_ok
  sess_dirs "${ses}"
  dwi_nii="$(bids_path "${ses}" "dwi/${SUBJ}_${ses}_dwi.nii.gz")"
  bval="${dwi_nii%.nii.gz}.bval"; bvec="${dwi_nii%.nii.gz}.bvec"
  [ -f "${dwi_nii}" ] || { skip "无 DWI ${ses}"; return 0; }
  if [ "${FORCE}" != "1" ] && [ -f "${DWI}/fod_wm_norm.mif" ] && [ -f "${DWI}/dti_fa.nii.gz" ]; then
    skip "DWI ${ses}"; return 0
  fi
  [ "${DRY_RUN}" = "1" ] && return 0
  mrconvert -version >/dev/null 2>&1 || {
    echo "ERROR: mrconvert 无法运行（libstdc++/GCC 冲突？）" >&2; return 1; }
  cd "${DWI}"
  log "DWI ${ses}: denoise -> unring -> bias -> mask -> tensor -> CSD"
  mrconvert "${dwi_nii}" dwi_raw.mif -fslgrad "${bvec}" "${bval}" -force \
    || { echo "ERROR: mrconvert 失败 ${ses}" >&2; return 1; }
  [ -f dwi_raw.mif ] || { echo "ERROR: 未生成 dwi_raw.mif ${ses}" >&2; return 1; }
  dwidenoise dwi_raw.mif dwi_denoised.mif -noise dwi_noise.mif -force \
    || { echo "ERROR: dwidenoise 失败 ${ses}" >&2; return 1; }
  mrdegibbs dwi_denoised.mif dwi_unring.mif -force
  local bias_in=dwi_unring.mif
  if [ "${SKIP_EDDY}" != "1" ]; then
    log "WARNING: SKIP_EDDY=0 时需要设置 DWI_PE_DIR/DWI_READOUT_TIME，此处未内置"
  fi
  dwibiascorrect ants "${bias_in}" dwi_bias.mif -bias bias_field.mif -force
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
  # 清理可再生中间文件（与 05 一致）
  rm -f dwi_raw.mif dwi_denoised.mif dwi_unring.mif dwi_noise.mif b0s.mif fod_wm.mif fod_gm.mif \
        fod_csf.mif dti_tensor.mif dti_vec.mif bias_field.mif response_voxels.mif \
        dwi_mask_b0thr.mif dwi_mask_erode.mif dwi_mask_open.mif dwi_mask_cc.mif dwi_mask_dil.mif
}

# ---------------- 06：DWI QC + b0 -> T1 ----------------
step_qc() {
  local ses="$1" aff_t1 ANAT_SS AFF NLW
  sess_dirs "${ses}"
  [ -f "${DWI}/mean_b0.nii.gz" ] || { skip "QC 无 DWI ${ses}"; return 0; }
  [ -d "${AW_DIR}" ] || { echo "ERROR: 缺少 AW（先跑 aw）" >&2; return 1; }
  if [ "${FORCE}" != "1" ] && [ -f "${QC}/t12dwi.aff12.1D" ]; then skip "QC ${ses}"; return 0; fi
  [ "${DRY_RUN}" = "1" ] && return 0
  ANAT_SS="$(aw_file '*_nsu.nii.gz')"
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
  # 直接把 mean_b0 与 FA 送到 NMT（用于查看）
  AFF="$(ls ${AW_DIR}/*_composite_linear_to_template.1D | head -1)"
  NLW="$(ls ${AW_DIR}/*_shft_WARP.nii.gz | head -1)"
  3dNwarpApply -overwrite -nwarp "${NLW} ${AFF}" -source dti_fa_in_t1.nii.gz \
    -master "${NMT_DIR}/NMT_v2.1_sym_05mm_SS.nii.gz" -interp wsinc5 -prefix dti_fa_in_nmt.nii.gz
  echo "QC ${ses}: $(3dinfo -orient mean_b0_reor.nii.gz) ANAT_SS=${ANAT_SS}" | tee orient.txt
}

# ---------------- 07：iFOD2 纤维追踪 ----------------
step_track() {
  local ses="$1" tracks
  sess_dirs "${ses}"
  [ -f "${DWI}/fod_wm_norm.mif" ] || { skip "追踪无 FOD ${ses}"; return 0; }
  tracks="${DWI}/tracks_${N_SELECT}.tck"
  if [ "${FORCE}" != "1" ] && [ -f "${tracks}" ]; then skip "轨迹 ${ses} ${N_SELECT}"; return 0; fi
  [ "${DRY_RUN}" = "1" ] && return 0
  cd "${DWI}"
  mrcalc dti_fa.mif 0.2 -gt dwi_mask.mif -mult seed_wm.mif -force
  log "tckgen iFOD2 N=${N_SELECT} (${ses})"
  tckgen fod_wm_norm.mif "tracks_${N_SELECT}.tck" -algorithm iFOD2 \
    -seed_image seed_wm.mif -mask dwi_mask.mif -select "${N_SELECT}" \
    -cutoff 0.05 -minlength 3 -maxlength 150 -force
  tckmap "tracks_${N_SELECT}.tck" tdi.mif -template dti_fa.mif -force
  mrconvert tdi.mif tdi.nii.gz -force
  tckedit "tracks_${N_SELECT}.tck" tracks_view.tck -number "${N_VIEW}" -force
  tckinfo "tracks_${N_SELECT}.tck" > tckinfo.txt
  cat tckinfo.txt
}

# ---------------- 09：结构连接组 ----------------
step_conn() {
  local ses="$1" tracks ATLAS_T1 CONN_PY
  sess_dirs "${ses}"
  tracks="${DWI}/tracks_${N_SELECT}.tck"
  [ -f "${tracks}" ] || { skip "连接组无轨迹 ${ses}"; return 0; }
  [ -f "${QC}/t12dwi.aff12.1D" ] || { echo "ERROR: 先跑 qc" >&2; return 1; }
  [ "${DRY_RUN}" = "1" ] && return 0
  mkdir -p "${CONN}"
  cd "${CONN}"

  # 图谱（AW 已经变换到受试者 T1 空间）-> 参考 -> DWI reor
  if [ "${ATLAS}" = "CHARM" ]; then
    ATLAS_T1="$(ls ${AW_DIR}/CHARM_in_*_anat.nii.gz 2>/dev/null | head -1 || true)"
  else
    ATLAS_T1="$(ls ${AW_DIR}/D99_in_*_anat.nii.gz 2>/dev/null | head -1 || true)"
  fi
  if [ -z "${ATLAS_T1}" ] || [ ! -f "${ATLAS_T1}" ]; then
    echo "ERROR: ${ses} 缺少 AW 图谱（${ATLAS}_in_*_anat.nii.gz）于 ${AW_DIR}" >&2
    echo "  请先 FORCE=1 STEPS=aw 重跑该时间点的 animal_warper" >&2
    ls "${AW_DIR}" 2>/dev/null | head -30 >&2 || true
    return 1
  fi
  if [ "${ATLAS}" = "CHARM" ]; then
    3dTcat -overwrite -prefix atlas_t1.nii.gz "${ATLAS_T1}[${ATLAS_LEVEL}]" \
      || { echo "ERROR: 3dTcat atlas 失败" >&2; return 1; }
  else
    3dcopy -overwrite "${ATLAS_T1}" atlas_t1.nii.gz \
      || { echo "ERROR: 3dcopy atlas 失败" >&2; return 1; }
  fi
  3dAllineate -overwrite -base "${QC}/mean_b0_reor.nii.gz" -source atlas_t1.nii.gz \
    -1Dmatrix_apply "${QC}/t12dwi.aff12.1D" -prefix nodes_reor.nii.gz -master BASE -final NN \
    || { echo "ERROR: atlas→DWI 失败" >&2; return 1; }
  [ -f nodes_reor.nii.gz ] || { echo "ERROR: 未生成 nodes_reor.nii.gz" >&2; return 1; }
  3dinfo -labeltable atlas_t1.nii.gz > atlas_labeltable.txt 2>/dev/null || true
  3dBrickStat -min -max -non-zero nodes_reor.nii.gz | tee nodes_reor_stats.txt

  # MRtrix 轨迹空间（与 09 相同的中间文件名，renumber 依赖它们）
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
    mrconvert "${f}.mif" "${f}.nii.gz" -datatype uint32 -force \
      || { echo "ERROR: 未生成 ${f}.nii.gz" >&2; return 1; }
  done
  echo "node_mask_mode=final" > node_mask_mode.txt

  # 按 ROI 重编号 + 保护小 ROI（09_connectome_renumber.py）-> 生成 nodes.nii.gz
  python3 "${SCRIPT_DIR}/09_connectome_renumber.py" "${CONN}" --min-voxels "${MIN_VOXELS}" \
    --min-voxels-protect 1 --protect-labels "${PROTECT_ROI_LABELS}" --protect-use-unmasked 1 \
    || { echo "ERROR: renumber 失败" >&2; return 1; }
  mrconvert nodes.nii.gz nodes.mif -datatype uint32 -force \
    || { echo "ERROR: 未生成 nodes.mif" >&2; return 1; }

  tck2connectome "${tracks}" nodes.mif connectome_count.csv \
    -assignment_radial_search "${RADIAL_SEARCH}" -symmetric -zero_diagonal \
    -out_assignments assignments.txt -force \
    || { echo "ERROR: tck2connectome count 失败" >&2; return 1; }
  tck2connectome "${tracks}" nodes.mif connectome_length.csv -scale_length -stat_edge sum \
    -assignment_radial_search "${RADIAL_SEARCH}" -symmetric -zero_diagonal -force
  tcksample "${tracks}" "${DWI}/dti_fa.mif" mean_fa_per_streamline.csv -stat_tck mean -force
  tcksample "${tracks}" "${DWI}/dti_md.mif" mean_md_per_streamline.csv -stat_tck mean -force
  tck2connectome "${tracks}" nodes.mif connectome_fa.csv -scale_file mean_fa_per_streamline.csv \
    -stat_edge mean -assignment_radial_search "${RADIAL_SEARCH}" -symmetric -zero_diagonal -force
  tck2connectome "${tracks}" nodes.mif connectome_md.csv -scale_file mean_md_per_streamline.csv \
    -stat_edge mean -assignment_radial_search "${RADIAL_SEARCH}" -symmetric -zero_diagonal -force

  [ -f connectome_count.csv ] || { echo "ERROR: 未生成 connectome_count.csv" >&2; return 1; }
  python3 - connectome_count.csv <<'PY' | tee connectome_summary.txt
import sys
import numpy as np
m = np.loadtxt(sys.argv[1], delimiter=",")
n = m.shape[0]
iu = np.triu_indices(n, k=1)
e = m[iu]
pos = e[e > 0]
print(f"matrix_shape: {m.shape}")
print(f"nonzero_edges: {pos.size}")
print(f"streamline_assignments_sum: {e.sum():.1f}")
print(f"edge_mean_nonzero: {pos.mean():.3f}" if pos.size else "edge_mean_nonzero: nan")
PY
  log "连接组完成: ${CONN}/connectome_count.csv"
}

# ---------------- 主流程 ----------------
main() {
  if [ "${DRY_RUN}" != "1" ]; then
    local miss=0 c
    for c in dcm2bids dcm2niix 3dinfo 3dAllineate 3dNwarpApply 3dNetCorr 3dresample 3dTcat 3dTshift \
             @animal_warper afni_proc.py mrconvert mrtransform mrcalc dwidenoise mrdegibbs dwibiascorrect \
             dwi2mask dwi2tensor tensor2metric dwi2response dwi2fod mtnormalise tckgen tckmap tckedit \
             tck2connectome tcksample python3; do
      if ! command -v "$c" >/dev/null 2>&1; then echo "ERROR: 缺少命令 $c" >&2; miss=1; fi
    done
    if [ "${miss}" != "0" ]; then
      echo "请检查: which mrconvert; ls -l \"\${MRTRIX_BIN:-\$HOME/software/mrtrix3/bin}/mrconvert\"" >&2
      echo "或: export MRTRIX_BIN=/home/l0009/software/mrtrix3/bin" >&2
      exit 1
    fi
  fi
  mkdir -p "${OUT_ROOT}"
  log "PROJ=${PROJ}  RAW_ROOT=${RAW_ROOT}  OUT_ROOT=${OUT_ROOT}  N_SELECT=${N_SELECT}  DRY_RUN=${DRY_RUN}"
  local ses rc=0
  for ses in ${SES_LIST}; do
    log "===== ${ses} ====="
    for st in ${STEPS}; do
      if [ "${DRY_RUN}" = "1" ] && [ "${st}" != "bids" ]; then continue; fi
      case "${st}" in
        bids)  step_bids "${ses}" ;;
        aw)    step_aw "${ses}" ;;
        fmri)  step_fmri "${ses}" && step_pp "${ses}" ;;
        dwi)   step_dwi "${ses}" ;;
        qc)    step_qc "${ses}" ;;
        track) step_track "${ses}" ;;
        conn)  step_conn "${ses}" ;;
        *) echo "ERROR: 未知步骤 ${st}" >&2; exit 1 ;;
      esac || { log "ERROR: ${ses} 步骤 ${st} 失败"; rc=1; break; }
    done
  done
  log "完成，退出码 ${rc}"
  exit "${rc}"
}

main "$@"
