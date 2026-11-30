#!/usr/bin/env bash
# 复现版 MRtrix3 DTI：基于 rigid+cm 解剖配准后的被试，输出到新目录
# 本数据无 DWI 反向相位图，跳过 topup/eddy；做 denoise → degibbs → bias → tensor/CSD
# 依赖解剖：derivatives/anat_aw_rigid_cm_repro（本脚本本身处理 DWI；图谱 ROI 质检见 08）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MSYS_NO_PATHCONV=1

IMAGE="mrtrix3/mrtrix3:latest"
SUBJ="sub-1908021"
SES="ses-01"
OUT_REL="derivatives/dwi_repro"
OUT_HOST="${PROJ}/${OUT_REL}"
AW_DIR="${PROJ}/derivatives/anat_aw_rigid_cm_repro/${SUBJ}_aw"
mkdir -p "${OUT_HOST}" "${PROJ}/logs"

if [ ! -d "${AW_DIR}" ]; then
  echo "ERROR: 缺少复现解剖配准结果: ${AW_DIR}" >&2
  echo "请先运行 scripts/05_animal_warper_rigid_cm_repro.sh" >&2
  exit 1
fi

DWI_NII="data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.nii.gz"
DWI_BVEC="data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.bvec"
DWI_BVAL="data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.bval"

LOG="${OUT_HOST}/run.log"

run_mr() {
  docker run --rm \
    -v "${PROJ}:/opt/workspace" \
    -w /opt/workspace \
    "${IMAGE}" \
    "$@"
}

{
  echo "== project_1 MRtrix3 DTI 复现（dwi_repro）=="
  echo "时间: $(date)"
  echo "镜像: ${IMAGE}"
  echo "解剖参考: ${AW_DIR}"
  echo "输出: ${OUT_REL}"
  echo
} | tee "${LOG}"

echo "[1/8] NIfTI -> MIF ..." | tee -a "${LOG}"
run_mr mrconvert "/opt/workspace/${DWI_NII}" "/opt/workspace/${OUT_REL}/dwi_raw.mif" \
  -fslgrad "/opt/workspace/${DWI_BVEC}" "/opt/workspace/${DWI_BVAL}" \
  -force -info 2>&1 | tee -a "${LOG}"

run_mr mrinfo "/opt/workspace/${OUT_REL}/dwi_raw.mif" -all \
  > "${OUT_HOST}/mrinfo_raw.txt"

echo "[2/8] dwidenoise ..." | tee -a "${LOG}"
run_mr dwidenoise "/opt/workspace/${OUT_REL}/dwi_raw.mif" \
  "/opt/workspace/${OUT_REL}/dwi_denoised.mif" \
  -noise "/opt/workspace/${OUT_REL}/dwi_noise.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[3/8] mrdegibbs ..." | tee -a "${LOG}"
run_mr mrdegibbs "/opt/workspace/${OUT_REL}/dwi_denoised.mif" \
  "/opt/workspace/${OUT_REL}/dwi_unring.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[4/8] dwibiascorrect ants ..." | tee -a "${LOG}"
run_mr dwibiascorrect ants "/opt/workspace/${OUT_REL}/dwi_unring.mif" \
  "/opt/workspace/${OUT_REL}/dwi_bias.mif" \
  -bias "/opt/workspace/${OUT_REL}/bias_field.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[5/8] dwi2mask + mean b0 ..." | tee -a "${LOG}"
run_mr dwi2mask "/opt/workspace/${OUT_REL}/dwi_bias.mif" \
  "/opt/workspace/${OUT_REL}/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

run_mr dwiextract "/opt/workspace/${OUT_REL}/dwi_bias.mif" \
  "/opt/workspace/${OUT_REL}/b0s.mif" -bzero -force
run_mr mrmath "/opt/workspace/${OUT_REL}/b0s.mif" mean \
  "/opt/workspace/${OUT_REL}/mean_b0.mif" -axis 3 -force

echo "[6/8] dwi2tensor + tensor2metric ..." | tee -a "${LOG}"
run_mr dwi2tensor "/opt/workspace/${OUT_REL}/dwi_bias.mif" \
  "/opt/workspace/${OUT_REL}/dti_tensor.mif" \
  -mask "/opt/workspace/${OUT_REL}/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

