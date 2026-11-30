# MRI 处理流程报告：DFSC 训练集（npz）的获取过程

- 训练文件：`F:\MRI\project_3\connectome\andi41_dfsc_train.npz`
- 当前规模：56 人（CN 33，SMC 23），`X` 形状 `(56, 7, 116, 116)`，`y` 为 0/1
- 副本：`weakModelZoo/experiments/classification/project1_ADNI/data/` 与 `weakModelZoo/data/`

整体流程：

```
原始 DICOM
  ├─ 盘点与标签整理  scripts/inventory/build_data_inventory.py / manual_labels.csv
  ├─ fMRI 选择与转换  scripts/convert/andi41_select_convert.py  (dcm2niix)
  ├─ DTI 选择与转换   scripts/convert/andi41_dti_convert.py     (dcm2niix)
  ├─ fMRI 预处理      scripts/preproc/fmri_preproc_afni.sh      (AFNI, Docker) -> roi_aal116_ts.1D
  ├─ DTI 连接组       scripts/preproc/dti_connectome_mrtrix.sh  (MRtrix3, Docker) -> SC streamcount csv
  ├─ SC/FC 整理       scripts/connectome/finalize_connectome.py + compute_fc_aal.py -> .npy / FC
  └─ 训练 npz         scripts/connectome/build_andi41_train_npz.py
```
脚本说明见 `scripts/README.md`。

---

## 1. 原始数据盘点与标签整理

**做了什么**

- `scripts/inventory/build_data_inventory.py` 只读扫描 ADNI、ADNI2、ADNI3 目录，合并所有 `temp*.csv` 与 `ADNI3/NC/NC_*.csv`，按 Image Data ID 去重，生成：
  - `image_master.csv`：影像级清单（每个序列一行）
  - `subject_master.csv`：被试级清单（组别、性别、年龄、是否有原始 fMRI/DTI、处理进度）
- 8 名新加入的 NC 没有组别，人工确认后写入 `manual_labels.csv`（Group=CN）。训练脚本会同时读取这两个来源。

**遇到的问题与选择**

| 问题 | 选择 | 原因 |
|---|---|---|
| 数据全放在 ADNI3，有些 CSV 与目录不一致 | 先做只读盘点，不移动、不删除原始数据 | 避免误删；先弄清分布再动数据 |
| 8 名新 NC 的 Image Data ID 为空，去重时被合并掉 | 空 ID 的行单独保留，不参与去重 | 否则会误删这 8 人的记录 |
| 部分被试同时存在于 ADNI/ADNI2/ADNI3 | 目前未合并，保留各自的访视 | 不同日期是不同访视，不是复制；合并策略尚未决定 |

**当前结果**：被试并集 299 人；有 temp CSV 组别的 79 人（CN 54，SMC 33）；有原始 fMRI 与 DTI 的 57 人。

---

## 2. fMRI 序列选择与转换（`scripts/convert/andi41_select_convert.py`）

**选择规则**（代码中的 `list_fmri_series`）

1. 目录名包含 `rsfmri` 或 `fcmri` 的序列才是候选。
2. 有 MB 标记的优先（`MB` 匹配）。
3. 同类中取日期最新的访视。
4. 日期相同则取 DICOM 文件数最多的。

**转换**：`dcm2niix -z y -b y` 生成 `nifti/sub-XXX/func/*.nii.gz` 与 json。TR 取 json 中的 `RepetitionTime`，没有则取 NIfTI 头；仍缺失时 MB 兜底为 0.607 s，否则 3.0 s。

**输出**：`preproc_results/andi41_fmri_manifest.csv`，记录 `is_mb`、`skip_stc`、`tr_s`、`n_volumes` 等，供后续 AFNI 预处理使用。`skip_stc` 直接等于 `is_mb`。

**遇到的问题与选择**

| 问题 | 选择 | 原因 |
|---|---|---|
| 不同访视的 fMRI 质量和日期不同 | 默认取最新访视 | 代码中的工程默认，**未经质量论证**，需要注意 |
| 同一被试可能有 MB 与非 MB 两个序列 | 优先 MB | MB 序列时间分辨率高，是 ADNI 常见的新协议 |
| 旧 CSV 路径与当前数据目录不一致 | 用 `--root data/ADNI3/NC` 指定根目录 | 避免读错目录 |

---

## 3. DTI 序列选择与转换（`scripts/convert/andi41_dti_convert.py`）

