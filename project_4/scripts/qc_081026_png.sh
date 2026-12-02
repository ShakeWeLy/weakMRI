#!/usr/bin/env bash
# 081026 结果 QC 出图（无 Xvfb：用 Python 生成 PNG）
# 1) AW T1↔NMT  2) fMRI EPI↔T1  3) DWI b0/FA↔T1  4) 连接组热图
#
# 用法:
#   bash project_4/scripts/qc_081026_png.sh
#   SES_LIST="ses-pre ses-post1m" bash project_4/scripts/qc_081026_png.sh
#   DO_CONN=0 bash project_4/scripts/qc_081026_png.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJ="${PROJ:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
OUT_ROOT="${OUT_ROOT:-${PROJ}/output/081026}"
NMT_DIR="${NMT_DIR:-${PROJ}/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm}"
SUBJ="${SUBJ:-sub-081026}"
SES_LIST="${SES_LIST:-ses-pre ses-post1m ses-post2p5m ses-post5m ses-post6m ses-post9m}"
DO_AW="${DO_AW:-1}"
DO_FMRI="${DO_FMRI:-1}"
DO_DWI="${DO_DWI:-1}"
DO_CONN="${DO_CONN:-1}"
DO_FC="${DO_FC:-1}"          # 皮尔逊相关矩阵（.netcc → PNG）
FORCE="${FORCE:-0}"

OVERLAY_PY="${SCRIPT_DIR}/qc_overlay_png.py"
CONN_PY="${SCRIPT_DIR}/qc_connectome.py"
NETCC_PY="${SCRIPT_DIR}/qc_netcc_png.py"

log() { echo "[$(date '+%F %T')] $*"; }
skip() { log "[跳过] $*"; }

need_py() {
  python3 - <<'PY' || { echo "ERROR: 需要 python3 + numpy + nibabel + pillow" >&2; exit 1; }
import numpy, nibabel
from PIL import Image
print("ok")
PY
  [ -f "${OVERLAY_PY}" ] || { echo "ERROR: 缺少 ${OVERLAY_PY}" >&2; exit 1; }
  # fMRI 的 AFNI HEAD→NIfTI 转换可选
  if ! command -v 3dAFNItoNIFTI >/dev/null 2>&1; then
    if command -v module >/dev/null 2>&1; then
      module load afni/25.0.11 2>/dev/null || true
    fi
  fi
}

overlay() {
  # overlay --ulay A [--olay B] --out prefix_or_png --title ...
  python3 "${OVERLAY_PY}" "$@" || log "WARN: 出图失败: $*"
}

first_file() {
  # pipefail 下 ls 无匹配会非 0，必须吞掉，否则整脚本退出
  # shellcheck disable=SC2086
  ls $1 2>/dev/null | head -1 || true
}

