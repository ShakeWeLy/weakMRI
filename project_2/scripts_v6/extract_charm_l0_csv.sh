#!/usr/bin/env bash
# 从已有 align_aw 的 *_in_nmt 提取 CHARM L0 CSV（不重跑配准）
#   SUBJ=sub-092390 SES=ses-02 bash scripts_v6/extract_charm_l0_csv.sh
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
ensure_v5_dirs

QC_HOST="${OUT_HOST}/${SUBJ}/${SES}/dwi/align_aw"
for f in dti_fa_in_nmt dti_md_in_nmt dti_rd_in_nmt dwi_mask_in_nmt_bin; do
  if [ ! -f "${QC_HOST}/${f}.nii.gz" ]; then
    echo "ERROR: 缺少 ${QC_HOST}/${f}.nii.gz（请先跑 06）" >&2
    exit 1
  fi
done

docker_afni -w /opt/workspace afni/afni_make_build bash -lc "
set -euo pipefail
AW=/opt/workspace/${AW_REL}/${SUBJ}_aw
QC=/opt/workspace/${DWI_REL}/align_aw
CHARM_NMT=\$(ls \${AW}/CHARM_in_NMT*.nii.gz | head -1)
3dTcat -overwrite -prefix \${QC}/CHARM00_nmt.nii.gz \"\${CHARM_NMT}[0]\"
for metric in fa md rd; do
  3dcalc -overwrite -a \${QC}/dti_\${metric}_in_nmt.nii.gz -b \${QC}/dwi_mask_in_nmt_bin.nii.gz \
    -expr 'a*step(b)' -prefix \${QC}/dti_\${metric}_in_nmt_masked.nii.gz >/dev/null
done
{
  echo 'subj,ses,metric,roi_id,roi_name,nzmean,nzvoxels'
  for metric in FA MD RD; do
    m=\$(echo \"\${metric}\" | tr 'A-Z' 'a-z')
    for rid in 1 90 138 231; do
      case \"\${rid}\" in
        1) rname=Frontal ;;
        90) rname=Parietal ;;
        138) rname=Temporal ;;
        231) rname=Occipital ;;
      esac
      3dcalc -overwrite -a \${QC}/CHARM00_nmt.nii.gz -expr \"equals(a,\${rid})\" \
        -prefix \${QC}/tmp_roi_\${rid}.nii.gz >/dev/null
      vals=\$(3dROIstats -quiet -nzmean -nzvoxels -mask \${QC}/tmp_roi_\${rid}.nii.gz \
        \${QC}/dti_\${m}_in_nmt_masked.nii.gz)
      mean=\$(echo \"\${vals}\" | awk '{print \$2}')
      nvox=\$(echo \"\${vals}\" | awk '{print \$3}')
      echo \"\${SUBJ},\${SES},\${metric},\${rid},\${rname},\${mean},\${nvox}\"
    done
  done
} > \${QC}/stats_charm_l0_nmt.csv
rm -f \${QC}/tmp_roi_*.nii.gz
echo \"wrote \${QC}/stats_charm_l0_nmt.csv\"
cat \${QC}/stats_charm_l0_nmt.csv
"
echo "OK: ${QC_HOST}/stats_charm_l0_nmt.csv"
