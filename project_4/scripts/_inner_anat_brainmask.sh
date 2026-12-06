#!/usr/bin/env bash
# 容器内执行：修复 AW skull-strip → 重建被试空间脑 mask → 重跑 @animal_warper。
# 由 01b_anat_brainmask_autofix.sh 经 docker_afni 调用（env 传 PHASE2 / DWI_MASK）。
#
# 针对的异常：AW 的 skull-strip 残缺/膨胀（掩膜含头皮），把 T1→NMT 配准拖变形，
# warped T1 只盖住模板脑 ~60%（anat_dice 被体积上限卡在 0.75）。
set -euo pipefail

AW=/opt/out/anat_aw/${SUBJ}_aw
W=/opt/out/anat_aw/_fixmask_${SUBJ}
NMT_DIR=/opt/nmt
BASE=${NMT_DIR}/NMT_v2.1_sym_05mm_SS.nii.gz
BMASK=${NMT_DIR}/NMT_v2.1_sym_05mm_brainmask.nii.gz
DWIMASK=${DWI_MASK:-/opt/out/dwi/align_aw/dwi_mask_in_t1_bin.nii.gz}
mkdir -p ${W}

[ -f "${AW}/${SUBJ}_anat.nii.gz" ] || { echo "ERROR: 找不到 AW 输入 T1"; exit 1; }
[ -f "${BASE}" ] || { echo "ERROR: 找不到 NMT"; exit 1; }
T1=${W}/${SUBJ}_anat.nii.gz
cp -f ${AW}/${SUBJ}_anat.nii.gz ${T1}

VOXCMS3=$(3dinfo -ad3 "${T1}" | awk "{printf \"%.6f\", \$1*\$2*\$3/1000}")
echo "T1 voxel = ${VOXCMS3} cm3"

echo "==== 1) 候选脑 mask ===="
# A: 3dSkullStrip
3dSkullStrip -overwrite -input "${T1}" -prefix ${W}/ss_vol.nii.gz -orig_vol -ld 30 >& ${W}/log_ss.txt \
  || echo "WARN: 3dSkullStrip 失败，跳过 A"
3dcalc -overwrite -a ${W}/ss_vol.nii.gz -expr "step(a)" -prefix ${W}/m_ss.nii.gz >& /dev/null || true
# B: DWI b0 脑 mask（06c 产物，不扩张——扩张会把掩膜撑大拖坏配准）
if [ -f "${DWIMASK}" ]; then
  3dcalc -overwrite -a "${DWIMASK}" -expr "step(a)" -prefix ${W}/m_dwi.nii.gz >& /dev/null
else
  echo "WARN: 缺 DWI mask ${DWIMASK}"
  cp -f ${W}/m_ss.nii.gz ${W}/m_dwi.nii.gz
fi
[ -f ${W}/m_ss.nii.gz ] || cp -f ${W}/m_dwi.nii.gz ${W}/m_ss.nii.gz
# 候选 A = 3dSkullStrip；候选 B = fill(A ∪ DWI)
3dmask_tool -overwrite -input ${W}/m_ss.nii.gz -fill_holes -prefix ${W}/cand_A.nii.gz >& /dev/null
3dcalc -overwrite -a ${W}/m_ss.nii.gz -b ${W}/m_dwi.nii.gz -expr "step(a+b)" -prefix ${W}/m_union.nii.gz >& /dev/null
3dmask_tool -overwrite -input ${W}/m_union.nii.gz -fill_holes -prefix ${W}/cand_B.nii.gz >& /dev/null

for f in m_ss m_dwi cand_A cand_B; do
  v=$(3dBrickStat -non-zero -count ${W}/${f}.nii.gz | tr -d "\r")
  awk -v v="${v:-0}" -v x="${VOXCMS3}" -v n="$f" "BEGIN{printf \"%-16s %8.1f cm3\n\", n, v*x}"
done

