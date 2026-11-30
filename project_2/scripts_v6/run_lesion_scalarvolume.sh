#!/usr/bin/env bash
# 新版病灶：Slicer ScalarVolume DICOM（画在各 session 自己的 T1 上）
# → 各 session 自己的 AW → NMT → CHARM/D99 汇总
#
#   bash scripts_v6/run_lesion_scalarvolume.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJ}"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

# Windows Python 需要盘符路径；避免 /f/... 被变成 \f\...
if command -v cygpath >/dev/null 2>&1; then
  PROJ_WIN="$(cygpath -m "${PROJ}")"
else
  PROJ_WIN="${PROJ}"
fi

SUBJ="${SUBJ:-sub-092390}"
OUT_ROOT="${OUT_ROOT:-output_v6}"
OUT_HOST="${OUT_HOST:-e:/MRI/project_2_v6}"
export SUBJ OUT_ROOT OUT_HOST MSYS_NO_PATHCONV=1
# 与本管线 AW/nsu 朝向约定一致（缺省 RIP）
SESSION_ORIENT_REFIT="${SESSION_ORIENT_REFIT:-RIP}"
export SESSION_ORIENT_REFIT

ROOT_OUT="${OUT_HOST}/${SUBJ}/lesion_nmt"
mkdir -p "${ROOT_OUT}" "${OUT_HOST}/${SUBJ}/logs"
LOG="${OUT_HOST}/${SUBJ}/logs/lesion_sv_$(date +%Y%m%d_%H%M%S).log"

# 几何匹配（IPP↔T1 origin）：ses-04 有两个副本，取较新 ScalarVolume_53
# ScalarVolume_33 同为 ses-04 旧稿，跳过
declare -A SV_MAP=(
  [ses-02]=ScalarVolume_43
  [ses-03]=ScalarVolume_23
  [ses-04]=ScalarVolume_53
  [ses-05]=ScalarVolume_13
  [ses-06]=ScalarVolume_63
  [ses-09]=ScalarVolume_73
)
SESSIONS="${SESSIONS:-ses-02 ses-03 ses-04 ses-05 ses-06 ses-09}"

{
  echo "==== lesion ScalarVolume → per-ses AW → NMT ===="
  echo "subj=${SUBJ}"
  echo "sessions=${SESSIONS}"
  echo "NOTE: 新 mask 画在各 session 自己的 T1；用各自 AW 变到 NMT"
  echo "ses-04 使用 ScalarVolume_53（跳过同几何的 ScalarVolume_33）"
} | tee "${LOG}"

resolve_t1_for_ses() {
  local ses=$1
  local anat="${PROJ}/data/${SUBJ}/${ses}/anat"
  if [ -f "${anat}/${SUBJ}_${ses}_T1w.nii.gz" ]; then
    echo "${anat}/${SUBJ}_${ses}_T1w.nii.gz"
  elif [ -f "${anat}/${SUBJ}_${ses}_run-01_T1w.nii.gz" ]; then
    echo "${anat}/${SUBJ}_${ses}_run-01_T1w.nii.gz"
  else
    ls "${anat}"/${SUBJ}_${ses}*T1w.nii.gz 2>/dev/null | grep -v '/[.]_' | grep -v '/._' | head -1
  fi
}

echo "==== 1) DICOM → NIfTI + 拷到 session 目录 ====" | tee -a "${LOG}"
for SES in ${SESSIONS}; do
  SV="${SV_MAP[$SES]:-}"
  [ -n "${SV}" ] || { echo "ERROR: 无映射 ${SES}" | tee -a "${LOG}"; exit 1; }
  DICOM_DIR="${PROJ_WIN}/data/${SV}"
  [ -d "${PROJ}/data/${SV}" ] || { echo "ERROR: 缺少 ${PROJ}/data/${SV}" | tee -a "${LOG}"; exit 1; }
  T1="$(resolve_t1_for_ses "${SES}")"
  [ -n "${T1}" ] && [ -f "${T1}" ] || { echo "ERROR: 无 T1 ${SES}" | tee -a "${LOG}"; exit 1; }
  AW_DIR="${OUT_HOST}/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw"
  [ -d "${AW_DIR}" ] || { echo "ERROR: 缺少 AW ${AW_DIR}" | tee -a "${LOG}"; exit 1; }

  mkdir -p "${ROOT_OUT}/${SES}"
  RAW_NII="${ROOT_OUT}/${SES}/lesion_from_sv_raw.nii.gz"
  python scripts_v6/dicom_mask_to_nii.py \
    --dicom-dir "${DICOM_DIR}" \
    --out "${RAW_NII}" | tee -a "${LOG}"

  # 保存到 data，便于复查（覆盖旧 nrrd 流程输入的旁路 nii）
  short="${SES#ses-}"
  DEST_DATA="${PROJ}/data/${SUBJ}/${SES}/ses${short}_mask_t1_from_sv.nii.gz"
  cp -f "${RAW_NII}" "${DEST_DATA}"
  echo "${SES}: ${SV} -> ${DEST_DATA} (T1=$(basename "${T1}"))" | tee -a "${LOG}"
