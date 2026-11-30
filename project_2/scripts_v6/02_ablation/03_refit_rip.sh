#!/usr/bin/env bash
# 03：deoblique + LPI + 3drefit -orient RIP + 再 resample LPI
# （即正式管线里 SESSION_ORIENT_REFIT=RIP 的朝向校正）
#   SUBJ=sub-16093 SES=ses-01 bash scripts_v5/02_ablation/03_refit_rip.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_common.sh
source "${SCRIPT_DIR}/_common.sh"
ablation_setup "03_refit_rip"

REFIT_CODE="${SESSION_ORIENT_REFIT:-RIP}"
if [ -z "${REFIT_CODE}" ]; then
  REFIT_CODE="RIP"
  echo "NOTE: SESSION_ORIENT_REFIT 为空，消融本步仍强制用 RIP 以展示效果"
fi

docker_afni \
  -e AB_REL="${AB_REL}" \
  -e REFIT_CODE="${REFIT_CODE}" \
  -w /opt/workspace \
  afni/afni_make_build \
  bash -lc '
set -euo pipefail
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}

OUT=/opt/workspace/${AB_REL}
NMT=/opt/workspace/atlas/NMT_v2.1_sym/NMT_v2.1_sym_05mm
BASE=${NMT}/NMT_v2.1_sym_05mm_SS.nii.gz
RAW=/opt/workspace/${T1_REL}
mkdir -p ${OUT}/work
cd ${OUT}/work

echo "==== 3dWarp -deoblique ===="
3dWarp -overwrite -deoblique -prefix t1_deob.nii.gz ${RAW}
echo "==== 3dresample -orient LPI ===="
3dresample -overwrite -orient LPI -prefix t1_lpi.nii.gz -input t1_deob.nii.gz
echo "==== + 3drefit -orient ${REFIT_CODE} → 3dresample -orient LPI ===="
rm -f t1_refit.nii.gz t1_refit.nii
3dcopy t1_lpi.nii.gz t1_refit.nii.gz
3drefit -orient ${REFIT_CODE} t1_refit.nii.gz
3dresample -overwrite -orient LPI -prefix ${OUT}/t1_step.nii.gz -input t1_refit.nii.gz

{
  echo "step=03_refit_rip"
  echo "ops=deoblique → LPI → 3drefit -orient ${REFIT_CODE} → LPI"
  echo "orient=$(3dinfo -orient ${OUT}/t1_step.nii.gz)"
  echo "obliquity=$(3dinfo -obliquity ${OUT}/t1_step.nii.gz)"
  echo "dims=$(3dinfo -n4 ${OUT}/t1_step.nii.gz)"
} | tee ${OUT}/info.txt

@chauffeur_afni -ulay ${OUT}/t1_step.nii.gz -olay ${BASE} \
  -prefix ${OUT}/qc_t1_vs_nmt \
  -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

@chauffeur_afni -ulay ${OUT}/t1_step.nii.gz \
  -prefix ${OUT}/qc_t1_alone \
  -set_dicom_xyz 0 -6 17 -opacity 9 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true

echo "完成 03_refit_rip（对比 02：看左右/轴位是否纠正）"
'
echo "QC: ${AB_HOST}/qc_t1_vs_nmt*.jpg"
