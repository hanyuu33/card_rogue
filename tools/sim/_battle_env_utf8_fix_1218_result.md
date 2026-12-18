# 单场/整局仿真服务 TCP 文本行逐块解码 bug：定位、修复与补丁后复核（R1218-2300）

## 0. 一句话

r4 §5 留下的「残留会话级非确定性」已定位为**仿真服务收包时逐块 UTF-8 解码**：
`env_server.gd` / `run_env.gd` 每收到一块 TCP 字节就 `get_string_from_utf8()`，
分片落在汉字中间时该字变 U+FFFD——实测 9235 土元素第二张副本的 trait「留手」被解成
「 \ufffd手」，留手判定失效 → 回合结束被弃 → 同 `seed` 同动作的轨迹漂移。
改为**按字节攒行、整行再 UTF-8 解码**（两处同修）后：同 kw 连续重放 4/4 逐字节一致；
补丁环境重采 r5 **598/598 prefix_match**、215 局面板 131/215 且两次独立评估 215/215 行完全一致。

## 1. 症状与复现（承接 r4 §5）

- r4 分支 598 行里 1 行 `prefix_match=false`：`机械巨鸭_g01_s882086774 step=63`；同 kw 重放在同一
  server 上出现两种轨迹（151 步胜 vs 另一条在 step=4 就分叉，原记 94 步胜）。
- 本轮直接用 r4 原始动作序列重放该局：与前缀失配时，**首处分歧固定在 i=4（第 2 回合开始）**：
  - 151 步版本：手牌 8（含土元素 9235）、弃牌 8；
  - 分叉版本：手牌 7、弃牌 9（土元素 9235 进了弃牌区，位置夹在回合结束弃牌序列里）。
  - 后续因为手牌槽位整体错位，原动作 `["spell",1,5]` 落到「懊悔」上并触发 regret 待选。
- 该局遗物：`[6022, 6047, 6005, 6066, 6006, 6016, 6013]`（含猴爪 6066、鸭蹼 6005、冰淇淋 6016）。
  两条轨迹第 1 回合结束前 obs 摘要完全相同（i=0..3 全 match），只有 9235 是否被 `留手` 保留不同。

## 2. 根因（证据链）

| 步骤 | 证据 |
|---|---|
| ① 临时调试口打印 traits 码点 | 正常：「留手」= `[30041, 25163]`；分叉会话里手牌 9235 为 `[32, 65533, 25163]`（空格 + U+FFFD + 手） |
| ② `_do_reset` 刚构完 deck 时检查 | deck 里两张 9235：一张 `[30041,25163]` 正常，另一张已是 `[32,65533,25163]` → 损坏发生在 **JSON 解析阶段**，早于 `CardData.from_dict` 与任何游戏逻辑 |
| ③ 收包代码 | `env_server.gd::_serve()`（旧 L88）与 `run_env.gd::_process()`（旧 L273）：`buf += (chunk[1] as PackedByteArray).get_string_from_utf8()`，按 `peer.get_available_bytes()` 的 TCP 分片逐块解码 |
| ④ 机制自检 | `_verify_utf8_framing.py`：`留手` 6 字节，5 个切点里 4 个逐块解码会损坏；整行一次性解码恒等 |

因果链：reset 请求带 56 张完整卡实例（数十 KB 中文 JSON）→ 某个分片落在 9235 副本的「留手」字节中间 →
该副本丢「留手」→ `discard_hand()` 按无留手弃掉它 → 手牌 7/弃牌 9 → 动作槽位错位 → 轨迹漂移。
`run_env.gd` 是同一份收包写法（reset 载荷小很多：difficulty/seed/cls/battle，理论触发率低，但同源）。

## 3. 修复（仅 tools/sim 两个仿真服务）

- `env_server.gd`、`run_env.gd`：`var buf := PackedByteArray()`；`buf.append_array(pb)`；
  按字节 `buf.find(10)` 切出完整一行；`line_b.get_string_from_utf8().strip_edges()` 整行解码。
- 行尾保持 LF；`--check-only --script` 两个文件均 RC=0。
- 新增回归锁 `tools/sim/_verify_utf8_framing.py`：源码断言（旧写法禁止、字节缓冲四要素必须存在）
  + 机制自检；本轮实跑 `UTF8_FRAMING_OK`（RC=0）。
