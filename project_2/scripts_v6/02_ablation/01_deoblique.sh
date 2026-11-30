#!/usr/bin/env bash
# 01：仅 3dWarp -deoblique
#   SUBJ=sub-16093 SES=ses-01 bash scripts_v5/02_ablation/01_deoblique.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_common.sh
source "${SCRIPT_DIR}/_common.sh"
ablation_setup "01_deoblique"

docker_afni \
  -e AB_REL="${AB_REL}" \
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

echo "==== + 3dWarp -deoblique ===="
3dWarp -overwrite -deoblique -prefix t1_step.nii.gz ${RAW}

{
  echo "step=01_deoblique"
  echo "ops=3dWarp -deoblique"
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

echo "完成 01_deoblique"
'
echo "QC: ${AB_HOST}/qc_t1_vs_nmt*.jpg"
