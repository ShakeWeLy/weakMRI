#!/usr/bin/env bash
# 旋转修复（06c 多趟刚体+朝向搜索）前后对比：同一 T1 底图，只换 dwi2t1 矩阵。
# BEFORE = 服务端旧单趟矩阵  /opt/out/../ses-post5m_service/dwi/align_aw/dwi2t1.aff12.1D
# AFTER  = 06c 矩阵          /opt/out/dwi/align_aw_06c_ref/dwi2t1.aff12.1D
set -euo pipefail
Q=/opt/out/dwi/align_aw
W=${Q}/_rotfix_cmp
mkdir -p ${W}
AW=/opt/out/anat_aw/sub-100308_aw
ANAT_SS=$(ls ${AW}/*_nsu.nii.gz | grep -v warp | head -1)
ANAT_ORI=$(3dinfo -orient "${ANAT_SS}" | tr -d "\r")
if [ "${ANAT_ORI}" != "LPI" ]; then
  3dresample -overwrite -orient LPI -prefix ${W}/anat_nsu_LPI.nii.gz -input "${ANAT_SS}"
  ANAT_SS=${W}/anat_nsu_LPI.nii.gz
fi
BEFORE=/opt/out/dwi/align_aw/_rotfix_cmp/before.aff12.1D
AFTER=/opt/out/dwi/align_aw_06c_ref/dwi2t1.aff12.1D
[ -f "${BEFORE}" ] || { echo "ERROR: 缺 BEFORE 矩阵"; exit 1; }
[ -f "${AFTER}" ] || { echo "ERROR: 缺 AFTER 矩阵"; exit 1; }

for tag in before after; do
  if [ "${tag}" = before ]; then MAT=${BEFORE}; else MAT=${AFTER}; fi
  for f in mean_b0 dti_fa dwi_mask; do
    FINAL=wsinc5; [ "${f}" = "dwi_mask" ] && FINAL=NN
    3dAllineate -overwrite -base "${ANAT_SS}" -source ${Q}/${f}_reor.nii.gz \
      -1Dmatrix_apply ${MAT} -prefix ${W}/${f}_${tag}.nii.gz -master "${ANAT_SS}" -final ${FINAL}
  done
  3dcalc -overwrite -a ${W}/dwi_mask_${tag}.nii.gz -expr "step(a-0.5)" -prefix ${W}/dwi_mask_${tag}_bin.nii.gz
  # 与真脑 mask 的 Dice
  ov=$(3dBrickStat -non-zero -count -mask ${W}/dwi_mask_${tag}_bin.nii.gz ${AW}/t1_brain_mask_fixed.nii.gz | tr -d "\r")
  na=$(3dBrickStat -non-zero -count ${W}/dwi_mask_${tag}_bin.nii.gz | tr -d "\r")
  nb=$(3dBrickStat -non-zero -count ${AW}/t1_brain_mask_fixed.nii.gz | tr -d "\r")
  dice=$(awk -v ov="${ov:-0}" -v na="${na:-0}" -v nb="${nb:-0}" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
  echo "${tag}: Dice_dwi_vs_brain=${dice}  dwi_vox=${na}"
done
# 两矩阵之间的相对旋转/平移（cat_matvec: AFTER^-1 * BEFORE 意义上的差）
cat_matvec -ONELINE ${AFTER} -I > ${W}/after_inv.aff12.1D
cat_matvec -ONELINE ${W}/after_inv.aff12.1D ${BEFORE} > ${W}/before_vs_after.aff12.1D
echo "rel_matrix:"
cat ${W}/before_vs_after.aff12.1D
echo "done"
