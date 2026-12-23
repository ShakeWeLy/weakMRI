#!/usr/bin/env bash
# ss4：DWI 预处理 + DTI + MSMT-CSD（MRtrix3）
#   SUBJ=100308 SES=ses-pre bash ss4.dwiPreproc.sh
#   SKIP_EDDY=0 ... 打开 eddy（实测对本数据 FA 影响 <0.02，默认关）
source "$(dirname "$0")/config/parameters.sh"

IN="${BIDS}/dwi/${SUB}_${SES}_dwi"
need "${IN}.nii.gz" "${IN}.bvec" "${IN}.bval"
done_or_force "${DWI}/fod_wm_norm.mif"
mkdir -p "${DWI}"; cd "${DWI}"

log "1) 转换 / 去噪 / 去 Gibbs"
mrtrix mrconvert "${IN}.nii.gz" raw.mif -fslgrad "${IN}.bvec" "${IN}.bval" -force
mrtrix dwidenoise raw.mif den.mif -force
mrtrix mrdegibbs den.mif unring.mif -force
PRE=unring.mif
if [ "${SKIP_EDDY}" != "1" ]; then
  log "1b) eddy (rpe_none)"
  mrtrix dwifslpreproc unring.mif eddy.mif -rpe_none -pe_dir "${DWI_PE_DIR:-j}" \
    -readout_time "${DWI_READOUT_TIME:-0.03359375}" -eddy_options " --repol" -force
  PRE=eddy.mif
fi
mrtrix dwibiascorrect ants "${PRE}" dwi.mif -force

log "2) 紧脑掩膜（b0 阈值 + 开运算 + 最大连通域）"
mrtrix dwi2mask dwi.mif mask_raw.mif -force
mrtrix dwiextract dwi.mif b0s.mif -bzero -force
mrtrix mrmath b0s.mif mean mean_b0.mif -axis 3 -force
med=$(mrtrix mrstats mean_b0.mif -mask mask_raw.mif -output median | lastnum)
thr=$(awk -v m="$med" -v f="${MASK_THR_FRAC}" 'BEGIN{print m*f}')
mrtrix mrcalc mean_b0.mif "${thr}" -gt mask_raw.mif -mult m1.mif -force
mrtrix maskfilter m1.mif erode  m2.mif -npass "${MASK_OPEN_NPASS}" -force
mrtrix maskfilter m2.mif dilate m3.mif -npass "${MASK_OPEN_NPASS}" -force
mrtrix maskfilter m3.mif connect m4.mif -largest -force
mrtrix maskfilter m4.mif dilate m5.mif -npass 2 -force
mrtrix maskfilter m5.mif erode  mask.mif -npass 2 -force

log "3) DTI 指标"
mrtrix dwi2tensor dwi.mif tensor.mif -mask mask.mif -force
mrtrix tensor2metric tensor.mif -fa fa.mif -adc md.mif -ad ad.mif -rd rd.mif -force

log "4) MSMT-CSD"
mrtrix dwi2response dhollander dwi.mif wm.txt gm.txt csf.txt -mask mask.mif -force
mrtrix dwi2fod msmt_csd dwi.mif wm.txt fod_wm.mif gm.txt fod_gm.mif csf.txt fod_csf.mif -mask mask.mif -force
mrtrix mtnormalise fod_wm.mif fod_wm_norm.mif fod_gm.mif fod_gm_norm.mif \
  fod_csf.mif fod_csf_norm.mif -mask mask.mif -force

for f in fa md ad rd mask mean_b0; do mrtrix mrconvert "$f.mif" "$f.nii.gz" -force; done
mrtrix mrstats fa.mif -mask mask.mif | tee stats_fa.txt
rm -f raw.mif den.mif unring.mif eddy.mif b0s.mif tensor.mif m?.mif fod_wm.mif fod_gm.mif fod_csf.mif
log "完成"
