extends SceneTree
## 探针：空故事书 6089 在**显示层**到底印出什么数字（R946 复现 + 验收用）。
## 用法：Godot_v4.3-stable_win64_console.exe --headless --path . \
##         --script res://tools/_probe_story_book_desc.gd

func _initialize() -> void:
	var repo := RelicRepo.load_json()
	var rel: RelicData = repo.get_relic(6089)
	print("--- 数据层 desc（不该动）---")
	print(rel.desc)
	print("--- 各页数下，战斗悬停面板会印出的整串 ---")
	var saved_pages := RunState.story_book_pages
	var saved_relics := RunState.relics
	RunState.relics = [6089]
	for pages in [0, 1, 3, 12]:
		RunState.story_book_pages = pages
		var note := RunState.relic_state_note(6089)
		var tip := "「%s」（%s）%s%s" % [
				RunState.relic_display_name(6089, 0),
				rel.tag_line(), rel.desc_display(),
				("\n" + note) if note != "" else ""]
		print("[pages=%d] %s" % [pages, tip.replace("\n", " ⏎ ")])
		print("           badge=%s" % ("(空)" if RunState.relic_badge_text(6089) == "" else RunState.relic_badge_text(6089)))
	print("--- 四种语言（喂各语言译文串）---")
	var zh := "战斗开始时，对所有敌人造成 0 伤害。每经过一个事件或首领战，此伤害 +1。"
	var en := "At the start of each battle, deal 0 damage to all enemies. This damage increases by 1 for every event or Boss Battle you complete."
	var ja := "戦闘開始時、すべての敵に0ダメージを与える。イベントまたはボス戦を1回経るごとに、このダメージ+1。"
	var es := "Al inicio de cada combate, inflige 0 de daño a todos los enemigos. Este daño aumenta en 1 por cada evento o combate contra un jefe que superes."
	RunState.story_book_pages = 3
	for pair in [["zh", zh], ["en", en], ["ja", ja], ["es", es]]:
		print("[%s] %s" % [str(pair[0]), RunState.relic_desc_live(6089, str(pair[1]))])
	print("--- 未持有（图鉴口径，页数不该泄过去）---")
	RunState.relics = []
	print(RunState.relic_desc_live(6089, zh))
	RunState.story_book_pages = saved_pages
	RunState.relics = saved_relics
	quit()
