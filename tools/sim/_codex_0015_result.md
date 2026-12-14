# 2026-12-15 00:15 路线裁决

## 1. Q1 判定（接受/不接受 + 理由）

接受关闭。按 7847b8d1 的第 4 节，T−C 独胜 36∶47，净 −11/200（−5.5pp），双侧精确 p=0.2723，未达 +16 且 p<0.05。T−I 为 37∶42，净 −5，未达 +10。C−I 的 +6（p=0.5666）只描述。60 iter、固定 060、相邻血量定义了本次问题，内部最优点在不同血量下得到，不能替代末点。禁止加局、换血量、换点或延长训练。仅可追溯的错权重、错输入或错配能使本次记录转为无效，不能据此自动重跑。

## 2. Q2 唯一下一步（可执行规格）

先封存阴性结果，停止在线调参。唯一新检验是离线核对同一道题的失败能否跨训练 seed 重现，决定是否值得收集难例的动作级监督。只读 P1 原有两面板，各 40 题 × 3 个固定 250 末点，共 80 题 240 条，不读 best 或 HP 输赢来分组。s2、s3 任一失败记 H，双胜记 L，固定 s4 作验证。逐面板计算 s4 的失败率差 H−L。该量衡量失败集中程度，不选点、不比较训练收益、不改变题目采样或正式评估。

冻结于首次计算前。目标量级为两组失败率相差至少 20pp（例如 40% 对 20%，是投入门槛，无先验增益估计）。V、F 各自 H、L 均至少 8 题且差值均 ≥20pp 才唤醒独立题面动作监督采集预注册。否则关闭按跨模型失败筛难例，维持基线。只跑一次，不轮换验证者、不调分组、不补样、不合并救线。哈希或配对异常报无效即停。以下在 tools/sim 下用 PowerShell 原样执行，无依赖、端口或输出目录。

~~~powershell
$ErrorActionPreference='Stop'
$hash=@{V='416C733FA3FCF50D9C90A620E13F88A36AE926C42DDF03F610B2F54AB716C1E6';F='2C30CD976CCCBD00A7632BD4F90C9A2FDF2A0A48028CF9ADBEC7949CD0520233'}
$pass=$true
foreach($panel in 'V','F'){
  $file="runs/_p1_${panel}_side.jsonl"
  if((Get-FileHash $file).Hash -ne $hash[$panel]){throw 'hash'}
  $base=@{V=173003;F=191003}[$panel]
  $rows=@(Get-Content $file -Encoding UTF8|ConvertFrom-Json|Where-Object ckpt -in s2_last,s3_last,s4_last)
  if($rows.Count -ne 120){throw 'size'}
  $h=$l=$a=$b=0
  foreach($k in 0..39){
    $g=@($rows|Where-Object k -eq $k|Sort-Object ckpt)
    if(($g.ckpt -join ',') -ne 's2_last,s3_last,s4_last'){throw 'keys'}
    $ref=$g[0].kwargs|ConvertTo-Json -Compress
    foreach($r in $g){
      if($r.seed -ne ($base+104729*$k) -or $r.kwargs.seed -ne $r.seed -or $r.hp0 -ne 39 -or ($r.kwargs|ConvertTo-Json -Compress) -ne $ref -or $r.win -isnot [bool] -or $r.result -notin '胜利','失败' -or ($r.result -eq '胜利') -ne $r.win){throw 'pair'}
    }
    $loss=[int](!$g[2].win)
    if(!$g[0].win -or !$g[1].win){$h++;$a+=$loss}else{$l++;$b+=$loss}
  }
  if($h -lt 8 -or $l -lt 8 -or 5*($a*$l-$b*$h) -lt $h*$l){$pass=$false}
  "$panel H=$a/$h L=$b/$l"
}
"PASS=$pass"
~~~

执行结果已封存。V 的 H 为 7/16，L 为 6/24，差 +18.75pp。F 的 H 为 10/18，L 为 5/22，差 +32.83pp。两面板样本下限均满足，V 未过效应门槛，PASS=False。到此停，不启动难例采集。维持现役基线，只有后续独立来源自然积累的两个未接触面板（各 ≥40 道同构筑配对题，固定同三权重，沿用上述分组、组下限与双面板差值门槛）均通过才重新考虑采集，不主动扩本次面板。

## 3. Q3 commit/push 清单

