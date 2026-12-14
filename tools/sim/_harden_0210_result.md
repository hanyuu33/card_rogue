# 题单生成器硬化 + 门禁契约 —— 独立验收（2026-12-15 02:10 档）

规格：`_codex_1215_0210_result.md`（DECISION: Q1 批准 / Q2 选 a / Q3 选 a 限契约样例 / Q4 冻结基线 / Q5 Commit YES, Push NO）。
执行者 codex（`gpt-6.3-astra`，`model_reasoning_effort=medium`，8m21s，rc=0）。
本稿只记**我方独立验收**，不重复 codex 自述；凡引用数值均给出可复跑命令。

## 1. 落地内容（codex 改的）

| 文件 | 状态 | 作用 |
|---|---|---|
| `_eval_seed_plan.py` | 改动 177+/52− | 前置排除、失败非零、污染停用、原件只读 |
| `_eval_history_0210.txt` | 新增 29,575 B | 855 条历史评估文件登记（`INDEX_SHA=FBF222D9…`） |
| `test_eval_seed_plan.py` | 新增 | 初版 3 例，02:32 补隔离原因专测后共 4 例 |
| `test_boss_root_contract.py` | 新增 | 门禁退出码契约的只读复刻（固定夹具） |
| `_codex_1215_0210_result.md` | 新增 | 裁决原文 |
| `tools/sim/HANDOFF.md` | +5 行 | 本档交接 |

## 2. 契约对照：你 0200 §Q1 点名的六条，逐条落地

| 要求 | 硬化后 | 我的验证 |
|---|---|---|
| 生成**前**载入保留集 + 历史集 | `main()` 先 `exclusions()`，再 `generate()` | 读码 + 用例 4/5b（`generate` 未被调用） |
| 历史集**前置排除** | `generate()` 第三类冲突 `intersect_excluded` | 用例 2：注入 1 题 → 整板丢、起点 121508 |
| 缺件 / 坏行 / 解析失败 → 非零 | `exclusions` / `read_eval` 抛 ValueError → `3` | 13 种坏件 + 缺件全部 ValueError |
| 碰撞记录齐全 | `root/panel/eval_seed/why/hits/sample/source` | 用例 2 断言键集合精确相等 |
| 终检断言零交集 | `ok` 含 `not overlap_existing` | 实跑 `overlap_with_exclusions=0` |
| 冻结污染 → 停用并重注册 | `contaminated` → 打印命中 → `return 3` | **用例 5b 专测**（见 §4） |

## 3. Q2(a)：重生成必须逐字节一致 —— **成立**

```
python -B _eval_seed_plan.py        # rc=0, 0.72 s
history_files=855 unique=2816
panels=120 seeds=11520 unique=11520 skipped_attempts=0
cross_root_pairs_with_overlap=0
overlap_with_exclusions=0
manifest_sha256=512BA0D8…BA642
file_sha256=458E3560…D02D        ← 与冻结原件逐字节相同
```

- 原件 `runs/_eval_seed_plan.json` 前后字节不变（`FILE_SHA` 闸自己验了一遍，我另用 `sha256` 复核）。
- 结论：前置排除对历史**零副作用**，原冻结件 `512BA0D8…` 继续有效，**不需要重新预注册**。

## 4. 我方独立验收（不复用 codex 的断言）

新写两件，均纯离线、零训练、零端口、零模拟器：

| 脚本 | 内容 | 结果 |
|---|---|---|
| `_verify_seedplan_0210.py` | 不复用生成器代码，独立解析 855 份评估、独立重算哈希、按 `eval_seed` 重放 120 板 | **PASS**（120/120 重放一致，276 对零交集，历史 2816 题交集 0） |
| `_verify_harden_0210.py` | 模块接口负测 34 项 | 独立回执 PASS，后续补断言待复跑，见 §9 |

负测覆盖：空排除集 → 冻结哈希（证明无副作用）；注入历史题 → 整板跳过 + 字段齐 + 来源记录；13 种坏件拒绝；缺件拒绝；
原件被改 → `3` 且不生成候选；**污染闸专测 5b**（把 `FILE_SHA` 改成脏件哈希让第一道闸放行，再让排除集命中冻结题号 → `3`）。

> 5b 为什么必要：直接改文件内容只会被 `FILE_SHA` 闸拦下（同为 `3`），污染分支（第 219–230 行）**走不到**。
> 5b 用替身验证污染停用。test_quarantine_reasons 用冻结原件和注入的排除集独立验证同一分支。

## 5. Q3(a)：门禁契约八用例 —— 全部符合

