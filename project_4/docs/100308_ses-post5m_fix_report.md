# sub-100308 / ses-post5m 配准异常：排查与修复实验报告

- **对象**：`sub-100308`（MPTP-PINK 纵向队列）`ses-post5m`
- **时间跨度**：2026-12-02 ~ 2026-12-06
- **涉及管线**：`project_4`（DICOM→NIfTI → `@animal_warper` T1→NMT → DWI 拟合/mean_b0 → b0→T1 → FA/MD→NMT → QC/报告）
- **最终状态**：全链指标回到与其他 session 同等水平（anat_dice 0.9148；dwi2t1 Dice 0.8191；FA→NMT 覆盖 67.5%）

---

## 1. 摘要

`sub-100308/ses-post5m` 是全队列中唯一 FA→NMT 严重失败的 session（模板空间 FA 几乎为空、叠加图"发白"）。经逐段排查，**eddy 不是原因、DWI 原始数据不是原因**；真正存在两个叠加的技术问题和一个"量尺"问题：

| # | 问题 | 性质 | 修复 |
|---|---|---|---|
| 1 | b0→T1 单趟刚体精修残留 ~10° 旋转 / ~5 mm 平移；扫描朝向跨 180° 陷阱 | DWI→T1 段 | `06c` 重写：48 朝向假设搜索 + 多趟刚体 + 候选矩阵按实测 Dice 选优 |
| 2 | **AW skull-strip 失败**（掩膜 146 cm³ 含头皮）→ T1→NMT 配准被拖变形，warped T1 只盖住模板脑 60% | T1→NMT 段（上游） | `01b` 重构：重建 57.9 cm³ 脑 mask → 预剥颅重跑 `@animal_warper` |
| 3 | dwi2t1 Dice 用 146 cm³ 坏掩膜当分母（0.556 虚低），与他组 0.83–0.89 不同尺 | 度量 | 用统一脑 mask 重算：0.8191 |

两个问题都修完后，`dti_fa_in_nmt` 非零覆盖从 3.8%（服务端旧跑）/ 34.1%（坏掩膜 warp）提升到 **67.5%**，与健康 session（~70%）一致。

---

## 2. 背景与数据

- 每个 session 一个 T1 + 一个 DTI（100 方向 b=3000）+ 静息 BOLD；`ses-pre`（术前）→ `ses-post1m/2p5m/5m/6m/9m/11m`（MPTP 术后）。
- 模板：`NMT_v2.1_sym_05mm`（成年恒河猴，脑 92.5 cm³）；`sub-100308` 为幼年个体，脑体积在全队列最小。
- T1→NMT 用 `@animal_warper`（含仿射 + 非线性 warp + CHARM/D99 图谱跟随）；DWI 链为 mean_b0（3dTcat/3dTstat 按 bval 抽 b0）→ `3dAllineate` b0→T1 → `3dNwarpApply` FA→NMT（纯 AFNI，不依赖 MRtrix）。
- 输出根：`E:/MRI/project_4/100308/ses-post5m/`；打包树 `F:/MRI/project_4/_packed_results/100308/`。

---

## 3. 问题发现（症状）

1. 打包 QC / PPT 中 `sub-100308/ses-post5m` 的 **FA→NMT 叠加图"发白"**：底层 `dti_fa_in_nmt.nii.gz` 非零体素仅 **3.8%**（其他 session ~70%），p99≈0；拉伸后只剩 NMT 灰底。
2. 服务端指标：FA→NMT Dice **0.72**（`ses-pre` 约 0.83）；本地重跑 b0↔T1 Dice 也偏低。
3. 组内对比（`fa_slices` 等 montage）中该 session 明显异常，且部分图里脑"是歪的"。

---

## 4. 排查与修复历程

### 阶段 0：eddy 前后对比（排除运动/涡流伪影假设）

- **方法**：同一 DWI 分别走无 eddy（基线管线）与 `dwifslpreproc/eddy` 两条路，比较 FA/MD/mean_b0 与 b0→T1（`output/100308/ses-post5m/dwi_eddy_cmp/`）。
- **结果**：FA 相关 **corr = 0.9862**，|ΔFA| 均值 0.0200（p95 = 0.060）；b0→T1 叠加几乎一致。
- **结论**：eddy 与否不改变该异常 → **不是运动/涡流伪影问题**，也不是"要不要跑 eddy"的问题。

