# Q28 seed 3 attempt_01 外部终止取证（2026-12-14 21:10）

结论先说：**两次「静默消失」（17:30 seed2、20:29 seed3）都由 harness 的「~90 分钟运行上限」强制中断造成，不是内存、端口、并行会话或训练内部崩溃。**
中断发生在回合累计 5,398,958 ms / 5,399,019 ms（89.98 min），相差 61 ms。

## 1. 时间线（seed 3 attempt_01）

| 时刻 | 事件 | 证据 |
|---|---|---|
| 20:14:11 | `_q28_step.py --seed 3` 起（pid 25664，attempt_01），训练 8893 / 真刀 8903 | `step_3.log` 首行 |
| 20:15→20:29 | 每 10 iter 落一份快照，共 18 份 `snap_010…snap_180`（每份 4,920,194 B） | 目录清单 |
| 20:29 | `snap_180` 落盘；`train.log` 末行 `iter 180/250 … 917.2s`（干净输出，无异常） | `train.log` |
| 20:30:29 | harness：`[InterruptionService] await result.completed DONE — session=94256246…, elapsed=5399019ms`；`[Interruption] … Interrupted by user` | 工作台日志 |
| 20:30+ | 本该落 `snap_190`，未出现；进程与 Godot env server 一并消失；无 rc、无 traceback、无 `step_3.json`、无 `curve.json` | 目录 + 进程表 |

## 2. 对照证据（seed 2 attempt_01，17:24 起）

```
17:30:32.092 [InterruptionService] await result.completed DONE — elapsed=5398958ms
17:30:32.092 [Interruption] Catch block entered, error: Interrupted by user
17:30:32.331 [ShellHandle:ChildProcess] exited | pid=14788 | exitCode=1
17:30:32.331 [BashTool] background task killed | taskId=jBZpWm | command="…SIM_OBS_CTX=1 …python.exe…"
17:30:32.361 [BashTool] background task finalized | status=killed | evidence=exit-event | elapsed=370675ms
```
死亡点在 `snap_070`（17:30），与中断同一分钟。seed 3 那次是同一分类标签 + 随后两次 `Auto-cleaned … background tasks`。

两次 elapsed 同值 ⇒ 这是一个**固定时长闸**，与「跑了多少 iter」「用了多少内存」无关；把训练放在回合末起跑，等于预约一次必死。

## 3. 排除表

| 候选原因 | 判定 | 依据 |
|---|---|---|
| 内存/资源耗尽 | 排除 | `Get-WinEvent` Application 20:20–20:45 仅 SogouSvc / Security-SPP；**无 Application Error、无 Crash**；System 无 2004 / 6008 / 41 |
| 端口冲突 / 并行会话杀进程 | 排除 | 队列 31 收工 20:14、队列 32 收工 20:43；8893/8903 与 8887/8889 无交集；`_q28_step.py::kill_pids` 只碰自身端口 |
| 训练内部崩溃（NaN/异常） | 排除 | `train.log` 末行正常；18 份快照尺寸一致 4,920,194 B；此前快照审计 `nan/inf=False`、`max\|w\|` 0.225→0.443 缓涨 |
| harness 90 min 运行上限 + 中断时杀后台任务 | **采纳** | 两次 elapsed ≈ 5.399e6 ms，逐条 `Interrupted by user` + `background task killed` |
| （18:05 档旧假说）本 automation 收尾回收进程树 | 升级为上一行 | 旧假说方向对（宿主要回收），但缺了「90 min」这个可预测的触发条件；不写清时限，重试永远会再撞 |

## 4. 可证伪条件（给下一轮用）

1. 在回合第 5 min 起一个 25 min 的训练，若在未到 90 min 前正常收尾 ⇒ 支持「时间闸」；若同样在中段静默死 ⇒ 假说被推翻，转向宿主回收假说。
2. 记录第三次中断的 elapsed；若仍 ≈ 5.399e6 ms（±2 s）⇒ 加固；若明显不同 ⇒ 需另找触发条件。
3. 若同配方同 seed 重跑，`snap_180` 与 attempt_01 逐字节相同 ⇒ 训练对 seed 确定、attempt_01 的快照可当「同轨迹历史证据」；若不同 ⇒ 存在未受控随机源，之前的跨 seed 结论要重新审视。

## 5. 可挽救性

- **不能原地续跑**：`--resume` 只按 level 跳过整题；`snap_*.pt` 只存 `model/iter/arch/hidden/level/combo`（`combo_train.py:1106–1112`），**无 Adam 动量、无熵锚点位置、无 RNG 状态**，也没有 `curve.json`。⇒ iter 级续跑需先加全状态断点（已作为 Q2-B 交 codex 裁决）。
- 18 份快照本身完好，可做零训练的「到此为止」曲线旁证，但不构成预注册的三点判定（190/200/250 全缺）。
- attempt_02 会整段重跑；按 §4-3 做 md5 对照，可顺带把「确定性」这条口径钉死。

## 6. 本轮动作

- 已投 codex 任务书 `_codex_2110_brief.md`（`runs/_codex_2110.log`）问 Q1 定位确认 / Q2 修复路线（时机 vs 全状态断点 vs 脱钩 vs 改协议）/ Q3 seed3 是否计次与重跑授权 + md5 旁证 / Q4 串行口径（等队列 33 收工）/ Q5 commit & push。
- 训练未起：队列 33（pid 34724，21:01 第 4/4 轮）仍在跑，按严格串行红线等其收工且 8893/8903 空闲。
- 红线全绿：未改 `cards.json` / 游戏 `*.gd` / strict-keys / 主判定 / 现役权重 / 历史 runs；零 commit / 零 push；未动其它 automation。

## 7. 21:10 复核与裁决（前文归因、确定性和重试口径以本节为准）

两次 elapsed 相差 61 ms。按每轮约 90 分钟安排任务；同日两个独立 session 不能区分 run 与新 session 的计时边界。17:30 有直接 killed 记录，20:30 的清理记录不能证明具体 PID 被杀。提前完成仅验证排程可用。核验下一次同 session 新 run 的起点、超时来源、taskId 和退出事件。

采用 A，保留 40 分钟完整窗口。B 待早投仍中断或耗时超窗再启，拒绝 C/D。队列 33 等全部训练退出后单一执行器整段重跑，attempt_02 消耗第一次重试。对照 18 对快照，文件哈希不同须比较模型键、dtype、形状及张量值；一致只支持观察区间的复现，差异先查代码、输入与环境。保留 250 iter 和三点双判，维持现役权重。
