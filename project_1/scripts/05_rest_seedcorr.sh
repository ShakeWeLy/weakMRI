#!/usr/bin/env bash
# 静息态后处理：种子点相关（视觉/听觉皮层附近）+ 运动报告
# 依赖: 04_afni_proc_rest.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MSYS_NO_PATHCONV=1

SUBJ="sub-1908021"
RES_HOST="${PROJ}/derivatives/func_rest/${SUBJ}.rest.results"
OUT_HOST="${PROJ}/derivatives/func_rest/postproc"
mkdir -p "${OUT_HOST}"

if [ ! -d "${RES_HOST}" ]; then
  echo "ERROR: 缺少 ${RES_HOST}，请先跑 04_afni_proc_rest.sh" >&2
  exit 1
fi

docker run --rm \
  -v "${PROJ}:/opt/workspace" \
  -w /opt/workspace/derivatives/func_rest \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
SUBJ=sub-1908021
RES=${SUBJ}.rest.results
OUT=postproc
mkdir -p ${OUT}

ERRTS=$(ls ${RES}/errts.*.nii* ${RES}/errts.*+tlrc.HEAD 2>/dev/null | head -1)
MASK=$(ls ${RES}/mask_epi_anat.*.nii* ${RES}/full_mask.*.nii* ${RES}/mask_epi_anat.*+tlrc.HEAD 2>/dev/null | head -1)
MOT=$(ls ${RES}/motion_*enorm.1D ${RES}/enorm*.1D 2>/dev/null | head -1)

echo "ERRTS=${ERRTS}"
echo "MASK=${MASK}"
echo "MOT=${MOT}"

# 运动摘要
if [ -n "${MOT}" ]; then
  1d_tool.py -infile ${MOT} -show_mm -show_max_extent -write_mm ${OUT}/motion_summary.txt || true
  cp -f ${MOT} ${OUT}/ || true
fi

# 种子相关：NMT 空间大致视觉/听觉坐标（毫米，LPI 附近；仅作演示）
# 猕猴视觉皮层约后部，听觉约颞上回；实际研究应使用 CHARM/D99 ROI
3dUndump -prefix ${OUT}/seed_vis -master ${ERRTS} -srad 2.5 -xyz <<EOF
0 -25 5
EOF
3dUndump -prefix ${OUT}/seed_aud -master ${ERRTS} -srad 2.5 -xyz <<EOF
12 0 5
EOF

3dmaskave -quiet -mask ${OUT}/seed_vis+tlrc ${ERRTS} > ${OUT}/seed_vis_ts.1D
3dmaskave -quiet -mask ${OUT}/seed_aud+tlrc ${ERRTS} > ${OUT}/seed_aud_ts.1D

3dTcorr1D -prefix ${OUT}/corr_vis -mask ${MASK} ${ERRTS} ${OUT}/seed_vis_ts.1D
3dTcorr1D -prefix ${OUT}/corr_aud -mask ${MASK} ${ERRTS} ${OUT}/seed_aud_ts.1D

# Fisher Z
3dcalc -a ${OUT}/corr_vis+tlrc -expr "atanh(a)" -prefix ${OUT}/zcorr_vis
3dcalc -a ${OUT}/corr_aud+tlrc -expr "atanh(a)" -prefix ${OUT}/zcorr_aud

echo "==== 后处理完成 ===="
ls -la ${OUT}
'
