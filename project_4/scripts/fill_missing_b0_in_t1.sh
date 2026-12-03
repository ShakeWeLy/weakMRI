#!/usr/bin/env bash
# 扫描 output，为缺少 mean_b0_in_t1.nii.gz 的 session 补跑 b0/FA→T1（及可选 NMT）
# 依赖：已有 05 的 mean_b0(+dti_fa/dwi_mask) 与 AW 的 *_anat_nsu.nii.gz
# 逻辑对齐 06_dwi_qc_aw.sh / run_macaque_dti.sh step_qc（服务器原生 AFNI）
#
# 用法（服务器）:
#   cd ~/MRI/project_4
#   sed -i 's/\r$//' scripts/fill_missing_b0_in_t1.sh   # 若从 Windows 上传
#   bash scripts/fill_missing_b0_in_t1.sh                # 扫描+补缺+zip
#   DRY_RUN=1 bash scripts/fill_missing_b0_in_t1.sh      # 只报告
#   IDS="100308 150222" bash scripts/fill_missing_b0_in_t1.sh
#   FORCE=1 IDS=100308 SES_LIST="ses-pre ses-post1m" bash scripts/fill_missing_b0_in_t1.sh
#   DO_CHAUFFEUR=0 DO_NMT=0 MAKE_ZIP=0 bash ...          # 只要 nii，不画 PNG / 不打 zip
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
SRC_ROOT="${SRC_ROOT:-${PROJ}/output}"
NMT_DIR="${NMT_DIR:-${PROJ}/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm}"
IDS="${IDS:-}"
SES_LIST="${SES_LIST:-}"   # 空=自动发现该个体下全部 ses / OUT_TAG
FORCE="${FORCE:-0}"
DRY_RUN="${DRY_RUN:-0}"
DO_CHAUFFEUR="${DO_CHAUFFEUR:-1}"
DO_NMT="${DO_NMT:-1}"
MAKE_ZIP="${MAKE_ZIP:-1}"
SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT-RIP}"
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}"

STAMP="$(date +%Y%m%d_%H%M%S)"
LOG_DIR="${LOG_DIR:-${SRC_ROOT}/_logs_fill_b0_in_t1}"
ZIP_OUT="${ZIP_OUT:-${SRC_ROOT}/fill_b0_in_t1_${STAMP}.zip}"
MANIFEST="${LOG_DIR}/manifest_${STAMP}.tsv"
FILLED_LIST="${LOG_DIR}/filled_files_${STAMP}.txt"

mkdir -p "${LOG_DIR}"
: > "${FILLED_LIST}"
printf 'id\tses\tstatus\tdetail\n' > "${MANIFEST}"

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }

# ---------- AFNI env（服务器）----------
if ! command -v 3dAllineate >/dev/null 2>&1; then
  if command -v module >/dev/null 2>&1; then
    module load afni/25.0.11 2>/dev/null || module load afni 2>/dev/null || true
  fi
fi
if ! command -v 3dAllineate >/dev/null 2>&1; then
  echo "ERROR: 需要 AFNI（3dAllineate）。请 module load afni 或把 AFNI 加入 PATH。" >&2
  exit 1
fi

first_file() { ls $1 2>/dev/null | head -1 || true; }

is_result_tree() {
  local root="$1"
  [ -d "${root}/anat_aw" ] || [ -d "${root}/dwi" ]
}

