# 09:5x 首次可见失血前单点

1. DECISION: 立项。12140834 仅作搜索号，复用 12140831 双败，12140832 留作独立评测。只测 58@17、124@12、181@16（从零计），首失血分别在 19、14、18。56/76 已测。五局两窗共 40+33=73 个局步组合，76 仅 9 个。自然血量、L2 D13、strict-keys 不变。每局新进程只在候选步换合法 top-2，随后恢复原策略。胜则再从头整局复验一次，入场、前缀、分叉正确且两次结果和完整轨迹相同才计。三局跑齐，无邻点、补缺或筛查，最多 6 次。异常停查。

2. DECISION: 仅三个不同 seed 复胜覆盖两关 PASS，旧 73 不计。仅解锁全新训练种子采集可行性验证。0/1/2 均 STOP，封存自然血量单步 top-2 翻盘对采集，停止换窗、换失血锚点和同轴扩样。五局首失血前紧邻一步均只有一个合法动作。STOP 后转只读机制核查，对照三组原轨与分叉轨的首次失血时点、失血量及此前合法动作数，区分延迟失血和减少失血，不据此追加搜索。回放仅判断可采性。

3. DECISION: 本地提交下列六文件。排除可再生成的 JSON、日志、全部 runs、共享 HANDOFF 和并行修改。先核对归属及暂存，确认旧脚本仅参数化共用回放。§5 验收后提交，不 push。

~~~powershell
git status -sb
git diff --cached --name-only
$f='_hp0940_presite.py','_hp0930_tail_result.md','_codex_0950_brief.md','_codex_0950_result.md','_hp0930_tail.py','_hp0950_preloss.py'
git add -- $f
if ($LASTEXITCODE) { throw 'add' }
git diff --cached -- $f
git diff --cached --check -- $f
if ($LASTEXITCODE) { throw 'diff' }
git commit --only -m 'test(sim): bound pre-loss replay to three untested natural HP decisions' -- $f
~~~

4. DECISION: 训练继续冻结。败败无可靠偏好标签，单例更新不能验证泛化。可做无梯度重建。仅跨训练批次自然血量同轨复胜 ≥32 个不同 seed、覆盖 ≥2 关、每 seed 一对且重建 obs、合法掩码和偏好动作全部一致后才允许 battle_046 偏好微调。宏观和 intel 冻结，困难与普通保留样本 1:1。独立评第三战胜率、普通退化和到 Boss 率。

5. DECISION: 主代理在 tools/sim 仅运行一次。

~~~powershell
$env:SIM_OBS_CTX='1'
$env:SIM_INTEL='1'
$env:PYTHONUTF8='1'
& 'C:/Users/Administrator/.workbuddy/binaries/python/versions/3.13.12/python.exe' -B _hp0950_preloss.py --run
if ($LASTEXITCODE) { throw 'preloss' }
~~~

回灌 RC=0、HP0950_PLAN_OK 3 3 6、HP0950_PRELOSS_OK 3 W launches N PASS/STOP，N=3+W。附 runs/hp0950_preloss_01/progress.json，核对 tested 依次为 [17]、[12]、[16]。异常保留目录和首错，不重跑。

本地读取 main cd5f2c8d。PowerShell 核验 10 项哈希与五局候选合法性、去重结果。Git/Python 启动被拒且审批请求失败，暂存区未核，未运行 Python、未提交、未推送。
