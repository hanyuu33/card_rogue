class_name RewardPanel
extends CanvasLayer

const UiPop = preload("res://scripts/ui_pop.gd")
const UiAssets = preload("res://scripts/ui_assets.gd")
## 奖励悬浮窗（R119）—— 一次获得的**所有**奖励都在这里处理。
##
## 为什么要有它：
##   * 打完 Boss 掉的道具原来**当场自动发放**，玩家只看到结算按钮上的一行字 —— 介绍根本没机会看；
##   * 宝箱层开箱原来把 desc 塞进事件页的一行 result_label —— 长描述（「叠加态的鸭」这类）会画出框外；
##   * 卡牌奖励原来是一个独立场景，与道具奖励各走各的路，两边行为还不一样。
##
## 统一后的口径：**奖励先入队（`RunState.pending_rewards`），由本悬浮窗逐项展示** ——
##   ① 顺序自定：列表里点哪一条就看哪一条；
##   ② 看完能回列表，随时再看、再领（「返回」不消耗任何东西）；
##   ③ 领取 / 放弃过的那一条在列表里**置灰**（state = claimed / skipped）。
## 关掉悬浮窗**不会丢奖励** —— 界面上常驻一个「✦ 待领奖励 N」入口，随时可以回来处理。
##
## 三个视图（`_view`）：
##   VIEW_LIST   列表 —— 悬浮窗主界面，一屏列出本批全部奖励
##   VIEW_RELIC  道具详情 —— 完整 desc（折行 + 滚轮）＋ 领取 / 放弃 / 返回
##   VIEW_CARDS  卡牌三选一 —— 点一张候选即领取；也可整组放弃 / 返回
##
## ⚠️ 「卡牌奖励」是**三选一**，所以它不能「一键领取」：必须进详情挑一张。
##    `claim_all_relic_rewards()` 只收拾道具，卡牌组一律留给玩家自己选。
##
## 用法：在场景 `_ready` 里 `RewardPanel.attach(self, Vector2(12, 40))`；
## 入队之后调 `open()` 弹出（常驻入口按钮由本类自己维护）。
## 命令行 -- --r119：演示（造一批奖励并直接弹窗，截图验证用）。

const UiTheme = preload("res://scripts/ui_theme.gd")
## R458：滚动（滚轮 / 按住拖动 / 触屏拖）唯一口 —— 用户口径「奖励页面需要可以上下滚动以防满」。
const UiDrag = preload("res://scripts/ui_drag.gd")

const VIEW_LIST := 0
const VIEW_RELIC := 1
const VIEW_CARDS := 2
## R323：牛奶 6028 的「附魔贴上去了」演示视图 —— 只播动画，点一下就回列表。
const VIEW_ENCHANT := 3
## R398（用户报「月亮的效果生效后没有立即进入选卡，而是等奖励界面结束才选」）：
## 月亮的删卡奖励改成**在面板里就地选卡** —— 新增一个卡组网格视图。
const VIEW_DECK := 4
## R458：第二层事件「契约的核心」的兑换页 —— 与删卡视图共用网格几何，
## 但要走**两段**（先挑祭品、再挑接收者），而且落账口是 `RunState.claim_core_reward()`。
const VIEW_CORE := 5
const VIEW_VIEWER := 6         # R463：只看卡组（不结算任何奖励）
## R543：大宝箱「奖励道具 / 生命之种」二选一视图 —— 两个并列选项，点一个即领取。
const VIEW_KEY_CHOICE := 7
## R636（用户口径「鸭血应该在领取时立即结算，而不是等奖励界面关闭」）：
## 鸭血的复制选卡也搬到面板里**就地完成** —— 与 R398 月亮的删卡同一条思路，
## 区别是**多选 + 确认**（最多 `RunState.DUCK_BLOOD_MAX` 张，可一张都不选）。
const VIEW_DUP := 8
const DECK_COLS := 6            # 一行 6 张
const DECK_CARD_W := 112.0
const DECK_CARD_H := 135.0
## ⚠️ 间距要**宽于卡面外侧的数值徽章**（`CardFace._draw_badges` 的徽章一半骑在卡框外，
## 左右各外扩 ~12px、上下各 ~10px）。16/14 会让相邻两张的徽章互相撞上（出图实测）。
const DECK_CARD_GAP := 34.0
const DECK_ROW_GAP := 24.0
const DECK_HEAD_H := 106.0      # 标题 + 一行说明
## ⚠️ R458 加到 106：卡面外侧的**费用徽章有 ~14px 骑在卡框上沿之外**，
##    96 时网格第一排的徽章正好压在副标题（y+78）的字脚上（出图实测）。
const DECK_FOOT_H := 58.0       # 底部按钮带
const ENCH_CARD_IN := 220       # 两张卡淡入用时（ms）
const ENCH_STEP := 620          # 第一张开始贴 → 第二张开始贴，间隔
const ENCH_STAMP := 380         # 一张卡的「贴上去」时长
const ENCH_DROP := 64.0         # 徽章从上方多高落下（再高会压到标题）
const ENCH_BADGE_K := 1.9       # 演示里徽章放大倍数（比卡面大，看得清）

## R121：本面板是「满屏 + 接管鼠标」的覆盖层 → 打开/关闭时在 UiGate 登记/撤销，
## 让下层的道具悬停（RelicViewer 速览浮层等）自动让位。
const GATE_ID := "reward_panel"
## R467：传说卡揭示动画时长（光芒张开 → 金环收拢）。播完自动停（不再是时间基动画）。
const LEGEND_FX_MS := 1100

const PANEL_W := 1020.0
const PANEL_H := 584.0
## R674：内容要退到九宫格 34px 角花之内 —— 原来 PAD=24，标题/行卡片/按钮全压在左右边条与
## 上下花纹带上。54 = 角花 34 + 留白 20。
const PAD := 54.0
## R695：道具详情页在「工具栏 3/3」时让出的一条换工具栏位（正文 / 底部说明都会让开它）。
const TOOL_SWAP_H := 116.0
const TOOL_SWAP_W := 148.0
const TOOL_SWAP_GAP := 12.0
## R755：换装条内部三段 —— 标题行（图标 + 文案 + 取消键）/ 工具卡行 / 底部留白。
const TOOL_SWAP_HEAD_H := 40.0
const TOOL_SWAP_CARD_H := 66.0
const TOOL_SWAP_CANCEL_W := 88.0
const TOOL_SWAP_CANCEL_H := 26.0
const ROW_H := 84.0
const ROW_GAP := 10.0
## R531：追加奖励区块的**分隔带**高度 —— 画在 bonus 行**上方**（金线 + 题签 + 暖光）。
## 行位置一律走 `_row_top()`：这里多出来的高度必须同时算进滚动上限与点击命中。
const BONUS_HEAD_H := 52.0
const HEAD_H := 76.0          # 面板头部高度（标题行之下就是列表）R674：+10 给标题下移
const FOOT_H := 92.0          # 面板底部按钮带高度 R674：按钮上移 26，离开下边框花纹带

# 卡牌三选一：版式尺度沿用原 card_reward 场景，玩家看到的位置不变
const CARD_W := 216.0
const CARD_H := 260.0
const CARD_GAP := 44.0
const DETAIL_STRIP_H := 176.0   # R155：悬停详情 = 三张卡正下方的横条（与卡组同一左右边界）
# R206：横条高度改为**按内容自适应**，这个值只是上限（可用空间不够时再往下压）

var _root: Control
var _btn: Button              # 常驻入口「✦ 待领奖励 N」
var _font: Font
var _font_bold: Font
var _btn_pos := Vector2(12, 40)
var _open := false
var _view := VIEW_LIST
var _sel := 0                 # 当前在看的条目下标（列表 → 详情带过去）
var _hover_row := -1
var _hover_card := -1
var _mention_hits: Array = []   # R168：本帧「提到的卡牌 / 道具」的命中矩形
var _hover_mention := {}        # R168：当前鼠标压中的那一个（{} = 没有）
var _mention_pin := {}          # R302：触屏点一下钉住的那份说明（再点别处收起）
var _pick_sel := -1           # R167：卡牌三选一里「已点选、待确认」的那张（触屏没有悬停）
## R467：传说卡揭示动画的起点（ms；-1 = 没在播）。只影响绘制，不参与任何结算。
var _legend_t := -1
var _deck_hover := -1         # R398：删卡视图里鼠标压中的卡组下标（-1 = 没有）
## R636：鸭血复制视图里已选中的**卡组下标**（最多 DUCK_BLOOD_MAX 个，顺序 = 选择顺序）。
## 只记下标、不立刻复制 —— 点「确定复制」才真正写卡组，中途能反复改选。
var _dup_sel: Array[int] = []
## R458 核心视图：`_core_grid` 是**卡组下标**的列表（不是第几张卡），
## 网格位置 → 卡组下标的换算只在这一层，点击 / 绘制 / AI 桥都读同一份。
var _core_grid: Array[int] = []
var _core_stage := 0          # 0 = 挑祭品（献祭），1 = 挑接收者
var _core_src_idx := -1       # 已选定的祭品（卡组下标，-1 = 还没选）
var _core_hover := -1         # 网格里鼠标压中的格子下标（-1 = 没有）
var _viewer_back := VIEW_LIST  # R463：「只看卡组」是从哪一页进来的（返回时回原处）
## R458：点按改到「抬起」才判 —— 支持拖动滚动之后，按下即点击会先把手指下面那条打开。
var _press_pos := Vector2.ZERO
var _press_view := -1         # 按下时所在的视图（拖动期间视图变了就不算点按）
var _drag_moved := false      # 本次手势已超过 `UiDrag.SLOP` = 拖动，不再当点按
var _scroll := 0.0
var _cached_n := -1
var _ench_t0 := 0                # R323：附魔演示的起点（毫秒）
var _ench_pin := -1.0            # R323：>=0 时把演示进度钉在这个毫秒数（出图核验）
var _ench_cards: Array = []      # R323：演示用的两份卡面（已烤好附魔数值）
var _ench_ids: Array = []        # R323：对应的附魔 id
var _repo_cards: CardRepo
var _repo_relics: RelicRepo
var _repo_traps: TrapRepo = null   # R694：工具掉落的条目要用（懒加载，见 `_tool_of`）
## R216：跳去选卡页**之前**让宿主收尾（战斗：房间标记完成 / Boss 推进层；事件：房间完成）。
## 顺序很重要 —— 先收尾再换场景，否则「跳走」会把没做完的结算甩掉。
var on_before_pick: Callable = Callable()
## R389：**玩家自己关掉**奖励窗之后的回调（battle_scene 用它做「领完直接回地图」）。
## 转场导致的自动关闭**不触发** —— 那条路已经安排好下一个场景了，再跳一次就是打架。
var on_closed: Callable = Callable()
var _closing_to_route := false
## 烟测接缝：非空时代替真跳转（headless 没有场景可换）。正式流程永远为空。
var route_fn: Callable = Callable()


static func attach(host: Node, btn_pos := Vector2(12, 40)) -> RewardPanel:
	## 挂到任意界面：返回新建的悬浮层实例。
	var p: RewardPanel
	if "--legacy-rewards" in OS.get_cmdline_user_args():
		p = RewardPanel.new()
	else:
		p = load("res://scripts/reward_panel_adventure_v2.gd").new()
	p._btn_pos = btn_pos
	host.add_child(p)
	return p


func _init() -> void:
	layer = 18   # 压在牌库(15)/道具(15)之上 —— 它是「必须先看一眼」的层


func _ready() -> void:
	_font = UiTheme.font()
	_font_bold = UiTheme.font_bold()
	_repo_cards = CardRepo.load_json()
	_repo_relics = RelicRepo.load_json()

	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.visible = false
	_root.draw.connect(_on_draw)
	_root.gui_input.connect(_on_input)
	add_child(_root)

	_btn = Button.new()
	_btn.position = _btn_pos
	_btn.size = Vector2(154, 46)
	_btn.custom_minimum_size = Vector2(154, 46)
	_btn.add_theme_font_override("font", _font)
	_btn.add_theme_font_size_override("font_size", UiTheme.FS_LABEL)
	_btn.add_theme_color_override("font_disabled_color", UiTheme.SAND)
	_btn.visible = false
	_btn.pressed.connect(open)
	UiTheme.apply_chip(_btn, false, true)
	UiTheme.apply_return_button(_btn)   # R825：与「返回同一间商店」共用 codex 按钮底
	add_child(_btn)
	_refresh_btn()

	_demo_start()


# ------------------------------------------------------------ 开关 / 每帧

static func can_auto_leave_after_reward(over_shown: bool, blocked: bool) -> bool:
	## R695（用户口径「不需要专门点放弃，允许玩家不拿直接过」）：关掉奖励窗就**直接走**。
	## R389 那版的第二条前提是「这一批奖励确实领完了」，现在反过来了：没领的条目跟着
	## 地图左上「✦ 待领奖励 N」走，**走进下一个未探索过的格子**才作废
	## （`RunState.forfeit_pending_rewards()`）—— 所以关窗不再拦人。
	## 仍然要拦的只有一种：暗动力（6054）扣着卡牌奖励（`blocked` = `must_take_card_reward()`），
	## 那时「完成」本来就是灰的、窗根本关不掉，这里是同一判据的第二道保险。
	return over_shown and not blocked


func is_open() -> bool:
	return _open


func open() -> void:
	if RunState.pending_rewards.is_empty():
		return
	_open = true
	UiGate.push(GATE_ID)   # R121：登记覆盖层 —— 下层的道具悬停就此让位
	_root.visible = true
	UiPop.play(_root, 1.0)   # R151 P1-9：全屏自绘层只淡入（压暗条满屏，一缩就露边）
	_view = VIEW_LIST
	_sel = _first_pending("")
	if _sel < 0:
		_sel = 0
	_scroll = 0.0
	_hover_row = -1
	_hover_card = -1
	_pick_sel = -1
	_ench_t0 = 0
	_reset_core()
	_refresh_btn()
	_root.queue_redraw()


func close() -> void:
	_open = false
	UiGate.pop(GATE_ID)
	_root.visible = false
	_view = VIEW_LIST
	_scroll = 0.0
	_pick_sel = -1
	_ench_t0 = 0
	_dup_sel.clear()
	_reset_core()
	_refresh_btn()
	_save_reward_checkpoint()
	if not _closing_to_route and on_closed.is_valid():
		on_closed.call()


func _exit_tree() -> void:
	## R121：场景被切掉时也必须撤销登记 —— 否则「阻塞态」会漏进下一个场景，
	## 那边的道具悬停会莫名其妙全部失灵（而且再也恢复不了）。
	UiGate.pop(GATE_ID)


func _process(_delta: float) -> void:
	if _cached_n != RunState.pending_reward_count():
		_refresh_btn()
		_save_reward_checkpoint()
	# R467：传说卡揭示动画是时间基的 —— 播完之前逐帧重绘，播完就收（不再空转）。
	if _legend_t >= 0 and _root != null and _root.visible:
		if Time.get_ticks_msec() - _legend_t < LEGEND_FX_MS:
			_root.queue_redraw()
		else:
			_legend_t = -1
	# R323：附魔演示是**时间基**动画 —— 只有这一种视图需要逐帧重绘
	if _view == VIEW_ENCHANT and _root != null and _root.visible:
		_root.queue_redraw()
	# R186：面板绘制无时间基元素（悬停 / 滚动 / 提及悬浮均由事件驱动重绘）
	# → 不逐帧重绘（移动端耗电；PC 端闲置占用同步下降）。


func _save_reward_checkpoint() -> void:
	## R825：领取 / 放弃 / 选卡之后立刻把结果落盘，别等下一张地图检查点。
	## 出图与 headless 回归不写玩家存档；正常地图 / 战斗奖励页都走这一口。
	if RunState.run_active and DisplayServer.get_name() != "headless" \
			and "--screenshot" not in OS.get_cmdline_user_args():
		RunSave.save_run()


func _refresh_btn() -> void:
	_cached_n = RunState.pending_reward_count()
	_btn.visible = _cached_n > 0 and not _open
	_btn.text = GameI18n.ui("reward", "REWARD_PENDING_ENTRY", "返回待领奖励 %d") % _cached_n
	_btn.tooltip_text = ""


func _vs() -> Vector2:
	## 视口尺寸（自绘坐标 = 屏幕坐标，`_root` 是满屏且在原点）。
	return get_viewport().get_visible_rect().size


func _panel_rect() -> Rect2:
	var vs := _vs()
	return Rect2(Vector2((vs.x - PANEL_W) / 2.0, (vs.y - PANEL_H) / 2.0),
			Vector2(PANEL_W, PANEL_H))


# ------------------------------------------------------------ 数据小工具

func _first_pending(kind: String) -> int:
	## 第一条还没处理的条目下标（kind == "" 表示不限类型）；没有返回 -1。
	for i in RunState.pending_rewards.size():
		var e: Dictionary = RunState.pending_rewards[i]
		if str(e.get("state", RunState.REWARD_PENDING)) != RunState.REWARD_PENDING:
			continue
		if kind != "" and str(e.get("kind", "")) != kind:
			continue
		return i
	return -1


func _cards_entry_with(card_id: int) -> int:
	## 哪一条卡牌奖励的候选里有这张卡（回放按 id 找回原文）。
	for i in RunState.pending_rewards.size():
		var e: Dictionary = RunState.pending_rewards[i]
		if str(e.get("kind", "")) != "cards":
			continue
		if (e.get("candidates", []) as Array).has(card_id):
			return i
	return -1


func _entry_name(e: Dictionary) -> String:
	var k := str(e.get("kind", ""))
	# R694：战斗掉落的工具 —— 名字前加「工具：」，与道具条目同一种「类型：名字」写法。
	if k == "tool":
		var td_n: TrapData = _tool_of(e)
		return GameI18n.ui("reward", "REWARD_TOOL_NAME", "工具：%s") % (
				td_n.trap_name if td_n != null else str(int(e.get("id", 0))))
	if k == "relic":
		var r: RelicData = _repo_relics.get_relic(int(e.get("id", 0)))
		var rn := r.relic_name if r != null else GameI18n.ui("reward", "REWARD_UNKNOWN_RELIC", "未知道具")
		# R532（用户口径）：追加奖励的条目**不再**在名字里带「额外」——
		# 分隔带 + 专属图标已经分得开，重复写两遍反而挤占名称宽度。
		return (GameI18n.ui("reward", "REWARD_BONUS_RELIC_NAME", "道具：%s") % rn) if _entry_bonus(e) else rn
	# R543：大宝箱二选一
	if k == "relic_or_key":
		return GameI18n.ui("reward", "REWARD_RELIC_OR_KEY_NAME", "道具 / 生命之种（二选一）")
	# R531：追加奖励里的两种「直接到账」条目（没有详情页，点右边那颗按钮就领）。
	if k == RunState.BONUS_GOLD:
		return GameI18n.ui("reward", "REWARD_BONUS_GOLD_NAME", "%d 金币") % int(e.get("gold", RunState.BONUS_GOLD_GAIN))
	if k == RunState.BONUS_HP:
		return GameI18n.ui("reward", "REWARD_BONUS_HP_NAME", "最大生命 +%d") % int(e.get("hp", RunState.BONUS_HP_GAIN))
	# R351 月亮（9180）：这条不是「挑一张卡」，是「给一次删卡机会」。
	if k == "deck_delete":
		return GameI18n.ui("reward", "REWARD_BONUS_DELETE_NAME", "一次删卡") if _entry_bonus(e) else GameI18n.ui("reward", "REWARD_DELETE_NAME", "删除卡组中的一张卡")
	if k == "core":
		return GameI18n.ui("reward", "REWARD_CORE_NAME", "核心")
	# R467：传说卡是**固定单张**，列表里别写成「三选一」
	if k == "cards" and bool(e.get("legendary", false)):
		var lc: Array = e.get("candidates", [])
		if not lc.is_empty():
			var lcard: CardData = _repo_cards.get_card(int(lc[0]))
			if lcard != null:
				return GameI18n.ui("reward", "REWARD_LEGENDARY_CARD_NAME", "传说卡「%s」") % GameI18n.card_name(lcard.id, lcard.card_name)
		return GameI18n.ui("reward", "REWARD_LEGENDARY_CARD_FALLBACK", "传说卡")
	# R532：追加奖励与普通奖励**同名**，靠分隔带 + 说明行区分（用户口径：不再写「额外」）
	return GameI18n.ui("reward", "REWARD_CARD_GROUP_NAME", "卡牌奖励（三选一）")


