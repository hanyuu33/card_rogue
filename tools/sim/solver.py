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


def _f(x, default=0.0):
    try:
        return float(x)
    except (TypeError, ValueError):
        return default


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


class HeuristicSolver(Solver):
    """`run_env._pick_battle_action` 的 Python 原样移植（R1033）。

    为什么要有它：整局训练一直用 `--battle auto`，而 `auto` 就是这条启发式
    （斩杀优先 → 出牌 → 打最脆的 → 靠近 → 结束回合）。于是「模型值不值得上线」
    这个判断一直**缺一个同场、同卡组、同血量的基准**：
    实测（`run_stats` 12 局、同一 ckpt）启发式精英 6/8 胜，而 `ppo_v11` 只有 5/12
    —— 模型还不如六行 if。没有这条线，就只能拿「0% 通关」瞎猜该练什么。

    它不参与训练，只做**标尺**：任何新权重先用同一套 `--decks` / `--hp` 跟它比。
    """

    name = "heuristic"

    def act(self, obs):
        acts = obs.get("actions") or []
        if not acts:
            return ["end", 0, 0]
        # 有待选（发现/抉择）时唯一合法动作就是那个 pick —— 与 GDScript 同口径
        if str(acts[0][0]) == "pick":
            return acts[0]
        board = {}
        for u in (obs.get("board") or []):
            board[(int(u.get("r", 0)), int(u.get("c", 0)))] = u
        attacks, plays, moves = [], [], []
        for a in acts:
            k = str(a[0])
            if k == "attack":
                attacks.append(a)
            elif k in ("play", "spell", "effect"):
                plays.append(a)
            elif k == "move":
                moves.append(a)
        # ① 免费且立即见效：能斩杀就先斩杀
        for a in attacks:
            me = board.get((int(a[1]) // 3, int(a[1]) % 3))
            tgt = board.get((int(a[2]) // 3, int(a[2]) % 3))
            if me is None or tgt is None:
                continue
            if int(me.get("pow", 0)) >= int(tgt.get("hp", 0)):
                return a
        # ② 出牌（建场面 / 抽牌 / 上增益）
        if plays:
            return plays[0]
        # ③ 攻击：打最容易被清掉的那只
        if attacks:
            best, best_hp = attacks[0], 1 << 30
            for a in attacks:
                tgt = board.get((int(a[2]) // 3, int(a[2]) % 3))
                if tgt is None:
                    continue
                if int(tgt.get("hp", 0)) < best_hp:
                    best_hp = int(tgt.get("hp", 0))
                    best = a
            return best
        # ④ 没得打就靠近（近战才需要），否则结束回合
        if moves:
            return moves[0]
        return ["end", 0, 0]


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
        self.model = model if model is not None else None
        if ckpt is not None:
            state = torch.load(os.path.expanduser(ckpt), map_location="cpu",
                               weights_only=False)
            if self.model is None:
                # R1021：按 ckpt 里记的 arch/hidden 重建，别拿默认结构硬套
                self.model = Policy(int(state.get("hidden", 256)),
                                    str(state.get("arch", "v1")))
            sd = dict(state["model"])
            # SIM_OBS_LEVEL=1：观测扩维后老 checkpoint 的第一层窄一列。
            # 追加列补零（新关卡信息从「不知道」起步），其余原样加载；不丢弃任何旧权重。
            first = self.model.body[0]
            w = sd.get("body.0.weight")
            if w is not None and w.shape[1] < first.weight.shape[1]:
                pad = first.weight.shape[1] - w.shape[1]
                sd["body.0.weight"] = torch.cat(
                    [w, torch.zeros(w.shape[0], pad, device=w.device)], dim=1)
            self.model.load_state_dict(sd)
            self.iter = int(state.get("iter", -1))
        else:
            if self.model is None:
                self.model = Policy()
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


class GreedySolver(Solver):
    """内置战斗贪心的 Python 复刻（与 `run_env._pick_battle_action` 逐条同口径）。

    优先级：待选 > 能斩杀的攻击 > 出牌 > 打最脆的目标 > 靠近 > 结束回合。

    存在意义有两个：
      ① **它是当前真正的基线**。整局环境 `battle="auto"` 走的就是这套，
         实测普通战掉血只有 15%，比我们练了几百轮的 PPO（20~30%）还好 ——
         所以在说「策略变强了」之前，必须先跟它比，而不是跟随机比。
      ② 它是**行为克隆的老师**（`battle_bc.py`）：1119 维动作空间里 PPO 的
         样本效率极差，先从「会打的规则」起步，再让 PPO 超过它。
    """

    name = "greedy"

    def __init__(self):
        self.invalid = 0

    def act(self, obs):
        acts = obs.get("actions") or []
        if not acts:
            return ["end", 0, 0]
        if str(acts[0][0]) == "pick":
            return acts[0]
        board = {}
        for b in obs.get("board") or []:
            board[(int(_f(b.get("r"))), int(_f(b.get("c"))))] = b
        attacks, plays, moves = [], [], []
        for a in acts:
            k = str(a[0])
            if k == "attack":
                attacks.append(a)
            elif k in ("play", "spell", "effect"):
                plays.append(a)
            elif k == "move":
                moves.append(a)
        lethal = self._lethal(attacks, board)
        if lethal is not None:
            return lethal
        if plays:
            return plays[0]
        if attacks:
            return self._weakest(attacks, board)
        if moves and self._has_idle_unit(obs, board):
            return moves[0]
        return ["end", 0, 0]

    @staticmethod
    def _has_idle_unit(obs, board):
        """还有「本回合没动过」的自方单位吗？

        ⚠️ 为什么必须判：原来 `moves` 非空就动一步 → 一个只会来回挪的单位组合
        会**永远不结束回合**（实测「寒冰防线」卡在 400 步、`result` 为空，
        评估里被当成失败）。真游戏有回合上限，模拟器没有 —— 所以兜底要写在这里：
        没有能动的单位就结束回合，让敌人动、让回合数往前走。
        """
        for b in board.values():
            if b.get("own") != 1:
                continue
            if int(_f(b.get("moved"))) == 0 and _f(b.get("spd")) > 0:
                return True
        return False

    @staticmethod
    def _cell(code):
        return (int(code) // 3, int(code) % 3)

    def _lethal(self, attacks, board):
        for a in attacks:
            u = board.get(self._cell(a[2]))
            me = board.get(self._cell(a[1]))
            if u is None or me is None:
                continue
            if _f(me.get("pow")) >= _f(u.get("hp")):
                return a
        return None

    def _weakest(self, attacks, board):
        best, best_hp = attacks[0], 1 << 30
        for a in attacks:
            u = board.get(self._cell(a[2]))
            if u is None:
                continue
            if _f(u.get("hp")) < best_hp:
                best_hp, best = _f(u.get("hp")), a
        return best


def load_solver(spec=None, device="cpu", greedy=True):
    """`spec` 形如 "policy:runs/ppo_c/best.pt" / "index" / "greedy" / None（默认 index）。"""
    if not spec or spec == "index":
        return IndexSolver()
    if spec == "greedy":
        return GreedySolver()
    if spec == "heuristic":
        return HeuristicSolver()
    if spec.startswith("policy:"):
        return PolicySolver(ckpt=spec.split(":", 1)[1], device=device, greedy=greedy)
    raise ValueError("看不懂的求解器：%s" % spec)


if __name__ == "__main__":
    print("可用 torch:", _HAS_TORCH)
    print("求解器可用：index / policy:<ckpt>")
