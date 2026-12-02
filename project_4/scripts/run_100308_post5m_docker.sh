#!/usr/bin/env bash
# 本地 Docker：100308 ses-post5m 从 BIDS 重跑 AW → DWI → DWI-T1 QC（+ 可选 track/conn）
# 解决服务器上 Dice≈0 / mask_in_t1 几乎为空的问题。
#
#   export MSYS_NO_PATHCONV=1
#   bash project_4/scripts/run_100308_post5m_docker.sh
#   STEPS="aw dwi qc" bash ...
#   SESSION_ORIENT_REFIT= STEPS="qc" bash ...   # 对齐差时关掉 RIP 再跑 QC
set -euo pipefail
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"

export SUBJ="${SUBJ:-sub-100308}"
export SES="${SES:-ses-post5m}"
export OUT_TAG="${OUT_TAG:-100308_post5m}"
export RAW_SESS="${RAW_SESS:-${PROJ}/data/bids/${SUBJ}/${SES}}"  # 占位，避免 _config 报错
export N_SELECT="${N_SELECT:-1000000}"
export FORCE="${FORCE:-1}"
export CLEAN_DWI_INTERMEDIATE="${CLEAN_DWI_INTERMEDIATE:-1}"
# 默认仍 RIP；若 QC Dice 仍极低可 SESSION_ORIENT_REFIT= 重跑 STEPS=qc
export SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT-RIP}"
# 图谱：优先工程内 atlas（ensure_atlas 会拷到 OUT/atlas）
export ATLAS_PRE_BASH="${ATLAS_PRE_BASH:-${PROJ}/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm}"

STEPS="${STEPS:-aw dwi qc}"
BIDS_SES="${BIDS_SES:-${PROJ}/data/bids/${SUBJ}/${SES}}"
OUT_HOST="e:/MRI/project_4/${OUT_TAG}"
OUT_BASH="/e/MRI/project_4/${OUT_TAG}"

log() { echo "[$(date '+%F %T')] $*"; }

if [ ! -f "${BIDS_SES}/anat/${SUBJ}_${SES}_T1w.nii.gz" ]; then
  echo "ERROR: 缺少 BIDS T1: ${BIDS_SES}/anat/${SUBJ}_${SES}_T1w.nii.gz" >&2
  exit 1
fi
if [ ! -f "${BIDS_SES}/dwi/${SUBJ}_${SES}_dwi.nii.gz" ]; then
  echo "ERROR: 缺少 BIDS DWI: ${BIDS_SES}/dwi/${SUBJ}_${SES}_dwi.nii.gz" >&2
  exit 1
fi

mkdir -p "${OUT_BASH}/nifti" "${OUT_BASH}/logs"
log "SUBJ=${SUBJ} SES=${SES} OUT=${OUT_HOST}"
log "STEPS=${STEPS} N_SELECT=${N_SELECT} FORCE=${FORCE} ORIENT_REFIT=${SESSION_ORIENT_REFIT:-none}"

# 把 BIDS 链到脚本期望的 nifti 命名
link_or_copy() {
  local src="$1" dst="$2"
  if [ -f "${dst}" ] && [ "${FORCE}" != "1" ]; then
    return 0
  fi
  rm -f "${dst}"
  # Windows 下硬链/符号链对跨盘不稳，直接 cp
  cp -f "${src}" "${dst}"
  log "  nifti <- $(basename "${src}")"
}

link_or_copy "${BIDS_SES}/anat/${SUBJ}_${SES}_T1w.nii.gz" "${OUT_BASH}/nifti/${SUBJ}_${SES}_T1w.nii.gz"
link_or_copy "${BIDS_SES}/dwi/${SUBJ}_${SES}_dwi.nii.gz" "${OUT_BASH}/nifti/${SUBJ}_${SES}_dwi.nii.gz"
link_or_copy "${BIDS_SES}/dwi/${SUBJ}_${SES}_dwi.bval" "${OUT_BASH}/nifti/${SUBJ}_${SES}_dwi.bval"
link_or_copy "${BIDS_SES}/dwi/${SUBJ}_${SES}_dwi.bvec" "${OUT_BASH}/nifti/${SUBJ}_${SES}_dwi.bvec"
# json 可选
if [ -f "${BIDS_SES}/anat/${SUBJ}_${SES}_T1w.json" ]; then
  cp -f "${BIDS_SES}/anat/${SUBJ}_${SES}_T1w.json" "${OUT_BASH}/nifti/" || true
fi
if [ -f "${BIDS_SES}/dwi/${SUBJ}_${SES}_dwi.json" ]; then
  cp -f "${BIDS_SES}/dwi/${SUBJ}_${SES}_dwi.json" "${OUT_BASH}/nifti/" || true
fi

run_step() {
  local name="$1"
  log ">>> ${name}"
  bash "${SCRIPT_DIR}/${name}"
}

for st in ${STEPS}; do
  case "${st}" in
    aw)  run_step 01_t1_animal_warper.sh ;;
    dwi) run_step 05_dwi_mrtrix.sh ;;
    qc)  run_step 06_dwi_qc_aw.sh ;;
    track) run_step 07_tractography.sh ;;
    conn) run_step 09_connectome.sh ;;
    *) echo "ERROR: 未知步骤 ${st}" >&2; exit 1 ;;
  esac
done

log "==== 完成 ===="
if [ -f "${OUT_BASH}/qc/anat_dice.txt" ]; then
  log "anat_dice=$(cat "${OUT_BASH}/qc/anat_dice.txt")"
fi
if [ -f "${OUT_BASH}/dwi/align_aw/dice_dwi_t1.txt" ]; then
  log "dwi_t1:"
  cat "${OUT_BASH}/dwi/align_aw/dice_dwi_t1.txt"
fi
ls -lah "${OUT_BASH}/dwi/align_aw/dwi2t1.aff12.1D" \
        "${OUT_BASH}/dwi/align_aw/dwi_mask_in_t1_bin.nii.gz" \
        "${OUT_BASH}/dwi/mean_b0.nii.gz" 2>/dev/null || true
