# -*- coding: utf-8 -*-
"""SSH over HTTP-CONNECT 隧道（R884 环境工具）。

## 为什么需要
本机 `git fetch` 走 https + 本地代理（`http.proxy = http://127.0.0.1:7897`）一直正常，
但 `git push` 的 pushurl 是 SSH（`git@github.com:...`）—— 直连 22 / 443 都会在协商后
被中断（`send-pack: unexpected disconnect while reading sideband packet`），9 MB 的包
也推不动，与本轮改动无关（R877~R880 那几个提交同样卡在这里）。
https 推送又缺 PAT（`origin` 的 fetch 能免认证，是因为仓库已公开）。

所以给 ssh 塞一条和 fetch 同一条代理通路：用标准 `ProxyCommand` 协议，
把 ssh 的 stdin/stdout 接到「HTTP CONNECT → github:22」的隧道上。

## 用法
    GIT_SSH_COMMAND='python E:/work/card_rogue/tools/_ssh_proxy.py %h %p' git push

代理地址可用环境变量 `SSH_PROXY` 覆盖（默认 `127.0.0.1:7897`）。
"""
import os
import select
import socket
import sys

PROXY_DEFAULT = "127.0.0.1:7897"


def main():
    if len(sys.argv) < 3:
        sys.stderr.write("usage: _ssh_proxy.py <host> <port>\n")
        return 2
    host, port = sys.argv[1], int(sys.argv[2])
    pxy = os.environ.get("SSH_PROXY", PROXY_DEFAULT)
    phost, pport = pxy.rsplit(":", 1)

    # Windows 下 stdin/stdout 默认是文本模式，必须切二进制，否则 \r\n 会被改写、二进制流被破坏
    if os.name == "nt":
        import msvcrt
        msvcrt.setmode(sys.stdin.fileno(), os.O_BINARY)
        msvcrt.setmode(sys.stdout.fileno(), os.O_BINARY)

    sock = socket.create_connection((phost, int(pport)), timeout=20)
    sock.sendall(("CONNECT %s:%d HTTP/1.1\r\nHost: %s:%d\r\n\r\n"
                  % (host, port, host, port)).encode("ascii"))
    head = b""
    while b"\r\n\r\n" not in head:
        chunk = sock.recv(4096)
        if not chunk:
            sys.stderr.write("proxy closed during CONNECT\n")
            return 1
        head += chunk
    if b" 200 " not in head.split(b"\r\n", 1)[0]:
        sys.stderr.write("proxy refused: %s\n" % head.split(b"\r\n", 1)[0].decode("latin-1"))
        return 1

    # ⚠️ Windows 的 select() 只吃 socket，不能把 stdin 的 fd 一起丢进去
    #    （WinError 10038「在一个非套接字上尝试了一个操作」）——所以用两条线程各自阻塞转发。
    sock.setblocking(True)
    import threading
    fin, fout = sys.stdin.fileno(), sys.stdout.fileno()

    def pump_down():
        try:
            while True:
                data = sock.recv(65536)
                if not data:
                    break
                os.write(fout, data)
        except OSError:
            pass
        finally:
            try:
                sock.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass

    t = threading.Thread(target=pump_down, daemon=True)
    t.start()
    try:
        while True:
            data = os.read(fin, 65536)
            if not data:
                break
            sock.sendall(data)
    except OSError:
        pass
    finally:
        try:
            sock.close()
        except OSError:
            pass
    t.join(timeout=2)
    return 0


if __name__ == "__main__":
    sys.exit(main())
