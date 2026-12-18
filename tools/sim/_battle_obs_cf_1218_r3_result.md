# 战斗内反事实分支 R3：全关卡观测采集 + 单步可翻盘性扫描 + 监督/规则探针（2026-12-18 19:0x，自驱线）

> ⚠️ **本报告全部数值属补丁前旧环境（单场 env 跨局 RunState 泄漏），已作废**。补丁环境重采见
> `_battle_obs_cf_1218_r4_clean_result.md`（r4：131/215、失败步可翻盘 11/84、SFT 留出 3/10、
> 规则 −10.23pp）。本文件仅存作过程记录，勿引用其中数字。

## 0. 一句话

把 19:00 首批的「单场决策点反事实」扩到全 43 关 215 局（592 个分支重放，前缀逐字节一致 592/592），
得到两条硬数字：**① 失败局里单步替换几乎翻不动（81 个抽检失败步只有 10 个存在可赢替代，替代动作赢面合计 3.08%；胜局对照 99.06%）**；
**② 把命中的「改一步」直接拿来微调/写规则都不泛化（留出命中步 2/10；新种子 215 局配对 +0.47pp CI[−3.72,+4.65]；move→end 规则 −9.77pp）**。

## 1. 口径与产物

| 项 | 值 |
|---|---|
| 环境 | headless `env_server.gd` 端口 8877（`SIM_OBS_CTX=1 SIM_INTEL=1`，43 关可用） |
| 策略 | `runs/codex_s7_seg5_from114/battle_046.pt`（arch=v2 hidden=384 iter=46），greedy，`ActionMap` |
| 卡组 | `runs/_pool_big_d13.json` 按关卡 `tier_name` 采样（`DeckPool.sample(near=True)`，含该条目的 hp/max_hp/relics） |
| 种子 | R3 采数：`seed0=882000000`，步长 1009（43 关×5 局=215 个）；配对评估：`seed0=884000000`（同结构 215 局） |
| 确定性 | 重放分支要求分支步 `obs_digest` 与原局相等（`prefix_match`）；本批 592/592=100% |
| 脚本 | 改 `_collect_battle_obs.py`（全关卡/胜局控制分支/全替代扫描/牌-目标映射）；新增 `_analyze_battle_obs.py`、`_recheck_cf_hits.py`、`_eval_battle_ckpt.py`、`_cmp_battle_eval.py`、`_cf_sft_probe.py` |
| 数据 | `runs/battle_obs_cf_1218_r3/`（215 份逐步 obs + `branches.jsonl` 592 行；runs 已 gitignore） |

`_collect_battle_obs.py` 新增开关（旧行为不变）：`--levels all`；`--branch-trials-won`（胜局控制分支）；
`--alt-sweep`（对分支步跑遍全部合法替代并记 `sweep_total / sweep_win_count / sweep_wins`）；分支行带
`chosen_desc/alt_desc`（手牌槽→牌名/id/费用、目标格→单位名/id/hp/own，格子编号 `r*3+c` 同 `encode.py:207`）。

## 2. R3 采集：全 43 关 215 局（每关 5 局）

- 总胜 134/215 = **62.3%**；分档：

| 档 | 胜/局 | 胜率 |
|---|---:|---:|
| 普通·易 | 33/40 | 82.5% |
| 普通·难 | 43/55 | 78.2% |
| 精英·易 | 26/40 | 65.0% |
| 精英·难 | 15/45 | 33.3% |
| Boss | 17/35 | 48.6% |

- 本批 0 胜关 5 个：启示者、废料场、赫菲斯托斯工坊、阿斯克勒庇厄斯的试炼、骑士军团；
  换种子（884 批）0 胜关 5 个：机甲巨兵、计量工坊、量产铁砧、钢铁要塞、阿斯克勒庇厄斯的试炼
  → **两批都 0 胜的只有「阿斯克勒庇厄斯的试炼」**（普通·难，另 4 个只在一批 0 胜，样本 5 局/关，别过度解读）。
- 分支与扫描规模：592 行分支；失败局分支 324 行、胜局控制分支 268 行；
  失败局 81 局各扫了 1 个抽检步的全部替代（908 个替代动作）；胜局 134 局各扫了 1 个抽检步（1379 个替代）。
- 离线完整性：`_recheck_cf_hits.py` 逐行比对 592 行 `obs_digest` 对原步 obs 重算，`mismatch=0`。

## 3. 单步可翻盘性：失败不是「一步走错」

