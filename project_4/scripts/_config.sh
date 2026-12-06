# 猕猴 M-150222：AW + AP + PP + DTI（MRtrix + 连接组）
# 用 SES 切换时间点。输出在 E:/MRI/project_4/150222_<tag>/
#
#   SES=ses-pre bash project_4/scripts/00_dicom2nifti.sh
#   SES=ses-pre bash project_4/scripts/05_dwi_mrtrix.sh
#   SES=ses-pre bash project_4/scripts/06_dwi_qc_aw.sh
#   SES=ses-pre bash project_4/scripts/07_tractography.sh
#   SES=ses-pre bash project_4/scripts/09_connectome.sh

export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
ROOT="$(cd "${PROJ}/../" && pwd)"

SUBJ="${SUBJ:-sub-150222}"
SES="${SES:-ses-pre}"
REST_ID="${REST_ID:-${SUBJ}_${SES}.rest}"

# 序列名按 session 设默认；可用环境变量覆盖
case "${SES}" in
  ses-pre)
    RAW_SESS="${RAW_SESS:-${PROJ}/data/macaque/150222/术前/M-150222_PID-20240919-gyl_165153}"
    OUT_TAG="${OUT_TAG:-150222_pre}"
    T1_SERIES="${T1_SERIES:-t1_gre_fsp_3d_sag_1001}"
    REST_SERIES="${REST_SERIES:-epi_bold_cor_iso1.5_rs_401}"
    PA_SERIES="${PA_SERIES:-epi_bold_cor_iso1.5_PA_501}"
    DTI_SERIES="${DTI_SERIES:-epi_dti100_D1.2_B3000_cor_1501}"
    ;;
  ses-post1m)
    RAW_SESS="${RAW_SESS:-${PROJ}/data/macaque/150222/术后1个月/M-150222_PID-20241113-gyl-GXY_092037}"
    OUT_TAG="${OUT_TAG:-150222_post1m}"
    T1_SERIES="${T1_SERIES:-t1_gre_fsp_3d_sag_1001}"
    REST_SERIES="${REST_SERIES:-epi_bold_cor_iso1.5_rs_401}"
    PA_SERIES="${PA_SERIES:-epi_bold_cor_iso1.5_PA_501}"
    DTI_SERIES="${DTI_SERIES:-epi_dti100_D1.2_B3000_cor_1401}"
    ;;
  ses-post2p5m)
    RAW_SESS="${RAW_SESS:-${PROJ}/data/macaque/150222/术后2.5个月/M-150222_PID-20241227-gyl-GXY_115721}"
    OUT_TAG="${OUT_TAG:-150222_post2p5m}"
    T1_SERIES="${T1_SERIES:-t1_gre_fsp_3d_sag_1101}"
    REST_SERIES="${REST_SERIES:-epi_bold_cor_iso1.5_rs_501}"
    PA_SERIES="${PA_SERIES:-epi_bold_cor_iso1.5_PA_601}"
    DTI_SERIES="${DTI_SERIES:-epi_dti100_D1.2_B3000_cor_1301}"
    ;;
  ses-post5m)
    RAW_SESS="${RAW_SESS:-${PROJ}/data/macaque/150222/术后5个月/M-150222_PID-20250311-GXY-gyl_142527}"
    OUT_TAG="${OUT_TAG:-150222_post5m}"
    T1_SERIES="${T1_SERIES:-t1_gre_fsp_3d_sag_1101}"
    REST_SERIES="${REST_SERIES:-epi_bold_cor_iso1.5_rs_501}"
    PA_SERIES="${PA_SERIES:-epi_bold_cor_iso1.5_PA_601}"
    DTI_SERIES="${DTI_SERIES:-epi_dti100_D1.2_B3000_cor_1301}"
    ;;
  ses-post6m)
    RAW_SESS="${RAW_SESS:-${PROJ}/data/macaque/150222/术后6个月/M-150222_PID-20250414-GXY-gyl_093332}"
    OUT_TAG="${OUT_TAG:-150222_post6m}"
    T1_SERIES="${T1_SERIES:-t1_gre_fsp_3d_sag_1001}"
    REST_SERIES="${REST_SERIES:-epi_bold_cor_iso1.5_rs_401}"
    PA_SERIES="${PA_SERIES:-epi_bold_cor_iso1.5_PA_501}"
    DTI_SERIES="${DTI_SERIES:-epi_dti100_D1.2_B3000_cor_1301}"
    ;;
  ses-post9m)
    RAW_SESS="${RAW_SESS:-${PROJ}/data/macaque/150222/术后9个月/M-150222_PID-20250711-GXY-gyl_143756}"
    OUT_TAG="${OUT_TAG:-150222_post9m}"
    T1_SERIES="${T1_SERIES:-t1_gre_fsp_3d_sag_1001}"
    REST_SERIES="${REST_SERIES:-epi_bold_cor_iso1.5_rs_401}"
    PA_SERIES="${PA_SERIES:-epi_bold_cor_iso1.5_PA_501}"
    DTI_SERIES="${DTI_SERIES:-epi_dti100_D1.2_B3000_cor_1201}"
    ;;
  ses-post11m)
    RAW_SESS="${RAW_SESS:-${PROJ}/data/macaque/150222/术后11个月/M-150222_PID-20250917-GXY-gyl_142028}"
    OUT_TAG="${OUT_TAG:-150222_post11m}"
    T1_SERIES="${T1_SERIES:-t1_gre_fsp_3d_sag_901}"
    REST_SERIES="${REST_SERIES:-epi_bold_cor_iso1.5_rs_301}"
    PA_SERIES="${PA_SERIES:-epi_bold_cor_iso1.5_PA_401}"
    DTI_SERIES="${DTI_SERIES:-epi_dti100_D1.2_B3000_cor_1101}"
    ;;
  *)
    if [ -z "${RAW_SESS:-}" ] || [ -z "${OUT_TAG:-}" ]; then
      echo "ERROR: 未知 SES=${SES}，请设置 RAW_SESS 与 OUT_TAG（或扩展 _config.sh）" >&2
      return 1 2>/dev/null || exit 1
    fi
    T1_SERIES="${T1_SERIES:-t1_gre_fsp_3d_sag_1001}"
    REST_SERIES="${REST_SERIES:-epi_bold_cor_iso1.5_rs_401}"
    PA_SERIES="${PA_SERIES:-epi_bold_cor_iso1.5_PA_501}"
    DTI_SERIES="${DTI_SERIES:-epi_dti100_D1.2_B3000_cor_1501}"
    ;;
