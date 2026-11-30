#!/usr/bin/env bash
# PPMI PD 7 人：DICOM → NIfTI → AFNI rs-fMRI（Docker）→ MRtrix FA（Docker）→ FA 配准到 errts 网格
set -euo pipefail
# Git Bash 会改写容器内路径 /data/... (MSYS path conversion), 必须禁用
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
PD_ROOT="${PD_ROOT:-${PROJ}/data/PPMI/PD}"
OUT_ROOT="${OUT_ROOT:-${PROJ}/output/ppmi_pd_n7}"
ATLAS="${ATLAS:-${PROJ}/atlas/MNI152_T1_2mm.nii.gz}"
SUBJECTS_TSV="${SUBJECTS_TSV:-${SCRIPT_DIR}/subjects_pd_n7.tsv}"
FORCE="${FORCE:-0}"
STEPS="${STEPS:-dicom fmri dwi align}"

AFNI_IMG="${AFNI_IMG:-afni/afni_make_build:latest}"
MRTRIX_IMG="${MRTRIX_IMG:-mrtrix3/mrtrix3:latest}"

log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
skip() { log "SKIP $*"; }

# Git Bash on Windows: /f/MRI/...
docker_vol() {
  local p="$1"
  p="$(cd "$p" && pwd)"
  if [[ "$p" =~ ^[A-Za-z]: ]]; then
  printf '/%s/%s' "$(echo "${p:0:1}" | tr '[:upper:]' '[:lower:]')" "${p:3}"
  else
    printf '%s' "$p"
  fi
}

PROJ_HOST="${PROJ_HOST:-F:/MRI/project_5}"
DVOL="$(docker_vol "$PROJ")"

docker_mount_ok() {
  docker run --rm -v "${DVOL}:/data:ro" alpine:3.20 test -f /data/scripts/subjects_pd_n7.tsv 2>/dev/null
}

need_cmd() { command -v "$1" >/dev/null 2>&1 || { echo "缺少命令: $1" >&2; exit 1; }; }

