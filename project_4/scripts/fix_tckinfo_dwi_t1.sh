#!/usr/bin/env bash
# 服务器修复脚本：
#   1) 缺 tckinfo.txt 的 session：从已有 tracks_*.tck 重新生成
#   2) DWI–T1 对齐失败的 session：强制重跑 align_aw + 写 dice_dwi_t1.txt
#   3) 可选：对齐修好后重跑连接组（默认对 QC 目标开启）
#
# 默认目标（来自本地 packed QC）:
#   tckinfo: 00265/ses-pre, 081026/ses-post2p5m, 081026/ses-post6m
#   DWI-T1:  100308/ses-post5m（Dice≈0.006）
#
# 用法:
#   cd ~/MRI/project_4
#   sed -i 's/\r$//' scripts/fix_tckinfo_dwi_t1.sh
#   DRY_RUN=1 bash scripts/fix_tckinfo_dwi_t1.sh
#   bash scripts/fix_tckinfo_dwi_t1.sh
#   DO_CONN=0 bash scripts/fix_tckinfo_dwi_t1.sh          # 只修对齐，不重跑连接组
#   TCKINFO_JOBS="00265:ses-pre" QC_JOBS="100308:ses-post5m" bash scripts/fix_tckinfo_dwi_t1.sh
set -euo pipefail

# ---------- 环境 ----------
_SELF="${BASH_SOURCE[0]:-$0}"
SCRIPT_DIR="$(cd "$(dirname "${_SELF}")" && pwd)"
unset _SELF
_cand="$(cd "${SCRIPT_DIR}/.." && pwd)"
if [ -d "${_cand}/scripts" ] && { [ -d "${_cand}/data" ] || [ -d "${_cand}/output" ]; }; then
  PROJ="${PROJ:-${_cand}}"
elif [ -d "${HOME}/MRI/project_4/scripts" ]; then
  PROJ="${PROJ:-${HOME}/MRI/project_4}"
else
  PROJ="${PROJ:-${_cand}}"
fi
unset _cand

set +u
if ! command -v module >/dev/null 2>&1; then
  for f in /etc/profile.d/modules.sh /usr/share/Modules/init/bash; do
    [ -f "$f" ] && { # shellcheck disable=SC1090
      source "$f"; break; }
  done
fi
if command -v module >/dev/null 2>&1; then
  module load afni/25.0.11 ancPython/1.1.0 2>/dev/null || \
    echo "WARN: module load 失败，使用当前 PATH" >&2
  module load gcc/14.2 2>/dev/null || true
fi
MRTRIX_BIN="${MRTRIX_BIN:-${HOME}/software/mrtrix3/bin}"
[ -x "${MRTRIX_BIN}/mrconvert" ] && export PATH="${MRTRIX_BIN}:${PATH}"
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
set -u

OUT_ROOT0="${OUT_ROOT0:-${PROJ}/output}"
NMT_DIR="${NMT_DIR:-${PROJ}/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm}"
SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT-RIP}"
DRY_RUN="${DRY_RUN:-0}"
DO_CONN="${DO_CONN:-1}"
DO_TCKINFO="${DO_TCKINFO:-1}"
DO_QC="${DO_QC:-1}"
# 缺 mean_b0/dwi_mask 时自动 STEPS=dwi 重生成（需 BIDS DWI + 较长时间）
DO_DWI_IF_MISSING="${DO_DWI_IF_MISSING:-1}"
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}"
export AFNI_COMPRESSOR=GZIP

TCKINFO_JOBS="${TCKINFO_JOBS:-00265:ses-pre 081026:ses-post2p5m 081026:ses-post6m}"
QC_JOBS="${QC_JOBS:-100308:ses-post5m}"

log() { echo "[$(date '+%F %T')] $*"; }

# ses-post5m → post5m；ses-pre → pre
ses_to_tag_suffix() {
  local ses="$1"
  printf '%s\n' "${ses#ses-}"
}

