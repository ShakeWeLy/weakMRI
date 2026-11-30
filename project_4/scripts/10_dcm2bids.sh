#!/usr/bin/env bash
# 10：原始 DICOM -> BIDS（dcm2bids，MRI conda 环境）
# 每个 session 一份配置：scripts/bids/config_${SES}.json
# 输出: ${OUT_HOST}/bids/
#
#   SES=ses-pre bash project_4/scripts/10_dcm2bids.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

DCM2BIDS="${DCM2BIDS:-/f/Pydata/anacondai/envs/MRI/Scripts/dcm2bids.exe}"
CONFIG="${SCRIPT_DIR}/bids/config_${SES}.json"
BIDS_OUT="${OUT_HOST}/bids"
PART="${SUBJ#sub-}"

if [ ! -f "${CONFIG}" ]; then
  echo "ERROR: 缺少配置 ${CONFIG}" >&2
  exit 1
fi
if [ ! -d "${RAW_SESS}" ]; then
  echo "ERROR: 找不到原始数据 ${RAW_SESS}" >&2
  exit 1
fi

mkdir -p "${BIDS_OUT}"
echo "==== 10 dcm2bids ${SUBJ} ${SES} ===="
echo "原始: ${RAW_SESS}"
echo "配置: ${CONFIG}"
echo "输出: ${BIDS_OUT}"

"${DCM2BIDS}" \
  -d "$(cygpath -w "${RAW_SESS}")" \
  -p "${PART}" \
  -s "${SES#ses-}" \
  -c "$(cygpath -w "${CONFIG}")" \
  -o "$(cygpath -w "${BIDS_OUT}")" \
  --clobber

# dcm2bids 不会生成 dataset_description.json，这里补上（已存在则不覆盖）
DESC="${BIDS_OUT}/dataset_description.json"
if [ ! -f "${DESC}" ]; then
  cat > "${DESC}" <<'EOF'
{
  "Name": "project_4 macaque PD/post-op MRI (150222)",
  "BIDSVersion": "1.9.0",
  "DatasetType": "raw",
  "Authors": ["weakliy"]
}
EOF
fi

README="${BIDS_OUT}/README"
if [ ! -f "${README}" ]; then
  cat > "${README}" <<'EOF'
Macaque MRI (project_4, subject 150222), converted from raw DICOM with dcm2bids.
Sessions: ses-pre (and later post-op sessions as they are converted).
EOF
fi

# 临时目录体积大，转换完成后删除
rm -rf "${BIDS_OUT}/tmp_dcm2bids"

echo "==== 10 完成 ===="
find "${BIDS_OUT}/sub-${PART}/${SES}" -type f 2>/dev/null | sort
