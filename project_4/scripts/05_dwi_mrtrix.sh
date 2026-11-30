#!/usr/bin/env bash
# 05：MRtrix3 DWI 预处理（= project_2/scripts_v5 / V4.2：默认无 eddy + tight mask）
# 依赖: 00（nifti dwi）、01（AW 目录存在即可）
# 输出: E:/MRI/project_4/<tag>/dwi/
#
#   SES=ses-pre bash project_4/scripts/05_dwi_mrtrix.sh
#   SKIP_EDDY=0 SES=ses-pre bash ...   # 打开 eddy
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
mkdir_out
ensure_atlas

DWI_NII="${NIFTI_DIR}/${SUBJ}_${SES}_dwi.nii.gz"
DWI_BVEC="${NIFTI_DIR}/${SUBJ}_${SES}_dwi.bvec"
DWI_BVAL="${NIFTI_DIR}/${SUBJ}_${SES}_dwi.bval"
AW_BASH="${ANAT_DIR}/${SUBJ}_aw"
LOG="${LOG_DIR}/05_dwi_mrtrix_$(date +%Y%m%d_%H%M%S).log"

if [ ! -d "${AW_BASH}" ]; then
  echo "ERROR: 缺少 AW: ${AW_BASH}（先跑 01）" >&2
  exit 1
fi
for f in "${DWI_NII}" "${DWI_BVEC}" "${DWI_BVAL}"; do
  if [ ! -f "${f}" ]; then
    echo "ERROR: 缺少 ${f}（先跑 00）" >&2
    exit 1
  fi
done

if [ "${FORCE}" != "1" ] && [ -f "${DWI_DIR}/fod_wm_norm.mif" ] && [ -f "${DWI_DIR}/dti_fa.nii.gz" ]; then
  echo "[跳过] DWI 已有结果: ${DWI_DIR}" | tee -a "${LOG}"
  exit 0
fi

mkdir -p "${DWI_DIR}"

{
  echo "==== 05 MRtrix DWI ${SUBJ} ${SES} ===="
  echo "输入: ${DWI_NII}"
  echo "输出: ${OUT_HOST}/dwi/"
  echo "SKIP_EDDY=${SKIP_EDDY}"
} | tee "${LOG}"

echo "[1/9] NIfTI -> MIF ..." | tee -a "${LOG}"
docker_mrtrix mrconvert "/opt/out/nifti/${SUBJ}_${SES}_dwi.nii.gz" "/opt/out/dwi/dwi_raw.mif" \
  -fslgrad "/opt/out/nifti/${SUBJ}_${SES}_dwi.bvec" "/opt/out/nifti/${SUBJ}_${SES}_dwi.bval" \
  -force -info 2>&1 | tee -a "${LOG}"

docker_mrtrix mrinfo "/opt/out/dwi/dwi_raw.mif" -all > "${DWI_DIR}/mrinfo_raw.txt"

echo "[2/9] dwidenoise ..." | tee -a "${LOG}"
docker_mrtrix dwidenoise "/opt/out/dwi/dwi_raw.mif" \
  "/opt/out/dwi/dwi_denoised.mif" \
  -noise "/opt/out/dwi/dwi_noise.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[3/9] mrdegibbs ..." | tee -a "${LOG}"
docker_mrtrix mrdegibbs "/opt/out/dwi/dwi_denoised.mif" \
  "/opt/out/dwi/dwi_unring.mif" \
  -force 2>&1 | tee -a "${LOG}"

BIAS_IN="/opt/out/dwi/dwi_unring.mif"
if [ "${SKIP_EDDY}" = "1" ]; then
  echo "[4/9] skip eddy（bias ← mrdegibbs）..." | tee -a "${LOG}"
else
  echo "[4/9] eddy（rpe_none）..." | tee -a "${LOG}"
  PE_DIR="${DWI_PE_DIR:-j}"
  READOUT_TIME="${DWI_READOUT_TIME:-0.03359375}"
  docker_mrtrix dwifslpreproc "/opt/out/dwi/dwi_unring.mif" \
    "/opt/out/dwi/dwi_preproc.mif" \
    -pe_dir "${PE_DIR}" -readout_time "${READOUT_TIME}" \
    -rpe_none \
    -eddy_options "${DWI_EDDY_OPTIONS:- --repol}" \
    -nocleanup -force 2>&1 | tee -a "${LOG}"
  BIAS_IN="/opt/out/dwi/dwi_preproc.mif"