# 发现个体
discover_ids() {
  local d name
  if [ -n "${IDS}" ]; then
    # shellcheck disable=SC2086
    printf '%s\n' ${IDS}
    return 0
  fi
  for d in "${SRC_ROOT}"/*; do
    [ -d "${d}" ] || continue
    name="$(basename "${d}")"
    case "${name}" in
      _*|bids|atlas|logs|nifti) continue ;;
    esac
    if is_result_tree "${d}"; then
      printf '%s\n' "${name}"
      continue
    fi
    # 标准 / OUT_TAG：id/ses-* 或 id/id_pre
    if compgen -G "${d}/ses-*" >/dev/null || compgen -G "${d}/${name}_*" >/dev/null; then
      printf '%s\n' "${name}"
    fi
  done
}

# 对一个 id 列出 (ses_label, ses_dir) 对，打印: ses\tabs_dir
list_sessions() {
  local id="$1" root="${SRC_ROOT}/${id}" d ses suffix
  if [ ! -d "${root}" ]; then
    return 0
  fi
  # 标准 ses-*
  for d in "${root}"/ses-*; do
    [ -d "${d}" ] || continue
    is_result_tree "${d}" || continue
    ses="$(basename "${d}")"
    if [ -n "${SES_LIST}" ] && ! printf '%s\n' ${SES_LIST} | grep -qx "${ses}"; then
      continue
    fi
    printf '%s\t%s\n' "${ses}" "${d}"
  done
  # OUT_TAG: id/id_pre
  for d in "${root}/${id}_"*; do
    [ -d "${d}" ] || continue
    is_result_tree "${d}" || continue
    suffix="$(basename "${d}")"
    suffix="${suffix#"${id}_"}"
    ses="ses-${suffix}"
    if [ -n "${SES_LIST}" ] && ! printf '%s\n' ${SES_LIST} | grep -qx "${ses}"; then
      continue
    fi
    printf '%s\t%s\n' "${ses}" "${d}"
  done
  # 扁平：结果直接在 id/
  if is_result_tree "${root}" && ! compgen -G "${root}/ses-*" >/dev/null \
     && ! compgen -G "${root}/${id}_*" >/dev/null; then
    ses="ses-pre"
    if [ -z "${SES_LIST}" ] || printf '%s\n' ${SES_LIST} | grep -qx "${ses}"; then
      printf '%s\t%s\n' "${ses}" "${root}"
    fi
  fi
}

find_aw_dir() {
  local ses_dir="$1" id="$2" aw
  aw="$(first_file "${ses_dir}/anat_aw/sub-${id}_aw")"
  if [ -n "${aw}" ] && [ -d "${aw}" ]; then
    printf '%s\n' "${aw}"
    return 0
  fi
  aw="$(first_file "${ses_dir}/anat_aw/*_aw")"
  if [ -n "${aw}" ] && [ -d "${aw}" ]; then
    printf '%s\n' "${aw}"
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

record() {
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "${MANIFEST}"
}

note_filled() {
  local f
  for f in "$@"; do
    [ -f "${f}" ] && printf '%s\n' "${f}" >> "${FILLED_LIST}"
  done
}

fill_one() {
  local id="$1" ses="$2" ses_dir="$3"
  local dwi qc aw anat_ss aff nlw t1mask
  local mean_b0 fa mask
  dwi="${ses_dir}/dwi"
  qc="${dwi}/align_aw"
  mean_b0="${dwi}/mean_b0.nii.gz"
  fa="${dwi}/dti_fa.nii.gz"
  mask="${dwi}/dwi_mask.nii.gz"

  if [ "${FORCE}" != "1" ] && [ -f "${qc}/mean_b0_in_t1.nii.gz" ]; then
    log "[跳过] 已有 ${id}/${ses} mean_b0_in_t1"
    record "${id}" "${ses}" "skip_exists" "${qc}/mean_b0_in_t1.nii.gz"
    return 0
  fi

  # 兼容只留了 .mif 的目录：自动 mrconvert → nii.gz
  if [ ! -f "${mean_b0}" ] && [ -f "${dwi}/mean_b0.mif" ]; then
    if command -v mrconvert >/dev/null 2>&1; then
      if [ "${DRY_RUN}" = "1" ]; then
        log "[DRY] ${id}/${ses} 可由 mean_b0.mif → nii.gz"
      else
        log "mrconvert ${id}/${ses} mean_b0.mif → nii.gz"
        mrconvert "${dwi}/mean_b0.mif" "${mean_b0}" -force
      fi
    fi
  fi
  if [ ! -f "${fa}" ] && [ -f "${dwi}/dti_fa.mif" ] && command -v mrconvert >/dev/null 2>&1; then
    if [ "${DRY_RUN}" != "1" ]; then
      mrconvert "${dwi}/dti_fa.mif" "${fa}" -force
    fi
  fi
  if [ ! -f "${mask}" ] && [ -f "${dwi}/dwi_mask.mif" ] && command -v mrconvert >/dev/null 2>&1; then
    if [ "${DRY_RUN}" != "1" ]; then
      mrconvert "${dwi}/dwi_mask.mif" "${mask}" -force
    fi
  fi

  if [ ! -f "${mean_b0}" ] && { [ "${DRY_RUN}" != "1" ] || [ ! -f "${dwi}/mean_b0.mif" ]; }; then
    log "[缺输入] ${id}/${ses} 无 mean_b0.nii.gz/.mif（需先 05）"
    record "${id}" "${ses}" "missing_mean_b0" "${dwi}"
    return 0
  fi
  if [ "${DRY_RUN}" = "1" ] && [ ! -f "${mean_b0}" ] && [ -f "${dwi}/mean_b0.mif" ]; then
    log "补跑(DRY) ${id}/${ses}  b0→T1（将先 mrconvert mean_b0.mif）"
    record "${id}" "${ses}" "dry_run_would_fill" "${dwi}/mean_b0.mif"
    return 0
  fi

  if ! aw="$(find_aw_dir "${ses_dir}" "${id}")"; then
    log "[缺输入] ${id}/${ses} 无 anat_aw/*_aw"
    record "${id}" "${ses}" "missing_aw" "${ses_dir}/anat_aw"
    return 0
  fi

  anat_ss="$(first_file "${aw}/*_anat_nsu.nii.gz")"
  if [ -z "${anat_ss}" ]; then
    anat_ss="$(first_file "${aw}/*_anat_ns.nii.gz")"
  fi
  # 排除 warp 名误匹配
  if [ -n "${anat_ss}" ] && [[ "${anat_ss}" == *warp* ]]; then
    anat_ss=""
  fi
  if [ -z "${anat_ss}" ] || [ ! -f "${anat_ss}" ]; then
    # 再滤一遍
    anat_ss=""
    local cand
    for cand in "${aw}"/*_anat_nsu.nii.gz "${aw}"/*_anat_ns.nii.gz; do
      [ -f "${cand}" ] || continue
      [[ "$(basename "${cand}")" == *warp* ]] && continue
      anat_ss="${cand}"
      break
    done
  fi
  if [ -z "${anat_ss}" ] || [ ! -f "${anat_ss}" ]; then
    log "[缺输入] ${id}/${ses} AW 无 *_anat_nsu.nii.gz（无法补 b0→T1）"
    record "${id}" "${ses}" "missing_nsu" "${aw}"
    return 0
  fi

  aff="$(first_file "${aw}/*_composite_linear_to_template.1D")"
  nlw="$(first_file "${aw}/*_shft_WARP.nii.gz")"
  t1mask="$(first_file "${aw}/*_anat_mask.nii.gz")"

  log "补跑 ${id}/${ses}  b0→T1  AW=$(basename "${aw}")"
  if [ "${DRY_RUN}" = "1" ]; then
    record "${id}" "${ses}" "dry_run_would_fill" "${qc}"
    return 0
  fi

  mkdir -p "${qc}"
  local work_log="${LOG_DIR}/${id}_${ses}_${STAMP}.log"

  {
    echo "==== fill b0_in_t1 ${id} ${ses} ===="
    echo "ses_dir=${ses_dir}"
    echo "anat_ss=${anat_ss}"
    echo "mean_b0=${mean_b0}"

    # T1 朝向对齐到 LPI（与 06 一致）
    local anat_use="${anat_ss}" mask_opt=""
    local anat_ori
    anat_ori="$(3dinfo -orient "${anat_ss}" | tr -d '\r')"
    if [ "${anat_ori}" != "LPI" ]; then
      echo "NOTE: ANAT orient=${anat_ori} → LPI"
      3dresample -overwrite -orient LPI -prefix "${qc}/anat_nsu_LPI.nii.gz" -input "${anat_ss}"
      anat_use="${qc}/anat_nsu_LPI.nii.gz"
      if [ -n "${t1mask}" ] && [ -f "${t1mask}" ]; then
        3dresample -overwrite -orient LPI -prefix "${qc}/anat_mask_LPI.nii.gz" -input "${t1mask}"
        t1mask="${qc}/anat_mask_LPI.nii.gz"
      fi
    fi
    if [ -n "${t1mask}" ] && [ -f "${t1mask}" ]; then
      mask_opt="-weight ${t1mask}"
    fi

    reorient_vol "${mean_b0}" "${qc}/mean_b0_reor.nii.gz" "${qc}"
    if [ -f "${fa}" ]; then
      reorient_vol "${fa}" "${qc}/dti_fa_reor.nii.gz" "${qc}"
    fi
    if [ -f "${mask}" ]; then
      reorient_vol "${mask}" "${qc}/dwi_mask_reor_raw.nii.gz" "${qc}"
      3dcalc -overwrite -a "${qc}/dwi_mask_reor_raw.nii.gz" -expr 'step(a-0.5)' \
        -prefix "${qc}/dwi_mask_reor.nii.gz"
    fi

    # shellcheck disable=SC2086
    3dAllineate -overwrite \
      -base "${anat_use}" \
      -source "${qc}/mean_b0_reor.nii.gz" \
      -prefix "${qc}/mean_b0_in_t1.nii.gz" \
      -1Dmatrix_save "${qc}/dwi2t1.aff12.1D" \
      -cost lpc+ZZ -warp affine_general -cmass \
      -twopass -twoblur 3 -fineblur 1 \
      -maxrot 90 -maxshf 50 -source_automask+2 \
      ${mask_opt} \
      -final wsinc5

    3dAllineate -overwrite \
      -base "${anat_use}" \
      -source "${qc}/mean_b0_reor.nii.gz" \
      -1Dmatrix_apply "${qc}/dwi2t1.aff12.1D" \
      -prefix "${qc}/mean_b0_in_t1.nii.gz" \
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
        -prefix "${qc}/qc_b0_on_t1" \
        -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
        -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
      if [ -f "${qc}/dti_fa_in_t1.nii.gz" ]; then
        @chauffeur_afni -ulay "${anat_use}" -olay "${qc}/dti_fa_in_t1.nii.gz" \
          -prefix "${qc}/qc_fa_on_t1" \
          -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
          -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
      fi
    fi

    echo "==== done ${id}/${ses} ===="
    ls -la "${qc}/mean_b0_in_t1.nii.gz" "${qc}/dwi2t1.aff12.1D" 2>/dev/null || true
  } >"${work_log}" 2>&1

  if [ -f "${qc}/mean_b0_in_t1.nii.gz" ]; then
    log "OK ${id}/${ses} -> mean_b0_in_t1.nii.gz"
    record "${id}" "${ses}" "filled" "${qc}/mean_b0_in_t1.nii.gz"
    note_filled \
      "${qc}/mean_b0_in_t1.nii.gz" \
      "${qc}/dwi2t1.aff12.1D" \
      "${qc}/t12dwi.aff12.1D" \
      "${qc}/dti_fa_in_t1.nii.gz" \
      "${qc}/dwi_mask_in_t1.nii.gz" \
      "${qc}/dwi_mask_in_t1_bin.nii.gz" \
      "${qc}/dti_fa_in_nmt.nii.gz" \
      "${qc}/qc_b0_on_t1.axi.png" \
      "${qc}/qc_b0_on_t1.cor.png" \
      "${qc}/qc_b0_on_t1.sag.png" \
      "${qc}/qc_fa_on_t1.axi.png" \
      "${qc}/qc_fa_on_t1.cor.png" \
      "${qc}/qc_fa_on_t1.sag.png"
  else
    log "FAIL ${id}/${ses} 详见 ${work_log}"
    record "${id}" "${ses}" "fail" "${work_log}"
    return 1
  fi
}

# ---------- main ----------
log "SRC_ROOT=${SRC_ROOT}"
log "NMT_DIR=${NMT_DIR}  FORCE=${FORCE} DRY_RUN=${DRY_RUN} DO_NMT=${DO_NMT} DO_CHAUFFEUR=${DO_CHAUFFEUR}"

n_fill=0
n_skip=0
n_miss=0
n_fail=0

while IFS= read -r id; do
  [ -n "${id}" ] || continue
  while IFS=$'\t' read -r ses ses_dir; do
    [ -n "${ses}" ] || continue
    before="$(wc -l < "${FILLED_LIST}" | tr -d ' ')"
    if fill_one "${id}" "${ses}" "${ses_dir}"; then
      after="$(wc -l < "${FILLED_LIST}" | tr -d ' ')"
      if [ "${after}" -gt "${before}" ]; then
        n_fill=$((n_fill + 1))
      else
        # skip or missing counted via manifest last line
        st="$(tail -1 "${MANIFEST}" | cut -f3)"
        case "${st}" in
          skip_exists) n_skip=$((n_skip + 1)) ;;
          missing_*) n_miss=$((n_miss + 1)) ;;
          dry_run_would_fill) n_fill=$((n_fill + 1)) ;;
        esac
      fi
    else
      n_fail=$((n_fail + 1))
    fi
  done < <(list_sessions "${id}")
done < <(discover_ids)

log "汇总: filled/would=${n_fill}  skip_exists=${n_skip}  missing_input=${n_miss}  fail=${n_fail}"
log "manifest: ${MANIFEST}"

if [ "${MAKE_ZIP}" = "1" ] && [ "${DRY_RUN}" != "1" ]; then
  # 去重并只保留真实存在的文件
  sort -u "${FILLED_LIST}" -o "${FILLED_LIST}.uniq"
  mv "${FILLED_LIST}.uniq" "${FILLED_LIST}"
  n_files="$(grep -c . "${FILLED_LIST}" || true)"
  if [ "${n_files}" = "0" ]; then
    log "无新文件可打包（全部已存在或无法补）"
  else
    log "打包 ${n_files} 个文件 -> ${ZIP_OUT}"
    # zip 内保留相对 SRC_ROOT 的路径，便于解压回 output/
    (
      cd "${SRC_ROOT}"
      # 把绝对路径改成相对 SRC_ROOT
      rel_list="${LOG_DIR}/filled_rel_${STAMP}.txt"
      : > "${rel_list}"
      while IFS= read -r abs; do
        [ -f "${abs}" ] || continue
        case "${abs}" in
          "${SRC_ROOT}"/*) printf '%s\n' "${abs#"${SRC_ROOT}"/}" >> "${rel_list}" ;;
        esac
      done < "${FILLED_LIST}"
      if command -v zip >/dev/null 2>&1; then
        zip -q -@ "${ZIP_OUT}" < "${rel_list}"
      else
        # 无 zip 时用 tar.gz
        ZIP_OUT="${ZIP_OUT%.zip}.tar.gz"
        tar -czf "${ZIP_OUT}" -T "${rel_list}"
        log "无 zip 命令，已改用 tar.gz: ${ZIP_OUT}"
      fi
    )
    log "打包完成: ${ZIP_OUT}"
    # 附带 manifest
    if command -v zip >/dev/null 2>&1 && [[ "${ZIP_OUT}" == *.zip ]]; then
      zip -q -j "${ZIP_OUT}" "${MANIFEST}" || true
    fi
  fi
fi

log "完成"
printf '%s\n' "${ZIP_OUT}"
