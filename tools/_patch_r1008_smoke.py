# -*- coding: utf-8 -*-
"""R1008 测试：商店数值守卫（挂 smoke，不碰训练线在改的 test_engine.gd）。

两条腿：
  ① 场景侧 —— 真的摆一行「盟友 / 工事 / 技能」，让 `_draw_row1` 把新入口跑一遍，
     并验数值条几何整条落在卡内、非单位卡取数为空；
  ② 源码侧 —— 入口不许被后来的改动悄悄摘掉（打包环境读不到文本，跳过）。
"""
import sys

P = "scripts/test_smoke.gd"

ANCHOR_PLAN = (
    "\t\t\tRunState.pending_node = {\"type\": \"shop\"},\n"
    "\t\t\t_check_r674_shop_menu],\n"
)
REPL_PLAN = (
    "\t\t\tRunState.pending_node = {\"type\": \"shop\"},\n"
    "\t\t\t_check_r674_shop_menu],\n"
    "\t\t# R1008（店长报「商店看不到盟友工事的力量生命等等」）：货架摆一张盟友、\n"
    "\t\t# 一张工事、一张技能 —— 新入口要真跑一遍（含缩字、非单位卡不画）。\n"
    "\t\t[\"res://scenes/shop.tscn\", func():\n"
    "\t\t\t\t_reset()\n"
    "\t\t\t\tRunState.run_active = true\n"
    "\t\t\t\tRunState.start_run(_map())\n"
    "\t\t\t\tRunState.gold = 500\n"
    "\t\t\t\tRunState.pending_node = {\"type\": \"shop\"}\n"
    "\t\t\t\tRunState.store_shop_state(RunState.current_node_id,\n"
    "\t\t\t\t\t\t{\"row1\": [[8004, 0, 0], [8001, 0, 0], [8002, 0, 0]],\n"
    "\t\t\t\t\t\t\"row2\": [], \"row3\": []}),\n"
    "\t\t\t_check_r1008_shop_stats],\n"
)

FUNC = '''func _check_r1008_shop_stats(scene: Variant) -> void:
	## R1008：店长报「商店看不到盟友 / 工事的力量生命等等」。
	## 根因：R863 把 力 / 程 / 速 / 生 搬到「战场格子底部」（`draw_cell_stats()`），
	## 而商店既没有格子、也没有 `stats_line()` 那行文本（图鉴 / 牌库 / 奖励三处都有）
	## → 两头都缺，单位卡在商店里一个数都读不到。
	## 这里钉三件事：① 货架真的恢复了工事 / 盟友 / 技能三张；
	##   ② 数值条几何整条落在卡内（越出卡底就是压在层板上，等于「糊在货架里」）；
	##   ③ 非单位卡取数为空（否则商店会平白多一条空气条）。
	var row1: Array = scene._row1
	if row1.size() != 3:
		_smoke_fail("R1008：货架应恢复 3 张（实际 %d）" % row1.size())
		return
	var kinds: Array[String] = []
	for e: Dictionary in row1:
		kinds.append(String((e["card"] as CardData).kind))
	if " | ".join(kinds) != "盟友 | 工事 | 技能":
		_smoke_fail("R1008：货架卡种不对（%s）" % " | ".join(kinds))
		return
	# 几何：用**真**的货架卡几何（`_row1_geom()`），条必须整条落在卡内。
	var g: Dictionary = scene._row1_geom()
	var rr := Rect2(Vector2.ZERO, Vector2(float(g["w"]), float(g["h"])))
	var strip: float = clampf(round(12.0 * (rr.size.x / 150.0)), 10.0, 14.0)
	var bar := CardFace.cell_stats_rect(rr, strip)
	if bar.position.y < rr.position.y or bar.end.y > rr.end.y + 0.5:
		_smoke_fail("R1008：数值条越出卡底（条 %s / 卡 %s）" % [str(bar), str(rr)])
		return
	if bar.size.x < 100.0:
		_smoke_fail("R1008：条宽 %.1f 太窄，四格读不出" % bar.size.x)
		return
	var ally: CardData = row1[0]["card"]
	var fort: CardData = row1[1]["card"]
	var skill: CardData = row1[2]["card"]
	if CardFace.cell_stats_values(ally, ally.health).size() != 4:
		_smoke_fail("R1008：盟友应出 4 项（力 / 程 / 速 / 生），实际 %d"
				% CardFace.cell_stats_values(ally, ally.health).size())
		return
	if CardFace.cell_stats_values(fort, fort.health).size() != 3:
		_smoke_fail("R1008：工事应出 3 项（力 / 程 / 生），实际 %d"
				% CardFace.cell_stats_values(fort, fort.health).size())
		return
	if not CardFace.cell_stats_values(skill, skill.health).is_empty():
		_smoke_fail("R1008：技能卡不该有格底数值（会平白多一条空气条）")
		return
	# 描述板兜底的那行文本（小卡上数字读不出来时靠它）。
	if CardFace.stats_line(ally, ally.health).find("力量") < 0:
		_smoke_fail("R1008：描述板数值行没写力量")
		return
	# 源码守卫：入口不许被后来的改动悄悄摘掉。
	if _src_guard_skip("R1008 商店数值守卫"):
		return
	var src := FileAccess.get_file_as_string("res://scripts/shop_scene.gd")
	for need: String in ["func _draw_card_stats(card: CardData, rr: Rect2) -> void:",
			"CardFace.draw_cell_stats(self, card, rr",
			"_draw_card_stats(card, rr)",
			"_draw_card_stats(d[\\"card\\"], rr)",
			"st = CardFace.stats_line(card)"]:
		if not src.contains(need):
			_smoke_fail("R1008：商店数值入口缺失 —— %s" % need)
			return
	print("SMOKE OK R1008：商店货架 / 选卡页 / 描述板都读得到单位数值")


'''

ANCHOR_FUNC = "func _src_guard_skip(what: String) -> bool:\n"
REPL_FUNC = FUNC + ANCHOR_FUNC


def main() -> None:
    raw = open(P, "rb").read()
    if raw.count(b"\r\n") != raw.count(b"\n"):
        print("FAIL 行尾混合，先查清楚")
        sys.exit(1)
    text = raw.decode("utf-8").replace("\r\n", "\n")
    for name, old, new in [("场景条目", ANCHOR_PLAN, REPL_PLAN),
                           ("检查函数", ANCHOR_FUNC, REPL_FUNC)]:
        n = text.count(old)
        if n != 1:
            print("FAIL %s：锚点命中 %d 次（应为 1）" % (name, n))
            sys.exit(1)
        text = text.replace(old, new, 1)
        print("ok  %s" % name)
    out = text.replace("\n", "\r\n").encode("utf-8")
    open(P, "wb").write(out)
    print("written %s  %d -> %d bytes" % (P, len(raw), len(out)))


if __name__ == "__main__":
    main()
