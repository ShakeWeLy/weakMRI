#!/usr/bin/env bash
# 01b：针对 "AW skull-strip 残缺 → T1→NMT 覆盖差" 的修复与重跑。
#
# 背景（100308/ses-post5m 异常）：
#   AW 的 skull-strip 失败（掩膜 146cm³ 含头皮；nsu 含非脑组织）→
#   T1→NMT 配准被拖变形，warped T1 只盖住模板脑 ~60%，
#   anat_dice=0.75 是体积上限，不是位置错（COM 差 1.2mm、包含率 100%）。
#
# 做法：
#   1) 3dSkullStrip ∪ DWI b0 脑 mask → 可靠被试空间脑 mask
#   2) 快速仿射验证（预期 Dice 明显回升）
#   3) @animal_warper -brainmask <fixed> 重跑（PHASE2=1 才执行）
#   4) 重算 anat_dice（目标 ≥ 0.9）
#
# 用法：
#   OUT_TAG=100308/ses-post5m PHASE2=0 bash 01b_anat_brainmask_autofix.sh   # 只出 mask+验证
#   OUT_TAG=100308/ses-post5m PHASE2=1 bash 01b_anat_brainmask_autofix.sh   # 重跑 AW（久，30-90min）
set -euo pipefail

OUT_TAG="${OUT_TAG:-100308/ses-post5m}"
PHASE2="${PHASE2:-0}"
# 从 OUT_TAG 推被试：100308/ses-post5m → sub-100308
if [ -z "${SUBJ:-}" ]; then
  _id="${OUT_TAG%%/*}"
  case "${_id}" in
    sub-*) SUBJ="${_id}" ;;
    *)     SUBJ="sub-${_id}" ;;
  esac
fi
source "$(dirname "${BASH_SOURCE[0]}")/_config.sh"
INNER="$(dirname "${BASH_SOURCE[0]}")/_inner_anat_brainmask.sh"

mkdir_out
cp -f "${INNER}" "${OUT_BASH}/_inner_anat_brainmask.sh"

log() { echo "[$(date '+%F %T')] $*"; }

log "==== 01b anat brainmask autofix: OUT_TAG=${OUT_TAG} PHASE2=${PHASE2} ===="
docker_afni env PHASE2="${PHASE2}" DWI_MASK=/opt/out/dwi/align_aw/dwi_mask_in_t1_bin.nii.gz \
  bash /opt/out/_inner_anat_brainmask.sh

log "==== 完成 ===="
if [ -f "${OUT_BASH}/qc/anat_dice.txt" ]; then
  log "anat_dice=$(cat "${OUT_BASH}/qc/anat_dice.txt")"
fi
