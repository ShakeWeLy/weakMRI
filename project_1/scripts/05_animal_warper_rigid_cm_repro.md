# `05_animal_warper_rigid_cm_repro.sh`：分步函数与说明

复现流程：**刚体预对齐（rigid）+ `@animal_warper -align_centers_meth cm`**。  
与 `05_animal_warper_rigid_cm.sh` 步骤相同，结果写到新目录 `derivatives/anat_aw_rigid_cm_repro`，不覆盖旧输出。

完整一键：

```bash
cd F:/MRI/project_1
bash scripts/05_animal_warper_rigid_cm_repro.sh
```

下面把脚本拆成可单独执行的函数。默认在 **Docker 容器内**、工作目录 `/opt/workspace` 下运行（与原脚本一致）。

---

## 0. 进入容器与公共变量

宿主机先确保图谱存在，再进 AFNI 容器：

```bash
# 宿主机
cd F:/MRI/project_1
export MSYS_NO_PATHCONV=1
[ -d atlas/NMT_v2.0_sym ] || bash scripts/02_download_atlas.sh

docker run --rm -it \
  -v "$(pwd):/opt/workspace" \
  -w //opt/workspace \
  -e OMP_NUM_THREADS=8 \
  afni/afni_make_build bash
```

容器内先 `source` 下面各函数（或把本文件代码块粘贴进终端），再按需调用。

```bash
# 容器内：公共路径
set -euo pipefail
SUBJ=sub-1908021
SES=ses-01
ANAT=data/${SUBJ}/${SES}/anat/${SUBJ}_${SES}_T1w.nii.gz
OUT=derivatives/anat_aw_rigid_cm_repro
WORK=${OUT}/work
mkdir -p "${WORK}"

cd "${WORK}"
```

| 变量 | 含义 |
|------|------|
| `ANAT` | 个体 T1（BIDS） |
| `OUT` | 本复现输出根目录 |
| `WORK` | 中间文件目录（deoblique / SS / rigid 矩阵等） |
| `BASE` | NMT skull-stripped 模板（`NMT_*_SS.nii.gz`） |
| `BMASK` | NMT 脑掩膜，给 `@animal_warper -skullstrip` |
| `SEG` / `CHARM` / `D99` | 跟随配准的分割与图谱（有则传入） |

---

## 函数总览

| 函数 | 做什么 | 依赖上一步产物 | 大约耗时 |
|------|--------|----------------|----------|
| `aw_find_nmt` | 定位 NMT / 脑掩膜 / CHARM / D99 | 已下载 `atlas/` | 秒级 |
| `aw_archive_old` | 归档旧 `${SUBJ}_aw`，避免 `-ok_to_exist` 复用坏 warp | 无 | 秒级 |
| `aw_deoblique_lpi` | 去斜 + 重定向到 LPI | 原始 T1 | 秒～分钟 |
| `aw_skullstrip` | 猕猴颅骨剥离，只用于刚体初始化 | `*_T1w_LPI.nii.gz` | 数分钟 |
| `aw_rigid_ss_to_nmt` | SS→NMT 刚体（`shift_rotate`，`maxrot 90`） | SS + NMT | 数分钟 |
| `aw_dice_check` | Dice(SS,NMT) 门槛 0.5，失败则停 | `ss1_rigid.nii.gz` | 秒级 |
| `aw_apply_rigid_full_t1` | 把刚体矩阵应用到完整 T1，落到 NMT 网格 | 刚体矩阵 + LPI T1 | 分钟级 |
| `aw_qc_after_rigid` | 刚体后叠图 QC | `*_T1w_rigid.nii.gz` | 秒级 |
| `aw_animal_warper` | 非线性配准 + 图谱跟随（`-align_centers_meth cm`） | rigid T1 | 20–40 min |

