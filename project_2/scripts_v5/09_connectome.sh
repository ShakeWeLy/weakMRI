#!/usr/bin/env bash
# V5 猴脑结构性连接组（structural connectome）
#
# 依赖: 02_animal_warper, 05_dwi_mrtrix, 06_dwi_qc_aw, 07_tractography
#
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v5/09_connectome.sh
#
# 流程:
#   1) AW 图谱 (D99/CHARM) → DWI reor 空间（复用 06 的 t12dwi）
#   2) 刚性变换 reor → MRtrix 轨迹空间（与 07 tracks 同网格）
#   3) 掩膜 + 连续 ROI 重编号
#   4) tck2connectome: 纤维数 / 长度 / FA / MD
#   5) Python QC 可视化
#
# 环境变量:
#   ATLAS=D99|CHARM     默认 D99
#   ATLAS_LEVEL=0       CHARM 子层（0=脑叶）
#   N_SELECT=1000000    与 07_tractography 一致
#   RADIAL_SEARCH=2     端点径向搜索半径 (mm)
#   MIN_VOXELS=10       过小 ROI 丢弃阈值
#   NODE_MASK_MODE=final|legacy
#                       final=先变换到 MRtrix 网格再乘 dwi_mask（推荐，保留小 ROI）
#                       legacy=reor 先乘 mask 再变换（旧行为）
#   PROTECT_ROI_LABELS=108   D99 标签，低于 MIN_VOXELS 时仍保留（阈值见 MIN_VOXELS_PROTECT）
#   MIN_VOXELS_PROTECT=1
#   PROTECT_USE_UNMASKED=1   保护 ROI 在 dwi_mask 后为空时，回退用 nodes_dwi_unmasked 体素
#   NODE_MASK_DILATE=0       节点赋 mask 前对 dwi_mask 膨胀体素层数（0=不膨胀）
#   SKIP_TCK2CONNECTOME=1    仅重建节点（步骤 1–3），不跑 tck2connectome
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

ATLAS="${ATLAS:-D99}"
ATLAS_LEVEL="${ATLAS_LEVEL:-0}"
N_SELECT="${N_SELECT:-1000000}"
RADIAL_SEARCH="${RADIAL_SEARCH:-2}"
MIN_VOXELS="${MIN_VOXELS:-10}"
NODE_MASK_MODE="${NODE_MASK_MODE:-final}"
PROTECT_ROI_LABELS="${PROTECT_ROI_LABELS:-108}"
MIN_VOXELS_PROTECT="${MIN_VOXELS_PROTECT:-1}"
PROTECT_USE_UNMASKED="${PROTECT_USE_UNMASKED:-1}"
NODE_MASK_DILATE="${NODE_MASK_DILATE:-0}"
SKIP_TCK2CONNECTOME="${SKIP_TCK2CONNECTOME:-0}"

AW_DIR="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw"
DWI_OUT="${OUT_HOST}/${SUBJ}/${SES}/dwi"
QC_HOST="${DWI_OUT}/align_aw"
CONN_HOST="${DWI_OUT}/connectome"
TRACKS="${DWI_OUT}/tracks_${N_SELECT}.tck"
LOG="${CONN_HOST}/run.log"

if [ ! -d "${AW_DIR}" ]; then
  echo "ERROR: 请先运行 scripts_v3/02_animal_warper.sh" >&2
  exit 1
fi
if [ ! -f "${QC_HOST}/t12dwi.aff12.1D" ] || [ ! -f "${QC_HOST}/mean_b0_reor.nii.gz" ]; then
  echo "ERROR: 请先运行 scripts_v5/06_dwi_qc_aw.sh" >&2
  exit 1
fi
if [ ! -f "${TRACKS}" ] && [ "${SKIP_TCK2CONNECTOME}" != "1" ]; then
  echo "ERROR: 请先运行 scripts_v5/07_tractography.sh（缺少 ${TRACKS}）" >&2
  exit 1
fi
if [ ! -f "${DWI_OUT}/dti_fa.mif" ] || [ ! -f "${DWI_OUT}/dwi_mask.mif" ]; then
  echo "ERROR: 请先运行 scripts_v5/05_dwi_mrtrix.sh" >&2
  exit 1
fi

mkdir -p "${CONN_HOST}"

{
  echo "== V5 connectome ${SUBJ} ${SES} =="
  echo "时间: $(date)"
  echo "图谱: ${ATLAS} (CHARM level=${ATLAS_LEVEL})"
  echo "轨迹: tracks_${N_SELECT}.tck"
  echo "radial_search: ${RADIAL_SEARCH} mm"
  echo "min_voxels: ${MIN_VOXELS}"
  echo "node_mask_mode: ${NODE_MASK_MODE}"
  echo "protect_roi_labels: ${PROTECT_ROI_LABELS} (min=${MIN_VOXELS_PROTECT}, unmasked_fallback=${PROTECT_USE_UNMASKED})"
  echo "node_mask_dilate: ${NODE_MASK_DILATE}"
  echo "skip_tck2connectome: ${SKIP_TCK2CONNECTOME}"
  echo "输出: ${CONN_HOST}"
} | tee "${LOG}"