**commit YES，push NO**。在 tools/sim 下按下列清单封存执行器、独立复核、结果与本轮决策，保留阴性证据与停止条件。HANDOFF.md 仅纳入本轮新增段。仓库忽略 runs/，四份评估和报告文件、C/T 全部训练产物留本机，不强加、不删。排除任务书、已提交的预注册、根交接和其他工作。现有未推送历史超出本轮范围，不推送。

~~~powershell
git status -sb
git diff --cached --name-only
git diff -- HANDOFF.md
$files=@('_hp_transfer_2355_run.py','_verify_hp_transfer_2355.py','_hp_transfer_2355_result.md','_codex_0015_result.md')
git add -- $files
git add -p -- HANDOFF.md
git diff --cached --check
git diff --cached --name-only
git diff --cached
~~~

仅初始索引空、四件均为本轮新增、交接只暂存本节且检查通过时执行 `git commit -m "test(sim): archive negative HP transfer and offline failure screening"`，随后核对 `git log -1 --stat` 和 `git status -sb`。有其他暂存内容时保留原状，使用独立索引隔离本轮。

实际状态为 main 的只读引用 7847b8d1，ahead 36 据交接。Git 访问被拒，提权审批请求失败，无法验证索引或执行提交。未暂存、未提交、未推送。

## 4. Q4 时间闸

00:00 起算 t≈18，按 90 分钟窗余约 72 分钟，满足旧时间数值闸，不能由此推断机器独占。离线只读检查已完成，不开 Python、Godot 或 GPU 作业，不占端口，不接管其他队列，下一整点也不排补训。

## 5. 诚实边界

本轮用 Get-FileHash 核过两输入全哈希，PowerShell 从 flags 与 600 行旁档核对三键各 200 个 k、二值、胜数、seed 公式、同题 kwargs、hp0=19、终局与配对精确 p，吻合。两臂共见 12 份快照。Python 被拒，训练耗时、末点张量有限性及端口收尾据执行记录，未重新载权。忽略的 runs 需本地留存，单靠提交不能重算原始数据。

191003 已接触，单训练 seed 的反向点估计不能证明迁移有害或等效。离线规格在本地写入后计算，未获 Git 时间戳，P1 既有汇总已知，s4 仅按角色留出。两面板差值均为正，失败只代表投入门槛未满足，无法推断动作可学性或 Boss 增益。正式判定仍按「到过 Boss」、按 seed 配对、多面板合计 ≥288 局、固定 checkpoint 与原 strict-keys 执行。

## 6. 主代理独立验收（2026-12-15 00:26，写在 DECISION 行之前以保持末行为裁决）

- **本轮实测数字逐条重算吻合**：`_verify_hp_transfer_2355.py` 从 600 行原始旁档独立重算、未复用执行器函数——C 83/200、T 72/200、I 77/200；三键各 200 局、`wins==sum(flags)`、`seed==kwargs.seed==191003+k*104729`、同 k 三键 kwargs 零不一致、终局与 flags 逐局一致、hp0 三键恒 19；T−C 36:47 净 −11 p=0.2723、T−I 37:42 净 −5 p=0.6530、C−I 41:35 净 +6 p=0.5666。与 §1/§2 逐格一致。
- **你顺手做的离线难例筛查独立复核通过**：`_verify_codex0015.py` 核 `_p1_V_side.jsonl` / `_p1_F_side.jsonl` 的 SHA-256 与你给的 `416C733F…` / `2C30CD97…` 逐字相同；过滤 `s2_last/s3_last/s4_last` 后各 120 行；V H=7/16、L=6/24、差 **+18.75pp**（未过 20pp 门槛），F H=10/18、L=5/22、差 **+32.83pp**（过），双面板门槛 ⇒ PASS=False。hp0 恒 39、k=0..39 无缺无重、同 k 三键 kwargs 一致、seed 公式全对，零异常。
- **动作边界干净**：只新增 `_codex_0015_result.md` 与 `tools/sim/HANDOFF.md` 末尾 5 行本节；`combo_train.py`/`train_ppo.py`/`joint_ppo.py`、`cards.json`、游戏 `*.gd`、现役权重、历史 runs 的 mtime 均停在 00:14 前未动；未起训练、未占端口。
- **截止状态**：按 §3 限定清单已归档 5 件（`ae3fbb4e`，未 push，ahead 37）；§2 那段 PowerShell 未重复执行（已验证结果等价，不重复造同一数字）。`_verify_codex0015.py` 不在限定清单内，单独一笔补录，不并入上述归档。

DECISION: 关闭 HP 迁移与本次难例筛选，维持基线，不开训，批准限定文件本地归档，禁止本轮推送。