func _entry_tag(e: Dictionary) -> String:
	var k := str(e.get("kind", ""))
	# R531：追加奖励里「卡牌组 / 删卡 / 道具」这三种和普通奖励走**同一套 kind**，
	# 说明必须按「这是额外送的那一份」重写 —— 否则两行文字一模一样，
	# 玩家会以为是重复条目（出图核验过：加分隔带之后仍然分不清）。
	if _entry_bonus(e):
		if k == RunState.BONUS_CARDS:
			return GameI18n.ui("reward", "REWARD_BONUS_CARD_GROUP_TAG", "一组三选一 · %s") % CardReward.type_label(str(e.get("type", "normal")))
		if k == RunState.BONUS_DELETE:
			return GameI18n.ui("reward", "REWARD_BONUS_DELETE_TAG", "挑一张卡组里的卡永久移除")
		if k == RunState.BONUS_RELIC:
			var rb: RelicData = _repo_relics.get_relic(int(e.get("id", 0)))
			return (GameI18n.ui("reward", "REWARD_BONUS_RELIC_TAG", "掉落 · %s") % rb.tag_line()) if rb != null else GameI18n.ui("reward", "REWARD_BONUS_RELIC_FALLBACK_TAG", "掉落 · 道具")
	# R694：工具掉落的说明行 —— 顺带把「怎么用」写在标签里（放置型拖到格子 / 使用型轻点），
	# 玩家在列表页就能知道拿到的这一件是哪种，不用点进详情。
	if k == "tool":
		var td_t: TrapData = _tool_of(e)
		if td_t != null and td_t.is_usable():
			return GameI18n.ui("reward", "REWARD_TOOL_TAG_USE", "战斗掉落 · 使用型（轻点即用）")
		return GameI18n.ui("reward", "REWARD_TOOL_TAG_PLACE", "战斗掉落 · 放置型（拖到战场空格）")
	if k == "relic":
		var r: RelicData = _repo_relics.get_relic(int(e.get("id", 0)))
		if r == null:
			return GameI18n.ui("reward", "REWARD_RELIC_FALLBACK_NAME", "奖励道具")
		return r.tag_line()
	if k == "relic_or_key":
		return GameI18n.ui("reward", "REWARD_BIG_CHEST_TAG", "大宝箱 · 奖励道具或信物二选一")
	if k == RunState.BONUS_GOLD:
		return GameI18n.ui("reward", "REWARD_GOLD_DIRECT_TAG", "直接进钱袋")
	if k == RunState.BONUS_HP:
		return GameI18n.ui("reward", "REWARD_HP_DIRECT_TAG", "生命上限与当前生命一起 +%d") % int(e.get("hp", RunState.BONUS_HP_GAIN))
	if k == "deck_delete":
		return GameI18n.ui("reward", "REWARD_DELETE_TAG", "卡组操作 · 点它领下，随后挑一张永久删除")
	if k == "core":
		var d := int(e.get("dmg", 0))
		if d > 0:
			# 兑换完之后这条要能读出「献祭了谁、附到什么上」，不然置灰得莫名其妙
			return GameI18n.ui("reward", "REWARD_CORE_SETTLED_TAG", "已献祭「%s」→「%s」伤害 +%d") % [
					str(e.get("src_name", "")), str(e.get("dst_name", "")), d]
		return GameI18n.ui("reward", "REWARD_CORE_DESCRIPTION", "献祭一张伤害技能牌 · 把它的第一段伤害变成另一张的附魔（用掉即失效）")
	return GameI18n.ui("reward", "REWARD_CARD_GROUP_TAG", "卡牌奖励 · %s") % CardReward.type_label(str(e.get("type", "normal")))


func _entry_color(e: Dictionary) -> Color:
	var k := str(e.get("kind", ""))
	# R694：工具条目用那件工具自己的语义色（与战斗工具栏 / 商店格同一个口）。
	if k == "tool":
		return TrapArt.color_of(int(e.get("id", 0)))
	if k == "relic":
		var r: RelicData = _repo_relics.get_relic(int(e.get("id", 0)))
		if r != null:
			return r.badge_color()
	if k == RunState.BONUS_GOLD:
		return Color("c9a227")     # 金币 —— 金
	if k == RunState.BONUS_HP:
		return Color("c0392b")     # 最大生命 —— 生命红
	if k == "deck_delete":
		return Color("6f86b8")     # 月亮的凉色，和卡牌/道具两条都区分得开
	if k == "core":
		return Color("d06be0")     # 与「契约核心」附魔同一个紫（CORE_ENCHANT_ID 的 col）
	return UiTheme.ACCENT_GOLD


func _entry_name_color(e: Dictionary, base: Color) -> Color:
	## R343：条目名字色 —— 传奇道具走金橙（`RelicData.name_color`），其余保持调用方原色。
	## 界面里**不许**自己判 `tier == 传奇` 挑色，档位色的唯一口在数据层。
	if str(e.get("kind", "")) != "relic":
		return base
	var r: RelicData = _repo_relics.get_relic(int(e.get("id", 0)))
	return r.name_color(base) if r != null else base


func _state_label(e: Dictionary) -> String:
	var st := str(e.get("state", RunState.REWARD_PENDING))
	# 核心不是「领下就进栏」，它要进去选两张卡 —— 「待领」会让人以为点一下就完事
	if st == RunState.REWARD_PENDING and str(e.get("kind", "")) == "core":
		return GameI18n.ui("reward", "REWARD_STATE_PENDING_CORE", "待兑换")
	match st:
		RunState.REWARD_CLAIMED:
			return GameI18n.ui("reward", "REWARD_STATE_CLAIMED", "已领取")
		RunState.REWARD_SKIPPED:
			return GameI18n.ui("reward", "REWARD_STATE_SKIPPED", "已放弃")
	return GameI18n.ui("reward", "REWARD_STATE_PENDING", "待领")


func _settled(e: Dictionary) -> bool:
	return str(e.get("state", RunState.REWARD_PENDING)) != RunState.REWARD_PENDING


func _relic_desc_text(e: Dictionary) -> String:
	# R694：工具掉落复用这个详情页 —— 正文就是商店里那份 desc（已按当前语言桥过），
	# 「拖到战场空格上放置 / 轻点即可使用」这半句本来就在句首。
	if str(e.get("kind", "")) == "tool":
		var td: TrapData = _tool_of(e)
		if td == null:
			return GameI18n.ui("reward", "REWARD_TOOL_DESC_MISSING", "（这件工具的说明缺失）")
		return td.desc
	var r: RelicData = _repo_relics.get_relic(int(e.get("id", 0)))
	if r == null:
		return GameI18n.ui("reward", "REWARD_RELIC_DESC_MISSING", "（这件道具的说明缺失）")
	var note := RunState.relic_state_note(r.id)
	return r.desc_display() if note == "" else GameI18n.ui("reward", "REWARD_RELIC_DESC_WITH_STATE", "%s  （%s）") % [r.desc_display(), note]


func _tool_of(e: Dictionary) -> TrapData:
	## R694：工具条目的数据（名字 / 说明都已按当前语言桥过）。
	## 懒加载一次就缓存 —— 列表里每行每帧都会问，`TrapRepo.load_json()` 是读文件的。
	if _repo_traps == null:
		_repo_traps = TrapRepo.load_json()
	return _repo_traps.get_trap(int(e.get("id", 0)))


func _wrap(text: String, max_w: float, size: int) -> Array[String]:
	## 中文友好的字符级换行（共享实现见 CardFace.wrap_text）。
	return CardFace.wrap_text(_font, text, max_w, size)


# ------------------------------------------------------------ 动作（唯一口）

func _claim_entry(i: int) -> void:
	if i < 0 or i >= RunState.pending_rewards.size():
		return
	var was_milk := _is_milk_entry(i)
	if not RunState.claim_pending_reward(i):
		return
	_save_reward_checkpoint()   # R825：成交当刻写盘；后续牛奶 / 鸭血分支 return 也不会漏
	_view = VIEW_LIST
	_scroll = 0.0
	# R323（用户口径）：牛奶附完魔，**把两张卡摆出来、用动画把标志贴上去** ——
	# 原来两张卡当场被默默改掉，玩家根本不知道附了什么。
	if was_milk and not RunState.milk_anim.is_empty():
		_open_enchant_view()
		return
	# R636（用户口径「鸭血应该在领取时立即结算，而不是等奖励界面关闭」）：
	# 领到鸭血 → **就在这一下**摊开卡组选卡。旧路是「领下 → 等本批奖励都处理完 →
	# 关界面 → 跳 deck_edit」，玩家看到的就是「拿了鸭血没反应，关了界面才选」。
	if (RunState.pending_relic == RunState.DUCK_BLOOD_RELIC_ID
			and not RunState.deck_ids.is_empty()):
		_dup_sel.clear()
		_open_dup_view()
		return
	_root.queue_redraw()
	# R216：即时道具（鸭血 / 源数之力 / 失忆药水）领完**立刻**去选卡 ——
	# 旧版要玩家先关掉本界面、回到地图 `_ready` 才跳，表现就是「拿了鸭血没反应」。
	_route_if_waiting_pick()


func _is_milk_entry(i: int) -> bool:
	## 这条待领奖励是不是「牛奶 6028」。（牛奶也可能从陶罐里掉出来，所以按 id 判，
	## 不按来源判。）
	if i < 0 or i >= RunState.pending_rewards.size():
		return false
	var e: Dictionary = RunState.pending_rewards[i]
	return str(e.get("kind", "")) == "relic" \
			and int(e.get("id", -1)) == RunState.MILK_RELIC_ID


func _open_enchant_view() -> void:
	## R323：把 `RunState.milk_anim` 里那两张卡做成**卡面副本**（数值已烤上附魔），
	## 然后逐张播放「附魔标志从上方落下 → 印在费用正下方」的动画。
	## ⚠️ 副本上的 `enchant` 先清空 —— 静态标记由动画接管，否则会先出现一次再被贴一次。
	_ench_cards = []
	_ench_ids = []
	for it: Dictionary in RunState.milk_anim:
		var base: CardData = _repo_cards.get_card(int(it.get("card_id", 0)))
		var eid := str(it.get("ench", ""))
		if base == null or eid == "":
			continue
		var c := CardData.from_dict(base.to_dict())
		RunState._apply_mod(c, RunState.enchant_mod(eid))
		c.enchant = ""            # 静态标记交给动画画
		_ench_cards.append(c)
		_ench_ids.append(eid)
	if _ench_cards.is_empty():
		_root.queue_redraw()
		return
	# 正常路径是从「领取」进来的（面板本来就开着）；出图 / 演示路径是直接调这里，
	# 所以缺一次「真正打开」的登记（否则 `_on_draw` 开头的 `if not _open` 会直接吞掉）。
	if not _open:
		_open = true
		UiGate.push(GATE_ID)
		_root.visible = true
		UiPop.play(_root, 1.0)
	_view = VIEW_ENCHANT
	_ench_t0 = Time.get_ticks_msec()
	_root.queue_redraw()


func _close_enchant_view() -> void:
	RunState.milk_anim = []
	_ench_cards = []
	_ench_ids = []
	_view = VIEW_LIST
	_ench_t0 = 0
	_root.queue_redraw()


func _route_if_waiting_pick() -> void:
	## 领取后立刻结算的唯一出口 —— 单条领取与「一键领取」共用（后者也要能立刻跳）。
	var target := route_target_after_pick()
	if target != "":
		_settle_then_route(target)


static func route_target_after_pick() -> String:
	## 领取之后是否要立刻转去选卡页（"" = 不用）。判据只有 `RunState` 一个口。
	## R340（用户报「打完 Boss 拿完道具直接进二层、没拿卡牌奖励」）：
	## **本批奖励还没处理完时一律不跳走。**
	## 旧逻辑是「一领到即时道具（鸭血 6024 / 源数之力 6002 / 失忆药水 6004）就立刻转
	## `deck_edit`」，转之前会调宿主 `battle_scene._settle_before_pick()`，而那里在
	## Boss 通关（`_run_next_layer > 0`）时当场 `advance_layer()` —— 于是卡牌三选一
	## 还没展示，人已经在下一层了，条目还躺在队列里没人再弹。
	## 现在：先让玩家把这一批领完 / 选完，`pending_relic` 留在 `RunState` 里，
	## 由下一次 `waiting_pick_scene()` 接住（`map_scene._ready` 与 `curtain._leave`
	## 两个入口都查它），跳转时机就落在「本批真正结束之后」。
	if RunState.pending_reward_count() > 0:
		return ""
	return RunState.waiting_pick_scene()


func _settle_then_route(target: String) -> void:
	## 先让宿主收尾 → 关界面 → 换场景。
	if on_before_pick.is_valid():
		on_before_pick.call()
	_closing_to_route = true    # R389：转场关闭 → 不惊动 on_closed
	close()
	_closing_to_route = false
	if route_fn.is_valid():
		route_fn.call(target)      # 烟测：只记录目标，不真换场景
	else:
		SceneFx.goto(target)


func _leave_entry() -> void:
	## R695：详情页原来的「放弃这件」→ **返回列表**（用户口径「不需要专门点放弃」）。
	## ⚠️ 这里**不碰任何数据**：条目仍是 pending，关掉界面也还在，
	##    走到下一个未探索的格子之前都能从「✦ 待领奖励 N」回来领。
	_back_to_list()


func _resolve_unusable(i: int) -> void:
	## 极少数「这条奖励此刻没有任何可执行内容」的兜底（卡组一张能删的都没有 /
	## 凑不出一对核心）—— 那是**数据层**的事，仍然真的了结掉，不是「返回」。
	## ⚠️ 与 `_leave_entry()` 的区别就在这一层：那个是玩家想看别的，这个是没有内容可做。
	if i < 0 or i >= RunState.pending_rewards.size():
		return
	if not RunState.skip_pending_reward(i):
		return
	_save_reward_checkpoint()
	_view = VIEW_LIST
	_scroll = 0.0
	_root.queue_redraw()


func _claim_key_choice(take_key: bool) -> void:
	## R543：二选一领取（点选项卡片）。
	if not RunState.claim_key_choice(_sel, take_key):
		return
	_save_reward_checkpoint()
	_view = VIEW_LIST
	_scroll = 0.0
	_root.queue_redraw()
	_route_if_waiting_pick()


func _pick_card(i: int, card_id: int) -> void:
	## 卡牌三选一：选中即入卡组 + 该条置灰。
	if i < 0 or i >= RunState.pending_rewards.size():
		return
	if not RunState.pick_pending_card(i, card_id):
		return
	_save_reward_checkpoint()
	_view = VIEW_LIST
	_scroll = 0.0
	_pick_sel = -1
	_root.queue_redraw()


func is_deck_delete_open(i: int) -> bool:
	## R414：第 i 条删卡奖励**此刻是不是已经摊开在卡组视图上** ——
	## AI 桥 / 自动化判断「该列 `rw`（打开卡组）还是列 `rd`（点哪张删）」的唯一口。
	## 外面不许去猜 `_view` 的数值，那等于把界面的枚举抄一遍。
	return is_open() and _view == VIEW_DECK and _sel == i


func _open_entry(i: int) -> void:
	if i < 0 or i >= RunState.pending_rewards.size():
		return
	_sel = i
	var e: Dictionary = RunState.pending_rewards[i]
	var k := str(e.get("kind", ""))
	# R398：删卡奖励**就地选卡**（旧版是「领下 → 等本批结束 → 跳 deck_edit」，
	# 用户报「月亮的效果生效后没有立即进入选卡过程，而是在奖励界面结束后才选卡」）。
	if k == "deck_delete":
		if _settled(e):
			return
		# R414：卡组里**一张能删的都没有**（极端情况：全是带锁的卡）→ 别把人关进一个
		# 点什么都不动的卡组页。这条确实没有内容可执行，直接了结（不是「返回」）。
		if not RunState.has_deletable_deck_card():
			_resolve_unusable(i)
			return
		_view = VIEW_DECK
		_scroll = 0.0
		_deck_hover = -1
		_root.queue_redraw()
		return
	if k == "core":
		if _settled(e):
			return
		# 卡组中途变了（读档 / 别的来源删过卡）→ 凑不出一对时别把人关进空页面，
		# 直接了结这一条（道具还在，下一场战斗后还能再触发）。
		if not _core_open_stage(0):
			_resolve_unusable(i)
			return
		_view = VIEW_CORE
		_root.queue_redraw()
		return
	# R535（用户报「HP＋7 实际上无法领取」）：金币 / 最大生命是**直接到账**条目 ——
	# `candidates` 本来就是空的。旧版没有这一支，它们掉进下面的 `else` 进了三选一，
	# 摊开的是一个空页面：没有卡可点、「确认选择这张」永远置灰，只剩「放弃这组」能用。
	# 现在点开 = 当场入账，与 `_entry_tag()` 里「直接进钱袋」是同一个口径。
	if RunState.is_direct_reward(k):
		if not _settled(e):
			_claim_entry(i)
		return
	if k == "relic_or_key":
		_view = VIEW_KEY_CHOICE
		_scroll = 0.0
		_root.queue_redraw()
		return
	# R636：鸭血领过之后回到列表，再点这一条要能**重新摊开**选卡
	#（条目已置为已领，但 `pending_relic` 还在 —— 复制还没落账）。
	if (k == "relic" and int(e.get("id", 0)) == RunState.DUCK_BLOOD_RELIC_ID
			and RunState.pending_relic == RunState.DUCK_BLOOD_RELIC_ID):
		if RunState.deck_ids.is_empty():
			return
		_open_dup_view()
		return
	if k == "relic" or k == "tool":
		# R694：工具走同一个详情页（标题 + 图标 + 完整说明 + 领取 / 放弃）。
		_view = VIEW_RELIC
	else:
		_view = VIEW_CARDS
		# R467：传说卡（洞穴的「枭熊」）进来时播一次揭示动画 —— 这里只记起点，
		# 逐帧重绘由 `_process` 按住（播完就停，不长占 CPU）。
		_legend_t = Time.get_ticks_msec() if bool(e.get("legendary", false)) else -1
	_scroll = 0.0
	_hover_card = -1
	_pick_sel = -1
	_root.queue_redraw()


func _reset_core() -> void:
	## R458：核心视图的状态一次性收干净（换条 / 关窗 / 结算完都要走这里）。
	_core_grid = []
	_core_stage = 0
	_core_src_idx = -1
	_core_hover = -1


func _back_to_list() -> void:
	_view = VIEW_LIST
	_scroll = 0.0
	_hover_card = -1
	_pick_sel = -1
	_reset_core()
	_root.queue_redraw()


func _open_dup_view() -> void:
	## R636：鸭血 —— 就地摊开卡组选卡（最多 `RunState.DUCK_BLOOD_MAX` 张）。
	## ⚠️ **不清 `_dup_sel`**：从视图里「返回列表」再点开时，选过的两张要还在
	##    （玩家只是回去看了一眼别的奖励，不该把选择丢掉）。清空只发生在
	##    「领取到鸭血的那一下」与「落账 / 关窗」两处。
	_view = VIEW_DUP
	_scroll = 0.0
	_deck_hover = -1
	_root.queue_redraw()


func _dup_toggle(di: int) -> void:
	## 点一张卡：已选 → 取消；没满 → 选中；已满 → **替换最早选的那张**
	## （与 `deck_edit_scene` 的多选口径一致：玩家点第三张的意图是「我改主意了」，
	## 静默忽略最让人困惑）。
	if di < 0 or di >= RunState.deck_ids.size():
		return
	var at := _dup_sel.find(di)
	if at >= 0:
		_dup_sel.remove_at(at)
	else:
		_dup_sel.append(di)
		while _dup_sel.size() > RunState.DUCK_BLOOD_MAX:
			_dup_sel.remove_at(0)
	_root.queue_redraw()


func _dup_confirm() -> void:
	## 落账唯一口：`RunState.duplicate_deck_cards()` —— 与 `deck_edit_scene` 同一个，
	## 所以「完整复制附魔」的规则只有一份，界面不许自己拼卡组。
	var res := RunState.duplicate_deck_cards(_repo_cards, _dup_sel)
	_save_reward_checkpoint()   # 复制结果与 pending_relic 的清理一起落盘
	var nms: Array[String] = []
	for it: Dictionary in res.get("copied", []):
		nms.append(str(it["name"]))
	if nms.is_empty():
		UiToast.toast(GameI18n.ui("reward", "REWARD_DUCK_BLOOD_NO_COPY", "鸭血：没有复制任何卡（卡组不变）"))
	else:
		UiToast.toast(GameI18n.ui("reward", "REWARD_DUCK_BLOOD_COPIED", "鸭血：复制了「%s」各一份") % "、".join(nms))
	_dup_sel.clear()
	_view = VIEW_LIST
	_scroll = 0.0
	_deck_hover = -1
	_root.queue_redraw()


# ------------------------------------------------------------ 绘制

func _on_draw() -> void:
	if not _open:
		return
	_root.draw_rect(Rect2(Vector2.ZERO, _vs()), Color(0, 0, 0, 0.45), true)
	_mention_hits = []   # 每帧重建（命中表由绘制过程自己填）
	match _view:
		VIEW_RELIC:
			_draw_relic()
		VIEW_KEY_CHOICE:
			_draw_key_choice()
		VIEW_CARDS:
			_draw_cards()
		VIEW_ENCHANT:
			_draw_enchant()
		VIEW_DECK:
			_draw_deck()
		VIEW_CORE:
			_draw_core()
		VIEW_VIEWER:
			_draw_deck_viewer()
		VIEW_DUP:
			_draw_dup()
		_:
			_draw_list()
	_draw_mention_tip()   # R168：悬浮件画在最后（压在所有内容之上）


func _draw_panel_box(r: Rect2) -> void:
	## R191：羊皮卷底（九宫格自适应，**无边框** —— 用户口径「换成羊皮卷风格的底」）。
	UiTheme.draw_scroll_bg(_root, r)


