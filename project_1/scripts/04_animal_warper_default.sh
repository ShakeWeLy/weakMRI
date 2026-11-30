#!/usr/bin/env bash
# 对比实验：@animal_warper 用【默认参数】跑个体 T1 → NMT v2 的初始对齐。
# 与 03_animal_warper.sh 的差别：
#   * 不做自定义 rigid 预对齐（不把输入摆到 NMT 姿态）
#   * 不传 -align_centers_meth OFF，让 @animal_warper 用默认的 Align_Centers 方法
# 目的：看默认流程下 init_qc 表现如何（能否自动处理个体相对模板的姿态差）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MSYS_NO_PATHCONV=1

SUBJ="sub-1908021"
SES="ses-01"
OUT_HOST="${PROJ}/derivatives/anat_aw_default"
mkdir -p "${OUT_HOST}"

# 若尚未下载图谱则先下载
if [ ! -d "${PROJ}/atlas/NMT_v2.0_sym" ]; then
  bash "${SCRIPT_DIR}/02_download_atlas.sh"
fi

docker run --rm \
  -v "${PROJ}:/opt/workspace" \
  -w //opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

SUBJ=sub-1908021
SES=ses-01
ANAT=data/${SUBJ}/${SES}/anat/${SUBJ}_${SES}_T1w.nii.gz
OUT=derivatives/anat_aw_default

# 优先用 0.5 mm 低分辨率 NMT（与 MACAQUE_DEMO_REST 一致，更快）
NMT_ROOT=""
if [ -f atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm/NMT_v2.0_sym_05mm_SS.nii.gz ]; then
  NMT_ROOT=atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm
elif [ -f atlas/NMT_v2.0_sym/NMT_v2.0_sym/NMT_v2.0_sym_SS.nii.gz ]; then
  NMT_ROOT=atlas/NMT_v2.0_sym/NMT_v2.0_sym
else
  NMT_ROOT=$(find atlas -type f -name "NMT_*_SS.nii.gz" | head -1 | xargs -r dirname)
fi
if [ -z "${NMT_ROOT}" ]; then
  echo "ERROR: 未找到完整 NMT_*_SS.nii.gz" >&2
  ls -laR atlas || true
  exit 1
fi
echo "NMT_ROOT=${NMT_ROOT}"

BASE=$(ls ${NMT_ROOT}/NMT_*_SS.nii.gz | head -1)
BMASK=$(ls ${NMT_ROOT}/NMT_*_brainmask.nii.gz 2>/dev/null | head -1)
if [ -z "${BMASK}" ]; then
  echo "从 SS 生成 brainmask..."
  BMASK=${NMT_ROOT}/NMT_brainmask_auto.nii.gz
  3dcalc -overwrite -a ${BASE} -expr "step(a)" -prefix ${BMASK}
fi
SEG=$(ls ${NMT_ROOT}/NMT_*_segmentation.nii.gz 2>/dev/null | head -1)
CHARM=$(ls ${NMT_ROOT}/CHARM*.nii.gz 2>/dev/null | head -1)
D99=$(ls ${NMT_ROOT}/D99*.nii.gz 2>/dev/null | head -1)

echo "BASE=${BASE}"
echo "BMASK=${BMASK}"
echo "SEG=${SEG}"
echo "CHARM=${CHARM}"
echo "D99=${D99}"

mkdir -p ${OUT}/work
cd ${OUT}/work
rm -f ${SUBJ}_T1w* 2>/dev/null || true

# 旧的输出挪走，避免 -ok_to_exist 复用坏 warp
if [ -d /opt/workspace/${OUT}/${SUBJ}_aw ]; then
  ts=$(date +%Y%m%d_%H%M%S)
  if mv /opt/workspace/${OUT}/${SUBJ}_aw /opt/workspace/${OUT}/${SUBJ}_aw_BAD_${ts} 2>/dev/null; then
    echo "已归档旧输出 -> ${OUT}/${SUBJ}_aw_BAD_${ts}"
  else
    echo "警告: 无法 mv 旧输出，改为清空 ${OUT}/${SUBJ}_aw"
    rm -rf /opt/workspace/${OUT}/${SUBJ}_aw
  fi
fi

echo "==== 仅做 deoblique + LPI（不预对齐姿态）===="
3dWarp -overwrite -deoblique -prefix ${SUBJ}_T1w_deob.nii.gz /opt/workspace/${ANAT}
3dresample -overwrite -orient LPI -prefix ${SUBJ}_T1w_LPI.nii.gz -input ${SUBJ}_T1w_deob.nii.gz

AW_EXTRA=()
if [ -n "${CHARM}" ] && [ -n "${D99}" ]; then
  AW_EXTRA+=(-atlas_followers /opt/workspace/${CHARM} /opt/workspace/${D99} -atlas_abbrevs CHARM D99)
elif [ -n "${CHARM}" ]; then
  AW_EXTRA+=(-atlas_followers /opt/workspace/${CHARM} -atlas_abbrevs CHARM)
fi
if [ -n "${SEG}" ]; then
  AW_EXTRA+=(-seg_followers /opt/workspace/${SEG} -seg_abbrevs SEG)
fi

echo "==== @animal_warper（默认 align_centers_meth）===="
@animal_warper \
  -input ${SUBJ}_T1w_LPI.nii.gz \
  -input_abbrev ${SUBJ}_anat \
  -base /opt/workspace/${BASE} \
  -base_abbrev NMT2 \
  "${AW_EXTRA[@]}" \
  -skullstrip /opt/workspace/${BMASK} \
  -outdir /opt/workspace/${OUT}/${SUBJ}_aw \
  -ok_to_exist

echo "==== @animal_warper 完成 ===="
ls -la /opt/workspace/${OUT}/${SUBJ}_aw | head -40
echo "请重点目视（与 03 版本对比 init_qc_00 是否改善）："
echo "  ${OUT}/${SUBJ}_aw/QC/init_qc_00.input+base.*.jpg"
echo "  ${OUT}/${SUBJ}_aw/QC/init_qc_02.input_aff+base.*.jpg"
echo "  ${OUT}/${SUBJ}_aw/QC/qc_00.wrpd_input+base.*.png"
'
