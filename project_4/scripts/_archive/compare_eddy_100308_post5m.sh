#!/usr/bin/env bash
# 对 project_4/data/bids/sub-100308/ses-post5m/dwi 做 eddy on/off 对比（只到 FA/mask/b0）
# 输出: E:/MRI/project_4/100308/ses-post5m/dwi_eddy_cmp/{no_eddy,eddy,compare}/
# 说明: project_4/output 是指向 E:/MRI/project_4 的符号链接，Docker 挂 F:/MRI 跟不到，
#       因此输入挂 F: 的 data，输出挂 E: 的 project_4。
#
# 用法: bash project_4/scripts/compare_eddy_100308_post5m.sh
set -euo pipefail

export MSYS_NO_PATHCONV=1
export OMP_NUM_THREADS="${OMP_NUM_THREADS:-8}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
SUBJ="${SUBJ:-sub-100308}"
SES="${SES:-ses-post5m}"
ID="${SUBJ#sub-}"

# 输入：F: 上的 BIDS（真实目录）
DATA_HOST="${PROJ}/data"                 # F:/MRI/project_4/data
BIDS_DWI="${DATA_HOST}/bids/${SUBJ}/${SES}/dwi"
DWI_NII="${BIDS_DWI}/${SUBJ}_${SES}_dwi.nii.gz"
DWI_BVEC="${BIDS_DWI}/${SUBJ}_${SES}_dwi.bvec"
DWI_BVAL="${BIDS_DWI}/${SUBJ}_${SES}_dwi.bval"
DWI_JSON="${BIDS_DWI}/${SUBJ}_${SES}_dwi.json"

