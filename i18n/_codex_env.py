# -*- coding: utf-8 -*-
"""R956 工具：给 codex 子进程挑一个**真能用**的本地代理。

起因：宿主环境的 `HTTPS_PROXY` 指到 `127.0.0.1:61496`，那个端口根本没监听；
codex 继承后连不上 ChatGPT 后端，表现成「一批跑 30 分钟然后超时、什么也不产出」。
Clash Verge 实际监听的是 7897。硬编码端口又会随配置漂移，所以这里做运行时探测。

用法（各驱动里）：
    from ._codex_env import codex_env  —— 不行，驱动是脚本直接跑的，
    所以用 sys.path 同目录 import：
        import _codex_env
        subprocess.run(..., env=_codex_env.codex_env())
"""
import os
import socket

# 常见本地代理端口，按优先级排。mihomo/clash 默认 7890/7897，v2ray 10809，其它 1080。
CANDIDATES = [7897, 7890, 10809, 1080, 8118, 61496]

# 用来判定「这个端口真的能到 ChatGPT」——只探端口通不够，
# 端口活着但出口断了同样会让 codex 卡死。
PROBE_HOST = "chatgpt.com"


def _listening(port):
    s = socket.socket()
    s.settimeout(0.35)
    try:
        return s.connect_ex(("127.0.0.1", port)) == 0
    finally:
        s.close()


def _proxy_works(port, timeout=12.0):
    """通过代理发一个 CONNECT，看隧道能不能建起来。"""
    try:
        s = socket.create_connection(("127.0.0.1", port), timeout=timeout)
    except OSError:
        return False
    try:
        s.settimeout(timeout)
        s.sendall(("CONNECT %s:443 HTTP/1.1\r\nHost: %s:443\r\n\r\n"
                   % (PROBE_HOST, PROBE_HOST)).encode())
        buf = b""
        while b"\r\n\r\n" not in buf and len(buf) < 4096:
            chunk = s.recv(1024)
            if not chunk:
                break
            buf += chunk
        return b" 200" in buf.split(b"\r\n")[0]
    except OSError:
        return False
    finally:
        s.close()


_CACHE = {}


def find_proxy():
    """返回可用的 `http://127.0.0.1:port`，找不到返回 None。"""
    if "p" in _CACHE:
        return _CACHE["p"]
    env_pin = os.environ.get("CODEX_PROXY", "").strip()
    order = []
    if env_pin:
        # 允许 http://127.0.0.1:7897 或纯端口
        order.append(env_pin)
    for port in CANDIDATES:
        order.append("http://127.0.0.1:%d" % port)

    found = None
    for url in order:
        port = int(url.rsplit(":", 1)[-1].strip("/"))
        if not _listening(port):
            continue
        if _proxy_works(port):
            found = url
            break
    _CACHE["p"] = found
    return found


def codex_env(base=None):
    """复制一份环境，把代理变量统一成探测到的那个；找不到就**清空**，
    让 codex 走直连（宁可直连失败也别挂在一个死代理上干等 30 分钟）。"""
    env = dict(os.environ if base is None else base)
    url = find_proxy()
    for k in ("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"):
        if url:
            env[k] = url
        else:
            env.pop(k, None)
    # NO_PROXY 保留原样，避免把 localhost 也塞进代理
    return env


if __name__ == "__main__":
    u = find_proxy()
    print("可用代理：", u if u else "（无，将走直连）")
