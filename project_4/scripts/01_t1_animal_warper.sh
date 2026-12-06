#!/usr/bin/env bash
# 01：术前 T1 -> NMT v2.1（@animal_warper）+ QC
# 朝向与 project_2/scripts_v3 相同，且必须在对齐之前做完：
#   deoblique -> LPI -> 3drefit RIP -> LPI -> @animal_warper
# RIP 相对排好的 LPI：对调第 1、2 张 QC（水平面/冠状面），第 3 张（矢状面）镜像。
# 输出: E:/MRI/project_4/150222_pre/anat_aw/  与  qc/
#
#   bash project_4/scripts/01_t1_animal_warper.sh
#   FORCE=1 bash project_4/scripts/01_t1_animal_warper.sh   # 强制重跑（旧结果改名保留）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
mkdir_out
ensure_atlas

T1_BASH="${NIFTI_DIR}/${SUBJ}_${SES}_T1w.nii.gz"
AW_BASH="${ANAT_DIR}/${SUBJ}_aw"
LOG="${LOG_DIR}/01_animal_warper_$(date +%Y%m%d_%H%M%S).log"

if [ ! -f "${T1_BASH}" ]; then
  echo "ERROR: 缺少 T1，请先运行 00_dicom2nifti.sh: ${T1_BASH}" >&2
  exit 1
fi
if [ ! -f "${NMT_BASH}/NMT_v2.1_sym_05mm_SS.nii.gz" ]; then
  echo "ERROR: 找不到 NMT 模板: ${NMT_BASH}" >&2
  exit 1
fi

if [ "${FORCE}" != "1" ] && [ -f "${AW_BASH}/${SUBJ}_anat_nsu.nii.gz" ]; then
  echo "[跳过] AW 已有结果: ${AW_BASH}" | tee -a "${LOG}"
  exit 0
fi

{
  echo "==== 01 AW ${SUBJ} ${SES} ===="
  echo "T1: ${T1_BASH}"
  echo "NMT: ${NMT_HOST}"
  echo "orient_refit: ${SESSION_ORIENT_REFIT:-none}"
  echo "输出: ${OUT_HOST}/anat_aw/"

  docker_afni bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

IN=/opt/out/nifti/${SUBJ}_${SES}_T1w.nii.gz
AWDIR=/opt/out/anat_aw
AW=${AWDIR}/${SUBJ}_aw
WORK=${AWDIR}/work
QC=/opt/out/qc
BASE=/opt/nmt/NMT_v2.1_sym_05mm_SS.nii.gz
BMASK=/opt/nmt/NMT_v2.1_sym_05mm_brainmask.nii.gz
SEG=/opt/nmt/NMT_v2.1_sym_05mm_segmentation.nii.gz
CHARM=/opt/nmt/CHARM_in_NMT_v2.1_sym_05mm.nii.gz
D99=/opt/nmt/D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz

mkdir -p ${WORK} ${QC}
cd ${WORK}

if [ -d ${AW} ]; then
  ts=$(date +%Y%m%d_%H%M%S)
  mv ${AW} ${AWDIR}/${SUBJ}_aw_OLD_${ts}
fi

echo "==== 1) deoblique + LPI ===="
3dWarp -overwrite -deoblique -prefix ${SUBJ}_T1w_deob.nii.gz ${IN}
3dresample -overwrite -orient LPI -prefix ${SUBJ}_T1w_LPI.nii.gz -input ${SUBJ}_T1w_deob.nii.gz
WIN=${SUBJ}_T1w_LPI.nii.gz
echo "after LPI: orient=$(3dinfo -orient ${WIN}) obliquity=$(3dinfo -obliquity ${WIN})"

if [ -n "${SESSION_ORIENT_REFIT}" ]; then
  echo "==== 2) 3drefit -orient ${SESSION_ORIENT_REFIT} -> LPI ===="
  rm -f ${SUBJ}_T1w_refit.nii.gz
  3dcopy ${WIN} ${SUBJ}_T1w_refit.nii.gz
  3drefit -orient ${SESSION_ORIENT_REFIT} ${SUBJ}_T1w_refit.nii.gz
  3dresample -overwrite -orient LPI -prefix ${SUBJ}_T1w_LPI.nii.gz -input ${SUBJ}_T1w_refit.nii.gz
  WIN=${SUBJ}_T1w_LPI.nii.gz
  echo "orient refit: ${SESSION_ORIENT_REFIT}" > ${AWDIR}/orient_choice.txt
else
  echo "no 3drefit" > ${AWDIR}/orient_choice.txt
fi

echo "==== 2.5) 配准前 QC：T1 叠 NMT ===="
@chauffeur_afni -ulay ${WIN} -olay ${BASE} \
  -prefix ${QC}/anat_orient_before_aw \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 3) @animal_warper ===="
