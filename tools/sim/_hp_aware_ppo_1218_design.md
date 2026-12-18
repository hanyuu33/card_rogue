# 单场 HP-aware outcome-PPO 预注册设计（2026-12-18 23:xx 自驱线，探索性先导）

> 主代理自判自驱（18:35 新口径，不投 codex）。本文在跑数据**之前**写定口径；跑完只在文末
> 追加结果指针，不改上面的预注册条款。与 22:00 `_outcome_ppo_1218_design.md` 是**单一变量**差异：
> 只有回报函数不同（新增 `--reward hp`），其余全部相同。

## 1. 动机（为什么试 HP 余量）

刚算出的 r5 单场洁净数据（`runs/battle_obs_cf_1218_r5/battles/*.jsonl` 的 `battle_meta`，215 局、
131 胜；base `battle_046.pt` greedy、`_pool_big_d13.json`）：

| 项 | 数字 |
|---|---|
| 胜局终局 `hp/max_hp` | 均值 **0.586**（p10 0.20 / p25 0.41 / p50 0.60 / p75 0.81 / p90 0.97） |
| 每场胜利的平均掉血 | **97.8 HP** / 上限均值 403.7（≈ 24% 上限） |
| 分档胜局 hp 占比均值 | 普通·易 0.772｜普通·难 0.577｜精英·易 0.529｜精英·难 **0.376**｜Boss **0.487** |
| 胜局里血量 >80% 的占比 | 35/131 = 26.7% |

结合既有诊断：12-14 iso0100 观察到「战斗胜率升了 6~8pp 但到 Boss 只 +5/+3 局」，12-12 迁移断点
结论「死亡被推后而非消除」。→ 瓶颈之一是**跨战斗的 HP 消耗**，而现役战斗策略的（历史）训练目标
只针对胜负，没有为「赢了还剩多少血」付过报酬。HP 余量是有空间（均值只余 59%）且可测的中间目标。

## 2. 预注册条款

| 项 | 固定值 |
|---|---|
| 基础权重 | `runs/codex_s7_seg5_from114/battle_046.pt`（v2 / hidden=384；sha256 `505fd844…`） |
| 训练 cells | `runs/_eval_r5_base_882.json` 的 215 行（与 22:00 先导完全同一批；只作训练面板） |
| 留出面板 | seed0=886/888/890000000 各 215 局 = 645 局（基线 394/645）；与 `runs/_eval_clean_base_{886,888,890}000000.json` 逐局配对 |
| 环境 | `env_server.gd`（9b81853 补丁版），`SIM_OBS_CTX=1 SIM_INTEL=1`，端口 8877 |
| 采样 | 当前策略 masked softmax，T=1.0，每 cell 每 iter 1 条 rollout |
| **回报（唯一变量）** | `R = won ? (0.5 + 0.5*hp_frac) : 0.0`，`hp_frac = clip(final_hp/max_hp, 0, 1)`（obs 的 `hp`/`max_hp`） |
| 优势 | `A_t = R − V_old(s_t)`，批内标准化（与 22:00 同） |
| PPO | clip=0.2；epochs=2；bs=1024；lr=1e-4；vf=0.5；**ent=0.01 不变**；seed=20261218 |
| 预算 | iters=12（每 iter 215 条 rollout，约 9~10 分钟）；每 iter 末存 `ckpt_iterNN.pt` |
| 停规则 | 与 22:00 相同（rollout 胜率 ≤0.45 连两轮 / approx_kl 连两轮 >0.05） |
| 候选选择（只用训练面板） | 每个 iter ckpt greedy 跑 882 面板 215 局，算 `S = mean_g[ won_g * hp_frac_g ]`（每局 victor 的 HP 余量分，等价于训练回报的面板期望）；**选 S 最高者，并列取较晚 iter** |
| 留出评估（单次） | 仅对被选候选跑 886/888/890 greedy 645 局一次；报告 ①胜率配对差 ②`S` 配对差 ③胜局内平均 hp_frac |
| 单场成功判据（进入整局评估的门槛） | 留出 645 局：`S` 点差 ≥ **+2.0pp**（基线 S≈0.586×0.611=0.358 → 目标 ≥0.378）**且** 胜率点差 ≥ −1.0pp；两者都用 paired 差报告（Wald 95% CI，discordant pairs 口径同 `_paired_ci_stats.py`） |
| 晋级动作（若过门槛） | 下一步交下一班做整局 eval_016 换战斗权重对照（2 seed 新面板、≥288 对/seed、主判定到过 Boss），并同时报本轮新增副指标 `won_battles`（见 `_depth_metric_power_result.md`） |
| 红线 | 不改 `cards.json` / `scripts/*.gd` / strict-keys / 现役池；不删 runs；不改主判定口径（eval_016 到过 Boss + ≥288 对）；训练串行、独立输出目录 |

## 3. 判定怎么读

- 留出 645 局：胜率差 MDE80≈3.7pp、`S` 差 MDE80≈待算（预计 ~2pp 量级）；
  单面板 215 局只用于选 ckpt（有赢家诅咒），**结论以留出 645 局为准**。
- 若 `S` 提升而胜率下降（或反之）→ 如实记录权衡，不算晋级；不预设收益。
- 与 22:00 的先导对照：同超参同预算，只有回报不同，可直接读「HP 余量是否能被 this budget 推动」。

## 4. 产出文件

- 脚本：`tools/sim/_outcome_ppo_train.py`（新增 `--reward hp`，默认 `win` 行为不变）
- 数据：`runs/_hp_aware_ppo_1218/`（ckpt_iter*.pt、train_log.jsonl、summary.json）；`runs/_eval_hpp_*.json`
- 报告：`tools/sim/_hp_aware_ppo_1218_result.md`

## 5. 结果指针（跑完后追加）

结果与判定见 `tools/sim/_hp_aware_ppo_1218_result.md`：12 iter 跑满（446s，无停规则触发）；
882 面板选 S 最高 = iter01（36.74，+1.06pp）；留出 645 局 胜率 396 vs 394（+0.31pp，CI[−1.56,+2.18]）、
S 35.95 vs 36.27（−0.32pp，CI[−1.17,+0.52]）→ **未过门槛，不晋升、不进整局评估**；单场基线仍 `battle_046.pt`。
预注册条款未改。
