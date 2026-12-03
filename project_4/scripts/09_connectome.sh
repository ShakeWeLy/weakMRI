#!/usr/bin/env bash
# 09：结构性连接组（= project_2/scripts_v5/09，含 final mask + PrCO 保护）
# 依赖: 01 AW, 05, 06, 07
#
#   SES=ses-pre bash project_4/scripts/09_connectome.sh
#   ATLAS=CHARM ATLAS_LEVEL=0 SES=ses-pre bash ...
#
# 环境变量见脚本头注释（与 v5 相同）。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"
mkdir_out

ATLAS="${ATLAS:-D99}"
ATLAS_LEVEL="${ATLAS_LEVEL:-0}"
RADIAL_SEARCH="${RADIAL_SEARCH:-2}"
MIN_VOXELS="${MIN_VOXELS:-10}"
NODE_MASK_MODE="${NODE_MASK_MODE:-final}"
PROTECT_ROI_LABELS="${PROTECT_ROI_LABELS:-108}"
MIN_VOXELS_PROTECT="${MIN_VOXELS_PROTECT:-1}"
PROTECT_USE_UNMASKED="${PROTECT_USE_UNMASKED:-1}"
NODE_MASK_DILATE="${NODE_MASK_DILATE:-0}"
SKIP_TCK2CONNECTOME="${SKIP_TCK2CONNECTOME:-0}"

AW_BASH="${ANAT_DIR}/${SUBJ}_aw"
QC_HOST="${DWI_DIR}/align_aw"
CONN_HOST="${DWI_DIR}/connectome"
TRACKS="${DWI_DIR}/tracks_${N_SELECT}.tck"
LOG="${LOG_DIR}/09_connectome_${ATLAS}_$(date +%Y%m%d_%H%M%S).log"

if [ ! -d "${AW_BASH}" ]; then
  echo "ERROR: 缺少 AW" >&2
  exit 1
fi
if [ ! -f "${QC_HOST}/t12dwi.aff12.1D" ] || [ ! -f "${QC_HOST}/mean_b0_reor.nii.gz" ]; then
  echo "ERROR: 请先跑 06_dwi_qc_aw.sh" >&2
  exit 1
fi
if [ ! -f "${TRACKS}" ] && [ "${SKIP_TCK2CONNECTOME}" != "1" ]; then
  echo "ERROR: 缺少 ${TRACKS}（先跑 07，或设 N_SELECT 一致）" >&2
  exit 1
fi
if [ ! -f "${DWI_DIR}/dti_fa.mif" ] || [ ! -f "${DWI_DIR}/dwi_mask.mif" ]; then
  echo "ERROR: 请先跑 05_dwi_mrtrix.sh" >&2
  exit 1
fi

mkdir -p "${CONN_HOST}"

{
  echo "== 09 connectome ${SUBJ} ${SES} =="
  echo "图谱: ${ATLAS} (CHARM level=${ATLAS_LEVEL})"
  echo "轨迹: tracks_${N_SELECT}.tck"
  echo "node_mask_mode: ${NODE_MASK_MODE}"
  echo "输出: ${CONN_HOST}"
} | tee "${LOG}"

echo "[1/6] 图谱 → DWI reor ..." | tee -a "${LOG}"
docker_afni bash -lc "
set -euo pipefail
export OMP_NUM_THREADS=\${OMP_NUM_THREADS:-8}

AW=/opt/out/anat_aw/\${SUBJ}_aw
QC=/opt/out/dwi/align_aw
CONN=/opt/out/dwi/connectome
ATLAS=${ATLAS}
ATLAS_LEVEL=${ATLAS_LEVEL}
mkdir -p \${CONN}

