extends Control
## 肉鸽冒险地图（R128 重写）—— **7 列 × 5 行的相接正方形格子**。
##
## 与旧版的根本区别：旧版是「14 个分层列 + 圆节点 + 连线 + 上下滚动」，新版是一张
## 固定 5×7 的网格 —— 每格一个房间，房间之间用「门」相连，玩家在网格上自由走动。
##
## 规则（与 RogueMap 的生成约束一一对应）：
##   * 起点固定在最下一行中间 (3,4)；**左上 (0,0) 与右上 (6,0) 固定为大宝箱**；
##   * 每一格都写明房间类型；**「?」房要走进才揭晓**（揭晓后永久显示真实类型）；
##   * **R145 视野规则（本版核心，两条要分开看）**：
##     ① **通路（小桥）全图可见** —— 路线看得见，玩家才规划得了「怎么走到大宝箱」；
##     ② **格子里是什么默认被迷雾遮住**，只有以下四处看得见：走过的房间 /
##        当前房间 / 当前房间**有门的邻居**（=「下一步」能选的几间）/ 两处大宝箱地标。
##        判定口只有一个：`RunState.known_node()`（战斗内的地图总览也读它）。
##     奖励道具「鹰哨」（6026）可以让全图的迷雾立刻散尽；
##   * 每层 12 块巧克力：进入**没走过**的房间扣 1 块（悬浮会提示 -1），
##     原路返回走过的房间不扣、并且什么都不发生；
##   * 巧克力扣到 0 → 当前房间结算完 → 「入夜了，强大的敌人来袭」→ Boss 战。
##   * ⚠️ R357：**第三层不用这套**（用户口径「第三层不再使用巧克力机制」）：
##     这一层是一字直道，格子不扣块数、HUD 不显示计数、永不入夜 ——
##     Boss 战只由「走到直道尽头的 Boss 格」触发（`_commit_enter` 的 "boss" 分支）。
##
## 界面：每层一张背景图（缺图回退渐变）+ **半透明格子**（尽量不把背景图挡死）。
## 地图整体（826 × 590）能完整放进视口 —— 所以旧版的滚动 / 滚动提示 / 滚动条已全部移除。

const MapVisual = preload("res://scripts/map_visual.gd")
const MapMaterial = preload("res://scripts/battle_hud_material.gd")
const UiTheme = preload("res://scripts/ui_theme.gd")
const UiDrag = preload("res://scripts/ui_drag.gd")   # R405：滚轮 / 触屏拖动 的唯一口
const MapBridge = preload("res://scripts/map_bridge.gd")
const UiRoll = preload("res://scripts/ui_roll.gd")

const CELL := 118.0                  # 格子边长（正方形，相邻格共享边）
const MAP_W := 826.0                 # 7 × 118
const MAP_H := 590.0                 # 5 × 118
const MAP_X0 := 200.0                # R554：地图右移，右侧给道具栏（两列 + 一点留空）让位
const MAP_Y0 := 94.0                 # 标题行 + 信息行之下

const VIEW_H := 720.0
const DRAG_THRESHOLD := 6.0          # 弃用（保留：点击判定仍用它区分按下/拖动）

# ---- R177：地图标记（画图 / 旗子 / 橡皮；当局内任何入口进地图都看得到）----
const MARK_PEN := 0                  # 画图模式：拖动画任意线条（职业色）
const MARK_FLAG := 1                 # 标记模式：点放小旗子（职业色）
const MARK_ERASE := 2                # 擦除模式：拖动的橡皮擦
const MARK_LINE_W := 3.5             # 笔画宽度（另垫 2px 暗描边）
const MARK_ERASE_R := 12.0           # 橡皮命中半径
const MARK_MIN_STEP := 3.0           # 笔画取点最小间距（去掉手抖冗余点）
## R179：入夜前的缓冲（秒）—— 巧克力耗尽后，等**当前格结算完**再播「入夜」：
##   * 进场过场刚结束 → 留这点时间让玩家看清「当前格落定」（过场期间绝不触发入夜）；
##   * 从战斗 / 事件 / 奖励窗回到地图 → 也给同样长度的缓冲，别一回来就糊黑屏。
const BOSS_HOLD_AFTER_ENTER := 0.55
## R194：鸭之低语的行走节奏（秒）。进地图先等一拍，让玩家看清「命运选了哪一间」；
## 之后每步只隔一小段 —— 路过走过的旧房间时，看起来就是被一路拽着往前走。
const WHISPER_FIRST_DELAY := 1.6
const WHISPER_STEP_DELAY := 0.55
var _mark_mode := -1                 # 当前标记模式（-1 = 关，行为与旧版一致）
var _mark_drawing := false           # 左键按下中（画线中 / 擦拭中 / 预备放旗）
var _mark_cur: PackedVector2Array = PackedVector2Array()   # 正在画的笔画（松手才入栈）
var _mark_flag_press := Vector2(-1, -1)                    # 旗子按下位置（拖动则不触发放旗）
var _boss_hold := 0.0              # R179：入夜触发倒计时（> 0 时即使 boss_pending 也不播）

# ---- 视觉常量（只服务本文件；跨文件的房间类型色在 UiTheme.MAP_NODE_COLORS）----
const COL_CELL_FILL := Color(0.94, 0.91, 0.80, 0.48)        # 未走过的格子底（半透明，露出背景图）
const COL_CELL_FILL_DONE := Color(0.64, 0.73, 0.55, 0.40)   # 走过的格子底（稍实一点）
const COL_CELL_LINE := Color(1, 1, 1, 0.14)                 # 格子分隔线
const COL_CELL_LINE_DONE := Color(0.94, 0.88, 0.72, 0.30)   # 走过的格子边（暖白）
                                                            # ⚠️ R130 起**不再是金**：
                                                            # 旧版金色格边与金色通路撞色 →
                                                            # 连接根本看不出来
# 通路（小桥）的画法与染色统一在 scripts/map_bridge.gd + UiTheme.MAP_BRIDGE_*。
const COL_PANEL := Color(0.18, 0.24, 0.18, 0.92)            # HUD 小面板底
const COL_PANEL_LINE := Color(1, 1, 1, 0.12)
const COL_CHOCO_FALLBACK := Color("6b3f24")                 # 巧克力缺图时的兜底「整块」底
const COL_CHOCO_SEG := Color("8c5a2e")                      # 兜底：小方格填充
const COL_CHOCO_SEG_HI := Color(0.86, 0.65, 0.40, 0.45)     # 兜底：小方格上沿高光
const COL_CHOCO_EDGE := Color(0.20, 0.12, 0.07, 0.90)       # 兜底：外描边

# ---- 迷雾（R145）----
## 「还看不清里面是什么」的格子：**只盖内容，不盖通路**。小桥画在两格之间的墙上、
## 本来就不在格子里 —— 所以「路线可见 / 内容不可见」这两件事互不打扰，
## 不需要任何裁剪或遮挡技巧。
const COL_CELL_FOG_FILL := Color(0.13, 0.16, 0.22, 0.60)    # 迷雾格的格子底
                                                            # ⚠️ **中性色，不按类型染色** ——
                                                            # 类型色一染就等于把内容漏了
const COL_FOG_BASE := Color(0.15, 0.18, 0.25, 0.85)         # 云雾底色（青灰，别太黑）
const COL_FOG_HI := Color(0.42, 0.49, 0.62, 0.13)           # 云团高光（低透明度 → 融成一片）
const COL_FOG_LO := Color(0.05, 0.06, 0.10, 0.16)           # 云团阴影
const FOG_PUFFS := 10       # 每格画几团云（位置/大小按格子 id 抖动，见 _fog_rand）

# ---- 进场过场（R131）----
## 走进**没去过的**房间时先播一段过场：那一格的图标一边放大一边飞到屏幕中心，
## 亮出房间类型文字，同时在右侧巧克力计数旁亮出「巧克力 -1」。播完才真的进入房间。
## ⚠️ **换图标不用改这里的任何一行**：房间图标走 `UiAssets.node_icon()`、
##    巧克力走 `UiAssets.chocolate()`，都按 `CardFace.fit_rect` **等比**缩放
##    （不预设素材长宽比、不拉伸），缺图各自有程序化回退。
const ANIM_DUR := 1.45            # 过场总时长（秒）
const ANIM_ICON_S := 168.0        # 图标放大到的边长
const ANIM_TEXT_DY := 122.0       # 类型文字在图标中心下方多少 px
const ANIM_COST_W := 82.0         # 过场里「巧克力 -1」小牌的宽度
const ENTER_SLIDE := 0.30           # R151 P1-10：过场前「当前房间」金标先沿桥滑到目标房间（秒）
## 房间类型 → 过场文字（**唯一出处**）。其余界面要同一套文案就读这里。
## 「unknown」= 玩家点它时还是「?」，所以是「不确定的命运」。
const ENTER_LABELS := {
	"battle": "战斗",
	"elite": "精英战斗",
	"event": "随机事件",
	"rest": "片刻休息",
	"unknown": "不确定的命运",
	"chest": "宝箱",
	"bigchest": "大宝箱",
	"shop": "神秘商店",
	"start": "起点",
	"boss": "首领战",       # R356：第三层直道尽头的启示者
}

# ---- 巧克力计数（R131：素材改成「长方形整块」→ 图标槽改成横向的）----
const CHOCO_PANEL_W := 118.0
const CHOCO_PANEL_H := 30.0
const CHOCO_PANEL_Y := 56.0
const CHOCO_ICON_W := 52.0
const CHOCO_ICON_H := 24.0
const CHOCO_ROWS := 2             # 缺图兜底的小方格行数（与新素材的「2 行」呼应）
const CHOCO_COLS := 4

var _font: Font
var _font_bold: Font
var sfx: Sfx
var _t := 0.0
var _pulse_redraw_at := 0     # R186：呼吸/脉冲节流重绘的下次许可时刻（ms）
var _pulse_ms := 0            # 实际节流窗口（懒初始化；PC 33ms，安卓固定 90ms）
var _hover_id := -1

# ── R447 冒险家的遗物：两件道具都要落在地图上 ──
## 冒险笔记：改过的那一格亮金光（进地图才开始倒计时 → 玩家一定看得见）。
var _flash_id := -1
var _flash_t := 0.0
const FLASH_SECS := 14.0
## 燧石：正在等玩家点一格房间（R448 起全图任选）。
var _flint_pick := false
var _flint_ids: Array = []
var _flint_blocked: Array = []   # R448：整张图里「点不着」的那几格（起点 / 商店 / 当前格 / 已有篝火）
## R555 飞行器：正在等玩家点一个「没走过」的房间传送过去。
var _fly_pick := false
var _fly_ids: Array = []
var _fly_blocked: Array = []     # 飞行器点不着的那几格（走过 / 起点 / Boss / 固定商店 / 空地）
var _mouse := Vector2.ZERO
var _records_visible := false
var _records_scroll := 0.0
var _records: Array = []
var _shot := false            # --screenshot 探针钉帧（R151：滚动类动画一律钉死）
var _deck_visible := false          # R545：完整卡组全屏浏览窗是否打开（PickOverlay view_only）
var _deck_pick: PickOverlay = null  # R545：完整卡组全屏浏览窗（复用战斗弃牌区的 PickOverlay）
var _deck_auto_open := false        # R545：--deck 出图旗标 → 等 _deck_pick 建好再开
var _relics_visible := false
var _menu: UiMenu = null          # Esc 主菜单（R148）
var _menu_btn: Button = null      # 上栏那个齿轮（**自绘图标**，需要它算尺寸/hover）
var _deck_btn: Button = null      # R155：右上「卡组」按钮（非战斗界面也能直接看卡组，不必先按 Esc）
var _relic_scroll := 0.0
var _relic_tip_pin := false       # R407 出图：把悬停钉在第一个道具上（--relictip）
var _key_tip_pin := false         # R553 出图：把悬停钉在第一个信物上（--keytip）
var _whisper_auto := false
var _whisper_next: Dictionary = {}   # 命运本轮选中的下一间（画紫圈的目标）
var _whisper_wait := 0.0             # 距命运落下一步还有多少秒（<= 0 即可走）
var _reward_panel: RewardPanel = null
var _shop_return_btn: Button = null   # R825：地图左上「返回同一间商店」
## R405：面板（道具 / 记录 / 卡组）这次按下**拖动过没有** ——
## 触屏上「按下滑一下」与「点一下」是同一个手势序列，不分开就会「一滑就把面板关了」。
var _panel_dragged := false
var _drag_press_pos := Vector2.ZERO
var _press_active := false
var _dragging := false
var _boss_name := ""            # 本层 Boss 关卡名（名牌显示；懒加载一次）
var _boss_alert := false        # 「入夜了…」提示是否正在显示（防止重复触发）
var _move_note := ""            # 上一次移动的短提示（如「你已走过这里」）
var _move_note_t := 0.0
var _anim_cell: Dictionary = {}  # 正在播进场过场的房间（空 = 没在播）
var _anim_t := 0.0               # 过场已播时长（秒）
var _anim_hold := false          # 演示用：停在过场末尾不真的进入（截图核验）
## 出图用：强行指定「画哪一层的背景图」（`-- --bg 3`）——
## 第三层目前只有事件、没有战斗关卡，进不去；靠它才能单独验 map_bg_3 的观感。
## 0 = 不覆盖，照常跟 RunState.current_layer 走。
var _bg_layer := 0


