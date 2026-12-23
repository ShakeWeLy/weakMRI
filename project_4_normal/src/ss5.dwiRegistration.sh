#!/usr/bin/env bash
# ss5：b0 → T1（刚体+仿射，单趟）→ NMT；图谱/组织 → DWI
#   SUBJ=100308 SES=ses-pre bash ss5.dwiRegistration.sh
# T1 权重掩膜用去颅 T1 的 3dAutomask，不用 AW 的 *_anat_mask（剥颅失败时会含头皮，
# 让 Dice 失真、把拟合拽向头皮）。ss1 修好剥颅后单趟即可收敛（100308/post5m 已验证）。
source "$(dirname "$0")/config/parameters.sh"

need "${DWI}/mean_b0.nii.gz" "${DWI}/fa.nii.gz" "${AW}/${SUB}_anat_nsu.nii.gz"
done_or_force "${REG}/fa_in_nmt.nii.gz"
mkdir -p "${REG}"; cd "${REG}"

log "1) T1 / DWI 统一到 LPI"
afni 3dresample -overwrite -orient LPI -prefix t1.nii.gz -input "${AW}/${SUB}_anat_nsu.nii.gz"
afni 3dAutomask -overwrite -prefix t1_mask.nii.gz t1.nii.gz
for f in mean_b0 fa md mask; do reorient "${DWI}/$f.nii.gz" "${f}_reor.nii.gz"; done
afni 3dcalc -overwrite -a mask_reor.nii.gz -expr 'step(a-0.5)' -prefix mask_reor.nii.gz

log "2) b0 → T1"
# 100308/post5m：T1 与 DWI 头位差 ~15°（yaw −14°），-maxrot 90 + automask 权重单趟即可吸收，
# 不再需要旧 06c 的多趟+朝向搜索（实测 dwi_dice 0.889，正常 session 0.88）
afni 3dAllineate -overwrite -base t1.nii.gz -source mean_b0_reor.nii.gz \
  -prefix mean_b0_in_t1.nii.gz -1Dmatrix_save dwi2t1.aff12.1D \
  -cost lpc+ZZ -warp affine_general -cmass -twopass -twoblur 3 -fineblur 1 \
  -maxrot 90 -maxshf 50 -source_automask+2 -weight t1_mask.nii.gz -final wsinc5
afni cat_matvec -ONELINE dwi2t1.aff12.1D -I > t12dwi.aff12.1D
for f in fa md mask; do
  interp=wsinc5; [ "$f" = mask ] && interp=NN
  afni 3dAllineate -overwrite -base t1.nii.gz -source "${f}_reor.nii.gz" \
    -1Dmatrix_apply dwi2t1.aff12.1D -prefix "${f}_in_t1.nii.gz" -final "${interp}"
done
d=$(dice mask_in_t1.nii.gz t1_mask.nii.gz)
echo "${d}" > "${QC}/dwi_dice.txt"; log "Dice(DWI mask, T1 mask)=${d}"
awk -v d="$d" -v m="${DWI_MIN_DICE}" 'BEGIN{exit !(d<m)}' && die "Dice 过低，停止（检查朝向/ORIENT_REFIT）"

log "3) → NMT"
WARP="${AW}/${SUB}_anat_shft_WARP.nii.gz ${AW}/${SUB}_anat_composite_linear_to_template.1D"
for f in fa md mean_b0; do
  afni 3dNwarpApply -overwrite -nwarp "${WARP}" -source "${f}_in_t1.nii.gz" \
    -master "${NMT}" -interp wsinc5 -prefix "${f}_in_nmt.nii.gz"
done

log "4) 图谱 / 组织 → DWI（ss7 节点用）"
if [ "${ATLAS}" = CHARM ]; then
  afni 3dTcat -overwrite -prefix atlas_t1.nii.gz "${AW}/CHARM_in_${SUB}_anat.nii.gz[${ATLAS_LEVEL}]"
else
  afni 3dcopy -overwrite "${AW}/D99_in_${SUB}_anat.nii.gz" atlas_t1.nii.gz
fi
afni 3dinfo -labeltable atlas_t1.nii.gz > atlas_labeltable.txt || true
afni 3dAllineate -overwrite -base mean_b0_reor.nii.gz -source atlas_t1.nii.gz \
  -1Dmatrix_apply t12dwi.aff12.1D -prefix nodes_reor.nii.gz -final NN
SEG=$(ls "${AW}"/SEG_in_*_anat.nii.gz 2>/dev/null | head -1 || true)
[ -n "${SEG}" ] && afni 3dAllineate -overwrite -base mean_b0_reor.nii.gz -source "${SEG}" \
  -1Dmatrix_apply t12dwi.aff12.1D -prefix seg_reor.nii.gz -final NN

for p in "mean_b0_in_t1 t1.nii.gz 1100" "fa_in_t1 t1.nii.gz 0.6" "fa_in_nmt ${NMT} 0.6"; do
  set -- $p
  afni @chauffeur_afni -ulay "$2" -olay "$1.nii.gz" -prefix "${QC}/$1" -func_range "$3" \
    -cbar hot_col -set_dicom_xyz 0 -6 17 -opacity 5 -montx 3 -monty 1 \
    -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
done
log "完成"
