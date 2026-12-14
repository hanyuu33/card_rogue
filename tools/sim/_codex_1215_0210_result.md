# 2026-12-15 02:10 题单复现与门禁契约

DECISION: Q1 批准，Q2 选 a，Q3 选 a 限契约样例，Q4 冻结基线，Q5 Commit YES / Push NO。无训练、模拟器或端口操作。

## 复现边界

- 必需历史为 _eval_history_0210.txt 的 855 条 runs 相对路径，加当前递归发现的全部 eval_*.json。核清单 SHA、基线 56044 行和排序去重题号 SHA。即使新机器也不允许空集。缺件、拒读、非法 JSON、空数组、坏行、布尔或越界 seed、文件内重复一律 3。跨文件同题合并并保留来源。
- 保留 150000–152999，271003+104729k（0≤k<80），_collect_resample_seeded.py 诊断板 55000–55009 各 96 题，以及 runs/d13_resample_raw/train_00…03.jsonl、holdout_00…04.jsonl 的首行 plan。只消费登记头，分别核 7410000+104729k 的 384 题和 8420000+104729k 的 160 题。扩批须先更新登记。派生 _pool_big_d13_aux_resample.json 和 _pool_big_d13_aux_resample_holdout.json 含快照，前者还含旧样本。本次均拒读，不作为本次生成输入。实际使用前仍须追查旧样本、课程和实际两臂用池，来源不明不放行。
- 每板最多尝试 1000 次。整板跳过记录 root/panel/eval_seed/why/hits/sample/source，原因与来源为数组，命中按不同题号计，样本取最小三项。终检从成品重新求交。0 完全复现，1 用法，2 生成失败或候选漂移，3 输入异常、I/O 或冻结污染。
- 原件只读，临时目录写候选，双摘要和字节一致仍不覆盖。冻结后命中立即退出 3，停用该版本及关联结果，保留原件和命中日志，查清来源后另行登记新版本、输入快照、固定起点、算法、用途和输出路径，再独立核验、冻结新摘要。禁按成绩删板或换题。正式回放前执行此检查，回放产出的 eval 文件会使旧题不再具有未使用资格。

## 验证记录

PowerShell 按 UTF-8 解析 855 份，2816 种题，文件内重复 0。九份登记头公式与原件零交集。独立 JS MT19937 在内存中前置排除 6152 种题，重建 121507–121626，120 板 11520 题全唯一，跳板 0。沿用原报告元数据重排 JSON 与原文一致，132872 字节。PowerShell 复算有序载荷 SHA256 为 512BA0D8A46A73BED024D3715BBF10667B8A9461966A7DFF12E84F4D079BA642，文件为 458E3560C3AC458577FAB27BFA30B322631A94000E5E25903A2B884D47EDD02D。

Python、Git 启动拒绝，自动审批失败。下面是待验命令，当前没有 Python 或 ps1 实跑通过结论。

- python -B _eval_seed_plan.py
- python -B -m unittest -v test_eval_seed_plan test_boss_root_contract
- python -B test_boss_root_contract.py CASE，CASE 依次 SelfTest / History / Pass / Fail / Short / Bad / Overlap / Layer，预期 0/0/0/2/3/1/3/3。SelfTest 核正负和不足根，History 按原脚本读取 deck_aux、dose、pool、macro_a_v1、cogrowth_v1，完成五组诊断返回 0。
- 夹具 eval_016，r=0…11，p=0,1，每板 j=0…15，seed=32r+16p+j+1。两臂按题配对，板 0 前 |d| 题仅正差 mixed 或负差 control 的 rooms.boss.n=1，余为 0。Pass 的 d=r+1，Fail 为 r−6。Overlap 把根 1 板 1 首题从 49 改为 1，清单和两臂同步，Layer 再把所有 layer 由 1 改 3。Short 在重题基础上仅取前 11 根，352 对，优先 k。Bad 仅把首板 mixed 第一题改成 999999。验收器只支持固定夹具，不能替代生产脚本。

## 唤醒和交付

没有新干预或独立校准证据。零共享下已有两轮误报超过 7%，追加网格不能解决。分别按以下证据唤醒对应验证，单项通过不授权训练。

1. 原脚本可合法运行后逐项比对上述退出码与拒绝原因，有差异先查门禁。
2. 独立校准样本来源和隔离可核，先登记 SD、q 估计器和区间，再测 V0 高低两侧。两轮均要求误报上界 ≤5%、功效下界 ≥80%，失败停用。
3. 实际用池可追溯且两臂第 16 轮检查点齐备，核零交集、路径和摘要，再验同权重每根五板各 96 题逐项配对。重审训练另需新干预、B 多题无回退、根间训练流独立和串行预算达标。

拟一笔 test(sim): harden frozen seed replay and exercise Boss gate contracts。仅 _eval_seed_plan.py、_eval_history_0210.txt、test_eval_seed_plan.py、test_boss_root_contract.py、本稿、tools/sim/HANDOFF.md 本节。先核 git status -sb、逐文件差异、暂存内容和 git diff --cached --check。排除 runs、外部验证稿、brief、日志及店长改动。

## 02:32 勘误与裁决（覆盖 0200、0210 派生池口径及上文唤醒第 3 条）

据独立实测，runs/_pool_big_d13_aux_resample.json 与 runs/_pool_big_d13_aux_resample_holdout.json 可解析，分别含 236、36 条跑批记录，记录无 seed 字段。此前拒读仅反映工具权限。两池不属于历史评估题集，不进入题号排除集。无 seed 不能证明样本隔离。

3. 分开核验题号和用池。用历史评估、保留区及已登记的原始采集计划核冻结题号零交集。对两臂实际加载的池、旧样本和课程追溯路径、摘要、来源与训练/留出归属，按实际加载逻辑核 deck/deck_cards 的构造、筛选、重复与采样权重，解释跨集重复。来源不明或隔离无法证明即停止。两臂第 16 轮检查点路径、摘要齐备后，固定各自权重，每根五板、每板 96 题逐项配对。重审训练仍须新干预、B 多题无回退、根间训练流独立和串行预算达标。

接受 e7b73444 的独立回执，维持原冻结件与基线。生产 ps1 未实跑。独立稿 §4 的“唯一”撤回。Get-FileHash 匹配 FILE_SHA，PowerShell 解析确认 239790827 仅出现一次，位于 root=0、panel=0、eval_seed=121507 的首位。原 test_codes 保留原件并注入该题，5b 另用替身验证污染。独立用例 4、5 初版的临时目录缺历史，exclusions 先返回缺件错误，不能证明 FILE_SHA 分支。新增 test_quarantine_reasons 固定同一排除集，分别核改件隔离消息、原件污染日志与停用提示，均禁止生成。新增测试不计入已通过的 10 项。

## 02:40 收尾裁决

DECISION: 维持冻结件与基线。沿用上文第 1、2 条和 02:32 修订的第 3 条。题号与用池分别核验。未出现新干预或独立校准证据，不追加网格或训练。

接受独立回执 11 项单测通过、负测 34 项通过。用例 5 的反向文案断言在回执之后补齐，须复跑。六件合一笔本地提交，含两份独立脚本及验收稿，排除 brief、日志、runs 和其他改动。Push NO。
