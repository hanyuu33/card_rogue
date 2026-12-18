# 战斗内反事实 R4（补丁环境重采，替换作废的 R3 读数）＋ SFT/规则探针重验

## 0. 一句话

补丁环境（跨局 RunState 复位后）把 R3 全量**重采**为 `runs/battle_obs_cf_1218_r4`：
215 局基线 **131 胜（60.93%）**，分支 598 行 `prefix_match` 597/598；失败局抽检步仍只有
**11/84（13.1%）** 存在可赢替代、替代动作赢面 **28/938（2.99%）**，胜局对照 **98.51%**；
命中步 SFT 留出 3/10、新种子 884 面板配对 **−2.33pp CI[−6.88,+2.23]**，`move_to_end` 规则
**−10.23pp CI[−14.69,−5.78]**。→ **R3 的两条结论在干净口径下原样成立**：失败是过程累积、
单步命中监督/规则不泛化；同时发现**残留的会话级非确定性**（1/598，见 §5；**该项已随后定位并修复**，
见 `_battle_env_utf8_fix_1218_result.md`，补丁后重采 r5：prefix_match 598/598、131 胜、CF-HIT 集合同 r4）。

## 1. 口径与产物

| 项 | 值 |
|---|---|
| 环境 | `env_server.gd` 端口 8877（`SIM_OBS_CTX=1 SIM_INTEL=1`，44 关注册 / 43 关有 tier 样本） |
| 策略 | `runs/codex_s7_seg5_from114/battle_046.pt`（v2 hidden=384 iter=46，sha `505fd844…`），greedy |
| 卡组 | `runs/_pool_big_d13.json`（sha `7cc54bf4…`）按关卡 `tier_name` 采样 `DeckPool.sample(near=True)` |
| 采集种子 | `seed0=882000000`，步长 1009，43 关 × 5 局 = 215 |
| 采集指令 | `python tools/sim/_collect_battle_obs.py --port 8877 --levels all --games 5 --branch-trials 4 --branch-trials-won 2 --alt-sweep 1 --seed0 882000000 --out runs/battle_obs_cf_1218_r4`（7m28s，rc=0） |
| 新产物 | `runs/battle_obs_cf_1218_r4/{meta.json,battles/*.jsonl,branches.jsonl}`（runs/ gitignore） |
| 分析 | `_analyze_battle_obs.py`、`_recheck_cf_hits.py`（`runs/_cf_hits_r4_detail.json`） |
| 探针评估 | `_eval_battle_ckpt.py` 种子 `884000000`（同 43 关×5 局）；`_cmp_battle_eval.py`；CI=配对差正态近似 |
| 评测基线对照 | 补丁后 20:00 已记 882 面板 131、886/888/890 面板 130/132/132；本批 882 重采同为 **131** |
| 原 R3 | `runs/battle_obs_cf_1218_r3` 数值属补丁前旧环境，已作废（存留只作对照，不再引用其数字） |

## 2. 采集结果（r4，干净口径）与旧读数对照

| 指标 | r4（有效） | r3（旧环境，作废） |
|---|---:|---:|
| 局数 / 胜 | 215 / **131（60.93%）** | 215 / 134（62.3%） |
| 失败局 | 84 | 81 |
| 分支行 / prefix_match | 598 / **597（99.8%）** | 592 / 592 |
| CF-HIT 行（失败局） | **9 行 / 6 局**（占失败分支行 2.7%） | 8 行 / 6 局 |
| 胜局控制破坏（CTRL-BREAK） | 4 行 / 3 局 | 3 行 / 3 局 |
| 全替代扫描（失败局） | 84 行（每失败局 1 步）；**11/84（13.1%）步有 ≥1 可赢替代** | 81 行；10/81（12.3%） |
| 替代动作赢面（失败局） | **28 / 938（2.99%）** | 28 / 908（3.08%） |
| 胜局对照替代赢面 | **1254 / 1273（98.51%）** | 1366 / 1379（99.06%） |

分档胜率（r4 882 面板）：普通·易 33/40（82.5%）｜普通·难 43/55（78.2%）｜精英·易 26/40（65.0%）｜
精英·难 13/45（28.9%）｜Boss 16/35（45.7%）。7 个 0 胜关：启示者、废料场、机甲巨兵、母舰空袭、
赫菲斯托斯工坊、阿斯克勒庇厄斯的试炼、骑士军团（每关 5 局样本，只作量级参考）。