**选择规则**（`list_dti_series`）

1. 目录名包含 `dti`，并**排除** FA、ADC、TRACE 等派生图（正则 `REJECT_RE`）。
2. 有 MB 标记的优先，其次取日期最新，再取 DICOM 文件数最多的。

**转换**：`dcm2niix` 生成 `nifti/sub-XXX/dwi/*.nii.gz`、`.bval`、`.bvec`。优先选带 bval 的主 DWI。

**输出**：`preproc_results/andi41_dti_manifest.csv`，`n_dcm` 为 DICOM 文件数（多帧格式下等于体积数）。

**遇到的问题与选择**

| 问题 | 选择 | 原因 |
|---|---|---|
| 目录中混有 FA、ADC 等派生图 | 按目录名排除 | 派生图没有 bval/bvec，无法用于纤维追踪 |
| DTI 协议差异很大（方向数 31–55，矩阵 116/128/256，b 值单壳/多壳） | **未做统一**，直接按原协议处理 | 当时尚未意识到协议混杂的严重性；这是目前的主要隐患 |
| 选择规则没有做质量检查 | 未加入质量筛选 | 缺少统一的质量标准，目前只做了目录层面的筛选 |

---

## 4. fMRI 预处理（`scripts/preproc/fmri_preproc_afni.sh`，AFNI Docker）

**输入**：`nifti/sub-XXX/func/*_task-rest_bold*.nii.gz`，TR 与 `skip_stc` 由 manifest 传入。

**步骤**

| 步骤 | 内容 | 说明 |
|---|---|---|
| 1 | 去掉前 10 个体积 | 让纵向磁化达到稳态 |
| 2 | 切片时序校正（alt+z） | MB 序列跳过（`skip_stc=1`） |
| 3 | 头动校正（`3dvolreg`） | 输出 `motion.1D`，**但后续没有用它做排除** |
| 4 | 平均 EPI → MNI152 仿射配准，应用到全部体积 | **没有 T1**，只能用 EPI 直接配准 |
| 5 | 去除 nuisance（头动 24 参数的导数、白质信号）+ 带通 0.01–0.10 Hz | 常规静息态预处理 |
| 6 | AAL116 平均时间序列 | 输出 `roi_aal116_ts.1D`，每行一个时间点、116 列 |

**遇到的问题与选择**

| 问题 | 选择 | 原因 |
|---|---|---|
| 没有 T1 结构像 | EPI 直接仿射配准到 MNI | 没有其他选择；精度低于 T1 配准，需在报告中说明 |
| 两种协议：TR 0.607 s（MB）与 TR 3.0 s（非 MB） | 按 `skip_stc` 区别处理 | MB 已经同时采集多层，常规 STC 不适用 |
| 序列长度差异大（976 vs 约 197 个体积） | 不统一，直接处理 | 后续分段 FC 会受到影响，见第 6 节 |

---

## 5. DTI 连接组（`scripts/preproc/dti_connectome_mrtrix.sh`，MRtrix3 + AFNI Docker）

**MRtrix 阶段**

| 步骤 | 命令 | 说明 |
|---|---|---|
| 1 | `mrconvert` + `dwidenoise` | 去噪 |
| 2 | 判断壳数（b>50 的唯一值个数） | 单壳：`dwi2response tournier` + `dwi2fod csd`；多壳：`dhollander` + `msmt_csd` |
| 3 | `dwi2tensor` → FA，`b0` 平均 | 用于选种子和配准 |
| 4 | `tckgen`（iFOD2，种子为 FA ≥ 0.1，1,000,000 条流线） | 纤维追踪 |

**AFNI 阶段**

- 把 b0 仿射配准到 MNI，再把 AAL 模板反变换到 DWI 空间（最近邻插值 `NN`）。

**连接矩阵**

- `labelconvert` 把 AAL 标签转为 1–116。
- `tck2connectome -zero_diagonal -symmetric` 生成 116×116 纤维条数矩阵 `*_SC_streamcount.csv`。

**遇到的问题与选择**

| 问题 | 选择 | 原因 |
|---|---|---|
| 单壳与多壳的纤维方向估计方法不同 | 按壳数自动选择 | 多壳可用 msmt_csd，单壳只能用 CSD |
| 方向数少（31、36）时方向估计不稳定 | 未单独处理 | 协议本身的限制，无法靠预处理弥补 |
| 不同矩阵大小（116、128、256）下 ROI 对齐不同 | 未统一，直接用 MNI→DWI 配准 | 当时未发现它对 SC 稀疏度影响很大（4320 组非零连接占比仅 0.458） |
| 1,000,000 条流线是否足够 | 采用固定值 | 常规设定，未做收敛性检验 |

