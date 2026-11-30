# scripts_v7 — 连接组跨 session 分析（病灶纵向）

单被试 `sub-092390`：全 D99 connectome 稳定性 + PrCO 子网络 FC/SC（含 **比例 SC**）+ 病灶重叠。

## 文件

| 脚本 | 作用 |
|------|------|
| `connectome_multises_similarity.py` | 全 parcellation FC/SC，session×session 相似性 |
| `prco_subnetwork_longitudinal.py` | PrCO 边 FC + SC 比例 + 病灶 PrCO 体积，合并 Figure |
| `motor_roi_longitudinal.py` | **PrCO + F1(M1)/F2/F4/F5** 运动皮层 FC/SC + 病灶重叠 |
| `d99_motor_roi_config.py` | 运动皮层 ROI 名称、ID、边对定义 |
| `run_sub092390.sh` | 一键：prco_edge_compare → connectome_multises → prco_subnetwork_long → motor_roi_long |

## 运行

```bash
bash scripts_v7/run_sub092390.sh
```

## 输出

### `{subj-root}/connectome_multises/`

| 文件 | 含义 |
|------|------|
| `fc_session_similarity.csv/png` | 全 D99 FC session 相似性 |
| `sc_session_similarity.csv/png` | 全 D99 SC session 相似性 |
| `fc/sc_delta_vs_ses-01.csv` | 相对基线全矩阵 delta |

### `{subj-root}/prco_subnetwork_long/`（对标文献 §3.2）

| 文件 | 含义 |
|------|------|
| `prco_subnetwork_long.csv` | FC + SC count/proportion + 病灶 PrCO 合并长表 |
| `sc_prco_proportion_long/wide.csv` | **比例 SC** = 边纤维数 / 全脑 assigned streamlines |
| `prco_subnetwork_longitudinal.png` | 四面板：FC / SC count / SC% / 病灶∩PrCO |
| `summary.txt` | 摘要（含 SC 中 PrCO 节点是否缺失） |

### `{subj-root}/prco_edge_compare/`（由 v6 脚本生成）

PrCO 边 FC/SC 明细表与折线图。

### `{subj-root}/motor_roi_long/`

| 文件 | 含义 |
|------|------|
| `motor_roi_fc_long/wide.csv` | F1/F2/F4/F5/PrCO ↔ SII 及运动区内部边 FC |
| `motor_roi_sc_long/wide.csv` | 同上 SC count / 比例 SC |
| `motor_roi_lesion_long.csv` | 各运动区病灶重叠体积 |
| `motor_roi_combined_long.csv` | FC + SC + 病灶合并长表 |
| `figures/fc_vs_F1_motor.png` | 锚点 F1 × **运动/前运动** partner（4 条） |
| `figures/fc_vs_F1_sensory.png` | 锚点 F1 × **体感/躯体感觉** partner（5 条：SII/PE/PEc/PEa/PF-PFG） |
| `figures/fc_vs_F1_parietal.png` | 锚点 F1 × **顶叶/顶内沟**（VIP/MIP/AIP，3 条） |
| `figures/sc_vs_*_{motor,sensory,parietal}.png` | 6 锚点 × 3 类 = 18 FC + 18 SC |
| `summary.txt` | 摘要（含 ses-01→09 变化） |

**注意**：DWI connectome 中 F1/F2/F4/F5 各 session 均有；PrCO 仍可能仅部分 session 存在。

**依赖**：`scripts_v6` 的 `04_pp_roi`、`09_connectome`；可选 `lesion_nmt/lesion_d99_overlap.csv`。
