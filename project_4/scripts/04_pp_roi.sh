#!/usr/bin/env bash
# 04：PP ROI（CHARM + D99）
#   errts → atlas 重采样到 errts 网格 → 3dNetCorr → fat_mat2d_plot
# 依赖: 03_afni_proc_rest.sh
# 输出: E:/MRI/project_4/150222_pre/func_pp/
#
#   bash project_4/scripts/04_pp_roi.sh
#   FORCE=1 bash project_4/scripts/04_pp_roi.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
mkdir_out
ensure_atlas

AP_RES="${FUNC_DIR}/${REST_ID}.results"
LOG="${LOG_DIR}/04_pp_roi_$(date +%Y%m%d_%H%M%S).log"

shopt -s nullglob
ERRTS_HEAD=( "${AP_RES}"/errts*.HEAD )
shopt -u nullglob
if [ ${#ERRTS_HEAD[@]} -eq 0 ]; then
  echo "ERROR: 缺少 errts，请先运行 03_afni_proc_rest.sh: ${AP_RES}" >&2
  exit 1
fi
ERRTS_HEAD="${ERRTS_HEAD[0]}"
ERRTS_STEM="$(basename "${ERRTS_HEAD}" .HEAD)"

PP_DONE="${PP_DIR}/${SUBJ}_epi_CHARM_in_NMT_v2.1_sym_05mm_000.netcc"
if [ "${FORCE}" != "1" ] && [ -f "${PP_DONE}" ]; then
  echo "[跳过] PP 已有结果: ${PP_DONE}" | tee -a "${LOG}"
  exit 0
fi

INNER="${PP_DIR}/_run_pp_inner.sh"
cat > "${INNER}" <<'EOS'
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}
export AFNI_COMPRESSOR=GZIP
export MPLBACKEND=Agg

PP=/opt/out/func_pp
QC=/opt/out/qc
NMT=/opt/nmt
ERRTS_IN=/opt/out/func_rest/${REST_ID}.results/${ERRTS_STEM}
mkdir -p ${PP} ${QC}

errts=${PP}/errts.nii.gz
echo "==== 1) 3dcopy errts -> ${errts} ===="
3dcopy -overwrite "${ERRTS_IN}" "${errts}"

# GSR：全局信号（脑内平均）从每个体素回归掉 -> errts_gsr（跨 session 比较 FC 用）
3dAutomask -overwrite -prefix ${PP}/msk.nii.gz "${errts}" >& ${PP}/log_automask.txt
3dmaskave -quiet -mask ${PP}/msk.nii.gz "${errts}" > ${PP}/gts.1D
3dTproject -overwrite -input "${errts}" -ort ${PP}/gts.1D -polort 0 \
  -prefix ${PP}/errts_gsr.nii.gz >& ${PP}/log_tproject.txt

atlases=(
  ${NMT}/CHARM_in_NMT_v2.1_sym_05mm.nii.gz
  ${NMT}/D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz
)

for ff in "${atlases[@]}"; do
  echo "==== 2) resample + 3dNetCorr: $(basename ${ff}) ===="
  nvi=$(3dinfo -nvi "${ff}")
  opref=${SUBJ}_epi_$(basename "${ff}")
  epi_atl=${PP}/${opref}
  3dresample -overwrite \
    -input  "${ff}" \
    -rmode  NN \
    -master "${errts}" \
    -prefix "${epi_atl}"

  3drefit -copytables "${ff}" "${epi_atl}" || true
  3drefit -cmap INT_CMAP "${epi_atl}" || true

  ooo=$(3dinfo -prefix_noext "${epi_atl}" | tr -d '[:space:]')
  ooo=${ooo%%+*}
  ooo=${ooo%.nii.gz}
  onet=${PP}/${ooo}

  3dNetCorr -overwrite \
    -allow_roi_zeros -push_thru_many_zeros \
    -fish_z \
    -inset   "${errts}" \
    -in_rois "${epi_atl}" \
    -prefix  "${onet}"

  3dNetCorr -overwrite \
    -allow_roi_zeros -push_thru_many_zeros \
    -fish_z \
    -inset   ${PP}/errts_gsr.nii.gz \
    -in_rois "${epi_atl}" \
    -prefix  "${onet}_gsr"

  echo "==== 3) fat_mat2d_plot (bricks 0..${nvi}) ===="
  for ii in $(seq 0 "${nvi}"); do
    iii=$(printf '%03d' "${ii}")
    netcc=${onet}_${iii}.netcc
    if [ ! -f "${netcc}" ]; then
      echo "WARNING: missing ${netcc}" >&2
      continue
    fi
    fat_mat2d_plot.py \
      -input  "${netcc}" \
      -pars   CC \
      -vmin  -0.8 \
      -vmax   0.8 \
      -cbar   RdBu_r \
      -dpi    100 \
      -ftype  svg \
      || echo "WARNING: fat_mat2d_plot failed: ${netcc}" >&2
  done
done

echo "==== 04 PP ROI 完成 ===="
ls ${PP}/*.netcc | head -20
ls ${PP}/*.svg 2>/dev/null | head -20 || true
EOS
sed -i 's/\r$//' "${INNER}"

{
  echo "==== 04 PP ROI ${SUBJ} ${SES} ===="
  echo "errts: ${ERRTS_HEAD}"
  echo "输出: ${OUT_HOST}/func_pp/"

  ERRTS_STEM="${ERRTS_STEM}" docker_afni \
    bash /opt/out/func_pp/_run_pp_inner.sh

  echo "PP 输出: ${PP_DIR}"
  ls "${PP_DIR}"/*.netcc 2>/dev/null | head -12 || true
  ls "${PP_DIR}"/*_CC.svg 2>/dev/null | head -12 || true
} 2>&1 | tee "${LOG}"
