#!/usr/bin/env bash
# 在「已校正朝向的原生 T1」上跑默认 @animal_warper
# 与 03_animal_warper.sh 的区别：
#   - 只把刚体旋转应用到原生网格（不 master=NMT）
#   - 不强制 -align_centers_meth OFF，让 animal_warper 用默认重心对齐
#   - 输出到 sub-1908021_aw_native_default，保留上一版结果便于对比
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MSYS_NO_PATHCONV=1

OUT_HOST="${PROJ}/derivatives/anat_aw"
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
OUT=derivatives/anat_aw
AW_OUT=${OUT}/${SUBJ}_aw_native_default
WORK=${OUT}/work_native_default

NMT_ROOT=atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm
BASE=${NMT_ROOT}/NMT_v2.0_sym_05mm_SS.nii.gz
BMASK=${NMT_ROOT}/NMT_v2.0_sym_05mm_brainmask.nii.gz
SEG=${NMT_ROOT}/NMT_v2.0_sym_05mm_segmentation.nii.gz
CHARM=${NMT_ROOT}/CHARM_in_NMT_v2.0_sym_05mm.nii.gz
D99=${NMT_ROOT}/D99_atlas_in_NMT_v2.0_sym_05mm.nii.gz

mkdir -p ${WORK}
cd ${WORK}
rm -rf /opt/workspace/${AW_OUT} 2>/dev/null || true

# 可复用上一轮的 LPI / SS / rigid；没有则现算
PREV=${OUT}/work
if [ -f /opt/workspace/${PREV}/${SUBJ}_T1w_LPI.nii.gz ]; then
  echo "复用 ${PREV}/${SUBJ}_T1w_LPI.nii.gz"
  3dcopy -overwrite /opt/workspace/${PREV}/${SUBJ}_T1w_LPI.nii.gz ${SUBJ}_T1w_LPI.nii.gz
else
  echo "==== deoblique + LPI ===="
  3dWarp -overwrite -deoblique -prefix ${SUBJ}_T1w_deob.nii.gz /opt/workspace/${ANAT}
  3dresample -overwrite -orient LPI -prefix ${SUBJ}_T1w_LPI.nii.gz -input ${SUBJ}_T1w_deob.nii.gz
fi

if [ -f /opt/workspace/${PREV}/${SUBJ}_T1w_ss.nii.gz ]; then
  3dcopy -overwrite /opt/workspace/${PREV}/${SUBJ}_T1w_ss.nii.gz ${SUBJ}_T1w_ss.nii.gz
else
  echo "==== skullstrip ===="
  3dSkullStrip -overwrite -input ${SUBJ}_T1w_LPI.nii.gz -prefix ${SUBJ}_T1w_ss.nii.gz -monkey -no_avoid_eyes
fi

if [ -f /opt/workspace/${PREV}/${SUBJ}_rigid_to_nmt.aff12.1D ]; then
  cp -f /opt/workspace/${PREV}/${SUBJ}_rigid_to_nmt.aff12.1D ${SUBJ}_rigid_to_nmt.aff12.1D
else
  echo "==== estimate rigid SS→NMT ===="
  3dresample -overwrite -dxyz 1 1 1 -prefix nmt1.nii.gz -input /opt/workspace/${BASE}
  3dresample -overwrite -dxyz 1 1 1 -prefix ss1.nii.gz -input ${SUBJ}_T1w_ss.nii.gz
  3dAllineate -overwrite -base nmt1.nii.gz -source ss1.nii.gz \
    -prefix ss1_rigid.nii.gz -1Dmatrix_save ${SUBJ}_rigid_to_nmt.aff12.1D \
    -cost lpc+ZZ -warp shift_rotate -cmass \
    -twopass -twoblur 3 -fineblur 1 -maxrot 90 -maxshf 50 -source_automask+2
fi

echo "==== 朝向校正保留原生采样网格（扩边 + 完整刚体；世界坐标对齐 NMT 姿态）===="
# master=SOURCE：不重采样到 NMT 网格；扩边避免旋转/平移裁切
3dZeropad -overwrite -I 80 -S 80 -A 80 -P 80 -L 80 -R 80 \
  -prefix ${SUBJ}_T1w_pad.nii.gz ${SUBJ}_T1w_LPI.nii.gz
3dAllineate -overwrite \
  -source ${SUBJ}_T1w_pad.nii.gz \
  -master ${SUBJ}_T1w_pad.nii.gz \
  -1Dmatrix_apply ${SUBJ}_rigid_to_nmt.aff12.1D \
  -prefix ${SUBJ}_T1w_orient_native.nii.gz \
  -final wsinc5

echo "==== 朝向校正后 vs NMT 初始叠加 ===="
@chauffeur_afni -ulay ${SUBJ}_T1w_orient_native.nii.gz -olay /opt/workspace/${BASE} \
  -prefix /opt/workspace/${OUT}/qc_native_orient_init \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 默认 @animal_warper（不传 -align_centers_meth，走默认）===="
@animal_warper \
  -input ${SUBJ}_T1w_orient_native.nii.gz \
  -input_abbrev ${SUBJ}_anat \
  -base /opt/workspace/${BASE} \
  -base_abbrev NMT2 \
  -atlas_followers /opt/workspace/${CHARM} /opt/workspace/${D99} \
  -atlas_abbrevs CHARM D99 \
  -seg_followers /opt/workspace/${SEG} \
  -seg_abbrevs SEG \
  -skullstrip /opt/workspace/${BMASK} \
  -outdir /opt/workspace/${AW_OUT} \
  -ok_to_exist

echo "==== 完成：${AW_OUT} ===="
ls -la /opt/workspace/${AW_OUT} | head -40
echo "请目视："
echo "  ${AW_OUT}/QC/init_qc_00.input+base.*.jpg"
echo "  ${AW_OUT}/QC/init_qc_02.input_aff+base.*.jpg"
echo "  ${AW_OUT}/QC/qc_00.wrpd_input+base.*.png"
echo "  ${OUT}/qc_native_orient_init.*.png"
'