func _ready() -> void:
	UiTheme.attach_stage(self)   # R519：宽屏下内容居中，背景溢出铺满两侧
	_font = UiTheme.font()
	_font_bold = UiTheme.font_bold()
	_shot = "--screenshot" in OS.get_cmdline_user_args()
	# ⚠️ 出图/调试先把档案切到测试档：地图 _ready 会 start_run（bump run_start）+
	#    check_achievements，不切就会把玩家真实统计写脏（R353 的教训，story 那边踩过）。
	if _shot:
		ProfileData.set_test_mode()
	var _bg_args := OS.get_cmdline_user_args()
	var _bi := _bg_args.find("--bg")
	if _bi >= 0 and _bi + 1 < _bg_args.size():
		_bg_layer = maxi(0, int(str(_bg_args[_bi + 1])))
	sfx = Sfx.new()
	add_child(sfx)
	_records = RunState.load_records()
	# R352：进地图检查一次成就 —— 「进行任意一局游戏」解锁故事 1。
	# 幂等，随便多调（读档续战也会跑到这里，不会重复解锁）。
	ProfileData.check_achievements(StoryRepo.load_json())
	ProfileData.flush()
	# R339：本层 Boss 已经打完、但层还没推进（在结算面板上直接关掉游戏 / 走选卡页回到地图）
	# → 这里补一次推进。否则地图会停在「Boss 已打、巧克力 0」的死局：既不会再入夜，也走不动。
	# ⚠️ 必须排在兜底 start_run **之前**：advance_layer 会换层 + 满血，不需要再开新局。
	# ⚠️ 这里只**推进**、不自己跳卷卷：`advance_layer` 会把本层的起始道具候选填回
	#    `relic_choice`，下面那段既有的「候选非空 → 去卷卷」重定向会接着做（源码锁也认那条判据）。
	# ⚠️ R372：**第三层故意不填**（用户口径「3 层的起始点不需要道具事件，只需要回复生命」）——
	#    `advance_layer` 在这一层把候选置空，于是不会跳卷卷，玩家直接落在地图上。
	# R825：Boss 战后直接退出再读档时，先留在本层让玩家领奖励；
	# 旧顺序会先 advance_layer → forfeit_pending_rewards，奖励就被换层规则误吞了。
	if RunState.run_active and RunState.boss_beaten and RunState.pending_reward_count() == 0:
		var nxt := GameLayers.next_layer(RunState.current_layer)
		# R990：试玩版打到第二层 Boss 即胜 —— 这条回退分支以前没有试玩判定。
		#（读档闸 `RunSave.demo_blocked_reason()` 已把「二层 Boss 已胜」的完整版档拦在外面，
		# 这里是纵深防御：真走到了也只留在本层，不进第三层。）
		if GameBuild.is_demo() and RunState.current_layer >= GameLayers.LAYER_TWO:
			nxt = 0
		if nxt > 0:
			RunState.advance_layer(nxt)
	# 兜底：直接打开地图场景（调试）时临时开一局，避免空场景
	# ⚠️ R339：**本局已经收尾**（通关 / 失败）时不兜底 —— 否则通关那一场若因奖励面板转去选卡、
	#    再回到地图，会在这张图上「诈尸」出一个新局（玩家看到的是「刚通关又回地图」）。
	if RunState.run_finished:
		SceneFx.goto("res://scenes/title.tscn", true)
		return
	if not RunState.run_active or RunState.map_cells.is_empty():
		# R377：内存里没活局（例如刚在别处 `end_run(false)` 清过，或者被拉回地图时
		# 状态已被清空），但盘上还有一份**能读的**续档 → 先把档读回来。
		# 直接 `start_run()` 会用一张新图把玩家真正的续档覆盖掉，那就是
		# 「继续游戏进去发现不是原来那一局 / 卡组没了」的来源。
		var _resumed := false
		# ⚠️ 出图 / 演示模式不许读档：否则 `--screenshot --layer 3` 会先被玩家的真档拦下来，
		# 截出来的东西取决于那个人当时打到哪了（回归里也最怕这种「看运气的截图」）。
		if (not _shot and not RunState.run_active
				and RunState.map_cells.is_empty() and RunSave.has_save()):
			_resumed = RunSave.load_run()
			# R486：读档失败**必须说出来**（版本 / 卡池 / 地图坏了）。这条路未必有标题页
			# 在屏幕上（直接开 map.tscn / 被别处拉回来），所以走通用轻提示，文案与标题页同一句。
			if not _resumed and RunSave.last_error_kind != "missing":
				UiToast.toast(RunSave.last_error, 5200)
			if _resumed and not RunState.resume_battle.is_empty():
				# 档停在「一场没打完的战斗」里 → 回那一场（与标题页「继续游戏」同口径）
				SceneFx.goto("res://scenes/battle.tscn", true)
				return
		if not _resumed:
			RunState.start_run(RogueMap.generate(_rng(), GameLayers.LAYER_DEFAULT),
					GameLayers.LAYER_DEFAULT)
	# R356 出图：`-- --screenshot --layer 3` 直接开一局第三层 ——
	# 直道要打完第二层才能看到，没有这个口子就没法单独验（也验不了起点回血）。
	# ⚠️ 只在出图模式生效，正常游玩永远走上面那条。
	if _shot:
		var _lay_args := OS.get_cmdline_user_args()
		var _lay_i := _lay_args.find("--layer")
		if _lay_i >= 0 and _lay_i + 1 < _lay_args.size():
			var _lay_v := maxi(1, int(str(_lay_args[_lay_i + 1])))
			RunState.start_run(RogueMap.generate(_rng(), _lay_v), _lay_v)
	# R176：地图 BGM 按层取（第一层 Poema / 第二层 Strategy4）。
	# 位置必须在上面那段兜底 start_run **之后** —— 否则 current_layer 还没定。
	Bgm.play_map(RunState.current_layer)
	# -- --relics：演示道具栏（截图验证用）
	if "--relics" in OS.get_cmdline_user_args():
		RunState.relics = [6001, 6005, 6010]
		RunState.relic_choice = []
	# -- --relicmany：R470 出图 —— 塞二十件道具，核验「一行排满换下一行、无限堆叠、
	# 让开固定 UI（卡组按钮 / 巧克力 / 本层 Boss / 标题 / 标记按钮）」。
	# 出图：`map.tscn -- --screenshot --relicmany --shotwait 0.8`
	if "--relicmany" in OS.get_cmdline_user_args():
		RunState.relics = [6001, 6002, 6004, 6005, 6006, 6007, 6008, 6009, 6010,
				6021, 6012, 6013, 6014, 6015, 6016, 6017, 6018, 6019, 6020]
		RunState.relic_choice = []
	# -- --relicrework：R577b 四张返工图标实机验收（箱子画鸭 / 白蛋 / 手持钢印 / 老虎机 7）。
	# 出图：`map.tscn -- --screenshot --relicrework --shotwait 0.8`
	if "--relicrework" in OS.get_cmdline_user_args():
		RunState.relics = [6013, 6018, 6036, 6045]
		RunState.relic_choice = []
	# -- --relictip：出图用 —— 把 `_mouse` 钉在第一个道具徽章上，让说明浮窗真的画出来
	#（核验「卡组按钮已让开、不压说明」）。出图：
	#  `map.tscn -- --screenshot --relics --relictip --shotwait 0.8`
	if "--relictip" in OS.get_cmdline_user_args():
		_relic_tip_pin = true
	# -- --keys：R543 出图 —— 演示三样信物徽章（难度 11 + 三样齐）。
	#  出图：`map.tscn -- --screenshot --keys --shotwait 0.8`
	if "--keys" in OS.get_cmdline_user_args():
		RunState.set_difficulty(11)
		RunState.key_relics = [RunState.SCREW_RELIC_ID, RunState.SEED_RELIC_ID,
				RunState.DAGGER_RELIC_ID]
	# -- --keysgray：R543 出图 —— 难度 11 + 一件信物都没持有 → 三个灰图标。
	#  出图：`map.tscn -- --screenshot --keysgray --shotwait 0.8`
	if "--keysgray" in OS.get_cmdline_user_args():
		RunState.set_difficulty(11)
		RunState.key_relics = []
	# -- --keytip：R553 出图 —— 把 _mouse 钉在第一个信物图标（未获得）上，让获取途径提示画出来。
	#  出图：`map.tscn -- --screenshot --keysgray --keytip --shotwait 0.8`
	if "--keytip" in OS.get_cmdline_user_args():
		_key_tip_pin = true
	# -- --whistle：演示鹰哨（R145 起 = 全图迷雾散尽，每格内容都可见）
	if "--whistle" in OS.get_cmdline_user_args():
		RunState.relics = [6001, 6005, 6026]
		RunState.relic_choice = []
	# -- --r311map：演示「水晶骰子 6040」—— 除起点 / 大宝箱 / 右上角商店 / 篝火外，
	# 整张图都是「?」。出图：`map.tscn -- --screenshot --r311map`。
	# ⚠️ 用同种子重新生成、并把**骰子重摇流**传进去（R312），而不是就地翻标志 ——
	#    这样截到的就是「持有道具后新开一层」的真实形态（内容也按 ? 重摇过）。
	if "--r311map" in OS.get_cmdline_user_args():
		RunState.relics = [6040]
		RunState.relic_choice = []
		var dice_rng := RandomNumberGenerator.new()
		dice_rng.seed = RunState.run_seed
		RunState.map_cells = RogueMap.generate(dice_rng, RunState.current_layer,
				RunState.dice_map_rng())
		# ⚠️ 出图要点：**整张图都算「见过」**。否则雾本来就把未探索的格子盖成云朵 + ?，
		#    看不出「骰子把房型换成了 ?」这件事 —— 只有已见过的格子才会暴露差别：
		#    正常是「战 / 息 / 事」，带骰子之后必须也读成「?」（固定房间照样写明）。
		RunState.seen_ids = []
		for i in RunState.map_cells.size():
			RunState.seen_ids.append(i)
		RunState.reveal_known()
	# -- --reshop：演示「离开商店后还能再进」的地图形态（R390）——
	# 当前格改成已揭晓的商店 + 存一份货架 + 打开重进窗口，
	# 出图应看到青色呼吸框与「可再进店」小字。出图：`map.tscn -- --screenshot --reshop`
	if "--reshop" in OS.get_cmdline_user_args():
		for _rc: Dictionary in RunState.map_cells:
			if int(_rc["id"]) == RunState.current_node_id:
				_rc["type"] = "shop"
				_rc["hidden"] = false
				_rc["revealed"] = true
				break
		RunState.store_shop_state(RunState.current_node_id,
				{"row1": [[8001, 0]], "row2": [], "row3": []})
		RunState.shop_mark_revisit(RunState.current_node_id)
	# R825：`--screenshot --reshop --savecontext` 同时验收奖励与同店两个返回按钮。
	if "--savecontext" in OS.get_cmdline_user_args():
		RunState.pending_rewards = []
		RunState.queue_relic_reward(6005)
	# -- --midway：演示「走过一片区域」的状态（截图核验视野规则用）
	if "--midway" in OS.get_cmdline_user_args():
		_prep_midway_demo()
	# -- --deck：直接打开卡组查看面板
	# R214：顺手给前两张塞附魔 —— 出图核验「卡面费用正下方有标记」+ 浏览窗里附魔卡单列。
	if "--deck" in OS.get_cmdline_user_args():
		RunState.ensure_deck_mods()
		var dm_ids := ["costdown", "save"]
		for dm_i in mini(dm_ids.size(), RunState.deck_ids.size()):
			RunState.deck_mods[dm_i] = RunState.enchant_mod(str(dm_ids[dm_i]))
		_deck_auto_open = true
	# -- --marks：演示玩家标记（R177：画图 / 旗子，截图核验用）
	if "--marks" in OS.get_cmdline_user_args():
		_prep_marks_demo()
	# 起点事件 / 待办卡组操作：先走它们，别停在地图上。
	# R310：起点那「三件起始道具」不再用面板三选一（relic_pick），改由**卷卷**
	# 这位豚鼠吟游诗人开场对话（curtain.tscn）—— 三个选项就是这三件道具的名字。
	# ⚠️ **截图核验模式要跳过**：否则刚开的一局带着「起点事件」，
	# 会立刻把场景切走 → 截图截到的是别的界面（甚至什么都截不到）。
	if "--screenshot" not in OS.get_cmdline_user_args():
		# R398（用户口径「三层初始点不应该有选择道具的事件，删掉」）：
		# **第三层一律不跳卷卷**。R372 只是让 `advance_layer` 不摇候选，可
		# `curtain_scene` 有个「候选为空就自己摇一组」的自愈（旧档 / 别处填过时会给它东西），
		# 一旦走进那条路，三层照样会弹「卷卷开场 + 三选一」。这里按**层**直接堵死。
		if RunState.run_active and not RunState.relic_choice.is_empty() \
				and RunState.current_layer != GameLayers.LAYER_THREE:
			SceneFx.goto("res://scenes/curtain.tscn", true)
			return
		var pick_scene := RunState.waiting_pick_scene()   # R216：唯一判据口
		if pick_scene != "":
			SceneFx.goto(pick_scene, true)
			return
	# 续档检查点：已确定停留在地图（没有转去道具 / 卡组场景）→ 存一份本地存档。
	# ⚠️ 只在真实游玩时存：截图（_shot）/ headless（测试探针）都不写。
	if RunState.run_active and not _shot and DisplayServer.get_name() != "headless":
		RunSave.save_run()
		# R241：同一时刻把「记录详情快照」同步进 pending —— 关掉游戏留下的「中断」记录
		# 也带着当时的卡组 / 道具 / 血量。
		RunRecord.update_pending()
	# R179：带着 boss_pending 回到地图（刚打完最后一格里的战斗 / 事件）→ 也给同样长的缓冲，
	# 别一进地图就糊上「入夜」黑屏。
	if RunState.run_active and RunState.boss_pending:
		_boss_hold = BOSS_HOLD_AFTER_ENTER
	# R305：卡片商人的「以卡易物」在 deck_edit 场景里把奖励入队（那里没有奖励面板）→
	# 回到地图补弹一次，玩家才看得到那组三选一。截图 / headless 不弹（挡住出图）。
	if RunState.reward_popup_pending and not _shot \
			and DisplayServer.get_name() != "headless":
		RunState.reward_popup_pending = false
		_open_reward_panel()
	# R148：上栏原来挂着「回到标题 / 战斗记录 / 查看卡组」三个 chip —— 全部收进
	# Esc 菜单（点齿轮或按 Esc 打开），上栏只留**一个齿轮**。
	_menu_btn = Button.new()
	_menu_btn.position = Vector2(size.x - 64, 12)
	_menu_btn.size = Vector2(40, 30)
	_menu_btn.pressed.connect(_open_menu)
	_menu_btn.draw.connect(_draw_menu_gear)
	UiTheme.apply_chip(_menu_btn, true)
	add_child(_menu_btn)
	# R155：右上「卡组」按钮；R407 挪到**右上角最右端**（道具那一行的第一格）——
	# 旧位置贴在巧克力面板左边（y≈54），正好压住悬停道具时从 46 起展开的描述浮窗。
	_deck_btn = Button.new()
	_deck_btn.text = GameI18n.ui("map", "MAP_FULL_DECK_BUTTON", "完整卡组")
	var dbr := _deck_btn_rect()
	_deck_btn.position = dbr.position
	_deck_btn.size = dbr.size
	_deck_btn.tooltip_text = ""
	_deck_btn.pressed.connect(_toggle_deck)
	_deck_btn.pressed.connect(func(): sfx.play("click"))
	UiTheme.apply_chip(_deck_btn, true)
	add_child(_deck_btn)
	# R554b：右上那排（巧克力 / 完整卡组 / 齿轮）统一「收拢」在舞台右缘（不再贴屏幕右缘），
	# 宽屏下随舞台居中、左右对称。size_changed 回调保留但已变成 no-op（重摆到固定位置）。
	var _wr: WeakRef = weakref(self)
	get_viewport().size_changed.connect(func() -> void:
		var s = _wr.get_ref()
		if s != null:
			s._relayout_topright())
	_menu = UiMenu.attach(self, _menu_items, {
		"back": GameI18n.ui("map", "MAP_MENU_BACK", "返回地图"),
		"sub": GameI18n.ui("map", "MAP_MENU_SUBTITLE", "冒险地图"),
	})
	# R825：两个入口收进顶栏天然空档，不压首领条、标记工具、信物或地图格。
	# R1063（店长：返回奖励按钮和左边贴太紧、橙色版在左边字不明显）：
	# 原来钉在 (300,10) —— 右沿离「冒险地图」标题只剩 9px，又跟左侧任何东西都不对齐。
	# 改到**左上信息列**：(14,12) 与下方「本层首领」徽章同一条 14px 左边距、同向竖排；
	# 样式不再用橙皮纸 `apply_return_button`，改与右上「完整卡组 / 设置」同款的实心深底 chip，
	# 浅字深底在地图左侧浅色水彩上反而更清楚。
	_reward_panel = RewardPanel.attach(self, Vector2(14, 12))
	if _reward_panel._btn != null:
		UiTheme.apply_chip(_reward_panel._btn, true)
		_reward_panel._btn.size = Vector2(190, 42)
		_reward_panel._btn.custom_minimum_size = Vector2(190, 42)
	_reward_panel.on_closed = _on_map_reward_closed
	# R825：商店返回不再只靠「点脚下那格」；读档回来也有明确按钮，货架仍读 shop_states。
	_shop_return_btn = Button.new()
	_shop_return_btn.position = Vector2(size.x - 462, 10)
	_shop_return_btn.size = Vector2(154, 46)
	_shop_return_btn.custom_minimum_size = Vector2(154, 46)
	_shop_return_btn.text = GameI18n.ui("map", "MAP_RETURN_TO_SHOP", "返回同一间商店")
	_shop_return_btn.tooltip_text = ""
	_shop_return_btn.pressed.connect(_return_to_shop)
	UiTheme.apply_return_button(_shop_return_btn)
	add_child(_shop_return_btn)
	_refresh_shop_return_btn()
	# R442：暗动力（6054）的代价 —— 卡牌奖励必须当场领掉，**不许**靠「关窗 → 上地图 →
	# 待领入口」把它推迟。只要还有待领的卡牌奖励，进地图就把它顶出来。
	# 判据只有 `RunState.must_take_card_reward()` 一个口（本局已收尾时它自己放行）。
	if RunState.must_take_card_reward():
		_reward_panel.open()
	# R545：地图右上「完整卡组」改成全屏浏览窗（复用战斗弃牌区的 PickOverlay view_only）。
	# 作为最晚挂上的子节点（盖住按钮栏 / 菜单 / 奖励面板，展开时吃掉全部点击）。
	_deck_pick = PickOverlay.new()
	_deck_pick.cancelled.connect(_on_deck_pick_cancelled)
	add_child(_deck_pick)
	if _deck_auto_open:
		# R545：延迟一帧再开 —— _ready 期间锚点还没结算，立刻 open 会把窗口尺寸写成 0。
		_open_deck_view.call_deferred()
	# 道具「鸭之低语」（6010）：玩家失去选择权 → 系统随机挑路并自动前进。
	# ⚠️ R194：这里只负责**接手**（`_start_whisper` 挑出第一间），真正一步步往下走
	#    由 `_process` → `_tick_whisper` 持续驱动 —— 原来只在 `_ready` 挑一次、
	#    抽中「走过的房间」时不会换场景、也就再没人挑路 → 当场卡死（用户上报）。
	if RunState.run_active and RunState.has_relic(RunState.WHISPER_RELIC_ID):
		_start_whisper()
	# -- --bossalert：演示「入夜了」提示（只显示不切场景，截图核验用）
	if "--bossalert" in OS.get_cmdline_user_args():
		_boss_alert = true
	# -- --enteranim：演示进场过场（截图核验用；停在过场末尾不真的进入）
	if "--enteranim" in OS.get_cmdline_user_args():
		_anim_hold = true
		for c: Dictionary in RunState.available_nodes():
			if not _visited(c) and str(c["type"]) != "start":
				_anim_cell = c
				_anim_t = 0.0
				break
	# -- --slidepin：演示沿桥滑动（R151 P1-10，钉在中段出图核验；停在过场前不真的进入）
	if "--slidepin" in OS.get_cmdline_user_args():
		_anim_hold = true
		_slide_pin = true
		for c2: Dictionary in RunState.available_nodes():
			if not _visited(c2) and str(c2["type"]) != "start":
				_anim_cell = c2
				_anim_t = 0.0
				_slide_from = _cell_center(_cur_cell()) if not _cur_cell().is_empty() 						else _cell_center(c2)
				_slide_to = _cell_center(c2)
				break
	# -- --toastdemo：演示通用 Toast（R151 P2-17；0.6s 截图时 toast 仍可见）
	if "--toastdemo" in OS.get_cmdline_user_args():
		# ⚠️ _ready 期间 root 正忙（Parent busy），toast 的懒实例挂不上去 → 延迟一帧
		(func(): UiToast.toast("回放开始")).call_deferred()
	# ---- R447 出图开关（只影响截图，不进正式流程）----
	#   --flintdemo：伪造「走了几格、刚拿到燧石」→ 直接进选格模式
	#   --notedemo ：伪造「笔记刚把一格改成大宝箱」→ 看那圈金光
	if "--flintdemo" in OS.get_cmdline_user_args():
		RunState.pending_relic = RunState.FLINT_RELIC_ID
		_fake_walked()
	if "--notedemo" in OS.get_cmdline_user_args():
		_fake_walked()
		RunState.note_reveal_bigchest()
	# ---- R447 冒险家的遗物（两件都作用在地图上）----
	# 冒险笔记：改完那格的金光由地图来「展示」—— 倒计时**进地图才开始**，
	# 所以「事件页点了按钮 → 回地图」这条路上玩家一定看得见。
	_flash_id = RunState.map_flash_id
	_flash_t = FLASH_SECS if _flash_id >= 0 else 0.0
	# 燧石：`gain_relic` 只置了 `pending_relic`（它要玩家自己挑格子）→ 一进地图就收尾。
	if RunState.pending_relic == RunState.FLINT_RELIC_ID:
		_start_flint_pick()
		# 出图用：截图探针没有鼠标移动，手动钉一个悬停格，才看得到亮橙呼吸框
		if "--flintdemo" in OS.get_cmdline_user_args() and not _flint_ids.is_empty():
			_hover_id = int(_flint_ids[_flint_ids.size() / 2])
	# R555 飞行器：事件页选了「使用飞行器」→ pending_fly 置位 → 一进地图就进选格模式。
	if RunState.pending_fly:
		_start_fly_pick()
	# 命令行 -- --screenshot：自动截图退出
	#（`-- --enteranim --shotwait 1.0` 可以指定延迟，用来截过场的不同时刻）
	if "--screenshot" in OS.get_cmdline_user_args():
		var wait := 0.6
		var args := OS.get_cmdline_user_args()
		var si := args.find("--shotwait")
		if si >= 0 and si + 1 < args.size():
			wait = maxf(0.05, float(args[si + 1]))
		var t := Timer.new()
		t.wait_time = wait
		t.one_shot = true
		t.process_mode = Node.PROCESS_MODE_ALWAYS   # R744：教程会暂停整棵树

		t.timeout.connect(func():
			var img := get_viewport().get_texture().get_image()
			img.save_png(ProjectSettings.globalize_path("res://screenshot.png"))
			get_tree().quit())
		add_child(t)
		t.start()
	# R945（用户报「新手教程加载特别慢、打开直接黑屏」）：
	# 病根不在教程弹层，在**进战斗那一跳**。`battle_scene.gd` 有 21003 行，冷编译实测
	# 1322ms；而全工程没有任何一处在进战斗前预热 `battle.tscn` —— `SceneFx` 擦出只用掉
	# 220ms，撞上 `WARM_WAIT_MS` 的等待上限后只能退回 `change_scene_to_file` 同步加载
	# （该上限 R945 已由 900 提到 1600），于是那 1.3s 全砸在主线程上：
	# 玩家看到的是「点进战斗 → 长时间全黑 → 画面突然蹦出来」。
	# 初次体验的第一场战斗正好就是教程战，所以体感「一打开教程就黑屏」。
	# 地图页是战斗的**直接前站**，玩家要在地图上点格子才进得去，这段缓冲足够后台读完
	# （实测后台读 1334ms，主线程取成品 0.01ms、实例化 2.81ms，见 tools/_probe_warm_proof.gd）。
	# R956：场景预热还要带上 `_ready()` 会同步读取的首屏贴图。源 PNG 合计约 3.4MB，
	# 玩家看地图 / 教程时由两条后台线程读；否则 battle.tscn 虽读好了，进战斗仍会卡在贴图解码。
	SceneWarm.warm_all([
		"res://scenes/battle.tscn",
		UiAssets.battle_bg_path("", RunState.current_layer),
		UiAssets.path_for("adventure_shared/battlefield_%d" % clampi(RunState.current_layer, 1, 3)),
		"res://assets/ui/adventure_shared/button_forest.png",
		"res://assets/ui/card_back.png",
		"res://assets/ui/grid_frame.png",
		"res://assets/fx/fx_meteor.png",
		"res://assets/fx/fx_beam.png",
		"res://assets/fx/fx_shine.png",
		"res://assets/fx/fx_knife.png",
		"res://assets/fx/fx_glow.png",
		"res://assets/fx/fx_laser.png",
		"res://assets/fx/fx_hit_burst.png",
		"res://assets/fx/fx_breath_cone.png",
		"res://assets/fx/fx_breath_impact.png",
		"res://assets/fx/fx_flame.png",
		"res://assets/fx/fx_ember.png",
		"res://assets/fx/fx_shield.png",
		"res://assets/fx/fx_arc.png",
		"res://assets/fx/fx_shockwave.png",
		"res://assets/fx/fx_arc_elec.png",
		"res://assets/fx/fx_lone_column.png",
		"res://assets/fx/fx_lone_maw.png",
		"res://assets/fx/fx_lone_ring.png",
		"res://assets/ui/discard_icon.png",
		"res://assets/ui/void_icon.png",
		"res://assets/ui/icon_cost.png",
		"res://assets/ui/icon_power.png",
		"res://assets/ui/icon_range.png",
		"res://assets/ui/icon_health.png",
		"res://assets/ui/icon_speed.png",
	])
	# R744：新手教程（绑「初次体验」，不绑关卡）——延迟一帧，等舞台与地图都排好版，
	# 否则高亮框会按还没定位的坐标算。
	_tutorial_maybe.call_deferred()