esac

OUT_BASH="${OUT_BASH:-/e/MRI/project_4/${OUT_TAG}}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_4/${OUT_TAG}}"
NIFTI_DIR="${OUT_BASH}/nifti"
ANAT_DIR="${OUT_BASH}/anat_aw"
DWI_ALIGN_DIR="${OUT_BASH}/dwi_align"   # 02：简易 b0→T1→NMT
DWI_DIR="${OUT_BASH}/dwi"               # 05–09：完整 MRtrix + 连接组
FUNC_DIR="${OUT_BASH}/func_rest"
PP_DIR="${OUT_BASH}/func_pp"
QC_DIR="${OUT_BASH}/qc"
LOG_DIR="${OUT_BASH}/logs"

DCM2NIIX="${DCM2NIIX:-${ROOT}/project_3/resources/dcm2niix_win/dcm2niix.exe}"
AFNI_IMAGE="${AFNI_IMAGE:-afni/afni_make_build}"
MRTRIX_IMAGE="${MRTRIX_IMAGE:-mrtrix3/mrtrix3:latest}"

# DTI（与 project_2/scripts_v5 V4.2 一致：默认无 eddy + tight mask）
SKIP_EDDY="${SKIP_EDDY:-1}"
MASK_THR_FRAC="${MASK_THR_FRAC:-0.50}"
MASK_OPEN_NPASS="${MASK_OPEN_NPASS:-3}"
N_SELECT="${N_SELECT:-1000000}"
N_VIEW="${N_VIEW:-20000}"
# 05 结束后删 raw/denoised/unring 等中间 mif，省磁盘（保留 bias/fod_norm/metrics）
CLEAN_DWI_INTERMEDIATE="${CLEAN_DWI_INTERMEDIATE:-1}"

ATLAS_BASH="${OUT_BASH}/atlas"
ATLAS_HOST="${OUT_HOST}/atlas"
NMT_BASH="${NMT_BASH:-${ATLAS_BASH}}"
NMT_HOST="${NMT_HOST:-${ATLAS_HOST}}"
NMT_DEMO_BASH="${NMT_DEMO_BASH:-${ROOT}/AFNI_learn/demo/MACAQUE_DEMO_REST/NMT_v2.1_sym/NMT_v2.1_sym_05mm}"
# 术前 atlas 副本，供其他 session 补齐
ATLAS_PRE_BASH="${ATLAS_PRE_BASH:-/e/MRI/project_4/150222_pre/atlas}"

SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT-RIP}"

