"""R1005：局外（整局）环境的 Python 客户端。

与 `env_client.py`（单场）同一个风格：一个类、同步阻塞、行分隔 JSON。
区别是这里的动作是**选项下标**（`obs["opts"][i]`），因为局外每个决策点的
候选数量是变化的（地图可达邻居 / 商店货架 / 事件按钮 / 奖励候选）——
这正是「每个选项算选择概率」需要的那种形态。

用法：
    from run_env_client import RunEnvClient
    e = RunEnvClient()
    o = e.reset(difficulty=13, seed=1234)
    while not o["done"]:
        o = e.step(0)          # 随便挑一个合法选项
    print(o["result"], o["reward"])
    e.close()
"""

import json
import socket
import time


class RunEnvClient:
    def __init__(self, host="127.0.0.1", port=8792, timeout=180.0):
        self.host = host
        self.port = port
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.sock.settimeout(timeout)
        self.buf = b""

    # ---------------------------------------------------------------- 底层
    def _rpc(self, obj):
        self.sock.sendall((json.dumps(obj) + "\n").encode("utf-8"))
        while b"\n" not in self.buf:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise RuntimeError("环境连接断开")
            self.buf += chunk
        line, self.buf = self.buf.split(b"\n", 1)
        return json.loads(line.decode("utf-8"))

    @staticmethod
    def _unpack(r):
        if not r.get("ok"):
            raise RuntimeError(r.get("err"))
        o = r["obs"]
        o["reward"] = r.get("reward", 0.0)
        o["done"] = r.get("done", False)
        return o

    # ---------------------------------------------------------------- 接口
    def reset(self, difficulty=0, seed=0, cls="", battle="auto", hp0=0,
              starter_cards=0, starter_events=0, starter_fatigue=0, l2_course=False, l2_course_keys=0):
        """battle="auto" 由环境内置贪心打完；"ext" 停下等 `bstep` 逐动作推进。

        `hp0` **仅采集用**（`collect_decks.py`）：强行改写起点血量，
        让还没练起来的策略也能走到精英 / Boss，把那里的卡组采下来。
        训练与评测永远不给它。

        `starter_cards` / `starter_events` / `starter_fatigue`（店长 12-10）：
        一层开局起步包 —— 初始卡组不再裸奔。前者抓 N 张真实奖励卡（卡组变厚），
        中者是等价事件收益（不污染卡组），后者额外塞疲惫卡（厚卡组形态）。
        """
        req = {"cmd": "reset", "difficulty": difficulty, "seed": seed,
               "cls": cls, "battle": battle}
        if hp0:
            req["hp0"] = int(hp0)
        if starter_cards:
            req["starter_cards"] = int(starter_cards)
        if starter_events:
            req["starter_events"] = int(starter_events)
        if starter_fatigue:
            req["starter_fatigue"] = int(starter_fatigue)
        if l2_course:
            req["l2_course"] = True
        if l2_course_keys:
            req["l2_course_keys"] = int(l2_course_keys)
        return self._unpack(self._rpc(req))

    def step(self, idx):
        return self._unpack(self._rpc({"cmd": "step", "a": int(idx)}))

    def bstep(self, action):
        """战斗内一步：action = ["play", 0, 7] 这类三元组（与单场环境逐字相同）。"""
        return self._unpack(self._rpc({"cmd": "bstep", "a": list(action)}))

    def obs(self):
        return self._unpack(self._rpc({"cmd": "obs"}))

    def levels(self):
        return self._rpc({"cmd": "levels"})["levels"]

    def deck(self):
        """卡组**实例**逐张字典（含商店附魔 / 本局成长），见 `run_env._deck_dump()`。"""
        r = self._rpc({"cmd": "deck"})
        if not r.get("ok"):
            raise RuntimeError(r.get("err"))
        return r.get("cards") or []

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


def wait_port(port=8792, timeout=40.0):
    """等服务端口就绪（Godot 启动 + 读卡表约 1~3 秒）。"""
    t0 = time.time()
    while time.time() - t0 < timeout:
        try:
            s = socket.create_connection(("127.0.0.1", port), timeout=1)
            s.close()
            return time.time() - t0
        except OSError:
            time.sleep(0.1)
    raise RuntimeError("局外环境没起来（端口 %d）" % port)


if __name__ == "__main__":
    e = RunEnvClient()
    o = e.reset(difficulty=0, seed=20261206)
    print("开局 scene=%s 选项=%d" % (o["scene"], len(o["opts"])))
    for x in o["opts"]:
        print("   ", x["i"], x["label"])
    e.close()