echo "[1/6] 图谱 → DWI reor 空间（复用 06 的 t12dwi 仿射）..." | tee -a "${LOG}"

docker_afni \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc "
set -euo pipefail
export OMP_NUM_THREADS=\${OMP_NUM_THREADS:-8}

AW=/opt/workspace/${AW_REL}/${SUBJ}_aw
QC=/opt/workspace/${DWI_REL}/align_aw
CONN=/opt/workspace/${DWI_REL}/connectome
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
  echo \"ERROR: ATLAS 须为 D99 或 CHARM，当前=\${ATLAS}\" >&2
  exit 1
fi

echo \"atlas_t1=\${ATLAS_T1}\"

3dAllineate -overwrite \
  -base \${QC}/mean_b0_reor.nii.gz \
  -source \${CONN}/atlas_t1.nii.gz \
  -1Dmatrix_apply \${QC}/t12dwi.aff12.1D \
  -prefix \${CONN}/nodes_reor.nii.gz \
  -master BASE -final NN

3dinfo -labeltable \${CONN}/atlas_t1.nii.gz > \${CONN}/atlas_labeltable.txt 2>/dev/null || true

echo \"nodes in reor space:\"
3dBrickStat -min -max -non-zero \${CONN}/nodes_reor.nii.gz | tee \${CONN}/nodes_reor_stats.txt
" 2>&1 | tee -a "${LOG}"

echo "[2/6] reor → MRtrix 轨迹空间（mrregister + mrtransform, mode=${NODE_MASK_MODE}）..." | tee -a "${LOG}"

docker_mrtrix bash -c "
set -euo pipefail
CONN=/opt/workspace/${DWI_REL}/connectome
DWI=/opt/workspace/${DWI_REL}
QC=\${DWI}/align_aw
NODE_MASK_MODE=${NODE_MASK_MODE}
NODE_MASK_DILATE=${NODE_MASK_DILATE}
PROTECT_USE_UNMASKED=${PROTECT_USE_UNMASKED}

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
  echo \"node_mask_mode=final: 跳过 reor 预 mask，仅在 MRtrix 空间乘 dwi_mask\"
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
  > /opt/workspace/${DWI_REL}/connectome/nodes_track_stats.txt
" 2>&1 | tee -a "${LOG}"

echo "[3/6] ROI 标准化（连续编号 + 过小 ROI 过滤 + 审计）..." | tee -a "${LOG}"

PY_RENUMBER="$(win_py_path "${SCRIPT_DIR}/09_connectome_renumber.py")"
CONN_HOST_PY="$(win_py_path "${CONN_HOST}")"

python "${PY_RENUMBER}" \
  "${CONN_HOST_PY}" \
  --min-voxels "${MIN_VOXELS}" \
  --min-voxels-protect "${MIN_VOXELS_PROTECT}" \
  --protect-labels "${PROTECT_ROI_LABELS}" \
  --protect-use-unmasked "${PROTECT_USE_UNMASKED}" \
  2>&1 | tee -a "${LOG}"

if [ "${SKIP_TCK2CONNECTOME}" = "1" ]; then
  {
    echo
    echo "==== connectome 节点预览完成（跳过 tck2connectome）$(date) ===="
    echo "产物: ${CONN_HOST}/nodes.nii.gz nodes_labels.tsv roi_voxel_audit.tsv"
    echo "验证: python ${SCRIPT_DIR}/09_connectome_renumber.py ${CONN_HOST} --audit-only"
  } | tee -a "${LOG}"
  exit 0
fi

echo "[4/6] tck2connectome（纤维数 / 长度 / FA / MD）..." | tee -a "${LOG}"

