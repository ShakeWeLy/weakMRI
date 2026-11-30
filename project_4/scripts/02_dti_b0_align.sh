#!/usr/bin/env bash
# 02：术前 DTI 的 b0 平均 -> T1 -> NMT v2.1 对齐 + QC
# 依赖: 00_dicom2nifti.sh（DTI nifti + bval）、01_t1_animal_warper.sh（AW 变换）
# 输出: E:/MRI/project_4/150222_pre/dwi_align/  与  qc/
#
#   bash project_4/scripts/02_dti_b0_align.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
mkdir_out

DWI_BASH="${NIFTI_DIR}/${SUBJ}_${SES}_dwi.nii.gz"
BVAL_BASH="${NIFTI_DIR}/${SUBJ}_${SES}_dwi.bval"
AW_BASH="${ANAT_DIR}/${SUBJ}_aw"
LOG="${LOG_DIR}/02_dti_b0_align_$(date +%Y%m%d_%H%M%S).log"

for f in "${DWI_BASH}" "${BVAL_BASH}" "${AW_BASH}/${SUBJ}_anat_nsu.nii.gz"; do
  if [ ! -f "${f}" ]; then
    echo "ERROR: 缺少输入 ${f}（先运行 00 / 01）" >&2
    exit 1
  fi
done

if [ "${FORCE:-0}" != "1" ] && [ -f "${DWI_ALIGN_DIR}/dwi2t1.aff12.1D" ] && [ -f "${QC_DIR}/dwi_b0_on_nmt.jpg" ]; then
  echo "[跳过] DTI 对齐已有结果: ${DWI_ALIGN_DIR}" | tee -a "${LOG}"
  exit 0
fi

{
  echo "==== 02 DTI b0 对齐 ${SUBJ} ${SES} ===="
  echo "DWI: ${DWI_BASH}"
  echo "AW: ${AW_BASH}"
  echo "输出: ${OUT_HOST}/dwi_align/"
  echo "提示: 完整 DTI 请用 05→06→07→09"

  docker_afni bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

DW=/opt/out/nifti/${SUBJ}_${SES}_dwi.nii.gz
BVAL=/opt/out/nifti/${SUBJ}_${SES}_dwi.bval
AW=/opt/out/anat_aw/${SUBJ}_aw
T1=${AW}/${SUBJ}_anat_nsu.nii.gz
OUT=/opt/out/dwi_align
QC=/opt/out/qc
BASE=/opt/nmt/NMT_v2.1_sym_05mm_SS.nii.gz

mkdir -p ${OUT} ${QC}
cd ${OUT}

echo "==== 1) 取 b0 体积 (bval <= ${B0_MAX}) ===="
IDX=$(awk -v m="${B0_MAX}" "{for(i=1;i<=NF;i++) if(\$i<=m) printf \"%s%d\", (c++?\",\":\"\"), i-1}" ${BVAL})
echo "b0 index: ${IDX}"
3dTcat -overwrite -prefix b0_raw.nii.gz "${DW}[${IDX}]"
3dTstat -overwrite -mean -prefix mean_b0_raw.nii.gz b0_raw.nii.gz

echo "==== 2) deoblique + LPI (与 AW 同一规则) ===="
3dWarp -overwrite -deoblique -prefix mean_b0_deob.nii.gz mean_b0_raw.nii.gz
3dresample -overwrite -orient LPI -prefix mean_b0_LPI.nii.gz -input mean_b0_deob.nii.gz
B0=mean_b0_LPI.nii.gz
if [ -n "${SESSION_ORIENT_REFIT}" ]; then
  rm -f mean_b0_refit.nii.gz
  3dcopy ${B0} mean_b0_refit.nii.gz
  3drefit -orient ${SESSION_ORIENT_REFIT} mean_b0_refit.nii.gz
  3dresample -overwrite -orient LPI -prefix mean_b0_LPI.nii.gz -input mean_b0_refit.nii.gz
  B0=mean_b0_LPI.nii.gz
fi

echo "==== 3) mean b0 -> T1 (rigid+affine, lpc+ZZ) ===="
3dAllineate -overwrite \
  -base ${T1} \
  -source ${B0} \
  -prefix mean_b0_in_t1.nii.gz \
  -1Dmatrix_save dwi2t1.aff12.1D \
  -cost lpc+ZZ -cmass

echo "==== 4) T1 -> NMT：复用 AW 非线性变换 ===="
3dNwarpApply -overwrite \
  -nwarp "${AW}/${SUBJ}_anat_shft_WARP.nii.gz ${AW}/${SUBJ}_anat_composite_linear_to_template.1D" \
  -source mean_b0_in_t1.nii.gz \
  -master ${BASE} \
  -prefix mean_b0_in_nmt.nii.gz

echo "==== 5) QC 图 ===="
@chauffeur_afni -ulay ${T1} -olay mean_b0_in_t1.nii.gz \
  -prefix ${QC}/dwi_b0_on_t1 \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay mean_b0_in_nmt.nii.gz -olay ${BASE} \
  -prefix ${QC}/dwi_b0_on_nmt \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 02 DTI 对齐完成 ===="
ls ${OUT}
'
} 2>&1 | tee "${LOG}"
