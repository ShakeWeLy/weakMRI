#!/usr/bin/env bash
# ss6：iFOD2 全脑追踪（白质播种 FA>0.2）
#   SUBJ=100308 SES=ses-pre N_SELECT=1000000 bash ss6.tractography.sh
source "$(dirname "$0")/config/parameters.sh"

need "${DWI}/fod_wm_norm.mif" "${DWI}/fa.mif" "${DWI}/mask.mif"
TCK="tracks_${N_SELECT}.tck"
done_or_force "${DWI}/${TCK}"
cd "${DWI}"

log "1) 播种掩膜 + tckgen (N=${N_SELECT})"
mrtrix mrcalc fa.mif 0.2 -gt mask.mif -mult seed_wm.mif -force
mrtrix tckgen fod_wm_norm.mif "${TCK}" -algorithm iFOD2 -seed_image seed_wm.mif \
  -mask mask.mif -select "${N_SELECT}" -cutoff 0.05 -minlength 3 -maxlength 150 -force

log "2) TDI + 可视化子集"
mrtrix tckmap "${TCK}" tdi.nii.gz -template fa.mif -force
mrtrix tckedit "${TCK}" tracks_view.tck -number 20000 -force
mrtrix tckinfo "${TCK}" | tee tckinfo.txt
log "完成"
