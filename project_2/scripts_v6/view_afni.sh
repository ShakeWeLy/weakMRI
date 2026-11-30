#!/usr/bin/env bash
# 交互式 AFNI GUI 查看（非 PNG）
#
#   SUBJ=sub-092390 SES=ses-01 MODE=dti-fa bash scripts_v6/view_afni.sh
#   SUBJ=sub-092390 SES=ses-01 MODE=reho   bash scripts_v6/view_afni.sh
#
# MODE: dti-fa | dti-md | dti-ad | dti-rd | reho | falff | alff
# 需要: VcXsrv 已启动 + DISPLAY=host.docker.internal:0.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SES="${SES:-ses-01}"
MODE="${MODE:-dti-fa}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
DISPLAY="${DISPLAY:-host.docker.internal:0.0}"

export MSYS_NO_PATHCONV=1 SUBJ SES MODE

echo "==== AFNI GUI ${SUBJ} ${SES} MODE=${MODE} ===="
echo "DISPLAY=${DISPLAY}"
echo "关闭 AFNI 窗口后终端返回。"

docker run --rm -it \
  -e DISPLAY="${DISPLAY}" \
  -e AFNI_IMSAVE_WARNINGS=NO \
  -e SUBJ="${SUBJ}" \
  -e SES="${SES}" \
  -e MODE="${MODE}" \
  -v "${PROJ}:/opt/workspace" \
  -v "${OUT_HOST}:/opt/workspace/output_v6" \
  -v "${NMT_HOST}:/opt/workspace/atlas/NMT_v2.1_sym:ro" \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
ULAY=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm/NMT_v2.1_sym_05mm_SS.nii.gz
QC=/opt/workspace/output_v6/${SUBJ}/${SES}/dwi/align_aw
RSFC=/opt/workspace/output_v6/${SUBJ}/${SES}/func_rsfc
FR=0.6
OLAY=""
case "${MODE}" in
  dti-fa) OLAY=${QC}/dti_fa_in_nmt.nii.gz;  FR=0.6 ;;
  dti-md) OLAY=${QC}/dti_md_in_nmt.nii.gz;  FR=0.0015 ;;
  dti-ad) OLAY=${QC}/dti_ad_in_nmt.nii.gz;  FR=0.0015 ;;
  dti-rd) OLAY=${QC}/dti_rd_in_nmt.nii.gz;  FR=0.0015 ;;
  reho)   OLAY=${RSFC}/reho.nii.gz;         FR=0.5 ;;
  falff)  OLAY=${RSFC}/falff.nii.gz;        FR=0.35 ;;
  alff)   OLAY=${RSFC}/alff.nii.gz;         FR=50 ;;
  *) echo "未知 MODE=${MODE}" >&2; exit 1 ;;
esac

OLAY_USE=${OLAY}
case "${MODE}" in
  reho|falff|alff)
    OLAY_USE=/tmp/olay_in_nmt.nii.gz
    3dresample -overwrite -rmode Li -master ${ULAY} -input ${OLAY} -prefix ${OLAY_USE}
    ;;
esac

[ -f "${ULAY}" ] && [ -f "${OLAY_USE}" ]
echo "underlay: ${ULAY}"
echo "overlay:  ${OLAY_USE} (func_range=${FR})"

cd /tmp
exec afni -no_detach \
  -com "OPEN_WINDOW axialimage" \
  -com "OPEN_WINDOW sagittalimage" \
  -com "OPEN_WINDOW coronalimage" \
  -com "SET_UNDERLAY ${ULAY}" \
  -com "SET_OVERLAY ${OLAY_USE}" \
  -com "SET_FUNC_RANGE ${FR}" \
  -com "SEE_OVERLAY +" \
  "${ULAY}" "${OLAY_USE}"
'