func _tutorial_maybe() -> void:
	## 走格子 + 巧克力两条一起排：第一次进地图的新档会连着看两段，老档一条都不弹。
	## 出图（--screenshot）不弹 —— 截图里不该飘着对话框；
	## 只有 `-- --tutdemo` 才允许在出图模式里弹（验收排版用）。
	if _shot and not ("--tutdemo" in OS.get_cmdline_user_args()):
		return
	# 验收用：`-- --tutpage N` 直接停在第 N 页（配合 --shotwait 截那一页的排版）
	var args := OS.get_cmdline_user_args()
	var pi := args.find("--tutpage")
	if pi >= 0 and pi + 1 < args.size():
		var pg := TutorialScript.pages(TutorialScript.ID_MAP_WALK)
		var i0 := clampi(int(str(args[pi + 1])) - 1, 0, pg.size() - 1)
		TutorialOverlay.play(self, pg.slice(i0), Callable())
		return
	TutorialDirector.play_chain(self, [TutorialScript.ID_MAP_WALK, TutorialScript.ID_MAP_CHOCO])


func tutorial_cue_rects(cue: String) -> Array:
	## 语义名 → **屏幕坐标**矩形（教程弹层是 CanvasLayer，坐标 = 屏幕坐标）。
	## 地图形状每局都不一样，所以这里一律**现算**：当前格来自 `RunState.current_node_id`，
	## 可走的格子来自 `_is_available()`（与点击同一个判据），不写死任何坐标。
	var out: Array = []
	var off := position
	match cue:
		"map_player":
			var cur := _cur_cell()
			if not cur.is_empty():
				out.append(_tut_screen(_cell_rect(cur).grow(2.0), off))
		"map_reachable":
			for cell: Dictionary in RunState.map_cells:
				if out.size() >= 8:
					break
				if _is_available(cell) and not _visited(cell):
					out.append(_tut_screen(_cell_rect(cell), off))
		"map_choco":
			out.append(_tut_screen(_choco_panel_rect().grow(4.0), off))
	return out


static func _tut_screen(r: Rect2, off: Vector2) -> Rect2:
	return Rect2(r.position + off, r.size)


func _rng() -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.randomize()
	return r


func _prep_midway_demo() -> void:
	## 演示：把玩家挪到中路，并标记一条走过的路线 —— 用于核验 R145 的三条规则：
	## 「走过的格子边变暖白」「走过的房间 + 下一步看得见内容」「其余盖迷雾」。
	var cells := RunState.map_cells
	if cells.size() != RogueMap.CELLS:
		return
	RunState.cleared_ids = []
	RunState.seen_ids = []
	# 沿起点一路向上走 3 格（找有路的邻居）
	var cur := int(RogueMap.start_cell(cells)["id"])
	RunState.cleared_ids.append(cur)
	RunState.reveal_known()   # R207：把「站在起点时已经看过的那一圈」记进记忆 ——
	                          #      走开之后它们**不该**重新被雾盖回去（本演示要核验这条）
	for step in 3:
		var nxt := -1
		var fallback := -1      # 没有向上的门时的兜底（起点可能只有左右两个门）
		for nid in RogueMap.neighbor_ids(cells[cur]):
			var c: Dictionary = cells[int(nid)]
			if RunState.cleared_ids.has(int(nid)):
				continue
			if fallback < 0:
				fallback = int(nid)
			if int(c["row"]) < int(cells[cur]["row"]):
				nxt = int(nid)
				break
		if nxt < 0:
			nxt = fallback
		if nxt < 0:
			break
		RunState.cleared_ids.append(nxt)
		cur = nxt
	RunState.current_node_id = cur
	RunState.chocolate = RogueMap.MAX_STEPS - (RunState.cleared_ids.size() - 1)


## 顶部按钮样式统一走 `UiTheme.apply_chip(b, true)`（地图页底色是暗的 → 实心档）。


# ------------------------------------------------------------ 坐标

func _cell_rect(cell: Dictionary) -> Rect2:
	var col := int(cell["col"])
	var row := int(cell["row"])
	return Rect2(MAP_X0 + col * CELL, MAP_Y0 + row * CELL, CELL, CELL)


func _cell_center(cell: Dictionary) -> Vector2:
	var r := _cell_rect(cell)
	return r.position + r.size * 0.5


func _cell_at(pos: Vector2) -> Dictionary:
	var col := int((pos.x - MAP_X0) / CELL)
	var row := int((pos.y - MAP_Y0) / CELL)
	if not RogueMap.in_bounds(col, row):
		return {}
	var cell: Dictionary = RunState.map_cells[RogueMap.idx(col, row)]
	# R356：第三层直道之外是「不存在的地面」→ 悬停 / 点击一律落空。
	if RogueMap.is_void(cell):
		return {}
	return cell


func _is_available(cell: Dictionary) -> bool:
	## R322（用户口径）：能去的范围 = **走过的连通区 + 它们的相邻格**，不只是当前房的相邻格。
	## 判据唯一口 `RunState.can_reach()`（点击 / 高亮 / 悬停全读它）。
	## R390：可重进的商店格**也算可用** —— 它就踩在脚下，而 `can_reach` 对
	## 「当前所在格」一律返回 false，不补这一条就永远点不动自己站的店。
	if RunState.shop_revisit_ok(int(cell["id"])):
		return true
	# R958：火堆同理 ——「温暖」修饰下删卡要跳场景，回来得靠这个窗口才点得动脚下这格。
	if RunState.rest_revisit_ok(int(cell["id"])):
		return true
	return RunState.can_reach(int(cell["id"]))


func _is_adjacent(cell: Dictionary) -> bool:
	## 是不是「下一步就能进」的相邻房（有门）。只用于**区分高亮档位**：
	## 相邻 = 绿脉动框（原样）；隔着一间走过的空房 = 淡青细框。
	return RunState.can_move_to(int(cell["id"]))


func _visited(cell: Dictionary) -> bool:
	return RunState.cleared_ids.has(int(cell["id"]))


func _is_current(cell: Dictionary) -> bool:
	return int(cell["id"]) == RunState.current_node_id


# ------------------------------------------------------------ 输入

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and not (_relics_visible or _records_visible or _deck_visible) and _anim_cell.is_empty():
		var strip := Rect2(size.x - 232, RELIC_BADGE_Y, 216, size.y - RELIC_BADGE_Y - 34)
		if strip.has_point(event.position) and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_relic_scroll_row += 1 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1
			_relic_slot_list()
			queue_redraw()
			accept_event()
			return
	# 进场过场播放中：屏蔽一切输入（这 1.5 秒地图不接受操作，免得点穿）
	if not _anim_cell.is_empty():
		return
	# ---- R177：标记模式按钮 —— **任何状态都可点**（含「关」态激活）----
	# ⚠️ R184 修：按钮命中原来只判在 `_handle_mark_input` 里，而那个函数仅在
	# `_mark_mode >= 0` 之后才走 → 关态（-1）点按钮掉进下面的普通地图分支，
	# 该坐标又不在任何格子上 → 直接 return，**标记功能永远开不了口**。
	# 按钮必须判在模式分支**之前**；回放只读，按钮同样不响应。
	if event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT:
		var mbi := _mark_btn_at(event.position)
		if mbi >= 0:
			# 再点一次当前模式的按钮 = 收起（回到纯地图模式）
			_mark_set_mode(-1 if _mark_mode == mbi else mbi)
			return
	# ---- R177：标记模式激活时，这一块输入全归标记所有 ----
	# 不 hover 房间、点击也不进房间（否则画一笔就进战斗了）。再点一次当前模式
	# 的按钮 = 收起，行为与旧版完全一致。
	if _mark_mode >= 0:
		_handle_mark_input(event)
		return
	if event is InputEventMouseMotion:
		_mouse = event.position
		# R405：面板开着时，按住拖动 = 滚动（触屏没有滚轮，旧版只能看最上面一截）。
		# ⚠️ 道具是**像素**、记录是**行**，各按自己的行高折算（完整卡组改走 PickOverlay，
		#    它自己处理滚轮 / 拖动，不在这里算）。
		if _relics_visible or _records_visible:
			var d := UiDrag.scroll_delta(event, 34.0)
			if d != 0.0:
				if _relics_visible:
					_relic_scroll = maxf(0.0, _relic_scroll + d)
				else:
					_records_scroll = maxf(0.0, _records_scroll + d / 24.0)
				_panel_dragged = true
				queue_redraw()   # R747：真的滚动了才重绘（R746 只加了注释，判据没挪进来）
			return
		var c := _cell_at(event.position)
		var nid := int(c.get("id", -1))
		if nid != _hover_id:
			_hover_id = nid
			queue_redraw()
	elif event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT:
		# R405：面板开着时**按下不算数**，等于抬起时再判 —— 否则触屏一滑就关面板。
		if _relics_visible or _records_visible:
			_panel_dragged = false
			return
		# R470：没有「+N」了 —— 点任意一枚徽章就地打开道具一览（完整列表 + 详情）。
		for _ri in RunState.relics.size():
			if _relic_rect(_ri).has_point(event.position):
				_relics_visible = true
				_relic_scroll = 0.0
				queue_redraw()
				return
		_drag_press_pos = event.position
		_press_active = true
		_dragging = false
	elif event is InputEventMouseButton and not event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT:
		if _panel_dragged:
			# 拖动收尾 —— 这一下不是点击，面板保持打开（R405）
			_panel_dragged = false
			return
		if _relics_visible:
			_relics_visible = false
			queue_redraw()
			return
		if _records_visible:
			_records_visible = false
			queue_redraw()
			return
		_press_active = false
		if _dragging:
			_dragging = false
			return
		# R555 飞行器：选格模式下这一下点击归飞行器所有（传送 + 进房）
		if _fly_pick:
			_fly_click(event.position)
			return
		# R447 燧石：选格模式下这一下点击归道具所有（不进门、不消耗巧克力）
		if _flint_pick:
			_flint_click(event.position)
			return
		var cell := _cell_at(event.position)
		if cell.is_empty() or not _is_available(cell):
			return
		if _whisper_auto:
			return   # 鸭之低语：前路由命运决定，玩家点不动
		sfx.play("click")
		_enter_node(cell)


var _slide_from := Vector2.ZERO   # R151 P1-10：沿桥滑动起点（进入前的当前房间中心）
var _slide_to := Vector2.ZERO     # R151 P1-10：沿桥滑动终点（目标房间中心）
var _slide_pin := false           # --slidepin：把滑动钉在中段（出图核验）


func _cur_cell() -> Dictionary:
	## 当前房间的格子字典（拿不到就回退成空 —— 滑动退化为原地）。
	for c: Dictionary in RunState.map_cells:
		if int(c["id"]) == RunState.current_node_id:
			return c
	return {}


func _enter_node(cell: Dictionary, animate := true) -> void:
	## 走进一个房间。
	## * **没去过的**房间 → 先播一段进场过场（`animate = false` 可跳过，回放用）；
	## * 回到**走过的**房间 → 不播过场，直接走原逻辑（什么都不会发生）。
	if cell.is_empty() or not _anim_cell.is_empty():
		return
	# R322（用户口径）：点的可能是「隔着几间走过的空房」的那一格 ——
	# 先把中间那段**静默走掉**（走过的房间：零消耗、不结算、不播过场），
	# 最后一步再按正常流程进房。不这么做，`advance()` 会因「不直接相邻」直接拒绝。
	var tid := int(cell["id"])
	if RunState.current_node_id >= 0 and not RunState.can_move_to(tid):
		var mid := RunState.path_to(tid)
		for i in maxi(0, mid.size() - 1):
			RunState.advance(int(mid[i]))
	if animate and not _visited(cell) and RunState.can_move_to(int(cell["id"])):
		_anim_cell = cell
		_anim_t = 0.0
		# R151 P1-10：过场前先把「当前房间」金标沿桥滑到目标房间（300ms，路径感）
		_slide_from = _cell_center(_cur_cell()) if not _cur_cell().is_empty() 				else _cell_center(cell)
		_slide_to = _cell_center(cell)
		queue_redraw()
		return
	_commit_enter(cell)


func _commit_enter(cell: Dictionary) -> void:
	## 真正的「进入」：结算 + 按房间类型分流。**只能由过场结束（或回放）调用。**
	var id := int(cell["id"])
	# R390（用户口径）：**商店在离开后的下一次移动之前可以重进**，货架原样。
	# ⚠️ 必须判在 `advance()` 之前：重进时玩家就站在这格上，`advance()` 会因为
	#    「这一格没换」直接返回 ok=false，走不到下面任何一行。
	# 窗口的开关全在 RunState —— 一旦真的走去了别的格子，`advance()` 会把
	# `shop_revisit_id` 清掉，这里自然就不成立了（用户口径的「下一次移动之前」）。
	if (RogueMap.display_type(cell) == "shop"
			and RunState.shop_revisit_ok(id) and RunState.run_active):
		RunState.pending_node = cell
		SceneFx.goto("res://scenes/shop.tscn")
		return
	# R958：火堆「原地重进」，与商店同一套形状。删完卡回到地图时这一格还欠一份选择，
	# 而 `can_reach()` 对当前所在格恒为 false —— 没有这个分支，R781 的第二份永远用不掉。
	# 进一次就关窗；若这一支又跳去删卡，事件页会按剩余额度重新开。
	if (RogueMap.display_type(cell) == "rest"
			and RunState.rest_revisit_ok(id) and RunState.run_active):
		RunState.close_rest_open()
		RunState.pending_node = cell
		SceneFx.goto("res://scenes/event.tscn")
		return
	var res := RunState.advance(id)
	if not bool(res.get("ok", false)):
		return
	# R695：走**没探索过的**格子 = 上一格忘拿的奖励到期（`advance()` 里清的）。
	# 这里只负责说一声 —— 不作声地吞掉玩家的奖励是最容易招骂的做法。
	var lost := int(res.get("forfeited", 0))
	if lost > 0:
		_set_note(GameI18n.ui("map", "MAP_REWARD_FORFEIT",
				"离开上一格：%d 件没领的奖励已作废（要拿就得在进新格子之前回去）") % lost)
	# R356：第三层的**起点是补给点** —— 站在那里就回满生命（终局段唯一的回血口：
	# R224 起「到新的一层以外一律不回血」，而这一层只有 5 格、没有战斗后回血）。
	# ⚠️ 放在 `is_new` 判定**之前**：走回起点（走过的房间）同样能补给，
	#    这样「打不过就退回去补满再上」是这张图的合法节奏。
	if str(cell.get("type", "")) == "start" \
			and int(cell.get("layer", 0)) == GameLayers.LAYER_THREE:
		var gained := RunState.heal(RunState.max_hp - RunState.hp)
		if gained > 0:
			_set_note(GameI18n.ui("map", "MAP_START_HEAL", "起点补给：回复 %d 点生命（%d/%d）") % [gained, RunState.hp, RunState.max_hp])
		else:
			_set_note(GameI18n.ui("map", "MAP_START_HEAL_FULL", "起点补给：生命已满（%d/%d）") % [RunState.hp, RunState.max_hp])
	if not bool(res.get("is_new", false)):
		# 原路返回：不扣巧克力、不结算 —— 给一句轻提示，免得玩家以为点击失效。
		# R357：第三层本来就不消耗步数，提示里不该再提「巧克力」这三个字。
		if RunState.current_layer == GameLayers.LAYER_THREE:
			_set_note(GameI18n.ui("map", "MAP_REVISIT_NOTE_LAYER_THREE", "这里是走过的房间，什么都不会发生"))
		else:
			_set_note(GameI18n.ui("map", "MAP_REVISIT_NOTE_DEFAULT", "这里是走过的房间，什么都不会发生（不消耗巧克力）"))
		return
	_dispatch_node(cell)


func _dispatch_node(cell: Dictionary) -> void:
	## 结算 + 按房间类型分流（正常进房 / 飞行器传送**共用**这一条）。
	## ⚠️ 进来时 `RunState.advance()`（或 `flyer_teleport`）已经标好了「已走过」，
	##    这里只管设置 pending_node 并跳场景 / 弹奖励。
	# R575：事件格子在生成时只是「事件格」，进房这一刻才决定具体事件
	# （按当下的巧克力过滤 + 一局只出一次）。正常进房 / 飞行器传送共用这一条。
	# ⚠️ 必须排在所有事件改写之前：delivery 覆盖也走这一份 cell。
	cell = RunState.resolve_event_kind(cell)
	# R200：持有货物 → 第二层第一个事件房替换成「委托完成」（一次性）。
	# ⚠️ 必须在 pending_node = cell **之前**改：Dictionary 是引用，后改会断开。
	var delivery_kind := RunState.delivery_override_kind()
	if delivery_kind != "" and str(cell.get("type", "")) == "event":
		cell = cell.duplicate()   # 别污染地图本体（map_cells 里那份）
		cell["event_kind"] = delivery_kind
	RunState.pending_node = cell
	var dtype := RogueMap.display_type(cell)
	match dtype:
		"battle", "elite", "boss":
			RunState.pending_level = RunState.next_level(cell)
			SceneFx.goto("res://scenes/battle.tscn")
		"rest", "event":
			# 事件房不再遭遇战斗：本层事件池已去掉「遭遇怪物」（见 GameLayers）。
			SceneFx.goto("res://scenes/event.tscn")
		"chest":
			# 普通宝箱：一次卡牌奖励 + 50 金币（R181）
			RunState.gain_gold(50)
			RunState.queue_card_reward("normal")
			_open_reward_panel()
		"bigchest":
			# 大宝箱：**1 个道具 + 一次卡牌奖励 + 80 金币**（R181）
			# R305：抽成 `RunState.grant_bigchest()` 唯一口 —— 卡片商人的「以卡易物」
			# 换的是**同一个**大宝箱，数值只在一处写。
			RunState.grant_bigchest()
			_open_reward_panel()
		"shop":
			# R181：神秘商店 —— 进入商店场景（3 行商品，金币消费）。
			SceneFx.goto("res://scenes/shop.tscn")