SEG_ARGS=()
if [ -f "${SEG}" ]; then
  SEG_ARGS=(-seg_followers "${SEG}" -seg_abbrevs SEG)
else
  echo "WARNING: 缺少 ${SEG}，跳过 -seg_followers（不影响 AP/PP）"
fi
@animal_warper \
  -echo \
  -input            ${WIN} \
  -input_abbrev     ${SUBJ}_anat \
  -base             ${BASE} \
  -base_abbrev      NMT2 \
  -atlas_followers  ${CHARM} ${D99} \
  -atlas_abbrevs    CHARM D99 \
  "${SEG_ARGS[@]}" \
  -skullstrip       ${BMASK} \
  -align_centers_meth cm \
  -outdir           ${AW} \
  -ok_to_exist

echo "==== 4) QC: Dice(T1 SS warped, NMT SS) ===="
WARP_SS=$(ls ${AW}/*_warp2std_nsu.nii.gz 2>/dev/null | head -1)
if [ -z "${WARP_SS}" ]; then
  WARP_SS=$(ls ${AW}/*_warp2std_ns.nii.gz | head -1)
fi
3dcalc -overwrite -a ${WARP_SS} -expr "step(a)" -prefix ${WORK}/warp_ss_bin.nii.gz
3dcalc -overwrite -a ${BASE} -expr "step(a)" -prefix ${WORK}/nmt_ss_bin.nii.gz
ov=$(3dBrickStat -non-zero -count -mask ${WORK}/warp_ss_bin.nii.gz ${WORK}/nmt_ss_bin.nii.gz | awk "{print \$1}")
na=$(3dBrickStat -non-zero -count ${WORK}/warp_ss_bin.nii.gz | awk "{print \$1}")
nb=$(3dBrickStat -non-zero -count ${WORK}/nmt_ss_bin.nii.gz | awk "{print \$1}")
dice=$(awk -v ov="$ov" -v na="$na" -v nb="$nb" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
echo "Dice(warped T1 SS, NMT SS)=${dice}"
echo "${dice}" > ${QC}/anat_dice.txt

echo "==== 5) QC 图 ===="
@chauffeur_afni -ulay ${WARP_SS} -olay ${BASE} \
  -prefix ${QC}/anat_t1_on_nmt \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 01 AW 完成 ===="
echo "orient: $(cat ${AWDIR}/orient_choice.txt)"
echo "Dice T1-NMT: ${dice}"
ls ${AW}/*_nsu.nii.gz ${AW}/*_warp2std_nsu.nii.gz ${AW}/*_shft_WARP.nii.gz ${AW}/*composite_linear_to_template.1D
'
} 2>&1 | tee "${LOG}"

# T1 on NMT 轮廓线版 QC（青线=模板脑边界；图注 Dice/cap/cover）
PY="${PY:-/f/MRI/.tmp_ppt_venv/Scripts/python.exe}"
WARP_SS=$(ls "${AW_BASH}"/*_warp2std_nsu.nii.gz 2>/dev/null | head -1)
if [ -x "${PY}" ] && [ -n "${WARP_SS}" ] && [ -f "${NMT_BASH}/NMT_v2.1_sym_05mm_brainmask.nii.gz" ]; then
  "${PY}" "$(win_py_path "${SCRIPT_DIR}/qc_t1_on_nmt_contour.py")" \
    --warped "$(win_py_path "${WARP_SS}")" \
    --template "$(win_py_path "${NMT_BASH}/NMT_v2.1_sym_05mm_SS.nii.gz")" \
    --brainmask "$(win_py_path "${NMT_BASH}/NMT_v2.1_sym_05mm_brainmask.nii.gz")" \
    --label "${SUBJ} ${SES}" \
    --out "$(win_py_path "${QC_DIR}/anat_t1_on_nmt_contour.png")" \
    || echo "WARN: anat_t1_on_nmt_contour 生成失败"
fi
