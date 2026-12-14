# 10:0x 封存与观测轨迹核查

1. DECISION: 本文件为封存记录，以下口径优先于 _hp0950_preloss_result.md §2。冻结自然血量 L2 D13 strict-keys 单步 top-2 的换窗、换锚、同轴扩样。按 progress.json 去重，56/58/76/124/181 开局 40、末段 33、失血前 3，共 76 点无复胜。73 另有 3 点，仅 @2 复胜，复验不重复计点。19/35 均非总数。仅当独立任务自然产生的非留出新训练轴证据在相同配置下已有 ≥3 个不同新 seed、覆盖两关、原败分叉胜且新进程复胜、前缀与合法性及重复轨迹核对一致，才重审采集可行性。禁止为唤醒主动补采。12140832 保留独评。

2. DECISION: 只做已有分叉的观测轨迹一致性审计。比较同一步 obs 哈希、HP、legal 序列和 top1。等长同结局且观测序列一致才记 same，共同前缀相同但长度或结局不同单列 boundary。hidden 指观测变化但共同段 top1 全同。same 跨 ≥3 seed、两关才 REVIEW 动作映射，否则 STOP。两种结果均不解锁采集。只读三个 runs 的 progress、6 份原轨、79 份分叉和 1 份复验，最多 89 文件、一次、60 秒，无模拟或训练，无写盘。

独立 PowerShell 统计 77 点 obs 有变，其中 11 点 top1 全同，另 2 点仅可见长度不同（56@33、124@33）。58@17 从 18 到 47 的 obs 哈希逐步不同，合法列表和 top1 相同，撤回冗余动作断言。124/181 仅说明首次可见掉血加重/前移，末决策 HP 不能替代终局。73@2 首个 obs 差异在 3，top1 到 11 才分歧。无效应估计。

3. DECISION: 验收后本地提交。排除 runs 全部、共享 HANDOFF 及其他并行修改。先确认暂存为空、文件归属及 diff。
~~~powershell
git status -sb
git diff --cached --name-only
$f='_hp1000_mech.py','_hp0950_preloss_result.md','_codex_1000_brief.md','_codex_1000_result.md','_hp1000_state.ps1'
git add -- $f
if ($LASTEXITCODE) { throw 'add' }
git diff --cached -- $f
git diff --cached --check -- $f
if ($LASTEXITCODE) { throw 'diff' }
git commit --only -m 'test(sim): archive natural HP forks and audit observation divergence' -- $f
~~~

4. DECISION: 固定 eval_016，battle_046、macro、intel 全冻结。73 仅正控。不同训练批次自然血量同轨复胜 ≥32 个不同 seed，覆盖 ≥2 关，每 seed 一对，obs、掩码、偏好重建全一致才重审训练。

5. DECISION: 在 tools/sim 执行一次，回灌 RC、批次 43/33/3 与末行。异常保留首错，禁止重跑回放。
~~~powershell
powershell.exe -NoProfile -File .\_hp1000_state.ps1 -Expected 79
if ($LASTEXITCODE) { throw "state RC=$LASTEXITCODE" }
~~~
预期 RC=0，HP1000_STATE_OK 79 same 0 boundary 2 hidden 11 STOP。本机脚本执行策略阻止直接运行，解析通过，独立命令完成统计。Git 拒绝启动且审批失败，未核暂存、未提交、未推送。
