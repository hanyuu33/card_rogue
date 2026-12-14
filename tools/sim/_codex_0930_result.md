# 09:3x 自然血量末段裁决

1. DECISION: 12140833 仅作搜索编号，保留 12140832 独立评测。复用 12140831 完整批次的双败基线，新增筛查 0。沿用每关最多 4 例，排除已胜 73，固定赫尔墨斯 56/58/76、机甲 124/181，不补缺。自然血量、L2 D13、strict-keys，死亡前最后 8 个有第二合法动作的点逆序去旧，不回填。每次新进程只换一步 top-2，核对入场、前缀及分叉，首胜完整同轨复胜即停，异常停查。最多每局 9 次，76 仅 2 次，总计 33+5=38。
2. DECISION: 开局轴停采。末段独立计数，≥3 个不同 seed 复胜并覆盖两关才允许在全新训练种子上验证采集可行性。旧 73 不抵门槛。STOP 则封存末段，仅读取败局轨迹，检查首次可见失血前最近可替换点。至少两局且覆盖两关有两窗均未测试的该点时才另立失血前单点试验。翻盘计数不估计收益。
3. DECISION: 下列五文件本地提交，不 push。排除完整和中断 runs、日志、共享 HANDOFF 和并行改动。先核对文件归属及 diff，再执行。

~~~powershell
git status -sb
$f='_codex_0930_brief.md','_codex_0930_result.md','_hp0900_window.py','_hp0830_pilot_result.md','_hp0930_tail.py'
git add -- $f
if ($LASTEXITCODE) { throw 'add' }
git diff --cached -- $f
git diff --cached --check -- $f
if ($LASTEXITCODE) { throw 'diff' }
git commit --only -m 'test(sim): verify late choices and bound natural HP tail search' -- $f
~~~

4. DECISION: 训练冻结。本批合计最多 6 对。跨训练批次自然血量同轨复胜 ≥32 个不同 seed、≥2 关且重建 obs、合法掩码和偏好动作一致后才启动 battle_046 偏好微调。每 seed 一对，宏观和 intel 冻结，困难与普通保留样本 1:1。独立评第三战胜率、普通退化和到 Boss 率。
5. DECISION: 主代理在 tools/sim 仅执行一次下列命令。

~~~powershell
$env:SIM_OBS_CTX='1'
$env:SIM_INTEL='1'
$env:PYTHONUTF8='1'
& 'C:/Users/Administrator/.workbuddy/binaries/python/versions/3.13.12/python.exe' -B _hp0930_tail.py --run
if ($LASTEXITCODE) { throw 'tail' }
~~~

回灌 RC=0、HP0930_PLAN_OK 5 33 38、HP0930_TAIL_OK 5 <复胜数> launches <次数> PASS/STOP 及 runs/hp0930_tail_01/progress.json。STOP 是完整阴性结果。异常保留目录并报告首错。

本地只读 main ed813feb。PowerShell Get-FileHash 核对 manifest 10 项和五对基线一致，ConvertFrom-Json 确认五局终局零血及 33 个不同于首选的合法备选。旧 _window_0900.json 保留原样，修正版脚本改用最后选择判断。Git/Python 启动被拒，审批请求失败，未核暂存、未运行 Python、未提交、未推送。