step_dicom() {
  need_cmd dcm2niix
  local sid="$1" t1d="$2" fmrid="$3" dtid="$4"
  local raw="${PD_ROOT}/${sid}"
  local o="${OUT_ROOT}/${sid}/nifti"
  mkdir -p "$o"

  convert_one() {
    local tag="$1" dicom_dir="$2" outname="$3"
    local dpath="${raw}/${dicom_dir}"
    [ -d "$dpath" ] || { log "WARNING: 无目录 $dpath"; return 1; }
    local final="${o}/${outname}.nii.gz"
    if [ "$FORCE" != "1" ] && [ -f "$final" ]; then skip "$sid $tag"; return 0; fi
    log "dcm2niix $sid $tag"
    dcm2niix -ba y -z y -f "${outname}" -o "$o" "$dpath" >/dev/null
    shopt -s nullglob
    local made=("${o}/${outname}"*.nii.gz)
    if [ ${#made[@]} -eq 0 ]; then
      echo "ERROR: dcm2niix 未生成 ${outname}" >&2
      return 1
    fi
    if [ "${made[0]}" != "$final" ]; then mv -f "${made[0]}" "$final"; fi
    rm -f "${o}/${outname}"*.json "${o}/${outname}"*.bval "${o}/${outname}"*.bvec 2>/dev/null || true
  }

  convert_one anat "$t1d" "sub-${sid}_T1w"
  convert_one bold "$fmrid" "sub-${sid}_task-rest_bold"
  # DTI 保留 bval/bvec
  local dpath="${raw}/${dtid}"
  [ -d "$dpath" ] || { echo "ERROR: 无 DTI $dpath" >&2; return 1; }
  local final="${o}/sub-${sid}_dwi.nii.gz"
  if [ "$FORCE" = "1" ] || [ ! -f "$final" ]; then
    log "dcm2niix $sid dwi"
    dcm2niix -ba y -z y -f "sub-${sid}_dwi" -o "$o" "$dpath"
    shopt -s nullglob
    local made=("${o}/sub-${sid}_dwi"*.nii.gz)
    [ ${#made[@]} -gt 0 ] || { echo "ERROR: dwi 转换失败" >&2; return 1; }
    [ "${made[0]}" != "$final" ] && mv -f "${made[0]}" "$final"
    for ext in json bval bvec; do
      local m="${o}/sub-${sid}_dwi."${ext}
      [ -f "$m" ] || continue
      mv -f "$m" "${o}/sub-${sid}_dwi.${ext}"
    done
  else
    skip "$sid dwi"
  fi
}

step_fmri() {
  local sid="$1"
  local o="${OUT_ROOT}/${sid}"
  local nifti="${o}/nifti"
  local bold="${nifti}/sub-${sid}_task-rest_bold.nii.gz"
  local t1="${nifti}/sub-${sid}_T1w.nii.gz"
  local fd="${o}/fmri"
  local rid="sub-${sid}_rest"
  [ -f "$bold" ] && [ -f "$t1" ] || { log "WARNING: $sid 缺 nifti，跳过 fmri"; return 1; }
  [ -f "$ATLAS" ] || { echo "ERROR: 无模板 $ATLAS（先运行 ensure_mni_atlas.py）" >&2; exit 1; }

  if [ "$FORCE" != "1" ] && ls "${fd}/${rid}.results"/errts*.HEAD >/dev/null 2>&1; then
    skip "$sid fmri"
    return 0
  fi

  mkdir -p "$fd"
  docker_mount_ok || {
    log "ERROR: Docker 无法读取 ${DVOL}（常见：未共享 F: 盘）。请在 Docker Desktop → Resources → File sharing 加入 F:\\MRI，或用 Linux/WSL 跑本脚本。"
    return 1
  }
  log "AFNI afni_proc $sid"
  docker run --rm -v "${DVOL}:/data" "$AFNI_IMG" \
    bash -lc "cd /data/output/ppmi_pd_n7/${sid}/fmri && \
      afni_proc.py \
        -subj_id ${rid} \
        -dsets /data/output/ppmi_pd_n7/${sid}/nifti/sub-${sid}_task-rest_bold.nii.gz \
        -copy_anat /data/output/ppmi_pd_n7/${sid}/nifti/sub-${sid}_T1w.nii.gz \
        -blocks tshift align tlrc volreg blur mask scale regress \
        -radial_correlate_blocks tcat volreg \
        -tcat_remove_first_trs 0 \
        -align_opts_aea -cost lpc+ZZ -giant_move -cmass cmass \
        -tlrc_base /data/atlas/MNI152_T1_2mm.nii.gz \
        -tlrc_NL_warp \
        -volreg_align_to MIN_OUTLIER -volreg_align_e2a -volreg_tlrc_warp \
        -volreg_warp_dxyz 3 \
        -blur_size 6 \
        -mask_epi_anat yes \
        -regress_motion_per_run \
        -regress_apply_mot_types demean deriv \
        -regress_censor_motion 0.3 \
        -regress_bandpass 0.01 0.1 \
        -regress_run_clustsim no \
        -html_review_style pythonic \
        -execute"
}

step_dwi() {
  local sid="$1"
  local o="${OUT_ROOT}/${sid}"
  local nifti="${o}/nifti"
  local dwi="${nifti}/sub-${sid}_dwi.nii.gz"
  local dwi_dir="${o}/dwi"
  local fa="${dwi_dir}/dti_fa.nii.gz"

  [ -f "$dwi" ] || { log "WARNING: $sid 无 dwi"; return 1; }
  if [ "$FORCE" != "1" ] && [ -f "$fa" ]; then skip "$sid dwi"; return 0; fi

  mkdir -p "$dwi_dir"
  docker_mount_ok || return 1
  log "MRtrix $sid"
  docker run --rm -v "${DVOL}:/data" "$MRTRIX_IMG" \
    bash -lc "set -e
      cd /data/output/ppmi_pd_n7/${sid}/dwi
      mrconvert /data/output/ppmi_pd_n7/${sid}/nifti/sub-${sid}_dwi.nii.gz dwi.mif \
        -fslgrad /data/output/ppmi_pd_n7/${sid}/nifti/sub-${sid}_dwi.bvec /data/output/ppmi_pd_n7/${sid}/nifti/sub-${sid}_dwi.bval
      dwidenoise dwi.mif dwi_den.mif -force
      mrdegibbs dwi_den.mif dwi_unr.mif -force
      dwibiascorrect ants dwi_unr.mif dwi_bc.mif -force
      dwi2mask dwi_bc.mif mask.mif -force
      dwi2tensor dwi_bc.mif tensor.mif -mask mask.mif -force
      tensor2metric tensor.mif -fa dti_fa.nii.gz -force
      mrmath dwi_bc.mif mean mean_b0.nii -axis 3 -force
    "
}

step_align_fa() {
  local sid="$1"
  local o="${OUT_ROOT}/${sid}"
  local fa_native="${o}/dwi/dti_fa.nii.gz"
  local fd="${o}/fmri"
  local aligned="${o}/dwi/dti_fa_to_fmri.nii.gz"

  if [ "$FORCE" != "1" ] && [ -f "$aligned" ]; then skip "$sid align_fa"; return 0; fi
  [ -f "$fa_native" ] || return 1

  local errts
  errts="$(ls "${fd}"/sub-${sid}_rest.results/errts*.HEAD 2>/dev/null | head -1 || true)"
  [ -n "$errts" ] || { log "WARNING: $sid 无 errts"; return 1; }

  log "AFNI 配准 FA → errts 网格 $sid"
  docker run --rm -v "${DVOL}:/data" "$AFNI_IMG" \
    bash -lc "set -e
      cd /data/output/ppmi_pd_n7/${sid}/dwi
      epi=\$(ls /data/output/ppmi_pd_n7/${sid}/fmri/sub-${sid}_rest.results/errts*+tlrc.HEAD | head -1)
      epi_base=\${epi%+*}
      3dTstat -mean -prefix errts_mean /data/output/ppmi_pd_n7/${sid}/fmri/sub-${sid}_rest.results/errts*+tlrc.HEAD
      3dAllineate -base errts_mean+tlrc -input dti_fa.nii.gz -prefix dti_fa_to_fmri -cost lpa -final ws \
        -1Dmatrix_save /data/output/ppmi_pd_n7/${sid}/dwi/fa2fmri.1D
    "
}

main() {
  log "PROJ=$PROJ OUT=$OUT_ROOT STEPS=$STEPS"
  # Windows python.exe 不识别 /f/... POSIX 路径, 用 cygpath 转换 (Linux 上无 cygpath 时原样)
  ATLAS_PY="$(cygpath -w "${SCRIPT_DIR}/ensure_mni_atlas.py" 2>/dev/null || echo "${SCRIPT_DIR}/ensure_mni_atlas.py")"
  python "$ATLAS_PY"

  step_enabled() { [[ " ${STEPS} " == *" $1 "* ]]; }

  while IFS=$'\t' read -r sid t1d fmrid dtid; do
    sid="${sid//$'\r'/}"
    [ -n "$sid" ] || continue
    log "==== $sid ===="
    step_enabled dicom && step_dicom "$sid" "$t1d" "$fmrid" "$dtid" || true
    step_enabled fmri  && step_fmri "$sid" || true
    step_enabled dwi   && step_dwi "$sid" || true
    step_enabled align && step_align_fa "$sid" || true
  done < <(tail -n +2 "$SUBJECTS_TSV")
  log "完成。输出: $OUT_ROOT"
}

main "$@"