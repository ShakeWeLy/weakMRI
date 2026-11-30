#!/usr/bin/env bash
# V5：可选补跑 DWI（= V4.2：无 eddy + tight mask）；正式入口见 scripts_v4
# 依赖: AW 产物（scripts_v3/02_animal_warper.sh）
# SKIP_EDDY=0：打开 dwifslpreproc（接近旧 V4.1）；默认 SKIP_EDDY=1
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

ensure_v5_dirs

AW_DIR="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw"
if [ ! -d "${AW_DIR}" ]; then
  echo "ERROR: 缺少解剖配准: ${AW_DIR}" >&2
  echo "请先运行 scripts_v3/02_animal_warper.sh（或保证 anat_aw 已就绪）" >&2
  exit 1
fi

DWI_NII="data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.nii.gz"
DWI_BVEC="data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.bvec"
DWI_BVAL="data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.bval"
DWI_JSON="${PROJ}/data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.json"
if [ ! -f "${PROJ}/${DWI_NII}" ]; then
  echo "ERROR: 缺少 ${PROJ}/${DWI_NII}" >&2
  exit 1
fi

DWI_OUT="${OUT_HOST}/${SUBJ}/${SES}/dwi"
LOG="${DWI_OUT}/run.log"
mkdir -p "${DWI_OUT}"

SKIP_EDDY="${SKIP_EDDY:-1}"

{
  echo "== ${SUBJ} ${SES} scripts_v5 MRtrix3 DTI =="
  echo "时间: $(date)"
  echo "解剖参考: ${AW_DIR}"
  echo "输出: ${DWI_REL}"
  echo "SKIP_EDDY=${SKIP_EDDY}"
} | tee "${LOG}"

echo "[1/8] NIfTI -> MIF ..." | tee -a "${LOG}"
docker_mrtrix mrconvert "/opt/workspace/${DWI_NII}" "/opt/workspace/${DWI_REL}/dwi_raw.mif" \
  -fslgrad "/opt/workspace/${DWI_BVEC}" "/opt/workspace/${DWI_BVAL}" \
  -force -info 2>&1 | tee -a "${LOG}"

docker_mrtrix mrinfo "/opt/workspace/${DWI_REL}/dwi_raw.mif" -all \
  > "${DWI_OUT}/mrinfo_raw.txt"

echo "[2/10] dwidenoise ..." | tee -a "${LOG}"
docker_mrtrix dwidenoise "/opt/workspace/${DWI_REL}/dwi_raw.mif" \
  "/opt/workspace/${DWI_REL}/dwi_denoised.mif" \
  -noise "/opt/workspace/${DWI_REL}/dwi_noise.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[3/10] mrdegibbs ..." | tee -a "${LOG}"
docker_mrtrix mrdegibbs "/opt/workspace/${DWI_REL}/dwi_denoised.mif" \
  "/opt/workspace/${DWI_REL}/dwi_unring.mif" \
  -force 2>&1 | tee -a "${LOG}"

BIAS_IN="/opt/workspace/${DWI_REL}/dwi_preproc.mif"
if [ "${SKIP_EDDY}" = "1" ]; then
  echo "[4/10] skip eddy（bias ← mrdegibbs）..." | tee -a "${LOG}"
  BIAS_IN="/opt/workspace/${DWI_REL}/dwi_unring.mif"
