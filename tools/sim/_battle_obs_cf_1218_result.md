# 战斗内观测采集与同决策点反事实探针（2026-12-18 18:5x，自驱线）

## 1. 做了什么

1. 提交本线 4 个已验文件：`tools/sim/train_ppo.py`、`tools/sim/joint_ppo.py`、`tools/sim/run_env.gd`、`tools/sim/_eval016_trace.py` → commit `18aca09e`（本地，未 push；提交前 4 件散列与 16:00/18:00 冻结清单逐字一致，`py_compile` 通过）。
2. 新建 `tools/sim/_collect_battle_obs.py`：补 12-12 库存缺的两样——每一步完整观测（`obs` 原样）+ 引擎枚举的有序合法动作集（`obs["actions"]`）+ 槽位到牌/目标的映射（`obs["hand"]` / `obs["board"]`）+ 实际选择 + 反事实分支。

## 2. 口径

| 项 | 值 |
|---|---|
| 环境 | headless `env_server.gd`（端口 8877，`SIM_OBS_CTX=1 SIM_INTEL=1`） |
| 策略 | `runs/codex_s7_seg5_from114/battle_046.pt`（arch/hidden/iter 记在 meta），`train_ppo.Policy` greedy + `encode.ActionMap` |
| 卡组 | `runs/_pool_big_d13.json` 按关卡 tier 采样（同 `_probe_greedy_v3.py`），`deck_cards_sha256` 记在每局 meta |
| 种子 | 880000000 起、步长 1009（与本线训练/评估种子族 55xxx / 1210xx / 500xxx 不重叠） |
| 反事实 | 同一 `kw`（level/seed/hp/deck/relics/diff）重放前缀，到分支步的 `obs_digest` 必须相等（`prefix_match`），该步改走另一条合法动作，余下仍走同一 greedy 策略 |

## 3. 结果

- 第一批 `runs/battle_obs_cf_1218`：1 关 2 局（全败，59 / 67 步），4 次分支尝试，`prefix_match` 4/4，命中 0。
- 第二批 `runs/battle_obs_cf_1218_r2`：4 关 12 局（8 胜 4 负；步数 44~256），15 次分支尝试，`prefix_match` **15/15**，反事实命中 **2**（同一局 `寒冰防线_g02_s880011099`）：

| 局 | 步 | 合法动作数 | 原选择 | 替代动作 | 分支结果 |
|---|---:|---:|---|---|---|
| 寒冰防线_g02_s880011099 | 1 | 23 | `['play', 1, 17]` | `['play', 1, 12]` | 胜（42 步，hp 9 / 敌 60） |
| 寒冰防线_g02_s880011099 | 9 | 17 | `['play', 3, 14]` | `['play', 2, 12]` | 胜（40 步，hp 5 / 敌 28） |

两处命中都来自同一局失败（原局失败），**不是两次独立样本**；对应决策步的完整 obs 与合法集在 `battles/寒冰防线_g02_s880011099.jsonl` 里，可直接核「槽位→牌/目标」映射。

## 4. 边界

- 这是**单场环境**（`env_server.gd` + 真实卡组），不是整局 rollout；`obs` 含手牌/场面/能量/敌方与 `actions` 全集。
- 命中样本只有 1 局 2 步，不能据此下机制结论；下一步扩大关卡/卡组/种子样本，并按「改走替代动作后是否真的换牌/换目标」逐条核读，再谈预注册单一干预。

## 5. 复跑

```text
先起：SIM_OBS_CTX=1 SIM_INTEL=1 godot --headless --path E:/work/card_rogue --script res://tools/sim/env_server.gd --port=8877
再跑：python tools/sim/_collect_battle_obs.py --port 8877 --levels 量产铁砧,重锤阵线,量产流水线,寒冰防线 --games 3 --branch-trials 3 --out runs/battle_obs_cf_1218_r2
```
