# 2026-12-14 08:3x 第三战纠错对裁决与交接

## 1. DECISION: 选 iii，限定两关试采

原 ≥3 门槛未过，保留为扩大采集条件。两次翻盘都在赫尔墨斯的试炼，不能外推机甲巨兵。旧 T 只提供搜索方案，不作训练数据。PowerShell 重读 progress.json 九行，命中 40/4、189/1。40、65 首次动作分歧时合法索引相同、前两动作互换。65 的差异步包括 7、8、23，7_65_0_1.json 仍败。obs 哈希不能验证仅 HP 变化。封存 HP 效应分析，翻盘计数仅作采集可行性判断。

在 tools/sim 执行一次，沿用隔离新进程、strict-keys、L2 D13、自然血量。12140831 固定 288 个候选，沿用 h.schedule 排除历史列表及 914101/914102，12140832 保留评测。每关按索引取前 4 个第三战败局，不补缺。每局基线两次，前 8 个可替换点逐一仅改 top-2，首胜再验一次，最多 376 次启动。每 seed 最多一对。仅保存可按 seed、步号和 obs 哈希重建的索引，训练前须重建状态并核对合法掩码和动作。

```powershell
$ErrorActionPreference='Stop'
$env:SIM_OBS_CTX='1'
$env:SIM_INTEL='1'
$env:PYTHONUTF8='1'
$py='C:/Users/Administrator/.workbuddy/binaries/python/versions/3.13.12/python.exe'
& $py -m py_compile _hp0800_counterfactual.py _hp0830.py
if ($LASTEXITCODE) { throw 'compile' }
& $py -B _hp0400b.py runs/hp0400b_fresh_01 --verify
if ($LASTEXITCODE) { throw 'verify' }
& $py -B _hp0800_counterfactual.py
if ($LASTEXITCODE) { throw 'counterfactual' }
& $py -B _hp0830.py --check
if ($LASTEXITCODE) { throw 'align' }
& $py -B _hp0830.py --pilot
if ($LASTEXITCODE) { throw 'pilot' }
```

验收 HP0830_ALIGN_OK、HP0830_PILOT_OK 和 runs/hp0830_pilot_01/progress.json。异常停查首例，保留目录。只有新盘 ≥3 个不同 seed 同轨复胜且两关均命中才扩大到其他全新训练轴。否则停本轮采集，先只读检查未翻盘局的首次失血、剩余可用动作与第八次尝试后的决策覆盖。若发现至少两局致命失血前最后选择落在窗口外，另立新轴测试末段窗口，不追采旧轴。两关无足够入场则先审查关卡覆盖。

## 2. DECISION: 不开真实训练

旧两例来自补血干预和筛选后的搜索，无法验证自然血量泛化。正式训练仍要求自然血量新训练 seed ≥32 个同轨重复翻盘对、覆盖 ≥2 关，试采合格对可计入。只微调 battle_046 合法动作偏好，冻结宏观与 intel，困难和普通保留样本 1:1，独立评第三战胜率、普通关退化及到 Boss 率。不开 PPO。

## 3. DECISION: 对齐工具随本组本地提交

原工具只报告首个字段差异，保留原件，由 --check 补齐逐步断言。验证后核对 git status -sb、逐文件 diff 和暂存清单，仅提交以下五个文件。已跟踪结果文档仅含本次更正时方可整文件纳入。

```powershell
$files='_codex_0830_brief.md','_codex_0830_result.md','_hp0800_counterfactual.py','_hp0800_replay_result.md','_hp0830.py'
git add -- $files
git diff --cached --check -- $files
if ($LASTEXITCODE) { throw 'diff' }
git diff --cached --stat -- $files
git commit --only -m 'test(sim): correct counterexample attribution and bound natural HP pilot' -- $files
```

## 4. DECISION: 排除共享 HANDOFF，交接以本文为准

根 HANDOFF.md 留给 R1052，不改索引。tools/sim/HANDOFF.md 仅本地追加，不混入已有段落。排除 runs、权重和并行改动，不 push。

只读 HEAD main d1e14f06。Get-FileHash 比对 fresh manifest 八项一致。Git 和 Python 启动遭拒，审批请求失败，无法核清并行差异。本轮未编译、未试采、未提交、未推送。下一步执行 §1 后按 §3 提交。
