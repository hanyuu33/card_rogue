# R1400 预算路径单因素配对实验 — 预注册（codex 2026-12-14 14:1x 裁决）

## 0 授权与范围

codex 14:1x：**仅批准隔离 NEW/OLD0 三对**；C 配置冻结 macro、无 aux、LEVEL=0、16×24×1024；
训练根 150901/151901/152901，依次配实际局号 150000–150095/151000–151095/152000–152095；
先锁实际清单并核历史交集，隔离副本显式替换 validation，`eval_every=16`；
OLD0 只在预算填充后清截断 boot；`eval_016` 到过 Boss 按 seed 配对，288 对双侧精确 McNemar，
净正、p<.05 且至少两面板正才进入独立复验，其他停止。**禁止加量和替换现役**。

## 1 单因素定义

| 臂 | 唯一差异 | 实现 |
|---|---|---|
| NEW | 预算截断末槽回填 `boot=首个未保留记录 V`（现行 HEAD 行为） | `SIM_EXP1400_OLD0` 未设 |
| OLD0 | 预算填充完成后把 `boot` 清零（`trunc` 仍为 1） | `SIM_EXP1400_OLD0=1` |

两臂同一 `seed` → 同一训练 seed 清单、同一评估面板、同一初始权重、同一超参；唯一分叉是上述开关。
开关落在隔离树 `runs/_exp1400/tree/tools/sim/joint_ppo.py`（`git archive 6857fc3c` 归档副本），
工作区 `joint_ppo.py` / `train_ppo.py` 未改。

## 2 六臂与轴（已固化，`_exp1400_seeds.json`）

| 臂 | 训练根 seed | 训练 seed 数 | 评估面板（96） |
|---|---:|---:|---|
| P1NEW / P1OLD0 | 150901 | 384 | 150000–150095 |
| P2NEW / P2OLD0 | 151901 | 384 | 151000–151095 |
| P3NEW / P3OLD0 | 152901 | 384 | 152000–152095 |

轴核查结论（`EXP1400_SEEDS OK`）：三组训练 seed 各 384 唯一；与历史全部 seed 交集 0；三组之间交集 0；
三个评估面板与历史 eval seed 交集 0；面板与任何训练 seed 交集 0。

## 3 共同配置（C 配置，去 aux）

`--freeze-macro --battle-step-budget 1024 --strict-keys --l2-course --diff 13 --iters 16 --episodes 24
--eval-every 16 --games 96 --workers 4`；macro `runs/l2_demo_weight_v1/macro_010.pt`（`622a7a54…` 原件）、
battle `runs/codex_s7_seg5_from114/battle_046.pt`（`505fd844…`）、intel `runs/power_net_iter3.pt`（`2dbabbbe…`）。
`SIM_OBS_CTX=1`、`SIM_INTEL=1`、`SIM_OBS_LEVEL` 不设（LEVEL=0）。

## 4 主判定（预注册，不得事后改）

- 指标：`eval_016` 的「到过 Boss 战」＝该局 `rooms.boss.n > 0`。
- 配对：同面板同 seed 的 NEW−OLD0 逐 seed 配对；三面板合计 288 对。
- 统计：双侧精确 McNemar（不一致对 b/c）。
- 通过条件：净正（NEW 胜出对数 > OLD0 胜出对数）**且** p<.05 **且** 至少两个面板方向为正。
- 通过后只进入独立复验（另起面板，不在本实验内扩样）；未通过即结案，禁止追加训练。

## 5 停点

1. 启动前：轴清单/哈希/隔离目录不合格 → 停（已过：`EXP1400_SEEDS OK` + 归档导入 OK）。
2. 运行中：预算不足、非有限值、冻结失效、截断口径异常 → 停并查。
3. 六臂完成：只结算 `eval_016`，执行本预注册裁决，禁止自动追加训练。

## 6 如实声明

- 本实验检验的是「末槽 bootstrap 处理差异」在**同剂量**下是否影响到 Boss 到达率，不是加量实验；
  12-12 六组加量实验与跨实验总账（−0.42pp、p=0.332、I²=0%）结论不受影响。
- 若六臂均无有效非零预算截断，则判「干预未暴露」，不得据此论证无效。
- 现役权重不替换；`cards.json`、游戏 `*.gd`、strict-keys、主判定口径均不动。

## 7 附录：归档树依赖缺口与重跑（2026-12-14 14:31）

**缺陷**：首轮 14:25 起的 P1NEW / P1OLD0 跑在**缺依赖**的归档树上。
`--l2-course` 的实现 `_setup_l2_course()` 是店长工作区**未提交**的 124 行改动
（`tools/sim/run_env.gd`，`git show HEAD` 里该函数计数为 0），而隔离树由 `git archive HEAD` 生成 ——
该开关在树里等于 no-op，训练与评估全部落在**一层起始默认卡组**
（首轮 `eval_016` 仅 5/96 进二层，靠打完一层晋级），与 C 配置（二层 D13 实战构筑起步）不是同一环境，故两臂作废。

**处置**：停臂（launcher + python 1892 及其 4 worker / 4 godot 子进程）→ 清孤儿 →
把工作区未提交的相关文件同步进树（`scripts/*.gd` 12 个、`tools/sim/run_env.gd`、`tools/sim/battle_driver.gd`、
`tools/sim/combo_train.py`），树与工作区哈希逐一对齐（`run_env.gd` 2daed364da64、`battle_driver.gd` cff7d0ef7909）→
旧两臂归档为 `_invalid_nol2_P1NEW` / `_invalid_nol2_P1OLD0`（不删）。`joint_ppo.py` 的两个开关补丁未受影响。

**补齐后烟测（16 局 / 8 局评估，P1 轴）**：`eval_000` layer2=8/8、`train_001` layer2=16/16、
`eval_000` 到过 Boss（`rooms.boss.n=1`、77 步）；`[exp1400] OLD0 cleared boot slots=1 nonzero_before=5.849836`；
评估 seed 精确 150000–150007。

**判据不变**：§4 主判定、§5 停点、§6 声明一律照旧；仅起跑时间改为 14:4x，六臂仍串行、独立输出目录。
