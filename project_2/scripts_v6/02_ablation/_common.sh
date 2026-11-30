# 02_animal_warper 朝向/配准消融：共享环境
# 输出: ${OUT_HOST}/${SUBJ}/${SES}/anat_aw_ablation/<step>/
#
#   SUBJ=sub-16093 SES=ses-01 bash scripts_v5/02_ablation/00_base.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
V5_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROJ="$(cd "${V5_DIR}/.." && pwd)"
# shellcheck source=../_config.sh
source "${V5_DIR}/_config.sh"

AB_ROOT_REL="${OUT_ROOT}/${SUBJ}/${SES}/anat_aw_ablation"
AB_ROOT_HOST="${OUT_HOST}/${SUBJ}/${SES}/anat_aw_ablation"

ablation_setup() {
  local step="$1"
  ensure_v5_dirs
  resolve_t1
  AB_STEP="${step}"
  AB_REL="${AB_ROOT_REL}/${step}"
  AB_HOST="${AB_ROOT_HOST}/${step}"
  mkdir -p "${AB_HOST}" "${AB_ROOT_HOST}"

  SS="${NMT_HOST}/NMT_v2.1_sym_05mm/NMT_v2.1_sym_05mm_SS.nii.gz"
  if [ ! -f "${SS}" ]; then
    echo "ERROR: 未找到 NMT v2.1: ${SS}" >&2
    exit 1
  fi
  if [ -z "${T1_HOST}" ] || [ ! -f "${T1_HOST}" ]; then
    echo "ERROR: 缺少 T1w: ${PROJ}/data/${SUBJ}/${SES}/anat/" >&2
    exit 1
  fi

  echo "==== ablation ${step} | ${SUBJ} ${SES} ===="
  echo "T1: ${T1_HOST}"
  echo "输出: ${AB_HOST}"
}

# 统一 QC：T1 underlay + NMT overlay，固定视角便于横向对比
# 参数: ULAY_REL（容器内相对 PROJ 的路径，或 /opt/workspace/...） LABEL
qc_t1_vs_nmt() {
  local ulay="$1"
  local prefix="$2"
  @chauffeur_afni -ulay "${ulay}" -olay "${BASE:-/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm/NMT_v2.1_sym_05mm_SS.nii.gz}" \
    -prefix "${prefix}" \
    -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
    -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
}
