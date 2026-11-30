#!/usr/bin/env bash
# V3 T1 → NMT v2.1
# demo: do_13_aw.tcsh 的 @animal_warper
# 本数据相对 demo：
#   1) 先 deoblique（原始约 2.3° 斜切）
#   2) 统一成 LPI 存储
#   3) 可选：SESSION_ORIENT_REFIT=RIP 纠正错标的轴，再排回 LPI
#   4) @animal_warper -align_centers_meth cm
#
# 朝向链（默认 SESSION_ORIENT_REFIT=RIP）：
#   原始 LPI（标签不可信）
#     → 3dWarp -deoblique（常变成 RAI，斜切=0）
#     → 3dresample -orient LPI（按【当前】标签重排，尚未纠错）
#     → 3drefit -orient RIP（只改头文件：按 RIP 理解当前三条轴）
#     → 3dresample -orient LPI（按纠正后的标签排成真正可用的 LPI）
#
#   SUBJ=sub-092390 SES=ses-01 bash scripts_v3/02_animal_warper.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=./_config.sh
source "${SCRIPT_DIR}/_config.sh"

ensure_v3_dirs
resolve_t1

SS="${NMT_HOST}/NMT_v2.1_sym_05mm/NMT_v2.1_sym_05mm_SS.nii.gz"
if [ ! -f "${SS}" ]; then
  echo "ERROR: 未找到 NMT v2.1: ${SS}" >&2
  exit 1
fi
if [ -z "${T1_HOST}" ] || [ ! -f "${T1_HOST}" ]; then
  echo "ERROR: 缺少 T1w: ${PROJ}/data/${SUBJ}/${SES}/anat/" >&2
  exit 1
fi

echo "==== V3 AW ${SUBJ} ${SES} ===="
echo "T1: ${T1_HOST}"
echo "NMT: ${SS}"
echo "orient_refit: ${SESSION_ORIENT_REFIT:-none}"
echo "输出: ${OUT_HOST}/${SUBJ}/${SES}/anat_aw/"

docker_afni \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

ANAT=${T1_REL}
OUT=/opt/workspace/${AW_REL}
NMT=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
BASE=${NMT}/NMT_v2.1_sym_05mm_SS.nii.gz
BMASK=${NMT}/NMT_v2.1_sym_05mm_brainmask.nii.gz
SEG=${NMT}/NMT_v2.1_sym_05mm_segmentation.nii.gz
CHARM=${NMT}/CHARM_in_NMT_v2.1_sym_05mm.nii.gz
D99=${NMT}/D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz

mkdir -p ${OUT}/work
cd ${OUT}/work
if [ -d ${OUT}/${SUBJ}_aw ]; then
  ts=$(date +%Y%m%d_%H%M%S)
  mv ${OUT}/${SUBJ}_aw ${OUT}/${SUBJ}_aw_OLD_${ts} || rm -rf ${OUT}/${SUBJ}_aw
fi

# ---------- 朝向预处理（必须在 @animal_warper 之前）----------
# 步骤 A：去斜切。3dWarp -deoblique 会重采样到「正直」网格。
# 本数据原始 obliquity≈2.3°；做完后一般为 RAI、obliquity=0。
echo "==== 1) deoblique + 统一 LPI ===="
3dWarp -overwrite -deoblique -prefix ${SUBJ}_T1w_deob.nii.gz /opt/workspace/${ANAT}


# 步骤 B：按【当前头文件标签】把体素数组排成 LPI。
3dresample -overwrite -orient LPI -prefix ${SUBJ}_T1w_LPI.nii.gz -input ${SUBJ}_T1w_deob.nii.gz
WIN=${SUBJ}_T1w_LPI.nii.gz
echo "after deoblique+LPI: $(3dinfo -orient ${WIN})  obliquity=$(3dinfo -obliquity ${WIN})"