| 指标 | 失败局 | 胜局（对照） |
|---|---:|---:|
| 抽检分支行 | 324 | 268 |
| 改一步翻盘/破坏 | 8 行（2.5%），涉 6 局 | 3 行（1.1%），涉 3 局 |
| 全替代扫描行（每局 1 步） | 81 行 | 134 行 |
| 该步存在 ≥1 个可赢替代 | **10/81（12.3%）** | — |
| 替代动作赢面（赢替代/总替代） | **28/908（3.08%）** | **1366/1379（99.06%）** |
| 该步「0 个替代能赢」 | **71/81（87.7%）** | — |

读法：在失败局抽到的决策步上，绝大多数（87.7%）**无论改哪个合法动作都仍是败局**；胜局对照几乎对任意单步替换免疫。
→ 战斗器 `battle_046` 的失败是**过程累积**，不是某一个决策点选错；这解释了为什么单点修补/稀疏监督天然收益小。

### 3.1 CF-HIT 8 行的映射核读（`_recheck_cf_hits.py` 输出，节选）

| 局 | 步 | 回合/血量 | 合法数 | 原选择 | 替代（分支胜） |
|---|---:|---|---:|---|---|
| 喷气突袭_g00_s882030270 | 12 | T3 255/80 | 10 | `spell` h1=攻击 8002 → cell12 喷气机甲(hp110) | `spell` 同卡 → cell8 喷气机甲(hp125)；扫描 7/9 替代可赢 |
| 太阳熔炉_g01_s882041369 | 8 | T3 355/80 | 12 | `play` h0=巨鼠 9046 | `spell` h3=流星雨 9083 → cell14 量产型俄倪厄 |
| 废料场_g02_s882062558 | 5 | T2 405/80 | 13 | `effect` h0=自愈 9065 | `play` h3=木栅栏 8001 → cell16 |
| 机械巨鸭_g04_s882089801 | 23 | T6 253/100 | 25 | `play` h2=乌鸦 9039 → cell15 | `play` h1=熊 8004 → cell17 |
| 机械巨鸭_g04_s882089801 | 32 | T7 227/100 | 4 | `move` cell15→12 | `end`（扫描 0/1：该步唯一替代=end 可赢） |
| 机械巨鸭_g04_s882089801 | 37 | T8 213/100 | 2 | `move` cell15→16 | `end`（扫描 1/1） |
| 启示者_g04_s882024216 | 25 | T5 150/100 | 5 | `move` cell12→13 | `end` |
| 白魔法鸭护阵_g00_s882110990 | 21 | T5 410/60 | 22 | `move` cell13→14 | `play` h4=木栅栏 8001 → cell16 |

模式：4/8 是「选中 `move` 而 `end` 可赢」；其余是「同卡换目标格」（喷气突袭、机械巨鸭 step23、白魔法换牌）或「换牌」。
同一步的扫描还显示多处「宽赢面」步（喷气突袭 step12：7/9；阿斯克勒庇厄斯 step3：6/21；废料场 step10：3/7）——
这些是 `battle_046` 在该状态仍选到少数败着的情形，但**只占失败局 10/81**。

## 4. 探针 A：CF-HIT 命中步监督微调（`_cf_sft_probe.py`）

- 命中状态共 16 个（8 个分支翻盘行 ∪ 扫描出可赢替代的行），按 `md5(tag)%2` 分训练 6 / 留出 10。
- 标签 = 已知可赢动作集（扫描赢替代 + 分支替换动作）；基线策略在这 16 个状态上选到可赢动作 0/16（定义使然）。
- 微调：Adam lr=1e-4 × 40 epoch，命中步 NLL + 普通步锚回原 greedy（权重 0.5，400 锚点，防漂移）：

| 指标 | 微调前 | 微调后 |
|---|---:|---:|
| 命中步命中率（训练 6） | 0/6 | **5/6** |
| 命中步命中率（留出 10） | 0/10 | **2/10** |

- 新种子 215 局配对评估（`_eval_battle_ckpt.py` + `_cmp_battle_eval.py`）：

| 策略 | 胜/局 | 与基线配对差 | 95% CI | 配对 sd | MDE80 |
|---|---:|---:|---|---:|---:|
| 基线 battle_046 | 135/215 (62.79%) | — | — | — | — |
| CF-SFT | 136/215 (63.26%) | **+0.47pp** | [−3.72,+4.65] | 0.313 | 5.98pp |

配对表：both=125，A_only=10，B_only=11，neither=69 → **无迁移**（差异就是噪声，置信区间横跨 0）。

