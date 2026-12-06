# -*- coding: utf-8 -*-
"""战斗求解器（R1006）—— 把「这场怎么打」封装成一个可替换的黑盒。

为什么要有这一层：整局环境一旦能停下等外部策略（`battle="ext"`），
战斗就变成局外策略的**子策略**。子策略可以是：
  * 已训练的 PPO 网络（主力，`train_ppo.py` 产出的 .pt）
  * 内置贪心（`IndexSolver`，只为「不加载权重也能测链路」）
  * 以后的 Gumbel MCTS（只要同样实现 `act(obs) -> action`）

接口只有一个方法：
    act(obs) -> ["play", 0, 7]   # 与 battle_driver.step 的入参逐字相同

⚠️ 求解器**不做任何合法性兜底以外的事**：动作必须来自 `obs["actions"]`。
   如果网络给出的下标在掩码外（模型/编码版本不匹配时会这样），宁可退回
   第一个合法动作并计数 —— 静默发非法动作会让整局轨迹和真游戏分叉。
"""

import os

import numpy as np

from encode import ActionMap, encode_state

NEG = -1e9      # 掩码填充值（与 train_ppo 同值，避免两边 softmax 行为不一致）

try:
    import torch

    _HAS_TORCH = True
except ImportError:      # 允许在没有 torch 的机器上跑启发式
    _HAS_TORCH = False


class Solver:
    """基类：只定义接口。"""

    name = "solver"

    def act(self, obs):
        raise NotImplementedError

    def reset(self):
        """一局开始时调用（有状态的求解器可以清缓存）。"""


class IndexSolver(Solver):
    """取第一个合法动作 —— 等价于 env_server 里的 greedy，用来测链路而不是测强度。"""

    name = "index"

    def __init__(self):
        self.invalid = 0

    def act(self, obs):
        acts = obs.get("actions") or []
        return acts[0] if acts else ["end", 0, 0]


class PolicySolver(Solver):
    """加载 train_ppo.py 的权重，走 encode + masked softmax。"""

    name = "policy"

    def __init__(self, ckpt=None, device="cpu", greedy=False, model=None,
                 temperature=1.0):
        if not _HAS_TORCH:
            raise RuntimeError("PolicySolver 需要 torch；这台机器上没装")
        from train_ppo import Policy      # 延迟导入：避免纯链路测试时也拉 torch

        self.device = torch.device(device)
        self.greedy = greedy
        self.temp = float(temperature)
        self.model = model if model is not None else Policy()
        if ckpt is not None:
            state = torch.load(os.path.expanduser(ckpt), map_location="cpu",
                               weights_only=False)
            self.model.load_state_dict(state["model"])
            self.iter = int(state.get("iter", -1))
        else:
            self.iter = -1
        self.model.to(self.device).eval()
        self.invalid = 0

    def act(self, obs):
        s = encode_state(obs)
        am = ActionMap(obs)
        idx = self._pick(s, am.mask)
        a = am.action_of(idx)
        if a is None:
            # 掩码外 / 空掩码：退回第一个合法动作并计数（绝不发非法动作）
            self.invalid += 1
            acts = obs.get("actions") or []
            return acts[0] if acts else ["end", 0, 0]
        return a

    def _pick(self, s, mask):
        import torch
        x = torch.from_numpy(s).to(self.device).unsqueeze(0)
        with torch.no_grad():
            logits, _ = self.model(x)
        logits = logits[0]
        m = torch.from_numpy(mask).to(self.device)
        logits = logits.masked_fill(~m, NEG)
        if self.greedy:
            return int(torch.argmax(logits))
        if self.temp != 1.0:
            logits = logits / self.temp
        probs = torch.softmax(logits, dim=-1)
        return int(torch.multinomial(probs, 1))

    def value(self, obs):
        """当前局面的价值（离线诊断用：和实际胜负对照，看价值头准不准）。"""
        import torch
        s = encode_state(obs)
        with torch.no_grad():
            _, v = self.model(torch.from_numpy(s).to(self.device).unsqueeze(0))
        return float(v.item())


def load_solver(spec=None, device="cpu", greedy=True):
    """`spec` 形如 "policy:runs/ppo_c/best.pt" / "index" / None（默认 index）。"""
    if not spec or spec == "index":
        return IndexSolver()
    if spec.startswith("policy:"):
        return PolicySolver(ckpt=spec.split(":", 1)[1], device=device, greedy=greedy)
    raise ValueError("看不懂的求解器：%s" % spec)


if __name__ == "__main__":
    print("可用 torch:", _HAS_TORCH)
    print("求解器可用：index / policy:<ckpt>")
