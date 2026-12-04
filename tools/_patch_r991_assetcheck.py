# -*- coding: utf-8 -*-
"""R991：R983 的「背景图已入库」断言改用 ResourceLoader.exists。

R190 铁律：导出包里 png 被 .ctex 取代，FileAccess.file_exists 恒假；
判存必须走 ResourceLoader.exists。R983 那条是全工程唯一一处违例，
导致发布包自检报红（素材其实是齐的）。
"""
import io

P = "scripts/test_engine.gd"
OLD = '\tcheck(FileAccess.file_exists("res://assets/ui/bg_curtain_robot.png"),\r\n'
NEW = '\tcheck(ResourceLoader.exists("res://assets/ui/bg_curtain_robot.png"),\r\n'

b = io.open(P, "rb").read()
old_b = OLD.encode("utf-8")
new_b = NEW.encode("utf-8")
assert b.count(old_b) == 1, "anchor count=%d" % b.count(old_b)
io.open(P, "wb").write(b.replace(old_b, new_b))

b2 = io.open(P, "rb").read()
assert b2.count(new_b) == 1
assert b2.count(b"FileAccess.file_exists(\"res://assets/") == 0
print("OK  patched; CRLF", b2.count(b"\r\n"), "bare LF", b2.count(b"\n") - b2.count(b"\r\n"))
