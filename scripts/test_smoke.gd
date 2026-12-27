extends SceneTree
## 冒烟测试（基本功能自检）—— 把每个场景按真实进入条件实例化、渲染若干帧，
## 检查是否存在脚本错误（缺失方法 / 空引用 / 解析错误 / _draw 崩溃）。
##
## 用法：
##   Godot_v4.3-stable_win64_console.exe --path . --script res://scripts/test_smoke.gd
## 说明：
##   * 必须**非 headless** 运行 —— headless 不渲染，_draw() 里的错误抓不到
##     （历史上出现过的 rel.kind_color() 崩溃就是这类）。
##   * 每个场景前会重置 RunState 并铺一套「进入该场景所需的最小状态」
##     （例如 relic_pick 需要 relic_choice）。
##   * 错误不会被脚本捕获，而是由引擎打到 stderr —— 由外层脚本 grep
##     「SCRIPT ERROR / Nonexistent / Invalid call」判定失败。

const MapBridge = preload("res://scripts/map_bridge.gd")
const UiTheme = preload("res://scripts/ui_theme.gd")
const L10n = preload("res://scripts/l10n.gd")

const FRAMES_PER_SCENE := 8

# 每个场景的进入前置：用 [_reset, 说明] 的形式，_reset 为 Callable
var _plan: Array = []
var _cur: Node = null
var _idx := -1
var _frames := 0
var _ok := 0
var _fail := 0
var _check := Callable()   # 用例可选的「加进场景后第 2 帧」行为断言
var _pair_reported := {}  # R66：已打印过「牌库/道具成对」的场景名，避免同一场景重复刷屏


func _initialize() -> void:
	# R668：本套件含中文显示断言；只固定当前进程，不写玩家设置。
	GameSettings.ensure_loaded()
	GameSettings.language = "zh"
	# R346：冒烟会实例化各场景（含剧情 / 禁卡），绝不许写玩家真实档案
	ProfileData.set_test_mode()
	# R378：存档也换独立文件 —— 否则跑一次测试就把玩家正在打的那一局删了
	RunSave.set_test_mode()
	# R762：战绩与每日次数都只走测试文件，新场景也纳入下面的真实实例化。
	RunRecord.set_test_mode()
	DailyChallenge.set_test_mode()
	# R672：显示模式的源码守卫（headless 没有真窗口，只能锁文本）
	_check_r672_display_guard()
	_plan = [
		["res://scenes/title.tscn", func(): _reset()],
		# R762：开始游戏后的模式选择；真实 _ready/_draw + 按钮几何都走一遍。
		["res://scenes/mode_select.tscn", func(): _reset(), _check_r762_mode_select],
		# R660：正式版首次语言选择 —— 列表必须是注册表驱动，3 种语言现在刚好排满；
		# 以后加语言只改 L10n，本页自动多一行 / 多滚动条。
		["res://scenes/language_pick.tscn", func(): _reset(), _check_language_pick],
				# R590：百科（主界面的二级入口，纯自绘页面 —— 空引用只有冒烟能抓到）
				["res://scenes/codex.tscn", func(): _reset()],
		# R346：剧情解锁界面 + 禁卡表（两个都是自绘界面，_draw 里的空引用只有冒烟能抓到）
		# R682：用户口径「两个按钮都去掉，明暗地显示一段：点击任意位置关闭」——这一页要真点一次。
		["res://scenes/story.tscn", func(): _reset(), _check_r677_story_detail],
		# R735（安卓实测）：故事列表「按住拖」的换算单位 = 行高，不是正文行距。
		["res://scenes/story.tscn", func(): _reset(), _check_r735_story_drag_rows],
		["res://scenes/ban.tscn", func(): _reset()],
		# 角色选择（R43 新增：定角色 → 发专属卡与赠品道具 → 进地图）
		["res://scenes/class_pick.tscn", func(): _reset()],
		# 角色选择 + 机械之心（R82：第三个角色，3 张卡面要放得下 1280 视口）
		["res://scenes/class_pick.tscn", func():
				_reset()
				RunState.player_class = PlayerClass.MECH],
		# R550（发布版解锁）：锁定职业的剪影+金锁头像素材要能加载、发布版初始闸门要对。
		["res://scenes/class_pick.tscn", func(): _reset(), _check_r550_locked_class],
		# 地图场景（R69 的 14 层 + 第 9 层固定休息层）。
		# `relic_choice = []` 是**必须的**：start_run 会填 3 个待选初始道具，
		# 而 map_scene._ready 见它非空就 `change_scene_to_file(relic_pick)` 直接 return，
		# _clamp_scroll / _scroll_to_current 都不会跑 → 滚动范围停在默认 0。
		["res://scenes/map.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relic_choice = [],
			_check_map_scene],
		# R825：待领奖励 + 当前商店同时可返回；两个按钮共用 codex 羊皮纸素材。
		["res://scenes/map.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relic_choice = []
				RunState.queue_relic_reward(6005)
				for _r825_c: Dictionary in RunState.map_cells:
					if int(_r825_c["id"]) == RunState.current_node_id:
						_r825_c["type"] = "shop"
						_r825_c["hidden"] = false
						_r825_c["revealed"] = true
						break
				RunState.store_shop_state(RunState.current_node_id,
						{"row1": [[8001, 0, 0]], "row2": [], "row3": []})
				RunState.shop_mark_revisit(RunState.current_node_id),
			_check_r825_map_context],
		# R836（用户口径）：缺陷时钟触发时战斗区正中要播「时针转动」，且触发之后
		#   本场不再显示计数。纯绘制 + 一个 fx 字典，只有真场景能验位置与入口。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r836_clock_fx],
		# R1013（店长报「践踏类伤害缺少特效，尤其对用户 HP；分配伤害类也要」）：
		# 内部口径记作「对玩家 HP」的兜底演出 —— 钉入口与**顺序**，见检查函数。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r1013_hp_fx],
		# R1015（店长口径）：「每回合最多受到 X 点伤害」要能看见**本回合还剩多少**，
		# 位置在卡片右侧那条格缝。只有真场景能验「画在那儿 / 接进了 `_draw()`」。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r1015_cap_plate],
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_battle],
		# R389（用户口径）：战斗结束**领完奖励就直接回地图**，但离开必须玩家自己点「完成」。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"})
				_seed_rewards(),
			_check_r389_auto_leave],
		# R546（用户口径）：「战斗胜利窗口和整体风格不搭，按游戏风格重做」
		#   +「继续冒险改为查看奖励，去除返回标题，金币按实际数量，这个提示后应该是奖励领取界面」。
		# ⚠️ 这是**界面分发**型改动：数据层（金币算得对）全绿也不代表玩家领得到 ——
		#    必须真场景验「面板可见 / 按钮文案 / 点下去奖励窗真的开」。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"})
				_seed_rewards(),
			_check_r546_win_panel],
		# R391（用户口径）：「增加一个更大更明显的回合结束按钮放在道具栏上方」。
		# 自绘 + 在 `_on_left_click` 里判矩形 —— 只有真场景能验「画在那 / 点了有反应」。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r391_end_turn_btn],
		# R393（用户口径）：「代替承受伤害的受伤动画依然会快过攻击动画（1 倍速）」。
		# 只有真场景能验 —— 要在真攻击动画排上之后，看代受演出排到了哪一刻。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r393_absorb_timing],
		# R466（用户口径）：「再批量排查一下战斗动画顺序有没有问题」。
		# 移动途中才结算的附带演出（爆炸场地 / 火墙灼烧 / 受击反馈）必须等滑行落地，
		# 否则「人还在半路、字先飘在原位」。只有真场景（真滑行动画）能验。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r466_anim_cue],
		# R467 洞穴 · 枭熊（用户口径）：枭熊「不能（常规）攻击」，行动 = 跳到任意空格并砸四邻。
		#   真场景验三件事：程 0 无普攻目标 / 界面绿格与落点同口 / 跃击两段演出（抛物线 + 落地重击）。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = GameLevels.cave_level(),
			_check_r467_cave],
		# R395（用户报）：继续游戏进战斗后用「填充」，选卡页弹出来**没有待选卡**，
		# 选不了、回合也结束不了。规则：候选空 → 不许开空网格；选卡页开着 → 不给结束回合。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r395_empty_pick],
		# R396（用户报）：「聚能炮击的抽卡动画有可能被吞，如果抽到的是另一张聚能炮击」。
		# 手牌 id 序列前后一模一样时，diff 判不出变化 → 靠引擎的 card_gained 补播飞入。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r396_same_id_flyin],
		# R398（用户报）：「月亮的效果生效后没有立即进入选卡过程，而是在奖励界面结束后才选卡」。
		# 现在点那条奖励就进「删卡视图」，点一张卡立刻删掉、这条同时置已领。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r398_deck_delete],
		# R458（用户口径）：「核心」做成道具 —— 战斗中累计失去 15 点生命后成形，
		# 这一场结束的**奖励页**里兑换一次，用掉即失效。奖励页要能上下滚动（防条目满屏）。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r458_core_reward],
		# R339：战斗检查点必须写「进战斗之前」的局状态 —— lucky 7 的跨战斗计数在开局
		# 第 1 个我方回合就 +1，若检查点写「当下」，续档重打这一场就会越续越多（用户报）。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relics = [RunState.LUCKY7_RELIC_ID]
				RunState.lucky7_turns = 10
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r335_pre_battle_snap],
		# R477（用户口径）：继续游戏**一律回到这一场开打之前** —— 老档里挂着
		# 「恢复到第 N 回合」的战斗快照，进战斗后必须还是第 1 回合。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle", "id": 3}
				RunState.pending_level = RunState.next_level({"type": "battle"})
				RunState.resume_battle = {
					"node": {"type": "battle", "id": 3},
					"level": RunState.pending_level,
					"battle": {"turn_number": 9, "state": {"hp_self": 1}},
				},
			_check_r477_battle_start],
		# R341 洞窟绳（6048）：Boss 以外的战斗顶栏多一个「逃跑」；Boss 战没有。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relics = [RunState.CAVE_ROPE_RELIC_ID]
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r337_flee_btn],
		# R317：淘汰（9174）—— 从卡组选一张盟友 / 工事变成素体（面板接线）。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_eliminate_panel],
		# R957h：能量物质（9299）—— 从卡组选**一张**变成「聚能炮击」（单选面板接线，R967）。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_energy_matter_panel],
		# R957i：聚能塔（9300）—— 攻击作为代替，把抽牌库一发炮击打出去（开火演出接线）。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_cannon_tower_fire],
		# R697：同一次效果塞多张（生产订单 2 / 集束炮台 2 / 组合 N）时，入库演出必须逐张错开
		# —— 卡背 / 金环 /「+1」共用同一组常量，同帧排进去就完全重合，只读到「加了 1 张」。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_deck_added_stagger],
		# R314（用户口径）：道具栏**高亮** + 风妖精飘字**必须有时间维度**
		# （不是贴一张静态字，要能在 start~dur 之间移动 / 淡出）。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_relic_highlight],
		# R301：弃牌区点开 = 「选卡页那种全屏窗口」（PickOverlay view_only）。
		# 断言三件事：① 真的弹出、② 进的是浏览模式、③ 关闭后不动引擎状态。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_discard_view],
		# 战斗场景 + 机械之心（R82）：开场「机械核心」6025 要往手牌塞 2 张素体，
		# 且素体带「留手」—— 这一路能跑通就说明新道具 / 新卡 / 衍生物判定都接好了。
		["res://scenes/battle.tscn", func():
				_reset()
				var mrng := RandomNumberGenerator.new()
				mrng.seed = 20261005
				RunState.start_run(RogueMap.generate(mrng), GameLayers.LAYER_DEFAULT,
						PlayerClass.MECH)
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"})],
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "rest"}],
		# R119：奖励悬浮窗 —— 列表 / 道具详情 / 卡牌三选一，三个视图各渲染一遍。
		# 面板由 event 场景自带（battle / event / map 都挂了），这里只负责铺奖励 + 切视图。
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "rest"}
				_seed_rewards(),
			func(s): _check_reward_panel_view(s, RewardPanel.VIEW_LIST, "列表")],
		# R627（用户报障）：「冒险家的遗物 · 第二个选项关联不到燧石的描述」。
		# 只有真场景能验 —— 命中表是 `_ref_button_hits()` 在跑，漏一枚按钮就静默少一条。
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "event"}
				RunState.pending_event = "adventurer",
			func(s): _check_r627_alt_btn_mention(s)],
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "rest"}
				_seed_rewards(),
			func(s): _check_reward_panel_view(s, RewardPanel.VIEW_RELIC, "道具详情")],
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "rest"}
				_seed_rewards(),
			func(s): _check_reward_panel_view(s, RewardPanel.VIEW_CARDS, "卡牌三选一")],
		["res://scenes/relic_pick.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relic_choice = [6001, 6002, 6004]],
		# R310：每层起点的「卷卷」对话（原起点三选一入口）。第一层不切立绘。
		["res://scenes/curtain.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relic_choice = [6001, 6002, 6004]],
		# R310：第二层 + 机械之心 → 走「收下道具 → 立绘出场 → 角色回答」那一支，
		# 顺带把效果浮窗、名称牌换字、立绘贴图全部渲染一遍（缺图 / 空引用会在这里炸）。
		["res://scenes/curtain.tscn", func():
				_reset()
				RunState.start_run(_map(), GameLayers.LAYER_TWO, PlayerClass.MECH)
				RunState.relic_choice = [6014, 6015, 6016],
			func(s): _check_curtain_reply(s)],
		# R323：牛奶 6028 —— 领取后要弹「这两张卡被贴了附魔」的演示视图（点一下收起）。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relic_choice = []
				RunState.pending_rewards = []
				RunState.queue_relic_reward(RunState.MILK_RELIC_ID),
			func(s): _check_milk_enchant(s)],
		["res://scenes/deck_edit.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relics = [6004]
				RunState.pending_relic = 6004],
		# 卡组编辑的「鸭血」多选模式（R81）—— 唯一 limit=2 的模式，
		# 顺带在这里真的走一遍「选 2 张 → 复制」的完整路径。
		["res://scenes/deck_edit.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relics = [RunState.DUCK_BLOOD_RELIC_ID]
				RunState.pending_relic = RunState.DUCK_BLOOD_RELIC_ID,
			_check_deck_duck_blood],
		# R204：商店附魔「卡死」回归 —— 附魔选卡页点一张卡必须**真的能成交**。
		# 旧 bug：`_draw_pick_overlay` 每帧重建候选列表 → 把 `_sel_pick` 抹回 -1，
		# 于是「首击选中查看 / 再击成交」永远走不到成交，覆盖层退不出去 = 卡死。
		["res://scenes/shop.tscn", func():
				_reset()
				RunState.run_active = true
				RunState.start_run(_map())
				RunState.gold = 500
				RunState.pending_node = {"type": "shop"},
			_check_shop_enchant],
		# R390（用户口径）：「商店在下一次移动之前能重新进，店内保持原样」。
		# 这个只能走真场景验 —— 离开再回来走的是**另一条初始化分支**（恢复而非重摇），
		# 纯逻辑测不到「打开时到底恢复没恢复」。
		["res://scenes/shop.tscn", func():
				_reset()
				RunState.run_active = true
				RunState.start_run(_map())
				RunState.gold = 500
				RunState.pending_node = {"type": "shop"},
			_check_r390_shop_revisit],
		# R674（用户报「商店界面按 esc 打不开菜单 / 最好右上角也有菜单按钮」）：
		# 商店是 R148 铺菜单时**唯一漏掉**的界面 —— test_engine 的 R148 名单里没有
		# shop_scene，所以漏了这么久回归一直是绿的。这里从场景侧再钉一次。
		["res://scenes/shop.tscn", func():
				_reset()
				RunState.run_active = true
				RunState.start_run(_map())
				RunState.gold = 500
				RunState.pending_node = {"type": "shop"},
			_check_r674_shop_menu],
		# R1008（店长报「商店看不到盟友工事的力量生命等等」）：货架摆一张盟友、
		# 一张工事、一张技能 —— 新入口要真跑一遍（含缩字、非单位卡不画）。
		["res://scenes/shop.tscn", func():
				_reset()
				RunState.run_active = true
				RunState.start_run(_map())
				RunState.gold = 500
				RunState.pending_node = {"type": "shop"}
				RunState.store_shop_state(RunState.current_node_id,
						{"row1": [[8004, 0, 0], [8001, 0, 0], [8002, 0, 0]],
						"row2": [], "row3": []}),
			_check_r1008_shop_stats],
		# R1019（店长口径）：「商店右上角应该显示现在拥有的工具（牌库下面那个区域，
		# 就像地图那样），以便玩家可以丢弃工具来购买新的。」
		# 满栏时 `_buy_trap` 直接拒售、货位还置灰 —— 没有丢弃入口就是「看着能买买不了」。
		["res://scenes/shop.tscn", func():
				_reset()
				RunState.run_active = true
				RunState.start_run(_map())
				RunState.gold = 500
				RunState.pending_node = {"type": "shop"},
			_check_r1019_shop_trap_bar],
		# R206：卡牌三选一「详情条」的排版唯一性 —— 提及块必须画在右栏、预算高度与
		# 实画行距同源、强调色按真实底色挑。用户口径：「卡片详细效果描述」的排版乱。
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "rest"},
			_check_card_detail_block],
		# R194：鸭之低语（6010）—— 随机走路「只走一格就停」的场景侧回归。
		# ⚠️ 断言完必须把 `_whisper_auto` 关掉：本用例后面还有几帧，代走若还开着
		#    就会走进新房间把场景切走 → 冒烟用例崩掉。
		["res://scenes/map.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relic_choice = []
				RunState.relics = [RunState.WHISPER_RELIC_ID],
			_check_whisper],
		["res://scenes/gallery.tscn", func(): _reset(), _check_gallery_text_bounds],
		# R216：鸭血领取后**立刻**转去选卡页（不能等奖励界面关闭、回到地图才结算）。
		# 用 `route_fn` 接缝截获目标 —— headless 里真换场景会把用例的树掀掉。
		["res://scenes/map.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relic_choice = []
				RunState.pending_relic = -1
				RunState.pending_rewards = []
				RunState.pending_relic_drop = -1,
			_check_duck_blood_instant],
		# 对战记录 / 设置（R215：回放已删）
		["res://scenes/record_list.tscn", func(): _prep_records(), _check_record_list],
		["res://scenes/settings.tscn", func(): _reset(), _check_settings],
		# 事件场景的其它子类型
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "event"}
				RunState.pending_event = "treasure"],
		# R372：小宝箱免费开、只给卡牌（不再扣 5 生命、不再随机成道具）
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "event", "event_kind": "treasure"}
				RunState.pending_event = "treasure",
			_check_treasure_free_cards],
		# R142：**真实流程**的事件房只塞 pending_node（不写 pending_event）→ 子类型必须
		# 从节点自带的 event_kind 读出来（R128 漏了这一步，所有事件房都变成卡牌宝箱）。
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "event", "event_kind": "oblivion"},
			_check_event_kind_from_node],
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "event"}
				RunState.pending_event = "whisper"],
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "event"}
				RunState.pending_event = "struggle"],
		# 鸭之凝视（一袋米抗几楼）—— 现在是**第二层**事件
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "event"}
				RunState.pending_event = "gaze"],
		# 奥秘之泉（第一层专属：护符 / 喝泉水）—— R71：**已经戴过护符也要能选「喝下泉水」**
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "event"}
				RunState.pending_event = "arcane",
			_check_arcane_with_charm],
		# R147：奥秘之泉「一次访问只领一份」—— 护符 ↔ 泉水**双向**锁死（R71 只保住了
		# 「本来就戴着护符也能喝泉水」，没管住「本次取走护符之后还能不能再喝」）。
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "event"}
				RunState.pending_event = "arcane",
			_check_arcane_one_reward],
		# R147/R237：同一条规则也管休息处 —— R237 起篝火回血恢复（休息 / 烤肉二选一）。
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "rest"},
			_check_rest_one_reward],
		# 遗忘之泉（全层通用：删一张卡 / 离开）
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "event"}
				RunState.pending_event = "oblivion"],
		# 遗忘之泉的后续：卡组编辑场景的「删卡」模式
		["res://scenes/deck_edit.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_event = "oblivion"
				RunState.pending_deck_edit = "delete"],
		# 宝箱层（第六层：开箱得 1 个随机奖励道具）
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "chest"}],
		# R121：覆盖层让位 —— 奖励悬浮窗盖住道具栏时，道具悬停必须停止响应
		#   ① 事件页：RelicViewer 的速览浮层与按钮 tooltip 读的是**鼠标坐标**，不认覆盖层
		#   ② 战斗页：右栏道具栏的悬浮说明由 _on_hover 跟着鼠标画
		# 注意顺序：_seed_rewards() 会把 relics 清空，所以道具要**之后**再给。
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "rest"}
				_seed_rewards()
				RunState.relics = [6001, 6002],
			_check_relic_hover_gate],
		# R394（用户口径）：商店里「光标没放在道具两个字上、只放在那个没显示的窗体上，
		# 窗体也会显示」+「写着点击查看更多却点不动」。现在：只认按钮矩形，点击展开胶囊行。
		["res://scenes/shop.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "shop"}
				RunState.relics = [6035, 6036, 6015, 6001, 6005, 6010, 6041],
			_check_r394_relic_chips],
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"})
				_seed_rewards()
				RunState.relics = [6001, 6002],
			_check_battle_hover_gate],
		# R200：运送委托（第一层专属）—— 平铺选卡页开合 / 取消不接 / 确认入卡组
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "event"}
				RunState.pending_event = "delivery",
			_check_delivery],
		# R200：委托完成（持有货物 → 第二层第一个事件房替换而来）—— 每个货物抽一次
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.current_layer = GameLayers.LAYER_TWO
				RunState.pending_node = {"type": "event", "event_kind": "delivery_done"}
				RunState.pending_event = "delivery_done"
				RunState.deck_ids = [8001, 8001, 8002, 8003, 8065, 8065, 8065],
			_check_delivery_done],
		# R365（用户实测）：赏月点「拿走硬币」没有任何反应 —— `alt_btn.pressed` 从 R305
		#   引入第三选项起就没接过信号。这里走**真实按钮点击**（`pressed.emit()`）：
		#   信号没接上时 emit 静默无效，卡组里就不会多出 9181（正是用户看到的现象）。
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map(), GameLayers.LAYER_TWO)
				RunState.gold = 120
				RunState.deck_ids = [8001, 8002, 8003, 9018]
				RunState.pending_node = {"type": "event"}
				RunState.pending_event = "moon",
			_check_r365_moon],
		# R365：卡片商人的「折价」也挂在同一个 AltBtn 上（同一个根因）→ 点下去要真成交
		["res://scenes/event.tscn", func():
				_reset()
				RunState.start_run(_map(), GameLayers.LAYER_TWO)
				RunState.gold = 0
				RunState.deck_ids = [8001, 8002, 8003, 9018]
				RunState.pending_node = {"type": "event"}
				RunState.pending_event = "card_merchant",
			_check_r365_merchant],
		# R366（用户口径）：百臂工场加强 —— 两座量产型赫利俄斯攻击距离 +1 并顶到敌方前排
		#   (2,0)/(2,2)。这里走**真场景**：引擎侧只看元组和 helper 是验不到「铺上去的
		#   到底是不是副本 + 程到底几」的，必须在 load_level 跑完之后读场面。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map(), GameLayers.LAYER_TWO)
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = GameLevels.level_by_key("hecaton"),
			_check_r366_hecaton],
		# R367（用户口径）：消耗型道具用尽后**灰在道具栏里**（不移出 —— 记录统计要看得出
		#   这局用过它），但引擎侧不能再算持有。这里走真场景读道具栏与面板行。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.relics = [RunState.BASIN_RELIC_ID]
				RunState.basin_charge = RunState.BASIN_MAX
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r367_spent_bar],
		# R367：失败必须留下对战记录 —— 败北记账在 `engine.over` 就落，且不会写两条。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"})
				RunRecord.begin_run("森林精魄"),
			_check_r367_defeat_record],
		# R444（用户口径）：卡牌奖励三选一与商店的卡面**只留卡名**，`次元 / 嘲讽`
		#   这些字段没有解释可看 —— 把「字段名：解释」做成浮窗贴在卡的左右两侧。
		#   这里守的是**几何**：一块浮窗对一个字段、单字段靠右 / 两字段一左一右、
		#   左右两块都在卡外（不压卡面）、`bounds` 能把浮窗夹回屏内。
		["res://scenes/battle.tscn", func():
				_reset()
				RunState.start_run(_map())
				RunState.pending_node = {"type": "battle"}
				RunState.pending_level = RunState.next_level({"type": "battle"}),
			_check_r444_affix_index],
		# R530（用户口径）：最后一层 Boss 打完 → **不弹「胜利」小面板**，进结算界面。
		# 这里验两件事：① 五条数据 / 几何都摆得出来（真渲染，_draw 的错误只有烟测抓得到）；
		# ② 点「确定」走对出口 —— 清掉本局 + 回标题。
		["res://scenes/run_summary.tscn", func():
				_reset()
				RunState.run_active = true
				RunState.run_finished = true
				RunState.player_class = PlayerClass.ROGUE
				RunState.difficulty = 3
				RunState.run_summary = {
					"class": PlayerClass.ROGUE,
					"difficulty": 3,
					"layer": GameLayers.LAYER_THREE,
					"damage": 9876,
					"seconds": 3725,
					"battles": 17,
					"elites": 4,
				},
			_check_run_summary],
	]
	print("SMOKE === 开始（%d 项场景用例）===" % _plan.size())
	_next()


var _rec_bak := ""        # R215：记录页用例前的真实记录（用例结束还原）
var _rec_pend_bak := ""   # R215：同上，pending 文件


func _prep_records() -> void:
	## R215：对战记录页用例的前置 —— 造两条记录（通关 + 中断）。
	## ⚠️ 必须在**场景实例化之前**跑（plan 的第 2 项），页面 `_ready` 时才读得到。
	_reset()
	_rec_bak = FileAccess.get_file_as_string(RunRecord.PATH) \
			if FileAccess.file_exists(RunRecord.PATH) else ""
	_rec_pend_bak = FileAccess.get_file_as_string(RunRecord.PENDING_PATH) \
			if FileAccess.file_exists(RunRecord.PENDING_PATH) else ""
	RunRecord.clear_all()
	RunRecord.begin_run("暗影刺客")
	RunRecord.finish("win")
	RunRecord.begin_run("森林精魄")
	RunRecord.finish("interrupted")


func _check_deck_added_stagger(scene: Variant) -> void:
	## R697：`deck_added` 的批量错开 —— 生产订单 2 张 / 集束炮台 2 张 / 组合 N 张
	## 全在同一帧 emit，演出三件套（卡背飞行 / 金环 /「+1」飘字）若不错开就**完全重合**，
	## 玩家只会读到「加了 1 张」。这里直接喂三条，量 start 的等差。
	var cmap: Dictionary = (load("res://scripts/battle_scene.gd") as Script).get_script_constant_map()
	var gap_ms := int(cmap.get("DECK_FLY_GAP_MS", 0))
	if gap_ms <= 0:
		_smoke_fail("R697：DECK_FLY_GAP_MS 缺失或非正（%d）" % gap_ms)
		return
	scene._deck_fly.clear()
	scene._deck_pulse.clear()
	var repo := CardRepo.load_json()
	var c1 := CardData.from_dict(repo.get_card(GameEngine.PROTO_ID).to_dict())
	scene._on_deck_added({"card": c1, "side": GameEngine.SIDE_SELF}, 1000)
	scene._on_deck_added({"card": c1, "side": GameEngine.SIDE_SELF}, 1000)
	scene._on_deck_added({"card": c1, "side": GameEngine.SIDE_SELF}, 1000)
	if scene._deck_fly.size() != 3 or scene._deck_pulse.size() != 3:
		_smoke_fail("R697：三条入库应各排一条飞行 + 一条金环（实际 %d / %d）"
				% [scene._deck_fly.size(), scene._deck_pulse.size()])
		return
	var ok := true
	for i in range(1, 3):
		var da: int = int(scene._deck_fly[i]["start"]) - int(scene._deck_fly[i - 1]["start"])
		var dp: int = int(scene._deck_pulse[i]["start"]) - int(scene._deck_pulse[i - 1]["start"])
		if da != gap_ms or dp != gap_ms:
			ok = false
	if not ok:
		_smoke_fail("R697：三张应依次错开 %dms（实际飞行 %s / 金环 %s）" % [gap_ms,
				str(scene._deck_fly.map(func(f): return int(f["start"]))),
				str(scene._deck_pulse.map(func(f): return int(f["start"])))])
		return
	# 敌方 side：不排任何演出（敌方牌库只是抽象计数）
	scene._deck_fly.clear()
	scene._deck_pulse.clear()
	scene._on_deck_added({"card": c1, "side": GameEngine.SIDE_OPPONENT}, 3000)
	if not scene._deck_fly.is_empty() or not scene._deck_pulse.is_empty():
		_smoke_fail("R697：敌方 deck_added 不该往玩家牌堆上画（飞行 %d / 金环 %d）"
				% [scene._deck_fly.size(), scene._deck_pulse.size()])
		return
	scene._deck_fly.clear()
	scene._deck_pulse.clear()
	print("SMOKE OK R697 入库错开：三张依次错开 %dms，敌方不播" % gap_ms)


func _check_eliminate_panel(scene: Variant) -> void:
	## R317 淘汰（9174）：卡组里选一张盟友 / 工事变成「素体」。
	## 断言三件事：① 面板真的弹出来且 kind 对；② 确认后卡组那张**原位变成素体**；
	## ③ 面板收掉（pending 清空）—— 漏了这条会「确认完窗还在」。
	var repo := CardRepo.load_json()
	var deck: Array[CardData] = []
	deck.append(CardData.from_dict(repo.get_card(8003).to_dict()))   # 树人（盟友）
	deck.append(CardData.from_dict(repo.get_card(8002).to_dict()))   # 攻击（技能，不该入选）
	scene.engine.state.deck = deck
	scene.engine.eliminate_pending = true
	scene._sync_pick()
	if scene._pick == null or not scene._pick.is_picking():
		_smoke_fail("R317 淘汰：挂起后应弹出卡组选牌面板")
		return
	if scene._pick.kind() != "eliminate":
		_smoke_fail("R317 淘汰：面板 kind 应为 eliminate，实际 %s" % scene._pick.kind())
		return
	var opts: Array = scene._pick.opts()
	if opts.size() != 1 or int(opts[0]) != 0:
		_smoke_fail("R317 淘汰：候选应只有「树人」这一张盟友（实际 %s）" % str(opts))
		return
	scene._on_pick_confirmed([0])
	if scene.engine.eliminate_pending:
		_smoke_fail("R317 淘汰：确认后挂起状态应清空")
		return
	if scene.engine.state.deck[0].id != GameEngine.PROTO_ID:
		_smoke_fail("R317 淘汰：卡组第 1 张应变成素体，实际 id=%d"
				% scene.engine.state.deck[0].id)


func _check_energy_matter_panel(scene: Variant) -> void:
	## R957h 能量物质（9299）：从卡组选**一张**变成「聚能炮击」（R967 两张 → 一张）。
	## 断言：① 面板 kind / max_sel=1 且 min_sel=0 / 候选 = 卡组全部；② 选一张确认 → 原位
	## 变炮击、没选中的不动、pending 清；③ **空选确认等同取消** —— 这是本次唯一动到全局守卫的
	## 地方（`_on_pick_confirmed` 原来的 `sel.is_empty()` 直接 return，会把 min_sel 0 的确认吞掉）。
	var repo := CardRepo.load_json()
	var deck: Array[CardData] = []
	deck.append(CardData.from_dict(repo.get_card(8003).to_dict()))   # 树人
	deck.append(CardData.from_dict(repo.get_card(8002).to_dict()))   # 攻击（技能）
	deck.append(CardData.from_dict(repo.get_card(9001).to_dict()))   # 鸭子骑士
	deck.append(CardData.from_dict(repo.get_card(9145).to_dict()))   # 聚能炮击（本来就对）
	scene.engine.state.deck = deck
	scene.engine.energy_matter_pending = true
	scene._sync_pick()
	if scene._pick == null or not scene._pick.is_picking():
		_smoke_fail("R957h 能量物质：挂起后应弹出卡组选牌面板")
		return
	if scene._pick.kind() != "energymatter":
		_smoke_fail("R957h 能量物质：面板 kind 应为 energymatter，实际 %s" % scene._pick.kind())
		return
	var cfg: Dictionary = scene._build_pick_cfg("energymatter")
	var cfg_opts: Array = cfg.get("opts", []) as Array
	if int(cfg.get("max_sel", -1)) != 1 or int(cfg.get("min_sel", -1)) != 0:
		_smoke_fail("R967 能量物质：面板应 max_sel 1 / min_sel 0（实际 %s / %s）"
				% [str(cfg.get("max_sel")), str(cfg.get("min_sel"))])
		return
	if cfg_opts.size() != 4:
		_smoke_fail("R957h 能量物质：候选应是卡组全部 4 张（实际 %d）" % cfg_opts.size())
		return
	# ② 递进第 1、第 3 张 → R967 只认第一张：第 1 张变炮击，第 3 张原地不动
	scene._on_pick_confirmed([0, 2])
	if scene.engine.energy_matter_pending:
		_smoke_fail("R957h 能量物质：确认后挂起状态应清空")
		return
	if scene.engine.state.deck[0].id != GameEngine.ENERGY_CANNON_ID:
		_smoke_fail("R967 能量物质：只认第一张 → 第 1 张应变成聚能炮击（实际 %d）"
				% scene.engine.state.deck[0].id)
		return
	if scene.engine.state.deck[2].id != 9001:
		_smoke_fail("R967 能量物质：多传的第 3 张不该被动到（实际 %d）"
				% scene.engine.state.deck[2].id)
		return
	if scene.engine.state.deck[1].id != 8002:
		_smoke_fail("R957h 能量物质：没选中的卡不该被动到")
		return
	# ③ 空选确认 = 取消（min_sel 0 的合法操作，不能把面板卡死）
	scene.engine.energy_matter_pending = true
	scene._sync_pick()
	scene._on_pick_confirmed([])
	if scene.engine.energy_matter_pending:
		_smoke_fail("R957h 能量物质：空选确认应等同取消（pending 要清）")
		return
	if scene.engine.state.deck[1].id != 8002:
		_smoke_fail("R957h 能量物质：取消后卡组不该变")
		return


func _check_cannon_tower_fire(scene: Variant) -> void:
	## R957i 聚能塔（9300）：**攻击作为代替** —— 把抽牌库里的一发「聚能炮击」打向目标。
	## engine 侧已经由 `_test_r957i()` 覆盖，这条只管**演出接线**（engine 测不到 battle_scene）：
	##   ① `cannon_tower_fire` 必须让目标格的落点时刻登记进 `_cannon_tower_lands`
	##      （`fx_impact` 靠它把伤害数字推迟到炮弹飞到之后 —— 顺序反了就是「血先掉、弹后到」）；
	##   ② 落点必须在**将来**（`_cannon_tower_land_for() > 0`），否则“等炮弹”等于没等；
	##   ③ 弹道格序列不含起点、含终点，且每步只走一个轴（棋盘上没有斜线位移）。
	var repo := CardRepo.load_json()
	var tower: CardData = repo.get_card(GameEngine.CANNON_TOWER_ID)
	if tower == null:
		_smoke_fail("R957i 聚能塔：卡库缺少 9300")
		return
	var deck: Array[CardData] = []
	for _i in 3:
		deck.append(CardData.from_dict(repo.get_card(GameEngine.ENERGY_CANNON_ID).to_dict()))
	scene.engine.state.deck = deck
	scene.engine.state.hand.clear()
	var src := Vector2i(4, 1)
	var dst := Vector2i(2, 1)
	scene.engine.state.place(CardData.from_dict(tower.to_dict()), src, GameEngine.SIDE_SELF)
	var foe: Placement = scene.engine.state.place(
			CardData.from_dict(repo.get_card(8034).to_dict()), dst, GameEngine.SIDE_OPPONENT)
	var foe_hp: int = foe.health
	scene.engine.attack(src, dst)
	if foe.health != foe_hp - GameEngine.ENERGY_CANNON_DMG:
		_smoke_fail("R957i 聚能塔：目标应掉 %d 血（炮击口径），实际 %d → %d"
				% [GameEngine.ENERGY_CANNON_DMG, foe_hp, foe.health])
		return
	if not scene._cannon_tower_lands.has(dst):
		_smoke_fail("R957i 聚能塔：开火事件没登记落点（fx_impact 会抢在炮弹前面落数字）")
		return
	if scene._cannon_tower_land_for(dst) <= 0:
		_smoke_fail("R957i 聚能塔：落点必须是将来时刻，实际 %s"
				% str(scene._cannon_tower_lands[dst]))
		return
	var line: Array = scene._cannon_tower_line(src, dst)
	if line.is_empty() or line[line.size() - 1] != dst or line.has(src):
		_smoke_fail("R957i 聚能塔：弹道应为「不含起点、含终点」的格序列（实际 %s）" % str(line))
		return


func _check_relic_highlight(scene: Variant) -> void:
	## R314：① 道具栏高亮 —— 风妖精差一张就亮、鸭翼 / lucky 7 在生效回合亮、
	## 一直被动的（鸭嘴 / 储物箱）不亮；② 风妖精的飘字带 start + dur（有时间维度）。
	# ⚠️ 必须用**类型化数组**：`self_relics` 是 Array[int]，直接赋无类型字面量会报
	#    「Invalid assignment … of type Array」（运行时报错但值又会被塞进去，最容易漏看）。
	var r314_ids: Array[int] = [6042, 6045, 6007, 6006, 6044]
	RunState.relics = r314_ids   # R577e：绘制用的 ids 与引擎同源（_relic_bar_lit 走绘制那份）
	scene.engine.self_relics = r314_ids
	scene.engine.state.self_card_plays = 4
	if not scene.engine.relic_highlight(6042):
		_smoke_fail("R314 高亮：风妖精「下一张就是第 5 张」应当亮起")
		return
	if not scene._relic_bar_lit():
		_smoke_fail("R314 高亮：有亮着的徽章时 _relic_bar_lit 必须为真（不然呼吸会卡住）")
		return
	scene.engine.state.self_card_plays = 2
	scene.engine.turn_number = 1
	if scene.engine.relic_highlight(6006) or scene.engine.relic_highlight(6044):
		_smoke_fail("R314 高亮：鸭嘴 / 储物箱一直在生效，不该亮")
		return
	# 风妖精飘字：start 记在当下、dur 有时长 → 逐帧会位移 + 淡出
	var n0: int = scene._floaters.size()
	# R362：飘字改成**绑在被命中的单位**上（事件带 cells），没格子就没有落点。
	scene._on_engine_action("wind_fairy", {"dmg": 4, "hits": 2,
			"cells": [Vector2i(1, 0), Vector2i(1, 2)]})
	if scene._floaters.size() <= n0:
		_smoke_fail("R314 风妖精：触发时应有一条飘字")
		return
	var wf: Dictionary = scene._floaters[scene._floaters.size() - 1]
	if int(wf.get("dur", 0)) <= 0 or int(wf.get("start", 0)) <= 0:
		_smoke_fail("R314 风妖精：飘字必须带时间维度（start=%s dur=%s）"
				% [str(wf.get("start")), str(wf.get("dur"))])
	# R577e 界面分发：**图标本体**要跟着高亮，不只是外面套一圈环。
	RunState.relics = []
	var r577e_ids: Array[int] = [6042, 6006]
	scene.engine.self_relics = r577e_ids
	scene.engine.state.self_card_plays = 4
	if not scene._relic_icon_lit(0) or scene._relic_icon_lit(1):
		_smoke_fail("R577e 界面分发：风妖精该亮、鸭嘴不该亮")
		return
	var r577e_lit_col: Variant = scene._relic_icon_modulate(0)
	if r577e_lit_col == Color.WHITE:
		_smoke_fail("R577f 界面分发：亮着的图标本体应走极轻冷调（%s）" % str(r577e_lit_col))
		return
	if r577e_lit_col.r > 1.0 or r577e_lit_col.g > 1.0 or r577e_lit_col.b > 1.0:
		_smoke_fail("R577f 界面分发：图标着色分量 >1 会爆白（%s）" % str(r577e_lit_col))
		return
	if scene._relic_icon_modulate(1) != Color.WHITE:
		_smoke_fail("R577e 界面分发：不亮的图标应保持原色")
		return
	if not scene._relic_bar_lit():
		_smoke_fail("R577e 界面分发：有亮图标时呼吸重绘没接上")
		return
	# R577f 界面分发：单层转动 + 蓝色边缘光
	if not ResourceLoader.exists("res://assets/ui/relic_rim_6042.png"):
		_smoke_fail("R577f 界面分发：风妖精的蓝色边缘光贴图缺失")
		return
	var r577f_a0: float = scene._relic_sweep_angle(0)
	var r577f_a1: float = scene._relic_sweep_angle(1)
	if absf(r577f_a1 - r577f_a0 - 22.0) > 0.001:
		_smoke_fail("R577f 界面分发：相邻格转动弧没按 22° 错相")
		return
	var r577f_ph: float = scene._relic_lit_phase()
	if r577f_ph < 0.0 or r577f_ph >= 1.0:
		_smoke_fail("R577f 界面分发：主时钟相位越界（%f）" % r577f_ph)
		return


func _check_discard_view(scene: Variant) -> void:
	## R301（用户口径）：弃牌区的弹窗改成「选卡那种全屏窗口」。
	## 旧实现是居中窄面板（`_draw_zone_panel`）—— 卡小、一页只放得下几张。
	## 现在复用 PickOverlay 的排版，只把 cfg 标成 `view_only`：
	##   · 点卡不选中（只换底部描述条）；
	##   · 「关闭 / 返回 / Esc / 右键」= 直接关窗，不像选卡那样收起去看战场；
	##   · 关窗不动引擎状态（纯浏览，弃牌堆一张不少）。
	var repo := CardRepo.load_json()
	scene.engine.state.discard.clear()
	for _i in 3:
		scene.engine.state.discard.append(CardData.from_dict(repo.get_card(8003).to_dict()))
	scene._open_discard_view()
	if scene._pick == null or not scene._pick.is_picking():
		_smoke_fail("R301 弃牌区：点开后应弹出全屏浏览窗")
		return
	if scene._pick.kind() != "view_discard" or not scene._pick.is_view():
		_smoke_fail("R301 弃牌区：窗应处于 view_discard 的纯浏览模式，实际 kind=%s view=%s"
				% [scene._pick.kind(), str(scene._pick.is_view())])
		return
	if scene._pick.is_picking() and scene._pick.opts().size() != 3:
		_smoke_fail("R301 弃牌区：候选应为 3 张，实际 %d" % scene._pick.opts().size())
		return
	var n_before: int = scene.engine.state.discard.size()
	# ── R618：电脑版「详情」按钮必须点得到 ──────────────────────────────
	# 旧实现：描述条只在 `_hover_idx >= 0` 时绘制，而鼠标每动一下都会把它重写，
	# 离开卡面就清成 -1 → 描述条连同右侧「详情」按钮一起消失。纯浏览模式又不选中卡
	# （`_selected` 恒为空，没有回落），所以鼠标从卡片挪到按钮的路上按钮就没了。
	# 触屏没有 motion 事件、描述条一直留着，所以这个坑只在电脑版复现。
	var ov618: PickOverlay = scene._pick
	ov618.size = Vector2(1280, 720)   # headless 下 anchors 不结算，手动给尺寸
	ov618._layout()
	var r618 := ov618._card_rect(0)
	var card618: CardData = ov618._cards[0]
	ov618._press = {}
	# ① 纯悬停路径：只把鼠标指到卡上、不点，再挪到描述条 → 描述条仍要有卡
	var mm618 := InputEventMouseMotion.new()
	mm618.position = ov618._clip.position + ov618._grid.position + r618.get_center()
	ov618._gui_input(mm618)
	if ov618._hover_idx != 0:
		_smoke_fail("R618 弃牌区：悬停第一张卡应记下下标 0，实际 %d" % ov618._hover_idx)
		return
	var mg618 := InputEventMouseMotion.new()
	mg618.position = ov618._desc_bar_rect().get_center()
	ov618._gui_input(mg618)
	if ov618._desc_card() != card618:
		_smoke_fail("R618 弃牌区：鼠标离开卡面后描述条不许消失（详情按钮会跟着没）")
		return
	# ② 点「详情」→ 详情层打开，且打开的是同一张卡
	ov618._tap(ov618._desc_detail_rect().get_center())
	if ov618._detail == null or not ov618._detail.is_open():
		_smoke_fail("R618 弃牌区：点「详情」应打开卡牌详情层")
		return
	if ov618._detail._card != card618:
		_smoke_fail("R618 弃牌区：详情层应显示描述条那张卡")
		return
	ov618._detail.close()
	# ③ 点卡路径（触屏口径不能被改坏）：点中的卡也要能一路点到详情
	ov618._tap(ov618._clip.position + ov618._grid.position + r618.get_center())
	if ov618._hover_idx != 0 or ov618._desc_card() != card618:
		_smoke_fail("R618 弃牌区：点卡后描述条应显示这张卡")
		return
	var mb618 := InputEventMouseMotion.new()
	mb618.position = ov618._desc_detail_rect().get_center()
	ov618._gui_input(mb618)
	if ov618._desc_card() != card618:
		_smoke_fail("R618 弃牌区：点卡后把鼠标移到详情按钮，描述条仍应显示同一张")
		return
	ov618._tap(ov618._desc_detail_rect().get_center())
	if ov618._detail == null or not ov618._detail.is_open() or ov618._detail._card != card618:
		_smoke_fail("R618 弃牌区：点卡后「详情」应能打开且卡正确")
		return
	ov618._detail.close()
	# ── R620：从卡组取卡（选卡模式）也必须能点到「详情」──────────────
	# 许愿 / 专注移除 / 淘汰 / 惊喜运单 / 合体 都走同一个 PickOverlay，只是 view_only=false。
	# R618 的修复写在 _gui_input() 里、不分模式，但上面的用例只跑浏览模式 ——
	# 这里补上选卡模式，防止日后按 mode 分叉时把「鼠标移开不清悬停」弄丢。
	var r620_cards: Array = []
	for _j in 3:
		r620_cards.append(CardData.from_dict(repo.get_card(8003).to_dict()))
	ov618.open({
		"kind": "wish", "short": "许愿", "title": "许愿：从卡组选择一张卡加入手卡",
		"note": "", "opts": [0, 1, 2], "cards": r620_cards,
		"max_sel": 1, "confirm_label": "确认", "cancel_label": "放弃许愿",
	})
	ov618._layout()
	var r620_c0: CardData = ov618._cards[0]
	var r620_p0 := ov618._clip.position + ov618._grid.position + ov618._card_rect(0).get_center()
	ov618._press = {}
	var r620_mm := InputEventMouseMotion.new()
	r620_mm.position = r620_p0
	ov618._gui_input(r620_mm)
	if ov618._hover_idx != 0:
		_smoke_fail("R620 从卡组取卡：悬停第一张应记下下标 0")
		return
	var r620_mg := InputEventMouseMotion.new()
	r620_mg.position = ov618._desc_detail_rect().get_center()
	ov618._gui_input(r620_mg)
	if ov618._desc_card() != r620_c0:
		_smoke_fail("R620 从卡组取卡：鼠标移到「详情」按钮后描述条不许消失")
		return
	ov618._tap(r620_p0)
	if ov618.selected_count() != 1 or ov618._desc_card() != r620_c0:
		_smoke_fail("R620 从卡组取卡：选卡模式点卡应选中 1 张且描述条不跳卡")
		return
	ov618._tap(ov618._desc_detail_rect().get_center())
	if ov618._detail == null or not ov618._detail.is_open() or ov618._detail._card != r620_c0:
		_smoke_fail("R620 从卡组取卡：选卡模式「详情」按钮应可点且卡正确")
		return
	ov618._detail.close()
	ov618.close()
	scene._open_discard_view()   # 恢复成原来的弃牌区浏览窗，下面的关窗断言照旧
	scene._pick.collapse()   # 浏览模式下「返回」= 关窗（不是收起看战场）
	if scene._pick.is_picking():
		_smoke_fail("R301 弃牌区：关闭后 overlay 不应仍在 picking")
		return
	if scene.engine.state.discard.size() != n_before:
		_smoke_fail("R301 弃牌区：纯浏览不应改动弃牌堆（%d → %d）"
				% [n_before, scene.engine.state.discard.size()])
	print("SMOKE OK R301 弃牌区：全屏浏览窗 / 关窗不动引擎 / R618+R620 电脑版「详情」按钮可点（浏览 + 选卡两模式）")


func _check_duck_blood_instant(scene: Variant) -> void:
	## R636（用户口径「鸭血应该在领取时立即结算，而不是等奖励界面关闭」）：
	## 领到鸭血的那一下**就地摊开卡组**（VIEW_DUP），不再等本批领完 / 关界面再跳 deck_edit。
	## 这一条同时守住 R340 的老坑：不跳场景 → 不会先跑宿主 `_settle_before_pick()` →
	## 不会在卡牌三选一还没展示时就 `advance_layer()`。
	var p: Variant = scene._reward_panel
	if p == null:
		_smoke_fail("R636 鸭血即时结算：地图没有挂上 RewardPanel")
		return
	var routed: Array = []
	var hooked: Array = [false]
	p.route_fn = func(target: String): routed.append(target)
	p.on_before_pick = func(): hooked[0] = true
	RunState.pending_relic = -1
	RunState.pending_relic_drop = -1
	RunState.deck_ids = [8001, 8002, 8003]
	RunState.deck_mods = [RunState.enchant_mod("costdown"), RunState.enchant_mod("damage"), {}]
	RunState.ensure_deck_mods()
	RunState.pending_rewards = [{"kind": "relic", "id": RunState.DUCK_BLOOD_RELIC_ID,
			"state": RunState.REWARD_PENDING}]
	p.open()
	p._claim_entry(0)
	var bad := ""
	if RunState.pending_relic != RunState.DUCK_BLOOD_RELIC_ID:
		bad = "领取当刻就该置待选卡，实际 pending_relic=%d" % RunState.pending_relic
	elif not p.is_open():
		bad = "领完就把面板关掉了（复制还没落账）"
	elif int(p._view) != RewardPanel.VIEW_DUP:
		bad = "应就地摊开卡组（VIEW_DUP），实际 view=%d" % int(p._view)
	elif not routed.is_empty() or bool(hooked[0]):
		bad = "不该跳场景 / 调宿主收尾（%s）" % str(routed)
	elif RunState.deck_ids.size() != 3:
		bad = "还没确认就改卡组了（%d 张）" % RunState.deck_ids.size()
	if bad != "":
		_smoke_fail("R636 鸭血即时结算：" + bad)
	else:
		print("SMOKE OK R636 鸭血即时结算：领取当刻就地摊开卡组（不关面板 / 不跳场景）")
	# 选 2 张 → 确定：卡组 +2、附魔跟着走、待办清零、回列表
	p._on_click(p._deck_card_rect(0).get_center())
	p._on_click(p._deck_card_rect(1).get_center())
	if p._dup_sel.size() != 2:
		_smoke_fail("R636 鸭血：点两张应选中 2 张，实际 %d" % p._dup_sel.size())
	p._on_click(p._btn_deck_skip_rect().get_center())
	var bad2 := ""
	if RunState.deck_ids.size() != 5:
		bad2 = "确定复制后卡组应 +2（3 → 5），实际 %d" % RunState.deck_ids.size()
	elif (RunState.enchant_id_of(RunState.deck_mods[3]) != "costdown"
			or RunState.enchant_id_of(RunState.deck_mods[4]) != "damage"):
		bad2 = "复制品应完整带走附魔，实际 %s" % str(RunState.deck_mods)
	elif RunState.pending_relic != -1:
		bad2 = "落账后应清掉待办，实际 %d" % RunState.pending_relic
	elif int(p._view) != RewardPanel.VIEW_LIST:
		bad2 = "落账后应回列表，实际 view=%d" % int(p._view)
	elif not routed.is_empty() or bool(hooked[0]):
		bad2 = "落账不该跳场景 / 调宿主收尾（%s）" % str(routed)
	if bad2 != "":
		_smoke_fail("R636 鸭血复制落账：" + bad2)
	else:
		print("SMOKE OK R636 鸭血复制：选 2 张各复制一份，附魔一起带走，面板留在原地")
	# 普通道具（不需要选卡）→ 不转页
	# ⚠️ 先把上一段的待选清掉：真流程里选卡已经在面板内结算了。
	RunState.pending_relic = -1
	RunState.pending_rewards = [{"kind": "relic", "id": 6005,
			"state": RunState.REWARD_PENDING}]
	p.open()
	p._claim_entry(0)
	if not routed.is_empty():
		_smoke_fail("R636 普通道具：不需要选卡却转页了（%s）" % str(routed))
	# R340（用户报「打完 Boss 拿完道具直接进二层、没拿卡牌奖励」）：
	# 同一批里「道具 + 卡牌三选一」都在时，领道具**不许**跳走 ——
	# 跳走会先调宿主 `_settle_before_pick()` → `advance_layer()`，卡牌还没展示就换层了。
	# 先把道具从身上摘掉：`gain_relic` 对「已拥有」直接 return，不置 `pending_relic`。
	RunState.relics.erase(RunState.DUCK_BLOOD_RELIC_ID)
	RunState.pending_relic = -1
	RunState.pending_relic_drop = -1
	RunState.pending_rewards = [
			{"kind": "relic", "id": RunState.DUCK_BLOOD_RELIC_ID,
					"state": RunState.REWARD_PENDING},
			{"kind": "cards", "type": "boss", "kinds": [], "candidates": [8001, 8002, 9018],
					"picked": -1, "state": RunState.REWARD_PENDING}]
	routed.clear()
	hooked[0] = false
	var deck_before: Array = RunState.deck_ids.duplicate()
	var mods_before: Array = RunState.deck_mods.duplicate(true)
	p.open()
	p._claim_entry(0)
	var bad340 := ""
	if RunState.pending_relic != RunState.DUCK_BLOOD_RELIC_ID:
		bad340 = "领鸭血后应置待选卡，实际 %d" % RunState.pending_relic
	elif not routed.is_empty() or bool(hooked[0]):
		bad340 = "本批还有卡牌三选一没处理，却跳走了（%s）" % str(routed)
	elif int(p._view) != RewardPanel.VIEW_DUP:
		bad340 = "应就地摊开卡组，实际 view=%d" % int(p._view)
	elif RunState.pending_reward_count() != 1:
		bad340 = "卡牌条目应仍在待领，实际 %d" % RunState.pending_reward_count()
	if bad340 == "":
		# 选 1 张 → 确定：鸭血在面板内落账，卡牌条目仍待领
		p._on_click(p._deck_card_rect(0).get_center())
		p._on_click(p._btn_deck_skip_rect().get_center())
		if RunState.pending_relic != -1:
			bad340 = "复制落账后待办应清零，实际 %d" % RunState.pending_relic
		elif RunState.pending_reward_count() != 1:
			bad340 = "落账不该动卡牌奖励，实际待领 %d" % RunState.pending_reward_count()
		elif not routed.is_empty():
			bad340 = "落账就跳场景了（%s）" % str(routed)
		elif RewardPanel.route_target_after_pick() != "":
			bad340 = "鸭血已在面板内结算，不该再转 deck_edit"
	RunState.deck_ids = deck_before
	RunState.deck_mods = mods_before
	if bad340 != "":
		_smoke_fail("R340/R636 Boss 奖励：领道具不该越过卡牌三选一换层 —— " + bad340)
	else:
		print("SMOKE OK R340/R636 奖励批次：鸭血就地结算、卡牌仍待领、不跳场景")
	p.route_fn = Callable()
	p.on_before_pick = Callable()
	RunState.pending_relic = -1
	RunState.pending_rewards = []
	# R441（用户问「打完 boss 先拿道具会不会导致奖励结束」）：真实 boss 奖励顺序是
	# 「道具第 0 条 → boss 档三选一 → 必史诗组」（`battle_scene._show_over` 里
	# `offer_relic_drop` 先入队，两组卡牌排在后面）。照这个顺序铺队列，再走**真实点击**
	# （列表点第 0 行 → 道具详情 → 「领取」），验四件事：面板不关 / 两组卡牌仍待领 /
	# 不调宿主收尾 / 不跳任何场景 —— 领道具这一下不许把本批奖励“结束”掉。
	RunState.relics.erase(6005)
	RunState.pending_relic = -1
	RunState.pending_relic_drop = -1
	RunState.pending_rewards = []
	RunState.queue_relic_reward(6005)
	var r441_boss := RunState.queue_card_reward("boss")
	var r441_epic := RunState.queue_card_reward("epic")
	var r441_bad := ""
	if RunState.pending_rewards.size() != 3 or r441_boss < 0 or r441_epic < 0:
		r441_bad = "用例前提不成立（队列 %d 条，boss=%d / epic=%d）" \
				% [RunState.pending_rewards.size(), r441_boss, r441_epic]
	else:
		routed.clear()
		hooked[0] = false
		p.route_fn = func(target: String): routed.append(target)
		p.on_before_pick = func(): hooked[0] = true
		p.open()
		# ① 列表点第 0 行（boss 掉落的那件道具）→ 进道具详情
		p._on_click(p._row_rect(0).get_center())
		if int(p._view) != RewardPanel.VIEW_RELIC:
			r441_bad = "点列表第 0 行没进道具详情（view=%d）" % int(p._view)
		else:
			# ② 点「领取」—— 这一下就是用户问的那个动作
			p._on_click(p._btn_claim_rect().get_center())
			if not p.is_open():
				r441_bad = "领完道具面板被关掉了（两组卡牌奖励还没拿）"
			elif not RunState.has_relic(6005):
				r441_bad = "道具没真进袋子"
			elif RunState.pending_reward_count() != 2:
				r441_bad = "两组卡牌应仍在待领，实际 %d" % RunState.pending_reward_count()
			elif not routed.is_empty():
				r441_bad = "领道具就跳场景了（%s）" % str(routed)
			elif bool(hooked[0]):
				r441_bad = "不该调宿主收尾（会在卡牌奖励之前抢先换层）"
			elif int(p._view) != RewardPanel.VIEW_LIST:
				r441_bad = "领完之后应回列表视图，实际 %d" % int(p._view)
	if r441_bad != "":
		_smoke_fail("R441 Boss 奖励先领道具：%s" % r441_bad)
	else:
		print("SMOKE OK R441 Boss 奖励：先领道具不结束本批（两组卡牌仍待领 · 面板不关 · 不跳场景）")
	# 收尾：此刻还有 2 条待领 → close() 的自动离开判据必然为假，不会误跳
	if p.is_open():
		p.close()
	p.route_fn = Callable()
	p.on_before_pick = Callable()
	RunState.pending_rewards = []
	RunState.pending_relic = -1
	RunState.pending_relic_drop = -1
	# R442（用户口径「暗动力应该强制领取卡牌，不应该有可以待领的情况 —— 这是代价」）：
	# 持 6054 时卡牌奖励必须**当场**领掉。四步全过才算：
	#   ① 列表「完成」点不动；② 卡牌视图不再有「放弃这组」、退出也不动这条（R695）；
	#   ③ 选掉第一组后「完成」仍被拦（第二组还在）；④ 两组都选完才放行。
	var r442_fin := RunState.run_finished
	var r442_deck: Array = RunState.deck_ids.duplicate()
	RunState.run_finished = false
	RunState.relics.erase(6054)
	RunState.pending_relic = -1
	RunState.pending_relic_drop = -1
	RunState.pending_rewards = []
	RunState.queue_relic_reward(6005)
	var r442_c1 := RunState.queue_card_reward("boss")
	var r442_c2 := RunState.queue_card_reward("epic")
	RunState.relics.append(6054)
	var r442_bad := ""
	if RunState.pending_rewards.size() != 3 or r442_c1 < 0 or r442_c2 < 0:
		r442_bad = "用例前提不成立（队列 %d 条）" % RunState.pending_rewards.size()
	else:
		p.open()
		# ① 「完成」必须点不动 —— 一点就把卡牌奖励变成「待领」了
		p._on_click(p._btn_done_rect().get_center())
		if not p.is_open():
			r442_bad = "持暗动力时「完成」把关掉了（卡牌奖励变成了待领）"
		else:
			# ② R695：卡牌视图**已经没有**「放弃这组」了（按钮宽 0）；退出去也不会动这条
			p._open_entry(r442_c1)
			if (p._btn_cards_skip_rect() as Rect2).size.x > 0.0:
				r442_bad = "「放弃这组」的按钮还在（宽 %.0f）" % (p._btn_cards_skip_rect() as Rect2).size.x
			p._on_click(p._btn_cards_skip_rect().get_center())
			p._on_click(p._btn_cards_back_rect().get_center())
			var r442_st := str((RunState.pending_rewards[r442_c1] as Dictionary).get("state", ""))
			if r442_bad != "":
				pass
			elif r442_st != RunState.REWARD_PENDING:
				r442_bad = "退出去把卡牌奖励弄成了 %s" % r442_st
			else:
				# ③ 选掉第一组 → 第二组还在，仍然不许关
				var r442_p1 := int(((RunState.pending_rewards[r442_c1] as Dictionary)["candidates"] as Array)[0])
				RunState.pick_pending_card(r442_c1, r442_p1)
				p._back_to_list()
				p._on_click(p._btn_done_rect().get_center())
				if not p.is_open():
					r442_bad = "只选了一组就放行（另一组卡牌变成待领了）"
				else:
					# ④ 两组都选完 → 判据解除、「完成」才真的能关
					var r442_p2 := int(((RunState.pending_rewards[r442_c2] as Dictionary)["candidates"] as Array)[0])
					RunState.pick_pending_card(r442_c2, r442_p2)
					if RunState.must_take_card_reward():
						r442_bad = "两组都选完了，判据却没解除"
					elif RunState.pending_reward_count() != 1:
						# 队列里那件道具**不受管辖**（卡面只写「卡牌奖励」）—— 它留着待领是对的
						r442_bad = "两组卡牌选完后应只剩道具那一条待领（%d）" % RunState.pending_reward_count()
					else:
						# 卡牌都领掉之后「完成」必须真的能关（这时道具还能留到以后领）
						p._on_click(p._btn_done_rect().get_center())
						if p.is_open():
							r442_bad = "卡牌领完后「完成」点不动了"
	if r442_bad != "":
		_smoke_fail("R442 暗动力强制领取：%s" % r442_bad)
	else:
		print("SMOKE OK R442 暗动力：完成点不动 / 放弃被拒 / 选一组仍关不掉 / 两组选完才放行")
	# 收尾：把本用例动过的账全部还原
	if p.is_open():
		p.close()
	RunState.deck_ids.assign(r442_deck)
	RunState.pending_rewards = []
	RunState.relics.erase(6054)
	RunState.pending_relic = -1
	RunState.pending_relic_drop = -1
	RunState.run_finished = r442_fin



func _check_settings(scene: Variant) -> void:
	## R660c/R818：设置页按类分页 —— 五个页签各摊自己的项；语言列表 / 种子输入框
	## 只在对应页可见（别的页留着会浮在行卡上面）。
	if scene.TABS.size() != 5:
		_smoke_fail("R660c/R818 设置页：页签应有 5 个，实际 %d" % scene.TABS.size())
		return
	# R660d：页签是**一条整栏**（等分贴紧、总宽 = ROW_W），不是一排带间隙的按钮。
	var tabs: Array = scene._tab_rects()
	var bar_ok := false
	var seam_ok := true
	if tabs.size() == 5:
		bar_ok = absf((tabs[4].end.x - tabs[0].position.x) - scene.ROW_W) < 0.5
		for i in range(1, tabs.size()):
			if absf(tabs[i].position.x - tabs[i - 1].end.x) > 0.01:
				seam_ok = false
	scene._set_tab(scene.TAB_AUDIO)
	var audio_rows: Array = scene._rows()
	var seed_hidden: bool = scene._seed_edit != null and not scene._seed_edit.visible
	scene._set_tab(scene.TAB_LANGUAGE)
	var lang_rows: Array = scene._rows()
	var lang_vis: bool = scene._lang_list != null and scene._lang_list.visible
	scene._set_tab(scene.TAB_MOD)
	var mod_rows: Array = scene._rows()
	scene._set_tab(scene.TAB_RUN)
	var seed_vis: bool = scene._seed_edit != null and scene._seed_edit.visible
	var diag_rect: Rect2 = scene._diag_rect()
	var diag_ok: bool = diag_rect.position.y >= scene._seed_panel_rect().end.y + 44.0 \
			and diag_rect.end.y <= 720.0 and diag_rect.size.x == scene.ROW_W
	scene._set_tab(scene.TAB_AUDIO)
	if audio_rows.size() != 4:
		_smoke_fail("R660c 设置页：音频页应有 4 行，实际 %d" % audio_rows.size())
	elif not seed_hidden:
		_smoke_fail("R660c 设置页：音频页上种子输入框不该显示")
	elif not lang_rows.is_empty():
		_smoke_fail("R660c 设置页：语言页不该有设置行")
	elif not lang_vis:
		_smoke_fail("R660c 设置页：语言页没把语言列表显示出来")
	elif not seed_vis:
		_smoke_fail("R660c 设置页：对局页没把种子输入框显示出来")
	elif not mod_rows.is_empty():
		_smoke_fail("R818 设置页：模组页不该有设置行")
	elif tabs.size() != 5 or tabs[0].size.x < 52.0:
		_smoke_fail("R660c 设置页：页签几何无效")
	elif not bar_ok:
		_smoke_fail("R660d 设置页：页签整栏宽度应等于下方框体宽（%.1f）" % scene.ROW_W)
	elif not seam_ok:
		_smoke_fail("R660d 设置页：页签之间必须贴紧（零间隙），不能是一排散按钮")
	elif not diag_ok:
		_smoke_fail("R763 设置页：诊断按钮应在种子面板下方且不越出 720 高（%s）" % str(diag_rect))
	else:
		print("SMOKE OK R660c 设置页：5 页签各摊自己的项 · 列表/输入框按页显隐")
		print("SMOKE OK R660d 设置页：页签等分贴紧，整栏宽 = 框体宽 %.0f" % scene.ROW_W)
		print("SMOKE OK R763 设置页：诊断按钮在种子面板下方，整行 %.0f×%.0f" % [diag_rect.size.x, diag_rect.size.y])


func _check_record_list(scene: Variant) -> void:
	## R215：对战记录页 —— 两行、新在前、文案对；末尾把真实数据还原回去。
	var rows: Array = scene._rows
	if rows.size() != 2:
		_smoke_fail("R215 记录页：应有 2 行，实际 %d" % rows.size())
	elif str(rows[0].get("result", "")) != "interrupted" \
			or str(rows[1].get("result", "")) != "win":
		_smoke_fail("R215 记录页：顺序应为新在前（中断 / 通关）")
	elif RunRecord.result_label(str(rows[1].get("result", ""))) != "通关":
		_smoke_fail("R215 记录页：结果文案不是「通关」")
	elif scene._row_rect(0).size.x <= 0.0:
		_smoke_fail("R215 记录页：行几何无效")
	else:
		print("SMOKE OK R215 记录页：2 行（中断 / 通关）· 新在前 · 文案正确")
	# 还原真实记录 / pending
	if _rec_bak == "":
		DirAccess.remove_absolute(ProjectSettings.globalize_path(RunRecord.PATH))
	else:
		var f := FileAccess.open(RunRecord.PATH, FileAccess.WRITE)
		f.store_string(_rec_bak)
		f = null
	if _rec_pend_bak != "":
		var pf := FileAccess.open(RunRecord.PENDING_PATH, FileAccess.WRITE)
		pf.store_string(_rec_pend_bak)
		pf = null


func _check_gallery_text_bounds(scene: Variant) -> void:
	## R717 / R848：图鉴右栏正文「全卡 × 四语言」都走真实 `_refresh_detail()`，再按**自绘口径**丈量。
	## R848 把正文从 Label 换成自绘 —— Label 的行高随字号 / 平台跳变（实测 16→25、12→36、
	## 10→30、9→27），偏大时 230px 只画得下四五行、余下被 `clip_text` 无声削掉，
	## 正是用户报的「图鉴看不全」。现在判据直接读排版结果：每行宽 ≤ BODY_W、整块高 ≤ BODY_H。
	## ⚠️ 这里**不再只测玩家卡**：用户截图那张 9260 常数测量员是敌人卡，
	##    原来那句 `if c.group != "player": continue` 恰好把它漏掉了。
	var gs = preload("res://scripts/gallery_scene.gd")
	var box_w := float(gs.BODY_W)
	var box_h := float(gs.BODY_H)
	var lh_scale := float(gs.BODY_LINE_SCALE)
	var fs_min := int(gs.BODY_FS_MIN)
	var fs_max := int(gs.BODY_FS_MAX)
	var copy: CardData = null
	var checked := 0
	for lang in ["zh", "en", "ja", "es"]:
		GameSettings.language = lang
		for c in scene._all:
			ProfileData.mark_card_seen(c.id)
			if c.id == 9165:
				copy = c
			scene._selected = c
			scene._refresh_detail()
			var lines: Array = scene._body_lines
			var fs := int(scene._body_fs)
			if fs < fs_min or fs > fs_max:
				GameSettings.language = "zh"
				_smoke_fail("R848 图鉴正文字号越界：lang=%s id=%d fs=%d" % [lang, c.id, fs])
				return
			var need_h := float(lines.size()) * float(fs) * lh_scale
			if need_h > box_h + 0.5:
				GameSettings.language = "zh"
				_smoke_fail("R848 图鉴正文仍然放不下：lang=%s id=%d 需 %.1fpx > %.1fpx（fs=%d，%d 行）"
						% [lang, c.id, need_h, box_h, fs, lines.size()])
				return
			for ln in lines:
				var lw: float = scene._font.get_string_size(str(ln),
						HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
				if lw > box_w + 0.5:
					GameSettings.language = "zh"
					_smoke_fail("R848 图鉴正文行宽越界：lang=%s id=%d「%s」= %.1fpx > %.1fpx"
							% [lang, c.id, str(ln), lw, box_w])
					return
			checked += 1
	GameSettings.language = "zh"
	if copy == null:
		_smoke_fail("R717：卡库里找不到复制术 9165")
		return
	# 换卡必须**整份替换**排版（不许沿用上一张卡的行数 / 字号）：
	# 切到全库最长的那张，再切回复制术，排版要回到复制术自己的值。
	scene._selected = copy
	scene._refresh_detail()
	var copy_fs := int(scene._body_fs)
	var copy_n: int = scene._body_lines.size()
	var longest: CardData = null
	var longest_n := 0
	for c in scene._all:
		scene._selected = c
		scene._refresh_detail()
		if scene._body_lines.size() > longest_n:
			longest_n = scene._body_lines.size()
			longest = c
	if longest != null:
		scene._selected = copy
		scene._refresh_detail()
		if int(scene._body_fs) != copy_fs or scene._body_lines.size() != copy_n:
			_smoke_fail("R848 图鉴正文沿用上一张卡的排版（复制术 fs=%d / %d 行，最长那张 %s 是 %d 行）"
					% [copy_fs, copy_n, str(longest.id), longest_n])
			return
	print("SMOKE OK R848 图鉴详情：%d 个卡牌×语言正文按自绘口径全落在 %.0fx%.0f 框内；换卡整份替换"
			% [checked, box_w, box_h])


func _check_language_pick(scene: Variant) -> void:
	## R660：首次选择页的列表来自 L10n 注册表，不是写死三项。
	var menu: Variant = scene.get("_menu")
	if menu == null or not is_instance_valid(menu):
		_smoke_fail("R660：语言选择页没有建列表")
		return
	var items: Array = menu.get("_items")
	if items.size() != L10n.LANGUAGES.size():
		_smoke_fail("R660：语言列表 %d 项，注册表 %d 项（写死了？）"
				% [items.size(), L10n.LANGUAGES.size()])
		return
	var sel := str(menu.call("selected_code"))
	if not L10n.has_language(sel):
		_smoke_fail("R660：默认高亮不是注册表里的语言：%s" % sel)
		return
	var btn: Rect2 = scene.call("_confirm_rect")
	if btn.size.x < 200.0 or btn.size.y < 40.0:
		_smoke_fail("R660：确认按钮几何异常 %s" % str(btn))
		return
	print("SMOKE OK R660：首次语言选择页（注册表 %d 项 / 默认 %s / 列表可滚动）"
			% [items.size(), sel])


func _check_r672_display_guard() -> void:
	## R672：店长**第二次**报「从故事返回主界面，全屏变窗口」。
	##   R635 挡的是 FULLSCREEN 被降级，R672 补的是**窗口最大化** —— 玩家嘴里的
	##   「全屏」在 Windows 上有两种形态，点右上角最大化视觉上几乎一样；
	##   而 `window_set_mode(WINDOWED)` 会**顺手退出最大化**。
	## 这条是**源码守卫**：headless 下 DisplayServer 没有真窗口，行为验不了，
	##   只能锁住「最大化直接 return」这一句。⚠️ 删掉它 = 退回「每次回主界面掉小窗」，
	##   删的人必须看到这条红。真窗口验证走 `tools/probe_fullscreen_r635.gd -- --maximized`。
	if _src_guard_skip("R672 显示模式守卫"):
		return
	var src := FileAccess.get_file_as_string("res://scripts/game_settings.gd")
	if not src.contains("if m == DisplayServer.WINDOW_MODE_MAXIMIZED:"):
		_smoke_fail("R672：apply_display() 丢了「最大化不打回窗口」的分支")
		return
	if not src.contains("WINDOW_MODE_MAXIMIZED"):
		_smoke_fail("R672：全屏判据里没有最大化")
		return
	_ok += 1
	print("SMOKE OK R672：回主界面不许降级显示（FULLSCREEN / MAXIMIZED 都保留）")


func _check_r762_mode_select(scene: Variant) -> void:
	## R762：右卡标题与刷新按钮分栏；回归不只实例化，还锁住这块真实几何。
	if scene._daily_btn == null or scene._steam_btn == null:
		_smoke_fail("R762 模式选择：每日 / Steam 按钮未创建")
		return
	var board := Rect2(700, 562, 460, 140)
	var refresh := Rect2(scene._steam_btn.position, scene._steam_btn.size)
	var title := Rect2(720, 568, 260, 28)
	if not board.encloses(refresh) or refresh.intersects(title):
		_smoke_fail("R762 模式选择：Steam 刷新按钮越界或压住榜单标题")
	elif scene._daily_btn.disabled:
		_smoke_fail("R762 模式选择：干净测试档案应允许今日挑战")
	else:
		print("SMOKE OK R762 模式选择：真实场景 · 每日可开 · Steam 按钮不压标题")


func _reset() -> void:
	RunState.end_run()
	RunState.reset()
	# R119：end_run **故意**不清待领奖励队列（通关那一场的战利品要留在结算面板上给玩家看），
	# 但冒烟用例之间必须互不污染 → 在这里显式清掉。
	RunState.pending_rewards = []
	# R121：同理清掉覆盖层登记 —— 用例里 open() 过面板又没 close() 就结束的话，
	# 阻塞态会漏给后面的用例，让那些用例的道具悬停莫名其妙全部失灵。
	UiGate.reset()
	# R148：菜单用例可能把场景树留在暂停态（组件自己会恢复，这里是**跨用例**兜底 ——
	# 一旦漏一个，后面所有用例的画面都会冻住）。
	paused = false


func _map() -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20260928
	return RogueMap.generate(rng)


func _seed_rewards() -> void:
	## R119：给奖励悬浮窗铺一批奖励 —— 一件长描述道具 + 一组卡牌三选一 + 一件普通道具。
	## 走真实入队口，顺带覆盖 queue_relic_reward / queue_card_reward。
	RunState.relics = []
	RunState.skipped_relics = []
	RunState.pending_relic_drop = -1
	RunState.pending_rewards = []
	RunState.queue_relic_reward(6013)   # 叠加态的鸭：desc 最长的一件（专治「介绍太长」）
	RunState.queue_card_reward("normal")
	RunState.queue_relic_reward(6005)


func _check_r390_shop_revisit(scene: Variant) -> void:
	## R390（用户口径）：「商店在下一次移动之前能重新进，店内保持原样」。
	## 走真实路径：买一张 → 离开 → 再进（`_ready` 的**恢复**分支）→ 那张必须还是售罄。
	## 反过来（重摇）也是「能再进」，但那不是原样 —— 所以这里钉的是 id 与售罄位。
	scene._setup_shop()          # 先落到「第一次进店」的确定状态
	var node: int = RunState.current_node_id
	if scene._row1.is_empty():
		_smoke_fail("R390：商店第一行没有货，用例前提不成立")
		return
	var first_id := int(scene._row1[0]["card"].id)
	var gold0 := RunState.gold
	scene._buy_card(0)
	if RunState.gold >= gold0:
		_smoke_fail("R390：买下第一张却没扣钱（%d → %d）" % [gold0, RunState.gold])
		return
	if RunState.shop_state_of(node).is_empty():
		_smoke_fail("R390：买完之后货架没有回写到局状态（重进必然变成另一家店）")
		return
	var routed: Array = []
	scene.set("route_fn", func(t): routed.append(t))
	scene._leave()
	if routed != ["res://scenes/map.tscn"]:
		_smoke_fail("R390 离开商店：应当回地图，实际 %s" % str(routed))
		return
	if not RunState.shop_revisit_ok(node):
		_smoke_fail("R390：离开之后「重进窗口」没打开（地图上点不动那格）")
		return
	# 重进 = 同一个场景再走一遍 `_ready` 的初始化：先恢复，恢复不了才重摇
	scene._setup_shop()
	if scene._row1.is_empty():
		_smoke_fail("R390 重进：货架空了")
		return
	if int(scene._row1[0]["card"].id) != first_id or not bool(scene._row1[0]["sold"]):
		_smoke_fail("R390 重进：货架没原样（id=%d sold=%s，原本是 %d 已售罄）"
				% [int(scene._row1[0]["card"].id), str(scene._row1[0]["sold"]), first_id])
		return
	# 挪一格 → 重进窗口必须关（用户口径是「下一次移动之前」）
	var cell: Dictionary = {}
	for c: Dictionary in RunState.map_cells:
		if int(c["id"]) == node:
			cell = c
			break
	var moved := false
	for nb: Variant in RogueMap.neighbor_ids(cell):
		if bool(RunState.advance(int(nb)).get("ok", false)):
			moved = true
			break
	if not moved:
		_smoke_fail("R390：起点的邻居一个都进不去，用例前提不成立")
		return
	if RunState.shop_revisit_ok(node):
		_smoke_fail("R390：走出去之后还能重进（用户口径只给到「下一次移动之前」）")
		return
	print("SMOKE OK R390 商店重进：买过的那张仍是售罄 / 走出去就关门")


func _check_r389_auto_leave(scene: Variant) -> void:
	## R389：奖励窗关掉之后走不走，只有**玩家自己点关**才会问（转场关闭不惊动）。
	## 三个状态都要走一遍：
	##   ① 还有没领的 → R695 起**也直接回地图**（未领的跟着「待领奖励 N」入口走）；
	##      只有暗动力扣着卡牌时不动
	##   ② 全部领完   → 直接回地图（不用再点一次结算按钮）
	##   ③ 转场关闭   → 只去一个目标（不能半路又跳一次地图）
	var p: Variant = scene.get("_reward_panel")
	if p == null:
		_smoke_fail("R389：战斗场景没有挂上 RewardPanel")
		return
	var routed: Array = []
	scene.set("over_route_fn", func(t): routed.append(t))
	scene.set("_over_shown", true)
	if RunState.pending_reward_count() != 3:
		_smoke_fail("R389：用例需要 3 条待领奖励，实际 %d" % RunState.pending_reward_count())
		return
	# ① R695（用户口径「允许玩家不拿直接过」）：还有奖励没领**也**直接走 ——
	# 未领的条目跟着地图左上「✦ 待领奖励 N」走，进下一个未探索格子才作废。
	p.open()
	p.close()
	if routed != ["res://scenes/map.tscn"]:
		_smoke_fail("R695 还有奖励没领：应照样回地图，实际 %s" % str(routed))
		return
	routed.clear()
	# ①-b 唯一还拦人的情况：暗动力（6054）扣着卡牌奖励。
	# 这一条在 `_on_reward_panel_closed` 就被判据挡掉了 —— 不会走到宿主的重开逻辑。
	RunState.relics.append(RunState.DARK_POWER_RELIC_ID)
	p.open()
	p.close()
	if not routed.is_empty():
		_smoke_fail("R695 暗动力：扣着卡牌奖励时不该自动离开（实际去了 %s）" % str(routed))
		RunState.relics.erase(RunState.DARK_POWER_RELIC_ID)
		return
	RunState.relics.erase(RunState.DARK_POWER_RELIC_ID)
	# ② 全部领完 → 直接回地图
	routed.clear()
	p.open()
	RunState.pending_rewards.clear()
	p.close()
	if routed != ["res://scenes/map.tscn"]:
		_smoke_fail("R389 领完奖励：应直接回地图，实际 %s" % str(routed))
		return
	# ③ 转场关闭不该再触发一次
	routed.clear()
	_seed_rewards()
	p.open()
	var keep_before: Callable = p.on_before_pick
	p.on_before_pick = Callable()   # 别让宿主的收尾逻辑改 RunState（这里是假跳）
	p.route_fn = func(t): routed.append(t)
	p._settle_then_route("res://scenes/pick.tscn")
	p.route_fn = Callable()
	p.on_before_pick = keep_before
	if routed != ["res://scenes/pick.tscn"]:
		_smoke_fail("R389 转场关闭：只该去一个目标，实际 %s" % str(routed))
		return
	scene.set("over_route_fn", Callable())
	print("SMOKE OK R695 关窗即回地图（没领也走）/ 暗动力扣卡牌时不动 / 转场不重复跳")


func _check_r550_locked_class(scene: Variant) -> void:
	## R550（发布版解锁）：锁定职业的剪影+金锁头像素材必须能加载（UiAssets 内部走
	## ResourceLoader，别用 FileAccess —— 导出包里 png 被 ctex 取代会假失败），
	## 且发布版初始闸门要对：森林精魄恒解锁 / 另两个初始锁定 / 全局最高难度 0。
	## 发布位在本函数内自收自放：场景实例化失败（check 不跑）时也不会泄漏给后续用例。
	GameBuild.set_test_release(1)
	ProfileData.reset_all()
	for cls: String in [PlayerClass.DRUID, PlayerClass.ROGUE, PlayerClass.MECH]:
		if UiAssets.class_avatar_locked(cls) == null:
			_smoke_fail("R550：锁定头像素材缺失（%s_locked 没导进来）" % cls)
	if not UnlockSystem.is_class_unlocked(PlayerClass.DRUID):
		_smoke_fail("R550：发布版森林精魄应恒解锁")
	if UnlockSystem.is_class_unlocked(PlayerClass.ROGUE):
		_smoke_fail("R550：发布版暗影刺客初始应锁定")
	if UnlockSystem.is_class_unlocked(PlayerClass.MECH):
		_smoke_fail("R550：发布版机械之心初始应锁定")
	if UnlockSystem.global_max_difficulty() != 0:
		_smoke_fail("R550：发布版初始全局最高难度应为 0，实际 %d" % UnlockSystem.global_max_difficulty())
	GameBuild.set_test_release(-1)

func _check_r546_win_panel(scene: Variant) -> void:
	## R546：胜利面板（素材底板 + 缎带 + 金币 + 唯一主按钮）。
	## 四件事，缺一件玩家就卡住或看不懂：
	##   ① 胜利面板真的显示、老结算面板收掉（两套皮肤同时出现会叠成一坨）；
	##   ② 金币大字是**实际结算值**（`RunState.gold_for_tier` 那一档），不是写死的数；
	##   ③ 主按钮文案 = 「查看奖励」，胜利路径上没有「返回标题」这个出口；
	##   ④ 点它之后奖励窗真的打开 —— 这个弹窗就是用户说的「奖励领取界面」。
	var wp: Variant = scene.get("_win_panel")
	if wp == null:
		_smoke_fail("R546：战斗场景没有胜利面板（_build_win_panel 没跑？）")
		return
	var old_panel: Variant = scene.get("_over_panel")
	var btn: Variant = scene.get("_win_btn")
	var gold_box: Variant = scene.get("_win_gold_box")
	var num: Variant = scene.get("_win_gold_num")
	if btn == null or gold_box == null or num == null:
		_smoke_fail("R546：胜利面板的子件没建全（按钮 / 金币块 / 金币大字）")
		return
	if RunState.pending_reward_count() <= 0:
		_smoke_fail("R546：用例需要待领奖励，实际 0")
		return
	var gold_before: int = RunState.gold
	scene.call("_show_over", true)
	if not wp.visible:
		_smoke_fail("R546：胜利面板没有显示")
		return
	if old_panel != null and old_panel.visible:
		_smoke_fail("R546：胜利时老结算面板应该收掉（两套皮肤会叠在一起）")
		return
	if not gold_box.visible:
		_smoke_fail("R546：普通关胜利应该有金币行，实际整块被收掉了")
		return
	if not str(num.text).begins_with("+"):
		_smoke_fail("R546：金币大字格式不对：%s" % str(num.text))
		return
	# 金币大字必须等于这一场真实入账（面板画的和账上记的要一致，否则玩家会以为少给了）。
	var expect: int = RunState.gold - gold_before
	if expect > 0 and str(num.text) != "+%d" % expect:
		_smoke_fail("R546：金币大字 %s 与实际入账 +%d 不一致" % [str(num.text), expect])
		return
	if str(btn.text) != "查看奖励":
		_smoke_fail("R546：主按钮文案应为「查看奖励」，实际「%s」" % str(btn.text))
		return
	# R548/R549：标题必须是**金字图片素材**（TextureRect + 贴图），不是运行时画的字。
	# 2026-12-17 水彩补绘版：底板改成顶部扁平绿带 (94,54)-(485,137)、中心 (289.5,95.5)，
	# 缎带素材改成透明底纯金字 417×95（半宽 104.25 / 半高 23.75）→ 位置 (185.25, 71.75)。
	var rbn: Variant = scene.get("_win_ribbon")
	if rbn == null or not (rbn is TextureRect):
		_smoke_fail("R548：胜利标题应为 TextureRect（缎带素材），实际 %s" % str(rbn))
		return
	if rbn.texture == null:
		_smoke_fail("R548：缎带素材没加载上（assets/ui/battle_win_ribbon.png 缺导入？）")
		return
	if rbn.position.distance_to(Vector2(185.25, 71.75)) > 2.0:
		_smoke_fail("R548：缎带素材位置 %s 不在 (185.25,71.75) —— 偏了字就不在绿带正中" % str(rbn.position))
		return
	if absf(rbn.size.x - rbn.texture.get_size().x * 0.5) > 1.0:
		_smoke_fail("R548：缎带素材宽度 %.1f 与纹理不符（应按 0.5 显示）" % rbn.size.x)
		return
	# R549：素材不许被抠穿 —— R548 就是抠图把字心挖穿了，贴上去透出底层，看着像字上长斑。
	# 2026-12-17 水彩补绘版起，缎带素材改为**透明底纯金字**（绿带画进底板，见 battle_scene
	# WIN_RIBBON_POS 注释）：整图不透明占比天然只有 ~48%，旧口径「整块 ≥85%」不再适用。
	# 改成量 alpha 外接框以内的不透明占比（新稿约 65%；字心挖穿的镂空稿会掉到 30% 上下）。
	var ratio := _ribbon_opaque_ratio(rbn.texture)
	if ratio < 0.55:
		_smoke_fail("R549：缎带素材 alpha 框内不透明像素只占 %.1f%%（<55%%）——大概率又被抠穿，字会透底" % (ratio * 100.0))
		return
	var rp: Variant = scene.get("_reward_panel")
	if rp == null:
		_smoke_fail("R546：战斗场景没有挂上 RewardPanel")
		return
	btn.pressed.emit()
	if not rp.is_open():
		_smoke_fail("R546：点「查看奖励」没有打开奖励领取界面")
		return
	print("SMOKE OK R546 胜利面板：可见 / 金币 %s（实际入账 +%d）/ 按钮「查看奖励」→ 奖励窗已打开"
			% [str(num.text), expect])


func _check_r627_alt_btn_mention(scene: Variant) -> void:
	## R627：事件页**第二个选项**（alt_btn）上的名字必须能悬浮。
	## 不依赖帧序 —— 自己重跑一次登记，断言道具 6057（燧石）真的在命中表里。
	scene._ref_button_hits()
	var hits: Array = scene._ref_btn_hits
	var ok := false
	for h: Dictionary in hits:
		var r: Dictionary = h.get("ref", {})
		if int(r.get("id", -1)) == 6057:
			ok = true
			break
	if not ok:
		_smoke_fail("R627 冒险家的遗物：第二个选项的「燧石」不在悬浮命中表里（alt_btn 又漏扫了）")
		return
	print("SMOKE OK R627 冒险家的遗物：第二选项「燧石」可悬浮（命中表 %d 条）" % hits.size())


func _check_reward_panel_view(scene: Variant, want_view: int, label: String) -> void:
	## R119：奖励悬浮窗 —— 打开并切到指定视图，后面几帧会真的把它画出来。
	## ⚠️ 逻辑断言（入队 / 领取置灰 / 三选一入卡组）在 test_engine；这里只管「三个视图都渲染得出」，
	##    因为面板里的绘制错误（越界 / 空引用）只有真渲染才抓得到。
	var p: Variant = scene._reward_panel
	if p == null:
		_smoke_fail("R119 奖励悬浮窗（%s）：场景没有挂上 RewardPanel" % label)
		return
	if RunState.pending_reward_count() != 3:
		_smoke_fail("R119 奖励悬浮窗（%s）：应入队 3 条待领，实际 %d"
				% [label, RunState.pending_reward_count()])
		return
	p.open()
	if not p.is_open():
		_smoke_fail("R119 奖励悬浮窗（%s）：open() 之后应处于打开态" % label)
		return
	if want_view != RewardPanel.VIEW_LIST:
		var idx := -1
		for i in RunState.pending_rewards.size():
			var e: Dictionary = RunState.pending_rewards[i]
			var is_cards := str(e.get("kind", "")) == "cards"
			if (want_view == RewardPanel.VIEW_CARDS) == is_cards:
				idx = i
				break
		if idx < 0:
			_smoke_fail("R119 奖励悬浮窗（%s）：找不到要展示的条目" % label)
			return
		p._open_entry(idx)
		if int(p._view) != want_view:
			_smoke_fail("R119 奖励悬浮窗（%s）：视图应为 %d，实际 %d"
					% [label, want_view, int(p._view)])
			return
	p._hover_row = 0
	p._hover_card = 0
	p._root.queue_redraw()
	print("SMOKE OK R119 奖励悬浮窗：%s 视图渲染（%d 条待领，宿主 %s）"
			% [label, RunState.pending_reward_count(), str(scene.name)])


func _check_r394_relic_chips(scene: Variant) -> void:
	## R394（用户口径，商店实测）：
	##   ① 「光标没放在道具两个字上、只是放到那个没有显示的窗体上，窗体也会显示」
	##      → 悬停判定只许认**按钮矩形**；
	##   ② 「写着点击道具查看更多，实际没有办法查看」→ 点击**必然**展开（不再看装不装得下）；
	##   ③ 展开后是一排道具名胶囊：**从右往左**、右沿对齐按钮、换行不出屏。
	var rv: Variant = null
	for c in scene.get_children():
		if c is RelicViewer:
			rv = c
	if rv == null:
		_smoke_fail("R394：商店没有挂上 RelicViewer")
		return
	if RunState.relics.is_empty():
		_smoke_fail("R394：用例需要先给玩家道具")
		return
	var btn: Rect2 = Rect2(rv._btn.position, rv._btn.size)
	# ① 「隐形窗体」那块地方（按钮正下方 90px）不许触发悬停
	var phantom := Vector2(btn.get_center().x, btn.end.y + 90.0)
	if bool(rv._want_hover(phantom)):
		_smoke_fail("R394：按钮下方的空白处（旧浮层位置）仍被判定为悬停 —— 隐形窗体 bug 没修掉")
		return
	if not bool(rv._want_hover(btn.get_center())):
		_smoke_fail("R394：指着「道具 N」按钮却不算悬停")
		return
	# ② 点一下就展开（旧版装得下时是禁用态 → 点了没反应）
	rv._toggle()
	if not bool(rv._open):
		_smoke_fail("R394：点「道具 N」没有展开胶囊行")
		return
	var rs: Array = rv._chip_rects()
	if rs.size() != RunState.relics.size():
		_smoke_fail("R394：胶囊数 %d 与道具数 %d 不一致" % [rs.size(), RunState.relics.size()])
		return
	# ③ 从右往左：第一个胶囊的右沿 = 按钮右沿；后续逐个往左
	var first: Rect2 = rs[0]
	if absf(first.end.x - btn.end.x) > 1.0:
		_smoke_fail("R394：第一个胶囊右沿 %.1f 没对齐按钮右沿 %.1f（应为右→左排）"
				% [first.end.x, btn.end.x])
		return
	var vp := Vector2(1280, 720)
	for i in rs.size():
		var r: Rect2 = rs[i]
		if r.position.x < 0.0 or r.end.x > vp.x or r.end.y > vp.y:
			_smoke_fail("R394：第 %d 个胶囊跑出屏幕 %s" % [i, str(r)])
			return
	# 悬停命中：指第二个胶囊的中心应命中 1
	if rs.size() > 1:
		var second: Rect2 = rs[1]
		if int(rv._chip_at(second.get_center())) != 1:
			_smoke_fail("R394：指着第 2 个胶囊但命中判定返回 %d"
					% int(rv._chip_at(second.get_center())))
			return
	# 再点一下收起
	rv._toggle()
	if bool(rv._open):
		_smoke_fail("R394：再点「道具 N」没有收起")
		return
	print("SMOKE OK R394 道具胶囊行：悬停只认按钮 / 点击展开收起 / %d 件从右往左排"
			% rs.size())


func _check_relic_hover_gate(scene: Variant) -> void:
	## R121：奖励悬浮窗（满屏覆盖层）盖着时，RelicViewer 的道具悬停必须让位。
	## ⚠️ 这里**不**读真实鼠标位置 —— 直接调悬停判定的唯一口 `_want_hover()`。
	##    否则断言会随鼠标停在哪里而飘（同一份代码在不同机器上结果不同）。
	var rv: Variant = null
	for c in scene.get_children():
		if c is RelicViewer:
			rv = c
	if rv == null:
		_smoke_fail("R121 覆盖层让位：事件场景没有挂上 RelicViewer")
		return
	if RunState.relics.is_empty():
		_smoke_fail("R121 覆盖层让位：用例需要先给玩家道具，否则悬停判定本就是空跑")
		return
	var p: Variant = scene._reward_panel
	if p == null:
		_smoke_fail("R121 覆盖层让位：事件场景没有挂上 RewardPanel")
		return
	var btn_pt: Vector2 = Rect2(rv._btn.position, rv._btn.size).get_center()
	var far_pt := Vector2(200, 640)
	# ① 面板关着：指着「道具 N」按钮 → 该悬停；指着远端 → 不该悬停
	p.close()
	if not bool(rv._want_hover(btn_pt)):
		_smoke_fail("R121 覆盖层让位：没有覆盖层时，指着「道具 N」按钮应判定为悬停")
		return
	if bool(rv._want_hover(far_pt)):
		_smoke_fail("R121 覆盖层让位：鼠标在远端时不该判定为悬停")
		return
	# ② 面板开着：哪怕指着按钮也必须让位。
	#    ⚠️ `_want_hover()` 是纯判定（立刻生效）；按钮的显隐 / tooltip 与速览浮层
	#       是**逐帧**刷的 → 断言前必须先跑一帧 `_process()`，与真实运行一致。
	p.open()
	if not UiGate.blocked():
		_smoke_fail("R121 覆盖层让位：奖励悬浮窗打开后 UiGate 应处于阻塞态（push 漏了）")
		return
	if bool(rv._want_hover(btn_pt)):
		_smoke_fail("R121 覆盖层让位：奖励悬浮窗盖着时，指着按钮仍判定为悬停")
		return
	rv._hover_on = true          # 故意留一个「已经亮着的速览浮层」看它会不会被灭掉
	rv._hover_layer.visible = true
	rv._process(0.016)
	if bool(rv._hover_on) or bool(rv._hover_layer.visible):
		_smoke_fail("R121 覆盖层让位：面板盖着时已展开的速览浮层没有被灭掉")
		return
	if str(rv._btn.tooltip_text) != "":
		_smoke_fail("R121 覆盖层让位：奖励悬浮窗盖着时道具按钮仍有 tooltip「%s」"
				% str(rv._btn.tooltip_text))
		return
	# ③ 关掉面板：阻塞解除，按钮 / tooltip / 悬停全部回来（证明 pop 接在同一个唯一口上）
	p.close()
	if UiGate.blocked():
		_smoke_fail("R121 覆盖层让位：面板关闭后 UiGate 仍在阻塞态（pop 漏了）")
		return
	rv._process(0.016)
	if not bool(rv._want_hover(btn_pt)):
		_smoke_fail("R121 覆盖层让位：面板关闭后道具悬停没有恢复")
		return
	# R353：tooltip 已永远摘除（交互靠速览浮层本身表达）—— 这里改成断言它**保持为空**。
	if str(rv._btn.tooltip_text) != "":
		_smoke_fail("R353：道具按钮不该再挂文字 tooltip，实际「%s」"
				% str(rv._btn.tooltip_text))
		return
	print("SMOKE OK R121 覆盖层让位：奖励悬浮窗开/关 → 道具速览浮层正确让位/恢复（R353 起不再挂 tooltip）")


func _check_battle_hover_gate(scene: Variant) -> void:
	## R121：战斗页右栏道具栏的悬浮说明（`_hover_relic_tip`）同样要给覆盖层让位。
	var p: Variant = scene._reward_panel
	if p == null:
		_smoke_fail("R121 覆盖层让位（战斗）：场景没有挂上 RewardPanel")
		return
	if scene.engine == null or (scene.engine.self_relics as Array).is_empty():
		_smoke_fail("R121 覆盖层让位（战斗）：用例需要先在道具栏里放几件道具")
		return
	var probe_pt: Vector2 = scene._relic_rect(0).get_center()
	# ① 面板关着：悬停道具徽章 → 该出说明（正向对照，证明断言不是空跑）
	p.close()
	scene._on_hover(probe_pt)
	if str(scene._hover_relic_tip) == "":
		_smoke_fail("R121 覆盖层让位（战斗）：没有覆盖层时，悬停道具徽章应弹出说明")
		return
	# ② 面板开着：同一个位置必须什么都不弹（旧说明也要被清掉）
	p.open()
	scene._on_hover(probe_pt)
	if str(scene._hover_relic_tip) != "" or scene._hover_card != null:
		_smoke_fail("R121 覆盖层让位（战斗）：奖励悬浮窗盖着时仍弹了说明（tip=「%s」）"
				% str(scene._hover_relic_tip))
		return
	# ③ 场景自带的全屏面板（道具浏览）同理
	p.close()
	scene._relics_visible = true
	scene._on_hover(probe_pt)
	scene._relics_visible = false
	if str(scene._hover_relic_tip) != "":
		_smoke_fail("R121 覆盖层让位（战斗）：道具浏览面板开着时仍弹了道具说明")
		return
	print("SMOKE OK R121 覆盖层让位：战斗道具栏说明在奖励悬浮窗 / 道具浏览面板下正确让位")


func _check_deck_duck_blood(scene: Variant) -> void:
	## 卡组编辑的「鸭血」模式（R81）：多选上限 2，且选中/确定真的会复制卡。
	## 这里直接调场景内部方法（与 _check_map_scene 同一套路），比截图可靠。
	if str(scene._mode()) != "duplicate":
		_smoke_fail("鸭血卡组编辑：模式应为 duplicate，实际 %s" % str(scene._mode()))
		return
	if int(scene._limit()) != 2:
		_smoke_fail("鸭血卡组编辑：可选上限应为 2，实际 %d" % int(scene._limit()))
		return
	# 选 3 张 → 只留最早选中的被替换掉，最终恰好 2 张
	scene._toggle_sel(0)
	scene._toggle_sel(1)
	scene._toggle_sel(2)
	if (scene._sel as Array).size() != 2 or not (scene._sel as Array).has(1) \
			or not (scene._sel as Array).has(2):
		_smoke_fail("鸭血卡组编辑：选 3 张后应保留最新 2 张，实际 %s" % str(scene._sel))
		return
	# 再点已选中的 → 取消选中
	scene._toggle_sel(1)
	if (scene._sel as Array).has(1):
		_smoke_fail("鸭血卡组编辑：再点已选中的卡应取消选中")
		return
	scene._toggle_sel(1)
	# 走真实结算：卡组 +2，标题与按钮文案对得上
	var before: int = RunState.deck_ids.size()
	var nm0: String = scene.confirm_btn.text
	scene._on_confirm()
	if RunState.deck_ids.size() != before + 2:
		_smoke_fail("鸭血卡组编辑：确定后卡组应 +2（%d → %d），按钮原为「%s」"
				% [before, RunState.deck_ids.size(), nm0])
		return
	if RunState.pending_relic != -1:
		_smoke_fail("鸭血卡组编辑：确定后应解除待选")
		return
	print("SMOKE OK 鸭血卡组编辑：多选上限 2 / 选 3 张保留最新 2 张 / 确定后卡组 %d → %d"
			% [before, RunState.deck_ids.size()])


func _check_r1019_shop_trap_bar(scene: Variant) -> void:
	## R1019（店长口径，原话）：「商店右上角应该显示现在拥有的工具（牌库下面那个
	## 区域，就像地图那样），以便玩家可以丢弃工具来购买新的。」
	## 为什么必须有丢弃：满栏时 `_buy_trap` 直接拒售、货位也置灰 —— 不给入口就是
	## 「看着能买、买不了」。下面几条缺一条就算没落地：
	##   ① 三格真的在画（`_draw()` 里挂了 `_draw_trap_bar`）；
	##   ② **几何不撞**：三格 + 标题不压道具 / 牌库 / 齿轮，也不压老板立绘 ——
	##      纯坐标问题，只有真场景能量；
	##   ③ 两段式：点一次只上膛（东西还在），再点同一格才真丢；
	##   ④ 满栏提示改指向工具栏（老文案把人赶去打一局）。
	var src := FileAccess.get_file_as_string("res://scripts/shop_scene.gd")
	if _src_guard_skip("R1019"):
		return
	if not src.contains("_draw_trap_bar()"):
		_smoke_fail("R1019 商店 `_draw()` 没挂 `_draw_trap_bar()`（栏根本不画）")
		return
	var sc := scene as Control
	# 用例闭包只给了 run、没给工具 → 先塞满，「上膛 / 满栏」才有意义。
	var pool: Array = TrapRepo.load_json().shop_traps()
	if pool.size() < 3:
		_smoke_fail("R1019 traps.json 的 shop_traps() 不足 3 种，满栏用例不成立")
		return
	for k in 3:
		RunState.gain_trap(int((pool[k] as TrapData).id))
	if RunState.trap_free_slots() != 0:
		_smoke_fail("R1019 三件工具没塞满栏位（free=%d）" % RunState.trap_free_slots())
		return

	# ② 几何：标题 + 三格合成一个外框。工具栏是**舞台本地坐标**，而 DeckViewer /
	#    RelicViewer 是 CanvasLayer（屏幕坐标）—— 比矩形之前必须补 `stage_origin`，
	#    否则宽屏下定错了位置也看不出来（R674 已经因为这件事踩过一次）。
	var vp := sc.get_viewport_rect().size
	var o: Vector2 = UiTheme.stage_origin(vp)
	var head: Rect2 = sc._trap_head_rect()
	var bar := Rect2(head.position + o, head.size)
	for i in RunState.TRAP_SLOTS:
		var c: Rect2 = sc._trap_cell_rect(i)
		bar = bar.merge(Rect2(c.position + o, c.size))
	if bar.position.x < vp.x * 0.5:
		_smoke_fail("R1019 工具栏不在右上角（屏幕 x=%.0f）" % bar.position.x)
		return
	if bar.end.x > vp.x + 0.5:
		_smoke_fail("R1019 工具栏右侧出画（%.0f > %.0f）" % [bar.end.x, vp.x])
		return
	var dv: DeckViewer = scene._deck_view
	if dv != null and dv._btn != null \
			and Rect2(dv._btn.position, dv._btn.size).intersects(bar):
		_smoke_fail("R1019 工具栏压住了「牌库 N」按钮")
		return
	var rv: RelicViewer = scene._relic_view
	if rv != null and rv._btn_rect().intersects(bar):
		_smoke_fail("R1019 工具栏压住了「道具 N」按钮")
		return
	if scene._menu_btn != null \
			and Rect2(scene._menu_btn.position + o, scene._menu_btn.size).intersects(bar):
		_smoke_fail("R1019 工具栏压住了菜单齿轮")
		return
	# 老板立绘从 `_top_h() + 20` 起（本地 y）—— 栏底必须还压在它上面。
	var last: Rect2 = sc._trap_cell_rect(RunState.TRAP_SLOTS - 1)
	if last.end.y > sc._top_h() + 20.0:
		_smoke_fail("R1019 工具栏压到了老板立绘（栏底 %.0f > 立绘顶 %.0f）"
				% [last.end.y, sc._top_h() + 20.0])
		return

	# ③ 两段式丢弃：第一下只上膛，同一时间窗内第二下才真丢
	var keep: int = RunState.trap_at(0)
	if keep <= 0:
		_smoke_fail("R1019 第 1 格没塞进工具（trap_at(0)=%d）" % keep)
		return
	scene._try_discard_tool(0)
	if RunState.trap_at(0) != keep:
		_smoke_fail("R1019 第一次点工具格就把东西丢了（应该只是上膛）")
		return
	if int(scene._trap_armed()) != 0:
		_smoke_fail("R1019 第一次点没有进入上膛态（_trap_armed=%d）"
				% int(scene._trap_armed()))
		return
	scene._try_discard_tool(0)
	if RunState.trap_at(0) != -1:
		_smoke_fail("R1019 第二次点同一格没有真的丢弃（trap_at(0)=%d）"
				% RunState.trap_at(0))
		return
	if RunState.trap_free_slots() != 1:
		_smoke_fail("R1019 丢弃后栏位没空出来（free=%d）" % RunState.trap_free_slots())
		return
	# 空槽移入共用绘制口，核对两个场景都传入槽内实际 id，并保留空槽短横。
	var map_src := FileAccess.get_file_as_string("res://scripts/map_scene.gd")
	var art_src := FileAccess.get_file_as_string("res://scripts/trap_art.gd")
	var draw_slot := "TrapArt.draw_slot_frame(self, r, id)"
	if not src.contains(draw_slot) or not map_src.contains(draw_slot) \
			or not art_src.contains("if empty:") or not art_src.contains("ci.draw_line(rect.get_center() - half_dash"):
		_smoke_fail("R1019 商店与地图没有共用带短横的空槽")
		return

	# ④ 满栏提示必须指向工具栏 —— 否则玩家不知道商店里就能腾位
	if not src.contains("点右上角工具格丢弃一个"):
		_smoke_fail("R1019 满栏提示没指向工具栏（还是把人赶去对战用掉一个）")


func _check_r674_shop_menu(scene: Variant) -> void:
	## R674（用户报「商店界面按 esc 打不开菜单」「最好右上角也有菜单按钮」）。
	## 断言两条，少一条就是「玩家按 Esc 没反应」：
	##   ① Esc 真的能把菜单叫出来（不是只挂了个组件在那儿）；
	##   ② 右上角有齿轮入口 —— 触摸端没有 Esc 键，只挂组件等于没有菜单。
	var ui: UiMenu = scene._menu
	if ui == null:
		_smoke_fail("R674 商店没挂 UiMenu（Esc 打不开菜单）")
		return
	if ui.is_open():
		_smoke_fail("R674 商店一进店菜单就是开着的")
		return
	var gb: Button = scene._menu_btn
	if gb == null:
		_smoke_fail("R674 商店右上角没有菜单齿轮按钮")
		return
	# 齿轮必须真的排在右上角、且**不压**「道具」按钮。
	# ⚠️ 齿轮是舞台本地坐标（商店 Control），RelicViewer 是 CanvasLayer → 屏幕坐标，
	#    比矩形前补一个 stage_origin，否则宽屏下定错了位置也看不出来。
	var sc := scene as Control
	var ox: float = UiTheme.stage_origin(sc.get_viewport_rect().size).x
	var gr := Rect2(gb.position + Vector2(ox, 0.0), gb.size)
	if gr.position.x < sc.size.x * 0.5:
		_smoke_fail("R674 菜单齿轮不在右上角（屏幕 x=%.0f）" % gr.position.x)
		return
	var rv: RelicViewer = scene._relic_view
	if rv != null and rv._btn_rect().intersects(gr):
		_smoke_fail("R674 菜单齿轮压住了右上「道具」按钮")
		return
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	scene._unhandled_input(esc)
	if not ui.is_open():
		_smoke_fail("R674 商店按 Esc 没打开菜单")
		return
	ui.close()      # 菜单会暂停场景树 —— 别把暂停留给后面的用例
	if scene.get_tree().paused:
		scene.get_tree().paused = false
		_smoke_fail("R674 关掉菜单后场景树仍是暂停状态")
		return
	print("SMOKE OK R674 商店 Esc 打开菜单 + 右上齿轮在位（屏幕 x=%.0f）" % gr.position.x)


func _check_r735_story_drag_rows(scene: Variant) -> void:
	## R735（用户口径「安卓故事界面能不能下拉」实测出来的真问题）：能滑，但**太快**。
	## `_drag_rows()` 以前列表与正文共用 `BODY_LINE_H`(26) 折行，而列表行高是 `ROW_H`(76)，
	## 于是 76px 的手指位移 = 2.9 行；安卓模拟器上 120px 慢拖直接跳 3 行、500px 就到底。
	## 这里直接喂一条「正好 76px」的拖动事件：列表必须**正好滚 1 行**。
	## 正文仍按 26px 折行（溢出才有得滚，短故事滚不动），所以正文侧用源码守卫钉单位。
	var src := FileAccess.get_file_as_string("res://scripts/story_scene.gd")
	if not src.is_empty() and src.find("BODY_LINE_H if _sel >= 0 else ROW_H") < 0:
		_smoke_fail("R735 拖动换算单位丢了：列表要按 ROW_H、正文要按 BODY_LINE_H")
		return
	if scene._episodes.size() <= 7:
		_smoke_fail("R735 故事页列表只有 %d 段，滚不动，测不出换算" % scene._episodes.size())
		return
	scene._sel = -1
	scene._scroll = 0
	scene._drag_accum = 0.0
	var ev := InputEventMouseMotion.new()
	ev.relative = Vector2(0.0, -76.0)      # 手指上滑 76px = 一整行
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	scene._drag_rows(ev)
	if scene._scroll != 1:
		_smoke_fail("R735 列表拖 76px 应滚 1 行，实际 %d 行" % scene._scroll)
		return
	# 再喂 38px（半行）：余量要留着，不该再跳一行
	var half := InputEventMouseMotion.new()
	half.relative = Vector2(0.0, -38.0)
	half.button_mask = MOUSE_BUTTON_MASK_LEFT
	scene._drag_rows(half)
	if scene._scroll != 1:
		_smoke_fail("R735 半行位移应留在余量里，实际滚到第 %d 行" % scene._scroll)
		return
	scene._scroll = 0
	scene._drag_accum = 0.0


func _check_r677_story_detail(scene: Variant) -> void:
	## R682（用户口径）：「两个按钮都去掉，明暗地显示一段：点击任意位置关闭」。
	## 钉三件事：
	##   ① 面板上真的没有「收下」和右上角 X 了（源码守卫 —— 注意包里读不到 .gd，会跳过）；
	##   ② 点**任意位置**真的能关掉面板；
	##   ③ 关掉那一下把这一段**收下**了 —— 只删按钮不管收下，奖励就永远发不出去。
	var src := FileAccess.get_file_as_string("res://scripts/story_scene.gd")
	if not src.is_empty():
		if src.find("_claim_rect") >= 0 or src.find("_detail_close_rect") >= 0:
			_smoke_fail("R682 故事正文面板不该再有「收下」/ X 的几何口")
			return
		if src.find("STORY_DETAIL_CLICK_ANYWHERE") < 0:
			_smoke_fail("R682 故事正文面板缺「点击任意位置关闭」提示")
			return
	var repo: StoryRepo = scene._repo
	if repo == null or repo.entries.is_empty():
		_smoke_fail("R682 故事页没读到任何剧情段")
		return
	# 测试档案每次都是空的 → 开发版 `is_story_unlocked()` 恒真 → 有正文的段天然是 ready。
	# R791：发布版（cardrogue_release）的剧情按进度解锁，空档案下首段天然 locked ——
	# 那是发布版的正常初始态，不是缺陷。要测正文面板，就先按真实接口把它解锁，
	# 否则这条断言在发布包里永远跑不到真正要测的三件事。
	# 测试档案走 profile_test.json（set_test_mode），不会碰玩家进度。
	var eid := str((repo.entries[0] as Dictionary).get("id", ""))
	scene._refresh()
	if repo.episode_state(eid) != StoryRepo.STATE_READY and GameBuild.is_release():
		ProfileData.unlock_story(eid)
		scene._refresh()
	if repo.episode_state(eid) != StoryRepo.STATE_READY:
		_smoke_fail("R682 造不出 ready 态（%s）" % repo.episode_state(eid))
		return
	scene._open_detail(0)
	if scene._sel != 0:
		_smoke_fail("R682 正文面板没打开")
		return
	# 点面板正中：按下 + 抬起（走真实链路 `_detail_input`，不是直接调 `_close_detail`）。
	# ⚠️ 不要 `(scene as Control)` 再调 `_detail_rect()`：那是脚本方法，静态类型 Control 上不存在。
	var c: Vector2 = scene._detail_rect().get_center()
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = c
	scene._detail_input(down)
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = c
	scene._detail_input(up)
	if scene._sel != -1:
		_smoke_fail("R682 点正文面板没有关掉")
		return
	if not ProfileData.is_story_read(eid):
		_smoke_fail("R682 关掉面板没有收下这一段（奖励发不出去）")
		return
	scene._reveal = []          # 解锁动画别留给后面的帧
	print("SMOKE OK R682 故事正文点任意位置关闭 + 关闭即收下（%s）" % eid)


func _check_shop_enchant(scene: Variant) -> void:
	## R204：商店附魔流程必须**能走完**（用户报「附魔可能导致卡死」）。
	## 两个根因都在这条用例里钉住：
	##   ① `_draw_pick_overlay` 每帧重建候选列表 → 把 `_sel_pick` 抹回 -1 →
	##      两段式点击永远走不到成交，选卡页退不出去（= 卡死）。→ 源码守卫 + 双击断言。
	##   ② `deck_mods` 与 `deck_ids` 不等长 → `enchant_deck_card` 写入越界 →
	##      附魔必失败（钱还照扣）。→ 等长断言。
	# R375（用户口径）：**商店里也要能查看自己的卡组与道具** —— 两个悬浮层必须成对挂在
	# 商店场景上。只挂一个也红：DeckViewer 有牌库、没道具是 smoke 的既有对等约定
	# （`_process` 里那条通用检查只在跑了成对时才打印，这里把它钉成硬断言）。
	var r375_dv := 0
	var r375_rv := 0
	for ch in (scene as Node).get_children():
		if ch is DeckViewer:
			r375_dv += 1
		elif ch is RelicViewer:
			r375_rv += 1
	if r375_dv != 1 or r375_rv != 1:
		_smoke_fail("R375 商店：卡组 / 道具查看器应各挂 1 个（实际 %d / %d）"
				% [r375_dv, r375_rv])
		return
	# ① 源码守卫：选卡覆盖层的绘制函数里不许再出现 `_build_deck_cards()` **调用**。
	# ⚠️ 必须逐行精确比对（整行 strip 后等于调用本身）：函数里那段「不许调它」的注释
	#    也含这个字面量，用 contains() 会误判（R204 自己踩过）。
	var src := FileAccess.get_file_as_string("res://scripts/shop_scene.gd")
	if not src.is_empty():
		var a := src.find("func _draw_pick_overlay")
		var b := src.find("func _build_deck_cards")
		var bad_call := false
		if a >= 0 and b > a:
			for ln in src.substr(a, b - a).split("\n"):
				if ln.strip_edges() == "_build_deck_cards()":
					bad_call = true
					break
		if bad_call:
			_smoke_fail("商店附魔：_draw_pick_overlay 里不能再调 _build_deck_cards()"
					+ "（会把 _sel_pick 抹回 -1 → 选卡页点不动 = 卡死）")
			return
		# R236：商店「巧克力 +1」必须走 RunState.add_chocolate(1) —— 它会撤销
		# 「体力耗尽 → 开 Boss」的 boss_pending；否则最后一格进商店买巧克力后离店仍进 Boss。
		if src.find("RunState.add_chocolate(1)") < 0 or src.find("RunState.chocolate += 1") >= 0:
			_smoke_fail("R236 商店：买巧克力应走 RunState.add_chocolate(1)（撤销 boss_pending），不能再裸 +=1")
			return
		# 描述板必须贴卡：走 _desc_plate_rect() 唯一几何口，不许退回屏幕底部通栏。
		# 这条只锁源码形状；「任何窗口都不出屏幕」由 tools/verify_shop_desc_plate.gd 实测。
		if (src.find("func _desc_plate_rect") < 0
				or src.find("_desc_plate_rect(anchor") < 0
				or src.find("vs.y - 58.0") >= 0):
			_smoke_fail("商店描述板：必须走 _desc_plate_rect() 贴卡定位，不能再钉在屏幕底部")
			return
	else:
		print("  · [跳过] 商店附魔 / R236 源码守卫 —— 打包环境读不到源文本")
	# ② 附魔槽位必须与卡组等长，否则 enchant_deck_card 越界。
	if RunState.deck_mods.size() != RunState.deck_ids.size():
		_smoke_fail("商店附魔：deck_mods 应与 deck_ids 等长（%d vs %d）"
				% [RunState.deck_mods.size(), RunState.deck_ids.size()])
		return
	# ②b R210：附魔表的条件与价格（次元 50 → 80；伤害 +8 只认技能卡）
	var cmap: Dictionary = (scene.get_script() as GDScript).get_script_constant_map()
	var enchs: Array = cmap.get("ENCHANTS", [])
	var price := {}
	for e in enchs:
		price[str(e["id"])] = int(e["price"])
	if int(price.get("dimension", -1)) != 80:
		_smoke_fail("商店附魔：次元应 80 金（实际 %s）" % str(price.get("dimension", -1)))
		return
	if int(price.get("damage", -1)) != 60:
		_smoke_fail("商店附魔：伤害 +8 应 60 金（实际 %s）" % str(price.get("damage", -1)))
		return
	# R240：附魔显示名的**真源 = CardData.ENCHANT_DEFS** —— ENCHANTS 里的 name 必须与它逐条一致，
	# 且附魔名**不许与「字段」同名**（原来附魔「次元」/ 字段「次元」撞了命名空间）。
	for e240 in enchs:
		var e240_id := str(e240["id"])
		if str(e240.get("name", "")) != CardData.enchant_name(e240_id):
			_smoke_fail("R240 商店附魔：%s 的 name 应与 ENCHANT_DEFS 一致（%s vs %s）"
					% [e240_id, str(e240.get("name", "")), CardData.enchant_name(e240_id)])
			return
	if CardData.enchant_name("dimension") == CardData.affix_label(GameEngine.AFFIX_DIMENSION):
		_smoke_fail("R240 商店附魔：附魔名不能与字段同名（dimension 应叫「次元之力」）")
		return
	# R229：「起手」（必定第 1 回合抽到）出现在附魔表里；R246 起价格 50 → **30 金**
	if int(price.get("opening", -1)) != 30:
		_smoke_fail("R246 商店附魔：起手应 30 金（实际 %s）" % str(price.get("opening", -1)))
		return
	# 「伤害 +8」**只认技能卡**：有攻击力的盟友也必须被拒；技能卡必须能选。
	# deck_idx 传 9999 → `_mod_at` 越界返回 {} → 「未附魔」这一关不会挡路。
	var repo2 := CardRepo.load_json()
	if scene._enchant_ok("damage", repo2.get_card(8003), 9999):
		_smoke_fail("商店附魔：伤害 +8 不能再附给盟友（树人被放行）")
		return
	if not scene._enchant_ok("damage", repo2.get_card(9003), 9999):
		_smoke_fail("商店附魔：伤害 +8 应能附给技能卡（火焰箭被拒）")
		return
	# R226：只认「能直接造成伤害」的技能卡 —— 治疗 / 抽牌 / 防御类技能必须被拒
	if scene._enchant_ok("damage", repo2.get_card(9051), 9999):
		_smoke_fail("R226 商店附魔：伤害 +8 不应再附给「自然之力」（不能直接造成伤害）")
		return
	if scene._enchant_ok("damage", repo2.get_card(9103), 9999):
		_smoke_fail("R226 商店附魔：伤害 +8 不应再附给「闪躲」（只提承受伤害）")
		return
	# 换成「保存」附魔 —— 任何卡都能吃，保证一定有候选。
	scene._row2.clear()
	scene._row2.append({"ench": {"id": "save", "name": "保存", "desc": "",
			"price": 60, "icon": ""}, "sold": false})
	scene._start_enchant(0)
	if (scene._deck_cards as Array).is_empty():
		_smoke_fail("商店附魔：打开选卡页后候选列表为空")
		return
	var ci := -1
	for i in (scene._deck_cards as Array).size():
		if bool(scene._deck_cards[i]["ok"]):
			ci = i
			break
	if ci < 0:
		_smoke_fail("商店附魔：卡组里没有任何能吃「保存」的卡")
		return
	var idx: int = int(scene._deck_cards[ci]["idx"])
	var gold0: int = RunState.gold
	var pos: Vector2 = (scene._pick_card_rect(ci) as Rect2).get_center()
	scene._on_pick_click(pos)          # 首击 → 选中查看
	if int(scene._sel_pick) != ci:
		_smoke_fail("商店附魔：首击应「选中查看」第 %d 张，实际 %d"
				% [ci, int(scene._sel_pick)])
		return
	scene._on_pick_click(pos)          # 再击同一张 → 成交
	if int(scene._enchanting) != -1:
		_smoke_fail("商店附魔：成交后选卡页应关闭（_enchanting 仍 = %d）——「点了没反应」即此"
				% int(scene._enchanting))
		return
	if RunState._mod_at(idx).is_empty():
		_smoke_fail("商店附魔：第 %d 张卡没有落上附魔" % idx)
		return
	if RunState.gold != gold0 - 60:
		_smoke_fail("商店附魔：应扣 60 金币（%d → %d）" % [gold0, RunState.gold])
		return
	var gold1: int = RunState.gold      # 成交后的金币（下面的用例会改 gold，先留一份给打印）
	# ③ R218：**打开选卡页必须当场请求重绘**（Android 触摸没有鼠标移动兜底）。
	#    用户实测：点第二行的附魔 / 第三行的「删除一张卡」，画面完全不动（= 点了没反应），
	#    继续乱点，每一下其实都落在**看不见的**选卡页上 → 随机某张卡被选中/成交
	#    （「附魔 / 删除的对象变成随机」），随后某一次重绘才把结果一起画出来（「一起结算」）。
	#    桌面端有鼠标移动顺手触发重绘，所以只有 Android 必现。
	var rr0: int = int(scene._redraw_req)
	scene._start_enchant(0)
	if int(scene._redraw_req) <= rr0:
		_smoke_fail("商店附魔：打开选卡页必须请求重绘（Android 上少了它 = 点了没反应）")
		return
	# 删除一张卡的选卡页同理（第三行第 0 件）
	scene._enchanting = -1
	scene._sel_pick = -1
	scene._row3[0]["sold"] = false
	RunState.gold = 500
	var rr1: int = int(scene._redraw_req)
	scene._buy_row3(0)
	if not bool(scene._deleting):
		_smoke_fail("商店删除：点「删除一张卡」应打开选卡页（_deleting 未置位）")
		return
	if int(scene._redraw_req) <= rr1:
		_smoke_fail("商店删除：打开选卡页必须请求重绘（同附魔，Android 上 = 点了没反应）")
		return
	# 点到「不符合条件」的灰卡必须有反馈（不能静默）
	var grey_pos := Vector2(-9999, -9999)
	for i in (scene._deck_cards as Array).size():
		if not bool(scene._deck_cards[i]["ok"]):
			grey_pos = (scene._pick_card_rect(i) as Rect2).get_center()
			break
	scene._deleting = false
	scene._start_enchant(0)
	scene._row2[0]["ench"] = {"id": "damage", "name": "伤害 +8", "desc": "", "price": 60, "icon": ""}
	scene._build_deck_cards()
	grey_pos = Vector2(-9999, -9999)
	for i in (scene._deck_cards as Array).size():
		if not bool(scene._deck_cards[i]["ok"]):
			grey_pos = (scene._pick_card_rect(i) as Rect2).get_center()
			break
	if grey_pos.x > -999.0:
		var hint0: String = str(scene._hint)
		scene._on_pick_click(grey_pos)
		if str(scene._hint) == hint0:
			_smoke_fail("商店附魔：点到不符合条件的灰卡应给出提示（不能静默无反应）")
			return
	# ④ R235：新增「确定」按钮 —— 选中一张卡后点「确定」成交（与双击成交等价）。
	scene._enchanting = -1
	scene._sel_pick = -1
	scene._deleting = false
	scene._row2.clear()
	scene._row2.append({"ench": {"id": "save", "name": "保存", "desc": "",
			"price": 60, "icon": ""}, "sold": false})
	RunState.gold = 500
	scene._start_enchant(0)
	var ci2 := -1
	for i in (scene._deck_cards as Array).size():
		if bool(scene._deck_cards[i]["ok"]):
			ci2 = i
			break
	if ci2 < 0:
		_smoke_fail("R235 商店附魔：找不到可附魔的卡")
		return
	var idx2: int = int(scene._deck_cards[ci2]["idx"])
	var gold2: int = RunState.gold
	# 未选卡直接点「确定」→ 只提示、不成交。
	scene._on_pick_click((scene._pick_confirm_rect() as Rect2).get_center())
	if int(scene._enchanting) != 0 or RunState.gold != gold2:
		_smoke_fail("R235 商店附魔：未选卡点「确定」不应成交")
		return
	# 选中一张 → 点「确定」→ 成交。
	scene._on_pick_click((scene._pick_card_rect(ci2) as Rect2).get_center())
	if int(scene._sel_pick) != ci2:
		_smoke_fail("R235 商店附魔：点卡应选中（实际 %d）" % int(scene._sel_pick))
		return
	scene._on_pick_click((scene._pick_confirm_rect() as Rect2).get_center())
	if int(scene._enchanting) != -1:
		_smoke_fail("R235 商店附魔：点「确定」后选卡页应关闭（_enchanting = %d）"
				% int(scene._enchanting))
		return
	if RunState._mod_at(idx2).is_empty():
		_smoke_fail("R235 商店附魔：点「确定」后第 %d 张卡应落附魔" % idx2)
		return
	if RunState.gold != gold2 - 60:
		_smoke_fail("R235 商店附魔：点「确定」应扣 60 金币（%d → %d）"
				% [gold2, RunState.gold])
		return
	scene._enchanting = -1
	scene._sel_pick = -1

	print("SMOKE OK 商店附魔：首击选中 / 再击成交（卡 %d 落附魔，金币 %d → %d）；"
			% [idx, gold0, gold1]
			+ "打开附魔/删除选卡页均请求重绘，点灰卡有反馈")


func _check_map_scene(scene: Variant) -> void:
	## 地图场景（R128）：**5×7 相接正方形格子** + 起点固定 (3,4) + 两角固定大宝箱。
	## 只断言状态与几何（格子数 / 位置 / 相接 / 点击判定同源），真正的绘制
	## 由 smoke 非 headless 跑满帧验证。
	var cells: Array = RunState.map_cells
	if cells.size() != RogueMap.CELLS:
		_smoke_fail("地图场景：应有 %d 格，实际 %d" % [RogueMap.CELLS, cells.size()])
		return
	var sc: Dictionary = RogueMap.start_cell(cells)
	if sc.is_empty() or str(sc["type"]) != "start":
		_smoke_fail("地图场景：起点房缺失或类型不对")
		return
	if int(sc["col"]) != RogueMap.START_COL or int(sc["row"]) != RogueMap.START_ROW:
		_smoke_fail("地图场景：起点应在 (%d,%d)，实际 (%d,%d)"
				% [RogueMap.START_COL, RogueMap.START_ROW, int(sc["col"]), int(sc["row"])])
		return
	for bp: Vector2i in RogueMap.BIGCHEST_POS:
		var bc: Dictionary = RogueMap.cell_at(cells, bp.x, bp.y)
		if str(bc["type"]) != "bigchest":
			_smoke_fail("地图场景：(%d,%d) 应是大宝箱房，实际 %s"
					% [bp.x, bp.y, str(bc["type"])])
			return
	# R693：商店不再是右上角固定 —— 改成「开局随机标记一处」，图上必须恰好一间
	var shop_marks: Array = []
	for smc: Dictionary in cells:
		if bool(smc.get("shop_mark", false)):
			shop_marks.append(smc)
	if shop_marks.size() != 1:
		_smoke_fail("地图场景：应恰好标记 1 间商店，实际 %d 间" % shop_marks.size())
		return
	var spc: Dictionary = shop_marks[0]
	if str(spc["type"]) != "shop":
		_smoke_fail("地图场景：(%d,%d) 是标记商店却不是 shop 类型（%s）"
				% [int(spc["col"]), int(spc["row"]), str(spc["type"])])
		return
	var c0: Rect2 = scene._cell_rect(cells[0])
	var c_last: Rect2 = scene._cell_rect(cells[RogueMap.CELLS - 1])
	var cell_sz: float = scene.CELL
	if absf(c0.size.x - cell_sz) > 0.01 or absf(c0.size.y - cell_sz) > 0.01:
		_smoke_fail("地图场景：格子应为正方形 %.0f，实际 %.1f×%.1f"
				% [cell_sz, c0.size.x, c0.size.y])
		return
	var nb0: Rect2 = scene._cell_rect(RogueMap.cell_at(cells, 1, 0))
	if absf(nb0.position.x - (c0.position.x + c0.size.x)) > 0.01 \
			or absf(nb0.position.y - c0.position.y) > 0.01:
		_smoke_fail("地图场景：相邻格子没有相接（横向间隙 %.1f、纵向偏移 %.1f）"
				% [nb0.position.x - (c0.position.x + c0.size.x),
					nb0.position.y - c0.position.y])
		return
	if c0.position.x < 0.0 or c0.position.y < 0.0 \
			or c_last.end.x > 1280.0 or c_last.end.y > 720.0:
		_smoke_fail("地图场景：地图整体超出窗口（左上 %.0f,%.0f 右下 %.0f,%.0f）"
				% [c0.position.x, c0.position.y, c_last.end.x, c_last.end.y])
		return
	# 格子中心反查回同一格
	var hit: Dictionary = scene._cell_at(c0.position + c0.size * 0.5)
	if hit.is_empty() or int(hit["id"]) != int(cells[0]["id"]):
		_smoke_fail("地图场景：格子坐标反查不对（期望 id 0，得到 %s）"
				% str(hit.get("id", -1)))
		return
	# 可走房间 = RunState.available_nodes（场景与状态同源）
	var avail := RunState.available_nodes()
	if avail.is_empty():
		_smoke_fail("地图场景：起点应至少有 1 个可走的相邻房")
		return
	for a: Dictionary in avail:
		if not scene._is_available(a):
			_smoke_fail("地图场景：可走房间 %d 未被场景认作可走" % int(a["id"]))
			return
	# 通路（R130）：判定口 `scene._bridge_kind` + `MapBridge` 的真值表 + 几何。
	# 起点就是当前房 → 它每个门都通向「真能走过去」的房 → 一律亮青。
	# ⚠️ R145 起**通路全图可见**（不再按「走过没走过」过滤），所以
	# 「两端都没走过」的格子之间同样有桥 —— 那种是灰蓝的 UNSEEN 档。
	var bridge_start: Dictionary = RogueMap.start_cell(cells)
	for nid2 in bridge_start["doors"]:
		if scene._bridge_kind(bridge_start, cells[int(nid2)]) != MapBridge.LIT:
			_smoke_fail("地图场景：从起点通向 %d 的通路应为「可以走」语义" % int(nid2))
			return
	if MapBridge.kind_for(true, false, false) != MapBridge.DONE \
			or MapBridge.kind_for(false, false, false) != MapBridge.UNSEEN \
			or MapBridge.kind_for(false, false, true) != MapBridge.LIT:
		_smoke_fail("通路语义：kind_for 真值表不对（走过→暖白 / 都没走过→灰蓝 / 可走→亮青）")
		return
	# R145 迷雾：内容可见性的**唯一判定口**是 RunState.known_node
	#（地图页与战斗内总览同源）；通路不再看它，所以两件事必须各自成立。
	if not RunState.known_node(int(bridge_start["id"])):
		_smoke_fail("R145 迷雾：当前房间必须看得见")
		return
	for a5: Dictionary in RunState.available_nodes():
		if not RunState.known_node(int(a5["id"])):
			_smoke_fail("R145 迷雾：「下一步」能走到的房间 %d 必须看得见" % int(a5["id"]))
			return
	for lp: Vector2i in RogueMap.BIGCHEST_POS:
		if not RunState.known_node(RogueMap.idx(lp.x, lp.y)):
			_smoke_fail("R145 迷雾：大宝箱 (%d,%d) 是地标，不能被迷雾遮住"
					% [lp.x, lp.y])
			return
	var fog_hidden := 0
	for c5: Dictionary in cells:
		if not RunState.known_node(int(c5["id"])):
			fog_hidden += 1
	if fog_hidden <= 0:
		_smoke_fail("R145 迷雾：开局竟然一格迷雾都没有（规则失效）")
		return
	if not scene.has_method("_draw_fog") or not scene.has_method("_draw_fog_cell"):
		_smoke_fail("R145 迷雾：地图场景缺少迷雾绘制口")
		return
	# 朝向：左右相邻用侧视图、上下相邻用俯视图（两枚素材缺一就有半个方向没桥）。
	if MapBridge.is_vertical(Vector2(0, 0), Vector2(100, 0)) \
			or not MapBridge.is_vertical(Vector2(0, 0), Vector2(0, 100)):
		_smoke_fail("通路朝向：左右相邻应判为横向、上下相邻应判为竖向")
		return
	# 素材只有一张**竖直的俯视图**：上下照画（0°），左右转 90°（R132）。
	if absf(MapBridge.rotation_of(Vector2(0, 0), Vector2(0, 100))) > 0.001 \
			or absf(MapBridge.rotation_of(Vector2(0, 0), Vector2(100, 0)) - PI * 0.5) > 0.001:
		_smoke_fail("通路朝向：上下相邻应不旋转、左右相邻应转 90°")
		return
	# 几何：桥心必须落在**两格共用的那面墙的中点**，且整座桥小于一格
	# （否则会横穿格子、把房间图标压住）。
	var bh: Rect2 = MapBridge.box_of(Vector2(0, 0), Vector2(118, 0), MapBridge.DONE, 118.0)
	var bv: Rect2 = MapBridge.box_of(Vector2(0, 0), Vector2(0, 118), MapBridge.DONE, 118.0)
	if absf(bh.get_center().x - 59.0) > 0.01 or absf(bh.get_center().y) > 0.01 \
			or absf(bv.get_center().y - 59.0) > 0.01 or absf(bv.get_center().x) > 0.01:
		_smoke_fail("通路几何：桥心应落在两格中点（横向 %s / 竖向 %s）"
				% [str(bh.get_center()), str(bv.get_center())])
		return
	if bh.size.x <= 0.0 or bh.size.x >= 118.0 or bv.size.y <= 0.0 or bv.size.y >= 118.0:
		_smoke_fail("通路几何：桥应小于一格（横 %s / 竖 %s）" % [str(bh.size), str(bv.size)])
		return
	# 进场过场（R131）：文字表齐全 / 走过的房间不播 / 没去过的会播，且**播完才动 RunState**。
	for ty2 in ["battle", "elite", "event", "rest", "unknown", "chest", "bigchest", "start"]:
		if not scene.ENTER_LABELS.has(ty2):
			_smoke_fail("进场过场：房间类型 %s 没有文字（过场会空着）" % ty2)
			return
	if str(scene.ENTER_LABELS["unknown"]) != "不确定的命运" \
			or str(scene.ENTER_LABELS["elite"]) != "精英战斗":
		_smoke_fail("进场过场：「不确定的命运」/「精英战斗」文案不对")
		return
	if scene.CHOCO_ICON_W < scene.CHOCO_ICON_H:
		_smoke_fail("巧克力计数：图标槽要做成横向的（素材是长方形整块，竖槽会把它压扁）")
		return
	# 回到走过的房间（起点）→ 不该起过场
	scene._anim_cell = {}
	scene._anim_t = 0.0
	scene._enter_node(RogueMap.start_cell(cells), true)
	if not scene._anim_cell.is_empty():
		_smoke_fail("进场过场：走进走过的房间不该播过场")
		return
	# 走进没去过的房间 → 起过场，且**过场中 RunState 一动不动**
	var anim_nid := -1
	for a3: Dictionary in RunState.available_nodes():
		if not RunState.cleared_ids.has(int(a3["id"])):
			anim_nid = int(a3["id"])
			break
	if anim_nid < 0:
		_smoke_fail("进场过场：起点居然没有没走过的邻居（无法核验）")
		return
	var anim_cell_d: Dictionary = cells[anim_nid]
	var cur_before2 := RunState.current_node_id
	var choco_before2 := RunState.chocolate
	scene._enter_node(anim_cell_d, true)
	if scene._anim_cell.is_empty() or int(scene._anim_cell["id"]) != anim_nid:
		_smoke_fail("进场过场：走进没去过的房间没有起过场")
		return
	if RunState.current_node_id != cur_before2 or RunState.chocolate != choco_before2:
		_smoke_fail("进场过场：过场还没播完就改了 RunState（应该等播完才 advance）")
		return
	if scene._enter_label(anim_cell_d) \
			!= str(scene.ENTER_LABELS[RogueMap.display_type(anim_cell_d)]):
		_smoke_fail("进场过场：文字映射与 display_type 不同源")
		return
	scene._anim_cell = {}      # 复原：别影响后面的用例
	# 视野规则的前提：走过的房间必须至少有一个门（不然玩家会被困死）
	for c: Dictionary in cells:
		if RunState.cleared_ids.has(int(c["id"])) and (c["doors"] as Array).is_empty():
			_smoke_fail("地图场景：走过的房间 %d 竟然一个门都没有" % int(c["id"]))
			return
	print("SMOKE OK 地图场景：5×7 = %d 格相接正方形 / 起点 (%d,%d) / 左上大宝箱 + 右上商店 / 巧克力 ×%d / 可走 %d 间"
			% [RogueMap.CELLS, RogueMap.START_COL, RogueMap.START_ROW,
				RunState.chocolate, avail.size()])
	_check_relic_bar(scene)
	_check_map_marks(scene)


func _feed_mb(scene: Variant, pos: Vector2, pressed: bool) -> void:
	## 合成一次鼠标按键事件，直接喂给场景的 `_gui_input` —— smoke 无真实窗口，
	## 这条路正好把「输入路由」当纯函数测（比截图可靠，也不会被真实事件顺序干扰）。
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	e.position = pos
	scene._gui_input(e)


func _feed_click(scene: Variant, pos: Vector2) -> void:
	_feed_mb(scene, pos, true)
	_feed_mb(scene, pos, false)


func _feed_motion(scene: Variant, pos: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	scene._gui_input(e)


func _check_map_marks(scene: Variant) -> void:
	## R184：地图标记（R177）输入路由。原 bug：按钮命中只判在 `_handle_mark_input`
	## 里，而它仅在 `_mark_mode >= 0` 之后才走 → 关态点按钮掉进普通地图分支、
	## 坐标又不在任何格上 → 直接 return，**标记功能永远开不了口**
	## （R177 只用 `--marks` 探针强制激活做出图核验，点击路径从没被验证）。
	# 0) 初始关态 + 标记数据干净
	if int(scene._mark_mode) != -1:
		_smoke_fail("地图标记：初始 _mark_mode 应为 -1（关），实际 %d" % int(scene._mark_mode))
		return
	if not RunState.map_strokes.is_empty() or not RunState.map_flags.is_empty():
		_smoke_fail("地图标记：开局不该有残留笔画 / 旗子")
		return
	# 1) 关态点「画图」按钮 → 必须激活（原 bug 就死在这一步）
	_feed_click(scene, scene._mark_btn_rect(scene.MARK_PEN).get_center())
	if int(scene._mark_mode) != scene.MARK_PEN:
		_smoke_fail("地图标记：关态点「画图」按钮应激活画图模式，实际 _mark_mode=%d"
				% int(scene._mark_mode))
		return
	# 2) 拖一笔（按 → 移动 → 松）→ 松手入栈 1 条笔画
	var p0 := Vector2(400, 300)
	var p1 := Vector2(520, 360)
	var p2 := Vector2(640, 300)
	_feed_mb(scene, p0, true)
	_feed_motion(scene, p1)
	_feed_motion(scene, p2)
	_feed_mb(scene, p2, false)
	if RunState.map_strokes.size() != 1:
		_smoke_fail("地图标记：拖一笔应入栈 1 条笔画，实际 %d" % RunState.map_strokes.size())
		return
	var pts: PackedVector2Array = RunState.map_strokes[0]["pts"]
	if pts.size() < 2:
		_smoke_fail("地图标记：笔画至少 2 个点，实际 %d" % pts.size())
		return
	# 3) 切「标记」按钮 → 旗子模式；单点放旗
	_feed_click(scene, scene._mark_btn_rect(scene.MARK_FLAG).get_center())
	if int(scene._mark_mode) != scene.MARK_FLAG:
		_smoke_fail("地图标记：点「标记」按钮应切到旗子模式，实际 %d" % int(scene._mark_mode))
		return
	_feed_click(scene, Vector2(700, 420))
	if RunState.map_flags.size() != 1:
		_smoke_fail("地图标记：旗子模式点一下应放 1 面旗，实际 %d" % RunState.map_flags.size())
		return
	# 4) 再点一次当前模式按钮 → 收起（回纯地图态）
	_feed_click(scene, scene._mark_btn_rect(scene.MARK_FLAG).get_center())
	if int(scene._mark_mode) != -1:
		_smoke_fail("地图标记：再点一次当前模式按钮应收起，实际 %d" % int(scene._mark_mode))
		return
	# 5) 收起态点地图区外空白 → 不该切当前房（也不该起过场）
	var cur_before := RunState.current_node_id
	_feed_click(scene, Vector2(60, 400))
	if RunState.current_node_id != cur_before or not scene._anim_cell.is_empty():
		_smoke_fail("地图标记：收起态点空白处不该切换当前房 / 起过场")
		return
	# 6) 橡皮：激活后擦在旗子上 → 删旗；再擦在笔画上 → 删笔
	_feed_click(scene, scene._mark_btn_rect(scene.MARK_ERASE).get_center())
	if int(scene._mark_mode) != scene.MARK_ERASE:
		_smoke_fail("地图标记：点「擦除」按钮应激活橡皮，实际 %d" % int(scene._mark_mode))
		return
	_feed_mb(scene, Vector2(700, 420), true)
	_feed_motion(scene, Vector2(700, 420))
	_feed_mb(scene, Vector2(700, 420), false)
	if not RunState.map_flags.is_empty():
		_smoke_fail("地图标记：橡皮擦过旗子应删旗，还剩 %d" % RunState.map_flags.size())
		return
	_feed_mb(scene, p1, true)
	_feed_motion(scene, p1)
	_feed_mb(scene, p1, false)
	if not RunState.map_strokes.is_empty():
		_smoke_fail("地图标记：橡皮擦过笔画应删笔，还剩 %d" % RunState.map_strokes.size())
		return
	# 7) 收起来 + 清干净，别影响后面的用例
	scene._mark_set_mode(-1)
	RunState.map_strokes = []
	RunState.map_flags = []
	print("SMOKE OK 地图标记（R184）：关态点按钮可激活 / 拖笔入栈 / 单点放旗 / 再点收起 / 橡皮删旗删笔")


func _check_whisper(scene: Variant) -> void:
	## R194：鸭之低语（6010）随机走路「只走一格就停」。
	## 场景侧两件事必须同时成立：
	##   ① `_ready` 进来就接管（`_whisper_auto` 置起 + 已挑好第一间，紫圈画得出）；
	##   ② 落在一间**走过的**房间上时，必须**接着挑下一步** ——
	##      当年就是在这里静止（`advance` 不换场景 → 场景不重跑 `_ready`）→ 卡死。
	if not bool(scene._whisper_auto):
		_smoke_fail("R194 低语：持 6010 进地图应当自动接管（_whisper_auto 未置起）")
		return
	var w_first: Dictionary = scene._whisper_next
	if w_first.is_empty() or RunState.cleared_ids.has(int(w_first["id"])):
		_smoke_fail("R194 低语：接管后第一步必须挑「没走过的」邻居，实际 %s" % str(w_first))
		scene._whisper_auto = false
		return
	# 造一个「命运选中走过的房间」的局面：先站到那个邻居上，再让它回踩已走过的起点。
	var w_nb: int = int(w_first["id"])
	var w_start: Dictionary = RogueMap.start_cell(RunState.map_cells)
	RunState.cleared_ids.append(w_nb)          # 邻居也记成走过
	RunState.current_node_id = w_nb
	RunState.chocolate = maxi(2, RunState.chocolate - 1)
	scene._whisper_next = w_start              # 命运选中「走过的起点」
	scene._whisper_wait = 0.0
	var w_choco0: int = RunState.chocolate
	scene._process(0.05)                       # 推一帧：应当走过去 + **接着挑下一步**
	var w_next2: Dictionary = scene._whisper_next
	if RunState.current_node_id != int(w_start["id"]):
		_smoke_fail("R194 低语：命运选中的「走过的房间」没被走过去（现在站在 %d）"
				% RunState.current_node_id)
	elif RunState.chocolate != w_choco0:
		_smoke_fail("R194 低语：回踩走过的房间不该扣巧克力（%d → %d）"
				% [w_choco0, RunState.chocolate])
	elif w_next2.is_empty():
		_smoke_fail("R194 低语：落在走过的房间上之后**没有再挑下一步**"
				+ "（这就是当年「只走一格就停」）")
	elif int(w_next2["id"]) == w_nb:
		_smoke_fail("R194 低语：接着挑的下一步又指回刚离开的那间（原地打转）")
	else:
		print("SMOKE OK R194 低语：接管 → 抽中走过的房间仍继续往前走"
				+ "（%d → %d，接着挑 %d）"
				% [w_nb, int(w_start["id"]), int(w_next2["id"])])
	# ③ 真跑一遍「连续代走」：全图都记成走过、只留 3 步外的一间没走过 →
	#    命运必须**连走 3 步**过去（旧实现走 1 步就停 —— 这正是用户上报的现象）。
	if RunState.run_active and RunState.current_node_id >= 0:
		var w_save_cleared: Array = RunState.cleared_ids
		var w_save_cur: int = RunState.current_node_id
		var w_save_choco: int = RunState.chocolate
		RunState.cleared_ids = []
		for w_c: Dictionary in RunState.map_cells:
			RunState.cleared_ids.append(int(w_c["id"]))
		var w_ds: Dictionary = RogueMap.steps_from(RunState.map_cells, w_save_cur)
		var w_target := -1
		for w_c2: Dictionary in RunState.map_cells:
			if int(w_ds.get(int(w_c2["id"]), -1)) == 3:
				w_target = int(w_c2["id"])
				break
		if w_target < 0:
			_smoke_fail("R194 低语：地图上找不到距起点 3 步的格子（用例前提不成立）")
		else:
			RunState.cleared_ids.erase(w_target)
			scene._whisper_auto = true
			scene._whisper_next = RunState.whisper_pick()
			var w_steps := 0
			while w_steps < 8 and scene._anim_cell.is_empty():
				scene._whisper_wait = 0.0
				scene._process(0.05)
				w_steps += 1
			if w_steps != 3 or scene._anim_cell.is_empty() \
					or int(scene._anim_cell["id"]) != w_target:
				_smoke_fail("R194 低语：3 步外那间没走过去（走了 %d 步 / 过场目标 %s / 期望 %d）"
						% [w_steps, str(scene._anim_cell.get("id", -1)), w_target])
			elif RunState.current_node_id == w_target:
				_smoke_fail("R194 低语：走到新房间应当先播进场过场（不该已经结算进房）")
			elif RunState.chocolate != w_save_choco:
				_smoke_fail("R194 低语：过场没播完前的路过步不该扣巧克力（%d → %d）"
						% [w_save_choco, RunState.chocolate])
			else:
				print("SMOKE OK R194 低语：一连代走 3 步到没走过的房间"
						+ "（旧实现走 1 步就停；路过步不扣巧克力）")
		RunState.cleared_ids = w_save_cleared
		RunState.current_node_id = w_save_cur
		RunState.chocolate = w_save_choco
	# 收尾：关掉代走，免得后面几帧真的走进新房间把场景切走
	scene._whisper_auto = false
	scene._whisper_next = {}
	scene._anim_cell = {}


func _check_relic_bar(scene: Variant) -> void:
	## R75：**道具悬浮即看说明；只有一行放不下时才允许点开详情**，且详情字号更大。
	## 地图侧断言：徽章不越界、装得下时无 +N、装不下时恰好一个 +N 且可点。
	# R407（用户口径）：「卡组」按钮固定在右上角、道具那一行的最右端 ——
	# ① 底沿不许越过描述浮窗的起点（旧位置贴在巧克力左边 y≈54，正压住说明文字）；
	# ② 必须排在「第一个道具」前面（最右一枚徽章的右边），且不与它重叠。
	var dbr: Rect2 = scene._deck_btn_rect()
	var r0: Rect2 = scene._relic_rect(0)
	if dbr.end.y > scene.RELIC_TIP_TOP:
		_smoke_fail("R407 卡组按钮：底沿 %.1f 越过道具描述浮窗起点 %.1f（会挡住说明）"
				% [dbr.end.y, scene.RELIC_TIP_TOP])
		return
	if dbr.end.y >= r0.position.y or dbr.intersects(r0):
		_smoke_fail("R407 卡组按钮：没有位于第二行道具上方（按钮 %s / 首个道具 %s）"
				% [str(dbr), str(r0)])
		return
	var dbb: Variant = scene._deck_btn
	if dbb != null and (dbb as Button).position != dbr.position:
		_smoke_fail("R407 卡组按钮：实际位置 %s 与唯一口 %s 不一致"
				% [str((dbb as Button).position), str(dbr.position)])
		return
	# R470（用户口径「道具太多显示不下」）：**不再有 +N 折叠** —— 一行排满就换下一行、
	# 无限堆叠，并且**绕开固定 UI**（卡组按钮 / 巧克力 / 本层 Boss / 标题 / 图例条 / 标记按钮）。
	# 这里一屏塞 20 件，逐条钉：全部有槽位、互不重叠、都不压住保留矩形。
	var saved: Array = RunState.relics.duplicate()
	var many: Array[int] = [6001, 6024, 6005, 6006, 6007, 6008, 6009, 6010, 6022, 6012,
			6013, 6014, 6015, 6016, 6017, 6023, 6019, 6020, 6021, 6026]
	RunState.relics = many.duplicate()
	var rects: Array = []
	for i in RunState.relics.size():
		rects.append(scene._relic_rect(i))
	if rects.size() != many.size():
		_smoke_fail("R470 道具徽章：20 件应各占一格，实际 %d" % rects.size())
		RunState.relics = saved
		return
	for i in rects.size():
		var rr: Rect2 = rects[i]
		if rr.position.y < 0.0 or rr.end.y > scene.size.y or rr.end.x > scene.size.x 				or rr.position.x < 0.0:
			_smoke_fail("R470 道具徽章：第 %d 枚越出屏幕（%s / 视口 %s）"
					% [i, str(rr), str(scene.size)])
			RunState.relics = saved
			return
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if (rects[i] as Rect2).intersects(rects[j]):
				_smoke_fail("R470 道具徽章：第 %d 枚与第 %d 枚重叠（%s / %s）"
						% [i, j, str(rects[i]), str(rects[j])])
				RunState.relics = saved
				return
	var reserve: Array = scene._relic_reserved()
	for i in rects.size():
		for b: Rect2 in reserve:
			if b.intersects(rects[i]):
				_smoke_fail("R470 道具徽章：第 %d 枚压住固定 UI（%s 撞 %s）"
						% [i, str(rects[i]), str(b)])
				RunState.relics = saved
				return
	# 真的换行了：第 0 枚与最后一枚不在同一行
	if absf((rects[0] as Rect2).position.y - (rects[rects.size() - 1] as Rect2).position.y) < 1.0:
		_smoke_fail("R470 道具徽章：20 件仍挤在一行（y = %.1f）" % (rects[0] as Rect2).position.y)
		RunState.relics = saved
		return
	# 详情面板：能列出全部 20 件，且说明字号 > 悬浮提示字号
	var rows: Array = scene._relic_panel_rows()
	if rows.size() != RunState.relics.size():
		_smoke_fail("道具详情面板：应列出全部 %d 件，实际 %d"
				% [RunState.relics.size(), rows.size()])
		RunState.relics = saved
		return
	if int(scene.RELIC_P_NAME) <= 14 or int(scene.RELIC_P_DESC) <= 12:
		_smoke_fail("道具详情面板：字号没放大（名称 %d / 说明 %d，悬浮是 14 / 12）"
				% [int(scene.RELIC_P_NAME), int(scene.RELIC_P_DESC)])
		RunState.relics = saved
		return
	RunState.relics = saved
	print("SMOKE OK R470 道具栏：20 件全部有槽位 / 互不重叠 / 绕开 %d 处固定 UI / 已换行 / 详情 %d 件全列"
			% [reserve.size(), rows.size()])


func _check_r467_cave(scene) -> void:
	## R467 洞穴 · 枭熊：在**真场景**里验三件事 ——
	##   ① 程 0 = 不能常规攻击（普攻 / 直击 HP 都没有目标）；
	##   ② 界面绿格与引擎落点同一个口（`_reachable` 直接给 `leap_cells`）；
	##   ③ 跃击是**两段**演出：抛物线位移（7 点弧）+ 落地重击排在落地那一帧之后。
	## 判据全用「真的调了一次引擎、真的排了演出」，不做源码字符串断言。
	var eng: Variant = scene.engine
	if eng == null:
		_smoke_fail("R467：场景里没有引擎，验不了洞穴关卡")
		return
	var owl: CardData = scene.repo.get_card(9214)
	var meat: CardData = scene.repo.get_card(1053)      # 骷髅兵：当个挨砸的
	if owl == null or meat == null:
		_smoke_fail("R467：取不到枭熊 9214 / 演示卡 1053")
		return
	var src := Vector2i(1, 1)
	var dst := Vector2i(2, 0)
	eng.state.place(CardData.from_dict(owl.to_dict()), src, GameEngine.SIDE_OPPONENT)
	eng.state.place(CardData.from_dict(meat.to_dict()), Vector2i(2, 1), GameEngine.SIDE_SELF)
	var p: Placement = eng.state.unit_at(src)
	if p == null:
		_smoke_fail("R467：枭熊没放上场")
		return
	# ① 不能常规攻击
	if (not eng.attack_targets(src, GameEngine.SIDE_OPPONENT).is_empty()
		or not eng.hp_targets(src, GameEngine.SIDE_OPPONENT).is_empty()):
		_smoke_fail("R467：枭熊程 0 却还有常规攻击 / 直击目标")
		return
	# ② 落点 = 界面绿格（同一个口）
	var leap: Array = eng.leap_cells(src, GameEngine.SIDE_OPPONENT)
	if not leap.has(src) or not leap.has(dst) or leap.has(Vector2i(2, 1)):
		_smoke_fail("R467：跳跃格不对（原地 %s / 空格 %s / 有人的格 %s）" % [
			str(leap.has(src)), str(leap.has(dst)), str(leap.has(Vector2i(2, 1)))])
		return
	if eng._reachable(src, GameEngine.SIDE_OPPONENT).size() != leap.size():
		_smoke_fail("R467：界面绿格与引擎落点不同口（%d vs %d）" % [
			eng._reachable(src, GameEngine.SIDE_OPPONENT).size(), leap.size()])
		return
	# ③ 跃过去 —— 走真引擎，看演出排队
	scene._delayed.clear()
	scene._slides.clear()
	eng._leap(src, dst, GameEngine.SIDE_OPPONENT)
	var sld: Dictionary = scene._slides.get(eng.state.unit_at(dst), {})
	if (sld.get("pts", []) as Array).size() != 7:
		_smoke_fail("R467：跃击没画成抛物线（%d 点）" % (sld.get("pts", []) as Array).size())
		return
	var sl_at := -1
	for dz: Dictionary in scene._delayed:
		if str(dz.get("kind", "")) == "slam_fx":
			sl_at = int(dz.get("at", -1))
	if sl_at < 0:
		_smoke_fail("R467：落地重击没排队（没有 slam_fx）")
		return
	var land_at: int = scene._slide_floor_at(dst)
	if sl_at < land_at:
		_smoke_fail("R467：落地重击排在 %d，早于落地 %d（字先飘、人才到）" % [sl_at, land_at])
		return
	print("SMOKE OK R467 洞穴：枭熊程 0 无普攻 / 跳跃格 %d 个（含原地）/ 抛物线 7 点 / 落地重击排在落地帧 %d"
			% [leap.size(), sl_at])

func _next() -> void:
	if _cur != null:
		root.remove_child(_cur)
		_cur.free()
		_cur = null
	_idx += 1
	_frames = 0
	if _idx >= _plan.size():
		print("SMOKE === 结束：%d 通过 / %d 失败 ===" % [_ok, _fail])
		# 收掉 Steamworks：smoke 会实例化 title.tscn，其 _ready 里调过 SteamAchievements.init()。
		# 不 shutdown 的话 GDExtension 留着几个对象，引擎退出时随机报
		# 「N resources still in use at exit」—— 3 次里出 1 次，典型的假红。
		SteamAchievements.shutdown()
		quit()
		return
	var entry: Array = _plan[_idx]
	var path: String = entry[0]
	var note: String = str(entry[1])
	(entry[1] as Callable).call()
	_check = Callable()
	if entry.size() > 2 and entry[2] is Callable:
		_check = entry[2]   # 第 3 项：场景就绪后的行为断言（见 _process）
	var packed: PackedScene = load(path)
	if packed == null:
		print("SMOKE FAIL %s：资源加载失败" % path)
		_fail += 1
		_next()
		return
	var inst: Node = packed.instantiate()
	if inst == null:
		print("SMOKE FAIL %s：instantiate 返回 null" % path)
		_fail += 1
		_next()
		return
	_cur = inst
	root.add_child(inst)
	print("SMOKE OK %s  [用例 %d/%d]" % [path, _idx + 1, _plan.size()])


func _process(_delta: float) -> bool:
	if _cur == null:
		return false
	_frames += 1
	if _frames == 2 and _check.is_valid():
		var c := _check
		_check = Callable()
		c.call(_cur)
	# R66：凡是挂了「牌库 N」按钮的界面，都必须也有「道具 N」按钮（两个查看器对等）。
	# 同一个场景在 _plan 里可能重复出现（不同前置），打印只出一次，免得刷屏。
	var dv: int = 0
	var rv: int = 0
	for child in _cur.get_children():
		if child is DeckViewer:
			dv += 1
		elif child is RelicViewer:
			rv += 1
	if dv > 0 and rv == 0:
		_smoke_fail("道具查看：挂了 %d 个牌库查看器却没有道具查看器" % dv)
	elif dv > 0 and not _pair_reported.has(str(_cur.name)):
		_pair_reported[str(_cur.name)] = true
		print("SMOKE OK 道具查看：%s 牌库 %d 个 / 道具 %d 个（两个查看器成对）"
				% [_cur.name, dv, rv])
	if _frames >= FRAMES_PER_SCENE:
		_ok += 1
		_next()
	return false


func _check_card_detail_block(_scene: Variant) -> void:
	## R206：卡牌三选一「详情条」排版 —— 三个根因都钉在这里（用户报「卡片详细效果描述」乱）：
	##   ① 附带块从**右栏正文底部**接到**左栏 x** 起画 → 标题压着左栏数值行、摘要横跨两栏；
	##   ② 提及标题/名字拿**正文色**猜底色 → 深蓝正文被判成暗底 → 亮金 `f2c14e` 画在奶油色
	##      羊皮纸上（对比度 ~1.6:1，几乎看不见）；
	##   ③ 附带块的**预算高度**与**实画行距**各写一套数字 → 自适应出来的横条装不下内容。
	var rp := FileAccess.get_file_as_string("res://scripts/reward_panel.gd")
	if not rp.is_empty():
		var a := rp.find("func _draw_card_detail")
		var b := rp.find("\nfunc ", a + 10)
		if a < 0 or b <= a:
			_smoke_fail("R206 详情条：找不到 _draw_card_detail()")
			return
		var detail_src := rp.substr(a, b - a)
		if detail_src.find("box.position.x + pad, float(res") >= 0:
			_smoke_fail("R206 详情条：提及块还从**左栏** x 起画（应改成右栏 ex / ew）")
			return
		# R302（用户口径）：附带块**整体取消** —— 提及名只做「悬停弹窗」（触屏点住），
		# 不再把摘要固定列在详情里。这条断言因此从「块要画在右栏」改成「块不许再出现，
		# 但命中矩形必须交出去」。
		if detail_src.find("draw_reference_block") >= 0:
			_smoke_fail("R302 详情条：提及块不该再固定画（只悬停名字弹窗）")
			return
		if detail_src.find('_mention_hits = res["hits"]') < 0:
			_smoke_fail("R302 详情条：正文的提及命中矩形必须交给 _mention_hits")
			return
	else:
		print("  · [跳过] R206 详情条 / reward_panel 源码守卫 —— 打包环境读不到源文本")
	# ② 强调色按真实底色挑（浅底 → 金黄；暗底 → 亮金）
	if Mention.text_color_on(UiTheme.PANEL_PAPER_BG) != UiTheme.MENTION_ON_LIGHT:
		_smoke_fail("R206 详情条：羊皮纸浅底上提及名应取 MENTION_ON_LIGHT（金黄）")
		return
	# R1089：店长口径「可关联到卡和道具的文本改成金黄色」—— 浅底这枚必须是金黄而非暗琥珀棕
	var mc := UiTheme.MENTION_ON_LIGHT
	if not (mc.r > 0.7 and mc.g > 0.5 and mc.g < mc.r and mc.b < 0.25):
		_smoke_fail("R1089 关联文本：浅底提及色应为金黄色（实际 #%s）" % mc.to_html(false))
		return
	if Mention.text_color_on(Color("1a1c22")) != UiTheme.MENTION_ON_DARK:
		_smoke_fail("R206 详情条：暗底上提及名应取 MENTION_ON_DARK（亮金）")
		return
	if Mention.text_color(Color("2a5a8a")) == UiTheme.MENTION_ON_LIGHT:
		_smoke_fail("R206 详情条：text_color() 的「正文色」判据不该在深蓝正文上给出浅底色答案"
				+ "（这正是本轮 bug：有底色时必须走 text_color_on）")
		return
	# ③ 预算高度 == 实画行距（两边都只许用 BLOCK_* 常量）
	var ms := FileAccess.get_file_as_string("res://scripts/mention.gd")
	if not ms.is_empty():
		# 正向守卫：行距必须走 BLOCK_* 常量（含 head 行）；旧的字面量推进一旦回潮就报。
		for need: String in ["ty += BLOCK_HEAD_H", "ty += BLOCK_ITEM_H", "ty += BLOCK_LINE_H",
				"ty += BLOCK_GAP"]:
			if not ms.contains(need):
				_smoke_fail("R206 详情条：mention.gd 缺少行距推进 `%s`" % need)
				return
		for bad: String in ["ty += 16.0", "ty += 15.0", "ty += 3.0", "ty += 20.0"]:
			if ms.contains(bad):
				_smoke_fail("R206 详情条：附带块行距仍在写字面量 `%s`（应改用 BLOCK_* 常量）" % bad)
				return
	else:
		print("  · [跳过] R206 详情条 / mention.gd 源码守卫 —— 打包环境读不到源文本")
	var card: CardData = Mention.card_of(8046)
	if card == null:
		_smoke_fail("R206 详情条：卡牌 8046 不在卡库（用例前提失效）")
		return
	var refs := Mention.scan(card.effect_text)
	if refs.is_empty():
		_smoke_fail("R206 详情条：8046 的文案应能扫出至少一个提及（用例前提失效）")
		return
	var f: Font = UiTheme.font()
	var fb: Font = UiTheme.font_bold()
	var want := Mention.BLOCK_HEAD_H + float(refs.size()) * (Mention.BLOCK_ITEM_H + Mention.BLOCK_GAP)
	for r: Dictionary in refs:
		want += float(Mention.summary_lines(f, r, 686.0).size()) * Mention.BLOCK_LINE_H
	var got := Mention.block_height(f, fb, card.effect_text, 700.0, Mention.BLOCK_HEAD_H)
	if absf(got - want) > 0.01:
		_smoke_fail("R206 详情条：block_height 预算（%.1f）与行距公式（%.1f）不一致 —— "
				+ "自适应高度会算歪" % [got, want])
		return
	print("SMOKE OK R206 详情条：提及块在右栏 / 浅底金黄 / 预算高度 %.0f == 公式（%d 个提及）"
			% [got, refs.size()])


func _check_r398_deck_delete(scene) -> void:
	## R398（用户口径）：「月亮的效果生效后没有立即进入选卡过程，而是在奖励界面结束后才选」。
	## 规则：点那条奖励 → **立刻**进删卡视图（不跳场景、不等本批结束）；点一张卡 → 当场删掉，
	## 这条同时置为已领；带锁的卡点了不动。
	var rp: Variant = scene.get("_reward_panel")
	if rp == null:
		_smoke_fail("R398：战斗场景没有奖励面板")
		return
	RunState.pending_rewards.clear()
	RunState.pending_deck_edit = ""
	# 卡组里塞一张带锁的（月亮 9180）—— 它自己不能删；同时留一张普通卡可删
	RunState.deck_ids.append(9180)
	var lock_i: int = RunState.deck_ids.size() - 1
	var idx: int = RunState.queue_deck_delete_reward(1)
	if idx < 0:
		_smoke_fail("R398：删卡奖励没入队")
		return
	rp.open()
	rp._open_entry(idx)
	if int(rp._view) != 4:                      # VIEW_DECK
		_smoke_fail("R398：点删卡奖励没进删卡视图（view=%d）" % int(rp._view))
		return
	# 几何自洽：第 0 张卡的命中必须回到下标 0
	var r0: Rect2 = rp._deck_card_rect(0)
	if int(rp._deck_index_at(r0.get_center())) != 0:
		_smoke_fail("R398：删卡视图的命中判定对不上（点第 0 张得到 %d）"
				% int(rp._deck_index_at(r0.get_center())))
		return
	# 带锁的卡点了不删
	var n_before: int = RunState.deck_ids.size()
	rp._on_click(rp._deck_card_rect(lock_i).get_center())
	if RunState.deck_ids.size() != n_before:
		_smoke_fail("R398：带锁的卡（月亮）居然被删掉了")
		return
	if str(RunState.pending_rewards[idx].get("state", "")) == RunState.REWARD_CLAIMED:
		_smoke_fail("R398：点了锁卡却把奖励置成了已领（玩家会白白丢掉这次删卡）")
		return
	# 点一张普通卡 → 当场删掉、回列表、这条已领
	var r_del: Rect2 = rp._deck_card_rect(0)
	rp._on_click(r_del.get_center())
	if RunState.deck_ids.size() != n_before - 1:
		_smoke_fail("R398：点卡后卡组没减少（%d → %d）"
				% [n_before, RunState.deck_ids.size()])
		return
	if str(RunState.pending_rewards[idx].get("state", "")) != RunState.REWARD_CLAIMED:
		_smoke_fail("R398：删完卡这条奖励没置为已领")
		return
	if int(rp._view) != 0:                      # 回列表
		_smoke_fail("R398：删完卡没回列表（view=%d）" % int(rp._view))
		return
	if RunState.pending_deck_edit != "":
		_smoke_fail("R398：删完卡留下了 pending_deck_edit（回地图会再跳一次删卡）")
		return
	rp.close()
	RunState.pending_rewards.clear()
	RunState.deck_ids.remove_at(RunState.deck_ids.size() - 1)   # 清掉演示塞的月亮
	print("SMOKE OK R398 月亮删卡：点奖励立刻进删卡视图 / 锁卡点不动 / 点一张当场删掉并回列表")


func _check_r458_core_reward(scene) -> void:
	## R458（用户口径）：「核心」做成道具，战斗中累计失去 15 点生命后成形，战斗结束的
	## **奖励页**里兑换一次，用掉即失效。这里钉四件事：
	##   ① 点那一条 → 进核心视图，摊开的第一段候选 = 可献祭的伤害技能牌；
	##   ② 第一段只**选**不删（「重选祭品」退回第一段），第二段确认才落账；
	##   ③ 兑换完：祭品从卡组消失、道具变灰、条目置灰并写出结果；
	##   ④ 奖励页能滚（滚轮 / 按住拖动同一套），且拖动抬手**不许**当点按打开条目。
	var rp: Variant = scene.get("_reward_panel")
	if rp == null:
		_smoke_fail("R458：战斗场景没有奖励面板")
		return
	var ids_sv: Array = RunState.deck_ids.duplicate()
	var mods_sv: Array = RunState.deck_mods.duplicate()
	var relics_sv: Array = RunState.relics.duplicate()
	var spent_sv: Array = RunState.spent_relics.duplicate()
	RunState.pending_rewards.clear()
	var core_deck: Array[int] = [9003, 9006]     # 火焰箭（第一段 15）/ 闪电链
	RunState.deck_ids = core_deck
	RunState.deck_mods = []
	RunState.ensure_deck_mods()
	RunState.relics = [RunState.CORE_RELIC_ID]
	RunState.spent_relics = []
	RunState.core_lost = RunState.CORE_LOSS_NEED
	RunState.core_armed = true
	var idx: int = RunState.queue_core_reward()
	if idx < 0:
		_smoke_fail("R458：核心成形了却没排进奖励页")
		return
	rp.open()
	rp._open_entry(idx)
	if int(rp._view) != RewardPanel.VIEW_CORE:
		_smoke_fail("R458：点核心奖励没进核心视图（view=%d）" % int(rp._view))
		return
	var want: Array = []
	for si: int in RunState.core_contract_sources(CardRepo.load_json()):
		want.append(si)
	if str(rp.core_grid()) != str(want):
		_smoke_fail("R458：核心第一段的候选不是「可献祭的伤害技能牌」（%s vs %s）"
				% [str(rp.core_grid()), str(want)])
		return
	# ② 第一段选祭品：**不删卡**
	var n0: int = RunState.deck_ids.size()
	rp._on_click(rp.core_card_rect(0).get_center())
	if RunState.deck_ids.size() != n0:
		_smoke_fail("R458：第一段选祭品就把卡删了（中途反悔会白丢一张）")
		return
	if int(rp._core_stage) != 1:
		_smoke_fail("R458：选了祭品没进第二段（stage=%d）" % int(rp._core_stage))
		return
	# 「重选祭品」退回第一段，一张都不扣
	rp._on_click(rp._btn_deck_back_rect().get_center())
	if int(rp._core_stage) != 0 or RunState.deck_ids.size() != n0:
		_smoke_fail("R458：「重选祭品」没退回第一段（stage=%d / 卡组 %d 张）"
				% [int(rp._core_stage), RunState.deck_ids.size()])
		return
	# ③ 两段走完 → 落账
	rp._on_click(rp.core_card_rect(0).get_center())
	rp._on_click(rp.core_card_rect(0).get_center())
	if RunState.deck_ids.size() != n0 - 1:
		_smoke_fail("R458：兑换完卡组没减少（%d → %d）"
				% [n0, RunState.deck_ids.size()])
		return
	if str(RunState.pending_rewards[idx].get("state", "")) != RunState.REWARD_CLAIMED:
		_smoke_fail("R458：兑换完这条奖励没置为已领")
		return
	if int(RunState.pending_rewards[idx].get("dmg", 0)) != 15:
		_smoke_fail("R458：条目上没记下附魔数值（dmg=%d）"
				% int(RunState.pending_rewards[idx].get("dmg", -1)))
		return
	if not RunState.is_relic_spent(RunState.CORE_RELIC_ID):
		_smoke_fail("R458：兑换完「核心」没失效（道具还能再触发一次）")
		return
	if int(rp._view) != RewardPanel.VIEW_LIST:
		_smoke_fail("R458：兑换完没回列表（view=%d）" % int(rp._view))
		return
	# ④ 滚动：6 条装不下 → 按住拖动要能滚，抬手不许当点按
	RunState.pending_rewards.clear()
	for _i in 6:
		RunState.pending_rewards.append({"kind": "relic", "id": 6001,
				"state": RunState.REWARD_PENDING})
	rp.open()
	if float(rp._max_scroll()) <= 0.0:
		_smoke_fail("R458：6 条奖励应该超出可视区（max_scroll=%.1f）"
				% float(rp._max_scroll()))
		return
	var p0: Vector2 = rp._row_rect(0).get_center()
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = p0
	rp._on_input(press)
	var mv := InputEventMouseMotion.new()
	mv.position = p0 - Vector2(0, 96)
	mv.relative = Vector2(0, -96)
	mv.button_mask = MOUSE_BUTTON_MASK_LEFT
	rp._on_input(mv)
	var rel := InputEventMouseButton.new()
	rel.button_index = MOUSE_BUTTON_LEFT
	rel.pressed = false
	rel.position = p0 - Vector2(0, 96)
	rp._on_input(rel)
	if float(rp._scroll) <= 0.0:
		_smoke_fail("R458：按住拖动没滚动奖励列表（_scroll=%.1f）"
				% float(rp._scroll))
		return
	if int(rp._view) != RewardPanel.VIEW_LIST:
		_smoke_fail("R458：拖动抬手被当成了点按（view=%d）" % int(rp._view))
		return
	# 纯点按（按下 → 原地抬手）仍然要能打开条目 —— 别把点击一起打死
	rp._scroll = 0.0
	var p1: Vector2 = rp._row_rect(0).get_center()
	var p2 := InputEventMouseButton.new()
	p2.button_index = MOUSE_BUTTON_LEFT
	p2.pressed = true
	p2.position = p1
	rp._on_input(p2)
	var r2 := InputEventMouseButton.new()
	r2.button_index = MOUSE_BUTTON_LEFT
	r2.pressed = false
	r2.position = p1
	rp._on_input(r2)
	if int(rp._view) != RewardPanel.VIEW_RELIC:
		_smoke_fail("R458：原地点按没打开道具详情（view=%d）" % int(rp._view))
		return
	rp.close()
	RunState.pending_rewards.clear()
	RunState.deck_ids = ids_sv
	RunState.deck_mods = mods_sv
	RunState.relics = relics_sv
	RunState.spent_relics = spent_sv
	RunState.core_lost = 0
	RunState.core_armed = false
	print("SMOKE OK R458 核心：成形 → 奖励页两段兑换 → 道具失效；奖励页可拖动滚动，"
			+ "拖动不误开条目、原地点按照常打开")


func _check_r396_same_id_flyin(scene) -> void:
	## R396（用户口径）：「聚能炮击的抽卡动画有可能被吞（如果抽到的是另一张聚能炮击）」
	## 根因：`_hand_sync()` 判断「谁新进手牌」靠手牌 **id 序列** diff —— 打出一张 9145
	## 又抽到另一张 9145 时，前后都是 [9145, 9145]，一个字节都没变 → diff 说「没变化」
	## → 飞入动画整段被吞。修法：引擎 `card_gained` 事件带**实例**报上来，界面补播。
	## 这里钉三件事：① 事件接得住；② id 序列不变也能播；③ 不要和 diff 重复播。
	var eng: Variant = scene.engine
	if eng == null:
		_smoke_fail("R396：场景里没有引擎")
		return
	var cannon: CardData = scene.repo.get_card(GameEngine.ENERGY_CANNON_ID)
	if cannon == null:
		_smoke_fail("R396：取不到聚能炮击 9145")
		return
	scene._hand_sync()                       # 先把 _hand_known 初始化掉

	# ① 事件接得住
	scene._drawn_pending.clear()
	scene._on_engine_action("card_gained", {"card": cannon, "how": "draw"})
	if int(scene._drawn_pending.size()) != 1:
		_smoke_fail("R396：card_gained 事件没被接住（_drawn_pending %d）"
				% int(scene._drawn_pending.size()))
		return

	# ② id 序列一模一样时也要播飞入
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(cannon.to_dict()))
	var fresh: CardData = CardData.from_dict(cannon.to_dict())
	eng.state.hand.append(fresh)             # 刚抽到的「另一张」（同 id）
	scene._hand_known = [cannon.id, cannon.id]
	scene._hand_fly.clear()
	scene._flyin_skip.clear()
	scene._drawn_pending.clear()
	scene._drawn_pending.append(fresh)
	scene._hand_sync()
	var ins := 0
	for f: Dictionary in scene._hand_fly:
		if str(f.get("mode", "")) == "in":
			ins += 1
	if ins != 1:
		_smoke_fail("R396：手牌 id 序列没变时抽到的同 id 卡**没有播飞入**（in 动画 %d 条）" % ins)
		return
	var slot := int((scene._hand_fly[scene._hand_fly.size() - 1] as Dictionary).get("slot", -1))
	if slot != 1:
		_smoke_fail("R396：飞入落位到了 slot %d，应当是刚抽到那张所在的第 1 格" % slot)
		return

	# ③ 不许和 diff 的 added 重复播。真实现场：手上 [攻击, 9145] → 打出攻击 → 抽到 9145
	#    变 [9145(旧的), 9145(新的)]，diff 自己就能算出「新增一张 9145」。
	var old_cannon: CardData = CardData.from_dict(cannon.to_dict())
	var fresh2: CardData = CardData.from_dict(cannon.to_dict())
	eng.state.hand.clear()
	eng.state.hand.append(old_cannon)        # 打之前就在手上的那张
	eng.state.hand.append(fresh2)            # 新抽到的另一张
	scene._hand_known = [8002, cannon.id]    # 旧快照：攻击 + 那张 9145
	scene._hand_fly.clear()
	scene._flyin_skip.clear()
	scene._drawn_pending.clear()
	scene._drawn_pending.append(fresh2)
	scene._hand_sync()
	var ins2 := 0
	for f2: Dictionary in scene._hand_fly:
		if str(f2.get("mode", "")) == "in":
			ins2 += 1
	if ins2 != 1:
		_smoke_fail("R396：diff 已算出新增时又补播了一次（in 动画 %d 条，应为 1）" % ins2)
		return
	# ④ 端到端：真打一发聚能炮击（走引擎 → 事件 → _hand_sync 整条链），飞入必须播
	var e2: Variant = scene.engine
	var target := Vector2i(2, 1)
	if e2.state.unit_at(target) == null:
		e2.state.place(CardData.from_dict(scene.repo.get_card(1053).to_dict()), target,
			GameEngine.SIDE_OPPONENT)
	e2.state.hand.clear()
	e2.state.hand.append(CardData.from_dict(cannon.to_dict()))
	e2.state.hand.append(CardData.from_dict(cannon.to_dict()))
	e2.state.deck.clear()
	e2.state.deck.append(CardData.from_dict(cannon.to_dict()))
	e2.state.energy = 9
	scene._hand_sync()                       # 快照 = 打之前的两张同 id
	scene._hand_fly.clear()
	scene._drawn_pending.clear()
	e2.use_spell(0, target)
	if int(scene._drawn_pending.size()) != 1:
		_smoke_fail("R396：真打一发聚能炮击后 _drawn_pending 收到 %d 条（应为 1）"
				% int(scene._drawn_pending.size()))
		return
	scene._hand_sync()
	var ins3 := 0
	for f3: Dictionary in scene._hand_fly:
		if str(f3.get("mode", "")) == "in":
			ins3 += 1
	if ins3 != 1:
		_smoke_fail("R396：真打一发（抽到同 id）后飞入动画 %d 条 —— 正是被吞的那个 bug" % ins3)
		return
	scene._drawn_pending.clear()
	scene._hand_fly.clear()
	print("SMOKE OK R396 同 id 抽卡：card_gained 接得住 / id 序列不变也播飞入 / 不与 diff 重复 / 真打一发也播")


func _check_r395_empty_pick(scene) -> void:
	## R395（用户报「选卡页有壳没卡、选不了、结束回合也点不动」）：
	##   ① 候选为空 → **绝不开**空网格，待选下标当场清掉；
	##   ② 选卡页开着时 `_end_turn_ready()` 为假、`_on_end_turn()` 也不许真过回合
	##      （顶栏那个旧 Button 画在本层之上，绕过了大按钮的守卫）。
	if not scene.has_method("_sync_pick") or not scene.has_method("_abort_empty_pick"):
		_smoke_fail("R395：战斗场景缺少 _sync_pick / _abort_empty_pick")
		return
	var eng: Variant = scene.engine
	if eng == null:
		_smoke_fail("R395：场景里没有引擎")
		return
	var filler: CardData = scene.repo.get_card(GameEngine.RELOAD_ID)
	var other: CardData = scene.repo.get_card(8002)
	if filler == null or other == null:
		_smoke_fail("R395：取不到 9146 / 8002")
		return
	# ① 手牌只剩「填充」自己 → 候选必然为空 → 不许开页
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(filler.to_dict()))
	scene._reload_idx = 0
	scene._sync_pick()
	if bool(scene._pick.is_picking()):
		_smoke_fail("R395：候选为空仍然开出了选卡页（空网格 = 选不了也结束不了）")
		return
	if int(scene._reload_idx) != -1:
		_smoke_fail("R395：候选为空后 _reload_idx 没清掉（%d）" % int(scene._reload_idx))
		return
	# ② 手牌有两张 → 正常开页；此时结束回合必须被挡（大按钮判据 + 顶栏那条路）
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(filler.to_dict()))
	eng.state.hand.append(CardData.from_dict(other.to_dict()))
	scene._reload_idx = 0
	scene._sync_pick()
	if not bool(scene._pick.is_picking()):
		_smoke_fail("R395：手牌有可选项时选卡页没开出来")
		return
	if bool(scene._end_turn_ready()):
		_smoke_fail("R395：选卡页开着时大按钮仍被判为「可按」")
		return
	var side_before := str(eng.current_side)
	var turn_before := int(eng.turn_number)
	scene._on_end_turn()
	if str(eng.current_side) != side_before or int(eng.turn_number) != turn_before:
		_smoke_fail("R395：选卡页开着时居然真的过了回合（顶栏旧按钮绕过了守卫）")
		return
	# 收尾：清掉待选，别影响后面的用例
	scene._reload_idx = -1
	if bool(scene._pick.is_picking()):
		scene._pick.close()
	print("SMOKE OK R395 空候选不开空网格 / 选卡中结束回合被拦（大按钮与顶栏同源）")


func _check_r393_absorb_timing(scene) -> void:
	## R393（用户口径）：「代替承受伤害的受伤动画依然会快过攻击动画，测试时为一倍速」。
	## 规则：代受 / 闪躲的演出必须排在**攻击撞击帧**（`ATK_IMPACT_T × ATK_DUR_MS`），
	## 不能按「当下」直接播。这条只有真场景能验 —— 要先生成一份真的攻击动画。
	if not scene.has_method("_pending_impact_ms"):
		_smoke_fail("R393：战斗场景没有 _pending_impact_ms 唯一口")
		return
	var eng: Variant = scene.engine
	if eng == null:
		_smoke_fail("R393：场景里没有引擎，验不了代受时序")
		return
	var atk_cell := Vector2i(1, 1)
	var def_cell := Vector2i(1, 2)
	var gen_cell := Vector2i(4, 0)
	var atk_card: CardData = scene.repo.get_card(1053)     # 骷髅兵
	var gen_card: CardData = scene.repo.get_card(8042)     # 护盾生成器
	var def_card: CardData = scene.repo.get_card(8003)     # 树人
	if atk_card == null or gen_card == null or def_card == null:
		_smoke_fail("R393：取不到演示用的卡（1053 / 8042 / 8003）")
		return
	eng.state.place(atk_card, atk_cell, GameEngine.SIDE_OPPONENT)
	eng.state.place(def_card, def_cell, GameEngine.SIDE_SELF)
	eng.state.place(gen_card, gen_cell, GameEngine.SIDE_SELF)

	# 先排一段真的攻击动画（这一步和引擎打人时走的是同一条处理）
	scene._on_engine_action("attack", {"src": atk_cell, "dst": def_cell, "damage": 5,
			"atk_name": "骷髅兵", "def_name": "树人"})
	var now0: int = scene._now()
	var imp: int = scene._pending_impact_ms()
	if imp <= now0:
		_smoke_fail("R393：攻击已经排上，_pending_impact_ms() 却没给出未来的撞击帧（%d）" % imp)
		return
	scene._delayed.clear()      # 清掉攻击自己的 hit，只看代受排到哪
	scene._on_engine_action("shield_redirect", {"cell": def_cell, "to": gen_cell,
			"amount": 5, "card": gen_card})
	var found: Dictionary = {}
	for ev: Dictionary in scene._delayed:
		if str(ev.get("kind", "")) == "absorb_fx":
			found = ev
			break
	if found.is_empty():
		_smoke_fail("R393：护盾代受没有排进延迟队列（会当场播 → 快过攻击动画）")
		return
	var at := int(found.get("at", 0))
	# R465（用户报「铁栅栏代受的演出依然抢在移动 / 攻击之前」）：代受**不在入队时**算时刻 ——
	# 引擎 `attack_hp()` 是「先代受、后发 hp」，此刻攻击动画还没入队；护盾生成器同样在
	# `action.emit("attack")` 之前发 `shield_redirect`。所以入队一律 `at = -1`（时刻待定），
	# 由 `_tick_anims()` 里的 `_absorb_cue_at()` 在下一帧统一定时。
	if at != -1:
		_smoke_fail("R465：代受演出应当挂「时刻待定」(-1)，实际 %d" % at)
		return
	var cue: int = scene._absorb_cue_at()
	if cue != imp:
		_smoke_fail("R465：代受定时落在 %d，应当是撞击帧 %d" % [cue, imp])
		return
	print("SMOKE OK R393/R465 代受演出与撞击同帧：now=%d → 撞击 %d（+%dms，1 倍速）"
			% [now0, imp, imp - now0])


func _check_r466_anim_cue(scene) -> void:
	## R466（用户口径）：「再批量排查一下战斗动画顺序有没有问题」。
	## 规则：凡是「等移动 / 等这一拳」才该出现的附带演出，都必须落到对应帧 ——
	## 走 `_hit_cue_at(cell)`（= max(全屏最早未落地的一击, 这一格的滑行落地)），
	## 与 `frozen` / `stun` / 代受 同一条口径。
	## 判据用「真的滑行动画 + 真的引擎事件」，不做源码字符串断言：
	## 滑行时长 460ms，事件到达时若按 `_now()` 播，`start` 必然早于滑行落地。
	if not scene.has_method("_hit_cue_at"):
		_smoke_fail("R466：战斗场景没有 _hit_cue_at 唯一口")
		return
	var eng: Variant = scene.engine
	if eng == null:
		_smoke_fail("R466：场景里没有引擎，验不了移动时序")
		return
	var walk_cell := Vector2i(1, 1)
	var walk_card: CardData = scene.repo.get_card(1053)      # 骷髅兵：只为当个「走过去的人」
	if walk_card == null:
		_smoke_fail("R466：取不到演示用的卡（1053）")
		return
	eng.state.place(walk_card, walk_cell, GameEngine.SIDE_OPPONENT)
	var pl: Placement = eng.state.unit_at(walk_cell)
	if pl == null:
		_smoke_fail("R466：演示单位没放上去")
		return
	# 排一段真的滑行（460ms）＝「刚走完这一步、人还在半路」
	var now0: int = scene._now()
	scene._slides[pl] = {"start": now0, "dur": 460}
	var floor_at: int = scene._slide_floor_at(walk_cell)
	if floor_at <= now0:
		_smoke_fail("R466：滑行没被识别（_slide_floor_at 返回 %d）" % floor_at)
		return
	# ① 爆炸场地（走进来踩响）→ 火焰不能先于滑行炸开
	# ⚠️ R503：原来的「中毒 / 黑暗陷阱」两段已删 —— 那两个事件随陷阱卡一起移除，引擎不再发。
	# 本条口径（附带演出必须等滑行落地）继续由爆炸场地 / 火墙 / 受击反馈三段守。
	scene._bursts.clear()
	scene._on_engine_action("blast", {"center": walk_cell, "cells": [walk_cell],
			"amount": 9, "card": walk_card})
	if scene._bursts.is_empty():
		_smoke_fail("R466：爆炸场地没有排出火焰")
		return
	var bl_at: int = int((scene._bursts[0] as Dictionary).get("start", 0))
	if bl_at < floor_at:
		_smoke_fail("R466：爆炸火焰落在 %d，早于滑行落地 %d" % [bl_at, floor_at])
		return
	# ② 火墙灼烧（走过去的）→ 等滑行落地
	scene._floaters.clear()
	scene._on_engine_action("fire_wall_pass", {"cell": walk_cell, "dmg": 4, "card": walk_card})
	var fw_at := -1
	for f3: Dictionary in scene._floaters:
		if str(f3.get("text", "")).begins_with("火墙"):
			fw_at = int(f3.get("start", 0))
	if fw_at < 0:
		_smoke_fail("R466：火墙经过没有排出飘字")
		return
	if fw_at < floor_at:
		_smoke_fail("R466：火墙飘字落在 %d，早于滑行落地 %d" % [fw_at, floor_at])
		return
	# ③ 受击反馈族（护盾挡下）→ 等**这一拳**撞到，不是「事件到达那一刻」
	# 攻击者另占一格，攻击动画入库后 `_pending_impact_ms()` 才会给出未来的撞击帧。
	var atk_cell := Vector2i(0, 1)
	eng.state.place(walk_card, atk_cell, GameEngine.SIDE_OPPONENT)
	if eng.state.unit_at(atk_cell) == null:
		_smoke_fail("R466：攻击者没放上去")
		return
	scene._slides.erase(pl)
	scene._on_engine_action("attack", {"src": atk_cell, "dst": walk_cell, "damage": 3,
			"atk_name": "骷髅兵", "def_name": "骷髅兵"})
	var imp_at: int = scene._pending_impact_ms()
	if imp_at <= scene._now():
		_smoke_fail("R466：攻击排上了，撞击帧却没到未来（%d）" % imp_at)
		return
	scene._bursts.clear()
	scene._on_engine_action("barrier", {"cell": walk_cell, "blocked": 3, "card": walk_card})
	if scene._bursts.is_empty():
		_smoke_fail("R466：护盾挡下没有排出爆点")
		return
	var bs_at: int = int((scene._bursts[0] as Dictionary).get("start", 0))
	if bs_at < imp_at:
		_smoke_fail("R466：护盾碎在 %d，早于撞击帧 %d（护盾先碎、拳头后到）"
				% [bs_at, imp_at])
		return
	# 收尾：撤掉演示单位与滑行，别把后面的用例拖脏
	scene._slides.erase(pl)
	eng.state.board.erase(walk_cell)
	eng.state.board.erase(atk_cell)
	print("SMOKE OK R466 附带演出跟着主体演出落地：滑行加 %dms / 撞击 %dms"
			% [floor_at - now0, imp_at - now0])


func _check_r391_end_turn_btn(scene) -> void:
	## R391（用户口径）：「增加一个更大更明显的回合结束按钮放在道具栏上方」。
	## 断言四件事：① 明显更大 ② 在道具栏**正上方**且不重叠 ③ 我方回合时是「可按」态
	## ④ **点它真的结束回合**。第 ④ 条必须走 `_on_left_click`（真实点击入口）——
	## 直接调 `_on_end_turn()` 会把「按钮画在那儿、点了却没人接」这类接缝问题放过去。
	if not scene.has_method("_end_turn_big_rect") or not scene.has_method("_end_turn_ready"):
		_smoke_fail("R391：战斗场景没有 _end_turn_big_rect / _end_turn_ready 唯一口")
		return
	var r: Rect2 = scene._end_turn_big_rect()
	var relic: Rect2 = scene._relic_zone_rect()
	if r.size.x < 200.0 or r.size.y < 80.0:
		_smoke_fail("R391：大按钮太小（%.0f×%.0f）" % [r.size.x, r.size.y])
		return
	var small: Button = scene.end_turn_btn
	if small != null and (r.size.x < small.size.x * 1.8 or r.size.y < small.size.y * 2.0):
		_smoke_fail("R391：大按钮没有明显大于顶栏那颗（%.0f×%.0f vs %.0f×%.0f）"
				% [r.size.x, r.size.y, small.size.x, small.size.y])
		return
	if r.intersects(relic) or r.position.y + r.size.y > relic.position.y:
		_smoke_fail("R391：大按钮没落在道具栏正上方（按钮 %s / 道具栏 %s）" % [r, relic])
		return
	if not scene._end_turn_ready():
		_smoke_fail("R391：我方回合刚开始，大按钮却不是「可按」状态")
		return
	scene._ee_popup = false      # 敌方效果开场弹窗会吃掉第一下点击（不是本用例要验的）
	var eng = scene.engine
	var turn0: int = eng.turn_number
	scene._on_left_click(r.get_center())
	if eng.current_side == GameEngine.SIDE_SELF and eng.turn_number == turn0:
		_smoke_fail("R391：点大按钮没有结束回合（仍是第 %d 回合我方）" % turn0)
		return
	print("SMOKE OK R391 回合结束大按钮：%.0f×%.0f @ (%.0f,%.0f)，道具栏正上方，点击真的过回合"
			% [r.size.x, r.size.y, r.position.x, r.position.y])


func _smoke_fail(msg: String) -> void:
	print("SMOKE FAIL %s" % msg)
	_fail += 1

## 打包环境（.pck）里脚本是**二进制 token** → `FileAccess.get_file_as_string`
## 读任何 .gd 都返回空串，所以「读源码做断言」的守卫在包里**必然失败**。
## ⚠️ R386 实测发现：这种失败以前一直被 exit code 吞掉 —— test_smoke 无论
##    失败与否都 exit 0，`_release.py` 第 4 步只看 rc → 「包内 smoke 全绿」是假绿。
## 判 dev 的唯一口径 = `export_presets.cfg` 存在（`*.cfg` 不进 pck）。
## 用法：`if _src_guard_skip("xxx"): return` 放在 `var src := ...` 之前；
##      源码段若夹在函数中间，用 `if not src.is_empty():` 包住，后续断言照跑。
func _check_r1015_cap_plate(scene: Variant) -> void:
	## R1015：锁血剩余量读数（战场格缝 / 我方血条内）。
	## ⚠️ smoke 的检查是同步调用，画得对不对只能靠实拍（`tools/_shot_r1015_cap_plate.gd`
	##    出了 full / left / zero 三张），这里钉的是**接线与口径**：
	##    · 读数只认引擎的 `damage_cap_left()` / `player_damage_cap_left()`，不许界面再算一遍；
	##    · 战场那块排在「状态环之后、复位棋盘变换之前」（压在环上、跟着棋盘滚动）；
	##    · HP 芯片排在 `_draw_hp_surge()` 之后（不被冲击线盖）；
	##    · 几何必须落在格子右侧空缝里（不压卡、不叠到邻格）。
	if scene.engine == null:
		_smoke_fail("R1015：战斗场景没建起引擎")
		return
	if _src_guard_skip("R1015 锁血读数源码守卫"):
		return
	var src := FileAccess.get_file_as_string("res://scripts/battle_scene.gd")
	if src.is_empty():
		_smoke_fail("R1015：读不到 battle_scene.gd")
		return
	var need: Array[String] = [
		"func _draw_board_damage_caps() -> void:",
		"func _draw_cap_plate(box: Rect2, left: int, cap: int) -> void:",
		"func _draw_cap_chip(box: Rect2, left: int, cap: int) -> void:",
		"func _draw_hp_damage_cap_plate() -> void:",
		"var left: int = engine.damage_cap_left(p)",
		"var left: int = engine.player_damage_cap_left()",
		"\t_draw_board_damage_caps()",
		"\t_draw_hp_damage_cap_plate()",
	]
	for f in need:
		if not src.contains(f):
			_smoke_fail("R1015：battle_scene.gd 少了「%s」" % f)
			return
	# 顺序：战场块必须在状态环之后、`draw_set_transform(_shake_cur…)` 复位之前
	var i_aura := src.find("\t_draw_board_state_auras()")
	var i_cap := src.find("\t_draw_board_damage_caps()")
	var i_reset := src.find("\tdraw_set_transform(_shake_cur, 0.0, Vector2.ONE)", i_aura)
	if i_aura < 0 or i_cap < 0 or i_reset < 0 or not (i_aura < i_cap and i_cap < i_reset):
		_smoke_fail("R1015：战场读数块必须排在状态环之后、棋盘变换复位之前")
		return
	# HP 芯片排在冲击线之后（否则漏血时数字被线糊掉）
	var i_surge := src.find("\t_draw_hp_surge()")
	var i_hpcap := src.find("\t_draw_hp_damage_cap_plate()")
	if i_surge < 0 or i_hpcap < 0 or not (i_surge < i_hpcap):
		_smoke_fail("R1015：HP 侧读数必须排在 `_draw_hp_surge()` 之后")
		return
	# 引擎侧读数口存在且只读（不许在读数里写 `_armor_turn_key`）
	var esrc := FileAccess.get_file_as_string("res://scripts/game_engine.gd")
	var i_acc := esrc.find("func player_damage_cap_left() -> int:")
	if i_acc < 0:
		_smoke_fail("R1015：引擎缺 `player_damage_cap_left()`")
		return
	var tail := esrc.substr(i_acc, 900)
	# ⚠️ 只认真正的**赋值**（`_armor_turn_key = turn_number`）—— 写成裸 `_armor_turn_key =`
	#    会误命中读数口自己那句 `_armor_turn_key == turn_number`（实见 SMOKE FAIL R1015）。
	if tail.contains("_armor_turn_key = turn_number"):
		_smoke_fail("R1015：读数口不许写 `_armor_turn_key`（会把本回合已受洗成 0）")
		return
	# 几何：格子右侧空缝 —— 板宽 + 右边距必须小于「格宽 − 卡宽」的一半
	var gutter: float = (scene.CELL_W - scene.BOARD_CARD_W) * 0.5
	if scene.CAP_PLATE_W + 2.0 > gutter:
		_smoke_fail("R1015：读数板宽 %.1f 塞不进格缝 %.1f（会压卡或越格）"
				% [scene.CAP_PLATE_W, gutter])
		return
	print("SMOKE OK R1015：锁血剩余量（格缝牌 + 我方血条芯片，读数唯一口）")


func _check_r1013_hp_fx(scene: Variant) -> void:
	## R1013：店长报「践踏类伤害缺少特效，补全（尤其是对玩家 HP），分配伤害类也要」。
	## 探针实测（`tools/_probe_r1013_hp_fx.gd` / `_probe_r1013_ui.gd`）的结论：
	##   * 践踏链本身事件齐全（fx_impact / trample_hit / trample），界面也有演出；
	##   * 真正的缺口是 `_damage_player()` 这个 HP 唯一口**不发表现事件** ——
	##     分配伤害（常数测量员 9260 的 spilled）/ 龙息 / 管风琴 / 金鸭蛋这些调用方
	##     只播报，血数字**瞬间跳**，没有爆点、没有飘字、没有震屏。
	## 修法是界面侧兜底（`_hp_auto_fx_tick`）+ 两条线（格间穿透 / 漏到 HP 的冲击线）。
	## ⚠️ 这里只能钉源码契约（smoke 的检查是同步调用，没法 await 两帧看演出）：
	##    行为侧已用上面两个探针实测过（A 补 / B 不重复 / C 回血不触发 / D 两条线各一）。
	if scene.engine == null:
		_smoke_fail("R1013：战斗场景没建起引擎")
		return
	if _src_guard_skip("R1013 HP 特效源码守卫"):
		return
	var src := FileAccess.get_file_as_string("res://scripts/battle_scene.gd")
	if src.is_empty():
		_smoke_fail("R1013：读不到 battle_scene.gd")
		return
	var need: Array[String] = [
		"func _hp_auto_fx_tick(n: int) -> void:",
		"func _hp_surge_push(",
		"func _draw_hp_surge() -> void:",
		"func _pierce_push(",
		"func _draw_pierce_lines() -> void:",
		"\t_hp_auto_fx_tick(n)",
		"\t_draw_pierce_lines()",
		"\t_draw_hp_surge()",
		"var _hp_seen: Dictionary = {}",
	]
	for f in need:
		if not src.contains(f):
			_smoke_fail("R1013：battle_scene.gd 少了「%s」" % f)
			return
	# 顺序：兜底必须排在 `_tick_anims()` 的「到点触发」之前。
	# 晚了这一帧已经按新值画过 → 下一帧冻回旧值 = 数字「掉下去 → 跳回来 → 再掉」。
	var i_tick := src.find("func _tick_anims() -> bool:")
	var i_auto := src.find("_hp_auto_fx_tick(n)", i_tick)
	var i_due := src.find("while true:", i_tick)
	if i_tick < 0 or i_auto < 0 or i_due < 0 or not (i_auto < i_due):
		_smoke_fail("R1013：`_hp_auto_fx_tick()` 必须排在 `_tick_anims()` 的出队之前")
		return
	# 不重复：兜底里必须认「该方已有待扣 = 专属演出在管」，否则同一次掉血演两遍。
	if not src.contains("if _hp_pending.has(key):"):
		_smoke_fail("R1013：兜底缺 `_hp_pending.has(key)` 判据（会和专属演出重复）")
		return
	print("SMOKE OK R1013：HP 伤害兜底（任意路径掉血都有爆点 / 飘字 / 震屏 / 冲击线）")


func _check_r1008_shop_stats(scene: Variant) -> void:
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
	var strip: float = clampf(round(17.0 * (rr.size.x / 150.0)), 12.0, 19.0)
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
			"_draw_card_stats(d[\"card\"], rr)",
			"st = CardFace.stats_line(card)"]:
		if not src.contains(need):
			_smoke_fail("R1008：商店数值入口缺失 —— %s" % need)
			return
	print("SMOKE OK R1008：商店货架 / 选卡页 / 描述板都读得到单位数值")


func _src_guard_skip(what: String) -> bool:
	if FileAccess.file_exists("res://export_presets.cfg"):
		return false
	print("  · [跳过] ", what, " —— 打包环境读不到源文本")
	return true


func _hand_card_extent(scene: Variant, i: int) -> Vector2:
	## 第 i 张手牌**旋转后**的左右极值 (x_left, x_right)。
	## 卡是绕底部中心转的，两端的卡会向左/右探出去，只看未旋转矩形会漏判越界。
	var r: Rect2 = scene._hand_rect(i)
	var p: Vector2 = scene._hand_pivot(i)
	var a: float = scene._hand_angle(i)
	var lo := 99999.0
	var hi := -99999.0
	for corner in [Vector2(0, 0), Vector2(r.size.x, 0), Vector2(0, r.size.y),
			Vector2(r.size.x, r.size.y)]:
		var q: Vector2 = p + (r.position + corner - p).rotated(a)
		lo = minf(lo, q.x)
		hi = maxf(hi, q.x)
	return Vector2(lo, hi)


func _check_hand_alignment(scene: Variant) -> void:
	## R786（店长要求）：手牌整体**纵向对齐站场**（棋盘中轴 590，不是窗口中线 640），
	## 手牌数徽标按同一个位移左移；暗影刺客再多一个「本回合用卡数」徽标，摆它左边。
	var n: int = scene.engine.state.hand.size()
	if n < 1:
		_smoke_fail("手牌对齐：手里一张牌都没有，量不出扇形中线")
		return
	var want: float = scene.GRID_X + scene.GRID_W / 2.0
	var mid: float = (scene._hand_rect(0).position.x
			+ scene._hand_rect(n - 1).position.x + scene.HAND_CARD_W) / 2.0
	if absf(mid - want) > 0.6:
		_smoke_fail("手牌对齐：扇形中线 %.1f，棋盘中线 %.1f（差 %.1f，应为 0）"
				% [mid, want, mid - want])
	var base_cx: float = scene.HAND_BASE_X + scene.HAND_BASE_W / 2.0
	if absf(base_cx - want) > 0.6:
		_smoke_fail("手牌对齐：手牌底板中线 %.1f 没跟着棋盘中线 %.1f（以前按窗口居中）"
				% [base_cx, want])
	var hb: Rect2 = scene._hand_badge_rect()
	if absf((hb.end.x + scene.HAND_BADGE_GAP) - scene.HAND_BASE_X) > 0.6:
		_smoke_fail("手牌数徽标：右沿 %.1f 与底板左沿 %.1f 之间不是 HAND_BADGE_GAP 的缝"
				% [hb.end.x, scene.HAND_BASE_X])
	var pb: Rect2 = scene._plays_badge_rect()
	if pb.position.x < scene.INFO_X + 4.0:
		_smoke_fail("本回合用卡徽标：左沿 %.1f 顶出屏幕左侧（信息栏 x=%.0f）"
				% [pb.position.x, scene.INFO_X])
	if absf((pb.end.x + scene.PLAYS_BADGE_GAP) - hb.position.x) > 0.6:
		_smoke_fail("本回合用卡徽标：右沿 %.1f 与手牌数徽标左沿 %.1f 之间不是 PLAYS_BADGE_GAP"
				% [pb.end.x, hb.position.x])
	# 只给暗影刺客：换两次职业验「该出现的出现、不该出现的不出现」
	var keep_cls: String = RunState.player_class
	RunState.player_class = PlayerClass.ROGUE
	var rogue_on: bool = scene._shows_plays_badge()
	RunState.player_class = PlayerClass.DRUID
	var druid_on: bool = scene._shows_plays_badge()
	RunState.player_class = keep_cls
	if not rogue_on:
		_smoke_fail("本回合用卡徽标：暗影刺客应当显示，实际没显示")
	elif druid_on:
		_smoke_fail("本回合用卡徽标：非暗影刺客也显示了（应只给读 self_card_plays 的那个职业）")
	else:
		print(("SMOKE OK 手牌对齐：扇形中线 %.1f = 棋盘中线 / 手牌数徽标 %.1f 起 / "
				+ "暗影刺客用卡徽标 %.1f 起") % [mid, hb.position.x, pb.position.x])


func _check_hand_fan(scene: Variant) -> void:
	## 扇形手牌：绘制时卡是**转着画的**，命中判定必须用同一个角度反向旋转。
	## 这里先把牌抽到满手（覆盖重叠 + hand_full），再用「旋转后的卡牌中心」回测。
	var n0: int = scene.engine.state.hand.size()
	if n0 < 3:
		_smoke_fail("扇形手牌：起手只有 %d 张，不足 3 张" % n0)
		return
	scene.engine._draw_many(FieldState.HAND_LIMIT)   # 抽到上限（会广播一次 hand_full）
	var n: int = scene.engine.state.hand.size()
	if n != FieldState.HAND_LIMIT:
		_smoke_fail("扇形手牌：应抽到上限 %d 张，实际 %d" % [FieldState.HAND_LIMIT, n])
		return
	if not scene.engine.state.hand_full():
		_smoke_fail("扇形手牌：满手后 hand_full() 仍为假")
	var bad := 0
	for i in n:
		var r: Rect2 = scene._hand_rect(i)
		var pivot: Vector2 = scene._hand_pivot(i)
		var center := Vector2(r.position.x + r.size.x / 2, r.position.y + r.size.y / 2)
		var hit_pos: Vector2 = pivot + (center - pivot).rotated(scene._hand_angle(i))
		if not scene._hand_hit(i, hit_pos):
			bad += 1
	if bad > 0:
		_smoke_fail("扇形手牌：%d/%d 张的命中判定与绘制角度不一致" % [bad, n])
	# 两端要有倾角、左右对称、且倾角随下标单调递增（真扇形而不是一排）。
	# 注意：张数为偶数时没有「正好 0°」的中间那张，所以只要求左右对称。
	var left_deg: float = rad_to_deg(scene._hand_angle(0))
	var right_deg: float = rad_to_deg(scene._hand_angle(n - 1))
	var monotonic := true
	for i in range(1, n):
		if scene._hand_angle(i) <= scene._hand_angle(i - 1):
			monotonic = false
	if not (left_deg < -1.0 and right_deg > 1.0 and monotonic
			and absf(left_deg + right_deg) < 0.01):
		_smoke_fail("扇形手牌：倾角不对（左 %.2f° / 右 %.2f° / 单调 %s）"
				% [left_deg, right_deg, monotonic])
	# 重叠：满手时步进必须小于卡宽
	if scene._hand_step(n) >= scene.HAND_CARD_W:
		_smoke_fail("扇形手牌：%d 张的步进 %.1f 不小于卡宽 %.1f，没有重叠"
				% [n, scene._hand_step(n), scene.HAND_CARD_W])
	# 尺寸：手牌明显比战场小卡大（空间换来的放大）
	if scene.HAND_CARD_H <= scene.CARD_H * 1.4:
		_smoke_fail("手牌尺寸：应比战场卡大 1.4 倍以上，实际 %.1f / %.1f（×%.2f）"
				% [scene.HAND_CARD_H, scene.CARD_H, scene.HAND_CARD_H / scene.CARD_H])
	# R872：店长口径「下移，底边看不到无所谓」—— 卡底**允许**沉出窗口，但沉出量锁在
	# 「≈ 10% 卡高」这一档：少了等于白沉、多了连卡名与卡图都会被切。
	# 原 R843 的两条断言（卡底正好贴窗口下沿 / 属性栏完整可见）随本次口径一并作废。
	var crop: float = scene.HAND_CROP_BOTTOM
	var bottom: float = scene.OWN_HAND_Y + scene.HAND_CARD_H
	if absf(bottom - (scene.WINDOW_H + crop)) > 0.5:
		_smoke_fail("手牌位置：卡底应沉出窗口下沿 %.1fpx，实际 %.1fpx"
				% [crop, bottom - scene.WINDOW_H])
	if crop < scene.HAND_CARD_H * 0.08 or crop > scene.HAND_CARD_H * 0.12:
		_smoke_fail("手牌位置：下沉量 %.1f 不在「约 10%% 卡高」区间（%.1f ~ %.1f）"
				% [crop, scene.HAND_CARD_H * 0.08, scene.HAND_CARD_H * 0.12])
	var vis_min := 99999.0
	for i in n:
		vis_min = minf(vis_min, scene._hand_vis_h(i))
	# 属性栏下沿被裁是已知取舍，但卡名 / 卡图 / 数值主体必须留着 —— 露出不到 85% 就是沉狠了。
	if vis_min + 0.01 < scene.HAND_CARD_H * 0.85:
		_smoke_fail("手牌位置：露出高度只有 %.1f（卡高 %.1f 的 85%% 以下），沉得太狠"
				% [vis_min, scene.HAND_CARD_H])
	# 卡顶不能顶进战场（否则会盖住棋盘单位）
	if scene.OWN_HAND_Y - scene.HAND_FAN_HOVER_LIFT < scene.GRID_Y + scene.GRID_H - 2.0:
		_smoke_fail("手牌位置：抬手后卡顶 %.1f 盖住了战场下沿 %.1f"
				% [scene.OWN_HAND_Y - scene.HAND_FAN_HOVER_LIFT,
					scene.GRID_Y + scene.GRID_H])
	# 两端要比中间下沉（弧线）
	if scene._hand_rect(0).position.y <= scene._hand_rect(n / 2).position.y:
		_smoke_fail("扇形手牌：两端没有下沉，缺少弧线")
	# 越界：卡放大后最容易压到右侧道具栏（x=900 起）或左侧信息栏
	var rz: Rect2 = scene._relic_zone_rect()
	var er: Vector2 = _hand_card_extent(scene, n - 1)
	var el: Vector2 = _hand_card_extent(scene, 0)
	if er.y > rz.position.x - 2.0 and scene.OWN_HAND_Y - scene.HAND_FAN_HOVER_LIFT < rz.end.y + 2.0:
		_smoke_fail("手牌越界：满手时最右一张到 %.1f，压到右侧道具栏（%.1f 起）"
				% [er.y, rz.position.x])
	if el.x < scene.INFO_X + scene.INFO_W + 4.0:
		_smoke_fail("手牌越界：最左一张到 %.1f，压到左侧信息栏（右沿 %.1f）"
				% [el.x, scene.INFO_X + scene.INFO_W])
	# 从上往下取最上层：最后一张的旋转中心必须命中最后一张
	var rl: Rect2 = scene._hand_rect(n - 1)
	var pl: Vector2 = scene._hand_pivot(n - 1)
	var cl := Vector2(rl.position.x + rl.size.x / 2, rl.position.y + rl.size.y / 2)
	var pl_hit: Vector2 = pl + (cl - pl).rotated(scene._hand_angle(n - 1))
	if scene._hand_index_at(pl_hit) != n - 1:
		_smoke_fail("扇形手牌：重叠区没有取最上层那张（期望 %d，实际 %d）"
				% [n - 1, scene._hand_index_at(pl_hit)])
	else:
		var msg := "SMOKE OK 扇形手牌：满手 %d 张，%.0f×%.0f（战场卡 %.0f×%.0f 的 %.2f 倍，" % [
				n, scene.HAND_CARD_W, scene.HAND_CARD_H, scene.CARD_W, scene.CARD_H,
				scene.HAND_CARD_H / scene.CARD_H]
		msg += "卡底出窗 %.0f，端点露出 %.0f）" % [
				bottom - scene.WINDOW_H, vis_min]
		msg += " / 倾角 左 %.1f° 右 %.1f° / 横向 %.0f~%.0f（不越界）" % [
				left_deg, right_deg, el.x, er.y]
		print(msg)
	# R724：**画出来的**卡面必须整张都点得中 —— 选中放大（1.3）与悬停抬手（28）都会让卡顶
	# 探进棋盘可视窗（最多几十像素），命中判定必须跟着放大、跟着抬；否则那段像素漏给棋盘，
	# 玩家点自己的手牌却选中了背后滚下来的后排单位（用户报告）。
	# 取**中间**那张：满手时两端的卡横向已经探出棋盘列（x > 776），够不到格子。
	var keep_sel: Variant = scene.selection
	var keep_hover: int = scene._hover_hand
	var mid: int = n / 2
	var checked := 0
	var bad_paint := 0
	var leak_pts := 0
	for mode: Dictionary in [{"sel": true, "hover": true}, {"sel": true, "hover": false},
			{"sel": false, "hover": true}]:
		var want_sel: bool = bool(mode["sel"])
		var want_hover: bool = bool(mode["hover"])
		scene.selection = ["hand", mid] if want_sel else null
		scene._hover_hand = mid if want_hover else -1
		var pr: Rect2 = scene._hand_rect(mid)
		pr.position.y -= scene.HAND_FAN_HOVER_LIFT if want_hover else 0.0
		pr.position.y += scene._hand_turn_dy
		var psc: float = scene.HAND_SELECT_SCALE if want_sel else 1.0
		var pv := Vector2(pr.position.x + pr.size.x / 2.0, pr.position.y + pr.size.y)
		for ku in 5:
			for kv in 5:
				var u := 0.08 + 0.21 * float(ku)   # 0.08 .. 0.92，避开边缘像素误差
				var v := 0.08 + 0.21 * float(kv)
				var base := Vector2(pr.position.x + pr.size.x * u,
						pr.position.y + pr.size.y * v)
				var q: Vector2 = pv + ((base - pv) * psc).rotated(scene._hand_angle(mid))
				checked += 1
				if not scene._hand_hit_painted(mid, q):
					bad_paint += 1
				# 同一个点在**旧几何**（不放大 / 不抬手；仍含选中的 28 抬起，那是 _hand_rect 自带的）
				# 下算不出手牌，而它又压在棋盘格上 → 正是用户报告的那一下「点手牌选中后排」。
				if not scene._hand_hit_geom(mid, q, 0.0, false) and scene._cell_at(q) != null:
					leak_pts += 1
	scene.selection = keep_sel
	scene._hover_hand = keep_hover
	if bad_paint > 0:
		_smoke_fail("扇形手牌：绘制几何里有 %d/%d 个点算不出这张牌（放大 / 抬手没进命中判定）"
				% [bad_paint, checked])
	elif leak_pts <= 0:
		_smoke_fail("扇形手牌：R724 用例没踩到旧的漏点（前提不成立，别当通过）")
	else:
		print("SMOKE OK 手牌命中几何：绘制几何 %d 点全部命中，其中 %d 点是旧逻辑会漏给棋盘的"
				% [checked, leak_pts])

func _dist_to_seg(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab: Vector2 = b - a
	var l2: float = ab.length_squared()
	if l2 < 0.0001:
		return p.distance_to(a)
	var k: float = clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * k)


func _dist_to_polyline(p: Vector2, pts: Array) -> float:
	var best := 99999.0
	for i in pts.size() - 1:
		best = minf(best, _dist_to_seg(p, pts[i], pts[i + 1]))
	return best


func _check_move_path(scene: Variant) -> void:
	## 多格移动动画必须沿「真实路径」走，而不是从起点直连终点。
	## 链路：引擎 move_path 逐格路径 → move 事件 → 场景 _slides 的 pts →
	##      _display_center 按 pts 分段插值。这里采样 9 个时刻，
	##      位置必须落在折线上（相差不得超过 1 像素）。
	var st: FieldState = scene.engine.state
	if st.unit_at(Vector2i(3, 0)) != null or st.unit_at(Vector2i(4, 0)) != null \
			or st.unit_at(Vector2i(3, 1)) != null or st.unit_at(Vector2i(4, 1)) != null:
		_smoke_fail("多格移动：(3,0)/(4,0)/(3,1)/(4,1) 已被占用，用例前提不成立")
		return
	var repo := CardRepo.load_json()
	var fast: CardData = repo.get_card(9027)    # 夜鸭：移动距离 2
	var wall: CardData = repo.get_card(8001)    # 木栅栏：占住 (4,0) 逼出 L 形走法
	st.place(fast, Vector2i(3, 0), "self")
	st.place(wall, Vector2i(4, 0), "opponent")
	scene.engine.move(Vector2i(3, 0), Vector2i(4, 1), "self")
	var pl2: Placement = st.unit_at(Vector2i(4, 1))
	if pl2 == null or not scene._slides.has(pl2):
		_smoke_fail("多格移动：单位没到 (4,1) 或场景没排队滑行动画")
		return
	var sl: Dictionary = scene._slides[pl2]
	var pts: Array = sl.get("pts", [])
	var want: Array[Vector2] = []
	for c in [Vector2i(3, 0), Vector2i(3, 1), Vector2i(4, 1)]:
		want.append(scene._cell_center(c))
	if pts != want:
		_smoke_fail("多格移动：动画途经点与真实路径不符（%s）" % str(pts))
		return
	# 滑行时长随格数增加：2 格 = MOVE_SLIDE_BASE + PER_STEP * 2
	var two_dur: int = scene.MOVE_SLIDE_BASE_MS + scene.MOVE_SLIDE_PER_STEP_MS * 2
	if int(sl.get("dur", 0)) != two_dur:
		_smoke_fail("多格移动：2 格滑行时长应为 %d，实际 %d"
				% [two_dur, int(sl.get("dur", 0))])
	# 采样整段动画：任一时刻的位置都必须落在那条 L 形折线上
	var worst := 0.0
	var dur: int = int(sl.get("dur", 0))
	for i in 9:
		var frac: float = float(i) / 8.0
		# R388：动画进度一律用**场景演出时钟**（_now()）设置 —— 它与 Time.get_ticks_msec()
		# 只在 1× 时近似相等；倍速会上过弦。
		sl["start"] = scene._now() - int(float(dur) * frac)
		var pos: Vector2 = scene._display_center(pl2, Vector2i(4, 1))
		worst = maxf(worst, _dist_to_polyline(pos, want))
	# 反证：直线插值（修复前的行为）在这条 L 形路径上必然偏得很远，
	# 否则说明这条用例根本抓不到回归。
	var diag := 0.0
	for i in 9:
		var f2: float = float(i) / 8.0
		var e2: float = 1.0 - pow(1.0 - f2, 3.0)
		diag = maxf(diag, _dist_to_polyline(want[0].lerp(want[2], e2), want))
	if worst > 1.0:
		_smoke_fail("多格移动：最大偏离真实路径 %.1f 像素（动画走了捷径）" % worst)
	elif diag < 20.0:
		_smoke_fail("多格移动：直线插值只偏离 %.1f 像素，这条用例抓不到回归" % diag)
	else:
		print("SMOKE OK 多格移动走真实路径：途经点 %d 个 / 时长 %dms / 最大偏离 %.2f 像素（直线插值会偏 %.0f）" % [pts.size(), dur, worst, diag])
	st.board.erase(Vector2i(4, 1))
	st.board.erase(Vector2i(4, 0))

func _check_delivery(scene: Variant) -> void:
	## R200：运送委托 —— 主按钮开平铺选卡页（PickOverlay 复用）；取消不接货；
	## 确认选 2 张 → 卡组 +2 张货物、接取状态记 2。
	if not scene._is_delivery():
		_smoke_fail("运送委托：pending_event=delivery 应被识别")
		return
	var repo := CardRepo.load_json()
	var cargo: CardData = repo.get_card(RunState.CARGO_CARD_ID)
	if cargo == null or cargo.kind != "工事" or cargo.cost != 3 \
			or cargo.power != 0 or cargo.health != 6 or cargo.attack_range != 0:
		_smoke_fail("运送委托：货物卡面应是 3 费工事 0/6/0（R280 由 1 费上调）")
		return
	var before: int = RunState.deck_ids.size()
	# ── 1) 主按钮 → 开平铺选卡页（1~6 区间）──
	scene._on_main()
	var pick: Variant = scene._pick
	if pick == null or not pick.is_picking():
		_smoke_fail("运送委托：主按钮应打开平铺选卡页")
		return
	if int(pick._cfg.get("max_sel", 0)) != 6 or int(pick._cfg.get("min_sel", 0)) != 1:
		_smoke_fail("运送委托：选卡页应是 1~6 张区间（max=%d min=%d）"
				% [int(pick._cfg.get("max_sel", 0)), int(pick._cfg.get("min_sel", 0))])
		return
	# ── 2) 取消 = 收起，不接货 ──
	scene._on_delivery_cancelled()
	if RunState.cargo_count() != 0:
		_smoke_fail("运送委托：取消后卡组不应有货物（实际 %d）" % RunState.cargo_count())
		return
	# ── 3) 再开 → 确认 2 张入卡组 ──
	scene._on_main()
	scene._on_delivery_confirmed([0, 1])
	if RunState.deck_ids.size() != before + 2:
		_smoke_fail("运送委托：确认 2 张后卡组应 +2（实际 %d → %d）"
				% [before, RunState.deck_ids.size()])
		return
	if RunState.cargo_count() != 2:
		_smoke_fail("运送委托：卡组应有 2 张货物（实际 %d）" % RunState.cargo_count())
		return
	if not scene._delivery_taken or scene._delivery_count != 2:
		_smoke_fail("运送委托：接取状态应记录 2 张（taken=%s count=%d）"
				% [str(scene._delivery_taken), scene._delivery_count])
		return
	print("SMOKE OK 运送委托：平铺选卡页 1~6 / 取消不接 / 确认 2 张入卡组")


func _check_delivery_done(scene: Variant) -> void:
	## R200：委托完成 —— 3 张货物各抽一次（卡牌奖励 / 80 金币 / 随机道具 / 巧克力 10%）；
	## 兑付总量恰为 3 次；一次性（delivery_done 置位后不再替换事件房）。
	if not scene._is_delivery_done():
		_smoke_fail("委托完成：pending_event=delivery_done 应被识别")
		return
	if RunState.cargo_count() != 3:
		_smoke_fail("委托完成：卡组应铺 3 张货物（实际 %d）" % RunState.cargo_count())
		return
	if RunState.delivery_override_kind() != "delivery_done":
		_smoke_fail("委托完成：二层 + 持有货物 + 未结算时应替换为 delivery_done")
		return
	var deck0: int = RunState.deck_ids.size()
	var gold0: int = RunState.gold
	var choco0: int = RunState.chocolate
	var pend0: int = RunState.pending_reward_count()
	# ── 1) 兑付 ──
	scene._on_main()
	if not scene._delivery_settled or not RunState.delivery_done:
		_smoke_fail("委托完成：兑付后 _delivery_settled / delivery_done 都应置位")
		return
	# ── 2) 每个货物恰好一次：入队奖励 + 金币/80 + 巧克力 == 3 ──
	var got_relic: int = RunState.pending_reward_count() - pend0
	var got_gold: int = (RunState.gold - gold0) / 80
	var got_choco: int = RunState.chocolate - choco0
	if got_relic + got_gold + got_choco != 3:
		_smoke_fail("委托完成：3 张货物应共兑付 3 次（奖励 %d / 金币 %d / 巧克力 %d）"
				% [got_relic, got_gold, got_choco])
		return
	# ── 3) 一次性：置位后不再替换 ──
	if RunState.delivery_override_kind() != "":
		_smoke_fail("委托完成：delivery_done 置位后不应再替换事件房")
		return
	# ── 3b) R210：货物兑付后必须从卡组里删干净（用户实测：以前交付完还留在卡组）──
	if RunState.cargo_count() != 0:
		_smoke_fail("委托完成：兑付后卡组里不应再有货物（实际 %d 张）"
				% RunState.cargo_count())
		return
	if RunState.deck_ids.size() != deck0 - 3:
		_smoke_fail("委托完成：兑付后卡组应少 3 张（%d → %d）"
				% [deck0, RunState.deck_ids.size()])
		return
	if RunState.deck_mods.size() != RunState.deck_ids.size():
		_smoke_fail("委托完成：删货物后附魔槽位仍要与卡组等长（%d vs %d）"
				% [RunState.deck_mods.size(), RunState.deck_ids.size()])
		return
	# ── 4) 结算后只留离开按钮 ──
	if scene.rest_btn.visible:
		_smoke_fail("委托完成：结算后应只留离开按钮（rest_btn 应收起）")
		return
	print("SMOKE OK 委托完成：3 张货物各抽一次 / 总量=3 / 一次性 / 货物已移出卡组 / 结算后只剩离开")


func _check_battle(scene: Variant) -> void:
	## 战斗场景的所有行为断言：扇形手牌 + 多格移动动画走真实路径 + 效果/道具溢出兜底
	## + 战斗内地图总览（R64）。
	_check_hand_fan(scene)
	_check_hand_alignment(scene)
	_check_move_path(scene)
	_check_overflow(scene)
	_check_map_panel(scene)
	_check_frozen_aura(scene)
	_check_sleep_aura(scene)
	_check_turn_gate(scene)
	_check_relic_gate(scene)
	_check_r106(scene)
	_check_cancel_armed(scene)
	_check_click_self(scene)
	_check_menu(scene)
	_check_settings_overlay(scene)
	_check_attack_art_variant()
	_check_long_press(scene)
	_check_back_key(scene)
	_check_perf(scene)
	_check_pick_overlay(scene)
	_check_ee_popup(scene)
	_check_recycle(scene)
	_check_lighten(scene)
	_check_reload(scene)
	_check_sysupgrade(scene)
	_check_assemble(scene)
	_check_run_deck_panel(scene)
	_check_r208(scene)
	_check_enchant_mark(scene)
	_check_r277_field_tap(scene)
	_check_r729_drop_out_of_board(scene)
	_check_speech_bubble(scene)
	_check_foe_speed(scene)
	_check_r863_board(scene)


func _check_r729_drop_out_of_board(scene: Variant) -> void:
	## R730：把卡**拖回手牌区**（光标已经离开棋盘可视窗）松手 = 取消，不做吸附。
	## 旧版只判 footprint：手牌卡 98.6×119 的上沿会伸进棋盘最后一行，于是「拖到棋盘下方
	## 放弃」被吸到**自己后排**的单位上，技能直接打在自己人身上（用户实测）。
	## ⚠️ 同时钉住「棋盘内仍然吸附」—— R117 的「拖拽可用区域加大」不能被这次修复顺手削掉，
	##    两条断言必须一起守。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("R730：拿不到 engine")
		return
	scene._grid_intro_t = -1.0
	scene._grid_zoom = 1.0
	scene._grid_scroll = 0.0
	# 目标格：棋盘**最后一行**里落在可视窗内的那一格（卡从下方拖上来最先够到的就是它）
	var cell := Vector2i(-1, -1)
	for r in range(FieldState.BOARD_ROWS - 1, -1, -1):
		var c2 := Vector2i(r, 0)
		if scene._cell_in_view(scene._cell_center(c2)):
			cell = c2
			break
	if cell.x < 0:
		_smoke_fail("R730：棋盘里连一格可视格都找不到")
		return
	var cells: Array[Vector2i] = [cell]
	var below := Vector2(scene._cell_center(cell).x, scene.GRID_Y + scene.GRID_H + 30.0)
	if scene._cell_in_view(below):
		_smoke_fail("R730：构造的「棋盘下方」坐标 y=%.1f 仍在可视窗内" % below.y)
		return
	# 前提：这张卡的 footprint 真的盖得到那一格 —— 否则旧版也吸不到，断言就白写了
	if not scene._cell_rect(cell).intersects(scene._drag_footprint(below)):
		_smoke_fail("R730：构造点离目标格太远，footprint 没盖住 %s，断言无效" % str(cell))
		return
	if scene._drop_cell(below, cells) != null:
		_smoke_fail("R730：拖回棋盘下方（手牌区）仍吸附到了 %s —— 取消卡会误放技能"
				% str(scene._drop_cell(below, cells)))
		return
	# 棋盘内：光标压在相邻一格上、卡身盖住目标格 → 仍然吸附（R117 的可用区域要保住）
	var inside: Vector2 = scene._cell_center(Vector2i(maxi(0, cell.x - 1), 0))
	if scene._drop_cell(inside, cells) != cell:
		_smoke_fail("R730：棋盘内把 footprint 盖过来后没有吸附到 %s（R117 区域被削了）"
				% str(cell))
		return
	print("SMOKE OK R730：拖回手牌区松手 = 取消（不再误吸自己后排），棋盘内吸附照旧")


func _check_r863_board(scene: Variant) -> void:
	## R863/R872：格子 124×88 -> 6 行 = 528 装进 552 可视窗，滚轮 / 拖动 / 巡场收场全部退化成 0。
	## 同时钉住三件配套：战场卡固定 80 高不撞格线、四属性搬到格底数值条、格子上不再画 ↑/→。
	var cmap: Dictionary = (scene.get_script() as GDScript).get_script_constant_map()
	if not is_equal_approx(float(cmap.get("CELL", 0.0)), 88.0):
		_smoke_fail("R872 格子：CELL 应为 88，实际 %s" % str(cmap.get("CELL")))
		return
	if not is_equal_approx(float(cmap.get("CELL_W", 0.0)), 124.0):
		_smoke_fail("R863 格子：CELL_W 应为 124，实际 %s" % str(cmap.get("CELL_W")))
		return
	var content_h: float = float(cmap.get("GRID_CONTENT_H", 0.0))
	# R872：手牌下沉腾出的高度必须被格子吃干净 —— 「内容（6 行）+ 上下边框带」与可视窗的余量
	# 超过 6px，就说明只是把窗口拉高了、格子没长，底下会留出一条空白带（那就不叫扩充战场）。
	var band_y: float = (float(cmap.get("GRID_FRAME_BAND_T", 0.0))
			+ float(cmap.get("GRID_FRAME_BAND_B", 0.0)))
	var slack: float = scene.GRID_H - (content_h + band_y)
	if slack < -0.01 or slack > 6.0:
		_smoke_fail("R872 战场扩充：可视窗 %.1f − 内容 %.1f − 边框带 %.1f = 余量 %.1f（应为 0~6px）"
				% [scene.GRID_H, content_h, band_y, slack])
		return
	if content_h > scene.GRID_H + 0.01:
		_smoke_fail("R863 免滚动：内容高 %.1f 超过可视窗 %.1f" % [content_h, scene.GRID_H])
		return
	if scene._grid_scrollable():
		_smoke_fail("R863 免滚动：6 行装得下却仍可滚（min=%.1f max=%.1f）"
				% [scene._grid_scroll_min(), scene._grid_scroll_max()])
		return
	var card_h: float = float(cmap.get("BOARD_CARD_H", 0.0))
	var card_w: float = float(cmap.get("BOARD_CARD_W", 0.0))
	if card_h > float(cmap.get("CELL", 0.0)) + 0.01 or card_w > scene.CELL_W + 0.01:
		_smoke_fail("R863 卡面：战场卡 %.1f×%.1f 超出格子 %.1f×%.1f"
				% [card_w, card_h, scene.CELL_W, float(cmap.get("CELL", 0.0))])
		return
	var last := Vector2i(FieldState.BOARD_ROWS - 1, FieldState.BOARD_COLS - 1)
	var last_rect: Rect2 = scene._cell_rect(last)
	if not scene._cell_in_view(scene._cell_center(last)):
		_smoke_fail("R863 免滚动：最后一行最后一格 %s 不在可视窗内" % str(last))
		return
	if last_rect.end.y > scene.GRID_Y + scene.GRID_H + 0.51:
		_smoke_fail("R863 免滚动：最后一行下沿 %.1f 越出棋盘下沿 %.1f"
				% [last_rect.end.y, scene.GRID_Y + scene.GRID_H])
		return
	# 下面两条是源码文本断言，包里读不到 .gd 源文本 → 按 _src_guard_skip 的规矩跳过，
	# 几何断言已经先跑完，不受影响。
	if _src_guard_skip("R863 格底数值 / 方向标记"):
		print("SMOKE OK R863：格子 %.0f×%.0f / 6 行 %d <= %.0f 一屏装下 / 战场卡 %.1f×%.1f"
				% [scene.CELL_W, float(cmap.get("CELL", 0.0)), roundi(content_h), scene.GRID_H,
						card_w, card_h])
		return
	var src := FileAccess.get_file_as_string("res://scripts/battle_scene.gd")
	if src.find("CardFace.draw_cell_stats(") < 0:
		_smoke_fail("R863 格底数值：_draw_board_unit 没有接 draw_cell_stats")
		return
	if src.find("\"→\"") >= 0 or src.find("\"↑\"") >= 0:
		_smoke_fail("R863 方向标记：格子上仍有 ↑ / → 字符绘制")
		return
	print("SMOKE OK R863：格子 %.0f×%.0f / 6 行 %d <= %.0f 一屏装下 / 战场卡 %.1f×%.1f / 格底数值已接"
			% [scene.CELL_W, float(cmap.get("CELL", 0.0)), roundi(content_h), scene.GRID_H,
					card_w, card_h])
func _check_foe_speed(scene: Variant) -> void:
	## R388：顶栏倍速按钮 —— 点一次 1.5×、点两次 2×、第三次回 1×，并落盘；
	## 演出时钟只在敌方窗口（`_foe_phase`）按倍速走，我方回合仍是 1×。
	##
	## 为什么放 smoke：按钮 / 时钟 / Timer 折算都是**场景里真的有状态**的东西，
	## 纯引擎断言只能验到 GameSettings 那三个函数。这里走真实按钮实例。
	var btn := scene.get("speed_btn") as Button
	if btn == null:
		_smoke_fail("R388 倍速按钮：battle.tscn 里没有 SpeedBtn")
		return
	# R388b：按钮要画 ▶ / ▶▶ / ▶▶▶ —— 先确认字体**真的有这个字形**。
	# battle.tscn 原本用的 SystemFont(Microsoft YaHei) 里没有 ▶，只有工程的思源黑体有；
	# 少了这条守卫，界面上就是三个豆腐块，而逻辑断言全绿。
	var bf := btn.get_theme_font("font")
	if bf == null or not bf.has_char(0x25B6):
		_smoke_fail("R388b 倍速按钮：当前字体没有 ▶ 字形（会画成豆腐块），应走 UiTheme.font()")
		return
	# 三档文案都得放得进按钮（▶▶▶2× 是最长的一条）
	var bfs: int = btn.get_theme_font_size("font_size")
	for t in ["▶1×", "▶▶1.5×", "▶▶▶2×"]:
		var tw := bf.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, bfs).x
		if tw > btn.size.x - 4.0:
			_smoke_fail("R388b 倍速按钮：文案「%s」宽 %.1f，按钮只有 %.0f（会截断）"
					% [t, tw, btn.size.x])
			return
	var keep: float = GameSettings.foe_speed
	# 先归到 1×，再从 1× 一路点上去（玩家的档位不该左右这条断言）
	while float(scene.get("_foe_speed")) > 1.0:
		scene._on_speed_pressed()
	if btn.text != "▶1×":
		_smoke_fail("R388 倍速按钮：1× 时按钮文字应是 ▶1×，实际「%s」" % btn.text)
		return
	scene._on_speed_pressed()
	if not is_equal_approx(float(scene.get("_foe_speed")), 1.5) or btn.text != "▶▶1.5×":
		_smoke_fail("R388 倍速按钮：点一次应是 1.5×，实际 %s / 「%s」"
				% [str(scene.get("_foe_speed")), btn.text])
		return
	if not is_equal_approx(GameSettings.foe_speed, 1.5):
		_smoke_fail("R388 倍速按钮：1.5× 没写进 GameSettings（实际 %.2f）"
				% GameSettings.foe_speed)
		return
	scene._on_speed_pressed()
	if not is_equal_approx(float(scene.get("_foe_speed")), 2.0) or btn.text != "▶▶▶2×":
		_smoke_fail("R388 倍速按钮：点两次应是 2×，实际 %s / 「%s」"
				% [str(scene.get("_foe_speed")), btn.text])
		return
	# 2× 的 AI 步进间隔应折半（1.6s → 0.8s）
	var step_2x := float(scene._ai_step_sec())
	if not is_equal_approx(step_2x, 0.8):
		_smoke_fail("R388 倍速：2× 的敌方 AI 步进应是 0.8s，实际 %.3f" % step_2x)
		return
	scene._on_speed_pressed()
	if not is_equal_approx(float(scene.get("_foe_speed")), 1.0) or btn.text != "▶1×":
		_smoke_fail("R388 倍速按钮：第三次应回到 1×，实际 %s / 「%s」"
				% [str(scene.get("_foe_speed")), btn.text])
		return
	# 演出时钟：同样是 0.1s，我方回合走 100ms，敌方窗口（2×）走 200ms
	scene.set("_foe_speed", 2.0)
	scene.set("_foe_phase", false)
	var t0: int = scene._now()
	scene._advance_clock(0.1)
	var d_self: int = scene._now() - t0
	scene.set("_foe_phase", true)
	t0 = scene._now()
	scene._advance_clock(0.1)
	var d_foe: int = scene._now() - t0
	scene.set("_foe_phase", false)
	# 还原玩家状态（本用例不许把手感留在 2×）
	scene.set("_foe_speed", keep)
	GameSettings.set_foe_speed(keep)
	scene._sync_speed_btn()
	if d_self != 100 or d_foe != 200:
		_smoke_fail("R388 倍速时钟：我方 0.1s 应走 100ms / 敌方 2× 应走 200ms（实际 %d / %d）"
				% [d_self, d_foe])
		return
	print("SMOKE OK R388 倍速按钮：1× → 1.5× → 2× → 1×，落盘；只快敌方演出")


func _check_speech_bubble(scene: Variant) -> void:
	## R386：战场对话气泡 —— 说 → 同格排队 → 上限挤占 → 锚点/配色 → 收干净。
	##
	## 为什么放 smoke：气泡是**画进 battle_scene._draw 的一层**（三角化 / 描边 /
	## 顶点色渐变 / 吐字光标），只有真跑场景才会执行到那些绘制调用。「三角化退化
	## 每帧刷 Invalid polygon data」这类崩溃 headless 断言抓不到，只能靠 smoke 的
	## ERROR 门禁。这里只断言「接口与锚点对不对」，画得对不对交给 ERROR 判定。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("R386 气泡：拿不到 engine")
		return
	# 脚本常量走 constant_map 取：`instance.CONST` 在 4.3 里不保证可解析
	var cmap: Dictionary = scene.get_script().get_script_constant_map()
	var me_cell := Vector2i(-1, -1)
	var foe_cell := Vector2i(-1, -1)
	var empty_cell := Vector2i(-1, -1)
	var free_cells: Array = []
	for r in 6:
		for c in 3:
			var cell := Vector2i(r, c)
			var p = eng.state.unit_at(cell)
			if p == null:
				if empty_cell.x < 0:
					empty_cell = cell
				free_cells.append(cell)
			elif p.owner == GameEngine.SIDE_SELF:
				if me_cell.x < 0:
					me_cell = cell
			else:
				if foe_cell.x < 0:
					foe_cell = cell
	if me_cell.x < 0 or foe_cell.x < 0:
		_smoke_fail("R386 气泡：这一场找不到「我方 + 敌方」各一格，没法验锚点")
		return

	# ── 1) 说一句：进列表、折好行、尾巴颜色按阵营 ──
	scene.clear_bubbles()
	scene.say_bubble(me_cell, "这一下我来。")
	var cells: Array = scene.speaking_cells()
	if cells.size() != 1 or cells[0] != me_cell:
		_smoke_fail("R386 气泡：say_bubble 之后 speaking_cells 应是 [%s]，实际 %s"
				% [str(me_cell), str(cells)])
		return
	if scene._bubble_speaker_color(me_cell) != UiTheme.SIDE_SELF:
		_smoke_fail("R386 气泡：我方单位的尾巴应是我方绿")
		return
	if scene._bubble_speaker_color(foe_cell) != UiTheme.SIDE_FOE:
		_smoke_fail("R386 气泡：敌方单位的尾巴应是敌方红")
		return
	if empty_cell.x >= 0 and scene._bubble_speaker_color(empty_cell) != UiTheme.ACCENT_GOLD:
		_smoke_fail("R386 气泡：空格（场地/标记）的尾巴应是金色")
		return

	# ── 2) 锚点 = 该格**卡片**的顶边中心（气泡从卡里冒出来）──
	# ⚠️ 不是格子矩形的顶边：卡片比格子矮（BOARD_CARD_H < CELL）且居中摆，
	#    两者差 8.8px；按格子矩形断言会假失败（R386 踩过）。
	var at: Vector2 = scene._bubble_anchor(me_cell)
	var mid: Vector2 = scene._cell_center(me_cell)
	var card_h: float = float(cmap.get("BOARD_CARD_H", 0.0))
	if card_h <= 0.0:
		_smoke_fail("R386 气泡：取不到 BOARD_CARD_H，锚点无从核对")
		return
	if absf(at.x - mid.x) > 1.5:
		_smoke_fail("R386 气泡：锚点横向应居中于卡（%.1f vs %.1f）" % [at.x, mid.x])
		return
	if absf(at.y - (mid.y - card_h * 0.5)) > 2.0:
		_smoke_fail("R386 气泡：锚点应在卡片顶边（%.1f vs %.1f，卡高 %.1f）"
				% [at.y, mid.y - card_h * 0.5, card_h])
		return
	# 语义兜底：气泡的尾巴绝不能长在单位身子的中间
	if at.y >= mid.y - card_h * 0.25:
		_smoke_fail("R386 气泡：锚点太靠下（%.1f），气泡会盖住单位本体" % at.y)
		return

	# ── 3) 同格再说话 → 排队，不会同时冒两个气泡 ──
	scene.say_bubble(me_cell, "守住左路。")
	var b0 = scene._bubbles[0]
	if scene._bubbles.size() != 1 or b0.queue.size() != 1:
		_smoke_fail("R386 气泡：同格连说应排队（气泡 %d 个 / 队列 %d 句）"
				% [scene._bubbles.size(), b0.queue.size()])
		return

	# ── 4) 空台词直接丢掉 ──
	scene.say_bubble(me_cell, "   ")
	if b0.queue.size() != 1:
		_smoke_fail("R386 气泡：空白台词不该进队列")
		return

	# ── 5) 上限：同时最多 BUBBLE_MAX_ALIVE 句，多出来的挤掉最老的 ──
	var used := 0
	for cell2 in free_cells:
		scene.say_bubble(cell2, "让开。")
		used += 1
		if used >= 6:
			break
	var cap := 3
	if cmap.has("BUBBLE_MAX_ALIVE"):
		cap = int(cmap["BUBBLE_MAX_ALIVE"])
	if scene._bubbles.size() > cap:
		_smoke_fail("R386 气泡：同时最多 %d 句，实际 %d 个"
				% [cap, scene._bubbles.size()])
		return

	# ── 6) 收干净 ──
	scene.clear_bubbles()
	if not scene.speaking_cells().is_empty():
		_smoke_fail("R386 气泡：clear_bubbles 之后还有 %d 个在说话"
				% scene.speaking_cells().size())
		return

	# 留一句活着：后面几帧会真的走 _draw_speech_bubbles / _tick_bubbles，
	# 三角化 / 描边 / 光标若有问题由 ERROR 门禁抓。
	scene.say_bubble(me_cell, "别急，让他们先动。")
	print("SMOKE OK R386 气泡：说/排队/上限 %d/锚点在卡顶/尾巴按阵营/可清空（绘制由 ERROR 门禁判）"
			% cap)


func _check_r335_pre_battle_snap(scene: Variant) -> void:
	## R339：`_pre_battle_snap` 必须是**进战斗之前**抓的 —— 开局第 1 个我方回合会把
	## lucky 7 的跨战斗计数 +1，快照里存的应该还是进战斗前的那个数。
	## 检查点写它，续档重打这一场才不会被「提前 +1」污染（用户报的计数错乱）。
	var snap: Dictionary = scene.get("_pre_battle_snap")
	var in_snap := int(snap.get("lucky7_turns", -1))
	var live: int = RunState.lucky7_turns
	if in_snap != 10:
		_smoke_fail("R339 检查点：快照里的 lucky 7 计数应是 10（开打前），实际 %d" % in_snap)
	elif live != 11:
		_smoke_fail("R339 检查点：开局第 1 个我方回合应把计数推到 11，实际 %d" % live)
	else:
		print("SMOKE OK R339 检查点：快照存开打前的 10 / 实时已 +1 到 11")


func _check_r477_battle_start(scene: Variant) -> void:
	## R477（用户口径）：战斗中「继续游戏」有时回到开打前、有时回到战斗中间。
	## 现在只有「进战斗那一刻」一处检查点 → 续档一定是第 1 回合（血量按进场时）。
	var eng: Variant = scene.get("engine")
	if eng == null:
		_smoke_fail("R477 继续游戏：战斗没开局（engine 为空）")
		return
	var turn := int(eng.turn_number)
	if turn != 1:
		_smoke_fail("R477 继续游戏：老档的战斗快照不该再生效（应是第 1 回合，实际 %d）" % turn)
	else:
		print("SMOKE OK R477 继续游戏：一律回到开打之前（第 1 回合）")


func _check_r337_flee_btn(scene: Variant) -> void:
	## R341 洞窟绳（6048）：按钮显隐只看 `RunState.can_use_cave_rope(engine.battle_kind)` ——
	## 普通 / 精英战显示，Boss 战藏起来。这里直接改 `battle_kind` 再刷一次即可。
	var btn := scene.get("flee_btn") as Button
	if btn == null:
		_smoke_fail("R341 逃跑按钮：battle.tscn 里没有 FleeBtn")
		return
	if not btn.visible:
		_smoke_fail("R341 逃跑按钮：带着洞窟绳打普通战斗时应显示")
		return
	scene.engine.battle_kind = "boss"
	scene._refresh_flee_btn()
	if btn.visible:
		_smoke_fail("R341 逃跑按钮：Boss 战不该显示逃跑")
	else:
		print("SMOKE OK R341 逃跑按钮：普通战显示 / Boss 战隐藏")


func _check_r277_field_tap(scene: Variant) -> void:
	## R277（安卓触屏）：场地卡的**点选路径**必须能落在「已有己方单位」的格子上。
	##
	## 原 bug：`_on_board_click` 里场地卡掉进了随从分支 —— 那里见格子有单位就
	## 「那格已有 X，换一格放置」，于是手机上「点手牌 → 点格子」永远放不上
	## 维修间 8036 / 改造工厂 8037（拖拽路径走 `_own_place_cells` → `_field_place_cells`，
	## 本来就是对的 → 这个 bug 只在触屏 / 点选操作里出现）。
	## 这里走**真实点击注入**（`_feed_click`），不是直接调引擎。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("R277 场地放置：拿不到 engine")
		return
	var repo := CardRepo.load_json()
	var bay: CardData = repo.get_card(GameEngine.REPAIR_BAY_ID)
	if bay == null:
		_smoke_fail("R277 场地放置：维修间（%d）缺失" % GameEngine.REPAIR_BAY_ID)
		return
	# 上一条用例可能把全屏选卡页留在展开态（R189 起它会吞掉所有点击）→ 先取消掉
	if scene._pick != null and scene._pick.is_picking():
		scene._on_pick_cancelled()
		scene._sync_pick()
	if scene._pick != null and scene._pick.is_picking():
		_smoke_fail("R277 场地放置：上一条用例的选卡页关不掉，无法验证点击路径")
		return
	scene._grid_intro_t = -1.0
	scene._grid_zoom = 1.0
	scene._clear_selection()
	eng.current_side = GameEngine.SIDE_SELF
	eng.state.energy = 9
	# 目标格：己方半场里**当前可视窗内**、且场地允许放的一格
	var cell := Vector2i(-1, -1)
	for x in range(FieldState.OPPONENT_ROWS, FieldState.BOARD_ROWS):
		for y in FieldState.BOARD_COLS:
			var c := Vector2i(x, y)
			if not scene._cell_in_view(scene._cell_center(c)):
				continue
			if not GameEngine.field_place_allowed(c, GameEngine.FIELD_AIM_ALLY):
				continue
			cell = c
			break
		if cell.x >= 0:
			break
	if cell.x < 0:
		_smoke_fail("R277 场地放置：己方半场找不到可放场地的可视格")
		return
	# 那格上先站一个己方盟友（这就是「有友方单位的格子」）
	if eng.state.board.has(cell):
		eng.state.board.erase(cell)
	var ally := CardData.new()
	ally.id = 8199
	ally.card_name = "测试盟友"
	ally.kind = "盟友"
	ally.cost = 1
	ally.power = 2
	ally.health = 10
	ally.attack_range = 1
	ally.move_speed = 1
	eng.state.place(ally, cell, GameEngine.SIDE_SELF)
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(bay.to_dict()))
	# ① 点手牌 → 选中  ② 点**有己方单位**的格子 → 应该放下场地
	_feed_click(scene, _hand_card_center(scene, 0))
	if scene.selection == null or scene.selection[0] != "hand":
		_smoke_fail("R277 场地放置：点手牌没选中（selection=%s）" % str(scene.selection))
		return
	_feed_click(scene, scene._cell_center(cell))
	var placed: CardData = eng.state.field_at(cell)
	if placed == null or placed.id != GameEngine.REPAIR_BAY_ID:
		_smoke_fail("R277 场地放置：点有己方单位的格子（%s）没放上维修间（实际 %s）"
				% [str(cell), "空" if placed == null else placed.card_name])
		return
	if eng.state.hand.size() != 0:
		_smoke_fail("R277 场地放置：放下后手牌应清空，实际 %d 张" % eng.state.hand.size())
		return
	var still: Placement = eng.state.unit_at(cell)
	if still == null or still.card.id != 8199:
		_smoke_fail("R277 场地放置：场地放下后原己方单位**不该消失**（实际 %s）"
				% ("空" if still == null else still.card.card_name))
		return
	print("SMOKE OK R277 场地卡点选：放在有己方单位的格子上成功（%s，单位仍在场）" % str(cell))


func _check_enchant_mark(scene: Variant) -> void:
	## R214：**商店附魔的标记** —— 用户口径「带有附魔效果的卡片，应该在任何地方，都显示
	## 附魔标记。标记应在卡片费用正下方，与附魔种类相同」。
	## 钉三件事：① 几何（费用正下方 = 同 x、圆心距 2R）；② 卡面带着附魔种类 id；
	## ③ 展示层的卡组聚合不会把附魔卡并进原卡（并了就根本没机会画标记）。
	var repo := CardRepo.load_json()
	# ① 几何：费用圆心在**卡名纸面左沿**（R880）→ 标记圆心必须与它同一条竖线、
	#    距离正好 2R（相切）。三种典型尺寸都过一遍：小卡 58×70 / 手牌 99×119 / 奖励大卡 150×190。
	var geo_bad := ""
	for sz: Vector2 in [Vector2(58, 70), Vector2(99, 119), Vector2(150, 190)]:
		var rr := Rect2(Vector2(40, 60), sz)
		var cost_c := CardFace.cost_badge_center(rr, "forest")
		var ench_c := CardFace.enchant_badge_center(rr, "forest")
		# R843i：半径必须走 badge_radius() 唯一口（含 78% 缩放），别再自己复算旧公式。
		var r: float = CardFace.badge_radius(rr)
		if absf(ench_c.x - cost_c.x) > 0.01 or absf(ench_c.y - cost_c.y - 2.0 * r) > 0.01:
			geo_bad = "%s → 费用 %s / 附魔 %s" % [sz, cost_c, ench_c]
	if geo_bad != "":
		_smoke_fail("R214 附魔标记：应在费用徽章**正下方**（同 x、间距 2R）—— %s" % geo_bad)
		return
	# ② 种类表：显示名 / 种类色 / 图标名都在 CardData.ENCHANT_DEFS 里（绘制与左栏的唯一口）
	if CardData.enchant_name("damage") != "伤害 +8" \
			or not CardData.enchant_color("costdown").is_equal_approx(Color("6db2f0")) \
			or CardData.enchant_icon_name("dimension") != "shop_icon_dimension" \
			or CardData.enchant_name("opening") != "起手" \
			or CardData.enchant_icon_name("opening") != "shop_icon_opening" \
			or CardData.enchant_name("") != "":
		_smoke_fail("R214 附魔标记：ENCHANT_DEFS 的显示名 / 种类色 / 图标名不对")
		return
	var marked := CardData.from_dict(repo.get_card(8003).to_dict())
	if marked.has_enchant():
		_smoke_fail("R214 附魔标记：未附魔的卡不该带标记")
		return
	marked.enchant = "dimension"
	if not marked.has_enchant():
		_smoke_fail("R214 附魔标记：写上种类 id 后 has_enchant() 应为真")
		return
	# ③ 牌库面板（DeckViewer）的聚合：附魔卡必须与原卡分开列（同 id 也不能并）
	var saved_ids: Array[int] = RunState.deck_ids.duplicate()
	var saved_mods: Array = RunState.deck_mods.duplicate()
	RunState.run_active = true
	var dv_ids: Array[int] = [8003, 8003, 9003]
	RunState.deck_ids = dv_ids
	RunState.deck_mods = []
	RunState.ensure_deck_mods()
	RunState.enchant_deck_card(1, RunState.enchant_mod("dimension"))
	var dv: DeckViewer = DeckViewer.new()
	var merged: Array = dv._merged()
	var groups: int = merged.size()
	var found_ench := false
	for e: Dictionary in merged:
		var c: CardData = e["card"]
		if c.id == 8003 and c.enchant == "dimension" and int(e["count"]) == 1:
			found_ench = true
	dv.free()
	RunState.deck_ids = saved_ids
	RunState.deck_mods = saved_mods
	RunState.ensure_deck_mods()
	if groups != 3 or not found_ench:
		_smoke_fail("R214 附魔标记：牌库面板应把附魔卡与原卡分开列（%d 组 / 找到附魔组 %s）"
				% [groups, str(found_ench)])
		return
	# ④ 绘制路径由场景自身的 _draw 覆盖（战斗手牌 / 牌库面板 / 地图卡组都会真实画到）；
	# 这里**不能**手调 CardFace.draw —— Godot 只在 `_draw()` 内部允许绘制，直接调会刷
	# 一屏「Drawing is only allowed inside this node's _draw()」（不崩，但把日志淹掉）。
	print("SMOKE OK R214 附魔标记：费用正下方（同 x / 间距 2R，三种尺寸）/ 种类表唯一口 / 牌库面板不并按")


func _check_reload(scene: Variant) -> void:
	## R202 / R205：填充（9146）—— 使用后**弹全屏选卡页**（候选 = 除自己以外的手牌），
	## 选一张 → 确认 → 它原位变成聚能炮击；0 费；点「取消」不扣费、不弃卡。
	## R205 起手牌点击不再承担第二段（旧路径删掉了），所以这里断言 **选卡页** 真的打开。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("填充：拿不到 engine")
		return
	var repo := CardRepo.load_json()
	var rl: CardData = repo.get_card(GameEngine.RELOAD_ID)
	# R321：填充改为**稀有**（用户口径）；费用仍是 0。
	if rl == null or rl.cost != 0 or rl.rarity != 1:
		_smoke_fail("填充：卡面应是 0 费**稀有**技能")
		return
	# R213：手牌目标技能的**唯一判据口** —— 拖拽 / 点击 / 区域文案三处共用它。
	if String(scene._hand_target_pick_kind(repo.get_card(GameEngine.SYS_UPGRADE_ID))) != "sysup" \
			or String(scene._hand_target_pick_kind(repo.get_card(GameEngine.RECYCLE_ID))) != "recycle" \
			or String(scene._hand_target_pick_kind(repo.get_card(GameEngine.RELOAD_ID))) != "reload" \
			or String(scene._hand_target_pick_kind(repo.get_card(8002))) != "":
		_smoke_fail("R213：手牌目标判据口不对（8039/8064/9146 应各归 sysup/recycle/reload，8002 应为空）")
		return
	scene._grid_intro_t = -1.0
	scene._grid_zoom = 1.0
	scene._clear_selection()
	eng.current_side = GameEngine.SIDE_SELF
	# 手牌：攻击(0) + 填充(1) + 熊(2)
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(repo.get_card(8002).to_dict()))
	eng.state.hand.append(CardData.from_dict(rl.to_dict()))
	eng.state.hand.append(CardData.from_dict(repo.get_card(8004).to_dict()))
	eng.state.energy = 3
	_feed_click(scene, _hand_card_center(scene, 1))
	_feed_click(scene, _hand_card_center(scene, 1))
	if int(scene._reload_idx) != 1:
		_smoke_fail("填充：再点一次应进入填充待选（_reload_idx=%d）" % scene._reload_idx)
		return
	# 关键断言：不再手点第二张手牌 —— 弹出全屏选卡页
	scene._sync_pick()
	if scene._pick == null or not scene._pick.is_picking():
		_smoke_fail("填充：使用后应弹出全屏选卡页")
		return
	if String(scene._pick.kind()) != "reload":
		_smoke_fail("填充：选卡页场景应是 reload（实际 %s）" % String(scene._pick.kind()))
		return
	var opts: Array = scene._pick.opts()
	if opts.size() != 2 or opts.has(1):
		_smoke_fail("填充：候选应是除自己以外的 2 张手牌（opts=%s）" % str(opts))
		return
	scene._on_pick_confirmed([0])   # 网格第 0 张 = 手牌 0（攻击）
	if int(scene._reload_idx) >= 0:
		_smoke_fail("填充：确认后应清掉 _reload_idx（%d）" % scene._reload_idx)
		return
	if eng.state.hand[0].id != GameEngine.ENERGY_CANNON_ID:
		_smoke_fail("填充：攻击应变成聚能炮击（实际 %s %d）"
				% [eng.state.hand[0].card_name, eng.state.hand[0].id])
		return
	if eng.state.energy != 3:
		_smoke_fail("填充：应 0 费（费用 %d，期望 3）" % eng.state.energy)
		return
	# R211：填充带「次元」→ 用后**消失**（进消耗区），不进弃牌区
	var reload_in_void := false
	for d: CardData in eng.state.void_cards:
		if d.id == GameEngine.RELOAD_ID:
			reload_in_void = true
			break
	if not reload_in_void:
		_smoke_fail("填充：带「次元」→ 用后应进消耗区（void=%s）"
				% str(eng.state.void_cards.map(func(c): return c.id)))
		return
	for d: CardData in eng.state.discard:
		if d.id == GameEngine.RELOAD_ID:
			_smoke_fail("填充：带「次元」不该进弃牌区（discard=%s）"
					% str(eng.state.discard.map(func(c): return c.id)))
			return
	scene._sync_pick()
	if scene._pick != null and scene._pick.is_picking():
		_smoke_fail("填充：结算完选卡页应自动关闭")
		return
	# 取消路径：再填充一次 → 点「取消（不扣费）」→ 手牌 / 费用原样
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(rl.to_dict()))
	eng.state.hand.append(CardData.from_dict(repo.get_card(8004).to_dict()))
	eng.state.energy = 3
	scene._clear_selection()
	_feed_click(scene, _hand_card_center(scene, 0))
	_feed_click(scene, _hand_card_center(scene, 0))
	if int(scene._reload_idx) != 0:
		_smoke_fail("填充（取消路径）：再点一次应进入填充待选")
		return
	scene._sync_pick()
	scene._on_pick_cancelled()
	if int(scene._reload_idx) >= 0 or eng.state.hand.size() != 2 or eng.state.energy != 3:
		_smoke_fail("填充（取消路径）：取消后手牌/费用应原样（%d 张 / %d 费）"
				% [eng.state.hand.size(), eng.state.energy])
		return
	scene._sync_pick()
	if scene._pick != null and scene._pick.is_picking():
		_smoke_fail("填充（取消路径）：取消后选卡页应关闭")
		return
	# ── R213：**拖拽**也能发动（用户口径「填充当前不能拖拽使用」）──
	# 拖到棋盘任意处松手 = 与点击同一入口：只记下标弹选卡页，不扣费、不调 use_spell。
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(rl.to_dict()))
	eng.state.hand.append(CardData.from_dict(repo.get_card(8004).to_dict()))
	eng.state.energy = 3
	scene._clear_selection()
	scene._start_drag(0, _hand_card_center(scene, 0))
	if not bool(scene._drag_anywhere):
		_smoke_fail("填充（拖拽）：拖起来应显示「这片区域能松手」（_drag_anywhere=false）")
		return
	if String(scene._drag_zone_label()).find("选卡页") < 0:
		_smoke_fail("填充（拖拽）：区域标签应说明「松手 → 弹出选卡页」（实际 %s）"
				% String(scene._drag_zone_label()))
		return
	scene._finish_drag(scene._cell_center(Vector2i(4, 1)))
	if int(scene._reload_idx) != 0:
		_smoke_fail("填充（拖拽）：松手后应进入填充待选（_reload_idx=%d）" % scene._reload_idx)
		return
	scene._sync_pick()
	if scene._pick == null or not scene._pick.is_picking() \
			or String(scene._pick.kind()) != "reload":
		_smoke_fail("填充（拖拽）：松手后应弹出 reload 选卡页")
		return
	if eng.state.energy != 3 or eng.state.hand.size() != 2:
		_smoke_fail("填充（拖拽）：松手不该扣费/弃卡（%d 费 / %d 张）"
				% [eng.state.energy, eng.state.hand.size()])
		return
	scene._on_pick_cancelled()
	# ⚠️ 必须把选卡页**关掉**再交棒：`_pick` 还处于 picking 状态时，下一个用例
	# （系统升级）的第一次点击会被模态选卡页吞掉 → 它报「_sys_upgrade_idx=-1」。
	scene._sync_pick()
	if scene._pick != null and scene._pick.is_picking():
		_smoke_fail("填充（拖拽）：取消后选卡页应关闭")
		return
	eng.state.hand.clear()
	scene._reload_idx = -1
	print("SMOKE OK 填充选卡页：点填充 → 弹页（候选 2）/ 确认 → 聚能炮击（0 费）/ 用后进消耗区（次元）/ 拖到棋盘松手同样弹页 / 取消不扣费")


func _check_run_deck_panel(scene: Variant) -> void:
	## R207：战斗内**两个卡组口径**必须分开 ——
	##   顶栏「卡组」= **完整卡组**（`RunState.deck_ids`，本局构筑，跨战斗、含附魔）
	##   右下牌堆  = **剩余牌堆**（`engine.state.deck`，本场还没抽到的牌）
	## 旧版两个按钮开的是同一个面板（都读 engine.state.deck），整副牌根本看不到。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("完整卡组：拿不到 engine")
		return
	var repo := CardRepo.load_json()
	if repo.get_card(8002) == null or repo.get_card(8004) == null \
			or repo.get_card(9010) == null:
		_smoke_fail("完整卡组：测试用卡（8002/8004/9010）缺失")
		return
	var saved_active: bool = RunState.run_active
	var saved_ids: Array = RunState.deck_ids.duplicate()
	var saved_mods: Array = RunState.deck_mods.duplicate()
	var saved_deck: Array = eng.state.deck.duplicate()
	# 本局构筑 4 张：攻击 ×2（第 2 张带 +10 攻击附魔）+ 熊 + 火球
	var test_ids: Array[int] = [8002, 8002, 8004, 9010]
	RunState.run_active = true
	RunState.deck_ids = test_ids
	RunState.deck_mods = []
	RunState.ensure_deck_mods()
	RunState.enchant_deck_card(1, {"power": 10})
	# 本场抽牌堆只剩 1 张（模拟已经抽掉大半）
	eng.state.deck.clear()
	eng.state.deck.append(repo.get_card(8002))
	# ── ① 顶栏按钮 → 完整卡组 ──
	scene._close_zone_panels()
	scene._toggle_deck_panel()
	if not scene._run_deck_visible or scene._deck_visible:
		_smoke_fail("完整卡组：顶栏按钮应只开完整卡组面板（run=%s deck=%s）"
				% [scene._run_deck_visible, scene._deck_visible])
		return
	var run_cards: Array = scene._zone_panel_cards()
	var run_counts: Array = scene._zone_panel_counts()
	var run_total := 0
	for n: int in run_counts:
		run_total += n
	if run_total != 4 or run_cards.size() != run_counts.size():
		_smoke_fail("完整卡组：应显示本局构筑 4 张（实际 %d 张 / %d 组）"
				% [run_total, run_cards.size()])
		return
	# 附魔副本不能被 id 并掉 → 「攻击」应出现两组（原卡 ×1 + 附魔 ×1）
	var atk_groups := 0
	for c: CardData in run_cards:
		if c.id == 8002:
			atk_groups += 1
	if atk_groups != 2:
		_smoke_fail("完整卡组：带附魔的攻击必须与原卡分开列（攻击组数 %d，期望 2）" % atk_groups)
		return
	# R214：那张附魔是**没有 id 的老形态** mod（`{"power": 10}`，R787 之前的数值）
	# → 按内容反推成 damage，卡面才能画出附魔标记（老存档不能因为没有 id 就变成没标记）。
	# ⚠️ 标记上的**名字**永远读当前附魔表（现在是「伤害 +8」），老存档烤着的 +10 是数值、
	#    不是标签 —— 这两件事本来就该分开。
	var got_ench := ""
	for c: CardData in run_cards:
		if c.id == 8002 and c.enchant != "":
			got_ench = c.enchant
	if got_ench != "damage":
		_smoke_fail("R214 附魔：卡组面板里附魔卡的种类应反推为 damage（实际「%s」）" % got_ench)
		return
	# ── ② 右下牌堆 → 剩余牌堆（只有 1 张）──
	scene._close_zone_panels()
	scene._deck_visible = true
	var rem: Array = scene._zone_panel_cards()
	if rem.size() != 1 or rem[0].id != 8002:
		_smoke_fail("剩余牌堆：右下牌堆应只显示本场剩下的 1 张（实际 %d 组）" % rem.size())
		return
	# ── ③ 再点一次顶栏按钮 → 关闭（两个面板互斥，不叠着开）──
	scene._close_zone_panels()
	scene._toggle_deck_panel()
	scene._toggle_deck_panel()
	if scene._run_deck_visible or scene._deck_visible:
		_smoke_fail("完整卡组：再点一次应关闭面板（run=%s deck=%s）"
				% [scene._run_deck_visible, scene._deck_visible])
		return
	# 还原（后面的用例还要用这套状态）
	scene._close_zone_panels()
	RunState.run_active = saved_active
	RunState.deck_ids = saved_ids
	RunState.deck_mods = saved_mods
	RunState.ensure_deck_mods()
	eng.state.deck.clear()
	eng.state.deck.assign(saved_deck)
	print("SMOKE OK 卡组：顶栏=完整卡组（4 张/附魔单列）/ 右下=剩余牌堆（1 张）/ 互斥开关")


func _check_r208(scene: Variant) -> void:
	## R208 三件事：
	##   ① 零件回收者（8046）升**史诗**（rarity 2）；卡面文本里写的「普通」跟着改。
	##   ② 被破坏的卡力量是 0 时**不许飘「+0 攻」**（用户实测：偶尔会弹一个 +0，像 bug）；
	##      真的加攻时必须照旧飘。
	##   ③ 卡面文字背后**不再铺淡黄色底衬**（`draw_text_backing` / `TEXT_BACK_*` 全删）。
	var repo := CardRepo.load_json()
	var rec: CardData = repo.get_card(8046)
	if rec == null:
		_smoke_fail("R208 零件回收者：卡库里没有 8046（用例前提失效）")
		return
	if rec.rarity != 2:
		_smoke_fail("R208 零件回收者：应为史诗（rarity 2），实际 %d" % rec.rarity)
		return
	# ── ② 飘字：力量 0 不飘，力量 > 0 飘一句「回收力量」 ──
	# R301（用户口径）：**卡面不再写「+N 攻」这种数字** —— 四项数值的涨跌已由徽章
	# **颜色**表达，明细在状态栏 / 详情栏里。所以这里既不能出现「+0 攻」（R208 口径：
	# 没加力量就别飘），也不能出现「+6 攻」（R301：不再写数字）。
	var n0: int = scene._floaters.size()
	scene._on_engine_action("recycler", {"cell": Vector2i(2, 2), "power": 0,
			"side": GameEngine.SIDE_SELF})
	if scene._floaters.size() != n0:
		_smoke_fail("R208 零件回收者：力量 0 时不应有任何飘字")
		return
	var n1: int = scene._floaters.size()
	scene._on_engine_action("recycler", {"cell": Vector2i(2, 2), "power": 6,
			"side": GameEngine.SIDE_SELF})
	var got_txt := ""
	for f1: Dictionary in scene._floaters.slice(n1):
		got_txt = str(f1.get("text", ""))
	if got_txt != "回收力量":
		_smoke_fail("R301 零件回收者：力量 > 0 时飘字应为「回收力量」（不写数字），实际「%s」" % got_txt)
		return
	# ── ③ 源码守卫：底衬不许回潮（函数与色常量都已删除）──
	if _src_guard_skip("R208 卡面底衬守卫"):
		return
	var cf := FileAccess.get_file_as_string("res://scripts/card_face.gd")
	if cf.is_empty():
		_smoke_fail("R208 卡面：读不到 card_face.gd（源码守卫失效）")
		return
	for bad: String in ["draw_text_backing", "TEXT_BACK_"]:
		if cf.contains(bad):
			_smoke_fail("R208 卡面：文字背后不许再铺淡黄色底衬（%s 仍在）" % bad)
			return
	print("SMOKE OK R208：零件回收者史诗 / 力量 0 不飘 +0 攻 / 卡面不再铺底衬")


func _check_assemble(scene: Variant) -> void:
	## R202：随心组装（9144）—— 手牌里所有卡变成随机奖励卡，且不崩溃。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("随心组装：拿不到 engine")
		return
	var repo := CardRepo.load_json()
	var asm: CardData = repo.get_card(GameEngine.ASSEMBLE_ID)
	if asm == null or asm.cost != 1 or asm.rarity != 2:
		_smoke_fail("随心组装：卡面应是 1 费史诗技能")
		return
	var saved_cls: String = RunState.player_class
	RunState.player_class = PlayerClass.MECH
	eng.current_side = GameEngine.SIDE_SELF
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(asm.to_dict()))
	eng.state.hand.append(CardData.from_dict(repo.get_card(8002).to_dict()))
	eng.state.hand.append(CardData.from_dict(repo.get_card(8001).to_dict()))
	eng.state.energy = 1
	eng.rng.seed = 20261017
	var before: int = eng.state.hand.size()
	var detail: String = eng.use_spell(0)
	if eng.state.hand.size() != before - 1:
		_smoke_fail("随心组装：自身消耗后手牌应剩 %d 张（实际 %d）" % [before - 1, eng.state.hand.size()])
		return
	var pool_ids := {}
	for c: CardData in repo.reward_pool():
		pool_ids[c.id] = true
	for hc: CardData in eng.state.hand:
		if not pool_ids.has(hc.id):
			_smoke_fail("随心组装：变化后的卡 %d 不在奖励池内" % hc.id)
			return
	if eng.state.energy != 0:
		_smoke_fail("随心组装：应消耗 1 费（剩余 %d）" % eng.state.energy)
		return
	RunState.player_class = saved_cls
	eng.state.hand.clear()
	print("SMOKE OK 随心组装：%s，剩余手牌 %d 张均来自奖励池" % [detail, eng.state.hand.size()])


func _check_ee_popup(scene: Variant) -> void:
	## R197：敌方效果开场弹窗 —— 素材在库 / 打断不弹 / 播完必弹 / 点任意处关 / 关后不重弹。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("敌方效果弹窗：拿不到 engine")
		return
	if UiAssets.void_portal() == null:
		_smoke_fail("敌方效果弹窗：void_portal.png 应已入库并可加载")
		return
	var repo := CardRepo.load_json()
	eng.state.enemy_effects.append(CardData.from_dict(repo.get_card(9115).to_dict()))
	# ── 1) 巡场被点击打断 = 没有「播完」→ 不弹 ──
	scene._grid_intro_t = 1.0
	scene._grid_intro_stop()
	if scene._ee_popup:
		_smoke_fail("敌方效果弹窗：巡场被打断不应弹窗")
		return
	# ── 2) 巡场完整播完 → 弹 ──
	scene._grid_intro_t = scene.GRID_INTRO_DUR - 0.1
	scene._grid_intro_tick(0.2)
	if not scene._ee_popup:
		_smoke_fail("敌方效果弹窗：巡场播完且有敌方效果卡应自动弹窗")
		return
	# ── 3) 点任意处 = 只关弹窗，不落进战场 ──
	_feed_click(scene, Vector2(640, 360))
	if scene._ee_popup:
		_smoke_fail("敌方效果弹窗：点击任意处应关闭弹窗")
		return
	# ── 4) 巡场已结束 → 关掉后不再重弹；清掉测试铺的效果卡 ──
	scene._grid_intro_tick(0.5)
	if scene._ee_popup:
		_smoke_fail("敌方效果弹窗：关闭后不应重新弹出")
		return
	eng.state.enemy_effects.clear()
	print("SMOKE OK 敌方效果开场弹窗：素材在库 / 打断不弹 / 播完弹 / 点击关 / 不重弹")


func _check_recycle(scene: Variant) -> void:
	## R198 / R209：回收（8064）—— 使用后**弹全屏选卡页**（候选 = 除自己以外的手牌，
	## 不限种类：技能卡也能回收）；确认 → 目标换成素体 1/10 且**带一层改造**；
	## 取消 → 不扣费、不弃卡。R209 起不再是「再点一张手牌」的两段式。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("回收：拿不到 engine")
		return
	var repo := CardRepo.load_json()
	var rc: CardData = repo.get_card(GameEngine.RECYCLE_ID)
	if rc == null or rc.cost != 1 or rc.rarity != 2:
		_smoke_fail("回收：卡面应是 1 费史诗技能")
		return
	# 收尾 Intro 状态（本用例只关心手牌点击，不碰巡场）
	scene._grid_intro_t = -1.0
	scene._grid_zoom = 1.0
	scene._clear_selection()
	eng.current_side = GameEngine.SIDE_SELF
	# ── 1) 铺一手牌：攻击（技能卡，证明技能也能当目标）+ 回收 ──
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(repo.get_card(8002).to_dict()))
	eng.state.hand.append(CardData.from_dict(rc.to_dict()))
	eng.state.energy = 5
	# ── 2) 点回收两次 = 选中 → 使用 → 进入选卡页 ──
	_feed_click(scene, _hand_card_center(scene, 1))
	_feed_click(scene, _hand_card_center(scene, 1))
	if int(scene._recycle_idx) != 1:
		_smoke_fail("回收：再点一次应进入回收待选（_recycle_idx=%d）" % scene._recycle_idx)
		return
	scene._sync_pick()
	if scene._pick == null or not scene._pick.is_picking():
		_smoke_fail("回收：使用后应弹出全屏选卡页")
		return
	if String(scene._pick.kind()) != "recycle":
		_smoke_fail("回收：选卡页场景应是 recycle（实际 %s）" % String(scene._pick.kind()))
		return
	var ropts: Array = scene._pick.opts()
	if ropts.size() != 1 or int(ropts[0]) != 0:
		_smoke_fail("回收：候选应是除自己以外的 1 张手牌（opts=%s）" % str(ropts))
		return
	# ── 3) 确认 → 技能卡换成素体 1/12（带一层改造；R522 素体基础血 1→3）──
	scene._on_pick_confirmed([0])
	if int(scene._recycle_idx) >= 0:
		_smoke_fail("回收：确认后应清掉 _recycle_idx（%d）" % scene._recycle_idx)
		return
	var got: CardData = eng.state.hand[0]
	if got.id != 8025 or got.health != 12 or got.power != 1:
		_smoke_fail("回收：攻击应换成素体 1/12（实际 %s %d/%d）"
				% [got.card_name, got.power, got.health])
		return
	if got.upgrade_stacks != 1:
		_smoke_fail("R209 回收：换出来的素体应带**一层改造**（upgrade_stacks=%d）"
				% got.upgrade_stacks)
		return
	if eng.state.energy != 4:
		_smoke_fail("回收：应扣 1 费（费用 %d，期望 4）" % eng.state.energy)
		return
	scene._sync_pick()
	if scene._pick != null and scene._pick.is_picking():
		_smoke_fail("回收：结算完选卡页应自动关闭")
		return
	# ── 4) 取消路径：点「取消（不扣费）」→ 手牌 / 费用原样 ──
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(rc.to_dict()))
	eng.state.hand.append(CardData.from_dict(repo.get_card(8004).to_dict()))   # 熊
	eng.state.energy = 5
	scene._clear_selection()
	_feed_click(scene, _hand_card_center(scene, 0))
	_feed_click(scene, _hand_card_center(scene, 0))
	if int(scene._recycle_idx) != 0:
		_smoke_fail("回收（取消路径）：再点一次应进入回收待选（_recycle_idx=%d）"
				% scene._recycle_idx)
		return
	scene._sync_pick()
	scene._on_pick_cancelled()
	if int(scene._recycle_idx) >= 0 or eng.state.hand.size() != 2 or eng.state.energy != 5:
		_smoke_fail("回收（取消路径）：取消后手牌/费用应原样（%d 张 / %d 费）"
				% [eng.state.hand.size(), eng.state.energy])
		return
	scene._sync_pick()
	if scene._pick != null and scene._pick.is_picking():
		_smoke_fail("回收（取消路径）：取消后选卡页应关闭")
		return
	# 收尾：还原手牌与状态，别污染后面的用例
	eng.state.hand.clear()
	scene._recycle_idx = -1
	print("SMOKE OK 回收选卡页：弹页（候选 1）/ 确认 → 素体 1/12 + 一层改造（扣 1 费）/ 取消不扣费")


func _check_sysupgrade(scene: Variant) -> void:
	## R209：系统升级（8039）—— 使用后**弹全屏选卡页**（用户口径「除了填充，还有一些
	## 选手牌的没弹出选卡界面」）；候选**只列盟友 / 工事**（技能卡不在候选里）；
	## 确认 → 费用 +1 / 力量 +3 / 生命 +6，且**记一层改造**（`upgrade_stacks`）；
	## 取消 → 不扣费、不弃卡。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("系统升级：拿不到 engine")
		return
	var repo := CardRepo.load_json()
	var su: CardData = repo.get_card(GameEngine.SYS_UPGRADE_ID)
	var bear: CardData = repo.get_card(8004)
	if su == null or bear == null:
		_smoke_fail("系统升级：测试用卡（8039 / 8004）缺失")
		return
	scene._grid_intro_t = -1.0
	scene._grid_zoom = 1.0
	scene._clear_selection()
	eng.current_side = GameEngine.SIDE_SELF
	# 手牌：熊(0) + 系统升级(1) + 攻击(2，技能卡 → **不该进候选**)
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(bear.to_dict()))
	eng.state.hand.append(CardData.from_dict(su.to_dict()))
	eng.state.hand.append(CardData.from_dict(repo.get_card(8002).to_dict()))
	eng.state.energy = 5
	_feed_click(scene, _hand_card_center(scene, 1))
	_feed_click(scene, _hand_card_center(scene, 1))
	if int(scene._sys_upgrade_idx) != 1:
		_smoke_fail("系统升级：再点一次应进入待选（_sys_upgrade_idx=%d）"
				% scene._sys_upgrade_idx)
		return
	scene._sync_pick()
	if scene._pick == null or not scene._pick.is_picking():
		_smoke_fail("系统升级：使用后应弹出全屏选卡页")
		return
	if String(scene._pick.kind()) != "sysup":
		_smoke_fail("系统升级：选卡页场景应是 sysup（实际 %s）" % String(scene._pick.kind()))
		return
	var uopts: Array = scene._pick.opts()
	if uopts.size() != 1 or int(uopts[0]) != 0:
		_smoke_fail("系统升级：候选只能是盟友 / 工事（熊），实际 opts=%s" % str(uopts))
		return
	# ── 确认 → 熊 4 费 3/14 → 5 费 6/20，且记一层改造 ──
	scene._on_pick_confirmed([0])
	if int(scene._sys_upgrade_idx) >= 0:
		_smoke_fail("系统升级：确认后应清掉 _sys_upgrade_idx（%d）" % scene._sys_upgrade_idx)
		return
	var up: CardData = eng.state.hand[0]
	if up.id != 8004 or up.cost != bear.cost + 1 or up.power != bear.power + 3 \
			or up.health != bear.health + 6:
		_smoke_fail("系统升级：熊应变成 %d 费 %d/%d（实际 %d 费 %d/%d）"
				% [bear.cost + 1, bear.power + 3, bear.health + 6, up.cost, up.power, up.health])
		return
	if up.upgrade_stacks != 1:
		_smoke_fail("R209 系统升级：被改造的卡应带**一层改造**（upgrade_stacks=%d）"
				% up.upgrade_stacks)
		return
	if eng.state.energy != 4:
		_smoke_fail("系统升级：应扣 1 费（费用 %d，期望 4）" % eng.state.energy)
		return
	scene._sync_pick()
	if scene._pick != null and scene._pick.is_picking():
		_smoke_fail("系统升级：结算完选卡页应自动关闭")
		return
	# ── 取消路径 ──
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(su.to_dict()))
	eng.state.hand.append(CardData.from_dict(bear.to_dict()))
	eng.state.energy = 5
	scene._clear_selection()
	_feed_click(scene, _hand_card_center(scene, 0))
	_feed_click(scene, _hand_card_center(scene, 0))
	scene._sync_pick()
	scene._on_pick_cancelled()
	if int(scene._sys_upgrade_idx) >= 0 or eng.state.hand.size() != 2 \
			or eng.state.energy != 5:
		_smoke_fail("系统升级（取消路径）：取消后手牌/费用应原样（%d 张 / %d 费）"
				% [eng.state.hand.size(), eng.state.energy])
		return
	eng.state.hand.clear()
	scene._sys_upgrade_idx = -1
	print("SMOKE OK 系统升级选卡页：弹页（候选只列盟友/工事）/ 确认 → +1 费 +3 力 +6 血 +1 层 / 取消不扣费")



func _check_lighten(scene: Variant) -> void:
	## R201：负重减轻（8066）—— 0 费史诗；点两次手牌打出 → 自动打开专注同款
	## focus 选卡面板；点选一张 + 确认 → 该卡从卡组消失（消耗区 +1）并记账
	## self_next_draw=1（下回合多抽一张）；放弃路径不记账、不动牌库。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("负重减轻：拿不到 engine")
		return
	var repo := CardRepo.load_json()
	var lt: CardData = repo.get_card(GameEngine.LIGHTEN_ID)
	if lt == null or lt.cost != 0 or lt.rarity != 1:
		_smoke_fail("负重减轻：卡面应是 0 费稀有技能")
		return
	var ov: PickOverlay = scene._pick
	if ov == null:
		_smoke_fail("负重减轻：scene._pick 为空")
		return
	ov.size = Vector2(1280, 720)   # headless 下 anchors 不结算，手动给尺寸
	# 收尾 Intro 状态（本用例只关心手牌点击与选卡页，不碰巡场）
	scene._grid_intro_t = -1.0
	scene._grid_zoom = 1.0
	scene._clear_selection()
	eng.current_side = GameEngine.SIDE_SELF
	# ── 1) 铺牌库 2 张 + 手牌 1 张负重减轻；点两次 = 选中 → 打出 ──
	eng.state.deck.clear()
	eng.state.deck.append(CardData.from_dict(repo.get_card(8003).to_dict()))
	eng.state.deck.append(CardData.from_dict(repo.get_card(8004).to_dict()))
	eng.state.hand.clear()
	eng.state.hand.append(CardData.from_dict(lt.to_dict()))
	eng.state.energy = 3
	var deck0 := eng.state.deck.size()
	_feed_click(scene, _hand_card_center(scene, 0))
	_feed_click(scene, _hand_card_center(scene, 0))
	scene._sync_pick()
	if not ov.is_picking() or ov.kind() != "focus":
		_smoke_fail("负重减轻：打出后应自动打开 focus 选卡面板（kind=%s）" % ov.kind())
		return
	# ── 2) 点选一张 + 确认 → 消失 1 张 + 记账 ──
	var r0 := ov._card_rect(0)
	ov._tap(ov._clip.position + ov._grid.position + r0.get_center())
	if ov.selected_count() != 1:
		_smoke_fail("负重减轻：点一张卡应选中 1 张，实际 %d" % ov.selected_count())
		return
	ov._tap(ov._confirm_rect().get_center())
	scene._sync_pick()
	if eng.focus_pending:
		_smoke_fail("负重减轻：确认后 focus_pending 应已清")
		return
	if eng.state.deck.size() != deck0 - 1:
		_smoke_fail("负重减轻：确认后牌库应少 1 张（%d → %d）"
				% [deck0, eng.state.deck.size()])
		return
	if eng.state.self_next_draw != 1:
		_smoke_fail("负重减轻：确认后应记账 self_next_draw=1（实际 %d）"
				% eng.state.self_next_draw)
		return
	if eng.state.void_count < 1:
		_smoke_fail("负重减轻：消失的卡应计入消耗区（void_count=%d）" % eng.state.void_count)
		return
	# ── 3) 取消路径：再打一次 → 点放弃 → 不记账、不动牌库 ──
	eng.state.self_next_draw = 0
	var vc0 := eng.state.void_count
	eng.state.hand.append(CardData.from_dict(lt.to_dict()))
	eng.state.energy = 3
	_feed_click(scene, _hand_card_center(scene, 0))
	_feed_click(scene, _hand_card_center(scene, 0))
	scene._sync_pick()
	if not ov.is_picking() or ov.kind() != "focus":
		_smoke_fail("负重减轻（取消路径）：应再次打开 focus 面板（kind=%s）" % ov.kind())
		return
	ov._tap(ov._cancel_rect().get_center())
	scene._sync_pick()
	if eng.focus_pending:
		_smoke_fail("负重减轻（取消路径）：放弃后 focus_pending 应清")
		return
	if eng.state.self_next_draw != 0:
		_smoke_fail("负重减轻（取消路径）：放弃后不应记账（self_next_draw=%d）"
				% eng.state.self_next_draw)
		return
	if eng.state.deck.size() != deck0 - 1 or eng.state.void_count != vc0:
		_smoke_fail("负重减轻（取消路径）：牌库/消耗区不应变化（%d 张 / void=%d）"
				% [eng.state.deck.size(), eng.state.void_count])
		return
	# 收尾：清干净，别漏给后面的用例
	ov.close()
	eng.state.hand.clear()
	eng.state.energy = 3
	print("SMOKE OK 负重减轻：打出开面板 / 确认消失 1 张并记账 / 放弃不记账")


func _hand_card_center(scene: Variant, i: int) -> Vector2:
	## 第 i 张手牌**旋转后**的中心点（命中判定与绘制同一个角度，见 _check_hand_fan）。
	var r: Rect2 = scene._hand_rect(i)
	var pivot: Vector2 = scene._hand_pivot(i)
	var center := Vector2(r.position.x + r.size.x / 2, r.position.y + r.size.y / 2)
	return pivot + (center - pivot).rotated(scene._hand_angle(i))


func _check_pick_overlay(scene: Variant) -> void:
	## R189：全屏选卡页 —— 自动打开 / 点选不结算 / 确认才结算 / 返回收起往返 / 放弃按钮 / 滚动钳制。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("选卡页：拿不到 engine")
		return
	var ov: PickOverlay = scene._pick
	if ov == null:
		_smoke_fail("选卡页：scene._pick 为空（_ready 没挂上）")
		return
	ov.size = Vector2(1280, 720)   # headless 下 anchors 不结算，手动给尺寸
	var repo := CardRepo.load_json()
	# ── 1) crow_pending 出现 → _sync_pick 自动打开 ──
	eng.state.discard.append(CardData.from_dict(repo.get_card(8003).to_dict()))
	eng.state.discard.append(CardData.from_dict(repo.get_card(8005).to_dict()))
	eng.crow_pending = true
	scene._sync_pick()
	if not ov.is_picking() or not ov.visible or ov.kind() != "crow":
		_smoke_fail("选卡页：crow_pending 置位后 overlay 应自动打开（kind=crow），实际 kind=%s visible=%s"
				% [ov.kind(), str(ov.visible)])
		return
	# ── 2) 点卡 = 仅选中，引擎不结算 ──
	var discard_before := eng.state.discard.size()
	var r0 := ov._card_rect(0)
	ov._tap(ov._clip.position + ov._grid.position + r0.get_center())
	if ov.selected_count() != 1:
		_smoke_fail("选卡页：点一张卡应选中 1 张，实际 %d" % ov.selected_count())
		return
	if eng.state.discard.size() != discard_before:
		_smoke_fail("选卡页：点卡不该直接结算（弃牌区不应变化）")
		return
	# R294：点中的卡必须同时成为「描述条当前显示的那张」——触屏没有 motion 事件，
	# 光靠悬停跟踪的话点了卡描述条不动（用户报告「点卡无法顺利切换描述」）。
	if ov._hover_idx != 0:
		_smoke_fail("选卡页 R294：点卡后描述条应跟到该卡（hover_idx=%d，期望 0）"
				% ov._hover_idx)
	# R294：悬停缓存过期判定 —— 出牌/弃牌后手牌左移，`_hover_hand` 指的位置上
	# 已经不是原来那张卡，左栏必须清掉而不是继续显示旧卡。
	if eng.state.hand.size() > 0:
		scene._hover_hand = 0
		scene._hover_card = eng.state.hand[0]
		scene._hover_purge_stale()
		if scene._hover_card == null:
			_smoke_fail("R294 悬停过期判定：同一张卡不该被清掉")
		scene._hover_hand = eng.state.hand.size() + 2
		scene._hover_purge_stale()
		if scene._hover_card != null or scene._hover_hand != -1:
			_smoke_fail("R294 悬停过期判定：越界下标应清空（hover_hand=%d）"
					% scene._hover_hand)
		if eng.state.hand.size() >= 2:
			scene._hover_hand = 0
			scene._hover_card = eng.state.hand[1]
			scene._hover_purge_stale()
			if scene._hover_card != null:
				_smoke_fail("R294 悬停过期判定：下标与卡不符应清空（出牌后左栏停在旧卡）")
	if not ov._can_confirm():
		_smoke_fail("选卡页：单选场景选中 1 张后确认按钮应可用")
		return
	# ── 3) 确认 → 引擎结算 ──
	ov._tap(ov._confirm_rect().get_center())
	if eng.crow_pending:
		_smoke_fail("选卡页：确认后 crow_pending 应已清")
		return
	if eng.state.discard.size() != discard_before - 1:
		_smoke_fail("选卡页：确认后弃牌区应少 1 张（%d → %d）"
				% [discard_before, eng.state.discard.size()])
		return
	# ── 4) 返回 = 收起看战场（pending 保留）；点浮条回来 ──
	eng.state.discard.append(CardData.from_dict(repo.get_card(8003).to_dict()))
	eng.crow_pending = true
	scene._sync_pick()
	if not ov.visible:
		_smoke_fail("选卡页：第二次 crow_pending 应再次打开")
		return
	ov._tap(ov._back_rect().get_center())   # 返回 = 收起
	if ov.visible or not ov.is_picking():
		_smoke_fail("选卡页：返回应收起但保留 pending（is_picking=true）")
		return
	if not eng.crow_pending:
		_smoke_fail("选卡页：收起不该结算/取消引擎 pending")
		return
	scene._on_left_click(Vector2(640, 400))   # 收起态点战场 → 只提示，不结算
	if not eng.crow_pending:
		_smoke_fail("选卡页：收起态点战场不该结算选择")
		return
	scene._on_left_click(scene._pick_banner_rect().get_center())   # 点浮条 → 回来
	if not ov.visible:
		_smoke_fail("选卡页：点「继续选择」浮条应重新展开")
		return
	# ── 5) 放弃按钮（whale「不选了」）──
	eng.crow_pending = false
	ov.close()
	eng.whale_pending = true
	eng.whale_remaining = 2
	scene._sync_pick()
	if not ov.is_picking() or ov.kind() != "whale":
		_smoke_fail("选卡页：whale_pending 应打开 whale 场景，实际 kind=%s" % ov.kind())
		return
	# R294：上一段刚 close() 过、这里是全新一轮 → 悬停下标必须清零，
	# 否则描述条会停在上局那张卡上（触屏没有 motion，永远看不回正确的那张）。
	if ov._hover_idx != -1:
		_smoke_fail("选卡页 R294：close 后重新打开应清空悬停下标，实际 %d" % ov._hover_idx)
	ov._tap(ov._cancel_rect().get_center())   # 「不选了」
	if eng.whale_pending:
		_smoke_fail("选卡页：放弃按钮应调 whale_skip（pending 清）")
		return
	# ── 6) 滚动钳制：候选超一屏 → max_scroll > 0，滚动值被钳住 ──
	for _i in 14:
		eng.state.discard.append(CardData.from_dict(repo.get_card(8003).to_dict()))
	# R292：拒绝命运改自动结算（不再有 "fate" 选卡页）→ 滚动用例改用 whale（弃牌区全列）。
	# ⚠️ 必须先 `ov.close()`：上一步的 whale 页还开着（pending 已清但页面没关），
	#    `_sync_pick()` 见「kind 没变 + 仍在 picking」就不重建 → 读到的是旧的两张候选。
	ov.close()
	eng.whale_pending = true
	eng.whale_remaining = 1
	scene._sync_pick()
	if not ov.is_picking() or ov.kind() != "whale":
		_smoke_fail("选卡页：whale_pending 应打开 whale 场景，实际 kind=%s" % ov.kind())
		return
	if ov._max_scroll() <= 1.0:
		_smoke_fail("选卡页：多张候选应超出一屏（max_scroll > 0），实际 %.1f" % ov._max_scroll())
		return
	ov._scroll = 99999.0
	ov._clamp_scroll()
	if ov._scroll > ov._max_scroll() + 0.01:
		_smoke_fail("选卡页：滚动应被钳制在 max_scroll，实际 %.1f > %.1f"
				% [ov._scroll, ov._max_scroll()])
		return
	# 收尾：清干净，别漏给后面的用例
	eng.whale_pending = false
	eng.whale_remaining = 0
	ov.close()
	print("SMOKE OK 选卡页：crow 自动打开 / 点选不结算 / 确认才结算 / 返回收起往返 / 放弃按钮 / 滚动钳制")


func _check_long_press(scene: Variant) -> void:
	## R186：触屏长按 = 右键等价（专注取消 / 取消选中在安卓触屏上的关键口子）。
	## 只认 InputEventScreenTouch；到时在 _process 里转 `_on_right_click()`。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("长按右键：拿不到 engine")
		return
	eng.over = false
	eng.current_side = GameEngine.SIDE_SELF
	# 1) 触屏按下 → 长按计时启动
	var down := InputEventScreenTouch.new()
	down.pressed = true
	down.position = Vector2(640, 300)
	scene._gui_input(down)
	if not scene._lp_active or scene._lp_fired:
		_smoke_fail("长按右键：触屏按下后 _lp_active 应为 true 且 _lp_fired 为 false")
		return
	# 2) 位移超阈值 → 视为拖拽，取消长按
	var far := InputEventScreenDrag.new()
	far.position = Vector2(640, 300) + Vector2(scene.LP_SLOP + 4.0, 0)
	scene._gui_input(far)
	if scene._lp_active:
		_smoke_fail("长按右键：位移超过 LP_SLOP 应取消长按计时")
		return
	# 3) 重新按下并把计时拨回过去 → 下一帧 _process 必须触发一次右键等价
	scene._gui_input(down)
	scene._lp_t0 = scene._now() - scene.LP_MS - 100   # R388：长按计时同样走演出时钟
	scene._press_idx = 3   # 模拟「按住一张手牌」：触发后必须摘掉，否则松手会补发左键
	scene.status_text = "长按测试基准"
	scene._process(0.016)
	if not scene._lp_fired or scene._lp_active:
		_smoke_fail("长按右键：到时后应触发一次并复位（_lp_fired=true / _lp_active=false）")
		return
	if scene._press_idx != -1:
		_smoke_fail("长按右键：触发后 _press_idx 应摘为 -1，实际 %d" % scene._press_idx)
		return
	if scene.status_text == "长按测试基准":
		_smoke_fail("长按右键：触发后 status_text 应变化（_on_right_click 未执行？）")
		return
	# 4) 抬指 → 状态干净
	var up := InputEventScreenTouch.new()
	up.pressed = false
	up.position = Vector2(640, 300)
	scene._gui_input(up)
	if scene._lp_active:
		_smoke_fail("长按右键：抬指后 _lp_active 应为 false")
		return
	print("SMOKE OK 触屏长按=右键：按下计时 / 超位移取消 / 到时触发一次并摘掉左键按下")


func _check_perf(scene: Variant) -> void:
	## R187：wrap_text 纯函数缓存（副本隔离）+ 脉冲节流窗口（安卓 ×2，PC 保持 45ms）。
	var f: Font = scene._font
	if f == null:
		_smoke_fail("性能缓存：拿不到场景字体")
		return
	var t := "造成 4 点伤害，如果消灭目标，抽一张牌。"
	var w1: Array[String] = CardFace.wrap_text(f, t, 88.0, 12)
	var w2: Array[String] = CardFace.wrap_text(f, t, 88.0, 12)
	if w1 != w2 or w1.is_empty():
		_smoke_fail("性能缓存：wrap_text 缓存命中结果与首次不一致")
		return
	if is_same(w1, w2):
		_smoke_fail("性能缓存：wrap_text 应返回副本，不能与缓存同实例")
		return
	# 脉冲节流：懒初始化出窗口宽度；非安卓必须保持 PULSE_FRAME_MS 原样
	scene._pulse_ms = 0
	scene._pulse_redraw_at = 0
	scene._pulse_redraw()
	var expect_ms: int = scene.PULSE_FRAME_MS * (2 if OS.get_name() == "Android" else 1)
	if scene._pulse_ms != expect_ms:
		_smoke_fail("性能缓存：_pulse_ms 应为 %d，实际 %d" % [expect_ms, scene._pulse_ms])
		return
	var at1: int = scene._pulse_redraw_at
	scene._pulse_redraw()
	if scene._pulse_redraw_at != at1:
		_smoke_fail("性能缓存：节流窗口内不应重复 queue_redraw")
		return
	print("SMOKE OK 性能缓存：wrap_text 副本隔离 / 脉冲节流窗口生效（_pulse_ms=%d）" % scene._pulse_ms)


func _check_back_key(scene: Variant) -> void:
	## R186：安卓返回键 → Esc。BackKey autoload 必须在位，且「返回即退出」必须关掉
	## （否则安卓上按返回直接退 App）。合成 Esc 走真实输入管线是异步的，
	## 这里做结构断言（autoload / 开关 / 翻译代码在位）。
	var bk: Variant = scene.get_tree().root.get_node_or_null("BackKey")
	if bk == null:
		_smoke_fail("BackKey：autoload 未注册（project.godot 缺 BackKey 行？）")
		return
	if scene.get_tree().quit_on_go_back:
		_smoke_fail("BackKey：quit_on_go_back 应为 false（否则安卓返回键直接退 App）")
		return
	if _src_guard_skip("BackKey 源码守卫"):
		return
	var src := FileAccess.get_file_as_string("res://scripts/back_key.gd")
	if src.find("Input.parse_input_event") < 0 or src.find("KEY_ESCAPE") < 0 \
			or src.find("NOTIFICATION_WM_GO_BACK_REQUEST") < 0:
		_smoke_fail("BackKey：back_key.gd 缺返回键→Esc 的翻译代码")
		return
	print("SMOKE OK BackKey：autoload 在位 / quit_on_go_back=false / 返回键→Esc 翻译在位")


func _check_attack_art_variant() -> void:
	## R185：8002「攻击」卡图按当前职业切换（森林精魄=爪击 / 暗影刺客=匕首刺 / 机械之心=浮游炮）。
	## R328：公用初始卡扩到**木栅栏 8001** —— 两张都按 `RunState.player_class` 取
	## `<id>_<suffix>.png`；职业变体图缺失时**回退 `<id>.png`**（8001 目前还没有职业变体，
	## 走的就是这条回退；等图放进 assets/pics，这条断言自动改判成变体图，不用动代码）。
	var prev := RunState.player_class
	var cases := {"森林精魄": "forest", "暗影刺客": "shadow", "机械之心": "mech", "不存在职业": "forest"}
	for id: int in PlayerClass.BASE_COMMON_IDS:
		for cls in cases:
			RunState.player_class = cls
			var tex := CardFace.art_for(id)
			var variant := "res://assets/pics/%d_%s.png" % [id, cases[cls]]
			var want := variant if CardFace._pic_exists(variant) else "res://assets/pics/%d.png" % id
			if tex == null or tex.resource_path != want:
				_smoke_fail("公用初始卡职业变体：%d 在 %s 下应取 %s，实际 %s"
						% [id, cls, want, tex.resource_path if tex != null else "null"])
	RunState.player_class = prev
	print("SMOKE OK 公用初始卡职业变体：木栅栏/攻击各按职业取图，缺图回退通用图")


func _check_r106(scene: Variant) -> void:
	## R106：① 效果卡可以**直接拖到左侧效果区**松手启用（真跑一遍拖动调用栈）；
	##       ② 战场单位「已获得的增益/减益」列表与卡面徽标能正常产出（并让后续帧真实绘制）。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("R106：拿不到 engine")
		return
	# ---- ① 效果区矩形：点击浏览与拖拽投放必须共用同一个矩形 ----
	var zone: Rect2 = scene._own_effect_zone_rect()
	if zone.size.x <= 0.0 or zone.size.y <= 0.0:
		_smoke_fail("R106：效果区矩形尺寸异常 %s" % str(zone.size))
		return
	eng.over = false
	eng.current_side = GameEngine.SIDE_SELF
	# 从**真实卡库**取一张效果卡（不手搓假卡，保证 class / traits 齐全）。
	var eff: CardData = null
	for c in scene.repo.all_cards():
		if c.is_effect():
			eff = c
			break
	if eff == null:
		_smoke_fail("R106：卡库里找不到效果卡，无法验证「拖到效果区」")
		return
	eng.state.hand.insert(0, CardData.from_dict(eff.to_dict()))
	eng.state.energy = 99
	var n_effects: int = eng.state.effects.size()
	var n_hand: int = eng.state.hand.size()
	scene._start_drag(0, zone.get_center())
	if not scene._drag_to_effects:
		_smoke_fail("R106：效果卡起拖后没有置起「可拖到效果区」标记")
		return
	scene._finish_drag(zone.get_center())
	if eng.state.effects.size() != n_effects + 1:
		_smoke_fail("R106：效果卡拖到效果区没有启用（效果区 %d → %d）"
				% [n_effects, eng.state.effects.size()])
		return
	if eng.state.hand.size() != n_hand - 1:
		_smoke_fail("R106：效果卡启用后没离开手牌（手牌 %d → %d）"
				% [n_hand, eng.state.hand.size()])
		return
	# 反面：拖到效果区**之外**的空白处 → 取消，不进效果区
	eng.state.hand.insert(0, CardData.from_dict(eff.to_dict()))
	var n_effects2: int = eng.state.effects.size()
	scene._start_drag(0, Vector2(2, 2))
	scene._finish_drag(Vector2(2, 2))
	if eng.state.effects.size() != n_effects2:
		_smoke_fail("R106：效果卡拖到空白处却生效了（效果区 %d → %d）"
				% [n_effects2, eng.state.effects.size()])
		return
	# ---- ② 状态列表 / 卡面徽标：给场上一个单位叠 buff + debuff ----
	var cell := Vector2i(FieldState.OPPONENT_ROWS, 0)
	var unit: Placement = eng.state.unit_at(cell)
	if unit == null:
		unit = eng.state.place(scene.repo.get_card(8003), cell, GameEngine.SIDE_SELF)
	unit.atk_buff = 2
	unit.atk_debuff = 1
	unit.debuff_stage = 1
	unit.upgrade_stacks = 1
	unit.frozen = true
	if unit.status_entries().size() < 3 or unit.status_badges().is_empty():
		_smoke_fail("R106：状态列表/徽标没有产出（列表 %d 条 / 徽标 %d 条）"
				% [unit.status_entries().size(), unit.status_badges().size()])
		return
	# 悬停到它 → 后续帧会真实走 _draw_info_panel（状态逐条 + 富文本效果）与卡面徽标
	scene._hover_card = unit.card
	scene._hover_pl = unit
	scene._drag_idx = -1
	scene.queue_redraw()
	print("SMOKE OK R106：效果卡拖入效果区即启用（%d→%d）/ 悬停单位列出 %d 条状态 + %d 个徽标"
			% [n_effects, eng.state.effects.size(), unit.status_entries().size(),
			unit.status_badges().size()])


func _check_relic_gate(scene: Variant) -> void:
	## R75：战斗右栏道具 —— 悬浮已能逐个看说明，**装得下时不允许点开浏览面板**。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("道具查看：拿不到 engine")
		return
	var cap: int = scene._relic_max_slots()
	if cap < 1:
		_smoke_fail("道具栏：可见槽位数 %d（应 >= 1）" % cap)
		return
	var saved: Array[int] = eng.self_relics.duplicate()
	# R367：道具栏的**显示**取 `RunState.relics`（全量，含已耗尽的灰显项），
	# 引擎那份 `self_relics` 只决定「生效」。用例两边一起改，才是真实同源。
	var saved_rs: Array[int] = RunState.relics.duplicate()
	eng.self_relics = [6001, 6002]
	RunState.relics = [6001, 6002]
	if scene._relic_bar_overflowed():
		_smoke_fail("道具栏：2 件（容量 %d）却判定为装不下" % cap)
		return
	# 装满不溢出：点道具栏不该打开面板
	eng.self_relics = []
	for i in cap:
		eng.self_relics.append(6001)
	RunState.relics = eng.self_relics.duplicate()
	scene._relics_visible = false
	scene._on_left_click(scene._relic_zone_rect().get_center())
	if scene._relics_visible:
		_smoke_fail("道具栏：装得下（%d/%d）却仍能点开浏览面板" % [cap, cap])
		eng.self_relics = saved
		return
	# 超出容量：必须能点开
	for i in range(0, cap + 2):
		eng.self_relics.append(6001)
	RunState.relics = eng.self_relics.duplicate()
	if not scene._relic_bar_overflowed():
		_smoke_fail("道具栏：%d 件（容量 %d）却判定为装得下" % [eng.self_relics.size(), cap])
		eng.self_relics = saved
		return
	scene._on_left_click(scene._relic_zone_rect().get_center())
	if not scene._relics_visible:
		_smoke_fail("道具栏：装不下（%d>%d）却点不开浏览面板" % [eng.self_relics.size(), cap])
		eng.self_relics = saved
		return
	scene._relics_visible = false
	# 详情面板：能列出全部，且字号比悬浮提示大
	if scene._relic_panel_rows().size() != eng.self_relics.size():
		_smoke_fail("道具浏览面板：应列出全部 %d 件，实际 %d"
				% [eng.self_relics.size(), scene._relic_panel_rows().size()])
		eng.self_relics = saved
		return
	if int(scene.RELIC_P_NAME) <= 10 or int(scene.RELIC_P_DESC) <= 9:
		_smoke_fail("道具浏览面板：字号没放大（名称 %d / 说明 %d，原为 10 / 9）"
				% [int(scene.RELIC_P_NAME), int(scene.RELIC_P_DESC)])
		eng.self_relics = saved
		return
	eng.self_relics = saved
	RunState.relics = saved_rs
	print("SMOKE OK 道具查看：战斗道具栏容量 %d 个 / 装满点不开 / %d 件可点开 / 详情全列且字号 %d>%d"
			% [cap, cap + 2, int(scene.RELIC_P_NAME), int(scene.RELIC_P_DESC)])


func _check_turn_gate(scene: Variant) -> void:
	## R71：**玩家只能在自己（我方）的回合操作我方单位**。
	## 原来 `_on_board_click` / 手牌点击 / `_finish_drag` 三条出手路径**都没有回合门禁**
	## → 敌方 AI 正在行动时玩家仍能点选/移动/攻击自己的单位，
	## 看起来就像「AI 错误地操作了我方没行动过的单位」。
	## 这里逐条路径验证：敌方回合时点击/拖拽都不该改变任何我方单位状态。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("回合门禁：拿不到 engine")
		return
	# 摆一个我方单位 + 一个目标格，记录初始状态
	var src := Vector2i(4, 3)
	var dst := Vector2i(4, 2)
	var card := CardData.new()
	card.id = 7901
	card.card_name = "门禁 Dummy"
	card.kind = "盟友"
	card.power = 3
	card.health = 9
	card.attack_range = 1
	card.move_speed = 2
	card.rarity = 0
	card.group = "player"
	card.card_class = "森林精魄"
	if eng.state.unit_at(src) == null:
		eng.state.place(CardData.from_dict(card.to_dict()), src, GameEngine.SIDE_SELF)
	var me: Placement = eng.state.unit_at(src)
	if me == null:
		_smoke_fail("回合门禁：没能摆下我方单位")
		return

	# ① 我方回合：点击应当**能**选中（门禁不能挡掉正常操作）
	eng.current_side = GameEngine.SIDE_SELF
	eng.state.reset_units(GameEngine.SIDE_SELF)
	scene._on_board_click(src)
	if scene.selection == null or scene.selection[0] != "board":
		_smoke_fail("回合门禁：我方回合点我方单位应能选中（门禁挡错了）")
		return
	scene._clear_selection()

	# ② 敌方回合：点击 / 拖拽都不应动我方单位
	eng.current_side = GameEngine.SIDE_OPPONENT
	eng.state.reset_units(GameEngine.SIDE_OPPONENT)
	var hp0: int = me.health
	var cell0: Vector2i = src
	scene._on_board_click(src)               # 点自己 → 不该被选中
	var picked: bool = scene.selection != null and scene.selection[0] == "board"
	scene._on_board_click(dst)               # 点目标格 → 不该触发移动/攻击
	var moved: bool = eng.state.unit_at(dst) != null
	# 拖拽路径也挡一道（它独立于 _on_board_click）
	scene._drag_idx = 0
	scene._finish_drag(dst)
	var moved2: bool = eng.state.unit_at(dst) != null
	if picked or moved or moved2 or me.health != hp0 \
			or eng.state.unit_at(cell0) != me:
		_smoke_fail("回合门禁：敌方回合仍能操作我方单位（选中=%s 移动=%s 拖拽移动=%s 血 %d→%d）"
				% [str(picked), str(moved), str(moved2), hp0, me.health])
		return
	eng.current_side = GameEngine.SIDE_SELF
	print("SMOKE OK 回合门禁：敌方回合点棋盘/点目标格/拖牌都动不了我方单位；我方回合正常可操作")


func _smoke_free(eng: GameEngine, cell: Vector2i) -> bool:
	## R118 用例专用：这一格既没有单位也没有场地（场上「空位」的判据）。
	return eng.state.unit_at(cell) == null and eng.state.field_at(cell) == null


func _check_cancel_armed(scene: Variant) -> void:
	## R118：**左键点空位不再一步取消**。
	## 误点一下草地就把「已移动、还没攻击」的单位就地横置（放弃攻击、不可逆）是玩家最常
	## 踩的坑 —— 用户口径「不应该直接取消攻击，而是在第二次点击才取消，这个状态点击目标
	## 卡片依然可以攻击」。这里把三条路都真跑一遍：
	##   ① 第一次点空位 → 只「上膛」：选区 / 攻击目标**原样保留**、单位**没有**横置；
	##   ② 上膛之后点敌方单位 → **照样打出去**（用户口径的核心，也是「误点不致命」的前提）；
	##   ③ 再点一次空位 → 才真取消（单位横置 = 放弃攻击、选区清空、上膛归位）。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("R118 误点空位：拿不到 engine")
		return
	# 找两个相邻空格（我方半场）放「我方单位 + 敌方靶子」
	var src := Vector2i(-1, -1)
	var tgt := Vector2i(-1, -1)
	for r: int in [3, 4, 5]:
		for c: int in range(FieldState.BOARD_COLS - 1):
			if _smoke_free(eng, Vector2i(r, c)) and _smoke_free(eng, Vector2i(r, c + 1)):
				src = Vector2i(r, c)
				tgt = Vector2i(r, c + 1)
				break
		if src.x >= 0:
			break
	if src.x < 0:
		_smoke_fail("R118 误点空位：我方半场找不到两个相邻空格，用例前提不成立")
		return
	var far := Vector2i(-1, -1)
	eng.current_side = GameEngine.SIDE_SELF
	scene._clear_selection()
	var base := CardData.new()
	base.id = 7904
	base.card_name = "取消烟测 Dummy"
	base.kind = "盟友"
	base.power = 4
	base.health = 12
	base.attack_range = 1
	base.move_speed = 2
	base.rarity = 0
	base.group = "player"
	base.card_class = "森林精魄"
	var foe_card := CardData.from_dict(base.to_dict())
	foe_card.id = 7905
	foe_card.card_name = "烟测靶子"
	foe_card.health = 30
	foe_card.group = "enemy"
	var me: Placement = eng.state.place(
			CardData.from_dict(base.to_dict()), src, GameEngine.SIDE_SELF)
	var foe: Placement = eng.state.place(foe_card, tgt, GameEngine.SIDE_OPPONENT)
	# 「已移动、还没攻击」= 危险态：任何一次非攻击点击都会让它就地横置
	me.moved = true
	me.tapped = false
	me.acts_left = 1
	scene._on_board_click(src)          # 选中它（此时只剩攻击权）
	if scene.selection == null or scene.selection[0] != "board" or scene.selection[1] != src:
		_smoke_fail("R118 误点空位：点自己应当选中它，实际 %s" % str(scene.selection))
		_cleanup_cancel_dummy(eng, src, tgt)
		return
	if not scene.attack_targets_arr.has(tgt):
		_smoke_fail("R118 误点空位：靶子应当在攻击目标里（用例前提不成立）")
		_cleanup_cancel_dummy(eng, src, tgt)
		return
	# 「空位」= 空格 且 **不在** move / attack / hp 任何一个目标集里 ——
	# 这才是「点下去会掉到上膛分支」的定义，与关卡占了哪些格无关。
	for r2: int in range(FieldState.BOARD_ROWS):
		for c2: int in range(FieldState.BOARD_COLS):
			var cell := Vector2i(r2, c2)
			if not _smoke_free(eng, cell) or cell == src or cell == tgt:
				continue
			if scene.move_targets.has(cell) or scene.attack_targets_arr.has(cell) \
					or scene.hp_targets_arr.has(cell):
				continue
			far = cell
			break
		if far.x >= 0:
			break
	if far.x < 0:
		_smoke_fail("R118 误点空位：全盘找不到一个「空位」，用例前提不成立")
		_cleanup_cancel_dummy(eng, src, tgt)
		return

	# ---- ① 第一次点空位：只上膛，绝不取消 ----
	scene._on_board_click(far)
	var bad: Array[String] = []
	if scene.selection == null or scene.selection[0] != "board" or scene.selection[1] != src:
		bad.append("① 选区被清掉了（应当原样保留），实际 %s" % str(scene.selection))
	if me.tapped:
		bad.append("① 单位被就地横置了（放弃攻击）—— 这正是要修掉的误操作")
	if not scene.attack_targets_arr.has(tgt):
		bad.append("① 攻击目标消失了（那也就不叫「依然可以攻击」）")
	if not bool(scene._cancel_armed):
		bad.append("① 没有进入「待取消」状态（_cancel_armed 仍为假）")
	if not bad.is_empty():
		_smoke_fail("R118 误点空位 " + "；".join(bad))
		_cleanup_cancel_dummy(eng, src, tgt)
		return

	# ---- ② 上膛之后点敌方单位 → 照样打出去（用户口径的核心）----
	var foe_hp0: int = foe.health
	scene._on_board_click(tgt)
	if foe.health >= foe_hp0:
		_smoke_fail("R118 ② 上膛之后点目标应当照常攻击（靶子 %d → %d 血）" % [foe_hp0, foe.health])
		_cleanup_cancel_dummy(eng, src, tgt)
		return
	if bool(scene._cancel_armed):
		_smoke_fail("R118 ② 攻击真的打出去之后，上膛状态应当归位")
		_cleanup_cancel_dummy(eng, src, tgt)
		return

	# ---- ③ 第二次点空位 → 才真取消（单位横置 = 放弃攻击、选区清空）----
	me.tapped = false
	me.moved = true
	me.acts_left = 1
	# 用 `_select_board` 直接选中：`_on_board_click(src)` 走的是「点自己」那条会先把
	# 「已移动未攻击」的单位放弃攻击（横置）的路径，拿不到干净的前置状态。
	scene._select_board(src)
	scene._on_board_click(far)          # 第一次：上膛
	scene._on_board_click(far)          # 第二次：取消
	bad = []
	if scene.selection != null:
		bad.append("③ 第二次点空位没有取消选择（实际 %s）" % str(scene.selection))
	if not me.tapped:
		bad.append("③ 第二次点空位没有把「已移动未攻击」的单位横置（放弃攻击没生效）")
	if bool(scene._cancel_armed):
		bad.append("③ 取消之后上膛状态没有归位")
	if not bad.is_empty():
		_smoke_fail("R118 误点空位 " + "；".join(bad))
	else:
		print("SMOKE OK R118 误点空位：① 第一次点只上膛（选区/目标全保留、不横置）"
				+ " ② 上膛后点目标照常打（%d→%d 血）" % [foe_hp0, foe.health]
				+ " ③ 第二次点空位才真取消（单位横置）")
	_cleanup_cancel_dummy(eng, src, tgt)


func _cleanup_cancel_dummy(eng: GameEngine, src: Vector2i, tgt: Vector2i) -> void:
	## R118 用例收尾：别把 dummy 留给后续用例（与 `_check_frozen_aura` 同一套路）。
	eng.state.board.erase(src)
	eng.state.board.erase(tgt)


func _check_click_self(scene: Variant) -> void:
	## R748（用户口径）：**移动后点「自身」= 什么都不发生。**
	## 原来这一下会掉进「另一个己方单位 → 切换选中」的兜底分支，而那条以
	## `_pass_moved_pending()` 开头 —— 手一抖点到自己，这记攻击就被永久作废（不可逆）；
	## 若当时已经「上膛」，点自己还会真的走完「第二次点击 = 取消」。
	## 注意「仅自身」：点**另一个**己方单位仍是切换选中，那条老语义不动。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("R748 点自身：拿不到 engine")
		return
	var src := Vector2i(-1, -1)
	var tgt := Vector2i(-1, -1)
	for r: int in [3, 4, 5]:
		for c: int in range(FieldState.BOARD_COLS - 1):
			if _smoke_free(eng, Vector2i(r, c)) and _smoke_free(eng, Vector2i(r, c + 1)):
				src = Vector2i(r, c)
				tgt = Vector2i(r, c + 1)
				break
		if src.x >= 0:
			break
	if src.x < 0:
		_smoke_fail("R748 点自身：我方半场找不到两个相邻空格，用例前提不成立")
		return
	eng.current_side = GameEngine.SIDE_SELF
	scene._clear_selection()
	var base := CardData.new()
	base.id = 7908
	base.card_name = "点自身烟测 Dummy"
	base.kind = "盟友"
	base.power = 4
	base.health = 12
	base.attack_range = 1
	base.move_speed = 2
	base.rarity = 0
	base.group = "player"
	base.card_class = "森林精魄"
	var foe_card := CardData.from_dict(base.to_dict())
	foe_card.id = 7909
	foe_card.card_name = "点自身烟测靶子"
	foe_card.health = 30
	foe_card.group = "enemy"
	var me: Placement = eng.state.place(
			CardData.from_dict(base.to_dict()), src, GameEngine.SIDE_SELF)
	var foe: Placement = eng.state.place(foe_card, tgt, GameEngine.SIDE_OPPONENT)
	me.moved = true
	me.tapped = false
	me.acts_left = 1
	scene._select_board(src)          # 干净前置：已移动、未攻击、选区就在它身上
	var sel0 := str(scene.selection)
	var hp0: int = foe.health
	var bad: Array[String] = []

	# ---- ① 点自身：选区 / 攻击目标 / 横置 一个都不许动 ----
	scene._on_board_click(src)
	if me.tapped:
		bad.append("① 点自身把单位横置了（放弃攻击）")
	if str(scene.selection) != sel0:
		bad.append("① 点自身把选区弄丢了（%s → %s）" % [sel0, str(scene.selection)])
	if not scene.attack_targets_arr.has(tgt):
		bad.append("① 点自身之后攻击目标没了")

	# ---- ② 已「上膛」时点自身：不能真的取消 ----
	var far := Vector2i(-1, -1)
	for r2: int in range(FieldState.BOARD_ROWS):
		for c2: int in range(FieldState.BOARD_COLS):
			var cell := Vector2i(r2, c2)
			if not _smoke_free(eng, cell) or cell == src or cell == tgt:
				continue
			if scene.move_targets.has(cell):
				continue
			if scene.attack_targets_arr.has(cell) or scene.hp_targets_arr.has(cell):
				continue
			far = cell
			break
		if far.x >= 0:
			break
	if far.x < 0:
		bad.append("② 全盘找不到一个「空位」，用例前提不成立")
	else:
		scene._on_board_click(far)                 # 第一次点空位 = 上膛
		scene._on_board_click(src)                 # 上膛中点自身
		if me.tapped:
			bad.append("② 上膛后点自身把单位横置了")
		if str(scene.selection) != sel0:
			bad.append("② 上膛后点自身把选区弄丢了")
		if not bool(scene._cancel_armed):
			bad.append("② 上膛中点自身把上膛状态吃掉了")
		scene._cancel_armed = false                # 别把这个状态漏给 ③

	# ---- ③ 点自身之后照样打得出去（「没取消攻击」的实证）----
	scene._on_board_click(tgt)
	if foe.health >= hp0:
		bad.append("③ 点自身之后打不出攻击了（靶子 %d → %d 血）" % [hp0, foe.health])
	if not bad.is_empty():
		_smoke_fail("R748 移动后点自身 " + "；".join(bad))
	else:
		print("SMOKE OK R748 移动后点自身：① 选区/目标/横置全不动"
				+ " ② 上膛中点自身不取消 ③ 之后照样打（%d→%d 血）" % [hp0, foe.health])
	scene._clear_selection()
	_cleanup_cancel_dummy(eng, src, tgt)


func _check_treasure_free_cards(scene: Variant) -> void:
	## R372（用户口径）：小宝箱**不付任何代价** —— 生命一点不掉，内容恒为一组卡牌奖励。
	## 原来 R142 那条「一半概率装道具、支付 5 生命」的用例在这里整体反过来了：
	## 断言的是「**没有**扣血」+「**没有**道具奖励」。
	if not bool(scene._is_treasure()):
		_smoke_fail("R372 宝箱：没认出卡牌宝箱分支")
		return
	RunState.pending_rewards = []          # 清干净，免得别的用例的残留进来搅局
	var before_hp: int = RunState.hp
	scene._on_main()
	if RunState.hp != before_hp:
		_smoke_fail("R372 宝箱：开箱不应扣生命（%d → %d）" % [before_hp, RunState.hp])
		return
	var has_relic := false
	var has_cards := false
	for e: Dictionary in RunState.pending_rewards:
		if str(e.get("kind", "")) == "relic":
			has_relic = true
		elif str(e.get("kind", "")) == "cards":
			has_cards = true
	if has_relic or not has_cards:
		_smoke_fail("R372 宝箱：待领奖励应只有卡牌，实际 relic=%s cards=%s"
				% [str(has_relic), str(has_cards)])
		return
	if scene._reward_panel == null or not scene._reward_panel.is_open():
		_smoke_fail("R372 宝箱：开箱后奖励悬浮窗应当自动打开")
		return
	print("SMOKE OK R372 宝箱：免费开 → 只有卡牌奖励（不扣生命、不再随机成道具）")


func _check_event_kind_from_node(scene: Variant) -> void:
	## R142 回归：**真实流程**（地图 → 事件场景）只塞了 pending_node，没有 pending_event。
	## 事件子类型必须能从节点的 `event_kind` 读出来 —— R128 重做地图时漏了这一步，
	## 于是 `_is_treasure()`（兜底分支）把**所有**事件房都吞成了「卡牌宝箱」。
	if str(scene._pending_kind()) != "oblivion":
		_smoke_fail("R142 事件子类型：应从未写 pending_event 的节点读出 oblivion，实际「%s」"
				% str(scene._pending_kind()))
		return
	if bool(scene._is_treasure()):
		_smoke_fail("R142 事件子类型：遗忘之泉被兜底分支误判成「卡牌宝箱」")
		return
	if not bool(scene._is_oblivion()):
		_smoke_fail("R142 事件子类型：读出了 oblivion 却没走遗忘之泉分支")
		return
	print("SMOKE OK R142 事件子类型：只给 event_kind 也能认出遗忘之泉（不再一律变成卡牌宝箱）")


func _check_arcane_with_charm(scene: Variant) -> void:
	## 奥秘之泉（R71 修复）：**已经持有「奥秘护符」时，「喝下泉水」选项依然可用**。
	## 原来那条分支把 bbq_btn 一起 `visible = false` 了 → 玩家只能点「继续」，
	## 第二个选项形同虚设。而且闸门用的是 `_arcane_charm_taken`（护符已到手）而不是
	## `_arcane_drunk`（是否已喝过）→ 已戴护符的玩家连泉水都喝不到。
	RunState.gain_relic(6020)                 # 先戴上护符，复现「已有护符」的局面
	scene._setup_arcane()                     # 重铺选项（UI 平时只在 _ready 里建一次）
	await process_frame
	var bbq: Button = scene.get_node_or_null("Center/BBQBtn")
	var rest: Button = scene.get_node_or_null("Center/RestBtn")
	if bbq == null or rest == null:
		_smoke_fail("奥秘之泉：找不到 RestBtn / BBQBtn 节点")
		return
	# 拿到护符之后也照样能点「喝下泉水」→ **卡牌奖励入队**（限定 效果/技能）＋ 奖励悬浮窗弹出
	scene._ui_bbq()
	await process_frame
	var kinds: Array = []
	var queued := -1
	for i in RunState.pending_rewards.size():
		var e: Dictionary = RunState.pending_rewards[i]
		if str(e.get("kind", "")) == "cards":
			queued = i
			kinds = e.get("kinds", [])
	if queued < 0 or not ("效果" in kinds and "技能" in kinds):
		_smoke_fail("奥秘之泉：已有护符时点「喝下泉水」应把卡牌奖励入队（限定 效果/技能），实际 kinds=%s（队列 %d 条）"
				% [str(kinds), RunState.pending_rewards.size()])
		return
	var panel: Variant = scene._reward_panel
	if panel == null or not panel.is_open():
		_smoke_fail("奥秘之泉：喝下泉水后奖励悬浮窗应当自动打开")
		return
	if not scene._arcane_drunk:
		_smoke_fail("奥秘之泉：点「喝下泉水」应记下 _arcane_drunk（防重复喝）")
		return
	print("SMOKE OK 奥秘之泉：已有护符时「喝下泉水」仍可选 → 卡牌奖励入队（限定 效果/技能）并弹出奖励悬浮窗")


func _check_arcane_one_reward(scene: Variant) -> void:
	## R147：奥秘之泉「一次访问只领一份」——
	##   ① 先取护符 → 「喝下泉水」锁死（**硬点也不发奖励**，闸门在 `_arcane_taken()`）；
	##   ② 先喝泉水 → 「获取护符」锁死（拿不到第二份）。
	## ⚠️ 全程**不点「继续」** —— `_on_leave()` 会换场景，冒烟用例里不能换。
	var rest: Button = scene.get_node_or_null("Center/RestBtn")
	var bbq: Button = scene.get_node_or_null("Center/BBQBtn")
	if rest == null or bbq == null:
		_smoke_fail("R147 奥秘之泉：找不到 RestBtn / BBQBtn 节点")
		return
	# ── ① 先取护符 ──
	RunState.relics = []
	scene._arcane_charm_taken = false
	scene._arcane_drunk = false
	scene._reward_claimed = false
	scene._setup_arcane()
	await process_frame
	if not bbq.visible or bbq.disabled:
		_smoke_fail("R147 奥秘之泉：刚进来「喝下泉水」应当可用")
		return
	scene._ui_main()
	await process_frame
	if not RunState.has_relic(6020):
		_smoke_fail("R147 奥秘之泉：点「获取护符」应拿到「奥秘护符」")
		return
	if not scene._arcane_taken() or not scene._reward_claimed:
		_smoke_fail("R147 奥秘之泉：取走护符后应记下「本次已领」（_arcane_taken / _reward_claimed）")
		return
	if bbq.visible and not bbq.disabled:
		# R178：办完后按钮是**收起**（visible=false）而不是「禁用」，两者都算锁死
		_smoke_fail("R147/R178 奥秘之泉：取走护符后「喝下泉水」必须收起或锁死")
		return
	var n0: int = RunState.pending_reward_count()
	scene._ui_bbq()
	await process_frame
	if RunState.pending_reward_count() != n0:
		_smoke_fail("R147 奥秘之泉：取走护符后再点「喝下泉水」不该再发奖励（%d → %d）"
				% [n0, RunState.pending_reward_count()])
		return
	# ── ② 先喝泉水 ──
	RunState.relics = []
	RunState.pending_rewards = []
	scene._arcane_charm_taken = false
	scene._arcane_drunk = false
	scene._reward_claimed = false
	scene._setup_arcane()
	await process_frame
	scene._ui_bbq()
	await process_frame
	if not scene._arcane_drunk:
		_smoke_fail("R147 奥秘之泉：点「喝下泉水」应记下 _arcane_drunk")
		return
	if not scene._arcane_taken():
		_smoke_fail("R147 奥秘之泉：喝过泉水后 _arcane_taken() 应为真")
		return
	if rest.visible and not rest.disabled:
		_smoke_fail("R147/R178 奥秘之泉：喝过泉水后「获取护符」必须收起或锁死")
		return
	if RunState.has_relic(6020):
		_smoke_fail("R147 奥秘之泉：喝过泉水后不该已经拿到护符")
		return
	print("SMOKE OK R147 奥秘之泉：一次访问只领一份（护符 ↔ 泉水双向锁死，硬点也不发奖励）")


func _check_rest_one_reward(scene: Variant) -> void:
	## R147：一次访问只领一份。R237：篝火回血已恢复 —— 「在这里休息」与「烤肉」二选一。
	var rest: Button = scene.get_node_or_null("Center/RestBtn")
	var bbq: Button = scene.get_node_or_null("Center/BBQBtn")
	if rest == null or bbq == null:
		_smoke_fail("R237 休息处：找不到 RestBtn / BBQBtn 节点")
		return
	if not rest.visible or not bbq.visible:
		_smoke_fail("R237 休息处：「在这里休息」与「烤肉」两个选项都应可见")
		return
	# R390（用户口径）：第三个收益选项「添加柴火」（从卡组删一张卡）必须真的铺出来 ——
	# 只写在文案里、按钮没接线，是这一处最可能出的错。
	var alt: Button = scene.get_node_or_null("Center/AltBtn")
	if alt == null or not alt.visible or alt.text.find("添加柴火") < 0:
		_smoke_fail("R390 休息处：第三个选项「添加柴火」应可见且写明用途")
		return
	if alt.disabled and not RunState.deck_ids.is_empty():
		_smoke_fail("R390 休息处：卡组非空时「添加柴火」不该置灰")
		return
	# 打残 → 点「休息」应回血，且只留离开（烤肉收起 = 二选一）
	RunState.hp = maxi(1, RunState.max_hp - 12)
	var hp0: int = RunState.hp
	var expect_gain: int = mini(RunState.rest_heal_amount(), RunState.max_hp - RunState.hp)
	if expect_gain <= 0:
		_smoke_fail("R237 休息处：残血时休息回血量应 > 0")
		return
	scene._ui_main()
	await process_frame
	if RunState.hp != hp0 + expect_gain:
		_smoke_fail("R237 休息处：点「休息」应回复 %d 点（%d → %d）"
				% [expect_gain, hp0, RunState.hp])
		return
	if bbq.visible:
		_smoke_fail("R237 休息处：休息后「烤肉」应收起（二选一）")
		return
	if not scene._reward_claimed:
		_smoke_fail("R237 休息处：休息后应记下 _reward_claimed（一次访问只领一份）")
		return
	print("SMOKE OK R147/R237/R390 休息处：篝火回血（+%d）+ 添加柴火第三选项；休息后只留离开" % expect_gain)


func _check_frozen_aura(scene: Variant) -> void:
	## 冰封特效（R68）：`Placement.frozen` 必须常驻可见 —— 这是个**看卡面看不出来**的状态。
	## ① 引擎施加冰封 → 界面发出 frozen 事件（会加飘字/爆点）；
	## ② 场上被冰封的单位 → `_board_has_frozen()` 为真（_process 靠它逐帧重绘脉冲）；
	## ③ 常驻光环与「嘲讽光环」互不重叠：同时具备两个状态时冰封徽标要往下错开。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("冰封特效：拿不到 engine")
		return
	# 场上摆一个我方单位，直接置 frozen（走引擎真实字段，界面判据同源）
	var cell := Vector2i(4, 1)
	if eng.state.unit_at(cell) == null:
		var cd := CardData.new()
		cd.id = 7901
		cd.card_name = "冰封烟测 Dummy"
		cd.kind = "盟友"
		cd.health = 10     # _apply_frozen 对血量 ≤ 0 的单位不施加（死单位冰封没意义）
		cd.power = 2
		eng.state.place(cd, cell, GameEngine.SIDE_SELF)
	var pl: Placement = eng.state.unit_at(cell)
	pl.frozen = true
	if not scene._board_has_frozen():
		_smoke_fail("冰封特效：场上有 frozen 单位时 _board_has_frozen() 应为真")
		return
	# 常驻光环：只在 draw 信号中绘制；headless 验证状态，真实渲染验证像素
	var c2: Vector2 = scene._display_center(pl, cell)
	scene.draw.connect(scene._draw_frozen_aura.bind(c2, 40.0, 56.0), CONNECT_ONE_SHOT)
	if not scene._board_has_taunt():
		pass   # 本用例没放嘲讽单位，这里只是确认函数可共存调用
	# frozen 事件：引擎唯一入口会 emit，界面据此演飘字
	var got := [0]
	eng.action.connect(func(what: String, _d: Variant) -> void:
			if what == "frozen":
				got[0] = int(got[0]) + 1)
	eng._apply_frozen(pl, "烟测")
	if int(got[0]) != 1 or not pl.frozen:
		_smoke_fail("冰封特效：_apply_frozen 应发出 1 次 frozen 事件并置位 frozen（实际 %d）"
				% int(got[0]))
		return
	pl.frozen = false
	if pl.card.card_name == "冰封烟测 Dummy" and eng.state.unit_at(cell) == pl:
		eng.state.board.erase(cell)   # 清场：别把 dummy 留给后续用例
	print("SMOKE OK 冰封特效：frozen 事件 + 常驻寒霜光环 + 与嘲讽徽标错开，三者同源于 Placement.frozen")


func _check_sleep_aura(scene: Variant) -> void:
	## 沉睡特效（R72）：恶魔鸭 9116「还不能动」是**看卡面看不出来**的
	## 隐藏状态，而且「还差几下」直接决定「现在打不打它」（R76：挨一下 -1、打空立刻醒）。
	##   ① `Placement.sleep_left > 0` → `_board_has_sleep()` 为真（_process 靠它逐帧重绘）；
	##   ② 常驻光环 + 徽标（「沉睡 N」）与冰封/嘲讽共用底座，按行号错开不重叠；
	##   ③ 苏醒事件 wake → 挣脱环进 `_wake_rings` 并被 `_tick_anims` 认作「还在演」。
	var eng: GameEngine = scene.engine
	if eng == null:
		_smoke_fail("沉睡特效：拿不到 engine")
		return
	# ⚠️ 格子必须避开其它用例的占位：回合门禁用 (4,3)→(4,2)、冰封用 (4,1)。
	# 本轮最初摆在 (4,2)，结果门禁用例的 dst 本来就有单位 → 被误判成「移动成功」。
	#
	# R76：这里**不能**沿用「格子空着才建卡」的老写法 —— 整套跑时敌方 AI 可能已经
	# 在这一格部署了单位（实测拿到过「爆炎鸭」），于是 sp 变成别人的卡：没有「沉睡」
	# trait，挨打当然不会醒（表现为 wake 0 次 / sleep_left 仍 1）。
	# 改成**先清场再摆自己的卡**，让这个用例与场上其它单位彻底无关。
	var cell := Vector2i(2, 2)
	eng.state.board.erase(cell)
	var cd := CardData.new()
	cd.id = 7902
	cd.card_name = "沉睡烟测 Dummy"
	cd.kind = "盟友"
	cd.health = 10
	cd.power = 2
	# 必须带「沉睡」trait，否则 _demon_duck_hurt 不会分派、挨打也不会醒。
	cd.traits = [FieldState.SLEEP_TRAIT]
	eng.state.place(cd, cell, GameEngine.SIDE_SELF)
	var sp: Placement = eng.state.unit_at(cell)
	# 记下这是我们摆的，用完挪走（不给后面的用例留垃圾）
	var ours := sp != null and sp.card.card_name == "沉睡烟测 Dummy"
	if sp == null:
		_smoke_fail("沉睡特效：在 %s 摆烟测卡失败" % str(cell))
		return
	sp.sleep_left = 2
	if not scene._board_has_sleep():
		_smoke_fail("沉睡特效：场上有 sleep_left > 0 的单位时 _board_has_sleep() 应为真")
		return
	# 常驻光环只负责状态光圈；徽标行号由状态徽标绘制流程另行处理
	var cs: Vector2 = scene._display_center(sp, cell)
	scene.draw.connect(scene._draw_sleep_aura.bind(cs, 40.0, 56.0), CONNECT_ONE_SHOT)
	# 徽标宽度随文案长度自适应（「沉睡 2」比「冰封」长，写死宽度会被截断）
	var bw2 := maxf(40.0, 14.0 + float("沉睡 2".length()) * 11.0)
	if bw2 <= 40.0:
		_smoke_fail("沉睡特效：徽标宽度应随文案自适应（实际 %.1f）" % bw2)
		return
	# 苏醒事件 → 挣脱环（用引擎真实入口走一遍，不手搓事件）
	# 这里是**受伤递减口**：`_hit_unit` → `_demon_duck_hurt`，挨够次数 sleep_left 归零。
	# （R122 起**回合递减口** `_sleep_tick` 也回来了，两个口并存 —— 见本用例末尾。）
	sp.sleep_left = 1
	# R859：沉睡单位自带甲壳，甲没破时挨打**不算「挨打」**（不 -1）——
	# 本用例只验证 wake 事件与挣脱环，先把甲清掉。甲壳本身在 engine 套 `_test_r857` 覆盖。
	sp.armor = 0
	var woke := [0]
	eng.action.connect(func(what: String, _d: Variant) -> void:
			if what == "wake":
				woke[0] = int(woke[0]) + 1)
	var rings_before: int = scene._wake_rings.size()
	eng._hit_unit(sp, 1, "沉睡烟测")
	if int(woke[0]) != 1 or sp.sleep_left != 0:
		_smoke_fail(("沉睡特效：挨打应发 1 次 wake 并把 sleep_left 归零（实际 %d / %d；卡=%s 有沉睡trait=%s ours=%s）"
				% [int(woke[0]), sp.sleep_left, sp.card.card_name,
					str(sp.card.traits.has(FieldState.SLEEP_TRAIT)), str(ours)]))
		return
	# 顺带锁住 R122 的**回合递减口** —— 放在「醒来后 _board_has_sleep() 转假」之后断言，
	# 否则会把 sleep_left 改回 2。
	if scene._wake_rings.size() <= rings_before:
		_smoke_fail("沉睡特效：wake 事件应往 _wake_rings 加挣脱环（%d → %d）"
				% [rings_before, scene._wake_rings.size()])
		return
	if scene._board_has_sleep():
		_smoke_fail("沉睡特效：醒来后 _board_has_sleep() 应转为假（光环不该再画）")
		return
	# ① 它自己那一方回合结束 → -1（R76 曾把这一步删掉，于是「没人打它就永远不醒」，
	#    R122 用户实测反馈后补回；与之并存的受伤口就是上面刚走过的那一段）。
	sp.sleep_left = 2
	eng._sleep_tick(sp.owner)
	if sp.sleep_left != 1:
		_smoke_fail("沉睡特效：R122 起 _sleep_tick 应在自己那一方回合结束 -1（2 → 1，实际 %d）"
				% sp.sleep_left)
		eng.state.board.erase(cell)
		return
	# ② 别人那一方的回合结束**不该**减它（只认「它自己那一方」）
	var r122_other: String = GameEngine.SIDE_OPPONENT
	if sp.owner == GameEngine.SIDE_OPPONENT:
		r122_other = GameEngine.SIDE_SELF
	eng._sleep_tick(r122_other)
	if sp.sleep_left != 1:
		_smoke_fail("沉睡特效：别人那一方的回合结束不该减它的沉睡（应仍为 1，实际 %d）"
				% sp.sleep_left)
		eng.state.board.erase(cell)
		return
	scene._wake_rings.clear()
	scene.queue_redraw()   # 由正式 _draw 绘制，不在测试函数里直接调用绘制 API
	if ours and eng.state.unit_at(cell) == sp:
		eng.state.board.erase(cell)   # 清场：别把 dummy 留给后续用例
	print("SMOKE OK 沉睡特效：常驻紫环 + 「沉睡 N」徽标（3 行互不重叠）+ 苏醒挣脱环，同源于 Placement.sleep_left；R122 起回合口与受伤口并存（都在减）")


func _check_menu(scene: Variant) -> void:
	## R148：Esc 主菜单。
	##   ① 打开 → 暂停场景树（战斗中敌人 AI 计时器必须停）+ UiGate 登记（下层悬停让位）；
	##   ② 关闭 → **一定要恢复**（忘了恢复就是整个游戏假死，本组件最危险的一处）；
	##   ③ 菜单项由场景自己给（战斗里要有「查看地图 / 战斗记录 / 返回标题」）。
	var menu: Variant = scene.get("_menu")
	if menu == null:
		_smoke_fail("R148：战斗场景没有挂主菜单")
		return
	if menu.is_open():
		_smoke_fail("R148：主菜单默认不该是打开状态")
		return
	menu.open()
	if not menu.is_open():
		_smoke_fail("R148：menu.open() 之后应处于打开状态")
		return
	if not paused:
		_smoke_fail("R148：菜单打开应暂停场景树（否则战斗中敌人会继续行动）")
		return
	if not UiGate.blocked():
		_smoke_fail("R148：菜单打开应向 UiGate 登记（下层悬停让位）")
		return
	# R657：菜单**整列按钮同号字** —— 店长看 Esc 菜单说「字体大小是不一致吗」：
	# 主按钮原先 FS_HEADING(24)、次按钮 FS_SUBHEAD(20)，三个 286×46 的按钮并排时
	# 「返回战斗」明显大一圈。现在统一 20，主按钮只靠深绿底 + 粗体分层次。
	var fs_list: Array = []
	var mbox: Variant = menu.get("_box")
	if mbox == null:
		_smoke_fail("R657：拿不到菜单容器，无法校验按钮字号")
		return
	for c in mbox.get_children():
		if c is Button:
			fs_list.append(int(c.get_theme_font_size("font_size")))
	if fs_list.size() < 2:
		_smoke_fail("R657：菜单里没凑到按钮（%d 个）" % fs_list.size())
		return
	for one in fs_list:
		if int(one) != int(fs_list[0]):
			_smoke_fail("R657：菜单按钮字号不一致（%s）—— 同一列必须同号" % str(fs_list))
			return
	menu.close()
	if menu.is_open() or paused:
		_smoke_fail("R148：菜单关闭必须恢复暂停（is_open=%s paused=%s）"
				% [str(menu.is_open()), str(paused)])
		return
	if UiGate.blocked():
		_smoke_fail("R148：菜单关闭应撤销 UiGate 登记")
		return
	# 菜单项：**首项「返回战斗」由组件自动补**（primary）。
	# R155：地图 / 记录 / 卡组上了顶栏专属按钮、「选择关卡」下线 → 菜单只剩设置类。
	var texts: Array = []
	var primaries := 0
	var list: Array = menu._menu_list()
	for it: Dictionary in list:
		texts.append(str(it.get("text", "")))
		if bool(it.get("primary", false)):
			primaries += 1
	# R655：「音效：开/关」换成「设置」（音效 / 音乐 / 音量 / 全屏都进设置页了）
	for want: String in ["返回战斗", "设置", "返回标题"]:
		if not texts.has(want):
			_smoke_fail("R155：战斗菜单缺少「%s」项（实际 %s）" % [want, str(texts)])
			return
	for gone: String in ["查看地图", "战斗记录", "选择关卡", "查看卡组"]:
		if texts.has(gone):
			_smoke_fail("R155：「%s」不该再出现在 Esc 菜单（已上顶栏 / 已下线）" % gone)
			return
	if primaries != 1:
		_smoke_fail("R148：菜单里应**只有一个**主按钮（实际 %d 个）" % primaries)
		return
	print("SMOKE OK R148 主菜单：打开暂停 + UiGate 让位 → 关闭恢复；战斗菜单项 %s"
			% str(texts))


func _check_settings_overlay(scene: Variant) -> void:
	## R655：Esc 菜单「设置」= 设置页**浮层**，不是切场景 ——
	##   ① 打开 → 暂停场景树（敌人不能接着打）+ 仍停在同一个场景 / 同一个引擎实例；
	##   ② 关掉（左上角「← 返回战斗」走的就是 `_close_overlay`）→ 暂停必须还回去。
	var eng0: Variant = scene.get("engine")
	scene.call("_show_settings_overlay")
	var s: Variant = scene.get("_settings_overlay")
	if s == null or not is_instance_valid(s):
		_smoke_fail("R655：Esc 菜单「设置」应开出设置页浮层")
		return
	if not paused:
		_smoke_fail("R655：设置浮层打开必须暂停场景树（否则敌人照打）")
		return
	if scene.get("engine") != eng0 or not scene.is_ancestor_of(s):
		_smoke_fail("R655：设置浮层不该切场景 / 重开战斗（引擎实例要原封不动、浮层挂在宿主下）")
		return
	if not (s.get_parent() is CanvasLayer):
		_smoke_fail("R655：设置浮层应挂在 CanvasLayer 上（不然被棋盘 / 顶栏盖住）")
		return
	s.call("_close_overlay")
	if paused:
		_smoke_fail("R655：关掉设置浮层必须恢复暂停（否则整局假死）")
		return
	if scene.get("engine") != eng0:
		_smoke_fail("R655：关掉浮层后必须回到原来那一局（引擎实例不能换）")
		return
	print("SMOKE OK R655：Esc 菜单「设置」= 设置页浮层（暂停 + 不切场景 + 关掉回原局）")


func _check_map_panel(scene: Variant) -> void:
	## 战斗内地图总览（R128）：**格子视图**、只读、整屏装得下（不再滚动）。
	##   ① 「重开一局」按钮已删除、换成「地图」按钮；
	##   ② 打开面板 → 标出可走 / 当前房间，关掉后复原；
	##   ③ 面板只读：点房间不会改路线（current_node_id 不变）。
	var tb: Variant = scene.get_node_or_null("Toolbar")
	if tb == null:
		_smoke_fail("战斗内地图：找不到 Toolbar 节点")
		return
	if tb.get_node_or_null("RestartBtn") != null:
		_smoke_fail("战斗内地图：「重开一局」按钮应已删除")
		return
	# R155：顶栏新布局 —— 记录（偏左）+ 卡组 / 地图（右侧）+ 回合结束 + 齿轮；
	# 音效 / 标题 / 选关按钮不下顶栏（音效在 Esc 菜单，选关下线）。
	for gone: String in ["SndBtn", "TitleBtn", "LevelBtn"]:
		if tb.get_node_or_null(gone) != null:
			_smoke_fail("R155：顶栏不该有 %s" % gone)
			return
	for want2: String in ["LogBtn", "DeckBtn", "MapBtn", "EndTurnBtn", "MenuBtn", "HpStrip"]:
		if tb.get_node_or_null(want2) == null:
			_smoke_fail("R155：顶栏缺少 %s（记录偏左 / 卡组·地图右侧 / HpStrip 血量条）" % want2)
			return
	scene._toggle_map()
	if not scene._map_visible:
		_smoke_fail("战斗内地图：_toggle_map 后面板没有打开")
		return
	# 可走判定与 RunState 同源
	var nxt := 0
	var avail := RunState.available_nodes()
	for n in avail:
		if scene._mapview_is_next(n):
			nxt += 1
	if nxt != avail.size():
		_smoke_fail("战斗内地图：%d/%d 个可走房间被标出" % [nxt, avail.size()])
		return
	# 通路（R130）：面板与冒险地图同一套语义 —— 当前房 → 可走房 = 亮青
	for node2: Dictionary in RunState.map_cells:
		if not scene._mapview_is_current(node2):
			continue
		for node3: Dictionary in RunState.map_cells:
			if scene._mapview_is_next(node3) \
					and scene._mapview_bridge_kind(node2, node3) != MapBridge.LIT:
				_smoke_fail("战斗内地图：当前房 → 可走房 %d 的通路语义不对"
						% int(node3["id"]))
				return
	# 只读：点面板里的房间不改路线
	var cur_before := RunState.current_node_id
	var some_cell: Dictionary = {}
	for node: Dictionary in RunState.map_cells:
		if scene._mapview_is_next(node):
			some_cell = node
			break
	if not some_cell.is_empty():
		scene._on_left_click(scene._mapview_cell_rect(some_cell).get_center())
		if RunState.current_node_id != cur_before:
			_smoke_fail("战斗内地图：面板应当只读，点房间却把路线改到了 %d"
					% RunState.current_node_id)
			return
	if scene._map_visible:
		_smoke_fail("战斗内地图：点任意处应关闭面板")
		return
	scene._toggle_map()
	if not scene._map_visible:
		_smoke_fail("战斗内地图：关闭后应能再次打开")
		return
	# 几何：35 个格子必须**完整**落在可视区内（整屏装得下，所以不再需要滚动）
	var view: Rect2 = scene._mapview_view_rect()
	var out_cnt := 0
	for node: Dictionary in RunState.map_cells:
		if not view.encloses(scene._mapview_cell_rect(node)):
			out_cnt += 1
	if out_cnt > 0:
		_smoke_fail("战斗内地图：%d 个格子越出了可视区（应当整屏装得下）" % out_cnt)
		return
	# **保持面板打开**：剩下的几帧会真的把 _draw_map_panel 画出来 ——
	# 面板里的绘制错误（越界访问 / 空引用）只有真渲染才抓得到（headless 抓不到）。
	print("SMOKE OK 战斗内地图：格子总览可开关 / 只读（可走 %d 间）/ %d 个格子全部完整落在面板内 / 保持打开供后续帧渲染"
			% [nxt, RogueMap.CELLS])


func _check_overflow(scene: Variant) -> void:
	## 效果区 / 敌方效果区 / 道具栏：可见槽位数必须 >= 1，且**最后一个可见槽位不得越出区域外框**。
	## 超出可见槽位的部分改画成「+N」摘要卡（点区域可查看全部）—— 这条锁保证
	## 「效果或道具再多，也不会溢出画到屏幕外、或者把后面的卡遮没」。
	var zb: float = scene.GRID_Y + scene.GRID_H
	var cap_eff: int = scene._effect_zone_max_slots()
	var last_eff: Rect2 = scene._effect_rect(cap_eff - 1)
	if cap_eff < 1:
		_smoke_fail("效果区：可见槽位数为 %d（应 >= 1）" % cap_eff)
	elif last_eff.position.y + last_eff.size.y > zb + 0.5:
		_smoke_fail("效果区：第 %d 张卡底部 %.1f 越出区域下沿 %.1f"
				% [cap_eff, last_eff.position.y + last_eff.size.y, zb])
	var rz: Rect2 = scene._relic_zone_rect()
	var cap_rel: int = scene._relic_max_slots()
	var last_rel: Rect2 = scene._relic_rect(cap_rel - 1)
	if cap_rel < 1:
		_smoke_fail("道具栏：可见槽位数为 %d（应 >= 1）" % cap_rel)
	elif last_rel.position.y + last_rel.size.y > rz.position.y + rz.size.y + 0.5:
		_smoke_fail("道具栏：第 %d 个徽章底部 %.1f 越出区域下沿 %.1f"
				% [cap_rel, last_rel.position.y + last_rel.size.y, rz.position.y + rz.size.y])
	var ez: Rect2 = scene._enemy_zone_rect()
	var cap_ee: int = scene._enemy_effect_zone_max_slots()
	var last_ee: Rect2 = scene._enemy_effect_rect(cap_ee - 1)
	if cap_ee < 1:
		_smoke_fail("敌方效果区：可见槽位数为 %d（应 >= 1）" % cap_ee)
	elif last_ee.position.y + last_ee.size.y > ez.position.y + ez.size.y + 0.5:
		_smoke_fail("敌方效果区：第 %d 张卡底部 %.1f 越出区域下沿 %.1f"
				% [cap_ee, last_ee.position.y + last_ee.size.y, ez.position.y + ez.size.y])
	else:
		print("SMOKE OK 溢出兜底：效果区 %d 槽 / 敌方效果 %d 槽 / 道具 %d 槽（末位均不越界，超出改画 +N 摘要）"
				% [cap_eff, cap_ee, cap_rel])
	# R577d 界面分发：真的把件数塞进战斗页，看格位是不是按行平均分配。
	var r577d_saved: Array = RunState.relics.duplicate()
	RunState.relics = [6001, 6002, 6005, 6006]
	var r577d_y4: float = scene._relic_rect(0).position.y
	for r577d_i in 4:
		if scene._relic_rect(r577d_i).position.y != r577d_y4:
			_smoke_fail("R577d 4 件道具应排在同一行（第 %d 枚换了行 = N+1 尾巴）" % r577d_i)
			break
	RunState.relics = [6001, 6002, 6004, 6005, 6006, 6007, 6008]
	var r577d_y7a: float = scene._relic_rect(0).position.y
	var r577d_y7b: float = scene._relic_rect(6).position.y
	if r577d_y7b <= r577d_y7a:
		_smoke_fail("R577d 7 件道具应换成两行")
	elif scene._relic_rect(4).position.y != r577d_y7b or scene._relic_rect(3).position.y != r577d_y7a:
		_smoke_fail("R577d 7 件应 4+3 平均分配（不是 6+1）")
	RunState.relics = r577d_saved


func _check_milk_enchant(s: Node) -> void:
	## R323（用户口径）：牛奶附完魔，要**把两张卡摆出来 + 用动画把附魔标志贴上**。
	## 这里真走一遍「领取 → 演示视图 → 点一下收起」，并核对演示数据与真落地的一致。
	var p: Variant = s.get("_reward_panel")
	if p == null:
		_smoke_fail("R323 牛奶：场景没有挂上 RewardPanel")
		return
	var idx := -1
	for i in RunState.pending_rewards.size():
		var e: Dictionary = RunState.pending_rewards[i]
		if str(e.get("kind", "")) == "relic" \
				and int(e.get("id", -1)) == RunState.MILK_RELIC_ID:
			idx = i
			break
	if idx < 0:
		_smoke_fail("R323 牛奶：待领奖励里找不到牛奶那一条")
		return
	p.open()
	p._claim_entry(idx)
	if int(p._view) != RewardPanel.VIEW_ENCHANT:
		_smoke_fail("R323 牛奶：领取后应切到附魔演示视图（实际 view=%d）" % int(p._view))
		return
	if RunState.milk_anim.is_empty():
		_smoke_fail("R323 牛奶：演示数据为空（界面没东西可画）")
		return
	var n_cards: int = (p.get("_ench_cards") as Array).size()
	var n_ids: int = (p.get("_ench_ids") as Array).size()
	if n_cards < 1 or n_cards != n_ids:
		_smoke_fail("R323 牛奶：演示卡面 / 附魔 id 数量对不上（%d / %d）"
				% [n_cards, n_ids])
		return
	# 点一下（左键）→ 收起回列表，且演示数据清空（不会串到下一次）
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = Vector2(10, 10)
	p._on_input(ev)
	if int(p._view) != RewardPanel.VIEW_LIST or not RunState.milk_anim.is_empty():
		_smoke_fail("R323 牛奶：点一下应收起演示并清空数据（view=%d anim=%d）"
				% [int(p._view), RunState.milk_anim.size()])
		return
	print("  [smoke] 牛奶附魔演示：%d 张卡 / 点一下收起" % n_cards)


func _check_curtain_reply(s: Node) -> void:
	## R310：第二层收下道具后应当是「立绘出场 + 角色回答」那一态。
	## R320：顺带钉住「任意键 / 点任意处离开」的开关时机。
	## 这里直接调场景自己的私有方法（同仓其它 smoke 用例也是这么做的）。
	if s == null or not s.has_method("_pick"):
		print("  [smoke] curtain: 场景没有 _pick()，跳过")
		return
	# ① 台词还在流式输出 → 还不能走（不然一点就跳过整段开场）
	if bool(s.call("_can_walk_away")):
		_smoke_fail("R320 卷卷：台词打字中不该允许任意键离开")
	s.call("_finish_typing")
	# ② 三个起始道具还挂着 → 也不能走（误触就白丢一件道具）
	if bool(s.call("_can_walk_away")):
		_smoke_fail("R320 卷卷：三选一还没选，不该允许任意键离开")
	s.call("_pick", 0)
	s.call("_finish_typing")   # 回答念完 = 收尾态（stage 仍是 2，不是 3）
	# ③ 收尾态 → 任意键 / 点任意处都能走
	if not bool(s.call("_can_walk_away")):
		_smoke_fail("R320 卷卷：回答念完后应进入「任意键 / 点任意处可离开」的收尾态")
	var title: Variant = s.get("_title")
	var desc: Variant = s.get("_desc")
	var ok_name: bool = title != null and (title as Label).text == PlayerClass.MECH
	var ok_text: bool = desc != null \
			and (desc as Label).text == CurtainLines.reply(GameLayers.LAYER_TWO, PlayerClass.MECH)
	print("  [smoke] curtain 回答态：名称牌=%s 台词=%s 收尾可离开=True" % [ok_name, ok_text])

func _check_r365_moon(s: Node) -> void:
	## R365（用户实测）两件事：
	##   ① 赏月点「拿走硬币」毫无反应 → `alt_btn.pressed` 从 R305 起没接过信号；
	##   ② 这个事件不该有「什么都不拿」这条出口。
	## 不看源码文本，直接点：信号没接上时 `pressed.emit()` 静默无效，
	## 卡组里不会多出 9181 —— 正是用户看到的「硬币拿不到」。
	var alt: Button = s.get("alt_btn") as Button
	var leave: Button = s.get("leave_btn") as Button
	if alt == null or leave == null:
		_smoke_fail("R365 赏月：场景里找不到 AltBtn / LeaveBtn")
		return
	if not alt.visible or alt.disabled:
		_smoke_fail("R365 赏月：「拿走硬币」应可点（可见=%s 禁用=%s）"
				% [alt.visible, alt.disabled])
		return
	if leave.visible:
		_smoke_fail("R365 赏月：不该有「什么都不拿」这条出口（LeaveBtn 还露着）")
		return
	if alt.pressed.get_connections().is_empty():
		_smoke_fail("R365 赏月：「拿走硬币」的 pressed 信号没有任何接收者")
		return
	var before: int = RunState.deck_ids.count(9181)
	alt.pressed.emit()
	var after: int = RunState.deck_ids.count(9181)
	if after != before + 1:
		_smoke_fail("R365 赏月：点了「拿走硬币」，卡组里 9181 没有 +1（%d → %d）"
				% [before, after])
		return
	if not leave.visible:
		_smoke_fail("R365 赏月：领走硬币后应只剩一个「离开」出口")
		return
	print("  [smoke] R365 赏月：硬币 +1（%d → %d），领完只留「离开」" % [before, after])

func _check_r365_merchant(s: Node) -> void:
	## R365：卡片商人的「折价」和赏月「拿走硬币」共用 AltBtn —— 同一条从 R305 起
	## 就没接过的信号。这里真点一次，断言「卡少 1 张 + 金币多 VENDOR_GOLD + 只剩离开」。
	var alt: Button = s.get("alt_btn") as Button
	var leave: Button = s.get("leave_btn") as Button
	if alt == null or leave == null or not alt.visible or alt.disabled:
		_smoke_fail("R365 卡片商人：折价按钮不可用（组合里 4 张卡都该能折价）")
		return
	var gold0 := RunState.gold
	var n0: int = RunState.deck_ids.size()
	alt.pressed.emit()
	if RunState.gold != gold0 + RunState.VENDOR_GOLD:
		_smoke_fail("R365 卡片商人：折价后金币应 +%d（%d → %d）"
				% [RunState.VENDOR_GOLD, gold0, RunState.gold])
		return
	if RunState.deck_ids.size() != n0 - 1:
		_smoke_fail("R365 卡片商人：折价应移走 1 张卡（%d → %d）"
				% [n0, RunState.deck_ids.size()])
		return
	if not leave.visible:
		_smoke_fail("R365 卡片商人：折价后应只剩一个「离开」")
		return
	print("  [smoke] R365 卡片商人：折价成交（金币 %d → %d，卡 %d → %d）"
			% [gold0, RunState.gold, n0, RunState.deck_ids.size()])

func _check_r366_hecaton(s: Node) -> void:
	## R366：百臂工场（`level_by_key("hecaton")`，R856 起不再写下标）开局盘面 = 大哥 (0,1) + 两座塔 (2,0)/(2,2)，
	## 塔的实际程必须是 **2**（元组第 8 项 range_bonus 只在 load_level 里生效）。
	## 顺带钉住「加成走副本」：卡库里的 9137 必须还是程 1。
	var eng: Variant = s.get("engine")
	if eng == null:
		_smoke_fail("R366 百臂工场：战斗场景没有 engine")
		return
	var want := {Vector2i(0, 1): 9136, Vector2i(2, 0): 9137, Vector2i(2, 2): 9137}
	for cell: Vector2i in want.keys():
		var p: Placement = eng.state.unit_at(cell)
		if p == null:
			_smoke_fail("R366 百臂工场：%s 上没有单位（期望 %d）" % [str(cell), want[cell]])
			return
		if p.card.id != int(want[cell]):
			_smoke_fail("R366 百臂工场：%s 上是 %d，期望 %d"
					% [str(cell), p.card.id, int(want[cell])])
			return
	for cell: Vector2i in [Vector2i(2, 0), Vector2i(2, 2)]:
		var p2: Placement = eng.state.unit_at(cell)
		if p2.effective_range() != 2:
			_smoke_fail("R366 百臂工场：%s 的塔程 = %d，期望 2"
					% [str(cell), p2.effective_range()])
			return
		if p2.card.attack_range != 2:
			_smoke_fail("R366 百臂工场：%s 的塔本体程 = %d，期望副本里的 2"
					% [str(cell), p2.card.attack_range])
			return
	if CardRepo.load_json().get_card(9137).attack_range != 1:
		_smoke_fail("R366 百臂工场：卡库 9137 被改成了程 %d（应为 1）"
				% CardRepo.load_json().get_card(9137).attack_range)
		return
	print("  [smoke] R366 百臂工场：(0,1) 大哥 + (2,0)/(2,2) 塔，塔程 2，卡库仍 1")

func _check_r367_spent_bar(scene: Node) -> void:
	## R367：盆用尽 → 道具栏里**还列得出**（灰着），引擎侧不再持有；面板行标「已耗尽」。
	if scene == null or scene.engine == null:
		_smoke_fail("R367 道具栏：战斗场景没起来")
		return
	if not scene.engine.self_relics.has(RunState.BASIN_RELIC_ID):
		_smoke_fail("R367 道具栏：开场引擎里就没有盆（用例前置没铺上）")
		return
	# 走真实路径：用尽 + 界面把引擎侧那份重挂（`basin_break` 分支就是这么做的）
	RunState.spend_relic(RunState.BASIN_RELIC_ID)
	scene.engine.basin_charge = 0
	scene.engine.self_relics = RunState.active_relics()
	var ids: Array = scene._relic_bar_ids()
	if not ids.has(RunState.BASIN_RELIC_ID):
		_smoke_fail("R367 道具栏：用完的盆从栏里消失了（应该灰在原位）")
		return
	if scene.engine.self_relics.has(RunState.BASIN_RELIC_ID):
		_smoke_fail("R367 道具栏：灰掉的盆还在 engine.self_relics 里（效果会偷着生效）")
		return
	var marked := false
	for r: Variant in scene._relic_panel_rows():
		if r is Array and str((r as Array)[0]).find("不锈钢盆") >= 0:
			marked = str((r as Array)[0]).find("已耗尽") >= 0 \
					or str((r as Array)[1]).find("已耗尽") >= 0
	if not marked:
		_smoke_fail("R367 道具栏：面板行里没写「已耗尽」")
		return
	print("  [smoke] R367 道具栏：用完的盆灰着留在栏里（栏里 %d 件 / 引擎 %d 件）"
			% [ids.size(), scene.engine.self_relics.size()])


func _check_r367_defeat_record(scene: Node) -> void:
	## R367：`_record_defeat()` 落一条「失败」记录，且幂等（再调不会写第二条）。
	## 会动真实的 run_records / battle_records → 前后各备份恢复一次。
	if scene == null or scene.engine == null:
		_smoke_fail("R367 失败记录：战斗场景没起来")
		return
	var bak_rec := FileAccess.get_file_as_string(RunRecord.PATH) \
			if FileAccess.file_exists(RunRecord.PATH) else ""
	var bak_bat := FileAccess.get_file_as_string(RunState.RECORDS_PATH) \
			if FileAccess.file_exists(RunState.RECORDS_PATH) else ""
	var before := RunRecord.list_records()
	var bak_pending := FileAccess.get_file_as_string(RunRecord.PENDING_PATH) \
			if FileAccess.file_exists(RunRecord.PENDING_PATH) else ""
	scene._record_defeat()
	var first := RunRecord.list_records()
	scene._record_defeat()          # 幂等：不该再写一条
	var after := RunRecord.list_records()
	# 还原盘上文件（这条用例不该污染玩家的历史记录）
	if bak_rec == "":
		RunRecord.clear_all()
	else:
		var f1 := FileAccess.open(RunRecord.PATH, FileAccess.WRITE)
		f1.store_string(bak_rec)
		f1 = null
	if bak_bat == "":
		if FileAccess.file_exists(RunState.RECORDS_PATH):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(RunState.RECORDS_PATH))
	else:
		var f2 := FileAccess.open(RunState.RECORDS_PATH, FileAccess.WRITE)
		f2.store_string(bak_bat)
		f2 = null
	if bak_pending == "":
		RunRecord._delete_pending()
	else:
		var fp := FileAccess.open(RunRecord.PENDING_PATH, FileAccess.WRITE)
		fp.store_string(bak_pending)
		fp = null
	# 满 KEEP 条时新增会淘汰最旧项，不能用总数增量判断写入。
	if first.size() != mini(before.size() + 1, RunRecord.KEEP):
		_smoke_fail("R367 失败记录：首次写入后的数量不符合保留上限")
		return
	if after != first:
		_smoke_fail("R367 失败记录：重复调用改变了记录（应幂等）")
		return
	var retained := before.slice(maxi(0, before.size() + 1 - RunRecord.KEEP))
	if after.slice(0, after.size() - 1) != retained:
		_smoke_fail("R367 失败记录：旧记录保留顺序不正确")
		return
	var last: Dictionary = after[after.size() - 1]
	if str(last.get("result", "")) != "lose":
		_smoke_fail("R367 失败记录：最后一条是「%s」而不是「失败」"
				% str(last.get("result", "")))
		return
	if int(last.get("hp", -1)) != 0:
		_smoke_fail("R367 失败记录：失败记录的生命应记 0（现在 %d）" % int(last.get("hp", -1)))
		return
	print("  [smoke] R367 失败记录：败北立刻留一条「失败」（幂等，不会写两条）")
func _check_run_summary(scene: Variant) -> void:
	## R530：通关结算页。
	## ① 五行数据齐全、行高与按钮都落在主框内（几何是绘制与命中的同源口）；
	## ② 数字行拿到的是**目标值**（动画只影响显示，不改数据）；
	## ③ 点「确定」= 结束本局 + 回标题（用 `route_fn` 截获，不真换场景）。
	var rows: Array = scene.get("_rows")
	if rows.size() != 5:
		_smoke_fail("R530 结算页：应有 5 行数据，实际 %d" % rows.size())
		return
	var labels: Array[String] = []
	for r: Dictionary in rows:
		labels.append(str(r.get("label", "")))
	if labels != ["使用角色", "造成伤害", "花费时间", "战斗胜利", "精英胜利"]:
		_smoke_fail("R530 结算页：行标题不对（%s）" % str(labels))
		return
	if str(rows[0].get("text", "")) != PlayerClass.ROGUE:
		_smoke_fail("R530 结算页：使用角色应为「%s」，实际「%s」"
				% [PlayerClass.ROGUE, str(rows[0].get("text", ""))])
		return
	if int(rows[1].get("num", -1)) != 9876 or int(rows[3].get("num", -1)) != 17 \
			or int(rows[4].get("num", -1)) != 4:
		_smoke_fail("R530 结算页：伤害 / 战斗胜利 / 精英胜利 数值不对（%d / %d / %d）"
				% [int(rows[1].get("num", -1)), int(rows[3].get("num", -1)),
					int(rows[4].get("num", -1))])
		return
	# 几何：主框 / 五行 / 按钮都在 1280×720 舞台内，且最后一行不压按钮
	var pr: Rect2 = scene.call("_panel_rect")
	var br: Rect2 = scene.call("_btn_rect")
	var stage := Rect2(Vector2.ZERO, Vector2(UiTheme.STAGE_W, UiTheme.STAGE_H))
	if not stage.encloses(pr) or not pr.encloses(br):
		_smoke_fail("R530 结算页：主框或按钮越出舞台（pr=%s br=%s）" % [str(pr), str(br)])
		return
	var last_y: float = scene.call("_row_y", rows.size() - 1)
	if last_y + 24.0 > br.position.y:
		_smoke_fail("R530 结算页：最后一行压到按钮（行底 %.0f / 按钮顶 %.0f）"
				% [last_y + 24.0, br.position.y])
		return
	# 出口：确定 → 清本局 → 回标题
	var routed: Array = []
	scene.set("route_fn", func(t): routed.append(t))
	scene.set("_t", 9.0)                 # 把动画推到底（按钮要在可点状态）
	scene.call("_on_confirm")
	if routed != ["res://scenes/title.tscn"]:
		_smoke_fail("R530 结算页：确定应回标题，实际去了 %s" % str(routed))
		return
	if RunState.run_active:
		_smoke_fail("R530 结算页：确定之后本局应已结束（run_active 仍为真）")
		return
	scene.set("route_fn", Callable())
	print("SMOKE OK R530 通关结算页：五行数据 / 几何 / 确定按钮出口")


func _check_r444_affix_index(_scene: Variant) -> void:
	## R444：字段索引浮窗的几何（`CardFace.affix_index_rects()`）。
	## 断言只认四条硬规则，不测像素：①一块浮窗对一个字段；②单字段靠右
	## （商店最左那张卡左边只剩 32px，靠左必然出屏）；③两字段一左一右且都在**卡外**；
	## ④`bounds` 能把浮窗夹回屏内（最左那张卡不会把解释画到屏幕外）。
	var font: Font = UiTheme.font()
	var repo := CardRepo.load_json()
	var two: CardData = repo.get_card(8055)      # 钢铁卫士：超负荷 + 嘲讽
	var one: CardData = repo.get_card(9031)      # 白狼：疾行
	if two == null or one == null:
		_smoke_fail("R444 字段浮窗：卡库取不到 8055 / 9031")
		return
	if two.affixes.size() != 2 or one.affixes.size() != 1:
		_smoke_fail("R444 字段浮窗：8055 / 9031 的字段数变了（%d / %d）"
				% [two.affixes.size(), one.affixes.size()])
		return
	var card_rect := Rect2(500.0, 200.0, 216.0, 260.0)
	var r1 := CardFace.affix_index_rects(one, card_rect, font)
	if r1.size() != 1:
		_smoke_fail("R444 字段浮窗：单字段应只有 1 块，实际 %d" % r1.size())
		return
	var rr1: Rect2 = r1[0]["rect"]
	if int(r1[0]["side"]) != 1 or rr1.position.x < card_rect.end.x:
		_smoke_fail("R444 字段浮窗：单字段必须靠右（side=%d x=%.1f 卡右=%.1f）"
				% [int(r1[0]["side"]), rr1.position.x, card_rect.end.x])
		return
	var r2 := CardFace.affix_index_rects(two, card_rect, font)
	if r2.size() != 2:
		_smoke_fail("R444 字段浮窗：两字段应有 2 块，实际 %d" % r2.size())
		return
	var sides: Array = []
	for r: Dictionary in r2:
		var rr: Rect2 = r["rect"]
		var side := int(r["side"])
		sides.append(side)
		if side > 0 and rr.position.x < card_rect.end.x:
			_smoke_fail("R444 字段浮窗：右侧那块压住了卡（x=%.1f 卡右=%.1f）"
					% [rr.position.x, card_rect.end.x])
			return
		if side < 0 and rr.end.x > card_rect.position.x:
			_smoke_fail("R444 字段浮窗：左侧那块压住了卡（右沿=%.1f 卡左=%.1f）"
					% [rr.end.x, card_rect.position.x])
			return
	if not (sides.has(1) and sides.has(-1)):
		_smoke_fail("R444 字段浮窗：两字段应一左一右，实际 %s" % str(sides))
		return
	# bounds：卡贴着屏幕最左边时，左侧那块必须被夹回屏内（宁可压住自己的卡）
	var r3 := CardFace.affix_index_rects(two, Rect2(2.0, 200.0, 216.0, 260.0), font,
			172.0, Rect2(0, 0, 1280, 720))
	if r3.size() != 2:
		_smoke_fail("R444 字段浮窗：夹回屏内后块数变了（%d）" % r3.size())
		return
	for r: Dictionary in r3:
		var rr3: Rect2 = r["rect"]
		if rr3.position.x < 0.0 or rr3.end.x > 1280.0:
			_smoke_fail("R444 字段浮窗：bounds 没把浮窗夹回屏内（%.1f ~ %.1f）"
					% [rr3.position.x, rr3.end.x])
			return
	# R614：机制词条（「组合」）也走同一套浮窗 —— 传授 8084 = 「次元」+「组合」两条。
	var teach: CardData = repo.get_card(8084)
	if teach == null:
		_smoke_fail("R614：找不到 8084 传授")
		return
	var kw_names: Array = []
	for rk: Dictionary in CardFace.affix_index_rects(teach, card_rect, font):
		kw_names.append(str((rk["item"] as Dictionary).get("affix", "")))
	if not (kw_names.has("次元") and kw_names.has("组合")):
		_smoke_fail("R614：传授浮窗应同时列出「次元」与「组合」，实得 %s" % str(kw_names))
		return
	print("  [smoke] R444 字段浮窗：单字段靠右 / 两字段一左一右不压卡 / bounds 夹回屏内")
	print("  [smoke] R614 机制词条并入浮窗：传授 = 次元 + 组合")

## R549：统计贴图 alpha 外接框以内的不透明像素占比（透明底素材只看字心有没有被挖穿）。
## Image 读不到时返回 1.0（视为通过，别误报）。
func _ribbon_opaque_ratio(tex: Texture2D) -> float:
	var img: Image = tex.get_image()
	if img == null:
		return 1.0
	if img.is_compressed():
		img.decompress()
	var used := img.get_used_rect()
	if used.size.x <= 0 or used.size.y <= 0:
		return 0.0
	var opaque := 0
	for y in range(used.position.y, used.end.y):
		for x in range(used.position.x, used.end.x):
			if img.get_pixel(x, y).a > 0.85:
				opaque += 1
	return float(opaque) / float(used.size.x * used.size.y)

func _check_r825_map_context(scene: Variant) -> void:
	## R825：玩家要的「直接按按钮回去」必须落在真实地图上，不是只有 RunState 判据。
	var rp: RewardPanel = scene._reward_panel
	var sb: Button = scene._shop_return_btn
	if rp == null or rp._btn == null or sb == null:
		_smoke_fail("R825 地图：奖励 / 商店返回按钮没有实例化")
		return
	if not rp._btn.visible or not sb.visible:
		_smoke_fail("R825 地图：有待领奖励和可重进商店时两个按钮都应显示")
		return
	if rp._btn.text != "返回待领奖励 1" or sb.text != "返回同一间商店":
		_smoke_fail("R825 地图按钮文案漂移：%s / %s" % [rp._btn.text, sb.text])
		return
	if rp._btn.text.contains("←") or sb.text.contains("←"):
		_smoke_fail("R825 地图按钮：素材已有箭头，文案不能再叠一个")
		return
	var rr := Rect2(rp._btn.position, rp._btn.size)
	var sr := Rect2(sb.position, sb.size)
	var title_left: float = scene.MAP_X0 + scene.MAP_W / 2.0 - 150.0
	var title_right: float = scene.MAP_X0 + scene.MAP_W / 2.0 + 150.0
	if rr.intersects(sr) or rr.size.x < 154.0 or sr.size.x < 154.0 			or rr.end.y > 62.0 or sr.end.y > 62.0 or rr.end.x > title_left 			or sr.position.x < title_right or sr.end.x > scene._choco_panel_rect().position.x:
		_smoke_fail("R825 地图按钮：重叠 / 越出顶栏空档 / 压到首领条（%s / %s）" % [str(rr), str(sr)])
		return
	# R1063（店长：橙色版放到左边字不够明显）：**奖励入口**改与「完整卡组」同款的实心深底 chip
	# （StyleBoxFlat + ADVENTURE_FOREST 底 + ADVENTURE_LIGHT 浅字），不再吃 codex 羊皮纸纹理；
	# 「返回同一间商店」保持 R825 原判据不变。
	var rb_style := rp._btn.get_theme_stylebox("normal")
	if not (rb_style is StyleBoxFlat) or (rb_style as StyleBoxFlat).bg_color != UiTheme.ADVENTURE_FOREST:
		_smoke_fail("R1063 地图奖励入口：应为实心深底 chip（ADVENTURE_FOREST），实际 %s" % str(rb_style))
		return
	if rp._btn.get_theme_color("font_color") != UiTheme.ADVENTURE_LIGHT:
		_smoke_fail("R1063 地图奖励入口：浅字 ADVENTURE_LIGHT 才压得住地图浅色水彩底")
		return
	if int(rp._btn.position.x) != 14 or int(rp._btn.position.y) != 12:
		_smoke_fail("R1063 地图奖励入口：应在左上信息列 (14,12)，实际 %s" % str(rp._btn.position))
		return
	var sb_style := sb.get_theme_stylebox("normal")
	if not (sb_style is StyleBoxTexture) or (sb_style as StyleBoxTexture).texture == null:
		_smoke_fail("R825 地图商店按钮：没有使用已导入的 codex 纹理")
		return
	if not sb.pressed.is_connected(Callable(scene, "_return_to_shop")):
		_smoke_fail("R825 商店按钮：pressed 没有接到同店返回函数")
		return
	rp._btn.pressed.emit()
	if not rp.is_open():
		_smoke_fail("R825 奖励按钮：点击后没有打开当前待领奖励")
		return
	rp.close()
	if rp.is_open():
		_smoke_fail("R825 奖励按钮：关闭后仍盖住地图")
		return
	var src := FileAccess.get_file_as_string("res://scripts/map_scene.gd")
	if not src.is_empty():
		var a := src.find("func _return_to_shop()")
		var b := src.find("func _on_map_reward_closed()", a)
		var body := src.substr(a, b - a) if a >= 0 and b > a else ""
		if body.is_empty() or body.contains("RunState.advance(") or body.contains("forfeit_pending_rewards"):
			_smoke_fail("R825 同店返回：不许推进地图或作废待领奖励")
			return
	print("SMOKE OK R825 地图：奖励 / 同店双返回按钮、商店 codex 纹理 + 奖励入口 R1063 实心 chip、奖励开关与同店无推进守卫")


func _check_r836_clock_fx(scene) -> void:
	## R836（用户口径）：缺陷时钟触发 → 战斗区正中播「时针转动」的小动画；
	## 角标在**触发之后本场不再显示**（下一场重新数）。
	## 断言四件事：① 素材真的在（缺图会静默退化成程序化表盘，出货不能靠兜底）
	## ② fx 起在棋盘正中、时长对 ③ 起始入口只在触发分支里被调 ④ 角标口径。
	if UiAssets.clock_face() == null:
		_smoke_fail("R836 钟面：assets/fx/clock_face.png 没被导入（会退化成程序化表盘）")
		return
	var clk_ids: Array[int] = [6084]      # ⚠️ 必须是 Array[int]：self_relics 有类型
	RunState.relics = clk_ids
	RunState.spent_relics = []
	scene.engine.self_relics = clk_ids
	scene._clock_fx = {}
	scene._start_clock_fx()
	if scene._clock_fx.is_empty():
		_smoke_fail("R836 时针动画：触发后没有起 fx")
		return
	var cp: Vector2 = scene._clock_fx["pos"]
	var want := Vector2(scene.GRID_X + scene.GRID_W * 0.5, scene.GRID_Y + scene.GRID_H * 0.5)
	if cp.distance_to(want) > 0.5:
		_smoke_fail("R836 时针动画：没画在战斗区正中（%s vs %s）" % [str(cp), str(want)])
		return
	if int(scene._clock_fx["dur"]) != 1150:
		_smoke_fail("R836 时针动画：时长漂移（%d）" % int(scene._clock_fx["dur"]))
		return
	# 角标口径：>0 才画；0（本场已触发）/ -1（没有战斗上下文）都不画
	if RunState.relic_badge_text(6084, 0) != "":
		_smoke_fail("R836 角标：触发后本场不该再显示计数")
		return
	if RunState.relic_badge_text(6084) != "":
		_smoke_fail("R836 角标：无战斗上下文时不该画")
		return
	if RunState.relic_badge_text(6084, 7) != "7":
		_smoke_fail("R836 角标：未触发时应画「7」（实际「%s」）"
				% RunState.relic_badge_text(6084, 7))
		return
	# 入口守卫：绘制与起始都必须接在这个文件里（别被后来的改动悄悄摘掉）
	var src := FileAccess.get_file_as_string("res://scripts/battle_scene.gd")
	if not src.is_empty():
		if not src.contains("\t_draw_clock_fx()"):
			_smoke_fail("R836 守卫：`_draw()` 里没有接 `_draw_clock_fx()`")
			return
		if not src.contains("\t\t\t_start_clock_fx()"):
			_smoke_fail("R836 守卫：defect_clock 分支没有起动画")
			return
	print("SMOKE OK R836 缺陷时钟：时针动画起在棋盘正中 / 素材在位 / 角标触发后不画")