func _refresh_shop_return_btn() -> void:
	## R825：只有「脚下这间店仍可重进」才显示；一旦真正走去新格，advance 会关掉窗口。
	if _shop_return_btn != null:
		_shop_return_btn.visible = RunState.run_active \
				and RunState.shop_revisit_ok(RunState.current_node_id)


func _return_to_shop() -> void:
	## R825：回当前格对应的同一间店；不 advance、不扣巧克力、不作废待领奖励、不重摇货架。
	if not RunState.shop_revisit_ok(RunState.current_node_id):
		return
	var cell := _cur_cell()
	if cell.is_empty():
		return
	RunState.pending_node = cell
	SceneFx.goto("res://scenes/shop.tscn")


func _on_map_reward_closed() -> void:
	## R825：读档时被暂缓的 Boss 换层，在这批奖励处理完后交还给地图原路由。
	if RunState.run_active and RunState.boss_beaten and RunState.pending_reward_count() == 0 \
			and GameLayers.next_layer(RunState.current_layer) > 0:
		SceneFx.goto("res://scenes/map.tscn")


func _open_reward_panel() -> void:
	queue_redraw()
	if _reward_panel != null:
		_reward_panel.open()


func _set_note(text: String) -> void:
	_move_note = text
	_move_note_t = 2.4
	queue_redraw()


# ------------------------------------------------------------ Boss 触发

func _process(delta: float) -> void:
	_t += delta
	_refresh_shop_return_btn()
	# R407 出图：没有真鼠标时钉住悬停位置，否则浮窗永远不出现
	if _relic_tip_pin and not RunState.relics.is_empty():
		_mouse = _relic_rect(0).get_center()
		queue_redraw()
	if _key_tip_pin and RunState.third_layer_locked():
		_mouse = _key_relic_rect(0).get_center()
		queue_redraw()
	if _move_note_t > 0.0:
		_move_note_t = maxf(0.0, _move_note_t - delta)
	# R447 冒险笔记：金光亮够时间就自己熄掉（清掉状态位，回地图不再重播）
	if _flash_t > 0.0:
		_flash_t = maxf(0.0, _flash_t - delta)
		if _flash_t <= 0.0:
			_flash_id = -1
			RunState.map_flash_id = -1
	# 进场过场：走完才**真的进房间**（过场期间 RunState 一动不动）
	if _slide_pin:
		_anim_t = ENTER_SLIDE * 0.55   # R151 演示：把沿桥滑动钉在中段（出图核验）
	if not _anim_cell.is_empty():
		_anim_t += delta
		if _anim_t >= ANIM_DUR + ENTER_SLIDE and not _anim_hold:
			var entered := _anim_cell
			_anim_cell = {}
			# R179：过场刚结束 → 给一点缓冲再入夜（玩家先看清当前格落定）。
			_boss_hold = BOSS_HOLD_AFTER_ENTER
			_commit_enter(entered)
	elif _boss_hold > 0.0:
		_boss_hold = maxf(0.0, _boss_hold - delta)
	_map_pulse_redraw()   # R186/R956：PC 呼吸/脉冲动画 33ms 节流，不再每帧全量重绘
	# 巧克力耗尽 → 等当前房间的内容结算完（进过场走完 / 奖励弹窗关掉 / 战斗与事件回来）
	# 再开 Boss 战。R179：原来这里没排除「进场过场播放中」，于是最后一格的过场还在播时
	# 入夜暗罩就已经盖上来了（用户报）；现在过场期间（`_anim_cell` 非空）与缓冲期内都不触发。
	# ⚠️ 回放模式同样要触发（boss_pending 由 advance 确定性地置位），只是不等那 2 秒。
	# R236：再加一道 `chocolate <= 0` 兜底 —— 体力若被商店买回 > 0，即使 boss_pending
	# 因故残留也不该入夜（正常流程 add_chocolate 已清掉它，这里是双保险）。
	# R339：再加一道 `not boss_beaten` —— 本层 Boss 打过就**永远**不再入夜，
	# 不能只靠「巧克力见底」这一个条件（打完 Boss 剩 0 块，回地图再走一格就会满足它）。
	# R357：第三层不走进夜这条路（这一层的 Boss 战由 Boss 格触发）——
	# 判据直接读 `current_layer`，不靠「巧克力永远不会是 0」这种间接保证。
	if RunState.run_active and not RunState.boss_beaten \
			and RunState.current_layer != GameLayers.LAYER_THREE \
			and RunState.boss_pending and RunState.chocolate <= 0 \
			and not _boss_alert \
			and _boss_hold <= 0.0 and _anim_cell.is_empty() \
			and (_reward_panel == null or not _reward_panel.is_open()):
		_trigger_boss_alert()
	# 鸭之低语（R194）：本场景一空闲就继续走下一步 —— 过场中 / 奖励窗开着 / 已入夜
	# 都先按住（空闲判定见 `_tick_whisper`）。
	_tick_whisper(delta)


func _map_pulse_redraw() -> void:
	## R186/R956：PC 每 33ms、安卓每 90ms 才 queue_redraw。
	## 动画相位基于 _t（重绘时自动取当前相位），降采样不会改变播放速度。
	if _pulse_ms <= 0:
		# R956：PC 22→30fps；安卓沿用 R187 的 90ms，不增加移动端绘制负载。
		_pulse_ms = 90 if OS.get_name() == "Android" else 33
	var n := Time.get_ticks_msec()
	if n < _pulse_redraw_at:
		return
	_pulse_redraw_at = n + _pulse_ms
	queue_redraw()


func _trigger_boss_alert() -> void:
	_boss_alert = true
	sfx.play("click")
	queue_redraw()
	var t := Timer.new()
	t.wait_time = 2.2
	t.one_shot = true
	t.timeout.connect(_start_boss_battle)
	add_child(t)
	t.start()


func _start_boss_battle() -> void:
	RunState.boss_pending = false
	RunState.pending_level = RunState.boss_level()
	RunState.pending_node = {"type": "boss"}
	# R550（发布版解锁）：进入 Boss 战即算「见到 Boss」（打赢与否不算）——职业解锁判据。
	UnlockSystem.note_boss_seen(RunState.current_layer)
	# R586：故事 5「在第二层见到 boss」—— 进入 Boss 战那一刻记一次（打赢与否不算）。
	# 只改内存统计，不碰 run_rng；`boss_pending = false` + `_boss_alert` 天然幂等。
	if RunState.current_layer == GameLayers.LAYER_TWO:
		ProfileData.bump(ProfileData.K_BOSS_SEEN_TWO)
	SceneFx.goto("res://scenes/battle.tscn")


func _boss_label() -> String:
	if _boss_name == "":
		_boss_name = str(RunState.boss_level().get("name", ""))
	return _boss_name


# ------------------------------------------------------------ 绘制

func _draw() -> void:
	_draw_background()
	# ⚠️ 顺序不可换：格子底 → **通路（小桥）** → 图标。
	#    桥夹在中间，两端才会被房间图标盖住（可见部分正好是「两间房之间那一段」）。
	_draw_cell_tiles()
	_draw_cell_icons()
	_draw_fog()          # R145：内容看不见的格子盖迷雾（**桥不盖** —— 通路要可见）
	_draw_bridges() # Always above mist; only real doors are drawn.
	_draw_states()
	_draw_map_flash()    # R447 冒险笔记：把那格「刚变成大宝箱」写成会呼吸的金光
	_draw_flint_cells()  # R447 燧石：候选格的橙色呼吸框（选格模式）
	_draw_fly_cells()   # R555 飞行器：候选格的蓝色呼吸框（选格模式）
	_draw_marks()        # R177：玩家标记画在地图内容之上、HUD 之下
	_draw_hud()
	_draw_sidebar()
	_draw_cell_tip()      # R1062：悬停任意地图格 → 房间类型 +（可走时）巧克力 -1
	_draw_mark_buttons()   # R177：三个标记模式按钮（最上层，不被任何面板盖）
	_draw_relics()
	_draw_key_relics()      # R543：信物图标（难度 ≥11 或已持有信物时，持续显示在左侧）
	_draw_trap_slots()       # R663：陷阱栏（固定左下，只读）
	if _relics_visible:
		_draw_relic_panel()
	if _records_visible:
		_draw_records_panel()
	if _flint_pick:
		# 点错时的即时提示优先（`_set_note` 那 2.4 秒），过后回常驻提示条
		if _move_note_t > 0.0 and _move_note != "":
			_draw_move_note()
		else:
			_draw_flint_hint()
	elif _fly_pick:
		if _move_note_t > 0.0 and _move_note != "":
			_draw_move_note()
		else:
			_draw_fly_hint()
	else:
		_draw_move_note()
	if _boss_alert:
		_draw_boss_alert()
	if not _anim_cell.is_empty():
		_draw_enter_anim()          # 过场永远在最上层


func _draw_background() -> void:
	## 本层背景图铺满整屏（保持比例裁切）；缺图时回退成纵向渐变 —— 不空白也不报错。
	## R519：铺的是**整个窗口**（bleed），不是舞台 —— 宽屏下两侧才不会露底色。
	var bleed := UiTheme.bleed_rect(self)
	var lay := _bg_layer if _bg_layer > 0 else RunState.current_layer
	var tex := UiAssets.get_tex("adventure_shared/map_forest") if lay == 1 else UiAssets.map_bg(lay)
	if tex == null:
		tex = UiAssets.map_bg(lay)
	if tex != null:
		draw_texture_rect(tex, bleed, false)
		# 压一层很淡的暗罩：保证格子上的文字在任何背景上都读得清。
		draw_rect(bleed, Color(0.14, 0.18, 0.12, 0.06), true)
		return
	var top := Color("1c1f28")
	var bottom := Color("303443")
	var bands := 36
	for i in bands:
		var t := float(i) / float(bands - 1)
		draw_rect(Rect2(bleed.position.x, bleed.position.y + bleed.size.y * float(i) / bands,
				bleed.size.x, bleed.size.y / bands + 1.0), top.lerp(bottom, t), true)


func _draw_cell_tiles() -> void:
	for cell: Dictionary in RunState.map_cells:
		if not RogueMap.is_void(cell):
			MapVisual.draw_room(self, _cell_rect(cell), RunState.known_node(int(cell["id"])), _visited(cell))


func _draw_cell_icons() -> void:
	## 房间内容：**只用图标**（R129 起地图上不再写文字 —— 房间类型全靠图标区分）。
	## 图标缺图时才回退成格子中央的汉字（规范要求「缺图不空白也不报错」）。
	## R145：`known_node` 说不看得见的，**一个像素都不画**（迷雾下面不许漏内容）。
	for cell: Dictionary in RunState.map_cells:
		if RogueMap.is_void(cell):
			continue          # R356：直道之外没有地面
		var r := _cell_rect(cell)
		var done := _visited(cell)
		if not RunState.known_node(int(cell["id"])):
			continue
		var dtype := RogueMap.display_type(cell)
		var cx := r.position.x + r.size.x * 0.5
		var cy := r.position.y + r.size.y * 0.5
		var icon := UiAssets.node_icon(dtype)
		if icon != null:
			# 图标占格子约 62%：四周留出格子边框与「通路」的位置，不互相压。
			var ib := CELL * 0.62
			var box := Rect2(cx - ib * 0.5, cy - ib * 0.5, ib, ib)
			draw_texture_rect(icon, CardFace.fit_rect(icon.get_size(), box), false,
					Color(1, 1, 1, 0.55) if done else Color.WHITE)
		else:
			var mark := RogueMap.type_mark(dtype)
			var gs := 40
			draw_string(_font_bold, Vector2(cx - 30.0 + 1.5, cy + 15.0 + 1.5), mark,
					HORIZONTAL_ALIGNMENT_CENTER, 60, gs, Color(0, 0, 0, 0.55))
			draw_string(_font_bold, Vector2(cx - 30.0, cy + 15.0), mark,
					HORIZONTAL_ALIGNMENT_CENTER, 60, gs,
					Color(0.96, 0.93, 0.86) if not done else Color(0.82, 0.78, 0.66))


func _draw_fog() -> void:
	## R145 迷雾：**看不清里面是什么**的格子盖一层云雾。
	## ⚠️ 桥**不**在这里盖（它画在两格之间的墙上、不在格子里）→ 路线始终可见。
	## 判定口只有 `RunState.known_node()` 一个（战斗内地图总览读同一个）。
	for cell: Dictionary in RunState.map_cells:
		if RogueMap.is_void(cell):
			continue          # R356：直道之外没有地面 → 雾也无处可盖
		var id := int(cell["id"])
		if RunState.known_node(id):
			continue
		_draw_fog_cell(_cell_rect(cell), id)


func _fog_rand(id: int, i: int, salt: int) -> float:
	## 迷雾专用的**确定性伪随机**（0..1）：同一格、同一索引永远同一个值 ——
	## 所以雾的形状稳定（不会逐帧乱跳），而**相邻格的雾长得不一样**。
	## ⚠️ 不能用 `randf()`：那会让迷雾每帧换一个形状（看起来像在闪雪花）。
	var v := sin(float(id) * 12.9898 + float(i) * 78.233 + float(salt) * 37.719) * 43758.5453
	return v - floor(v)


func _draw_fog_cell(r: Rect2, _id: int) -> void:
	MapVisual.draw_fog(self, r)


func _bridge_kind(cell: Dictionary, nb: Dictionary) -> int:
	## 通路语义（本函数是判定口，绘制只是消费）—— 与战斗内地图总览同一口径。
	##   LIT    一端是当前房、另一端是它**真能走过去**的房 → 亮青（会呼吸）
	##   DONE   两端至少一端走过 → 暖白（已知的通道）
	##   UNSEEN 两端都没走过（只在鹰哨下出现）→ 灰蓝、更小
	var lit := (_is_current(cell) and _is_available(nb)) \
			or (_is_current(nb) and _is_available(cell))
	return MapBridge.kind_for(_visited(cell), _visited(nb), lit)


func _draw_bridges() -> void:
	## 通路（R130）：**两格之间的墙上盖一枚小桥图标** —— 左右连通用侧视图、
	## 上下连通用俯视图（见 `scripts/map_bridge.gd`）。
	## 画在格子底之上、图标之下（`_draw()` 里夹在 `_draw_cell_tiles` 与
	## `_draw_cell_icons` 之间）→ 桥的两端被图标盖住，可见部分正好是「两间房之间
	## 那一段」。
	## ⚠️ 旧版是在墙中点画一小段与「走过的格子边」**同色**的金线 → 不站在那格上、
	##    没有金色高亮时根本看不出连接；鹰哨全揭示时更糊（灰 0.50 半透明压在暗格子上）。
	## **R145 视野规则**：通路**全图可见**（路线看得见，玩家才规划得了去大宝箱的路），
	## 所以这里**不再按「走过没走过」过滤**。三档颜色仍然区分：
	##   亮青 = 当前房真能走过去的 / 暖白 = 至少一端走过 / 灰蓝最小 = 两端都还在雾里。
	var pulse := 0.5 + 0.5 * sin(_t * 4.0)
	var drawn := {}          # 去重：两格之间只盖一座桥（两个方向是同一处）
	for cell: Dictionary in RunState.map_cells:
		if RogueMap.is_void(cell):
			continue          # R356：直道之外没有地面，也就没有桥
		var ctr := _cell_center(cell)
		for nid in cell["doors"]:
			var nb: Dictionary = RunState.map_cells[int(nid)]
			var key := mini(int(cell["id"]), int(nid)) * RogueMap.CELLS \
					+ maxi(int(cell["id"]), int(nid))
			if drawn.has(key):
				continue
			drawn[key] = true
			var kind := _bridge_kind(cell, nb)
			MapBridge.draw_bridge(self, ctr, _cell_center(nb), kind, CELL,
					pulse if kind == MapBridge.LIT else 0.0)


func _draw_states() -> void:
	## 当前房间（金框 + 光晕）/ 可走房间（绿脉动框）/ 悬停（白框）。
	for cell: Dictionary in RunState.map_cells:
		if RogueMap.is_void(cell):
			continue          # R356：直道之外没有地面 → 不画金框 / 绿框 / 悬停
		var r := _cell_rect(cell)
		var id := int(cell["id"])
		if _is_current(cell):
			draw_rect(r.grow(3.0), UiTheme.ACCENT_LIT, false, 3.0)
			draw_rect(r.grow(8.0), Color(0.95, 0.76, 0.31, 0.28), false, 5.0)
			_draw_player_marker(r)   # R166：当前格叠角色头像，一眼看到「我在这」
			# R390：这间商店还能再进 → 青色呼吸框 + 一行小字。没有这层提示，
			# 「离开的店还能回去」在地图上和普通走过的格子长得一模一样，
			# 功能等于没做（玩家不知道能点）。
			if RunState.shop_revisit_ok(id):
				var pcs := 0.5 + 0.5 * sin(_t * 5.0)
				# ⚠️ 必须画在 grow(11) 上：当前格的金框 grow(3)+金晕 grow(8) 已经占满
				#    半径 10.5 的一圈，画在 5 上会被整条盖掉（实测完全看不见）。
				draw_rect(r.grow(11.0),
						Color(0.42, 0.86, 0.96, 0.46 + 0.40 * pcs), false, 3.0)
				draw_string(_font_bold, Vector2(r.position.x, r.end.y - 9.0),
						GameI18n.ui("map", "MAP_SHOP_REVISIT", "可再进店"), HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 11,
						Color(0.60, 0.92, 1.0))
		elif _is_adjacent(cell) and not _flint_pick and not _fly_pick:
			# 「下一步」：绿脉动框（原样，最醒目）
			var pulse := 0.5 + 0.5 * sin(_t * 4.0)
			draw_rect(r.grow(2.0),
					Color(0.45, 0.90, 0.50, 0.42 + 0.42 * pulse), false, 2.6)
		elif _is_available(cell) and not _flint_pick and not _fly_pick:
			# R322：隔着一间走过的空房也能去（或那格本身走过）→ **虚线**细框。
			# 用虚线不是随手选的：实线框是「下一步」（上面那档、会呼吸），
			# 虚线是「走得到但不是下一步」—— 形状上一眼可分，满图绿框也不会抢指向性。
			var rc := Color(0.45, 0.90, 0.50, 0.62)
			var g := r.grow(1.0)
			draw_dashed_line(g.position, Vector2(g.end.x, g.position.y), rc, 1.8, 7.0)
			draw_dashed_line(Vector2(g.end.x, g.position.y), g.end, rc, 1.8, 7.0)
			draw_dashed_line(g.end, Vector2(g.position.x, g.end.y), rc, 1.8, 7.0)
			draw_dashed_line(Vector2(g.position.x, g.end.y), g.position, rc, 1.8, 7.0)
		if _hover_id == id:
			if _is_available(cell):
				draw_rect(r.grow(5.0), Color(1, 1, 1, 0.75), false, 2.0)
			else:
				# R1062：非可走格也给一圈淡框 —— 悬停提示写着「这格是什么」时得看得出指哪格
				draw_rect(r.grow(5.0), Color(1, 1, 1, 0.34), false, 1.6)
		# 鸭之低语：命运替玩家选中的那间（紫色脉动圈）
		if _whisper_auto and not _whisper_next.is_empty() and id == int(_whisper_next["id"]):
			var p2 := 0.5 + 0.5 * sin(_t * 6.0)
			draw_rect(r.grow(4.0 + p2 * 3.0),
					Color(0.72, 0.38, 0.95, 0.55 + 0.40 * p2), false, 3.0)


