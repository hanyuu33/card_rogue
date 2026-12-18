# 单场 outcome-PPO 预注册设计（2026-12-18 22:00 自驱线，探索性先导）

> 本轮由主代理自判自驱（18:35 新口径），不投 codex。本文在跑数据**之前**写定口径；
> 跑完只在文末追加结果指针，不改上面的预注册条款。

## 1. 动机（为什么是 outcome-PPO，而不是再堆 CE）

| 已有证据 | 数字 | 说明 |
|---|---|---|
| 单步反事实 SFT / 规则探针 | 留出 3/10；−2.33pp；规则 −10.23pp | 单步监督不迁移（r4/r5 两轮一致） |
| 整段采样胜轨迹 CE 蒸馏（EI） | 645 局 +0.78pp CI[−1.26,+2.81] / −0.16pp CI[−2.24,+1.93] | 只给「赢家」正样本加权，无负样本压制 |
| 采样头寸 | 贪心败局 25%（21/84）有 ≥1 条采样胜轨迹；胜局 95% 仍胜 | 策略分布里有可赢路径 |
| 单场环境 | 补丁后（r5）逐局确定：882 面板 131/215；886/888/890 留出 394/645 | 215 局 greedy 评估 ≈ 35–40 s |

EI 与单步 SFT 的共同点：**只做正样本模仿**。outcome-PPO 的区别：
用终局胜负作标量回报、学到的 value 作基线，**同时**上调胜局动作、下调败局动作（负优势 + clip 限制步长），
属于 on-policy 信用分配而不是离线模仿。如果连这个也不迁移，则单场战斗策略梯度线也可结案。

## 2. 预注册条款

| 项 | 固定值 |
|---|---|
| 基础权重 | `runs/codex_s7_seg5_from114/battle_046.pt`（v2 / hidden=384；sha256 `505fd844…`） |
| 训练单元（cells） | `runs/_eval_r5_base_882.json` 的 215 行（43 关 × 5 局，seed0=882000000，stride 1009；deck 由 `runs/_pool_big_d13.json` 按 tier 采样，由 `_rollout_sample_probe.load_cells_from_eval` 复原）——**只作训练面板** |
| 留出评估面板 | seed0=886 / 888 / 890000000，各 215 局 = **645 局**（基线 130/132/132=394）；与 `runs/_eval_clean_base_{886,888,890}000000.json` 逐局配对 |
| 环境 | `env_server.gd`（补丁后 9b81853），`SIM_OBS_CTX=1 SIM_INTEL=1`，端口 8877，局间独立 reset kw |
| 采样分布 | 当前策略 masked softmax，温度 T=1.0，每 cell 每 iter 1 条 rollout（同策略分布 = on-policy） |
| 回报 | 终局二值：胜=1.0，其余=0.0（含步数上限截断），无中间 shaping |
| 优势 | A_t = R − V_old(s_t)（λ=1 的终局 GAE，即价值基线 REINFORCE）；批内标准化 |
| PPO | clip=0.2；epochs=2；minibatch=1024 步；lr=1e-4（Adam）；vf=0.5（MSE 回归 R）；ent=0.01 |
| 预算 | iters=12（每 iter 215 条 rollout）；每个 iter 末存 `ckpt_iterNN.pt` |
| 候选选择（只用训练面板） | 对每个 iter ckpt 在 882 面板跑 greedy 215 局；**选训练面板胜局数最高者**（并列取较晚 iter）；基线已知 882=131 |
| 留出评估（单次） | 仅对被选中候选跑 886/888/890 greedy 645 局一次；与基线逐局配对（discordant pairs 的 Wald 95% CI） |
| 主判定 | 留出 645 局配对差：CI 下界 > 0 → 记为「改善，可作单场新基线」；CI 跨零但点估计≥0 → 「不劣于，保留观察」；点估计<0 且 CI 上界<0 → 「有害，弃用」。单面板 215 局不作强结论 |
| 停规则 | 任一 iter 出现训练 rollout 胜率崩到 ≤ 0.45 或 approx_kl 连续两轮 >0.05 → 提前停并如实记录 |
| 红线 | 不改 `cards.json` / `scripts/*.gd` / 训练代码 / strict-keys / 现役池；不删 runs；不改主判定（eval_016 到过 Boss + ≥288 对） |

## 3. 判定怎么读（避免过度解读）

- 645 局配对 MDE80 ≈ 3.7pp；882 训练面板 215 局 MDE80 ≈ 6.4pp。
- 训练面板选择会让「训练面板胜局数」带赢家诅咒 → 只用于选 ckpt，**汇报结论以留出 645 局为准**。
- 若结果跨零：如实写「单场 outcome-PPO 在本预算（12×215 条 rollout）下未显示可检出迁移」，不写「证明无效」。

## 4. 产出文件

- 脚本：`tools/sim/_outcome_ppo_train.py`
- 数据：`runs/_outcome_ppo_1218/`（ckpt_iter*.pt、train_log.jsonl、summary.json）；`runs/_eval_opo_<tag>_<seed0>.json`
- 报告：`tools/sim/_outcome_ppo_1218_result.md`（结果表 + 判定 + 复跑命令）

## 5. 结果指针（跑完后追加）

结果与判定见 `tools/sim/_outcome_ppo_1218_result.md`：iter12 被选（882=133/215，并列取较晚）；
留出 645 局 386/645 vs 基线 394/645，diff −1.24pp，CI95[−3.21,+0.73] → 不晋升，单场基线仍为 `battle_046.pt`。
预注册条款未改。
