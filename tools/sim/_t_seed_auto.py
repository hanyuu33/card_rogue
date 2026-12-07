# -*- coding: utf-8 -*-
"""同一个会被卡死的种子，在 auto 模式下会不会也卡死。

为什么问这个：训练（`macro_ppo --battle auto`）用的就是 auto。如果 auto 也会卡，
那 8 个环境进程随时可能静默死掉一个；如果只有 ext 卡，训练侧就暂时安全。
"""

import os
import re
import subprocess
import sys

SIM = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(SIM))
GODOT = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe")

from run_env_client import RunEnvClient, wait_port

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8812
SEED = int(sys.argv[2]) if len(sys.argv) > 2 else 794391645


def pids_on_port(port):
    out = subprocess.run(["netstat", "-ano"], capture_output=True,
                         text=True, errors="ignore").stdout
    pat = re.compile(r":%d\s+\S+\s+LISTENING\s+(\d+)" % port)
    return [int(m.group(1)) for ln in out.splitlines() for m in [pat.search(ln)] if m]


for pid in pids_on_port(PORT):
    subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                   capture_output=True, text=True, errors="ignore")
lp = os.path.join(SIM, "runs", "_env%d.log" % PORT)
f = open(lp, "wb")
subprocess.Popen([GODOT, "--headless", "--path", ROOT,
                  "--script", "res://tools/sim/run_env.gd",
                  "--port=%d" % PORT, "--battle=auto"],
                 cwd=ROOT, stdout=f, stderr=f, creationflags=0x00000008)
wait_port(PORT, 60)
print("auto 环境 %d 就绪" % PORT, flush=True)

c = RunEnvClient(port=PORT, timeout=25)
try:
    o = c.reset(difficulty=0, seed=SEED, battle="auto")
    print("reset ok scene=%s" % o.get("scene"), flush=True)
    for t in range(200):
        if o.get("done"):
            break
        o = c.step(0)      # 固定选第 0 项：只为把状态机走到底，检验会不会卡
        if t % 20 == 0:
            r = o.get("run") or {}
            print("  t=%d 层%s 血%s scene=%s" % (t, r.get("layer"), r.get("hp"),
                                                o.get("scene")), flush=True)
    r = o.get("run") or {}
    print("结束：层%s 血%s done=%s result=%s"
          % (r.get("layer"), r.get("hp"), o.get("done"), o.get("result")), flush=True)
except Exception as e:  # noqa: BLE001
    print("auto 模式卡住/失败：%s: %s" % (type(e).__name__, e), flush=True)
finally:
    c.close()
    for pid in pids_on_port(PORT):
        subprocess.run(["taskkill", "/F", "/PID", str(pid)],
                       capture_output=True, text=True, errors="ignore")
