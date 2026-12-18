# 战斗单场环境跨局状态泄漏（发现 + 修复验证）＋ 补丁后多步采样/EI 蒸馏重测（2026-12-18 20:00 自驱线）

## 0. 一句话

排查「同种子重评与 R3 采集胜负差 3 局」时挖出**单场仿真环境的跨局状态泄漏**：
`env_server._do_reset` 只清遗物不清 `RunState` 跨战斗全局（`deck_ids` / `card_growth` /
`statue_charge` / `lucky7_turns` / `crescent_battles` / `pipe_ready`），且单场链路从未设
`engine.standalone_deck_size` → 幽深回响（9002）读的「完整卡组张数」随会话越跑越大
（实测同一局伤害 **全新 1 → R3 会话 9 → 采样会话 241**），**同种子同动作的胜负依赖
「此前跑过多少局」**。已修 `tools/sim/sim_env.gd` + `tools/sim/env_server.gd`（不碰 `scripts/`），
补丁后 215 局面板连跑三遍**逐局完全一致**（131/215）；**R3 与首轮 EI 数值作废、按补丁口径重测**：
采样头寸仍在（84 个贪心败局里 21 个可采到胜轨迹，25.0%），但蒸馏仍不迁移
（干净重测 645 局配对 +0.78pp / −0.16pp，CI 均跨零）。

## 1. 泄漏根因（代码锚点）

| 环节 | 位置 | 事实 |
|---|---|---|
| 读方 | `scripts/game_engine.gd:13721-13723` | `_echo_tick`：`deck_n = RunState.deck_ids.size() if side==SELF else opp_deck_count`；仅当 `standalone_deck_size >= 0` 才覆盖；`dmg = 1 + 2*(deck_n/10)` |
| 未设覆盖值 | 旧 `tools/sim/sim_env.gd` / `env_server.gd` | 全仓只有 `scripts/battle_scene.gd:4964` 在 `not RunState.run_active` 时写 `engine.standalone_deck_size = _standalone_deck.size()`；仿真链路（`SIM.new`）从未设 → 恒读 `RunState.deck_ids.size()` |
| 写方（只增不减） | `scripts/run_state.gd:31,4387` `add_card()`；引擎调用点 `game_engine.gd:12981`（懊悔 9265/猴爪）、`20466/20474`（音符·其他职业盟友） | 单场里打这些牌会永久往全局 `RunState.deck_ids` 追加 |
| 其他泄漏全局 | `game_engine.gd:4842,18963,18990`（`grow_card`→`card_growth`）、`11287`（`statue_charge`）、`3134/3168`（`lucky7_tick`/`crescent_tick` 计数）、`3205`（`pipe_claim`→`pipe_ready`）、`19392`（`remove_card`） | 全部是「跨战斗保留」的运行级状态；整局由 `RunState.start_run`（`run_state.gd:1539`，含 `deck_ids=…`、`card_growth={}` 等）复位，单场 `env_server._do_reset` 原只清 `relics/spent_relics`（旧 `env_server.gd:191-193`） |
| 后果 | 同 reset kw + 同策略：全新进程 启示者_g04 幽深回响 1 伤、104 步败；R3 会话 9 伤、117 步败；长会话 241 伤、43 步胜 | 胜负随会话历史漂移（非确定性）；`RunState.grow_card` 等同样会随局数污染成长/计数类卡 |
| 影响面 | 仅单场链路（`env_server.gd`→`SimEnv`，训练 rollout / 单场评估）；整局 `run_env.gd` 每局 `RunState.reset()+start_run()`（`run_env.gd:339-341`）→ **主判定 eval_016 不受影响** | |

## 2. 影响量化

