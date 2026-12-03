#!/usr/bin/env bash
# 对「缺 mean_b0 / mean_b0_in_t1」的 session：用 AFNI 从 BIDS DWI+bval 抽 mean_b0，再 b0/FA→T1
# 不依赖 MRtrix（idp01 上 pysurfer 旧 libstdc++ 会弄挂 ~/software/mrtrix3）
#
# 用法（服务器）:
#   cd ~/MRI/project_4
#   sed -i 's/\r$//' scripts/rerun_missing_mean_b0_qc.sh
#   DRY_RUN=1 bash scripts/rerun_missing_mean_b0_qc.sh
#   IDS="100308 150222" bash scripts/rerun_missing_mean_b0_qc.sh
#   IDS="100308" SES_LIST="ses-pre" bash scripts/rerun_missing_mean_b0_qc.sh
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
SRC_ROOT="${SRC_ROOT:-${PROJ}/output}"
BIDS_ROOT="${BIDS_ROOT:-${SRC_ROOT}}"   # 也扫 output/<id>/bids 与 output/bids
NMT_DIR="${NMT_DIR:-${PROJ}/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm}"
IDS="${IDS:-100308 150222}"
SES_LIST="${SES_LIST:-}"
FORCE="${FORCE:-0}"          # 已有 mean_b0_in_t1 仍重做 QC
FORCE_FULL="${FORCE_FULL:-0}" # 已弃用（需 MRtrix）；非 0 直接报错
DRY_RUN="${DRY_RUN:-0}"
DO_CHAUFFEUR="${DO_CHAUFFEUR:-0}"   # 无头服务器缺 Xvfb；PPT 用 mean_b0_in_t1 + Python overlay
DO_NMT="${DO_NMT:-1}"
MAKE_ZIP="${MAKE_ZIP:-1}"
KEEP_TMP_DWI="${KEEP_TMP_DWI:-0}"
B0_THR="${B0_THR:-50}"       # bval < 此阈值视为 b0
SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT-RIP}"
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}"

STAMP="$(date +%Y%m%d_%H%M%S)"
LOG_DIR="${LOG_DIR:-${SRC_ROOT}/_logs_rerun_mean_b0}"
ZIP_OUT="${ZIP_OUT:-${SRC_ROOT}/rerun_mean_b0_qc_${STAMP}.zip}"
MANIFEST="${LOG_DIR}/manifest_${STAMP}.tsv"
FILLED_LIST="${LOG_DIR}/filled_files_${STAMP}.txt"
mkdir -p "${LOG_DIR}"
: > "${FILLED_LIST}"
printf 'id\tses\tstatus\tdetail\n' > "${MANIFEST}"

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
record() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "${MANIFEST}"; }
first_file() { ls $1 2>/dev/null | head -1 || true; }

# ---------- tools（仅 AFNI） ----------
load_tools() {
  if ! command -v module >/dev/null 2>&1; then
    for f in /etc/profile.d/modules.sh /usr/share/Modules/init/bash; do
      [ -f "$f" ] && { # shellcheck source=/dev/null
        source "$f"; break; }
    done
  fi
  if ! command -v 3dAllineate >/dev/null 2>&1; then
    if command -v module >/dev/null 2>&1; then
      module load afni/25.0.11 2>/dev/null || module load afni 2>/dev/null || true
    fi
  fi
  command -v 3dAllineate >/dev/null 2>&1 || { echo "ERROR: 需要 AFNI (3dAllineate)" >&2; exit 1; }
  command -v 3dTstat >/dev/null 2>&1 || { echo "ERROR: 需要 AFNI (3dTstat)" >&2; exit 1; }
  command -v 3dTcat >/dev/null 2>&1 || { echo "ERROR: 需要 AFNI (3dTcat)" >&2; exit 1; }
  log "AFNI=$(command -v 3dAllineate)（不使用 MRtrix）"
}
load_tools

note_filled() {
  local f
  for f in "$@"; do
    [ -f "${f}" ] && printf '%s\n' "${f}" >> "${FILLED_LIST}"
  done
}