func _fake_walked() -> void:
	## R447 出图辅助：把起点和它的邻居当作「走过的」，让两件道具都有东西可操作。
	if RunState.map_cells.is_empty():
		return
	var sc := RogueMap.start_cell(RunState.map_cells)
	var sid := int(sc["id"])
	RunState.cleared_ids = [sid]
	for nb in RogueMap.neighbor_ids(sc):
		RunState.cleared_ids.append(int(nb))
	RunState.current_node_id = sid


func _start_flint_pick() -> void:
	## R447 燧石（6057）：进入「选格模式」—— R448 起**全图任选一格**（走过的 / 没走过的都行）。
	## 没有候选（理论上只有空地图才会）→ 直接作废，别把玩家困在一张点不动的图上。
	_flint_ids = RunState.flint_candidates()
	# R448：候选从「走过的几格」放开成「整张图」之后，逐格画框会把地图糊成一片橙色，
	# 而雾又是白亮的、淡橙框几乎看不见（出图实测）。改成**反过来标禁区** ——
	# 点得着的默认不画，只把点不着的那几格（通常 5~8 格）用暗色细框点出来。
	_flint_blocked = []
	for _bc: Dictionary in RunState.map_cells:
		var _bid := int(_bc["id"])
		if RogueMap.is_void(_bc) or _flint_ids.has(_bid):
			continue
		_flint_blocked.append(_bid)
	if _flint_ids.is_empty():
		RunState.pending_relic = -1
		_flint_pick = false
		_set_note(GameI18n.ui("map", "MAP_FLINT_NO_CANDIDATES", "燧石没有用武之地：这张图上没有能点火的地方"))
		return
	_flint_pick = true
	queue_redraw()


func _flint_click(pos: Vector2) -> void:
	## R447 燧石：点候选格 → 变成篝火（走过的退回未探索）；点别处只给一句提示，不退出选格模式。
	var fc := _cell_at(pos)
	var fid := int(fc.get("id", -1))
	if fid < 0 or not _flint_ids.has(fid):
		_set_note(GameI18n.ui("map", "MAP_FLINT_INVALID_CELL", "这一格点不着（当前所站 / 起点 / 商店 / 已经是篝火 / 空地都不行）"))
		queue_redraw()
		return
	if not RunState.flint_rebuild_rest(fid):
		_set_note(GameI18n.ui("map", "MAP_FLINT_FAILED", "这一格点不着火"))
		queue_redraw()
		return
	sfx.play("click")
	_flint_pick = false
	_flint_ids = []
	_flint_blocked = []
	RunState.pending_relic = -1
	var c: Dictionary = RunState.map_cells[fid]
	_set_note(GameI18n.ui("map", "MAP_FLINT_SUCCESS", "篝火点起来了（第 %d 列第 %d 行）—— 走过去就能休息") % [int(c["col"]) + 1, int(c["row"]) + 1])
	queue_redraw()


func _start_fly_pick() -> void:
	## R555 飞行器：进入「选格模式」—— 候选 = 全图「没走过」的格子（RunState.flyer_candidates）。
	## 没有候选（图都走完了）→ 作废，别把玩家困在一张点不动的图上。
	_fly_ids = RunState.flyer_candidates()
	_fly_blocked = []
	for _bc: Dictionary in RunState.map_cells:
		var _bid := int(_bc["id"])
		if RogueMap.is_void(_bc) or _fly_ids.has(_bid):
			continue
		_fly_blocked.append(_bid)
	if _fly_ids.is_empty():
		RunState.pending_fly = false
		_fly_pick = false
		_set_note(GameI18n.ui("map", "MAP_FLY_NO_CANDIDATES", "飞行器没有能去的地方：没去过的房间都已经去过了"))
		return
	_fly_pick = true
	queue_redraw()


func _fly_click(pos: Vector2) -> void:
	## R555 飞行器：点候选格 → 传送过去（R575 起不消耗巧克力）+ 进房结算。
	## 点别处只给一句提示，不退出选格模式（同燧石的收法）。
	var fc := _cell_at(pos)
	var fid := int(fc.get("id", -1))
	if fid < 0 or not _fly_ids.has(fid):
		_set_note(GameI18n.ui("map", "MAP_FLY_INVALID_CELL", "这一格飞不过去（走过 / 起点 / Boss / 商店 / 空地都不行）"))
		queue_redraw()
		return
	var res := RunState.flyer_teleport(fid)
	if not bool(res.get("ok", false)):
		_set_note(GameI18n.ui("map", "MAP_FLY_FAILED", "这一格飞不过去"))
		queue_redraw()
		return
	sfx.play("click")
	_fly_pick = false
	_fly_ids = []
	_fly_blocked = []
	RunState.pending_fly = false
	# R695：飞过去同样是「踏进没探索过的格子」→ 忘拿的奖励到期（提示紧随 `_dispatch_node`，
	# 那一支可能自己再写一条 note，所以只在真的清掉了东西时才补一句）。
	var flew_lost := int(res.get("forfeited", 0))
	if flew_lost > 0:
		_set_note(GameI18n.ui("map", "MAP_REWARD_FORFEIT",
				"离开上一格：%d 件没领的奖励已作废（要拿就得在进新格子之前回去）") % flew_lost)
	_dispatch_node(fc)


func _draw_flint_cells() -> void:
	## R447 燧石：选格模式下的框。R448 候选放开成**整张图**，所以画法反过来：
	##   * 候选（默认全部）→ **不画**。29 格逐个描边在雾上根本看不清，还糊成一片；
	##   * 禁区（起点 / 固定商店 / 当前所站 / 已有篝火 / Boss）→ 暗灰细框 + 一道斜杠，
	##     数量就 5~8 格，一眼能认出「这几处不行」；
	##   * 鼠标停住的那格 → 亮橙呼吸粗框（真正的手感反馈，触屏没悬停时靠点击）。
	if not _flint_pick:
		return
	for bid: int in _flint_blocked:
		var bc: Dictionary = RunState.map_cells[bid]
		var br := _cell_rect(bc)
		draw_rect(br.grow(1.0), Color(0.55, 0.50, 0.46, 0.55), false, 1.4)
		draw_line(br.position + Vector2(6, 6), br.end - Vector2(6, 6),
				Color(0.62, 0.54, 0.48, 0.45), 1.6)
	if _flint_ids.has(_hover_id):
		var hc2: Dictionary = RunState.map_cells[_hover_id]
		var hr := _cell_rect(hc2)
		var p := 0.5 + 0.5 * sin(_t * 4.5)
		draw_rect(hr.grow(2.0), Color(1.0, 0.62, 0.24, 0.55 + 0.40 * p), false, 3.0)


func _draw_flint_hint() -> void:
	## R447 燧石：地图下方那条常驻提示。
	## ⚠️ 必须画在 `_draw_hud()` **之后**（图例条就在这一带上），
	##    跟着 `_draw_move_note()` 的位置走 —— 早画一步就被图例整条盖掉（R447 实测）。
	if not _flint_pick:
		return
	## 位置：跟「本层 Boss」名牌同一行（y=60，高 26），居中 —— 那一条两边都空着，
	## 不像地图下方会跟图例条抢位置（R447 第一版就撞在那儿）。
	var w := 520.0
	var rect := Rect2(size.x / 2 - w / 2, 60.0, w, 26.0)
	draw_rect(rect, Color(0.12, 0.09, 0.06, 0.96), true)
	draw_rect(rect, Color(1.0, 0.70, 0.32, 0.60), false, 1.2)
	draw_string(_font_bold, rect.position + Vector2(10, 17),
			GameI18n.ui("map", "MAP_FLINT_HINT", "燧石：在地图上任选一格，点着成篝火（走过的会退回未探索）"),
			HORIZONTAL_ALIGNMENT_CENTER, w - 20, UiTheme.FS_CAPTION, Color("f0c98a"))


func _draw_fly_cells() -> void:
	## R555 飞行器：选格模式下的框。候选（没走过的）默认不画，只把点不着的
	## 那几格用暗色细框点出来；鼠标停住的候选格 → 亮蓝呼吸粗框。
	if not _fly_pick:
		return
	for bid: int in _fly_blocked:
		var bc: Dictionary = RunState.map_cells[bid]
		var br := _cell_rect(bc)
		draw_rect(br.grow(1.0), Color(0.46, 0.50, 0.58, 0.55), false, 1.4)
		draw_line(br.position + Vector2(6, 6), br.end - Vector2(6, 6),
				Color(0.50, 0.55, 0.64, 0.45), 1.6)
	if _fly_ids.has(_hover_id):
		var hc2: Dictionary = RunState.map_cells[_hover_id]
		var hr := _cell_rect(hc2)
		var p := 0.5 + 0.5 * sin(_t * 4.5)
		draw_rect(hr.grow(2.0), Color(0.35, 0.68, 1.0, 0.55 + 0.40 * p), false, 3.0)


func _draw_fly_hint() -> void:
	## R555 飞行器：顶部那条常驻提示（跟燧石同一条位置，两个选格互斥不会同屏）。
	if not _fly_pick:
		return
	var w := 520.0
	var rect := Rect2(size.x / 2 - w / 2, 60.0, w, 26.0)
	draw_rect(rect, Color(0.08, 0.10, 0.14, 0.96), true)
	draw_rect(rect, Color(0.40, 0.72, 1.0, 0.60), false, 1.2)
	draw_string(_font_bold, rect.position + Vector2(10, 17),
			GameI18n.ui("map", "MAP_FLY_HINT", "飞行器：挑一个没去过的房间，飞过去（不消耗巧克力）"),
			HORIZONTAL_ALIGNMENT_CENTER, w - 20, UiTheme.FS_CAPTION, Color("a8d0f0"))


func _draw_map_flash() -> void:
	## R447 冒险笔记：「这里刚刚变成了大宝箱」—— 三圈由内向外扩散的金光 + 一行小字。
	## 只画在**已知**格上（没揭开的格子还盖着迷雾，画在最上层会直接穿透迷雾）。
	if _flash_id < 0 or _flash_t <= 0.0:
		return
	if _flash_id >= RunState.map_cells.size():
		_flash_id = -1
		return
	var c: Dictionary = RunState.map_cells[_flash_id]
	var r := _cell_rect(c)
	var p := 0.5 + 0.5 * sin(_t * 3.4)
	for i in 3:
		var ph := fmod(_t * 0.85 + float(i) * 0.34, 1.0)
		draw_rect(r.grow(5.0 + ph * 24.0),
				Color(1.0, 0.84, 0.40, (1.0 - ph) * (0.55 + 0.40 * p)), false, 3.0)
	# 这格多半还盖着迷雾（本来就是「没探索过」才会被选中）——
	# 所以图标必须**自己画一遍**压在雾上，否则玩家只看见一圈光、看不见箱子里是什么。
	_draw_anim_icon(c, r.grow(-16.0), 0.92)
	draw_string(_font_bold, Vector2(r.position.x, r.end.y - 9.0),
			GameI18n.ui("map", "MAP_FLASH_BIGCHEST", "大宝箱"), HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 11, Color(1.0, 0.94, 0.68))


func _draw_player_marker(r: Rect2) -> void:
	## R166：当前格右上角叠一枚**角色头像**标记（只有头），按所选职业取图
	## （`RunState.player_class`）。缺图回退成我方色圆点 —— 不空白不报错。
	var tex := UiAssets.class_avatar(RunState.player_class)
	var d := 34.0
	var c := Vector2(r.position.x + r.size.x - d * 0.32, r.position.y + d * 0.32)
	draw_circle(c, d * 0.62, Color(0.05, 0.06, 0.09, 0.85))
	draw_arc(c, d * 0.62, 0.0, TAU, 24, UiTheme.ACCENT_LIT, 2.0, true)
	if tex != null:
		draw_texture_rect(tex, Rect2(c - Vector2(d, d) * 0.5, Vector2(d, d)), false)
	else:
		draw_circle(c, d * 0.30, UiTheme.SIDE_SELF)


func _draw_hud() -> void:
	var title := Rect2(MAP_X0 + MAP_W / 2 - 150, 8, 300, 54)
	MapMaterial.draw(self, title)
	draw_string(_font_bold, title.position + Vector2(0, 33), GameI18n.ui("map", "MAP_HUD_TITLE", "冒险地图"), HORIZONTAL_ALIGNMENT_CENTER, title.size.x, 26, UiTheme.PAGE_INK)
	draw_string(_font, Vector2(title.position.x, 80), GameLayers.layer_name(RunState.current_layer), HORIZONTAL_ALIGNMENT_CENTER, title.size.x, 15, Color("f6edcf"))
	_draw_boss_chip()
	if RunState.current_layer != GameLayers.LAYER_THREE:
		_draw_chocolate()


func _draw_boss_chip() -> void:
	var r := Rect2(14, 62, 320, 28)
	MapMaterial.draw(self, r)
	draw_string(_font_bold, r.position + Vector2(10, 19), _ellipsis(GameI18n.ui("map", "MAP_HUD_BOSS", "本层首领：%s") % _boss_label(), 300, 14), HORIZONTAL_ALIGNMENT_LEFT, 300, 14, UiTheme.PAGE_INK)


func _choco_panel_rect() -> Rect2:
	# R519b：贴**窗口**右缘 —— 顶栏通屏后，舞台右缘已经不是屏幕右缘了
	return Rect2(size.x - 302, 12, CHOCO_PANEL_W, CHOCO_PANEL_H)


func _draw_choco_icon(box: Rect2, alpha: float = 1.0) -> void:
	## 巧克力图标的**唯一画法** —— 计数区 / 悬浮提示 / 过场「-1」小牌三处共用。
	## ⚠️ 用 `fit_rect` **等比**缩放：以后换成任何长宽比的巧克力都不会被压扁
	##    （R131 就是从正方形换成长方形整块的，这里一行都没改）。
	var icon := UiAssets.chocolate()
	if icon != null:
		draw_texture_rect(icon, CardFace.fit_rect(icon.get_size(), box), false,
				Color(1, 1, 1, alpha))
		return
	# 缺图回退：**照新素材的形态画**（长方块 + 小方格刻痕），不是一块圆角砖
	draw_rect(box, Color(COL_CHOCO_FALLBACK.r, COL_CHOCO_FALLBACK.g,
			COL_CHOCO_FALLBACK.b, alpha), true)
	var gap := maxf(1.0, box.size.x * 0.03)
	var cw := (box.size.x - gap * (CHOCO_COLS + 1)) / CHOCO_COLS
	var ch := (box.size.y - gap * (CHOCO_ROWS + 1)) / CHOCO_ROWS
	for r in CHOCO_ROWS:
		for c in CHOCO_COLS:
			var seg := Rect2(box.position.x + gap + c * (cw + gap),
					box.position.y + gap + r * (ch + gap), cw, ch)
			draw_rect(seg, Color(COL_CHOCO_SEG.r, COL_CHOCO_SEG.g,
					COL_CHOCO_SEG.b, alpha), true)
			draw_rect(seg, Color(COL_CHOCO_SEG_HI.r, COL_CHOCO_SEG_HI.g,
					COL_CHOCO_SEG_HI.b, COL_CHOCO_SEG_HI.a * alpha), true)
	draw_rect(box, Color(COL_CHOCO_EDGE.r, COL_CHOCO_EDGE.g,
			COL_CHOCO_EDGE.b, COL_CHOCO_EDGE.a * alpha), false, 1.2)


func _draw_chocolate() -> void:
	## 每层行动力：图标 + ×N（素材在左，数量在右 —— 用户口径）。
	## R151 P0-3：数量滚动（战斗/事件回来少了一块时从旧值滚到新值）；
	## 变化量反馈已有 R131 的「-1 小牌」过场，这里只补滚动。
	var n := _choco_shown()
	var rect := _choco_panel_rect()
	draw_style_box(UiTheme.adventure_panel_style(8.0, true), rect)
	draw_rect(rect, COL_PANEL_LINE, false, 1.2)
	_draw_choco_icon(Rect2(rect.position.x + 5.0, rect.position.y + 3.0,
			CHOCO_ICON_W, CHOCO_ICON_H))
	var col := Color("f4e3c8") if n > 0 else Color("e07a6a")
	draw_string(_font_bold, Vector2(rect.position.x + 5.0 + CHOCO_ICON_W + 6.0,
			rect.position.y + 21.0), "×%d" % n,
			HORIZONTAL_ALIGNMENT_LEFT, 46, UiTheme.FS_BODY, col)


func _choco_shown() -> int:
	## 巧克力计数的显示值：探针钉帧（--screenshot）直接钉死，否则走滚动唯一口。
	var target := float(RunState.chocolate)
	if _shot:
		UiRoll.snap("map.choco", target)
		return roundi(target)
	return roundi(UiRoll.value("map.choco", target))