推荐顺序：`aw_find_nmt` → `aw_archive_old` → `aw_deoblique_lpi` → `aw_skullstrip` → `aw_rigid_ss_to_nmt` → `aw_dice_check` → `aw_apply_rigid_full_t1` → `aw_qc_after_rigid` → `aw_animal_warper`。

只想检查刚体是否摆正、不跑非线性：跑到 `aw_qc_after_rigid` 即可（等价于 `03a_diag_rigid.sh`）。

---

## 1. `aw_find_nmt` — 找 NMT 与跟随图谱

**为什么：** 优先用 0.5 mm NMT（与 MACAQUE_DEMO_REST 一致、更快）。没有现成脑掩膜时，用 `step(SS)` 从去颅骨模板生成。

```bash
aw_find_nmt() {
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
    return 1
  fi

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

  echo "NMT_ROOT=${NMT_ROOT}"
  echo "BASE=${BASE}"
  echo "BMASK=${BMASK}"
  echo "SEG=${SEG}"
  echo "CHARM=${CHARM}"
  echo "D99=${D99}"
}
```

单独运行：`aw_find_nmt`

---

## 2. `aw_archive_old` — 归档旧 warper 输出

**为什么：** `@animal_warper -ok_to_exist` 会复用已有目录里的中间结果。坏的 warp 必须先挪走，否则会“假完成”。

```bash
aw_archive_old() {
  mkdir -p /opt/workspace/${OUT}
  if [ -d /opt/workspace/${OUT}/${SUBJ}_aw ]; then
    ts=$(date +%Y%m%d_%H%M%S)
    if mv /opt/workspace/${OUT}/${SUBJ}_aw /opt/workspace/${OUT}/${SUBJ}_aw_BAD_${ts} 2>/dev/null; then
      echo "已归档旧输出 -> ${OUT}/${SUBJ}_aw_BAD_${ts}"
    else
      echo "警告: 无法 mv 旧输出，改为清空 ${OUT}/${SUBJ}_aw"
      rm -rf /opt/workspace/${OUT}/${SUBJ}_aw
    fi
  fi
}
```

单独运行：`aw_archive_old`

---

## 3. `aw_deoblique_lpi` — 去斜 + LPI

**为什么：** 联影数据常带 oblique。先 `3dWarp -deoblique` 再强制 LPI，后续刚体和 warper 的坐标系才一致。本步**不改姿态到 NMT**，只做几何整理。

```bash
aw_deoblique_lpi() {
  echo "==== 1) deoblique + LPI ===="
  3dWarp -overwrite -deoblique -prefix ${SUBJ}_T1w_deob.nii.gz /opt/workspace/${ANAT}
  3dresample -overwrite -orient LPI -prefix ${SUBJ}_T1w_LPI.nii.gz -input ${SUBJ}_T1w_deob.nii.gz
}
```

| 输出 | 说明 |
|------|------|
| `${SUBJ}_T1w_deob.nii.gz` | 去斜 |
| `${SUBJ}_T1w_LPI.nii.gz` | LPI 朝向，后续步骤的源图像 |

单独运行：`cd ${WORK} && aw_deoblique_lpi`

---

## 4. `aw_skullstrip` — 猕猴去颅骨（仅用于刚体初始化）

**为什么：** 刚体用 LPC 代价时，颅骨/眼睛会把对齐拉偏。这里用 `3dSkullStrip -monkey -no_avoid_eyes` 得到脑实质，**只给刚体初始化用**。最终去颅骨仍由 `@animal_warper -skullstrip` 用 NMT 脑掩膜做。

```bash
aw_skullstrip() {
  echo "==== 2) skullstrip (monkey) for rigid init ===="
  3dSkullStrip -overwrite -input ${SUBJ}_T1w_LPI.nii.gz -prefix ${SUBJ}_T1w_ss.nii.gz \
    -monkey -no_avoid_eyes
}
```

| 输出 | 说明 |
|------|------|
| `${SUBJ}_T1w_ss.nii.gz` | 个体去颅骨 T1 |

