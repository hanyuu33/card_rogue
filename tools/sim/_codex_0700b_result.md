# 2026-12-14 07:0x｜HP0140 重新裁决

## 1. DECISION: 撤销常驻双 lane，分列两个复现用例，根因待证

914101 的 i=118，seed 40784991，常驻前缀 C 70→70、T 63→71，独立单局 C 70→70、T 70→71。足以否决 (a) 的配对保证，强支持跨局历史依赖。尚无证据把来源锁在全局 RNG，也未分离 Python、Godot 和其他状态。

关键纠正：_diag_hp0400_prefix.py 的 level 取 row.result，记录终局。原始 i=117 两侧 audit.entry.level 同为百眼动员、node=32、before=35，实收 35/71。终局不同可由本局处理造成。119 行前缀的终局差 12、Boss 差 7 都不能诊断携带。后续诊断分开记 result 与 entry_level，保留完整 audit。旧文件保持原样。

- HP-REPLAY-276038499 保留同 env 全 C 重放用例，按 _codex_0400_result.md §4 比较第三战实收，现有 71/53，预期一致。
- 新增 HP-CARRY-40784991。最短已验证构造为前 119 局，沿用任务书 §1 的 prefix 和 single 命令，换空目录。下一步做两条全新进程，前 118 局分别全 C、全 T，i=118 均强制 C，另做独立 C 锚点。预期目标完整 entry、row 同，若仍为 70/63 即隔离出前史效应。若相同则复查目标 arm 与历史的交互。对稳定复现的前缀分块删减后再验，不假定单调。记录第二战结束、恢复、事件、选路及第三战前状态，首处分叉再追 RNG。两例均须跨进程重复通过才可讨论关闭，未认定两个独立根因。

## 2. DECISION: 授权主代理写 _hp0400b.py，执行一次隔离验证

固定 914101、914102 各 288 对，四路，两轴各 C/T 同步，training_slot(4)，新目录 runs/hp0400b_fresh_01。共 576 对、1152 次独立启动。按每臂 3.4 秒理想约 16.3 分钟，Python 导入、CUDA 初始化及同步可能额外耗时。沿用锁内 55 分钟软限。只研究隔离后配对及原预设信号，不扩样、不拼旧行。既有轴已见，不能作独立正式验收。

复用 _hp0140.py 的 SOURCE、init、schedule、validate、summarize，入口内在排程与复验前均设置 h.N=288，原文件不改。固定原配置、权重指纹及旧裁决 §3 的全部不变式。父进程只调度，每臂每局新 spawn Python + 新 Godot，独立端口和日志，单局后回收，不能只重置 RPC。每轮四臂，逐对写盘 flush 即验。记录轴、索引、seed、arm、启动标识、端口、退出状态和输入 SHA。先用 i=118 单独在 runs/hp0400b_gate_01 做 C/C/T/T 四新进程门检，同臂完全相等，跨臂通过 validate 且复现 70→70/71，门检不入样。

入口命令约定，在 tools/sim 沿用旧 §2 的 PowerShell 环境与 Python 路径。三个目录/文件检查及验算由入口负责，运行目录必须新建，verify 只读。

```powershell
$env:SIM_OBS_CTX='1'
$env:SIM_INTEL='1'
$env:PYTHONUTF8='1'
$py='C:/Users/Administrator/.workbuddy/binaries/python/versions/3.13.12/python.exe'
& $py -m py_compile _hp0400b.py
if ($LASTEXITCODE) { throw 'compile' }
& $py -B _hp0400b.py runs/hp0400b_gate_01 --gate
if ($LASTEXITCODE) { throw 'gate' }
& $py -B _hp0400b.py runs/hp0400b_fresh_01
if ($LASTEXITCODE) { throw 'run' }
& $py -B _hp0400b.py runs/hp0400b_fresh_01 --verify
if ($LASTEXITCODE) { throw 'verify' }
```

门检失败、任一失配、超时、异常退出、加载错误、哈希变动均停整批，保留现场，禁止筛选、替补、续跑。设子进程超时并回收。复验按 schedule 校对两轴原文件、合并文件、启动记录及 summary，缺行、重复、任轴零处理或缺 HP0400B_OK / HP0400B_VERIFIED 不采信。失败只用首个异常 seed 做新进程 C/C、T/T 定位。

按旧 q=18/288 预计 MDE80≈4.13pp，故大概率无法回答 2pp 问题。原判据不动，任轴 MDE80>2pp 优先 UNDERPOWERED，否则主轴净增至少 6 且复核至少 1 才 WAKE，仅启动跨房保血评估，其余 HOLD。取消旧 §3 自动另轴扩样建议。UNDERPOWERED 或 HOLD 均按第三战 entry.level 分组，列实际补血数、该战死亡数及比例，按死亡数降序选首组回放，确认是否在满血入场仍败，查首个可避免损失的决策。不得由终局字符串推断第三战死亡。无该战死亡则追踪补血后仍未达 Boss 的首个失败房间。

## 3. DECISION: 原状封存

PowerShell 逐行复核两轴 JSONL，忽略 after 比 entry，未处理时另比 row。914101 为 119 行中 1 处可见失配，914102 为 118 行中 0 处。236 行未检出，干净对数未知。停时样本不估污染率。summary.json 缺失符合中止。五个目录和 runs/_hp0400_run01.log 保留，全部不计效应。

SHA256 按 914101、914102、失败日志排列。

```
28D7E2871249743582A04AE82577D8BFA1009CFD8973EABFE7D9E758B371C5F6
5E3BF02F596419F7D1934248DBE4BB5DEAF01A5F4CA59CBFAC75A124F83C22DC
9AF99B459BB742B6FD66E94ED6D09EB346DE1737EDFF00E15328BA08F0D96D73
```

## 4. DECISION: 总账只追加一次设计失效注记

见 _meta_effect_ledger_result.md §7。§6、效应行数、分母、合成与权重不变。

## 5. DECISION: 批准单独的失败证据提交

明确范围为 _hp0400.py、_diag_hp0400_prefix.py、_diag_hp0400_single.py、_codex_0400_result.md、_codex_0700b_brief.md、_codex_0700b_result.md、总账仅 §7 和 HANDOFF.md 本段。确认 _hp0140.py 归属及版本，未跟踪则单独核清依赖再归档，复现权重指纹见原 manifest，smoke 指纹依赖须一同说明。排除 runs、权重、并行更改和 b 实现。提交前核对 status、逐文件 diff 和暂存内容，禁止整文件夹暂存。当前 Git、Python 启动被拒且提权申请失败，未提交、未推送。本档为裁决与只读数据复核，b 尚未实现或运行。