echo "==== 2) 快速仿射验证（候选 -> NMT），按 Dice 选优 ===="
BEST=""; BESTD=-1
for C in cand_A cand_B; do
  3dcalc -overwrite -a "${T1}" -b ${W}/${C}.nii.gz -expr "a*b" -prefix ${W}/t1_brain_${C}.nii.gz >& /dev/null
  3dAllineate -overwrite \
    -base "${BASE}" -source ${W}/t1_brain_${C}.nii.gz \
    -prefix ${W}/t1_brain_2nmt_${C}.nii.gz -1Dmatrix_save ${W}/quick_${C}.aff12.1D \
    -cost lpa -warp affine_general -cmass -twopass -twoblur 3 -fineblur 1 \
    -maxrot 90 -maxshf 30 -maxscl 1.6 -source_automask+2 -final wsinc5 >& ${W}/log_quick_${C}.txt
  3dcalc -overwrite -a ${W}/t1_brain_2nmt_${C}.nii.gz -expr "step(a-0.02)" -prefix ${W}/b_${C}.nii.gz >& /dev/null
  ov=$(3dBrickStat -non-zero -count -mask ${W}/b_${C}.nii.gz "${BMASK}" | tr -d "\r")
  na=$(3dBrickStat -non-zero -count ${W}/b_${C}.nii.gz | tr -d "\r")
  nb=$(3dBrickStat -non-zero -count "${BMASK}" | tr -d "\r")
  qdice=$(awk -v ov="${ov:-0}" -v na="${na:-0}" -v nb="${nb:-0}" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
  qinside=$(awk -v ov="${ov:-0}" -v na="${na:-0}" "BEGIN{printf \"%.4f\", (na>0?ov/na:0)}")
  echo "${C}: Dice=${qdice}  inside=${qinside}  warped_vol=$(awk -v v="${na:-0}" -v x="${VOXCMS3}" "BEGIN{printf \"%.1f\", v*x}")cm3"
  awk -v d="${qdice}" -v b="${BESTD}" "BEGIN{exit !(d>b)}" && { BEST="${C}"; BESTD="${qdice}"; }
done
cp -f ${W}/${BEST}.nii.gz ${W}/t1_brain_mask.nii.gz
echo "selected mask = ${BEST} (Dice=${BESTD})"

# 06c 的 dwi_mask vs 新脑 mask（看 06c 实际水平）
if [ -f "${DWIMASK}" ]; then
  ov2=$(3dBrickStat -non-zero -count -mask "${DWIMASK}" ${W}/t1_brain_mask.nii.gz | tr -d "\r")
  na2=$(3dBrickStat -non-zero -count "${DWIMASK}" | tr -d "\r")
  nb2=$(3dBrickStat -non-zero -count ${W}/t1_brain_mask.nii.gz | tr -d "\r")
  d2=$(awk -v ov="${ov2:-0}" -v na="${na2:-0}" -v nb="${nb2:-0}" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
  echo "dwi_mask_vs_fixed_brainmask: Dice=${d2}"
fi

if [ "${PHASE2:-0}" != "1" ]; then
  echo "==== PHASE2=0：止步于 mask/验证，AW 重跑未执行 ===="
  exit 0
fi

echo "==== 3) 预剥颅 T1 + 重跑 @animal_warper ===="
# 这版 @animal_warper 无 -brainmask 选项；改为把 T1 预先用新脑 mask 剥好再作为 -input
3dcalc -overwrite -a "${T1}" -b ${W}/t1_brain_mask.nii.gz -expr "a*b" -prefix ${W}/${SUBJ}_anat_ss.nii.gz >& /dev/null
OLD=/opt/out/anat_aw/${SUBJ}_aw_OLD_$(date +%Y%m%d_%H%M%S)
mv "${AW}" "${OLD}"
echo "旧 AW -> ${OLD}"
CHARM=${NMT_DIR}/CHARM_in_NMT_v2.1_sym_05mm.nii.gz
D99=${NMT_DIR}/D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz
ATLAS_ARGS=()
if [ -f "${CHARM}" ] && [ -f "${D99}" ]; then
  ATLAS_ARGS=(-atlas_followers "${CHARM}" "${D99}" -atlas_abbrevs CHARM D99)
fi
if ! @animal_warper \
  -echo \
  -input            ${W}/${SUBJ}_anat_ss.nii.gz \
  -input_abbrev     ${SUBJ}_anat \
  -base             "${BASE}" \
  -base_abbrev      NMT2 \
  ${ATLAS_ARGS[@]+"${ATLAS_ARGS[@]}"} \
  -skullstrip       "${BMASK}" \
  -align_centers_meth cm \
  -no_surfaces \
  -outdir          ${AW} >& ${W}/log_aw.txt; then
  echo "ERROR: @animal_warper 失败，日志尾部："
  tail -20 ${W}/log_aw.txt
  exit 1
fi
tail -5 ${W}/log_aw.txt
cp -f ${W}/t1_brain_mask.nii.gz ${AW}/t1_brain_mask_fixed.nii.gz

echo "==== 4) 重算 anat_dice ===="
WARP_SS=$(ls ${AW}/*_warp2std_nsu.nii.gz 2>/dev/null | head -1)
3dcalc -overwrite -a "${WARP_SS}" -expr "step(a)" -prefix ${W}/warp_ss_bin.nii.gz >& /dev/null
3dcalc -overwrite -a "${BASE}" -expr "step(a)" -prefix ${W}/nmt_ss_bin.nii.gz >& /dev/null
ov=$(3dBrickStat -non-zero -count -mask ${W}/warp_ss_bin.nii.gz ${W}/nmt_ss_bin.nii.gz | tr -d "\r")
na=$(3dBrickStat -non-zero -count ${W}/warp_ss_bin.nii.gz | tr -d "\r")
nb=$(3dBrickStat -non-zero -count ${W}/nmt_ss_bin.nii.gz | tr -d "\r")
dice=$(awk -v ov="${ov:-0}" -v na="${na:-0}" -v nb="${nb:-0}" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
echo "Dice(warped T1 SS, NMT SS)=${dice}"
mkdir -p /opt/out/qc
echo "${dice}" > /opt/out/qc/anat_dice.txt
echo "${dice}" > ${W}/anat_dice.txt
echo "fixmask done"
