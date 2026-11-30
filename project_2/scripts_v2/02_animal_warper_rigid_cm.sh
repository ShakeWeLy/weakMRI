#!/usr/bin/env bash
# rigid 预对齐 + @animal_warper -align_centers_meth cm
# 流程与 scripts/05_animal_warper_rigid_cm.sh 相同，输出到 derivatives/v2/anat_aw
#
# 复用已有 05 结果（不重跑 ~20–40 min）：
#   REUSE_EXISTING_AW=1 bash scripts_v2/02_animal_warper_rigid_cm.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
export MSYS_NO_PATHCONV=1

OUT_HOST="${PROJ}/${AW_REL}"
mkdir -p "${OUT_HOST}" "${PROJ}/logs"

if [ "${REUSE_EXISTING_AW:-0}" = "1" ]; then
  SRC="${PROJ}/${EXISTING_AW_REL}"
  if [ ! -d "${SRC}/${SUBJ}_aw" ]; then
    echo "ERROR: REUSE_EXISTING_AW=1 但缺少 ${SRC}/${SUBJ}_aw" >&2
    echo "请先跑 scripts/05_animal_warper_rigid_cm.sh，或去掉该变量重跑本脚本" >&2
    exit 1
  fi
  echo "复用已有解剖: ${SRC} -> ${OUT_HOST}"
  mkdir -p "${OUT_HOST}"
  cp -a "${SRC}/." "${OUT_HOST}/"
  echo "已复制到 ${OUT_HOST}"
  exit 0
fi

if [ ! -d "${PROJ}/atlas/NMT_v2.0_sym" ]; then
  bash "${SCRIPT_DIR}/01_download_atlas.sh"
fi

docker run --rm \
  -v "${PROJ}:/opt/workspace" \
  -w //opt/workspace \
  -e SUBJ="${SUBJ}" \
  -e SES="${SES}" \
  -e AW_REL="${AW_REL}" \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

ANAT=data/${SUBJ}/${SES}/anat/${SUBJ}_${SES}_T1w.nii.gz
OUT=${AW_REL}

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
  ls -laR atlas || true
  exit 1
fi
echo "NMT_ROOT=${NMT_ROOT}"

BASE=$(ls ${NMT_ROOT}/NMT_*_SS.nii.gz | head -1)
BMASK=$(ls ${NMT_ROOT}/NMT_*_brainmask.nii.gz 2>/dev/null | head -1)
if [ -z "${BMASK}" ]; then
  echo "从 SS 生成 brainmask..."
  BMASK=${NMT_ROOT}/NMT_brainmask_auto.nii.gz
  3dcalc -overwrite -a ${BASE} -expr "step(a)" -prefix ${BMASK}
fi
SEG=$(ls ${NMT_ROOT}/NMT_*_segmentation.nii.gz 2>/dev/null | head -1)
CHARM=$(ls ${NMT_ROOT}/CHARM*.nii.gz 2>/dev/null | head -1)
D99=$(ls ${NMT_ROOT}/D99*.nii.gz 2>/dev/null | head -1)

echo "BASE=${BASE}"
echo "BMASK=${BMASK}"
echo "SEG=${SEG}"
echo "CHARM=${CHARM}"
echo "D99=${D99}"

mkdir -p ${OUT}/work
cd ${OUT}/work
rm -f ${SUBJ}_T1w* ss_* nmt1* rigid* 2>/dev/null || true

if [ -d /opt/workspace/${OUT}/${SUBJ}_aw ]; then
  ts=$(date +%Y%m%d_%H%M%S)
  if mv /opt/workspace/${OUT}/${SUBJ}_aw /opt/workspace/${OUT}/${SUBJ}_aw_BAD_${ts} 2>/dev/null; then
    echo "已归档旧输出 -> ${OUT}/${SUBJ}_aw_BAD_${ts}"
  else
    echo "警告: 无法 mv 旧输出，改为清空 ${OUT}/${SUBJ}_aw"
    rm -rf /opt/workspace/${OUT}/${SUBJ}_aw
  fi
fi

echo "==== 1) deoblique + LPI ===="
3dWarp -overwrite -deoblique -prefix ${SUBJ}_T1w_deob.nii.gz /opt/workspace/${ANAT}
3dresample -overwrite -orient LPI -prefix ${SUBJ}_T1w_LPI.nii.gz -input ${SUBJ}_T1w_deob.nii.gz

echo "==== 2) skullstrip + rigid init（normal / LRflip 择优）===="
3dLRflip -overwrite -prefix ${SUBJ}_T1w_LPI_LR.nii.gz ${SUBJ}_T1w_LPI.nii.gz
3dresample -overwrite -dxyz 1.0 1.0 1.0 -prefix nmt1.nii.gz -input /opt/workspace/${BASE}