done

echo "==== 2) 各 session AW → NMT ====" | tee -a "${LOG}"
docker_afni \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
OUT=/opt/workspace/'"${OUT_ROOT}"'/'"${SUBJ}"'/lesion_nmt
NMT=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
BASE=${NMT}/NMT_v2.1_sym_05mm_SS.nii.gz
SESSIONS="'"${SESSIONS}"'"
SESSION_ORIENT_REFIT="'"${SESSION_ORIENT_REFIT}"'"

# 图谱：优先用 ses-09 AW 的 CHARM/D99（NMT 空间同一份）
AW9=/opt/workspace/'"${OUT_ROOT}"'/'"${SUBJ}"'/ses-09/anat_aw/'"${SUBJ}"'_aw
CHARM=$(ls ${AW9}/CHARM_in_NMT*.nii.gz | head -1)
cp -f ${CHARM} ${OUT}/CHARM_in_NMT.nii.gz
3dTcat -overwrite -prefix ${OUT}/CHARM_L0_nmt.nii.gz "${CHARM}[0]"
3dTcat -overwrite -prefix ${OUT}/CHARM_L2_nmt.nii.gz "${CHARM}[2]"
3dinfo -labeltable ${CHARM} > ${OUT}/charm_labeltable.txt 2>/dev/null || true
if [ -f ${AW9}/D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz ]; then
  cp -f ${AW9}/D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz ${OUT}/D99_in_NMT.nii.gz
fi
3dinfo -labeltable ${OUT}/D99_in_NMT.nii.gz > ${OUT}/d99_labeltable.txt 2>/dev/null || true

reorient_nn() {
  local in=$1 out=$2 stem=$3
  3dWarp -overwrite -deoblique -prefix ${stem}_deob.nii.gz "${in}"
  3dcalc -overwrite -a ${stem}_deob.nii.gz -expr "step(a-0.5)" -prefix ${stem}_deob_bin.nii.gz
  3dresample -overwrite -orient LPI -prefix ${stem}_lpi.nii.gz -input ${stem}_deob_bin.nii.gz
  if [ -n "${SESSION_ORIENT_REFIT}" ]; then
    rm -f ${stem}_refit.nii.gz
    3dcopy ${stem}_lpi.nii.gz ${stem}_refit.nii.gz
    3drefit -orient ${SESSION_ORIENT_REFIT} ${stem}_refit.nii.gz
    3dresample -overwrite -orient LPI -prefix ${stem}_out.nii.gz -input ${stem}_refit.nii.gz
  else
    3dcopy -overwrite ${stem}_lpi.nii.gz ${stem}_out.nii.gz
  fi
  3dcalc -overwrite -a ${stem}_out.nii.gz -expr "step(a-0.5)" -prefix "${out}"
}

