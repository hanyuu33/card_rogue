# 环境回归：`torch` 缺失（2026-12-14 23:00 档取证）

一句话：**本机 Python 侧的 `torch` 已不存在**，任何训练 / 真刀（`_probe_flags_1600.py`）都起不来；
按时间线推定由 **WorkBuddy 客户端 5.12.3→5.13.1 自升级（≈22:02）删除旧版内置 Python 及其 site-packages** 造成。
与训练代码、卡池、游戏源码、权重均无关。

## 1. 触发

`_q28_probe_only.py --seed 4 --attempt attempt_01`（零训练补 seed 4 真刀）实测：

```
[12-14 23:02:06] 只补真刀 seed=4 pid=9912 attempt=attempt_01（训练已在 21:36–22:01 完成 rc=0，不重训）
[12-14 23:02:06] seed=4 真刀 rc=1 用时 0s
File "...\_probe_flags_1600.py", line 21, in <module>
    import torch
ModuleNotFoundError: No module named 'torch'
```

dry-run 阶段是 PASS 的（`curve: 26 点 OK / 快照 25 份 OK`、`ports: FREE`），说明**训练产物完好**、缺的只是运行时依赖。

## 2. 逐项核查

| 检查项 | 命令/位置 | 结果 |
|---|---|---|
| 任务规定解释器 | `binaries/python/versions/3.13.12/python.exe -c "import torch"` | `ModuleNotFoundError` |
| 该解释器 site-packages | `…/3.13.12/Lib/site-packages` | 仅 `README.txt`、`pip`、`pip-26.1.2.dist-info` |
| PATH 上的 `python` | `Get-Command python -All` → `…/WorkBuddy/versions/5.13.1/resources/vendor/python`（3.13.14） | 同样无 torch；site-packages 仅 pip |
| 备选 env | `binaries/python/envs/default/Scripts/python.exe` | 同样无 torch |
| 全盘搜索 | `Get-ChildItem <用户目录>, E:\ -Directory -Filter torch -Recurse -Depth 6` | **0 命中**（COUNT=0） |
| 版本目录 | `Programs/WorkBuddy/versions/` | 只剩 `5.13.1`；`5.12.3` 已删；`5.13.1/…/python.exe` mtime `12-14 13:03` |
| 客户端日志切换 | `~/.workbuddy/logs/2026-12-14/` | `5.12.3__*.log` 末次 `22:02`，`5.13.1__*.log` 记到 `23:00` |
| pip 缓存 | `~/AppData/Local/pip/cache` 2.9 GB | 无 `torch*.whl` 直文件（http-v2 blob 形态，不能直接离线装） |
| 硬件/驱动 | `nvidia-smi` | RTX 5070 / driver 610.88 / 12227 MiB |
| 源可达性 | `pip index versions torch --index-url …/whl/cu128` | 列出 `2.11.0/2.10.0/2.9.1/2.9.0/2.8.0/…+cu128` |

## 3. 历史版本证据

仓库文档（`tools/sim` 内）多处记录在用组合为 **`torch 2.9.1+cu128`，`torch.cuda.is_available()=True`**。
训练链第三方依赖实测只有两项：`torch`、`numpy`（`combo_train.py` / `_probe_flags_1600.py` / `train_ppo.py` 均 `import numpy as np`）。

## 4. 推定根因与可证伪条件

- **根因（置信度高）**：torch 原先安装在客户端内置 Python 的 site-packages；22:02 客户端自升级把 5.12.3 整个版本目录删掉，依赖随之消失。旁证：同一分钟并行夜间队列（`_revelator_k35_r008_seed200.log`，iter 40/200 后无输出）与本任务 seed 4 真刀一起停摆，且**两者都停在同一时刻**——若是训练代码问题，不会跨两条独立配方同时发生。
- **可证伪**：若在 5.13.1 内置（或任务规定的 3.13.12）解释器里装好 torch 后仍出现 import 失败 / 版本不符 / `cuda.is_available()=False`，则根因另有其处（例如原 torch 装在已被移除的第三方解释器）。

## 5. 复原动作（默认动作，是否采纳交 codex）

```
<任务规定解释器> -m pip install --no-cache-dir torch==2.9.1 --index-url https://download.pytorch.org/whl/cu128
```

- 目标解释器：任务规定路径（`binaries/python/versions/3.13.12/python.exe`，稳定目录，不受客户端升级牵连；`_q28_step.py` 的 `PY = sys.executable` 会跟着它走）。
- 日志：`runs/_env_repair_torch_2300.log`（主代理发起，**23:07 以 `IncompleteRead(1736445 bytes read)` / `PIP_RC=2` 失败**）。
- 同一目标目录内另有一份 `runs/_repip_torch_2300.log`（23:06 记 `Successfully installed … torch-2.9.1+cu128 numpy-2.5.5 …`），**不是主代理发起**：时间落在 codex exec 窗口内，归属未证实，按现状如实登记，不据它推断安装者。
- 最终以「安装后主代理独立验收」为准，不看谁装的。

### 5.1 复原验收（主代理实跑，2026-12-14 23:10）

| 断言 | 实测 |
|---|---|
| 解释器 | `…/python/versions/3.13.12/python.exe`（`sys.version_info[:3] == (3,13,12)`） |
| torch | `2.9.1+cu128`，`torch.__file__` 落在该解释器 `Lib/site-packages/torch/__init__.py` |
| numpy | `2.5.5` |
| CUDA | `torch.cuda.is_available() = True`；`t.version.cuda = 12.8` |
| 设备 | `NVIDIA GeForce RTX 5070`（驱动 610.88） |
| 实算 | `from_numpy(ones(4,4)).cuda() @ self == 4` 全真，`synchronize()` 正常 |

### 5.2 功能等价（比「装上了」更强的证据）

复原后**重放**一档已知结果：`s3/attempt_02/snap_250` 按同协议 40 局（`--seed0 173003`、hp-ratio 0.15、`_iv_d7_lean`）：

| 项 | 旧（中断前） | 重放（复原后） |
|---|---|---|
| 胜局 | 32/40（80.0%） | 32/40（80.0%） |
| 掉血均值 | 22.0 | 22.0 |
| 步数均值 | 170.6 | 170.6 |
| 逐局位图 | — | **40/40 逐位相同**（`flags_equal True`） |

⇒ 环境回到「与中断前功能等价」，且同权重同种子跨进程逐位确定（两次「静默消失」不是随机性）。
旁档 `runs/_env_check_2300/s3_snap250_side.jsonl` 同时证明 reset seed 序列 = `173003+k*104729`（k=0..39）。

## 6. 影响面（不止本档）

- 本档：seed 4 真刀已可用隔离副本补测（结果见 `_q28_seed4_result.md`，1/3 复现、假说关闭）。
- 跨 automation：夜间队列 / 复现实验 / `combo_train.py`、`joint_ppo.py`、`train_ppo.py` 全部依赖本解释器的 torch；**未显式指定本解释器**的调用（例如走客户端内置 Python 的）不能据此宣布恢复。
- 不受影响：只读分析脚本（纯 Python/JSON 统计）、日报库存核验、git 操作。

## 7. 本轮未做的事（红线）

未改 `cards.json` / 游戏 `*.gd` / strict-keys / 主判定 / 现役权重 / 历史 runs；未训练；未 push；未动其它 automation；未碰店长既有 754 项未提交改动。唯一的环境动作是「同版本回装 torch + 依赖」，并在安装后做了独立验收。
