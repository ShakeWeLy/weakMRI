#!/usr/bin/env bash
# ReHo / fALFF / ALFF 叠在 NMT 模板上的 QC 图（AFNI @chauffeur_afni）
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v6/resting_0120_overlay_qc.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SES="${SES:-ses-01}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
export SUBJ SES OUT_HOST OUT_ROOT MSYS_NO_PATHCONV=1

RSFC_HOST="${OUT_HOST}/${SUBJ}/${SES}/func_rsfc"
if [ ! -f "${RSFC_HOST}/reho.nii.gz" ]; then
  echo "ERROR: 先跑 resting_0101_compute_rsfc_ses.sh" >&2
  exit 1
fi

echo "==== REST overlay QC ${SUBJ} ${SES} ===="
echo "输出: ${RSFC_HOST}/qc_overlay/"

docker_afni \
  -e RSFC_REL="${OUT_ROOT}/${SUBJ}/${SES}/func_rsfc" \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export MPLBACKEND=Agg
RSFC=/opt/workspace/${RSFC_REL}
BASE=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm/NMT_v2.1_sym_05mm_SS.nii.gz
OUT=${RSFC}/qc_overlay
mkdir -p ${OUT}

overlay() {
  local name=$1 olay=$2 range=$3 cbar=${4:-hot_col}
  local resampled=${OUT}/${name}_in_nmt.nii.gz
  3dresample -overwrite -rmode Li -master ${BASE} -input ${olay} -prefix ${resampled}
  @chauffeur_afni -ulay ${BASE} -olay ${resampled} \
    -prefix ${OUT}/qc_${name}_on_nmt -func_range ${range} -cbar ${cbar} \
    -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
    -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean
}

overlay reho ${RSFC}/reho.nii.gz 0.5 Reds_and_Blues_Inv
overlay falff ${RSFC}/falff.nii.gz 0.35 hot_col
overlay alff ${RSFC}/alff.nii.gz 50 hot_col

# 可选：叠 D99 轮廓（NN 重采样）
D99=/opt/workspace/output_v6/${SUBJ}/lesion_nmt/D99_in_NMT.nii.gz
if [ -f "${D99}" ]; then
  @chauffeur_afni -ulay ${BASE} -olay ${OUT}/reho_in_nmt.nii.gz \
    -prefix ${OUT}/qc_reho_d99outline_on_nmt -func_range 0.5 -cbar Reds_and_Blues_Inv \
    -set_dicom_xyz 0 -6 17 -opacity 5 -montx 3 -monty 1 \
    -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
fi

ls -la ${OUT}/qc_*_on_nmt.*.png
'
echo "OK: ${RSFC_HOST}/qc_overlay/"
