# scripts_v3

**专注：T1→NMT（AW）对齐、静息态 AP、PP（ROI 功能连接）。**

不做 DWI / 纤维追踪：预处理见 `scripts_v4`，追踪与连接组见 `scripts_v5`。

## 文件

| 脚本 | 作用 |
|------|------|
| `01_setup_nmt.sh` | 检查 NMT v2.1 |
| `02_animal_warper.sh` | T1 → NMT（`@animal_warper`） |
| `02_ablation/` | AW 朝向/配准消融（逐步对比 QC） |
| `03_afni_proc_rest.sh` | REST `afni_proc.py` |
| `04_pp_roi.sh` | ROI 后处理（`3dNetCorr`，demo `do_30_pp_roi`） |
| `run_aw_ap.sh` | 单 session 入口：AW → AP → PP |
| `_config.sh` | 路径 / Docker / 朝向参数 |

查看结果：`README_view.md`。

## 运行

```bash
SUBJ=sub-16093 SES=ses-01 bash scripts_v3/run_aw_ap.sh

# 朝向消融（跳过耗时 AW）
STEPS="00 01 02 03" SUBJ=sub-16093 SES=ses-01 bash scripts_v3/02_ablation/run_all.sh
```

默认输出：`e:/MRI/project_2_v3`（`OUT_HOST`）。