单独运行：`cd ${WORK} && aw_skullstrip`

---

## 5. `aw_rigid_ss_to_nmt` — 刚体：SS → NMT

**为什么：** 本数据个体相对 NMT 可能有大旋转。`@animal_warper` 默认的中心对齐往往不够。先在 **1 mm** 网格上做纯刚体（平移+旋转，无缩放/剪切），`maxrot 90` 允许大角度搜索。

关键参数：

| 参数 | 含义 |
|------|------|
| `-cost lpc+ZZ` | 局部 Pearson 相关，适合跨个体解剖 |
| `-warp shift_rotate` | 只允许平移+旋转（刚体） |
| `-cmass` | 先用质心对齐再优化 |
| `-twopass -twoblur 3 -fineblur 1` | 粗到细，抗局部极小 |
| `-maxrot 90 -maxshf 50` | 允许大旋转 / 较大平移 |
| `-source_automask+2` | 源图像自动掩膜，减少颅外干扰 |
| `-1Dmatrix_save` | 保存 12 参数仿射矩阵，下一步套到完整 T1 |

```bash
aw_rigid_ss_to_nmt() {
  echo "==== 3) rigid SS → NMT (maxrot 90) ===="
  3dresample -overwrite -dxyz 1.0 1.0 1.0 -prefix nmt1.nii.gz -input /opt/workspace/${BASE}
  3dresample -overwrite -dxyz 1.0 1.0 1.0 -prefix ss1.nii.gz -input ${SUBJ}_T1w_ss.nii.gz
  3dAllineate -overwrite \
    -base nmt1.nii.gz -source ss1.nii.gz \
    -prefix ss1_rigid.nii.gz \
    -1Dmatrix_save ${SUBJ}_rigid_to_nmt.aff12.1D \
    -cost lpc+ZZ -warp shift_rotate -cmass \
    -twopass -twoblur 3 -fineblur 1 \
    -maxrot 90 -maxshf 50 -source_automask+2
  echo "rigid matrix:"
  cat ${SUBJ}_rigid_to_nmt.aff12.1D
}
```

| 输出 | 说明 |
|------|------|
| `nmt1.nii.gz` / `ss1.nii.gz` | 1 mm 下采样，加快刚体 |
| `ss1_rigid.nii.gz` | 刚体后的个体脑 |
| `${SUBJ}_rigid_to_nmt.aff12.1D` | 刚体矩阵（核心产物） |

单独运行：先 `aw_find_nmt`，再 `cd ${WORK} && aw_rigid_ss_to_nmt`

---

## 6. `aw_dice_check` — 刚体质量门槛

**为什么：** Dice < 0.5 说明脑几乎没叠上，后面非线性会失败。本复现实测约 **0.7445**。失败时先看 `qc_init_after_rigid` 和 `work/ss1_rigid.nii.gz`。

公式：\( \mathrm{Dice} = 2 |A \cap B| / (|A| + |B|) \)，A/B 为二值化后的 SS 与 NMT。

```bash
aw_dice_check() {
  3dcalc -overwrite -a nmt1.nii.gz -expr "step(a)" -prefix nmt1b.nii.gz
  3dcalc -overwrite -a ss1_rigid.nii.gz -expr "step(a)" -prefix ss1b.nii.gz
  ov=$(3dBrickStat -non-zero -count -mask ss1b.nii.gz nmt1b.nii.gz | awk "{print \$1}")
  na=$(3dBrickStat -non-zero -count ss1b.nii.gz | awk "{print \$1}")
  nb=$(3dBrickStat -non-zero -count nmt1b.nii.gz | awk "{print \$1}")
  dice=$(awk -v ov="$ov" -v na="$na" -v nb="$nb" "BEGIN{printf \"%.4f\", 2*ov/(na+nb)}")
  echo "rigid init Dice(SS,NMT)=${dice}"
  if awk -v d="$dice" "BEGIN{exit !(d<0.5)}"; then
    echo "ERROR: rigid init Dice too low: ${dice}" >&2
    echo "建议先看: ${OUT}/qc_init_after_rigid 和 ${OUT}/work/ss1_rigid.nii.gz" >&2
    return 1
  fi
}
```

