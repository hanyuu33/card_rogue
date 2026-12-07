# -*- coding: utf-8 -*-
"""环境卡住时，另开一条连接 ping 一下：判断是「主循环卡死」还是「只是这条连接废了」。"""

import json
import socket
import sys
import time

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8807

for label, payload in (("ping", {"cmd": "ping"}), ("obs", {"cmd": "obs"})):
    try:
        s = socket.create_connection(("127.0.0.1", PORT), timeout=8)
        s.sendall((json.dumps(payload) + "\n").encode("utf-8"))
        data = b""
        t0 = time.time()
        while b"\n" not in data and time.time() - t0 < 8:
            chunk = s.recv(65536)
            if not chunk:
                break
            data += chunk
        s.close()
        print("%s -> %.1fs %r" % (label, time.time() - t0, data[:120]))
    except Exception as e:  # noqa: BLE001
        print("%s -> %s: %s" % (label, type(e).__name__, e))
