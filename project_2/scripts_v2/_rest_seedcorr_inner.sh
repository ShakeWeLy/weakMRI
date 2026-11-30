#!/usr/bin/env bash
# 在容器内运行（由 04_rest_seedcorr.sh 调用）
set -euo pipefail
REST_ID="${REST_ID:-sub-1908021_ses-01.rest}"
RES=${REST_ID}.results
OUT=postproc
mkdir -p ${OUT}

ERRTS=$(ls ${RES}/errts.*+tlrc.HEAD 2>/dev/null | head -1 || true)
MASK=$(ls ${RES}/mask_epi_anat.*+tlrc.HEAD ${RES}/full_mask.*+tlrc.HEAD 2>/dev/null | head -1 || true)
MOT=$(ls ${RES}/motion_*enorm.1D 2>/dev/null | head -1 || true)
if [ -z "${ERRTS}" ] || [ -z "${MASK}" ]; then
  echo "ERROR: 未找到 errts 或 mask" >&2
  ls -la ${RES} | head -40
  exit 1
fi

echo "ERRTS=${ERRTS}"
echo "MASK=${MASK}"
echo "MOT=${MOT}"

if [ -n "${MOT}" ]; then
  1d_tool.py -infile ${MOT} -show_max_extent > ${OUT}/motion_max.txt || true
  cp -f ${MOT} ${OUT}/ || true
fi

# 种子坐标（NMT mm，RAI）；写文件再喂给 3dUndump，避免 Windows CRLF/heredoc 问题
printf '%s\n' '0 -22 18' > ${OUT}/seed_vis.xyz
printf '%s\n' '12 -8 18' > ${OUT}/seed_aud.xyz

3dUndump -overwrite -prefix ${OUT}/seed_vis -master ${ERRTS} -srad 2.5 -xyz ${OUT}/seed_vis.xyz
3dUndump -overwrite -prefix ${OUT}/seed_aud -master ${ERRTS} -srad 2.5 -xyz ${OUT}/seed_aud.xyz

echo "seed_vis voxels:" $(3dBrickStat -non-zero -count ${OUT}/seed_vis+tlrc)
echo "seed_aud voxels:" $(3dBrickStat -non-zero -count ${OUT}/seed_aud+tlrc)

3dmaskave -quiet -mask ${OUT}/seed_vis+tlrc ${ERRTS} > ${OUT}/seed_vis_ts.1D
3dmaskave -quiet -mask ${OUT}/seed_aud+tlrc ${ERRTS} > ${OUT}/seed_aud_ts.1D

3dTcorr1D -overwrite -prefix ${OUT}/corr_vis -mask ${MASK} ${ERRTS} ${OUT}/seed_vis_ts.1D
3dTcorr1D -overwrite -prefix ${OUT}/corr_aud -mask ${MASK} ${ERRTS} ${OUT}/seed_aud_ts.1D

3dcalc -overwrite -a ${OUT}/corr_vis+tlrc -expr "atanh(a)" -prefix ${OUT}/zcorr_vis
3dcalc -overwrite -a ${OUT}/corr_aud+tlrc -expr "atanh(a)" -prefix ${OUT}/zcorr_aud

echo "==== 后处理完成 ===="
ls -la ${OUT}
