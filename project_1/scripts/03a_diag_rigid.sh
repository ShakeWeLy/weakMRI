#!/usr/bin/env bash
# 诊断脚本：只跑 @animal_warper 之前的预处理 + 刚体预对齐，然后停下。
# 用途：排除问题——确认去斜/重定向/颅骨剥离/刚体对齐是否把个体 T1 摆到 NMT 姿态。
# 参考: 03_animal_warper.sh 前 4 步
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MSYS_NO_PATHCONV=1

SUBJ="sub-1908021"
SES="ses-01"
OUT_HOST="${PROJ}/derivatives/anat_aw_diag"
mkdir -p "${OUT_HOST}"

if [ ! -d "${PROJ}/atlas/NMT_v2.0_sym" ]; then
  bash "${SCRIPT_DIR}/02_download_atlas.sh"
fi

docker run --rm \
  -v "${PROJ}:/opt/workspace" \
  -w //opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

SUBJ=sub-1908021
SES=ses-01
ANAT=data/${SUBJ}/${SES}/anat/${SUBJ}_${SES}_T1w.nii.gz
OUT=derivatives/anat_aw_diag

# 找 NMT（与原脚本一致）
NMT_ROOT=""
if [ -f atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm/NMT_v2.0_sym_05mm_SS.nii.gz ]; then
  NMT_ROOT=atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm
elif [ -f atlas/NMT_v2.0_sym/NMT_v2.0_sym/NMT_v2.0_sym_SS.nii.gz ]; then
  NMT_ROOT=atlas/NMT_v2.0_sym/NMT_v2.0_sym
else
  NMT_ROOT=$(find atlas -type f -name "NMT_*_SS.nii.gz" | head -1 | xargs -r dirname)
fi
if [ -z "${NMT_ROOT}" ]; then
  echo "ERROR: 未找到完整 NMT_*_SS.nii.gz" >&2
  exit 1
fi
BASE=$(ls ${NMT_ROOT}/NMT_*_SS.nii.gz | head -1)
echo "NMT_ROOT=${NMT_ROOT}"
echo "BASE=${BASE}"

mkdir -p ${OUT}/work
cd ${OUT}/work
rm -f ${SUBJ}_T1w* ss_* nmt1* rigid* 2>/dev/null || true

echo "==== 1) deoblique + LPI ===="
3dWarp -overwrite -deoblique -prefix ${SUBJ}_T1w_deob.nii.gz /opt/workspace/${ANAT}
3dresample -overwrite -orient LPI -prefix ${SUBJ}_T1w_LPI.nii.gz -input ${SUBJ}_T1w_deob.nii.gz

echo "==== 2) skullstrip (monkey) for rigid init ===="
3dSkullStrip -overwrite -input ${SUBJ}_T1w_LPI.nii.gz -prefix ${SUBJ}_T1w_ss.nii.gz \
  -monkey -no_avoid_eyes

echo "==== 3) rigid SS → NMT (maxrot 90) ===="
3dresample -overwrite -dxyz 1.0 1.0 1.0 -prefix nmt1.nii.gz -input /opt/workspace/${BASE}
3dresample -overwrite -dxyz 1.0 1.0 1.0 -prefix ss1.nii.gz -input ${SUBJ}_T1w_ss.nii.gz
3dAllineate -overwrite \
  -base nmt1.nii.gz -source ss1.nii.gz \
  -prefix ss1_rigid.nii.gz \
  -1Dmatrix_save ${SUBJ}_rigid_to_nmt.aff12.1D \
  -cost lpc+ZZ -warp shift_rotate -cmass \
  -twopass -twoblur 3 -fineblur 1 \
  -maxrot 90 -maxshf 50 -source_automask+2

echo "rigid matrix:"
cat ${SUBJ}_rigid_to_nmt.aff12.1D

# 快速 Dice 检查（应显著 > 0.5）
3dcalc -overwrite -a nmt1.nii.gz -expr "step(a)" -prefix nmt1b.nii.gz
3dcalc -overwrite -a ss1_rigid.nii.gz -expr "step(a)" -prefix ss1b.nii.gz
ov=$(3dBrickStat -non-zero -count -mask ss1b.nii.gz nmt1b.nii.gz | awk "{print \$1}")
na=$(3dBrickStat -non-zero -count ss1b.nii.gz | awk "{print \$1}")
nb=$(3dBrickStat -non-zero -count nmt1b.nii.gz | awk "{print \$1}")
dice=$(awk -v ov="$ov" -v na="$na" -v nb="$nb" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
echo "rigid init Dice(SS,NMT)=${dice}"
if awk -v d="$dice" "BEGIN{exit !(d<0.5)}"; then
  echo "ERROR: rigid init Dice too low: ${dice}" >&2
  echo "建议先看: ${OUT}/QC_init_after_rigid 和 ${OUT}/work/ss1_rigid.nii.gz" >&2
  exit 1
fi

echo "==== 4) apply rigid to full T1 onto NMT grid ===="
3dAllineate -overwrite \
  -base /opt/workspace/${BASE} \
  -source ${SUBJ}_T1w_LPI.nii.gz \
  -1Dmatrix_apply ${SUBJ}_rigid_to_nmt.aff12.1D \
  -prefix ${SUBJ}_T1w_rigid.nii.gz \
  -master BASE -final wsinc5

echo "==== init QC（应已大致重叠）===="
@chauffeur_afni -ulay ${SUBJ}_T1w_rigid.nii.gz -olay /opt/workspace/${BASE} \
  -prefix /opt/workspace/${OUT}/qc_init_after_rigid \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 完成（未运行 @animal_warper）===="
echo "中间产物在: ${OUT}/work/"
echo "  ${SUBJ}_T1w_deob.nii.gz   去斜后"
echo "  ${SUBJ}_T1w_LPI.nii.gz    LPI 重定向"
echo "  ${SUBJ}_T1w_ss.nii.gz     颅骨剥离(monkey)"
echo "  ss1_rigid.nii.gz         刚体配准后的 SS"
echo "  ${SUBJ}_T1w_rigid.nii.gz 刚体应用后的完整 T1"
echo "QC 图: ${OUT}/qc_init_after_rigid.*.jpg"
'
