# scripts_v3 结果查看

**V3 专注：AW 对齐 + AP + PP（ROI）。**  
流程：T1 朝向纠正 → `@animal_warper`（NMT v2.1）→ `afni_proc.py` 静息态 → `04_pp_roi`（`3dNetCorr`）。  
DWI / 纤维见 `scripts_v4` / `scripts_v5`。不做视觉/听觉种子相关。

| 步骤 | 输出（宿主机） | 容器内 |
|------|----------------|--------|
| T1 配准 | `e:/MRI/project_2_v3/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw/` | `/opt/workspace/output_v3/${SUBJ}/${SES}/anat_aw/${SUBJ}_aw/` |
| 静息 AP | `.../func_rest/${SUBJ}_${SES}.rest.results/` | `/opt/workspace/output_v3/${SUBJ}/${SES}/func_rest/${SUBJ}_${SES}.rest.results/` |
| PP ROI | `.../func_pp/` | `/opt/workspace/output_v3/${SUBJ}/${SES}/func_pp/` |

项目入口还有 junction：`f:/MRI/project_2/output_v3/` → 同一套 E 盘文件。

AP 体素前缀（与 project_1 示例不同）：`pb00=tcat`，`pb01=tshift`，**`pb02=volreg`**，`pb03=blur`，`pb04=scale`。

切换被试/session 时只改下面两个变量。`RID` 会出现在几乎所有 AP 文件名里。

```bash
export SUBJ=sub-16093
export SES=ses-01          # ses-02 ses-03 ...
export RID=${SUBJ}_${SES}.rest
export ROOT=/opt/workspace/output_v3/${SUBJ}/${SES}
```

---

## 0. 进入 Docker（Windows）

GUI 需要本机 X server（VcXsrv / GWSL），并允许连接。Git Bash 先关路径转换：

```bash
export MSYS_NO_PATHCONV=1
export DISPLAY=host.docker.internal:0

# AFNI
docker run --rm -it \
  -e DISPLAY=$DISPLAY \
  -v f:/MRI/project_2:/opt/workspace \
  -v e:/MRI/project_2_v3:/opt/workspace/output_v3 \
  -v f:/MRI/AFNI_learn/demo/MACAQUE_DEMO_REST/NMT_v2.1_sym:/opt/workspace/atlas/NMT_v2.1_sym:ro \
  afni/afni_make_build:latest bash

```

以下 `cd` / `afni` 在 AFNI 容器里执行。

---

## 1. T1 配准检查

先看静图（宿主机浏览器或图片查看器即可）：

```text
$ROOT/anat_aw/qc_orient_before_aw.*.png     # 朝向纠正后、AW 前
$ROOT/anat_aw/qc_aw_t1_on_nmt.*.png         # T1 叠在 NMT 上
$ROOT/anat_aw/${SUBJ}_aw/QC/init_qc_*.jpg   # 00 输入  01 shift  02 affine  03 非线性
$ROOT/anat_aw/${SUBJ}_aw/QC/qc_00.wrpd_input+base.*   # 模板空间：翘曲 T1 + NMT
```

AFNI：模板空间。第一个是 underlay，其余在 AFNI 里用 **OLay** 切换。建议透明度约 50%，或反复开关 overlay 看边缘是否重合。