func _draw_cell_tip() -> void:
	## R1062（店长：地图悬停要显示的不只是巧克力 -1，还有这个格子是什么）：
	## 光标旁小窗 = 房间图标 + 类型名；能前进且会扣巧克力时再加一行「巧克力 -1」。
	## 任意图层都画（第三层不吃巧克力也得看清这格是什么）；面板 / 标记模式 / 过场时让位。
	if _hover_id < 0 or _hover_id >= RunState.map_cells.size():
		return
	if (_relics_visible or _records_visible or _deck_visible or _mark_mode >= 0
			or not _anim_cell.is_empty()):
		return
	var hc: Dictionary = RunState.map_cells[_hover_id]
	if hc.is_empty() or RogueMap.is_void(hc):
		return
	var dt := RogueMap.display_type(hc)
	var title := RogueMap.type_label(dt)
	var show_cost := (_is_available(hc) and not _visited(hc) and str(hc["type"]) != "start"
			and RunState.current_layer != GameLayers.LAYER_THREE)
	var title_w := _font_bold.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	var w := clampf(maxf(132.0, title_w + 64.0), 132.0, 260.0)
	var h := 64.0 if show_cost else 36.0
	# 小窗贴在**被悬停那格**的右侧（右边不够就挪到左侧、再夹回屏内）—— 跟着光标上方画
	# 会盖住那格的图标与白框，从格子矩形起算，悬停的这格始终完整可见。
	var cr := _cell_rect(hc)
	var px: float = cr.end.x + 8.0
	if px + w > size.x - 8.0:
		px = cr.position.x - w - 8.0
	px = clampf(px, 8.0, size.x - w - 8.0)
	var py: float = clampf(cr.get_center().y - h * 0.5, 8.0, size.y - h - 8.0)
	var rect := Rect2(px, py, w, h)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.085, 0.095, 0.13, 0.95)
	sb.set_corner_radius_all(9)
	sb.border_color = UiTheme.ACCENT_GOLD
	sb.set_border_width_all(1.2)
	sb.shadow_color = Color(0, 0, 0, 0.30)
	sb.shadow_size = 5
	sb.shadow_offset = Vector2(0, 2)
	draw_style_box(sb, rect)
	var icon := UiAssets.node_icon(dt)
	if icon != null:
		draw_texture_rect(icon, CardFace.fit_rect(icon.get_size(),
				Rect2(px + 10.0, py + 8.0, 20.0, 20.0)), false)
	else:
		draw_rect(Rect2(px + 10.0, py + 9.0, 18.0, 18.0),
				UiTheme.MAP_NODE_COLORS.get(dt, UiTheme.INK_500), true)
	draw_string(_font_bold, Vector2(px + 36.0, py + 24.0), title,
			HORIZONTAL_ALIGNMENT_LEFT, w - 44.0, 15, UiTheme.SAND)
	if show_cost:
		_draw_choco_icon(Rect2(px + 10.0, py + 30.0, 34.0, 20.0))
		draw_string(_font_bold, Vector2(px + 48.0, py + 46.0), "-1",
				HORIZONTAL_ALIGNMENT_LEFT, 60.0, UiTheme.FS_BODY, Color("f2c14e"))


# ------------------------------------------------------------ 进场过场

func _draw_bridge_slide() -> void:
	## R151 P1-10：金标沿桥从当前房间滑到目标房间（与「当前房间」金框同一视觉语言）。
	var k := clampf(_anim_t / ENTER_SLIDE, 0.0, 1.0)
	var e := 1.0 - pow(1.0 - k, 3.0)   # ease-out
	var pos := _slide_from.lerp(_slide_to, e)
	var s := CELL * 0.62
	var r := Rect2(pos - Vector2(s, s) / 2.0, Vector2(s, s))
	draw_rect(r.grow(3.0), UiTheme.ACCENT_LIT, false, 3.0)
	draw_rect(r.grow(8.0), Color(0.95, 0.76, 0.31, 0.28), false, 5.0)


func _enter_label(cell: Dictionary) -> String:
	## 过场文字。读 `display_type`：「?」房此刻**还没**揭晓 → 落到「不确定的命运」。
	var dt := RogueMap.display_type(cell)
	var fallback := str(ENTER_LABELS.get(dt, RogueMap.type_label(dt)))
	return GameI18n.ui("map", "MAP_ENTER_" + dt.to_upper(), fallback)


func _ramp(p: float, a: float, b: float) -> float:
	## 过场的每一层各占一段时间：把总进度 p 映射到 [a,b] 段内的 0→1。
	if b <= a:
		return 1.0 if p >= b else 0.0
	return clampf((p - a) / (b - a), 0.0, 1.0)


func _draw_enter_anim() -> void:
	## 进场过场：压暗全屏 → 那一格的图标一边放大一边飞到屏幕中心 → 亮出类型文字 →
	## 同时右侧巧克力计数旁亮出「巧克力图标 -1」。
	## ⚠️ 各段时机都写成 ANIM_DUR 的比例（下面只出现数字），改总时长不用动别处。
	var p := clampf((_anim_t - ENTER_SLIDE) / ANIM_DUR, 0.0, 1.0)
	if _anim_t < ENTER_SLIDE:
		_draw_bridge_slide()   # R151 P1-10：先沿桥滑 300ms，过场各段全部顺移
	var dim := _ramp(p, 0.0, 0.18)
	draw_rect(UiTheme.bleed_rect(self), Color(0.02, 0.03, 0.05, 0.66 * dim), true)
	# 图标：先快后慢地飞到屏幕中心（略微上移，给文字留位置），同时放大
	var fly := 1.0 - pow(1.0 - _ramp(p, 0.0, 0.62), 3.0)
	var to := Vector2(size.x * 0.5, size.y * 0.44)
	var ctr := _cell_center(_anim_cell).lerp(to, fly)
	var s := lerpf(CELL * 0.62, ANIM_ICON_S, fly)
	# 图标后面垫一块暗光晕：任何背景上图标与文字都读得清
	# ⚠️ 半径别太大 —— 出图验证过，超过 0.62×图标就会读成「一块黑贴纸」。
	draw_circle(ctr, s * 0.58, Color(0.03, 0.04, 0.07, 0.48 * dim))
	_draw_anim_icon(_anim_cell, Rect2(ctr.x - s * 0.5, ctr.y - s * 0.5, s, s), dim)
	# 房间类型文字（淡入 + 轻微上浮）
	var ta := _ramp(p, 0.42, 0.64)
	if ta > 0.0:
		var label := _enter_label(_anim_cell)
		var w := 460.0
		var tx := size.x * 0.5 - w * 0.5
		var ty := ctr.y + ANIM_TEXT_DY + (1.0 - ta) * 10.0
		draw_string(_font_bold, Vector2(tx + 2.0, ty + 2.0), label,
				HORIZONTAL_ALIGNMENT_CENTER, w, UiTheme.FS_TITLE,
				Color(0, 0, 0, 0.62 * ta))
		draw_string(_font_bold, Vector2(tx, ty), label,
				HORIZONTAL_ALIGNMENT_CENTER, w, UiTheme.FS_TITLE,
				Color(UiTheme.SAND.r, UiTheme.SAND.g, UiTheme.SAND.b, ta))
	# 巧克力 -1：在右侧计数旁（图标槽与计数区同源）
	_draw_anim_cost(_ramp(p, 0.34, 0.52), fly)


func _draw_anim_icon(cell: Dictionary, box: Rect2, alpha: float) -> void:
	## 过场里放大的房间图标。**槽位与地图格子完全同源**（`node_icon`）→ 换素材两边一起变。
	var dtype := RogueMap.display_type(cell)
	var icon := UiAssets.node_icon(dtype)
	if icon != null:
		draw_texture_rect(icon, CardFace.fit_rect(icon.get_size(), box), false,
				Color(1, 1, 1, alpha))
		return
	# 缺图回退：与格子里的兜底同一套（汉字），只是字号放大
	draw_string(_font_bold, Vector2(box.position.x, box.position.y + box.size.y * 0.8),
			RogueMap.type_mark(dtype), HORIZONTAL_ALIGNMENT_CENTER, box.size.x,
			UiTheme.FS_DISPLAY, Color(0.96, 0.93, 0.86, alpha))


func _draw_anim_cost(alpha: float, pop: float) -> void:
	## 过场里在**巧克力计数旁**（左侧）亮出「巧克力图标 -1」。
	## R357：第三层不扣步数 → 这里也不许亮「-1」（计数面板本身都没画了）。
	if alpha <= 0.0 or RunState.current_layer == GameLayers.LAYER_THREE:
		return
	var panel := _choco_panel_rect()
	var k := lerpf(0.86, 1.0, pop)          # 跟着图标一起「落定」的小弹跳
	var w := ANIM_COST_W * k
	var h := CHOCO_PANEL_H * k
	var rect := Rect2(panel.position.x - 10.0 - w,
			panel.position.y + (CHOCO_PANEL_H - h) * 0.5, w, h)
	draw_rect(rect, Color(0.10, 0.08, 0.05, 0.92 * alpha), true)
	draw_rect(rect, Color(0.95, 0.76, 0.31, 0.92 * alpha), false, 1.4)
	var ib := Rect2(rect.position.x + 5.0, rect.position.y + 3.0, 36.0, rect.size.y - 6.0)
	_draw_choco_icon(ib, alpha)
	draw_string(_font_bold, Vector2(ib.end.x + 3.0, rect.position.y + rect.size.y * 0.7),
			"-1", HORIZONTAL_ALIGNMENT_LEFT, 40, UiTheme.FS_BODY,
			Color(0.95, 0.76, 0.31, alpha))


func _draw_sidebar() -> void:
	## 底部一行：图例（横排）+ 右下提示。
	## ⚠️ R145：这一行直接压在**彩绘背景图**上，12px 的灰字根本读不清（提示还很长）。
	##    按既定口径「画在底图上的文字要带底条」给它垫一条半透明底带，字色同步提亮。
	##    底带从地图下沿之下开始（`MAP_Y0 + MAP_H + 2`）—— 绝不压到棋盘最下一行。
	var bar_y := MAP_Y0 + MAP_H + 2.0
	var bar := Rect2(0.0, bar_y, size.x, maxf(0.0, size.y - bar_y))
	draw_rect(bar, Color(0.03, 0.04, 0.06, 0.60), true)
	draw_rect(Rect2(bar.position, Vector2(size.x, 1.2)), Color(1, 1, 1, 0.10), true)
	var items := [[GameI18n.ui("map", "MAP_LEGEND_START", "起点"), "start"], [GameI18n.ui("map", "MAP_LEGEND_BATTLE", "战斗"), "battle"], [GameI18n.ui("map", "MAP_LEGEND_ELITE", "精英"), "elite"], [GameI18n.ui("map", "MAP_LEGEND_REST", "休息"), "rest"],
			[GameI18n.ui("map", "MAP_LEGEND_EVENT", "事件"), "event"], [GameI18n.ui("map", "MAP_LEGEND_CHEST", "宝箱"), "chest"], [GameI18n.ui("map", "MAP_LEGEND_BIGCHEST", "大宝箱"), "bigchest"], [GameI18n.ui("map", "MAP_LEGEND_UNKNOWN", "未知"), "unknown"]]
	var x := 14.0
	var y := size.y - 30.0
	for it: Array in items:
		var ty := str(it[1])
		var icon := UiAssets.node_icon(ty)
		if icon != null:
			draw_texture_rect(icon, CardFace.fit_rect(icon.get_size(),
					Rect2(x, y + 1, 16, 16)), false)
		else:
			draw_rect(Rect2(x + 1, y + 2, 14, 14),
					UiTheme.MAP_NODE_COLORS.get(ty, UiTheme.INK_500), true)
			draw_rect(Rect2(x + 1, y + 2, 14, 14), Color(0, 0, 0, 0.5), false, 1.0)
		draw_string(_font, Vector2(x + 20, y + 14), str(it[0]),
				HORIZONTAL_ALIGNMENT_LEFT, 64, UiTheme.FS_CAPTION, UiTheme.SAND)
		x += 84.0
	# 右下提示
	# R357：第三层是一条直道、不吃巧克力 —— 提示换成「走到首领格就开打」。
	var hint := GameI18n.ui("map", "MAP_HINT_DEFAULT", "小桥＝通路，全图可见 · 迷雾遮住房间内容，只看得清「下一步」的几间 · 走过的房间可免费返回 · 巧克力用完即打 Boss")
	if RunState.current_layer == GameLayers.LAYER_THREE:
		hint = GameI18n.ui("map", "MAP_HINT_LAYER_THREE", "第三层是一条直道：起点 → 精英 → 商店 → 篝火 → 首领 · 这一层不消耗巧克力 · 走到首领格即开战")
	elif _whisper_auto:
		hint = GameI18n.ui("map", "MAP_HINT_WHISPER", "【鸭之低语】前路已被命运选定，你无法自主选择……")
	elif RunState.has_relic(RunState.EAGLE_WHISTLE_RELIC_ID):
		hint = GameI18n.ui("map", "MAP_HINT_EAGLE_WHISTLE", "鹰哨：全图迷雾已散，每一格都看得见 · 小桥＝通路 · 巧克力用完即打 Boss")
	draw_string(_font, Vector2(size.x - 600.0, size.y - 30.0 + 14.0),
			_ellipsis(hint, 586.0, UiTheme.FS_CAPTION),
			HORIZONTAL_ALIGNMENT_RIGHT, 586.0, UiTheme.FS_CAPTION, Color("efe9db"))


# ------------------------------------------------------------ R177 地图标记

func _mark_color() -> Color:
	## 标记颜色 = 当前职业色（唯一口 `UiTheme.class_color`）；取不到时回落金色。
	var c := UiTheme.class_color(RunState.player_class)
	return c if c.a > 0.0 else UiTheme.ACCENT_GOLD


func _mark_btn_rect(i: int) -> Rect2:
	## 三个模式按钮：左上角纵排。y 从 92 起 —— TopBar（0~40）与「本层 Boss」条
	## （约 50~80）之下，按钮和右侧中文标签都不与它们重叠；x 在地图区左侧空白。
	return Rect2(14.0, 96.0 + i * 46.0, 112.0, 38.0)


func _mark_btn_at(pos: Vector2) -> int:
	for i in 3:
		if _mark_btn_rect(i).has_point(pos):
			return i
	return -1


func _mark_set_mode(m: int) -> void:
	_mark_mode = m
	_mark_drawing = false
	_mark_cur = PackedVector2Array()
	_mark_flag_press = Vector2(-1, -1)
	sfx.play("click")
	queue_redraw()


func _mark_clamp(p: Vector2) -> Vector2:
	## 标记点限制在地图区内（否则战斗内总览做线性映射时会跑到面板外）。
	return Vector2(clampf(p.x, MAP_X0, MAP_X0 + MAP_W),
			clampf(p.y, MAP_Y0, MAP_Y0 + MAP_H))


func _handle_mark_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_mouse = event.position
		if _mark_drawing:
			if _mark_mode == MARK_PEN:
				_mark_stroke_add(event.position)
			elif _mark_mode == MARK_ERASE:
				_mark_erase_at(event.position)
		queue_redraw()
	elif event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT:
		# 按钮命中已在 `_gui_input` 前置处理（关态也要能激活），这里只认画布
		_mark_drawing = true
		if _mark_mode == MARK_PEN:
			_mark_cur = PackedVector2Array([_mark_clamp(event.position)])
		elif _mark_mode == MARK_ERASE:
			_mark_erase_at(event.position)
		elif _mark_mode == MARK_FLAG:
			_mark_flag_press = event.position
	elif event is InputEventMouseButton and not event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT:
		if not _mark_drawing:
			return
		_mark_drawing = false
		if _mark_mode == MARK_PEN and _mark_cur.size() >= 2:
			RunState.map_strokes.append({"pts": _mark_cur, "col": _mark_color()})
			_mark_cur = PackedVector2Array()
			sfx.play("click")
		elif _mark_mode == MARK_FLAG and _mark_flag_press != Vector2(-1, -1):
			# 旗子：按下到松开位移很小才算「放旗」（按住拖动不触发放旗，避免误置）
			RunState.map_flags.append({"pos": _mark_clamp(_mark_flag_press),
					"col": _mark_color()})
			_mark_flag_press = Vector2(-1, -1)
			sfx.play("click")


func _mark_stroke_add(p: Vector2) -> void:
	var q := _mark_clamp(p)
	if _mark_cur.size() > 0 and q.distance_to(_mark_cur[_mark_cur.size() - 1]) < MARK_MIN_STEP:
		return
	_mark_cur.append(q)


func _mark_erase_at(p: Vector2) -> void:
	## 橡皮命中：旗子按圆心半径、笔画按「点到任一线段的距离」；整条 / 整个删。
	var hit := false
	for i in range(RunState.map_flags.size() - 1, -1, -1):
		var f: Dictionary = RunState.map_flags[i]
		if Vector2(f["pos"]).distance_to(p) <= MARK_ERASE_R + 8.0:
			RunState.map_flags.remove_at(i)
			hit = true
	for i in range(RunState.map_strokes.size() - 1, -1, -1):
		var pts: PackedVector2Array = RunState.map_strokes[i]["pts"]
		for j in range(pts.size() - 1):
			if _dist_to_seg(p, pts[j], pts[j + 1]) <= MARK_ERASE_R:
				RunState.map_strokes.remove_at(i)
				hit = true
				break
	if hit:
		queue_redraw()


static func _dist_to_seg(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 <= 0.0001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


func _draw_marks() -> void:
	## R177 玩家标记：笔画（先垫 2px 暗描边再画本色，压亮色节点仍可辨）+ 小旗。
	## 画在格子 / 图标 / 迷雾之上、HUD 之下 —— 标记是「玩家自己的笔记」，
	## 不该被迷雾盖住（迷雾遮的是房间内容）。
	for s: Dictionary in RunState.map_strokes:
		var pts: PackedVector2Array = s["pts"]
		if pts.size() < 2:
			continue
		draw_polyline(pts, Color(0, 0, 0, 0.45), MARK_LINE_W + 2.0)
		draw_polyline(pts, Color(s["col"]), MARK_LINE_W)
	for f: Dictionary in RunState.map_flags:
		_draw_mark_flag(Vector2(f["pos"]), Color(f["col"]))
	# 正在画的笔画：松手才入栈，但拖拽中要实时可见
	if _mark_mode == MARK_PEN and _mark_drawing and _mark_cur.size() >= 2:
		draw_polyline(_mark_cur, Color(0, 0, 0, 0.45), MARK_LINE_W + 2.0)
		draw_polyline(_mark_cur, _mark_color(), MARK_LINE_W)
	# 橡皮：擦拭中画一个光标圈，提示擦除半径
	if _mark_mode == MARK_ERASE and _mark_drawing:
		draw_circle(_mouse, MARK_ERASE_R, Color(1, 1, 1, 0.10))
		draw_arc(_mouse, MARK_ERASE_R, 0, TAU, 24, Color(1, 1, 1, 0.55), 1.2)


func _draw_mark_flag(p: Vector2, col: Color) -> void:
	## 小旗（程序绘制）：杆 + 三角旗面（职业色）+ 暗描边 + 底座。
	var pole := Vector2(p.x, p.y - 26.0)
	draw_line(p, pole, UiTheme.SAND, 2.2)
	var tri := PackedVector2Array([pole, pole + Vector2(16, 5), pole + Vector2(0, 10)])
	draw_colored_polygon(tri, col)
	draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[0]]),
			Color(0, 0, 0, 0.55), 1.2)
	draw_circle(p, 2.6, Color(0, 0, 0, 0.55))


