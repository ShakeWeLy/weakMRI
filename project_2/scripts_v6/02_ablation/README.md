# 02_animal_warper 操作消融（渐进加步 + 统一 QC）

对应正式脚本 `../02_animal_warper.sh` 的预处理/配准步骤，每步独立可跑，输出分开，便于对比。

## 步骤

| 脚本 | 累计操作 |
|------|----------|
| `00_base.sh` | 原始 T1（无变换） |
| `01_deoblique.sh` | + `3dWarp -deoblique` |
| `02_resample_lpi.sh` | + `3dresample -orient LPI` |
| `03_refit_rip.sh` | + `3drefit -orient RIP` → 再 `3dresample -orient LPI` |
| `04_animal_warper.sh` | + `@animal_warper`（较慢） |

## 运行

```bash
# 单步
SUBJ=sub-16093 SES=ses-01 bash scripts_v5/02_ablation/00_base.sh
SUBJ=sub-16093 SES=ses-01 bash scripts_v5/02_ablation/03_refit_rip.sh

# 全部（含 AW）
SUBJ=sub-16093 SES=ses-01 bash scripts_v5/02_ablation/run_all.sh

# 只跑朝向相关、跳过 AW
STEPS="00 01 02 03" SUBJ=sub-16093 SES=ses-01 bash scripts_v5/02_ablation/run_all.sh
```

## 输出

`${OUT_HOST}/${SUBJ}/${SES}/anat_aw_ablation/<step>/`

- `t1_step.nii.gz` — 该步结果体
- `info.txt` — orient / obliquity / dims
- `qc_t1_vs_nmt*.jpg` — T1 + NMT 叠图（**固定** `xyz=0,-6,17`，三切面）
- `qc_t1_alone*.jpg` — 仅 T1
- `04` 另有 `qc_aw_t1_on_nmt*.jpg`（配准进模板后）

对比重点：`00→02` 看斜切与轴标签；`02 vs 03` 看 RIP 是否纠正左右/轴位；`04` 看配准后对齐。