| 文件 | 是什么 | 怎么看、怎样算好 |
|------|--------|------------------|
| `NMT_v2.1_sym_05mm_SS.nii.gz` | NMT 去颅骨模板，配准目标。固定当 **underlay**。 | 不评判这个文件。轴位/冠状/矢状都应是标准猕猴姿势（鼻朝上或朝前、左在左）。 |
| `${SUBJ}_anat_warp2std_nsu.nii.gz` | **本猴 T1** 变到模板空间：去颅骨 + 强度均匀化。AP 用的就是这一份。主检查对象。 | Overlay 到 NMT 上。脑轮廓、中线、侧脑室、小脑、颞极应贴住模板。开关 overlay 时应像同一只脑。左右不能反。差：整体平移、旋转、半脑错位、小脑悬空。 |
| `${SUBJ}_anat_warp2std_ns.nii.gz` | 同上，去颅骨但 **未** unifize。几何与 nsu 相同。 | 看去颅骨是否干净：脑缘应贴 NMT，不应残留头皮/下颌。对比发黑、unifize 看着怪时改看这个。 |
| `${SUBJ}_anat_warp2std.nii.gz` | 同上，**还带着颅骨**。 | 只确认头也变过去了。不要用头皮对齐当“配准好”。脑内部仍应对上 NMT。 |
| `NMT_v2.1_sym_05mm_brainmask.nii.gz` | 模板脑二值 mask（1=脑）。 | Overlay 到 nsu 上。猴脑组织应填满 mask；mask 外不应有大脑，mask 内不应有大块头皮。缺口=覆盖不足。 |
| `CHARM_in_NMT_v2.1_sym_05mm.nii.gz` | CHARM 皮层层级图谱，**已经在 NMT 空间**（不是这只猴变出来的）。 | 叠在 **warp2std_nsu** 上（叠在 NMT 本身没有意义）。沟回边界（STS、距状沟等）应落在对应 ROI 边上。只检查粗结构，不要要求每块都严丝合缝。 |
| `D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz` | D99 更细的皮层分区，同样已在 NMT 空间。 | 同 CHARM，分区更碎。额极、眶额容易因个体差异对不齐；中线、中央沟、距状沟对上即可。 |

检查顺序：先 `nsu` vs NMT（整体几何）→ `ns`（去颅骨）→ `brainmask`（覆盖）→ CHARM/D99 叠在 nsu 上（解剖标志）。

```bash
cd ${ROOT}/anat_aw/${SUBJ}_aw

afni \
  NMT_v2.1_sym_05mm_SS.nii.gz \
  ${SUBJ}_anat_warp2std_nsu.nii.gz \
  ${SUBJ}_anat_warp2std_ns.nii.gz \
  ${SUBJ}_anat_warp2std.nii.gz \
  NMT_v2.1_sym_05mm_brainmask.nii.gz \
  CHARM_in_NMT_v2.1_sym_05mm.nii.gz \
  D99_atlas_in_NMT_v2.1_sym_05mm.nii.gz
```

AFNI：个体空间（NMT / 图谱是否翘回自己的 T1）。

```bash
cd ${ROOT}/anat_aw/${SUBJ}_aw

afni \
  ${SUBJ}_anat_nsu.nii.gz \
  ${SUBJ}_anat_ns.nii.gz \
  ${SUBJ}_anat.nii.gz \
  NMT2_in_${SUBJ}_anat.nii.gz \
  CHARM_in_${SUBJ}_anat.nii.gz \
  D99_in_${SUBJ}_anat.nii.gz \
  SEG_in_${SUBJ}_anat.nii.gz \
  ${SUBJ}_anat_mask.nii.gz
```

朝向纠正（轴位/冠状是否还对调、矢状左右）：

```bash
cd ${ROOT}/anat_aw/work

afni \
  ${SUBJ}_T1w_LPI_raw.nii.gz \
  ${SUBJ}_T1w_LPI.nii.gz \
  nmt1.nii.gz
```

`LPI_raw` = 只去斜、未纠正朝向；`T1w_LPI` = RIP 纠正后（AW 实际输入）。

---

## 2. 查看 AP（模板空间，切换 overlay）

全部是 **1.25 mm、NMT 空间**（`+tlrc`）。第一个当 underlay，其余用 **OLay** 切换。本流水线：`pb00=tcat`，`pb01=tshift`，**`pb02=volreg`**，`pb03=blur`，`pb04=scale`。

建议底图用 `anat_final`，先叠 `final_epi_vr_base` 看对齐，再换 mask / TSNR / 时间序列。