if [ \"\${ATLAS}\" = \"CHARM\" ]; then
  ATLAS_T1=\$(ls \${AW}/CHARM_in_*_anat.nii.gz | head -1)
  3dTcat -overwrite -prefix \${CONN}/atlas_t1.nii.gz \"\${ATLAS_T1}[\${ATLAS_LEVEL}]\"
elif [ \"\${ATLAS}\" = \"D99\" ]; then
  ATLAS_T1=\$(ls \${AW}/D99_in_*_anat.nii.gz | head -1)
  3dcopy -overwrite \${ATLAS_T1} \${CONN}/atlas_t1.nii.gz
else
  echo \"ERROR: ATLAS 须为 D99 或 CHARM\" >&2
  exit 1
fi

3dAllineate -overwrite \
  -base \${QC}/mean_b0_reor.nii.gz \
  -source \${CONN}/atlas_t1.nii.gz \
  -1Dmatrix_apply \${QC}/t12dwi.aff12.1D \
  -prefix \${CONN}/nodes_reor.nii.gz \
  -master BASE -final NN

3dinfo -labeltable \${CONN}/atlas_t1.nii.gz > \${CONN}/atlas_labeltable.txt 2>/dev/null || true
3dBrickStat -min -max -non-zero \${CONN}/nodes_reor.nii.gz | tee \${CONN}/nodes_reor_stats.txt
" 2>&1 | tee -a "${LOG}"

echo "[2/6] reor → MRtrix 轨迹空间 (mode=${NODE_MASK_MODE})..." | tee -a "${LOG}"
docker_mrtrix bash -c "
set -euo pipefail
CONN=/opt/out/dwi/connectome
DWI=/opt/out/dwi
QC=\${DWI}/align_aw
NODE_MASK_MODE=${NODE_MASK_MODE}
NODE_MASK_DILATE=${NODE_MASK_DILATE}

mrconvert \${DWI}/mean_b0.mif \${CONN}/mean_b0.mif -force
mrconvert \${QC}/mean_b0_reor.nii.gz \${CONN}/mean_b0_reor.mif -force
mrregister \${CONN}/mean_b0.mif \${CONN}/mean_b0_reor.mif \
  -type rigid -rigid \${CONN}/b0_to_reor.txt -force

grep -v '^#' \${CONN}/b0_to_reor.txt > \${CONN}/b0_to_reor_mat.txt
transformcalc \${CONN}/b0_to_reor_mat.txt invert \${CONN}/b0_to_orig.txt -force

mrconvert \${CONN}/nodes_reor.nii.gz \${CONN}/nodes_reor_int.mif -datatype uint32 -force
mrconvert \${QC}/dwi_mask_reor.nii.gz \${CONN}/mask_reor.mif -datatype uint8 -force

if [ \"\${NODE_MASK_MODE}\" = \"legacy\" ]; then
  mrcalc \${CONN}/nodes_reor_int.mif \${CONN}/mask_reor.mif -mult \
    \${CONN}/nodes_reor_masked.mif -datatype uint32 -force
  mrtransform \${CONN}/nodes_reor_masked.mif \
    -linear \${CONN}/b0_to_orig.txt \
    \${CONN}/nodes_dwi_unmasked.mif \
    -template \${DWI}/mean_b0.mif \
    -interp nearest -datatype uint32 -force
else
  mrtransform \${CONN}/nodes_reor_int.mif \
    -linear \${CONN}/b0_to_orig.txt \
    \${CONN}/nodes_dwi_unmasked.mif \
    -template \${DWI}/mean_b0.mif \
    -interp nearest -datatype uint32 -force
  mrcalc \${CONN}/nodes_reor_int.mif \${CONN}/mask_reor.mif -mult \
    \${CONN}/nodes_reor_masked.mif -datatype uint32 -force
fi

if [ \"\${NODE_MASK_DILATE}\" -gt 0 ] 2>/dev/null; then
  mrfilter \${DWI}/dwi_mask.mif dilate \
    -npass \${NODE_MASK_DILATE} \${CONN}/nodes_assign_mask.mif -force
else
  mrconvert \${DWI}/dwi_mask.mif \${CONN}/nodes_assign_mask.mif -force
fi

mrcalc \${CONN}/nodes_dwi_unmasked.mif \${CONN}/nodes_assign_mask.mif -mult \
  \${CONN}/nodes_dwi_masked.mif -datatype uint32 -force

mrconvert \${CONN}/nodes_dwi_unmasked.mif \${CONN}/nodes_dwi_unmasked.nii.gz -force
mrconvert \${CONN}/nodes_dwi_masked.mif \${CONN}/nodes_dwi_masked.nii.gz -force
echo \"node_mask_mode=\${NODE_MASK_MODE}\" > \${CONN}/node_mask_mode.txt
mrstats \${CONN}/nodes_dwi_masked.mif -mask \${DWI}/dwi_mask.mif \
  > \${CONN}/nodes_track_stats.txt
" 2>&1 | tee -a "${LOG}"

echo "[3/6] ROI 重编号 ..." | tee -a "${LOG}"
PY_RENUMBER="$(win_py_path "${SCRIPT_DIR}/09_connectome_renumber.py")"
CONN_HOST_PY="$(win_py_path "${CONN_HOST}")"
# Windows/Git Bash：优先 python，其次 python3 / Anaconda
if command -v python >/dev/null 2>&1; then
  PYTHON_BIN=python
elif command -v python3 >/dev/null 2>&1; then
  PYTHON_BIN=python3
elif [ -x "/f/Pydata/anacondai/python.exe" ]; then
  PYTHON_BIN="/f/Pydata/anacondai/python.exe"
else
  echo "ERROR: 找不到 python/python3" >&2
  exit 1
fi
"${PYTHON_BIN}" "${PY_RENUMBER}" \
  "${CONN_HOST_PY}" \
  --min-voxels "${MIN_VOXELS}" \
  --min-voxels-protect "${MIN_VOXELS_PROTECT}" \
  --protect-labels "${PROTECT_ROI_LABELS}" \
  --protect-use-unmasked "${PROTECT_USE_UNMASKED}" \
  2>&1 | tee -a "${LOG}"

if [ "${SKIP_TCK2CONNECTOME}" = "1" ]; then
  echo "==== 节点预览完成（跳过 tck2connectome）====" | tee -a "${LOG}"
  exit 0
fi

echo "[4/6] tck2connectome ..." | tee -a "${LOG}"
docker_mrtrix mrconvert \
  "/opt/out/dwi/connectome/nodes.nii.gz" \
  "/opt/out/dwi/connectome/nodes.mif" \
  -datatype uint32 -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tck2connectome \
  "/opt/out/dwi/tracks_${N_SELECT}.tck" \
  "/opt/out/dwi/connectome/nodes.mif" \
  "/opt/out/dwi/connectome/connectome_count.csv" \
  -assignment_radial_search "${RADIAL_SEARCH}" \
  -symmetric -zero_diagonal \
  -out_assignments "/opt/out/dwi/connectome/assignments.txt" \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tck2connectome \
  "/opt/out/dwi/tracks_${N_SELECT}.tck" \
  "/opt/out/dwi/connectome/nodes.mif" \
  "/opt/out/dwi/connectome/connectome_length.csv" \
  -scale_length -stat_edge sum \
  -assignment_radial_search "${RADIAL_SEARCH}" \
  -symmetric -zero_diagonal \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tcksample \
  "/opt/out/dwi/tracks_${N_SELECT}.tck" \
  "/opt/out/dwi/dti_fa.mif" \
  "/opt/out/dwi/connectome/mean_fa_per_streamline.csv" \
  -stat_tck mean -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tcksample \
  "/opt/out/dwi/tracks_${N_SELECT}.tck" \
  "/opt/out/dwi/dti_md.mif" \
  "/opt/out/dwi/connectome/mean_md_per_streamline.csv" \
  -stat_tck mean -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tck2connectome \
  "/opt/out/dwi/tracks_${N_SELECT}.tck" \
  "/opt/out/dwi/connectome/nodes.mif" \
  "/opt/out/dwi/connectome/connectome_fa.csv" \
  -scale_file "/opt/out/dwi/connectome/mean_fa_per_streamline.csv" \
  -stat_edge mean \
  -assignment_radial_search "${RADIAL_SEARCH}" \
  -symmetric -zero_diagonal \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tck2connectome \
  "/opt/out/dwi/tracks_${N_SELECT}.tck" \
  "/opt/out/dwi/connectome/nodes.mif" \
  "/opt/out/dwi/connectome/connectome_md.csv" \
  -scale_file "/opt/out/dwi/connectome/mean_md_per_streamline.csv" \
  -stat_edge mean \
  -assignment_radial_search "${RADIAL_SEARCH}" \
  -symmetric -zero_diagonal \
  -force 2>&1 | tee -a "${LOG}"

echo "[5/6] 摘要 ..." | tee -a "${LOG}"
"${PYTHON_BIN}" - "$(win_py_path "${CONN_HOST}/connectome_count.csv")" <<'PY' 2>&1 | tee "${CONN_HOST}/connectome_summary.txt" | tee -a "${LOG}"
import sys
from pathlib import Path
import numpy as np

m = np.loadtxt(Path(sys.argv[1]), delimiter=",")
n = m.shape[0]
iu = np.triu_indices(n, k=1)
edges = m[iu]
pos = edges[edges > 0]
print(f"matrix_shape: {m.shape}")
print(f"nodes: {n}")
print(f"nonzero_edges: {pos.size}")
print(f"streamline_assignments_sum: {edges.sum():.1f}")
print(f"edge_mean_nonzero: {pos.mean():.3f}" if pos.size else "edge_mean_nonzero: nan")
print(f"edge_max: {edges.max():.1f}")
print(f"density: {pos.size / edges.size:.4f}" if edges.size else "density: nan")
strength = m.sum(axis=1)
print(f"strength_mean: {strength.mean():.2f}")
if strength.size:
    imax = int(strength.argmax()) + 1
    print(f"strength_max_node: {imax} ({strength.max():.1f})")
PY

echo "[6/6] QC 图 ..." | tee -a "${LOG}"
if [ "${SKIP_CONNECTOME_QC:-0}" != "1" ] && [ -f "${SCRIPT_DIR}/qc_connectome.py" ]; then
  "${PYTHON_BIN}" "$(win_py_path "${SCRIPT_DIR}/qc_connectome.py")" \
    --connectome "$(win_py_path "${CONN_HOST}/connectome_count.csv")" \
    --nodes "$(win_py_path "${CONN_HOST}/nodes.nii.gz")" \
    --fa "$(win_py_path "${DWI_DIR}/dti_fa.nii.gz")" \
    --labels "$(win_py_path "${CONN_HOST}/nodes_labels.tsv")" \
    --title "p4 ${SUBJ} ${SES} ${ATLAS}" \
    --out "$(win_py_path "${CONN_HOST}/qc_connectome.png")" \
    2>&1 | tee -a "${LOG}" || echo "[WARN] QC 图失败" | tee -a "${LOG}"
fi

{
  echo "==== 09 connectome 完成 $(date) ===="
  echo "产物: ${CONN_HOST}"
  cat "${CONN_HOST}/connectome_summary.txt"
} | tee -a "${LOG}"
