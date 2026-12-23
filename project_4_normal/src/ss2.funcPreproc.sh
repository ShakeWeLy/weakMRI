#!/usr/bin/env bash
# ss2：静息态预处理（afni_proc.py），复用 ss1 的 AW 变换
#   SUBJ=100308 SES=ses-pre bash ss2.funcPreproc.sh
source "$(dirname "$0")/config/parameters.sh"

EPI="${BIDS}/func/${SUB}_${SES}_task-rest_bold.nii.gz"
need "${EPI}" "${AW}/${SUB}_anat_nsu.nii.gz"
[ "${FORCE}" != "1" ] && ls "${FUNC}"/rest.results/errts.*HEAD >/dev/null 2>&1 && { log "[跳过] 已有 errts"; exit 0; }
rm -rf "${FUNC}"; mkdir -p "${FUNC}/work"
W="${FUNC}/work"

log "1) 去前 ${NT_RM} TR → tshift → 朝向统一"
afni 3dTcat -overwrite -prefix "${W}/tcat.nii.gz" "${EPI}[${NT_RM}..\$]"
afni 3dTshift -overwrite -tzero 0 -quintic -prefix "${W}/tshift.nii.gz" "${W}/tcat.nii.gz"
reorient "${W}/tshift.nii.gz" "${W}/epi.nii.gz"

log "2) afni_proc.py"
cd "${FUNC}"
afni afni_proc.py -subj_id rest \
  -dsets "${W}/epi.nii.gz" \
  -copy_anat "${AW}/${SUB}_anat_nsu.nii.gz" -anat_has_skull no -anat_uniform_method none \
  -blocks align tlrc volreg blur mask scale regress \
  -radial_correlate_blocks tcat volreg \
  -tcat_remove_first_trs 0 \
  -align_unifize_epi local \
  -align_opts_aea -cost lpc+ZZ -giant_move -cmass cmass -feature_size 0.5 -partial_coverage \
  -tlrc_base "${NMT}" -tlrc_NL_warp \
  -tlrc_NL_warped_dsets "${AW}/${SUB}_anat_warp2std_nsu.nii.gz" \
      "${AW}/${SUB}_anat_composite_linear_to_template.1D" "${AW}/${SUB}_anat_shft_WARP.nii.gz" \
  -volreg_align_to MIN_OUTLIER -volreg_align_e2a -volreg_tlrc_warp \
  -volreg_warp_dxyz "${FINAL_DXYZ}" -volreg_compute_tsnr yes \
  -blur_size "${BLUR_SIZE}" -mask_epi_anat yes \
  -regress_motion_per_run -regress_apply_mot_types demean deriv \
  -regress_censor_motion "${CEN_MOTION}" -regress_censor_outliers "${CEN_OUTLIERS}" \
  -regress_est_blur_errts -regress_run_clustsim no \
  -html_review_style pythonic -execute \
  || ls rest.results/errts*.HEAD >/dev/null 2>&1 || die "afni_proc 失败"

grep -E "TSNR|censor|average motion" rest.results/out.ss_review.rest.txt || true
log "完成 QC: ${FUNC}/rest.results/QC_rest/index.html"