docker_mrtrix mrconvert \
  "/opt/workspace/${DWI_REL}/connectome/nodes.nii.gz" \
  "/opt/workspace/${DWI_REL}/connectome/nodes.mif" \
  -datatype uint32 -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tck2connectome \
  "/opt/workspace/${DWI_REL}/tracks_${N_SELECT}.tck" \
  "/opt/workspace/${DWI_REL}/connectome/nodes.mif" \
  "/opt/workspace/${DWI_REL}/connectome/connectome_count.csv" \
  -assignment_radial_search "${RADIAL_SEARCH}" \
  -symmetric -zero_diagonal \
  -out_assignments "/opt/workspace/${DWI_REL}/connectome/assignments.txt" \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tck2connectome \
  "/opt/workspace/${DWI_REL}/tracks_${N_SELECT}.tck" \
  "/opt/workspace/${DWI_REL}/connectome/nodes.mif" \
  "/opt/workspace/${DWI_REL}/connectome/connectome_length.csv" \
  -scale_length -stat_edge sum \
  -assignment_radial_search "${RADIAL_SEARCH}" \
  -symmetric -zero_diagonal \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tcksample \
  "/opt/workspace/${DWI_REL}/tracks_${N_SELECT}.tck" \
  "/opt/workspace/${DWI_REL}/dti_fa.mif" \
  "/opt/workspace/${DWI_REL}/connectome/mean_fa_per_streamline.csv" \
  -stat_tck mean -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tcksample \
  "/opt/workspace/${DWI_REL}/tracks_${N_SELECT}.tck" \
  "/opt/workspace/${DWI_REL}/dti_md.mif" \
  "/opt/workspace/${DWI_REL}/connectome/mean_md_per_streamline.csv" \
  -stat_tck mean -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tck2connectome \
  "/opt/workspace/${DWI_REL}/tracks_${N_SELECT}.tck" \
  "/opt/workspace/${DWI_REL}/connectome/nodes.mif" \
  "/opt/workspace/${DWI_REL}/connectome/connectome_fa.csv" \
  -scale_file "/opt/workspace/${DWI_REL}/connectome/mean_fa_per_streamline.csv" \
  -stat_edge mean \
  -assignment_radial_search "${RADIAL_SEARCH}" \
  -symmetric -zero_diagonal \
  -force 2>&1 | tee -a "${LOG}"

docker_mrtrix tck2connectome \
  "/opt/workspace/${DWI_REL}/tracks_${N_SELECT}.tck" \
  "/opt/workspace/${DWI_REL}/connectome/nodes.mif" \
  "/opt/workspace/${DWI_REL}/connectome/connectome_md.csv" \
  -scale_file "/opt/workspace/${DWI_REL}/connectome/mean_md_per_streamline.csv" \
  -stat_edge mean \
  -assignment_radial_search "${RADIAL_SEARCH}" \
  -symmetric -zero_diagonal \
  -force 2>&1 | tee -a "${LOG}"

echo "[5/6] 连接组摘要..." | tee -a "${LOG}"

python - "${CONN_HOST}/connectome_count.csv" <<'PY' 2>&1 | tee "${CONN_HOST}/connectome_summary.txt" | tee -a "${LOG}"
import sys
from pathlib import Path

import numpy as np

p = Path(sys.argv[1])
m = np.loadtxt(p, delimiter=",")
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

echo "[6/6] Python QC 可视化..." | tee -a "${LOG}"

if [ "${SKIP_CONNECTOME_QC:-0}" = "1" ]; then
  echo "[跳过] QC（SKIP_CONNECTOME_QC=1）" | tee -a "${LOG}"
else
  PY_QC="$(win_py_path "${SCRIPT_DIR}/qc_connectome.py")"
  python "${PY_QC}" \
    --connectome "$(win_py_path "${CONN_HOST}/connectome_count.csv")" \
    --nodes "$(win_py_path "${CONN_HOST}/nodes.nii.gz")" \
    --fa "$(win_py_path "${DWI_OUT}/dti_fa.nii.gz")" \
    --labels "$(win_py_path "${CONN_HOST}/nodes_labels.tsv")" \
    --title "V5 ${SUBJ} ${SES} ${ATLAS}" \
    --out "$(win_py_path "${CONN_HOST}/qc_connectome.png")" \
    2>&1 | tee -a "${LOG}" || echo "[WARN] QC 图失败（connectome 矩阵已写出）" | tee -a "${LOG}"
fi

{
  echo
  echo "==== connectome 完成 $(date) ===="
  echo "产物目录: ${CONN_HOST}"
  echo "  nodes.mif / nodes.nii.gz       DWI 空间 ROI（连续编号）"
  echo "  nodes_labels.tsv               node_id ↔ 原始标签 ↔ 名称"
  echo "  connectome_count.csv           纤维条数矩阵"
  echo "  connectome_length.csv          纤维长度加权矩阵"
  echo "  connectome_fa.csv              边平均 FA"
  echo "  connectome_md.csv              边平均 MD"
  echo "  mean_fa_per_streamline.csv     每条纤维平均 FA"
  echo "  mean_md_per_streamline.csv     每条纤维平均 MD"
  echo "  assignments.txt                每条纤维起止 ROI"
  echo "  qc_connectome.png              QC 图"
  echo "  connectome_summary.txt         网络摘要"
} | tee -a "${LOG}"

cat "${CONN_HOST}/connectome_summary.txt"