# ------------------------------------------------------------ R500 卡片化列表
## 参考风格（店长给的公会列表截图）：奶油底上的**白色圆角卡片**、
## 左侧来源色纹章、右侧**绿色主按钮**。几何一律不动（`_row_rect` /
## 各 `_btn_*_rect` 仍是命中唯一口），只换皮。
const ROW_CARD_BG := Color("faf7ef")        ## 卡片底（奶油白）
const ROW_CARD_BG_HOT := Color("fffdf6")    ## 悬停时再亮一档
const ROW_CARD_LINE := Color("ddd3bd")      ## 卡片细边（暖灰金）
const ROW_TITLE := Color("4a3b28")          ## 条目名（深棕）
const ROW_TAG := Color("8a7b62")            ## 条目说明（棕灰）
const BTN_GREEN := Color("4c9a52")          ## 主按钮绿
const BTN_GREEN_DARK := Color("357a3c")     ## 描边 / 压底
const BTN_GREEN_LIT := Color("8fd694")      ## 顶部高光
const BTN_PAPER := Color("e8e0cd")          ## 次按钮米白
const BTN_PAPER_LINE := Color("cfc3a8")
# R502：店长指定的 GPT 参考稿 —— 奶油金边主框、棕色题签、青色效果标签、胶囊按钮。
const REWARD_PAPER := Color("f3eee2")
const REWARD_DETAIL := Color("faf7ef")
const REWARD_GOLD_LINE := Color("cbb47e")
const REWARD_INNER_LINE := Color("fffaf0")
const REWARD_RIBBON := Color("b29a63")
const REWARD_TEAL := Color("65aaa3")
const REWARD_TEXT := Color("514735")
## R1062（店长：点选卡牌后「确认选择这张」不够明显，疑为颜色问题）：
## 选卡页可点的主按钮改蜜金实底，与米白纸底按钮分开；已点选的卡另加一圈金环。
const CONFIRM_GOLD_BG := Color("f5b83d")
const CONFIRM_GOLD_LINE := Color("8a4e12")
const CONFIRM_GOLD_INK := Color("452608")
const PICK_RING := Color("f2a91f")

## R501：素材改从图生图里切（`art_src/2026-11-02_奖励页UI/process.py` 生成）。
## 卡片 / 按钮走 StyleBoxTexture 九宫格，纹章 = 来源色盾形底 + 金边框架。
const TEX_CARD := preload("res://assets/ui/reward_card.png")
const TEX_BTN_GREEN := preload("res://assets/ui/reward_btn_green.png")
const TEX_BTN_DISABLED := preload("res://assets/ui/reward_btn_disabled.png")
const TEX_SHIELD := preload("res://assets/ui/reward_shield_frame.png")
## R505：顶部红棕紫渐变横幅带（图生图生成，下缘斜切），贴满画面顶部。
const TEX_BANNER_TOP := preload("res://assets/ui/reward_banner_top.png")
var _sb_card: StyleBoxTexture
var _sb_btn: StyleBoxTexture
var _sb_btn_dis: StyleBoxTexture


func _tex_sb(tex: Texture2D, margin: float) -> StyleBoxTexture:
	var sb := StyleBoxTexture.new()
	sb.texture = tex
	sb.set_texture_margin_all(margin)
	return sb


func _round_box(r: Rect2, radius: float, bg: Color, line: Color,
		shadow := true, bw := 1) -> void:
	## 圆角卡片底。StyleBoxFlat 走引擎自己的九宫格，圆角与投影都比手画多边形干净。
	## `bw`：描边宽度（R755 加，换装卡悬停时要 2px 才看得出来）。
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(radius))
	if line.a > 0.0:
		sb.set_border_width_all(bw)
		sb.border_color = line
	if shadow:
		sb.shadow_color = Color(0.18, 0.13, 0.05, 0.18)
		sb.shadow_size = 5
		sb.shadow_offset = Vector2(0, 2)
	_root.draw_style_box(sb, r)


func _paper_panel(r: Rect2) -> void:
	## R502：参考稿的主框不是烧焦卷轴，而是奶油纸面 + 细金边 + 内白边。
	_round_box(r, 26.0, REWARD_PAPER, REWARD_GOLD_LINE, true)
	_round_box(r.grow(-6.0), 21.0, Color(1, 1, 1, 0), REWARD_INNER_LINE, false)
	# R503：纸面加一层**极淡的纹样**（细金斜纹 + 四角淡花叶），让底子不显得死板，
	# 但透明度压到 0.05~0.12，绝不抢卡片和文字的主体。仅装饰，无信息。
	_draw_paper_motif(r)


func _draw_vignette(vs: Vector2) -> void:
	## R505：整屏羊皮纸上的一圈极淡暗角（参考图边缘偏深、中心偏亮的旧纸感）。
	## 用四边各 3 层递减透明的细带逼近柔和渐变，透明度很低，不压任何文字。
	var base := Color(0.55, 0.42, 0.26)
	var bw := vs.x * 0.20
	var bh := vs.y * 0.18
	for k in 3:
		var col := Color(base.r, base.g, base.b, 0.06 * (1.0 - k * 0.28))
		var w := bw * (1.0 - k * 0.30)
		var h := bh * (1.0 - k * 0.30)
		_root.draw_rect(Rect2(0, 0, vs.x, h), col, true)
		_root.draw_rect(Rect2(0, vs.y - h, vs.x, h), col, true)
		_root.draw_rect(Rect2(0, 0, w, vs.y), col, true)
		_root.draw_rect(Rect2(vs.x - w, 0, w, vs.y), col, true)


func _draw_paper_motif(r: Rect2) -> void:
	## R503：面板纸面上的淡纹样。① 斜向细线阵列（模拟纸纤维 / 织物），
	## ② 四角淡花叶（呼应宫廷花边但不压主体）。全部用金线色低透明度。
	var ink := REWARD_GOLD_LINE
	var inner := r.grow(-30.0)
	# ① 斜向细纹：左上→右下，间距 26px，只画在面板内侧，避开边缘金边。
	var step := 26.0
	var a := ink
	a = Color(ink.r, ink.g, ink.b, 0.09)
	var diag := inner.size.x + inner.size.y
	var n: int = int(diag / step) + 1
	for i in n:
		var off := i * step
		var p0 := inner.position + Vector2(off, 0)
		var p1 := inner.position + Vector2(0, off)
		# 只保留落在 inner 内的线段（斜线穿面板对角）
		if off <= inner.size.y:
			_root.draw_line(p0, inner.position + Vector2(0, off), a, 1.0, true)
		if off <= inner.size.x and off > 0:
			_root.draw_line(inner.position + Vector2(off, 0),
					inner.position + Vector2(off, inner.size.y), a, 1.0, true)
	# ② 四角淡花叶：小号，只做角落点缀。
	var b := Color(ink.r, ink.g, ink.b, 0.20)
	for cx: float in [inner.position.x + 46.0, inner.end.x - 46.0]:
		for cy: float in [inner.position.y + 40.0, inner.end.y - 40.0]:
			var dx := 1.0 if cx < r.get_center().x else -1.0
			var dy := 1.0 if cy < r.get_center().y else -1.0
			_draw_corner_sprig(Vector2(cx, cy), dx, dy, b)


func _draw_corner_sprig(c: Vector2, dx: float, dy: float, col: Color) -> void:
	## R503：角落的单支淡花叶（三片小叶 + 一短茎），尺寸小、透明度低，只作点缀。
	var stem := PackedVector2Array([
		c, c + Vector2(dx * 10, dy * -6), c + Vector2(dx * 20, dy * -10)])
	_root.draw_polyline(stem, col, 1.0, true)
	for j in 3:
		var p := c + Vector2(dx * (6.0 + j * 6.0), dy * (-3.0 - j * 2.0))
		var leaf := PackedVector2Array([
			p + Vector2(-dx * 2, 0),
			p + Vector2(dx * 3, dy * -7),
			p + Vector2(dx * 7, dy * -3),
			p + Vector2(dx * 3, dy * 1)])
		_root.draw_colored_polygon(leaf, col)


func _draw_ornament(center: Vector2, flip := 1.0) -> void:
	## 参考稿顶部 / 边角的金色花叶。只作装饰，不占用任何信息通道。
	var col := Color(REWARD_GOLD_LINE.r, REWARD_GOLD_LINE.g, REWARD_GOLD_LINE.b, 0.78)
	for side: float in [-1.0, 1.0]:
		var stem := PackedVector2Array([
				center + Vector2(0, 8) * flip,
				center + Vector2(side * 13, -4) * flip,
				center + Vector2(side * 29, -10) * flip,
				center + Vector2(side * 45, -8) * flip])
		_root.draw_polyline(stem, col, 1.2, true)
		for j in 3:
			var p := center + Vector2(side * (13.0 + j * 12.0), -4.0 - j * 2.0) * flip
			var leaf := PackedVector2Array([
					p + Vector2(-side * 2, 0) * flip,
					p + Vector2(side * 3, -8) * flip,
					p + Vector2(side * 8, -4) * flip,
					p + Vector2(side * 3, 1) * flip])
			_root.draw_colored_polygon(leaf, Color(col.r, col.g, col.b, 0.40))
	var diamond := PackedVector2Array([
			center + Vector2(0, -15) * flip, center + Vector2(6, -6) * flip,
			center + Vector2(0, 3) * flip, center + Vector2(-6, -6) * flip])
	_root.draw_colored_polygon(diamond, Color(col.r, col.g, col.b, 0.52))


func _deck_icon(center: Vector2, s := 1.0) -> void:
	## 两张叠放的小卡牌，替代依赖字体字库的符号图标。
	var back := Rect2(center + Vector2(-10, -12) * s, Vector2(15, 22) * s)
	var front := Rect2(center + Vector2(-2, -10) * s, Vector2(15, 22) * s)
	_round_box(back, 2.0 * s, Color("85775d"), Color("6e6049"), false)
	_round_box(front, 2.0 * s, Color("f8f3e7"), Color("8c7c5d"), false)
	_root.draw_line(front.position + Vector2(4, 5) * s,
			front.position + Vector2(11, 5) * s, REWARD_GOLD_LINE, maxf(1.0, s), true)


func _capsule_btn(r: Rect2, text: String, primary: bool, disabled: bool) -> void:
	## R502：底部按钮统一为参考稿的圆头胶囊；主按钮只用绿色表达「确认」。
	var bg := Color("5bb873") if primary else Color("faf8f1")
	var line := Color("48985b") if primary else Color("d4cbb8")
	var fg := Color("ffffff") if primary else REWARD_TEXT
	if disabled:
		bg = Color("e2e0d8")
		line = Color("ccc8bc")
		fg = Color("969288")
	_round_box(r, r.size.y * 0.5, bg, line, true)
	if primary and not disabled:
		_root.draw_line(r.position + Vector2(r.size.y * 0.48, 3.0),
				Vector2(r.end.x - r.size.y * 0.48, r.position.y + 3.0),
				Color(1, 1, 1, 0.30), 1.2, true)
	var fs := UiTheme.FS_SUBHEAD if primary and r.size.x >= 220.0 else UiTheme.FS_BODY
	var shift := 0.0
	if text == "卡组" and r.size.x >= 160.0:
		shift = 12.0
		_deck_icon(r.get_center() + Vector2(-42, 0), 0.86)
	_root.draw_string(_font_bold, r.position + Vector2(shift, r.size.y / 2.0 + fs * 0.36),
			text, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, fs, fg)


func _green_btn(r: Rect2, text: String, disabled := false, lit := false) -> void:
	## R501：绿色斜切按钮贴图。**整张拉伸，不用九宫格** —— 行内按钮只有 36px 高，
	## 九宫格上下边距加起来就超过它，角块被压成梯形（出图实测）；斜切角与高光
	## 横跨整个角块，也没法靠缩小边距救。禁用 = 同形的去饱和版，位置不跳。
	_root.draw_texture_rect(TEX_BTN_DISABLED if disabled else TEX_BTN_GREEN, r, false)
	_root.draw_string(_font_bold,
			r.position + Vector2(0, r.size.y / 2.0 + 6.0), text,
			HORIZONTAL_ALIGNMENT_CENTER, r.size.x, UiTheme.FS_BODY,
			Color("5f5a4e") if disabled else Color("ffffff"))


func _row_badge(center: Vector2, col: Color) -> void:
	## R501：来源纹章 = 来源色盾形底 + 金边框架贴图。
	## 金边是素材里抠出来的（内部掏空），底色仍走 `_entry_color` 唯一口，
	## 所以道具稀有度色、核心紫、删卡蓝这些区分全都保留。
	var fw := 58.0
	var fh := fw * 190.0 / 146.0
	var fr := Rect2(center - Vector2(fw * 0.5, fh * 0.5), Vector2(fw, fh))
	var pts := PackedVector2Array()
	for p in [Vector2(0.13, 0.18), Vector2(0.5, 0.10), Vector2(0.87, 0.18),
			Vector2(0.84, 0.60), Vector2(0.5, 0.92), Vector2(0.16, 0.60)]:
		pts.append(fr.position + Vector2(p.x * fw, p.y * fh))
	_root.draw_colored_polygon(pts, col.darkened(0.22))
	_root.draw_texture_rect(TEX_SHIELD, fr, false)


func _draw_list() -> void:
	var r := _panel_rect()
	_draw_panel_box(r)
	var total := RunState.pending_rewards.size()
	var pend := RunState.pending_reward_count()
	_root.draw_string(_font_bold, Vector2(r.position.x + PAD, r.position.y + 60),
			GameI18n.ui("reward", "REWARD_LIST_TITLE", "✦ 获得奖励"), HORIZONTAL_ALIGNMENT_LEFT, 400, UiTheme.FS_HEADING, UiTheme.INK_900)
	_root.draw_string(_font, Vector2(r.position.x + 250, r.position.y + 58),
			GameI18n.ui("reward", "REWARD_LIST_SUMMARY", "共 %d 件 · 待领 %d 件　（点任意一条查看详情）") % [total, pend],
			HORIZONTAL_ALIGNMENT_LEFT, PANEL_W - 300, UiTheme.FS_BODY, UiTheme.INK_600)

	# 条目列表
	var view_h := PANEL_H - HEAD_H - FOOT_H
	for i in total:
		var rr := _row_rect(i)
		if rr.end.y < r.position.y + HEAD_H - ROW_GAP:
			continue
		if rr.position.y > r.position.y + HEAD_H + view_h:
			break
		if _entry_bonus(RunState.pending_rewards[i]):
			var bhy := rr.position.y - BONUS_HEAD_H
			# 分隔带整个落在可视区里才画（滚到一半时不画 —— 免得糊在标题行上）
			if bhy >= r.position.y + HEAD_H - 1.0:
				_draw_bonus_head(bhy, r)
		_draw_row(i, rr)

	# 底部按钮
	var done := _btn_done_rect()
	var all := _btn_claim_all_rect()
	var any_relic := false
	for e: Dictionary in RunState.pending_rewards:
		if str(e.get("kind", "")) == "relic" and not _settled(e):
			any_relic = true
			break
	# R440 暗动力（6054）：卡牌奖励还没拿 → 不许关界面（「完成」同时置灰）。
	var must_pick := RunState.must_take_card_reward()
	if any_relic:
		_draw_btn(all, GameI18n.ui("reward", "REWARD_CLAIM_ALL_RELICS", "领取全部道具"), true, false)
	if must_pick:
		# 这一句优先级最高 —— 它解释「完成」为什么是灰的。
		# ⚠️ 必须**加粗 + 深红 + 垫一层浅底**：卷轴下沿是烧焦的深色渐变，
		#    普通字重的暗红压在上面几乎读不出来（出图实测过一版淡红，直接糊掉）。
		var warn := GameI18n.ui("reward", "REWARD_DARK_POWER_MUST_PICK", "暗动力：必须当场拿取一张卡，不能留到以后领")
		var warn_w := _font_bold.get_string_size(warn, HORIZONTAL_ALIGNMENT_LEFT, -1,
				UiTheme.FS_CAPTION).x
		var wchip := Rect2(Vector2(r.position.x + PAD - 8, done.position.y + 1),
				Vector2(warn_w + 16.0, 22.0))
		_root.draw_rect(wchip, Color("f6e6e0"), true)
		_root.draw_rect(wchip, Color("b03a2e"), false, 1.0)
		_root.draw_string(_font_bold, Vector2(r.position.x + PAD, done.position.y + 16),
				warn, HORIZONTAL_ALIGNMENT_LEFT, 620, UiTheme.FS_CAPTION, Color("8c1a10"))
	elif any_relic:
		_foot_note(r, done.position.y, GameI18n.ui("reward", "REWARD_CLAIM_ALL_NOTE", "「领取全部道具」不碰卡牌与工具奖励 —— 卡牌要自己挑一张"))
	else:
		_foot_note(r, done.position.y,
				GameI18n.ui("reward", "REWARD_MANUAL_PROCESSING_NOTE", "卡牌 / 删卡 / 核心 / 工具奖励要点进去处理；关掉界面不会丢，进下一个新格子前都能回来领") if pend > 0 else GameI18n.ui("reward", "REWARD_ALL_SETTLED_NOTE", "全部奖励都已处理，可以点「完成」"))
	_draw_btn(done, GameI18n.ui("reward", "REWARD_DONE", "完成"), false, must_pick)
	# R463：右上角「卡组」—— 领奖励之前先看一眼这局攒了什么（选卡时最常想翻）
	_draw_btn(_btn_view_deck_rect(r), GameI18n.ui("reward", "REWARD_DECK_BUTTON", "卡组"), false, false)


func _foot_note(r: Rect2, y: float, text: String) -> void:
	## R500：底部说明垫一层浅底 —— 羊皮卷下沿是烧焦的深色渐变，
	## 直接写字（尤其 INK_500 这种弱化色）会糊在焦边上读不出来。
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			UiTheme.FS_CAPTION).x
	var chip := Rect2(Vector2(r.position.x + PAD - 8.0, y + 1.0),
			Vector2(w + 16.0, 22.0))
	_round_box(chip, 6.0, Color("f7f0df"), Color(0, 0, 0, 0), false)
	_root.draw_string(_font, chip.position + Vector2(8.0, 16.0), text,
			HORIZONTAL_ALIGNMENT_LEFT, w + 8.0, UiTheme.FS_CAPTION, Color("6a5a40"))


func _rows_per_page() -> int:
	## R531：预算里先扣掉一段分隔带 —— 有了追加奖励，满屏行数会少一点，
	## 这个函数只用于「一屏大概几行」的估算，宁可估少不估多（估多了会漏画）。
	return maxi(1, int((PANEL_H - HEAD_H - FOOT_H - BONUS_HEAD_H) / (ROW_H + ROW_GAP)))


func _row_rect(i: int) -> Rect2:
	var r := _panel_rect()
	return Rect2(r.position.x + PAD,
			r.position.y + _row_top(i) - _scroll,
			PANEL_W - PAD * 2.0, ROW_H)


static func _entry_bonus(e: Dictionary) -> bool:
	## R531：这条是不是**追加奖励**（精英战随机摇出来的那一项）。
	## 标记由 `RunState.queue_elite_bonus()` 打 —— 界面不许自己按 kind 猜，
	## 因为「删卡 / 卡牌组」这些 kind 普通奖励也在用。
	return bool(e.get("bonus", false))


func _row_top(i: int) -> float:
	## R531：第 i 行**相对面板顶端**的 y（不含滚动量）。
	## ⚠️ 不能再按 `i * (ROW_H + ROW_GAP)` 硬算 —— 追加奖励行上方多一段分隔带，
	##    绘制的可见性判断 / 悬停 / 点击 / 滚动上限全都读这里，否则一出现就整体错位。
	var y := HEAD_H
	var n := RunState.pending_rewards.size()
	for k in clampi(i + 1, 0, n):
		if k > 0:
			y += ROW_H + ROW_GAP
		if _entry_bonus(RunState.pending_rewards[k]):
			y += BONUS_HEAD_H
	return y


func _draw_bonus_head(y: float, r: Rect2) -> void:
	## R531：追加奖励的分隔带（用户口径「专门做一个类似 ----追加奖励---- 的 UI」）。
	## 结构：左右金色细线（粗底 + 亮面两遍，出压印感）+ 中间题签（淡金圆角底 + 深金字
	## + 两端小菱形）+ 底部一层极淡暖光。**纯装饰**，不承载信息 ——
	## 具体领什么由行内的名称与说明给，这里只负责「这一档和上面那些不是一回事」。
	var mid := y + BONUS_HEAD_H * 0.56
	var cx := r.position.x + r.size.x * 0.5
	var text := GameI18n.ui("reward", "REWARD_BONUS_HEADING", "追加奖励")
	var tw := _font_bold.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			UiTheme.FS_SUBHEAD).x
	var chip := Rect2(cx - tw * 0.5 - 24.0, mid - 14.0, tw + 48.0, 28.0)
	# 暖光先铺，题签压在上面
	_root.draw_rect(Rect2(r.position.x + PAD, mid + 8.0,
			r.size.x - PAD * 2.0, 10.0), Color(0.86, 0.70, 0.30, 0.07), true)
	_round_box(chip, 14.0, Color("fbf1d2"), Color("d8b95c"), false)
	for side in [-1.0, 1.0]:
		var x_from := chip.position.x if side < 0.0 else chip.end.x
		var x_to := (r.position.x + PAD) if side < 0.0 else (r.end.x - PAD)
		_root.draw_line(Vector2(x_from, mid), Vector2(x_to, mid),
				Color(0.72, 0.55, 0.18, 0.40), 2.0)
		_root.draw_line(Vector2(x_from, mid), Vector2(x_to, mid),
				Color(0.96, 0.85, 0.56, 0.90), 1.0)
		_draw_diamond(Vector2(x_to, mid), 3.5, Color("c9a227"))
	_draw_diamond(Vector2(chip.position.x + 9.0, mid), 4.0, Color("c9a227"))
	_draw_diamond(Vector2(chip.end.x - 9.0, mid), 4.0, Color("c9a227"))
	_root.draw_string(_font_bold, Vector2(chip.position.x, mid + 6.0), text,
			HORIZONTAL_ALIGNMENT_CENTER, chip.size.x, UiTheme.FS_SUBHEAD,
			Color("7a5a14"))


