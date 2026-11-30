#!/usr/bin/env bash
# 在 E 盘准备 project_5 输出树（nifti 从 F 同步，MNI 资源复制）
set -euo pipefail
E_ROOT="${E_ROOT:-E:/MRI/project_5}"
F_ROOT="${F_ROOT:-F:/MRI/project_5}"
SUBS=(100005 101330 101384 101476 102305 102419 112729)

mkdir -p "${E_ROOT}/output/ppmi_pd_n7/qc"
mkdir -p "${E_ROOT}/resources"
if [ ! -d "${E_ROOT}/resources/mni" ]; then
  cp -r "${F_ROOT}/resources/mni" "${E_ROOT}/resources/"
fi
for s in "${SUBS[@]}"; do
  EN="${E_ROOT}/output/ppmi_pd_n7/${s}/nifti"
  FN="${F_ROOT}/output/ppmi_pd_n7/${s}/nifti"
  mkdir -p "${EN}"
  if [ -d "${FN}" ]; then
    for f in "${FN}"/*; do
      [ -f "$f" ] || continue
      case "$(basename "$f")" in
        test_dwi.*) continue ;;
      esac
      dest="${EN}/$(basename "$f")"
      [ -f "${dest}" ] || cp -f "$f" "${dest}"
    done
  fi
done
echo "E output ready at ${E_ROOT}/output/ppmi_pd_n7"