| 文件 | 是什么 | 怎么看、怎样算好 |
|------|--------|------------------|
| `anat_final.${RID}+tlrc` | AP 最终解剖：AW 的去颅 T1 变到模板并重采样到 EPI 网格。固定当 **underlay**。 | 应与 NMT 轮廓一致（T1 配准已查过）。左右、中线正常即可。 |
| `final_epi_vr_base_min_outlier+tlrc` | 运动校正用的那一帧 EPI（outlier 最少的 volume），已经 e2a + 变到模板。对齐主检查。 | Overlay 到 `anat_final` 上。EPI 脑缘、脑室、小脑应贴住 T1。猕猴 EPI 覆盖常小于 T1（本脚本有 `-partial_coverage`），边缘缺一圈可以，**不能整体平移/左右反**。差：EPI 漂在颅外、差一个脑回、上下错开。 |
| `NMT_v2.1_sym_05mm_SS.nii.gz` | NMT 去颅模板。 | 叠在 `anat_final` 上再确认 T1–模板；或当底图对比 EPI 是否也在标准空间。 |
| `mask_anat.${RID}+tlrc` | T1 脑 mask（模板空间）。 | 应罩住 `anat_final` 的脑，不吃头皮。比 EPI 覆盖通常更大。 |
| `full_mask.${RID}+tlrc` | 只根据 EPI 做的 automask。 | 应落在脑内；比 `mask_anat` 小一圈正常。若罩到颅外或只剩半个脑，EPI 对齐或去噪有问题。 |
| `mask_epi_anat.${RID}+tlrc` | **EPI ∩ 解剖**，AP 统计/TSNR 用的分析 mask。 | 应盖住有 EPI 信号的皮层，不要颅外、不要大块空腔。ses-01 解剖/EPI Dice ≈ 0.65（猕猴 FOV 小于 T1，不必追求 0.9）。Dice 很低或 mask 错位 = 对齐失败。 |
| `TSNR.${RID}+tlrc` | 回归后的时间信噪比（均值/标准差）。 | 脑内应偏高、均匀；眶额、颞极、耳道旁偏低正常。整脑都暗、或只有一条亮带 = 配准/运动/缩放有问题。ses-01 平均 ≈ 149。 |
| `pb02.${RID}.r01.volreg+tlrc` | 运动校正 + 对齐解剖 + 变到模板后的 **原始强度** 时间序列（未平滑）。 | 播时间轴：头不应跳；结构应一直贴住 `anat_final`。这是看“对齐后的 BOLD”最干净的一档。 |
| `pb03.${RID}.r01.blur+tlrc` | 对 volreg 做 **2 mm** 平滑。 | 比 pb02 糊。只确认没有平滑出脑外一圈假信号。 |
| `pb04.${RID}.r01.scale+tlrc` | 按体素均值缩放到约 100（百分信号）。 | 脑内大约在 100 上下。用来确认 scale 正常；对齐仍看 pb02 / final_epi。 |
| `all_runs.${RID}+tlrc` | 各 run 的 scale 拼在一起（本数据只有 1 个 run，几乎等于 pb04）。 | 与 pb04 同样看法。多 run 时用来一次看完全部时间点。 |
| `errts.${RID}.tproject+tlrc` | 回归运动/基线等之后的 **残差**，静息态后续分析用它。 | 不应再看见头的轮廓在“走路”；脑内应接近噪声。若残差里还有明显脑结构在动，运动没回归干净。 |

检查顺序：`anat_final` + `final_epi`（EPI–T1）→ `mask_epi_anat`（分析掩膜）→ `TSNR`（信号质量）→ `pb02` 播时间（对齐是否稳）→ `errts`（残差是否干净）。

