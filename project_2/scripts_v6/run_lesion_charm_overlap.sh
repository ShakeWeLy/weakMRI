#!/usr/bin/env bash
# 病灶 mask（Slicer seg.nrrd）→ NMT（经 ses-09 AW，因几何锁在 ses-09 T1）
#   bash scripts_v6/run_lesion_charm_overlap.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
REF_SES="${REF_SES:-ses-09}"
SESSIONS="${SESSIONS:-ses-03 ses-04 ses-05 ses-06 ses-09}"
OUT_ROOT="${OUT_ROOT:-output_v6}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
export SUBJ OUT_ROOT OUT_HOST MSYS_NO_PATHCONV=1
export SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT:-RIP}"

ROOT_OUT="${OUT_HOST}/${SUBJ}/lesion_nmt"
mkdir -p "${ROOT_OUT}" "${OUT_HOST}/${SUBJ}/logs"
LOG="${OUT_HOST}/${SUBJ}/logs/lesion_charm_$(date +%Y%m%d_%H%M%S).log"

AW_REF="${OUT_HOST}/${SUBJ}/${REF_SES}/anat_aw/${SUBJ}_aw"
T1_REF="${PROJ}/data/${SUBJ}/${REF_SES}/anat/${SUBJ}_${REF_SES}_T1w.nii.gz"
[ -f "${T1_REF}" ] || { echo "ERROR: ${T1_REF}"; exit 1; }
[ -f "${AW_REF}/${SUBJ}_anat_nsu.nii.gz" ] || { echo "ERROR: missing AW nsu"; exit 1; }

{
  echo "==== lesion → NMT ===="
  echo "NOTE: 全部 Slicer .seg.nrrd 的 reference geometry = ${REF_SES} T1"
  echo "因此统一用 ${REF_SES} 的 AW(NLW+AFF) 变到 NMT"
  echo "sessions: ${SESSIONS}"
} | tee "${LOG}"

for SES in ${SESSIONS}; do
  short="${SES#ses-}"
  NRRD="${PROJ}/data/${SUBJ}/${SES}/ses${short}_mask_t1.seg.nrrd"
  mkdir -p "${ROOT_OUT}/${SES}"
  [ -f "${NRRD}" ] || { echo "[跳过] ${NRRD}" | tee -a "${LOG}"; continue; }
  python scripts_v6/nrrd_seg_to_nii.py \
    --nrrd "data/${SUBJ}/${SES}/ses${short}_mask_t1.seg.nrrd" \
    --out "${ROOT_OUT}/${SES}/lesion_on_t1ref.nii.gz" | tee -a "${LOG}"
done

docker_afni \
  -e REF_SES="${REF_SES}" \
  -e SESSIONS="${SESSIONS}" \
  -e SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT}" \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