for SES in ${SESSIONS}; do
  echo "==== warp ${SES} (own AW) ===="
  AW=/opt/workspace/'"${OUT_ROOT}"'/'"${SUBJ}"'/${SES}/anat_aw/'"${SUBJ}"'_aw
  short=${SES#ses-}
  # T1 路径
  if [ -f /opt/workspace/data/'"${SUBJ}"'/${SES}/anat/'"${SUBJ}"'_${SES}_T1w.nii.gz ]; then
    T1=/opt/workspace/data/'"${SUBJ}"'/${SES}/anat/'"${SUBJ}"'_${SES}_T1w.nii.gz
  else
    T1=$(ls /opt/workspace/data/'"${SUBJ}"'/${SES}/anat/'"${SUBJ}"'_${SES}*T1w.nii.gz | grep -v "/[.]_" | head -1)
  fi
  AFF=$(ls ${AW}/*_composite_linear_to_template.1D | head -1)
  NLW=$(ls ${AW}/*_shft_WARP.nii.gz | head -1)
  NSU=$(ls ${AW}/*_nsu.nii.gz | grep -v warp | head -1)
  IN=${OUT}/${SES}/lesion_from_sv_raw.nii.gz
  W=${OUT}/${SES}/work
  mkdir -p ${W}
  echo "T1=${T1}"
  echo "NSU=${NSU} AFF=${AFF} NLW=${NLW}"

  3dresample -overwrite -master ${T1} -prefix ${W}/lesion_on_t1.nii.gz -input ${IN} -rmode NN
  3dcalc -overwrite -a ${W}/lesion_on_t1.nii.gz -expr "step(a-0.5)" -prefix ${W}/lesion_on_t1.nii.gz
  reorient_nn ${W}/lesion_on_t1.nii.gz ${W}/lesion_reor.nii.gz ${W}/m
  3dresample -overwrite -master ${NSU} -prefix ${W}/lesion_on_nsu.nii.gz -input ${W}/lesion_reor.nii.gz -rmode NN
  3dcalc -overwrite -a ${W}/lesion_on_nsu.nii.gz -expr "step(a-0.5)" -prefix ${W}/lesion_on_nsu.nii.gz
  3dNwarpApply -overwrite -nwarp "${NLW} ${AFF}" \
    -source ${W}/lesion_on_nsu.nii.gz -master ${BASE} -interp NN \
    -prefix ${OUT}/${SES}/lesion_in_nmt.nii.gz
  3dcalc -overwrite -a ${OUT}/${SES}/lesion_in_nmt.nii.gz -expr "step(a-0.5)" \
    -prefix ${OUT}/${SES}/lesion_in_nmt.nii.gz
  cp -f ${W}/lesion_on_t1.nii.gz ${OUT}/${SES}/lesion_on_t1.nii.gz
  cp -f ${W}/lesion_on_nsu.nii.gz ${OUT}/${SES}/lesion_on_nsu.nii.gz

  @chauffeur_afni -ulay ${BASE} -olay ${OUT}/${SES}/lesion_in_nmt.nii.gz \
    -prefix ${OUT}/${SES}/qc_lesion_on_nmt -func_range 1 -opacity 6 \
    -montx 3 -monty 1 -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
  @chauffeur_afni -ulay ${NSU} -olay ${OUT}/${SES}/lesion_on_nsu.nii.gz \
    -prefix ${OUT}/${SES}/qc_lesion_on_nsu -func_range 1 -opacity 6 \
    -montx 3 -monty 1 -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
  echo "nvox_nmt=$(3dBrickStat -non-zero -count ${OUT}/${SES}/lesion_in_nmt.nii.gz)"
done
echo "WARP DONE"
' 2>&1 | tee -a "${LOG}"

python scripts_v6/summarize_lesion_charm.py \
  --root "${ROOT_OUT}" \
  --sessions ${SESSIONS} \
  --ref-ses ses-09 \
  2>&1 | tee -a "${LOG}"

python scripts_v6/summarize_lesion_d99.py \
  --root "${ROOT_OUT}" \
  --sessions ${SESSIONS} \
  --ref-ses ses-09 \
  2>&1 | tee -a "${LOG}"

# 映射说明
cat > "${ROOT_OUT}/scalarvolume_map.txt" <<EOF
sub-092390 新 mask（ScalarVolume DICOM）映射
ses-02 <- ScalarVolume_43
ses-03 <- ScalarVolume_23
ses-04 <- ScalarVolume_53   (跳过 ScalarVolume_33 同为 ses-04 旧稿)
ses-05 <- ScalarVolume_13
ses-06 <- ScalarVolume_63
ses-09 <- ScalarVolume_73
无 ses-01
各 mask 画在该 session 自己的 T1；用各自 AW 到 NMT
data/ 标准文件: sesXX_mask_t1.nii.gz + sesXX_mask_nmt.nii.gz
ses-01: 无 SV 输入 → 全零 mask（病灶前基线），见 ses01_mask_decision.txt
EOF

echo "输出: ${ROOT_OUT}"
echo "日志: ${LOG}"