| 证据 | 数值 |
|---|---|
| 幽深回响单次伤害（启示者_g04 同 kw 未改代码旧进程） | 全新进程 1；R3 采集会话 9（`deck_ids`≈40–49）；20:02 采样会话后 241（`deck_ids`≈1200） |
| R3 采集 vs 污染进程重评（seed0=882000000, 215 局） | R3 记 134 胜；重评 137 胜；差异 3 局恰为 `启示者_g04_s882024216`、`喷气突袭_g00_s882030270`、`废料场_g02_s882062558`（均为 R3 的 CF-HIT 行） |
| 补丁后干净基线（同 215 局） | **131 胜** = 60.93%；连跑 3 遍胜利集合完全相同 |
| 补丁后新种子三面板（886/888/890 × 215）基线 | 130 / 132 / 132 = **394/645 = 61.09%** |

⇒ 未修前单场评估/训练读到的「规则」随会话漂移（9002 伤害 1↔9↔241），任何跨会话比较都会混入该噪声；
R3 报告的 134 胜与 3 行 CF-HIT 细节处于旧口径，**数值作废，需在补丁环境重采**。

## 3. 修复（仅 tools/sim 仿真器，2 文件 +24 行；未动 `scripts/`、`cards.json`、`battle_driver.gd`（有店长 R1027 未提交改动，不碰））

- `tools/sim/sim_env.gd`：`_init` 里记录传入卡组张数 `_full_n = deck.size()`；建 `engine` 后
  `if not RunState.run_active: engine.standalone_deck_size = _full_n`（与 `battle_scene.gd:4964` 同语义；
  整局 run_active=true 路径不变）。
- `tools/sim/env_server.gd::_do_reset`：破坏旧 `r["relics"]` 之前先复位跨战斗全局
  `deck_ids/deck_mods/card_growth/statue_charge/lucky7_turns/crescent_battles/pipe_ready/core_lost/core_armed`
  （= `start_run` 的新局初值）。

## 4. 验证

| 项 | 结果 |
|---|---|
| 补丁后启环境（SIM_OBS_CTX=1 SIM_INTEL=1，44 关） | 监听正常，无脚本报错 |
| 幽深回响伤害（启示者_g04，同 kw，连续 reset 30 次） | 恒 **7**（=1+2×floor(36/10)），样本量 1560 条；不再随 reset 变化 |
| 补丁后 215 局面板连跑 3 遍（同一进程，连续 645 局） | 131 / 131 / 131，胜利 tag 集合三次**完全相同** |
| 补丁后 启示者_g04 | 90 步败（确定、可复现） |

## 5. 补丁后重做：多步采样探索 + EI 蒸馏（探索性先导，非整局主判定）

口径：ckpt `runs/codex_s7_seg5_from114/battle_046.pt`（arch=v2 hidden=384 iter=46）greedy；
卡组 `runs/_pool_big_d13.json` 按 tier 采样；种子隔离；面板 seed0=882000000（采样源头）、
886/888/890000000（评估）。

### 5.1 采样头寸（`_rsample_clean_882_won` / `_rsample_clean_882_lost`）

| 组 | 局数 | 采样设置 | 采样 rollout 胜率 | 有 ≥1 条采样胜轨迹的局 |
|---|---:|---|---:|---:|
| 对照：贪心胜局 | 131 | T=1.0, k=2（262 条） | 249/262 = **95.0%** | 128/131 = 97.7% |
| 贪心败局 | 84 | T=1.0, k=8（672 条） | 52/672 = **7.7%** | 18/84 = 21.4% |
| 贪心败局 | 84 | T=1.5, k=8（672 条） | 50/672 = **7.4%** | 16/84 = 19.0% |
| 贪心败局（两温合并） | 84 | 1344 条 | 102/1344 = 7.6% | **21/84 = 25.0%** |

读法：策略分布里确有可赢路径（1/4 贪心败局能整段采到胜轨迹），但采样**本身**会破坏少量已胜局（2.3% 局）/胜率 95%，
说明贪心 argmax 已是高置信选择，硬采样只开出小口子。

### 5.2 胜轨迹蒸馏（`_ei_sft_train.py`，20 ep / lr 1e-4 / bs64 / anchor 0.3·800 步）