# 解析 session 根目录：兼容 id/ses-* 与 id/id_pre 等 OUT_TAG
resolve_ses_dir() {
  local id="$1" ses="$2" root="${OUT_ROOT0}/${id}"
  local tag="${id}_$(ses_to_tag_suffix "${ses}")"
  if [ -d "${root}/${ses}" ]; then
    printf '%s\n' "${root}/${ses}"
    return 0
  fi
  if [ -d "${root}/${tag}" ]; then
    printf '%s\n' "${root}/${tag}"
    return 0
  fi
  # 扁平偶发：结果直接在 id/ 下且 ses-pre
  if [ "${ses}" = "ses-pre" ] && [ -d "${root}/dwi" ]; then
    printf '%s\n' "${root}"
    return 0
  fi
  return 1
}

# 若只有 OUT_TAG 目录，补 ses-* 符号链接，方便 run_macaque_full 找到
ensure_ses_symlink() {
  local id="$1" ses="$2" root="${OUT_ROOT0}/${id}"
  local tag="${id}_$(ses_to_tag_suffix "${ses}")"
  if [ -d "${root}/${ses}" ]; then
    return 0
  fi
  if [ -d "${root}/${tag}" ]; then
    log "  创建符号链接 ${root}/${ses} -> ${tag}"
    if [ "${DRY_RUN}" = "1" ]; then
      return 0
    fi
    ln -sfn "${tag}" "${root}/${ses}"
  fi
}