### 阶段 1：定位到 FA→NMT 体积"几乎是空的"

- **观察**：`dti_fa_in_nmt` 非零 3.8% vs 他组 70%；而 FA 在**原生空间**正常（p90 对比度、脑体积与他组同量级）。
- **结论**：坏在**变换链**（b0→T1→NMT），不在 DWI 数据本身。DWI 原始质量指标（运动、censor、FA p90）与他组无差别。

### 阶段 2：朝向/倾斜陷阱与单趟刚体残留

- **观察**：`b0_in_t1` 里的脑在有些图里是"歪的"；部分 montage（如 `fa_slices_sespre.png`）脑明显倾斜。
- **事实澄清**（两个不同的"歪"）：
  1. **原生空间的倾斜是物理头位**：猴的立体定位/线圈姿势本来就有 roll/pitch/yaw；b0 必须匹配原生 T1 的物理倾斜（AW 内部 RIP 置换后相对坐标框更显斜）——这不是错误。
  2. **montage 倾斜是报告脚本画错空间**：`build_preproc_report_ppt.py` 的 `fig_fa_slices_grid()` 取的是原生 `dti_fa.nii.gz` 而非模板空间 `dti_fa_in_nmt.nii.gz` → 已改为优先读 `align_aw/dti_fa_in_nmt.nii.gz`，模板空间脑即"摆正"。
- **定量**：对 mean_b0 施加 ±10°/±5°/±2° 旋转扰动扫 NCC（`check_residual_dwi2t1.py`），发现单趟 `3dAllineate -warp shift_rotate` 后仍残留 **~10.1° 旋转 + ~5 mm 平移**；且 3dAllineate 在 ±180° 朝向上会掉局部极小（Dice≈0.006）。
- **修复**：重写 `06c_dwi2t1_autofix.sh`：
  1. **朝向自判**：48 个旋转假设 × mask-Dice 实测选优（`06b`/`init_dwi2t1_orient_search.py`）；
  2. **多趟刚体精修**：15°/12mm → 8°/8mm → 4°/4mm，纯 `shift_rotate`（禁缩放/剪切，防"放大体积刷 Dice"）；
  3. **候选矩阵按实测 Dice 选优**：`cat_matvec` 乘法顺序有歧义 → 生成 `_identity/_pass_1..3/_cA.._cD` 全部候选，逐一重采样 mask 实测 Dice（顺带修了 `cat_matvec` 需 `-ONELINE`、`3dcopy` 需 `-overwrite` 等小坑）。
- **结果**：dwi2t1 Dice **0.5561**、99.5% DWI mask 落入 T1 mask、NCC 0.610。

### 阶段 3：0.556 是不是"还不够好"？—— 理论上限分析

- DWI mask 454,446 体素 vs T1 mask 1,171,062 体素 → Dice 理论上限
  \[
  \frac{2\times 454446}{454446+1171062} = 0.5589
  \]
- 实测 0.5561 = **上限的 99.5%**，且包含率 99.5%、无体积作弊（纯刚体）。
- **结论**：DWI→T1 段已到天花板；数值"偏低"是因为 T1 掩膜本身体积偏大（见阶段 5），不是配准差。

### 阶段 4：为什么全队列只有 100308 差？

- DWI 质量无差别；100308 脑体积最小（47.6 cm³ vs 他组 53.9–73.3 cm³）、髓鞘化最低（FA 均值 0.221）、与成年 NMT 模板形态差距最大（幼年脑）。
- **结论**：个体层面"略差"是发育因素，可接受；但**不解释 post5m 的塌方**。

### 阶段 5：为什么 100308 只有 post5m 塌方？—— 双因素