OUT=/opt/workspace/'"${OUT_ROOT}"'/'"${SUBJ}"'/lesion_nmt
AW=/opt/workspace/'"${OUT_ROOT}"'/'"${SUBJ}"'/'"${REF_SES}"'/anat_aw/'"${SUBJ}"'_aw
T1=/opt/workspace/data/'"${SUBJ}"'/'"${REF_SES}"'/anat/'"${SUBJ}"'_'"${REF_SES}"'_T1w.nii.gz
NMT=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
BASE=${NMT}/NMT_v2.1_sym_05mm_SS.nii.gz
AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)
NSU=$(ls ${AW}/*_nsu.nii.gz | grep -v warp | head -1)
CHARM=$(ls ${AW}/CHARM_in_NMT*.nii.gz | head -1)

echo "T1=${T1}"
echo "NSU=${NSU} AFF=${AFF} NLW=${NLW}"
cp -f ${CHARM} ${OUT}/CHARM_in_NMT.nii.gz
3dTcat -overwrite -prefix ${OUT}/CHARM_L0_nmt.nii.gz "${CHARM}[0]"
3dTcat -overwrite -prefix ${OUT}/CHARM_L2_nmt.nii.gz "${CHARM}[2]"
3dinfo -labeltable ${CHARM} > ${OUT}/charm_labeltable.txt 2>/dev/null || true

reorient_nn() {
  local in=$1 out=$2 stem=$3
  3dWarp -overwrite -deoblique -prefix ${stem}_deob.nii.gz "${in}"
  3dcalc -overwrite -a ${stem}_deob.nii.gz -expr "step(a-0.5)" -prefix ${stem}_deob_bin.nii.gz
  3dresample -overwrite -orient LPI -prefix ${stem}_lpi.nii.gz -input ${stem}_deob_bin.nii.gz
  if [ -n "${SESSION_ORIENT_REFIT}" ]; then
    rm -f ${stem}_refit.nii.gz
    3dcopy ${stem}_lpi.nii.gz ${stem}_refit.nii.gz
    3drefit -orient ${SESSION_ORIENT_REFIT} ${stem}_refit.nii.gz
    3dresample -overwrite -orient LPI -prefix ${stem}_out.nii.gz -input ${stem}_refit.nii.gz
  else
    3dcopy -overwrite ${stem}_lpi.nii.gz ${stem}_out.nii.gz
  fi
  3dcalc -overwrite -a ${stem}_out.nii.gz -expr "step(a-0.5)" -prefix "${out}"
}

for SES in ${SESSIONS}; do
  echo "==== warp ${SES} ===="
  IN=${OUT}/${SES}/lesion_on_t1ref.nii.gz
  [ -f "${IN}" ] || continue
  W=${OUT}/${SES}/work
  mkdir -p ${W}
  3dresample -overwrite -master ${T1} -prefix ${W}/lesion_on_t1.nii.gz -input ${IN} -rmode NN
  3dcalc -overwrite -a ${W}/lesion_on_t1.nii.gz -expr "step(a-0.5)" -prefix ${W}/lesion_on_t1.nii.gz
  reorient_nn ${W}/lesion_on_t1.nii.gz ${W}/lesion_reor.nii.gz ${W}/m
  3dresample -overwrite -master ${NSU} -prefix ${W}/lesion_on_nsu.nii.gz -input ${W}/lesion_reor.nii.gz -rmode NN
  3dcalc -overwrite -a ${W}/lesion_on_nsu.nii.gz -expr "step(a-0.5)" -prefix ${W}/lesion_on_nsu.nii.gz
  3dNwarpApply -overwrite -nwarp "${NLW} ${AFF}" \
    -source ${W}/lesion_on_nsu.nii.gz -master ${BASE} -interp NN \
    -prefix ${OUT}/${SES}/lesion_in_nmt.nii.gz
  3dcalc -overwrite -a ${OUT}/${SES}/lesion_in_nmt.nii.gz -expr "step(a-0.5)" \
    -prefix ${OUT}/${SES}/lesion_in_nmt.nii.gz
  cp -f ${W}/lesion_on_nsu.nii.gz ${OUT}/${SES}/lesion_on_nsu.nii.gz

  @chauffeur_afni -ulay ${BASE} -olay ${OUT}/${SES}/lesion_in_nmt.nii.gz \
    -prefix ${OUT}/${SES}/qc_lesion_on_nmt -func_range 1 -opacity 6 \
    -montx 3 -monty 1 -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
  @chauffeur_afni -ulay ${NSU} -olay ${OUT}/${SES}/lesion_on_nsu.nii.gz \
    -prefix ${OUT}/${SES}/qc_lesion_on_nsu -func_range 1 -opacity 6 \
    -montx 3 -monty 1 -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
  echo "nvox_nmt=$(3dBrickStat -non-zero -count ${OUT}/${SES}/lesion_in_nmt.nii.gz)"
done
echo "WARP DONE"
'

python scripts_v6/summarize_lesion_charm.py \
  --root "${ROOT_OUT}" \
  --sessions ${SESSIONS} \
  --ref-ses "${REF_SES}" \
  2>&1 | tee -a "${LOG}"

python scripts_v6/summarize_lesion_d99.py \
  --root "${ROOT_OUT}" \
  --sessions ${SESSIONS} \
  --ref-ses "${REF_SES}" \
  2>&1 | tee -a "${LOG}"

echo "输出: ${ROOT_OUT}"
