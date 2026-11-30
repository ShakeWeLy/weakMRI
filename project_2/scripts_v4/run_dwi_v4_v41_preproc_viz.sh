#!/usr/bin/env bash
# 对比重跑（仅预处理到 tensor/FA，不做追踪/连接组）：
#   A) V4.1：eddy + 原始 dwi2mask（不 tight）→ e:/MRI/project_2_V4.1
#   B) V4 原始：无 eddy、无 tight → e:/MRI/project_2_v4
# 然后 @chauffeur_afni 可视化 mask on b0 / FA
#
#   SUBJ=sub-16093 SES=ses-01 bash scripts_v4/run_dwi_v4_v41_preproc_viz.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

SUBJ="${SUBJ:-sub-16093}"
SES="${SES:-ses-01}"
export MSYS_NO_PATHCONV=1 SUBJ SES

DWI_NII="data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.nii.gz"
DWI_BVEC="data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.bvec"
DWI_BVAL="data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.bval"
DWI_JSON="${PROJ}/data/${SUBJ}/${SES}/dwi/${SUBJ}_${SES}_acq-DTI100_dwi.json"

PE_DIR="${V41_DWI_PE_DIR:-j}"
READOUT_TIME="${V41_DWI_READOUT_TIME:-0.03359375}"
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