qc_aw() {
  local ses="$1" o aw nmt_ss warp nsu
  o="${OUT_ROOT}/${ses}/qc_png"
  aw="${OUT_ROOT}/${ses}/anat_aw/${SUBJ}_aw"
  mkdir -p "${o}"
  nmt_ss="${NMT_DIR}/NMT_v2.1_sym_05mm_SS.nii.gz"
  warp="$(first_file "${aw}/*_warp2std_nsu.nii.gz")"
  nsu="$(first_file "${aw}/*_anat_nsu.nii.gz")"
  [ -n "${warp}" ] && [ -f "${nmt_ss}" ] || { skip "AW 缺文件 ${ses}"; return 0; }

  if [ "${FORCE}" = "1" ] || [ ! -f "${o}/qc_aw_t1_on_nmt.png" ]; then
    log "AW PNG ${ses}"
    overlay --ulay "${warp}" --olay "${nmt_ss}" --out "${o}/qc_aw_t1_on_nmt.png" \
      --title "081026 ${ses} AW T1→NMT"
  else
    skip "AW 图已存在 ${ses}"
  fi
  if [ -n "${nsu}" ] && { [ "${FORCE}" = "1" ] || [ ! -f "${o}/qc_aw_t1_nsu.png" ]; }; then
    overlay --ulay "${nsu}" --out "${o}/qc_aw_t1_nsu.png" --title "081026 ${ses} T1 nsu"
  fi
}

qc_fmri() {
  local ses="$1" o aw nsu epi
  o="${OUT_ROOT}/${ses}/qc_png"
  aw="${OUT_ROOT}/${ses}/anat_aw/${SUBJ}_aw"
  mkdir -p "${o}"
  nsu="$(first_file "${aw}/*_anat_nsu.nii.gz")"
  epi="$(first_file "${OUT_ROOT}/${ses}/func_rest/${SUBJ}_${ses}.rest.results/vr_base*HEAD")"
  [ -n "${epi}" ] || epi="$(first_file "${OUT_ROOT}/${ses}/func_rest/${SUBJ}_${ses}.rest.results/final_epi*HEAD")"
  [ -n "${epi}" ] || epi="$(first_file "${OUT_ROOT}/${ses}/func_rest/${SUBJ}_${ses}.rest.results/errts*HEAD")"
  # AFNI HEAD 无 .nii；优先找同目录 nii/BRIK 对应，或用 func_pp / mean
  if [ -n "${epi}" ] && [[ "${epi}" == *.HEAD ]]; then
    local nii
    nii="${epi%.HEAD}.nii"
    [ -f "${nii}" ] || nii="${epi%+orig.HEAD}.nii.gz"
    [ -f "${nii}" ] || nii="$(first_file "${OUT_ROOT}/${ses}/func_rest/${SUBJ}_${ses}.rest.results/vr_base*.nii*")"
    [ -n "${nii}" ] && [ -f "${nii}" ] && epi="${nii}"
  fi
  # 仍是 HEAD：用 3dAFNItoNIFTI 临时转换
  if [ -n "${epi}" ] && [[ "${epi}" == *.HEAD ]]; then
    if command -v 3dAFNItoNIFTI >/dev/null 2>&1; then
      local tmp="${o}/_tmp_epi.nii.gz"
      3dAFNItoNIFTI -overwrite -prefix "${tmp%.nii.gz}" "${epi}[0]" 2>/dev/null \
        || 3dAFNItoNIFTI -overwrite -prefix "${tmp%.nii.gz}" "${epi}" 2>/dev/null || true
      [ -f "${tmp}" ] && epi="${tmp}"
      [ -f "${o}/_tmp_epi.nii" ] && { gzip -f "${o}/_tmp_epi.nii"; epi="${tmp}"; }
    fi
  fi
  [ -n "${nsu}" ] && [ -n "${epi}" ] && [[ "${epi}" != *.HEAD ]] \
    || { skip "fMRI 缺可用 NIfTI ${ses}"; return 0; }

  if [ "${FORCE}" = "1" ] || [ ! -f "${o}/qc_fmri_epi_on_t1.png" ]; then
    log "fMRI PNG ${ses}  epi=$(basename "${epi}")"
    overlay --ulay "${epi}" --olay "${nsu}" --ulay-vol 0 \
      --out "${o}/qc_fmri_epi_on_t1.png" --title "081026 ${ses} EPI on T1"
  else
    skip "fMRI 图已存在 ${ses}"
  fi
}

qc_dwi() {
  local ses="$1" o aw nsu qc
  o="${OUT_ROOT}/${ses}/qc_png"
  aw="${OUT_ROOT}/${ses}/anat_aw/${SUBJ}_aw"
  qc="${OUT_ROOT}/${ses}/dwi/align_aw"
  mkdir -p "${o}"
  nsu="$(first_file "${aw}/*_anat_nsu.nii.gz")"
  [ -n "${nsu}" ] || { skip "DWI QC 缺 T1 ${ses}"; return 0; }

  if [ -f "${qc}/mean_b0_in_t1.nii.gz" ]; then
    if [ "${FORCE}" = "1" ] || [ ! -f "${o}/qc_b0_on_t1.png" ]; then
      log "DWI b0 PNG ${ses}"
      overlay --ulay "${nsu}" --olay "${qc}/mean_b0_in_t1.nii.gz" \
        --out "${o}/qc_b0_on_t1.png" --title "081026 ${ses} b0 on T1"
    else skip "b0 图已存在 ${ses}"; fi
  else skip "无 mean_b0_in_t1 ${ses}"; fi

  if [ -f "${qc}/dti_fa_in_t1.nii.gz" ]; then
    if [ "${FORCE}" = "1" ] || [ ! -f "${o}/qc_fa_on_t1.png" ]; then
      log "DWI FA PNG ${ses}"
      overlay --ulay "${nsu}" --olay "${qc}/dti_fa_in_t1.nii.gz" \
        --out "${o}/qc_fa_on_t1.png" --title "081026 ${ses} FA on T1"
    else skip "FA 图已存在 ${ses}"; fi
  else skip "无 dti_fa_in_t1 ${ses}"; fi

  if [ -f "${qc}/dwi_mask_in_t1_bin.nii.gz" ]; then
    if [ "${FORCE}" = "1" ] || [ ! -f "${o}/qc_dwimask_on_t1.png" ]; then
      log "DWI mask PNG ${ses}"
      overlay --ulay "${nsu}" --olay "${qc}/dwi_mask_in_t1_bin.nii.gz" \
        --out "${o}/qc_dwimask_on_t1.png" --title "081026 ${ses} DWI mask on T1"
    fi
  fi
}

qc_fc() {
  local ses="$1" pp f stem outp
  pp="${OUT_ROOT}/${ses}/func_pp"
  [ -d "${pp}" ] || { skip "无 func_pp ${ses}"; return 0; }
  [ -f "${NETCC_PY}" ] || { skip "无 qc_netcc_png.py"; return 0; }
  shopt -s nullglob
  local files=( "${pp}"/*.netcc )
  shopt -u nullglob
  [ ${#files[@]} -gt 0 ] || { skip "无 .netcc ${ses}"; return 0; }
  for f in "${files[@]}"; do
    stem="$(basename "${f}" .netcc)"
    # 文件名缩短：保留 CHARM/D99 + 层级
    if [[ "${stem}" == *CHARM* ]]; then
      outp="${pp}/qc_fc_CHARM_${stem##*_}.png"
    elif [[ "${stem}" == *D99* ]]; then
      outp="${pp}/qc_fc_D99.png"
    else
      outp="${pp}/qc_fc_${stem}.png"
    fi
    if [ "${FORCE}" != "1" ] && [ -f "${outp}" ]; then
      skip "FC 图已存在 $(basename "${outp}")"; continue
    fi
    log "FC PNG ${ses} <- $(basename "${f}")"
    python3 "${NETCC_PY}" --netcc "${f}" --out "${outp}" \
      --title "081026 ${ses} Pearson CC" \
      || log "WARN: FC 出图失败 ${f}"
  done
}

qc_conn() {
  local ses="$1" dwi conn
  dwi="${OUT_ROOT}/${ses}/dwi"
  conn="${dwi}/connectome"
  [ -f "${conn}/connectome_count.csv" ] || { skip "无连接组 ${ses}"; return 0; }
  [ -f "${CONN_PY}" ] || { skip "无 qc_connectome.py"; return 0; }
  [ -f "${conn}/nodes.nii.gz" ] && [ -f "${dwi}/dti_fa.nii.gz" ] \
    || { skip "连接组缺 nodes/FA ${ses}"; return 0; }
  if [ "${FORCE}" != "1" ] && [ -f "${conn}/qc_connectome.png" ]; then
    skip "连接组图已存在 ${ses}"; return 0
  fi
  log "连接组 PNG ${ses}"
  python3 "${CONN_PY}" \
    --connectome "${conn}/connectome_count.csv" \
    --nodes "${conn}/nodes.nii.gz" \
    --fa "${dwi}/dti_fa.nii.gz" \
    --labels "${conn}/nodes_labels.tsv" \
    --title "081026 ${ses}" \
    --out "${conn}/qc_connectome.png" \
    || log "WARN: 连接组出图失败 ${ses}"
}

# 同步到与 100308/150222 相同的标准路径，便于 pack / PPT 读取
sync_std_paths() {
  local ses="$1"
  local o="${OUT_ROOT}/${ses}/qc_png"
  local qc="${OUT_ROOT}/${ses}/qc"
  local al="${OUT_ROOT}/${ses}/dwi/align_aw"
  mkdir -p "${qc}" "${al}"
  # AW / fMRI → qc/
  [ -f "${o}/qc_aw_t1_on_nmt.png" ] && cp -f "${o}/qc_aw_t1_on_nmt.png" "${qc}/anat_t1_on_nmt.axi.png"
  [ -f "${o}/qc_fmri_epi_on_t1.png" ] && cp -f "${o}/qc_fmri_epi_on_t1.png" "${qc}/func_epi_t1_before_ap.axi.png"
  # DWI → align_aw/
  [ -f "${o}/qc_b0_on_t1.png" ] && cp -f "${o}/qc_b0_on_t1.png" "${al}/qc_b0_on_t1.axi.png"
  [ -f "${o}/qc_fa_on_t1.png" ] && cp -f "${o}/qc_fa_on_t1.png" "${al}/qc_fa_on_t1.axi.png"
  [ -f "${o}/qc_dwimask_on_t1.png" ] && cp -f "${o}/qc_dwimask_on_t1.png" "${al}/qc_dwimask_on_t1.axi.png"
  log "已同步标准路径 ${ses}: qc/ + dwi/align_aw/"
}

main() {
  need_py
  log "OUT_ROOT=${OUT_ROOT}  SES_LIST=${SES_LIST}"
  log "DO_AW=${DO_AW} DO_FMRI=${DO_FMRI} DO_DWI=${DO_DWI} DO_CONN=${DO_CONN} DO_FC=${DO_FC}"
  local ses
  for ses in ${SES_LIST}; do
    log "===== ${ses} ====="
    [ -d "${OUT_ROOT}/${ses}" ] || { skip "无输出目录 ${ses}"; continue; }
    [ "${DO_AW}" = "1" ] && qc_aw "${ses}"
    [ "${DO_FMRI}" = "1" ] && qc_fmri "${ses}"
    [ "${DO_DWI}" = "1" ] && qc_dwi "${ses}"
    [ "${DO_FC}" = "1" ] && qc_fc "${ses}"
    [ "${DO_CONN}" = "1" ] && qc_conn "${ses}"
    sync_std_paths "${ses}"
  done
  log "完成。PNG 列表:"
  find "${OUT_ROOT}" -type f \( -name 'qc_*.png' -o -name 'anat_t1_on_nmt*.png' -o -name 'qc_fa_on_t1*.png' \) 2>/dev/null | sort
}

main "$@"