单独运行：`cd ${WORK} && aw_dice_check`

---

## 7. `aw_apply_rigid_full_t1` — 把刚体套到完整 T1

**为什么：** 刚体是在去颅骨、1 mm 图上估的。矩阵要套回 **完整 LPI T1**，并重采样到 **NMT 原始网格**（`-master BASE`），作为 `@animal_warper -input`。`-final wsinc5` 减轻插值模糊。

```bash
aw_apply_rigid_full_t1() {
  echo "==== 4) apply rigid to full T1 onto NMT grid ===="
  3dAllineate -overwrite \
    -base /opt/workspace/${BASE} \
    -source ${SUBJ}_T1w_LPI.nii.gz \
    -1Dmatrix_apply ${SUBJ}_rigid_to_nmt.aff12.1D \
    -prefix ${SUBJ}_T1w_rigid.nii.gz \
    -master BASE -final wsinc5
}
```

| 输出 | 说明 |
|------|------|
| `${SUBJ}_T1w_rigid.nii.gz` | 已摆到 NMT 姿态与网格的完整 T1（warper 输入） |

单独运行：`cd ${WORK} && aw_apply_rigid_full_t1`

---

## 8. `aw_qc_after_rigid` — 刚体后目视 QC

**为什么：** 在跑 20–40 分钟非线性之前，确认个体与 NMT 已大致重叠。`@chauffeur_afni` 失败不中断（`|| true`）。

```bash
aw_qc_after_rigid() {
  @chauffeur_afni -ulay ${SUBJ}_T1w_rigid.nii.gz -olay /opt/workspace/${BASE} \
    -prefix /opt/workspace/${OUT}/qc_init_after_rigid \
    -set_dicom_xyz 0 -6 17 -opacity 4 -montx 3 -monty 1 \
    -set_xhairs OFF -label_mode 1 -label_size 3 -do_clean || true
  echo "QC: ${OUT}/qc_init_after_rigid.*.jpg"
}
```

单独运行：`cd ${WORK} && aw_qc_after_rigid`

看图：个体（底层）与 NMT（叠加）应已同朝向、大致同位置。

---

## 9. `aw_animal_warper` — 非线性 + 质心对齐 + 图谱跟随

**为什么：** 刚体只解决大姿态。剩下的形状差交给 `@animal_warper`。`-align_centers_meth cm` 是 `@Align_Centers` 的质心法（合法选项：`grid` / `cm` / `cm_no_amask`）。  
对比实验：

| 脚本 | 预对齐 | warper 中心对齐 |
|------|--------|-----------------|
| `03_animal_warper.sh` | 有 rigid | `-align_centers_meth OFF` |
| `04_animal_warper_default.sh` | 无 | 默认 |
| **本脚本** | **有 rigid** | **`cm`** |

