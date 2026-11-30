# v2.5：v2 的 T1→NMT（rigid+cm AW）+ 官方 demo do_20_ap_vox.tcsh 的 AP
# 输出全部写到 derivatives/v2.5/，不覆盖 v2

SUBJ="${SUBJ:-sub-1908021}"
SES="${SES:-ses-01}"
REST_ID="${REST_ID:-${SUBJ}.rest}"

V25_REL="derivatives/v2.5"
AW_REL="${V25_REL}/anat_aw"
FUNC_REL="${V25_REL}/func_rest"
SRC_AW_REL="derivatives/v2/anat_aw"

export MSYS_NO_PATHCONV=1
