extends SceneTree

## 事件页「名字悬浮」体检：只扫运行时可见字符串（跳过注释行）。
##   ① 按钮文本里的**裸名兜底命中**（没有引号名时才允许，指对了就不是 bug）
##   ② 措辞与 kind 不符（说「获得道具」却命中卡牌 / 说「获得卡片」却命中道具）
##   ③ 引号名查不到索引（石头 7012 这类工具）

func _process(_d: float) -> bool:
	var src := FileAccess.get_file_as_string("res://scripts/event_scene.gd")
	var re := RegEx.new()
	re.compile("text = \"([^\"\n]*)\"")
	var bare_bad: Array = []
	var kind_bad: Array = []
	var miss: Array = []
	var texts := {}
	var qi := RegEx.new()
	qi.compile("「([^」\n]{1,12})」")
	for ln: String in src.split("\n"):
		var code := ln
		var h := ln.find("# ")
		if h >= 0:
			code = ln.substr(0, h)
		if code.strip_edges() == "":
			continue
		for m in re.search_all(code):
			var t := m.get_string(1)
			if t == "" or t.contains("%"):
				continue
			if texts.has(t):
				continue
			texts[t] = true
			var hits: Array = Mention.scan(t)
			# 与 `_ref_btn_hits()` 同一条口径：有引号命中就只留引号里的（R986）。
			var quoted: Array = []
			for it0: Dictionary in hits:
				if String(it0["token"]).begins_with("「"):
					quoted.append(it0)
			if not quoted.is_empty():
				hits = quoted
			for it: Dictionary in hits:
				if not String(it["token"]).begins_with("「"):
					bare_bad.append("%s   ⇒ 裸名「%s」→ %s#%d"
							% [t, it["name"], it["kind"], it["id"]])
				var k := str(it["kind"])
				if t.contains("获得道具") and k != "relic":
					kind_bad.append("%s   ⇒ 说是道具，命中 %s#%d" % [t, k, it["id"]])
				if t.contains("获得卡片") and k != "card":
					kind_bad.append("%s   ⇒ 说是卡片，命中 %s#%d" % [t, k, it["id"]])
		for m2 in qi.search_all(code):
			var nm := m2.get_string(1)
			if Mention.resolve(nm).is_empty() and not miss.has(nm):
				miss.append(nm)
	print("== 扫描文本条数 ", texts.size())
	print("-- ① 裸名误命中（%d）" % bare_bad.size())
	for x: String in bare_bad:
		print("   ", x)
	print("-- ② 措辞与 kind 不符（%d）" % kind_bad.size())
	for x: String in kind_bad:
		print("   ", x)
	print("-- ③ 引号名无索引（%d）" % miss.size())
	print("   ", str(miss))
	return true
