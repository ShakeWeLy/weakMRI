#!/usr/bin/env bash
# 用 @animal_warper 将个体 T1 非线性配准到 NMT v2，并映射 CHARM/D99 图谱
# 参考: AFNI MACAQUE_DEMO_REST / Jung et al. 2021 NeuroImage
#
# 本数据 init_qc 失败的根因：
#   去斜面 + LRflip + Align_Centers 后，脑实质与 NMT 几乎不重叠（Dice≈0）。
#   个体 T1 相对 NMT 存在接近 90° 量级的多轴旋转，不能只靠重心平移。
#
# 朝向预处理（修正版）：
# 1) 3dWarp -deoblique
# 2) 3dresample -orient LPI（与 NMT 存储朝向一致）
# 3) 3dSkullStrip -monkey → 在去颅骨体积上估计刚体
# 4) 3dAllineate rigid（maxrot 90, lpc+ZZ）SS→NMT
# 5) 将同一矩阵应用到完整 T1（master=NMT），再交给 @animal_warper
# 6) animal_warper -align_centers_meth OFF（输入已大致落在 NMT 姿态）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MSYS_NO_PATHCONV=1

SUBJ="sub-1908021"
SES="ses-01"
OUT_HOST="${PROJ}/derivatives/anat_aw"
mkdir -p "${OUT_HOST}"

# 若尚未下载图谱则先下载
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
OUT=derivatives/anat_aw

# 优先用 0.5 mm 低分辨率 NMT（与 MACAQUE_DEMO_REST 一致，更快）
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

# 旧的错误 init 结果挪走，避免 -ok_to_exist 复用坏 warp
# （Docker/Windows 下 mv 目录常 Permission denied，失败则直接清空）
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
awk -v d="$dice" "BEGIN{if(d<0.5){print \"ERROR: rigid init Dice too low: \" d; exit 1}}"

echo "==== 4) apply rigid to full T1 onto NMT grid ===="
3dAllineate -overwrite \
  -base /opt/workspace/${BASE} \
  -source ${SUBJ}_T1w_LPI.nii.gz \
  -1Dmatrix_apply ${SUBJ}_rigid_to_nmt.aff12.1D \
  -prefix ${SUBJ}_T1w_rigid.nii.gz \
  -master BASE -final wsinc5

# init QC（应已大致重叠）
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

echo "==== 5) @animal_warper（约 20–40 分钟）===="
@animal_warper \
  -input ${SUBJ}_T1w_rigid.nii.gz \
  -input_abbrev ${SUBJ}_anat \
  -base /opt/workspace/${BASE} \
  -base_abbrev NMT2 \
  "${AW_EXTRA[@]}" \
  -skullstrip /opt/workspace/${BMASK} \
  -align_centers_meth OFF \
  -outdir /opt/workspace/${OUT}/${SUBJ}_aw \
  -ok_to_exist

echo "==== @animal_warper 完成 ===="
ls -la /opt/workspace/${OUT}/${SUBJ}_aw | head -40
echo "请重点目视："
echo "  ${OUT}/${SUBJ}_aw/QC/init_qc_00.input+base.*.jpg"
echo "  ${OUT}/${SUBJ}_aw/QC/init_qc_02.input_aff+base.*.jpg"
echo "  ${OUT}/${SUBJ}_aw/QC/qc_00.wrpd_input+base.*.png"
'
