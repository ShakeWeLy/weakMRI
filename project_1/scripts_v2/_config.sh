# scripts_v2 公共路径（由各脚本 source）
# 解剖走 rigid 预对齐 + @animal_warper -align_centers_meth cm
# 全部新结果写到 derivatives/v2/，不覆盖 scripts/ 旧输出

SUBJ="${SUBJ:-sub-1908021}"
SES="${SES:-ses-01}"

V2_REL="derivatives/v2"
AW_REL="${V2_REL}/anat_aw"
FUNC_REL="${V2_REL}/func_rest"
DWI_REL="${V2_REL}/dwi"

# 若已跑过 scripts/05_animal_warper_rigid_cm.sh，可复用其解剖：
#   REUSE_EXISTING_AW=1 bash scripts_v2/02_animal_warper_rigid_cm.sh
EXISTING_AW_REL="derivatives/anat_aw_rigid_cm"