func _draw_mark_buttons() -> void:
	## 三个模式按钮（左上纵排）+ 各自的中文小标签。
	for i in 3:
		var r := _mark_btn_rect(i)
		var on := _mark_mode == i
		UiTheme.draw_action(self, r, true, false, on)
		var c := r.position + Vector2(22, r.size.y / 2)
		match i:
			MARK_PEN:
				_draw_mark_icon_pen(c, on)
			MARK_FLAG:
				_draw_mark_icon_flag(c, on)
			MARK_ERASE:
				_draw_mark_icon_erase(c, on)
		var label: String = [GameI18n.ui("map", "MAP_MARK_PEN", "画图"), GameI18n.ui("map", "MAP_MARK_FLAG", "标记"), GameI18n.ui("map", "MAP_MARK_ERASE", "擦除")][i]
		draw_string(_font, Vector2(r.position.x + 42.0, c.y + 5.0), label,
				HORIZONTAL_ALIGNMENT_LEFT, 48.0, UiTheme.FS_LABEL,
				UiTheme.ACCENT_LIT if on else UiTheme.INK_300)


func _draw_mark_icon_pen(c: Vector2, on: bool) -> void:
	var col := UiTheme.ACCENT_LIT if on else UiTheme.INK_300
	var a := c + Vector2(-6, 7)
	var b := c + Vector2(6, -7)
	draw_line(a, b, col, 2.6)
	var tip := PackedVector2Array([b + Vector2(-1, -4), b + Vector2(5, -1), b + Vector2(-1, 2)])
	draw_colored_polygon(tip, col)


func _draw_mark_icon_flag(c: Vector2, on: bool) -> void:
	var col := UiTheme.ACCENT_LIT if on else UiTheme.INK_300
	var base := c + Vector2(-5, 8)
	draw_line(base, base + Vector2(0, -16), col, 2.2)
	var tri := PackedVector2Array([base + Vector2(0, -16),
			base + Vector2(12, -12), base + Vector2(0, -8)])
	draw_colored_polygon(tri, col)


func _draw_mark_icon_erase(c: Vector2, on: bool) -> void:
	var col := UiTheme.ACCENT_LIT if on else UiTheme.INK_300
	var a := c + Vector2(-7, 5)
	var pts := PackedVector2Array([a, a + Vector2(12, -4), a + Vector2(8, 4), a + Vector2(-4, 12)])
	draw_colored_polygon(pts, col)
	draw_line(a + Vector2(1, 1), a + Vector2(9, -1), Color(0.07, 0.08, 0.12, 0.85), 2.0)


func _prep_marks_demo() -> void:
	## --marks：演示玩家标记（R177 截图核验用）。两笔 + 两旗，职业色。
	var col := _mark_color()
	RunState.map_strokes = [
		{"pts": PackedVector2Array([Vector2(300, 300), Vector2(380, 260),
				Vector2(460, 320), Vector2(540, 250)]), "col": col},
		{"pts": PackedVector2Array([Vector2(640, 500), Vector2(720, 460),
				Vector2(800, 520)]), "col": col},
	]
	RunState.map_flags = [
		{"pos": Vector2(520, 400), "col": col},
		{"pos": Vector2(880, 200), "col": col},
	]
	_mark_mode = MARK_PEN


func _draw_move_note() -> void:
	if _move_note_t <= 0.0 or _move_note == "":
		return
	var w := 460.0
	var rect := Rect2(size.x / 2 - w / 2, MAP_Y0 + MAP_H + 2.0, w, 24.0)
	draw_rect(rect, Color(0.08, 0.09, 0.13, 0.88), true)
	draw_rect(rect, Color(1, 1, 1, 0.16), false, 1.1)
	draw_string(_font, rect.position + Vector2(10, 17), _move_note,
			HORIZONTAL_ALIGNMENT_CENTER, w - 20, UiTheme.FS_CAPTION, UiTheme.INK_300)


func _draw_boss_alert() -> void:
	## 巧克力耗尽：整屏暗罩 + 大字提示（2 秒后自动进 Boss 战）。
	draw_rect(Rect2(0, 0, size.x, size.y), Color(0.02, 0.01, 0.03, 0.72), true)
	draw_string(_font_bold, Vector2(0, size.y / 2 - 26), GameI18n.ui("map", "MAP_NIGHT_TITLE", "入 夜 了"),
			HORIZONTAL_ALIGNMENT_CENTER, size.x, UiTheme.FS_TITLE, Color("e8c27a"))
	draw_string(_font_bold, Vector2(0, size.y / 2 + 18), GameI18n.ui("map", "MAP_NIGHT_SUBTITLE", "强大的敌人来袭"),
			HORIZONTAL_ALIGNMENT_CENTER, size.x, UiTheme.FS_HEADING, Color("f2d79a"))
	draw_string(_font_bold, Vector2(0, size.y / 2 + 54), GameI18n.ui("map", "MAP_NIGHT_BOSS_TEMPLATE", "—— %s ——") % _boss_label(),
			HORIZONTAL_ALIGNMENT_CENTER, size.x, UiTheme.FS_LABEL, UiTheme.INK_300)