r3→r4 逐局差异 3 局（均为平局改判，胜集合差 3）：
`恶魔鸭_g03_s882073657`、`机甲巨兵_g04_s882094846`、`母舰空袭_g00_s882095855`（r3 胜 / r4 负）——
与 20:00「补丁后洁净 131」一致。

## 3. 全替代扫描与命中映射（r4）

- 失败局抽检步的全替代扫描：**11/84 步**存在 ≥1 个可赢替代（占全部替代动作 28/938=2.99%）。
  73/84 步 0 个替代能赢；胜局对照替代赢面 98.51% → **失败不是「哪一步点错」**，绝大多数
  （87% 以上）状态无论改哪个合法单步仍败。
- CF-HIT 9 行 / 6 局（与原 R3 相似），映射可读：4/9 行为 `move→end`；其余为同卡换目标
  （如 `spell` 流星雨 → 量产型俄倪厄）、换牌（`play` 熊/闪电链/木栅栏）与 1 行 `pick` 二选一。
- 行级完整性：`_recheck_cf_hits.py` 对 598 行 `obs_digest` 重算 `mismatch=0`。

## 4. 探针重验（干净口径）

### 4.1 命中步 SFT（`_cf_sft_probe.py --obs runs/battle_obs_cf_1218_r4 --out runs/_cf_sft_r4 --epochs 40 --lr 1e-4 --anchor 0.5`）

命中状态 19 个（含扫描可赢步），按 `md5(tag)%2` 分训练 9 / 留出 10：

| 指标 | 基线 | 微调后 |
|---|---:|---:|
| 命中步命中率（训练 9） | 0/9 | **8/9** |
| 命中步命中率（留出 10） | 0/10 | **3/10** |

新种子 884 面板（215 局）配对（CI=配对差 ±1.96SE；MDE80=2.802·SE）：

| 策略 | 胜/215 | 率 | 配对差 vs 基线 | 95% CI | 配对表 | MDE80 |
|---|---:|---:|---:|---|---|---:|
| 基线 battle_046 | 127 | 59.07% | — | — | — | — |
| CF-SFT（r4 命中 40ep） | 122 | 56.74% | **−2.33pp** | [−6.88, +2.23] | both112 / A_only15 / B_only10 / neither78 | 6.52pp |
| 规则 `move_to_end` | 105 | 48.84% | **−10.23pp** | [−14.69, −5.78] | both103 / A_only24 / B_only2 / neither86 | 6.37pp |

读法：命中步 SFT 把**训练命中**从 0/9 背到 8/9，但留出只有 3/10、新种子面板方向为负且 CI 横跨 0
（−2.33pp，不是改善）；`move_to_end` 规则仍大幅有害（与原 R3 的 −9.77pp 同量级）。
→ **单步反事实标签不泛化**的结论在补丁环境重采后不变；不要再在同结构命中步上堆 SFT。

## 5. 残留非确定性（新发现，如实记录，待查）

> ✅ **后续（R1218-2300）已定位并修复**：根因是 `env_server.gd` / `run_env.gd` 收包时**逐块
> `get_string_from_utf8()`**，TCP 分片落在汉字中间会把该字解成 U+FFFD（实测本局 9235 土元素的
> 「留手」trait 被解坏 → 回合结束被弃 → 手牌 8/弃牌 8 ↔ 7/9 → 轨迹漂移）。改为按字节攒行、
> 整行解码后：同 kw 重放 4/4 逐字节一致；补丁环境重采 r5 **prefix_match 598/598**、
> CF-HIT 9 行/6 局集合与 r4 逐条相同、215 局 131 胜且 r4/r5 214/215 逐局一致（1 局仅步数差）。
> 详见 `_battle_env_utf8_fix_1218_result.md`。本节以下为当时的排查记录，数值与结论不变。

- r4 分支 598 行里 **1 行 `prefix_match=false`**：`机械巨鸭_g01_s882086774 step=63`（胜局控制分支，
  `orig_won=True, branch_won=True`，不影响失败局 CF/sweep 统计；该行 `sweep_match=0` 因同前缀失配）。