func _draw_diamond(c: Vector2, s: float, col: Color) -> void:
	## 菱形小饰件（分隔带 / 题签专用）。纯装饰，不参与命中。
	_root.draw_colored_polygon(PackedVector2Array([
			c + Vector2(0.0, -s), c + Vector2(s, 0.0),
			c + Vector2(0.0, s), c + Vector2(-s, 0.0)]), col)


func _draw_row(i: int, rr: Rect2) -> void:
	var e: Dictionary = RunState.pending_rewards[i]
	var settled := _settled(e)
	var hovered := i == _hover_row
	# R501：卡片底换贴图（R500 是程序圆角矩形，质感不够）
	if _sb_card == null:
		_sb_card = _tex_sb(TEX_CARD, 30.0)
	_root.draw_style_box(_sb_card, rr)
	if _entry_bonus(e):
		# R531：追加奖励行 —— 贴图上再压一层淡金底 + 双道金边（外深内亮）。
		# 分隔带已经写明「追加奖励」，行内不再重复写字，免得挤占名称宽度。
		_round_box(rr, 12.0, Color(0.996, 0.953, 0.847, 0.62), Color("d9bb62"), false)
		_round_box(rr.grow(-3.0), 9.0, Color(0, 0, 0, 0),
				Color(0.86, 0.70, 0.30, 0.45), false)
	# 左侧来源纹章（色仍由 `_entry_color` 给，档位色唯一口不变）
	_draw_entry_icon(e, rr.position + Vector2(46.0, ROW_H * 0.5))
	# 名称 + 标签：文字右边界让开右侧按钮，别压上去
	var chip := Rect2(rr.end.x - 124.0, rr.position.y + (ROW_H - 36.0) * 0.5,
			108.0, 36.0)
	var tx := rr.position.x + 86.0
	var tw := chip.position.x - tx - 16.0
	_root.draw_string(_font_bold, Vector2(tx, rr.position.y + 34),
			"「%s」" % _entry_name(e), HORIZONTAL_ALIGNMENT_LEFT, tw,
			UiTheme.FS_SUBHEAD, _entry_name_color(e, ROW_TITLE))
	_root.draw_string(_font, Vector2(tx, rr.position.y + 60),
			_entry_tag(e), HORIZONTAL_ALIGNMENT_LEFT, tw,
			UiTheme.FS_CAPTION, ROW_TAG)
	# 右侧状态按钮：待领 = 绿（看着就像能点），已处理 = 灰
	_green_btn(chip, _state_label(e), settled, hovered and not settled)
	# 已处理 → 整条蒙一层白（置灰）
	if settled:
		_round_box(rr, 12.0, Color(1, 1, 1, 0.58), Color(0, 0, 0, 0), false)


func _enchant_panel_rect() -> Rect2:
	## R323：附魔演示的面板（两张卡并排 + 标题 + 底部提示）。
	var vs := _vs()
	var pw := minf(vs.x - 72.0, 2.0 * CARD_W + 180.0)
	var ph := minf(vs.y - 64.0, CARD_H + 226.0)
	return Rect2(Vector2((vs.x - pw) / 2.0, (vs.y - ph) / 2.0), Vector2(pw, ph))


func _draw_enchant_badge(center: Vector2, r: float, eid: String, alpha: float) -> void:
	## R323：附魔徽章（与卡面 `_draw_enchant_mark` 同一套视觉：深色圆盘 + 种类色环 + 素材图标），
	## 但**透明度 / 半径由动画控制**，所以这里重画一份而不是调卡面那口。
	if r < 2.0 or alpha <= 0.01:
		return
	var col: Color = CardData.enchant_color(eid)
	var disc: Color = col.darkened(0.74)
	disc.a = 0.94 * alpha
	_root.draw_circle(center, r, disc)
	_root.draw_arc(center, r, 0.0, TAU, 28, Color(col.r, col.g, col.b, alpha),
			maxf(1.2, r * 0.20), true)
	var icon: Texture2D = UiAssets.enchant_icon(eid)
	if icon != null:
		var ir := r * 0.86
		_root.draw_texture_rect(icon,
				Rect2(center - Vector2(ir, ir), Vector2(ir, ir) * 2.0), false,
				Color(1, 1, 1, alpha))
	else:
		var fs: int = maxi(8, roundi(r * 1.1))
		_root.draw_string(_font_bold, center + Vector2(-fs * 0.5, fs * 0.38),
				CardData.enchant_name(eid).substr(0, 1),
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, alpha))


func _draw_enchant() -> void:
	## R323（用户口径）：牛奶附魔后**显示这两张卡**，并用动画**把附魔标志贴上**。
	##   · 0 ~ ENCH_CARD_IN：两张卡淡入（微微放大落定）
	##   · 之后每张各来一次「徽章从上方落下 → 印在费用正下方 → 一圈扩散环」
	##   · 全部贴完 → 底部提示「点击任意处继续」
	var vs := _vs()
	var now := Time.get_ticks_msec()
	var el := _ench_pin if _ench_pin >= 0.0 else float(now - _ench_t0)
	_root.draw_rect(Rect2(Vector2.ZERO, vs), Color(0.05, 0.045, 0.08, 0.90), true)
	var pr := _enchant_panel_rect()
	UiTheme.draw_scroll_bg(_root, pr)
	var ink := Color("2f2a20")
	_root.draw_string(_font_bold, Vector2(pr.position.x, pr.position.y + 46),
			GameI18n.ui("reward", "REWARD_MILK_TITLE", "牛奶 —— 随机附魔"), HORIZONTAL_ALIGNMENT_CENTER, pr.size.x,
			UiTheme.FS_HEADING, ink)
	_root.draw_string(_font, Vector2(pr.position.x, pr.position.y + 76),
			GameI18n.ui("reward", "REWARD_MILK_SUBTITLE", "这两张卡被贴上了附魔（数值已经生效）"),
			HORIZONTAL_ALIGNMENT_CENTER, pr.size.x, UiTheme.FS_BODY, UiTheme.INK_600)
	var n := _ench_cards.size()
	var total := n * CARD_W + maxi(0, n - 1) * CARD_GAP
	var x0 := pr.position.x + (pr.size.x - total) / 2.0
	var y0: float = pr.position.y + 112.0
	var card_u := clampf(el / ENCH_CARD_IN, 0.0, 1.0)
	var all_done := true
	for i in n:
		var card: CardData = _ench_cards[i]
		var eid := str(_ench_ids[i])
		var rr := Rect2(x0 + i * (CARD_W + CARD_GAP), y0, CARD_W, CARD_H)
		# 卡面：淡入 + 从 0.94 放大到 1.0（用 draw 的缩放只能靠画两次，这里只做透明度）
		if card_u < 1.0:
			# 未完全淡入：先画一层暗的占位（避免「凭空出现」）
			_root.draw_rect(rr, Color(0.9, 0.88, 0.82, 0.20 * card_u), true)
		CardFace.draw_pick(_root, card, rr, _font, _font_bold, false)
		if card_u < 1.0:
			_root.draw_rect(rr, Color(0.05, 0.045, 0.08, 0.75 * (1.0 - card_u)), true)
		# 附魔标志下落 + 印上
		var dt := el - float(ENCH_CARD_IN + i * ENCH_STEP)
		if dt < 0.0:
			all_done = false
			continue
		var u := clampf(dt / float(ENCH_STAMP), 0.0, 1.0)
		var ev := 1.0 - pow(1.0 - u, 3.0)          # ease-out cubic
		var center := CardFace.enchant_badge_center(rr, CardFace.art_frame_kind(card))
		var r: float = CardFace.badge_radius(rr) * ENCH_BADGE_K
		var drop := center + Vector2(0, -ENCH_DROP * (1.0 - ev))
		var a := clampf(u * 3.0, 0.0, 1.0)
		_draw_enchant_badge(drop, r * lerpf(1.25, 1.0, ev), eid, a)
		if u >= 0.62:
			# 印上去那一下：一圈扩散环
			var k := (u - 0.62) / 0.38
			var col: Color = CardData.enchant_color(eid)
			_root.draw_arc(center, r * (1.0 + 2.4 * k), 0.0, TAU, 28,
					Color(col.r, col.g, col.b, (1.0 - k) * 0.9), 2.5, true)
		if u < 1.0:
			all_done = false
		# 卡下：卡名 · 附魔名
		var label := "%s · %s" % [card.card_name, CardData.enchant_name(eid)]
		var lw := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1,
				UiTheme.FS_BODY).x
		_root.draw_string(_font_bold,
				Vector2(rr.position.x + CARD_W / 2.0 - lw / 2.0, rr.end.y + 34.0),
				label, HORIZONTAL_ALIGNMENT_LEFT, -1, UiTheme.FS_BODY,
				CardData.enchant_color(eid))
	if all_done or el > 3200.0:
		# R353：「继续」画成按钮 —— 可交互性靠 UI 表达，不写「点击任意处继续」。
		var btn := Rect2(pr.position.x + pr.size.x / 2.0 - 70.0, pr.end.y - 40.0, 140.0, 28.0)
		_root.draw_rect(btn, Color("3f8a4f"), true)
		_root.draw_rect(btn, Color("c8f0a0"), false, 1.5)
		_root.draw_string(_font_bold, btn.position + Vector2(0, 19), GameI18n.ui("reward", "REWARD_ENCHANT_CONTINUE", "继 续"),
				HORIZONTAL_ALIGNMENT_CENTER, btn.size.x, UiTheme.FS_CAPTION, Color("0e2010"))


func _draw_relic() -> void:
	var r := _panel_rect()
	_draw_panel_box(r)
	if _sel >= RunState.pending_rewards.size():
		_back_to_list()
		return
	var e: Dictionary = RunState.pending_rewards[_sel]
	var settled := _settled(e)
	# R695：工具栏 3/3 时这一条领不进去 → 正文要让出底部 TOOL_SWAP_H 给「换一个」栏位。
	var tool_full := _tool_swap_active(e)
	_draw_btn(_btn_back_rect(), GameI18n.ui("reward", "REWARD_BACK_TO_LIST", "← 返回列表"), false, false)
	# R680：标题（含 R577b 那枚道具图）**整组居中** —— 与二选一视图同一个口径。
	# 原来标题 `x+180` 左起正好压住「← 返回列表」右沿（184），图标再挂在标题右端，
	# 整组贴在左边、右边空掉一大半。现在把「文字 + 14 间距 + 44 图标」当成一组算总宽，
	# 组中心对齐面板中线；基线 60→66 与按钮中线齐平（同 R678）。
	var title680 := "「%s」" % _entry_name(e)
	var title680_w := _font_bold.get_string_size(title680, HORIZONTAL_ALIGNMENT_LEFT, -1,
			UiTheme.FS_HEADING).x
	var icon680_tex: Texture2D = null
	if str(e.get("kind", "")) == "relic":
		icon680_tex = UiAssets.relic_icon(int(e.get("id", 0)))
	elif str(e.get("kind", "")) == "tool":
		# R694：工具条目的详情标题也带图 —— 与列表行同一个取图口。
		icon680_tex = UiAssets.trap_icon(int(e.get("id", 0)))
	var group680_w := title680_w + (14.0 + 44.0 if icon680_tex != null else 0.0)
	var gx680 := r.position.x + PANEL_W / 2.0 - group680_w / 2.0
	_root.draw_string(_font_bold, Vector2(gx680, r.position.y + 66), title680,
			HORIZONTAL_ALIGNMENT_LEFT, -1, UiTheme.FS_HEADING,
			_entry_name_color(e, UiTheme.INK_900))
	if icon680_tex != null:
		# 图标垂直居中于标题字身：基线 66 - 0.35*24 ≈ 58 的字心，44 高 → 顶 36
		_root.draw_texture_rect(icon680_tex,
				Rect2(gx680 + title680_w + 14.0, r.position.y + 36, 44.0, 44.0), false)
	# R206：改半透明奶油底（透出羊皮卷纹理）+ **高度随内容自适应** —— 与卡牌三选一的
	# 详情条同一语言。旧版是**实心** `f0ede4` 铺满整块，短描述就在卷轴上摊一张白纸，
	# 和两边卷边完全脱节；现在内容少就收短，长描述仍然吃满（超出照样滚动）。
	var prose := _relic_desc_text(e)
	var body_txt_w := PANEL_W - PAD * 4.0
	var body_h := clampf(30.0
			+ float(CardFace.wrap_text(_font, prose, body_txt_w, UiTheme.FS_BODY).size()) * 24.0
			+ Mention.block_height(_font, _font_bold, prose, body_txt_w, Mention.BLOCK_HEAD_H)
			+ 34.0, 150.0, PANEL_H - HEAD_H - FOOT_H)
	# R695：满栏时正文区收短 TOOL_SWAP_H（换工具栏位要落在这里），否则长描述会压到栏位上。
	if tool_full:
		body_h = maxf(120.0, body_h - TOOL_SWAP_H)
	_root.draw_rect(Rect2(r.position.x + PAD, r.position.y + HEAD_H, PANEL_W - PAD * 2.0,
			body_h), Color(0.99, 0.97, 0.90, 0.55), true)
	# R680：状态行跟着标题一起整幅居中（同二选一副标题）—— 正文段落仍左对齐，
	# 长段落居中会难读，所以只居中「标题带 + 元信息」这两层。
	_root.draw_string(_font, Vector2(r.position.x, r.position.y + HEAD_H + 34),
			GameI18n.ui("reward", "REWARD_RELIC_STATUS_LINE", "%s　·　状态：%s") % [_entry_tag(e), _state_label(e)],
			HORIZONTAL_ALIGNMENT_CENTER, PANEL_W, UiTheme.FS_BODY, UiTheme.INK_600)
	# R168：正文改用富文本绘制 —— 「提到的卡牌 / 道具名」自动换色并交出命中矩形。
	var txt_w := PANEL_W - PAD * 4.0
	var txt_x := r.position.x + PAD * 2.0
	var bottom := r.position.y + PANEL_H - FOOT_H - 8.0
	if tool_full:
		bottom -= TOOL_SWAP_H
	# R695：上面已算过 `tool_full`（正文要让位给换工具栏位）—— 这里不再重算。
	var segs := CardText.parse(_relic_desc_text(e))
	var res := CardText.draw_wrapped_hits(_root, _font, _font_bold, segs, txt_x,
			r.position.y + HEAD_H + 68.0 - _scroll, txt_w, UiTheme.FS_BODY, 24.0,
			Color("3a342a"), bottom, r.position.y + HEAD_H + 56.0, Color("f0ede4"))
	# R302：**不再**把「这条文案里提到的…」固定列在详情底部 —— 只要悬停名字弹说明
	#（触屏：点一下钉住）。命中矩形由上面的 `draw_wrapped_hits` 直接交出。
	_mention_hits = res["hits"]
	# 底部动作
	var claim := _btn_claim_rect()
	## R755：满栏时右下那个「工具栏已满」的灰按钮与换装条标题重复，而且看着像可以点
	## —— 干脆不画（点击也一并屏蔽，见 `_on_click`）。
	# R695（用户口径「我希望满栏掉落」配套）：工具栏 3/3 时**道具领不进去** ——
	# 旧版 `claim_pending_reward` 会返回 false，界面上却什么都不说（点了没反应）。
	# 现在把三个旧槽摊在正文下方：点一个 = 丢掉它，新工具立刻进那个槽。
	if tool_full:
		_draw_tool_swap_strip(r)
	if settled:
		_foot_note(r, claim.position.y,
				GameI18n.ui("reward", "REWARD_SETTLED_RELIC_NOTE", "这条已经%s了（不可再操作）") % ("领取" if _state_label(e) == "已领取" else GameI18n.ui("reward", "REWARD_SETTLED_VERB_SKIPPED", "放弃")))
	elif tool_full:
		_foot_note(r, claim.position.y,
				GameI18n.ui("reward", "REWARD_TOOL_SWAP_NOTE", "点上面的旧工具 = 丢掉它，新工具立刻补进那个栏位。"))
	else:
		_foot_note(r, claim.position.y,
				GameI18n.ui("reward", "REWARD_RETURN_KEEPS_REWARD", "「返回列表」不会丢掉它 —— 可以随时再点进来看、再领取。"))
	# R695：原来这里是「放弃这件」。用户口径「不需要专门点放弃，允许不拿直接过」→
	# 整个按钮撤掉：想走就走左上角「← 返回列表」，条目留在待领队列里。
	if not tool_full:
		_draw_btn(claim, (GameI18n.ui("reward", "REWARD_CLAIM", "领取")) if not settled
				else GameI18n.ui("reward", "REWARD_SETTLED_BUTTON", "已处理"),
				true, settled)


func _tool_swap_active(e: Dictionary) -> bool:
	## R755：这条是「待领的工具」且工具栏已满 → 详情页走换装条（点旧槽换下 / 取消）。
	## 绘制、绘制闸门、命中三处都读它，别各写一份判据。
	return str(e.get("kind", "")) == "tool" and not _settled(e) \
			and RunState.trap_free_slots() <= 0


func _tool_swap_block_rect() -> Rect2:
	## R755：换装条整块（羊皮纸子面板）。只在「工具栏满 + 这条是工具」时存在。
	## 高度由 TOOL_SWAP_H 决定，正文 / 底部说明都按同一个值让位（见 `_draw_relic`）。
	var r := _panel_rect()
	return Rect2(r.position.x + PAD, r.position.y + PANEL_H - FOOT_H - 8.0 - TOOL_SWAP_H,
			PANEL_W - PAD * 2.0, TOOL_SWAP_H)


func _tool_swap_rect(i: int) -> Rect2:
	## R755：换装卡位。绘制与命中共用（点它 = 丢掉这件旧工具）。
	var b := _tool_swap_block_rect()
	var total := float(RunState.TRAP_SLOTS) * TOOL_SWAP_W \
			+ float(RunState.TRAP_SLOTS - 1) * TOOL_SWAP_GAP
	var x0 := b.position.x + (b.size.x - total) * 0.5
	var y := b.position.y + TOOL_SWAP_HEAD_H
	return Rect2(x0 + float(i) * (TOOL_SWAP_W + TOOL_SWAP_GAP), y,
			TOOL_SWAP_W, TOOL_SWAP_CARD_H)


func _tool_swap_cancel_rect() -> Rect2:
	## R755（店长口径「也可以取消」）：取消 = 回列表，条目**留在待领队列**，不丢东西。
	var b := _tool_swap_block_rect()
	return Rect2(b.end.x - 14.0 - TOOL_SWAP_CANCEL_W, b.position.y + 8.0,
			TOOL_SWAP_CANCEL_W, TOOL_SWAP_CANCEL_H)


