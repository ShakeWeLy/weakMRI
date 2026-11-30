# scripts_v2 公共路径（由各脚本 source）
# 解剖走 rigid 预对齐 + @animal_warper -align_centers_meth cm
# 结果写到 output/${SUBJ}/${SES}/

SUBJ="${SUBJ:-sub-16093}"
SES="${SES:-ses-01}"

OUT_ROOT="${OUT_ROOT:-output}"
AW_REL="${OUT_ROOT}/${SUBJ}/${SES}/anat_aw"
FUNC_REL="${OUT_ROOT}/${SUBJ}/${SES}/func_rest"
DWI_REL="${OUT_ROOT}/${SUBJ}/${SES}/dwi"

# 静息态 afni_proc 结果目录名（位于 FUNC_REL 下）
REST_ID="${REST_ID:-${SUBJ}_${SES}.rest}"

# 若已跑过 scripts/05_animal_warper_rigid_cm.sh，可复用其解剖：
#   REUSE_EXISTING_AW=1 bash scripts_v2/02_animal_warper_rigid_cm.sh
EXISTING_AW_REL="derivatives/anat_aw_rigid_cm"