```bash
aw_animal_warper() {
  AW_EXTRA=()
  if [ -n "${CHARM}" ] && [ -n "${D99}" ]; then
    AW_EXTRA+=(-atlas_followers /opt/workspace/${CHARM} /opt/workspace/${D99} -atlas_abbrevs CHARM D99)
  elif [ -n "${CHARM}" ]; then
    AW_EXTRA+=(-atlas_followers /opt/workspace/${CHARM} -atlas_abbrevs CHARM)
  fi
  if [ -n "${SEG}" ]; then
    AW_EXTRA+=(-seg_followers /opt/workspace/${SEG} -seg_abbrevs SEG)
  fi

  echo "==== 5) @animal_warper（rigid 预对齐 + -align_centers_meth cm）===="
  @animal_warper \
    -input ${SUBJ}_T1w_rigid.nii.gz \
    -input_abbrev ${SUBJ}_anat \
    -base /opt/workspace/${BASE} \
    -base_abbrev NMT2 \
    "${AW_EXTRA[@]}" \
    -skullstrip /opt/workspace/${BMASK} \
    -align_centers_meth cm \
    -outdir /opt/workspace/${OUT}/${SUBJ}_aw \
    -ok_to_exist

  echo "==== @animal_warper 完成 ===="
  ls -la /opt/workspace/${OUT}/${SUBJ}_aw | head -40
  echo "输出目录: ${OUT}/${SUBJ}_aw"
  echo "  ${OUT}/${SUBJ}_aw/QC/init_qc_00.input+base.*.jpg"
  echo "  ${OUT}/${SUBJ}_aw/QC/init_qc_02.input_aff+base.*.jpg"
  echo "  ${OUT}/${SUBJ}_aw/QC/qc_00.wrpd_input+base.*.png"
}
```

单独运行：先 `aw_find_nmt`，工作目录在 `${WORK}`，且已有 `${SUBJ}_T1w_rigid.nii.gz`，再 `aw_animal_warper`。

重点 QC：

| 文件 | 看什么 |
|------|--------|
| `QC/init_qc_00.input+base.*.jpg` | 刚体输入 vs NMT，进 warper 前 |
| `QC/init_qc_02.input_aff+base.*.jpg` | warper 仿射后 |
| `QC/qc_00.wrpd_input+base.*.png` | 非线性 warp 后 |

---

## 一键串起来（容器内）

```bash
aw_run_all() {
  aw_find_nmt
  mkdir -p "${WORK}"
  cd "${WORK}"
  rm -f ${SUBJ}_T1w* ss_* nmt1* rigid* 2>/dev/null || true
  aw_archive_old
  aw_deoblique_lpi
  aw_skullstrip
  aw_rigid_ss_to_nmt
  aw_dice_check
  aw_apply_rigid_full_t1
  aw_qc_after_rigid
  aw_animal_warper
}

aw_run_all
```

只跑刚体诊断（不跑 warper）：

```bash
aw_run_until_rigid() {
  aw_find_nmt
  mkdir -p "${WORK}"
  cd "${WORK}"
  aw_deoblique_lpi
  aw_skullstrip
  aw_rigid_ss_to_nmt
  aw_dice_check
  aw_apply_rigid_full_t1
  aw_qc_after_rigid
}
```

---

## 产物目录

```
derivatives/anat_aw_rigid_cm_repro/
  work/                          # 中间文件
    sub-1908021_T1w_deob.nii.gz
    sub-1908021_T1w_LPI.nii.gz
    sub-1908021_T1w_ss.nii.gz
    ss1_rigid.nii.gz
    sub-1908021_rigid_to_nmt.aff12.1D
    sub-1908021_T1w_rigid.nii.gz
  qc_init_after_rigid.*.jpg      # 刚体后叠图
  sub-1908021_aw/                # @animal_warper 正式输出
    QC/
    *CHARM* / *D99* / *SEG*      # 图谱跟随到个体 / 模板空间
```

日志（宿主机）：`logs/log_05_rigid_cm_repro_sub-1908021_ses-01.txt`（原脚本开头定义了路径；当前脚本主体把输出打到 stdout，可自行重定向）。

---

## 换被试时改什么

容器内改这两行即可，其余函数不用动：

```bash
SUBJ=sub-XXXXXXX
SES=ses-01
ANAT=data/${SUBJ}/${SES}/anat/${SUBJ}_${SES}_T1w.nii.gz
OUT=derivatives/anat_aw_rigid_cm_repro
WORK=${OUT}/work
```

T1 文件名需符合 `{SUBJ}_{SES}_T1w.nii.gz`。
