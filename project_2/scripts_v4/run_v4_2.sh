#!/usr/bin/env bash
# V4.2 正式入口：无 eddy + tight mask（0.50/3）
# 调用本目录 05_dwi_mrtrix.sh（SKIP_EDDY=1），输出到 e:/MRI/project_2_V4.2，并做 mask QC
#
#   SUBJ=sub-16093 SES=ses-01 bash scripts_v4/run_v4_2.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"

REQUESTED_SUBJ="${SUBJ:-sub-16093}"
REQUESTED_SES="${SES:-ses-01}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
SUBJ="${REQUESTED_SUBJ}"
SES="${REQUESTED_SES}"

OUT_ROOT="${V42_OUT_ROOT}"
OUT_HOST="${V42_OUT_HOST}"
DWI_REL="${OUT_ROOT}/${SUBJ}/${SES}/dwi"
AW_REL="${OUT_ROOT}/${SUBJ}/${SES}/anat_aw"
MASK_THR_FRAC="${MASK_THR_FRAC:-${V42_MASK_THR_FRAC:-0.50}}"
MASK_OPEN_NPASS="${MASK_OPEN_NPASS:-${V42_MASK_OPEN_NPASS:-3}}"
SKIP_EDDY=1
export SUBJ SES OUT_ROOT OUT_HOST DWI_REL AW_REL \
  MASK_THR_FRAC MASK_OPEN_NPASS SKIP_EDDY MSYS_NO_PATHCONV=1

DST_DWI="${OUT_HOST}/${SUBJ}/${SES}/dwi"
AW_DIR="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw"
mkdir -p "${DST_DWI}/preproc_qc" "${OUT_HOST}/${SUBJ}/${SES}/logs"
LOG="${OUT_HOST}/${SUBJ}/${SES}/logs/v4_2_$(date +%Y%m%d_%H%M%S).log"

# 若 V4.2 无 AW，从 V4 拷贝
if [ ! -f "${AW_DIR}/${SUBJ}_anat_nsu.nii.gz" ] && [ ! -f "${AW_DIR}/${SUBJ}_anat_ns.nii.gz" ]; then
  AW_SRC="${V42_AW_SOURCE_HOST:-e:/MRI/project_2_v4}/${SUBJ}/${SES}/anat_aw"
  echo "拷贝 AW: ${AW_SRC} → ${OUT_HOST}/${SUBJ}/${SES}/anat_aw" | tee "${LOG}"
  mkdir -p "${OUT_HOST}/${SUBJ}/${SES}/anat_aw"
  cp -a "${AW_SRC}/." "${OUT_HOST}/${SUBJ}/${SES}/anat_aw/"
fi

{
  echo "==== V4.2 = 无 eddy + tight mask ===="
  echo "05: ${SCRIPT_DIR}/05_dwi_mrtrix.sh (SKIP_EDDY=1)"
  echo "dst: ${DST_DWI}"
  echo "mask: frac=${MASK_THR_FRAC} open=${MASK_OPEN_NPASS}"
} | tee -a "${LOG}"

SUBJ="${SUBJ}" SES="${SES}" \
  OUT_ROOT="${OUT_ROOT}" OUT_HOST="${OUT_HOST}" \
  MASK_THR_FRAC="${MASK_THR_FRAC}" MASK_OPEN_NPASS="${MASK_OPEN_NPASS}" \
  SKIP_EDDY=1 \
  bash "${SCRIPT_DIR}/05_dwi_mrtrix.sh" 2>&1 | tee -a "${LOG}"

{
  echo "V4.2 = no eddy + tight mask (scripts_v4/05 SKIP_EDDY=1)"
  echo "MASK_THR_FRAC=${MASK_THR_FRAC} MASK_OPEN_NPASS=${MASK_OPEN_NPASS}"
  echo -n "mask_raw_voxels="
  docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dwi_mask_raw.mif" \
    -mask "/opt/workspace/${DWI_REL}/dwi_mask_raw.mif" -output count
  echo -n "mask_tight_voxels="
  docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dwi_mask.mif" \
    -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" -output count
  echo -n "FA "
  awk 'NR==2 {printf "min=%s max=%s mean=%s\n",$7,$8,$4}' "${DST_DWI}/stats_fa.txt"
  echo -n "MD "
  awk 'NR==2 {printf "min=%s max=%s mean=%s\n",$7,$8,$4}' "${DST_DWI}/stats_md.txt"
} | tee "${DST_DWI}/VERSION_V4.2.txt" | tee -a "${LOG}"

echo "[QC] mask / FA on b0 ..." | tee -a "${LOG}"
for f in mean_b0 dwi_mask dwi_mask_raw dti_fa; do
  [ -f "${DST_DWI}/${f}.nii.gz" ] || \
    docker_mrtrix mrconvert "/opt/workspace/${DWI_REL}/${f}.mif" \
      "/opt/workspace/${DWI_REL}/${f}.nii.gz" -force
done

docker_afni \
  -e DWI_REL="${DWI_REL}" \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
DWI=/opt/workspace/${DWI_REL}
QC=${DWI}/preproc_qc
mkdir -p ${QC}
@chauffeur_afni -ulay ${DWI}/mean_b0.nii.gz -olay ${DWI}/dwi_mask_raw.nii.gz \
  -prefix ${QC}/qc_mask_raw_on_b0 \
  -func_range 1 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${DWI}/mean_b0.nii.gz -olay ${DWI}/dwi_mask.nii.gz \
  -prefix ${QC}/qc_mask_tight_on_b0 \
  -func_range 1 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${DWI}/mean_b0.nii.gz -olay ${DWI}/dti_fa.nii.gz \
  -prefix ${QC}/qc_fa_on_b0 \
  -func_range 0.6 -cbar hot_col -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
ls ${QC}/qc_*.png
' 2>&1 | tee -a "${LOG}"

echo "==== V4.2 完成 → ${DST_DWI} ====" | tee -a "${LOG}"
echo "QC: ${DST_DWI}/preproc_qc/qc_mask_tight_on_b0.*.png"
cat "${DST_DWI}/VERSION_V4.2.txt"
