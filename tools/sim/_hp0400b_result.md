# HP0140 方案 (b) 结果：576 对独立进程配对（2026-12-14 07:23–08:03）

## 0. 结论摘要

| 项 | 值 |
| --- | --- |
| 设计 | 方案 (b)：**每臂每局一个全新 Python 进程 + 全新 headless Godot + 独立端口**（`_hp0400b.py`，codex 2026-12-14 §2 授权） |
| 规模 | 轴 914101 / 914102 各 288 对 = **576 对 / 1152 次独立启动**，四路并行，耗时 **2410.8s（40m12s）**，软限 3300s 未触 |
| 门检 | `runs/hp0400b_gate_01`：i=118 四新进程 C/C/T/T，同臂全等、跨臂 70→70 / 70→71、端口互异 → `HP0400B_GATE_OK` |
| 主判定 | 轴 914101：C 27 / T 31，onlyT 7 / onlyC 3，**+1.39pp，SE 1.10pp，MDE80 3.07pp** |
| 复核轴 | 轴 914102：C 18 / T 29，onlyT 11 / onlyC 0，**+3.82pp，SE 1.13pp，MDE80 3.17pp** |
| 判定 | **UNDERPOWERED**（两轴 MDE80 > 2pp，按 codex §2 不扩样） |
| 关键不变式 | 576 对中 `entry` 除 `after` 外**逐字段全等，失配 0**（设计 (a) 在 119 对即破） |

## 1. 为什么重跑：设计 (a) 的失效证据

常驻双 lane 版本 `_hp0400.py` 在轴 914101 第 119 对（seed 40784991）出现处理前 HP 70/63，
其余可见字段全等。四项只读定位（见 `_codex_0700b_result.md` §1、`runs/_diag_hp0400_*`）：

- 全新进程重放 C 前缀 119 局 → i=118 `before=70`；重放 T 前缀 119 局 → `before=63`，两者都与实跑逐字相同；
- 同 seed 单独在全新进程跑两臂 → **两臂 `before` 都是 70**，唯一差异是 `after`；
- ⇒ 该 seed 本身干净，63 是 **lane 前史**的产物；lane 常驻的配对保证不成立。
- codex 同时纠正了主代理的一处过度解读：`_diag_hp0400_prefix.py` 记的 `level` 取的是 `row.result`（终局串），
  不是 `audit.entry.level`，因此「关卡名不同 = 全局取名 RNG」这条推断**不成立**，本档不再沿用。

## 2. 方案 (b) 的实现与验收

`_hp0400b.py`（新增，复用 `_hp0140.py` 的 SOURCE / init / schedule / validate / summarize，`h.N` 置 288）：

- 每轮四臂（两轴 × C/T）各起一个新 `mp.Process`（spawn），子进程内起全新 Godot、绑定空闲端口、
  跑一局、写 `arms/<axis>_<arm>_<idx>.json`、`stop_env` 回收；父进程只调度、join 带 300s 超时、
  按序写轴文件并即时 `validate`。
- 记录 `launches.jsonl`（axis / index / seed / arm / port / pid / godot_pid / secs），
  以及 `manifest.json`（输入 SHA256：两权重 + power_net + Godot + 入口 + _hp0140 + joint_ppo + run_env.gd）。
- **主代理独立验收**：`codex --verify` → `HP0400B_VERIFIED`；`_accept_hp0400b.py`（自写复算路径）
  → `ACCEPT_HP0400B_OK`：576 对逐对重算 T/C/both/neither/onlyT/onlyC/treated 与 `summary.json` 全等，
  entry 失配 0，launches 1152 条无重复键、每轮端口互异、无 SCRIPT ERROR。

## 3. 判读（按 codex §2 口径）

- 两轴 MDE80 = 3.07 / 3.17pp，**无法回答 2pp 问题**；主轴净增 4 < 6，未触发 WAKE 条件。
- 数值方向与 iso0100、旧 hp 探针一致地偏正（主轴 +1.39pp、复核轴 +3.82pp、复核轴 onlyC=0），
  但两轴合并的 McNemar 精确检验（onlyT 18 vs onlyC 3）虽名义 p≈0.0015，
  仍属**同一批已见 axis 的再分析**，按既定纪律**不作效应证据**、不入总账合成。