func _draw_tool_swap_strip(r: Rect2) -> void:
	## R695（用户口径「我希望满栏掉落」）：3/3 满栏时，新工具**照样掉**、照样能领 ——
	## 只是要先腾个位置。点一张旧工具卡 = 丢掉它、新工具立刻补进那个槽（`_swap_tool()`）。
	## 为什么不做成「满栏就不掉」：旧版就是那样，10% 的掉率对满栏玩家悄悄变成 0%。
	## R755：从「三块素色方块 + 一行红字」重做成一块正式子面板 —— 金色交换图标做标题、
	## 右上角给「取消」，卡片带图标 + 名字 + 动作词，悬停才转红（红线只标记「你正要丢的是它」）。
	var b := _tool_swap_block_rect()
	_round_box(b, 12.0, Color(0.99, 0.97, 0.90, 0.90), Color("c9a558"), true)
	var icon := UiAssets.small_icon("ui_tool_swap", 26)
	var tx := b.position.x + 16.0
	if icon != null:
		_root.draw_texture_rect(icon, Rect2(tx, b.position.y + 9.0, 26.0, 26.0), false)
		tx += 34.0
	_root.draw_string(_font_bold, Vector2(tx, b.position.y + 27.0),
			GameI18n.ui("reward", "REWARD_TOOL_SWAP_HEAD", "工具栏已满 · 选一件换下"),
			HORIZONTAL_ALIGNMENT_LEFT, -1, UiTheme.FS_BODY, Color("8c1a10"))
	# 取消键：与面板其它胶囊按钮同一套画法，只是更小
	var cr := _tool_swap_cancel_rect()
	_capsule_btn(cr, GameI18n.ui("reward", "REWARD_TOOL_SWAP_CANCEL", "取消"), false, false)
	for i in RunState.TRAP_SLOTS:
		var sr := _tool_swap_rect(i)
		var old := RunState.trap_at(i)
		if old <= 0:
			continue
		var hot := _mouse_over(sr)
		_round_box(sr, 10.0, Color(1.0, 0.99, 0.95, 1.0) if hot else Color(0.97, 0.95, 0.88, 0.92),
				Color("b03a2e") if hot else Color("d0bf9c"), hot, 2 if hot else 1)
		var icon_box := 44.0
		var tex: Texture2D = UiAssets.trap_icon(old)
		if tex != null:
			_root.draw_texture_rect(tex, Rect2(sr.position + Vector2(8.0,
					(sr.size.y - icon_box) * 0.5), Vector2(icon_box, icon_box)), false)
		else:
			icon_box = 0.0
		var td: TrapData = TrapRepo.load_json().get_trap(old)
		var nm := td.trap_name if td != null else "工具"
		var nx := sr.position.x + icon_box + 14.0
		var nw := sr.end.x - nx - 8.0
		_root.draw_string(_font_bold, Vector2(nx, sr.position.y + 30.0), nm,
				HORIZONTAL_ALIGNMENT_LEFT, nw, UiTheme.FS_CAPTION, Color("4a3f2e"))
		_root.draw_string(_font, Vector2(nx, sr.position.y + 50.0),
				GameI18n.ui("reward", "REWARD_TOOL_SWAP_TAG", "丢掉它"),
				HORIZONTAL_ALIGNMENT_LEFT, nw, UiTheme.FS_CAPTION,
				Color("b03a2e") if hot else Color(0.55, 0.42, 0.30, 0.85))


func _swap_tool(slot: int) -> void:
	## R695：丢掉旧槽 → 立刻把这条工具领进来（`claim_pending_reward` 会填第一个空槽）。
	## ⚠️ 顺序不能反：先领后丢的话，满栏时 `gain_trap()` 直接失败，玩家白丢一个工具。
	## R755：**失败要回滚** —— 队列可能在中途被别处改过（读档 / 剧情奖励），
	## 领不进来时把旧工具放回原槽，不能让人白丢一件。
	var old := RunState.discard_trap(slot)
	if old <= 0:
		return
	if RunState.claim_pending_reward(_sel):
		_save_reward_checkpoint()
		_back_to_list()
		return
	RunState.traps[slot] = old


func _draw_key_choice() -> void:
	## R543：大宝箱「奖励道具 / 生命之种」二选一视图。
	## 两个并列选项卡片（左=奖励道具，右=生命之种信物），点一个即领取。
	## R695：底部的「放弃这件」已撤 —— 两个都不想要就走「← 返回列表」，条目留在待领队列。
	var r := _panel_rect()
	_draw_panel_box(r)
	if _sel >= RunState.pending_rewards.size():
		_back_to_list()
		return
	var e: Dictionary = RunState.pending_rewards[_sel]
	var settled := _settled(e)
	_draw_btn(_btn_back_rect(), "← 返回列表", false, false)
	# R678：标题与副标题都**整幅居中**。原来标题从 x+180 左起（正好贴住「返回列表」右沿 184，
	# 截图里「大」字是顶在按钮上的），副标题从 x+PAD*2 左起，右边空一大片。
	_root.draw_string(_font_bold, Vector2(r.position.x, r.position.y + 66),
			GameI18n.ui("reward", "REWARD_BIG_CHEST_CHOICE_TITLE", "大宝箱 · 二选一"), HORIZONTAL_ALIGNMENT_CENTER, PANEL_W,
			UiTheme.FS_HEADING, UiTheme.INK_900)
	_root.draw_string(_font, Vector2(r.position.x, r.position.y + HEAD_H + 34),
			GameI18n.ui("reward", "REWARD_BIG_CHEST_CHOICE_SUBTITLE", "选择一件带走（道具 / 信物二选一）"), HORIZONTAL_ALIGNMENT_CENTER,
			PANEL_W, UiTheme.FS_BODY, UiTheme.INK_600)
	# 两个选项卡片
	var rid := int(e.get("relic_id", -1))
	var opt_a := _key_choice_rect(0)
	var opt_b := _key_choice_rect(1)
	_draw_key_option(opt_a, 0, rid, settled)
	_draw_key_option(opt_b, 1, rid, settled)
	# 底部动作
	# R695：这里不再画「放弃这件」—— 两个选项都不想要就「← 返回列表」，
	# 这条二选一会留在待领队列里（走到下一个未探索的格子前都能回来选）。
	var note_y := _btn_claim_rect().position.y
	if settled:
		_foot_note(r, note_y, GameI18n.ui("reward", "REWARD_SETTLED_CHOICE_NOTE", "这条已经处理过了（不可再操作）。"))
	else:
		_foot_note(r, note_y, GameI18n.ui("reward", "REWARD_KEY_CHOICE_HINT", "点左侧拿奖励道具，点右侧拿「生命之种」信物。"))


func _key_choice_rect(opt: int) -> Rect2:
	## 二选一里第 opt 个选项卡片的矩形（0 = 左/奖励道具，1 = 右/生命之种）。
	var r := _panel_rect()
	var w := (PANEL_W - PAD * 3.0) * 0.5
	var h := 260.0
	var y := r.position.y + HEAD_H + 64.0
	var x := r.position.x + PAD + opt * (w + PAD)
	return Rect2(Vector2(x, y), Vector2(w, h))


func _draw_key_option(rect: Rect2, opt: int, relic_id: int, settled: bool) -> void:
	## 画一个二选一选项卡片：底 + 图标 + 名称 + 说明。悬停（未结算）→ 亮一档。
	var hover := (not settled) and _mouse_over(rect)
	var bg := ROW_CARD_BG_HOT if hover else ROW_CARD_BG
	_round_box(rect, 18.0, bg, ROW_CARD_LINE, true)
	var cx := rect.get_center().x
	# 图标
	var tex: Texture2D
	var title := ""
	var desc := ""
	if opt == 0:
		var rd: RelicData = _repo_relics.get_relic(relic_id) if relic_id > 0 else null
		title = rd.relic_name if rd != null else "奖励道具"
		desc = rd.desc_display() if rd != null else GameI18n.ui("reward", "REWARD_NO_RELIC_LEFT", "（奖励道具已全部拿完，只剩生命之种可选）")
	else:
		title = GameI18n.ui("reward", "REWARD_LIFE_SEED_NAME", "生命之种")
		desc = RunState.key_relic_desc(RunState.SEED_RELIC_ID)
	# R577b：左格改用「那件奖励道具」自己的图标 —— 旧写法把 -relic_id 传给
	# key_relic_icon 恒返回 null，所以二选一左格一直空着；右格信物仍走 R543 的图。
	tex = UiAssets.relic_icon(RunState.SEED_RELIC_ID if opt == 1 else relic_id)
	var icon_rect := Rect2(cx - 48.0, rect.position.y + 34.0, 96.0, 96.0)
	if tex != null:
		_root.draw_texture_rect(tex, icon_rect, false)
	else:
		_root.draw_rect(icon_rect, Color(0, 0, 0, 0.08), true)
	# 名称 + 说明
	_root.draw_string(_font_bold, Vector2(rect.position.x + 16.0, rect.position.y + 158.0),
			title, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x - 32.0,
			UiTheme.FS_SUBHEAD, ROW_TITLE)
	var lines := CardFace.wrap_text(_font, desc, rect.size.x - 40.0, UiTheme.FS_BODY)
	var ly := rect.position.y + 186.0
	for line: String in lines:
		_root.draw_string(_font, Vector2(rect.position.x + 20.0, ly), line,
				HORIZONTAL_ALIGNMENT_CENTER, rect.size.x - 40.0,
				UiTheme.FS_BODY, ROW_TAG)
		ly += 22.0
	if settled:
		_root.draw_rect(rect, Color(1, 1, 1, 0.55), true)


func _mouse_over(rect: Rect2) -> bool:
	return rect.has_point(_root.get_local_mouse_position())


static func cards_layout_for_viewport(vs: Vector2) -> Dictionary:
	var pw := minf(vs.x - 56.0, 1120.0)
	var top := 76.0
	var ph := minf(vs.y - top - 24.0, 632.0)
	var panel := Rect2(Vector2((vs.x - pw) / 2.0, top), Vector2(pw, ph))
	return {"panel": panel, "cards_y": top + 56.0, "buttons_y": panel.end.y - 100.0}


func _cards_panel_rect() -> Rect2:
	return cards_layout_for_viewport(_vs())["panel"]


# ------------------------------------------------------------ R398 删卡视图

func _deck_panel_rect() -> Rect2:
	## 删卡视图的羊皮卷面板 —— 比卡牌三选一更宽（要摆卡组网格）。
	var vs := _vs()
	var pw := minf(vs.x - 72.0, 1100.0)
	var ph := minf(vs.y - 56.0, 668.0)
	return Rect2(Vector2((vs.x - pw) / 2.0, (vs.y - ph) / 2.0), Vector2(pw, ph))


func _deck_clip_rect() -> Rect2:
	## 卡组网格的可视区（标题以下、按钮带以上）。
	var pr := _deck_panel_rect()
	return Rect2(pr.position.x + 28.0, pr.position.y + DECK_HEAD_H,
			pr.size.x - 56.0, pr.size.y - DECK_HEAD_H - DECK_FOOT_H)


func _grid_w(n: int) -> float:
	## n 张卡排出来的网格宽。**按实际张数算列数**（不足一行也居中）——
	## 固定按 6 列算会让「只有 3~4 张」的网格整体偏左（核心的第二段经常只有几张）。
	var cols := clampi(n, 1, DECK_COLS)
	return cols * DECK_CARD_W + (cols - 1) * DECK_CARD_GAP


func _grid_content_h(n: int) -> float:
	## n 个格子排成 DECK_COLS 列的网格有多高（删卡视图 / 核心视图共用）。
	if n <= 0:
		return 0.0
	var rows := int(ceil(float(n) / float(DECK_COLS)))
	return rows * DECK_CARD_H + (rows - 1) * DECK_ROW_GAP


func _deck_content_h() -> float:
	return _grid_content_h(RunState.deck_ids.size())


func _grid_card_rect(i: int, n: int) -> Rect2:
	## 网格里第 i 张卡在屏幕上的矩形（**已含滚动偏移**）。删卡视图与核心视图共用一个口。
	var c := _deck_clip_rect()
	var x0 := c.position.x + (c.size.x - _grid_w(n)) / 2.0
	var col := i % DECK_COLS
	var row := i / DECK_COLS
	return Rect2(x0 + col * (DECK_CARD_W + DECK_CARD_GAP),
			c.position.y - _scroll + row * (DECK_CARD_H + DECK_ROW_GAP),
			DECK_CARD_W, DECK_CARD_H)


func _deck_card_rect(i: int) -> Rect2:
	return _grid_card_rect(i, RunState.deck_ids.size())


func _deck_index_at(pos: Vector2) -> int:
	var c := _deck_clip_rect()
	if not c.has_point(pos):
		return -1
	for i in RunState.deck_ids.size():
		if _deck_card_rect(i).grow(4.0).has_point(pos):
			return i
	return -1


func _btn_deck_back_rect() -> Rect2:
	var pr := _deck_panel_rect()
	return Rect2(pr.position.x + pr.size.x / 2.0 - 254.0, pr.end.y - 48.0, 240.0, 36.0)


func _btn_deck_skip_rect() -> Rect2:
	var pr := _deck_panel_rect()
	return Rect2(pr.position.x + pr.size.x / 2.0 + 14.0, pr.end.y - 48.0, 240.0, 36.0)


func _draw_deck() -> void:
	## 月亮的删卡视图：整副卡组摊开，**点一张直接删**。
	## 走 `RunState.claim_deck_delete_reward()` 一个口 —— 删卡与「这条奖励置为已领」同时完成，
	## 所以不需要再跳 `deck_edit`，也就不会被 R340 的「本批没处理完不许跳」压到最后。
	if _sel >= RunState.pending_rewards.size():
		_back_to_list()
		return
	var e: Dictionary = RunState.pending_rewards[_sel]
	var settled := _settled(e)
	var vs := _vs()
	_root.draw_rect(Rect2(Vector2.ZERO, vs), Color(0.05, 0.045, 0.08, 0.86), true)
	var pr := _deck_panel_rect()
	UiTheme.draw_scroll_bg(_root, pr)
	_root.draw_string(_font_bold, Vector2(pr.position.x, pr.position.y + 46),
			"删除卡组中的一张卡", HORIZONTAL_ALIGNMENT_CENTER, pr.size.x,
			UiTheme.FS_HEADING, Color("2f2a20"))
	_root.draw_string(_font, Vector2(pr.position.x, pr.position.y + 78),
			GameI18n.ui("reward", "REWARD_DELETE_SUBTITLE", "点一张直接删 —— 这一局不会再回来；带锁的卡不能删"),
			HORIZONTAL_ALIGNMENT_CENTER, pr.size.x, UiTheme.FS_BODY, UiTheme.INK_600)
	var c := _deck_clip_rect()
	var n := RunState.deck_ids.size()
	if n <= 0:
		_root.draw_string(_font, c.position + Vector2(0, 40), GameI18n.ui("reward", "REWARD_NO_DELETABLE_CARDS", "卡组里没有可删的卡"),
				HORIZONTAL_ALIGNMENT_CENTER, c.size.x, UiTheme.FS_BODY, UiTheme.INK_600)
	for i in n:
		var rr := _deck_card_rect(i)
		# 滚出可视区的**整张卡**不画（reward_panel 是纯自绘，没有 clip 容器）
		if rr.end.y < c.position.y - 2.0 or rr.position.y > c.end.y + 2.0:
			continue
		# R469：走 `card_with_mod()` —— 原来直接取卡库原卡，**附魔标记与附魔数值一起丢掉**，于是月亮 / 精英战的删卡页看不到附魔（商店的删卡页因为走 `deck_edit_scene` 反而看得到）。
		var card: CardData = RunState.card_with_mod(_repo_cards, i)
		if card == null:
			continue
		var can := RunState.deck_deletable(i) and not settled
		if can and i == _deck_hover:
			_root.draw_rect(rr.grow(6.0), Color(1, 1, 1, 0.75), true)
		CardFace.draw_pick(_root, card, rr, _font, _font_bold, false)
		if not can:
			# 不可删 / 已处理 → 蒙一层暗色（卡面上那枚锁是 `draw_pick` 自己画的）
			_root.draw_rect(rr, Color(0.06, 0.06, 0.08, 0.42), true)
	if _max_scroll() > 0.0:
		_root.draw_string(_font, Vector2(c.position.x, c.end.y - 2.0),
				GameI18n.ui("reward", "REWARD_SCROLL_MORE", "滚轮查看更多（%d 张）") % n, HORIZONTAL_ALIGNMENT_RIGHT, c.size.x,
				UiTheme.FS_CAPTION, UiTheme.INK_600)
	_draw_btn(_btn_deck_back_rect(), "← 返回列表", false, false)
	# R695：删卡页不再有「放弃这次删卡」—— 不删就「← 返回列表」，这条留在待领队列
	#（走到下一个未探索的格子前都能回来删）。


# ------------------------------------------------------------ R463 只看卡组

func _open_deck_viewer() -> void:
	## R463（用户口径「奖励页面 / 卡牌奖励领取页面应该可以查看卡组」）：
	## 从列表页 / 卡牌三选一页进「只看卡组」。记住来路，返回时回到原视图 ——
	## 尤其在选卡页：看完卡组回来还能接着挑，不用重新找到那一条奖励。
	if _view != VIEW_LIST and _view != VIEW_CARDS:
		return
	_viewer_back = _view
	_view = VIEW_VIEWER
	_scroll = 0.0
	_deck_hover = -1
	_root.queue_redraw()


func _close_deck_viewer() -> void:
	_view = _viewer_back
	_scroll = 0.0
	_deck_hover = -1
	_root.queue_redraw()


func _btn_view_deck_rect(pr: Rect2) -> Rect2:
	## 「卡组」入口：贴面板右上角（列表页 / 卡牌三选一页用同一个几何）。
	## 两页的标题都是居中或左对齐的短句，右上角这一小块是空的 —— 不抢按钮带。
	return Rect2(pr.end.x - PAD - 104.0, pr.position.y + 42.0, 104.0, 32.0)


func _btn_view_deck_cards_rect() -> Rect2:
	## R463 / R502：底部最右的宽胶囊，与返回、放弃、确认共用同一组几何。
	return (_cards_button_rects()["deck"] as Rect2)


func _btn_viewer_back_rect() -> Rect2:
	var pr := _deck_panel_rect()
	return Rect2(pr.position.x + pr.size.x / 2.0 - 120.0, pr.end.y - 48.0, 240.0, 36.0)


func _draw_deck_viewer() -> void:
	## 纯查看的卡组视图：与删卡视图同一套面板 / 网格（`_deck_panel_rect` /
	## `_deck_card_rect`），但**不结算任何奖励** —— 点卡不删、不扣，只有悬停高亮。
	## ⚠️ 千万不能复用 `_draw_deck()`：那一版读 `pending_rewards[_sel]` 并落删卡结算。
	var vs := _vs()
	_root.draw_rect(Rect2(Vector2.ZERO, vs), Color(0.05, 0.045, 0.08, 0.86), true)
	var pr := _deck_panel_rect()
	UiTheme.draw_scroll_bg(_root, pr)
	var n := RunState.deck_ids.size()
	_root.draw_string(_font_bold, Vector2(pr.position.x, pr.position.y + 46),
			GameI18n.ui("reward", "REWARD_DECK_COUNT", "卡组（%d 张）") % n, HORIZONTAL_ALIGNMENT_CENTER, pr.size.x,
			UiTheme.FS_HEADING, Color("2f2a20"))
	_root.draw_string(_font, Vector2(pr.position.x, pr.position.y + 78),
			GameI18n.ui("reward", "REWARD_DECK_VIEWER_SUBTITLE", "这一局的整副卡组 —— 滚轮 / 按住拖动查看；这里只是看，不会改动任何一张"),
			HORIZONTAL_ALIGNMENT_CENTER, pr.size.x, UiTheme.FS_BODY, UiTheme.INK_600)
	var c := _deck_clip_rect()
	if n <= 0:
		_root.draw_string(_font, c.position + Vector2(0, 40), GameI18n.ui("reward", "REWARD_DECK_EMPTY", "卡组里还没有卡"),
				HORIZONTAL_ALIGNMENT_CENTER, c.size.x, UiTheme.FS_BODY, UiTheme.INK_600)
	for i in n:
		var rr := _deck_card_rect(i)
		# 滚出可视区的整张卡不画（纯自绘，没有 clip 容器）
		if rr.end.y < c.position.y - 2.0 or rr.position.y > c.end.y + 2.0:
			continue
		# R469：走 `card_with_mod()` —— 原来直接取卡库原卡，**附魔标记与附魔数值一起丢掉**，于是月亮 / 精英战的删卡页看不到附魔（商店的删卡页因为走 `deck_edit_scene` 反而看得到）。
		var card: CardData = RunState.card_with_mod(_repo_cards, i)
		if card == null:
			continue
		if i == _deck_hover:
			_root.draw_rect(rr.grow(6.0), Color(1, 1, 1, 0.75), true)
		CardFace.draw_pick(_root, card, rr, _font, _font_bold, false)
	if _max_scroll() > 0.0:
		_root.draw_string(_font, Vector2(c.position.x, c.end.y - 2.0),
				"滚轮查看更多（%d 张）" % n, HORIZONTAL_ALIGNMENT_RIGHT, c.size.x,
				UiTheme.FS_CAPTION, UiTheme.INK_600)
	_draw_btn(_btn_viewer_back_rect(), GameI18n.ui("reward", "REWARD_BACK", "← 返回"), false, false)


# ------------------------------------------------------------ R636 鸭血复制

