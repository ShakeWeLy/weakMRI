#!/usr/bin/env bash
# ss0：原始 DICOM → BIDS（dcm2bids）
#   SUBJ=150222 SES=ses-pre bash ss0.convertBIDS.sh
# DICOM 目录取 config/subjects.tsv 的 raw_dicom 列（相对 RAW_ROOT），或直接给 RAW_DIR。
source "$(dirname "$0")/config/parameters.sh"

if [ -z "${RAW_DIR:-}" ]; then
  rel=$(awk -F'\t' -v s="${SUBJ}" -v e="${SES}" '$1==s && $2==e {print $4}' "${SRC}/config/subjects.tsv")
  [ -n "${rel}" ] || die "subjects.tsv 中 ${SUBJ} ${SES} 无 raw_dicom，请设 RAW_DIR"
  RAW_DIR="${RAW_ROOT}/${SUBJ}/${rel}"
fi
need "${RAW_DIR}"
done_or_force "${BIDS}/anat/${SUB}_${SES}_T1w.nii.gz"

log "dcm2bids ${RAW_DIR} → ${BIDS_ROOT}"
"${DCM2BIDS}" -d "$(pypath "${RAW_DIR}")" -p "${SUBJ}" -s "${SES#ses-}" \
  -c "$(pypath "${SRC}/config/bids_config.json")" -o "$(pypath "${BIDS_ROOT}")" --clobber
rm -rf "${BIDS_ROOT}/tmp_dcm2bids"

[ -f "${BIDS_ROOT}/dataset_description.json" ] || cat > "${BIDS_ROOT}/dataset_description.json" <<'EOF'
{ "Name": "project_4 macaque MRI", "BIDSVersion": "1.9.0", "DatasetType": "raw" }
EOF
ls -R "${BIDS}"