NT_RM="${NT_RM:-2}"
BLUR_SIZE="${BLUR_SIZE:-2.0}"
FINAL_DXYZ="${FINAL_DXYZ:-1.25}"
CEN_MOTION="${CEN_MOTION:-0.1}"
CEN_OUTLIERS="${CEN_OUTLIERS:-0.02}"
B0_MAX="${B0_MAX:-50}"
FORCE="${FORCE:-0}"

docker_afni() {
  docker run --rm \
    -e OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}" \
    -e SUBJ="${SUBJ}" \
    -e SES="${SES}" \
    -e REST_ID="${REST_ID}" \
    -e SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT}" \
    -e NT_RM="${NT_RM}" \
    -e BLUR_SIZE="${BLUR_SIZE}" \
    -e FINAL_DXYZ="${FINAL_DXYZ}" \
    -e CEN_MOTION="${CEN_MOTION}" \
    -e CEN_OUTLIERS="${CEN_OUTLIERS}" \
    -e B0_MAX="${B0_MAX}" \
    -e ERRTS_STEM="${ERRTS_STEM:-}" \
    -e REUSE_DWI_ALIGN_FROM="${REUSE_DWI_ALIGN_FROM:-}" \
    -e DWI_QC_MIN_DICE="${DWI_QC_MIN_DICE:-0.10}" \
    -e N_SELECT="${N_SELECT}" \
    -e ATLAS="${ATLAS:-D99}" \
    -e ATLAS_LEVEL="${ATLAS_LEVEL:-0}" \
    -e NODE_MASK_MODE="${NODE_MASK_MODE:-final}" \
    -e NODE_MASK_DILATE="${NODE_MASK_DILATE:-0}" \
    -e PROTECT_USE_UNMASKED="${PROTECT_USE_UNMASKED:-1}" \
    -v "${OUT_HOST}:/opt/out" \
    -v "${NMT_HOST}:/opt/nmt:ro" \
    -w /opt/out \
    "${AFNI_IMAGE}" "$@"
}

docker_mrtrix() {
  docker run --rm \
    -e OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}" \
    -v "${OUT_HOST}:/opt/out" \
    -w /opt/out \
    "${MRTRIX_IMAGE}" "$@"
}

# Git Bash：路径转成 Windows Python 可识别
win_py_path() {
  local p="$1"
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -w "$p"
  else
    printf '%s' "$p"
  fi
}

mkdir_out() {
  mkdir -p "${NIFTI_DIR}" "${ANAT_DIR}" "${DWI_ALIGN_DIR}" "${DWI_DIR}" \
           "${FUNC_DIR}" "${PP_DIR}" "${QC_DIR}" "${LOG_DIR}" "${ATLAS_BASH}"
}

ensure_atlas() {
  local need=(
    NMT_v2.1_sym_05mm_SS.nii.gz
    NMT_v2.1_sym_05mm_brainmask.nii.gz
    CHARM_in_NMT_v2.1_sym_05mm.nii.gz
    D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz
  )
  # segmentation 可选：缺了只影响 AW 的 SEG follower，不影响 AP/PP
  local optional=(NMT_v2.1_sym_05mm_segmentation.nii.gz)
  local f src
  mkdir -p "${ATLAS_BASH}"
  for f in "${need[@]}"; do
    if [ -f "${ATLAS_BASH}/${f}" ]; then
      continue
    fi
    src=""
    if [ -f "${ANAT_DIR}/${SUBJ}_aw/${f}" ]; then
      src="${ANAT_DIR}/${SUBJ}_aw/${f}"
    elif [ -f "${ATLAS_PRE_BASH}/${f}" ]; then
      src="${ATLAS_PRE_BASH}/${f}"
    elif [ -f "${NMT_DEMO_BASH}/${f}" ]; then
      src="${NMT_DEMO_BASH}/${f}"
    fi
    if [ -z "${src}" ]; then
      echo "ERROR: 缺少图谱 ${f}（本 session atlas / AW / 术前 atlas / demo 都没有）" >&2
      return 1
    fi
    cp -n "${src}" "${ATLAS_BASH}/${f}"
  done
  for f in "${optional[@]}"; do
    if [ -f "${ATLAS_BASH}/${f}" ]; then
      continue
    fi
    src=""
    if [ -f "${ANAT_DIR}/${SUBJ}_aw/${f}" ]; then
      src="${ANAT_DIR}/${SUBJ}_aw/${f}"
    elif [ -f "${ATLAS_PRE_BASH}/${f}" ]; then
      src="${ATLAS_PRE_BASH}/${f}"
    elif [ -f "${NMT_DEMO_BASH}/${f}" ]; then
      src="${NMT_DEMO_BASH}/${f}"
    fi
    if [ -n "${src}" ]; then
      cp -n "${src}" "${ATLAS_BASH}/${f}"
    fi
  done
}