find_aw_dir() {
  local ses_dir="$1" id="$2"
  local d
  for d in \
    "${ses_dir}/anat_aw/sub-${id}_aw" \
    "${ses_dir}/anat_aw/"*_aw \
    "${ses_dir}/anat_aw"
  do
    if [ -d "$d" ] && ls "$d"/*_nsu.nii.gz >/dev/null 2>&1; then
      printf '%s\n' "$d"
      return 0
    fi
  done
  # 有时 AW 只在目录下一层
  d="$(find "${ses_dir}/anat_aw" -maxdepth 2 -type f -name '*_nsu.nii.gz' 2>/dev/null | head -1 || true)"
  if [ -n "$d" ]; then
    printf '%s\n' "$(dirname "$d")"
    return 0
  fi
  return 1
}

aw_pick() {
  local aw="$1" pat="$2"
  ls ${aw}/${pat} 2>/dev/null | grep -v warp | head -1 || true
}

reorient_vol() {
  local in="$1" out="$2" stem qcdir
  qcdir="$(dirname "${out}")"
  stem="$(basename "${out}" .nii.gz)"
  (
    cd "${qcdir}"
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
  )
}

# ---------- 1) tckinfo ----------
fix_tckinfo_one() {
  local id="$1" ses="$2" ses_dir dwi tracks
  ses_dir="$(resolve_ses_dir "${id}" "${ses}")" || {
    echo "ERROR: 找不到 ${id}/${ses} 目录（试过 ses-* 与 ${id}_*）" >&2
    return 1
  }
  dwi="${ses_dir}/dwi"
  log "---- tckinfo ${id}/${ses} @ ${ses_dir}"
  if [ ! -d "${dwi}" ]; then
    echo "ERROR: 无 dwi 目录 ${dwi}" >&2
    return 1
  fi
  tracks="$(ls "${dwi}"/tracks_*.tck 2>/dev/null | head -1 || true)"
  if [ -z "${tracks}" ]; then
    echo "ERROR: ${dwi} 下无 tracks_*.tck，无法只补 tckinfo；需 STEPS=track 重跑追踪" >&2
    if [ -f "${dwi}/fod_wm_norm.mif" ]; then
      echo "  提示: 有 FOD，可: STEPS=track FORCE=0 bash scripts/run_macaque_dti.sh ${id}  （或 run_macaque_full）" >&2
    fi
    return 1
  fi
  if [ "${DRY_RUN}" = "1" ]; then
    log "  [DRY_RUN] tckinfo $(basename "${tracks}") -> ${dwi}/tckinfo.txt"
    return 0
  fi
  need_cmd tckinfo
  ( cd "${dwi}" && tckinfo "$(basename "${tracks}")" | tee tckinfo.txt )
  log "  OK tckinfo: $(grep -E '^\s*count:' "${dwi}/tckinfo.txt" | head -1 | tr -d '\r')"
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "ERROR: 缺少命令 $1" >&2
    return 1
  }
}

list_dwi_inputs() {
  local dwi="$1"
  echo "  dwi 目录文件:"
  ls -lah "${dwi}" 2>/dev/null | sed 's/^/    /' | head -40 || true
  for f in mean_b0.nii.gz dti_fa.nii.gz dti_md.nii.gz dwi_mask.nii.gz fod_wm_norm.mif mean_b0.mif dwi_bias.mif; do
    if [ -f "${dwi}/${f}" ]; then
      echo "    OK  ${f}"
    else
      echo "    MISS ${f}"
    fi
  done
}

# 从 BIDS 重跑 MRtrix DWI 段（生成 mean_b0 / mask / FA）
rerun_dwi_one() {
  local id="$1" ses="$2"
  ensure_ses_symlink "${id}" "${ses}"
  log "  重跑 STEPS=dwi（FORCE=1）以补 mean_b0/dwi_mask: ${id}/${ses}"
  if [ "${DRY_RUN}" = "1" ]; then
    log "  [DRY_RUN] FORCE=1 STEPS=dwi SES_LIST=${ses} bash scripts/run_macaque_full.sh ${id}"
    return 0
  fi
  if [ ! -f "${SCRIPT_DIR}/run_macaque_full.sh" ]; then
    echo "ERROR: 无 run_macaque_full.sh" >&2
    return 1
  fi
  FORCE=1 STEPS="dwi" SES_LIST="${ses}" \
    bash "${SCRIPT_DIR}/run_macaque_full.sh" "${id}"
}

# ---------- 2) DWI–T1 QC ----------
fix_dwi_t1_one() {
  local id="$1" ses="$2" ses_dir dwi qc aw anat_ss t1mask aff nlw base
  ses_dir="$(resolve_ses_dir "${id}" "${ses}")" || {
    echo "ERROR: 找不到 ${id}/${ses}" >&2
    return 1
  }
  dwi="${ses_dir}/dwi"
  qc="${dwi}/align_aw"
  log "---- DWI-T1 QC ${id}/${ses} @ ${ses_dir}"
  mkdir -p "${dwi}"

  if [ ! -f "${dwi}/mean_b0.nii.gz" ] || [ ! -f "${dwi}/dti_fa.nii.gz" ] || [ ! -f "${dwi}/dwi_mask.nii.gz" ]; then
    echo "ERROR: 缺少 mean_b0 / dti_fa / dwi_mask（常因 CLEAN 中间文件被删）" >&2
    list_dwi_inputs "${dwi}"
    if [ "${DO_DWI_IF_MISSING}" = "1" ]; then
      rerun_dwi_one "${id}" "${ses}" || return 1
      # 重解析（可能刚建出 ses 链接）
      ses_dir="$(resolve_ses_dir "${id}" "${ses}")" || return 1
      dwi="${ses_dir}/dwi"
      qc="${dwi}/align_aw"
    fi
  fi
  if [ ! -f "${dwi}/mean_b0.nii.gz" ] || [ ! -f "${dwi}/dti_fa.nii.gz" ] || [ ! -f "${dwi}/dwi_mask.nii.gz" ]; then
    echo "ERROR: 重跑 dwi 后仍缺输入。请检查 BIDS:" >&2
    echo "  ls ${OUT_ROOT0}/${id}/bids/sub-${id}/${ses}/dwi/" >&2
    list_dwi_inputs "${dwi}"
    return 1
  fi
  aw="$(find_aw_dir "${ses_dir}" "${id}")" || {
    echo "ERROR: 缺少 anat_aw/*_nsu.nii.gz" >&2
    echo "  可先: FORCE=1 STEPS=aw SES_LIST=${ses} bash scripts/run_macaque_full.sh ${id}" >&2
    return 1
  }
  anat_ss="$(aw_pick "${aw}" '*_nsu.nii.gz')"
  [ -n "${anat_ss}" ] || anat_ss="$(aw_pick "${aw}" '*_ns.nii.gz')"
  t1mask="$(aw_pick "${aw}" '*_anat_mask.nii.gz')"
  # animal_warper 有时只有 mask in std / 无 *_anat_mask；稍后可从 nsu 阈值生成
  if [ -z "${t1mask}" ]; then
    t1mask="$(aw_pick "${aw}" '*_mask*.nii.gz')"
  fi
  aff="$(aw_pick "${aw}" '*_composite_linear_to_template.1D')"
  nlw="$(ls ${aw}/*_shft_WARP.nii.gz 2>/dev/null | head -1 || true)"
  base="${NMT_DIR}/NMT_v2.1_sym_05mm_SS.nii.gz"

  log "  AW=${aw}"
  log "  ANAT_SS=$(basename "${anat_ss}")"
  log "  T1MASK=${t1mask:-none}"
  log "  AFF=${aff:-none}  NLW=${nlw:-none}"

  if [ "${DRY_RUN}" = "1" ]; then
    log "  [DRY_RUN] 将 FORCE 重跑 ${qc} 并写 dice_dwi_t1.txt"
    return 0
  fi

  for c in 3dAllineate 3dcalc 3dWarp 3dresample 3drefit 3dcopy 3dBrickStat cat_matvec; do
    need_cmd "$c" || return 1
  done
  [ -n "${anat_ss}" ] || { echo "ERROR: 无 *_nsu" >&2; return 1; }

  mkdir -p "${qc}"
  # 备份旧矩阵/dice
  local bak="${qc}/_bak_$(date +%Y%m%d_%H%M%S)"
  mkdir -p "${bak}"
  for f in dwi2t1.aff12.1D t12dwi.aff12.1D dice_dwi_t1.txt orient.txt; do
    [ -f "${qc}/${f}" ] && cp -f "${qc}/${f}" "${bak}/"
  done
  log "  旧结果备份 -> ${bak}"

  reorient_vol "${dwi}/mean_b0.nii.gz" "${qc}/mean_b0_reor.nii.gz"
  reorient_vol "${dwi}/dti_fa.nii.gz" "${qc}/dti_fa_reor.nii.gz"
  if [ -f "${dwi}/dti_md.nii.gz" ]; then
    reorient_vol "${dwi}/dti_md.nii.gz" "${qc}/dti_md_reor.nii.gz"
  fi
  reorient_vol "${dwi}/dwi_mask.nii.gz" "${qc}/dwi_mask_reor_raw.nii.gz"

  (
    cd "${qc}"
    3dcalc -overwrite -a dwi_mask_reor_raw.nii.gz -expr "step(a-0.5)" -prefix dwi_mask_reor.nii.gz

    {
      echo "SESSION_ORIENT_REFIT=${SESSION_ORIENT_REFIT:-none}"
      echo "reor_b0 $(3dinfo -orient -obliquity mean_b0_reor.nii.gz)"
      echo "T1_nsu  $(3dinfo -orient -obliquity "${anat_ss}")"
    } | tee orient.txt

    log "  3dAllineate b0 → T1 (lpc+ZZ)"
    if [ -n "${t1mask}" ] && [ -f "${t1mask}" ]; then
      3dAllineate -overwrite \
        -base "${anat_ss}" \
        -source mean_b0_reor.nii.gz \
        -prefix mean_b0_in_t1.nii.gz \
        -1Dmatrix_save dwi2t1.aff12.1D \
        -cost lpc+ZZ -warp affine_general -cmass \
        -twopass -twoblur 3 -fineblur 1 \
        -maxrot 90 -maxshf 50 -source_automask+2 \
        -weight "${t1mask}" \
        -final wsinc5
    else
      3dAllineate -overwrite \
        -base "${anat_ss}" \
        -source mean_b0_reor.nii.gz \
        -prefix mean_b0_in_t1.nii.gz \
        -1Dmatrix_save dwi2t1.aff12.1D \
        -cost lpc+ZZ -warp affine_general -cmass \
        -twopass -twoblur 3 -fineblur 1 \
        -maxrot 90 -maxshf 50 -source_automask+2 \
        -final wsinc5
    fi

    3dAllineate -overwrite \
      -base "${anat_ss}" \
      -source mean_b0_reor.nii.gz \
      -1Dmatrix_apply dwi2t1.aff12.1D \
      -prefix mean_b0_in_t1.nii.gz \
      -master BASE -final wsinc5

    cat_matvec dwi2t1.aff12.1D -I > t12dwi.aff12.1D

    3dAllineate -overwrite -base "${anat_ss}" -source dti_fa_reor.nii.gz \
      -1Dmatrix_apply dwi2t1.aff12.1D -prefix dti_fa_in_t1.nii.gz -master BASE -final wsinc5
    if [ -f dti_md_reor.nii.gz ]; then
      3dAllineate -overwrite -base "${anat_ss}" -source dti_md_reor.nii.gz \
        -1Dmatrix_apply dwi2t1.aff12.1D -prefix dti_md_in_t1.nii.gz -master BASE -final wsinc5
    fi
    3dAllineate -overwrite -base "${anat_ss}" -source dwi_mask_reor.nii.gz \
      -1Dmatrix_apply dwi2t1.aff12.1D -prefix dwi_mask_in_t1.nii.gz -master BASE -final NN
    3dcalc -overwrite -a dwi_mask_in_t1.nii.gz -expr "step(a-0.5)" -prefix dwi_mask_in_t1_bin.nii.gz

    # Dice：优先 AW anat_mask；没有则用 nsu>0 当脑掩膜
    if [ -n "${t1mask}" ] && [ -f "${t1mask}" ]; then
      3dcalc -overwrite -a "${t1mask}" -expr "step(a)" -prefix t1_mask_bin.nii.gz
    else
      log "  无 anat_mask → 用 nsu>0 生成 t1_mask_bin"
      3dcalc -overwrite -a "${anat_ss}" -expr "step(a)" -prefix t1_mask_bin.nii.gz
    fi
    ov="$(3dBrickStat -non-zero -count -mask dwi_mask_in_t1_bin.nii.gz t1_mask_bin.nii.gz | awk '{print $1}')"
    na="$(3dBrickStat -non-zero -count dwi_mask_in_t1_bin.nii.gz | awk '{print $1}')"
    nb="$(3dBrickStat -non-zero -count t1_mask_bin.nii.gz | awk '{print $1}')"
    dice="$(awk -v ov="${ov}" -v na="${na}" -v nb="${nb}" 'BEGIN{printf "%.4f", (na+nb)>0 ? 2*ov/(na+nb) : 0}')"
    {
      echo "overlap_voxels=${ov}"
      echo "dwi_mask_voxels=${na}"
      echo "t1_mask_voxels=${nb}"
      echo "Dice_dwi_vs_t1=${dice}"
      echo "t1_mask_source=${t1mask:-nsu_gt0}"
    } | tee dice_dwi_t1.txt
    log "  Dice_dwi_vs_t1=${dice}"

    if [ -n "${aff}" ] && [ -n "${nlw}" ] && [ -f "${base}" ]; then
      3dNwarpApply -overwrite -nwarp "${nlw} ${aff}" -source dti_fa_in_t1.nii.gz \
        -master "${base}" -interp wsinc5 -prefix dti_fa_in_nmt.nii.gz
      if [ -f dti_md_in_t1.nii.gz ]; then
        3dNwarpApply -overwrite -nwarp "${nlw} ${aff}" -source dti_md_in_t1.nii.gz \
          -master "${base}" -interp wsinc5 -prefix dti_md_in_nmt.nii.gz
      fi
      3dNwarpApply -overwrite -nwarp "${nlw} ${aff}" -source mean_b0_in_t1.nii.gz \
        -master "${base}" -interp wsinc5 -prefix mean_b0_in_nmt.nii.gz
    else
      log "  WARN: 缺 AFF/NLW/NMT，跳过 FA→NMT"
    fi

    if command -v @chauffeur_afni >/dev/null 2>&1; then
      @chauffeur_afni -ulay "${anat_ss}" -olay mean_b0_in_t1.nii.gz \
        -prefix qc_b0_on_t1 -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
        -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
      @chauffeur_afni -ulay "${anat_ss}" -olay dti_fa_in_t1.nii.gz \
        -prefix qc_fa_on_t1 -func_range 0.6 -cbar hot_col \
        -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
        -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
      @chauffeur_afni -ulay "${anat_ss}" -olay dwi_mask_in_t1_bin.nii.gz \
        -prefix qc_dwimask_on_t1 -func_range 1 -cbar Reds_and_Blues_Inv \
        -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
        -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
    fi
  )

  if [ -d "${ses_dir}/qc" ] && [ -f "${qc}/dice_dwi_t1.txt" ]; then
    cp -f "${qc}/dice_dwi_t1.txt" "${ses_dir}/qc/dice_dwi_t1.txt"
  fi

  if [ "${DO_CONN}" = "1" ]; then
    ensure_ses_symlink "${id}" "${ses}"
    local tracks
    tracks="$(ls "${dwi}"/tracks_*.tck 2>/dev/null | head -1 || true)"
    if [ -z "${tracks}" ]; then
      log "  无 tracks → 先 STEPS=track 再 conn"
      if [ "${DRY_RUN}" = "1" ]; then
        log "  [DRY_RUN] FORCE=1 STEPS='track conn'"
      else
        FORCE=1 STEPS="track conn" SES_LIST="${ses}" \
          bash "${SCRIPT_DIR}/run_macaque_full.sh" "${id}" || \
          log "  WARN: track/conn 失败"
      fi
    else
      log "  对齐后重跑连接组（DO_CONN=1）"
      rerun_conn_one "${id}" "${ses}" || \
        log "  WARN: 连接组重跑失败（可稍后手动 STEPS=conn）"
    fi
  fi
}

rerun_conn_one() {
  local id="$1" ses="$2"
  if [ -f "${SCRIPT_DIR}/run_macaque_full.sh" ]; then
    ensure_ses_symlink "${id}" "${ses}"
    FORCE=1 STEPS="conn" SES_LIST="${ses}" \
      bash "${SCRIPT_DIR}/run_macaque_full.sh" "${id}" || return 1
    return 0
  fi
  echo "WARN: 无 run_macaque_full.sh，跳过 conn" >&2
  return 1
}

main() {
  log "PROJ=${PROJ}"
  log "TCKINFO_JOBS=${TCKINFO_JOBS}"
  log "QC_JOBS=${QC_JOBS}"
  log "DO_TCKINFO=${DO_TCKINFO} DO_QC=${DO_QC} DO_CONN=${DO_CONN} DO_DWI_IF_MISSING=${DO_DWI_IF_MISSING} DRY_RUN=${DRY_RUN}"

  local job id ses rc=0

  if [ "${DO_TCKINFO}" = "1" ]; then
    for job in ${TCKINFO_JOBS}; do
      id="${job%%:*}"
      ses="${job##*:}"
      fix_tckinfo_one "${id}" "${ses}" || rc=1
    done
  fi

  if [ "${DO_QC}" = "1" ]; then
    for job in ${QC_JOBS}; do
      id="${job%%:*}"
      ses="${job##*:}"
      fix_dwi_t1_one "${id}" "${ses}" || rc=1
    done
  fi

  log "结束 rc=${rc}"
  if [ "${DRY_RUN}" != "1" ]; then
    echo
    echo "建议复查:"
    echo "  cat output/00265/ses-pre/dwi/tckinfo.txt | head"
    echo "  cat output/100308/ses-post5m/dwi/align_aw/dice_dwi_t1.txt  # 或 100308_post5m"
    echo "  # 修好后重新打包该 session 拉回本地"
  fi
  exit "${rc}"
}

main "$@"
