#!/usr/bin/env bash
# 00 base：原始 T1（不做任何变换），仅复制 + QC
#   SUBJ=sub-16093 SES=ses-01 bash scripts_v5/02_ablation/00_base.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_common.sh
source "${SCRIPT_DIR}/_common.sh"
ablation_setup "00_base"

docker_afni \
  -e AB_REL="${AB_REL}" \
  -e STEP_LABEL="00_base: raw T1 (no transform)" \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

OUT=/opt/workspace/${AB_REL}
NMT=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
BASE=${NMT}/NMT_v2.1_sym_05mm_SS.nii.gz
RAW=/opt/workspace/${T1_REL}
mkdir -p ${OUT}
cd ${OUT}

3dcopy -overwrite ${RAW} t1_step.nii.gz

{
  echo "step=00_base"
  echo "ops=none (raw T1 copy)"
  echo "orient=$(3dinfo -orient t1_step.nii.gz)"
  echo "obliquity=$(3dinfo -obliquity t1_step.nii.gz)"
  echo "dims=$(3dinfo -n4 t1_step.nii.gz)"
} | tee info.txt

@chauffeur_afni -ulay t1_step.nii.gz -olay ${BASE} \
  -prefix ${OUT}/qc_t1_vs_nmt \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

@chauffeur_afni -ulay t1_step.nii.gz \
  -prefix ${OUT}/qc_t1_alone \
  -set_dicom_xyz 0 -6 17 -opacity 9 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "完成 00_base → ${OUT}"
ls -la ${OUT}/qc_*.jpg ${OUT}/info.txt 2>/dev/null || ls -la ${OUT}/
'
echo "QC: ${AB_HOST}/qc_t1_vs_nmt*.jpg  (对比看朝向是否与 NMT 一致)"
