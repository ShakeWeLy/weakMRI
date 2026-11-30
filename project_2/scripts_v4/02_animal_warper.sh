#!/usr/bin/env bash
# V4 T1 → NMT v2.1
# demo: do_13_aw.tcsh 的 @animal_warper
# 本数据：deoblique（~2.3°）；SESSION_ORIENT_REFIT=RIP；-align_centers_meth cm
#
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v4/02_animal_warper.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

ensure_v4_dirs
resolve_t1

SS="${NMT_HOST}/NMT_v2.1_sym_05mm/NMT_v2.1_sym_05mm_SS.nii.gz"
if [ ! -f "${SS}" ]; then
  echo "ERROR: 未找到 NMT v2.1: ${SS}" >&2
  exit 1
fi
if [ -z "${T1_HOST}" ] || [ ! -f "${T1_HOST}" ]; then
  echo "ERROR: 缺少 T1w: ${PROJ}/data/${SUBJ}/${SES}/anat/" >&2
  exit 1
fi

echo "==== V4 AW ${SUBJ} ${SES} ===="
echo "T1: ${T1_HOST}"
echo "NMT: ${SS}"
echo "orient_refit: ${SESSION_ORIENT_REFIT:-none}"
echo "输出: ${OUT_HOST}/${SUBJ}/${SES}/anat_aw/"

docker_afni \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

ANAT=${T1_REL}
OUT=/opt/workspace/${AW_REL}
NMT=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
BASE=${NMT}/NMT_v2.1_sym_05mm_SS.nii.gz
BMASK=${NMT}/NMT_v2.1_sym_05mm_brainmask.nii.gz
SEG=${NMT}/NMT_v2.1_sym_05mm_segmentation.nii.gz
CHARM=${NMT}/CHARM_in_NMT_v2.1_sym_05mm.nii.gz
D99=${NMT}/D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz

mkdir -p ${OUT}/work
cd ${OUT}/work
if [ -d ${OUT}/${SUBJ}_aw ]; then
  ts=$(date +%Y%m%d_%H%M%S)
  mv ${OUT}/${SUBJ}_aw ${OUT}/${SUBJ}_aw_OLD_${ts} || rm -rf ${OUT}/${SUBJ}_aw
fi

echo "==== 1) deoblique + LPI ===="
3dWarp -overwrite -deoblique -prefix ${SUBJ}_T1w_deob.nii.gz /opt/workspace/${ANAT}
3dresample -overwrite -orient LPI -prefix ${SUBJ}_T1w_LPI.nii.gz -input ${SUBJ}_T1w_deob.nii.gz
WIN=${SUBJ}_T1w_LPI.nii.gz
echo "after LPI: $(3dinfo -orient ${WIN})  obliquity=$(3dinfo -obliquity ${WIN})"

if [ -n "${SESSION_ORIENT_REFIT}" ]; then
  echo "==== 2) 3drefit -orient ${SESSION_ORIENT_REFIT} -> LPI ===="
  rm -f ${SUBJ}_T1w_refit.nii.gz ${SUBJ}_T1w_refit.nii
  3dcopy ${WIN} ${SUBJ}_T1w_refit.nii.gz
  3drefit -orient ${SESSION_ORIENT_REFIT} ${SUBJ}_T1w_refit.nii.gz
  3dresample -overwrite -orient LPI -prefix ${SUBJ}_T1w_LPI.nii.gz -input ${SUBJ}_T1w_refit.nii.gz
  echo "LPI -> ${SESSION_ORIENT_REFIT} -> LPI" | tee ${OUT}/orient_choice.txt
else
  echo "no 3drefit (demo-like)" | tee ${OUT}/orient_choice.txt
fi

@chauffeur_afni -ulay ${WIN} -olay ${BASE} \
  -prefix ${OUT}/qc_orient_before_aw \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== 3) @animal_warper (demo + cmass) ===="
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

echo "==== 4) T1-NMT Dice ===="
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
echo "Dice(warped T1 SS, NMT SS)=${dice}"
echo "${dice}" > ${OUT}/dice_t1_nmt.txt

@chauffeur_afni -ulay ${WARP_SS} -olay ${BASE} \
  -prefix ${OUT}/qc_aw_t1_on_nmt \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "==== V4 AW 完成 ===="
echo "orient: $(cat ${OUT}/orient_choice.txt)"
echo "Dice T1-NMT: ${dice}"
ls ${AW}/*_nsu.nii.gz ${AW}/*_warp2std_nsu.nii.gz ${AW}/*_shft_WARP.nii.gz
'
