# -*- coding: utf-8 -*-
"""R986：事件选项按钮的悬浮引用只认「引号里的名字」。

用户报「雪豹事件两个选项都关联到卡、没关联到道具」：
  「雪豹闭嘴（获得道具「烟斗」）」—— `Mention.scan` 先命中动词短语里的裸「雪豹」
  （卡 8081），再到「烟斗」（道具 6055）；`_ref_btn_hits` 登记的是**整块按钮矩形**，
  命中检测又是「取第一条」→ 两个选项悬停弹出来都是卡「雪豹」。

修法：按钮文本里只要存在带「」的命中，就只用带引号的那批（奖励对象），
      整句一个引号都没有（「拿走硬币」这类动作按钮）才退回全量 —— 行为不退化。
"""
import io, sys

P = "scripts/event_scene.gd"
OLD = '''		for m: Dictionary in Mention.scan(b.text):
			var bref := {"name": m["name"], "kind": m["kind"], "id": m["id"]}
'''
NEW = '''		# R986（用户报「雪豹事件两个选项悬浮出来都是卡」）：按钮文本里的**动作词**也会撞上
		# 卡名 —— 「雪豹闭嘴（获得道具「烟斗」）」里的「雪豹」是动词短语，被
		# `Mention.scan` 认成卡 8081，而且排在真正的奖励「烟斗」**前面**；下面的命中表
		# 又是「整块按钮矩形 + 取第一条」，谁在前谁赢 → 两个选项都弹卡「雪豹」。
		# 选项按钮的语义结构永远是「动作（获得某物）」，**只有引号里那一段**才是奖励对象：
		# 有带引号的命中就只用它们；整句一个引号都没有（「拿走硬币」那类）才退回全量。
		var btn_refs: Array = Mention.scan(b.text)
		var btn_quoted: Array = []
		for m: Dictionary in btn_refs:
			if String(m["token"]).begins_with("「"):
				btn_quoted.append(m)
		if not btn_quoted.is_empty():
			btn_refs = btn_quoted
		for m: Dictionary in btn_refs:
			var bref := {"name": m["name"], "kind": m["kind"], "id": m["id"]}
'''

src = io.open(P, "r", encoding="utf-8", newline="").read()
assert src.count(OLD) == 1, "锚点命中 %d 次" % src.count(OLD)
src = src.replace(OLD, NEW)
io.open(P, "w", encoding="utf-8", newline="").write(src)
print("OK patched", P)