else
  echo "[4/10] eddy（topup 可选）..." | tee -a "${LOG}"

  # 当前 DWI JSON 中 TotalReadoutTime=1153.27，
  # 明显不符合 BIDS 的秒单位及常规 EPI readout 范围。
  # 不直接将该值传给 eddy。
  # 优先检查 EffectiveEchoSpacing；
  # 若缺失，则结合 ReconMatrixPE / EchoTrainLength /
  # PixelBandwidth 等序列参数进行验证和估算。
  PE_DIR="${DWI_PE_DIR:-j}"
  READOUT_TIME="${DWI_READOUT_TIME:-0.03359375}"
  if [ -f "${DWI_JSON}" ]; then
    JSON_PE="$(tr -d '\r\n' < "${DWI_JSON}" | sed -n 's/.*"PhaseEncodingDirection"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
    JSON_TOTAL="$(tr -d '\r\n' < "${DWI_JSON}" | sed -n 's/.*"TotalReadoutTime"[[:space:]]*:[[:space:]]*\([0-9.eE+-]*\).*/\1/p')"
    JSON_ETL="$(tr -d '\r\n' < "${DWI_JSON}" | sed -n 's/.*"EchoTrainLength"[[:space:]]*:[[:space:]]*\([0-9.eE+-]*\).*/\1/p')"
    JSON_BW="$(tr -d '\r\n' < "${DWI_JSON}" | sed -n 's/.*"PixelBandwidth"[[:space:]]*:[[:space:]]*\([0-9.eE+-]*\).*/\1/p')"
    [ -n "${JSON_PE}" ] && PE_DIR="${JSON_PE}"
    if [ -n "${JSON_TOTAL}" ] && awk "BEGIN {exit !(${JSON_TOTAL} > 0 && ${JSON_TOTAL} < 1)}"; then
      READOUT_TIME="${JSON_TOTAL}"
    elif [ -n "${JSON_ETL}" ] && [ -n "${JSON_BW}" ]; then
      READOUT_TIME="$(awk -v etl="${JSON_ETL}" -v bw="${JSON_BW}" 'BEGIN {printf "%.9f", etl/bw}')"
    fi
  fi

  REVERSE_REL="${DWI_REVERSE_PE:-}"
  if [ -n "${REVERSE_REL}" ] && [ -f "${PROJ}/${REVERSE_REL}" ]; then
    docker_mrtrix mrconvert "/opt/workspace/${REVERSE_REL}" \
      "/opt/workspace/${DWI_REL}/reverse_pe_b0.mif" -force 2>&1 | tee -a "${LOG}"
    docker_mrtrix dwifslpreproc "/opt/workspace/${DWI_REL}/dwi_unring.mif" \
      "/opt/workspace/${DWI_REL}/dwi_preproc.mif" \
      -pe_dir "${PE_DIR}" -readout_time "${READOUT_TIME}" \
      -rpe_pair -se_epi "/opt/workspace/${DWI_REL}/reverse_pe_b0.mif" \
      -eddy_options "${DWI_EDDY_OPTIONS:- --repol}" \
      -nocleanup -force 2>&1 | tee -a "${LOG}"
    echo "校正模式: topup + eddy; reverse PE=${REVERSE_REL}" | tee -a "${LOG}"
  else
    docker_mrtrix dwifslpreproc "/opt/workspace/${DWI_REL}/dwi_unring.mif" \
      "/opt/workspace/${DWI_REL}/dwi_preproc.mif" \
      -pe_dir "${PE_DIR}" -readout_time "${READOUT_TIME}" \
      -rpe_none \
      -eddy_options "${DWI_EDDY_OPTIONS:- --repol}" \
      -nocleanup -force 2>&1 | tee -a "${LOG}"
    echo "校正模式: eddy only（未找到同协议反向相位 DWI，跳过 topup）" | tee -a "${LOG}"
  fi
  echo "eddy PE=${PE_DIR}, readout_time=${READOUT_TIME} s" | tee -a "${LOG}"
fi

echo "[5/10] dwibiascorrect ants ..." | tee -a "${LOG}"
docker_mrtrix dwibiascorrect ants "${BIAS_IN}" \
  "/opt/workspace/${DWI_REL}/dwi_bias.mif" \
  -bias "/opt/workspace/${DWI_REL}/bias_field.mif" \
  -force 2>&1 | tee -a "${LOG}"
echo "[6/10] dwi2mask + mean b0 + tighten mask ..." | tee -a "${LOG}"
docker_mrtrix dwi2mask "/opt/workspace/${DWI_REL}/dwi_bias.mif" \
  "/opt/workspace/${DWI_REL}/dwi_mask_raw.mif" \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix dwiextract "/opt/workspace/${DWI_REL}/dwi_bias.mif" \
  "/opt/workspace/${DWI_REL}/b0s.mif" -bzero -force
docker_mrtrix mrmath "/opt/workspace/${DWI_REL}/b0s.mif" mean \
  "/opt/workspace/${DWI_REL}/mean_b0.mif" -axis 3 -force

# dwi2mask 常把颌/颈等低 b0 非脑区连进同一连通域；用 b0 阈值 + 开运算切断后再取最大连通域。
# MASK_THR_FRAC：相对 mask 内 b0 中位数的阈值比例；MASK_OPEN_NPASS：erode/dilate 次数（开运算）。
MASK_THR_FRAC="${MASK_THR_FRAC:-0.50}"
MASK_OPEN_NPASS="${MASK_OPEN_NPASS:-3}"
B0_MED="$(docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/mean_b0.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask_raw.mif" -output median | tr -d '\r')"
MASK_THR="$(awk -v m="${B0_MED}" -v f="${MASK_THR_FRAC}" 'BEGIN { printf "%.8f", m*f }')"
echo "mask tighten: b0_median=${B0_MED} thr=${MASK_THR} (frac=${MASK_THR_FRAC}) open_npass=${MASK_OPEN_NPASS}" \
  | tee -a "${LOG}"
docker_mrtrix mrcalc "/opt/workspace/${DWI_REL}/mean_b0.mif" "${MASK_THR}" -gt \
  "/opt/workspace/${DWI_REL}/dwi_mask_raw.mif" -mult \
  "/opt/workspace/${DWI_REL}/dwi_mask_b0thr.mif" -force
