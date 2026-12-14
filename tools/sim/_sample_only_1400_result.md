# R1400 两批真实 joint 只采样诊断（codex 13:21「限定采样」条款执行）

执行时间 2026-12-14 14:1x｜HEAD `8b7490de`｜脚本 `_sample_only_1400.py`（本次新建，未提交）｜
产物 `runs/_sample_only_1400/{summary.json, <batch>/{report.json, provenance.json, buffer.npz, config.json}}`

## 1 授权口径与执行边界

| 项 | 授权要求 | 本次执行 |
|---|---|---|
| 批次 | `deck_aux_C_s121011_es55000` + `_s121012_es55000` | 同 |
| seed | 各取 `train_001.json` 原序 24 个 | 24 + 24，各批内唯一，合计 48 |
| 权重 | 各重载原始初始模型并记哈希 | `macro_000.pt` + `config --battle`，SHA256 见 §2 |
| 环境 | D13、strict-keys、LEVEL=0 | `diff=13`、`--strict-keys`、`SIM_OBS_LEVEL` 未设（0）、`SIM_OBS_CTX=1`、`SIM_INTEL=1` |
| 采样 | 复用 joint 训练分布采样与战斗记录 | 直接调 `joint_ppo.init_worker / episode`（未改一行），温度 1.0、rand_prob 0、l2_course 按 config |
| 禁止 | 训练入口 / 优化器 / 更新 / aux / 评估 / 存权重 | 全部未触发：只调 `episode`（`@torch.no_grad`）+ `_budgeted_battles`，无 `train_batch`、无 `torch.save` |
| 调用点 | 仅 `_budgeted_battles(batch, bbuf, 1024, None, f"battle-order:{seed}:1")` | 原样，`budget=1024`、`deck_aux=None`、order_seed 为批 seed（121011 / 121012） |
| 落盘 | r/v/d/trunc/boot、来源与边界、首个未保留记录的 V | `buffer.npz` + `provenance.json`（逐记录 seed/local/cut/final）+ `report.json` |
| 独立性 | 独立新目录、记实际 seed/配置/版本/批哈希 | `runs/_sample_only_1400/` 全新目录，`mkdir(exist_ok=False)` 防覆盖；脚本副本入目录 |

## 2 复现指纹

| 项 | 值 |
|---|---|
| macro_000.pt | `8631dae56f307a6513e75bb8e11639898ba3e2e0385e057eb3b04f61cc45614c`（两批同一份，与 12-12 四臂一致） |
| battle_046.pt | `505fd84400e4a02418b2693cbec27d89bb81930345dfadf71ede738b432c3eea` |
| power_net_iter3.pt | `2dbabbbe4ca52fc0292337b72a764afc84a66192978294f0010b664d0c245d92` |
| 采样耗时 | 批一 12.99s / 批二 11.34s（4 worker，串行两批） |

## 3 主结果

| 指标 | s121011 | s121012 |
|---|---:|---:|
| 缓冲 n / 可用战斗步 | 1024 / 2610 | 1024 / 1991 |
| 截断位置 | `[1023]`（唯一，末槽） | `[1023]`（唯一，末槽） |
| 截断行 | seed 1301913652，保留 42/70 | seed 1457895200，保留 22/104 |
| 末保留记录是否终局 | False | False |
| 首个未保留记录 V | −5.6940908 | −4.3539181 |
| `bbuf.boot[1023]` | −5.6940908 | −4.3539181 |
| boot == 首个未保留 V | **True** | **True** |
| γ·boot | **−5.66562** | **−4.33215** |
| 非零 γV | **True** | **True** |
| battle_cap 被保留数 | 0 | 0 |

**battle_cap 单列**：两批 48 局中被保留记录里 `row.cut == "battle_cap"` 为 0；即本诊断的截断全部来自预算截断，不含带惩罚终止的样本，两类不能混算。

## 4 三口径对照（0.995 / 0.97 同轨）