run_mr tensor2metric "/opt/workspace/${OUT_REL}/dti_tensor.mif" \
  -fa "/opt/workspace/${OUT_REL}/dti_fa.mif" \
  -adc "/opt/workspace/${OUT_REL}/dti_md.mif" \
  -ad "/opt/workspace/${OUT_REL}/dti_ad.mif" \
  -rd "/opt/workspace/${OUT_REL}/dti_rd.mif" \
  -vector "/opt/workspace/${OUT_REL}/dti_vec.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[7/8] MSMT-CSD（多壳：b≈0/1500/3000）..." | tee -a "${LOG}"
run_mr dwi2response dhollander "/opt/workspace/${OUT_REL}/dwi_bias.mif" \
  "/opt/workspace/${OUT_REL}/response_wm.txt" \
  "/opt/workspace/${OUT_REL}/response_gm.txt" \
  "/opt/workspace/${OUT_REL}/response_csf.txt" \
  -voxels "/opt/workspace/${OUT_REL}/response_voxels.mif" \
  -mask "/opt/workspace/${OUT_REL}/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

run_mr dwi2fod msmt_csd "/opt/workspace/${OUT_REL}/dwi_bias.mif" \
  "/opt/workspace/${OUT_REL}/response_wm.txt" "/opt/workspace/${OUT_REL}/fod_wm.mif" \
  "/opt/workspace/${OUT_REL}/response_gm.txt" "/opt/workspace/${OUT_REL}/fod_gm.mif" \
  "/opt/workspace/${OUT_REL}/response_csf.txt" "/opt/workspace/${OUT_REL}/fod_csf.mif" \
  -mask "/opt/workspace/${OUT_REL}/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

run_mr mtnormalise \
  "/opt/workspace/${OUT_REL}/fod_wm.mif" "/opt/workspace/${OUT_REL}/fod_wm_norm.mif" \
  "/opt/workspace/${OUT_REL}/fod_gm.mif" "/opt/workspace/${OUT_REL}/fod_gm_norm.mif" \
  "/opt/workspace/${OUT_REL}/fod_csf.mif" "/opt/workspace/${OUT_REL}/fod_csf_norm.mif" \
  -mask "/opt/workspace/${OUT_REL}/dwi_mask.mif" \
  -force 2>&1 | tee -a "${LOG}"

echo "[8/8] 导出 NIfTI + 全脑统计 ..." | tee -a "${LOG}"
for f in dti_fa dti_md dti_ad dti_rd dwi_mask mean_b0 dwi_noise; do
  if [ -f "${OUT_HOST}/${f}.mif" ]; then
    run_mr mrconvert "/opt/workspace/${OUT_REL}/${f}.mif" \
      "/opt/workspace/${OUT_REL}/${f}.nii.gz" -force
  fi
done

run_mr mrstats "/opt/workspace/${OUT_REL}/dti_fa.mif" \
  -mask "/opt/workspace/${OUT_REL}/dwi_mask.mif" \
  > "${OUT_HOST}/stats_fa.txt"
run_mr mrstats "/opt/workspace/${OUT_REL}/dti_md.mif" \
  -mask "/opt/workspace/${OUT_REL}/dwi_mask.mif" \
  > "${OUT_HOST}/stats_md.txt"
run_mr mrstats "/opt/workspace/${OUT_REL}/dwi_noise.mif" \
  -mask "/opt/workspace/${OUT_REL}/dwi_mask.mif" \
  > "${OUT_HOST}/stats_noise.txt"
run_mr mrstats "/opt/workspace/${OUT_REL}/mean_b0.mif" \
  -mask "/opt/workspace/${OUT_REL}/dwi_mask.mif" \
  > "${OUT_HOST}/stats_b0.txt"

{
  echo
  echo "==== DTI 复现完成 $(date) ===="
  echo "FA 统计:"
  cat "${OUT_HOST}/stats_fa.txt"
  echo "MD 统计:"
  cat "${OUT_HOST}/stats_md.txt"
  echo "noise 统计:"
  cat "${OUT_HOST}/stats_noise.txt"
  echo "mean b0 统计:"
  cat "${OUT_HOST}/stats_b0.txt"
} | tee -a "${LOG}"

ls -lh "${OUT_HOST}" | tee -a "${LOG}"
echo "下一步: bash scripts/07_tractography_repro.sh && bash scripts/08_dwi_qc_aw_repro.sh"
