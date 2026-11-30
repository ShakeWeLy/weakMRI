#!/usr/bin/env bash
# 04：在 03（含 RIP）结果上跑完整 @animal_warper（与正式 02 相同）
#   SUBJ=sub-16093 SES=ses-01 bash scripts_v5/02_ablation/04_animal_warper.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_common.sh
source "${SCRIPT_DIR}/_common.sh"
ablation_setup "04_animal_warper"

REFIT_CODE="${SESSION_ORIENT_REFIT:-RIP}"
if [ -z "${REFIT_CODE}" ]; then
  REFIT_CODE="RIP"
fi

docker_afni \
  -e AB_REL="${AB_REL}" \
  -e REFIT_CODE="${REFIT_CODE}" \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

OUT=/opt/workspace/${AB_REL}
NMT=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
BASE=${NMT}/NMT_v2.1_sym_05mm_SS.nii.gz
BMASK=${NMT}/NMT_v2.1_sym_05mm_brainmask.nii.gz
SEG=${NMT}/NMT_v2.1_sym_05mm_segmentation.nii.gz
CHARM=${NMT}/CHARM_in_NMT_v2.1_sym_05mm.nii.gz
D99=${NMT}/D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz
RAW=/opt/workspace/${T1_REL}
mkdir -p ${OUT}/work
cd ${OUT}/work

echo "==== 预处理至 03（deoblique + LPI + refit ${REFIT_CODE}）===="
3dWarp -overwrite -deoblique -prefix t1_deob.nii.gz ${RAW}
3dresample -overwrite -orient LPI -prefix t1_lpi.nii.gz -input t1_deob.nii.gz
rm -f t1_refit.nii.gz t1_refit.nii
3dcopy t1_lpi.nii.gz t1_refit.nii.gz
3drefit -orient ${REFIT_CODE} t1_refit.nii.gz
3dresample -overwrite -orient LPI -prefix ${OUT}/t1_step.nii.gz -input t1_refit.nii.gz
WIN=${OUT}/t1_step.nii.gz

@chauffeur_afni -ulay ${WIN} -olay ${BASE} \
  -prefix ${OUT}/qc_t1_vs_nmt_before_aw \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

if [ -d ${OUT}/${SUBJ}_aw ]; then
  ts=$(date +%Y%m%d_%H%M%S)
  mv ${OUT}/${SUBJ}_aw ${OUT}/${SUBJ}_aw_OLD_${ts} || rm -rf ${OUT}/${SUBJ}_aw
fi

echo "==== + @animal_warper ===="
@animal_warper \
  -echo \
  -input            ${WIN} \
  -input_abbrev     ${SUBJ}_anat \
  -base             ${BASE} \
  -base_abbrev      NMT2 \
  -atlas_followers  ${CHARM} ${D99} \
  -atlas_abbrevs    CHARM D99 \
  -seg_followers    ${SEG} \
  -seg_abbrevs      SEG \
  -skullstrip       ${BMASK} \
  -align_centers_meth cm \
  -outdir           ${OUT}/${SUBJ}_aw \
  -ok_to_exist

AW=${OUT}/${SUBJ}_aw
WARP_SS=$(ls ${AW}/*_warp2std_nsu.nii.gz 2>/dev/null | head -1)
if [ -z "${WARP_SS}" ]; then
  WARP_SS=$(ls ${AW}/*_warp2std_ns.nii.gz | head -1)
fi
3dcalc -overwrite -a ${WARP_SS} -expr "step(a)" -prefix ${OUT}/work/warp_ss_bin.nii.gz
3dcalc -overwrite -a ${BASE} -expr "step(a)" -prefix ${OUT}/work/nmt_ss_bin.nii.gz
ov=$(3dBrickStat -non-zero -count -mask ${OUT}/work/warp_ss_bin.nii.gz ${OUT}/work/nmt_ss_bin.nii.gz | awk "{print \$1}")
na=$(3dBrickStat -non-zero -count ${OUT}/work/warp_ss_bin.nii.gz | awk "{print \$1}")
nb=$(3dBrickStat -non-zero -count ${OUT}/work/nmt_ss_bin.nii.gz | awk "{print \$1}")
dice=$(awk -v ov="$ov" -v na="$na" -v nb="$nb" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")

{
  echo "step=04_animal_warper"
  echo "ops=...03 + @animal_warper"
  echo "orient_input=$(3dinfo -orient ${WIN})"
  echo "Dice_warpedT1_vs_NMT=${dice}"
} | tee ${OUT}/info.txt

@chauffeur_afni -ulay ${WARP_SS} -olay ${BASE} \
  -prefix ${OUT}/qc_aw_t1_on_nmt \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

@chauffeur_afni -ulay ${WIN} \
  -prefix ${OUT}/qc_t1_alone \
  -set_dicom_xyz 0 -6 17 -opacity 9 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "完成 04_animal_warper  Dice=${dice}"
'
echo "QC: ${AB_HOST}/qc_aw_t1_on_nmt*.jpg  (配准后)"
echo "    ${AB_HOST}/qc_t1_vs_nmt_before_aw*.jpg  (配准前，应与 03 相同)"