---

## 6. SC 与 FC 整理（`scripts/connectome/finalize_connectome.py`、`compute_fc_aal.py`）

- **SC**：csv 无表头，形状必须为 116×116，转为 `*_SC_streamcount.npy`。
- **FC**：`compute_fc_aal.load_ts` 读取时间序列，`pearson_fc` 计算全序列的皮尔逊相关，`fisher_z` 做 Fisher-z 变换，同时保存 csv 与 QC 图。FC 中的 NaN 边会在日志中统计（`nan_edges`）。

---

## 7. 训练 npz 的构建（`scripts/connectome/build_andi41_train_npz.py`）

**纳入条件**

- 同时有 FC、SC 和时间序列（`roi_aal116_ts.1D`）的被试。
- 排除 `EXCLUDE = {"sub-014S4576"}`（AAL 第 107、108 号 ROI 时间序列为常数，导致 229 条 FC 边为 NaN）。

**标签**

- CN/NC/CONTROL/NORMAL → 0；SMC → 1。
- 若没有组别，才回退到性别（F=0，M=1）。目前 56 人都有组别标签，性别回退未被使用。

**SC 归一化**（`normalize_sc`）

1. `log1p`：流线数分布是长尾的，先压缩。
2. 对称化：`0.5 * (x + x.T)`。
3. 对角线置 0。
4. 除以全矩阵最大值，使数值落在 [0, 1]。

**FC 分段**（`segment_fc`，T=6）

- 把时间序列按体积数平均切成 6 段，每段内算一次皮尔逊相关，NaN 置 0，对角线置 0。
- 段内少于 3 个时间点时，用单位矩阵代替。

**组装**

- 每人得到 `mats = [SC, FC_1, …, FC_6]`，形状 `(7, 116, 116)`。
- 所有人堆叠为 `X`，保存为 `X, y, subject_ids, groups, label_scheme, T`。

**选择的原因**

| 选择 | 原因 |
|---|---|
| T=6 分段 | 与论文一致（论文中的动态 FC 分段数） |
| SC 用 log1p + 最大值归一化 | 流线数分布偏态，直接用会被少数大值主导 |
| FC 用 Fisher-z 之前的皮尔逊相关 | 训练时直接使用，便于与论文比较 |

---

## 8. 已知问题（需要在报告中说明）

1. **协议严重混杂**：DTI 文件数与组别强相关（55：19 CN / 4 SMC；4320：3 CN / 8 SMC）；仅用协议信息的分类器就能达到 AUC 69.9。
2. **fMRI 序列长度不一**：TR 3.0 s 约 197 个体积，每段约 32 个点；TR 0.607 s 约 976 个体积，每段约 162 个点。段越短，FC 越不稳定，这会影响 3.0 s 组的结果。
3. **DTI 方向数、矩阵与 b 值不统一**：对 SC 稀疏度影响很大（非零连接占比：55 为 0.859，4320 为 0.458）。
4. **2880 协议的 b=2 异常**：需要核对 bval 文件。
5. **3 名被试 FC 中有零方差 ROI**：sub-003S4119（ROI 109）、sub-020S5203 与 sub-041S5097（ROI 107、108）。目前仍在训练集中，只有 sub-014S4576 被排除。
6. **头动未作为排除标准**：`motion.1D` 已生成，但构建 npz 时没有使用。
7. **没有 T1，配准精度有限**：EPI 直接配准到 MNI，可能影响 AAL 的位置准确性。
8. **多访视选择未经质量论证**：目前只按日期取最新，没有比较不同访视的质量。

---

## 9. 未来改进建议

- 统一或分层处理 DTI 协议（同一方向数、矩阵与壳数），或在模型中校正协议。
- 对 3 名零方差 ROI 被试，修复或排除。
- 加入头动阈值，剔除头动过大的被试或体积。
- 对 TR 0.607 s 与 3.0 s 的 FC 分段，检查段长是否足够，或对两类数据分开处理。
- 核对 2880 协议的 b 值。
- 如果有条件，补充 T1 结构像，改进 MNI 配准。
