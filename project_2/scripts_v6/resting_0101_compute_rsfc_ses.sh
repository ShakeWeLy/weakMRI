#!/usr/bin/env bash
# 单 session：errts → ReHo + fALFF/ALFF（AFNI 3dReHo / 3dRSFC）
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v6/resting_0101_compute_rsfc_ses.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-092390}"
SES="${SES:-ses-01}"
FBOT="${FBOT:-0.01}"
FTOP="${FTOP:-0.08}"
REHO_NEIGH="${REHO_NEIGH:-27}"

OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
OUT_ROOT="${OUT_ROOT:-output_v6}"
export SUBJ SES OUT_HOST OUT_ROOT FBOT FTOP REHO_NEIGH MSYS_NO_PATHCONV=1

PP_HOST="${OUT_HOST}/${SUBJ}/${SES}/func_pp"
RSFC_HOST="${OUT_HOST}/${SUBJ}/${SES}/func_rsfc"
AP_RES="${OUT_HOST}/${SUBJ}/${SES}/func_rest/${REST_ID}.results"
LOG_DIR="${OUT_HOST}/${SUBJ}/${SES}/logs"
mkdir -p "${RSFC_HOST}" "${LOG_DIR}"

ERRTS="${PP_HOST}/errts.nii.gz"
if [ ! -f "${ERRTS}" ]; then
  echo "ERROR: 缺少 ${ERRTS}，请先跑 03 + 04" >&2
  exit 1
fi

shopt -s nullglob
MASK_HEAD=( "${AP_RES}"/full_mask*.HEAD )
shopt -u nullglob
if [ ${#MASK_HEAD[@]} -eq 0 ]; then
  echo "ERROR: 缺少 full_mask（${AP_RES}）" >&2
  exit 1
fi
MASK_HEAD="${MASK_HEAD[0]}"

PP_REL="${OUT_ROOT}/${SUBJ}/${SES}/func_pp"
RSFC_REL="${OUT_ROOT}/${SUBJ}/${SES}/func_rsfc"
FUNC_REL="${OUT_ROOT}/${SUBJ}/${SES}/func_rest"
MASK_REL="${FUNC_REL}/${REST_ID}.results/$(basename "${MASK_HEAD}" .HEAD)"
ERRTS_REL="${PP_REL}/errts.nii.gz"

echo "==== ReHo/fALFF ${SUBJ} ${SES} ===="
echo "errts: ${ERRTS}"
echo "mask:  ${MASK_HEAD}"
echo "band:  ${FBOT}-${FTOP} Hz"
echo "输出:  ${RSFC_HOST}"

INNER="${RSFC_HOST}/_run_rsfc_inner.sh"
cat > "${INNER}" <<'EOS'
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}
export AFNI_COMPRESSOR=GZIP

OUT=/opt/workspace/${RSFC_REL}
ERRTS=/opt/workspace/${ERRTS_REL}
MASK_IN=/opt/workspace/${MASK_REL}
mkdir -p "${OUT}"
cd "${OUT}"

if [ -f reho.nii.gz ] && [ -f falff.nii.gz ] && [ -f alff.nii.gz ]; then
  echo "[跳过] 已有 reho/falff/alff"
  exit 0
fi

echo "==== 1) mask → errts 网格 ===="
3dresample -overwrite -rmode NN -master "${ERRTS}" -input "${MASK_IN}" -prefix brain_mask.nii.gz

echo "==== 2) 3dRSFC fALFF/ALFF (${FBOT}-${FTOP} Hz) ===="
3dRSFC -nodetrend -mask brain_mask.nii.gz -prefix rsfc -no_rs_out ${FBOT} ${FTOP} "${ERRTS}"

echo "==== 3) 3dReHo (nneigh=${REHO_NEIGH}) ===="
3dReHo -prefix reho_afni -mask brain_mask.nii.gz -nneigh ${REHO_NEIGH} -inset "${ERRTS}"

echo "==== 4) NIfTI 导出 ===="
3dcopy -overwrite rsfc_fALFF+tlrc falff.nii.gz
3dcopy -overwrite rsfc_ALFF+tlrc alff.nii.gz
3dcopy -overwrite reho_afni+tlrc reho.nii.gz

# 清理 AFNI 临时体（保留 nii.gz）
rm -f rsfc_*+tlrc.* reho_afni+tlrc.* 2>/dev/null || true

cat > params.txt <<EOF
subj=${SUBJ}
ses=${SES}
errts=${ERRTS_REL}
mask=${MASK_REL}
bandpass_hz=${FBOT}-${FTOP}
reho_nneigh=${REHO_NEIGH}
nodetrend=1
EOF

echo "==== 完成 ${OUT} ===="
ls -lh reho.nii.gz falff.nii.gz alff.nii.gz brain_mask.nii.gz
EOS

docker_afni \
  -e RSFC_REL="${RSFC_REL}" \
  -e ERRTS_REL="${ERRTS_REL}" \
  -e MASK_REL="${MASK_REL}" \
  -e FBOT="${FBOT}" \
  -e FTOP="${FTOP}" \
  -e REHO_NEIGH="${REHO_NEIGH}" \
  afni/afni_make_build \
  bash /opt/workspace/${RSFC_REL}/_run_rsfc_inner.sh \
  2>&1 | tee "${LOG_DIR}/resting_rsfc_${SES}_$(date +%Y%m%d_%H%M%S).log"

echo "OK: ${RSFC_HOST}"
