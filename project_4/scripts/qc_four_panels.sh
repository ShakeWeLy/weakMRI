#!/usr/bin/env bash
# 生成 4 张 PPT 风格 QC 图（最新对齐结果）：
#   1) T1 on NMT        qc/anat_t1_on_nmt.{axi,cor,sag}.png
#   2) EPI on NMT       qc/epi_on_nmt.{axi,cor,sag}.png   （附 qc/epi_on_t1.* 验证）
#   3) FA on T1         dwi/align_aw/qc_fa_on_t1.{axi,cor,sag}.png
#   4) b0 in T1         dwi/align_aw/qc_b0_on_t1.{axi,cor,sag}.png
#
# 用法:
#   SUBJ=sub-100308 SES=ses-post5m OUT_TAG=100308/ses-post5m bash project_4/scripts/qc_four_panels.sh
set -euo pipefail
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

PY="${PY:-/f/MRI/.tmp_ppt_venv/Scripts/python.exe}"
EPI_BIDS="${EPI_BIDS:-${ROOT}/project_4/data/bids/${SUBJ}/${SES}/func/${SUBJ}_${SES}_task-rest_bold.nii.gz}"
FUNC="${FUNC_DIR}"
QC="${QC_DIR}"

[ -f "${EPI_BIDS}" ] || { echo "ERROR: 缺少 REST BOLD: ${EPI_BIDS}" >&2; exit 1; }
[ -f "${DWI_DIR}/align_aw/mean_b0_in_t1.nii.gz" ] || {
  echo "ERROR: 缺少 mean_b0_in_t1，请先跑 06c_dwi2t1_autofix.sh" >&2; exit 1; }
mkdir -p "${FUNC}" "${QC}"

# ---- 1) host：平均 EPI（原始世界坐标，容器内做与 01 相同的朝向链）----
if [ ! -f "${FUNC}/epi_mean_raw.nii.gz" ]; then
  "${PY}" "$(cygpath -w "${SCRIPT_DIR}/mean_epi.py")" \
    "$(cygpath -w "${EPI_BIDS}")" "$(cygpath -w "${FUNC}/epi_mean_raw.nii.gz")"
fi

# ---- 2) 容器内：四张图 ----
cp -f "${SCRIPT_DIR}/_inner_four_panels.sh" "${QC}/_inner_four_panels.sh"
docker_afni bash /opt/out/qc/_inner_four_panels.sh

# ---- 2b) T1 on NMT 轮廓线版（青线=模板脑边界；图注 Dice/cap/cover，防"看着还行"错觉）----
WARP_SS=$(ls "${ANAT_DIR}/${SUBJ}_aw"/*_warp2std_nsu.nii.gz 2>/dev/null | head -1)
if [ -n "${WARP_SS}" ]; then
  "${PY}" "$(win_py_path "${SCRIPT_DIR}/qc_t1_on_nmt_contour.py")" \
    --warped "$(win_py_path "${WARP_SS}")" \
    --template "$(win_py_path "${NMT_BASH}/NMT_v2.1_sym_05mm_SS.nii.gz")" \
    --brainmask "$(win_py_path "${NMT_BASH}/NMT_v2.1_sym_05mm_brainmask.nii.gz")" \
    --label "${SUBJ} ${SES}" \
    --out "$(win_py_path "${QC}/anat_t1_on_nmt_contour.png")" \
    || echo "WARN: anat_t1_on_nmt_contour 生成失败"
fi

echo ""
echo "四张图（axi/cor/sag 三视角各一套）:"
echo "  1) T1 on NMT : ${QC}/anat_t1_on_nmt.axi.png"
echo "  2) EPI on NMT: ${QC}/epi_on_nmt.axi.png      (验证: ${QC}/epi_on_t1.axi.png)"
echo "  3) FA on T1  : ${DWI_DIR}/align_aw/qc_fa_on_t1.axi.png"
echo "  4) b0 in T1  : ${DWI_DIR}/align_aw/qc_b0_on_t1.axi.png"