best_dice=0
best_tag=""
for tag in normal lrflip; do
  if [ "${tag}" = normal ]; then
    lpi=${SUBJ}_T1w_LPI.nii.gz
  else
    lpi=${SUBJ}_T1w_LPI_LR.nii.gz
  fi
  3dSkullStrip -overwrite -input ${lpi} -prefix ss_${tag}.nii.gz -monkey -no_avoid_eyes
  3dresample -overwrite -dxyz 1.0 1.0 1.0 -prefix ss1_${tag}.nii.gz -input ss_${tag}.nii.gz
  3dAllineate -overwrite \
    -base nmt1.nii.gz -source ss1_${tag}.nii.gz \
    -prefix ss1_rigid_${tag}.nii.gz \
    -1Dmatrix_save ${SUBJ}_rigid_${tag}.aff12.1D \
    -cost lpc+ZZ -warp shift_rotate -cmass \
    -twopass -twoblur 3 -fineblur 1 \
    -maxrot 90 -maxshf 50 -source_automask+2
  3dcalc -overwrite -a nmt1.nii.gz -expr "step(a)" -prefix nmt1b.nii.gz
  3dcalc -overwrite -a ss1_rigid_${tag}.nii.gz -expr "step(a)" -prefix ss1b_${tag}.nii.gz
  ov=$(3dBrickStat -non-zero -count -mask ss1b_${tag}.nii.gz nmt1b.nii.gz | awk "{print \$1}")
  na=$(3dBrickStat -non-zero -count ss1b_${tag}.nii.gz | awk "{print \$1}")
  nb=$(3dBrickStat -non-zero -count nmt1b.nii.gz | awk "{print \$1}")
  dice=$(awk -v ov="$ov" -v na="$na" -v nb="$nb" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
  echo "rigid init ${tag} Dice(SS,NMT)=${dice}"
  if awk -v d="$dice" -v b="$best_dice" "BEGIN{exit !(d>b)}"; then
    best_dice=$dice
    best_tag=$tag
  fi
done

echo "选用 rigid 路径: ${best_tag} (Dice=${best_dice})"
cp -f ss1_rigid_${best_tag}.nii.gz ss1_rigid.nii.gz
cp -f ${SUBJ}_rigid_${best_tag}.aff12.1D ${SUBJ}_rigid_to_nmt.aff12.1D
if [ "${best_tag}" = lrflip ]; then
  WIN_LPI=${SUBJ}_T1w_LPI_LR.nii.gz
else
  WIN_LPI=${SUBJ}_T1w_LPI.nii.gz
fi

echo "rigid matrix:"
cat ${SUBJ}_rigid_to_nmt.aff12.1D

dice=${best_dice}
echo "rigid init Dice(SS,NMT)=${dice}"
if awk -v d="$dice" "BEGIN{exit !(d<0.5)}"; then
  echo "ERROR: rigid init Dice too low: ${dice}" >&2
  echo "建议先看: ${OUT}/qc_init_after_rigid 和 ${OUT}/work/ss1_rigid.nii.gz" >&2
  exit 1
fi

echo "==== 4) apply rigid to full T1 onto NMT grid ===="
3dAllineate -overwrite \
  -base /opt/workspace/${BASE} \
  -source ${WIN_LPI} \
  -1Dmatrix_apply ${SUBJ}_rigid_to_nmt.aff12.1D \
  -prefix ${SUBJ}_T1w_rigid.nii.gz \
  -master BASE -final wsinc5

@chauffeur_afni -ulay ${SUBJ}_T1w_rigid.nii.gz -olay /opt/workspace/${BASE} \
  -prefix /opt/workspace/${OUT}/qc_init_after_rigid \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

AW_EXTRA=()
if [ -n "${CHARM}" ] && [ -n "${D99}" ]; then
  AW_EXTRA+=(-atlas_followers /opt/workspace/${CHARM} /opt/workspace/${D99} -atlas_abbrevs CHARM D99)
elif [ -n "${CHARM}" ]; then
  AW_EXTRA+=(-atlas_followers /opt/workspace/${CHARM} -atlas_abbrevs CHARM)
fi
if [ -n "${SEG}" ]; then
  AW_EXTRA+=(-seg_followers /opt/workspace/${SEG} -seg_abbrevs SEG)
fi

echo "==== 5) @animal_warper（rigid 预对齐 + -align_centers_meth cm）===="
@animal_warper \
  -input ${SUBJ}_T1w_rigid.nii.gz \
  -input_abbrev ${SUBJ}_anat \
  -base /opt/workspace/${BASE} \
  -base_abbrev NMT2 \
  "${AW_EXTRA[@]}" \
  -skullstrip /opt/workspace/${BMASK} \
  -align_centers_meth cm \
  -outdir /opt/workspace/${OUT}/${SUBJ}_aw \
  -ok_to_exist

echo "==== @animal_warper 完成 ===="
ls -la /opt/workspace/${OUT}/${SUBJ}_aw | head -40
echo "输出: ${OUT}/${SUBJ}_aw"
echo "  ${OUT}/qc_init_after_rigid.*.png"
echo "  ${OUT}/${SUBJ}_aw/QC/init_qc_00.input+base.*.jpg"
echo "  ${OUT}/${SUBJ}_aw/QC/init_qc_02.input_aff+base.*.jpg"
echo "  ${OUT}/${SUBJ}_aw/QC/qc_00.wrpd_input+base.*.png"
'
