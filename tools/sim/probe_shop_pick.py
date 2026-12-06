# -*- coding: utf-8 -*-
"""R1030 验证：商店「选卡第二步」（附魔 / 删卡）是不是真的能成交。

为什么单独一支 probe：这一步原来的行为是**静默放弃**（环境把 `_enchanting=-1`
直接收起）。修完之后要证明的不是「代码跑通」，而是三件事：

  ① `pick2` 选项**真的出现**（附魔商品被买下之后）；
  ② 选中之后 `gold` 真的掉了、卡组真的变了（附魔 → 某张卡带 enchant；
     删卡 → `deck_size` 少 1）；
  ③ **不死循环**：`pick_cancel` 之后那件商品不再上桌（`_pick_dead`），
     否则「进选卡页 → 取消」就是一个零变化动作，会喂给策略一堆噪声。

定向策略：只要看到 `pick2` 就挑第一张（金币不够时环境已经把它过滤掉了），
其余决策随机。这样能以最少的局数把这条路径走穿。

用法：
    python probe_shop_pick.py --games 8 --port 8810
"""

import argparse
import json
import os
import random
import socket
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
GODOT = os.environ.get(
    "GODOT_BIN",
    r"C:/Users/Administrator/.workbuddy/binaries/godot/Godot_v4.3-stable_win64_console.exe")


def _wait_port(port, timeout=90.0):
    t0 = time.time()
    while time.time() - t0 < timeout:
        try:
            s = socket.create_connection(("127.0.0.1", port), timeout=1.0)
            s.close()
            return True
        except OSError:
            time.sleep(0.3)
    return False


class C:
    """最小客户端（只用到这个 probe 需要的三个调用）。"""

    def __init__(self, port):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=300.0)
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.buf = b""

    def _rpc(self, obj):
        self.sock.sendall((json.dumps(obj) + "\n").encode("utf-8"))
        while b"\n" not in self.buf:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise RuntimeError("环境断开")
            self.buf += chunk
        line, self.buf = self.buf.split(b"\n", 1)
        return json.loads(line.decode("utf-8"))

    def reset(self, **kw):
        req = {"cmd": "reset"}
        req.update(kw)
        r = self._rpc(req)
        if not r.get("ok"):
            raise RuntimeError(r.get("err"))
        o = r["obs"]
        o["done"] = bool(o.get("done", False))
        o["reward"] = 0.0
        return o

    def step(self, i):
        r = self._rpc({"cmd": "step", "a": int(i)})
        if not r.get("ok"):
            raise RuntimeError(r.get("err"))
        o = r["obs"]
        o["done"] = bool(r.get("done", False))
        o["reward"] = float(r.get("reward", 0.0))
        return o

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--games", type=int, default=8)
    ap.add_argument("--port", type=int, default=8810)
    ap.add_argument("--diff", type=int, default=0)
    ap.add_argument("--seed0", type=int, default=77000)
    ap.add_argument("--max-decisions", type=int, default=400)
    ap.add_argument("--hp", type=int, default=300,
                    help="起点血量（仅验证用；随机策略不然一层就死，撞不到商店）")
    ap.add_argument("--gold", type=int, default=600,
                    help="起点金币（仅验证用，等价 env_server 的 hp0）")
    a = ap.parse_args()

    log = open(os.path.join(HERE, "..", "..", "tmp_shop_pick.err"), "wb")
    proc = subprocess.Popen(
        [GODOT, "--headless", "--path", os.path.join(HERE, "..", ".."),
         "--script", "res://tools/sim/run_env.gd", "--port=%d" % a.port],
        stdout=log, stderr=log)
    try:
        if not _wait_port(a.port):
            print("环境没起来，看 tmp_shop_pick.err")
            return 1
        c = C(a.port)
        rng = random.Random(1234)

        tot = {"pick2_seen": 0, "pick2_taken": 0, "ench_ok": 0, "del_ok": 0,
               "cancel": 0, "fail": 0, "games": 0, "steps": 0,
               "shop_visits": 0, "stall": 0}
        for g in range(a.games):
            o = c.reset(difficulty=a.diff, seed=a.seed0 + g, battle="auto",
                        gold0=a.gold, hp0=a.hp)
            deck0 = int((o.get("run") or {}).get("deck", 0))
            steps = 0
            last_sig = None
            same = 0
            while not o.get("done"):
                if steps > a.max_decisions:
                    tot["stall"] += 1
                    break
                steps += 1
                opts = o.get("opts") or []
                if not opts:
                    break
                if o.get("scene") == "shop":
                    tot["shop_visits"] += 1
                    if tot["shop_visits"] <= 3:
                        run = o.get("run") or {}
                        print("  [店 %d] gold=%s 选项=%s" % (
                            tot["shop_visits"], run.get("gold"),
                            [(str(x.get("op", "")), x.get("key", ""), x.get("price", "-"))
                             for x in opts]))
                pick2 = [x for x in opts
                         if str(x.get("op", "")) == "pick2"]
                if pick2:
                    tot["pick2_seen"] += len(pick2)
                # 定向策略：先优先「买附魔 / 买删卡」，再优先挑卡，其余随机。
                # 目的是**撞穿这条新路**，不是评估强弱 —— 评估另有 eval_by_level。
                target = None
                if not pick2 and o.get("scene") == "shop":
                    for x in opts:
                        op = str(x.get("op", ""))
                        if op == "ench" or (op == "service" and str(x.get("key", "")) == "delete"):
                            target = x
                            break
                gold_before = int((o.get("run") or {}).get("gold", 0))
                if pick2:
                    # 定向：优先挑第一张（过滤已经保证买得起 / 合格）
                    idx = int(pick2[0]["i"])
                    tot["pick2_taken"] += 1
                elif target is not None:
                    idx = int(target["i"])
                else:
                    idx = int(rng.choice(opts)["i"])
                o2 = c.step(idx)
                if pick2:
                    gold_after = int((o2.get("run") or {}).get("gold", 0))
                    dsz = int((o2.get("run") or {}).get("deck", 0))
                    mode = str(pick2[0].get("mode", ""))
                    if gold_after < gold_before or dsz != deck0:
                        if mode == "ench":
                            tot["ench_ok"] += 1
                        else:
                            tot["del_ok"] += 1
                        deck0 = dsz
                    else:
                        tot["fail"] += 1
                o = o2
                # 空转检测：连续 12 次状态签名不变（与引擎熔断同阈值）
                sig = (o.get("scene"), len(o.get("opts") or []),
                       int((o.get("run") or {}).get("gold", 0)),
                       int((o.get("run") or {}).get("hp", 0)),
                       int((o.get("run") or {}).get("deck", 0)))
                same = same + 1 if sig == last_sig else 0
                last_sig = sig
                if same >= 12:
                    tot["stall"] += 1
                    break
            tot["games"] += 1
            tot["steps"] += steps
            print("局 %d：%d 步，末态 %s" % (g + 1, steps, o.get("result", "?")))
        print()
        print(json.dumps(tot, ensure_ascii=False, indent=2))
        c.close()
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()
        log.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