fi

echo "[5/9] dwibiascorrect ants ..." | tee -a "${LOG}"
docker_mrtrix dwibiascorrect ants "${BIAS_IN}" \
  "/opt/out/dwi/dwi_bias.mif" \
  -bias "/opt/out/dwi/bias_field.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[6/9] dwi2mask + mean b0 + tighten mask ..." | tee -a "${LOG}"
docker_mrtrix dwi2mask "/opt/out/dwi/dwi_bias.mif" \
  "/opt/out/dwi/dwi_mask_raw.mif" -force 2>&1 | tee -a "${LOG}"

docker_mrtrix dwiextract "/opt/out/dwi/dwi_bias.mif" \
  "/opt/out/dwi/b0s.mif" -bzero -force
docker_mrtrix mrmath "/opt/out/dwi/b0s.mif" mean \
  "/opt/out/dwi/mean_b0.mif" -axis 3 -force

B0_MED="$(docker_mrtrix mrstats "/opt/out/dwi/mean_b0.mif" \
  -mask "/opt/out/dwi/dwi_mask_raw.mif" -output median | tr -d '\r')"
MASK_THR="$(awk -v m="${B0_MED}" -v f="${MASK_THR_FRAC}" 'BEGIN { printf "%.8f", m*f }')"
echo "mask tighten: b0_median=${B0_MED} thr=${MASK_THR} (frac=${MASK_THR_FRAC}) open_npass=${MASK_OPEN_NPASS}" \
  | tee -a "${LOG}"

docker_mrtrix mrcalc "/opt/out/dwi/mean_b0.mif" "${MASK_THR}" -gt \
  "/opt/out/dwi/dwi_mask_raw.mif" -mult \
  "/opt/out/dwi/dwi_mask_b0thr.mif" -force
docker_mrtrix maskfilter "/opt/out/dwi/dwi_mask_b0thr.mif" erode \
  "/opt/out/dwi/dwi_mask_erode.mif" -npass "${MASK_OPEN_NPASS}" -force
docker_mrtrix maskfilter "/opt/out/dwi/dwi_mask_erode.mif" dilate \
  "/opt/out/dwi/dwi_mask_open.mif" -npass "${MASK_OPEN_NPASS}" -force
docker_mrtrix maskfilter "/opt/out/dwi/dwi_mask_open.mif" connect \
  "/opt/out/dwi/dwi_mask_cc.mif" -largest -force
docker_mrtrix maskfilter "/opt/out/dwi/dwi_mask_cc.mif" dilate \
  "/opt/out/dwi/dwi_mask_dil.mif" -npass 2 -force
docker_mrtrix maskfilter "/opt/out/dwi/dwi_mask_dil.mif" erode \
  "/opt/out/dwi/dwi_mask_tight.mif" -npass 2 -force
docker_mrtrix mrconvert "/opt/out/dwi/dwi_mask_tight.mif" \
  "/opt/out/dwi/dwi_mask.mif" -datatype bit -force

{
  echo -n "mask_raw_voxels="; docker_mrtrix mrstats "/opt/out/dwi/dwi_mask_raw.mif" \
    -mask "/opt/out/dwi/dwi_mask_raw.mif" -output count
  echo -n "mask_tight_voxels="; docker_mrtrix mrstats "/opt/out/dwi/dwi_mask_tight.mif" \
    -mask "/opt/out/dwi/dwi_mask_tight.mif" -output count
} | tee -a "${LOG}"

echo "[7/9] dwi2tensor + tensor2metric ..." | tee -a "${LOG}"
docker_mrtrix dwi2tensor "/opt/out/dwi/dwi_bias.mif" \
  "/opt/out/dwi/dti_tensor.mif" \
  -mask "/opt/out/dwi/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tensor2metric "/opt/out/dwi/dti_tensor.mif" \
  -fa "/opt/out/dwi/dti_fa.mif" \
  -adc "/opt/out/dwi/dti_md.mif" \
  -ad "/opt/out/dwi/dti_ad.mif" \
  -rd "/opt/out/dwi/dti_rd.mif" \
  -vector "/opt/out/dwi/dti_vec.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[8/9] MSMT-CSD ..." | tee -a "${LOG}"