# 输出：E:/MRI/project_4（output 符号链接的真实目标）
OUT_ROOT_HOST="${OUT_ROOT_HOST:-E:/MRI/project_4}"
# Git Bash 下转 POSIX 路径供 ls/mkdir
out_posix() {
  case "$1" in
    [Ee]:/*|[Ee]:\\*) printf '/e/%s\n' "${1#*:[/\\]}" | tr '\\' '/' ;;
    *) printf '%s\n' "$1" ;;
  esac
}
OUT_POSIX="$(out_posix "${OUT_ROOT_HOST}")"
CMP_ROOT="${OUT_POSIX}/${ID}/${SES}/dwi_eddy_cmp"
NO_DIR="${CMP_ROOT}/no_eddy"
ED_DIR="${CMP_ROOT}/eddy"
QC_DIR="${CMP_ROOT}/compare"
LOG="${CMP_ROOT}/run_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "${NO_DIR}/dwi" "${ED_DIR}/dwi" "${QC_DIR}"

# 既有无 eddy 正式产物（E:）
BASE_FA="${OUT_POSIX}/${ID}/${SES}/dwi/dti_fa.nii.gz"

MRTRIX_IMAGE="${MRTRIX_IMAGE:-mrtrix3/mrtrix3:latest}"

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

# 容器: /opt/data = F: data, /opt/out = E:/MRI/project_4
docker_mrt() {
  docker run --rm \
    -e OMP_NUM_THREADS \
    -e FSLDIR=/opt/fsl \
    -e FSLOUTPUTTYPE=NIFTI_GZ \
    -v "${DATA_HOST}:/opt/data" \
    -v "${OUT_ROOT_HOST}:/opt/out" \
    -w /opt \
    "${MRTRIX_IMAGE}" \
    bash -c 'export PATH="/opt/fsl/bin:$PATH"; exec "$@"' _ "$@"
}

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" | tee -a "${LOG}"; }

{
  echo "==== eddy on/off ${SUBJ} ${SES} ===="
  echo "DWI=${DWI_NII}"
  echo "PE=${PE_DIR} readout=${READOUT_TIME}"
  echo "base_fa=${BASE_FA}"
  echo "out=${CMP_ROOT}"
} | tee -a "${LOG}"

[ -f "${DWI_NII}" ] && [ -f "${DWI_BVEC}" ] && [ -f "${DWI_BVAL}" ] || {
  echo "ERROR: 缺 BIDS DWI/bvec/bval: ${BIDS_DWI}" >&2
  exit 1
}

rel_bids="bids/${SUBJ}/${SES}/dwi"   # 相对 /opt/data
run_one() {
  local tag="$1"
  local dwi_rel="${ID}/${SES}/dwi_eddy_cmp/${tag}/dwi"  # 相对 /opt/out
  mkdir -p "${CMP_ROOT}/${tag}/dwi"

  log "[${tag}] mrconvert"
  docker_mrt mrconvert "/opt/data/${rel_bids}/${SUBJ}_${SES}_dwi.nii.gz" \
    "/opt/out/${dwi_rel}/dwi_raw.mif" \
    -fslgrad "/opt/data/${rel_bids}/${SUBJ}_${SES}_dwi.bvec" \
             "/opt/data/${rel_bids}/${SUBJ}_${SES}_dwi.bval" -force >>"${LOG}" 2>&1

  log "[${tag}] dwidenoise"
  docker_mrt dwidenoise "/opt/out/${dwi_rel}/dwi_raw.mif" "/opt/out/${dwi_rel}/dwi_denoised.mif" \
    -noise "/opt/out/${dwi_rel}/dwi_noise.mif" -force >>"${LOG}" 2>&1

  log "[${tag}] mrdegibbs"
  docker_mrt mrdegibbs "/opt/out/${dwi_rel}/dwi_denoised.mif" "/opt/out/${dwi_rel}/dwi_unring.mif" \
    -force >>"${LOG}" 2>&1

  local bias_in="/opt/out/${dwi_rel}/dwi_unring.mif"
  if [ "${tag}" = "eddy" ]; then
    log "[${tag}] dwifslpreproc eddy-only (rpe_none PE=${PE_DIR} ro=${READOUT_TIME})"
    docker_mrt dwifslpreproc "/opt/out/${dwi_rel}/dwi_unring.mif" "/opt/out/${dwi_rel}/dwi_preproc.mif" \
      -pe_dir "${PE_DIR}" -readout_time "${READOUT_TIME}" -rpe_none \
      -eddy_options "${DWI_EDDY_OPTIONS:---repol --cnr_maps}" \
      -nocleanup -force >>"${LOG}" 2>&1
    bias_in="/opt/out/${dwi_rel}/dwi_preproc.mif"
  else
    log "[${tag}] skip eddy"
  fi

  log "[${tag}] bias"
  docker_mrt dwibiascorrect ants "${bias_in}" "/opt/out/${dwi_rel}/dwi_bias.mif" \
    -bias "/opt/out/${dwi_rel}/bias_field.mif" -force >>"${LOG}" 2>&1

  log "[${tag}] mask + tensor"
  docker_mrt bash -c "
    set -euo pipefail
    cd /opt/out/${dwi_rel}
    dwi2mask dwi_bias.mif dwi_mask_raw.mif -force
    dwiextract dwi_bias.mif b0s.mif -bzero -force
    mrmath b0s.mif mean mean_b0.mif -axis 3 -force
    b0_med=\$(mrstats mean_b0.mif -mask dwi_mask_raw.mif -output median | tr -d '\r')
    thr=\$(awk -v m=\"\$b0_med\" -v f=0.50 'BEGIN { printf \"%.8f\", m*f }')
    mrcalc mean_b0.mif \"\$thr\" -gt dwi_mask_raw.mif -mult dwi_mask_b0thr.mif -force
    maskfilter dwi_mask_b0thr.mif erode dwi_mask_erode.mif -npass 3 -force
    maskfilter dwi_mask_erode.mif dilate dwi_mask_open.mif -npass 3 -force
    maskfilter dwi_mask_open.mif connect dwi_mask_cc.mif -largest -force
    maskfilter dwi_mask_cc.mif dilate dwi_mask_dil.mif -npass 2 -force
    maskfilter dwi_mask_dil.mif erode dwi_mask_tight.mif -npass 2 -force
    mrconvert dwi_mask_tight.mif dwi_mask.mif -datatype bit -force
    dwi2tensor dwi_bias.mif dti_tensor.mif -mask dwi_mask.mif -force
    tensor2metric dti_tensor.mif -fa dti_fa.mif -adc dti_md.mif -ad dti_ad.mif -rd dti_rd.mif -force
    for f in dti_fa dti_md dti_ad dti_rd dwi_mask mean_b0; do
      mrconvert \"\${f}.mif\" \"\${f}.nii.gz\" -force
    done
    mrstats dti_fa.mif -mask dwi_mask.mif > stats_fa.txt
    mrstats dti_md.mif -mask dwi_mask.mif > stats_md.txt
    echo \"${tag} b0_median=\${b0_med} thr=\${thr}\"
  " >>"${LOG}" 2>&1

  rm -f "${CMP_ROOT}/${tag}/dwi/dwi_raw.mif" \
        "${CMP_ROOT}/${tag}/dwi/dwi_denoised.mif" \
        "${CMP_ROOT}/${tag}/dwi/dwi_unring.mif" \
        "${CMP_ROOT}/${tag}/dwi/dwi_noise.mif" \
        "${CMP_ROOT}/${tag}/dwi/b0s.mif" \
        "${CMP_ROOT}/${tag}/dwi/dti_tensor.mif" \
        "${CMP_ROOT}/${tag}/dwi/bias_field.mif" \
        "${CMP_ROOT}/${tag}/dwi"/dwi_mask_*.mif 2>/dev/null || true
  [ -f "${CMP_ROOT}/${tag}/dwi/dwi_preproc.mif" ] && rm -f "${CMP_ROOT}/${tag}/dwi/dwi_preproc.mif" || true

  if [ -f "${CMP_ROOT}/${tag}/dwi/dti_fa.nii.gz" ]; then
    log "[${tag}] OK FA=$(ls -lh "${CMP_ROOT}/${tag}/dwi/dti_fa.nii.gz" | awk '{print $5}')"
  else
    log "[${tag}] FAIL 无 dti_fa.nii.gz"
    return 1
  fi
}

run_one no_eddy
run_one eddy

log "摘要"
{
  echo "id=${ID} ses=${SES} pe=${PE_DIR} readout=${READOUT_TIME}"
  echo "--- baseline pipeline FA (existing no-eddy output) ---"
  if [ -f "${BASE_FA}" ]; then
    ls -lh "${BASE_FA}" | awk '{print "base_fa", $5}'
    docker_mrt mrstats "/opt/out/${ID}/${SES}/dwi/dti_fa.nii.gz" \
      -mask "/opt/out/${ID}/${SES}/dwi/dti_fa.nii.gz" 2>/dev/null | sed 's/^/base /' || true
  else
    echo "base FA missing: ${BASE_FA}"
  fi
  for t in no_eddy eddy; do
    echo "--- ${t} ---"
    cat "${CMP_ROOT}/${t}/dwi/stats_fa.txt" 2>/dev/null | sed "s/^/${t} /" || true
    cat "${CMP_ROOT}/${t}/dwi/stats_md.txt" 2>/dev/null | sed "s/^/${t} /" || true
  done
} | tee "${QC_DIR}/summary.txt" | tee -a "${LOG}"

# |FA_eddy - FA_noeddy|
docker_mrt bash -c "
  set -e
  mrcalc \
    /opt/out/${ID}/${SES}/dwi_eddy_cmp/eddy/dwi/dti_fa.nii.gz \
    /opt/out/${ID}/${SES}/dwi_eddy_cmp/no_eddy/dwi/dti_fa.nii.gz \
    -subtract -abs \
    /opt/out/${ID}/${SES}/dwi_eddy_cmp/compare/fa_absdiff.nii.gz -force
  mrstats /opt/out/${ID}/${SES}/dwi_eddy_cmp/compare/fa_absdiff.nii.gz \
    -mask /opt/out/${ID}/${SES}/dwi_eddy_cmp/no_eddy/dwi/dti_fa.nii.gz \
    > /opt/out/${ID}/${SES}/dwi_eddy_cmp/compare/fa_absdiff_stats.txt
  echo absdiff_done
" >>"${LOG}" 2>&1 || log "WARN: fa_absdiff 失败（不影响主对比）"

log "完成：${CMP_ROOT}"
printf '%s\n' "${QC_DIR}/summary.txt"
