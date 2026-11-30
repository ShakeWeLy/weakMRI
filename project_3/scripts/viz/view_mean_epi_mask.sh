#!/usr/bin/env bash
# 用 AFNI 看配准后平均 EPI + 脑掩膜叠加
# 用法: bash scripts/viz/view_mean_epi_mask.sh sub-003S5130
# 前置: XLaunch(VcXsrv) 已开，勾选 Disable access control；Docker Desktop 运行中
set -euo pipefail
export MSYS_NO_PATHCONV=1

SUB="${1:?用法: $0 sub-XXX}"
HOST="F:/MRI/project_3/preproc/${SUB}"
NAME="afni_mean_${SUB}"

test -f "${HOST}/mean_mni.nii.gz" || { echo "缺少 ${HOST}/mean_mni.nii.gz"; exit 1; }
test -f "${HOST}/mask_mni.nii.gz" || { echo "缺少 ${HOST}/mask_mni.nii.gz"; exit 1; }

docker rm -f "${NAME}" >/dev/null 2>&1 || true
docker run -d --name "${NAME}" \
  -e DISPLAY=host.docker.internal:0 \
  -v "/f/MRI/project_3/preproc/${SUB}:/data" -w /data \
  afni/afni_make_build \
  bash -lc 'exec afni -noplugins -no_detach mean_mni.nii.gz mask_mni.nii.gz'

echo "已启动容器 ${NAME}。关掉窗口后执行: docker rm -f ${NAME}"
