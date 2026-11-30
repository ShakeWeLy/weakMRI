# MRI

猕猴 / 人脑 MRI 预处理与分析脚本仓（只含代码、说明与轻量 atlas）。

## 包含内容

各 `project_*/` 下：

| 路径 | 说明 |
|------|------|
| `scripts/`、`scripts_v*` | 管线脚本 |
| `readme.md` / `README.md` | 项目说明 |
| `atlas/` | 轻量模板/图谱（不含巨型 `.tgz` 与 NMT v2.0 全量包） |
| 其他见各项目 README | 如 `project_4/pack_session_results.sh` |

不入库：`data/`、`output/`、原始 DICOM/NIfTI、轨迹 `.tck`、大 FOD 等。

## 空目录

Git 不跟踪空文件夹；需要占位的目录内有 `.gitkeep`。

## 图谱补全

`project_1` / `project_2` 的完整 NMT v2.0 包请自行下载到 `atlas/`（见各目录说明）。`project_4` / `project_5` 的轻量 `.nii.gz` 已纳入。