| 对照 | max\|Δadv\| 全步 | 截断点 | 严格异号步 | 触零步 |
|---|---:|---:|---:|---:|
| s121011 NEW−OLD0 | 5.66562 | 5.66562 | **20** | 0 |
| s121011 NEW−OLDN | 5.66562 | 5.66562 | 20 | 0 |
| s121011 OLD0−OLDN | **0.0** | 0.0 | 0 | 0 |
| s121012 NEW−OLD0 | 4.33215 | 4.33215 | **21** | 0 |
| s121012 NEW−OLDN | 4.33215 | 4.33215 | 21 | 0 |
| s121012 OLD0−OLDN | **0.0** | 0.0 | 0 | 0 |

**OLD0 ≡ OLDN 完全相等**（差 0.000000）——与「无 aux 时预算截断至多一次且落在末槽」的代码形态一致：末槽 `d=0`，
OLD0 走 `trunc=1 → next_v=0, gae=0`，OLDN 走 `trunc=0` 但 `last_v=0.0` 且无后续步，两者算术等价。
⇒ 本诊断**不能**用 OLD0/OLDN 的分岔来检验「跨段污染」，只能检验「末槽 bootstrap 是否被回填」。

## 5 递推验证（三组优势来自 compute_gae，独立闭式公式仅校验差值）

截断段内第 k 步回退应满足 `Δadv = (γλ)^k · γ·boot`：

| 批 | 段起点 | 段长 | 最大绝对误差 | 判定 |
|---|---:|---:|---:|---|
| s121011 | 982 | 42 | 6.46e-07 | OK |
| s121012 | 1002 | 22 | 7.27e-07 | OK |

## 6 与原批的软对照（**不冒充原批**）

| 批 | result 相同 | cut 相同 | decisions 相同 | battle_actions 相同 |
|---|---:|---:|---:|---:|
| s121011 | 23/24 | 24/24 | 22/24 | 19/24 |
| s121012 | 23/24 | 24/24 | 23/24 | 20/24 |

重采轨迹**并非逐位复现原批**（GPU 采样与浮点不可复现），差异集中在决策步数与战斗步数。本诊断只用重采缓冲自身的
r/v/d/trunc/boot 做归因，不与原批数值混榜。

## 7 唤醒条件判定（按 codex 13:21 原文）

> 两批分别有非零 γV 且 NEW 对 OLD0 各至少一次全步原始优势严格异号才重审预算路径单因素配对。

| 条件 | s121011 | s121012 |
|---|---|---|
| 非零 γV | ✅ −5.66562 | ✅ −4.33215 |
| NEW−OLD0 全步严格异号 ≥1 | ✅ 20 步 | ✅ 21 步 |
| boot 回填 == 首个未保留 V | ✅ | ✅ |

⇒ **`BOTH_AWAKE True`**：唤醒条件满足，可进入「预算路径单因素配对」是否立项的裁决（立项与否、如何设计由 codex 判）。

## 8 已知限制（如实登记）

1. 本诊断**只证明**末槽 bootstrap 被回填且影响 20/21 个步的优势符号；**未**证明该差异会改变策略梯度方向或训练结果。
2. OLD0 ≡ OLDN 说明本次两批都不含「段中截断」，因此 P2 在 60 步配置里观察到的跨段污染形态在真实 1024 预算下**不出现**。
3. `_budgeted_battles` 返回 `None`（`deck_aux=None`），来源映射由主代理按同 `random.Random(order_seed)` 复刻 shuffle 生成，
   已用 `boot == 首个未保留 V` 交叉验证该复刻正确（两批均 True）。
4. 采样与原批有 1–5 局字段差异，未单独定位随机性来源，不作为原批替身。

## 9 事后核验

运行版 SHA256 43918e8a12e5bf9435eaa132a9f9c321af9ad639a706dee94d6c17c55b503d20，与两份归档副本一致。原 zero_touch_steps 条件恒假。工作版改为恰有一侧绝对值 ≤1e-6。用 PowerShell ZipFile/BinaryReader 读取两份原始 NPZ，各组三列优势每列 1024 项，近零数全部为 0，表中触零数成立。未重采或改写归档。boot_matches 使用绝对容差 1e-6。provenance.final 指该局记录列表末项，不能代替 d。
