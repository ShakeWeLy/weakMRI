#!/usr/bin/env bash
# ss1：T1 → NMT（@animal_warper）+ Dice QC
#   SUBJ=100308 SES=ses-pre bash ss1.animalWarper.sh
# AW 自带剥颅偶尔失败（掩膜含头皮 → warp 变形、Dice 被体积上限卡住）。
# Dice < AW_MIN_DICE 时用 3dSkullStrip 预剥颅后作为 -input 重跑（此版 AW 无 -brainmask）。
source "$(dirname "$0")/config/parameters.sh"

T1="${BIDS}/anat/${SUB}_${SES}_T1w.nii.gz"
need "${T1}" "${NMT}" "${NMT_MASK}"
done_or_force "${AW}/${SUB}_anat_warp2std_nsu.nii.gz"
W="${AW}/work"
[ "${FORCE}" = "1" ] && rm -rf "${AW}"
mkdir -p "${W}" "${QC}"

run_aw() {  # $1 = 输入 T1
  local seg=()
  [ -f "${NMT_SEG}" ] && seg=(-seg_followers "${NMT_SEG}" -seg_abbrevs SEG)
  afni @animal_warper -input "$1" -input_abbrev "${SUB}_anat" \
    -base "${NMT}" -base_abbrev NMT2 \
    -atlas_followers "${ATLAS_DIR}/CHARM_in_NMT_v2.1_sym_05mm.nii.gz" \
                     "${ATLAS_DIR}/D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz" \
    -atlas_abbrevs CHARM D99 "${seg[@]}" \
    -skullstrip "${NMT_MASK}" -align_centers_meth cm \
    -outdir "${AW}/aw" -ok_to_exist
}
aw_dice() {
  afni 3dcalc -overwrite -a "${AW}/aw/${SUB}_anat_warp2std_nsu.nii.gz" -expr 'step(a)' -prefix "${W}/warp_bin.nii.gz" >&2
  afni 3dcalc -overwrite -a "${NMT}" -expr 'step(a)' -prefix "${W}/nmt_bin.nii.gz" >&2
  dice "${W}/warp_bin.nii.gz" "${W}/nmt_bin.nii.gz"
}

log "1) 朝向统一"
reorient "${T1}" "${W}/T1_LPI.nii.gz"

if [ -f "${AW}/aw/${SUB}_anat_warp2std_nsu.nii.gz" ]; then
  log "2) 复用已有 aw/（FORCE=1 重跑）"
else
  log "2) @animal_warper"
  rm -rf "${AW}/aw" "${AW}/aw_failed"
  run_aw "${W}/T1_LPI.nii.gz"
fi
d=$(aw_dice); log "Dice(T1→NMT)=${d}"

# 异常 session 兜底（不按 ID 写死，按 Dice 自动触发）：
#   100308/ses-post5m 的 AW 掩膜含头皮，Dice 0.766 → 走此分支 → 0.915；正常 session（如 150222/pre 0.930）不进入
if awk -v d="$d" -v m="${AW_MIN_DICE}" 'BEGIN{exit !(d<m)}'; then
  log "3) Dice<${AW_MIN_DICE}：3dSkullStrip 预剥颅后重跑"
  afni 3dSkullStrip -overwrite -input "${W}/T1_LPI.nii.gz" -prefix "${W}/ss.nii.gz" -orig_vol -ld 30
  afni 3dmask_tool -overwrite -input "${W}/ss.nii.gz" -fill_holes -prefix "${W}/brainmask.nii.gz"
  afni 3dcalc -overwrite -a "${W}/T1_LPI.nii.gz" -b "${W}/brainmask.nii.gz" -expr 'a*step(b)' -prefix "${W}/T1_ss.nii.gz"
  mv "${AW}/aw" "${AW}/aw_failed"
  run_aw "${W}/T1_ss.nii.gz"
  d2=$(aw_dice); log "Dice(预剥颅)=${d2}"
  if awk -v a="$d2" -v b="$d" 'BEGIN{exit !(a>b)}'; then d=$d2; rm -rf "${AW}/aw_failed"
  else rm -rf "${AW}/aw"; mv "${AW}/aw_failed" "${AW}/aw"; fi
fi

# 结果平铺到 anat_aw/，下游只认这一层
mv -f "${AW}/aw"/* "${AW}/" && rmdir "${AW}/aw"
echo "${d}" > "${QC}/anat_dice.txt"
afni @chauffeur_afni -ulay "${AW}/${SUB}_anat_warp2std_nsu.nii.gz" -olay "${NMT}" \
  -prefix "${QC}/anat_t1_on_nmt" -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
  -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
log "完成 anat_dice=${d}"
