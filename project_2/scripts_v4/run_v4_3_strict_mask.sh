#!/usr/bin/env bash
# V4.3：在 V4.1（eddy）预处理上试用更严 mask，不重跑 eddy。
# 默认：MASK_THR_FRAC=0.55  MASK_OPEN_NPASS=4
#
#   bash scripts_v4/run_v4_3_strict_mask.sh
#   SUBJ=sub-16093 SES=ses-01 bash scripts_v4/run_v4_3_strict_mask.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"

REQUESTED_SUBJ="${SUBJ:-sub-16093}"
REQUESTED_SES="${SES:-ses-01}"
REQUESTED_FRAC="${MASK_THR_FRAC:-}"
REQUESTED_OPEN="${MASK_OPEN_NPASS:-}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
SUBJ="${REQUESTED_SUBJ}"
SES="${REQUESTED_SES}"

SRC_HOST="${V43_SRC_HOST:-${V41_OUT_HOST}}"
OUT_ROOT="${V43_OUT_ROOT}"
OUT_HOST="${V43_OUT_HOST}"
DWI_REL="${OUT_ROOT}/${SUBJ}/${SES}/dwi"
# 优先：命令行显式传入；否则用 V4.3 更严默认（勿被 _config 的 0.50/3 抢占）
MASK_THR_FRAC="${REQUESTED_FRAC:-${V43_MASK_THR_FRAC}}"
MASK_OPEN_NPASS="${REQUESTED_OPEN:-${V43_MASK_OPEN_NPASS}}"
export SUBJ SES OUT_ROOT OUT_HOST DWI_REL MASK_THR_FRAC MASK_OPEN_NPASS MSYS_NO_PATHCONV=1

SRC_DWI="${SRC_HOST}/${SUBJ}/${SES}/dwi"
DST_DWI="${OUT_HOST}/${SUBJ}/${SES}/dwi"
mkdir -p "${DST_DWI}/mask_tighten_qc" "${OUT_HOST}/${SUBJ}/${SES}/logs"
LOG="${OUT_HOST}/${SUBJ}/${SES}/logs/v4_3_strict_mask_$(date +%Y%m%d_%H%M%S).log"

need() {
  local f="$1"
  if [ ! -f "${SRC_DWI}/${f}" ]; then
    echo "ERROR: 缺少 V4.1 产物 ${SRC_DWI}/${f}" >&2
    exit 1
  fi
}

need dwi_bias.mif
need mean_b0.mif
# 优先用原始 dwi2mask；若无 raw 则退回当前 mask
if [ -f "${SRC_DWI}/dwi_mask_raw.mif" ]; then
  RAW_SRC="dwi_mask_raw.mif"
else
  RAW_SRC="dwi_mask.mif"
fi

{
  echo "==== V4.3 stricter mask ===="
  echo "subject: ${SUBJ} ${SES}"
  echo "src: ${SRC_DWI}"
  echo "dst: ${DST_DWI}"
  echo "MASK_THR_FRAC=${MASK_THR_FRAC}"
  echo "MASK_OPEN_NPASS=${MASK_OPEN_NPASS}"
  echo "raw_source=${RAW_SRC}"
} | tee "${LOG}"

# 复用 V4.1 预处理（不重跑 eddy）
for f in dwi_bias.mif mean_b0.mif dwi_noise.mif; do
  if [ -f "${SRC_DWI}/${f}" ] && [ ! -f "${DST_DWI}/${f}" ]; then
    cp -n "${SRC_DWI}/${f}" "${DST_DWI}/${f}" || cp "${SRC_DWI}/${f}" "${DST_DWI}/${f}"
  fi
done
cp "${SRC_DWI}/${RAW_SRC}" "${DST_DWI}/dwi_mask_raw.mif"

echo "[1/4] tighten mask ..." | tee -a "${LOG}"
B0_MED="$(docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/mean_b0.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask_raw.mif" -output median | tr -d '\r')"
MASK_THR="$(awk -v m="${B0_MED}" -v f="${MASK_THR_FRAC}" 'BEGIN { printf "%.8f", m*f }')"
echo "mask tighten: b0_median=${B0_MED} thr=${MASK_THR} (frac=${MASK_THR_FRAC}) open_npass=${MASK_OPEN_NPASS}" \
  | tee -a "${LOG}"

docker_mrtrix mrcalc "/opt/workspace/${DWI_REL}/mean_b0.mif" "${MASK_THR}" -gt \
  "/opt/workspace/${DWI_REL}/dwi_mask_raw.mif" -mult \
  "/opt/workspace/${DWI_REL}/dwi_mask_b0thr.mif" -force
docker_mrtrix maskfilter "/opt/workspace/${DWI_REL}/dwi_mask_b0thr.mif" erode \
  "/opt/workspace/${DWI_REL}/dwi_mask_erode.mif" -npass "${MASK_OPEN_NPASS}" -force
docker_mrtrix maskfilter "/opt/workspace/${DWI_REL}/dwi_mask_erode.mif" dilate \
  "/opt/workspace/${DWI_REL}/dwi_mask_open.mif" -npass "${MASK_OPEN_NPASS}" -force
