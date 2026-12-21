#!/usr/bin/env bash
# 04b：给 errts 加 GSR（全局信号回归）后重算 ROI 功能连接（netcc）
#
# 背景: 全局慢波会把 FC 整体抬高（081026/ses-post2p5m mean_r=0.093；100308/ses-pre 0.150）。
#   跨 session 比较绝对相关强度前，先把全局信号回归掉再算 netcc 才可比。
#   本脚本同时输出「原样」与「GSR」两套 netcc（同 errts、同图谱、同参数），便于对照。
#
# 用法（本机 Git Bash + Docker AFNI，或服务器原生 AFNI，自动二选一）:
#   SESSION_DIR=/e/MRI/project_4/081026/ses-post2p5m bash project_4/scripts/04b_netcc_gsr.sh
#   SESSION_DIR=... ATLAS_TAG=D99_atlas_in_NMT_v2.1_sym_05mm ATLAS_NII=/path/atlas.nii.gz bash ...
#
# 输入: <SESSION_DIR>/func_pp/errts.nii.gz（或 func_rest/*.results/errts*.HEAD）
#       图谱（按优先级）: ATLAS_NII 环境变量 / func_pp/*_epi_<ATLAS_TAG>.nii.gz /
#                         <SESSION_DIR>/atlas/ / ../ses-pre/atlas/ / NMT demo
# 输出: <SESSION_DIR>/func_pp_gsr/
#         errts_gsr.nii.gz  netcc_raw/  netcc_gsr/  summary.txt
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SESSION_DIR="${SESSION_DIR:?用法: SESSION_DIR=<session 目录> bash 04b_netcc_gsr.sh}"
ATLAS_TAG="${ATLAS_TAG:-D99_atlas_in_NMT_v2.1_sym_05mm}"
PYTHON="${PYTHON:-python}"

PP="${SESSION_DIR}/func_pp"
OUT="${SESSION_DIR}/func_pp_gsr"
mkdir -p "${OUT}/netcc_raw" "${OUT}/netcc_gsr"

# ---- errts ----
if [ -f "${PP}/errts.nii.gz" ]; then
  ERRTS_REL="func_pp/errts.nii.gz"
else
  ERRTS_REL="$(cd "${SESSION_DIR}" && ls func_rest/*.results/errts*.HEAD 2>/dev/null | head -1 || true)"
fi
if [ -z "${ERRTS_REL}" ]; then
  echo "ERROR: 没找到 errts（${PP}/errts.nii.gz 或 func_rest/*.results/errts*.HEAD）" >&2
  exit 1
fi

