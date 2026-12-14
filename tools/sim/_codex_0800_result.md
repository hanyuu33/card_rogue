# 2026-12-14 08:0x ｜ HP0400b 裁决

## 1. DECISION: 封存 HP 效应估计，转第三战诊断

维持 UNDERPOWERED。MDE80 为 3.07 / 3.17pp，任轴超过 2pp 就先停。+1.39 / +3.82pp 只记观察方向为正。没有预设非劣界和相应检验，不能写「不劣于」。复核轴精确 p 小也不覆盖原门槛。两轴已见，不扩样、不入合成、不更新权重。仅当另有独立机制证据且全新未见轴的预注册设计预计两轴 MDE80 均 ≤2pp，才重开 HP 问题。

PowerShell 读取两轴 JSONL，排除 after 后按嵌套 JSON 比较 entry 无差异，实际补血 83/79，onlyT 对 onlyC 为 7:3、11:0。按原死亡口径得到 29/22，全部 battle+elite 恰赢两场。三关合计是 **25 对，24 死，0 到 Boss**。赫尔墨斯 12/13、机甲巨兵 7/7、钢铁要塞 5/5。914102 i=282 seed 928631677 赢过第三战。三关占全部补血样本 25/162、死亡 24/51，其余关 27/137。分组为事后选择，牌组、敌阵、策略与随机轨迹尚未拆开。

## 2. DECISION: 立即执行有限回放

新增 _hp0800_replay.py，工作目录 tools/sim。固定 914101 的赫尔墨斯全部八局和机甲巨兵 i=65。i=40、65 是 C 到 Boss 而 T 第三战死的反例，额外重放 C 各一次，先查这两局的动作分歧。9 个 T 各重放两次，逐局从第三战起按时间试前八个有第二合法动作的决策，每次从头新进程只替换当前一步，后续恢复原贪心策略。至多 20+72+9=101 次启动，无新样本。

```powershell
$env:SIM_OBS_CTX='1'
$env:SIM_INTEL='1'
$env:PYTHONUTF8='1'
$py='C:/Users/Administrator/.workbuddy/binaries/python/versions/3.13.12/python.exe'
& $py -m py_compile _hp0800_replay.py
if ($LASTEXITCODE) { throw 'compile' }
& $py -B _hp0400b.py runs/hp0400b_fresh_01 --verify
if ($LASTEXITCODE) { throw 'verify' }
& $py -B _hp0800_replay.py
if ($LASTEXITCODE) { throw 'replay' }
```

验收要求 HP0400B_VERIFIED、HP0800_REPLAY_OK 和 runs/hp0800_replay_01/progress.json 九行记录。原臂 audit、row 对原盘，重复 T 轨迹一致，分叉前轨迹及当步观测哈希、合法集、前两动作一致。只把该步换 top-2 后第三战由败转胜且重放同轨再胜记为 rescue，索引从 0 起。它仅代表限定搜索内首个可复现翻盘点，不估计期望伤害。失配或异常停查首例，保留现场。零命中不推断无解，下一步对两个反例逐步对齐 C/T 出牌、手牌、敌方状态和首次 HP 以外的差异，检查补血是否改变动作排序，再查入场牌组能否处理该敌阵。

## 3. DECISION: 本档不开真实训练

iso0100 未定，死亡集中没有提供动作监督标签。当前可执行任务为 §2，无训练启动命令。冻结 runs/l2_demo_weight_v1/macro_010.pt、runs/codex_s7_seg5_from114/battle_046.pt 和 runs/power_net_iter3.pt。若至少三个不同 seed 有可复现翻盘，启动新训练种子上的纠错对采集，否则先走反例定位。旧轴与本次回放只作诊断。新种子在自然血量 L2 D13 strict-keys 第三战至少拿到 32 个不同 seed 的重复翻盘对、覆盖至少两关后，才开 battle_046 战斗策略的合法动作偏好微调，胜者优于原动作，宏观和 intel 冻结，困难关与普通关原策略保留样本 1:1。预留独立未见种子分别评第三战胜率、普通关退化及到 Boss 率。上述阈值为本次工程筛选条件，不是效应验收。禁止直接续跑原 PPO。

## 4. DECISION: 分两次本地提交，不 push

1. 证据组仅 _hp0140.py、_hp0400b.py、_accept_hp0400b.py、_hp0400b_third_battle.py、_hp0400b_result.md、_codex_0800_brief.md、_codex_0800_result.md 和 HANDOFF.md 本段。建议 test(sim): archive isolated HP0400b evidence and shared probe。
2. §2 通过后单独提交 _hp0800_replay.py、回放结果摘要及对应 HANDOFF.md 增量。建议 test(sim): replay isolated third-battle alternatives。
3. 排除所有 runs、权重、历史诊断数据及并行修改。保留本地 gate/fresh 和 runs/_hp0140_lane_smoke/lane_pairs.json，后者的 sha256 是正式重跑依赖。新克隆须另备这些外部输入。fresh manifest 八项 Get-FileHash 全部相符，_hp0140.py 为 607ef990d5138b1369adabae042a18180166592b06dfd56afbf44225c44e7d70。两轴 JSONL 按轴序为 18EBE5933793191A26117E8A4B0E8043904DA20AFEFEA3B71348E3D9B01D709A、85E17C0102C1BCFAF4514B8CBA8EC8A896E7AE5575FC9377D76047BE4EF508DC。

执行状态为 main 9756bcfc。Git status、Python 复验及编译均被拒，提权申请失败。尚不能确认并行差异，须先核对 git status -sb、逐文件 diff、暂存清单及 git diff --cached --check。回放未编译、未运行，未提交、未推送。
