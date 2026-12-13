# 2026-12-14 04:0x｜HP0140 重新裁决

## §1 根因定性

**DECISION: 采用 (a)，停止 v1–v3 同 env 重放配对。直接跑 914101、914102 各 1536 对，288 只做质控。独立登记重放缺陷。**

同一 env 重放部分 seed 可失去可交换性，足以否决依赖逐对重放的方案。276038499 首现位置 0、另一 env 首现位置 6 都是 71，同 env 再现位置 7 为 53。另三例重放稳定。两项 8/8 分别支持同序跨进程复现和对一次前缀扰动稳定，样本不足以排除其他前缀污染。每局重设 torch seed 不能保证整局确定。静态残留、事件 RNG、策略输入变化都未被单独锁定。

复读 trace.json，前两场入场 71、57 相同，第三场引擎实收 71 vs 53。第二场入场累计损失 14，第三场 18，故 57→71 含该战损失 4，不能把 14 当治疗量。分叉窗口在第二场入场后至第三场入场，优先查战后恢复和路径。现有记录没有逐节点选择，不能断言已见不同事件分支。

## §2 双 lane 正式入口与命令

新增 _hp0400.py，复用 _hp0140.py 的 SOURCE、init、schedule、validate、summarize。四个独占单 worker 进程池分别固定到两轴的 C/T，四个 Godot 各有独立端口。每轮四局齐发，全部返回并逐对通过才推进，不按完成速度分发 seed。每轴各臂同序、每 seed 一次。沿用原隔离表，排除 55000–55002、55014–55020、76141 各前万次抽样及轴内外重复，训练 seed 在十亿以上。旧 smoke 只验可行性，前 12 个 seed 从新进程重新测，不拼接、不额外计数。主轴有已见样本，保留原预设阈值及独立复核轴。

原 smoke 记录仅保存 T 侧部分字段，代码未强制双侧存在、before 相等或全快照相等。接受 3 次补血的接线证据，完整不变式须由新入口验证。按旧不一致率 18/288，288 对 MDE80 约 4.13pp，1536 对约 1.79pp。四路同时运行两轴，每路 1536 局，按 1.1 秒约 28 分钟下限，按 smoke 吞吐约 36 分钟，锁等待、同步拖尾及 GPU 竞争另计。两轴不能套用单轴 18–20 分钟。方案 b 仅 6144 次启动就约 3.93 小时串行，暂不采用。

PowerShell 在同一窗口执行，现有 smoke JSON 用于核验三份权重。目录已存在即拒绝，重跑用新名。

```powershell
Set-Location E:/work/card_rogue/tools/sim
$ErrorActionPreference='Stop'
$env:SIM_OBS_CTX='1'
$env:SIM_INTEL='1'
$env:PYTHONUTF8='1'
$env:PYTHONUNBUFFERED='1'
$py='C:/Users/Administrator/.workbuddy/binaries/python/versions/3.13.12/python.exe'
$out='runs/hp0400_dual_01'
if (Test-Path -LiteralPath $out) { throw 'output exists' }
& $py -B _hp0400.py $out
if ($LASTEXITCODE -ne 0) { throw 'HP0400 aborted' }
& $py -B _hp0400.py $out --verify
if ($LASTEXITCODE -ne 0) { throw 'HP0400 verify failed' }
```

## §3 判据与停止