# ---- 图谱（找到就拷进 OUT，容器内再重采样到 errts 网格）----
ATLAS_SRC="${ATLAS_NII:-}"
if [ -z "${ATLAS_SRC}" ]; then
  for c in \
    "${PP}"/*_epi_"${ATLAS_TAG}".nii.gz \
    "${SESSION_DIR}/atlas/${ATLAS_TAG}.nii.gz" \
    "${SESSION_DIR}/../ses-pre/atlas/${ATLAS_TAG}.nii.gz" \
    "F:/MRI/project_4/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm/${ATLAS_TAG}.nii.gz" \
    "F:/MRI/AFNI_learn/demo/MACAQUE_DEMO_REST/NMT_v2.1_sym/NMT_v2.1_sym_05mm/${ATLAS_TAG}.nii.gz"; do
    if [ -f "${c}" ]; then ATLAS_SRC="${c}"; break; fi
  done
fi
if [ -z "${ATLAS_SRC}" ] || [ ! -f "${ATLAS_SRC}" ]; then
  echo "ERROR: 没找到图谱 ${ATLAS_TAG}（可设 ATLAS_NII=/path/atlas.nii.gz）" >&2
  exit 1
fi
cp -f "${ATLAS_SRC}" "${OUT}/atlas_src.nii.gz"

echo "== 04b GSR netcc =="
echo "session : ${SESSION_DIR}"
echo "errts   : ${ERRTS_REL}"
echo "atlas   : ${ATLAS_SRC}"
echo "out     : ${OUT}"

INNER="${OUT}/_inner_gsr.sh"
cat > "${INNER}" <<'EOS'
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}
export AFNI_COMPRESSOR=GZIP
ROOT="${ROOT:-/opt/out}"
WORK="${ROOT}/func_pp_gsr"
cd "${WORK}"
errts="${ROOT}/${ERRTS_REL}"
atlas="${WORK}/atlas_src.nii.gz"

echo "---- 0) 图谱重采样到 errts 网格（NN）----"
3dresample -overwrite -rmode NN -master "${errts}" -input "${atlas}" \
  -prefix "${WORK}/atlas_epi.nii.gz" >& log_resample.txt
3drefit -copytables "${atlas}" "${WORK}/atlas_epi.nii.gz" >> log_resample.txt 2>&1 || true

echo "---- 1) 全局信号（脑内平均，3dAutomask + 3dmaskave）----"
3dAutomask -overwrite -prefix msk.nii.gz "${errts}" >& log_automask.txt
3dmaskave -quiet -mask msk.nii.gz "${errts}" > gts.1D
wc -l gts.1D

echo "---- 2) GSR：全局信号从每个体素回归掉 ----"
3dTproject -overwrite -input "${errts}" -ort gts.1D -polort 0 \
  -prefix "${WORK}/errts_gsr.nii.gz" >& log_tproject.txt

echo "---- 3) 3dNetCorr：raw vs GSR（同图谱同参）----"
for tag in raw gsr; do
  src="${errts}"
  [ "${tag}" = "gsr" ] && src="${WORK}/errts_gsr.nii.gz"
  3dNetCorr -overwrite -allow_roi_zeros -push_thru_many_zeros -fish_z \
    -inset   "${src}" \
    -in_rois "${WORK}/atlas_epi.nii.gz" \
    -prefix  "${WORK}/netcc_${tag}/epi_${ATLAS_TAG}" \
    >& "log_netcc_${tag}.txt"
  ls "${WORK}/netcc_${tag}/"*.netcc
done
EOS
sed -i 's/\r$//' "${INNER}"

if command -v 3dNetCorr >/dev/null 2>&1; then
  # 服务器原生 AFNI
  ROOT="${SESSION_DIR}" ERRTS_REL="${ERRTS_REL}" ATLAS_TAG="${ATLAS_TAG}" \
    bash "${INNER}"
else
  command -v docker >/dev/null 2>&1 || { echo "ERROR: 既没有 AFNI（3dNetCorr）也没有 docker" >&2; exit 1; }
  SD_WIN="$(cygpath -m "${SESSION_DIR}" 2>/dev/null || echo "${SESSION_DIR}")"
  MSYS_NO_PATHCONV=1 docker run --rm \
    -e OMP_NUM_THREADS=8 \
    -e ROOT=/opt/out \
    -e ERRTS_REL="${ERRTS_REL}" -e ATLAS_TAG="${ATLAS_TAG}" \
    -v "${SD_WIN}:/opt/out" \
    -w /opt/out \
    afni/afni_make_build bash /opt/out/func_pp_gsr/_inner_gsr.sh
fi

# ---- 汇总（与 04 原 netcc 对照）----
SCRIPT_DIR="${SCRIPT_DIR}" ATLAS_TAG="${ATLAS_TAG}" \
SESSION_DIR="${SESSION_DIR}" OUT="${OUT}" PP="${PP}" "${PYTHON}" - <<'PY' | tee "${OUT}/summary.txt"
import glob
import os
import sys

import numpy as np

sys.path.insert(0, os.environ["SCRIPT_DIR"])
from compare_fc_sessions import parse_netcc  # noqa: E402

tag = os.environ["ATLAS_TAG"]
ses = os.environ["SESSION_DIR"]
pp, out = os.environ["PP"], os.environ["OUT"]


def stats(path):
    _, M = parse_netcc(path)
    v = M[np.triu_indices_from(M, 1)]
    return v.mean(), np.median(v), 100.0 * np.mean(v < 0)


print(f"== GSR 前后 FC 对比: {ses}  ({tag}) ==")
print(f"{'netcc':<26}{'mean_r':>9}{'med_r':>9}{'neg%':>8}")
old = sorted(glob.glob(os.path.join(pp, f"*_{tag}_000.netcc")))
if old:
    m, md, ng = stats(old[0])
    print(f"{'04 原始 netcc':<24}{m:>9.4f}{md:>9.4f}{ng:>8.1f}")
for sub, lab in (("netcc_raw", "04b 重算 raw"), ("netcc_gsr", "04b GSR")):
    fs = sorted(glob.glob(os.path.join(out, sub, f"*_{tag}_000.netcc")))
    if fs:
        m, md, ng = stats(fs[0])
        print(f"{lab:<24}{m:>9.4f}{md:>9.4f}{ng:>8.1f}")
PY

echo "== 完成: ${OUT} =="
