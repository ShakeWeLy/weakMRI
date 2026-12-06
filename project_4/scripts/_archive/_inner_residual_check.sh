#!/usr/bin/env bash
# 容器内执行：当前 b0_in_t1 上再做一次小范围刚体搜索，检查是否还有残余旋转/平移。
# 由 check_residual_dwi2t1.sh 拷贝到输出目录后经 docker_afni 调用。
set -euo pipefail

QC=/opt/out/dwi/align_aw
AW=/opt/out/anat_aw/${SUBJ}_aw
ANAT_SS=${QC}/anat_nsu_LPI.nii.gz
T1MASK=${QC}/t1_mask_bin.nii.gz

cd ${QC}

# 残余搜索：源已经是 T1 空间的 b0，只允许小范围刚体
3dAllineate -overwrite \
  -base ${ANAT_SS} \
  -source ${QC}/mean_b0_in_t1.nii.gz \
  -prefix ${QC}/_residual_b0.nii.gz \
  -1Dmatrix_save ${QC}/_residual.aff12.1D \
  -cost lpc+ZZ -warp shift_rotate -cmass \
  -twopass -twoblur 3 -fineblur 1 \
  -maxrot 8 -maxshf 8 \
  -final wsinc5

COR0=$(3ddot -docor ${QC}/mean_b0_in_t1.nii.gz ${ANAT_SS})
COR0=${COR0%% *}
COR1=$(3ddot -docor ${QC}/_residual_b0.nii.gz ${ANAT_SS})
COR1=${COR1%% *}
echo "NCC_before=${COR0}  NCC_after_residual=${COR1}"
echo "residual matrix:"
cat ${QC}/_residual.aff12.1D

# 残余后的 mask（看 Dice 变化）
3dAllineate -overwrite \
  -base ${ANAT_SS} \
  -source ${QC}/dwi_mask_in_t1.nii.gz \
  -1Dmatrix_apply ${QC}/_residual.aff12.1D \
  -prefix ${QC}/_residual_mask.nii.gz \
  -master ${ANAT_SS} -final NN
3dcalc -overwrite -a ${QC}/_residual_mask.nii.gz -expr "step(a-0.5)" -prefix ${QC}/_residual_mask_bin.nii.gz
ov=$(3dBrickStat -non-zero -count -mask ${QC}/_residual_mask_bin.nii.gz ${T1MASK} | tr -d "\r")
na=$(3dBrickStat -non-zero -count ${QC}/_residual_mask_bin.nii.gz | tr -d "\r")
nb=$(3dBrickStat -non-zero -count ${T1MASK} | tr -d "\r")
dice=$(awk -v ov="${ov:-0}" -v na="${na:-0}" -v nb="${nb:-0}" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
echo "Dice_after_residual=${dice}"
rm -f ${QC}/_residual_mask.nii.gz ${QC}/_residual_mask_bin.nii.gz
echo "residual check done"