func _draw_dup() -> void:
	## 鸭血：卡组摊开、最多挑 2 张，点「确定复制」才落账。
	## 面板 / 网格几何与月亮删卡（`_draw_deck`）完全共用，区别只有「多选 + 确认」。
	## ⚠️ 不复用 `_draw_deck()`：那一版读 `pending_rewards[_sel]` 并直接落删卡结算。
	var vs := _vs()
	_root.draw_rect(Rect2(Vector2.ZERO, vs), Color(0.05, 0.045, 0.08, 0.86), true)
	var pr := _deck_panel_rect()
	UiTheme.draw_scroll_bg(_root, pr)
	var n := RunState.deck_ids.size()
	_root.draw_string(_font_bold, Vector2(pr.position.x, pr.position.y + 46),
			GameI18n.ui("reward", "REWARD_DUP_TITLE", "鸭血 —— 选择最多 %d 张卡复制") % RunState.DUCK_BLOOD_MAX,
			HORIZONTAL_ALIGNMENT_CENTER, pr.size.x, UiTheme.FS_HEADING, Color("2f2a20"))
	_root.draw_string(_font, Vector2(pr.position.x, pr.position.y + 78),
			GameI18n.ui("reward", "REWARD_DUP_SUBTITLE", "选中的卡各复制一份加入卡组（原卡保留、附魔一起带走）｜已选 %d 张") % _dup_sel.size(),
			HORIZONTAL_ALIGNMENT_CENTER, pr.size.x, UiTheme.FS_BODY, UiTheme.INK_600)
	var c := _deck_clip_rect()
	if n <= 0:
		_root.draw_string(_font, Vector2(c.position.x, c.position.y + 40),
				GameI18n.ui("reward", "REWARD_DUP_EMPTY", "卡组里没有可复制的卡"), HORIZONTAL_ALIGNMENT_CENTER, c.size.x,
				UiTheme.FS_BODY, UiTheme.INK_600)
	for i in n:
		var rr := _deck_card_rect(i)
		# 滚出可视区的整张卡不画（纯自绘，没有 clip 容器）
		if rr.end.y < c.position.y - 2.0 or rr.position.y > c.end.y + 2.0:
			continue
		# 走 `card_with_mod()` —— 复制品与展示必须同一份数值（附魔标记 / 费用都在卡面上）
		var card: CardData = RunState.card_with_mod(_repo_cards, i)
		if card == null:
			continue
		if i == _deck_hover:
			_root.draw_rect(rr.grow(6.0), Color(1, 1, 1, 0.75), true)
		CardFace.draw_pick(_root, card, rr, _font, _font_bold, false)
		var pick_n := _dup_sel.find(i) + 1
		if pick_n > 0:
			# 选中：金色描边 + 一层暖光 + **卡内侧右上角**序号（选两张时看得出先后）。
			# ⚠️ 序号绝不能放卡面外侧四角 —— 那里正好是费用 / 攻 / 血 / 甲四枚徽章，
			#    首版放左上角直接把费用徽章压住了（出图当场看出来）。
			_root.draw_rect(rr, Color(1.0, 0.84, 0.32, 0.14), true)
			# 双层描边：外深金 + 内亮金 —— 单层浅金在奶油色卡底上几乎看不出来（出图实测）。
			_root.draw_rect(rr.grow(5.0), Color("c8871a"), false, 5.0)
			_root.draw_rect(rr.grow(2.0), Color("ffd77a"), false, 2.0)
			var badge := Rect2(rr.position + Vector2(rr.size.x - 34.0, 8.0), Vector2(28.0, 28.0))
			_root.draw_circle(badge.get_center(), 14.0, Color("ffd77a"))
			_root.draw_circle(badge.get_center(), 12.0, Color("c8871a"))
			_root.draw_string(_font_bold, badge.position + Vector2(0.0, 19.0),
					str(pick_n), HORIZONTAL_ALIGNMENT_CENTER, 28.0,
					UiTheme.FS_SUBHEAD, Color("2b1d08"))
	if _max_scroll() > 0.0:
		_root.draw_string(_font, Vector2(c.position.x, c.end.y - 2.0),
				"滚轮查看更多（%d 张）" % n, HORIZONTAL_ALIGNMENT_RIGHT, c.size.x,
				UiTheme.FS_CAPTION, UiTheme.INK_600)
	_draw_btn(_btn_deck_back_rect(), "← 返回列表", false, false)
	# 一张都不选也合法（= 跳过这次复制），所以按钮**永远可用**，只是不亮主色。
	_draw_btn(_btn_deck_skip_rect(),
			GameI18n.ui("reward", "REWARD_DUP_CONFIRM", "确定复制（%d/%d）") % [_dup_sel.size(), RunState.DUCK_BLOOD_MAX],
			not _dup_sel.is_empty(), false)


# ------------------------------------------------------------ R458 核心视图

## 「核心」的兑换页：一副卡组摊开、两段选 —— 先挑**祭品**、再挑**接收者**。
## 几何与删卡视图完全一致（同一个面板、同一套 `_deck_card_rect`），
## 所以这里直接复用 `_deck_panel_rect / _deck_clip_rect / _btn_deck_*_rect`。
## ⚠️ 第一段选中的祭品**只记下标**（`_core_src_idx`），第二段确认时才真正删卡 ——
##    中途点「重选祭品」或右键返回，一张都不会扣。

func _core_index_at(pos: Vector2) -> int:
	## 命中的是 `_core_grid` 的第几个格子（-1 = 没命中）。
	var c := _deck_clip_rect()
	if not c.has_point(pos):
		return -1
	for i in _core_grid.size():
		if _grid_card_rect(i, _core_grid.size()).grow(4.0).has_point(pos):
			return i
	return -1


func core_grid() -> Array:
	## R458：界面上此刻摊着的候选（**卡组下标**）。没在核心视图上时返回空 ——
	## AI 桥 / 自动化据此列目标，外面不许去猜 `_view` 的数值。
	if not is_open() or _view != VIEW_CORE:
		return []
	return _core_grid


func core_card_rect(k: int) -> Rect2:
	## R458：核心视图里第 k 个格子的矩形。**外面（烟测 / AI 桥）点它，不许自己算几何** ——
	## 网格宽度是按**当前候选张数**居中的，拿删卡视图那套下标算出来的位置点不中。
	if _view != VIEW_CORE or k < 0 or k >= _core_grid.size():
		return Rect2()
	return _grid_card_rect(k, _core_grid.size())


func _core_open_stage(stage: int) -> bool:
	## 把核心视图切到第 stage 段并重铺网格。返回 false = 这一段一个候选都没有。
	_core_stage = stage
	_core_hover = -1
	_scroll = 0.0
	if stage == 0:
		_core_src_idx = -1
		_core_grid = RunState.core_contract_sources(_repo_cards)
	else:
		_core_grid = RunState.core_contract_targets(_repo_cards, _core_src_idx)
	return not _core_grid.is_empty()


func core_pick_deck(di: int) -> Dictionary:
	## 选中卡组第 di 张。界面点击与 AI 桥都走这一个口。
	## 第一段 → 记下祭品并进第二段；第二段 → `RunState.claim_core_reward()` 落账。
	if not is_open() or _view != VIEW_CORE:
		return {"ok": false, "msg": "核心页没摊开"}
	if _sel < 0 or _sel >= RunState.pending_rewards.size():
		return {"ok": false, "msg": "没有这一条奖励"}
	if _settled(RunState.pending_rewards[_sel]):
		return {"ok": false, "msg": "这条已经处理过了"}
	if not _core_grid.has(di):
		return {"ok": false, "msg": "卡组第 %d 张不在候选里" % di}
	if _core_stage == 0:
		# R469：同样走 `card_with_mod()`，与下面 `_draw_core()` 的绘制口径保持一致。
		var src: CardData = RunState.card_with_mod(_repo_cards, di)
		_core_src_idx = di
		if not _core_open_stage(1):
			_core_open_stage(0)      # 没有能接住的卡 → 退回第一段，什么都不扣
			_root.queue_redraw()
			return {"ok": false, "msg": "没有别的伤害技能牌能接住这段伤害"}
		_root.queue_redraw()
		return {"ok": true, "msg": "献祭「%s」，接着挑接收者"
				% (src.card_name if src != null else "?")}
	var res: Dictionary = RunState.claim_core_reward(_sel, _core_src_idx, di)
	if not bool(res.get("ok", false)):
		return {"ok": false, "msg": "核心没有成形（%s）" % str(res.get("reason", ""))}
	_core_grid = []
	_save_reward_checkpoint()
	_back_to_list()
	return {"ok": true, "msg": "「%s」被献祭：第一段 %d 点伤害 → 「%s」得到「伤害 +%d」" % [
			str(res.get("src_name", "")), int(res.get("dmg", 0)),
			str(res.get("dst_name", "")), int(res.get("dmg", 0))]}


func _draw_core() -> void:
	if _sel >= RunState.pending_rewards.size():
		_back_to_list()
		return
	var e: Dictionary = RunState.pending_rewards[_sel]
	var settled := _settled(e)
	var vs := _vs()
	_root.draw_rect(Rect2(Vector2.ZERO, vs), Color(0.05, 0.045, 0.08, 0.86), true)
	var pr := _deck_panel_rect()
	UiTheme.draw_scroll_bg(_root, pr)
	var title := GameI18n.ui("reward", "REWARD_CORE_TITLE_SACRIFICE", "核心 —— 献祭一张伤害技能牌")
	if _core_stage == 1:
		title = GameI18n.ui("reward", "REWARD_CORE_TITLE_TARGET", "核心 —— 选一张接住这段伤害的技能牌")
	_root.draw_string(_font_bold, Vector2(pr.position.x, pr.position.y + 46),
			title, HORIZONTAL_ALIGNMENT_CENTER, pr.size.x,
			UiTheme.FS_HEADING, Color("2f2a20"))
	var sub := GameI18n.ui("reward", "REWARD_CORE_SUBTITLE_SACRIFICE", "这张卡会从卡组里永久删除，它的第一段伤害成为附魔贴到下一张上")
	if _core_stage == 1:
		var src: CardData = null
		if _core_src_idx >= 0 and _core_src_idx < RunState.deck_ids.size():
			# R469：祭品若带「伤害 +N」附魔，`spell_first_hit()` 必须读**实际卡**，否则这里显示的伤害会比真正结算的少。
			src = RunState.card_with_mod(_repo_cards, _core_src_idx)
		var dmg: int = GameEngine.spell_first_hit(src) if src != null else 0
		sub = GameI18n.ui("reward", "REWARD_CORE_SUBTITLE_TARGET", "「%s」的第一段伤害 %d 点 → 变成这张卡的附魔「伤害 +%d」（已有附魔的卡不能选）") % [
				src.card_name if src != null else GameI18n.ui("reward", "REWARD_CORE_UNKNOWN_SOURCE_CARD", "那张卡"), dmg, dmg]
	_root.draw_string(_font, Vector2(pr.position.x, pr.position.y + 78),
			sub, HORIZONTAL_ALIGNMENT_CENTER, pr.size.x, UiTheme.FS_BODY, UiTheme.INK_600)
	var c := _deck_clip_rect()
	var n := _core_grid.size()
	if n <= 0:
		_root.draw_string(_font, c.position + Vector2(0, 40), GameI18n.ui("reward", "REWARD_CORE_EMPTY", "没有可以选的卡"),
				HORIZONTAL_ALIGNMENT_CENTER, c.size.x, UiTheme.FS_BODY, UiTheme.INK_600)
	for i in n:
		var rr := _grid_card_rect(i, n)
		# 滚出可视区的整张卡不画（纯自绘，没有 clip 容器）
		if rr.end.y < c.position.y - 2.0 or rr.position.y > c.end.y + 2.0:
			continue
		var card: CardData = RunState.card_with_mod(_repo_cards, int(_core_grid[i]))
		if card == null:
			continue
		if i == _core_hover and not settled:
			_root.draw_rect(rr.grow(6.0), Color(1, 1, 1, 0.75), true)
		CardFace.draw_pick(_root, card, rr, _font, _font_bold, false)
		if settled:
			_root.draw_rect(rr, Color(0.06, 0.06, 0.08, 0.42), true)
	if _max_scroll() > 0.0:
		_root.draw_string(_font, Vector2(c.position.x, c.end.y - 2.0),
				GameI18n.ui("reward", "REWARD_CORE_SCROLL_MORE", "滚轮 / 按住拖动查看更多（%d 张）") % n, HORIZONTAL_ALIGNMENT_RIGHT, c.size.x,
				UiTheme.FS_CAPTION, UiTheme.INK_600)
	_draw_btn(_btn_deck_back_rect(), "← 返回列表" if _core_stage == 0 else GameI18n.ui("reward", "REWARD_CORE_RESELECT", "← 重选祭品"),
			false, false)
	# R695：核心兑换不再有「放弃这次兑换」—— 不换就「← 返回列表」，这条留在待领队列。


func _layer_image(key: String, rect: Rect2) -> void:
	var tex := UiAssets.get_tex("reward_layered/" + key)
	if tex != null:
		_root.draw_texture_rect(tex, rect, false)


func _draw_reward_heading(pr: Rect2) -> void:
	var rr := Rect2(pr.position.x - 18, pr.position.y - 27, 301, 76)
	_layer_image("01", rr)
	# R1063：与 v2 同一口径 —— 对整块题签居中（旧写法是 LEFT 对齐 + 固定 112 偏移，四字偏右）。
	var baseline := rr.get_center().y + (_font_bold.get_ascent(30) - _font_bold.get_descent(30)) * 0.5
	_root.draw_string(_font_bold, Vector2(rr.position.x, baseline),
			GameI18n.ui("reward", "REWARD_CARD_HEADING", "卡牌奖励"),
			HORIZONTAL_ALIGNMENT_CENTER, rr.size.x, 30, Color("f1ddb1"))


func _draw_layer_card(card: CardData, rr: Rect2, selected: bool) -> void:
	## R843：奖励主卡面也走 CardFace 唯一口，不再维护另一套卡图 / 卡名 / 四属性布局。
	## 旧分层框仅作为外侧舞台装饰；费用、稀有度、附魔与属性全部由共享卡面绘制。
	_layer_image("06" if selected else "05", rr.grow(6.0))
	CardFace.draw(_root, card, rr, card.health, selected, false, _font, _font_bold,
			-1, false, false, false, 0, -1, -1, false, true)
	CardFace._draw_growth_mark(_root, card, rr, _font_bold)


func _draw_picked_card_ring(rr: Rect2) -> void:
	## R1062（店长：点选卡牌后「确认选择这张」不够明显）：三选一里已点选的那张卡压一圈蜜金粗环，
	## 四角各一枚铜钉圆点；只画在卡框外侧（grow≥7），不挡卡图与文字。
	_root.draw_rect(rr.grow(8.0), Color(1.0, 0.80, 0.24, 0.30), false, 6.0)
	_root.draw_rect(rr.grow(7.0), PICK_RING, false, 3.0)
	_root.draw_rect(rr.grow(11.0), Color(1.0, 0.88, 0.46, 0.55), false, 1.6)
	var g := rr.grow(7.0)
	for c: Vector2 in [Vector2(g.position.x, g.position.y), Vector2(g.end.x, g.position.y),
			Vector2(g.end.x, g.end.y), Vector2(g.position.x, g.end.y)]:
		_root.draw_circle(c, 6.0, PICK_RING)
		_root.draw_circle(c, 2.6, Color("fff3c4"))


func _draw_cards() -> void:
	if _sel >= RunState.pending_rewards.size():
		_back_to_list()
		return
	var e: Dictionary = RunState.pending_rewards[_sel]
	var settled := _settled(e)
	var vs := _vs()
	var pr := _cards_panel_rect()
	_root.draw_rect(Rect2(Vector2.ZERO, vs), Color("232735"))
	_layer_image("18", pr.grow(18.0))
	_draw_reward_heading(pr)
	var cands: Array = e.get("candidates", [])
	var must_pick := RunState.must_take_card_reward()
	var x0 := pr.position.x + (pr.size.x - (3 * CARD_W + 2 * CARD_GAP)) / 2.0
	var legend_ms := -1
	if bool(e.get("legendary", false)) and not settled and _legend_t >= 0:
		legend_ms = Time.get_ticks_msec() - _legend_t
		_draw_legend_rays(_card_rect_in(e, 0), legend_ms)
	for i in cands.size():
		var card: CardData = _repo_cards.get_card(int(cands[i]))
		if card == null:
			continue
		var rr := _card_rect_in(e, i)
		_draw_layer_card(card, rr, i == _pick_sel or i == _hover_card)
		if i == _pick_sel and not settled:
			# R1062：已点选（待确认）的卡 → 醒目金环 + 四角铜钉，与「仅悬停」的淡发光区分
			_draw_picked_card_ring(rr)
		var plate := Rect2(rr.get_center().x - 48, rr.end.y + 14, 96, 26)
		_layer_image("10" if card.rarity == 2 else "09", plate)
		_root.draw_string(_font_bold, plate.position + Vector2(0, 19), card.rarity_name(), HORIZONTAL_ALIGNMENT_CENTER, plate.size.x, 17, card.rarity_color())
		if settled:
			_root.draw_rect(rr, Color(1, 1, 1, 0.4))
	if legend_ms >= 0:
		_draw_legend_ring(_card_rect_in(e, 0), legend_ms)
	_draw_card_detail(cands)
	# R444：字段索引浮窗 —— 三选一的卡面只留卡名，`次元 / 嘲讽` 这些字**没有解释可看**。
	# 贴在「当前正在看的那张」（悬停优先，其次已点选）的左右两侧，压住邻卡是明确允许的。
	_draw_affix_index(cands, x0, vs)
	# R463：「卡组」—— 挑卡挑不定的时候最想看的就是现在这副卡组（底部右侧空档）
	_draw_btn(_btn_view_deck_cards_rect(), "卡组", false, false)
	_draw_btn(_btn_cards_back_rect(), "← 返回列表", false, false)
	# R342 火柴：只在**持有**时出现（没有火柴就别放个永远点不动的按钮占位）。
	# 次数用完 → 保留按钮但置灰，让玩家看得见「3 次真的用光了」。
	if RunState.has_relic(RunState.MATCH_RELIC_ID):
		var rb := _btn_cards_reroll_rect()
		var left := maxi(0, RunState.match_charge)
		var rtxt := GameI18n.ui("reward", "REWARD_REROLL_LEFT", "刷新 · 剩 %d") % left if rb.size.x >= 132.0 else GameI18n.ui("reward", "REWARD_REROLL_LEFT_COMPACT", "刷新 %d") % left
		_draw_btn(rb, rtxt, false, settled or left <= 0)
	# R695：卡牌三选一不再有「放弃这组」/「不可放弃」—— 拿不定就先「← 返回列表」，
	# 这条留在待领队列（走到下一个未探索的格子前都能回来拿）。
	# ⚠️ 暗动力（6054）的「必须当场拿」现在只由一件事保证：列表页的「完成」置灰
	#    （`RunState.must_take_card_reward()`）—— 少一个按钮不少一分强制。
	# R167：确认按钮（触屏必需 —— 没有悬停就得靠它「先看后拿」）
	var can_pick := (not settled) and _pick_sel >= 0 and _pick_sel < cands.size()
	_draw_btn(_btn_confirm_rect(), GameI18n.ui("reward", "REWARD_CONFIRM_CARD", "确认选择这张"), true, not can_pick)
	if settled:
		_root.draw_string(_font, Vector2(pr.position.x, pr.end.y - 20.0),
				GameI18n.ui("reward", "REWARD_GROUP_SETTLED", "这组已经处理过了"),
				HORIZONTAL_ALIGNMENT_CENTER, pr.size.x, UiTheme.FS_CAPTION, REWARD_TEXT)
	elif must_pick:
		# R695：撤掉「不可放弃」按钮之后，「暗动力必须当场拿」要在卡面上说清楚 ——
		# 否则玩家只会看到列表页的「完成」是灰的，却不知道为什么。
		_root.draw_string(_font_bold, Vector2(pr.position.x, pr.end.y - 20.0),
				GameI18n.ui("reward", "REWARD_DARK_POWER_MUST_PICK", "暗动力：必须当场拿取一张卡，不能留到以后领"),
				HORIZONTAL_ALIGNMENT_CENTER, pr.size.x, UiTheme.FS_CAPTION, Color("8c1a10"))
	# 右下角的淡金花叶与主框顶饰呼应，透明度低，不碰按钮文字。


func _draw_affix_index(cands: Array, x0: float, vs: Vector2) -> void:
	## R444：字段索引浮窗。卡面（`draw_pick`）只留卡名 → 「次元 / 嘲讽」这两个字
	## 在奖励页**没有任何解释可看**。把「字段名：解释」贴在正在看的那张卡的左右两侧。
	## 取卡口径与 `_draw_card_detail()` 完全一致（悬停优先，其次已点选），
	## 保证「横条里读到的是哪张卡，浮窗就挂在哪张卡上」。
	# ⚠️ 已领取（settled）时不再弹：那时卡上盖着 66% 白纱、点选已失效，
	#    再浮一层深色窗只是平白压住「已领取」的视觉状态。
	if _settled(RunState.pending_rewards[_sel]):
		return
	var idx := _hover_card if _hover_card >= 0 else _pick_sel
	if idx < 0 or idx >= cands.size():
		return
	var card: CardData = _repo_cards.get_card(int(cands[idx]))
	if card == null:
		return
	var rr := Rect2(x0 + idx * (CARD_W + CARD_GAP), _cards_y(), CARD_W, CARD_H)
	# 160 宽：三选一的卡距屏边只有 160px（`(1056 - 736) / 2`），再宽左侧那块就会
	# 压到羊皮卷的烧焦卷边上 —— 贴住卷边是极限，超出就不像「挂在这张卡上」了。
	CardFace.draw_affix_index(_root, card, rr, _font, _font_bold, 160.0,
			Rect2(Vector2.ZERO, vs))


