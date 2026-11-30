#!/usr/bin/env bash
# V6 PP（ROI）：适配 demo do_30_pp_roi.tcsh
#   输入：03 的 errts（标准空间残差时序）
#   步骤：atlas → errts 网格（NN）→ 3dNetCorr → fat_mat2d_plot
#
# 说明：demo 的 AP 是 22_ap_roi（无 blur）；本管线 03 默认带 blur。
#       PP 本身只依赖 errts，两种 AP 产物都可跑。
#
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v6/04_pp_roi.sh
#   OUT_HOST=e:/MRI/project_2_v6 OUT_ROOT=output_v6 bash scripts_v6/04_pp_roi.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

ensure_v6_dirs

PP_REL="${PP_REL:-${OUT_ROOT}/${SUBJ}/${SES}/func_pp}"
PP_HOST="${OUT_HOST}/${SUBJ}/${SES}/func_pp"
AP_HOST="${OUT_HOST}/${SUBJ}/${SES}/func_rest"
AP_RES="${AP_HOST}/${REST_ID}.results"

shopt -s nullglob
ERRTS_HEAD=( "${AP_RES}"/errts*.HEAD )
shopt -u nullglob
if [ ${#ERRTS_HEAD[@]} -eq 0 ]; then
  echo "ERROR: 请先跑 scripts_v6/03_afni_proc_rest.sh（缺少 ${AP_RES}/errts*.HEAD）" >&2
  exit 1
fi
ERRTS_HEAD="${ERRTS_HEAD[0]}"

echo "==== V6 PP ROI ${SUBJ} ${SES} ===="
echo "errts: ${ERRTS_HEAD}"
echo "atlas: CHARM + D99 (NMT)"
echo "输出: ${PP_HOST}"
mkdir -p "${PP_HOST}" "${OUT_HOST}/${SUBJ}/${SES}/logs"

ERRTS_REL="${FUNC_REL}/${REST_ID}.results/$(basename "${ERRTS_HEAD}" .HEAD)"

# 容器内脚本写到临时文件，避免嵌套引号问题
INNER="${PP_HOST}/_run_pp_inner.sh"
cat > "${INNER}" <<'EOS'
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}
export AFNI_COMPRESSOR=GZIP
export MPLBACKEND=Agg

PP=/opt/workspace/${PP_REL}
NMT=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
ERRTS_IN=/opt/workspace/${ERRTS_REL}
mkdir -p ${PP}

errts=${PP}/errts.nii.gz
echo "==== 1) 3dcopy errts -> ${errts} ===="
3dcopy -overwrite "${ERRTS_IN}" "${errts}"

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

echo "==== V6 PP ROI done ===="
ls ${PP}/*.netcc | head -20
ls ${PP}/*.svg 2>/dev/null | head -20 || true
EOS

# 转 LF，避免 CRLF 在容器里出问题
sed -i 's/\r$//' "${INNER}"

docker_afni \
  -e PP_REL="${PP_REL}" \
  -e ERRTS_REL="${ERRTS_REL}" \
  -w /opt/workspace \
  afni/afni_make_build \
  bash /opt/workspace/${PP_REL}/_run_pp_inner.sh

echo "PP 输出: ${PP_HOST}"
ls "${PP_HOST}"/*.netcc 2>/dev/null | head -12 || true
ls "${PP_HOST}"/*_CC.svg 2>/dev/null | head -12 || true