| 权重 | 训练数据 | 轨迹内 greedy 一致率（前→后） | 645 局配对胜率 | vs 基线（配对） |
|---|---|---:|---:|---|
| 基线 battle_046 | — | — | 394/645 = 61.09% | — |
| `_ei_clean_L`（仅贪心败局采样胜者，102 条） | 12,517 步 | 82.3% → 89.3% | 399/645 = 61.86% | **+0.78pp**，CI[−1.26,+2.81]，A_only 20 / B_only 25 |
| `_ei_clean_LW`（+ 胜局采样胜者，351 条） | 32,737 步 | 80.9% → 87.5% | 393/645 = 60.93% | **−0.16pp**，CI[−2.24,+1.93]，A_only 24 / B_only 23 |

分面板：886 → 130/126/124，888 → 132/135/135，890 → 132/138/134（base/L/LW）。
分档：两变体均无稳定倾斜（LW Boss 46→48、elite 易 85→81 等，样本 105–165/档）。

⇒ **结论不变且更强**：补丁后干净口径下「整段采样能找到胜轨迹」成立（25%），但把采样胜者直接 CE 蒸馏
（含/不含胜局样本、20ep）都不迁移到贪心策略；每步 87–89% 的一致率离「整条 80 步零误差复现」
差得远，漂出轨迹后无收益。与 R3「失败是累积型、局部监督不迁移」一致。

## 6. 作废与保留口径

- **作废（补丁前旧环境，含泄漏）**：R3 报告 `_battle_obs_cf_1218_r3_result.md` 全部数值与
  CF-HIT 明细（需补丁环境重采重算）；20:03–20:25 第一轮 `_rollout_sample_1218_*`、`_ei_sft_1218_*`
  （污染会话，241 伤假胜）全部弃用。
- **保留**：`_eval_battle_ckpt.py` / `_cmp_battle_eval.py` 评估口径与配对统计方法；
  `_rollout_sample_probe.py`（新增 `--from-eval-json` 支持从任意评估 JSON 建 cells）；
  `_ei_sft_train.py`；本报告数字。
- 红线：未动 `scripts/`、`cards.json`、`strict-keys`、未删 runs、未动其它 automation、未训练整局；
  `tools/sim/battle_driver.gd` 的店长 R1027 未提交改动保持原样未碰；真实局 0、整局训练步 0。

## 7. 复跑

```text
# 1) 起环境（补丁后）
SIM_OBS_CTX=1 SIM_INTEL=1 <godot> --headless --path E:/work/card_rogue --script res://tools/sim/env_server.gd --port=8877
# 2) 干净基线（连跑 3 遍应同胜负；当前基线 882=131，886/888/890=130/132/132）
python tools/sim/_eval_battle_ckpt.py --ckpt runs/codex_s7_seg5_from114/battle_046.pt --seed0 882000000 --out runs/x.json
# 3) 从评估 JSON 建 cells 做采样（won 对照 k=2 T=1.0；lost k=8 T=1.0,1.5）
python tools/sim/_rollout_sample_probe.py --from-eval-json runs/_eval_patch_base_882_p1.json --only lost --k 8 --temps 1.0,1.5 --out runs/_rsample_clean_882_lost
# 4) 蒸馏 + 配对评估
python tools/sim/_ei_sft_train.py --winners runs/_rsample_clean_882_lost/winners --out runs/_ei_clean_L --epochs 20 --anchor 0.3
python tools/sim/_eval_battle_ckpt.py --ckpt runs/_ei_clean_L/battle_ei.pt --seed0 886000000 --out runs/_eval_clean_cl_886000000.json
```

## 8. 下一步（接力）

1. 在补丁环境**重采 R3 全量**（43 关×5=215 局 + 分支/全替代扫描），核对单步反事实结论是否仍在
   （预计量级变化但方向可能不变）。
2. 污染口径下所有历史单场评估数字（含 `_probe_greedy_v3` 的 48%/53%、12-12 六组单场对照里用过
   env_server 的部分）都需标注「旧环境读数」，如要引用须补丁环境复测。
3. 单场评测/训练从此会话无关；做长训练前先跑「同面板连跑两遍一致」自检。
4. EI 路线：干净的 25% 采样头寸若要用，需更强信号（多步信用分配 / 整段重排+价值选择），
   单步 CE 蒸馏已二次证伪，不要重复。