docker_mrtrix maskfilter "/opt/workspace/${DWI_REL}/dwi_mask_open.mif" connect \
  "/opt/workspace/${DWI_REL}/dwi_mask_cc.mif" -largest -force
docker_mrtrix maskfilter "/opt/workspace/${DWI_REL}/dwi_mask_cc.mif" dilate \
  "/opt/workspace/${DWI_REL}/dwi_mask_dil.mif" -npass 2 -force
docker_mrtrix maskfilter "/opt/workspace/${DWI_REL}/dwi_mask_dil.mif" erode \
  "/opt/workspace/${DWI_REL}/dwi_mask_tight.mif" -npass 2 -force
docker_mrtrix mrconvert "/opt/workspace/${DWI_REL}/dwi_mask_tight.mif" \
  "/opt/workspace/${DWI_REL}/dwi_mask.mif" -datatype bit -force

{
  echo -n "mask_raw_voxels="
  docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dwi_mask_raw.mif" \
    -mask "/opt/workspace/${DWI_REL}/dwi_mask_raw.mif" -output count
  echo -n "mask_tight_voxels="
  docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dwi_mask_tight.mif" \
    -mask "/opt/workspace/${DWI_REL}/dwi_mask_tight.mif" -output count
} | tee -a "${LOG}"

echo "[2/4] dwi2tensor + tensor2metric ..." | tee -a "${LOG}"
docker_mrtrix dwi2tensor "/opt/workspace/${DWI_REL}/dwi_bias.mif" \
  "/opt/workspace/${DWI_REL}/dti_tensor.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" -force 2>&1 | tee -a "${LOG}"
docker_mrtrix tensor2metric "/opt/workspace/${DWI_REL}/dti_tensor.mif" \
  -fa "/opt/workspace/${DWI_REL}/dti_fa.mif" \
  -adc "/opt/workspace/${DWI_REL}/dti_md.mif" \
  -ad "/opt/workspace/${DWI_REL}/dti_ad.mif" \
  -rd "/opt/workspace/${DWI_REL}/dti_rd.mif" \
  -vector "/opt/workspace/${DWI_REL}/dti_vec.mif" -force 2>&1 | tee -a "${LOG}"

echo "[3/4] export + metric QC ..." | tee -a "${LOG}"
for f in dti_fa dti_md dti_ad dti_rd dwi_mask dwi_mask_raw dwi_mask_tight mean_b0; do
  docker_mrtrix mrconvert "/opt/workspace/${DWI_REL}/${f}.mif" \
    "/opt/workspace/${DWI_REL}/${f}.nii.gz" -force
done
docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dti_fa.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" > "${DST_DWI}/stats_fa.txt"
docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dti_md.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" > "${DST_DWI}/stats_md.txt"
{
  awk 'NR==2 {printf "FA min=%s max=%s\n", $7, $8}' "${DST_DWI}/stats_fa.txt"
  awk 'NR==2 {printf "MD min=%s max=%s\n", $7, $8}' "${DST_DWI}/stats_md.txt"
  if awk 'NR==2 && ($7 < 0 || $8 > 1)' "${DST_DWI}/stats_fa.txt"; then
    echo "WARNING: FA 范围超出理论值 [0,1]"
  else
    echo "FA 范围检查: OK"
  fi
  if awk 'NR==2 && ($7 < 0)' "${DST_DWI}/stats_md.txt"; then
    echo "WARNING: MD 存在负值"
  else
    echo "MD 范围检查: OK"
  fi
} | tee "${DST_DWI}/metric_qc.txt" | tee -a "${LOG}"

echo "[4/4] AFNI mask QC montages ..." | tee -a "${LOG}"
docker_afni \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
DWI=/opt/workspace/'"${DWI_REL}"'
QC=${DWI}/mask_tighten_qc
mkdir -p ${QC}
# removed = raw - tight
3dcalc -overwrite -a ${DWI}/dwi_mask_raw.nii.gz -b ${DWI}/dwi_mask_tight.nii.gz \
  -expr "step(a-0.5)*not(step(b-0.5))" -prefix ${QC}/mask_removed_vs_raw.nii.gz
@chauffeur_afni -ulay ${DWI}/mean_b0.nii.gz -olay ${DWI}/dwi_mask_raw.nii.gz \
  -prefix ${QC}/qc_rawmask_on_b0 -func_range 1 -opacity 5 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${DWI}/mean_b0.nii.gz -olay ${DWI}/dwi_mask_tight.nii.gz \
  -prefix ${QC}/qc_tightmask_on_b0 -func_range 1 -opacity 5 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${DWI}/mean_b0.nii.gz -olay ${QC}/mask_removed_vs_raw.nii.gz \
  -prefix ${QC}/qc_removed_on_b0 -func_range 1 -opacity 5 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
'

echo "==== V4.3 完成 ====" | tee -a "${LOG}"
echo "输出: ${DST_DWI}"
echo "QC:   ${DST_DWI}/mask_tighten_qc/"
cat "${DST_DWI}/metric_qc.txt"
