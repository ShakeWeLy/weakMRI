#!/usr/bin/env bash
# ss7：结构连接组（节点 = ss5 映射到 DWI 的图谱）
#   SUBJ=100308 SES=ses-pre ATLAS=D99 bash ss7.structConnectivity.sh
# 节点链：atlas(T1) →[ss5 t12dwi]→ reor 空间 →[mrregister 刚体]→ DWI 原生（轨迹空间）
source "$(dirname "$0")/config/parameters.sh"

TCK="${DWI}/tracks_${N_SELECT}.tck"
need "${TCK}" "${REG}/nodes_reor.nii.gz" "${REG}/mean_b0_reor.nii.gz"
done_or_force "${CONN}/connectome_count.csv"
mkdir -p "${CONN}"; cd "${CONN}"

log "1) reor → DWI 原生空间"
mrtrix mrconvert "${REG}/mean_b0_reor.nii.gz" b0_reor.mif -force
mrtrix mrregister "${DWI}/mean_b0.mif" b0_reor.mif -type rigid -rigid b0_to_reor.txt -force
grep -v '^#' b0_to_reor.txt > b0_to_reor_mat.txt
mrtrix transformcalc b0_to_reor_mat.txt invert reor_to_b0.txt -force
mrtrix mrtransform "${REG}/nodes_reor.nii.gz" -linear reor_to_b0.txt -template "${DWI}/mean_b0.mif" \
  -interp nearest -datatype uint32 nodes_unmasked.nii.gz -force
mrtrix mrcalc nodes_unmasked.nii.gz "${DWI}/mask.mif" -mult -datatype uint32 nodes_masked.nii.gz -force

log "2) ROI 重编号（剔除过小 ROI，保护 PrCO=108）"
"${PY}" "$(pypath "${SRC}/utils/check_roi.py")" "$(pypath "${CONN}")" \
  --labeltable "$(pypath "${REG}/atlas_labeltable.txt")" --min-voxels 10 --protect 108

log "3) tck2connectome（count / length / FA）"
mrtrix mrconvert nodes.nii.gz nodes.mif -datatype uint32 -force
opts=(-assignment_radial_search 2 -symmetric -zero_diagonal -force)
mrtrix tck2connectome "${TCK}" nodes.mif connectome_count.csv "${opts[@]}"
mrtrix tck2connectome "${TCK}" nodes.mif connectome_length.csv -scale_length -stat_edge mean "${opts[@]}"
mrtrix tcksample "${TCK}" "${DWI}/fa.mif" fa_per_streamline.csv -stat_tck mean -force
mrtrix tck2connectome "${TCK}" nodes.mif connectome_fa.csv \
  -scale_file fa_per_streamline.csv -stat_edge mean "${opts[@]}"
rm -f fa_per_streamline.csv
log "完成 节点数=$(head -1 connectome_count.csv | tr ',' '\n' | wc -l)"