# MRtrix 3.0.8 无 open/close：开运算=erode→dilate；闭运算=dilate→erode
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
  echo -n "mask_raw_voxels="; docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dwi_mask_raw.mif" \
    -mask "/opt/workspace/${DWI_REL}/dwi_mask_raw.mif" -output count
  echo -n "mask_tight_voxels="; docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dwi_mask_tight.mif" \
    -mask "/opt/workspace/${DWI_REL}/dwi_mask_tight.mif" -output count
} | tee -a "${LOG}"

echo "[7/10] dwi2tensor + tensor2metric ..." | tee -a "${LOG}"
docker_mrtrix dwi2tensor "/opt/workspace/${DWI_REL}/dwi_bias.mif" \
  "/opt/workspace/${DWI_REL}/dti_tensor.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tensor2metric "/opt/workspace/${DWI_REL}/dti_tensor.mif" \
  -fa "/opt/workspace/${DWI_REL}/dti_fa.mif" \
  -adc "/opt/workspace/${DWI_REL}/dti_md.mif" \
  -ad "/opt/workspace/${DWI_REL}/dti_ad.mif" \
  -rd "/opt/workspace/${DWI_REL}/dti_rd.mif" \
  -vector "/opt/workspace/${DWI_REL}/dti_vec.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[8/10] MSMT-CSD ..." | tee -a "${LOG}"
docker_mrtrix dwi2response dhollander "/opt/workspace/${DWI_REL}/dwi_bias.mif" \
  "/opt/workspace/${DWI_REL}/response_wm.txt" \
  "/opt/workspace/${DWI_REL}/response_gm.txt" \
  "/opt/workspace/${DWI_REL}/response_csf.txt" \
  -voxels "/opt/workspace/${DWI_REL}/response_voxels.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix dwi2fod msmt_csd "/opt/workspace/${DWI_REL}/dwi_bias.mif" \
  "/opt/workspace/${DWI_REL}/response_wm.txt" "/opt/workspace/${DWI_REL}/fod_wm.mif" \
  "/opt/workspace/${DWI_REL}/response_gm.txt" "/opt/workspace/${DWI_REL}/fod_gm.mif" \
  "/opt/workspace/${DWI_REL}/response_csf.txt" "/opt/workspace/${DWI_REL}/fod_csf.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix mtnormalise \
  "/opt/workspace/${DWI_REL}/fod_wm.mif" "/opt/workspace/${DWI_REL}/fod_wm_norm.mif" \
  "/opt/workspace/${DWI_REL}/fod_gm.mif" "/opt/workspace/${DWI_REL}/fod_gm_norm.mif" \
  "/opt/workspace/${DWI_REL}/fod_csf.mif" "/opt/workspace/${DWI_REL}/fod_csf_norm.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[9/10] 导出 NIfTI + 统计 ..." | tee -a "${LOG}"
for f in dti_fa dti_md dti_ad dti_rd dwi_mask dwi_mask_raw dwi_mask_tight mean_b0 dwi_noise; do
  if [ -f "${DWI_OUT}/${f}.mif" ]; then
    docker_mrtrix mrconvert "/opt/workspace/${DWI_REL}/${f}.mif" \
      "/opt/workspace/${DWI_REL}/${f}.nii.gz" -force
  fi
done

docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dti_fa.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" \
  > "${DWI_OUT}/stats_fa.txt"
docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dti_md.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" \
  > "${DWI_OUT}/stats_md.txt"
docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dti_ad.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" \
  > "${DWI_OUT}/stats_ad.txt"
docker_mrtrix mrstats "/opt/workspace/${DWI_REL}/dti_rd.mif" \
  -mask "/opt/workspace/${DWI_REL}/dwi_mask.mif" \
  > "${DWI_OUT}/stats_rd.txt"

FA_QC="$(awk 'NR==2 {printf "FA min=%s max=%s", $7, $8}' "${DWI_OUT}/stats_fa.txt")"
MD_QC="$(awk 'NR==2 {printf "MD min=%s max=%s", $7, $8}' "${DWI_OUT}/stats_md.txt")"
{
  echo "${FA_QC}"
  echo "${MD_QC}"
  if awk 'NR==2 && ($7 < 0 || $8 > 1)' "${DWI_OUT}/stats_fa.txt"; then
    echo "WARNING: FA 范围超出理论值 [0,1]"
  else
    echo "FA 范围检查: OK"
  fi
  if awk 'NR==2 && ($7 < 0)' "${DWI_OUT}/stats_md.txt"; then
    echo "WARNING: MD 存在负值"
  else
    echo "MD 范围检查: OK"
  fi
} | tee "${DWI_OUT}/metric_qc.txt" | tee -a "${LOG}"

{
  echo
  echo "==== DTI V5完成 $(date) ===="
  echo "FA 统计:"
  cat "${DWI_OUT}/stats_fa.txt"
  echo "MD 统计:"
  cat "${DWI_OUT}/stats_md.txt"
} | tee -a "${LOG}"

echo "下一步: bash scripts_v5/06_dwi_qc_aw.sh"
echo "       bash scripts_v5/07_tractography.sh"
