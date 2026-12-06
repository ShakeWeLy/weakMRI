#!/usr/bin/env bash
# 06c：前半段改进版 b0→T1 —— 朝向自动判定（48 旋转假设 × mask Dice）
#       → 无损 affine 预摆放（只改 header，不动体数据）→ 小范围仿射精修
#       → FA/MD/b0/mask→T1→NMT → QC 图
# 适用场景：T1 在 AW 链条里带轴置换/翻转（3drefit RIP 类操作）导致
#           3dAllineate -maxrot 90 跨不过 180° 旋转、掉局部极小（Dice≈0.006）。
#
# 用法:
#   SUBJ=sub-100308 SES=ses-post5m OUT_TAG=100308/ses-post5m bash project_4/scripts/06c_dwi2t1_autofix.sh
set -euo pipefail
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

PY="${PY:-/f/MRI/.tmp_ppt_venv/Scripts/python.exe}"
AW="${ANAT_DIR}/${SUBJ}_aw"
QC="${DWI_DIR}/align_aw"
INIT="${QC}/auto_init"
LOG="${LOG_DIR}/06c_dwi2t1_autofix_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "${INIT}" "${LOG_DIR}"

for f in "${DWI_DIR}/mean_b0.nii.gz" "${DWI_DIR}/dti_fa.nii.gz" "${DWI_DIR}/dti_md.nii.gz" "${DWI_DIR}/dwi_mask.nii.gz"; do
  [ -f "${f}" ] || { echo "ERROR: 缺少 ${f}" >&2; exit 1; }
done
ANAT_NSU="$(ls "${AW}"/*_anat_nsu.nii.gz 2>/dev/null | grep -v warp | head -1)"
AFF="$(ls "${AW}"/*_composite_linear_to_template.1D | head -1)"
NLW="$(ls "${AW}"/*_shft_WARP.nii.gz | head -1)"
T1MASK="$(ls "${AW}"/*_anat_mask.nii.gz 2>/dev/null | head -1 || true)"
[ -n "${ANAT_NSU}" ] && [ -f "${AFF}" ] && [ -f "${NLW}" ] || {
  echo "ERROR: AW 不完整: ${AW}" >&2; exit 1; }

echo "==== 06c dwi2t1 autofix ${SUBJ} ${SES} ====" | tee "${LOG}"

# ---- 1) 朝向自动判定 + 预摆放（本机 Python，nibabel，只改 affine）----
echo "---- 1) 朝向搜索/预摆放 ----" | tee -a "${LOG}"
DWI_DIR_WIN="$(cygpath -w "${DWI_DIR}")"
T1_MASK_WIN="$(cygpath -w "${T1MASK}")"
PY_SCRIPT="$(cygpath -w "${SCRIPT_DIR}/orient_autofix_dwi2t1.py")"
if [ "${SKIP_SEARCH:-0}" != "1" ]; then
  DWI_DIR="${DWI_DIR_WIN}" T1_MASK="${T1_MASK_WIN}" \
    "${PY}" "${PY_SCRIPT}" 2>&1 | tee -a "${LOG}"
fi
[ -f "${INIT}/mean_b0_init.nii.gz" ] || { echo "ERROR: 预摆放失败" >&2; exit 1; }

# ---- 2) AFNI：小范围精修 + 应用 + NMT + QC ----
docker_afni bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}
AW=/opt/out/anat_aw/'"${SUBJ}"'_aw
INIT=/opt/out/dwi/align_aw/auto_init
QC=/opt/out/dwi/align_aw
BASE=/opt/nmt/NMT_v2.1_sym_05mm_SS.nii.gz
cd "${QC}"

