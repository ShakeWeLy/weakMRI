#!/usr/bin/env bash
# ss3：ROI 功能连接（3dNetCorr），原样 + GSR 两套
#   SUBJ=100308 SES=ses-pre bash ss3.funcConnectivity.sh
# GSR：全局慢波会整体抬高 FC，跨 session 比较绝对强度时用 *_gsr。
# 两个 FC 异常 session 不在这里写死，所有 session 都同时出 raw 与 GSR：
#   081026/ses-post2p5m（高秩慢波，mean_r 0.076）、100308/ses-pre（低秩单模态，0.150）
#   → GSR 后降到 ~0.01–0.02；ss8 用 fc_mean_raw>0.08 标出这类 session，分析时用 *_gsr 版
source "$(dirname "$0")/config/parameters.sh"

ERRTS=$(ls "${FUNC}"/rest.results/errts.*+tlrc.HEAD 2>/dev/null | head -1)
[ -n "${ERRTS}" ] || die "缺少 errts，先跑 ss2"
done_or_force "${PP}/D99_000.netcc"
mkdir -p "${PP}"

log "1) errts + GSR"
afni 3dcopy -overwrite "${ERRTS%.HEAD}" "${PP}/errts.nii.gz"
afni 3dAutomask -overwrite -prefix "${PP}/mask.nii.gz" "${PP}/errts.nii.gz"
afni 3dmaskave -quiet -mask "${PP}/mask.nii.gz" "${PP}/errts.nii.gz" > "${PP}/global.1D"
afni 3dTproject -overwrite -input "${PP}/errts.nii.gz" -ort "${PP}/global.1D" -polort 0 \
  -prefix "${PP}/errts_gsr.nii.gz"

for name in CHARM D99; do
  file=$(awk -F'\t' -v n="${name}" '$1==n {print $2}' "${SRC}/config/atlas_config.tsv")
  log "2) ${name}: 图谱 → errts 网格 → 3dNetCorr"
  afni 3dresample -overwrite -rmode NN -master "${PP}/errts.nii.gz" \
    -input "${ATLAS_DIR}/${file}" -prefix "${PP}/atlas_${name}.nii.gz"
  afni 3drefit -copytables "${ATLAS_DIR}/${file}" "${PP}/atlas_${name}.nii.gz" || true
  for tag in "" _gsr; do
    afni 3dNetCorr -overwrite -allow_roi_zeros -push_thru_many_zeros -fish_z \
      -inset "${PP}/errts${tag}.nii.gz" -in_rois "${PP}/atlas_${name}.nii.gz" \
      -prefix "${PP}/${name}${tag}"
  done
done

"${PY}" "$(pypath "${SRC}/utils/parse_netcc.py")" "$(pypath "${PP}")" | tee "${PP}/summary.txt"
log "完成"