run_preproc() {
  local tag="$1"   # v41 | v4
  local out_host="$2"
  local out_root="$3"
  local do_eddy="$4"  # 1|0

  local dwi_rel="${out_root}/${SUBJ}/${SES}/dwi"
  local dwi_out="${out_host}/${SUBJ}/${SES}/dwi"
  local aw_dir="${out_host}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw"
  local log="${dwi_out}/run_preproc_${tag}_$(date +%Y%m%d_%H%M%S).log"

  mkdir -p "${dwi_out}"
  if [ ! -d "${aw_dir}" ]; then
    echo "ERROR: 缺少 AW: ${aw_dir}" >&2
    exit 1
  fi

  # 临时覆盖 docker_mrtrix 挂载目标
  OUT_HOST="${out_host}"
  OUT_ROOT="${out_root}"
  DWI_REL="${dwi_rel}"
  export OUT_HOST OUT_ROOT DWI_REL

  {
    echo "==== ${tag} preproc ${SUBJ} ${SES} ===="
    echo "OUT=${dwi_out}"
    echo "eddy=${do_eddy}  tight_mask=0"
    echo "PE=${PE_DIR} readout=${READOUT_TIME}"
  } | tee "${log}"

  echo "[1] mrconvert" | tee -a "${log}"
  docker_mrtrix mrconvert "/opt/workspace/${DWI_NII}" "/opt/workspace/${dwi_rel}/dwi_raw.mif" \
    -fslgrad "/opt/workspace/${DWI_BVEC}" "/opt/workspace/${DWI_BVAL}" -force 2>&1 | tee -a "${log}"

  echo "[2] dwidenoise" | tee -a "${log}"
  docker_mrtrix dwidenoise "/opt/workspace/${dwi_rel}/dwi_raw.mif" \
    "/opt/workspace/${dwi_rel}/dwi_denoised.mif" \
    -noise "/opt/workspace/${dwi_rel}/dwi_noise.mif" -force 2>&1 | tee -a "${log}"

  echo "[3] mrdegibbs" | tee -a "${log}"
  docker_mrtrix mrdegibbs "/opt/workspace/${dwi_rel}/dwi_denoised.mif" \
    "/opt/workspace/${dwi_rel}/dwi_unring.mif" -force 2>&1 | tee -a "${log}"

  if [ "${do_eddy}" = "1" ]; then
    echo "[4] dwifslpreproc eddy only" | tee -a "${log}"
    docker_mrtrix dwifslpreproc "/opt/workspace/${dwi_rel}/dwi_unring.mif" \
      "/opt/workspace/${dwi_rel}/dwi_preproc.mif" \
      -pe_dir "${PE_DIR}" -readout_time "${READOUT_TIME}" \
      -rpe_none \
      -eddy_options "${V41_EDDY_OPTIONS:- --repol --cnr_maps}" \
      -nocleanup -force 2>&1 | tee -a "${log}"
    BIAS_IN="/opt/workspace/${dwi_rel}/dwi_preproc.mif"
  else
    echo "[4] skip eddy（原始 V4）" | tee -a "${log}"
    BIAS_IN="/opt/workspace/${dwi_rel}/dwi_unring.mif"
  fi

  echo "[5] dwibiascorrect ants" | tee -a "${log}"
  docker_mrtrix dwibiascorrect ants "${BIAS_IN}" \
    "/opt/workspace/${dwi_rel}/dwi_bias.mif" \
    -bias "/opt/workspace/${dwi_rel}/bias_field.mif" -force 2>&1 | tee -a "${log}"

  echo "[6] dwi2mask（原始，不 tight）+ mean b0" | tee -a "${log}"
  docker_mrtrix dwi2mask "/opt/workspace/${dwi_rel}/dwi_bias.mif" \
    "/opt/workspace/${dwi_rel}/dwi_mask.mif" -force 2>&1 | tee -a "${log}"
  # 同步留一份 raw 命名，便于和 V4.2 tight 对比
  docker_mrtrix mrconvert "/opt/workspace/${dwi_rel}/dwi_mask.mif" \
    "/opt/workspace/${dwi_rel}/dwi_mask_raw.mif" -force
  docker_mrtrix dwiextract "/opt/workspace/${dwi_rel}/dwi_bias.mif" \
    "/opt/workspace/${dwi_rel}/b0s.mif" -bzero -force
  docker_mrtrix mrmath "/opt/workspace/${dwi_rel}/b0s.mif" mean \
    "/opt/workspace/${dwi_rel}/mean_b0.mif" -axis 3 -force

  echo "[7] dwi2tensor + metrics" | tee -a "${log}"
  docker_mrtrix dwi2tensor "/opt/workspace/${dwi_rel}/dwi_bias.mif" \
    "/opt/workspace/${dwi_rel}/dti_tensor.mif" \
    -mask "/opt/workspace/${dwi_rel}/dwi_mask.mif" -force 2>&1 | tee -a "${log}"
  docker_mrtrix tensor2metric "/opt/workspace/${dwi_rel}/dti_tensor.mif" \
    -fa "/opt/workspace/${dwi_rel}/dti_fa.mif" \
    -adc "/opt/workspace/${dwi_rel}/dti_md.mif" \
    -ad "/opt/workspace/${dwi_rel}/dti_ad.mif" \
    -rd "/opt/workspace/${dwi_rel}/dti_rd.mif" \
    -vector "/opt/workspace/${dwi_rel}/dti_vec.mif" -force 2>&1 | tee -a "${log}"

  echo "[8] 导出 nii + stats" | tee -a "${log}"
  for f in dti_fa dti_md dwi_mask mean_b0 dwi_noise; do
    docker_mrtrix mrconvert "/opt/workspace/${dwi_rel}/${f}.mif" \
      "/opt/workspace/${dwi_rel}/${f}.nii.gz" -force
  done
  docker_mrtrix mrstats "/opt/workspace/${dwi_rel}/dti_fa.mif" \
    -mask "/opt/workspace/${dwi_rel}/dwi_mask.mif" > "${dwi_out}/stats_fa.txt"
  docker_mrtrix mrstats "/opt/workspace/${dwi_rel}/dti_md.mif" \
    -mask "/opt/workspace/${dwi_rel}/dwi_mask.mif" > "${dwi_out}/stats_md.txt"
  {
    echo "tag=${tag}"
    echo "eddy=${do_eddy}"
    echo "tight_mask=0"
    echo -n "mask_voxels="
    docker_mrtrix mrstats "/opt/workspace/${dwi_rel}/dwi_mask.mif" \
      -mask "/opt/workspace/${dwi_rel}/dwi_mask.mif" -output count
    echo -n "FA "
    awk 'NR==2 {printf "min=%s max=%s mean=%s\n",$7,$8,$4}' "${dwi_out}/stats_fa.txt"
    echo -n "MD "
    awk 'NR==2 {printf "min=%s max=%s mean=%s\n",$7,$8,$4}' "${dwi_out}/stats_md.txt"
  } | tee "${dwi_out}/VERSION_${tag}_preproc.txt" | tee -a "${log}"

  echo "==== ${tag} preproc 完成 ====" | tee -a "${log}"
}