ANAT_SS=$(ls ${AW}/*_anat_nsu.nii.gz | grep -v warp | head -1)
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)
T1MASK=$(ls ${AW}/*_anat_mask.nii.gz 2>/dev/null | head -1 || true)

# T1 统一到 LPI（与 DWI 侧一致）
ORI=$(3dinfo -orient "${ANAT_SS}" | tr -d "\r")
if [ "${ORI}" != "LPI" ]; then
  echo "NOTE: ANAT_SS orient=${ORI} -> resample LPI"
  3dresample -overwrite -orient LPI -prefix ${QC}/anat_nsu_LPI.nii.gz -input "${ANAT_SS}"
  ANAT_SS=${QC}/anat_nsu_LPI.nii.gz
fi
WEIGHT_OPT=""
if [ -n "${T1MASK}" ] && [ -f "${T1MASK}" ]; then
  MORI=$(3dinfo -orient "${T1MASK}" | tr -d "\r")
  if [ "${MORI}" != "LPI" ]; then
    3dresample -overwrite -orient LPI -prefix ${QC}/anat_mask_LPI.nii.gz -input "${T1MASK}"
    T1MASK=${QC}/anat_mask_LPI.nii.gz
  fi
  3dcalc -overwrite -a "${T1MASK}" -expr "step(a)" -prefix ${QC}/t1_mask_bin.nii.gz
  WEIGHT_OPT="-weight ${T1MASK}"
fi

if [ "${SKIP_SEARCH:-0}" != "1" ]; then

echo "==== 2) 多趟刚体精修（15/12 → 8/8 → 4/4），候选矩阵按 mask-Dice 实测选优 ===="
printf "1 0 0 0  0 1 0 0  0 0 1 0\n" > ${QC}/_identity.aff12.1D

CUR=${INIT}/mean_b0_init.nii.gz
i=0
for RS in "15 12" "8 8" "4 4"; do
  set -- ${RS}
  MAXROT=$1
  MAXSHF=$2
  i=$((i+1))
  # 刚体精修（shift_rotate，6 自由度，不允许缩放/剪切，避免 mask-Dice 被“放大体积”作弊）
  3dAllineate -overwrite \
    -base "${ANAT_SS}" \
    -source ${CUR} \
    -prefix ${QC}/_try_b0_${i}.nii.gz \
    -1Dmatrix_save ${QC}/_pass_${i}.aff12.1D \
    -cost lpc+ZZ -warp shift_rotate -cmass \
    -twopass -twoblur 3 -fineblur 1 \
    -maxrot ${MAXROT} -maxshf ${MAXSHF} -source_automask+2 \
    ${WEIGHT_OPT} -final wsinc5
  CUR=${QC}/_try_b0_${i}.nii.gz
done

# 候选矩阵：单趟 + 两种乘积顺序的组合（cat_matvec 乘序约定不可靠，
# 因此两种顺序都生成，用 dwi_mask vs T1 mask 的实测 Dice 选优）
cat_matvec -ONELINE ${QC}/_pass_2.aff12.1D ${QC}/_pass_1.aff12.1D > ${QC}/_cA.aff12.1D
cat_matvec -ONELINE ${QC}/_pass_1.aff12.1D ${QC}/_pass_2.aff12.1D > ${QC}/_cB.aff12.1D
cat_matvec -ONELINE ${QC}/_pass_3.aff12.1D ${QC}/_pass_2.aff12.1D ${QC}/_pass_1.aff12.1D > ${QC}/_cC.aff12.1D
cat_matvec -ONELINE ${QC}/_pass_1.aff12.1D ${QC}/_pass_2.aff12.1D ${QC}/_pass_3.aff12.1D > ${QC}/_cD.aff12.1D

DICE_BEST=-1
COR_BEST=-1
for CAND in _identity _pass_1 _cA _cB _cC _cD; do
  MAT=${QC}/${CAND}.aff12.1D
  3dAllineate -overwrite \
    -base "${ANAT_SS}" \
    -source ${INIT}/dwi_mask_init.nii.gz \
    -1Dmatrix_apply ${MAT} \
    -prefix ${QC}/_cand_mask.nii.gz \
    -master "${ANAT_SS}" -final NN
  3dcalc -overwrite -a ${QC}/_cand_mask.nii.gz -expr "step(a-0.5)" \
    -prefix ${QC}/_cand_mask_bin.nii.gz
  ov=$(3dBrickStat -non-zero -count -mask ${QC}/_cand_mask_bin.nii.gz ${T1MASK} | tr -d "\r")
  na=$(3dBrickStat -non-zero -count ${QC}/_cand_mask_bin.nii.gz | tr -d "\r")
  nb=$(3dBrickStat -non-zero -count ${T1MASK} | tr -d "\r")
  DICE=$(awk -v ov="${ov:-0}" -v na="${na:-0}" -v nb="${nb:-0}" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
  3dAllineate -overwrite \
    -base "${ANAT_SS}" \
    -source ${INIT}/mean_b0_init.nii.gz \
    -1Dmatrix_apply ${MAT} \
    -prefix ${QC}/_cand_b0.nii.gz \
    -master "${ANAT_SS}" -final wsinc5
  COR=$(3ddot -docor ${QC}/_cand_b0.nii.gz "${ANAT_SS}")
  COR=${COR%% *}
  echo "cand ${CAND}: Dice=${DICE} NCC=${COR}"
  BETTER=0
  awk -v a="${DICE}" -v b="${DICE_BEST}" "BEGIN{exit !(a+0 > b+0)}" && BETTER=1
  if [ "${BETTER}" = "1" ]; then
    DICE_BEST=${DICE}
    COR_BEST=${COR}
    cp -f ${MAT} ${QC}/dwi2t1.aff12.1D
  fi
done
echo "best candidate: Dice=${DICE_BEST} NCC=${COR_BEST}"
rm -f ${QC}/_try_b0_*.nii.gz ${QC}/_cand_mask.nii.gz ${QC}/_cand_mask_bin.nii.gz ${QC}/_cand_b0.nii.gz
cat_matvec ${QC}/dwi2t1.aff12.1D -I > ${QC}/t12dwi.aff12.1D

else
  echo "==== 2) SKIP_SEARCH=1：复用已有 ${QC}/dwi2t1.aff12.1D ===="
  cat_matvec ${QC}/dwi2t1.aff12.1D -I > ${QC}/t12dwi.aff12.1D
fi

echo "==== 3) b0/FA/MD/mask -> T1 ===="
for f in mean_b0 dti_fa dti_md dwi_mask; do
  FINAL=wsinc5; [ "${f}" = "dwi_mask" ] && FINAL=NN
  3dAllineate -overwrite \
    -base "${ANAT_SS}" \
    -source ${INIT}/${f}_init.nii.gz \
    -1Dmatrix_apply ${QC}/dwi2t1.aff12.1D \
    -prefix ${QC}/${f}_in_t1.nii.gz \
    -master "${ANAT_SS}" -final ${FINAL}
done
3dcalc -overwrite -a ${QC}/dwi_mask_in_t1.nii.gz -expr "step(a-0.5)" \
  -prefix ${QC}/dwi_mask_in_t1_bin.nii.gz

echo "==== 4) Dice ===="
if [ -f ${QC}/t1_mask_bin.nii.gz ]; then
  ov=$(3dBrickStat -non-zero -count -mask ${QC}/dwi_mask_in_t1_bin.nii.gz ${QC}/t1_mask_bin.nii.gz | tr -d "\r")
  na=$(3dBrickStat -non-zero -count ${QC}/dwi_mask_in_t1_bin.nii.gz | tr -d "\r")
  nb=$(3dBrickStat -non-zero -count ${QC}/t1_mask_bin.nii.gz | tr -d "\r")
  dice=$(awk -v ov="${ov:-0}" -v na="${na:-0}" -v nb="${nb:-0}" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
  {
    echo "overlap_voxels=${ov}"
    echo "dwi_mask_voxels=${na}"
    echo "t1_mask_voxels=${nb}"
    echo "Dice_dwi_vs_t1=${dice}"
    echo "note=06c autofix (orient autodetect + multi-pass rigid refine, Dice 选优)"
    echo "DICE_best=${DICE_BEST:-NA}"
    echo "NCC_best=${COR_BEST:-NA}"
  } | tee ${QC}/dice_dwi_t1.txt
fi

echo "==== 5) -> NMT ===="
for f in dti_fa dti_md mean_b0; do
  [ "${f}" = "mean_b0" ] && SRC=${QC}/mean_b0_in_t1.nii.gz || SRC=${QC}/${f}_in_t1.nii.gz
  3dNwarpApply -overwrite -nwarp "${NLW} ${AFF}" \
    -source ${SRC} -master ${BASE} -interp wsinc5 \
    -prefix ${QC}/${f}_in_nmt.nii.gz
done

echo "==== 6) QC ===="
@chauffeur_afni -ulay ${INIT}/mean_b0_init.nii.gz -olay "${ANAT_SS}" \
  -prefix ${QC}/qc_b0_t1_before_al -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay "${ANAT_SS}" -olay ${QC}/mean_b0_in_t1.nii.gz \
  -prefix ${QC}/qc_b0_on_t1 -func_range 1100 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 5 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay "${ANAT_SS}" -olay ${QC}/dti_fa_in_t1.nii.gz \
  -prefix ${QC}/qc_fa_on_t1 -func_range 0.6 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay "${ANAT_SS}" -olay ${QC}/dwi_mask_in_t1_bin.nii.gz \
  -prefix ${QC}/qc_dwimask_on_t1 -func_range 1 -cbar Reds_and_Blues_Inv \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${BASE} -olay ${QC}/dti_fa_in_nmt.nii.gz \
  -prefix ${QC}/qc_fa_on_nmt -func_range 0.6 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 06c 完成 ===="
cat ${QC}/dice_dwi_t1.txt
ls ${QC}/dti_fa_in_t1.nii.gz ${QC}/dti_fa_in_nmt.nii.gz ${QC}/dwi2t1.aff12.1D
' 2>&1 | tee -a "${LOG}"

echo "QC 目录: ${QC}"