find_dwi_nii() {
  local id="$1" ses="$2" ses_dir="$3" p
  for p in \
    "${ses_dir}/nifti/sub-${id}_${ses}_dwi.nii.gz" \
    "${ses_dir}/bids/sub-${id}/${ses}/dwi/sub-${id}_${ses}_dwi.nii.gz" \
    "${SRC_ROOT}/${id}/bids/sub-${id}/${ses}/dwi/sub-${id}_${ses}_dwi.nii.gz" \
    "${SRC_ROOT}/bids/sub-${id}/${ses}/dwi/sub-${id}_${ses}_dwi.nii.gz" \
    "${PROJ}/data/bids/sub-${id}/${ses}/dwi/sub-${id}_${ses}_dwi.nii.gz" \
    "${PROJ}/output/bids/sub-${id}/${ses}/dwi/sub-${id}_${ses}_dwi.nii.gz"
  do
    if [ -f "${p}" ]; then
      printf '%s\n' "${p}"
      return 0
    fi
  done
  return 1
}

find_nsu() {
  local aw="$1" cand
  # 不要对目录用 ls|head（会误拿目录内文件名）
  for cand in "${aw}"/*_anat_nsu.nii.gz "${aw}"/*_anat_ns.nii.gz; do
    [ -f "${cand}" ] || continue
    [[ "$(basename "${cand}")" == *warp* ]] && continue
    printf '%s\n' "${cand}"
    return 0
  done
  return 1
}

find_aw_dir() {
  local ses_dir="$1" id="$2" ses="${3:-}" aw suffix d
  # 1) 标准路径（目录本身，不要 first_file/ls）
  aw="${ses_dir}/anat_aw/sub-${id}_aw"
  if [ -d "${aw}" ] && find_nsu "${aw}" >/dev/null; then
    printf '%s\n' "${aw}"
    return 0
  fi
  # 2) 通配 *_aw
  shopt -s nullglob
  for aw in "${ses_dir}/anat_aw/"*_aw; do
    [ -d "${aw}" ] || continue
    if find_nsu "${aw}" >/dev/null; then
      shopt -u nullglob
      printf '%s\n' "${aw}"
      return 0
    fi
  done
  shopt -u nullglob
  # 3) OUT_TAG 旁路
  suffix="${ses#ses-}"
  for d in \
    "${SRC_ROOT}/${id}/${id}_${suffix}/anat_aw/sub-${id}_aw" \
    "${SRC_ROOT}/${id}_${suffix}/anat_aw/sub-${id}_aw"
  do
    if [ -d "${d}" ] && find_nsu "${d}" >/dev/null; then
      printf '%s\n' "${d}"
      return 0
    fi
  done
  # 4) 本 session 下任意 nsu
  aw="$(find "${ses_dir}/anat_aw" -type f -name '*_anat_nsu.nii.gz' 2>/dev/null | head -1 || true)"
  if [ -n "${aw}" ]; then
    printf '%s\n' "$(dirname "${aw}")"
    return 0
  fi
  return 1
}

reorient_vol() {
  local in="$1" out="$2" qc="$3" stem
  stem="$(basename "${out}" .nii.gz)"
  3dWarp -overwrite -deoblique -prefix "${qc}/${stem}_deob.nii.gz" "${in}"
  3dresample -overwrite -orient LPI -prefix "${qc}/${stem}_lpi.nii.gz" -input "${qc}/${stem}_deob.nii.gz"
  if [ -n "${SESSION_ORIENT_REFIT}" ]; then
    rm -f "${qc}/${stem}_refit.nii.gz"
    3dcopy -overwrite "${qc}/${stem}_lpi.nii.gz" "${qc}/${stem}_refit.nii.gz"
    3drefit -orient "${SESSION_ORIENT_REFIT}" "${qc}/${stem}_refit.nii.gz"
    3dresample -overwrite -orient LPI -prefix "${out}" -input "${qc}/${stem}_refit.nii.gz"
  else
    3dcopy -overwrite "${qc}/${stem}_lpi.nii.gz" "${out}"
  fi
}

list_sessions() {
  local id="$1" root="${SRC_ROOT}/${id}" d ses suffix
  [ -d "${root}" ] || return 0
  for d in "${root}"/ses-*; do
    [ -d "${d}" ] || continue
    ses="$(basename "${d}")"
    if [ -n "${SES_LIST}" ] && ! printf '%s\n' ${SES_LIST} | grep -qx "${ses}"; then
      continue
    fi
    printf '%s\t%s\n' "${ses}" "${d}"
  done
  for d in "${root}/${id}_"*; do
    [ -d "${d}" ] || continue
    suffix="$(basename "${d}")"; suffix="${suffix#"${id}_"}"
    ses="ses-${suffix}"
    if [ -n "${SES_LIST}" ] && ! printf '%s\n' ${SES_LIST} | grep -qx "${ses}"; then
      continue
    fi
    printf '%s\t%s\n' "${ses}" "${d}"
  done
}

find_bval() {
  local dwi_nii="$1" stem dir base cand
  stem="${dwi_nii%.nii.gz}"
  dir="$(dirname "${dwi_nii}")"
  base="$(basename "${stem}")"
  for cand in "${stem}.bval" "${dir}/${base}.bval" "${dir}/bvals" "${dir}/bval"; do
    if [ -f "${cand}" ]; then
      printf '%s\n' "${cand}"
      return 0
    fi
  done
  return 1
}

# AFNI：按 bval 抽 b≈0 体积并平均 → mean_b0.nii.gz（可选 3dAutomask）
make_mean_b0_light() {
  local dwi_dir="$1" dwi_nii="$2" bval b0_idx n_b0 tmp_b0s
  mkdir -p "${dwi_dir}"

  if [ -f "${dwi_dir}/mean_b0.nii.gz" ]; then
    echo "mean_b0.nii.gz 已存在"
    return 0
  fi

  if ! bval="$(find_bval "${dwi_nii}")"; then
    echo "ERROR: 缺 bval（DWI=${dwi_nii}）" >&2
    ls -la "$(dirname "${dwi_nii}")" >&2 || true
    return 1
  fi

  # AFNI 子砖 0-based；b < B0_THR 视为 b0
  b0_idx="$(awk -v thr="${B0_THR}" '{
    n=0
    for (i=1; i<=NF; i++) {
      if (($i+0) < thr) {
        if (n++) printf ","
        printf "%d", i-1
      }
    }
  }' "${bval}")"
  n_b0="$(awk -v thr="${B0_THR}" '{
    n=0; for (i=1; i<=NF; i++) if (($i+0)<thr) n++; print n
  }' "${bval}")"
  [ -n "${b0_idx}" ] && [ "${n_b0}" -gt 0 ] || {
    echo "ERROR: ${bval} 中无 b<${B0_THR} 的体积" >&2
    return 1
  }
  echo "AFNI 抽 mean_b0: ${n_b0} 个 b0 体积 [${b0_idx}] <- $(basename "${dwi_nii}")"

  tmp_b0s="${dwi_dir}/_tmp_b0s.nii.gz"
  rm -f "${tmp_b0s}" "${dwi_dir}/mean_b0.nii.gz"
  # shellcheck disable=SC2086
  3dTcat -overwrite -prefix "${tmp_b0s}" "${dwi_nii}[${b0_idx}]"
  if [ "${n_b0}" = "1" ]; then
    3dcopy -overwrite "${tmp_b0s}" "${dwi_dir}/mean_b0.nii.gz"
  else
    3dTstat -overwrite -mean -prefix "${dwi_dir}/mean_b0.nii.gz" "${tmp_b0s}"
  fi
  [ "${KEEP_TMP_DWI}" = "1" ] || rm -f "${tmp_b0s}"

  if [ ! -f "${dwi_dir}/dwi_mask.nii.gz" ] && command -v 3dAutomask >/dev/null 2>&1; then
    3dAutomask -overwrite -prefix "${dwi_dir}/dwi_mask.nii.gz" "${dwi_dir}/mean_b0.nii.gz" || true
  fi

  [ -f "${dwi_dir}/mean_b0.nii.gz" ] || { echo "ERROR: 未写出 mean_b0.nii.gz" >&2; return 1; }
  echo "OK mean_b0: $(ls -lh "${dwi_dir}/mean_b0.nii.gz" | awk '{print $5,$NF}')"
}

make_mean_b0_full() {
  echo "ERROR: FORCE_FULL 需要 MRtrix；本机请用默认 AFNI light（不要设 FORCE_FULL=1）" >&2
  return 1
}

run_qc_b0_in_t1() {
  local id="$1" ses="$2" ses_dir="$3"
  local dwi qc aw anat_ss aff nlw t1mask anat_use mask_opt=""
  dwi="${ses_dir}/dwi"
  qc="${dwi}/align_aw"
  mkdir -p "${qc}"

  [ -f "${dwi}/mean_b0.nii.gz" ] || {
    echo "ERROR: QC 前仍无 ${dwi}/mean_b0.nii.gz" >&2
    return 1
  }

  aw="$(find_aw_dir "${ses_dir}" "${id}" "${ses}")" || return 1
  anat_ss="$(find_nsu "${aw}")" || return 1
  aff="$(first_file "${aw}/*_composite_linear_to_template.1D")"
  nlw="$(first_file "${aw}/*_shft_WARP.nii.gz")"
  t1mask="$(first_file "${aw}/*_anat_mask.nii.gz")"

  local anat_ori
  anat_ori="$(3dinfo -orient "${anat_ss}" | tr -d '\r')"
  anat_use="${anat_ss}"
  if [ "${anat_ori}" != "LPI" ]; then
    3dresample -overwrite -orient LPI -prefix "${qc}/anat_nsu_LPI.nii.gz" -input "${anat_ss}"
    anat_use="${qc}/anat_nsu_LPI.nii.gz"
    if [ -n "${t1mask}" ] && [ -f "${t1mask}" ]; then
      3dresample -overwrite -orient LPI -prefix "${qc}/anat_mask_LPI.nii.gz" -input "${t1mask}"
      t1mask="${qc}/anat_mask_LPI.nii.gz"
    fi
  fi
  [ -n "${t1mask}" ] && [ -f "${t1mask}" ] && mask_opt="-weight ${t1mask}"

  reorient_vol "${dwi}/mean_b0.nii.gz" "${qc}/mean_b0_reor.nii.gz" "${qc}"
  [ -f "${qc}/mean_b0_reor.nii.gz" ] || {
    echo "ERROR: reorient mean_b0 失败" >&2
    return 1
  }
  [ -f "${dwi}/dti_fa.nii.gz" ] && reorient_vol "${dwi}/dti_fa.nii.gz" "${qc}/dti_fa_reor.nii.gz" "${qc}"
  if [ -f "${dwi}/dwi_mask.nii.gz" ]; then
    reorient_vol "${dwi}/dwi_mask.nii.gz" "${qc}/dwi_mask_reor_raw.nii.gz" "${qc}"
    3dcalc -overwrite -a "${qc}/dwi_mask_reor_raw.nii.gz" -expr 'step(a-0.5)' -prefix "${qc}/dwi_mask_reor.nii.gz"
  fi

  # shellcheck disable=SC2086
  3dAllineate -overwrite -base "${anat_use}" -source "${qc}/mean_b0_reor.nii.gz" \
    -prefix "${qc}/mean_b0_in_t1.nii.gz" -1Dmatrix_save "${qc}/dwi2t1.aff12.1D" \
    -cost lpc+ZZ -warp affine_general -cmass -twopass -twoblur 3 -fineblur 1 \
    -maxrot 90 -maxshf 50 -source_automask+2 ${mask_opt} -final wsinc5
  3dAllineate -overwrite -base "${anat_use}" -source "${qc}/mean_b0_reor.nii.gz" \
    -1Dmatrix_apply "${qc}/dwi2t1.aff12.1D" -prefix "${qc}/mean_b0_in_t1.nii.gz" \
    -master BASE -final wsinc5
  cat_matvec "${qc}/dwi2t1.aff12.1D" -I > "${qc}/t12dwi.aff12.1D"
  [ -s "${qc}/dwi2t1.aff12.1D" ] && [ -f "${qc}/mean_b0_in_t1.nii.gz" ] || {
    echo "ERROR: 3dAllineate 未写出 mean_b0_in_t1 / dwi2t1" >&2
    return 1
  }

  if [ -f "${qc}/dti_fa_reor.nii.gz" ]; then
    3dAllineate -overwrite -base "${anat_use}" -source "${qc}/dti_fa_reor.nii.gz" \
      -1Dmatrix_apply "${qc}/dwi2t1.aff12.1D" -prefix "${qc}/dti_fa_in_t1.nii.gz" \
      -master BASE -final wsinc5
  fi
  if [ -f "${qc}/dwi_mask_reor.nii.gz" ]; then
    3dAllineate -overwrite -base "${anat_use}" -source "${qc}/dwi_mask_reor.nii.gz" \
      -1Dmatrix_apply "${qc}/dwi2t1.aff12.1D" -prefix "${qc}/dwi_mask_in_t1.nii.gz" \
      -master BASE -final NN
    3dcalc -overwrite -a "${qc}/dwi_mask_in_t1.nii.gz" -expr 'step(a-0.5)' \
      -prefix "${qc}/dwi_mask_in_t1_bin.nii.gz"
  fi
  if [ "${DO_NMT}" = "1" ] && [ -n "${aff}" ] && [ -n "${nlw}" ] \
     && [ -f "${qc}/dti_fa_in_t1.nii.gz" ] \
     && [ -f "${NMT_DIR}/NMT_v2.1_sym_05mm_SS.nii.gz" ]; then
    3dNwarpApply -overwrite -nwarp "${nlw} ${aff}" -source "${qc}/dti_fa_in_t1.nii.gz" \
      -master "${NMT_DIR}/NMT_v2.1_sym_05mm_SS.nii.gz" -interp wsinc5 \
      -prefix "${qc}/dti_fa_in_nmt.nii.gz"
  fi
  if [ "${DO_CHAUFFEUR}" = "1" ] && command -v @chauffeur_afni >/dev/null 2>&1; then
    if command -v xvfb-run >/dev/null 2>&1; then
      xvfb-run -a @chauffeur_afni -ulay "${anat_use}" -olay "${qc}/mean_b0_in_t1.nii.gz" \
        -prefix "${qc}/qc_b0_on_t1" -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
        -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
    else
      echo "WARN: 无 xvfb-run，跳过 @chauffeur_afni（不影响 mean_b0_in_t1）"
    fi
  fi
  note_filled \
    "${dwi}/mean_b0.nii.gz" \
    "${qc}/mean_b0_in_t1.nii.gz" "${qc}/dwi2t1.aff12.1D" "${qc}/t12dwi.aff12.1D" \
    "${qc}/dti_fa_in_t1.nii.gz" "${qc}/dwi_mask_in_t1_bin.nii.gz" "${qc}/dti_fa_in_nmt.nii.gz"
}

process_one() {
  local id="$1" ses="$2" ses_dir="$3"
  local dwi="${ses_dir}/dwi" qc="${ses_dir}/dwi/align_aw" dwi_nii slog

  if [ "${FORCE}" != "1" ] && [ -f "${qc}/mean_b0_in_t1.nii.gz" ] && [ -f "${dwi}/mean_b0.nii.gz" ]; then
    log "[跳过] 已有 ${id}/${ses} mean_b0 + mean_b0_in_t1"
    record "${id}" "${ses}" "skip_exists" "${qc}/mean_b0_in_t1.nii.gz"
    return 0
  fi

  local has_dwi=0 has_aw=0 aw_dir="" dwi_note="none" aw_note="none"
  if dwi_nii="$(find_dwi_nii "${id}" "${ses}" "${ses_dir}")"; then
    has_dwi=1
    dwi_note="${dwi_nii}"
  fi
  if aw_dir="$(find_aw_dir "${ses_dir}" "${id}" "${ses}")"; then
    has_aw=1
    aw_note="${aw_dir}"
  fi

  if [ "${has_dwi}" != "1" ] && [ "${has_aw}" != "1" ]; then
    log "[缺 DWI+AW] ${id}/${ses}"
    record "${id}" "${ses}" "missing_dwi_and_aw" "${ses_dir}"
    return 0
  fi
  if [ "${has_dwi}" != "1" ]; then
    log "[缺 DWI NIfTI] ${id}/${ses}（有 AW=${aw_note}）"
    record "${id}" "${ses}" "missing_dwi_nii" "${ses_dir}"
    return 0
  fi
  if [ "${has_aw}" != "1" ]; then
    log "[缺 AW/nsu] ${id}/${ses}（有 DWI=$(basename "${dwi_nii}")；anat_aw 可能被清掉）"
    record "${id}" "${ses}" "missing_aw" "${ses_dir}/anat_aw"
    return 0
  fi

  log "将处理 ${id}/${ses}  dwi=$(basename "${dwi_nii}")  aw=$(basename "${aw_dir}")  mode=afni_light"
  if [ "${FORCE_FULL}" = "1" ]; then
    log "[拒绝] FORCE_FULL 需 MRtrix，本脚本仅 AFNI light"
    record "${id}" "${ses}" "fail" "FORCE_FULL_disabled_use_AFNI_light"
    return 1
  fi
  if [ "${DRY_RUN}" = "1" ]; then
    record "${id}" "${ses}" "dry_run" "${dwi_note} | ${aw_note}"
    return 0
  fi

  slog="${LOG_DIR}/${id}_${ses}_${STAMP}.log"
  # 注意：process_one 常在 `if process_one` 里调用，bash 会忽略函数内 set -e。
  # 必须用子 shell 重新打开 -e，否则 light/QC 失败仍会继续跑并污染旧 QC/空矩阵。
  set +e
  (
    set -euo pipefail
    echo "==== ${id} ${ses} ===="
    echo "dwi_nii=${dwi_nii}"
    echo "aw_dir=${aw_dir}"
    echo "backend=AFNI (no MRtrix)"
    if [ ! -f "${dwi}/mean_b0.nii.gz" ]; then
      make_mean_b0_light "${dwi}" "${dwi_nii}"
    else
      echo "mean_b0 已存在，只重跑 QC"
    fi
    run_qc_b0_in_t1 "${id}" "${ses}" "${ses_dir}"
  ) >"${slog}" 2>&1
  rc=$?
  set -e

  if [ "${rc}" -eq 0 ] && [ -f "${qc}/mean_b0_in_t1.nii.gz" ]; then
    log "OK ${id}/${ses}"
    record "${id}" "${ses}" "ok" "${qc}/mean_b0_in_t1.nii.gz"
  else
    log "FAIL ${id}/${ses} rc=${rc} 见 ${slog}"
    record "${id}" "${ses}" "fail" "${slog}"
    # 失败时不要把旧 QC/空矩阵打进 zip
    return 1
  fi
}

# ---------- main ----------
log "SRC_ROOT=${SRC_ROOT} IDS=${IDS} FORCE_FULL=${FORCE_FULL} DRY_RUN=${DRY_RUN}"

n_ok=0; n_skip=0; n_miss=0; n_fail=0
# shellcheck disable=SC2086
for id in ${IDS}; do
  while IFS=$'\t' read -r ses ses_dir; do
    [ -n "${ses}" ] || continue
    # 只处理缺 mean_b0 或缺 mean_b0_in_t1 的
    if [ "${FORCE}" != "1" ] && [ -f "${ses_dir}/dwi/mean_b0.nii.gz" ] \
       && [ -f "${ses_dir}/dwi/align_aw/mean_b0_in_t1.nii.gz" ]; then
      log "[跳过] 已有 ${id}/${ses}"
      record "${id}" "${ses}" "skip_exists" "both"
      n_skip=$((n_skip + 1))
      continue
    fi
    if process_one "${id}" "${ses}" "${ses_dir}"; then
      st="$(tail -1 "${MANIFEST}" | cut -f3)"
      case "${st}" in
        ok|dry_run) n_ok=$((n_ok + 1)) ;;
        skip_exists) n_skip=$((n_skip + 1)) ;;
        missing_*) n_miss=$((n_miss + 1)) ;;
      esac
    else
      n_fail=$((n_fail + 1))
    fi
  done < <(list_sessions "${id}")
done

log "汇总: ok/dry=${n_ok} skip=${n_skip} missing=${n_miss} fail=${n_fail}"
log "manifest: ${MANIFEST}"

if [ "${MAKE_ZIP}" = "1" ] && [ "${DRY_RUN}" != "1" ] && [ "${n_ok}" -gt 0 ]; then
  sort -u "${FILLED_LIST}" -o "${FILLED_LIST}"
  n_files="$(grep -c . "${FILLED_LIST}" || true)"
  if [ "${n_files}" != "0" ]; then
    rel="${LOG_DIR}/filled_rel_${STAMP}.txt"; : > "${rel}"
    while IFS= read -r abs; do
      [ -f "${abs}" ] || continue
      case "${abs}" in
        "${SRC_ROOT}"/*) printf '%s\n' "${abs#"${SRC_ROOT}"/}" >> "${rel}" ;;
      esac
    done < "${FILLED_LIST}"
    if command -v zip >/dev/null 2>&1; then
      ( cd "${SRC_ROOT}" && zip -q -@ "${ZIP_OUT}" < "${rel}" )
      zip -q -j "${ZIP_OUT}" "${MANIFEST}" || true
    else
      ZIP_OUT="${ZIP_OUT%.zip}.tar.gz"
      ( cd "${SRC_ROOT}" && tar -czf "${ZIP_OUT}" -T "${rel}" )
    fi
    log "打包: ${ZIP_OUT}"
  else
    log "无新文件可打包"
  fi
fi
log "完成"
if [ -f "${ZIP_OUT}" ]; then
  printf '%s\n' "${ZIP_OUT}"
else
  log "无 zip（fail 或不打包）"
fi