1. **头位突变**：post5m 的 T1 与 DWI 两次扫描之间头位差 **~25°**（其他 session 仅 1–5°）→ 单趟刚体搜索最容易失败的场景。
2. **T1→NMT 本身就差**：`anat_dice` 按 session 全表：

   | session | pre | post1m | post2p5m | **post5m** | post6m | post9m | post11m |
   |---|---|---|---|---|---|---|---|
   | anat_dice | 0.9257 | 0.9277 | 0.9259 | **0.7505** | 0.9276 | 0.9277 | 0.9213 |

- 用户判断正确：**06c 修好 b0→T1 不够，T1→NMT 才是上游瓶颈** → 触发阶段 6 的重构。

### 阶段 6：T1→NMT 深挖 —— 病根是 skull-strip，不是配准

关键量化（对比同个体健康 session `ses-pre`）：

| 证据 | post5m | ses-pre | 说明 |
|---|---|---|---|
| AW skull-strip 后 nsu 体积 | 97.3 cm³（脑+头皮） | 53.3 cm³（干净） | 剥颅失败，掩膜 146 cm³ 含整个头皮 |
| warped T1 覆盖模板脑 | 55.7 / 92.5 cm³ = 60% | 79.7 cm³ = 87% | 覆盖缺口 |
| Dice = 体积上限？ | 2×55.7/(55.7+92.5)=**0.7517** ≈ 实测 0.7505 | 0.9257 ≈ 上限 0.927 | Dice 被体积卡死 |
| 位置精度 | COM 差 **1.2 mm**，包含率 **100%** | 同样好 | **配准位置本来是对的** |

- **结论**：坏掩膜（含头皮）进入配准代价函数 → warp 被拖变形，把脑"压缩"到只盖模板脑 60%；位置对、覆盖缺。**修好掩膜即可救活整条链**。
- 同时发现"量尺"问题：06c 的 0.556 是对着这个 146 cm³ 坏掩膜算的，与他组 0.83–0.89 不同尺子。

### 阶段 7：重构修复 `01b_anat_brainmask_autofix.sh`（本次执行）

1. **重建被试空间脑 mask**：`3dSkullStrip`（57.9 cm³）∪ DWI mask 候选 → 填洞，按快速仿射实测 Dice 选优。
2. **快速仿射验证**（先于重跑，2 分钟出结论）：

   | 候选 | 体积 | 快速仿射 Dice（T1→NMT） |
   |---|---|---|
   | cand_A = 3dSkullStrip | 57.9 cm³ | **0.9185**（warped 100 cm³ ≈ 模板 92.5） |
   | cand_B = A ∪ DWI | 79.7 cm³ | 0.7937（撑太大） |

   → 纯仿射就回到他组 0.92–0.93 水平，**证实 mask 是唯一病根**。
3. **重跑 `@animal_warper`**：这版 AFNI 无 `-brainmask` 选项（第一次重跑因此失败，已回滚）→ 改为**预剥颅 T1 作 `-input`**（另加 `-no_surfaces` 提速；管线无 surfaces 消费者）。旧 AW 备份为 `sub-100308_aw_OLD_*`。
4. **全链重跑**：`06c` 以 `SKIP_SEARCH=1` 复用已验证的 dwi2t1 矩阵，仅换新 T1→NMT warp 重出 b0/FA/MD→NMT 与 QC。
5. **统一量尺**重算指标 + 四联图 + 新旧对比图。

---

## 5. 最终结果

| 指标 | 修复前 | 修复后 | 健康 session 参考 |
|---|---|---|---|
| anat_dice（T1→NMT） | 0.7505 | **0.9148** | 0.92–0.93 |
| dwi2t1 Dice（统一脑 mask） | 0.5561（坏掩膜量尺） | **0.8191** | 0.83–0.89 |
| b0↔T1 NCC | 0.610 | 0.599（同矩阵） | — |
| FA→NMT 非零覆盖 | 3.8%（服务端）/ 34.1%（坏 warp） | **67.5%** | ~70% |
| warped T1 覆盖模板脑 | 60% | ≈ 88% | 87%（pre） |

新旧对比（上=旧，下=新；青线=NMT 脑轮廓）：

