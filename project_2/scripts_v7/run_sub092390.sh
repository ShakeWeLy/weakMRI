#!/usr/bin/env bash
# sub-092390：全 pipeline — connectome 相似性 + PrCO 子网络纵向（含 SC 比例）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"

SUBJ_ROOT="${SUBJ_ROOT:-e:/MRI/project_2_v6/sub-092390}"
REF_SESSION="${REF_SESSION:-ses-01}"
SESSIONS="${SESSIONS:-ses-01 ses-02 ses-03 ses-04 ses-05 ses-06 ses-09}"

echo "==== 1/3 compare_prco_edges（FC/SC 边表）===="
python "${PROJ}/scripts_v6/compare_prco_edges.py" \
  --subj-root "${SUBJ_ROOT}" \
  --sessions ${SESSIONS} \
  --out "${SUBJ_ROOT}/prco_edge_compare"

echo "==== 2/3 connectome_multises_similarity（全 D99 session 相似性）===="
python "${SCRIPT_DIR}/connectome_multises_similarity.py" \
  --subj-root "${SUBJ_ROOT}" \
  --sessions ${SESSIONS} \
  --ref-session "${REF_SESSION}"

echo "==== 3/4 prco_subnetwork_longitudinal（SC 比例 + 合并图）===="
python "${SCRIPT_DIR}/prco_subnetwork_longitudinal.py" \
  --subj-root "${SUBJ_ROOT}" \
  --sessions ${SESSIONS} \
  --ref-session "${REF_SESSION}"

echo "==== 4/5 motor_roi_longitudinal（F1/F2/F4/F5 + PrCO）===="
python "${SCRIPT_DIR}/motor_roi_longitudinal.py" \
  --subj-root "${SUBJ_ROOT}" \
  --sessions ${SESSIONS} \
  --ref-session "${REF_SESSION}"

echo "==== 5/6 motor_roi_dti_longitudinal（完整脑区 FA/MD/RD）===="
python "${SCRIPT_DIR}/motor_roi_dti_longitudinal.py" \
  --subj-root "${SUBJ_ROOT}" \
  --sessions ${SESSIONS} \
  --ref-session "${REF_SESSION}"

echo "==== 6/7 motor_roi_reho_longitudinal（完整脑区 ReHo/fALFF/ALFF）===="
python "${SCRIPT_DIR}/motor_roi_reho_longitudinal.py" \
  --subj-root "${SUBJ_ROOT}" \
  --sessions ${SESSIONS} \
  --ref-session "${REF_SESSION}"

echo "==== 7/8 motor_roi_longitudinal_corr（ROI×ROI 纵向共变矩阵）===="
python "${SCRIPT_DIR}/motor_roi_longitudinal_corr.py" \
  --subj-root "${SUBJ_ROOT}"

echo "==== 8/8 motor_roi_group_fc_sc_sessions（13 ROI + 无 PrCO，FC/SC 拼图 + 共用色条）===="
python "${SCRIPT_DIR}/motor_roi_group_fc_sc_sessions.py" \
  --subj-root "${SUBJ_ROOT}" \
  --sessions ses-01 ses-02 ses-09

echo "完成:"
echo "  ${SUBJ_ROOT}/connectome_multises/"
echo "  ${SUBJ_ROOT}/prco_edge_compare/"
echo "  ${SUBJ_ROOT}/prco_subnetwork_long/"
echo "  ${SUBJ_ROOT}/motor_roi_long/"
echo "  ${SUBJ_ROOT}/motor_roi_dti/"
echo "  ${SUBJ_ROOT}/motor_roi_reho/"
echo "  ${SUBJ_ROOT}/motor_roi_long_corr/"
echo "  ${SUBJ_ROOT}/motor_roi_long/group_sessions/"