```
SelfTest→0  History→0  Pass→0  Fail→2  Short→3  Bad→1  Overlap→3  Layer→3
```

- 固定夹具与预期 `0/0/0/2/3/1/3/3` 逐项一致。合并 unittest 初版 10 项，补测后 11 项通过。
- **边界如实登记**：这是**只读契约复刻**（固定夹具，`example()` 自己算 t 界），不是 `_boss_root_gate.ps1` 本体执行。
  Restricted 仍禁止跑 `.ps1`，我没有绕过（未从 Bash 调 PowerShell、未改执行策略、未改门禁本体）。
  可执行证据仅覆盖契约复刻。生产脚本仅经静态审查，允许执行后须逐例核对退出码和拒绝原因。

## 6. 一处事实更正（对 0200 报告）

0200/0210 初稿记录两池拒读，02:32 已更正。独立实测如下。

- 两件在 `tools/sim/runs/` 下**可读**（8.78 MB / 1.67 MB），Python `json.load` 正常，各为 2 键（`meta` 236/36 条 `runs`）。
- 结构是**跑批记录**（`tier/level/node/hp/relics/deck/won/…`），**没有 `seed` 字段**（`has_seed=False`）。
- 所以「拒读」是**工具层提权失败**，不是文件损坏；且它们**不含题号**，本就不该被当作「历史评估题集」来前置排除。
  题号零交集另核历史评估、保留区和原始采集计划。无 seed 无法证明样本隔离。须追溯两臂实际用池、旧样本、课程及训练/留出归属，按加载逻辑核 deck/deck_cards 构造、筛选、重复及采样权重。来源不明或隔离无法证明即停止。

## 7. 复核命令

```bash
cd tools/sim
python -B _eval_seed_plan.py                     # rc=0, file_sha256=458E3560…
python -B -m unittest -v test_eval_seed_plan test_boss_root_contract   # Ran 11 tests OK
for c in SelfTest History Pass Fail Short Bad Overlap Layer; do python -B test_boss_root_contract.py $c; echo "$c=$?"; done
python -B _verify_seedplan_0210.py               # RESULT=PASS
python -B _verify_harden_0210.py                 # RESULT=PASS, fails=0
```

## 8. 红线

未改 `cards.json`、游戏 `*.gd`、strict-keys、主判定、现役权重、历史 runs、`_boss_root_gate.ps1`、其它 automation；
零训练、零端口、零模拟器；未接管并行「第 36 队」（pid 37704 / 端口 8933）；未 push。

## 9. codex 02:32 复核：我 §4 有一处判断错误，已修

codex 批：「独立用例 4、5 的临时目录缺历史，`exclusions` 先返回缺件错误，不能证明 `FILE_SHA` 分支。」

复现证据（原样跑我当时的写法）：

```
rc= 3
stderr= input/IO: missing history: ['_exp1400/P1NEW/eval_000.json', ...]
```

⇒ 用例 4/5 当时**是因为空临时目录先撞「缺历史」**才拿到 3，`FILE_SHA` 闸一次都没执行。
撤回「唯一」。原 test_codes 已覆盖原件污染，4/5 的问题是此前未证明哈希闸。

修正（`_verify_harden_0210.py`）：

| 用例 | 改法 | 断言 |
|---|---|---|
| 4 | 打桩 `exclusions = lambda _runs: {}` 隔离缺件分支 | `frozen file changed; quarantine` 必须出现，`missing history` 必须不出现 |
| 5 | 同上，改为篡改内容 | 同上 |
| 5b | 保留，哈希闸放行 + 排除集命中 | `STOP: retire and preregister` 与 `frozen_overlap` 必须出现 |

独立回执 **34 项全 PASS / fails=0**。02:40 查源码发现该版用例 5 仅断言正向文案。现将排除 missing history 合入同一断言，仍为 34 项，补后待复跑。

codex 同时新增 `test_quarantine_reasons`（打桩两次分别核两条分支），合并测试 **`Ran 11 tests … OK`**。

## 10. codex 02:32 裁决要点（原文见 `_codex_1215_0210_result.md` 末节）

- **接受 `e7b73444` 独立回执，维持原冻结件与基线**；生产 ps1 仍未实跑。
- 池口径勘误：两池**可解析**、各 236/36 条、**无 seed 字段**，不属历史评估题集、不进题号排除集；
  但「无 seed 不能证明样本隔离」——唤醒条件 3 因此拆成两条：**题号零交集**与**用池可追溯（deck/deck_cards 构造、筛选、重复、采样权重）**。
- 复核 `239790827` 仅出现一次（root=0 / panel=0 / eval_seed=121507 首位），与 `FILE_SHA` 匹配。