- 追查（同 reset kw 在同一 server 上连续重放）：该局同一 kw 出现两种确定性轨迹 ——
  **151 步胜** 与 **94 步胜**（胜负都为胜）。首处分歧在 step=4（第 2 回合开始）：
  `actions/hand/discard_ids/full_ids/sig` 不同 —— 151 步变体手牌 8 张（含土元素 9235）、弃牌 8；
  94 步变体手牌 7 张、土元素进了弃牌区（9）。机制对应本局遗物 6066 猴爪「随机其他职业卡加入手牌
  （满手改投弃牌区）」与 6005/6016 的回合开始额外抽牌：两种变体里落到手牌/弃牌的分界不同。
- 该现象在 8877 上表现为偶发（多次重放中约 1/6 复现 151 变体，其余 94）；理论上应完全由
  `seed` 决定 → 说明单场 env 仍有**未随 reset 复位的会话级状态**（或某随机源未按 seed 复位），
  7 个遗物的组合下只在个别局触发。已复核 `SimEnv._init` 之后清的是 RunState 9 个字段。
- 影响边界：本批 215 局**胜负层面**与 20:00 独立基线（131）一致；分支统计全部带 `prefix_match` 门
  （597/598 通过）；但「单场 env 完全确定」的表述只能降级为「胜负面基本稳定，轨迹在极少数局随
  会话状态漂移」。下一步应查这个残留源（优先 6066 猴爪触发的 rng 消费与手牌上限），修后再复采。

## 6. 结论

1. 补丁环境重采（r4）**复现 R3 的定性结论**：失败局抽检步仅 13.1% 可单步翻盘（替代赢面 2.99%）、
   胜局对照 98.51% → 失败是过程累积；命中步 SFT（留出 3/10，新面板 −2.33pp）与 `move_to_end`
   规则（−10.23pp）都不迁移 → 单步反事实路线封路，不再堆 SFT。
2. 干净口径的单场 43 关×5 局（215 局约 1.5–2 分钟/策略，配对 MDE80≈6.4–6.5pp）可作**战斗侧改动
   快速筛查口**；但它仍带 §5 残留噪声，且**不是整局主判定**（主判定仍为 eval_016 到过 Boss、
   ≥288 对、seed 配对）。
3. 下一步优先：查清 §5 残留会话状态（猴爪 6066 的 rng 消费/手牌满分支？），修后复采核对
   215 面板逐局可复现；之后才在新基线上谈战斗器训练信号（如单场 outcome-PPO/信用分配）。

## 7. 复跑

```text
# 1) 起环境（补丁后）
SIM_OBS_CTX=1 SIM_INTEL=1 <godot> --headless --path E:/work/card_rogue --script res://tools/sim/env_server.gd --port=8877
# 2) 采集（约 7.5 分钟；在 tools/sim 目录下跑）
python _collect_battle_obs.py --port 8877 --levels all --games 5 --branch-trials 4 --branch-trials-won 2 --alt-sweep 1 --seed0 882000000 --out runs/battle_obs_cf_1218_r4
# 3) 分析 + 命中核读 + SFT
python _analyze_battle_obs.py runs/battle_obs_cf_1218_r4
python _recheck_cf_hits.py runs/battle_obs_cf_1218_r4 --out runs/_cf_hits_r4_detail.json
python _cf_sft_probe.py --obs runs/battle_obs_cf_1218_r4 --out runs/_cf_sft_r4 --epochs 40 --lr 1e-4 --anchor 0.5
# 4) 884 面板配对评估
python _eval_battle_ckpt.py --port 8877 --ckpt runs/codex_s7_seg5_from114/battle_046.pt --seed0 884000000 --out runs/_eval_r4_base_884.json
python _eval_battle_ckpt.py --port 8877 --ckpt runs/_cf_sft_r4/battle_cf_sft.pt --seed0 884000000 --out runs/_eval_r4_sft_884.json
python _eval_battle_ckpt.py --port 8877 --ckpt runs/codex_s7_seg5_from114/battle_046.pt --seed0 884000000 --rule move_to_end --out runs/_eval_r4_m2e_884.json
```

说明：`tools/sim` 下 torch 脚本用普通 `python`（不要 `-I -B -S`）；本机实测 3.13.14。
本轮未改 `cards.json` / `scripts/*.gd` / 训练代码 / 现役池；未起整局训练；端口 8877/8888 收工已关。
