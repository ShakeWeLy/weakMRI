#!/usr/bin/env bash
# 容器内执行：评估候选 dwi2t1 矩阵（T1 mask Dice / b0-T1 NMT / FA→NMT brainmask Dice）。
set -euo pipefail

QC=/opt/out/dwi/align_aw
AW=/opt/out/anat_aw/${SUBJ}_aw
INIT=${QC}/auto_init
ANAT_SS=${QC}/anat_nsu_LPI.nii.gz
T1MASK=${QC}/t1_mask_bin.nii.gz
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)
BASE=/opt/nmt/NMT_v2.1_sym_05mm_SS.nii.gz
BM=${AW}/NMT_v2.1_sym_05mm_brainmask.nii.gz
cd ${QC}

# 候选矩阵
cat_matvec -ONELINE _pass_2.aff12.1D _pass_1.aff12.1D > _c2_p2xp1.aff12.1D
cat_matvec -ONELINE _pass_1.aff12.1D _pass_2.aff12.1D > _c3_p1xp2.aff12.1D
cat_matvec -ONELINE _residual.aff12.1D _pass_1.aff12.1D > _c4_rxp1.aff12.1D
cat_matvec -ONELINE _pass_1.aff12.1D _residual.aff12.1D > _c5_p1xr.aff12.1D
cat_matvec -ONELINE _pass_3.aff12.1D _pass_2.aff12.1D _pass_1.aff12.1D > _c6_p3xp2xp1.aff12.1D

echo "name dice_t1 ncc_b0t1 fa_nmt_dice fa_nmt_inside"
eval_mat() {
  local name=$1 mat=$2
  3dAllineate -overwrite -base ${ANAT_SS} -source ${INIT}/dwi_mask_init.nii.gz \
    -1Dmatrix_apply ${mat} -prefix _e_mask.nii.gz -master ${ANAT_SS} -final NN
  3dcalc -overwrite -a _e_mask.nii.gz -expr "step(a-0.5)" -prefix _e_mask_bin.nii.gz
  local ov na nb dice
  ov=$(3dBrickStat -non-zero -count -mask _e_mask_bin.nii.gz ${T1MASK} | tr -d "\r")
  na=$(3dBrickStat -non-zero -count _e_mask_bin.nii.gz | tr -d "\r")
  nb=$(3dBrickStat -non-zero -count ${T1MASK} | tr -d "\r")
  dice=$(awk -v ov="${ov:-0}" -v na="${na:-0}" -v nb="${nb:-0}" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")

  3dAllineate -overwrite -base ${ANAT_SS} -source ${INIT}/mean_b0_init.nii.gz \
    -1Dmatrix_apply ${mat} -prefix _e_b0.nii.gz -master ${ANAT_SS} -final wsinc5
  local cor
  cor=$(3ddot -docor _e_b0.nii.gz ${ANAT_SS})
  cor=${cor%% *}

  3dAllineate -overwrite -base ${ANAT_SS} -source ${INIT}/dti_fa_init.nii.gz \
    -1Dmatrix_apply ${mat} -prefix _e_fa_t1.nii.gz -master ${ANAT_SS} -final wsinc5
  3dNwarpApply -overwrite -nwarp "${NLW} ${AFF}" -source _e_fa_t1.nii.gz \
    -master ${BASE} -interp wsinc5 -prefix _e_fa_nmt.nii.gz
  3dcalc -overwrite -a _e_fa_nmt.nii.gz -expr "step(a-0.05)" -prefix _e_fa_nmt_bin.nii.gz
  local ov2 na2 nb2 dice2 inside
  ov2=$(3dBrickStat -non-zero -count -mask _e_fa_nmt_bin.nii.gz ${BM} | tr -d "\r")
  na2=$(3dBrickStat -non-zero -count _e_fa_nmt_bin.nii.gz | tr -d "\r")
  nb2=$(3dBrickStat -non-zero -count ${BM} | tr -d "\r")
  dice2=$(awk -v ov="${ov2:-0}" -v na="${na2:-0}" -v nb="${nb2:-0}" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
  inside=$(awk -v ov="${ov2:-0}" -v na="${na2:-0}" "BEGIN{printf \"%.4f\", (na>0?ov/na:0)}")
  echo "${name} ${dice} ${cor} ${dice2} ${inside}"
}

eval_mat C1_p1        _pass_1.aff12.1D
eval_mat C2_p2xp1     _c2_p2xp1.aff12.1D
eval_mat C3_p1xp2     _c3_p1xp2.aff12.1D
eval_mat C4_rxp1      _c4_rxp1.aff12.1D
eval_mat C5_p1xr      _c5_p1xr.aff12.1D
eval_mat C6_p3xp2xp1  _c6_p3xp2xp1.aff12.1D

rm -f _e_mask.nii.gz _e_mask_bin.nii.gz _e_b0.nii.gz _e_fa_t1.nii.gz _e_fa_nmt.nii.gz _e_fa_nmt_bin.nii.gz
echo "eval done"