docker_mrtrix dwi2response dhollander "/opt/out/dwi/dwi_bias.mif" \
  "/opt/out/dwi/response_wm.txt" \
  "/opt/out/dwi/response_gm.txt" \
  "/opt/out/dwi/response_csf.txt" \
  -voxels "/opt/out/dwi/response_voxels.mif" \
  -mask "/opt/out/dwi/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix dwi2fod msmt_csd "/opt/out/dwi/dwi_bias.mif" \
  "/opt/out/dwi/response_wm.txt" "/opt/out/dwi/fod_wm.mif" \
  "/opt/out/dwi/response_gm.txt" "/opt/out/dwi/fod_gm.mif" \
  "/opt/out/dwi/response_csf.txt" "/opt/out/dwi/fod_csf.mif" \
  -mask "/opt/out/dwi/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix mtnormalise \
  "/opt/out/dwi/fod_wm.mif" "/opt/out/dwi/fod_wm_norm.mif" \
  "/opt/out/dwi/fod_gm.mif" "/opt/out/dwi/fod_gm_norm.mif" \
  "/opt/out/dwi/fod_csf.mif" "/opt/out/dwi/fod_csf_norm.mif" \
  -mask "/opt/out/dwi/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[9/9] 导出 NIfTI + 统计 ..." | tee -a "${LOG}"
for f in dti_fa dti_md dti_ad dti_rd dwi_mask dwi_mask_raw dwi_mask_tight mean_b0 dwi_noise; do
  if [ -f "${DWI_DIR}/${f}.mif" ]; then
    docker_mrtrix mrconvert "/opt/out/dwi/${f}.mif" \
      "/opt/out/dwi/${f}.nii.gz" -force
  fi
done

docker_mrtrix mrstats "/opt/out/dwi/dti_fa.mif" -mask "/opt/out/dwi/dwi_mask.mif" \
  > "${DWI_DIR}/stats_fa.txt"
docker_mrtrix mrstats "/opt/out/dwi/dti_md.mif" -mask "/opt/out/dwi/dwi_mask.mif" \
  > "${DWI_DIR}/stats_md.txt"
docker_mrtrix mrstats "/opt/out/dwi/dti_ad.mif" -mask "/opt/out/dwi/dwi_mask.mif" \
  > "${DWI_DIR}/stats_ad.txt"
docker_mrtrix mrstats "/opt/out/dwi/dti_rd.mif" -mask "/opt/out/dwi/dwi_mask.mif" \
  > "${DWI_DIR}/stats_rd.txt"

if [ "${CLEAN_DWI_INTERMEDIATE}" = "1" ]; then
  echo "[清理] 删除可再生成的中间 mif ..." | tee -a "${LOG}"
  rm -f "${DWI_DIR}/dwi_raw.mif" \
        "${DWI_DIR}/dwi_denoised.mif" \
        "${DWI_DIR}/dwi_unring.mif" \
        "${DWI_DIR}/dwi_preproc.mif" \
        "${DWI_DIR}/dwi_noise.mif" \
        "${DWI_DIR}/dwi_noise.nii.gz" \
        "${DWI_DIR}/b0s.mif" \
        "${DWI_DIR}/fod_wm.mif" \
        "${DWI_DIR}/fod_gm.mif" \
        "${DWI_DIR}/fod_csf.mif" \
        "${DWI_DIR}/dti_tensor.mif" \
        "${DWI_DIR}/dti_vec.mif" \
        "${DWI_DIR}/bias_field.mif" \
        "${DWI_DIR}/response_voxels.mif" \
        "${DWI_DIR}/dwi_mask_b0thr.mif" \
        "${DWI_DIR}/dwi_mask_erode.mif" \
        "${DWI_DIR}/dwi_mask_open.mif" \
        "${DWI_DIR}/dwi_mask_cc.mif" \
        "${DWI_DIR}/dwi_mask_dil.mif"
fi

{
  echo "==== 05 DWI 完成 $(date) ===="
  echo "FA:"; cat "${DWI_DIR}/stats_fa.txt"
  echo "MD:"; cat "${DWI_DIR}/stats_md.txt"
  echo "下一步: SES=${SES} bash project_4/scripts/06_dwi_qc_aw.sh"
} | tee -a "${LOG}"
