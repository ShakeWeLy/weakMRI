#!/usr/bin/env bash
# 容器内执行：生成"修复前"（盲配准 mat_none_lpc+ZZ）的 FA→T1→NMT，用于前后对比。
# 由 06c_before_after_qc.sh 拷贝到输出目录后通过 docker_afni 调用。
set -euo pipefail

QC=/opt/out/dwi/align_aw
S=${QC}/search
AW=/opt/out/anat_aw/sub-100308_aw
ANAT_SS=${QC}/anat_nsu_LPI.nii.gz
BASE=/opt/nmt/NMT_v2.1_sym_05mm_SS.nii.gz
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)

# 与搜索时相同的 LPI 预处理
3dresample -overwrite -orient LPI -prefix ${QC}/_fa_lpi.nii.gz -input /opt/out/dwi/dti_fa.nii.gz

# 修复前：盲配准矩阵（73.9 deg、缩放 0.85/0.87 的失败解）
3dAllineate -overwrite \
  -base ${S}/anat_1mm.nii.gz \
  -source ${QC}/_fa_lpi.nii.gz \
  -1Dmatrix_apply ${S}/mat_none_lpc+ZZ.aff12.1D \
  -master ${ANAT_SS} \
  -prefix ${QC}/dti_fa_in_t1_before.nii.gz \
  -final wsinc5

3dNwarpApply -overwrite -nwarp "${NLW} ${AFF}" \
  -source ${QC}/dti_fa_in_t1_before.nii.gz \
  -master ${BASE} -interp wsinc5 \
  -prefix ${QC}/dti_fa_in_nmt_before.nii.gz

rm -f ${QC}/_fa_lpi.nii.gz
echo "inner before-state FA done"