viz_one() {
  local tag="$1"
  local out_host="$2"
  local out_root="$3"
  local dwi_rel="${out_root}/${SUBJ}/${SES}/dwi"
  local dwi_out="${out_host}/${SUBJ}/${SES}/dwi"
  local qc="${dwi_out}/preproc_qc"
  mkdir -p "${qc}"

  OUT_HOST="${out_host}"
  OUT_ROOT="${out_root}"
  export OUT_HOST OUT_ROOT

  echo "==== QC ${tag} ===="
  docker_afni \
    -e DWI_REL="${dwi_rel}" \
    -w /opt/workspace \
    afni/afni_make_build \
    bash -lc '
set -euo pipefail
DWI=/opt/workspace/${DWI_REL}
QC=${DWI}/preproc_qc
mkdir -p ${QC}
@chauffeur_afni -ulay ${DWI}/mean_b0.nii.gz -olay ${DWI}/dwi_mask.nii.gz \
  -prefix ${QC}/qc_mask_on_b0 \
  -func_range 1 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${DWI}/mean_b0.nii.gz -olay ${DWI}/dti_fa.nii.gz \
  -prefix ${QC}/qc_fa_on_b0 \
  -func_range 0.6 -cbar hot_col -opacity 6 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
@chauffeur_afni -ulay ${DWI}/mean_b0.nii.gz \
  -prefix ${QC}/qc_b0_alone \
  -opacity 9 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
ls ${QC}/qc_*.png
'
  echo "QC → ${qc}/"
}

# -------- 主流程 --------
echo "1/2 V4.1：eddy + 原始 mask → ${V41_OUT_HOST}"
run_preproc "v41" "${V41_OUT_HOST}" "${V41_OUT_ROOT}" 1
viz_one "v41" "${V41_OUT_HOST}" "${V41_OUT_ROOT}"

echo "2/2 V4 原始：无 eddy + 原始 mask → ${OUT_HOST:-e:/MRI/project_2_v4}"
# 恢复 V4 默认输出（_config 里 OUT_HOST 可能已被改写）
V4_HOST="${V4_COMPARE_HOST:-e:/MRI/project_2_v4}"
V4_ROOT="${V4_COMPARE_ROOT:-output_v4}"
run_preproc "v4" "${V4_HOST}" "${V4_ROOT}" 0
viz_one "v4" "${V4_HOST}" "${V4_ROOT}"

{
  echo
  echo "==== 对比摘要 ===="
  echo "--- V4.1 (eddy, raw mask) ---"
  cat "${V41_OUT_HOST}/${SUBJ}/${SES}/dwi/VERSION_v41_preproc.txt"
  echo "--- V4 (no eddy, raw mask) ---"
  cat "${V4_HOST}/${SUBJ}/${SES}/dwi/VERSION_v4_preproc.txt"
  echo
  echo "看图："
  echo "  ${V41_OUT_HOST}/${SUBJ}/${SES}/dwi/preproc_qc/qc_mask_on_b0.*.png"
  echo "  ${V4_HOST}/${SUBJ}/${SES}/dwi/preproc_qc/qc_mask_on_b0.*.png"
  echo "（可选对照 V4.2 tight）e:/MRI/project_2_V4.2/${SUBJ}/${SES}/dwi/ 的 mask"
} | tee "${V41_OUT_HOST}/${SUBJ}/${SES}/dwi/COMPARE_v4_v41.txt"
