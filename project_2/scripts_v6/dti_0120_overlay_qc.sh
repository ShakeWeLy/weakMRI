#!/usr/bin/env bash
# DTI FA/MD/AD/RD 叠在 NMT / T1 / b0 上的 QC 图（AFNI @chauffeur_afni）
# 若 06 已跑过，NMT/T1 段多数已存在；本脚本补 AD 并统一刷新。
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v6/dti_0120_overlay_qc.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SES="${SES:-ses-01}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
export SUBJ SES OUT_HOST OUT_ROOT AW_REL DWI_REL MSYS_NO_PATHCONV=1

QC_HOST="${OUT_HOST}/${SUBJ}/${SES}/dwi/align_aw"
if [ ! -f "${QC_HOST}/dti_fa_in_nmt.nii.gz" ]; then
  echo "ERROR: 先跑 06_dwi_qc_aw.sh" >&2
  exit 1
fi

echo "==== DTI overlay QC ${SUBJ} ${SES} ===="

docker_afni \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export MPLBACKEND=Agg
AW=/opt/workspace/${AW_REL}/${SUBJ}_aw
QC=/opt/workspace/${DWI_REL}/align_aw
BASE=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm/NMT_v2.1_sym_05mm_SS.nii.gz
ANAT_SS=$(ls ${AW}/*_nsu.nii.gz 2>/dev/null | grep -v warp | head -1)
[ -n "${ANAT_SS}" ] || ANAT_SS=$(ls ${AW}/*_ns.nii.gz | grep -v warp | head -1)

chauf() {
  local ulay=$1 olay=$2 prefix=$3 range=$4
  @chauffeur_afni -ulay ${ulay} -olay ${olay} \
    -prefix ${QC}/${prefix} -func_range ${range} -cbar hot_col \
    -set_dicom_xyz 0 -6 17 -opacity 6 -montx 3 -monty 1 \
    -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean
}

echo "---- NMT 空间 ----"
chauf ${BASE} ${QC}/dti_fa_in_nmt.nii.gz qc_fa_on_nmt 0.6
chauf ${BASE} ${QC}/dti_md_in_nmt.nii.gz qc_md_on_nmt 0.0015
chauf ${BASE} ${QC}/dti_rd_in_nmt.nii.gz qc_rd_on_nmt 0.0015
[ -f ${QC}/dti_ad_in_nmt.nii.gz ] && chauf ${BASE} ${QC}/dti_ad_in_nmt.nii.gz qc_ad_on_nmt 0.0015
chauf ${BASE} ${QC}/mean_b0_in_nmt.nii.gz qc_b0_on_nmt 2000

echo "---- T1 空间 ----"
chauf ${ANAT_SS} ${QC}/dti_fa_in_t1.nii.gz qc_fa_on_t1 0.6
chauf ${ANAT_SS} ${QC}/dti_md_in_t1.nii.gz qc_md_on_t1 0.0015
chauf ${ANAT_SS} ${QC}/dti_rd_in_t1.nii.gz qc_rd_on_t1 0.0015
[ -f ${QC}/dti_ad_in_t1.nii.gz ] && chauf ${ANAT_SS} ${QC}/dti_ad_in_t1.nii.gz qc_ad_on_t1 0.0015

echo "---- DWI b0 空间 ----"
chauf ${QC}/mean_b0_reor.nii.gz ${QC}/dti_fa_reor.nii.gz qc_fa_on_b0 0.6

ls -la ${QC}/qc_*_on_nmt.*.png ${QC}/qc_ad_on_nmt.*.png 2>/dev/null | head -20
'
echo "OK: ${QC_HOST}/qc_*_on_*.png"
