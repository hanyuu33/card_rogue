# -*- coding: utf-8 -*-
"""回归锁：env_server.gd / run_env.gd 的 TCP 文本行接收必须「按字节攒行、整行再 UTF-8 解码」。

背景（R1218-2300 实测）：旧写法每收到一块 TCP 字节就 `get_string_from_utf8()` 拼进 String
缓冲；分片边界落在多字节汉字中间时该字解成 U+FFFD——
实测 9235 土元素的 trait「留手」被解成「 \ufffd手」→ `discard_hand()` 的留手判定失效
→ 回合结束被弃 → 同种子同动作的轨迹漂移（手牌 8/弃牌 8 ↔ 手牌 7/弃牌 9）。
修法：`buf` 改 `PackedByteArray`，`append_array(chunk[1])`，按字节 `find(10)` 切出完整一行后
再 `get_string_from_utf8()`。本脚本做源码级锁 + Python 侧机制自检（无副作用、可复跑）。

用法：python tools/sim/_verify_utf8_framing.py
"""
import sys

FILES = ["env_server.gd", "run_env.gd"]
BUGGY = "buf += (chunk[1] as PackedByteArray).get_string_from_utf8()"
OK_FLAGS = [
    ("var buf := PackedByteArray()", "缓冲类型为字节数组"),
    ("buf.append_array(pb)", "按字节追加（不逐块解码）"),
    ("var pb: PackedByteArray = chunk[1]", "取原始字节块"),
    ("buf.find(10)", "按换行字节（0x0A）切分"),
    ("line_b.get_string_from_utf8()", "整行字节到位后才 UTF-8 解码"),
]
BAD_FLAGS = [
    (BUGGY, "旧逐块解码写法"),
    ('buf.find("\\n")', "旧字符串缓冲找换行"),
    ("buf.substr(", "旧字符串缓冲截行"),
]


def main() -> int:
    ok = True
    for fn in FILES:
        s = open(fn, "rb").read().decode("utf-8")
        for pat, why in BAD_FLAGS:
            if pat in s:
                print("FAIL %s 仍含旧写法：%s（%s）" % (fn, pat, why))
                ok = False
        for pat, why in OK_FLAGS:
            if pat not in s:
                print("FAIL %s 缺少：%s（%s）" % (fn, pat, why))
                ok = False
        print("checked", fn)

    # 机制自检：多字节字符被逐块解码 vs 整行解码
    s = "留手"
    raw = s.encode("utf-8")
    corrupt = 0
    for cut in range(1, len(raw)):
        a = raw[:cut].decode("utf-8", errors="replace")
        b = raw[cut:].decode("utf-8", errors="replace")
        if (a + b) != s:
            corrupt += 1
    assert raw.decode("utf-8") == s
    assert corrupt > 0, "预期存在会切坏多字节字符的分片点"
    print("SELFCHECK OK: '留手' %d 字节，逐块解码在 %d/%d 个切点损坏；整行解码恒等"
          % (len(raw), corrupt, len(raw) - 1))
    print("UTF8_FRAMING_OK" if ok else "UTF8_FRAMING_FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