- 排查用的临时 `dbg` 命令 / 码点打印已全部移除；临时探针脚本已删。
- 未改 `scripts/*.gd`、`cards.json`、strict-keys、主判定口径、训练代码、现役池。

## 4. 补丁后验证

| 验证项 | 结果 |
|---|---|
| 同 server 连续 4 次重放 `机械巨鸭_g01_s882086774`（同 kw、r4 原始动作） | 4/4 均为 151 步胜、每一步 `obs_digest` 与 r4 原始 trace 相同（`mismatch=null`） |
| reset 后 deck 两张 9235 的 traits 码点 | 均为 `[30041,25163] | [22066,35773]`（留手/嘲讽） |
| `run_env.gd` 烟测（端口 8898） | `ping ok` → `reset(difficulty=13, seed=12345, battle=auto, cls=森林精魄)` 返回 `ok=true`、scene=relic、3 opts → `quit ok` |
| 215 局单场评估（`_eval_battle_ckpt.py`，seed0=882000000，`battle_046.pt`）连跑 2 次 | 两次均 **131/215**；215/215 行逐字段（won/result/steps/final）完全相同 |
| 全量重采 r5（`runs/battle_obs_cf_1218_r5`，7m51s rc=0） | 胜 **131/215**；分档同 r4；分支 598 行 **prefix_match 598/598（100%）**；CTRL-BREAK 4 行/3 局 |
| r5 失败局统计 | CF-HIT **9 行 / 6 局**（集合与 r4 逐条相同）；全替代扫描 **11/84（13.1%）** 步有可赢替代、替代赢面 **28/938（2.99%）**；胜局对照 **1258/1277（98.51%）** |
| r4 vs r5 逐局 | 215 局中 214 局 `(won, steps, final)` 完全一致；唯一差异 `鸭之暗面_g04_s882190701`：r4 102 步胜 vs r5 320 步胜（同为胜、同终态 hp=406 / hp_opp=100） |
| r5 vs 补丁后评估 | 215/215 逐局 `(won, steps)` 完全一致 |

- r4 的 CF-HIT 状态集合与 r5 完全相同 → r4 的 SFT/规则探针结论（留出 3/10、−2.33pp、−10.23pp）
  所用命中状态未变，数字沿用；r4 的 1/598 prefix 失配与 151/94 双轨迹由本 bug 解释，r5 已消除。
- **现行干净口径：`runs/battle_obs_cf_1218_r5`（r4 的 215 局胜负/CF-HIT 不变，但「轨迹逐局完全可复现」自 r5 起成立）。**

## 5. 影响边界与提醒

- 时间线：R3（旧环境，跨局 RunState 泄漏，已作废）→ r4（RunState 复位，但逐块解码仍可能伤字）→
  **r5（本补丁，字节缓冲整行解码）为现行口径**。引用 r4 的胜率/CF-HIT 数字可，引用其
  「215 局逐局可复现」表述须改挂 r5（214/215 同迹、1 局步数差）。
- `run_env.gd` 同源 bug 已一并修复；其 reset 载荷很小（多为 ASCII + 职业中文名），历史整局评估
  （eval_016 等）未因本轮重跑——理论上极低概率的字符损坏不能 100% 排除，后续如做严格复核可重跑基准面板。
- 以后新增任何 `--headless` TCP 文本行服务，一律按本模式（字节攒行、整行解码）；
  `_verify_utf8_framing.py` 作为回归锁保留。
- 单场 215 局筛查口现在是确定性的（约 40s/策略，配对 MDE80≈6.4–6.5pp），仍**不是整局主判定**。

## 6. 复跑

```text
cd tools/sim
python _verify_utf8_framing.py
# 起环境（补丁版）
SIM_OBS_CTX=1 SIM_INTEL=1 <godot> --headless --path E:/work/card_rogue --script res://tools/sim/env_server.gd --port=8877
# 单场筛查（约 40s，建议连跑两次比对）
python _eval_battle_ckpt.py --port 8877 --ckpt runs/codex_s7_seg5_from114/battle_046.pt --levels all --games 5 --seed0 882000000 --out runs/_eval_r5_base_882.json
# 全量采集（约 8 分钟）
python _collect_battle_obs.py --port 8877 --levels all --games 5 --branch-trials 4 --branch-trials-won 2 --alt-sweep 1 --seed0 882000000 --out runs/battle_obs_cf_1218_r5
python _analyze_battle_obs.py runs/battle_obs_cf_1218_r5 --json runs/_analyze_r5.json
```
