#!/usr/bin/env bash
# 对「有 FA/FOD、缺 mean_b0」的 session：从 BIDS/NIfTI DWI 补 mean_b0，再跑 b0/FA→T1
# 默认轻量：不重算 FOD/CSD（保留已有 fod_wm_norm.mif）
#
# 用法（服务器）:
#   cd ~/MRI/project_4
#   sed -i 's/\r$//' scripts/rerun_missing_mean_b0_qc.sh
#   DRY_RUN=1 bash scripts/rerun_missing_mean_b0_qc.sh
#   IDS="100308 150222" bash scripts/rerun_missing_mean_b0_qc.sh
#   FORCE_FULL=1 IDS=100308 SES_LIST="ses-pre" bash ...   # 完整重跑 05（会覆盖 FOD）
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
FORCE_FULL="${FORCE_FULL:-0}" # 1=完整 denoise→CSD（慢，覆盖 FOD）
DRY_RUN="${DRY_RUN:-0}"
DO_CHAUFFEUR="${DO_CHAUFFEUR:-1}"
DO_NMT="${DO_NMT:-1}"
MAKE_ZIP="${MAKE_ZIP:-1}"
KEEP_TMP_DWI="${KEEP_TMP_DWI:-0}"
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

# ---------- tools ----------
load_tools() {
  if ! command -v mrconvert >/dev/null 2>&1; then
    if command -v module >/dev/null 2>&1; then
      module load ancPython/1.1.0 2>/dev/null || true
    fi
    local MRTRIX_BIN="${MRTRIX_BIN:-${HOME}/software/mrtrix3/bin}"
    [ -x "${MRTRIX_BIN}/mrconvert" ] && export PATH="${MRTRIX_BIN}:${PATH}"
  fi
  if ! command -v 3dAllineate >/dev/null 2>&1; then
    if command -v module >/dev/null 2>&1; then
      module load afni/25.0.11 2>/dev/null || module load afni 2>/dev/null || true
    fi
  fi
  command -v mrconvert >/dev/null 2>&1 || { echo "ERROR: 需要 MRtrix (mrconvert)" >&2; exit 1; }
  command -v 3dAllineate >/dev/null 2>&1 || { echo "ERROR: 需要 AFNI (3dAllineate)" >&2; exit 1; }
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

# 轻量：只从 DWI NIfTI 抽 mean_b0（+必要时 mask），不碰 FOD
make_mean_b0_light() {
  local dwi_dir="$1" dwi_nii="$2" bvec bval
  bvec="${dwi_nii%.nii.gz}.bvec"
  bval="${dwi_nii%.nii.gz}.bval"
  [ -f "${bvec}" ] && [ -f "${bval}" ] || { echo "ERROR: 缺 bvec/bval: ${dwi_nii}" >&2; return 1; }
  mkdir -p "${dwi_dir}"
  cd "${dwi_dir}"
  mrconvert "${dwi_nii}" _tmp_dwi_for_b0.mif -fslgrad "${bvec}" "${bval}" -force
  dwiextract _tmp_dwi_for_b0.mif _tmp_b0s.mif -bzero -force
  mrmath _tmp_b0s.mif mean mean_b0.mif -axis 3 -force
  mrconvert mean_b0.mif mean_b0.nii.gz -force
  if [ ! -f dwi_mask.nii.gz ]; then
    dwi2mask _tmp_dwi_for_b0.mif dwi_mask.mif -force
    mrconvert dwi_mask.mif dwi_mask.nii.gz -force
  fi
  if [ "${KEEP_TMP_DWI}" != "1" ]; then
    rm -f _tmp_dwi_for_b0.mif _tmp_b0s.mif
  fi
}

# 完整 05（与 run_macaque_dti step_dwi 同序，保留 dwi_bias 便于以后）
make_mean_b0_full() {
  local dwi_dir="$1" dwi_nii="$2" bvec bval
  bvec="${dwi_nii%.nii.gz}.bvec"
  bval="${dwi_nii%.nii.gz}.bval"
  mkdir -p "${dwi_dir}"
  cd "${dwi_dir}"
  mrconvert "${dwi_nii}" dwi_raw.mif -fslgrad "${bvec}" "${bval}" -force
  dwidenoise dwi_raw.mif dwi_denoised.mif -noise dwi_noise.mif -force
  mrdegibbs dwi_denoised.mif dwi_unring.mif -force
  dwibiascorrect ants dwi_unring.mif dwi_bias.mif -bias bias_field.mif -force
  dwi2mask dwi_bias.mif dwi_mask_raw.mif -force
  dwiextract dwi_bias.mif b0s.mif -bzero -force
  mrmath b0s.mif mean mean_b0.mif -axis 3 -force
  local b0_med thr
  b0_med="$(mrstats mean_b0.mif -mask dwi_mask_raw.mif -output median | tr -d '\r')"
  thr="$(awk -v m="${b0_med}" -v f="${MASK_THR_FRAC:-0.50}" 'BEGIN { printf "%.8f", m*f }')"
  mrcalc mean_b0.mif "${thr}" -gt dwi_mask_raw.mif -mult dwi_mask_b0thr.mif -force
  maskfilter dwi_mask_b0thr.mif erode dwi_mask_erode.mif -npass "${MASK_OPEN_NPASS:-3}" -force
  maskfilter dwi_mask_erode.mif dilate dwi_mask_open.mif -npass "${MASK_OPEN_NPASS:-3}" -force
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
  rm -f dwi_raw.mif dwi_denoised.mif dwi_unring.mif dwi_noise.mif b0s.mif fod_wm.mif fod_gm.mif \
        fod_csf.mif dti_tensor.mif dti_vec.mif bias_field.mif response_voxels.mif \
        dwi_mask_b0thr.mif dwi_mask_erode.mif dwi_mask_open.mif dwi_mask_cc.mif dwi_mask_dil.mif
}

run_qc_b0_in_t1() {
  local id="$1" ses="$2" ses_dir="$3"
  local dwi qc aw anat_ss aff nlw t1mask anat_use mask_opt=""
  dwi="${ses_dir}/dwi"
  qc="${dwi}/align_aw"
  mkdir -p "${qc}"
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
    @chauffeur_afni -ulay "${anat_use}" -olay "${qc}/mean_b0_in_t1.nii.gz" \
      -prefix "${qc}/qc_b0_on_t1" -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
      -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
    if [ -f "${qc}/dti_fa_in_t1.nii.gz" ]; then
      @chauffeur_afni -ulay "${anat_use}" -olay "${qc}/dti_fa_in_t1.nii.gz" \
        -prefix "${qc}/qc_fa_on_t1" -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
        -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
    fi
  fi
  note_filled \
    "${dwi}/mean_b0.nii.gz" "${dwi}/mean_b0.mif" \
    "${qc}/mean_b0_in_t1.nii.gz" "${qc}/dwi2t1.aff12.1D" "${qc}/t12dwi.aff12.1D" \
    "${qc}/dti_fa_in_t1.nii.gz" "${qc}/dwi_mask_in_t1_bin.nii.gz" "${qc}/dti_fa_in_nmt.nii.gz" \
    "${qc}/qc_b0_on_t1.axi.png" "${qc}/qc_fa_on_t1.axi.png"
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

  log "将处理 ${id}/${ses}  dwi=$(basename "${dwi_nii}")  aw=$(basename "${aw_dir}")  mode=$([ "${FORCE_FULL}" = 1 ] && echo full || echo light)"
  if [ "${DRY_RUN}" = "1" ]; then
    record "${id}" "${ses}" "dry_run" "${dwi_note} | ${aw_note}"
    return 0
  fi

  slog="${LOG_DIR}/${id}_${ses}_${STAMP}.log"
  {
    echo "==== ${id} ${ses} ===="
    echo "dwi_nii=${dwi_nii}"
    echo "aw_dir=${aw_dir}"
    if [ ! -f "${dwi}/mean_b0.nii.gz" ] || [ "${FORCE_FULL}" = "1" ]; then
      if [ "${FORCE_FULL}" = "1" ]; then
        make_mean_b0_full "${dwi}" "${dwi_nii}"
      else
        make_mean_b0_light "${dwi}" "${dwi_nii}"
      fi
    else
      echo "mean_b0 已存在，只重跑 QC"
    fi
    run_qc_b0_in_t1 "${id}" "${ses}" "${ses_dir}"
  } >"${slog}" 2>&1

  if [ -f "${qc}/mean_b0_in_t1.nii.gz" ]; then
    log "OK ${id}/${ses}"
    record "${id}" "${ses}" "ok" "${qc}/mean_b0_in_t1.nii.gz"
  else
    log "FAIL ${id}/${ses} 见 ${slog}"
    record "${id}" "${ses}" "fail" "${slog}"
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

if [ "${MAKE_ZIP}" = "1" ] && [ "${DRY_RUN}" != "1" ]; then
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
printf '%s\n' "${ZIP_OUT}"