func _ellipsis(text: String, max_w: float, px: int) -> String:
	## 自绘文字的溢出策略（规范规则 6）：先量宽，超了就截断补 …
	if _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x <= max_w:
		return text
	var out := text
	while out.length() > 1 and _font.get_string_size(out + "…",
			HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > max_w:
		out = out.substr(0, out.length() - 1)
	return out + "…"


# ------------------------------------------------------------ 道具栏

## 右侧两列：从右列向下排，再排左列；超过容量在两列内滚动，不遮地图。
## R577c（店长口径）：不再保留给文字准备的横条槽 —— 图标本身就是格子，
## 正方形 46x46 直接铺在地图上，无底板 / 无边框 / 无来源色条。
const RELIC_BADGE_W := 46.0
const RELIC_BADGE_H := 46.0
const RELIC_STEP_X := 52.0     # 图标 46 + 6 间隙
const RELIC_STEP_Y := 52.0     # 图标 46 + 6 间隙
const RELIC_EDGE_R := 24.0     # 右侧内边距（与「卡组」按钮同一条竖线）
const RELIC_EDGE_L := 8.0
const RELIC_BADGE_Y := 56.0    # R407：道具徽章首行的顶沿（卡组按钮据此对齐）
const RELIC_P_W := 900.0
const RELIC_P_NAME := 17
const RELIC_P_TAG := 13
const RELIC_P_DESC := 13
const RELIC_P_ROWH := 24.0
const RELIC_P_LINE := 17.0


const DECK_BTN_W := 104.0
const DECK_BTN_H := 30.0
const DECK_BTN_GAP := 8.0     # 与最右一枚道具徽章之间留的空
## 道具说明浮窗从这一条线往下展开（`_draw_relic_tip()` / `+N` 浮窗共用）。
## ⚠️ 顶栏任何控件的底沿都不许越过它，否则悬停道具时就会盖住说明文字。
const RELIC_TIP_TOP := 46.0

func _deck_btn_rect() -> Rect2:
	return Rect2(size.x - 174, 12, DECK_BTN_W, DECK_BTN_H)


func _relayout_topright() -> void:
	## R554b：右上那排节点收拢在舞台右缘（`size.x - 常量`），窗口变宽时位置不变——
	## 此回调随 size_changed 触发但已是 no-op，保留以防未来恢复「贴屏幕右缘」。
	if _menu_btn != null:
		_menu_btn.position = Vector2(size.x - 64, 12)
	if _deck_btn != null:
		var r := _deck_btn_rect()
		_deck_btn.position = r.position
		_deck_btn.size = r.size
	queue_redraw()


var _relic_scroll_row := 0


func _relic_reserved() -> Array[Rect2]:
	return [_deck_btn_rect().grow(2), _choco_panel_rect().grow(2), Rect2(size.x - 64, 12, 40, 30), Rect2(MAP_X0, MAP_Y0, MAP_W, MAP_H)]


func _relic_slot_list() -> Array[Rect2]:
	var visible_rows := maxi(1, int((size.y - 34 - RELIC_BADGE_Y) / RELIC_STEP_Y))
	var rows := maxi(visible_rows, ceili(RunState.relics.size() / 2.0))
	_relic_scroll_row = clampi(_relic_scroll_row, 0, rows - visible_rows)
	var out: Array[Rect2] = []
	for i in maxi(rows * 2, RunState.relics.size()):
		var row := i % rows - _relic_scroll_row
		if row < 0 or row >= visible_rows:
			out.append(Rect2(-1000, -1000, 0, 0))
		else:
			out.append(Rect2(size.x - RELIC_EDGE_R - RELIC_BADGE_W - int(i / rows) * RELIC_STEP_X,
					RELIC_BADGE_Y + row * RELIC_STEP_Y, RELIC_BADGE_W, RELIC_BADGE_H))
	return out


func _relic_rect(i: int) -> Rect2:
	## 与绘制共用槽位；滚出可视范围的条目返回屏外零尺寸矩形。
	var slots := _relic_slot_list()
	if slots.is_empty():
		return Rect2(size.x - RELIC_EDGE_R - RELIC_BADGE_W, RELIC_BADGE_Y,
				RELIC_BADGE_W, RELIC_BADGE_H)
	if i < 0:
		i = 0
	if i >= slots.size():
		i = slots.size() - 1
	return slots[i]


func _draw_relics() -> void:
	if not RunState.run_active or RunState.relics.is_empty():
		return
	var hover_ok := not (_deck_visible or _records_visible or _relics_visible) \
			and not UiGate.blocked() \
			and (_reward_panel == null or not _reward_panel.is_open())
	if RunState.relics.size() > int((size.y - 34 - RELIC_BADGE_Y) / RELIC_STEP_Y) * 2:
		# R630：同底注口径，-12 贴在窗口/纸面下边，收到 -36。
		draw_string(_font, Vector2(size.x - 230, size.y - 36), GameI18n.ui("map", "MAP_RELIC_SCROLL_HINT", "滚轮浏览道具"), HORIZONTAL_ALIGNMENT_CENTER, 208, 12, UiTheme.PAGE_INK)
	var repo := RelicRepo.shared()
	var hovered := -1
	for i in RunState.relics.size():
		var rel := repo.get_relic(RunState.relics[i])
		if rel == null:
			continue
		var rect := _relic_rect(i)
		if rect.size == Vector2.ZERO:
			continue
		# R367：已耗尽的画灰，一眼能看出「这件用完了」。
		var spent := RunState.is_relic_spent(int(RunState.relics[i]))
		var is_hover := hover_ok and rect.has_point(_mouse)
		# R577c：只在悬停时给一圈柔和浅底光晕（不是常驻框），让图标在地图纹理上更醒目。
		if is_hover:
			draw_circle(rect.get_center(), rect.size.x * 0.68,
					Color(1.0, 0.98, 0.88, 0.32))
		# R577c：去掉文字横条槽，图标直接占满 46x46 正方形格；
		# 缺图才回退到原来的文字（导出包照常可玩）。
		var tex := UiAssets.relic_icon(int(RunState.relics[i]))
		if tex == null:
			# 缺图兜底：临时浅底 + 缩小名字，仅在这条分支出现。
			draw_rect(rect, Color(0.90, 0.88, 0.82, 0.92), true)
			var fs := 11
			while fs > 7 and _font_bold.get_string_size(rel.relic_name,
					HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > rect.size.x - 6:
				fs -= 1
			draw_string(_font_bold,
					rect.position + Vector2(0, rect.size.y * 0.5 + fs * 0.35),
					rel.relic_name, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, fs,
					Color("8d8577") if spent else rel.name_color(UiTheme.PAGE_INK))
		else:
			draw_texture_rect(tex, rect, false,
					Color(0.52, 0.52, 0.55, 0.85) if spent else Color.WHITE)
		if is_hover:
			hovered = i
	if hovered >= 0:
		var rel2 := repo.get_relic(RunState.relics[hovered])
		if rel2 != null:
			_draw_relic_tip(repo, rel2, RunState.relic_state_note(RunState.relics[hovered]))


func _draw_relic_tip(repo: RelicRepo, rel: RelicData, note: String) -> void:
	var text := GameI18n.ui("map", "MAP_RELIC_TOOLTIP_TEMPLATE", "「%s」（%s）：%s%s") % [rel.relic_name, rel.tag_line(),
			rel.desc_display(), ("  " + note) if note != "" else ""]
	var w := 480.0
	var lines := CardFace.wrap_text(_font, text, w - 20.0, 13)
	var tx: float = clampf(_mouse.x - w / 2, 8, size.x - w - 8)
	var panel := Rect2(tx, RELIC_TIP_TOP, w, 12.0 + lines.size() * 18.0)
	draw_rect(panel, Color(0.10, 0.11, 0.15, 0.95), true)
	draw_rect(panel, rel.badge_color(), false, 1.2)
	for i in lines.size():
		draw_string(_font, panel.position + Vector2(10, 22 + i * 18), lines[i],
				HORIZONTAL_ALIGNMENT_LEFT, w - 20, UiTheme.FS_LABEL, Color("eee6c8"))


func _relic_panel_rows() -> Array:
	var repo := RelicRepo.shared()
	var rows: Array = []
	for id in RunState.relics:
		var rel := repo.get_relic(int(id))
		if rel == null:
			continue
		var body: String = rel.desc_display()
		var note := RunState.relic_state_note(int(id))
		if note != "":
			body += GameI18n.ui("map", "MAP_RELIC_NOTE_SUFFIX", "  （%s）") % note
		var lines := _wrap_relic_text(body, RELIC_P_W - 90.0, RELIC_P_DESC)
		var spent := RunState.is_relic_spent(int(id))
		rows.append([GameI18n.ui("map", "MAP_RELIC_ROW_TEMPLATE", "「%s」（%s%s）") % [rel.relic_name,
				GameI18n.ui("map", "MAP_RELIC_SPENT_PREFIX", "已耗尽 · ") if spent else "", rel.tag_line()],
				lines, Color("6a7078") if spent else rel.badge_color(),
				RELIC_P_ROWH + lines.size() * _relic_p_line() + 10.0])
	return rows


func _relic_p_line() -> float:
	## 道具面板说明行的行距（R631）。**不许写死 17**：13px 正文的真实行高约 20，
	## 按旧经验值排会让相邻两行叠字（R115 在卡面踩过的同一个坑）。
	return maxf(_font.get_height(RELIC_P_DESC), float(RELIC_P_DESC) * 1.3)


func _wrap_relic_text(text: String, max_w: float, px: int) -> PackedStringArray:
	## 折行唯一口 = `TextWrap.wrap_plain`（R292）。
	return PackedStringArray(TextWrap.wrap_plain(_font, text, max_w, px))


# ------------------------------------------------------------ R543 信物

const KEY_BADGE_W := 44.0
const KEY_BADGE_H := 44.0
const KEY_BADGE_GAP := 8.0
## R543：竖排放在**左下角**标记按钮列（画图/标记/擦除，y 96~226）**之下**，y 从 240 起。
## 选这里的原因：① 左侧 x=14~150 是地图（x≥150）之外的空白竖带，永不压地图；
## ② 避开 boss 芯片（y62~90）与标记按钮（y96~226）；③ 道具栏在**右侧**竖带
## （x≈1054~1256，y 滚动可到屏幕底），信物放左下、道具再多也不撞（R543 补口径）。
const KEY_BADGE_X := 14.0
const KEY_BADGE_Y := 240.0


# ------------------------------------------------------------ R663 陷阱栏（只读）
## 左下角信物列之下：信物三格底 388、底部图例带从 686 起，中间 400~610 是真空区。
## ⚠️ 固定 y=412，**不随信物有无上下移**（信物只在难度 ≥11 显示，R543）。
const TRAP_BADGE_SIZE := 52.0
const TRAP_BADGE_GAP := 10.0
const TRAP_BADGE_X := 14.0
const TRAP_BADGE_Y := 412.0


func _draw_trap_slots() -> void:
	## 只读一览：名字直接写在槽右侧，不用悬停也看得清（店长口径「方便查看」）。
	## x 最远到 192 < 棋盘起点 200，不压地图；不提供丢弃入口 —— 杀戮尖塔药水口径，
	## 栏位满了就先去战斗里用掉，避免误触白丢一个消耗品。
	if not RunState.run_active:
		return
	# R663：整条竖栏底图（缺图时下面每个槽仍各自画程序化深色底）。
	var bar := Rect2(TRAP_BADGE_X - 8.0, TRAP_BADGE_Y - 8.0,
			TRAP_BADGE_SIZE + 16.0,
			3.0 * (TRAP_BADGE_SIZE + TRAP_BADGE_GAP) - TRAP_BADGE_GAP + 16.0)
	TrapArt.draw_bar_bg(self, bar)
	# R696c（店长口径）：标题只写「工具」，宽度对齐下方工具框，不再拖一条 176 宽的横条。
	# 为什么删掉「0/3」：槽位本来就画在下面，一格一眼数得出来；那个计数还把标题拉长到
	# 三倍宽 —— 右边一大截空黑条压在地图上，看着像另一件东西。
	# ⚠️ 宽度 / x 必须跟 `bar` 同口径（`TRAP_BADGE_X - 8` 起、`TRAP_BADGE_SIZE + 16` 宽），
	#    否则上下两条边错开 8px，比变短之前更难看。
	var head := Rect2(bar.position.x, TRAP_BADGE_Y - 20.0, bar.size.x, 18.0)
	draw_rect(head, Color(0.03, 0.04, 0.06, 0.60), true)
	draw_string(_font, head.position + Vector2(0, 14), "工具",
			HORIZONTAL_ALIGNMENT_CENTER, head.size.x, 13, Color("e4bd62"))
	var trap_repo := TrapRepo.shared()   # R746：循环外取一次，别每槽解析一遍
	for i in RunState.TRAP_SLOTS:
		var r := Rect2(TRAP_BADGE_X, TRAP_BADGE_Y + float(i) * (TRAP_BADGE_SIZE + TRAP_BADGE_GAP),
				TRAP_BADGE_SIZE, TRAP_BADGE_SIZE)
		var id := RunState.trap_at(i)
		draw_rect(r, Color(0.06, 0.07, 0.10, 0.82), true)
		TrapArt.draw_slot_frame(self, r)
		if id > 0:
			var col := TrapArt.color_of(id)
			draw_rect(r, col, false, 2.0)
			TrapArt.draw(self, r.grow(-5.0), id, false)
			var td: TrapData = trap_repo.get_trap(id)
			var nm := td.trap_name if td != null else ""
			var tx := r.end.x + 6.0
			draw_rect(Rect2(tx, r.position.y + 4.0, 120.0, TRAP_BADGE_SIZE - 8.0),
					Color(0.03, 0.04, 0.06, 0.55), true)
			draw_string(_font, Vector2(tx + 6.0, r.get_center().y + 5.0), nm,
					HORIZONTAL_ALIGNMENT_LEFT, 108.0, 13, Color("f2e6c8"))
		else:
			draw_rect(r, Color(0.45, 0.45, 0.48, 0.55), false, 2.0)
			draw_line(r.position + Vector2(12, r.size.y * 0.5),
					r.position + Vector2(r.size.x - 12, r.size.y * 0.5),
					Color(0.55, 0.55, 0.58, 0.35), 1.5, true)


func _draw_key_relics() -> void:
	## R543：三样信物的小图标 —— 持续显示在地图**左下角**标记按钮列之下（y≥240）。
	## ⚠️ 难度 ≥10（第三层上锁）时**进图就显示全部三格**：未持有 → 灰色图标，
	##    已持有 → 变有色（金边 + 全彩）。低难度（0~9）完全不显示（信物无意义）。
	if not RunState.run_active:
		return
	if not RunState.third_layer_locked():
		return
	var hover_ok := not (_deck_visible or _records_visible or _relics_visible) \
			and not UiGate.blocked() \
			and (_reward_panel == null or not _reward_panel.is_open())
	# 「信物」标签放在徽章列右侧：压在彩绘背景上的字必须垫底条（R145 口径），
	# 否则 12px 灰字在草地上根本读不清。
	var lb := Rect2(KEY_BADGE_X + KEY_BADGE_W + 6.0, KEY_BADGE_Y + 6.0, 42.0, 22.0)
	draw_rect(lb, Color(0.03, 0.04, 0.06, 0.60), true)
	draw_string(_font, lb.position + Vector2(6, 16), GameI18n.ui("map", "MAP_KEY_RELIC_LABEL", "信物"),
			HORIZONTAL_ALIGNMENT_LEFT, 34, UiTheme.FS_LABEL, UiTheme.PAGE_MUTED)
	var hovered := -1
	for i in RunState.KEY_RELIC_IDS.size():
		var kid: int = RunState.KEY_RELIC_IDS[i]
		var rect := _key_relic_rect(i)
		var owned := RunState.has_key(kid)
		MapMaterial.draw(self, rect)
		if owned:
			draw_rect(rect, Color("d9a441"), false, 1.4)   # 已获得 → 金边
		else:
			# R543b：未获得 → 整格黑白。MapMaterial 底框自带金色角饰（贴图材质），
			# 盖一层中灰半透明罩把外框压成灰阶，图标本体再换灰阶贴图。
			draw_rect(rect, Color(0.56, 0.56, 0.58, 0.72), true)
			draw_rect(rect, Color("7d7d7d"), false, 1.4)
		# R543b：未持有 → 灰阶贴图；持有 → 全彩。
		var tex: Texture2D = UiAssets.key_relic_icon(kid, not owned)
		if tex != null:
			var ir := CardFace.fit_rect(tex.get_size(), rect.grow(-6.0))
			draw_texture_rect(tex, ir, false, Color(1, 1, 1, 1.0))
		else:
			draw_string(_font_bold, rect.get_center() + Vector2(-4, 6), "?",
					HORIZONTAL_ALIGNMENT_CENTER, 8, UiTheme.FS_LABEL,
					Color("8d8577") if owned else Color("5a564c"))
		if hover_ok and rect.has_point(_mouse):
			hovered = i
	if hovered >= 0:
		_draw_key_relic_tip(hovered)


func _key_relic_rect(i: int) -> Rect2:
	## 三样信物**竖排**在左下角（x 固定、y 往下排）。
	return Rect2(KEY_BADGE_X, KEY_BADGE_Y + i * (KEY_BADGE_H + KEY_BADGE_GAP),
			KEY_BADGE_W, KEY_BADGE_H)


func _draw_key_relic_tip(i: int) -> void:
	## R543：悬停信物图标 → 弹说明（名字 + 统一描述 + 是否已获得）。
	## R553（用户口径）：未获得（灰色）时，追加一行获取途径提示（金色强调）——
	##   藏在宝箱中 / 可以买到 / BOSS 战斗。
	var kid: int = RunState.KEY_RELIC_IDS[i]
	var owned := RunState.has_key(kid)
	var text := GameI18n.ui("map", "MAP_KEY_RELIC_TOOLTIP_TEMPLATE", "「%s」：%s") % [RunState.key_relic_name(kid), RunState.key_relic_desc(kid)]
	if owned:
		text += GameI18n.ui("map", "MAP_KEY_RELIC_OWNED", "（已获得）")
	var w := 340.0
	var lines := CardFace.wrap_text(_font, text, w - 20.0, 13)
	var hint := "" if owned else GameI18n.ui("map", "MAP_KEY_RELIC_SOURCE", "获取：%s") % RunState.key_relic_source(kid)
	var extra_h := 0.0 if hint == "" else 18.0
	# R553b（用户口径）：提示框贴到信物图标**旁边**，左上角落在原「信物」标签框的
	# 位置（图标右侧 x=KEY_BADGE_X+KEY_BADGE_W+6、顶部对齐 y=KEY_BADGE_Y），
	# 不再用顶部的悬浮条。
	var tx: float = KEY_BADGE_X + KEY_BADGE_W + 6.0
	var panel := Rect2(tx, KEY_BADGE_Y, w, 12.0 + lines.size() * 18.0 + extra_h)
	draw_rect(panel, Color(0.10, 0.11, 0.15, 0.95), true)
	draw_rect(panel, Color("d9a441") if owned else Color("6a7078"), false, 1.2)
	for j in lines.size():
		draw_string(_font, panel.position + Vector2(10, 22 + j * 18), lines[j],
				HORIZONTAL_ALIGNMENT_LEFT, w - 20, UiTheme.FS_LABEL, Color("eee6c8"))
	if hint != "":
		# 获取途径用饱和金黄，与「已获得」金边同一色系，在米白正文下形成强调。
		draw_string(_font, panel.position + Vector2(10, 22 + lines.size() * 18 + 2), hint,
				HORIZONTAL_ALIGNMENT_LEFT, w - 20, UiTheme.FS_LABEL, Color("f0b840"))


func _relic_panel_metrics(rows: Array) -> Dictionary:
	var h := 0.0
	for r in rows:
		h += float(r[3])
	return {"px": (size.x - RELIC_P_W) / 2.0, "py": 96.0, "h": h}


func _draw_relic_panel() -> void:
	var rows := _relic_panel_rows()
	if rows.is_empty():
		return
	var M := _relic_panel_metrics(rows)
	var px: float = M["px"]
	var py: float = M["py"]
	var ph: float = minf(float(M["h"]) + 70.0, size.y - py - 60.0)
	var smax := maxf(0.0, float(M["h"]) + 70.0 - ph)
	_relic_scroll = clampf(_relic_scroll, 0.0, smax)
	draw_rect(Rect2(px, py, RELIC_P_W, ph), UiTheme.PAPER)
	draw_rect(Rect2(px, py, RELIC_P_W, ph), UiTheme.INK_600, false, 2.0)
	draw_string(_font_bold, Vector2(px + 22, py + 36),
			GameI18n.ui("map", "MAP_RELIC_PANEL_TITLE", "我的道具（共 %d 件 · 完整效果）")
			% RunState.relics.size(),
			HORIZONTAL_ALIGNMENT_LEFT, RELIC_P_W - 44, UiTheme.FS_SUBHEAD, UiTheme.INK_800)
	var y := py + 56.0 - _relic_scroll
	for r in rows:
		var row_h: float = float(r[3])
		# R405：只能画**整行都落在内容区里**的那些行。
		# 旧判据（`y + row_h > py + 46`）允许行顶跑到标题下面去 —— 滚到底时
		# 第一行会直接压在「我的道具（共 N 件）」上。手机上能滚之后这个位置一眼就撞见。
		if y >= py + 52.0 and y + row_h <= py + ph - 6.0:
			draw_rect(Rect2(px + 18, y - 16, 10, row_h - 8.0), r[2], true)
			draw_string(_font_bold, Vector2(px + 38, y), str(r[0]),
					HORIZONTAL_ALIGNMENT_LEFT, 460, RELIC_P_NAME, Color("2f2a20"))
			var dlines: PackedStringArray = r[1]
			for d_i in dlines.size():
				draw_string(_font, Vector2(px + 38,
						y + RELIC_P_ROWH - 8.0 + d_i * _relic_p_line()), dlines[d_i],
						HORIZONTAL_ALIGNMENT_LEFT, RELIC_P_W - 60, RELIC_P_DESC,
						Color("4a4438"))
		y += row_h


# ------------------------------------------------------------ 面板

func _open_menu() -> void:
	## 上栏齿轮按钮 / Esc 键。
	if _menu != null:
		_menu.open()


func _menu_items() -> Array:
	## 冒险地图的菜单项（R148）—— 上栏原来那三个 chip 都搬到这里了。
	## ⚠️ 每次打开菜单都会重新调用本函数（attach 传的是函数引用）→ 音效文案是当下值。
	return [
		{"text": GameI18n.ui("map", "MAP_MENU_BATTLE_RECORDS", "战斗记录"), "fn": _toggle_records},
		{"text": GameI18n.ui("map", "MAP_MENU_VIEW_DECK", "查看卡组"), "fn": _toggle_deck},
		{"text": func(): return GameI18n.ui("map", "MAP_MENU_SOUND_ON", "音效：开") if sfx.enabled else GameI18n.ui("map", "MAP_MENU_SOUND_OFF", "音效：关"),
			"fn": _toggle_sound, "keep_open": true},
		{"text": GameI18n.ui("map", "MAP_MENU_BACK_TITLE", "回到标题"), "fn": _on_back_to_title},
	]


func _toggle_sound() -> void:
	sfx.enabled = not sfx.enabled
	if sfx.enabled:
		sfx.play("click")


func _on_back_to_title() -> void:
	## 回到标题：R167 起**保留续档** —— 回标题后可点「继续游戏」从地图检查点接着来。
	## （本局没结束，所以不写对战记录 —— 真的不打了，下次开新局 / 关窗口时才补「中断」。）
	##
	## ⚠️ R377（用户报「用 Esc 菜单回标题后不能继续游戏」）：离开前**先落一份盘**。
	## 地图是唯一的安全检查点，但 `end_run()` 会把内存清空 —— 以前这里只清内存、不写盘，
	## 于是「继续游戏」读到的永远是**上一次检查点**；只要那次检查点没写成（写盘被中断 /
	## 玩家这局还没进过战斗），回到标题后那个按钮就是空的或者进了旧局面。
	## 现在先存再清：存不下来（盘满 / 被占用）也能在 `save_trace.log` 里留下一条。
	if RunState.run_active:
		if not _shot and DisplayServer.get_name() != "headless":
			RunSave.save_run()
		RunState.end_run(false)
	SceneFx.goto("res://scenes/title.tscn")


func _draw_menu_gear() -> void:
	## 齿轮图标（**自绘** —— 字体里的 ⚙ 不保证有）：hover 提亮，轴孔跟着底板走。
	var hot := _menu_btn.is_hovered()
	var col: Color = UiTheme.CHIP_SOLID_TEXT_HOVER if hot else UiTheme.CHIP_SOLID_TEXT
	var bg: Color = UiTheme.CHIP_SOLID_BG_HOVER if hot else UiTheme.CHIP_SOLID_BG
	UiTheme.draw_gear(_menu_btn, _menu_btn.size * 0.5, 8.0, col, bg)


func _toggle_records() -> void:
	sfx.play("click")
	_records = RunState.load_records()
	_records_visible = not _records_visible
	if _records_visible:
		_deck_visible = false
	queue_redraw()


func _toggle_deck() -> void:
	## R545：右上「完整卡组」按钮 / 菜单「查看卡组」都走这里 —— 打开全屏浏览窗。
	_open_deck_view()


func _open_deck_view() -> void:
	## R545：完整卡组全屏浏览窗（复用战斗弃牌区的 PickOverlay view_only 排版）。
	## 卡面放大、每行 5 张；效果文字在底部描述条随「悬停 / 点卡」显示 ——
	## 旧的自绘窄列表（效果文截断 30 字）已移除。
	if _deck_pick == null:
		return
	sfx.play("click")
	if _records_visible:
		_records_visible = false
	var repo := CardRepo.load_json()
	var cards := RunState.build_deck(repo)
	_deck_visible = true
	_deck_pick.open({
		"kind": "deck_view",
		"short": GameI18n.ui("map", "MAP_DECK_VIEW_SHORT", "完整卡组"),
		"view_only": true,
		"title": GameI18n.ui("map", "MAP_DECK_VIEW_TITLE", "完整卡组（共 %d 张）") % cards.size(),
		"note": "",
		"opts": [],
		"cards": cards,
		"max_sel": 0,
		"confirm_label": GameI18n.ui("map", "MAP_DECK_VIEW_CLOSE", "关闭"),
		"cancel_label": "",
	})
	queue_redraw()


func _on_deck_pick_cancelled() -> void:
	## R545：浏览窗的「关闭」/ Esc / 右键都走 cancelled（view_only 不发 confirmed）。
	_deck_pick.close()
	_deck_visible = false
	queue_redraw()


func _draw_records_panel() -> void:
	var rect := Rect2(160, 90, size.x - 320, size.y - 150)
	draw_rect(rect, Color("22242c"), true)
	draw_rect(rect, Color("6a665c"), false, 2.0)
	draw_string(_font_bold, rect.position + Vector2(20, 34),
			GameI18n.ui("map", "MAP_RECORDS_TITLE", "战斗记录（共 %d 场）") % _records.size(),
			HORIZONTAL_ALIGNMENT_LEFT, 400, UiTheme.FS_BODY, UiTheme.SAND)
	var inner := Rect2(rect.position + Vector2(20, 52), rect.size - Vector2(40, 70))
	var line_h := 40.0
	var max_lines := int(inner.size.y / line_h)
	_records_scroll = clampf(_records_scroll, 0.0,
			maxf(0.0, _records.size() - max_lines))
	for i in max_lines:
		var idx := _records.size() - 1 - int(_records_scroll) - i
		if idx < 0:
			break
		var r: Dictionary = _records[idx]
		var y := inner.position.y + i * line_h
		var res_txt := GameI18n.ui("map", "MAP_RECORD_WIN", "胜") if bool(r["win"]) else GameI18n.ui("map", "MAP_RECORD_LOSS", "败")
		var res_col := Color("7fd18a") if bool(r["win"]) else Color("e07a6a")
		draw_string(_font_bold, Vector2(inner.position.x, y + 14),
				str(r["time"]), HORIZONTAL_ALIGNMENT_LEFT, 150, UiTheme.FS_LABEL, Color("9a968c"))
		draw_string(_font_bold, Vector2(inner.position.x + 155, y + 14),
				GameI18n.ui("map", "MAP_RECORD_LEVEL_TEMPLATE", "%s（%s）") % [r["level"], GameLevels.tier_name(int(r["tier"]))],
				HORIZONTAL_ALIGNMENT_LEFT, 240, UiTheme.FS_LABEL, UiTheme.SAND)
		draw_string(_font_bold, Vector2(inner.position.x + 400, y + 14),
				res_txt, HORIZONTAL_ALIGNMENT_LEFT, 40, UiTheme.FS_LABEL, res_col)
		draw_string(_font, Vector2(inner.position.x + 445, y + 14),
				GameI18n.ui("map", "MAP_RECORD_FINAL_HP", "最终血量 %d/%d") % [int(r["final_hp"]), int(r["max_hp"])],
				HORIZONTAL_ALIGNMENT_LEFT, 130, UiTheme.FS_LABEL, UiTheme.INK_300)
		var parts: Array[String] = []
		for d in r["deck"]:
			parts.append("%s×%d" % [d["name"], d["count"]])
		draw_string(_font, Vector2(inner.position.x, y + 32),
				GameI18n.ui("map", "MAP_RECORD_DECK_PREFIX", "卡组：") + "、".join(parts), HORIZONTAL_ALIGNMENT_LEFT,
				inner.size.x, UiTheme.FS_CAPTION, UiTheme.INK_ON_DARK)
	if _records.is_empty():
		draw_string(_font, inner.position + Vector2(0, 30),
				GameI18n.ui("map", "MAP_RECORDS_EMPTY", "还没有战斗记录——去打第一场吧！"), HORIZONTAL_ALIGNMENT_LEFT,
				400, UiTheme.FS_LABEL, UiTheme.INK_ON_DARK)


func _unhandled_input(event: InputEvent) -> void:
	# R148：Esc = 主菜单（菜单开着时它自己关掉自己）
	if _menu != null and _menu.handle_esc(event):
		return
	if _records_visible and event is InputEventMouseButton \
			and event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_records_scroll += 1.0
		queue_redraw()
	elif _records_visible and event is InputEventMouseButton \
			and event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
		_records_scroll = maxf(0.0, _records_scroll - 1.0)
		queue_redraw()
	elif _relics_visible and event is InputEventMouseButton \
			and event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_relic_scroll += 34.0
		queue_redraw()
	elif _relics_visible and event is InputEventMouseButton \
			and event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
		_relic_scroll = maxf(0.0, _relic_scroll - 34.0)
		queue_redraw()


# ------------------------------------------------------------ 鸭之低语 / 回放

func _start_whisper() -> void:
	## 接手：命运替玩家挑路（第一步）。
	## 后续每一步由 `_tick_whisper` 在 `_process` 里持续驱动 —— 本函数只负责起头。
	_whisper_auto = true
	_whisper_next = RunState.whisper_pick()
	_whisper_wait = WHISPER_FIRST_DELAY
	queue_redraw()


func _tick_whisper(delta: float) -> void:
	## 鸭之低语的**持续代走**（R194）。
	## 旧实现是「`_ready` 挑一次 + 一次性 Timer 走一步」：那一步若落在**走过的**房间上
	## （`advance()` 不换场景），本场景就不会重跑 `_ready` → 再没人挑路，
	## 而 `_whisper_auto` 又挡着玩家点击 → 队伍卡死、「只走一格就停」（用户上报）。
	## 现在做成**本场景的常驻循环**：场景一空闲就接着走；走过旧房间不算数，
	## 一路走到「没走过的房间」为止（那一步会切去战斗 / 事件 / 商店，或就地开奖励窗）。
	##
	## 空闲 = 没在播进场过场、没开着奖励悬浮窗、还没入夜、也不在回放 / 出图钉帧。
	if not _whisper_auto or not RunState.run_active or _shot:
		return
	if not RunState.has_relic(RunState.WHISPER_RELIC_ID):
		return
	if not _anim_cell.is_empty() or RunState.boss_pending:
		return
	if _reward_panel != null and _reward_panel.is_open():
		return
	_whisper_wait = maxf(0.0, _whisper_wait - delta)
	if _whisper_wait > 0.0:
		return
	if _whisper_next.is_empty():
		_whisper_next = RunState.whisper_pick()
		if _whisper_next.is_empty():
			return                        # 无处可去（生成约束下不会发生）
		_whisper_wait = WHISPER_STEP_DELAY   # 先亮出紫圈，再落地
		queue_redraw()
		return
	var step := _whisper_next
	_whisper_next = {}
	sfx.play("click")
	_enter_node(step)
	# 走的是**走过的**房间（`_enter_node` 不起过场、RunState 已即时推进）→ 接着挑下一步；
	# 走的是新房间则由过场 + 场景切换接手（本场景即将卸载，下一步在 `_ready` 里重挑）。
	if _anim_cell.is_empty():
		_whisper_next = RunState.whisper_pick()
	_whisper_wait = WHISPER_STEP_DELAY
	queue_redraw()