- 共享同一 probe、三权重、CUDA、初始化种子 121401、逐局同 seed、D13 L2、guard、strict-keys、key_rew=10、shop_explore=True、train=False。每局前检查清空回执，唯一处理差为 T 在二层前两胜且未见 Boss 的第三场普通/精英入场缺血时补至上限。记录实收血量。权重与 smoke 指纹比对，入口、原探针、joint_ppo、run_env、Godot 及权重运行前后验 SHA。
- 每对无 cut、seed 正确、strict 和 arm 正确。未到 Boss 须二层死亡且普通加精英恰一败，入场标志与场数一致。两臂同时无 entry 或同时有，后者除 after 外整份相等，含 before、cap、max_after、节点、关卡、敌组与牌组哈希、遗物、prefix、战斗 seed。前缀两胜，0 < before ≤ cap = max_after，C.after=before，T.after=cap。无实际补血时整行相等。允许处理后的轨迹分化。该校验覆盖可观测字段，不能证明所有隐藏状态相同。
- 每对写盘即验，任一失配停整批，保留轴文件与日志，不剔除、不替补。先用失败 seed 双新进程 C/C 排查，再决定是否复测。每轴 288 对处自动继续，不看效应。锁内运行每轮检查 55 分钟软限，阻塞不保证硬截止。日志加载错误、哈希变化、轴缺失、任一轴 treated=0、非零退出或缺 HP0400_OK / HP0400_VERIFIED 均不采信。verify 从 3072 行 pairs.jsonl 按原 schedule 重算。
- 每轴全体 n=1536，早死、满血、直达均入分母。到达取 rooms.boss.n>0，缺键为零。g=onlyT，l=onlyC，d=g−l，净增 100d/n pp，MDE80=280√[(g+l−d²/n)/(n(n−1))] pp。两轴结束后按未取整值判，不合并救场。
- 任轴 MDE80>2pp 优先 UNDERPOWERED，取较大 q=(g+l)/n，另锁新轴按 ceil(2.8²q/0.02²)+1 规划，不滚动补样。否则主轴 d≥31 且复核 d≥1 才 WAKE，启动跨房保血训练路线评估，正式验收另留新轴。其余 HOLD，保留权重，按第三战关卡排序实际补血后仍在该战死亡的数量与比例，先查死亡最多的编队。补血只测可干预空间，不承诺训练收益。

## §4 独立缺陷 HP-REPLAY-276038499

立项交引擎与仿真接口联合排查，实验侧同时绕行。沿用 §2 环境设置，原脚本写死目录，以下只在内存替换输出路径，避免覆盖历史。

```powershell
& $py -B -c "from pathlib import Path; p=Path('_diag_hp_trace.py'); d=Path('runs/hp0400_trace_01'); d.mkdir(exist_ok=False); s=p.read_text(encoding='utf8'); assert s.count('runs/_diag_hp_trace')==1; exec(compile(s.replace('runs/_diag_hp_trace',d.as_posix()),str(p),'exec'),dict(__name__='__main__',__file__=str(p.resolve())))"
if ($LASTEXITCODE -ne 0) { throw 'trace failed' }
```

同 env 两次全 C，检查 trace.json 的 idx=2、engine_hp、hp_before 与 stats_before.battle.loss。预期重放一致，已见 loss=18 同而 HP=71/53 即复现。一次稳定不足以关闭。后续采集第二战结算 HP、节点 ID、行动、事件、休整与 RNG 状态，找首个不同值。修复验收需连续及插入其他 seed 后重放、跨新进程首现均同轨，覆盖 v3 失败样本和稳定对照。

## §5 总账写入内容

应在 _meta_effect_ledger_result.md 末尾追加下段并保留原版，无需新建总账。本轮按既有产物不碰，仅提供可直接写入的增量。

> 2026-12-14 增量｜第七类 iso0100，按实验名去重，第六个可合成对照。eval_016，轴 76141，C→T（M=T），288 对，C 23、T 25、共同到达 15、onlyC/M 8/10、共同未到 255。T−C +0.69pp，配对 SE 1.48pp，旧账正态 95% CI [−2.19,+3.59]pp，主验收 bootstrap [−2.08,+3.47]pp，无定论。只计终点，信物审计不合成。六行 2976 对按旧逆方差法仅作敏感性分析，−0.33pp [−1.14,+0.48]pp，Q=3.85，df=5，I²=0%。按 01:20 核对共 1728 个唯一 seed，旧轴复用，正式区间需按 eval seed 整簇重采样重算，不能把 2976 对视为独立。

## §6 红线自查与提交裁决

**放大前不提交，本轮不 commit、不 push。** 保留六个诊断脚本、_hp0140_lane.py、_hp0140_lane_evidence.md 原状。今后解除限制后先将六个 _diag_{lane_parity,lane_drift,seed_replay,replay_generic,replay_snapshot,hp_trace}.py 与证据、smoke 入口归档为诊断组，连同依赖 _hp0140.py 核清归属。正式组仅 _hp0400.py、本报告和本轮交接段。归档前先解决硬编码输出覆盖、smoke 校验不足及未跟踪 smoke 指纹依赖。排除 runs、权重及并行改动。

本轮新增正式入口、报告，追加 HANDOFF.md。未修改游戏、任何 .gd、卡表、strict-keys、主判定、权重或历史 runs。只读 HEAD main 28ee4469。Git status、Python 启动被拒，提权审批请求失败，约 610 项来自任务书。PowerShell 核对原始轨迹、12 对记录及三权重 SHA 均吻合。新入口仅静态检查，未完成 Python 编译、四路实跑或复验，无新增效应结论。下一步执行 §2。