- `docs/preproc_report/figs/compare_100308_post5m_brainmask_fix/fa_on_nmt_before_after.png`
- `docs/preproc_report/figs/compare_100308_post5m_brainmask_fix/t1_on_nmt_before_after.png`

标准四联图（均含 axi/cor/sag）：

- T1 on NMT：`E:/MRI/project_4/100308/ses-post5m/qc/anat_t1_on_nmt.*.png`
- EPI on NMT：`qc/epi_on_nmt.*.png`（验证 `qc/epi_on_t1.*.png`）
- FA on T1：`dwi/align_aw/qc_fa_on_t1.*.png`
- b0 in T1：`dwi/align_aw/qc_b0_on_t1.*.png`

---

## 6. 根因总结

1. **主根因（上游）**：`@animal_warper` 在该 session 的 skull-strip 失败（掩膜含头皮），把 T1→NMT 仿射+非线性拖变形；位置精度本来就好（COM 1.2 mm），只有覆盖被"压缩"。诱因候选：T1 与模板间 ~25° 头位差 + 幼年脑形态/对比度。
2. **次根因（下游）**：b0→T1 单趟刚体精修的局部极小（~10° 残留）与跨 180° 朝向陷阱；由 06c 的 48 朝向搜索 + 多趟刚体 + 实测 Dice 选优解决。
3. **度量陷阱**：dwi2t1 Dice 的分母用了坏掩膜（146 cm³），造成"06c 还不够好"的错觉；实际 06c 在修完后已达 0.8191（同尺子下与他组 0.83–0.89 齐平）。
4. **已排除**：eddy（FA corr 0.986）、DWI 原始质量、个体发育因素（只解释"略差"，不解释塌方）。

---

## 7. 产出清单

**脚本（`project_4/scripts/`）**

| 文件 | 作用 |
|---|---|
| `06c_dwi2t1_autofix.sh` | 48 朝向自判 + 多趟刚体 + 候选矩阵 Dice 选优 + NMT warp + QC；支持 `SKIP_SEARCH=1` |
| `06b_dwi2t1_search.sh` / `init_dwi2t1_orient_search.py` | 朝向/初始化搜索 |
| `check_residual_dwi2t1.py` / `.sh`、`_inner_residual_check.sh` | 残留旋转/平移量化 |
| `01b_anat_brainmask_autofix.sh`、`_inner_anat_brainmask.sh` | **本次重构**：脑 mask 重建 + 快速仿射验证 + 预剥颅重跑 AW |
| `qc_four_panels.sh`、`_inner_four_panels.sh` | 四联 QC 图 |
| `qc_compare_before_after.py`、`compare_two_runs_qc.py`、`qc_compare_subjects.sh` | 新旧/跨被试对比图 |
| `eval_dwi2t1_masks.py`、`diag_dwi2t1_geometry.py`、`orient_autofix_dwi2t1.py`、`check_residual_dwi2t1.py` 等 | 诊断工具 |

> 2026-12-06 清理：06c 诊断线（06b/06c/朝向搜索/残留检查等）与 eddy 一次性脚本已移至 `scripts/_archive/`；当前主路线为 **01b（skull-strip 修复 AW）+ `06_dwi_qc_aw.sh`（旧 DWI 方法）**，06c 仅在遇到朝向陷阱 session 时从 `_archive/` 取用。

**文档/报告**

- 本报告：`docs/100308_ses-post5m_fix_report.md`
- PPT 生成器修复：`docs/preproc_report/build_preproc_report_ppt.py`（`fig_fa_slices_grid()` 改用 `dti_fa_in_nmt.nii.gz`）

**数据（`E:/MRI/project_4/100308/ses-post5m/`）**

- `anat_aw/sub-100308_aw/`（新 AW；旧版保留 `sub-100308_aw_OLD_*`）
- `anat_aw/_fixmask_sub-100308/`（候选 mask、快速仿射验证、日志）
- `dwi/align_aw/`（dwi2t1 矩阵、b0/FA/MD in T1 & NMT、Dice 记录、QC 图）
- `output/100308/ses-post5m/dwi_eddy_cmp/`（阶段 0 eddy 对比）

---

