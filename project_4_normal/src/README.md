# project_4_normal — 猕猴 MRI 标准化管线

BIDS → T1→NMT → 静息态 FC → DWI/CSD → 追踪 → SC → QC → 分析。
由 `project_4/scripts` 精简而来，并已并入 100308/ses-post5m 排障的两处修复：

- **ss1**：AW 后 anat_dice < 0.85 时自动 `3dSkullStrip` 预剥颅重跑，保留 Dice 更高的一次
- **ss5**：b0→T1 用 `3dAutomask` 权重，单趟 lpc+ZZ 仿射（实测已足够，不需要多趟朝向搜索）
- **ss3/ss8**：每个 session 都同时出 raw 和 GSR 两版 FC；ss8 用 `fc_mean_raw>0.06` 标出全局伪影 session（081026/post2p5m、100308/pre）

以上都**不按个体 ID 写死**，全部按 QC 指标自动触发，新数据遇到同类问题时会走同样的流程。

## 结构

```
src/
├── config/
│   ├── subjects.tsv        subject / session / group / raw_dicom
│   ├── parameters.sh       路径、参数、公共函数（afni / mrtrix 包装、reorient、dice）
│   ├── bids_config.json    dcm2bids 规则
│   └── atlas_config.tsv    NMT / CHARM / D99 文件
├── ss0.convertBIDS.sh      DICOM → BIDS
├── ss1.animalWarper.sh     T1 → NMT（@animal_warper，自动剥颅兜底）
├── ss2.funcPreproc.sh      afni_proc.py 静息态预处理
├── ss3.funcConnectivity.sh GSR + 3dNetCorr（CHARM / D99，raw 与 GSR）
├── ss4.dwiPreproc.sh       MRtrix：denoise → degibbs → 掩膜 → DTI → MSMT-CSD
├── ss5.dwiRegistration.sh  b0 → T1 → NMT；图谱回到 DWI
├── ss6.tractography.sh     iFOD2 追踪
├── ss7.structConnectivity.sh 节点审计 + tck2connectome（count / length / FA）
├── ss8.qualityControl.py   全部 session 汇总 qc_summary.tsv/.png + 每 session 连接图
├── ss9.runAll.sh           按 subjects.tsv 批量跑
├── analysis/               fc_network / sc_network / sc_fc_coupling / longitudinal .ipynb
└── utils/                  check_images / check_roi / parse_netcc / plot_qc .py
```

## 目录约定

```
project_4_normal/
├── src/
├── data/bids/sub-<id>/ses-<x>/{anat,func,fmap,dwi}
├── atlas/NMT_v2.1_sym_05mm/
└── output/<id>/<ses>/{anat_aw, func_rest, func_pp, dwi/{align_t1,connectome}, qc, logs}
```

路径都可以用环境变量覆盖：`BIDS_ROOT`、`OUT_ROOT`、`ATLAS_DIR`、`PY`。

## 用法

```bash
cd ~/MRI/project_4_normal/src            # 本机：cd /f/MRI/project_4_normal/src
SUBJ=150222 SES=ses-pre bash ss1.animalWarper.sh   # 单步
bash ss9.runAll.sh                                  # 全部
STEPS="4 5" ONLY=100308 bash ss9.runAll.sh          # 部分步骤 / 某只动物
FORCE=1 SUBJ=... SES=... bash ss5.dwiRegistration.sh  # 已完成的步骤强制重跑
```

步骤依赖：ss1 → ss2 → ss3；ss1 + ss4 → ss5 → ss6 → ss7。ss8 汇总已有的结果，缺失的项记为 nan。

## 运行环境

- **本机（Windows + Git Bash）**：找不到原生命令时，`afni` / `mrtrix` 两个包装函数会进 Docker，容器内路径与宿主一致
- **服务器 idp01**：AFNI 原生可用。MRtrix 需先处理 libstdc++ 冲突（`module load gcc/14.2`，从 `LD_LIBRARY_PATH` 去掉 pysurfer 路径），并确认 `mrconvert -version` 能运行；跑不通时，ss4/ss6/ss7 改在本机 Docker 跑
- 从 Windows 拷到服务器后先去 CRLF：`sed -i 's/\r$//' *.sh config/*.sh`
- Python：numpy、scipy、pandas、nibabel、matplotlib

## QC 阈值（ss8 的 flags 列）

| 指标 | 阈值 | 含义 |
|---|---|---|
| anat_dice | < 0.85 | AW 剥颅失败（post5m 修复前为 0.75） |
| dwi_dice | < 0.75 | b0→T1 配准失败 |
| fa_nmt_cover | < 50 % | DWI→NMT 变换链错误 |
| censor_pct | > 30 % | 头动删帧过多 |
| fc_mean_raw | > 0.06 | 全局伪影（081026/post2p5m 0.076、100308/pre 0.150），用 GSR 版 |
