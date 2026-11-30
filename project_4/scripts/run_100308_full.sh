#!/usr/bin/env bash
# 猕猴 100308 全流程（Windows + Git Bash + Docker）
# 每个时间点依次: 00 DICOM->NIfTI -> 01 T1->NMT(AW) -> 03 rest AP -> 04 PP
#                 -> 05 DWI(MRtrix) -> 06 DWI QC -> 07 纤维追踪 -> 09 连接组
# 输出: E:/MRI/project_4/100308_<tp>/
#
#   bash project_4/scripts/run_100308_full.sh                          # 全部时间点
#   SES_LIST="ses-pre ses-post1m" bash project_4/scripts/run_100308_full.sh
#   N_SELECT=2000000 bash project_4/scripts/run_100308_full.sh         # 改流线数
set -o pipefail
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
DATA="${PROJ}/data/macaque/100308"
LOG_DIR_HOST="/e/MRI/project_4/100308_run_logs"

export SUBJ="sub-100308"
export N_SELECT="${N_SELECT:-1000000}"
export CLEAN_DWI_INTERMEDIATE="${CLEAN_DWI_INTERMEDIATE:-1}"
SES_LIST="${SES_LIST:-ses-pre ses-post1m ses-post2p5m ses-post5m ses-post6m ses-post9m ses-post11m}"

# 每个时间点的原始目录、输出目录名、序列名（序列号与 100308 原始 DICOM 目录一致）
set_ses() {
  case "$1" in
    ses-pre)
      RAW_SESS="${DATA}/术前/M-100308_PID-20240919-gyl_115901"; OUT_TAG="100308_pre"
      T1="t1_gre_fsp_3d_sag_1201"; REST="epi_bold_cor_iso1.5_rs_501"
      PA="epi_bold_cor_iso1.5_PA_601"; DTI="epi_dti100_D1.2_B3000_cor_1401" ;;
    ses-post1m)
      RAW_SESS="${DATA}/术后1个月/M-100308_PID-20241112-gyl-GXY_092635"; OUT_TAG="100308_post1m"
      T1="t1_gre_fsp_3d_sag_1201"; REST="epi_bold_cor_iso1.5_rs_601"
      PA="epi_bold_cor_iso1.5_PA_701"; DTI="epi_dti100_D1.2_B3000_cor_1501" ;;
    ses-post2p5m)
      RAW_SESS="${DATA}/术后2.5个月/M-100308_PID-20241227-gyl-GXY_093410"; OUT_TAG="100308_post2p5m"
      T1="t1_gre_fsp_3d_sag_1001"; REST="epi_bold_cor_iso1.5_rs_401"
      PA="epi_bold_cor_iso1.5_PA_501"; DTI="epi_dti100_D1.2_B3000_cor_1301" ;;
    ses-post5m)
      RAW_SESS="${DATA}/术后5个月/M-100308_PID-20250311-GXY-gyl_093807"; OUT_TAG="100308_post5m"
      T1="t1_gre_fsp_3d_sag_1001"; REST="epi_bold_cor_iso1.5_rs_401"
      PA="epi_bold_cor_iso1.5_PA_501"; DTI="epi_dti100_D1.2_B3000_cor_1201" ;;
    ses-post6m)
      RAW_SESS="${DATA}/术后6个月/M-100308_PID-20250414-GXY-gyl_120810"; OUT_TAG="100308_post6m"
      T1="t1_gre_fsp_3d_sag_1101"; REST="epi_bold_cor_iso1.5_rs_501"
      PA="epi_bold_cor_iso1.5_PA_601"; DTI="epi_dti100_D1.2_B3000_cor_1401" ;;
    ses-post9m)
      RAW_SESS="${DATA}/术后9个月/M-100308_PID-20250710-GXY-gyl_144153"; OUT_TAG="100308_post9m"
      T1="t1_gre_fsp_3d_sag_1201"; REST="epi_bold_cor_iso1.5_rs_601"
      PA="epi_bold_cor_iso1.5_PA_701"; DTI="epi_dti100_D1.2_B3000_cor_1401" ;;
    ses-post11m)
      RAW_SESS="${DATA}/100308术后11个月/术后11个月/M-100308_PID-20250917-GXY-gyl_092642"; OUT_TAG="100308_post11m"
      T1="t1_gre_fsp_3d_sag_1001"; REST="epi_bold_cor_iso1.5_rs_401"
      PA="epi_bold_cor_iso1.5_PA_501"; DTI="epi_dti100_D1.2_B3000_cor_1201" ;;
    *) echo "ERROR: 未知 session $1" >&2; return 1 ;;
  esac
  export SES="$1" RAW_SESS OUT_TAG
  export T1_SERIES="${T1}" REST_SERIES="${REST}" PA_SERIES="${PA}" DTI_SERIES="${DTI}"
}

run_step() {  # $1 脚本名
  local name="$1"
  echo "[$(date '+%F %T')] >>> ${SES} ${name}"
  bash "${SCRIPT_DIR}/${name}"
}

mkdir -p "${LOG_DIR_HOST}"
MAIN_LOG="${LOG_DIR_HOST}/run_$(date +%Y%m%d_%H%M%S).log"
FAIL=0

{
  echo "==== 100308 全流程 SES_LIST=${SES_LIST} N_SELECT=${N_SELECT} ===="
  for ses in ${SES_LIST}; do
    echo
    echo "########################################"
    echo "# ${ses}"
    echo "########################################"
    set_ses "${ses}" || { FAIL=1; continue; }
    if [ ! -d "${RAW_SESS}" ]; then
      echo "ERROR: 原始目录不存在 ${RAW_SESS}" >&2; FAIL=1; continue
    fi
    ok=1
    for st in 00_dicom2nifti.sh 01_t1_animal_warper.sh 03_afni_proc_rest.sh 04_pp_roi.sh \
              05_dwi_mrtrix.sh 06_dwi_qc_aw.sh 07_tractography.sh 09_connectome.sh; do
      if ! run_step "${st}"; then
        echo "ERROR: ${ses} ${st} 失败，跳过该时间点后续步骤" >&2
        ok=0; FAIL=1; break
      fi
    done
    [ "${ok}" = "1" ] && echo "==== ${ses} 全部完成 ===="
  done
  echo "==== 结束 FAIL=${FAIL} ===="
} 2>&1 | tee -a "${MAIN_LOG}"

exit "${FAIL}"