func _draw_card_detail(cands: Array) -> void:
	## R502：按店长的 GPT 参考稿重排 —— 奶油圆角详情盒、左侧棕色卡名题签、
	## 右侧青色「效果」胶囊。信息口径不变：编号 / 种类 / 费用 / 稀有度 / 数值 /
	## 完整效果与提及命中全部保留；悬停优先，触屏读已点选。
	var idx := _hover_card if _hover_card >= 0 else _pick_sel
	if idx < 0 or idx >= cands.size():
		return
	var card: CardData = _repo_cards.get_card(int(cands[idx]))
	if card == null:
		return
	var pr2 := _cards_panel_rect()
	var bx := pr2.position.x + 36.0
	var bw := pr2.size.x - 72.0
	var top := _cards_y() + CARD_H + 40.0       # 让开卡下的稀有度胶囊
	var pad := 12.0
	var col_w := 240.0
	var ex := bx + pad + col_w + 28.0
	var ew := bx + bw - pad - ex
	var bg := REWARD_DETAIL
	var ink := Color("465a54")
	var stats := CardFace.stats_line(card)
	var segs := CardText.parse(card.effect_text)
	var stat_lines := 0
	if stats != "":
		stat_lines = CardFace.wrap_text(_font, stats, col_w, UiTheme.FS_CAPTION).size()
	var eff_lines: int = CardText.wrap_segments(_font, _font_bold, segs, ew, 13).size()
	var right_h := 48.0 + float(eff_lines) * 19.0
	# R632：关键字行也占高度（最多两行）→ 详情盒跟着长高，否则最后一行会被盒底裁掉（右侧效果文短的时候，左栏就是最高的一列）。
	var kw_lines := CardFace.keyword_line_count(_font, card, col_w)
	var left_h := 64.0 + float(stat_lines) * 17.0 + float(kw_lines) * 17.0
	var avail := _btn_confirm_rect().position.y - top - 16.0         # 下方胶囊按钮与留白
	var box_h := clampf(maxf(left_h, right_h) + pad, minf(128.0, avail), minf(DETAIL_STRIP_H, avail))
	var box := Rect2(bx, top, bw, box_h)
	_layer_image("08", box)
	var sx := bx + pad + col_w + 12.0
	_root.draw_line(Vector2(sx, box.position.y + 14.0),
			Vector2(sx, box.end.y - 14.0), Color(0.35, 0.30, 0.20, 0.22), 1.0, true)
	# 左栏：棕色斜切题签 + 元信息 + 数值。
	var lx := bx + pad
	var name_w := clampf(_font_bold.get_string_size(card.card_name,
			HORIZONTAL_ALIGNMENT_LEFT, -1, UiTheme.FS_SUBHEAD).x + 42.0, 126.0, col_w)
	var ny := box.position.y + 10.0
	_root.draw_string(_font_bold, Vector2(lx, ny + 22.0), card.card_name,
			HORIZONTAL_ALIGNMENT_CENTER, name_w - 12.0, UiTheme.FS_SUBHEAD, REWARD_TEXT)
	var ly := ny + 44.0
	_root.draw_string(_font, Vector2(lx, ly),
			GameI18n.ui("reward", "REWARD_CARD_META", "%s · %d 费 · %s") % [card.kind, card.cost, card.rarity_name()],
			HORIZONTAL_ALIGNMENT_LEFT, col_w, UiTheme.FS_CAPTION, UiTheme.INK_600)
	ly += 19.0
	if stats != "":
		for t: String in CardFace.wrap_text(_font, stats, col_w, UiTheme.FS_CAPTION):
			_root.draw_string(_font, Vector2(lx, ly), t,
					HORIZONTAL_ALIGNMENT_LEFT, col_w, UiTheme.FS_CAPTION, UiTheme.INK_600)
			ly += 17.0
	# R632：关联关键字（特性 / 字段 / 机制词条）—— 卡面只留卡名，这里补上「这张卡挂着什么」。
	# 最多两行、装不下以「…」收尾；悬停卡面时 `_draw_affix_index()` 给可解释词的说明。
	ly += 3.0
	CardFace.draw_keyword_line(_root, _font, card, lx, ly, col_w, 2,
			box.end.y - pad, UiTheme.INK_800)
	# 右栏：青色标签 + 效果全文（提及仍由 CardText 统一上色与命中）。
	_round_box(Rect2(ex, box.position.y + 11.0, 64.0, 22.0), 11.0,
			Color("4a5672"), Color(0, 0, 0, 0), false)
	_root.draw_string(_font_bold, Vector2(ex, box.position.y + 27.0), GameI18n.ui("reward", "REWARD_EFFECT_LABEL", "效果"),
			HORIZONTAL_ALIGNMENT_CENTER, 64.0, UiTheme.FS_CAPTION, Color("ffffff"))
	var res := CardText.draw_wrapped_hits(_root, _font, _font_bold, segs, ex,
			box.position.y + 51.0, ew, 13, 19.0, ink, box.end.y - pad, -1.0, bg)
	_mention_hits = res["hits"]


func _draw_btn(r: Rect2, text: String, primary: bool, disabled: bool) -> void:
	if _view != VIEW_CARDS:
		_capsule_btn(r, text, primary, disabled)
		return
	if primary and not disabled:
		# R1062（店长：点选卡牌后「确认选择这张」不够明显，疑为颜色问题）：
		# 可点的主按钮改**蜜金实底 + 深棕粗描边 + 外圈金光 + 深棕粗字**，与旁边米白纸底按钮一眼分开；
		# 仍是事件驱动重绘（不引入逐帧动画）。
		_round_box(r.grow(3.0), r.size.y * 0.5 + 3.0, Color(1.0, 0.76, 0.22, 0.30), Color(0, 0, 0, 0), false)
		_round_box(r, r.size.y * 0.5, CONFIRM_GOLD_BG, CONFIRM_GOLD_LINE, true, 3)
		_round_box(r.grow(-4.0), r.size.y * 0.5 - 4.0, Color(0, 0, 0, 0), Color(1, 1, 1, 0.55), false, 1)
		_root.draw_line(Vector2(r.position.x + r.size.y * 0.48, r.position.y + 7.0),
				Vector2(r.end.x - r.size.y * 0.48, r.position.y + 7.0), Color(1, 1, 1, 0.45), 2.0, true)
		_root.draw_string(_font_bold,
				r.position + Vector2(0, r.size.y * 0.5 + UiTheme.FS_SUBHEAD * 0.36),
				text, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, UiTheme.FS_SUBHEAD, CONFIRM_GOLD_INK)
		return
	var key := "04" if disabled else ("03" if text.begins_with("←") else "02")
	_layer_image(key, r)
	var ink := Color("958b7d") if disabled else (REWARD_TEXT if key == "03" else Color("fff2d7"))
	_root.draw_string(_font_bold, r.position + Vector2(0, r.size.y * 0.5 + 7), text, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, UiTheme.FS_SUBHEAD, ink)



# ------------------------------------------------------------ 命中区（绘制与输入共用）

func _btn_done_rect() -> Rect2:
	var r := _panel_rect()
	return Rect2(r.end.x - PAD - 120.0, r.end.y - 78.0, 120.0, 38.0)


func _btn_claim_all_rect() -> Rect2:
	var d := _btn_done_rect()
	return Rect2(d.position.x - 186.0, d.position.y, 170.0, 38.0)


func _btn_back_rect() -> Rect2:
	var r := _panel_rect()
	return Rect2(r.position.x + PAD, r.position.y + 42.0, 130.0, 34.0)


func _btn_claim_rect() -> Rect2:
	var r := _panel_rect()
	return Rect2(r.end.x - PAD - 120.0, r.end.y - 78.0, 120.0, 38.0)


func _cards_y() -> float:
	## 独立标题下直接摆卡，为效果说明和底部操作留出空间。
	return cards_layout_for_viewport(_vs())["cards_y"]


func _cards_button_rects() -> Dictionary:
	## R502：返回 / 确认 / 卡组按参考稿铺满底部；持有火柴时插入「刷新」，按钮重新均分。
	## R695：**「放弃这组」整枚撤掉**（用户口径「不需要专门点放弃」）—— 排版从 5 枚变 4 枚，
	## 确认按钮吃下原来放弃那格。`"skip"` 仍然留在字典里（宽 0）：
	## 外部探针 / 旧烟测还按名字取几何，给个空矩形比直接删键更安全（`has_point` 恒 false）。
	var pr := _cards_panel_rect()
	var x := pr.position.x + 34.0
	var w := pr.size.x - 68.0
	var y: float = cards_layout_for_viewport(_vs())["buttons_y"]
	if RunState.has_relic(RunState.MATCH_RELIC_ID):
		var widths := [170.0, 140.0, 300.0, 170.0]
		var total := 812.0
		var xx := x + maxf(0.0, (w - total) * 0.5)
		var out := {}
		for k: String in ["back", "reroll", "confirm", "deck"]:
			var bw: float = widths[["back", "reroll", "confirm", "deck"].find(k)]
			out[k] = Rect2(xx, y, bw, 44.0)
			xx += bw + 16.0
		out["skip"] = Rect2(xx, y, 0.0, 0.0)
		return out
	return {
		"back": Rect2(x, y, w * 0.22, 44.0),
		# 没持火柴时不画；仍给测试与外部探针一个确定的几何值。
		"reroll": Rect2(x + w * 0.23, y, w * 0.04, 44.0),
		"skip": Rect2(x + w * 0.23, y, 0.0, 0.0),
		"confirm": Rect2(x + w * 0.28, y, w * 0.40, 44.0),
		"deck": Rect2(x + w * 0.72, y, w * 0.28, 44.0),
	}


func _btn_cards_back_rect() -> Rect2:
	return (_cards_button_rects()["back"] as Rect2)


func _btn_cards_reroll_rect() -> Rect2:
	return (_cards_button_rects()["reroll"] as Rect2)


func _btn_cards_skip_rect() -> Rect2:
	return (_cards_button_rects()["skip"] as Rect2)


func _btn_confirm_rect() -> Rect2:
	return (_cards_button_rects()["confirm"] as Rect2)


func _card_rect_in(e: Dictionary, i: int) -> Rect2:
	var pr := _cards_panel_rect()
	var total := 3 * CARD_W + 2 * CARD_GAP
	var x0 := pr.position.x + (pr.size.x - total) / 2.0
	# R467：候选少于 3 张时居中（与 `_draw_cards` 里那段 x0 必须同步 —— 两处一起改）
	x0 += (3 - clampi((e.get("candidates", []) as Array).size(), 1, 3)) * (CARD_W + CARD_GAP) / 2.0
	return Rect2(x0 + i * (CARD_W + CARD_GAP), _cards_y(), CARD_W, CARD_H)


func _draw_legend_rays(rr: Rect2, ms: int) -> void:
	## R467：传说卡的「光芒」—— 卡背后一圈暖金底光 + 十二条放射光带，随时间张开、淡出。
	## 只画在卡**背后**：卡面本身一动不改（缩放会把字糊掉，得不偿失）。
	var c := rr.get_center()
	var k := clampf(float(ms) / float(LEGEND_FX_MS), 0.0, 1.0)
	var grow := 0.55 + 0.45 * (1.0 - pow(1.0 - k, 2.0))
	var a := 0.55 * (1.0 - k)
	_root.draw_circle(c, rr.size.y * 0.80 * grow, Color(1.0, 0.82, 0.36, 0.10 * (1.0 - k)))
	var rays := 12
	for i in rays:
		var ang := TAU * float(i) / float(rays) + k * 0.5
		var dir := Vector2(cos(ang), sin(ang))
		var r0 := rr.size.y * 0.30
		var r1 := rr.size.y * 1.05 * grow
		var p1 := c + dir.rotated(-0.055) * r0
		var p2 := c + dir.rotated(0.055) * r0
		var p3 := c + dir * r1
		_root.draw_colored_polygon(PackedVector2Array([p1, p2, p3]),
				Color(1.0, 0.86, 0.45, a * 0.8))


func _draw_legend_ring(rr: Rect2, ms: int) -> void:
	## R467：传说卡的「收拢」—— 一圈金边从卡外收进卡框，同时一圈淡金脉动描边压住卡沿
	## （脉动让「这张卡不一样」在动画结束后仍然读得出来）。
	var k := clampf(float(ms) / float(LEGEND_FX_MS), 0.0, 1.0)
	var e := 1.0 - pow(1.0 - k, 3.0)
	_root.draw_rect(rr.grow(lerpf(46.0, 5.0, e)),
			Color(1.0, 0.83, 0.38, 0.85 * (1.0 - k)), false, 3.0)
	var pulse := 0.30 + 0.14 * sin(float(ms) / 240.0)
	_root.draw_rect(rr.grow(4.0), Color(1.0, 0.84, 0.40, pulse), false, 2.0)


# ------------------------------------------------------------ 输入