## 7b. 消融实验：新 T1→NMT + 旧 DWI 方法（2026-12-06 补做）

**目的**：验证"只需修 T1→NMT，DWI 段沿用旧 `06_dwi_qc_aw.sh` 是否足够"。

**设置**：AW 用 01b 修复后的 skull-strip 版（同上）；DWI 段改跑旧方法 `06_dwi_qc_aw.sh`（deoblique→LPI→RIP refit→单趟 `3dAllineate -cost lpc+ZZ`，T1 权重改用 3dAutomask）。06c 结果备份于 `dwi/align_aw_06c_ref/`。

| 指标 | 旧 DWI 方法（本次） | 06c（新方法） | 健康 session 参考 |
|---|---|---|---|
| Dice_dwi_vs_t1（各自尺子） | **0.8883** | 0.8191 | 0.83–0.89 |
| dwi mask vs 01b 固定脑 mask（统一尺） | **0.8957**（inside 90.6%） | 0.8249（inside 83.3%） | — |
| FA→NMT 非零覆盖 | 67.8% | 67.5% | ~70% |
| 两种方法 dwi mask 互相 Dice | 0.8656 | — | — |

**结论**：

1. **修好 T1→NMT 后，旧 DWI 方法完全够用**（Dice 0.888–0.896、FA 覆盖 67.8%），已回到健康区间；FA→NMT 与 06c 几乎重合（见 `compare_100308_post5m_brainmask_fix/fa_on_nmt_06c_vs_old06.png`）。
2. 旧方法甚至略优于 06c（统一尺 0.896 vs 0.825），原因：06c 的 dwi2t1 矩阵与朝向选优是在**旧的坏掩膜**尺子下拟合/挑选的（`SKIP_SEARCH=1` 又复用了它）；旧方法本次以 3dAutomask（正确脑）为权重新拟合了矩阵。
3. 推论：**DWI 段的 06c 机制（48 朝向搜索 + 多趟刚体）只在真正的朝向陷阱 session 才必要**；若继续用 06c，应在修复掩膜后**完整重跑**（勿 `SKIP_SEARCH`），让选优用好尺子。

---

## 8. 经验与教训

1. **"Dice 低"先查体积上限**：两个 mask 体积差大时，Dice 天花板可能远低于 1.0；先算 \(2n_a/(n_a+n_b)\) 再评价配准。post5m 的 0.7505 与 0.5561 都是被体积上限卡死的。
2. **配准差 ≠ 位置差**：COM 偏移 + 包含率 + 体积上限三个量能把"位置错"与"覆盖缺"分开；本例位置一直是对的。
3. **上游污染会传染下游**：skull-strip 坏 → T1→NMT warp 变形 → 所有以 NMT 为终点的体积（FA/b0/EPI）全部打折。修一个掩膜，全链复活。
4. **量尺要统一**：跨 session/跨被试比较前先确认 mask 定义一致，否则"某某更差"可能是尺子不同。
5. **重跑前先做 2 分钟快速验证**：候选 mask + 纯仿射就能预判 AW 重跑会不会成功（本次 0.9185 直接给了信心），比盲跑 30–90 分钟划算。
6. **工具版本陷阱**：`@animal_warper` 无 `-brainmask`（help 文案与实际选项不符）；`cat_matvec` 需 `-ONELINE`；失败重跑前先备份原输出目录。

---

## 9. 后续建议

1. **回填其他 session 的量尺**：用统一脑 mask 重算全队列 dwi2t1 Dice，更新打包 QC 的 `anat_dice`/`dwi_dice` 对照表。
2. **把 01b 纳入常规入口**：凡 `anat_dice < 0.85` 自动触发 `01b_anat_brainmask_autofix.sh`（mask 候选 + 快速仿射阈值判定），不必手工发现。
3. **幼年个体模板策略**：100308 等幼年个体与成年 NMT 形态差距大，若后续要做纵向形态学，考虑年龄匹配模板或显式 `-supersize`/`-init_scale`。
4. **重跑打包与 PPT**：用新结果重建 `_packed_results` 与组间 montage，确认报告中 post5m 与其他 session 一致。