# 步骤 C：本数据轴标签错误时的纠正。
# if：SESSION_ORIENT_REFIT 非空（默认 RIP）→ 做纠错
#   3drefit -orient RIP：不改体素，只改说明书（把当前轴叫做 R/I/P）
#   再 3dresample -orient LPI：按新说明书重排，得到解剖正确的 LPI
# else：变量为空 → 接近官方 demo，不再 refit（头文件标签已可信时用）
# 关掉纠错示例：SESSION_ORIENT_REFIT= bash scripts_v3/02_animal_warper.sh
if [ -n "${SESSION_ORIENT_REFIT}" ]; then
  echo "==== 2) 本数据朝向纠正: 3drefit -orient ${SESSION_ORIENT_REFIT} -> LPI ===="
  rm -f ${SUBJ}_T1w_refit.nii.gz ${SUBJ}_T1w_refit.nii
  3dcopy ${WIN} ${SUBJ}_T1w_refit.nii.gz
  3drefit -orient ${SESSION_ORIENT_REFIT} ${SUBJ}_T1w_refit.nii.gz
  3dresample -overwrite -orient LPI -prefix ${SUBJ}_T1w_LPI.nii.gz -input ${SUBJ}_T1w_refit.nii.gz
  # WIN 仍指向同一文件名；内容已被上面 overwrite 为纠正后的 LPI
  echo "LPI -> ${SESSION_ORIENT_REFIT} -> LPI" | tee ${OUT}/orient_choice.txt
else
  echo "==== 2) 跳过 3drefit（demo-like，不做本数据轴纠正）===="
  echo "no 3drefit (demo-like)" | tee ${OUT}/orient_choice.txt
fi
echo "AW input: $(3dinfo -orient ${WIN})  obliquity=$(3dinfo -obliquity ${WIN})  dims=$(3dinfo -n4 ${WIN})"

# 配准前 QC：T1 叠 NMT，检查朝向是否已大致正确
@chauffeur_afni -ulay ${WIN} -olay ${BASE} \
  -prefix ${OUT}/qc_orient_before_aw \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true


echo "==== 3) @animal_warper (demo + cmass) ===="
@animal_warper \
  -echo \
  -input            ${WIN} \
  -input_abbrev     ${SUBJ}_anat \
  -base             ${BASE} \
  -base_abbrev      NMT2 \
  -atlas_followers  ${CHARM} ${D99} \
  -atlas_abbrevs    CHARM D99 \
  -seg_followers    ${SEG} \
  -seg_abbrevs      SEG \
  -skullstrip       ${BMASK} \
  -align_centers_meth cm \
  -outdir           ${OUT}/${SUBJ}_aw \
  -ok_to_exist


echo "==== 4) T1-NMT Dice ===="
AW=${OUT}/${SUBJ}_aw
WARP_SS=$(ls ${AW}/*_warp2std_nsu.nii.gz 2>/dev/null | head -1)
if [ -z "${WARP_SS}" ]; then
  WARP_SS=$(ls ${AW}/*_warp2std_ns.nii.gz | head -1)
fi
3dcalc -overwrite -a ${WARP_SS} -expr "step(a)" -prefix ${OUT}/work/warp_ss_bin.nii.gz
3dcalc -overwrite -a ${BASE} -expr "step(a)" -prefix ${OUT}/work/nmt_ss_bin.nii.gz
ov=$(3dBrickStat -non-zero -count -mask ${OUT}/work/warp_ss_bin.nii.gz ${OUT}/work/nmt_ss_bin.nii.gz | awk "{print \$1}")
na=$(3dBrickStat -non-zero -count ${OUT}/work/warp_ss_bin.nii.gz | awk "{print \$1}")
nb=$(3dBrickStat -non-zero -count ${OUT}/work/nmt_ss_bin.nii.gz | awk "{print \$1}")
dice=$(awk -v ov="$ov" -v na="$na" -v nb="$nb" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
echo "Dice(warped T1 SS, NMT SS)=${dice}"
echo "${dice}" > ${OUT}/dice_t1_nmt.txt

@chauffeur_afni -ulay ${WARP_SS} -olay ${BASE} \
  -prefix ${OUT}/qc_aw_t1_on_nmt \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true


echo "==== V3 AW 完成 ===="
echo "orient: $(cat ${OUT}/orient_choice.txt)"
echo "Dice T1-NMT: ${dice}"
ls ${AW}/*_nsu.nii.gz ${AW}/*_warp2std_nsu.nii.gz ${AW}/*_shft_WARP.nii.gz
'
