# 隔离树守卫 v2 说明（R1420 Q4 固化）

## 0 为什么要有它

2026-12-14 首轮 R1400 两臂跑在**缺依赖**的隔离树上：`--l2-course` 的实现 `_setup_l2_course()`
是工作区未提交的 124 行改动，而树由 `git archive HEAD` 生成 → 开关在树里是 no-op，
训练落在层一默认卡组（首轮 `eval_016` 仅 5/96 进二层），整批两臂作废、白跑约 6 分钟 ×2。

**这类缺陷静态检查抓不到**：config 里 `l2_course: true` 照样为真，日志也不报错。
只有「跑起来看层级」才暴露。所以守卫必须带动态断言。

## 1 七段闸门（`_iso_tree_guard.py`）

| 子命令 | 时机 | 断言 |
|---|---|---|
| `tree` | 建树后 | 工作区与树逐文件 SHA-256 一致（`_` 前缀分析脚本不计；`joint_ppo.py` 需显式 `--allow-differ`）；`--require-l2-course` 时树里 `_setup_l2_course` 出现 ≥2 次 |
| `patch` | 打补丁后 | 树文件 sha + 必需符号 + 差异行数上限 + **差异指纹** `changed_sha`（对整段差异排序后取 SHA-256） |
| `prelaunch` | 起跑前 | `seed`/`eval_seed`/`battle_step_budget`/`episodes`/`games` 精确匹配；`freeze_macro`/`l2_course`/`strict_keys` 为真；`workers` 上限；三个权重 sha；`macro_000.pt` sha |
| `eval0` | 首评后 | `eval_000` 96 局、seed 精确连续、**每局 `layer>=2` 且 `max_hp>=71`**（二层课程指纹） |
| `train1` | 首训后 | `train_001` 24 局、seed 唯一、`layer>=2`、`battle_steps==budget` |
| `iters` | 训练中/后 | 每轮局数与预算；全部训练 seed ⊂ 预注册清单且无重复 |
| `final` | 终评后 | `eval_016` 无缺局/重复/越界；训练与评估 seed 交集为 0 |

任一失败 → 打印 `GUARD_FAIL <段> n=<条数>` 并以 **1** 退出，供启动器 `set -e` 阻断后续臂。

## 2 二层课程的「起始层证据」

`layer` 字段是**结束层**，层一起始也可能靠打通一层爬到 2，所以不能只看 `layer>=2`。
实测对比（同为 96 局首评）：

| 环境 | `max_hp` 分布 | `layer` 分布 |
|---|---|---|
| 层一起始（作废臂） | 56×67、66×14、61×9、71×5、51×1 | 1×92、2×4 |
| 二层起始（正式臂） | **71×71**、77×18、76×5、78×1、83×1 | **2×96** |

`_setup_l2_course()` 把 `max_hp` 固定为 71、血量拉满，之后只可能被拾取抬高，不会低于 71。
因此 **`layer>=2` 且 `max_hp>=71`** 是可靠的课程生效指纹，已写成 `eval0` / `train1` 的硬断言。

## 3 正反例自测（已跑）

| 场景 | 命令 | 结果 |
|---|---|---|
| 正式六臂 P1NEW 全段 | `tree` → `patch` → `prelaunch` → `eval0` → `train1` → `iters` → `final` | **全 GUARD_OK**，`same=199 differ=0 missing=0` |
| 补丁指纹 | `patch --expect-changed-sha d1706bf4dbae07fa…`（10 行差异，上限 12） | **GUARD_OK** |
| 反例：作废臂 | `prelaunch` 于 `_invalid_nol2_P1NEW` | **GUARD_OK**（config 里 `l2_course=True` 骗过静态检查——正是缺陷所在） |
| 反例：作废臂 | `eval0` 于同一臂 | **GUARD_FAIL**：`layer>=2 fails=92`、`max_hp>=71 fails=91` |
| 反例：作废臂 | `train1` 于同一臂 | **GUARD_FAIL**：`layer>=2 fails=22` |
| 反例：树被换成 HEAD 版 | `tree` 于临时替换后的树 | **GUARD_FAIL**：`DIFFER run_env.gd` + `_setup_l2_course count=0` |

## 4 已记录的指纹（R1400 这一批）

| 对象 | 值 |
|---|---|
| 隔离树 `joint_ppo.py` | `5013095b08e7dcb4…` |
| 补丁差异指纹 `changed_sha` | `d1706bf4dbae07fab7675b5fad294a2d3df065462749eba58dac5a2abbb1001d`（10 行，上限 12） |
| `macro_000.pt`（初始局外权重） | `8631dae56f307a65…` |
| macro / battle / intel 权重 | `622a7a54…` / `505fd844…` / `2dbabbbe…` |

## 5 启动器接入

`_run_exp1400.sh` 已加闸门：起跑前 `prelaunch`，每臂结束后 `eval0`/`train1`/`iters`/`final`，
任一段失败即 `exit 1` 并保留日志。**下次训练必须走带闸门的启动器**，不允许裸跑。
