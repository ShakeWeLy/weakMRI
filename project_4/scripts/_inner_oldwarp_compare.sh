#!/usr/bin/env bash
# 用旧 AW warp 重采样 FA→NMT，供新旧对比（只生成对比用临时件）。
set -euo pipefail
OLD=/opt/out/anat_aw/${OLD_AW_DIR}
Q=/opt/out/dwi/align_aw
NEW=/opt/out/anat_aw/sub-100308_aw
3dNwarpApply -overwrite -nwarp "${OLD}/sub-100308_anat_shft_WARP.nii.gz ${OLD}/sub-100308_anat_composite_linear_to_template.1D" \
  -source ${Q}/dti_fa_in_t1.nii.gz -master /opt/nmt/NMT_v2.1_sym_05mm_SS.nii.gz -interp wsinc5 \
  -prefix ${Q}/_old_dti_fa_in_nmt.nii.gz
3dcalc -overwrite -a ${OLD}/sub-100308_anat_warp2std_nsu.nii.gz -expr "step(a)" -prefix ${Q}/_old_t1warp_bin.nii.gz
3dcalc -overwrite -a ${NEW}/sub-100308_anat_warp2std_nsu.nii.gz -expr "step(a)" -prefix ${Q}/_new_t1warp_bin.nii.gz
3dcopy -overwrite ${OLD}/sub-100308_anat_warp2std_nsu.nii.gz ${Q}/_old_t1warp_nsu.nii.gz
echo done
