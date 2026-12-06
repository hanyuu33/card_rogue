# -*- coding: utf-8 -*-
"""训练用环境客户端 —— 与 tools/sim/env_server.gd（Godot headless）通过 TCP 通话。

    from env_client import EnvClient
    env = EnvClient()                       # 默认 127.0.0.1:8791
    obs = env.reset(level="爆炎鸭阵", seed=1, hp=70)
    while not obs["done"]:
        obs = env.step(obs["actions"][0])    # 动作就是 obs["actions"] 里的三元组

设计取舍：
  * 动作直接取自 `obs["actions"]`（服务端用引擎自己的判据枚举），
    Python 侧**不需要**自己判合法性 —— 少一处会跟真游戏分叉的地方。
  * 回合切换（我方 end → 敌方 AI 全走完）在一次 `step` 内完成，
    所以一个 step 的耗时不是常数，包含敌方整回合。
"""

import json
import socket
import time


class EnvClient:
    def __init__(self, host="127.0.0.1", port=8791, timeout=30.0):
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.sock.settimeout(timeout)
        # 小包会被 Nagle 攒着发，一次往返能拖到几毫秒 —— 必须关掉
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.f = self.sock.makefile("rwb")

    # ------------------------------------------------------------ 底层
    def _rpc(self, req):
        self.f.write((json.dumps(req, ensure_ascii=False) + "\n").encode("utf-8"))
        self.f.flush()
        line = self.f.readline()
        if not line:
            raise ConnectionError("环境进程已断开")
        return json.loads(line.decode("utf-8"))

    # ------------------------------------------------------------ 接口
    def levels(self):
        return self._rpc({"cmd": "levels"})["levels"]

    def reset(self, level="爆炎鸭阵", seed=1, hp=70, deck_ids=None,
              max_hp=None, relics=None, difficulty=None, deck_cards=None):
        """开一场。前三项是最小集合；后几项是 R1011/R1015 的保真参数：

        * `max_hp`：整局里「上限」独立于「当前血」（常见 53/115），不给就退化成
          「上限 = 当前血」，所有按上限百分比回血的道具都会变弱。
        * `relics`：遗物 id 列表（`RunState.active_relics()` 的口径）。
        * `difficulty`：敌方缩放用。
        * `deck_cards`：**卡实例**列表（`CardData.to_dict()` 的形状）。优先于
          `deck_ids`：id 会把商店附魔（-1 费 / +8 攻 / +2 力+10 血）与本局成长丢掉，
          重建出来的卡组比真游戏更弱（实测 97% → 62~75%）。
        """
        req = {"cmd": "reset", "level": level, "seed": seed, "hp": hp}
        if deck_cards:
            req["deck_cards"] = list(deck_cards)
        elif deck_ids is not None:
            req["deck_ids"] = list(deck_ids)
        if max_hp:
            req["max_hp"] = int(max_hp)
        if relics is not None:
            req["relics"] = [int(x) for x in relics]
        if difficulty is not None:
            req["difficulty"] = int(difficulty)
        r = self._rpc(req)
        if not r.get("ok"):
            raise RuntimeError(r.get("err"))
        obs = r["obs"]
        obs["done"] = r.get("done", False)
        return obs

    def step(self, action):
        r = self._rpc({"cmd": "step", "a": list(action)})
        if not r.get("ok"):
            raise RuntimeError(r.get("err"))
        obs = r["obs"]
        obs["reward"] = r["reward"]
        obs["done"] = r["done"]
        obs["exec"] = r.get("exec", True)
        return obs

    # ------------------------------------------------------- 选卡（R1002）
    @staticmethod
    def pending(obs):
        """当前待选名（无则空串）。见 env_server.gd 的 PK_NAMES。"""
        return obs.get("pending", "") or ""

    @staticmethod
    def picks(obs):
        """待选时的全部合法 pick 动作；无待选返回 []。"""
        return [a for a in obs.get("actions", []) if a and a[0] == "pick"]

    @staticmethod
    def pick_labels(obs):
        """[(候选下标, 可读标签)] —— 调试 / 可视化用。"""
        return [(o["i"], o["label"]) for o in obs.get("pending_opts", [])]

    def obs(self):
        r = self._rpc({"cmd": "obs"})
        o = r["obs"]
        o["done"] = r["done"]
        return o

    def probe(self, kind):
        """仅调试：把局面摆成某个待选需要的形状（见 env_server.gd 的 _do_probe）。
        ⚠️ 不许在训练路径里用 —— 它直接改 state，不经过结算。"""
        r = self._rpc({"cmd": "probe", "kind": kind})
        if not r.get("ok"):
            raise RuntimeError(r.get("err"))
        o = r["obs"]
        o["done"] = False
        return o

    def close(self):
        """只断开连接 —— **不发 quit**，服务进程要长活（训练时它会跑几小时）。"""
        try:
            self.f.close()
            self.sock.close()
        except Exception:
            pass

    def shutdown(self):
        """真正让服务进程退出（收工用）。"""
        try:
            self._rpc({"cmd": "quit"})
        except Exception:
            pass
        self.close()


# ---------------------------------------------------------------- 自检
if __name__ == "__main__":
    env = EnvClient()
    lv = env.levels()
    print("关卡 %d 个，示例：%s" % (len(lv), lv[:3]))

    o = env.reset(level="爆炎鸭阵", seed=777001, hp=70)
    print("\n[reset] 回合 %s 我方 %s/%s 敌方 %s 能量 %s" % (
        o["turn"], o["hp"], o["max_hp"], o["hp_opp"], o["energy"]))
    print("  手牌:", [(h["name"], h["cost"], h["payable"]) for h in o["hand"]])
    print("  场上:", [(b["name"], (b["r"], b["c"]), b["pow"], b["hp"], b["own"]) for b in o["board"]])
    print("  合法动作 %d 个，前 8：" % len(o["actions"]), o["actions"][:8])

    # 随机走完一场，统计
    import random
    random.seed(0)
    steps, dmg, wins = 0, 0, 0
    t0 = time.perf_counter()
    while not o["done"] and steps < 400:
        o = env.step(random.choice(o["actions"]))
        steps += 1
    dt = time.perf_counter() - t0
    print("\n[一场] %d 步 %.3fs → %.0f 步/秒 │ 结果 %s" % (steps, dt, steps / max(dt, 1e-9), o.get("reason") or o.get("result")))

    # 延迟测量：连续 obs（不含敌方 AI）
    n = 300
    t0 = time.perf_counter()
    for _ in range(n):
        env.obs()
    dt = time.perf_counter() - t0
    print("[延迟] obs（含动作枚举）往返 %.3f ms/次" % (dt * 1000 / n))

    # 重复整场，量「一整套训练步」的真实吞吐
    runs, steps_all = 12, 0
    t0 = time.perf_counter()
    for k in range(runs):
        o = env.reset(level="爆炎鸭阵", seed=4000 + k, hp=70)
        while not o["done"] and steps_all < 4000:
            o = env.step(random.choice(o["actions"]))
            steps_all += 1
    dt = time.perf_counter() - t0
    print("[吞吐] %d 场 %d 步 %.3fs → %.0f 步/秒 │ %.1f 场/秒" % (
        runs, steps_all, dt, steps_all / dt, runs / dt))

    env.close()
