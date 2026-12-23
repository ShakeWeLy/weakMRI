# 全局参数 + 公共函数；由每个 ssN 脚本 source。
# 本机（Git Bash + Docker）与服务器（原生 AFNI/MRtrix）共用：
# 找得到 3dinfo / mrconvert 就直接跑，否则进 Docker，且容器内路径与宿主一致。
set -euo pipefail
export MSYS_NO_PATHCONV=1

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJ="$(cd "${SRC}/.." && pwd)"

# ---- 路径（可用环境变量覆盖）----
BIDS_ROOT="${BIDS_ROOT:-${PROJ}/data/bids}"
RAW_ROOT="${RAW_ROOT:-${PROJ}/data/raw}"
OUT_ROOT="${OUT_ROOT:-${PROJ}/output}"
ATLAS_DIR="${ATLAS_DIR:-${PROJ}/atlas/NMT_v2.1_sym_05mm}"
PY="${PY:-python}"
DCM2BIDS="${DCM2BIDS:-dcm2bids}"
AFNI_IMAGE="${AFNI_IMAGE:-afni/afni_make_build}"
MRTRIX_IMAGE="${MRTRIX_IMAGE:-mrtrix3/mrtrix3:latest}"
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}"

# ---- 模板 / 图谱 ----
NMT="${ATLAS_DIR}/NMT_v2.1_sym_05mm_SS.nii.gz"
NMT_MASK="${ATLAS_DIR}/NMT_v2.1_sym_05mm_brainmask.nii.gz"
NMT_SEG="${ATLAS_DIR}/NMT_v2.1_sym_05mm_segmentation.nii.gz"

# ---- 处理参数 ----
ORIENT_REFIT="${ORIENT_REFIT-RIP}"   # 线圈摆位导致的轴置换；空=不 refit
AW_MIN_DICE="${AW_MIN_DICE:-0.85}"   # 低于此值视为 AW 剥颅失败，自动预剥颅重跑
NT_RM="${NT_RM:-2}"
BLUR_SIZE="${BLUR_SIZE:-2.0}"
FINAL_DXYZ="${FINAL_DXYZ:-1.25}"
CEN_MOTION="${CEN_MOTION:-0.1}"
CEN_OUTLIERS="${CEN_OUTLIERS:-0.02}"
SKIP_EDDY="${SKIP_EDDY:-1}"
MASK_THR_FRAC="${MASK_THR_FRAC:-0.50}"
MASK_OPEN_NPASS="${MASK_OPEN_NPASS:-3}"
N_SELECT="${N_SELECT:-1000000}"
ATLAS="${ATLAS:-D99}"                # SC 节点图谱：D99 | CHARM
ATLAS_LEVEL="${ATLAS_LEVEL:-0}"
DWI_MIN_DICE="${DWI_MIN_DICE:-0.10}"
FORCE="${FORCE:-0}"

# ---- 受试者 / session ----
SUBJ="${SUBJ:?需要 SUBJ，如 SUBJ=100308}"
SES="${SES:?需要 SES，如 SES=ses-pre}"
SUBJ="${SUBJ#sub-}"
SUB="sub-${SUBJ}"
BIDS="${BIDS_ROOT}/${SUB}/${SES}"
OUT="${OUT_ROOT}/${SUBJ}/${SES}"
AW="${OUT}/anat_aw"
FUNC="${OUT}/func_rest"
PP="${OUT}/func_pp"
DWI="${OUT}/dwi"
REG="${DWI}/align_t1"
CONN="${DWI}/connectome"
QC="${OUT}/qc"
mkdir -p "${OUT}/logs" "${QC}"

# ---- 公共函数 ----
log()  { echo "[$(date '+%F %T')] ${SUBJ}/${SES} $*"; }
die()  { echo "ERROR: $*" >&2; exit 1; }
need() { for f in "$@"; do [ -e "$f" ] || die "缺少 $f"; done; }
done_or_force() { [ "${FORCE}" != "1" ] && [ -e "$1" ] && { log "[跳过] 已有 $1"; exit 0; }; return 0; }

_hostpath() { command -v cygpath >/dev/null 2>&1 && cygpath -m "$1" || echo "$1"; }
_docker() {
  local img=$1; shift
  local mounts=() d
  for d in "${PROJ}" "${BIDS_ROOT}" "${OUT_ROOT}" "${ATLAS_DIR}"; do
    mkdir -p "$d"; mounts+=(-v "$(_hostpath "$d"):$d")
  done
  # AFNI 镜像的 start.sh 会往 stdout 打 "Executing the command"，污染 > file.1D / $(...)
  local ep=(); [ "${img}" = "${AFNI_IMAGE}" ] && ep=(--entrypoint "")
  docker run --rm "${ep[@]}" -e OMP_NUM_THREADS -e AFNI_COMPRESSOR=GZIP -e MPLBACKEND=Agg \
    "${mounts[@]}" -w "$(pwd)" "${img}" "$@"
}
afni()   { if command -v 3dinfo    >/dev/null 2>&1; then "$@"; else _docker "${AFNI_IMAGE}" "$@"; fi; }
mrtrix() { if command -v mrconvert >/dev/null 2>&1; then "$@"; else _docker "${MRTRIX_IMAGE}" "$@"; fi; }

# deoblique → LPI →（refit ORIENT_REFIT → LPI），T1/EPI/DWI 用同一规则
reorient() {
  local in=$1 out=$2 tmp="${2%.nii.gz}"
  afni 3dWarp -overwrite -deoblique -prefix "${tmp}_deob.nii.gz" "${in}"
  afni 3dresample -overwrite -orient LPI -prefix "${tmp}_lpi.nii.gz" -input "${tmp}_deob.nii.gz"
  [ -n "${ORIENT_REFIT}" ] && afni 3drefit -orient "${ORIENT_REFIT}" "${tmp}_lpi.nii.gz"
  afni 3dresample -overwrite -orient LPI -prefix "${out}" -input "${tmp}_lpi.nii.gz"
  rm -f "${tmp}_deob.nii.gz" "${tmp}_lpi.nii.gz"
}

# dice A B → 打印 2|A∩B|/(|A|+|B|)（两者需同网格）
lastnum() { tr -d '\r' | awk 'NF{v=$NF} END{print v}'; }

dice() {
  local ov na nb
  ov=$(afni 3dBrickStat -non-zero -count -mask "$1" "$2" | lastnum)
  na=$(afni 3dBrickStat -non-zero -count "$1" | lastnum)
  nb=$(afni 3dBrickStat -non-zero -count "$2" | lastnum)
  awk -v o="$ov" -v a="$na" -v b="$nb" 'BEGIN{printf "%.4f", 2*o/(a+b)}'
}

# 宿主 python 需要 Windows 路径
pypath() { _hostpath "$1"; }
