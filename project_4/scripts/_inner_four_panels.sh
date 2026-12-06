#!/usr/bin/env bash
# 容器内执行：生成 4 张 PPT 风格 QC 图（T1 on NMT / EPI on NMT / FA on T1 / b0 in T1）。
# 由 qc_four_panels.sh 拷贝到输出目录后经 docker_afni 调用。
# 依赖：host 已把平均 EPI 放到 /opt/out/func_rest/epi_mean_raw.nii.gz，
#       以及 06c 生成的 /opt/out/dwi/align_aw/{mean_b0_in_t1,dti_fa_in_t1}.nii.gz。
set -euo pipefail

export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}
export AFNI_COMPRESSOR=GZIP
SUBJ=${SUBJ:?}
SES=${SES:?}

AW=/opt/out/anat_aw/${SUBJ}_aw
QC=/opt/out/qc
DQC=/opt/out/dwi/align_aw
FUNC=/opt/out/func_rest
BASE=/opt/nmt/NMT_v2.1_sym_05mm_SS.nii.gz
mkdir -p ${QC} ${DQC} ${FUNC}

ANAT_SS=$(ls ${AW}/*_nsu.nii.gz | grep -v warp | head -1)
WARP_SS=$(ls ${AW}/*_warp2std_nsu.nii.gz | head -1)
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)
ORIENT_REFIT=${SESSION_ORIENT_REFIT:-RIP}

echo "ANAT_SS=${ANAT_SS}"
echo "WARP_SS=${WARP_SS}"

# ---- 1) T1 on NMT（与 01 的 QC 完全同参）----
echo "==== 1) T1 on NMT ===="
@chauffeur_afni -ulay ${WARP_SS} -olay ${BASE} \
  -prefix ${QC}/anat_t1_on_nmt \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

# ---- 2) EPI → T1 → NMT ----
echo "==== 2) EPI -> T1 -> NMT ===="
cd ${FUNC}
# 与 01/03 同一套朝向：deoblique → LPI → 3drefit ${ORIENT_REFIT} → LPI
3dWarp -overwrite -deoblique -prefix epi_deob.nii.gz epi_mean_raw.nii.gz
3dresample -overwrite -orient LPI -prefix epi_lpi.nii.gz -input epi_deob.nii.gz
3dcopy -overwrite epi_lpi.nii.gz epi_refit.nii.gz
3drefit -orient ${ORIENT_REFIT} epi_refit.nii.gz
3dresample -overwrite -orient LPI -prefix epi_reor.nii.gz -input epi_refit.nii.gz
echo "EPI reor orient=$(3dinfo -orient epi_reor.nii.gz)  T1=$(3dinfo -orient ${ANAT_SS})"

3dAllineate -overwrite \
  -base ${ANAT_SS} \
  -source epi_reor.nii.gz \
  -prefix ${FUNC}/epi_in_t1.nii.gz \
  -1Dmatrix_save ${FUNC}/epi2t1.aff12.1D \
  -cost lpc+ZZ -warp shift_rotate -cmass \
  -twopass -twoblur 3 -fineblur 1 \
  -maxrot 25 -maxshf 25 -source_automask+2 \
  -final wsinc5

3dNwarpApply -overwrite -nwarp "${NLW} ${AFF}" \
  -source ${FUNC}/epi_in_t1.nii.gz \
  -master ${BASE} -interp wsinc5 \
  -prefix ${FUNC}/epi_in_nmt.nii.gz

# EPI QC：on T1（验证）+ on NMT（PPT 图）
@chauffeur_afni -ulay ${FUNC}/epi_in_t1.nii.gz -olay ${ANAT_SS} \
  -prefix ${QC}/epi_on_t1 \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${FUNC}/epi_in_nmt.nii.gz -olay ${BASE} \
  -prefix ${QC}/epi_on_nmt \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

# ---- 3) FA on T1 ----
echo "==== 3) FA on T1 ===="
@chauffeur_afni -ulay ${ANAT_SS} -olay ${DQC}/dti_fa_in_t1.nii.gz \
  -prefix ${DQC}/qc_fa_on_t1 \
  -func_range 0.6 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

# ---- 4) b0 in T1 ----
echo "==== 4) b0 in T1 ===="
@chauffeur_afni -ulay ${ANAT_SS} -olay ${DQC}/mean_b0_in_t1.nii.gz \
  -prefix ${DQC}/qc_b0_on_t1 \
  -func_range 1100 -cbar hot_col \
  -set_dicom_xyz 0 -6 17 -opacity 5 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 四张图完成 ===="
ls ${QC}/anat_t1_on_nmt.*.png ${QC}/epi_on_nmt.*.png ${DQC}/qc_fa_on_t1.*.png ${DQC}/qc_b0_on_t1.*.png