func _on_input(event: InputEvent) -> void:
	if not _open:
		return
	# R323：附魔演示视图 —— 左键 / 右键都直接收起（不打断动画也不卡住玩家）
	if _view == VIEW_ENCHANT:
		if event is InputEventMouseButton and event.pressed \
				and (event.button_index == MOUSE_BUTTON_LEFT \
				or event.button_index == MOUSE_BUTTON_RIGHT):
			_close_enchant_view()
		return
	# R458（用户口径「奖励页面需要可以上下滚动以防满」）：滚动走 `UiDrag` 唯一口 ——
	# 滚轮与「按住拖动 / 触屏拖」同一套手感，安卓没有滚轮也能翻到底。
	# ⚠️ 正因为支持拖动，**点按要等抬起再判**：按下即判点击的话，想拖的那一刻
	#    会先把手指下面那一条打开（拖一下翻页变成误开奖励，是最烦的一种错）。
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		var d := UiDrag.scroll_delta(mm, 40.0)
		if d != 0.0 and _press_view == _view:
			_scroll = clampf(_scroll + d, 0.0, _max_scroll())
			_root.queue_redraw()
		if (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0 and _press_view == _view \
				and UiDrag.drag_moved(_press_pos, mm.position):
			_drag_moved = true
		_on_motion(mm.position)
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			if mb.button_index == MOUSE_BUTTON_LEFT:
				var clicked := (not _drag_moved) and _press_view == _view
				_drag_moved = false
				_press_view = -1
				if clicked:
					_on_click(mb.position)
			return
		var wd := UiDrag.scroll_delta(mb, 40.0)
		if wd != 0.0:
			_scroll = clampf(_scroll + wd, 0.0, _max_scroll())
			_root.queue_redraw()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_press_pos = mb.position
			_press_view = _view
			_drag_moved = false
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if _view == VIEW_VIEWER:
				_close_deck_viewer()   # R463：只看卡组 → 回它来的那一页，不直接回列表
			elif _view != VIEW_LIST:
				_back_to_list()


func _on_motion(pos: Vector2) -> void:
	var old_row := _hover_row
	var old_card := _hover_card
	var old_core := _core_hover
	var old_men := _hover_mention
	_hover_row = -1
	_hover_card = -1
	_core_hover = -1
	_hover_mention = {}
	for h: Dictionary in _mention_hits:
		if (h["rect"] as Rect2).has_point(pos):
			_hover_mention = h
			break
	match _view:
		VIEW_LIST:
			var r := _panel_rect()
			var lo := r.position.y + HEAD_H
			var hi := r.position.y + PANEL_H - FOOT_H
			for i in RunState.pending_rewards.size():
				var rr := _row_rect(i)
				if rr.position.y >= lo - 4.0 and rr.end.y <= hi + 4.0 and rr.has_point(pos):
					_hover_row = i
					break
		VIEW_CARDS:
			var e: Dictionary = RunState.pending_rewards[_sel]
			var cands: Array = e.get("candidates", [])
			for i in cands.size():
				if _card_rect_in(e, i).grow(6.0).has_point(pos):
					_hover_card = i
					break
		VIEW_DECK:
			_deck_hover = _deck_index_at(pos)
		VIEW_VIEWER:
			_deck_hover = _deck_index_at(pos)
		VIEW_DUP:
			_deck_hover = _deck_index_at(pos)
		VIEW_CORE:
			_core_hover = _core_index_at(pos)
	if old_row != _hover_row or old_card != _hover_card or old_core != _core_hover \
			or not Mention.same(old_men, _hover_mention):
		_root.queue_redraw()


func _on_click(pos: Vector2) -> void:
	# R302：触屏没有 hover —— 点「提及」那两个字 = 钉住说明（再点别处收起）。
	for h: Dictionary in _mention_hits:
		if (h["rect"] as Rect2).has_point(pos):
			_mention_pin = h
			_hover_mention = {}
			_root.queue_redraw()
			return
	if not _mention_pin.is_empty():
		_mention_pin = {}
		_root.queue_redraw()
	match _view:
		VIEW_RELIC:
			if _btn_back_rect().has_point(pos):
				_back_to_list()
				return
			# R755：满栏时右下角没有「领取」按钮（换了换装条），这一点不做事。
			if _sel < RunState.pending_rewards.size() \
					and _tool_swap_active(RunState.pending_rewards[_sel]):
				pass
			elif _btn_claim_rect().has_point(pos):
				_claim_entry(_sel)
				return
			# R695：工具栏满 → 点旧槽 = 丢掉它并把这条工具领进来（其余情况没有这排栏位）。
			if _sel < RunState.pending_rewards.size():
				var et: Dictionary = RunState.pending_rewards[_sel]
				if _tool_swap_active(et):
					# R755（店长口径「也可以取消」）：取消 = 回列表，条目**留在待领队列**、
					# 什么都不丢；下次再点进来换也行。
					if _tool_swap_cancel_rect().has_point(pos):
						_back_to_list()
						return
					for ti in RunState.TRAP_SLOTS:
						if _tool_swap_rect(ti).has_point(pos):
							_swap_tool(ti)
							return
			return
		VIEW_KEY_CHOICE:
			if _btn_back_rect().has_point(pos):
				_back_to_list()
				return
			if _settled(RunState.pending_rewards[_sel]):
				return
			if _key_choice_rect(0).has_point(pos):
				_claim_key_choice(false)
				return
			if _key_choice_rect(1).has_point(pos):
				_claim_key_choice(true)
				return
		VIEW_DECK:
			if _btn_deck_back_rect().has_point(pos):
				_back_to_list()
				return
			if _sel < RunState.pending_rewards.size() \
					and _settled(RunState.pending_rewards[_sel]):
				return
			var di := _deck_index_at(pos)
			if di < 0:
				return
			# 带锁的卡（`no_remove`：月亮自己 / 硬币 / 罐子）点了没反应 ——
			# 卡面已有锁标记、标题下那行也写明了，不给额外弹窗。
			if not RunState.deck_deletable(di):
				return
			if RunState.claim_deck_delete_reward(_sel, di):
				_save_reward_checkpoint()
				_deck_hover = -1
				_back_to_list()
			return
		VIEW_CORE:
			if _btn_deck_back_rect().has_point(pos):
				# 第二段可以「重选祭品」—— 祭品只是记了个下标，退回第一段什么都不扣
				if _core_stage == 1 and _core_open_stage(0):
					_root.queue_redraw()
					return
				_back_to_list()
				return
			if _sel < RunState.pending_rewards.size() \
					and _settled(RunState.pending_rewards[_sel]):
				return
			var cgi := _core_index_at(pos)
			if cgi < 0:
				return
			core_pick_deck(int(_core_grid[cgi]))
			return
		VIEW_DUP:
			if _btn_deck_back_rect().has_point(pos):
				_back_to_list()
				return
			if _btn_deck_skip_rect().has_point(pos):
				_dup_confirm()
				return
			var dup_i := _deck_index_at(pos)
			if dup_i >= 0:
				_dup_toggle(dup_i)
			return
		VIEW_VIEWER:
			if _btn_viewer_back_rect().has_point(pos):
				_close_deck_viewer()
			return
		VIEW_CARDS:
			if _btn_view_deck_cards_rect().has_point(pos):
				_open_deck_viewer()
				return
			if _btn_cards_back_rect().has_point(pos):
				_back_to_list()
				return
			var e: Dictionary = RunState.pending_rewards[_sel]
			if _settled(e):
				return
			# R342 火柴：刷新 → 重摇一组候选 + 次数 -1。已点选的那张要清掉
			# （`_pick_sel` 是**下标**，刷新后它指向的是另一张卡，留着必错）。
			if RunState.has_relic(RunState.MATCH_RELIC_ID) \
					and _btn_cards_reroll_rect().has_point(pos):
				if RunState.reroll_pending_cards(_sel):
					_save_reward_checkpoint()   # 火柴次数与新候选必须同档恢复
					_pick_sel = -1
					_hover_card = -1
					_root.queue_redraw()
				return
			var cands: Array = e.get("candidates", [])
			# R167：**先看后拿**。点卡 = 选中并显示说明（触屏没悬停，旧版一点就直接入组、
			# 根本看不到卡面效果），再点「确认选择这张」才真的加入卡组。
			if _btn_confirm_rect().has_point(pos):
				if _pick_sel >= 0 and _pick_sel < cands.size():
					_pick_card(_sel, int(cands[_pick_sel]))
				return
			for i in cands.size():
				if _card_rect_in(e, i).grow(6.0).has_point(pos):
					# R294：点卡 = 同时把描述条切到这张。描述条的口径是
					# 「有悬停看悬停，没悬停看 _pick_sel」→ 悬停若停在上一张，
					# 点新卡会被它压住，描述不换（触屏尤其明显）。
					_hover_card = i
					_pick_sel = i
					_root.queue_redraw()
					return
		_:
			if _btn_view_deck_rect(_panel_rect()).has_point(pos):
				_open_deck_viewer()
				return
			if _btn_done_rect().has_point(pos):
				# R440 暗动力：还有卡牌奖励没拿 → 不许关（「完成」同时是灰的）。
				if RunState.must_take_card_reward():
					return
				close()
				return
			var any_relic := false
			for ee: Dictionary in RunState.pending_rewards:
				if str(ee.get("kind", "")) == "relic" and not _settled(ee):
					any_relic = true
					break
			if any_relic and _btn_claim_all_rect().has_point(pos):
				if RunState.claim_all_relic_rewards() > 0:
					_save_reward_checkpoint()
				_root.queue_redraw()
				# R636：一键领取里包含鸭血 → 当刻就地摊开卡组（与单条领取同一个口）。
				if (RunState.pending_relic == RunState.DUCK_BLOOD_RELIC_ID
						and not RunState.deck_ids.is_empty()):
					_dup_sel.clear()
					_open_dup_view()
					return
				_route_if_waiting_pick()   # R216：一键领到鸭血也要立刻去选卡
				return
			for i in RunState.pending_rewards.size():
				if _row_rect(i).has_point(pos):
					_open_entry(i)
					return


func _draw_mention_tip() -> void:
	## R168：悬浮「提到的卡 / 道具」→ 画详情（与事件页**同一套**悬浮件：暗底 + 金边，
	## 卡牌用真实卡面、道具用名称 + 来源 + 完整说明）—— 全工程一个语言。
	## 位置：优先贴命中矩形**右侧**，放不下换左侧，最后夹进窗口。
	var ref: Dictionary = _hover_mention if not _hover_mention.is_empty() else _mention_pin
	if ref.is_empty():
		return
	var vs := _vs()
	var sz := Mention.tip_size(_font, ref)
	var anchor: Rect2 = ref.get("rect", Rect2())
	var x := anchor.end.x + 12.0
	if x + sz.x > vs.x - 8.0:
		x = anchor.position.x - sz.x - 12.0
	x = clampf(x, 8.0, maxf(8.0, vs.x - sz.x - 8.0))
	var y := clampf(anchor.position.y - 8.0, 8.0, maxf(8.0, vs.y - sz.y - 8.0))
	Mention.draw_tip(_root, _font, _font_bold, ref, Vector2(x, y))


func _max_scroll() -> float:
	if _view == VIEW_DECK or _view == VIEW_VIEWER or _view == VIEW_DUP:
		return maxf(0.0, _deck_content_h() - _deck_clip_rect().size.y)
	if _view == VIEW_CORE:
		return maxf(0.0, _grid_content_h(_core_grid.size()) - _deck_clip_rect().size.y)
	var n := RunState.pending_rewards.size()
	# R531：内容高度走 `_row_top()` —— 追加奖励的分隔带也是内容的一部分，
	# 少算它就会出现「最后一行的按钮滚不到」。
	var content := 0.0
	if n > 0:
		content = _row_top(n - 1) + ROW_H - HEAD_H
	var view := PANEL_H - HEAD_H - FOOT_H
	return maxf(0.0, content - view)


# ------------------------------------------------------------ 命令行演示

func _demo_start() -> void:
	## -- --r119：造一批「长描述道具 + 卡牌奖励」并直接弹窗（截图验证用）。
	## --r119relic / --r119cards：额外切到「道具详情」/「卡牌三选一」视图，方便逐屏核验。
	## --r119pick：卡牌三选一 + **已点选待确认**（R167 触屏「先看后拿」流程的出图核验）。
	## --r119match：卡牌三选一 + **持有火柴**（R342「刷新」按钮）——
	##   默认剩 3 次；再加 `--matchleft 0` 可看「三次用完、按钮置灰」的样子。
	## --r119chip：只铺奖励、**不弹窗** —— 核验常驻入口「✦ 待领奖励 N」的位置。
	var args := OS.get_cmdline_user_args()
	var mode := ""
	for a: String in args:
		if a.begins_with("--r119") or a.begins_with("--r342"):
			mode = a
			break
	# R458 出图：核心的兑换页（两段选卡）。奖励页同时铺 4 条道具，顺带核验滚动。
	#   `-- --screenshot --coredemo`      第一段：挑祭品
	#   `-- --screenshot --coredemo2`     第二段：挑接收者（已选好祭品）
	if "--coredemo" in args or "--coredemo2" in args:
		RunState.run_active = true
		var core_demo: Array[int] = [9003, 9006, 9086, 9162, 8001]
		RunState.deck_ids = core_demo
		RunState.deck_mods = []
		RunState.ensure_deck_mods()
		RunState.relics = [RunState.CORE_RELIC_ID]
		RunState.spent_relics = []
		RunState.core_lost = RunState.CORE_LOSS_NEED
		RunState.core_armed = true
		RunState.pending_rewards = []
		for _k in 4:
			RunState.pending_rewards.append({"kind": "relic", "id": 6001,
					"state": RunState.REWARD_PENDING})
		var cidx := RunState.queue_core_reward()
		var tmc := Timer.new()
		tmc.wait_time = 0.25
		tmc.one_shot = true
		tmc.timeout.connect(func():
			open()
			if cidx >= 0:
				_open_entry(cidx)
				if "--coredemo2" in args and not _core_grid.is_empty():
					core_pick_deck(int(_core_grid[0])))
		add_child(tmc)
		tmc.start()
		return
	# R531 出图：**追加奖励区块**（分隔带 + 金色行 + 末尾位置）。
	#   `-- --screenshot --bonusdemo`              1 道具 + 1 组卡牌 + 追加「金币」
	#   `-- --screenshot --bonusdemo --bonushp`     追加换成「最大生命 +7」
	#   `-- --screenshot --bonusdemolow`            只有一条追加奖励（核验分隔带贴顶）
	#   `-- --screenshot --bonusdemo --bonushp --bonusclaim`
	#                                              点开追加那条 = 当场领到（R535 回归核验，
	#                                              行内状态应变「已领取」）
	if "--bonusdemo" in args or "--bonusdemolow" in args:
		RunState.run_active = true
		RunState.relics = []
		RunState.skipped_relics = []
		RunState.pending_relic_drop = -1
		RunState.pending_rewards = []
		RunState.run_rng = RandomNumberGenerator.new()
		RunState.run_rng.seed = 531
		if "--bonusdemolow" not in args:
			RunState.queue_relic_reward(6005)
			RunState.queue_card_reward("normal")
		# 追加奖励的种类可指定 —— 每种都要出图核验（尤其「卡牌组 / 删卡」这两条，
		# 名称与说明和普通奖励几乎一样，全靠分隔带 + 金色底 + 专属图标区分）
		# R532：金币 / 最大生命已换成专属图标（gold.png / maxhp.png），文案不再写「额外」。
		var bk := "gold"
		if "--bonushp" in args:
			bk = "maxhp"
		elif "--bonuscards" in args:
			bk = "cards"
		elif "--bonusdelete" in args:
			bk = "delete"
		elif "--bonusrelic" in args:
			bk = "relic"
		var bidx := RunState.queue_elite_bonus(bk)
		var tmb := Timer.new()
		tmb.wait_time = 0.25
		tmb.one_shot = true
		# `--bonusclaim`：R535 核验「点开这条 = 当场领到」——走的正是玩家点行时的那条路。
		tmb.timeout.connect(func():
			open()
			if "--bonusclaim" in args and bidx >= 0:
				_open_entry(bidx))
		add_child(tmb)
		tmb.start()
		return
	# R694 出图：战斗掉落的工具 —— 核验列表行贴的是**工具自己的图标**（不是色盾），
	# 以及「放置型 / 使用型」两行标签能不能一眼分清。
	#   `-- --screenshot --tooldemo`                列表：一件放置型 + 一件使用型
	#   `-- --screenshot --tooldemo --tooldetail`   再点开第一条（详情页标题也带图标）
	if "--tooldemo" in args:
		RunState.run_active = true
		RunState.traps = [-1, -1, -1]
		RunState.pending_rewards = []
		# R695 出图：`--toolfull` → 工具栏 3/3 + 点开掉落的那条工具，
		# 核验正文下方那排「换一个」栏位（点旧槽 = 丢掉它、新的立刻补进去）。
		if "--toolfull" in args:
			RunState.traps = [7001, 7002, 7004]
		RunState.queue_tool_reward(7003)   # 毒瓶（放置型）
		RunState.queue_tool_reward(7005)   # 小血瓶（使用型）
		var tmt := Timer.new()
		tmt.wait_time = 0.25
		tmt.one_shot = true
		tmt.timeout.connect(func():
			# R755：`--toolclaim` = 空栏详情页。延后清表，压过 battle_scene 的 `--tooldemo`
			# （那边会把工具栏塞满，同步清会被它覆盖）。
			if "--toolclaim" in args:
				RunState.traps = [-1, -1, -1]
			open()
			if "--tooldetail" in args or "--toolclaim" in args:
				_open_entry(0)
			elif "--toolfull" in args:
				_open_entry(0))
		add_child(tmt)
		tmt.start()
		return
	# R674：大宝箱「奖励道具 / 生命之种」二选一视图（难度 ≥ 11 才出现）。
	#   `battle.tscn -- --screenshot --keydemo --shotframe 200`
	if "--keydemo" in args:
		RunState.run_active = true
		RunState.pending_rewards = []
		RunState.queue_key_choice(6001)
		var tk := Timer.new()
		tk.wait_time = 0.25
		tk.one_shot = true
		tk.timeout.connect(func():
			open()
			if "--keylist" not in args:
				_open_entry(0))
		add_child(tk)
		tk.start()
		return
	# R469 出图：月亮 9180 / 精英战的删卡页 —— 卡组里前几张预先贴好附魔，
	# 核验「附魔标记与附魔数值都在」。两种不同附魔（颜色不同）才看得出确实是附魔。
	#   `-- --screenshot --deletedemo`
	if "--deletedemo" in args:
		RunState.run_active = true
		RunState.deck_ids = [8003, 8002, 8052, 9003, 9162, 8001]
		RunState.deck_mods = []
		RunState.ensure_deck_mods()
		RunState.enchant_deck_card(0, RunState.enchant_mod("damage"))
		RunState.enchant_deck_card(2, RunState.enchant_mod("costdown"))
		RunState.pending_rewards = []
		var didx := RunState.queue_deck_delete_reward(1)
		var tmd := Timer.new()
		tmd.wait_time = 0.25
		tmd.one_shot = true
		tmd.timeout.connect(func():
			open()
			if didx >= 0:
				_open_entry(didx))
		add_child(tmd)
		tmd.start()
		return
	# R636 出图：鸭血的就地复制视图。
	#   `-- --screenshot --dupdemo`            摊开卡组（还没选）
	#   `-- --screenshot --dupdemo --duppick`  已选 2 张（核验金框 / 序号 / 按钮文案）
	if "--dupdemo" in args:
		RunState.run_active = true
		RunState.relics = []
		RunState.skipped_relics = []
		RunState.deck_ids = [8003, 8002, 8052, 9003, 9162, 8001, 9018]
		RunState.deck_mods = []
		RunState.ensure_deck_mods()
		RunState.enchant_deck_card(0, RunState.enchant_mod("damage"))
		RunState.enchant_deck_card(2, RunState.enchant_mod("costdown"))
		RunState.pending_rewards = []
		RunState.pending_relic = -1
		RunState.pending_rewards.append({"kind": "relic",
				"id": RunState.DUCK_BLOOD_RELIC_ID, "state": RunState.REWARD_PENDING})
		var tmdu := Timer.new()
		tmdu.wait_time = 0.25
		tmdu.one_shot = true
		tmdu.timeout.connect(func():
			open()
			_claim_entry(0)
			if "--duppick" in args:
				_dup_toggle(0)
				_dup_toggle(2))
		add_child(tmdu)
		tmdu.start()
		return
	# R323 出图：牛奶附魔演示 —— 不碰卡组，直接造两份演示数据。
	#   `-- --screenshot --milkdemo`            整段动画（约 1.2s 后落定）
	#   `-- --screenshot --milkdemo --milkpin 900` 把进度钉在 900ms（一张已贴、一张在下落）
	if "--milkdemo" in args:
		RunState.run_active = true
		var pin := -1.0
		for k2 in args.size():
			if args[k2] == "--milkpin" and k2 + 1 < args.size():
				pin = float(int(args[k2 + 1]))
		# 两种不同附魔：颜色不同，玩家才看得出「这两张贴的不是同一种」
		RunState.milk_anim = [
			{"card_id": 8003, "ench": "costdown"},
			{"card_id": 8002, "ench": "damage"},
		]
		var tm := Timer.new()
		tm.wait_time = 0.25
		tm.one_shot = true
		tm.timeout.connect(func():
			_open_enchant_view()
			_ench_pin = pin)
		add_child(tm)
		tm.start()
		return
	if mode == "":
		return
	var forced := -1
	for k in args.size():
		if args[k] == "--r119card" and k + 1 < args.size():
			forced = int(args[k + 1])
	RunState.run_active = true
	RunState.relics = []
	RunState.skipped_relics = []
	RunState.pending_relic_drop = -1
	RunState.pending_rewards = []
	RunState.queue_relic_reward(6013)   # 叠加态的鸭（描述最长的一件，专治「介绍太长」）
	RunState.queue_card_reward("boss")
	RunState.queue_relic_reward(6005)
	# R440 出图：`--r440` 追加「暗动力」6054 —— 核验两处灰态：
	#   卡牌视图的「不可放弃」+ 副标题、列表视图「完成」置灰 + 红色提示。
	# 出图：`battle.tscn -- --screenshot --r119cards --r440 --shotframe 600`
	#       `battle.tscn -- --screenshot --r119 --r440 --shotframe 600`
	if "--r440" in args:
		RunState.relics.append(RunState.DARK_POWER_RELIC_ID)
	if forced > 0:
		# --r119card <id>：候选固定成同一张卡的三份 —— 复现「长描述 + 提及块」的排版
		for i in RunState.pending_rewards.size():
			var en: Dictionary = RunState.pending_rewards[i]
			if str(en.get("kind", "")) == "cards":
				en["candidates"] = [forced, forced, forced]
	# R444 出图：`--r444` 把三选一固定成三张**带字段**的卡 —— 钢铁卫士（超负荷 + 嘲讽，
	# 左 / 右两列都用到）、白狼（疾行，单字段）、魔像（嘲讽 + 次元）。
	# 候选来自 boss 池随机，靠运气截图基本截不到带字段的卡，等于没有核验手段。
	# 出图：`battle.tscn -- --screenshot --r119cards --r444 --shotframe 600`
	if "--r444" in args:
		for i in RunState.pending_rewards.size():
			var en4: Dictionary = RunState.pending_rewards[i]
			if str(en4.get("kind", "")) == "cards":
				en4["candidates"] = [8055, 9031, 9080]
	# R643 出图：`--r643mix` 三选一固定成「普通 / 稀有 / 史诗」各一张 ——
	# 核验缎带款式是否真的跟着稀有度走（改之前除史诗外全挂金缎带）。
	# 出图：`battle.tscn -- --screenshot --r119cards --r643mix --shotframe 600`
	if "--r643mix" in args:
		for i in RunState.pending_rewards.size():
			var en6: Dictionary = RunState.pending_rewards[i]
			if str(en6.get("kind", "")) == "cards":
				en6["candidates"] = [8037, 9222, 9031]
	# R614 出图：`--combocards` 把三选一固定成三张**传授**（正文「从全职业卡池组合
	# 一张卡。」，各自带「次元」字段）—— 核验奖励卡浮窗能同时查到「组合」与「次元」。
	# 出图：`battle.tscn -- --screenshot --r119cards --combocards --shotframe 600`
	if "--combocards" in args:
		for i in RunState.pending_rewards.size():
			var en5: Dictionary = RunState.pending_rewards[i]
			if str(en5.get("kind", "")) == "cards":
				en5["candidates"] = [8084, 8085, 8086]
	# R342 出图：`--r342relic` = 奖励列表里只放两件新道具
	# （核验徽章色：采集刀传奇橙金 / 火柴一般黄；以及长描述在行内的换行）
	# R398 出图：`--r119deck` = 月亮删卡视图（卡组摊开 + 一张带锁的月亮自己）
	if mode == "--r119deck":
		if RunState.deck_ids.is_empty():
			RunState.start_run([], GameLayers.LAYER_DEFAULT)
		RunState.pending_rewards = []
		if not RunState.deck_ids.has(9180):
			RunState.deck_ids.append(9180)
		RunState.queue_deck_delete_reward(1)
		RunState.pending_deck_edit = ""
	if mode == "--r342relic":
		RunState.pending_rewards = []
		RunState.queue_relic_reward(RunState.HARVEST_KNIFE_RELIC_ID)
		RunState.queue_relic_reward(RunState.MATCH_RELIC_ID)
	# R342 火柴：`--r119match` 造「持火柴」的三选一画面
	if mode == "--r119match":
		RunState.relics.append(RunState.MATCH_RELIC_ID)
		var left_n := RunState.MATCH_CHARGES
		for k3 in args.size():
			if args[k3] == "--matchleft" and k3 + 1 < args.size():
				left_n = int(args[k3 + 1])
		RunState.match_charge = maxi(0, left_n)
	if mode == "--r119chip":
		return
	var t := Timer.new()
	t.wait_time = 0.35
	t.one_shot = true
	t.timeout.connect(func():
		open()
		if mode == "--r119relic":
			_open_entry(0)
		elif mode == "--r119cards" or mode == "--r119match":
			for i in RunState.pending_rewards.size():
				if str((RunState.pending_rewards[i] as Dictionary).get("kind", "")) == "cards":
					_open_entry(i)
					_hover_card = 0
					break
		elif mode == "--r119deck":
			for i in RunState.pending_rewards.size():
				if str((RunState.pending_rewards[i] as Dictionary).get("kind", "")) == "deck_delete":
					_open_entry(i)
					break
		elif mode == "--r119pick":
			# R167：不设悬停，改用「已点选」—— 复现触屏上「点一下卡 → 看说明 → 待确认」的画面
			for i in RunState.pending_rewards.size():
				if str((RunState.pending_rewards[i] as Dictionary).get("kind", "")) == "cards":
					_open_entry(i)
					_hover_card = -1
					_pick_sel = 0
					break
		# R463 出图：--r463view 再切到「只看卡组」—— 与 --r119 / --r119cards 叠加，
		# 分别核验「返回 = 列表」与「返回 = 选卡页」两条来路。
		if "--r463view" in args:
			# 出图专用：`--r119` 那套演示不铺卡组，补一副（真局里卡组一定是满的）
			if RunState.deck_ids.is_empty():
				var demo_deck: Array[int] = [9003, 9006, 9086, 9162, 8001, 9007, 9010, 9001]
				RunState.deck_ids = demo_deck
				RunState.deck_mods = []
				RunState.ensure_deck_mods()
			_open_deck_viewer()
		_root.queue_redraw())
	add_child(t)
	t.start()


func _draw_entry_icon(e: Dictionary, center: Vector2) -> void:
	## R532：金币 / 最大生命 是「到账类」追加奖励，有专属图标
	## （`reward_icons/gold.png` / `maxhp.png`，与 core.png 同一套金环厚涂画风）。
	## 直接贴图、**不**再套色盾底 —— 色盾是「来源纹章」，这里要的是「东西本身」。
	var bonus_tex := _bonus_entry_tex(e)
	if bonus_tex != null:
		# 缩略图就是 64px（`_bonus_entry_tex` 里按同一尺寸生成）→ 1:1 贴，最清晰
		var s := 64.0
		_root.draw_texture_rect(bonus_tex,
				Rect2(center - Vector2(s, s) * 0.5, Vector2(s, s)), false)
		return
	# R577b：道具条目换用那件道具自己的图标（与金币 / 最大生命同一套 64px 缩略）。
	if str(e.get("kind", "")) == "relic":
		var rtex := UiAssets.relic_icon(int(e.get("id", 0)))
		if rtex != null:
			var s2 := 64.0
			_root.draw_texture_rect(rtex,
					Rect2(center - Vector2(s2, s2) * 0.5, Vector2(s2, s2)), false)
			return
	# R694：工具条目贴工具图标（战斗工具栏 / 商店格同一个取图口）；缺图才退回色盾。
	if str(e.get("kind", "")) == "tool":
		var ttex := UiAssets.trap_icon(int(e.get("id", 0)))
		if ttex != null:
			var s3 := 64.0
			_root.draw_texture_rect(ttex,
					Rect2(center - Vector2(s3, s3) * 0.5, Vector2(s3, s3)), false)
			return
	_row_badge(center, _entry_color(e))


func _bonus_entry_tex(e: Dictionary) -> Texture2D:
	## 只有这两种追加奖励有专属图；其余（卡牌组 / 删卡 / 道具）仍走色盾。
	var k := str(e.get("kind", ""))
	if k == RunState.BONUS_GOLD:
		return UiAssets.small_icon("reward_icons/gold", 64)
	if k == RunState.BONUS_HP:
		return UiAssets.small_icon("reward_icons/maxhp", 64)
	return null