## 5. 探针 B：把命中模式写成规则（更直接的反证）

`_eval_battle_ckpt.py --rule` 在同一批 215 局（884 种子）上做动作覆盖：

| 规则 | 触发 | 胜/局 | 配对差 | 95% CI | A_only / B_only |
|---|---:|---:|---:|---|---|
| `move_to_end`（原选 move 且 end 合法→改 end） | 2088 次 / 201 局 | 114/215 (53.0%) | **−9.77pp** | [−13.95,−5.58] | 23 / 2 |
| `move_or_spell_to_end` | 3606 次 / 215 局 | 35/215 (16.3%) | **−46.51pp** | [−53.49,−39.53] | 101 / 1 |

读法：CF-HIT 里「move 不如 end」是**事后挑出来的例外**（215 局里 2088 次 move 大多是有用的），
把它当规则直接大亏。→ 反事实命中不等于可泛化的策略修正。

## 6. 结论与边界

1. **机制结论（新）**：在真实卡组单场口径下，`battle_046` 的失败 87.7% 不可由「抽检步的任意单步替换」翻盘（3.08% 替代动作可赢，对照胜局 99.06%）→ 战斗器不是「关键一步点错」，是整场资源/节奏累积；这给「单点监督/局部补丁为何推不动」提供了机制解释。
2. **方法结论（新）**：反事实命中（2.5% 抽检失败行）存在且映射可读，但用它做 SFT（留出 2/10，新种子 +0.47pp CI 跨零）或规则覆盖（−9.77pp）都不泛化；单步标签只覆盖了 12.3% 的抽检失败步，天然不够。
3. **新资产**：确定性单场配对评估口（43 关×5 局=215 局，约 1.5 分钟/策略，配对 MDE80≈6pp；同 seed 必得同卡组同种子）可作为战斗侧改动的快速筛查/先导，但**它不是整局主判定**（主判定仍为 eval_016 到过 Boss、≥288 对、seed 配对）。
4. **边界**：单场 `env_server.gd`（非整局 `run_env.gd`）、greedy 确定性、池固定为 `_pool_big_d13.json` 的 176 条快照；单关 5 局/批，关卡级胜率只能看量级；分支重放同 seed 同动作序列，确定性 RNG 使分支后的随机流随动作改变，「可赢替代」反映的是这条确定性轨迹结果，不等于换随机种子后同样赢（R3 未做跨种子复核）。

## 7. 复跑

```text
# 1) env（后台）
SIM_OBS_CTX=1 SIM_INTEL=1 <godot> --headless --path E:/work/card_rogue --script res://tools/sim/env_server.gd --port=8877
# 2) 采集（约 6.5 分钟）
python tools/sim/_collect_battle_obs.py --port 8877 --levels all --games 5 --branch-trials 4 \
    --branch-trials-won 2 --alt-sweep 1 --seed0 882000000 --out runs/battle_obs_cf_1218_r3
# 3) 分析 + 命中映射核读
python tools/sim/_analyze_battle_obs.py runs/battle_obs_cf_1218_r3
python tools/sim/_recheck_cf_hits.py runs/battle_obs_cf_1218_r3 --out runs/_cf_hits_r3_detail.json
# 4) SFT 探针 + 新种子配对评估
python tools/sim/_cf_sft_probe.py --obs runs/battle_obs_cf_1218_r3 --out runs/_cf_sft_1218 --epochs 40 --lr 1e-4 --anchor 0.5
python tools/sim/_eval_battle_ckpt.py --port 8877 --ckpt runs/codex_s7_seg5_from114/battle_046.pt --seed0 884000000 --out runs/_eval_battle_base_884.json
python tools/sim/_eval_battle_ckpt.py --port 8877 --ckpt runs/_cf_sft_1218/battle_cf_sft.pt --seed0 884000000 --out runs/_eval_battle_sft_884.json
python tools/sim/_cmp_battle_eval.py runs/_eval_battle_base_884.json runs/_eval_battle_sft_884.json
python tools/sim/_eval_battle_ckpt.py --port 8877 --ckpt runs/codex_s7_seg5_from114/battle_046.pt --seed0 884000000 --rule move_to_end --out runs/_eval_battle_m2e_884.json
```

说明：`tools/sim` 下 torch 脚本需普通 `python`（不要 `-I -B -S`，会屏蔽 site-packages）；本机指定 python 实测 3.13.14（非 3.13.12）。
本轮未改 `cards.json` / `*.gd` / 训练代码 / 现役卡组池；真实整局训练 0 启动。