- 真正新增的是「补血后仍在第三战死」的结构证据（§4），这条不依赖效应大小。

## 4. 补血后仍死于第三战：按入场关卡分组（`_hp0400b_third_battle.py`）

判定口径：`未到 Boss + final_hp==0 + 战斗总数(battle+elite)==3` ⇒ 死于第三战（不解析终局字符串）。

轴 914101（treated 83）头部组：

| 入场关卡 | 补血对数 | 第三战死亡 | 死亡率 | 到达 Boss | 补血前均 HP |
| --- | ---: | ---: | ---: | ---: | ---: |
| 赫尔墨斯的试炼 | 8 | 8 | 100.0% | 0 | 40.5 |
| 机甲巨兵 | 5 | 5 | 100.0% | 0 | 54.8 |
| 阿斯克勒庇厄斯的试炼 | 8 | 3 | 37.5% | 0 | 59.2 |
| 百眼动员 | 10 | 2 | 20.0% | 4 | 49.1 |
| 重锤阵线 | 6 | 2 | 33.3% | 0 | 42.2 |

轴 914102（treated 79）头部组：

| 入场关卡 | 补血对数 | 第三战死亡 | 死亡率 | 到达 Boss | 补血前均 HP |
| --- | ---: | ---: | ---: | ---: | ---: |
| 阿斯克勒庇厄斯的试炼 | 10 | 4 | 40.0% | 0 | 37.6 |
| 赫尔墨斯的试炼 | 5 | 4 | 80.0% | 0 | 32.2 |
| 重锤阵线 | 8 | 3 | 37.5% | 1 | 23.2 |
| 钢铁要塞 | 3 | 3 | 100.0% | 0 | 46.0 |
| 百眼动员 | 6 | 2 | 33.3% | 2 | 28.3 |

要点：
- **「赫尔墨斯的试炼 / 机甲巨兵 / 钢铁要塞」是满血入场仍全灭的组**（两轴合计 24 对 → 0 到达 Boss），
  说明这几类编队的问题不是血量，而是战斗本身（编队强度或对这套牌组的克制）。
- 「百眼动员 / 双机炮阵 / 亡灵军团 / 巨炮防线」到达 Boss 比例高（20–57%），
  ⇒ 补血干预的价值集中在少数组合，整体均值被全灭组吃掉。
- 两轴的偏重不同（914101 集中在赫尔墨斯/机甲巨兵，914102 集中在阿斯克勒庇厄斯/重锤阵线），
  说明这些编队出现频率本身受 axis 影响，不能把某轴的分布当普遍结论。

## 5. 复跑

```powershell
cd E:/work/card_rogue/tools/sim
$env:SIM_OBS_CTX='1'; $env:SIM_INTEL='1'; $env:PYTHONUTF8='1'
$py='C:/Users/Administrator/.workbuddy/binaries/python/versions/3.13.12/python.exe'
& $py -B _hp0400b.py runs/hp0400b_fresh_01 --verify      # HP0400B_VERIFIED
& $py -B _accept_hp0400b.py runs/hp0400b_fresh_01        # ACCEPT_HP0400B_OK
& $py -B _hp0400b_third_battle.py runs/hp0400b_fresh_01  # 分组表
```

## 6. 红线与未定项

- 未改任何 `*.gd` / `cards.json` / strict-keys / 权重 / 主判定口径；未 push；未删历史 runs；
  `runs/hp0400b_gate_01`、`runs/hp0400b_fresh_01`、`runs/hp0400_dual_01` 与四个诊断目录全部保留。
- `_hp0400b.py` / `_accept_hp0400b.py` / `_hp0400b_third_battle.py` / `_hp0140.py` 目前 **untracked**；
  是否提交、以及是否按 codex §2 继续「回放头部组找首个可避免损失」交 codex 裁决。