```bash
cd ${ROOT}/func_rest/${RID}.results

afni \
  anat_final.${RID}+tlrc \
  mask_epi_anat.${RID}+tlrc \
  TSNR.${RID}+tlrc \
  errts.${RID}.tproject+tlrc \
  all_runs.${RID}+tlrc \
  pb02.${RID}.r01.volreg+tlrc \
  pb03.${RID}.r01.blur+tlrc \
  pb04.${RID}.r01.scale+tlrc \
  final_epi_vr_base_min_outlier+tlrc \
  full_mask.${RID}+tlrc \
  mask_anat.${RID}+tlrc \
  NMT_v2.1_sym_05mm_SS.nii.gz
```

HTML QC：

```text
${ROOT}/func_rest/${RID}.results/QC_${RID}/index.html
```

文字摘要：

```bash
grep -E "Dice|TSNR|censor fraction|average motion|TRs censored" \
  ${ROOT}/func_rest/${RID}.results/out.ss_review.${RID}.txt
```

ses-01 参考：解剖/EPI Dice ≈ 0.65，解剖/模板 Dice ≈ 0.96，TSNR ≈ 149，剔除 0 TR。

---

## 3. 静息态处理中间步（个体空间 `+orig`）

这些还在 **扫描空间**，用来查 EPI–T1 刚对齐时有没有整体错位（模板空间的问题有时是从这里带来的）。

| 文件 | 是什么 | 怎么看、怎样算好 |
|------|--------|------------------|
| `vr_base_min_outlier+orig` | 选来做运动校正基线的那一帧 EPI。 | 底图。应是脑子，不是全黑/全噪。 |
| `vr_base_min_outlier_unif+orig` | 上面那帧做了 local unifize，给 `align_epi_anat` 用。 | 对比更平，方便看对齐；几何与 vr_base 相同。 |
| `${SUBJ}_anat_nsu+orig` | 去颅、unifize 的 T1，**还没**往 EPI 上对齐。 | 和 EPI 可能差一截，这是对齐前。 |
| `${SUBJ}_anat_nsu_al_junk+orig` | T1 **对齐到 EPI 之后**（e2a）。主检查。 | Overlay 到 `vr_base` 上，脑缘应贴住。差：T1 漂在 EPI 外面、差十几 mm（以前 demo 的 Y 向错位就是这类）。 |
| `pb00.${RID}.r01.tcat+orig` | 去掉开头 4 个 TR 后的原始 BOLD。 | 播时间看原始运动；对齐不看这个。 |
| `pb01.${RID}.r01.tshift+orig` | 切片时间校正后。 | 和 pb00 几乎一样，只是时间轴更齐。 |

```bash
cd ${ROOT}/func_rest/${RID}.results

afni \
  vr_base_min_outlier+orig \
  vr_base_min_outlier_unif+orig \
  ${SUBJ}_anat_nsu+orig \
  ${SUBJ}_anat_nsu_al_junk+orig \
  pb00.${RID}.r01.tcat+orig \
  pb01.${RID}.r01.tshift+orig
```

运动 / outlier：

```bash
cd ${ROOT}/func_rest/${RID}.results

1dplot -sepscl -volreg dfile_rall.1D
1dplot motion_${RID}_enorm.1D
1dplot outcount_rall.1D
```

---

## 4. PP ROI（`func_pp`）

```text
${ROOT}/func_pp/${SUBJ}_epi_CHARM_in_NMT_*.netcc
${ROOT}/func_pp/*_CC.svg
```

矩阵热图 SVG 可直接用浏览器打开；`.netcc` 用 AFNI `fat_mat2d_plot.py` 或文本查看。

---

## 5. 换 session 示例

```bash
export SUBJ=sub-16093 SES=ses-02
export RID=${SUBJ}_${SES}.rest
export ROOT=/opt/workspace/output_v3/${SUBJ}/${SES}

cd ${ROOT}/func_rest/${RID}.results
afni \
  anat_final.${RID}+tlrc \
  mask_epi_anat.${RID}+tlrc \
  TSNR.${RID}+tlrc \
  errts.${RID}.tproject+tlrc \
  all_runs.${RID}+tlrc \
  pb02.${RID}.r01.volreg+tlrc
```
