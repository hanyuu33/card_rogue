class_name GameEngine
extends RefCounted



signal action(kind: String, data: Dictionary)

const SIDE_SELF:= "self"
const SIDE_OPPONENT:= "opponent"
## R663：陷阱（放置型工具）的可布范围。
## **R763c 起 = false** —— 用户口径「陷阱类工具，需要可以放到对方场地上」：
## 我方与敌方场地都能埋，界面高亮 / 松手判定自动跟着变（都走 `trap_legal_cells`）。
## 仍然排除「敌人进不去的后排」= `forbidden_row_for(SIDE_OPPONENT)`（我方 row5）：
## 埋在那儿敌人永远踩不到，等于白丢一个消耗品。
## 单独一个常量而不是散在判据里：要收回去只动这一行。
const TRAP_SELF_HALF_ONLY := false

const GROW_CAP:= 4

## ── R930 暗影刺客扩展：「背击 / 埋伏」两个新机制 ──────────────────────────
## * **埋伏**（`AMBUSH_TRAIT`，夜刃 9293）：这张卡**可以直接放在敌方半场**（对方后排行
##   = HP 行除外）。判据口 `hand_place_allowed_for()` —— 引擎出牌 / 联机远端 / 界面高亮
##   三处共用，别再各写一份白名单（R285/R286 就是散在五处才漏的）。
## * **背击**（`BACKSTAB_TRAIT`）：普攻时若**同列**、且自己位于目标**背后**，这一击按卡面
##   倍率放大并附加各自的后续效果。判据口 `backstab_ok()`。
##   ⚠️ 倍率只乘在 `attack()` 的**局部变量**上 —— 不改卡面、不改 Placement，
##      所以「造成伤害增加为本次攻击」天然成立：转发 / 连击 / 多段不会重复吃倍率。
const AMBUSH_TRAIT:= "埋伏"
const BACKSTAB_TRAIT:= "背击"
const BASE_MERC_ID:= 9291          # 卑劣佣兵 2 费 2/7 程1 速2（普通）
const CHAIN_EXEC_ID:= 9292         # 锁链行刑者 3 费 3/12 程1 速2（普通）
const NIGHTBLADE_ID:= 9293         # 夜刃 3 费 8/3 程1 速1（史诗）
const VIPER_ID:= 9294              # 蝰蛇 2 费 2/7 程1 速1（稀有）
const BASE_MERC_MULT:= 2           # 卑劣佣兵：背击伤害 ×2
const BASE_MERC_ATK_DOWN:= 2       # 卑劣佣兵：背击命中后目标本回合力量 -2（R933）
const CHAIN_EXEC_MULT:= 2          # 锁链行刑者：背击伤害 ×2（R933 店长调整：3 → 2）
const VIPER_POISON_DMG:= 3         # 蝰蛇：中毒每跳 3
const VIPER_POISON_TURNS:= 2       # 蝰蛇：中毒持续 2 回合
const PEREGRINE_ID:= 9297         # 游隼 2 费 8/1 程1 速2（稀有 · 森林精魄，森林唯一带背击的单位）
const PEREGRINE_MULT:= 2          # 游隼：背击伤害 ×2，命中后这张卡返回手卡

var state: FieldState
var current_side:= SIDE_SELF
var turn_number:= 0
var turn_total:= 0   # 全局半回合计数（双方回合各 +1；暗影狩猎「上回合触发过工事」的判定基准）
var opp_turns:= 0
## R505 恐惧收割（9234）：这张卡**自己**造成的那一下不计入「本回合打中被标记目标 3 次」。
## 单目标技能走 `_op_deal_damage`，结算前置 true、结算完置回 —— 只有那一下被跳过。
var _harvest_off:= false
var over:= false
var result:= ""
var result_reason:= ""
var ai_enabled:= true
## R360：死亡效果延迟结算（**只影响时机，不改逻辑顺序**）。
## 根因：`_destroy()` 里死亡是同步跑的，而界面要等击破演出（`DESTROY_HOLD_MS` + 幽灵淡出）
## 才把那把卡抹掉 —— 于是「辅助刃」这类回手死亡先出现在手卡、场上那张卡还站着。
## headless（单元测试 / 回放）保持 false → 同步结算，断言不受影响；
## battle_scene 只对**单机战斗**置 true，由击破演出到点调 `flush_death_effects(cell)`。
## ⚠️ 联机镜像模式必须保持 false：两侧靠同一份 action 序列对齐，不能掺本地动画时间。
var defer_primal_effects := false
var primal_queue: Array = []
## R646：**在播的段**，FIFO（先发射的先落地、先结算）。
## 用户口径「土元素的动画有点慢，播放间隙调为 30ms」→「不减少停留，而是下一段更快发射」：
## 每段的飞行 / 爆发时长一律照旧，只把「下一段起手」的节流压到 `PRIMAL_LAUNCH_GAP_MS`
## （见 `battle_scene`），于是前一段还在演时后一段已经出发 —— 单槽装不下这件事，
## 必须允许同时有多段在播。
var primal_active: Array = []

func has_pending_primal_effects() -> bool:
	return not primal_queue.is_empty() or not primal_active.is_empty()

func has_active_primal() -> bool:
	## 这一批是不是已经开跑了（有段在飞 / 在爆）。界面的首段判据读它。
	return not primal_active.is_empty()

func can_launch_primal_next() -> bool:
	## 目标要**发射那一刻才选**的段（火元素：每段重新挑存活敌人）不许抢跑 ——
	## 它在飞的时候前一段可能已经把目标打死，提前选就会打在尸体上。
	## 土元素的目标是入场时一次性分配的（`_earth_primal_enter`），所以能连射。
	for hit: Dictionary in primal_active:
		if bool(hit.get("random", false)):
			return false
	return true

func next_primal_hit() -> Dictionary:
	## ⚠️ 不再「active 非空就返回空」—— 连射时允许多段同时在飞；
	## 但每次出队都立刻入 active，同一段不会被取出两次。
	while not primal_queue.is_empty():
		var hit: Dictionary = primal_queue.pop_front()
		if bool(hit.get("random", false)):
			var alive: Array[Vector2i] = []
			for cell: Vector2i in state.board:
				var q: Placement = state.board[cell]
				if q.owner != SIDE_SELF and q.health > 0:
					alive.append(cell)
			alive.sort()
			if alive.is_empty():
				continue
			hit["target"] = state.board[alive[rng.randi_range(0, alive.size() - 1)]]
		var target: Placement = hit.target
		var cell := _cell_of(target)
		if cell.x < 0 or target.health <= 0:
			continue
		hit["cell"] = cell
		primal_active.append(hit)
		return hit
	_check_game_over()
	return {}

func resolve_primal_hit() -> void:
	## FIFO：先发射的那段先落地。同批 `count` 相同 → travel 相同 → 落地顺序与发射顺序一致，
	## 所以 `pop_front()` 拿到的正是「此刻真正落地的那一段」。
	if primal_active.is_empty():
		return
	var hit: Dictionary = primal_active.pop_front()
	var target: Placement = hit.target
	if _cell_of(target).x >= 0 and target.health > 0:
		_hit_unit(target, int(hit.amount), str(hit.source), true, false)
		_destroy_dead()
	_check_game_over()

var defer_death_effects:= false
## R360：待结算的死亡效果 —— `cell -> Array[Callable]`。
## 用格子当键、而不是一条全局队列：同一帧死两个单位时，各自的死亡要等**自己那张卡的**
## 击破演出到点才结算，不会因为先播完的那个把后面的一起跑掉。
var _death_effects:= {}
## R472（用户口径「有死亡召唤单位的敌人死亡会直接结算游戏」）：排队中的**加卡型**
## 死亡效果还有几个没结算。> 0 时胜利判定一律延后 —— 先让召唤 / 加卡把场上的卡
## 补回来，再看「清场没清场」。伤害类死亡效果（食尸鬼扣血 / 机械群伤）**不进这个
## 计数**：它们不改变「场上还有没有卡」，晚一点结算不影响胜负，也就不该拖慢结算。
var _death_card_pending:= 0
## R245：本场战斗的节点类型（"battle" / "elite" / "boss"）。
## 由 battle_scene 按**关卡 tier** 写入一次；引擎不自己读 RunState.pending_node ——
## 单关演示 / 单元测试都能显式指定，判据只有一处（`_courage_active()` 的消费方）。
var battle_kind:= "battle"
## R356：本关的胜利条件是否为「击破指定 Boss」（启示者 9200；0 = 不是）。
## 第三层 Boss 关的敌方 HP 是 ∞（`enemy_hp_infinite`），直击永远打不空 ——
## 不留这条，玩家绕开本体一路糊脸就能跳过整场三阶段。battle_scene 按关卡表写入。
var win_on_boss:= 0
## R356：本关敌方 HP 为 ∞。置位后 `_damage_player` 对**敌方 HP** 不再扣血，界面显示「∞」。
var enemy_hp_infinite:= false
## R311 水晶骰子（6040）：本场战斗是否来自「?」房（battle_scene 写）。
## `dice_roll` / `dice_energy_turns` 在 `apply_battle_start_relics()` 里定；
## 没持有道具 / 不是「?」房 → 0，一切照旧。
var dice_battle:= false
var dice_roll:= 0
var dice_energy_turns:= 0
## R311 不锈钢盆（6041）：剩余点数（0 = 没有盆）。
## battle_scene 从 `RunState.basin_charge` 灌入；承伤时递减，`basin` 动作回写界面。
var basin_charge:= 0
## R467：这一次伤害的「落地点」（枭熊跃击）。非 -1 时 `_hit_unit` 会把它塞进
## `fx_impact` → 界面把伤害数字排到**落地那一帧**（否则又是「字比人先到」）。
var _hit_land:= Vector2i(-1, -1)
## R313：**技能卡结算作用域**（深度计数）。快速符文的百分比只认技能伤害 ——
## 效果卡 / 陷阱 / 反伤打出来的伤害不享受。
## ⚠️ 用深度而不是布尔：回响会嵌套重放同一张技能卡，布尔会在内层退出时提前关掉。
var _spell_scope_depth:= 0
## R670：**当前正在结算的技能卡**（`_run_spell_effect` 打开作用域时设置 / 退出时还原）。
## 界面靠它把 `fx_impact` 里那坨统一的紫色爆点换成「按卡面 color 分的通用施法图」——
## 29 张伤害技能共用一条 source「技能」，界面本来分不出是哪张牌、什么属性。
## ⚠️ 纯读取：只进事件载荷，不参与任何数值结算，也不掷随机数 → 回放确定性不受影响。
var _spell_card_ctx: CardData = null
## R661：快速符文「加倍」的**基数缓存** —— `_spell_dmg()` 里「还没加符文、还没乘猫鼠」的值。
## ⚠️ 不能从最终数值反推：`_hit_unit()` 里补差额时 amount 已经被侦察塔 / 极速的易伤抬过，
##    而 `f(B)=B+floor(B·p/100)` 的像会**跳过一些整数**（p=15 时 f(15)=17，16 无解）——
##    反推常常无解，一返回 0 就等于让「加倍」整段消失（比不修更糟）。
## -1 = 这次结算没有可用基数（退回到反解 / 旧公式两级兜底）。
var _swift_rune_base_cached:= -1
## R314 lucky 7（6045）：当下这一轮是否处在「生效回合」。
## ⚠️ 由**我方回合开始**置位 / 复位，敌方回合**不清** —— 见常量区的口径说明。
var _lucky7_active:= false
## R315 爆米花（6046）：本回合**还没有**以敌人 / 敌人所在格为目标使用技能。
## 每个我方回合开始置 true；一旦有这么一次技能就置 false；回合结束时按它决定下回合多抽。
var _popcorn_quiet:= true
## R315 爆米花：**下个我方回合**的额外抽牌张数（回合结束时累加、下回合开始消费清零）。
## 不复用 `state.self_next_draw`：那条日志写死了「负重减轻」，混用会张冠李戴。
var popcorn_draw:= 0
## R316 极速（9171）：「本回合所有敌人受到伤害 +N」的当前值（0 = 没加成）。
## 由 `极速` 结算时按「抽到的 0 费张数」累加；**回合结束清零**（与本回合其它一次性 buff 同口径）。
var _rapid_enemy_bonus:= 0
## R317 身法（9173）：本回合剩余时间**不能使用盟友 / 工事卡**（回合结束复位）。
var _no_unit_play_this_turn:= false
## R580 猫鼠游戏（9190）：下回合自己技能伤害 ×2，与所有加算加成**乘算**。
## 打出时只记 pending；`_begin_turn(SIDE_SELF)` 翻成 active 并清 pending（一个我方回合后自然失效）。
## 只在技能卡结算作用域里生效（`_in_spell_scope()`），不碰单位攻击 / 反伤 / 场地伤害。
var spell_mult_pending:= 1
var spell_mult:= 1
## R317 淘汰（9174）：等玩家从**卡组**挑一张盟友 / 工事变成「素体」（UI kind = "eliminate"）。
var eliminate_pending:= false
## R957h 能量物质（9299）：等玩家从**卡组**挑一张变成「聚能炮击」（UI kind = "energymatter"）。
## ⚠️ 与 `eliminate_pending` **各用各的字段**（两张卡都是单选，但字段必须分开；混用会在取消时清错状态）。
var energy_matter_pending:= false
## R966：淘汰 / 能量物质把**抽牌延后到选卡之后**（卡面语序就是「变 → 抽」）。
## 施放时只记账不抽，`*_pick` / `*_cancel` 结算完再按这个数补抽；取消也照抽。
## ⚠️ 与上面两个 pending 一样各用各的：清错字段会把另一张的抽牌整段吞掉。
var eliminate_draw_pending:= 0
var energy_matter_draw_pending:= 0
## 界面文案用：上一次结算补抽了几张（`eliminate_pick` 返回 bool，抽牌数只能另外报）。
var eliminate_last_drawn:= 0
var energy_matter_last_drawn:= 0
var log: Array[String] = []
var rng:= RandomNumberGenerator.new()
var self_relics: Array[int] = []
var _unit_played_this_turn:= false
var turn_dmg_bonus:= 0
var duck_revive_chance:= 100
var turn_spell_bonus:= 0
## R341 鹿首标本（6049）：本场战斗累计的「技能与场地伤害 +N」层数。
## 每个我方回合开始 +1（`_begin_turn`）。**只在战斗内累计** —— 引擎一场一个实例，
## 换场自然归零，不需要额外复位（道具本身跨战斗保留，层数不保留）。
var deer_bonus:= 0
var _rice_used:= false
var crow_pending:= false
var whale_pending:= false
var revive_pending:= false   # 复活术（9078）：等玩家从弃牌区选盟友
var revive_remaining:= 0     # 还要选几张（蓄力让这张卡生效 2 次 → 2 张，一张一张选）
var overhaul_pending:= false   # 返修（9127，R188）：等玩家从弃牌区选盟友/工事
var overhaul_remaining:= 0     # 还要选几张（蓄力让这张卡生效 2 次 → 2 张，一张一张选）
var shadow_step_pending:= false   # 暗影步（9121）：等玩家从弃牌区选一张（任意 kind）
var shadow_step_remaining:= 0     # 还要选几张（蓄力让这张卡生效 2 次 → 2 张）
var shadow_step_label:= "暗影步" # 面板标题（复用复活术那套面板时区分文案）
var focus_pending:= false      # 专注（9122）/ 负重减轻（8066，R201）：等玩家从**抽牌库**里选 N 张卡移除
var focus_remaining:= 0        # 还要移除几张
var focus_total:= 0            # 本层面板总共要移除几张（文案用：专注 2 / 负重减轻 1）
var focus_draw_bonus:= false   # 负重减轻（8066，R201）：选完后下个回合开始多抽 1 张（focus_pick 完成时发放）
var focus_label:= "专注"       # 面板文案标签（专注 / 负重减轻）；battle_scene 按它切标题与提示
## R298 合体 9167：场上目标已选、等玩家从**卡组**挑一张「素体」的待办（UI kind = "merge"）。
## `merge_hand_index` / `merge_cell` 在面板期间一直留着 —— 面板确认后由 battle_scene 用它们
## 调 `use_spell()`，付费 / 弃牌 / 出牌计数 / 次元判定全部交回 use_spell 统一收尾。
## R300 激发 8077：重入保护 —— 它自己造成伤害，若某张敌方死亡反过来改造了我方卡，
## 会再次走进 `_inspire_tick()`。这个标记保证「一次结算不会被自己递归放大」。
var _inspire_busy:= false
var merge_pending:= false
var merge_hand_index:= -1
var merge_cell:= Vector2i(-1, -1)
var merge_body_atk:= -1        # 面板选中的素体力量（-1 = 未预取 → 自动取卡组第一张）
var merge_body_hp:= -1         # 面板选中的素体生命（同上）
var merge_body_name:= ""       # 面板选中的素体名（日志 / 目标失效时的提示）
var whale_remaining:= 0
var foresight_mode:= false  # 预判（9097）：等玩家选效果①/②
var wish_pending:= false    # 许愿（9168）：等玩家从**卡组**选一张卡加入手卡
## R766 懊悔（9265）：等玩家从**弃牌区**选一张其他职业卡，让它消失（本场移除）。
var regret_pending:= false
## R761 招募（9264）：等玩家从**三个其他职业的盟友**里选一张加入手卡。
## 候选是**独立副本**（`_new_own_card`），且只在这里存一份 —— 面板只是把它画出来。
var recruit_pending:= false
var _recruit_cards: Array = []
## R773 呼唤（9266）：**本场战斗内每回合费用 +N**（打出几张叠几层）。
## ⚠️ 与「应急电源 9170」那种 `state.energy +=` 不是一回事 —— 那是「这一回合多出来的」，
##    回合结束重置就没了；卡面写的是「本局」，所以必须记在这里，由 `_begin_turn` 发费时
##    叠加、`max_energy()` 算进分母。每个新 GameEngine = 一场新战斗 → 自然复位。
var _battle_energy_bonus:= 0
## R872 即兴演奏（9287）：还要在**几个回合开始**各塞一张随机音符（每回合 -1，归零即停）。
## 引擎实例 = 一场战斗 → 新战斗 / 读档重进自然复位，不跨战斗、不进存档。
var _improv_left:= 0
var _steel_stamp_used:= false  # R307 思想钢印：本场战斗是否已经救过一次（每场一次）
var _thorn_ring_turn:= -1      # R307 荆棘指环：上次触发是第几回合（每回合一次）
var _spike_wall_turn:= -1      # R827 刺墙：上次触发是第几回合（每回合一次）
var _knight_sword_fired:= false  # R383 骑士剑：本场战斗的第一次击杀是否已发生（每场一次）
var _scroll_used:= false   # R806 法术卷轴：本场战斗的第一次「用技能卡」是否已发生（每场一次）
## R810 太阳指环（6082）：重入保护。它自己造成伤害 → 若某只敌人被这一下打死、死亡效果
## 又对敌人补了一刀，`_hit_unit` 会再走回本 tick。这个标记保证一次结算不被递归放大。
var _sun_ring_busy:= false
var _sun_ring_used:= false   # R812：每场战斗只放一次（引擎即一场战斗，天然复位）
## R810 海妖鱼叉（6083）：同上。自己补的那 HARPOON_DMG 点**不许**再算一次计数，
## 否则「第 3 次 → 补 6 点 → 这一下又算第 4 次」会滚成雪球。
var _harpoon_busy:= false
## R810 缺陷时钟（6084）：本场战斗**已打出的牌数**（只数我方、只数有实体的牌）。
## 每个新 GameEngine = 一场新战斗 → 自然复位，不跨战斗、不进存档。
var _clock_plays:= 0
## R810 缺陷时钟：第 12 张牌已打完 → 等**这一张彻底结算完**再换回合（见 `_clock_maybe_switch`）。
var _clock_pending:= false
## R942 缺陷时钟：挂起期间的「只记一次日志」保险丝（这张牌还要玩家点选，
## 每帧的 `clock_flush()` 都会空跑一遍判据，没有它会刷满 battle log）。
var _clock_hold_logged:= false
## R887 残像：手牌里**发生过几次变形换实例**（每次真正替换 `state.hand[i]` +1）。
## 为什么要给界面一个显式计数：界面 `_hand_sync` 按**手牌 id 序列**做差分，
## 「9290 变成 9122」在它眼里是「9290 离手了」→ 会误播一次「残像飞向弃牌堆」，
## 而实际上那张牌还在手里、只是换了身份。界面读这个计数变化 → 静默同步快照，
## 变形演出交给它自己的淡紫闪光（`battle_scene._ai_flash`）。
## 纯计数、不参与任何结算；每个新 GameEngine 归零。
var afterimage_morph_seq := 0
# R990：技能卡**结算前**的手牌对象快照 —— `_use_spell_body` 拍、`_afterimage_tick` 读一次即弃。
# 只用来回答一件事：手牌里这张残像是不是「这张技能卡打出去之前就已经在手里」。
var _afterimage_pre_hand: Dictionary = {}
var _afterimage_pre_hand_valid := false

var _wild_totem_atk:= 0   # R745 野性图腾：本场已用出的那份力量加成（0 = 还没用；引擎每场重建 → 自动复位）
## R752：**选卡型工具**（万能牌 7009 / 神秘牌 7011）的待选状态。
## 与 `wish_pending` 那批并列，但触发口在**工具栏**而不是手牌（`begin_tool_pick`）。
##   * `tool_pick_kind` —— "" = 没有待选；"deck_copy" / "random3" = 正在选什么；
##   * `tool_pick_id`   —— 触发它的工具 id（日志 / 提示用）；
##   * `_tool_pick_deck` —— deck_copy 的候选：抽牌库**下标**（顺序即牌库顺序）；
##   * `_tool_pick_cards` —— random3 的候选：已经摇定的 3 张卡（**必须**在开面板那一刻就定下来，
##     否则「开一次面板摇一次」会让同一份存档读两次出现两组不同的卡）。
## ⚠️ 选卡期间**工具还在工具栏里**（`RunState.traps` 没动）：确认才由界面摘槽，
##    取消就什么也没发生 —— 一个消耗品不能因为「打开了面板又关掉」而消失。
var tool_pick_kind := ""
var tool_pick_id := 0
var _tool_pick_deck: Array[int] = []
var _tool_pick_cards: Array = []
## R958：`random3` 的**跨开合缓存** —— 键（槽位；无槽位时退回工具 id）→ 抽定的卡池下标。
## 上面那句「必须在开面板那一刻就定下来」只做到了「一次打开内固定」：取消会走
## `tool_pick_cancel()` 把候选清空，再打开就重新 `rng.randi()`。于是同一件工具能免费换到
## 满意为止，还顺手把战斗随机链往前推（同种子重跑的下一次结果因此改变）。
## 存**下标**不存卡对象：重开要重新 `_new_own_card()`，否则第二次会拿到一张已经进了
## 手牌 / 弃牌堆的旧实例。
var _tool_pick_offer: Dictionary = {}
var _three_bots_destroyed:= 0  # R534 三个机器人：本场战斗已破坏的己方盟友数
## R393：本场战斗里，哪些**卡 id** 的「首次击杀」成长已经结算过。
## 每个新 GameEngine = 一场新战斗，`start_game()` 清空 → 「每场战斗首次」自然成立。
## 按 id 而不是按单位实例：同名两张不会在同一场里各刷一次本局永久成长。
var _first_kill_growth_done:= {}
var foresight_pick:= false  # 预判①：等玩家从弃牌区选一张 0 费技能卡
var foresight_vanish:= false  # 预判①选完后：把本卡从弃牌区移除（本卡消失）
## R292：拒绝命运（9098）改成**自动结算**（丢光手卡 → 弃牌区所有 0/1 费卡按顺序回手），
## 原来那套「等玩家从弃牌区选回 N 张」的待办字段（fate_pending / fate_count）已删。
var endless_pending:= false  # 无尽黑暗 9114（R70）：等玩家从**手牌**里选 1 张弃掉
var rebirth_pending:= false  # 新生 9148（R222）：等玩家从**手牌**里选 1 张使其消失
var rebirth_remaining:= 0    # 本层面板还要消失几张（效果区几张新生就几张）
## R271 创意 8070：回合开始「选一张手卡变成随机可改造卡」的待办（UI kind = "creation"）。
var creation_pending:= false
var creation_remaining:= 0
## R271 量产型代达罗斯 8074：入场「选一张手卡变成聚能炮击」的待办（UI kind = "cannonize"）。
var cannonize_pending:= false
var cannonize_remaining:= 0
var cannonize_src:= ""
## R331 惊喜运单 8079：回合开始「选卡组一张卡变成随机卡入手」的待办（UI kind = "surprise"）。
## 与创意 8070 / 新生 9148 同形态：`_surprise_tick()` 开面板，`surprise_pick()` 结算。
## ⚠️ 与 `cannonize_pending` 各用各的字段（混用会在取消 / 连开时清错状态）。
var surprise_pending:= false
var surprise_remaining:= 0
## R404 涂装机器人 8080：入场「选场上其他一个友方单位变成随机机械之心单位」的待办。
## 与上面几个选**手牌 / 卡组**的 pending 不同，这个选的是**棋盘格** → UI 走格子高亮 + 点击。
var paint_pending:= false
var paint_src:= Vector2i(-1, -1)   # 机器人自己那格（候选要排除它 = 卡面的「其他」）
# R949：播报用名字 —— 母卡本体入场 = 「涂装机器人」，组合产物触发 = 「涂装」
#   （产物本体不是 8080，横幅上写「涂装机器人」会让玩家以为是那张卡又来了）。
var paint_label:= "涂装机器人"
var _aether_left:= 0
var _aether_used:= false
var _stoneskin_left:= 0
# 「每回合第 X 次」的 X = 效果区张数 → 用计数记录本回合已触发几次（回合开始归零）。
# R692：「飓风咆哮」改成**每次**使用效果卡都触发（不再数次数），只剩和风守护还用这个计数。
var _space_fires:= 0
# 风元素（9082）：技能结算窗口 —— 窗口内只要有伤害落在敌方身上就记一次（见 _mark_spell_enemy_hit）
var _spell_active:= false
var _spell_hit_enemy:= false
# R490 陨石术（9077）：窗口内**落地一段实际伤害**记一笔（不分敌我，见 _mark_spell_damage）
var _spell_dmg_hits:= 0
# 流星雨（9083）：本次施放消耗的费用（X）—— 在 _pay 之前抓取（见 use_spell / remote_spell）
var _x_spell_value:= 0
# 火墙术（9084）：正在燃烧的横行。每项 {side, row, pass_dmg, dealt}；
# dealt 记录每个单位已从这面火墙吃到的伤害；同一单位的累计上限记在 rec["cap"]，
# 由施放时的实际伤害算出（R387）—— 附魔加伤会把上限一起抬高。
# 熄灭时机 = 施放方的下次回合开始（_begin_turn → _clear_fire_walls）。
var _fire_walls: Array = []
## R840：`place()` 落位回调投递进来的待结算单位（见 `_flush_fire_enter()`）。
## 用队列而不是直接递归：灼烧里若连锁召唤（护盾生成器 / 死亡召唤），新单位重新入队，
## 由同一轮 while 继续处理 —— 递归调用会一路爆栈，而且结算顺序会倒过来。
var _pending_fire_enter: Array = []
var _fire_enter_busy:= false
var _egg_follow_busy:= false
# R1021：跟蛋的重入闸 —— `_egg_follow_pitcher()` 自己也会 `state.move_unit()`（搬蛋），
# 那一下同样会触发 `on_unit_moved`，只是回调里的 `p` 是蛋、不是投手（已被早退挡住）。
# 这道闸是第二层保险：以后若有人让蛋也能「带东西」，不至于递归搬来搬去。
# 蓄力（9085）：该方「下一张技能多结算几次」的待用层数（按阵营记账，用掉即清）。
# 结算次数 = 1 + 层数（1 层 = 生效 2 次）；见 _charge_add / _charge_take。
var _charge: Dictionary = {}
# R145：**最近一次真正落到玩家 HP 上**的伤害（减伤 / 挡下之后的值）。
# `attack_hp` 与各处「溢出伤害」发出的 `action.emit("hp"/"trample")` 要报
# 「实际掉了几点」，而不是「攻击力是多少」—— 只扣 1 点却飘一个「-12」是错的。
# 0 = 这一笔被完全挡下（森林守护 / 闪躲吸收）。
var _last_hp_damage:= 0
var growth_cfg: Dictionary = {}   # 关卡成长曲线配置（空 = 不启用）；只对敌方单位生效
var _growth_stacks:= 0            # 已累计的成长层数（+1 层 = 每人 +inc 攻击力）

const DUCK_REVIVE_STEP:= 25

const BLAZE_DUCK_ID:= 9020
const BLAZE_DUCK_DAMAGE:= 10

const HEALER_TRAIT:= "治疗"
const KILN_TRAIT:= "孵化"
const KILN_CARD_ID:= 9025
# ---- 「太阳熔炉」关卡（R135 建；R856 上调第二层·精英敌人-简单）----
# 与「哈气」那种**效果卡**不同，这里的双动来源是**场上的工事单位**赫利俄斯：
# 它在场 → **场上所有「量产型」卡** ① 一回合行动两次 ② 受到的技能伤害 -2（最少 1）。
# 两条都以「赫利俄斯还在场」为前提：行动数在 FieldState.unit_actions 里实时判定，
# 减伤在 `_unit_damage_taken` 里实时判定 —— 拆掉它两条立刻断，不需要任何收尾钩子。
# ⚠️ R856 起取消「每回合结束回复 2 点生命」（原 SUN_FORGE_REGEN 常量已删）——
#    用户口径：回血在双动压力下等于逼玩家先拆塔，技能减伤才让「先清小兵」也能走。
# ⚠️ R856 起受惠者从「量产型俄倪厄（9131）」扩到**整个量产型族** —— 判据是
#    `is_mass_produced()` 唯一口，别在这里写 `id == 9131`。
const SUN_FORGE_HELIOS_ID:= 9130   # 赫利俄斯（太阳装置；R969 起是**盟友** 4/70 程1 速1）
const SUN_FORGE_FURY_ID:= 9131     # 量产型俄倪厄（盟友 5/45 程1 速1）
const SUN_FORGE_ACTIONS:= 2        # 赫利俄斯在场时，量产型每回合的行动次数
const SUN_FORGE_SPELL_REDUCE:= 2   # 赫利俄斯在场时，量产型受到的技能伤害减免量
const MASS_PRODUCED_TRAIT:= "量产型"  # 「量产型」族的 trait 写法（另一来源是名字前缀）

# ---- 「鸭蛋投手」关卡（R856，第一层·普通敌人-困难）----
# 一对卡：投手 9284 + 金鸭蛋 9285。三条状态全部由**蛋**这一侧记账：
#   投手**持蛋**（场上有属于它、`egg_held` 仍为真的蛋）→ 整条行动换成「扔蛋」；
#   投手**无蛋** → 移速 3、每个自己回合开始力量 +3（`_egg_pitcher_tick`）；
#   蛋**被破坏** → 玩家随机史诗卡 + 投手当场重获蛋（`_golden_egg_death`）；
#                   投手的**随机回后排**另外挂 pending，等到**玩家回合开始**才结算
#                   （`_egg_pitcher_relocate_tick`，R944 店长口径）。
# ⚠️ 「持没持蛋」**不挂在投手上**：多一个 `holds_egg` 布尔就会与蛋的实际状态各记一份，
#    迟早对不上（扔出去了没清 / 蛋被别人挪走了没发现）。唯一判据 = `_golden_egg_of()`。
# ⚠️ 蛋的血量**不吃难度加成**（卡面「任何难度血量恒定为 3」），豁免在
#    `RunState.scaled_enemy_card()`；这里的三条常量都只是数值，别在别处再写一遍。
const EGG_PITCHER_ID:= 9284           # 鸭蛋投手（盟友 6 力 / 55 血 / 程 1 / 速 1）
const GOLDEN_EGG_ID:= 9285            # 金鸭蛋（工事 0 力 / 3 血 / 程 0 / 速 0）
const EGG_PITCHER_EGGLESS_SPEED:= 3   # 无蛋形态的移动速度（卡面「移动速度变为 3」）
const EGG_PITCHER_FURY:= 3            # 无蛋形态：每个自己回合开始力量 +3（无上限）
const GOLDEN_EGG_HIT_CAP:= 1          # 蛋受到**非攻击**伤害时，单次最多受这么多
const CERAMIC_CARD_ID:= 9026
# R259：场上该方陶瓷鸭达到这个数（>=3）时，鸭子窑不再四邻各刷一只（鸭海滚雪球），
# 改为相邻空格里随机挑一个只召唤 1 只，并给所有陶瓷鸭 +1 血量（见 _kiln_hatch）。
const KILN_CROWDED_COUNT:= 3
const EGG_CARD_ID:= 9022

# R340：鸭蛋（9022，鸭窝 9069 产出）在我方回合开始仍存活 → 原地变成「宠物鸭」（9177）。
# 它 3 攻 15 血、程 1 速 1，并**代替我方 HP 承受伤害** —— 判据接进 `absorbs_for_hp()`，
# 与森林守护 / 铁栅栏 / 大树守卫走同一条通道（战场绿环与伤害结算同源，不会两处漂移）。
const PET_DUCK_ID:= 9177
const PET_DUCK_TRAIT:= "宠物鸭"
# R692：鸭妈妈 9250（森林精魄 · 4 费稀有盟友）→ 使用时在**两侧**各召唤一只小鸭 9251。
# 小鸭是 token（rarity 5，不进奖励池），入场时使手卡里随机一张效果卡费用 -1。
const DUCK_MOTHER_ID:= 9250
const DUCKLING_ID:= 9251
# ---- 「钢铁要塞」关卡（R149，第二层精英困难）----
# 量产型赫卡同克瑞斯（9133）上场就带铸造倒计时：**我方回合结束** -1，
# 减到 0 → 破坏自身并在**原地**立起一座钢铁要塞（9134，工事 5/100 程2 嘲讽）。
# ⚠️ **这不是死亡**：只有「倒计时走完」这一条路径会铸出要塞。被玩家提前打掉
#    走的是常规 `_destroy`，什么都不留下（卡面 effect_text 已写明这一条），
#    所以刻意**不进 `_deathrattle`** —— 进那里就变成「怎么死都要塞照出」。
const FUSE_TRAIT:= "铸造"           # 只做标记（与「死亡 / 孵化」同套路），回合数在引擎
const HECATE_ID:= 9133              # 量产型赫卡同克瑞斯（盟友 3/60 程1 速1）
const HECATE_ARMOR_GAIN:= 10        # R778：每回合给随机一个**其他**友方单位 +10 护甲
const HERMES_ID:= 9140              # R780：赫尔墨斯（第二层·赫尔墨斯的试炼；R1049 起该关为普通困难，与废料场互换档位）
const HERMES_DMG_CAP:= 20           # R780：每回合最多受到 20 点伤害
const HERMES_MASS_ID:= 9188         # R780b：量产型赫尔墨斯（同一条上限）
const STEEL_FORTRESS_ID:= 9134      # 钢铁要塞（工事 5/100 程2 速0，嘲讽）
const FUSE_TURNS:= 5                # 铸造倒计时的初始回合数（与卡面 effect_text 同源）
# ---- 「赫菲斯托斯工坊」关卡（R150，第二层 Boss；R225 上调）----
# 赫菲斯托斯（9135，盟友 5/120 程1 速1）带「锻造」trait，两条效果挂在两个**唯一口**上：
#   ① **亲手击杀**敌人 → 在**己方半场随机空格**锻造一只量产型俄倪厄（9131，5/45）
#      —— 挂 `_credit_kill`（击杀记功唯一口），并**清零**空转计数；
#   ② 连续 FORGE_PERIOD 个**我方回合**没能亲手击杀 → 力量 +1、攻击距离 +1（永久累计）
#      —— 挂 `_forge_tick`（`end_turn` 的 SIDE_SELF 分支，与 R149 铸造倒计时同一处）。
# ⚠️ R225 用户口径：周期从 3 改成 **1（每回合）** —— 它每挨过一个没击杀的我方回合
#    就长 1 力 1 程；同时 Boss 获得「践踏」（见下），清不干净前排就一路被穿到脸。
# 于是这关的取舍是：往前顶着送头（它一直在杀 → 一直在生小兵），还是缩着不接触
#   （它杀不到 → 每回合自己长 1 力 1 程，射程越长越难躲）。
# ⚠️ 射程记 `Placement.forge_range`（走 `effective_range`），**不写回 card**。
const HEPHAESTUS_ID:= 9135        # 赫菲斯托斯（第二层 Boss）
const FORGE_TRAIT:= "锻造"         # 只做标记（与「沉睡 / 铸造」同套路），数值放 Placement
const FORGE_PERIOD:= 1            # 连续几个我方回合没击杀 → 成长一次（R225：3 → 1）
const FORGE_ATK:= 1               # 每次成长：力量 +1（走 atk_buff，永久累计无上限）
const FORGE_RANGE:= 1             # 每次成长：攻击距离 +1（走 Placement.forge_range）

# ---- R225：践踏（trample）----
# 带「践踏」trait 的单位**普通攻击**击杀敌对单位时，超出对方剩余生命的伤害**不丢弃**，
# 而是沿**击杀目标所在的那一列继续往深处传**（从攻击者一侧往对方后排方向）：
#   * 逐个结算同列的下一个敌对单位（空网格跳过，先遇到的先吃），
#     打死一个就把剩余伤害继续往下传；
#   * 遇上一个没被打死的单位 → 溢出到此为止（它吃满）；
#   * 整列都打穿了 → 剩下的伤害直击对方 HP（走 `_damage_player`，与既有溢出同口径，
#     石肤 / 护心 / 荒野形态等减伤链照常生效）。
# 只挂**普通攻击**（`attack()`）—— 技能 / 效果 / 直击 HP 不触发（用户口径「攻击击杀」）。
# 非践踏单位保持原规则：只有「被击穿的是对方**后排**单位」时溢出才漏到 HP。
const TRAMPLE_TRAIT:= "践踏"       # 只做标记（与「锻造 / 铸造」同套路），无数值字段

# ---- R228：「废料场」关卡（第二层 · 精英困难，R1049 与赫尔墨斯的试炼互换档位）----
# 拾荒者（9151，盟友 4/50 程1 速1）带「拾荒」：**己方回合开始时**，各给一个
#   「拾荒者以外」的**己方**单位一次改造（+SCAVENGER_ATK 攻 / +SCAVENGER_HP 血）。
#   目标走引擎 rng（回放同种子可复现）；除了拾荒者自己没别人时跳过、只打日志。
# 废弃机器人（9152，盟友 5/40 程1 速1）带「废铁」：**每次被改造** → 对**所有敌方单位**
#   （= 机器人这一方的对侧）各造成 WASTE_BOT_DMG 点伤害。
#   ⚠️ 挂点 = `_on_unit_upgraded()`（R101 起就是「所有改造入口的统一后置口」），
#      所以不管改造来自拾荒者、升级、加厚装甲还是批量改造，都会触发；
#      不要另外在某个改造函数里再补一次（会双触发）。
const SCAVENGER_ID:= 9151
const SCAVENGER_TRAIT:= "拾荒"      # 只做标记（与「锻造 / 铸造」同套路）
const SCAVENGER_ATK:= 3            # 每次改造：攻击力 +3
const SCAVENGER_HP:= 5             # 每次改造：生命 +5
const WASTE_BOT_ID:= 9152
const WASTE_BOT_TRAIT:= "废铁"      # 只做标记（与「锻造 / 铸造」同套路）
const WASTE_BOT_DMG:= 1            # 每次被改造：对所有敌方单位 1 点伤害

# ---- R230：清退（9153，暗影刺客 · 稀有效果卡）----

# ---- R231：破绽（俄倪厄 9132 / 量产型俄倪厄 9131）----
# 带「破绽」trait 的单位在**自己这一方的回合开始时**，往**对方卡组**塞一张诅咒
# 「破绽」（9154，2 费，打出无效果）：
#   * 敌方单位（正常情况）→ 「对方」= 玩家 → 真的插进 `state.deck`；
#     插入位置走引擎 rng（同种子同位置、回放一致）。**不插在最上面**：
#     `draw()` 取的是牌库尾，append 到尾部 = 下一抽必定吃诅咒，那样两张俄倪厄
#     就是「每回合两张必抽的废牌」，手牌直接死；随机位才叫「加进卡组」。
#   * 玩家单位（理论上拿不到）→ 「对方」= 敌方，而敌方牌库只有抽象计数
#     （`opp_deck_count`）→ 只 +1 并记日志，与「镜像」同口径。
# ⚠️ 一只单位每回合各塞一张（场上 3 只俄倪厄 = 每回合 3 张）—— 这是这两张卡的
#    核心压力：拖得越久，你的牌库越脏。
const BREACH_TRAIT:= "破绽"        # 单位侧标记（卡面 trait，与「锻造 / 废铁」同套路）
const BREACH_CURSE_ID:= 9154      # 诅咒「破绽」（2 费，打出无效果）
# ---- 「量产铁砧」关卡（R158，第二层普通简单）----
# 量产型赫菲斯托斯（9138，盟友 4/50 程1 速1）带「量产锻造」trait：**只保留** Boss 版
# 那条「亲手击杀 → 锻造量产型俄倪厄」，**没有**「连续空转 N 回合自己变强」那半边。
# 判据用 trait：它的 `forge_period` 恒为 0，而 `_forge_tick` / `_heph_kill_forge`
# 两条都以 `forge_period > 0` 为前提 → 都不会碰它，天然不会串到 Boss 的成长上。
const MASS_FORGE_TRAIT:= "量产锻造"   # 只做标记（与「锻造 / 铸造」同套路），无数值字段
# ---- 敌人效果卡「充能巨炮」（R158，第二层普通困难「双机炮阵」）----
# 效果区里有「巨炮」trait 的卡：**己方每个回合开始时**，随机破坏**一个敌方单位**
# （从持有效果卡那方看 = 对方单位）。破坏走唯一口 `_destroy`（离场记账 / 死亡 /
# 击杀记功与别处完全一致），不是另起一套删除。一次破坏几个由卡面 `value` 决定
# （默认 1）—— 于是 value 有消费方，不是死数据。
const CANNON_TRAIT:= "巨炮"           # 只做标记，破坏次数取卡面 value（默认 1）

# ---- 行动力成长（R161，第二层精英简单「赫尔墨斯」）----
# 带「行动力成长」trait 的单位：每过 ACTION_GROWTH_PERIOD 个回合，本回合行动次数 +1。
# 只记 Placement.action_growth_extra，不走 CardData；回合开始先 tick 再 reset_units。
const ACTION_GROWTH_TRAIT:= "行动力成长"
const ACTION_GROWTH_PERIOD:= 3

# ---- R174：量产型阿尔戈斯「百眼动员」（第二层普通困难「百眼动员」；R935 由普通简单上调）----
# 阿尔戈斯（9142，盟友 **7/35** 程2 **速2**，R219 攻击 4→7，R220 攻击距离 1→2）带「百眼」trait：**在场时每单位只发动一次**
# （记 `Placement.ability_used`，与潜伏 9092 同口径 —— 离场再上场算新单位，可再发动）。
# 触发条件 = **攻击命中单位**（不要求亲手击杀，与「量产锻造」的区别就在这）：
# 在**己方后排**（row 0）召唤一只量产型俄倪厄（9131，5/45 程1 速1），并使其
# **移动速度 +1**（记 `Placement.summon_haste`，进 `effective_speed`，随单位离场消失）。
# 后排满则退到己方半场随机空格（`_random_free_half_cell`，走引擎 rng → 回放同种子可复现）。
# ⚠️ 挂点 = `attack()`（攻击单位），**不挂** `attack_hp()`（直击 HP 不算「攻击单位」）。
const ARGOS_ID:= 9142             # 量产型阿尔戈斯（盟友 7/35 程2 速2）
const ARGOS_TRAIT:= "百眼"        # 只做标记（与「量产锻造 / 锻造」同套路），次数记 Placement
const ARGOS_SUMMON_HASTE:= 1      # 召唤出的俄倪厄移速加成（Placement.summon_haste）

# ---- R936：重锤守卫「重锤」（第二层普通简单「重锤阵线」）----
# 9295（盟友 14/80 程1 速1，敌方）：两条机制都挂在**唯一出口**上，界面 / AI / 结算共用同一份：
#   ① 每次攻击后力量 -1、**最低 5**（R939）→ 累计进 `Placement.hammer_loss`
#      （进 `effective_power()`，永久；封顶 `card.power - 5`）；
#   ② 生命低于一半时移速 +1 → `effective_speed()` 现算（判据 `health * 2 < card.health`）。
# ⚠️「重锤」只做标记（与「百眼 / 锻造 / 量产锻造」同套路），数值全在 Placement 与下面三个常量里；
#    绝不写回 `card.power` / `card.move_speed` —— 敌方关卡单位是卡库共享实例，会跨局泄漏。
const HAMMER_GUARD_ID:= 9295       # 重锤守卫（盟友 14/80 程1 速1，R939 力量 15→14）
const HAMMER_GUARD_TRAIT:= "重锤"  # 只做标记，无数值
const HAMMER_ATK_LOSS:= 1          # 每次攻击后力量 -1（累计进 Placement.hammer_loss）
const HAMMER_MIN_POWER:= 5         # R939 力量**下限**：衰减封顶在 card.power - 5，
                                   # 也就是 14 → 13 → … → 5 就停住（见 _hammer_after_attack）
const HAMMER_HURT_SPEED:= 1        # 生命低于一半时移速 +1（effective_speed 出口）

# ---- R937：喷气机甲「喷气」（第二层精英简单「喷气突袭」）----
# 9296（盟友 18/120 程1 速1，敌方）：两条机制都挂在**唯一出口**上 ——
#   ① 「移动 1 格后可以再向同一方向移动 1 格」→ `_move_bfs()` 里步数 +1，且**只准走直线**
#      （不是「两格随便拐弯」）；可达绿格 / AI 选点 / `move_path` 全读这一个 BFS，自动一致。
#   ② 「攻击单位时：先击退 1 格（若可能）→ 造成伤害 → 眩晕 1 回合 → **此卡自损 15 点生命**」→
#      `attack()` 里三段依次落地（击退在 `_hit_unit` 之前，眩晕在之后，自损在 `_tap` 之前）；
#      R939 起不再减力量 —— 改走 `_hit_unit(…, false)`，自损可能把自己耗死（120 ÷ 15 = 8 次）。
#      ⚠️ 击退会**换格**，`dst` 必须跟着改，否则 `_reap` / 践踏 / 飘字会落在旧格上。
# ⚠️「喷气」只做标记（与「百眼 / 重锤」同套路），数值全在下面几个常量里；
#    绝不写回 `card.power` / `card.move_speed` —— 敌方关卡单位是卡库共享实例，会跨局泄漏。
const JET_MECH_ID:= 9296          # 喷气机甲（盟友 18/120 程1 速1，R939 生命 99→120）
const JET_MECH_TRAIT:= "喷气"     # 只做标记，无数值
const JET_EXTRA_STEPS:= 1         # 同方向额外 1 格（卡面速 1 → 实际走 2 格直线）
const JET_KNOCKBACK_STEPS:= 1     # 攻击单位时先击退 1 格
const JET_SELF_DAMAGE:= 15        # R939：攻击后**自损 15 点生命**（取代 R937/R938 的「力量 -2」）

# ---- R219：量产流水线「流水线装配」（第二层普通简单「量产流水线」）----
# 效果卡 9147（效果 · 敌方 · 金）：**每过 `value`(=3) 回合**，从
# **量产型俄倪厄 9131 / 量产型赫利俄斯 9137** 里**随机挑一个**，召唤到己方半场空格。
# * 回合计数口径与「鸭子号角 9015（召唤）」完全一致：**双方各数自己的回合**
#   （`turn_number` / `opp_turns`），`tick % interval == 0` 时产出 → 第 3、6、9… 回合。
# * 随机走引擎 `rng`（回放同种子可复现）；落点 `_random_free_half_cell`。
# * 召唤物走 `place(summon = true)`：当回合恰好 1 轮行动，与其它召唤同口径。
# * 半场满 → 只打日志、不产出（不补到下一回合，不转伤害）。
const ASSEMBLY_CARD_ID:= 9147     # 流水线装配（效果卡，卡面 value = 间隔回合）
const ASSEMBLY_TRAIT:= "装配"
const ASSEMBLY_POOL:= [9131, 9137]   # 量产型俄倪厄 / 量产型赫利俄斯

# ---- R356：第三层 Boss「启示者」（9200）与它的三张场上效果卡 ----
# 启示者：攻 15 / 血 390 / 程 2 / 速 2（R1091：300→390），后排中央 (0, 1)。**三个阶段**，剩余生命降到 2/3、1/3 时各进一阶：
#   ① 阶段 1（剩余 > 2/3；390 血时 390~261）：「舰炮 9201」——该方回合开始随机轰击一列，该列**对方**全部单位
#      各受 5 伤；整列没有目标则改打对方 HP。自身：每个回合力量 +1。
#   ② 阶段 2（剩余 1/3~2/3；390 血时 260~131）：「电磁屏障 9202」——攻击启示者的单位受到 2 伤；
#      **每回合受到的第一次伤害无效**（R954；额度用轮次钥匙 `Placement.revelator_shield_turn` 记）。
#      自身：践踏 + 受到的**技能**伤害减半 + **移速 -1** + **每回合可行动两次**（R371）。
#   ③ 阶段 3（剩余 < 1/3；390 血时 130~0）：「紧急呼叫 9203」——**玩家每个回合开始**召唤一只力量 +10 的量产型
#      （优先出现在启示者身边）。自身：移速 0 + 与它接通的友方单位代它承受一半伤害（去尾）
#      + **登场时破坏场上所有其他单位** + **攻击距离 +2** + **有随从时免疫非攻击伤害**（R371）。
#   R371（用户口径「加强启示者」）：**全阶段免疫位置移动效果** —— 击退 / 换位一律无效，
#      判据收敛在 `_displace_immune()`（`_knockback` / `_swap_two_units` / 双向传送三处共用）。
# 阶段转移（`_revelator_enter_phase`）：退回后排中间（原格有东西就消灭它）→ 换掉场上效果卡 →
#   血量下限钳到 1 → 发 `boss_phase` 事件（界面播横幅 + 重弹敌方效果 + 右栏效果区自动刷新）。
# ⚠️ 阶段只记 `Placement.boss_phase`，**绝不烤进 CardData**（敌方单位用的是卡库共享实例）。
const REVELATOR_ID:= 9200
const REVELATOR_NAVAL_GUN_ID:= 9201
const REVELATOR_SHIELD_ID:= 9202
const REVELATOR_CALL_ID:= 9203
## R402（用户口径「阶段转换逻辑改为 2/3，1/3」）：阶段血线**按最大生命的比例**算，
## **不再写死 200 / 100** —— 难度 3 起「敌人更加顽强」把敌方生命 ×1.1
## （`RunState.scaled_enemy_card`），330 血时写死的 200 / 100 等于「刚过 61% / 30%
## 就转阶」，三段的份量全歪（高难度下第一段被压扁、第二段被拉长）。
## 唯一口 = `revelator_gate_hp()`（引擎 / 测试都读它，别在别处再写数字）。
const REVELATOR_HOME:= Vector2i(0, 1) # 每次转阶段都退回这里（后排中间）
const REVELATOR_ATK_UP:= 1            # 阶段 1：每个（敌方）回合力量 +1
const REVELATOR_SPEED_DOWN:= 1        # R371 阶段 2 起：移动速度 -1（阶段 3 直接 0）
const REVELATOR_ACTIONS:= 2           # R371 阶段 2 起：每回合可行动两次
const REVELATOR_RANGE_UP:= 2          # R371 阶段 3：攻击距离 +2（卡面 2 → 4）
const NAVAL_GUN_TRAIT:= "舰炮"
const NAVAL_GUN_DMG:= 5               # 卡面 value 同值；取效果区**最大**一张，不叠加
const EM_SHIELD_TRAIT:= "电磁屏障"
const EM_SHIELD_REFLECT:= 2           # R952：阶段 2 攻击启示者的单位受到 2 伤（原 5）
## R954：阶段 2「每回合受到的第一次伤害无效」。判据见 `_unit_damage_taken()` ⓪c；
## 额度记在 `Placement.revelator_shield_turn`（轮次钥匙，不是每回合扫全场）。
## ⚠️ 只认 `boss_phase == 2`：阶段 3 的效果卡已换成「紧急呼叫 9203」，卡面也没有这条
##    （与反伤同一条纪律，R420 的老账）。
const EMERGENCY_CALL_TRAIT:= "紧急呼叫"
const EMERGENCY_CALL_ATK:= 10         # 阶段 3：召唤出的量产型力量 +10（只属于那一只）
## 阶段 3「量产型」召唤池：名字带「量产型」的敌方单位
## （俄倪厄 / 赫利俄斯 / 赫菲斯托斯 / 阿尔戈斯 / 赫卡同克瑞斯）。
const EMERGENCY_POOL:= [9131, 9137, 9138, 9142, 9133]

# ---- R162：阿斯克勒庇厄斯「护甲积攒」----
# 每回合开始时获得 ASCLEPIUS_ARMOR 点护甲；若获得前已有护甲，则清零并对随机敌方单位
# 造成等量伤害，然后力量 +1。护甲只记 Placement，受到伤害时优先代替生命扣除。
const ASCLEPIUS_ID:= 9141
const ASCLEPIUS_TRAIT:= "护甲积攒"
const ASCLEPIUS_ARMOR:= 20          # R506：16 → 20（同轮下调到第二层精英简单档）
const ASCLEPIUS_GROWTH_ATK:= 1

# ---- R859：沉睡「甲壳」----
# 带「沉睡」trait 的单位**一上场**（关卡摆位 / 召唤 / 手牌打出，都走 FieldState.place）
# 就带 SLEEP_ARMOR 点护甲，**不随回合重置**；醒来那一刻整个脱落（armor = 0）。
# ⚠️ R857 曾是「每个自己回合开始重置 5 点」，R859 按店长口径改为一次性 10 点。
# * 甲还在时挨打**不算「挨打」**（`_demon_duck_hurt` 的 `dealt` 判据）：开局的自动伤害
#   道具只能磨甲、磨不醒它 —— 这正是这层甲存在的理由。副作用：普通攻击同样磨不醒，
#   沉睡单位只能等自己的回合数走完（或甲被打穿之后）。
# * 数值只放引擎这一处：卡面 / 测试 / 日志都读它。
const SLEEP_ARMOR:= 10

# ---- R451：第二层精英池「母舰空袭」（9207 / 9208 / 9209；R506 上调到精英困难）----
# 三件新东西，各挂一个唯一口：
#   ① 量产型阿斯克勒庇厄斯 9207（盟友 7/50 程1 速1）：**该方回合开始**时若已有护甲则力量 +1，
#      然后获得 10 护甲。与本体 9141「护甲积攒」**不是同一条**（本体把护甲清零换成一发爆发），
#      所以判据按 id 分派，别合并成一个函数。
#   ② 母舰 9208（盟友 0/40 速0 程0）：**免疫所有伤害**（`_unit_damage_taken()` 与预览镜像
#      `preview_hit_damage()` 各一条）；**场上每个友方单位被破坏**时在它旁边补一份同款复制
#      并自身生命 -10（**直接扣健康**，不走伤害通道 —— 否则被自己的免疫挡掉）；
#      生命归零被破坏 → 关卡 `win_on_boss` 判「玩家胜利」。
#   ③ 空袭 9209（效果卡）：**玩家回合开始**随机标记 5 格；**敌方行动前**（= 敌方回合开始）
#      对标记格上的**玩家单位**各 5 点伤害，每结算一轮 +1。只打玩家单位；
#      标记格空了就**空响、不转打玩家 HP**（与舰炮 9201 的口径正好相反）。
const MASS_ASCLEPIUS_ID:= 9207
const MASS_ASCLEPIUS_ARMOR:= 10        # 兜底值：正常取卡面 value（同值 10）
const MOTHERSHIP_ID:= 9208
const MOTHERSHIP_TRAIT:= "母舰"         # 免疫伤害只认这个 trait（不认 id，便于以后复用）
const MOTHERSHIP_LOSS:= 10             # 每个友方被破坏，自身生命 -N（卡面 value 同值）
# R483：母舰生命 **锁定 40** —— 卡库（`cards.json` 9208 health）与关卡元组（`game_levels`
#       `_mothership_air_raid()` 的 40）两处都写死；引擎**不按难度档缩放敌人生命**
#       （`RunState.difficulty` 只改玩家 debuff），所以 40 在任何难度下都一样。
#       40 ÷ 10 = 玩家凑 **4 次击破** 即可（旧值 60 需要 6 次）。
const AIR_RAID_CARD_ID:= 9209
const AIR_RAID_TRAIT:= "空袭"
const AIR_RAID_MARKS:= 5               # 每轮标记格数
const AIR_RAID_DMG:= 5                 # 基础伤害（卡面 value 同值；R483 由 10 下调）
const AIR_RAID_STEP:= 1                # 每结算一轮递增（R483 由 +2 下调为 +1）


# ---- R159：AI 角色分类（按卡面能力，不走复杂收益计算）----
# 分类只读 card/traits/kind/value，不依赖 Placement 状态；结果用于目标优先级与移动倾向。
const AI_ROLE_TANK:= "tank"               # 嘲讽 / 工事 / 血厚低速：优先抗线，最后才打
const AI_ROLE_SUPPORT:= "support"        # 治疗 / 成长光环 / 召唤引擎：活着就增益队友，优先击杀
const AI_ROLE_SNIPER:= "sniper"          # 射程 ≥2 且有力：后排输出，优先清场
const AI_ROLE_ASSAULT:= "assault"        # 高速 / 多动 / 穿行：积极前压、绕路
const AI_ROLE_SUMMONER:= "summoner"      # 孵化 / 锻造 / 铸造 / 死亡召唤：击杀后可能生东西
const AI_ROLE_VOLATILE:= "volatile"      # 死亡有伤害：能避免就不主动碰，必要时远距离点掉
const AI_ROLE_GROWTH:= "growth"          # 每回合自己变强：越放越大，优先处理
const AI_ROLE_BRUISER:= "bruiser"        # 高力量近战：正面威胁
const AI_ROLE_GENERIC:= "generic"        # 其它

const AI_QUEUE_USE_OPTIMIZED:= true   # R160：false 切回原版行动顺序

const TAUNT_TRAIT:= "嘲讽"
## R487：嘲讽的**唯一判据** —— 嘲讽既可能写在 `traits`，也可能只写在 `affixes`。
## ⚠️ 只读 traits 会让「城墙 8052 / 钢铁卫士 8055 / 重甲战车 8058 / 代达罗斯 8060」整组失效：
##    这四张的嘲讽**只在 affixes**里，而 `_taunt_targets` 只读 `card.traits` → 嘲讽一次没生效过（实测第 2 层 Boss）。
##    `AFFIX_TAUNT` 之前声明了但全局没人用 —— 就是这个漏子。
## ⚠️ 新增嘲讽卡 / 改嘲讽到底开判据时，只改这里；界面的检查也走它（`GameEngine.card_has_taunt`）。
static func is_mass_produced(card: CardData) -> bool:
	## 「量产型」族（R856）—— 太阳熔炉两条光环的**受惠者判据，唯一口**。
	## 两处来源缺一不可：
	##   * `traits` 里有「量产型」—— 目前只有 8074 量产型代达罗斯 这么挂；
	##   * **名字**以「量产型」开头 —— 8075 / 9131 / 9133 / 9137 / 9138 / 9142 /
	##     9207 / 9188 共 8 张只在名字上带前缀，trait 里并没有。
	## 只判 trait 会漏 8 张（光环形同只保 8074）；只判名字则会漏掉将来「挂了
	## trait 但名字不带前缀」的新卡。两条件取并集，才对得上玩家在卡面上看到的名字。
	## ⚠️ `card_name` 是权威中文（`CardData.from_dict` 直接读 `name` 字段），
	##    不受界面语言影响 —— 别换成 `GameI18n` 的显示名去判。
	if card == null:
		return false
	if card.traits.has(MASS_PRODUCED_TRAIT):
		return true
	return card.card_name.begins_with(MASS_PRODUCED_TRAIT)


static func card_has_taunt(card: CardData) -> bool:
	if card == null:
		return false
	return card.traits.has(TAUNT_TRAIT) or card.has_affix(AFFIX_TAUNT)


func unit_has_taunt(p: Placement) -> bool:
	## 场上某单位**当前**是否视为「嘲讽」= 卡面自带嘲讽（traits / affixes）。
	## 引擎内嘲讽判定统一走这里，界面也走它（GameEngine.unit_has_taunt）。
	## ⚠️ R846：闪躲 9103 改成「敌方单位降力」后，原「全员嘲讽窗口」(`_taunt_all_active`)
	##    整条删除 —— 嘲讽只剩卡面这一个来源，别再在判定里开第二个口子。
	if p == null:
		return false
	return card_has_taunt(p.card)

## R427（用户口径两次收口：先「不受技能伤害」→ 再提减半 → 最终定为**最多 3 点**）：
## 「技能免疫」这一档**整体取消** —— trait 名改「技能抗性」，
## 效果 = **受到的技能伤害最多 3 点**（封顶，不减半；用户 R427 二次口径）。
## ⚠️ 三条硬约束（改这条机制前先读完）：
##   ① 判据只有 `_unit_damage_taken()` 里那一条（`kind == "spell"` = **正在结算的技能卡**，
##      R972 起不再用「非攻击即技能」那条二分 —— 陷阱 / 中毒 / 反伤 / 效果卡都不算技能），
##      那样会出现「同一张卡被流星雨减半、被龙息整段吞掉」的两套口径；
##   ② 只减**伤害**：技能附带的降攻 / 冰封 / 点燃这类非伤害效果照常生效（R427 起）。
##      此前 16 处 `if traits.has(...) : return` 的早退会把整段效果一起吞掉；
##   ③ 预览镜像 `preview_hit_damage()` 必须同步一条，否则格子上那个数字与实际扣血对不上
##      （R384 的「预览 == 实际」断言会红）。
const SPELL_RESIST_TRAIT:= "技能抗性"
## R427：技能抗性的封顶值。**单次**技能伤害最多掉这么多（多段技能=每一段各算一次，
## 所以龙息 5 口仍能打掉 15）—— 这是它与「减伤 / 免疫」的关键区别，别改成百分比。
const SPELL_RESIST_CAP:= 3
## R277：「位移免疫」—— 击退 / 推移 / 换位置这类**改变格位**的效果对它一律无效。
## 只认卡面 trait（与「技能抗性」同一套路，无数值字段）；判定口只有
## `_knockback()` 与 `_swap_two_units()` 两处 —— 所有位移效果都必须经过它们。
const DISPLACE_IMMUNE_TRAIT:= "位移免疫"
const WYVERN_ID:= 1014
const WYVERN_TOKEN_ID:= 9028
const GHOUL_ID:= 1050
const GHOUL_DMG:= 5
const LICH_ID:= 1051
const SKELETON_TOKEN_ID:= 9029
const SKELETON_SUMMON_ID:= 1054
const MECH_ID:= 1061
const MECH_DMG:= 8


const HERO_CARD_ID:= 9023
const HERO_DISCARD:= 4


const PEACH_RELIC_ID:= 6014
const PEACH_BATTLE_HEAL:= 6     # 黄桃罐头：每次战斗结束回复 6 点生命
const PEACH_MAX_HP_GAIN:= 1     # 黄桃罐头：每次战斗结束最大生命 +1
const DUCK_EYE_RELIC_ID:= 6009  # 鸭之眼：己方技能伤害 +X（X = 该技能卡的原始费用）
const EARRING_RELIC_ID:= 6015
const EARRING_AUTOPLAY_MAX:= 20
# R844 鸭子闹钟（6085，二层起始池 · 鸭绅士）：原第 2 回合加费抽牌、
# 第 5 回合起技能 +1 全部删除；只在第 5 个我方回合对全体敌方单位各造成 33 点伤害。
# 只读本场 `turn_number`，不加存档字段；恰好第 5 回合触发一次，第 6 回合不会续发。
const DUCK_ALARM_RELIC_ID:= 6085
const DUCK_ALARM_TURN:= 5
const DUCK_ALARM_DMG:= 33
# R826 音乐盒（6086，二层起始池 · 卷卷）：每场战斗开始，把 MUSIC_BOX_DRAW 张随机音符
#   加入**抽牌库**（不是手卡 —— 卡面写「加入卡组」）。
# 音符卡（9277~9283）是吟游诗人职业的**特例**：class = 吟游诗人（隐藏职业）→ 不进
#   奖励池 / 商店 / 禁卡表 / 图鉴；rarity 5 再兜一层「不进可获得池」。
#   它们**不是奖励卡牌**（R826 店长口径），唯一获得途径就是这件道具。
const MUSIC_BOX_RELIC_ID:= 6086
const MUSIC_BOX_DRAW:= 3
# R835 空故事书（6089，第一层初始池）：战斗开始时对全体敌人造成 `RunState.story_book_pages`
# 点伤害；页数由「经过的事件房 / 打赢的首领」累计（累计口在 RunState，引擎只读）。
const STORY_BOOK_RELIC_ID:= 6089
const NOTE_TRAIT:= "音符"
# 音符卡的 id —— 只有「排除本张」这类场合要精确比对（re 9278 的「另一张」）。
const NOTE_DO_ID:= 9277
const NOTE_RE_ID:= 9278
const NOTE_MI_ID:= 9279
const NOTE_FA_ID:= 9280
const NOTE_SOL_ID:= 9281
const NOTE_LA_ID:= 9282
const NOTE_SI_ID:= 9283
const NOTE_DO_DRAW:= 2
const NOTE_DO_NEXT_ENERGY:= 1
const NOTE_DO_NEXT_DRAW:= 1
const NOTE_RE_DMG:= 4
const NOTE_MI_TARGETS:= 2
const NOTE_MI_POWER_DOWN:= 6
const NOTE_FA_DMG:= 18
const NOTE_FA_SPLASH:= 5
const NOTE_SOL_DMG:= 6
const NOTE_LA_DRAW:= 4
const NOTE_LA_POWER:= 2
const NOTE_SI_DMG:= 7
const NOTE_SI_TIMES:= 7
const TOP_HAT_RELIC_ID:= 6087   # R829「这是礼帽」（二层鸭绅士）：己方盟友/工事死亡 → 洗回抽牌库 + 本局 -2 费 + 次元
const TOP_HAT_DISCOUNT:= 2
const ICECREAM_RELIC_ID:= 6016
const ICECREAM_HP_COST:= 3
const ICECREAM_ENERGY:= 2    # R340 下调：+4 → +2（抽牌仍是 3 张）
const ICECREAM_DRAW:= 3
const ICECREAM_LINE:= "你跑不过我你信吗"
# R446 烟斗（6055，事件「雪豹出现」选项 1）—— 只给**一场战斗**的首回合。
# 「点着 / 熄灭」的状态存在 `RunState.pipe_ready`（跨战斗、随存档）：用掉即熄灭，
# 之后只有路过篝火（休息处）才会重新点着。
const PIPE_RELIC_ID := 6055
const PIPE_ENERGY := 1
const PIPE_DRAW := 1
const PIPE_HP_COST := 1
# R458 咒缚（6058，「契约的核心」选项 1）：每场战斗**打出的第一张卡费用 -CURSE_DISCOUNT**，
# 且**只减这一次**（R497：由「第一张卡免费（费用归 0）」改为「-3 费」—— 高费卡不再白打）。
# R756（店长口径）：**取消「那张卡之后 +1 费」那一半** —— 代价改成「签契约时往卡组里塞
# 一张代偿 9252」。所以这里只剩减费那一半，涨价那一半由代偿自己承担。
const CURSE_BIND_RELIC_ID := 6058
const CURSE_DISCOUNT := 3
# R756 代偿（9252）：**在手卡里期间**，其余手卡费用 +COMP_COST_RAISE。
# 判据按**卡面 trait** 判（与「疲惫」同一写法），将来换皮只要留着 trait 就照样生效。
const COMP_COST_TRAIT := "代偿"
const COMP_COST_RAISE := 1
# R446 雪豹（8081，事件「雪豹出现」选项 2）—— 攻击时随机一张手牌本回合 -1 费。
const SNOW_LEOPARD_ID := 8081
const SNOW_LEOPARD_DISCOUNT := 1
const HEAVY_DUCK_RELIC_ID:= 6017
# 鸭翼（6007）：第 3 回合的额外费用。R81 由 2 点加强到 3 点。
# 抽成常量是为了让「数值」只有这一处 —— 卡面文案与回归断言都对着它写。
const DUCK_WING_RELIC_ID:= 6007
const DUCK_WING_TURN:= 3
const DUCK_WING_ENERGY:= 3
# 鸭嘴（6006，R399 加强）：**每满 5 点伤害减 2 点**，最少受 1 点。
# 旧版是「伤害 ≥5 时固定 -1」—— 在大伤害面前几乎等于没有，改成阶梯式。
#   5→3、9→7、10→6、15→9、20→12；不足 5 点的部分不折算（4 点照掉 4）。
const DUCK_BILL_RELIC_ID:= 6006
const DUCK_BILL_STEP:= 5
const DUCK_BILL_STEP_REDUCE:= 2
# R245 / R372 初始道具「勇气徽章」（6031）：精英战与 Boss 战**都只在首回合**额外 +1 费用。
# ── R311：水晶骰子 6040 / 不锈钢盆 6041 ──
# 水晶骰子（6040）：「?」房里的**任意种**战斗开始时掷一颗骰子（1~6），
#   **前 X 回合每回合额外 +1 费**（X = 点数）。
#   ⚠️ 「是不是 ? 房」由 battle_scene 写在 `dice_battle` 上（引擎不读地图）；
#   ⚠️ 点数在本文件用**战斗种子**（`rng`，R871 起由战斗链 `next_battle_seed()` 播种）掷 ——
#      回放同一 seed 必然同点数。放到 battle_scene 用非战斗链（`run_rng`）掷会让
#      「重放一局」点出不同的数，也会让「买没买东西」影响到这颗骰子。
# 不锈钢盆（6041）：10 点计数**代替玩家承受等量伤害**，归零即失去道具（跨战斗累计）。
#   部分吸收：伤害 15 / 剩 10 → 盆吃 10、玩家只吃 5（**溢出部分还给玩家**，不吞）。
const DICE_RELIC_ID:= 6040
const DICE_FACES:= 6          # 骰子面数（1~6）
const DICE_ENERGY:= 1         # 「前 X 回合」每回合的额外费用
# ── R313：风妖精 6042 / 快速符文 6043 ──
# 风妖精（6042）：**一回合打出第五张牌时**，对所有敌人造成 4 点伤害。
#   挂 `_note_card_played()`（出牌唯一收尾口），判 `self_card_plays == 5`。
# 快速符文（6043）：每打出一张牌，本回合**技能伤害 +5%**（加算、去尾）；
#   **对「下回合不能行动」的敌人效果加倍**（即 +10%/张）。
#   * 百分比在 `_spell_dmg()` 里按「普通目标」结算一次（保证界面预览值 == 实际扣血值）；
#   * 「加倍」那一半在 `_hit_unit()` 里逐目标补（只有那里知道目标状态）；
#   * 只认**技能卡**：结算期由 `_run_spell_effect()` 打开 `_spell_scope`，
#     效果卡 / 陷阱 / 反伤不在此列。
const WIND_FAIRY_RELIC_ID:= 6042
const WIND_FAIRY_AT:= 5          # 第几张牌触发（每回合清零，故一回合只可能一次）
const WIND_FAIRY_DMG:= 4
const SWIFT_RUNE_RELIC_ID:= 6043
const SWIFT_RUNE_PCT:= 5         # 每张牌的百分比（加倍时 ×2）
# R314 两件**传奇**道具：
#   储物箱（6044）：回合结束时**不弃手牌** —— 判定在 `end_turn` 里那个 `discard_hand` 调用点，
#     实现是 `FieldState.discard_hand(keep_all)`（「消失」类照旧消失，见那里的注释）。
#   lucky 7（6045）：跨战斗计数（`RunState.lucky7_turns`），每 7 个我方回合**整轮生效**：
#     * 免疫所有 HP 伤害 —— `_damage_player` 里在减伤/盆之前直接挡掉；
#     * 技能额外 +7 —— `_spell_dmg` 里当固定加成，放在快速符文百分比**之前**（与鸭之眼同层）；
#     * 「本回合」= 从本次我方回合开始，**一直到下个我方回合开始**（含敌方回合）——
#       否则「免疫 HP 伤害」只在自家回合有效，而敌方回合才真会掉血，等于白给。
const STORAGE_RELIC_ID:= 6044
const LUCKY7_RELIC_ID:= 6045
const LUCKY7_DMG:= 7
# R315 爆米花（6046）：**本回合没有以敌人（或敌人所在格）为目标使用技能** → 下回合多抽 1 张。
#   * 判据是「**目标**」，不是「造成了伤害」—— 与风元素 9082 的 `_spell_hit_enemy`
#     （看窗口内有没有打到敌人）刻意分开：打空地 / 打自己人的技能照样算「指向了敌人」之外，
#     而 AoE 扫到敌人但目标是空格时**不算**（卡面写的是「以…为目标」）。
#   * 只在 `use_spell`（技能卡）里记账；效果卡 / 单位攻击都不算「使用技能」。
const POPCORN_RELIC_ID:= 6046
const POPCORN_DRAW:= 1
# ── R341 三件起始道具 ──
# 惊奇盒子（6047，第一层初始池）：获得时把一张 9179「惊奇盒子」加进卡组（结算在 RunState）；
#   卡片本身是 1 费 0/1 工事，**被攻击时**给攻击者挂「眩晕」—— 见 `attack()` 里的钩子
#   与 `_apply_stun()`（施加眩晕的唯一入口）。
#   盒子只有 1 血：任何攻击都会把它打掉，所以钩子**不判它是否还活着**（判了等于永不触发）。
# 洞窟绳（6048，第一层初始池）：Boss 以外的战斗能「逃跑」，用掉即失去 —— 不含引擎逻辑
#   （按钮与收尾都在 battle_scene，判据口 `RunState.can_use_cave_rope()`）。
# 鹿首标本（6049，第二层起始池）：每个我方回合开始 +1 层，本场战斗**永久累计**；
#   只有技能伤害在 `_spell_dmg()` 吃（R503 起陷阱 / 场地伤害已随陷阱卡一起移除）。
const STUN_BOX_ID:= 9179
const STUN_BOX_TRAIT:= "惊奇盒子"
const STUN_TURNS:= 1
const CAVE_ROPE_RELIC_ID:= 6048
const DEER_TROPHY_RELIC_ID:= 6049
const MEMORY_POTION_RELIC_ID:= 6067
# R440 暗动力（6054，传奇奖励道具）：「每回合开始时多抽一张牌」。
# 另两条（不能跳过卡牌奖励 / 商店不能删卡）在 RunState 与界面，引擎不掺和。
const DARK_POWER_RELIC_ID:= 6054
# R315 应急电源（9170，机械之心 0 费史诗技能 · 次元）：+1 费 + 抽 1 + 全体友方回 2。
const EMERGENCY_POWER_ID:= 9170
const EMERGENCY_POWER_ENERGY:= 1
const EMERGENCY_POWER_DRAW:= 1
const EMERGENCY_POWER_HEAL:= 2
# R316 极速（9171，暗影刺客 1 费稀有技能）：抽 2 张；抽到的牌里每有一张 0 费 →
#   **本回合所有敌人受到伤害 +1**（任何来源，与侦察塔光环同一个施加口）。
const RAPID_ID:= 9171
const RAPID_DRAW:= 2
const RAPID_PER_ZERO:= 1
# R316 激光扫射（9172，机械之心 2 费稀有技能）：对所有敌人造成 9 点伤害。
const LASER_SWEEP_ID:= 9172
const LASER_SWEEP_DMG:= 9
# R873 备用电池（9288，机械之心 0 费稀有技能）：把自己的**当前费用**直接设成 2。
#   ⚠️ 是「设为」不是「+2」：基础发费 5 → 开局就打是从 5 降到 2（净亏 3），
#      这张卡的用法是**把主电池先花光**（0 费 → 不足 2 时补到 2），名字与机制自洽。
#      与应急电源 9170（`state.energy += 1`）刻意不同：那张是「加」，这张是「重设」。
#   ⚠️ 不进 `max_energy()` 分母（不是「每回合都给」）→ 费用条显示 2/5 属正常，与活力转移同口径。
#   敌方对称：直接写 `state.opp_energy`（AI 正常拿不到这张卡，防御性实现）。
const SPARE_BATTERY_ID:= 9288
const SPARE_BATTERY_ENERGY:= 2
# R873 播种（9289，森林精魄 1 费稀有技能）：**下个回合开始** +2 费、多抽 1 张。
#   两条都走既有的「下回合」记账（state.self_next_energy / state.self_next_draw，
#   与活力转移 9110 / 负重减轻 8066 / Do 9277 同一个 `_begin_turn` 发放口），
#   不新增引擎字段 —— 这两个字段本来就在 FieldState 的存档里，读档续战不会丢。
#   ⚠️ 别与「种子 9248」（SEED_ID，回合开始破坏自己换费 / 换卡）混淆：
#      那张是场上的实体卡，这张是一次性延迟收益。
const SOW_ID:= 9289
const SOW_NEXT_ENERGY:= 2
const SOW_NEXT_DRAW:= 1
# R317 身法（9173，暗影刺客 1 费稀有技能）：抽 REFLEX_DRAW 张；**这回合结束为止不能使用盟友和工事卡**。
#   R845（用户口径）：抽 5 → 抽 4。
#   锁的判据放在 `can_use_card()`（显示 / UI / 引擎同一口）+ `play_from_hand()` 兜底；
#   只锁**盟友 / 工事**，场地卡与技能 / 效果卡照旧能打。
const REFLEX_ID:= 9173
const REFLEX_DRAW:= 4
# R317 淘汰（9174，机械之心 1 费史诗技能）：从**卡组**选一张盟友或工事 → 变成「素体」，抽 4 张。
#   选牌走 `eliminate_pending` + `eliminate_pick()`（UI kind = "eliminate"），
#   ⚠️ 抽 4 张在**打开面板之前**就结算 —— 取消面板只是放弃「变素体」，
#      不该把整张卡的收益一起吞掉（与合体那种「付费前挂起」的口径不同：这张已付费）。
const ELIMINATE_ID:= 9174
const ELIMINATE_DRAW:= 4
# R370 库存整理（9184，机械之心 1 费史诗技能）：从**卡组**随机挑 2 张，各变成随机一张卡。
#   * 随机池 = `_random_reward_card()`（本职业奖励池、稀有度三等分，与随心组装 9144 同源）
#     → 没解锁的剧情卡 / 被 ban 的卡**不会**冒出来；
#   * 抽哪两张也走引擎 `rng`（洗下标取前 N）→ 同种子回放一致；
#   * 敌方 AI 不用（改玩家牌组属玩家侧决策，与淘汰 9174 / 专注 9122 同口径）。
const INVENTORY_ID:= 9184
const INVENTORY_COUNT:= 2
# R957h 能量物质（9299，机械之心 1 费普通技能）：从**抽牌库**选**一张**卡 →
#   原位变成「聚能炮击」9145，**然后**抽 1 张（R966 先变后抽；R967 两张 → 一张）。
#   * 与淘汰 9174 同族（卡组选卡 + 面板），但**不限卡类**；R967 起只选一张（`min_sel 0 / max_sel 1`）；
#   * 与库存整理 9184 同结算口（原位替换 + `deck_transform` 演出 + `_note_card_changed` 记账），
#     区别只在于「选哪一张」由玩家点，且变成的是**固定卡**不是随机卡；
#   * 抽 1 张排在选卡**之后**（R966，与淘汰 9174 同口径：取消面板只是放弃变形，抽牌照给）；
#   * 张数上限只有 `ENERGY_MATTER_PICK` 一处（面板 / 引擎截断 / 自动解算都读它）。
#   * 敌方 AI 不用（改玩家牌组属玩家侧决策，与淘汰 / 库存整理 / 专注同口径）。
const ENERGY_MATTER_ID:= 9299
const ENERGY_MATTER_PICK:= 1
const INVENTORY_REROLL:= 6          # 「变成**另一张**卡」的同 id 重摇上限（防死循环）
const BASIN_RELIC_ID:= 6041
const COURAGE_RELIC_ID:= 6031
## R372（用户口径「勇气徽章改为统一精英和 boss 第一回合 +1 费」）：
## 原来精英 1 回合、Boss **2** 回合 → 现在两档都只给**首回合**，所以合并成一个常量
## （留两个各 =1 的常量会给以后「又改回两档」留漂移口）。
const COURAGE_TURNS:= 1
# R245 诅咒「罐子」（9157）。
# R632：工事罐子 9158 已删除（旧召唤物机制，店长确认不再生成）——
# 留手惩罚仍然走 `_summon_jar_enemy()`，但它不再是一张卡。
# R351 赏月产出的两张效果卡（都在 `battle_end_rewards()` 里结算）。
const MOON_CARD_ID:= 9180
const COIN_CARD_ID:= 9181

const JAR_CURSE_ID:= 9157
# R373 诅咒「麻痹」（9185）：启示者阶段 2 的电磁屏障**每次**受到技能伤害 → 往玩家弃牌库
# 塞一张。无费用、**不能打出**（`CardData.unplayable`）、回合结束仍在手牌就消失。
const PARALYSIS_CARD_ID:= 9185
# R807 诅咒「诅咒娃娃」（9276）：事件「诡异洋房 · 探索」的代价。
#   带「保存」→ 回合结束不弃、常驻手牌；每回合结束**你受 3 点伤害**；
#   回合开始时它若在弃牌区 → 自己爬回手牌（丢出去也甩不掉）。
const CURSE_DOLL_ID:= 9276
const CURSE_DOLL_DMG:= 3
# R246 二层起始道具「兼修」（6033）：我方每回合额外 +1 费用（与其它「回合开始加费」并列）。
const VERSATILE_RELIC_ID:= 6033


## R307「占卜室」五件道具
const SPRING_RELIC_ID := 6035        # 泉水：后排单位每回合回 4
const STEEL_STAMP_RELIC_ID := 6036   # 思想钢印：每场战斗第一个被破坏的我方单位回手卡
const THORN_RING_RELIC_ID := 6037    # 荆棘指环：每回合第一次受伤抽 2
const STATUE_RELIC_ID := 6039        # 雕像：每 10 张牌回 1 费用（计数在 RunState）
const SPRING_HEAL := 4
const PEAR_RELIC_ID:= 6019


const WHITE_WOLF_ID:= 9031
const RABBIT_ID:= 9032
const LYNX_ID:= 9033
const FOX_ID:= 9034
## 赤狐 9034（R65 改）：**只有它自己从卡组取到的那张技能牌**本回合费用 -1。
## 原实现挂的是 state.self_cost_reduction（全局「本回合出牌费用 -N」）→ 手里所有牌都便宜，
## 远强于卡面描述。现在改成给那一张牌挂 state.turn_card_discount（本回合减费表，
## 回合结束随表清空；显示 = 判定 = 实扣都走 cost_of），语义与警觉 9109 / 影魔 8007 同源。
const FETCH_SKILL_DISCOUNT:= 1
const COORD_ATTACK_ID:= 9035
const COORD_ATTACK_DMG:= 14
const BEAST_HEART_ID:= 9036
# R352 摇篮曲（9182，全职业公用 5 费史诗技能 · 次元）：所有单位 1 回合不能行动，不分敌我。
const LULLABY_ID:= 9182
# R352 森林的朋友们（9183，全职业公用 0 费稀有技能 · 次元）：
#   一张随机**森林精魄**盟友加入手卡，那张卡本回合费用 -2。
const FOREST_FRIENDS_ID:= 9183
const FOREST_FRIENDS_DISCOUNT:= 2
# R352 竖琴（6052，剧情解锁道具）：所有己方盟友 +2 力量。
const HARP_RELIC_ID:= 6052
const HARP_ATK:= 2
# R792 板甲（6070，一般档）：每场战斗**使用的第一个盟友**获得「当前层数 × 3」生命
#   （不叠加），但移动速度变为 1。加的血并进 `relic_bonus_hp`（场上有、离场还原）；
#   移速走 `Placement.speed_cap` → `effective_speed()` 出口。层数 = `RunState.current_layer`。
const PLATE_RELIC_ID:= 6070
const PLATE_HP_PER_LAYER:= 3
const PLATE_SPEED:= 1
# R805 蜂蜜（6079，一般档）：**所有己方盟友**移动速度 +1 —— 与板甲 / 兵不同，
#   不设「第一个盟友」闸门，此后上场的每一个己方盟友都吃。与竖琴 6052 逐字同构：
#   只写 `Placement.honey_spd`，走 `effective_speed()` 出口，离场自动消失。
const HONEY_RELIC_ID:= 6079
const HONEY_SPEED:= 1
# R806 法术卷轴（6080，一般档）：每场战斗**第一次使用技能卡**时，把那张卡带「次元」的
#   复制加进手牌。
#   * 挂点选在 `_spell_card_gone()` —— 它是所有「技能卡用完」的唯一去向口，`use_spell` 与
#     `cast_reload` 这类两段式入口全走这里；挂在 `use_spell` 尾段会漏掉两段式技能。
#   * 「每场一次」记在 `_scroll_used`（每个新 GameEngine = 一场新战斗 → 自然复位，
#     与思想钢印 `_steel_stamp_used` 同口径）。
const SCROLL_RELIC_ID:= 6080
# R810 新月耳饰（6081，一般档）：每 CRESCENT_EVERY 场战斗，在**那场战斗的第一回合**多给 1 点费用。
#   计数（`RunState.crescent_battles`）跨战斗保留、随存档；推进口只有 `_begin_turn` 里
#   `turn_number == 1` 那一次 —— 每场战斗只成立一次，天然「一场 +1」。
#   ⚠️ 别在战斗开始时另加一次：一场会数两下，第 3 场永远轮不到。
const CRESCENT_EARING_ID:= 6081
const CRESCENT_ENERGY:= 1
# R810 太阳指环（6082，一般档）：对所有敌方单位各 SUN_RING_DMG 点伤害。
#   ⚠️ R812 起触发次数改为**每场战斗一次**（原先每个我方回合都放）。
#   与风妖精 6042 同一套写法（`_hit_unit` → `_destroy_dead` → `action` 演出），
#   差别只在触发时机与次数。伤害走 `_hit_unit` → 护盾 / 减伤 / 光环 / 鱼叉计数全部照常生效。
const SUN_RING_ID:= 6082
const SUN_RING_DMG:= 3
# R810 海妖鱼叉（6083，一般档）：**同一回合内**每对一个敌人造成 HARPOON_HITS 次伤害，
#   就对它再补 HARPOON_DMG 点。计数记在**单位自己身上**（`Placement.harpoon_hits` +
#   `harpoon_turn` 当回合钥匙），换回合自动从 0 重算 —— 不必在回合开始扫全场（漏扫一只
#   就是静默错账，同赫尔墨斯 `turn_dmg_key` 的范式）。
const HARPOON_ID:= 6083
const HARPOON_HITS:= 3
const HARPOON_DMG:= 4
# R810 缺陷时钟（6084，**传奇档**）：每场战斗打出第 DEFECT_CLOCK_AT 张牌时，结束当前回合并
#   **跳过敌方回合**，直接开始新的我方回合（`end_turn(true)`）。
#   ⚠️ 触发点不在 `_note_card_played` 里直接换回合 —— 那时这张牌还没彻底结算完
#      （`play_from_hand` 之后还要处理枭熊倒地之类），换回合会把收尾搬到下一回合去。
#      真正的切换在三个公共出牌入口的返回处，见 `_clock_maybe_switch()`。
const DEFECT_CLOCK_ID:= 6084
const DEFECT_CLOCK_AT:= 12
# R860 兵（6071，一般档）：每场战斗**第三个盟友**可以行动两次。
#   读在 `FieldState.unit_actions()`（唯一口），落地时还要补发一次行动轮数。
const PAWN_RELIC_ID:= 6071
const PAWN_ACTIONS:= 2
const PAWN_AT:= 3     # R860 兵：本场第 3 个落地的己方盟友才获得双动
# R792 墙砖（6072，一般档）：所有己方工事生命 +4（持续生效，不叠加）。
#   与竖琴逐字同构 —— 只写 Placement 字段 + 出口，绝不写回 `card.power` 那种共享基数。
const BRICK_RELIC_ID:= 6072
const BRICK_HP:= 4
# R1052 防御木桩（6105，一般档）：己方「木栅栏」生命 +4（持续生效，不叠加）。
#   与墙砖 6072 逐字同构，只是判据从「所有工事」收窄到 LOADER_GIFT_FENCE(8001)。
#   走 relic_bonus_hp 通道：离场由 `_card_leaving_field()` 减回，回手再上场不叠双份；
#   若与墙砖同时在场，两件道具各自生效 → 木栅栏 +8。
const DEFENSE_POST_RELIC_ID:= 6105
const DEFENSE_POST_HP:= 4
# R793 刺墙（6073，一般档）：己方**工事被普通攻击**时，攻击者受 SPIKE_WALL_DMG 点伤害。
#   挂点与启示者「电磁屏障」（9200 二阶段）同一处 —— 见 `attack()` 里那一段。
# R797 龟壳（6078，一般档）：**上回合没有攻击过的己方单位**受到的伤害 -SHELL_REDUCE
# （至少仍受 1 点，与犀牛 / 加厚装甲同一条下限口径）。
#   判据读 `Placement.attacked_prev_turn`（attack / attack_hp 置位、reset_units 复位）
# —— 「上回合」= 敌方回合里看到的「我方上一个回合打没打过」。
const SHELL_RELIC_ID:= 6078
const SHELL_REDUCE:= 2
const SPIKE_WALL_RELIC_ID:= 6073
const SPIKE_WALL_DMG:= 4
# R796 刺墙**扩面**（用户口径「工事和 HP 被攻击时」）：反伤触发面从「工事」加到
#   「工事 + 玩家 HP」。常量不变，只多挂一处 —— 见 `attack_hp()` 里那一段。
# R827 刺墙**一回合一次**：反伤每回合（turn_number 口径）至多触发一次 ——
#   `_spike_wall_turn` 记上次触发的回合号，工事反伤与 HP 反伤**共用同一个额度**。
# R796 钻头（6077，一般档）：**X 费卡**的效果 X ≥ DRILL_X_MIN 时翻倍。
#   ⚠️ 翻的是**效果的 X**，不是「要付的费用」—— 流星雨照样吃掉全部费用再放 2X 颗，
#   枭熊照样付光费用，只是力量记 2X、生命记 9×(2X)。见 `_drill_x()`。
const DRILL_RELIC_ID:= 6077
const DRILL_X_MIN:= 6
# R793 应急装甲（6074，一般档）：**玩家 HP** 每回合最多受 EMERGENCY_ARMOR_CAP 点伤害。
#   与赫尔墨斯 `HERMES_DMG_CAP` 数值相同但口径不同：那条管一张**单位卡**（`Placement` 挂字段），
#   这条管**玩家 HP**（额度只能记在引擎上，见 `_emergency_armor_cap()`）。
const EMERGENCY_ARMOR_RELIC_ID:= 6074
const EMERGENCY_ARMOR_CAP:= 20
# R761 诗（6069，吟游诗人初始道具），两段效果都只住在本组常量里：
#   ① **每回合第一次**使用「其他职业的盟友」→ 回复 `POEM_REBATE` 点费用（`_poem_tick`）；
#   ② **其他职业的盟友** +`POEM_ATK` 力量 —— 与竖琴 6052 同一套持续 buff 写法
#      （`Placement.poem_atk` + `effective_power()`，赋值不累加，绝不写回 `card.power`）。
# ⚠️ 「其他职业」的判据是**不是吟游诗人自己**（`_poem_ally()`）—— 杜鹃 9263 不吃。
const POEM_RELIC_ID:= 6069
const POEM_ATK:= 2
const POEM_REBATE:= 1
# R793 圣剑（6075，事件「林中的剑」拔剑获得，**不进奖励池**）：
#   每场战斗**使用的第一个盟友** +`MASTER_SWORD_ATK` 力量 —— 与竖琴 6052 / 诗 6069 同一套
#   持续 buff 写法（只写 `Placement.master_sword_atk`，由 `effective_power()` 出口，
#   赋值不累加、**绝不写回 `card.power`**）。
# ⚠️ 为什么单开字段：骑士剑 6053 用的是 `sword_atk`，两件道具可以同时在身上，
#   共用一个字段会互相覆盖（后落地的那件赢，先落地那件静默失效）。
const MASTER_SWORD_ID:= 6075
const MASTER_SWORD_ATK:= 10
# R761 招募（9264，吟游诗人 0 费技能）：从三个其他职业的盟友里选一张加入手卡。
# 候选在**开面板那一刻**就摇定并缓存（与神秘牌 7011 同一口径），否则同一份存档读两次
# 会出现两组不同的候选。随机源走引擎 rng → 同种子同结果、回放可复现。
const RECRUIT_ID:= 9264
# R773 呼唤（9266，吟游诗人 0 费普通技能）：
#   ① **本场战斗内每回合费用 +1**（记在 `_battle_energy_bonus`，打出几张叠几层）——
#      不是「这一回合多出来的」（那样下回合重置就没了，与卡面「本局」不符）；
#   ② 一张随机**其他职业盟友**加入手卡：卡面费用恰好比本卡高 1（本卡 0 费 → 1 费），
#      且它**本场战斗内**费用为 0（复用 `state.hand_free`：判据是「此刻还在手牌里」，
#      离手自动恢复原价，不必在那十来个离手口逐个清标记）。
const CALL_ID:= 9266
const CALL_ENERGY:= 1     # 本局每回合费用 +1
# R777 彩虹诗（9269，吟游诗人 2 费稀有技能）：
#   随机 **3 个不同**的其他职业，各摇一张「盟友或技能卡」加入手卡，
#   这些卡**本局**（= 本场战斗内）费用各 -1。
# ⚠️ 减费走 `state.hand_cost_delta`（手卡内减费唯一口径），**不是** `hand_free` ——
#    后者是「归 0」，这里要的是「-N 且可叠」（同一天手里两张彩虹诗就是 -2）。
const RAINBOW_ID:= 9269
const RAINBOW_CLASSES:= 3   # 摇几个不同职业
const RAINBOW_CUT:= 1       # 每张费用本局 -1
# R777b 疾风乐章（9270，吟游诗人 2 费史诗效果卡）：
#   己方所有**盟友**移动速度 +1；**其他职业盟友**不给移速，改为「一回合行动两次」。
# ⚠️ 双动复用哈气那套 `Placement.haste_double`（单点；哈气给的只持续 1 回合，巴兰-α / 狂暴是永久；离场自动消失）——
#    `unit_actions()` 每回合都读它，所以不必在回合开始再刷一遍；
#    写成「改 card.actions」会把双动焊到卡面数值上，改造 / 复制卡都会跟着走，不行。
const WIND_SONG_ID:= 9270
const WIND_SONG_SPEED:= 1     # 非其他职业盟友：移动速度 +1
const CALL_COST_GAP:= 1   # 找的盟友 = 本卡费用 +1
# R776 激励乐章（9267，吟游诗人 1 费普通技能）：**本回合**场上所有己方盟友 +N 力量；
# 「原本职业不属于自己」的盟友（`_other_class_card()` 同一判据）改为 +M。
# ⚠️ 力量记在 `Placement.atk_buff_turn`（本回合力量，回合结束自然清零）——
#    卡面写的是「本回合」，**不是** `totem_atk` 那层要挂到战斗结束的持续 buff。
const ANTHEM_ID:= 9267
const ANTHEM_POWER:= 4         # 同职业盟友 +4
const ANTHEM_POWER_OTHER:= 6   # 原本职业非自己的盟友 +6
# R776 管风琴（9268，吟游诗人 4 费史诗工事 · 0 力量 / 射程 7 / 19 生命）：
#   ① **攻击时**从卡组取一张随机技能卡入手，该卡本回合费用 -1 —— 直接复用
#      `_fetch_skill_card()`（赤狐 9034 的唯一口），不另写一份取牌逻辑；
#   ② 在场时**每使用一张技能卡** → 对所有敌人 3 点伤害（场上每有一台各结算一份）。
# ② 的挂点在 `_note_card_played()`（出牌唯一收尾口），与疾风 / 潜影者同一排。
const ORGAN_ID:= 9268
const ORGAN_TRAIT:= "管风琴"
const ORGAN_SKILL_DMG:= 3       # 每用一张技能卡，对所有敌人 3 伤
# R959 大合唱（9298，吟游诗人 5 费史诗技能）：
#   **清空手卡 → 换同等张数的其他职业盟友**：手卡全部「消失」（`void_count` / `void_cards`，
#   与独行 9189 / 专注 9122 / 新生 9148 同口径 —— 既不回手牌也不进弃牌区），
#   换进来的每张**本场**费用为 0（复用 `state.hand_free`：判据是「此刻还在手牌里」，离手自动恢复原价）。
# ⚠️ 「所有手卡」= 结算那一刻的 `state.hand`：`use_spell` 在结算前就 `remove_at` 掉了本卡，
#    所以本卡自己不在其中（与独行读手卡同一口径，不必特判）。
# ⚠️ 张数必须**先读后清**：清完再数就是 0 张，这 5 费就白付了。
const GRAND_CHORUS_ID:= 9298
# R745 野性图腾（工具 7008）：**使用后**本场所有己方盟友 +2 力量。
# 与竖琴同一套持续 buff（`Placement.totem_atk` + `effective_power()`），
# 但生效判据是「本场是否已经用过这个工具」，不是「是否持有道具」（用完就摘槽了）。
const WILD_TOTEM_ATK:= 2
# R383 骑士剑（6053，剧情解锁道具）：本场战斗**第一次击杀敌人**之后 ——
#   己方所有盟友 +1 力量（与竖琴同一套持续 buff 写法），己方技能伤害 +1。
# ⚠️ R634（店长口径「骑士剑从＋2改为＋1（全部）」）：数值**只住在这两个常量里**。
#    三处调用（`_sync_knight_sword` / `_relic_on_enter_buffs` / `_spell_dmg`）全读它，
#    以后调数值只改这里；判据里别再写死数字（写死就会「代码 +1、某处 +2」）。
const KNIGHT_SWORD_RELIC_ID:= 6053
const KNIGHT_SWORD_ATK:= 1
const KNIGHT_SWORD_SPELL:= 1
# R534 三个机器人（6060，追加故事「通缉令」解锁道具）：
#   每 **3 个己方盟友** 被破坏 → 抽 1 张卡（工事不算；计数每场战斗重置）。
const THREE_BOTS_RELIC_ID:= 6060
const THREE_BOTS_NEED:= 3
# R586 正义背刺（6064，故事 5「新的委托」解锁道具）：对满血的敌人伤害加倍。
#   两个扣血落地口共用 `_justice_backstab_mult()` 唯一判定口；常驻被动，不进高亮。
const JUSTICE_BACKSTAB_RELIC_ID:= 6064
const JUSTICE_BACKSTAB_MULT:= 2
# R593 机械臂（6065，故事 6「轰鸣之后」解锁）：战斗开始生成一张随机盟友，
# 只有这张独立副本在首个我方回合费用 -1；离手 / 回合结束即恢复。
const MECHANICAL_ARM_RELIC_ID:= 6065
const MECHANICAL_ARM_DISCOUNT:= 1
# R983 第二层第三位主持人「铆钉」（机器人工匠）的三件起始道具。
# 判据一律走 `RunState.has_relic()`：`FieldState` 里没有 `self_relics` 快照，
# 而这三件里有两条要判在 place / reset_units（单位落地那一刻）。
const POCKET_WATCH_ID:= 6101      # 凝固怀表：落地当回合不能行动，但首伤免掉
const SUPER_SPRING_ID:= 6102      # 超级发条：每回合多一轮行动，之后眩晕 1 回合
# ⚠️ 别叫 SPRING_RELIC_ID —— 那个名字 987 行已经给了「泉水」6035（后排回血）。
const WRENCH_RELIC_ID:= 6103      # 扳手：开场抽一张盟友 / 工事入手，本局生命 +8
const WRENCH_HEALTH_BONUS:= 8
const GEAR_RELIC_ID:= 6104        # 加速齿轮：每回合多抽 2 张，之后随机一张没次元的手牌获得次元
const GEAR_EXTRA_DRAW:= 2
# R987 记账本（6094）：R982 设计稿里预留的号，本轮落地并改归**铆钉**。
# 判据走 `cost_of()`（当前费用的唯一口），不是 `card.cost` —— 见 `_note_card_played`。
const LEDGER_RELIC_ID:= 6094
const LEDGER_MIN_COST:= 3
const LEDGER_ENERGY:= 1
# R766 猴爪（6066）：每场战斗的**前三个回合开始时** ——
#   ① 随机一张**其他职业卡**进手牌；② 向**卡组**（永久 `RunState.deck_ids`）塞一张「懊悔」。
# ⚠️ 「其他职业」的唯一判据是 `_other_class_card()`：**有明确职业归属且不是玩家当前职业**。
#    公用卡（class 留空，如雪豹 8081）**不算** —— 与诗 6069 的 `_poem_ally()` 故意不同
#    （那里公用卡也算，因为诗吃的是「不是我谱的曲」，猴爪要的是「从别人家借来的卡」）。
# ⚠️ 「加入卡组」= 永久卡组，**本场抽牌堆不掺** —— 下一场战斗才抽得到。
const MONKEY_CLAW_RELIC_ID:= 6066
const MONKEY_CLAW_TURNS:= 3
const MONKEY_CLAW_DISCOUNT:= 2   # R769 建机制 -1；R823 店长口径上调为 -2（发进手牌的那张，本回合费用 -2）
const REGRET_CARD_ID:= 9265
const FOREST_GUARD_ID:= 9037
const FOREST_GUARD_LAST_WORD_DRAW:= 1   # R663 森林守护附带的「死亡：抽一张卡」
const WISDOM_SPELL_ID:= 9005
const WISDOM_REBATE_ZONE_MIN:= 2        # R663 智慧：效果区至少几张才回费
const WISDOM_REBATE_ENERGY:= 1          # R663 智慧：回复几点费用
const TIGER_ID:= 9038
const TIGER_ATK_BUFF:= 2
const CROW_ID:= 9039
const CROW_TRAIT:= "鸦"
const HOUND_ID:= 9040
const HOUND_ATK_BUFF:= 2
const QUICK_STRIKE_ID:= 9041
const QUICK_STRIKE_DISCOUNT:= 1
const BITE_ID:= 9042
const BITE_ATK_BUFF:= 5
const TENACITY_ID:= 9053
const TENACITY_HP:= 3
const BEAST_TRAIT:= "野性"
const BEAST_DMG_BONUS:= 1
const BEAST_HP_BONUS:= 2
const ICE_WALL_SPELL_ID:= 9043
const ICE_WALL_ID:= 9044
const ICE_WALL_COUNT:= 3
const WIND_FORCE_TRAIT:= "疾风"
const WIND_FORCE_DMG:= 4
const RAT_ID:= 9046
const MECH_DUCK_ID:= 9047
const CLOCKWORK_DUCK_ID:= 9048
const MECH_DUCK_SUMMON_COUNT:= 2
const CLOCKWORK_TRAIT:= "发条"
const MECH_GROW_TRAIT:= "机械成长"
# 使魔之力（9115 敌方效果卡，R60）：挂在**敌方效果区**，每回合开始使场上
#   带「使魔」trait 的单位（trait 常量见 FAMILIAR_TRAIT）力量 +1（永久，无上限）。
#   加成只给「使魔」，不像机械成长那样给全部友方 —— 让巫师的使魔越滚越快。
const FAMILIAR_GROW_TRAIT:= "使魔成长"
const FAMILIAR_TRAIT:= "使魔"
const FAMILIAR_DUCK_ID:= 9009
const WIZARD_DUCK_ID:= 9008
const WHALE_WRATH_ID:= 9050
const WHALE_WRATH_DMG:= 11
const WHALE_PICK_COUNT:= 2
const NATURE_FORCE_ID:= 9051
const NATURE_FORCE_BASE:= 1
const TURTLE_DOVE_ID:= 9052
const TURTLE_DOVE_DISCOUNT:= 1
const DRAGON_BREATH_ID:= 9054
const DRAGON_BREATH_DMG:= 4      # R227：3 → 4（4 点 × 5 次 = 20，原 3 × 6 = 18）
const DRAGON_BREATH_HITS:= 5     # R227：6 → 5
# R527（用户口径）：狂暴去掉「本回合」—— 授予的是**永久双动**（`Placement.haste_double`，
#   与哈气 9024 / 巴兰-α 同一字段；哈气那份 R952b 起带 1 回合期限），单位离场即重置。
const FRENZY_ID:= 9055
const FRENZY_ACTIONS:= 2
const FRENZY_DISCOUNT:= 2   # R663：用户口径「-1 费」改为「-2 费」（2 费卡在 3 盟友时即为 0 费）
const FRENZY_ALLY_MIN:= 3
# ---- R227 → R689：生命循环（9150，森林精魄 · **1 费史诗效果卡**）----
# R689 店长口径：由「0 费技能、选一个己方盟友」改成「**效果卡**，使用时己方所有盟友获得
# 「次元」与「死亡：将一张种子加入手卡」」。机制主体沿用 R227，只换卡种与产出：
#   * 次元 → **离场即消失**：进消耗区（`void_count`），不进弃牌区
#     （`_destroy` 的己方分支认这个字段，与「离场消失」trait 同路）；
#   * 死亡 → 被破坏时把**一张种子**（9248）加入手卡（`_deathrattle` 的 `life_cycle` 分支）。
# ⚠️ 「死亡」字段是**通用标记**（幼龙 / 腐化尸鬼 / 捕兽大师等各有死亡，按卡 id 结算）→
#    本卡的效果绝不能用 `has_affix("死亡")` 判，只认 `Placement.life_cycle`。
# ⚠️ 改成效果卡后**不再有目标选择**：`use_effect()` 不传 target → 一次性授予全场（见
#    `_life_cycle_all()`）；效果区留一张，多张不叠加（卡面已写明）。
const LIFE_CYCLE_ID:= 9150
# R689 种子（9248，森林精魄 · 0 费效果卡 · token，只有生命循环产出）：
# 回合开始时**破坏效果区里的自己**，随机二选一：+1 费用 / 一张随机卡加入手卡。
# 可叠加：效果区几张就各结算一次（卡面写 X）。
const SEED_ID:= 9248
const SEED_TRAIT:= "种子"
# R689 被眷顾者（9249，森林精魄 · 3 费史诗技能）：
# 随机把抽牌库一张效果卡的**复制**打出（原卡留在抽牌库），再回复等于抽牌库里效果卡张数的费用。
const BLESSED_ID:= 9249
# R229：商店附魔「起手」的 id —— 带这个附魔的卡**第 1 回合必定被抽到**
# （开局把它挪到牌库顶，与警觉 9109 同一套 `_ensure_opening_card` 手法，不动随机源）。
const ENCHANT_OPENING:= "opening"
# R370：商店附魔「抽牌 +1」的 id —— 带这个附魔的卡**打出后抽 1 张**。
# 挂点 = `_note_card_played()`（出牌**唯一**收尾口）→ 单位 / 工事 / 场地 / 技能 / 效果 /
# 两段式技能全部自动吃到，不必去 8 个 `cast_*` 各补一遍。
const ENCHANT_DRAW:= "draw"
# R1093：商店附魔「费用 -1」的 id —— 带这个附魔的卡**本场被打出过**后，附魔图标变灰
# （减费已兑现的纯视觉标记）。挂点同样在 `_note_card_played()`，不参与任何机制结算。
const ENCHANT_COSTDOWN:= "costdown"



const MIRROR_TRAIT:= "镜像"
# 幽深回响（9002，R688 取代迅捷）：使用时复制进抽牌库，回合开始按效果区张数打 X 下。
# R1048 店长口径：单次伤害由卡面固定 7 改为「1 + 2×floor(完整卡组张数/10)」。
#   X 仍是效果区张数；「卡组」按项目定案 = 完整卡组 RunState.deck_ids（跨战斗增删保留），
#   不是本场待抽区 state.deck —— 本卡自己塞进抽牌库的副本不计入。
const ECHO_TRAIT:= "幽深回响"
const ECHO_BASE_DMG:= 1
const ECHO_DECK_STEP:= 10
const ECHO_STEP_DMG:= 2
const DETERRENCE_TRAIT:= "威慑"
const ARCANE_TRAIT:= "奥秘"

const ARCANE_CHARM_RELIC_ID:= 6020
const ARCANE_CHARM_DISCOUNT:= 1
const WISDOM_SURGE_ID:= 9059
const WISDOM_TRAIT:= "智慧"
const AETHER_BARRIER_ID:= 9060
const AETHER_TRAIT:= "风暴"
const ENDLESS_BLESSING_ID:= 9061
const BLESSING_TRAIT:= "加护"
const FAMILIAR_NIGHT_ID:= 9062
const FAMILIAR_NIGHT_TRAIT:= "使魔之夜"

# R268：9063 / 9064 的触发条件 = **只认效果卡**（技能卡不再触发）。
const AETHER_ROAR_ID:= 9063
const AETHER_ROAR_TRAIT:= "飓风咆哮"
const SPACE_GUARD_ID:= 9064
const SPACE_GUARD_TRAIT:= "和风守护"
const SELF_HEAL_ID:= 9065
const SELF_HEAL_TRAIT:= "自愈"
const STONESKIN_ID:= 9066
const STONESKIN_TRAIT:= "石肤"
# R407 易名：标识符仍叫 AETHER_*（牵一发动全身，改标识符没有收益），
# 但**卡名 / 词条值**是「大树守卫」—— 卡面「词条：」那一行读的是这里。
const AETHER_GUARD_ID:= 9067
const AETHER_GUARD_TRAIT:= "大树守卫"
const AETHER_GUARD_CAP:= 5
# R407 易名：以太恶魔 → **水元素**（标识符保留 AETHER_DEMON_*）。
const AETHER_DEMON_ID:= 9068
const AETHER_DEMON_TRAIT:= "水元素"
# R690：水元素「使用时」给的那张场地卡 = 漩涡 9186。它是剧情卡（`locked`，卡组里没有），
# 水元素目前是它**唯一的获得渠道** —— 所以这里按卡库造卡，不查牌库。
const WATER_VORTEX_ID:= 9186
const DEMON_FETCH_DISCOUNT:= 2
const DUCK_NEST_ID:= 9069
const DUCK_NEST_TRAIT:= "鸭窝"
const EGG_VANISH_TRAIT:= "离场消失"
const RALLY_ID:= 9070
const RALLY_TRAIT:= "群起攻之"
const IRON_FENCE_SPELL_ID:= 9071
const IRON_FENCE_ID:= 9072
const IRON_FENCE_TRAIT:= "铁栅栏"
const OWL_ID:= 9073
const SPRITE_ID:= 9074
const SPRITE_EFFECT_DISCOUNT:= 2
const NIGHT_GROW_TRAIT:= "夜行"
## 夜鸭（9027，R270）：「惧光」—— **奇数回合**时移速 -1、攻击距离 -1，
## 且力量**临时减半**（R324 追加，实现在 `Placement.effective_power()` 出口，只算不写回）。
## 判据用 **id 而不是 trait** —— 「夜行」是「回合开始力量 +1」的成长族 trait，
## 以后再有夜行单位不该被顺手削弱；这条明确只属于夜鸭。
const NIGHT_DUCK_ID:= 9027
const NIGHT_DUCK_WEAK:= 1

## R340：敌方效果卡「永夜」（9178）—— 夜鸭**不再虚弱**：奇数回合也不吃「惧光」。
## 判据只看**敌方效果区**有没有这个 trait（见 `_refresh_night_owl`），多张不叠加。
const ETERNAL_NIGHT_TRAIT:= "永夜"

# ── 第 37 轮（2026-10-01）新卡 ──
# 魔法塔（9075 工事）：在场时，该方「伤害类技能」原本费用每 1 点 → 额外 1 点伤害。
const MAGIC_TOWER_TRAIT:= "魔法塔"
# 魔力核心（9076 效果）：每回合使用的第一张技能卡费用 -1、伤害 +1（效果区多张不叠加）。
const MAGIC_CORE_TRAIT:= "魔力核心"
const MAGIC_CORE_DISCOUNT:= 1
const MAGIC_CORE_DMG:= 1
# 火球术（9007 技能）：2 费；对目标格**十字（中心 + 四邻）**各 20 伤、不分敌我；
# 空格落在「HP 行」上 → 直击那一方的 HP（见 `_blast` / `damage_cell`）。
# R242：提成常量 —— 战斗场景的「AOE 范围提示」要按同一个 id 判形状，别再各写一遍字面量。
const FIREBALL_ID:= 9007
# 陨石术（9077 技能）：10 费；十字范围 40 伤、不分敌我；「留手」不弃；每次用技能永久 -1。
const METEOR_ID:= 9077
const METEOR_DMG:= 40
# 复活术取牌机制：从弃牌区取一张盟友回到手卡。
# ⚠️ R528 起 9078「传承记忆」已改成**效果卡**，这个 id 不再以技能身份进入 `_run_spell_effect`；
#   分派分支与选牌面板（battle_scene 的 revive 面板 / `revive_pending` 一族）**保留**，
#   作为「从弃牌区取牌」的可复用机制，测试仍直接调 `_revive_spell()` 守着它。
const REVIVE_ID:= 9078
# 传承记忆（9078 效果卡，R528）：每回合前 N 个死亡的己方盟友回手卡，且手卡内费用 -1。
# 张数 = 效果区里本卡的数量（多张叠加 → 名额 +1）；减费走 `hand_cost_delta`（离手即恢复原价）。
const LEGACY_ID := 9078
const LEGACY_TRAIT := "传承"
const LEGACY_COST_CUT := 1
## R563：传承记忆在**手牌里**时，场上每有 1 个己方盟友 → 它自己 -1 费（实时，离手恢复原价）。
## ⚠️ 与上面那个 `LEGACY_COST_CUT` 是两回事：那个是「盟友被击破回手卡时，那张回手的卡 -1」，
##    结算在 `_legacy_try_return()` 里、走 `hand_cost_delta`；这个只在 `cost_of()` 里按场上数量算。
const LEGACY_FIELD_COST_CUT := 1
# 返修（9127 技能，R188，机械之心 1 费稀有）：从弃牌区选一张盟友/工事回手，
# 并获得永久改造：生命 +3（烤进副本、本场战斗永久，口径同系统升级）。
const OVERHAUL_ID:= 9127
const OVERHAUL_HP:= 3
# 魔像术（9079 技能，R1009）：在己方半场召唤魔像；每回合**第一次**用技能卡，手卡里这张
# **本局 -1**（记 `card_discount`，本场累减、回合结束不清）；卡本身带「保存」。
# ⚠️ R1009 之前是「本回合 -1」（`turn_card_discount`，回合结束随表清空）—— 别改回去。
const GOLEM_SPELL_ID:= 9079
const GOLEM_ID:= 9080
const GOLEM_TRAIT:= "魔像"
# ── 第 38 轮（2026-10-01）新卡 ──
# 风元素（9082 盟友）：8 费 7/20 程2 速1。两条费用机制都挂在 cost_of 链上（显示=判定=实扣）。
# ① 在场时：该方技能牌费用 -1（多张叠加 —— 按该方场上本卡张数算）。
# ② 本次对战中每用技能牌对敌方造成一次伤害：手卡里的本卡费用 -1（本场战斗内累计，不跨战斗）。
# R407 易名：虚空主宰 → **风元素**（标识符保留 VOID_LORD_*；`void_dmg_spells` 这个名字
# 也是「虚空」来的，一并留着 —— 它记的是机制，不是卡名）。
const VOID_LORD_ID:= 9082
const VOID_LORD_TRAIT:= "风元素"
const VOID_LORD_PRESENCE_DISCOUNT:= 1
const VOID_LORD_DMG_DISCOUNT:= 1

# ── R493：压感地雷（9219）──
# 压感地雷（机械之心 · 普通工事）：2 费 1/1 程0，带「超负荷」；死亡时若生命为负数，
#   对**敌方所有单位**造成等同于负血量的伤害（负血越深炸得越狠）。
# ⚠️ R536（用户口径）：同批上线的旧「土元素 9218」已**整卡删除** —— 它与 R523 的 9235
#   同名、机制重叠（都是给盟友加 buff 的土系史诗），玩家在奖励页分不清是两张。
#   这一支只剩压感地雷；9218 的光环 / 减费 / 计数分支一并删净，别再把常量加回来。
const PRESSURE_MINE_ID:= 9219

# ── R523：土元素（9235） / 火元素（9236）——森林精魄的元素系列补完 ──
# 土元素（森林精魄 · **史诗**盟友，8 费 5/13 程1 速1，带「留手」+「嘲讽」）两条机制：
#   ① 入场时对**敌方单位**分配 3X 点伤害：由近及远，一个目标吃满它当前的生命后把
#      剩下的分给下一个（见 `_earth_primal_enter`）。X = 本次战斗中我方使用过的盟友数
#      （含本卡自己 —— `_note_card_played()` 在出牌收尾才累加，这里手动 +1）。
#   ② **还在手上时**：场上每有 1 个己方盟友，这张卡费用 -2（持续型，取当前数量，
#      走 cost_of 唯一口 `_earth_primal_discount`；离手立刻恢复原价）。
#   ⚠️ R536 起库里**只剩这一张「土元素」**（旧的 9218 同名卡已删）；trait 带「留手」+
#      「嘲讽」（R563 加嘲讽 / 血 15→13：站在前场就是把「优先打它」写进卡面），但**不带**
#      「土元素」—— 免得将来再加光环类土系卡时白借 buff（旧 9218 就这么按 trait 查）。
# 火元素（森林精魄 · **稀有**盟友，2 费 4/6 程1 速1）：
#   入场时清空**自己**抽牌堆 / 手卡 / 弃牌区里的所有诅咒（`is_curse()`，按卡种判、
#   不写死 id），每清 1 张对随机一个敌人造成 2 点伤害（见 `_fire_primal_enter`）。
const EARTH_PRIMAL_ID:= 9235
const EARTH_PRIMAL_PER_ALLY:= 3   ## 入场伤害 = 3 × X
const EARTH_PRIMAL_COST_DOWN:= 2  ## 场上每个己方盟友 → 手卡中的本卡 -2 费
const FIRE_PRIMAL_ID:= 9236
const FIRE_PRIMAL_DMG:= 2

# ── R494：阵地保卫者（9220） / 结合者（9221）──
# 阵地保卫者（机械之心 · 史诗盟友）：2 费 3/6 程1 速1。己方带「超负荷」的盟友
#   **因超负荷自身效果**被破坏时（唯一入口 `_overload_tick`），从抽牌库 → 手牌 → 弃牌区
#   依次找一张「阵地保卫者」放到那张卡**原本的格子**（见 `_guardian_take` / `_guardian_backfill`）。
#   ⚠️ R495：**「确定破坏的那一刻」先找源，再破坏**（`_guardian_take` 在 `_destroy` 之前调用）。
#   破坏把那张卡推进弃牌区是**后果**，不算「那一刻」的区域状态 —— 所以阵地保卫者自己
#   超负荷死时不会把自己拉回来。判据是「那一刻它在哪」，不是「排除自身」。
#   判据是 `id`（卡库仅 9220 是这张）：不认 trait —— trait 可以被「合体」「涂装」改出来。
# 结合者（机械之心 · 史诗盟友）：2 费 1/11 程1 速1，带「超负荷」。可以放在**己方单位**
#   的格子上：破坏那个单位，此卡获得它**卡面上的**力量与生命（见 `play_from_hand` 分支）。
const GUARDIAN_ID:= 9220
const BINDER_ID:= 9221

# ── R496：忒修斯奇械（9222）──
# 机械之心 · 稀有盟友 2 费 2/8 程1 速1，带「超负荷」+「次元」。
#   「每次此卡的生命降到 0 或更低」→ 将一张「聚能炮击」9145 加入手卡。
#   ⚠️ 判据是**跨越**（扣血前 > 0 且扣血后 <= 0），不是「处于 0 以下」——
#      超负荷让它负血留在场上，若按「处于」判，之后每挨一下都会再送一张。
#   ⚠️ 挂钩点必须两个：`_hit_unit` 与 `_op_deal_damage`（单目标技能自己扣血）。
#   「次元」= 离场即消失（`_destroy` 认字段 → 进消耗区，不进弃牌区），无需另写。
const THESEUS_ID:= 9222

# ── 流星雨（9083 技能，2026-10-01）──
# X 费卡：施放瞬间 X = 该方剩余的全部费用，一次性全部消耗（类杀戮尖塔）。
# 对随机敌人造成 METEOR_SHOWER_DMG 点伤害、重复 X 次，每次独立随机选目标；
# 费用挂 cost_of（显示=判定=实扣），X 在 use_spell / remote_spell 里**扣费之前**抓取。
# R124：**0 费用时也能使用**（此时 X 记 0）—— can_pay_card 对 X 费卡一律放行，
#       不再是「0 费用打不出/不可点」；空放会照常把这张卡消耗掉（离手进弃牌区）。
const METEOR_SHOWER_ID:= 9083
const METEOR_SHOWER_DMG:= 8

# ── 连斩（9272 技能，R799，暗影刺客稀有）：X 费；对一个目标 7 伤 × X 次 ──
# X 走 `_x_spell_value`（`use_spell` / `remote_spell` 都在 `_pay` 之前抓取，
# 钻头 6077 的「X ≥ 6 翻倍」也挂在这条口上，卡数与次数天然同源）。
const LINK_SLASH_ID:= 9272
const LINK_SLASH_DMG:= 7

# ── 炮火就位（9273 技能，R799，机械之心史诗）：X 费；X 张聚能炮击进抽牌库 + 全体 3 伤 × X 次 ──
const BARRAGE_ID:= 9273
const BARRAGE_DMG:= 3

# ── 余音（9274 技能，R800，吟游诗人稀有）：X 费；X 张「音符」进抽牌库 ──
# 音符（9275）是**内部卡**（`event_only`，不进任何获得池）：0 费，「+2 费 + 抽 2 张」，带「次元」。
# 「次元」在这里不是装饰：没有它，音符打完进弃牌区 → 被洗回牌库 → 又是 +2 费 + 抽 2 张，
# 一张余音就能把牌库变成永动机。用后进消耗区（`_spell_card_gone` 只认字段）才安全。
const ENCORE_ID:= 9274
const NOTE_ID:= 9275
const NOTE_ENERGY:= 2
const NOTE_DRAW:= 2

# ── 邂逅（9286 技能，R872，吟游诗人稀有）：2 张随机音符 + 2 张随机其他职业盟友 → **卡组** ──
# 「加入卡组」按 zh_canonical 的定案（卡组 = 完整卡组，跨战斗增删保留；战斗中待抽区才叫抽牌库）
# → 走 `RunState.add_card()`，与猴爪 6066 塞「懊悔」同一个口。这几张**本场抽牌堆不掺**，
# 要等到下一场战斗才抽得到 —— 所以这里刻意**不**发 `deck_added`（那是抽牌库的塞牌动画）。
# ⚠️ 音符（9277~9283）是 rarity 5 / 隐藏职业卡，平时进不了任何获得池；这张是**唯一**
#    把她们永久塞进卡组的通道。别改成 `state.deck`，那会把「跨战斗投资」变成「本场爆发」。
const ENCOUNTER_ID:= 9286
const ENCOUNTER_NOTES:= 2
const ENCOUNTER_ALLIES:= 2
# ── 即兴演奏（9287 技能，R872，吟游诗人史诗）：使用时 + 接下来两个回合开始，各 1 张随机音符 ──
# 「接下来两个回合」记在 `_improv_left`（引擎实例 = 一场战斗 → 新战斗 / 读档重进自然复位，
# 不进存档字段）；挂点是 `_begin_turn(SIDE_SELF)` 里的 `_improv_tick()`，排在 `_claw_tick()`
# 之后 —— 那时抽牌已完成、手牌状态稳定，满手判定与「抽到但手牌满」走同一条 `_grant_to_hand`。
const IMPROV_ID:= 9287
const IMPROV_TURNS:= 2

# ── 火墙术（9084 技能，2026-10-01）──
# 3 费普通技能：对一横行的**所有单位**（R247 起不分敌我）造成 FIRE_WALL_DMG 点伤害；
# 该横行持续燃烧到**施放方**的下次回合开始，期间任何单位（不分敌我）移动经过该行
# → 再受 FIRE_WALL_PASS_DMG 点。同一个单位从这张卡身上累计最多吃 FIRE_WALL_CAP 点
# （全卡合计上限，不是单次上限；开场即时伤害也算在里面）。
# R264（用户口径「下调火墙术延迟伤害：10-8（15点即时伤害不变）」）：
#   经过灼烧 10 → **8**；即时 15 与单位上限 15 当时都不动。
# R510（用户口径「基础伤害和基础单体伤害上限都调整到 14 点，延迟伤害下调到 7 点」）：
#   即时 15 → **14**、单位上限 15 → **14**、经过灼烧 8 → **7**。
#   上限 == 即时之后「开场就站在这行」的单位一次吃满 14，之后再走进去不再追加；
#   开场不在、后来才走进去的单位先吃 7，还能再穿一次补到 14。
# R387（用户口径「这个限制应该随着火墙术纸面伤害提升而提升」）：14 是**纸面值**，
#   每一面火墙实际用的单位上限 = FIRE_WALL_CAP + 这张卡的即时伤害增量。
#   附魔 +10 → 即时 24 / 经过 17 / 上限 24；没加成时是 14。
const FIRE_WALL_SPELL_ID:= 9084
const FIRE_WALL_DMG:= 14
const FIRE_WALL_PASS_DMG:= 7
const FIRE_WALL_CAP:= 14

# ── 蓄力（9085 技能，2026-10-01）──
# 2 费史诗：本方使用的**下一张技能**结算 2 次（再叠一张就多结算一次）。
# 层数按阵营记账（_charge），在技能结算**之前**取走并清空 —— 所以蓄力绝不会把自己翻倍。
const CHARGE_SPELL_ID:= 9085

# ── 角色：森林精魄（2026-10-01）──
# 熊（8004，角色专属初始卡）：主动发动 —— 代替行动回复 BEAR_HEAL 点生命，之后横置；
# 「在场只能发动一次」记在 Placement.ability_used 上（离场再上场算新单位，可再发动）。
# 荒野形态（6022，角色赠品道具）**R60 重做**：每场战斗中**第一次**自己的 HP 被敌方
# 「普通攻击」打中时（直击 HP 的那条路径，技能/效果伤害不算），这次伤害 -4（最少 1），
# 并对攻击者造成 4 点伤害。用 state.wild_form_used 记「本场已触发」。
# 触发点：_hp_damage_taken 走不动（它管所有 HP 伤害），所以单独在 attack_hp 里判。
# R125：熊 生命 12 → 14（用户口径）。数值只写在 cards.json 上，此处不留副本。
const BEAR_ID:= 8004
const BEAR_TRAIT:= "回春"
const BEAR_HEAL:= 6
const WILD_FORM_RELIC_ID:= 6022
const WILD_FORM_REDUCE:= 4        # 第一次受击减伤
const WILD_FORM_RETALIATE:= 4     # 并对攻击者反伤

# 犀牛（9016，R125 由「骑兵」改名）：**受到的伤害 -1，但每次至少仍受 1 点**。
# 口径与「迅捷」9002（减 2 但至少 1）、荒野形态（maxi(1, raw - 4)）一致 ——
# 因此 1 点伤害仍会掉 1 血，不会被减成完全免疫。
# 判定走 `_unit_damage_taken()` 唯一口（见该函数注释：单位扣血有两个落地口，
# 只挂一处就会被绕过）。词条「骑兵」在本卡改名后无任何消费方，已一并移除。
const RHINO_TRAIT:= "犀牛"
const RHINO_DAMAGE_REDUCE:= 1

# 重甲战车（8058，R275 重做：3 费稀有盟友 3/12/2/1，嘲讽）：
#   **每拥有一层改造，受到的伤害 -1（每次至少仍受 1 点）**。层数口径同 R274 ——
#   手牌 / 牌库攒的层数上场也算（`upgrade_stacks` 随身）。判据走 id：
#   这是单卡专属机制，不污染别的「改造」卡。
const HEAVY_TANK_REDUCE_PER_STACK:= 1

# ── 第二层·普通困难「百臂工场」（R152）──
# 赫卡同克瑞斯（9136）：回合开始时若场上没有其他己方单位 → 力量 +2、受到的攻击伤害减半。
# ⚠️ 力量那一半记 `Placement.hecaton_atk`（由 `_refresh_hecaton` 实时重算写值，
#    与暗影领主同范式）；减伤那一半在 `_unit_damage_taken` 里实时判 `hecaton_atk > 0`。
#    两条都**不烤进 CardData** —— 敌方关卡单位用的是卡库共享实例，写 card 会跨局泄漏。
const HECATON_ID:= 9136
const HECATON_ATK_BUFF:= 2
# 量产型赫利俄斯（9137，工事 6/30）：在场时**除自己以外**的己方单位技能伤害减半（向上取整）。
# 开关 = `FieldState.has_mass_helios(side)`；自身除外在 `_unit_damage_taken` 里判 id。
# R969：再加一条「**场上没有其他盟友时死亡**」→ `_lonely_mass_helios()`（双方回合开始 +
#    任何单位离场后各查一次）。「盟友」按字面判 `kind == "盟友"` —— 它自己是工事，不算。
const MASS_HELIOS_ID:= 9137

# ── 第二层·普通困难「计量工坊」（R758）──
# 三个单位一套：后排常数测量员 9260 / 中排精密计算者 9261 / 前排负载增量员 9262。
# ⚠️ 号段从 9260 起、不是紧接 9252：9253-9255 被并行线（R757 三张机械卡）**预占**过，
#   同一份 cards.json 里出现两个同 id 时，卡库 / 图鉴 / 关卡编成会各读到一张 —— 跳号无害，撞号致命。
# 三套机制一律按 **trait** 判、不认 id —— 以后想把机制复用到别的单位身上，挂个同名
# trait 就行，引擎不用再改（这也是本作「字段 / 特性」体系的既有做法）。
#
# 常数测量员：**作为行动的代替**分配固定 16 点伤害（不是「回合开始触发」—— 店长口径：
#   发动要能行动、发动后算行动过，所以整条行动在 `_ai_act` 里就被换成这一招，
#   走的是与枭熊 / 激光巨炮同一条「专属 AI」通道，见 `_surveyor_act`）。
const SURVEYOR_ID := 9260
const SURVEYOR_TRAIT := "测量"
const SURVEYOR_NAME := "常数测量员"
const SURVEYOR_POOL := 16
# 精密计算者：对方盟友 / 工事入场后把生命压到 15（入场增益结算完之后）。
const CALCULATOR_ID := 9261
const CALCULATOR_TRAIT := "计算"
const CALCULATOR_NAME := "精密计算者"
const CALCULATOR_HP_CAP := 15
# 负载增量员：回合开始往对方抽牌库塞一张「攻击」+ 一张「木栅栏」。
const LOADER_ID := 9262
const LOADER_TRAIT := "增量"
const LOADER_NAME := "负载增量员"
const LOADER_GIFT_ATTACK := 8002      # 「攻击」（1 费技能）
const LOADER_GIFT_FENCE := 8001       # 「木栅栏」（2 费工事 0/8；R862 前是 0/6）
const STARTER_ATTACK_ID := 8002       # 「攻击」（1 费技能；R862 起伤害随难度 5/4）

# ── 角色：暗影刺客（2026-10-01）──
# 终结（9086，角色专属初始卡，0 费技能）：对一个目标造成 RAID_BASE_DMG + X 点伤害，
#   X = 本回合**该方已使用的卡牌**张数；结算时它自己还没记进去 → 首张终结就是 2 伤。
#   计数走 FieldState.self_card_plays / opp_card_plays，回合开始清零。
# 幻影斗篷（6023，角色赠品道具）：持有方**每使用两张牌** → 随机一个敌方单位力量 -1，
#   复用「威慑」那套 atk_debuff / debuff_stage（debuff 在其所属方的回合结束时清除
#   = 持有方的下个回合开始之前恢复）。
const RAID_SPELL_ID:= 9086
const RAID_BASE_DMG:= 2
const PHANTOM_CLOAK_RELIC_ID:= 6023
const PHANTOM_CLOAK_DEBUFF:= 1
const PHANTOM_CLOAK_EVERY:= 2     # R60：每 2 张牌触发一次（原为每 1 张）

# ── 暗影刺客扩展（R45，2026-10-02）──
# 终结（9086，原「突袭」只改名）：4+X 伤，X = 本回合该方已使用的卡牌数（RAID_* 常量沿用）。
# 连刺（9087 技能）：1 费；对目标 GOUGE_DMG 伤；卡组随机 0 费技能卡入手。
# R845（用户口径）：4 → 5 伤。
const GOUGE_ID:= 9087
const GOUGE_DMG:= 5
# 敲晕（9088 技能）：0 费；对目标 STUN_BLOW_DMG 伤 + 本回合力量 -3
# （atk_debuff / debuff_stage=1，与威慑同源）。R845（用户口径）：3 → 2 伤，降力不变。
const STUN_BLOW_ID:= 9088
const STUN_BLOW_DMG:= 2
const STUN_BLOW_DEBUFF:= 3
# 独行（9189 技能，R406，暗影刺客 · 2 费）：对一个敌人造成 LONE_WALK_DMG 伤 + 本回合
#   力量 -LONE_WALK_DEBUFF；**随机让手卡一张盟友 / 工事「消失」**（本场对战移除），
#   把那两张卡的生命值 / 力量**永久**并进这张卡的伤害 / 降力（`CardData.lone_*_bonus`）。
#   * 「含本次」（用户口径）：消失**先于**伤害结算 → 这一下就吃到刚消失那张的数值；
#   * 「本次战斗有效」：累积记在**卡实例**上，跨战斗由每场 `build_deck()` 重建天然归零；
#   * 降力与敲晕 / 威慑同源（atk_debuff + debuff_stage=1，它所属方回合结束清除）——
#     用户卡面没写时效，但工程里**不存在跨回合降力机制**，降力本身仍按本回合口径；
#     被永久加成的只有「这张卡**降多少**」，不是「降多久」；
#   * 左栏不报数（随机 → 给不出最终伤害），见 `spell_now()` 的专门分支。
const LONE_WALK_ID:= 9189
const LONE_WALK_DMG:= 7
const LONE_WALK_DEBUFF:= 1
# 回转（9089 技能，R846 用户口径）：2 费；**对一个目标造成 X 伤 + 抽 X 张**
#   （X = 本回合**其他**卡的使用张数），抽到的牌本回合结束不弃（state.turn_keep）。
const SPIN_DRAW_ID:= 9089
# 影子猫（8006 盟友，R846 用户口径）：打出时，若本回合已使用过 SHADOW_CAT_NEED 张**其他**卡
#   → 抽 SHADOW_CAT_DRAW 张。移速 5 → 2 只是数据（cards.json），引擎不读。
#   ⚠️ 「其他卡」判据 = `self_card_plays`：影子猫的入场钩子跑在 `_note_card_played()` **之前**
#      （见 `_play_from_hand_body`），这个计数器天然不含它自己 —— 不要再 +1。
const SHADOW_CAT_ID:= 8006
const SHADOW_CAT_NEED:= 3
const SHADOW_CAT_DRAW:= 2
# 影魔（8007 盟友）：打出时，手卡所有技能牌本回合 -1 费；每张 0 费技能卡 → +3 生命。
const SHADOW_DEMON_ID:= 8007
const SHADOW_DEMON_HP_PER:= 3
# 偷袭（9090 技能）：0 费；5 伤，目标满血 → 12 伤。
# R845（用户口径）：5 → 4 伤，满血档 12 → 10 伤。
const SNEAK_ID:= 9090
const SNEAK_DMG:= 4
const SNEAK_FULL_DMG:= 10
# 疾风（9091 效果，R845 重做）：**同一个回合内每使用 GALE_NEED 张卡** → 对一个随机敌人
#   GALE_DMG 伤 + 本回合力量 -GALE_DEBUFF；没有敌方单位 → 直击对方 HP（那一档没有降力对象）。
#   * 计数读 `self_card_plays` / `opp_card_plays`（出牌唯一收尾口累加，回合开始清零）——
#     与终结 9086 / 回转 9089 同一个计数器，所以「含本卡」也成立；
#   * 「不可叠加」= 效果区**有没有**（多张也只结算一次），与致命 9226 的 `_zone_has()` 同口径；
#   * 降力与敲晕同源（atk_debuff + debuff_stage=1，到它自己回合结束清除）。
const GALE_ID:= 9091
const GALE_DMG:= 8
const GALE_NEED:= 3
const GALE_DEBUFF:= 1
# 潜伏（9092 效果）：回合开始多抽 1 张；抽到 0 费 → 再抽 1 张（只多这一次）。
const LATENT_ID:= 9092
# 幽灵（8008 盟友）：自己回合开始时自行破坏；破坏时卡组随机技能卡入手（走 _deathrattle）。
const GHOST_ID:= 8008
# 连环戏法（9093 技能）：0 费；4 伤。R442 起两档**各自独立**、都按「其他卡」（不含本卡）算：
#   已用 ≥COMBO_TRICK_DRAW_NEED 张其他卡 → 抽 1 张；
#   已用 ≥COMBO_TRICK_NEED 张其他卡 → 伤害**改为** 10（此时两档同时生效，抽 1 + 10 伤）。
const COMBO_TRICK_ID:= 9093
const COMBO_TRICK_DMG:= 4
const COMBO_TRICK_FULL_DMG:= 10
const COMBO_TRICK_NEED:= 4
const COMBO_TRICK_DRAW_NEED:= 2
# 准备（9094 技能）：1 费；抽 2 张，其中有 0 费 → 再抽 1 张（只多这一次）。
const PREPARE_ID:= 9094
# 怒涛（9095 技能）：2 费；10 伤；弃牌区所有 0 费卡回手。
const TORRENT_ID:= 9095
const TORRENT_DMG:= 10
# 潜影者（8009 盟友）：3 费 3/12；在场时每用一张牌力量 +1（Placement.ramp_atk），攻击后清零。
const LURKER_ID:= 8009
const LURKER_RAMP:= 1
# 回旋斩（9096 技能）：0 费；十字范围（中心 + 四邻）**敌方单位**各 17 伤；
# 使用门槛：本回合先使用 ≥4 张其他卡（can_use_card = 显示 / UI / 引擎同一判定）。
const WHIRL_BLADE_ID:= 9096
const WHIRL_BLADE_DMG:= 17
const WHIRL_BLADE_NEED:= 4
# 夜行（9155 技能，R232，暗影刺客史诗）：2 费；本回合我方所有卡费用为 0；
# 本回合我方出牌上限 NIGHT_WALK_MAX 张（**含本卡**，无论之前还是之后用的）。
## R306「占卜室」两张事件卡
const WISH_ID := 9168            # 许愿：0 费技能，从卡组选一张卡加入手卡（带「次元」字段）
const FLAME_SWORD_ID := 9169     # 烈火之剑：2 费技能，对每一列最靠前的敌人各造成 10 点伤害
const FLAME_SWORD_DMG := 10
const NIGHT_WALK_ID:= 9155
const NIGHT_WALK_MAX:= 5
# 蓄势（9156 技能，R232，暗影刺客普通）：1 费 + 保存；造成 value 点伤害（初始 0）；
# 回合结束时每剩 1 点费用 → 手卡里这张 +CHARGE_UP_PER_ENERGY 伤害（本局累计）。
const CHARGE_UP_ID:= 9156
const CHARGE_UP_PER_ENERGY:= 3
# ── 暗影刺客扩展（R263，2026-10-19）──
# 弹跳飞刀（9160 技能，暗影刺客普通）：1 费；主目标 BOUNCE_KNIFE_DMG 伤，
#   之后从**其它**敌方单位里随机抽最多 BOUNCE_KNIFE_BOUNCES 个，第 i 跳（i 从 1 数）吃
#   BOUNCE_KNIFE_DMG - i × BOUNCE_KNIFE_FALLOFF，即 5 → 4 → 3（R442 增强）。
#   文案口径「在不同敌人间随机弹跳两次，每次伤害 -1」——「不同」= 每跳换一只（抽走即从池里删，
#   且排除主目标），「最多」= 场上不够就少弹（只剩主目标 → 一刀 5 伤，不弹）。
const BOUNCE_KNIFE_ID:= 9160
const BOUNCE_KNIFE_DMG:= 5
const BOUNCE_KNIFE_FALLOFF:= 1
const BOUNCE_KNIFE_BOUNCES:= 2
# 预判（9097 技能）：0 费史诗；二选一：①弃牌区选一张 0 费技能卡（之后本卡消失）
# ②卡组随机非 0 费技能卡入手。面板走 foresight_* 状态机。
const FORESIGHT_ID:= 9097
# R559 传授（8084/8085/8086）：从全角色卡池组合一张盟友/工事卡（拖拽组合 UI）。
const TEACH_IDS: Array[int] = [8084, 8085, 8086]
# 拒绝命运（9098 技能）：2 费史诗；弃掉**全部**手卡 → 从弃牌区把**所有 0 费 / 1 费卡**
#   按弃牌区顺序加回手卡（不超过手牌上限）→ 本卡消失（带「次元」）。
# R292 改「自动结算」：以前是「从弃牌区选等量、必须选满」的模态面板；玩家口径
#   「直接把 0/1 费的捞回来」→ 面板整套（fate_pending / fate_options / fate_pick）已删。
const FATE_REJECT_ID:= 9098
## R580 episode3「委托之外」解锁的两张暗影刺客技能。
const CAT_MOUSE_ID := 9190
const DARK_FUSION_ID := 9191
const CAT_MOUSE_MULT := 2
## R582 episode4「一个声音」解锁的两张机械之心技能。
const AID_FIRE_ID := 9192
const AID_FIRE_DMG := 8
const AID_FIRE_DEBUFF := 8
const TECH_FUSION_ID := 9193
## 技术结合：决定属性的第①张锁死为「构装体」8026。
const TECH_FUSION_BASE_ID := 8026
const FATE_CHEAP_MAX:= 1        # 「0 费卡和 1 费卡」→ 判据 = 卡面费用 <= 1
# 幽光（9099 效果）+ 荧光草（8010 工事 token）：回合开始把荧光草塞进手卡；
# 荧光草在场时该方技能伤害 +1（多株叠加），离场即消失（VANISH trait）。
const GLOW_ID:= 9099
const GLOWGRASS_ID:= 8010
const GLOWGRASS_SPELL_BONUS:= 1
# 潜入（9100 技能）：0 费；选一个己方盟友移动到任意空格（对方后排仍禁入），它本回合力量 +3。
# 两段操作：UI 先点盟友再点目的格 → engine.cast_infiltrate()；敌方 AI / 自动出牌走 use_spell 的自动落点。
const INFILTRATE_ID:= 9100
const INFILTRATE_ATK:= 4
# 不眠（9101 效果）：自己的回合中每次结算收尾时手里没牌 → 抽 1 张；
# 抽到的 0 费卡本回合费用 +1（turn_card_discount 记 -1，回合结束随表清空）。
const SLEEPLESS_ID:= 9101

# ── 暗影刺客扩展（R48，2026-10-02）──
# 回响（9102 技能）：1 费稀有；对所有敌人造成 ECHO_DMG 点伤害，并让它们本回合
#   力量 -ECHO_DEBUFF（与敲晕 / 幻影斗篷同源：atk_debuff + debuff_stage=1）。
#   **使用后返回手卡** —— 唯一的循环代价就是费用，所以设了费用下限 ECHO_MIN_COST：
#   任何减费（魔力核心 / 风元素 / 小精灵…）都不能把它降到 0，否则 0 费无限回手。
const ECHO_ID:= 9102
const ECHO_DMG:= 2
const ECHO_DEBUFF:= 1
const ECHO_MIN_COST:= 1

# 闪躲（9103 技能，R846 用户口径）：0 费**稀有**；**使一个敌方单位力量 -X**，
#   X = 你本回合打出的牌数（`self_card_plays`，自身不计入 —— 结算时本卡还没记账，
#   与终结 9086 的 X 同口径）。降力与敲晕 9088 / 威慑同源（atk_debuff + debuff_stage=1，
#   到它自己回合结束清除）；必须指定**敌方单位**，没有目标就落空。
#   ⚠️ R48~R845 那版「自己受伤转给随机盟友代受 / 全员嘲讽窗口」整条删除，别再加回来。
const DODGE_ID:= 9103

# 收尾（9104 技能）：1 费稀有；对一个目标造成 FINISHER_DMG 点伤害，
#   若打出时它是**手卡里仅剩的一张** → 改为 FINISHER_LAST_DMG 点。
#   「仅剩一张」的判定在结算时读手牌（use_spell 先 remove_at 再结算 → 手牌为空即最后一张）；
#   敌方侧对称：remote_spell 先扣 opp_hand_count 再结算。伤害仍走 _spell_dmg（各路加成照吃）。
# R71 数值加强：基础 4 → 6，触发 15 → 22（手写死数值，回归里有断言钉住）。
const FINISHER_ID:= 9104
const FINISHER_DMG:= 6
const FINISHER_LAST_DMG:= 22

# 残像（9290 技能，R887 店长口径）：1 费**稀有**暗影刺客技能。
#   **在手牌里**变成「你上一张使用的技能卡」—— 本体是 id 9290 的空壳（`unplayable`），
#   一旦它进入手牌之后有技能卡被打出（`afterimage_armed`），引擎就把手牌里这张实例
#   整个换成那张技能卡的**独立副本**（`afterimage = true`）。费用 / 卡面 / 效果 /
#   两段式入口 / X 费 / 次元去向全部按真卡走 —— 所以结算层**不需要**任何残像分支。
#   ⚠️ 「上一张」只算**我方**技能卡（`_note_card_played` 的 SIDE_SELF 分支）；敌方技能卡
#      不参与。本场战斗内一直跟随，回合结束不清；每场新战斗新建 FieldState → 自然归零。
#   ⚠️ 判据是「这张卡**进入手牌之后**有没有技能卡被打出」，不是「本场有没有打过」——
#      否则抽到手当场就能白嫖上一张，店长口径明确否掉了这种读法。
const AFTERIMAGE_ID:= 9290

# ================= 场地卡 =================
# 场地卡（CardData.is_field()）**不是单位** —— 不占位、不能被攻击、不挡路、不进 AI 行动队列。
# 它钉在**一个格子**上（FieldState.field_effects，唯一写入口 set_field，每格最多 1 个）。
# 现存场地只有两族：
#   * **持续型**（trait「持续场地」）：不因任何经过而触发、也不会消失，按自己的时机结算 ——
#     清泉 8028 / 维修间 8036 / 改造工厂 8037 都走 `_field_aura_tick`；
#     漩涡 9186 / 毒沼 8082 同属这一族，但 R681 起改由 `_field_owner_tick()` 按
#     「**使用者回合**」统一结算 —— 见那支的注释，别按白名单把它们当成「漏掉的那两张」；
#   * **标记**（R503，9224）：暗影刺客的伤害增幅场，同样不触发、不消失，
#     判据读 `FieldState.mark_cell()`，**同一时刻只存在一个标记**。
# ⚠️ R503（用户口径「移除暗影刺客所有陷阱 / 场地相关的卡」）：原本那 8 张一次性陷阱
#    （爆炸 8011 / 冰霜 8012 / 冻结 8013 / 剧毒 8014 / 穿刺 8016 / 巨物 8017 / 黑暗 8063 /
#    落石 9159）连同「移动经过即触发并停止移动」「场地精通加成」「毒 / 禁足 / 冰冻挂毒」
#    整套机制**卡与引擎分支一起删干净了**（`_field_trigger` / `_field_block_index` /
#    `_trap_still_tick` / `_field_mastery` / `_workshop_supply` 全部不存在；
#    `_poison_tick` 在 R556 由毒沼 8082 重新激活，R663 起毒瓶与它共用账本）。
#    ⚠️ R663 已另起一套**陷阱消耗品**（traps.json / RunState.traps / FieldState.trap_fields）：
#    独立栏位 + 独立场地表，不是把这 8 张卡加回来；旧卡与旧触发链仍保持删除。

# ── R83：清泉（8028）—— 场地卡的**第二个机制类别：持续型** ──
# 现有 6 张场地（8011~8017）全是「**一次性触发**」：敌人移动经过 → 结算 → 该格消失。
# 清泉反过来：**不因任何经过而触发、不会消失**，只是「站在这格的单位在自己回合结束时 +3 血」。
# 于是它**必须被排除出陷阱那条链**（否则敌人一走过就被白白消耗掉，这张牌等于废）：
#   * 它没有任何「踩上去就结算」的效果 → 单位站上去照常行动；
#   * 它不会被任何经过「吃掉」，只有玩家再放一块场地才会被顶掉。
# 判据是 **trait「持续场地」**（R83 新增），走 cards.json —— 加新的持续型场地只要写这个 trait。
const FOUNTAIN_ID:= 8028
const PERSISTENT_FIELD_TRAIT:= "持续场地"
const FOUNTAIN_HEAL:= 3
# ── R88：持续型场地的第二族（「改造工厂」8037）──
# 维修间 8036（1 费稀有，机械之心）：站在上面的**己方**盟友/工事在自己回合结束时回
#   `CardData.field_heal` 点血（R276：2 → 4）。**与清泉 8028 是同一族机制、只差生效对象**。
# 改造工厂 8037（2 费普通，机械之心）：站在上面的**己方**盟友/工事在自己回合结束时
#   获得一次「改造」+1 力 / +1 血，**每回合都结算、可无限叠加**。
# ⚠️ 这两张都写了 trait「仅玩家可放置」→ 敌方 `remote_play` 直接拒放（用户口径）。
# 结算唯一口仍是 `_field_aura_tick`：它现在**按 trait 分派**而不是按卡 id 白名单，
# 所以加新的持续型场地只要写对 trait +（治疗型还要填 `field_heal`），引擎一行都不用改。
const REPAIR_BAY_ID:= 8036       # 维修间
const UPGRADE_FACTORY_ID:= 8037 # 改造工厂
const PERSIST_UPGRADE_TRAIT:= "持续改造"   # 改造工厂的判据 trait
const PLAYER_ONLY_FIELD_TRAIT:= "仅玩家可放置"
const UPGRADE_FACTORY_ATK:= 1
const UPGRADE_FACTORY_HP:= 1
# ── R1053：滚球 9301（机械之心 · 2 费 · 稀有 · **场地卡**，但走「选列」目标模式）──
# 用户口径（2026-12-18）：「对一列的第一个敌人造成 14 伤害，之后掉落到其面前的格子，
#   可以被盟友拾起并且费用 -1。（使用时只选列。造成伤害后在伤害目标下方一格生成场地，
#   类似陷阱，但是需要友方单位在此格使用 / 移动到此 / 在此停留到回合结束才能触发。
#   触发后回到手卡（回合结束则在手卡丢弃后）。）」
# 机制定位：它不是持续型场地（没有「持续场地」trait，不参与 `_field_aura_tick` /
#   `_field_owner_tick` 的持续结算），也不是 R503 删掉的那套「敌人经过即触发」旧陷阱 ——
#   是**只认友方**的**可拾起场地**：
#     * 出手走 `use_spell` → `_cast_roll_ball()`（只读列号；对第一个敌人 14 伤；
#       之后 `set_field` 落到目标下方一格，row + 1 朝我方一侧）；
#     * 这张手牌**不进弃牌区**（它变成了场上的球）—— 所以 `use_spell()` 开头就把它分流走，
#       不进 `_use_spell_body()`（那边会记技能次数、把卡送弃牌 / 消耗区）；
#     * 拾起唯一口 `_roll_ball_pickup()`：摘场地 → 独立副本**费用 -1**（下限 0，烤进副本、
#       本场永久，同轻量化 8068 的口径）→ `_grant_to_hand` 回手；
#     * 三种触发：单位落位 `_on_unit_placed`（使用）/ 位移 `_on_unit_moved`（移动 + 换位）/
#       使用者回合结束 `_field_owner_tick`（停留到回合结束：回手后由 `discard_hand()` 弃掉）。
#   判据统一认「友方」= 单位 owner == 场地 owner（`state.field_owner[cell]`），敌方踩上不触发。
const ROLL_BALL_ID:= 9301
const ROLL_BALL_DMG:= 14
const ROLL_BALL_COST_CUT:= 1
# ── R381：漩涡 9186 / 鹅 9187（森林精魄剧情卡，暂无解锁渠道）──
# 漩涡（R557 起 3 费场地）：持续型场地（同清泉 / 维修间那族，但结算时点见下）。
#   * 使用（放置）时：若落格没有单位，随机把一个「与此格距离 1」的单位拉过来 ——
#     结算口 = `_vortex_pull()`（挂在场地 play 分支、`set_field` 之后）。
#   * **使用者回合结束时**：对格上的单位（**不分敌我**）造成 `field_vortex_dmg + vortex_stacks`
#     点伤害，然后 `vortex_stacks +1`（「后续受到的漩涡伤害 +1」）—— 结算在 `_field_owner_tick()`。
#     ⚠️ R681 之前是「谁站在上面就在**谁自己的**回合结束结算」：把漩涡放在敌人脚下要等
#     敌方回合结束才掉血，玩家放完卡、结束回合看不到任何数字（用户口径「漩涡：应该是
#     玩家回合结束就结算伤害」，随后定为通则「所有地形效果的回合，如无特殊说明，都按使用者来」）。
# 鹅（2 费盟友 1/9）：攻击后把目标沿攻击方向击退 1 格、自己前进 1 格（R677 文案同步）。
# 结算口 = `_goose_lunge()`（挂在 attack 尾部「攻击者还活着」那块里）。
const GOOSE_TRAIT:= "扑击"
# ── R89：无限装甲 8038（机械之心史诗盟友 3 费 4/13/1/1，R957g 下调身材）──
# 「**每回合一次**：场上的这张卡被「改造」时，将一张「升级」加入手牌，
#  那张牌在手牌里费用为 0，离开手牌后恢复原价。」
# ⚠️ R276（用户口径）：**固定给「升级」8027** —— 原先是「奖励池里随机一张效果含
#   『改造』的技能卡」，现在不再随机；其余口径（每回合一次 / 手牌内 0 费 / 只在场上算）全不变。
#
# 三个实现决定（用户当时已睡，按最合理口径定的，写在这里供日后核对）：
#  ① **候选池 = 本角色奖励卡池**里筛「技能 + effect_text 含『改造』」
#     —— 与机关工坊 8015 / 捕兽大师 9126 取场地卡同源口径（不是牌组，是卡池）。
#  ② **免费重置判据 = 「此刻还在不在手牌里」**（`state.hand_free` + `cost_of` 里验
#     `state.hand.has(card)`）—— 离手口有 10 处，逐个挂钩必漏，靠判据一次解决。
#  ③ **「每回合一次」记在 Placement 上**（`upgrade_feed_turn`，比对 `turn_total`），
#     所以它是**该卡自己**的限制：换一张装甲上场就有一份额度（与「场上单位」的语义一致）。
const INF_ARMOR_ID:= 8038
const INF_ARMOR_TRAIT:= "改造供能"     # 判据 trait（写卡面，走 from_dict/to_dict）
const UPGRADE_KEYWORD:= "改造"          # 候选池筛选关键词（卡面 effect_text 含它就算「改造牌」）
const INF_ARMOR_FEED_COST:= 0           # 供能牌在手牌期间的费用
# ── R90：系统升级 8039 + 批量传输 8040（机械之心稀有技能，各 1 费）──
# 两张都是「**改造手牌**」，与已有的「改造场上单位」是**两码事**：
#   * 场上改造（升级 8027 / 自我修复 8035）加在 `Placement` 上 → **离场还原**；
#   * 手牌改造（这两张）**烤进 CardData** → 跟着牌走，本场战斗永久。
# 之所以能烤进卡：改的是**手牌里那个独立副本**（`from_dict` 复制过），不是卡库实例；
# 下一场战斗 `RunState.build_deck()` 重新从卡库取实例 → 自动重置。
# 代价也**永久 +1**（用户口径「打出之后费用还加」）。
const SYS_UPGRADE_ID:= 8039
const BATCH_TRANSFER_ID:= 8040
const SYS_UPGRADE_COST_ADD:= 1   # 费用 +1
const SYS_UPGRADE_ATK:= 3        # 力量 +3
const SYS_UPGRADE_HP:= 6         # 生命 +6
# ── R273：批量传输与「系统升级」拆开口径 ──
# 原来 8040 直接复用 SYS_UPGRADE_*（费用 +1 / 力量 +3 / 生命 +6），
# 现在改成**不涨费用、只 +1 力 +4 血** —— 两个技能从此各有一套数，
# 别再合并（合并就是下一次改动漏改的根源）。
const BATCH_TRANSFER_ATK:= 1     # 力量 +1
const BATCH_TRANSFER_HP:= 4      # 生命 +4
const BATCH_TRANSFER_DRAW:= 1    # 批量传输：改造完抽 1 张卡
# ── R198：回收 8064（机械之心 1 费史诗技能：把手牌里一张卡换成素体）──
# 与「系统升级」同族（都改**手牌**、都烤进副本、都本场战斗永久），但结算是
# **换卡**而不是加数值：目标被**原位替换**成一张干净的「素体」副本（8025），
# 并立刻吃一次改造 = 生命 +RECYCLE_HP。走 `_upgrade_hp_gain` 唯一口 →
# 素体自己的 `upgrade_hp_bonus`(1) 照算 → 实际 +9（1 费 1/12），与「系统升级」同口径。
# 目标**不限盟友/工事**（素体就是盟友，技能/场地卡照样回收）—— 这是它的价值：
# 把用不上的废卡换成一张能留手的 1/12。唯一入口 `cast_recycle(手牌序号, 目标序号)`。
const RECYCLE_ID:= 8064
const RECYCLE_HP:= 8              # 改造基数（素体自身 +1 额外照算 → 实际 +9）
# ── R200：货物 8065（运送委托）—— 3 费工事 0/6/0/0（R280 费用 1 → 3）──
# **被破坏时从卡组中删除**：`_destroy` 己方分支唯一口 —— void（不进弃牌区）
# + `RunState.remove_card` 删卡组那份。货物是「占卡组名额的负债」：
# 带着它进第二层，第一个事件房会变成「委托完成」。
const CARGO_ID:= 8065
# ── R202：机械之心扩展（发明专家 / 随心组装 / 聚能炮击 / 填充）──
# 「发明专家」（9143，2 费稀有效果）：己方每次在战斗内**变化**一张卡 → 回复 2 费。
# 变化事件统一走 `_transform_hand_card` / `_invention_refund`。
const INVENTION_EXPERT_ID:= 9143
const INVENTION_REFUND:= 2
# 「随心组装」（9144，1 费史诗技能）：将手牌里所有卡变成随机奖励卡（按稀有度三等分）。
const ASSEMBLE_ID:= 9144
# 「聚能炮击」（9145，1 费稀有技能）：造成 9 点伤害；2026-12-11 起**上一张技能卡不是本卡时**才抽 1 张。
const ENERGY_CANNON_ID:= 9145
const ENERGY_CANNON_DMG:= 9
# 「折射炮」9211（R465，机械之心 3 费**史诗效果卡**）：
#   ① 打出时：把一张「聚能炮击」9145 加入手卡（走 `_grant_to_hand` 唯一口）；
#   ② 此后每一发「聚能炮击」，**除主目标外**再对一个随机其他敌方单位造成**等量**伤害。
# 落地细节（都在 `_refract_extra_shot()` 里）：
#   * 额外那一发走 `_hit_unit`（护盾 / 减伤 / 抗性 / 侦察塔光环照常生效），
#     seq=1 → 界面按 R363 的多目标节奏逐格错开落地，不会和主目标那一下叠在一起；
#   * 目标池 = **除主目标外仍在场的敌方单位** —— 不打自己人、不直击 HP；
#     场上只剩一只敌人时落空（卡面写的是「其他」）；
#   * 伤害口径 = 这一发的总量（含 8075 谟涅摩叙涅 +7 等 `_spell_dmg` 加成），
#     不是卡面那个 9 —— 否则「同一发炮击打出两个数」会被玩家读成 bug；
#   * **不叠加**：效果区多张也只多打一发（与发明专家 9143 的「不可叠加」同口径）。
const REFRACT_CANNON_ID:= 9211
const REFRACT_TRAIT:= "折射"

# ── R467：洞穴 · 枭熊（9212 关卡效果卡 / 9213 玩家传说卡 / 9214 敌方本体）──
# 枭熊的**行动**只有一种：跳到任意空格（也可以原地起跳），落地时对周围**距离 1** 的
# 敌方单位各造成一次「等同于它力量」的伤害。它**不能进行常规攻击** —— 卡面程 0，
# `attack_targets` / `hp_targets` 自然恒空，不需要额外闸门（这是本作既有的「程 0」语义）。
# 判定口：
#   * `is_leaper()` —— 能不能跳（带「跳跃」trait）
#   * `leap_cells()` —— 能跳到哪（唯一口：`_reachable` 的绿格、AI、引擎的落点校验全读它）
#   * `_leap()` —— 跳跃本身（位移 → 场地/火墙 → 落地重击 → 横置），**唯一入口**
# ⚠️ 「不能跳到敌方后排 HP 格子」不是枭熊专属规则 —— `unit_slot_allowed()` 本来就拦
#    「对方后排行」，闪现（鸭子暗杀者）/ 召唤 / 位移全走那一条，这里不要再写一遍。
const OWLBEAR_TRAIT:= "枭熊"
const OWLBEAR_LEAP_TRAIT:= "跳跃"        # 行动 = 跳跃（唯一判据 trait）
const OWLBEAR_INSTINCT_TRAIT:= "枭熊本能"  # 关卡效果卡 9212 的 trait（挂在敌方效果区）
const OWLBEAR_GUARD:= 1                  # 半血以上：受到的伤害 -1
const OWLBEAR_HP_PER_X:= 9               # 传说卡：生命 = 9X
const OWLBEAR_CARD_ID:= 9213
const OWLBEAR_FOE_ID:= 9214
# ── R539/R540：巨炮防线 · 激光巨炮（9241，敌方工事）──
# 「程 0 + 专属行动」的第三种单位（前两种：枭熊 9214 跳跃、鸭子暗杀者 9112 闪现）。
# 程 0 让 `attack_targets` / `hp_targets` 恒空 —— 它的威胁全部来自这里：
#   * 行动 = **一轮打满三列**：每列对**该列第一个**敌方单位造成等同于力量的伤害（R540 三合一）；
#   * 某一列一个目标都没有 → 该列直击对方 HP（走 `_damage_player`，与 attack_hp 同口径）；
#   * 沉睡 / 力量成长都不写进这里：沉睡沿用 `FieldState.SLEEP_TRAIT`（恶魔鸭同一套，
#     回合结束 -1、受到伤害也 -1），成长用关卡 `enemy_growth`（每回合 +1）——都是现成机制的复用。
const LASER_TRAIT:= "激光炮"
# R722（店长口径）：一轮**随机选两列**，不是三列全打 —— 「只站一两列就安全」仍然不成立，
# 但也不再是每回合固定漏一次 HP。选列在**玩家回合开始**就定下来（`_laser_aim_mark`），
# 界面据此画提示线，玩家有整整一个回合可以挪人。
const LASER_SALVO_COLS:= 2
# ── R541：普罗诺亚之影（9242）与三种「构装体」（9243 炮击 / 9244 护盾 / 9245 迅捷）──
# 它本身是个普通单位（8/150/程 1/速 1，走通用 AI 推进 + 攻击）；特色全在**敌方回合开始时**：
#   * 统计玩家**上一个回合**打出的卡（`FieldState.self_turn_kinds`）：
#     盟友 + 工事 → 炮击；技能 + 场地 → 护盾；其余 → 迅捷。
#     **平手按这个顺序取前面的**（`>=`）—— 玩家能预测、也能主动把结果推向某一支。
#   * 场上还没有构装体（= 它是唯一的己方单位）→ **损失 10 点生命召唤**一个（`summon = true`）；
#     已有构装体 → 把它**原地变形成**对应形态，**保留已受的伤害**（三档最大生命都是 50）。
#   * 一张牌都没用 → 保持当前形态，不召唤也不变形。
# 判据口：`_pronoia_mode()` / `_pronoia_morph()` / `_pronoia_transform()`；
# 战力口：`_siege_construct_tick()`（炮击：每回合给一个友军 +1 攻）与
#        `FieldState.has_shield_construct()`（护盾：其他己方单位受伤减半）；
# 迅捷那一支**没有引擎代码** —— 卡面 `actions: 2` 走现成的 `FieldState.unit_actions()`。
const PRONOIA_TRAIT:= "普罗诺亚"
const CONSTRUCT_TRAIT:= "构装体"
const SIEGE_TRAIT:= "炮击"
const SHIELD_TRAIT:= "护盾"
const SWIFT_TRAIT:= "迅捷"
const PRONOIA_CARD_ID:= 9242
const SIEGE_CONSTRUCT_ID:= 9243
const SHIELD_CONSTRUCT_ID:= 9244
const SWIFT_CONSTRUCT_ID:= 9245
const PRONOIA_MORPH_COST:= 10       # 召唤一次的自身生命代价（卡面写 10 点）
# 「填充」（9146，0 费普通技能）：将手牌里一张卡变成聚能炮击。两段式入口 `cast_reload`。
const RELOAD_ID:= 9146
# ── R290：机械之心两张伤害技能（集中突破 9162 / 冲击炮 9163）──
# 「集中突破」（9162，2 费**普通**技能）：造成 BREAKTHROUGH_DMG 点伤害，
#   场上**己方**单位每有 1 层改造，伤害 +BREAKTHROUGH_PER_STACK。
#   层数只读**场上**（`Placement.upgrade_stacks`），手牌 / 牌库里的层数不算 ——
#   卡面写的是「场上的己方单位」，与侦察塔 / 堡垒那种「随身层数」口径不同。
const BREAKTHROUGH_ID:= 9162
const BREAKTHROUGH_DMG:= 10
const BREAKTHROUGH_PER_STACK:= 4
# 「冲击炮」（9163，2 费**稀有**技能）：造成 IMPACT_CANNON_DMG 点伤害，
#   并把目标击退 IMPACT_CANNON_STEPS 格（走唯一口 `_knockback`：位移免疫 / 被挡住 /
#   朝目标所属方后排，全部自动生效；先伤害再击退，被打死就不击退）。
const IMPACT_CANNON_ID:= 9163
const IMPACT_CANNON_DMG:= 10        # R369：8 → 10（用户口径）
const IMPACT_CANNON_STEPS:= 1       # R369：2 → 1 格（用户口径）
# 「击退」（9004，R721）：击退 2 格；若因阻挡未移动满 2 格，补 8 点撞击伤害。
const KNOCKBACK_CARD_ID:= 9004
const KNOCKBACK_CARD_STEPS:= 2
const KNOCKBACK_COLLISION_DMG:= 8


# ── R473 武术大师（第一、二层事件）：三张事件专属技能卡 ──
# 三张都是 2 费、rarity 5 + traits「事件」，不会出现在奖励池里，只能从这个事件拿到。
const BRAWL_ID:= 9215                 # 乱打：随机 2 个敌人各 10 伤
const BRAWL_DMG:= 10
const BRAWL_TARGETS:= 2
const FLYING_KICK_ID:= 9216           # 飞踢：22 伤 + 击杀时溢出不丢弃（践踏）
const FLYING_KICK_DMG:= 22
const RUSH_PUNCH_ID:= 9217            # 冲拳：16 伤 + 击退 1 格 + 其余各 8 伤
const RUSH_PUNCH_DMG:= 16
const RUSH_PUNCH_SPLASH:= 8
const RUSH_PUNCH_STEPS:= 1
# ── R291：机械之心两张技能（辅助刃 9164 / 复制术 9165）──
# 「辅助刃」（9164，0 费**普通**技能，目标 = 己方盟友）：
#   * 一次改造 = **+BLADE_ATK 力量**，走 `_field_upgrade_grant()` 唯一口 —— 于是层数
#     （堡垒 / 侦察塔 / 谟涅摩叙涅）、卡面改造奖励（素体 +1 血 / 战斗骨骼 +2 力 +2 血）、
#     「每次被改造」那一整族（榴弹击手 / 机器鸟 / 无限装甲 / 废弃机器人）全部照常反应；
#   * 同时挂「死亡」字段 + `Placement.blade_gift` 标记 → 被破坏时**把一张辅助刃加入手卡**
#     （`_deathrattle` 开头按**标记**分派；判据不认「死亡」字段，见 Placement 的注释）；
#   * 字段是「场上这段」的：离场由 `_card_leaving_field()` 摘掉，回手后仍是原样。
#   ⚠️ 0 费 + 死亡回收一张自己 → 会循环（给 A 打一张、A 死了拿回一张），这是卡面本就
#      写着的口径；强度靠「必须死一个单位」来换，不做上限拦截。
const BLADE_GIFT_ID:= 9164
const BLADE_ATK:= 2
# 「复制术」（9165，5 费**史诗**技能，目标 = 己方盟友或工事）：
#   把这张卡**此刻的样子**复制 DUPLICATE_COUNT 份加进手卡：
#     * **保留 buff** —— 力量把 `Placement.upgrade_atk` 烤进副本 `power`；生命直接取
#       `card.health`（改造加的血早就在里面）、攻程 / 移速同理（`_upgrade_unit` 烤在副本上）；
#     * `upgrade_stacks` **置 0** —— 数值已经全烤进副本，再随身带层数会被
#       `FieldState.place()` 按层数折一次（堡垒 +3 血/层、榴弹击手 +1 程/层）→ 双计；
#     * 每份都挂「次元」字段 → 上场后离场即消失（`_destroy` 认字段），不会变成永久卡；
#     * 本回合在手牌里 0 费：`state.turn_free[copy]`（`cost_of` 的唯一判据，回合结束清空
#       → 没打出去的下回合恢复原价）。
const DUPLICATE_ID:= 9165
const DUPLICATE_COUNT:= 2
# ── R91：充电装置 8041 + 字段系统（CardData.affixes）──
# 充电装置（1 费工事 1/1/1，机械之心普通）：**接通**的**我方**盟友和工事，
#   在自己回合结束时回 CHARGE_HEAL(2) 点生命。
# 「接通」= **闪电链 `_connected_components()` 的四方向相邻连通关系**，
# 但**只算我方单位**（闪电链不分敌我，这里按用户口径收窄）。
# 唯一口 `_charge_tick(side)`，挂在 `end_turn()` 的 `_regen_tick` 旁边（同属回血收尾）。
const CHARGE_STATION_ID:= 8041
const CHARGE_TRAIT:= "接通"
const CHARGE_HEAL:= 2
# ── R92：接通家族第 2、3 张（护盾生成器 8042 / 模仿者 8043）──
# 「接通」判定仍是同一套 `_connected_components()`，但不再各写一份扫描：
# 统一走助手 **`_component_of_cell(cell)`**（在 `_charge_tick` 下面），
# 三张接通类卡共用一条连通判定。
const SHIELD_GEN_ID:= 8042      # 护盾生成器：接通的我方单位受伤 → 改由它承受
const MIMIC_ID:= 8043           # 模仿者：接通的盟友获得改造 → 它获得相同改造
# ── R95：机械之心 8044 / 8045 ──
# 「加厚装甲」（8044，1 费**普通**技能）：使**场上的一个己方盟友**获得改造：生命 +4。
#   口径（已与用户确认）：**算一层改造** → 会照常触发侦察塔（每层 +1 攻）/ 堡垒（每层 +3 血）/
#   无限装甲（每回合供一张 0 费改造牌）/ 模仿者（传导），与「升级」8027 完全同口径。
#   加成记在 Placement 上（`upgrade_hp`），离场由 `_card_leaving_field` 还原 —— 别烤进 CardData。
#   ⚠️ 与「升级」不同：**只吃盟友**（用户原话「一个我方盟友」），工事不能选。
const ARMOR_PLATE_ID:= 8044
const ARMOR_PLATE_HP:= 4
## R275：加厚装甲额外给「受到伤害 -1（每次至少仍受 1 点）」——
## 记在 `Placement.dmg_reduce`（本场累计、只算场上，离场随单位消失），
## 与「改造层数」是两条独立的账（层数随身、减伤只在场上）。
const ARMOR_PLATE_REDUCE:= 1
# 「自主升级」（8045，2 费效果卡）：**回合开始时**随机使**抽牌堆**里一张盟友或工事
#   获得改造：+2 攻 / +1 血。
#   * 候选只从 `state.deck`（抽牌堆）挑 —— 与「过载」8030 / 「能量屏障」8033 同口径。
#   * 改造**烤进那张卡**（`from_dict` 复制 + 原位替换）→ 本场战斗永久，且不污染卡库
#     （下一场 `RunState.build_deck()` 重新取卡库实例 = 原卡）。
#   * 效果区有多张时**不叠加**（符合效果区一贯惯例）：每回合只改造 1 张。
const AUTO_UPGRADE_ID:= 8045
const AUTO_UPGRADE_TRAIT:= "自主改造"
const AUTO_UPGRADE_ATK:= 1
const AUTO_UPGRADE_HP:= 3
# ── R96：机械之心 8046 / 8047 / 8048 ──
# 「零件回收者」（8046，3 费**史诗**盟友 1/14/1/1，R208 由普通升史诗）：与这张卡**接通**的己方
#   **素体以外**的盟友或工事被**破坏**时，这张卡攻击力 += 被销毁卡的力量，并往手牌加一张「素体」。
#   * R221：被销毁的卡是「素体」（8025，PROTO_ID）→ **不触发**（防「拆素体 → 回收 + 补一张素体」
#     的永动刷攻循环）；判据用 card.id 比对 PROTO_ID（卡库仅 8025 带 trait「素体」）。
#   * 触发口唯一 = `_destroy`（全游戏唯一破坏口），在 erase 之前先抓同连通块里的回收者。
#   * 「接通」= `_component_of_cell`（四方向相邻，隔敌也算连通），但此处只认 SIDE_SELF 回收者
#     + 受害者必须是己方盟友/工事（卡面明写「己方」）。
#   * 攻力加成记 `upgrade_atk`（离场还原），不加 `atk_buff`（那个有 GROW_CAP 封顶）。
#   * 加素体 = 独立副本 append 到手牌，与机械核心 6025 同口径（手牌满就停）。
const RECYCLER_ID:= 8046
# 「嵌合暴君」（8047，4 费**史诗**盟友 3/20/1/1，**嘲讽**）：**使用时**（play_from_hand 入场钩子）
#   破坏所有与这张卡**接通的己方**卡，并将那些卡的力量与生命加到自己身上（永久，离场还原）。
#   * 范围按用户口径**只己方**（不含敌方、不含自己）；用 `_component_of_cell` 取连通块过滤。
#   * 吸收的攻/血落 `upgrade_atk`/`upgrade_hp` + 抬 `card.health`/`p.health`（与 `_upgrade_unit` 同口径），
#     故意**不**走 `_upgrade_unit` / 不调 `_mimic_relay` → 不会触发侦察塔层数 / 模仿者传导（这是专属吸收）。
#   * 吸收的「生命」取被吞卡**场上副本的最大生命**（`u.card.health`，含其受到的场上加成）。
const CHIMERA_ID:= 8047
## R326（用户口径）：入场效果**追加** —— 每破坏一个回复 1 点费用。
## ⚠️ 这条**不写入卡面文本**（8047 的 `effect_text` 保持原样），属于隐藏的入场收益。
## 回费口径同「拆解」8049：直接 `state.energy +=`，不污染 `self_energy_spent`，允许当回合超额。
const CHIMERA_REFUND_PER_KILL:= 1
# 「生产订单」（8048，1 费**普通**技能）：将两张「素体」加入**抽牌堆**，各获得改造 +1 攻 +4 血
#   （永久、烤进副本，不污染卡库；与「过载」8030 / 「自主升级」8045 同口径）。
const PROD_ORDER_ID:= 8048
const PROD_ORDER_ATK:= 1
const PROD_ORDER_HP:= 4
# ── R97：机械之心 8049「拆解」──
# 1 费**稀有**技能：指定自己一个己方盟友或工事，**破坏**它，回复 3 点费用，往手牌加一张
# 「素体」；若目标**被改造**（upgrade_stacks>0 或 upgrade_atk!=0 或 upgrade_hp!=0，
# 覆盖「升级」技能 / 「改造工厂」场地 / 「自我修复」三种来源），额外获得一张「升级」8027。
# * 破坏走唯一破坏口 `_destroy` → 自然联动「零件回收者」8046（体系一致）。
# * 回费用 `state.energy += 3`（与「契约签订者」/「奥秘精通」同口径：不污染
#   `self_energy_spent`，且允许当回合超额 —— 回合开始重置为 5）。
# * 「额外获得升级」= 往手牌 append 一张「升级」8027 的独立副本。
# * 拖拽到「被改造」的合法目标上时，界面金色高亮 + 「额外获得升级」文字提示（见 battle_scene）。
const DEMOLISH_ID:= 8049
const DEMOLISH_REFUND:= 3
const DEMOLISH_UPGRADE_BONUS:= 8027   # 「额外获得升级」给的卡
## ── 字段名常量（R91）—— 引擎一律读 `CardData.affixes`，不再按卡名 / 数字硬编码 ──
const AFFIX_SWIFT:= "疾行"          # 一回合行动两次（判据 actions>=2 / acts_left>1）
const AFFIX_TAUNT:= "嘲讽"          # 敌方只能攻击这张卡
const AFFIX_DEATH:= "死亡"          # 被破坏时生效（只做标记，内容看卡面）
const AFFIX_PHANTOM:= "幻影"        # 手牌里给它加一张自身的短暂复制（回合结束消失）
## 「次元」（R93）：使用后 / 离场后消失，不进弃牌区。
## 与「幻影」区分见 `CardData.AFFIX_DEFS` 注释：幻影说的是**手牌里回合结束**消失那种。
const AFFIX_DIMENSION:= "次元"
## 「超负荷」（R98，旧式机兵 8050）：生命降到 0 以下不会立即死亡，以负数血量继续存活；
## 伤害不会溢出（不触发后排「溢出伤害」漏给玩家 HP）；己方回合结束时若仍为负则死亡。
const AFFIX_OVERLOAD:= "超负荷"
# ── R99：机械之心 8051 / 8052 / 8053 ──
# 「重组」（8051，1 费**史诗**技能）：指定一个己方盟友或工事，使其**回复至满生命**
#   （= 当前场上最大生命，即 card.health + upgrade_hp）。
#   * 自动出牌只在有**受伤**的己方盟友/工事时出（否则不浪费这张史诗牌）。
# 「城墙」（8052，2 费**普通**工事 0/10/0）：带「超负荷」字段 —— 纯数据卡，
#   走全局超负荷机制（_destroy_dead 跳过 / _overload_tick 在己方回合结束杀负血单位），引擎无需特判。
# 「超越极限」（8053，0 费**稀有**技能，次元）：指定一个己方盟友或工事，
#   **挂上「超负荷」字段 + 算一层改造** —— 与「升级」8027 同口径：侦察塔/堡垒读 upgrade_stacks
#   自动反应，无限装甲走 _feed_upgrade_card，接通的模仿者走 _mimic_relay(AFFIX_OVERLOAD)。
const REORG_ID:= 8051
const WALL_ID:= 8052
const TRANSCEND_ID:= 8053
const REBOOT_ID:= 8054
const STEEL_GUARD_ID:= 8055
const RESCUE_ID:= 8056
const GRENADIER_ID:= 8057
const HEAVY_TANK_ID:= 8058
const MECH_BIRD_ID:= 8059
const DAEDALUS_ID:= 8060
# ── R269：机械之心 8068 轻量化 / 8069 共享护盾 ──
# 「轻量化」（8068，2 费**普通**技能，手牌目标）：改造**手牌里一个盟友** → 费用 -1、移动速度 +1。
#   与「系统升级」8039 同一套纪律（烤进副本、本场战斗永久、不污染卡库），只是一减一加；
#   费用**下限 0**（0 费盟友不会被减成负费）。只吃盟友：工事移速恒为 0，加了没意义。
const HAND_LIGHTEN_ID:= 8068
const HAND_LIGHTEN_COST_DELTA:= -1
const HAND_LIGHTEN_SPEED_ADD:= 1
# 「共享护盾」（8069，0 费**稀有**技能，场上盟友目标）：给一个己方盟友挂字段「共享护盾」
#   + 算一层改造 → 之后**我方 HP 要掉血时改由它承受**。
#   判据唯一口 = `absorbs_for_hp()`（森林守护 / 大树守卫 / 铁栅栏 / 本字段共用一条通道），
#   于是引擎结算与战场绿环自动同源，battle_scene 一行都不用改。
const SHARED_SHIELD_ID:= 8069
const AFFIX_SWAP:= "交换"
## 「共享护盾」（R269，8069 赋予）：替我方的 HP 承受伤害。
## ⚠️ 与「护盾」（能量屏障的一次性免伤）**不是一回事**：那个免的是**这张卡自己**受的第一次伤害，
##   这个是**玩家 HP** 要掉血时改由这张卡挨打（每次都能顶，顶到死）。
const AFFIX_SHARED_SHIELD:= "共享护盾"
# ── R271：机械之心「聚能」体系（6 张新卡 + 代达罗斯 8060 重做）──
# 这一批共用三条骨架，先讲清楚，下面各卡只写差异：
#   ① **聚能计数** `state.self_cannon_plays` = 本次对战中我方**使用过**几张「聚能炮击」9145。
#      记账口唯一 = `_note_card_played()`（所有出牌路径的统一收尾），不另开计数器；
#   ② **手卡内减费** `state.hand_cost_delta` = 只在卡**此刻还在手牌里**时生效
#      （判据 `hand.has(card)`，与 `hand_free` 同一条路）→ 打出 / 弃掉自动恢复原价，
#      不必在那 15 处离手口逐个清标记；
#   ③ **随机变化标记** `CardData.random_born` = `_transform_hand_card()` 复制出来的卡
#      （= 卡面说的「以随机变化的方式加入手卡」），由 `_apply_random_born()` 一处结算。
# 「创意」8070（2 费**史诗效果**）：回合开始时，选一张手卡变成一张随机
#   「**被改造时有额外效果**」的卡，并获得改造：生命 +2。
#   随机池判据与 `_on_unit_upgraded()` 同源 = `upgrade_atk_bonus` / `upgrade_hp_bonus` > 0，
#   或带「改造攻程 / 改造移速 / 改造抽牌」trait。层数照样 +1（侦察塔 / 堡垒会响应）。
const CREATION_ID:= 8070
const CREATION_HP:= 2
# 「报废」8071（R410 升**史诗**技能）：把手牌里**其他所有卡**变成「聚能炮击」，
#   这些卡**本回合**费用为 0（`turn_card_discount`，回合结束随表清空）。
const SCRAP_ID:= 8071
# 「谟涅摩叙涅」8072（4 费**史诗盟友** 5/16/1/1）：在场时所有敌人力量 -X（X = 本卡改造层数）；
#   若以随机变化方式加入手卡 → 手卡内费用 -2。
#   ⚠️ 光环走 `Placement.mnemo_down`（同 dark_lord_atk 范式），由 `_refresh_mnemosyne()` 重算。
const MNEMOSYNE_ID:= 8072
const MNEMOSYNE_RAND_DISCOUNT:= 2
# 「聚能机兵」8073（2 费**普通盟友** 1/8/1/1）：入场时，本次对战每用过一张聚能炮击 → 力量 +1。
const CANNON_MECH_ID:= 8073
const CANNON_MECH_ATK_PER:= 1
# 「量产型代达罗斯」8074（3 费**普通盟友** 3/12/1/1）：入场时选一张手卡变成聚能炮击；
#   若本卡以随机变化方式加入手卡 → +2 攻 +2 血。
const MASS_DAEDALUS_ID:= 8074
const MASS_DAEDALUS_BORN_ATK:= 2
const MASS_DAEDALUS_BORN_HP:= 2
# 「量产型谟涅摩叙涅」8075（2 费**普通工事** 0/10）：
#   **每回合一次**：你使用「聚能炮击」时，该炮击伤害 +MASS_MNEMOSYNE_DMG，
#   且它因自身效果抽到的那张卡费用 -1（实例级减费 `state.card_discount`，本场有效）。
#   ⚠️ R341 改版（用户口径）：原先只有减费、没有「每回合一次」。现在**伤害加成与减费
#   共用同一个额度** —— 只有拿到 +7 的那一发炮击才给抽到的卡减费。
#   额度记 **`Placement.mass_mnemo_turn`**（比对 `turn_total`，与无限装甲 8038 同范式）——
#   **每座工事各一份**：场上两座 = 一回合两次；工事被打掉 / 回手额度随之消失。
const MASS_MNEMOSYNE_ID:= 8075
const MASS_MNEMOSYNE_DMG:= 7
const MASS_MNEMOSYNE_DISCOUNT:= 1
# 「改装者」8076（R282，3 费**普通**盟友 4/10/1/1，机械之心；R523 本体 9→10 血、只改手牌）：
#   入场时己方**所有盟友**（场上 + 手牌）各获得一次「改造」：生命 +4（不含工事；含它自己）。
const MODDER_ID:= 8076
const MODDER_HP:= 4
# 「失控要塞」9161（R288 实装 / R404 改触发口径，2 费**史诗工事** 0 攻 / 1 血 / 无法移动，机械之心）：
#   入场时，本次对战中你**每变化过一张牌** → **随机释放一张机械之心技能卡**。
#   ⚠️ R404（用户口径）：触发计数从「用过几张聚能炮击」换成「**变化过几张牌**」——
#      计数走 `state.self_card_changes`（唯一记账口 `_note_card_changed()`），
#      「变化」的语义与发明专家 9143「每变化一张卡」完全同源。
#   三条口径，全部落在 `_fort_play()` 这一处：
#     ① 卡是**凭空生成**的（不在手牌 / 牌库 / 弃牌区）→ 复制一份临时插进手牌末尾，再走
#        原有的施放入口。这样「选手牌 / 卡组 / 弃牌区」这些需要**真实位置**的技能
#        （系统升级 8039 / 回收 8064 / 轻量化 8068 / 填充 9146 / 返修 9127 / 双向传送 8061）
#        都能按原有流程结算，不必另写一套「虚空施放」的第二实现；
#     ② **不消耗费用**：卡面写的是「释放」—— 玩家并没有为这张凭空出现的卡付钱
#        （`use_spell(..., free_cast = true)` / `cast_*(..., free_cast = true)`）；
#     ③ 目标与落点**随机且合法**：先枚举合法目标、再让 `rng` 抽一个（回放可复现）；
#        抽到的技能此刻没有合法目标就换一张，最多把池子试一圈（`_fort_cast_one`）。
const OUT_OF_CONTROL_FORT_ID:= 9161
const OUT_OF_CONTROL_MAX_CASTS:= 20
# ── R298：集束炮台 9166 / 合体 9167（机械之心）──
# 「集束炮台」（9166，2 费**普通**盟友 1/6/1/1，机械之心）：两条效果各有一个唯一口 ——
#   ① **入场** → `_cluster_turret_enter()`：往抽牌库塞 CLUSTER_TURRET_CANNON_COUNT 张
#      「聚能炮击」9145（与生产订单 8048 同口径：`from_dict` 复制，绝不塞卡库共享实例）；
#   ② **每次获得改造时** → 挂 `_on_unit_upgraded()`（所有改造入口的统一后置口，与机器鸟
#      「改造抽牌」/ 榴弹击手「改造攻程」同一族）→ `_cluster_turret_reload()`：从卡组里
#      捞一张聚能炮击**加入手卡**（手牌满则留在卡组，不销毁玩家的牌）。
#   ⚠️ 只对**场上**的集束炮台生效 —— `_on_unit_upgraded()` 仅在场上 Placement 上被调，
#      手牌 / 牌库里的改造（系统升级 8039 / 集体改造 8031）走不到这里（它得在场才装填）。
#   ⚠️ 「改造」本身不给它数值：卡面没写 +攻/血 → **不填** `upgrade_*_bonus`
#      （填了会被 `_upgrade_atk_gain` 当成「被改造时 +N」白送）。
const CLUSTER_TURRET_ID:= 9166
const CLUSTER_TURRET_CANNON_COUNT:= 2
const CLUSTER_TURRET_TRAIT:= "集束"   # 只做标记（与「废铁」/「拾荒」同套路），判据只认它
# 「聚能塔」9300（R957i，机械之心 2 费**稀有工事** 0 攻 / 2 血 / 程 2 / 速 0）：
#   ① 入场：往抽牌库洗入 1 张「聚能炮击」9145（与集束炮台 9166 同一口 `_deck_add_random`）；
#   ② 攻击：**作为代替** —— 不按自身 0 攻打，而是把抽牌库里的一张炮击**对这次的目标**打出去。
#   * 「作为代替」是**整次接管**（不是普攻 + 追加一发）：所以 `attack()` 里是特判后 `return`，
#     不走 `atk_power` / 背击 / 践踏 / 溢出那条普攻链 —— 塔自身的力量与这些词条一概不参与；
#   * 那一发炮击走 `use_spell(..., free_cast=true)` —— 与手牌打出**完全同一条**结算与收尾口，
#     所以「你使用聚能炮击时」的协同一律生效（谟涅摩叙涅 8075 的 +7 与抽牌减费、代达罗斯
#     8060 的生命、聚能机兵 8073…），`self_cannon_plays` 也照记（代达罗斯 / 失控要塞要用）；
#   * 抽牌库里没有炮击 → 这一下**打空**（0 伤），但**照样横置**：卡面写的是「作为代替」，
#     代替物不在就不成立，可它已经宣布攻击了 —— 与「打不到人」不同，这是打出去了没东西；
#   * ⚠️ 炮击先从牌库取出、临时进手牌再走 `use_spell`，万一被（夜行的）出牌上限挡下，
#     必须**原样插回牌库原位**：这张牌不是玩家的手牌，不许因为一次失败的攻击蒸发。
const CANNON_TOWER_ID:= 9300
const CANNON_TOWER_DECK_ADD:= 1   # 入场洗入抽牌库的「聚能炮击」张数
# 「合体」（9167，1 费**史诗**技能，机械之心，目标 = 己方盟友或工事）：
#   两段式，全靠 `cast_merge()` 这一口：
#    ① 先在**场上**指定一张己方盟友或工事（`target_mode = "unit"`，拖拽 / 点选同一条路）；
#    ② 再弹「从卡组选一张素体」面板（`merge_pending`，UI kind = "merge"）；
#    ③ 选中那张素体 → 它**消失**（进消耗区 `void_count` / `void_cards`，不进弃牌区 ——
#       与专注 9122 / 负重减轻 8066 同口径），**然后**才扣费并打出去；
#    ④ 目标获得一次改造：**力 + 那张素体的 power、血 + 那张素体的 health** ——
#       走 `_field_upgrade_grant()`（场上改造唯一口）→ 层数 +1、受体自己的改造奖励
#       （战斗骨骼 +2+2 / 素体 +1 血）照算，模仿者传导 / 侦察塔 / 堡垒全部联动。
#   ⚠️ **付费点故意挪到第 ③ 步之后**：面板打开期间合体仍在手牌、费用未扣 → 取消 = 什么都没
#      发生（与回收 / 填充「取消不扣费」同口径）；否则玩家先在场上点了目标、又在面板里放弃，
#      会白丢 1 费 + 一张史诗牌。
#   ⚠️ 数值取**卡组里那张副本**（可能被生产订单 8048 / 自主升级改过），不取卡库原型。
const MERGE_ID:= 9167
# ── R300：激发 8077（机械之心 2 费**史诗效果卡**）──
# 卡面：「每次你的一张卡被改造时，对随机 2 个敌人造成 3 点伤害。可叠加。」
# R362（用户口径）：**原先打全体，改成打随机两个** —— 场上只剩一只时就有多少打多少。
# 三条口径（用户原话）：
#   ① **无论在哪** —— 手牌 / 牌库 / 场上的己方卡被改造都算（触发点因此要覆盖
#      系统升级 8039（手牌）、自主升级 8045（牌库）、升级 8027（场上）三类入口）；
#   ② **无论一次性改造多少张都算一次** —— 「集体改造 8031」「批量传输 8040」
#      「改装者 8076」这种一次改一整批的，只触发**一次**；
#   ③ **可叠加** —— 效果区每有一张激发，每次触发就各打一轮（2 张 = 每轮 3 点、打 2 轮）。
# ⚠️ 触发口绝不能挂进 `_field_upgrade_grant()` / `_on_unit_upgraded()` 那种**逐张**口，
#    否则批量改造 10 张会打 10 次。必须在**动作级**函数末尾各调一次 `_inspire_tick()`。
# ⚠️ 「改造」= 走 `_upgrade_atk_gain` / `_upgrade_hp_gain` 的**数值改造**（与 `_is_upgraded()`
#    同口径）。只加字段 / 加 trait 的（能量屏障 8033 加「护盾」、过载 8030 加双动）**不算**。
const INSPIRE_ID:= 8077
const INSPIRE_DMG:= 3
## R362：每次触发命中**随机几个**敌人（每轮各自抽，两轮可以打不同两只）。
## ⚠️ 选人走 `rng`（不是当前毫秒）：回放 / 同种子必须复现同一组目标。
const INSPIRE_TARGETS:= 2
# 「涂装机器人」8080（R404，2 费**稀有盟友** 2/9/1/1，机械之心）：
#   入场时，选场上**其他**一个友方单位 → 把它变成一张随机「机械之心」单位
#   （池 = 本职业奖励卡池里的盟友 + 工事，`rarity <= 2`，见 `_paint_pool()`）——
#   玩家据「随机」与「机械之心」两个词都能预期到它是随机池、且不会变出别职业的卡。
#   四条口径：
#     ① **要选人** → `paint_pending` + `paint_src`（自己那格，用来排除「其他」）；
#        UI 高亮可点的己方单位，点一格走 `paint_pick()`、右键 `paint_cancel()`；
#        场上没有别的己方单位 → 直接落空，**不挂 pending**（免得玩家被一个没得点的状态卡住）；
#     ② 「变成」**不是**「被破坏」→ 旧单位直接从棋盘摘掉（`state.board.erase`），
#        死亡 / 击杀记功 / 零件回收者 / 思想钢印一律不触发；
#     ③ 「变成」**也不是**「入场」→ 新单位**不跑**入场效果。否则随机到失控要塞会再开一串技能、
#        随机到量产型代达罗斯会开手牌面板，嵌套 pending 一路打不完；
#     ④ 新单位以 `summon = true` 落地（本回合 1 次行动），并照常吃道具的常驻力量加成
#        （`_relic_on_enter_buffs()`，与手牌打出同一个口）。
const PAINT_BOT_ID:= 8080
# 「代达罗斯」8060（R271 重做；R330 调为 4 费**史诗盟友** 5/16/1/1，嘲讽）：
#   入场时本次对战每用过一张聚能炮击 → 生命 +3；本回合手卡里的聚能炮击费用为 0。
const DAEDALUS_HP_PER_CANNON:= 3

# ── R331：机械之心两张稀有效果卡（隐藏能源 8078 / 惊喜运单 8079）──
# 「隐藏能源」8078（3 费**稀有效果**）：**友方单位入场时**，获得一次改造，
#   并获得「死亡」—— 它被破坏时，对**距离 1** 的随机一个敌人造成 HIDDEN_ENERGY_DMG 点伤害。
#   * 「距离」用**曼哈顿**（与 `attack_distance` / 侦察塔光环同一口径），1 = 上下左右相邻；
#   * 友方 = 出牌那一方（敌方效果区里的本卡只给敌方单位挂，敌我对称）；
#   * 效果区**多张不叠加**：同一单位只挂一次（与送葬 / 巨炮「可叠加才叠加」同口径）；
#   * 判据只认 `Placement.hidden_energy`（「死亡」是通用字段，认字段会串戏）。
const HIDDEN_ENERGY_ID:= 8078
const HIDDEN_ENERGY_DMG:= 8
const HIDDEN_ENERGY_RANGE:= 1
# 「惊喜运单」8079（2 费**稀有效果**）：**回合开始时**，选卡组一张卡 →
#   把它变成一张随机卡（本职业奖励池，`_random_reward_card()` 与随心组装 9144 同池）
#   并加入手卡。效果区几张就结算几次（与创意 / 新生同口径）；敌方不做选牌决策 → 落空。
const SURPRISE_ID:= 8079

# ── R332 → R845：暗影刺客稀有**效果卡**「本能」9176 ──
# R845（用户口径）：从「2 费稀有技能 · 随机打出抽牌库里 3 张 ≤1 费技能卡」整条改成
# 「2 费稀有效果卡：接下来一次你受到的大于 1 的伤害变为 1，之后抽 2 张牌」。
#   * 挂在 `_damage_player()` 的 SIDE_SELF 分支（`_instinct_absorb`）：
#     位置在 `_hp_damage_taken()` **之后**（减伤链走完再看真正要掉的血）、不锈钢盆**之前**
#     —— 先压到 1，再让盆按 1 去接；
#   * **只挡「大于 1」**：最终伤害 ≤1 时不动、也不消耗这张卡（不能拿 1 点小伤骗掉它）；
#   * 一次性：触发后把这张卡从效果区摘掉、进弃牌区，再抽 INSTINCT_DRAW 张；
#   * 「多张各挡一次」：一次性消耗后下一张继续生效 → 所以**允许叠加**
#     （与致命 9226 的「只认有没有」相反：那张是常驻增幅，这张是消耗品）；
#   * 敌方侧不挂（`_damage_player` 的敌方分支没有减伤链，且这张卡只进玩家池）。
const INSTINCT_ID:= 9176
const INSTINCT_CAP:= 1        # 受击上限：>1 的伤害压到几点
const INSTINCT_DRAW:= 2       # 挡下之后抽几张
# ── R393：击杀成长（暗影刺客 / 森林精魄新卡）──
# 猎杀 9205：3 费史诗技能 · 次元；基础伤害写在卡面 `value`（R427：22），每击杀 +4 本局永久。
# 赏金猎人 9204 / 秃鹰 9206 的「每场首次击杀」数值走卡面字段
# `first_kill_power / first_kill_health`，引擎按字段判，不为卡名写死分支。
const SLAY_ID:= 9205     # 猎杀：3 费史诗技能 · 次元；击杀后伤害本局永久 +4

# ---- R503（2026-11-06）标记（9224）+ 五张围绕它的卡 ----
# 用户口径（R562 定稿）：「标记：0 费场地。处于此位置的敌人受到伤害 **固定 +1**，
#   **不再按回合成长**」——R503 原设计那档「每回合 +1」已整条删除，**所有**标记来源
#   （手牌 / 死亡预告 / 恐惧投射 / 致命自动标 / 死亡预告与恐惧投射的自动落标）一视同仁。
# 落地：存在性 / 数值的唯一口都在 FieldState（`mark_cell()` / `mark_bonus`），
#   写入只走 `_place_mark()`，加伤挂在 `_unit_damage_taken()` 与只读镜像 `preview_hit_damage()`。
const MARK_ID:= 9224
const MARK_BASE_BONUS:= 1     # 标记唯一的一档：此格上的敌人受到伤害 +1（不再成长）
const DEATH_OMEN_ID:= 9225    # 死亡预告：1 费稀有技能 · 先 6 伤再标记目标所在格
const DEATH_OMEN_DMG:= 6
const FATAL_ID:= 9226         # 致命：3 费**史诗效果** · 被标记的敌人受到额外 50% 伤害
const FATAL_TRAIT:= "致命"
const FATAL_NUM:= 3           # 额外 50% = ×3/2（向上取整，见 _unit_damage_taken 的 ①f）
const FATAL_DEN:= 2
const DEATH_DESCENT_ID:= 9227     # 死神降临：2 费稀有技能
const DEATH_DESCENT_DMG:= 14
const DEATH_DESCENT_MARKED_DMG:= 20
const DEATH_DESCENT_DRAW:= 2
const FEAR_SHADOW_ID:= 9228       # 恐惧之影：3 费稀有盟友 3/14/程1/速1
const FEAR_PROJECTION_ID:= 9229   # 恐惧投射：2 费稀有技能 · 次元
const FEAR_PROJECTION_DEBUFF:= 11
const FEAR_PROJECTION_DMG:= 8

# ---- R504（2026-11-06）标记第二批：恐惧化身 / 噩兆 / 厄运的使者 / 灵魂收割者 ----
# 用户口径：「恐惧化身：对被标记的敌人造成伤害时，使其本回合力量 -1（可叠加。致命需要设置为不可叠加）」。
#   「可叠加」= 效果区有几张就 -几条 → 走 `_zone_count()`；
#   反例 = 致命 9226：**只认有没有**，两张也只 ×1.5（`_zone_has()`，重复打出不入区）。
const FEAR_INCARNATE_ID:= 9230
const FEAR_INCARNATE_TRAIT:= "恐惧化身"
const FEAR_INCARNATE_DEBUFF:= 1   # 每命中一次 -1 × 效果区张数
const OMEN_ID:= 9231
const OMEN_TRAIT:= "噩兆"
const OMEN_DMG:= 4                # 每个**我方**回合结束，标记格上的敌人吃 4 点（每张各一份）
const DOOM_HERALD_ID:= 9232       # 厄运的使者：3 费稀有盟友 2/15/程1/速1
const DOOM_HERALD_HEAL:= 3        # 攻击**被标记的**敌人 → 自己回复 3
const SOUL_REAPER_ID:= 9233       # 灵魂收割者：8 费史诗盟友 6/20/程1/速1
const SOUL_REAPER_DISCOUNT:= 1    # 每次打中被标记的敌人 → 此卡费用永久 -1
# R845（用户口径）：击杀单位的效果从「这张卡回满生命」整条换成
# 「**回复 2 点费用 + 抽 2 张牌**」—— 回满生命那条已删除，别再加回来。
const SOUL_REAPER_ENERGY:= 2      # 击杀 → 回复几点费用
const SOUL_REAPER_DRAW:= 2        # 击杀 → 抽几张牌（玩家侧收益，敌方 AI 只拿费用）

# ---- R505（2026-11-06）恐惧收割 9234（暗影刺客 · 2 费稀有技能）----
# 用户口径：「造成 15 点伤害。在一个回合内对被标记的目标造成 3 次伤害后（恐惧收割除外），
#   此卡一张从抽牌库或弃牌区加入手卡，费用 -1（离开手卡重置）。」
# 三个判据：
#   ① **同一回合内累计**：计数存 `state.harvest_hits`，每个**我方**回合开始清零；
#   ② **本卡除外**：它自己那一下由 `_harvest_off` 拦掉（见成员变量注释）；
#   ③ **只在这一回合的第 3 次给一张**：判据是 `==`（不是 `>=`），第 4、5 次不再重复发。
# 入手减费复用 `state.hand_cost_delta` —— 与谟涅摩叙涅 8072 同一条路：
#   `cost_of()` 里验 `hand.has(card)`，所以**打出 / 弃掉即恢复原价**，不必在十处离手口挂钩。
const FEAR_HARVEST_ID:= 9234
const FEAR_HARVEST_DMG:= 15
const FEAR_HARVEST_NEED:= 3
const FEAR_HARVEST_HAND_DISCOUNT:= 1
const UPGRADE_RANGE_TRAIT:= "改造攻程"
## R275：重甲战车 8058 移除本 trait（改为「每层改造受到的伤害 -1」）——
## 当前**没有任何卡**带「改造移速」，分支保留给未来的卡用。
const UPGRADE_SPEED_TRAIT:= "改造移速"
const UPGRADE_DRAW_TRAIT:= "改造抽牌"
## 双向传送（8061 技能，R102）：0 费；指定战场上**两个单位**，交换它们的位置。
# 两段操作：UI 先点单位甲、再点单位乙 → engine.cast_swap_units()；
# 敌方 AI / 自动出牌走 use_spell 的自动兜底（见 _run_spell_effect）。
const SWAP_UNITS_ID:= 8061
# R967：卡面后半句「然后获得 1 点费用」—— 0 费卡，交换成功净 +1（店长口径）。
#   施放者是谁就加给谁（玩家 energy / 敌方 AI opp_energy），与智慧 / 自然之力同一写法。
const SWAP_UNITS_ENERGY:= 1
## 「能量屏障」8033 赋的护盾也登记成字段（R91）—— 否则这张牌被强化后
## 玩家在任何地方都看不到「它有护盾」。
const FIELD_BARRIER:= "护盾"


# ---- R217（2026-10-18）分裂之影 8067 ----
# 分裂之影（8067 工事，暗影刺客·**稀有**）：2 费 0/5/0。
#   **自己的回合开始时抽 1 张卡**；场上每多一座就多抽 1 张（多座叠加）。
# * 判据读**场上 Placement 的 trait**（与机关工坊 8015 / 荧光草 8010 同范式），
#   不读效果区 —— 这张是工事，离场就没有这个效果。
# * 抽牌走 `_draw_many`：手牌已满会照常发 hand_full、牌库/弃牌区都空也照常记日志。
# * 敌方侧对称保留（敌方正常拿不到这张卡）：只推进 `opp_hand_count`，不偷我方牌库。
const SHADOW_SPLIT_ID:= 8067
const SHADOW_SPLIT_TRAIT:= "分裂之影"

# ---- R794（2026-11-18）巧克力工厂 9271 ----
# 巧克力工厂（9271 工事，**事件卡** · 第二层事件「巧克力工厂」产出）：2 费 0/0/30，带「次元」。
#   **自己的回合开始时 +1 费用并抽 1 张**；场上多座叠加（每座各发一份）。
# * 判据读场上 Placement 的 trait（与分裂之影 8067 同范式）—— 工事离场就没效果。
# * 费用并入 `_begin_turn(SIDE_SELF)` 的 `state.energy`（与鸭翼 / 鸭语耳环同一发放口），
#   抽牌排在常规抽牌之后走 `_draw_many` 统一口。
# * 事件专属（rarity 5 + traits「事件」），敌方拿不到 → 不写对称侧。
const CHOCO_FACTORY_ID := 9271
const CHOCO_FACTORY_TRAIT := "巧克力工厂"



# 活体栅栏（8018 工事，R54）：2 费稀有；2/8/1。可攻击的【栅栏】类工事（带 FENCE_TRAIT，
#   可参与「叠栅栏」）。
# R319（用户口径）：效果与文案统一成「**入场时抽一张卡**」—— 挂点是 `play_from_hand`
#   里其它 `_xxx_enter(p)` 那一排，走 `_draw_many` 统一口。
const LIVING_FENCE_ID:= 8018
const LIVING_FENCE_DRAW:= 1   # 入场时抽几张

# ---- R55「回合结束 · 剩余费用」系列（2026-10-03）----
# 三张卡共用**一个结算入口** _end_turn_surplus()：自己回合结束、费用清零**之前**调用，
# 读该方**本回合没用完的剩余费用**（state.energy_of(side)），按各自的换算比例结算。
#   * 地狱猫 8019（0 费普通盟友 1/1）：剩余费用每 1 点 → 本卡 +1 力 +2 血；
#   * 鲜血堡垒 8020（0 费稀有工事 1/1/程1）：剩余费用每 1 点 → 本卡 +1 力 +3 血；
#   * 活力转移 9110（2 费史诗效果）：剩余费用每 2 点（向下取整）→ **下个回合开始时**
#     多给 1 点费用（记 state.self_next_energy / opp_next_energy，_begin_turn 发放后清零；
#     效果区多张本卡**不叠加**，只算一层）。
# 力量成长是**永久**的（Placement.end_atk，无上限、不随回合结束清除）；生命同理直接加
# p.health（Placement 没有「生命上限」字段，加多少就是多少）。
const HELL_CAT_ID:= 8019
const HELL_CAT_TRAIT:= "地狱猫"
const HELL_CAT_ATK:= 1
const HELL_CAT_HP:= 2
const BLOOD_FORT_ID:= 8020
const BLOOD_FORT_TRAIT:= "鲜血堡垒"
const BLOOD_FORT_ATK:= 1
const BLOOD_FORT_HP:= 3
const VITALITY_ID:= 9110
const VITALITY_TRAIT:= "活力转移"
const VITALITY_COST:= 2      # 剩余费用每 2 点 → 换 1 点下回合的额外费用

# ---- R56（2026-10-03）三张新卡 + 结算顺序 ----
# 暗影之刃 9111（2 费稀有效果卡）：回合结束时对**随机一个敌人**造成
#   X 点伤害，X = 本回合**已使用的卡牌张数**（R846 用户口径；R56 起原来是「已花掉的费用数」）。
#   X 读 FieldState.self_card_plays / opp_card_plays（出牌唯一收尾口累加，回合开始清零）——
#   结算在回合结束，所以本回合打过的每一张（含这张卡自己）都算。
#   效果区多张不叠加（取一张）。
const DARK_BLADE_ID:= 9111
const DARK_BLADE_TRAIT:= "暗影之刃"
# 黑暗领主 8021（4 费史诗随从 5/10/1/1）：**打出后**在本回合结束时自己的费用 +5，
#   且这一步**优先于其它「剩余费用」类结算**执行（先 +5，再算地狱猫/鲜血堡垒/活力转移
#   /暗影锁链的剩余费用）→ 这 5 点会一起被那些效果读到。多个黑暗领主各自 +5（可叠加）。
const DARK_LORD_ID:= 8021
const DARK_LORD_TRAIT:= "黑暗领主"
const DARK_LORD_ENERGY:= 5
# 暗影锁链 9112（1 费稀有效果卡）：回合结束时，剩余费用每 3 点（向下取整）
#   把**随机一个敌人**击退 2 格；每次独立随机选目标。效果区多张不叠加。
const DARK_CHAIN_ID:= 9112
const DARK_CHAIN_TRAIT:= "暗影锁链"
const DARK_CHAIN_COST:= 3      # 剩余费用每 3 点 → 一次击退
const DARK_CHAIN_STEPS:= 2     # 每次击退格数

# ---- R57（2026-10-03）四张新卡 ----
# 黑暗扩散 9113（1 费史诗效果卡）：自己回合结束时，剩余费用每 1 点 →
#   对**所有**敌人造成 2 点伤害（每点费用都乘一次）。走通用 _hit_unit + _destroy_dead，
#   敌人在后排水位被打破时按**通用后牌溢出**规则漏到玩家 HP（与其他 AoE 一致）。
#   效果区多张不叠加。
const DARK_SPREAD_ID:= 9113
const DARK_SPREAD_TRAIT:= "黑暗扩散"
const DARK_SPREAD_PER_ENERGY:= 2   # 每 1 点剩余费用 → 全体敌人 2 点伤害
# 地狱咏唱者 8022（3 费稀有盟友 1/11/程2/速1）+ 黑暗祭坛 8023（3 费稀有工事 1/15/程1）：R282 两张由普通升为稀有，数值不变
#   **攻击时**回复 1 点费用（trait 咏唱者 / 祭坛）。两卡共用 ATTACK_GAIN_ENERGY，
#   触发点是 attack() 尾部（本次攻击确实打出去才触发；被拒绝的非法攻击不算）。
#   工事也能攻击（1 攻/射程 1），所以祭坛同样成立。
const CHANTER_ID:= 8022              # 地狱咏唱者
const CHANTER_TRAIT:= "咏唱者"          # 地狱咏唱者 8022
const ALTAR_TRAIT:= "祭坛"              # 黑暗祭坛 8023
const ATTACK_GAIN_ENERGY:= 1            # 攻击时回复的费用
# 无尽黑暗 9114（1 费稀有效果卡，R70 改）：**每回合抽牌之后**，
#   玩家**强制从手牌里选 1 张弃掉**（R70 起不再随机弃；**不能不选**），
#   然后获得 2 点费用。挂在 _begin_turn 抽牌之后（选的就是本回合刚抽到的牌）。
#   效果区多张不叠加；手牌为空时无可选 → 本回合不弃也不给费用（见 _endless_dark）。
const ENDLESS_DARK_ID:= 9114
const ENDLESS_DARK_TRAIT:= "无尽黑暗"
const ENDLESS_DARK_DISCARD:= 1     # 每次触发弃几张
const ENDLESS_DARK_ENERGY:= 2      # 每次触发换几点费用

# ---- R222（2026-10-18）新生 9148（森林精魄 · 史诗 · 2 费效果卡）----
# 「回合开始时，选一张手卡消失，随机将一张卡牌加入你的手卡。」
#   * 挂在 `_begin_turn` **抽牌之后**（用户口径：抽卡之后结算 —— 选的就是刚抽完的那手牌）；
#   * 「消失」= 本场对战移除（既不进手牌也不进弃牌区），与专注 9122 / 负重减轻 8066
#     同口径：`void_count += 1` + `void_cards.append`；
#   * 随机卡池 = `reward_pool_for(RunState.player_class)`（**本职业奖励卡牌**，
#     与无尽加护 9061 同一口径，只多一个「不限效果卡」的差别）；
#   * 默认**按效果区张数逐份结算**（使魔之夜 / 无尽加护同款默认语义：卡面没写
#     「不叠加」就逐张来）→ 两张新生 = 选两张消失、拿两张随机卡；
#   * 手牌为空 → 没有可消失的牌 → 整条落空（不触发、也不补随机卡）；
#   * 敌方侧没有真实手牌（只记张数）→ 对称落空，不开面板。
const REBIRTH_ID:= 9148
const REBIRTH_TRAIT:= "新生"

# ---- R103（2026-10-07）夜蚀 8062 ----
# 夜蚀8062（2 费史诗盟友 3/9/程1/速1）：**自己回合结束时**，对所有敌人造成 X 点伤害，
#   X = **自己剩余费用**（state.energy_of(side)，即这张卡读的是「本回合没用完的钱」，
#   与地狱猫 8019 / 鲜血堡垒 8020 / 活力转移 9110 / 暗影锁链 9112 / 黑暗扩散 9113 同一口径）。
# R845（用户口径）：原来是「回复 X 点生命（不越上限）」，现在**整条换成群体伤害** ——
#   回复那一套（满血静默跳过 / mini 夹上限）连同 `_night_erosion_heal` 一起删除，
#   改走 `_night_erosion_strike`：与黑暗扩散 9113 同构（`_hit_unit` + `_destroy_dead`，
#   后排被打穿按通用溢出规则漏到 HP；场上没有敌人 → 落空，不补直击）。
# 结算入口仍挂在 _end_turn_surplus()（费用清零之前），读同一个 left。
const NIGHT_EROSION_ID:= 8062
const NIGHT_EROSION_TRAIT:= "夜蚀"
const NIGHT_EROSION_PER_ENERGY:= 1    # 每 1 点剩余费用 → 对每个敌人造成 1 点伤害

# ---- R104（2026-10-08）起手式 9119 ----
# 起手式（9119 技能，暗影刺客·普通）：1 费；**对目标造成 OPENING_MOVE_DMG 点伤害，然后抽 2 张卡**。
#   2026-12-11（用户口径）：5 → 4 伤、抽 1 → 2 张（R845 曾 4 → 5）。
# 定位是「连刺 9087」的平行变体：同为 1 费单体伤害，连刺补的是「卡组随机 0 费技能卡入手」，
# 起手式补的是**确定性的抽 2 张**（不挑费用、不依赖卡组里有没有 0 费技能）。
# 伤害走 _spell_dmg()（吃荧光草 / 魔法塔 / 魔力核心 / 鸭之眼等既有加成，与连刺同口径）；
# 抽牌走 _draw_many()（手牌满则停，与批量传输 8040 同口径）。
# ⚠️ 抽牌是**玩家侧收益**，敌方 AI 用这张卡只结算伤害、不抽牌（与准备 9094 同口径）。
const OPENING_MOVE_ID:= 9119
const OPENING_MOVE_DMG:= 4       # 基础伤害（2026-12-11：5 → 4）
const OPENING_MOVE_DRAW:= 2      # 结算后抽几张


# ---- R108（2026-10-08）影袭 9120 / 暗影步 9121 ----
# 影袭（9120 技能，暗影刺客·稀有）：1 费；对目标造成 8 点伤害，
#   若**含本卡**本回合已使用 3 张卡，回复 1 点费用。
# 判定读 `state.self_card_plays + 1`（self_card_plays 在 _note_card_played 里已含本卡，
#   但结算伤害发生在记卡之前，所以这里 +1 才是「含本卡」的最终张数）。
# 伤害走 _spell_dmg()（吃荧光草 / 魔法塔 / 魔力核心等既有加成）；回费走 state.energy += 1
#   （与活力转移 9110 / 契约签订者 / 奥秘精通同口径：不污染 self_energy_spent，允许当回合超额）。
const SHADOW_STRIKE_ID:= 9120
const SHADOW_STRIKE_DMG:= 8         # 基础伤害
const SHADOW_STRIKE_NEED:= 3        # 含本卡累计用满几张
const SHADOW_STRIKE_REFUND:= 1      # 达标回费

# 暗影步（9121 技能，暗影刺客·稀有）：2 费；先对目标造成 SHADOW_STEP_DMG 点伤害（R845：8 → 13），
#   再从**弃牌区任选一张**（任意 kind，不限盟友）返回手卡。
# 取牌面板与复活术 9078 同构但用**独立变量**（shadow_step_pending / _remaining）——
# 复活术的候选是「仅盟友」，口径不同，混用同一套变量会互相污染。
# ⚠️ 取牌是**玩家侧收益**：敌方 AI 用这张卡只结算伤害、不取牌（与起手式 9119 同口径）。
const SHADOW_STEP_ID:= 9121
const SHADOW_STEP_DMG:= 13
const SHADOW_STEP_NEED:= 1          # 要从弃牌区取回几张


# ---- R109（2026-10-08）专注 9122 ----
# 专注（9122 技能，暗影刺客·稀有）：0 费；从**抽牌库**里选 2 张卡，这 2 张卡
#   **本次对战中消失**（既不进手牌也不进弃牌区，等于把这 2 张从本场牌组里抹掉）。
# ⚠️ **不抽牌**：这是「减牌库」而非「取牌」。定位是压缩牌组、减少之后的废抽。
# 候选面板复用界面既有的「卡组」浏览面板（按 id 合并 + 按 (费用,id) 排序），
# 所以玩家**推不出抽牌顺序** —— 面板给的是卡组视角，不是牌堆顶视角。
# ⚠️ 敌方 AI 不使用这张卡（改牌组是玩家侧决策，AI 用了会污染玩家牌序；与预判 9097 同口径）。
const FOCUS_ID:= 9122
const FOCUS_NEED:= 2            # 要从抽牌库移除几张
# 负重减轻（8066 技能，暗影刺客·**稀有**，R201；R845 从史诗下调）：0 费；从抽牌库里选 1 张卡，这张卡
# **本次对战中消失**，并且**下个回合开始时多抽一张卡**。
# 面板完全复用专注那套（focus_pending / focus_options / focus_pick / focus_cancel），
# 区别只在：张数是 1、以及选完后给 state.self_next_draw 记 +1（见 focus_pick 末尾）。
# ⚠️ 敌方 AI 不使用这张卡（与专注 9122 同口径：改牌组是玩家侧决策）。
const LIGHTEN_ID:= 8066
const LIGHTEN_NEED:= 1          # 要从抽牌库移除几张
# 白魔法鸭（9021）「精进」：自己的回合开始时，本方带此 trait 的单位力量 +MAGE_GROW_BUFF
# （永久累计，无上限）—— 已去掉「只剩它自己」的前置条件，任何场面都稳定成长。
# 注：本卡 value=10 归「治疗」用（回血量），所以成长量走常量，不读卡面 value。
const MAGE_GROW_TRAIT:= "精进"
const MAGE_GROW_BUFF:= 1


# ── R82：野兔 9032「自我复制」+ 机械之心（8025~8027）──
# 野兔 9032（1 费稀有盟友 1/2/1/1，RABBIT_ID 见上方 9032 那组）：**使用后**手牌增加
# 一张自己的复制。复制卡是「场上/手牌里的临时衍生物」，两段寿命各由一个唯一口管：
#   * 在**手牌**里没被打出 → 回合结束消失（FieldState.discard_hand 认 is_ephemeral）；
#   * 打出后**在场上**离场 → 消失，不进弃牌区（GameEngine._destroy 认 is_ephemeral）。
# ⚠️ 两处都判 `CardData.is_ephemeral`，**不是** CLONE_TRAIT：卡库原卡也带这个 trait，
# 它是牌库实体，被弃 / 被打死时都该照常进弃牌区。
# ⚠️ 复制卡**保留**「自我复制」trait —— 用户口径是「复制卡上场后还能再复制」，
# 于是可以链式增殖：这是这张卡强度爆炸的根源，改口径要同时改这里与卡面文案。
const CLONE_TRAIT:= "自我复制"
# R319（用户口径）：野兔的复制统一成「**短暂复制**」—— 定义是：
#   ① 带**次元**字段（徽标显示次元；离场 / 用后即消失）；② `is_ephemeral` → 手牌回合结束消失。
# 于是复制品生成时**去掉幻影、换上次元**：幻影只描述「手牌里会消失」，看不出离场那条。
# ⚠️ R613（店长口径 2026-11-12）：**本体不带任何字段** —— 卡面圆槽标记只属于复制品。
#   以前本体挂「幻影」，结果商店 / 牌库 / 图鉴里的野兔也顶着一个标记，店长报「这不对」。
#   摘掉字段不影响触发：`play_from_hand` 的判据是
#   `traits.has(CLONE_TRAIT) or has_affix(AFFIX_PHANTOM)`，野兔靠**trait「自我复制」**成立。
# 「升级」（8027，2 费技能，机械之心）：改造一个己方盟友或工事 → +2 攻 / +8 血。
# 加成**只在场上有效**、离场由 _card_leaving_field 还原（不烤进 CardData）。
# R84：每张卡**自己的**改造奖励（素体 +1 血 / 战斗骨骼 +2 力 +2 血）**读卡面字段**
# `CardData.upgrade_atk_bonus` / `upgrade_hp_bonus` —— 不再在这里按卡名硬编码，
# 所以以后加新盟友只要填字段，引擎一行都不用动。
const UPGRADE_ID:= 8027
const UPGRADE_TRAIT:= "改造"
const UPGRADE_ATK:= 2
const UPGRADE_HP:= 10
const PROTO_TRAIT:= "素体"       # 仅供界面/图鉴筛「素体」用；判定已改读卡面字段
const PROTO_ID:= 8025
const CONSTRUCT_ID:= 8026       # 构装体（3 费 3/8/1/1，本体无机制，只是厚实的盟友）
const BATTLE_BONE_ID:= 8029     # 战斗骨骼（2 费 2/7/1/1，改造时 +2 力 +2 生命）
# 「过载」（8030，**史诗**技能，机械之心，R85）：从**牌库**里随机一张
# 「还没有一回合行动两次」的盟友，给它加上这个特性（**永久**改牌）。
# 「一回合行动两次」= `CardData.actions >= 2`（**没有**对应 trait，判据就是这个字段）——
# 现有 5 张卡自带：灰烬龙 1013 / 亡灵领主 1051 / 熔岩巨人 1071 / 鸭子队长 9012 / 白狼 9031。
# 口径（已与用户确认）：候选**只从 state.deck（抽牌堆）**里选，与 `_fetch_skill_card` 同口径；
# 选中的卡**原位替换**，不抽到手上、不改变洗牌序列（同一种子重跑必然一致）。
const OVERLOAD_ID:= 8030
const OVERLOAD_TRAIT:= "过载"
const DOUBLE_ACTION:= 2          # 「一回合行动两次」的 actions 值（= 卡面自带双动的口径）
# 「集体改造」（8031，1 费技能，机械之心，R86）：手牌里**所有盟友和工事**生命 +1，
# **整场战斗内有效**（回合结束弃回牌库、再抽到仍带）。改的是**手牌里的副本** ——
# `build_deck` 给的是卡库共享实例，不复制就会跨 run 泄漏。
const BATCH_UPGRADE_ID:= 8031
## R394（用户口径）：改名「集体改造」，范围从「手牌」扩到「手牌 + 卡组」，每张 +1 → **+3**。
const BATCH_UPGRADE_HP:= 3
# 「侦察塔」（8032，工事，机械之心，R86）：R276 起 **2 费 / 0 攻 / 8 血 / 攻程 2**。
#   * **0 攻也能攻击** —— 用户口径「只有 0 攻程不能攻击」；引擎的 `attack_targets`
#     本来就只看 `attack_range` 不看 `power`，所以无需改引擎。
#   * 「每层改造使攻击范围内的敌人受到伤害 +1」→ 伤害 = 改造的 +2 力量 **+ 层数**
#     （`Placement.upgrade_stacks`，由 `_upgrade_unit` 每次 +1）。
#   * 只有**带 trait「改造层数」**的卡才吃到层数加成（见 Placement.effective_power）——
#     否则 0 攻工事改造几次就能自己打人。
## R276：随心组装 9144「变化出的盟友卡本回合费用 -1」。
const ASSEMBLE_ALLY_DISCOUNT:= 1
const SCOUT_TOWER_ID:= 8032
const STACK_DAMAGE_TRAIT:= "改造层数"
# 「堡垒」（8034，3 费工事，机械之心，R87）：3 攻 / 10 血 / 攻程 1，
# **每层改造 +STACK_HP_PER 生命**（trait「改造生命层」，与侦察塔的「改造层数」是两套）。
const FORT_ID:= 8034
const STACK_HP_TRAIT:= "改造生命层"
const STACK_HP_PER:= 3
# 「能量屏障」（8033，2 费技能，机械之心，R87）：从**抽牌堆**随机一张**还没有能量屏障**的
# 盟友 / 工事，给它加上这个 trait → 上场时 `Placement.first_hit_shield = true`，
# **本场战斗中第一次受到的伤害完全免掉**（一次性，用完消失）。
# 「没有此能力」的判据 = 卡上没这个 trait（与「过载」判 actions 同套路）。
const BARRIER_ID:= 8033
const BARRIER_TRAIT:= "能量屏障"
## R276：能量屏障 8033 额外「抽 3 张卡」。
const BARRIER_DRAW:= 3
# 「自我修复」（8035，1 费技能，机械之心，R87）：改造**场上的一个己方盟友** →
# +2 最大生命（并进 upgrade_hp，离场还原）+ 每回合结束回 SELF_REPAIR_REGEN 生命
# （记在 `Placement.regen`，同样只在场上有效）。
const SELF_REPAIR_ID:= 8035
const SELF_REPAIR_HP:= 2
const SELF_REPAIR_REGEN:= 4
const REGEN_TRAIT:= "自愈"
# ⚠️ 命名注意：**别叫 GOLEM_ID** —— 那个名字已被魔像 9080 占用（同文件 9080 那组）。
const MECH_CORE_RELIC_ID:= 6025
const MECH_CORE_PROTO:= 2

# 栅栏修复术（6021）：【栅栏】类卡（木栅栏 8001 / 铁栅栏 9072，带 FENCE_TRAIT）
# 可以打在「已有栅栏的格子」上 → 两张合并成一张，生命值与特性叠加。
const FENCE_TRAIT:= "栅栏"
const FENCE_REPAIR_RELIC_ID:= 6021

# 鸭子骑士（9001）：每击杀一个敌方单位 → 攻击力 +2（永久累计，无上限）
const KNIGHT_TRAIT:= "骑士"
const KNIGHT_KILL_BUFF:= 2
# 关卡成长曲线（二层「低开高走」）：开局削攻击力、之后随回合回升。见 configure_growth()。

# ── R63（2026-10-04）：契约签订者 8024 / 恶魔鸭 9116 / 恶魔使魔 9117 ──
# 契约签订者（8024 盟友 3 费 5/9 程2）：登场时**回复 4 点费用**（state.energy 直接加），
#   同时**本回合**手卡里所有卡费用 +CONTRACTOR_RAISE（涨价，靠 state.turn_card_raise）。
#   注意这是「涨价」不是减费：净效果 = 花 3 费换回 4 费（本回合白赚 1 费），
#   但手里其余牌本回合都贵 4 点 —— 用它换「一张 2/8 白嫖 + 手里牌全变贵」。
const CONTRACTOR_ID:= 8024
const CONTRACTOR_TRAIT:= "契约签订者"
const CONTRACTOR_GAIN:= 4          # 登场回复的费用
const CONTRACTOR_RAISE:= 4         # 本回合手卡涨价
# 恶魔鸭（9116 敌方盟友 5/100 程2 速1）：
#   ① 开场即「沉睡」SLEEP_TURNS(2) —— Placement.sleep_left > 0 时不能行动。
#      递减有**两个口**，减到 0 都**立刻**能行动：
#        · 回合口 = end_turn 里的 _sleep_tick（**自己**的回合结束 -1，R122 用户口径）；
#        · 受伤口 = _hit_unit 里的 _demon_duck_hurt（每次受伤 -1，R76 用户口径）。
#      两个口并存：既保证「没人打它也一定会醒」，又保留「打它 = 帮它提前醒」的决策。
#   ② 已醒之后再受伤 → **反击**（R953 店长口径，原「永久 +1 力量」整条移除）：
#      对**随机一个我方单位**造成 DEMON_DUCK_RETALIATE 点伤害；
#      场上没有我方单位时，这 2 点直接落到我方 HP 上。
#   ③ 关卡侧：两只恶魔鸭都挂 `win_on_boss` —— 本卡被破坏 = 玩家立刻胜利。
const DEMON_DUCK_ID:= 9116
const DEMON_DUCK_RETALIATE:= 2     # 醒着受伤：随机我方单位（无单位则我方 HP）吃 2 点
# R722：「醒着挨打的反应」是**恶魔鸭 9116** 自己的设计，不是「沉睡」trait 的通用语义。
# 别再按 trait 判 —— 激光巨炮 9241 同样带「沉睡」，那样等于罚玩家拆炮
#（店长口径：「醒着时候受伤 +1 力量不是这张卡的效果，移除」）。
# 新增带「沉睡」的单位默认**不吃**这条；要吃的必须显式加进这里。
const SLEEP_WAKE_HURT_IDS:= [9116]
# 恶魔鸭（复仇）（9118 敌方盟友 5/100 程2 速1，R73）：
#   彩蛋 Boss「恶魔鸭（复仇）」= 第一层摇到恶魔鸭时 50% 触发，**第二层的 boss 换成它**。
#   ① **没有「沉睡」trait** → 上场即可行动（FieldState.place 只对带 SLEEP_TRAIT 的卡置 sleep_left）；
#   ② 带「复仇」trait → 每次受到伤害，本回合力量 +1（**可叠加**，走 atk_buff_turn，
#      回合开始由 end_turn 的清零分支自然清掉，不另写清除逻辑）。
#   与 9116 的关键差异：它是「本回合越打越疼 + 永久变强」，9116 则是「醒着挨打就反击」。
#   所以 9118 逼玩家「一回合内打完」，9116 逼玩家「尽早打、别拖到它醒」。
const DEMON_REVENGE_ID:= 9118
const REVENGE_TRAIT:= "复仇"
const REVENGE_ATK_PER_HIT:= 1      # 每次受伤本回合 +1 力量（可叠加）
const REVENGE_END_ATK_PER_HIT:= 1  # R77：永久 +1（R953 起 9116 本体改成反击，这里只剩 9118）
# 恶魔使魔（9117 敌方关卡效果卡）：
#   ① 复用「使魔成长」trait → 所有使魔鸭子力量 +1（永久，与 9115 同一条 _turn_growth 通路）；
#      **成长仍是每回合**。
#   ② 「恶魔召唤」trait → **每 DEMON_SUMMON_EVERY 回合**在**随机空格**召唤一只使魔鸭子；
#      **玩家后排除外**（不能落我方后排）。R70 起由「每回合」改为「每 2 回合」。
const DEMON_SUMMON_TRAIT:= "恶魔召唤"
const DEMON_SUMMON_EVERY:= 2       # 召唤间隔（回合）：turn_number % 2 == 0 时召唤

# ---- R502：执法者（9223 敌方盟友 10/80 程2 速1，二层精英「审判庭」）----
#   ① **有小弟在场就硬**：自己方场上存在「量产型俄倪厄」（9131）时，自身受到的**任何**伤害
#      减半（去尾、至少 1）。判据实时扫场面（`FieldState.has_enforcer_minion`）——
#      小弟被打光后减伤立刻失效，所以这关的题面是「先清前排两只盾，才打得动后排这只 10 攻」。
#   ② **打小弟 = 喂它攻击力**：自己方场上的量产型俄倪厄**受到伤害**时，每只执法者
#      `atk_buff_turn += 1`（本回合力量 +1，可叠加）。走的是「复仇」（9118）那条现成通路，
#      回合结束由 `end_turn` 的清零分支自然清掉 —— 于是玩家在自己回合多打一下俄倪厄，
#      下个敌方回合那只 10 攻的执法者就更疼一下。
#   ⚠️ 用户口径 R502：「本回合内力 +1」= **本回合力量 +1**（本作没有「内力」这个资源：
#      界面上的资源叫「费用」、单位的攻击力叫「力量」；敌方攒费用没有任何出口，
#      已与用户确认按力量落地）。
const ENFORCER_ID:= 9223
const ENFORCER_MINION_ID:= 9131    # 量产型俄倪厄（与太阳熔炉的 SUN_FORGE_FURY_ID 同一张）
const ENFORCER_RAGE_PER_HIT:= 1    # 小弟每次受伤，执法者本回合力量 +1（可叠加）

# ---- R111：鸭子暗杀者 / 鸭之暗面 / 暗影召唤 ----
# 鸭子暗杀者 9123（trait「暗杀」）：只要**己方场上还有「暗杀」以外的单位**，就进入特殊模式 ——
#   ① **不能攻击对方 HP**（`hp_targets` 直接返回空 → UI 与 AI 同时被拦）；
#   ② 可以**改用一次行动闪现**到战场上任意空格（`move(..., blink=true)`，不看移速、不看阻挡）。
#   只剩它自己（或只剩暗杀者）时被动关闭 → 变回普通 6/30 单位，能正常打 HP。
# 鸭之暗面 9124（trait「暗影领主」+「穿行」）：
#   * 穿行 = 移动可**穿过**任何单位（不能停在上面）；
#   * 暗影领主 = **每个存活的鸭子暗杀者**给它 +3 力 +1 速（记在 Placement，见 `_refresh_dark_lord`）。
# 暗影召唤 9125（trait「暗杀召唤」，value = 间隔回合数）：开局 + 每 N 回合召唤一只鸭子暗杀者。
const ASSASSIN_TRAIT:= "暗杀"
const ASSASSIN_ID:= 9123
## R969 鸭之暗面 9124：**击破即胜** —— 它被打死 = 玩家立刻胜利。
## ⚠️ R969 最初写成「死亡时敌人获得胜利」（= 打死 Boss 反而判负），R992 翻正：
## 判定写在 `_destroy()` 这个「离开战场」的唯一口里 —— `_finish()` 先锁死 `over`，
## `_check_game_over()` 的清场 / 击破两条都会在入口 return，不会被翻回来（只认敌方的 9124）。
const DUCK_DARKSIDE_ID:= 9124
const SHADOW_LORD_TRAIT:= "暗影领主"
const DARK_LORD_ATK_PER_ASSASSIN:= 3    # 每个存活暗杀者 +3 力
const DARK_LORD_SPEED_PER_ASSASSIN:= 1  # 每个存活暗杀者 +1 速
const PHASE_TRAIT:= "穿行"              # 移动无视单位阻挡
const ASSASSIN_SUMMON_TRAIT:= "暗杀召唤"

# ---- R464：寒霜结界（9210，寒冰防线的敌方效果卡）----
# 这张卡挂的是**全场的力量成长**：每 2 个回合，敌方所有单位力量 +1，最多累计 +4。
# 这条曲线本来就在跑 —— 关卡的 `enemy_growth`（`configure_growth` → `_sync_enemy_growth`）
# 是唯一实现口，效果卡的职责是把**来源**写到玩家看得见的地方（以前那句「关卡成长」印在
# 冰冻术士的卡面上，等于把**全场**的加成说成它一只的，用户口径「全场的＋力量要补到效果卡」）。
# ⚠️ R461 一度把「冰封」也搬到这张卡上，R464 收回：冰冻是**冰冻术士自己的战吼**，
#    而且目标从「生命最低」改成「敌方本场战斗**第一个入场**的单位」（`Placement.entry_seq`）。
# 所以这里只留一个 trait 名做自检用（挂了卡却没配成长 = 卡在台上不出活，留条日志好查）。
const FROST_WARD_TRAIT:= "寒霜"

# ---- R327：送葬（9175，森林精魄 2 费稀有·效果）----
# 「场上每有一个单位被破坏，抽 1 张卡。」挂在己方效果区，在**全局唯一破坏口**
# `_destroy` 尾部结算（所以死亡、溢出、超负荷真死、思想钢印救回都算）。
#   * 任何一方的单位都算 —— 卡面写的是「场上」，不限定敌我。
#   * 效果区**多张不叠加**（沿用效果区惯例：卡面没写「可叠加」就只算一张）。
#   * 「思想钢印」救回手卡的那张**也算被破坏**（与嵌合暴君回费同口径）。
const FUNERAL_ID:= 9175
const FUNERAL_TRAIT:= "送葬"
const FUNERAL_DRAW:= 1            # 每破坏 1 个单位抽几张


# 单关和复现模式没有局内卡组，保留洗牌前的构筑大小。
var standalone_deck_size := -1


func _init(state_: FieldState) -> void :
	state = state_
	# R840：把场地的「落位回调」接到火墙入场灼烧上（唯一口，见 `FieldState.on_unit_placed`）。
	if state != null:
		state.on_unit_placed = _on_unit_placed
		state.on_unit_moved = _on_unit_moved


static func manhattan(a: Vector2i, b: Vector2i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y)


static func back_row(side: String) -> int:
	return 0 if side == SIDE_OPPONENT else FieldState.BOARD_ROWS - 1


static func card_may_enter_board(card: CardData) -> bool:
	## **这张卡能不能成为场上实体**（R485，唯一判据）。
	##
	## 只有「盟友」和「工事」有场上实体 —— 盟友是随从，工事是站着挡路的建筑。
	## 其余四种各有归宿，**都不该在 board 里长出 0 血的空壳**：
	##   * 技能 → 结算完进弃牌区（`use_spell` / `cast_infiltrate` / `cast_swap_units`）；
	##   * 效果 → 效果区持续生效（`use_effect`），不占格子；
	##   * 场地 → 格子上的标记（`state.set_field`），不是单位、不能被打；
	##   * 诅咒 → 打出无效果（`use_curse`）。
	##
	## 为什么收成唯一口：出牌路径已经有四条（点击棋盘 / 拖拽 / 鸭语耳环自动出牌 /
	## 联机远端 remote_play），每加一条都要再记一次「排掉效果卡」，R484 就是漏在
	## 点击那条上（用户实测：场上多出一张「智慧喷涌」）。
	## `FieldState.place()` 也用它兜底 —— **任何**绕过前端的路径最后都过这一关。
	##
	## ⚠️ 判据写成「排除四种非实体」而不是「白名单盟友/工事」：`kind` 在关卡与测试里
	## 还会出现「怪物」这类单位（cards.json 目前只有六种，但构造路径不止一条）。
	## 白名单会把它们静默拒掉；相反「技能 / 效果 / 场地 / 诅咒」是封闭的四类，
	## 多一个都不是场上实体 —— 只排除它们，既拦得死又不会误伤未来的单位种类。
	if card == null:
		return false
	if card.is_spell() or card.is_effect() or card.is_field() or card.is_curse():
		return false
	return true


static func forbidden_row_for(side: String) -> int:

	return back_row(SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF)


static func unit_slot_allowed(cell: Vector2i, side: String) -> bool:
	## **单位能不能存在于这一格**（R285，唯一判据）。
	##
	## 规则只有一条：越界 / **对方后排（HP 行）** 一律不行 —— 那一行是「直击 HP」的
	## 目标行，自己人站上去等于把对方血条当落脚点（用户实测：我方单位被卡牌效果
	## 挪到了敌方后排队列上，且界面高亮 / 引擎判定各说各话，谁也拦不住）。
	##
	## 为什么收敛成唯一口：落点判定原来散在五处（move / blink / 潜入 / 召唤 _can_hold /
	## 手牌放置只在界面拦），每加一张位移卡就要再记一次，漏一处就漏一条路。
	## 战场其余格子（敌方前排 / 中场）**照旧允许** —— 移动、潜入、换位的玩法意义
	## 本来就是越过中线去敌方半场做事，只有后排这一行是硬禁区。
	if cell.x < 0 or cell.x >= FieldState.BOARD_ROWS:
		return false
	if cell.y < 0 or cell.y >= FieldState.BOARD_COLS:
		return false
	return cell.x != forbidden_row_for(side)


static func hand_place_allowed(cell: Vector2i, side: String) -> bool:
	## **手牌单位（盟友/工事）能不能放在这一格**（R286，唯一判据）。
	##
	## 规则：**只能放自己半场**（下 3 行；敌方对称 = 上 3 行）。R285 曾把手牌放置
	## 与界面高亮一起放宽成「除对方后排全图」，木栅栏拖出去连敌方前排都是绿的 ——
	## 「越过中线做事」是**场上位移效果**（移动 / 闪现 / 潜入 / 换位）的玩法，
	## 不是从手里拍牌的玩法；出手放置回归「自己半场」的口径。两条判据并存：
	##   * `hand_place_allowed` —— 从手牌上场（play_from_hand / remote_play / 界面高亮）；
	##   * `unit_slot_allowed` —— 场上单位的落点（move / 闪现 / 潜入 / 召唤 / 换位）。
	if cell.x < 0 or cell.x >= FieldState.BOARD_ROWS:
		return false
	if cell.y < 0 or cell.y >= FieldState.BOARD_COLS:
		return false
	if side == SIDE_OPPONENT:
		return cell.x < FieldState.OPPONENT_ROWS
	return cell.x >= FieldState.OPPONENT_ROWS


static func hand_place_allowed_for(cell: Vector2i, side: String, card: CardData) -> bool:
	## **这张卡从手牌打出时能不能落在这一格**（R930，唯一判据）。
	##
	## 只是把 `hand_place_allowed`（自己半场）外面再包一层「埋伏」：
	## 带 `埋伏` trait 的卡**可以直接落在敌方半场**，其余规则一个字不改 ——
	## 越界照挡，目标方 HP 行（`forbidden_row_for`）仍然硬禁（`unit_slot_allowed` 同口径）。
	## ⚠️ 三个调用点必须一起走这里：引擎（`_play_from_hand_body`）、联机远端
	##    （`remote_play`）、界面高亮（`battle_scene` 的放置预览）。
	##    只改引擎 = 界面不给绿格，玩家根本点不到；只改界面 = 点了会被引擎退回。
	if card != null and card.traits.has(AMBUSH_TRAIT):
		return unit_slot_allowed(cell, side)
	return hand_place_allowed(cell, side)


static func backstab_ok(src: Vector2i, dst: Vector2i, defender_side: String) -> bool:
	## **这一击算不算「背击」**（R930，唯一判据）：同列 + 位于目标背后。
	##
	## 「背后」= 目标**朝向的反方向**。战场上半场在上（0~2 行）、我方在下（3~5 行），
	## 双方都朝对方推进：敌方朝 +x（行号变大），我方朝 -x（行号变小）。
	## 于是：
	##   * 打敌方单位（facing = +1）→ 攻击者行号**更小**才算在它背后（也就是
	##     已经绕到敌人上侧、更靠近对方后排行那一带）；
	##   * 打我方单位（敌方 AI 用同一套判据）→ 攻击者行号**更大**才算背后。
	## 「同列后方任意位置」—— 这里**不限距离**，够不够得着是普攻射程的事
	## （`attack_targets` 先过一遍），本函数只回答「方位算不算背后」。
	if src.y != dst.y:
		return false
	var facing := 1 if defender_side == SIDE_OPPONENT else -1
	return (src.x - dst.x) * facing < 0


static func backstab_mult(card: CardData) -> int:
	## 背击的**伤害倍率**（卡面写多少就乘多少；没有倍率的卡返回 1）。
	## 夜刃 9293 / 蝰蛇 9294 的卡面是附加效果而不是倍率 → 这里回 1，效果在
	## `_backstab_after()` 里各自结算。
	if card == null:
		return 1
	match card.id:
		BASE_MERC_ID:
			return BASE_MERC_MULT
		CHAIN_EXEC_ID:
			return CHAIN_EXEC_MULT
		PEREGRINE_ID:
			return PEREGRINE_MULT
	return 1


static func hp_row_owner(row: int) -> String:


	if row == back_row(SIDE_OPPONENT):
		return SIDE_OPPONENT
	if row == back_row(SIDE_SELF):
		return SIDE_SELF
	return ""


func start_game(starting_hand:= 0, opponent_deck:= 50, i_start:= true) -> void :
	# R472：同一场重开 / 续档重进时把死亡效果队列与「加卡待结算」计数归零 ——
	# 计数一旦泄漏成 > 0，`_check_game_over()` 就再也不会宣布胜利（整局卡在活着的状态）。
	_death_effects.clear()
	_death_card_pending = 0
	wish_pending = false
	regret_pending = false
	recruit_pending = false
	_recruit_cards.clear()
	_improv_left = 0            # R872 即兴演奏：每场战斗都从「没有延后额度」开始
	_poem_used = false          # R761 诗：每场战斗从「这回合还没回费」开始
	_master_sword_first_ally_done = false   # R793 圣剑：第一个盟友的额度每场重置
	_plate_first_ally_done = false   # R792 板甲：第一个盟友的额度每场重置
	_pawn_ally_used = 0              # R860 兵：本场计数归零（第 3 个盟友双动）
	_armor_turn_key = -1             # R793 应急装甲：额度每场战斗从零开始
	_armor_turn_taken = 0
	_steel_stamp_used = false   # R307：思想钢印每场战斗一次
	_scroll_used = false   # R806：法术卷轴每场战斗一次
	_first_kill_growth_done.clear()   # R393：击杀成长每场战斗各卡一次
	_three_bots_destroyed = 0   # R534：三个机器人的计数每场战斗重置
	_thorn_ring_turn = -1
	_spike_wall_turn = -1
	state.starting_hand(starting_hand)
	# R767：同上（开局那一次）
	state.energy = RunState.energy_per_turn()
	state.opp_energy = FieldState.ENERGY_PER_TURN
	state.opp_hand_count = starting_hand
	state.opp_deck_count = maxi(0, opponent_deck - starting_hand)
	_check_game_over()
	if not over:
		_begin_turn(SIDE_SELF if i_start else SIDE_OPPONENT)


func _log(text: String) -> void :
	log.append(text)


func _check_game_over() -> bool:
	if has_pending_primal_effects():
		return false
	## R356：`enemy_hp_infinite` → 「敌方 HP 归零」这条胜利条件整条失效（打不空），
	## 胜负改由「击破指定 Boss」（`win_on_boss`）与「我方 HP 归零」两条决定。
	if over:
		return true
	# R472：还有「会加卡」的死亡效果没跑 → 先别急着宣布胜利（见 `_death_card_pending`）。
	if not enemy_hp_infinite and state.hp_opponent <= 0 and _death_card_pending == 0:
		_finish("胜利", "敌方 HP 归零")
		return true
	if state.hp_self <= 0:
		if _try_revive():
			return false
		_finish("失败", "我方 HP 归零")
		return true
	# R356：击破启示者即通关。**排在「清场」之前** —— 三阶段打完场上还剩一堆量产型，
	# 用清场判等于要求玩家把它们也扫干净，那不是这张关卡的题面。
	if win_on_boss > 0 and _cell_of_unit(win_on_boss) == Vector2i(-1, -1) \
			and _death_card_pending == 0:
		# R451：文案改成按 id 取卡名 —— 原来写死「击破启示者」，母舰空袭（win_on_boss =
		# 母舰 9208）通关时会报成击破启示者。取不到卡名时退回泛称，不影响胜负判定。
		var boss_name := "敌方首脑"
		var boss_card: CardData = CardRepo.load_json().get_card(win_on_boss)
		if boss_card != null:
			boss_name = boss_card.card_name
		_finish("胜利", "击破%s" % boss_name)
		return true
	if state.clear_win and _side_cells(SIDE_OPPONENT).is_empty() \
			and _death_card_pending == 0:
		_finish("胜利", "敌方场上单位全灭")
		return true
	return false


func _try_revive() -> bool:



	if not self_relics.has(6013) or duck_revive_chance <= 0:
		return false
	var roll:= rng.randi_range(1, 100)
	if roll > duck_revive_chance:
		_log("叠加态的鸭：复活判定失败（%d%%，掷出 %d）" % [duck_revive_chance, roll])
		return false
	var before:= duck_revive_chance
	duck_revive_chance = maxi(0, before - DUCK_REVIVE_STEP)
	state.hp_self = 1
	_log("叠加态的鸭：复活！回复 1 点生命（%d/%d）；复活概率 %d%% → %d%%" % [
		state.hp_self, state.max_hp_self, before, duck_revive_chance])
	action.emit("revive", {"hp": state.hp_self, "chance": duck_revive_chance, 
		"before": before})
	return true


func _side_cells(side: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		if (state.board[cell] as Placement).owner == side:
			out.append(cell)
	return out


func _side_upgrade_stacks(side: String) -> int:
	## **场上**该方所有单位（盟友 / 工事 / 随从）的改造层数合计。
	## 唯一消费方 = 集中突破 9162（每层 +4 伤害）。
	## ⚠️ 只数 `Placement.upgrade_stacks`：手牌 / 牌库里攒的层数**不算** ——
	##   卡面写的是「场上的己方单位」，与侦察塔 / 堡垒读「随身层数」是两套口径。
	var total := 0
	for c: Vector2i in state.board:
		var p: Placement = state.board[c]
		if p == null or p.owner != side:
			continue
		total += maxi(0, p.upgrade_stacks)
	return total


func _finish(res: String, reason: String) -> void :
	over = true
	result = res
	result_reason = reason
	_log("── 对局结束：%s（%s）" % [res, reason])


func _begin_turn(side: String) -> void :
	if over:
		return
	current_side = side
	# R662 兜底：GDScript 运行时错误会跳过 `_spell_scope_depth -= 1`，一旦卡在 >0，
	# 之后所有伤害都会被当成技能伤害（快速符文凭空加倍）。回合开头强制归零。
	_spell_scope_depth = 0
	_swift_rune_base_cached = -1
	turn_total += 1   # 全局半回合计数（双方回合各 +1）
	if side == SIDE_SELF:
		turn_number += 1
		state.self_turn_no = turn_number   # 哈气前置判定用
		_unit_played_this_turn = false
		_poem_used = false   # R761 诗：每个我方回合重新给一次「第一次」额度
		turn_dmg_bonus = 0
		# R580 猫鼠游戏：上回合攒的倍率在这个我方回合生效，用完即清。
		spell_mult = spell_mult_pending
		spell_mult_pending = 1
		state.self_cost_reduction = 0
		state.self_ally_cost_reduction = 0
		state.self_next_ally_reduction = 0
		# 小精灵（9074）的「下一张效果卡 -2」**跨回合保留**：只有用掉那张效果卡时才清零，
		# 所以这里不动 state.self_next_effect_reduction。
		state.self_effect_plays = 0
		state.self_skill_plays = 0
		state.self_card_plays = 0
		# R541：本回合各类卡的张数（普罗诺亚之影读它）—— 与 self_card_plays 同一条生命周期。
		state.self_turn_kinds.clear()
		# R887 残像：回合开始时对齐一次（开局手牌 / 上回合结束时手牌保留的残像）。
		_afterimage_sync()
		state.self_energy_spent = 0   # 暗影之刃 9111：X = 本回合已花掉的费用，每回合重新记
		_aether_used = false
		_aether_left = 0
		_space_fires = 0
		_sync_harp()   # R352 竖琴：战斗中拿到的道具 / 读档续战，此处补齐在场上盟友的 +2
		_sync_poem()   # R761 诗：同一处对齐「其他职业的盟友 +2 力量」
		_sync_knight_sword()   # R383 骑士剑：同一处补齐（含中途拿到道具的情况）
		_sync_totem()   # R745 野性图腾：同一处补齐（用掉之后才上场的盟友 / 读档续战）
		# R767：我方每回合费用统一走 RunState.energy_per_turn()
		# （每日修饰的「灵光 +1 / 滞涩 −1」就叠在它里面，标准局等于常量）
		# R773 呼唤：本场战斗内攒下的 +N 在这里叠加 —— 与 `max_energy()` 同一口径，
		# 显示 = 判定 = 实发（卡面写的是「本局」，不能只加当回合）。
		state.energy = RunState.energy_per_turn() + _battle_energy_bonus
		if _battle_energy_bonus > 0:
			_log("呼唤：本局每回合费用 +%d（本回合发费 %d）" % [_battle_energy_bonus, state.energy])
		if state.turn_limit >= 0 and turn_number > state.turn_limit:
			turn_number = state.turn_limit
			_finish("失败", "%d 回合内未击破敌方 HP" % state.turn_limit)
			return

		_curse_doll_return()    # R807 诅咒娃娃：回合开始若在弃牌区 → 回手（先于抽牌）
		# R692（店长口径「鸭蛋改为（我方）回合开始时若存活」）：孵化从**回合结束**搬到
		# **我方回合开始**。排在 `state.reset_units()` 之前 → 刚孵出的宠物鸭这一回合就能行动。
		# R1068：生蛋鸭 6018 已删除；鸭蛋 9022 现在只由鸭窝 9069 递到手里再打出，
		# 这条孵化 tick 继续为它服务。
		_egg_hatch_tick()
		_spring_tick()          # R307 泉水：后排单位每回合回 4
		_tick_enemy_growth()
		# R944（店长口径）：鸭蛋投手「随机改变位置」**只在玩家回合开始**结算。
		# 蛋碎那一瞬只挂 pending（`_golden_egg_death`），这里才真正挪人 + 挪蛋。
		# 排在单位 reset 之前 → 换完位它这一回合就按新位置算范围与站位。
		_egg_pitcher_relocate_tick()
		# R341 鹿首标本（6049）：**每个我方回合开始** +1 层（本场永久累计）。
		# ⚠️ 第一个我方回合也 +1 —— 卡面写的是「每回合开始时」，开局那一回合同样算。
		if self_relics.has(DEER_TROPHY_RELIC_ID):
			deer_bonus += 1
			_log("鹿首标本：技能与场地伤害 +%d（本场累计）" % deer_bonus)
		# R314 lucky 7（6045）：**每个我方回合开始**推一格跨战斗计数；满 7 的倍数 → 本轮回生效。
		# ⚠️ 复位放在这里（而不是回合结束）：置位后要覆盖「我方回合 + 紧接着的敌方回合」，
		#    下个我方回合开始时才清 —— 敌方回合才是真正会掉血的时段。
		_lucky7_active = false
		# R315 爆米花（6046）：新回合开始 → 「本回合还没指向敌人」。
		_popcorn_quiet = true
		if self_relics.has(LUCKY7_RELIC_ID) and RunState.lucky7_tick():
			_lucky7_active = true
			_log("lucky 7：第 %d 个回合生效 —— 本回合免疫所有 HP 伤害，技能额外 +%d"
					% [RunState.lucky7_turns, LUCKY7_DMG])
			action.emit("lucky7", {"turns": RunState.lucky7_turns, "dmg": LUCKY7_DMG})
		var extra_draw:= 0
		# R440 暗动力（6054）：每个我方回合开始**恒**多抽 1 张 —— 不设回合上限，
		# 与鸭蹼 / 冰淇淋 / 爆米花共用同一条 extra_draw（唯一抽牌口 `_draw_many`）。
		if self_relics.has(DARK_POWER_RELIC_ID):
			extra_draw += 1
		if self_relics.has(6005) and turn_number <= 2:
			# ⚠️ 必须 `+=`：暗动力（6054）在上面已经 +1，旧写法用赋值会把那一张**吞掉**，
			# 两件道具同时持有反而只多抽 1 张（等于鸭蹼白拿）。
			extra_draw += 1
			_log("鸭蹼：第 %d 回合开始，额外抽 1 张" % turn_number)

		var bonus_energy:= 0
		if self_relics.has(DUCK_WING_RELIC_ID) and turn_number == DUCK_WING_TURN:
			bonus_energy = DUCK_WING_ENERGY
			state.energy += bonus_energy
			_log("鸭翼：第 %d 回合获得 %d 点额外费用" % [DUCK_WING_TURN, DUCK_WING_ENERGY])

		var earring_energy:= 0
		if self_relics.has(EARRING_RELIC_ID):
			earring_energy = 1
			state.energy += earring_energy
			_log("鸭语耳环：本回合费用 +1")


		# R810 新月耳饰（6081）：每 3 场战斗，**在该场第一回合**多给 1 点费用。
		# 推进计数的口只有这里（`turn_number == 1` 每场只成立一次）——
		# 与鸭翼 / 鸭语耳环同一条 `state.energy` 发放口，日志也挨着写。
		if self_relics.has(CRESCENT_EARING_ID) and RunState.crescent_tick():
			state.energy += CRESCENT_ENERGY
			_log("新月耳饰：每 %d 场战斗 → 本回合费用 +%d"
					% [RunState.CRESCENT_EVERY, CRESCENT_ENERGY])
			action.emit("relic", {"id": CRESCENT_EARING_ID,
					"text": "新月耳饰：每 %d 场战斗，首回合费用 +%d"
							% [RunState.CRESCENT_EVERY, CRESCENT_ENERGY]})

		# 活力转移（9110，R55）/ 播种（9289，R873）：上回合记下的额外费用，**只在本回合发放一次**。
		# R873 起日志改中性措辞 —— 这条口由活力转移与播种共用，写死卡名会张冠李戴。
		var transfer_energy := state.self_next_energy
		if transfer_energy > 0:
			state.energy += transfer_energy
			state.self_next_energy = 0
			_log("上回合结转：费用 +%d" % transfer_energy)
			action.emit("vitality", {"energy": transfer_energy, "side": SIDE_SELF})

		var ice_energy:= 0
		if self_relics.has(ICECREAM_RELIC_ID) and turn_number == 1:
			ice_energy = ICECREAM_ENERGY
			state.energy += ice_energy
			extra_draw += ICECREAM_DRAW
			_log("冰淇淋与汽水：第 1 回合额外 +%d 费用、多抽 %d 张"
				%[ICECREAM_ENERGY, ICECREAM_DRAW])
			action.emit("icecream", {"text": ICECREAM_LINE, 
				"energy": ICECREAM_ENERGY, "draw": ICECREAM_DRAW})

		# R794 巧克力工厂（9271）：场上每座「我方回合开始 +1 费用并抽 1 张」。
		# 费用在这里并入发放（与鸭翼 / 鸭语耳环同一条 state.energy 口），抽牌排在
		# 常规抽牌之后（`_choco_factory_draw`）。事件专属卡，敌方拿不到 → 不写对称侧。
		var factory_energy := _choco_factory_energy()
		if factory_energy > 0:
			state.energy += factory_energy

		# R446 烟斗（6055）：「下一场战斗的第一回合 +1 费 / 多抽 1 张 / 失去 1 点生命」。
		# 「点着」状态跨战斗存在 `RunState.pipe_ready`，用掉即熄灭（`pipe_claim()` 取走），
		# 之后只有路过篝火才重新点着 —— 所以这里**不能**只判 `turn_number == 1`。
		# ⚠️ 嵌套而不是写成一长行：GDScript 的续行反斜杠落在 CRLF 上不稳，别用。
		if self_relics.has(PIPE_RELIC_ID) and turn_number == 1:
			if RunState.pipe_claim():
				state.energy += PIPE_ENERGY
				extra_draw += PIPE_DRAW
				# 「失去 1 点生命」按项目惯例**至少留 1 点**（同「挣扎」的闸门），
				# 不做成能在第一回合把自己开局送走的东西。
				var pipe_cost:= 0
				if state.hp_self > PIPE_HP_COST:
					pipe_cost = PIPE_HP_COST
					state.hp_self -= PIPE_HP_COST
				_log("烟斗：第 1 回合费用 +%d、多抽 %d 张、失去 %d 点生命"
						% [PIPE_ENERGY, PIPE_DRAW, pipe_cost])
				action.emit("relic", {"id": PIPE_RELIC_ID,
						"text": "烟斗：首回合费用 +%d / 多抽 %d 张 / 失去 %d 生命"
								% [PIPE_ENERGY, PIPE_DRAW, pipe_cost]})


		# R458 咒缚（6058）：**每场战斗的第一张卡 -3 费** —— 每个我方回合开始刷一次「本场」
		# 判据（`turn_number == 1` 才是这一场的第一回合）。用掉后由 `_note_card_played`
		# 置 false，所以减费额度**跨回合保留**（第一回合没出牌，第二回合仍然是「第一张」）。
		# ⚠️ 与烟斗 6055 别混：烟斗是「首回合限定的 +1 费」，咒缚是「首张牌 -3 费 + 那卡涨价」。
		if self_relics.has(CURSE_BIND_RELIC_ID) and turn_number == 1:
			state.curse_free = true
			_log("咒缚：本场战斗的第一张卡费用 -%d" % CURSE_DISCOUNT)

		# 勇气徽章（6031，R245 / R372）：精英战与 Boss 战**都只在首回合**额外 +1 费用。
		# 「哪一场算精英 / Boss」由 battle_scene 写入 `battle_kind`，引擎只看这个字段。
		if self_relics.has(COURAGE_RELIC_ID):
			var brave_span:= 0
			if battle_kind == "elite" or battle_kind == "boss":
				brave_span = COURAGE_TURNS
			if brave_span > 0 and turn_number <= brave_span:
				state.energy += 1
				_log("勇气徽章：%s首回合，费用 +1"
						% ("精英战" if battle_kind == "elite" else "Boss 战"))

		# 兼修（6033，R246）：我方每回合额外 +1 费用（不分战斗类型）。
		if self_relics.has(VERSATILE_RELIC_ID):
			state.energy += 1
			_log("兼修：本回合费用 +1")
		# 水晶骰子（6040，R311）：前 X 回合每回合 +1 费（X = 开场掷出的点数）。
		# ⚠️ 判据只看 `dice_energy_turns`（开局已按「持有道具 + ? 房」定好），
		#    这里不再复查道具 —— 中途丢掉道具不该让「已经骰出来的回合数」消失。
		if dice_energy_turns > 0 and turn_number <= dice_energy_turns:
			state.energy += DICE_ENERGY
			_log("水晶骰子：第 %d/%d 回合，费用 +%d"
					% [turn_number, dice_energy_turns, DICE_ENERGY])

		var whisper_txt:= ""
		if self_relics.has(6010):
			match rng.randi_range(0, 2):
				0:
					state.energy += 1
					whisper_txt = "本回合费用 +1"
				1:
					turn_dmg_bonus = 1
					whisper_txt = "本回合造成的伤害 +1"
				_:
					extra_draw += 1
					whisper_txt = "本回合多抽 1 张卡"
			_log("鸭之低语：%s" % whisper_txt)
			action.emit("whisper", {"text": whisper_txt})
		# R315 爆米花：上回合攒下的「没用技能打敌人」奖励 → 本回合多抽（只发一次）。
		if popcorn_draw > 0:
			extra_draw += popcorn_draw
			var pc_draw := popcorn_draw
			popcorn_draw = 0
			_log("爆米花：上回合没用技能指向敌人 → 本回合多抽 %d 张" % pc_draw)
			action.emit("popcorn", {"draw": pc_draw, "side": SIDE_SELF})
		# 负重减轻（8066，R201）/ 播种（9289，R873）/ Do（9277）：上回合记下的额外抽牌，
		# **只在本回合发放一次**。R873 起日志改中性措辞 —— 这条口是三个来源共用的，
		# 写死「负重减轻」会把播种 / Do 的抽牌记到负重减轻头上。
		if state.self_next_draw > 0:
			extra_draw += state.self_next_draw
			var lighten_draw := state.self_next_draw
			state.self_next_draw = 0
			_log("上回合结转：本回合多抽 %d 张卡" % lighten_draw)
			action.emit("lighten_draw", {"draw": lighten_draw, "side": SIDE_SELF})
		if turn_number == 1:
			_ensure_opening_enchanted()      # R229「起手」附魔：同样第 1 回合必定抽到
		# R781：玩家抽卡数走 `RunState.hand_draw_per_turn()`（基础 5 + 每日修饰 `draw`，下限 1）。
		# 敌方抽卡仍读 `FieldState.HAND_DRAW_PER_TURN`——修饰只针对玩家。
		var drawn := _draw_many(RunState.hand_draw_per_turn() + extra_draw)
		# R984 加速齿轮（6104）：基础抽牌**之后**多抽 2 张，之后随机让一张没「次元」的手牌获得它。
		# 放在鸭语耳环自动出牌之前 —— 先摸到手，再让自动出牌去挑。
		_gear_tick()
		var earring_autoplayed := 0
		if self_relics.has(EARRING_RELIC_ID) and turn_number == 1:
			# R285：第 1 回合**正常抽牌之后**，再开始自动出牌。
			# 自动出牌从左到右扫描手牌，跳过无法打出的牌，循环直到打不出或达到上限。
			if autoplay_stepwise:
				begin_earring_autoplay()
			else:
				earring_autoplayed = _autoplay_from_deck()
				_log("鸭语耳环：第 1 回合自动出牌 %d 张" % earring_autoplayed)
		# 无尽黑暗 9114（R70 改）：抽牌之后**开选牌面板**，玩家选 1 张手牌弃掉
		# → 之后才给 2 点费用（费用在 endless_pick 里加，不在这里）。
		# 放在抽牌分支**之后**，这样「鸭语耳环自动出牌」那条分支也会照常触发。
		if _zone_has(state.effects, ENDLESS_DARK_TRAIT):
			_endless_dark(SIDE_SELF)
		_claw_tick()   # R766 猴爪：前三个回合各发一张外来卡 + 一张「懊悔」进卡组
		_improv_tick()  # R872 即兴演奏：接下来两个回合开始各塞一张随机音符
		_melt_ice_walls(SIDE_SELF)
		_clear_fire_walls(SIDE_SELF)
		_wisdom_surge()
		_endless_blessing()
		_echo_tick(SIDE_SELF)            # 幽深回响 9002（R688）：效果区几张就打几下
		_seed_tick(SIDE_SELF)            # 种子 9248（R689）：回合开始破坏几张种子、各换 1 费 / 1 张卡
		_seal_tick()                     # R839 大蒜：封锁格倒计时（我方回合开始 -1）
		_action_growth_tick(SIDE_SELF)   # R161：先推进成长计数，再刷新 acts_left
		_haste_pick_tick(SIDE_SELF)      # R479 哈气：第 3/5/7 回合挑一个单位永久双动（必须在 reset 之前）
		state.reset_units(SIDE_SELF)
		_mark_clamp(SIDE_SELF)   # R562 标记：不再按回合成长，只把旧档残留的数值钳回 +1
		state.harvest_hits = 0   # R505 恐惧收割：计数只活在「一个回合内」
		_arm_debuffs(SIDE_SELF)
		# ── ① 回合开始的**成长**先结算 ──
		_apply_growth(SIDE_SELF)
		_night_growth(SIDE_SELF)
		_mage_growth(SIDE_SELF)
		_familiar_growth(SIDE_SELF)   # 使魔之力 9115：回合开始使魔鸭子 +1
		_apply_mech_growth(SIDE_SELF)
		_asclepius_armor_tick(SIDE_SELF)   # R162：护甲积攒结算
		_hecaton_armor_tick(SIDE_SELF)     # R778 量产型赫卡同克瑞斯 9133：给其他友军 +10 护甲
		_mass_asclepius_tick(SIDE_SELF)   # R451 量产型阿斯克勒庇厄斯 9207：已有护甲则 +1 攻，再 +10 护甲
		# ── ② R122：**召唤**排在成长之后 ──
		# 「回合开始成长」算的是**这一刻已在场**的单位；刚召唤出来的单位这一回合才上场，
		# 成长结算时它还不存在 → 它不该吃到本回合的这一口（用户：召唤的使魔
		# 「享受了效果卡的加攻」）。放在成长之后，它从**下一回合**起才加入成长。
		# R966：鸭子巫师 9008 已从回合开始挪走（召唤改成**代替行动**，见 `_wizard_duck_act`），
		# 这里只剩效果卡的召唤。
		_effect_summons(SIDE_SELF)
		_assembly_tick(SIDE_SELF)     # 流水线装配 9147（R219，对称保留）
		_emergency_call()             # R356 紧急呼叫 9203：**玩家**回合开始 → 启示者身边召唤量产型
		_air_raid_mark(SIDE_SELF)     # R451 空袭 9209：玩家回合开始随机标记 5 格
		_laser_aim_mark(SIDE_SELF)    # R722 激光巨炮 9241：玩家回合开始定下这轮打哪两列
		_demon_summon(SIDE_SELF)      # 恶魔使魔 9117：每 2 回合随机空格召唤使魔鸭子
		_auto_upgrade(SIDE_SELF)          # 自主升级 8045（R95）：回合开始随机改造抽牌堆 1 张
		_breach_tick(SIDE_SELF)           # R231 破绽：己方俄倪厄往对方卡组塞诅咒（对称保留）
		_dragon_breath(SIDE_SELF)
		_heal_aura(SIDE_SELF)
		_kiln_hatch(SIDE_SELF)
		_clockwork_summon(SIDE_SELF)
		_latent_turn_draw(SIDE_SELF)
		_shadow_split_draw(SIDE_SELF)   # 分裂之影 8067（R217）
		_choco_factory_draw()             # 巧克力工厂 9271（R794）：费用在上面发过，这里只管抽
		_glowgrass_supply(SIDE_SELF)
		_rebirth_tick(SIDE_SELF)          # 新生 9148（R222）：抽牌之后，选一张手卡消失
		_creation_tick(SIDE_SELF)         # 创意 8070（R271）：抽牌之后，选一张手卡随机变形
		_surprise_tick(SIDE_SELF)         # 惊喜运单 8079（R331）：抽牌之后，选一张卡组卡变形
		_ghost_self_destruct(SIDE_SELF)
		_assassin_summon(SIDE_SELF)
		_refresh_dark_lord(SIDE_SELF)
		_refresh_hecaton(SIDE_SELF)
		_lonely_mass_helios(SIDE_SELF)   # R969 量产型赫利俄斯：场上没有其他盟友 → 死亡
		if over:
			return   # R993：自毁把对方清场 = 当场判胜，后半段回合流程不该再跑
		_refresh_mnemosyne()           # R271 谟涅摩叙涅：按改造层数重算敌方力量减益
		_refresh_night_owl()           # R270 夜鸭：按本回合奇偶刷新「惧光」
		_run_battlecries(SIDE_SELF)
		# R810 太阳指环（6082）：**每场战斗一次**，对所有敌方单位 3 点伤害（R812 由每回合改来）。
		# 放在召唤 / 成长 / 战吼之后 = 「这一拍已经站在台上的敌人才吃」；
		# 也保证回合头那条总日志之前场内已经稳定（被打死的不会在日志里还挂着）。
		# ⚠️ 打完可能把战斗直接结束 → 立刻 `return`，别让后面的回合头日志写一场已结束的仗。
		_sun_ring_tick()
		if over:
			return
		# R844 鸭子闹钟：排在召唤 / 成长 / 战吼之后，这一刻在场的全体敌人都吃。
		# 若 33 伤直接清场，和太阳指环一样立刻收尾，不再写一条已结束战斗的回合头。
		_duck_alarm_tick()
		if over:
			return
		_log("── 我方第 %d 回合：费用重置为 %d%s%s%s%s%s%s%s%s（共 %d），抽 %d 张" % [
			turn_number, FieldState.ENERGY_PER_TURN,
			"（+%d 鸭翼）" % bonus_energy if bonus_energy > 0 else "",
			"（+%d 鸭语耳环）" % earring_energy if earring_energy > 0 else "",
			"（+%d 冰淇淋）" % ice_energy if ice_energy > 0 else "",
			"（+%d 上回合结转）" % transfer_energy if transfer_energy > 0 else "",
			"（无尽黑暗：待选弃牌）" if endless_pending else "",
			"（鸭之低语：%s）" % whisper_txt if whisper_txt != "" else "",
			"，耳环自动出 %d 张" % earring_autoplayed if earring_autoplayed > 0 else "",
			"（+%d 巧克力工厂）" % factory_energy if factory_energy > 0 else "",
			state.energy, drawn])
	else:
		opp_turns += 1
		state.opp_turn_no = opp_turns       # 哈气前置判定用
		state.opp_card_plays = 0
		state.opp_energy_spent = 0   # 暗影之刃 9111：对称保留
		state.opp_energy = FieldState.ENERGY_PER_TURN
		# 上回合结转（活力转移 9110 / 播种 9289）：对称保留（敌方正常拿不到这张卡）
		var opp_transfer := state.opp_next_energy
		if opp_transfer > 0:
			state.opp_energy += opp_transfer
			state.opp_next_energy = 0
			_log("上回合结转（对方）：费用 +%d" % opp_transfer)
			action.emit("vitality", {"energy": opp_transfer, "side": SIDE_OPPONENT})
		_assemble_opponent_draw(FieldState.HAND_DRAW_PER_TURN)
		state.opp_deck_count = maxi(0, state.opp_deck_count - FieldState.HAND_DRAW_PER_TURN)
		# 无尽黑暗 9114：对称保留（敌方没有真实手牌 → 只结算费用那半边）
		if _zone_has(state.enemy_effects, ENDLESS_DARK_TRAIT):
			_endless_dark(SIDE_OPPONENT)
		_melt_ice_walls(SIDE_OPPONENT)
		_clear_fire_walls(SIDE_OPPONENT)
		_echo_tick(SIDE_OPPONENT)        # 幽深回响 9002（R688，对称保留）
		_seed_tick(SIDE_OPPONENT)        # 种子 9248（R689，对称保留：敌方无真实手牌 → 记卡组 +1）
		# R663：毒瓶与毒沼统一中毒口径（_apply_poison / _poison_tick），
		# 都在所属方回合结束结算；这里不再单开「敌人回合开始」通道。
		_action_growth_tick(SIDE_OPPONENT)   # R161：先推进成长计数，再刷新 acts_left
		_egg_pitcher_tick(SIDE_OPPONENT)   # R856 鸭蛋投手：无蛋形态每回合力量 +3
		_haste_pick_tick(SIDE_OPPONENT)      # R479 哈气：第 3/5/7 回合挑一个单位永久双动（必须在 reset 之前）
		state.reset_units(SIDE_OPPONENT)
		_arm_debuffs(SIDE_OPPONENT)
		# ── ① 成长先结算 ──
		_apply_growth(SIDE_OPPONENT)
		_night_growth(SIDE_OPPONENT)
		_mage_growth(SIDE_OPPONENT)
		_familiar_growth(SIDE_OPPONENT)   # 使魔之力 9115：回合开始使魔鸭子 +1
		_apply_mech_growth(SIDE_OPPONENT)
		_asclepius_armor_tick(SIDE_OPPONENT)   # R162：护甲积攒结算
		_hecaton_armor_tick(SIDE_OPPONENT)     # R778 9133 铸甲
		_mass_asclepius_tick(SIDE_OPPONENT)   # R451 量产型阿斯克勒庇厄斯 9207
		# ── ② R122：召唤排在成长之后（同我方；9008 已改「代替行动」，R966）──
		_effect_summons(SIDE_OPPONENT)
		_assembly_tick(SIDE_OPPONENT)   # 流水线装配 9147（R219）
		_demon_summon(SIDE_OPPONENT)   # 恶魔使魔 9117：回合开始随机空格召唤使魔鸭子
		_auto_upgrade(SIDE_OPPONENT)      # 对称保留（敌方正常拿不到这张卡）
		_scavenger_tick(SIDE_OPPONENT)    # R228 拾荒者 9151：回合开始改造一个友方单位
		_breach_tick(SIDE_OPPONENT)        # R231 破绽：俄倪厄 9132 / 量产型 9131 往我方卡组塞诅咒
		_loader_tick(SIDE_OPPONENT)        # R758 负载增量员 9262：往我方牌库塞「攻击」+「木栅栏」
		_dragon_breath(SIDE_OPPONENT)
		_heal_aura(SIDE_OPPONENT)
		_kiln_hatch(SIDE_OPPONENT)
		_clockwork_summon(SIDE_OPPONENT)
		_latent_turn_draw(SIDE_OPPONENT)
		_shadow_split_draw(SIDE_OPPONENT)   # 分裂之影 8067（R217，对称保留）
		_glowgrass_supply(SIDE_OPPONENT)
		_rebirth_tick(SIDE_OPPONENT)      # 新生 9148（R222，对称保留：敌方无真实手牌）
		_ghost_self_destruct(SIDE_OPPONENT)
		_assassin_summon(SIDE_OPPONENT)
		_cannon_fire(SIDE_OPPONENT)   # R158 充能巨炮 9139：己方回合开始随机破坏一个我方单位
		_defector_hunt_fire(SIDE_OPPONENT)   # R525 塔基尼-γ 猎杀（空场改为直击 HP）
		_naval_gun(SIDE_OPPONENT)     # R356 舰炮 9201：阶段 1，每回合随机轰击一列
		_air_raid_fire(SIDE_OPPONENT)   # R451 空袭 9209：敌方行动前砸标记格（只打玩家单位）
		_revelator_phase_tick(SIDE_OPPONENT)   # R356 阶段 1「自身效果」：每个回合力量 +1
		# R541 普罗诺亚之影：**先**让已在场的炮击构装体给友军 +1 攻，**再**按玩家上回合的
		# 出牌类型召唤 / 变形 —— 与「回合开始成长排在召唤之前」同一口径，
		# 因此刚召唤出来的炮击构装体当回合不吃自己那一口。
		_siege_construct_tick(SIDE_OPPONENT)
		_pronoia_morph(SIDE_OPPONENT)
		_refresh_dark_lord(SIDE_OPPONENT)
		_refresh_hecaton(SIDE_OPPONENT)
		_lonely_mass_helios(SIDE_OPPONENT)   # R969 同上（对称）
		if over:
			return   # R993：同上（对称）
		_refresh_mnemosyne()           # R271 谟涅摩叙涅：对称保留（敌方正常拿不到）
		_refresh_night_owl()           # R270 夜鸭：奇数回合「惧光」（与上一行同回合内一致）
		_run_battlecries(SIDE_OPPONENT)
		_log("── 对手回合开始：费用 %d（上回合结束已清零，本回合重新发放基础费用），手牌 +%d" % [
			FieldState.ENERGY_PER_TURN, FieldState.HAND_DRAW_PER_TURN])

	_assemble_tick(side, "turn_start")
	# R572：卡自带的「回合开始时，组合一张卡」（拼装工厂 9247）—— 排在组合时机结算之后，
	# 与「回合开始成长先于召唤」的既有口径一致：场上已有的工事这一拍就生效。
	_combo_tick(side, "turn_start")


func enable_enemy_effects(cards: Array[CardData]) -> void :
	for c in cards:
		state.enemy_effects.append(c)
	if state.enemy_effects.is_empty():
		return
	var names: Array[String] = []
	for c: CardData in state.enemy_effects:
		names.append(c.card_name)
	_log("对方开局启用效果卡：%s（持续生效中）" % "、".join(names))


	# R952：带成长周期的效果卡（齿轮升腾 9049）**开战额外 +1 力量** ——
	#   成长频率减半后的补偿；之后每 `growth_period` 回合再 +value（见 `_apply_growth`）。
	# R1086：鸭子之力 9013 置 growth_open_bonus=false，不再给这份开场 +1。
	var has_slow_growth:= false
	for c: CardData in state.enemy_effects:
		if c.growth_period > 1 and c.growth_open_bonus:
			has_slow_growth = true
			break
	if has_slow_growth:
		var seeded:= 0
		for cell: Vector2i in state.board:
			var p: Placement = state.board[cell]
			if p.owner == SIDE_OPPONENT:
				p.atk_buff += 1
				seeded += 1
		if seeded > 0:
			_log("成长加速：开战 %d 个敌方单位力量 +1" % seeded)


	state.apply_extra_actions(SIDE_OPPONENT)
	# R111 暗影召唤：「战斗开始时」那一半的召唤（另一半点在敌方回合开始里）。
	_assassin_summon(SIDE_OPPONENT, true)
	_frost_ward_check(SIDE_OPPONENT)   # R464 寒霜结界：只是力量成长的「可见说明」，这里只做自检
	_refresh_dark_lord(SIDE_OPPONENT)
	_refresh_hecaton(SIDE_OPPONENT)
	_refresh_mnemosyne()               # R271 谟涅摩叙涅：开局先算一次
	_refresh_night_owl()               # R270 夜鸭：开局先按当前回合数定一次


func _spring_tick() -> void:
	## 泉水（6035，R307）：我方**后排**（最后一行）的单位每回合开始回复 4 点生命。
	## ⚠️ 上限 = `p.card.health`（与「自我修复 / 回血」同一个口径，含改造加的血）。
	if not self_relics.has(SPRING_RELIC_ID):
		return
	var back_row: int = FieldState.BOARD_ROWS - 1
	for col in FieldState.BOARD_COLS:
		var p: Placement = state.unit_at(Vector2i(back_row, col))
		if p == null or p.owner != SIDE_SELF:
			continue
		if p.health >= p.card.health:
			continue
		var before: int = p.health
		p.health = mini(p.card.health, p.health + SPRING_HEAL)
		_log("泉水：%s 回复 %d 点生命（%d → %d）" % [p.card.card_name,
				p.health - before, before, p.health])
		action.emit("self_heal", {"healed": p.health - before, "hp": state.hp_self})
	_check_game_over()


func _apply_growth(side: String) -> void :


	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var inc:= 0
	var period:= 1
	for c: CardData in zone:
		if c.traits.has("成长"):
			inc = maxi(inc, c.value)
			period = maxi(period, c.growth_period)
	if inc <= 0:
		return
	# R952：周期成长（鸭子之力 9013）—— 只在第 2 / 4 / 6 … 回合触发；
	#   R1086：9013 已取消第 1 回合开场 +1（9049 仍由 `enable_enemy_effects` 开场 +1）。
	if period > 1:
		var tick:= turn_number if side == SIDE_SELF else opp_turns
		if tick <= 0 or tick % period != 0:
			return
	var boosted:= 0
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p.owner == side and p.atk_buff < GROW_CAP:
			p.atk_buff = mini(p.atk_buff + inc, GROW_CAP)
			boosted += 1
	if boosted > 0:
		_log("%s光环：%d 个友方力量 +%d（战场最高累计 +%d）" % [
			_zone_label(side), boosted, inc, _max_buff(side)])


func _apply_mech_growth(side: String) -> void :


	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var inc:= 0
	var src:= "机械成长"
	var period:= 1
	for c: CardData in zone:
		if c.traits.has(MECH_GROW_TRAIT) and c.value > inc:
			inc = c.value
			src = c.card_name
			period = maxi(1, c.growth_period)
	if inc <= 0:
		return
	# R952：齿轮升腾 9049 改成每 2 回合一次（开场 +1 见 `enable_enemy_effects`）。
	if period > 1:
		var tick:= turn_number if side == SIDE_SELF else opp_turns
		if tick <= 0 or tick % period != 0:
			return
	var boosted:= 0
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p.owner == side:
			p.atk_buff += inc
			boosted += 1
	if boosted > 0:
		_log("%s：%d 个友方力量 +%d（永久，无上限）" % [src, boosted, inc])


func _familiar_growth(side: String) -> void :
	## 使魔之力（9115，R60）：**效果区**里有「使魔成长」时，回合开始使本方
	## 带「使魔」trait 的单位力量 +c.value（永久累计，无上限）。
	## 与 _apply_mech_growth 的差别：只给「使魔」，且走效果区（新卡不叠加，
	## 取value 最大的一张）而不是给全部友方。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var inc:= 0
	var src:= "使魔成长"
	for c: CardData in zone:
		if c.traits.has(FAMILIAR_GROW_TRAIT) and c.value > inc:
			inc = c.value
			src = c.card_name
	if inc <= 0:
		return
	# 复用「回合开始永久成长」唯一入口，按「使魔」trait 过滤
	var boosted:= _turn_growth(side, FAMILIAR_TRAIT, "familiar_grow", inc, false)
	if boosted > 0:
		_log("%s：%d 个使魔力量 +%d（永久，无上限）" % [src, boosted, inc])


func _demon_summon(side: String) -> void :
	## 恶魔使魔（9117，R63 / R70 改）第二条：效果区里有「恶魔召唤」trait 时，
	## **每 DEMON_SUMMON_EVERY 回合**（R70 起 2 回合）在一个**随机空格**上召唤一只使魔鸭子。
	##空格范围 = 整块战场（6 行 × 3 列）里没被占的格子，**排除对方后排行**
	##（=玩家后排除我方后排）—— 与单位移动的禁区同一条规则（forbidden_row_for）。
	## 随机走引擎 rng → 回放同种子可复现；效果区多张不叠加（只召唤一只）。
	## **回合计数口径**：**双方各自数自己的回合**（我方 turn_number / 敌方 opp_turns）——
	## ① 不能用 turn_total（双方各 +1 一起数）：那样「每 2 回合」实际只隔 1 个我方回合；
	## ② **两侧都要判**（别只判 SIDE_SELF）：这张卡是**敌方**关卡效果，走
	##    enemy_effects → `_demon_summon(SIDE_OPPONENT)`，只判我方等于改动完全没生效。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	if not _zone_has(zone, DEMON_SUMMON_TRAIT):
		return
	var side_turn: int = turn_number if side == SIDE_SELF else opp_turns
	if side_turn % DEMON_SUMMON_EVERY != 0:
		return   # 不是召唤回合（成长照常，见 _familiar_growth）
	var spot:= _random_free_board_cell(side)
	if spot == Vector2i(-1, -1):
		_log("恶魔使魔：场上没有可用空格（已排除对方后排），本回合未召唤")
		return
	var repo:= CardRepo.load_json()
	var card: CardData = repo.get_card(FAMILIAR_DUCK_ID)
	if card == null:
		card = _fallback_familiar()
	# 召唤物用独立副本：避免与库内实例共享（后续谁给它挂减费/状态不会串到别处）
	var copy:= CardData.from_dict(card.to_dict())
	var summoned:= state.place(copy, spot, side, true)
	_log("恶魔使魔：召唤了一只使魔鸭子（%s）" % spot)
	action.emit("demon_summon", {"cell": spot, "card": copy, "side": side})
	_on_ally_entered(summoned, side)


func _random_free_board_cell(side: String) -> Vector2i:
	## 整块战场上随机取一个**空格**，但跳过 forbidden_row_for(side) 那一行
	## （敌方召唤 = 跳过玩家后排；我方召唤 = 跳过敌方后排）。
	var banned:= forbidden_row_for(side)
	var free: Array[Vector2i] = []
	for r in FieldState.BOARD_ROWS:
		if r == banned:
			continue
		for col in FieldState.BOARD_COLS:
			var c:= Vector2i(r, col)
			# R839 大蒜：封锁格不是「空格」—— 召唤物落上去会被 `place` 拒绝，白丢一次。
			if not state.board.has(c) and not state.is_cell_sealed(c):
				free.append(c)
	if free.is_empty():
		return Vector2i(-1, -1)
	return free[rng.randi_range(0, free.size() - 1)]


func _zone_label(side: String) -> String:
	return "鸭子之力" if side == SIDE_OPPONENT else "成长"


func _effect_summons(side: String) -> void :


	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var interval:= 0
	for c: CardData in zone:
		if c.traits.has("召唤"):
			interval = maxi(interval, c.value)
	if interval <= 0:
		return
	var tick:= turn_number if side == SIDE_SELF else opp_turns
	if tick % interval != 0:
		return
	var repo:= CardRepo.load_json()
	var card: CardData = repo.get_card(9001)
	if card == null:
		card = _fallback_knight()
	var spot:= _random_free_half_cell(side)
	if spot == Vector2i(-1, -1):
		_log("效果卡：己方半场已满，无法召唤鸭子骑士")
		return
	var summoned:= state.place(card, spot, side, true)
	_log("效果卡（每 %d 回合）召唤了鸭子骑士（%s）" % [interval, spot])
	action.emit("place", {"cell": spot, "card": card, "side": side})
	_on_ally_entered(summoned, side)


func _assembly_tick(side: String) -> void :
	## 流水线装配（9147，R219「量产流水线」效果卡）：**每过 3 回合**（该方自己的回合计数
	## % 卡面 `value`），从 `ASSEMBLY_POOL`（量产型俄倪厄 9131 / 量产型赫利俄斯 9137）里
	## **随机挑一个**，召唤到己方半场空格。
	## ⚠️ 与「鸭子号角 9015」的 `_effect_summons` 是**两条独立的口**：
	##    那个固定召唤鸭子骑士，这个要二选一；共用同一套计数口径（双方各数自己的回合）。
	## ⚠️ 半场满 → 本回合不产出（只打日志），不补发、不转伤害。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var interval:= 0
	for c: CardData in zone:
		if c.traits.has(ASSEMBLY_TRAIT):
			interval = maxi(interval, maxi(1, c.value))
	if interval <= 0:
		return
	var tick:= turn_number if side == SIDE_SELF else opp_turns
	if tick <= 0 or tick % interval != 0:
		return
	var repo:= CardRepo.load_json()
	var pick: int = int(ASSEMBLY_POOL[rng.randi_range(0, ASSEMBLY_POOL.size() - 1)])
	var proto: CardData = repo.get_card(pick)
	if proto == null:
		_log("流水线装配失败：卡牌库里没有 id=%d" % pick)
		return
	var spot:= _random_free_half_cell(side)
	if spot == Vector2i(-1, -1):
		_log("流水线装配：己方半场已满，本回合不产出")
		return
	var copy:= CardData.from_dict(proto.to_dict())   # 独立副本：不与卡库实例共享
	var spawned:= state.place(copy, spot, side, true)
	_log("流水线装配（每 %d 回合）：产出 %s（%s）" % [interval, copy.card_name, spot])
	action.emit("assembly_summon", {"cell": spot, "card": copy, "side": side})
	if spawned != null:
		_on_ally_entered(spawned, side)


func _random_free_half_cell(side: String) -> Vector2i:
	var rows:= range(FieldState.OPPONENT_ROWS) if side == SIDE_OPPONENT\
	else range(FieldState.OPPONENT_ROWS, FieldState.BOARD_ROWS)
	var free: Array[Vector2i] = []
	for r: int in rows:
		for col in FieldState.BOARD_COLS:
			var c:= Vector2i(r, col)
			# R839 大蒜：封锁格不算空格（与 `_random_free_board_cell` 同一口径）。
			if not state.board.has(c) and not state.is_cell_sealed(c):
				free.append(c)
	if free.is_empty():
		return Vector2i(-1, -1)
	return free[rng.randi_range(0, free.size() - 1)]


func _fallback_knight() -> CardData:
	var c:= CardData.new()
	c.id = 9001
	c.card_name = "鸭子骑士"
	c.kind = "盟友"
	c.cost = 6
	c.power = 5
	c.health = 30
	c.attack_range = 1
	c.move_speed = 2
	return c


func _dragon_breath(side: String) -> void :


	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var breath:= 5 + _turn_dmg_bonus(side)
	for cell: Vector2i in state.board.keys().duplicate():
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != side or p.card.id != 9014:
			continue
		var targets: Array[Vector2i] = []
		for c2: Vector2i in state.board:
			if state.board[c2].owner == foe:
				targets.append(c2)
		# R288：先让玩家看见「是这条龙在动」—— 吐息原来只有一行日志 + 数字变化
		_fx_pulse(cell, p.card, "龙息")
		if targets.is_empty():
			_log("远古虚骨龙吐息：敌方玩家 -%d" % breath)
			_damage_player(foe, breath, "龙息")
		else:
			var t: Vector2i = targets[rng.randi_range(0, targets.size() - 1)]
			var q: Placement = state.unit_at(t)
			var dealt:= _hit_unit(q, breath, "龙息")
			_log("远古虚骨龙吐息：%s -%d（剩余 %d）" % [
				q.card.card_name, dealt, maxi(0, q.health)])
			if q.health <= 0:
				_destroy_dead()


func _cannon_fire(side: String) -> void :
	## 充能巨炮（9139，R158 敌人效果卡）：**己方每个回合开始时**，随机破坏
	## **一个敌方单位**（从持有效果卡那方看 = 对方单位）。
	##   * 目标池 = 对方场上**所有**单位（含工事），走引擎 `rng` → 回放同种子可复现；
	##   * 破坏走唯一口 `_destroy`（离场记账 / 死亡 / 击杀记功与别处完全一致），
	##     不在这里另起一套删除；
	##   * 没有目标 → 静默跳过（只打一行日志），**不会**转而伤害对方 HP ——
	##     卡面写的是「破坏一个单位」，没有单位就是空响。
	## ⚠️ 一次破坏几个由卡面 `value` 决定（默认 1，取效果区里最大值，不叠加）。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var shots:= 0
	for c: CardData in zone:
		if c.traits.has(CANNON_TRAIT):
			shots = maxi(shots, maxi(1, c.value))
	if shots <= 0:
		return
	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	for _shot in range(shots):
		if over:
			return   # 上一炮已经打出胜负，别再往已结束的战场开火
		var targets: Array[Vector2i] = []
		for cell: Vector2i in state.board:
			if state.board[cell].owner == foe:
				targets.append(cell)
		if targets.is_empty():
			_log("充能巨炮：对方场上没有单位，本回合空响")
			return
		var t: Vector2i = targets[rng.randi_range(0, targets.size() - 1)]
		var q: Placement = state.unit_at(t)
		_log("充能巨炮：破坏 %s（%s）" % [q.card.card_name, t])
		action.emit("cannon_fire", {"cell": t, "card": q.card, "side": foe})
		_destroy(t)


# ------------------------------------------------------------ R525 叛逃机械（第二层 Boss）
# 三只机械的「己方单位死亡时」成长线，唯一命中点 = `_destroy()` → `_defector_ally_died()`。
# 判据是**死者归属**（必须是我方单位被破坏），不是「谁在场」—— 玩家自己减员不该喂敌方。
const DEFECTOR_DOUBLE_TRAIT := "阵亡双动"   # 巴兰-α 9237：同伴阵亡 → 永久「一回合行动两次」
const DEFECTOR_BOOST_TRAIT := "阵亡机动"    # 安西-β 9238：同伴阵亡 → 攻程 / 移速 +1（不可叠加）
const DEFECTOR_HUNT_TRAIT := "阵亡猎杀"     # 塔基尼-γ 9239：同伴阵亡 → 获得「猎杀」
const DEFECTOR_HUNT_DMG := 10              # 「猎杀」空场时改为直击玩家 HP 的伤害
const WANTED_TRAIT := "通缉"               # 通缉令 9240（敌方效果卡）
const WANTED_TURN := 12                    # 敌方第 12 个回合结束时持卡方自毁


func _defector_ally_died(dead: Placement) -> void :
	## 「叛逃机械」三只机械「己方单位死亡时」的**唯一分派口**（R525），由 `_destroy()` 调用。
	## ⚠️ 判据是**死者归属**（必须是我方单位被破坏）—— 玩家自己减员不该喂敌方成长。
	## ⚠️ 调用点在 `_destroy()` 的 `state.board.erase(cell)` **之后**：死去的那只已经离场，
	##    所以它不会给自己上 buff（卡面「己方单位」= 同伴，不含自己）。
	## 三只的增益都**只给一次**：巴兰 `haste_double` 天然幂等；安西用字段非零判；
	## 塔基尼用 `defector_hunt` 判。
	if dead == null or dead.card == null or dead.owner != SIDE_OPPONENT:
		return
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != SIDE_OPPONENT:
			continue
		if p.card.traits.has(DEFECTOR_DOUBLE_TRAIT) and not p.haste_double:
			p.haste_double = true
			# `haste_double` 是永久字段（哈气 9024 共用同一字段，但那份带 `haste_round` 期限），**本回合**的行动轮数
			# 要立刻补发 —— 否则它得等下一回合，而用户口径是「同伴一死，当回合就该双动」。
			state.grant_actions(p, FieldState.HASTE_ACTIONS)
			_log("巴兰-α：同伴 %s 阵亡 → 获得一回合行动两次" % dead.card.card_name)
			action.emit("defector_awaken", {"cell": cell, "card": p.card,
					"side": SIDE_OPPONENT, "what": "一回合行动两次"})
		if p.card.traits.has(DEFECTOR_BOOST_TRAIT) \
				and p.defector_range == 0 and p.defector_speed == 0:
			p.defector_range = 1
			p.defector_speed = 1
			_log("安西-β：同伴 %s 阵亡 → 攻击距离 / 移动速度 +1（不可叠加）"
					% dead.card.card_name)
			action.emit("defector_awaken", {"cell": cell, "card": p.card,
					"side": SIDE_OPPONENT, "what": "攻程 / 移速 +1"})
		if p.card.traits.has(DEFECTOR_HUNT_TRAIT) and not p.defector_hunt:
			p.defector_hunt = true
			_log("塔基尼-γ：同伴 %s 阵亡 → 获得「猎杀」" % dead.card.card_name)
			action.emit("defector_awaken", {"cell": cell, "card": p.card,
					"side": SIDE_OPPONENT, "what": "猎杀"})


func _defector_hunt_fire(side: String) -> void :
	## 塔基尼-γ「猎杀」（R525）：**己方每个回合开始时**，随机破坏一个敌方单位；
	## 敌方场上一个单位都没有 → 改为直击敌方 HP `DEFECTOR_HUNT_DMG` 点。
	## 这是它区别于充能巨炮 9139 的地方：巨炮空场是空响，猎杀空场照打。
	## 目标走引擎 `rng`（回放同种子可复现），破坏走唯一口 `_destroy`
	##（离场记账 / 死亡 / 击杀记功与别处一致）。
	var hunters:= 0
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p != null and p.owner == side and p.defector_hunt:
			hunters += 1
	if hunters <= 0:
		return
	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	for _i in range(hunters):
		if over:
			return     # 上一枪已经打出胜负，别再往已结束的战场开火
		var targets: Array[Vector2i] = _side_cells(foe)
		if targets.is_empty():
			_log("塔基尼-γ：敌方场上没有单位 → 直击 %s HP %d 点"
					% ["我方" if foe == SIDE_SELF else "敌方", DEFECTOR_HUNT_DMG])
			action.emit("defector_hunt", {"side": foe, "amount": DEFECTOR_HUNT_DMG})
			_damage_player(foe, DEFECTOR_HUNT_DMG, "猎杀")
			_check_game_over()
		else:
			var t: Vector2i = targets[rng.randi_range(0, targets.size() - 1)]
			var q: Placement = state.unit_at(t)
			_log("塔基尼-γ：猎杀破坏 %s（%s）" % [q.card.card_name, t])
			action.emit("defector_hunt", {"side": foe, "cell": t, "card": q.card})
			_destroy(t)


func _wanted_mark(p: Placement, side: String) -> void :
	## 通缉令（9240）第一条（R525）：「敌方场上所有单位获得次元」。
	## 从效果卡自己的视角，「敌方」= **玩家**（与「己方 = 持卡方」同一套写法）。
	## 标记只记在 `Placement.wanted_dimension` 上，**不往卡面烤附魔**：
	## 关卡里的卡可能是 `repo.get_card()` 的共享实例，就地 `add_affix()` 会跨战斗泄漏。
	if p == null or p.card == null or side != SIDE_SELF:
		return
	if p.wanted_dimension:
		return
	if not _zone_has(state.enemy_effects, WANTED_TRAIT):
		return
	p.wanted_dimension = true
	_log("通缉令：%s 被通缉 → 获得「次元」（离场即消失，不进弃牌区）" % p.card.card_name)


func _wanted_tick() -> void :
	## 通缉令（9240）倒数（R525，R526 修口径）：**敌方第 12 个回合结束**时，
	## 持卡方（敌方）场上所有单位自毁。
	## 「第 12 个回合」只数**敌人的回合**（`state.opp_turn_no`），不再取双方较小值 ——
	## 玩家先手走完自己的第 12 个回合时，敌方还只有 11，所以那一刻绝不提前爆；
	## 本口挂在 `end_turn` 收尾，敌方第 12 回合结束时 `opp_turn_no == 12`，正好落点。
	## 自毁同样走 `_destroy`，于是「离场即消失 / 死亡」照常结算；清空之后
	## `_check_game_over()` 按「敌方场上单位全灭」判胜 —— 这就是卡面承诺的
	## 「撑满 12 个回合也能赢」那条路。
	if not _zone_has(state.enemy_effects, WANTED_TRAIT):
		return
	if state.opp_turn_no < WANTED_TURN:
		return
	var cells:= _side_cells(SIDE_OPPONENT)
	if cells.is_empty():
		return
	_log("通缉令：第 %d 个回合结束 —— 敌方场上所有单位自毁" % WANTED_TURN)
	for c: Vector2i in cells:
		if over:
			return
		var p: Placement = state.unit_at(c)
		if p == null:
			continue
		action.emit("wanted_expire", {"cell": c, "card": p.card})
		_destroy(c)
	_check_game_over()


# ------------------------------------------------------------ R356 启示者（第三层 Boss）

func _cell_of_unit(card_id: int) -> Vector2i:
	## 场上第一只 `card_id` 所在格（找不到返回 (-1, -1)）。
	## 启示者只有一只，所以「第一只」就是「那一只」—— 也用作「它还在不在场」的判据
	## （`_check_game_over` 的 `win_on_boss`）。
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p != null and p.card != null and p.card.id == card_id:
			return cell
	return Vector2i(-1, -1)


func _naval_gun(side: String) -> void:
	## 舰炮（9201，R356 启示者阶段 1）：该方**回合开始**时随机挑一列，对那一列里
	## **对方**的全部单位各造成 5 伤；那一列一个目标都没有 → 改为直击对方 HP。
	##   * 候选列只取「有目标」的列 —— 这就是用户口径的「优先有单位的列」；
	##     三列全空才走 HP（而且只打**一次** 5 点，不是三列各一次）。
	##   * 列号走引擎 `rng` → 回放同种子可复现。
	##   * 伤害走 `_hit_unit`（与技能同口径：光环易伤 / 护盾 / 减伤都吃），
	##     结算完统一 `_destroy_dead()`（击杀记功 / 死亡与别处一致）。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var dmg:= 0
	for c: CardData in zone:
		if c.traits.has(NAVAL_GUN_TRAIT):
			dmg = maxi(dmg, maxi(1, c.value))
	if dmg <= 0:
		return
	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var cols: Array[int] = []
	for col in FieldState.BOARD_COLS:
		for cell: Vector2i in state.board:
			if cell.y == col and state.board[cell].owner == foe:
				cols.append(col)
				break
	if cols.is_empty():
		_log("舰炮：整片战场没有目标 → 直击 HP %d" % dmg)
		action.emit("naval_gun", {"col": -1, "damage": dmg, "side": foe})
		_damage_player(foe, dmg, "舰炮")
		return
	var pick: int = cols[rng.randi_range(0, cols.size() - 1)]
	var targets: Array[Vector2i] = []
	for cell2: Vector2i in state.board:
		if cell2.y == pick and state.board[cell2].owner == foe:
			targets.append(cell2)
	targets.sort_custom(func(a: Vector2i, b: Vector2i): return a < b)
	_log("舰炮：轰击第 %d 列（%d 个目标，各 %d）" % [pick + 1, targets.size(), dmg])
	action.emit("naval_gun", {"col": pick, "damage": dmg, "side": foe})
	for t: Vector2i in targets:
		if over or not state.board.has(t):
			continue
		var q: Placement = state.unit_at(t)
		var dealt:= _hit_unit(q, dmg, "舰炮")
		_log("舰炮：%s -%d（剩余 %d）" % [q.card.card_name, dealt, maxi(0, q.health)])
	_destroy_dead()


func _emergency_call() -> void:
	## 紧急呼叫（9203，R356 启示者阶段 3）：**玩家每个回合开始时**，随机召唤一只
	## 「量产型」敌人（`EMERGENCY_POOL`）到敌方半场，**力量 +10**（烤在这份独立副本上）。
	##   * 落点**优先启示者身边**（四方向相邻的空格），身边满了才退到敌方半场随机空格；
	##   * 触发时机是「玩家回合」而卡挂在敌方效果区 → 本函数**不带 side**：固定读
	##     `state.enemy_effects`、固定召唤给 SIDE_OPPONENT（不假装对称，免得读错效果区）；
	##   * 抽卡与落点都走引擎 `rng` → 回放同种子可复现。
	var has:= false
	for c: CardData in state.enemy_effects:
		if c.traits.has(EMERGENCY_CALL_TRAIT):
			has = true
			break
	if not has or over:
		return
	var repo:= CardRepo.load_json()
	var pick: int = int(EMERGENCY_POOL[rng.randi_range(0, EMERGENCY_POOL.size() - 1)])
	var proto: CardData = repo.get_card(pick)
	if proto == null:
		_log("紧急呼叫失败：卡牌库里没有 id=%d" % pick)
		return
	var spot:= _revelator_free_cell()
	if spot == Vector2i(-1, -1):
		_log("紧急呼叫：敌方半场已满，本回合不召唤")
		return
	var copy:= CardData.from_dict(proto.to_dict())   # 独立副本：+10 力只属于这一只
	copy.power += EMERGENCY_CALL_ATK
	var spawned:= state.place(copy, spot, SIDE_OPPONENT, true)
	_log("紧急呼叫：%s 力量 +%d 入场（%s）" % [copy.card_name, EMERGENCY_CALL_ATK, spot])
	action.emit("emergency_call", {"cell": spot, "card": copy, "side": SIDE_OPPONENT})
	if spawned != null:
		_on_ally_entered(spawned, SIDE_OPPONENT)


func _revelator_free_cell() -> Vector2i:
	## 紧急呼叫的落点：启示者四方向相邻的空格优先（用户口径「优先在启示者身边」），
	## 身边全满 / 启示者不在场 → 退到敌方半场随机空格（`_random_free_half_cell`）。
	var boss_cell:= _cell_of_unit(REVELATOR_ID)
	var near: Array[Vector2i] = []
	if boss_cell.x >= 0:
		for d: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
			var c: Vector2i = boss_cell + d
			if c.x < 0 or c.x >= FieldState.OPPONENT_ROWS \
					or c.y < 0 or c.y >= FieldState.BOARD_COLS:
				continue
			if not state.board.has(c) and not state.is_cell_sealed(c):
				near.append(c)      # R839 大蒜：封锁格不能当召唤落点
	if not near.is_empty():
		return near[rng.randi_range(0, near.size() - 1)]
	return _random_free_half_cell(SIDE_OPPONENT)


func _revelator_phase_tick(side: String) -> void:
	## 启示者阶段 1 的「自身效果：每个回合力量 +1」（R356）。
	## 只在该方**第 1 阶段**生效 —— 卡面写明「自身效果」随阶段更换，转阶之后这条就没了。
	## 走 `atk_buff`：与鸭子骑士 / 齿轮升腾同一条「永久累计、无上限」通道。
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p == null or p.card.id != REVELATOR_ID or p.owner != side:
			continue
		if p.boss_phase != 1:
			continue
		p.atk_buff += REVELATOR_ATK_UP
		_log("启示者：阶段 1 力量 +%d（现 %d）" % [REVELATOR_ATK_UP, p.effective_power()])
		action.emit("revelator_grow", {"cell": cell, "card": p.card, "side": side})


func revelator_gate_hp(max_hp: int, next_phase: int) -> int:
	## 「剩余生命 ≤ 返回值 → 进入 `next_phase` 阶段」的血线（R402 唯一口）。
	## 口径 = 最大生命的 **2/3 / 1/3**：390 血 = 260 / 130（R1091 前 300 血 → 200 / 100），
	## 难度 3 起 ×1.1 的 429 血 = 286 / 143 —— 血量被整体上调时血线跟着走，比例不变。
	## ⚠️ 必须走**整数除法**：别写 `int(max_hp * 2.0 / 3.0)` —— `300 * 2.0 / 3.0` 在浮点里
	##    是 199.99999999999997，`int()` 截断后血线凭空少 1（变成 199，R402 差点踩到）。
	## ⚠️ 取整方向 = **向下**：取「第一次真正 ≤ 2/3」的那一点，除不尽的零头不计。
	var mx:= maxi(1, max_hp)
	if next_phase >= 3:
		return mx / 3
	return (mx * 2) / 3


func _revelator_check_phase(p: Placement) -> void:
	## 「剩余生命降到 2/3、1/3 时各进入下一个阶段」（R356 起；R402 起按**比例**算）：
	## 390 血 → 260 / 130；难度 3 起敌方生命 ×1.1 → 429 血 → 286 / 143（R1091）。
	## **一次大伤害可能连跳两阶**（比如 210 血吃了 120）→ 循环处理，每阶各发一次
	## `boss_phase` 事件（界面排队播，不合并成一条）。
	## ⚠️ 只在**扣血之后**调 —— 两个伤害落地口（`_hit_unit` / `_op_deal_damage`）。
	if p == null or p.card == null or p.card.id != REVELATOR_ID:
		return
	if p.boss_phase <= 0:
		return
	while p.boss_phase < 3 and not over:
		var gate: int = revelator_gate_hp(p.card.health, p.boss_phase + 1)
		if p.health > gate:
			return
		_revelator_enter_phase(p, p.boss_phase + 1)


func _revelator_enter_phase(p: Placement, phase: int) -> void:
	## 转阶段（R356）——用户口径「明确的动画提示 + 重新弹出敌方效果」的引擎侧：
	##   ① 退回后排中间 (0, 1)：原格**有东西就消灭它**（走 `_destroy` 唯一口，
	##      死亡 / 击杀记功 / 离场记账与别处完全一致）；
	##   ② 换掉场上效果卡（舰炮 → 电磁屏障 → 紧急呼叫，右栏效果区随之变化）；
	##   ③ 血量钳到至少 1 —— 一次大伤害把血打成负数时，转阶段不该直接判死；
	##   ④ 发 `boss_phase` 事件：界面播阶段横幅 + 重弹敌方效果 + 把镜头带到它身上。
	var from_cell:= _cell_of(p)
	p.boss_phase = phase
	var home:= REVELATOR_HOME
	if state.board.has(home) and state.board[home] != p:
		var squatter: Placement = state.board[home]
		_log("启示者转阶段：%s 占着后排中间 → 消灭它" % squatter.card.card_name)
		action.emit("revelator_clear", {"cell": home, "card": squatter.card,
				"side": squatter.owner})
		_destroy(home)
	var rv_path: Array[Vector2i] = []
	if from_cell.x >= 0 and from_cell != home and state.board.has(from_cell):
		state.move_unit(from_cell, home)
		rv_path.append(from_cell)
		rv_path.append(home)
	# R371：2 → 3 阶段「破坏场上所有其他单位」（敌我双方全算，只留它自己）。
	# 走 `_destroy` 唯一口（死亡 / 击杀记功 / 离场记账与别处完全一致）。
	# ⚠️ 先把格子抄一份再逐个杀 —— `_destroy` 里的死亡可能往 board 里**放新单位**，
	#    直接遍历 `state.board.keys()` 等于在迭代中改字典（会漏格 / 会重复杀）。
	var purge_cells: Array[Vector2i] = []
	var purge_names: Array[String] = []
	if phase >= 3:
		for pc: Vector2i in state.board.keys():
			var pu: Placement = state.board[pc]
			if pu == null or pu == p:
				continue
			purge_cells.append(pc)
			purge_names.append(pu.card.card_name)
		for pc: Vector2i in purge_cells:
			var pu2: Placement = state.unit_at(pc)
			if pu2 == null or pu2 == p:
				continue
			_log("启示者进入第三阶段：%s 被冲击波撕碎" % pu2.card.card_name)
			_destroy(pc)
		if not purge_cells.is_empty():
			action.emit("revelator_purge", {"cell": home, "card": p.card,
					"cells": purge_cells, "names": purge_names,
					"count": purge_cells.size()})
	var eff_id:= REVELATOR_NAVAL_GUN_ID
	# R954：每次进入阶段 2 都把「第一次伤害无效」的额度重置成可用（-1 不等于任何
	# 轮次号）。不重置的话，如果它曾以阶段 2 挨过刀再被读档写回，额度会一直是「已用」。
	if phase == 2:
		p.revelator_shield_turn = -1
	match phase:
		2:
			eff_id = REVELATOR_SHIELD_ID
		3:
			eff_id = REVELATOR_CALL_ID
	# R710：旧效果卡 id 一起交给界面 —— 效果区的「旧卡飞出 → 新卡飞入」要靠它分两段演。
	var prev_eff_id:= _set_revelator_effect(eff_id)
	if p.health < 1:
		p.health = 1
	# R840b：转阶段退回后排这一下同样算「踏进火里」—— 刻意排在**钳血之后**，
	# 免得火墙绕过「一次大伤害不该直接把转阶段判死」那条保护。
	if not rv_path.is_empty() and p.health > 0:
		_fire_wall_pass(rv_path)
		if p.health <= 0:
			return   # 被火墙烧死：收尾已经在 `_destroy_dead()` 里做完，不再发阶段横幅
	_log("启示者进入第 %d 阶段（剩余生命 %d）" % [phase, p.health])
	# R357：带上 `from`（退回前的格子）—— 界面要先把它**滑回**后排（`_slides`），
	# 再播阶段特效，最后才换卡图。没有这个字段，界面就只知道「它已经在后排了」。
	action.emit("boss_phase", {"cell": home, "card": p.card, "phase": phase,
			"health": p.health, "effect_id": eff_id, "from_effect_id": prev_eff_id,
			"from": from_cell})


func _set_revelator_effect(card_id: int) -> int:
	## 把启示者那一套场上效果换成 `card_id`（R356）。
	## 只动 9201 / 9202 / 9203 这三张：别的敌方效果（将来关卡表里再挂的）不碰。
	## 挂的是**独立副本** —— 效果区里那份要是卡库实例，任何临时改动都会跨局泄漏。
	## R710：返回**被换掉的那张的 id**（没有则 0）—— 界面靠它把「旧卡离场」演出来。
	## 没有这个字段，效果区只能表现成「旧卡忽然不见、新卡凭空出现」，读不出「被替换」。
	var pool:= [REVELATOR_NAVAL_GUN_ID, REVELATOR_SHIELD_ID, REVELATOR_CALL_ID]
	var prev_id:= 0
	for c: CardData in state.enemy_effects.duplicate():
		if c.id in pool:
			if prev_id == 0:
				prev_id = c.id   # 只记第一张：启示者阶段效果恒为 1 张，多出的不算「被换掉的」
			state.enemy_effects.erase(c)
	var repo:= CardRepo.load_json()
	var proto: CardData = repo.get_card(card_id)
	if proto == null:
		_log("启示者阶段效果失败：卡牌库里没有 id=%d" % card_id)
		return prev_id
	var copy:= CardData.from_dict(proto.to_dict())
	state.enemy_effects.append(copy)
	_log("启示者阶段效果：%s 启用" % copy.card_name)
	return prev_id


func _revelator_has_escort(p: Placement) -> bool:
	## 启示者阶段 3（R371）：「场上有其他单位时免疫攻击以外的伤害」的**唯一判据口**。
	## 「其他单位」只数**启示者自己一方**的 —— 要是敌我双方都数，玩家场上只要还有一只单位
	## 它就永久免疫技能，机制会退化成「技能永远打不动本体」，那不是这条要表达的意思。
	## 实战口径 = **先清掉它的随从（紧急呼叫召来的量产型），技能才打得进本体**；攻击不受限。
	for c: Vector2i in state.board:
		var q: Placement = state.board[c]
		if q != null and q != p and q.owner == p.owner:
			return true
	return false


func _revelator_split(p: Placement, amount: int, source: String) -> int:
	## 启示者阶段 3（R356）：「与它接通的友方单位代替它承受一半伤害」。
	##   * 去尾 = 向下取整（10 → 5、5 → 2），剩下那一半仍由启示者自己吃；
	##   * 接通 = `_component_of_cell()` 的四方向相邻连通（与闪电链 / 护盾生成器同一套），
	##     且**只认敌方自己人**（玩家的单位贴在旁边不算「友方」）；
	##   * 代受者挑**当前生命最高**的那一只 —— 确定性选择，不掷骰子，回放与回归都稳；
	##   * 代受走 `_hit_unit(..., allow_redirect = false)`：不再往下转发，避免互相弹。
	## 返回**剩余**伤害（调用方接着结算）。
	if p == null or p.card == null or p.card.id != REVELATOR_ID or p.boss_phase < 3:
		return amount
	if amount < 2:
		return amount
	var cell:= _cell_of(p)
	if cell.x < 0:
		return amount
	var best: Placement = null
	var best_cell:= Vector2i(-1, -1)
	for c: Vector2i in _component_of_cell(cell):
		var q: Placement = state.unit_at(c)
		if q == null or q == p or q.owner != SIDE_OPPONENT:
			continue
		if best == null or q.health > best.health:
			best = q
			best_cell = c
	if best == null:
		return amount
	var half: int = amount / 2
	_log("紧急呼叫：%s 与启示者接通 → 代它承受 %d 点（%s）" % [
			best.card.card_name, half, source])
	action.emit("revelator_cover", {"cell": cell, "to": best_cell, "to_card": best.card,
			"amount": half, "source": source})
	_hit_unit(best, half, "接通代受", false)
	if best.health <= 0:
		_destroy_dead()
	return amount - half


func _asclepius_armor_tick(side: String) -> void:
	## R162：阿斯克勒庇厄斯（9141）的「护甲积攒」。
	## 该方回合开始时：获得 16 护甲；若获得前已有护甲，则清零并对随机敌方单位造成等量伤害，
	## 然后力量 +1。伤害走 `_hit_unit`（与技能同口径，非攻击），击杀记功等联动与别处一致。
	var foe := SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p.owner != side or p.card.id != ASCLEPIUS_ID:
			continue
		if p.armor > 0:
			var blast := p.armor
			p.armor = 0
			var targets: Array[Vector2i] = []
			for c: Vector2i in state.board:
				if state.board[c].owner == foe:
					targets.append(c)
			if not targets.is_empty():
				var t: Vector2i = targets[rng.randi_range(0, targets.size() - 1)]
				var q: Placement = state.unit_at(t)
				_log("护甲积攒：%s 爆发 %d 点伤害 → %s" % [p.card.card_name, blast, q.card.card_name])
				action.emit("armor_blast", {"cell": cell, "target": t, "card": p.card,
						"damage": blast, "side": side})
				_hit_unit(q, blast, "护甲爆发", false, false)
				_destroy_dead()   # 存爆击杀需要即时清理并结算溢出/击杀记功
			else:
				_log("护甲积攒：%s 准备爆发，但对方场上没有单位" % p.card.card_name)
			p.atk_buff += ASCLEPIUS_GROWTH_ATK
			_log("护甲积攒：%s 力量 +%d（现 %d）" % [p.card.card_name, ASCLEPIUS_GROWTH_ATK, p.effective_power()])
		p.armor += ASCLEPIUS_ARMOR
		_log("护甲积攒：%s 获得 %d 护甲（现 %d）" % [p.card.card_name, ASCLEPIUS_ARMOR, p.armor])
		action.emit("armor_gain", {"cell": cell, "card": p.card, "side": side,
				"armor": p.armor, "gained": ASCLEPIUS_ARMOR})


func air_raid_damage() -> int:
	## R451：空袭这一轮的**落地值** = 卡面 value + 已结算轮数 × AIR_RAID_STEP（10 → 12 → 14…）。
	## 界面（battle_scene 的标记角标）读它 —— 别在界面里自己算，两处口径一定会分叉。
	## 效果区里没有空袭卡 → 返回基础值（调用方都会先判 `_zone_has`，这里只是不给 0 添麻烦）。
	var base := AIR_RAID_DMG
	for c: CardData in state.enemy_effects:
		if c.traits.has(AIR_RAID_TRAIT) and c.value > 0:
			base = c.value
			break
	return base + state.air_raid_turns * AIR_RAID_STEP


func _air_raid_mark(side: String) -> void:
	## R451：空袭 9209 —— **玩家回合开始**随机标记 AIR_RAID_MARKS 个格子。
	## 标记从**整块棋盘**（6×3 = 18 格）里无放回地抽，**不按阵营筛**：题面就是「随机标记」，
	## 落在敌方格上等于浪费一个标记（结算时只认玩家单位）。
	## 随机走引擎 `rng` → 回放同种子可复现（与舰炮 9201 / 巨炮 9139 同一口径）。
	## ⚠️ 只认**对方**效果区里的空袭卡（我方正常拿不到这张卡）。
	if side != SIDE_SELF:
		return
	if not _zone_has(state.enemy_effects, AIR_RAID_TRAIT):
		return
	var pool: Array[Vector2i] = []
	for r: int in FieldState.BOARD_ROWS:
		for c: int in FieldState.BOARD_COLS:
			pool.append(Vector2i(r, c))
	state.air_raid_cells.clear()
	var n: int = mini(AIR_RAID_MARKS, pool.size())
	for i: int in n:
		var idx: int = rng.randi_range(0, pool.size() - 1)
		state.air_raid_cells.append(pool[idx])
		pool.remove_at(idx)
	_log("空袭：随机标记 %d 个格子（下一轮落地 %d 点）" % [
			state.air_raid_cells.size(), air_raid_damage()])
	action.emit("air_raid_mark", {"cells": state.air_raid_cells.duplicate(),
			"damage": air_raid_damage(), "side": side})


func _air_raid_fire(side: String) -> void:
	## R451：空袭结算 —— 挂**敌方回合开始**（AI 还没动 = 题面的「敌人行动前」）。
	## 口径（2026-10-30 用户确认）：
	##   ① 只打标记格上的**玩家单位**，敌方单位一个都不伤（敌方效果不自伤）；
	##   ② 标记格上没有单位 → **空响**，**绝不转打玩家 HP**（舰炮 9201 是「整列没目标改打 HP」，
	##      这条正好相反，别照抄那段）；
	##   ③ 每结算一轮，下一轮伤害 +AIR_RAID_STEP（记 `state.air_raid_turns`）。
	## 结算完清空标记 → 玩家回合开始再重新抽 5 格。
	if side != SIDE_OPPONENT:
		return
	if not _zone_has(state.enemy_effects, AIR_RAID_TRAIT):
		return
	if state.air_raid_cells.is_empty():
		_log("空袭：本回合没有标记格（空响）")
		return
	var dmg := air_raid_damage()
	var hits: Array[Vector2i] = []
	for cell: Vector2i in state.air_raid_cells:
		var q: Placement = state.unit_at(cell)
		if q == null or q.owner != SIDE_SELF:
			continue
		hits.append(cell)
	action.emit("air_raid_hit", {"cells": state.air_raid_cells.duplicate(),
			"hits": hits.duplicate(), "damage": dmg, "side": side})
	if hits.is_empty():
		_log("空袭：%d 个标记格上没有我方单位 → 空响（不转打 HP）" % state.air_raid_cells.size())
	else:
		_log("空袭：%d 个标记格命中，各 %d 点" % [hits.size(), dmg])
		var seq := 0
		for cell2: Vector2i in hits:
			var q2: Placement = state.unit_at(cell2)
			if q2 == null or q2.owner != SIDE_SELF:
				continue
			_hit_unit(q2, dmg, "空袭", true, false, seq)
			seq += 1
		_destroy_dead()
	state.air_raid_cells.clear()
	state.air_raid_turns += 1


func _mass_asclepius_tick(side: String) -> void:
	## R451：量产型阿斯克勒庇厄斯（9207）——该方**回合开始**时：
	##   ① 先判「获得前有没有护甲」：有 → 力量 +1（`Placement.atk_buff`，本场有效、
	##      离场随单位消失，不写回 CardData）；② 然后 +10 护甲。
	## 与本体 9141「护甲积攒」**不是同一条**：本体把护甲清零换成一发爆发伤害，
	## 量产型只屯不爆 —— 判据各按自己的 id 分派，别合并成一个函数。
	## 护甲本身仍是 `Placement.armor`，受击时由 `_unit_damage_taken()` 优先吸收（共用唯一口）。
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p.owner != side or p.card == null or p.card.id != MASS_ASCLEPIUS_ID:
			continue
		if p.armor > 0:
			p.atk_buff += 1
			_log("量产护甲：%s 已有护甲 → 力量 +1（现 %d）" % [
					p.card.card_name, p.effective_power()])
		var gain: int = p.card.value if p.card.value > 0 else MASS_ASCLEPIUS_ARMOR
		p.armor += gain
		_log("量产护甲：%s 获得 %d 护甲（现 %d）" % [p.card.card_name, gain, p.armor])
		action.emit("armor_gain", {"cell": cell, "card": p.card, "side": side,
				"armor": p.armor, "gained": gain})


func _mothership_on_ally_death(victim: Placement) -> void:
	## R451：母舰 9208 —— 场上每个**友方单位**被破坏时：在它旁边补一份同款复制，并自身生命 -10。
	## ⚠️ 三条纪律（改这条机制前先读完）：
	##   ① 「-10」是**直接扣 `Placement.health`**，不走 `_hit_unit()` —— 它免疫所有伤害，
	##      走伤害通道会被自己的免疫挡掉，永远掉不了血。这是整关的核心判据，别「顺手统一」；
	##   ② 母舰**自己**不算「友方」：判据先排掉 victim 就是母舰（否则它会不停地照着自己召）；
	##   ③ 复制品再被破坏会再触发一次 —— 这是题面（60 ÷ 10 = 玩家要清掉 6 个单位），不是递归 bug。
	## 落点走 `_free_cell_near()`（先四邻，再退到己方半场任意空格）；半场全满 → 这次补造失败，
	## 但**照样** -10（题面是「每个友方被破坏就掉 10」，不以是否召出为前提）。
	if victim == null or victim.card == null:
		return
	if victim.owner != SIDE_OPPONENT or victim.card.id == MOTHERSHIP_ID:
		return
	var mcell := _cell_of_unit(MOTHERSHIP_ID)
	if mcell == Vector2i(-1, -1):
		return
	var ship: Placement = state.unit_at(mcell)
	if ship == null:
		return
	var spot := _free_cell_near(mcell, SIDE_OPPONENT)
	if spot != Vector2i(-1, -1):
		var spawned: Placement = state.place(victim.card, spot, SIDE_OPPONENT, true)
		_log("母舰：为 %s 补造一份复制（%s）" % [victim.card.card_name, spot])
		action.emit("place", {"cell": spot, "card": victim.card, "side": SIDE_OPPONENT})
		_on_ally_entered(spawned, SIDE_OPPONENT)
	else:
		_log("母舰：己方半场没有空格，这次补造失败")
	ship.health -= MOTHERSHIP_LOSS
	_log("母舰：友方被破坏 → 自身生命 -%d（%d/%d）" % [
			MOTHERSHIP_LOSS, maxi(0, ship.health), ship.card.health])
	action.emit("mothership_loss", {"cell": mcell, "card": ship.card,
			"health": ship.health, "loss": MOTHERSHIP_LOSS})
	if ship.health <= 0:
		_destroy(mcell)


func _max_buff(side: String) -> int:
	var m:= 0
	for p: Placement in state.board.values():
		if p.owner == side:
			m = maxi(m, p.atk_buff)
	return m


## 把「已记录但还没生效」的力量减益转成生效（debuff_stage 0 → 1）。
##
## ⚠️ R143 起这是**兜底**：所有力量减益的施加口（威慑 / 敲晕 / 幻影斗篷 / 回响 /
## 削弱）都**当场**置 1，不再有「下回合才生效」的延迟 —— 正常不会触发。
## 保留它是为了防止将来某张新卡「只加了 atk_debuff、忘了置 stage」时减值永远不生效
## （那种情况下至少会在目标方下个回合开始补上，而不是静默丢失）。
func _arm_debuffs(side: String) -> void :
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p != null and p.owner == side and p.atk_debuff > 0 and p.debuff_stage == 0:
			p.debuff_stage = 1
			_log("%s 的攻击力被削弱 %d（本回合 %d）" % [
				p.card.card_name, p.atk_debuff, p.effective_power()])


func _wizard_duck_act(cell: Vector2i, p: Placement) -> bool:
	## 「鸭子巫师」9008（R966）：**召唤代替行动**。
	## 原来挂在回合开始（`_summon_familiars`）：先召唤、顺手 `p.tapped = true` —— 读起来像
	## 「回合开始的额外收益 + 一笔额外代价」，实际就是「这次行动拿来召唤」。
	## 现在由 `_ai_act` 开头接管，与鸭蛋投手 9284 / 常数测量员 9260 同一个挂法：
	##   返回 true  = 这一整次行动换成召唤，调用方直接 return，不要再走通用 AI；
	##   返回 false = 交回通用 AI（已有使魔 / 周围站满）—— 该打就打、该走就走。
	## ⚠️ 9008 是 `group: enemy` 的**纯敌方**单位（玩家侧不会出现），所以只挂 AI 这一条；
	##    哪天要给玩家侧用，得在玩家的行动入口另开一条，别指望这里兜住。
	if p.card.id != WIZARD_DUCK_ID:
		return false
	for q: Placement in state.board.values():
		if q.owner == p.owner and q.card.id == FAMILIAR_DUCK_ID:
			return false
	var spot:= _free_cell_near(cell, p.owner)
	if spot == Vector2i(-1, -1):
		return false    # 周围站满：别白耗一次行动，交回通用 AI
	var repo:= CardRepo.load_json()
	var familiar: CardData = repo.get_card(FAMILIAR_DUCK_ID)
	# ⚠️ R122：召唤物 `summon = true` → 当回合恰好 1 轮行动（不吃哈气/双动）。
	# 使魔之力 9115 的回合开始成长**早就结算过了**，所以新使魔这一回合不吃那口 +1（同原口径）。
	var card:= familiar if familiar != null else _fallback_familiar()
	var summoned:= state.place(card, spot, p.owner, true)
	_tap(p, "鸭子巫师：召唤代替行动")
	_log("%s 召唤了使魔鸭子（%s），本次行动结束" % [p.card.card_name, spot])
	action.emit("place", {"cell": spot, "card": card, "side": p.owner})
	_on_ally_entered(summoned, p.owner)
	return true


func _free_cell_near(cell: Vector2i, side: String) -> Vector2i:
	for d: Vector2i in [Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0)]:
		var c:= cell + d
		if _valid_own_cell(c, side) and not state.board.has(c) \
				and not state.is_cell_sealed(c):   # R990 大蒜
			return c
	var rows:= range(FieldState.OPPONENT_ROWS) if side == SIDE_OPPONENT\
	else range(FieldState.OPPONENT_ROWS, FieldState.BOARD_ROWS)
	for r: int in rows:
		for col in FieldState.BOARD_COLS:
			var c2:= Vector2i(r, col)
			if state.board.has(c2) or state.is_cell_sealed(c2):   # R990 大蒜
				continue
			return c2
	return Vector2i(-1, -1)


func _valid_own_cell(c: Vector2i, side: String) -> bool:
	if c.x < 0 or c.x >= FieldState.BOARD_ROWS or c.y < 0 or c.y >= FieldState.BOARD_COLS:
		return false
	var own_half:= c.x >= FieldState.OPPONENT_ROWS if side == SIDE_SELF\
	else c.x < FieldState.OPPONENT_ROWS
	return own_half


func _fallback_familiar() -> CardData:
	## 牌库里找不到 9009 时的兜底 handmade 卡（**traits 要补上**，
	## 否则使魔之力 9115 的「带『使魔』trait」判定会漏掉它）。
	var c:= CardData.new()
	c.id = FAMILIAR_DUCK_ID
	c.card_name = "使魔鸭子"
	c.kind = "盟友"
	c.cost = 3
	c.power = 4
	c.health = 15
	c.attack_range = 1
	c.move_speed = 1
	c.traits = ["鸭", FAMILIAR_TRAIT]
	return c


func _draw_many(n: int) -> int:
	## 抽 n 张的**薄壳**（R826 起）—— 真正实现挪进 `_draw_many_cards()`，
	## 这样 La（9282）这类「要拿到抽到的是哪几张」的卡能直接用，不必再写一份手牌 diff 快照。
	var cards := _draw_many_cards(n)
	return cards.size()


func _draw_many_cards(n: int) -> Array[CardData]:
	## 抽 n 张的**唯一口**（所有「抽卡」都走这里）。返回**真正进手牌**的卡（Array）。
	## R299（用户规则）：手牌满时**不再停下不抽** —— 抽到的牌由 `FieldState.draw()` 直接丢进弃牌区，
	## 这里逐张发 `hand_burn`（带序号，界面用来错开动画），最后汇总发一条 `hand_full`。
	## ⚠️ 区分三种「没进手牌」：① 手牌满 → burn（卡进弃牌区）；② 牌库+弃牌区都空 → 抽不到；
	##   ③ 抽到了但…（不存在）。判据只看 `state.last_burn_card`，不要去比较弃牌区张数
	##   （弃牌区可能同时被别的效果改动）。
	## ⚠️ 返回值**不含**被 hand_burn 烧掉的那些（它们进了弃牌区，不算「抽到手上」）。
	var got := 0
	var burned := 0
	var gained: Array[CardData] = []
	for _i in n:
		var c := state.draw()
		if c != null:
			got += 1
			gained.append(c)
			continue
		var bc: CardData = state.last_burn_card
		if bc != null:
			state.last_burn_card = null
			burned += 1
			action.emit("hand_burn", {"card": bc, "seq": burned - 1,
					"limit": FieldState.HAND_LIMIT, "hand": state.hand.size()})
			continue
		break   # 牌库与弃牌区都空：后面的也抽不到，直接收工
	if burned > 0:
		_log("手牌已满（%d 张）：%d 张抽到的牌直接进弃牌区" % [FieldState.HAND_LIMIT, burned])
		action.emit("hand_full", {"limit": FieldState.HAND_LIMIT,
				"hand": state.hand.size(), "burned": burned})
	if got + burned < n and state.deck.is_empty() and state.discard.is_empty():
		_log("牌库与弃牌区都已空，没有卡牌可以抽了")
		action.emit("deck_empty", {"want": n, "got": got, "burned": burned})
	# R396（用户报「聚能炮击的抽卡动画有可能被吞，如果抽到的是另一张聚能炮击」）：
	# 界面判断「哪张卡是新进手牌的」靠**手牌 id 序列**做 diff（`battle_scene._hand_sync`），
	# 可「打出一张 9145、又抽到另一张 9145」时序列**一个字节都没变**
	# （[9145, 9145] → [9145, 9145]）→ diff 判「没变化」→ 抽卡飞入整个被吞掉。
	# 抽牌这件事只有引擎知道，所以在这里逐张报实例上去，界面别再去猜。
	for gc: CardData in gained:
		action.emit("card_gained", {"card": gc, "how": "draw"})
	if got + burned > 0:
		_assemble_tick(SIDE_SELF, "after_draw")
	# R887 残像：刚抽到手的残像要先对齐状态（未激活 → 打上 unplayable）。
	# 放在 `card_gained` 之后、返回之前：界面拿到的新卡对象与手牌里的是同一个。
	_afterimage_sync()
	return gained


func _move_key(tbl: Dictionary, a: CardData, b: CardData) -> void:
	## R737 内部件：把「以卡对象为键」的一张表项从 a 搬到 b（a 不在表里就什么都不做）。
	if not tbl.has(a):
		return
	var v: Variant = tbl[a]
	tbl.erase(a)
	tbl[b] = v


func _migrate_card_state(old_card: CardData, new_card: CardData) -> void:
	## R737：**同一张卡换实例**（改造 / 加附魔 / 离场还原）时必须调这里。
	## `FieldState` 里那 7 张实例表全部以 **CardData 对象**为键，而改造一律是
	## 「from_dict 造副本 + 原位替换」—— 换完新对象在表里查不到 → 这张卡身上的
	## 减费 / 免费 / 手卡内折扣**静默清零**（玩家视角：「我给它减过费，改造一下费又回去了」）。
	## 所以替换口统一走：造副本 → `_migrate_card_state(旧, 新)` → 再改字段 / 放回去。
	if old_card == null or new_card == null or old_card == new_card:
		return
	_move_key(state.card_discount, old_card, new_card)
	_move_key(state.turn_free, old_card, new_card)
	_move_key(state.hand_free, old_card, new_card)
	_move_key(state.hand_cost_delta, old_card, new_card)
	_move_key(state.hand_cost_turn, old_card, new_card)
	_move_key(state.turn_card_discount, old_card, new_card)
	_move_key(state.golem_cut_turn, old_card, new_card)   # R1009 魔像术的「本回合触发过」标记
	var tk: int = state.turn_keep.find(old_card)
	if tk >= 0:
		state.turn_keep[tk] = new_card


func _renew_field_card(p: Placement) -> CardData:
	## R737：**场上单位换实例**的唯一口（改造 / 加附魔 / 融合前的复制）。
	## 以前各处直接写 `p.card = CardData.from_dict(p.card.to_dict())`，换完就丢了
	## 记在它身上的实例级状态（灵魂收割者 9233 的减费就记在被打中的那张卡上）。
	## ⚠️ 必须在**赋值之前**调（此时 `p.card` 还是旧的）。
	if p == null or p.card == null:
		return null
	var old: CardData = p.card
	var fresh := CardData.from_dict(old.to_dict())
	_migrate_card_state(old, fresh)
	return fresh


func _own_card(card: CardData) -> CardData:
	## R737：**这张卡要进手之前，先在实例上独立化**的唯一口。
	## 牌库 / 弃牌区 / 卡库里放的是**共享实例**，而 `draw()` 抽到时才复制成独立副本
	##（`own_copy = true`）。凡绕开 `draw()` 的取牌路径（许愿 / 猫头鹰 / 巨鼠 / 集束炮台 /
	## 各「从弃牌区回手」面板 / 卡组取技能卡…）不会自动独立化，后果两条：
	##   ① 共享实例直接进手 → 给它减费等于给牌库里**所有同名卡**减费（R281）；
	##   ② 它身上若已记着实例级减费（`state.card_discount` 以**卡对象**为键），
	##      弃回牌库再被 `draw()` 抽到时会换成一个新对象 → 旧键永远查不到 → 减费**静默清零**
	##      （R123 的教训；R737 把这条从「只在 draw 里兜」扩到所有取牌入口）。
	## 所以：`own_copy == false` → 复制一份并打标；**已经是独立实例就原样返回**。
	## ⚠️ 后者同样关键：无条件 `from_dict` 会把带减费的原对象换掉，等于当场清零。
	if card == null or card.own_copy:
		return card
	var own := CardData.from_dict(card.to_dict())
	own.own_copy = true
	return own


func _new_own_card(proto: CardData) -> CardData:
	## R737：按原型造一张**全新的、已独立化的**卡（进手 / 进牌库都安全）。
	## 与 `_own_card()` 的分工：这里**总是**造新对象 —— 调用方要的是「凭空多出来的一张卡」
	##（机械核心的素体 / 种子 / 荧光草 / 组合动作加卡…），而不是「把现有那张拿出来」。
	## 统一打 `own_copy` 是为了让它在「弃回牌库 → 再抽到」之后不会被 `draw()` 再复制一次
	##（再复制会让以它为键的实例表全部失配）。
	if proto == null:
		return null
	var c := CardData.from_dict(proto.to_dict())
	c.own_copy = true
	return c


func _deck_add_random(card: CardData) -> void:
	## R932（店长实报「音符盒加入卡组会放在卡顶」）：**「加入抽牌库」的唯一落点口**。
	## ⚠️ `FieldState.draw()` 取的是 `deck.pop_back()` —— 数组**尾**才是牌库顶。
	##    以前各调用点直接 append() 到数组末尾，等于「这张牌下一抽必定到手」；
	##    可卡面写的是「加入抽牌库 / 加入卡组」，玩家期望它混进牌库，而不是被硬塞到顶上。
	## 落点 = 随机位置（0..size），与「破绽」9154 诅咒 / 「装载机」8714 赠卡同一条口径。
	## 随机源走引擎 `rng`：同种子逐帧可复现，**不要**换成全局随机。
	## ⚠️ 只有「此刻真的值得在最上」的场合才保留 `append()`（警觉 9109 / 起手附魔的
	##    「置于牌库顶」），那两处是刻意的，别顺手改。
	if card == null:
		return
	var idx := 0
	if not state.deck.is_empty():
		idx = rng.randi_range(0, state.deck.size())
	state.deck.insert(idx, card)


func _grant_to_hand(card: CardData, source: String) -> bool:
	## R299（用户规则）：**一切「加入手卡」的唯一口**。
	## * 手牌未满 → 进手牌，返回 true；
	## * 手牌已满 → 直接进**弃牌区**，返回 false —— 并 emit `hand_burn` 让界面播
	##   「卡从来源位置飞向弃牌堆」（与「抽到但手牌满」完全同一条动画 / 日志口径）。
	## ⚠️ 卡**不会凭空消失**：以前各处「满就放弃」等于把这张牌蒸发掉，玩家既没得到、
	##   也看不见它去了哪；现在它至少落在弃牌区，之后还能被洗回牌库（诅咒类也一样）。
	if card == null:
		return false
	if state.hand_full():
		if card.is_ephemeral:
			# ⚠️ 衍生物（野兔 9032 的复制品）**不能进弃牌区** —— 弃牌区会被整堆洗回牌库，
			#    于是这几张「本场战斗内的产物」会被永久抽出来，无限刷（见 discard_hand 的注释）。
			#    它们拐进消耗区：一样是「没进手」，但本场彻底消失。
			state.void_count += 1
			state.void_cards.append(card)
			_log("%s：手牌已满（%d 张）→ 衍生物「%s」本场消失" % [
					source, FieldState.HAND_LIMIT, card.card_name])
			action.emit("hand_burn", {"card": card, "seq": 0, "to": "void",
					"limit": FieldState.HAND_LIMIT, "hand": state.hand.size(), "source": source})
			return false
		state.discard.append(card)
		_log("%s：手牌已满（%d 张）→ 「%s」直接进弃牌区" % [
				source, FieldState.HAND_LIMIT, card.card_name])
		action.emit("hand_burn", {"card": card, "seq": 0, "to": "discard",
				"limit": FieldState.HAND_LIMIT, "hand": state.hand.size(), "source": source})
		return false
	state.hand.append(card)
	# R396：与 `_draw_many` 同一口径 —— 「进手牌」这件事由引擎报，界面不靠 id 序列猜
	action.emit("card_gained", {"card": card, "how": source})
	# R887 残像：新进手的残像立刻对齐（未激活 → unplayable，已激活 → 换成上一张技能卡形态）。
	_afterimage_sync()
	return true

func apply_battle_start_relics(repo: CardRepo) -> void :



	if over:
		return
	if self_relics.has(ICECREAM_RELIC_ID) and state.hp_self > 0:
		var after:= maxi(1, state.hp_self - ICECREAM_HP_COST)
		var lost:= state.hp_self - after
		state.hp_self = after
		_log("冰淇淋与汽水：战斗开始失去 %d 点生命（剩余 %d）" % [lost, state.hp_self])
		action.emit("relic", {"id": ICECREAM_RELIC_ID, 
			"text": "冰淇淋与汽水：开场 -%d 生命" % lost})
	# 机械之心角色道具「机械核心」（6025，R82）：开场手牌 +MECH_CORE_PROTO 张「素体」。
	# 放这里（而不是回合开始）是因为它是**游戏开始时**的一次性发牌 ——
	# 早于第 1 回合抽牌，玩家开场就握着一手素体。
	if self_relics.has(MECH_CORE_RELIC_ID) and repo != null:
		var proto: CardData = repo.get_card(PROTO_ID)
		if proto == null:
			_log("机械核心：卡库缺少「素体」(%d)，未加入手牌" % PROTO_ID)
		else:
			var added:= 0
			for _i in MECH_CORE_PROTO:
				# 独立副本：素体带「留手」，若与牌库里的共享实例同对象，
				# 回合结束的不弃判定与「按张记账」的表都会互相串。
				# R299：手牌满 → 素体**直接进弃牌区**（不再「满就停」把这张蒸发掉）。
				if _grant_to_hand(_new_own_card(proto), "机械核心"):
					added += 1
			if added > 0:
				_log("机械核心：开场手牌加入 %d 张「素体」（1 费 1/3，回合结束不弃）" % added)
				action.emit("relic", {"id": MECH_CORE_RELIC_ID,
						"text": "机械核心：手牌 +%d 张「素体」" % added})
	# 水晶骰子（6040，R311）：「?」房进战斗 → 掷骰，前 X 回合每回合 +1 费。
	# ⚠️ 放在机械臂之前：机械臂也消耗 rng，追加在骰子后不会改动已有骰点。
	#    更早的开场道具不消耗随机数，既有抽卡 / 落位表现同样不变。
	# ⚠️ 只有「持有道具 + 本场来自 ? 房」两条同时成立才掷 —— 别把普通战斗也算进去。
	if self_relics.has(DICE_RELIC_ID) and dice_battle:
		dice_roll = rng.randi_range(1, DICE_FACES)
		dice_energy_turns = dice_roll
		_log("水晶骰子：掷出 %d 点 → 前 %d 回合每回合额外 %d 点费用"
				% [dice_roll, dice_energy_turns, DICE_ENERGY])
		action.emit("dice_roll", {"roll": dice_roll, "turns": dice_energy_turns,
				"energy": DICE_ENERGY})
	# R593 机械臂：从本角色奖励池抽一张盟友的独立副本；满手时按统一口径进弃牌区。
	# hand_cost_turn 按实例记账且只认仍在手卡的卡，不能改 arm_c.cost 污染卡库原型。
	if self_relics.has(MECHANICAL_ARM_RELIC_ID):
		var arm_c := _random_ally_card(SIDE_SELF)
		if arm_c == null:
			_log("机械臂：卡池里没有盟友卡")
		else:
			var arm_copy := CardData.from_dict(arm_c.to_dict())
			arm_copy.affixes = (arm_c.affixes as Array).duplicate()
			if _grant_to_hand(arm_copy, "机械臂"):
				state.hand_cost_turn[arm_copy] = int(state.hand_cost_turn.get(arm_copy, 0)) \
						+ MECHANICAL_ARM_DISCOUNT
				_log("机械臂：手卡加入「%s」，其本回合费用 -%d"
						% [arm_copy.card_name, MECHANICAL_ARM_DISCOUNT])
				action.emit("relic", {"id": MECHANICAL_ARM_RELIC_ID,
						"text": "机械臂：「%s」加入手卡，本回合 -%d 费"
						% [arm_copy.card_name, MECHANICAL_ARM_DISCOUNT]})
	# R509 记忆药水（6067，第二层起始池）：每次战斗开始，从**抽牌库**随机打出一张效果卡。
	# 放在本函数**最后**（同水晶骰子 / 机械臂）—— 它要动 `state.deck`，追加在末尾不干扰前面。
	if self_relics.has(MEMORY_POTION_RELIC_ID):
		_memory_potion_tick()
	# R826 音乐盒（6086）：放在记忆药水之后 —— 两者都动 state.deck，追加在末尾不干扰前面。
	if self_relics.has(MUSIC_BOX_RELIC_ID):
		_music_box_tick(repo)
	# R835 空故事书（6089）：**排在最后** —— 它要把敌人打到掉血甚至死亡，
	# 放在所有「改牌库 / 掷骰 / 发放单位」的开场效果之后，前面各件的随机数序列一字不动。
	if self_relics.has(STORY_BOOK_RELIC_ID):
		_story_book_tick()
	# R983 扳手（6103）：**排在最后** —— 它动 `state.deck`、还要摇一次 rng，
	# 放在所有开场道具之后 = 前面各件的随机数序列一字不动（与音乐盒 / 故事书同口径）。
	if self_relics.has(WRENCH_RELIC_ID):
		_wrench_tick()


func _story_book_tick() -> void:
	## R835 空故事书（6089，第一层初始池）：战斗开始时对**全体敌方单位**各造成
	## `RunState.story_book_pages` 点伤害。页数在 RunState 累计（每经过一个事件房 /
	## 打赢一个首领 +1），引擎这边只读，不自己记账。
	## 0 页 → 什么都不做（卡面写的就是「造成 0 伤害」：这本书还没有故事）。
	## 死亡收口走统一 `_destroy_dead()`（它末尾会 `_check_game_over()`）；开场就清场是
	## 极端情况，`start_game()` 里的那次 `_check_game_over()` 会兜住，不会卡在活着的状态。
	var dmg := int(RunState.story_book_pages)
	if dmg <= 0:
		_log("空故事书：本局还没有故事（0 点伤害）")
		return
	var hit := 0
	for cell: Vector2i in state.board.keys():
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != SIDE_OPPONENT:
			continue
		_hit_unit(p, dmg, "空故事书")
		hit += 1
	if hit > 0:
		_log("空故事书：开场对 %d 名敌人各造成 %d 点伤害" % [hit, dmg])
		action.emit("relic", {"id": STORY_BOOK_RELIC_ID,
				"text": "空故事书：全体敌人 -%d" % dmg})
	_destroy_dead()


func _music_box_tick(repo: CardRepo) -> void:
	## R826 音乐盒（6086，二层起始池 · 卷卷）：每场战斗开始，把 MUSIC_BOX_DRAW 张随机音符
	## 加入**抽牌库**（不是手卡 —— 卡面写「加入卡组」）。
	## 音符卡（9277~9283）是吟游诗人职业的**特例**：class = 吟游诗人（隐藏职业）→ 不进奖励池 /
	## 商店 / 禁卡表 / 图鉴；rarity 5 再兜一层「不进可获得池」。唯一获得途径就是这件道具。
	if repo == null:
		return
	var pool: Array[CardData] = []
	for c: CardData in repo.all_cards():
		if c != null and c.traits.has(NOTE_TRAIT):
			pool.append(c)
	if pool.is_empty():
		_log("音乐盒：卡库里没有音符卡，跳过")
		return
	# 不重复抽三张；音符不足三张时有多少抽多少（走引擎 rng → 回放一致）。
	var n := mini(MUSIC_BOX_DRAW, pool.size())
	var names: Array[String] = []
	for _i in n:
		var k := rng.randi() % pool.size()
		var proto: CardData = pool[k]
		pool.remove_at(k)
		var own := _new_own_card(proto)
		_deck_add_random(own)
		names.append(own.card_name)
	_log("音乐盒：把 %s 加入抽牌库" % "、".join(names))
	action.emit("relic", {"id": MUSIC_BOX_RELIC_ID,
			"text": "音乐盒：%s 加入抽牌库" % "、".join(names)})


func _wrench_tick() -> void:
	## R983 扳手（6103，第二层起始池 · 机器人工匠）：每场战斗开始时，从**抽牌库**
	## 抽一张盟友 / 工事加入手卡，并给这张卡记一笔**本局**生命 +8。
	##   * 只从 deck 里挑：卡组里没有盟友 / 工事 → 静默跳过
	##     （与记忆药水 / 机械臂同口径，不无中生有造一张卡）。
	##   * 「本局」必须写进 `RunState.grow_card()`：手牌实例一场打完就没了，
	##     只有按 id 记在 `card_growth` 里才撑得住「本局」两个字。副作用是牌库 /
	##     商店里的**同名卡**一起 +8 —— 那是成长机制的既有语义（R393），
	##     `_reap_card_growth` 负责「卡走了账也走」，别在这里另开一套账本。
	##   * 同一个 id 本局只加一次：每场都抽、每场都 +8 会滚成 +40，
	##     那就不再是卡面写的「+8」了（判据读成长账，不另存标记）。
	if state.deck.is_empty():
		_log("扳手：抽牌库是空的，跳过")
		return
	var cand: Array[int] = []
	for i in state.deck.size():
		var c: CardData = state.deck[i]
		if c != null and (c.kind == "盟友" or c.is_fort()):
			cand.append(i)
	if cand.is_empty():
		_log("扳手：抽牌库里没有盟友 / 工事，跳过")
		return
	var pick: int = cand[rng.randi() % cand.size()]
	var chosen: CardData = state.deck[pick]
	state.deck.remove_at(pick)
	var own := _own_card(chosen)
	# 「已经加过」的判据只看成长账 —— 不另存一个「这一局发过没有」的标记，
	# 那样存档字段一多一个，读旧档就多一处「静默失效」的可能。
	var already: int = int(RunState.card_growth_of(own.id).get("health", 0))
	var add: int = WRENCH_HEALTH_BONUS - already
	if add > 0:
		RunState.grow_card(own.id, 0, add, 0)
		own.health += add
		own.growth_health += add
	if not _grant_to_hand(own, "扳手"):
		_log("扳手：手牌已满，「%s」直接进弃牌区" % own.card_name)
		return
	_log("扳手：抽到「%s」，本局生命 +%d" % [own.card_name, maxi(0, add)])
	action.emit("relic", {"id": WRENCH_RELIC_ID,
			"text": "扳手：「%s」加入手卡，本局生命 +%d" % [own.card_name,
					WRENCH_HEALTH_BONUS]})


func _gear_tick() -> void:
	## R984 加速齿轮（6104）：玩家每回合**额外**抽 2 张。
	## R988 改口径：抽完之后**随机让一张还没有「次元」的手牌**获得「次元」
	##   —— 抽到的牌本身不再一律带字段，候选范围是「当前整个手牌」。
	## ⚠️ 只走 `_draw_many_cards()`（抽牌唯一口）：手牌满烧牌、`card_gained` 动画、
	##   残像同步都在那一层，自己拼 `state.draw()` 会漏掉三样。
	## ⚠️ 判据 `self_relics`（引擎快照），与开场道具链其它件同口径。
	if not self_relics.has(GEAR_RELIC_ID):
		return
	var extra: Array[CardData] = _draw_many_cards(GEAR_EXTRA_DRAW)
	if extra.is_empty():
		return
	# 「那之后」= 抽完再挑，候选是**当前整个手牌**（含原有手牌与新抽到的 2 张）。
	# 已经带「次元」的必须排除：那是上回合的战利品，再挂一次等于白给。
	var cand: Array[CardData] = []
	for c: CardData in state.hand:
		if c != null and not c.has_affix("次元"):
			cand.append(c)
	if cand.is_empty():
		# 只在「手牌满且原有手牌全带次元」时出现（新抽的会被 burn 掉，进不了手牌）。
		_log("加速齿轮：额外抽 %d 张，但手牌全带「次元」，本次不挂" % extra.size())
		return
	var pick: CardData = cand[rng.randi() % cand.size()]
	if not pick.add_affix("次元"):
		return
	_log("加速齿轮：额外抽 %d 张，「%s」获得「次元」" % [extra.size(), pick.card_name])
	action.emit("relic", {"id": GEAR_RELIC_ID,
			"text": "加速齿轮：额外抽 %d 张，「%s」获得「次元」"
					% [extra.size(), pick.card_name]})


func _memory_potion_tick() -> void:
	## R509 记忆药水（6067）：每次战斗开始，从**抽牌库**随机打出一张效果卡。
	##   * 「打出」= 完整走一次效果卡生效路径（进效果区 + 反应 + traits + 出牌收尾），
	##     但**不付费**（免费打出）且**不占手牌**（直接从 deck 取、不经过 hand）。
	##   * 抽牌库里没有效果卡 → 静默跳过（与 `_demon_fetch` / `_owl_fetch` 同口径）。
	##   * deck 里是**卡库共享实例** → 先 `from_dict` 复制独立副本再动它，避免串到同名卡。
	##   * 致命不可叠加判据对齐 `use_effect`（R504）：效果区已有致命时不叠加。
	var cand: Array[int] = []
	for i in state.deck.size():
		if state.deck[i].is_effect():
			cand.append(i)
	if cand.is_empty():
		_log("记忆药水：抽牌库里没有效果卡，跳过")
		return
	var pick: int = cand[rng.randi() % cand.size()]
	var chosen: CardData = state.deck[pick]
	state.deck.remove_at(pick)
	if not chosen.own_copy:
		var own := CardData.from_dict(chosen.to_dict())
		own.own_copy = true
		chosen = own
	# R689：生效段统一走 `_free_effect_play()`（与 use_effect / 被眷顾者同一条路）。
	if not _free_effect_play(chosen, "记忆药水"):
		return
	_log("记忆药水：战斗开始自动打出效果卡「%s」" % chosen.card_name)
	action.emit("relic", {"id": MEMORY_POTION_RELIC_ID,
		"text": "记忆药水：自动打出「%s」" % chosen.card_name})

func _heal_aura(side: String) -> void :



	var healers: Array[Placement] = []
	for cell: Vector2i in _side_cells(side):
		var h: Placement = state.board[cell]
		if h.card.traits.has(HEALER_TRAIT):
			healers.append(h)
	if healers.is_empty():
		return
	for h2: Placement in healers:
		var target: Placement = null
		var worst_pct:= 2.0
		for cell2: Vector2i in _side_cells(side):
			var q: Placement = state.board[cell2]
			var pct:= float(q.health) / float(maxi(1, q.card.health))
			if pct < worst_pct:
				worst_pct = pct
				target = q
		if target == null:
			continue
		var before:= target.health
		target.health = mini(target.card.health, target.health + h2.card.value)
		var gained:= target.health - before
		if gained <= 0:
			continue
		_log("%s 治疗 %s：+%d（%d/%d）" % [h2.card.card_name, target.card.card_name, 
			gained, target.health, target.card.health])
		action.emit("heal", {"cell": _cell_of(target), "card": target.card, 
			"amount": gained, "health": target.health, "side": target.owner})


func _kiln_hatch(side: String) -> void :




	# 产物生命 X = 随**该方**回合数每过 2 回合 +1（窑主人的第几回合，向上取整）；
	# 首回合起算，至少 1。（R172 下调：原为「生命 = 当前己方回合数」。）
	var t:= turn_number if side == SIDE_SELF else opp_turns
	var x:= maxi(1, (t + 1) / 2)
	var repo:= CardRepo.load_json()
	for cell: Vector2i in state.board.keys().duplicate():
		var p:= state.unit_at(cell)
		if p == null or p.owner != side or not p.card.traits.has(KILN_TRAIT):
			continue
		var spawn: CardData = repo.get_card(p.card.value) if p.card.value > 0\
		else repo.get_card(CERAMIC_CARD_ID)
		if spawn == null:
			spawn = _fallback_ceramic()
		# ── R259：场上该方陶瓷鸭 >= KILN_CROWDED_COUNT 只时，不再四邻各刷一只 ──
		# （鸭海滚雪球：每回合 +3~4 只，几个回合就铺满屏）。改为：
		# ① 相邻空格里**随机挑一个**只召唤 1 只（随机走引擎 rng，回放同种子可复现）；
		# ② 给**所有**陶瓷鸭（含刚出生的）+1 血量 —— 数量收住、单兵变硬。
		# 不足 3 只时保持原样（首回合仍是经典的「四邻各刷一只」）。
		var have:= 0
		for q: Placement in state.board.values():
			if q.owner == side and q.card.id == CERAMIC_CARD_ID:
				have += 1
		if have >= KILN_CROWDED_COUNT:
			var spots: Array[Vector2i] = []
			for d2: Vector2i in [Vector2i(0, -1), Vector2i(0, 1),
					Vector2i(-1, 0), Vector2i(1, 0)]:
				var c2:= cell + d2
				if c2.x < 0 or c2.x >= FieldState.BOARD_ROWS\
				or c2.y < 0 or c2.y >= FieldState.BOARD_COLS:
					continue
				if state.board.has(c2) or state.is_cell_sealed(c2):   # R990 大蒜
					continue
				spots.append(c2)
			if spots.is_empty():
				_log("%s：周围没有空格，本回合未烧出陶瓷鸭" % p.card.card_name)
				continue
			var pick: Vector2i = spots[rng.randi_range(0, spots.size() - 1)]
			# 每一只都放**副本**并把生命改成 X：库里的对象被同名卡共享，
			# 直接改它会污染全局（第 29 轮实例级减费踩过同类坑）。
			var body: CardData = CardData.from_dict(spawn.to_dict())
			body.health = x
			var hatched:= state.place(body, pick, p.owner, true)
			action.emit("place", {"cell": pick, "card": body, "side": p.owner})
			_on_ally_entered(hatched, p.owner)
			var grown:= 0
			for cell2: Vector2i in state.board.keys().duplicate():
				var q2: Placement = state.unit_at(cell2)
				if q2 == null or q2.owner != side or q2.card.id != CERAMIC_CARD_ID:
					continue
				q2.health += 1
				grown += 1
				action.emit("heal", {"cell": cell2, "card": q2.card, "amount": 1,
						"health": q2.health, "side": q2.owner})
			_log("%s：场上已有 %d 只陶瓷鸭，只烧 1 只（生命 %d）并给所有 %d 只 +1 血" % [
					p.card.card_name, have, x, grown])
			continue
		var born:= 0
		for d: Vector2i in [Vector2i(0, -1), Vector2i(0, 1),
				Vector2i(-1, 0), Vector2i(1, 0)]:
			var c:= cell + d
			if c.x < 0 or c.x >= FieldState.BOARD_ROWS\
			or c.y < 0 or c.y >= FieldState.BOARD_COLS:
				continue
			if state.board.has(c) or state.is_cell_sealed(c):   # R990 大蒜
				continue
			# 每一只都放**副本**并把生命改成 X：库里的对象被同名卡共享，
			# 直接改它会污染全局（第 29 轮实例级减费踩过同类坑）。
			var body2: CardData = CardData.from_dict(spawn.to_dict())
			body2.health = x
			var hatched2:= state.place(body2, c, p.owner, true)
			born += 1
			action.emit("place", {"cell": c, "card": body2, "side": p.owner})
			_on_ally_entered(hatched2, p.owner)
		if born > 0:
			_log("%s 烧出 %d 只陶瓷鸭（生命 %d：第 %d 回合，每 2 回合 +1）" % [
				p.card.card_name, born, x, t])


func _fallback_ceramic() -> CardData:
	var c:= CardData.new()
	c.id = CERAMIC_CARD_ID
	c.card_name = "陶瓷鸭"
	c.kind = "盟友"
	c.cost = 1
	c.power = 6
	c.health = 1
	c.attack_range = 1
	c.move_speed = 1
	return c


func _clockwork_summon(_side: String) -> void :



	var repo:= CardRepo.load_json()
	for cell: Vector2i in state.board.keys().duplicate():
		var p:= state.unit_at(cell)
		if p == null or not p.card.traits.has(CLOCKWORK_TRAIT):
			continue
		var want:= p.card.value if p.card.value > 0 else MECH_DUCK_SUMMON_COUNT
		var have:= 0
		for q: Placement in state.board.values():
			if q.owner == p.owner and q.card.id == CLOCKWORK_DUCK_ID:
				have += 1
		var need:= want - have
		if need <= 0:
			continue
		var spawn: CardData = repo.get_card(CLOCKWORK_DUCK_ID)
		if spawn == null:
			spawn = _fallback_clockwork()
		var born:= 0
		for i in need:
			var spot:= _token_spot(cell, p.owner)
			if spot == Vector2i(-1, -1):
				break
			var hatched:= state.place(spawn, spot, p.owner, true)
			born += 1
			action.emit("place", {"cell": spot, "card": spawn, "side": p.owner})
			_on_ally_entered(hatched, p.owner)
		if born > 0:
			_log("%s 造出 %d 只发条鸭（场上共 %d 只）" % [p.card.card_name, born, have + born])


func _fallback_clockwork() -> CardData:
	var c:= CardData.new()
	c.id = CLOCKWORK_DUCK_ID
	c.card_name = "发条鸭"
	c.kind = "盟友"
	c.cost = 1
	c.power = 4
	c.health = 5
	c.attack_range = 1
	c.move_speed = 1
	return c




## 鸭语耳环（6015）自动出牌：pending 状态 + **逐张推进**的唯一口。
## R77：原来这里是「一个 while 循环一口气跑完最多 20 张」，全部发生在 _begin_turn 的一次调用里
## → 玩家只看到最终局面，完全不知道中间出了什么牌。现在拆成「每帧出一张」，
## 由 battle_scene 的 _tick_earring_autoplay() 按动画节奏驱动（配合每张之间的停顿）。
## R285：改为「正常抽牌后从左到右扫描手牌」——跳过无法打出的牌，一轮扫完若还有进展，
## 就再扫一轮，直到没有牌能打出或已达 20 张上限。
## R77：true = 逐张驱动（界面实机，能看到动画）；false = 一次性同步跑完（headless 回归）。
## 由 battle_scene 在 _ready 里置 true；回归保持 false 以免依赖帧。
var autoplay_stepwise := false
var earring_pending := false      # 是否处于「自动出牌中」
## R761 诗（6069）：**本回合是否已经用掉「第一次使用别职业盟友回费」**。
## 每个我方回合开始归零（`_begin_turn`），每场战斗开始也归零（`start_game`）。
var _poem_used := false
# R793 圣剑（6075）：本场「第一个盟友」的额度是否已经发过（每场战斗一次，start_game 重置）。
var _master_sword_first_ally_done := false
# R792 板甲：本场「第一个盟友」的额度是否已经发过；R860 兵：计本场已落地几个盟友。
# 两件道具分开记 —— 只持有一件时另一个标记永远不动，将来加第二件同型道具也不打架。
var _plate_first_ally_done := false
var _pawn_ally_used := 0
# R793 应急装甲：本回合玩家 HP **已实际受到**的伤害（额度 = EMERGENCY_ARMOR_CAP - 它）。
# 与赫尔墨斯 `Placement.turn_dmg_key / turn_dmg_taken` 同一套「换回合 key 失配即归零」写法，
# 只是玩家没有 Placement 可挂，额度记在引擎上；`start_game()` 一并清零。
var _armor_turn_key := -1
var _armor_turn_taken := 0
var earring_played := 0           # 已自动出了几张
## R288 失控要塞 9161：最近一次入场**实际释放**的技能卡名（日志 / UI / 回归断言共用）。
var fort_casts: Array[String] = []
## R869：失控要塞随机释放的**立卡演出**用 —— 只给界面报点与序号，**不参与结算**。
## 引擎仍是同步一口气放完（`fort_casts` 口径不变、rng 序不变）；界面把这一小段事件
## 缓冲起来，再按「立一张卡 → 播这张卡的效果」重新排播（见 battle_scene 的 _fort_collect）。
var _fort_cell := Vector2i(-1, -1)   # 失控要塞所在格（事件报点用）
var _fort_total := 0                 # 本次一共要放几张（界面 k/N 用）
var earring_hand_index := 0       # 当前扫描到手牌第几张（从左到右）
var earring_pass_played := 0      # 本轮扫描已打出几张（用于判断是否需要再扫一轮）


func earring_autoplay_active() -> bool:
	## 界面侧判据：自动出牌是否还在进行中（用于锁住玩家操作）。
	return earring_pending


func _autoplay_from_deck() -> int:
	## **同步**跑完（headless 回归走这条；界面实机走下面的逐张版）。
	begin_earring_autoplay()
	var guard := 0
	while earring_pending and guard < EARRING_AUTOPLAY_MAX * 4:
		_autoplay_step(earring_played)
		guard += 1
	return earring_played


func begin_earring_autoplay() -> void:
	## 开始自动出牌（不立即出牌）。界面侧每帧调 _autoplay_step 推进。
	earring_pending = true
	earring_played = 0
	earring_hand_index = 0
	earring_pass_played = 0
	action.emit("earring_autoplay_begin", {})


func _autoplay_step(step_index: int) -> bool:
	## **推进一步**（处理一张手牌）。返回 false = 该停了。
	## step_index 仅用于事件/日志，不参与判定。
	if earring_played >= EARRING_AUTOPLAY_MAX:
		_finish_earring_autoplay(earring_played, "已达上限 %d 张" % EARRING_AUTOPLAY_MAX)
		return false
	if state.hand.is_empty():
		_finish_earring_autoplay(earring_played, "手牌已空")
		return false
	# 一轮扫描到头：若本轮出过牌，就再从头扫一轮；否则结束。
	if earring_hand_index >= state.hand.size():
		if earring_pass_played == 0:
			_finish_earring_autoplay(earring_played, "没有能出的牌")
			return false
		earring_hand_index = 0
		earring_pass_played = 0
	var card: CardData = state.hand[earring_hand_index]
	if _autoplay_play(earring_hand_index):
		earring_played += 1
		earring_pass_played += 1
		# 出牌后手牌整体左移，保持索引即可处理下一张。
		action.emit("earring_autoplay_step", {"index": step_index, "total": earring_played,
			"card_name": card.card_name, "cost": card.cost})
		return true
	else:
		earring_hand_index += 1
		return true


func _finish_earring_autoplay(played: int, why: String) -> void:
	## 自动出牌收尾（唯一口）：关掉 pending + 发事件让界面停手。
	if not earring_pending:
		return
	earring_pending = false
	_log("鸭语耳环：自动出牌结束（共 %d 张 · %s）" % [played, why])
	action.emit("earring_autoplay_end", {"played": played, "why": why})


func _autoplay_play(hand_index: int) -> bool:
	if hand_index < 0 or hand_index >= state.hand.size():
		return false
	var card: CardData = state.hand[hand_index]
	# 通用出牌上限（夜行等）
	if _play_cap_blocked() != "":
		_log("鸭语耳环：%s 被出牌上限挡下，自动出牌跳过" % card.card_name)
		return false
	if state.energy < cost_of(card):
		_log("鸭语耳环：%s 费用不足（%d < %d），自动出牌跳过"
			% [card.card_name, state.energy, cost_of(card)])
		return false
	if card.is_curse():
		# R223：诅咒卡（「疲惫」9149）—— 唯一打出入口是 use_curse（玩家自己决定
		# 什么时候扔掉这张废牌）。自动出牌**绝不能**碰它：它会掉进下面的
		# `play_from_hand` 被当成单位摆上场（诅咒不是单位）。
		_log("鸭语耳环：%s 是诅咒卡，自动出牌跳过" % card.card_name)
		return false
	if card.x_cost:
		# X 费卡（流星雨）：会一口气吃掉全部费用 → 自动出牌不碰它（留在手里）。
		# ⚠️ R124 起它在 0 费用时也算「可打出」（X 记 0）→ 自动出牌**更**不该碰它，
		#    否则等于白白丢掉一张手牌。
		_log("鸭语耳环：%s 是 X 费卡，自动出牌跳过" % card.card_name)
		return false
	if card.id == ROLL_BALL_ID:
		# R1053 滚球：场地卡但走「选列」目标（`needs_target()` 为真、`is_spell()` 为假）——
		# 不能掉进下面的单位落位分支（那条会走 `play_from_hand` 把卡手动摆在场上）。
		# 从有敌人的列里随机挑一格，走 use_spell（内部按列号结算）。
		var rb_cells := _autoplay_spell_targets(card)
		if rb_cells.is_empty():
			_log("鸭语耳环：滚球没有可选的列（整场没有敌人），自动出牌跳过")
			return false
		var rb_target: Vector2i = rb_cells[rng.randi() % rb_cells.size()]
		var rb_before := state.self_card_plays
		use_spell(hand_index, rb_target)
		return state.self_card_plays > rb_before
	if card.is_spell():
		# R202：需要选手牌目标的技能（系统升级 / 回收 / 填充）没有棋盘目标，自动出牌无法替他选。
		if card.target_mode in ["hand_unit", "hand_any"]:
			_log("鸭语耳环：%s 需要选手牌目标，自动出牌跳过" % card.card_name)
			return false
		# 两段式 / 多目标技能自动出牌无法处理
		if card.id in [INFILTRATE_ID, SWAP_UNITS_ID]:
			_log("鸭语耳环：%s 需要多段目标，自动出牌跳过" % card.card_name)
			return false
		# 回旋斩：本回合用卡数不足时跳过
		if card.id == WHIRL_BLADE_ID and state.self_card_plays < WHIRL_BLADE_NEED:
			_log("鸭语耳环：%s 条件未满足，自动出牌跳过" % card.card_name)
			return false
		var targets := _autoplay_spell_targets(card)
		if card.needs_target() and targets.is_empty():
			_log("鸭语耳环：%s 没有合法目标，无法自动使用" % card.card_name)
			return false
		# 随机目标
		var target = null
		if not targets.is_empty():
			target = targets[rng.randi() % targets.size()]
		var plays_before := state.self_card_plays
		use_spell(hand_index, target)
		return state.self_card_plays > plays_before
	if card.is_effect():
		var plays_before := state.self_card_plays
		use_effect(hand_index)
		return state.self_card_plays > plays_before
	if discard_cost_of(card) > 0:
		_log("鸭语耳环：%s 需要额外丢弃 %d 张手牌，自动出牌跳过"
			% [card.card_name, discard_cost_of(card)])
		return false
	var cell := _autoplay_cell(card)
	if cell == Vector2i(-1, -1):
		_log("鸭语耳环：没有合法位置，无法放置 %s" % card.card_name)
		return false
	var plays_before := state.self_card_plays
	var placed := play_from_hand(hand_index, cell)
	if placed == null or state.self_card_plays <= plays_before:
		return false
	if crow_pending:
		var crow_auto := crow_options()
		if not crow_auto.is_empty():
			crow_recall(crow_auto[0])
	if overhaul_pending:
		var oh_auto := overhaul_options()
		if not oh_auto.is_empty():
			overhaul_recall(oh_auto[0])
	# R870：自动出牌（鸭语耳环）与失控要塞同一条纪律 —— 这张牌顺手拉出来的**所有**待选
	# 都替玩家随机点完。原来只收乌鸦 / 返修两个，抽到淘汰 / 组合 / 合体就留个面板在屏幕上。
	auto_resolve_choices()
	return true


func _autoplay_cell(card: CardData) -> Vector2i:
	## 自动出牌时给单位/场地挑一个**随机合法位置**。
	var candidates: Array[Vector2i] = []
	if card.is_field():
		var aim := field_aim(card)
		for row in FieldState.BOARD_ROWS:
			for col in FieldState.BOARD_COLS:
				var c := Vector2i(row, col)
				if field_place_allowed(c, aim):
					candidates.append(c)
	else:
		for row in range(FieldState.OPPONENT_ROWS, FieldState.BOARD_ROWS):
			for col in FieldState.BOARD_COLS:
				var c := Vector2i(row, col)
				if not state.board.has(c):
					candidates.append(c)
	if candidates.is_empty():
		return Vector2i(-1, -1)
	return candidates[rng.randi() % candidates.size()]


func _autoplay_spell_targets(card: CardData) -> Array[Vector2i]:
	## 自动出牌时给技能挑一组**合法目标**；实际使用时会从中随机选一个。
	var out: Array[Vector2i] = []
	if not card.needs_target():
		return out
	if card.target_mode == "column":
		# R1053 滚球：每列取「第一个敌人所在格」当代表（use_spell 只读列号 `.y`）
		for rb_col in FieldState.BOARD_COLS:
			var rb_tc := _roll_ball_target(rb_col, SIDE_SELF)
			if rb_tc.x >= 0:
				out.append(rb_tc)
		return out
	if card.id == ICE_WALL_SPELL_ID:
		out.append(Vector2i(FieldState.OPPONENT_ROWS, FieldState.BOARD_COLS / 2))
		return out
	if card.id == FIRE_WALL_SPELL_ID:
		# 火墙术：所有有敌人的横行都是合法目标。
		for r in FieldState.BOARD_ROWS:
			var n := 0
			for cc in FieldState.BOARD_COLS:
				var q: Placement = state.unit_at(Vector2i(r, cc))
				if q != null and q.owner == SIDE_OPPONENT:
					n += 1
			if n > 0:
				out.append(Vector2i(r, FieldState.BOARD_COLS / 2))
		return out
	var heal := card.id in [2002, 7202]
	var pool := _side_cells(SIDE_SELF if heal else SIDE_OPPONENT)
	if card.id == UPGRADE_ID or card.id == ARMOR_PLATE_ID \
			or card.id == SHARED_SHIELD_ID:
		# 升级 8027（R82）/ 加厚装甲 8044（R95，机械之心）/ 共享护盾 8069（R269）：
		# 返回所有合法己方目标，实际由 _autoplay_play 随机挑选。
		for uc in _side_cells(SIDE_SELF):
			var up: Placement = state.unit_at(uc)
			if up == null:
				continue
			if card.id in [ARMOR_PLATE_ID, SHARED_SHIELD_ID] and up.card.kind != "盟友":
				continue
			if card.id == SHARED_SHIELD_ID and up.card.has_affix(AFFIX_SHARED_SHIELD):
				continue
			if up.card.kind != "盟友" and not up.card.is_fort():
				continue
			out.append(uc)
		return out
	if card.id == DEMOLISH_ID:
		# 拆解 8049（R97，机械之心）：任意己方盟友/工事都是合法目标。
		for uc in _side_cells(SIDE_SELF):
			var up: Placement = state.unit_at(uc)
			if up == null:
				continue
			if up.card.kind != "盟友" and not up.card.is_fort():
				continue
			out.append(uc)
		return out
	if card.id == REORG_ID:
		# 重组 8051（R99，机械之心）：受伤己方盟友/工事。
		for uc in _side_cells(SIDE_SELF):
			var up: Placement = state.unit_at(uc)
			if up == null:
				continue
			if up.card.kind != "盟友" and not up.card.is_fort():
				continue
			if up.card.health - up.health > 0:
				out.append(uc)
		return out
	if card.id == TRANSCEND_ID:
		# 超越极限 8053（R99，机械之心）：还没有超负荷的己方盟友/工事。
		for uc in _side_cells(SIDE_SELF):
			var up: Placement = state.unit_at(uc)
			if up == null:
				continue
			if up.card.kind != "盟友" and not up.card.is_fort():
				continue
			if up.card.has_affix(AFFIX_OVERLOAD):
				continue
			out.append(uc)
		return out
	if card.id == REBOOT_ID:
		# 重启 8054（R100，机械之心）：受伤己方盟友/工事。
		for uc in _side_cells(SIDE_SELF):
			var up: Placement = state.unit_at(uc)
			if up == null:
				continue
			if up.card.kind != "盟友" and not up.card.is_fort():
				continue
			if up.card.health - up.health > 0:
				out.append(uc)
		return out
	# 默认伤害/治疗：所有有效侧单位格
	for c: Vector2i in pool:
		if state.board.has(c):
			out.append(c)
	return out


func end_turn(skip_enemy: bool = false) -> void :
	## `skip_enemy = true`（R810 缺陷时钟 6084 专用）：照常跑完**我方**这条回合结束链，
	## 但不把回合交给对手，而是直接 `_begin_turn(SIDE_SELF)` —— 卡面写的是
	## 「结束当前回合并变成你新的回合开始（完全不进行敌方回合）」。
	## ⚠️ 其余一切（弃手牌 / 清一次性 buff / 超负荷 / 死亡收尾 / 结算剩余费用）一字不动：
	##    这是「多给你一个回合」，不是「取消回合结束的代价」。
	## ⚠️ 只有我方回合才允许传 true（敌方回合跳过自己毫无意义）—— 见末尾的兜底。
	if _assemble_busy():
		return
	if over:
		return
	# R942 保险：挂起的缺陷时钟只在**当前这个我方回合**有效。玩家自己把回合交了
	# （有待选时界面本来就拦着），这笔「白赚一回合」不该被带到下一回合或敌方回合里
	# 再补一次 —— 那会变成一次莫名其妙的强制换回合。
	if _clock_pending and current_side == SIDE_SELF and not skip_enemy:
		_clock_pending = false
		_clock_hold_logged = false


	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p != null and p.owner == current_side:
			if p.debuff_stage == 1:
				p.atk_debuff = 0
				p.debuff_stage = 0
			p.atk_buff_turn = 0
			# R983 超级发条：「使用的回合移动速度 +1」只活一个回合 —— 与 `atk_buff_turn`
			# 同一个收尾（按归属方清，敌方单位身上的 0 本来就没有影响）。
			p.spring_spd = 0
			if p.rooted == 2:
				p.rooted = 0   # 禁足：生效回合结束解除（R503 起无施加者，只有旧档会非 0）
	# R930 背击减益：「本回合」= 到**当前这个回合**结束为止，所以对**双方所有单位**一起清。
	# 卑劣佣兵的力量 -2 / 锁链行刑者的移速 -1 都挂在我方回合施加的敌人身上，
	# 若按「归属方回合结束」清就要多挂一个回合，卡面那句「本回合」会变成两回合。
	# （`backstab_extra_used` 不在这里清 —— 它是按「自己回合」计的，复位口在 `reset_units`。）
	for bcell: Vector2i in state.board:
		var bq: Placement = state.unit_at(bcell)
		if bq != null:
			bq.atk_debuff_turn = 0
			bq.speed_debuff_turn = 0
	# 沉睡（恶魔鸭 9116）：**回合递减口** —— 本方回合结束时，本方还在睡的单位
	# sleep_left -1；减到 0 就此醒来（下一回合可行动）。
	# R122 用户口径：沉睡**随着回合减少**（与「受伤也 -1」并存，见 _demon_duck_hurt）。
	# 恶魔鸭 SLEEP_TURNS=2 → 没人打它时：第 1、2 个己方回合不行动，第 3 回合起正常。
	_sleep_tick(current_side)
	# 清泉（8028，R83）：持续型场地 —— 本方回合结束时，站在清泉上的本方单位回血。
	# 放在 `_sleep_tick` 之后：两者都是「本方回合结束的收尾」，挨着才好读。
	_field_aura_tick(current_side)
	# **场地效果的回合按使用者算**（R681 用户口径：「所有地形效果的回合，如无特殊说明，
	# 都按使用者来」）。判据是 `field_owner == current_side`：玩家放的场地在玩家回合结束
	# 结算、敌方放的（如有）在敌方回合结束结算，与「站在上面的是谁」无关。
	# 走这条的是漩涡 9186 / 毒沼 8082；清泉「敌我双方都算」与维修间「己方单位」属于
	# 卡面另有说明的例外，仍留在 `_field_aura_tick`（按站上单位的所属方回合）。
	_field_owner_tick(current_side)
	# 中毒（8082 毒沼）：伤害结算 —— 必须排在 `_field_owner_tick` **之后**：
	# 那里先给站上去的单位「施加中毒」，这里紧接着结算伤害，
	# 于是「站上毒沼的当回合结束」就会掉血；离开毒沼后中毒仍按剩余回合继续扣。
	_poison_tick(current_side)
	# 自我修复（8035，R87）：「每回合结束回复 4 点生命」—— 同样只结算本方单位。
	_assemble_tick(current_side, "turn_end")
	_regen_tick(current_side)
	# 充电装置（8041，R91）：被「接通」的**己方**单位每回合结束回 2 点生命。
	# 放在 `_regen_tick` 之后：两者都是「自己回合结束的回血」，叠在相邻格里会一起回。
	_charge_tick(current_side)
	# 噩兆（9231，R504）：自己回合结束时，标记格上的敌人受 4 点伤害（每张各一份）。
	_omen_tick(current_side)
	# 超负荷（旧式机兵 8050，R98）：己方回合结束时，生命仍为负数的超负荷单位死亡。
	_overload_tick(current_side)
	# R733（店长实报「漩涡的伤害无法正确击杀单位」）：
	# `_hit_unit()` 只扣血、**不删卡** —— 死亡收尾必须由调用方显式做。
	# 上面这串「回合结束结算伤害」的 tick（漩涡 9186 → `_vortex_damage()`、
	# 中毒 8082 → `_poison_tick()`、噩兆 9231 → `_omen_tick()`）都只调了 `_hit_unit()`，
	# 于是被打到负血的单位会顶着「-7/8」继续站在场上：占格、挡路、还能被选为目标。
	# 它们本来就是同一条「回合收尾」链上的伤害，收尾也只该有一处，统一在这里收。
	# ⚠️ 必须排在 `_overload_tick()` **之后**：超负荷（旧式机兵 8050）要等自己的
	#    回合结束才死，提前收会把它的「负数存活」误判成正常死亡。
	# ⚠️ `_destroy_dead()` 自带溢出伤害 / 击杀记功 / 胜负判定（`_check_game_over`），
	#    下面 `if over: return` 会接住它 —— 别在各 tick 内部再各调一遍。
	_destroy_dead()
	# 铸造倒计时（量产型赫卡同克瑞斯 9133，R149）：**我方回合结束** -1（用户口径）。
	# ⚠️ 由「是谁的回合在结束」驱动，而**不看单位归属** —— 场上只有敌方单位带这个字段，
	#    若按归属判就变成「敌方回合结束才减」，和卡面写的那句话对不上。
	if current_side == SIDE_SELF:
		_fuse_tick()
		_forge_tick()      # R150 赫菲斯托斯：连续空转 → 力量 / 攻程 +1

	if current_side == SIDE_SELF:
		# 罐子（9157，R245；R340 改为直接召唤敌人）：回合结束时**还在手卡**的这张卡 → 本场消失 + 召唤一个敌人。
		# ⚠️ 必须排在 `discard_hand()` **之前**：手牌先被弃掉，这效果就永远触发不了。
		# R315 爆米花（6046）：本回合**一次都没**以敌人 / 敌人所在格为目标用过技能 → 下回合多抽 1。
		# ⚠️ 放在弃牌**之前**：这两个都是「回合结束的收尾」，顺序无关，但挨着 `_jar_tick`
		#    好读，也保证它一定在本方回合的收尾里跑到。
		if self_relics.has(POPCORN_RELIC_ID) and _popcorn_quiet:
			popcorn_draw += POPCORN_DRAW
			_log("爆米花：本回合没用技能指向敌人 → 下回合多抽 %d 张（累计 %d）"
					% [POPCORN_DRAW, popcorn_draw])
		_jar_tick()
		_paralysis_tick()   # R373 麻痹：回合结束仍在手卡 → 消失（排在弃手牌之前）
		_curse_doll_tick()  # R807 诅咒娃娃：回合结束仍在手卡 → 你受 3 伤（同样排弃手牌之前）
		# R314 储物箱（6044）：持有 → 回合结束**不弃手牌**（keep_all）。
		# 日志分开写：读者要能一眼看出「这次一张都没弃，是因为道具」。
		var chest_keep:= self_relics.has(STORAGE_RELIC_ID)
		var n:= state.discard_hand(chest_keep)
		if chest_keep:
			_log("储物箱：回合结束不弃手牌（保留 %d 张）" % state.hand.size())
		else:
			_log("回合结束：弃掉 %d 张手牌" % n)
		# 使魔之夜的乌鸦只在给的那一回合免费 → 回合结束清掉免费名单
		if not state.turn_free.is_empty():
			state.turn_free.clear()
		# ⚠️ 魔像术（9079）自 R1009 起改「本局 -1」，**不再进这张表**（走 card_discount）；
		# 这张表现在只服务影魔 8007 / 报废 8071 / 取牌类，照旧清空。
		if not state.turn_card_discount.is_empty():
			state.turn_card_discount.clear()
		# R276：随心组装 9144「变化出的盟友卡本回合 -1」同样只在当回合有效
		if not state.hand_cost_turn.is_empty():
			state.hand_cost_turn.clear()
		# 契约签订者（8024）的本回合手卡涨价同样只在当回合有效
		state.turn_card_raise = 0
		# 回转（9089）抽到的牌只在抽到的那个回合免弃
		if not state.turn_keep.is_empty():
			state.turn_keep.clear()
		# 夜行（9155，R232）：本回合免费用 / 出牌上限都只在本回合有效
		state.turn_all_free = false
		state.turn_cannon_free = false   # R271 代达罗斯：本回合手卡炮击 0 费，回合结束失效
		state.card_play_cap = 0


		_rice_used = false
		turn_spell_bonus = 0
		# R316 极速：敌人易伤也是「本回合」限定 —— 与我方其它一次性 buff 一起清。
		_rapid_enemy_bonus = 0
		# R317 身法：出牌限制同样只到本回合结束。
		_no_unit_play_this_turn = false
	else:
		state.opp_hand_count = 0


	# 活力转移 / 地狱猫 / 鲜血堡垒（R55）：**费用清零之前**结算本回合没用完的剩余费用。
	_end_turn_surplus(current_side)

	if current_side == SIDE_SELF:
		state.energy = 0
	else:
		state.opp_energy = 0
	_wanted_tick()   # R525 通缉令：第 12 个回合结束时敌方自毁
	if over:
		return
	var nxt:= SIDE_OPPONENT if current_side == SIDE_SELF else SIDE_SELF
	# R810 缺陷时钟：跳过对手 → 下一个仍是我方回合。敌方回合传 true 时按原逻辑走
	# （没有「跳过自己」这种语义，别让它把回合卡死）。
	if skip_enemy and current_side == SIDE_SELF:
		nxt = SIDE_SELF
	_begin_turn(nxt)


func battle_end_rewards() -> Dictionary:
	## R351：战斗结束后由**效果卡**给出的额外收益。
	##   月亮 9180 → 奖励界面多一条「从卡组删除一张卡」；
	##   硬币 9181 → 额外获得 `value` 金币（R390 起卡面写 40，费用 2）。
	## 返回 {"moon": bool, "coin": int}（没打出就是 {"moon": false, "coin": 0}）。
	## ⚠️ 不叠加：效果区里有多张同名也按**一张**算 —— 与自愈（9065）同一口径。
	var m := false
	var coin := 0
	for c: CardData in state.effects:
		if c == null:
			continue
		if c.id == MOON_CARD_ID:
			m = true
		elif c.id == COIN_CARD_ID:
			coin = maxi(coin, maxi(1, c.value))
	return {"moon": m, "coin": coin}


func battle_end_heal() -> int:


	var amount:= 0
	# 自愈（9065）：**不叠加** —— 效果区无论有几张，都只按一张结算。
	var heal_val:= 0
	for c: CardData in state.effects:
		if c.traits.has(SELF_HEAL_TRAIT):
			heal_val = maxi(heal_val, maxi(1, c.value))
	amount += heal_val
	var peach:= 0
	if self_relics.has(PEACH_RELIC_ID):
		peach = PEACH_BATTLE_HEAL
		# 黄桃罐头：每次战斗结束最大生命 +1（先抬上限，回复才吃得进新上限）。
		state.max_hp_self += PEACH_MAX_HP_GAIN
	amount += peach   # 黄桃罐头：每次战斗结束回复 6 点生命
	if amount <= 0:
		return 0
	var before:= state.hp_self
	state.hp_self = mini(state.max_hp_self, state.hp_self + amount)
	var healed:= state.hp_self - before
	_log("战斗结束结算：回复 %d 点生命（%d → %d）" % [healed, before, state.hp_self])
	action.emit("self_heal", {"healed": healed, "hp": state.hp_self, "peach": peach,
			"max_gain": PEACH_MAX_HP_GAIN if peach > 0 else 0})
	return healed


func effect_counter(c: CardData) -> int:


	if c == null:
		return -1
	if c.traits.has(STONESKIN_TRAIT):
		return _stoneskin_left
	return -1


func can_pay(cost: int, side:= SIDE_SELF) -> bool:


	if side == SIDE_SELF:
		cost = maxi(0, cost - state.self_cost_reduction)
	return state.energy_of(side) >= cost


func cost_of(card: CardData, side:= SIDE_SELF) -> int:



	# 夜行（9155，R232）：本回合我方所有卡费用为 0 —— 放在最前，X 费卡也一并免费。
	# ⚠️ R625：**卡面写死的费用下限**仍要压住夜行 —— 这里过一层 `_cost_floor`，不再裸 return 0。
	#    否则「回响」9102（卡面「费用最低为 1」）在夜行回合变 0 费：它每次结算完都返回手卡，
	#    于是 1 张牌就能无限回手（每轮对全体敌人 2 伤 + 本回合降力 1），下限形同不存在。
	if side == SIDE_SELF and state.turn_all_free:
		return _cost_floor(card, 0)
	# X 费卡（流星雨 9083）：费用 = 该方当前剩余的**全部费用**（显示=判定=实扣 都读这里）。
	if card != null and card.x_cost:
		return maxi(0, state.energy_of(side))
	# 使魔之夜的乌鸦：只在本回合免费（回合结束 turn_free 清空 → 恢复原价）
	if state.turn_free.has(card):
		return _cost_floor(card, 0)
	# 「在手牌里期间免费」（R89 无限装甲 8038 供能的改造牌）：
	# ⚠️ 判据是**这张卡此刻还在不在手牌里**，不是回合 —— 所以打出 / 弃掉后自动恢复原价，
	# 不需要在那 10 处离手口逐个清标记。放在 X 费判定**之后**：X 费卡费用由剩余费用决定，
	# 已经是 0 了不需要管；但若一张 X 费卡被标记，它仍按 X 费口径（更符合卡面）。
	if card != null and state.hand_free.has(card) and state.hand.has(card):
		return _cost_floor(card, 0)
	var c:= card.cost
	if side == SIDE_SELF:
		c -= state.self_cost_reduction
		c -= _coord_discount(card)
		c -= _tiger_discount(card)
		c -= _dove_discount(card)
		c -= _arcane_charm_discount(card)
		c -= _demon_discount(card)
		c -= _iron_fence_discount(card)
		c -= _sprite_effect_discount(card)
	c -= _quick_strike_discount(card)
	c -= _frenzy_discount(card, side)
	c -= _instance_discount(card, side)
	c -= _turn_instance_discount(card, side)
	c -= _magic_core_discount(card, side)
	c -= _void_lord_discount(card, side)
	c -= _field_allies_discount(card, side)   # R523 土元素 -2/盟友；R563 传承记忆 -1/盟友
	# R271：**手卡内减费**（谟涅摩叙涅「随机变化入手 -2」）——
	# 判据 = 这张卡此刻还在手牌里，离手即自动恢复原价（与 hand_free 同一条路）。
	if card != null and state.hand_cost_delta.has(card) and state.hand.has(card):
		c -= int(state.hand_cost_delta[card])
	# R276：**本回合**的手卡内减费（随心组装 9144 变出来的盟友卡 -1）——
	# 与上面同一判据（还在手牌里才生效），区别只在这张表会在 end_turn 被清空。
	if card != null and state.hand_cost_turn.has(card) and state.hand.has(card):
		c -= int(state.hand_cost_turn[card])
	# 契约签订者（8024，R63）：本回合手卡全体**涨价** +N —— 放在所有减费之后，
	# 这样它压得住前面的各种 -1 / -X，且显示 = 判定 = 实扣仍统一走这里。
	if side == SIDE_SELF and card != null and state.turn_card_raise > 0:
		c += state.turn_card_raise
	# R223 难度 5「疲惫」诅咒（9149）：**在手牌里期间**所有技能卡费用 +1。
	# 判据 = 手里有没有诅咒卡（按卡种判、不按 id 硬编码，跟次元/字段一个路子）；
	# 放在契约签订者之后 —— 两者都是涨价，顺序不影响最终值。
	if side == SIDE_SELF and card != null and card.is_spell() and _hand_has_curse():
		c += FATIGUE_COST_RAISE
	# R271 代达罗斯 8060：「本回合，你手卡里的「聚能炮击」费用为 0」——
	# 放在**最后**（压得住契约签订者的涨价，因为卡面写的就是「为 0」）；回合结束清空。
	if side == SIDE_SELF and state.turn_cannon_free and card != null \
			and card.id == ENERGY_CANNON_ID and state.hand.has(card):
		c = 0
	# R756 代偿（9252）：「这张卡在手卡时，**其他**手卡费用 +1」——
	# 与「疲惫」同一条路（只在手牌里生效、离手即恢复原价），排在所有减费之后。
	# ⚠️ `_hand_has_compensation(card)` 把「正在算费用的这一张」排除在外：
	#    代偿自己不吃自己那 +1。
	if side == SIDE_SELF and card != null and _hand_has_compensation(card):
		c += COMP_COST_RAISE
	# R458 咒缚（6058）：**本场战斗的第一张卡 -CURSE_DISCOUNT 费**（R497 由「归 0」改来）——
	# 放在最后一步：减的是「含上面所有涨价之后」的账面费用，不会被随后的涨价抵掉。
	# 判据带 `state.hand.has(card)`：只对**此刻还在手里**的卡生效（打出 / 弃掉后自动恢复原价，
	# 不必在离手口逐个清标记）。下限由末尾 `maxi(0, c)` 兜住（1 费卡 → 0，不会为负）。
	if side == SIDE_SELF and state.curse_free and card != null and state.hand.has(card):
		c -= CURSE_DISCOUNT
	return _cost_floor(card, maxi(0, c))


const FATIGUE_COST_RAISE := 1   ## R223：手牌里有诅咒「疲惫」时，所有技能卡费用 +1
## R231：涨价判据的**卡面 trait**。⚠️ 不能按 `is_curse()` 判 —— 诅咒家族多了
## 「破绽」（9154，2 费打出无效果），它若也触发「技能卡 +1」就等于白送了它一条
## 卡面没写的效果（用户口径只有「打出无效果」）。按 trait 判仍不写死 id：
## 将来要是给「疲惫」换皮，只要留着这个 trait 就照样生效。
const FATIGUE_TRAIT := "疲惫"

func _hand_has_trait(t: String) -> bool:
	## 手牌里是否有一张带 `t` 这个**卡面 trait** 的卡（涨价类判据的唯一口）。
	for c: CardData in state.hand:
		if c != null and c.traits.has(t):
			return true
	return false


func _hand_has_curse() -> bool:
	## 当前手牌里是否有「疲惫」（9149）—— R223 难度 5 的涨价判据。
	return _hand_has_trait(FATIGUE_TRAIT)


func _hand_has_compensation(self_card: CardData = null) -> bool:
	## R756 代偿（9252）：「这张卡在手卡时，**其他**手卡费用 +1」的判据。
	## `self_card` = 正在算费用的那一张（代偿自己不吃自己那 +1）。
	## ⚠️ 只看手牌，不看场上 / 弃牌区 —— 卡面写的就是「在手卡时」。
	for c: CardData in state.hand:
		if c != null and c != self_card and c.traits.has(COMP_COST_TRAIT):
			return true
	return false


func _cost_floor(card: CardData, cost: int) -> int:
	## 个别卡的费用下限（显示 = 判定 = 实扣 都走 cost_of，所以只在这里兜一层）：
	## 回响（9102）「此卡最低 1 费」—— 它使用后回手，没有下限就成了 0 费无限回手。
	if card != null and card.id == ECHO_ID:
		return maxi(cost, ECHO_MIN_COST)
	return cost


func _play_cap_blocked() -> String:
	## 夜行（9155，R232）：本回合我方出牌上限（含夜行本身）。"" = 未达上限。
	if state.card_play_cap > 0 and state.self_card_plays >= state.card_play_cap:
		return "夜行：本回合使用卡牌已达 %d 张上限" % state.card_play_cap
	return ""


func _charge_up_text(v: int) -> String:
	## 蓄势（9156，R232）的卡面文案：始终显示当前伤害 v（随剩余费用成长）。
	return "造成 %d 点伤害。回合结束时，每有 1 点未使用的费用，手牌的此卡本局伤害 +3。" % v


func _charge_up_grow(left: int) -> void:
	## 蓄势（9156，R232）：回合结束、费用清零之前，手卡里每张「蓄势」按剩余费用涨伤害。
	if left <= 0:
		return
	for c: CardData in state.hand:
		if c.id == CHARGE_UP_ID:
			c.value += left * CHARGE_UP_PER_ENERGY
			c.effect_text = _charge_up_text(c.value)
			_log("蓄势：剩余费用 %d → %s 伤害 +%d（现 %d）" % [
				left, c.card_name, left * CHARGE_UP_PER_ENERGY, c.value])
			action.emit("charge_up", {"card": c, "left": left, "value": c.value})


func can_pay_card(card: CardData, side:= SIDE_SELF) -> bool:
	# X 费卡（流星雨 9083）：**任何时候都能打** —— 0 费用时 X 记 0（R124 用户口径：
	# 「费用为 X 的牌即使当前没有费用也能使用，那个场合 X 当作 0 计算」）。
	# ⚠️ 这里**不再**要求 energy >= 1：要不要空放由玩家自己决定，卡照常离手进弃牌区。
	if card != null and card.x_cost:
		return true
	return state.energy_of(side) >= cost_of(card, side)


func _coord_discount(card: CardData, side:= SIDE_SELF) -> int:
	if card.id != COORD_ATTACK_ID:
		return 0
	return _ally_count(side)


func _instance_discount(card: CardData, side:= SIDE_SELF) -> int:


	if side != SIDE_SELF:
		return 0
	return int(state.card_discount.get(card, 0))


func _turn_instance_discount(card: CardData, side:= SIDE_SELF) -> int:


	## 本回合这张**手卡**的减费（影魔 8007 / 报废 8071 / 取牌类；我方回合结束清空）。
	## ⚠️ 魔像术 9079 自 R1009 起改「本局 -1」，已搬去 `card_discount`，不在本表。
	if side != SIDE_SELF:
		return 0
	return int(state.turn_card_discount.get(card, 0))


func _golem_cut_this_turn(card: CardData) -> bool:
	## R1009 魔像术（9079）：「每回合第一次用技能卡」的幂等判据。
	## 减费本身是**本局累减**（`state.card_discount`），但触发仍限每回合一次 ——
	## 所以另用 `golem_cut_turn` 记「上次触发时的己方回合号」。
	## ⚠️ 按回合号而不是「回合结束清零」：续档 / 演示重放丢钩子也不会多送一次
	##    （口径同 `haste_pick_turn_self` / 传承记忆 `legacy_turn`）。
	if card == null:
		return false
	return int(state.golem_cut_turn.get(card, -1)) == state.self_turn_no


func _turn_discount_taken(card: CardData) -> bool:
	## R624（店长口径）：**同一张卡一个回合只能吃一次减费**。
	## 判据 = 两张「回合级减费表」里这张卡是否已经有正数项：
	##   * `turn_card_discount` —— 影魔 8007 / 报废 8071 / 取牌类（魔像术 9079 R1009 已搬走）；
	##   * `hand_cost_turn`     —— 雪豹 8081 / 机械臂 6065 / 随心组装 9144 / 森林的朋友们 9183。
	## ⚠️ **负数 = 涨价**（不眠 9101 的「0 费卡本回合 +1」），不占减费额度 ——
	##    涨过价的卡本回合仍然可以被减一次。
	## ⚠️ 永久减费（`card_discount`：陨石术 9077 / 灵魂收割者）刻意不在判据里：
	##    那是「本场一直累加」的记账，与回合无关，也没有「一回合一次」的卡面语义。
	## ⚠️ 新入手 / 刚变化出来的卡（机械臂 / 森林的朋友们 / 随心组装 / 取牌）天然是新实例，
	##    判据必为 false —— 那几个写入点不需要再单独判一次。
	if card == null:
		return false
	var by_turn := int(state.turn_card_discount.get(card, 0))
	var by_hand := int(state.hand_cost_turn.get(card, 0))
	return by_turn > 0 or by_hand > 0


func _magic_core_discount(card: CardData, side:= SIDE_SELF) -> int:


	## 魔力核心（9076）：每回合使用的**第一张技能卡**费用 -1（效果区多张本卡不叠加）。
	if side != SIDE_SELF or not card.is_spell():
		return 0
	if state.self_skill_plays > 0:
		return 0
	if _trait_copies(state.effects, MAGIC_CORE_TRAIT) <= 0:
		return 0
	return MAGIC_CORE_DISCOUNT


func _magic_tower_bonus(side: String, card: CardData) -> int:


	## 魔法塔（9075）：该方场上每有一座塔，伤害类技能的「原本费用每 1 点」就 +1 伤。
	## 按 card.cost（原始费用）加成，和鸭之眼 6009 同理 —— 临时减费不会把加成吃掉。
	if card == null:
		return 0
	var towers:= 0
	for p: Placement in state.board.values():
		if p.owner == side and p.card.traits.has(MAGIC_TOWER_TRAIT):
			towers += 1
	if towers <= 0:
		return 0
	return towers * maxi(0, card.cost)


func _void_lord_presence(side: String) -> int:
	## 风元素（9082）：该方场上有几张本卡。
	var n:= 0
	for p: Placement in state.board.values():
		if p.owner == side and p.card.traits.has(VOID_LORD_TRAIT):
			n += 1
	return n


func _void_lord_owned(side:= SIDE_SELF) -> bool:
	## 该方**拥有**风元素（场上 / 手卡 / 牌库 / 弃牌区任意一处有本卡）。
	## 用于把「对敌伤害计数」限定在真的持有本卡的一方。
	for p: Placement in state.board.values():
		if p.owner == side and p.card.traits.has(VOID_LORD_TRAIT):
			return true
	for zone: Array[CardData] in [state.hand, state.deck, state.discard]:
		for c: CardData in zone:
			if c.id == VOID_LORD_ID:
				return true
	return false


func _void_lord_discount(card: CardData, side:= SIDE_SELF) -> int:
	## 风元素（9082）的两条费用机制：
	## ① 只要这张卡在场，该方的技能牌费用 -1（多张叠加：按场上本卡张数算）；
	## ② 本次对战中每用技能牌对敌方造成一次伤害，手卡里的本卡费用 -1（战斗内累计）。
	var d:= 0
	if card.is_spell():
		d += _void_lord_presence(side) * VOID_LORD_PRESENCE_DISCOUNT
	if card.id == VOID_LORD_ID:
		d += state.void_dmg_spells * VOID_LORD_DMG_DISCOUNT
	return d


func _field_allies_discount(card: CardData, side:= SIDE_SELF) -> int:
	## 「场上每有 1 个己方盟友 → 手卡中的本卡 -N 费」的**唯一口**（R523 土元素 / R563 传承记忆）。
	## 与 9218（按「本次战斗用过的盟友**张数**」记账、离手也照算）刻意不同：
	## 这条卡面写的是「场上每存在一个己方盟友」「持续性，取当前数量」—— 所以是**实时**
	## 读场上数量，盟友被打掉就立刻涨回去，不需要任何全局计数。
	##   * 土元素 9235（R523）：-2 / 盟友
	##   * 传承记忆 9078（R563）：-1 / 盟友
	## ⚠️ 判据带 `state.hand.has(card)`：只对此刻还在手里的那一份生效（打出 / 弃掉后恢复原价）。
	if side != SIDE_SELF or card == null:
		return 0
	var per := 0
	if card.id == EARTH_PRIMAL_ID:
		per = EARTH_PRIMAL_COST_DOWN
	elif card.id == LEGACY_ID:
		per = LEGACY_FIELD_COST_CUT
	if per <= 0 or not state.hand.has(card):
		return 0
	return _ally_count_on_field(SIDE_SELF) * per


func _ally_count_on_field(side: String) -> int:
	## 该方场上**活着的盟友**数量（不含工事 / 场地 —— 场地根本不在 board 上）。
	## 只给「按场上数量算」的卡用（土元素 9235 / 传承记忆 9078 的费用）。
	var n := 0
	for cell: Vector2i in state.board:
		var q: Placement = state.board[cell]
		if q != null and q.owner == side and q.health > 0 \
				and q.card != null and q.card.kind == "盟友":
			n += 1
	return n


func _earth_primal_enter(p: Placement) -> void :
	## 「土元素」9235（R523，8 费**史诗**盟友 5/13/1/1，带「留手」+ 嘲讽）：
	##   入场时，对**敌方单位**分配 3X 点伤害，由近及远；一个目标吃满它当前的生命后
	##   把剩下的分给下一个（伤害溢出继续分配）。
	##   X = 本次战斗中我方使用过的盟友数（同名多次使用就多次计数），**含本卡自己**。
	## ⚠️ X 为什么要 +1：`_note_card_played()` 在 `play_from_hand` **收尾**才累加，走到这里
	##   时本卡还没记上；不 +1 的话「第一个盟友就是土元素」会打出 0 伤害。
	## ⚠️ 池子按**分配量**扣，不按实际落地量扣：目标有减伤时只是它自己更耐打，漏出来的
	##   点数不会再分给下一个（否则同一笔伤害会被减伤「复制」一份，AOE 总量凭空变多）。
	## ⚠️ 只打**场上的敌方单位**，不直击敌方 HP（与激光扫射 9172 / 风妖精 6042 同口径）。
	var here: Vector2i = _cell_of(p)
	var x: int = state.self_ally_plays + 1
	var pool: int = EARTH_PRIMAL_PER_ALLY * x
	var rest: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var q: Placement = state.board[cell]
		if q != null and q.owner != SIDE_SELF and q.health > 0:
			rest.append(cell)
	if rest.is_empty():
		_log("土元素：本次战斗用过 %d 张盟友 → %d 点伤害，场上没有敌方单位（落空）" % [x, pool])
		action.emit("earth_primal", {"cell": here, "x": x, "total": pool,
				"hits": 0, "left": pool})
		return
	# 由近及远；距离相同按格子序 —— 回放 / 同种子必须逐帧一致（与 `laser_sweep` 同一条纪律）。
	var ordered: Array[Vector2i] = []
	while not rest.is_empty():
		var best := 0
		for i in range(1, rest.size()):
			var d_new: int = manhattan(rest[i], here)
			var d_old: int = manhattan(rest[best], here)
			if d_new < d_old or (d_new == d_old and rest[i] < rest[best]):
				best = i
		ordered.append(rest[best])
		rest.remove_at(best)
	var plan: Array = []
	var left: int = pool
	var hits := 0
	var seq := 0
	for cell: Vector2i in ordered:
		if left <= 0:
			break
		var q: Placement = state.board.get(cell, null)
		if q == null or q.health <= 0:
			continue
		var chunk: int = mini(left, q.health)
		plan.append({"target": q, "amount": chunk, "source": "土元素", "src": here, "random": false})
		seq += 1
		hits += 1
		left -= chunk
	for hit: Dictionary in plan:
		hit["count"] = plan.size()
		if defer_primal_effects:
			primal_queue.append(hit)
		else:
			_hit_unit(hit.target, int(hit.amount), "土元素", true, false)
	_destroy_dead()
	_log("土元素：本次战斗用过 %d 张盟友 → 分配 %d 点伤害（%d 个目标，剩 %d）"
			% [x, pool, hits, left])
	action.emit("earth_primal", {"cell": here, "x": x, "total": pool,
			"hits": hits, "left": left})


func _fire_primal_enter(p: Placement) -> void :
	## 「火元素」9236（R523，2 费**稀有**盟友 7/3/1/1；R957c 由 4/6 上调为 7/3）：
	##   入场时清空**自己**的抽牌堆 / 手卡 / 弃牌区里的**所有诅咒**，每清 1 张 →
	##   对随机一个敌人造成 2 点伤害。
	## R569：清算逻辑抽到唯一口 `_purge_self_curses` —— 组合动作 `purge_curse` 与这里共用。
	## 火元素既能当承载体（原卡 id 钩子走这里）、也能被拖进组合的下半（走 assemble），
	## 两处各写一遍必然走形。
	var r := _purge_self_curses(FIRE_PRIMAL_DMG, "火元素", _cell_of(p))
	action.emit("fire_primal", {"cell": _cell_of(p), "purged": int(r.get("purged", 0)),
			"hits": int(r.get("hits", 0)), "dmg": FIRE_PRIMAL_DMG})


func _purge_self_curses(dmg: int, tag: String, src := Vector2i(-1, -1)) -> Dictionary:
	## R569：「清除你的抽牌堆、手卡、弃牌区中的所有诅咒；每清除 1 张，对随机一个敌人
	## 造成 N 点伤害」的**唯一实现口** —— 火元素入场（`_fire_primal_enter`）与组合动作
	## `purge_curse` 都走这里。返回 {"purged": 清除张数, "hits": 实际命中次数}。
	## ⚠️ 诅咒按 `CardData.is_curse()`（kind == "诅咒"）判，不写死 id —— 以后加新诅咒自动吃到。
	## ⚠️ 三个区域都只动**自己的**：敌方往我们这边塞的诅咒是「我们的」，照清；
	##   敌方自己手里的诅咒不碰（卡面写的是「你的」）。
	## ⚠️ 随机目标**每次重新捞一遍活着的敌人**：上一张把某只打死之后，它不该再被抽中。
	var purged := 0
	var kept_deck: Array[CardData] = []
	for c: CardData in state.deck:
		if c != null and c.is_curse():
			purged += 1
		else:
			kept_deck.append(c)
	state.deck = kept_deck
	var kept_hand: Array[CardData] = []
	for c: CardData in state.hand:
		if c != null and c.is_curse():
			purged += 1
		else:
			kept_hand.append(c)
	state.hand = kept_hand
	var kept_discard: Array[CardData] = []
	for c: CardData in state.discard:
		if c != null and c.is_curse():
			purged += 1
		else:
			kept_discard.append(c)
	state.discard = kept_discard
	if defer_primal_effects and tag == "火元素":
		for i in purged:
			primal_queue.append({"random": true, "amount": dmg, "source": tag, "src": src, "count": purged})
		return {"purged": purged, "hits": 0}
	var dealt := 0
	for i in purged:
		var alive: Array[Vector2i] = []
		for cell: Vector2i in state.board:
			var q: Placement = state.board[cell]
			if q != null and q.owner != SIDE_SELF and q.health > 0:
				alive.append(cell)
		if alive.is_empty():
			break
		alive.sort()
		var tgt: Placement = state.board.get(alive[rng.randi_range(0, alive.size() - 1)], null)
		if tgt == null or tgt.health <= 0:
			continue
		_hit_unit(tgt, dmg, tag, true, false, dealt)
		dealt += 1
		if tgt.health <= 0:
			_destroy_dead()
	_log("%s：清除 %d 张诅咒 → 对随机敌人造成 %d 次 %d 点伤害" % [tag, purged, dealt, dmg])
	return {"purged": purged, "hits": dealt}


func _mark_spell_enemy_hit() -> void :
	## 风元素（9082）伤害计数：只有在**技能结算窗口内**、且伤害落在**敌方**身上时才记一笔。
	## 调用点 = 三个伤害下沉处（_hit_unit / _damage_player / _op_deal_damage）。
	if _spell_active:
		_spell_hit_enemy = true


func _mark_spell_damage() -> void :
	## R490 陨石术（9077）减费计数：技能结算窗口内**每落地一段实际伤害**记一笔 —— **不分敌我**。
	## 「一段」= 一次真正扣掉血的下沉：
	##   * `_hit_unit`           打单位（技能打自家单位也算）；
	##   * `_op_deal_damage`     单目标技能（龙息 / 弹跳飞刀这类不走 _hit_unit 的）；
	##   * `_damage_player`      两条分支都算（敌方 HP、以及陨石术砸到**己方** HP 行）。
	## ⚠️ 与 `_mark_spell_enemy_hit` 并列而**不合并**：风元素 9082 的卡面是「造成伤害」按
	##    **技能次数**算（一个 bool），陨石术是「每次造成伤害」按**段数**算（一个计数）。
	## ⚠️ 只在 `_spell_active` 窗口内累加：普通攻击 / 陷阱 / 回合结束侵蚀都打不进来。
	if _spell_active:
		_spell_dmg_hits += 1


func _arcane_charm_discount(card: CardData, side:= SIDE_SELF) -> int:


	if side != SIDE_SELF or not self_relics.has(ARCANE_CHARM_RELIC_ID):
		return 0
	if not card.is_effect() or state.self_effect_plays > 0:
		return 0
	return ARCANE_CHARM_DISCOUNT


func _demon_discount(card: CardData) -> int:
	## 水元素 9068「自己场上每有一张效果卡，这张卡费用 -1」的唯一口。
	## R970b：产物（`id` 归 0）靠 `assemble.passive.cost_per_self_effect` 接住这条 ——
	## 水元素当**上半**时这是它自带的永续减费，必须跟到产物上（与老虎 9038 同一条口径）。
	var per := 1 if card.id == AETHER_DEMON_ID else 0
	if per <= 0 and not card.assemble.is_empty():
		per = int((card.assemble.get("passive", {}) as Dictionary).get("cost_per_self_effect", 0))
	if per <= 0:
		return 0
	return state.effects.size() * per


func _iron_fence_discount(card: CardData) -> int:


	if card.id != IRON_FENCE_SPELL_ID:
		return 0
	return state.self_effect_plays


func _sprite_effect_discount(card: CardData) -> int:
	if not card.is_effect():
		return 0
	return state.self_next_effect_reduction


func _ally_count(side: String) -> int:
	var n:= 0
	for p: Placement in state.board.values():
		if p.owner == side and p.card.kind == "盟友":
			n += 1
	return n


func _tiger_discount(card: CardData) -> int:
	## 老虎 9038「自己弃牌区每有一个盟友，这张卡费用 -1」的唯一口。
	## R970b：产物（`id` 归 0）靠 `assemble.passive.cost_per_discard_ally` 接住 ——
	## 老虎当**上半**时减费照样生效（用户报「老虎作为上半没有减费」）。
	## ⚠️ 老虎当**属性槽（①）**时**不**继承：`passive` 只从上半取（R637 口径），
	##    别把这里改成读 `base` 的 affix / trait。
	var per := 1 if card.id == TIGER_ID else 0
	if per <= 0 and not card.assemble.is_empty():
		per = int((card.assemble.get("passive", {}) as Dictionary).get("cost_per_discard_ally", 0))
	if per <= 0:
		return 0
	var n:= 0
	for c: CardData in state.discard:
		if c.kind == "盟友":
			n += 1
	return n * per


func _quick_strike_discount(card: CardData) -> int:
	if card.kind != "盟友":
		return 0
	return state.self_ally_cost_reduction


func _dove_discount(card: CardData) -> int:
	if card.kind != "盟友":
		return 0
	return state.self_next_ally_reduction


func _frenzy_discount(card: CardData, side:= SIDE_SELF) -> int:
	if card.id != FRENZY_ID:
		return 0
	return FRENZY_DISCOUNT if _ally_count(side) >= FRENZY_ALLY_MIN else 0


func _wisdom_rebate(side: String) -> int:
	## R663 智慧（9005）：**自己效果卡区有至少 2 张卡**时，回复 1 点费用。
	## 判据只看「此刻效果区张数」：技能卡不进效果区（打出时它已离开手牌，也没 append 到
	## effects），所以这张牌自己不算数，读到的是打出之前的存量。
	## 敌方 AI 走同一条判定（读 enemy_effects），实现与表现不会两处漂移。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	if zone.size() < WISDOM_REBATE_ZONE_MIN:
		return 0
	if side == SIDE_SELF:
		state.energy += WISDOM_REBATE_ENERGY
	else:
		state.opp_energy += WISDOM_REBATE_ENERGY
	_log("智慧：效果区 %d 张（≥%d）→ 回复 %d 点费用" % [
			zone.size(), WISDOM_REBATE_ZONE_MIN, WISDOM_REBATE_ENERGY])
	return WISDOM_REBATE_ENERGY


func _nature_force(side: String) -> String:


	var n:= NATURE_FORCE_BASE + _ally_count(side)
	if side == SIDE_SELF:
		state.energy += n
	else:
		state.opp_energy += n
	_log("自然之力：回复 %d 点费用（1 + %d 盟友）" % [n, n - NATURE_FORCE_BASE])
	return "回复 %d 点费用" % n


func _tenacity(side: String) -> String:



	var n:= 0
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p.owner == side and p.card.kind == "盟友":
			p.health += TENACITY_HP
			n += 1
	var who:= "己方" if side == SIDE_SELF else "对方"
	_log("%s坚韧：%d 个盟友生命 +%d" % [who, n, TENACITY_HP])
	return "%d 个己方盟友生命 +%d" % [n, TENACITY_HP]


func _dragon_breath_spell(side: String, target, card: CardData) -> String:


	var p:= _target_placement(side, target)
	if p == null or p.owner == side:
		return "（需要指定一个敌方单位）"
	# R427：带「技能抗性」的目标照样被喷，只是每一口封顶到 3 点（走 `_unit_damage_taken`）。
	var hit:= _spell_dmg(side, DRAGON_BREATH_DMG, card)
	var tname:= p.card.card_name
	var total:= 0
	var hits:= 0
	for i in DRAGON_BREATH_HITS:
		if p.health <= 0:
			break
		# R645：`seg = i` → 界面把 5 段的伤害数字按 150ms 逐段错开（原来全叠成一个字）
		total += _hit_unit(p, hit, "龙息", true, false, -1, i)
		hits += 1
	if p.health <= 0:
		_destroy_dead()
	_log("龙息：对 %s 造成 %d 点伤害（%d 次 × %d）" % [tname, total, hits, hit])
	return "%s -%d（%d 次）" % [tname, total, hits]


func _drill_x(x: int) -> int:
	## R796 钻头（6077）的**唯一口**：X 费卡的效果 X ≥ 6 → X 翻倍。
	## 两处调用，别只改一半：
	##   * 技能（流星雨 9083）→ `play_from_hand` 里的 `_x_spell_value`；
	##   * 单位（枭熊 9213）→ `place()` 里的 `x_unit`（力量 X / 生命 9X）。
	## 「半边生效」是最难查的一类 bug（法术吃了道具、传说卡没吃），所以两边必须同一口。
	## ⚠️ 只放大**效果**，不碰扣费：`_pay()` 依旧吃掉该方全部费用（`cost_of()` 同源），
	##    玩家不会因为拿了钻头就被多收钱。
	if x >= DRILL_X_MIN and RunState.has_relic(DRILL_RELIC_ID):
		return x * 2
	return x


func _meteor_shower(side: String, card: CardData) -> String:


	## 流星雨（9083）：对随机敌人造成 METEOR_SHOWER_DMG 点伤害，重复 X 次
	## （X = 施放时消耗的全部费用，见 use_spell）。每次**独立**随机选目标。
	## 场上没有敌方单位时改为直击敌方 HP（与疾风之力同处理）；
	## 带「技能抗性」的单位照样中点，只是那一颗的伤害封顶到 3 点（R427 起不再整颗拦下）。
	var times:= maxi(0, _x_spell_value)
	if times <= 0:
		# R124：0 费用施放是**合法**的（X 记 0），不是出错 —— 文案据实描述即可。
		return "流星雨：X = 0（没有费用），一颗流星都没落下"
	var hit:= _spell_dmg(side, METEOR_SHOWER_DMG, card)
	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var total:= 0
	var falls:= 0
	for i in times:
		var pool: Array[Vector2i] = []
		for c: Vector2i in state.board:
			if state.board[c].owner == foe:
				pool.append(c)
		pool.sort()
		if pool.is_empty():
			# 场上没有敌方单位：这一颗改为直击敌方 HP
			_damage_player(foe, hit, "流星雨")
			total += hit
			falls += 1
			var hp_row:= 0 if foe == SIDE_OPPONENT else FieldState.BOARD_ROWS - 1
			# R430：带上 `idx` / `total` / `side` / `to_hp` —— 演出侧要按「一批里的第几颗」
			# 把落地时刻错开（引擎同步算完，节奏只能由演出侧排）；
			# `to_hp` = 这一颗是直击 HP 横幅（落在横幅那一行中央，不是某个单位格）。
			action.emit("meteor", {"cell": Vector2i(hp_row, FieldState.BOARD_COLS / 2),
					"dmg": hit, "card": card, "side": side,
					"idx": i, "total": times, "to_hp": true, "unit": null})
			continue
		var t: Vector2i = pool[rng.randi() % pool.size()]
		var q: Placement = state.unit_at(t)
		var dealt:= _hit_unit(q, hit, "流星雨", true, false, -1, i)
		total += dealt
		falls += 1
		_log("流星雨第 %d 颗：命中 %s -%d（剩余 %d）" % [
			i + 1, q.card.card_name, dealt, maxi(0, q.health)])
		# R430：`unit` 是这一颗砸中的 Placement —— 演出侧要拿它冻结卡面生命数字，
		# 等这颗**真正落地**才让数字往下掉（否则 X 颗一打出，血条就是一次性掉完）。
		action.emit("meteor", {"cell": t, "dmg": dealt, "card": card, "side": side,
				"idx": i, "total": times, "to_hp": false, "unit": q})
		if q.health <= 0:
			_destroy_dead()
	var msg:= "流星雨落下 %d 颗，共造成 %d 点伤害" % [falls, total]
	_log(msg)
	return msg

func _link_slash(side: String, target, card: CardData) -> String:
	## 连斩（9272，R799，暗影刺客稀有技能）：X 费，对**同一个目标**造成 7 点伤害 × X 次。
	## ⚠️ 目标中途倒下 → 剩余段数**作废**。每段前必须重查 `p.health`：目标格一空，
	##    `_op_deal_damage` 会把伤害**溢成「对玩家造成 N 伤害」**（它最后那条 `_damage_player`
	##    分支就是干这个的）—— 照抄「按旧格继续打」的写法等于凭空给对手送伤害。
	## ⚠️ 每段都过 `_spell_dmg()`：附魔 / 魔法塔 / 荧光草 对每一刀都生效。
	var p:= _target_placement(side, target)
	if p == null:
		return "（连斩：需要指定一个目标）"
	var n:= maxi(0, _x_spell_value)
	if n <= 0:
		_log("连斩：X = 0（没有费用），一刀都没斩出")
		return "连斩：X = 0，一刀都没斩出"
	var total:= 0
	var hits:= 0
	for _i in n:
		if p.health <= 0:
			break
		var c:= _cell_of(p)
		if c == Vector2i(-1, -1):
			break
		var before:= p.health
		_op_deal_damage(side, _spell_dmg(side, LINK_SLASH_DMG, card), c)
		total += maxi(0, before - p.health)
		hits += 1
	if hits < n:
		_log("连斩：目标在第 %d 刀倒下，剩余 %d 刀作废" % [hits, n - hits])
	var msg:= "连斩 %d 刀，共造成 %d 点伤害" % [hits, total]
	_log("连斩：X = %d → %s" % [n, msg])
	return msg


func _barrage(side: String, card: CardData) -> String:
	## 炮火就位（9273，R799，机械之心史诗技能）：X 费。
	##   ① 将 X 张「聚能炮击」(9145) 加入**抽牌库**；
	##   ② 对所有敌人造成 3 点伤害 × X 次。
	## 两处用**同一个 X**（`_x_spell_value`）—— 钻头 6077 让 X 翻倍时，卡数与伤害一起翻，
	## 这正是卡面「X」的语义；只放大一半就是 R796 反复强调过的那种「最难查的 bug」。
	## 逐格走 `_hit_unit`（护盾 / 减伤 / 光环照常），与激光扫射 9172 / 激发 8077 同口径；
	## 格子先排序，回放 / 同种子必须逐帧一致。只打场上单位，不直击敌方 HP。
	var n:= maxi(0, _x_spell_value)
	if n <= 0:
		_log("炮火就位：X = 0（没有费用），一发都没打出去")
		return "炮火就位：X = 0，一发都没打出去"
	var added:= 0
	if side == SIDE_SELF:
		var repo:= CardRepo.load_json()
		var proto: CardData = repo.get_card(ENERGY_CANNON_ID) if repo != null else null
		if proto == null:
			_log("炮火就位：卡库缺少「聚能炮击」(9145)，加卡部分落空")
		else:
			for _i in n:
				var c:= CardData.from_dict(proto.to_dict())
				c.traits = (c.traits as Array).duplicate()
				_deck_add_random(c)
				action.emit("deck_added", {"card": c, "side": side})
				added += 1
			_log("炮火就位：抽牌库 +%d 张「聚能炮击」（牌库 %d 张）" % [added, state.deck.size()])
	else:
		# 敌方没有真实牌库 → 只推进计数（与幽深回响 / 镜像同口径）
		state.opp_deck_count += n
	var per:= _spell_dmg(side, BARRAGE_DMG, card)
	var total:= 0
	var rounds:= 0
	for _k in n:
		var cells: Array[Vector2i] = []
		for cell: Vector2i in state.board:
			var u: Placement = state.board[cell]
			if u != null and u.owner != side and u.health > 0:
				cells.append(cell)
		if cells.is_empty():
			break
		cells.sort()
		for c2: Vector2i in cells:
			var q: Placement = state.board.get(c2, null)
			if q == null or q.health <= 0:
				continue
			# R1010：同一格在每一轮都会再挨一次 → 带 `seg = _k`（轮次）逐轮错开。
			total += _hit_unit(q, per, "炮火就位", true, false, -1, _k)
		_destroy_dead()
		rounds += 1
	var msg:= "炮火就位：%d 轮 × %d 点伤害，共 %d 点" % [rounds, per, total]
	if added > 0:
		msg += "；抽牌库 +%d 张「聚能炮击」" % added
	_log(msg)
	return msg


func _encore(side: String, card: CardData) -> String:
	## 余音（9274，R800，吟游诗人稀有技能）：X 费 → 将 X 张「音符」(9275) 加入**抽牌库**。
	## X 走 `_x_spell_value`（`use_spell` 在 `_pay` 之前抓取）→ 钻头 6077 的「X ≥ 6 翻倍」
	## 与连斩 9272 / 炮火就位 9273 同源，改一处三张一起变。
	## 音符是 `event_only` 的内部卡：只活在抽牌库里，不进图鉴获得池 / 奖励池 / 商店。
	## 造卡与「聚能炮击」完全一致（`CardData.from_dict(proto.to_dict())` → traits 另拷一份），
	## 顺手发 `deck_added`，界面靠它播塞牌动画。
	var n:= maxi(0, _x_spell_value)
	if n <= 0:
		_log("余音：X = 0（没有费用），一张音符都没塞进去")
		return "余音：X = 0，没有音符加入抽牌库"
	if side != SIDE_SELF:
		# 敌方没有真实牌库（只有抽象计数 opp_deck_count）→ 只推进计数，与「镜像」同口径。
		state.opp_deck_count += n
		_log("余音（敌方）：敌方牌库 +%d 张" % n)
		return "将 %d 张「音符」加入抽牌库" % n
	var repo:= CardRepo.load_json()
	var proto: CardData = repo.get_card(NOTE_ID) if repo != null else null
	if proto == null:
		_log("余音：卡库缺少「音符」(9275)，加卡部分落空")
		return "余音：卡库缺少「音符」"
	var added:= 0
	for _i in n:
		var c:= CardData.from_dict(proto.to_dict())
		c.traits = (c.traits as Array).duplicate()
		_deck_add_random(c)
		action.emit("deck_added", {"card": c, "side": side})
		added += 1
	_log("余音：抽牌库 +%d 张「音符」（牌库 %d 张）" % [added, state.deck.size()])
	return "将 %d 张「音符」加入抽牌库" % added


func _note_spell(side: String) -> String:
	## 音符（9275，R800，吟游诗人内部卡 · 0 费技能 · 次元）：获得 2 点费用，抽 2 张卡。
	## * 加费直接 `state.energy +=`（与应急电源 9170 / 拆解 8049 同口径：
	##   不污染 `self_energy_spent`，当回合允许超额）。
	## * 抽卡只走 `_draw_many` 唯一口：手牌满会 burn 进弃牌区并广播 `hand_full`。
	## * 带「次元」→ 用后进**消耗区**（本场最多用一次）。这不是装饰：若进弃牌区，
	##   音符会被洗回牌库，形成「+2 费 + 抽 2 张」的无限循环。
	if side != SIDE_SELF:
		state.opp_energy += NOTE_ENERGY
		_log("音符（敌方）：+%d 费" % NOTE_ENERGY)
		return "获得 %d 点费用" % NOTE_ENERGY
	state.energy += NOTE_ENERGY
	var n:= _draw_many(NOTE_DRAW)
	_log("音符：+%d 费，抽 %d 张" % [NOTE_ENERGY, n])
	return "获得 %d 点费用，抽 %d 张卡" % [NOTE_ENERGY, n]


func _fire_wall_spell(side: String, target, card: CardData) -> String:


	## 火墙术（9084，R247 起不分敌我）：对一横行的**所有单位**（含施放方自己人）造成
	## FIRE_WALL_DMG 点伤害，并让该行燃烧到施放方的下次回合开始 —— 期间任何单位
	## （不分敌我）移动经过该行 → 再挨 FIRE_WALL_PASS_DMG 点（见 _fire_wall_pass）。
	## 同一个单位从这面火墙上累计最多 `cap` 点（即时 + 经过合计），
	## cap = FIRE_WALL_CAP + 这张卡的实际即时伤害增量（R387，附魔加伤会一起抬高）。
	if not (target is Vector2i):
		return "（需要指定一条横行）"
	var row: int = (target as Vector2i).x
	if row < 0 or row >= FieldState.BOARD_ROWS:
		return "（横行不存在）"
	var dmg:= _spell_dmg(side, FIRE_WALL_DMG, card)
	var pass_dmg:= _spell_dmg(side, FIRE_WALL_PASS_DMG, card)
	# R387：**同一单位上限跟着纸面伤害走** —— 卡面写「最多受到 14 点」，那个 14 就是
	# 这次即时伤害的纸面值。附魔 / 鸭之眼 / 荧光草 … 每多 1 点伤害上限也 +1，
	# 「即时 + 经过」的总量关系保持不变。上限按**这一面火墙**记账（rec["cap"]），
	# 两面火墙各算各的；经过判定见 `_fire_wall_pass()`。
	var cap: int = FIRE_WALL_CAP + maxi(0, dmg - FIRE_WALL_DMG)
	var rec:= {"side": side, "row": row, "pass_dmg": pass_dmg, "cap": cap,
			"dealt": {}}
	var map: Dictionary = rec["dealt"]
	var hits:= 0
	var total:= 0
	_begin_hp_once()
	for col in FieldState.BOARD_COLS:
		var c:= Vector2i(row, col)
		var p: Placement = state.unit_at(c)
		if p == null:
			continue   # R247：不分敌我 —— 自己人站着一样烧
		var dealt:= _hit_unit(p, dmg, "火墙", true, false, -1, -1, Vector2i(-1, -1), 1)
		map[p] = dealt
		total += dealt
		hits += 1
		action.emit("fire_wall_hit", {"cell": c, "dmg": dealt, "card": card})
	_fire_walls.append(rec)
	action.emit("fire_wall", {"row": row, "side": side, "card": card,
			"dmg": dmg, "pass_dmg": pass_dmg, "cap": cap})
	if hits > 0:
		_destroy_dead()
	_end_hp_once()
	_log("火墙术：第 %d 行燃起（%d 个单位共 -%d，不分敌我；经过者 -%d，同一单位上限 %d）" % [
			row, hits, total, pass_dmg, cap])
	return "第 %d 行火墙：%d 个单位 -%d（不分敌我）" % [row, hits, dmg]


func _fire_wall_pass(path: Array[Vector2i]) -> void :


	## 单位移动结束后的火墙判定（**不分敌我**）：path 是 BFS 路径（含起点与终点），
	## 只要路径上「进入过」某条燃烧的横行（起点不算，那是站着不是经过）→ 挨一次灼烧。
	## 同一个单位从同一面火墙上累计最多 rec["cap"] 点（全卡合计上限，R387 起随纸面伤害提升）。
	if _fire_walls.is_empty() or path.size() < 2:
		return
	var p: Placement = state.unit_at(path[path.size() - 1])
	if p == null:
		return
	# R427：带「技能抗性」的单位穿过火墙照样挨灼烧（封顶 3 由 `_unit_damage_taken` 处理）。
	for rec in _fire_walls:
		var row: int = int(rec["row"])
		var crossed:= false
		for i in range(1, path.size()):
			if int(path[i].x) == row:
				crossed = true
				break
		if not crossed:
			continue
		var map: Dictionary = rec["dealt"]
		# R387：上限按**这一面火墙**算（rec["cap"]）；旧录像 / 旧数据没有这个键时
		# 退回常量，行为与以前一致。
		var cap: int = int(rec.get("cap", FIRE_WALL_CAP))
		var used: int = int(map.get(p, 0))
		var left: int = cap - used
		if left <= 0:
			_log("火墙：%s 已吃满 %d 点，本次不再受伤" % [p.card.card_name, cap])
			continue
		var dmg: int = mini(int(rec["pass_dmg"]), left)
		var real:= _hit_unit(p, dmg, "火墙", true, false, -1, -1, Vector2i(-1, -1), 1)
		map[p] = used + real
		_log("火墙：%s 穿过第 %d 行 → -%d（这面火墙累计 %d/%d）" % [
				p.card.card_name, row, real, used + real, cap])
		action.emit("fire_wall_pass", {"cell": path[path.size() - 1],
				"dmg": real, "card": p.card})
		if p.health <= 0:
			_destroy_dead()
			return


func _on_unit_placed(p: Placement) -> void :
	## `FieldState.place()` 的落位回调（R840）。
	## 火墙在场期间**新落地**的单位 → 与「走进来」同价挨一次灼烧。
	## 判据在 `_fire_wall_enter()` 里（`dealt` 账本上没有这个实例 = 刚入场）。
	if p == null:
		return
	# R1053 滚球：友方单位「在此格使用」（从手牌打出 / 召唤落地）→ 拾起该格的滚球。
	# ⚠️ 放在火墙早退之前：没有火墙时这条也要跑。
	if p.card != null:
		var rb_cell := _cell_of(p)
		if rb_cell.x >= 0 and p.owner == str(state.field_owner.get(rb_cell, SIDE_SELF)):
			var rb_f: CardData = state.field_at(rb_cell)
			if rb_f != null and rb_f.id == ROLL_BALL_ID:
				_roll_ball_pickup(rb_cell, "使用")
	if _fire_walls.is_empty():
		return
	_pending_fire_enter.append(p)
	_flush_fire_enter()


func _flush_fire_enter() -> void :
	## 把队列里的单位逐个结算（防重入）：结算过程中再入队的，由这一轮 while 继续跑完。
	if _fire_enter_busy:
		return
	_fire_enter_busy = true
	var guard:= 0
	while not _pending_fire_enter.is_empty() and guard < 64:
		guard += 1
		_fire_wall_enter(_pending_fire_enter.pop_front())
	_pending_fire_enter.clear()
	_fire_enter_busy = false


func _fire_wall_enter(p: Placement) -> void :
	## R840（店长口径「在火墙留下的火焰范围内入场的卡也需要受到伤害」）：
	## 火焰持续期间**新入场**的单位 → 挨 `pass_dmg`（与走过火线同价），
	## 并计入这面火墙的单位上限 `rec["cap"]`（R387 口径）。
	## 判据 = `rec["dealt"]` 里**没有这个实例**：施放当场就站在这一行的已经记过账
	## （`_fire_wall_spell()`），走进来的由 `_fire_wall_pass()` 记过账 —— 只剩「刚落地」的没记。
	## ⚠️ 不分敌我（与施放 / 经过同一口径）。
	## ⚠️ 走 `_hit_unit()`：减伤链 / 护甲 / 技能抗性封顶 3 照常生效，不能绕过。
	if p == null or _fire_walls.is_empty() or p.health <= 0:
		return
	var cell:= _cell_of(p)
	if cell.x < 0 or state.unit_at(cell) != p:
		return
	for rec in _fire_walls:
		if int(rec["row"]) != cell.x:
			continue
		var map: Dictionary = rec["dealt"]
		if map.has(p):
			continue
		var cap: int = int(rec.get("cap", FIRE_WALL_CAP))
		var dmg: int = mini(int(rec["pass_dmg"]), cap)
		if dmg <= 0:
			continue
		map[p] = 0   # 先占位：扣血过程中若再触发落位（连锁召唤），不会把这一下重复烧两次
		var real:= _hit_unit(p, dmg, "火墙", true, false, -1, -1, Vector2i(-1, -1), 1)
		map[p] = real
		_log("火墙：%s 踏入第 %d 行 → -%d（这面火墙累计 %d/%d）" % [
				p.card.card_name, int(rec["row"]), real, real, cap])
		action.emit("fire_wall_pass", {"cell": cell, "dmg": real, "card": p.card})
		if p.health <= 0:
			# 与 `_fire_wall_pass()` 同一收尾：击杀记功 / 后排溢出 / 胜负判定都在里面。
			_destroy_dead()
			return


func _clear_fire_walls(side: String) -> void :
	## 火墙只烧到施放方的下次回合开始（_begin_turn 里调用）。
	var keep: Array = []
	for rec in _fire_walls:
		if String(rec["side"]) != side:
			keep.append(rec)
	_fire_walls = keep


func fire_wall_rows() -> Array[int]:
	## 正在燃烧的横行（UI 画火线用）—— 引擎是唯一数据源，回合开始自动清空。
	var out: Array[int] = []
	for rec in _fire_walls:
		out.append(int(rec["row"]))
	return out


func _frenzy(side: String, target) -> String:


	var p:= _target_placement(side, target)
	if p == null or p.owner != side or p.card.kind != "盟友":
		return "（需要指定一个己方盟友）"
	# R527（用户口径）：去掉「本回合」—— 改成**永久双动**，走 `haste_double` 这条现成通道
	# （哈气 9024 / 巴兰-α 同一字段；哈气那份 R952b 起带 1 回合期限）。字段挂在 Placement 上，单位一离场实例就没了 →
	# 「离场重置」不需要任何额外清理代码；此后每回合由 `reset_units()` 按
	# `unit_actions()`（读 `haste_double`）重新发额度，于是跨回合也一直是两轮。
	if p.haste_double or p.card.actions >= FRENZY_ACTIONS:
		return "%s 已拥有同类效果（不可重复获得）" % p.card.card_name
	p.haste_double = true
	# R462：**本回合**的行动轮数照旧走 `grant_actions` 差额补发 —— 直接写 `acts_left` 会把
	# 「已经行动的这张卡」的行动账本抹掉（横置还在、`acts_left` 却变成 2），打完一箭就再动不了。
	state.grant_actions(p, FRENZY_ACTIONS)
	_log("狂暴：%s 获得双动（离场前一直有效）" % p.card.card_name)
	return "%s 可以攻击两次（离场前一直有效）" % p.card.card_name


func _aether_barrier(side: String) -> String:




	if side != SIDE_SELF:
		return "（风暴屏障：敌方 AI 不使用这张卡）"
	if _aether_used:
		_log("风暴屏障：本回合已有屏障生效，这张不产生效果")
		return "本回合已有一张风暴屏障生效（这张无效）"
	_aether_used = true
	_aether_left = maxi(0, state.self_effect_plays)
	_log("风暴屏障：本回合前 %d 次受到的伤害变为 1" % _aether_left)
	action.emit("aether", {"left": _aether_left, "plays": state.self_effect_plays})
	return "本回合前 %d 次受到的伤害变为 1" % _aether_left


func _wisdom_surge() -> void :


	var draws:= 0
	for c: CardData in state.effects:
		if c.traits.has(WISDOM_TRAIT):
			draws += maxi(1, c.value)
	if draws <= 0:
		return
	var got:= 0
	for i in draws:
		var card:= _assemble_draw_one()
		if card == null:
			_log("智慧喷涌：没有抽到卡（牌库已空或手牌已满）")
			break


		var inst := _new_own_card(card)
		_migrate_card_state(card, inst)   # R990：换实例必须搬家（抽到时已记的实例减费不丢）
		state.hand.pop_back()
		state.hand.append(inst)
		got += 1
		_log("智慧喷涌：抽到「%s」" % inst.card_name)
		if inst.is_effect():
			state.card_discount[inst] = maxi(1, int(state.card_discount.get(inst, 0)))
			_log("智慧喷涌：「%s」是效果卡 → 这一张费用 -%d" % [
				inst.card_name, state.card_discount[inst]])
	if got > 0:
		action.emit("wisdom", {"count": got})


func _endless_blessing() -> void :



	var copies:= 0
	for c: CardData in state.effects:
		if c.traits.has(BLESSING_TRAIT):
			copies += 1
	if copies <= 0:
		return
	var repo:= CardRepo.load_json()
	var pool: Array[CardData] = []
	# 按角色过滤（R47）：无尽加护给的随机效果卡也只从本角色卡里取
	for c: CardData in repo.reward_pool_for(RunState.player_class):
		if c.is_effect():
			pool.append(c)
	if pool.is_empty():
		_log("无尽加护：没有可以给予的效果卡")
		return
	var given:= 0
	for i in copies:
		var pick: CardData = pool[rng.randi_range(0, pool.size() - 1)]
		var copy := _new_own_card(pick)
		# R299：手牌满 → 这张效果卡**直接进弃牌区**（照抽照给，只是不进手）。
		if _grant_to_hand(copy, "无尽加护"):
			given += 1
			_log("无尽加护：随机一张「%s」进入手卡" % copy.card_name)
	if given > 0:
		action.emit("blessing", {"count": given})


func energy_of(side:= SIDE_SELF) -> int:
	return state.energy_of(side)


func _pay(card: CardData) -> int:
	## 支付并**返回实付点数**（R74：出手被拒时要用它退款，见 _pay_refund）。
	var c:= cost_of(card)
	state.pay_energy(c)
	_log("支付 %d 费用使用 %s" % [c, card.card_name])
	return c


func _pay_refund(amount: int) -> void :
	## 出手被拒时把钱退回去（R74：场地放自己后排放会被拒）。
	## 传**当时实付**的点数，而不是卡 —— 中途 cost_of 可能变化，退多了就是白送费用。
	if amount <= 0:
		return
	state.energy += amount
	_log("放置被拒 → 退还 %d 费用" % amount)


## 场地卡的**生效对象**（R78）—— 决定「这张场地需要谁能走到那一格」。
## 这是场地放置规则的**唯一依据**：能放 ≠ 想放，得看这张场地等的是谁。
##   * FIELD_AIM_ENEMY（等敌人踩的那一类）：我方后排永远等不到敌人 → 不能放。
##   * FIELD_AIM_ALLY（只对己方生效，如己方增幅阵地）：我方永远进不了敌方后排
##     → 敌方后排不能放（放那儿我方自己人踩不到，等于白给）。
##   * FIELD_AIM_BOTH（对双方都生效，如不分敌我的领域）：任何一侧都进得去
##     → **没有任何行限制**，全场皆可放。
## 未标注生效对象的老场地卡一律按 FIELD_AIM_ENEMY 处理。
## ⚠️ R503 起现存 5 张场地卡全是「双」或「友」，这条缺省已没有实际使用者（兜底仍在）。
const FIELD_AIM_ENEMY:= "敌"
const FIELD_AIM_ALLY:= "友"
const FIELD_AIM_BOTH:= "双"


static func field_place_allowed(cell: Vector2i, aim := FIELD_AIM_ENEMY) -> bool:
	## 场地卡能否放在这一格（R74 起的**唯一判定口**，界面高亮也读它；R78 改为按**生效对象**判定）。
	##
	## **判据 = 「这张场地等的那一方，能不能走到这一格」**。理由：场地是钉在格子上的
	## 一次性效果，放下去如果目标方永远到不了，这张牌就白打了 —— 该禁的是「够不着」，
	## 不是「后排」这个位置本身。所以三种生效对象各有各的限制（R78 修正 R77 的粗暴做法）：
	##   * FIELD_AIM_ENEMY（等敌人踩的那一类）：敌方的移动禁区是我方后排（row 5）
	##     → **我方后排禁放**。敌方半场 0..4 全允许，那正是这一类最该铺的地方。
	##   * FIELD_AIM_ALLY（只对己方生效）：我方的移动禁区是敌方后排（row 0）
	##     → **敌方后排禁放**（我方自己进不去，铺给谁看？）。
	##   * FIELD_AIM_BOTH（对双方生效）：两边都进得去 → **无任何行限制**。
	##
	## 刻意**允许**放在已有单位 / 已有场地的格子上 —— 场地不是单位，两套数据互不影响；
	## 同格已有场地时由 set_field 顶掉（对应「每个格子只能存在一个效果」）。
	## **static**：纯函数、不依赖任何实例状态，界面（battle_scene）也要读它，
	## 做成 static 就不用为了高亮而造一个引擎实例。
	if cell.x < 0 or cell.x >= FieldState.BOARD_ROWS \
			or cell.y < 0 or cell.y >= FieldState.BOARD_COLS:
		return false
	# 禁区 = 「目标方的移动禁区」那一行：目标方永远进不去，放这儿就是死格。
	var aim_side: String = SIDE_OPPONENT if aim == FIELD_AIM_ENEMY else SIDE_SELF
	if aim == FIELD_AIM_BOTH:
		return true
	return cell.x != forbidden_row_for(aim_side)


static func field_aim(card: CardData) -> String:
	## 这张场地卡的生效对象（R78）：读 trait「场地生效·敌/友/双」，缺省按「敌」。
	## 卡面数据在 cards.json 的 traits 里 —— 加新场地卡时写这个 trait 就能自动获得正确限制，
	## 不用改引擎。
	if card == null:
		return FIELD_AIM_ENEMY
	for t: String in card.traits:
		if t == "场地生效·敌":
			return FIELD_AIM_ENEMY
		if t == "场地生效·友":
			return FIELD_AIM_ALLY
		if t == "场地生效·双":
			return FIELD_AIM_BOTH
	return FIELD_AIM_ENEMY


static func is_persistent_field(card: CardData) -> bool:
	## **持续型场地**判定（R83）—— 读 trait「持续场地」。
	##
	## 场地卡分两族，走**完全不同的链**：
	##   * **标记 / 持续型**：都不参与「一次性消耗」，被顶掉才算消失；
	##   * **持续型**（清泉 8028）：永不触发、永不消失，只在某一方回合结束时结算一次效果。
	## 所以凡是「按场地一次性结算」的地方（拦路 / 触发）都要先问一句这个，
	## 否则持续型场地会被当成一次性用掉 —— **清泉会被敌人走一次就白费**。
	##
	## **static** + 纯函数：界面也要读（场地高亮），同 `field_place_allowed` 的做法。
	return card != null and card.traits.has(PERSISTENT_FIELD_TRAIT)


static func is_player_only_field(card: CardData) -> bool:
	## **敌方能不能摆这张场地**（R88）—— 读 trait「仅玩家可放置」。
	##
	## 维修间 8036 / 改造工厂 8037 都写了这个 trait：它们只对**自己人**生效，
	## 敌方摆出来等于给自己人叠血/叠攻，玩家完全无感 —— 属于「对敌方没牌可打」的地板。
	## 判据走 cards.json（不是引擎里的 id 白名单），加新场地只要写 trait。
	return card != null and card.traits.has(PLAYER_ONLY_FIELD_TRAIT)


func is_fence_card(card: CardData) -> bool:
	## 【栅栏】类卡：木栅栏 8001 / 铁栅栏 9072（带 FENCE_TRAIT）。
	return card != null and card.traits.has(FENCE_TRAIT)


func fence_merge_allowed(card: CardData) -> bool:
	## 道具「栅栏修复术」（6021）：手里这张必须是栅栏卡，才有「叠栅栏」的资格。
	return self_relics.has(FENCE_REPAIR_RELIC_ID) and is_fence_card(card)


func fence_merge_target(cell: Vector2i, card: CardData) -> bool:
	## 该格是否构成「叠栅栏」：持道具 + 手持栅栏卡 + 该格已有**我方**的栅栏。
	if not fence_merge_allowed(card):
		return false
	var p: Placement = state.unit_at(cell)
	return p != null and p.owner == SIDE_SELF and is_fence_card(p.card)


func _merge_fence(p: Placement, card: CardData) -> void:
	## 两张栅栏合并成一张：生命值相加、特性取并集（效果叠加），**并把当前生命回满**（R811）。
	## 卡面身份沿用**场上那张**（同一堵墙被加固），绝不改卡库里共享的 CardData 实例。
	## R67：加的血与**新加的特性**都只是「战斗内持续生效」的场上加固 ——
	## 分别记在 `fence_bonus_hp` / `fence_bonus_traits`，单位离场时由
	## `_card_leaving_field` 一并还原（否则木栅栏会被永久「升级」成铁栅栏）。
	var merged:= CardData.from_dict(p.card.to_dict())
	# traits 再复制一份（R990 校正注释）：R613 起 `CardData.from_dict` 已在唯一反序列化口
	# 切断共享引用，这一行只是无害的幂等兜底 —— 不再承担「防串改卡库」的职责；
	# 真正的保证在 `card_data.gd` 的 `from_dict`（见那段 R613 注释）。
	merged.traits = (p.card.traits as Array).duplicate()
	merged.health = p.card.health + card.health
	for t in card.traits:
		if not merged.traits.has(t):
			merged.traits.append(t)
			# 只记**这张卡原本没有**的特性：卡面本来就有的不能被还原掉。
			# 同名特性重复叠加时也只记一次（第二次已 has()，走不到这里）。
			p.fence_bonus_traits.append(t)
	p.card = merged
	p.fence_bonus_hp += card.health
	# R811：**叠加即回满**。旧行为只把「新栅栏的生命」加到当前值 —— 2/6 的残墙叠一张
	# 6 血木栅栏只到 8/12，等于白亏一截；现在上限相加之后直接把当前值填满。
	# 读 `p.card.health`（= 基础 + fence_bonus_hp + relic_bonus_hp + upgrade_hp，与
	# `_card_leaving_field` 的还原公式同源），所以回满天然包含板甲 / 墙砖 / 改造的加成。
	# ⚠️ 只改**当前值**：上限口径与离场还原一律不动（`fence_bonus_hp` 照旧累加）。
	p.health = p.card.health


func _card_leaving_field(p: Placement) -> CardData:
	## **单位离场时带走的那张卡**（R67）—— 唯一口。
	## 栅栏修复术的加血与加特性都是「战斗内持续生效」的场上加固，离场就该还原：
	## 合并后的卡 `health` 含 `fence_bonus_hp`、traits 含 `fence_bonus_traits`，
	## 这里逐项减/删再交出去，于是弃牌区/手牌里那张恢复成原本的卡
	## （下次抽到上场仍是原血、也没有偷来的特性）。
	## 没叠加过（两者都空）→ 原卡直接交出，零拷贝、零行为变化。
	##
	## R82：改造（升级 8027）的 +8 血同理还原（`upgrade_hp`）。
	## ⚠️ **加攻不还原**：它记在 `p.upgrade_atk`（进 `effective_power` 的计算），
	## 根本没烤进 `p.card`，所以交出去的卡天生是原力 —— 与 R67 的加血不同，
	## 这里只需要把 health 减回去。写在这里而不是让调用方各自处理，是为了
	## 「离场还原只有唯一口」这条约定不被绕过。
	if p == null:
		return null
	# R227：生命循环给的「次元 / 死亡」是**场上这段**的字段 —— 回手 / 返修时摘掉，
	# 否则那张卡再上场会带着一个不会触发的「死亡」标记（卡面写着效果却不生效）。
	if p.fence_bonus_hp <= 0 and p.relic_bonus_hp <= 0 and p.fence_bonus_traits.is_empty() and p.upgrade_hp <= 0 \
			and p.upgrade_range <= 0 and p.upgrade_speed <= 0 \
			and p.life_cycle_added.is_empty() and p.blade_added.is_empty() \
			and p.hidden_energy_added.is_empty():
		return p.card
	var out:= CardData.from_dict(p.card.to_dict())
	out.traits = (p.card.traits as Array).duplicate()   # 同上：必须切断与卡库的共享引用
	# R291：生命循环与辅助刃都是「场上这段」的字段 —— 合成一次 duplicate 再逐个摘，
	# 分两段各 duplicate 一次会让后一段把前一段的删除覆盖掉。
	if not p.life_cycle_added.is_empty() or not p.blade_added.is_empty() \
			or not p.hidden_energy_added.is_empty():
		out.affixes = (p.card.affixes as Array).duplicate()
		for lc_a: String in p.life_cycle_added:
			out.affixes.erase(lc_a)
		for bg_a: String in p.blade_added:
			out.affixes.erase(bg_a)
		for he_a: String in p.hidden_energy_added:
			out.affixes.erase(he_a)
	out.health = maxi(1, p.card.health - p.fence_bonus_hp - p.relic_bonus_hp - p.upgrade_hp)
	for t in p.fence_bonus_traits:
		out.traits.erase(t)
	if p.upgrade_range > 0:
		out.attack_range = maxi(1, p.card.attack_range - p.upgrade_range)
	if p.upgrade_speed > 0:
		out.move_speed = maxi(0, p.card.move_speed - p.upgrade_speed)
	return out


func play_from_hand(hand_index: int, cell: Vector2i) -> Placement:
	## R810：外层薄壳 —— 真正结算在 `_play_from_hand_body()`。
	## 回来之后再判缺陷时钟（那时这张牌已经彻底落地，换回合不会打断它的收尾）。
	var placed := _play_from_hand_body(hand_index, cell)
	_clock_maybe_switch()
	return placed


func _play_from_hand_body(hand_index: int, cell: Vector2i) -> Placement:
	if _assemble_busy() or hand_index < 0 or hand_index >= state.hand.size():
		return null
	var card:= state.hand[hand_index]
	# R317 身法（9173）：引擎侧兜底 —— `can_use_card` 管 UI，这里管「绕过去」的路径
	#（联机回放 / 自动出牌 / 以后新加的效果）。放在 `_pay` 之前：拒绝不扣费。
	if card.unplayable:
		# R373：不能打出的诅咒（麻痹 9185）—— 引擎侧兜底，联机 / 回放 / 自动出牌都挡在这里。
		_log("%s：这张卡不能打出" % card.card_name)
		return null
	# R484：**非单位卡不许进场**（引擎侧兜底，与 R285 的落点闸门成对）。
	# 效果卡进效果区（use_effect）、技能走 use_spell、诅咒走 use_curse —— 三者都没有
	# 场上实体。原来这里只看「是不是盟友 / 工事」来决定**落点**限制，其它种类一律
	# 当随从摆上 board：界面上点一下效果卡再点格子（`_on_board_click`）就真的放上去了，
	# 那张卡会带着 0 血、卡面标着「效果」，还能被选中（用户实测）。
	# 放在 `_pay` 之前：拒绝不扣费、不掉牌。
	if not (card_may_enter_board(card) or card.is_field()):
		_log("%s 不是单位，不能作为单位上场（效果卡走效果区）" % card.card_name)
		return null
	if _no_unit_play_this_turn and (card.kind == "盟友" or card.is_fort()):
		_log("身法：本回合不能使用盟友和工事卡（%s 未打出）" % card.card_name)
		return null
	var cap_msg:= _play_cap_blocked()
	if cap_msg != "":
		_log(cap_msg)
		return null
	# R990 大蒜：手牌里的单位不能落在封锁格。界面高亮早就按 `cell_sealed()` 过滤了，
	# 这一刀守的是绕过界面的路径（联机回放 / 自动出牌 / AI）；与下面 R285 同样放在
	# `_pay` 之前 → 拒放不扣费、卡留在手里。
	if (card.kind == "盟友" or card.is_fort()) and state.is_cell_sealed(cell):
		_log("%s 不能落在 %s（该格被大蒜封着，不可使用）" % [card.card_name, cell])
		return null
	# R285：**单位落点的引擎侧闸门**。界面（拖拽 / 点选）本来就只让自己半场高亮，
	# 但引擎一直没有判 —— 联机回放、自动出牌、以后新加的效果卡都能把单位塞进对方后排。
	# 放在 `_pay` 之前：拒放不扣费，也就不用走退款。
	if (card.kind == "盟友" or card.is_fort()) and not hand_place_allowed_for(cell, SIDE_SELF, card):
		_log("%s 只能放在自己半场（下 3 行；带「埋伏」的卡可以放进敌方半场，对方后排行除外）"
				% card.card_name)
		return null
	# R930 兜底：**敌方半场**的落点已经有单位 → 拒绝。
	# 「埋伏」把敌方半场变成了合法落点，而 `FieldState.place()` **不判占用**
	# （直接写 `board[cell]`）—— 往敌方单位身上一拍就是静默顶掉对面一个大怪。
	# ⚠️ 只在**旧口径本来不许放**的格子上判（`hand_place_allowed` 为 false = 敌方半场）：
	#    自己半场的「覆盖」是既有行为（交换 / 结合者 / 既有回归都直接走 place），
	#    这一轮不顺手改它的语义；场地卡不是单位，也不在此列。
	if not card.is_field() and state.board.has(cell) \
			and not hand_place_allowed(cell, SIDE_SELF) \
			and not (card.has_affix(AFFIX_SWAP) or card.id == BINDER_ID
				or fence_merge_target(cell, card)):
		_log("%s 落点 %s 已经有单位，不能直接放上去" % [card.card_name, cell])
		return null
	# R467：**X 费单位**（传说卡「枭熊」9213）—— 费用要先记下来。
	# `_pay()` 会把费用清空，落地时再读就恒为 0；`cost_of()` 对 x_cost 卡本来就返回
	# 「该方剩余的全部费用」，所以这里读到的 X 与真正扣掉的完全同源。
	var x_unit:= -1
	if card.x_cost and card.traits.has(OWLBEAR_TRAIT):
		x_unit = _drill_x(maxi(0, state.energy_of(SIDE_SELF)))
	# R1053 滚球（9301）：场地卡但**只选列**（target_mode = column，needs_target() 为真）——
	# 出手必须走 `use_spell` → `_cast_roll_ball()`（先 14 伤、再掉落到目标下方一格），
	# 不允许像普通场地卡那样手动铺到任意格；绕过界面的路径（回放 / 自动出牌）同样拦在这里。
	# 放在 `_pay` 之前：拒放不扣费、卡留手牌。
	if card.is_field() and card.needs_target():
		_log("%s：请选择一列后使用（不能直接落在格子上）" % card.card_name)
		return null
	var paid:= _pay(card)
	# 栅栏修复术（6021）：把栅栏打到已有栅栏的格子上 → 合并（不新建单位）
	var stack_onto: Placement = state.unit_at(cell)
	if stack_onto != null and fence_merge_target(cell, card):
		state.hand.remove_at(hand_index)
		var was:= stack_onto.health
		_merge_fence(stack_onto, card)
		_log("栅栏修复术：%s 叠到 %s 上 → 生命 %d→%d，特性 %s" % [
				card.card_name, stack_onto.card.card_name, was, stack_onto.health,
				"、".join(stack_onto.card.traits)])
		action.emit("fence_merge", {"cell": cell, "card": stack_onto.card,
				"health": stack_onto.health, "gained": stack_onto.health - was})
		_note_card_played(SIDE_SELF, card)
		return stack_onto
	# 场地卡（R74）：**不是单位** —— 不进board、不占位、不能被打。
	# 直接写到「格子 → 场地效果」那张表（唯一写入口 set_field，每格最多 1 个，
	# 已有场地时新场地**顶掉**旧的）。
	if card.is_field():
		var f_aim := field_aim(card)
		if not field_place_allowed(cell, f_aim):
			_pay_refund(paid)
			_log("场地放不了：%s 是「%s」生效，目标方永远进不去 %s"
				% [card.card_name, f_aim, cell])
			return null
		# R839 大蒜：被封锁的格「不可使用」—— 场地也铺不上去。
		# `field_place_allowed()` 是 static（界面高亮也读它，拿不到 state），
		# 所以这一刀只补在引擎侧；界面高亮另外读 `engine.cell_sealed()` 过滤。
		if state.is_cell_sealed(cell):
			_pay_refund(paid)
			_log("场地放不了：%s 被大蒜封着（剩 %d 个我方回合不可使用）"
				% [card.card_name, int(state.sealed_cells.get(cell, 0))])
			return null
		state.hand.remove_at(hand_index)
		if card.id == MARK_ID:
			# R503：标记**有自己的写入口**（全场唯一 + 换格子重置数值），不走裸 set_field。
			_place_mark(cell, SIDE_SELF, "手牌")
			_note_card_played(SIDE_SELF, card)
			return null
		var old_field := state.set_field(card, cell, SIDE_SELF)
		if old_field != null:
			_log("场地覆盖：%s 被新的 %s 顶掉" % [old_field.card_name, card.card_name])
		_log("场地生效：%s 放在 %s" % [card.card_name, cell])
		action.emit("field_place", {"cell": cell, "card": card,
			"replaced": old_field != null})
		# R557 漩涡：放置时若落格没有单位，随机拉一个「距离 1」的单位过来（见 _vortex_pull）。
		if card.field_vortex_dmg > 0:
			_vortex_pull(cell)
		_note_card_played(SIDE_SELF, card)
		return null
	# 交换（R101）：放在已有己方单位的格子上 → 原单位回手，新卡占据该格
	if card.has_affix(AFFIX_SWAP):
		var occ := state.unit_at(cell)
		if occ != null and occ.owner == SIDE_SELF:
			var back := _own_card(_card_leaving_field(occ))
			back.traits = (back.traits as Array).duplicate()
			state.board.erase(cell)
			if state.hand_full():
				state.discard.append(back)
				_log("交换：%s 被顶回手失败（手牌已满）→ 进弃牌区" % occ.card.card_name)
			else:
				state.hand.append(back)
				_log("交换：%s 返回手卡，%s 占据 %s" % [occ.card.card_name, card.card_name, cell])
			action.emit("swap", {"cell": cell, "old": occ.card, "new": card})

	# R494 结合者（9221，机械之心史诗盟友 2 费 1/11 程1 速1，带「超负荷」）：
	# 放在**己方单位**的格子上 → 那个单位被**破坏**，此卡获得它**卡面上的**力量与生命。
	# * 「卡面上的」读**卡库原型**（`CardRepo.get_card(id)` 的 power / health）：
	#   场上副本的 `card.health` 可能已被「升级」`_upgrade_unit` 抬过，拿它就变成
	#   「含场上改造」，与卡面印的数字对不上（用户口径：初始 = 卡面上的）。
	#   卡库取不到时退回副本字段，绝不静默变成 0。
	# * 破坏走唯一口 `_destroy` → 死亡 / 零件回收者 / 送葬 / 爆炎鸭 / 压感地雷全部照常，
	#   与「拆解」8049 同一条纪律（别自己 erase）。
	# * 加成落 `upgrade_atk` / `upgrade_hp` + 抬 `card.health` / `p.health`（与 `_upgrade_unit`
	#   同口径：离场由 `_card_leaving_field` 一并减回，弃牌区那张仍是 1/11）。
	# * ⚠️ 改 `card.health` 前必须换**独立副本**：手牌里那张可能是卡库共享实例，
	#   直接改会连卡库一起改（下一局抽到的结合者天生就是加血版）。
	var binder_atk:= 0
	var binder_hp:= 0
	if card.id == BINDER_ID:
		var bocc := state.unit_at(cell)
		if bocc != null and bocc.owner == SIDE_SELF:
			var bproto: CardData = CardRepo.load_json().get_card(bocc.card.id)
			binder_atk = bproto.power if bproto != null else bocc.card.power
			binder_hp = bproto.health if bproto != null else bocc.card.health
			_log("结合者：与 %s 结合 —— 破坏它，吸收卡面上的 %d 攻 / %d 血" % [
					bocc.card.card_name, binder_atk, binder_hp])
			_destroy(cell)

	var p:= state.place(card, cell, SIDE_SELF)
	if binder_atk > 0 or binder_hp > 0:
		p.card = _renew_field_card(p)
		p.card.traits = (p.card.traits as Array).duplicate()
		p.card.affixes = (p.card.affixes as Array).duplicate()
		p.upgrade_atk += binder_atk
		p.upgrade_hp += binder_hp
		p.card.health += binder_hp
		p.health += binder_hp
		_log("结合者：结合完成 → %d 攻 / %d 血" % [p.effective_power(), p.health])
		action.emit("binder_fuse", {"cell": cell, "card": p.card,
			"atk": binder_atk, "hp": binder_hp, "side": SIDE_SELF})
	state.hand.remove_at(hand_index)
	if x_unit >= 0:
		_owlbear_enter(p, x_unit)      # R467：X 费单位落地快照（力量 X / 生命 9X）

	if card.id == DAEDALUS_ID:
		_daedalus_enter(p)          # R271 重做：入场 +3×聚能炮击生命 + 本回合炮击 0 费
	# R980：8073 入池后是**素材** —— 产物（R637 之前 id = 底座 id 的老存档）不该再走
	#   本体入场，与集束炮台 9166 / 涂装机器人 8080 同例加 `assemble.is_empty()` 守卫。
	if card.id == CANNON_MECH_ID and card.assemble.is_empty():
		_cannon_mech_enter(p)       # R271 聚能机兵：入场 +1 力 / 用过的一张炮击
	if card.id == MASS_DAEDALUS_ID:
		_mass_daedalus_enter(p)     # R271 量产型代达罗斯：入场选一张手卡变炮击
	if card.id == MODDER_ID:
		_modder_enter(p)          # R282 改装者：入场**手牌**盟友改造 +4 生命（R523 不再改场上）
	if card.id == EARTH_PRIMAL_ID:
		_earth_primal_enter(p)    # R523 土元素：3X 伤害由近及远分配（X = 本场用过的盟友数）
	if card.id == FIRE_PRIMAL_ID:
		_fire_primal_enter(p)     # R523 火元素：清空自己的诅咒，每张 → 随机敌人 2 伤
	if card.id == OUT_OF_CONTROL_FORT_ID:
		_out_of_control_fort_enter(p)   # R288 失控要塞：每变化过一张牌 → 随机释放一张技能卡（R404）
	# R585：组合产物不再走本体特判 —— 入场段由 assemble.enter_effects 结算，避免双重入库。
	if card.id == CLUSTER_TURRET_ID and card.assemble.is_empty():
		_cluster_turret_enter(p)        # R298 集束炮台：入场往抽牌库塞两张聚能炮击
	if card.id == CANNON_TOWER_ID and card.assemble.is_empty():
		_cannon_tower_enter(p)          # R957i 聚能塔：入场往抽牌库塞一张聚能炮击
	if card.id == LIVING_FENCE_ID:
		# R319（用户口径）：活体栅栏改成「入场时抽一张卡」。
		# 走 `_draw_many` 统一口：手牌满时会 burn 进弃牌区并播动画，不会悄悄吞掉。
		var lf_drawn := _draw_many(LIVING_FENCE_DRAW)
		_log("活体栅栏：入场抽 %d 张卡" % lf_drawn)
		action.emit("living_fence", {"drawn": lf_drawn})
	# R949：涂装机器人已入组合池（upper enter 空钩子 + lower paint_ally_random_mech）。
	#   本体特判加 `assemble.is_empty()` 守卫 —— 与 R585 集束炮台同例：产物（哪怕底座就是 8080）
	#   的入场段由 `_assemble_execute` 结算，不在这里再挂一次 pending（否则一次入场两个待办）。
	if card.id == PAINT_BOT_ID and card.assemble.is_empty():
		_paint_bot_enter(p)         # R404 涂装机器人：选场上其他一个友方单位 → 随机机械之心单位
	_refresh_mnemosyne()            # R271：刚落地 / 刚被换上场的那只可能是谟涅摩叙涅
	# R462：刚落地的这张牌可能**改变别人**的行动额度（赫利俄斯 9130 → 量产型俄倪厄双动、
	# 效果区的哈气…）→ 按差额补一次，中途落地的加成当场生效，不必等到下个回合。
	state.apply_extra_actions(SIDE_SELF)

	if card.id == FOX_ID:
		_fox_trigger()

	# R372 竖琴 / R383 骑士剑 / 野兽之心：三条道具加成走**唯一口**——
	# 涂装机器人 8080「变成」出来的单位也要吃，否则同一张盟友卡两条来路两种力量。
	_relic_on_enter_buffs(p)

	if card.id == TIGER_ID:
		_tiger_roar(p)

	if card.id == HOUND_ID:
		_hound_snapshot(p)

	if card.id == CROW_ID:
		crow_trigger()

	if card.id == RAT_ID:
		_rat_trigger()

	if card.id == SHADOW_CAT_ID:
		_shadow_cat_trigger()
	if card.id == SHADOW_DEMON_ID:
		_shadow_demon_enter(p)

	if card.id == AETHER_GUARD_ID:
		_aether_guard_enter(p)

	if card.id == AETHER_DEMON_ID:
		_water_element_fetch(p)

	if card.id == DUCK_MOTHER_ID:
		_duck_mother_summon(p)

	if card.id == OWL_ID:
		_owl_fetch()

	if card.id == SPRITE_ID:
		_sprite_trigger()




	if card.kind == "盟友":
		state.self_next_ally_reduction = 0
		if card.id == CONTRACTOR_ID or card.traits.has(CONTRACTOR_TRAIT):
			_contractor_enter(p)
	if card.id == TURTLE_DOVE_ID:
		_dove_trigger()

	if card.id == CHIMERA_ID:
		_chimera_fuse(p)

	if card.traits.has(CLONE_TRAIT) or card.has_affix(AFFIX_PHANTOM):
		# 【字段「幻影」R91】**使用后**手牌增加一张自己的复制。
		# 判据 = 「带幻影字段」或「带自我复制 trait」（旧字段，保留兼容）——
		# 这就是字段系统的意义：**别的卡只要带上这个字段就自动获得复制能力**，
		# 引擎与文案都不用再改。
		# ⚠️ R613：卡库里**已经没有任何卡自带「幻影」** —— 野兔 9032 靠 trait「自我复制」
		# 走左边的判据，字段这条只剩「被别的卡赋予」时才生效（实测仍能触发）。
		#
		# 挂在「已离手、已上场」之后：幻影是「本场战斗内的衍生物」，
		# 不能进牌库 / 弃牌区（否则会被洗回牌库无限刷），
		# 寿命由 `CardData.is_ephemeral` 的两段规则管（手牌回合结束 / 场上离场）。
		# ⚠️ 复制品保留 trait「自我复制」（字段已换成「次元」）→ 打出它仍会再次触发本分支
		# （用户口径：还能再复制）。链式增殖的判据是 **trait**，不是字段，别搞反。
		_spawn_self_clone(card)

	if self_relics.has(6008) and not _unit_played_this_turn:
		_unit_played_this_turn = true
		p.health += 2
		_log("鸭绒：本回合第一个单位 %s 生命 +2（%d）" % [card.card_name, p.health])
	_log("%s 上场" % card.card_name)
	action.emit("place", {"cell": cell, "card": card, "side": SIDE_SELF})
	_on_ally_entered(p, SIDE_SELF)
	_assemble_execute(p, cell, "use")
	# R589：「使用后」与「使用」同处结算 —— 母卡原文写「使用后」的那批（小精灵 / 巨鼠 /
	# 乌鸦 / 斑鸠）在卡面上是「使用后」，引擎里没有第二套时序，只是文案不同。
	# 两跳各认各的 key，产物只有一个扳机，不会双触发。
	_assemble_execute(p, cell, "use_after")
	_note_card_played(SIDE_SELF, card)
	# R467：X 为 0 的枭熊一落地就倒 —— 放在**所有入场钩子之后**再销毁（理由见 `_owlbear_enter`）。
	if x_unit >= 0 and p.health <= 0 and state.board.has(cell):
		_destroy(cell)
	return p


func _daedalus_enter(p: Placement) -> void :
	## 「代达罗斯」8060（**R271 重做**，R330 调为机械之心 4 费史诗盟友 5/16/1/1，嘲讽）：
	##   ① 入场时：本次对战中你**每使用过一张「聚能炮击」** → 这张卡生命 +3；
	##   ② 本回合：你手卡里的「聚能炮击」费用为 0。
	## ⚠️ 加血记 `upgrade_hp`（**不**加 `upgrade_stacks` —— 这是入场成长，不是「改造」）：
	##    `_card_leaving_field()` 靠 `upgrade_hp` 把它减回去，否则这张卡被击破 / 回手后
	##    会带着多出来的血量再打一次，直接滚成雪球。
	var n := state.self_cannon_plays
	var gain := n * DAEDALUS_HP_PER_CANNON
	if gain > 0:
		p.upgrade_hp += gain
		p.card.health += gain
		p.health += gain
	state.turn_cannon_free = true
	_log("代达罗斯入场：本次对战已用聚能炮击 %d 张 → 生命 +%d（%d/%d）；本回合手卡聚能炮击 0 费"
			% [n, gain, p.health, p.card.health])
	action.emit("daedalus_enter", {"cell": _cell_of(p), "card": p.card,
			"cannons": n, "hp": gain})


func _modder_enter(p: Placement) -> void :
	## 「改装者」（8076，R282；**R523 削弱：只改手牌 + 本体 10 血**，机械之心 3 费**普通**盟友 4/10/1/1）：
	##   入场时：**手牌中的**盟友各获得一次「改造」：生命 +4（不含工事）。
	##   ⚠️ R523（用户口径「不再改造场上，依然改造手牌」）：**场上盟友一律不动**。
	##      旧实现在这里扫 `state.board` 走 `_field_upgrade_grant()` —— 那一段已整段删掉，
	##      连 `field_got` 计数也一起去掉；想改回来必须先确认，别再凭「改造者当然改全场」
	##      的直觉补回去。连带：`modder_enter` 事件的 `field` 键也删了（没有消费方）。
	##   ⚠️ R405（「不应该可以改造自己」）仍然成立：它自己不在手牌里，天然吃不到这一层。
	## R569：改造本体抽到唯一口 `_upgrade_hand_allies`（组合动作 `hand_upgrade` 共用）——
	## 两处各写一遍，迟早一边改了一边没改（用户对「效果和原本对不上」极敏感）。
	var hand_got := _upgrade_hand_allies(MODDER_HP, p.card.card_name)
	action.emit("modder_enter", {"hand": hand_got, "hp": MODDER_HP})
	_inspire_tick()   # R300 激发：改装者入场一次改全体 → 只算一次


func _upgrade_hand_allies(hp_gain: int, tag: String) -> int:
	## R569：**手牌里的每个盟友各获得一次改造：生命 +`hp_gain`**。唯一实现口 ——
	## 改装者 8076 的入场效果与组合动作 `hand_upgrade` 共用。返回改到的张数。
	## ⚠️ 只认「盟友」（kind == "盟友"），不认工事（用户原话「盟友」）。
	## ⚠️ 手牌改的是**副本**（`from_dict` 复制 + 原位替换）—— 卡库是共享实例，
	##    直接改会让「这张卡被改造过」泄漏到图鉴和下一局。
	## ⚠️ 层数记 `upgrade_stacks`（R209：层数随身带，上场由 `FieldState.place()` 折算成 HP）。
	## ⚠️ 改造走唯一口 → 素体 / 战斗骨骼等卡面改造奖励照常生效。
	var hand_got := 0
	for i in state.hand.size():
		var c: CardData = state.hand[i]
		if c.kind != "盟友":
			continue
		var up := CardData.from_dict(c.to_dict())
		up.traits = (up.traits as Array).duplicate()
		var mh: int = _upgrade_hp_gain(up, hp_gain)
		up.health += mh
		up.upgrade_stacks += 1        # R209：层数随身带（上场由 place() 接到 Placement）
		_migrate_card_state(c, up)
		state.hand[i] = up
		hand_got += 1
	_log("%s：手牌 %d 个盟友各获得改造（生命 +%d）" % [tag, hand_got, hp_gain])
	return hand_got


func _cannon_mech_enter(p: Placement) -> void :
	## 「聚能机兵」8073（R271，2 费普通盟友 1/8/1/1）：入场时，本次对战中你每使用过
	## 一张「聚能炮击」→ 自身力量 +1。
	## 加攻记 `upgrade_atk`（进 `effective_power`、离场不带走）—— 与嵌合暴君的吸收同口径。
	var n := state.self_cannon_plays
	var gain := n * CANNON_MECH_ATK_PER
	if gain <= 0:
		_log("聚能机兵入场：本次对战还没用过聚能炮击 → 力量不变（%d 攻）" % p.effective_power())
		return
	p.upgrade_atk += gain
	_log("聚能机兵入场：本次对战已用聚能炮击 %d 张 → 力量 +%d（→%d 攻）"
			% [n, gain, p.effective_power()])
	action.emit("cannon_mech", {"cell": _cell_of(p), "card": p.card,
			"cannons": n, "atk": gain})


func _out_of_control_fort_enter(p: Placement) -> void :
	## 「失控要塞」9161（R288 实装 / R404 改口径；机械之心 2 费**史诗工事** 0 攻 / 1 血 / 不可移动）
	## 的入场效果：本次对战中你**每变化过一张牌** → **随机释放一张机械之心技能卡**。
	##   * 计数来源 = `state.self_card_changes`，唯一记账口 `_note_card_changed()`
	##     （手牌变化 → `_transform_hand_card()`；卡组变化 → 惊喜运单 8079 / 库存整理 9184）；
	##   * 一张都没变化过 → 什么都不发生（0 攻 1 血、不能动的白板工事）；
	##   * 上限 `OUT_OF_CONTROL_MAX_CASTS` 只是防呆（一局变化 20 张已不现实）。
	##   ⚠️ 不再是「用过几张聚能炮击」—— 那个计数（`self_cannon_plays`）仍归
	##      代达罗斯 8060 / 聚能机兵 8073 用，别混。
	fort_casts.clear()
	var n := mini(state.self_card_changes, OUT_OF_CONTROL_MAX_CASTS)
	if n <= 0:
		_log("失控要塞入场：本次对战还没变化过任何牌 → 没有技能可释放")
		var none_casts: Array[String] = []
		action.emit("out_of_control_fort", {"cell": _cell_of(p), "card": p.card,
				"changes": 0, "casts": none_casts})
		return
	_fort_cell = _cell_of(p)
	_fort_total = n
	# R869：先打一声招呼再动手 —— 界面收到 begin 就开始缓冲这一段事件，
	# 等 out_of_control_fort 到了再逐张回放（立卡 → 效果）。
	action.emit("out_of_control_fort_begin", {"cell": _fort_cell, "card": p.card,
			"changes": n})
	for i in n:
		var nm := _fort_cast_one()
		if nm == "":
			_log("失控要塞：第 %d 张触发找不到可执行的技能（池子试过一圈）→ 提前停止" % (i + 1))
			break
		fort_casts.append(nm)
	var names := ""
	for nm2: String in fort_casts:
		names = nm2 if names == "" else "%s, %s" % [names, nm2]
	_log("失控要塞入场：本次对战已变化 %d 张牌 → 实际释放 %d 张技能（%s）"
			% [state.self_card_changes, fort_casts.size(), names])
	action.emit("out_of_control_fort", {"cell": _cell_of(p), "card": p.card,
			"changes": n, "casts": fort_casts.duplicate()})


func _fort_skill_pool() -> Array[CardData]:
	## 「失控要塞」9161 的随机池 = **本职业技能卡**：kind == "技能" + 当前职业 + rarity <= 2
	## （排除初始 3 / 怪物 4 / 事件 5 / 诅咒 6 —— 与奖励池同口径）。
	## ⚠️ 不写死卡 id：以后机械之心新加的技能卡自动进池。
	var out: Array[CardData] = []
	var repo := CardRepo.load_json()
	if repo == null:
		return out
	for c: CardData in repo.all_cards():
		if c.card_class != PlayerClass.MECH or c.kind != "技能":
			continue
		if c.rarity > 2:
			continue
		out.append(c)
	return out


func _fort_cast_one() -> String:
	## 随机抽一张职业技能卡并**立即释放**（失控要塞的一次触发）。
	## 返回实际释放的卡名；"" = 池里此刻没有能执行的技能了。
	## ⚠️ 抽签必须走引擎 `rng`（**不能**用 `Array.shuffle()`）—— 否则录像回放会漂。
	var pool := _fort_skill_pool()
	if pool.is_empty():
		return ""
	var idxs: Array[int] = []
	for k in pool.size():
		idxs.append(k)
	while not idxs.is_empty():
		var pick := rng.randi() % idxs.size()
		var proto: CardData = pool[idxs[pick]]
		idxs.remove_at(pick)
		var card := CardData.from_dict(proto.to_dict())
		card.traits = (card.traits as Array).duplicate()
		card.affixes = (card.affixes as Array).duplicate()
		if _fort_play(card):
			return card.card_name
	return ""


func _fort_play(card: CardData) -> bool:
	## 把一张**凭空生成**的技能卡真正释放掉（失控要塞 9161 的唯一结算口）。
	## 流程：临时塞进手牌末尾 → 按类型挑**随机合法目标** → 走对应正常入口（免费）。
	## 成功判据 = `state.self_card_plays` 涨了（所有出牌路径的统一收尾都是
	## `_note_card_played`，不另设标志位）。
	## ⚠️ 无论成败都把临时卡清掉：它不属于玩家，也不该留在手牌里。
	if card == null or not card.is_spell():
		return false
	# R869：立卡事件的**唯一发射点** —— 在真正结算之前报出「这一张要放了」。
	# 界面把 `out_of_control_fort_begin` 之后的事件先缓冲，收到这条就分一组；
	# 这一张到底放没放出来，看同组随后的 `fort_cast_result.ok`（结尾发）。
	action.emit("fort_cast_announce", {"cell": _fort_cell, "card": card,
			"name": card.card_name, "index": fort_casts.size() + 1,
			"total": _fort_total})
	state.hand.append(card)
	var hi := state.hand.size() - 1
	var plays_before := state.self_card_plays
	match card.id:
		SYS_UPGRADE_ID:
			var su_i := _fort_hand_target(card, hi)
			if su_i >= 0:
				cast_sys_upgrade(hi, su_i, true)
		HAND_LIGHTEN_ID:
			var hl_i := _fort_hand_target(card, hi)
			if hl_i >= 0:
				cast_lighten(hi, hl_i, true)
		RECYCLE_ID:
			var rc_i := _fort_hand_target(card, hi)
			if rc_i >= 0:
				cast_recycle(hi, rc_i, true)
		RELOAD_ID:
			var rl_i := _fort_hand_target(card, hi)
			if rl_i >= 0:
				cast_reload(hi, rl_i, true)
		SWAP_UNITS_ID:
			var sp := _fort_swap_pair()
			if not sp.is_empty():
				cast_swap_units(hi, sp[0], sp[1], true)
		OVERHAUL_ID:
			# 返修 9127：单段入口结算时置 pending → 这里立刻替玩家从弃牌区随机选一张。
			if not overhaul_options().is_empty() and not state.hand_full():
				use_spell(hi, null, true)
				var oh_now := overhaul_options()
				if overhaul_pending and not oh_now.is_empty():
					overhaul_recall(oh_now[rng.randi() % oh_now.size()])
		_:
			# 其余技能：`unit` 类走随机棋盘目标，无目标的直接施放。
			# ⚠️ `needs_target()` **不含** hand_unit / hand_any（那几类在上面逐个处理），
			#    这里再兜一次：没有合法目标就不打，避免白掉一张。
			var tg = null
			if card.needs_target():
				var cells := _fort_board_targets(card)
				if not cells.is_empty():
					tg = cells[rng.randi() % cells.size()]
			if not card.needs_target() or tg != null:
				use_spell(hi, tg, true)
	var ok := state.self_card_plays > plays_before
	# 清理：正常路径结算完卡已不在手牌；失败 / 落空时把临时卡直接丢掉（不进弃牌区）。
	while state.hand.has(card):
		state.hand.erase(card)
	# 有些技能会顺手置 pending（返修一族）—— 失控要塞不留交互给玩家，一律就地收掉，
	# 否则 `use_spell` 开头的 pending 闸门会让玩家这一回合再也打不出技能牌。
	if overhaul_pending:
		overhaul_remaining = 0
		overhaul_pending = false
	# R870：把这一张顺手拉出来的**所有**待选（淘汰 / 组合 / 合体 / 报废 / 预判 / 弃牌区取牌……
	# 见 `_auto_resolve_one()`）替玩家**随机**点完。
	# 口径（店长）：「所有要玩家选择的操作都要检查一下，改为随机选，包括选目标选格子选卡组
	# 选弃牌区选组合等等，你要确保玩家不进行操作它自动进行」。
	# ⚠️ 必须在**这里**（本章结算完之后）做：组合页 / 选卡页都是 `_sync_pick` 按引擎状态画的，
	#    同一帧内收干净，界面就一帧都不会闪出来。漏一条 = 玩家卡在面板上出不了牌。
	auto_resolve_choices()
	if ok:
		_log("失控要塞：随机释放「%s」" % card.card_name)
	# R869：成败的唯一判据给界面 —— 只有 `ok == true` 的那一张才立卡。
	# ⚠️ 不能用「组里有没有 `spell` 事件」代替：手牌系 / 交换系那几张走的是专用入口
	#    （`cast_sys_upgrade` / `cast_lighten` / `cast_recycle` / `cast_reload` /
	#    `cast_swap_units`），它们**不发 `spell`**，那样判会把真放出来的卡当成落空丢掉。
	action.emit("fort_cast_result", {"name": card.card_name, "ok": ok})
	return ok


## ── R870：失控要塞「玩家全程不操作」的自动选择器 ──────────────────────
## 店长口径：「所有要玩家选择的操作都要检查一下，改为随机选，包括选目标选格子选卡组
## 选弃牌区选组合等等，你要确保玩家不进行操作它自动进行」。
## 逐条 pending 走 `_auto_resolve_one()`，一次只解决**一步**（「选 N 张」的分步面板
## 分 N 次点完），由 `auto_resolve_choices()` 循环到没有待办为止。
##
## ⚠️ 这里**刻意不共用主 `rng`**：多消耗一次 `rng.randi()` 会把之后整局的随机序列推后
##    一位 —— R869 替玩家选「淘汰」时多抽了一次，就把毫不相干的 R769 开局手牌撞歪了。
##    改用按 `rng.seed` + 调用序号派生的**独立**随机源：同一 seed 回放照样可复现
##    （`rng_seed` 已进存档），但主序列一动没动，别处的回归不受牵连。
var _auto_rng := RandomNumberGenerator.new()
var _auto_seq := 0


func _auto_pick_index(n: int) -> int:
	## 在 n 个候选里随机取一个下标；n <= 0 → -1（调用方据此把 pending 收掉）。
	if n <= 0:
		return -1
	_auto_seq += 1
	_auto_rng.seed = hash("%d:%d" % [rng.seed, _auto_seq])
	return _auto_rng.randi() % n


func has_pending_player_choice() -> bool:
	## 「是不是还有等玩家点的东西」—— 界面 / 探针 / 回归共用的**唯一判据口**。
	## ⚠️ 只列「不点就卡住」的那些：`_clock_pending`（缺陷时钟自动换回合）、
	##    `primal_*`（演出段）、`_pending_fire_enter`（内部链）都是自动推进的，不算。
	return assemble_combo_pending or foresight_mode or foresight_pick \
			or eliminate_pending or energy_matter_pending or overhaul_pending or revive_pending \
			or crow_pending or whale_pending or regret_pending or shadow_step_pending \
			or focus_pending or merge_pending or wish_pending or recruit_pending \
			or creation_pending or cannonize_pending or surprise_pending \
			or endless_pending or rebirth_pending or paint_pending


func auto_resolve_choices(max_rounds := 64) -> int:
	## 替玩家把所有待办**随机**点完，返回处理步数。
	## 上限是防呆（组合排队 / 某条 pending 自愈失败会空转），不是业务上限。
	var steps := 0
	while steps < max_rounds and has_pending_player_choice():
		if not _auto_resolve_one():
			break
		steps += 1
	return steps


func _auto_resolve_one() -> bool:
	## 解决**一个**选择，返回 true = 这一步动过（哪怕只是把无效待办收掉）。
	## 顺序：组合 → 预判 → 选牌族（手牌 / 卡组 / 弃牌区）→ 棋盘格子。
	## 每条分支在「候选为空 / 选取失败」时都**就地收掉 pending** —— 漏一条就是
	## 玩家卡在面板上出不了牌（`use_spell` 开头有 pending 闸门）。
	if assemble_combo_pending:
		return _auto_pick_combo()
	if foresight_mode:
		# 预判①/②：原本等玩家点按钮。随机挑一个（①弃牌区的 0 费技能 / ②卡组随机取）。
		foresight_choose(1 if _auto_pick_index(2) == 0 else 2)
		return true
	if foresight_pick:
		var fs_o := foresight_options()
		var fs_i := _auto_pick_index(fs_o.size())
		if fs_i < 0 or not foresight_pick_card(fs_o[fs_i]):
			foresight_pick = false
		return true
	if eliminate_pending:
		var el_o := eliminate_options()
		var el_i := _auto_pick_index(el_o.size())
		if el_i < 0 or not eliminate_pick(el_o[el_i]):
			eliminate_pending = false
			eliminate_last_drawn = _flush_deck_edit_draw("eliminate")
		return true
	if energy_matter_pending:
		# R957h 能量物质：随机挑最多 ENERGY_MATTER_PICK 张（走 `_auto_pick_index`，同种子回放一致）。
		# 抽中的从候选里删掉，避免同一张被挑两次；一张都挑不到就把待办收掉。
		var em_o := energy_matter_options()
		var em_sel: Array[int] = []
		for _em_k in mini(ENERGY_MATTER_PICK, em_o.size()):
			var em_i := _auto_pick_index(em_o.size())
			if em_i < 0:
				break
			em_sel.append(em_o[em_i])
			em_o.remove_at(em_i)
		if energy_matter_pick(em_sel) <= 0:
			energy_matter_pending = false
			energy_matter_last_drawn = _flush_deck_edit_draw("energymatter")
		return true
	if overhaul_pending:
		var oh_o := overhaul_options()
		var oh_i := _auto_pick_index(oh_o.size())
		if oh_i < 0 or not overhaul_recall(oh_o[oh_i]):
			overhaul_pending = false
			overhaul_remaining = 0
		return true
	if revive_pending:
		var rv_o := revive_options()
		var rv_i := _auto_pick_index(rv_o.size())
		if rv_i < 0 or not revive_recall(rv_o[rv_i]):
			revive_pending = false
			revive_remaining = 0
		return true
	if shadow_step_pending:
		var ss_o := shadow_step_options()
		var ss_i := _auto_pick_index(ss_o.size())
		if ss_i < 0 or not shadow_step_recall(ss_o[ss_i]):
			shadow_step_pending = false
			shadow_step_remaining = 0
		return true
	if crow_pending:
		var cr_o := crow_options()
		var cr_i := _auto_pick_index(cr_o.size())
		if cr_i < 0 or not crow_recall(cr_o[cr_i]):
			crow_pending = false
		return true
	if whale_pending:
		var wh_o := whale_options()
		var wh_i := _auto_pick_index(wh_o.size())
		if wh_i < 0 or not whale_pick(wh_o[wh_i]):
			whale_pending = false
			whale_remaining = 0
		return true
	if regret_pending:
		var rg_o := regret_options()
		var rg_i := _auto_pick_index(rg_o.size())
		if rg_i < 0 or not regret_pick(rg_o[rg_i]):
			regret_pending = false
		return true
	if focus_pending:
		var fc_o := focus_options()
		var fc_i := _auto_pick_index(fc_o.size())
		if fc_i < 0 or not focus_pick(fc_o[fc_i]):
			focus_cancel()
		return true
	if wish_pending:
		var ws_o := wish_options()
		var ws_i := _auto_pick_index(ws_o.size())
		if ws_i < 0 or not wish_pick(ws_o[ws_i]):
			wish_pending = false
		return true
	if merge_pending:
		var mg_o := merge_deck_options()
		var mg_i := _auto_pick_index(mg_o.size())
		if mg_i < 0 or not merge_pick(mg_o[mg_i]):
			merge_cancel()
		return true
	if recruit_pending:
		var rc_c := recruit_cards()
		var rc_i := _auto_pick_index(rc_c.size())
		if rc_i < 0 or not recruit_pick(rc_i):
			recruit_cancel()
		return true
	if creation_pending:
		var cn_o := creation_options()
		var cn_i := _auto_pick_index(cn_o.size())
		if cn_i < 0 or not creation_pick(cn_o[cn_i]):
			creation_pending = false
			creation_remaining = 0
		return true
	if cannonize_pending:
		var cz_o := cannonize_options()
		var cz_i := _auto_pick_index(cz_o.size())
		if cz_i < 0 or not cannonize_pick(cz_o[cz_i]):
			cannonize_pending = false
			cannonize_remaining = 0
		return true
	if surprise_pending:
		var sp_o := surprise_options()
		var sp_i := _auto_pick_index(sp_o.size())
		if sp_i < 0 or not surprise_pick(sp_o[sp_i]):
			surprise_pending = false
			surprise_remaining = 0
		return true
	if endless_pending:
		var en_o := endless_options()
		var en_i := _auto_pick_index(en_o.size())
		if en_i < 0 or not endless_pick(en_o[en_i]):
			endless_abort()
		return true
	if rebirth_pending:
		var rb_o := rebirth_options()
		var rb_i := _auto_pick_index(rb_o.size())
		if rb_i < 0 or not rebirth_pick(rb_o[rb_i]):
			rebirth_pending = false
			rebirth_remaining = 0
		return true
	if paint_pending:
		var pt_o := paint_options()
		var pt_i := _auto_pick_index(pt_o.size())
		if pt_i < 0 or not paint_pick(pt_o[pt_i]):
			paint_cancel()
		return true
	return false


func _auto_pick_combo() -> bool:
	## 替玩家把组合页点完：随机填三个槽 → 提交。
	## * 强制底座（技术结合 9193 的构装体）→ ①槽已被引擎锁定，只随机挑 ②③；
	## * ②③ 只能放**接得住**的卡（`AssembleRules.valid_upper/lower`，与 UI / build 同一判据），
	##   否则 `assemble_combo_set_slot` 会当场拒收，三槽永远填不满；
	## * 填完仍拼不出产物（build 返回 null）→ 换一组再试；试满上限就收掉这次组合机会。
	##   ⚠️ 绝不能留一个「填不满 / 拼不出」的组合页给玩家 —— 那正是这一轮要消灭的死锁。
	const COMBO_AUTO_TRIES := 12
	if not assemble_combo_pending:
		return false
	var cards := assemble_combo_cards()
	var n := cards.size()
	if n <= 0:
		assemble_combo_cancel()
		return true
	var locked := assemble_combo_locked_attr()
	for _attempt in COMBO_AUTO_TRIES:
		var ai := locked
		if ai < 0:
			ai = _auto_pick_index(n)
			if ai < 0:
				break
		var uppers: Array[int] = []
		var lowers: Array[int] = []
		for i in n:
			if i == ai:
				continue
			var c: CardData = cards[i]
			if AssembleRules.valid_upper(c.upper_effect):
				uppers.append(i)
			if AssembleRules.valid_lower(c.lower_effect):
				lowers.append(i)
		if uppers.is_empty() or lowers.is_empty():
			break
		var ui := uppers[_auto_pick_index(uppers.size())]
		# ②③ 尽量用不同的两张卡（同一张卡同时当上下半在组合页里拖不出来）
		var lowers2: Array[int] = []
		for li in lowers:
			if li != ui:
				lowers2.append(li)
		if lowers2.is_empty():
			lowers2 = lowers
		var li2 := lowers2[_auto_pick_index(lowers2.size())]
		if locked < 0:
			assemble_combo_set_slot("attr", ai)
		assemble_combo_set_slot("upper", ui)
		assemble_combo_set_slot("lower", li2)
		if assemble_combo_preview() != null:
			# commit 内部会自己 cancel（手牌满 → 落空），失败也算这一步处理完了。
			assemble_combo_commit()
			return true
	# 兜底：拼不出来就收掉这次组合机会（排队中的会由 cancel 自动开下一次）
	assemble_combo_cancel()
	return true


func _fort_hand_target(card: CardData, own_index: int) -> int:
	## 给「目标在手牌里」的技能（系统升级 / 轻量化 / 回收 / 填充）挑一张**随机合法**手牌。
	## 排除刚塞进来占位的那张临时卡自己；没有候选 → -1（这个技能此刻打不出去）。
	var cand: Array[int] = []
	for i in state.hand.size():
		if i == own_index:
			continue
		var c: CardData = state.hand[i]
		if card.id == HAND_LIGHTEN_ID and c.kind != "盟友":
			continue
		if card.id == SYS_UPGRADE_ID and c.kind != "盟友" and not c.is_fort():
			continue
		cand.append(i)
	if cand.is_empty():
		return -1
	return cand[rng.randi() % cand.size()]


func _paint_bot_enter(p: Placement) -> void :
	## 「涂装机器人」8080（R404）的入场效果：请玩家选一个**其他**己方单位把它变掉。
	## 场上没有别的己方单位 → 直接落空：**不挂 pending**，否则玩家会卡在一个没得点的状态里
	## （与 `_start_cannonize()` 手牌为空时同样处理）。
	paint_src = _cell_of(p)
	paint_label = "涂装机器人" if (p.card != null and p.card.id == PAINT_BOT_ID
			and p.card.assemble.is_empty()) else "涂装"
	# ⚠️ 先挂 pending 再问候选：`paint_options()` 开头有 `if not paint_pending: return []`
	# 的守卫（它是给界面每帧调用的只读口），顺序反了会永远拿到空数组 → 效果恒落空。
	paint_pending = true
	if paint_src == Vector2i(-1, -1) or paint_options().is_empty():
		paint_pending = false
		paint_src = Vector2i(-1, -1)
		_log("%s：场上没有其他友方单位 → 效果落空" % paint_label)
		action.emit("paint_bot", {"cell": _cell_of(p), "card": p.card,
				"old": null, "new": null, "pending": false, "label": paint_label})
		return
	_log("%s：待选一个友方单位变成随机机械之心单位" % paint_label)
	action.emit("paint_bot", {"cell": paint_src, "card": p.card, "pending": true,
			"label": paint_label})


func paint_options() -> Array[Vector2i] :
	## 候选 = 场上**除自己以外**的己方单位（盟友 / 工事都算）；空数组 = 没有待办。
	## 卡面写的是「其他一个友方单位」→ 自己那格必须排除，否则玩家能把它自己变掉
	## （那只会在原地刷出一张随机卡，效果等于免费重抽）。
	if not paint_pending:
		return []
	var out: Array[Vector2i] = []
	for c: Vector2i in _side_cells(SIDE_SELF):
		if c == paint_src:
			continue
		var u: Placement = state.unit_at(c)
		if u != null and u.owner == SIDE_SELF:
			out.append(c)
	out.sort()
	return out


func paint_cancel() -> void :
	## 取消选择（右键 / Esc）：效果作废，**不**补抽、**不**改选。
	if not paint_pending:
		return
	paint_pending = false
	paint_src = Vector2i(-1, -1)
	_log("涂装机器人：取消选择 → 效果落空")


func paint_pick(cell: Vector2i) -> bool :
	## 确认一格：把它变成随机机械之心单位（池见 `_paint_pool()`）。
	if not paint_pending:
		return false
	if not paint_options().has(cell):
		return false
	paint_pending = false
	paint_src = Vector2i(-1, -1)
	return _paint_morph(cell)


func _paint_pool() -> Array[CardData] :
	## 涂装机器人的随机池 = **本职业奖励池里的单位卡**：kind 盟友 / 工事 + 机械之心 + rarity <= 2
	## （排除初始 3 / 怪物 4 / 事件 5 / 诅咒 6 —— 与奖励池、`_fort_skill_pool()` 同口径）。
	## ⚠️ 不写死卡 id：以后机械之心新加的盟友 / 工事自动进池。
	## ⚠️ 池里**含它自己** 8080：变出另一只涂装机器人是合法的，也不会连锁 ——
	##    "变成"不跑入场效果（见常量处口径 ③）。
	var out: Array[CardData] = []
	var repo := CardRepo.load_json()
	if repo == null:
		return out
	for c: CardData in repo.all_cards():
		if c.card_class != PlayerClass.MECH or c.rarity > 2:
			continue
		if c.kind != "盟友" and not c.is_fort():
			continue
		out.append(c)
	return out


func _paint_morph(cell: Vector2i) -> bool :
	## 把场上 `cell` 那个单位**原地变成**一张随机机械之心单位（涂装机器人的唯一结算口）。
	## 三条要点：①「变成」不是「被破坏」→ 直接 `state.board.erase()`，**不**走 `_destroy()`
	##   （死亡 / 击杀记功 / 零件回收者 / 思想钢印一个都不该触发）；
	## ②「变成」也不是「入场」→ 新单位**不跑**入场效果（避免失控要塞 / 量产型代达罗斯嵌套 pending）；
	## ③ 新单位照样吃道具常驻加成（`_relic_on_enter_buffs()`），与手牌打出同一口径。
	var pool := _paint_pool()
	var old: Placement = state.unit_at(cell)
	if old == null or pool.is_empty():
		_log("涂装机器人：没有可变成的单位 → 效果落空")
		return false
	var proto: CardData = pool[rng.randi() % pool.size()]
	var old_card: CardData = old.card
	state.board.erase(cell)
	var copy := CardData.from_dict(proto.to_dict())
	copy.traits = (copy.traits as Array).duplicate()
	copy.affixes = (copy.affixes as Array).duplicate()
	# `summon = true`：本回合 1 次行动（它是"刚出现"的单位，不该继承旧单位的行动数）。
	var np := state.place(copy, cell, SIDE_SELF, true)
	_relic_on_enter_buffs(np)
	_refresh_mnemosyne()          # 变出来的可能是谟涅摩叙涅（光环要立刻生效）
	_log("%s：%s → 随机机械之心「%s」" % [paint_label, old_card.card_name, copy.card_name])
	action.emit("paint_bot", {"cell": cell, "old": old_card, "new": copy,
			"old_name": old_card.card_name, "pending": false, "label": paint_label})
	return true


func _fort_swap_pair() -> Array[Vector2i]:
	## 双向传送 8061 的两个随机单位：都在场上、不免疫位移、换过去不落进对方后排。
	var units: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var u: Placement = state.unit_at(cell)
		if u == null or u.card.traits.has(DISPLACE_IMMUNE_TRAIT):
			continue
		units.append(cell)
	var pairs: Array = []
	for i in units.size():
		for j in range(i + 1, units.size()):
			if swap_pair_allowed(units[i], units[j]):
				pairs.append([units[i], units[j]])
	var out: Array[Vector2i] = []
	if pairs.is_empty():
		return out
	var pr: Array = pairs[rng.randi() % pairs.size()]
	out.append(pr[0])
	out.append(pr[1])
	return out


func _fort_board_targets(card: CardData) -> Array[Vector2i]:
	## 场上目标枚举：只覆盖机械之心技能池里 `target_mode == "unit"` 的那几张。
	## ⚠️ 与 `_autoplay_spell_targets()` 分开写：那个是给鸭语耳环「打手牌里已有的卡」
	##    用的，口径已冻结（改动会让 R285 的断言漂）；这里按技能池重写一份更严格的判据。
	var out: Array[Vector2i] = []
	if card.id == ENERGY_CANNON_ID:
		# 聚能炮击 9145：任意**敌方**单位
		for c in _side_cells(SIDE_OPPONENT):
			if state.unit_at(c) != null:
				out.append(c)
		return out
	if card.id == BLADE_GIFT_ID:
		# 辅助刃 9164（R291）：只吃**己方盟友**（工事不行）。
		for bc: Vector2i in _side_cells(SIDE_SELF):
			var bu: Placement = state.unit_at(bc)
			if bu != null and bu.owner == SIDE_SELF and bu.card.kind == "盟友":
				out.append(bc)
		return out
	if card.id == DUPLICATE_ID:
		# 复制术 9165（R291）：己方盟友或工事。
		for dc: Vector2i in _side_cells(SIDE_SELF):
			var du: Placement = state.unit_at(dc)
			if du != null and du.owner == SIDE_SELF \
					and (du.card.kind == "盟友" or du.card.is_fort()):
				out.append(dc)
		return out
	if card.id == AID_FIRE_ID:
		# 援护炮击 9192（R582）：8 伤 + 目标本回合力量 -8 → 与聚能炮击同口径，只打敌方单位。
		# ⚠️ 与下面那两条一样，漏了就会落进 `_:` → 返回空池 → 抽到它当场白跳。
		for c in _side_cells(SIDE_OPPONENT):
			if state.unit_at(c) != null:
				out.append(c)
		return out
	if card.id == MERGE_ID:
		# 合体 9167（R298）：目标 = 己方**盟友或工事**（与拆解 / 重组同口径）。
		# 素体由 `_merge_spell()` 从卡组随机取一张（本卡不在这里选第二段）。
		for mc in _side_cells(SIDE_SELF):
			var mu: Placement = state.unit_at(mc)
			if mu != null and mu.owner == SIDE_SELF \
					and (mu.card.kind == "盟友" or mu.card.is_fort()):
				out.append(mc)
		return out
	if card.id == BREAKTHROUGH_ID or card.id == IMPACT_CANNON_ID:
		# 集中突破 9162 / 冲击炮 9163（R290）：与聚能炮击同口径，只打**敌方**单位。
		# ⚠️ 漏了这一支就会落进下面的 `_:` → 返回空池 → 失控要塞抽到它当场白跳。
		for c in _side_cells(SIDE_OPPONENT):
			if state.unit_at(c) != null:
				out.append(c)
		return out
	for c2 in _side_cells(SIDE_SELF):
		var u: Placement = state.unit_at(c2)
		if u == null or u.owner != SIDE_SELF:
			continue
		var ally_like := u.card.kind == "盟友" or u.card.is_fort()
		match card.id:
			SELF_REPAIR_ID, ARMOR_PLATE_ID, SHARED_SHIELD_ID:
				# 8035 / 8044 / 8069：只吃**盟友**（工事不行）
				if u.card.kind != "盟友":
					continue
				if card.id == SHARED_SHIELD_ID and u.card.has_affix(AFFIX_SHARED_SHIELD):
					continue
				out.append(c2)
			UPGRADE_ID, DEMOLISH_ID, TRANSCEND_ID, REORG_ID, REBOOT_ID:
				if ally_like:
					out.append(c2)
			_:
				pass
	return out


func _mass_daedalus_enter(p: Placement) -> void :
	## 「量产型代达罗斯」8074（R271，3 费普通盟友 3/12/1/1）：入场时**选一张手卡**
	## 变成「聚能炮击」（全屏选卡页 kind = "cannonize"）。
	## 「随机变化入手 +2 攻 +2 血」在 `_apply_random_born()` 里、复制那一刻就烤进数值了，
	## 入场这里不再处理 —— 否则随机出来的那张会重复加一遍。
	_start_cannonize(1, "量产型代达罗斯")


func _refresh_mnemosyne() -> void :
	## 「谟涅摩叙涅」8072（R271）：**这张卡在场时**，所有敌人力量 -X，X = 它的改造层数。
	## 同场多张 → 各算各的再加起来（卡面写的是「这张卡在场时」，不是效果区那种
	## 「多张不叠加」的口径）。
	## 与 `_refresh_dark_lord` 同范式：**只写 Placement 字段**（`mnemo_down`），不碰 card ——
	## 敌方关卡单位用的是卡库共享实例，写 card 会跨局泄漏；不写 card 也就不需要离场还原。
	## 调用点 = 层数 / 在场数会变的六处：双方回合开始、我方单位落地、两个改造口、单位被破坏。
	var total := 0
	for c1: Vector2i in state.board:
		var m: Placement = state.board[c1]
		if m.owner == SIDE_SELF and m.card.id == MNEMOSYNE_ID:
			total += m.upgrade_stacks
	for c2: Vector2i in state.board:
		var u: Placement = state.board[c2]
		u.mnemo_down = total if u.owner == SIDE_OPPONENT else 0


func _apply_random_born(card: CardData) -> void :
	## 「以**随机变化**的方式加入手卡」的**唯一结算口**（R271）：
	##   * 谟涅摩叙涅 8072 → 手卡内费用 -2（`hand_cost_delta`，离手自动失效）；
	##   * 量产型代达罗斯 8074 → +2 攻 +2 血（直接烤进副本的数值）。
	## 其它卡只留 `random_born` 标记 —— 以后再加「随机变化有收益」的卡，只改这里。
	## R455：标记**只在战斗内**产生（`_transform_hand_card(random_born=true)` / 惊喜运单
	##   `surprise_pick()`）；战斗外把卡组里的卡随机换掉（源数之力 6002 / 卡片商人·旧换新 /
	##   鸭鸭工匠…）**不算**「随机变化」，`RunState.build_deck()` 进战斗时也会把残留清零。
	if card == null or not card.random_born:
		return
	if card.id == MNEMOSYNE_ID:
		state.hand_cost_delta[card] = int(state.hand_cost_delta.get(card, 0)) \
				+ MNEMOSYNE_RAND_DISCOUNT
		_log("谟涅摩叙涅：以随机变化的方式入手 → 手卡内费用 -%d" % MNEMOSYNE_RAND_DISCOUNT)
	elif card.id == MASS_DAEDALUS_ID:
		card.power += MASS_DAEDALUS_BORN_ATK
		card.health += MASS_DAEDALUS_BORN_HP
		_log("量产型代达罗斯：以随机变化的方式入手 → +%d 攻 +%d 血"
				% [MASS_DAEDALUS_BORN_ATK, MASS_DAEDALUS_BORN_HP])


# ── R271：手卡变化（「量产型代达罗斯」入场 / 「创意」回合开始）──

func _start_cannonize(n: int, src: String) -> void :
	## 开一组「选一张手卡变成聚能炮击」的待办（UI 侧 `_pick_active_kind` = "cannonize"）。
	## 手牌为空 → 直接落空：不弹面板、不留 pending（否则玩家会被一个没得选的面板卡住）。
	if state.hand.is_empty():
		_log("%s：手牌为空，没有可变化的卡 → 效果落空" % src)
		action.emit("cannonize", {"pending": false, "remaining": 0, "source": src})
		return
	cannonize_pending = true
	cannonize_remaining += n
	cannonize_src = src
	_log("%s：待选 %d 张手卡变成聚能炮击" % [src, cannonize_remaining])
	action.emit("cannonize", {"pending": true, "remaining": cannonize_remaining, "source": src})


func cannonize_options() -> Array[int]:
	## 候选 = **全部**手牌（业务下标 = 手牌下标）；空数组 = 没有待办。
	if not cannonize_pending:
		return []
	var out: Array[int] = []
	for i in state.hand.size():
		out.append(i)
	return out


func cannonize_pick(hand_index: int) -> bool:
	## 确认一张：原位变成「聚能炮击」的独立副本。
	## 这是**确定**变化（不是随机）→ `random_born = false`，不会触发谟涅摩叙涅 / 量产型代达罗斯。
	if not cannonize_pending:
		return false
	if hand_index < 0 or hand_index >= state.hand.size():
		return false
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(ENERGY_CANNON_ID) if repo != null else null
	if proto == null:
		cannonize_pending = false
		cannonize_remaining = 0
		return false
	var res := _transform_hand_card(SIDE_SELF, hand_index, proto, cannonize_src, false)
	var body: CardData = res.get("new", null) as CardData
	cannonize_remaining = maxi(0, cannonize_remaining - 1)
	if cannonize_remaining == 0:
		cannonize_pending = false
	action.emit("cannonize_pick", {"card": body, "index": hand_index,
			"remaining": cannonize_remaining})
	return body != null


func _creation_tick(side: String) -> void :
	## 「创意」8070（R271，2 费史诗效果卡）：**回合开始时**，选一张手卡变成一张随机
	## 「被改造时有额外效果」的卡，并使其获得改造：生命 +2。
	## * 挂在 `_begin_turn` **抽牌之后**（与新生 9148 同位置：刚抽完的那手牌才是候选）；
	## * 效果区几张就逐份结算（`creation_remaining`，与新生 / 专注同口径）；
	## * 敌方侧没有真实手牌（只记张数）→ 对称落空，不开面板。
	var copies := 0
	for c: CardData in (state.effects if side == SIDE_SELF else state.enemy_effects):
		if c.id == CREATION_ID:
			copies += 1
	if copies <= 0:
		return
	if side != SIDE_SELF:
		_log("创意（对方）：敌方没有真实手牌 → 效果落空")
		return
	if state.hand.is_empty():
		_log("创意：手牌为空 → 本回合不触发")
		action.emit("creation", {"pending": false, "copies": copies, "remaining": 0})
		return
	creation_pending = true
	creation_remaining = copies
	_log("创意：效果区 %d 张 → 待变化 %d 张手卡（随机「被改造有额外效果」的卡 + 生命 +2）"
			% [copies, copies])
	action.emit("creation", {"pending": true, "copies": copies, "remaining": copies})


func creation_options() -> Array[int]:
	## 创意的面板候选：**全部**手牌（业务下标 = 手牌下标）；空数组 = 没有待办。
	if not creation_pending:
		return []
	var out: Array[int] = []
	for i in state.hand.size():
		out.append(i)
	return out


func _random_creation_card() -> CardData:
	## 创意的随机池 = **玩家卡里「被改造时有额外效果」的那些**（不按职业过滤 ——
	## 卡面写的是「一张随机「被改造有额外效果」的卡牌」，这一族目前全是机械之心）。
	## 判据与 `_on_unit_upgraded()` 同源（`upgrade_atk_bonus` / `upgrade_hp_bonus` /
	## 「改造攻程·改造移速·改造抽牌」三个 trait），**不写死卡 id** ——
	## 以后新卡只要带这些字段就自动进池，不必回来改这里。
	## 池先按 id 排序再抽：rng 消耗顺序稳定 → 同种子回放可复现。
	var repo := CardRepo.load_json()
	if repo == null:
		return null
	var pool: Array[CardData] = []
	for c: CardData in repo.player_cards():
		# R275：重甲战车 8058 的改造收益是「每层受到的伤害 -1」（没有对应 trait / 字段），
		# 但它确实属于「被改造时有额外效果」—— 按 id 单独收进池，避免漏掉这一张。
		if c.upgrade_atk_bonus > 0 or c.upgrade_hp_bonus > 0 \
				or c.traits.has(UPGRADE_RANGE_TRAIT) or c.traits.has(UPGRADE_SPEED_TRAIT) \
				or c.traits.has(UPGRADE_DRAW_TRAIT) or c.id == HEAVY_TANK_ID:
			pool.append(c)
	if pool.is_empty():
		return null
	pool.sort_custom(func(a: CardData, b: CardData) -> bool: return a.id < b.id)
	return pool[rng.randi() % pool.size()]


func creation_pick(hand_index: int) -> bool:
	## 选一张手卡 → 随机变形成「被改造有额外效果」的卡，并获得改造：生命 +2。
	## 「获得改造」与集体改造 8031 完全同一条口径：奖励走唯一口（素体 +1 血 / 骨骼 +1 攻 +1 血）
	## + 层数随身带（侦察塔 / 堡垒 / 无限装甲都会照常响应）。
	if not creation_pending:
		return false
	if hand_index < 0 or hand_index >= state.hand.size():
		return false
	var pick := _random_creation_card()
	if pick == null:
		creation_pending = false
		creation_remaining = 0
		return false
	var res := _transform_hand_card(SIDE_SELF, hand_index, pick, "创意", true)
	var body: CardData = res.get("new", null) as CardData
	if body != null:
		body.power += _upgrade_atk_gain(body, 0)
		body.health += _upgrade_hp_gain(body, CREATION_HP)
		body.upgrade_stacks += 1
		_log("创意：%s → %s（改造 +生命，%d 攻 / %d 血）"
				% [str(res.get("old", null)), body.card_name, body.power, body.health])
		_inspire_tick()   # R300 激发：创意改造一张手牌 = 一次改造动作
	creation_remaining = maxi(0, creation_remaining - 1)
	if creation_remaining == 0:
		creation_pending = false
	action.emit("creation_pick", {"card": body, "index": hand_index,
			"remaining": creation_remaining})
	return body != null


func _surprise_tick(side: String) -> void :
	## 「惊喜运单」8079（R331，机械之心 2 费稀有效果）：**回合开始时**，
	## 选卡组一张卡 → 把它变成一张随机卡并加入手卡。
	## * 挂在 `_begin_turn` **抽牌之后**（与创意 / 新生同位置：刚抽完的牌库才是候选）；
	## * 效果区几张就逐份结算（`surprise_remaining`，与创意 / 新生同口径）；
	## * 敌方侧不做选牌决策（AI 没有「选卡组一张」这一层）→ 对称落空。
	var copies := 0
	for c: CardData in (state.effects if side == SIDE_SELF else state.enemy_effects):
		if c.id == SURPRISE_ID:
			copies += 1
	if copies <= 0:
		return
	if side != SIDE_SELF:
		_log("惊喜运单（对方）：敌方不做选牌决策 → 效果落空")
		return
	if state.deck.is_empty():
		_log("惊喜运单：卡组为空 → 本回合不触发")
		action.emit("surprise", {"pending": false, "copies": copies, "remaining": 0})
		return
	# R969：份数按**卡组实际张数**封顶 —— 效果区 2 张、卡组只剩 1 张时，第一份选完
	# 卡组就空了；旧版还会为第二份开一个「0 候选、没有取消按钮」的面板，
	# 面板关不掉 → 回合永远推进不了（店长实报「卡组为 0 时强制变化卡组会卡死」）。
	var usable:= mini(copies, state.deck.size())
	if usable < copies:
		_log("惊喜运单：卡组只剩 %d 张 → 本次只结算 %d 份（效果区 %d 张）"
				% [state.deck.size(), usable, copies])
	surprise_pending = true
	surprise_remaining = usable
	_log("惊喜运单：效果区 %d 张 → 待选 %d 张卡组卡" % [copies, usable])
	action.emit("surprise", {"pending": true, "copies": copies, "remaining": usable})


func surprise_options() -> Array[int]:
	## 面板候选 = **全部**卡组下标（业务下标 = 牌库下标）；空数组 = 没有待办。
	## ⚠️ 给下标不给 id：卡组里可能有被生产订单 / 自主升级 / 淘汰改过数值的同 id 副本。
	if not surprise_pending:
		return []
	var out: Array[int] = []
	for i in state.deck.size():
		out.append(i)
	return out


func surprise_pick(deck_index: int) -> bool:
	## 确认一张：卡组第 deck_index 张**离开卡组**，换成一张随机奖励卡**加入手卡**。
	## * 随机池 = `_random_reward_card()`（本职业奖励池按稀有度三等分随机，
	##   与随心组装 9144 同池）—— 「随机卡」不会变成别职业的卡或诅咒；
	## * 这是**随机**变化 → `random_born = true` + `_apply_random_born()`
	##   （谟涅摩叙涅 -2 费 / 量产型代达罗斯 +2+2 照常触发）；
	## * 「变化一张卡」→ 走 `_invention_refund()`（发明专家 9143 照常回费）。
	if not surprise_pending:
		return false
	if deck_index < 0 or deck_index >= state.deck.size():
		return false
	var old_card: CardData = state.deck[deck_index]
	state.deck.remove_at(deck_index)
	var out_card: CardData = null
	var landed := false
	var pick: CardData = _random_reward_card(SIDE_SELF)
	if pick != null:
		out_card = CardData.from_dict(pick.to_dict())
		out_card.traits = (pick.traits as Array).duplicate()
		out_card.affixes = (pick.affixes as Array).duplicate()
		out_card.random_born = true
		out_card.own_copy = true
		landed = _grant_to_hand(out_card, "惊喜运单")
		_apply_random_born(out_card)
		_invention_refund(SIDE_SELF, "惊喜运单")
	surprise_remaining = maxi(0, surprise_remaining - 1)
	# R969：卡组已经空了 → 剩下的份数没有目标，直接收尾。
	# 不收尾就会留下一块「0 候选 + 确认键永远灰着」的面板，回合等它等到天荒地老。
	if surprise_remaining > 0 and state.deck.is_empty():
		_log("惊喜运单：卡组已空 → 剩余 %d 份不再结算" % surprise_remaining)
		surprise_remaining = 0
	if surprise_remaining == 0:
		surprise_pending = false
	if out_card == null:
		_log("惊喜运单：卡组里的 %s 已移除，但随机池为空 → 没变出卡" % old_card.card_name)
	else:
		_log("惊喜运单：卡组里的 %s → 随机「%s」（%s）" % [old_card.card_name,
				out_card.card_name, "加入手卡" if landed else "手牌已满 → 进弃牌区"])
	action.emit("surprise_pick", {"old": old_card, "card": out_card,
			"index": deck_index, "remaining": surprise_remaining, "landed": landed})
	return out_card != null


func surprise_skip() -> void:
	## 惊喜运单面板的「跳过」—— 放弃剩余的变形，卡组原封不动。
	## R969：**逃生口**。候选与 pending 一旦对不上（老存档 / 回放 / 以后再加的来路），
	## 玩家也一定能把这个面板关掉，不会卡在「0 候选 + 没有取消按钮」的死局里。
	if not surprise_pending:
		return
	var left:= surprise_remaining
	surprise_pending = false
	surprise_remaining = 0
	_log("惊喜运单：跳过剩余的 %d 次变形（卡组不变）" % left)
	action.emit("surprise_skip", {"skipped": left})


func _scrap_hand(side: String) -> String :
	## 「报废」8071（R271，机械之心 3 费史诗技能；R410 稀有 → 史诗）：把手牌里**其他所有卡**变成
	## 「聚能炮击」（此时报废自己已被 `use_spell` 移出手牌），并让这些卡**本回合**费用为 0。
	## * 走 `_transform_hand_card()` → 「发明专家」照常回费、"transform" 动作照常播；
	## * 「本回合 0 费」记 `turn_card_discount`（回合结束随表清空）——
	##   离开手卡后费用不再有意义，效果自然结束，正好对上卡面的「离开手卡即恢复原价」。
	if side != SIDE_SELF:
		return "报废：敌方没有真实手牌"
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(ENERGY_CANNON_ID) if repo != null else null
	if proto == null:
		_log("报废：卡库缺少「聚能炮击」(9145)，效果落空")
		return "报废：卡库缺少聚能炮击，效果落空"
	var n := 0
	for i in state.hand.size():
		var res := _transform_hand_card(side, i, proto, "报废", false)
		var body: CardData = res.get("new", null) as CardData
		if body == null:
			continue
		state.turn_card_discount[body] = int(state.turn_card_discount.get(body, 0)) \
				+ maxi(0, proto.cost)
		n += 1
	if n == 0:
		_log("报废：手牌里没有其他卡 → 效果落空")
		return "报废：手牌里没有其他卡"
	_log("报废：手牌 %d 张全部变成「聚能炮击」（本回合 0 费）" % n)
	action.emit("scrap", {"count": n})
	return "%d 张手牌变成聚能炮击（本回合 0 费）" % n


func _mass_mnemosyne_cannon_bonus(side: String) -> int:
	## 「量产型谟涅摩叙涅」8075 的**炮击额度入口**（R341 改版 = 「每回合一次」）。
	##
	## 卡面：「每回合一次：你使用「聚能炮击」时，该炮击伤害 +7，
	## 且它因自身效果抽到的那张卡费用 -1。」
	##
	## 返回 `MASS_MNEMOSYNE_DMG` = 这一发给 +7 并把本回合额度用掉；返回 0 = 不给。
	##
	## 三条纪律：
	##  ① **每座工事各一份额度**（用户口径 R341「各触发一次」）：额度记在
	##     `Placement.mass_mnemo_turn`（比对 `turn_total`，与无限装甲 8038 的
	##     `upgrade_feed_turn` 同一范式）→ 场上两座 = 一回合能触发两次；
	##     这座被打掉 / 回手后额度随之消失（新上场的那座重新算）。
	##  ② 判据只看**场上**（`state.board` 里 owner = 我方）。手牌 / 牌库 / 弃牌区里的
	##     8075 不算 —— 卡面写的是工事在场，与谟涅摩叙涅 8072 的光环同口径。
	##  ③ **本函数有副作用**（挑到哪座就把哪座的额度用掉）。所以调用方只能
	##     「打一发调一次」—— 目前唯一调用点是 `ENERGY_CANNON_ID` 分支的开头，
	##     顺序必须是「先判额度 → 再算伤害 → 再抽牌」。
	##
	## 挑哪座：**格位序号最小的那座**（`cell.y * 100 + cell.x`）。挑法必须确定 ——
	## `state.board` 是 Dictionary，单位移动是 erase + insert，遍历顺序会变，
	## 不排序的话回放会出现「两座之间该先烧哪座」的分歧（同卡同伤时看不出来，
	## 但额度消耗与减费落到哪张抽牌上是有差的）。
	##
	## 加成并进 **base** 再走 `_spell_dmg()`：附魔 / 魔法塔 / 荧光草 / 鸭之眼照常叠在
	## 「9+7」之上（与集中突破 9162 的改造加成同一口径，别直接改 `_op_deal_damage` 的入参）。
	if side != SIDE_SELF:
		return 0
	var pick: Placement = null
	var pick_key := 1 << 30
	for cell: Vector2i in state.board.keys():
		var p: Placement = state.board[cell]
		if p == null or p.owner != SIDE_SELF or p.card == null:
			continue
		if p.card.id != MASS_MNEMOSYNE_ID or p.mass_mnemo_turn == turn_total:
			continue
		var k:= cell.y * 100 + cell.x
		if k < pick_key:
			pick_key = k
			pick = p
	if pick == null:
		return 0
	pick.mass_mnemo_turn = turn_total
	_log("量产型谟涅摩叙涅：这一发「聚能炮击」伤害 +%d（本座工事的额度已用）"
			% MASS_MNEMOSYNE_DMG)
	return MASS_MNEMOSYNE_DMG


func _cannon_draw_discount(side: String, drawn: CardData) -> void :
	## 「量产型谟涅摩叙涅」8075（R271，2 费普通工事 0/10）：你使用「聚能炮击」时，
	## **它因自身效果抽到的那张卡**费用 -1。
	## R341：这条减费与「伤害 +7」**共用同一个「每回合一次」额度** —— 调用方只在
	## `_mass_mnemosyne_cannon_bonus()` 给了加成的那一发才调本函数。
	## * 判据 = 场上有没有本卡（多座不叠加 —— 与效果区 / 场地一贯的「有没有」口径一致）；
	## * 减费记 `state.card_discount`（**实例级**、本场有效）：这是「给那张卡打折」，
	##   不是「本回合打折」，所以它洗回牌库再抽到仍然便宜 1 费。
	if side != SIDE_SELF or drawn == null:
		return
	var n := 0
	for p: Placement in state.board.values():
		if p.owner == SIDE_SELF and p.card.id == MASS_MNEMOSYNE_ID:
			n += 1
	if n <= 0:
		return
	# R281 防御：减费按**实例**记账 → 这张必须是手牌里的独立副本（`FieldState.draw()`
	# 已保证；这里再兜一次，防止将来有别的抽牌路径绕开 draw()）。
	var idx := state.hand.size() - 1
	if idx < 0 or state.hand[idx] != drawn:
		return
	if not drawn.own_copy:
		var own := CardData.from_dict(drawn.to_dict())
		own.own_copy = true
		# R932：这次也是「同一张卡换实例」—— 旧对象身上的实例级记账要跟着搬，
		# 否则它已经吃过的减费（La 9282 / 礼帽 6087 …）会在这里静默归零。
		_migrate_card_state(drawn, own)
		state.hand[idx] = own
		drawn = own
	state.card_discount[drawn] = int(state.card_discount.get(drawn, 0)) \
			+ MASS_MNEMOSYNE_DISCOUNT
	_log("量产型谟涅摩叙涅：聚能炮击抽到的「%s」费用 -%d"
			% [drawn.card_name, MASS_MNEMOSYNE_DISCOUNT])

func _spawn_self_clone(card: CardData) -> void :
	## 野兔 9032（R82）：把**自己**复制一份塞进手牌。
	##
	## 为什么必须 `from_dict` 复制成新实例：卡库里是**共享实例**，直接把手牌里那张
	## 本身再 append 一次会让**同一个 CardData 对象在手牌里出现两次** ——
	## 之后任何按实例记账的表（turn_card_discount / card_discount）或 UI 高亮都会
	## 互相串（点一张两张都亮）。复制品是独立对象，两张互不影响。
	##
	## `is_ephemeral = true` 是**关键**：它把复制品标成「本场战斗内的衍生物」，
	## 于是手牌回合结束 / 场上离场时都直接消失、不进弃牌区。
	## 被打死的**原卡**没有这个标记，照常进弃牌区被洗回牌库 —— 两条路径不能混。
	## 复制卡**保留** CLONE_TRAIT，所以打出它会再次触发本分支（用户要的口径：还能再复制）。
	##
	## 手牌满了就**不生成**（不给白拿的牌，也不洗牌）—— 与 _fetch_skill_card 同一口径。
	## 注：实际流程里**几乎走不到**这个分支 —— 复制发生在「打出的那张已离手」之后，
	## 手牌刚好腾出一格，所以永远是「不满」。留着是防御（例如将来改成从别处触发复制）。
	var clone := _new_own_card(card)
	# R638（店长口径，**推翻 R624**）：复制品**完整继承商店附魔** —— 已烤进 cost / power /
	# health 的数值、附魔带出来的 affix（保存 / 次元）、「【附魔】…」标注与 `enchant` 标记
	# 一起带走。口径与鸭血 6024（R636「完整复制」）统一：复制就是复制，不做减法。
	# ⚠️ 本函数**不许**调 `RunState.strip_enchant()` —— 它现在只留给复制术 9165
	#    （那个复制的是场上单位，卡上的数值另有改造叠加，见 `_duplicate_spell`）。
	# （本局永久成长 `card_growth` 本来就不是附魔，照旧跟着卡种走，见 `RunState.card_with_mod()`。）
	clone.traits = (card.traits as Array).duplicate()   # 切断与卡库的共享引用
	clone.is_ephemeral = true      # 衍生物标记：离场消失、不进弃牌区（卡库原卡没有它）
	# R319（用户口径）：复制品是「短暂复制」= 次元 + 回合结束消失 → 徽标写**次元**，
	# 不再是本体那个「幻影」（幻影只说明「手牌里会消失」，看不出离场也消失）。
	# `from_dict` 已经重建了一份 affixes（card_data.gd 逐条 append），可以直接改，
	# 不会串到卡库实例。继承来的字段除了「幻影」全部保留（保存 / 死亡 / 附魔带来的次元…）。
	# ⚠️ **幻影必须摘掉**：它是「打出就再复制一张」的触发标记，复制品带着它就能
	#    一张接一张无限链下去（R91 / R319 的口径：幻影只留在本体上）。
	clone.affixes.erase(AFFIX_PHANTOM)
	if not clone.affixes.has(AFFIX_DIMENSION):
		clone.affixes.append(AFFIX_DIMENSION)
	# R299：手牌满 → 走 `_grant_to_hand`；它认得 `is_ephemeral`，会把衍生物送进**消耗区**
	# 而不是弃牌区（弃牌区会被洗回牌库 → 无限刷）。
	_grant_to_hand(clone, card.card_name)
	_log("%s：手牌增加一张复制（回合结束前可打出）" % card.card_name)
	action.emit("self_clone", {"card": clone, "from": card})


## ── R120：**改造奖励的唯一口**（素体 / 战斗骨骼这类卡面字段）──
##
##   R84 起「被改造时 +N 力 / +M 血」改读**卡面字段**（`CardData.upgrade_atk_bonus` /
##   `upgrade_hp_bonus`），但当时只有「升级」8027 与「加厚装甲」8044 两个入口真的读了它 ——
##   自我修复 8035 / 改造工厂 8037 / 超越极限 8053 / 集体改造 8031 / 系统升级 8039 /
##   批量传输 8040 / 自主升级 8045 / 生产订单 8048 / 代达罗斯 8060 全都漏掉，
##   于是素体（+1 生命）在这些改造下**白挨**（用户 R120 报的缺陷）。
##
##   现在**所有**施加改造的入口都必须调这两个函数取增量，不许再手写 `+ c.upgrade_hp_bonus`。
##   口径（用户确认）：**任何**改造都生效，含手牌与牌库里的改造。
##
##   两张卡定义了这个口的两个特例：
##   * 素体 8025（`upgrade_hp_bonus = 1`）：任何改造额外 +1 生命。
##   * 侦察塔 8032（trait「改造层数」）：改造**不**加自身攻击力（恒为 0）——
##     它的收益是光环易伤（见 `_scout_aura_bonus`），加在敌人身上而不是塔自己身上。
func _upgrade_atk_gain(c: CardData, base_atk: int = 0) -> int:
	## 一次改造给这张卡加的**力量** = 来源给的基数 + 卡面自己的改造奖励；
	## 带 trait「改造层数」（侦察塔）的卡**恒为 0** —— 它 0 攻就是 0 攻。
	if c == null:
		return base_atk
	if c.traits.has(STACK_DAMAGE_TRAIT):
		return 0
	return base_atk + c.upgrade_atk_bonus


func _upgrade_hp_gain(c: CardData, base_hp: int = 0) -> int:
	## 一次改造给这张卡加的**生命** = 来源给的基数 + 卡面自己的改造奖励（素体 +1）。
	if c == null:
		return base_hp
	return base_hp + c.upgrade_hp_bonus


func _stack_hp_bonus(p: Placement) -> int:
	## 「改造生命层」（堡垒 8034，R274）在**当前层数**下应得的额外生命。
	## 层数来源不限 —— 手牌 / 牌库里的改造由 `FieldState.place()` 折进来，
	## 场上改造由 `_add_upgrade_stack()` 逐层补，两边记的都是 `upgrade_stacks`。
	if p == null or p.card == null:
		return 0
	if not p.card.traits.has(STACK_HP_TRAIT):
		return 0
	return p.upgrade_stacks * STACK_HP_PER


func _refresh_stack_hp(p: Placement) -> void:
	## 「改造生命层」的**唯一结算口**（R274）：把 `health` 调到「当前层数应得」的值。
	##
	## 差量法（目标值 - 已结算值）→ 幂等，同一层数调几次都只加一次；
	## 加的血并进 `upgrade_hp`，离场还原仍走 `_card_leaving_field()` 那条老路。
	##
	## 为什么不能像以前那样「改造时 +3 一次就完」：那样只有**当场那次改造**算数，
	## 手牌里攒的层数上场后白吃，而且自我修复 / 超越极限 / 共享护盾 / 改造工厂 /
	## 模仿者传导全都漏（都是自己手写的 +3 复制不到）。
	if p == null or p.card == null:
		return
	var want := _stack_hp_bonus(p)
	var delta := want - p.stack_hp_applied
	if delta == 0:
		return
	p.stack_hp_applied = want
	p.upgrade_hp += delta
	p.card.health += delta
	p.health += delta
	if p.health < 1:
		p.health = 1
	_log("堡垒：%s 改造 %d 层 → 生命 %+d（%d/%d）" % [
			p.card.card_name, p.upgrade_stacks, delta, p.health, p.card.health])


func _add_upgrade_stack(p: Placement) -> void:
	## 场上「改造层数 +1」的**唯一口**（R274）。
	## 除了 +1，还立刻按**新层数**重算「改造生命层」——
	## ⚠️ 新增改造入口一律走这里，别再裸写 `p.upgrade_stacks += 1`（漏一次就少一层收益）。
	if p == null:
		return
	p.upgrade_stacks += 1
	_refresh_stack_hp(p)
	# 谟涅摩叙涅 8072 的「每层 -1 敌力」也是「按层数」的族 —— 层数一变就得重算，
	# 否则超越极限 / 自我修复 / 加厚装甲 / 改造工厂给的层数不反映到光环上（R274 补）。
	_refresh_mnemosyne()


func _scout_aura_bonus(victim: Placement, victim_cell: Vector2i) -> int:
	## 「侦察塔」（8032，trait「改造层数」）的**光环易伤**（R120 用户口径）：
	## 站在它**攻击范围内**的敌人，受到**任何来源**的伤害都 +1 / 层改造。
	##
	##   * 「敌人」= **不同 owner** 的单位 —— 敌方的侦察塔照样罩我方（敌我对称）。
	##   * 多座塔 / 多层改造**可叠加**（每座塔各算各的层）。
	##   * 距离用**曼哈顿**（= `attack_distance` 的常态口径），范围读塔自己的
	##     `attack_range`（塔被改造加过攻程也算数）。
	##   * 塔自己掉血时不计（它是施放者）；`upgrade_stacks == 0` 的塔不贡献。
	##   * 只作用于**单位**：敌方 HP（玩家血条）不在光环范围内（卡面写的是「敌人」）。
	if victim == null or victim.card == null:
		return 0
	var bonus := 0
	for other: Vector2i in state.board:
		var u: Placement = state.board[other]
		if u == victim or u.card == null or u.upgrade_stacks <= 0:
			continue
		if not u.card.traits.has(STACK_DAMAGE_TRAIT):
			continue
		if u.owner == victim.owner:
			continue
		if manhattan(other, victim_cell) <= u.effective_range():
			bonus += u.upgrade_stacks
	return bonus


func _apply_rapid_marks(p: Placement, amount: int) -> int:
	## R316 极速（9171）：「本回合所有敌人受到伤害 +N」的**统一施加口**。
	## 与「侦察塔光环」必须成对出现在**同两个落地口**：`_hit_unit`（普攻 / 多格效果 /
	## 陷阱 / 死亡…）与 `_op_deal_damage`（单目标技能卡）—— 只挂一处会让另一条路被绕过
	## （侦察塔当年就踩过这个坑，见 `_apply_scout_aura` 的注释）。
	## ⚠️ 只作用于**敌方单位**：我方单位被打不该吃自己的易伤；敌方 HP（没有 Placement）
	##    也不在此列 —— 与侦察塔「只加单位」同一口径。
	## ⚠️ 调用方要保证「一次伤害只加一次」（`_hit_unit` 里放在 `allow_redirect` 分支内）。
	if p == null or p.card == null or _rapid_enemy_bonus <= 0:
		return amount
	if p.owner == SIDE_SELF:
		return amount
	_log("极速：%s 受到的伤害 +%d（%d → %d）" % [
			p.card.card_name, _rapid_enemy_bonus, amount, amount + _rapid_enemy_bonus])
	return amount + _rapid_enemy_bonus


func _apply_scout_aura(p: Placement, amount: int) -> int:
	## R138：「侦察塔」光环易伤的**统一施加口** —— 返回加成后的伤害。
	## ⚠️ 单位扣血有**两个落地口**（见 `_unit_damage_taken` 的注释）：`_hit_unit`
	##   （普通攻击 / 多格效果 / 陷阱 / 死亡…）与 `_op_deal_damage`（**单目标技能卡**那条）。
	##   原来光环只挂在 `_hit_unit` → **技能卡打上去时被绕过**（用户实测反馈）。
	##   现在两边都调本函数，口径一致。
	if p == null or p.card == null:
		return amount
	var aura:= _scout_aura_bonus(p, _cell_of(p))
	if aura <= 0:
		return amount
	_log("侦察塔光环：%s 受到的伤害 +%d（%d → %d）" % [
			p.card.card_name, aura, amount, amount + aura])
	action.emit("scout_aura", {"cell": _cell_of(p), "card": p.card,
			"bonus": aura, "base": amount, "amount": amount + aura,
			"side": p.owner})
	return amount + aura


func _on_unit_upgraded(p: Placement) -> void :
	_assemble_execute(p, _cell_of(p), "upgraded")
	## R101：「每次获得改造时」触发（榴弹击手/重甲战车/机器鸟）。
	## 在**所有**给这张单位施加改造的入口末尾调用（升级/自我修复/加厚装甲/
	## 超越极限/模仿者传导/代达罗斯 群体改造）。
	##
	## R391（用户口径「无限装甲目前只有升级这一张卡触发」）：**无限装甲的供能也在这里**。
	## 以前它在 `_upgrade_unit` / `_transcend` / `_armor_plate` 三个入口各手调一次，
	## 于是凡是不走这三条路的改造 —— 自我修复 8035 / 共享护盾 8069 / 拾荒者 /
	## 合体 / 改装者 / 改造工厂 8037 / 模仿者传导 —— 全都不供能，玩家体感是
	## 「只有『升级』能触发」。现在统一在这个后置口触发，与「榴弹击手加射程」
	## 「机器鸟抽牌」同源：**只要是「被改造」，就一定会走到这里**。
	## ⚠️ 顺序：供能放在**最前面**。原先是 `_feed_upgrade_card()` 紧接
	##    `_on_unit_upgraded()` 调用，供能先于其它 trait 响应；放最前面才与旧行为等价
	##    （机器鸟等会往手里塞牌，先供能才不会被它挤掉手牌位置）。
	## ⚠️ 每回合一次由 `_feed_upgrade_card` 内部 `upgrade_feed_turn` 把守 ——
	##    改造工厂每回合都改造，不会变成白嫖多张。
	if p == null or p.card == null:
		return
	_feed_upgrade_card(p)
	if p.card.traits.has(UPGRADE_RANGE_TRAIT):      # 榴弹击手：攻击距离+1
		p.upgrade_range += 1
		p.card.attack_range += 1
		_log("改造触发：%s 攻击距离+1（→%d）" % [p.card.card_name, p.card.attack_range])
	if p.card.traits.has(UPGRADE_SPEED_TRAIT):      # R275 后无卡使用（重甲战车已改），留给未来
		p.upgrade_speed += 1
		p.card.move_speed += 1
		_log("改造触发：%s 移动速度+1（→%d）" % [p.card.card_name, p.card.move_speed])
	if p.card.traits.has(UPGRADE_DRAW_TRAIT):        # 机器鸟：抽1张
		if p.owner == SIDE_SELF:
			_assemble_draw_one()
		_log("改造触发：%s 改造时抽1张" % p.card.card_name)
	if p.card.traits.has(WASTE_BOT_TRAIT):          # R228 废弃机器人：每次被改造 → 全体敌方 1 伤
		_waste_bot_ping(p)
	# R585：组合产物的改造段改由 assemble.lower_effects 结算，避免本体 trait 再捞一次。
	if p.card.traits.has(CLUSTER_TURRET_TRAIT) and p.card.assemble.is_empty():     # R298 集束炮台：每次被改造 → 从卡组捞一张聚能炮击
		_cluster_turret_reload(p)

# ================= R298：集束炮台 9166 / 合体 9167 =================


func _cluster_turret_enter(p: Placement) -> void :
	## 「集束炮台」9166（R298，机械之心 2 费普通盟友 1/6/1/1）的**入场**效果：
	## 往抽牌库（`state.deck`）末尾塞 CLUSTER_TURRET_CANNON_COUNT 张「聚能炮击」9145。
	## ⚠️ 与生产订单 8048 同口径：`from_dict` 复制成独立实例 —— 卡库是共享实例，
	##    直接塞进去会让「这张炮击被改造 / 被附魔」泄漏到图鉴与下一局。
	if p == null or p.card == null:
		return
	if p.owner != SIDE_SELF:
		# 敌方没有真实牌库（只有抽象计数 opp_deck_count）→ 不入库，免得污染玩家卡组。
		_log("集束炮台：%s 入场（非我方，跳过入库）" % p.card.card_name)
		return
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(ENERGY_CANNON_ID) if repo != null else null
	if proto == null:
		_log("集束炮台：卡库缺少「聚能炮击」(9145)，入场效果落空")
		return
	var added := 0
	for _i in CLUSTER_TURRET_CANNON_COUNT:
		var c := CardData.from_dict(proto.to_dict())
		c.traits = (c.traits as Array).duplicate()
		_deck_add_random(c)
		action.emit("deck_added", {"card": c, "side": p.owner})
		added += 1
	_log("集束炮台：%s 入场 → 卡组 +%d 张「聚能炮击」（牌库 %d 张）" % [
			p.card.card_name, added, state.deck.size()])


func _cannon_tower_enter(p: Placement) -> void :
	## 「聚能塔」9300（R957i）的**入场**：往抽牌库洗入 CANNON_TOWER_DECK_ADD 张「聚能炮击」9145。
	## 与集束炮台 `_cluster_turret_enter()` **同一条口径**（同一落点口 `_deck_add_random`，
	## `from_dict` 复制成独立实例 —— 卡库是共享实例，直接塞进去会让改造 / 附魔泄漏到图鉴与下一局）。
	## ⚠️ 敌方不入库：敌方没有真实牌库（只有抽象计数 `opp_deck_count`），塞进去只会污染玩家卡组。
	if p == null or p.card == null:
		return
	if p.owner != SIDE_SELF:
		_log("聚能塔：%s 入场（非我方，跳过入库）" % p.card.card_name)
		return
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(ENERGY_CANNON_ID) if repo != null else null
	if proto == null:
		_log("聚能塔：卡库缺少「聚能炮击」(9145)，入场效果落空")
		return
	var added := 0
	for _i in CANNON_TOWER_DECK_ADD:
		var c := CardData.from_dict(proto.to_dict())
		c.traits = (c.traits as Array).duplicate()
		_deck_add_random(c)
		action.emit("deck_added", {"card": c, "side": p.owner})
		added += 1
	_log("聚能塔：%s 入场 → 卡组 +%d 张「聚能炮击」（牌库 %d 张）" % [
			p.card.card_name, added, state.deck.size()])


func _cannon_tower_attack(attacker: Placement, dst: Vector2i, side: String) -> void :
	## 「聚能塔」9300 的**攻击代替**结算口（R957i）。调用点只有 `attack()` 里那处特判。
	##
	## 流程：找牌库里的第一张炮击 → 取出（`_own_card` 独立化）→ 临时进手牌末尾 →
	## `use_spell(hi, dst, true)` 打出去 → 收尾。
	##
	## 为什么让它走 `use_spell` 而不是自己算 9 点伤害：
	##   这张卡的全部价值就在「它是把**真炮击**打出去」—— 谟涅摩叙涅 8075 的 +7 与抽牌减费、
	##   代达罗斯 8060 的生命成长、聚能机兵 8073 的回收，全都挂在那条链上
	##   （`_run_spell_effect` → `_note_card_played` → `self_cannon_plays`）。
	##   自己写一份等于同一张卡两套口径，日后加一条炮击协同就会漏一半。
	## ⚠️ 代价是它会像手牌里的牌一样按「打出一张牌」结算（含夜行的出牌上限）——
	##   被挡下时**必须把这张炮击插回牌库原位**，不许因为一次失败的攻击把它蒸发掉。
	if attacker == null or attacker.card == null:
		return
	# 与普攻同一置位口（R797 龟壳一类的「上一回合攻击过」判据）：塔确实宣布并执行了攻击。
	attacker.attacked_prev_turn = true
	var di := -1
	for i in state.deck.size():
		var dc: CardData = state.deck[i]
		if dc != null and dc.id == ENERGY_CANNON_ID:
			di = i
			break
	if di < 0:
		# 代替物不在：打空。照样横置 —— 它已经宣布攻击，只是没东西可打。
		_log("聚能塔：抽牌库里没有「聚能炮击」→ 这一下打空（不造成伤害）")
		action.emit("cannon_tower_empty", {"cell": _cell_of(attacker), "card": attacker.card})
		if state.board.has(_cell_of(attacker)):
			_tap(attacker, "行动完毕")
		return
	var cannon: CardData = _own_card(state.deck[di])
	state.deck.remove_at(di)
	state.hand.append(cannon)
	var hi := state.hand.size() - 1
	# ── 开火事件必须在 `use_spell` **之前**发 ────────────────────────────────
	# 界面靠它排「塔身充能 → 弹道 → 命中」这条演出，并且要把这一格的落点时刻登记下来
	# （`_cannon_tower_land_for()`），让随后 `_hit_unit` 发出的 `fx_impact` 跟着炮弹一起落地。
	# ⚠️ 顺序反了就是「血先掉、弹后到」：fx_impact 在 `use_spell` 内部就发出去了，
	#    事后再补弹道已经赶不上（R361 那个毛病）。伤害值此刻还不知道（谟涅摩叙涅会 +7），
	#    所以这里只报「谁开的火、打向哪一格」，数字仍归 fx_impact。
	action.emit("cannon_tower_fire", {"cell": _cell_of(attacker), "dst": dst,
			"card": cannon, "side": side})
	var plays_before := state.self_cannon_plays
	var msg := use_spell(hi, dst, true)
	var fired: bool = state.self_cannon_plays > plays_before
	if not fired:
		# 打不出去（出牌上限 / 结算前置条件不满足）→ 原样插回牌库原位，别让玩家的牌蒸发。
		while state.hand.has(cannon):
			state.hand.erase(cannon)
		state.deck.insert(clampi(di, 0, state.deck.size()), cannon)
		_log("聚能塔：这一发没能打出去（%s）→ 「聚能炮击」已放回抽牌库" % msg)
	else:
		_log("聚能塔：从抽牌库取出「聚能炮击」对 %s 打出（%s）" % [
				state.unit_at(dst).card.card_name if state.unit_at(dst) != null else "目标", msg])
	# 结果回执：界面据 `ok` 决定「炮弹真的炸了」还是「枪机卡壳、牌退回牌库」。
	action.emit("cannon_tower_result", {"cell": _cell_of(attacker), "dst": dst,
			"ok": fired, "side": side})
	if state.board.has(_cell_of(attacker)):
		_tap(attacker, "行动完毕")


func _cluster_turret_reload(p: Placement) -> void :
	## 「集束炮台」9166（R298）的**每次获得改造**效果：从卡组把一张「聚能炮击」加入手卡。
	## 挂点是 `_on_unit_upgraded()` —— 所有改造入口的统一后置口，所以「升级 / 加厚装甲 /
	## 超越极限 / 拾荒者 / 模仿者传导 / 改造工厂」全都自动吃到，不必给每个入口补分支。
	## ⚠️ R299（用户规则）：手牌满 → 那张炮击**照样从卡组取出来，直接进弃牌区** ——
	##    以前是「留在卡组」，等于这次改造白改；现在它至少落在弃牌区，之后还能洗回牌库。
	if p == null or p.card == null or p.owner != SIDE_SELF:
		return
	var di := -1
	for i in state.deck.size():
		if state.deck[i].id == ENERGY_CANNON_ID:
			di = i
			break
	if di < 0:
		_log("集束炮台：卡组里已经没有「聚能炮击」了")
		return
	var c: CardData = _own_card(state.deck[di])
	state.deck.remove_at(di)
	_grant_to_hand(c, "集束炮台")
	_log("集束炮台：%s 获得改造 → 从卡组取「%s」（牌库 %d 张）" % [
			p.card.card_name, c.card_name, state.deck.size()])
	action.emit("cluster_reload", {"cell": _cell_of(p), "card": c, "side": p.owner})


# ================= R465：折射炮 9211 =================


func _refract_grant_cannon() -> void:
	## 「折射炮」9211 的**打出时**效果：把一张「聚能炮击」9145 加入手卡。
	## * `from_dict` 复制成独立实例 —— 卡库是共享实例，直接塞进手牌会让这张炮击
	##   被改造 / 被附魔之后泄漏回图鉴与下一局（与生产订单 8048 / 集束炮台 9166 同口径）；
	## * 走 `_grant_to_hand()` 唯一口 —— 手牌满时它进弃牌区并 emit `hand_burn`，
	##   不会凭空蒸发（R299 用户规则）；那张卡之后还能被洗回牌库。
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(ENERGY_CANNON_ID) if repo != null else null
	if proto == null:
		_log("折射炮：卡库缺少「聚能炮击」(9145)，未能加入手卡")
		return
	var c := _new_own_card(proto)
	c.traits = (c.traits as Array).duplicate()
	var landed := _grant_to_hand(c, "折射炮")
	_log("折射炮：%s「聚能炮击」（手牌 %d 张）" % [
			"加入手卡" if landed else "手牌已满 → 进弃牌区", state.hand.size()])


func _refract_extra_shot(side: String, main_cell: Vector2i, amount: int) -> String:
	## 「折射炮」9211 的**第二半**：这一发「聚能炮击」除主目标外，再对一个随机
	## **其他敌方单位**造成等量伤害。返回给播报用的后缀（没触发就给空串）。
	##
	## 三条纪律：
	##  ① **不叠加**：效果区几张折射炮都只多打一发 —— 效果卡多张是常见的，若按张数
	##     叠加，三张 9211 就能让一发 9 伤炮击变成 36 伤，数值失控；
	##  ② 目标池**先排序再抽**：`state.board` 是 Dictionary，迭代顺序随移动变化，
	##     不排序会让回放 / 续档在同种子下抽到不同的人；
	##  ③ 抽人走 `rng`（不是 `RunState` 那套），与激发 8077 / 闪躲的口径一致。
	if side != SIDE_SELF or amount <= 0:
		return ""
	if not _refract_active():
		return ""
	var pool: Array[Vector2i] = []
	for cell: Vector2i in _side_cells(SIDE_OPPONENT):
		var q: Placement = state.unit_at(cell)
		if q != null and q.health > 0 and cell != main_cell:
			pool.append(cell)
	if pool.is_empty():
		_log("折射炮：除主目标外没有其他敌方单位 → 这一发没有折射")
		return ""
	pool.sort()
	var pick: Vector2i = pool[rng.randi_range(0, pool.size() - 1)]
	var q2: Placement = state.unit_at(pick)
	if q2 == null:
		return ""
	var qname:= q2.card.card_name
	# seq=1：主目标按无序号那一发（+160ms）先落地，流弹再晚一个 `FX_MULTI_HIT_GAP_MS`。
	var dealt:= _hit_unit(q2, amount, "折射", true, false, 1)
	_log("折射炮：流弹折射向 %s（-%d，这一发总量 %d）" % [qname, dealt, amount])
	action.emit("refract_shot", {"cell": pick, "amount": dealt, "name": qname,
			"main": main_cell})
	if dealt > 0 and q2.health <= 0:
		_destroy_dead()
	return "；折射 %s -%d" % [qname, dealt]


func _refract_active() -> bool:
	## 效果区里有没有「折射炮」（只判我方效果区：敌方没有真实效果卡列表）。
	for c: CardData in state.effects:
		if c != null and c.id == REFRACT_CANNON_ID:
			return true
	return false


# ================= R300：激发 8077 =================


func _wind_fairy_tick(side: String) -> void:
	## 风妖精（6042，R313）：**一回合打出第五张牌时**，对所有敌人造成 4 点伤害。
	## 挂点是 `_note_card_played()` —— 所有出牌路径（手牌 / 技能 / 效果 / 联机 / 回放）
	## 的唯一收尾口，计数在调用本函数前已经 +1。
	## ⚠️ 判「**恰好**第 5 张」而不是取模：计数每回合清零，一回合只可能触发一次；
	##    写取模会在计数被别的效果改动时冒出「第 10 张又触发一次」的歧义。
	## ⚠️ 伤害走 `_hit_unit()`（护盾 / 减伤 / 侦察塔光环照常生效），致死交 `_destroy_dead()`；
	##    与激发 8077 / 废弃机器人 9152 的「全体 ping」同口径。
	if side != SIDE_SELF or not self_relics.has(WIND_FAIRY_RELIC_ID):
		return
	if state.self_card_plays != WIND_FAIRY_AT:
		return
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var q: Placement = state.board[cell]
		if q != null and q.owner == SIDE_OPPONENT and q.health > 0:
			cells.append(cell)
	if cells.is_empty():
		_log("风妖精：场上没有敌方单位，效果落空")
		return
	cells.sort()   # 固定顺序：回放 / 同种子必须一致
	var hit:= 0
	var wf_cells: Array[Vector2i] = []   # R362：命中格子（界面绑着单位飘数字）
	for c: Vector2i in cells:
		var q2: Placement = state.board.get(c, null)
		if q2 == null or q2.health <= 0:
			continue
		_hit_unit(q2, WIND_FAIRY_DMG, "风妖精")
		wf_cells.append(c)
		hit += 1
	_destroy_dead()
	_log("风妖精：本回合第 %d 张牌 → 对所有敌人造成 %d 点伤害（%d 个目标）"
			% [WIND_FAIRY_AT, WIND_FAIRY_DMG, hit])
	action.emit("wind_fairy", {"dmg": WIND_FAIRY_DMG, "hits": hit, "cells": wf_cells})


func _duck_alarm_tick() -> void:
	## R844 鸭子闹钟（6085）：只在第 5 个我方回合触发一次，对全体敌方单位各 33 点伤害。
	## 不走 `_spell_dmg()`：它不是技能，不吃技能加伤 / 快速符文；护盾、减伤与光环照常。
	## 格子先排序，命中与死亡结算同太阳指环 / 风妖精；只打单位，不直击敌方 HP。
	if not self_relics.has(DUCK_ALARM_RELIC_ID) or turn_number != DUCK_ALARM_TURN:
		return
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var q: Placement = state.board[cell]
		if q != null and q.owner == SIDE_OPPONENT and q.health > 0:
			cells.append(cell)
	if cells.is_empty():
		_log("鸭子闹钟：第 5 回合，场上没有敌方单位，效果落空")
		return
	cells.sort()
	var hits: Array[Vector2i] = []
	for c: Vector2i in cells:
		var q2: Placement = state.board.get(c, null)
		if q2 == null or q2.health <= 0:
			continue
		_hit_unit(q2, DUCK_ALARM_DMG, "鸭子闹钟")
		hits.append(c)
	_destroy_dead()
	_log("鸭子闹钟：第 5 回合，对 %d 名敌人各造成 %d 点伤害"
			% [hits.size(), DUCK_ALARM_DMG])
	action.emit("relic", {"id": DUCK_ALARM_RELIC_ID,
			"text": "鸭子闹钟：全体敌人 -%d" % DUCK_ALARM_DMG})


func _sun_ring_tick() -> int:
	## R810 太阳指环（6082）：对所有敌方单位各 SUN_RING_DMG 点伤害。
	## **R812：每场战斗只放一次**（原先每个我方回合都放）—— 保险丝是 `_sun_ring_used`。
	## 为什么不用另做一个「战斗开始复位」：`GameEngine` 实例本身就是一场战斗，
	## 字段跟着实例走，换一场新战斗就是新实例（同缺陷时钟 `_clock_plays` 的理由）。
	## 与风妖精 6042 逐款同构（伤害走 `_hit_unit`、致死统一交 `_destroy_dead()`、
	## 最后 `action.emit` 让界面演出），差别只有触发时机与次数。
	## ⚠️ 格子先 `sort()`：Dictionary 迭代顺序不可依赖，回放 / 同种子必须一致。
	## ⚠️ 只打**场上的敌方单位**，不直击敌方 HP（没有单位时效果落空）。
	if not self_relics.has(SUN_RING_ID) or _sun_ring_busy or _sun_ring_used:
		return 0
	_sun_ring_busy = true
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var q: Placement = state.board[cell]
		if q != null and q.owner == SIDE_OPPONENT and q.health > 0:
			cells.append(cell)
	if cells.is_empty():
		_sun_ring_busy = false
		return 0
	# R812：**只有真的打到人才烧掉这一场的一次性额度** —— 开场还没有敌人的关卡
	# 不该把效果空放掉。放在这里（而不是函数入口）是有意的。
	_sun_ring_used = true
	cells.sort()
	var hits: Array[Vector2i] = []
	for c: Vector2i in cells:
		var q2: Placement = state.board.get(c, null)
		if q2 == null or q2.health <= 0:
			continue
		_hit_unit(q2, SUN_RING_DMG, "太阳指环")
		hits.append(c)
	_sun_ring_busy = false
	_destroy_dead()
	_log("太阳指环：对所有敌方单位造成 %d 点伤害（%d 个目标）"
			% [SUN_RING_DMG, hits.size()])
	action.emit("sun_ring", {"dmg": SUN_RING_DMG, "hits": hits.size(), "cells": hits})
	return hits.size()


func _harpoon_tick(p: Placement, dmg: int) -> void:
	## R810 海妖鱼叉（6083）：**同一回合内**每对一个敌人造成 HARPOON_HITS 次伤害，
	## 就对它再补 HARPOON_DMG 点。
	## 计数记在**单位自己身上**：`harpoon_hits` + `harpoon_turn`（回合钥匙）。
	##   * 用 `turn_number` 当钥匙 → 换回合自动从 0 重算，不必在回合开始扫全场
	##     （漏扫一只就是静默错账，与赫尔墨斯 `turn_dmg_key` 同一范式）；
	##   * 只认**我方回合**：卡面写「同一回合内」，那一回合是玩家的回合；
	##   * 只认**敌方单位**：打自己的单位不该攒层。
	## ⚠️ `_harpoon_busy`：**自己追加的那一笔不进计数**（R812 口径）。追加伤害也走
	##    `_hit_unit` → 又会调回本函数，见到 busy 立刻退 —— 否则第 3 次命中补完又算第 4 次，
	##    等于自我滚雪球（而且玩家根本看不出是自己滚出来的）。
	## ⚠️ 不在这里调 `_destroy_dead()`：本函数是在别人的 `_hit_unit` 里被调的，
	##    外层那条伤害链自己会收尾（`attack()` 走 `_reap`、技能走 `_destroy_dead`）。
	if _harpoon_busy or dmg <= 0:
		return
	if current_side != SIDE_SELF or p.owner != SIDE_OPPONENT:
		return
	if not self_relics.has(HARPOON_ID):
		return
	if p.harpoon_turn != turn_number:
		p.harpoon_turn = turn_number
		p.harpoon_hits = 0
	p.harpoon_hits += 1
	if p.harpoon_hits % HARPOON_HITS != 0:
		return
	if p.health <= 0:
		return    # 这一下已经打死了 —— 补刀没有意义（也不该再触发一次受击演出）
	var cell := _cell_of(p)
	_harpoon_busy = true
	_hit_unit(p, HARPOON_DMG, "海妖鱼叉")
	_harpoon_busy = false
	_log("海妖鱼叉：%s 本回合第 %d 次受伤 → 追加 %d 点伤害（剩余 %d）"
			% [p.card.card_name, p.harpoon_hits, HARPOON_DMG, p.health])
	action.emit("harpoon", {"cell": cell, "card": p.card,
			"amount": HARPOON_DMG, "hits": p.harpoon_hits})


func defect_clock_left() -> int:
	## R832：缺陷时钟（6084）**本场还要再打几张牌**才触发 —— 角标唯一的取数口。
	## 计数 `_clock_plays` 只活在引擎里：每个新 GameEngine = 一场新战斗，天然复位，
	## 所以读档续战之后角标与实际触发同源（RunState 不另存一份，免得两套账）。
	## R832：`_clock_plays` 到 DEFECT_CLOCK_AT 就封顶（见 `_note_card_played`），
	##    这里的 `mini` 只是防别的路径写脏 —— 双保险，不是主判据。
	##    本场已经白赚过一回合，角标恒「0」＝本场用光了，下一场重新数。
	return maxi(0, DEFECT_CLOCK_AT - mini(_clock_plays, DEFECT_CLOCK_AT))


func _clock_maybe_switch() -> void:
	## R810 缺陷时钟（6084）：本场第 DEFECT_CLOCK_AT 张牌打完 → 结束当前回合、
	## **跳过敌方回合**，直接开始新的我方回合。
	## 为什么要有这个「二次入口」：`_note_card_played()` 是出牌收尾的唯一口，但它被调用时
	## 这张牌还没彻底结算完（`play_from_hand` 之后还要处理枭熊倒地之类）—— 在那里直接
	## `end_turn()` 会把那些收尾动作搬进「下一个回合」。所以真正的切换放在**三个公共出牌
	## 入口的返回处**（play_from_hand / use_spell / use_effect），那时这张牌已经完全落地。
	if not _clock_pending:
		return
	# R942（店长实报「缺陷时钟处理很怪：打出删卡组那类卡时，会先跳过回合再处理效果」）：
	# 触发时钟的那张牌**自己还挂着待选**（专注 9122 / 负重减轻 8066 / 许愿 9168 /
	# 惊喜运单 8079 / 淘汰 9174 / 合体 9167 …从卡组或手牌里挑东西的卡）。
	# `has_pending_player_choice()` 为真 = 这张牌还没结算完：
	#   * 这里换回合 → 横幅先弹、手牌先被弃掉重抽，选卡页随后才开 → 玩家读到的是
	#     「先跳过回合，再处理效果」；
	#   * 更实质的错账：挑中的卡会落进**新回合**的牌堆 / 手牌，`focus` 那种按 deck 下标
	#     取的候选还可能因为重洗而对不上。
	# 所以**保留 `_clock_pending`**（不回落），等界面把待选点完再调 `clock_flush()`。
	if has_pending_player_choice():
		if not _clock_hold_logged:
			_clock_hold_logged = true
			_log("缺陷时钟：这张牌还有待选效果没结算 → 等选完再结束回合")
		return
	_clock_hold_logged = false
	if over:
		_clock_pending = false
		return
	# 时钟是「我方回合」的奖励：敌方回合里一律不切，顺手把挂起的账清掉 ——
	# 否则对手某次出牌会把这个待办蹭成一次 `end_turn()`（在错误的回合、错误的一方）。
	if current_side != SIDE_SELF:
		_clock_pending = false
		return
	_clock_pending = false
	_log("缺陷时钟：本场第 %d 张牌 → 结束当前回合，立刻开始新的我方回合（敌方回合被跳过）"
			% DEFECT_CLOCK_AT)
	action.emit("defect_clock", {"at": DEFECT_CLOCK_AT})
	end_turn(true)


func clock_pending_hold() -> bool:
	## R942：缺陷时钟是否正被「待选效果」挂起（界面据此决定要不要补刀 `clock_flush()`）。
	return _clock_pending


func clock_flush() -> void:
	## R942：待选点完之后的**补刀口** —— 界面每帧调一次（`battle_scene._sync_pick`）。
	## 幂等：没有挂起的时钟 / 还有别的待选时，`_clock_maybe_switch()` 自己会直接返回。
	_clock_maybe_switch()


func _inspire_tick() -> int:
	## 「激发」8077（R300，机械之心 2 费**史诗效果卡**）的**唯一结算口**：
	## 对**随机 INSPIRE_TARGETS 个敌人**各造成 INSPIRE_DMG 点伤害 ——
	## 效果区**每有一张**就各打一轮（卡面「可叠加」）。
	## R362（用户口径）：原先是「对所有敌人」，改成「随机两个」——场上不足两只时有多少打多少。
	##
	## 调用点必须全部是 **「改造动作」的末尾**（每个动作只调一次）：
	## 用户口径「无论一次性改造多少张都算一次」—— 批量改造 10 张也只打一轮。
	## 所以它**不**挂在 `_field_upgrade_grant()` / `_on_unit_upgraded()`（那两个是逐张的）。
	##
	## 三条落地细节：
	##   * 伤害走 `_hit_unit`（护盾 / 减伤 / 石肤 / 石肤光环照常生效），致死统一交
	##     `_destroy_dead()` —— 与废弃机器人 9152 的「全体 ping」同口径；
	##   * 只打**场上的敌方单位**，不直击敌方 HP（没有单位时效果落空）；
	##   * 每轮**独立抽取**：两轮可以打到不同两只，也可能重复打同一只（各自 3 点）；
	##     抽取走 `rng`（回放一致），命中顺序按格子排序（日志 / 飘字顺序稳定）；
	##   * ⚠️ 重入保护：本函数自己造成伤害 → 若某张敌方死亡反过来改造了我方卡，
	##     会再走进来。`_inspire_busy` 保证一次结算不被自己递归放大。
	if _inspire_busy:
		return 0
	var n := 0
	for c: CardData in state.effects:
		if c != null and c.id == INSPIRE_ID:
			n += 1
	if n <= 0:
		return 0
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var u: Placement = state.board[cell]
		if u != null and u.owner == SIDE_OPPONENT:
			cells.append(cell)
	if cells.is_empty():
		_log("激发：场上没有敌方单位，效果落空")
		return 0
	cells.sort()   # 固定顺序：回放 / 同种子必须一致
	_inspire_busy = true
	var hits := 0
	# R362：命中的格子一并带出去 —— 界面要**绑在被命中的单位头上**飘数字。
	# 改成「随机两个」之后，原来那行固定在棋盘上沿的「全体 -3」就是假的
	# （而且和风妖精的「全体 -4」长得像，实机被读成「激发打出就造成伤害」）。
	var hit_cells: Array[Vector2i] = []
	for _i in n:
		# R362：本轮**存活**的敌方格子重新收一遍（上一轮可能刚打死两只）。
		var pool: Array[Vector2i] = []
		for c2: Vector2i in cells:
			var q0: Placement = state.board.get(c2, null)
			if q0 != null and q0.health > 0:
				pool.append(c2)
		if pool.is_empty():
			break
		# 无放回抽 min(INSPIRE_TARGETS, 存活数) 个 —— 不足两只时就是「有多少打多少」。
		var picks: Array[Vector2i] = []
		for _k in mini(INSPIRE_TARGETS, pool.size()):
			var j: int = rng.randi_range(0, pool.size() - 1)
			picks.append(pool[j])
			pool.remove_at(j)
		picks.sort()   # 命中顺序与选人无关，只按格子排（日志 / 飘字稳定）
		for c3: Vector2i in picks:
			var q: Placement = state.board.get(c3, null)
			if q == null or q.health <= 0:
				continue
			_hit_unit(q, INSPIRE_DMG, "激发")
			hit_cells.append(c3)
			hits += 1
		_destroy_dead()
	_inspire_busy = false
	_log("激发：一张卡被改造 → 随机 %d 个敌人各受 %d 点伤害（叠加 ×%d，共 %d 次命中）" % [
			INSPIRE_TARGETS, INSPIRE_DMG, n, hits])
	action.emit("inspire", {"count": n, "dmg": INSPIRE_DMG, "hits": hits,
			"targets": INSPIRE_TARGETS, "cells": hit_cells})
	return n

func _random_proto_index() -> int:
	## 卡组里**随机**一张「素体」的下标；没有 → -1。
	## 失控要塞（9161）的「选卡组」口径 = 随机；这里只用独立随机源（`_auto_pick_index`），
	## 不动主 `rng` —— 蓄力叠第二次合体也走这里，若消耗主 rng 会推后整局随机序列。
	var opts := merge_deck_options()
	var i := _auto_pick_index(opts.size())
	return -1 if i < 0 else opts[i]


func _first_proto_index() -> int:
	## 卡组里第一张「素体」8025 的下标（-1 = 没有）。
	## 判据用 id 比对 PROTO_ID —— 与 R221「拆素体不触发回收者」同口径（全库仅 8025 是素体）。
	for i in state.deck.size():
		if state.deck[i].id == PROTO_ID:
			return i
	return -1


func eliminate_options() -> Array[int]:
	## R317 淘汰（9174）：卡组里**可作为目标**的下标 —— 盟友 / 工事。
	## ⚠️ 给下标不给 id：卡组里可能有被生产订单 / 自主升级改过数值的同 id 副本，
	##    按 id 找会变成「改错那一张」（与 `merge_deck_options` 同一条纪律）。
	var out: Array[int] = []
	for i in state.deck.size():
		var c: CardData = state.deck[i]
		if c == null:
			continue
		if c.kind == "盟友" or c.is_fort():
			out.append(i)
	return out


func eliminate_pick(deck_index: int) -> bool:
	## R317 淘汰（9174）面板「确认」的唯一结算口：把卡组第 deck_index 张**换成一张新素体**。
	## * 素体是**全新副本**（不是改造过的）：卡面写的是「变成素体」，改造不保留；
	## * 原位替换 → 之后抽到它时就是素体（1 费 1/3 盟友、回合结束不弃牌）；
	## * 抽 4 张**排在这一步之后**（R966）：变完再抽，抽到的那几张里可能就是刚变出来的素体。
	if not eliminate_pending:
		return false
	if deck_index < 0 or deck_index >= state.deck.size():
		return false
	var old_card: CardData = state.deck[deck_index]
	if old_card == null or not (old_card.kind == "盟友" or old_card.is_fort()):
		return false
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(PROTO_ID)
	if proto == null:
		eliminate_pending = false
		eliminate_last_drawn = _flush_deck_edit_draw("eliminate")
		return false
	var new_card := CardData.from_dict(proto.to_dict())
	state.deck[deck_index] = new_card
	eliminate_pending = false
	# R968：与能量物质同一条 —— 「变了」先发，补抽在后（事件顺序 = 观感顺序）。
	# 载荷里的 `drawn` 是**这次要抽的承诺张数**，真实张数看 `eliminate_last_drawn`
	# （界面读的是后者，别拿载荷里的数去对账）。
	action.emit("eliminate_pick", {"old": old_card, "card": new_card,
			"index": deck_index, "drawn": eliminate_draw_pending})
	eliminate_last_drawn = _flush_deck_edit_draw("eliminate")
	_log("淘汰：卡组里的 %s → 「素体」（1 费 1/3，回合结束不弃牌），抽 %d 张"
			% [old_card.card_name, eliminate_last_drawn])
	return true


func _flush_deck_edit_draw(kind: String) -> int:
	## R966：「改卡组 + 抽牌」的两张技能（淘汰 9174 / 能量物质 9299）把抽牌延后到
	## 选卡结算之后，这里把欠的那几张补上，返回真正进手牌的张数。
	## ⚠️ **取消也要调**（抽牌无条件，卡面写了两句），所以不能把它塞进 `*_pick` 里。
	## 只认 "eliminate" / "energymatter" 两种 —— 两张面板互斥，各记各的计数。
	var n := 0
	if kind == "eliminate":
		n = eliminate_draw_pending
		eliminate_draw_pending = 0
	elif kind == "energymatter":
		n = energy_matter_draw_pending
		energy_matter_draw_pending = 0
	return 0 if n <= 0 else _draw_many(n)


func eliminate_cancel() -> void:
	## 淘汰面板取消：只是放弃「变素体」，**抽牌照给**（抽牌是无条件的）。
	## R966：抽牌已经改到结算时才结算，所以取消这里必须补上，否则取消一次就白吞 4 张。
	if not eliminate_pending:
		return
	eliminate_pending = false
	eliminate_last_drawn = _flush_deck_edit_draw("eliminate")
	_log("淘汰：已取消变素体（照抽 %d 张）" % eliminate_last_drawn)
	action.emit("eliminate_cancel", {"side": SIDE_SELF, "drawn": eliminate_last_drawn})


func energy_matter_options() -> Array[int]:
	## R957h 能量物质（9299）：候选 = 卡组**全部卡**的下标（不限卡类 —— 卡面写「一张卡」）。
	## ⚠️ 给下标不给 id：卡组里可能有被生产订单 / 自主升级 / 库存整理改过数值的同 id 副本，
	##    按 id 找会变成「改错那一张」（与淘汰 / 合体同一条纪律）。
	if not energy_matter_pending:
		return []
	var out: Array[int] = []
	for i in state.deck.size():
		out.append(i)
	return out


func energy_matter_pick(deck_indexes: Array) -> int:
	## R957h 能量物质（9299）面板「确认」的唯一结算口：选中的卡组下标**各原位**变成一张新
	## 「聚能炮击」9145，返回真正变掉的张数（0 = 一张都没变）。
	## * 变成的是**全新副本**：卡面写「变成聚能炮击」，原卡身上的改造不保留；
	## * `random_born` 保持 false —— 这是**确定**变化，不触发谟涅摩叙涅 / 量产型代达罗斯；
	## * 抽 1 张**已经在施放时结算过**（见 `ENERGY_MATTER_ID` 的注释），这里不再抽；
	## * 越界 / 重复下标静默跳过：面板与引擎之间只认「卡组当前位置」，不做二次协商；
	## * 记账走 `_note_card_changed()`（失控要塞 9161 数变化张数），与库存整理 9184 同一口。
	if not energy_matter_pending:
		return 0
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(ENERGY_CANNON_ID) if repo != null else null
	if proto == null:
		energy_matter_pending = false
		energy_matter_last_drawn = _flush_deck_edit_draw("energymatter")
		return 0
	var picked: Array[int] = []
	for raw in deck_indexes:
		var di := int(raw)
		if di < 0 or di >= state.deck.size() or picked.has(di):
			continue
		picked.append(di)
	picked.sort()   # 升序 → 日志 / 事件顺序稳定，便于测试与回放对账
	# R967：上限（1）在**引擎侧**也截一刀 —— 面板只让选一张，但回放 / 测试 / 自动解算
	# 都可能直接递进一串下标，不能只靠 UI 守。
	if picked.size() > ENERGY_MATTER_PICK:
		picked = picked.slice(0, ENERGY_MATTER_PICK)
	var pairs: Array = []
	for di: int in picked:
		var old: CardData = state.deck[di]
		if old == null:
			continue
		var nc: CardData = CardData.from_dict(proto.to_dict())
		nc.traits = (nc.traits as Array).duplicate()
		state.deck[di] = nc
		pairs.append({"index": di, "old": old, "new": nc})
		_note_card_changed(SIDE_SELF)
	energy_matter_pending = false
	# R968：**先报「变了」，再补抽** —— 事件顺序就是玩家看到的顺序。
	# 旧版先 `_flush_deck_edit_draw()`（发 `card_gained` 飞入）再发 `deck_transform`，
	# 观感成了「牌先飞进手里、卡组才变」，与卡面「变成……然后抽一张」相反。
	# ⚠️ 补抽**必须照样执行**（含 pairs 为空的分支）：抽牌是无条件的。
	if not pairs.is_empty():
		var names: Array[String] = []
		for pr: Dictionary in pairs:
			names.append("%s → 聚能炮击" % (pr["old"] as CardData).card_name)
		_log("能量物质：卡组 %d 张变成聚能炮击（%s）" % [pairs.size(), "、".join(names)])
		action.emit("deck_transform", {"pairs": pairs, "side": SIDE_SELF,
				"label": "能量物质"})
	energy_matter_last_drawn = _flush_deck_edit_draw("energymatter")
	if pairs.is_empty():
		_log("能量物质：没有变出任何卡（选中的位置已失效）")
		return 0
	return pairs.size()


func energy_matter_cancel() -> void:
	## 面板取消：只是放弃变形，**抽牌照给**（R966：抽牌改到结算时，取消必须补上）。
	if not energy_matter_pending:
		return
	energy_matter_pending = false
	energy_matter_last_drawn = _flush_deck_edit_draw("energymatter")
	_log("能量物质：已取消变形（照抽 %d 张）" % energy_matter_last_drawn)
	action.emit("energy_matter_cancel", {"side": SIDE_SELF, "drawn": energy_matter_last_drawn})


func merge_deck_options() -> Array[int]:
	## 合体面板的候选：卡组里**所有**「素体」（8025）的下标。
	## ⚠️ 给的是**下标**不是 id —— 卡组里的素体可能是被生产订单 8048 / 自主升级改造过的副本
	##    （同 id、不同数值），按 id 找第一张会吃错那一只。
	var out: Array[int] = []
	for i in state.deck.size():
		if state.deck[i].id == PROTO_ID:
			out.append(i)
	out.reverse()   # 与专注面板同口径：反转让第 1 张更接近「牌组开头」
	return out


func _clear_merge_pick() -> String:
	## 清掉合体的全部挂起状态，返回「已经消失掉的那张素体名」（没有则空串）。
	## 目标在面板期间被破坏 / 抬走时，那张素体已经没了 —— 提示里要如实说清楚，
	## 不能假装「什么都没发生」（与本文件一贯的「已移除的不回收」口径一致）。
	var lost := merge_body_name
	merge_pending = false
	merge_hand_index = -1
	merge_cell = Vector2i(-1, -1)
	merge_body_atk = -1
	merge_body_hp = -1
	merge_body_name = ""
	return lost


func cast_merge(hand_index: int, target, free_cast := false) -> String:
	## 「合体」（9167，R298，机械之心 1 费史诗技能）的**两段施放入口**。
	## 第一段（本函数）：场上指定一张己方盟友或工事 → 挂起 `merge_pending`，
	## 由 battle_scene 弹出「从卡组选一张素体」面板（UI kind = "merge"）。
	## 第二段（`merge_pick`）：选中素体 → 它**消失**（进消耗区）→ 由界面接着调 `use_spell()`
	## 真正把合体打出去，结算口是 `_merge_spell()`。
	## ⚠️ **付费点故意在第二段之后**：面板打开期间合体仍在手牌、费用未扣 → 取消就等于
	##    没打出过（与回收 / 填充「取消不扣费」同口径）。否则玩家先在场上点了目标、
	##    又在面板里放弃，会白丢 1 费 + 一张史诗牌。
	if hand_index < 0 or hand_index >= state.hand.size():
		return "（合体：手牌序号无效）"
	var card: CardData = state.hand[hand_index]
	if card == null or card.id != MERGE_ID:
		return "（这不是合体）"
	var p := _target_placement(SIDE_SELF, target)
	if p == null or p.owner != SIDE_SELF:
		return "合体：只能指定自己的盟友或工事"
	if p.card.kind != "盟友" and not p.card.is_fort():
		return "合体：%s 不能被改造" % p.card.card_name
	if merge_pending:
		return "（合体：已经在选素体了）"
	if _first_proto_index() < 0:
		return "合体：卡组里没有「素体」"
	# 失控要塞 9161 这类「凭空释放」没有玩家交互 → 直接按卡组顺序取第一张素体结算。
	if free_cast:
		return _merge_spell(target, SIDE_SELF)
	merge_pending = true
	merge_hand_index = hand_index
	merge_cell = _cell_of(p)
	_log("合体：目标 %s 已指定 → 从卡组挑一张「素体」" % p.card.card_name)
	action.emit("merge_pending", {"cell": merge_cell, "card": p.card,
			"count": merge_deck_options().size()})
	return "选择卡组里的「素体」"


func merge_pick(deck_index: int) -> bool:
	## 合体面板「确认」的唯一结算口：让选中的素体**本场消失**，并把它的数值记在
	## `merge_body_*` 上 —— 真正的改造由随后那次 `use_spell()` → `_merge_spell()` 落地。
	## ⚠️ 这里**不扣费、不弃牌**：那两件事归 `use_spell()` 统一收尾（付费 / 蓄力次数 /
	##    风元素 / 出牌计数 / 次元判定，一个都不漏）。
	if not merge_pending:
		return false
	if deck_index < 0 or deck_index >= state.deck.size():
		return false
	var body: CardData = state.deck[deck_index]
	if body == null or body.id != PROTO_ID:
		_log("合体：选中的不是「素体」，已忽略")
		return false
	state.deck.remove_at(deck_index)
	state.void_count += 1
	state.void_cards.append(body)   # R140 消耗区：本次对战中消失
	merge_body_atk = maxi(0, body.power)
	merge_body_hp = maxi(0, body.health)
	merge_body_name = body.card_name
	merge_pending = false
	_log("合体：%s 从卡组消失（本次对战移除，%d 攻 / %d 血）" % [
			body.card_name, merge_body_atk, merge_body_hp])
	action.emit("merge_void", {"card": body, "atk": merge_body_atk, "hp": merge_body_hp})
	return true


func merge_cancel() -> void:
	## 合体面板取消：清挂起状态。此时**什么都没发生** —— 素体没消失、费用没扣、卡还在手牌。
	if not merge_pending:
		return
	_log("合体：已取消选择（合体仍在手牌，未扣费）")
	_clear_merge_pick()


func _merge_spell(target, side: String) -> String:
	## 「合体」的**统一结算口**（`_run_spell_effect` 的 MERGE_ID 分支）：
	## 让一张素体消失 → 场上的目标获得改造（力 +素体的力量、血 +素体的生命）。
	## * 素体来源：优先取 `merge_pick()` 预存的数值（玩家在面板里挑的那一张）；
	##   没有预存（失控要塞 9161 凭空释放 / 蓄力叠了第二次）→ 按卡组顺序取第一张。
	## * 改造走 `_field_upgrade_grant()`（场上改造唯一口）→ 层数 +1、受体自己的改造奖励
	##   （战斗骨骼 +2+2 / 素体 +1 血）照算，模仿者传导 / 侦察塔 / 堡垒全部联动。
	var p := _target_placement(side, target)
	if p == null or p.owner != side or (p.card.kind != "盟友" and not p.card.is_fort()):
		var lost := _clear_merge_pick()
		if lost != "":
			_log("合体：目标已不在场 → 只失去了「%s」" % lost)
			return "合体：目标不合法，「%s」已消失" % lost
		return "（合体：需要指定一个己方盟友或工事）"
	var atk := merge_body_atk
	var hp := merge_body_hp
	var src_name := merge_body_name
	if atk < 0 or hp < 0:
		var di := _random_proto_index()
		if di < 0:
			_clear_merge_pick()
			_log("合体：卡组里没有「素体」，效果落空")
			return "合体：卡组里没有素体"
		var body: CardData = state.deck[di]
		state.deck.remove_at(di)
		state.void_count += 1
		state.void_cards.append(body)
		atk = maxi(0, body.power)
		hp = maxi(0, body.health)
		src_name = body.card_name
	var nm: String = p.card.card_name
	_clear_merge_pick()
	_log("合体：%s 消失 → %s 获得改造（力量 +%d、生命 +%d）" % [src_name, nm, atk, hp])
	_field_upgrade_grant(p, atk, hp, "合体")
	_inspire_tick()   # R300 激发：合体 = 一次改造动作
	action.emit("merge", {"cell": _cell_of(p), "card": p.card, "atk": atk, "hp": hp,
			"side": side})
	return "%s 获得改造（+%d 攻 / +%d 血）" % [nm, atk, hp]

func _hecaton_armor_tick(side: String) -> void :
	## R778：量产型赫卡同克瑞斯（9133）—— `side` 这一方**回合开始时**，每只 9133 给
	## 「随机一个**其他**友方单位」+10 护甲。
	## * 原效果「铸造倒计时 → 原地立起钢铁要塞」已废弃（卡面 effect_text 同步换掉，
	##   traits 里的「铸造」也删了，所以 `Placement.fuse_left` 不再挂表）；
	## * 目标随机（引擎 rng → 同种子同结果，回放可复现）；没有其他友方单位 → 跳过；
	## * 护甲写 `Placement.armor`，受击时由 `_unit_damage_taken()` 优先吸收（共用唯一口）；
	## * 候选格子**先排序再摇**：同一方多只 9133 时 rng 消耗顺序必须稳定（回放）。
	var casters: Array[Vector2i] = []
	for cell: Vector2i in state.board.keys():
		var p: Placement = state.unit_at(cell)
		if p != null and p.owner == side and p.card != null and p.card.id == HECATE_ID:
			casters.append(cell)
	if casters.is_empty():
		return
	casters.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.x < b.x if a.x != b.x else a.y < b.y)
	for cell: Vector2i in casters:
		var p: Placement = state.unit_at(cell)
		if p == null:
			continue
		var picks: Array[Vector2i] = []
		for c2: Vector2i in state.board.keys():
			var q: Placement = state.unit_at(c2)
			if q != null and q.owner == side and c2 != cell:
				picks.append(c2)
		if picks.is_empty():
			_log("铸甲：场上没有其他友方单位，%s 无处加护甲" % p.card.card_name)
			continue
		picks.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return a.x < b.x if a.x != b.x else a.y < b.y)
		var tc: Vector2i = picks[rng.randi() % picks.size()]
		var t: Placement = state.unit_at(tc)
		if t == null:
			continue
		t.armor += HECATE_ARMOR_GAIN
		_log("铸甲：%s → %s 获得 %d 护甲（现 %d）" % [
			p.card.card_name, t.card.card_name, HECATE_ARMOR_GAIN, t.armor])
		action.emit("armor_gain", {"cell": tc, "card": t.card, "side": side,
				"armor": t.armor, "gained": HECATE_ARMOR_GAIN})


func _scavenger_tick(side: String) -> void :
	## 拾荒者（9151，R228）：**己方回合开始时**，每个拾荒者各挑一个「拾荒者以外」的
	## 己方单位，给它一次改造（+3 攻 / +5 血）。
	## * 目标随机（引擎 rng → 同种子同结果，回放可复现）；候选为空（场上只剩拾荒者）→ 跳过；
	## * 改造走 `_field_upgrade_grant()`（场上改造唯一口）→ 被改的是废弃机器人时会
	##   连带触发它「每次被改造 → 对所有敌方单位 1 伤」。
	## ⚠️ 两只拾荒者各自独立结算（各改一个），同一回合可能改到同一个目标 —— 允许叠加。
	var scavengers: Array[Placement] = []
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p != null and p.owner == side and p.card.traits.has(SCAVENGER_TRAIT):
			scavengers.append(p)
	if scavengers.is_empty():
		return
	for sc: Placement in scavengers:
		var picks: Array[Placement] = []
		for cell2: Vector2i in state.board:
			var q: Placement = state.board[cell2]
			if q != null and q.owner == side and not q.card.traits.has(SCAVENGER_TRAIT):
				picks.append(q)
		if picks.is_empty():
			_log("拾荒者：场上没有「拾荒者」以外的友方单位可改造")
			continue
		var tgt: Placement = picks[rng.randi() % picks.size()]
		_log("拾荒者（%s）：回合开始 → 改造 %s" % [sc.card.card_name, tgt.card.card_name])
		_field_upgrade_grant(tgt, SCAVENGER_ATK, SCAVENGER_HP, "拾荒者")
	_inspire_tick()   # R300 激发：拾荒者改造一次（每只各自算一次）


func _breach_tick(side: String) -> void :
	## 破绽（R231）：`side` 这一方每只带「破绽」trait 的单位，往**对方卡组**塞一张
	## 诅咒「破绽」（9154，2 费，打出无效果）。
	## * 敌方 → 真的插进玩家牌库（`state.deck`），位置随机（引擎 rng，回放一致）；
	## * 我方 → 敌方牌库只是抽象计数（`opp_deck_count`），只 +1（与「镜像」同口径）。
	## ⚠️ 快照格子后排序再结算：同一回合多只单位时，rng 消耗顺序必须稳定（回放）。
	## ⚠️ 诅咒卡一律 `CardData.from_dict()` 复制：卡库实例是共享的，直接塞库实例会让
	##    「这张诅咒被改造 / 被附魔」之类的场上改动泄漏到图鉴里。
	var casters: Array[Placement] = []
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p != null and p.owner == side and p.card.traits.has(BREACH_TRAIT):
			cells.append(cell)
	if cells.is_empty():
		return
	cells.sort()
	for c: Vector2i in cells:
		var p2: Placement = state.unit_at(c)
		if p2 == null:
			continue
		casters.append(p2)
	var base: CardData = CardRepo.load_json().get_card(BREACH_CURSE_ID)
	if base == null:
		_log("破绽：找不到诅咒卡定义（%d）" % BREACH_CURSE_ID)
		return
	for p3: Placement in casters:
		var curse := CardData.from_dict(base.to_dict())
		if side == SIDE_OPPONENT:
			_deck_add_random(curse)
			_log("破绽：%s 回合开始 → 一张诅咒「破绽」（2 费）塞进你的卡组（牌库 %d 张）"
					% [p3.card.card_name, state.deck.size()])
			action.emit("curse_added", {"card": curse, "from": p3.card,
					"cell": _cell_of(p3), "deck": state.deck.size()})
		else:
			state.opp_deck_count += 1
			_log("破绽（我方）：%s 回合开始 → 对方卡组 +1 张「破绽」" % p3.card.card_name)
			action.emit("curse_added", {"card": curse, "from": p3.card,
					"cell": _cell_of(p3), "deck": -1})


func _loader_tick(side: String) -> void :
	## 「负载增量员」9262（二层普通困难「计量工坊」前排）：
	##   **回合开始时**，把一张「攻击」8002 和一张「木栅栏」8001 加入**对方抽牌库**。
	##
	## 与破绽 9154（`_breach_tick`）同一条口径，只是塞的是真卡、不是诅咒：
	##   * 敌方持有 → 真的插进玩家牌库（`state.deck`），位置随机（引擎 rng → 回放一致）；
	##   * 我方持有 → 敌方牌库只是抽象计数（`opp_deck_count`），各 +1。
	## ⚠️ 卡必须走 `_new_own_card()`：牌库里的共享实例一旦被后来的减费 / 改造碰到，
	##   改动会泄漏回卡库（R737 的老坑）。
	## ⚠️ 快照格子后排序再结算：同一回合多只单位时 rng 消耗顺序必须稳定。
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p == null or p.owner != side or p.health <= 0 or p.card == null:
			continue
		if not p.card.traits.has(LOADER_TRAIT):
			continue
		cells.append(cell)
	if cells.is_empty():
		return
	cells.sort()
	var repo := CardRepo.load_json()
	if repo == null:
		return
	for c: Vector2i in cells:
		var caster: Placement = state.unit_at(c)
		if caster == null:
			continue
		for cid in [LOADER_GIFT_ATTACK, LOADER_GIFT_FENCE]:
			var base: CardData = repo.get_card(int(cid))
			if base == null:
				_log("%s：卡库缺少赠卡定义（%d）" % [LOADER_NAME, int(cid)])
				continue
			var gift := _new_own_card(base)
			if side == SIDE_OPPONENT:
				_deck_add_random(gift)
				_log("%s：回合开始 → 一张「%s」塞进你的抽牌库（牌库 %d 张）" % [
						caster.card.card_name, gift.card_name, state.deck.size()])
				action.emit("deck_gift", {"card": gift, "from": caster.card,
						"cell": c, "deck": state.deck.size(), "side": side})
			else:
				state.opp_deck_count += 1
				_log("%s（我方）：回合开始 → 对方抽牌库 +1 张「%s」" % [
						caster.card.card_name, gift.card_name])
				action.emit("deck_gift", {"card": gift, "from": caster.card,
						"cell": c, "deck": -1, "side": side})


func _field_upgrade_grant(p: Placement, atk: int, hp: int, source: String,
		affix: String = "") -> void :
	## **场上单位获得改造的唯一口**（R228）。
	## R272（用户口径）：**任意方式**的改造都要吃卡面改造奖励（战斗骨骼 +2 力 +2 血 /
	## 素体 +1 血）。R228 当初刻意「不带 `upgrade_*_bonus`」，结果「共享护盾」「拾荒者」
	## 给骨骼改造只涨层数、不涨数值 —— 与卡面「被改造时」自相矛盾，用户报了这个缺陷。
	## 现在统一过 `_upgrade_atk_gain` / `_upgrade_hp_gain` 唯一口。
	## 加攻进 `upgrade_atk`（进 effective_power）、加血同时抬场上卡副本与 `p.health`，
	## 离场由 `_card_leaving_field` 统一减回去。
	## ⚠️ 卡换成独立副本再改（卡库实例是共享的，直接改会跨局泄漏）。
	## ⚠️ 末尾必须调 `_on_unit_upgraded(p)`（所有改造入口的统一后置口）。
	if p == null or p.card == null:
		return
	p.card = _renew_field_card(p)
	p.card.traits = (p.card.traits as Array).duplicate()
	# R269：可选附带一个**字段**（共享护盾 8069）。必须在 `_on_unit_upgraded()` **之前**挂上 ——
	# 否则「每次被改造」那条链（侦察塔 / 堡垒 / 无限装甲 / 模仿者 / 废弃机器人）读到的
	# 还是没字段的卡，等于这次改造对它们「不算数」。
	if affix != "":
		p.card.add_affix(affix)
	var atk_all: int = _upgrade_atk_gain(p.card, atk)
	var hp_all: int = _upgrade_hp_gain(p.card, hp)
	p.upgrade_atk += atk_all
	p.upgrade_hp += hp_all
	_add_upgrade_stack(p)          # R274：层数唯一口（堡垒按层数补血）
	p.card.health += hp_all
	p.health += hp_all
	if atk_all == 0 and hp_all == 0 and affix != "":
		# 纯挂字段的改造（共享护盾）：不印「力量 +0、生命 +0」这种废话。
		_log("%s：改造 %s → 挂上字段「%s」（第 %d 层）" % [
				source, p.card.card_name, affix, p.upgrade_stacks])
	else:
		_log("%s：改造 %s → 力量 +%d、生命 +%d（%d 攻 / %d 血，第 %d 层）" % [
				source, p.card.card_name, atk_all, hp_all, p.effective_power(), p.health,
				p.upgrade_stacks])
	action.emit("upgrade", {"cell": _cell_of(p), "card": p.card, "placement": p,
			"atk": atk_all, "hp": hp_all, "affix": affix})
	_on_unit_upgraded(p)
	_refresh_mnemosyne()   # R271：被改造的可能正是谟涅摩叙涅（X = 层数要立刻生效）


func _waste_bot_ping(p: Placement) -> void :
	## 废弃机器人（9152，R228）：**每次被改造** → 对它这一方的**所有敌方单位**
	## （= 玩家单位）各造成 WASTE_BOT_DMG 点伤害。
	## 伤害走 `_hit_unit`（与技能同口径：护盾 / 减伤 / 石肤照常生效），
	## 致死统一交给 `_destroy_dead()`（死亡 / 击杀记功与别处一致）。
	## ⚠️ 快照先取格子（`_hit_unit` 不删格，但 `_destroy_dead` 会 → 边遍历边删不安全）。
	var foe_side: String = SIDE_SELF if p.owner == SIDE_OPPONENT else SIDE_OPPONENT
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var u: Placement = state.board[cell]
		if u != null and u.owner == foe_side:
			cells.append(cell)
	if cells.is_empty():
		_log("废弃机器人：被改造，但场上没有敌方单位可打")
		return
	cells.sort()
	var hits: int = 0
	for c: Vector2i in cells:
		var u2: Placement = state.board.get(c, null)
		if u2 == null or u2.health <= 0:
			continue
		var dmg: int = _hit_unit(u2, WASTE_BOT_DMG, "废弃机器人")
		hits += 1
		action.emit("waste_ping", {"cell": c, "amount": dmg,
				"name": u2.card.card_name, "side": foe_side})
	_log("废弃机器人：被改造 → 对所有敌方单位造成 %d 点伤害（%d 个目标）" % [
			WASTE_BOT_DMG, hits])
	_destroy_dead()


func _upgrade_unit(target, side:= SIDE_SELF) -> String :
	## 「升级」（8027，R82，机械之心）：改造一个**己方盟友或工事** →
	## +UPGRADE_ATK 攻 / +UPGRADE_HP 血，**再加这张卡自己的「改造奖励」**
	## （`CardData.upgrade_atk_bonus` / `upgrade_hp_bonus`：素体 +1 血、战斗骨骼 +2 力 +2 血）。
	##
	## 加成**记在 Placement 上、绝不烤进 CardData**（与栅栏修复术 R67 同一条纪律）：
	## 加攻进 `upgrade_atk`（直接进 effective_power，**不复用 atk_buff** ——
	## 那个被 GROW_CAP=4 封顶且语义是「成长光环」，改造必须能无限叠）；
	## 加血进 `upgrade_hp` 并同时抬 `p.card.health` 的**场上副本**与 `p.health`，
	## 离场时由 `_card_leaving_field` 统一减回去。
	##
	## R84：改造奖励读**卡面字段**而不是按卡名 / trait 硬编码 —— 加新卡填字段就行，引擎不用动。
	var p:= _target_placement(side, target)
	if p == null:
		return "（没有目标）"
	if p.owner != side:
		return "只能改造自己的单位"
	if p.card.kind != "盟友" and not p.card.is_fort():
		return "%s 不能被改造" % p.card.card_name
	# 场上那张卡换成**独立副本**再改数值：卡库里的卡是**共享实例**，
	# 直接改 `p.card.health` 会连卡库那份一起改（下一场、甚至本场后续再抽到就已是加血版）。
	# 无条件复制最省心 —— 哪怕它本来就是独立副本，多一次 from_dict 也不影响正确性。
	p.card = _renew_field_card(p)
	p.card.traits = (p.card.traits as Array).duplicate()
	# R120：改造奖励走**唯一口**（素体 +1 血 / 战斗骨骼 +2 力 +2 血 / 侦察塔不加攻）。
	var atk_gain: int = _upgrade_atk_gain(p.card, UPGRADE_ATK)
	var hp_gain: int = _upgrade_hp_gain(p.card, UPGRADE_HP)
	p.upgrade_atk += atk_gain
	p.upgrade_hp += hp_gain
	# 改造**层数**（R86）：被改造一次 +1 层。侦察塔（trait「改造层数」）靠它
	# 每层 +1 攻击伤害（见 Placement.effective_power）。离场不还原到卡上 ——
	# 它只记在 Placement 上，跟 upgrade_atk 一样是「只在场上有效」。
	# R274：「堡垒」的每层 +3 血不再在这里手写 —— 由层数唯一口按**当前层数**重算，
	# 手牌里攒的层数上场也能一次结清（差量记在 `stack_hp_applied`）。
	var stack_hp0: int = p.stack_hp_applied
	_add_upgrade_stack(p)
	var stack_hp_gain: int = p.stack_hp_applied - stack_hp0
	p.card.health += hp_gain
	p.health += hp_gain
	_log("升级：%s 被改造 → 力量 +%d、生命 +%d（%d 攻 / %d 血，第 %d 层）" % [
			p.card.card_name, atk_gain, hp_gain + stack_hp_gain,
			p.effective_power(), p.health, p.upgrade_stacks])
	action.emit("upgrade", {"cell": target, "card": p.card, "placement": p,
			"atk": atk_gain, "hp": hp_gain})
	# 「模仿者」8043（R92）：与它接通的我方模仿者获得**相同改造**。
	# 传的是 `atk_gain` / `hp_gain` —— 含受体自己的改造奖励（upgrade_*_bonus），
	# 但**不含**「堡垒」trait 的额外 +STACK_HP_PER：那是**受体自身**的特性，不该被模仿出去。
	_mimic_relay(p, atk_gain, hp_gain)
	# R391：无限装甲供能已收口到 `_on_unit_upgraded()`（统一后置口）——
	# 这里不再单独调，否则「升级」会触发一次、统一口再触发一次。
	_on_unit_upgraded(p)
	_refresh_mnemosyne()   # R271：谟涅摩叙涅被「升级」改造 → 敌方立刻多降一层
	_inspire_tick()   # R300 激发：升级 = 一次改造动作（一次动作只触发一次）
	return "%s 改造完成（+%d 攻 / +%d 血）" % [p.card.card_name, atk_gain, hp_gain]


func _feed_upgrade_card(p: Placement) -> void :
	## 「无限装甲」（8038，R89，trait「改造供能」）的**唯一入口**。
	##
	## 卡面：「每回合一次：这张卡被「改造」时，随机一张**效果含「改造」的技能卡**加入你的手牌，
	## 那张牌在手牌里**费用为 0**（离开手牌后恢复原价）。」
	##
	## 三个口径（用户当时已睡，按最合理方案定的 —— 见常量区的注释）：
	##  ① **固定给「升级」8027**（R276 用户口径，原先是从奖励池随机摇一张「效果含改造」
	##     的技能牌）。「升级」是初始卡 rarity=3、不入奖励池，所以按 id 直接取。
	##  ② **免费重置靠判据而非清标记**：写 `state.hand_free[card] = true`，
	##     由 `cost_of` 验「此刻是否还在手牌里」决定要不要给 0 费。离手口分散在
	##     play / use_spell / discard_hand / 乌鸦回手 … 共 10 处，逐个挂钩必漏一处。
	##  ③ **每回合一次**记 `p.upgrade_feed_turn`（比对 `turn_total`）——
	##     记在这个单位实例上，换一张装甲上场就有一份额度。
	##
	## 触发源 = `_on_unit_upgraded()`（**所有**改造入口的统一后置口，R391 收口）。
	##   * 技能改造：升级 8027 / 自我修复 8035 / 加厚装甲 8044 / 超越极限 8053 /
	##     共享护盾 8069 / 拾荒者 / 合体 / 辅助刃 / 隐藏能源；
	##   * 场外推动的改造：改装者 / 改造工厂 8037（每回合一次，被 `upgrade_feed_turn` 封顶）/
	##     模仿者 8043 的传导。
	## ⚠️ 「每回合一次」是这一层唯一的闸：没有它，改造工厂会让装甲每回合白吐一张「升级」。
	## ⚠️ R391 之前这里的口径是「只有 `_upgrade_unit` 算」，于是自我修复 / 共享护盾 /
	##    改造工厂改造它时都不供能（用户报「只有升级这一张卡触发」）。改口径时
	##    一并把 `_on_unit_upgraded()` 里所有改造入口都接上，别再逐个入口补。
	if p == null or p.card == null or not p.card.traits.has(INF_ARMOR_TRAIT):
		return
	# R210：**只有「场上的这张卡」被改造才生效**（用户口径）。
	# 桌外（手牌 / 牌库 / 弃牌区）的改造只把数值烤进那张卡：系统升级 8039 / 集体改造 8031 /
	# 批量传输 8040 / 回收 8064 / 返修 9127 / 生产订单 8048 / 自主升级 8045 / 代达罗斯 8060
	# （三区），**一律不供能**。以前这里只判「这个 Placement 带不带 trait」= 等于「谁被当成
	# 改造目标就供能」，一旦以后哪条桌外路径把升级传进来（例如手牌副本也能拿到 Placement），
	# 供能就会凭空触发。把「此刻在场上」写成显式守卫，规则才不依赖调用方的自觉。
	if p.owner != SIDE_SELF:
		return
	if state.unit_at(_cell_of(p)) != p:
		return
	if p.upgrade_feed_turn == turn_total:
		return    # 本回合已供过能
	# R276（用户口径）：**固定给「升级」8027**，不再从奖励池里随机摇一张改造牌。
	# 「升级」是初始卡（rarity 3，不入奖励池），所以必须直接用 id 取。
	var src: CardData = CardRepo.load_json().get_card(UPGRADE_ID)
	if src == null:
		_log("无限装甲：卡库里找不到「升级」8027，本回合供能落空")
		action.emit("inf_armor", {"card": null, "ok": false, "placement": p})
		return
	# ⚠️ **必须 from_dict 复制成独立实例**（卡库是共享实例）：直接 append 卡库那张
	# 会让 `hand_free` 的按实例标记串到别处，且以后改它会污染卡库。
	var got := _new_own_card(src)
	got.traits = (got.traits as Array).duplicate()
	# R299：手牌满 → 这张「升级」直接进弃牌区（以前是「供能落空」，等于白产出一张）。
	# ⚠️ 仍然算「本回合已供过能」：产出的动作发生了，只是去处不同 —— 否则手牌一空出来，
	#    同一回合再被改造一次就又能白拿一张。
	if not _grant_to_hand(got, "无限装甲"):
		p.upgrade_feed_turn = turn_total
		action.emit("inf_armor", {"card": got, "ok": false, "placement": p})
		return
	state.hand_free[got] = true
	p.upgrade_feed_turn = turn_total
	_log("无限装甲：供能 —— 「%s」加入手牌，在手牌里费用为 %d"
		% [got.card_name, INF_ARMOR_FEED_COST])
	action.emit("inf_armor", {"card": got, "ok": true, "placement": p})


func _reorganize(target, side:= SIDE_SELF) -> String :
	## 「重组」（8051，R99，机械之心）：指定一个己方盟友或工事，回复至满生命。
	## 「满生命」= 当前场上最大生命 `card.health` —— 改造加的血已经烤进 `card.health`
	## （见 `_upgrade_unit`），`upgrade_hp` 只是离场还原用的记账字段，不能再叠加算一次。
	var p:= _target_placement(side, target)
	if p == null:
		return "（没有目标）"
	if p.owner != side:
		return "只能回复自己的单位"
	if p.card.kind != "盟友" and not p.card.is_fort():
		return "%s 不能被回复" % p.card.card_name
	var max_hp: int = p.card.health
	var before:= p.health
	p.health = max_hp
	_log("重组：%s 回复至满生命（%d → %d）" % [p.card.card_name, before, p.health])
	action.emit("reorganize", {"cell": target, "card": p.card, "placement": p})
	return "%s 回复至满生命" % p.card.card_name


func _transcend(target, side:= SIDE_SELF) -> String :
	## 「超越极限」（8053，R99，机械之心）：指定一个己方盟友或工事，挂上「超负荷」
	## 字段并算一层改造 —— 与「升级」8027 同口径，让体系把它当一次改造来反应。
	var p:= _target_placement(side, target)
	if p == null:
		return "（没有目标）"
	if p.owner != side:
		return "只能强化自己的单位"
	if p.card.kind != "盟友" and not p.card.is_fort():
		return "%s 不能被强化" % p.card.card_name
	if p.card.has_affix(AFFIX_OVERLOAD):
		return "%s 已拥有超负荷" % p.card.card_name
	# 换成独立副本再改（卡库共享实例纪律，与 _upgrade_unit 同）：否则直接改
	# `p.card.affixes` 会连卡库那份一起加字段，下一场/本场再抽到就已是超负荷版。
	p.card = _renew_field_card(p)
	p.card.traits = (p.card.traits as Array).duplicate()
	p.card.add_affix(AFFIX_OVERLOAD)
	_add_upgrade_stack(p)   # 算一层改造 → 侦察塔光环 / 堡垒按层数反应
	# R120：改造奖励走**唯一口**。超越极限自己不给攻/血，但**卡面自己**的改造奖励照给
	# （素体 +1 血）—— 以前这里写死 0/0，素体被它改造白挨。
	var atk_gain: int = _upgrade_atk_gain(p.card, 0)
	var hp_gain: int = _upgrade_hp_gain(p.card, 0)
	p.upgrade_atk += atk_gain
	p.upgrade_hp += hp_gain
	p.card.health += hp_gain
	p.health += hp_gain
	_log("超越极限：%s 获得改造·超负荷（第 %d 层改造，+%d 攻 / +%d 血）" % [
			p.card.card_name, p.upgrade_stacks, atk_gain, hp_gain])
	action.emit("transcend", {"cell": target, "card": p.card, "placement": p,
			"atk": atk_gain, "hp": hp_gain})
	# 「模仿者」8043（R92）：接通的我方模仿者获得相同改造（超负荷）。
	# affix 非空 → `_mimic_relay` 的 guard 放行（哪怕攻/血增益都是 0）。
	_mimic_relay(p, atk_gain, hp_gain, AFFIX_OVERLOAD)
	# R391：无限装甲供能走 `_on_unit_upgraded()` 统一口（这里不再单独调）。
	_on_unit_upgraded(p)
	_inspire_tick()   # R300 激发：超越极限 = 一次改造动作
	return "%s 获得超负荷" % p.card.card_name


func _reboot(target, side:= SIDE_SELF) -> String :
	## 「重启」（8054，R100，机械之心）：指定一个己方盟友或工事，返回手卡且费用变 0
	## （费用由 state.hand_free 标记，cost_of 用 hand.has(card) 判据在离手时自动恢复原价）。
	var p:= _target_placement(side, target)
	if p == null:
		return "（没有目标）"
	if p.owner != side:
		return "只能重启自己的单位"
	if p.card.kind != "盟友" and not p.card.is_fort():
		return "%s 不能被重启" % p.card.card_name
	# 离场还原（栅栏修复术/加厚装甲等场上加固不带走），拿回手卡的是原本那张卡。
	var back := _own_card(_card_leaving_field(p))
	# 切断与卡库共享引用（_card_leaving_field 在「无场上加成」时直接交还原实例）。
	back.traits = (back.traits as Array).duplicate()
	state.board.erase(target)
	if state.hand_full():
		_log("重启：%s 返回手卡被手牌上限挡下 → 进弃牌区" % p.card.card_name)
		state.discard.append(back)
		action.emit("reboot", {"cell": target, "card": p.card, "placement": p})
		return "%s 返回手卡被上限挡下，进弃牌区" % p.card.card_name
	state.hand.append(back)
	# ⚠️ 按实例标记「在手里期间免费」：cost_of 验 hand.has(back) → 打出/弃掉后自动原价。
	# 不烤 trait、不另开离手口清标记（与 R89 供能牌同口径）。
	state.hand_free[back] = true
	_log("重启：%s 返回手卡（0 费，离手重置）" % p.card.card_name)
	action.emit("reboot", {"cell": target, "card": p.card, "placement": p})
	return "%s 返回手卡（0 费）" % p.card.card_name


func _batch_upgrade(_side: String) -> String :
	## 「集体改造」（8031，R86 → R394 改名 / 加强）：**手牌 + 卡组（抽牌堆）**里
	## **所有盟友和工事**生命 +3。
	##
	## 口径（已与用户确认）：**整场战斗内一直有效** —— 回合结束弃回牌库、再抽到仍然带着加成。
	## 这自动成立，因为下一场战斗 `RunState.build_deck()` 会重新从**卡库**取实例。
	##
	## ⚠️ **必须 `from_dict` 复制成新实例再替换**：`build_deck` 用 `repo.get_card(id)`，
	## 那是**卡库共享实例**。直接 `state.hand[i].health += 1` 会把**卡库**那张一起改 ——
	## 于是本局之后、甚至下一局新 run 抽到那张卡都天生 +1 血（跨 run 泄漏）。
	##
	## **R209 记层**：每改一张就 `upgrade_stacks += 1`（随身带着）—— 旧版记「手牌里的卡
	## 还没上场、记层没意义」，结果这些卡上场后 `Placement.upgrade_stacks` 从 0 开始，
	## 侦察塔的光环（每层 +1 易伤）与卡面「改造 ×N」全看不到改造（用户实测报的缺陷）。
	## 层数**随卡走**（`CardData.upgrade_stacks`），上场由 `FieldState.place()` 接上。
	var touched := 0
	var names: Array[String] = []
	# ① 手牌
	for i in state.hand.size():
		var c: CardData = state.hand[i]
		if c.kind != "盟友" and not c.is_fort():
			continue
		var up := _batch_adapt(c)
		_migrate_card_state(c, up)
		state.hand[i] = up
		touched += 1
		names.append("%s %d血" % [c.card_name, up.health])
	# ② 卡组（抽牌堆）—— R394 新增：用户口径「手牌和卡组所有盟友和工事卡全部生命 +3」。
	# 与手牌同一条改造口径（`_batch_adapt`），顺序不变，只换元素。
	for i in state.deck.size():
		var d: CardData = state.deck[i]
		if d.kind != "盟友" and not d.is_fort():
			continue
		var dup := _batch_adapt(d)
		state.deck[i] = dup
		touched += 1
		names.append("%s %d血" % [d.card_name, dup.health])
	if touched == 0:
		_log("集体改造：手牌和卡组里没有盟友或工事，效果落空")
		action.emit("batch_upgrade", {"count": 0, "cards": []})
		return "手牌和卡组里没有盟友或工事"
	# ⚠️ 必须显式声明成无类型 Array：slice() 返回的是 Array，不是 Array[String]，
	#    用 := 推断时编译器只按第一支的类型走，运行到第二支就会报 SCRIPT ERROR。
	var shown: Array = names if names.size() <= 6 else names.slice(0, 6) + ["等 %d 张" % names.size()]
	_log("集体改造：手牌 + 卡组 %d 张盟友/工事各 +%d 生命（%s）"
			% [touched, BATCH_UPGRADE_HP, "、".join(shown)])
	action.emit("batch_upgrade", {"count": touched, "cards": names})
	_inspire_tick()   # R300 激发：集体改造一次改满手 → 只算一次
	return "%d 张各 +%d 生命" % [touched, BATCH_UPGRADE_HP]


func _batch_adapt(c: CardData) -> CardData:
	## R394：「集体改造」对**单张卡**的改造口径（手牌与卡组共用，别各写一份）。
	## ⚠️ 必须 `from_dict` 复制成新实例：`build_deck` 给的是**卡库共享实例**，
	## 直接 `c.health += 3` 会把卡库那张一起改 —— 跨局泄漏（旧版踩过）。
	var up := CardData.from_dict(c.to_dict())
	# R120：改造奖励走**唯一口** —— 素体 / 战斗骨骼这类「改造即额外加成」的卡也算进来
	up.power += _upgrade_atk_gain(up, 0)
	up.health += _upgrade_hp_gain(up, BATCH_UPGRADE_HP)
	up.upgrade_stacks += 1        # R209：层数随身带（上场时由 place() 接到 Placement）
	return up


# ── R90：改造手牌（烤进 CardData，本场战斗永久）──

func _sys_upgrade_hand_card(hand_index: int) -> String :
	## 「系统升级」（8039，R90，机械之心 1 费稀有）：把**手牌里**选定的一张
	## 盟友 / 工事「改造」成 SYS_UPGRADE_COST_ADD(费用+1) / ATK(+3) / HP(+6)。
	##
	## 口径（已与用户确认）：
	##   * 只作用于**手牌里**的卡 —— 不扫牌库、不扫弃牌区（那是「批量传输」的事，也没有）。
	##   * 数值**烤进这张卡的副本**，**本场战斗永久**：打出后进牌库/弃牌区仍带着，
	##     之后再次抽到上场依然是加强版；下一场战斗 `build_deck()` 重新从卡库取
	##     实例 → 自动重置。**不需要** `_card_leaving_field` 参与（那是场上单位才走的）。
	##   * 费用 +1 **也是永久的**（用户口径「打出之后费用还加」）—— 代价与收益同口径。
	##
	## ⚠️ **必须 `from_dict` 复制成新实例再原位替换**：`build_deck` 用 `repo.get_card(id)`，
	## 那是**卡库共享实例**。直接 `state.hand[i].health += 6` 会把卡库那张一起改 ——
	## 于是本局之后、甚至下一局新 run 抽到那张卡都天生是加强版（跨 run 泄漏）。
	## 与「集体改造」8031 是同一套纪律。
	if hand_index < 0 or hand_index >= state.hand.size():
		return "（手牌序号无效）"
	var c: CardData = state.hand[hand_index]
	if c.kind != "盟友" and not c.is_fort():
		return "%s 不是盟友或工事，不能改造" % c.card_name
	var up := CardData.from_dict(c.to_dict())
	up.traits = (up.traits as Array).duplicate()   # 切断与卡库的共享引用
	up.cost += SYS_UPGRADE_COST_ADD
	# R120：改造奖励走**唯一口**（素体被「系统升级」也额外 +1 血）。
	var su_atk: int = _upgrade_atk_gain(up, SYS_UPGRADE_ATK)
	var su_hp: int = _upgrade_hp_gain(up, SYS_UPGRADE_HP)
	up.power += su_atk
	up.health += su_hp
	# R209：记一层「改造」随身带 —— 否则它上场后 `upgrade_stacks` 从 0 开始：
	# 侦察塔拿不到光环的 +1 易伤、卡面也看不到「改造 ×1」（用户实测报的缺陷）。
	up.upgrade_stacks += 1
	_migrate_card_state(c, up)
	state.hand[hand_index] = up
	_log("系统升级：%s 改造完成（费用 +%d / 力量 +%d / 生命 +%d → %d 费 %d 攻 %d 血，本场战斗永久）"
		% [c.card_name, SYS_UPGRADE_COST_ADD, SYS_UPGRADE_ATK, SYS_UPGRADE_HP,
			up.cost, up.power, up.health])
	action.emit("sys_upgrade", {"card": up, "hand_index": hand_index,
		"cost_add": SYS_UPGRADE_COST_ADD, "atk": su_atk, "hp": su_hp})
	_inspire_tick()   # R300 激发：系统升级改造一张手牌 = 一次改造动作
	return "%s 改造完成（%d 费 / %d 攻 / %d 血）" % [up.card_name, up.cost, up.power, up.health]


func _lighten_hand_card(hand_index: int) -> String :
	## 「轻量化」（8068，R269，机械之心 2 费普通技能）：把**手牌里**选定的一张**盟友**
	## 「改造」成 费用 -1 / 移动速度 +1。
	##
	## 口径与「系统升级」8039 完全一致（用户口径「战斗内永久」）：
	##   * 只作用于**手牌**；数值**烤进这张卡的副本**，本场战斗永久 ——
	##     打出后进牌库 / 弃牌区仍带着，之后再次抽到上场依然是轻量版；
	##     下一场 `build_deck()` 重新从卡库取实例 → 自动重置。
	##   * 费用**下限 0**：0 费盟友不会被减成负费。
	##   * 算**一层改造**（`upgrade_stacks += 1`）：侦察塔 / 堡垒 / 无限装甲 / 模仿者照常响应。
	##   * 只吃**盟友**（用户原话「一个随从」）；工事移速恒为 0，减费也不是这张牌的本意。
	##
	## ⚠️ 必须 `from_dict` 复制成新实例再原位替换（同 8039 / 8031）：卡库是**共享实例**，
	## 直接改 `state.hand[i].cost` 会连卡库一起改 —— 跨 run 泄漏。
	if hand_index < 0 or hand_index >= state.hand.size():
		return "（手牌序号无效）"
	var c: CardData = state.hand[hand_index]
	if c.kind != "盟友":
		return "%s 不是盟友，不能轻量化" % c.card_name
	var up := CardData.from_dict(c.to_dict())
	up.traits = (up.traits as Array).duplicate()   # 切断与卡库的共享引用
	var cost_before: int = up.cost
	var speed_before: int = up.move_speed
	up.cost = maxi(0, up.cost + HAND_LIGHTEN_COST_DELTA)
	up.move_speed += HAND_LIGHTEN_SPEED_ADD
	# R272：轻量化也是「改造」→ 卡面改造奖励照算（战斗骨骼 +2 力 +2 血 / 素体 +1 血）。
	var li_atk: int = _upgrade_atk_gain(up, 0)
	var li_hp: int = _upgrade_hp_gain(up, 0)
	up.power += li_atk
	up.health += li_hp
	up.upgrade_stacks += 1        # 一层改造（同系统升级 8039）
	_migrate_card_state(c, up)
	state.hand[hand_index] = up
	_log("轻量化：%s 改造完成（费用 %d → %d / 移速 %d → %d / 力量 +%d / 生命 +%d，本场战斗永久）" % [
			c.card_name, cost_before, up.cost, speed_before, up.move_speed, li_atk, li_hp])
	action.emit("lighten", {"card": up, "hand_index": hand_index,
			"cost": up.cost, "speed": up.move_speed, "atk": li_atk, "hp": li_hp})
	_inspire_tick()   # R300 激发：轻量化改造一张手牌 = 一次改造动作
	return "%s 改造完成（%d 费 / 移速 %d）" % [up.card_name, up.cost, up.move_speed]


func _batch_transfer(side: String) -> String :
	## 「批量传输」（8040，R90，机械之心 1 费稀有）：**手牌里所有**盟友 / 工事
	## 获得「改造」（力量 +1 / 生命 +4，**不涨费用**），**然后抽 1 张卡**。
	##
	## 与「集体改造」8031 的差别（R90 刻意做的升级版）：
	##   * 8031：只 +1 生命，**不抽牌**；
	##   * 8040：+1 力 / +4 血（**不加费**），**外加抽 1 张**。
	## 两者**都只改手牌**，都**烤进副本**，都**本场战斗永久**。
	##
	## ⚠️ 同 `_sys_upgrade_hand_card`：**必须 `from_dict` 复制 + 原位替换**，否则污染卡库。
	## ⚠️ 抽牌走 `_draw_many(1)`（唯一口，自带手牌满 / 牌库空检查）。
	##
	## 「卡组」口径（已与用户确认）：**卡组 = 抽牌库**；但这张卡**不扫牌库** ——
	## 它改的是**当时手牌里那些**，那些牌被弃回牌库后仍带着加成（因为改的是它自己那张副本）。
	var touched := 0
	var names: Array[String] = []
	for i in state.hand.size():
		var c: CardData = state.hand[i]
		if c.kind != "盟友" and not c.is_fort():
			continue
		var up := CardData.from_dict(c.to_dict())
		up.traits = (up.traits as Array).duplicate()
		# R273：**不再加费用**（用户口径：只 +1 力 +4 血）。
		# R120：改造奖励走**唯一口**（与「系统升级」同口径）。
		up.power += _upgrade_atk_gain(up, BATCH_TRANSFER_ATK)
		up.health += _upgrade_hp_gain(up, BATCH_TRANSFER_HP)
		up.upgrade_stacks += 1        # R209：层数随身带（同系统升级）
		_migrate_card_state(c, up)
		state.hand[i] = up
		touched += 1
		names.append("%s（%d 费 %d 攻 %d 血）" % [c.card_name, up.cost, up.power, up.health])
	# 抽 1 张 —— ⚠️ **无论有没有改造到手都要抽**（卡面写的是「使用时抽 1 张卡」）。
	# 所以这里不能提前 return：原来「touched == 0 就 return」的写法会让
	 # 「手牌里一个盟友都没有」时**连牌都不抽**，与卡面不符（实测抽 0 张）。
	var got := _draw_many(BATCH_TRANSFER_DRAW)
	if touched == 0:
		_log("批量传输：手牌里没有盟友或工事，改造落空（仍抽 %d 张卡）" % got)
		action.emit("batch_transfer", {"count": 0, "cards": [], "draw": got})
		return "手牌里没有盟友或工事（抽 %d 张卡）" % got
	_log("批量传输：手牌 %d 张盟友/工事改造（力量 +%d / 生命 +%d，不加费用）"
		% [touched, BATCH_TRANSFER_ATK, BATCH_TRANSFER_HP])
	_log("批量传输：%s；抽 %d 张卡" % ["、".join(names), got])
	action.emit("batch_transfer", {"count": touched, "cards": names, "draw": got})
	_inspire_tick()   # R300 激发：批量传输一次改满手 → 只算一次
	return "%d 张手牌改造，抽 %d 张卡" % [touched, got]


# ── R209：手牌目标的「选哪张」不再由引擎存 pending ──
# R90 曾有一套 `sys_upgrade_start/pick` + `sys_upgrade_pending`（引擎自己记 pending），
# 但界面后来改走 `cast_sys_upgrade(手牌序号, 目标手牌序号)`（更简单、且回放只需一条 act），
# 那套 pending **一次都没被调用过**，留着只会让「选卡只有一个入口」这条纪律多一个岔口。
# 现在两种手牌目标卡的选卡交互统一走**全屏选卡页**（`battle_scene._pick_active_kind`），
# 引擎侧只保留结算入口：`cast_sys_upgrade` / `cast_recycle`。


func _energy_barrier(side: String) -> String :
	## 「能量屏障」（8033，R87，机械之心）：从**抽牌堆**随机一张**还没有能量屏障**的
	## 盟友 / 工事，给它加上这个 trait → 它**上场时**获得「首次受伤免掉」的一次性护盾。
	##
	## 口径（已与用户确认）：**一次性护盾** —— 本场战斗中第一次受到的伤害完全免掉，
	## 之后恢复正常、护盾消失（拦截点唯一 = `_hit_unit` 开头）。
	##
	## 判据「没有此能力」= 卡上没带 BARRIER_TRAIT（与「过载」判 actions 同一套路）。
	## ⚠️ **必须 `from_dict` 复制再原位替换**：卡库是**共享实例**，直接改会跨 run 泄漏。
	## 原位替换（不抽到手上）让牌库顺序 / 洗牌序列不变 → 同一种子重跑必然一致（同「过载」）。
	var cand: Array[int] = []
	for i in state.deck.size():
		var c: CardData = state.deck[i]
		if c.kind != "盟友" and not c.is_fort():
			continue
		if c.traits.has(BARRIER_TRAIT):
			continue
		cand.append(i)
	if cand.is_empty():
		# R276：即使没有可改造的卡，**抽牌照常结算**（抽牌是这张牌自己的效果，
		# 不该因为改造落空就一起白吃）。
		var missed: int = _draw_many(BARRIER_DRAW)
		_log("能量屏障：抽牌堆里没有「还没有能量屏障」的盟友/工事，效果落空；抽了 %d 张牌" % missed)
		action.emit("barrier_grant", {"card": null, "ok": false, "drawn": missed})
		return "抽牌堆里没有可改造的卡（抽了 %d 张）" % missed
	var pick: int = cand[rng.randi() % cand.size()]
	var before: CardData = state.deck[pick]
	var up := CardData.from_dict(before.to_dict())
	up.traits = (up.traits as Array).duplicate()   # 切断与卡库的共享引用
	up.traits.append(BARRIER_TRAIT)
	# R91 字段系统：护盾也是一个**字段** → 写进 `affixes`，于是卡面 / 战场 / 悬停
	# 三处自动显示「护盾」，**不需要**在这里手写任何文案。
	# 这就是「字段效果由别的卡后续赋予」也能被看到的关键。
	if not up.has_affix(FIELD_BARRIER):
		up.affixes.append(FIELD_BARRIER)
	state.deck[pick] = up
	# R276：改造完**再抽 BARRIER_DRAW 张**（用户口径「新增抽 3 张卡」）。
	# 放在改造之后：抽到的那几张里若有盟友 / 工事，不会在同一张牌里被顺手加盾
	# （卡面写的是「从抽牌堆里随机改造一张」—— 那一刻抽牌堆还没抽）。
	# R968：**先播「获得屏障」，再抽** —— 与能量物质 / 淘汰同一条观感口径。
	# 播报里的「抽 N 张」是这次要抽的张数：先按「牌库 + 弃牌区」能凑出几张算，
	# 不为了报个数把抽牌提前（那样又变回先抽后变）。手牌满导致烧牌时另有 `hand_full` 播报。
	var promised: int = mini(BARRIER_DRAW, state.deck.size() + state.discard.size())
	action.emit("barrier_grant", {"card": up, "ok": true, "from": before, "side": side,
			"drawn": promised})
	var drawn: int = _draw_many(BARRIER_DRAW)
	_log("能量屏障：「%s」获得能量屏障（下次上场时第一次挨打完全免掉）；抽了 %d 张牌"
		% [before.card_name, drawn])
	return "%s 获得能量屏障（抽 %d 张）" % [before.card_name, drawn]


func _self_repair(target, side:= SIDE_SELF) -> String :
	## 「自我修复」（8035，R87，机械之心）：改造**场上的一个己方盟友** →
	## +SELF_REPAIR_HP 最大生命 + 每回合结束回 SELF_REPAIR_REGEN 生命。
	##
	## 两项都**只在场上有效**（用户口径）：+2 血并进 `upgrade_hp`（离场由
	## `_card_leaving_field` 减回去），回血记在 `Placement.regen`（单位离场自然不带）。
	##
	## ⚠️ 只吃**盟友**（用户原话「一个盟友」），工事不能选 —— 与「升级」（可改工事）不同。
	var p:= _target_placement(side, target)
	if p == null:
		return "（没有目标）"
	if p.owner != side:
		return "只能修复自己的单位"
	if p.card.kind != "盟友":
		return "%s 不是盟友" % p.card.card_name
	# 场上那张换成独立副本再改（卡库是共享实例）
	p.card = _renew_field_card(p)
	p.card.traits = (p.card.traits as Array).duplicate()
	# R120：改造奖励走**唯一口** —— 以前这里只加 SELF_REPAIR_HP，素体被「自我修复」
	# 改造白挨 +1 血（用户报的缺陷）。
	var atk_gain: int = _upgrade_atk_gain(p.card, 0)
	var hp_gain: int = _upgrade_hp_gain(p.card, SELF_REPAIR_HP)
	p.upgrade_atk += atk_gain
	p.upgrade_hp += hp_gain
	_add_upgrade_stack(p)        # 也算一次改造（用户口径：任何改造手段都记层）
	p.card.health += hp_gain
	p.health += hp_gain
	p.regen += SELF_REPAIR_REGEN
	_log("自我修复：%s → 最大生命 +%d（%d）、每回合结束回 %d（%d/%d）" % [
			p.card.card_name, hp_gain, p.card.health, SELF_REPAIR_REGEN,
			p.health, p.card.health])
	# 「模仿者」8043（R92）：自我修复**也算一次改造**（用户口径：所有此类卡都算）→
	# 接通的模仿者复制**最大生命**那半（+SELF_REPAIR_HP）；
	# **不复制 `regen`** —— 每回合回 4 是这张技能给的治疗，不是「改造」的量。
	_mimic_relay(p, atk_gain, hp_gain)
	action.emit("self_repair", {"cell": target, "card": p.card, "placement": p,
			"hp": hp_gain, "regen": SELF_REPAIR_REGEN, "side": side})
	_on_unit_upgraded(p)
	_inspire_tick()   # R300 激发：自我修复 = 一次改造动作
	return "%s 自我修复完成（+%d 血 / 每回合回 %d）" % [
			p.card.card_name, hp_gain, SELF_REPAIR_REGEN]


func _armor_plate(target, side:= SIDE_SELF) -> String :
	## 「加厚装甲」（8044，R95，机械之心 1 费普通技能）：使**场上的一个己方盟友**
	## 获得改造：生命 +ARMOR_PLATE_HP（**再加它自己的 `upgrade_hp_bonus`** ——
	## 那张卡的「被改造时额外加成」，素体 +1 血那种，读卡面字段不硬编码）。
	##
	## ⚠️ **只吃盟友**（用户原话「一个我方盟友」），工事会被拒 —— 与「升级」8027 不同。
	##
	## 加成**记在 Placement 上、绝不烤进 CardData**（与 `_upgrade_unit` 同一条纪律）：
	## 加血进 `upgrade_hp` 并抬 `p.card.health`（场上副本）与 `p.health`，
	## 离场由 `_card_leaving_field` 统一减回去。
	var p:= _target_placement(side, target)
	if p == null:
		return "（没有目标）"
	if p.owner != side:
		return "只能改造自己的单位"
	if p.card.kind != "盟友":
		return "%s 不是盟友" % p.card.card_name
	# 场上那张换成独立副本再改（卡库是共享实例，直接改会跨 run 泄漏）
	p.card = _renew_field_card(p)
	p.card.traits = (p.card.traits as Array).duplicate()
	# R120：走**唯一口**（原来是手写的 `p.card.upgrade_*_bonus`，容易与别的入口分叉）。
	var atk_gain: int = _upgrade_atk_gain(p.card, 0)
	var hp_gain: int = _upgrade_hp_gain(p.card, ARMOR_PLATE_HP)
	p.upgrade_atk += atk_gain
	p.upgrade_hp += hp_gain
	# 算一层改造（用户口径）：侦察塔每层 +1 攻、模仿者传导、无限装甲供牌都靠它。
	# R274：堡垒的「每层 +3 生命」不在这里手写，由层数唯一口按新层数重算。
	_add_upgrade_stack(p)
	p.card.health += hp_gain
	p.health += hp_gain
	# R275：额外给「受到伤害 -1（至少 1）」—— 记 Placement（本场累计、只算场上）。
	p.dmg_reduce += ARMOR_PLATE_REDUCE
	_log("加厚装甲：%s 被改造 → 生命 +%d（%d 血）、受伤 -%d（累计 -%d），第 %d 层" % [
			p.card.card_name, hp_gain, p.health, ARMOR_PLATE_REDUCE,
			p.dmg_reduce, p.upgrade_stacks])
	action.emit("upgrade", {"cell": target, "card": p.card, "placement": p,
			"atk": atk_gain, "hp": hp_gain})
	# 「模仿者」8043（R92）：接通的模仿者获得**相同改造**。
	# 传 atk_gain / hp_gain —— 含受体自己的改造奖励，**不含**「堡垒」的额外 +STACK_HP_PER
	# （那是受体自身的特性，不该被模仿出去）。
	_mimic_relay(p, atk_gain, hp_gain)
	# R391：无限装甲供能走 `_on_unit_upgraded()` 统一口（这里不再单独调）。
	_on_unit_upgraded(p)
	_inspire_tick()   # R300 激发：加厚装甲 = 一次改造动作
	return "%s 加装完成（+%d 血 / 受伤 -%d）" % [
			p.card.card_name, hp_gain, ARMOR_PLATE_REDUCE]


func _shared_shield(target, side:= SIDE_SELF) -> String :
	## 「共享护盾」（8069，R269，机械之心 0 费稀有技能）：使**场上的一个己方盟友**
	## 获得改造：挂上字段「共享护盾」+ 算一层改造。
	##
	## 字段语义（用户口径「代替自己 HP 承受伤害」）：**我方 HP 要掉血时，改由它挨打**。
	## 判据唯一口 = `absorbs_for_hp()`（与森林守护 / 大树守卫 / 铁栅栏同一条通道）→
	## 引擎结算与战场绿环自动同源，这里不写任何显示代码。
	## ⚠️ 只吃**盟友**（用户原话「一个随从」）；工事不是随从。
	## ⚠️ 同一张卡重复给没有意义 → 已有该字段时直接拒绝（不白扣费用、也不刷改造层数）。
	var p:= _target_placement(side, target)
	if p == null:
		return "（没有目标）"
	if p.owner != side:
		return "只能改造自己的单位"
	if p.card.kind != "盟友":
		return "%s 不是盟友" % p.card.card_name
	if p.card.has_affix(AFFIX_SHARED_SHIELD):
		return "%s 已经有共享护盾了" % p.card.card_name
	# 走**场上改造唯一口**（R228）：复制副本 + 一层改造 + `_on_unit_upgraded()`
	# （侦察塔 / 堡垒 / 无限装甲 / 模仿者照常响应）。数值 +0，只挂字段。
	_field_upgrade_grant(p, 0, 0, "共享护盾", AFFIX_SHARED_SHIELD)
	_inspire_tick()   # R300 激发：共享护盾 = 一次改造动作
	_log("共享护盾：%s 获得字段「共享护盾」→ 我方 HP 将受到的伤害改由它承受" % p.card.card_name)
	action.emit("shared_shield", {"cell": target, "card": p.card})
	return "%s 获得共享护盾（替我方 HP 承伤）" % p.card.card_name


func _auto_upgrade(side: String) -> void :
	## 「自主升级」（8045，R95，机械之心 2 费效果卡）的唯一结算口，挂在 `_begin_turn()`。
	##
	## **R275 改口径**：候选从 `state.deck`（抽牌堆）改为 `state.hand`（**手牌**），
	## 数值 +2 攻 / +1 血 → **+1 攻 / +3 血**（用户口径「改为随机手卡而非抽牌库」）。
	## 手牌里的强化**本场有效**（洗回去再抽到仍是强化版），与「系统升级」8039 同口径。
	##
	## ⚠️ **必须 `from_dict` 复制成新实例再原位替换**：手牌里的卡可能是卡库共享实例，
	## 直接改 `state.hand[i].power` 会连**卡库**那份一起改（跨 run 泄漏）。
	##
	## 原位替换不改手牌顺序 → 洗牌序列不变，同一种子重跑必然一致。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	if not _zone_has(zone, AUTO_UPGRADE_TRAIT):
		return
	var hand: Array[CardData] = state.hand   # 敌方没有自己的手牌，与旧实现（都读 state.deck）同口径
	var cand: Array[int] = []
	for i in hand.size():
		var c: CardData = hand[i]
		if c.kind == "盟友" or c.is_fort():
			cand.append(i)
	if cand.is_empty():
		_log("自主升级：手牌里没有盟友 / 工事，本回合落空")
		action.emit("auto_upgrade", {"card": null, "ok": false, "side": side})
		return
	var pick: int = cand[rng.randi() % cand.size()]
	var before: CardData = hand[pick]
	var up := CardData.from_dict(before.to_dict())
	# R120：改造奖励走**唯一口**（牌库里的素体被改造也额外 +1 血）。
	var au_atk: int = _upgrade_atk_gain(up, AUTO_UPGRADE_ATK)
	var au_hp: int = _upgrade_hp_gain(up, AUTO_UPGRADE_HP)
	up.power += au_atk
	up.health += au_hp
	up.upgrade_stacks += 1       # R209：手牌里的改造同样记层（上场就有层）
	_migrate_card_state(before, up)   # R990：换实例必须搬家（减费 / 免费 / 留手跟着走）
	hand[pick] = up              # 原位替换：手牌顺序不变
	_log("自主升级：「%s」在手牌里被改造 → 力量 +%d（%d）、生命 +%d（%d）" % [
			before.card_name, au_atk, up.power, au_hp, up.health])
	action.emit("auto_upgrade", {"card": up, "ok": true, "from": before, "side": side})
	_inspire_tick()   # R300 激发：自主升级改造一张 = 一次改造动作


func _regen_tick(side: String) -> void :
	## **每回合结束回血**的唯一口（R87）——「自我修复」8035 给的 `Placement.regen`。
	## 口径：只结算 `p.owner == side` 的单位（「自己回合结束」）；
	## 满血 `continue`（不越界、不刷噪声）；回血上限读 `p.card.health`（当前卡面上限）。
	##
	## R233：卡面自带的「每回合结束回血」（犀牛 9016 = 2）与自我修复**相加走同一次收尾**
	## （满血跳过 / `mini` 夹上限），两者互不顶掉、也不会越界。
	## ⚠️ R856 用户口径：太阳熔炉那条「赫利俄斯在场 → 量产型每回合回 2 点」**已取消**，
	##    换成「受到的技能伤害 -2」（见 `_unit_damage_taken` 的 ①c2 与
	##    `preview_hit_damage` 的同位置镜像）。所以这里不再有第三个 `aura` 项 ——
	##    原 `SUN_FORGE_REGEN` 常量一并删除，别把它当「还能配平数值」的旋钮留着。
	for cell: Vector2i in state.board.keys():
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != side:
			continue
		var origin := "自我修复"
		if p.regen <= 0 and p.card.regen_per_turn > 0:
			origin = "自身"
		var amount: int = p.regen + p.card.regen_per_turn
		if amount <= 0:
			continue
		if p.health >= p.card.health:
			continue
		var before: int = p.health
		p.health = mini(p.card.health, p.health + amount)
		var got: int = p.health - before
		_log("%s：%s回复 %d 点生命（%d / %d）" % [
				p.card.card_name, origin, got, p.health, p.card.health])
		action.emit("regen", {"cell": cell, "card": p.card, "amount": got,
			"hp": p.health, "max_hp": p.card.health, "side": side})


func _charge_tick(side: String) -> void :
	## 「充电装置」（8041，R91，机械之心 1 费工事 1/1/1）的唯一结算口，
	## 挂在 `end_turn()` 的 `_regen_tick` 旁边。
	##
	## 「**接通**」= **闪电链 `_connected_components()` 的四方向相邻连通关系**，
	## 但**只算我方单位**（闪电链不分敌我，用户口径收窄为「接通的我方盟友和工事」）。
	## 具体做法：遍历每个连通分量，**只要其中有充电装置**，
	## 该分量里**所有我方单位**都回复 —— 这正是「相邻传染」的语义，
	## 也天然支持「两个充电装置隔一格共享中间那个单位」。
	##
	## 口径与 `_regen_tick` 一致：只结算 `p.owner == side`（自己回合结束）、
	## 满血跳过、上限读 `p.card.health`（被改造过的上限更高 → 能回更多）。
	var healed := 0
	for comp: Array in _connected_components():
		# 这个分量里有没有充电装置？
		var has_charger := false
		for cell: Vector2i in comp:
			var q: Placement = state.unit_at(cell)
			if q != null and q.card.id == CHARGE_STATION_ID:
				has_charger = true
				break
		if not has_charger:
			continue
		for cell2: Vector2i in comp:
			var p: Placement = state.unit_at(cell2)
			# 只算我方（这是「接通」与闪电链的关键差别）
			if p == null or p.owner != side or p.owner != SIDE_SELF:
				continue
			if p.health >= p.card.health:
				continue     # 满血：不做（避免「回复 0」噪声）
			var before: int = p.health
			p.health = mini(p.card.health, p.health + CHARGE_HEAL)
			var got: int = p.health - before
			healed += 1
			_log("%s：被充电装置接通，回复 %d 点生命（%d / %d）" % [
				p.card.card_name, got, p.health, p.card.health])
			action.emit("charge_heal", {"cell": cell2, "card": p.card,
				"amount": got, "hp": p.health, "max_hp": p.card.health, "side": side})
	if healed > 0:
		_log("充电装置：%d 个接通的己方单位回复了生命" % healed)


func _component_of_cell(cell: Vector2i) -> Array[Vector2i]:
	## **「接通」判定的公共助手**（R92）—— 返回 `cell` 所在的那个连通分量（含自身）。
	## 「接通」一律是闪电链 `_connected_components()` 的四方向相邻关系
	## （隔着敌方单位也算连通），三张接通类卡（8041 / 8042 / 8043）共用这一份，别各写扫描。
	## 找不到返回空数组。
	for comp: Array in _connected_components():
		for c: Vector2i in comp:
			if c == cell:
				return comp
	return [] as Array[Vector2i]


func _shield_gen_for(p: Placement) -> Placement:
	## **护盾生成器**（8042，R92，机械之心 2 费普通工事 0/9/0）的选取口。
	## 卡面：「接通的我方单位受到伤害时，改为让这张卡承受（溢出部分不再结算）」。
	## 四个判据：① **只护我方**（用户口径，与充电装置一致）；
	## ② 必须与 p 在**同一连通分量**；③ p 自己是生成器时不参与（否则重复扣自己）；
	## ④ 多张候选取**剩余血量最多**的（最能扛的先上），血相同取离 p 最近、再按格子序 —— 保证确定性。
	## 返回 null = 没人挡。
	if p == null or p.owner != SIDE_SELF:
		return null
	var cell:= _cell_of(p)
	if cell.x < 0:
		return null
	var best: Placement = null
	var best_hp:= -1
	var best_dist:= 1 << 30
	var best_cell:= Vector2i(-1, -1)
	for c: Vector2i in _component_of_cell(cell):
		var q: Placement = state.unit_at(c)
		if q == null or q == p or q.card.id != SHIELD_GEN_ID or q.owner != SIDE_SELF:
			continue
		if q.health <= 0:
			continue
		var dist: int = absi(cell.x - c.x) + absi(cell.y - c.y)
		var better:= false
		if best == null:
			better = true
		elif q.health > best_hp:
			better = true
		elif q.health == best_hp and dist < best_dist:
			better = true
		elif q.health == best_hp and dist == best_dist \
				and (c.y < best_cell.y or (c.y == best_cell.y and c.x < best_cell.x)):
			better = true
		if better:
			best = q
			best_hp = q.health
			best_dist = dist
			best_cell = c
	return best


func _mimic_relay(src: Placement, atk_gain: int, hp_gain: int, affix: String = "") -> void :
	## **模仿者**（8043，R92，机械之心 2 费史诗盟友 0/10/1/1）的唯一结算口。
	## 卡面：「与这张卡接通的盟友获得改造时，这张卡获得相同改造」。
	##
	## ⚠️ 挂在**所有会给场上单位加改造的地方**（用户口径：所有此类卡都算），共三处：
	##   `_upgrade_unit`（升级 8027）/ `_self_repair`（自我修复 8035）/
	##   `_field_aura_tick` 的持续改造分支（改造工厂 8037）。
	##   R99 新增：`_transcend`（超越极限 8053）—— 它给的改造**没有攻/血增益**，
	##   所以额外传 `affix` 参数（如 AFFIX_OVERLOAD）让模仿者也挂上同一字段。
	##
	## ⚠️ **不连锁**（用户口径）：这里给模仿者的加成是**直接落字段**、
	## 不会再调一次 `_mimic_relay`，所以「模仿者 → 另一张模仿者」的传播天然不存在。
	## 两张模仿者同时与受害者接通时，**各自独立**复制一次（不是 A 传给 B）。
	if src == null or src.owner != SIDE_SELF:
		return
	if atk_gain <= 0 and hp_gain <= 0 and affix == "":
		return
	var cell:= _cell_of(src)
	if cell.x < 0:
		return
	for c: Vector2i in _component_of_cell(cell):
		var q: Placement = state.unit_at(c)
		if q == null or q == src or q.card.id != MIMIC_ID or q.owner != SIDE_SELF:
			continue
		# 卡库是共享实例 → 先换成独立副本（与 _upgrade_unit 同一条纪律）
		q.card = _renew_field_card(q)
		q.card.traits = (q.card.traits as Array).duplicate()
		if atk_gain > 0:
			q.upgrade_atk += atk_gain
		if hp_gain > 0:
			q.upgrade_hp += hp_gain
			q.card.health += hp_gain
			q.health += hp_gain
		if affix != "":
			q.card.add_affix(affix)
		_add_upgrade_stack(q)   # R274：层数唯一口（模仿者若带堡垒 trait 也照算）
		_on_unit_upgraded(q)
		_log("模仿者模仿 %s 的改造：+%d 攻 / +%d 血（现在是 %d 攻 / %d 血）" % [
				src.card.card_name, atk_gain, hp_gain, q.effective_power(), q.health])
		action.emit("mimic_upgrade", {"cell": c, "card": q.card, "placement": q,
				"from": src.card.card_name, "atk": atk_gain, "hp": hp_gain})


func _aether_guard_enter(p: Placement) -> void :
	var n:= mini(state.effects.size(), AETHER_GUARD_CAP)
	if n <= 0:
		_log("大树守卫：效果区没有效果卡，未获得加成")
		return
	p.atk_buff += n
	p.health += 2 * n
	_log("大树守卫：效果区 %d 张效果卡 → +%d 力量、+%d 生命（%d/%d）" % [
		state.effects.size(), n, 2 * n, p.effective_power(), p.health])
	action.emit("aether_guard", {"n": n, "card": p.card})


func _contractor_enter(p: Placement) -> void :
	## 契约签订者（8024，R63）登场：回复 CONTRACTOR_GAIN 点费用，
	## 同时**本回合**手卡里所有卡费用 +CONTRACTOR_RAISE（涨价）。
	## 涨价记在 FieldState.turn_card_raise（全体手卡，不按实例）→ cost_of 唯一读取口，
	## 回合结束随 end_turn 清零，不跨回合。
	## 挂在 play_from_hand 的「盟友」分支：卡此时已离手，涨价不会算到它自己头上。
	state.energy += CONTRACTOR_GAIN
	_raise_hand_cost(CONTRACTOR_RAISE, p.card.card_name, true)
	_log("%s 入场时：费用 +%d；本回合手卡费用 +%d（回合结束失效）" % [
		p.card.card_name, CONTRACTOR_GAIN, CONTRACTOR_RAISE])
	action.emit("contractor", {"cell": _cell_of(p), "energy": CONTRACTOR_GAIN,
		"raise": CONTRACTOR_RAISE, "name": p.card.card_name})


func _raise_hand_cost(v: int, tag: String, quiet: bool = false) -> void :
	## R570：「本回合手卡中所有卡费用 +N」的唯一实现口 —— 契约签订者 8024 的登场效果
	## 与组合动作 `hand_cost_raise` 共用。
	## 涨价记在 `FieldState.turn_card_raise`（**全体手卡**，不按实例）：`cost_of` 是唯一读取口，
	## 回合结束随 end_turn 清零，不跨回合。所以这里赋**同一个值**而不是累加 ——
	## 多个来源不叠成 +8（与母卡口径一致）。
	## `quiet = true` 时只改值不打日志（契约自己那条日志里已经写了涨价点数）。
	if v <= 0:
		return
	state.turn_card_raise = v
	if not quiet:
		_log("%s：本回合手卡中所有卡费用 +%d（回合结束失效）" % [tag, v])


func _demon_fetch(_p: Placement, discount: int = DEMON_FETCH_DISCOUNT,
		source: String = "水元素") -> void :
	## 「使用时，从卡组将一张效果卡加入手卡，费用减少 N」的**唯一实现口**。
	## R589：组合动作 `add_effect_from_deck` 也走这里（张数由调用方循环）。
	## ⚠️ R690：水元素 9068 改成「将一张「漩涡」加入手卡」后走 `_water_element_fetch()`，
	##    目前**没有卡**用这条动作。实现保留：它还在拼装动作白名单里，后续卡可直接复用。
	var cand: Array[int] = []
	for i in state.deck.size():
		if state.deck[i].is_effect():
			cand.append(i)
	if cand.is_empty():
		_log("%s：卡组里没有效果卡" % source)
		return
	var pick: int = cand[rng.randi() % cand.size()]
	var chosen: CardData = state.deck[pick]
	state.deck.remove_at(pick)
	# R281：这条路径**绕开了 `FieldState.draw()`**，取到的是卡库共享实例 —— 直接给「它」
	# 减费会串到所有同名卡。先换成独立副本再记减费。
	if not chosen.own_copy:
		var own := CardData.from_dict(chosen.to_dict())
		own.own_copy = true
		chosen = own
	# R299：手牌满 → 这张效果卡直接进弃牌区。减费标记**照旧挂在它身上**（本场永久），
	# 之后洗回牌库再抽到仍然便宜 —— 与卡面「它的费用 -N」的口径一致。
	_grant_to_hand(chosen, source)
	state.card_discount[chosen] = int(state.card_discount.get(chosen, 0)) + discount
	_log("%s：从卡组取到效果卡「%s」，它的费用 -%d" % [
		source, chosen.card_name, discount])
	action.emit("demon_fetch", {"card": chosen})


func _water_element_fetch(_p: Placement, source: String = "水元素") -> void :
	## R690：水元素 9068「使用时，将一张「漩涡」加入手卡」的**唯一实现口**。
	## 与旧口径（从卡组捞一张效果卡、再给它减 2 费）彻底分开：
	##   * **不查卡组**：漩涡 9186 是普通卡池卡（R757 起 `locked` 已去掉），牌库里有它；
	##     但这条效果是「凭空给一张」，不该碰牌库，所以按卡库造独立实例发过去。
	##   * `own_copy = true`：新造副本，之后对它减费 / 改造不会串到卡库那份
	##     （与 `_demon_fetch` 里那一步同理）。
	##   * 手牌满 → 走 `_grant_to_hand()` 的统一口径（进弃牌区，不静默蒸发）。
	##   * **给出去的这张是 0 费**（店长口径：水元素效果才会变 0）—— 卡库本体仍是 3 费；
	##     `from_dict` 出来的是独立实例，改它的 cost 串不到原型。
	var proto: CardData = CardRepo.load_json().get_card(WATER_VORTEX_ID)
	if proto == null:
		_log("%s：找不到 %d 号卡（漩涡）" % [source, WATER_VORTEX_ID])
		return
	var vortex := CardData.from_dict(proto.to_dict())
	vortex.own_copy = true
	vortex.cost = 0
	var landed := _grant_to_hand(vortex, source)
	_log("%s：将一张「%s」加入手卡%s" % [
			source, vortex.card_name,
			"" if landed else "（手牌已满，改投弃牌区）"])
	action.emit("water_element", {"card": vortex})


func _duck_mother_summon(p: Placement) -> void :
	## R692：鸭妈妈 9250「使用时，在这张卡两边各召唤一只「小鸭」（如果可能）」。
	## * 「两边」= **同一行**左右相邻格（列 -1 / +1）；越界 / 已被占 / 行归属不合法
	##   的那一侧**直接跳过**，不往别处替补（卡面写的是「如果可能」）。
	## * 落点仍过 `_can_hold()`（空格 + `unit_slot_allowed` 的 HP 行硬禁区）。
	## * 副本走 `from_dict` + `traits.duplicate()`：卡库实例共享，场上被改造会跨局泄漏。
	## * `_on_ally_entered()` 照常调用 —— 小鸭的减费就挂在那条钩子上。
	if p == null:
		return
	var cell:= _cell_of(p)
	if cell == Vector2i(-1, -1):
		return
	var base: CardData = CardRepo.load_json().get_card(DUCKLING_ID)
	if base == null:
		_log("鸭妈妈：卡牌库里没有「小鸭」（%d）" % DUCKLING_ID)
		return
	var made:= 0
	for dc: int in [-1, 1]:
		var spot:= Vector2i(cell.x, cell.y + dc)
		if not _can_hold(spot, p.owner):
			continue
		var duck: CardData = CardData.from_dict(base.to_dict())
		duck.traits = (duck.traits as Array).duplicate()
		var born:= state.place(duck, spot, p.owner)
		made += 1
		_log("鸭妈妈：在 %s 召唤「%s」（%d 攻 / %d 血）" % [
				str(spot), duck.card_name, duck.power, duck.health])
		action.emit("place", {"cell": spot, "card": duck, "side": p.owner,
				"summon": true, "from": cell})
		_on_ally_entered(born, p.owner)
	_log("鸭妈妈：两侧共召唤 %d 只小鸭" % made)
	action.emit("duck_mother", {"cell": cell, "count": made})


func _duckling_discount(p: Placement) -> void :
	## R692：小鸭 9251「入场时，手卡随机一张效果卡 -1 费」。
	## * 候选 = `state.hand` 里的效果卡；`state.hand` 顺序稳定 → 同种子回放可复现。
	## * 减费走 `state.hand_cost_delta`（唯一口径）：**只在手卡内有效**，
	##   打出 / 弃掉即恢复原价（与小精灵 9074 / 雪豹同一套）。
	if p == null or p.owner != SIDE_SELF:
		return
	var cand: Array[CardData] = []
	for c: CardData in state.hand:
		if c.is_effect():
			cand.append(c)
	if cand.is_empty():
		_log("小鸭：手卡没有效果卡 → 落空")
		action.emit("duckling", {"card": null, "amount": 0})
		return
	var pick: CardData = cand[rng.randi() % cand.size()]
	state.hand_cost_delta[pick] = int(state.hand_cost_delta.get(pick, 0)) + 1
	_log("小鸭：手卡「%s」费用 -1（手卡内有效，打出 / 弃掉恢复原价）" % pick.card_name)
	action.emit("duckling", {"card": pick, "amount": 1})


func _owl_fetch() -> void :
	var cand: Array[int] = []
	for i in state.deck.size():
		if state.deck[i].is_effect():
			cand.append(i)
	if cand.is_empty():
		_log("猫头鹰：卡组里没有效果卡")
		return
	var pick: int = cand[rng.randi() % cand.size()]
	var chosen: CardData = _own_card(state.deck[pick])
	state.deck.remove_at(pick)
	# R299：手牌满 → 直接进弃牌区（不再「满就落空」，白丢这次取牌）
	_grant_to_hand(chosen, "猫头鹰")
	_log("猫头鹰：从卡组取到效果卡「%s」" % chosen.card_name)
	action.emit("owl_fetch", {"card": chosen})


func _sprite_trigger(n: int = SPRITE_EFFECT_DISCOUNT, source: String = "小精灵") -> void :
	## 小精灵 9074「使用后，你使用的下一张效果卡费用减少 2」的**唯一实现口**。
	## R589：组合动作 `next_effect_discount` 也走这里，不再各写一份。
	## ⚠️ 这个减费**跨回合保留**，只有用掉那一张效果卡时才清零（见 end_turn 处的注释）。
	state.self_next_effect_reduction = n
	_log("%s：本回合下一张效果卡费用 -%d" % [source, n])


func _fox_trigger() -> void :
	## 赤狐（9034）。
	_fetch_skill_card("赤狐")


func _fetch_skill_card(source: String, discount: int = FETCH_SKILL_DISCOUNT) -> void :
	## 「从卡组取一张随机技能牌进手，**且只有这一张**本回合费用 -1」——
	## 赤狐 9034 的**唯一入口**（别在别处再写一份同样的取牌逻辑）。
	##
	## R65 改：减费记在 state.turn_card_discount（按**实例**的本回合减费表），
	## 不再挂 state.self_cost_reduction（全局「本回合出牌费用 -N」）——
	## 后者会让本回合**所有**出牌都变便宜，与卡面描述不符。
	## 取到的牌先 from_dict 复制成独立实例再挂减费：卡库里是**共享实例**，
	## 直接挂会把同名的另一张（比如牌组里第二张同名牌）一起便宜掉。
	## 显示 = 判定 = 实扣都走 cost_of；回合结束随 turn_card_discount 清空 → 不跨回合。
	var skill_idx: Array[int] = []
	for i in state.deck.size():
		var dc: CardData = state.deck[i]
		if dc.kind == "技能":
			skill_idx.append(i)
	if skill_idx.is_empty():
		_log("%s：牌组里没有技能牌可抽取" % source)
		return
	var pick:= skill_idx[rng.randi() % skill_idx.size()]
	var chosen: CardData = state.deck[pick]
	state.deck.remove_at(pick)
	var copy := _own_card(chosen)
	# R299：手牌满 → 直接进弃牌区；减费标记照旧挂着（本回合有效，回合结束清空）。
	_grant_to_hand(copy, source)
	state.turn_card_discount[copy] = int(state.turn_card_discount.get(copy, 0)) \
			+ discount
	_log("%s：从卡组取到技能牌「%s」（**本回合仅这一张**费用 -%d）"
			% [source, copy.card_name, discount])
	action.emit("fetch_skill", {"card": copy, "discount": discount,
		"source": source})


func _inspire_anthem(side: String) -> String :
	## 激励乐章（9267）：**本回合**场上所有己方盟友力量 +4；
	## 「原本职业不属于自己」的盟友（`_other_class_card()` 唯一判据）改为 +6。
	## ⚠️ 只认 `kind == "盟友"` —— 卡面写的是「所有盟友」，工事 / 场地不算。
	## 力量记在 `atk_buff_turn`：回合结束由 `end_turn()` 统一清零 →「本回合」名副其实。
	var n:= 0
	var other:= 0
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != side or p.card.kind != "盟友":
			continue
		var gain:= ANTHEM_POWER_OTHER if _other_class_card(p.card) else ANTHEM_POWER
		p.atk_buff_turn += gain
		n += 1
		if gain == ANTHEM_POWER_OTHER:
			other += 1
		_log("激励乐章：%s 本回合力量 +%d（现 %d）"
				% [p.card.card_name, gain, p.effective_power()])
	if n <= 0:
		return "场上没有盟友"
	# ⚠️ 事件名是 `anthem` 不是 `inspire`：8077「激发」早已占用 `inspire`，
	# 复用会让界面按「激发 ×N 轮」的假飘字渲染（battle_scene 的 inspire 分支只认
	# count / dmg / cells）。两张卡的效果毫不相干，事件名也必须分开。
	action.emit("anthem", {"count": n, "other": other, "power": ANTHEM_POWER,
			"other_power": ANTHEM_POWER_OTHER, "side": side})
	return "场上 %d 个盟友本回合力量 +%d（其中 %d 个其他职业盟友 +%d）" \
			% [n, ANTHEM_POWER, other, ANTHEM_POWER_OTHER]


func _organ_attack_fetch(p: Placement) -> void :
	## 管风琴（9268）**攻击时**：从卡组取一张随机技能卡入手，该卡本回合费用 -1。
	## 取牌本体走 `_fetch_skill_card()`（赤狐 9034 的唯一口）—— 减费口径 / 手牌满进弃牌区 /
	## `turn_card_discount` 按实例记账全部沿用，不在这里重写一份。
	if p == null or p.owner != SIDE_SELF or not p.card.traits.has(ORGAN_TRAIT):
		return
	_fetch_skill_card("管风琴")


func _organ_tick(side: String, played: CardData) -> void :
	## 管风琴（9268）**在场时**：该方每使用一张**技能卡** → 对所有敌人各 3 点伤害。
	## 场上几台就打几份（与魔法塔 / 飓风咆哮「每张各结算一次」同一口径）。
	## ⚠️ 只认 `played.kind == "技能"`：盟友 / 工事 / 效果卡都触发不了它。
	## 伤害是**定值 3**，不套 `_spell_dmg()` —— 卡面写死「3 点」，被荧光草 / 魔法塔
	## 抬成 4 点就不是这张卡了（与疾风「不叠符文」同一条纪律的更强版本）。
	if played == null or played.kind != "技能":
		return
	var organs:= 0
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p != null and p.owner == side and p.card.traits.has(ORGAN_TRAIT):
			organs += 1
	if organs <= 0:
		return
	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var cells: Array[Vector2i] = []
	for cell2: Vector2i in state.board:
		var q: Placement = state.unit_at(cell2)
		if q != null and q.owner == foe:
			cells.append(cell2)
	cells.sort()
	var total:= ORGAN_SKILL_DMG * organs
	if cells.is_empty():
		_damage_player(foe, total, "管风琴")
		_log("管风琴：%d 台 × %d 伤 → 场上没有敌人，直击对方 HP %d 点"
				% [organs, ORGAN_SKILL_DMG, total])
		action.emit("organ", {"hits": 0, "dmg": total, "hp": total, "organs": organs,
				"cells": []})
		return
	var hit:= 0
	for cell3 in cells:
		var q2: Placement = state.unit_at(cell3)
		if q2 == null:
			continue
		_hit_unit(q2, total, "管风琴")
		hit += 1
	_log("管风琴：使用「%s」→ %d 个敌人各受 %d 点伤害（%d 台）"
			% [played.card_name, hit, total, organs])
	_destroy_dead()
	action.emit("organ", {"hits": hit, "dmg": total, "organs": organs,
			"cells": cells})


func _dove_trigger(n: int = TURTLE_DOVE_DISCOUNT, source: String = "斑鸠") -> void :
	## 斑鸠 9052「使用后，本回合使用下一个盟友时费用 -1」的**唯一实现口**。
	## ⚠️ 这个减费只作用于**下一个**盟友：`play_from_hand` 里盟友上场时先把
	## `self_next_ally_reduction` 清零，再走本函数 —— 顺序反了就是「永远 -1」。
	state.self_next_ally_reduction = n
	_log("%s：本回合下一个盟友费用 -%d" % [source, n])


func _overload_grant(side: String) -> String :
	## 「过载」（8030，R85，机械之心）：从**牌库**里随机一张「还没有一回合行动两次」的盟友，
	## 给它加上这个特性（**永久**改牌，之后每次抽到它上场都是双动）。
	##
	## 口径（已与用户确认）：
	##   * 候选**只从 `state.deck`（抽牌堆）**里选 —— 与 `_fetch_skill_card`（赤狐）
	##     「从卡组取一张技能牌」同口径。手牌 / 弃牌区里的盟友不参与。
	##   * 选中后**原位替换**：不抽到手上、不改变牌库顺序 → 洗牌序列不变，同种子必然一致。
	##   * 「一回合行动两次」判据 = `CardData.actions >= DOUBLE_ACTION`（**没有**对应 trait）。
	##   * 一个候选都没有（牌库里全是双动盟友 / 没有盟友）→ **效果落空**，不消耗任何额外东西。
	##
	## ⚠️ **必须 `from_dict` 复制成新实例再替换**：卡库里是**共享实例**，直接改
	## `state.deck[i].actions` 会连**卡库**那份一起改 —— 于是本场战斗之后、甚至下一场战斗
	## 抽到那张卡就已经是双动了（等于把「过载」变成永久强化，且跨 run 泄漏）。
	var cand: Array[int] = []
	for i in state.deck.size():
		var c: CardData = state.deck[i]
		if c.kind == "盟友" and c.actions < DOUBLE_ACTION:
			cand.append(i)
	if cand.is_empty():
		_log("过载：牌库里没有「没有一回合行动两次」的盟友，效果落空")
		action.emit("overload", {"card": null, "ok": false})
		return "牌库里没有可改造的盟友"
	var pick: int = cand[rng.randi() % cand.size()]
	var before: CardData = state.deck[pick]
	var up := CardData.from_dict(before.to_dict())
	up.actions = DOUBLE_ACTION
	# R91 字段系统：双动 = 字段「疾行」→ 卡面 / 战场 / 悬停自动显示，
	# **不需要**为「被过载改过的牌」单独写一套文案。
	if not up.has_affix(AFFIX_SWIFT):
		up.affixes.append(AFFIX_SWIFT)
	state.deck[pick] = up        # 原位替换：牌库顺序不变
	_log("过载：「%s」获得一回合行动两次（牌库里的那张，之后每次抽到都双动）"
			% before.card_name)
	action.emit("overload", {"card": up, "ok": true, "from": before})
	return "%s 现在一回合行动两次" % before.card_name


func discard_cost_of(card: CardData) -> int:
	return HERO_DISCARD if card.id == HERO_CARD_ID else 0


func can_play_from_hand(hand_index: int) -> bool:


	if hand_index < 0 or hand_index >= state.hand.size():
		return false
	var card: CardData = state.hand[hand_index]
	if not can_pay_card(card):
		return false
	if not can_use_card(card):
		return false
	return state.hand.size() - 1 >= discard_cost_of(card)


func play_hero_from_hand(hand_index: int, cell: Vector2i, drop_indexes: Array) -> Placement:




	if hand_index < 0 or hand_index >= state.hand.size():
		return null
	var card: CardData = state.hand[hand_index]
	var need:= discard_cost_of(card)
	if need <= 0:
		return play_from_hand(hand_index, cell)
	if drop_indexes.size() != need or not can_pay_card(card):
		return null
	var idxs: Array[int] = []
	for d in drop_indexes:
		var di:= int(d)
		if di == hand_index or di < 0 or di >= state.hand.size():
			return null
		idxs.append(di)
	idxs.sort()
	idxs.reverse()
	var drops: Array[CardData] = []
	for di: int in idxs:
		drops.append(state.hand[di])
		state.hand.remove_at(di)
	state.discard.append_array(drops)
	var names: Array[String] = []
	for c: CardData in drops:
		names.append(c.card_name)
	_log("英雄的代价：丢弃 %d 张手牌（%s）" % [drops.size(), ", ".join(names)])
	action.emit("hero_cost", {"count": drops.size(), "names": names, "card": card})
	return play_from_hand(state.hand.find(card), cell)


func spell_needs_target(card: CardData) -> bool:
	return card.needs_target()


## ── 蓄力（9085）── 本方「下一张技能多结算几次」的待用层数（按阵营记账）。
## 层数在 _charge_add 里叠、在 _charge_take 里一次取空（用掉即清）。
func _charge_add(side: String) -> void:
	var n: int = int(_charge.get(side, 0)) + 1
	_charge[side] = n
	_log("蓄力（%s）：下一张技能将生效 %d 次" % [
			"我方" if side == SIDE_SELF else "敌方", n + 1])
	action.emit("charge", {"side": side, "count": n})


func charge_count(side:= SIDE_SELF) -> int:
	## 蓄力待用层数（0 = 没有）；该方下一张技能的结算次数 = 1 + 层数。UI 用。
	return int(_charge.get(side, 0))


func max_energy() -> int:
	## 我方本回合的**满费**（费用条 X/Y 里的 Y，R391 用户口径）。
	## 只把「**每个回合都会给**」的那部分算进上限：
	##   道具 —— 鸭语耳环 6015 / 兼修 6033（各 +1，`_begin_turn` 里无条件发放）；
	##   效果卡 —— 无尽黑暗 9114（每回合弃 1 张换 2 费）。
	## **只在特定回合 / 特定条件**给的**不算** —— 它们是「这一回合多出来的」，不是
	## 「每回合都有」，写进分母会让 Y 每回合乱跳：
	##   鸭翼（第 3 回合 +3）/ 冰淇淋（第 1 回合 +2）/ 勇气徽章（精英·Boss 首回合 +1）/
	##   水晶骰子（前 X 回合 +1）/ 活力转移（上回合结转）/ 鸭之低语（随机 1/3）/
	##   雕像（每用 10 张牌回 1）/ 契约签订者等「一次性回费」。
	# R773 呼唤：本场战斗内每回合 +N 也是「每回合都给」→ 必须进分母
	# （不进的话费用条显示 5/5，实际却能用 6 点）。
	return FieldState.ENERGY_PER_TURN + permanent_energy_bonus() + _battle_energy_bonus


func permanent_energy_bonus() -> int:
	## 「每个回合都给」的费用加成合计（= 满费上限相对基础值 5 的增量）。
	## ⚠️ 以后再加「每回合 +N 费」的道具 / 效果卡，**必须**在这里登记 ——
	##    否则费用条的分母会少算（显示 5/5，实际却能用 7 点）。
	var n := 0
	if self_relics.has(EARRING_RELIC_ID):
		n += 1
	if self_relics.has(VERSATILE_RELIC_ID):
		n += 1
	if _zone_has(state.effects, ENDLESS_DARK_TRAIT):
		n += ENDLESS_DARK_ENERGY
	return n


func _charge_take(side: String) -> int:
	## 取走并清空该方的蓄力 → 返回这次技能该结算几次（1 = 没蓄力）。
	## 必须在 _run_spell_effect **之前**调用：蓄力是结算时才上层的，不会把自己翻倍。
	var n: int = int(_charge.get(side, 0))
	_charge[side] = 0
	return 1 + n


func _charge_spell(side: String) -> String:
	## 蓄力（9085）本身：只上一层「下一张技能多结算一次」，没有即时效果。
	_charge_add(side)
	return "下一张技能生效 %d 次" % (1 + int(_charge.get(side, 0)))


func _spell_card_gone(card: CardData, log_text := "") -> bool:
	## R211：「次元」技能卡打完之后的**唯一去向口**。
	##   * 带「次元」字段的**技能卡** → **消失**：`void_count += 1` + `void_cards.append`，
	##     **不进弃牌区**（本场对战不再出现）；
	##   * 其余技能卡 → 照常进弃牌区。
	## 以前这条规则是**按卡 id 硬编码**的（鲸鱼之怒 9050 / 拒绝命运 9098 / 警觉 9109 各写一遍），
	## 加一张次元技能卡就得记得再写一遍 —— 填充 9146（R211）加词条时就差点漏掉行为。
	## 现在判据只读字段，`use_spell` / `cast_reload` 等所有入口共用这一个口。
	## 两个**必须在外面**的例外（见 `use_spell` 尾段）：
	##   * 9102 回响 —— 用后**返回手卡**（循环牌，不是次元牌）；
	##   * 9097 预判 —— pending 期间要留在**弃牌区**做候选池标记，玩家选完由
	##     `foresight_pick_card()` 把自己搬进消耗区。
	## R213：8053 超越极限原先「卡面带次元却进弃牌区」（R99 起文档与实现不一致）已并入本口。
	## R239：**判据不再限定卡种** —— 只认「次元」字段。诅咒「破绽」（9154，`use_curse`）
	## 也要「打出后消失」，它走的就是这里；以后任何卡种要「用后消失」，写上次元即生效。
	_scroll_try_copy(card)   # R806 法术卷轴：本场第一次用技能卡 → 带次元的复制进手牌
	if card != null and card.has_affix(AFFIX_DIMENSION):
		state.void_count += 1
		state.void_cards.append(card)
		if log_text != "":
			_log(log_text)
		else:
			_log("%s：使用后消失（不进弃牌区，本场不再出现）" % card.card_name)
		return true
	if card != null:
		state.discard.append(card)
	return false


func _scroll_try_copy(card: CardData) -> void:
	## R806 法术卷轴（6080，一般档）：每场战斗**第一次用技能卡**时，把那张卡带「次元」的
	## 复制加进手牌。
	## ⚠️ 必须限定 `kind == "技能"`：`_spell_card_gone()` 也收诅咒（破绽 9154），不判卡种
	##    的话随手打个诅咒就把本场唯一一次的额度花掉了。
	## ⚠️ 复制品必须是**独立实例**（`_new_own_card` + 数组 duplicate）：卡库 / 牌库放的全是
	##    共享实例，直接把原对象塞进手牌 = 给牌库里所有同名卡加「次元」。
	## ⚠️ **额度先扣、再发卡**：手牌满时复制品走消耗区，这次额度照样算用掉 —— 否则玩家
	##    可以靠「满手牌打技能卡」把额度一直留到后面。
	## ⚠️ 手牌满 → 直接进**消耗区**，不走 `_grant_to_hand()` 的弃牌区：带「次元」的卡进了
	##    弃牌区会被整堆洗回牌库，等于凭空变出一张永久卡（与次元语义相反）。
	if card == null or card.kind != "技能" or _scroll_used:
		return
	if not RunState.has_relic(SCROLL_RELIC_ID):
		return
	_scroll_used = true
	var copy := _new_own_card(card)
	if copy == null:
		return
	copy.traits = (card.traits as Array).duplicate()
	copy.affixes = (card.affixes as Array).duplicate()
	RunState.strip_enchant(copy)       # R624 口径：复制品不继承商店附魔
	copy.add_affix(AFFIX_DIMENSION)
	if state.hand_full():
		state.void_count += 1
		state.void_cards.append(copy)
		_log("法术卷轴：手牌已满（%d 张）→ 「%s」的次元复制直接消失" % [
				FieldState.HAND_LIMIT, copy.card_name])
		action.emit("hand_burn", {"card": copy, "seq": 0, "to": "void",
				"limit": FieldState.HAND_LIMIT, "hand": state.hand.size(),
				"source": "法术卷轴"})
		return
	_grant_to_hand(copy, "法术卷轴")
	_log("法术卷轴：%s 的次元复制加入手牌" % card.card_name)


func use_spell(hand_index: int, target = null, free_cast := false) -> String:
	## R810：同 `play_from_hand` —— 薄壳 + 缺陷时钟判定（技能卡也算「打出的第 N 张牌」）。
	## R1053：滚球（9301）是**场地卡**但走选列目标 —— 在这里分流到 `_cast_roll_ball()`：
	##   界面点击 / 拖拽、联机回放、自动出牌（鸭语耳环）全从 use_spell 进来，分流一处不漏。
	##   刻意**不进** `_use_spell_body()`：那边记技能次数 / 走 `_spell_card_gone()` 送弃牌区，
	##   而滚球用掉之后是「变成场上的球」，要等被拾起才回手。
	var is_rb := hand_index >= 0 and hand_index < state.hand.size() \
			and state.hand[hand_index] != null \
			and state.hand[hand_index].id == ROLL_BALL_ID \
			and state.hand[hand_index].is_field()
	var out: String
	if is_rb:
		out = _cast_roll_ball(hand_index, target, free_cast)
	else:
		out = _use_spell_body(hand_index, target, free_cast)
	_clock_maybe_switch()
	return out


func _roll_ball_target(col: int, side: String = SIDE_SELF) -> Vector2i:
	## R1053 滚球：「这一列的第一个敌人」= 从**我方视角**朝对方半场逐行找，遇到的第一个敌方单位。
	## 盘面行 0..5、我方在下（3..5），所以从 row 5 往 0 扫、第一个 owner != side 的单位格子；
	## 与激光巨炮 `_laser_column_target()` 的「第一个」（不是「最近」）同一口径。
	## 整列没有敌人 → Vector2i(-1, -1)。
	var foe := SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var row := FieldState.BOARD_ROWS - 1
	while row >= 0:
		var c := Vector2i(row, col)
		var q: Placement = state.unit_at(c)
		if q != null and q.owner == foe:
			return c
		row -= 1
	return Vector2i(-1, -1)


func roll_ball_cells(side: String = SIDE_SELF) -> Array[Vector2i]:
	## R1053 滚球：可选的「列」→ 整列 6 格（界面高亮 / 点选 / 自动出牌共用）。
	## 只收**这一列有第一个敌人**的列：空列打不出伤害，不该亮成合法目标。
	var out: Array[Vector2i] = []
	for col in FieldState.BOARD_COLS:
		if _roll_ball_target(col, side).x < 0:
			continue
		for row in FieldState.BOARD_ROWS:
			out.append(Vector2i(row, col))
	return out


func _cast_roll_ball(hand_index: int, target = null, free_cast := false) -> String:
	## R1053 滚球（9301）完整结算：只选列 → 第一个敌人 14 伤 → 掉落到目标下方一格生成场地。
	##   * `target` 只读**列**：Vector2i 取 `.y`（点该列任意一格都算选这一列）；也收 int 列号。
	##   * 伤害走 `_op_deal_damage()`（减伤 / 护盾 / 易伤 / 反伤链照常；可致死并由其收尾）。
	##   * 落点 = `(hit.x + 1, hit.y)`（「目标下方一格」）。越界（目标已在最下行）→ 不生成场地。
	##   * 手牌在结算前 `remove_at`：这张卡不进弃牌区，它变成了场上的球（`set_field` 存副本）。
	if _assemble_busy():
		return "请先完成组合"
	if hand_index < 0 or hand_index >= state.hand.size():
		return "（手牌序号无效）"
	var card: CardData = state.hand[hand_index]
	if card == null or card.id != ROLL_BALL_ID:
		return "（这张卡不是滚球）"
	if card.unplayable:
		return "%s：这张卡不能打出" % card.card_name
	var cap_msg := _play_cap_blocked()
	if cap_msg != "":
		return cap_msg
	var col := -1
	if target is Vector2i:
		col = target.y
	elif target is int or target is float:
		col = int(target)
	if col < 0 or col >= FieldState.BOARD_COLS:
		return "滚球：请选择一列（点击某一列任意一格）"
	var hit_cell := _roll_ball_target(col, SIDE_SELF)
	if hit_cell.x < 0:
		return "滚球：第 %d 列没有敌人，请选有敌人的一列" % (col + 1)
	if not free_cast:
		if not can_pay_card(card):
			return "费用不足（需要 %d，当前 %d）" % [cost_of(card), state.energy_of(SIDE_SELF)]
		_pay(card)
	state.hand.remove_at(hand_index)
	var hit_p: Placement = state.unit_at(hit_cell)
	var hit_name: String = hit_p.card.card_name if hit_p != null else "?"
	var detail := _op_deal_damage(SIDE_SELF, ROLL_BALL_DMG, hit_cell)
	# 伤害结算可能已触发胜负（全员阵亡）→ 结束后不再往盘上放球。
	if over:
		_on_turn_first_play(SIDE_SELF, card)
		_note_card_played(SIDE_SELF, card)
		_log("滚球：对 %s 造成 %d 点伤害（%s）" % [hit_name, ROLL_BALL_DMG, detail])
		return "对 %s 造成 %d 点伤害" % [hit_name, ROLL_BALL_DMG]
	var drop_cell := Vector2i(hit_cell.x + 1, hit_cell.y)
	var dropped := false
	var old_f: CardData = null
	if drop_cell.x >= 0 and drop_cell.x < FieldState.BOARD_ROWS:
		old_f = state.set_field(card, drop_cell, SIDE_SELF)
		dropped = true
		if old_f != null:
			_log("场地覆盖：%s 被新的 %s 顶掉" % [old_f.card_name, card.card_name])
		_log("滚球：第 %d 列第一个敌人 %s @ %s 受到 %d 点伤害（%s）→ 掉落到 %s" % [
				col + 1, hit_name, str(hit_cell), ROLL_BALL_DMG, detail, str(drop_cell)])
		action.emit("field_place", {"cell": drop_cell, "card": card,
				"replaced": old_f != null, "side": SIDE_SELF})
		action.emit("roll_ball_drop", {"from": hit_cell, "to": drop_cell,
				"card": card, "damage": ROLL_BALL_DMG, "side": SIDE_SELF})
	else:
		_log("滚球：%s 已在最下行，没有更下方一格 → 没有生成场地" % hit_name)
	_on_turn_first_play(SIDE_SELF, card)
	_note_card_played(SIDE_SELF, card)
	if not dropped:
		return "对 %s 造成 %d 点伤害（下方没有格子，未生成场地）" % [hit_name, ROLL_BALL_DMG]
	return "第 %d 列：%s 受到 %d 点伤害 → 滚球掉落到 %s" % [
			col + 1, hit_name, ROLL_BALL_DMG, str(drop_cell)]


func _roll_ball_pickup(cell: Vector2i, how: String, at_turn_end := false) -> bool:
	## R1053 滚球场地被**友方单位拾起**的唯一口（`how` = "使用" / "移动" / "回合结束"）。
	##   * 摘场地走 `clear_field()`（唯一擦除口）；
	##   * 回手的必须是**独立副本**（`_new_own_card`）：场上是 `set_field` 存的副本，直接复用
	##     会让下一次 set_field 与手牌共用对象；
	##   * **费用 -1**（`ROLL_BALL_COST_CUT`，下限 0）直接烤进副本的 `cost`（同轻量化 8068 的
	##     永久减费口径：本场战斗有效，弃回牌库再抽到仍带着；每次被拾起继续累减）；
	##   * 回手走 `_grant_to_hand()`（唯一口：手牌满 → 进弃牌区，不会蒸发）；
	##   * 回合结束触发（`at_turn_end = true`）：`_field_owner_tick()` 在 `discard_hand()` **之前**，
	##     所以卡先回手、随后被回合结束的弃手牌一步送进弃牌区（用户口径「回合结束则在手卡丢弃后」）。
	if cell.x < 0 or cell.x >= FieldState.BOARD_ROWS or cell.y < 0 or cell.y >= FieldState.BOARD_COLS:
		return false
	var f: CardData = state.field_at(cell)
	if f == null or f.id != ROLL_BALL_ID:
		return false
	state.clear_field(cell)
	var back := _new_own_card(f)
	back.traits = (back.traits as Array).duplicate()
	var cost_before: int = back.cost
	back.cost = maxi(0, back.cost - ROLL_BALL_COST_CUT)
	var granted: bool = _grant_to_hand(back, "滚球")
	_log("滚球：被友方单位「%s」拾起 → 回到手卡（费用 %d → %d）%s" % [
			how, cost_before, back.cost,
			"" if granted else "，手牌已满 → 进弃牌区"])
	action.emit("roll_ball_pickup", {"cell": cell, "card": back, "how": how,
			"cost": back.cost, "to_hand": granted, "at_turn_end": at_turn_end})
	return true


func _use_spell_body(hand_index: int, target = null, free_cast := false) -> String:
	if _assemble_busy():
		return "请先完成组合"
	# R373：不能打出的诅咒（麻痹 9185）—— 引擎侧兜底（UI 走 `can_use_card` 置灰）。
	if hand_index >= 0 and hand_index < state.hand.size() \
			and state.hand[hand_index] != null and state.hand[hand_index].unplayable:
		return "%s：这张卡不能打出" % state.hand[hand_index].card_name
	# R887 残像：未激活（进手牌后没见过技能卡）—— 给一句说人话的提示，
	# 别让玩家读到「不能打出」却不知道为什么（界面点击路径走同一句口径）。
	if hand_index >= 0 and hand_index < state.hand.size() \
			and state.hand[hand_index] != null and state.hand[hand_index].afterimage \
			and not state.hand[hand_index].afterimage_armed:
		return "残像：它进入手牌后你还没有使用过技能卡，暂时不能打出"
	# 选牌 pending 期间**不许再出别的牌** —— 否则玩家可以在选牌过程中把目标那张
	# 顺手打掉，下标就失效了。界面本身会拦点击（选卡页是模态的），这里是给联机 /
	# 回放路径兜底。（R209：`sys_upgrade_pending` 已删，手牌目标改由选卡页驱动。）
	if regret_pending:
		return "懊悔：请先从弃牌区选择一张其他职业卡"
	if overhaul_pending:
		return "返修：请先从弃牌区选择一张盟友或工事"
	# R271：手卡变化面板（创意 / 量产型代达罗斯）pending 期间同样不许出别的牌 ——
	# 否则玩家能在选牌过程中把目标那张打掉，业务下标就失效了。
	if creation_pending:
		return "创意：请先选一张手卡让它变成随机可改造卡"
	if cannonize_pending:
		return "量产型代达罗斯：请先选一张手卡让它变成聚能炮击"
	if surprise_pending:
		return "惊喜运单：请先从卡组选一张卡"
	if paint_pending:
		return "涂装：请先在场上选一个友方单位"
	if recruit_pending:
		return "招募：请先从这三个其他职业的盟友里选一张"

	var card:= state.hand[hand_index]
	var cap_msg:= _play_cap_blocked()
	if cap_msg != "":
		return cap_msg
	if card.id == NIGHT_WALK_ID and state.self_card_plays >= NIGHT_WALK_MAX:
		return "夜行：本回合已使用 %d 张卡（含本卡上限 %d 张）" % [state.self_card_plays, NIGHT_WALK_MAX]
	# 潜入（9100）：**两段式**技能，唯一入口是 cast_infiltrate(手牌序号, 盟友格, 目的格)。
	# R76 守卫：单段入口没有「目的格」这个信息，原来会一路走到 _infiltrate_auto_cell()
	# 自己挑落点（= 己方半场第一个空格 = 前排左边）→ 表现为「卡片自己跑到前排左边」。
	# 和回旋斩一样**在付费之前拦截**，否则拒绝时卡已经被扣掉、手牌也少了一张。
	if card.id == INFILTRATE_ID:
		return "潜入：先点一个己方盟友，再点目的格"
	# 系统升级（8039，R90）：**两段式**技能 —— 目标在**手牌**里（不是棋盘），
	# 所以走独立入口 `cast_sys_upgrade(手牌序号, 目标手牌序号)`。
	# 同样在**付费之前**拦截：否则玩家点了牌发现「手牌里没有可选的盟友」时，
	# 费用已经扣了、卡也已经从手牌里拿走了。
	if card.id == SYS_UPGRADE_ID:
		return "系统升级：先点手牌里的一张盟友或工事"
	# 轻量化（8068，R269）：同样是**两段式**、目标在**手牌**里 → 走 `cast_lighten()`。
	if card.id == HAND_LIGHTEN_ID:
		return "轻量化：先点手牌里的一张盟友"
	# 回收（8064，R198）：**两段式**技能 —— 目标在**手牌**里且**不限种类**
	# （换卡式回收，技能/场地卡也能当目标），走独立入口
	# `cast_recycle(手牌序号, 目标手牌序号)`。同样在**付费之前**拦截。
	if card.id == RECYCLE_ID:
		return "回收：先点手牌里的一张卡"
	# 填充（9146，R202）：**两段式**技能 —— 目标在**手牌**里且不限种类。
	# R205：UI 侧改成弹全屏选卡页（`battle_scene._sync_pick` 的 "reload" 档），
	# 这里仍是单段入口的拦截文案（自动出牌 / 联机误用直接打回）。
	if card.id == RELOAD_ID:
		return "填充：在选卡页里点一张手牌"
	# 双向传送（8061，R102）：**两段式**技能 —— 要选**两个**单位，单段入口没有
	# 第二个目标的信息。必须在**付费之前**拦截，否则玩家发现场上不足两个单位时
	# 费用已经扣了、卡也已经从手牌里拿走了。
	if card.id == SWAP_UNITS_ID:
		return "双向传送：先点第一个单位，再点第二个单位（右键取消）"
	# 合体（9167，R298）：UI 走 `cast_merge()` 两段式（先场上目标、再卡组素体面板）。
	# 单段入口没有目标时**绝不能**往里走 —— 否则会先扣费、把卡从手牌吃掉，才回一句
	# 「需要指定目标」，白丢 1 费 + 一张史诗牌（与潜入 / 双向传送同一条纪律）。
	if card.id == MERGE_ID and not (target is Vector2i):
		return "合体：先点一个自己的盟友或工事"
	# 回旋斩（9096）：本回合使用 4 张以上其他卡后才能使用（付费用之前拦截）。
	if card.id == WHIRL_BLADE_ID and state.self_card_plays < WHIRL_BLADE_NEED:
		return "回旋斩：本回合还需先使用 %d 张其他卡（已用 %d）" % [
				WHIRL_BLADE_NEED - state.self_card_plays, state.self_card_plays]
	# 流星雨（9083）：X = 扣费前剩余的**全部费用**（_pay 会把它一次清零）→ 先抓再付。
	_x_spell_value = _drill_x(maxi(0, state.energy_of(SIDE_SELF))) if card.x_cost else 0
	# R288：`free_cast` = 失控要塞 9161 凭空生成的技能卡（卡面写「释放」，不向玩家收费）。
	if not free_cast:
		_pay(card)
	state.hand.remove_at(hand_index)
	# 蓄力（9085）：先取走待用层数再结算 —— 蓄力是结算时才上层的，不会把自己翻倍
	var times:= _charge_take(SIDE_SELF)
	# 风元素（9082）：技能结算窗口 —— 窗口内对敌方造成过伤害就记一笔（手卡里本卡 -1 费）
	_spell_active = true
	_spell_hit_enemy = false
	_spell_dmg_hits = 0
	# R315 爆米花（6046）：记「本回合有没有以敌人 / 敌人所在的格子为目标使用技能」。
	# 放在**结算之前**、蓄力循环之外：蓄力重放同一张卡不会改变「目标是不是敌人」这件事。
	# ⚠️ 只认 `use_spell`（我方的技能卡）—— `remote_spell` 是敌方，与这件道具无关。
	if target is Vector2i:
		var pc_t: Placement = state.unit_at(target)
		if pc_t != null and pc_t.owner != SIDE_SELF:
			_popcorn_quiet = false
	# R990（体检 P1-1）：先拍一张「结算前手牌」的对象快照 → 出牌收尾的残像 tick
	# 只激活**早就在手里**的残像。技能效果自己加进手的残像（彩虹诗 9269 摇到残像 9290）
	# 此前会被同一张卡的收尾当场变成它自己的副本：第 3 个职业丢失、-1 减费挂在旧对象上。
	# 这也正是 11111 行那条店长口径（「进手后没见过技能卡不能变形」）在「效果加牌」上的缺口。
	_afterimage_pre_hand.clear()
	for hc: CardData in state.hand:
		if hc != null:
			_afterimage_pre_hand[hc] = true
	_afterimage_pre_hand_valid = true
	var detail:= _run_spell_multi(card, target, SIDE_SELF, times)
	if times > 1:
		detail = "蓄力 ×%d → %s" % [times, detail]
	_spell_active = false
	if _spell_hit_enemy and _void_lord_owned(SIDE_SELF):
		# 修复（实机体验 R46 后）：没有风元素时不再空转计数/打日志/发事件
		# （此前对手牌里没有本卡的玩家也会一直弹「风元素：…」状态栏文本）。
		state.void_dmg_spells += 1
		_log("风元素：本次对战中第 %d 次用技能对敌方造成伤害 → 手卡里的本卡费用 -%d" % [
			state.void_dmg_spells, state.void_dmg_spells * VOID_LORD_DMG_DISCOUNT])
		action.emit("void_lord", {"count": state.void_dmg_spells,
			"discount": state.void_dmg_spells * VOID_LORD_DMG_DISCOUNT})
	# 技能用完才计数：_spell_dmg 里的「每回合第一张技能」判定因此仍是 0 → 当回合首张吃到加成
	state.self_skill_plays += 1
	_spell_play_tick()
	_on_turn_first_play(SIDE_SELF, card)
	_note_card_played(SIDE_SELF, card)
	# R213：技能卡去向**统一按字段**判，不再罗列卡 id —— `_spell_card_gone` 读「次元」，
	# 带它的技能卡打完即消失（进消耗区），其余照常进弃牌区。这样 R211 之后新加的次元卡
	# （填充 9146、超越极限 8053）都不必回来补分支；8053 也因此与卡面一致
	# （用户口径「超越极限也修复为和其他次元一样」，此前它落到下面的 else 进弃牌区）。
	# 只有两个例外必须留在外面：
	#   * 9097 预判：pending 期间还要待在弃牌区（`foresight_pick_card()` 选完才搬进消耗区）；
	#   * 9102 回响：用后返回手卡（循环牌，不是次元牌）。
	if card.id == FORESIGHT_ID:
		state.discard.append(card)
	elif card.id == ECHO_ID:
		# 回响（9102）：使用后**返回手卡**（循环代价只有费用，下限见 ECHO_MIN_COST）。
		if state.hand_full():
			_log("回响：返回手卡被手牌上限挡下 → 进弃牌区")
			state.discard.append(card)
		else:
			state.hand.append(card)
			_log("回响：使用后返回手卡")
	else:
		_spell_card_gone(card)   # 次元 → 进消耗区；其余 → 进弃牌区
	_log("使用技能 %s → %s" % [card.card_name, detail])
	action.emit("spell", {"card": card, "detail": detail})
	return detail


func use_effect(hand_index: int) -> String:
	## R810：同 `play_from_hand` —— 薄壳 + 缺陷时钟判定（效果卡同样计入张数）。
	var out := _use_effect_body(hand_index)
	_clock_maybe_switch()
	return out


func _use_effect_body(hand_index: int) -> String:
	if _assemble_busy():
		return "请先完成组合"



	var card:= state.hand[hand_index]
	var cap_msg:= _play_cap_blocked()
	if cap_msg != "":
		return cap_msg
	_pay(card)

	state.hand.remove_at(hand_index)
	if not _free_effect_play(card, "启用效果卡"):
		return "致命（已经生效，不叠加）"
	return "%s 生效中" % card.card_name


func _free_effect_play(card: CardData, reason: String) -> bool:
	## **免费把一张效果卡走完整生效路径的唯一口**（R689 抽出来，原先在 use_effect 里手写一份、
	## 记忆药水又复刻一份）。三条调用方：
	##   * `use_effect()` —— 玩家从手牌打出（已 `_pay` + 离手，这里只做生效段）；
	##   * 记忆药水 6067 —— 战斗开始从抽牌库自动打一张；
	##   * 被眷顾者 9249 —— 从抽牌库复制一张打出。
	## 省掉的东西：`_pay` / `hand.remove_at` / 小精灵减费（`self_next_effect_reduction` 归零）。
	## 返回 false = 被「不可叠加」拦下（致命 9226），这张卡没有进效果区。
	## ⚠️ `_on_effect_card_played()` 必须在 `append` **之前** —— 幽深回响靠这个顺序把副本
	##    塞进抽牌库，镜像 / 威慑 / 疾风之力也都按「本张还没入区」结算。
	state.self_next_effect_reduction = 0
	state.self_effect_plays += 1
	_on_effect_card_played(SIDE_SELF, card)
	_on_turn_first_play(SIDE_SELF, card)
	# R504：致命**不可叠加**（用户口径）—— 效果区已经有一张时，第二张不再入区。
	# 与恐惧化身 9230 的「可叠加」正好相对：那张用 `_zone_count()` 按张数叠，这张用 `_zone_has()` 只认有没有。
	# ⚠️ 判在 `append` **之前**：进去了就成两张，界面也会画两张。
	if card.id == FATAL_ID and _zone_has(state.effects, FATAL_TRAIT):
		_log("致命：效果区已经有这一条了，不叠加")
		action.emit("effect_no_stack", {"card": card, "trait": FATAL_TRAIT})
		return false
	state.effects.append(card)
	_note_card_played(SIDE_SELF, card)

	if card.traits.has(STONESKIN_TRAIT):
		_stoneskin_left += maxi(1, card.value)
		_log("石肤：己方 HP 接下来 %d 次伤害变为 1（累计剩余 %d 次）" % [
			maxi(1, card.value), _stoneskin_left])
		action.emit("stoneskin", {"left": _stoneskin_left, "add": maxi(1, card.value)})

	# R1094（店长口径）：鸭窝**去掉**「使用时获得鸭蛋」—— 打出鸭窝本身不再加蛋，
	# 蛋只由「每回合前 X 次使用效果牌」那条产出（`_on_effect_card_played` 里的
	# `nest_n > 0 and plays <= nest_n` 分支）。费用 2 → 3。

	# R581 致命 9226：若无标记，随机标一个格子（引擎排除己方 HP 行，卡面不写这条限定）；
	# R504 恐惧化身 9230：若无标记，仍随机标一个敌人所在格（口径一字未改）。
	if card.id == FATAL_ID:
		_auto_mark_if_none("致命", true)
	if card.id == FEAR_INCARNATE_ID:
		# 恐惧化身本身没有「打出时」的加成（效果常驻效果区），只处理这一条。
		_auto_mark_if_none("恐惧化身")
	# R846 噩兆 9231（用户口径）：使用时若场上没有标记 → 随机标记一个格子。
	# 口径与致命 9226 完全一致（`any_cell = true`：候选是整块棋盘，只排除己方 HP 行）；
	# 已有标记时什么都不做，别挪走玩家/前一张卡放好的那一格。
	if card.id == OMEN_ID:
		_auto_mark_if_none("噩兆", true)
	# R465 折射炮 9211：打出时把一张「聚能炮击」加入手卡（此后每发炮击都会折射）。
	if card.id == REFRACT_CANNON_ID:
		_refract_grant_cannon()
	# R689 生命循环 9150（效果卡）：使用时己方所有盟友获得「次元」+「死亡」。
	if card.id == LIFE_CYCLE_ID:
		_life_cycle_all(SIDE_SELF)
	# R777b 疾风乐章 9270（效果卡）：己方盟友移速 +1；其他职业盟友改为每回合行动两次。
	if card.id == WIND_SONG_ID:
		_wind_song_apply(SIDE_SELF)
	_log("%s：%s（效果区持续生效）" % [reason, card.card_name])

	state.apply_extra_actions(SIDE_SELF)
	action.emit("effect", {"card": card})
	return true


func use_curse(hand_index: int) -> String:
	## R223：打出**诅咒卡**（「疲惫」9149）—— 用户口径「打出无效果」：付费用、离手、
	## 进弃牌区，就这些。
	## R239：去向改走**唯一口 `_spell_card_gone`** —— 带「次元」的诅咒（破绽 9154）
	## 「打出后消失」（进消耗区，本场不再出现），其余诅咒（疲惫 9149）照旧进弃牌区。
	## ⚠️ **不走 use_spell**：不记 `self_skill_plays`（不是技能），也不点亮技能类反应
	##    （风元素记账 / 蓄力 / 回合首张技能加成 / 陨石术的留手折价都不该被一张
	##    无效果诅咒触发）。
	##    「用了一张牌」的通用收尾仍走 `_note_card_played`（终结/回转的 X、幻影斗篷、
	##    疾风、潜影者、不眠……都该把它算成一次出牌）。
	var card := state.hand[hand_index]
	# R373：不能打出的诅咒（麻痹 9185）—— 连「付费用掉它」这条规避手段都不给。
	if card.unplayable:
		return "%s：这张卡不能打出" % card.card_name
	var cap_msg := _play_cap_blocked()
	if cap_msg != "":
		return cap_msg
	_pay(card)
	state.hand.remove_at(hand_index)
	_spell_card_gone(card)   # R239：次元诅咒（破绽）→ 进消耗区；其余 → 进弃牌区
	_note_card_played(SIDE_SELF, card)
	_log("打出诅咒 %s（无效果）" % card.card_name)
	action.emit("curse", {"card": card})
	return "%s：无效果" % card.card_name


func _spell_play_tick() -> void:


	## 一次技能结算完之后，给手牌里「按张记账」的卡记账：
	##   * 陨石术 9077：本次结算**每落地一段伤害**永久 -1（本局一直累加）。
	##     多段技能按**段数**算（龙息 4×5 → 5 段、流星雨 X 颗 → X 段、弹跳飞刀 → 3 段）；
	##     蓄力让同一张技能生效 2 次，两轮的段数一起累加；**不分敌我**（砸到自家单位 /
	##     己方 HP 行照样算）。一段伤害都没有的技能（蓄力 / 魔像术这种纯召唤）不减费。
	##   * 魔像术 9079（R1009）：每回合**第一次**用技能卡 → 本局 -1（记 `card_discount`，
	##     本场战斗内一直累减、不随回合清空）—— 与伤害段数**无关**，
	##     它自己召唤不造成伤害，也照样 -1。
	## ⚠️ 陨石术按 **id** 认，不按「留手」字段：素体 8025 也是留手（回合结束不弃），
	##    但它的卡面没有任何减费条款 —— 按字段认会让它每用一张技能白拿 1 费减免。
	var hits:= _spell_dmg_hits
	for c: CardData in state.hand:
		if c.id == METEOR_ID and hits > 0:
			state.card_discount[c] = int(state.card_discount.get(c, 0)) + hits
		# R1009（店长口径）：「本回合 -1」→「本局 -1」。减费改记实例级 `card_discount`
		#（本场一直累加、回合结束不清 —— 与陨石术 9077 / La 9282 同一条路）。
		# R624 的「一回合只减一次」保留，判据换成 `golem_cut_turn`（按己方回合号幂等）。
		# ⚠️ 别再用 `_turn_discount_taken()` —— 它读的是 turn 表，本卡已不再往里写。
		if c.id == GOLEM_SPELL_ID and not _golem_cut_this_turn(c):
			state.golem_cut_turn[c] = state.self_turn_no
			state.card_discount[c] = int(state.card_discount.get(c, 0)) + 1


func _note_card_played(side: String, played: CardData = null) -> void:
	## 「使用了一张牌」的统一收尾（play_from_hand / use_spell / use_effect 与
	## remote_play / remote_spell 都在最后调它 —— 新增出牌反应只改这一处）：
	##   1) 累加本回合出牌数（终结 9086 / 回转 9089 / 连环戏法 9093 的 X）；
	##   2) 幻影斗篷（6023）：持有方每用一张牌 → 随机敌方单位力量 -1；
	##   3) 疾风（9091 效果）：每用一张牌 → 随机敌人 2 伤（played 排除本卡自己）；
	##   4) 潜影者（8009）：每用一张牌 → 它力量 +1（攻击 / 离场后重置）；
	##   5) 不眠（9101 效果）：结算收尾时手里没牌 → 抽 1 张（0 费卡本回合 +1 费）。
	if side == SIDE_SELF:
		# R887 残像：我方技能卡打出 → 手牌里的残像立刻跟随变化。
		# ⚠️ 必须排在本函数**所有抽牌之前**（末尾还有附魔「抽牌 +1」）——
		#    否则刚抽到的残像会被这张卡顺手激活，等于「进入手牌后没见过技能卡」也能变形。
		_afterimage_tick(played)
	if side == SIDE_SELF:
		state.self_card_plays += 1
		# R541 普罗诺亚之影（9242）：形态判定读「本回合各类卡各打了几张」。
		# 累加口只在这里（play_from_hand / use_spell / use_effect / remote_* 全走本函数）；
		# 清零点在 `_begin_turn()` 的 SIDE_SELF 分支。
		# ⚠️ `played == null` 的收尾（没有具体卡）不记账 —— 那不是「用了一张某一类的卡」。
		if played != null:
			var kind_played: String = played.kind
			state.self_turn_kinds[kind_played] = \
					int(state.self_turn_kinds.get(kind_played, 0)) + 1
		# R523 土元素（9235）：「入场伤害 X = 本场用过的盟友数」读这份计数（R536 起仅它读）。
		# 只认**盟友卡**（工事 / 技能 / 效果都不算）；累加口就这一处，风元素那条留在
		# `_mark_spell_enemy_hit` 的伤害计数里，两者互不干扰。
		if played != null and played.kind == "盟友":
			state.self_ally_plays += 1
		# R346 成就统计：累计「用过多少张牌」—— 按卡 id 与卡类各记一份。
		# 记在这里是因为 `_note_card_played` 是**唯一**出牌收尾口（play_from_hand /
		# use_spell / use_effect / remote_* 全都会走到），别在这四处各写一遍。
		# ⚠️ 只在真局里记（`run_active`）—— 演示 / 单关战斗不该往玩家档案里灌统计。
		if played != null and RunState.run_active:
			ProfileData.bump(ProfileData.K_CARD_PLAY + str(played.id))
			ProfileData.bump(ProfileData.K_KIND_PLAY + played.kind)
	else:
		state.opp_card_plays += 1
	# R271：聚能体系计数 —— 本次对战中我方**使用过几张「聚能炮击」**（9145）。
	# 记账口就这一处：play_from_hand / use_spell / use_effect / remote_* 全都会走到这里。
	# 记在 `played` 上（而不是扫描效果区）：聚能炮击是技能卡，用完就进弃牌区了。
	if played != null and played.id == ENERGY_CANNON_ID and side == SIDE_SELF:
		state.self_cannon_plays += 1
		_log("聚能炮击：本次对战累计使用 %d 张" % state.self_cannon_plays)
	_poem_tick(side, played)
	_phantom_cloak_tick(side)
	_gale_tick(side, played)
	_organ_tick(side, played)
	_lurker_tick(side, played)
	_sleepless_tick(side)
	_wind_fairy_tick(side)
	# R307 雕像（6039）：每使用 10 张牌回复 1 点费用（**跨回合、跨战斗**累计）。
	if side == SIDE_SELF and self_relics.has(STATUE_RELIC_ID):
		RunState.statue_charge += 1
		if RunState.statue_charge >= RunState.STATUE_EVERY:
			RunState.statue_charge -= RunState.STATUE_EVERY
			state.energy += 1
			_log("雕像：累计使用 %d 张牌 → 回复 1 点费用（当前 %d）"
					% [RunState.STATUE_EVERY, state.energy])
	# R987 记账本（6094）：打出一张「**当前**费用 ≥ 3」的卡 → 回复 1 点费用。
	# ⚠️ 判据必须是 `cost_of()` —— 当前费用的唯一口（吃减费 / 加费 / 骰子 / 夜行归零）。
	#    写 `played.cost` 会把被减过费的卡也当成 3 费，等于白送。
	# ⚠️ 放在**出牌收尾口**而不是 `_pay()`：落点被拒 / 付不起的路径根本不进本函数，
	#    也就不存在「退回费用后又白赚这 1 费」。
	# ⚠️ 已知偏差（写下来免得以后当 bug 修）：
	#    * X 费卡（流星雨 9083）此刻 `cost_of` 读的是**扣完后的剩余费用** → 不触发；
	#    * 免费打出（鸭语耳环 / 音乐盒）仍按卡面当前费用判 —— 与「使用」这个动作一致。
	if side == SIDE_SELF and played != null and self_relics.has(LEDGER_RELIC_ID):
		var ledger_cost := cost_of(played, SIDE_SELF)
		if ledger_cost >= LEDGER_MIN_COST:
			state.energy += LEDGER_ENERGY
			_log("记账本：%s 当前费用 %d → 回复 %d 点费用（当前 %d）"
					% [played.card_name, ledger_cost, LEDGER_ENERGY, state.energy])
	# R370 附魔「抽牌 +1」：带这个附魔的卡**打出后抽 1 张**。
	# 放在收尾口最末：这张卡的所有结算都已完成（手牌早已离手，抽到的卡不会顶掉自己）。
	# ⚠️ 抽牌一律走 `_draw_many()` 唯一口 —— 手牌满时 burn 进弃牌区，不会悄悄吞掉。
	if side == SIDE_SELF and played != null and played.enchant == ENCHANT_DRAW:
		var ed_n := _draw_many(1)
		_log("附魔「抽牌 +1」：打出 %s 后抽 %d 张" % [played.card_name, ed_n])
	# R1093：附魔「费用 -1」本场已打出的视觉标记 —— 减费是永久烤进 cost 的，这里不碰数值，
	# 只把 `costdown_used` 置位，卡面附魔图标据此变灰（见 `CardFace._draw_enchant_mark`）。
	# ⚠️ 只认我方（敌方卡不存在商店附魔）；`played` 已经是独立副本（own_copy），
	#    置位会跟着这个实例在弃牌→牌库→再抽回的整场循环里保持。
	if side == SIDE_SELF and played != null and played.enchant == ENCHANT_COSTDOWN:
		played.costdown_used = true
	# R458 咒缚（6058）：「第一张卡 -3 费」在这里**兑现成账** —— 额度用掉就完事。
	# R756：那张卡**不再涨价**（代价已改成签契约时塞进卡组的一张「代偿」），这里不记账。
	# ⚠️ 只看 `state.curse_free`，**不判** `turn_number == 1`：额度跨回合有效，
	#    这正是与烟斗（首回合限定）的区别。
	# ⚠️ X 费卡（流星雨 9083）不消耗减费额度：`cost_of` 对它提前 return 剩余费用，
	#    根本走不到减 3 那一段 → 额度原样留给下一张普通卡，两边口径一致。
	if side == SIDE_SELF and played != null and state.curse_free and not played.x_cost:
		state.curse_free = false
		_log("咒缚：第一张卡「%s」费用 -%d" % [played.card_name, CURSE_DISCOUNT])


	var assembly_plays: int = state.self_card_plays if side == SIDE_SELF else state.opp_card_plays
	if played != null and assembly_plays == 1:
		_assemble_tick(side, "turn_first_play")
	# R810 缺陷时钟（6084）：**每场战斗**打出第 DEFECT_CLOCK_AT 张牌时触发（一场只触发一次）。
	# 计数记在引擎上 → 每个新 GameEngine = 一场新战斗，自然复位；不跨战斗、不进存档。
	# ⚠️ 这里只**置待办**，真正的换回合交给 `_clock_maybe_switch()`（理由见那里的说明）。
	if side == SIDE_SELF and played != null and self_relics.has(DEFECT_CLOCK_ID):
		# R832：计数**到 DEFECT_CLOCK_AT 就停** —— 这一场已经白赚过一次，再数没有意义。
		# ⚠️ 原先是无条件 `+= 1`、只靠 `== 12` 去重：谁把判据改成 `>=`（很自然的「更稳妥」
		#    改法）就会变成**每打一张都换回合**，一场战斗里玩家能无限白赚。封顶后两种写法都安全。
		if _clock_plays < DEFECT_CLOCK_AT:
			_clock_plays += 1
			if _clock_plays == DEFECT_CLOCK_AT:
				_clock_pending = true
				_log("缺陷时钟：本场已打出第 %d 张牌，本卡结算完后结束回合" % DEFECT_CLOCK_AT)

# ── R887 残像（9290）：手卡变化 ────────────────────────────────────────
# 设计要点（别改成「打出时再解析身份」）：残像变形时是**把那张手牌实例整个换掉**，
# 换成目标技能卡的独立副本。这样费用 / 文字 / 美术 / needs_target / 两段式入口
# （cast_sys_upgrade / cast_merge …）/ X 费 / 次元去向 / 留手 / 回响回手…全都天然正确，
# 界面也不需要学「这张牌其实是什么」——它拿到的 CardData 本来就是那张卡。

func afterimage_shown(card: CardData) -> CardData:
	## 这张卡**此刻该被当成什么**：残像 → 上一张技能卡；其余卡 → 它自己。
	## 目前手牌里已经换过实例了，所以这个口只给「还没换实例的场合」兜底
	## （读档 / 联机重放 / 测试直接塞一张本体进手牌），别在结算里依赖它。
	if card == null or not card.afterimage:
		return card
	if not card.afterimage_armed or state.last_skill_card == null:
		return card
	return state.last_skill_card


func _afterimage_form(proto: CardData) -> CardData:
	## 造一张「残像的变形形态」= 目标技能卡的独立副本 + 残像标记。
	## `own_copy` 由 `_new_own_card` 打上 → 洗回牌库再抽出来不会重复复制。
	var g := _new_own_card(proto)
	if g == null:
		return null
	g.afterimage = true
	g.afterimage_armed = true
	g.unplayable = false
	return g


func _afterimage_tick(played: CardData) -> void:
	## 我方**打出一张技能卡**之后的唯一收尾（从 `_note_card_played` 的 SIDE_SELF 分支进来）：
	##   1) 记下「上一张技能卡」的干净副本；
	##   2) 手牌里所有残像**激活**并换成它的形态。
	## ⚠️ 必须排在 `_note_card_played` **开头** —— 那个函数末尾还有「附魔抽牌 +1」等抽牌，
	##    若先抽牌再 tick，刚抽到的残像会被这张卡激活，等于「进入手牌后没见过技能卡」
	##    也能变形（店长口径明确否掉了这种读法）。
	## ⚠️ 只动「手牌」：牌库 / 弃牌区里的残像保持原样，抽到手上时由 `_afterimage_sync()` 对齐。
	## ⚠️ R990：只激活「这张技能卡结算**前**就在手里」的残像（读 `_use_spell_body` 拍的快照）。
	##    技能效果自己加进手的残像不算 —— 它进手后还没见过技能卡，由下一次 tick / sync 激活。
	##    换对象一律走 `_migrate_card_state()`：卡没离开手牌，实例级减费 / 免费 / 留手跟着走（R737 / R932）。
	var pre_valid := _afterimage_pre_hand_valid
	var pre := _afterimage_pre_hand
	_afterimage_pre_hand_valid = false
	_afterimage_pre_hand = {}
	if played == null or played.kind != "技能":
		return
	if played.id == AFTERIMAGE_ID:
		return   # 本体打不出去；防御一下，别让「上一张」记成空壳自己
	var proto := CardData.from_dict(played.to_dict())
	proto.afterimage = false
	proto.afterimage_armed = false
	proto.unplayable = false
	proto.own_copy = false
	state.last_skill_card = proto
	var n := 0
	for i in state.hand.size():
		var c: CardData = state.hand[i]
		if c == null or not c.afterimage:
			continue
		if pre_valid and not pre.has(c):
			continue   # R990：本张卡的效果刚加进手的 → 不激活
		if c.id == proto.id and c.afterimage_armed and not c.unplayable:
			continue   # 已经是这个形态：不换对象，免得打断界面对这张卡的引用（拖拽 / 飞入）
		var g := _afterimage_form(proto)
		if g == null:
			continue
		_migrate_card_state(c, g)
		state.hand[i] = g
		n += 1
	if n > 0:
		afterimage_morph_seq += 1
		_log("残像：%d 张手卡变为「%s」" % [n, proto.card_name])
		action.emit("afterimage_morph", {"card": proto, "count": n})


func _afterimage_sync() -> void:
	## 手牌里残像的**状态对齐**（抽牌后 / 回合开始 / 加卡后都调一次）：
	##   * 未激活 → 保持本体形态，`unplayable = true`（费用位画 ×、点它只给一句提示）；
	##   * 已激活 → 形态若与「上一张技能卡」不一致，就地换成那个形态。
	## 判据只看 `afterimage` 标记，不按卡名 / id 硬编码（除本体的 AFTERIMAGE_ID 防御）。
	if state.hand.is_empty():
		return
	var proto := state.last_skill_card
	var n := 0
	for i in state.hand.size():
		var c: CardData = state.hand[i]
		if c == null or not c.afterimage:
			continue
		if not c.afterimage_armed:
			c.unplayable = true
			continue
		if proto == null or proto.id == AFTERIMAGE_ID:
			continue
		if c.id == proto.id and not c.unplayable:
			continue
		var g := _afterimage_form(proto)
		if g == null:
			continue
		_migrate_card_state(c, g)   # R990：换实例必须搬家（与 tick 同口径）
		state.hand[i] = g
		n += 1
	if n > 0:
		afterimage_morph_seq += 1


func _raid_dmg(side: String) -> int:
	## 突袭的伤害基数 = RAID_BASE_DMG + X（X = 本回合该方已使用的卡牌数）。
	## 自身不计入：结算走到这里时它还没经 _note_card_played 记账。
	var plays := state.self_card_plays if side == SIDE_SELF else state.opp_card_plays
	return RAID_BASE_DMG + plays


func _finisher_is_last(side: String) -> bool:
	## 收尾（9104）：「这张卡是你手卡中仅剩的一张」判定。
	## 结算走到这里时本卡**已被移出手牌**（use_spell 先 remove_at 再 _run_spell_effect）
	## → 手牌为空就说明它是最后一张。敌方侧对称：remote_spell 先扣 opp_hand_count。
	if side == SIDE_SELF:
		return state.hand.is_empty()
	return state.opp_hand_count <= 0


func hand_bonus_ready(card: CardData) -> bool:
	## 「这张手牌现在打出去能吃到额外效果吗」——**唯一判定口**（R65）。
	## 战斗界面据此给手卡打**金色高亮**，提醒玩家「这张要现在用」。
	## 只认**卡牌在手上时就能确定**的条件（结算前可知），不给未来抽牌之类的不确定条件亮。
	## 目前覆盖三类（都与各自的结算函数同口径，改机制时两处一起改）：
	##   * 收尾 9104：手卡仅剩它 → 4 伤变FINISHER_LAST_DMG 伤。
	##     注意它结算时本卡已离手，所以这里判「手里只有这一张」。
	##   * 影魔 8007：手卡里有费用为 0 的技能牌 → 每张 +SHADOW_DEMON_HP_PER 生命。
	##   * 大树守卫 9067：效果区非空 → 每张效果卡 +1 力量 +2 生命。
	if card == null:
		return false
	if card.id == FINISHER_ID:
		return state.hand.size() == 1 and state.hand[0] == card
	if card.id == SHADOW_DEMON_ID:
		for c: CardData in state.hand:
			# R521：X 费没有固定费用 → 不算「0 费技能」
			if c.is_spell() and not c.x_cost and cost_of(c) == 0:
				return true
		return false
	if card.id == AETHER_GUARD_ID:
		return not state.effects.is_empty()
	return false


func hand_bonus_text(card: CardData) -> String:
	## 给金色高亮配一句提示（悬停时显示）；没有额外效果返回 ""。
	## 与 hand_bonus_ready 同源，避免两处判定漂移。
	if not hand_bonus_ready(card):
		return ""
	if card.id == FINISHER_ID:
		return "现在打出：%d 伤" % FINISHER_LAST_DMG
	if card.id == SHADOW_DEMON_ID:
		var zero := 0
		for c: CardData in state.hand:
			if c.is_spell() and not c.x_cost and cost_of(c) == 0:
				zero += 1
		return "现在打出：生命 +%d" % (zero * SHADOW_DEMON_HP_PER)
	if card.id == AETHER_GUARD_ID:
		var n: int = mini(state.effects.size(), AETHER_GUARD_CAP)
		return "现在打出：力量 +%d 生命 +%d" % [n, 2 * n]
	return ""


# ══════════════════════════════════════════════════════════════════════════
#  「现在打出会造成多少伤害」（R262 立 · R348 重构为统一口）
# ══════════════════════════════════════════════════════════════════════════
# 为什么必须有一张表：技能卡的 `power` **恒为 0**（伤害写死在各结算分支的常量里），
# 运行时拿不到「这张卡的基础伤害」；而 `_spell_dmg()` 的加成（附魔 +10 / 魔法塔 /
# 荧光草 / 鸭之眼 / 魔力核心 / 回合加成 / 鹿首标本 / lucky7 / 快速符文）会让**每一张**
# 伤害技能偏离卡面，卡面却永远只写基础值 —— 玩家只能心算。
#
# ⚠️ 四条纪律：
#   ① 表里每个值 == 该卡 `effect_text` 里**第一个「N 点伤害」的 N**（R348 断言逐条对，
#      改数值忘了同步就红）。**蓄势 9156 除外**：它的卡面由 `_charge_up_text(card.value)`
#      动态生成，表里记初始值 0。
#   ② 新增伤害技能卡**必须**登记，否则 `spell_now()` 当它不是伤害卡、左栏静默不显示
#      （R348 ① 会拦下来 —— 这正是 R348 之前集中突破 9162 / 收尾 9104 / 暗影狩猎 9107 /
#      聚能炮击 9145 漏显示的根因）。
#   ③ 表里只放**基础值**，加成一律现算 —— 别把「9 + 7 = 16」这种烘焙进来。
#   ④ 本表是**只读数据**，不许在 `_spell_dmg()` 之外被谁改写。
const SPELL_BASE_DMG := {
	# R862：攻击**原型值** = 5（初始卡在 0~10 档的真实数值）。难度 11 起卡组实例
	# 被削到 4（`card_with_mod()`），取值一律走 `spell_base_of()`，别直接查这张表。
	8002: 5,     # 攻击
	9003: 15,    # 火焰箭
	9004: 8,     # 击退（仅在因阻挡未走满 2 格时结算）
	9006: 11,    # 闪电链（每个被连到的单位）
	9007: 20,    # 火球术
	9011: 3,     # 寒冰箭
	9035: 14,    # 协同攻击
	9050: 11,    # 鲸鱼之怒
	9054: 4,     # 龙息（4 × 5 次）
	9077: 40,    # 陨石术
	9083: 8,     # 流星雨（× 剩余费用）
	9272: 7,     # 连斩（× X 次，单体）
	9273: 3,     # 炮火就位（× X 次，全体）
	9084: 14,    # 火墙术（每格；另有 7 点持续伤害）
	9086: 2,     # 终结（2 + 本回合已用张数）
	9087: GOUGE_DMG,          # 连刺（R845：4 → 5）
	9088: STUN_BLOW_DMG,      # 敲晕（R845：3 → 2）
	9090: SNEAK_DMG,          # 偷袭（R845：5 → 4；目标满血 10）
	9093: 4,     # 连环戏法（已用 4 张其他卡 → 10）
	9095: 10,    # 怒涛
	9096: 17,    # 回旋斩
	9102: 2,     # 回响
	9104: 6,     # 收尾（手牌仅剩它 → 22）
	9119: OPENING_MOVE_DMG,   # 起手式（2026-12-11：5 → 4）
	9120: 8,     # 影袭
	9121: SHADOW_STEP_DMG,    # 暗影步（R845：8 → 13）
	9145: 9,     # 聚能炮击（8075 在场 → +7）
	9156: 0,     # 蓄势（吃 card.value，卡面自己会写）
	9160: 5,     # 弹跳飞刀（另有最多 2 个目标，5 → 4 → 3）
	9162: 10,    # 集中突破（+4 × 场上改造层数）
	9163: 10,    # 冲击炮（R369：8 → 10）
	9225: 6,     # 死亡预告（R581 先打再标记，这一下不吃自己新放的标记）
	9227: 14,    # 死神降临（目标被标记 → 20 + 抽 2 张）
	9229: 8,     # 恐惧投射（目标已被标记时才打这 8 点）
	9234: 15,    # 恐惧收割
	9189: 7,     # 独行（7 + 卡内累积；左栏刻意不报数，见 spell_now）
	9169: 10,    # 烈火之剑
	9172: 9,     # 激光扫射
	9205: 22,    # 猎杀（R393，暗影刺客史诗技能；R427 25 → 22；本局永久成长会抬高 value → 预览按 value 取）
	9192: 8,     # 援护炮击（R582，机械之心 2 费稀有；8 伤 + 目标本回合力量 -8）
	# R473 武术大师事件的三张技能（事件专属，不进奖励池；进表才能被左栏认成伤害卡）
	9215: 10,    # 乱打（随机 2 个敌人各 10）
	9216: 22,    # 飞踢（击杀时溢出沿同列传递）
	9217: 16,    # 冲拳（另有其余敌人各 8，不并进这个数）
	9278: 4,     # Re（音符；全体敌人）
	9280: 18,    # Fa（音符；另有其余敌人各 5）
	9281: 6,     # Sol（音符；全体敌人）
	9283: 7,     # Si（音符；随机 7 伤 × 7 次，表登记卡面首个 N）
}

# 卡面**给不出确数**的伤害技能（数字随局势变）→ 即使一点加成都沒有也要报当前值。
# 这张表就是 `spell_now()` 的**分流口**：名单里的走 ① 动态分支（每张都有自己的分支），
# 名单外的（但在 `SPELL_BASE_DMG` 里）走 ② 固定分支，只在真有加成才报。
#
# ⚠️ 9145 聚能炮击**刻意不在名单里**：它的偏离是**条件性**的（只有 8075 在场才 +7），
#    没 8075 时卡面的 9 就是准确值 → 归「没加成不画」的固定口径。但它的加成不走
#    `_spell_dmg()`（是 8075 的专门每回合额度），所以 `spell_now()` 里给它单列了分支。
# ⚠️ 蓄势 9156 也不在名单里：卡面由 `_charge_up_text(card.value)` 实时写出当前伤害，
#    本来就说清楚了；只有附魔这类额外加成才会让它偏离卡面。
const SPELL_DYNAMIC_IDS: Array[int] = [9083, 9086, 9090, 9093, 9104, 9162, 9272, 9273]

# R384：**不给「目标格数字」**的伤害技能 —— `spell_now().dmg` 对它们不是「这一格掉多少」。
#   * 9083 流星雨：随机目标、打 X 颗，dmg 是**总量**；
#   * 9054 龙息：4 点 × 5 次打同一批，每下**分别过减伤链**，总量 ≠ 5 × 单下；
#   * 9160 弹跳飞刀：主目标 5、弹跳 4 / 3，同一张卡对不同格数字不同。
# 这些卡仍享受 AOE 覆盖 / 自伤警告预览，只是不报数字（宁可不说，也不许说错）。
# 9004 击退：8 伤是「没走满 2 格」才触发的条件伤害，目标格上不能预先报 8。
const SPELL_NO_CELL_PREVIEW: Array[int] = [DRAGON_BREATH_ID, METEOR_SHOWER_ID, 9160, 9004, NOTE_SI_ID]


func mass_mnemosyne_bonus_ready(side: String = SIDE_SELF) -> bool:
	## 量产型谟涅摩叙涅 8075 的炮击额度**当前还剩不剩** —— R348 新增的**只读预览口**。
	## ⚠️ 千万别改用 `_mass_mnemosyne_cannon_bonus()`：那是有副作用的**消费口**，
	##    拖牌看一眼详情就会把额度提前烧掉，真打出去反而拿不到 +7（R341 的额度按座记账）。
	## 判据与消费口逐条对齐：只看**场上**我方、本座 `mass_mnemo_turn != turn_total`。
	if side != SIDE_SELF or state.board.is_empty():
		return false
	for p: Placement in state.board.values():
		if p == null or p.card == null or p.owner != SIDE_SELF:
			continue
		if p.card.id == MASS_MNEMOSYNE_ID and p.mass_mnemo_turn != turn_total:
			return true
	return false


static func dmg_expr_text(base: int, dmg: int) -> String:
	## R349：加法型算式的**唯一写法**（`10＋8` / `10－2`）。相等返回 "" ——
	## 卡面写的就是这个数，界面不必再啰嗦（R262 定下的口径）。
	## 注意「条件档位型」不走这里（收尾 6→22 是「改为」不是「加」），它们 expr 直接给 ""。
	if dmg == base:
		return ""
	if dmg > base:
		return "%d＋%d" % [base, dmg - base]
	return "%d－%d" % [base, base - dmg]


static func spell_base_of(card: CardData) -> int:
	## R862：**卡面写着的那个伤害基数** —— 技能伤害取数的唯一口（预览 / 左栏 / 结算 / 献祭）。
	## 与 `SPELL_BASE_DMG` 只差一类：**实例值卡**——
	##   * 攻击 8002：难度 11 起 `value` 被削到 4（卡组副本），原型值仍是 5；
	##   * 蓄势 9156 / 猎杀 9205：`value` 随本局成长变化，表里只有初始值。
	## ⚠️ **不含任何加成**（附魔 / 魔法塔 / 荧光草 / 回合加成…）—— 那些由 `_spell_dmg()` 叠。
	## ⚠️ 本函数**只读**。
	if card == null:
		return 0
	if card.id == STARTER_ATTACK_ID or card.id == CHARGE_UP_ID or card.id == SLAY_ID:
		if card.value > 0:
			return card.value
	if SPELL_BASE_DMG.has(card.id):
		return maxi(0, int(SPELL_BASE_DMG[card.id]))
	return 0


static func spell_first_hit(card: CardData) -> int:
	## R458（用户口径）：「**这张伤害技能卡的第一段伤害**」—— 契约核心的献祭数值唯一口。
	## 为什么必须集中一口：
	##   · `SPELL_BASE_DMG` 的登记口径就是「effect_text 里**第一个**「N 点伤害」的 N」
	##     （R348 逐条断言），所以它就是「第一段」的权威表；
	##   · 但少数卡的伤害是**实例值**（蓄势 9156 的 `card.value` / 猎杀 9205 的本局成长），
	##     表里只有初始值 —— 必须读卡本身；
	##   · 另有一批卡的第一段带后缀（集中突破 9162 / 冲击炮 9163 的 `**10**` 加粗、
	##     终结 9086 的 `2+X`、流星雨 9083 的「重复 X 次」、弹跳飞刀 9160 的「每次减 1」），
	##     表里记的同样是第一段 —— 从文本正则抠数会把这些全抠错，所以只认表。
	## ⚠️ 只认**技能**卡：盟友 / 工事 / 场地 / 效果的 `power` 是攻击力，不是「段伤」。
	## ⚠️ **不含任何加成**（附魔 / 魔法塔 / 荧光草 / 回合加成…）：献祭搬的是「这张卡
	##    自己写着的那个数」，搬一个带加成的瞬时值没有意义。
	## ⚠️ 本函数**只读**。
	if card == null or card.kind != "技能":
		return 0
	if not SPELL_BASE_DMG.has(card.id):
		return 0
	return spell_base_of(card)


func enter_damage_now(card: CardData) -> Dictionary:
	## R706（店长口径）：**入场效果里的伤害**也要像技能那样报「现在打出会是多少」——
	## 土元素写的是 `3X`，不落到具体数就永远读不出这一掌几点。
	## 与 `spell_now()` **刻意分开**，不合并：
	##   * 那个只认 `kind == "技能"`；左栏还拿它判「会伤到自己 HP」的红色警告
	##     （`spell_now(card).dmg > 0` 且目标是我方后排）—— 把盟友塞进去，土元素这种
	##     「只打敌方单位」的卡会被误标成自伤；
	##   * 这里只回答「正文里那个数现在是多少」，返回结构照 `spell_now()` 抄，多一个
	##     `amount`：正文里是个整体标记、不是纯数字（见 `CardText.inline_amount()`）。
	## ⚠️ 多段伤害（火元素：每清 1 张诅咒造成 2 点）**在这里不乘段数** —— 店长口径：
	##    「多段只需要照常显示单段伤害 2 点即可，不需要乘以段数」。所以它一律返回 {}。
	## ⚠️ 只读：左栏每帧都可能调它。
	if card == null or card.id != EARTH_PRIMAL_ID:
		return {}
	# X = **本次战斗已使用的盟友数（含本卡）**。本卡还在手上、`self_ally_plays` 还没记它
	# → +1，与 `_earth_primal_enter()` 结算时的 +1 同源（那边也是 +1）。
	var x: int = state.self_ally_plays + 1
	var pool: int = EARTH_PRIMAL_PER_ALLY * x
	return {"dmg": pool, "base": EARTH_PRIMAL_PER_ALLY,
			"anchor": "%dX" % EARTH_PRIMAL_PER_ALLY,
			"expr": ("%d×%d" % [EARTH_PRIMAL_PER_ALLY, x]) if x > 1 else "",
			"amount": true, "hot": x > 1,
			"note": "%d × %d 张盟友" % [EARTH_PRIMAL_PER_ALLY, x]}


func spell_now(card: CardData, side: String = SIDE_SELF) -> Dictionary:
	## R262（用户口径）：**「现在打出会造成多少伤害」** —— 战斗左栏详情用。
	## R348 重构：从「手挑 4 张特例」改成**统一口** —— `SPELL_BASE_DMG` 登记全部伤害技能的
	## 基数，`SPELL_DYNAMIC_IDS` 就是分流口：
	##   ① 名单里的（卡面给不出确数）→ 每张一个分支，永远报一个当前值；
	##   ② 名单外的 → 只有 `_spell_dmg()` 真加了东西时才报，没加成返回 {} 让界面不画
	##      （R262 定的口径：界面与卡面一致时不啰嗦）。
	## 两类都统一过 `_spell_dmg()` → **显示值 == 实际扣血值**。
	## 返回 {"dmg": int, "note": String}；note 说明这个数是怎么来的（界面第二行小字）。
	## ⚠️ 本函数**必须只读**：拖牌时每帧都可能调它。
	if card == null or card.kind != "技能":
		return {}
	if not SPELL_BASE_DMG.has(card.id):
		return {}
	# R721 击退：8 伤只在「被阻挡没走满 2 格」时发生，不能把条件伤害说成每次必有。
	if card.id == KNOCKBACK_CARD_ID:
		return {}
	var plays: int = state.self_card_plays if side == SIDE_SELF else state.opp_card_plays
	# ---------- ① 动态卡 ----------
	if card.id in SPELL_DYNAMIC_IDS:
		if card.id == METEOR_SHOWER_ID:
			var times: int = maxi(0, state.energy_of(SIDE_SELF)) if side == SIDE_SELF else 0
			var per: int = _spell_dmg(side, METEOR_SHOWER_DMG, card)
			return {"dmg": per * times, "base": per,
					"expr": "%d × %d" % [per, times], "anchor": str(per),
					"note": "%d × %d 颗（清空费用）" % [METEOR_SHOWER_DMG, times]}
		if card.id == RAID_SPELL_ID:
			var rd: int = _spell_dmg(side, _raid_dmg(side), card)
			# anchor 是 `2+X` —— 正文写的就是这四个字符，直接替换成 `4（2＋2）`。
			return {"dmg": rd, "base": RAID_BASE_DMG,
					"expr": dmg_expr_text(RAID_BASE_DMG, rd),
					"anchor": "%d+X" % RAID_BASE_DMG,
					"note": "%d + 本回合已用 %d 张" % [RAID_BASE_DMG, plays]}
		if card.id == COMBO_TRICK_ID:
			# R442：档位一律按**其他卡**算（`plays` 是结算前的已用张数，天然不含本卡）。
			if plays >= COMBO_TRICK_NEED:
				# 条件档位型：正文「…则改为造成 10 点伤害」已经写清了，只把 10 染色。
				return {"dmg": _spell_dmg(side, COMBO_TRICK_FULL_DMG, card),
						"base": COMBO_TRICK_DMG, "expr": "", "anchor": "",
						"note": "已用 %d 张其他卡 → 改为 %d" % [plays, COMBO_TRICK_FULL_DMG]}
			return {"dmg": _spell_dmg(side, COMBO_TRICK_DMG, card),
					"base": COMBO_TRICK_DMG, "expr": "", "anchor": "",
					"note": "已用 %d 张其他卡（满 %d 张 → %d）" % [plays, COMBO_TRICK_NEED,
							COMBO_TRICK_FULL_DMG]}
		if card.id == SNEAK_ID:
			# 目标未定时按**未受伤目标**报 6，满血值写进 note（提前知道「这一下能翻倍」）
			# 档位型：正文「若目标处于满血状态则改为造成 12 点伤害」→ 预览时目标未定，
			# dmg 仍等于卡面 6 → `inline_damage` 判定「没偏离」不动正文（既不染色也不加括号）。
			return {"dmg": _spell_dmg(side, SNEAK_DMG, card), "base": SNEAK_DMG,
					"expr": "", "anchor": "",
					"note": "目标满血时 %d" % _spell_dmg(side, SNEAK_FULL_DMG, card)}
		if card.id == FINISHER_ID:
			# ⚠️ 预览时本卡**还在手上**，「仅剩它」= 手牌只有这一张；
			#    结算时本卡已被移出手牌、判据是「手牌为空」（`_finisher_is_last()`）。
			#    照抄那边的判据 → 手里只剩它时也永远报 6，这个预览就白做了。
			var last: bool = (state.hand.size() == 1 and state.hand[0] == card) \
					if side == SIDE_SELF else state.opp_hand_count <= 1
			if last:
				return {"dmg": _spell_dmg(side, FINISHER_LAST_DMG, card),
						"base": FINISHER_DMG, "expr": "", "anchor": "",
						"note": "手牌只剩这一张 → 强化"}
			return {"dmg": _spell_dmg(side, FINISHER_DMG, card),
					"base": FINISHER_DMG, "expr": "", "anchor": "",
					"note": "手牌仅剩它时 %d" % _spell_dmg(side, FINISHER_LAST_DMG, card)}
		if card.id == BREAKTHROUGH_ID:
			var st: int = _side_upgrade_stacks(side)
			# 加成型：正文 `造成**10**点伤害` → 界面显示 `造成 18（10＋8）点伤害`
			# （用户 R349 举的就是这张卡的例子）。anchor 自动取 base 的 "10"。
			var bd: int = _spell_dmg(side, BREAKTHROUGH_DMG + st * BREAKTHROUGH_PER_STACK, card)
			return {"dmg": bd, "base": BREAKTHROUGH_DMG,
					"expr": dmg_expr_text(BREAKTHROUGH_DMG, bd), "anchor": "",
					"note": "场上改造 %d 层 → %d + %d" % [st, BREAKTHROUGH_DMG,
							st * BREAKTHROUGH_PER_STACK]}
		if card.id == LINK_SLASH_ID:
			# 与流星雨同口径：预览按**当前剩余费用**报总量，note 说明是「清空费用」换来的。
			var ls_times: int = maxi(0, state.energy_of(SIDE_SELF)) if side == SIDE_SELF else 0
			var ls_per: int = _spell_dmg(side, LINK_SLASH_DMG, card)
			return {"dmg": ls_per * ls_times, "base": ls_per,
					"expr": "%d × %d" % [ls_per, ls_times], "anchor": str(ls_per),
					"note": "%d × %d 刀（清空费用）" % [LINK_SLASH_DMG, ls_times]}
		if card.id == BARRAGE_ID:
			var bg_times: int = maxi(0, state.energy_of(SIDE_SELF)) if side == SIDE_SELF else 0
			var bg_per: int = _spell_dmg(side, BARRAGE_DMG, card)
			return {"dmg": bg_per * bg_times, "base": bg_per,
					"expr": "%d × %d" % [bg_per, bg_times], "anchor": str(bg_per),
					"note": "%d × %d 轮（全体，清空费用）" % [BARRAGE_DMG, bg_times]}
		# 名单里却没有分支 → 宁可不错报（R348 ② 断言会把这个矛盾立刻拦下来）
		return {}
	# ---------- 独行 9189：**永远不报数**（R406 用户口径）----------
	# 「随机消失一张手卡 → 它的生命值并进伤害」→ **打出之前不可能知道最终伤害**。
	# 用户口径：「由于有随机性不应该展示最终伤害」→ 左栏干脆不画这一行
	# （卡面 7 是基础值，实际只会更高）。
	# ⚠️ 哪怕附魔 +10 / 荧光草给了确定加成也不报 —— 一旦报数，玩家就会把那个数
	#    当成「这一下总共掉多少」，而那恰恰是最容易说错的地方（宁可不说）。
	if card.id == LONE_WALK_ID:
		return {}
	# ---------- 聚能炮击：**条件性**偏离（只有 8075 在场才 +7）----------
	if card.id == ENERGY_CANNON_ID:
		var eb: int = MASS_MNEMOSYNE_DMG if mass_mnemosyne_bonus_ready(side) else 0
		var ed: int = _spell_dmg(side, ENERGY_CANNON_DMG + eb, card)
		if eb <= 0 and ed == ENERGY_CANNON_DMG:
			return {}   # 卡面写的就是 9，没 8075 也没别的加成 → 不啰嗦
		if eb > 0:
			return {"dmg": ed, "base": ENERGY_CANNON_DMG,
					"expr": dmg_expr_text(ENERGY_CANNON_DMG, ed), "anchor": "",
					"note": "含谟涅摩叙涅 +%d" % eb}
		return {"dmg": ed, "base": ENERGY_CANNON_DMG,
				"expr": dmg_expr_text(ENERGY_CANNON_DMG, ed), "anchor": "",
				"note": "卡面 %d ＋ 加成 %d" % [ENERGY_CANNON_DMG, ed - ENERGY_CANNON_DMG]}
	# ---------- ② 固定卡：卡面已给确数，只有加了成才报 ----------
	# 蓄势 9156 的 base 是实例数据（`_charge_up_grow` 逐回合累加，卡面由
	# `_charge_up_text(card.value)` 同步写出）→ 单独取，不读表。
	# R393：猎杀 9205 的伤害是**实例值**（本局永久成长会一直抬高 `card.value`），
	# 与蓄势同理不能读表里的固定基数，否则左栏会一直报 25、越打越不准。
	# R862：基数一律走 `spell_base_of()`（攻击 8002 的实例值 / 蓄势 / 猎杀都在那里）。
	var base: int = spell_base_of(card)
	var fin: int = _spell_dmg(side, base, card)
	if fin == base:
		return {}
	return {"dmg": fin, "base": base, "expr": dmg_expr_text(base, fin), "anchor": "",
			"note": "卡面 %d ＋ 加成 %d" % [base, fin - base]}


func _finisher_dmg(side: String) -> int:
	## 收尾的基础伤害：手卡仅剩它 → 15 伤；否则 4 伤（之后统一经 _spell_dmg 加成）。
	return FINISHER_LAST_DMG if _finisher_is_last(side) else FINISHER_DMG


func _phantom_cloak_tick(side: String) -> void:
	## 幻影斗篷（6023，暗影刺客角色道具）：**我方**每使用 PHANTOM_CLOAK_EVERY(2) 张牌，
	## 随机一个敌方单位力量 -PHANTOM_CLOAK_DEBUFF。时效与「威慑」同源 —— debuff_stage=1，
	## 在 debuff 所属方的回合结束时清除（= 我方的下个回合开始之前恢复）。
	## 计数器用 state.self_card_plays（出牌数统一入口 _note_card_played 维护）——
	## 必须整除才触发，所以「这 2 张牌」的判定是：偶数张才触发。
	if side != SIDE_SELF or not self_relics.has(PHANTOM_CLOAK_RELIC_ID):
		return
	if state.self_card_plays % PHANTOM_CLOAK_EVERY != 0:
		return
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var q: Placement = state.unit_at(cell)
		if q != null and q.owner == SIDE_OPPONENT and q.health > 0:
			cells.append(cell)
	if cells.is_empty():
		_log("幻影斗篷：敌方场上没有单位，未生效")
		return
	var tgt: Vector2i = cells[rng.randi_range(0, cells.size() - 1)]
	var foe: Placement = state.unit_at(tgt)
	foe.atk_debuff += PHANTOM_CLOAK_DEBUFF
	foe.debuff_stage = 1
	_log("幻影斗篷：本回合第 %d 张牌 → %s 力量 -%d（当前 %d），持续到你下个回合开始"
			% [state.self_card_plays, foe.card.card_name, PHANTOM_CLOAK_DEBUFF,
				foe.effective_power()])
	action.emit("phantom_cloak", {"cell": tgt, "card": foe.card,
			"amount": PHANTOM_CLOAK_DEBUFF, "power": foe.effective_power(),
			"name": foe.card.card_name})


func _fetch_skill_from_deck(mode: int) -> CardData:
	## 从卡组随机取一张「技能卡」加入手卡。mode：0=任意 1=费用为0 2=费用不为0。
	## R299：手牌满不再「不动卡组直接落空」—— 照样取出来，由 `_grant_to_hand` 送进弃牌区。
	## 连刺 / 幽灵死亡 / 影子猫 / 预判② 共用本口。
	var cand: Array[int] = []
	for i in state.deck.size():
		var dc: CardData = state.deck[i]
		if dc.kind != "技能":
			continue
		# R521：X 费既不等于 0 也不「非 0」→ 两个模式的候选都不收
		if dc.x_cost:
			continue
		if mode == 1 and dc.cost != 0:
			continue
		if mode == 2 and dc.cost == 0:
			continue
		cand.append(i)
	if cand.is_empty():
		return null
	var pick := cand[rng.randi() % cand.size()]
	var c: CardData = _own_card(state.deck[pick])
	state.deck.remove_at(pick)
	_grant_to_hand(c, "卡组取技能卡")
	return c


func _shadow_cat_trigger() -> void:
	## 影子猫（8006，R846 用户口径）打出时：若本回合**已经使用过** SHADOW_CAT_NEED 张**其他**卡
	## → 抽 SHADOW_CAT_DRAW 张。
	##   * 判据 `self_card_plays`：这个钩子在 `_play_from_hand_body` 里跑，**先于**
	##     `_note_card_played()` → 计数器里只有「这张之前」的卡，正好就是「其他卡」；
	##   * 抽牌走 `_draw_many`（手牌满即停），与起手式 9119 / 批量传输 8040 同口径。
	var plays: int = state.self_card_plays
	if plays >= SHADOW_CAT_NEED:
		var got := _draw_many(SHADOW_CAT_DRAW)
		_log("影子猫：本回合已用 %d 张其他卡（满 %d）→ 抽 %d 张" % [
				plays, SHADOW_CAT_NEED, got])
		action.emit("shadow_cat", {"draw": got, "plays": plays})
	else:
		_log("影子猫：本回合只用了 %d 张其他卡（不足 %d）→ 效果落空" % [plays, SHADOW_CAT_NEED])
		action.emit("shadow_cat", {"draw": 0, "plays": plays})


func _discount_hand_skills(p: Placement, n: int, hp_per: int, source: String) -> int:
	## 影魔 8007 的**唯一实现口**（R589 起组合动作 `hand_skill_discount` /
	## `hp_per_zero_skill` 都走这里）：
	##   · 手卡中所有技能牌本回合费用 -n（走 `turn_card_discount`，回合结束自动清空）；
	##   · 手卡每有一张**费用为 0** 的技能卡 → `p` 获得 +hp_per 生命。
	## ⚠️ 0 费判定必须排除 X 费卡（`x_cost` 的 cost 也记 0，但它不是「0 费卡」）。
	## ⚠️ R615：判据必须是**账面费用** `cost_of()`，不能读 `c.cost`（基础费用）——
	##   本函数刚把 1 费技能牌减成 0 费，读基础费用会把它整批漏掉（影魔 8007 与
	##   组合动作 `hp_per_zero_skill` 都因此少算生命；预览口 `hand_bonus_text` 一直用
	##   `cost_of()`，于是悬停显示 +6、实打 +0）。
	## ⚠️ 「先减费、再判 0」的顺序不许颠倒 —— 同一次循环内先写表、后判 0；
	##   8007 这两条效果永远作为同一段下半场一起进组合产物，数据侧不会倒序。
	## ⚠️ n = 0 时不写减费表 —— 否则攒一堆「+0」条目，排查时看着像减了费。
	var zero := 0
	var cut := 0
	for c: CardData in state.hand:
		if not c.is_spell():
			continue
		# R624：同一张卡本回合只吃一次减费 —— 已经被雪豹 / 机械臂 / 另一张影魔减过的跳过，
		# 但下面「0 费技能卡 +生命」照常按**当前**账面费用判（卡面口径不变）。
		if n > 0 and not _turn_discount_taken(c):
			state.turn_card_discount[c] = int(state.turn_card_discount.get(c, 0)) + n
			cut += 1
		if not c.x_cost and cost_of(c, SIDE_SELF) == 0:
			zero += 1
	if hp_per > 0 and zero > 0:
		p.health += hp_per * zero
	_log("%s：手卡技能牌本回合 -%d 费（本次 %d 张）；0 费技能卡 %d 张 → 生命 +%d（当前 %d）" % [
			source, n, cut, zero, hp_per * zero, p.health])
	return zero


func _shadow_demon_enter(p: Placement) -> void:
	## 影魔（8007）打出时：手卡中所有技能牌本回合费用 -1；
	## 手卡每有一张费用为 0 的技能卡 → 这张卡 +3 生命。
	var zero := _discount_hand_skills(p, 1, SHADOW_DEMON_HP_PER, "影魔")
	action.emit("shadow_demon", {"cell": _cell_of(p), "zero": zero,
			"gained": SHADOW_DEMON_HP_PER * zero, "health": p.health})


func _zone_has_id(side: String, id: int) -> bool:
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	for c: CardData in zone:
		if c.id == id:
			return true
	return false


func _gale_tick(side: String, played: CardData) -> void:
	## 疾风（9091 效果卡，R845 重做）：**同一个回合内每使用 GALE_NEED 张卡**
	## → 对一个随机敌人造成 GALE_DMG 伤，并使其本回合力量 -GALE_DEBUFF。
	##   * 「不可叠加」= 效果区**有没有**这张卡（`_zone_has_id`）：两张也只结算一次；
	##   * 计数读出牌唯一收尾口累加的 `self_card_plays` / `opp_card_plays`（**含本卡**），
	##     回合开始清零 —— 与终结 9086 / 回转 9089 同一个计数器；
	##   * 没有敌方单位 → 直击对方 HP（这一档没有降力对象，只结算伤害）；
	##   * 降力与敲晕 9088 同源（atk_debuff + debuff_stage=1，到它自己回合结束清除）。
	if not _zone_has_id(side, GALE_ID):
		return
	var plays: int = state.self_card_plays if side == SIDE_SELF else state.opp_card_plays
	if plays <= 0 or plays % GALE_NEED != 0:
		return
	var foe := SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var q: Placement = state.unit_at(cell)
		if q != null and q.owner == foe and q.health > 0:
			cells.append(cell)
	# R662（店长口径）：疾风是**效果卡**，不算技能伤害 → 不叠加快速符文的 +5%。
	var amount := _spell_dmg(side, GALE_DMG, null, false)
	if cells.is_empty():
		_damage_player(foe, amount, "疾风")
		_log("疾风：本回合第 %d 张牌，场上没有敌方单位 → 对方 HP -%d" % [plays, amount])
		return
	var t: Vector2i = cells[rng.randi_range(0, cells.size() - 1)]
	var q2: Placement = state.unit_at(t)
	var dealt := _hit_unit(q2, amount, "疾风")
	var gale_s := "疾风：本回合第 %d 张牌 → %s -%d" % [plays, q2.card.card_name, dealt]
	if q2.health > 0:
		q2.atk_debuff += GALE_DEBUFF
		q2.debuff_stage = 1
		gale_s += "，力量 -%d" % GALE_DEBUFF
		action.emit("gale_debuff", {"cell": t, "card": q2.card,
				"amount": GALE_DEBUFF, "power": q2.effective_power()})
	_log("%s（剩余 %d）" % [gale_s, maxi(0, q2.health)])
	action.emit("gale", {"cell": t, "dmg": dealt, "name": q2.card.card_name})
	if q2.health <= 0:
		_destroy_dead()


func _lurker_tick(side: String, played: CardData) -> void:
	## 潜影者（8009）：在场时该方每使用一张卡（不含它自己上场）→ 力量 +1；
	## 攻击（attack / attack_hp）后清零；离场 = Placement 一并销毁，自然重置。
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != side or p.card.id != LURKER_ID or p.card == played:
			continue
		p.ramp_atk += LURKER_RAMP
		_log("潜影者：每用一张牌 → 力量 +%d（当前 %d）" % [LURKER_RAMP, p.effective_power()])
		action.emit("lurker", {"cell": cell, "amount": LURKER_RAMP,
				"power": p.effective_power(), "name": p.card.card_name})


func _sleepless_tick(side: String) -> void:
	## 不眠（9101 效果卡）：自己的回合中，结算收尾时手里没牌 → 抽 1 张；
	## 抽到的 0 费卡本回合费用 +1（turn_card_discount 记 -1，回合结束随表清空）。
	## 挂在 _note_card_played 收尾 = 当前效果结算完毕；选牌面板开着时先不抽，
	## 等选完再补结算（R292：拒绝命运已改自动结算，不再有 fate_pending）。
	if side != SIDE_SELF:
		return
	# ⚠️ 选牌面板开着时先不抽 —— 少一个就出 bug：面板期间回合收尾会照常结算，
	# 把「手牌空了 → 抽 1 张」之类的效果打乱玩家正在做的选择。
	# （R209：`sys_upgrade_pending` 已随那套没用的 pending API 一起删除；手牌目标的
	#  选卡改由场景的选卡页驱动，它自己会拦住出牌与回合收尾。）
	if revive_pending or crow_pending or whale_pending or foresight_pick \
			or endless_pending or shadow_step_pending \
			or focus_pending or overhaul_pending or regret_pending:
		return
	if not _zone_has_id(side, SLEEPLESS_ID) or not state.hand.is_empty():
		return
	var c: CardData = _assemble_draw_one()
	if c == null:
		return
	var extra := ""
	if not c.x_cost and c.cost == 0:
		state.turn_card_discount[c] = int(state.turn_card_discount.get(c, 0)) - 1
		extra = "，0 费 → 本回合费用 +1"
	_log("不眠：手里没牌 → 抽 1 张「%s」%s" % [c.card_name, extra])
	action.emit("sleepless", {"card": c})


func _glowgrass_bonus(side: String) -> int:
	## 荧光草（8010 工事 token）：在场时该方技能伤害 +1（多株叠加）。
	var n := 0
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p != null and p.owner == side and p.card.id == GLOWGRASS_ID:
			n += 1
	return n * GLOWGRASS_SPELL_BONUS


func _latent_turn_draw(side: String) -> void:
	## 潜伏（9092 效果卡）：回合开始时多抽 1 张；抽到 0 费卡 → 再抽 1 张（只多这一次）。
	if not _zone_has_id(side, LATENT_ID):
		return
	if side != SIDE_SELF:
		_assemble_opponent_draw(1)
		return
	var first: CardData = _assemble_draw_one()
	if first == null:
		return
	_log("潜伏：回合开始多抽 1 张「%s」" % first.card_name)
	var second: CardData = null
	if not first.x_cost and first.cost == 0:
		second = _assemble_draw_one()
		_log("潜伏：0 费 → 再抽 %s" % (("1 张「%s」" % second.card_name) if second != null else "落空"))
	action.emit("latent", {"card": first, "second": second})


func _shadow_split_draw(side: String) -> void:
	## 分裂之影（8067，R217）：本方回合开始时，场上**每座**分裂之影抽 1 张。
	## 场景：两座在场 → 抽 2 张；一座都没有 → 什么都不做（这个函数直接早退）。
	## 敌方侧只推进 `opp_hand_count`（敌方没有真实手牌，与 `_latent_turn_draw` 同口径）。
	var n := 0
	for p: Placement in state.board.values():
		if p.owner == side and p.card.traits.has(SHADOW_SPLIT_TRAIT):
			n += 1
	if n <= 0:
		return
	if side != SIDE_SELF:
		_assemble_opponent_draw(n)
		_log("分裂之影（对方）：回合开始多抽 %d 张" % n)
		return
	var got := _draw_many(n)
	_log("分裂之影：回合开始多抽 %d 张（场上 %d 座）" % [got, n])
	action.emit("shadow_split", {"draw": got, "count": n})


func _choco_factory_energy() -> int:
	## 巧克力工厂（9271，R794）：场上每座「我方回合开始 +1 费用」的额度。
	## 判据读场上 Placement 的 trait（与分裂之影 8067 同范式）—— 工事离场就没效果。
	var n := 0
	for p: Placement in state.board.values():
		if p.owner == SIDE_SELF and p.card.traits.has(CHOCO_FACTORY_TRAIT):
			n += 1
	return n


func _choco_factory_draw() -> void:
	## 巧克力工厂（9271，R794）：本方回合开始时，场上每座抽 1 张。
	## 费用部分在 `_begin_turn(SIDE_SELF)` 发放；抽牌走 `_draw_many` 统一口
	## （手牌满照常 hand_full、牌库 / 弃牌区空照常记日志）。
	## 事件专属卡（rarity 5 + traits「事件」），敌方拿不到 → 不写对称侧。
	var n := _choco_factory_energy()
	if n <= 0:
		return
	var got := _draw_many(n)
	if got > 0:
		_log("巧克力工厂：回合开始 +%d 费用、多抽 %d 张（场上 %d 座）" % [n, got, n])
		action.emit("choco_factory", {"energy": n, "draw": got, "count": n})


func _glowgrass_supply(side: String) -> void:
	## 幽光（9099 效果卡）：回合开始时，把一张荧光草 token 加入手卡（手牌满 → 落空）。
	if not _zone_has_id(side, GLOW_ID):
		return

	var repo := CardRepo.load_json()
	var base: CardData = repo.get_card(GLOWGRASS_ID)
	var grass := _new_own_card(base) if base != null else _fallback_glowgrass()
	# R299：手牌满 → 荧光草直接进弃牌区（不再「没有加入」凭空消失）
	_grant_to_hand(grass, "幽光")
	_log("幽光：一张「荧光草」加入手卡")
	action.emit("glowgrass", {"card": grass})


func _fallback_glowgrass() -> CardData:
	var c := CardData.new()
	c.id = GLOWGRASS_ID
	c.card_name = "荧光草"
	c.kind = "工事"
	c.cost = 0
	c.health = 1
	c.traits = [EGG_VANISH_TRAIT]
	return c


func _ghost_self_destruct(side: String) -> void:
	## 幽灵（8008）：自己回合开始时，场上的幽灵破坏（死亡：卡组随机技能卡入手）。
	for cell: Vector2i in state.board.keys().duplicate():
		var p: Placement = state.unit_at(cell)
		if p != null and p.owner == side and p.card.id == GHOST_ID:
			_log("幽灵：回合开始 → 自行消散")
			_destroy(cell)


func _whirl_blade(side: String, target, card: CardData) -> String:
	## 回旋斩（9096）：十字范围（中心 + 四邻）上的**敌方单位**各受 17 点伤害
	## （空格 / HP 行不吃，与陨石术「不分敌我」刻意区分）。使用门槛在 use_spell / can_use_card。
	if not (target is Vector2i):
		return "（需要选择十字中心格）"
	var center: Vector2i = target
	var cells: Array[Vector2i] = [center]
	for d: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
		var c: Vector2i = center + d
		if c.x < 0 or c.x >= FieldState.BOARD_ROWS or c.y < 0 or c.y >= FieldState.BOARD_COLS:
			continue
		cells.append(c)
	var amount := _spell_dmg(side, WHIRL_BLADE_DMG, card)
	var hits := 0
	_begin_hp_once()
	for c2: Vector2i in cells:
		var q := state.unit_at(c2)
		if q == null or q.owner == side:
			continue
		_hit_unit(q, amount, "回旋斩")
		hits += 1
	_destroy_dead()
	_end_hp_once()
	_log("回旋斩：十字 %d 格命中敌方单位 %d 个（各 %d 伤）" % [cells.size(), hits, amount])
	action.emit("whirl_blade", {"center": center, "hits": hits, "dmg": amount})
	return "命中 %d 个敌方单位（各 %d 伤）" % [hits, amount]


func _echo_spell(side: String, card: CardData) -> String:
	## 回响（9102）：场上所有敌方单位各受 ECHO_DMG 点伤害，并让它们本回合力量 -ECHO_DEBUFF。
	## 倍率与其它技能一致 —— 走 _spell_dmg（魔法塔 / 魔力核心 / 荧光草 都会加成）；
	## 带「技能抗性」的单位照样中点（伤害封顶 3 点）、也照样被降力量（R427 起）。
	## 场上没有敌方单位 → 空放（不直击对方 HP）。
	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var dmg:= _spell_dmg(side, ECHO_DMG, card)
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		if state.board[cell].owner == foe:
			cells.append(cell)
	cells.sort()
	var hits:= 0
	var debuffed:= 0
	var total:= 0
	for c: Vector2i in cells:
		var p: Placement = state.unit_at(c)
		if p == null:
			continue
		var dealt:= _hit_unit(p, dmg, "回响")
		total += dealt
		hits += 1
		if p.health > 0:
			# 降力量与敲晕 / 幻影斗篷同源：debuff_stage=1 → 它所属方回合结束时清掉
			p.atk_debuff += ECHO_DEBUFF
			p.debuff_stage = 1
			debuffed += 1
			action.emit("echo", {"cell": c, "card": p.card, "dmg": dealt,
					"amount": ECHO_DEBUFF, "power": p.effective_power()})
	if hits > 0:
		_destroy_dead()
	_log("回响：%d 个敌人共 -%d（各 %d 伤），%d 个力量 -%d" % [
			hits, total, dmg, debuffed, ECHO_DEBUFF])
	var msg:= "命中 %d 个敌人（各 %d 伤）" % [hits, dmg]
	if debuffed > 0:
		msg += "，力量 -%d" % ECHO_DEBUFF
	return msg


func _dodge_spell(side: String, card: CardData, target) -> String:
	## 闪躲（9103，R846 用户口径）：0 费稀有；**使一个敌方单位力量 -X**，
	##   X = 本回合该方已打出的牌数（`self_card_plays` / `opp_card_plays`）。
	##   * 自身不计入：结算走到这里时本卡还没经 `_note_card_played` 记账（与终结 9086 同口径）；
	##   * 降力与敲晕 9088 / 威慑同源（atk_debuff + debuff_stage=1，它所属方回合结束清除）；
	##   * 必须指定**敌方单位**：指到自家单位 / 空格 → 落空，不白降。
	##   ⚠️ 别在这里重新加「全员嘲讽」：那条机制 R846 已整条删除（见 unit_has_taunt 注释）。
	if side != SIDE_SELF:
		return "（闪躲：敌方 AI 不使用这张卡）"
	var dp: Placement = _target_placement(side, target)
	if dp == null or dp.owner == side:
		return "（闪躲：需要指定一个敌方单位）"
	var plays: int = state.self_card_plays
	if plays <= 0:
		_log("闪躲：本回合还没打出过别的卡 → %s 力量不变" % dp.card.card_name)
		return "（闪躲：本回合还没打出别的卡 → 力量不变）"
	dp.atk_debuff += plays
	dp.debuff_stage = 1
	_log("闪躲：本回合已打出 %d 张 → %s 力量 -%d（当前 %d），持续到它的回合结束" % [
			plays, dp.card.card_name, plays, dp.effective_power()])
	action.emit("dodge", {"cell": _cell_of(dp), "card": dp.card, "amount": plays,
			"power": dp.effective_power()})
	return "%s 力量 -%d" % [dp.card.card_name, plays]


func can_use_card(card: CardData, side:= SIDE_SELF) -> bool:
	# R373：**不能打出的卡**（诅咒「麻痹」9185）—— 判据只认 `CardData.unplayable`，
	# UI 置灰与引擎三个出牌入口读的是同一个字段。
	if card != null and card.unplayable:
		return false
	# R887 残像（9290）：**进入手牌之后还没出现过技能卡** → 不能打出。
	# 这条是双保险：`_afterimage_sync()` 平时会把这种卡设成 unplayable，但抽牌 / 读档 /
	# 联机重放几条路径不一定都跑过 sync，判定口必须自己也认这个判据。
	if card != null and card.afterimage and not card.afterimage_armed:
		return false
	# R317 身法（9173）：本回合用了身法 → 盟友 / 工事卡不可使用（UI 置灰同一判据）。
	# ⚠️ 只锁这两类：场地卡（`is_field()`）不是单位，技能 / 效果卡也不受影响。
	if side == SIDE_SELF and _no_unit_play_this_turn and card != null \
			and (card.kind == "盟友" or card.is_fort()):
		return false
	## 费用之外的「使用条件」（显示 / UI / 引擎同一判定）：
	## 回旋斩（9096）：本回合使用 4 张以上其他卡后才能使用。
	if card != null and card.id == WHIRL_BLADE_ID:
		var plays := state.self_card_plays if side == SIDE_SELF else state.opp_card_plays
		return plays >= WHIRL_BLADE_NEED
	# 夜行（9155，R232）：出牌上限已达 / 本卡作为夜行时已用满 5 张 → 不可使用（UI 置灰）。
	if side == SIDE_SELF:
		if state.card_play_cap > 0 and state.self_card_plays >= state.card_play_cap:
			return false
		if card != null and card.id == NIGHT_WALK_ID and state.self_card_plays >= NIGHT_WALK_MAX:
			return false
	return true


func _fate_reject(side: String) -> String:
	## 拒绝命运（9098）：丢弃**所有**手卡，然后把弃牌区里**所有 0 费 / 1 费卡**
	## 按弃牌区顺序加回手卡（不超过手牌上限）。
	## R292 改「自动结算」：原来是「从弃牌区选等量、必须选满」的模态面板，玩家口径是
	## 「直接把 0/1 费的都捞回来」→ 面板整套（fate_pending / fate_options / fate_pick）已删，
	## 一次结算完、不打断出牌节奏。
	## 本卡带「次元」→ 打完就进消耗区（`_spell_card_gone`），所以捞不到它自己。
	if side != SIDE_SELF:
		return "（拒绝命运：敌方 AI 不使用这张卡）"
	var n := state.hand.size()
	if n > 0:
		state.discard.append_array(state.hand)
		state.hand.clear()
		_log("拒绝命运：丢弃 %d 张手卡" % n)
	var picked: Array[String] = []
	var i := 0
	# ⚠️ 取走一张后**不推进 i**（后面的卡顺移上来）；手牌满了就停 —— 「不超过手牌上限」。
	while i < state.discard.size() and not state.hand_full():
		var c: CardData = _own_card(state.discard[i])
		if c != null and not c.x_cost and c.cost <= FATE_CHEAP_MAX:
			state.discard.remove_at(i)
			state.hand.append(c)
			picked.append(c.card_name)
			# R697：这张是**从弃牌区**回手的。拒绝命运「先丢 N 再捞 M」净值为正，
			# 界面靠弃牌区张数差值判不出来 → 在这里点名，飞入动画才改用弃牌堆起点。
			action.emit("card_gained", {"card": c, "how": "拒绝命运", "from": "discard"})
			continue
		i += 1
	if picked.is_empty():
		_log("拒绝命运：弃牌区没有 %d 费以内的卡（只丢了 %d 张手卡）" % [FATE_CHEAP_MAX, n])
		action.emit("fate", {"discarded": n, "picked": 0, "names": []})
		return "丢弃 %d 张，弃牌区没有 0/1 费卡" % n
	_log("拒绝命运：%d 张 0/1 费卡回到手卡（%s）" % [picked.size(), ", ".join(picked)])
	action.emit("fate", {"discarded": n, "picked": picked.size(), "names": picked})
	return "丢弃 %d 张，捞回 %d 张 0/1 费卡" % [n, picked.size()]


func _cat_mouse_spell(side: String) -> String:
	## R580 猫鼠游戏（9190，普通技能；R846 起 5 费 → 4 费，R946 起 4 费 → 2 费）：丢弃所有手牌 →
	## 下回合自己技能伤害 ×2（与其他加算乘算）。
	## ⚠️ 不复用 `state.discard_hand()`：那是「回合结束弃牌」，会保留「保存」/「留手」/「回转」
	##    的牌；这张卡写的是「丢弃所有手牌」，一律进弃牌区（与拒绝命运 9098 同一口径）。
	## ⚠️ 本卡已在 `use_spell()` 里从手牌移除，不会把自己丢进去。
	if side != SIDE_SELF:
		return "（猫鼠游戏：敌方 AI 不使用这张卡）"
	var n := state.hand.size()
	if n > 0:
		state.discard.append_array(state.hand)
		state.hand.clear()
	spell_mult_pending = CAT_MOUSE_MULT
	_log("猫鼠游戏：丢弃 %d 张手牌，下回合技能伤害 ×%d" % [n, CAT_MOUSE_MULT])
	return "丢弃 %d 张手牌，下回合技能伤害 ×%d" % [n, CAT_MOUSE_MULT]


func _dark_fusion_spell(side: String, card: CardData) -> String:
	## R580 黑暗嵌合（9191，2 费稀有技能）：开组合页（未声明 combo_scope → 本角色卡池，R572 口径）。
	## 产物确定后才结算「保存」+ 全场伤害，见 `assemble_combo_commit()`。
	if side != SIDE_SELF:
		return "（黑暗嵌合：敌方 AI 不使用这张卡）"
	if not _open_combo("黑暗嵌合", _combo_scope_of(card), true, maxi(0, card.power)):
		return "（黑暗嵌合：组合机会未开启）"
	return "进入组合"


func _tech_fusion_spell(side: String, card: CardData) -> String:
	## R582 技术结合（9193，0 费普通技能）：以构装体为基础组合一张卡。
	## 实现口径：决定属性的第①张锁死为构装体 8026，待选固定 6 张
	## （构装体强制选中 + 本角色卡池随机 5 张）；括号里的设计说明不进卡面文本。
	if side != SIDE_SELF:
		return "（技术结合：敌方 AI 不使用这张卡）"
	if not _open_combo("技术结合", _combo_scope_of(card), false, 0, TECH_FUSION_BASE_ID):
		return "（技术结合：组合机会未开启）"
	return "进入组合"


func _dark_fusion_aoe(dmg: int) -> void:
	## 对**所有敌方单位**造成 dmg（不是直击敌方 HP）—— 与激光扫射 9172 同口径：
	## 逐格走 `_hit_unit`（护盾 / 减伤 / 光环照常）、格子先排序保证同种子逐帧一致。
	var df_cells: Array[Vector2i] = []
	for df_cell: Vector2i in state.board:
		var df_u: Placement = state.board[df_cell]
		if df_u != null and df_u.owner != SIDE_SELF:
			df_cells.append(df_cell)
	df_cells.sort()
	var df_hits := 0
	for df_c2: Vector2i in df_cells:
		var df_q: Placement = state.board.get(df_c2, null)
		if df_q == null or df_q.health <= 0:
			continue
		_hit_unit(df_q, dmg, "黑暗嵌合")
		df_hits += 1
	_destroy_dead()
	_log("黑暗嵌合：产物力量 %d → 对所有敌人造成 %d 点伤害（%d 个目标）"
			% [dmg, dmg, df_hits])


func foresight_options() -> Array[int]:
	## 预判①的面板候选：弃牌区里费用为 0 的技能卡。
	var out: Array[int] = []
	for i in state.discard.size():
		var c: CardData = state.discard[i]
		if c.id == FORESIGHT_ID:
			continue   # 预判自己也是 0 费技能卡，但不许选回自己（选完就消失）
		if c.kind == "技能" and not c.x_cost and c.cost == 0:
			out.append(i)
	return out


func foresight_choose(mode: int) -> bool:
	if not foresight_mode:
		return false
	foresight_mode = false
	if mode == 2:
		var c := _fetch_skill_from_deck(2)
		_log("预判②：%s" % (("卡组随机非 0 费技能卡「%s」加入手卡" % c.card_name) if c != null else "卡组里没有非 0 费技能卡"))
		_foresight_void_self()   # R784：② 也吃「次元」，不许停在弃牌区
		action.emit("foresight", {"mode": 2, "card": c})
		return true
	if foresight_options().is_empty():
		_log("预判①：弃牌区没有 0 费技能卡，效果落空")
		_foresight_void_self()   # R784：效果落空也算用掉（否则留一张 0 费次元卡在弃牌区）
		return true
	if state.hand_full():
		_log("预判①：手牌已满（%d 张），效果落空" % FieldState.HAND_LIMIT)
		_foresight_void_self()
		return true
	foresight_pick = true
	foresight_vanish = true
	_log("预判①：从弃牌区选择一张 0 费技能卡")
	return true


func _foresight_void_self() -> void:
	## R784：预判（9097）自身的「次元」收尾 —— **唯一口**。
	## 打出时它先落进弃牌区（① 要拿它当候选池标记），结算完（①选完 / ②抽完 / 效果落空）
	## 由这里把自己搬进消耗区。R784 之前只有 ① 走这一趟，② 和两条落空分支会把一张
	## 带「次元」的卡永久留在弃牌区，与字段描述「不会进入弃牌区」正面冲突。
	for v_i in state.discard.size():
		if state.discard[v_i].id == FORESIGHT_ID:
			state.void_cards.append(state.discard[v_i])
			state.discard.remove_at(v_i)
			state.void_count += 1   # R140：消耗区计数（预判自身用后消失）
			_log("预判：用后消失（不进弃牌区，本场不再出现）")
			return


func foresight_pick_card(discard_index: int) -> bool:
	if not foresight_pick:
		return false
	if discard_index < 0 or discard_index >= state.discard.size():
		return false
	var c: CardData = _own_card(state.discard[discard_index])
	if c.kind != "技能" or c.cost != 0:
		return false
	state.discard.remove_at(discard_index)
	state.hand.append(c)
	foresight_pick = false
	_foresight_void_self()   # R784：与 ② / 落空分支共用一个收口
	_log("预判：%s 回到手牌" % c.card_name)
	action.emit("foresight_pick", {"card": c})
	return true


func _infiltrate_cast(side: String, ally_cell: Vector2i, dst: Vector2i, card: CardData) -> String:
	## 潜入（9100）的公共结算：盟友移到 dst（任意空格，对方后排仍禁入）、
	## 本回合力量 +3（atk_buff_turn，回合结束清除）。移动经过火墙照常灼烧。
	var p := state.unit_at(ally_cell)
	if p == null or p.owner != side or p.card.kind != "盟友":
		return "（需要指定一个自己的盟友）"
	if state.board.has(dst) or state.is_cell_sealed(dst) \
			or not unit_slot_allowed(dst, side):   # R990 大蒜：封锁格不是「空格」
		return "（目的地必须是空格，且不能是对方的后排）"
	var path := move_path(ally_cell, dst, side)
	state.move_unit(ally_cell, dst)
	if path.size() > 1:
		_fire_wall_pass(path)
	p.atk_buff_turn += INFILTRATE_ATK
	_log("潜入：%s 移动到 %s，本回合力量 +%d（当前 %d）" % [
			p.card.card_name, dst, INFILTRATE_ATK, p.effective_power()])
	action.emit("infiltrate", {"src": ally_cell, "dst": dst,
			"amount": INFILTRATE_ATK, "power": p.effective_power(),
			"name": p.card.card_name})
	return "%s 移动到 %s，力量 +%d" % [p.card.card_name, dst, INFILTRATE_ATK]


func _infiltrate_auto_cell(side: String) -> Vector2i:
	## 自动落点（敌方 AI / 自动出牌用）：己方半场最靠前的空格。
	for r in range(FieldState.OPPONENT_ROWS, FieldState.BOARD_ROWS):
		for cc in FieldState.BOARD_COLS:
			var c := Vector2i(r, cc)
			if not state.board.has(c):
				return c
	return Vector2i(-1, -1)


func cast_infiltrate(hand_index: int, ally_cell: Vector2i, dst: Vector2i) -> String:
	## 潜入的两段施放入口（UI：先点盟友、再点目的格）。
	if hand_index < 0 or hand_index >= state.hand.size():
		return "（潜入：手牌序号无效）"
	var card: CardData = state.hand[hand_index]
	if card == null or card.id != INFILTRATE_ID:
		return "（这不是潜入）"
	var p := state.unit_at(ally_cell)
	if p == null or p.owner != SIDE_SELF or p.card.kind != "盟友":
		return "（需要指定一个自己的盟友）"
	if state.board.has(dst) or not unit_slot_allowed(dst, SIDE_SELF):
		return "（目的地必须是空格，且不能是对方的后排）"
	_pay(card)
	state.hand.remove_at(hand_index)
	var detail := _infiltrate_cast(SIDE_SELF, ally_cell, dst, card)
	_log("使用技能 %s → %s" % [card.card_name, detail])
	action.emit("spell", {"card": card, "detail": detail})
	_note_card_played(SIDE_SELF, card)
	state.discard.append(card)
	return detail


func cast_swap_units(hand_index: int, cell_a: Vector2i, cell_b: Vector2i,
		free_cast := false) -> String:
	## 「双向传送」（8061，R102，机械之心 0 费稀有）的两段施放入口：
	## UI 先点单位甲、再点单位乙。
	##
	## 与「潜入」9100 同一套路：`use_spell` 已在**付费之前**拦掉单段入口，
	## 所以 `_pay` 在**这里**扣。两格必须**不同**、都必须有单位
	##（交换是「两个单位换位置」，空格不参与）。
	if hand_index < 0 or hand_index >= state.hand.size():
		return "（双向传送：手牌序号无效）"
	var card: CardData = state.hand[hand_index]
	if card == null or card.id != SWAP_UNITS_ID:
		return "（这不是双向传送）"
	if cell_a == cell_b:
		return "（请指定两个不同的单位）"
	var pa := state.unit_at(cell_a)
	var pb := state.unit_at(cell_b)
	if pa == null or pb == null:
		return "（需要指定两个都在场上的单位）"
	# R277：位移免疫 —— **付费之前**拦，否则费用白扣、卡也没了。
	# R371：判据换成 `_displace_immune()` → 启示者（9200）全阶段也算免疫。
	if _displace_immune(pa) or _displace_immune(pb):
		var imm_nm: String = pa.card.card_name \
				if _displace_immune(pa) else pb.card.card_name
		_log("双向传送：%s 免疫位移，交换没有生效" % imm_nm)
		return "（%s 免疫位移，无法交换）" % imm_nm
	# R285：换位也是位移 —— 按**交换后的归属**判（pa 去 cell_b、pb 去 cell_a），
	# 只要有一方要落进对方后排就整笔拒绝。必须放在 `_pay` 之前：
	# 否则费用白扣、卡也没了（R277 双向传送踩过的同一个坑）。
	if not swap_pair_allowed(cell_a, cell_b):
		var sw_nm := pa.card.card_name if not unit_slot_allowed(cell_b, pa.owner) \
				else pb.card.card_name
		_log("双向传送：%s 换过去会落到对方后排，交换没有生效" % sw_nm)
		return "（%s 不能换到对方后排，交换没有生效）" % sw_nm
	if not free_cast:
		_pay(card)
	state.hand.remove_at(hand_index)
	var detail := _swap_two_units(cell_a, cell_b, SIDE_SELF)
	_log("使用技能 %s → %s" % [card.card_name, detail])
	action.emit("spell", {"card": card, "detail": detail})
	_note_card_played(SIDE_SELF, card)
	state.discard.append(card)
	return detail


func _swap_two_units(cell_a: Vector2i, cell_b: Vector2i, caster_side := SIDE_SELF) -> String:
	## 交换两格上的单位（敌我皆可 —— 卡面写的是「战场上两个单位」）。
	## 只换**位置**：Placement 上的全部状态（横置 / 已移动 / 沉睡 / 冰封…）跟着单位走。
	## `caster_side`（R967）：谁施放的双向传送 —— 交换成功后由**他**获得 1 点费用。
	var pa: Placement = state.board[cell_a]
	var pb: Placement = state.board[cell_b]
	# R277：兜底闸门 —— 敌方 AI（`_swap_auto_cells`）与任何直接调用都不会绕过免疫。
	# R371：同上，统一走 `_displace_immune()`。
	if _displace_immune(pa) or _displace_immune(pb):
		return "（有人免疫位移，交换没有生效）"
	# R285：兜底闸门 —— 与免疫同款，任何直接调用（AI / 以后的新入口）都绕不过去。
	if not swap_pair_allowed(cell_a, cell_b):
		return "（交换会把单位送到对方后排，没有生效）"
	state.board[cell_a] = pb
	state.board[cell_b] = pa
	# R1053 滚球：换位不走 `move_unit()`，这里补一次「移动到此」的拾起判定 ——
	# pb 落到了 cell_a、pa 落到了 cell_b，两格各按「落点格的场地 owner == 单位 owner」判。
	for _rb_pair: Array in [[pb, cell_a], [pa, cell_b]]:
		var rb_p: Placement = _rb_pair[0]
		var rb_c: Vector2i = _rb_pair[1]
		if rb_p == null or rb_p.owner != str(state.field_owner.get(rb_c, SIDE_SELF)):
			continue
		var rb_f: CardData = state.field_at(rb_c)
		if rb_f != null and rb_f.id == ROLL_BALL_ID:
			_roll_ball_pickup(rb_c, "移动")
	# R967：交换**真的发生**才给费（两条闸门在上面已经 return，走到这里必定成功）。
	if caster_side == SIDE_SELF:
		state.energy += SWAP_UNITS_ENERGY
	else:
		state.opp_energy += SWAP_UNITS_ENERGY
	var detail := "%s ⇄ %s 交换了位置" % [pa.card.card_name, pb.card.card_name]
	action.emit("swap_units", {"a": cell_a, "b": cell_b,
			"card_a": pa.card, "card_b": pb.card})
	# R1021（店长口径「任何位移都带着面前的蛋」）：换位**不走 `move_unit()`**（上面直接交换了
	# `board` 的两个键），所以那个唯一口的回调覆盖不到这里 —— 单独补一次。
	# 两格都扫：投手可能在 a、也可能在 b；两格都不是投手时这里什么都不做。
	# 传**对面那格**：pa 换到了 cell_b、pb 换到了 cell_a，蛋跟的是「投手的新位置」。
	_egg_follow_after_swap(pa, cell_b)
	_egg_follow_after_swap(pb, cell_a)
	return detail


func _egg_follow_after_swap(p: Placement, new_cell: Vector2i) -> void:
	## R1021：换位后的跟蛋垫片 —— 与 `_on_unit_moved()` 同一口径（只认投手 + 防重入），
	## 只是入口不同：换位不经过 `move_unit()`，那个唯一口的回调接不到。
	if p == null or p.card == null or p.card.id != EGG_PITCHER_ID:
		return
	if _egg_follow_busy:
		return
	_egg_follow_busy = true
	_egg_follow_pitcher(p, new_cell)
	_egg_follow_busy = false


func swap_pair_allowed(cell_a: Vector2i, cell_b: Vector2i) -> bool:
	## **这两个单位能不能换位**（R285，换位的唯一判据；界面第二段的高亮也读它）。
	##
	## 换位按「交换后的归属」判：pa 去 cell_b、pb 去 cell_a —— 双方都必须落在
	## 各自的合法行（`unit_slot_allowed`）。于是「把我方单位换进敌方后排」被拒，
	## 但「我方换到敌方前排 / 中场」「敌方换到敌方后排」照旧允许（只有后排是硬禁区）。
	## 空格 / 不存在的单位一律 false（交换的两格都必须站着人）。
	var pa := state.unit_at(cell_a)
	var pb := state.unit_at(cell_b)
	if pa == null or pb == null:
		return false
	if cell_a == cell_b:
		return false
	return unit_slot_allowed(cell_b, pa.owner) and unit_slot_allowed(cell_a, pb.owner)


func _swap_auto_cells(side: String) -> Array:
	## AI / 自动出牌的兜底落点：场上**最靠前的两个单位**（我方优先，跨敌我皆可）。
	## 敌方 AI 拿不到「玩家点了哪两个格」，所以自己挑一对 —— 优先换开前后排，
	## 对玩家才有点意义（把敌方前排甩到后排）。
	var mine: Array = []
	var foes: Array = []
	for c: Vector2i in state.board:
		var p: Placement = state.board[c]
		if p.owner == side:
			mine.append(c)
		else:
			foes.append(c)
	mine.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return a.x > b.x)
	foes.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return a.x < b.x)
	# R285：AI 拿不到玩家点了哪两格，但**不能挑一对换完会有人落到对方后排的**。
	# 候选按「先自己人、再自己人+敌人、最后纯敌人」的顺序，取第一个合法配对。
	var cands: Array = []
	if mine.size() >= 2:
		cands.append([mine[0], mine[1]])
	if mine.size() >= 1 and foes.size() >= 1:
		cands.append([mine[0], foes[0]])
	if foes.size() >= 2:
		cands.append([foes[0], foes[1]])
	for pair: Array in cands:
		if swap_pair_allowed(pair[0], pair[1]):
			return pair
	return []


func cast_sys_upgrade(hand_index: int, target_hand_index: int, free_cast := false) -> String:
	## 「系统升级」（8039，R90，机械之心 1 费稀有）的两段施放入口：
	## UI 先点「系统升级」→ 再点**手牌里**一张盟友 / 工事。
	##
	## 与「潜入」9100 同一套路（付费前已在 `use_spell` 拦截单段入口）：
	##   * `_pay` 在**这里**扣（不是 `use_spell`）；
	##   * 目标卡**留在手牌里**（就地改造，原位替换）—— 只有「系统升级」自己进弃牌区。
	##   * `_sys_upgrade_hand_card` 走「复制 + 原位替换」，手牌顺序与扇形布局不受影响。
	if hand_index < 0 or hand_index >= state.hand.size():
		return "（系统升级：手牌序号无效）"
	var card: CardData = state.hand[hand_index]
	if card == null or card.id != SYS_UPGRADE_ID:
		return "（这不是系统升级）"
	if target_hand_index == hand_index:
		return "（不能改造自己）"
	var tgt: CardData = state.hand[target_hand_index] \
			if target_hand_index >= 0 and target_hand_index < state.hand.size() else null
	if tgt == null or (tgt.kind != "盟友" and not tgt.is_fort()):
		return "（只能改造手牌里的盟友或工事）"
	if not free_cast:
		_pay(card)
	state.hand.remove_at(hand_index)   # 目标下标若在被移除项之后要顺移
	if target_hand_index > hand_index:
		target_hand_index -= 1
	var detail := _sys_upgrade_hand_card(target_hand_index)
	_log("使用技能 系统升级 → %s" % detail)
	action.emit("spell", {"card": card, "detail": detail})
	_note_card_played(SIDE_SELF, card)
	state.discard.append(card)
	return detail


func cast_lighten(hand_index: int, target_hand_index: int, free_cast := false) -> String:
	## 「轻量化」（8068，R269，机械之心 2 费普通）的两段施放入口：
	## UI 先点「轻量化」→ 再点**手牌里**一张盟友。
	##
	## 与「系统升级」8039 完全同一套路：
	##   * `_pay` 在**这里**扣（`use_spell` 的单段入口已在付费前拦掉）；
	##   * 目标卡**留在手牌里**（就地改造、原位替换）—— 只有「轻量化」自己进弃牌区。
	if hand_index < 0 or hand_index >= state.hand.size():
		return "（轻量化：手牌序号无效）"
	var card: CardData = state.hand[hand_index]
	if card == null or card.id != HAND_LIGHTEN_ID:
		return "（这不是轻量化）"
	if target_hand_index == hand_index:
		return "（不能改造自己）"
	var tgt: CardData = state.hand[target_hand_index] \
			if target_hand_index >= 0 and target_hand_index < state.hand.size() else null
	if tgt == null or tgt.kind != "盟友":
		return "（只能改造手牌里的盟友）"
	if not free_cast:
		_pay(card)
	state.hand.remove_at(hand_index)   # 目标下标若在被移除项之后要顺移
	if target_hand_index > hand_index:
		target_hand_index -= 1
	var detail := _lighten_hand_card(target_hand_index)
	_log("使用技能 轻量化 → %s" % detail)
	action.emit("spell", {"card": card, "detail": detail})
	_note_card_played(SIDE_SELF, card)
	state.discard.append(card)
	return detail


func cast_recycle(hand_index: int, target_hand_index: int, free_cast := false) -> String:
	## 「回收」（8064，R198，机械之心 1 费史诗）的两段施放入口：
	## UI 先点「回收」→ 再点**手牌里任意一张卡**（不限盟友/工事 —— 回收就是
	## 把卡换成素体，技能/场地卡同样能回收；不能选自己）。
	##
	## 结算（与「潜入」9100 / 「系统升级」8039 同一套路）：
	##   * `_pay` 在**这里**扣（不是 `use_spell`）—— 单段入口已在付费前拦截；
	##   * 目标那张被**原位替换**成一张独立的「素体」副本（卡库共享实例 →
	##     `from_dict` 复制 + 切断 traits 共享引用，绝不动卡库），手牌顺序与
	##     扇形布局不受影响；
	##   * 替换后立刻施加一次改造：生命 +RECYCLE_HP，走 `_upgrade_hp_gain`
	##     **唯一口**（素体自己的 +1 血照算 → 实际 +9 → 1 费 1/12）；
	##   * 「回收」自己进弃牌区；数值**烤进副本**、**本场战斗永久**
	##     （下一场 `build_deck()` 重新从卡库取实例 → 自动重置）。
	if hand_index < 0 or hand_index >= state.hand.size():
		return "（回收：手牌序号无效）"
	var card: CardData = state.hand[hand_index]
	if card == null or card.id != RECYCLE_ID:
		return "（这不是回收）"
	if target_hand_index == hand_index:
		return "（不能回收自己）"
	var tgt: CardData = state.hand[target_hand_index] \
			if target_hand_index >= 0 and target_hand_index < state.hand.size() else null
	if tgt == null:
		return "（回收：目标手牌序号无效）"
	if not free_cast:
		_pay(card)
	state.hand.remove_at(hand_index)   # 目标下标若在被移除项之后要顺移
	if target_hand_index > hand_index:
		target_hand_index -= 1
	# 换卡：取一张干净的素体副本（卡库共享实例 → from_dict 复制 + 切断共享引用）。
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(PROTO_ID) if repo != null else null
	if proto == null:
		# 卡库不该缺素体；万一缺了也别把目标那张吞掉 → 原样留在手里，只当白花一费。
		_log("回收：卡库缺少「素体」(8025)，目标保持原样")
		# R292：回收统一走 transform 那条口，不再有自己的 action；这里是**防御分支**
		# （卡库不该缺素体），只留日志，不 emit 任何界面事件。
		_note_card_played(SIDE_SELF, card)
		state.discard.append(card)
		return "回收：卡库缺少素体，效果落空"
	var body := CardData.from_dict(proto.to_dict())
	body.traits = (body.traits as Array).duplicate()   # 切断与卡库的共享引用
	# R198：改造走**唯一口**（素体自身被改造时额外 +1 生命 → 实际 +9）。
	var rc_hp: int = _upgrade_hp_gain(body, RECYCLE_HP)
	body.health += rc_hp
	body.upgrade_stacks += 1   # R209：卡面写的就是「使其获得改造」→ 记一层随身带
	var rc_old: String = tgt.card_name
	# R292：用户口径「回收效果属于**变成**类」→ 换卡不再自己手搓，走**变化的唯一口**
	# `_transform_hand_card`：① 发明专家（9143）每变化一张卡回 2 费；② 变幻特效由界面
	# 的 transform 分支统一播（不再是回收专属的一套）；③ 以后任何「变化时」的钩子都会
	# 自动吃到，不必再回来给回收补分支。改造后的数值挂在 extra 上，播报照旧写清 1/12。
	_transform_hand_card(SIDE_SELF, target_hand_index, body, "回收", false,
			{"recycle_hp": rc_hp, "recycled": rc_old})
	_log("回收：%s → 素体（改造：生命 +%d → %d 攻 / %d 血，本场战斗永久）"
		% [rc_old, rc_hp, body.power, body.health])
	_note_card_played(SIDE_SELF, card)
	state.discard.append(card)
	_inspire_tick()   # R300 激发：回收把一张手牌变成改造素体 = 一次改造动作
	return "%s → 素体（%d 攻 / %d 血）" % [rc_old, body.power, body.health]


func cast_reload(hand_index: int, target_hand_index: int, free_cast := false) -> String:
	## 「填充」（9146，R202，机械之心 0 费普通技能）的两段施放入口：
	## UI 先点「填充」→ 再点**手牌里任意一张卡**，目标被原位替换为「聚能炮击」。
	## 与「回收」（8064）同套路：费用在这里扣；目标不限种类；不能选自己。
	if hand_index < 0 or hand_index >= state.hand.size():
		return "（填充：手牌序号无效）"
	var card: CardData = state.hand[hand_index]
	if card == null or card.id != RELOAD_ID:
		return "（这不是填充）"
	if target_hand_index == hand_index:
		return "（不能填充自己）"
	var tgt: CardData = state.hand[target_hand_index] \
			if target_hand_index >= 0 and target_hand_index < state.hand.size() else null
	if tgt == null:
		return "（填充：目标手牌序号无效）"
	if not free_cast:
		_pay(card)
	state.hand.remove_at(hand_index)   # 目标下标若在被移除项之后要顺移
	if target_hand_index > hand_index:
		target_hand_index -= 1
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(ENERGY_CANNON_ID) if repo != null else null
	if proto == null:
		_log("填充：卡库缺少「聚能炮击」(9145)，目标保持原样")
		action.emit("reload", {"card": null, "ok": false})
		_note_card_played(SIDE_SELF, card)
		_spell_card_gone(card)   # R211：填充带「次元」→ 用后消失（不进弃牌区）
		return "填充：卡库缺少聚能炮击，效果落空"
	var rc_old: String = tgt.card_name
	var res := _transform_hand_card(SIDE_SELF, target_hand_index, proto, "填充")
	var body: CardData = res.get("new", null) as CardData
	_note_card_played(SIDE_SELF, card)
	_spell_card_gone(card)   # R211：填充带「次元」→ 用后消失（不进弃牌区）
	if body != null:
		return "填充：%s → %s" % [rc_old, body.card_name]
	return "填充：%s 没有变化" % rc_old


func _life_cycle_all(side:= SIDE_SELF) -> void :
	## 生命循环（9150，R689 起是 1 费史诗**效果卡**）：使用时，己方**所有盟友**获得
	## 「次元」+「死亡」，并在 Placement 上打 `life_cycle` 标记。
	## * 只认 `kind == "盟友"`（工事不是「盟友」，与森林守护 / 狂暴同口径）；
	## * 已经挂过的不重复挂（`life_cycle` 为真就跳过）—— 第二张效果卡不该白刷一遍字段；
	## * 「死亡」给的是**一张种子**（9248），不再是随机盟友卡（R689 改动）。
	if side != SIDE_SELF:
		return                     # 只有玩家能施放本卡
	var n:= 0
	for cell: Vector2i in _side_cells(side):
		var p: Placement = state.board[cell]
		if p.card.kind != "盟友" or p.life_cycle:
			continue
		for lc_a: String in [AFFIX_DIMENSION, AFFIX_DEATH]:
			if p.card.add_affix(lc_a):
				p.life_cycle_added.append(lc_a)
		p.life_cycle = true
		n += 1
		action.emit("life_cycle_grant", {"cell": cell, "card": p.card, "side": side})
	if n <= 0:
		_log("生命循环：场上没有未获得过的己方盟友，只留下效果区这一张")
		return
	_log("生命循环：%d 个己方盟友获得「次元」与「死亡」（被破坏时加一张种子到手卡）" % n)


func _life_cycle_death(p: Placement, cell: Vector2i) -> void :
	## 生命循环的「死亡」：被破坏时把**一张种子**（9248）加入手卡。
	## 手牌满 → 走 `_grant_to_hand()` 的统一口径（进弃牌区，不静默蒸发）。
	if p.owner != SIDE_SELF:
		return                     # 只有玩家能施放本卡，敌方分支不需要效果
	var repo:= CardRepo.load_json()
	var base: CardData = repo.get_card(SEED_ID)
	if base == null:
		_log("生命循环：卡库里缺少种子（%d）" % SEED_ID)
		return
	var copy := _new_own_card(base)
	copy.affixes = (base.affixes as Array).duplicate()
	_grant_to_hand(copy, "生命循环")
	_log("生命循环：%s 被破坏 → 手卡加入「%s」" % [p.card.card_name, copy.card_name])
	action.emit("life_cycle", {"card": copy, "from": p.card, "cell": cell})


func _blade_gift(target, side:= SIDE_SELF) -> String:
	## 辅助刃（9164，R291，机械之心）：选一个**己方盟友** → 改造它（力 +BLADE_ATK），
	## 并挂「死亡」：被破坏时把**一张辅助刃**加入手卡。
	##
	## 改造走 `_field_upgrade_grant()`（场上改造唯一口）—— 层数 / 卡面改造奖励 /
	## 「每次被改造」那一族全部自动生效，这里一行都不手写。
	## ⚠️ 只认 `kind == "盟友"`：工事不是「盟友」（与生命循环 9150 / 加厚装甲 8044 同口径）。
	## ⚠️ 允许对同一个目标重复施放（每次各 +BLADE_ATK 力量、各算一层改造）——
	##    卡面没有「只能一次」，而死亡回收的那张就该能再点一次。
	var p:= _target_placement(side, target)
	if p == null:
		return "（没有目标）"
	if p.owner != side:
		return "只能改造自己的单位"
	if p.card.kind != "盟友":
		return "辅助刃：只能指定己方盟友（%s 不是盟友）" % p.card.card_name
	# 「死亡」字段是不是这张卡**原本没有**的 —— 只有新加的才记进 `blade_added`（离场要摘）。
	var new_death_affix := not p.card.has_affix(AFFIX_DEATH)
	_field_upgrade_grant(p, BLADE_ATK, 0, "辅助刃", AFFIX_DEATH)
	_inspire_tick()   # R300 激发：辅助刃 = 一次改造动作
	if new_death_affix and not p.blade_added.has(AFFIX_DEATH):
		p.blade_added.append(AFFIX_DEATH)
	p.blade_gift = true
	_log("辅助刃：%s 改造 → 力量 +%d，并获得「死亡」（%d 攻，第 %d 层）" % [
			p.card.card_name, BLADE_ATK, p.effective_power(), p.upgrade_stacks])
	return "%s 力量 +%d，并获得「死亡」" % [p.card.card_name, BLADE_ATK]


func _blade_gift_death(p: Placement, cell: Vector2i) -> void :
	## 辅助刃的「死亡」：被破坏时把**一张辅助刃**加入手卡。
	## 与生命循环的随机盟友不同 —— 这里是**固定一张本卡**（卡面写的就是「一张辅助刃」）。
	## R299：手牌满 → 这张「辅助刃」直接进弃牌区（不再「不进来」白丢）。
	if p.owner != SIDE_SELF:
		return                     # 只有玩家能施放本卡，敌方分支不需要效果
	var proto: CardData = CardRepo.load_json().get_card(BLADE_GIFT_ID)
	if proto == null:
		_log("辅助刃：卡库缺少「辅助刃」(9164)，死亡落空")
		return
	# ⚠️ 必须 from_dict 复制成独立实例（卡库是共享实例）—— 与其它「加入手卡」同一条纪律。
	var copy:= CardData.from_dict(proto.to_dict())
	copy.traits = (proto.traits as Array).duplicate()
	copy.affixes = (proto.affixes as Array).duplicate()
	copy.own_copy = true
	_grant_to_hand(copy, "辅助刃")
	_log("辅助刃：%s 被破坏 → 「%s」入手/进弃牌" % [p.card.card_name, copy.card_name])
	action.emit("blade_gift_death", {"card": copy, "from": p.card, "cell": cell})


func _duplicate_spell(target, side:= SIDE_SELF) -> String:
	## 复制术（9165，R291，机械之心史诗）：选一个**己方盟友或工事** → 把它的
	## DUPLICATE_COUNT 份复制加入手卡（保留 buff、带「次元」），本回合在手牌里 0 费。
	##
	## 「保留 buff」的具体口径（与卡面一致，也和「重启 8054 回手」相反 —— 那个是**还原**）：
	##   * 力量：`card.power + Placement.upgrade_atk`（场上的改造加攻不在 card 里，必须先并进去，
	##     否则复制品上场后力量会掉回卡面值）；
	##   * 生命：直接取 `card.health`（改造加血 / 栅栏修复术都烤在这个副本上了）；
	##   * 攻程 / 移速：同理已烤在副本上（`_upgrade_unit` / `place()` 干的），原样带走；
	##   * `upgrade_stacks` **置 0**：上面这些数值已经全在副本里了，再随身带层数会被
	##     `FieldState.place()` 按层数再折一次（堡垒 +3 血/层、榴弹击手 +1 程/层）→ 双计。
	##     代价是复制品不带「改造 ×N」徽标 / 侦察塔光环 —— 数值一致优先。
	##   * 「次元」字段：上场后离场即消失（`_destroy` 认字段），不会变成永久卡。
	## 手牌不足 → 能加几张加几张（不静默吞掉，日志与返回值都写清楚）。
	var p:= _target_placement(side, target)
	if p == null:
		return "（没有目标）"
	if p.owner != side:
		return "只能复制自己的单位"
	if p.card.kind != "盟友" and not p.card.is_fort():
		return "%s 不能被复制" % p.card.card_name
	var made := 0
	for _i in DUPLICATE_COUNT:
		var copy:= CardData.from_dict(p.card.to_dict())
		copy.traits = (p.card.traits as Array).duplicate()
		copy.affixes = (p.card.affixes as Array).duplicate()
		# R624：复制品不继承商店附魔。必须放在 affixes 复制**之后** ——
		# 否则上面那句会把附魔带出来的 affix（次元 / 保存）又抄回来。
		RunState.strip_enchant(copy)
		# 「死亡」若是辅助刃挂上去的（`blade_added`），复制品**不带走** —— 那条死亡挂在
		# `Placement.blade_gift` 上，复制品上场后没有这个标记，留着字段就是「卡面写着却不触发」
		# （R227 立的口径）。力量那部分照常保留（已烤进 power）。
		for bg_a: String in p.blade_added:
			copy.affixes.erase(bg_a)
		# R624：基数是 strip 之后的 copy.power（原卡数值），不能再用 p.card.power ——
		# 那是烤过附魔的值，拿它当基数等于把刚剥掉的附魔又加回来。
		copy.power = copy.power + p.upgrade_atk   # 保留力量改造（它只在 Placement 上）
		copy.upgrade_stacks = 0                     # 数值已烤进副本 → 不再随身，防 place 双计
		copy.own_copy = true
		copy.add_affix(AFFIX_DIMENSION)
		# R299：手牌满 → 复制品直接进弃牌区（带「次元」，不会被洗回牌库变成永久卡）。
		_grant_to_hand(copy, "复制术")
		state.turn_free[copy] = true   # 本回合 0 费；end_turn 清空 → 没打出去的下回合原价
		made += 1
	if made == 0:
		return "复制术：没有复制生成"
	action.emit("duplicate", {"cell": target, "card": p.card, "count": made,
			"placement": p})
	_log("复制术：%s → %d 张带「次元」的复制加入手卡（本回合 0 费）" % [
			p.card.card_name, made])
	return "%s 复制 %d 张（本回合 0 费）" % [p.card.card_name, made]


func _random_ally_card(side: String) -> CardData:
	## 本角色奖励池里的随机**盟友**卡（生命循环的随机源，R227）。
	## 走引擎 `rng` → 同种子同结果、回放可复现（与新生 9148 / 随心组装同一口径）。
	var cid:= RunState.player_class if side == SIDE_SELF else ""
	var repo:= CardRepo.load_json()
	var pool: Array[CardData] = []
	for c: CardData in repo.reward_pool_for(cid):
		if c.kind == "盟友":
			pool.append(c)
	if pool.is_empty():
		for c: CardData in repo.player_cards():
			if c.kind == "盟友":
				pool.append(c)
	if pool.is_empty():
		return null
	return pool[rng.randi() % pool.size()]


func _other_class_card(c: CardData) -> bool:
	## R766：「其他职业卡」**唯一判据** —— 猴爪（随机发一张）与懊悔（弃牌区可选）共用这一个口。
	## 判据两件套：① 有明确职业归属（`card_class` 非空）；② 不是玩家当前职业。
	## ⚠️ 公用卡（class 留空）与诅咒（class 留空）都**不算** —— 见常量区那段注释。
	return c != null and c.card_class != "" and c.card_class != RunState.player_class


func _random_other_class_card() -> CardData:
	## R766 猴爪：完整奖励池里随机一张**其他职业**的卡。
	## 走引擎 `rng` → 同种子同结果、回放可复现（与 `_random_ally_card` 同一口径）。
	var repo:= CardRepo.load_json()
	var pool: Array[CardData] = []
	for c: CardData in repo.reward_pool():
		# R799：X 费卡（连斩 9272 / 炮火就位 9273）不参与 —— 猴爪给的是「本回合费用 -2」，
		# 而 X 费没有固定费用（`cost_of()` 返回当前全部费用），发到手也是空效果。
		if c.x_cost:
			continue
		if _other_class_card(c):
			pool.append(c)
	if pool.is_empty():
		return null
	return pool[rng.randi() % pool.size()]


func _claw_tick() -> void:
	## R766 猴爪（6066）：每场战斗的**前三个回合开始时**各触发一次。
	## ① 随机其他职业卡 → 手牌（走 `_grant_to_hand` 唯一口：满手时按既有口径改投弃牌区，
	##    卡不会凭空蒸发），并让它在**本回合**费用 -2（R769 建机制，R823 上调）；
	##    ② 一张「懊悔」→ **卡组**（永久，`RunState.add_card`）。
	## ⚠️ 调用点排在抽牌与耳环自动出牌**之后** —— 那时手牌状态已稳定，不会出现
	##    「先塞一张再抽牌」把满手判定算在两套口径上。
	## ⚠️ 每回合都**现问** `turn_number`，不另存计数器：读档续战 / 重开都能对上。
	if not self_relics.has(MONKEY_CLAW_RELIC_ID):
		return
	if turn_number <= 0 or turn_number > MONKEY_CLAW_TURNS:
		return
	var alien:= _random_other_class_card()
	if alien == null:
		_log("猴爪：卡池里没有其他职业的卡")
	else:
		var copy:= _new_own_card(alien)
		var got:= _grant_to_hand(copy, "猴爪")
		# R769 建机制 / R823 上调：加进手牌的这张，**本回合**费用 -2。复用 `state.hand_cost_turn` 既有链路
		# （`cost_of` 唯一口读它、判据「此刻还在手牌里」、`end_turn` 清空、`_move_key` 迁移），
		# 不新造卡字段 —— 所以 CardData / `_migrate_card_state` 都不用动。
		# 只在 `got` 时标记：满手改投弃牌区的那张不在手牌，标记无处生效。
		if got:
			var cur:= int(state.hand_cost_turn.get(copy, 0))
			state.hand_cost_turn[copy] = cur + MONKEY_CLAW_DISCOUNT
		_log("猴爪：第 %d 回合，%s「%s」%s" % [
				turn_number, "手牌加入" if got else "手牌已满 → 改投弃牌区", copy.card_name,
				("（本回合费用 -%d）" % MONKEY_CLAW_DISCOUNT) if got else ""])
		action.emit("relic", {"id": MONKEY_CLAW_RELIC_ID, "turn": turn_number,
				"card": copy, "to_hand": got})
	RunState.add_card(REGRET_CARD_ID)
	_log("猴爪：第 %d 回合，「懊悔」加入卡组（本场抽牌堆不掺）" % turn_number)


func _sync_harp() -> void:
	## 竖琴（6052，R352 / R372）：「所有盟友 +2 力量」是**持续 buff**，记在
	## `Placement.harp_atk` 上，由 `Placement.effective_power()` 并进攻击力。
	## 这个函数只负责「让场上每个己方盟友的 buff 与当前是否持有竖琴对齐」：
	##   * 持有 → 一律**赋值**成 `HARP_ATK`（不是 +=）→ 调多少次都还是 2；
	##   * 不持有 → 清 0（中途失去道具时不会留下幽灵加成）。
	## 需要它的原因：道具可能在**战斗中途**拿到（宝箱 / 精英掉落），那批盟友上场时
	## 还没有竖琴；读档续战同理。幂等，随便多调。
	var has_harp := RunState.has_relic(HARP_RELIC_ID)
	for cell: Vector2i in state.board.keys():
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != SIDE_SELF or p.health <= 0 or p.card == null:
			continue
		if p.card.kind != "盟友":
			continue
		var want := HARP_ATK if has_harp else 0
		if p.harp_atk == want:
			continue
		p.harp_atk = want
		if want > 0:
			_log("竖琴：%s 补吃 +%d 力量（%d）"
					% [p.card.card_name, HARP_ATK, p.effective_power()])


func _sync_poem() -> void:
	## R761 诗（6069）：把场上每个**其他职业的**己方盟友的 `poem_atk` 与「是否持有道具」对齐
	## （**赋值**，不累加 —— 与竖琴 R372 / 野性图腾 R745 完全同一套写法）。
	## 需要它是因为道具可能在战斗中途拿到 / 读档续战，那批盟友上场时还没有「诗」。
	## 幂等，随便多调。
	var has_poem := RunState.has_relic(POEM_RELIC_ID)
	for cell: Vector2i in state.board.keys():
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != SIDE_SELF or p.health <= 0 or p.card == null:
			continue
		if not _poem_ally(p.card):
			continue
		var want := POEM_ATK if has_poem else 0
		if p.poem_atk == want:
			continue
		p.poem_atk = want
		if want > 0:
			_log("诗：%s 补吃 +%d 力量（%d）"
					% [p.card.card_name, POEM_ATK, p.effective_power()])


func _poem_ally(card: CardData) -> bool:
	## R761：「其他职业的盟友」唯一判据 —— 盟友卡且**不是吟游诗人自己的**。
	## 公用卡（class 留空，如雪豹 8081）与三个职业的盟友都算「其他职业」，
	## 因为「诗」吃的不是某个具体职业，而是「借来的、不是我自己谱的曲」。
	return card != null and card.kind == "盟友" \
			and card.card_class != PlayerClass.BARD


func _poem_tick(side: String, played: CardData) -> void:
	## R761 诗（6069）①：**每回合第一次**使用其他职业的盟友 → 回复 1 点费用。
	## 判据三件套：我方 / 本回合还没触发过 / 打出的确实是别职业的盟友。
	## 记账口就这一处（`_note_card_played` 是唯一出牌收尾口）—— 远程、回放、随机打出
	## 全都会走到，不会出现「玩家出牌回费、AI 出牌不回费」两套口径。
	if side != SIDE_SELF or _poem_used:
		return
	if not RunState.has_relic(POEM_RELIC_ID) or not _poem_ally(played):
		return
	_poem_used = true
	state.energy += POEM_REBATE
	_log("诗：本回合第一次使用别职业盟友「%s」→ 回复 %d 点费用（%d）"
			% [played.card_name, POEM_REBATE, state.energy])


func _sync_totem() -> void:
	## 野性图腾（工具 7008，R745）：把场上每个己方盟友的 `totem_atk` 与「本场是否已经用过」
	## 对齐（**赋值**，不累加 —— 与竖琴 R372 / 骑士剑 R383 完全同一套写法）。
	## 需要它是因为：用掉那一刻场上的人要吃，**之后上场**的人靠
	## `_relic_on_enter_buffs()` 补，两条路必须给出同一个值。幂等，随便多调。
	var want := _wild_totem_atk
	for cell: Vector2i in state.board.keys():
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != SIDE_SELF or p.health <= 0 or p.card == null:
			continue
		if p.card.kind != "盟友":
			continue
		if p.totem_atk == want:
			continue
		p.totem_atk = want
		if want > 0:
			_log("野性图腾：%s 补吃 +%d 力量（%d）"
					% [p.card.card_name, want, p.effective_power()])


func _knight_sword_active() -> bool:
	## 骑士剑（6053）此刻是否生效 = **本场已经触发过** 且 **现在仍持有道具**。
	## 拆成一个口，是因为有三处要判（place / 同步 / 技能伤害），口径必须一致。
	return _knight_sword_fired and RunState.has_relic(KNIGHT_SWORD_RELIC_ID)


func _knight_sword_on_kill(victim: Placement) -> void:
	## R383 骑士剑（6053）：**本场战斗的第一次击杀** —— 己方所有盟友 +1 力量、
	## 己方技能伤害 +1，持续到本场战斗结束（R634 起两个常量统一为 1）。
	## 只认第一次：`_knight_sword_fired` 一置位就再也不进门（不会叠成 +4）。
	## 没持有道具时杀敌**不置位** —— 中途拿到道具，从拿到那一刻起算第一次。
	if _knight_sword_fired or not RunState.has_relic(KNIGHT_SWORD_RELIC_ID):
		return
	_knight_sword_fired = true
	_sync_knight_sword(true)
	_log("骑士剑：击杀 %s → 本场战斗己方盟友 +%d 力量、技能伤害 +%d"
			% [victim.card.card_name, KNIGHT_SWORD_ATK, KNIGHT_SWORD_SPELL])
	action.emit("knight_sword", {"amount": KNIGHT_SWORD_ATK, "spell": KNIGHT_SWORD_SPELL,
			"card": victim.card})


func _sync_knight_sword(announce := false) -> void:
	## 骑士剑（6053）「持续 buff」的同步口：把场上每个己方盟友的 `sword_atk` 与
	## 「本场是否已触发 + 此刻是否持有」对齐（赋值，不累加 —— 与竖琴 R372 同一口径）。
	## 需要它的原因：触发那一刻场上的人要吃、**之后上场**的人也要吃、中途拿到道具 / 失去
	## 道具都要对齐。幂等，随便多调。`announce` 只给「刚触发」那一下打日志，例行同步不刷屏。
	var active := _knight_sword_active()
	for cell: Vector2i in state.board.keys():
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != SIDE_SELF or p.health <= 0 or p.card == null:
			continue
		if p.card.kind != "盟友":
			continue
		var want := KNIGHT_SWORD_ATK if active else 0
		if p.sword_atk == want:
			continue
		p.sword_atk = want
		if want > 0 and announce:
			_log("骑士剑：%s 获得 +%d 力量（%d）"
					% [p.card.card_name, KNIGHT_SWORD_ATK, p.effective_power()])


func _random_forest_ally() -> CardData:
	## 森林精魄奖励池里的随机**盟友**卡（森林的朋友们 9183 的随机源，R352）。
	## 与 `_random_ally_card()` 的区别：那里取「本角色」，这里**写死森林精魄**——
	## 卡面写的就是「森林的朋友们」，暗影 / 机械角色打出它也该来森林的盟友。
	## 池子走 `reward_pool_for()` → 剧情锁定与**本局禁卡**一并生效。
	var repo := CardRepo.load_json()
	var pool: Array[CardData] = []
	for c: CardData in repo.reward_pool_for(PlayerClass.DRUID):
		if c.kind == "盟友":
			pool.append(c)
	if pool.is_empty():
		# 退路：奖励池被禁卡 / 剧情锁清空时，直接翻全部森林盟友卡
		for c2: CardData in repo.player_cards():
			if c2.kind == "盟友" and c2.class == PlayerClass.DRUID:
				pool.append(c2)
	if pool.is_empty():
		return null
	return pool[rng.randi() % pool.size()]


func _random_call_ally(base: CardData) -> CardData:
	## R773 呼唤（9266）：费用**恰好**比 `base` 高 `CALL_COST_GAP` 的随机**其他职业盟友**。
	## * 池子走 `reward_pool()`（默认已筛掉隐藏职业卡）→ 过 `_other_class_card()`，
	##   与猴爪 / 懊悔的「其他职业」判据同一个口（公用卡 class 留空，不算）；
	## * `base.cost` 读**卡面费用**，不是 `cost_of()` —— 减费 / 免费不该改变
	##   「比这张卡费用高 1」这条判据；
	## * 随机源走引擎 `rng` → 同种子同结果、回放可复现（与招募 / 森林的朋友们同口径）。
	var want: int = base.cost + CALL_COST_GAP
	var repo := CardRepo.load_json()
	var pool: Array[CardData] = []
	for c: CardData in repo.reward_pool():
		if c.kind == "盟友" and c.cost == want and _other_class_card(c):
			pool.append(c)
	if pool.is_empty():
		return null
	return pool[rng.randi() % pool.size()]


func _roll_rainbow_cards() -> Array:
	## R777 彩虹诗（9269）：**随机 3 个不同**的其他职业，各摇一张「盟友或技能卡」。
	## * 候选职业 = `PlayerClass.ids()` 去掉玩家当前职业 —— 隐藏职业（吟游诗人）
	##   天然不在 `ids()` 里，所以它那几张永远不会被非吟游诗人摇到（R761 的规矩）；
	## * 挑职业走 Fisher-Yates 前缀，随机源是引擎 `rng` → 同种子同结果、回放可复现；
	## * 每个职业的池子走 `reward_pool_for(cls)`（剧情锁 / 本局禁卡 / event_only 一并生效），
	##   再按 `card_class == cls` 精确定位本职业卡 —— 通用卡（class 留空）不算「其他职业」；
	## * 池空 → 退回该职业的全部卡（与招募 9264 / 森林的朋友们 9183 同一条退路）；
	##   再空就少给一张，不拿别职业的卡凑数（凑了就破坏「不同职业」这条保证）。
	## 返回**独立副本**：减费表以卡对象为键，绝不能拿卡库共享实例（R281 的教训）。
	var repo := CardRepo.load_json()
	var classes: Array[String] = []
	for cls: String in PlayerClass.ids():
		if cls == RunState.player_class:
			continue
		classes.append(cls)
	var want := mini(RAINBOW_CLASSES, classes.size())
	for i in want:
		var j := i + int(rng.randi() % (classes.size() - i))
		var tmp: String = classes[i]
		classes[i] = classes[j]
		classes[j] = tmp
	var out: Array = []
	for k in want:
		var cls2: String = classes[k]
		var pool: Array[CardData] = []
		for c: CardData in repo.reward_pool_for(cls2):
			if c.card_class == cls2 and (c.kind == "盟友" or c.kind == "技能"):
				pool.append(c)
		if pool.is_empty():
			for c2: CardData in repo.player_cards():
				if c2.card_class == cls2 and (c2.kind == "盟友" or c2.kind == "技能"):
					pool.append(c2)
		if pool.is_empty():
			continue
		out.append(_new_own_card(pool[rng.randi() % pool.size()]))
	return out


func _roll_other_class_allies(count: int) -> Array:
	## R959 大合唱（9298）：随机 `count` 张**其他职业盟友**，返回**独立副本**。
	## * 池子走 `reward_pool()`（默认已筛掉隐藏职业卡 → 吟游诗人自家的牌不会被摇到）
	##   再过 `_other_class_card()` —— 与呼唤 9266 / 猴爪 6066 同一个「其他职业」判据
	##   （公用卡 class 留空，不算）；
	## * 挑法用 Fisher-Yates 前缀（与彩虹诗 9269 同源），随机源是引擎 `rng` → 同种子同结果、回放可复现；
	## * 池子不够 `count` 张 → 从头循环取（允许同名重复）：卡面写的是「同等张数」，
	##   按数给满比按池子缩水更贴卡面；实际上池子里有几十张盟友，这条路几乎走不到；
	## * 返回独立副本：`hand_free` 以卡对象为键，绝不能拿卡库共享实例（R281 的教训）。
	var out: Array = []
	if count <= 0:
		return out
	var repo := CardRepo.load_json()
	var pool: Array[CardData] = []
	for c: CardData in repo.reward_pool():
		if c.kind == "盟友" and _other_class_card(c):
			pool.append(c)
	if pool.is_empty():
		return out
	var n := pool.size()
	for i in n:
		var j := i + int(rng.randi() % (n - i))
		var tmp: CardData = pool[i]
		pool[i] = pool[j]
		pool[j] = tmp
	for k in count:
		out.append(_new_own_card(pool[k % n]))
	return out


func _wind_song_apply(side: String) -> void:
	## R777b 疾风乐章（9270）：己方所有**盟友**移动速度 +1；
	## 「原本职业不属于自己」的盟友（`_other_class_card()` 唯一判据）改为**一回合行动两次**。
	## * 双动走 `Placement.haste_double`（与巴兰-α 同一条永久通道；哈气那份 R952b 起带 1 回合期限）→ `unit_actions()`
	##   每回合自动给到，`reset_units()` 也不用额外处理；
	## * 当回合立刻能多动一次：走 `grant_actions()` 的差额口（已经把两轮走完的单位
	##   会撤掉横置、补出新的一轮）—— 这正是「打出当回合就生效」的成色；
	## * 工事 / 场地不算「盟友」（卡面写的是盟友）；
	## * 遍历按格子排序 → 同种子回放时日志顺序稳定。
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		cells.append(cell)
	cells.sort()
	var moved := 0
	var doubled := 0
	for cell2: Vector2i in cells:
		var p: Placement = state.unit_at(cell2)
		if p == null or p.owner != side or p.card.kind != "盟友":
			continue
		if _other_class_card(p.card):
			p.haste_double = true
			state.grant_actions(p, FieldState.HASTE_ACTIONS)
			doubled += 1
			_log("疾风乐章：%s（其他职业）一回合行动两次" % p.card.card_name)
		else:
			# 与改造 `_feed_upgrade_card()` 同一口径：场上 card 已是独立副本，直接抬数值。
			p.card.move_speed += WIND_SONG_SPEED
			moved += 1
			_log("疾风乐章：%s 移动速度 +%d（→%d）"
					% [p.card.card_name, WIND_SONG_SPEED, p.card.move_speed])
	if moved + doubled <= 0:
		_log("疾风乐章：场上没有盟友 → 效果落空")
	action.emit("wind_song", {"moved": moved, "doubled": doubled, "side": side})


func _roll_recruit_cards() -> Array:
	## R761 招募（9264）：**每个可见职业各摇一张盟友**当候选（店长口径「每种职业各一张」）。
	## 池子走 `reward_pool_for(职业)` —— 剧情锁与本局禁卡一并生效；空了再退回该职业全部
	## 盟友卡（与森林的朋友们 9183 同一条退路）。
	## 返回的是**独立副本**（`_new_own_card`）：面板要显示是哪张，而 `turn_free` 之类
	## 以卡对象为键的机制绝不能拿卡库共享实例（R281 的教训）。
	var repo := CardRepo.load_json()
	var out: Array = []
	for cls: String in PlayerClass.ids():
		var pool: Array[CardData] = []
		for c: CardData in repo.reward_pool_for(cls):
			if c.kind == "盟友":
				pool.append(c)
		if pool.is_empty():
			for c2: CardData in repo.player_cards():
				if c2.kind == "盟友" and c2.card_class == cls:
					pool.append(c2)
		if pool.is_empty():
			continue
		var pick: CardData = pool[rng.randi() % pool.size()]
		out.append(_new_own_card(pick))
	return out


func recruit_cards() -> Array:
	## 面板要画的候选（顺序 = 职业顺序：森林精魄 / 暗影刺客 / 机械之心）。
	if not recruit_pending:
		return []
	return _recruit_cards.duplicate()


func recruit_pick(index: int) -> bool:
	## 招募的**结算唯一口**。`index` = `recruit_cards()` 的下标。
	## 手牌满 → 走 `_grant_to_hand` 的通用口径（进弃牌区，不蒸发）。
	if not recruit_pending:
		return false
	if index < 0 or index >= _recruit_cards.size():
		return false
	var c: CardData = _recruit_cards[index]
	var landed := _grant_to_hand(c, "招募")
	_log("招募：%s「%s」" % ["加入手卡" if landed else "手牌已满 → 进弃牌区", c.card_name])
	action.emit("recruit_pick", {"card": c, "landed": landed})
	recruit_pending = false
	_recruit_cards.clear()
	return landed


func recruit_cancel() -> void:
	## 放弃（面板的「不招募」/ 空候选自愈）：什么都不发生，技能已经付过费。
	recruit_pending = false
	_recruit_cards.clear()


func _random_reward_card(side: String) -> CardData:
	## 从本角色奖励卡池里按「稀有度三等分」随机取一张卡（R202 随心组装）。
	## 稀有度 0/1/2 各取一份，先均匀挑稀有度，再在该稀有度里随机挑卡。
	var cid := RunState.player_class if side == SIDE_SELF else ""
	var pool: Array[CardData] = CardRepo.load_json().reward_pool_for(cid)
	var by_rarity: Dictionary = {0: [] as Array[CardData], 1: [] as Array[CardData], 2: [] as Array[CardData]}
	for c: CardData in pool:
		if c.rarity <= 2:
			by_rarity[c.rarity].append(c)
	var nonempty: Array[int] = []
	for r in [0, 1, 2]:
		if not by_rarity[r].is_empty():
			nonempty.append(r)
	if nonempty.is_empty():
		return null
	var rar: int = nonempty[rng.randi() % nonempty.size()]
	var lst: Array[CardData] = by_rarity[rar] as Array[CardData]
	return lst[rng.randi() % lst.size()]


func _inventory_sort(side: String) -> String:
	## 「库存整理」9184（R370，机械之心 1 费史诗技能）：
	##   从**卡组**随机挑 `INVENTORY_COUNT` 张 → 各**原位**换成一张随机卡。
	## * 池子走 `_random_reward_card()`（本职业奖励池 / 稀有度三等分）—— 与随心组装 9144 同源；
	## * 「变成**另一张**卡」：摇到与旧卡同 id 就重摇，最多 `INVENTORY_REROLL` 次
	##   （池子里同 id 只有一张时允许兜底同卡，不死循环）；
	## * 替换的一定是**新副本**（`from_dict` + 切断 traits 共享引用），不动卡库实例；
	## * 卡组不足 2 张就有几张变几张；一张都没有 → 效果落空（与淘汰 9174 同口径）。
	var total := state.deck.size()
	if total <= 0:
		_log("库存整理：卡组是空的，效果落空")
		return "卡组是空的，效果落空"
	var idxs: Array[int] = []
	for i in total:
		idxs.append(i)
	# 洗下标（Fisher-Yates，走 rng）→ 前 N 个就是「被整理的那几张」，卡组顺序本身不动
	for k in range(idxs.size() - 1, 0, -1):
		var j: int = rng.randi() % (k + 1)
		var t: int = idxs[k]
		idxs[k] = idxs[j]
		idxs[j] = t
	var picked: Array[int] = []
	for k in mini(INVENTORY_COUNT, idxs.size()):
		picked.append(idxs[k])
	picked.sort()   # 升序 → 日志 / 事件顺序稳定，便于测试与回放对账
	var pairs: Array = []
	for di: int in picked:
		var old: CardData = state.deck[di]
		if old == null:
			continue
		var pick: CardData = _random_reward_card(side)
		var guard := 0
		while pick != null and pick.id == old.id and guard < INVENTORY_REROLL:
			pick = _random_reward_card(side)
			guard += 1
		if pick == null:
			continue
		var nc: CardData = CardData.from_dict(pick.to_dict())
		nc.traits = (nc.traits as Array).duplicate()
		state.deck[di] = nc
		pairs.append({"index": di, "old": old, "new": nc})
	# R404：库存整理变的是**卡组**里的卡（不走 `_transform_hand_card` / `_invention_refund`）
	# → 这里按「变了 N 张」单独补记，失控要塞 9161 才能把这几张数进去。
	for _inv_i in pairs.size():
		_note_card_changed(side)
	if pairs.is_empty():
		_log("库存整理：卡库里没有可变的卡，效果落空")
		return "卡组里没有可变的卡"
	var names: Array[String] = []
	for pr: Dictionary in pairs:
		names.append("%s → %s" % [(pr["old"] as CardData).card_name,
				(pr["new"] as CardData).card_name])
	var txt := "、".join(names)
	_log("库存整理：卡组 %d 张变成随机卡（%s）" % [pairs.size(), txt])
	action.emit("deck_transform", {"pairs": pairs, "side": side})
	return "卡组 %d 张变成随机卡（%s）" % [pairs.size(), txt]


func _note_card_changed(side: String) -> void :
	## **变化计数**唯一记账口（R404）—— `state.self_card_changes` 的消费方是失控要塞 9161
	## （入场时每变化过一张牌 → 随机释放一张机械之心技能卡）。
	## 调用点（一共三处，加新来路时照着补，别各写一遍 `+= 1`）：
	##   * `_invention_refund()` 开头 —— 覆盖**所有手牌变化**（`_transform_hand_card()`：
	##     回收 / 填充 / 创意 / 随心组装 / 报废 / 量产型代达罗斯 / 惊喜运单）；
	##   * 库存整理 9184 —— 它变的是**卡组**里的卡，不走 `_transform_hand_card()`；
	##   * 惊喜运单 8079 —— 卡组 → 手卡，已经过 `_invention_refund()`，不重复记。
	## ⚠️ **只记我方**：敌方没有真实手牌，「变化」对它没有可结算的对象。
	if side == SIDE_SELF:
		state.self_card_changes += 1


func _invention_refund(side: String, source_name: String) -> void:
	## 「发明专家」9143 的触发唯一口：每变化一张卡回 2 费，多张发明专家不叠加。
	## R404：开头先记「变化计数」（见 `_note_card_changed()`）—— 发明专家在不在场都记。
	_note_card_changed(side)
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var has_expert := false
	for c: CardData in zone:
		if c.id == INVENTION_EXPERT_ID:
			has_expert = true
			break
	if not has_expert:
		return
	if side == SIDE_SELF:
		state.energy += INVENTION_REFUND
	else:
		state.opp_energy += INVENTION_REFUND
	_log("发明专家：%s 变化一张卡，回复 %d 点费用" % [source_name, INVENTION_REFUND])
	action.emit("invention_refund", {"side": side, "amount": INVENTION_REFUND})


func _transform_hand_card(side: String, hand_index: int, new_card: CardData,
		source_name: String, random_born := false, extra := {}) -> Dictionary:
	## 变化一张手牌：把 state.hand[hand_index] 替换成 new_card 的独立副本，
	## 触发「发明专家」回费，并 emit "transform" 动作给 UI。
	## `extra`：额外塞进 action 负载的字段（R292 回收用它带「改造回血值 / 被换掉的原卡名」，
	##   界面据此仍能报「X → 素体 1/12」，不必为它单开一条 action）。
	## `random_born = true` → 这张新卡标记「以**随机**变化的方式加入手卡」，
	## 并立刻结算 `_apply_random_born()`（谟涅摩叙涅 -2 费 / 量产型代达罗斯 +2+2）。
	## ⚠️ 只有**随机**来源才传 true（随心组装 9144 / 创意 8070）；填充 9146 / 报废 8071 /
	##    量产型代达罗斯的入场效果都是**确定**变化，传 false。
	var out: Dictionary = {"old": null, "new": null}
	if hand_index < 0 or hand_index >= state.hand.size():
		return out
	var old_card: CardData = state.hand[hand_index]
	var copy: CardData = CardData.from_dict(new_card.to_dict())
	copy.traits = (copy.traits as Array).duplicate()   # 切断与卡库的共享引用
	copy.own_copy = true   # R737：换进来的也是一张「新卡」，别让 draw() 再复制一次
	copy.random_born = random_born
	# R932（店长实报「La 减费的卡用掉之后又变回原价」）：**换实例必须搬家**。
	# 这里以前直接 `state.hand[i] = copy`，把旧对象身上记着的实例级减费
	#（`card_discount`：La 9282 的「本局 -1 费」/ 陨石术 9077 的累减 / 礼帽 6087 的 -2）
	# 连着 `hand_free` / `hand_cost_delta` / `hand_cost_turn` 一起**静默清零** ——
	# 玩家视角就是「这张牌我明明减过费，变一下又要原价了」。
	# 口径与 R737 的改造 / 离场还原一致：卡没离开手牌，记账跟着走。
	_migrate_card_state(old_card, copy)
	state.hand[hand_index] = copy
	if random_born:
		_apply_random_born(copy)
	_invention_refund(side, source_name)
	_log("%s：%s → %s" % [source_name, old_card.card_name, copy.card_name])
	var payload := {"side": side, "index": hand_index, "old": old_card, "new": copy,
			"source": source_name}
	for k in extra:
		payload[k] = extra[k]
	action.emit("transform", payload)
	out["old"] = old_card
	out["new"] = copy
	return out


func _assemble_at_will(side: String) -> String:
	## 「随心组装」9144：把手牌里所有卡变成随机奖励卡（按稀有度概率相等）。
	## R276 新增：变化出的**盟友卡**本回合费用 -1（`state.hand_cost_turn`，回合结束清空、
	## 离手也自动恢复原价）。注意只算**变出来的结果**是盟友的，工事 / 技能 / 效果不减。
	var count := 0
	var cheap := 0
	for i in state.hand.size():
		var pick: CardData = _random_reward_card(side)
		if pick == null:
			continue
		var res: Dictionary = _transform_hand_card(side, i, pick, "随心组装", true)   # R271：随机变化
		var nc: CardData = res.get("new")
		if nc != null and nc.kind == "盟友":
			state.hand_cost_turn[nc] = int(state.hand_cost_turn.get(nc, 0)) + 1
			cheap += 1
		count += 1
	if cheap > 0:
		_log("随心组装：其中 %d 张盟友卡本回合费用 -%d" % [cheap, ASSEMBLE_ALLY_DISCOUNT])
	return "随心组装：变化了 %d 张手牌（%d 张盟友本回合 -%d 费）" % [
		count, cheap, ASSEMBLE_ALLY_DISCOUNT]


func _trait_copies(zone: Array[CardData], tname: String) -> int:


	## 效果区里带该 trait 的卡有几张 —— 即「每回合第 X 次」的 X。
	var n:= 0
	for c: CardData in zone:
		if c.traits.has(tname):
			n += 1
	return n


func _trait_max_value(zone: Array[CardData], tname: String) -> int:


	## 同类效果卡里最高的 value（叠加时按最高的一张结算数值，不求和）。
	var v:= 1
	for c: CardData in zone:
		if c.traits.has(tname):
			v = maxi(v, maxi(1, c.value))
	return v


func _first_with_trait(zone: Array[CardData], tname: String) -> CardData:
	for c: CardData in zone:
		if c.traits.has(tname):
			return c
	return null


func _turn_growth(side: String, tname: String, evt: String, amount: int, from_value: bool) -> int :
	## 回合开始「永久成长」的唯一结算口（夜行 / 精进 / 使魔之力 共用；改机制只动这里）。
	## 本方带 tname 的单位力量 +amount（永久累计，无上限）；from_value=true 时改读该卡自身 value。
	## 返回成长了的单位数（供调用方打日志）。
	var boosted:= 0
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p.owner != side or not p.card.traits.has(tname):
			continue
		var inc:= maxi(1, p.card.value) if from_value else maxi(1, amount)
		p.atk_buff += inc
		boosted += 1
		_log("%s %s：力量 +%d（当前 %d）" % [
			p.card.card_name, tname, inc, p.effective_power()])
		action.emit(evt, {"cell": cell, "card": p.card, "amount": inc,
			"power": p.effective_power()})
	if boosted > 0:
		_log("%s：%d 个单位回合开始成长" % [tname, boosted])
	return boosted


func _night_growth(side: String) -> void :


	## 夜行（夜鸭 9027）：回合开始力量 +卡面 value（永久累计，无上限）。
	_turn_growth(side, NIGHT_GROW_TRAIT, "night_grow", 0, true)


func _mage_growth(side: String) -> void :


	## 精进（白魔法鸭 9021）：回合开始力量 +MAGE_GROW_BUFF（永久累计，无上限，无前置条件）。
	_turn_growth(side, MAGE_GROW_TRAIT, "mage_grow", MAGE_GROW_BUFF, false)


func _on_effect_card_played(side: String, played: CardData) -> void :
	_assemble_tick(side, "effect_played")
	# 幽深回响（9002）：**使用时**把一张同名副本放进抽牌库。
	# ⚠️ 位置必须在 `use_effect()` 的 `state.effects.append()` **之前**（本函数就在那个点被调）：
	#    副本进的是抽牌库、本体随后才入效果区 —— 顺序反了「打一张摸一张」就变成同一张自己。
	if played != null and played.traits.has(ECHO_TRAIT):
		_echo_cast(side, played)



	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	if zone.is_empty():
		return
	var plays:= state.self_effect_plays if side == SIDE_SELF else state.opp_effect_plays
	# 每用一张就该触发的（不受「第 X 次」限制）→ 按效果区张数逐张结算。
	for c: CardData in zone:
		if c.traits.has(ARCANE_TRAIT):
			_arcane_refund(side, maxi(1, c.value))
		if c.traits.has(FAMILIAR_NIGHT_TRAIT):
			_crow_to_hand(side)
	# 镜像（9056）：**每回合前 X 次**使用效果牌时，把该牌的一张同名副本加入本局卡组，**并抽一张卡**。
	# R688（店长口径）：由「每回合第一次」放宽为**可叠加** —— X = 效果区里镜像的张数，
	# 与威慑 / 鸭窝 / 飓风咆哮 / 和风守护同一条「每回合前 X 次」口径（单张时 X=1，行为不变）。
	var mir_n:= _trait_copies(zone, MIRROR_TRAIT)
	if mir_n > 0 and plays <= mir_n:
		_mirror_reflect(side, played)
	# 「每回合第 X 次」：X = 效果区里该类卡的张数 → 本回合**前 X 次**使用效果牌都会触发，每张各一次。
	# 单张时 X = 1（与原来的「每回合第一次」完全一致）；叠几张就放宽到前几次。
	var det_n:= _trait_copies(zone, DETERRENCE_TRAIT)
	if det_n > 0 and plays <= det_n:
		_deterrence(side, _trait_max_value(zone, DETERRENCE_TRAIT))
	var nest_n:= _trait_copies(zone, DUCK_NEST_TRAIT)
	if nest_n > 0 and plays <= nest_n:
		_egg_to_hand("鸭窝（本回合第 %d 次效果牌）" % plays)
	# 疾风之力（9045，R689）：触发源由「己方盟友进入战场」再扩一条「使用效果卡」。
	# ⚠️ 本函数在 `use_effect()` / `_free_effect_play()` 的 `append` **之前**被调 →
	#    打出疾风之力自己时它还不算在效果区，不会自己触发自己（与镜像 / 威慑同口径）。
	_wind_force_tick(side, "使用效果卡")


func _on_turn_first_play(side: String, played: CardData) -> void :



	if side != SIDE_SELF or played == null:
		return
	# R268（用户口径「只由效果卡触发」）：触发源 = **只认效果卡**，技能卡不再触发。
	# 与同一族的「威慑 / 镜像 / 鸭窝」对齐——它们的「每回合前 X 次」也都是效果牌驱动。
	if not played.is_effect():
		return
	# R489：「使用此卡本身不会触发」只否掉**它自己那一条**，不能连带否掉同族的另一张。
	# 此前这里是 `if played.id == 9063 or played.id == 9064: return` —— 后果是
	# **打出和风守护（9064）时飓风咆哮（9063）不触发**。卡面从没写过「A 不触发 B」，
	# 每张只写了自己那条不触发；玩家看到的就是「有些效果卡不一定触发」（用户实测反馈）。
	var skip_roar := played.id == AETHER_ROAR_ID
	var skip_guard := played.id == SPACE_GUARD_ID
	# R692（店长口径「改为每次使用效果卡，叠加改为造成 X 次」）：
	#   ① 不再有「每回合前 X 次」的门槛 —— 本回合**每一次**使用效果卡都触发；
	#   ② 叠加改成**打 X 下**（X = 效果区里本卡的张数），每一下各自重挑目标。
	if not skip_roar:
		var roar_n:= _trait_copies(state.effects, AETHER_ROAR_TRAIT)
		if roar_n > 0:
			var roar_c:= _first_with_trait(state.effects, AETHER_ROAR_TRAIT)
			if roar_c != null:
				for _i in roar_n:
					_aether_roar(roar_c)
	# 和风守护仍是「每回合前 X 次」（本轮没动它）。
	if not skip_guard:
		var sg_n:= _trait_copies(state.effects, SPACE_GUARD_TRAIT)
		if sg_n > 0 and _space_fires < sg_n:
			_space_fires += 1
			var sg_c:= _first_with_trait(state.effects, SPACE_GUARD_TRAIT)
			if sg_c != null:
				_space_guard(sg_c)


func _aether_roar(c: CardData) -> void :
	var dmg:= maxi(1, c.value)
	var foe:= SIDE_OPPONENT
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		if state.board[cell].owner == foe:
			cells.append(cell)
	cells.sort()
	if cells.is_empty():
		_log("飓风咆哮：场上没有敌方单位 → 直击敌方 HP %d 点" % dmg)
		_damage_player(foe, dmg, "飓风咆哮")
		action.emit("aether_roar", {"dmg": dmg, "hits": 0, "hp": dmg})
		return
	var n:= 0
	for cell in cells:
		var q: Placement = state.unit_at(cell)
		if q == null:
			continue
		_hit_unit(q, dmg, "飓风咆哮")
		n += 1
	_log("飓风咆哮：%d 个敌人各受到 %d 点伤害" % [n, dmg])
	_destroy_dead()
	action.emit("aether_roar", {"dmg": dmg, "hits": n})


func _space_guard(c: CardData) -> void :


	var steps:= maxi(1, c.value)
	var best_row:= -1
	var near: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		if state.board[cell].owner != SIDE_OPPONENT:
			continue
		# R277：免疫位移的单位不参与「最靠前」的评选。
		if state.board[cell].card.traits.has(DISPLACE_IMMUNE_TRAIT):
			continue
		if cell.x > best_row:
			best_row = cell.x
			near = [cell]
		elif cell.x == best_row:
			near.append(cell)
	if near.is_empty():
		_log("和风守护：没有可被位移的敌方单位，未生效")
		return
	var t: Vector2i = near[rng.randi() % near.size()]
	var p: Placement = state.unit_at(t)
	var msg:= _knockback(SIDE_SELF, t, steps)
	_log("和风守护：%s" % msg)
	action.emit("space_guard", {"steps": steps, "card": p.card})


func _egg_to_hand(reason: String) -> void :
	var repo:= CardRepo.load_json()
	var base: CardData = repo.get_card(EGG_CARD_ID)
	if base == null:
		_log("%s：找不到鸭蛋（9022）" % reason)
		return
	var egg := _new_own_card(base)
	# R299：手牌满 → 鸭蛋直接进弃牌区
	_grant_to_hand(egg, reason)
	_log("%s：一张「%s」加入手卡" % [reason, egg.card_name])
	action.emit("egg_token", {"card": egg})


func _echo_cast(side: String, played: CardData) -> void :
	## 幽深回响（9002，R688 店长口径）：**使用时**，把一张同名副本放进抽牌库。
	## * 本体照常留在效果区 —— X 数的就是效果区张数，所以这张副本是「下一张」；
	## * 与镜像 9056 的区别：镜像抄的是别人打的牌、还附带抽一张；这里只复制自己、不抽卡，
	##   于是它唯一的滚雪球方式就是「打一张、下回合摸到下一张」；
	## * 敌方没有真实牌库 → 只推进 `opp_deck_count`（与镜像 / 潜袭 `_shadow_split_draw` 同口径）。
	if played == null:
		return
	if side == SIDE_SELF:
		var copy := CardData.from_dict(played.to_dict())
		_deck_add_random(copy)
		_log("幽深回响：一张「%s」加入抽牌库（抽牌库 %d 张）" % [copy.card_name, state.deck.size()])
		action.emit("deck_added", {"card": copy, "side": side})
	else:
		state.opp_deck_count += 1
		_log("幽深回响（敌方）：本局卡组 +1 张「%s」" % played.card_name)


func _echo_tick(side: String) -> void :
	## 幽深回响（9002）：**回合开始时**，对随机敌人造成 1 点伤害，重复 X 次；
	##   卡组每有 10 张卡，本伤害 +2（R1048 店长口径）。
	## * X = 效果区里本卡的张数（`_trait_copies()`，与威慑 / 恐惧化身同一口径）；
	## * 单次伤害 = ECHO_BASE_DMG + ECHO_STEP_DMG × floor(卡组张数 / ECHO_DECK_STEP)，与卡面 value 解耦；
	## * 「卡组」= 完整卡组 `RunState.deck_ids`（跨战斗增删保留），不是本场待抽区 `state.deck`；
	##   敌方没有真实卡组 → 用抽象计数 `state.opp_deck_count` 对称处理。
	## * 每一下**重新挑目标**：这一下把敌人打死了，下一不会继续砸尸体；
	## * 没有敌方单位 → 这一下直击对方 HP（与飓风咆哮同口径，不吞伤害）；
	## * 伤害走 `_hit_unit()`：护盾 / 减伤 / 标记加伤 / 光环照常生效，致死交 `_destroy_dead()`；
	## * 候选格先 `sort()` 再按引擎 rng 取 → 同种子回放可复现（不依赖字典迭代顺序）。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var n:= _trait_copies(zone, ECHO_TRAIT)
	if n <= 0:
		return
	var deck_n: int = RunState.deck_ids.size() if side == SIDE_SELF else state.opp_deck_count
	if side == SIDE_SELF and standalone_deck_size >= 0:
		deck_n = standalone_deck_size
	var dmg: int = ECHO_BASE_DMG + ECHO_STEP_DMG * (deck_n / ECHO_DECK_STEP)
	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var hits:= 0
	for i in n:
		var cells: Array[Vector2i] = []
		for cell: Vector2i in state.board:
			if state.board[cell].owner == foe:
				cells.append(cell)
		cells.sort()
		if cells.is_empty():
			_damage_player(foe, dmg, "幽深回响")
			_log("幽深回响：没有敌方单位 → 第 %d 下直击对方 HP %d 点" % [i + 1, dmg])
			hits += 1
			continue
		var t: Vector2i = cells[rng.randi_range(0, cells.size() - 1)]
		var p: Placement = state.unit_at(t)
		if p == null:
			continue
		# R1010：带 `seg = i` —— X 下打在**同一格**时，界面那条「同格 700ms 只演一次」
		# 会把后面几发全吞掉（用户报「缺少伤害动画」的直接原因）。带 seg 就逐段错开 150ms。
		_hit_unit(p, dmg, "幽深回响", true, false, -1, i)
		_log("幽深回响：第 %d/%d 下 → %s 受 %d 点伤害" % [i + 1, n, p.card.card_name, dmg])
		# R1010：逐下发**自己的**表现事件。
		# ⚠️ 不能再用 `echo` —— 那个事件名是 9102「回响」的专属 payload（cell/card/amount），
		#    本卡原来发 `{times,dmg,side}`，界面按 9102 解读会在**无效格**上画波纹、
		#    还飘一句假的「力量 -0」。事件名分开，两边各读各的。
		action.emit("deep_echo", {"cell": t, "dmg": dmg, "side": side, "seg": i})
		hits += 1
		_destroy_dead()


func _seed_tick(side: String) -> void :
	## 种子（9248，R689）：**回合开始时**破坏效果区里的自己，随机二选一。
	## * X = 效果区里种子的张数 —— 每张各结算一次（卡面「多张可叠加」）；
	## * 「破坏」= 从效果区移除；效果卡没有实体牌位，进不了弃牌区 / 消耗区；
	## * 二选一走引擎 rng → 同种子回放可复现；
	## * 「一张随机卡」= `_random_reward_card()`（本职业奖励池 / 稀有度三等分），
	##   与随心组装 9144 / 库存整理 9184 同源；满手走 `_grant_to_hand()` 的统一口径。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var n:= 0
	for c: CardData in zone:
		if c.id == SEED_ID or c.traits.has(SEED_TRAIT):
			n += 1
	if n <= 0:
		return
	for i in n:
		var target: CardData = null
		for c: CardData in zone:
			if c.id == SEED_ID or c.traits.has(SEED_TRAIT):
				target = c
				break
		if target == null:
			break
		zone.erase(target)
		action.emit("seed_break", {"card": target, "side": side, "index": i + 1, "total": n})
		if rng.randi() % 2 == 0:
			if side == SIDE_SELF:
				state.energy += 1
			else:
				state.opp_energy += 1
			_log("种子：第 %d/%d 张破坏 → 获得 1 点费用（当前 %d）"
					% [i + 1, n, state.energy_of(side)])
			action.emit("seed", {"gain": "energy", "side": side})
		elif side == SIDE_SELF:
			var pick:= _random_reward_card(side)
			if pick == null:
				_log("种子：卡池里没有可加的卡，这一张落空")
				continue
			var copy := _new_own_card(pick)
			copy.affixes = (pick.affixes as Array).duplicate()
			_grant_to_hand(copy, "种子")
			_log("种子：第 %d/%d 张破坏 → 手卡加入「%s」" % [i + 1, n, copy.card_name])
			action.emit("seed", {"gain": "card", "card": copy, "side": side})
		else:
			state.opp_deck_count += 1
			_log("种子（敌方）：第 %d/%d 张破坏 → 卡组 +1" % [i + 1, n])


func _blessed_one(side: String) -> String:
	## 被眷顾者（9249，森林精魄 3 费史诗技能 · R689）：
	##   ① 随机挑**抽牌库**里的一张效果卡，**复制**一份并打出（原卡留在抽牌库）；
	##   ② 回复等于「抽牌库里效果卡张数」的费用。
	## * 复制而非取走：卡面写的是「复制」，所以抽牌库张数不变；
	## * 计数取**打出之前**的快照 —— 复制出来的那张若自己是「幽深回响」，会往抽牌库塞副本，
	##   那是它自己的结算，不该算进本次回费（顺序：先取数 → 再打出 → 最后回费）；
	## * 抽牌库里没有效果卡 → 整件事落空（与记忆药水「没有效果卡就跳过」同口径），日志写清楚；
	## * 打出走 `_free_effect_play()`（与记忆药水 / use_effect 同一条免费生效路径）。
	if side != SIDE_SELF:
		return "被眷顾者：只对己方生效"
	var cand: Array[int] = []
	for i in state.deck.size():
		if state.deck[i].is_effect():
			cand.append(i)
	if cand.is_empty():
		_log("被眷顾者：抽牌库里没有效果卡，效果落空")
		return "抽牌库里没有效果卡"
	var refund:= cand.size()
	var pick: int = cand[rng.randi() % cand.size()]
	var base: CardData = state.deck[pick]
	var copy:= CardData.from_dict(base.to_dict())
	copy.affixes = (base.affixes as Array).duplicate()
	copy.own_copy = true
	_log("被眷顾者：抽牌库随机取「%s」的复制并打出（抽牌库 %d 张 / 效果卡 %d 张）"
			% [copy.card_name, state.deck.size(), refund])
	_free_effect_play(copy, "被眷顾者")
	state.energy += refund
	_log("被眷顾者：回复 %d 点费用（当前 %d）" % [refund, state.energy])
	action.emit("blessed", {"card": copy, "refund": refund})
	return "复制打出「%s」，回复 %d 点费用" % [copy.card_name, refund]


func _mirror_reflect(side: String, played: CardData) -> void :


	if played == null:
		return
	if side == SIDE_SELF:
		# R736（店长口径「按卡面修」）：**先抽、再放副本**。
		# 反过来（先 append 副本再抽）时 `FieldState.draw()` 取牌库**尾** → 抽回的永远是
		# 刚放进去的那张副本，「抽一张卡」等于没发生：牌库张数与内容都不变，玩家只是拿回了
		# 自己刚打出的那张效果牌的复制（店长实报「抽一张卡变成了加一张效果卡到手卡」）。
		# ⚠️ R647 当时写的「先抽后放会白赚一份」是错的：两种顺序都是净 +1 张（复制本身
		#    凭空多一张），差别只在「抽到的是副本、还是牌库里原有的牌」。
		var got:= _draw_many(1)
		_log("镜像：抽一张卡（进手牌 %d 张）" % got)
		var mr_copy := CardData.from_dict(played.to_dict())
		_deck_add_random(mr_copy)
		_log("镜像：将一张「%s」加入本局卡组" % played.card_name)
		action.emit("deck_added", {"card": mr_copy, "side": side})
	else:
		state.opp_deck_count += 1
		_log("镜像（敌方）：本局卡组 +1 张「%s」" % played.card_name)
		# 敌方没有真实牌库 / 手牌，按引擎既有口径只推进抽象计数
		# （与 `_latent_turn_draw` / `_shadow_split_draw` 的敌方分支同口径）。
		_assemble_opponent_draw(1)
		_log("镜像（敌方）：抽一张卡")


func _lone_walk_vanish(side: String) -> CardData:
	## 独行（9189，R406）：随机让**手卡**里一张盟友 / 工事**消失**（本场对战移除 ——
	## `void_count` / `void_cards`，与专注 9122 / 负重减轻 8066 / 新生 9148 同口径：
	## 既不回手牌也不进弃牌区），返回被抹掉的那张（调用方读它的生命 / 力量）。
	##
	## 手卡里没有盟友 / 工事 → 返回 null → 整段落空（这一下就只剩本卡的累积值）。
	## ⚠️ 本函数**只负责消失**，不加成也不结算 ——「含本次」的语义由调用方在伤害之前
	##    读返回值再并进卡里；两件事分开，测试才能分别钉住「抹了哪张」与「加了多少」。
	## ⚠️ 随机走引擎 rng（回放可复现）；敌方没有真实手牌 → 对称落空。
	if side != SIDE_SELF:
		return null
	var pool: Array[int] = []
	for i in state.hand.size():
		var c: CardData = state.hand[i]
		if c == null:
			continue
		if c.kind == "盟友" or c.kind == "工事":
			pool.append(i)
	if pool.is_empty():
		return null
	var pick: int = pool[rng.randi_range(0, pool.size() - 1)]
	var gone: CardData = state.hand[pick]
	state.hand.remove_at(pick)
	state.void_count += 1
	state.void_cards.append(gone)
	_log("独行：随机抹掉手卡「%s」（本场对战移除）" % gone.card_name)
	return gone


func _deterrence(side: String, amount: int) -> void :


	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p != null and p.owner == foe:
			cells.append(cell)
	if cells.is_empty():
		_log("威慑：敌方场上没有单位，未生效")
		return
	var t: Vector2i = cells[rng.randi_range(0, cells.size() - 1)]
	var q: Placement = state.unit_at(t)
	q.atk_debuff += amount
	# 威慑**立即生效**：debuff_stage 直接置 1 → 卡面 / 详情面板马上显示削弱后的力量。
	# 之后持续到该单位所属方的回合结束（= 你下个回合开始之前），由 end_turn 统一清除。
	q.debuff_stage = 1
	_log("威慑：%s 力量 -%d，持续到你下个回合开始（当前 %d）" % [
		q.card.card_name, amount, q.effective_power()])
	action.emit("deterrence", {"cell": t, "card": q.card, "amount": amount,
		"power": q.effective_power()})


func _crow_to_hand(side: String) -> void :


	if side != SIDE_SELF:
		_log("使魔之夜（敌方）：敌方 AI 不使用效果牌")
		return
	var repo:= CardRepo.load_json()
	var base: CardData = repo.get_card(CROW_ID)
	var crow:= _new_own_card(base) if base != null else _fallback_crow()
	# 当回合免费：不改卡本身的费用（那会永久变成 0 费），而是记进「本回合免费」名单，
	# 回合结束随 turn_free 一起清空 → 之后再抽到就是原本的 1 费。
	state.turn_free[crow] = true
	# R299：手牌满 → 乌鸦直接进弃牌区
	_grant_to_hand(crow, "使魔之夜")
	_log("使魔之夜：一张「%s」入手/进弃牌（本回合费用 0）" % crow.card_name)
	action.emit("crow_token", {"card": crow})


func _fallback_crow() -> CardData:
	var c:= CardData.new()
	c.id = CROW_ID
	c.card_name = "乌鸦"
	c.kind = "盟友"
	c.cost = 1
	c.power = 1
	c.health = 1
	c.attack_range = 1
	c.move_speed = 1
	return c


func _arcane_refund(side: String, amount: int) -> void :
	if amount <= 0:
		return
	if side == SIDE_SELF:
		state.energy += amount
	else:
		state.opp_energy += amount
	_log("奥秘精通：回复 %d 点费用（当前 %d）" % [amount, state.energy_of(side)])




func remote_play(card: CardData, cell: Vector2i) -> Placement:
	state.pay_energy(card.cost, SIDE_OPPONENT)
	state.opp_hand_count = maxi(0, state.opp_hand_count - 1)
	# 场地卡（R74）：对称 —— 敌方也能放场地（写进同一张表，同样顶掉旧场地），返回 null。
	# R78 补校验：原来这条路径**完全不看合法性**，敌方能往任何一行放。
	# 现在与玩家侧走同一个判定口（按**卡的生效对象**判，不是按谁在放）。
	# 注意 remote_play 没有 _pay_refund 可退（费用在函数开头已付），
	# 所以这里只「拒放 + 记日志 + _note_card_played」，不动别的结算。
	if card.is_field():
		# R88：写 trait「仅玩家可放置」的场地（维修间 8036 / 改造工厂 8037）**敌方摆不出来**。
		# 理由：它们只对**自己人**生效，敌方摆出来等于给自己人叠血 / 无限叠攻，
		# 玩家完全没牌可打 —— 属于纯单边的地板，不该出现在敌方卡组里。
		# 判据在卡面（不是引擎 id 白名单）→ 加新场地只要写 trait。
		if is_player_only_field(card):
			_log("对方放弃放置场地：%s 只能由玩家放置" % card.card_name)
			_note_card_played(SIDE_OPPONENT, card)
			return null
		var f_aim2 := field_aim(card)
		if not field_place_allowed(cell, f_aim2):
			_log("对方放弃放置场地：%s 是「%s」生效，目标方永远进不去 %s"
				% [card.card_name, f_aim2, cell])
			_note_card_played(SIDE_OPPONENT, card)
			return null
		state.set_field(card, cell, SIDE_OPPONENT)
		_log("对方放置场地：%s 于 %s" % [card.card_name, cell])
		action.emit("field_place", {"cell": cell, "card": card, "side": SIDE_OPPONENT,
			"replaced": false})
		_note_card_played(SIDE_OPPONENT, card)
		return null
	# R484：对称兜底 —— 非单位卡不能作为单位落到对方场上（与 play_from_hand 同一判据）。
	# 联机时若对面客户端把一张效果卡 / 技能卡当随从发过来，这里直接拒绝，
	# 而不是让它在 board 里长出一个 0 血的「效果」实体。
	if not card_may_enter_board(card):
		_log("对方放弃放置：%s 不是单位" % card.card_name)
		_note_card_played(SIDE_OPPONENT, card)
		return null
	# R990 大蒜：对方手牌里的单位同样不能落在封锁格（对称闸门）。
	if (card.kind == "盟友" or card.is_fort()) and state.is_cell_sealed(cell):
		_log("对方放弃放置：%s 落在封锁格 %s" % [card.card_name, cell])
		_note_card_played(SIDE_OPPONENT, card)
		return null
	# R285：敌方同样不许站进我方后排（对称闸门）。费用在函数开头已付、没有退款，
	# 所以这里与「场地拒放」同口径：只记日志 + 记一次出牌，不做别的结算。
	if (card.kind == "盟友" or card.is_fort()) and not hand_place_allowed_for(cell, SIDE_OPPONENT, card):
		_log("对方放弃放置：%s 只能放到对方半场 %s" % [card.card_name, cell])
		_note_card_played(SIDE_OPPONENT, card)
		return null
	var p:= state.place(card, cell, SIDE_OPPONENT)
	_log("对方支付 %d 费用，%s 上场（%s）" % [card.cost, card.card_name, cell])
	action.emit("place", {"cell": cell, "card": card, "side": SIDE_OPPONENT})
	_note_card_played(SIDE_OPPONENT, card)
	return p


func remote_spell(card: CardData, target, side:= SIDE_OPPONENT) -> String:
	if card != null and card.x_cost:
		# R124：敌我同一口径 —— 0 费用也能施放，此时 X = 0（pay_energy(0) 分文不扣）。
		_x_spell_value = maxi(0, state.energy_of(side))
		state.pay_energy(state.energy_of(side), side)
	else:
		state.pay_energy(card.cost, side)
	state.opp_hand_count = maxi(0, state.opp_hand_count - 1)
	var times:= _charge_take(side)
	var detail:= _run_spell_multi(card, target, side, times)
	if times > 1:
		detail = "蓄力 ×%d → %s" % [times, detail]
	_log("对方使用法术 %s → %s" % [card.card_name, detail])
	action.emit("spell", {"card": card, "detail": detail})
	_note_card_played(SIDE_OPPONENT, card)
	return detail


func remote_curse(card: CardData, side:= SIDE_OPPONENT) -> void:
	## R223：对方打出诅咒（无效果）—— 镜像侧只做「扣费用 + 手牌数 -1 + 记一次出牌」，
	## 不进弃牌区（镜像侧不维护对方弃牌堆的具体内容，与 remote_spell 同口径）。
	if card == null:
		return
	state.pay_energy(card.cost, side)
	state.opp_hand_count = maxi(0, state.opp_hand_count - 1)
	_log("对方打出诅咒 %s（无效果）" % card.card_name)
	_note_card_played(side, card)


func _run_spell_multi(card: CardData, target, side: String, times: int) -> String:
	## R591：多段技能结算的**唯一口**（蓄力 9085 / 失控要塞 9161 凭空释放 / 敌方蓄力都走这里）。
	## 「目标跟随」：第一段若把目标击退或移走，第二段仍按**旧格**找单位会直接
	## 「（没有目标）」白丢（冲拳 9217 / 击退 9004 实测）；冲击炮 9163 更隐蔽 ——
	## 旧格空了之后 `_op_deal_damage` 会把伤害溢成「对玩家造成 N 伤害」。
	## 所以每段结算完，只要目标单位**还活着、还在场上**，就把 target 更新到它当前的格子。
	## ⚠️ 目标已死**不跟随**：保持旧格 —— 与「收尾 9104 蓄力第二段溢出到对方 HP」的
	##    既有口径一致（test_engine 的 R49 断言钉着，别顺手改成「死了就落空」）。
	var unit: Placement = null
	if target is Vector2i:
		unit = state.unit_at(target)
	var detail := ""
	for _n in times:
		var d: String = _run_spell_effect(card, target, side)
		detail = d if _n == 0 else "%s；%s" % [detail, d]
		if unit != null and unit.health > 0:
			var now: Vector2i = _cell_of(unit)
			if now != Vector2i(-1, -1):
				target = now
	return detail


func _run_spell_effect(card: CardData, target, side:= SIDE_SELF) -> String:
	## R313：**技能伤害的作用域**。结算期间打开 `_spell_scope`，让 `_hit_unit()` 知道
	## 「这一笔是技能卡打出来的」（快速符文 6043 只认技能，不认效果 / 陷阱 / 反伤）。
	## ⚠️ GDScript 没有 finally → 把函数体整体挪进 `_body`，由这一层无条件收尾，
	##    否则任何一条 `return` 都会把作用域留在打开状态（后面所有伤害都被误算成技能）。
	_spell_scope_depth += 1
	# R670：同一条纪律 —— 作用域开合与「当前施法卡」必须成对，否则界面会拿着一张
	# 十几秒前的旧卡去选图（重复触发时尤其明显）。嵌套（传授 / 连环）存旧值还原。
	var prev_ctx:= _spell_card_ctx
	_spell_card_ctx = card
	var out_det:= _run_spell_effect_body(card, target, side)
	_spell_card_ctx = prev_ctx
	_spell_scope_depth -= 1
	return out_det


func _run_spell_effect_body(card: CardData, target, side:= SIDE_SELF) -> String:
	if card.id in TEACH_IDS:
		return _teach_spell(side)
	match card.id:
		REGRET_CARD_ID:
			# 懊悔（9265，R766）：选弃牌区一张**其他职业卡**让它消失。
			# 弃牌区没有其他职业卡就白打（这张自己仍按「次元」进消耗区，不进弃牌区）。
			if regret_options().is_empty():
				_log("懊悔：弃牌区没有其他职业的卡")
				return "弃牌区没有其他职业的卡"
			regret_pending = true
			_log("懊悔：从弃牌区选择一张其他职业卡（弃牌区 %d 张）" % state.discard.size())
			return "从弃牌区选择一张其他职业卡消失"
		WISH_ID:
			# 许愿（9168，R306）：**从卡组**选一张卡加入手卡 —— 选卡页接管（`wish_pending`），
			# 结算口是 `wish_pick()`。卡组空了就白打（这张卡自己仍按「次元」进消耗区）。
			if state.deck.is_empty():
				_log("许愿：卡组是空的，愿望没有着落")
				return "卡组是空的，什么也没抽到"
			wish_pending = true
			_log("许愿：从卡组选择一张卡加入手卡（卡组 %d 张）" % state.deck.size())
			return "从卡组选一张卡加入手卡"
		FLAME_SWORD_ID:
			# 烈火之剑（9169，R306）：对**每一列最靠前的敌人**各造成 10 点伤害。
			# 「最靠前」= 该列里最靠近我方的那一行（行号最大）；空列跳过。
			# ⚠️ 行 = `cell.x`、列 = `cell.y`（见 battle_scene 的 `_cell_rect`）。
			var fs_dmg: int = _spell_dmg(side, FLAME_SWORD_DMG, card)
			var fs_n := 0
			for fs_col in FieldState.BOARD_COLS:
				var fs_best := Vector2i(-1, -1)
				for fs_row in FieldState.BOARD_ROWS:
					var fs_cell := Vector2i(fs_row, fs_col)
					var fs_u: Placement = state.unit_at(fs_cell)
					if fs_u == null or fs_u.owner == side:
						continue
					if fs_best.x < 0 or fs_row > fs_best.x:
						fs_best = fs_cell
				if fs_best.x >= 0:
					_op_deal_damage(side, fs_dmg, fs_best)
					fs_n += 1
			_log("烈火之剑：%d 列各受到 %d 点伤害" % [fs_n, fs_dmg])
			return "烈火之剑：%d 列各受到 %d 点伤害" % [fs_n, fs_dmg]
		NIGHT_WALK_ID:
			# 夜行（9155，R232）：本回合我方所有卡免费；本回合出牌上限 NIGHT_WALK_MAX 张（含本卡）。
			state.turn_all_free = true
			state.card_play_cap = NIGHT_WALK_MAX
			var nw_left: int = maxi(0, NIGHT_WALK_MAX - state.self_card_plays - 1)
			_log("夜行：本回合所有卡费用为 0；最多还能再使用 %d 张卡" % nw_left)
			return "本回合全部免费（还能再用 %d 张卡）" % nw_left
		CHARGE_UP_ID:
			# 蓄势（9156，R232）：对目标造成此卡当前伤害（value 随剩余费用成长）。
			return str(_op_deal_damage(side, _spell_dmg(side, card.value, card), target))
		SLAY_ID:
			# 猎杀（9205，R393，暗影刺客史诗技能 · 次元）：
			# 基础伤害 = card.value（卡面 22；本局永久成长会把它抬高）。
			# 击杀判据必须在伤害结算**之前**抓目标格子：目标被破坏后拿不到 cell。
			# 只在「目标原本是敌方单位，且结算后那个格子空了」时算击杀 ——
			# 单纯打到 0 血但被「超负荷」留住的敌人不算。
			var hunt_p: Placement = _target_placement(side, target)
			var hunt_cell := Vector2i(-1, -1)
			var hunt_enemy := false
			if hunt_p != null:
				hunt_cell = _cell_of(hunt_p)
				hunt_enemy = hunt_p.owner != side
			var hunt_out := _op_deal_damage(side, _spell_dmg(side, card.value, card), target)
			if hunt_enemy and hunt_cell.x >= 0 and state.unit_at(hunt_cell) == null:
				_spell_kill_damage_growth(card)
			return hunt_out
		8002:
			# R862：基础伤害随难度（0~10 档 = 5，11 档起 = 4）—— 读卡实例 `value`，
			# 由 `card_with_mod()` 烤进去；图鉴 / 非卡组来源的卡仍是原型 5。
			return str(_op_deal_damage(side, _spell_dmg(side, spell_base_of(card), card), target))
		LULLABY_ID:
			# 摇篮曲（9182，R352，全职业公用 5 费史诗技能 · 次元）：
			#   **所有单位**（不分敌我）1 回合不能行动。
			# ⚠️ 「1 回合」对两个阵营是**两种不同的挡法**，不能一律 `_apply_stun`：
			#   * 非施放方（敌方）→ `_apply_stun` 正好挡住**即将到来的**那个敌方回合；
			#   * 施放方（我方）再分两种（R352 用户口径）：
			#     ① 本回合**还没动** → 就地横置，当场交出这一回合的行动权；
			#     ② 本回合**已经动过** → 横置没有意义（本来就没行动权了），
			#        所以改成 `_apply_stun` —— **下个我方回合不能动**，
			#        这样每个单位恰好少一回合，不会因为「已经动过」而免费。
			#     判据为何要排除 frozen / stun_left / sleep_left：那三种情况下 `tapped`
			#     是「被状态挡住」而不是「已经动过」，再叠一层眩晕 = 白扣一回合。
			var lull_n := 0
			var lull_self := 0
			var lull_used_n := 0
			for lull_cell: Vector2i in state.board.keys():
				var lull_p: Placement = state.unit_at(lull_cell)
				if lull_p == null or lull_p.health <= 0:
					continue
				if lull_p.owner == side:
					var lull_used: bool = lull_p.tapped and not lull_p.frozen \
							and lull_p.stun_left <= 0 and lull_p.sleep_left <= 0
					if lull_used:
						_apply_stun(lull_p, "摇篮曲")
						lull_used_n += 1
					elif not lull_p.tapped:
						lull_p.tapped = true
						lull_p.moved = true
						action.emit("tap", {"cell": lull_cell, "card": lull_p.card})
						_log("摇篮曲：%s 就地横置（本回合不能再行动）" % lull_p.card.card_name)
					lull_self += 1
				else:
					_apply_stun(lull_p, "摇篮曲")
				lull_n += 1
			if lull_n == 0:
				_log("摇篮曲：场上没有任何单位，效果落空")
				return "场上没有单位，什么也没发生"
			if lull_used_n > 0:
				_log("摇篮曲：我方 %d 个已经行动过的单位 → 下个我方回合不能行动" % lull_used_n)
			_log("摇篮曲：%d 个单位 1 回合不能行动（其中我方 %d 个）" % [lull_n, lull_self])
			return "%d 个单位 1 回合不能行动（不分敌我）" % lull_n
		FOREST_FRIENDS_ID:
			# 森林的朋友们（9183，R352，全职业公用 0 费稀有技能 · 次元）：
			#   把一张随机**森林精魄**盟友加入手卡，那张卡**本回合**费用 -2。
			# * 随机源走引擎 rng → 同种子同结果、回放可复现（与生命循环 9150 同口径）。
			# * 减费走 `state.hand_cost_turn`（本回合专用表，`end_turn` 清空）；
			#   判据是「这张卡此刻还在手牌里」，离手自动恢复原价，不必逐处清标记。
			# * 手牌满 → 走 `_grant_to_hand` 的通用口径（进弃牌区，不蒸发）。
			var ff_c := _random_forest_ally()
			if ff_c == null:
				_log("森林的朋友们：卡池里没有森林精魄盟友卡")
				return "卡池里没有森林精魄盟友，效果落空"
			var ff_copy := _new_own_card(ff_c)
			ff_copy.affixes = (ff_c.affixes as Array).duplicate()
			if not _grant_to_hand(ff_copy, "森林的朋友们"):
				_log("森林的朋友们：手牌已满 → 「%s」直接进弃牌区" % ff_copy.card_name)
				return "手牌已满，「%s」进了弃牌区" % ff_copy.card_name
			state.hand_cost_turn[ff_copy] = int(state.hand_cost_turn.get(ff_copy, 0)) \
					+ FOREST_FRIENDS_DISCOUNT
			_log("森林的朋友们：手卡加入「%s」，其本回合费用 -%d"
					% [ff_copy.card_name, FOREST_FRIENDS_DISCOUNT])
			return "「%s」加入手卡，其本回合费用 -%d" % [ff_copy.card_name,
					FOREST_FRIENDS_DISCOUNT]
		ANTHEM_ID:
			# 激励乐章（9267，R776，吟游诗人 1 费普通技能）：
			#   **本回合**场上所有己方盟友 +4 力量；原本职业不属于自己的盟友改为 +6。
			# * 无目标（`target_mode` = none）：全场一次性结算，不读 `target`；
			# * 「其他职业」判据复用 `_other_class_card()`（有归属 + 不是当前职业，公用卡不算）；
			# * 场上没有盟友 → 照常吃掉这 1 费并回报「场上没有盟友」，不开空面板。
			return _inspire_anthem(side)
		CALL_ID:
			# 呼唤（9266，R773，吟游诗人 0 费普通技能）：
			#   ① 本场战斗内每回合费用 +1（`_battle_energy_bonus` 累加，叠几张算几层）；
			#   ② 一张随机**其他职业盟友**进手卡：卡面费用恰好比本卡高 1，且它**本场**费用为 0。
			# * 加费这里**额外**给一份当回合的 `state.energy +=`：上限虽然涨了，但本回合的费用
			#   早在 `_begin_turn` 就发完了 —— 不给的话玩家打出这张 0 费卡反而「什么也没多出来」。
			# * 归零走 `state.hand_free`（判据带 `state.hand.has(card)`）→ 离手自动恢复原价。
			# * 手牌满 → `_grant_to_hand` 通用口径（进弃牌区，不蒸发）；那张没进手，
			#   `hand_free` 也无处生效，不必特判。
			_battle_energy_bonus += CALL_ENERGY
			state.energy += CALL_ENERGY
			var cl_c := _random_call_ally(card)
			if cl_c == null:
				_log("呼唤：卡池里没有费用 %d 的其他职业盟友" % (card.cost + CALL_COST_GAP))
				return "费用 +%d；卡池里没有可呼唤的盟友" % CALL_ENERGY
			var cl_copy := _new_own_card(cl_c)
			cl_copy.affixes = (cl_c.affixes as Array).duplicate()
			var cl_got := _grant_to_hand(cl_copy, "呼唤")
			if cl_got:
				state.hand_free[cl_copy] = true
			_log("呼唤：费用 +%d（本局每回合累计 +%d）；%s「%s」（%d 费 → 本局 0 费）" % [
					CALL_ENERGY, _battle_energy_bonus,
					"手卡加入" if cl_got else "手牌已满 → 进弃牌区",
					cl_copy.card_name, cl_c.cost])
			action.emit("call", {"card": cl_copy, "to_hand": cl_got,
					"energy": _battle_energy_bonus})
			if not cl_got:
				return "费用 +%d；手牌已满，「%s」进弃牌区" % [CALL_ENERGY, cl_copy.card_name]
			return "费用 +%d；「%s」加入手卡，其费用本局为 0" % [CALL_ENERGY, cl_copy.card_name]
		RAINBOW_ID:
			# 彩虹诗（9269，R777，吟游诗人 2 费稀有技能）：
			#   随机 3 个不同其他职业，各摇一张「盟友或技能卡」入手，其费用本局 -1。
			# * 「本局 -1」= `state.hand_cost_delta`：表挂在 FieldState 上，一场战斗一个 →
			#   跨回合有效，换层 / 新战斗自然复位（与「呼唤」用 hand_free 只是口径不同）；
			# * 手牌满 → `_grant_to_hand` 通用口径（进弃牌区，不蒸发）：那张按原价躺在弃牌堆，
			#   `cost_of` 的 `hand.has()` 判据自然不生效，抽回手里才 -1 —— 不必特判；
			# * 摇不满 3 张（其他职业池被剧情锁 / 禁卡清空）→ 有几张给几张。
			var rb_list := _roll_rainbow_cards()
			if rb_list.is_empty():
				_log("彩虹诗：卡池里摇不出其他职业的盟友或技能卡")
				return "卡池里没有可借的卡，效果落空"
			var rb_names: Array[String] = []
			var rb_landed := 0
			for rb_c: CardData in rb_list:
				var rb_got := _grant_to_hand(rb_c, "彩虹诗")
				state.hand_cost_delta[rb_c] = int(state.hand_cost_delta.get(rb_c, 0)) + RAINBOW_CUT
				rb_names.append(rb_c.card_name)
				if rb_got:
					rb_landed += 1
			_log("彩虹诗：%d 张%s（%s），各费用本局 -%d" % [
					rb_landed, "加入手卡" if rb_landed == rb_list.size() else "入手 / 弃牌区",
					"、".join(rb_names), RAINBOW_CUT])
			action.emit("rainbow", {"cards": rb_list, "landed": rb_landed,
					"cut": RAINBOW_CUT})
			if rb_landed == rb_list.size():
				return "%d 张加入手卡，其费用本局 -%d" % [rb_landed, RAINBOW_CUT]
			if rb_landed == 0:
				return "手牌已满，%d 张改投弃牌区" % rb_list.size()
			# 手牌只装得下一部分：报实际入手张数，别把进弃牌区的也算成「加入手卡」。
			return "手牌只装下 %d 张（另 %d 张进弃牌区），其费用本局 -%d" % [
					rb_landed, rb_list.size() - rb_landed, RAINBOW_CUT]
		RECRUIT_ID:
			# 招募（9264，R761，吟游诗人 0 费初始技能）：
			#   从**三个其他职业的盟友**里各摇一张当候选，玩家选一张加入手卡。
			# * 候选在**这一刻**定下来（`_recruit_cards`），面板只负责画；
			# * 随机源走引擎 rng → 同种子同结果、回放可复现；
			# * 摇不出来（池子被剧情锁 / 禁卡清空）→ 当回合落空，别开一个空面板。
			var rc_list := _roll_recruit_cards()
			if rc_list.is_empty():
				_log("招募：卡池里摇不出其他职业的盟友")
				return "卡池里没有可招募的盟友，效果落空"
			_recruit_cards = rc_list
			recruit_pending = true
			_log("招募：候选 %d 张（%s）" % [rc_list.size(), "、".join(
					rc_list.map(func(c: CardData) -> String: return c.card_name))])
			action.emit("recruit", {"pending": true, "count": rc_list.size()})
			return "从这 %d 张里选一张加入手卡" % rc_list.size()
		EMERGENCY_POWER_ID:
			# 应急电源（9170，R315，机械之心 0 费史诗技能 · 次元）：
			#   +1 费 → 抽 1 张 → 场上**所有友方单位**各回复 2 点生命（不超过各自最大生命）。
			# * 加费直接 `state.energy +=`（与拆解 8049 同口径：不污染 self_energy_spent，
			#   当回合可超额）；界面靠费用变化的逐帧差值自动飘字。
			# * 回血逐格发 `heal` 动作 → 战斗场景走既有的治疗表现，不新造一套。
			# * 「友方单位」= 该 side 场上的盟友 / 工事（`_side_cells` 只给有单位的格子）。
			state.energy += EMERGENCY_POWER_ENERGY
			var ep_drawn := _draw_many(EMERGENCY_POWER_DRAW)
			var ep_n := 0
			var ep_total := 0
			for ep_cell: Vector2i in _side_cells(side):
				var ep_p: Placement = state.unit_at(ep_cell)
				if ep_p == null or ep_p.owner != side:
					continue
				var ep_before: int = ep_p.health
				ep_p.health = mini(ep_p.card.health,
						ep_p.health + EMERGENCY_POWER_HEAL)
				var ep_gain: int = ep_p.health - ep_before
				ep_n += 1
				if ep_gain > 0:
					ep_total += ep_gain
					action.emit("heal", {"cell": ep_cell, "card": ep_p.card,
							"amount": ep_gain, "health": ep_p.health, "side": side})
			_log("应急电源：+%d 费，抽 %d 张，%d 个友方单位各回复 %d（共 %d）"
					% [EMERGENCY_POWER_ENERGY, ep_drawn, ep_n,
							EMERGENCY_POWER_HEAL, ep_total])
			return "获得 %d 点费用，抽 %d 张卡，%d 个友方单位各回复 %d 点生命" \
					% [EMERGENCY_POWER_ENERGY, ep_drawn, ep_n, EMERGENCY_POWER_HEAL]
		RAPID_ID:
			# 极速（9171，R316，暗影刺客 1 费稀有技能）：
			#   抽 2 张 → 抽到的牌里每有一张「0 费」，本回合所有敌人受到伤害 +1。
			# ⚠️ 「0 费」按**当前费用**算（`cost_of`）：本回合减费 / 免费把它压到 0 也算 ——
			#    玩家看的是手牌上那个数字，不是卡库里的原始费用。
			# ⚠️ 只数**真进手牌**的：手牌满时抽到的牌会直接进弃牌区（`hand_burn`），
			#    那张不算「抽到手里」，与 `_draw_many` 的返回口径一致。
			var rp_before: int = state.hand.size()
			var rp_got := _draw_many(RAPID_DRAW)
			var rp_zero := 0
			for rp_i in range(rp_before, state.hand.size()):
				# R521：X 费卡不算 0 费（否则空手牌时它会白送一层易伤）
				if not state.hand[rp_i].x_cost and cost_of(state.hand[rp_i]) <= 0:
					rp_zero += 1
			if rp_zero > 0:
				_rapid_enemy_bonus += rp_zero * RAPID_PER_ZERO
				_log("极速：抽 %d 张，其中 %d 张 0 费 → 本回合所有敌人受到伤害 +%d（累计 +%d）"
						% [rp_got, rp_zero, rp_zero * RAPID_PER_ZERO, _rapid_enemy_bonus])
			else:
				_log("极速：抽 %d 张，没有 0 费卡 → 敌人易伤不增加（当前 +%d）"
						% [rp_got, _rapid_enemy_bonus])
			action.emit("rapid", {"drawn": rp_got, "zero": rp_zero,
					"bonus": _rapid_enemy_bonus, "side": side})
			return "抽 %d 张（0 费 %d 张），本回合敌人受到伤害 +%d" \
					% [rp_got, rp_zero, _rapid_enemy_bonus]
		NOTE_DO_ID:
			# Do（9277，音符 · 0 费次元）：抽 2 张；下个回合开始 +1 费 + 多抽 1 张。
			# 两条都走既有的「下回合」记账（self_next_energy / self_next_draw），不加新字段。
			var nd_drawn := _draw_many(NOTE_DO_DRAW)
			state.self_next_energy += NOTE_DO_NEXT_ENERGY
			state.self_next_draw += NOTE_DO_NEXT_DRAW
			_log("Do：抽 %d 张；下回合 +%d 费、多抽 %d 张"
					% [nd_drawn, NOTE_DO_NEXT_ENERGY, NOTE_DO_NEXT_DRAW])
			return "抽 %d 张，下回合 +1 费并多抽 1 张" % nd_drawn
		NOTE_RE_ID:
			return _note_re(side, card)
		NOTE_MI_ID:
			return _note_mi(side)
		NOTE_FA_ID:
			return _note_fa(side, target, card)
		NOTE_SOL_ID:
			return _note_sol(side, target, card)
		NOTE_LA_ID:
			return _note_la(side)
		NOTE_SI_ID:
			return _note_si(side, card)
		SPARE_BATTERY_ID:
			# 备用电池（9288，R873，机械之心 0 费稀有技能）：当前费用**设为** 2。
			# * 严格按卡面「变为 2」实现 —— 原本 5 点也照降，这是卡的设计代价（先花光再打）。
			# * 不碰 `self_energy_spent`：那是「本回合已花掉多少」的记录（暗影之刃 9111 读它），
			#   重设当前费用不等于把花掉的费用退回去。
			# * 差值只用来出提示文案 / 飘字，逻辑分支不看它 —— 「已经是 2」照样算打出成功。
			var sb_before: int = state.energy if side == SIDE_SELF else state.opp_energy
			if side == SIDE_SELF:
				state.energy = SPARE_BATTERY_ENERGY
			else:
				state.opp_energy = SPARE_BATTERY_ENERGY
			var sb_delta: int = SPARE_BATTERY_ENERGY - sb_before
			_log("备用电池：费用 %d → %d（差值 %d）" % [sb_before, SPARE_BATTERY_ENERGY, sb_delta])
			action.emit("spare_battery", {"before": sb_before, "after": SPARE_BATTERY_ENERGY,
					"delta": sb_delta, "side": side})
			if sb_delta == 0:
				return "费用已经是 %d 点，没有变化" % SPARE_BATTERY_ENERGY
			return "费用 %d → %d" % [sb_before, SPARE_BATTERY_ENERGY]
		SOW_ID:
			# 播种（9289，R873，森林精魄 1 费稀有技能）：下个回合开始 +2 费、多抽 1 张。
			# * 只**记账**，本回合一点费用都不回 —— 卡面写的是「下回合」，当回合不变。
			# * 重复打出 / 蓄力双发 → 两个字段各自 `+=`，额度叠加，各算各的。
			# * 敌方没有真实手牌体系 → 只记费用那半边（与活力转移对称保留同口径）。
			if side == SIDE_SELF:
				state.self_next_energy += SOW_NEXT_ENERGY
				state.self_next_draw += SOW_NEXT_DRAW
				_log("播种：下个回合开始 +%d 费、多抽 %d 张（记账 %d 费 / %d 张）" % [
						SOW_NEXT_ENERGY, SOW_NEXT_DRAW,
						state.self_next_energy, state.self_next_draw])
				action.emit("sow", {"energy": SOW_NEXT_ENERGY, "draw": SOW_NEXT_DRAW,
						"side": side})
				return "下个回合开始时获得 %d 点费用，抽 %d 张卡" % [SOW_NEXT_ENERGY, SOW_NEXT_DRAW]
			state.opp_next_energy += SOW_NEXT_ENERGY
			_log("播种（敌方）：对方下个回合开始 +%d 费（敌方无手牌 → 不抽卡）" % SOW_NEXT_ENERGY)
			action.emit("sow", {"energy": SOW_NEXT_ENERGY, "draw": 0, "side": side})
			return "对方下个回合开始时获得 %d 点费用" % SOW_NEXT_ENERGY
		LASER_SWEEP_ID:
			# 与激发 8077 / 风妖精 6042 同口径：逐格走 `_hit_unit`（护盾 / 减伤 / 光环照常），
			# 致死统一交 `_destroy_dead()`；格子先排序，回放 / 同种子必须逐帧一致。
			# 只打**场上的敌方单位**，不直击敌方 HP（没有单位时效果落空）。
			var ls_dmg: int = _spell_dmg(side, LASER_SWEEP_DMG, card)
			var ls_cells: Array[Vector2i] = []
			for ls_cell: Vector2i in state.board:
				var ls_u: Placement = state.board[ls_cell]
				if ls_u != null and ls_u.owner != side:
					ls_cells.append(ls_cell)
			if ls_cells.is_empty():
				_log("激光扫射：场上没有敌方单位，效果落空")
				return "场上没有敌人"
			ls_cells.sort()
			var ls_hits := 0
			for ls_c2: Vector2i in ls_cells:
				var ls_q: Placement = state.board.get(ls_c2, null)
				if ls_q == null or ls_q.health <= 0:
					continue
				_hit_unit(ls_q, ls_dmg, "激光扫射")
				ls_hits += 1
			_destroy_dead()
			_log("激光扫射：对所有敌人造成 %d 点伤害（%d 个目标）" % [ls_dmg, ls_hits])
			return "对所有敌人造成 %d 点伤害（%d 个目标）" % [ls_dmg, ls_hits]
		REFLEX_ID:
			# 身法（9173，R317，暗影刺客 1 费稀有技能）：
			#   抽 5 张 → **这回合结束为止不能使用盟友和工事卡**。
			# ⚠️ 锁只到本回合：`end_turn` 清（与本回合其它一次性 buff 同组）。
			# ⚠️ 已经打出的单位不受影响，也不能再被打出 —— 只拦「继续铺场」。
			var rf_drawn := _draw_many(REFLEX_DRAW)
			_no_unit_play_this_turn = true
			_log("身法：抽 %d 张；本回合不能再使用盟友和工事卡" % rf_drawn)
			action.emit("reflex", {"drawn": rf_drawn, "side": side})
			return "抽 %d 张；本回合不能使用盟友和工事卡" % rf_drawn
		ELIMINATE_ID:
			# 淘汰（9174，R317，机械之心 1 费史诗技能）：
			#   从卡组选一张盟友 / 工事变成「素体」→ **然后**抽 4 张（R966 起真的按这个顺序）。
			# ⚠️ 抽牌必须排在选卡**之后**：原来「先抽 4 张再开面板」，抽走的那几张直接从候选里
			#    消失 —— 卡组里只剩 4 张盟友时会**必然落空**，而且与卡面语序相反。
			# ⚠️ 敌方 AI 不用这张（改玩家牌组是玩家侧决策，与专注 9122 / 负重减轻同口径）：
			#    它只结算抽牌，不开面板。
			if side != SIDE_SELF:
				return "抽 %d 张" % _draw_many(ELIMINATE_DRAW)
			var el_opts := eliminate_options()
			if el_opts.is_empty():
				_log("淘汰：卡组里没有盟友或工事，效果落空（抽牌照给）")
				return "抽 %d 张；卡组里没有盟友或工事" % _draw_many(ELIMINATE_DRAW)
			eliminate_pending = true
			eliminate_draw_pending = ELIMINATE_DRAW
			_log("淘汰：从卡组选一张盟友或工事（共 %d 张可选）→ 选完抽 %d 张"
					% [el_opts.size(), ELIMINATE_DRAW])
			action.emit("eliminate_pending", {"count": el_opts.size(),
					"drawn": 0, "draw_after": ELIMINATE_DRAW})
			return "从卡组选一张盟友或工事变成素体，然后抽 %d 张" % ELIMINATE_DRAW
		ENERGY_MATTER_ID:
			# 能量物质（9299，R957h，机械之心 1 费普通技能）：
			#   从卡组选**一张**变成「聚能炮击」→ **然后**抽 1 张（R966 先变后抽；R967 两张 → 一张）。
			# ⚠️ 敌方 AI 不用这张（改玩家牌组是玩家侧决策）：只结算抽牌，不开面板。
			if side != SIDE_SELF:
				return "抽 %d 张" % _draw_many(1)
			if state.deck.is_empty():
				_log("能量物质：卡组是空的，只剩抽牌")
				return "抽 %d 张；卡组是空的" % _draw_many(1)
			energy_matter_pending = true
			energy_matter_draw_pending = 1
			_log("能量物质：从卡组选 %d 张变成聚能炮击 → 选完抽 1 张" % ENERGY_MATTER_PICK)
			action.emit("energy_matter_pending",
					{"count": state.deck.size(), "drawn": 0, "draw_after": 1,
					"max": ENERGY_MATTER_PICK})
			return "从卡组选 %d 张变成聚能炮击，然后抽 1 张" % ENERGY_MATTER_PICK
		INVENTORY_ID:
			# 库存整理（9184，R370，机械之心 1 费史诗技能）：
			#   从卡组随机两张 → 各原位换成一张随机卡，直接结算、不开任何面板。
			return _inventory_sort(side)
		UPGRADE_ID:
			# 升级 8027（R82，机械之心）：改造一个己方盟友或工事。
			# 走 _run_spell_effect 而不是 use_spell 的分支 → 蓄力（9085）叠它会叠多次，
			# 与「连刺 / 火焰箭」等普通技能同一口径。
			return _upgrade_unit(target, side)
		ARMOR_PLATE_ID:
			# 加厚装甲 8044（R95，机械之心）：改造一个己方**盟友** → +4 生命（算一层改造）。
			return _armor_plate(target, side)
		SHARED_SHIELD_ID:
			# 共享护盾 8069（R269，机械之心）：己方盟友挂字段「共享护盾」+ 一层改造。
			return _shared_shield(target, side)
		OVERLOAD_ID:
			# 过载 8030（R85，机械之心）：从牌库随机一张盟友改成双动。无目标、不可选。
			return _overload_grant(side)
		PROD_ORDER_ID:
			# 生产订单 8048（R96，机械之心）：往抽牌堆加两张改造过的「素体」。无目标、不可选。
			return _production_order(side)
		DEMOLISH_ID:
			# 拆解 8049（R97，机械之心）：破坏自己一个己方盟友/工事，回 3 费，手牌+素体；
			# 被改造则额外手牌+升级。需要 target（棋盘单位格）。
			return _demolish(target, side)
		REORG_ID:
			# 重组 8051（R99，机械之心）：回复一个己方盟友/工事至满生命。
			return _reorganize(target, side)
		TRANSCEND_ID:
			# 超越极限 8053（R99，机械之心）：给一个己方盟友/工事挂超负荷 + 算一层改造。
			return _transcend(target, side)
		REBOOT_ID:
			# 重启 8054（R100，机械之心）：将己方一个盟友/工事返回手卡（0 费，离手重置）。
			return _reboot(target, side)
		ENERGY_CANNON_ID:
			# 聚能炮击 9145（R202，机械之心）：造成 ENERGY_CANNON_DMG 点伤害；
			# 2026-12-11 口径：**上一张技能卡不是本卡**时才抽 1 张（连发不再白嫖过牌）。
			# R341 量产型谟涅摩叙涅 8075：**每回合一次** → 这一发伤害 +MASS_MNEMOSYNE_DMG。
			# 顺序：**先判额度（顺带把额度用掉）→ 再算伤害 → 再判抽牌**。额度只在这里扣一次。
			var ec_bonus:= _mass_mnemosyne_cannon_bonus(side)
			var ec_total:= _spell_dmg(side, ENERGY_CANNON_DMG + ec_bonus, card)
			# R465 折射炮 9211：主目标那一格必须在**扣血之前**记下来 ——
			# `_op_deal_damage` 打完就会 `_destroy_dead()`，事后再问「主目标是谁」只剩空格。
			var ec_main_cell:= _cell_of(_target_placement(side, target))
			var ec_dmg:= _op_deal_damage(side, ec_total, target)
			# 折射：除主目标外，额外对一个随机其他敌方单位造成**等量**伤害（没折射炮 → 空串）。
			var ec_refr:= _refract_extra_shot(side, ec_main_cell, ec_total)
			# 2026-12-11：判据读 `state.last_skill_card`（残像在 `_note_card_played` 开头写），
			#   此刻它正是「上一张技能卡」；只认技能卡，中间穿插盟友/工事不重置。
			#   side 不是玩家侧时保持旧行为（那一侧本来就没有 last_skill_card 链）。
			var ec_prev_skill: CardData = state.last_skill_card if side == SIDE_SELF else null
			var ec_skip_draw: bool = ec_prev_skill != null and ec_prev_skill.id == ENERGY_CANNON_ID
			# R271 量产型谟涅摩叙涅 8075：**因这张卡自身效果抽到的那张卡**费用 -1。
			# 抽牌后手牌末尾就是刚抽到的那张（手牌满时 _draw_many 不抽，长度不变 → 不结算）。
			# R341：减费与伤害加成共用额度 → 只认 `ec_bonus > 0` 且真抽到了牌的那一发。
			var ec_before:= state.hand.size()
			var ec_draw: int = 0
			if not ec_skip_draw:
				ec_draw = _draw_many(1)
				if ec_bonus > 0 and state.hand.size() > ec_before:
					_cannon_draw_discount(side, state.hand[state.hand.size() - 1])
			if ec_skip_draw:
				return "%s%s；上一张技能卡是聚能炮击 → 不抽牌" % [ec_dmg, ec_refr]
			return "%s%s；抽 %d 张" % [ec_dmg, ec_refr, ec_draw]
		BREAKTHROUGH_ID:
			# 集中突破 9162（R290，机械之心）：造成 BREAKTHROUGH_DMG 点伤害，
			# 场上己方单位每有 1 层改造，伤害 +BREAKTHROUGH_PER_STACK。
			# 加成并进 **base** 再走 `_spell_dmg()` —— 附魔 / 魔法塔 / 荧光草 / 鸭之眼
			# 照常作用在「含改造加成」的总伤害上（与蓄势读 card.value 同一口径）。
			var bt_stacks:= _side_upgrade_stacks(side)
			var bt_base:= BREAKTHROUGH_DMG + bt_stacks * BREAKTHROUGH_PER_STACK
			if bt_stacks > 0:
				_log("集中突破：场上己方改造 ×%d → 伤害 %d + %d = %d" % [
					bt_stacks, BREAKTHROUGH_DMG,
					bt_stacks * BREAKTHROUGH_PER_STACK, bt_base])
			return str(_op_deal_damage(side, _spell_dmg(side, bt_base, card), target))
		IMPACT_CANNON_ID:
			# 冲击炮 9163（R290，机械之心）：造成 IMPACT_CANNON_DMG 点伤害，
			# 并把目标击退 IMPACT_CANNON_STEPS 格。
			# 顺序 = 先伤害再击退：目标被这一发打死后 `_target_placement()` 已经是 null，
			# 自然跳过击退（不会对着空格推）。
			# 击退走唯一口 `_knockback()`：位移免疫（赫菲斯托斯）/ 被己方单位挡住 /
			# 朝目标所属方后排 —— 三条规则与击退 / 暗影锁链完全同源。
			var ic_msg:= _op_deal_damage(side, _spell_dmg(side, IMPACT_CANNON_DMG, card), target)
			if _target_placement(side, target) == null:
				return "%s；目标被击破" % ic_msg
			_log("冲击炮：%s，随后击退 %d 格" % [ic_msg, IMPACT_CANNON_STEPS])
			return "%s；%s" % [ic_msg, _knockback(side, target, IMPACT_CANNON_STEPS)]
		BRAWL_ID:
			# 乱打 9215（R473，武术大师「学点简单的」）：对**随机 2 个敌人**各造成
			# BRAWL_DMG 点伤害；敌人不足 2 个时有多少打多少，一个都没有就落空。
			return _brawl(side, card)
		FLYING_KICK_ID:
			# 飞踢 9216（R473，武术大师「学点真本事」，2 场战斗后到手）：
			# FLYING_KICK_DMG 点伤害；**击杀则溢出不丢弃**，沿同一列继续传递（践踏）。
			return _flying_kick(side, target, card)
		RUSH_PUNCH_ID:
			# 冲拳 9217（R473，武术大师「要学就学绝技」，2 场精英 / Boss 后到手）：
			# 主目标 RUSH_PUNCH_DMG 点 + 击退 RUSH_PUNCH_STEPS 格；
			# 其余每个敌方单位各吃 RUSH_PUNCH_SPLASH 点。
			return _rush_punch(side, target, card)
		BLADE_GIFT_ID:
			# 辅助刃 9164（R291，机械之心）：己方盟友获得改造（力 +2）+「死亡」死亡回收自己。
			return _blade_gift(target, side)
		DUPLICATE_ID:
			# 复制术 9165（R291，机械之心）：复制己方一个盟友 / 工事两份到手卡（带「次元」，本回合 0 费）。
			return _duplicate_spell(target, side)
		MERGE_ID:
			# 合体 9167（R298，机械之心）：素体消失 → 目标获得改造（+素体的力量 / 生命）。
			# 面板路径的素体已由 `merge_pick()` 抹掉并记在 merge_body_* 上；
			# 失控要塞 9161 凭空释放 / 蓄力叠第二次时没有预取 → 按卡组顺序自动再取一张。
			return _merge_spell(target, side)
		SCRAP_ID:
			# 报废 8071（R271，机械之心）：手牌里其他所有卡变成聚能炮击（本回合 0 费）。
			return _scrap_hand(side)
		ASSEMBLE_ID:
			# 随心组装 9144（R202，机械之心）：手牌里所有卡变成随机奖励卡。
			return _assemble_at_will(side)
		BLESSED_ID:
			# 被眷顾者 9249（R689，森林精魄 3 费史诗技能）：
			# 复制抽牌库一张效果卡打出 + 回复等于抽牌库效果卡张数的费用。
			return _blessed_one(side)
		BATCH_UPGRADE_ID:
			# 集体改造 8031（R86 → R394）：手牌 + 卡组里所有盟友 / 工事 +3 生命。
			return _batch_upgrade(side)
		BATCH_TRANSFER_ID:
			# 批量传输 8040（R90，机械之心）：手牌里所有盟友 / 工事 +1 费 / +3 力 / +6 血
			# （烤进副本、本场战斗永久），**然后抽 1 张**。无目标、不可选。
			# ⚠️ 走 `_run_spell_effect` → 蓄力（9085）叠它会叠多次（抽多张牌），
			# 与「集体改造」等普通技能同一口径。
			return _batch_transfer(side)
		BARRIER_ID:
			# 能量屏障 8033（R87）：从抽牌堆随机改造一张还没护盾的盟友 / 工事。无目标。
			return _energy_barrier(side)
		SELF_REPAIR_ID:
			# 自我修复 8035（R87）：改造场上一个己方盟友 → +2 最大生命 + 每回合回 4。
			return _self_repair(target, side)
		9003:
			return str(_op_deal_damage(side, _spell_dmg(side, 15, card), target))
		9004:
			# R721：完整后退 2 格不追加伤害；被单位 / 边界 / 非法落点挡在 0 或 1 格时
			# 再补 8 点撞击伤害。位移免疫不进入伤害分支（那不是「被阻挡」）。
			return _knockback_card(side, target, card)
		9005:
			# R663：新增「自己效果卡区有至少 2 张卡时，回复 1 点费用」（先抽牌再加费，
			# 与卡面语序一致；两种顺序对效果区张数没有影响）。
			if side == SIDE_SELF:
				var ws_got:= _draw_many(2)
				var ws_rb:= _wisdom_rebate(side)
				if ws_rb > 0:
					return "抽了 %d 张牌，效果区 %d 张 → 回复 %d 点费用" % [
							ws_got, state.effects.size(), ws_rb]
				return "抽了 %d 张牌" % ws_got
			var m:= 0
			for i in 2:
				if state.opp_deck_count > 0:
					_assemble_opponent_draw(1)
					state.opp_deck_count -= 1
					m += 1
			var ws_rb_o:= _wisdom_rebate(side)
			if ws_rb_o > 0:
				return "对方抽了 %d 张牌（效果区 %d 张 → 回复 %d 点费用）" % [
						m, state.enemy_effects.size(), ws_rb_o]
			return "对方抽了 %d 张牌" % m
		9006:
			return _chain_lightning(_spell_dmg(side, 11, card), target)
		FIREBALL_ID:
			return _blast(_spell_dmg(side, 20, card), target, 1)
		9010:
			var wp:= _target_placement(side, target)
			if wp == null:
				return "（没有目标）"
			wp.atk_debuff += 9
			# R143：与威慑 / 敲晕 / 幻影斗篷 / 回响同源 —— **当场生效**（stage=1）。
			# 卡面 / 详情面板立刻显示削弱后的力量，持续到该单位所属方的回合结束
			# （= 我下个回合开始之前恢复）。此前这里留空 debuff_stage、交给
			# `_arm_debuffs` 在**对方回合开始**才置 1 → 玩家「这回合用了当场看不见」。
			wp.debuff_stage = 1
			_log("%s 被削弱：力量 -9（持续到你下个回合开始）" % wp.card.card_name)
			return "%s 攻击力 -9" % wp.card.card_name
		9011:
			var fp:= _target_placement(side, target)
			if fp == null:
				return "（没有目标）"
			var dealt:= _hit_unit(fp, _spell_dmg(side, 3, card), "寒冰箭")
			if fp.health <= 0:
				_destroy_dead()
				return "%s 冰碎（-%d）" % [fp.card.card_name, dealt]
			_apply_frozen(fp, "寒冰箭")
			return "%s -%d 且被冰封" % [fp.card.card_name, dealt]
		2001, 7201, 7501:
			return str(_op_deal_damage(side, _spell_dmg(side, 3, card), target))
		2002, 7202:
			return str(_op_heal(side, 4, target))
		2003:
			if side == SIDE_SELF:
				return "抽了 %d 张牌" % _draw_many(2)
			var m2:= 0
			for i in 2:
				if state.opp_deck_count > 0:
					_assemble_opponent_draw(1)
					state.opp_deck_count -= 1
					m2 += 1
			return "对方抽了 %d 张牌" % m2
		2004:
			return str(_op_deal_damage(side, _spell_dmg(side, 2, card), null))
		9035:
			return str(_op_deal_damage(side, _spell_dmg(side, COORD_ATTACK_DMG, card), target))
		9037:
			return _forest_guard(side, target)
		9041:
			return _quick_strike(side)
		9042:
			return _bite(side, target)
		9043:
			return _ice_wall(side, target)
		9050:
			return _whale_wrath(side, target, card)
		9051:
			return _nature_force(side)
		9053:
			return _tenacity(side)
		9054:
			return _dragon_breath_spell(side, target, card)
		9055:
			return _frenzy(side, target)
		9060:
			return _aether_barrier(side)
		9071:
			return _iron_fence(side, target)
		CHARGE_SPELL_ID:
			return _charge_spell(side)
		METEOR_SHOWER_ID:
			return _meteor_shower(side, card)
		LINK_SLASH_ID:
			return _link_slash(side, target, card)
		BARRAGE_ID:
			return _barrage(side, card)
		ENCORE_ID:
			return _encore(side, card)
		ENCOUNTER_ID:
			return _encounter_card(side)
		IMPROV_ID:
			return _improvisation(side)
		GRAND_CHORUS_ID:
			return _grand_chorus(side)
		NOTE_ID:
			return _note_spell(side)
		RAID_SPELL_ID:
			return str(_op_deal_damage(side, _spell_dmg(side, _raid_dmg(side), card),
					target))
		FIRE_WALL_SPELL_ID:
			return _fire_wall_spell(side, target, card)
		METEOR_ID:
			return _meteor(side, target, card)
		REVIVE_ID:
			return _revive_spell(side)
		OVERHAUL_ID:
			return _overhaul_spell(side)
		GOLEM_SPELL_ID:
			return _golem_spell(side, target)
		GOUGE_ID:
			var gg_s := str(_op_deal_damage(side, _spell_dmg(side, GOUGE_DMG, card), target))
			if side == SIDE_SELF:
				var gg_c := _fetch_skill_from_deck(1)
				gg_s += "；连刺：%s" % (("卡组 0 费技能卡「%s」加入手卡" % gg_c.card_name) if gg_c != null else "卡组里没有 0 费技能卡")
			return gg_s
		BOUNCE_KNIFE_ID:
			return _bounce_knife(side, target, card)
		STUN_BLOW_ID:
			var st_p := _target_placement(side, target)
			if st_p == null:
				return "（没有目标）"
			var st_d := _hit_unit(st_p, _spell_dmg(side, STUN_BLOW_DMG, card), "敲晕")
			var st_s := "%s -%d" % [st_p.card.card_name, st_d]
			if st_p.health > 0:
				st_p.atk_debuff += STUN_BLOW_DEBUFF
				st_p.debuff_stage = 1
				st_s += "，力量 -%d" % STUN_BLOW_DEBUFF
				_log("敲晕：%s 力量 -%d（当前 %d），持续到它的回合结束" % [
						st_p.card.card_name, STUN_BLOW_DEBUFF, st_p.effective_power()])
				action.emit("stun_blow", {"cell": _cell_of(st_p), "card": st_p.card,
						"amount": STUN_BLOW_DEBUFF, "power": st_p.effective_power(),
						"label": "敲晕"})
			_destroy_dead()
			return st_s
		LONE_WALK_ID:
			# 独行（9189，R406）：7 伤 + 本回合力量 -1，并把「随机消失的手卡」永久并进来。
			# ⚠️ 顺序是硬约束：**先消失、再打伤害** —— 用户口径「含本次」= 这一下就要
			#    吃到刚消失那张卡的生命 / 力量，否则第一次永远是白板 7 伤。
			var lw_p: Placement = _target_placement(side, target)
			if lw_p == null:
				return "（没有目标）"
			var lw_gone: CardData = _lone_walk_vanish(side)
			if lw_gone != null:
				# 生命 / 力量读的是**卡面当前值**（含改造 / 附魔烤进去的数值）——
				# 与卡面显示一致，不做任何减免换算。
				card.lone_dmg_bonus += maxi(0, lw_gone.health)
				card.lone_str_bonus += maxi(0, lw_gone.power)
				_log("独行：手卡「%s」并入本卡 → 伤害 +%d、降力 +%d（累计 %d / %d）" % [
						lw_gone.card_name, lw_gone.health, lw_gone.power,
						card.lone_dmg_bonus, card.lone_str_bonus])
			else:
				_log("独行：手卡里没有盟友或工事 → 本次不消失任何卡（只按累积值结算）")
			# R625（店长口径：「伤害显示不正常，实际打出伤害正常，需要做特效」）：
			# 把「吞了哪一张、并进去多少」单独报给界面 —— 吞卡在**伤害之前**发生，
			# 演出也就有先后：先看见手卡被吸走、数值并进去，再看见这一下打出去多少。
			# ⚠️ 事件只带表现所需的数据，一个数值都不改；`name` 为空 = 手卡里没有
			#    盟友 / 工事（落空），界面据此报一句，而不是硬演一次吞卡。
			action.emit("lone_walk", {
					"cell": _cell_of(lw_p),
					"name": lw_gone.card_name if lw_gone != null else "",
					"kind": lw_gone.kind if lw_gone != null else "",
					"health": lw_gone.health if lw_gone != null else 0,
					"power": lw_gone.power if lw_gone != null else 0,
					"dmg_bonus": card.lone_dmg_bonus,
					"str_bonus": card.lone_str_bonus})
			var lw_dmg: int = _hit_unit(lw_p, _spell_dmg(side,
					LONE_WALK_DMG + card.lone_dmg_bonus, card), "独行")
			var lw_s := "%s -%d" % [lw_p.card.card_name, lw_dmg]
			if lw_p.health > 0:
				# 降力与敲晕 / 威慑同源：atk_debuff + debuff_stage=1（立即生效，
				# 该单位所属方回合结束时清除）。「永久」只针对**这张卡降多少**。
				var lw_n: int = LONE_WALK_DEBUFF + card.lone_str_bonus
				lw_p.atk_debuff += lw_n
				lw_p.debuff_stage = 1
				lw_s += "，力量 -%d" % lw_n
				_log("独行：%s 力量 -%d（当前 %d），持续到它的回合结束" % [
						lw_p.card.card_name, lw_n, lw_p.effective_power()])
				action.emit("stun_blow", {"cell": _cell_of(lw_p), "card": lw_p.card,
						"amount": lw_n, "power": lw_p.effective_power(),
						"label": "独行"})
			_destroy_dead()
			if lw_gone != null:
				lw_s += "；手卡「%s」消失" % lw_gone.card_name
			return lw_s
		SPIN_DRAW_ID:
			# R846（用户口径）：先对一个目标造成 X 伤，再抽 X 张（X = 本回合**其他**卡张数），
			# 抽到的牌本回合结束不丢弃。顺序是「先伤后抽」：伤害走 _spell_dmg（吃技能加成），
			# 抽牌走 _assemble_draw_one（手牌满即停，与批量传输 / 起手式同口径）。
			if side != SIDE_SELF:
				return "（回转：敌方 AI 不使用这张卡）"
			if _target_placement(side, target) == null:
				return "（回转：需要指定一个目标）"
			var sp_n := state.self_card_plays
			var sp_msg := ""
			if sp_n > 0:
				sp_msg = _op_deal_damage(side, _spell_dmg(side, sp_n, card), target)
			var sp_got := 0
			for sp_i in sp_n:
				var sp_c: CardData = _assemble_draw_one()
				if sp_c == null:
					break
				if not state.turn_keep.has(sp_c):
					state.turn_keep.append(sp_c)
				sp_got += 1
			_log("回转：本回合已用 %d 张其他卡 → %s；抽 %d 张（本回合结束不丢弃）" % [
					sp_n, sp_msg, sp_got])
			return "%s；抽了 %d 张牌（本回合不丢弃）" % [sp_msg, sp_got]
		SNEAK_ID:
			var sn_p := _target_placement(side, target)
			if sn_p == null:
				return str(_op_deal_damage(side, _spell_dmg(side, SNEAK_DMG, card), null))
			var sn_base := SNEAK_FULL_DMG if sn_p.health >= sn_p.card.health else SNEAK_DMG
			if sn_base == SNEAK_FULL_DMG:
				_log("偷袭：%s 处于满血 → 改为 %d 点伤害" % [sn_p.card.card_name, SNEAK_FULL_DMG])
			return str(_op_deal_damage(side, _spell_dmg(side, sn_base, card), target))
		COMBO_TRICK_ID:
			# R442：两档都按**其他卡**（`_note_card_played` 在结算之后记卡，此刻天然不含本卡）。
			#   两档独立：4 张其他卡时「抽 1」与「改为 10 伤」同时生效。
			var ct_plays := state.self_card_plays if side == SIDE_SELF else state.opp_card_plays
			var ct_full := ct_plays >= COMBO_TRICK_NEED
			var ct_base := COMBO_TRICK_FULL_DMG if ct_full else COMBO_TRICK_DMG
			var ct_s := str(_op_deal_damage(side, _spell_dmg(side, ct_base, card), target))
			if ct_full:
				_log("连环戏法：已用 %d 张其他卡 → 改为 %d 点伤害" % [ct_plays, COMBO_TRICK_FULL_DMG])
			if ct_plays >= COMBO_TRICK_DRAW_NEED:
				_log("连环戏法：已用 %d 张其他卡 → 抽 1 张" % ct_plays)
				if side == SIDE_SELF and _assemble_draw_one() != null:
					ct_s += "；抽 1 张"
			return ct_s
		OPENING_MOVE_ID:
			# 起手式 9119（R104）：1 费，对目标 OPENING_MOVE_DMG 伤 → **抽 2 张**（玩家侧才抽）。
			var om_s := str(_op_deal_damage(side, _spell_dmg(side, OPENING_MOVE_DMG, card),
					target))
			if side != SIDE_SELF:
				return om_s
			var om_got := _draw_many(OPENING_MOVE_DRAW)
			_log("起手式：结算后抽 %d 张卡" % om_got)
			return om_s + ("；抽 %d 张" % om_got)

		SHADOW_STRIKE_ID:
			# 影袭 9120（R108）：1 费稀有；对目标 8 伤 → 若**含本卡**本回合已用满 3 张，回 1 费。
			# self_card_plays 在 _note_card_played 里累加，但**结算发生在记卡之前**，
			# 所以这里 +1 才是「含本卡」的最终张数。
			# ⚠️ R442 起连环戏法 9093 **不用**这个口径：它按「其他卡」（不含本卡）算，判据就是 plays 本身。
			var ss_plays := state.self_card_plays if side == SIDE_SELF else state.opp_card_plays
			var ss_cards := ss_plays + 1
			var ss_s := str(_op_deal_damage(side, _spell_dmg(side, SHADOW_STRIKE_DMG, card), target))
			if ss_cards >= SHADOW_STRIKE_NEED:
				if side == SIDE_SELF:
					state.energy += SHADOW_STRIKE_REFUND
					_log("影袭：含本卡本回合第 %d 张 → 回复 %d 点费用（当前 %d）" % [
							ss_cards, SHADOW_STRIKE_REFUND, state.energy_of(side)])
					ss_s += "；回复 %d 点费用" % SHADOW_STRIKE_REFUND
				else:
					state.opp_energy += SHADOW_STRIKE_REFUND
					ss_s += "；回复 %d 点费用" % SHADOW_STRIKE_REFUND
			else:
				_log("影袭：含本卡本回合第 %d 张（未满 %d 张）→ 不回费" % [
						ss_cards, SHADOW_STRIKE_NEED])
			return ss_s
		SHADOW_STEP_ID:
			# 暗影步 9121（R108）：2 费稀有；先对目标 8 伤 → 再从弃牌区任选一张回手卡。
			# 取牌是**玩家侧收益** → 敌方 AI 只结算伤害（与起手式 9119 同口径）。
			var sh_s := str(_op_deal_damage(side, _spell_dmg(side, SHADOW_STEP_DMG, card), target))
			if side != SIDE_SELF:
				return sh_s
			return sh_s + "；" + _shadow_step_spell(side)

		FOCUS_ID:
			# 专注 9122（R109）：0 费稀有；从抽牌库移除 2 张卡（本场消失，不抽牌）。
			return _focus_spell(side)
		LIGHTEN_ID:
			# 负重减轻 8066（R201）：0 费史诗；从抽牌库移除 1 张卡（本场消失），
			# 并且下个回合开始时多抽 1 张卡。
			return _lighten_spell(side)
		PREPARE_ID:
			if side != SIDE_SELF:
				var pp_m := 0
				for pp_i in 2:
					if state.opp_deck_count > 0:
						_assemble_opponent_draw(1)
						state.opp_deck_count -= 1
						pp_m += 1
				return "对方抽了 %d 张牌" % pp_m
			var pp_cards: Array[CardData] = []
			for pp_i2 in 2:
				var pp_c: CardData = _assemble_draw_one()
				if pp_c != null:
					pp_cards.append(pp_c)
			var pp_extra := false
			var pp_zero := 0
			for pp_c2 in pp_cards:
				# R521：X 费卡不算 0 费
				if not pp_c2.x_cost and pp_c2.cost == 0:
					pp_zero += 1
					pp_extra = true
			var pp_n := pp_cards.size()
			if pp_extra and _assemble_draw_one() != null:
				pp_n += 1
			_log("准备：抽 %d 张（0 费 %d 张）%s" % [pp_n, pp_zero,
					"→ 再抽 1 张" if pp_extra else ""])
			return "抽了 %d 张牌" % pp_n
		TORRENT_ID:
			var tr_s := str(_op_deal_damage(side, _spell_dmg(side, TORRENT_DMG, card), target))
			if side == SIDE_SELF:
				var tr_moved := 0
				for tr_i in range(state.discard.size() - 1, -1, -1):
					if state.hand_full():
						break
					var tr_c: CardData = state.discard[tr_i]
					if not tr_c.x_cost and tr_c.cost == 0:
						state.discard.remove_at(tr_i)
						state.hand.append(tr_c)
						tr_moved += 1
				_log("怒涛：%d 张 0 费卡从弃牌区回到手卡" % tr_moved)
				tr_s += "；回收 %d 张 0 费卡" % tr_moved
			return tr_s
		WHIRL_BLADE_ID:
			return _whirl_blade(side, target, card)
		FORESIGHT_ID:
			if side != SIDE_SELF:
				return "（预判：敌方 AI 不使用这张卡）"
			foresight_mode = true
			_log("预判：选择一个效果（面板二选一）")
			return "选择一个效果"
		FATE_REJECT_ID:
			return _fate_reject(side)
		CAT_MOUSE_ID:
			return _cat_mouse_spell(side)
		DARK_FUSION_ID:
			return _dark_fusion_spell(side, card)
		AID_FIRE_ID:
			var af_p := _target_placement(side, target)
			if af_p == null:
				return "（没有目标）"
			var af_d := _hit_unit(af_p, _spell_dmg(side, AID_FIRE_DMG, card), "援护炮击")
			var af_s := "%s -%d" % [af_p.card.card_name, af_d]
			if af_p.health > 0:
				af_p.atk_debuff += AID_FIRE_DEBUFF
				af_p.debuff_stage = 1
				af_s += "，力量 -%d" % AID_FIRE_DEBUFF
				_log("援护炮击：%s 力量 -%d，持续到它的回合结束"
						% [af_p.card.card_name, AID_FIRE_DEBUFF])
			return af_s
		TECH_FUSION_ID:
			return _tech_fusion_spell(side, card)
		INFILTRATE_ID:
			# 玩家侧已在 use_spell 入口拦掉（付费之前）；走到这里的只可能是敌方 AI，
			# 它没有「选目的格」的概念，用自动落点（己方半场第一个空格）。
			var if_p := _target_placement(side, target)
			if if_p == null:
				return "（潜入：需要指定一个自己的盟友）"
			return _infiltrate_cast(side, _cell_of(if_p), _infiltrate_auto_cell(side), card)
		SWAP_UNITS_ID:
			# 玩家侧已在 use_spell 入口拦掉（付费之前）；走到这里的只可能是敌方 AI / 自动出牌，
			# 没有「玩家点了哪两个格」的概念 → 自己挑一对（见 _swap_auto_cells）。
			var sw := _swap_auto_cells(side)
			if sw.size() < 2:
				return "（双向传送：场上不足两个单位）"
			return _swap_two_units(sw[0], sw[1], side)
		ECHO_ID:
			return _echo_spell(side, card)
		DODGE_ID:
			return _dodge_spell(side, card, target)
		DEATH_OMEN_ID:
			# 死亡预告 9225（R503 → R581）：1 费稀有；**先打 6 伤、再标记目标所在格**。
			# 顺序是有意的：这一下不吃自己刚放下的新标记（目标原本已被标记时仍按旧标记结算）。
			# ⚠️ 格子要在伤害前缓存：这一下可能把目标打死，之后 `_cell_of()` 就找不到它了。
			var dom_p := _target_placement(side, target)
			if dom_p == null:
				return "（死亡预告：需要指定一个目标）"
			var dom_cell: Vector2i = _cell_of(dom_p)
			var dom_s: String = str(_op_deal_damage(side, _spell_dmg(side, DEATH_OMEN_DMG, card),
					dom_cell))
			_place_mark(dom_cell, side, "死亡预告")
			return dom_s
		DEATH_DESCENT_ID:
			# 死神降临 9227（R503）：2 费稀有；14 伤；目标**被标记 → 改为** 20 伤 + 抽 2 张。
			var dds_p := _target_placement(side, target)
			var dds_marked := _on_mark(dds_p)
			var dds_dmg := DEATH_DESCENT_MARKED_DMG if dds_marked else DEATH_DESCENT_DMG
			var dds_s := str(_op_deal_damage(side, _spell_dmg(side, dds_dmg, card),
					_cell_of(dds_p) if dds_p != null else target))
			if not dds_marked:
				return dds_s
			_log("死神降临：目标被标记 → 伤害改为 %d" % dds_dmg)
			if side != SIDE_SELF:
				return dds_s          # 抽牌是玩家侧收益（与起手式 9119 同口径）
			var dds_got := _draw_many(DEATH_DESCENT_DRAW)
			return dds_s + "；抽 %d 张" % dds_got
		FEAR_PROJECTION_ID:
			# 恐惧投射 9229（R503 → R581）：2 费稀有 · 次元；标记目标所在格 + 本回合力量 -11；
			# 若目标**本来就被标记**（判在这张卡自己的标记之前）→ 再打 8 伤。
			var fp_p := _target_placement(side, target)
			if fp_p == null:
				return "（恐惧投射：需要指定一个目标）"
			var fp_was := _on_mark(fp_p)
			_place_mark(_cell_of(fp_p), side, "恐惧投射")
			fp_p.atk_debuff += FEAR_PROJECTION_DEBUFF
			fp_p.debuff_stage = 1
			_log("恐惧投射：%s 本回合力量 -%d（当前 %d）" % [
				fp_p.card.card_name, FEAR_PROJECTION_DEBUFF, fp_p.effective_power()])
			action.emit("fear_projection", {"cell": _cell_of(fp_p), "card": fp_p.card,
				"debuff": FEAR_PROJECTION_DEBUFF, "power": fp_p.effective_power()})
			if not fp_was:
				return "标记了 %s（本回合力量 -%d）" % [
					fp_p.card.card_name, FEAR_PROJECTION_DEBUFF]
			return str(_op_deal_damage(side, _spell_dmg(side, FEAR_PROJECTION_DMG, card),
					_cell_of(fp_p)))
		FEAR_HARVEST_ID:
			# 恐惧收割 9234（R505）：2 费稀有；15 伤。
			# ⚠️ 它**自己**这一下不计入「打中被标记目标」的计数（用户口径「恐惧收割除外」），
			#    所以结算期间把 `_harvest_off` 置 true —— 只有这一下被跳过，别的伤害照常计。
			var fh_p := _target_placement(side, target)
			var fh_cell: Variant = target
			if fh_p != null:
				fh_cell = _cell_of(fh_p)
			_harvest_off = true
			var fh_s := str(_op_deal_damage(side, _spell_dmg(side, FEAR_HARVEST_DMG, card),
					fh_cell))
			_harvest_off = false
			return fh_s
		FINISHER_ID:
			# 收尾：基础伤害按「是不是手卡里最后一张」在结算时定死，再吃 _spell_dmg 加成。
			var fi_last := _finisher_is_last(side)
			var fi_dmg := _spell_dmg(side, _finisher_dmg(side), card)
			var fi_s := str(_op_deal_damage(side, fi_dmg, target))
			if fi_last:
				_log("收尾：这一张是手卡里仅剩的 → %d 点伤害（平时只有 %d 点）"
						% [fi_dmg, FINISHER_DMG])
			action.emit("finisher", {"last": fi_last, "dmg": fi_dmg,
					"cell": target if target is Vector2i else Vector2i(-1, -1)})
			return fi_s
		_:
			return "（无效果）"


func _bounce_knife(side: String, target, card: CardData) -> String:
	## 弹跳飞刀（9160，R263）：主目标吃 BOUNCE_KNIFE_DMG —— 走 `_op_deal_damage`，
	## 与连刺 / 终结同一口径（抗性目标只封顶、不落空；没点到单位就直击对方 HP）。
	## 弹跳再从「其它敌方单位」里随机抽，最多 BOUNCE_KNIFE_BOUNCES 个，
	## 第 i 跳吃 BOUNCE_KNIFE_DMG - i × BOUNCE_KNIFE_FALLOFF（5 → 4 → 3，R442）。
	## 三条判据（漏一条就变成别的卡）：
	##   ① **其他** = 排除主目标所在格 → 同一只不会既吃主刀又吃弹跳；
	##   ② 抽走即从池里删 → 两个弹跳一定落在**不同**单位上（不会对同一只重复）；
	##   ③ 池子先按格坐标 sort 再抽 → 与 `state.board` 的遍历顺序无关，随机只由 `rng` 决定
	##      （回放 / 联机重放的确定性靠这一条）。
	## 两段伤害都过 `_spell_dmg()` —— 荧光草 / 魔法塔 / 附魔「伤害 +8」对主刀与弹跳**都**生效。
	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var main_cell: Vector2i = target if target is Vector2i else Vector2i(-1, -1)
	var msg:= str(_op_deal_damage(side, _spell_dmg(side, BOUNCE_KNIFE_DMG, card), target))
	var pool: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		if state.board[cell].owner != foe:
			continue
		if cell == main_cell:
			continue
		pool.append(cell)
	pool.sort()
	var bounces:= mini(BOUNCE_KNIFE_BOUNCES, pool.size())
	var hits:= 0
	var total:= 0
	var hit_cells: Array[Vector2i] = []
	for i in bounces:
		var pick: int = rng.randi_range(0, pool.size() - 1)
		var c: Vector2i = pool[pick]
		pool.remove_at(pick)
		var p: Placement = state.unit_at(c)
		if p == null:
			continue
		# R442：每跳递减 —— 第 i 跳（i 从 0 起）吃 DMG - (i+1) × FALLOFF，即 5 → 4 → 3。
		var spl:= _spell_dmg(side, BOUNCE_KNIFE_DMG - (i + 1) * BOUNCE_KNIFE_FALLOFF, card)
		var dealt:= _hit_unit(p, spl, "弹跳飞刀")
		total += dealt
		hits += 1
		hit_cells.append(c)
		_log("弹跳飞刀第 %d 跳：命中 %s -%d（剩余 %d）" % [
			i + 1, p.card.card_name, dealt, maxi(0, p.health)])
	# R433：视觉链 = 主刀 → 每一跳（刀从上一个目标飞向下一个）。
	# ⚠️ **不再复用 `meteor` 通道**：R430 之后那条通道的语义是「流星从天上砸下来」，
	#    弹跳沿用它就变成「每跳掉一颗陨石」，与刀毫无关系（用户报「弹跳飞刀也低质量」）。
	#    这里只报「刀从哪飞到哪」；伤害数字由界面把同一格的通用受击推到落地那一刻
	#    （`_fx_retime_hit`），所以引擎这边**不需要**再发额外特效事件。
	var chain: Array[Vector2i] = []
	if main_cell.x >= 0:
		chain.append(main_cell)
	chain.append_array(hit_cells)
	for ci in chain.size():
		var prev := Vector2i(-1, -1) if ci == 0 else chain[ci - 1]
		action.emit("knife_fly", {"cell": chain[ci], "idx": ci, "prev": prev})
	if hits > 0:
		_destroy_dead()
	if hits > 0:
		msg += "；弹跳 %d 跳共 -%d" % [hits, total]
	return msg


func _ice_wall(side: String, target) -> String:


	if not (target is Vector2i):
		return "（需要指定一条横行）"
	var cell: Vector2i = target
	if not _own_rows(side).has(cell.x):
		return "（只能在自己半场的横行上铺冰墙）"
	var repo:= CardRepo.load_json()
	var wall: CardData = repo.get_card(ICE_WALL_ID)
	if wall == null:
		wall = _fallback_ice_wall()
	var made:= 0
	for col in FieldState.BOARD_COLS:
		if made >= ICE_WALL_COUNT:
			break
		var c:= Vector2i(cell.x, col)
		if state.board.has(c) or state.is_cell_sealed(c):   # R990 大蒜（以前返回 null 却照样记「生成」）
			continue
		state.place(wall, c, side)
		made += 1
		_log("冰墙术：在 %s 生成一面冰墙" % c)
		action.emit("place", {"cell": c, "card": wall, "side": side})
	_log("冰墙术：本次生成 %d 面冰墙（该方回合开始时融化）" % made)
	return "生成 %d 面冰墙" % made


func _iron_fence(side: String, target) -> String:


	if not (target is Vector2i):
		return "（需要指定一格）"
	var cell: Vector2i = target
	if not _own_rows(side).has(cell.x):
		return "（只能在自己半场召唤铁栅栏）"
	if state.board.has(cell):
		return "（那一格已经有单位）"
	if state.is_cell_sealed(cell):   # R990 大蒜（以前 place() 返回 null 后继续结算）
		return "（那一格被大蒜封着，不可使用）"
	var repo:= CardRepo.load_json()
	var fence: CardData = repo.get_card(IRON_FENCE_ID)
	if fence == null:
		fence = _fallback_iron_fence()
	# R1017（店长口径「坚固围栏制造的铁栅栏需要有次元」）：召唤物 = **衍生物** → 挂「次元」：
	# 被击破时进消耗区（`void_count`）、不进弃牌区，卡面右上角也会显示 portal 徽标。
	# ⚠️ 必须换成独立副本：`repo.get_card()` 是卡库共享实例，就地 `add_affix()` 会跨局泄漏。
	if not fence.is_ephemeral:
		fence = CardData.from_dict(fence.to_dict())
		fence.add_affix(AFFIX_DIMENSION)
	state.place(fence, cell, side)
	_log("坚固围栏：在 %s 召唤一个铁栅栏（0/%d）" % [cell, fence.health])
	action.emit("place", {"cell": cell, "card": fence, "side": side})
	action.emit("iron_fence", {"cell": cell, "card": fence, "side": side})
	return "在 %s 召唤一个铁栅栏" % cell


func _fallback_iron_fence() -> CardData:
	var c:= CardData.new()
	c.id = IRON_FENCE_ID
	c.card_name = "铁栅栏"
	c.kind = "工事"
	c.cost = 0
	c.power = 0
	c.health = 12
	c.attack_range = 0
	c.move_speed = 0
	c.traits = [IRON_FENCE_TRAIT, FENCE_TRAIT]
	return c


func _own_rows(side: String) -> Array:
	return range(FieldState.OPPONENT_ROWS) if side == SIDE_OPPONENT\
	else range(FieldState.OPPONENT_ROWS, FieldState.BOARD_ROWS)


func _meteor(side: String, target, card: CardData) -> String:


	## 陨石术（9077）：十字范围（中心 + 四邻）各受 40 点伤害，**不分敌我**。
	## 空格落在 HP 行上 → 溢出伤害直击那一方的 HP（与火球术/爆炎同一条 damage_cell 规则）。
	## R123：同一方 HP 在这一次结算里只吃一次（含溢出）。
	if not (target is Vector2i):
		return "（需要一个目标格子）"
	var center: Vector2i = target
	var cells: Array[Vector2i] = [center]
	for d: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
		var c: Vector2i = center + d
		if c.x < 0 or c.x >= FieldState.BOARD_ROWS or c.y < 0 or c.y >= FieldState.BOARD_COLS:
			continue
		cells.append(c)
	var amount:= _spell_dmg(side, METEOR_DMG, card)
	# R470：多格伤害统一走 `damage_cells()` —— HP 去重窗口与收尾击杀都在里面，
	# 调用方不再各自记着 `_begin_hp_once()` / `_destroy_dead()`（漏一个就三格各扣一次）。
	var hits := damage_cells(cells, amount, "陨石")
	_log("陨石术：十字 %d 格各受 %d 点伤害（不分敌我），命中 %d 个目标" % [
		cells.size(), amount, hits])
	return "十字 %d 格各 %d 伤（命中 %d）" % [cells.size(), amount, hits]


func _revive_spell(side: String) -> String:


	## 复活术（9078）：从弃牌区选一张盟友回到手卡。
	if side != SIDE_SELF:
		return "（复活术：敌方 AI 不使用这张卡）"
	if revive_options().is_empty():
		_log("复活术：弃牌区里没有盟友，效果落空")
		revive_pending = false
		revive_remaining = 0
		return "弃牌区里没有盟友"
	if state.hand_full():
		_log("复活术：手牌已满（%d 张），无法取回盟友" % FieldState.HAND_LIMIT)
		revive_pending = false
		revive_remaining = 0
		return "手牌已满，无法取回盟友"
	# 叠加记账：蓄力让这张卡生效 2 次 → 可以取回 2 张（一张一张选，选完才结束）
	# R990（体检 P1-7；R969 铁律「份数按候选封顶」）：第二次生效时弃牌区那张**还没被选走**，
	# 只看「候选非空」会把份数叠到 2 而候选只有 1 → 选走唯一那张后面板 0 候选空转、
	# 回合永远推进不了（整局卡死）。这里同时按「弃牌区现有候选数」与「手牌空位」封顶。
	revive_remaining = mini(revive_remaining + 1, mini(revive_options().size(),
			FieldState.HAND_LIMIT - state.hand.size()))
	revive_pending = true
	_log("复活术：从弃牌区选择 %d 张盟友回到手牌" % revive_remaining)
	return "从弃牌区选择 %d 张盟友回到手牌" % revive_remaining


func revive_options() -> Array[int]:


	## 复活术的面板候选：弃牌区里的全部「盟友」。
	var out: Array[int] = []
	for i in state.discard.size():
		if (state.discard[i] as CardData).kind == "盟友":
			out.append(i)
	return out


func revive_recall(discard_index: int) -> bool:
	if not revive_pending:
		return false
	if discard_index < 0 or discard_index >= state.discard.size():
		return false
	var c: CardData = _own_card(state.discard[discard_index])
	if c.kind != "盟友":
		return false
	state.discard.remove_at(discard_index)
	state.hand.append(c)
	revive_remaining -= 1
	# R990：候选空了 / 手牌满了也收口 —— 留着一个没有出口的待选就是卡死。
	if revive_remaining <= 0 or revive_options().is_empty() or state.hand_full():
		revive_pending = false
		revive_remaining = 0
	_log("复活术：%s 从弃牌区回到手牌（还要选 %d 张）" % [c.card_name, revive_remaining])
	action.emit("revive_recall", {"card": c})
	return true


func _overhaul_spell(side: String) -> String:
	## 返修（9127，R188，机械之心 1 费稀有）：从弃牌区选一张盟友 / 工事回手，
	## 并获得永久改造：生命 +3。
	## 口径（与复活术同构，候选多一类「工事」）：
	##   * 只在**弃牌区**里选，**必须选一张**（没有「不选了」按钮）；
	##   * 手牌已满 → 直接落空（不回手就没有改造的意义）；
	##   * 叠加记账：蓄力让这张卡生效 2 次 → 可以取回 2 张（一张一张选）。
	if side != SIDE_SELF:
		return "（返修：敌方 AI 不使用这张卡）"
	if overhaul_options().is_empty():
		_log("返修：弃牌区里没有盟友或工事，效果落空")
		overhaul_pending = false
		overhaul_remaining = 0
		return "弃牌区里没有盟友或工事"
	if state.hand_full():
		_log("返修：手牌已满（%d 张），无法取回" % FieldState.HAND_LIMIT)
		overhaul_pending = false
		overhaul_remaining = 0
		return "手牌已满，无法取回"
	# R990：与复活术同构 —— 份数按「弃牌区候选数」与「手牌空位」封顶（蓄力 ×2 + 候选 1 不卡死）。
	overhaul_remaining = mini(overhaul_remaining + 1, mini(overhaul_options().size(),
			FieldState.HAND_LIMIT - state.hand.size()))
	overhaul_pending = true
	_log("返修：从弃牌区选择 %d 张盟友或工事回到手牌（生命 +%d）"
			% [overhaul_remaining, OVERHAUL_HP])
	return "从弃牌区选择 %d 张盟友或工事回到手牌（生命 +%d）" % [overhaul_remaining, OVERHAUL_HP]


func overhaul_options() -> Array[int]:
	## 返修的面板候选：弃牌区里的「盟友」与「工事」（技能 / 场地 / 效果卡不可选）。
	var out: Array[int] = []
	for i in state.discard.size():
		var oc: CardData = state.discard[i]
		if oc.kind == "盟友" or oc.is_fort():
			out.append(i)
	return out


func overhaul_recall(discard_index: int) -> bool:
	## 结算返修的选择：目标卡**复制改造后**回手牌（原实例从弃牌区移除）。
	## ⚠️ 必须 from_dict 复制再改：弃牌区里的卡同样可能是卡库共享实例的传递，
	##    直接 +3 会污染卡库、跨 run 泄漏（同系统升级 / 批量改造纪律）。
	if not overhaul_pending:
		return false
	if discard_index < 0 or discard_index >= state.discard.size():
		return false
	var c: CardData = state.discard[discard_index]
	if c.kind != "盟友" and not c.is_fort():
		return false
	if state.hand_full():
		_log("返修：手牌已满，无法取回 %s" % c.card_name)
		return false
	var up := _own_card(c)
	up.traits = (up.traits as Array).duplicate()   # 切断与卡库的共享引用
	# R120：改造奖励走**唯一口**（素体被返修也额外 +1 血）。
	var oh_hp: int = _upgrade_hp_gain(up, OVERHAUL_HP)
	up.health += oh_hp
	up.upgrade_stacks += 1   # R209：卡面写的是「获得永久改造」→ 记一层随身带
	state.discard.remove_at(discard_index)
	state.hand.append(up)
	overhaul_remaining -= 1
	# R990：候选空了 / 手牌满了也收口（与复活术同口径）。
	if overhaul_remaining <= 0 or overhaul_options().is_empty() or state.hand_full():
		overhaul_pending = false
		overhaul_remaining = 0
	_log("返修：%s 从弃牌区回到手牌，生命 +%d → %d（本场战斗永久；还要选 %d 张）"
			% [c.card_name, oh_hp, up.health, overhaul_remaining])
	_inspire_tick()   # R300 激发：返修改造一张 = 一次改造动作
	action.emit("overhaul_recall", {"card": up, "hp": oh_hp})
	return true


func _shadow_step_spell(side: String) -> String:
	## 暗影步（9121，R108）：伤害结算**之后**打开弃牌区取牌面板。
	## 候选 = 弃牌区**任意 kind**（与复活术「仅盟友」口径不同，故用独立变量）。
	if shadow_step_options().is_empty():
		_log("暗影步：弃牌区是空的，效果落空")
		shadow_step_pending = false
		shadow_step_remaining = 0
		return "弃牌区是空的"
	if state.hand_full():
		_log("暗影步：手牌已满（%d 张），无法取回" % FieldState.HAND_LIMIT)
		shadow_step_pending = false
		shadow_step_remaining = 0
		return "手牌已满，无法取回"
	# 叠加记账：蓄力让这张卡生效 2 次 → 可以取回 2 张（一张一张选）
	# R990：与复活术同构 —— 份数按「弃牌区现有张数」与「手牌空位」封顶。
	shadow_step_remaining = mini(shadow_step_remaining + 1, mini(shadow_step_options().size(),
			FieldState.HAND_LIMIT - state.hand.size()))
	shadow_step_pending = true
	shadow_step_label = "暗影步"
	_log("暗影步：从弃牌区选择 %d 张卡回到手牌" % shadow_step_remaining)
	return "从弃牌区选择 %d 张卡回到手牌" % shadow_step_remaining


func shadow_step_options() -> Array[int]:
	## 暗影步的面板候选：弃牌区里的**全部卡**（任意 kind）。
	var out: Array[int] = []
	for i in state.discard.size():
		out.append(i)
	return out


func shadow_step_recall(discard_index: int) -> bool:
	if not shadow_step_pending:
		return false
	if discard_index < 0 or discard_index >= state.discard.size():
		return false
	var c: CardData = _own_card(state.discard[discard_index])
	if state.hand_full():
		_log("暗影步：手牌已满，无法取回 %s" % c.card_name)
		return false
	state.discard.remove_at(discard_index)
	state.hand.append(c)
	shadow_step_remaining -= 1
	# R990：候选空了 / 手牌满了也收口（与复活术同口径）。
	if shadow_step_remaining <= 0 or shadow_step_options().is_empty() or state.hand_full():
		shadow_step_pending = false
		shadow_step_remaining = 0
	_log("暗影步：%s 从弃牌区回到手牌（还要选 %d 张）" % [c.card_name, shadow_step_remaining])
	action.emit("shadow_step_recall", {"card": c})
	return true


func _focus_spell(side: String) -> String:
	## 专注（9122，R109）：打开「从抽牌库移除 N 张卡」面板。
	## ⚠️ **不抽牌**：被选中的卡直接销毁（不进手牌 / 不进弃牌区）。
	if side != SIDE_SELF:
		return "（专注：敌方 AI 不使用这张卡）"
	if focus_options().is_empty():
		_log("专注：抽牌库是空的，效果落空")
		return "抽牌库是空的"
	# 牌组不足 N 张：按实际能选的张数开面板（选完即结束，不会卡住）
	var can := mini(FOCUS_NEED, state.deck.size())
	focus_remaining = can
	focus_total = can
	focus_pending = true
	focus_label = "专注"
	_log("专注：从抽牌库移除 %d 张卡（本次对战中消失）" % can)
	return "从抽牌库移除 %d 张卡" % can


func _lighten_spell(side: String) -> String:
	## 负重减轻（8066，R201）：打开「从抽牌库移除 1 张卡」面板，并在选完后
	## 给下个回合记 1 次额外抽牌（state.self_next_draw += 1，见 focus_pick 末尾）。
	## 面板 / 候选 / 取消全部复用专注那套，只差张数与「多抽一张」的记账。
	if side != SIDE_SELF:
		return "（负重减轻：敌方 AI 不使用这张卡）"
	if focus_options().is_empty():
		_log("负重减轻：抽牌库是空的，效果落空")
		focus_label = "专注"
		return "抽牌库是空的"
	# 牌组不足 N 张：按实际能选的张数开面板（选完即结束，不会卡住）
	var can := mini(LIGHTEN_NEED, state.deck.size())
	focus_remaining = can
	focus_total = can
	focus_pending = true
	focus_draw_bonus = true
	focus_label = "负重减轻"
	_log("负重减轻：从抽牌库移除 %d 张卡（本次对战中消失），下个回合多抽 1 张" % can)
	return "从抽牌库移除 %d 张卡" % can


func focus_options() -> Array[int]:
	## 专注的面板候选：**全部**卡（按卡组视角给，见 battle_scene 的「卡组」面板：
	## 按 id 合并、按 (费用,id) 排序 —— 不泄露抽牌顺序）。
	var out: Array[int] = []
	for i in state.deck.size():
		out.append(i)
	out.reverse()   # pop_back() 是抽牌顶 → 反转让面板第 1 张更接近「牌组开头」
	return out


func focus_pick(deck_index: int) -> bool:
	## 移除抽牌库里第 deck_index 张卡 —— 它**本次对战中消失**（不进手牌也不进弃牌区）。

	if not focus_pending:
		return false
	if deck_index < 0 or deck_index >= state.deck.size():
		return false
	var c: CardData = state.deck[deck_index]
	state.deck.remove_at(deck_index)
	state.void_count += 1   # R140：消耗区计数（专注从牌库抹除）
	state.void_cards.append(c)
	focus_remaining -= 1
	_log("专注：%s 从抽牌库移除（本次对战中消失，还要移除 %d 张）"
			% [c.card_name, maxi(0, focus_remaining)])
	action.emit("focus_pick", {"card": c})
	if focus_remaining <= 0:
		focus_pending = false
		focus_remaining = 0
		if focus_draw_bonus:
			# 负重减轻（8066，R201）：这张消失的卡换来的收益 —— 下个回合开始时多抽 1 张
			focus_draw_bonus = false
			focus_label = "专注"
			state.self_next_draw += 1
			_log("负重减轻：下个回合开始时多抽 %d 张卡" % state.self_next_draw)
			action.emit("lighten_set", {"draw": 1, "side": SIDE_SELF})
	return true


func focus_cancel() -> void:
	## 专注面板取消（清挂起状态；已移除的卡**不回收** —— 它已经消失了）。
	if not focus_pending:
		return
	_log("%s：已取消剩余的移除" % focus_label)
	focus_pending = false
	focus_remaining = 0
	focus_draw_bonus = false
	focus_label = "专注"


func _golem_spell(side: String, target) -> String:


	## 魔像术（9079）：在自己半场选一格召唤魔像。
	if not (target is Vector2i):
		return "（需要指定一格）"
	var cell: Vector2i = target
	if not _own_rows(side).has(cell.x):
		return "（只能在自己半场召唤魔像）"
	if state.board.has(cell):
		return "（那一格已经有单位）"
	if state.is_cell_sealed(cell):   # R990 大蒜（以前 place() 返回 null 后继续结算）
		return "（那一格被大蒜封着，不可使用）"
	var repo:= CardRepo.load_json()
	var golem: CardData = repo.get_card(GOLEM_ID)
	if golem == null:
		golem = _fallback_golem()
	var p:= state.place(golem, cell, side)
	_log("魔像术：在 %s 召唤一个 %s（%d/%d，嘲讽）" % [
		cell, golem.card_name, golem.power, golem.health])
	action.emit("place", {"cell": cell, "card": golem, "side": side})
	action.emit("golem", {"cell": cell, "card": golem, "side": side})
	_on_ally_entered(p, side)
	return "在 %s 召唤一个魔像" % cell


func _fallback_golem() -> CardData:
	var c:= CardData.new()
	c.id = GOLEM_ID
	c.card_name = "魔像"
	c.kind = "盟友"
	c.cost = 3
	c.power = 3
	c.health = 10
	c.attack_range = 1
	c.move_speed = 1
	c.traits = [TAUNT_TRAIT, EGG_VANISH_TRAIT]
	return c


func _fallback_ice_wall() -> CardData:
	var c:= CardData.new()
	c.id = ICE_WALL_ID
	c.card_name = "冰墙"
	c.kind = "工事"
	c.cost = 0
	c.power = 0
	c.health = 10
	c.attack_range = 0
	c.move_speed = 0
	return c


func _melt_ice_walls(side: String) -> void :
	var melted:= 0
	for cell: Vector2i in state.board.keys().duplicate():
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != side or p.card.id != ICE_WALL_ID:
			continue
		state.board.erase(cell)
		state.void_count += 1   # R140：消耗区计数（冰墙融化消失）
		state.void_cards.append(p.card)
		melted += 1
		action.emit("destroy", {"cell": cell, "card": p.card, "placement": p})
	if melted > 0:
		_log("冰墙术：%d 面冰墙融化消失（不进弃牌区）" % melted)


func _wind_force_dmg(side: String) -> int:
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	for c: CardData in zone:
		if c.traits.has(WIND_FORCE_TRAIT):
			return maxi(WIND_FORCE_DMG, c.value)
	return 0


func _wind_force_tick(side: String, reason: String) -> void :
	## 疾风之力（9045，R689 店长口径）：**己方盟友进入战场时** 或 **使用效果卡时**，
	## 随机对一个敌人造成 `value`（现为 4）点伤害。
	## * 两个触发点共用这一份：`_on_ally_entered()`（reason = 「X 登场」）与
	##   `_on_effect_card_played()`（reason = 「使用效果卡」）；
	## * 效果区没有这张卡 → `_wind_force_dmg()` 返回 0，直接返回；
	## * 场上没有敌方单位 → 直击敌方 HP（与幽深回响 / 飓风咆哮同口径，不吞伤害）；
	## * 候选格先 `sort()` 再走引擎 rng → 同种子回放可复现。
	var dmg:= _wind_force_dmg(side)
	if dmg <= 0:
		return
	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var targets: Array[Vector2i] = []
	for c: Vector2i in state.board:
		if state.board[c].owner == foe:
			targets.append(c)
	targets.sort()
	if targets.is_empty():
		_log("疾风之力：%s → 场上没有敌方单位，直击敌方 HP %d 点" % [reason, dmg])
		_damage_player(foe, dmg, "疾风之力")
		return
	var t: Vector2i = targets[rng.randi() % targets.size()]
	var q: Placement = state.unit_at(t)
	var dealt:= _hit_unit(q, dmg, "疾风之力")
	_log("疾风之力：%s → %s -%d（剩余 %d）" % [
		reason, q.card.card_name, dealt, maxi(0, q.health)])
	if q.health <= 0:
		_destroy_dead()


func _legacy_count() -> int:
	## 传承记忆（9078 效果卡，R528）：效果区里有几张 → 每回合几个回手名额。
	var n := 0
	for c: CardData in state.effects:
		if c.id == LEGACY_ID or c.traits.has(LEGACY_TRAIT):
			n += 1
	return n


func _legacy_try_return(p: Placement) -> bool:
	## 传承记忆（9078 效果卡，R528）：**每回合第一个死亡的己方盟友回到手卡，费用 -1**。
	## 返回 true = 这次死亡已由本卡接管（调用方不再走「进弃牌区」）。
	##
	## 口径（用户 R528）：
	##   * 「每回合」= **己方回合**：额度按 `self_turn_no` 记，跨到敌方回合不重置 ——
	##     敌方回合里死的盟友仍占这个己方回合的名额。
	##   * 「多个叠加」= 效果区张数：2 张 → 每回合前 2 个死亡的盟友各回手一次（第 X 个 +1）。
	##   * 「费用 -1」走 `state.hand_cost_delta`：手卡内减费，**打出 / 弃掉即恢复原价** ——
	##     这就是括号里那条「离开手卡重置」，不用在离手口逐个挂钩。
	## ⚠️ 只认 `kind == "盟友"`：卡面写的是盟友，工事死了不回。
	## ⚠️ R528b：**本来就不进弃牌区**的盟友（次元 / 「离场消失」/ 衍生物复制）由
	##     `_destroy()` 的早退分支先接管 —— 它们压根走不到本函数，所以不触发、也不消耗名额。
	##     这一条**靠 elif 链顺序保证**：本函数必须留在己方分支的最末位。
	## ⚠️ 手牌满 → 本次不触发且**不消耗额度**（回不去等于没触发），死亡照常进弃牌区。
	if p == null or p.card == null or p.card.kind != "盟友":
		return false
	var quota := _legacy_count()
	if quota <= 0:
		return false
	if state.self_turn_no != state.legacy_turn:
		state.legacy_turn = state.self_turn_no
		state.legacy_used = 0
	if state.legacy_used >= quota:
		return false
	if state.hand_full():
		_log("传承记忆：%s 被击破 → 手牌已满，本次不回收（名额留着）" % p.card.card_name)
		return false
	var back := _own_card(_card_leaving_field(p))
	if back == null:
		return false
	state.hand.append(back)
	state.hand_cost_delta[back] = int(state.hand_cost_delta.get(back, 0)) + LEGACY_COST_CUT
	state.legacy_used += 1
	_log("传承记忆：%s 被击破 → 回到手卡（本回合第 %d / %d 个，费用 -%d）" % [
		p.card.card_name, state.legacy_used, quota, LEGACY_COST_CUT])
	action.emit("legacy_recall", {
		"card": back, "used": state.legacy_used, "quota": quota,
		"cut": LEGACY_COST_CUT})
	return true


func _on_ally_entered(p: Placement, side: String) -> void :
	_note_unit_entered(p, "entry")
	if p == null or p.card == null:
		return
	_wanted_mark(p, side)   # R525 通缉令：敌方场上所有单位获得「次元」
	_hidden_energy_tick(p, side)   # R331：友方**单位**（含工事）入场 → 改造 +「死亡」
	if p.card.kind != "盟友":
		# R758：**工事**也要吃「精密计算者」的血压制（卡面写的是「盟友或工事」），
		# 而工事在下一行就被 kind 判早退了 —— 所以这里必须先补一次。
		_compute_cap_tick(p, side)
		return
	if p.card.id == DUCKLING_ID:
		_duckling_discount(p)   # R692：小鸭入场 → 手卡随机一张效果卡 -1
	_wind_force_tick(side, "%s 入场" % p.card.card_name)
	# R758：**所有入场增益的最后一步**（店长口径）。放在这里 = 本函数内所有战吼 /
	# 光环 / 加血都跑完之后，才轮到「精密计算者」压血。
	_compute_cap_tick(p, side)


func _calculator_on_field(side: String) -> Vector2i:
	## 该方场上**还活着的**「精密计算者」里 `entry_seq` 最小的那个格子；
	## 没有则 `Vector2i(-1, -1)`。
	## ⚠️ 取 `entry_seq` 最小而不是「先遍历到的」：棋盘是 Dictionary，迭代顺序不可依赖，
	##   同一局面两次跑出不同结果就不是回放了（与冰冻术士「本场第一个入场」同一条纪律）。
	var best := Vector2i(-1, -1)
	var best_seq := 1 << 30
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p == null or p.owner != side or p.health <= 0 or p.card == null:
			continue
		if not p.card.traits.has(CALCULATOR_TRAIT):
			continue
		if p.entry_seq < best_seq:
			best = cell
			best_seq = p.entry_seq
	return best


func _compute_cap_tick(p: Placement, side: String) -> void :
	## 「精密计算者」9261（二层普通困难「计量工坊」中排）：
	##   对方（= 我方）的**盟友或工事**入场后，若其生命大于 `CALCULATOR_HP_CAP`（15），
	##   则变为 15。店长口径：**在所有入场增益结算之后**结算。
	##
	## 挂在 `_on_ally_entered()` 的末尾（工事那一路在 kind 判早退前单独补一次）——
	## 那个函数就是「入场增益」的唯一入口：战吼 / 隐藏能源 / 通缉令 / 风之力全在里面。
	##
	## ⚠️ 只压**当前生命**，绝不写 `CardData.health`（生命上限）：
	##   ① 「入场后若生命 > 15 则变为 15」是一次性事件，不是「上限被永久锁死」；
	##   ② 改上限要牵动离场还原（`_card_leaving_field`）、满血判据（`p.health >= card.health`）、
	##      血条分母一整串，而这个效果的全部语义只是「这一下把你压到 15 血」；
	##   ③ 敌方关卡单位用的是**卡库共享实例**，写 `p.card.health` 会跨局泄漏到图鉴。
	## ⚠️ 只对**对方**生效：精密计算者自己不压自己人（卡面写的是「对方」）。
	if p == null or p.card == null or p.health <= CALCULATOR_HP_CAP:
		return
	if side != SIDE_SELF or p.owner != SIDE_SELF:
		return
	if p.card.kind != "盟友" and p.card.kind != "工事":
		return
	var src := _calculator_on_field(SIDE_OPPONENT)
	if src == Vector2i(-1, -1):
		return
	var before: int = p.health
	p.health = CALCULATOR_HP_CAP
	_log("%s：%s 入场生命 %d → %d" % [CALCULATOR_NAME, p.card.card_name, before, p.health])
	action.emit("compute_cap", {"cell": _cell_of(p), "card": p.card, "src": src,
			"from": before, "to": CALCULATOR_HP_CAP})


func _hidden_energy_tick(p: Placement, side: String) -> void :
	## 「隐藏能源」8078（R331，机械之心 3 费稀有效果）。
	## * 改造走 `_field_upgrade_grant()`（场上改造唯一口）—— 层数 / 卡面改造奖励 /
	##   「每次被改造」那一族（侦察塔 / 堡垒 / 无限装甲 / 废弃机器人 / 激发）全部自动生效。
	##   atk / hp 都传 0：本卡的改造**不带数值**，只挂死亡（与共享护盾 8069 同形态）。
	## * ⚠️ 判据只认 `Placement.hidden_energy` 标记，**不认** `has_affix("死亡")`。
	## * ⚠️ 走到这里时 p 还没被别的效果改过，`has_affix` 读到的是卡面原值 ——
	##   「死亡」只有本卡**新挂**上去时才记进 `hidden_energy_added`（离场要摘）。
	if not _zone_has_id(side, HIDDEN_ENERGY_ID):
		return
	if p.hidden_energy:
		return
	var new_death: bool = not p.card.has_affix(AFFIX_DEATH)
	_field_upgrade_grant(p, 0, 0, "隐藏能源", AFFIX_DEATH)
	if new_death and not p.hidden_energy_added.has(AFFIX_DEATH):
		p.hidden_energy_added.append(AFFIX_DEATH)
	p.hidden_energy = true
	_log("隐藏能源：%s 入场 → 改造 +1 层（第 %d 层），并获得「死亡」（距离 %d 内随机一个敌人 %d 伤）" % [
			p.card.card_name, p.upgrade_stacks, HIDDEN_ENERGY_RANGE, HIDDEN_ENERGY_DMG])
	action.emit("hidden_energy", {"cell": _cell_of(p), "card": p.card,
			"dmg": HIDDEN_ENERGY_DMG, "stacks": p.upgrade_stacks})


func _hidden_energy_death(p: Placement, cell: Vector2i) -> void :
	## 「隐藏能源」的死亡：对**距离 1 内**的随机一个敌人造成 8 点伤害。
	## * 「距离」= 曼哈顿（与 `attack_distance` / 侦察塔光环同一口径）；
	## * 只在**有敌方单位**时结算 —— 卡面写的是「随机一个敌人」，不溢出到对方 HP；
	## * 候选先 `sort()` 再抽：rng 消耗顺序稳定 → 同种子回放可复现；
	## * 伤害走 `_hit_unit`（护盾 / 减伤 / 石肤照常生效），致死交给 `_destroy_dead()`。
	var foe := SIDE_OPPONENT if p.owner == SIDE_SELF else SIDE_SELF
	var cand: Array[Vector2i] = []
	for c: Vector2i in state.board:
		if state.board[c].owner != foe:
			continue
		if manhattan(c, cell) <= HIDDEN_ENERGY_RANGE:
			cand.append(c)
	cand.sort()
	if cand.is_empty():
		_log("隐藏能源：%s 被破坏，但距离 %d 内没有敌人 → 落空"
				% [p.card.card_name, HIDDEN_ENERGY_RANGE])
		return
	var t: Vector2i = cand[rng.randi() % cand.size()]
	var q: Placement = state.unit_at(t)
	if q == null:
		return
	var dealt: int = _hit_unit(q, HIDDEN_ENERGY_DMG, "隐藏能源")
	_log("隐藏能源：%s 被破坏 → 距离 %d 内的 %s 受到 %d 点伤害（剩余 %d）" % [
			p.card.card_name, HIDDEN_ENERGY_RANGE, q.card.card_name, dealt, maxi(0, q.health)])
	action.emit("hidden_energy_death", {"cell": cell, "target": t, "card": q.card,
			"amount": dealt})
	if q.health <= 0:
		_destroy_dead()


func _rat_trigger(source: String = "巨鼠") -> void :
	## R589：组合动作 `fetch_cheapest_ally` 复用同一个入口（`source` 只影响日志）。
	## R492（用户口径）：候选不再限「1 费」，改成**抽牌库（state.deck）里费用最低的盟友**。
	## 并列最低时随机取一张 —— 不按位置偏袒靠前的牌。抽牌库里没有盟友才落空。


	var cand: Array[int] = []
	var min_cost := -1
	for i in state.deck.size():
		var dc: CardData = state.deck[i]
		if dc.kind != "盟友":
			continue
		# R521：X 费没有大小 → 不参与「费用最低」的比较（枭熊 9213 否则永远最低）
		if dc.x_cost:
			continue
		if min_cost < 0 or dc.cost < min_cost:
			min_cost = dc.cost
			cand.clear()
			cand.append(i)
		elif dc.cost == min_cost:
			cand.append(i)
	if cand.is_empty():
		_log("%s：抽牌库里没有盟友" % source)
		return
	var pick:= cand[rng.randi() % cand.size()]
	var chosen: CardData = _own_card(state.deck[pick])
	state.deck.remove_at(pick)
	# R299：手牌满 → 那张费用最低的盟友直接进弃牌区
	_grant_to_hand(chosen, source)
	_log("%s：从抽牌库取到 %d 费盟友 %s" % [source, min_cost, chosen.card_name])


func _forest_guard(side: String, target) -> String:


	var p:= _target_placement(side, target)
	if p == null or p.owner != side or p.card.kind != "盟友":
		return "（需要指定一个盟友）"
	if p.guarding:
		return "%s 已拥有森林守护（同一单位不可重复获得）" % p.card.card_name
	p.guarding = true
	# R663：新增「死亡：抽一张卡」—— 走独立 Placement 标记，只在该单位被破坏时触发
	# （与生命循环 / 辅助刃同口径，不认通用的「死亡」字段）。
	p.guard_last_word = true
	_log("%s 获得「森林守护」：我方 HP 受伤时由它代为承受；死亡时抽 1 张卡"
			% p.card.card_name)
	return "%s 获得森林守护（死亡抽 1 张）" % p.card.card_name


func _forest_guard_last_word(p: Placement, cell: Vector2i) -> void :
	## R663 森林守护（9037）的「死亡：抽一张卡」。
	## ⚠️ 只认 Placement 标记 `guard_last_word`：这是**技能指定出来的**亡语，
	##    不能靠 `AFFIX_DEATH`（那只是通用标记，别的卡也带，内容各看各的卡面）。
	if p == null or not p.guard_last_word:
		return
	if p.owner == SIDE_SELF:
		var n:= _draw_many(FOREST_GUARD_LAST_WORD_DRAW)
		_log("森林守护·死亡：%s 被破坏 → 抽 %d 张卡" % [p.card.card_name, n])
	else:
		var m:= 0
		for _i in FOREST_GUARD_LAST_WORD_DRAW:
			if state.opp_deck_count > 0:
				_assemble_opponent_draw(1)
				state.opp_deck_count -= 1
				m += 1
		_log("森林守护·死亡：%s 被破坏 → 对手抽 %d 张卡" % [p.card.card_name, m])
	action.emit("deathrattle", {"cell": cell, "card": p.card, "kind": "draw",
			"amount": FOREST_GUARD_LAST_WORD_DRAW})


func _quick_strike(side: String) -> String:
	if side != SIDE_SELF:
		return "（对手使用）"
	state.self_ally_cost_reduction = QUICK_STRIKE_DISCOUNT
	_log("快速出击：本回合手牌中的盟友费用 -%d" % QUICK_STRIKE_DISCOUNT)
	return "本回合盟友费用 -%d" % QUICK_STRIKE_DISCOUNT


func _bite(side: String, target) -> String:


	var p:= _target_placement(side, target)
	if p == null or p.owner != side or p.card.kind != "盟友":
		return "（需要指定一个己方盟友）"
	p.atk_buff_turn += BITE_ATK_BUFF
	_log("%s 被撕咬：本回合力量 +%d（%d）" % [p.card.card_name, BITE_ATK_BUFF, p.effective_power()])
	return "%s 本回合力量 +%d" % [p.card.card_name, BITE_ATK_BUFF]


func absorbs_for_hp(p: Placement) -> bool:
	## 「谁替己方 HP 承受伤害」的**唯一判定**：森林守护（guarding）/ 大树守卫 / 铁栅栏
	## 三种卡走的是同一套机制，所以战场表现也必须一致（同色绿环）。
	## 以后再加同类机制，只改这里 —— 引擎与 battle_scene 读同一函数，不会两处漂移。
	if p == null:
		return false
	return p.guarding or p.card.traits.has(AETHER_GUARD_TRAIT)\
	or p.card.traits.has(IRON_FENCE_TRAIT)\
	# R340：宠物鸭也替我方 HP 承受伤害（与森林守护 / 铁栅栏 / 大树守卫同一条通道）
	or p.card.traits.has(PET_DUCK_TRAIT)\
	or p.card.has_affix(AFFIX_SHARED_SHIELD)


func _guard_cell(side:= SIDE_SELF) -> Vector2i:
	## 多个「替我 HP 承伤」候选时的**唯一优先级**（R269）：
	##   ① 挂着「共享护盾」字段的单位优先 —— 那是玩家**花一张牌指定**的坦克，
	##      若被森林守护 / 铁栅栏抢了先，这张牌就等于什么都没做；
	##   ② 其余候选一律按格位序号最小（原语义，保证同种子回放一致）。
	var best_affix:= Vector2i(-1, -1)
	var best:= Vector2i(-1, -1)
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p.owner != side or not absorbs_for_hp(p):
			continue
		if p.card.has_affix(AFFIX_SHARED_SHIELD):
			if best_affix == Vector2i(-1, -1) or cell < best_affix:
				best_affix = cell
			continue
		if best == Vector2i(-1, -1) or cell < best:
			best = cell
	if best_affix != Vector2i(-1, -1):
		return best_affix
	return best


func _absorb_by_guard(amount: int) -> bool:



	if amount <= 0:
		return false
	var cell:= _guard_cell(SIDE_SELF)
	if cell == Vector2i(-1, -1):
		return false
	var g: Placement = state.board[cell]
	var gname:= g.card.card_name
	var how:= "共享护盾" if g.card.has_affix(AFFIX_SHARED_SHIELD)\
	else ("大树守卫" if g.card.traits.has(AETHER_GUARD_TRAIT)\
	else ("铁栅栏" if g.card.traits.has(IRON_FENCE_TRAIT)\
	else ("宠物鸭" if g.card.traits.has(PET_DUCK_TRAIT) else "森林守护")))
	var dealt:= _hit_unit(g, amount, how)
	_log("%s：%s 替我方 HP 承受 %d 点伤害（剩余 %d）" % [how, gname, dealt, g.health])
	# R393：带上**格子**——演出要等攻击撞到那一帧才播（用户报「代受的受伤动画快过
	# 攻击动画」），没有格子的话场景只能干看着，不知道怎么冻结那个单位的血条数字。
	action.emit("guard_absorb", {"card": g.card, "how": how, "amount": dealt,
			"cell": cell})
	# R469：走 `_reap()` —— 代受单位若是超负荷卡，打穿后应负数存活到己方回合结束。
	_reap(cell)
	return true


func _ally_dmg_bonus(card: CardData, side: String) -> int:
	## R617：野兽之心卡面写明「可叠加」——按效果区「野性」**张数**逐份累加，
	## 别再见到第一张就 return（那样界面画 3 张、结算只认 1 张）。
	## 与致命 9226（_zone_has 不叠加）相对，和恐惧化身 9230 同走 _zone_count()。
	if card == null or card.kind != "盟友":
		return 0
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	return _zone_count(zone, BEAST_TRAIT) * BEAST_DMG_BONUS


func _relic_on_enter_buffs(p: Placement) -> void :
	## **单位落地那一刻**由道具提供的常驻加成 —— 竖琴 6052 / 骑士剑 6053 / 野兽之心。
	## 唯一口（R404 抽出）：手牌打出（`play_from_hand`）与涂装机器人 8080「变成」出来的
	## 单位共用，否则同一张盟友卡两条来路两种力量，玩家一眼就看出不对。
	## ⚠️ 三处都只写 `Placement` 字段（`harp_atk` / `sword_atk` / `health`），**不烤进**
	##    `p.card` —— `place()` 接管的是卡库共享实例，烤进去同一张卡再上场会叠成 +4。
	if p == null:
		return
	var card: CardData = p.card
	# R372 竖琴（6052）：所有己方盟友 +2 力量 —— **持续 buff**（用户口径「不论如何都只 +2」）。
	if RunState.has_relic(HARP_RELIC_ID) and p.owner == SIDE_SELF and card.kind == "盟友":
		p.harp_atk = HARP_ATK
		_log("竖琴：%s 获得 +%d 力量（%d）"
				% [card.card_name, HARP_ATK, p.effective_power()])
	# R805 蜂蜜（6079）：**所有**己方盟友移动速度 +1 —— 与竖琴逐字同构（只写 Placement 字段）。
	# ⚠️ 判据里的 `card.kind == "盟友"` 不是多余的：工事是 0 速建筑，
	#    被 +1 就变成「1 速的栅栏」，会自己走起来。
	if RunState.has_relic(HONEY_RELIC_ID) and p.owner == SIDE_SELF and card.kind == "盟友":
		p.honey_spd = HONEY_SPEED
		_log("蜂蜜：%s 移动速度 +%d（%d）"
				% [card.card_name, HONEY_SPEED, p.effective_speed()])
	# R383 骑士剑（6053）：本场第一次击杀之后**才上场**的己方盟友同样 +1 力量。
	# 与竖琴逐字同构（字段 + effective_power 出口，不烤进共享 CardData）。
	if _knight_sword_active() and p.owner == SIDE_SELF and card.kind == "盟友":
		p.sword_atk = KNIGHT_SWORD_ATK
		_log("骑士剑：%s 获得 +%d 力量（%d）"
				% [card.card_name, KNIGHT_SWORD_ATK, p.effective_power()])
	# R745 野性图腾（工具 7008）：本场已经用过 → **之后登场**的己方盟友同样 +2 力量。
	# 与竖琴逐字同构（只写 Placement 字段，不烤进共享 CardData）。
	if _wild_totem_atk > 0 and p.owner == SIDE_SELF and card.kind == "盟友":
		p.totem_atk = _wild_totem_atk
		_log("野性图腾：%s 获得 +%d 力量（%d）"
				% [card.card_name, _wild_totem_atk, p.effective_power()])
	# R761 诗（6069）：「其他职业的盟友」+2 力量 —— 与竖琴逐字同构（只写 Placement 字段）。
	if RunState.has_relic(POEM_RELIC_ID) and p.owner == SIDE_SELF and _poem_ally(card):
		p.poem_atk = POEM_ATK
		_log("诗：%s 获得 +%d 力量（%d）"
				% [card.card_name, POEM_ATK, p.effective_power()])
	# ── R792 板甲（6070）────────────────────────────────────────────
	# 「每场战斗使用的第一个盟友」获得「当前层数 × 3」生命（不叠加），但移速变为 1。
	#   * 「第一个」以**本场第一个落地的己方盟友**为准 —— 手牌打出与涂装机器人
	#     8080「变成」出来的单位共用本函数，两条来路必须给同一个结论（竖琴约定）；
	#   * 加的血并进 `relic_bonus_hp` + `card.health` + `health`，离场由
	#     `_card_leaving_field()` 减回去，不会让同一张卡回手再上场叠双份；
	#   * 移速走 `speed_cap`（`mini` 语义，0 速单位不受影响）。
	#   * R828：加值由固定 +6 改为「当前层数 × 3」（第一层 3 / 第二层 6 / 第三层 9）。
	if RunState.has_relic(PLATE_RELIC_ID) and p.owner == SIDE_SELF and card.kind == "盟友" and not _plate_first_ally_done:
		_plate_first_ally_done = true
		var plate_hp: int = RunState.current_layer * PLATE_HP_PER_LAYER
		p.relic_bonus_hp += plate_hp
		p.card.health += plate_hp
		p.health += plate_hp
		p.speed_cap = PLATE_SPEED
		_log("板甲：第一个盟友 %s 获得 +%d 生命（%d），移动速度降为 %d"
				% [card.card_name, plate_hp, p.health, p.effective_speed()])
	# ── R860 兵（6071）──────────────────────────────────────────────
	# 本场**第 3 个**落地的己方盟友可以行动两次（原为第 1 个）。`pawn_ally_twice` 只为
	# `unit_actions()` 提供判据，落地这一刻行动轮数已按老口径发过，
	# 所以这里必须按差额补发一次 —— 走 `grant_actions` 唯一口，别直接写 `acts_left`。
	if RunState.has_relic(PAWN_RELIC_ID) and p.owner == SIDE_SELF and card.kind == "盟友":
		_pawn_ally_used += 1
		if _pawn_ally_used == PAWN_AT:
			p.pawn_ally_twice = true
			state.grant_actions(p, state.unit_actions(p, SIDE_SELF))
			_log("兵：第 %d 个盟友 %s 本场可以行动两次" % [_pawn_ally_used, card.card_name])
	# ── R792 墙砖（6072）────────────────────────────────────────────
	# 所有己方工事 +4 生命（持续生效，不叠加）：同一张工事回手再上场也只 +4，
	# 因为离场时 `_card_leaving_field()` 已经把这一份减掉了。
	if RunState.has_relic(BRICK_RELIC_ID) and p.owner == SIDE_SELF and card.kind == "工事":
		p.relic_bonus_hp += BRICK_HP
		p.card.health += BRICK_HP
		p.health += BRICK_HP
		_log("墙砖：%s 获得 +%d 生命（%d）" % [card.card_name, BRICK_HP, p.health])
	# ── R1052 防御木桩（6105）──────────────────────────────────────
	# 己方「木栅栏」(8001) +4 生命。与墙砖同一条 relic_bonus_hp 通道，离场还原。
	# 判据必须同时满足：己方 + id == LOADER_GIFT_FENCE —— 敌方木栅栏（9262 塞牌）
	# 与其余工事（铁栅栏 / 活体栅栏等）都不吃这份加成。
	if (RunState.has_relic(DEFENSE_POST_RELIC_ID) and p.owner == SIDE_SELF
			and card.id == LOADER_GIFT_FENCE):
		p.relic_bonus_hp += DEFENSE_POST_HP
		p.card.health += DEFENSE_POST_HP
		p.health += DEFENSE_POST_HP
		_log("防御木桩：%s 获得 +%d 生命（%d）" % [card.card_name, DEFENSE_POST_HP, p.health])
	# ── R793 圣剑（6075）────────────────────────────────────────────
	# 每场战斗**使用的第一个盟友** +10 力量（本场一次）。「第一个」= 本场第一个落地的
	# 己方盟友 —— 与板甲 6070 同一条判据（兵 6071 自 R860 起改为第 3 个）：手牌打出与涂装机器人 8080「变成」
	# 出来的单位共用本函数，两条来路必须给同一个结论（竖琴 6052 的老约定）。
	# 只写 Placement 字段（`effective_power()` 出口）—— `place()` 接管的是卡库共享实例，
	# 烤进 `card.power` 的话同一张卡再上场会叠成 +20。
	if (RunState.has_relic(MASTER_SWORD_ID) and p.owner == SIDE_SELF
			and card.kind == "盟友" and not _master_sword_first_ally_done):
		_master_sword_first_ally_done = true
		p.master_sword_atk = MASTER_SWORD_ATK
		_log("圣剑：第一个盟友 %s 获得 +%d 力量（%d）"
				% [card.card_name, MASTER_SWORD_ATK, p.effective_power()])
	var beast_hp:= _beast_hp_bonus(card)
	if beast_hp > 0:
		p.health += beast_hp
		_log("野兽之心：%s 获得 +%d 生命（%d）" % [card.card_name, beast_hp, p.health])


func _beast_hp_bonus(card: CardData) -> int:
	## R617：与 _ally_dmg_bonus 同源，按「野性」张数逐份累加；保留 maxi(2, value)
	## 给 value 更大的产物留口（组合候选池不含效果卡，正常恒为 2）。
	if card.kind != "盟友":
		return 0
	var total := 0
	for c: CardData in state.effects:
		if c.traits.has(BEAST_TRAIT):
			total += maxi(BEAST_HP_BONUS, c.value)
	return total


func _tiger_roar(tiger: Placement) -> void :
	## 老虎 9038：**使用时**，自己场上**其他**盟友攻击 +2（不含自己）。
	## R570b：结算抽到唯一口 `_buff_other_allies_atk`（组合动作 `buff_allies_atk` 共用）。
	_buff_other_allies_atk(tiger, TIGER_ATK_BUFF, "老虎")


func _buff_other_allies_atk(p: Placement, per: int, tag: String) -> int:
	## R570b：「自己场上其他盟友攻击 +N」的唯一实现口 —— 老虎 9038 的入场钩子与
	## 组合动作 `buff_allies_atk` 共用。返回加到的盟友数。
	##
	## ⚠️ 「其他」= 排除自己（`q != p`）：老虎自己那 1 点攻击不在卡面这半句里。
	## ⚠️ 只加**盟友**，工事不加（与 `_buff_per_other_ally` 同一套判据）。
	## ⚠️ 加的是 `atk_buff`（永久），不是 `end_atk` —— 老虎原实现就是常驻加攻。
	var n := 0
	for q: Placement in state.board.values():
		if q.owner == p.owner and q.card.kind == "盟友" and q != p:
			q.atk_buff += per
			n += 1
	_log("%s：%d 个盟友攻击 +%d（不含自己）" % [tag, n, per])
	return n


func _hound_snapshot(hound: Placement) -> void :
	## 狗 9040（1 费普通盟友）：**使用时**，自己场上每有一个其他盟友 → 力量 +2。
	## R570：结算抽到唯一口 `_buff_per_other_ally`（组合动作 `buff_per_ally` 共用）。
	_buff_per_other_ally(hound, HOUND_ATK_BUFF, "狗")


func _buff_per_other_ally(p: Placement, per: int, tag: String) -> int:
	## R570：「自己场上每有一个**其他**盟友，力量 +N」的唯一实现口 ——
	## 狗 9040 的入场钩子与组合动作 `buff_per_ally` 共用。返回计到的盟友数。
	##
	## ⚠️ 「其他」= **排除自己**（`q != p`）：狗自己不算，否则一只上场就白拿 +N。
	## ⚠️ 只数**盟友**（`kind == "盟友"`），工事不算 —— 卡面写的就是「其他盟友」，
	##    这与老虎 9038「其他盟友攻击 +N」是同一套判据。
	## ⚠️ 遍历用 `p.owner` 而不是写死 SIDE_SELF：组合产物挂在哪一方就跟哪一方数。
	var n := 0
	for q: Placement in state.board.values():
		if q.owner == p.owner and q.card.kind == "盟友" and q != p:
			n += 1
	if n <= 0:
		_log("%s：场上没有其他盟友，未获得力量加成" % tag)
		return 0
	p.atk_buff += n * per
	_log("%s：场上 %d 个其他盟友 → 力量 +%d（当前 %d）" % [tag, n, n * per, p.effective_power()])
	return n


func crow_options() -> Array[int]:
	## 只列弃牌堆里的「盟友」；**乌鸦自己不算**（不能乌鸦套乌鸦无限回手）。
	var out: Array[int] = []
	for i in state.discard.size():
		var c: CardData = state.discard[i]
		if c.kind == "盟友" and not _is_crow(c):
			out.append(i)
	return out


func _is_crow(c: CardData) -> bool:
	return c != null and (c.id == CROW_ID or c.traits.has(CROW_TRAIT))


func wish_options() -> Array[int]:
	## 许愿（9168）：可选目标 = 卡组**全部**卡的下标（顺序即卡组顺序）。
	var out: Array[int] = []
	for i in state.deck.size():
		out.append(i)
	return out


func wish_cancel() -> void:
	## R990（体检 P1-7）：许愿（9168）的**取消口**。面板上一直有「放弃许愿」按钮
	##（battle_scene 的 pick 配置 `cancel_label`），但界面取消分发里没有 "wish" 分支、
	## 引擎也没有这个口 —— 按钮是死的。放弃 = 什么都不拿（这张卡已按「次元」离手，不退）。
	if not wish_pending:
		return
	wish_pending = false
	_log("许愿：放弃")
	action.emit("wish_cancel", {})


func wish_pick(deck_index: int) -> bool:
	## 许愿的结算口：把卡组第 deck_index 张**取出来**放进手牌（卡组里就没有了）。
	## ⚠️ 只做下界与状态校验：手牌上限由这张卡自己让出的位置保证（打出时已经离手）。
	if not wish_pending:
		return false
	if deck_index < 0 or deck_index >= state.deck.size():
		return false
	var c: CardData = _own_card(state.deck[deck_index])
	state.deck.remove_at(deck_index)
	state.hand.append(c)
	wish_pending = false
	_log("许愿：%s 从卡组加入手卡" % c.card_name)
	return true


func crow_trigger() -> void :


	crow_pending = false
	if state.hand_full():
		_log("乌鸦：手牌已满（%d 张），无法取回盟友" % FieldState.HAND_LIMIT)
		return
	if crow_options().is_empty():
		_log("乌鸦：弃牌堆里没有盟友，效果落空")
		return
	crow_pending = true
	_log("乌鸦：从弃牌堆选择一张盟友回到手牌")


func crow_recall(discard_index: int) -> bool:
	if not crow_pending:
		return false
	if discard_index < 0 or discard_index >= state.discard.size():
		return false
	var c: CardData = _own_card(state.discard[discard_index])
	if c.kind != "盟友" or _is_crow(c):
		return false   # 乌鸦不能把另一张乌鸦叫回手里
	state.discard.remove_at(discard_index)
	state.hand.append(c)
	crow_pending = false
	_log("乌鸦：%s 从弃牌堆回到手牌" % c.card_name)
	action.emit("crow_recall", {"card": c})
	return true


func regret_options() -> Array[int]:
	## R766 懊悔（9265）：可选目标 = **弃牌区里其他职业卡**的下标（顺序即弃牌区顺序）。
	## 判据只走 `_other_class_card()`，与猴爪发卡同一口 —— 不在这里另写一份职业判定。
	var out: Array[int] = []
	for i in state.discard.size():
		if _other_class_card(state.discard[i]):
			out.append(i)
	return out


func regret_pick(discard_index: int) -> bool:
	## R766 懊悔的结算口：把弃牌区第 discard_index 张**移除** —— 这就是「消失」
	## （口径见 canonical rules：消失 = 本场对战移除）。它已经在弃牌区了，
	## 所以既不进消耗区、也不回任何区域，直接抹掉。
	if not regret_pending:
		return false
	if discard_index < 0 or discard_index >= state.discard.size():
		return false
	var c: CardData = state.discard[discard_index]
	if not _other_class_card(c):
		return false
	state.discard.remove_at(discard_index)
	regret_pending = false
	_log("懊悔：弃牌区的「%s」消失" % c.card_name)
	action.emit("regret_pick", {"card": c})
	return true


func _whale_wrath(side: String, target, card: CardData) -> String:



	var detail:= str(_op_deal_damage(side, _spell_dmg(side, WHALE_WRATH_DMG, card), target))
	if side != SIDE_SELF or over:
		return detail
	if state.hand_full():
		_log("鲸鱼之怒：手牌已满（%d 张），无法从弃牌堆取牌" % FieldState.HAND_LIMIT)
		return detail
	if state.discard.is_empty():
		_log("鲸鱼之怒：弃牌堆没有卡可取，效果落空")
		return detail
	whale_pending = true
	# 叠加记账：蓄力让这张卡生效 2 次 → 可取 4 张（不是把 2 覆盖成 2）
	whale_remaining += WHALE_PICK_COUNT
	# R479：按弃牌堆实际张数收口 —— 池里只有 1 张时就是「可取 1 张」，
	# 不许面板写着「还可取 2 张」却只摆得出一张卡。
	whale_remaining = mini(whale_remaining, state.discard.size())
	_log("鲸鱼之怒：从弃牌堆选择 %d 张卡加入手卡（可少选 / 跳过）" % whale_remaining)
	return "%s；从弃牌堆取 %d 张" % [detail, whale_remaining]


func whale_options() -> Array[int]:
	var out: Array[int] = []
	for i in state.discard.size():
		out.append(i)
	return out


func whale_pick(discard_index: int) -> bool:


	if not whale_pending:
		return false
	if discard_index < 0 or discard_index >= state.discard.size():
		return false
	if state.hand_full():
		_log("鲸鱼之怒：手牌已满，结束取牌")
		whale_pending = false
		whale_remaining = 0
		return false
	var c: CardData = _own_card(state.discard[discard_index])
	state.discard.remove_at(discard_index)
	state.hand.append(c)
	whale_remaining -= 1
	_log("鲸鱼之怒：%s 从弃牌堆回到手牌" % c.card_name)
	action.emit("whale_pick", {"card": c})
	# R479：池子取空就结束 —— 只有一张可选时，取走它就算办完，
	# 不该让玩家再点一次「不选了」。
	if whale_remaining <= 0 or state.discard.is_empty():
		whale_pending = false
		whale_remaining = 0
	return true


func whale_skip() -> void :
	if not whale_pending:
		return
	_log("鲸鱼之怒：放弃剩余 %d 张的取牌" % whale_remaining)
	whale_pending = false
	whale_remaining = 0




func _effect_damage_reduction() -> int:
	## 效果区里带「减伤」trait 的牌，按 `value` 逐张累加（唯一口，`_hp_damage_taken` 调）。
	## ⚠️ R688：迅捷 9002 已改成幽深回响，卡库里目前**没有**「减伤」效果牌。
	##    通道保留 —— 组合产物 / 后续新卡仍可挂这个 trait，别当成死代码删掉。



	var total:= 0
	for c: CardData in state.effects:
		if c.traits.has("减伤"):
			total += c.value
	return total


static func is_damage_capped(id: int) -> bool:
	## R780b：吃「每回合最多受到 20 点伤害」这条上限的卡 —— 赫尔墨斯 9140 + 量产型 9188。
	## **名单只此一处**：引擎两个扣血口、界面 `damage_cap_left()`、测试边界全问这里。
	## 抽成静态判据（同 `GameBuild.is_release()` 的做法）：测试可以只传 id 验边界，
	## 不用每验一张就造一个引擎；以后再加同类卡也只改这一个函数。
	return id == HERMES_ID or id == HERMES_MASS_ID


func damage_cap_left(p: Placement) -> int:
	## R780b：这张卡**本回合**还能受多少伤害；返回 -1 = 不吃这条上限（各卡通用）。
	## 0 就是界面必须表现的那个「现在打它一点也进不去」——
	## 卡面力场环 / 右上角「免伤」图标 / 命中时「免伤 N」飘字，全部读这一条，
	## 谁都不许在别处再算一次（否则「环亮着却还在掉血」这种自相矛盾迟早出现）。
	if p == null or p.card == null or not is_damage_capped(p.card.id):
		return -1
	var taken: int = p.turn_dmg_taken if p.turn_dmg_key == turn_number else 0
	return maxi(0, HERMES_DMG_CAP - taken)


func _cap_turn_damage(p: Placement, dmg: int) -> int:
	## R780 赫尔墨斯（9140）/ R780b 量产型赫尔墨斯（9188）：「每回合最多受到 20 点伤害」。
	## 位置 = **两个扣血落地口的最后一格**（`p.health -= dmg` 的**前一格**，
	## 正义背刺倍率乘完之后）：卡面说的是「受到」，也就是**最终真正扣掉的血** ——
	## 倍率 / 减伤 / 护甲全算完才封顶，顺序反了会被 `dmg *= jb_mult` 突破上限。
	## ⚠️ 不放进 `_unit_damage_taken()`：那里只是减伤链，护甲还没扣；
	##    而且 `_op_deal_damage()` 是先过那条链、再自己扣血，两条口共用一个函数
	##    才能保证「单目标技能」和「普攻 / 多格效果」口径一致。
	## ⚠️ 累计只记**实际扣掉的血**：护甲吸收掉的、被一次性能量屏障免掉的不占额度，
	##    否则「有护甲反而更快打满上限」。
	## 回合口径 = `turn_number`（整轮；只有我方回合开始 +1）—— 换回合后 key 失配，
	## 额度自动归零，不用扫全场重置。
	if p == null or p.card == null or dmg <= 0:
		return dmg
	var left:= damage_cap_left(p)
	if left < 0:
		return dmg
	if p.turn_dmg_key != turn_number:
		p.turn_dmg_key = turn_number
		p.turn_dmg_taken = 0
	# R780b：被挡掉多少也要报出去 —— 额度吃满时 `dmg` 直接归 0，`_hit_unit` 尾部
	# 那条 `fx_impact` 判的是 `if dmg > 0`，根本不会发。于是敌人一拳打上来
	# **画面一动不动**，玩家只会以为卡死了。`damage_capped` 就是「这一下被吃掉」
	# 的唯一表现来源（界面侧见 battle_scene 的同名分支）。
	var blocked:= maxi(0, dmg - left)
	if left <= 0:
		_log("%s：本回合已受满 %d 点伤害，这一下全免" % [p.card.card_name, HERMES_DMG_CAP])
	elif blocked > 0:
		_log("%s：本回合伤害上限 %d 点 —— 这一下 %d 封顶到 %d" % [
			p.card.card_name, HERMES_DMG_CAP, dmg, left])
	if blocked > 0:
		dmg = left
		action.emit("damage_capped", {"cell": _cell_of(p), "card": p.card,
				"blocked": blocked, "dealt": dmg, "cap": HERMES_DMG_CAP,
				"side": p.owner})
	p.turn_dmg_taken += dmg
	return dmg


func _unit_damage_taken(p: Placement, amount: int, kind := "") -> int:
	## `kind`（R152，R972 收口成三态）：
	##   "attack" = 单位普通攻击；
	##   "spell"  = **正在结算的技能卡**打出的伤害；
	##   "other"（以及一切未分类）= 陷阱 / 中毒·点燃这类持续伤害 / 反伤 / 效果卡 /
	##   场地与关卡效果 / 自损。
	## ⚠️ R972（店长报的 bug）：旧口径「非攻击即技能」让「受到技能伤害降低 / 减半 /
	##   最多 3 点」把陷阱、中毒、反伤、效果卡的伤害一起减了。现在**只有 "spell" 才吃
	##   技能减伤**；但金鸭蛋 9285「非攻击伤害」与启示者阶段 3「攻击以外」仍按
	##   `kind != "attack"` 判 —— 那两条卡面本来就是「除普攻全都算」，别一起改成 "spell"。
	## 来源判定唯一口：`_hit_unit()` / `_op_deal_damage()` 调这里的 `_in_spell_scope()`。
	## 单位**受击前的减伤唯一口** —— 普通攻击 / 单目标技能 / 多格效果 / 陷阱 / 死亡 /
	## 反伤，全都要经过这里，否则减伤会被绕过。
	## ⚠️ 引擎里单位扣血有**两个落地口**：`_hit_unit`（普通攻击、多格、陷阱、死亡…）与
	##   `_op_deal_damage`（**单目标技能**那条）。两边都必须调本函数 —— 此前
	##   道具「护心」的 `_relic_damage_taken` 就是在这两处各写了一遍，正是收口的原因。
	## 判定顺序：① 自身减伤（犀牛 9016，R125）→ ② 赫卡同克瑞斯孤军（仅攻击，R152）
	##   → ③ 量产型赫利俄斯光环（仅技能，R152）→ ④ 道具减伤（护心 6006，仅己方）。
	## ⚠️ 只有 `amount > 0` 才减：否则 `maxi(1, 0 - 1)` 会把「0 伤害」**加成 1 点**。
	var dmg:= amount
	# ⓪ R451 母舰（9208）：**免疫所有伤害** —— 排在减伤链**最前面**：连减伤 / 护甲都不该被它
	#   触发（它掉血只有一条路：友方被破坏时引擎**直接扣** `Placement.health`，
	#   见 `_mothership_on_ally_death()`）。放在护甲那一步之后会被护甲先吃掉一层，属于错口径。
	if p != null and p.card != null and dmg > 0 and p.card.traits.has(MOTHERSHIP_TRAIT):
		_log("%s：免疫所有伤害（挡下 %d 点）" % [p.card.card_name, dmg])
		return 0
	# ⓪c R954 启示者阶段 2（9202）：**每回合受到的第一次伤害无效**。
	#    * 位置：排在封顶 / 减伤 / 护甲**之前** —— 这是「整下没进去」，不是「减伤」，
	#      先减再挡等于让卡面写着的「无效」变成「打了折」。
	#    * 判据 `revelator_shield_turn != turn_number` 就是「本回合还没用掉额度」；
	#      用掉即记下轮次号，同轮后续伤害正常结算（`turn_number` 只在我方回合 +1）。
	#    * 只认 `boss_phase == 2`：阶段 3 已换效果卡，`>= 2` 会把它也罩上（R420 老账）。
	if (p != null and p.card != null and dmg > 0
			and p.card.id == REVELATOR_ID and p.boss_phase == 2
			and p.revelator_shield_turn != turn_number):
		p.revelator_shield_turn = turn_number
		_log("电磁屏障：挡下本回合第一次伤害（%d 点）" % dmg)
		action.emit("revelator_shield_absorb", {"cell": _cell_of(p), "card": p.card,
				"blocked": dmg, "side": p.owner})
		return 0
	# ⓪b R856 金鸭蛋（9285）：**受到非攻击伤害时，每次最多受到 1 点**。
	#     * 位置：「封顶」不是「减伤」—— 排在所有 flat 减伤之前，先封顶再走后续链条，
	#       否则「10 伤 → 减 2 → 再减半 → 3」会绕过卡面的「每次最多 1 点」。
	#     * 分流：`kind != "attack"`（卡面写的是「**非攻击**」→ 技能 / 效果 / 陷阱 / 持续伤害
	#       全算；R972 起技能减伤那条链已改成 `== "spell"`，这里**故意不同**，别顺手统一）。
	#       普攻照常按真实伤害打 —— 蛋只有 3 血，普攻一刀就碎，这是它唯一的弱点。
	#     * 判据只认 id：鸭蛋 9022 是玩家侧单位，不带这条上限。
	if (p != null and p.card != null and p.card.id == GOLDEN_EGG_ID
			and kind != "attack" and dmg > GOLDEN_EGG_HIT_CAP):
		var egg_before: int = dmg
		dmg = GOLDEN_EGG_HIT_CAP
		_log("金鸭蛋：非攻击伤害 %d → %d（每次最多 %d）" % [
			egg_before, dmg, GOLDEN_EGG_HIT_CAP])

	if p != null and p.card != null and dmg > 0 and p.card.traits.has(RHINO_TRAIT):
		var before:= dmg
		dmg = maxi(1, dmg - RHINO_DAMAGE_REDUCE)
		if dmg != before:
			_log("犀牛：受到的伤害 %d → %d" % [before, dmg])
	# ①a2 R568：**组合产物**带上半卡的永续减伤（犀牛「受到伤害减少 1 点，但至少仍要受到 1 点」）。
	#   用户实测：「永续效果似乎被吞了。犀牛既然有受到伤害 -1 的持续效果，应该加入上半」。
	#   永续段记在 `assemble.passive` 里：上半那张犀牛不当承载体时 trait「犀牛」不会跟过来，
	#   只靠文本就是「写着减伤、一点没减」。这里让它真正落地，下限同犀牛（至少仍受 1 点）。
	#   ⚠️ 承载体**本身**就是犀牛时，`AssembleRules.build` 已把 `reduce` 清零（trait 那条减过了），
	#     这里读到 0 —— 不会叠成减 2。
	if p != null and p.card != null and dmg > 0 and not p.card.assemble.is_empty():
		var pv: Dictionary = p.card.assemble.get("passive", {})
		var pr: int = int(pv.get("reduce", 0))
		if pr > 0:
			var pb:= dmg
			dmg = maxi(1, dmg - pr)
			if dmg != pb:
				_log("%s：组合永续减伤 → 受到的伤害 %d → %d" % [p.card.card_name, pb, dmg])
	# ①b 重甲战车（8058，R275）：**每拥有一层改造，受到的伤害 -1，至少仍受 1 点**。
	#    层数随身（手牌 / 牌库攒的也算），所以只读 `upgrade_stacks`、不另存字段。
	if p != null and p.card != null and dmg > 0 and p.card.id == HEAVY_TANK_ID \
			and p.upgrade_stacks > 0:
		var tb:= dmg
		dmg = maxi(1, dmg - p.upgrade_stacks * HEAVY_TANK_REDUCE_PER_STACK)
		if dmg != tb:
			_log("重甲战车：改造 ×%d → 受到的伤害 %d → %d" % [p.upgrade_stacks, tb, dmg])
	# ①c 加厚装甲（8044，R275）：每次施加累计 `dmg_reduce`，同样「至少 1 点」。
	#    只记 Placement：离场时随单位一起消失（卡面写明「只在场上有效」）。
	if p != null and dmg > 0 and p.dmg_reduce > 0:
		var ab:= dmg
		dmg = maxi(1, dmg - p.dmg_reduce)
		if dmg != ab:
			_log("%s：加厚装甲减伤 %d → 受到的伤害 %d → %d" % [p.card.card_name, p.dmg_reduce, ab, dmg])
	# ①c2 R856 太阳熔炉（赫利俄斯 9130）：它在场时，场上所有「量产型」卡受到的
	#     **技能**伤害 -SUN_FORGE_SPELL_REDUCE（最少仍受 1 点）。
	#     * 位置：flat 减伤段（与犀牛 / 加厚装甲同一条「至少 1 点」下限），**排在各类
	#       减半之前** —— 与「先加成、再减半」同口径：10 伤 → -2 = 8 → 减半 = 4。
	#     * 分流：`kind == "spell"`（R972 起「只有技能卡结算」才算技能伤害）—— 普攻、
	#       陷阱、持续伤害、效果卡都不吃这 2 点。
	#     * 两个判据都是唯一口：`GameEngine.is_mass_produced()`（trait + 名字前缀）
	#       与 `state.has_sun_forge(p.owner)`（实时扫场面，光源一拆立刻失效）。
	#     * 光源自己（9130 赫利俄斯）不是量产型，天然不在受惠名单 —— 它挨打照常。
	if (p != null and p.card != null and dmg > 0 and kind == "spell"
			and is_mass_produced(p.card) and state.has_sun_forge(p.owner)):
		var sfb:= dmg
		dmg = maxi(1, dmg - SUN_FORGE_SPELL_REDUCE)
		if dmg != sfb:
			_log("%s：技能伤害 %d → %d（太阳熔炉 -%d）" % [
					p.card.card_name, sfb, dmg, SUN_FORGE_SPELL_REDUCE])
	# ①g R797 龟壳（6078）：**上回合没有攻击过的己方单位**受到的伤害 -SHELL_REDUCE。
	#    只认己方（`p.owner == SIDE_SELF`）—— 敌人挨打不减，否则等于给对面一件免费道具；
	#    与上面几条同为 flat 减伤、同一条「至少仍受 1 点」下限。
	if (p != null and dmg > 0 and p.owner == SIDE_SELF and not p.attacked_prev_turn
			and RunState.has_relic(SHELL_RELIC_ID)):
		var sh_before:= dmg
		dmg = maxi(1, dmg - SHELL_REDUCE)
		if dmg != sh_before:
			_log("龟壳：%s（上回合未攻击）受到的伤害 %d → %d" % [
					p.card.card_name, sh_before, dmg])
	# ①e 空号：原「土元素（9218）光环 -1 伤」随该卡在 R536 删除，编号不复用 ——
	#    免得对不上其它地方引用的 ①d / ①f。
	# ①d 关卡效果卡「枭熊之怒」（9212，R467）：**半血以上**受到的伤害 -1（至少仍受 1 点）。
	#    判据用「扣血之前」的生命 —— 这一下把枭熊从半血以上打进半血以下时，它吃的是
	#    「半血以上」那一档；下一刀起才换成践踏。效果卡不在敌方效果区就不生效（卡面是关卡效果）。
	if p != null and p.card != null and dmg > 0 and p.card.traits.has(OWLBEAR_TRAIT) \
			and p.health * 2 > p.card.health \
			and _zone_has(state.enemy_effects, OWLBEAR_INSTINCT_TRAIT):
		var ob:= dmg
		dmg = maxi(1, dmg - OWLBEAR_GUARD)
		if dmg != ob:
			_log("%s（半血以上）：受到的伤害 %d → %d" % [p.card.card_name, ob, dmg])
	# ①f 标记（9224，R503）：**站在标记格上的敌人**受到的伤害 +`mark_bonus`；
	#    效果区有「致命」（9226）时**改为**额外 50%（向上取整）—— 卡面写的是「改为」，
	#    所以两者是替代关系，不叠加。位置在 flat 减伤之后、各类减半之前：
	#    「先加成、再减半」才符合玩家直觉（10 伤 +3 → 13，被减半 → 6）。
	if p != null and dmg > 0 and _is_marked_enemy(p):
		var mk_before:= dmg
		if _zone_has(state.effects, FATAL_TRAIT):
			dmg = (dmg * FATAL_NUM + FATAL_DEN - 1) / FATAL_DEN
			_log("致命（标记）：%s 受到的伤害 %d → %d（+50%%）" % [
				p.card.card_name, mk_before, dmg])
		else:
			dmg += state.mark_bonus
			_log("标记：%s 受到的伤害 %d → %d（+%d）" % [
				p.card.card_name, mk_before, dmg, state.mark_bonus])
	# ② 赫卡同克瑞斯（9136，R152）：孤军成立（hecaton_atk > 0）时受到的**攻击**伤害减半。
	#    向下取整（int 除法）但至少 1 点 —— 与犀牛口径一致，1 点攻击不会被减成 0。
	if p != null and p.card != null and dmg > 0 and kind == "attack" and p.hecaton_atk > 0:
		var hb:= dmg
		dmg = maxi(1, dmg / 2)
		if dmg != hb:
			_log("%s 孤军：攻击伤害 %d → %d（减半）" % [p.card.card_name, hb, dmg])
	# ②b 执法者（9223，R502）：自己场上有「量产型俄倪厄」时，**自身受到的伤害减半**
	#     （去尾、至少 1）。**不分攻击 / 技能** —— 卡面写的是「受到的伤害」，没限定来源，
	#     所以这条不吃 `kind` 分流（与 ② 孤军只挡攻击不同，别照抄）。
	#     档位排在 ③ 量产型赫利俄斯光环**之前**：光环照顾的是「除自己以外的己方单位」，
	#     两者作用对象互不重叠，顺序不影响数值，但离 ② 近一点更好读。
	if p != null and p.card != null and dmg > 0 and p.card.id == ENFORCER_ID \
			and state.has_enforcer_minion(p.owner):
		var fb:= dmg
		dmg = maxi(1, dmg / 2)
		if dmg != fb:
			_log("执法者（有小弟在场）：受到的伤害 %d → %d（减半）" % [fb, dmg])
	# ③ 量产型赫利俄斯（9137，R152）光环：除自己以外的己方单位，**技能**伤害减半
	#    （向上取整 —— 用户口径）。实时扫场面：塔被打掉 → 光环立刻失效。
	if p != null and p.card != null and dmg > 0 and kind == "spell" \
			and p.card.id != MASS_HELIOS_ID and state.has_mass_helios(p.owner):
		var mb:= dmg
		dmg = maxi(1, (dmg + 1) / 2)
		if dmg != mb:
			_log("%s：技能伤害 %d → %d（量产型赫利俄斯光环，向上取整）" % [p.card.card_name, mb, dmg])
	# ③b 启示者阶段 2（R356）：「自身受到技能伤害减半」—— 与量产型赫利俄斯同一条通道
	#     （非攻击即技能），但**只对启示者自己**生效，且去尾（向下取整、至少 1）。
	if p != null and p.card != null and dmg > 0 and kind == "spell" \
			and p.boss_phase == 2:
		var rvb:= dmg
		dmg = maxi(1, dmg / 2)
		if dmg != rvb:
			_log("启示者（电磁屏障）：技能伤害 %d → %d（减半）" % [rvb, dmg])
		# R373（用户口径「每次启示者受到技能伤害，向对方弃牌库中添加一张麻痹」）：
		# **每一次**技能伤害都塞 —— 多段技能就是多张（这是这一阶段的压力来源）。
		# ⚠️ 判据与上面这条减半完全同源（非攻击 + boss_phase == 2），所以「能吃减半的
		#    那一下」与「会塞麻痹的那一下」永远是同一批，不会出现只给其中一边。
		_add_paralysis(p)
	# ③c 启示者阶段 3（R371）：「场上有其他单位时免疫攻击以外的伤害」。
	#     排在 ③b **之后**：阶段 3 已经不吃电磁屏障那条（`boss_phase == 2` 才减半），
	#     这里是**完全免疫**，所以直接返回 0。
	#     判据收敛在 `_revelator_has_escort()`（只数它自己一方的随从，理由写在那儿）。
	if p != null and p.card != null and dmg > 0 and kind != "attack" \
			and p.boss_phase >= 3 and _revelator_has_escort(p):
		_log("启示者（阶段 3）：场上还有随从 → 免疫这次非攻击伤害")
		return 0
	# ③c2 R541 护盾构装体（9244）：「这张卡在场时，其他己方单位受到的伤害减半」。
	#     与量产型赫利俄斯（③）同一条「实时扫场面」通道 —— 构装体被打掉，光环立刻断。
	#     **向上取整、至少 1 点**（与量产型赫利俄斯同口径；向下取整会把 1 点伤害减成 0）。
	#     ⚠️ 不按来源分流：卡面写的是「受到的伤害」，攻击 / 技能都吃（与执法者 ②b 同理）。
	#     ⚠️ 排在 ③d **之前**：技能抗性那条是「最终落地值封顶」，必须让各种减半先算完。
	if p != null and p.card != null and dmg > 0 and not p.card.traits.has(SHIELD_TRAIT) \
			and state.has_shield_construct(p.owner):
		var scb:= dmg
		dmg = maxi(1, (dmg + 1) / 2)
		if dmg != scb:
			_log("%s：伤害 %d → %d（护盾构装体光环，向上取整）" % [p.card.card_name, scb, dmg])
	# ③d 技能抗性（熔岩巨人 1071，R427 用户口径「受到技能伤害最多为 3 点」）：
	#     放在减伤链**最后一格**（启示者阶段 3 之后、道具之前）—— 「最多 3 点」说的是
	#     **最终落地值**：先让各种减伤算完再封顶；顺序反了会把 10 伤算成 1（减 2 再封顶 3 之前的中间值）。
	#     ⚠️ 多段技能是**每一段各封一次**（龙息 5 口 = 最多 15），不是整张卡合计 3。
	#     ⚠️ 只封伤害：降攻 / 冰封 / 点燃这类附带效果在各自函数里照常结算 ——
	#        R427 之前那 16 处 `if traits.has(...) : return` 的早退就是「效果整段消失」的根源。
	if p != null and p.card != null and dmg > SPELL_RESIST_CAP and kind == "spell" \
			and p.card.traits.has(SPELL_RESIST_TRAIT):
		var cb:= dmg
		dmg = SPELL_RESIST_CAP
		_log("%s：技能抗性 → 技能伤害 %d 封顶到 %d" % [p.card.card_name, cb, dmg])
	if p != null and p.owner == SIDE_SELF:
		dmg = _relic_damage_taken(dmg)
	# R162：护甲优先吸收伤害（只扣护甲、不扣生命；吸收不完的才扣 HP）。
	if p != null and p.armor > 0 and dmg > 0:
		var absorbed := mini(dmg, p.armor)
		p.armor -= absorbed
		dmg -= absorbed
		_log("%s 的护甲吸收 %d 点伤害（剩余护甲 %d）" % [p.card.card_name, absorbed, p.armor])
		action.emit("armor_absorb", {"cell": _cell_of(p), "card": p.card, "side": p.owner,
				"absorbed": absorbed, "remaining": p.armor})
		if dmg <= 0:
			return 0
	return dmg


# ══════════════════════════════════════════════════════════════════════════
#  R384：伤害预览（**只读**）—— 目标格上那个「-N」的唯一来源
# ══════════════════════════════════════════════════════════════════════════
# 为什么不直接 `_hit_unit()` 试打一下：它会真扣血、真扣护甲、真发 `action`、真写日志，
#   还会触发护盾转发 / 启示者代受 / 死亡结算 —— 拖牌时每帧调一次等于把整场打穿。
# 为什么不用「深拷贝 state 再试打」：技能结算里还夹着 RunState 道具、rng、手牌流失，
#   拷一个 FieldState 盖不住，算出来的数也不可信。
# 所以这里是 `_hit_unit()` / `_op_deal_damage()` 减伤链的**逐条只读镜像**。
# ⚠️ 纪律：改 `_unit_damage_taken()` 的减伤链，**必须同步改这里**；
#    `test_engine.gd` 的 R384 断言块锁住「预览值 == 实际扣血值」（改漏了就红）。
# ⚠️ 拿不准就给 -1（界面干脆不画数字）—— 报错一次比不报的伤害大得多。
const PREVIEW_NO_DMG := -1

func _revelator_cover_amount(p: Placement, amount: int) -> int:
	## `_revelator_split()` 的**只读**版：只算「会被接通友军分走多少」，不结算。
	## 分走的永远是 `amount / 2`，与挑哪一只友军无关 → 不必复刻「挑血最高」那段。
	if p == null or p.card == null or p.card.id != REVELATOR_ID or p.boss_phase < 3:
		return 0
	if amount < 2:
		return 0
	var cell:= _cell_of(p)
	if cell.x < 0:
		return 0
	for c: Vector2i in _component_of_cell(cell):
		var q: Placement = state.unit_at(c)
		if q != null and q != p and q.owner == SIDE_OPPONENT:
			return amount / 2
	return 0


func preview_hit_damage(p: Placement, amount: int, is_attack := false,
		in_spell := false, before_armor := false) -> Dictionary:
	## 这一个单位**最终会掉多少血**（只读）。返回 `{"dmg": int, "tag": String}`：
	##   `dmg == -1` = 给不出确数（界面不画数字）；`tag` = 为什么 / 被谁挡了。
	## `is_attack` = 单位普通攻击（减伤链按「攻击」分流）；`in_spell` = **这一笔是技能卡
	## 打出来的**（R972 起它还决定「技能减伤」吃不吃的四条判据，与 `_unit_damage_taken()`
	## 的 `kind == "spell"` 一一对应；快速符文的加倍也走这一路）。
	if p == null or p.card == null:
		return {"dmg": PREVIEW_NO_DMG, "tag": ""}
	# ① 易伤（对应 `_hit_unit` 开头那两条，顺序不能反：先加伤、再减伤）
	var amount2:= amount
	var aura:= _scout_aura_bonus(p, _cell_of(p))
	if aura > 0:
		amount2 += aura
	if p.owner != SIDE_SELF and _rapid_enemy_bonus > 0:
		amount2 += _rapid_enemy_bonus
	if in_spell and not is_attack and p.owner == SIDE_OPPONENT and p.cannot_act_next_turn():
		amount2 += _swift_rune_extra(amount2)
	# R990 正义背刺（6064，R586）：与两个落地口的 `dmg *= jb_mult` **同判据、同位置**
	#（易伤 / 极速 / 快速符文之后，一次性防御 / 代受 / 减伤链之前）。R586 漏了这处镜像：
	#    对满血敌人悬停显示 X、实扣 2X。
	amount2 *= _justice_backstab_mult(p, true)
	if amount2 <= 0:
		return {"dmg": 0, "tag": ""}
	# ② 一次性防御：`_hit_unit` 与 `_op_deal_damage` 对它们处理不同（单目标技能卡**不**消耗
	#    能量屏障、**不**被护盾生成器转发）→ 预览不去猜走的是哪条路，一律不报数字。
	# ⓪b R451 母舰：免疫所有伤害 → 预览直接 0（与 `_unit_damage_taken()` 同一条判据，
	#     顺序也一致：都在减伤链之前）。
	if p.card.traits.has(MOTHERSHIP_TRAIT):
		return {"dmg": 0, "tag": "免疫所有伤害"}
	# ⓪c R954 启示者阶段 2：每回合第一次伤害无效。
	#     ⚠️ 这是 `_unit_damage_taken()` 的**只读镜像**，判据必须逐字一致 ——
	#        只改一边时悬停显示 10、实扣 0（或反过来），R856e 就是这么漏的。
	if (p.card.id == REVELATOR_ID and p.boss_phase == 2
			and p.revelator_shield_turn != turn_number):
		return {"dmg": 0, "tag": "电磁屏障：本回合第一次伤害无效"}
	# ⓪b R856 金鸭蛋（9285）：受到非攻击伤害时每次最多 1 点。
	#     与 `_unit_damage_taken()` 的 ⓪b **同判据**（`kind != "attack"` ↔ `not is_attack`）、
	#     **同位置**（母舰之后、所有 flat 减伤之前 —— 封顶不是减伤，先封顶再减）。
	#     ⚠️ R856 初版漏了这条镜像：悬停 10 点技能显示 10、实打只掉 1。
	if p.card.id == GOLDEN_EGG_ID and not is_attack and amount2 > GOLDEN_EGG_HIT_CAP:
		amount2 = GOLDEN_EGG_HIT_CAP
	if p.first_hit_shield:
		return {"dmg": PREVIEW_NO_DMG, "tag": "免疫下一次伤害"}
	if _shield_gen_for(p) != null:
		return {"dmg": PREVIEW_NO_DMG, "tag": "改由护盾生成器承受"}
	# ③ 启示者阶段 3：有随从 → 完全免疫；有接通友军 → 只吃一半（去尾）
	if not is_attack and p.boss_phase >= 3:
		if _revelator_has_escort(p):
			return {"dmg": 0, "tag": "阶段 3：免疫"}
		var cover:= _revelator_cover_amount(p, amount2)
		if cover > 0:
			amount2 = maxi(0, amount2 - cover)
			if amount2 <= 0:
				return {"dmg": 0, "tag": "阶段 3：接通友军代受"}
	# ④ 减伤链（顺序逐条对齐 `_unit_damage_taken`）
	var dmg:= amount2
	if dmg > 0 and p.card.traits.has(RHINO_TRAIT):
		dmg = maxi(1, dmg - RHINO_DAMAGE_REDUCE)
	# R990：与 `_unit_damage_taken()` 的 ①a2 同判据、同位置（犀牛之后、重甲战车之前）
	#    —— 组合产物带的半卡永续减伤。R568 漏了这处镜像：写着减 N、悬停仍报原数。
	if dmg > 0 and not p.card.assemble.is_empty():
		var pr: int = int((p.card.assemble.get("passive", {}) as Dictionary).get("reduce", 0))
		if pr > 0:
			dmg = maxi(1, dmg - pr)
	if dmg > 0 and p.card.id == HEAVY_TANK_ID and p.upgrade_stacks > 0:
		dmg = maxi(1, dmg - p.upgrade_stacks * HEAVY_TANK_REDUCE_PER_STACK)
	if dmg > 0 and p.dmg_reduce > 0:
		dmg = maxi(1, dmg - p.dmg_reduce)
	# R856 太阳熔炉：与 `_unit_damage_taken()` 的 ①c2 同判据（R972 起是 `in_spell`）、同位置
	if (dmg > 0 and in_spell and is_mass_produced(p.card)
			and state.has_sun_forge(p.owner)):
		dmg = maxi(1, dmg - SUN_FORGE_SPELL_REDUCE)
	# R990 龟壳（6078，R797）：与 `_unit_damage_taken()` 的 ①g **同判据、同位置**
	#    （太阳熔炉之后、枭熊之怒之前；flat 减伤、至少仍受 1 点）。
	#    R797 漏了这处镜像：带龟壳时己方「上回合未攻击」单位悬停报的数比实扣多 2。
	if (dmg > 0 and p.owner == SIDE_SELF and not p.attacked_prev_turn
			and RunState.has_relic(SHELL_RELIC_ID)):
		dmg = maxi(1, dmg - SHELL_REDUCE)
	# R467 枭熊之怒（9212）：与 `_unit_damage_taken()` 的 ①d 同位置同理
	if dmg > 0 and p.card.traits.has(OWLBEAR_TRAIT) and p.health * 2 > p.card.health \
			and _zone_has(state.enemy_effects, OWLBEAR_INSTINCT_TRAIT):
		dmg = maxi(1, dmg - OWLBEAR_GUARD)
	# R503 标记（9224）：与 `_unit_damage_taken()` 的 ①f 同判据、同位置
	if dmg > 0 and _is_marked_enemy(p):
		if _zone_has(state.effects, FATAL_TRAIT):
			dmg = (dmg * FATAL_NUM + FATAL_DEN - 1) / FATAL_DEN
		else:
			dmg += state.mark_bonus
	if dmg > 0 and is_attack and p.hecaton_atk > 0:
		dmg = maxi(1, dmg / 2)
	# R502 执法者（9223）：与 `_unit_damage_taken()` 的 ②b 同判据、同位置（不分攻击/技能）
	if dmg > 0 and p.card.id == ENFORCER_ID and state.has_enforcer_minion(p.owner):
		dmg = maxi(1, dmg / 2)
	# R972：与 ③ 同判据 —— 只有技能伤害减半
	if dmg > 0 and in_spell and p.card.id != MASS_HELIOS_ID \
			and state.has_mass_helios(p.owner):
		dmg = maxi(1, (dmg + 1) / 2)
	# R972：启示者阶段 2 只减技能伤害（与 `_unit_damage_taken()` ③b 同判据）
	if dmg > 0 and in_spell and p.boss_phase == 2:
		dmg = maxi(1, dmg / 2)
	# R541 护盾构装体（9244）：与 `_unit_damage_taken()` 的 ③c2 同判据、同位置
	if dmg > 0 and not p.card.traits.has(SHIELD_TRAIT) and state.has_shield_construct(p.owner):
		dmg = maxi(1, (dmg + 1) / 2)
	# R972：技能抗性只封技能（与 ③d 同判据）
	if dmg > SPELL_RESIST_CAP and in_spell and p.card.traits.has(SPELL_RESIST_TRAIT):
		dmg = SPELL_RESIST_CAP    # R427：与 `_unit_damage_taken()` 的 ③d 同位置同理
	if dmg > 0 and p.owner == SIDE_SELF:
		dmg = _relic_damage_taken(dmg)
	# ⑤ 护甲：**只算吸收掉多少**，绝不真的扣（`_unit_damage_taken` 里是会扣的）
	if before_armor:
		# AI 合击预估先合并两击，再由调用方统一计算护甲和回合伤害上限。
		return {"dmg": dmg, "tag": ""}
	if dmg > 0 and p.armor > 0:
		dmg = maxi(0, dmg - p.armor)
	# ⑤b R780 赫尔墨斯 / R780b 量产型赫尔墨斯：「每回合最多受到 20 点伤害」——
	#    与 `_cap_turn_damage()` **同一位置**（护甲之后 = 最终落地值），
	#    而且**同一个读数口** `damage_cap_left()`（换回合 key 失配的判定也在里面）。
	var cap_left:= damage_cap_left(p)
	if dmg > 0 and cap_left >= 0:
		dmg = maxi(0, mini(dmg, cap_left))
	return {"dmg": dmg, "tag": ""}


func preview_attack_damage(src: Vector2i, dst: Vector2i, side:= SIDE_SELF, before_armor:= false) -> Dictionary:
	## 单位普攻打这一个目标 → 最终掉多少血（只读）。攻击力口径逐条照抄 `attack()`。
	var attacker:= state.unit_at(src)
	var defender:= state.unit_at(dst)
	if attacker == null or defender == null or defender.owner == side:
		return {"dmg": PREVIEW_NO_DMG, "tag": ""}
	var power:= attacker.effective_power() + _turn_dmg_bonus(side) \
			+ _ally_dmg_bonus(attacker.card, side)
	# R503 恐惧之影（9228）：与普攻那一段同判据（预览也要报减半后的数）
	if defender.card.id == FEAR_SHADOW_ID and _on_mark(attacker):
		power = maxi(1, power / 2)
	# R930 背击：预览必须报**背击之后**的数 —— 界面报 2、打出来是 4 就是实打实的缺陷。
	# 判据与 `attack()` 逐字同源（同一个 `backstab_ok` / `backstab_mult`）。
	if attacker.card.traits.has(BACKSTAB_TRAIT) and backstab_ok(src, dst, defender.owner):
		power *= backstab_mult(attacker.card)
	return preview_hit_damage(defender, power, true, false, before_armor)


func preview_attack_hp(src: Vector2i, side:= SIDE_SELF) -> Dictionary:
	## 单位直击对方 HP 会打掉多少。我方打敌方 = **纯粹扣 `power`**
	## （`attack_hp` 的我方分支没有任何减伤）。敌方打我方的减伤取决于「谁替它挡」
	## （森林守护 / 荒野形态 / 石肤），预览不猜 → 不报数字。
	if side != SIDE_SELF:
		return {"dmg": PREVIEW_NO_DMG, "tag": ""}
	var attacker:= state.unit_at(src)
	if attacker == null:
		return {"dmg": PREVIEW_NO_DMG, "tag": ""}
	var power:= attacker.effective_power() + _turn_dmg_bonus(side) \
			+ _ally_dmg_bonus(attacker.card, side)
	return {"dmg": maxi(0, power), "tag": ""}


func preview_spell_damage(card: CardData, dst: Vector2i, side:= SIDE_SELF) -> Dictionary:
	## 技能卡落在这一格 → 这个单位最终掉多少血（只读）。
	## 基础值走 `spell_now()`（唯一口，全部加成都在里面），再过一遍减伤链。
	## ⚠️ **只对「格子上有单位」给数字**：空格是「打 HP」还是「这卡本来就不打人」，
	##    每张卡都不一样，硬猜必然报错 —— 那时只画 AOE 覆盖，不画数字。
	if card == null or card.kind != "技能":
		return {"dmg": PREVIEW_NO_DMG, "tag": ""}
	if card.id in SPELL_NO_CELL_PREVIEW:
		return {"dmg": PREVIEW_NO_DMG, "tag": ""}
	var p:= state.unit_at(dst)
	if p == null:
		return {"dmg": PREVIEW_NO_DMG, "tag": ""}
	# ⚠️ `spell_now()` 对「卡面值就是实际值」的固定卡**返回空**（R262 定的口径：不啰嗦）。
	#    但目标格上的数字本来就是要给玩家看的 —— 没加成的火焰箭也该显示 15。
	#    所以空结果回退到 `SPELL_BASE_DMG`（这张卡的基础值），而不是当成「不报」。
	var base:= 0
	var now:= spell_now(card, side)
	if not now.is_empty():
		base = int(now.get("dmg", 0))
	elif SPELL_BASE_DMG.has(card.id):
		# R862：攻击 / 蓄势 / 猎杀的「卡面值」是**实例数据**，`spell_base_of()` 已按卡取值。
		base = spell_base_of(card)
	else:
		return {"dmg": PREVIEW_NO_DMG, "tag": ""}
	if base <= 0:
		return {"dmg": PREVIEW_NO_DMG, "tag": ""}
	return preview_hit_damage(p, base, false, true)


func _fx_pulse(cell: Vector2i, card: CardData, label := "") -> void:
	## **「这张卡发动了效果」的通用表现事件**（R288 唯一口）。
	##
	## 为什么需要它：引擎里大量被动 / 回合开始效果只 `_log()` 一句就结算完了，
	## 玩家看到的只有「对面数字变了」，根本不知道是谁干的。这里只报
	## **发动者所在格 + 卡 + 一句短标签**，界面负责把它演成
	## 「卡身脉冲 → 光带指向受影者 → 镜头依次把两边都带进画面」。
	## 不在这里判「有没有目标 / 目标是谁」—— 那是具体效果的事，
	## 界面拿不到目标时只演脉冲，不会画错线。
	if card == null:
		return
	if cell.x < 0 or cell.x >= FieldState.BOARD_ROWS \
			or cell.y < 0 or cell.y >= FieldState.BOARD_COLS:
		return
	action.emit("card_pulse", {"cell": cell, "card": card,
			"label": card.card_name if label == "" else label})


func _justice_backstab_mult(p: Placement, side_ok: bool) -> int:
	## R586 正义背刺（6064）：我方对**满血**敌方单位的伤害 ×2 —— 两个扣血落地口共用的唯一判定口。
	## ⚠️ 必须在扣血之前调用并缓存返回值：转发 / 连锁 / 多段伤害进来时 p.health 已经掉了，
	##    同一份伤害不会乘第二次（R581 的 dom_cell 是同款坑）。
	## ⚠️ 常驻被动，按 R577e 口径不进 relic_highlight()。
	if not side_ok or p == null or p.owner != SIDE_OPPONENT:
		return 1
	# 「满生命」= 当前场上最大生命 card.health（改造加的血已烘进去，R98 重组同款口径）
	if p.card == null or p.health < p.card.health:
		return 1
	if not self_relics.has(JUSTICE_BACKSTAB_RELIC_ID):
		return 1
	return JUSTICE_BACKSTAB_MULT


func _cap_spell_resist_final(p: Placement, dmg: int, kind: String) -> int:
	## R840（店长口径「限制 3 伤害应该是伤害最终不超过 3」）：
	## 「技能抗性」（熔岩巨人 1071）在 `_unit_damage_taken()` ③d 已经封过一次顶 ——
	## 那一次是**减伤链内**的中间值封顶，位置没错（各种减半要先算完）。
	## 但两个扣血落地口拿到 `_unit_damage_taken()` 的返回值之后还会
	## **× 正义背刺倍率（6064，满血敌人 ×2）** → 3 × 2 = 6，
	## 「最多 3 点」被倍率放大破顶（店长：应该是伤害**最终**不超过 3）。
	## 所以在倍率之后、`_cap_turn_damage()` 之前再封一次。
	## ⚠️ 幂等：没有倍率时数值本来就 <= 3，这里直接原样返回（日志不会重复打）。
	## ⚠️ 只封**技能**（`kind == "spell"`）：卡面写的是「技能伤害」，普攻 / 陷阱 /
	##   持续伤害 / 效果卡都不受影响（R972 前这里是 `is_attack == false`，把后者全罩进来了）。
	if p == null or p.card == null or kind != "spell" or dmg <= SPELL_RESIST_CAP:
		return dmg
	if not p.card.traits.has(SPELL_RESIST_TRAIT):
		return dmg
	_log("%s：技能抗性（最终）→ 伤害 %d 封顶到 %d" % [
			p.card.card_name, dmg, SPELL_RESIST_CAP])
	return SPELL_RESIST_CAP


func _hit_unit(p: Placement, amount: int, source:= "效果", allow_redirect:= true,
		is_attack:= false, seq:= -1, seg:= -1,
		src_cell:= Vector2i(-1, -1), spell:= -1) -> int:
	## R645：`seg` = **同一次效果里的第几段**（0 起）。龙息 4×5 这种「同一目标连打 5 下」
	## 原来 5 条 `fx_impact` 全挤在同一帧，界面的「同格 700ms 只演一次」把它吞成一条 ——
	## 玩家只看见一个数字。带上 seg，界面就能逐段错开落地，没有动画也数得清。
	## 与 `seq` 的分工：`seq` = 一次打**多个目标**（逐格错峰 90ms），
	## `seg` = 打**同一个目标**的第 N 段（逐段错峰 150ms）。两者可同时带。
	## R152：`is_attack` = 这一笔是不是**单位普通攻击**（只有 8466 行「战斗」那处传 true）。
	## 「百臂工场」两条减伤按来源分流：赫卡同克瑞斯只减攻击、量产型赫利俄斯只减技能。
	## 默认 false（技能/效果/陷阱/反伤…）—— 新增伤害路径时不用改这里。
	## R972：`spell` = 来源三态的**显式覆盖**（-1 自动 / 1 强制算技能 / 0 强制不算）。
	##   -1 时按 `_in_spell_scope()` 判 —— 即「这一笔是不是正在结算的技能卡打出来的」。
	##   只有「技能卡留下、之后才结算」的伤害需要写 1（当前唯一：火墙 9084 的火线）。
	## R363：`seq` = **一次效果打多个目标**时的受击序号（0 起）。只影响界面演出节奏
	## （逐格错开落地），引擎数值 / 日志 / 回放一字不动。默认 -1 = 不参与错峰。
	# R530：入口防空 —— 调用方拿到 null（`FieldState.place()` 被拒时返回 null）时
	# 不该炸成 SCRIPT ERROR。这里静默返回 0，与「这一下没落到任何人身上」同义。
	if p == null:
		return 0
	# R586 正义背刺：满血判据要在任何扣血 / 转发之前缓存。
	# allow_redirect=false 是「护盾生成器转发」那一笔，同一份伤害不能乘第二次；
	# current_side 排除敌方回合落到我方身上的反伤（同 R504 恐惧化身的口径）。
	var jb_mult:= _justice_backstab_mult(p, allow_redirect and current_side == SIDE_SELF)
	# 「侦察塔」（8032）光环易伤（R120）：攻击范围内的敌人，受到**任何来源**的伤害 +1/层。
	# ⚠️ 必须放在 `amount <= 0` **之前**：0 攻的侦察塔自己攻击时基础伤害是 0，
	#    而卡面口径是「自己打也算」—— 光环得先加进去，否则那一下会被直接吞掉。
	# 挂在这里 = 与能量屏障同一个「所有伤害路径的唯一口」，漏在这里的路径会被光环绕过。
	# ⚠️ 只在**最外层**调用加（`allow_redirect`）—— 护盾生成器转发时传的是同一笔伤害，
	#    在那儿再加一次会**双算**。
	if allow_redirect:
		amount = _apply_scout_aura(p, amount)
		amount = _apply_rapid_marks(p, amount)   # R316 极速：敌人易伤（任何来源）
	# 快速符文（6043，R313）：「**对下回合不能行动的敌人效果加倍**」的那一半。
	# `_spell_dmg()` 已经按普通目标加过一次（保证预览值 == 实际值），这里补差额：
	#   amount = B × (100+p)/100  ⇒  B ≈ amount×100/(100+p)  ⇒  再补 B×p/100。
	# ⚠️ 三个前提：① 在**技能卡**结算里（`_in_spell_scope()`，效果/陷阱不算）；
	#    ② 不是单位普攻（`is_attack`）；③ 目标是敌人 —— 我方单位被打不该吃这件道具；
	#    另加 `allow_redirect` 防「护盾生成器转发」时重复补。
	if allow_redirect and not is_attack and _in_spell_scope() \
			and p.owner == SIDE_OPPONENT and p.cannot_act_next_turn():
		amount += _swift_rune_extra(amount)


	# R356：启示者阶段 3「与它接通的友方单位代它承受一半伤害（去尾）」——
	# 位置放在**所有易伤加成之后、减伤之前**：代受的是「这一刻真正要落下来的伤害」。
	amount = _revelator_split(p, amount, source)
	if amount <= 0:
		return 0
	# 能量屏障（8033，R87）：**本场战斗中第一次受到的伤害完全免掉**（一次性护盾）。
	# 挂在 `_hit_unit` 开头 = 所有伤害路径（普通攻击 / 技能 / 效果 / 直击）的唯一口，
	# 漏在这里的路径会让护盾被「绕过」（那就是 bug）。**免掉后立刻清除** —— 只用一次。
	if p.first_hit_shield:
		p.first_hit_shield = false
		_log("%s 的能量屏障挡住了这次伤害（护盾消失）" % p.card.card_name)
		action.emit("barrier", {"cell": _cell_of(p), "card": p.card,
				"blocked": amount, "side": p.owner})
		return 0
	# 护盾生成器（8042，R92）：**接通的我方单位**受伤 → **改由它承受**，
	# 溢出部分**不再结算**（不回传给原单位）。挂在能量屏障**之后** ——
	# 目标自带的一次性护盾先消耗，才轮到外部的墙，符合「自己的防御先挡」的直觉。
	# ⚠️ 转过去那一下必须 `allow_redirect = false`，否则两个生成器互相转发会无限递归。
	if allow_redirect:
		var gen:= _shield_gen_for(p)
		if gen != null:
			_log("%s：伤害被接通的护盾生成器接下（原本 %d 点%s伤害）" % [
					p.card.card_name, amount, source])
			action.emit("shield_redirect", {"cell": _cell_of(p), "card": p.card,
					"to": _cell_of(gen), "to_card": gen.card, "amount": amount,
					"source": source, "side": p.owner})
			var gen_cell:= _cell_of(gen)
			# R961：转发的这一笔要带上原来的来源格 —— 生成器被打死时击杀算原攻击者的。
			_hit_unit(gen, amount, source, false, false, -1, -1, src_cell)
			# R403：生成器被打死 → **立刻就地销毁**，不要留给 `_destroy_dead()`。
			# 它站后排（x=5）时 `_destroy_dead` 会把 `-health` 当「后排溢出」漏给玩家 HP，
			# 站前排却不会 —— 同一张卡两种结果。走 `_destroy()` 与森林守护 / 铁栅栏完全
			# 同形（死亡、击杀记功照常，只是不吃那条溢出）。
			# R469：统一走 `_reap()`（生成器本身不带超负荷，行为不变，但不留另一条销毁路径）。
			if gen_cell != Vector2i(-1, -1):
				_reap(gen_cell)
			return 0
	var hp_before_theseus:= p.health   # R496 忒修斯奇械：先记扣血前的值判「跨越」
	# R972：来源三态在这里定一次，减伤链与「最终封顶」共用同一份判断 ——
	# 旧写法是「普攻 ? attack : spell」这种二选一，把陷阱 / 持续伤害 / 反伤 / 效果卡
	# 全算成了技能伤害。判定口复用 R313 的 `_in_spell_scope()`（快速符文也用它）。
	var dmg_kind:= "attack"
	if not is_attack:
		# R972：`spell == 1` 的那几笔 = 作用域已关、但伤害仍出自技能卡（火墙火线）。
		dmg_kind = "spell" if (spell == 1 or (spell == -1 and _in_spell_scope())) else "other"
	var dmg:= _unit_damage_taken(p, amount, dmg_kind)
	# R586：所有易伤 / 加算 / 减伤吃完后才乘（与 R580 猫鼠游戏同款乘算口径）。
	dmg *= jb_mult
	# R840：技能抗性「最终不超过 3」—— 必须在倍率之后（见 `_cap_spell_resist_final()`）。
	dmg = _cap_spell_resist_final(p, dmg, dmg_kind)
	dmg = _cap_turn_damage(p, dmg)   # R780 赫尔墨斯：本回合累计上限（倍率之后才封顶）
	p.health -= dmg
	# R961：击杀归因**只在「这一下把它打到 0 以下」时写入**。
	# 旧写法是各条攻击路径在 `_hit_unit()` **之前**预写 `x.last_hit_by = src`，于是
	# 「打了一记但没打死」也会把来源留在目标身上；之后任何一次**非伤害**破坏
	# （陷阱 / 熔炉 / 效果消除 / 献祭）走 `_destroy()` → `_credit_kill()` 时，就会把
	# 那次没打死的普攻当成击杀，量产型赫菲斯托斯 9138 因此会凭空多锻造一只俄倪厄。
	# `src_cell` 默认 (-1,-1) = 这笔伤害没有单位来源（技能 / 陷阱 / 场地 / 反伤）→ 清空，
	# 不归给任何人；只有真正的攻击路径（普攻 / 践踏 / 跃击 / 激光 / 金鸭蛋 / 恶魔鸭反击）
	# 才传自己的格子进来。
	if dmg > 0 and p.health <= 0:
		p.last_hit_by = src_cell
	if dmg > 0:
		_assemble_execute(p, _cell_of(p), "damaged")
	# R530：结算「造成伤害」记账 —— 打掉敌方**单位**的血。
	# ⚠️ 必须按**原有血量封顶**：`_unit_damage_taken` 不截断（40 血挨 99 点它照样返回 99），
	#    多出来的部分由 `_reap` 当「溢出」另行判定 —— 照 dmg 直接记会把这一下算成两份。
	if p.owner == SIDE_OPPONENT:
		RunState.note_damage(mini(dmg, hp_before_theseus))
	_theseus_on_blood(p, hp_before_theseus)
	# R504 恐惧化身（9230）：打到被标记的敌人身上 → 它本回合力量 -1（可叠加）。
	# 挂在这两个「扣血落地口」上（这里 + `_op_deal_damage`），与侦察塔光环同一条纪律。
	_fear_incarnate_tick(p, dmg)
	# R505 恐惧收割（9234）：同一条纪律 —— 「打中被标记的目标」也要两个口都数，
	# 只挂一处的话，法术流永远凑不满 3 次。
	_fear_harvest_tick(p, dmg)
	# R810 海妖鱼叉（6083）：与上两条同一处纪律 —— 「打到敌人身上」的记账挂在扣血落地口。
	# ⚠️ 必须在 `p.health -= dmg` **之后**：判「这一下有没有打死」要读扣完的血。
	_harpoon_tick(p, dmg)
	# R356：扣血之后立刻判阶段 —— 启示者掉到 200 / 100 就在**这一下**里转阶段，
	# 不等回合计。别的单位 boss_phase == 0，这里只是一个布尔判断。
	if p.boss_phase > 0:
		_revelator_check_phase(p)
	_log("%s 受到 %d 点%s伤害（剩余 %d）" % [p.card.card_name, dmg, source, p.health])
	# 恶魔鸭 9116（R63）：受击反应挂在这里 = 所有伤害路径（普通攻击 / 技能 / 效果）的唯一口。
	# 死了就不再触发（沉睡了也没意义），所以只在活着的分支调。
	if p.health > 0:
		_demon_duck_hurt(p, _cell_of(p), dmg)
		_enforcer_watch(p, _cell_of(p))   # R502 执法者：小弟挨打 → 本回合力量 +1
	# R490：陨石术减费按**落地段数**记账 —— 这里**不分敌我**，自己的单位挨技能打也算一段。
	if dmg > 0:
		_mark_spell_damage()
	if p.owner != SIDE_SELF:
		_mark_spell_enemy_hit()
	# R123：己方**单位**受伤不再触发「一袋米抗几楼」—— 它只认我方 HP 受伤
	#（_damage_player 的两条路径 + attack_hp 直击，与鸭梨 6019 同一口径）。
	# R288：**通用受击表现事件**（唯一口）。任何来源的伤害（技能 / 被动 / 陷阱 /
	# 反伤 / 护盾转发…）都会走到这里，而界面原来只认得 `attack` / `trample_hit`
	# 两条专属路径 —— 于是虚骨龙吐息、回合结束侵蚀这类「隐形伤害」只改数字、
	# 屏幕上一动不动。事件只报**受击点 + 数值 + 来源名**：发动者由各卡自己的
	# `_fx_pulse()` 补，引擎不必在这里知道「谁打的」。
	if dmg > 0:
		var fi:= {"cell": _cell_of(p), "amount": dmg,
				"source": source, "side": p.owner}
		if seq >= 0:
			fi["seq"] = seq     # R363：多目标效果 → 界面按序号逐格错开落地
		if seg >= 0:
			fi["seg"] = seg     # R645：多段效果 → 界面按段号逐段错开落地（龙息 5 段）
		if _hit_land.x >= 0:
			fi["land"] = _hit_land   # R467 枭熊跃击：数字等落地那一帧（R466 同一口径）
		# R670：技能卡身份一并带出（群体技能也走这条口）→ 界面按卡色选通用施法图。
		# 非技能来源（攻击 / 陷阱 / 反伤 / 场地）这里是 null，界面照旧只画通用受击。
		if _spell_card_ctx != null:
			fi["card"] = _spell_card_ctx
		action.emit("fx_impact", fi)
	return dmg


func _apply_frozen(p: Placement, source: String) -> void:
	## **施加冰封的唯一入口**（R68）—— 寒冰箭 9011 / 冰冻术士战吼
	## 都走这里，避免三处各写一遍而特效 / 表现漂移。
	## 机制本身不变：`Placement.frozen` → 下回合 `reset_units` 不重置（横置保持 = 不能行动）。
	## `source` 只进日志；界面特效由 `action.emit("frozen", …)` 驱动（战场表现唯一来源）。
	if p == null or p.health <= 0:
		return
	p.frozen = true
	_log("%s 被冰封（%s）：下回合不能行动" % [p.card.card_name, source])
	action.emit("frozen", {"cell": _cell_of(p), "name": p.card.card_name,
			"source": source})


func _apply_stun(p: Placement, source: String, turns:= STUN_TURNS) -> void:
	## **施加眩晕的唯一入口**（R341，惊奇盒子 9179 被攻击时）。
	## `stun_left > 0` → 下个自己回合开始 `reset_units` 不重置（横置保持 = 不能行动），
	## 同时把 `stun_left` 减 1，所以只挡一个回合，之后自动恢复。
	## 与冰封 / 沉睡共用同一条横置通道，`cannot_act_next_turn()` 也认它。
	## R841：`turns` 默认还是 `STUN_TURNS`（老调用一处都不改）；锤子 7018 传数据里的值。
	if p == null or p.health <= 0:
		return
	p.stun_left = maxi(p.stun_left, maxi(1, turns))
	_log("%s 被眩晕 %d 回合（%s）：这期间不能行动" % [p.card.card_name, maxi(1, turns), source])
	action.emit("stun", {"cell": _cell_of(p), "name": p.card.card_name,
			"source": source})


func damage_cell(cell: Vector2i, amount: int, source:= "效果") -> int:






	if amount <= 0:
		return 0
	var p:= state.unit_at(cell)
	if p != null:
		return _hit_unit(p, amount, source)
	var owner:= hp_row_owner(cell.x)
	if owner == "":
		return 0
	_damage_player(owner, amount, source)
	return amount


func damage_cells(cells: Array, amount: int, src := "效果") -> int:
	## R470（用户口径「HP 三个格子被 AOE 打中时，只结算受到伤害最高的格子的伤害」）：
	## **多格 AOE 的唯一口**。它替调用方做三件容易漏的事：
	##   ① 包一层 `_begin_hp_once()` / `_end_hp_once()` —— 同一方 HP 在这次结算里只吃一次；
	##   ② 循环结束后统一 `_destroy_dead()`（击杀 / 溢出都在窗口内收尾）；
	##   ③ 返回命中数（空格打 HP 也算一次命中，与旧 `damage_cell` 的返回口径一致）。
	## ⚠️ 别再写「for 循环里裸调 damage_cell」—— 漏了窗口就是三格各扣一次
	##（实测：三格各 20 点的 AOE 打 200 血，裸循环掉 60）。源码守卫盯着这条。
	if cells.is_empty() or amount <= 0:
		return 0
	_begin_hp_once()
	var hits := 0
	for c: Vector2i in cells:
		if damage_cell(c, amount, src) > 0:
			hits += 1
	if hits > 0:
		_destroy_dead()
	_end_hp_once()
	return hits


func _relic_damage_taken(dmg: int) -> int:
	## 鸭嘴（6006）：**每满 5 点伤害减 2 点**，最少受 1 点（R399 用户口径加强）。
	##   5 → 3、9 → 7、10 → 6、15 → 9、20 → 12；不足 5 点的部分不折算（4 点照掉 4）。
	## 我方**单位**受击（10685）与**玩家 HP**（11024）共用这一个口 —— 改这里两边一起变，
	## 所以别在某一侧另写一份（旧注释里「护心」就是这个道具的旧名）。
	if self_relics.has(DUCK_BILL_RELIC_ID):
		var steps := dmg / DUCK_BILL_STEP
		if steps > 0:
			return maxi(1, dmg - steps * DUCK_BILL_STEP_REDUCE)
	return dmg


func _hp_damage_taken(amount: int) -> int:
	## 玩家 HP 伤害的**统一入口**：风暴屏障 / 石肤（都把这次伤害压成 1）→
	## 效果牌减伤（_effect_damage_reduction）→ 道具减伤（_relic_damage_taken）。
	## 注意：荒野形态 6022 的「第一次受击 -4」不在这里判（它只认普通攻击直击 HP，
	## 挂在 attack_hp 里单独判），否则法术 / 效果伤害也会被算进去。
	## ⚠️ R144 顺序：荒野形态**先结算** —— `_wild_form_first_hit` 先把这次伤害减到
	## max(1, raw - 4)，**再交给这里**，所以石肤看到的是减完之后的数值
	## （12 → 荒野形态 8 → 石肤 1）。荒野形态不再「短路」掉后面整条减伤链。
	if amount <= 0:
		return 0
	if _aether_left > 0:
		_aether_left -= 1
		_log("风暴屏障：这次伤害变为 1（原本 %d，本回合还剩 %d 次）" % [amount, _aether_left])
		action.emit("aether_hit", {"left": _aether_left, "amount": amount})
		return 1

	# 石肤（R144）：只在**这笔伤害 >= 2** 时触发 —— 1 点伤害本来就只掉 1 点，
	# 再「压成 1」毫无意义，白扣一次次数（玩家会觉得被吞了一次）。
	if _stoneskin_left > 0 and amount >= 2:
		_stoneskin_left -= 1
		_log("石肤：这次伤害变为 1（原本 %d，还剩 %d 次）" % [amount, _stoneskin_left])
		action.emit("stoneskin_hit", {"left": _stoneskin_left, "amount": amount})
		return 1
	var dmg:= amount
	var red:= _effect_damage_reduction()
	if red > 0:
		dmg = maxi(1, amount - red)
	# R793 应急装甲（6074）：「每回合最多受到 20 点伤害」—— 排在减伤链**最后一格**，
	# 与赫尔墨斯 `_cap_turn_damage()` 同一位置口径（卡面说的是「受到」＝最终真正扣掉的血）。
	return _emergency_armor_cap(_relic_damage_taken(dmg))


func _emergency_armor_cap(dmg: int) -> int:
	## R793 应急装甲（6074，一般档）：「每回合最多受到 20 点伤害」—— **管玩家 HP**。
	## 位置 = `_hp_damage_taken()` 的最后一格（风暴屏障 / 石肤 / 效果减伤 / 道具减伤全算完），
	## 理由同赫尔墨斯：卡面写「受到」＝最终真正扣掉的血，封顶放在减伤之前会被后面的减伤再拉回来。
	## ⚠️ 玩家 HP 伤害有**两条**落地路：`_damage_player()`（技能 / 溢出 / 效果）与
	##    `attack_hp()` 里的直扣（敌人普攻直击，没有外包一层 `_damage_player`）。
	##    本函数挂在两者**共同的**上游 `_hp_damage_taken()` —— 挂 `_damage_player()` 会漏掉普攻那一条。
	## 回合口径 = `turn_number`（整轮）；换回合 key 失配，额度自动归零，不用扫状态重置。
	## 不锈钢盆（6041）在这条链**之后**吸收，它吃掉的份额仍计入额度：盆有总量上限，
	## 玩家视角是「装甲已经挡下来了」，与赫尔墨斯「护甲不占额度」不必强行统一。
	if dmg <= 0 or not RunState.has_relic(EMERGENCY_ARMOR_RELIC_ID):
		return dmg
	if _armor_turn_key != turn_number:
		_armor_turn_key = turn_number
		_armor_turn_taken = 0
	var left:= maxi(0, EMERGENCY_ARMOR_CAP - _armor_turn_taken)
	if left <= 0:
		_log("应急装甲：本回合已受满 %d 点伤害，这一下全免" % EMERGENCY_ARMOR_CAP)
		action.emit("armor_capped", {"blocked": dmg, "dealt": 0,
				"cap": EMERGENCY_ARMOR_CAP})
		return 0
	if dmg <= left:
		_armor_turn_taken += dmg
		return dmg
	var blocked:= dmg - left
	_log("应急装甲：本回合伤害上限 %d 点 —— 这一下 %d 封顶到 %d" % [
			EMERGENCY_ARMOR_CAP, dmg, left])
	action.emit("armor_capped", {"blocked": blocked, "dealt": left,
			"cap": EMERGENCY_ARMOR_CAP})
	_armor_turn_taken = EMERGENCY_ARMOR_CAP
	return left


func player_damage_cap_left() -> int:
	## R1015（店长口径）：「每回合最多受到 N 点伤害」这类**锁血**效果，界面必须有剩余量读数。
	## 玩家 HP 侧的实现是应急装甲 6074（`_emergency_armor_cap()`），这里只负责**读**。
	## 返回 -1 = 没这件道具（界面不画读数）；0 = 本回合额度已吃满（打不进血）。
	## 回合口径与结算口同一把 key（`turn_number`）：换回合后 key 失配 → 额度自动归零。
	## ⚠️ **只读**：绝不在这里写 `_armor_turn_key` / `_armor_turn_taken` ——
	##    结算口是按 key 自复位，这里抢先写 key 会把「本回合已受」洗成 0（额度白送）。
	if not RunState.has_relic(EMERGENCY_ARMOR_RELIC_ID):
		return -1
	var taken: int = _armor_turn_taken if _armor_turn_key == turn_number else 0
	return maxi(0, EMERGENCY_ARMOR_CAP - taken)


func _wild_form_first_hit(attacker: Placement, raw: int) -> int:
	## 荒野形态 6022（R60 重做）：每场战斗中**第一次**自己的 HP 被敌方普通攻击打中 →
	## 这次伤害 -WILD_FORM_REDUCE（最少 1），并对攻击者造成 WILD_FORM_RETALIATE 点伤害。
	## 纯减伤 + 反伤，不再有「打熊 / 打 HP 的敌人受 3 伤」那套。
	## 返回实际 HP 伤害（调用方拿去扣血）；反伤在内部结算完毕。
	## state.wild_form_used 保证每场只触发一次（战斗重置时随 state 一起清零）。
	## ⚠️ R144：减完 4 点**继续交给 `_hp_damage_taken`**（石肤 / 风暴屏障 / 效果减伤 /
	## 道具减伤照常生效）。旧写法直接 `return _relic_damage_taken(dmg)` 等于**短路**掉
	## 整条链 —— 持有荒野形态时第一次受击反而绕过石肤，与 R138 的「光环只挂一个扣血口」
	## 同源：减伤 / 触发类机制必须挂在同一条链上。
	if not self_relics.has(WILD_FORM_RELIC_ID) or state.wild_form_used:
		return _hp_damage_taken(raw)
	if attacker == null or attacker.owner != SIDE_OPPONENT or attacker.health <= 0:
		return _hp_damage_taken(raw)
	state.wild_form_used = true
	var dmg: int = maxi(1, raw - WILD_FORM_REDUCE)
	_log("荒野形态（每场第一次）：我方 HP 伤害 %d → %d" % [raw, dmg])
	action.emit("wild_form_guard", {"cell": _cell_of(attacker),
			"amount": WILD_FORM_RETALIATE, "reduced": raw - dmg,
			"name": attacker.card.card_name})
	var back:= _hit_unit(attacker, WILD_FORM_RETALIATE, "荒野形态反伤")
	_log("荒野形态：%s 受到 %d 点反伤（当前 %d）" % [
			attacker.card.card_name, back, attacker.effective_power()])
	if attacker.health <= 0:
		_destroy_dead()
	return _hp_damage_taken(dmg)


func _bear_on_field(side:= SIDE_SELF) -> bool:
	## 该方场上是否有存活的「熊」（trait 回春，8004）—— 供「熊在场」类效果查询。
	for p: Placement in state.board.values():
		if p != null and p.owner == side and p.health > 0 and p.card != null \
				and p.card.traits.has(BEAR_TRAIT):
			return true
	return false


func _spell_dmg(side: String, base: int, card: CardData = null,
		count_rune: bool = true) -> int:
	## 技能的最终伤害 = base + 各路加成。
	## R662：`count_rune=false` = 这一笔**不算技能伤害**，不吃快速符文的 +5% 与加倍。
	## 唯一用途是疾风 9091 这类**效果卡**触发的伤害 —— 它借用本函数拿魔法塔 / 荧光草等
	## 既有加成，但卡面口径是「效果」，不该被「技能伤害 +N%」放大。
	## card 传正在结算的技能卡：鸭之眼（6009）与魔法塔（9075）都按这张卡的**原始费用**加成
	## （刻意用 card.cost 而不是 cost_of()，各类临时减费不会把加成一起吃掉）。
	var out:= base
	# R210：商店附魔「伤害 +8」的**唯一消费点** —— 技能卡的 `power` 在卡面上**恒为 0**
	# （每张技能的具体伤害写死在下面的结算分支里），附魔把 +10 烤进 `power`，在这里并进
	# 每一段伤害。非技能卡（盟友 / 工事 / 场地 / 效果）的 `power` 是它自己的攻击力，
	# 绝不能并进技能伤害 —— 所以判据必须带 `kind == "技能"`，不能只看 `power > 0`。
	if card != null and card.kind == "技能":
		out += maxi(0, card.power)
	out += _magic_tower_bonus(side, card)   # 魔法塔：敌我通用（谁的场上塔就加谁的伤）
	out += _glowgrass_bonus(side)           # 荧光草（8010）：该方场上每株 +1
	if side != SIDE_SELF:
		return out
	if self_relics.has(DUCK_EYE_RELIC_ID) and card != null:
		out += maxi(0, card.cost)   # 加成的 X = 这张技能卡的原始费用
	if card != null and state.self_skill_plays <= 0\
	and _trait_copies(state.effects, MAGIC_CORE_TRAIT) > 0:
		out += MAGIC_CORE_DMG        # 魔力核心：每回合第一张技能伤害 +1
	out += turn_spell_bonus
	out += turn_dmg_bonus
	out += deer_bonus   # R341 鹿首标本：每回合 +1（本场累计）
	# R383 骑士剑（6053）：本场第一次击杀之后，己方技能伤害 +1（固定值，只加一次）。
	if _knight_sword_active():
		out += KNIGHT_SWORD_SPELL
	# lucky 7（6045，R314）：生效回合技能额外 +7。
	# ⚠️ 放在快速符文百分比**之前**：与鸭之眼 / 荧光草同属「固定加成」，一起被百分比放大。
	if _lucky7_active:
		out += LUCKY7_DMG
	# 快速符文（6043，R313）：本回合技能伤害 +5% × 已出牌数（加算、去尾）。
	# ⚠️ 放在**所有加法之后**再按百分比放大：固定加成（荧光草 +1 / 魔力核心 +1…）
	#    也一起吃百分比，与「先算总量再乘」的直觉一致。
	# ⚠️ 「对不能行动的敌人加倍」不在这里做 —— 那要逐目标判，在 `_hit_unit()` 补。
	# R661：先把「未加符文、未乘猫鼠」的基数存下来 —— 加倍差额必须按它算，
	# 否则易伤抬高 amount 后既反推不出基数、也会把易伤也算进加成里。
	# R662：`count_rune=false` 时**连基数缓存都不能写** —— 否则会把效果卡的裸值留进
	# `_swift_rune_base_cached`，下一次真技能结算若没重设就拿错基数算加倍差额。
	if count_rune:
		if self_relics.has(SWIFT_RUNE_RELIC_ID):
			_swift_rune_base_cached = out
		out += _swift_rune_bonus(out)
	# R580 猫鼠游戏：所有加算加成吃完后才乘 ——「和其他增加乘算」= (base + 各路加算) × 2。
	if spell_mult > 1 and _in_spell_scope():
		out = int(out * spell_mult)
	return out


func _in_spell_scope() -> bool:
	## 当前是否处在**技能卡结算**里（快速符文只认技能伤害）。见 `_spell_scope_depth`。
	return _spell_scope_depth > 0


func _swift_rune_pct() -> int:
	## 快速符文（6043）本回合的**百分比基数**（未加倍）：5 × 本回合已打出的牌数。
	## ⚠️ 口径 = **不含正在结算的这张**：`_note_card_played()` 在出牌收尾才 +1，
	##    与「终结 9086 的 X = 本回合已用张数」同一套计数，玩家看到的就是这个数。
	##    于是「先垫 3 张，再打一发大招」= +30%，与直觉一致。
	if not self_relics.has(SWIFT_RUNE_RELIC_ID):
		return 0
	return SWIFT_RUNE_PCT * maxi(0, state.self_card_plays)


func _swift_rune_bonus(amount: int) -> int:
	## 把「技能伤害 +N%」折成**整数增量**（去尾统一在这里做）。
	## ⚠️ `amount * pct / 100` 用整数除法 = 向零截断；amount 为正时等价于 floor（去尾）。
	var pct := _swift_rune_pct()
	if pct <= 0 or amount <= 0:
		return 0
	return (amount * pct) / 100


func _swift_rune_extra(amount: int) -> int:
	## 「加倍」的那**差额**：入参是**已经含过一次加成**的 amount。
	## 卡面口径 = 加成从 +p% 变 +2p%，总量 `floor(B × (100+2p)/100)`。
	## ⚠️ R661：旧写法先把基数反推成 `amount*100/(100+p)` 再乘 p，两次整数截断叠加 ——
	##    240 组（B=1..30 × 出牌 1..8）里有 132 组**少 1 点**（B=3、出 4 张时拿 3 而不是 4）。
	##    现在按 `floor(B·2p/100) − floor(B·p/100)` 补差额、一次截断都不多；
	##    B 优先取 `_spell_dmg()` 存下的基数（不受易伤影响），没有才反解。
	var pct := _swift_rune_pct()
	if pct <= 0 or amount <= 0:
		return 0
	# 首选 `_spell_dmg()` 存下的基数（不受易伤 / 猫鼠 / 符文影响）。
	# 没有时退回反解；连反解都不成立 → 用旧公式，保证「加倍」不会整段消失。
	var base := _swift_rune_base_cached
	if base <= 0:
		base = _swift_rune_base_of(amount, pct)
	if base <= 0:
		base = (amount * 100) / (100 + pct)
	return (base * pct * 2) / 100 - (base * pct) / 100


func _swift_rune_base_of(amount: int, pct: int) -> int:
	## 反推「还没吃快速符文」的基数 B：满足 `B + (B·pct)/100 == amount`。
	## `f(B)` 随 B 严格递增（每 +1 至少 +1），所以解唯一 → 二分即可。
	## 找不到（amount 不是这条加成链产出的值，例如被易伤抬高过）→ 返回 0，不补差额。
	var lo := 1
	var hi := amount
	while lo <= hi:
		var mid := (lo + hi) / 2
		var guess := mid + (mid * pct) / 100
		if guess == amount:
			return mid
		if guess < amount:
			lo = mid + 1
		else:
			hi = mid - 1
	return 0


func _turn_dmg_bonus(side: String) -> int:
	return turn_dmg_bonus if side == SIDE_SELF else 0


func _on_self_damaged() -> void :
	## R123：只在我方 **HP** 受伤时调用（_damage_player / attack_hp 两条路径）；
	## 己方场上单位受伤不再走这里（_hit_unit 已摘掉这个调用）。

	if not self_relics.has(6012) or _rice_used:
		return
	_rice_used = true
	turn_spell_bonus += 1
	var drawn:= _draw_many(1)
	_log("一袋米抗几楼：我方 HP 首次受伤 → 抽 %d 张卡，本回合技能伤害 +1" % drawn)
	action.emit("rice", {"drawn": drawn, "spell_bonus": turn_spell_bonus})


func _on_self_hp_damaged() -> void :

	# R307 荆棘指环（6037）：每回合**第一次**受到伤害 → 抽 2 张卡。
	if self_relics.has(THORN_RING_RELIC_ID) and _thorn_ring_turn != turn_number:
		_thorn_ring_turn = turn_number
		_log("荆棘指环：本回合第一次受伤 → 抽 2 张卡")
		_draw_many(2)

	if not self_relics.has(PEAR_RELIC_ID):
		return
	state.max_hp_self += 1
	_log("鸭梨：我方 HP 受伤 → 最大生命 +1（当前 %d/%d）" % [
		state.hp_self, state.max_hp_self])
	action.emit("pear", {"hp": state.hp_self, "max_hp": state.max_hp_self})


func _displace_immune(p: Placement) -> bool:
	## 「位置移动效果对它无效」的**唯一判据口**（R277 起，R371 纳入启示者）。
	##   * R277：赫菲斯托斯 9135 带「位移免疫」trait；
	##   * R371：启示者 9200 **全阶段**免疫 —— 用户口径「加强启示者：全阶段免疫位置移动效果」。
	## ⚠️ 只认这**一个**口：`_knockback`（击退 / 清退 / 和风守护 / 暗影锁链）与
	##    `_swap_two_units`（双向传送，含付费前预判）都必须调它，别再各处直接判 trait ——
	##    那样每加一个免疫来源就要改三遍，漏一处就是「某张卡能把 Boss 推走」。
	if p == null or p.card == null:
		return false
	if p.card.traits.has(DISPLACE_IMMUNE_TRAIT):
		return true
	if p.card.id == REVELATOR_ID:
		return true
	return false


func _knockback_step(p: Placement, dir_override: Vector2i) -> Vector2i:
	## **击退方向**的唯一口（R676）：给了 `dir_override` 就用它（按轴钳成单位向量），
	## 否则退回老口径「朝目标方后排」（敌方 -x / 我方 +x）。
	## 为什么需要它：鹅 9187 横向攻击横向相邻的敌人时，「朝对方后排」会把敌人往
	## **我方**方向拖，看起来像被吸过来 —— 用户口径「横向攻击也应该横向推动」。
	if dir_override != Vector2i.ZERO:
		return Vector2i(clampi(dir_override.x, -1, 1), clampi(dir_override.y, -1, 1))
	return Vector2i(-1 if p.owner == SIDE_OPPONENT else 1, 0)


func _knockback(side: String, target, steps: int, dir_override:= Vector2i.ZERO) -> String:
	var p:= _target_placement(side, target)
	if p == null:
		return "（没有目标）"
	# R277：位移免疫（赫菲斯托斯 9135）—— 判据放在这个**唯一口**，
	# 击退 9004 / 和风守护 9064 / 暗影锁链 9112 就全都自动生效。
	# R371：启示者（9200）同样走这里 → 全阶段免疫位置移动效果。
	if _displace_immune(p):
		_log("%s 免疫位移：没有被击退" % p.card.card_name)
		return "%s 免疫位移" % p.card.card_name
	var cell:= _cell_of(p)
	if cell == Vector2i(-1, -1):
		return "（目标已不在场上）"
	# R676：方向可覆盖 —— 横向攻击（src → 目标的 y 方向）就横向推，不再一律朝
	# 「对方后排」。不传方向 = 老口径，冲击炮 / 暗影锁链等调用点一行不用改。
	var step:= _knockback_step(p, dir_override)
	var moved:= 0
	# R1018：**已到边界 = 不可击退** —— 用户口径原话「已经到边界则视为不可击退」
	# 「可以推到敌方 HP，但是不能在这个状态下继续推」。
	# 所以「推到 HP 行 / 推到 0 列 / 推到末列」都是**允许**的落点，只有再往外推才停；
	# 停在边界格上不等于出界，出界一格都**不允许**发生。
	# `hit_edge` 只用来把「到墙了」和「被人挡住了」两种 stop 分开（文案与日志要说清
	# 是墙不是人），**不改**撞击伤害口径：撞在棋盘边缘与被单位挡住，对被推者同样是撞。
	var hit_edge:= false
	for i in steps:
		var nxt:= cell + step
		if nxt.x < 0 or nxt.x >= FieldState.BOARD_ROWS \
				or nxt.y < 0 or nxt.y >= FieldState.BOARD_COLS:
			hit_edge = true
			break
		# R676：落点也过 `unit_slot_allowed` —— 横向推碰不到行边界，但「把单位推进
		# 对方后排行」这种非法落点必须在唯一口里拦掉，不能指望每个调用方自己记。
		# R990 大蒜：封锁格是硬墙 —— 推到它跟前就停（与「被单位挡住」同一口径：
		# 击退 9004 少走满 2 格照旧补撞击伤害；绝不把单位推进 / 穿过封锁格）。
		if state.board.has(nxt) or state.is_cell_sealed(nxt) \
				or not unit_slot_allowed(nxt, p.owner):
			break
		cell = nxt
		moved += 1
	if moved == 0:
		if hit_edge:
			# R1018：这一步本来就是踩在边界上 —— 不是「被谁挡住」，是墙。
			# 单位**原地不动**（不写盘、不发 action），文案要让人一眼分清。
			_log("%s 已在边界，不能被击退" % p.card.card_name)
			return "%s 已在边界，无法击退" % p.card.card_name
		return "%s 被挡住，没有移动" % p.card.card_name
	var src:= _cell_of(p)
	var kb_path: Array[Vector2i] = []
	for i in moved + 1:
		kb_path.append(src + step * i)
	state.move_unit(src, cell)
	_log("%s 被击退 %d 格（%s → %s）" % [p.card.card_name, moved, src, cell])
	action.emit("move", {"src": src, "dst": cell, "card": p.card, 
		"side": p.owner, "path": kb_path})
	# R840b：被推着穿过燃烧的横行 → 照样灼烧。走 `_fire_wall_pass()` 同一口，
	# `dealt` 账本与 `cap` 上限和「自己走过去 / 入场」共用一份 —— 一回合被推几次也不会超上限。
	_fire_wall_pass(kb_path)
	return "%s 后退 %d 格" % [p.card.card_name, moved]


func _knockback_card(side: String, target, card: CardData) -> String:
	## R721「击退」9004 的卡专属结算：通用 `_knockback()` 只负责位移，不改其它卡口径。
	## 位移后量实际走了几格（曼哈顿距离）；少于 2 格 = 中途被挡，补 8 点撞击伤害。
	## 特例：位移免疫 / 无目标 / 已离场都不补 —— 它们不是「因阻挡没走满」。
	var p:= _target_placement(side, target)
	var src:= _cell_of(p) if p != null else Vector2i(-1, -1)
	var msg:= _knockback(side, target, KNOCKBACK_CARD_STEPS)
	if p == null or p.health <= 0 or src == Vector2i(-1, -1) or _displace_immune(p):
		return msg
	var dst:= _cell_of(p)
	if dst == Vector2i(-1, -1):
		return msg
	var traveled:= absi(dst.x - src.x) + absi(dst.y - src.y)
	if traveled >= KNOCKBACK_CARD_STEPS:
		return msg
	# 撞击伤害走单目标技能的统一落地口：易伤 / 减伤 / 快速符文 / 击杀与受击特效全在。
	# 走 `_spell_dmg()` 才能吃到附魔 / 魔法塔这类伤害加成，与其它伤害技能同口径。
	var hit_dmg:= _spell_dmg(side, KNOCKBACK_COLLISION_DMG, card)
	var hit_msg:= _op_deal_damage(side, hit_dmg, dst)
	return "%s；被阻挡，撞击伤害 %s" % [msg, hit_msg]


func _vortex_pull(cell: Vector2i) -> void :
	## **漩涡（9186，R557）放置时的「拉人」结算口**：「使用时，若此格没有单位，
	## 随机将一个与此格距离 1 的单位移动到本格」。挂在场地 play 分支、`set_field` 之后。
	##
	## 口径与边界（每条都别省）：
	##   * 「距离 1」= 上下左右 4 个相邻格（曼哈顿距离 1）；
	##   * 候选 = 相邻格里**有单位且不免疫位移**的（`_displace_immune` 判据，赫菲斯托斯
	##     9135 / 启示者 9200 不会被拉）；相邻无单位 / 全是免疫单位 → 不拉；
	##   * 随机数走引擎 `rng` → 回放同种子可复现；
	##   * 直接 `state.move_unit`（不消耗移动权、不触发沿途陷阱），与 `_knockback` 同口径；
	##   * 不判 `field_aim`：卡面写「场地生效·双」，敌我相邻单位都可能被拉进来。
	if cell == Vector2i(-1, -1):
		return
	var f: CardData = state.field_at(cell)
	if f == null or f.field_vortex_dmg <= 0:
		return
	if state.unit_at(cell) != null:
		return   # 落格已经有单位 → 不拉（需求写「若此格没有单位」才拉）
	var dirs: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(1, 0),
			Vector2i(0, -1), Vector2i(0, 1)]
	var spots: Array[Vector2i] = []
	for d: Vector2i in dirs:
		var nxt: Vector2i = cell + d
		if nxt.x < 0 or nxt.x >= FieldState.BOARD_ROWS:
			continue
		if nxt.y < 0 or nxt.y >= FieldState.BOARD_COLS:
			continue
		var q: Placement = state.unit_at(nxt)
		if q == null or q.health <= 0 or _displace_immune(q):
			continue
		# R938：**被拉进漩涡也是位移** —— 落点必须过 `unit_slot_allowed(q.owner)`。
		# 以前这里只看「这一格空不空」，于是摆在己方后排 (5,y) 的漩涡能把**敌方**单位
		# 拉上我方的 HP 行（`FieldState.place()` 那道闸只管「落地」，不管 `move_unit`）。
		if not unit_slot_allowed(cell, q.owner):
			continue
		spots.append(nxt)
	if spots.is_empty():
		return
	var src: Vector2i = spots[rng.randi_range(0, spots.size() - 1)]
	var pulled: Placement = state.unit_at(src)
	state.move_unit(src, cell)
	_log("%s 被 %s 拉进漩涡（%s → %s）" % [
		pulled.card.card_name, f.card_name, src, cell])
	var v_path: Array[Vector2i] = [src, cell]
	action.emit("move", {"src": src, "dst": cell, "card": pulled.card,
		"side": pulled.owner, "path": v_path})
	# R840b：被漩涡拉过燃烧的横行 → 照样灼烧（与击退 / 走过 / 入场共用一本账）。
	_fire_wall_pass(v_path)


func _goose_dir(attacker: Placement, src: Vector2i, tgt: Vector2i) -> Vector2i:
	## 鹅的「攻击方向」（R676）：`src -> tgt` 按轴钳成单位向量（正交邻格就是单位向量，
	## 射程更远时也仍只进 1 格）。
	## 目标坐标与自己重合（理论上不会发生）→ 退回老口径「朝对方后排」，绝不返回零向量：
	## 零向量会让前进落点 = 原地，白播一段「前进 1 格」的假动画。
	var d:= tgt - src
	if d == Vector2i.ZERO:
		return Vector2i(1 if attacker.owner == SIDE_OPPONENT else -1, 0)
	return Vector2i(clampi(d.x, -1, 1), clampi(d.y, -1, 1))


func _goose_lunge(attacker: Placement, tgt: Vector2i) -> void :
	## **鹅（9187，R381）的唯一结算口**：「攻击敌人后，将其沿攻击方向击退 1 格，自己前进 1 格
	## （被挡住则不动）」。挂在 `attack()` 尾部「攻击者还活着」那块里（`_tap` 之前）。
	##
	## 两件事各自独立判：
	##   ① 击退走**唯一口** `_knockback()` → 位移免疫 / 被己方单位挡住 / 边界全部自动生效；
	##      目标已被打死（不在 board 里了）就没有「击退」这回事；
	##   ② 前进 = 自己朝**本次攻击方向**挪 1 格（R676：横向攻击就横向进，不再写死
	##      朝对方后排），落点过 `unit_slot_allowed`（不许站进对方后排行 = HP 行）——
	##      射程 1 时正好落进目标腾出来的格子；目标没退开（被挡 / 免疫位移）就跟不上去。
	## ⚠️ 前进**不走 `move()`**：那不是一次「移动行动」，不该消耗移动权、也不该触发
	##    沿途陷阱 —— 与 `_knockback` 同口径（`state.move_unit` + 补一条 move 动画）。
	if attacker == null or attacker.card == null:
		return
	if not attacker.card.traits.has(GOOSE_TRAIT):
		return
	var src: Vector2i = _cell_of(attacker)
	if src == Vector2i(-1, -1):
		return
	# R676：方向 = **攻击方向**（自己 → 目标）。横向攻击就横向推、横向跟进；
	# 老实现写死「朝对方后排」的 x 方向，横向攻击时敌人被往我方拖、自己却往前顶。
	var dir_v:= _goose_dir(attacker, src, tgt)
	if state.board.has(tgt):
		var d: Placement = state.board[tgt]
		if d.health > 0 and d.owner != attacker.owner:
			_knockback(attacker.owner, tgt, 1, dir_v)
	var nxt: Vector2i = src + dir_v
	# R676：进这一行是**硬禁区**（直击 HP 的落点行）。目标站在对方后排被打死时
	# 原本会顺势「前进」上去，用户实测「能用效果移动到敌方 HP 格子上」就是这个。
	if not unit_slot_allowed(nxt, attacker.owner):
		return
	if state.board.has(nxt):
		return
	state.move_unit(src, nxt)
	_log("%s 前进 1 格（%s → %s）" % [attacker.card.card_name, src, nxt])
	var g_path: Array[Vector2i] = [src, nxt]
	action.emit("move", {"src": src, "dst": nxt, "card": attacker.card,
		"side": attacker.owner, "path": g_path})
	# R840b：自己跟进的那一格同样算「踏进火里」（目标被推那一下在 `_knockback()` 里已结算）。
	_fire_wall_pass(g_path)


func _backstab_after(attacker: Placement, dst: Vector2i, bs_on: bool) -> void:
	## R930：四张背击卡**命中之后**的附加结算，统一一个口。
	## 为什么不在 `attack()` 里直接写四段 if：那里已经有反伤 / 践踏 / 刺墙 / 鹅，
	## 再叠四段没人读得动；而且四张卡共用「背击成立 + 攻击者还活着」这两个前置。
	## ⚠️ 调用点在 `if state.board.has(src)` 块内（攻击者已确认存活），
	##    目标则可能已经被这一击打死了 —— 下面按「减益」与「穿越」分两类处理。
	if not bs_on or attacker == null or attacker.card == null:
		return
	var defender: Placement = state.unit_at(dst)
	# ① 挂在**目标**身上的减益 / 中毒：目标死了就没有「本回合」可言，
	#    往已离场的 Placement 上写状态也是错的（`_apply_poison` 会白记一笔）。
	if defender != null and defender.health > 0:
		match attacker.card.id:
			BASE_MERC_ID:
				defender.atk_debuff_turn = BASE_MERC_ATK_DOWN
				_log("卑劣佣兵：背击得手 → %s 本回合力量 -%d（现 %d）" % [
						defender.card.card_name, defender.atk_debuff_turn,
						defender.effective_power()])
				action.emit("backstab", {"cell": dst, "card": defender.card,
						"kind": "power_down", "src": _cell_of(attacker)})
			CHAIN_EXEC_ID:
				defender.speed_debuff_turn += 1
				_log("锁链行刑者：背击得手 → %s 本回合移动速度 -%d（现 %d）" % [
						defender.card.card_name, defender.speed_debuff_turn,
						defender.effective_speed()])
				action.emit("backstab", {"cell": dst, "card": defender.card,
						"kind": "speed_down", "src": _cell_of(attacker)})
			VIPER_ID:
				_apply_poison(defender, VIPER_POISON_DMG, VIPER_POISON_TURNS)
				action.emit("backstab", {"cell": dst, "card": defender.card,
						"kind": "poison", "src": _cell_of(attacker)})
	# ② 蝰蛇的穿越：**不要求目标存活** —— 死了那一格正好空出来，照样穿得过去
	#    （卡面写「之后如果可以，从敌人后方移动到前方」，能不能就看落点空不空）。
	if attacker.card.id == VIPER_ID and defender != null:
		_viper_slip(attacker, dst, defender.owner)
	# ③ 夜刃：背击 → 本回合再行动一次（每回合只发一次，`reset_units` 开闸）。
	if attacker.card.id == NIGHTBLADE_ID and not attacker.backstab_extra_used:
		attacker.backstab_extra_used = true
		state.grant_actions(attacker, attacker.acts_total + 1)
		_log("夜刃：背击得手 → 本回合再行动一次")
		action.emit("backstab", {"cell": _cell_of(attacker), "card": attacker.card,
				"kind": "extra_action", "src": _cell_of(attacker)})


func _peregrine_return(p: Placement, bs_on: bool) -> void:
	## R957 游隼 9297：**背击得手 → 这张卡返回手卡**（卡面「之后这张卡返回手卡」）。
	## 森林精魄唯一的循环型背击单位：2 费 8/1 只能站一回合，打中背就收回手里，
	## 想再出手就得重新付 2 费 —— 强度靠「8 力 ×2」而不是「赖在场上」。
	## 三条时机 / 口径约束：
	##   * 调用点在 `_tap` **之后**：先横置、播完攻击收尾再离场。
	##     若在 `_tap` 前收走，`_cell_of()` 已是 (-1,-1)，横置事件会播在空格子上。
	##   * 走 `_card_leaving_field()` + `_own_card()`：场上加固（加血 / 加特性 / 改造）
	##     一律还原，回手的是**原本那张卡** —— 与「重启 8054」同一条离场还原口。
	##   * 手牌上限挡下 → 进弃牌区（与 `draw()` / 回响 9102 同口径，不静默吞卡）。
	## ⚠️ 只在**普攻**里生效：`attack_hp()` 直击玩家 HP 不经过 `_backstab_after`，
	##    背击本来就是「打单位」的判定（`backstab_ok()` 要一个 defender）。
	if not bs_on or p == null or p.card == null or p.card.id != PEREGRINE_ID:
		return
	var cell:= _cell_of(p)
	if cell == Vector2i(-1, -1):
		return
	var back:= _own_card(_card_leaving_field(p))
	if back == null:
		return
	# 与「重启」同形：切断与卡库的共享引用，回手这张日后被减费 / 附魔都不会污染原型。
	back.traits = (back.traits as Array).duplicate()
	state.board.erase(cell)
	if state.hand_full():
		state.discard.append(back)
		_log("游隼：背击得手 → 返回手卡被手牌上限挡下，进弃牌区")
		action.emit("peregrine_return", {"cell": cell, "card": p.card, "to": "discard"})
		return
	state.hand.append(back)
	_log("游隼：背击得手 → 返回手卡")
	action.emit("peregrine_return", {"cell": cell, "card": p.card, "to": "hand"})


func _viper_slip(attacker: Placement, dst: Vector2i, defender_side: String) -> void:
	## R930 蝰蛇 9294：「从敌人后方移动到前方」。
	## 「前方」= 目标**朝向**那一侧（敌方朝 +x → `dst.x + 1`；打我方时对称成 -1）。
	## 判据与鹅的前进完全同口径：落点在盘内、不是对方 HP 行、且**空着**才动。
	## ⚠️ 不走 `move()`：这不是一次「移动行动」，不该消耗移动权、也不该触发沿途陷阱。
	var src: Vector2i = _cell_of(attacker)
	if src == Vector2i(-1, -1):
		return
	var facing := 1 if defender_side == SIDE_OPPONENT else -1
	var nxt := Vector2i(dst.x + facing, dst.y)
	if not unit_slot_allowed(nxt, attacker.owner):
		return
	if state.board.has(nxt) or state.is_cell_sealed(nxt):   # R990 大蒜：封锁格穿不进去
		return
	state.move_unit(src, nxt)
	_log("蝰蛇：从 %s 穿到目标前方 %s" % [src, nxt])
	var v_path: Array[Vector2i] = [src, nxt]
	action.emit("move", {"src": src, "dst": nxt, "card": attacker.card,
			"side": attacker.owner, "path": v_path})
	# 与鹅的跟进同一口：穿过去的那一格同样算「踏进火里」。
	_fire_wall_pass(v_path)


func _connected_components() -> Array:
	var cells: Array[Vector2i] = []
	for c: Vector2i in state.board:
		cells.append(c)
	var seen:= {}
	var comps: Array = []
	for start: Vector2i in cells:
		if seen.has(start):
			continue
		var comp: Array[Vector2i] = [start]
		seen[start] = true
		var queue: Array = [start]
		while not queue.is_empty():
			var cur: Vector2i = queue.pop_front()
			for d in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
				var nxt: Vector2i = cur + d
				if not seen.has(nxt) and state.board.has(nxt):
					seen[nxt] = true
					comp.append(nxt)
					queue.append(nxt)
		comps.append(comp)
	return comps


func _chain_lightning(amount: int, target) -> String:
	## R730：**只打目标所在的那一串**（用户口径「对一个目标和所有与他接通的目标造成伤害」）。
	## 旧版没有目标、全盘扫 `_connected_components()` → 场上每一串都挨一发。
	##   ① target 必须是格子且站着单位，否则「（没有目标）」—— 界面侧已拦在拖拽 / 点击之前，
	##      这层是给联机 / 回放 / 自动出牌兜底（不能打空一发还照扣费）。
	##   ② 传导走 `_component_of_cell()`：四方向相邻、**隔敌也算连通**、**不分敌我** ——
	##      与「接通」trait 的差别只在「只算我方」那一条，这里刻意不沿用（R91 起双方一起吃）。
	##   ③ 目标自己一定在分量里 → **孤立单位现在也会吃这一发**（旧版 `comp.size() < 2` 会跳过）。
	if not (target is Vector2i):
		return "（需要一个目标）"
	var aim: Vector2i = target
	if state.unit_at(aim) == null:
		return "（没有目标）"
	var hits:= 0
	_begin_hp_once()
	for cell: Vector2i in _component_of_cell(aim):
		var p:= state.unit_at(cell)
		if p == null:
			continue
		_hit_unit(p, amount, "闪电")
		hits += 1
	_destroy_dead()
	_end_hp_once()
	return "闪电击中 %d 个相连单位" % hits


func _blast(amount: int, target, radius: int) -> String:



	if not (target is Vector2i):
		return "（需要一个目标格子）"
	var center: Vector2i = target
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board.keys():
		if manhattan(cell, center) <= radius and state.unit_at(cell) != null:
			cells.append(cell)
	# R470：HP 行每方**只取一格**（半径内离中心最近的那个空格）。三个 HP 格是同一个
	# 血量池的入口，打哪一格都是同一笔伤害；`damage_cells()` 里还有一层
	# 「同一方 HP 只结算一次」兜底，所以这里取几格都不会重复扣。
	for row: int in [back_row(SIDE_OPPONENT), back_row(SIDE_SELF)]:
		var best_c:= Vector2i(-1, -1)
		var best_d:= 999
		for col in FieldState.BOARD_COLS:
			var c:= Vector2i(row, col)
			if state.board.has(c):
				continue
			var dc:= manhattan(c, center)
			if dc <= radius and dc < best_d:
				best_d = dc
				best_c = c
		if best_c != Vector2i(-1, -1):
			cells.append(best_c)
	var hits := damage_cells(cells, amount, "火球")
	return "火球命中 %d 个目标" % hits




func _run_battlecries(side: String) -> void :



	for cell: Vector2i in state.board.keys().duplicate():
		var p:= state.unit_at(cell)
		if p == null or p.owner != side or p.battlecry_done:
			continue
		p.battlecry_done = true
		_battlecry(cell, p)


func _battlecry(cell: Vector2i, p: Placement) -> void :
	## R778：灰烬龙（1013）的「登场后首个回合对全场 4 伤」已删除，当前没有任何单位带战吼。
	## 分派骨架留着：`_run_battlecries()` 每场仍会走一遍，`battlecry_done` 保证每只只判一次，
	## 以后要加战吼直接在这个 match 里挂分支。
	match p.card.id:
		_:
			pass


func _deathrattle(cell: Vector2i, p: Placement) -> void :
	_assemble_execute(p, cell, "death")
	# R572：卡自带的「死亡时，组合一张卡」（宝石兽 9246）。
	# 死亡的单位已经不在 board 上，所以不能靠 `_combo_tick` 遍历 —— 直接认 `combo_trigger` 字段。
	if p.card != null and p.owner == SIDE_SELF and str(p.card.combo_trigger) == "death":
		_open_combo("%s（死亡时）" % p.card.card_name, _combo_scope_of(p.card))
	# R227 生命循环：被本卡点过的单位被破坏 → 加一张随机盟友卡到手卡。
	# ⚠️ 只认 Placement 标记（不认「死亡」字段 —— 那是通用标记，别的卡也带）。
	if p.life_cycle:
		_life_cycle_death(p, cell)
	# R291 辅助刃：被本卡点过的单位被破坏 → 把一张辅助刃加回手卡。
	# 同样只认 Placement 标记（不认「死亡」字段）。
	if p.blade_gift:
		_blade_gift_death(p, cell)
	# R331 隐藏能源：被本卡挂过「死亡」的单位被破坏 → 距离 1 内随机一个敌人 8 伤。
	if p.hidden_energy:
		_hidden_energy_death(p, cell)
	# R663 森林守护（9037）：被它守护的单位被破坏 → 抽一张卡。
	_forest_guard_last_word(p, cell)
	match p.card.id:
		PRESSURE_MINE_ID:
			# 压感地雷（9219，R493）：负血死亡 → 把「低于 0 的那部分」炸向敌方全体
			_pressure_mine_blast(cell, p)
		GOLDEN_EGG_ID:
			_golden_egg_death(cell, p)

		WYVERN_ID:
			_summon_token(WYVERN_TOKEN_ID, cell, p.owner, 1)
		GHOUL_ID:
			var foe:= SIDE_SELF if p.owner == SIDE_OPPONENT else SIDE_OPPONENT
			_damage_player(foe, GHOUL_DMG, "%s 死亡" % p.card.card_name)
			_log("%s 死亡：对%s HP 造成 %d 点伤害" % [
				p.card.card_name, "我方" if foe == SIDE_SELF else "敌方", GHOUL_DMG])
			action.emit("deathrattle", {"cell": cell, "card": p.card, 
				"kind": "ghoul", "amount": GHOUL_DMG})
		LICH_ID:
			_summon_token(SKELETON_TOKEN_ID, cell, p.owner, 2)
		GHOST_ID:
			if p.owner == SIDE_SELF:
				var gh_c := _fetch_skill_from_deck(0)
				_log("幽灵死亡：%s" % (("卡组随机技能卡「%s」加入手卡" % gh_c.card_name) if gh_c != null else "卡组里没有技能卡"))
				action.emit("ghost_fetch", {"card": gh_c})
			else:
				_assemble_opponent_draw(1)
		SKELETON_SUMMON_ID:

			_summon_token(SKELETON_TOKEN_ID, cell, p.owner, 1)
			action.emit("deathrattle", {"cell": cell, "card": p.card, "kind": "summon"})
		MECH_ID:
			_death_wipe(cell, MECH_DMG, p.card)
		_:
			pass


func _summon_token(card_id: int, near: Vector2i, side: String, count: int) -> void :
	## R363：死亡 / 效果召唤的**唯一口**。
	## ⚠️ 落点规则没变：先原地（`near`），原地被占才退到四邻 —— 但**绝不覆盖**已有单位
	##    （`_can_hold` 挡住），退位时写一行日志，方便查「怎么出现在这格」。
	## `place` 事件带 `summon: true`：界面据此演成「召唤」（名字 + 落点光环），
	## 而不是「一张卡凭空出现」—— 幼龙死后原地变龙裔那条曾被玩家读成
	## 「旁边那只幼龙也被换了」，就是因为召唤没有任何身份提示。
	var repo:= CardRepo.load_json()
	var spawn: CardData = repo.get_card(card_id)
	if spawn == null:
		_log("召唤失败：卡牌库里没有 id=%d" % card_id)
		return
	for i in count:
		var spot:= _token_spot(near, side)
		if spot == Vector2i(-1, -1):
			_log("召唤失败：%s 周围没有空位（原地 %s）" % [spawn.card_name, str(near)])
			break
		if spot != near:
			_log("召唤：原地 %s 已被占，%s 落在 %s" % [str(near), spawn.card_name, str(spot)])
		if state.board.has(spot):
			_log("召唤被拦下：%s 已经有单位" % str(spot))
			break
		var summoned:= state.place(spawn, spot, side)
		_log("死亡：召唤了 %s（%s）" % [spawn.card_name, spot])
		action.emit("place", {"cell": spot, "card": spawn, "side": side,
				"summon": true, "from": near})
		_on_ally_entered(summoned, side)


func _token_spot(near: Vector2i, side: String) -> Vector2i:


	if _can_hold(near, side):
		return near
	for d: Vector2i in [Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0)]:
		var c:= near + d
		if _can_hold(c, side):
			return c
	return Vector2i(-1, -1)


func _can_hold(cell: Vector2i, side: String) -> bool:
	if cell.x < 0 or cell.x >= FieldState.BOARD_ROWS\
	or cell.y < 0 or cell.y >= FieldState.BOARD_COLS:
		return false
	if state.board.has(cell):
		return false
	# R990 大蒜：封锁格「不可使用」—— 召唤 / 落点判据的唯一口，以前漏了这一条，
	# 选中之后 `FieldState.place()` 返回 null → 召唤物静默丢失（百眼动员还会空引用）。
	if state.is_cell_sealed(cell):
		return false
	# R285：行归属走唯一口（越界 + 对方后排都不行）
	return unit_slot_allowed(cell, side)


func _add_paralysis(p: Placement) -> void:
	## 诅咒「麻痹」（9185）进**玩家弃牌库**的唯一口（R373）。
	## 触发源：启示者阶段 2「电磁屏障」每次受到技能伤害（见 `_unit_damage_taken` 的 ③b）。
	## * 目标是**弃牌库**（`state.discard`），不是牌库 —— 用户口径原话「向对方弃牌库中添加」；
	##   它会随下一次「牌库抽空 → 洗回」进牌库，不会立刻改变本回合的抽牌顺序。
	## * 副本必须 `from_dict`：卡库实例是共享的，直接塞库实例会让场上改动泄漏到图鉴。
	## * 不排队播卡面（`curse_added` 那套会卡住出牌节奏）—— 一次技能可能连塞 3~5 张，
	##   界面只播报 + 弃牌区闪一下（`paralysis_added`）。
	var base: CardData = CardRepo.load_json().get_card(PARALYSIS_CARD_ID)
	if base == null:
		_log("麻痹：找不到诅咒卡定义（%d）" % PARALYSIS_CARD_ID)
		return
	var card := CardData.from_dict(base.to_dict())
	state.discard.append(card)
	_log("麻痹：%s 受到技能伤害 → 一张「麻痹」进入你的弃牌库（弃牌区 %d 张）"
			% [p.card.card_name, state.discard.size()])
	action.emit("paralysis_added", {"card": card, "discard": state.discard.size(),
			"cell": _cell_of(p), "from": p.card})


func _curse_doll_tick() -> void :
	## R807 诅咒娃娃（9276）：「回合结束时，你受到 3 点伤害」。
	## 判据只有一个 —— **它此刻在手牌里**（带「保存」所以通常一直在）。同名多张各算一次。
	## 走 `_damage_player()` 唯一口：lucky7 免疫 / 鸭嘴减伤 / 不锈钢盆 / 死亡判定
	## 全部照旧生效，所以在它上面再叠一层减伤只会让道具白拿。
	## ⚠️ 必须排在 `discard_hand()` 之前：手牌先被弃掉这张就永远不在手上，效果白挂。
	if over:
		return
	var count := 0
	for c: CardData in state.hand:
		if c != null and c.id == CURSE_DOLL_ID:
			count += 1
	if count == 0:
		return
	var dmg := CURSE_DOLL_DMG * count
	_damage_player(SIDE_SELF, dmg, "诅咒娃娃")
	_log("诅咒娃娃：回合结束，你受到 %d 点伤害（剩余 %d）" % [dmg, state.hp_self])
	action.emit("curse_doll", {"count": count, "dmg": dmg, "hp": state.hp_self})


func _curse_doll_return() -> void :
	## R807 诅咒娃娃（9276）：「回合开始时，若这张卡在弃牌区，从弃牌区加入你的手牌」。
	## 这一条才是它甩不掉的原因 —— 玩家把它丢进弃牌区只能躲开**那一次**扣血，
	## 下个我方回合开始它自己就爬回来了。
	## 进手走 `_grant_to_hand()` 唯一口：手牌满时它会**被放回弃牌区**（不消失），
	## 下个回合继续尝试 —— 别在这里自己 append 到 hand，那会突破 HAND_LIMIT。
	## ⚠️ 就地 `remove_at` 摘牌，不整体重建 discard 数组：别的模块可能持有它的引用。
	var back := 0
	var i := state.discard.size() - 1
	while i >= 0:
		var c: CardData = _own_card(state.discard[i])   # R990：进手前先独立化（R737 唯一口）
		if c != null and c.id == CURSE_DOLL_ID:
			state.discard.remove_at(i)
			if _grant_to_hand(c, "诅咒娃娃"):
				back += 1
		i -= 1
	if back > 0:
		_log("诅咒娃娃：回合开始，从弃牌区回到手牌（%d 张）" % back)


func _paralysis_tick() -> void :
	## 诅咒「麻痹」（9185）的「留手惩罚」：**我方回合结束时**，还留在手卡里的这张卡
	## → 本场消失（进消耗区 `void_cards`，与罐子 / 次元同一口径：不会洗回牌库再抽到）。
	## 与罐子（`_jar_tick`）的区别：罐子留手要**付代价**（召唤敌人），麻痹留手只是
	## 「白占一个手牌位」—— 它的代价在**抽牌那一刻**就已经付掉了（那张牌本来该是别的）。
	## ⚠️ 必须排在 `discard_hand()` **之前**（和罐子同一个位置）。
	var count:= 0
	var rest: Array[CardData] = []
	for c: CardData in state.hand:
		if c != null and c.id == PARALYSIS_CARD_ID:
			count += 1
			state.void_count += 1
			state.void_cards.append(c)
		else:
			rest.append(c)
	if count == 0:
		return
	state.hand = rest
	_log("麻痹：回合结束仍在手卡 %d 张 → 消失" % count)
	action.emit("paralysis_gone", {"count": count})


func _jar_tick() -> void :
	## 罐子（9157，诅咒 · 1 费）的「留手惩罚」：**我方回合结束时**，还留在手卡里的这张卡
	## → 本场消失（进消耗区，与「次元」/「离场消失」同一口径）+ **直接召唤一个敌人**。
	## R340（用户口径「改为回合结束如果这张卡在手直接召唤敌人而不是罐子」）：
	## 原来「召唤一个友方 0/1 工事罐子、它死了再召敌人」的两步并成一步 ——
	## 留手的代价当场兑现，不再有「先送一个 1 血工事垫背」的缓冲。
	## 一次把手里所有罐子都结算（同名多张各算一次）；随机源走引擎 rng → 回放可复现。
	## 注：**打出**这张卡不会有这个效果（`use_curse` 付 1 费进弃牌区）—— 那是唯一的规避手段。
	var count:= 0
	var rest: Array[CardData] = []
	for c: CardData in state.hand:
		if c != null and c.id == JAR_CURSE_ID:
			count += 1
			state.void_count += 1
			state.void_cards.append(c)
		else:
			rest.append(c)
	if count == 0:
		return
	state.hand = rest
	_log("罐子：回合结束仍在手卡 %d 张 → 消失，召唤 %d 个敌人" % [count, count])
	action.emit("jar", {"count": count})
	for _i in count:
		_summon_jar_enemy("罐子")


func _egg_hatch_tick() -> void :
	## 鸭蛋（9022，R340；R692 改为**我方回合开始时**；鸭窝 9069 产出的手牌）：仍存活的鸭蛋
	## → **原地**变成「宠物鸭」（9177，盟友 3/15/程 1 /速 1），替我方 HP 承受伤害。
	## ⚠️ 用 `state.place()` **覆盖同一格**，不走进 `_destroy`：这是「孵化」不是「死亡」，
	##    不该触发死亡 / 击杀记功 / 后排溢出伤害；鸭蛋本身也没有死亡，语义上更接近「变幻」。
	## ⚠️ 副本必须 `from_dict` + `traits.duplicate()`：卡库实例共享，场上被改造会跨局泄漏。
	var cells: Array[Vector2i] = []
	for cell: Vector2i in state.board.keys():
		var p: Placement = state.unit_at(cell)
		if p != null and p.owner == SIDE_SELF and p.card.id == EGG_CARD_ID:
			cells.append(cell)
	if cells.is_empty():
		return
	var base: CardData = CardRepo.load_json().get_card(PET_DUCK_ID)
	if base == null:
		_log("鸭蛋孵化：卡牌库里没有「宠物鸭」（%d）" % PET_DUCK_ID)
		return
	for cell: Vector2i in cells:
		if not state.board.has(cell):
			continue
		var copy: CardData = CardData.from_dict(base.to_dict())
		copy.traits = (copy.traits as Array).duplicate()
		var born:= state.place(copy, cell, SIDE_SELF)
		_log("鸭蛋孵化：%s 的鸭蛋 → 「宠物鸭」（%d 攻 / %d 血，代替我方 HP 承受伤害）" % [
				str(cell), born.effective_power(), born.health])
		action.emit("place", {"cell": cell, "card": copy, "side": SIDE_SELF, "hatch": true})


func _jar_spot(side: String) -> Vector2i:
	## 「随机位置，优先后排」：先看**自家后排**（SELF = 第 5 行 / 敌方 = 第 0 行）有没有空格，
	## 满了再退回自家半场随机（与 `_random_free_half_cell` 同口径）。
	var row:= back_row(side)
	var free: Array[Vector2i] = []
	for col in FieldState.BOARD_COLS:
		var c:= Vector2i(row, col)
		if not state.board.has(c) and not state.is_cell_sealed(c):   # R990 大蒜
			free.append(c)
	if not free.is_empty():
		return free[rng.randi_range(0, free.size() - 1)]
	return _random_free_half_cell(side)


func _summon_jar_enemy(reason: String) -> void :
	## 罐子（9157 留手，R340 起）的唯一召唤口：
	## 召唤一个**本层非 Boss** 的随机敌人 —— 优先敌方后排（第 0 行），满了再退敌方半场随机；
	## 敌方半场全满则召唤失败（不炸场、不卡死）。
	## ⚠️ `reason` 只用于日志（「罐子」），不再依赖被破坏单位的 Placement ——
	##    R340 的留手惩罚没有「被破坏的东西」，硬传会为 null。
	var layer:= RunState.current_layer if RunState.run_active else GameLayers.LAYER_DEFAULT
	var card:= _jar_enemy_card(layer)
	if card == null:
		_log("%s：本层没有可召唤的敌人" % reason)
		return
	var spot:= _jar_spot(SIDE_OPPONENT)
	if spot == Vector2i(-1, -1):
		_log("%s：敌方半场已满，召唤失败" % reason)
		return
	var copy:= CardData.from_dict(card.to_dict())
	state.place(copy, spot, SIDE_OPPONENT, true)
	_log("%s：召唤敌人「%s」（%s）" % [reason, card.card_name, spot])
	action.emit("place", {"cell": spot, "card": copy, "side": SIDE_OPPONENT})
	# 场上多了一个敌方单位 → 暗影领主 / 赫卡同克瑞斯 的光环立刻重算（与其它召唤同口径）
	_refresh_dark_lord(SIDE_OPPONENT)
	_refresh_hecaton(SIDE_OPPONENT)


func _jar_enemy_card(layer: int) -> CardData:
	## 敌人卡池 = 本层**非 Boss** 关卡的 `enemy_units`（按卡 id 去重）。
	## 不另立名单：关卡编成改了这里自动跟着改，也保证不会召唤到 Boss。
	var ids: Array[int] = []
	var tiers: Array = [GameLevels.TIER_NORMAL_EASY, GameLevels.TIER_NORMAL_HARD,
			GameLevels.TIER_ELITE_EASY, GameLevels.TIER_ELITE_HARD]
	for lvl: Dictionary in GameLevels.levels_of_tier(tiers, layer):
		for e: Array in lvl.get("enemy_units", []):
			var cid:= int(e[0])
			if not ids.has(cid):
				ids.append(cid)
	if ids.is_empty():
		return null
	return CardRepo.load_json().get_card(ids[rng.randi_range(0, ids.size() - 1)])




func _death_wipe(center: Vector2i, amount: int, card: CardData) -> void :
	var cells: Array[Vector2i] = []
	for c: Vector2i in state.board.keys().duplicate():
		if c == center:
			continue
		cells.append(c)
	_log("%s 死亡爆炸：全场 %d 个单位各受到 %d 点伤害" % [card.card_name, cells.size(), amount])
	_begin_hp_once()
	for c2: Vector2i in cells:
		var q:= state.unit_at(c2)
		if q == null:
			continue
		_hit_unit(q, amount, "爆裂")
	_destroy_dead()
	_end_hp_once()
	action.emit("blast", {"center": center, "cells": cells, "amount": amount, "card": card})


func _pressure_mine_blast(cell: Vector2i, p: Placement) -> void :
	## 压感地雷（9219，R493）的死亡：**若此卡生命为负数**，对**敌方所有单位**
	## 造成等同于负血量绝对值的伤害（「低于 0 的部分」）。
	## ⚠️ 只有 `health < 0` 才炸：恰好 0 血（1 伤打死）负血部分 = 0，等于没炸 ——
	##    这是卡面写死的口径，不是漏判。
	## ⚠️ 伤害逐格走 `_hit_unit()`（护盾 / 减伤 / 侦察塔光环 / 土元素光环照常生效），
	##    致死统一交 `_destroy_dead()`，不自己 erase。
	## ⚠️ 卡已离场（`_destroy` 已 erase），这里只用 `cell`（演出锚点）与 `p.owner` / `p.health`，
	##    不要回头读 `_cell_of(p)`。
	## ⚠️ 场上没有敌方单位时**不溢出到对方 HP**（与隐藏能源 8078 同口径：卡面写的是「敌人」）。
	if p == null or p.card == null or p.health >= 0:
		return
	var amount:= -p.health
	var foe:= SIDE_OPPONENT if p.owner == SIDE_SELF else SIDE_SELF
	var cells: Array[Vector2i] = []
	for c: Vector2i in state.board.keys():
		var q: Placement = state.unit_at(c)
		if q != null and q.owner == foe:
			cells.append(c)
	cells.sort()   # 顺序稳定 → 同种子回放可复现
	if cells.is_empty():
		_log("压感地雷：生命 %d（负血 %d），但场上没有敌方单位 → 不结算" % [p.health, amount])
		return
	_log("压感地雷：生命 %d → 对 %d 个敌方单位各造成 %d 点伤害" % [p.health, cells.size(), amount])
	for c2: Vector2i in cells:
		var q2: Placement = state.unit_at(c2)
		if q2 == null:
			continue
		var dealt:= _hit_unit(q2, amount, "压感地雷")
		_log("压感地雷：%s -%d（剩余 %d）" % [q2.card.card_name, dealt, q2.health])
	# 演出事件：battle_scene 的 "mine_blast" 分支（爆炸 + 飘字 + 台词）。
	# ⚠️ **不复用 "blast"** —— 那条的台词写死「周围四格」，这里打的是敌方全体。
	action.emit("mine_blast", {"center": cell, "cells": cells,
			"amount": amount, "card": p.card})
	_destroy_dead()


func _death_blast(center: Vector2i, amount: int, card: CardData) -> void :



	var cells: Array[Vector2i] = []
	for d: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
		var c:= center + d
		if c.x < 0 or c.x >= FieldState.BOARD_ROWS or c.y < 0 or c.y >= FieldState.BOARD_COLS:
			continue
		cells.append(c)
	_log("%s 死亡爆炸：周围 %d 格各受到 %d 点伤害" % [card.card_name, cells.size(), amount])

	# R470：同上 —— 多格伤害只从 `damage_cells()` 走。
	damage_cells(cells, amount, "爆炎")
	action.emit("blast", {"center": center, "cells": cells, "amount": amount, "card": card})


func _overload_tick(side: String) -> void :
	## 「超负荷」（旧式机兵 8050，R98）：**己方回合结束时**，
	## 带「超负荷」且生命为负的单位**真正死亡**（直接 _destroy，不触发后排「溢出伤害」）。
	## 生命已回到 1 或以上（本回合被治疗拉回）的单位则继续存活。
	## ⚠️ R281：判据是 `<= 0`（卡面「0 或以下」）—— 旧版写 `< 0`，于是**恰好 0 血**的
	##    超负荷单位既不被 `_destroy_dead` 杀（<=0 跳过）、也不被这里杀 → 永久不死。
	var dead_cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p != null and p.owner == side and p.card.has_affix(AFFIX_OVERLOAD) \
				and p.health <= 0:
			dead_cells.append(cell)
	for cell: Vector2i in dead_cells:
		var p: Placement = state.unit_at(cell)
		if p == null:
			continue
		_log("超负荷：%s 生命仍是 %d，己方回合结束死亡" % [p.card.card_name, p.health])
		action.emit("overload_die", {"cell": cell, "card": p.card,
			"health": p.health, "side": side})
		# R495（用户口径修正）：**「确定破坏的那一刻」就在这三处里找**，然后才破坏。
		#   破坏会把这张卡推进弃牌区 —— 那是破坏的**后果**，不是「那一刻」的区域状态。
		#   判据是「那一刻它在哪」，不是「排除自身」：同一回合两连死时，先死的那张
		#   确实已经躺在弃牌区，后死的那次照样能把它拉回来（这才是对的）。
		#   两条例外不变：① 只认己方；② 只认 kind == "盟友"（城墙 8052 是工事）。
		var pick: Array = []
		if side == SIDE_SELF and p.card.kind == "盟友":
			pick = _guardian_take()
		_destroy(cell)
		if not pick.is_empty():
			_guardian_backfill(cell, pick[0], pick[1])


func _guardian_take() -> Array :
	## 「阵地保卫者」（9220，R494）——**破坏发生之前**取源。R495 起时序是语义的一部分。
	## 顺序按卡面：抽牌堆 → 手牌 → 弃牌区；返回 `[CardData, "区域名"]`，三处都没有 = `[]`。
	## ⚠️ 调用点在 `_overload_tick` 的 `_destroy` **之前**：被破坏的那张卡此刻还在场上，
	##   它进弃牌区是 `_destroy` 的后果，不属于「那一刻」的区域状态。
	##   R494 原来放在 `_destroy` 之后，弃牌区会扫到刚死的自己 → 阵地保卫者自己超负荷死
	##   时会把自己拉回来，与卡面「破坏那一刻这张卡在这三处里」前后不一致。
	## ⚠️ 修法是「提前判」，不是「排除自身」：同一回合两连死时，先死的那张确实已经在
	##   弃牌区里，后死的那次照样应该把它拉回来。
	for i in range(state.deck.size()):
		if state.deck[i] != null and state.deck[i].id == GUARDIAN_ID:
			var cd: CardData = state.deck[i]
			state.deck.remove_at(i)
			return [cd, "抽牌堆"]
	for i in range(state.hand.size()):
		if state.hand[i] != null and state.hand[i].id == GUARDIAN_ID:
			var ch: CardData = state.hand[i]
			state.hand.remove_at(i)
			return [ch, "手牌"]
	for i in range(state.discard.size()):
		if state.discard[i] != null and state.discard[i].id == GUARDIAN_ID:
			var cg: CardData = state.discard[i]
			state.discard.remove_at(i)
			return [cg, "弃牌区"]
	return []


func _guardian_backfill(cell: Vector2i, got: CardData, where: String) -> void :
	## 接 `_guardian_take` 取出的那张卡，放到死亡单位**原本的格子**（`_destroy` 之后调用）。
	## * 搬的是**那张实例**（附魔 / 永久成长 / 减费都跟着走）—— 与「交换」8056 的顶回手同口径。
	##   ⚠️ 别在这里 `from_dict(to_dict())` 复制：弃牌区那份是真身，复制会让同一张卡变两张
	##   （手牌里还有一张同名，于是能凭空多刷一张）。
	## * 入场走 `state.place` + `_on_ally_entered` —— 土元素光环 / 隐藏能源 / 疾风之力
	##   这些入场钩子与手牌打出**完全同一条路**，不另开分支。
	## * ⚠️ 被拉回来的那张若自己也被挂了超负荷（超越极限 8053），下次超负荷死亡还会再拉一张；
	##   卡面没写例外，按字面不挡 —— 每次都要真死一张，不存在「同名无限循环」。
	## * ⚠️ 格子已被别的东西占了（同回合多张超负荷卡 + 死亡召唤）→ 不抢位，卡退回弃牌区。
	if got == null:
		return
	if state.board.has(cell):
		state.discard.append(got)
		_log("阵地保卫者：%s 想回到 %s，但格子已被占用 → 退回弃牌区" % [got.card_name, cell])
		return
	var p: Placement = state.place(got, cell, SIDE_SELF)
	if p == null:
		# 放置被拒（理论上不会：格子已空、己方半场）→ 原路塞回弃牌区，别把这张卡弄丢。
		state.discard.append(got)
		_log("阵地保卫者：%s 置入 %s 被拒 → 进弃牌区" % [got.card_name, cell])
		return
	_on_ally_entered(p, SIDE_SELF)
	_log("阵地保卫者：从%s拉出一张补位 → %s（%d 攻 / %d 血）" % [
			where, cell, p.effective_power(), p.health])
	action.emit("guardian_backfill", {"cell": cell, "card": got,
			"from": where, "side": SIDE_SELF})



func _theseus_on_blood(p: Placement, hp_before: int) -> void :
	## 「忒修斯奇械」（9222，R496）：「每次这张卡的生命降到 0 或更低」→
	## 将一张「聚能炮击」9145 加入手卡。
	## 判据 = **跨越**：本次扣血前 > 0、扣血后 <= 0 —— 「降到」是跨越动作，不是「处于」。
	##   已经是负数再挨打不重复触发；被治疗回正后再次跌破，算新的一次。
	## ⚠️ 两个扣血口都要调：`_hit_unit`（普攻 / 多目标技能 / 效果 / 反伤）与
	##   `_op_deal_damage`（**单目标技能自己扣血**，不走 `_hit_unit`）。
	##   `Placement.health` 另有一处直接赋值（母舰 9208 自损），是敌方 Boss 专属，与此卡无关。
	## 加卡走 `_grant_to_hand()` 唯一口：手牌满 → 进弃牌区 + `hand_burn` 演出（R299 规则）。
	## 卡带「次元」→ 被破坏时由 `_destroy` 判字段直接进消耗区，不进弃牌区。
	## R589：同一处承接**组合产物**的 `lethal` 扳机 —— 判据从「id == 9222」放宽成
	## 「assemble.trigger == "lethal" 或 id == 9222」，两类单位共用这一条跨越判定。
	## 扣血处不许再写第二份（写两份就会出现「本体触发、产物不触发」或反过来）。
	if p == null or p.card == null:
		return
	if hp_before <= 0 or p.health > 0:
		return
	if not p.card.assemble.is_empty():
		# 产物只吃自己的 assemble 段：属性槽是忒修斯时 id/traits 会被克隆（R588），
		# 不让它凭空多送一张炮击。
		if str(p.card.assemble.get("trigger", "")) == "lethal":
			_assemble_execute(p, _cell_of(p), "lethal")
		return
	if p.card.id != THESEUS_ID:
		return
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(ENERGY_CANNON_ID) if repo != null else null
	if proto == null:
		_log("忒修斯奇械：卡库缺少「聚能炮击」(9145)，未能加入手卡")
		return
	var c := _new_own_card(proto)
	c.traits = (c.traits as Array).duplicate()
	var landed := _grant_to_hand(c, "忒修斯奇械")
	_log("忒修斯奇械：生命降到 %d → %s「聚能炮击」（手牌 %d 张）" % [
			p.health, "加入手卡" if landed else "手牌已满 → 进弃牌区",
			state.hand.size()])


func _forge_tick() -> void :
	## 赫菲斯托斯（9135，R150）的「锻造」：**我方回合结束**时清点 —— 这一个回合它还是
	## 没亲手击杀过敌人 → 空转 +1；满 FORGE_PERIOD → 力量 +1、攻击距离 +1，计数清零。
	## ⚠️ 挂在 `end_turn()` 的 `current_side == SIDE_SELF` 分支里（与 R149 铸造倒计时
	##    同一处），所以「N 个回合」= **玩家的** N 个回合，与卡面那句话对得上。
	##    R225：`FORGE_PERIOD` 3 → 1 = 每个我方回合都成长（用户口径）。
	## ⚠️ 射程记 `Placement.forge_range`（走 `effective_range`）、力量记 `atk_buff`，
	##    **都不写回 card** —— 关卡敌方单位是卡库共享实例，改卡面会跨局泄漏。
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p == null or p.forge_period <= 0:
			continue
		p.forge_idle += 1
		if p.forge_idle < p.forge_period:
			_log("%s 空转 %d/%d 个我方回合（还没亲手击杀敌人）" % [
					p.card.card_name, p.forge_idle, p.forge_period])
			continue
		p.forge_idle = 0
		p.atk_buff += FORGE_ATK
		p.forge_range += FORGE_RANGE
		_log("%s 连续 %d 个回合没能击杀 → 锻造：力量 +%d（当前 %d）、攻击距离 +%d（当前 %d）" % [
				p.card.card_name, p.forge_period, FORGE_ATK, p.effective_power(),
				FORGE_RANGE, p.effective_range()])
		action.emit("heph_grow", {"cell": cell, "card": p.card,
				"power": p.effective_power(), "range": p.effective_range(),
				"period": p.forge_period})


func _mass_heph_kill_forge(killer: Placement) -> void :
	## 量产型赫菲斯托斯（9138，R158）「量产锻造」：**亲手击杀**敌方单位 →
	## 在**己方半场随机空格**锻造一只量产型俄倪厄（9131，5/45 程1 速1）。
	## 与 Boss 版赫菲斯托斯（9135）的差别：**没有「空转成长」那半边** ——
	## 它的 `forge_period` 恒为 0，而 `_forge_tick` / `_heph_kill_forge` 两条都以
	## `forge_period > 0` 为前提 → 都不会碰它。于是这只不会自己越长越疼，
	## 纯粹是「你送一个头它就多一只兵」。
	## ⚠️ 挂 `_credit_kill`（击杀记功唯一口），且排在骑士那条 return **之前**。
	## ⚠️ 落点走 `_random_free_half_cell`（引擎 rng → 回放同种子可复现）；
	## 召唤物走 `place(summon = true)` = 当回合恰好 1 轮行动，与恶魔召唤同口径。
	if over or killer == null or killer.card == null:
		return
	if not killer.card.traits.has(MASS_FORGE_TRAIT):
		return
	var proto: CardData = CardRepo.load_json().get_card(SUN_FORGE_FURY_ID)
	if proto == null:
		_log("量产锻造失败：卡牌库里没有 id=%d" % SUN_FORGE_FURY_ID)
		return
	var spot:= _random_free_half_cell(killer.owner)
	if spot == Vector2i(-1, -1):
		_log("%s 亲手击杀 → 想锻造量产型俄倪厄，但己方半场没有空格"
				% killer.card.card_name)
		return
	var copy:= CardData.from_dict(proto.to_dict())   # 独立副本：不与卡库实例共享
	var spawned:= state.place(copy, spot, killer.owner, true)
	_log("%s 亲手击杀 → 量产锻造出一只量产型俄倪厄（%s）" % [killer.card.card_name, spot])
	action.emit("mass_forge", {"cell": spot, "card": copy, "side": killer.owner})
	if spawned != null:
		_on_ally_entered(spawned, killer.owner)


func _argos_summon(attacker: Placement) -> void:
	## 百眼动员（量产型阿尔戈斯 9142，R174）：**在场时每单位只发动一次**
	## （`ability_used`，离场再上场算新单位）—— **攻击命中单位**时，在**己方后排**
	## （`back_row`，敌方 = row 0）召唤一只量产型俄倪厄（9131，5/45 程1 速1），
	## 并使其**移动速度 +1**（`Placement.summon_haste`，随单位离场消失，不烤进 CardData）。
	## ⚠️ 与「量产锻造」（9138）的差别：**不要求亲手击杀**，攻击命中任何单位都算；
	##    发动一次后本单位在场期间不再触发（打防御塔 / 打残血都算发动）。
	## ⚠️ 找不到格子时**不消耗次数**（保留 ability_used），下一拍攻击还能发动；
	##    落点走引擎 rng（`_random_free_half_cell`）→ 回放同种子可复现。
	## ⚠️ 召唤物走 `place(summon = true)` = 当回合恰好 1 轮行动（与恶魔召唤同口径）。
	if over or attacker == null or attacker.card == null:
		return
	if not attacker.card.traits.has(ARGOS_TRAIT):
		return
	if attacker.ability_used:
		return
	var proto: CardData = CardRepo.load_json().get_card(SUN_FORGE_FURY_ID)
	if proto == null:
		_log("百眼动员失败：卡牌库里没有 id=%d" % SUN_FORGE_FURY_ID)
		return
	var spot:= _argos_summon_spot(attacker.owner)
	if spot == Vector2i(-1, -1):
		_log("%s 想发动百眼动员，但己方半场已满（保留发动次数）" % attacker.card.card_name)
		return
	var copy:= CardData.from_dict(proto.to_dict())   # 独立副本：不与卡库实例共享
	var spawned:= state.place(copy, spot, attacker.owner, true)
	spawned.summon_haste = ARGOS_SUMMON_HASTE
	attacker.ability_used = true
	_log("%s 发动百眼动员：后排召唤一只量产型俄倪厄（%s），其移动速度 +1"
			% [attacker.card.card_name, spot])
	action.emit("argos_summon", {"cell": spot, "card": copy, "side": attacker.owner})
	if spawned != null:
		_on_ally_entered(spawned, attacker.owner)


func _hammer_after_attack(p: Placement) -> void:
	## 重锤守卫（9295，R936；R939 加下限）：「每次攻击后力量 -1」，**最低降到 5**。
	## 挂点与百眼动员同一处（`attack()` 结算完、`_tap` 之前）—— 只算**普通攻击**，
	## 技能 / 效果打过来不经过这里。累计进 `Placement.hammer_loss`（永久，续档带得走），
	## 由 `effective_power()` 减去：卡面 / 徽标 / 伤害结算读的是同一个出口，
	## 所以不会出现「显示 13、打出来 14」。
	## ⚠️ 不写回 `card.power` —— 敌方关卡单位是卡库共享实例，写回去会跨局泄漏。
	## ⚠️ R939：衰减**有下限**（`HAMMER_MIN_POWER` = 5）—— 14 / 13 / … / 5 就停住；
	##    封顶的是 `hammer_loss` 本身（`card.power - 5`），不是给 `effective_power()` 整体托底：
	##    惧光 / 卑劣佣兵 / 谟涅摩叙涅这些**别人的**减益照常生效，不该被这张卡的自身下限保护。
	if p == null or p.card == null:
		return
	if not p.card.traits.has(HAMMER_GUARD_TRAIT):
		return
	var cap_loss: int = maxi(0, p.card.power - HAMMER_MIN_POWER)
	if p.hammer_loss >= cap_loss:
		_log("%s：力量已到下限 %d，不再衰减" % [p.card.card_name, HAMMER_MIN_POWER])
		return
	p.hammer_loss = mini(p.hammer_loss + HAMMER_ATK_LOSS, cap_loss)
	_log("%s：攻击后力量 -%d（现 %d，下限 %d）"
			% [p.card.card_name, HAMMER_ATK_LOSS, p.effective_power(), HAMMER_MIN_POWER])


func _jet_mech_after_attack(p: Placement) -> void:
	## 喷气机甲（9296，R937；**R939 起改为自损，不再减力量**）：「攻击后此卡受到 15 点伤害」。
	## 与重锤守卫同一个挂点（`attack()` 结算完、`_tap` 之前）—— 只算**普通攻击**，
	## 技能 / 效果打过来不经过这里。
	## 走 `_hit_unit()`（所有伤害路径的唯一口）：减伤 / 护盾 / 受击表现与别的伤害同一条通道，
	## 所以「自损」也吃自己的护甲、也会触发受击反馈，不是一条偷偷扣血的后门。
	## `allow_redirect = false`：反伤 / 自损这一类**不理护盾生成器转发**——
	## 与电磁屏障 / 刺墙两处反伤同口径，否则这 15 点会被接通的单位代受。
	## ⚠️ 120 血 ÷ 15 = 8 次：**它会被自己耗死**。扣完立刻 `_destroy_dead()`，
	##    调用方 `attack()` 用 `state.board.has(src)` 兜住「死了就别再横置 / 前进」。
	if p == null or p.card == null:
		return
	if not p.card.traits.has(JET_MECH_TRAIT):
		return
	var before:= p.health
	var dealt:= _hit_unit(p, JET_SELF_DAMAGE, "喷气反冲", false)
	_log("%s：攻击后受到 %d 点伤害（%d → %d）" % [p.card.card_name, dealt, before, p.health])
	if p.health <= 0:
		_destroy_dead()


func _argos_summon_spot(side: String) -> Vector2i:
	## 百眼动员的落点：**先找己方后排**（`back_row`）的空格（按列从左到右），
	## 后排满了再退到己方半场随机空格（`_random_free_half_cell`）。
	var br:= back_row(side)
	for col: int in FieldState.BOARD_COLS:
		var c:= Vector2i(br, col)
		if not state.board.has(c) and not state.is_cell_sealed(c):   # R990 大蒜
			return c
	return _random_free_half_cell(side)


func _heph_kill_forge(killer: Placement) -> void :
	## 赫菲斯托斯（9135，R150）**亲手击杀**敌人 → 在**己方半场随机空格**锻造一只
	## 量产型俄倪厄（9131，5/45 程1 速1），并**清零**空转计数 —— 它一直在杀人，
	## 就一直不变强（「杀一只抵三回合」这种钻空子的路因此被堵死）。
	## 落点走 `_random_free_half_cell`（引擎 rng → 回放同种子可复现），召唤物走
	## `place(summon = true)`：当回合恰好 1 轮行动，与恶魔召唤 / 暗杀召唤同口径。
	if over or killer == null or killer.card == null:
		return
	if killer.forge_period <= 0:
		return
	killer.forge_idle = 0
	var proto: CardData = CardRepo.load_json().get_card(SUN_FORGE_FURY_ID)
	if proto == null:
		_log("锻造失败：卡牌库里没有 id=%d" % SUN_FORGE_FURY_ID)
		return
	var spot:= _random_free_half_cell(killer.owner)
	if spot == Vector2i(-1, -1):
		_log("%s 亲手击杀 → 想锻造量产型俄倪厄，但己方半场没有空格"
				% killer.card.card_name)
		return
	var copy:= CardData.from_dict(proto.to_dict())   # 独立副本：不与卡库实例共享
	var spawned:= state.place(copy, spot, killer.owner, true)
	_log("%s 亲手击杀 → 锻造出一只量产型俄倪厄（%s）" % [killer.card.card_name, spot])
	action.emit("heph_forge", {"cell": spot, "card": copy, "side": killer.owner})
	if spawned != null:
		_on_ally_entered(spawned, killer.owner)


func _fuse_tick() -> void :
	## 铸造倒计时（量产型赫卡同克瑞斯 9133，R149）：**我方回合结束** -1；
	## 减到 0 → 破坏自身，并**在原地**立起一座「钢铁要塞」（9134，工事 5/100 程2 嘲讽）。
	## ⚠️ **不是死亡**（不进 `_deathrattle`）：只有倒计时走完才铸出要塞；
	##    被玩家提前打掉走的是常规 `_destroy`，什么都不留。
	## ⚠️ 破坏与落地都走唯一口 `_destroy` + `state.place`，离场记账 / 击杀记功 /
	##    战场事件与别处完全一致，不在这里另起一套。
	var ready: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p != null and p.fuse_left > 0:
			p.fuse_left -= 1
			if p.fuse_left > 0:
				_log("%s 铸造倒计时：还剩 %d 个我方回合" % [p.card.card_name, p.fuse_left])
			else:
				ready.append(cell)
	for cell: Vector2i in ready:
		var q: Placement = state.unit_at(cell)
		if q == null:
			continue
		var side := q.owner
		_log("%s 铸造完成：破坏自身，在原地立起一座钢铁要塞" % q.card.card_name)
		action.emit("fuse", {"cell": cell, "card": q.card, "side": side})
		_destroy(cell)
		if over:
			# 它是场上最后一个敌人 → 那一下破坏已经判出胜负，别再往已结束的战场落子
			return
		if state.board.has(cell):
			continue
		var fort: CardData = CardRepo.load_json().get_card(STEEL_FORTRESS_ID)
		if fort == null:
			_log("铸造失败：卡牌库里没有 id=%d" % STEEL_FORTRESS_ID)
			continue
		var built := state.place(fort, cell, side)
		_log("钢铁要塞落成（%s）：5/100，攻程 2，嘲讽" % cell)
		action.emit("place", {"cell": cell, "card": fort, "side": side, "fuse": true})
		if built != null:
			_on_ally_entered(built, side)


func _overload_keep(p: Placement, cell: Vector2i) -> void :
	## 超负荷单位血已 ≤ 0：**原地保留**（负数血量继续存活），等**己方回合结束**
	## 由 `_overload_tick()` 真正杀死。
	## R469：这段原来只写在 `_destroy_dead()` 里 —— 于是只有「走 `_destroy_dead` 的伤害」
	## 才享受超负荷；普攻 / 践踏链 / 枭熊落地重击 / 代受 / 闪躲都是**直接 `_destroy()`**
	## （它们要就地算溢出，不能等全扫），超负荷在那几条路上形同虚设。
	## 用户实测：城墙（8052）放到我方 HP 行，被打穿后当回合就没了，还漏了 9 点溢出。
	action.emit("overload_neg", {"cell": cell, "card": p.card,
		"health": p.health, "side": p.owner})
	_log("超负荷：%s 生命降至 %d，暂不死亡（己方回合结束若仍为 0 或更低则死亡）"
		% [p.card.card_name, p.health])


func _reap(cell: Vector2i) -> bool:
	## **「血降到 0 以下」的唯一收尾口**（R469）。
	##
	## 与 `_destroy()` 的分工：
	##   * `_destroy()` = 「这张卡离开战场」的实现，**不区分原因**（效果直接消灭 / 被打死）；
	##   * `_reap()`  = 只处理「因为生命值耗尽」这一种 —— 超负荷在这里被拦下（负数存活）。
	##
	## 凡是「`_hit_unit()` 之后血量 ≤ 0」的地方都必须走这里；效果主动消灭仍走 `_destroy()`。
	## 返回 true = 真的销毁了 —— 调用方据此决定要不要算溢出 / 继续践踏
	##（超负荷卡面写着「伤害不会溢出」，所以它被击穿时溢出链必须断在它身上）。
	var p: Placement = state.unit_at(cell)
	if p == null or p.health > 0:
		return false
	if p.card.has_affix(AFFIX_OVERLOAD):
		_overload_keep(p, cell)
		return false
	_destroy(cell)
	return true


func _destroy_dead() -> void :



	var dead: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var _pu: Placement = state.unit_at(cell)
		if _pu != null and _pu.health <= 0:
			if _pu.card.has_affix(AFFIX_OVERLOAD):
				# 超负荷（旧式机兵 8050，R98）：死亡推迟到己方回合结束，
				# 现在以负数血量继续存活，且不触发「溢出伤害」漏给玩家 HP。
				# R469：演出与日志收进 `_overload_keep()`，与 `_reap()` 同一套。
				_overload_keep(_pu, cell)
				continue
			dead.append(cell)
	for cell: Vector2i in dead:
		var p:= state.unit_at(cell)
		if p == null or p.health > 0:
			continue
		var over:= 0
		if cell.x == back_row(p.owner):
			over = maxi(0, - p.health)
		var pname:= p.card.card_name
		var pside:= p.owner
		_destroy(cell)
		if over > 0:
			_log("溢出伤害：%d 点越过 %s 漏到 %s HP" % [
				over, pname, "我方" if pside == SIDE_SELF else "敌方"])
			# R145：同上 —— 先结算再播，报实际掉血。
			_damage_player(pside, over, "溢出")
			action.emit("trample", {"side": pside, "amount": _last_hp_damage,
				"def_name": pname})
	_sync_enemy_growth()
	_check_game_over()


func _target_placement(side: String, target) -> Placement:
	if target is Vector2i:
		return state.unit_at(target)
	return null


func _op_heal(side: String, amount: int, target) -> String:
	var p:= _target_placement(side, target)
	if p != null:
		var before:= p.health
		p.health = mini(p.card.health, p.health + amount)
		_log("%s 回复 %d 点生命（当前 %d）" % [p.card.card_name, p.health - before, p.health])
		return "%s 回复 %d" % [p.card.card_name, p.health - before]

	if side == SIDE_SELF:
		var gained: int = mini(state.max_hp_self, state.hp_self + amount) - state.hp_self
		state.hp_self += gained
		_log("我方 HP 回复 %d（剩余 %d）" % [gained, state.hp_self])
		_check_game_over()
		return "我方 HP +%d" % gained
	var gained2: int = mini(state.max_hp_opponent, state.hp_opponent + amount) - state.hp_opponent
	state.hp_opponent += gained2
	_log("对方 HP 回复 %d（剩余 %d）" % [gained2, state.hp_opponent])
	_check_game_over()
	return "对方 HP +%d" % gained2


func _op_deal_damage(side: String, amount: int, target) -> String:
	var p:= _target_placement(side, target)
	if p != null:
		# R586 正义背刺：单目标技能这条落地口也要过（与侦察塔光环同一条纪律）。
		var jb_mult2:= _justice_backstab_mult(p, side == SIDE_SELF)
		# R427：抗性目标不落空，封顶由 `_unit_damage_taken` 统一处理。
		# R138：技能卡伤害也要吃「侦察塔」光环易伤 —— 与 `_hit_unit` 同一条口径
		# （原先只挂在 `_hit_unit`，单目标技能走这里 → 光环被绕过）。
		# R316 极速与侦察塔光环走同一处：单目标技能卡也必须吃到敌人易伤。
		# R661：易伤 → 快速符文加倍 → 接通代受，与 `_hit_unit()` / `preview_hit_damage()`
		# **完全同序**。旧写法把 `_revelator_split` 提到最前、且整条链里没有快速符文那一步，
		# 于是所有「单目标技能」（龙息 / 弹跳飞刀 / 猎杀…）都吃不到「对不能行动的敌人加倍」，
		# 分半基数也和界面上预览的数字对不上。
		var hp_before_theseus:= p.health   # R496 忒修斯奇械：单目标技能这条也要判
		var amt_spell:= _apply_rapid_marks(p, _apply_scout_aura(p, amount))
		# R313 / R661 快速符文（6043）：只认**技能卡**结算，只对敌方不能行动的敌人加倍。
		if _in_spell_scope() and p.owner == SIDE_OPPONENT and p.cannot_act_next_turn():
			amt_spell += _swift_rune_extra(amt_spell)
		# R356：启示者阶段 3 的「接通代受」对**单目标技能**同样成立 ——
		# 这条伤害不走 `_hit_unit`（自己扣血），所以要在减伤之前单独调一次。
		amt_spell = _revelator_split(p, amt_spell, "技能")
		# R972：与 `_hit_unit()` 同一条来源判定 —— 这条路只有技能卡结算会走，但
		# 少数效果 / 工事帮忙函数（疾风、锁链斩…）也借它落地，所以照样判作用域。
		var op_kind:= "spell" if _in_spell_scope() else "other"
		var amount2:= _unit_damage_taken(p, amt_spell, op_kind)
		amount2 *= jb_mult2
		# R840：技能抗性「最终不超过 3」（与 `_hit_unit` 同一格、同一函数）。
		amount2 = _cap_spell_resist_final(p, amount2, op_kind)
		amount2 = _cap_turn_damage(p, amount2)   # R780 赫尔墨斯：同 `_hit_unit` 同一条
		p.health -= amount2
		if amount2 > 0:
			_assemble_execute(p, _cell_of(p), "damaged")
		# R530：结算「造成伤害」—— 单目标技能打敌方单位**不走** `_hit_unit`
		# （它自己扣血，见本文件「两个扣血落地口」那条注释），所以这里必须单独记一次，
		# 否则技能流玩家的伤害只统计到一半。同样按**原有血量封顶**。
		if p.owner == SIDE_OPPONENT:
			RunState.note_damage(mini(amount2, hp_before_theseus))
		_theseus_on_blood(p, hp_before_theseus)
		_fear_incarnate_tick(p, amount2)   # R504 恐惧化身：单目标技能这条落地口也要过
		_fear_harvest_tick(p, amount2)     # R505 恐惧收割：单目标技能这条也要计
		if p.boss_phase > 0:
			_revelator_check_phase(p)
		# R490：单目标技能（龙息 / 弹跳飞刀这类不走 _hit_unit）同样按落地段数记一笔。
		if amount2 > 0:
			_mark_spell_damage()
		if p.owner == SIDE_OPPONENT and amount2 > 0:
			_mark_spell_enemy_hit()
		if amount2 > 0:
			# R288b：单目标技能伤害**不走 `_hit_unit`**（自己扣血），于是界面上
			# 「血条数字变了、画面一动不动」—— 弹跳飞刀的主刀就是这么静悄悄的。
			# 与 `_hit_unit` 尾部同口径补一条通用受击事件；必须在 `_destroy_dead()` 之前发，
			# 否则单位已离场，`_cell_of()` 拿不到格子。
			action.emit("fx_impact", {"cell": _cell_of(p), "amount": amount2,
					"source": "技能", "side": p.owner, "card": _spell_card_ctx})
		_log("%s 受到 %d 点效果伤害（剩余 %d）" % [p.card.card_name, amount2, p.health])
		# R502：单目标技能**不走 `_hit_unit`**（自己扣血），执法者的「小弟挨打 → 力量 +1」
		# 要在这里补一次，否则玩家用龙息 / 弹跳飞刀打俄倪厄时那条联动整段不触发。
		# 必须在 `_destroy_dead()` 之前：单位还在场上，`_cell_of()` 才拿得到格子。
		if p.health > 0:
			_enforcer_watch(p, _cell_of(p))
		if p.health <= 0:
			_destroy_dead()
		return "%s -%d" % [p.card.card_name, amount2]

	var foe:= SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var left:= _damage_player(foe, amount, "效果")
	return "对玩家造成 %d 伤害" % amount


## ── R123：一次「多格结算」里，对同一方 HP 的伤害**只结算一次** ──
## 多格效果（陨石术 / 爆炎 / 火球 / 灰烬龙战吼 / 火墙 / 回旋斩 / 闪电 / 黑暗扩散）
## 在窗口内，两条 HP 路径都汇入 _damage_player，在这里按方去重：**先到先结算，后面全跳过**：
##   * 空格落在 HP 行 → 直击那一方 HP（原先陨石 / 爆炎各自去重，现在统一到这一处）；
##   * 打破**后排**单位 → 溢出漏到那一方 HP（_destroy_dead 的通用溢出）。
## 窗口可嵌套（死亡在窗口里再炸一轮）：嵌套层共用同一份记录，不重复给机会。
var _hp_once_depth := 0
var _hp_once_sides := {}

func _begin_hp_once() -> void :
	_hp_once_depth += 1
	if _hp_once_depth == 1:
		_hp_once_sides.clear()

func _end_hp_once() -> void :
	_hp_once_depth = maxi(0, _hp_once_depth - 1)
	if _hp_once_depth == 0:
		_hp_once_sides.clear()

func _instinct_absorb(dmg: int) -> int:
	## 本能 9176（R845 效果卡）：接下来一次**大于 INSTINCT_CAP** 的 HP 伤害压到 INSTINCT_CAP，
	## 然后抽 INSTINCT_DRAW 张，并把这张卡从效果区摘掉（**一次性**）。
	##   * 只挡「大于 CAP」：最终伤害 ≤ CAP 时原样返回、**不消耗**这张卡；
	##   * 多张各挡一次（消耗品，允许叠加）；
	##   * 摘掉的卡进弃牌区（不是「消失」）—— 它只是用完了。
	if dmg <= INSTINCT_CAP:
		return dmg
	var idx := -1
	for i in state.effects.size():
		if state.effects[i].id == INSTINCT_ID:
			idx = i
			break
	if idx < 0:
		return dmg
	var inst_card: CardData = state.effects[idx]
	state.effects.remove_at(idx)
	if not inst_card.is_ephemeral:
		state.discard.append(inst_card)
	var inst_drawn := _draw_many(INSTINCT_DRAW)
	_log("本能：挡下一次 %d 点伤害 → 变为 %d，抽 %d 张（效果区还剩 %d 张本能）" % [
			dmg, INSTINCT_CAP, inst_drawn,
			state.effects.filter(func(c: CardData): return c.id == INSTINCT_ID).size()])
	action.emit("instinct", {"blocked": dmg, "capped": INSTINCT_CAP, "draw": inst_drawn})
	return INSTINCT_CAP


func _damage_player(side: String, amount: int, source:= "") -> int:
	## R123：多格窗口内，同一方 HP 只结算**一次**。
	## R470（用户口径「只结算受到伤害最高的格子的伤害」）：旧写法是「先到先算」——
	## 哪一格排在前面就按那一格结算，后面的一律丢弃；现在改成**取最高**：
	## 记录本窗口内该方已结算的**纸面伤害**，更大的一笔只补差额，相同 / 更小的直接跳过。
	##   * AOE 各格伤害相同 → 永远只落地一次（这就是用户要的口径）；
	##   * 「直击 HP + 破后排溢出」混在一起 → 取大的那笔，不再被先来的小额吞掉。
	if _hp_once_depth > 0:
		var prev: int = int(_hp_once_sides.get(side, -1))
		if prev >= 0:
			var who := "我方" if side == SIDE_SELF else "敌方"
			if amount <= prev:
				_last_hp_damage = 0
				_log("（同一次多格结算：%s HP 已按 %d 点结算过，这笔 %d 点不再重复）" % [
						who, prev, amount])
				return state.hp_self if side == SIDE_SELF else state.hp_opponent
			_log("（同一次多格结算：%s HP 这笔 %d 点高于已结算的 %d，只补差额 %d）" % [
					who, amount, prev, amount - prev])
			amount -= prev
		_hp_once_sides[side] = amount + maxi(0, prev)
	if side == SIDE_SELF:
		if _absorb_by_guard(amount):
			_last_hp_damage = 0         # 替己方 HP 承伤的单位全挡下了
			return state.hp_self

		# lucky 7（6045，R314）：生效回合 → **免疫所有 HP 伤害**。
		# 位置在减伤 / 不锈钢盆**之前**：伤害整个不落地，所以不该消耗盆的点数，
		# 也不该触发「减伤把 15 变 14」这种日志（那会让人以为只是少掉一点）。
		if _lucky7_active and amount > 0:
			_log("lucky 7：本回合免疫 HP 伤害（挡下 %d 点）" % amount)
			action.emit("lucky7_immune", {"amount": amount})
			_last_hp_damage = 0
			_check_game_over()
			return state.hp_self

		var dmg:= _hp_damage_taken(amount)
		# R845 本能（9176）：接下来一次**大于 1** 的伤害变为 1，然后抽 2 张（一次性、可叠加）。
		dmg = _instinct_absorb(dmg)
		# 不锈钢盆（6041，R311）：**代替玩家承受等量伤害**，计数归零即失去道具。
		# 位置在减伤**之后**：卡面写的是「等量」—— 等的是「本来会掉到你身上的血」，
		# 放在减伤之前会替玩家白挡掉鸭嘴 / 效果牌减伤那一层，等于把减伤也吃了。
		# 部分吸收（伤害 15 / 剩 10）→ 盆吃 10、玩家吃 5：溢出部分**还给玩家**，不吞掉。
		var basin_take:= _basin_absorb(dmg)
		if basin_take > 0:
			dmg -= basin_take
		_last_hp_damage = dmg           # R145：减伤之后**真正**掉的血
		state.hp_self = maxi(0, state.hp_self - dmg)
		# R234：累计本场我方 HP 实际受到的伤害（止血绷带 6029 的判定依据）。
		if dmg > 0:
			state.self_hp_damage_taken += dmg
		# R311：差值可能是**不锈钢盆**吃掉的那部分 —— 别把盆说成「减伤」，两种来源分开写。
		if basin_take > 0:
			_log("不锈钢盆挡下 %d 点 → 实际掉血 %d" % [basin_take, dmg])
		elif dmg != amount:
			_log("减伤（效果牌/鸭嘴）：伤害 %d → %d" % [amount, dmg])
		_log("我方 HP -%d（%s），剩余 %d" % [dmg, source, state.hp_self])
		if dmg > 0:
			_mark_spell_damage()   # R490：不分敌我 —— 技能砸到自己这边的 HP 行也算一段
			_on_self_damaged()
			_on_self_hp_damaged()
		_check_game_over()
		return state.hp_self
	if amount > 0:
		_mark_spell_enemy_hit()
	# R356：敌方 HP 为 ∞ 的关卡（启示者）—— 伤害不落地，只报一句。
	if enemy_hp_infinite:
		_last_hp_damage = 0
		_log("敌方 HP 为 ∞：%d 点伤害未计（%s）" % [amount, source])
		return state.hp_opponent
	if amount > 0:
		# R490：真扣掉敌方 HP 才算一段 —— ∞ 血那条已经 return 了，不记。
		_mark_spell_damage()
	var hp_before_op:= state.hp_opponent
	state.hp_opponent = maxi(0, state.hp_opponent - amount)
	# R530：结算「造成伤害」—— 只算真正扣掉的血（HP 见底时不会超记）。
	RunState.note_damage(hp_before_op - state.hp_opponent)
	_last_hp_damage = amount      # R145：敌方 HP 没有减伤链，实际 = 账面
	var left2:= state.hp_opponent
	_log("敌方 HP -%d（%s），剩余 %d" % [amount, source, left2])
	_check_game_over()
	return left2


func relic_highlight(id: int) -> bool:
	## R314 / R577e（用户口径）：道具栏**图标高亮**的唯一判定口 ——
	## 「这一刻会不会真的落到触发点上 / 本回合是否正在生效」。
	## 界面（`battle_scene._draw_relic_bar`）只负责画亮，判据全在这里，好在回归里逐条钉。
	##
	## 口径：
	##   * **临近触发 / 正在生效** → 亮（风妖精差一张牌、鸭翼/勇气徽章在生效回合、
	##     lucky 7 生效轮、咒缚还没用掉的首张减费、荒野形态本场还没挨打 …）；
	##   * **一直被动生效**的 → **不亮**（鸭嘴/鸭之眼/快速符文/储物箱/不锈钢盆 …）。
	##     它们没有「这一刻」可言，常亮等于没有信息量（用户明确排除这类）。
	##   * 未持有 → 不亮。
	## R577e：把「将要在下一次生效 / 本回合生效」这批补齐，只判已有状态位，
	##   不新增随机数消耗、不改结算；界面高亮与数据判据共用这一份口径。
	if not self_relics.has(id):
		return false
	match id:
		WIND_FAIRY_RELIC_ID:
			# 下一张牌就是第 5 张（`_note_card_played` 在出牌**之后**才 +1）
			return state.self_card_plays == WIND_FAIRY_AT - 1
		LUCKY7_RELIC_ID:
			return _lucky7_active
		POPCORN_RELIC_ID:
			# 本回合到现在还没指向敌人 → 只要这么保持到回合结束就会拿到那 1 张抽牌
			return _popcorn_quiet
		DUCK_WING_RELIC_ID:
			return turn_number == DUCK_WING_TURN
		6005:   # 鸭蹼：前两回合开局多抽一张 → 该回合一开始就亮
			return turn_number <= 2
		6020:   # 奥秘护符：本回合第一张效果牌 -1 → 还没打过效果牌时亮
			return state.self_effect_plays == 0
		6008:   # 鸭绒：每回合**第一个**单位 +2 血 → 还没打过单位时亮
			return not _unit_played_this_turn
		6023:   # 幻影斗篷：每两张牌触发 → 已经打了一张（下一张就触发）
			return state.self_card_plays > 0 and state.self_card_plays % 2 == 1
		COURAGE_RELIC_ID:
			# R372：精英 / Boss 两档统一成「只在首回合」，高亮判据与发费判据同源。
			var span:= 0
			if battle_kind == "elite" or battle_kind == "boss":
				span = COURAGE_TURNS
			return span > 0 and turn_number <= span
		STATUE_RELIC_ID:
			# 雕像：每 10 张牌回 1 费用 → 差 1 张就满的时候亮
			return RunState.statue_charge % 10 == 9
		# ---- R577e：补齐「将要在下一次生效 / 本回合生效」的道具 ----
		6010:   # 鸭之低语：每回合开始随机一种本回合强化
			return current_side == SIDE_SELF
		6012:   # 一袋米抗几楼：本回合第一次我方受伤将触发
			return not _rice_used
		EARRING_RELIC_ID:   # 鸭语耳环：首回合自动出牌（每回合 +1 费用属常驻，不算）
			return turn_number == 1
		ICECREAM_RELIC_ID:  # 冰淇淋与汽水：第 1 回合额外费用 / 抽牌
			return turn_number == 1
		WILD_FORM_RELIC_ID:   # 荒野形态：本场第一次被攻击时减伤 + 反伤
			return not state.wild_form_used
		STEEL_STAMP_RELIC_ID: # 思想钢印：本场第一个被破坏的我方单位回手
			return not _steel_stamp_used
		THORN_RING_RELIC_ID:  # 荆棘指环：本回合第一次受伤抽 2
			return _thorn_ring_turn != turn_number
		DICE_RELIC_ID:        # 水晶骰子：前 X 回合每回合 +1 费用（有期限，非常驻）
			return dice_energy_turns > 0 and turn_number <= dice_energy_turns
		KNIGHT_SWORD_RELIC_ID: # 骑士剑：本场第一次击杀敌人后全体强化
			return not _knight_sword_fired
		SCROLL_RELIC_ID:      # 法术卷轴：本场还没用过技能（额度还在）
			return not _scroll_used
		PIPE_RELIC_ID:        # 烟斗：点着时下一场战斗首回合生效（将要在下一次生效）
			return RunState.pipe_ready
		CURSE_BIND_RELIC_ID:  # 咒缚：本场第一张卡 -3 费（额度还没用掉）
			return state.curse_free
		THREE_BOTS_RELIC_ID:  # 三个机器人：差一个盟友被破坏就抽牌
			return _three_bots_destroyed == THREE_BOTS_NEED - 1
	return false


func _basin_absorb(dmg: int) -> int:
	## 不锈钢盆（6041，R311）的唯一结算口：返回它**实际吃下**的点数（0 = 没吃 / 没有盆）。
	## * 计数不足时只吃剩下的那部分（`mini`）—— 溢出部分留给调用方落回玩家 HP；
	## * 吃完归零 → 再发一条 `basin_break`，界面据此把道具从栏里拿走；
	## * ⚠️ 不判 `self_relics`：`basin_charge` 本身就是「还在不在」的唯一状态
	##   （界面在 `basin_break` 之后会把它清 0 并移除道具，两条路不会各行其是）。
	if dmg <= 0 or basin_charge <= 0:
		return 0
	var take:= mini(dmg, basin_charge)
	basin_charge -= take
	_log("不锈钢盆：承受 %d 点伤害（剩余 %d）" % [take, basin_charge])
	action.emit("basin_absorb", {"take": take, "left": basin_charge,
			"hp_dmg": dmg - take})
	if basin_charge <= 0:
		_log("不锈钢盆：计数归零 → 失去此道具")
		action.emit("basin_break", {"id": BASIN_RELIC_ID})
	return take


func _cell_of(p: Placement) -> Vector2i:
	for cell: Vector2i in state.board:
		if state.board[cell] == p:
			return cell
	return Vector2i(-1, -1)


func _consume_spring_extra(p: Placement) -> bool:
	## R983 超级发条（6102）：这一轮走完时，把「额外那一轮」发出去。
	## 返回 true = 已经接手（调用方**别**横置）；false = 照常横置。
	## 两种结局：
	##   * 还有待发的额外额度（`spring_extra_pending`）→ 补 1 轮、不横置；
	##   * 额外那轮已经用掉了（`spring_stun_next`）→ 眩晕 1 回合（下个自己回合不能行动）。
	## 「永远最后」不是另外排的：额度只在**常规几轮全部走完**时才发，
	## 所以疾行单位 2 轮 → 打好第 2 轮 → 发第 3 轮 → 打完第 3 轮才眩晕，
	## 这正是店长举的例子（「已经有疾行则可以第三次攻击、第三次才眩晕」）。
	## ⚠️ 只认我方：敌方单位不该被这件道具加速。
	if p == null or p.owner != SIDE_SELF:
		return false
	# ⚠️ 还有剩余轮次 → 这一轮**不是**最后一轮，根本轮不到「额外那一轮」。
	# 少了这一句，疾行单位第 1 轮打完就会被塞进额外轮、第 2 轮就眩晕（R983 首版实测）。
	if p.acts_left > 1:
		return false
	if p.spring_extra_pending:
		p.spring_extra_pending = false
		p.spring_stun_next = true
		p.acts_left = 1
		p.acts_total += 1
		p.moved = false
		p.tapped = false
		_log("%s 的超级发条：额外行动一轮（之后眩晕 1 回合）" % p.card.card_name)
		action.emit("relic", {"id": SUPER_SPRING_ID,
				"text": "超级发条：「%s」额外行动一轮" % p.card.card_name})
		return true
	if p.spring_stun_next:
		p.spring_stun_next = false
		p.stun_left = 1
		_log("%s 的超级发条：额外行动结束 → 眩晕 1 回合" % p.card.card_name)
	return false


func _tap(p: Placement, reason:= "") -> void :


	# R381 漩涡 9186（R557 前是「行动结束后随机移动 1 格」，现已改为每回合伤害递增，
	# 挂在 _field_aura_tick；这里不再有行动后卷人逻辑）。
	_assemble_execute(p, _cell_of(p), "action_end")
	# R983 超级发条（6102）：**常规几轮全部走完**的那一刻才谈得上「额外那一轮」——
	# 位置必须在 `if p.acts_left > 1` **之前**：还有剩的轮次不算最后一轮，
	# 放在之后就会变成「每轮都多送一轮」。
	if _consume_spring_extra(p):
		return
	if p.acts_left > 1:
		p.acts_left -= 1
		p.tapped = false
		p.moved = false
		_log("%s 结束一轮行动，立即开始新的一轮（还剩 %d 轮）" % [
			p.card.card_name, p.acts_left])
		return
	p.tapped = true
	p.moved = false
	_log("%s 横置（%s）" % [p.card.card_name, reason] if reason != "" else "%s 横置 →" % p.card.card_name)
	var cell:= _cell_of(p)
	action.emit("tap", {"cell": cell, "card": p.card})


func _card_first_kill_growth(killer: Placement) -> void:
	## R393：这张卡「每场战斗首次击杀」的本局永久成长（赏金猎人 / 秃鹰）。
	## 数据驱动：卡面 `first_kill_power / first_kill_health`，不为卡名写分支。
	##   * 同一场战斗里同一卡 id 只结算一次（`_first_kill_growth_done`）；
	##   * 当前站场的那一张**立刻**跟着变强（复制副本再改，绝不污染卡库）；
	##   * 数值同时记进 `RunState.card_growth`，下一场 `build_deck()` 会烤进新副本，
	##     所以离场、阵亡、换层都保留。
	if killer == null or killer.card == null:
		return
	var c: CardData = killer.card
	var gain_power := maxi(0, c.first_kill_power)
	var gain_health := maxi(0, c.first_kill_health)
	if gain_power <= 0 and gain_health <= 0:
		return
	var key := str(c.id)
	if _first_kill_growth_done.has(key):
		return
	_first_kill_growth_done[key] = true
	if RunState.run_active:
		RunState.grow_card(c.id, gain_power, gain_health, 0)
	# 当前这张：换独立副本后抬基础数值（不写 atk_buff → 离场不会被还原掉）。
	var grown := CardData.from_dict(c.to_dict())
	grown.power += gain_power
	grown.health += gain_health
	killer.card = grown
	killer.health += gain_health
	_log("%s 本场首次击杀 → 本局永久 +%d 力量 / +%d 生命（现 %d/%d）" % [
		grown.card_name, gain_power, gain_health, grown.power, killer.health])
	action.emit("card_growth", {"cell": _cell_of(killer), "card": grown,
		"power": gain_power, "health": gain_health, "permanent": true})


func _spell_kill_damage_growth(card: CardData) -> void:
	## R393：猎杀（9205）每次击杀 → 本局永久伤害 +`per_kill_damage`。
	## 当前这张的 `value` 也立刻抬高（本场若被回收 / 复制，仍带新伤害）；
	## 账本写进 RunState，下一场生成牌库时自动接上。
	if card == null:
		return
	var inc := maxi(0, card.per_kill_damage)
	if inc <= 0:
		return
	card.value += inc
	# R702：`growth_damage` 是「卡面正文那块数字该长多少」的展示账 —— 之前只抬了 value，
	# 于是战斗中这张卡的面板还印着基础值（22），与实打实的 26 对不上。
	card.growth_damage += inc
	if RunState.run_active:
		RunState.grow_card(card.id, 0, 0, inc)
	_log("%s 击杀敌人 → 本局永久伤害 +%d（现 %d）" % [card.card_name, inc, card.value])
	action.emit("card_growth", {"card": card, "damage": inc, "permanent": true})


func _credit_kill(victim: Placement) -> void :
	## 击杀记功：把这次击杀算给「最后一下是谁打的」（last_hit_by）。
	## 鸭子骑士（9001）：每击杀一个敌方单位，攻击力 +KNIGHT_KILL_BUFF（永久累计）。
	if victim.last_hit_by == Vector2i(-1, -1):
		return
	var killer:= state.unit_at(victim.last_hit_by)
	if killer == null or killer.owner == victim.owner:
		return
	# R393：赏金猎人 / 秃鹰 —— 每场**首次**亲手击杀 → 本局永久成长。
	# 必须排在下面两条「击杀锻造」之前：那两条之后有骑士 trait 的 return，会漏掉新卡。
	_card_first_kill_growth(killer)
	# R150 赫菲斯托斯「亲手击杀 → 锻造量产型俄倪厄」；
	# R158 量产型赫菲斯托斯「量产锻造」走同一条通路（两个函数各自按 trait 判，
	# 互不干扰：Boss 看 forge_period > 0，量产型看「量产锻造」trait）。
	# ⚠️ 两条都必须排在骑士那条 `if not ... has(KNIGHT_TRAIT): return` **之前** ——
	#    那条一 return，击杀类效果就永远走不到。
	_mass_heph_kill_forge(killer)
	_heph_kill_forge(killer)
	if not killer.card.traits.has(KNIGHT_TRAIT):
		return
	killer.atk_buff += KNIGHT_KILL_BUFF
	_log("鸭子骑士击杀 %s → 攻击力 +%d（当前 %d）" % [
		victim.card.card_name, KNIGHT_KILL_BUFF, killer.effective_power()])
	action.emit("knight_grow", {"cell": victim.last_hit_by, "card": killer.card,
		"amount": KNIGHT_KILL_BUFF, "power": killer.effective_power()})


func configure_growth(cfg: Dictionary) -> void :
	## 关卡成长曲线（二层「低开高走」）：开局 0 层，之后每 period 个回合 +inc，最多 cap。
	## R123：**不再有「开局削减攻击力」的 debuff** —— 起始力量直接写在卡牌数据里。
	## cfg 为空 = 不启用。摆好敌方单位后调用；只对 SIDE_OPPONENT 生效。
	## cfg 字段：start_turn / period / inc / cap
	growth_cfg = cfg
	_growth_stacks = 0
	_sync_enemy_growth()


func _sync_enemy_growth() -> void :
	## 把「开局修正 + 已累计成长」写进每个敌方单位的 atk_growth。
	## 新上场的单位（死亡召唤等）也会拿到当前层数，保持同一条曲线。
	if growth_cfg.is_empty():
		return
	var inc:= int(growth_cfg.get("inc", 1))
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p.owner != SIDE_OPPONENT:
			continue
		p.atk_growth = _growth_stacks * inc


func _tick_enemy_growth() -> void :
	## 我方回合开始（turn_number 已 +1）时推进一层成长：
	## 从 start_turn 起，每 period 个回合 +inc，累计不超过 cap。层数变了才广播。
	if growth_cfg.is_empty():
		return
	var start_turn:= int(growth_cfg.get("start_turn", 1))
	var period:= maxi(1, int(growth_cfg.get("period", 1)))
	var inc:= int(growth_cfg.get("inc", 1))
	var cap:= int(growth_cfg.get("cap", 99))
	if turn_number < start_turn:
		return
	var want:= mini(((turn_number - start_turn) / period + 1) * inc, cap)
	if want == _growth_stacks:
		return
	_growth_stacks = want
	_sync_enemy_growth()
	var n:= 0
	for cell: Vector2i in state.board:
		if state.board[cell].owner == SIDE_OPPONENT:
			n += 1
	if n > 0:
		_log("关卡成长：第 %d 回合，敌方 %d 个单位攻击力 %+d" % [turn_number, n, want])
		action.emit("enemy_growth", {"stacks": want, "count": n})


func _action_growth_tick(side: String) -> void:
	## R161：行动力成长——每过 ACTION_GROWTH_PERIOD 个回合，行动次数 +1。
	## 只在「该方回合开始」调用一次；先 tick，再由 reset_units 把新行动数刷到 acts_left。
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p.owner != side or not p.card.traits.has(ACTION_GROWTH_TRAIT):
			continue
		p.action_growth_turns += 1
		if p.action_growth_turns >= ACTION_GROWTH_PERIOD:
			p.action_growth_turns = 0
			p.action_growth_extra += 1
			_log("行动力成长：%s 的「%s」行动次数 +1（现每回合 %d 次）" % [
					_zone_label(side), p.card.card_name, p.card.actions + p.action_growth_extra])
			action.emit("action_growth", {"cell": cell, "side": side, "extra": p.action_growth_extra})


func _haste_pick_tick(side: String) -> void:
	## R479 哈气（9024）：该方第 3 / 5 / 7 个回合开始时，给「现存（还在场上）生命最高、
	## 且还没有双动」的那一个己方单位**本回合**双动（R952b：由「永久」改成「持续 1 回合」）。
	## 原口径（R449）是「第 3 回合起**整方**每回合行动两次」；R479 收成单点授予：
	## 三个回合各挑一个 → 压力是一层层压上来的，而不是全体一起翻倍。
	## ⚠️ 必须在 `reset_units` **之前**调用 —— 那边按 `unit_actions` 重发行动轮数，
	##    晚一步就要等下一个回合才生效（用户口径是「这个回合就该双动」）。
	## ⚠️ 选人逻辑全在 `FieldState.haste_pick`（唯一口）。这里只管
	##    「有没有这张效果卡 / 是不是触发回合 / 打日志」，别在这里再写一遍排序。
	# R952b：先让**上一回合**授予的哈气双动到期 —— 必须早于 pick（本回合新给的不能被自己清掉）
	# 也早于 reset_units（清掉后 unit_actions 立刻回落到 1，本回合就只行动一次）。
	# 没有哈气这张卡的阵营也会走到这里（幂等，无成本）。
	state.haste_expire_tick(side)
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	if not _zone_has(zone, FieldState.HASTE_TRAIT):
		return
	if not state.haste_turn(side):
		return
	var turn_no := state.self_turn_no if side == SIDE_SELF else state.opp_turn_no
	var who := "我方" if side == SIDE_SELF else "敌方"
	var picked := state.haste_pick(side)
	if picked == null:
		_log("哈气：%s第 %d 回合没有可授予的单位（空场 / 全都已经双动 / 本回合已挑过），这次落空"
				% [who, turn_no])
		return
	_log("哈气：%s第 %d 回合 ——「%s」（生命 %d）获得双动（持续 1 回合）" % [
			who, turn_no, picked.card.card_name, picked.health])
	action.emit("haste_pick", {"side": side, "name": picked.card.card_name})


func _recycler_trigger(r: Placement, victim_power: int) -> void :
	## 「零件回收者」（8046，R96）的唯一结算口，由 `_destroy` 在 erase 之后调用。
	## R221：被销毁的卡必须是「素体以外」（`_destroy` 里已按 PROTO_ID 过滤），本口不再复核。
	if r == null or r.owner != SIDE_SELF or r.card.id != RECYCLER_ID:
		return
	r.upgrade_atk += victim_power
	if victim_power > 0:
		_log("零件回收者：回收 %d 力量（现 +%d 攻）" % [victim_power, r.upgrade_atk])
	else:
		# R208：被破坏的卡力量是 0（工事 / 被削到 0）→ 攻击力一点没变，
		# 别在战报里写「回收 0 力量」（用户口径：不该弹「+0 攻」）。
		_log("零件回收者：被破坏的卡没有力量，攻击力不变（现 +%d 攻）" % r.upgrade_atk)
	# 往手牌加一张「素体」（独立副本，与机械核心 6025 同口径）。
	# R299：手牌满 → 这张素体直接进弃牌区（不再「未加入」白丢）。
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(PROTO_ID)
	if proto != null:
		if _grant_to_hand(_new_own_card(proto), "零件回收者"):
			_log("零件回收者：手牌 +1 张「素体」")
	action.emit("recycler", {"cell": _cell_of(r), "power": victim_power, "side": SIDE_SELF})


func _fuse_linked_allies(host: Placement, refund_per_kill: int) -> Dictionary:
	## R583：「接通吸收」的**唯一结算口** —— R96 嵌合暴君 8047 与组合动作
	## `absorb_linked` 共用这一份，别各写一遍扫描（口径会漂移）。
	## 破坏所有与 host 接通的己方卡，把它们的力量/生命加到 host（永久，离场还原）。
	## 只认 SIDE_SELF、只己方、不含自己；连通判定走 `_component_of_cell()`。
	## 返回 {"absorbed", "atk", "hp", "refund"}；日志与 action 由调用方各自发。
	if host == null or host.owner != SIDE_SELF:
		return {"absorbed": 0, "atk": 0, "hp": 0, "refund": 0}
	var comp:= _component_of_cell(_cell_of(host))
	var targets: Array[Vector2i] = []
	for c: Vector2i in comp:
		if c == _cell_of(host):
			continue
		var u: Placement = state.unit_at(c)
		if u == null or u.owner != SIDE_SELF:
			continue
		targets.append(c)
	if targets.is_empty():
		return {"absorbed": 0, "atk": 0, "hp": 0, "refund": 0}
	var got_atk:= 0
	var got_hp:= 0
	var got_refund:= 0
	for c: Vector2i in targets:
		var u: Placement = state.unit_at(c)
		if u == null:
			continue
		got_atk += u.effective_power()
		got_hp += u.card.health
		_destroy(c)
		# R326：每破坏一个回复 1 费。破坏张数 = 真正走完 `_destroy` 的次数；
		# 组合产物传 0，回费是嵌合暴君专属，不跟着零件走。
		state.energy += refund_per_kill
		got_refund += refund_per_kill
	# 与 _upgrade_unit 同口径（离场由 _card_leaving_field 还原），
	# 故意不走 _upgrade_unit / 不调 _mimic_relay —— 这是专属吸收。
	host.upgrade_atk += got_atk
	host.upgrade_hp += got_hp
	host.card.health += got_hp
	host.health += got_hp
	return {"absorbed": targets.size(), "atk": got_atk, "hp": got_hp, "refund": got_refund}


func _chimera_fuse(tyrant: Placement) -> void :
	## 「嵌合暴君」（8047，R96）的入场效果，由 `play_from_hand` 在 place 之后调用。
	## R583：扫描/破坏/吸收改走公共口 `_fuse_linked_allies`，日志与 action 口径不变。
	if tyrant == null or tyrant.owner != SIDE_SELF or tyrant.card.id != CHIMERA_ID:
		return
	var got := _fuse_linked_allies(tyrant, CHIMERA_REFUND_PER_KILL)
	if int(got.get("absorbed", 0)) == 0:
		_log("嵌合暴君：周围没有己方卡可融合，未获得加成")
		action.emit("chimera", {"cell": _cell_of(tyrant), "absorbed": 0, "side": SIDE_SELF})
		return
	_log("嵌合暴君：融合 %d 张卡 → 力量 +%d、生命 +%d、回复 %d 费（现 %d 攻 / %d 血）" % [
			int(got.get("absorbed", 0)), int(got.get("atk", 0)), int(got.get("hp", 0)),
			int(got.get("refund", 0)), tyrant.effective_power(), tyrant.health])
	action.emit("chimera", {"cell": _cell_of(tyrant),
			"absorbed": int(got.get("absorbed", 0)), "atk": int(got.get("atk", 0)),
			"hp": int(got.get("hp", 0)), "refund": int(got.get("refund", 0)), "side": SIDE_SELF})


func _production_order(side: String) -> String :
	## 「生产订单」（8048，R96，机械之心 1 费普通技能）：往抽牌堆加两张改造过的「素体」。
	var repo := CardRepo.load_json()
	if repo == null:
		return "（没有卡库，无法生产）"
	var proto: CardData = repo.get_card(PROTO_ID)
	if proto == null:
		return "卡库缺少「素体」"
	var added:= 0
	for _i in 2:
		# ⚠️ 必须 from_dict 复制成新实例再烤改造：卡库里是共享实例，直接改会污染卡库。
		var up:= CardData.from_dict(proto.to_dict())
		# R120：改造奖励走**唯一口** —— 素体自己的 +1 生命也算上（1 攻 / 3+4+1=8 血；R522 基础血 1→3）。
		up.power += _upgrade_atk_gain(up, PROD_ORDER_ATK)
		up.health += _upgrade_hp_gain(up, PROD_ORDER_HP)
		up.upgrade_stacks += 1       # R209：产出的素体天生 1 层改造（抽到上场就带着）
		_deck_add_random(up)         # 加进抽牌堆（随机位置），本场之后抽到即改造版素体
		if side == SIDE_SELF:
			action.emit("deck_added", {"card": up, "side": side})
		added += 1
	_log("生产订单：卡组 +%d 张改造「素体」（各 +%d 攻 / +%d 血，永久）"
		% [added, PROD_ORDER_ATK, PROD_ORDER_HP])
	action.emit("prod_order", {"count": added, "atk": PROD_ORDER_ATK,
		"hp": PROD_ORDER_HP, "side": side})
	if added > 0:
		_inspire_tick()   # R300 激发：一次产出多张改造素体 → 只算一次
	return "卡组 +%d 张改造素体" % added


func _is_upgraded(p: Placement) -> bool :
	## 「被改造」统一判定（R97「拆解」用）：覆盖三种来源 ——
	## 「升级」技能（升级层数 upgrade_stacks + 攻/血）、「改造工厂」场地（只攻/血）、
	## 「自我修复」（加成 upgrade_hp）。只要任意一项非零即视为已改造。
	if p == null:
		return false
	return p.upgrade_stacks > 0 or p.upgrade_atk != 0 or p.upgrade_hp != 0


func _demolish(target: Vector2i, side: String) -> String :
	## 「拆解」（8049，R97，机械之心 1 费稀有技能）：破坏自己一个己方盟友/工事，
	## 回复 3 费，手牌 +1「素体」；若目标被改造，额外手牌 +1「升级」8027。
	## 破坏走唯一破坏口 `_destroy` → 自然联动「零件回收者」8046。
	var p: Placement = state.unit_at(target)
	if p == null:
		return "拆解：目标格子上没有单位"
	if p.owner != SIDE_SELF or (p.card.kind != "盟友" and not p.card.is_fort()):
		return "拆解：只能拆解自己的盟友或工事"
	var was_upgraded:= _is_upgraded(p)
	# 先记力量用于日志（_destroy 后单位已离场）。
	var victim_name:= p.card.card_name
	_destroy(target)        # 唯一破坏口：联动回收者 / 离场即消失 / 进弃牌区 等全部一致
	# 回复费用（与契约签订者 / 奥秘精通同口径：不污染 self_energy_spent，允许当回合超额）。
	state.energy += DEMOLISH_REFUND
	# 手牌 +1「素体」（独立副本，与机械核心 6025 / 零件回收者同口径）。
	var got_proto:= 0
	var repo := CardRepo.load_json()
	var proto: CardData = repo.get_card(PROTO_ID) if repo != null else null
	# R299：手牌满 → 素体 / 升级直接进弃牌区；产出张数照算（日志说清给了什么）。
	if proto != null:
		_grant_to_hand(_new_own_card(proto), "拆解")
		got_proto += 1
	var got_upg:= 0
	if was_upgraded:
		var up_repo := CardRepo.load_json()
		var up_proto: CardData = up_repo.get_card(DEMOLISH_UPGRADE_BONUS) if up_repo != null else null
		if up_proto != null:
			_grant_to_hand(CardData.from_dict(up_proto.to_dict()), "拆解")
			got_upg += 1
	_log("拆解：破坏了%s（%s），回复 %d 费，产出 %d 素体%s"
		% [victim_name, "已改造" if was_upgraded else "未改造", DEMOLISH_REFUND,
			got_proto, ("，额外 +%d 升级" % got_upg) if was_upgraded else ""])
	action.emit("demolish", {"cell": target, "upgraded": was_upgraded,
		"refund": DEMOLISH_REFUND, "got_proto": got_proto, "got_upg": got_upg,
		"side": side})
	return "拆解：破坏%s，回复 %d 费%s" % [victim_name, DEMOLISH_REFUND,
		("，额外获得升级" if was_upgraded else "")]


func has_pending_death_effects() -> bool:
	## R360：还有死亡效果没结算 —— 界面据此锁操作 / 让 AI 等一拍。
	return not _death_effects.is_empty()


func pending_card_effects() -> int:
	## R472：还有几个「会加卡」的死亡效果没结算（0 = 胜负判定可以照常进行）。
	## 界面 / 测试都读这一个口，别去碰 `_death_card_pending`。
	return _death_card_pending


func _queue_death_effect(cell: Vector2i, fn: Callable, adds_cards := false) -> void:
	## R360：死亡效果入队。`defer_death_effects == false` 时等同于「立刻执行」——
	## 单元测试与回放走的都是这条，断言时序一点没变。
	## R472：`adds_cards = true` 的效果（召唤 / 加手卡）会**推迟胜利判定**，
	## 见 `_death_card_pending` 与 `_check_game_over()`。
	if not defer_death_effects:
		fn.call()
		return
	if adds_cards:
		_death_card_pending += 1
	if not _death_effects.has(cell):
		_death_effects[cell] = []
	(_death_effects[cell] as Array).append({"fn": fn, "adds": adds_cards})


func flush_death_effects(cell: Vector2i) -> void :
	## R360：这一格的击破演出到点了 → 把攒着的死亡效果按入队顺序结算。
	## 只取本格：同帧多处死亡，各等各的演出。
	if not _death_effects.has(cell):
		return
	var queue: Array = _death_effects[cell]
	_death_effects.erase(cell)
	# R472：**先**把「还在等着的加卡效果」计数放掉，再跑队列 ——
	# 这样召唤失败（周围没空位、半场满了）时，这一格跑完的 `_check_game_over()`
	# 会立刻照常宣布胜利，不会因为计数没放而卡住一局。
	for e: Dictionary in queue:
		if bool(e.get("adds", false)):
			_death_card_pending = maxi(0, _death_card_pending - 1)
	for e: Dictionary in queue:
		(e["fn"] as Callable).call()


func flush_all_death_effects() -> void :
	## R360：兜底口 —— 界面上的闹钟丢了（动画被打断 / 定时器被清空）就一次跑完，
	## 绝不让「待结算」把玩家操作永久锁死。带次数上限：死亡互相引爆时不会在这里打转。
	var guard:= 0
	while not _death_effects.is_empty() and guard < 128:
		flush_death_effects(_death_effects.keys()[0] as Vector2i)
		guard += 1


func _destroy(cell: Vector2i) -> void :
	if not state.board.has(cell):
		return
	var p: Placement = state.board[cell]
	# R96：零件回收者触发预判 —— 在 erase 之前抓同连通块的回收者与被销毁卡的力量。
	# R221：被销毁的是「素体」（8025）→ 不触发（卡面「素体以外」）。
	var _rec_power:= p.effective_power() if (p != null) else 0
	var _rec_victim_ok:= false
	var _rec_list: Array[Placement] = []
	if p != null and p.owner == SIDE_SELF \
			and (p.card.kind == "盟友" or p.card.is_fort()) \
			and p.card.id != PROTO_ID:
		_rec_victim_ok = true
		for rc in _component_of_cell(cell):
			var ru: Placement = state.unit_at(rc)
			if ru != null and ru != p and ru.card.id == RECYCLER_ID \
					and ru.owner == SIDE_SELF:
				_rec_list.append(ru)
	state.board.erase(cell)
	_credit_kill(p)
	# R383 骑士剑（6053）：「战斗内第一次击杀一个敌人」→ 己方全体 +1 力量 / 技能 +1。
	# ⚠️ 判据只能是「被破坏的是敌方单位」—— 技能 / 陷阱 / 效果击杀都**不写
	#    `last_hit_by`**（只有单位普攻写），拿 `_credit_kill` 那套判会漏掉大半击杀。
	if p.owner != SIDE_SELF:
		_knight_sword_on_kill(p)
		# R525 叛逃机械：同伴阵亡 → 剩下两只变强（唯一分派口，见 `_defector_ally_died`）
		_defector_ally_died(p)
	# R307 思想钢印（6036）：每场战斗**第一个**被破坏的我方单位不会死 —— 回手卡。
	# ⚠️ 带「次元」/ 衍生物 / 离场消失的单位**不救**：它们本来就该消失（救回来会破坏语义）。
	if p.owner == SIDE_SELF and self_relics.has(STEEL_STAMP_RELIC_ID) \
			and not _steel_stamp_used \
			and not p.card.has_affix(AFFIX_DIMENSION) \
			and not p.card.traits.has(EGG_VANISH_TRAIT) \
			and not p.card.is_ephemeral:
		_steel_stamp_used = true
		state.hand.append(p.card)
		_log("思想钢印：%s 被破坏 → 回到手卡（本场第一次）" % p.card.card_name)
		action.emit("self_heal", {"healed": 0, "hp": state.hp_self})
		_funeral_tick(p.card.card_name)   # R327：救回手卡也算「被破坏」
		_three_bots_tick(p)   # R534：被思想钢印救回也算「被破坏」
		return
	if p.owner == SIDE_SELF:
		# R227：带「次元」字段的**单位**同样离场即消失（此前只有「离场消失」trait 会走这条；
		# 现在字段本身也算数 —— 卡面写的是「离开战场后消失，不会进入弃牌区」）。
		if p.card.traits.has(EGG_VANISH_TRAIT) or p.card.has_affix(AFFIX_DIMENSION) \
				or p.wanted_dimension:
			state.void_count += 1   # R140：消耗区计数（场上次元单位被击破）
			state.void_cards.append(p.card)
			_log("%s 被击破，移出场外（离场即消失，不进弃牌区）" % p.card.card_name)
		elif p.card.is_ephemeral:
			# 野兔 9032 的**复制**（R82）：**场上这段也消失**，不进弃牌区、不洗回牌库。
			# 判据是 `is_ephemeral`（衍生物标记）而**不是** trait「自我复制」——
			# 卡库里的原卡也带那个 trait，它被打死时应该照常进弃牌区。
			state.void_count += 1   # R140：消耗区计数（场上衍生物被击破）
			state.void_cards.append(p.card)
			_log("%s（复制）被击破，移出场外（消失，不进弃牌区）" % p.card.card_name)
		elif p.card.id == ICE_WALL_ID:
			state.void_count += 1   # R140：消耗区计数（冰墙不进弃牌区）
			state.void_cards.append(p.card)
			_log("%s 被击破，移出场外（冰墙不进弃牌区）" % p.card.card_name)
		elif p.card.id == CARGO_ID:
			# R200：货物被破坏 → **从卡组中删除**（场上这份 void 不进弃牌区）。
			state.void_count += 1
			state.void_cards.append(p.card)
			if RunState.remove_card(CARGO_ID):
				_log("货物被破坏，从卡组中删除（卡组内货物剩余 %d）"
						% RunState.cargo_count())
			else:
				_log("货物被破坏（卡组内已无货物可删）")
		elif p.card.id == LYNX_ID:

			var back := _new_own_card(p.card)
			back.cost = 1
			if state.hand_full():
				_log("%s 被击破，返回手牌被手牌上限挡下 → 进弃牌区（1 费）"
					%p.card.card_name)
				state.discard.append(back)
			else:
				_log("%s 被击破，返回手牌（变为 1 费）" % p.card.card_name)
				state.hand.append(back)
		elif _legacy_try_return(p):
			pass   # R528 传承记忆：已回手卡（日志与减费都在里面记）
		elif self_relics.has(TOP_HAT_RELIC_ID) and (p.card.kind == "盟友" or p.card.is_fort()):
			# R829「这是礼帽」6087：己方盟友 / 工事死亡 → 洗回抽牌库 + 本局费用 -2 + 获得次元。
			# ⚠️ 带次元的卡在第一个分支已被「离场即消失」接走，走不到这里 —— 所以每张卡
			#    只会被礼帽救一次（救回来就带次元，下次死亡真消失），不会无限洗回。
			var hat_back := _own_card(_card_leaving_field(p))
			if hat_back == null:
				_log("礼帽：%s 被击破 → 洗回失败（卡为空）" % p.card.card_name)
			else:
				state.card_discount[hat_back] = int(state.card_discount.get(hat_back, 0)) + TOP_HAT_DISCOUNT
				hat_back.add_affix(AFFIX_DIMENSION)
				_deck_add_random(hat_back)
				_log("%s 被击破，洗回抽牌库（本局费用 -%d，获得次元）" % [p.card.card_name, TOP_HAT_DISCOUNT])
				action.emit("relic", {"id": TOP_HAT_RELIC_ID, "text": "%s 洗回抽牌库" % p.card.card_name})
		else:
			# 进弃牌区的是「离场还原后」那张卡：栅栏修复术的加血只在场上有效（R67）。
			# action.emit 里的 card 仍用场上那张（玩家看到的就是它），只有交出去的卡被还原。
			_log("%s 被击破，进弃牌区" % p.card.card_name)
			state.discard.append(_card_leaving_field(p))
	else:

		_log("%s 被击破，移出场外" % p.card.card_name)
	action.emit("destroy", {"cell": cell, "card": p.card, "placement": p})

	# R969 鸭之暗面（9124）：**击破即胜** —— R969 原写成「死亡时敌人获得胜利」（玩家判负），
	# R992 翻正。只认**敌方**那张 —— 同名卡若落到我方，死掉不该白送一场胜利。
	# ⚠️ 同步判，**不能**挪进 `_settle_death()`（那段要等击破演出）：胜负不该被演出拖后。
	if p.card.id == DUCK_DARKSIDE_ID and p.owner == SIDE_OPPONENT and not over:
		_finish("胜利", "击破鸭之暗面")

	# R360：死亡这一批**不在这一帧结算** —— 界面此刻还停在击破演出上（卡要留
	# `DESTROY_HOLD_MS` 才抹掉，幽灵淡出还要 800ms）。同步跑就会出现
	# 「辅助刃先回手 / 送葬先抽牌，而场上那张卡还站着」的时序倒错。
	# 现在统一入队，由 battle_scene 在那张卡的击破演出到点时调 `flush_death_effects(cell)`。
	# ⚠️ 入队顺序 = 原来的执行顺序；`defer_death_effects == false`（测试 / 回放）立即执行。
	_queue_death_effect(cell,
			_settle_death.bind(cell, p, _rec_victim_ok, _rec_power, _rec_list),
			_death_adds_cards(p))


func _death_adds_cards(p: Placement) -> bool:
	## R472：这张卡死掉之后，会不会**往场上 / 手卡里加东西**？
	## 只有这一类要抢在胜利判定之前结算 —— 因为它们可能把「清场」这个条件重新弄成不成立
	##（骷髅 / 龙裔 / 罐子召唤、母舰补造、幽灵与生命循环加手卡）。
	## 伤害类死亡（食尸鬼 9036 扣 HP、机械 9131 群伤、爆炎鸭爆炸）**故意不算**：
	## 它们不改场上张数，早结算晚结算都不影响胜负，没必要为它们推迟结算。
	if p == null or p.card == null:
		return false
	if p.life_cycle or p.blade_gift:      # 生命循环 / 辅助刃：加一张手卡
		return true
	if p.guard_last_word:                 # R663 森林守护：死亡抽一张卡（会「加卡」）
		return true
	match p.card.id:
		GOLDEN_EGG_ID:                       # R856：发史诗卡 + 补一枚新蛋 + 挪投手
			return true
		WYVERN_ID, LICH_ID, SKELETON_SUMMON_ID, GHOST_ID:

			return true
	# 母舰 9208：敌方友方被破坏 → 旁边补造一份复制（`_mothership_on_ally_death`）。
	if p.owner == SIDE_OPPONENT and p.card.id != MOTHERSHIP_ID 			and _cell_of_unit(MOTHERSHIP_ID) != Vector2i(-1, -1):
		return true
	return false


func _settle_death(cell: Vector2i, p: Placement, rec_ok: bool, rec_power: int,
		rec_list: Array) -> void :
	## R360：一个单位被破坏之后的**全部**触发 —— 爆炎鸭爆炸 / 死亡 / 胜负判定 /
	## 零件回收者 / 三个光环重算 / 送葬抽牌。顺序与 R327 时完全一致，
	## 只是从 `_destroy()` 尾部搬到这里，好让界面决定「什么时候才跑」。
	## ⚠️ 别把「进弃牌区 / 离场摘字段」搬进来：那部分仍在 `_destroy()` 里同步做
	##    （它们在 emit 之前，玩家看不到，也不该等动画）。
	if p.card.id == BLAZE_DUCK_ID:
		_death_blast(cell, BLAZE_DUCK_DAMAGE, p.card)
	_deathrattle(cell, p)
	# R451 母舰 9208：场上每个友方单位被破坏 → 旁边补一份复制 + 自身生命 -10。
	# 挂在 `_settle_death()` 里（= 死亡那一批），所以「击破演出演完才结算」的口径一致。
	_mothership_on_ally_death(p)
	_check_game_over()
	# R96：零件回收者 —— 被销毁的是己方「素体以外」盟友/工事时，连通块内的回收者回收其力量 + 手牌加素体。
	if rec_ok:
		for _r: Placement in rec_list:
			_recycler_trigger(_r, rec_power)
	# R111 暗影领主：场上少了一个单位 → 重算（死的是暗杀者时鸭之暗面立刻掉 3 力 1 速）。
	_refresh_dark_lord(p.owner)
	# R152 赫卡同克瑞斯：场上单位数变了 → 孤军判定重算（塔被拆 → 立刻狂暴）。
	_refresh_hecaton(p.owner)
	# R969 量产型赫利俄斯：盟友被打光 → 当场自毁（不等下个回合开始）。
	_lonely_mass_helios(p.owner)
	# R271 谟涅摩叙涅：场上少了一张（可能是它自己）→ 光环立刻重算。
	_refresh_mnemosyne()
	# R327 送葬：放在**所有**离场结算之后 —— 先炸（死亡/回收/光环重算）再抽牌，
	# 抽到的牌不会插进死亡动画中间。判据只看「己方效果区有没有这张」。
	_funeral_tick(p.card.card_name)
	_three_bots_tick(p)   # R534


func _funeral_tick(source_name: String) -> void :
	## R327 送葬（9175）：场上每有一个单位被破坏 → **抽 1 张卡**。
	## ⚠️ 只认己方效果区（`state.effects`），敌方效果区即使有同名卡也不给玩家抽。
	## ⚠️ 多张不叠加 → 用 `_zone_has`（有没有）而不是 `_trait_copies`（有几张）。
	## 抽卡一律走 `_draw_many` 唯一口：手牌满时会 burn 进弃牌区并播动画，不会静静吞掉。
	if not _zone_has(state.effects, FUNERAL_TRAIT):
		return
	var got:= _draw_many(FUNERAL_DRAW)
	if got > 0:
		_log("送葬：%s 被破坏 → 抽 %d 张卡" % [source_name, got])
	else:
		_log("送葬：%s 被破坏 → 牌库与弃牌区都空，抽不到牌" % source_name)
	action.emit("funeral", {"name": source_name, "drawn": got})


func _three_bots_tick(p: Placement) -> void :
	## R534 三个机器人（6060）：每有 **3 个己方盟友** 被破坏 → 抽 1 张卡。
	## ⚠️ 只认 `kind == "盟友"` —— 工事（木栅栏 / 冰墙 / 货物）被拆不算，
	##    否则拆一堵墙就能喂满计数，与卡面「己方盟友」不符。
	## ⚠️ 计数**每场战斗重新开始**（一个 GameEngine = 一场，`start_game()` 归零）。
	## 抽卡走 `_draw_many` 唯一口：手牌满时会 burn 进弃牌区，不会静静吞掉。
	if not RunState.has_relic(THREE_BOTS_RELIC_ID):
		return
	if p == null or p.owner != SIDE_SELF or p.card.kind != "盟友":
		return
	_three_bots_destroyed += 1
	if _three_bots_destroyed < THREE_BOTS_NEED:
		_log("三个机器人：己方盟友被破坏 %d / %d"
				% [_three_bots_destroyed, THREE_BOTS_NEED])
		return
	_three_bots_destroyed = 0
	var got:= _draw_many(1)
	if got > 0:
		_log("三个机器人：%s 是第 3 个被破坏的己方盟友 → 抽 1 张卡" % p.card.card_name)
	else:
		_log("三个机器人：%s 被破坏 → 牌库与弃牌区都空，抽不到牌" % p.card.card_name)
	action.emit("three_bots", {"name": p.card.card_name, "drawn": got})





func _move_bfs(start: Vector2i, side: String, freed:= Vector2i(-1, -1), 
		speed_override:= -1, phasing_override:= -1) -> Dictionary:



	var p_self:= state.unit_at(start)
	# R937 喷气机甲（9296）：先看起点上这张卡是不是「只能走直线、但能多走一格」的那种。
	# 判定读起点单位 —— 起点是空格（绕行 / 二次推进）时按普通单位处理，与 phasing 同口径。
	var jet:= (p_self != null and p_self.card != null
			and p_self.card.traits.has(JET_MECH_TRAIT))
	# 穿行（R111 鸭之暗面）：移动可以**经过**被占用的格子，但不允许停在上面（落点由 move_path 拦）。
	# 自动判定读起点上的单位；两次行动绕行时起点是空格，所以由调用方显式传 phasing_override。
	var phasing:= phasing_override
	if phasing < 0:
		phasing = 1 if (p_self != null and p_self.card.traits.has(PHASE_TRAIT)) else 0
	var speed:= speed_override
	if speed < 0:
		if p_self == null or p_self.card.is_fort():
			return {}
		speed = p_self.effective_speed()
		if self_relics.has(HEAVY_DUCK_RELIC_ID) and p_self.owner != SIDE_SELF and speed > 1:
			speed = 1
	# R937 喷气机甲：卡面速 1，但「移动 1 格后可以再向同一方向移动 1 格」→ 实际可用 2 步。
	# 加成放在这里（而不是 `effective_speed()`）—— 卡面上的移速仍是 1，多出来的是「行动方式」；
	# 放在出口会让徽标显示 2，与卡面对不上。
	if jet:
		speed += JET_EXTRA_STEPS
	var banned_row:= forbidden_row_for(side)
	var parent:= {}
	var dist:= {start: 0}
	# R937 喷气机甲专用：每个节点「这一步是往哪个方向走的」，用来锁死同一条直线。
	var heading:= {}
	var queue: Array = [start]
	while not queue.is_empty():
		var cur: Vector2i = queue.pop_front()
		if dist[cur] >= speed:
			continue
		for d in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
			# R937 喷气机甲：第一步落定之后**只留同一个方向** —— 卡面是「再向同一个方向移动
			# 一格」，不是「走两格随便拐弯」。拐弯的路线连 parent 都不进，落点自然也绿不了。
			if jet and dist[cur] > 0 and heading.get(cur, Vector2i.ZERO) != d:
				continue
			var nxt: Vector2i = cur + d
			if nxt.x < 0 or nxt.x >= FieldState.BOARD_ROWS\
			or nxt.y < 0 or nxt.y >= FieldState.BOARD_COLS:
				continue
			# R839 大蒜：封锁格「不可使用」—— 不能停留、也**不能穿过**。
			# 排在穿行分支之前：穿行只让「被占格」可路过，封锁格是硬墙。
			if state.is_cell_sealed(nxt):
				continue
			if phasing == 1:
				# 穿行：被占格可**路过**（照样记 dist/parent 让 BFS 继续），落点合法性另判
				if dist.has(nxt):
					continue
			elif dist.has(nxt) or (state.board.has(nxt) and nxt != freed):
				continue
			dist[nxt] = dist[cur] + 1
			if jet:
				heading[nxt] = d if dist[cur] == 0 else heading[cur]
			if nxt.x == banned_row:
				continue
			parent[nxt] = cur
			queue.append(nxt)
	return parent


func move_path(src: Vector2i, dst: Vector2i, side: String) -> Array[Vector2i]:


	var par:= _move_bfs(src, side)
	# R111 穿行：BFS 允许「穿过」被占格（于是它们也在 parent 里）——
	# 但**落点**必须是空格，统一在这里拦。
	if state.board.has(dst) and dst != src:
		return []
	if not par.has(dst):
		return []
	var path: Array[Vector2i] = [dst]
	var cur: Vector2i = dst
	while cur != src:
		cur = par[cur]
		path.push_front(cur)
	return path


func _reachable(cell: Vector2i, side: String) -> Array[Vector2i]:
	# R467 枭熊（带「跳跃」trait）：**全图任意空格 + 原地**都是落点 —— 不看移动速度、
	# 不看阻挡（与闪现同一个语义，只是落点还包含自己那一格 = 原地起跳）。
	var leaper:= state.unit_at(cell)
	if leaper != null and is_leaper(leaper) and leaper.owner == side:
		return leap_cells(cell, side)
	var result: Array[Vector2i] = []
	for c: Vector2i in _move_bfs(cell, side).keys():
		# 穿行会把「路过的被占格」也记进来 —— 那不是合法落点，要剔除。
		if state.board.has(c) and c != cell:
			continue
		result.append(c)
	return result


func _reachable_with(start: Vector2i, freed: Vector2i, side: String, 
		speed_override:= -1, phasing:= -1) -> Array[Vector2i]:


	var result: Array[Vector2i] = []
	for c: Vector2i in _move_bfs(start, side, freed, speed_override, phasing).keys():
		if state.board.has(c) and c != start:
			continue
		result.append(c)
	return result


func _rally_active(side: String) -> bool:
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	for c: CardData in zone:
		if c.traits.has(RALLY_TRAIT):
			return true
	return false


func attack_distance(from: Vector2i, to: Vector2i, side: String, card: CardData) -> int:


	if card == null or not _rally_active(side):
		return manhattan(from, to)
	# 群起攻之（R689 店长口径）：**接通的己方单位可以拿与它接通的其他己方单位的位置发起攻击**。
	# * 「接通」= `_component_of_cell()` 的四方向连通（隔敌也算连通，与充电装置 / 护盾生成器同源）；
	# * 只认**己方**格子 —— 分量里隔着敌人时，那个敌方格子不能当发射点；
	# * 取分量内所有己方格子到目标的**最短**曼哈顿距离：任一个接通位置够得着就算够得着；
	# * 自身格子也在分量里，所以结果恒 ≤ manhattan(from, to)，孤立单位行为与没有本卡一致；
	# * R689 起**不再要求卡面自带「接通」trait**：旧口径只对 8041/8042/8043 三张机械之心生效，
	#   而本卡是森林精魄的，实际永远够不着人（用户实测口径反过来）。
	var best:= manhattan(from, to)
	for c: Vector2i in _component_of_cell(from):
		var q: Placement = state.unit_at(c)
		if q == null or q.owner != side:
			continue
		best = mini(best, manhattan(c, to))
	return best


func eff_range(cell: Vector2i, c: CardData) -> int:
	## 攻击距离（R150）：卡面射程 + **只在场上有效**的加成（赫菲斯托斯的锻造成长）。
	## ⚠️ 统一走这个口 —— 直接读 `card.attack_range` 会漏掉场上加成，于是
	##    「AI 以为够得着、UI 说够不着」（或反过来）就有了温床。
	var p:= state.unit_at(cell)
	if p != null and p.card == c:
		return p.effective_range()
	return 0 if c == null else c.attack_range


func attack_targets(cell: Vector2i, side:= "", card: CardData = null) -> Array[Vector2i]:
	var s:= side
	var c:= card
	if s == "" or c == null:
		var p:= state.unit_at(cell)
		if p == null:
			return []
		if s == "":
			s = p.owner
		if c == null:
			c = p.card
	var result: Array[Vector2i] = []
	for other: Vector2i in state.board:
		var q: Placement = state.board[other]
		if q.owner != s and attack_distance(cell, other, s, c) <= eff_range(cell, c):
			result.append(other)
	return result


func hp_targets(cell: Vector2i, side:= SIDE_SELF, card: CardData = null) -> Array[Vector2i]:
	# R111 鸭子暗杀者：被动生效期间**不能攻击对方 HP** → 候选恒为空。
	# 放在这个唯一口上 = UI 的候选高亮与 AI 的目标选择**同时**被拦，不会各漏一处。
	var _hp_guard:= state.unit_at(cell)
	if _hp_guard != null and _assassin_passive(_hp_guard):
		return []




	var c:= card
	if c == null:
		var p:= state.unit_at(cell)
		if p == null:
			return []
		c = p.card
	var row:= back_row(SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF)
	var result: Array[Vector2i] = []
	for col in FieldState.BOARD_COLS:
		var t:= Vector2i(row, col)
		if state.board.has(t):
			continue
		if attack_distance(cell, t, side, c) <= eff_range(cell, c):
			result.append(t)
	return result


func move(src: Vector2i, dst: Vector2i, side:= SIDE_SELF, blink:= false) -> void :
	if _assemble_busy():
		return
	var lp:= state.unit_at(src)
	# R467：枭熊的「移动」一律是跳跃 —— 走 `_leap()` 那条唯一的门，界面上点绿格、
	# AI 推进、联机回放全都自动同口径（落点含原地，`dst == src` 就是原地起跳）。
	if lp != null and lp.owner == side and is_leaper(lp):
		_leap(src, dst, side)
		return
	var p:= state.unit_at(src)
	if p == null or p.owner != side:
		_log("%s 上没有我方卡" % src)
		return
	if p.tapped:
		_log("%s 已横置，本回合不能移动" % p.card.card_name)
		return
	if p.rooted > 0:
		_log("%s 被禁足，本回合不能移动" % p.card.card_name)
		return
	if p.moved:
		# R462：**界面不再走这条路** —— 移动完之后只剩「攻击 / 结束这一轮」两件事，
		# 想再走一格得先结束这一轮（点其他地方 / 右键），新一轮再走。
		# 这条留给 AI 的侧移连招，语义与「结束这一轮再走」等价：都是让掉这一轮的
		# 攻击权、换一次移动。
		if p.acts_left > 1 and not p.card.is_fort() and p.effective_speed() > 0:
			p.acts_left -= 1
			p.tapped = false
			p.moved = false
			_log("%s 消耗一次行动继续移动（还剩 %d 次行动）" % [
				p.card.card_name, p.acts_left])
		else:
			_log("%s 本回合已移动过，不能再移动" % p.card.card_name)
			return
	if p.card.is_fort():
		_log("工事不能移动")
		return
	var path: Array[Vector2i] = []
	if blink:
		# R111 鸭子暗杀者：消耗一次行动**闪现**到任意空格 ——
		# 不看移动速度、不看路径阻挡，只要求「落点是空格 + 不在对方后排行」。
		if dst == src:
			return
		if state.board.has(dst):
			_log("闪现落点 %s 已有单位" % dst)
			return
		if state.is_cell_sealed(dst):
			_log("闪现落点 %s 被大蒜封着（不可使用）" % dst)
			return
		if not unit_slot_allowed(dst, side):
			_log("不能移动到对方后排")
			return
		path.append(src)
		path.append(dst)
	else:
		if not unit_slot_allowed(dst, side):
			_log("不能移动到对方后排")
			return
		path = move_path(src, dst, side)
		if path.is_empty():
			_log("不能移动到 %s（超出移动速度或被阻挡）" % dst)
			return
	state.move_unit(src, dst)
	p.moved = true
	p.did_move = true
	_log("%s 移动 %s → %s" % [p.card.card_name, src, dst])
	action.emit("move", {"src": src, "dst": dst, "card": p.card,
		"side": side, "path": path})
	# R1020 / R1021：投手移动**带着蛋一起走** —— 现在由 `FieldState.move_unit()` 的位移回调
	# 统一处理（`_on_unit_moved()` → `_egg_follow_pitcher()`）。店长口径是「**任何**位移都带着
	# 面前的蛋」，逐条在调用点加必然漏（击退 / 换位 / 河豚 / 拉人 …），所以收敛到写盘唯一口。
	# 这里不再单独调一次：一次位移只该有一次跟随；重复调用虽然幂等（`want == egg_cell` 直接
	# return），但会把「谁负责跟蛋」变成两处，日后改口径必然只改一处、漏一处。
	if p.health <= 0:
		return
	# 火墙术（9084）：移动路径上「进入过」燃烧的横行 → 被灼烧（不分敌我）
	_fire_wall_pass(path)
	if p.health <= 0:
		return
	# R663：陷阱按「移动路径进入过的格子」结算（敌方单位专属），排在火墙之后。
	_trap_path_check(path, side)
	if p.health <= 0:
		return
	# R797 河豚：被弹回去之后，单位已经不在 `dst` 上了 —— 下面「移动后有没有攻击目标」
	# 必须按**实际落点**算，否则会出现「人站在 2 排、却能打 3 排旁边那个」的幽灵攻击
	# （`attack()` 自己会按真位置再判一次，于是 AI 白转一圈、单位还留着行动权）。
	var landed := _cell_of(p)
	if landed != Vector2i(-1, -1) and landed != dst:
		dst = landed

	if attack_targets(dst, side, p.card).is_empty()\
	and hp_targets(dst, side, p.card).is_empty():
		_tap(p, "移动后无攻击目标，放弃攻击")


# ══════════════════════════════════════════════════════════════════════
#  R467：枭熊 —— 跳跃 / 落地重击
# ══════════════════════════════════════════════════════════════════════

func is_leaper(p: Placement) -> bool:
	## 能不能「跳」（唯一判据）。带「跳跃」trait 的单位，行动方式被整条替换掉。
	return p != null and p.card != null and p.card.traits.has(OWLBEAR_LEAP_TRAIT)


func leap_cells(cell: Vector2i, side: String) -> Array[Vector2i]:
	## 跳跃落点（唯一口）：**原地 + 全图任意空格**，只排除「对方后排行」——
	## 那一行是直击 HP 的落点行，单位站上去等于拿对方血条当垫脚石（`unit_slot_allowed`）。
	## 顺序固定为「原地 → 行优先 → 列优先」，AI 的平手判定与回放都靠它保持确定性。
	var out: Array[Vector2i] = [cell]
	for r in FieldState.BOARD_ROWS:
		for c in FieldState.BOARD_COLS:
			var t:= Vector2i(r, c)
			if t == cell:
				continue
			if state.board.has(t):
				continue
			if state.is_cell_sealed(t):
				continue      # R839 大蒜：跳跃也进不去封锁格
			if not unit_slot_allowed(t, side):
				continue
			out.append(t)
	return out


func _slam_cells(dst: Vector2i, side: String) -> Array[Vector2i]:
	## 落地重击覆盖到的格子 = 落点**上下左右**四格里的**敌方**单位。
	## 「距离 1」按引擎自己的距离尺（`manhattan`，程 1 就是正交邻格）——
	## 与本作「射程 1 = 四邻」一致，不另立一套切比雪夫尺。
	var out: Array[Vector2i] = []
	for d: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
		var c:= dst + d
		if c.x < 0 or c.x >= FieldState.BOARD_ROWS:
			continue
		if c.y < 0 or c.y >= FieldState.BOARD_COLS:
			continue
		var q:= state.unit_at(c)
		if q == null or q.owner == side:
			continue
		out.append(c)
	return out


func _has_trample(p: Placement) -> bool:
	## 「践踏」判定口（跃击专用）：自带「践踏」trait，或 —— 关卡效果卡 9212 在场时，
	## 枭熊**掉到一半生命或以下**就获得践踏（卡面原话「半血以下」）。
	## 半血以上那一条（受伤 -1）在 `_unit_damage_taken()` / `preview_hit_damage()`，
	## 这里只管「溢出伤害传不传」。
	if p == null or p.card == null:
		return false
	if p.card.traits.has(TRAMPLE_TRAIT):
		return true
	if p.card.traits.has(OWLBEAR_TRAIT) \
			and _zone_has(state.enemy_effects, OWLBEAR_INSTINCT_TRAIT) \
			and p.health * 2 <= p.card.health:
		return true
	return false


func _leap(src: Vector2i, dst: Vector2i, side: String) -> void:
	## 跳跃（枭熊的唯一行动）：
	##   ① 落点校验（原地 / 任意空格，后排 HP 行由 `unit_slot_allowed` 拦）；
	##   ② dst != src 才真的位移（场地卡 / 火墙照旧按「移动经过」结算 —— 跃过它们也算经过）；
	##   ③ 落地重击（`_owlbear_slam`）；
	##   ④ 横置（跃击就是这一轮的全部行动，不能接着普攻 —— 卡面「不能进行常规攻击」）。
	var p:= state.unit_at(src)
	if p == null or p.owner != side:
		_log("%s 上没有我方卡" % src)
		return
	if p.tapped:
		_log("%s 已横置，本回合不能跳跃" % p.card.card_name)
		return
	if p.rooted > 0:
		_log("%s 被禁足，本回合不能跳跃" % p.card.card_name)
		return
	if p.moved:
		_log("%s 本回合已经行动过一轮" % p.card.card_name)
		return
	if not unit_slot_allowed(dst, side):
		_log("不能跳到对方后排")
		return
	if dst != src and state.board.has(dst):
		_log("跳跃落点 %s 已有单位" % dst)
		return
	if dst != src and state.is_cell_sealed(dst):
		# R990 大蒜：`leap_cells()` 已排除封锁格，这一刀守的是绕过候选表的直接调用
		#（回放 / 工具 / 以后新加的效果）。
		_log("跳跃落点 %s 被大蒜封着（不可使用）" % dst)
		return
	var path: Array[Vector2i] = [src, dst]
	if dst != src:
		state.move_unit(src, dst)
		p.moved = true
		p.did_move = true
	action.emit("move", {"src": src, "dst": dst, "card": p.card,
			"side": side, "path": path})
	if dst == src:
		_log("%s 原地起跳（落地重击）" % p.card.card_name)
	else:
		_log("%s 跃向 %s" % [p.card.card_name, dst])
		# R663：跳跃只有落点一格算「踩到」（path=[起点, 落点]，起点是站着不是经过）。
		_trap_path_check(path, side)
		if p.health <= 0:
			return
		# R797 河豚：跳过去被弹回起点 → 落地重击按「实际落地的那一格」算。
		var leap_landed := _cell_of(p)
		if leap_landed != Vector2i(-1, -1):
			dst = leap_landed
		_fire_wall_pass(path)
		if p.health <= 0:
			return
	_owlbear_slam(p, dst)
	if p.health <= 0 or over:
		return
	if not p.tapped:
		_tap(p, "跳跃落地")


func _owlbear_slam(p: Placement, dst: Vector2i) -> void:
	## 落地重击：落点四邻的敌方单位各吃一次「等同于它力量」的伤害。
	## 口径与普通攻击一致（`effective_power + 回合/光环加成`，且**按攻击类**结算 ——
	## 卡面写的就是「等同于力量的伤害」，不该被「技能伤害减半 / 技能抗性」白吃一层）。
	## 践踏（半血以下，见 `_has_trample`）：砸死的那个单位，溢出伤害沿**同列**继续传，
	## 与践踏溢出同一条路（`_rockfall_overflow`）—— 那条链原本没有攻击者，而这里**有**
	## （击杀记功要记给枭熊，鸭子骑士那类「击杀成长」才认得出是谁干的）。
	var power:= p.effective_power() + _turn_dmg_bonus(p.owner) + _ally_dmg_bonus(p.card, p.owner)
	var cells:= _slam_cells(dst, p.owner)
	action.emit("owlbear_slam", {"cell": dst, "cells": cells, "amount": power,
			"card": p.card, "side": p.owner})
	if cells.is_empty():
		_log("%s 落地重击：周围没有敌方单位（践踏不触发）" % p.card.card_name)
		return
	var trample:= _has_trample(p)
	_hit_land = dst
	var seq:= 0
	for c: Vector2i in cells:
		var q:= state.unit_at(c)
		if q == null:
			continue
		var hp_before:= q.health
		var dmg:= _hit_unit(q, power, "跃击", true, true, seq, -1, dst)
		seq += 1
		_log("%s 落地重击 %s：-%d 生命（剩 %d）" % [
				p.card.card_name, q.card.card_name, dmg, q.health])
		if q.health > 0:
			continue
		# R469：超负荷单位负数存活 → 不践踏（它没死，脚下没被砸开）。
		if not _reap(c):
			continue
		if not trample:
			continue
		var overflow:= dmg - maxi(hp_before, 0)
		if overflow <= 0:
			continue
		var res: Array = _rockfall_overflow(c, q.owner, overflow, "践踏", dst)
		var left:= int(res[0])
		if left <= 0:
			continue
		var pierced:= str(res[1])
		if pierced == "":
			pierced = q.card.card_name
		_log("枭熊践踏：%d 点打穿整列 → 漏到 %s HP" % [
				left, "敌方" if q.owner == SIDE_OPPONENT else "我方"])
		_damage_player(q.owner, left, "践踏")
		action.emit("trample", {"side": q.owner, "amount": _last_hp_damage,
				"dst": c, "atk_name": p.card.card_name, "def_name": pierced})
	_hit_land = Vector2i(-1, -1)
	_destroy_dead()


func _owlbear_enter(p: Placement, x: int) -> void:
	## 传说卡「枭熊」9213：**X 费单位**（与流星雨的 X 费技能不同，这是第一张 X 费盟友）。
	## 费用在 `play_from_hand` 里已经按「全部剩余费用」扣掉 → 这里把 X **快照**成力量 / 生命，
	## 之后本场战斗不再变化（卡面「落地时记录，本场不再变化」）。
	## X 为 0（空手打出）：力量 0、生命 0 → 一落地就倒（用户口径「0 费打出立即死亡」）。
	var hp:= x * OWLBEAR_HP_PER_X
	p.card.power = x
	p.card.health = hp
	p.health = hp
	_log("枭熊落地：X=%d → 力量 %d / 生命 %d" % [x, x, hp])
	action.emit("owlbear_enter", {"cell": _cell_of(p), "card": p.card,
			"x": x, "power": x, "health": hp})
	if x <= 0:
		# ⚠️ 这里**只记日志**，不 `_destroy` —— 销毁放在 `play_from_hand` 的收尾：
		# 入场钩子（疾风之力 / 道具加成 / 印记）拿到的应该是一个「刚落地」的单位，
		# 提前销毁会让它们对着一个已经不在 board 上的 Placement 干活（`_cell_of` = -1）。
		_log("枭熊：X 为 0，一落地就倒下了")


func _has_active_ability(card: CardData) -> bool:
	## R589：「主动发动」从「熊专属」升级成**通用扳机** —— 组合产物的上半扳机选了 `active`，
	## 产物就自带这条能力，效果由它上/下半的动作表决定（可能是回复、也可能是伤害 / 抽牌）。
	## 判据只有这一处：战斗页的徽标、点击、按 F 全部经 `can_activate()`，不另写白名单。
	##   · 组合产物：`assemble.trigger == "active"`；
	##   · 熊 8004 本体：卡库原生卡没有 assemble 段，仍按 trait「回春」认（老口径不变）。
	if card == null:
		return false
	# ⚠️ 组合产物**只看 assemble**：属性槽是熊时 `build()` 会把「回春」trait 一起克隆过来
	# （R588 记的那个继承坑），这里若放行 trait，产物会凭空多出一次主动发动。
	if not card.assemble.is_empty():
		return str(card.assemble.get("trigger", "")) == "active"
	return card.traits.has(BEAR_TRAIT)


func can_activate(cell: Vector2i, side:= SIDE_SELF) -> bool:
	## 主动发动：该单位尚未行动完（未横置）、具备主动能力，且这次在场还没发动过 → 可发动。
	var p:= state.unit_at(cell)
	if p == null or p.owner != side or p.tapped:
		return false
	if not _has_active_ability(p.card):
		return false
	return not p.ability_used


func activate(cell: Vector2i, side:= SIDE_SELF) -> bool:
	## 主动发动：花掉这次行动（之后横置），每单位在场只能发动一次 ——
	## 与 `AssembleRules.TRIGGER_RULES["active"]` 印在产物卡面上的规则句是**同一条口径**。
	var p:= state.unit_at(cell)
	if not can_activate(cell, side):
		return false
	p.ability_used = true
	var before:= p.health
	if p.card.assemble.is_empty():
		# 熊 8004 本体：卡库原生卡没有 assemble 段，走它自己的回春数值。
		p.health = mini(p.card.health, p.health + BEAR_HEAL)
		var gained:= p.health - before
		_log("%s 发动回春：回复 %d 点生命（当前 %d）" % [p.card.card_name, gained, p.health])
		action.emit("bear_heal", {"cell": cell, "amount": gained, "side": side,
				"name": p.card.card_name})
	else:
		# R589：组合产物 —— 上/下半动作全部由 `_assemble_execute` 那一套循环结算。
		# 不在这里重写第二份：重写必然和组合页上的文案漂移。
		_assemble_execute(p, cell, "active")
		action.emit("assemble_active", {"cell": cell, "side": side,
				"name": p.card.card_name, "amount": p.health - before})
	_tap(p, "主动发动")
	return true



















# ══════════════════════════════════════════════════════════════════════════
#  R503：标记（9224）—— 暗影刺客的伤害增幅场地
# ══════════════════════════════════════════════════════════════════════════
# 用户口径（R562 定稿）：0 费场地，**全场同时只存在一个**；此格上的敌人**受到伤害 +1**，
#   该数值**固定、不随回合成长**（R503 那档「每回合 +1」已删）；**换格子后仍是 1**；
#   「致命」把它**改为** +50%。
# 三条实现决定：
#   ① 存在性只认 `FieldState.mark_cell()`（扫 field_effects 找 9224），不另存坐标表；
#   ② 数值存在 `FieldState.mark_bonus`，写入只走 `_place_mark()`（先摘旧、再放新）；
#      它现在恒等于 `MARK_BASE_BONUS`，保留变量只为「旧存档兼容 + 数值单一出口」，
#      所以别指望它再涨 —— 想改档位就改 `MARK_BASE_BONUS`。
#   ③ 加伤挂在 `_unit_damage_taken()`（受击唯一口）+ `preview_hit_damage()`（只读镜像），
#      于是普攻 / 技能 / 多格 / 死亡 / 反伤全都吃，拖牌预览与实打永远一致。

func _place_mark(cell: Vector2i, side: String, why := "") -> void :
	## 标记的**唯一写入口**（R503 / R562）。
	##   * **同一格**再标一次 → **不刷新**（用户口径）：数值原样保留，场地也不摘掉重放，直接返回；
	##   * **换格子**（含从无到有） → 先摘旧格的、再放新的，数值回到 MARK_BASE_BONUS（唯一那一档）。
	## ⚠️ 别在别处直接 `state.set_field(标记卡)`：那样数值不会重置、也不会摘掉旧标记。
	var tag := why if why != "" else "标记"
	var old_cell := state.mark_cell()
	if old_cell == cell:
		# 同一格再标一次 = 不刷新：数值不动，场地也不摘了重放（免得中间空一帧、还多一次飘字）
		if state.mark_bonus <= 0:
			state.mark_bonus = MARK_BASE_BONUS  # 兜底：异常态别留一个 +0 的空标记
		_log("%s：%s 原本就有标记，数值保持 +%d 不重置" % [tag, cell, state.mark_bonus])
		action.emit("mark", {"cell": cell, "side": side, "bonus": state.mark_bonus,
			"moved": false, "from": old_cell, "refreshed": false})
		return
	if old_cell != Vector2i(-1, -1):
		state.clear_field(old_cell)
	var proto: CardData = CardRepo.load_json().get_card(MARK_ID)
	if proto == null:
		push_error("标记卡 9224 不在卡库里")
		return
	state.set_field(proto, cell, side)
	state.mark_bonus = MARK_BASE_BONUS
	_log("%s：标记落在 %s（此格上的敌人受到伤害 +%d）" % [tag, cell, state.mark_bonus])
	action.emit("mark", {"cell": cell, "side": side, "bonus": state.mark_bonus,
		"moved": old_cell != Vector2i(-1, -1) and old_cell != cell, "from": old_cell})


func _on_mark(p: Placement) -> bool:
	## 这个单位是不是**站在标记格上**（R503）。不看敌我 —— 敌我判断在 `_is_marked_enemy()`。
	if p == null or not state.has_mark():
		return false
	return _cell_of(p) == state.mark_cell()


func _is_marked_enemy(p: Placement) -> bool:
	## 站在标记格上的**敌人**（相对标记的主人）。自己人站在自家标记上不吃这份加伤。
	if not _on_mark(p):
		return false
	var owner_side := str(state.field_owner.get(state.mark_cell(), SIDE_SELF))
	return p.owner != owner_side


func _mark_clamp(side: String) -> void :
	## 标记数值的**归一口**（R562，取代 R503 的 `_mark_tick` 成长）。
	## 口径变化：标记**不再按回合增长** —— 全场只有最初那一档 +`MARK_BASE_BONUS`。
	## 这个每回合的调用只为一件事：**旧存档**里残留的 >1 数值（成长时代存下的）
	## 在下一个我方回合被钳回 +1；否则读档后还会继续吃旧档那份高加伤。
	if side != SIDE_SELF or not state.has_mark():
		return
	if state.mark_bonus == MARK_BASE_BONUS:
		return
	_log("标记：数值 %d → %d（不再按回合成长，回到最初那一档）" % [
		state.mark_bonus, MARK_BASE_BONUS])
	state.mark_bonus = MARK_BASE_BONUS


func _fear_incarnate_tick(p: Placement, dmg: int) -> void :
	## 恐惧化身（9230，R504）：**对被标记的敌人造成伤害时**，该敌人本回合力量 -1。
	## 「可叠加」= 效果区几张就 -几（`_zone_count()`），与致命 9226 的 `_zone_has()` 相对。
	## 调用点 = 两个扣血落地口（`_hit_unit` 的 `p.health -= dmg` / `_op_deal_damage` 的
	## `p.health -= amount2`）—— 与侦察塔光环同一条纪律：漏一处就等于少一半伤害来源。
	## ⚠️ 只认**我方回合**里落地的伤害：敌方拿自己的 AOE 砸到被标记的自己人时不算「你打的」。
	if current_side != SIDE_SELF or dmg <= 0 or p == null or p.health <= 0:
		return
	if not _is_marked_enemy(p):
		return
	var n := _zone_count(state.effects, FEAR_INCARNATE_TRAIT)
	if n <= 0:
		return
	var add := FEAR_INCARNATE_DEBUFF * n
	p.atk_debuff += add
	p.debuff_stage = 1     # 立即生效（与威慑 / 敲晕同源：所属方回合结束时清除）
	_log("恐惧化身：%s 本回合力量 -%d（效果区 %d 张，当前 %d）" % [
		p.card.card_name, add, n, p.effective_power()])
	action.emit("fear_incarnate", {"cell": _cell_of(p), "card": p.card,
		"debuff": add, "stacks": n, "power": p.effective_power()})


func _omen_tick(side: String) -> void :
	## 噩兆（9231，R504）：**自己回合结束时**，处于标记格的敌人受到 4 点伤害（每张各一份）。
	## 只在 `SIDE_SELF` 的回合结束结算 —— 卡面写的是「自己回合」，敌方回合不该再疼一次。
	if side != SIDE_SELF:
		return
	var n := _zone_count(state.effects, OMEN_TRAIT)
	if n <= 0:
		return
	var cell := state.mark_cell()
	if cell == Vector2i(-1, -1):
		return
	var p := state.unit_at(cell)
	if p == null or p.owner == SIDE_SELF or p.health <= 0:
		return          # 标记格上没有敌人（或是自家单位）→ 这一回合空过
	var total := OMEN_DMG * n
	_log("噩兆：%s 站在标记格上，受到 %d 点伤害" % [p.card.card_name, total])
	_hit_unit(p, total, "噩兆")


func _fear_harvest_tick(p: Placement, dmg: int) -> void :
	## 恐惧收割（9234，R505）：**同一我方回合内**，对被标记的目标累计到第 `FEAR_HARVEST_NEED`
	## 次伤害后，从抽牌库 / 弃牌区把一张「恐惧收割」加入手卡（费用 -1，离手恢复原价）。
	## ⚠️ 三条硬口径：
	##   ① 只认 `SIDE_SELF` 的回合（与恐惧化身 / 噩兆同源）—— 敌方用自己的 AOE 砸到自己人
	##      不算「你打的」；
	##   ② `_harvest_off` 期间不计数 = 这张卡**自己**那一下除外；
	##   ③ 只在这一回合**第 3 次**给一张（`==`）：后面第 4、5 次不再重复发，
	##      否则一次 AOE 连打就能把手卡塞满。
	## 打死了也算（击杀那一下仍然是「造成伤害」）—— 所以这里**不判 `p.health > 0`。
	if current_side != SIDE_SELF or _harvest_off or dmg <= 0 or p == null:
		return
	if not _is_marked_enemy(p):
		return
	state.harvest_hits += 1
	_log("恐惧收割：本回合第 %d/%d 次打中被标记的目标（%s）" % [
		state.harvest_hits, FEAR_HARVEST_NEED, p.card.card_name])
	action.emit("harvest_hit", {"cell": _cell_of(p), "card": p.card,
		"count": state.harvest_hits, "need": FEAR_HARVEST_NEED})
	if state.harvest_hits == FEAR_HARVEST_NEED:
		_grant_fear_harvest()


func _grant_fear_harvest() -> void :
	## 恐惧收割（9234，R505）的**唯一发牌口**：抽牌库优先、弃牌区兜底，各取**最上面**一张。
	##   * 「抽牌库或弃牌区」→ 先扫 `state.deck`（从尾往前 = 与 `draw()` 的 `pop_back` 同向），
	##     抽牌库里没有才动 `state.discard`；
	##   * 手牌满 → **什么都不做**（牌留在原处）。不能像抽牌那样烧进弃牌区 ——
	##     那等于把玩家攒的这张卡白白扔掉；
	##   * 两处都没有 → 只记日志（这张卡可能已经全在手里 / 已打出）。
	## 减费走 `state.hand_cost_delta`（手卡内 -1，打出 / 弃掉自动恢复原价）。
	if state.hand_full():
		_log("恐惧收割：手牌已满 → 这一张先留在原处")
		return
	var got: CardData = null
	var from := ""
	for i in range(state.deck.size() - 1, -1, -1):
		var d: CardData = state.deck[i]
		if d != null and d.id == FEAR_HARVEST_ID:
			got = d
			state.deck.remove_at(i)
			from = "抽牌库"
			break
	if got == null:
		for i in range(state.discard.size() - 1, -1, -1):
			var d2: CardData = state.discard[i]
			if d2 != null and d2.id == FEAR_HARVEST_ID:
				got = d2
				state.discard.remove_at(i)
				from = "弃牌区"
				break
	if got == null:
		_log("恐惧收割：抽牌库与弃牌区都没有这张卡了")
		return
	# 实例纪律：牌库 / 弃牌区里可能是共享库实例，进手卡必须是独立副本
	# （与 `draw()` 的 `own_copy` 判据一致，否则减费会串到别的同名卡上）。
	if not got.own_copy:
		got = CardData.from_dict(got.to_dict())
		got.own_copy = true
	state.hand.append(got)
	state.hand_cost_delta[got] = int(state.hand_cost_delta.get(got, 0)) \
			+ FEAR_HARVEST_HAND_DISCOUNT
	_log("恐惧收割：本回合第 %d 次 → 从%s取一张加入手卡，手卡内费用 -%d（当前 %d）" % [
		FEAR_HARVEST_NEED, from, FEAR_HARVEST_HAND_DISCOUNT, cost_of(got)])
	action.emit("harvest_ready", {"card": got, "from": from,
		"cost": cost_of(got), "hand": state.hand.size()})


func _auto_mark_if_none(why: String, any_cell := false) -> void :
	## 「若场上没有标记，随机放一个标记」—— 致命 9226 / 恐惧化身 9230 共用唯一写入口。
	## R581 拆成两种候选口径（**恐惧化身那一路一字未改**）：
	##   * any_cell = true（致命）：卡面「随机标记一个格子」→ 候选是整块棋盘，
	##     只排除**己方 HP 行** `back_row(SIDE_SELF)`（= forbidden_row_for(敌方)，
	##     敌方单位的移动禁区，标在那儿永远没人踩得到）。不要求格上有敌人。
	##     ⚠️ 这条限定**不写进卡面文本**，只落在引擎判据里。
	##   * any_cell = false（恐惧化身）：卡面「随机标记一个敌人所在的位置」→ 只收活敌人格，
	##     空场（一个敌人都没有）什么都不做，别偷偷标个空格让玩家白赚回合。
	if state.has_mark():
		_log("%s：场上已有标记，不再随机标记" % why)
		return
	var cells: Array[Vector2i] = []
	if any_cell:
		var self_hp_row: int = back_row(SIDE_SELF)
		# ⚠️ `state.board` 只存「有单位的格子」，不是整块棋盘 —— 空场时它是空的。
		# 致命要的是「随机一个格子」，所以按 BOARD_ROWS × BOARD_COLS 全盘铺开。
		for r in FieldState.BOARD_ROWS:
			if r == self_hp_row:
				continue
			for c in FieldState.BOARD_COLS:
				cells.append(Vector2i(r, c))
	else:
		for cell: Vector2i in state.board:
			var q: Placement = state.unit_at(cell)
			if q != null and q.owner == SIDE_OPPONENT and q.health > 0:
				cells.append(cell)
	if cells.is_empty():
		if any_cell:
			_log("%s：没有可标记的格子 → 不标记" % why)
		else:
			_log("%s：场上没有敌人 → 不标记" % why)
		return
	cells.sort()   # 固定顺序：同种子 / 回放一致
	var pick: Vector2i = cells[rng.randi_range(0, cells.size() - 1)]
	_place_mark(pick, SIDE_SELF, why)


func _brawl(side: String, card: CardData) -> String:
	## R473 乱打 9215：对**随机 BRAWL_TARGETS 个敌人**各造成 BRAWL_DMG 点伤害。
	## 三条落地细节（与激发 8077 的「随机两个」同口径）：
	##   * 抽取走 `rng`（回放必须一致）；同一轮内**不重复**抽同一个目标；
	##   * 伤害走 `_op_deal_damage()`：护盾 / 减伤 / 光环 / 技能加成与其它单目标技能同源；
	##   * 只打**场上的敌方单位**，不直击敌方 HP（没有单位时落空）。
	var foe: String = SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var pool: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var u: Placement = state.board[cell]
		if u != null and u.owner == foe and u.health > 0:
			pool.append(cell)
	if pool.is_empty():
		_log("乱打：场上没有敌方单位，效果落空")
		return "场上没有敌人，乱打落空"
	pool.sort()   # 固定顺序：同种子 / 回放一致
	var dmg:= _spell_dmg(side, BRAWL_DMG, card)
	var n:= mini(BRAWL_TARGETS, pool.size())
	var hits:= 0
	for _i in n:
		var idx:= rng.randi_range(0, pool.size() - 1)
		var cell: Vector2i = pool[idx]
		pool.remove_at(idx)
		var u2: Placement = state.board.get(cell, null)
		if u2 == null or u2.health <= 0:
			continue
		_op_deal_damage(side, dmg, cell)
		hits += 1
	_log("乱打：随机 %d 个敌人各受 %d 点伤害" % [hits, dmg])
	return "乱打：%d 个敌人各受 %d 点伤害" % [hits, dmg]


func _flying_kick(side: String, target, card: CardData) -> String:
	## R473 飞踢 9216：单目标技能 + 践踏。
	## 「践踏」在这里的定义与 R225 攻击践踏 / R248 落石践踏完全同源：
	## **击杀时溢出的伤害不丢弃**，沿同一列朝目标方后排继续传递
	## —— 直接复用 `_rockfall_overflow()`，不另写一条溢出链。
	## ⚠️ 溢出量按**纸面伤害 - 目标剩余生命**算：`_op_deal_damage()` 返回的是描述串，
	##    拿不到实扣值；有减伤（石肤等）时这一笔会比严格值略大，与 R225「溢出不丢弃」
	##    的口径一致，不留另一套算法。
	var p: Placement = _target_placement(side, target)
	if p == null:
		_log("飞踢：没有目标")
		return "（没有目标）"
	var foe: String = SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var cell:= _cell_of(p)
	var hp_before:= p.health
	var total:= _spell_dmg(side, FLYING_KICK_DMG, card)
	var msg:= _op_deal_damage(side, total, target)
	# 没打死 → 践踏不触发（它就是「击杀时」的效果）
	if _target_placement(side, target) != null:
		return msg
	if cell.x < 0:
		return "%s；目标被击破" % msg
	var carry:= maxi(0, total - maxi(hp_before, 0))
	if carry <= 0:
		_log("飞踢：%s，没有溢出（目标剩余生命 >= 伤害）" % msg)
		return "%s；目标被击破" % msg
	_log("飞踢：%s，溢出 %d 点沿同列传递" % [msg, carry])
	var res: Array = _rockfall_overflow(cell, foe, carry, "飞踢")
	var left:= int(res[0])
	if left > 0:
		var pierced:= str(res[1])
		if pierced == "":
			pierced = "空列"
		_log("飞踢践踏：%d 点打穿整列 → 漏到 %s HP" % [
				left, "敌方" if foe == SIDE_OPPONENT else "我方"])
		_damage_player(foe, left, "飞踢践踏")
		action.emit("trample", {"side": foe, "amount": _last_hp_damage,
				"dst": cell, "atk_name": "飞踢", "def_name": pierced})
	_destroy_dead()
	return "%s；溢出的 %d 点沿同列继续" % [msg, carry]


func _foe_cells(side: String) -> Array[Vector2i]:
	## R826：当前棋盘上**敌方存活单位**所在的格子（按格排序，回放 / 同种子逐帧一致）。
	## 音符卡的 AOE（Re / Sol / Si / Mi）都从这里取，与激光扫射同口径（不直击敌方 HP）。
	var foe := SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var out: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var u: Placement = state.board[cell]
		if u != null and u.owner == foe and u.health > 0:
			out.append(cell)
	out.sort()
	return out


func _note_cards() -> Array[CardData]:
	## R826：卡库里所有带 trait「音符」的卡（当前 Do~Si 七张）。
	## 音乐盒与 Re 的「另一张随机音符」都从这份名单取 —— 判据只有 trait 一处，不写死 id。
	var repo := CardRepo.load_json()
	var out: Array[CardData] = []
	for c: CardData in repo.all_cards():
		if c != null and c.traits.has(NOTE_TRAIT):
			out.append(c)
	return out


func _random_note_except(exclude_id: int) -> CardData:
	## R826：抽一张「另一张」随机音符（Re 9278 用）—— 排除本卡 id。走引擎 rng → 回放一致。
	var pool: Array[CardData] = []
	for c: CardData in _note_cards():
		if c.id != exclude_id:
			pool.append(c)
	if pool.is_empty():
		return null
	return pool[rng.randi() % pool.size()]


func _random_note_card() -> CardData:
	## R872：随机一张音符卡（邂逅 / 即兴演奏共用）。判据只认 trait「音符」——
	## 与音乐盒 6086 / Re 的「另一张随机音符」同一份名单（`_note_cards()`），不写死 id。
	## 走引擎 `rng` → 同种子同结果、回放可复现。
	var pool: Array[CardData] = _note_cards()
	if pool.is_empty():
		return null
	return pool[rng.randi() % pool.size()]


func _other_class_ally_pool() -> Array[CardData]:
	## R872 邂逅：**其他职业的盟友**候选池。
	## 池子走 `reward_pool()`（隐藏职业 / event_only / 本局禁卡一并筛掉），再用
	## `_other_class_card()` 判「有明确职业归属且不是玩家当前职业」——
	## 与猴爪 / 懊悔 / 呼唤同一个判据，公用卡（class 留空）不算「其他职业」。
	var repo := CardRepo.load_json()
	var pool: Array[CardData] = []
	for c: CardData in repo.reward_pool():
		if c.kind == "盟友" and _other_class_card(c):
			pool.append(c)
	return pool


func _encounter_card(side: String) -> String:
	## 邂逅（9286，R872，吟游诗人 1 费稀有技能）：
	##   2 张随机「音符」+ 2 张随机其他职业盟友 → **卡组**（跨战斗，`RunState.add_card`）。
	## * 卡面写「加入卡组」→ 按 zh_canonical 的分区口径走完整卡组；本场抽牌库不掺，
	##   下一场战斗才抽得到，所以**不**发 `deck_added`（那个事件是「进抽牌库」的动画）。
	## * 音符是 rarity 5 的隐藏卡：这是唯一把她们永久塞进卡组的通道。
	## * 抽不满（卡池被清空 / 卡库缺音符）时有几张给几张，日志里写清是哪种缺。
	var note_total: int = ENCOUNTER_NOTES
	var ally_total: int = ENCOUNTER_ALLIES
	if side != SIDE_SELF:
		# 敌方没有真实卡组（只有抽象计数 `opp_deck_count`）→ 只推进计数，与余音同口径。
		state.opp_deck_count += note_total + ally_total
		_log("邂逅（敌方）：敌方牌库 +%d 张" % (note_total + ally_total))
		return "将 %d 张卡加入卡组" % (note_total + ally_total)
	var got_notes: Array[String] = []
	for _i in note_total:
		var nc := _random_note_card()
		if nc == null:
			break
		RunState.add_card(nc.id)
		got_notes.append(nc.card_name)
	var got_allies: Array[String] = []
	var apool := _other_class_ally_pool()
	for _i in ally_total:
		if apool.is_empty():
			break
		var ac: CardData = apool[rng.randi() % apool.size()]
		RunState.add_card(ac.id)
		got_allies.append(ac.card_name)
	var added: int = got_notes.size() + got_allies.size()
	_log("邂逅：卡组 +%d 张（音符：%s；其他职业盟友：%s）" % [
			added,
			"、".join(got_notes) if not got_notes.is_empty() else "无",
			"、".join(got_allies) if not got_allies.is_empty() else "无"])
	action.emit("encounter", {"notes": got_notes, "allies": got_allies, "total": added})
	if added <= 0:
		return "卡库里摇不出音符 / 其他职业盟友，效果落空"
	return "卡组 +%d 张（%d 张音符 + %d 张其他职业盟友）" % [
			added, got_notes.size(), got_allies.size()]


func _improvisation(side: String) -> String:
	## 即兴演奏（9287，R872，吟游诗人 2 费史诗技能）：
	##   使用时先塞 1 张随机「音符」进手牌，再把「接下来两个回合开始各塞一张」记进 `_improv_left`。
	## * 连打两张（蓄力 / 双发）→ 额度叠加，各算各的两个回合，不互相吞掉。
	## * 手牌满 → `_grant_to_hand` 通用口径（进弃牌区，不蒸发）；额度照样记着，
	##   因为「回合开始再加两张」那部分还没结算。
	## * 加牌**不加费** —— 音符自己带「+2 费 + 抽 2 张」，费用收益全在音符那张卡上。
	if side != SIDE_SELF:
		_log("即兴演奏（敌方）：敌方没有手牌体系，效果落空")
		return "即兴演奏：效果落空"
	var note := _random_note_card()
	var landed := false
	var nm := ""
	if note != null:
		var copy := _new_own_card(note)
		nm = copy.card_name
		landed = _grant_to_hand(copy, "即兴演奏")
	_improv_left += IMPROV_TURNS
	action.emit("improvisation", {"card": note, "to_hand": landed, "left": _improv_left,
			"side": side, "turn": turn_number})
	if note == null:
		_log("即兴演奏：卡库里没有音符卡，本次加牌落空（延后 %d 个回合的额度仍记着）" % IMPROV_TURNS)
		return "卡库里没有音符卡；接下来 %d 个回合开始时再试" % IMPROV_TURNS
	_log("即兴演奏：%s「%s」；接下来 %d 个回合开始各塞一张音符" % [
			"手卡加入" if landed else "手牌已满 → 进弃牌区", nm, IMPROV_TURNS])
	return "「%s」%s；接下来 %d 个回合开始时各加入一张音符" % [
			nm, "加入手卡" if landed else "进弃牌区", IMPROV_TURNS]


func _grand_chorus(side: String) -> String:
	## 大合唱（9298，R959，吟游诗人 5 费史诗技能）：
	##   ① 结算那一刻的**所有手卡**消失（进消耗区 —— 本场对战移除）；
	##   ② 按消失的张数，各塞一张随机**其他职业盟友**进手卡，这些卡**本场**费用为 0。
	## * 顺序是硬约束：**先数、再清、最后发** —— 反过来数出来的就是 0 张。
	## * 手卡本来就空（0 张）→ 没有可消失的，也就不补牌（卡面「同等张数」的字面口径）。
	##   这 5 费确实白付，所以日志与结算文案都要说清，别让玩家当成 bug。
	## * 换来的卡走 `_grant_to_hand` 唯一口；清空之后手牌上限天然装得下 gone_n 张
	##   （`HAND_LIMIT` 10 ≥ gone_n），所以不会出现「满手改投弃牌区」那半边 —— 仍按通用口写，
	##   不另开一条塞手牌的旁路。
	## * 归零走 `state.hand_free`（判据带 `state.hand.has(card)`）→ 离手自动恢复原价。
	if side != SIDE_SELF:
		_log("大合唱（敌方）：敌方没有手牌体系，效果落空")
		return "大合唱：效果落空"
	var gone_n := 0
	var gone_names: Array[String] = []
	for c: CardData in state.hand:
		if c == null:
			continue
		state.void_count += 1
		state.void_cards.append(c)
		gone_names.append(c.card_name)
		gone_n += 1
	state.hand.clear()
	_log("大合唱：手卡 %d 张全部消失（本场对战移除）%s" % [
			gone_n, "" if gone_names.is_empty() else "：" + "、".join(gone_names)])
	if gone_n <= 0:
		action.emit("grand_chorus", {"gone": 0, "cards": [], "landed": 0})
		return "手牌是空的，没有可消失的卡（也不补牌）"
	var gifts := _roll_other_class_allies(gone_n)
	if gifts.is_empty():
		_log("大合唱：卡池里摇不出其他职业盟友 → %d 张消失了却换不回来" % gone_n)
		action.emit("grand_chorus", {"gone": gone_n, "cards": [], "landed": 0})
		return "手卡 %d 张消失；卡池里没有可换的其他职业盟友" % gone_n
	var got_names: Array[String] = []
	var landed := 0
	for g: CardData in gifts:
		got_names.append(g.card_name)
		if _grant_to_hand(g, "大合唱"):
			state.hand_free[g] = true
			landed += 1
	_log("大合唱：%d 张加入手卡，其费用本局为 0（%s）" % [landed, "、".join(got_names)])
	action.emit("grand_chorus", {"gone": gone_n, "cards": gifts, "landed": landed})
	return "手卡 %d 张消失；%d 张其他职业盟友加入手卡，其费用本局为 0" % [gone_n, landed]


func _improv_tick() -> void:
	## R872 即兴演奏：**每个我方回合开始**结算一次，`_improv_left` 归零即停。
	## 挂点与 `_claw_tick()` 同一排（抽牌之后）—— 手牌状态稳定，满手改投弃牌区
	## 与「抽到但手牌满」完全同一条口径。
	## 读档 / 重开：引擎实例即一场战斗，`start_game` 会把 `_improv_left` 归零，
	## 所以不存在「上一场欠下的额度漏到这一场」。
	if _improv_left <= 0:
		return
	_improv_left -= 1
	var note := _random_note_card()
	if note == null:
		_log("即兴演奏：卡库里没有音符卡，跳过（还剩 %d 个回合）" % _improv_left)
		return
	var copy := _new_own_card(note)
	var landed := _grant_to_hand(copy, "即兴演奏")
	_log("即兴演奏：第 %d 回合开始，%s「%s」（还剩 %d 个回合）" % [
			turn_number, "手卡加入" if landed else "手牌已满 → 进弃牌区",
			copy.card_name, _improv_left])
	action.emit("improvisation", {"card": copy, "to_hand": landed, "left": _improv_left,
			"side": SIDE_SELF, "turn": turn_number})


func _note_re(side: String, card: CardData) -> String:
	## Re（9278，音符 · 1 费次元）：对全体敌人 NOTE_RE_DMG 伤 + 把另一张随机音符加入抽牌库。
	var dmg := _spell_dmg(side, NOTE_RE_DMG, card)
	var cells := _foe_cells(side)
	var hits := 0
	for c2: Vector2i in cells:
		var q: Placement = state.board.get(c2, null)
		if q == null or q.health <= 0:
			continue
		_hit_unit(q, dmg, "Re")
		hits += 1
	_destroy_dead()
	var add_txt := ""
	var extra := _random_note_except(NOTE_RE_ID)
	if extra != null:
		_deck_add_random(_new_own_card(extra))
		add_txt = "；「%s」加入抽牌库" % extra.card_name
	_log("Re：对 %d 个敌人各 %d 伤%s" % [hits, dmg, add_txt])
	return "对 %d 个敌人各 %d 伤%s" % [hits, dmg, add_txt]


func _note_mi(side: String) -> String:
	## Mi（9279，音符 · 1 费次元）：随机 2 个敌人本回合力量 -NOTE_MI_POWER_DOWN；抽 1 张。
	## 「本回合」走 atk_buff_turn（负数也并进 effective_power，最低压到 0）；敌方回合结束由
	## end_turn 自然清零，正好挡住它下一次攻击。
	var cells := _foe_cells(side)
	var targets: Array[Vector2i] = []
	var pool := cells.duplicate()
	for _i in NOTE_MI_TARGETS:
		if pool.is_empty():
			break
		var k := rng.randi() % pool.size()
		targets.append(pool[k])
		pool.remove_at(k)
	var weakened := 0
	for c2: Vector2i in targets:
		var q: Placement = state.board.get(c2, null)
		if q == null or q.health <= 0:
			continue
		q.atk_buff_turn -= NOTE_MI_POWER_DOWN
		weakened += 1
	var drawn := _draw_many(1)
	_log("Mi：%d 个敌人本回合力量 -%d；抽 %d 张" % [weakened, NOTE_MI_POWER_DOWN, drawn])
	return "%d 个敌人本回合力量 -%d；抽 %d 张" % [weakened, NOTE_MI_POWER_DOWN, drawn]


func _note_fa(side: String, target, card: CardData) -> String:
	## Fa（9280，音符 · 2 费次元）：目标 NOTE_FA_DMG 伤 + 其余每个敌人各 NOTE_FA_SPLASH。
	## 与冲拳同构（无击退）；目标必须是敌方单位，否则视为「没有目标」。
	var p: Placement = _target_placement(side, target)
	if p == null or p.owner == side:
		_log("Fa：没有敌方目标")
		return "（没有目标）"
	var main_cell := _cell_of(p)
	var others: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var u: Placement = state.board[cell]
		if u != null and u.owner != side and u.health > 0 and cell != main_cell:
			others.append(cell)
	others.sort()
	var msg := _op_deal_damage(side, _spell_dmg(side, NOTE_FA_DMG, card), target)
	var splash := _spell_dmg(side, NOTE_FA_SPLASH, card)
	var hits := 0
	for cell: Vector2i in others:
		var u2: Placement = state.board.get(cell, null)
		if u2 == null or u2.health <= 0:
			continue
		_op_deal_damage(side, splash, cell)
		hits += 1
	_log("Fa：%s；其余 %d 个敌人各 %d 伤" % [msg, hits, splash])
	return "%s；其余 %d 个敌人各 %d 伤" % [msg, hits, splash]


func _note_sol(side: String, target, card: CardData) -> String:
	## Sol（9281，音符 · 2 费次元）：目标眩晕 1 回合 + 全体敌人 NOTE_SOL_DMG 伤。
	## 目标必须是敌方单位（眩晕友方不合理）；AOE 与激光扫射同口径。
	var p: Placement = _target_placement(side, target)
	var stun_txt := "（没有目标）"
	if p != null and p.owner != side:
		_apply_stun(p, "Sol")
		stun_txt = "%s 被眩晕" % p.card.card_name
	var dmg := _spell_dmg(side, NOTE_SOL_DMG, card)
	var cells := _foe_cells(side)
	var hits := 0
	for c2: Vector2i in cells:
		var q: Placement = state.board.get(c2, null)
		if q == null or q.health <= 0:
			continue
		_hit_unit(q, dmg, "Sol")
		hits += 1
	_destroy_dead()
	_log("Sol：%s；%d 个敌人各 %d 伤" % [stun_txt, hits, dmg])
	return "%s；%d 个敌人各 %d 伤" % [stun_txt, hits, dmg]


func _note_la(side: String) -> String:
	## La（9282，音符 · 3 费次元）：抽 NOTE_LA_DRAW 张，这些卡本局费用 -1；其中盟友与工事力量 +2。
	## 「本局费用 -1」走实例级减费 card_discount（本场有效、卡回牌库再抽到仍减 —— 与陨石术
	## 「本局一直累加」同一条路）；「力量 +2」直接烘进卡面 power（手牌里的卡还没有 Placement）。
	var got := _draw_many_cards(NOTE_LA_DRAW)
	var buffed := 0
	for c: CardData in got:
		state.card_discount[c] = int(state.card_discount.get(c, 0)) + 1
		if c.kind == "盟友" or c.kind == "工事":
			c.power += NOTE_LA_POWER
			buffed += 1
	_log("La：抽 %d 张（各 -1 费）；%d 张盟友 / 工事力量 +%d" % [got.size(), buffed, NOTE_LA_POWER])
	return "抽 %d 张（各 -1 费）；%d 张盟友 / 工事力量 +%d" % [got.size(), buffed, NOTE_LA_POWER]


func _note_si(side: String, card: CardData) -> String:
	## Si（9283，音符 · 4 费次元）：对随机敌方单位造成 NOTE_SI_DMG 伤，重复 NOTE_SI_TIMES 次。
	## 每次独立抽取（可重复打同一只、也可换目标），走引擎 rng → 回放一致；敌人死光就提前收工。
	var dmg := _spell_dmg(side, NOTE_SI_DMG, card)
	var hits := 0
	for _i in NOTE_SI_TIMES:
		var cells := _foe_cells(side)
		if cells.is_empty():
			break
		var c2: Vector2i = cells[rng.randi() % cells.size()]
		var q: Placement = state.board.get(c2, null)
		if q == null or q.health <= 0:
			continue
		# R1010：每次独立抽取、**可能连着打同一只** → 不带 seg 会被界面「同格 700ms 只演
		# 一次」吞成一下（与幽深回响同一个病灶）。带 `seg = _i` 逐次错开。
		_hit_unit(q, dmg, "Si", true, false, -1, _i)
		hits += 1
	_destroy_dead()
	_log("Si：随机打击 %d 次，每次 %d 伤" % [hits, dmg])
	return "随机打击 %d 次，每次 %d 伤" % [hits, dmg]


func _rush_punch(side: String, target, card: CardData) -> String:
	## R473 冲拳 9217：主目标 16 伤 + 击退 1 格，**其余每个敌方单位**各受 8 伤。
	## ⚠️ 溅射名单在**击退之前**收好：击退会改变主目标的坐标，事后再遍历容易把它算进去；
	##    名单里存的是格子，逐个结算前再看一眼「这一格还有没有活着的敌人」。
	## 击退走唯一口 `_knockback()`（位移免疫 / 被挡住 / 朝目标方后排 —— 与冲击炮同源）。
	var p: Placement = _target_placement(side, target)
	if p == null:
		_log("冲拳：没有目标")
		return "（没有目标）"
	var foe: String = SIDE_OPPONENT if side == SIDE_SELF else SIDE_SELF
	var main_cell:= _cell_of(p)
	var others: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var u: Placement = state.board[cell]
		if u != null and u.owner == foe and u.health > 0 and cell != main_cell:
			others.append(cell)
	others.sort()
	var msg:= _op_deal_damage(side, _spell_dmg(side, RUSH_PUNCH_DMG, card), target)
	var kb:= "目标被击破"
	if _target_placement(side, target) != null:
		kb = _knockback(side, target, RUSH_PUNCH_STEPS)
	var splash:= _spell_dmg(side, RUSH_PUNCH_SPLASH, card)
	var hits:= 0
	for cell: Vector2i in others:
		var u2: Placement = state.board.get(cell, null)
		if u2 == null or u2.health <= 0:
			continue
		_op_deal_damage(side, splash, cell)
		hits += 1
	_log("冲拳：%s；%s；其余 %d 个敌人各受 %d 点伤害" % [msg, kb, hits, splash])
	return "%s；%s；其余 %d 个敌人各受 %d 点伤害" % [msg, kb, hits, splash]


func _rockfall_overflow(from_cell: Vector2i, side: String, remaining: int,
		src_name := "溢出", killer := Vector2i(-1, -1)) -> Array:
		## 溢出践踏链（R248，原为落石陷阱所写）—— `_trample_chain` 的同列贯穿版：逐个击穿。
		## ⚠️ R503 起落石陷阱卡已删，只剩两个调用方：攻击践踏（传「践踏」）与飞踢（传「飞踢」）。
		## 与攻击践踏只有两处差异：方向取「溢出方所在方的**后排**」（不是远离攻击者），
		## 伤害来源记 `src_name`（is_attack = false，效果伤害而非普通攻击）。
		## 返回 [剩余伤害, 最后被击穿的单位名]：没穿到人 → 名字空串；打穿整列 → 调用方漏 HP。
		## ⚠️ 坐标是 `Vector2i(行, 列)` —— 同列 = 同一个 `y`，行号朝 `back_row(side)` 推；
		##    踩雷者已在本方后排（没有更深的同侧格）时公式自然给出反方向（朝对方半场推）。
		## ⚠️ 只认 `side` 的单位（同列的对方单位不会被误伤），与 `_trample_chain` 同一判据。
		if remaining <= 0:
			return [0, ""]
		var step: int = -1 if back_row(side) < from_cell.x else 1
		var pierced: String = ""
		var cell: Vector2i = from_cell
		while remaining > 0:
			cell = Vector2i(cell.x + step, cell.y)
			if cell.x < 0 or cell.x >= FieldState.BOARD_ROWS:
				break                  # 这一列走到底了 → 剩下的直击 HP
			var next: Placement = state.unit_at(cell)
			if next == null or next.owner != side:
				continue               # 空格 / 同列的对方单位 → 继续往深处找
			var hp_before: int = next.health
			# R467：`killer` 默认 -1（落石没有攻击者，不记功）；枭熊跃击会把**落点**传进来，
			# 于是「砸死的也算它杀的」（击杀成长那族才认得出是谁干的）。
			var dmg: int = _hit_unit(next, remaining, src_name, true, false, -1, -1, killer)
			_log("%s：%d 点沿同列传给 %s（造成 %d 点伤害）" % [
				src_name, remaining, next.card.card_name, dmg])
			action.emit("trample_hit", {"cell": cell, "side": next.owner, "amount": dmg,
				"name": next.card.card_name, "from": from_cell, "atk_name": src_name})
			pierced = next.card.card_name
			if next.health > 0:
				return [0, pierced]    # 没打死 → 溢出到此为止（它吃满）
			# R469：超负荷 → 负数存活、溢出到此为止（与 `_trample_chain()` 同一口径）。
			if not _reap(cell):
				return [0, pierced]
			var carry: int = dmg - maxi(hp_before, 0)
			remaining = carry
		return [maxi(remaining, 0), pierced]



func _field_aura_tick(side: String) -> void :
	## **持续型场地**的回合结束结算（R83 清泉 8028 / R88 维修间 8036 + 改造工厂 8037）
	## —— 唯一口，挂在 `end_turn()`。
	## ⚠️ R681 起**漩涡 9186 / 毒沼 8082 不在这里**：卡面没另作说明的地形一律按
	##    「使用者回合」结算，走 `_field_owner_tick()`，详见那支的注释。
	##
	## 口径（用户原话「在此格的单位自己回合结束时回复 2 点生命」）：
	##   * 只结算**属于 side 这一方的**单位 —— 「自己回合」= 它自己阵营的回合；
	##   * **清泉是「双」**（trait「场地生效·双」）：敌方单位在敌方回合结束时同样回血；
	##   * **维修间 / 改造工厂是「友」**（trait「场地生效·友」）：只有**我方**单位受益，
	##     敌方单位站上去既不回血也不被改造（敌方回合结束时它们只是「不是自己人」）；
	##   * 站在上面的是哪个单位都行（盟友 / 工事），不看种类；
	##   * 格子空着、或站着的不是单位（场地本身不是单位）→ 无事发生，**场地不受影响**。
	##
	## ⚠️ **R88：这里从「`f.id == FOUNTAIN_ID` 白名单」改成按 trait 分派**。
	## 原来只有清泉一张，白名单够用；加了维修间（同一族，只是 aim 不同）之后，
	## 白名单会让第二张持续型场地**直接被忽略**（静默失效，很难查）。
	## 现在：**持续型 → 读 `field_heal`（>0 就回血）+ 读 trait「持续改造」（有就加攻加血）**，
	## 加新的持续型场地只要写对 trait / 填 `field_heal`，引擎一行都不用改。
	##
	## 回血上限读 `p.card.health`（**当前**的卡面上限）—— 这样被「升级」改造过的单位
	## 血量上限更高，清泉自然能帮它回更多；上限被改造抬高这件事离场会还原。
	## 满血单位跳过回血（避免每回合刷无意义的飘字）—— 但**改造不跳过**（它不是回血）。
	var healed := 0
	var upgraded := 0
	for cell: Vector2i in state.board.keys():
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != side:
			continue
		var f: CardData = state.field_at(cell)
		if f == null or not is_persistent_field(f):
			continue
		# 「友」生效的持续场地（维修间 / 改造工厂）只对**使用者自己**的单位生效
		# （R681 通则：地形效果的回合按使用者算）。清泉是「双」→ 不受这条限制。
		# ⚠️ 不用行尾续行（GDScript 禁 `\` 续行）：先取出来再比。
		var field_owner_side:= str(state.field_owner.get(cell, SIDE_SELF))
		if field_aim(f) == FIELD_AIM_ALLY and field_owner_side != side:
			continue
		# ① 治疗：读卡面 field_heal（清泉 3 / 维修间 4 / 其它 0 = 不回血）
		var heal: int = f.field_heal
		if heal > 0 and p.health < p.card.health:
			var before: int = p.health
			p.health = mini(p.card.health, p.health + heal)
			var got: int = p.health - before
			healed += 1
			_log("%s：%s 回复 %d 点生命（%d / %d）" % [
				p.card.card_name, f.card_name, got, p.health, p.card.health])
			action.emit("fountain", {"cell": cell, "card": p.card, "amount": got,
				"hp": p.health, "max_hp": p.card.health, "side": side,
				"field": f.card_name})
		# ② 持续改造（改造工厂 8037）：每回合一次「改造」+1 力 / +1 血，**无限叠加**。
		# 走 `upgrade_atk` / `upgrade_hp` —— 于是**离场自动还原**（`_card_leaving_field`
		# 已经在还原这两个字段），不需要额外收尾。
		# ⚠️ 卡库是**共享实例**：直接改 `p.card.health` 会连卡库那份一起改（跨 run 泄漏），
		# 所以动手前先换成**独立副本** —— 与 `_upgrade_unit` 同一套纪律（那里也是无条件复制：
		# 哪怕本来就是副本，多一次 from_dict 也不影响正确性，比判断「是不是共享实例」省心）。
		var fac_atk: int = 0
		var fac_hp: int = 0
		if f.traits.has(PERSIST_UPGRADE_TRAIT):
			p.card = _renew_field_card(p)
			p.card.traits = (p.card.traits as Array).duplicate()
			# R120：① 改造奖励走**唯一口**（素体 +1 血 / 侦察塔不加攻）；
			#       ② **补记一层 `upgrade_stacks`** —— 以前这里不加层，于是「改造工厂」
			#          写着「每回合一次改造」却不给侦察塔光环层（用户报的缺陷之一）。
			fac_atk = _upgrade_atk_gain(p.card, UPGRADE_FACTORY_ATK)
			fac_hp = _upgrade_hp_gain(p.card, UPGRADE_FACTORY_HP)
			p.upgrade_atk += fac_atk
			p.upgrade_hp += fac_hp
			_add_upgrade_stack(p)   # R274：层数唯一口
			p.card.health += fac_hp
			p.health += fac_hp
			upgraded += 1
			_log("%s：%s 改造 +%d 力 / +%d 血（第 %d 层，%d 攻 / %d 血）" % [
				p.card.card_name, f.card_name, fac_atk, fac_hp, p.upgrade_stacks,
				p.effective_power(), p.health])
			action.emit("upgrade", {"cell": cell, "card": p.card, "placement": p,
				"atk": fac_atk, "hp": fac_hp, "stacks": p.upgrade_stacks,
				"field": f.card_name})
		# 「模仿者」8043（R92）：改造工厂给的 +1/+1 也是一次改造（用户口径）→
		# 接通的模仿者同步获得 +1 力 / +1 血。每回合触发一次，**可无限叠加**。
		_mimic_relay(p, fac_atk, fac_hp)
		# R279：工厂给的也是**改造** → 必须过统一后置口。以前这里只 `_add_upgrade_stack`，
		# 于是「每次被改造时」那一族（改造攻程 榴弹击手 / 改造抽牌 机器鸟 /
		# 废弃机器人）站在改造工厂上完全不响应 —— 用户报的就是榴弹击手加不了射程。
		if f.traits.has(PERSIST_UPGRADE_TRAIT):
			_on_unit_upgraded(p)
	if healed > 0:
		_log("持续型场地：%d 个单位在自己回合结束时回复了生命" % healed)
	if upgraded > 0:
		_inspire_tick()   # R300 激发：改造工厂一次结算改多个单位 → 只算一次
		_log("改造工厂：%d 个单位获得改造（每回合 +%d 力 / +%d 血，可无限叠）" % [
			upgraded, UPGRADE_FACTORY_ATK, UPGRADE_FACTORY_HP])


func _field_owner_tick(side: String) -> void :
	## **「场地效果的回合按使用者算」的唯一口**（R681 用户口径：
	## 「所有地形效果的回合，如无特殊说明，都按使用者来」）。
	##
	## 判据 = `FieldState.field_owner[cell] == side` —— 看**场地是谁放的**，
	## 不看站在上面的是谁。由 `end_turn()` 每次回合结束都调，各场地自己按 owner 筛。
	##
	## 走这条的（卡面**没有**另作说明）：
	##   * 漩涡 9186：使用者回合结束时，对格上单位（**不分敌我**）结算
	##     `field_vortex_dmg + vortex_stacks`；
	##   * 毒沼 8082：使用者回合结束时，对格上单位（**不分敌我**）施加中毒。
	## 「不分敌我」是 trait「场地生效·双」的语义（谁站上去都吃），
	## 和「回合算谁的」是两个维度 —— 别把它们混成一条判据。
	##
	## 不走这条的（卡面有明确说明 → 属于「如无特殊说明」里的例外，留在 `_field_aura_tick`）：
	##   * 清泉 8028：卡面写「（敌我双方都算）」→ 仍按**站上单位的所属方回合**结算；
	##   * 维修间 8036 / 改造工厂 8037：卡面写「己方盟友或工事」+ 仅玩家可放置
	##     → 只对使用者自己的单位生效。
	##
	## ⚠️ 先收集再结算：`_hit_unit` 可能致死并改动 board，不能在遍历里直接杀
	## （与 `_poison_tick` 同口径）。
	var vortex_cells: Array[Vector2i] = []
	for cell: Vector2i in state.board.keys():
		var p: Placement = state.unit_at(cell)
		if p == null or p.health <= 0:
			continue
		var f: CardData = state.field_at(cell)
		if f == null:
			continue
		# R1053 滚球：**不是持续型场地**（无「持续场地」trait），走的是「友方单位停留到
		# 回合结束」这一条拾起触发：按**使用者回合**（`field_owner == side`）判，
		# 且站着的必须是友方（`p.owner == side`）。拾起 = 回手 → 随后 `end_turn()` 里的
		# `discard_hand()` 把这张刚回手的卡弃进弃牌区（用户口径「回合结束则在手卡丢弃后」）。
		# 放在 `is_persistent_field` 早退之前 —— 滚球没有那个 trait，会被早退漏掉。
		if f.id == ROLL_BALL_ID:
			if p.owner == side and str(state.field_owner.get(cell, SIDE_SELF)) == side:
				_roll_ball_pickup(cell, "回合结束", true)
			continue
		if not is_persistent_field(f):
			continue
		if str(state.field_owner.get(cell, SIDE_SELF)) != side:
			continue
		# 毒沼：先施加，伤害由 `_poison_tick` 紧接着结算（顺序与旧版一致，
		# 「站上毒沼的当回合结束就掉血」的体感不变）。
		if f.field_poison_dmg > 0:
			_apply_poison(p, f.field_poison_dmg, f.field_poison_turns)
		# 漩涡：只**收集**，循环外结算（可能致死改 board）
		if f.field_vortex_dmg > 0:
			vortex_cells.append(cell)
	for c: Vector2i in vortex_cells:
		_vortex_damage(c)


func _vortex_damage(cell: Vector2i) -> void :
	## **漩涡（9186，R557）每回合伤害的唯一结算口**：「每个回合结束时对此格上的单位
	## 造成 15 点伤害，且后续受到的漩涡伤害 +1」。由 `_field_owner_tick()` 在**循环外**调用
	## （R681 起：**使用者回合**结束时结算，格上单位**不分敌我**，不按站的单位过滤）。
	##
	## 口径与边界：
	##   * 伤害 = 卡面 `field_vortex_dmg`（15）+ 该单位 `vortex_stacks`（已受漩涡伤害次数），
	##     结算后 `vortex_stacks +1` → 第一次 15、第二次 16、第三次 17…；
	##   * 「后续 +1」记在**单位**上（不写回卡面），离开漩涡格不清零、再站回来继续递增；
	##     单位死亡 / 离场随 Placement 消失；
	##   * 伤害走 `_hit_unit` → 减伤 / 护盾 / 超负荷 / 标记加成照常；可致死（改 board），
	##     所以不能放在 `_field_aura_tick` 的遍历里结算（那里可能边遍历边杀）。
	##   * R733：**死亡收尾不在这里做** —— `_hit_unit()` 只扣血，删卡统一由
	##     `end_turn()` 在 tick 链末尾调一次 `_destroy_dead()`（漩涡 / 中毒 / 噩兆共用）。
	var p: Placement = state.unit_at(cell)
	if p == null or p.health <= 0:
		return
	var f: CardData = state.field_at(cell)
	if f == null or f.field_vortex_dmg <= 0:
		return
	var dmg: int = f.field_vortex_dmg + p.vortex_stacks
	p.vortex_stacks += 1
	_log("漩涡：%s 受到 %d 点伤害（下次 +1）" % [p.card.card_name, dmg])
	action.emit("vortex", {"cell": cell, "card": p.card, "amount": dmg,
		"stacks": p.vortex_stacks, "side": p.owner})
	_hit_unit(p, dmg, "漩涡")


func _apply_poison(p: Placement, dmg: int, turns: int) -> void :
	## 施加中毒的唯一入口（R556 毒沼 8082）。用户口径：
	##   * 重复受到效果只刷新持续时间（不叠加成更多回合）；
	##   * 同时受到多种中毒取伤害高的（伤害、持续都取 max，避免更强的毒被弱毒盖掉）。
	## 字段复用 `Placement.poison_left`（剩余回合）/ `poison_dmg`（每跳伤害）——
	## R503 删掉旧剧毒陷阱后这两个字段一直留着但无施加者，R556 重新激活。
	if p == null or p.health <= 0 or dmg <= 0:
		return
	var was_left := p.poison_left
	var was_dmg := p.poison_dmg
	p.poison_dmg = maxi(p.poison_dmg, dmg)
	p.poison_left = maxi(p.poison_left, turns)
	if p.poison_left == was_left and p.poison_dmg == was_dmg:
		return   # 强度完全没变（已经被更毒的中毒盖着）→ 不刷事件、不刷日志
	_log("%s 中毒：每回合结束 %d 点伤害，持续 %d 回合（取伤害高，重复只刷新）"
		% [p.card.card_name, p.poison_dmg, p.poison_left])
	action.emit("poison", {"cell": _cell_of(p), "card": p.card,
		"amount": p.poison_dmg, "left": p.poison_left, "side": p.owner})


func _poison_tick(side: String) -> void :
	## 中毒伤害结算（R556）：**该单位所属方回合结束**时，带中毒的单位受到 `poison_dmg`
	## 点伤害，`poison_left -1`；减到 0 中毒解除。⚠️ 先收集快照再逐个结算 ——
	## 扣血可能致死（触发死亡 / 召唤改 board），边遍历边杀会踩到已删除的格子
	## （与 `_overload_tick` 同形）。伤害走 `_hit_unit` → 减伤 / 护盾 / 超负荷 / 标记加成照常。
	var poison_cells: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p != null and p.owner == side and p.poison_left > 0:
			poison_cells.append(cell)
	for cell: Vector2i in poison_cells:
		var p: Placement = state.unit_at(cell)
		if p == null or p.poison_left <= 0 or p.health <= 0:
			continue
		var dmg := p.poison_dmg
		p.poison_left -= 1
		if p.poison_left <= 0:
			p.poison_left = 0
			p.poison_dmg = 0
		_log("中毒：%s 受到 %d 点伤害（还剩 %d 回合）" % [p.card.card_name, dmg, p.poison_left])
		_hit_unit(p, dmg, "中毒")


# ------------------------------------------------------------ R663 陷阱（消耗品）
## 口径（用户 R663）：陷阱不是卡牌、不是道具；从 RunState.traps 的定长 3 槽里
## 拖到战场空格上放置，之后是**独立的场地实体**；敌方单位踩到 → 结算 → 「消失」
## （= 本场对战移除）。我方单位踩到不触发、也不消耗。
## ⚠️ 与 R503 删掉的旧陷阱卡体系不同：旧的是「移动经过即触发并停止移动」，
##    这次不打断移动（禁足交给下回合的 rooted），也没有把那 8 张卡加回来。


func _fill_hand_random() -> int:
	## R796 卡牌包 7013：「用随机卡牌填满你的手牌」的**唯一口**。返回实际进手牌的张数。
	## 池子 = 本职业奖励卡池（与神秘牌 7011 同一个口 `reward_pool_for()`）——
	## 用整副卡组当池子会把「你已经有的牌」再塞一遍，随机性全无。
	## 随机源走引擎 `rng`：同种子同结果、回放可复现（与新生 9148 / 随心组装同口径）。
	## ⚠️ 每张都过 `_new_own_card()`：手牌里永远是**独立副本**。实例级记账
	##    （`card_discount` / `turn_card_discount` / `hand_free` / `turn_free`）以 CardData
	##    对象为键，塞共享卡库实例会让「给这一张减费」变成「给所有同名卡减费」（R281 教训）。
	## ⚠️ 不设 `is_ephemeral`：包里开出来的是**真卡** —— 打掉进弃牌区、之后还能洗回牌库，
	##    与万能牌那种「回合结束消失的幻影」是两回事。
	var pool: Array[CardData] = CardRepo.load_json().reward_pool_for(RunState.player_class)
	if pool.is_empty():
		return 0
	var added := 0
	var guard := 0
	while not state.hand_full() and guard < FieldState.HAND_LIMIT * 2:
		guard += 1
		var c: CardData = _new_own_card(pool[rng.randi() % pool.size()])
		if _grant_to_hand(c, "卡牌包"):
			added += 1
	_log("卡牌包：随机卡填入手牌 %d 张（现在 %d/%d）" % [
			added, state.hand.size(), FieldState.HAND_LIMIT])
	return added


func use_tool(id: int, slot := -1) -> bool:
	## R690：**使用型工具**（7005 小血瓶 / 7006 法力药剂 / 7007 烤肉 / 7008 野性图腾 /
	## R752 快送鸭 7010）的唯一结算口。
	## 与 `place_trap` 并列：放置型拖到战场空格，这些轻点两下直接结算，
	## 结算完由界面调 `RunState.consume_trap(slot)` 从栏位移除。
	## 回血走 `_op_heal`（吃「黄桃罐头」以外的既有回血口径 / 触发 game_over 检查），
	## 回费直接 `state.energy +=`（与拆解 8049 同口径：不污染 self_energy_spent，允许超额）。
	## ⚠️ R752：`slot` 只有 fill_toolbar（快送鸭）用得上 —— 它要**先把自己那一格腾空**
	##    再填满，否则「用掉自己 + 填满 3 格」差一格（-1 = 调用方没给槽号：本格不腾空，
	##    只把空槽填满，效果等同于「不消耗直接填」—— 只给测试 / 将来别的调用方用）。
	## ⚠️ 需要选卡的工具（`pick_kind != ""`）**不走这里** —— 它们走 `begin_tool_pick()`，
	##    因为「点了工具」到「效果真正发生」之间还隔着一次玩家选择。
	var t: TrapData = TrapRepo.load_json().get_trap(id)
	if t == null or state == null or not t.is_usable():
		return false
	if t.pick_kind != "":
		return false      # 选卡型：见 begin_tool_pick（这里返回 false 让界面知道没结算）
	# R796 卡牌包 7013：手牌**已经满**时用不了 —— 否则「填满手牌」等于什么都没做，
	# 一件消耗品就这么蒸发了。与 `begin_tool_pick()` 的满手牌闸门同一口径：
	# 提前挡在结算之前，界面照常提示原因，工具留在栏位里。
	if t.fill_hand and state.hand_full():
		_log("工具「%s」：手牌已满（%d 张），先打出一张再用" % [t.trap_name, FieldState.HAND_LIMIT])
		return false
	var healed := 0
	if t.heal_pct > 0:
		var amount := ceili(float(state.max_hp_self) * float(t.heal_pct) / 100.0)
		amount = maxi(1, amount)      # 20% 至少 1 点，别因为四舍五入变成「用了没反应」
		var before := state.hp_self
		_op_heal(SIDE_SELF, amount, null)
		healed = state.hp_self - before
	if t.energy > 0:
		state.energy += t.energy
	if t.ally_atk > 0:
		# R745 野性图腾：**赋值**而不是累加（用两次还是 +2，与竖琴「不论如何都只 +2」同口径），
		# 然后立刻同步场上的人；之后再登场的人由 `_relic_on_enter_buffs()` 补。
		_wild_totem_atk = t.ally_atk
		_sync_totem()
	# R796 智慧药剂 7014：抽卡走 `_draw_many()`（所有「抽 n 张」的唯一口）——
	# 手牌满时它会发 `hand_burn`、把牌丢进弃牌区，与战斗中一切抽卡同一口径。
	var drawn := 0
	if t.draw_cards > 0:
		drawn = _draw_many(t.draw_cards)
	# R796 卡牌包 7013：用随机卡填满手牌（唯一口 `_fill_hand_random()`）。
	var hand_added := 0
	if t.fill_hand:
		hand_added = _fill_hand_random()
	var filled := 0
	if t.fill_toolbar:
		# R752 快送鸭：先把自己这一格腾空（它「用掉就没」），再往空槽里填商店工具。
		# 顺序反了就是「3 格里有 1 格永远填不上」——玩家看到的工具栏是 2/3。
		if slot >= 0:
			RunState.consume_trap(slot)
		# R871：吃**战斗链**（`battle_rng`）—— 战斗内使用工具产出的随机属于战斗随机，
		# 与地图 / 掉落那条非战斗链彻底分开（快送鸭刷出哪三件，只由这场战斗的种子决定）。
		filled = RunState.fill_toolbar_with_shop_tools(RunState.battle_rng)
	_log(("使用工具：「%s」（回血 %d / 回费 %d / 盟友力量 +%d / 补工具 %d / 抽卡 %d / 填手牌 %d"
			+ " → HP %d/%d，费用 %d）") % [
			t.trap_name, healed, t.energy, _wild_totem_atk, filled, drawn, hand_added,
			state.hp_self, state.max_hp_self, state.energy])
	## 纯结算事件：界面据此播数字与提示。不掷随机数，回放确定性不受影响。
	action.emit("tool_used", {"id": id, "name": t.trap_name, "healed": healed,
			"energy": t.energy, "hp": state.hp_self, "max_hp": state.max_hp_self,
			"filled": filled, "drawn": drawn, "hand_added": hand_added,
			"slots": RunState.traps.duplicate()})
	return true


func begin_tool_pick(id: int, slot := -1) -> bool:
	## R752：**选卡型工具**（万能牌 7009 / 神秘牌 7011）的入口 —— 界面点工具时调这里。
	## 返回 true = 已经在等玩家选卡（界面别再摘槽）；false = 用不了（界面照常提示原因）。
	## 候选在**这一刻**就定下来并缓存（尤其 random3 的随机结果），面板只是把它画出来：
	## 开一次面板摇一次的话，同一份存档读两次会出现两组不同的候选。
	## 随机源走引擎 `rng` → 同种子同结果、回放可复现（与新生 9148 / 随心组装同一口径）。
	## R958：`slot` 是工具栏槽位 —— random3 的候选按槽缓存到 `_tool_pick_offer`，
	## 「取消 → 再开」不会再摇一次（那是免费换候选 + 白推随机链）。demo 调用可不传。
	var t: TrapData = TrapRepo.load_json().get_trap(id)
	if t == null or state == null:
		return false
	if tool_pick_kind != "":
		return false      # 已经有一个在选（界面的面板挡住点击，这里是防御）
	if current_side != SIDE_SELF:
		return false
	# 「加入手牌」的两种形态都会撞上限 —— 手牌满时直接不让用，
	# 否则会走 `_grant_to_hand` 的「满则进弃牌 / 消失」分支，等于把消耗品丢进垃圾桶。
	# R841：**hand_down（润滑油）不改手牌张数**，手牌满着也该能用 —— 闸门只挡「加卡」那两种。
	if t.pick_kind != "hand_down" and state.hand_full():
		_log("工具「%s」：手牌已满（%d 张），先打出一张再用" % [t.trap_name, FieldState.HAND_LIMIT])
		return false
	match t.pick_kind:
		"hand_down":
			# R841 润滑油 7019：候选 = **此刻的手牌**，当场缓存（面板开着时手牌不会变，
			# 但缓存让「面板下标」与「确认时的卡」永远是同一张）。
			# 与 deck_copy 的区别：那个从抽牌库**复制一张进来**，这个**原地改**已有的卡。
			if state.hand.is_empty():
				_log("工具「%s」：手牌是空的，没有可以上油的卡" % t.trap_name)
				return false
			_tool_pick_cards.clear()
			for hc: CardData in state.hand:
				_tool_pick_cards.append(hc)
			_tool_pick_deck.clear()
		"deck_copy":
			if state.deck.is_empty():
				_log("工具「%s」：抽牌库是空的，没有可以复制的卡" % t.trap_name)
				return false
			_tool_pick_deck.clear()
			for i in state.deck.size():
				_tool_pick_deck.append(i)
			_tool_pick_cards.clear()
		"random3":
			var pool: Array[CardData] = CardRepo.load_json().reward_pool_for(RunState.player_class)
			if pool.is_empty():
				_log("工具「%s」：本职业奖励卡池是空的" % t.trap_name)
				return false
			_tool_pick_cards.clear()
			# R958：这个槽摇过就直接复用 —— 取消再开不会换一批，也不再消耗随机链。
			var offer_key: Variant = slot if slot >= 0 else id
			var picked: Array = _tool_pick_offer.get(offer_key, [])
			if picked.is_empty():
				var used: Array[int] = []
				for k in mini(3, pool.size()):
					var idx := rng.randi() % pool.size()
					var guard := 0
					while used.has(idx) and guard < pool.size() * 4:
						idx = rng.randi() % pool.size()
						guard += 1
					used.append(idx)
				picked = used
				_tool_pick_offer[offer_key] = used.duplicate()
			for raw_idx: Variant in picked:
				var pi := int(raw_idx)
				if pi >= 0 and pi < pool.size():
					# **独立副本**：面板里要显示「抽到的是哪张」，而 `turn_free` 以卡对象为键，
					# 直接挂卡库共享实例会让整把牌都变 0 费（R281 的教训）。
					_tool_pick_cards.append(_new_own_card(pool[pi]))
			_tool_pick_deck.clear()
		_:
			return false
	tool_pick_kind = t.pick_kind
	tool_pick_id = id
	_log("使用工具「%s」：等待玩家选卡" % t.trap_name)
	return true


func tool_pick_cards() -> Array:
	## 选卡面板要画的东西：deck_copy = 抽牌库里那几张（按牌库顺序）；random3 = 摇定的 3 张。
	if tool_pick_kind == "deck_copy":
		var out: Array = []
		for i: int in _tool_pick_deck:
			if i >= 0 and i < state.deck.size():
				out.append(state.deck[i])
		return out
	if tool_pick_kind == "random3" or tool_pick_kind == "hand_down":
		return _tool_pick_cards.duplicate()
	return []


func tool_pick_confirm(index: int) -> bool:
	## 选卡型工具的**结算唯一口**（面板确认时调）。`index` = `tool_pick_cards()` 的下标。
	##   * deck_copy（万能牌）→ 幻影复制：独立副本 + `is_ephemeral`（回合结束消失）+
	##     「次元」（用后消失，不进弃牌区）+ 在手期间费用 0（`state.hand_free`）。
	##     原卡**留在抽牌库里** —— 这是「复制」，不是「取走」（许愿 9168 才是取走）。
	##   * random3（神秘牌）→ 就是一个**正常的**新实例 + 本回合费用 0（`state.turn_free`，
	##     `end_turn` 清空）。它不消失，用不掉就进弃牌区，之后照常洗回牌库。
	var ok := false
	match tool_pick_kind:
		"deck_copy":
			if index >= 0 and index < _tool_pick_deck.size():
				var di: int = _tool_pick_deck[index]
				if di >= 0 and di < state.deck.size():
					var proto: CardData = state.deck[di]
					var clone := _new_own_card(proto)
					clone.traits = (proto.traits as Array).duplicate()
					clone.is_ephemeral = true          # 幻影：回合结束消失、离场不进弃牌区
					clone.affixes.erase(AFFIX_PHANTOM)  # 不带「幻影」字段（否则打出还能再链一张）
					if not clone.affixes.has(AFFIX_DIMENSION):
						clone.affixes.append(AFFIX_DIMENSION)
					state.hand_free[clone] = true       # 在手期间费用 0（离手自动恢复，见 cost_of）
					if _grant_to_hand(clone, "万能牌"):
						_log("万能牌：%s 的幻影复制加入手卡（费用 0）" % clone.card_name)
						action.emit("tool_pick_done", {"tool": tool_pick_id,
								"how": "deck_copy", "card": clone.card_name})
						ok = true
		"hand_down":
			# R841 润滑油 7019：给选中的**那张手卡**挂减费。
			# 走 `state.hand_cost_delta`（手卡内减费唯一口径）：
			# 卡离手（打出 / 弃掉）自动恢复原价，抓回手里又生效 —— 与谟涅摩叙涅 8072 同一条路。
			# 句柄比对用 `state.hand.has(hc)`：面板开着时那张卡若已不在手里（极端情况），
			# 就不能白给一个减费。
			if index >= 0 and index < _tool_pick_cards.size():
				var hc: CardData = _tool_pick_cards[index]
				var down := 1
				var td: TrapData = TrapRepo.load_json().get_trap(tool_pick_id)
				if td != null:
					down = maxi(1, td.cost_down)
				if state.hand.has(hc):
					state.hand_cost_delta[hc] = int(state.hand_cost_delta.get(hc, 0)) + down
					_log("润滑油：%s 的费用本场 -%d（现 %d 费）"
						% [hc.card_name, down, cost_of(hc)])
					action.emit("tool_pick_done", {"tool": tool_pick_id,
							"how": "hand_down", "card": hc.card_name})
					ok = true
		"random3":
			if index >= 0 and index < _tool_pick_cards.size():
				var c: CardData = _tool_pick_cards[index]
				state.turn_free[c] = true               # 本回合费用 0（end_turn 清空）
				if _grant_to_hand(c, "神秘牌"):
					_log("神秘牌：%s 加入手卡（本回合费用 0）" % c.card_name)
					action.emit("tool_pick_done", {"tool": tool_pick_id,
							"how": "random3", "card": c.card_name})
					ok = true
	tool_pick_cancel()
	return ok


func tool_pick_cancel() -> void:
	## 取消（面板「放弃」/ Esc）：**什么都不发生** —— 工具还在工具栏里（界面没摘槽）。
	## ⚠️ R958：这里**故意不清** `_tool_pick_offer` —— 清了就等于允许「取消再开重摇」。
	## 候选缓存只在工具真的用掉时由 `clear_tool_offer()` 作废。
	tool_pick_kind = ""
	tool_pick_id = 0
	_tool_pick_deck.clear()
	_tool_pick_cards.clear()


func clear_tool_offer(slot: int) -> void:
	## R958：这件工具用掉了（界面在 `consume_trap()` 之后调）→ 它的候选缓存一起作废。
	## 不作废的话，同一槽位换上一件新的神秘牌会直接继承上一件的三张候选。
	if slot >= 0:
		_tool_pick_offer.erase(slot)


func cell_sealed(cell: Vector2i) -> bool:
	## R839 大蒜：界面唯一的读取口（拖放高亮 / 手牌落点 / 地图提示都读它）——
	## 别在界面里直接摸 `state.sealed_cells`，否则「引擎说封了、界面说没封」迟早出现。
	return state != null and state.is_cell_sealed(cell)


func _seal_tick() -> void:
	## R839 大蒜 7017：**每个我方回合开始**推进封锁倒计时。
	## 「3 个我方回合」= 3 个完整轮次（放下那回合的敌方行动 + 之后两轮），
	## 与 `traps.json` 里 7017 的 desc 是同一句话 —— 改口径两处一起改。
	## 到期解开的格子发纯视觉事件（界面据它提示），不影响任何判定。
	var gone := state.tick_seals()
	for cell: Vector2i in gone:
		_log("大蒜：%s 的封锁到期，这一格恢复可用" % cell)
	if not gone.is_empty():
		action.emit("seal_expired", {"cells": gone})


func place_trap(id: int, cell: Vector2i) -> bool:
	## 放置唯一口（界面拖放调这里；**不走 play_from_hand** —— R484/485 那道闸门是给卡牌的）。
	var t: TrapData = TrapRepo.load_json().get_trap(id)
	if t == null or state == null:
		return false
	if not trap_legal_cells().has(cell):
		return false
	# R839 大蒜 7017：**封锁型** —— 不写 `trap_fields`（那张表是「踩上去触发」，
	# 而封锁格根本踩不进去），改把这一格封进 `sealed_cells`：任何单位进不来也过不去。
	if t.block_turns > 0:
		state.seal_cell(cell, t.block_turns)
		_log("工具布置：「%s」封住 %s（%d 个我方回合不可使用）"
				% [t.trap_name, cell, t.block_turns])
		action.emit("seal_place", {"cell": cell, "id": id, "turns": t.block_turns})
		return true
	state.trap_fields[cell] = id
	_log("陷阱布置：「%s」放在 %s" % [t.trap_name, cell])
	return true


func trap_legal_cells() -> Array[Vector2i]:
	## 合法格唯一口（界面拖放高亮与引擎放置共用，免得两处各算一份）。
	## 排除三类：① 有单位；② 已有场地卡（沿用「不覆盖」口径）；③ 已有陷阱。
	## 再排除「敌人进不去的那一行」（forbidden_row_for(SIDE_OPPONENT)）——
	## 埋在那儿永远踩不到，等于白丢一个消耗品。
	## R763c：`TRAP_SELF_HALF_ONLY` 已置 false → **敌方半场 row0~2 同样合法**。
	var out: Array[Vector2i] = []
	if state == null:
		return out
	var dead_row := forbidden_row_for(SIDE_OPPONENT)
	for x in FieldState.BOARD_ROWS:
		if x == dead_row:
			continue
		if TRAP_SELF_HALF_ONLY and x < FieldState.OPPONENT_ROWS:
			continue
		for y in FieldState.BOARD_COLS:
			var c := Vector2i(x, y)
			# R839：被大蒜封着的格子不可使用 —— 陷阱 / 场地 / 工具都不许再往上堆。
			if state.board.has(c) or state.field_effects.has(c) or state.trap_fields.has(c) \
					or state.is_cell_sealed(c):
				continue
			out.append(c)
	return out


func trap_drop_cells(id: int) -> Array[Vector2i]:
	## R754：工具拖放的**落点候选唯一口**。两类工具要的落点根本不是一回事：
	##   * 放置型 / 使用型 → 空着的合法格（`trap_legal_cells`，埋下去等敌人踩）；
	##   * 直击型（石头 7012 伤害 / 锤子 7018 眩晕）→ 敌方**存活单位**所在的格子，砸上去当场结算。
	## 界面（拖拽高亮 + 松手判定）只认这一个口，别再各自判一遍 —— 判两处迟早漂移。
	var t: TrapData = TrapRepo.load_json().get_trap(id)
	# R841：锤子 7018 与石头 7012 要的是**同一种落点**（敌方单位格），
	# 所以收在同一个判据里 —— 界面还按旧口径只认 direct_damage 的话，
	# 锤子会被当成放置型，高亮一片空格、砸不中任何人。
	if t != null and (t.direct_damage > 0 or t.direct_stun > 0):
		return trap_target_cells()
	return trap_legal_cells()


func trap_target_cells() -> Array[Vector2i]:
	## 直接伤害型工具的可砸目标：场上**敌方存活单位**所在的格子。
	## 固定顺序（`sort()`）—— 回放 / 同种子必须给出同一组候选。
	var out: Array[Vector2i] = []
	if state == null:
		return out
	for cell: Vector2i in state.board:
		var u: Placement = state.board[cell]
		if u != null and u.owner == SIDE_OPPONENT and u.health > 0:
			out.append(cell)
	out.sort()
	return out


func use_tool_on_unit(id: int, cell: Vector2i) -> bool:
	## R754 石头（7012）/ R841 锤子（7018）：把工具效果砸到**指定敌方单位**身上的唯一口。
	## 伤害走 `_hit_unit`（自动吃减伤 / 护盾 / 接通 / 正义背刺），与陷阱触发同一口径；
	## 打死之后必须自己收尾 —— `_hit_unit` **只扣血不删卡**（R733 铁律：新伤害路径
	## 都要自己调 `_destroy_dead()`，否则单位会顶着负血留在场上占格挡路）。
	var t: TrapData = TrapRepo.load_json().get_trap(id)
	if t == null or state == null or (t.direct_damage <= 0 and t.direct_stun <= 0):
		return false
	if not trap_target_cells().has(cell):
		return false
	var p: Placement = state.unit_at(cell)
	if p == null or p.owner != SIDE_OPPONENT or p.health <= 0:
		return false
	# R841 锤子 7018：**只眩晕、不掉血**。必须走 `_apply_stun`（眩晕唯一入口）——
	# 自己写 `stun_left = N` 的话，`reset_units` 与 `cannot_act_next_turn()` 那两处
	# 只要有一处没同步，就会出现「显示眩晕了但照常行动」。
	if t.direct_stun > 0:
		_log("工具「%s」砸向 %s：眩晕 %d 回合" % [t.trap_name, cell, t.direct_stun])
		_apply_stun(p, t.trap_name, t.direct_stun)
		return true
	_log("工具「%s」砸向 %s：%d 点伤害" % [t.trap_name, cell, t.direct_damage])
	_hit_unit(p, t.direct_damage, t.trap_name, true)
	_destroy_dead()
	return true


func _trap_path_check(path: Array[Vector2i], side: String) -> void:
	## 移动**结束后**统一结算（与火墙 _fire_wall_pass 同一时序，R466）。
	## 只认敌方单位；path[0] 是起点（站着不算踩），path[1..] 进过的格子都算。
	## 不打断移动：禁足 / 冻结是「下回合不能动」，当前这一步已经走完了。
	if state == null or state.trap_fields.is_empty() or path.size() < 2:
		return
	if side != SIDE_OPPONENT:
		return
	var dst: Vector2i = path[path.size() - 1]
	var p: Placement = state.unit_at(dst)
	if p == null or p.health <= 0:
		return
	var hit_cells: Array[Vector2i] = []
	# R797 河豚：「来这一格之前站在哪」= path[i-1]，与命中格**成对**收集 ——
	# 回弹方向就是它。⚠️ 别在 `_trigger_trap` 里用 `_cell_of()` 反推：那时
	# `move_unit` 已经落位，来路信息只剩 path 里有。也别用 `path.find(cell)` 回头找，
	# 路径重复经过同一格时会取到第一处（虽然正常移动不会重复，但没有理由留这个坑）。
	var hit_prevs: Array[Vector2i] = []
	for i in range(1, path.size()):
		var c: Vector2i = path[i]
		if state.trap_fields.has(c):
			hit_cells.append(c)
			hit_prevs.append(path[i - 1])
	for hi in hit_cells.size():
		if p.health <= 0:
			break
		_trigger_trap(hit_cells[hi], p, hit_prevs[hi])
	# R733（与漩涡同一条根因）：`_trigger_trap()` 里只 `_hit_unit()` 扣血，
	# 打死人不收尾 —— 单位会顶着负血留在场上（`move()` 里那句 `if p.health <= 0: return`
	# 只是「别再往下结算」，不是清理）。循环外收一次，且放在 `_apply_frozen` /
	# 禁足 / 挂毒都判过 `p.health > 0` 之后，不会打断那些附带效果。
	_destroy_dead()


func _trigger_trap(cell: Vector2i, p: Placement, prev_cell:= Vector2i(-1, -1)) -> void:
	var id := int(state.trap_fields.get(cell, -1))
	if id <= 0:
		return
	var t: TrapData = TrapRepo.load_json().get_trap(id)
	if t == null:
		state.trap_fields.erase(cell)
		return
	# 先摘掉再结算：结算里可能致死 / 召唤改 board，留在表上会被同一次移动重复触发。
	state.trap_fields.erase(cell)
	_log("陷阱触发：「%s」在 %s 命中 %s" % [t.trap_name, cell, p.card.card_name])
	# R669：触发特效的唯一事件口。必须在伤害之前发 —— 界面要先拿到「哪一格、
	# 哪一种陷阱」，才能把素材图演出和随后 fx_impact 的伤害数字对上（同一帧到达）。
	# 纯视觉事件：不写 state、不掷随机数，回放确定性不受影响。
	action.emit("trap_hit", {"cell": cell, "victim": _cell_of(p), "id": id,
			"name": t.trap_name, "damage": t.damage})
	# R801 爆炸蘑菇（7016）：`blast > 0` = **范围伤害型** —— 上面这笔单体伤害必须跳过，
	# 否则踩上去的单位先吃一次、又落进下面的范围里再吃一次（15 → 30）。
	if t.blast > 0:
		_blast_trap(cell, t)
	else:
		_hit_unit(p, t.damage, "陷阱")
	if t.freeze > 0 and p.health > 0:
		_apply_frozen(p, "陷阱")
	if t.root > 0 and p.health > 0:
		# rooted = 1 是「已挂待生效」：下次 reset_units 转 2 → 那一回合 moved=true 不能移动，
		# end_turn 再 2→0。直接写 2 会让本回合立刻禁足、和「踩到时那一步」冲突。
		p.rooted = 1
		_log("%s 被禁足一回合" % p.card.card_name)
	if t.poison_turns > 1 and p.health > 0:
		# R663（店长 2026-11-13）：毒瓶与毒沼**统一口径**，复用 _apply_poison /
		# _poison_tick，在所属方回合结束结算。踩到时上面已结算 1 次，剩下
		# poison_turns-1 跳走中毒账本（重复施加取伤害高、只刷新持续时间）。
		_apply_poison(p, t.damage, t.poison_turns - 1)
	# R797 河豚（7015）：伤害与附带效果都结算完、人还活着 → 回弹。
	# 放最后而不是最前：它要改 `board`（搬格子），先搬再结算附带效果就得拿新格子重新定位，
	# 白白多一处「搬完忘了改 cell」的坑。
	if t.bounce > 0 and p.health > 0:
		_bounce_unit(p, prev_cell, t)


func _blast_trap(cell: Vector2i, t: TrapData) -> void:
	## R801 爆炸蘑菇 7016 的**范围伤害唯一口**：以触发格为中心、曼哈顿距离 ≤ `t.blast`
	## 的**所有单位**（不分敌我）各吃一次 `t.damage`。
	##   * 「距离 1 = 正交四邻」直接走 `manhattan()`（与 `_slam_cells` / 射程同一个尺），
	##     并且**含中心格自身** —— 踩上去的那位本来就在爆炸范围里，所以
	##     `_trigger_trap()` 必须跳过单体那一笔，否则他吃两遍。
	##   * 只收**场上单位**，不碰 HP 行：这是陷阱不是法术（与 `_blast()` 火球的区别 ——
	##     那个会把半径内最近的 HP 空格也打一格，蘑菇不该越过单位直接掉血）。
	##   * 格子**先排序**再结算：`state.board` 是 Dictionary，遍历顺序不保证，
	##     不排序会让回放的伤害顺序漂（与炮火就位 9273 同一条纪律）。
	##   * 不分敌我 → 己方单位也吃，减伤链照常走 `_hit_unit()`（龟壳 6078 / 能量屏障 /
	##     护盾生成器都生效）。打死人不在这里收尾：`_trap_path_check()` 循环外统一
	##     `_destroy_dead()`，和其余陷阱同一条路。
	var r:= maxi(0, t.blast)
	if r <= 0:
		return
	var cells: Array[Vector2i] = []
	for c: Vector2i in state.board.keys():
		if manhattan(c, cell) > r:
			continue
		if state.unit_at(c) == null:
			continue
		cells.append(c)
	cells.sort()
	var hits:= 0
	for c: Vector2i in cells:
		var u: Placement = state.unit_at(c)
		if u == null or u.health <= 0:
			continue
		_hit_unit(u, t.damage, "陷阱")
		hits += 1
	_log("爆炸蘑菇：%s 爆炸，%d 个单位在范围内（不分敌我）" % [cell, hits])

func _bounce_cell_ok(dst: Vector2i, src: Vector2i, p: Placement) -> bool:
	## 回弹落点判据（唯一口）：在棋盘内、不是原格、没人占、且这一格**允许这个单位站**
	## （对方后排 = 我方 HP 行，`unit_slot_allowed()` 会拦）。
	if dst == src or dst == Vector2i(-1, -1):
		return false
	if dst.x < 0 or dst.x >= FieldState.BOARD_ROWS:
		return false
	if dst.y < 0 or dst.y >= FieldState.BOARD_COLS:
		return false
	if state == null or state.board.has(dst):
		return false
	if state.is_cell_sealed(dst):
		return false      # R839 大蒜：别把人「弹进」封锁格
	return unit_slot_allowed(dst, p.owner)


func _bounce_unit(p: Placement, prev_cell: Vector2i, t: TrapData) -> void :
	## R797 河豚 7015 的**回弹唯一口**。店长口径：
	##   「回到来到这一格前的上一格（仅限正常移动到这里的，用效果直接到这一格的
	##     则往这张卡所属方的方向弹一格）」。
	##   * 正常移动 → `prev_cell` 就是来路，原样弹回去；
	##   * 没有来路 / 来路已被占 / 越界 / 落在禁行行 → 改朝**河豚所属方**弹一格。
	##     河豚是玩家放的 → 己方方向 = 行号 +1（`back_row(SIDE_SELF)` 在 x=5 那一侧）。
	## ⚠️ 落点必须过 `unit_slot_allowed()`：对方后排（我方 HP 行）不许站人，
	##    「弹」和「推」一样要守这条，别指望调用方记得。
	var src:= _cell_of(p)
	if src == Vector2i(-1, -1):
		return
	var dst:= prev_cell
	var why:= "弹回来时的 %s" % str(dst)
	if not _bounce_cell_ok(dst, src, p):
		dst = src + Vector2i(1, 0)
		why = "朝我方方向弹到 %s" % str(dst)
		if not _bounce_cell_ok(dst, src, p):
			_log("河豚：%s 无处可弹，留在原地" % p.card.card_name)
			action.emit("trap_bounce", {"from": src, "to": src, "card": p.card,
					"id": t.id, "blocked": true})
			return
	state.move_unit(src, dst)
	_log("河豚：%s 被%s（%s → %s）" % [p.card.card_name, why, src, dst])
	action.emit("trap_bounce", {"from": src, "to": dst, "card": p.card,
			"id": t.id, "blocked": false})
	# R840b：被弹开时穿过燃烧的横行 → 照样灼烧（陷阱本身仍不连锁触发，只补火墙这一条）。
	var b_path: Array[Vector2i] = [src, dst]
	_fire_wall_pass(b_path)


# R859：`_sleep_armor_tick`（每个自己回合重置 5 点）**已删除** —— 甲壳改成
# 「一上场给一次、不重置」。给甲的口在 `FieldState.place()`（唯一初始化口），
# 脱落的口就是下面的 `_sleep_shed_armor()`。
func _sleep_shed_armor(p: Placement) -> void :
	## 沉睡醒来的**唯一收尾口**：甲壳整个脱落 —— **失去所有护甲**（R859 店长口径），
	## 不是扣一个定值。两个醒来口（`_sleep_tick` 的回合口 / `_demon_duck_hurt` 的受伤口）
	## 都走这里，所以不会出现「被打醒还顶着甲」或「两边各清一次」。
	if p.armor <= 0:
		return
	_log("%s 醒来：甲壳脱落，失去全部 %d 点护甲" % [p.card.card_name, p.armor])
	p.armor = 0


func _sleep_tick(side: String) -> void :
	## 沉睡（恶魔鸭 9116）：**回合递减口**（R122 用户口径「沉睡应该随着回合减少」）。
	## 本方回合结束时，本方还在睡的单位 sleep_left -1；减到 0 就此醒来（下一回合可行动）。
	## ⚠️ 与 R76 的「受伤递减口」`_demon_duck_hurt` **并存**，各减各的：
	##   · 只挨打不过回合 → 挨够 SLEEP_TURNS 下就醒（R76 保留的决策：打它 = 帮它提前醒）；
	##   · 只过回合不挨打 → 过满 SLEEP_TURNS 个自己的回合也一定会醒
	##     （这是 R122 修掉的边界：原来没人打它就永远站着不动）。
	## 两个口减到 0 都走同一句话术（「醒来」），所以不会出现「减到 -1 还睡着」。
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != side or p.sleep_left <= 0:
			continue
		p.sleep_left -= 1
		if p.sleep_left <= 0:
			_log("%s 睡满了本轮，从沉睡中醒来（下一回合可以行动）" % p.card.card_name)
			_sleep_shed_armor(p)
			action.emit("wake", {"cell": cell, "card": p.card, "side": side,
					"hurt": false, "awake": true})
		else:
			_log("%s 仍在沉睡（还剩 %d 点：回合结束 -1，受到伤害也 -1）" % [
					p.card.card_name, p.sleep_left])


func _demon_duck_hurt(p: Placement, cell: Vector2i, dealt:= 1) -> void :
	## 恶魔鸭家族的受伤反应：**受击判定的唯一口**（挂在 _hit_unit 里，
	## 所以普通攻击 / 技能 / 效果 / 直伤全都算，不只是普通攻击）。
	## 按 trait / 显式 id 表分派两种互斥的「挨打反应」：
	##   沉睡（**任何**带「沉睡」trait 的单位：9116 恶魔鸭 / 9241 激光巨炮 …）
	##     → 还在睡：sleep_left -1（受伤口；与回合口 _sleep_tick 并存）；
	##               已醒：只有 9116 有后续反应（见下一条），其它沉睡单位到此为止。
	##      ⚠️ R722：这一条**只属于恶魔鸭这一族**（`SLEEP_WAKE_HURT_IDS`），不是「沉睡」的
	##         通用语义 —— 激光巨炮 9241 也带「沉睡」，给它加反应等于罚玩家拆炮。
	##   反击（9116 恶魔鸭，R953）→ 醒着受伤：对随机一个我方单位造成 2 点伤害
	##     （没有我方单位时直接打我 HP）。**不再加力量**。
	##   复仇（9118 恶魔鸭（复仇））→ **本回合** atk_buff_turn +1（可叠加，回合开始清零）。
	## 都只认 trait / 显式 id 表，所以不会外溢到别的单位。
	if p.card.traits.has(REVENGE_TRAIT):
		_revenge_hurt(p, cell)
		return
	if not p.card.traits.has(FieldState.SLEEP_TRAIT):
		return
	if p.sleep_left > 0:
		# R859：甲壳还在、这一下**完全没打到肉**（`dealt == 0`）→ 不算「挨打」，
		# 沉睡计数不变。开局的自动伤害道具因此打不醒它（只能磨甲）。
		# 判据用「这次实际扣了多少血」而不是「当前 armor 是否 > 0」：
		# 后者在「刚好把甲打穿的那一下」吸收后已经归零，会漏掉一次。
		if dealt <= 0:
			_log("%s 的沉睡甲壳挡住了这一下（沉睡计数不变，护甲 %d）" % [
					p.card.card_name, p.armor])
			return
		p.sleep_left -= 1
		# 受伤口：每次受伤 -1，减到 0 **立刻**恢复行动（R76 口径保留）。
		# R122 补上「回合口」（_sleep_tick 也会 -1）—— 两个口并存，谁先减到 0 谁让它醒。
		if p.sleep_left <= 0:
			_log("%s 被打够次数，从沉睡中醒来（立即可以行动）" % p.card.card_name)
			_sleep_shed_armor(p)
			action.emit("wake", {"cell": cell, "card": p.card, "side": p.owner,
				"hurt": true, "awake": true})
		else:
			_log("%s 被击中：沉睡 -1（还剩 %d 次挨打）" % [p.card.card_name, p.sleep_left])
			action.emit("wake", {"cell": cell, "card": p.card, "side": p.owner,
				"hurt": true, "awake": false})
	elif p.card.id in SLEEP_WAKE_HURT_IDS:
		_demon_duck_retaliate(p, cell)


func _demon_duck_retaliate(p: Placement, cell: Vector2i) -> void :
	## 恶魔鸭 9116（R953 店长口径，替换原「醒着受伤永久 +1 力量」）：
	## 醒着每受一次伤 → 对**随机一个我方单位**造成 DEMON_DUCK_RETALIATE 点伤害；
	## 场上一个我方单位都没有时，这笔伤害**直接落到我方 HP** 上。
	## ⚠️ 只认「受伤」这个口（`_hit_unit` 唯一口）：甲壳 / 沉睡的判据都在调用点之前，
	##    甲没破时根本走不到这里 —— 所以「磨甲不反击」是自然结果，不需要另写开关。
	## ⚠️ 单位那一路走 `_hit_unit`（不传 is_attack）→ 目标照常吃减伤 / 护甲 / 易伤，
	##    与其它「效果伤害」同一口径；**别**直接 `health -= 2`，否则穿透一切防御。
	## ⚠️ 递归安全：候选池只取 SIDE_SELF，恶魔鸭自己（SIDE_OPPONENT）永远不在池里，
	##    所以「反击打到我 → 我再反击」这种链不会出现。
	# R288 同口径：先让玩家看见「是这只鸭子在动」，不然只有一行日志 + 掉血。
	_fx_pulse(cell, p.card, "反击")
	var targets: Array[Placement] = []
	for c: Vector2i in state.board:
		var q: Placement = state.board[c]
		if q != null and q.owner == SIDE_SELF:
			targets.append(q)
	if targets.is_empty():
		_log("%s 反击：场上没有我方单位 → 直接对我方造成 %d 点伤害" % [
				p.card.card_name, DEMON_DUCK_RETALIATE])
		_damage_player(SIDE_SELF, DEMON_DUCK_RETALIATE, p.card.card_name)
		action.emit("demon_retaliate", {"cell": cell, "card": p.card, "to_hp": true,
				"amount": DEMON_DUCK_RETALIATE})
		return
	var pick: Placement = targets[rng.randi_range(0, targets.size() - 1)]
	var at:= _cell_of(pick)
	_log("%s 反击：对 %s 造成 %d 点伤害" % [
			p.card.card_name, pick.card.card_name, DEMON_DUCK_RETALIATE])
	# R961：这一笔伤害是**恶魔鸭自己打出来的** —— 来源格必须传进去。
	# 旧实现只 `_hit_unit(pick, 2, p.card.card_name)`，于是两件事一起坏掉：
	#   ① 反击打死人时 `_credit_kill()` 读不到来源（last_hit_by 是 (-1,-1)），
	#      这笔击杀不算恶魔鸭的 → 界面上「击杀」相关的记账 / 表现整段缺失；
	#   ② 若目标身上还留着上一次普攻的来源，击杀会被**错记给那个单位**。
	_hit_unit(pick, DEMON_DUCK_RETALIATE, p.card.card_name, true, false, -1, -1, cell)
	# R961：反击**是会打死人的**。旧实现调完 `_hit_unit()` 就发事件走了，没有死亡收尾，
	# 于是被打死的我方单位血量已经 <= 0 却仍留在棋盘上（尸体占格），要等别处下一次
	# `_destroy_dead()` 才消失 —— 那期间既不可选也不结算，看起来就像「打不死」。
	# 这里补一次结算：击杀记功、离场记账、胜负判定全部走既有唯一口。
	if pick.health <= 0:
		_destroy_dead()
	action.emit("demon_retaliate", {"cell": cell, "card": p.card, "to_hp": false,
			"to": at, "to_card": pick.card, "amount": DEMON_DUCK_RETALIATE})

func _revenge_hurt(p: Placement, cell: Vector2i) -> void :
	## 恶魔鸭（复仇）9118：每次受伤**同时**吃两条挨打变强（R77 补回被丢掉的那条）：
	##   ① `atk_buff_turn` +1 —— **本回合**力量，可叠加（用 end_turn 的清零天然实现「本回合」）；
	##   ② `end_atk` +1 —— **永久**力量（R953 起 9116 本体改成「反击」，永久加攻只剩这一处）
	## R76 只给了 ①，把恶魔鸭「越打越强、越打越疼」的手感整个丢了 —— 现在两条都在。
	p.atk_buff_turn += REVENGE_ATK_PER_HIT
	p.end_atk += REVENGE_END_ATK_PER_HIT
	var total := p.effective_power()
	_log("%s 复仇：每次受伤本回合 +%d、永久 +%d（累计本回合 +%d，力量 %d）" % [
		p.card.card_name, REVENGE_ATK_PER_HIT, REVENGE_END_ATK_PER_HIT,
		p.atk_buff_turn, total])
	action.emit("demon_revenge", {"cell": cell, "card": p.card,
		"amount": REVENGE_ATK_PER_HIT, "end_amount": REVENGE_END_ATK_PER_HIT,
		"stacked": p.atk_buff_turn, "power": total})


func _enforcer_watch(p: Placement, cell: Vector2i) -> void :
	## 执法者（9223，R502）的「小弟挨打 → 自己变强」。
	## 挨打的单位本身必须是**量产型俄倪厄**（9131）；同侧有几只执法者就各 +1
	## （卡面写的是「自己场上的…受到伤害时」，没有「其他」二字，所以不做互斥）。
	## 加的是 `atk_buff_turn` —— **本回合**力量，与「复仇」9118 走同一条通路，
	## 回合结束由 `end_turn` 的清零分支自然抹掉（不需要另写清除逻辑）。
	## ⚠️ 故意**不塞进 `_demon_duck_hurt`**：那条是按 trait 分派且中途 `return` 的，
	##    塞进去会被「不带复仇 / 沉睡 trait 就早退」吃掉。
	## ⚠️ 只在**活着**的时候调（`_hit_unit` / `_op_deal_damage` 都判了 `health > 0`）：
	##    致命一击算「打死了」，不再给对面白送力量。
	if p == null or p.card == null or p.card.id != ENFORCER_MINION_ID:
		return
	for q: Placement in state.board.values():
		if q.owner != p.owner or q.card == null or q.card.id != ENFORCER_ID:
			continue
		q.atk_buff_turn += ENFORCER_RAGE_PER_HIT
		_log("%s 看到 %s 挨打：本回合力量 +%d（累计 +%d，当前 %d）" % [
				q.card.card_name, p.card.card_name, ENFORCER_RAGE_PER_HIT,
				q.atk_buff_turn, q.effective_power()])
		action.emit("enforcer_rage", {"cell": _cell_of(q), "card": q.card,
				"side": q.owner, "from": cell, "amount": ENFORCER_RAGE_PER_HIT,
				"stacked": q.atk_buff_turn, "power": q.effective_power()})




func _buff_by_surplus_energy(p: Placement, atk_per: int, hp_per: int,
		tag: String, left: int = -1) -> void :
	## R570：「剩余费用每有 1 点 → 力量 +A / 生命 +H（**永久**）」的唯一实现口 ——
	## 地狱猫 8019（+1/+2）与鲜血堡垒 8020（+1/+3）的回合结束结算，以及组合动作
	## `buff_per_energy`，三处共用这一段。
	##
	## ⚠️ 写入的是 `p.end_atk`（永久力量）与 `p.health`（当前血）—— 与母卡原实现一致；
	##    这里**不改** `p.card.health`（血上限），所以不是「永久堆上限」的那种成长。
	## ⚠️ `left` 由调用方传入：`_end_turn_surplus` 已经算好了剩余费用（且含黑暗领主加成），
	##    组合动作没有那一层上下文，传 -1 让它自己读当前费用。
	## ⚠️ 剩余费用 0 → 不结算（不刷「+0」的噪声日志）。
	if left < 0:
		left = state.energy_of(p.owner)
	if left <= 0:
		_log("%s：剩余费用 0 → 本次不成长" % tag)
		return
	var atk_gain := left * atk_per
	var hp_gain := left * hp_per
	if atk_gain <= 0 and hp_gain <= 0:
		return
	p.end_atk += atk_gain
	p.health += hp_gain
	_log("%s：剩余费用 %d → 力量 +%d、生命 +%d（现 %d/%d）" % [
		p.card.card_name, left, atk_gain, hp_gain, p.effective_power(), p.health])
	action.emit("surplus", {"cell": _cell_of(p), "card": p.card, "left": left,
			"atk": atk_gain, "hp": hp_gain, "side": p.owner})


func _end_turn_surplus(side: String) -> void :
	## 「回合结束 · 剩余费用 / 已花费用」系列六张卡的**唯一结算入口**
	## （end_turn 里在费用清零之前调用）。结算顺序是**规则的一部分**，按序：
	##   0) 黑暗领主 8021：在场每一个 → 本方费用 +5（**优先结算**，见下）；
	##   1) 重读剩余费用 left（已含黑暗领主加的 5 点）；
	##   2) 地狱猫 8019 / 鲜血堡垒 8020：场上本方每一个 → 力量 +left×N、生命 +left×M（永久）；
	##   3) 活力转移 9110：left/2（向下取整）结转到**下个回合开始**发放
	##      （state.self_next_energy / opp_next_energy，_begin_turn 发放后清零；多张不叠加）；
	##   4) 暗影之刃 9111：X = **已花掉**的费用（state.*_energy_spent）→ 随机敌人受 X 伤
	##      （与上面几张口径相反：这张卡奖励的是花钱）；
	##   5) 暗影锁链 9112：left/3（向下取整）次，每次把随机一个敌人击退 2 格。
	## 「优先结算」= 第 0 步先跑：黑暗领主给的 5 点会被第 1~5 步一起读到。
	_dark_lord_energy(side)
	# R716：组合产物里「下半 note = 在本回合结束时」的费用回复也在这**同一档** —— 必须在
	# 重读 left **之前**到账，否则地狱猫 / 鲜血堡垒 / 活力转移读不到这 5 点（母卡 8021 口径）。
	_assemble_deferred_turn_end(side)
	var left := state.energy_of(side)
	# 蓄势（9156，R232）：回合结束、费用清零之前 —— 手卡里每张「蓄势」按 left 涨伤害。
	if side == SIDE_SELF:
		_charge_up_grow(left)
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	# 暗影之刃读的是**已花掉**的费用，与 left 无关 —— 必须放在 left<=0 的早退**之前**，
	# 否则「钱刚好花光」这种最常见的情况会把它一并跳过。
	if _zone_has(zone, DARK_BLADE_TRAIT):
		# R846：X = 本回合**已使用的卡牌张数**（不是已花费用了）；回合结束时结算，
		# 所以这一回合打过的每一张都在里面 —— 与费用够不够花完全无关。
		var blade_n: int = state.self_card_plays if side == SIDE_SELF else state.opp_card_plays
		if blade_n <= 0:
			_log("暗影之刃：本回合还没有使用过卡 → 效果落空")
		else:
			_blade_strike(side, blade_n)
	if left <= 0:
		if _zone_has(zone, DARK_CHAIN_TRAIT):
			_log("暗影锁链：剩余费用 0，不足 %d 点 → 本次不触发" % DARK_CHAIN_COST)
		return
	# 夜蚀 8062（R845）：先收集、循环外再结算 —— 群体伤害可能致死并改动 board，
	# 不能在遍历 board 的过程中直接杀（与黑暗扩散 9113 同一条纪律）。
	var night_erosion_units: Array[Placement] = []
	for cell: Vector2i in state.board:
		var p: Placement = state.unit_at(cell)
		if p == null or p.owner != side:
			continue
		# 夜蚀8062（R103 → R845）：**自己回合结束时**，对所有敌人造成 left 点伤害；
		# 这里只登记，真正结算在循环外（见下方 `_night_erosion_strike`）。
		if p.card.traits.has(NIGHT_EROSION_TRAIT):
			night_erosion_units.append(p)
			continue
		if p.card.traits.has(HELL_CAT_TRAIT):
			_buff_by_surplus_energy(p, HELL_CAT_ATK, HELL_CAT_HP, "地狱猫", left)
		elif p.card.traits.has(BLOOD_FORT_TRAIT):
			_buff_by_surplus_energy(p, BLOOD_FORT_ATK, BLOOD_FORT_HP, "鲜血堡垒", left)

	# 夜蚀：场上**每一张**各结算一次（单位各自生效，两站两只就炸两轮），共用同一个 left。
	for ne_p: Placement in night_erosion_units:
		if ne_p.health <= 0:
			continue
		_night_erosion_strike(ne_p, left, side)

	# 活力转移：效果区里有就算（多张不叠加 —— 与自愈/ 魔力核心同一口径）。
	if _zone_has(zone, VITALITY_TRAIT):
		var moved := left / VITALITY_COST
		if moved <= 0:
			_log("活力转移：剩余费用 %d，不足 %d 点 → 本次不结转" % [left, VITALITY_COST])
		else:
			if side == SIDE_SELF:
				state.self_next_energy += moved
			else:
				state.opp_next_energy += moved
			_log("活力转移：剩余费用 %d → 下回合开始时费用 +%d" % [left, moved])

	# 暗影锁链：剩余费用每 3 点 → 把随机一个敌人击退 2 格（**只有效果区有这张卡才触发**）。
	if _zone_has(zone, DARK_CHAIN_TRAIT):
		_dark_chain_pulls(side, left / DARK_CHAIN_COST)

	# 黑暗扩散 9113：剩余费用每 1 点 → 对所有敌人造成 2 点伤害。
	# 放在成长/结转**之后**（同一个 left，不受前面影响），击退之后。
	if _zone_has(zone, DARK_SPREAD_TRAIT):
		_dark_spread_strike(side, left)


func _attack_gain_energy(side: String, attacker: Placement) -> void :
	## 地狱咏唱者 8022 / 黑暗祭坛 8023（trait 咏唱者 / 祭坛）：**攻击时**回复
	## ATTACK_GAIN_ENERGY 点费用。挂在 attack() 与 attack_hp() 尾部 —— 只有真正打出去
	## （通过距离 / 嘲讽校验）才会走到这里，被拒绝的非法攻击不算「攻击时」。
	var gain := 0
	if attacker.card.traits.has(CHANTER_TRAIT) or attacker.card.traits.has(ALTAR_TRAIT):
		gain = ATTACK_GAIN_ENERGY
	if gain <= 0:
		return
	if side == SIDE_SELF:
		state.energy += gain
	else:
		state.opp_energy += gain
	_log("%s 攻击时：费用 +%d（当前 %d）" % [
		attacker.card.card_name, gain, state.energy_of(side)])
	action.emit("attack_energy", {"name": attacker.card.card_name,
			"amount": gain, "side": side})


func _dark_spread_strike(side: String, left: int) -> void :
	## 黑暗扩散 9113（R57）：剩余费用每 1 点 → 对**所有**敌人造成 2 点伤害。
	## 走通用 _hit_unit（不套 _spell_dmg：这是效果卡不是技能）+ _destroy_dead；
	## 后排单位被打破时按通用溢出规则漏到玩家 HP（与其他 AoE 同一口径）。
	if left <= 0:
		_log("黑暗扩散：没有剩余费用 → 本次不结算")
		return
	var dmg := left * DARK_SPREAD_PER_ENERGY
	var foes: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var q: Placement = state.unit_at(cell)
		if q != null and q.owner != side and q.health > 0:
			foes.append(cell)
	if foes.is_empty():
		_log("黑暗扩散：场上没有敌人，效果落空（剩余费用 %d）" % left)
		return
	var total := 0
	_begin_hp_once()
	for cell: Vector2i in foes:
		var q: Placement = state.unit_at(cell)
		if q == null or q.health <= 0:
			continue
		_hit_unit(q, dmg, "黑暗扩散")
		total += 1
	_destroy_dead()
	_end_hp_once()
	_log("黑暗扩散：剩余费用 %d → 对 %d 个敌人各造成 %d 点伤害"
			% [left, total, dmg])
	action.emit("dark_spread", {"dmg": dmg, "left": left, "hits": total, "side": side})


func _soul_harvest_gain(attacker: Placement, killed_name: String) -> void :
	## 灵魂收割者 9233（R504 → R845）：**击杀单位时** → 回复 SOUL_REAPER_ENERGY 点费用
	## + 抽 SOUL_REAPER_DRAW 张牌（R845 用户口径；原来那条「生命回满」**整条删除**）。
	##   * 费用直接进本方池 —— 与活力转移 9110 / 契约签订者 8024 / 影袭 9120 回费同口径
	##     （不污染 `*_energy_spent`，允许当回合超额）；
	##   * 抽牌是**玩家侧收益** —— 敌方 AI 用这张卡只拿费用（与起手式 9119 同口径）；
	##   * 触发点在 `_reap()` **之后**：死亡结算已经完成，不会插进伤害链中间。
	if attacker.owner == SIDE_SELF:
		state.energy += SOUL_REAPER_ENERGY
	else:
		state.opp_energy += SOUL_REAPER_ENERGY
	var drawn := 0
	if attacker.owner == SIDE_SELF:
		drawn = _draw_many(SOUL_REAPER_DRAW)
	_log("灵魂收割者：击杀 %s → 费用 +%d、抽 %d 张（当前费用 %d）" % [
			killed_name, SOUL_REAPER_ENERGY, drawn, state.energy_of(attacker.owner)])
	action.emit("soul_harvest", {"cell": _cell_of(attacker), "card": attacker.card,
			"energy": SOUL_REAPER_ENERGY, "draw": drawn, "health": attacker.health})


func _night_erosion_strike(p: Placement, left: int, side: String,
		per: int = NIGHT_EROSION_PER_ENERGY) -> void :
	## 夜蚀 8062（R103 → R845，2 费史诗盟友 3/9/程1/速1）：自己回合结束时，
	## 对**所有敌人**造成 X = **剩余费用** 点伤害。
	##
	## 口径与黑暗扩散 9113 同构：
	##   * 走通用 `_hit_unit`（**不套** `_spell_dmg`：这是单位效果不是技能，不吃荧光草那类
	##     技能加伤），致死统一交 `_destroy_dead()`；后排被打穿按通用溢出规则漏到玩家 HP；
	##   * 收集完再结算（`_hit_unit` 可能致死并改动 board，不能在遍历里直接杀）；
	##   * 场上没有敌人 → 落空，**不补直击**（与黑暗扩散一致，也避免「空场打脸」这种白拿）；
	##   * 剩余费用 0 → 不结算（调用方已在 `left <= 0` 早退，这里再兜一次）。
	if left <= 0:
		_log("%s：剩余费用 0 → 本次不结算" % p.card.card_name)
		return
	var dmg: int = left * per
	var foes: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var q: Placement = state.unit_at(cell)
		if q != null and q.owner != side and q.health > 0:
			foes.append(cell)
	if foes.is_empty():
		_log("%s：场上没有敌人 → 夜蚀落空（剩余费用 %d）" % [p.card.card_name, left])
		return
	var total := 0
	_begin_hp_once()
	for cell: Vector2i in foes:
		var q: Placement = state.unit_at(cell)
		if q == null or q.health <= 0:
			continue
		_hit_unit(q, dmg, "夜蚀")
		total += 1
	_destroy_dead()
	_end_hp_once()
	_log("%s：剩余费用 %d → 对 %d 个敌人各造成 %d 点伤害"
			% [p.card.card_name, left, total, dmg])
	action.emit("night_erosion", {"cell": _cell_of(p), "card": p.card,
			"amount": dmg, "left": left, "hits": total, "side": side})


func _endless_dark(side: String) -> void :
	## 无尽黑暗 9114（R70 改）：**每回合抽牌之后**，玩家**强制从手牌里选 1 张弃掉**
	##（**不能不选**），然后获得 2 点费用。挂在 _begin_turn 抽牌分支之后
	##（选的就是本回合刚抽到的牌）。
	## R70 变化：原来这里是「**随机**弃 1 张」；现在改成开选牌面板，由玩家点一张。
	##   - 手牌为空 → 没有可选的牌 → **本回合不弃也不给费用**（不给白拿的 2 费）。
	##   - 敌方侧没有真实手牌（只记张数）→ 对称保留：只结算费用那半边，不开面板。
	##   - 效果区多张不叠加（只触发一次）。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	if not _zone_has(zone, ENDLESS_DARK_TRAIT):
		return
	if side != SIDE_SELF:
		# 敌方侧对称：没有真实手牌可「选」，只给费用那半边。
		state.opp_energy += ENDLESS_DARK_ENERGY
		_log("无尽黑暗：敌方回合，费用 +%d（当前 %d）" % [
				ENDLESS_DARK_ENERGY, state.energy_of(side)])
		action.emit("endless_dark", {"dropped": 0, "names": [],
				"energy": ENDLESS_DARK_ENERGY, "side": side, "pending": false})
		return
	if state.hand.is_empty():
		_log("无尽黑暗：手牌为空，没有可弃的牌 → 本回合不弃也不给费用")
		action.emit("endless_dark", {"dropped": 0, "names": [],
				"energy": 0, "side": side, "pending": false})
		return
	# 开选牌面板：费用**等选完再给**（选牌面板期间不给费用，避免「先拿钱再选」）。
	endless_pending = true
	_log("无尽黑暗：从手牌中选择 1 张弃掉（不能不选）→ 之后费用 +%d"
			% ENDLESS_DARK_ENERGY)
	action.emit("endless_dark", {"dropped": 0, "names": [],
			"energy": ENDLESS_DARK_ENERGY, "side": side, "pending": true})


func endless_abort() -> void:
	## R376：**兜底落空** —— 待选状态下已经没有可弃的牌了（手牌被别的东西抽干 /
	## 被事件吃掉），就把待选收掉：不弃、不给费。
	## 没有这一条的话，「pending 挂着 + 手牌空 + 面板是个空网格」三件事凑在一起，
	## 就是「面板点不动、回合也结束不了」的死锁（用户报的现象）。
	if not endless_pending:
		return
	endless_pending = false
	_log("无尽黑暗：没有可弃的牌 → 本回合不弃也不给费用")
	action.emit("endless_dark", {"dropped": 0, "names": [], "energy": 0,
			"side": SIDE_SELF, "pending": false})


func endless_options() -> Array[int]:
	## 无尽黑暗：可弃的手牌下标（面板用；空数组 = 本回合没有待弃的牌）。
	if not endless_pending:
		return []
	var out: Array[int] = []
	for i in state.hand.size():
		out.append(i)
	return out


func endless_pick(hand_index: int) -> bool:
	## 无尽黑暗：玩家点掉一张手牌 → 真的弃掉 + 拿到费用，面板关闭。


	if not endless_pending:
		return false
	if hand_index < 0 or hand_index >= state.hand.size():
		return false
	var c: CardData = state.hand[hand_index]
	state.hand.remove_at(hand_index)
	state.discard.append(c)
	endless_pending = false
	state.energy += ENDLESS_DARK_ENERGY
	_log("无尽黑暗：弃掉 %s → 费用 +%d（当前 %d）" % [
			c.card_name, ENDLESS_DARK_ENERGY, state.energy])
	action.emit("endless_pick", {"card": c, "energy": ENDLESS_DARK_ENERGY})
	return true


func _rebirth_tick(side: String) -> void:
	## 新生（9148，R222，森林精魄·史诗）：**抽牌之后**，按效果区张数逐份结算 ——
	## 每份「从手牌选 1 张**消失**（本场对战移除：不进手牌也不进弃牌区）→ 随机一张
	## **本职业奖励卡牌**加入手牌」。手牌为空 → 没有可消失的牌 → 整条落空。
	## 敌方侧没有真实手牌（只记张数）→ 对称落空，不开面板。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var copies:= _trait_copies(zone, REBIRTH_TRAIT)
	if copies <= 0:
		return
	if side != SIDE_SELF:
		# 敌方侧对称：没有真实手牌可「选」→ 整条效果落空。
		_log("新生：敌方回合没有真实手牌 → 效果落空")
		return
	if state.hand.is_empty():
		_log("新生：手牌为空，没有可消失的牌 → 本回合不触发")
		action.emit("rebirth", {"pending": false, "copies": copies,
				"remaining": 0, "names": []})
		return
	# 开选牌面板：**不能不选**（与无尽黑暗 / 复活术同款），随机卡等选完再给。
	rebirth_remaining = copies
	rebirth_pending = true
	_log("新生：效果区 %d 张 → 待消失 %d 张手牌，每张换一张随机本职业奖励卡"
			% [copies, copies])
	action.emit("rebirth", {"pending": true, "copies": copies,
			"remaining": copies, "names": []})


func rebirth_options() -> Array[int]:
	## 新生的面板候选：**全部**手牌（业务下标 = 手牌下标；空数组 = 没有待办）。
	if not rebirth_pending:
		return []
	var out: Array[int] = []
	for i in state.hand.size():
		out.append(i)
	return out


func rebirth_pick(hand_index: int) -> bool:
	## 新生：玩家点掉一张手牌 → 它**本场对战消失**（void_count/void_cards，
	## 与专注 9122 / 负重减轻 8066 同口径），然后随机一张**本职业奖励卡牌**加入手牌
	##（无尽加护 9061 同口径：`reward_pool_for(player_class)`，走引擎 rng → 回放可复现）。
	## 效果区几张新生就逐张来（rebirth_remaining 计数，与专注 / 拒绝命运同口径）。
	if not rebirth_pending:
		return false
	if hand_index < 0 or hand_index >= state.hand.size():
		return false
	var c: CardData = state.hand[hand_index]
	state.hand.remove_at(hand_index)
	state.void_count += 1   # R140：消耗区计数（新生从手牌抹除）
	state.void_cards.append(c)
	rebirth_remaining -= 1
	var given_name:= ""
	var repo:= CardRepo.load_json()
	if repo == null:
		_log("新生：%s 消失（卡库读取失败，未加入随机卡）" % c.card_name)
	else:
		var pool: Array[CardData] = repo.reward_pool_for(RunState.player_class)
		if pool.is_empty():
			_log("新生：%s 消失（本职业奖励池为空，没有可加入的牌）" % c.card_name)
		else:
			var pick: CardData = pool[rng.randi_range(0, pool.size() - 1)]
			var copy := _new_own_card(pick)
			# R299：手牌满 → 直接进弃牌区（不再「本次不加入」白丢）
			_grant_to_hand(copy, "新生")
			given_name = copy.card_name
			_log("新生：%s 消失 → 随机一张「%s」加入手牌" % [c.card_name, given_name])
	action.emit("rebirth_pick", {"card": c, "given": given_name})
	if rebirth_remaining <= 0:
		rebirth_pending = false
		rebirth_remaining = 0
	elif state.hand.is_empty():
		# 手牌被选空了 → 剩余份额作废（面板不能空转着让玩家干等）。
		_log("新生：手牌已空，剩余 %d 份额作废" % rebirth_remaining)
		rebirth_remaining = 0
		rebirth_pending = false
	return true


func _zone_has(zone: Array[CardData], tname: String) -> bool :
	## 效果区里是否有该词条的效果卡（**多张不叠加** —— 语义是「有没有」，不是「有几张」）。
	for c: CardData in zone:
		if c.traits.has(tname):
			return true
	return false


func _zone_count(zone: Array[CardData], tname: String) -> int :
	## 效果区里有**几张**该词条的效果卡（R504 恐惧化身 / 噩兆）。
	## 与 `_zone_has()` 并列而不合并：大多数效果卡的语义是「有没有」（不可叠加），
	## 只有卡面明确写了叠加的才该来这里数张数。
	var n := 0
	for c: CardData in zone:
		if c.traits.has(tname):
			n += 1
	return n


func _dark_lord_energy(side: String) -> void :
	## 黑暗领主（8021，R56）：本回合结束时，场上本方每一个黑暗领主给自己 +5 费用。
	## 这是整个「回合结束」结算的**第一步**（优先结算）—— 加上的 5 点会被随后
	## 地狱猫/鲜血堡垒/活力转移/暗影锁链一起读到（它们读的是加完之后的剩余费用）。
	var gained := 0
	for p: Placement in state.board.values():
		if p.owner == side and p.card.traits.has(DARK_LORD_TRAIT):
			gained += DARK_LORD_ENERGY
	if gained <= 0:
		return
	if side == SIDE_SELF:
		state.energy += gained
	else:
		state.opp_energy += gained
	_log("黑暗领主：本回合结束，费用 +%d（优先结算，当前 %d）"
			% [gained, state.energy_of(side)])
	action.emit("dark_lord", {"amount": gained, "side": side})


func _blade_strike(side: String, dmg: int) -> void :
	## 暗影之刃（9111，R56 → R846）：对**随机一个敌人**造成 dmg 点伤害
	## （dmg = 本回合已使用的卡牌张数，见 `_end_turn_surplus` 的调用点）。
	var foes: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var q: Placement = state.unit_at(cell)
		if q != null and q.owner != side and q.health > 0:
			foes.append(cell)
	if foes.is_empty():
		_log("暗影之刃：场上没有敌人，效果落空")
		return
	var tgt: Vector2i = foes[rng.randi_range(0, foes.size() - 1)]
	var foe: Placement = state.unit_at(tgt)
	var src := foe.card.card_name
	var real := _hit_unit(foe, dmg, "暗影之刃")
	_destroy_dead()
	_log("暗影之刃：本回合已用 %d 张卡 → 随机一个敌人（%s）受到 %d 点伤害"
			% [dmg, src, real])
	action.emit("dark_blade", {"cell": tgt, "dmg": real, "side": side})


func _dark_chain_pulls(side: String, times: int) -> void :
	## 暗影锁链（9112，R56）：剩余费用每 3 点一次，把**随机一个敌人**击退 2 格；
	## 每次独立随机选目标（可能多次打同一个）。走通用 _knockback（会被己方单位挡下）。
	if times <= 0:
		_log("暗影锁链：不足 %d 点剩余费用 → 本次不触发" % DARK_CHAIN_COST)
		return
	var pulled := 0
	for i in times:
		var foes: Array[Vector2i] = []
		for cell: Vector2i in state.board:
			var q: Placement = state.unit_at(cell)
			# R277：免疫位移的单位不进候补 —— 否则随机抽中它等于白耗一次击退。
			if q != null and q.owner != side and q.health > 0 \
					and not q.card.traits.has(DISPLACE_IMMUNE_TRAIT):
				foes.append(cell)
		if foes.is_empty():
			_log("暗影锁链：场上没有敌人，第 %d/%d 次落空" % [i + 1, times])
			break
		var tgt: Vector2i = foes[rng.randi_range(0, foes.size() - 1)]
		var res := _knockback(side, tgt, DARK_CHAIN_STEPS)
		if not res.contains("被挡住"):
			pulled += 1
	_log("暗影锁链：剩余费用换算 %d 次击退（每次 %d 格），实际移动 %d 次"
			% [times, DARK_CHAIN_STEPS, pulled])
	action.emit("dark_chain", {"times": times, "moved": pulled, "side": side})


func _ensure_opening_card(card_id: int) -> void :
	## 警觉（9109，R54）「第一个回合必定抽到」：抽牌前把牌库里那张挪到**牌库顶**
	## （draw() 从尾部取）→ 本回合抽的 5 张必定含它。不动随机源 → 回放复现不受影响。
	for i in state.deck.size():
		if state.deck[i].id == card_id:
			var c: CardData = state.deck[i]
			state.deck.remove_at(i)
			state.deck.append(c)
			_log("警觉：置于牌库顶（第 1 回合必定抽到）")
			return


func _ensure_opening_enchanted() -> void :
	## R229「起手」附魔：把牌库里带这个附魔的卡全部挪到**牌库顶**
	##（draw() 从尾部取 → 本回合抽的牌必定含它们），与警觉 9109 同口径、不动随机源。
	## ⚠️ 多张都带 → 逐张挪（倒序遍历，保持相对顺序）；起手只抽
	##    `FieldState.HAND_DRAW_PER_TURN` 张，带附魔的卡多于这个数时只有前几张必定到手。
	var moved: int = 0
	for i in range(state.deck.size() - 1, -1, -1):
		var c: CardData = state.deck[i]
		if c != null and c.enchant == ENCHANT_OPENING:
			state.deck.remove_at(i)
			state.deck.append(c)
			moved += 1
	if moved > 0:
		_log("起手附魔：%d 张卡置于牌库顶（第 1 回合必定抽到）" % moved)




func pass_attack(cell: Vector2i, side:= SIDE_SELF) -> void :
	var p:= state.unit_at(cell)
	if p == null or p.owner != side or p.tapped or not p.moved:
		return
	_tap(p, "放弃攻击")


func _trample_chain(attacker: Placement, foe_side: String, from_cell: Vector2i,
		remaining: int, src: Vector2i) -> Array:
	## R225 践踏：击杀后的溢出伤害沿**同一列**继续往深处传 —— 逐个结算同列的下一个
	## 敌对单位（空格跳过），打死一个就把剩余伤害继续往下传；遇见没打死的 → 停；
	## 整列打穿 → 返回 [剩下的伤害, 最后一个被击穿的单位名]
	##（调用方拿它直击对方 HP；名字用于播报「打穿的是谁」，没穿到人就返回空串）。
	## 「深处」= 从被击杀的格子继续**远离攻击者**的方向（行号差的正负）。
	## ⚠️ 坐标是 `Vector2i(行, 列)` —— 同列 = 同一个 `y`，行号往对方半场推。
	## ⚠️ 只认 `foe_side` 的单位（同列的己方单位不会被误伤）。
	## ⚠️ 每段都走 `_hit_unit(..., is_attack = true)` = 与那一下普通攻击同口径
	##    （侦察塔光环 / 百臂工场「只减攻击」/ 石肤等都照常生效）。
	if attacker == null or remaining <= 0:
		return [remaining, ""]
	var step: int = 0
	if from_cell.x > src.x:
		step = 1
	elif from_cell.x < src.x:
		step = -1
	else:
		return [remaining, ""]    # 同一行（理论上不会发生）：不再往下传
	var pierced: String = ""
	var cell: Vector2i = from_cell
	while remaining > 0:
		cell = Vector2i(cell.x + step, cell.y)
		if cell.x < 0 or cell.x >= FieldState.BOARD_ROWS:
			break                  # 这一列走到底了 → 剩下的直击 HP
		var next: Placement = state.unit_at(cell)
		if next == null or next.owner != foe_side:
			continue               # 空格 / 同列的自己人 → 继续往深处找
		var hp_before: int = next.health
		var dmg: int = _hit_unit(next, remaining, "战斗", true, true, -1, -1, src)
		_log("践踏：%d 点溢出沿同列传给 %s（造成 %d 点伤害）" % [
				remaining, next.card.card_name, dmg])
		action.emit("trample_hit", {"cell": cell, "side": next.owner, "amount": dmg,
				"name": next.card.card_name, "src": src,
				"atk_name": attacker.card.card_name, "from": from_cell})
		pierced = next.card.card_name
		if next.health > 0:
			return [0, pierced]    # 没打死 → 溢出到此为止（它吃满）
		# R469：超负荷被击穿不算死 → 负数存活，溢出就到此为止（卡面「伤害不会溢出」）。
		if not _reap(cell):
			return [0, pierced]
		var over: int = dmg - maxi(hp_before, 0)
		remaining = over
	return [remaining if remaining > 0 else 0, pierced]


func attack(src: Vector2i, dst: Vector2i, side:= SIDE_SELF) -> void :
	if _assemble_busy():
		return



	var attacker:= state.unit_at(src)
	var defender:= state.unit_at(dst)
	if attacker == null or attacker.owner != side or attacker.tapped:
		return
	if defender == null or defender.owner == side:
		return
	if not attack_targets(src, side, attacker.card).has(dst):
		_log("%s 打不到 %s（不在攻击距离内）" % [attacker.card.card_name, dst])
		return
	if not _taunt_ok(src, side, attacker.card, dst):
		var tn:= _taunt_targets(src, side, attacker.card)
		_log("射程内有嘲讽单位（%s），必须先攻击它" % state.unit_at(tn[0]).card.card_name)
		return
	_assemble_execute(defender, dst, "attacked")
	if state.unit_at(src) != attacker or state.unit_at(dst) != defender:
		return
	# ── R957i 聚能塔 9300：攻击**作为代替** ──────────────────────────────────
	# 卡面「攻击时，作为代替，将抽牌库一张「聚能炮击」对目标打出」——
	# 「作为代替」= 这一整次攻击改由那一发炮击结算，塔自身的力量不参与，
	# 所以在这里**接管并 return**，不进入下面的普攻链（伤害加成 / 背击 / 击退 / 践踏 / 溢出）。
	# 位置挑在 `_assemble_execute(..., "attacked")` **之后**：被攻击方的「被攻击时」组合
	# 触发对这一发同样成立（炮弹确实打在这个目标身上）。
	if attacker.card.id == CANNON_TOWER_ID:
		_cannon_tower_attack(attacker, dst, side)
		_check_game_over()
		return
	var atk_power:= attacker.effective_power() + _turn_dmg_bonus(side)\
	+ _ally_dmg_bonus(attacker.card, side)
	var hp_before:= defender.health
	var armor_before := defender.armor
	# ── R937 喷气机甲（9296）：**攻击单位时先击退 1 格，再造成伤害** ──
	# 卡面顺序是「击退 → 伤害 → 眩晕」，所以位移必须排在 `_hit_unit` 之前。
	# 位移走唯一口 `_knockback()`：位移免疫 / 被己方单位挡住 / 行边界非法落点全部自动生效，
	# 移不动就只是「没推走」，不额外补伤害（与「击退 9004」的撞击伤害是两回事）。
	# 方向取「远离攻击者」的主轴：正面攻击 = 朝目标方后排，纵向贴脸时横推一格。
	# ⚠️ 击退后目标**换了格子** → `dst` 必须跟着改；否则后面的 `_reap(dst)` / 践踏溢出 /
	#    飘字全落在旧格上（那儿已经没有单位了）。
	var jet_mech:= attacker.card.traits.has(JET_MECH_TRAIT)
	if jet_mech:
		var jdir:= Vector2i(1 if dst.x > src.x else -1, 0)
		if dst.x == src.x:
			jdir = Vector2i(0, 1 if dst.y > src.y else -1)
		_log("喷气机甲：%s" % _knockback(defender.owner, dst, JET_KNOCKBACK_STEPS, jdir))
		var jcell:= _cell_of(defender)
		if jcell != Vector2i(-1, -1) and jcell != dst:
			dst = jcell
	# R503 恐惧之影（9228）：**被标记的敌人**对这张卡造成的伤害减半（去尾、至少 1）。
	# 挂在这里（普攻结算前）而不是 `_unit_damage_taken()`：那条通道没有「谁打的」这个信息。
	if defender.card.id == FEAR_SHADOW_ID and _on_mark(attacker):
		var fs_before := atk_power
		atk_power = maxi(1, atk_power / 2)
		_log("恐惧之影：标记单位 %s 的攻击 %d → %d（减半）" % [
			attacker.card.card_name, fs_before, atk_power])
	# R797 龟壳：普攻落地的**置位口**之一（另一处是 `attack_hp()`）。
	# 挂在这里而不是函数开头：射程 / 嘲讽 / 组装任何一步提前 return 都不算「攻击过」。
	attacker.attacked_prev_turn = true
	# R930 背击：同列 + 位于目标背后 → 这一击的伤害按卡面倍率放大。
	# 乘的是**局部变量** `atk_power`：不改卡面、不改 Placement，所以
	# 「造成伤害增加为本次攻击」自然成立（转发 / 连击 / 多段进来都不会再乘一次）。
	# ⚠️ 位置必须在上面所有加成 / 减半之后 —— 卡面写的是「造成的伤害」，
	#    也就是最终要落到目标身上的那一笔。
	var bs_on := false
	if attacker.card.traits.has(BACKSTAB_TRAIT) and backstab_ok(src, dst, defender.owner):
		bs_on = true
		var bs_mult:= backstab_mult(attacker.card)
		if bs_mult > 1:
			var bs_before:= atk_power
			atk_power *= bs_mult
			_log("%s 背击：伤害 %d → %d（×%d）" % [
					attacker.card.card_name, bs_before, atk_power, bs_mult])
	var def_dmg:= _hit_unit(defender, atk_power, "战斗", true, true, -1, -1, src)
	# R937 喷气机甲：伤害结算后**再**眩晕 1 回合（卡面顺序：击退 → 伤害 → 眩晕）。
	# 走 `_apply_stun` 唯一口 —— `stun_left` 由 `reset_units` 递减，只挡目标的一个自己回合。
	# 判据看它还在不在场上：被这一刀打死的单位不再挂眩晕（否则日志里会出现「尸体被眩晕」）。
	if jet_mech and state.board.has(_cell_of(defender)):
		_apply_stun(defender, attacker.card.card_name)
	# R504 厄运的使者（9232）：攻击**被标记的**敌人 → 自己回复 3 点生命。
	# 判据取在扣血之后、`_reap` 之前：单位一被销毁 `_cell_of()` 就不可靠了（标记本身还在那格）。
	if attacker.card.id == DOOM_HERALD_ID and _on_mark(defender):
		var dh_before := attacker.health
		attacker.health = mini(attacker.card.health, attacker.health + DOOM_HERALD_HEAL)
		if attacker.health != dh_before:
			_log("厄运的使者：打在标记上 → 回复 %d 点生命（%d → %d）" % [
				attacker.health - dh_before, dh_before, attacker.health])
			action.emit("doom_herald_heal", {"cell": src, "card": attacker.card,
				"amount": attacker.health - dh_before, "health": attacker.health})
	# R504 灵魂收割者（9233）：每次打中被标记的敌人 → 此卡费用**永久** -1（本局一直累加）。
	# 存 `state.card_discount`（与陨石术 9077 同一张表）：键是**这一张卡的实例**，
	# 所以单位被打回手卡之后（思想钢印 6036 那类）价格仍然是降过的。
	if attacker.card.id == SOUL_REAPER_ID and _on_mark(defender):
		var sr_was := int(state.card_discount.get(attacker.card, 0))
		state.card_discount[attacker.card] = sr_was + SOUL_REAPER_DISCOUNT
		_log("灵魂收割者：打在标记上 → 此卡费用永久 -%d（累计 -%d）" % [
			SOUL_REAPER_DISCOUNT, sr_was + SOUL_REAPER_DISCOUNT])
	# R341 惊奇盒子（9179）：**被攻击时**给攻击者挂「眩晕」（下个自己回合不能行动）。
	# ⚠️ 不判「盒子还活着」：它只有 1 血，任何攻击都会把它打掉 —— 判存活等于这条效果永不触发。
	# ⚠️ 放在 `_destroy` 之前：盒子被打死后就没有「被攻击时」这个时机了。
	if defender.card.traits.has(STUN_BOX_TRAIT):
		_apply_stun(attacker, "惊奇盒子")
	# 场地卡**不是单位**（不在 board 里），所以打不到、也不会被「攻击即死」；
	# R503 起踩场地也不再有任何结算（陷阱机制整套移除），这里自然没有分支。
	# R225：践踏 → 击杀的溢出伤害不丢（沿击杀目标那一列继续传下去）；
	# 非践踏保持原规则：只有被击穿的是对方**后排**单位，溢出才漏到 HP。
	# R356：启示者阶段 2 起自带「践踏」（阶段效果，不烤进 CardData → 这里补一条判据）。
	# ⚠️ R439（用户口径「第三阶段去除践踏」）：判据必须是 `== 2`，**不许 `>= 2`** ——
	#    卡面第三阶段没写践踏，`>= 2` 等于让阶段 3 白拿一条卡面没有的效果。
	#    与电磁屏障那条（14407 行 `defender.boss_phase == 2`）同源，两条一起守住。
	var trample: bool = attacker.card.traits.has(TRAMPLE_TRAIT) or attacker.boss_phase == 2
	var overflow:= 0
	if def_dmg > hp_before and (trample or dst.x == back_row(defender.owner)):
		overflow = def_dmg - maxi(hp_before, 0)
	_log("%s 攻击 %s：对方 -%d 生命" % [
		attacker.card.card_name, defender.card.card_name, def_dmg])
	action.emit("attack", {"src": src, "dst": dst, "damage": def_dmg,
		"armor_lost": maxi(0, armor_before - defender.armor),
		"side": side, "overflow": overflow, 
		"atk_name": attacker.card.card_name, "def_name": defender.card.card_name})
	# R469：走 `_reap()` 而不是 `_destroy()` —— 超负荷单位被打穿不算死（负数存活），
	# 且「伤害不会溢出」。以前这里直接 `_destroy(dst)`，于是战场上一刀就没了、
	# 溢出还照常漏到玩家 HP（城墙站我方 HP 行被打穿 = 当场消失 + 漏 9 点）。
	if defender.health <= 0 and _reap(dst):
		# R504 → R845 灵魂收割者（9233）：击杀单位 → **回复 2 点费用 + 抽 2 张牌**
		# （R845 用户口径；原来那条「生命回满」整条删除）。
		# ⚠️ 抽牌是**玩家侧收益** —— 敌方 AI 用这张卡只拿费用（与起手式 9119 同口径）。
		if attacker.card.id == SOUL_REAPER_ID:
			_soul_harvest_gain(attacker, defender.card.card_name)
		# R225：践踏 —— 先把溢出伤沿同列逐个击穿，打穿整列后剩下的才轮到 HP。
		var pierced_name: String = defender.card.card_name
		if overflow > 0 and trample:
			var tr_res: Array = _trample_chain(attacker, defender.owner, dst, overflow, src)
			overflow = int(tr_res[0])
			if str(tr_res[1]) != "":
				pierced_name = str(tr_res[1])   # 播报「打穿的是同列最后一个」
		if overflow > 0:
			var foe:= defender.owner
			_log("溢出伤害：%d 点越过 %s 漏到玩家 HP" % [overflow, pierced_name])
			# R145：先结算、再播出 —— `amount` 报实际掉血（溢出也可能被石肤 / 护心压掉）。
			_damage_player(foe, overflow, "溢出")
			action.emit("trample", {"side": foe, "amount": _last_hp_damage, "src": src,
				"dst": dst, "atk_name": attacker.card.card_name,
				"def_name": pierced_name})
	# 启示者阶段 2「电磁屏障」（R356）：**攻击它的单位受到 5 伤**。
	# 位置在「防守方结算完」之后、`_tap` 之前：攻击者若被电死，下面 `board.has(src)` 为假，
	# 自然会跳过「行动完毕」的横置（它已经不在了）。
	# 反伤走 `_hit_unit`（与技能同一口径：吃光环 / 护盾 / 减伤），击杀走 `_destroy_dead`。
	# ⚠️ R420（用户口径「3 阶段不继承二阶段的电磁护盾」）：判据必须是 `== 2`，**不许 `>= 2`**。
	#    阶段 3 的效果卡已经换成「紧急呼叫 9203」，9200 的卡面文案里第三阶段也没有反伤；
	#    与上面「减半 + 塞麻痹」的 `boss_phase == 2` 同源，别再出现「一半还挂着一半关掉」。
	if state.board.has(src) and defender.card.id == REVELATOR_ID and defender.boss_phase == 2:
		var eb:= _hit_unit(attacker, EM_SHIELD_REFLECT, "电磁屏障", false)
		_log("电磁屏障：%s 攻击启示者 → 反受 %d 点伤害" % [attacker.card.card_name, eb])
		action.emit("revelator_shield", {"cell": dst, "src": src, "amount": eb,
				"atk_name": attacker.card.card_name})
		if attacker.health <= 0:
			_destroy_dead()
	# ── R793 刺墙（6073）：己方**工事被普通攻击**时，攻击者受 SPIKE_WALL_DMG 点伤害 ──
	# 挂点与上面「电磁屏障」同一处（防守方结算完、`_tap` 之前），三条理由：
	#   * 排在 `_reap` 之后 —— 工事被一击打穿也照样触发（卡面写「被攻击时」，不是「存活时」）；
	#   * 反伤走 `_hit_unit`（吃光环 / 护盾 / 减伤，与技能同一口径），击杀走 `_destroy_dead`；
	#   * 攻击者被打死时下面 `board.has(src)` 为假，自然跳过横置。
	# ⚠️ 只认**普通攻击**：`attack()` 是普攻唯一的结算口，技能 / 效果打过来不经过这里。
	var spike_wall_ok: bool = (defender.owner == SIDE_SELF
			and defender.card.kind == "工事"
			and RunState.has_relic(SPIKE_WALL_RELIC_ID)
			and _spike_wall_turn != turn_number)
	if state.board.has(src) and spike_wall_ok:
		_spike_wall_turn = turn_number
		var sw:= _hit_unit(attacker, SPIKE_WALL_DMG, "刺墙", false)
		_log("刺墙：%s 攻击工事 %s → 反受 %d 点伤害" % [
				attacker.card.card_name, defender.card.card_name, sw])
		action.emit("spike_wall", {"cell": dst, "src": src, "amount": sw,
				"atk_name": attacker.card.card_name,
				"def_name": defender.card.card_name})
		if attacker.health <= 0:
			_destroy_dead()
	if state.board.has(src):
		if attacker.card.id == LURKER_ID and attacker.ramp_atk > 0:
			attacker.ramp_atk = 0
			_log("潜影者：攻击后力量重置（当前 %d）" % attacker.effective_power())
		_argos_summon(attacker)   # 百眼动员（9142，R174）：攻击单位 → 后排召唤俄倪厄
		_hammer_after_attack(attacker)   # 重锤守卫（9295，R936）：攻击后力量 -1
		_jet_mech_after_attack(attacker)   # 喷气机甲（9296，R939）：攻击后自损 15 点生命
	# ⚠️ R939：自损**可能把它自己耗死**（120 血 ÷ 15 = 8 次）—— 死了就没有「前进 / 背击收尾 /
	#    记账 / 横置」这些后续动作了，所以在 `_tap` 之前再判一次存活。与电磁屏障 / 刺墙反伤
	#    的「先 `_destroy_dead()`、再由 `board.has(src)` 兜住」同形。
	if state.board.has(src):
		# R381 鹅 9187：攻击后「目标后退 1 格 + 自己前进 1 格」（各自判「能不能」）。
		# 放在 `_tap` 之前 —— 前进完再结束行动，落点才是最终位置。
		_goose_lunge(attacker, dst)
		# R930 背击的后续结算（力量减半 / 移速 -1 / 中毒并穿越 / 夜刃再行动）。
		# 放在 `_tap` 之前：夜刃要靠「还没横置」这一拍补行动，蝰蛇要先把落点挪好，
		# 否则 `_tap` 播的是旧格子的位置。
		_backstab_after(attacker, dst, bs_on)
		_attack_gain_energy(side, attacker)   # 地狱咏唱者 8022 / 黑暗祭坛 8023：攻击时 +1 费
		_organ_attack_fetch(attacker)   # 管风琴（9268，R776）：攻击时从卡组取一张技能卡入手
		_assemble_execute(attacker, _cell_of(attacker), "attack")
		_snow_leopard_discount(attacker)   # 雪豹（8081，R446）：攻击时随机一张手牌本回合 -1 费
		_tap(attacker, "行动完毕")
		# R957 游隼 9297：背击得手 → 这张卡返回手卡。
		# 必须排在 `_tap` 之后：先按正常流程横置收尾，再离场（见函数注释）。
		_peregrine_return(attacker, bs_on)
	_check_game_over()


func _snow_leopard_discount(p: Placement) -> void :
	## R446 雪豹（8081，事件「雪豹出现」选项 2）：**攻击时**随机一张手牌**本回合**费用 -1。
	## R569：减费本体抽到唯一口 `_discount_random_hand`（组合动作 `hand_discount` 共用）。
	if p == null or p.owner != SIDE_SELF or p.card.id != SNOW_LEOPARD_ID:
		return
	var pick_name := _discount_random_hand(SNOW_LEOPARD_DISCOUNT, "雪豹")
	if pick_name == "":
		return
	action.emit("snow_leopard", {"id": p.card.id, "name": pick_name,
			"amount": SNOW_LEOPARD_DISCOUNT})


func _discount_random_hand(amount: int, tag: String) -> String:
	## R569：**随机一张手牌，本回合费用 -`amount`**。唯一实现口 —— 雪豹 8081 的
	## 「攻击时随机一张手牌本回合费用 -1」与组合动作 `hand_discount` 共用。
	## 减费走 `state.hand_cost_turn`（回合级临时表：`end_turn` 清空、离手自动恢复原价）
	## —— 与「随心组装 9144」同一张表，别另造一套按卡记账。
	## 候选只取「此刻费用 > 0」的卡：0 费卡减费没有意义，也会把「免费」的记账搅乱；
	## R521 的 X 费同理（费用随剩余行动力浮动，减费对它没有意义）。
	## 返回被减费的卡名；没有候选时返回 ""。
	var cand: Array[CardData] = []
	for c: CardData in state.hand:
		# R624：本回合已经减过费的那张不再进候选（同一张卡一回合只减一次）。
		if not c.x_cost and cost_of(c) > 0 and not _turn_discount_taken(c):
			cand.append(c)
	if cand.is_empty():
		_log("%s：手牌里没有可以减费的卡（每张本回合都已经减过）" % tag)
		return ""
	var pick: CardData = cand[rng.randi_range(0, cand.size() - 1)]
	var now: int = int(state.hand_cost_turn.get(pick, 0)) + amount
	state.hand_cost_turn[pick] = now
	_log("%s：随机手牌「%s」本回合费用 -%d" % [tag, pick.card_name, amount])
	return pick.card_name


func attack_hp(src: Vector2i, dst: Vector2i, side:= SIDE_SELF) -> void :
	if _assemble_busy():
		return
	var attacker:= state.unit_at(src)
	if attacker == null or attacker.owner != side or attacker.tapped:
		return
	var targets:= hp_targets(src, side)
	if targets.is_empty():
		return
	if not targets.has(dst):
		dst = targets[0]
	if not _taunt_ok(src, side, attacker.card, Vector2i(-1, -1)):
		var tn:= _taunt_targets(src, side, attacker.card)
		_log("射程内有嘲讽单位（%s），不能直击 HP" % state.unit_at(tn[0]).card.card_name)
		return
	# R797 龟壳：直击 HP 也算「攻击过」（置位口之二，与 `attack()` 同一句话术）。
	attacker.attacked_prev_turn = true
	var power:= attacker.effective_power() + _turn_dmg_bonus(side)\
	+ _ally_dmg_bonus(attacker.card, side)
	# R145：`dealt` = 真正落到 HP 上的伤害（减伤 / 挡下之后）。0 = 被完全挡下。
	var hp_at_start := state.hp_opponent if side == SIDE_SELF else state.hp_self
	var dealt:= power
	if side == SIDE_SELF:
		var hp_before_atk:= state.hp_opponent
		state.hp_opponent = maxi(0, state.hp_opponent - power)
		RunState.note_damage(hp_before_atk - state.hp_opponent)   # R530
		_log("%s 攻击敌方 HP（从后排 %s）：敌方 -%d，剩余 %d" % [
			attacker.card.card_name, dst, power, state.hp_opponent])
	else:
		if _absorb_by_guard(power):
			dealt = 0
			_log("森林守护盟友替我方挡下 %s 的攻击" % attacker.card.card_name)
		elif _lucky7_active and power > 0:
			# lucky 7（6045，R314）：生效回合 → **免疫所有 HP 伤害**。
			# ⚠️ 普通攻击直击 HP 走的是这里、不是 `_damage_player` —— 少了这一支，
			#    免疫轮里敌人只要还有直击路线就照掉血（`_damage_player` 那边判了也没用）。
			#    与 `_damage_player` 同序：在减伤 / 不锈钢盆**之前**整笔不落地。
			dealt = 0
			_log("lucky 7：本回合免疫 HP 伤害（挡下 %d 点）" % power)
			action.emit("lucky7_immune", {"amount": power})
		else:
			# 荒野形态 6022：每场第一次「普通攻击直击我方 HP」→ 减伤 + 反伤。
			# 只挂在普通攻击这条路径上：技能 / 效果 / 溢出的 HP 伤害都走
			# _damage_player → _hp_damage_taken，不会触发它。
			var self_dmg:= _wild_form_first_hit(attacker, power)
			# R945 本能（9176）：与 `_damage_player` **同一条链、同一格位置** ——
			#   减伤链（荒野形态 / 石肤 / 风暴屏障 / 效果·道具减伤）**之后**、不锈钢盆**之前**。
			# ⚠️ 敌人**普通攻击直击 HP** 走的是本函数、不外包给 `_damage_player`。
			#   R845 只把本能挂在 `_damage_player` 上 → 普攻这一笔整笔绕过它，
			#   而致死的一击多半正是普攻（HP 见底时被打穿）——表面症状就是
			#   「会死的那一下，本能永远不生效」。
			self_dmg = _instinct_absorb(self_dmg)
			# 不锈钢盆（6041，R311）：**代替玩家承受等量伤害**。
			# ⚠️ 与 `_damage_player` 同一条口径（减伤之后、HP 落血之前）——
			#    旧写法只把盆挂在效果 / 溢出路径上，敌人普通攻击直击 HP 时盆白拿。
			var basin_take:= _basin_absorb(self_dmg)
			if basin_take > 0:
				self_dmg -= basin_take
				_log("不锈钢盆挡下 %d 点 → 实际掉血 %d" % [basin_take, self_dmg])
			dealt = self_dmg
			state.hp_self = maxi(0, state.hp_self - self_dmg)
			# R234 止血绷带 6029 / R458 核心 6059：**本场我方 HP 实际损失**的累计。
			# ⚠️ 普通攻击直击 HP 是玩家掉血的主要来源，漏在这里两件道具基本形同虚设。
			if self_dmg > 0:
				state.self_hp_damage_taken += self_dmg
			_log("%s 攻击我方 HP：我方 -%d，剩余 %d" % [
				attacker.card.card_name, self_dmg, state.hp_self])
			if self_dmg > 0:
				_on_self_damaged()
				_on_self_hp_damaged()
	# R145：飘字 / 战斗记录 / 横幅冻结一律用**实际掉的血**（`dealt`）——
	# 石肤 / 荒野形态 / 护心 / 挡下之后只掉 1 点却飘「-12」是错的。
	# `raw` 另存原始攻击力，留给「本该多少」这类显示（目前无人读）。
	action.emit("hp", {"src": src, "dst": dst, "damage": dealt, "raw": power,
		"hp_lost": mini(hp_at_start, dealt),
		"side": side, "atk_name": attacker.card.card_name})
	# ── R796 刺墙扩面（6073）：**HP 被普通攻击**时也反伤 ──
	# 用户口径 R796「工事和 HP 被攻击时」。HP 直击走的是**本函数**（`attack()` 只管单位互殴），
	# 所以反伤必须在 `attack()` 之外再补这一份 —— 只挂 `attack()` 永远等不到直击 HP 这一条。
	# ⚠️ 溢出 / 打穿漏下来的 HP 伤害**不算**：那一笔是「工事被同一次攻击打穿」的余波，
	#    同一次攻击已经在 `attack()` 里反过一次，再算就是一刀两反（5 → 10）。
	# 位置：HP 飘字之后、攻击者的战后触发之前。攻击者被反死 → 直接收工，
	# 不跑下面的潜影者重置 / 自动生成 / `_tap`（对已销毁的单位横置没有意义）。
	# ⚠️ 判据必须是 `board.has(src)`（**格子坐标**）—— `board` 是以 `Vector2i` 为键的表，
	#    传 Placement 进去恒为假，整段静默不执行（R796 首版就踩了这个，测试当场 40 → 40）。
	var spike_hp_ok: bool = (side != SIDE_SELF and state.board.has(src)
			and RunState.has_relic(SPIKE_WALL_RELIC_ID)
			and _spike_wall_turn != turn_number)
	if spike_hp_ok:
		_spike_wall_turn = turn_number
		var sw_hp:= _hit_unit(attacker, SPIKE_WALL_DMG, "刺墙", false)
		_log("刺墙：%s 攻击我方 HP → 反受 %d 点伤害" % [attacker.card.card_name, sw_hp])
		action.emit("spike_wall", {"cell": dst, "src": src, "amount": sw_hp,
				"atk_name": attacker.card.card_name, "def_name": ""})
		if attacker.health <= 0:
			_destroy_dead()
			_check_game_over()
			return
	if attacker.card.id == LURKER_ID and attacker.ramp_atk > 0:
		attacker.ramp_atk = 0
		_log("潜影者：攻击 HP 后力量重置（当前 %d）" % attacker.effective_power())
	_attack_gain_energy(side, attacker)   # 地狱咏唱者 / 黑暗祭坛：直击 HP 也算一次攻击
	_organ_attack_fetch(attacker)   # 管风琴（9268，R776）：直击 HP 也算一次攻击
	_assemble_execute(attacker, _cell_of(attacker), "attack")
	_tap(attacker, "攻击 HP，行动完毕")
	_check_game_over()




func ai_action_queue() -> Array[Vector2i]:
	## R160：行动顺序开关。true 走优化版（角色/让位/多动/开路），false 回滚到原版。
	if AI_QUEUE_USE_OPTIMIZED:
		return _ai_action_queue_optimized()
	return _ai_action_queue_classic()


func _ai_action_queue_classic() -> Array[Vector2i]:
	## 原版行动顺序（R61 及以前）：按位置排序 + 开路射击优先。
	var cells: Array[Vector2i] = []
	if over or current_side != SIDE_OPPONENT:
		return cells
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p.owner == SIDE_OPPONENT and not p.tapped:
			cells.append(cell)

	cells.sort_custom( func(a: Vector2i, b: Vector2i) -> bool:
		if a.x != b.x:
			return a.x > b.x
		return a.y < b.y)
	# 开路射击优先（R61）：攻击距离 ≥ 2 且能一击清除「挡在前排友军路上」的卡 →
	# 提到队首先出手，被挡的友军本回合就能推进。默认仍是「靠前的先行动」。
	var promoted: Array[Vector2i] = []
	for cell in cells:
		var p: Placement = state.board[cell]
		if p.effective_range() >= 2 and _clear_shot_target(cell, p) != null:
			promoted.append(cell)
	if promoted.is_empty():
		return cells
	var rest: Array[Vector2i] = []
	for cell in cells:
		if not promoted.has(cell):
			rest.append(cell)
	return promoted + rest


func _ai_role_priority(card: CardData) -> int:
	## R160：行动顺序角色优先级（越小越先动）。
	## 只按卡面归类，不计算实际场面收益。
	var role := _ai_role(card)
	match role:
		AI_ROLE_ASSAULT:  return 0   # 高速/穿行先占位
		AI_ROLE_SNIPER:   return 1   # 后排输出
		AI_ROLE_GENERIC:  return 2
		AI_ROLE_BRUISER:  return 3   # 高力量近战
		AI_ROLE_SUMMONER: return 4   # 召唤/锻造
		AI_ROLE_GROWTH:   return 5   # 每回合成长
		AI_ROLE_SUPPORT:  return 6   # 治疗/光环
		AI_ROLE_VOLATILE: return 7   # 死亡伤害
		AI_ROLE_TANK:     return 8   # 坦克/工事最后动
	return 9


func _ai_unblocks_ally_now(cell: Vector2i, p: Placement) -> bool:
	## R160：当前位置是否挡在后方未行动友军正前方，且本回合能向前移动让开。
	var behind := Vector2i(cell.x - 1, cell.y)
	if behind.x < 0:
		return false
	var q := state.unit_at(behind)
	if q == null or q.owner != p.owner or q.tapped or q.card.is_fort() or q.effective_speed() == 0:
		return false
	if p.effective_speed() == 0 or p.card.is_fort() or p.moved or p.rooted > 0 or q.rooted > 0:
		return false
	var front := Vector2i(cell.x + 1, cell.y)
	return unit_slot_allowed(front, p.owner) and not state.board.has(front) and not state.is_cell_sealed(front)


func _ai_kill_reward(p: Placement) -> bool:
	var c:= p.card
	return p.forge_period > 0 or c.traits.has(MASS_FORGE_TRAIT) or c.traits.has(KNIGHT_TRAIT) \
			or c.id == SOUL_REAPER_ID or ((c.first_kill_power > 0 or c.first_kill_health > 0) \
			and not _first_kill_growth_done.has(str(c.id)))


func _ai_can_press_hp(cell: Vector2i, p: Placement) -> bool:
	# 先用距离下界剪枝，再检查可达格与嘲讽。
	var gap:= back_row(SIDE_SELF) - cell.x - p.effective_range()
	if gap > p.effective_speed() or taunt_in_range(cell, SIDE_OPPONENT, p.card):
		return false
	if gap <= 0 and not hp_targets(cell, SIDE_OPPONENT).is_empty():
		return true
	if p.moved or p.card.is_fort() or p.rooted > 0:
		return false
	var taunts:= _ai_player_taunts()
	for dst in _reachable(cell, SIDE_OPPONENT):
		if _ai_can_hit_from(dst, p, taunts):
			return true
	return false


func _ai_finisher_target(cell: Vector2i, p: Placement) -> Variant:
	# 只为本轮可兑现的击杀让刀，能直接打脸时保留输出。
	if not _ai_kill_reward(p) or p.tapped:
		return null
	var kills: Array[Vector2i] = []
	for t in legal_attack_targets(cell, SIDE_OPPONENT, p.card):
		var q:= state.unit_at(t)
		if q.health > 0 and not q.card.has_affix(AFFIX_OVERLOAD) \
				and preview_attack_damage(cell, t, SIDE_OPPONENT).dmg >= q.health:
			kills.append(t)
	if kills.is_empty() or _ai_can_press_hp(cell, p):
		return null
	return _ai_pick_card_target(kills, p)


func _ai_setup_target(cell: Vector2i, p: Placement) -> Variant:
	# 只看一名后手。攻击落地后重算，不保留可能过期的预约。
	# 队列阶段不把可能整次替换行动的单位当作普通垫刀者。
	if p.card.id == WIZARD_DUCK_ID or p.card.id == EGG_PITCHER_ID or is_leaper(p) \
			or _assassin_passive(p) or p.card.traits.has(LASER_TRAIT) or p.card.traits.has(SURVEYOR_TRAIT):
		return null
	var targets: Array[Vector2i] = []
	var best: Variant = null
	var best_key: Array = []
	for other: Vector2i in state.board:
		var ally:= state.unit_at(other)
		if ally == p or ally.owner != SIDE_OPPONENT or ally.tapped or not _ai_kill_reward(ally):
			continue
		if targets.is_empty():
			targets = legal_attack_targets(cell, SIDE_OPPONENT, p.card)
			if targets.is_empty() or _ai_can_press_hp(cell, p):
				return null
		for t in legal_attack_targets(other, SIDE_OPPONENT, ally.card):
			if not targets.has(t):
				continue
			var q:= state.unit_at(t)
			if q.health <= 0 or q.card.has_affix(AFFIX_OVERLOAD):
				continue
			# 两次攻击共用一份护甲。上限不足、免疫或代受时不预约击杀。
			var cap:= damage_cap_left(q)
			if cap >= 0 and cap < q.health:
				continue
			var hit: int = preview_attack_damage(cell, t, SIDE_OPPONENT, true).dmg
			var last: int = preview_attack_damage(other, t, SIDE_OPPONENT, true).dmg
			var needed:= q.health + q.armor
			if hit <= 0 or last <= 0 or hit >= needed or last >= needed or hit + last < needed \
					or _ai_can_press_hp(other, ally):
				continue
			var key:= [-q.effective_power(), needed - hit, t]
			if best == null or key < best_key:
				best = t
				best_key = key
	return best


func _ai_action_queue_optimized() -> Array[Vector2i]:
	# 每拍每个单位算一次排序键，格序打破平局。
	var cells: Array[Vector2i] = []
	if over or current_side != SIDE_OPPONENT:
		return cells
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p.owner == SIDE_OPPONENT and not p.tapped:
			cells.append(cell)
	if cells.size() < 2:
		return cells
	var keys:= {}
	for cell in cells:
		var p:= state.unit_at(cell)
		var priority:= 4
		if _ai_finisher_target(cell, p) != null:
			priority = 0
		elif _clear_shot_target(cell, p) != null:
			priority = 1
		elif _ai_setup_target(cell, p) != null:
			priority = 2
		elif _ai_unblocks_ally_now(cell, p):
			priority = 3
		elif p.card.traits.has(SURVEYOR_TRAIT):
			# 队友先削薄挡枪单位，增加溢出并避免自晕。
			priority = 5
		keys[cell] = [priority, -cell.x, _ai_role_priority(p.card), -p.acts_left,
				1 if cell.y == 1 else 0, cell.y]
	cells.sort_custom(func(a, b): return keys[a] < keys[b])
	return cells


func run_ai_unit(cell: Vector2i) -> void :
	if over or not ai_enabled or current_side != SIDE_OPPONENT:
		return
	var p:= state.unit_at(cell)
	if p == null or p.owner != SIDE_OPPONENT or p.tapped:
		return
	_ai_act(cell, p)


func ai_force_tap(cell: Vector2i) -> bool:
	## R400：**AI 卡死兜底口**。某个敌方单位连着好几拍都还排在队首（既没横置、
	## 也没把自己挪出队列），界面侧就调这里强行结束它的本回合行动。
	## 正常路径永远走不到 —— 走到就说明 `_ai_act` / `_assassin_act` 有漏 `_tap` 的分支。
	## ⚠️ 必须先把 `acts_left` 压到 1：`_tap()` 见 `acts_left > 1` 会「再开一轮」
	## （tapped 仍为 false），那样兜底等于没兜。
	var p:= state.unit_at(cell)
	if p == null or p.owner != SIDE_OPPONENT or p.tapped:
		return false
	_log("AI 停滞兜底：%s 连续多拍无动作，强制结束本回合行动" % p.card.card_name)
	p.acts_left = 1
	_tap(p, "AI：停滞兜底")
	return true


func _ai_role(card: CardData) -> String:
	## R159：按卡面能力给单位贴一个 AI 角色（只读 card，不读 Placement）。
	## 分类不精确计算收益，只按 traits / kind / 数值 / 文本做快速归类。
	if card == null:
		return AI_ROLE_GENERIC
	var txt:= card.effect_text.to_lower()
	var traits = card.traits
	if traits.has(ASSASSIN_TRAIT):
		return AI_ROLE_ASSAULT   # 暗杀者有专属 AI，这里只给它一个兜底标记
	if traits.has(TAUNT_TRAIT) or card.is_fort() or (card.health >= 80 and card.move_speed == 0):
		return AI_ROLE_TANK
	if traits.has("孵化") or traits.has("锻造") or traits.has("量产锻造") or traits.has("铸造") or traits.has("暗杀召唤") or traits.has("召唤"):
		return AI_ROLE_SUMMONER
	if traits.has("爆炎") or (traits.has("死亡") and ("伤害" in txt or "造成" in txt)):
		return AI_ROLE_VOLATILE
	if traits.has("治疗") or traits.has("成长") or traits.has("哈气") or traits.has("使魔成长") or traits.has("机械成长") or (card.power == 0 and not card.is_fort()):
		return AI_ROLE_SUPPORT
	if card.attack_range >= 2 and card.power >= 4:
		return AI_ROLE_SNIPER
	if (card.move_speed >= 2 or traits.has("队长") or traits.has("穿行")) and card.power >= 3:
		return AI_ROLE_ASSAULT
	if traits.has("死亡") or "每回合开始时，力量" in card.effect_text or "每过一个自己的回合" in card.effect_text:
		return AI_ROLE_GROWTH
	if traits.has(ACTION_GROWTH_TRAIT):   # R161：赫尔墨斯——越拖行动次数越多
		return AI_ROLE_GROWTH
	if traits.has(ASCLEPIUS_TRAIT):   # R162：阿斯克勒庇厄斯——越拖越强且存爆
		return AI_ROLE_GROWTH
	if card.power >= 7:
		return AI_ROLE_BRUISER
	return AI_ROLE_GENERIC


func _ai_role_threat(role: String) -> int:
	## 敌方 AI 视角：目标越"讨厌"，威胁分越低（优先击杀）。
	match role:
		AI_ROLE_SUPPORT: return 0
		AI_ROLE_VOLATILE: return 1
		AI_ROLE_GROWTH:   return 2
		AI_ROLE_SNIPER:   return 3
		AI_ROLE_ASSAULT:  return 4
		AI_ROLE_SUMMONER: return 5
		AI_ROLE_BRUISER:  return 6
		AI_ROLE_GENERIC:  return 7
		AI_ROLE_TANK:     return 8
	return 9


func _ai_pick_card_target(targets: Array[Vector2i], p: Placement = null) -> Vector2i:
	## 通用选目标：
	##   1) 能穿透（打死敌方后排、溢出漏到 HP）的目标最优先 —— 那相当于在打 HP；
	##   2) 能一击击杀的目标优先（不浪费行动）；
	##   3) 按角色威胁分优先击杀 support/growth/sniper 等；
	##   4) 同分优先高输出，再减少溢出浪费。
	if p != null:
		var ov = _overflow_pick(targets, p)
		if ov != null:
			return ov
	var best: Vector2i = targets[0]
	var best_key: Array = []
	var src:= _cell_of(p) if p != null else Vector2i(-1, -1)
	for t in targets:
		var q:= state.unit_at(t)
		if q == null:
			continue
		var dmg: int = preview_attack_damage(src, t, SIDE_OPPONENT).dmg if p != null else 0
		var kill:= q.health > 0 and dmg >= q.health and not q.card.has_affix(AFFIX_OVERLOAD)
		var risk:= (kill and _death_adds_cards(q)) or (not kill and q.card.traits.has(REVENGE_TRAIT))
		# 同等击杀条件下先打能造成实际伤害的目标。只剩护盾或护甲时仍可破防。
		var key:= [0 if kill else 1, int(dmg <= 0), int(risk), _ai_role_threat(_ai_role(q.card)),
				-q.effective_power(), abs(q.health - dmg), -t.x, t.y]
		if best_key.is_empty() or key < best_key:
			best = t
			best_key = key
	return best


func _overflow_pick(targets: Array[Vector2i], p: Placement) -> Variant:
	## 穿透（溢出伤害）：攻击**敌方后排**单位时，打死它多出来的伤害会漏到玩家 HP。
	## 在 targets 里找「这一击能打死、且溢出最多」的后排目标；没有返回 null。
	var src:= _cell_of(p)
	var best = null
	var best_over:= 0
	for t in targets:
		var q:= state.unit_at(t)
		if q == null or t.x != back_row(q.owner):
			continue
		if q.card.has_affix(AFFIX_OVERLOAD):
			continue
		var over: int = preview_attack_damage(src, t, SIDE_OPPONENT).dmg - maxi(q.health, 0)
		if over > best_over or (over == best_over and best != null and t < best):
			best_over = over
			best = t
	return best


func _taunt_targets(cell: Vector2i, side: String, card: CardData) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for t in attack_targets(cell, side, card):
		var q:= state.unit_at(t)
		if q != null and unit_has_taunt(q):
			out.append(t)
	return out


func _taunt_ok(cell: Vector2i, side: String, card: CardData, dst: Vector2i) -> bool:


	var taunts:= _taunt_targets(cell, side, card)
	if taunts.is_empty():
		return true
	return taunts.has(dst)


func taunt_in_range(cell: Vector2i, side:= "", card: CardData = null) -> bool:


	var s:= side
	var c:= card
	if s == "" or c == null:
		var p:= state.unit_at(cell)
		if p == null:
			return false
		if s == "":
			s = p.owner
		if c == null:
			c = p.card
	return not _taunt_targets(cell, s, c).is_empty()


func legal_attack_targets(cell: Vector2i, side:= "", card: CardData = null) -> Array[Vector2i]:




	var raw:= attack_targets(cell, side, card)
	var s:= side
	var c:= card
	if s == "" or c == null:
		var p:= state.unit_at(cell)
		if p == null:
			return raw
		if s == "":
			s = p.owner
		if c == null:
			c = p.card
	var taunts:= _taunt_targets(cell, s, c)
	return taunts if not taunts.is_empty() else raw


func _ai_target_choice(cell: Vector2i, p: Placement) -> Variant:
	var hp_cells:= hp_targets(cell, SIDE_OPPONENT)
	if not hp_cells.is_empty() and p.effective_power() >= state.hp_self \
			and not taunt_in_range(cell, SIDE_OPPONENT, p.card):
		return ["hp", _pick_nearest(cell, hp_cells)]
	var finish = _ai_finisher_target(cell, p)
	if finish != null:
		return ["card", finish]
	var setup = _ai_setup_target(cell, p)
	if setup != null:
		return ["card", setup]
	var taunts:= _taunt_targets(cell, SIDE_OPPONENT, p.card)
	if not taunts.is_empty():
		return ["card", _ai_pick_card_target(taunts, p)]
	# 开路射击（R61）：攻击距离 ≥ 2 → 优先一击清除挡在前排友军路上的卡，
	# 被挡的友军本回合就能推进（与 ai_action_queue 的先出手排序配套）。
	var clear_t: Variant = _clear_shot_target(cell, p)
	if clear_t != null:
		return ["card", clear_t]
	if not hp_cells.is_empty():
		return ["hp", _pick_nearest(cell, hp_cells)]
	var card_targets:= attack_targets(cell, SIDE_OPPONENT, p.card)
	if card_targets.is_empty():
		return null
	# 穿透：能打死我方后排、把溢出伤害漏到 HP 的目标，优先于其他卡目标
	var ov = _overflow_pick(card_targets, p)
	if ov != null:
		return ["card", ov]
	# R265：被一个前顶单位顶住时，远程单位先侧移（`_ai_ranged_step`）——
	# 返回 null 交给 `_ai_best_step` 走位，**不要**在这里原地打那个杂兵。
	# 近战 / 已经能打 HP / 侧移也缩短不了距离的单位，都不受影响。
	if _ai_ranged_step(cell, p) != null:
		return null
	if _wall_depth(cell, p) <= 0:
		return null
	var blockers:= _blocking_targets(cell, p, card_targets)
	if not blockers.is_empty():
		return ["card", _ai_pick_card_target(blockers, p)]
	# R159：即便目标不是"挡路卡"，能一击击杀也比空过强（优先击杀 support / growth 等）。
	if not card_targets.is_empty():
		var pick:= _ai_pick_card_target(card_targets, p)
		var q:= state.unit_at(pick)
		if q != null:
			var atk: int = preview_attack_damage(cell, pick, SIDE_OPPONENT).dmg
			if atk > 0 and q.health <= atk:
				return ["card", pick]
	return null


func _pick_nearest(cell: Vector2i, targets: Array[Vector2i]) -> Vector2i:
	var best: Vector2i = targets[0]
	for t in targets:
		if manhattan(cell, t) < manhattan(cell, best)\
		or (manhattan(cell, t) == manhattan(cell, best) and t.y < best.y):
			best = t
	return best


const AI_NO_ROUTE:= 99
# R265：射程 ≥ 这个值的单位，被挡路者贴脸时**优先侧移去开火线**，不跟杂兵换血。
const AI_RANGED_REPOSITION_RANGE:= 2


func _walk_search(cell: Vector2i, p: Placement, want_hp: bool, 
		cleared: Array = []) -> Variant:




	if _goal_ok(cell, p, want_hp):
		return [0, cell]
	var blocked:= {}
	for c: Vector2i in state.board:
		if state.board[c] == p:
			continue
		blocked[c] = true
	for c in cleared:
		blocked.erase(c)
	var seen:= {cell: true}
	var queue: Array = [[cell, 0]]
	while not queue.is_empty():
		var item: Array = queue.pop_front()
		var cur: Vector2i = item[0]
		var dist: int = item[1]
		for d in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
			var nxt: Vector2i = cur + d
			if nxt.x < 0 or nxt.x >= FieldState.BOARD_ROWS\
			or nxt.y < 0 or nxt.y >= FieldState.BOARD_COLS:
				continue
			# R839 大蒜：封锁格当墙 —— AI 的距离估算必须与真实走位同一口径，
			# 否则它会算出「一步就到」然后卡在原地白掉一个行动。
			if state.is_cell_sealed(nxt):
				continue
			if nxt.x == forbidden_row_for(SIDE_OPPONENT):
				continue
			if seen.has(nxt) or blocked.has(nxt):
				continue
			if _goal_ok(nxt, p, want_hp):
				return [dist + 1, nxt]
			seen[nxt] = true
			queue.append([nxt, dist + 1])
	return null


func _hp_cells_open(cell: Vector2i, p: Placement, cleared: Array = []) -> Array[Vector2i]:



	var c:= p.card
	var row:= back_row(SIDE_SELF)
	var out: Array[Vector2i] = []
	for col in FieldState.BOARD_COLS:
		var t:= Vector2i(row, col)
		if state.board.has(t) and not cleared.has(t):
			continue
		if attack_distance(cell, t, p.owner, c) <= p.effective_range():
			out.append(t)
	return out


func _goal_ok(cell: Vector2i, p: Placement, want_hp: bool, cleared: Array = []) -> bool:
	if want_hp:
		return not _hp_cells_open(cell, p, cleared).is_empty()
	return not attack_targets(cell, SIDE_OPPONENT, p.card).is_empty()


func _hp_search(cell: Vector2i, p: Placement, cleared: Array = []) -> Variant:
	return _walk_search(cell, p, true, cleared)


func _front_search(cell: Vector2i, p: Placement, cleared: Array = []) -> Variant:
	return _walk_search(cell, p, false, cleared)


func _wall_depth(cell: Vector2i, p: Placement, cleared: Array = []) -> int:




	var dist:= {cell: 0}
	var dq: Array = [cell]
	while not dq.is_empty():
		var cur: Vector2i = dq.pop_front()
		var d: int = dist[cur]
		if _goal_ok(cur, p, true, cleared):
			return d
		for dir in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
			var nxt: Vector2i = cur + dir
			if nxt.x < 0 or nxt.x >= FieldState.BOARD_ROWS\
			or nxt.y < 0 or nxt.y >= FieldState.BOARD_COLS:
				continue
			# R839 大蒜：封锁格当墙 —— AI 的距离估算必须与真实走位同一口径，
			# 否则它会算出「一步就到」然后卡在原地白掉一个行动。
			if state.is_cell_sealed(nxt):
				continue
			if nxt.x == forbidden_row_for(SIDE_OPPONENT):
				continue
			var cost:= 0
			var occ: Placement = state.board.get(nxt)
			if occ != null and occ != p and not cleared.has(nxt)\
			and occ.owner == SIDE_SELF:
				cost = 1
			var nd:= d + cost
			if dist.has(nxt) and int(dist[nxt]) <= nd:
				continue
			dist[nxt] = nd
			if cost == 0:
				dq.push_front(nxt)
			else:
				dq.push_back(nxt)
	return AI_NO_ROUTE


func _hp_route_exists(cell: Vector2i, p: Placement, cleared: Array = []) -> bool:
	return _hp_search(cell, p, cleared) != null


func _blocking_targets(cell: Vector2i, p: Placement,
		targets: Array[Vector2i]) -> Array[Vector2i]:


	var base:= _wall_depth(cell, p)
	var out: Array[Vector2i] = []
	if base == 0:
		return out
	for t in targets:
		if _wall_depth(cell, p, [t]) < base:
			out.append(t)
	return out


func _blocks_front_ally(t: Vector2i, sniper_cell: Vector2i) -> bool:
	## 开路判断（R61）：t（我方单位）是否挡在任一「比狙击手更前排」的友军路上 ——
	## ① 它就在那友军的攻击距离内（友军本回合多半会把攻击浪费在它身上）；
	## ② 移除它之后那友军打 HP 的开路深度（_wall_depth）变小 = 它是路线上的墙。
	## 只看还没行动、且比狙击手更靠近我方半场的友军（工事不算，反正不会推进）。
	for fcell: Vector2i in state.board:
		var f: Placement = state.board[fcell]
		if f.owner != SIDE_OPPONENT or f.tapped or f.card.is_fort():
			continue
		if fcell.x <= sniper_cell.x:
			continue
		if manhattan(fcell, t) <= f.effective_range():
			return true
		if f.effective_speed() > 0:
			var base:= _wall_depth(fcell, f)
			if base > 0 and _wall_depth(fcell, f, [t]) < base:
				return true
	return false


func _clear_shot_target(cell: Vector2i, p: Placement) -> Variant:
	## 开路射击（R61）：攻击距离 ≥ 2 的单位专属判断 —— 射程（含嘲讽规则）内有没有
	## 「能一击打死、且挡在前排友军路上」的我方卡。有则返回该目标格；没有返回 null。
	## ai_action_queue（先出手排序）与 _ai_target_choice（目标优先级）共用这个判断，
	## 保证「先出手」的单位确实去打那张挡路卡。
	if p.effective_range() < 2:
		return null
	var targets:= legal_attack_targets(cell, SIDE_OPPONENT, p.card)
	if targets.is_empty():
		return null
	var killable: Array[Vector2i] = []
	for t in targets:
		var q:= state.unit_at(t)
		if q == null or q.health <= 0 or q.card.has_affix(AFFIX_OVERLOAD):
			continue
		if preview_attack_damage(cell, t, SIDE_OPPONENT).dmg >= q.health and _blocks_front_ally(t, cell):
			killable.append(t)
	if killable.is_empty():
		return null
	return _ai_pick_card_target(killable, p)


func _ai_ranged_step(cell: Vector2i, p: Placement, distances: Dictionary = {}) -> Variant:
	## R265（用户口径：**「恶魔鸭前进两格后被前顶单位单防」**）：
	## **远程单位不该站在挡路者面前换血** —— 射程 2 的单位根本不需要跨过那个单位，
	## 它只要侧移一格、把「到开火线的走位距离」缩短一步，就能继续压 HP。
	## 三条判据（同时成立才让位，任何一条不成立就照旧打）：
	##   ① 射程 ≥ `AI_RANGED_REPOSITION_RANGE`（近战没有绕行余地，啃掉挡路者才是正解）；
	##   ② **现在打不到 HP**（打得到就直接开枪，`_ai_target_choice` 会先处理 HP，这里不该抢）；
	##   ③ 存在可达格使 `_ai_hp_distances` **严格变小**（等距侧移 = 空走，不算优化）。
	## 返回要挪过去的格子；不需要 / 无处可让 → null。
	## ⚠️ 只读 `_ai_hp_distances`（把被占格当墙的真实走位距离）—— 与 `_step_score` 里
	##    那个被 `_engage_distance` 拉平的 `near` 不同，它在远程单位身上不会一落地就归零。
	if p == null or p.card == null or p.moved or p.rooted > 0 or p.card.is_fort() or p.effective_speed() == 0:
		return null
	if p.effective_range() < AI_RANGED_REPOSITION_RANGE:
		return null
	if not hp_targets(cell, SIDE_OPPONENT, p.card).is_empty():
		return null
	if distances.is_empty():
		distances = _ai_hp_distances(p)
	var here: int = distances.get(cell, AI_NO_ROUTE)
	if here <= 0 or here >= AI_NO_ROUTE:
		return null
	var best:= Vector2i(-1, -1)
	var best_d:= here
	for dst: Vector2i in _reachable(cell, SIDE_OPPONENT):
		if dst == cell:
			continue
		var d: int = distances.get(dst, AI_NO_ROUTE)
		# 兜底侧移也要给后方队友留路，能在本次移动后直击时才优先占位。
		if d >= here or (d > 0 and _ai_blocks_ally_path(dst, p) > 0):
			continue
		# 同样能缩短时偏好继续向前（敌方 +x 方向），避免在两翼来回摆
		if d < best_d or (d == best_d and dst.x > best.x):
			best = dst
			best_d = d
	return best if best != Vector2i(-1, -1) else null


func _ai_best_step(cell: Vector2i, p: Placement) -> Variant:
	var reachable:= _reachable(cell, SIDE_OPPONENT)
	if reachable.is_empty():
		return null
	var distances:= _ai_hp_distances(p)
	var best: Vector2i = cell
	var best_score:= _step_score(cell, cell, p, distances)
	for dst in reachable:
		var s:= _step_score(cell, dst, p, distances)
		if s < best_score:
			best = dst
			best_score = s
	if best != cell:
		return best
	# R265：分数打平（远程单位的距离项被 `_engage_distance` 拉平是常态）时，
	# 仍然要肯为「缩短开火距离」侧移一格 —— 否则就是站在挡路者面前原地换血。
	var reposition: Variant = null if distances.is_empty() else _ai_ranged_step(cell, p, distances)
	if reposition != null:
		return reposition
	if p.acts_left < 2 or p.card.is_fort() or p.effective_speed() == 0:
		return null
	var spd:= p.effective_speed()
	if self_relics.has(HEAVY_DUCK_RELIC_ID) and p.owner != SIDE_SELF and spd > 1:
		spd = 1



	var best2:= Vector2i(-1, -1)
	var best2_score:= best_score
	var via:= Vector2i(-1, -1)
	for mid in reachable:
		for dst2 in _reachable_with(mid, cell, SIDE_OPPONENT, spd,
				1 if p.card.traits.has(PHASE_TRAIT) else 0):
			if dst2 == cell or reachable.has(dst2):
				continue
			var s2:= _step_score(cell, dst2, p, distances)
			if s2 < best2_score:
				best2_score = s2
				best2 = dst2
				via = mid
	if via == Vector2i(-1, -1):
		return null
	_log("%s 用两次行动绕行：先挪到 %s 再去 %s" % [p.card.card_name, via, best2])
	return via


func _engage_distance(cell: Vector2i, p: Placement) -> int:
	## 接战距离：从 cell 出发走到「能攻击到某个我方单位」的位置要几步。
	## BFS 把被占用的格子当墙（真实走位）—— 打不到 HP 时也会绕过障碍贴向敌人破局。
	var atk_range:= p.effective_range()
	var foes: Array[Vector2i] = []
	for c: Vector2i in state.board:
		var q: Placement = state.board[c]
		if q != p and q.owner == SIDE_SELF:
			foes.append(c)
	if foes.is_empty():
		return AI_NO_ROUTE
	var seen:= {cell: true}
	var queue: Array = [[cell, 0]]
	while not queue.is_empty():
		var item: Array = queue.pop_front()
		var cur: Vector2i = item[0]
		var dist: int = item[1]
		for f in foes:
			if manhattan(cur, f) <= atk_range:
				return dist
		for d in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
			var nxt: Vector2i = cur + d
			if nxt.x < 0 or nxt.x >= FieldState.BOARD_ROWS\
			or nxt.y < 0 or nxt.y >= FieldState.BOARD_COLS:
				continue
			# R839 大蒜：封锁格当墙 —— AI 的距离估算必须与真实走位同一口径，
			# 否则它会算出「一步就到」然后卡在原地白掉一个行动。
			if state.is_cell_sealed(nxt):
				continue
			if nxt.x == forbidden_row_for(SIDE_OPPONENT) or seen.has(nxt):
				continue
			if state.board.has(nxt):
				continue
			seen[nxt] = true
			queue.append([nxt, dist + 1])
	return AI_NO_ROUTE


func _ai_player_taunts() -> Array[Vector2i]:
	var taunts: Array[Vector2i] = []
	for cell: Vector2i in state.board:
		var unit: Placement = state.board[cell]
		if unit.owner == SIDE_SELF and unit_has_taunt(unit):
			taunts.append(cell)
	return taunts


func _ai_can_hit_from(cell: Vector2i, p: Placement, taunts: Array[Vector2i]) -> bool:
	# 候选格还没有放入单位，直接拿行动者的有效射程，避免漏算锻造。
	if _hp_cells_open(cell, p).is_empty():
		return false
	for t in taunts:
		if attack_distance(cell, t, p.owner, p.card) <= p.effective_range():
			return false
	return true


func _ai_hp_distances(p: Placement) -> Dictionary:
	# 从能直击空后排、且不受嘲讽限制的格子反向搜索。一次算完所有候选落点，
	# 只把自身所在格视为空地，不修改棋盘。实际落点仍由 _reachable 决定。
	var distances:= {}
	var queue: Array[Vector2i] = []
	var row:= back_row(SIDE_SELF)
	var reach:= p.effective_range()
	var taunts:= _ai_player_taunts()
	for x in range(maxi(0, row - reach), row):
		for y in FieldState.BOARD_COLS:
			var cell:= Vector2i(x, y)
			if state.is_cell_sealed(cell) or (state.board.has(cell) and state.board[cell] != p):
				continue
			if _ai_can_hit_from(cell, p, taunts):
				distances[cell] = 0
				queue.append(cell)
	while not queue.is_empty():
		var cur: Vector2i = queue.pop_front()
		for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var nxt: Vector2i = cur + dir
			if distances.has(nxt) or not unit_slot_allowed(nxt, p.owner) or state.is_cell_sealed(nxt):
				continue
			if state.board.has(nxt) and state.board[nxt] != p:
				continue
			distances[nxt] = int(distances[cur]) + 1
			queue.append(nxt)
	return distances


func _ai_blocks_ally_path(dst: Vector2i, p: Placement) -> int:
	## R159：判断 dst 是否挡在还没行动的友军正前方。若友军就在 dst 后一格同列且能移动，
	## 则 dst 会让它下回合（或本回合后续行动）少一条直路；给 step_score 加惩罚。
	if p == null:
		return 0
	var behind:= Vector2i(dst.x - 1, dst.y)
	if behind.x < 0:
		return 0
	var q:= state.unit_at(behind)
	if q == null or q == p or q.owner != p.owner or q.tapped:
		return 0
	if q.card.is_fort() or q.effective_speed() == 0 or q.rooted > 0:
		return 0
	return 12   # 相当于 1 格多一点的距离惩罚，足够让 AI 选择绕开


func _step_score(src: Vector2i, dst: Vector2i, p: Placement, distances: Dictionary) -> Array:
	var face: int = distances.get(dst, AI_NO_ROUTE)
	var can_hit:= 0 if face == 0 else 1
	# 有无阻挡路径时破墙代价一定为 0，避免对每个候选格重复搜索整盘。
	var wall:= 0 if face < AI_NO_ROUTE else _wall_depth(dst, p, [dst])
	var near:= face if face < AI_NO_ROUTE and p.effective_range() >= 2 else mini(face, _engage_distance(dst, p))
	# 同级距离里偏好向前（敌方 +x 方向），避免原地踏步：距离差 1 档 = 10 分，
	# 棋盘只有 6 行，前进 1 格最多 -5，永远压不过距离档，但同档内必然击败原地不动。
	var advance:= - dst.x
	# R159：移动后不要挡在队友正前方；侧翼 / 空列更优。
	var block_penalty:= _ai_blocks_ally_path(dst, p)
	# 同档优先绕开沿途陷阱，或落在能顺手攻击的位置。
	var cost:= near * 10 + advance + block_penalty
	if not state.trap_fields.is_empty() and src != dst:
		for step in move_path(src, dst, SIDE_OPPONENT):
			if step != src and state.trap_fields.has(step):
				cost += 8
	# 有同伴可从另一翼施压才值得堵在原位换血。双人单列优先让路。
	var tied_up:= false
	if dst == src and block_penalty > 0:
		var flank:= false
		var mobile:= 0
		for c: Vector2i in state.board:
			var ally:= state.unit_at(c)
			if ally.owner == p.owner and not ally.card.is_fort() and ally.effective_speed() > 0:
				mobile += 1
				flank = flank or c.y != dst.y
		tied_up = not flank or mobile > FieldState.BOARD_COLS
	if can_hit != 0 and not tied_up and not attack_targets(dst, SIDE_OPPONENT, p.card).is_empty():
		cost -= 5
	# 远程同分沿用 _ai_ranged_step 的左侧优先，保持侧移与后续开火一致。
	return [can_hit, wall, cost, manhattan(src, dst), dst.y if dst.x == src.x and p.effective_range() >= 2 else -dst.y]


func _ai_attack_if_any(cell: Vector2i, p: Placement) -> bool:
	# R74：场地卡不是单位 → 永远不会出现在 attack_targets 里，所以原来那个
	# 「skip_traps（避开陷阱目标）」的过滤分支连同参数一起删掉了（已无调用方传入）。
	var targets:= legal_attack_targets(cell, SIDE_OPPONENT, p.card)
	if targets.is_empty():
		return false
	attack(cell, _ai_pick_card_target(targets, p), SIDE_OPPONENT)
	return true


func _ai_act(cell: Vector2i, p: Placement) -> void :
	# R966 鸭子巫师 9008：召唤**代替行动** —— 场上没有使魔鸭子时，整次行动换成召唤。
	# 必须排在所有普通攻击判定之前（卡面写的是「作为行动的代替」）。
	if _wizard_duck_act(cell, p):
		return
	# R111 鸭子暗杀者：被动生效时走**专属 AI**（闪现游走 + 只打单位、不打 HP）。
	if _assassin_passive(p):
		_assassin_act(cell, p)
		return
	# R467 枭熊：整条行动被「跳跃」替换（程 0 → 本来也没有可打的目标，
	# 走通用流程只会「原地待命」白站一回合）。
	if is_leaper(p):
		_owlbear_act(cell, p)
		return
	# R539/R540 激光巨炮：程 0 的工事，通用流程同样只能「原地待命」——整条行动换成开火。
	if p.card.traits.has(LASER_TRAIT):
		_laser_cannon_act(cell, p)
		return
	# R758 常数测量员：力 0 / 程 1，通用流程只会「往前挪一步、然后空手横置」——
	# 它的整个行动就是那一发分配。必须排在 `_ai_target_choice` **之前**：
	# 它压根不该有普通攻击（卡面写的是「作为行动的代替」）。
	# R856 鸭蛋投手：持蛋时整条行动换成「扔蛋」（不普攻、不推进）。
	# 必须排在通用 `_ai_target_choice` 之前 —— 它压根不该有普通攻击（卡面「作为行动的代替」）。
	if p.card.id == EGG_PITCHER_ID and _egg_pitcher_act(cell, p):
		return

	if p.card.traits.has(SURVEYOR_TRAIT):
		_surveyor_act(cell, p)
		return




	var choice = _ai_target_choice(cell, p)
	if choice != null:
		if choice[0] == "hp":
			attack_hp(cell, choice[1], SIDE_OPPONENT)
		else:
			attack(cell, choice[1], SIDE_OPPONENT)
		return
	if p.moved:

		if _ai_attack_if_any(cell, p):
			return
		_tap(p, "AI：本轮已推进")
		return
	if p.card.is_fort() or p.effective_speed() == 0 or p.rooted > 0:
		if _ai_attack_if_any(cell, p):
			return
		_tap(p, "AI：不能移动且没有目标")
		return
	var dst = _ai_best_step(cell, p)
	if dst == null:

		if _ai_attack_if_any(cell, p):
			return
		_tap(p, "AI：原地待命")
		return
	move(cell, dst, SIDE_OPPONENT)
	# 河豚可能把它弹回原格，火墙也可能让它离场。move 已在无目标时消耗本次行动，
	# 多动单位此时 moved 被清零，不能再抢下一次行动或额外横置一次。
	if over or p.health <= 0 or p.tapped or not p.moved:
		return
	var landed:= _cell_of(p)
	if landed == Vector2i(-1, -1):
		return
	var choice2 = _ai_target_choice(landed, p)
	if choice2 != null:
		if choice2[0] == "hp":
			attack_hp(landed, choice2[1], SIDE_OPPONENT)
		else:
			attack(landed, choice2[1], SIDE_OPPONENT)
	elif not _ai_attack_if_any(landed, p):
		_tap(p, "AI：移动后无合适目标，放弃攻击")


# ================= R856：鸭蛋投手专属 AI（「作为行动的代替」）=================

func _golden_egg_of(p: Placement) -> Placement:
	## 「投手此刻持不持蛋」的**唯一判据**：场上有没有「同一方、仍是金鸭蛋、且 `egg_held` 为真」的蛋。
	## 返回 null = 无蛋形态（移速 3 / 每个自己回合力量 +3）。
	## ⚠️ 蛋扔出去的那一刻 `egg_held` 就变 false —— 哪怕它只挪了两格、还躺在投手旁边，
	##    也不算「持有」。所以判据绝不能写成「距离 1 内有蛋」。
	## ⚠️ 不缓存：蛋可能被打碎 / 被效果挪走，缓存一份必然过期。
	if p == null:
		return null
	for c: Vector2i in state.board:
		var q: Placement = state.board[c]
		if (q != null and q != p and q.owner == p.owner
				and q.card != null and q.card.id == GOLDEN_EGG_ID and q.egg_held):
			return q
	return null


func _egg_pitcher_of(side: String) -> Placement:
	## 场上该方的鸭蛋投手（本关只有一只；多只时取先扫到的，迭代顺序稳定）。
	## 蛋死亡时要靠它来「补一枚新蛋 + 挪回后排」—— 投手自己已经死了就返回 null。
	for c: Vector2i in state.board:
		var q: Placement = state.unit_at(c)
		if q == null or q.owner != side or q.card == null or q.card.id != EGG_PITCHER_ID:
			continue
		return q
	return null


func _egg_pitcher_act(cell: Vector2i, p: Placement) -> bool:
	## 投手持蛋 → 整个行动换成「扔蛋」（卡面「作为行动的代替」）。
	## 返回 true = 这一轮行动已经用掉，调用方直接 return，不要再走通用 AI。
	## 返回 false = 没有蛋 → 交回通用 AI（那一刻它已经是速 3 的冲锋形态）。
	##
	## R1020（店长口径「鸭蛋必须在鸭蛋投手面前才能扔出鸭蛋」）分两条：
	##   * 蛋**就在正前方一格** → 照旧扔蛋（`_throw_golden_egg`，蛋从前一格起沿列飞）；
	##   * 蛋在别处（侧面 / 后方：移动时正前方被占没能跟上，或被效果挪走）→
	##     **这一轮不扔蛋**：先把蛋摆回正前方（`_egg_reset_to_front`，顺带的重置动作，
	##     不另占一次行动），然后这一轮**只能常规攻击**；射程内没目标就横置放弃。
	## ⚠️ 重置后**不许再走通用 AI 的移动分支**：一移动蛋又掉队，等于白重置。
	##    所以这一条自己收掉整轮（return true），不把控制权交回去。
	## ⚠️ 「在不在面前」必须按**坐标**判（`_egg_front_cell`），不能按距离 ≤1：侧面的蛋
	##    也是距离 1，但不在面前，扔出去会从侧面飞出一条斜线。
	var egg: Placement = _golden_egg_of(p)
	if egg == null:
		p.egg_less = true
		return false
	if _cell_of(egg) != _egg_front_cell(cell, p.owner):
		_egg_reset_to_front(p, cell, egg)
		# 只能做「常规攻击」：**不走 `_ai_target_choice()`** —— 那个还带「开路射击 / 被挡住
		# 就原地待命」的过滤（`_wall_depth() <= 0 → null`），投手在这种局面下会被判成
		# 「不值得打」直接放弃，等于白白等掉一轮。这里射程内有目标就打；
		# 优先级与通用 AI 同序：先能直击 HP 的格，再场上单位。
		var hp_cells := hp_targets(cell, SIDE_OPPONENT)
		if not hp_cells.is_empty():
			attack_hp(cell, _pick_nearest(cell, hp_cells), SIDE_OPPONENT)
			return true
		var atk_targets := legal_attack_targets(cell, SIDE_OPPONENT, p.card)
		if not atk_targets.is_empty():
			attack(cell, _ai_pick_card_target(atk_targets, p), SIDE_OPPONENT)
			return true
		_tap(p, "%s：金鸭蛋不在正前方，本轮只能常规攻击" % p.card.card_name)
		return true
	_throw_golden_egg(cell, p, egg)
	return true


func _throw_golden_egg(pitcher_cell: Vector2i, p: Placement, egg: Placement) -> void:
	## 扔蛋：蛋沿**同一列**朝对方半场逐格推进 —— 撞到第一个单位就停住并结算伤害；
	## 整列没有单位（或只剩对方 HP 行）→ 直击对方 HP。三条口径别自己改：
	##   * 伤害 = **投手当前力量**（`p.effective_power()`，含无蛋形态攒的成长），不是蛋的力量
	##     —— 蛋本身 0 力，卡面那句「等同于自己力量」写的是**投手**的力量；
	##   * 带践踏：击杀后的溢出沿同列继续穿（复用 `_trample_chain`，与普通攻击同口径）；
	##   * 穿到整列尽头 → 剩下的直击 HP（走 `_damage_player` 唯一口，减伤 / 盆 / lucky7 照常）。
	## R944（店长口径）：**对方 HP 行上站着单位时，先打单位、溢出才打 HP** ——
	##   卡面「碰撞到第一个单位就会停止」本来就该管这一格，和常规攻击一模一样。
	## 蛋**不会自己消失**：它停在撞到的位置、`egg_held = false`，玩家这时才打得到它。
	## ⚠️ 蛋是真的换格子（`state.move_unit`），不是「飞过去再回来」—— 界面拿 `egg_throw`
	##    事件的 path 演抛物线就行，数据侧不另存一份轨迹。
	## ⚠️ 蛋是工事、`is_fort()` 为真 → 不要走 `move()`（那条会拦工事），直接 `move_unit`。
	var egg_cell: Vector2i = _cell_of(egg)
	if egg_cell == Vector2i(-1, -1):
		return
	egg.egg_held = false
	p.egg_less = true          # 扔出去的这一刻就进入无蛋形态（移速 3 立刻生效）
	var dir: int = 1 if p.owner == SIDE_OPPONENT else -1
	var stop_row: int = forbidden_row_for(p.owner)   # 对方 HP 行：蛋不能落上去
	var cur: Vector2i = egg_cell
	var path: Array[Vector2i] = [cur]
	var target: Placement = null
	var target_cell := Vector2i(-1, -1)
	while true:
		var nxt := Vector2i(cur.x + dir, cur.y)
		if nxt.x < 0 or nxt.x >= FieldState.BOARD_ROWS:
			break
		if nxt.x == stop_row:
			# R944（店长口径）：对方 **HP 行上可能站着它自己的单位**（玩家完全可以把
			# 单位摆进自家后排 row5）。蛋飞到这一格同样算「碰撞到第一个单位」：
			# 先扣那个单位的生命，打死才把溢出算到 HP —— 与常规攻击同一口径。
			# ⚠️ 蛋本身**不落上** HP 行（仍停在 `cur`），所以溢出要靠 `_trample_chain`
			#    从 `target_cell` 继续穿：step 由 `src` 推出来是 +1，下一格就越界
			#    → 剩下的自然走直击 HP。别在这里另开一条「直接扣 HP」的岔路。
			var qh: Placement = state.unit_at(nxt)
			if qh != null and qh.owner != p.owner:
				target = qh
				target_cell = nxt
			break                  # 撞线：蛋停在最后一格
		var q: Placement = state.unit_at(nxt)
		if q != null:
			target = q
			target_cell = nxt
			break
		cur = nxt
		path.append(cur)
	if cur != egg_cell:
		state.move_unit(egg_cell, cur)
	var power: int = p.effective_power()
	var dealt := 0
	var pierced := ""
	var spilled := 0
	if target != null:
		var hp_before: int = target.health
		dealt = _hit_unit(target, power, "战斗", true, true, -1, -1, pitcher_cell)
		_log("%s：金鸭蛋撞上 %s，造成 %d 点伤害" % [
				p.card.card_name, target.card.card_name, dealt])
		action.emit("egg_hit", {"cell": target_cell, "amount": dealt,
				"name": target.card.card_name, "side": target.owner,
				"src": pitcher_cell, "atk_name": p.card.card_name, "from": cur})
		# 践踏：只有真的打死目标才溢出（与普通攻击 `attack()` 同一条判据）
		if target.health <= 0 and _reap(target_cell):
			var overflow: int = dealt - maxi(hp_before, 0)
			if overflow > 0:
				var tr: Array = _trample_chain(p, target.owner, target_cell, overflow, pitcher_cell)
				spilled = int(tr[0])
				pierced = str(tr[1])
	else:
		spilled = power
	# 溢出 / 整列无人 → 直击 HP
	if spilled > 0:
		var foe: String = SIDE_SELF if p.owner == SIDE_OPPONENT else SIDE_OPPONENT
		_damage_player(foe, spilled, "%s 的金鸭蛋" % p.card.card_name)
	action.emit("egg_throw", {"src": pitcher_cell, "from": egg_cell, "to": cur,
			"path": path, "hit": target_cell, "dealt": dealt,
			"spilled": spilled, "pierced": pierced, "side": p.owner, "card": p.card})
	_log("%s：扔出金鸭蛋（%s → %s），命中 %s，溢出 %d" % [
			p.card.card_name, str(egg_cell), str(cur),
			("无" if target == null else target.card.card_name), spilled])
	_tap(p, "%s：扔出金鸭蛋" % p.card.card_name)
	_check_game_over()


func _egg_pitcher_tick(side: String) -> void:
	## 每个**自己的**回合开始：刷新投手形态，并给无蛋形态 +3 力量（卡面「回合开始时力量 +3」）。
	## 开场那一回合它还持蛋 → 自动不成长，不需要「跳过第一回合」的特判。
	## ⚠️ 成长**无上限**（卡面没写上限）—— 所以不能复用有封顶的 `atk_buff`。
	for c: Vector2i in state.board:
		var p: Placement = state.unit_at(c)
		if p == null or p.owner != side or p.card == null or p.card.id != EGG_PITCHER_ID:
			continue
		var eggless: bool = _golden_egg_of(p) == null
		p.egg_less = eggless
		if not eggless:
			continue
		p.egg_fury += EGG_PITCHER_FURY
		_log("%s：无蛋形态，力量 +%d（当前 %d）" % [
			p.card.card_name, EGG_PITCHER_FURY, p.effective_power()])
		action.emit("egg_fury", {"cell": c, "amount": EGG_PITCHER_FURY,
			"power": p.effective_power(), "side": side})


func _egg_front_cell(pit_cell: Vector2i, side: String) -> Vector2i:
	## 投手「正前方一格」的**坐标**（不管那格有没有人站着）—— 那格能不能放蛋交给 `_can_hold()`。
	## 与 `_egg_front_spot()` 的分工：那个回答「能不能放蛋」，这个回答「正前方在哪」。
	## ⚠️ R1020：判「蛋在不在面前」**不能用 `_egg_front_spot()`** —— 蛋自己就站在那一格，
	##    `_can_hold()` 会因 `board.has()` 返回 false，永远判成「不在面前」。
	var dir: int = 1 if side == SIDE_OPPONENT else -1
	return Vector2i(pit_cell.x + dir, pit_cell.y)


func _egg_front_spot(pit_cell: Vector2i, side: String) -> Vector2i:
	## 投手「正前方一格」（朝对方半场）—— 新蛋就摆在那一格。被占 / 越界都返回 (-1,-1)。
	var c: Vector2i = _egg_front_cell(pit_cell, side)
	if _can_hold(c, side):
		return c
	return Vector2i(-1, -1)


func _on_unit_moved(p: Placement, src: Vector2i, dst: Vector2i) -> void:
	## R1021（店长口径「任何位移都带着面前的蛋（前方一格）」）：
	## `FieldState.move_unit()` 的**位移回调** —— 任何让单位换格子的路径都在这里过一遍
	## （移动 / 闪现 / 跳跃 / 潜入 / 击退 / 漩涡拉人 / 河豚回弹 / 蛋碎后的随机回后排）。
	## 所以「投手走到哪，蛋跟到哪」只写这一处；逐个调用点去加必然漏。
	##
	## 「不做数」的唯一情况：**蛋不在手里** —— 扔出去的蛋 `egg_held = false`、被打碎的蛋
	## 已经不在 `board` 上（等 `_egg_pitcher_relocate_tick()` 重置）。判据统一交给
	## `_golden_egg_of()`（只认「同一方 + 仍是金鸭蛋 + `egg_held` 为真」），
	## 所以「被打出去还没重置的时候」天然不跟，不需要另立一个状态位。
	##
	## ⚠️ 只认 `EGG_PITCHER_ID`：蛋自己也被 `move_unit()` 搬（跟随 / 摆回炮位），那一刻
	##    回调里的 `p` 是蛋、不是投手，必须早退 —— 否则互相搬来搬去，蛋会原地打转。
	## ⚠️ 换位不走 `move_unit`，由 `_swap_two_units()` 自己补 —— 见那里的注释。
	if p == null:
		return
	# R1053 滚球：友方单位「移动到此」（移动 / 闪现 / 跳跃 / 击退 / 拉人…，一切走 move_unit 的
	# 位移都会到这里）→ 拾起该格的滚球。敌方单位移到球格**不触发**（认 owner == 场地 owner）。
	if p.owner == str(state.field_owner.get(dst, SIDE_SELF)):
		var rb_f: CardData = state.field_at(dst)
		if rb_f != null and rb_f.id == ROLL_BALL_ID:
			_roll_ball_pickup(dst, "移动")
	if p.card == null or p.card.id != EGG_PITCHER_ID:
		return
	if _egg_follow_busy:
		return
	_egg_follow_busy = true
	_egg_follow_pitcher(p, dst)
	_egg_follow_busy = false


func _egg_follow_pitcher(p: Placement, new_cell: Vector2i) -> Vector2i:
	## R1020（店长口径「移动位置时，尝试带着鸭蛋一起移动（鸭蛋移动到自己面前一格）,
	## 除非格子已经被占无法移动鸭蛋」）：投手**换了位置** → 蛋挪到新炮位的正前方一格。
	## 那一格放不下（越界 / 有单位 / 封锁）→ **蛋留在原地、人照走**，`egg_held` 不动。
	## 返回蛋**现在**在哪一格（没有蛋 → (-1,-1)）。
	## ⚠️ 只跟「仍持有」的蛋：扔出去的蛋 `egg_held = false`，`_golden_egg_of()` 本来就返回 null。
	## ⚠️ 蛋是工事、`is_fort()` 为真 → 走 `state.move_unit()`，不要走 `move()`（那条会拦工事）。
	## ⚠️ 这是「投手换位后蛋去哪」的**唯一口** —— 自己移动 / 蛋碎后的随机回后排都从这里过，
	##    以后改跟蛋口径只改这一个函数。
	var egg: Placement = _golden_egg_of(p)
	if egg == null:
		return Vector2i(-1, -1)
	var egg_cell: Vector2i = _cell_of(egg)
	if egg_cell == Vector2i(-1, -1):
		return egg_cell
	var want: Vector2i = _egg_front_cell(new_cell, p.owner)
	if want == egg_cell:
		return egg_cell                  # 换位后刚好又落在正前方（随机到原列 / 侧移一格）
	if not _can_hold(want, p.owner):
		_log("%s：新位置正前方 %s 放不下，金鸭蛋留在 %s" % [
			p.card.card_name, str(want), str(egg_cell)])
		return egg_cell
	state.move_unit(egg_cell, want)
	action.emit("move", {"src": egg_cell, "dst": want, "card": egg.card,
		"side": egg.owner, "path": [egg_cell, want], "blink": true})
	_log("%s：金鸭蛋跟着挪到正前方 %s" % [p.card.card_name, str(want)])
	return want


func _egg_reset_to_front(p: Placement, pit_cell: Vector2i, egg: Placement) -> Vector2i:
	## R1020（店长口径「鸭蛋必须在鸭蛋投手面前才能扔出鸭蛋，不然得先等重置鸭蛋位置动作」）：
	## 蛋不在正前方时，这一轮**先把蛋摆回正前方**（重置动作，不另占一次行动）。
	## 正前方被占 / 越界 → 摆不回去，蛋留原地（投手这一轮同样不能扔蛋，只能常规攻击）。
	## 返回蛋**现在**在哪一格。`egg_held` 不动 —— 「持有」只认 flag，不认距离。
	var egg_cell: Vector2i = _cell_of(egg)
	if egg_cell == Vector2i(-1, -1):
		return egg_cell
	var want: Vector2i = _egg_front_cell(pit_cell, p.owner)
	if want == egg_cell:
		return egg_cell
	if not _can_hold(want, p.owner):
		_log("%s：正前方 %s 放不下金鸭蛋，本轮只能常规攻击" % [
			p.card.card_name, str(want)])
		return egg_cell
	state.move_unit(egg_cell, want)
	action.emit("move", {"src": egg_cell, "dst": want, "card": egg.card,
		"side": egg.owner, "path": [egg_cell, want], "blink": true})
	action.emit("egg_reset", {"pitcher": pit_cell, "from": egg_cell, "to": want,
		"side": p.owner})
	_log("%s：金鸭蛋摆回正前方 %s（本轮只能常规攻击）" % [
		p.card.card_name, str(want)])
	return want


func _egg_pitcher_back_spot(pitcher: Placement, cur: Vector2i) -> Vector2i:
	## 「随机移动到一列**后排**」的落点：自己的后排那一行，随机挑一个空列（当前格也算候选）。
	## 三列全占满 → 原地不动（返回 cur），不强行挤人。
	var row: int = back_row(pitcher.owner)
	var cols: Array[int] = []
	for y in FieldState.BOARD_COLS:
		var c := Vector2i(row, y)
		if c == cur or _can_hold(c, pitcher.owner):
			cols.append(y)
	if cols.is_empty():
		return cur
	return Vector2i(row, cols[rng.randi_range(0, cols.size() - 1)])


func _egg_pitcher_relocate_tick() -> void:
	## R944（店长口径「投手鸭子只有在玩家回合开始才会随机改变位置」）：
	## 蛋碎后的「随机回后排」**只在这里**结算 —— 玩家回合开始。蛋碎的瞬间只挂
	## `egg_pending_relocate`（见 `_golden_egg_death`）：那一刻玩家还在自己回合里，
	## 投手当场闪走，玩家看不出是谁动的手。
	##
	## 结算顺序沿用 R856 那条纪律：**先挪人、再挪蛋** —— 蛋跟着投手走，落在新炮位的
	## 正前方一格。新炮位正前方放不下（越界 / 有单位）→ **人照挪、蛋留在原地**，
	## `egg_held` 照旧为 true（「持有」只认 flag，不认距离）。
	## ⚠️ 候选格必须先收进数组再动手：`state.move_unit()` 会改 `state.board` 的键，
	##    边遍历边改字典在 Godot 里是未定义行为（本工程老规矩，别图省事）。
	## ⚠️ 随机走 `_egg_pitcher_back_spot()` 里的 `rng`（进存档）—— 同种子回放逐帧一致。
	## ⚠️ 两侧都扫：本关只有敌方投手，我方那半边留对称，将来玩家真拿到这张卡不用再补。
	var todo: Array[Vector2i] = []
	for c: Vector2i in state.board:
		var q: Placement = state.unit_at(c)
		if q == null or q.card == null or q.card.id != EGG_PITCHER_ID:
			continue
		if q.egg_pending_relocate:
			todo.append(c)
	for c0: Vector2i in todo:
		var p: Placement = state.unit_at(c0)
		if p == null or p.card == null or p.card.id != EGG_PITCHER_ID:
			continue
		if not p.egg_pending_relocate:
			continue
		p.egg_pending_relocate = false
		var egg: Placement = _golden_egg_of(p)
		var old_egg_cell: Vector2i = _cell_of(egg) if egg != null else Vector2i(-1, -1)
		var spot: Vector2i = _egg_pitcher_back_spot(p, c0)
		var moved := spot != c0
		if moved:
			state.move_unit(c0, spot)
			action.emit("move", {"src": c0, "dst": spot, "card": p.card,
				"side": p.owner, "path": [c0, spot], "blink": true})
			_log("%s：蛋碎后的随机换位 → %s" % [p.card.card_name, str(spot)])
		# R1020：跟蛋逻辑收敛到唯一口 `_egg_follow_pitcher()` —— 与投手自己移动同一个口径
		# （`want == old_egg_cell` 的「刚好还在正前方」、放不下就留原地，都在那个函数里）。
		var egg_now: Vector2i = _egg_follow_pitcher(p, spot) if egg != null else old_egg_cell
		action.emit("egg_relocate", {"pitcher": spot, "egg": egg_now,
			"side": p.owner, "moved": moved})


func _random_epic_card() -> CardData:
	## 金鸭蛋的死亡补偿：**奖励池里的随机史诗**（rarity == 2）。
	## 池子空（账号进度锁死 / 全被禁）→ 退回卡库全表里的史诗，保证「必有一张」。
	## ⚠️ 走 `rng`（进存档的那个），不走全局 `randi()` —— 同种子回放要逐帧一致。
	var pool: Array[CardData] = []
	var repo: CardRepo = CardRepo.load_json()
	for c: CardData in repo.reward_pool():
		if c.rarity == 2:
			pool.append(c)
	if pool.is_empty():
		for c2: CardData in repo.all_cards():
			if c2.rarity == 2:
				pool.append(c2)
	if pool.is_empty():
		return null
	return pool[rng.randi_range(0, pool.size() - 1)]


func _golden_egg_death(cell: Vector2i, egg: Placement) -> void:
	## 金鸭蛋被破坏（卡面「死亡：将一张随机史诗卡加入对手手卡，使鸭子投手重新获得金鸭蛋」）。
	## 三条按顺序来：
	##   ① 对手（= 投手对面的那一方）手卡得一张**随机史诗卡**；
	##   ② 投手**重获金鸭蛋**：新蛋摆在它正前方一格；
	##   ③ 投手**随机移动到后排一列**。
	## ⚠️ 顺序不能反：先摇走位再放蛋，蛋会落在旧位置。
	## ⚠️ 投手已经不在场（被一起清场）→ 只发卡，不补蛋、不挪人。
	## ⚠️ 蛋走 `_deathrattle` 这条死亡链，所以「补蛋」发生在击破演出之后（R360 同口径）。
	var foe: String = SIDE_SELF if egg.owner == SIDE_OPPONENT else SIDE_OPPONENT
	var pick: CardData = _random_epic_card()
	if pick != null:
		var copy: CardData = CardData.from_dict(pick.to_dict())
		copy.upgrade_stacks = 0
		_grant_to_hand(copy, "金鸭蛋破碎")
		_log("金鸭蛋破碎：%s 获得随机史诗卡「%s」" % [
			("你" if foe == SIDE_SELF else "敌方"), copy.card_name])
	var pitcher: Placement = _egg_pitcher_of(egg.owner)
	if pitcher == null:
		action.emit("egg_break", {"cell": cell, "card": pick, "side": egg.owner,
			"pitcher": Vector2i(-1, -1), "egg": Vector2i(-1, -1)})
		return
	var pit_cell: Vector2i = _cell_of(pitcher)
	# R944（店长口径）：**随机换位只发生在玩家回合开始**，蛋碎这一瞬不挪人。
	# 旧实现当场 `state.move_unit` → 玩家在自己回合里打碎蛋，投手立刻在原位闪走，
	# 看上去像「它自己乱跳」。现在只挂 pending，动作留给 `_egg_pitcher_relocate_tick()`。
	pitcher.egg_less = false
	pitcher.egg_pending_relocate = true
	var egg_spot: Vector2i = _egg_front_spot(pit_cell, pitcher.owner)
	if egg_spot == Vector2i(-1, -1):
		_log("金鸭蛋破碎：%s 正前方没有空位，蛋没有补上" % pitcher.card.card_name)
	else:
		var base: CardData = CardRepo.load_json().get_card(GOLDEN_EGG_ID)
		if base != null:
			var new_egg: CardData = CardData.from_dict(base.to_dict())
			var placed: Placement = state.place(new_egg, egg_spot, pitcher.owner)
			if placed != null:
				placed.egg_held = true
				action.emit("place", {"cell": egg_spot, "card": new_egg,
					"side": pitcher.owner, "summon": true, "from": pit_cell})
				_log("金鸭蛋破碎：%s 重新获得金鸭蛋（%s）" % [pitcher.card.card_name, str(egg_spot)])
	action.emit("egg_break", {"cell": cell, "card": pick, "side": egg.owner,
			"pitcher": pit_cell, "egg": egg_spot})

# ================= R758：常数测量员专属 AI（「作为行动的代替」）=================

func _surveyor_act(cell: Vector2i, p: Placement) -> void :
	## 「常数测量员」9260（二层普通困难「计量工坊」后排）：
	##   **作为行动的代替**，对**敌方单位**（这里 = 玩家场上单位）分配 `SURVEYOR_POOL`
	##   （= 16）点伤害：由近及远，一个目标吃满它**当前的生命**后把剩下的分给下一个；
	##   分不完的由**对方 HP** 承受。这一次若没有对**对方 HP** 造成伤害 → 自己眩晕一回合。
	##
	## 与土元素 9235 的三处差别（全部是店长口径，别照着土元素改回来）：
	##   ① 池子**固定 16**，不随「本场用过几张盟友」增长；
	##   ② 剩下的伤害**会溢出到玩家 HP**（土元素只打场上单位，`_earth_primal_enter`
	##      明确不直击 HP）；
	##   ③ 溢不出来就把自己晕掉 —— 这条才是这关的正解：「拿够厚的单位堵枪口」。
	##
	## ⚠️ 每段的分配量一律 `mini(left, q.health)`：对超负荷单位就是「刚好归零」
	##   （它负血存活、伤害不溢出，多分出去的点数等于白烧），对普通单位同样是「刚好打倒」。
	##   与土元素那行逐字同源，别改成「有多少分多少」。
	## ⚠️ 池子按**分配量**扣、不按实际落地量扣（同土元素）：目标有减伤时只是它自己更耐打，
	##   漏出来的点数不会再分给下一个 —— 否则同一笔伤害会被减伤「复制」一份，总量凭空变多。
	## ⚠️ 参与队列（`primal_queue`）时目标**此刻**就已经定死（`random = false`）：
	##   和土元素一样可以连射，不必等前一段落地（见 `can_launch_primal_next`）。
	var victims := SIDE_SELF if p.owner == SIDE_OPPONENT else SIDE_OPPONENT
	var rest: Array[Vector2i] = []
	for c: Vector2i in state.board:
		var q: Placement = state.board[c]
		if q != null and q.owner == victims and q.health > 0:
			rest.append(c)
	# 由近及远；距离相同按格序 —— 回放 / 同种子必须逐帧一致（与土元素 / 激光同一条纪律）。
	var ordered: Array[Vector2i] = []
	while not rest.is_empty():
		var best := 0
		for i in range(1, rest.size()):
			var d_new: int = manhattan(rest[i], cell)
			var d_old: int = manhattan(rest[best], cell)
			if d_new < d_old or (d_new == d_old and rest[i] < rest[best]):
				best = i
		ordered.append(rest[best])
		rest.remove_at(best)
	var plan: Array = []
	var left: int = SURVEYOR_POOL
	for c2: Vector2i in ordered:
		if left <= 0:
			break
		var q2: Placement = state.board.get(c2, null)
		if q2 == null or q2.health <= 0:
			continue
		var chunk: int = mini(left, q2.health)
		plan.append({"target": q2, "amount": chunk, "source": SURVEYOR_NAME,
				"src": cell, "random": false})
		left -= chunk
	for hit: Dictionary in plan:
		hit["count"] = plan.size()
		if defer_primal_effects:
			primal_queue.append(hit)
		else:
			_hit_unit(hit.target, int(hit.amount), SURVEYOR_NAME, true, false)
	if not defer_primal_effects:
		_destroy_dead()
	# 溢出：走 `_damage_player` 唯一口 —— 减伤 / 不锈钢盆 / lucky 7 / 森林守护照常生效。
	# 「有没有对对方 HP 造成伤害」按**实际掉血**判（前后差值），不按纸面点数判：
	# 被完全挡下 / 免疫时一样算「没造成伤害」，于是它照样眩晕。
	var spilled := 0
	if left > 0:
		var before_hp: int = state.hp_self if victims == SIDE_SELF else state.hp_opponent
		_damage_player(victims, left, SURVEYOR_NAME)
		var after_hp: int = state.hp_self if victims == SIDE_SELF else state.hp_opponent
		spilled = maxi(0, before_hp - after_hp)
	_log("%s：分配 %d 点伤害（%d 个目标），溢出 %d（对方 HP -%d）" % [
			SURVEYOR_NAME, SURVEYOR_POOL, plan.size(), left, spilled])
	action.emit("survey_beam", {"cell": cell, "total": SURVEYOR_POOL,
			"hits": plan.size(), "left": left, "spilled": spilled,
			"stun": spilled <= 0, "side": p.owner})
	if spilled <= 0:
		_apply_stun(p, SURVEYOR_NAME + "：没打到 HP")
	_tap(p, "%s：计量完毕" % SURVEYOR_NAME)
	_check_game_over()


# ================= R467：枭熊专属 AI =================

func _owlbear_key(src: Vector2i, dst: Vector2i, p: Placement) -> Array:
	## 落点排序键（字典序，越小越好）：① 砸不到人 → 差（1 优于 0）；
	## ② 能砸死几只（多者优先）；③ 有效伤害（不计过杀）；④ 末位按格位定序（确定性）。
	## 跳跃是全场任意格，所以**不按距离给分** —— 挪得近不积累任何优势（与暗杀者同一条理由）。
	var power:= p.effective_power() + _turn_dmg_bonus(p.owner) + _ally_dmg_bonus(p.card, p.owner)
	var cells:= _slam_cells(dst, p.owner)
	var kills:= 0
	var total:= 0
	for c: Vector2i in cells:
		var q:= state.unit_at(c)
		if q == null:
			continue
		var d:= int(preview_hit_damage(q, power, true, false).get("dmg", 0))
		if d < 0:
			d = power
		if d >= q.health:
			kills += 1
		total += mini(d, maxi(q.health, 0))
	return [0 if not cells.is_empty() else 1, -kills, -total, dst.x, dst.y]


func _owlbear_act(cell: Vector2i, p: Placement) -> void :
	## 枭熊 AI：把「原地 + 全图空格」全排一遍，挑最能砸的那个落点；一个都砸不到就原地待命
	## （不乱跳 —— 跳跃没有距离概念，白挪一次只是浪费自己的行动）。
	## 平手时**不优先原地**：能砸到同样多人的落点里，坐标序小的先胜 —— 与暗杀者
	## 「原手优先」不同，因为枭熊原地多半只能砸到 1 只，而换一格常常能砸 2 只。
	var best: Vector2i = cell
	var best_key:= _owlbear_key(cell, cell, p)
	for dst in leap_cells(cell, p.owner):
		if dst == cell:
			continue
		var k:= _owlbear_key(cell, dst, p)
		if k < best_key:
			best_key = k
			best = dst
	if best == cell and _slam_cells(cell, p.owner).is_empty():
		_tap(p, "AI：跳过去也砸不到人")
		return
	_leap(cell, best, p.owner)


# ================= R539/R540：激光巨炮专属 AI =================

func _laser_pick_columns() -> Array[int]:
	## R722：这一轮打哪**两列**（3 选 2，升序返回）。
	## 只摇一次「排除哪一列」，比「洗牌取前二」省一步、也更难写错；
	## 走 `rng` 而不是全局 `randi()` —— `rng.seed` 进存档（`to_dict`），回放才追得回来。
	var out: Array[int] = []
	var skip := rng.randi_range(0, FieldState.BOARD_COLS - 1)
	for c in FieldState.BOARD_COLS:
		if c != skip:
			out.append(c)
	return out


func _laser_aim_mark(side: String) -> void:
	## R722（店长口径「玩家回合开始就要提示这回合打哪两列」）：
	## **玩家回合开始**就把这一轮的炮击列定下来，存进 `state.laser_aim_cols`；
	## 界面只读这一份画提示线 —— 数据源唯一，界面**绝不**自己摇。
	## 开火（`_laser_cannon_act`）读的也是同一份，所以「提示线」== 「真挨打的两列」。
	## 三条边界：
	##   * 场上没有激光巨炮（没进这关 / 已经被拆）→ 清空，不给假警报；
	##   * 炮睡着 / 冰封 / 眩晕（`cannot_act_next_turn()`）→ 这个敌方回合根本不会开火，
	##     同样清空 —— 提示线亮着却不开火，比不亮更糟；
	##   * 只在 `SIDE_SELF` 回合摇：敌方回合摇等于开火前一瞬间才告诉玩家，没有反应窗口。
	if side != SIDE_SELF:
		return
	state.laser_aim_cols.clear()
	var gun: Placement = null
	for c: Vector2i in state.board:
		var q: Placement = state.unit_at(c)
		if q != null and q.owner == SIDE_OPPONENT and q.card.traits.has(LASER_TRAIT):
			gun = q
			break
	if gun == null or gun.cannot_act_next_turn():
		return
	for c2 in _laser_pick_columns():
		state.laser_aim_cols.append(c2)
	_log("激光巨炮：本轮锁定第 %s 列（下一轮齐射）" % _laser_cols_text(state.laser_aim_cols))
	action.emit("laser_aim", {"cols": state.laser_aim_cols.duplicate(),
			"cell": _cell_of(gun), "side": side})


func _laser_cols_text(cols: Array) -> String:
	## 列号给人看：内部 0 起，日志 / 飘字写 1 起（与「第 N 列」的既有说法一致）。
	var parts: Array[String] = []
	for c: Variant in cols:
		parts.append(str(int(c) + 1))
	return "、".join(parts)


func _laser_column_target(cell: Vector2i, foe: String) -> Vector2i:
	## 同列「第一个」敌方单位：从激光巨炮所在行朝**对方半场**逐行扫，
	## 第一个 owner == foe 的格子就是目标；整列扫完都没有 → (-1, -1)。
	## 只朝一个方向扫（不回头看身后）—— 这就是「第一个」的口径。
	## 巨炮一轮要打三列，调用方只借它的**行**当起点、列由 `Vector2i(cell.x, col)` 传入。
	## ⚠️ 不能改成「取曼哈顿最近的敌方单位」：那会把身后的单位也算进来，
	##    与卡面「同列第一个」不是一件事。
	var dir: int = 1 if foe == SIDE_SELF else -1
	var r: int = cell.x + dir
	while r >= 0 and r < FieldState.BOARD_ROWS:
		var c:= Vector2i(r, cell.y)
		var q: Placement = state.unit_at(c)
		if q != null and q.owner == foe:
			return c
		r += dir
	return Vector2i(-1, -1)


func _laser_cannon_act(cell: Vector2i, p: Placement) -> void :
	## 激光巨炮（9241）的唯一行动：不能常规攻击（程 0）→ 整条行动换成这一轮炮击。
	## R722（店长口径）：**一轮随机两列**（不再三列全打），每列各打自己那一列的
	## 「第一个」，列与列之间互不替代。打哪两列**在玩家回合开始就摇好了**
	## （`_laser_aim_mark` → `state.laser_aim_cols`），界面提前一个回合亮提示线 ——
	## 这里只负责照单执行：读同一份列号，绝不现摇，否则「提示线」会骗人。
	##   * 该列有我方单位 → 打**最靠前的那一个**（等同力量的伤害，按攻击类结算）；
	##   * 该列全空 → 直击对方 HP（护盾代受 / 减伤 / 不锈钢盆都照吃，与 attack_hp 同路）。
	## 两列是**两次独立结算**：两列都空就是两笔 HP —— 不要套 `_hp_once_*`（那是给
	## 「单次多格 AOE」只落地一次的规则，套上去会把这门炮的「一列一发」压成一发）。
	## 收尾与 `attack()` / `attack_hp()` 一致：先播报、再收尸、`_tap()` 结束这一轮，
	## 最后才 `_check_game_over()`（顺序反了会在 over 之后还写日志 / 播动作）。
	var foe := SIDE_OPPONENT if p.owner == SIDE_SELF else SIDE_SELF
	var power:= p.effective_power() + _turn_dmg_bonus(p.owner) + _ally_dmg_bonus(p.card, p.owner)
	# 列号读**玩家回合开始**摇好的那一份；读不到（老存档 / 中途召唤出来的炮）才现摇兜底。
	var cols: Array[int] = state.laser_aim_cols.duplicate()
	if cols.size() != LASER_SALVO_COLS:
		cols = _laser_pick_columns()
	# 先把这一轮的**弹道**算出来、一次播报给界面，再逐列结算：
	# 界面收到 `laser_salvo` 就能先拉起光柱（预热 → 张开 → 淡出），
	# 伤害数字 / 闪红跟着光柱**落到那一格**的时刻走 —— 不能先掉血、后见光。
	# `shots[]` 里 `cell` = 这一列第一个我方单位的格子；(-1,-1) = 该列空，改打 HP。
	var shots: Array = []
	for _c in cols:
		shots.append({"col": _c, "cell": _laser_column_target(Vector2i(cell.x, _c), foe)})
	action.emit("laser_salvo", {"src": cell, "side": p.owner, "shots": shots,
			"damage": power, "atk_name": p.card.card_name})
	var n_hit := 0
	var n_hp := 0
	for col in cols:
		if over:
			break            # 某列已经打空 HP → 后面几列不再开火（胜负已定）
		var target:= _laser_column_target(Vector2i(cell.x, col), foe)
		if target.x < 0:
			# 该列没有目标：直击 HP。横幅落点取对方后排行同列（`hp` 事件本来就这么定位）。
			var banner:= Vector2i(back_row(foe), col)
			_log("%s：第 %d 列没有目标 → 直击 HP %d" % [p.card.card_name, col + 1, power])
			_damage_player(foe, power, "激光巨炮")
			n_hp += 1
			action.emit("hp", {"src": cell, "dst": banner, "damage": _last_hp_damage,
					"raw": power, "side": p.owner, "col": col,
					"atk_name": p.card.card_name})
			continue
		var q: Placement = state.unit_at(target)
		if q == null:
			continue          # 理论上不会发生（同帧内没人能插进来），防御性跳过
		var hp_before:= q.health
		var dmg:= _hit_unit(q, power, "激光巨炮", true, true, -1, -1, cell)
		n_hit += 1
		_log("%s 轰击第 %d 列第一个目标 %s：-%d 生命（剩 %d）" % [
				p.card.card_name, col + 1, q.card.card_name, dmg, q.health])
		# 不践踏：溢出只在「打穿的是对方后排单位」时漏到 HP —— 与 `attack()` 的通用规则一字不差。
		var overflow:= 0
		if dmg > hp_before and target.x == back_row(foe):
			overflow = dmg - maxi(hp_before, 0)
		action.emit("attack", {"src": cell, "dst": target, "damage": dmg,
				"side": p.owner, "overflow": overflow,
				"atk_name": p.card.card_name, "def_name": q.card.card_name})
		if q.health <= 0 and _reap(target):
			if overflow > 0:
				_log("溢出伤害：%d 点越过 %s 漏到 HP" % [overflow, q.card.card_name])
				_damage_player(foe, overflow, "溢出")
				action.emit("trample", {"side": foe, "amount": _last_hp_damage, "src": cell,
						"dst": target, "atk_name": p.card.card_name,
						"def_name": q.card.card_name})
	_tap(p, "激光巨炮：%d 列命中 / %d 列直击 HP" % [n_hit, n_hp])
	_check_game_over()



# ================= R111：鸭子暗杀者专属 AI =================

func _assassin_other_ally(p: Placement) -> bool:
	## 被动条件：**己方场上还有「暗杀」以外的单位**（含鸭之暗面这种非暗杀怪物）。
	## 只剩暗杀者（或只剩它自己）→ 条件不成立，被动关闭。
	for c: Vector2i in state.board:
		var q: Placement = state.board[c]
		if q != p and q.owner == p.owner and not q.card.traits.has(ASSASSIN_TRAIT):
			return true
	return false


func _assassin_passive(p: Placement) -> bool:
	## 带「暗杀」trait 且被动条件成立 → 「不能打 HP + 可闪现」模式。
	## **引擎里唯一的判定口**：hp_targets 门禁、move 的 blink、AI 分派都读它。
	if p == null or not p.card.traits.has(ASSASSIN_TRAIT):
		return false
	return _assassin_other_ally(p)


func _assassin_cells(src: Vector2i) -> Array[Vector2i]:
	## 闪现候选：全场空格（排除对方后排行）+ 起点自身（原地也是一种选择）。
	var out: Array[Vector2i] = [src]
	var banned:= forbidden_row_for(SIDE_OPPONENT)
	for r in FieldState.BOARD_ROWS:
		if r == banned:
			continue
		for col in FieldState.BOARD_COLS:
			var c:= Vector2i(r, col)
			if not state.board.has(c) and not state.is_cell_sealed(c):
				out.append(c)   # R990 大蒜：暗杀者闪现候选排除封锁格（否则 move() 拒绝 → 白掉一次行动）
	return out


func _assassin_cell_key(src: Vector2i, dst: Vector2i, p: Placement) -> Array:
	## 闪现候选排序键（字典序，越小越好）：
	##   ① **能打到我方单位才算有效落点**（0 优于 1）；
	##   ② 能打时：目标血量越低越好（易击杀）、力量越高越好（威胁大）；
	##   ③ 平手时**原地优先**（manhattan 0）→ 不会无意义乱跳；末位按格位定序（确定性可复现）。
	##
	## ⚠️ R379（用户口径「必须确保自己能攻击到敌方单位才移动」）：
	##   **这里不再有「打不到就往前靠」那一档**。闪现是全场任意空格、不受距离与阻挡影响 ——
	##   「离得近」不积累任何优势（下回合照样能从任何一格闪到最优位），单纯挪位置只是
	##   白烧一次行动，玩家看到的就是「AI 抽风乱跳」。
	##   于是「一个落点都打不到」时所有候选在 ①②上完全平手 → ③ 原地胜出 →
	##   `_assassin_step` 返回 null → 这回合按兵不动，把局面交给能打到的同伴
	##   （鸭子骑士 / 鸭之暗面）处理。
	var targets:= legal_attack_targets(dst, SIDE_OPPONENT, p.card)
	var can_hit:= 1 if targets.is_empty() else 0
	var t_hp:= 999
	var t_pow:= 0
	if not targets.is_empty():
		var q:= state.unit_at(_ai_pick_card_target(targets, p))
		if q != null:
			t_hp = q.health if q.health > 0 else 999
			t_pow = q.effective_power()
	return [can_hit, t_hp, - t_pow, manhattan(src, dst), dst.x, dst.y]


func _assassin_step(src: Vector2i, p: Placement) -> Variant:
	## 选出要闪现到的格子；null = 原地更好（不动）。
	var best: Vector2i = src
	var best_key:= _assassin_cell_key(src, src, p)
	for dst in _assassin_cells(src):
		if dst == src:
			continue
		var k:= _assassin_cell_key(src, dst, p)
		if k < best_key:
			best_key = k
			best = dst
	if best == src:
		return null
	return best


# ================= R541：普罗诺亚之影（9242）=================
#
# 它不是「专属 AI」型单位（有程 1 / 速 1，走通用 AI 正常推进 + 攻击）；
# 全部特色发生在**敌方回合开始时**（`_begin_turn` 的 SIDE_OPPONENT 分支）：
#   ① `_siege_construct_tick()` —— 已在场的炮击构装体给一个友军 +1 力量；
#   ② `_pronoia_morph()` —— 按玩家上回合的出牌类型召唤 / 变形构装体。
# 顺序不能反：先成长、后召唤（与既有的「回合开始成长排在召唤之前」同口径）。

func _pronoia_find(side: String) -> Array:
	## 返回 `[普罗诺亚之影的格子, 当前构装体的格子]`，没有的那项是 `Vector2i(-1, -1)`。
	## 两个都取 `entry_seq` 最小的那个（本关各只有一只，纯粹为了确定性与回放可复现）。
	var boss := Vector2i(-1, -1)
	var boss_seq := 1 << 30
	var cons := Vector2i(-1, -1)
	var cons_seq := 1 << 30
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p == null or p.owner != side or p.card == null:
			continue
		if p.card.traits.has(PRONOIA_TRAIT) and p.entry_seq < boss_seq:
			boss = cell
			boss_seq = p.entry_seq
		if p.card.traits.has(CONSTRUCT_TRAIT) and p.entry_seq < cons_seq:
			cons = cell
			cons_seq = p.entry_seq
	return [boss, cons]


func _pronoia_mode() -> String:
	## 「对方本回合使用最多的卡牌类型」→ 形态：`"siege"` / `"shield"` / `"swift"`。
	## 分组按卡面：盟友 + 工事 / 技能 + 场地 / 其余（效果、诅咒…）。
	## **平手时前面的档位先胜**（`>=`）—— 玩家能预测，也能主动把结果推向某一支；
	## 换成随机会让这关的读牌变成猜拳，与「根据敌人行动改变策略」的题面相反。
	## 一张牌都没用 → `""`（保持当前形态：不召唤、不变形）。
	var ally := int(state.self_turn_kinds.get("盟友", 0)) + int(state.self_turn_kinds.get("工事", 0))
	var skill := int(state.self_turn_kinds.get("技能", 0)) + int(state.self_turn_kinds.get("场地", 0))
	var other := 0
	for k in state.self_turn_kinds:
		var ks := str(k)
		if ks == "盟友" or ks == "工事" or ks == "技能" or ks == "场地":
			continue
		other += int(state.self_turn_kinds[k])
	if ally + skill + other <= 0:
		return ""
	if ally >= skill and ally >= other:
		return "siege"
	if skill >= ally and skill >= other:
		return "shield"
	return "swift"


func _pronoia_proto(mode: String) -> CardData:
	## 形态 → 卡（**独立副本**：`from_dict` + traits / affixes 深拷，改它不会串到卡库）。
	var cid := SIEGE_CONSTRUCT_ID
	if mode == "shield":
		cid = SHIELD_CONSTRUCT_ID
	elif mode == "swift":
		cid = SWIFT_CONSTRUCT_ID
	var repo := CardRepo.load_json()
	if repo == null:
		return null
	var base: CardData = repo.get_card(cid)
	if base == null:
		push_error("普罗诺亚之影：卡库缺少构装体 %d" % cid)
		return null
	var copy := CardData.from_dict(base.to_dict())
	copy.traits = (copy.traits as Array).duplicate()
	copy.affixes = (copy.affixes as Array).duplicate()
	return copy


func _pronoia_morph(side: String) -> void :
	## 敌方回合开始时结算一次。三种结果：
	##   * 没出牌 → 保持（只写一句日志）；
	##   * 场上没有构装体（= 它是唯一的己方单位）→ 扣 `PRONOIA_MORPH_COST` 生命召唤一个；
	##   * 已有构装体 → 原地变形，**保留已受伤害**。
	## ⚠️ 生命不足时**不召唤**（不让它把自己扣死）：这关的胜负不该是「对面自爆」。
	var found := _pronoia_find(side)
	var boss_cell: Vector2i = found[0]
	if boss_cell.x < 0:
		return
	var mode := _pronoia_mode()
	if mode == "":
		_log("普罗诺亚之影：对方本回合没有使用任何卡牌 → 保持当前形态")
		return
	var proto := _pronoia_proto(mode)
	if proto == null:
		return
	var cons_cell: Vector2i = found[1]
	if cons_cell.x >= 0:
		_pronoia_transform(cons_cell, proto, side, mode)
		return
	var boss: Placement = state.unit_at(boss_cell)
	if boss == null:
		return
	if boss.health <= PRONOIA_MORPH_COST:
		_log("普罗诺亚之影：生命只剩 %d，不足以支付 %d 点召唤代价 → 保持当前形态" % [
				boss.health, PRONOIA_MORPH_COST])
		return
	var spot := _free_cell_near(boss_cell, side)
	if spot == Vector2i(-1, -1):
		_log("普罗诺亚之影：己方半场没有空位 → 本回合召唤失败")
		return
	boss.health -= PRONOIA_MORPH_COST
	_log("普罗诺亚之影：损失 %d 点生命（剩 %d）→ 召唤 %s（%s）" % [
			PRONOIA_MORPH_COST, boss.health, proto.card_name, spot])
	var summoned := state.place(proto, spot, side, true)
	action.emit("place", {"cell": spot, "card": proto, "side": side, "summon": true})
	action.emit("pronoia_morph", {"cell": spot, "old": null, "new": proto,
			"mode": mode, "summon": true, "cost": PRONOIA_MORPH_COST,
			"hp": boss.health, "src": boss_cell})
	_on_ally_entered(summoned, side)


func _pronoia_transform(cell: Vector2i, proto: CardData, side: String, mode: String) -> void :
	## 「当前构装体变成对应形态（保留受伤）」—— 原地换卡，**不走 `place`**：
	##   * `place` 会把生命重置成满血、重发行动轮、重跑入场（那是「新单位」的语义）；
	##   * 这里是**同一只构装体换了个形态**：生命按「已损失量」平移，行动轮按新卡重算，
	##     不触发任何入场 / 死亡 / 击杀记账。
	## 三档最大生命都是 50，所以「保留受伤」不会因为换血上限而被打死；仍夹一个 `maxi(1, …)` 兜底。
	var old: Placement = state.unit_at(cell)
	if old == null or old.card == null:
		return
	if old.card.id == proto.id:
		_log("普罗诺亚之影：构装体已经是 %s → 形态不变" % proto.card_name)
		return
	var old_card: CardData = old.card
	var lost := maxi(0, old_card.health - old.health)
	old.card = proto
	old.health = maxi(1, proto.health - lost)
	old.acts_left = state.unit_actions(old, side)
	old.acts_total = old.acts_left
	_log("普罗诺亚之影：%s → %s（保留已受 %d 点伤害，现 %d/%d）" % [
			old_card.card_name, proto.card_name, lost, old.health, proto.health])
	action.emit("pronoia_morph", {"cell": cell, "old": old_card, "new": proto,
			"old_name": old_card.card_name, "mode": mode, "summon": false,
			"lost": lost, "health": old.health, "max": proto.health})


func _siege_construct_tick(side: String) -> void :
	## 炮击构装体（9243）：「每个回合开始时，使一个其他友方单位力量 +1」。
	## 挑谁：**当前力量最高**的那个友方单位（同力量取 `entry_seq` 小的）——
	## 增益落在最吃力量的人身上，且不带随机，回放天然可复现。
	## 走 `atk_buff`（与鸭子骑士 / 启示者同一条「永久累计、无上限」通道）：
	## ⚠️ 不能用 `_apply_growth` 那种 `GROW_CAP` 封顶的口，卡面没写上限。
	for cell: Vector2i in state.board:
		var p: Placement = state.board[cell]
		if p == null or p.owner != side or p.card == null:
			continue
		if not p.card.traits.has(SIEGE_TRAIT):
			continue
		var best: Placement = null
		var best_cell := Vector2i(-1, -1)
		for c2: Vector2i in state.board:
			var q: Placement = state.board[c2]
			if q == null or q.owner != side or q == p:
				continue
			if best == null or q.effective_power() > best.effective_power() \
					or (q.effective_power() == best.effective_power() and q.entry_seq < best.entry_seq):
				best = q
				best_cell = c2
		if best == null:
			_log("%s：场上没有其他友方单位 → 本回合力量 +1 落空" % p.card.card_name)
			continue
		best.atk_buff += 1
		_log("%s：使 %s 力量 +1（现 %d）" % [
				p.card.card_name, best.card.card_name, best.effective_power()])
		action.emit("construct_grow", {"cell": best_cell, "amount": 1,
				"name": best.card.card_name, "src": cell})


func _assassin_act(cell: Vector2i, p: Placement) -> void :
	## 鸭子暗杀者专属 AI（R111）：行动时先闪现到最优空格，再打射程内的我方单位。
	## 它打不到对方 HP（hp_targets 已门禁），所以只要「找最好落点 → 打得到就打」。
	## R379：**打不到就不闪**（`_assassin_cell_key` 里已去掉「逼近」档）——
	## 闪现全场可达，挪位置换不来任何下回合优势，只会白烧一次行动。
	var dst = _assassin_step(cell, p)
	if dst != null:
		move(cell, dst, SIDE_OPPONENT, true)
		if over:
			return
		var moved:= state.unit_at(dst)
		if moved == null:
			# R400（用户报「敌人 AI 卡死」）：闪现**没落地**也必须横置。
			# 不 tap 的话 `ai_action_queue()` 下一拍又把它排回队首 → 敌方回合永远不结束。
			# 已知三种起因：被禁足（`rooted > 0`；R503 起已无施加者，只剩旧档）、本回合已移动过
			# （`moved` 且 `acts_left <= 1`）、落点被占。
			# ⚠️ 普通 AI 那条早有 `_tap(p, "AI：推进失败")` 兜底，暗杀者这条 R111 漏了。
			# ⚠️ 还要先确认它仍在场上：闪现途中被打死时 `_cell_of()` 是 (-1,-1)，
			#    对一个已离场的对象调 `_tap()` 会 emit 一个不存在的格子。
			if _cell_of(p) != Vector2i(-1, -1):
				_tap(p, "AI：暗杀者闪现未落地（禁足 / 已移动 / 落点被占）")
			return
		cell = dst
		p = moved
	if _ai_attack_if_any(cell, p):
		return
	_tap(p, "AI：暗杀者按兵不动（这一格怎么闪都打不着，交给同伴）")


# ================= R111：暗影领主成长 / 暗杀召唤 =================

func _refresh_dark_lord(side: String) -> void :
	## 鸭之暗面（9124）：「暗影领主」单位按**己方存活暗杀者数**获得 +3 力 / +1 速。
	## ⚠️ 只改 Placement 字段（`dark_lord_atk` / `dark_lord_speed`），**不碰 card** ——
	## 敌方关卡单位用的是卡库共享实例，写 card 会跨局泄漏；不写 card 也就无需离场还原。
	## 调用点 = 数量会变的三处：开局/召唤、单位被击破、每个回合开始。
	var n:= 0
	for c: Vector2i in state.board:
		var q: Placement = state.board[c]
		if q.owner == side and q.card.traits.has(ASSASSIN_TRAIT):
			n += 1
	for c2: Vector2i in state.board:
		var p: Placement = state.board[c2]
		if p.owner != side or not p.card.traits.has(SHADOW_LORD_TRAIT):
			continue
		p.dark_lord_atk = n * DARK_LORD_ATK_PER_ASSASSIN
		p.dark_lord_speed = n * DARK_LORD_SPEED_PER_ASSASSIN


# ================= R152：赫卡同克瑞斯孤军 =================

func _refresh_hecaton(side: String) -> void:
	## 赫卡同克瑞斯（9136）：场上**只有它一个**己方单位时，孤军 buff 成立
	## → `hecaton_atk = HECATON_ATK_BUFF`（+2 力），否则归 0。
	## 与 `_refresh_dark_lord` 完全同范式：只写 Placement 字段、不碰 card，
	## 调用点 = 数量会变的五处：双方回合开始、开局（enable_enemy_effects）、
	## 单位被击破、召唤落地。
	var n:= 0
	for c: Vector2i in state.board:
		var q: Placement = state.board[c]
		if q.owner == side and q.health > 0:
			n += 1
	for c2: Vector2i in state.board:
		var p: Placement = state.board[c2]
		if p.owner != side or p.card.id != HECATON_ID:
			continue
		var before:= p.hecaton_atk
		p.hecaton_atk = HECATON_ATK_BUFF if n == 1 else 0
		if p.hecaton_atk != before:
			_log("赫卡同克瑞斯孤军：%s（场上己方单位数 %d）" % [
					"力 +%d、攻击伤害减半" % HECATON_ATK_BUFF if p.hecaton_atk > 0 else "失效",
					n])


# ================= R969：量产型赫利俄斯「孤军自毁」 =================

var _lonely_helios_busy:= false

func _lonely_mass_helios(side: String) -> void:
	## 量产型赫利俄斯（9137，R969）：「**场上没有其他盟友时死亡**」。
	##   * 判据 = 该方场上有没有 `kind == "盟友"` 的**其他**单位。9137 自己是工事，
	##     所以「其他盟友」就是字面意义的盟友卡 —— 卡面没写「己方单位」，工事不算；
	##     两座塔彼此也救不了对方（它们都不是盟友）。
	##   * 调用点：① 双方回合开始（`_begin_turn` 两个分支，紧跟 `_refresh_hecaton`）；
	##            ② 任何单位离场之后（`_settle_death` 同位置）—— 于是「打光最后一支盟友」
	##            当场见效，不必拖到下一回合。
	##   * R993 已知口径（刻意保留，不是漏判）：**非死亡离场**（场上变形 / 回手 / 消失）
	##            不会立刻触发，要等该方下一次回合开始。实战里 9137 只有两条来路 ——
	##            关卡摆位（开局就有盟友）与 9147 流水线装配（`_assembly_tick` 之后紧跟本函数），
	##            两条都已被覆盖；变形类效果够不到敌方工事，所以差这一拍不影响任何关卡。
	##            ⚠️ 若以后新增「把盟友变形 / 移走」的敌方来源，记得在这里补一个触发口。
	##   * 死亡走 `_reap()`：真死、溢出、送葬、暗影领主 / 孤军重算全都照常，
	##     自毁也是一条正规的命，不能拿 `_destroy()` 硬删。
	##   * `_lonely_helios_busy` 防递归：`_reap()` → `_destroy()` → `_settle_death()` 会再进来。
	if over or _lonely_helios_busy:
		return
	var has_ally:= false
	for cell: Vector2i in state.board:
		var q: Placement = state.board[cell]
		if q != null and q.owner == side and q.card != null and q.card.kind == "盟友":
			has_ally = true
			break
	if has_ally:
		return
	var doomed: Array[Vector2i] = []
	for cell2: Vector2i in state.board:
		var t: Placement = state.board[cell2]
		if t == null or t.owner != side or t.card == null:
			continue
		if t.card.id == MASS_HELIOS_ID and t.health > 0:
			doomed.append(cell2)
	if doomed.is_empty():
		return
	_lonely_helios_busy = true
	for cell3: Vector2i in doomed:
		var t3: Placement = state.unit_at(cell3)
		if t3 == null or t3.health <= 0:
			continue
		_log("量产型赫利俄斯：场上没有其他盟友 → 自毁")
		t3.health = 0
		_reap(cell3)
	_lonely_helios_busy = false
	_check_game_over()


# ================= R270：夜鸭「惧光」 =================

func _refresh_night_owl() -> void:
	## 夜鸭（9027）：**奇数回合**（`turn_number % 2 == 1`，即玩家看到的第 1/3/5… 回合）
	## 移动速度 -1、攻击距离 -1，偶数回合恢复 —— 用户口径「削弱夜鸭：奇数回合时，
	## 移动速度攻击距离-1」。
	## R324 追加：同一回合内力量**临时减半**（用户口径「攻击力也临时减半，仅临时，
	## 不要和原本永久加攻冲突」）—— 减半不在这里做，只在 `Placement.effective_power()`
	## 的出口按本字段折半，于是永久加攻（夜行 / 各类 atk_buff）的字段分文不动。
	## 与 `_refresh_dark_lord` 同范式：**只写 Placement 字段、不碰 card**
	## （敌方关卡单位用的是卡库共享实例，写 card 会跨局泄漏；不写 card 也就无需离场还原）。
	## 调用点 = 双方回合开始各一次（`_begin_turn` 两个分支）+ 开局
	## —— 同一个「回合」内两侧看到的状态一致，夜鸭不会因为换边而忽强忽弱。
	## ⚠️ 一律用 `turn_number`（我方回合数）判奇偶，**不要用 `turn_total`**：
	##    后者双方各 +1，敌方回合永远是偶数 → 夜鸭等于没被削。
	var weak:= NIGHT_DUCK_WEAK if turn_number % 2 == 1 else 0
	# R340：敌方效果区有「永夜」（9178）→ 夜鸭永不虚弱（奇数回合也按 0 结算）。
	# 只影响**敌方**夜鸭：`state.enemy_effects` 是对方的常量区，玩家侧的夜鸭不吃这条。
	if weak > 0 and _zone_has(state.enemy_effects, ETERNAL_NIGHT_TRAIT):
		weak = 0
	for c: Vector2i in state.board:
		var p: Placement = state.board[c]
		if p.card != null and p.card.id == NIGHT_DUCK_ID:
			p.night_owl_weak = weak


func _assassin_summon(side: String, initial:= false) -> void :
	## 暗影召唤（9125，R111）：效果区有「暗杀召唤」时，**战斗开始时**（initial=true）
	## 以及**每 value 个回合**召唤一只鸭子暗杀者 —— 落在**己方半场**的空格
	## （不空手压到对面半场）；半场满则跳过。召唤后立刻重算暗影领主加成。
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var interval:= 0
	var src:= "暗杀召唤"
	for c: CardData in zone:
		if c.traits.has(ASSASSIN_SUMMON_TRAIT) and c.value > interval:
			interval = c.value
			src = c.card_name
	if interval <= 0:
		return
	if not initial:
		var tick:= turn_number if side == SIDE_SELF else opp_turns
		if tick % interval != 0:
			return
	var repo:= CardRepo.load_json()
	var card: CardData = repo.get_card(ASSASSIN_ID)
	if card == null:
		return
	var spot:= _random_free_half_cell(side)
	if spot == Vector2i(-1, -1):
		_log("%s：己方半场已满，无法召唤鸭子暗杀者" % src)
		return
	var copy:= CardData.from_dict(card.to_dict())
	var summoned:= state.place(copy, spot, side, true)
	_log("%s%s：召唤了一只鸭子暗杀者（%s）" % [
			src, "（开局）" if initial else "（每 %d 回合）" % interval, spot])
	action.emit("place", {"cell": spot, "card": copy, "side": side})
	_on_ally_entered(summoned, side)
	_refresh_dark_lord(side)
	_refresh_hecaton(side)


func _frost_ward_check(side: String) -> void :
	## R464：寒霜结界（9210）的自检 —— 它**不施加任何东西**。
	## 那张效果卡描述的是「每 2 个回合，所有友方单位力量 +1（最多累计 +4）」，
	## 真正在跑的是关卡的 `enemy_growth`：`configure_growth()` 记配置，`_sync_enemy_growth()`
	## 把层数写进每个敌方单位的 `atk_growth` —— 这是**全场**，与卡面写的「所有友方单位」一致。
	## 这里只查一件事：效果区挂了「寒霜」但这一关没配成长曲线 → 卡在台上不出活。
	## （静默失效最难查，宁可留一条日志；正常关卡不会走到这一条。）
	var zone: Array[CardData] = state.effects if side == SIDE_SELF else state.enemy_effects
	var src:= ""
	for c: CardData in zone:
		if c.traits.has(FROST_WARD_TRAIT):
			src = c.card_name
			break
	if src != "" and growth_cfg.is_empty():
		_log("⚠️ %s 已启用，但这一关没有配 enemy_growth —— 卡面写的力量成长不会发生" % src)


# ============================================================ R439 战斗存档
## 引擎层的跨回合字段 + 整份 FieldState 的序列化（调试 / 回放 / 工具用）。
## ⚠️ R477（用户口径）：**战斗存档不再用它** —— 续档一律回到这一场开打之前，
##    所以别把这个当「存档口」调；要改续档行为看 `battle_scene._mark_battle_checkpoint()`。
func save_battle() -> Dictionary:
	return {
		"turn_number": turn_number,
		"turn_total": turn_total,
		"opp_turns": opp_turns,
		"ai_enabled": ai_enabled,
		"battle_kind": battle_kind,
		"win_on_boss": win_on_boss,
		"enemy_hp_infinite": enemy_hp_infinite,
		"duck_revive_chance": duck_revive_chance,
		"turn_dmg_bonus": turn_dmg_bonus,
		"turn_spell_bonus": turn_spell_bonus,
		"deer_bonus": deer_bonus,
		"basin_charge": basin_charge,
		"self_relics": Array(self_relics),
		"state": state.save_dict(),
		"rng_seed": rng.seed,
		"rng_state": rng.state,
	}


func apply_battle(d: Dictionary) -> bool:
	## 用检查点覆盖当前局面。返回 False = 这份快照不能用（调用方保留新开局）。
	if d.is_empty() or state == null:
		return false
	var st: Variant = d.get("state", {})
	if not (st is Dictionary) or (st as Dictionary).is_empty():
		return false
	turn_number = int(d.get("turn_number", turn_number))
	turn_total = int(d.get("turn_total", turn_total))
	opp_turns = int(d.get("opp_turns", opp_turns))
	ai_enabled = bool(d.get("ai_enabled", ai_enabled))
	battle_kind = str(d.get("battle_kind", battle_kind))
	win_on_boss = int(d.get("win_on_boss", win_on_boss))
	enemy_hp_infinite = bool(d.get("enemy_hp_infinite", enemy_hp_infinite))
	duck_revive_chance = int(d.get("duck_revive_chance", duck_revive_chance))
	turn_dmg_bonus = int(d.get("turn_dmg_bonus", turn_dmg_bonus))
	turn_spell_bonus = int(d.get("turn_spell_bonus", turn_spell_bonus))
	deer_bonus = int(d.get("deer_bonus", deer_bonus))
	basin_charge = int(d.get("basin_charge", basin_charge))
	var rl: Array[int] = []
	var rel: Variant = d.get("self_relics", [])
	if rel is Array:
		for x: Variant in rel:
			rl.append(int(x))
	self_relics = rl
	if d.has("rng_seed"):
		rng.seed = int(d["rng_seed"])
		rng.state = int(d["rng_state"])
	state.apply_dict(st)
	current_side = SIDE_SELF
	over = false
	result = ""
	result_reason = ""
	log.clear()
	return true


# Structured assembly. Pool contents are supplied by future cards, not hardcoded IDs.
const AssembleRules = preload("res://scripts/assemble_rules.gd")
var _assemble_active: Dictionary = {}
## R716：组合产物「下半 note 自带时机」的**记账队列**（此刻还没到结算时点）。
## 元素 = {"side","iid","name","when","effects"}；在 `_end_turn_surplus` 里按 when 兑现。
var _assemble_deferred: Array = []
var assemble_combo_pending := false   # R559 组合（传授 8084）：等玩家拖 3 张卡组合
## R580 黑暗嵌合：当前这次组合由它发起（确认时给产物加「保存」+ 按力量值扫全场）。
## 排队中的机会把标记存在 `_combo_queue` 的 `fusion` 键里，弹出时再灌回这里。
var _dark_fusion_active := false
## 打出时那张技能卡被附魔烤进去的 `power`（伤害 +8）—— 只补进 AOE，不吃其它技能加成。
var _dark_fusion_power_bonus := 0
## R582 技术结合：第①槽被强制底座占用，玩家不能换、不能撤回。
var combo_force_attr := false
var _combo_cards: Array = []
var _combo_attr := -1
var _combo_upper := -1
var _combo_lower := -1
## R572：排队中的组合机会（pending 期间又来一次 → 记这里，当前这次确认/落空后立刻开下一次）。
## 元素 = {"label": 来源名, "scope": 候选池范围}；scope = "" = 全角色，其余 = 该角色卡池。
var _combo_queue: Array = []
func _note_unit_entered(p: Placement, _how: String) -> void:
	if p != null:
		_assemble_execute(p, _cell_of(p), "enter")

func _assemble_tick(side: String, trigger: String) -> void:
	var units: Array = state.board.values().duplicate()
	for p: Placement in units:
		if p.owner == side and _cell_of(p) != Vector2i(-1, -1):
			_assemble_execute(p, _cell_of(p), trigger)

func _assemble_execute(p: Placement, cell: Vector2i, trigger: String) -> void:
	if p == null or p.card == null or p.card.assemble.is_empty():
		return
	var key := str(p.card.assemble.get("trigger", ""))
	# R567：产物只有**一个扳机** —— 上半那张卡提供的。下半没有扳机（它的效果挂在同一个扳机上），
	# 这里把上半段 + 下半段按顺序拼起来结算。显示侧同样不印下半的扳机，两边由此一致。
	if key not in AssembleRules.TRIGGERS:
		_log("组合：未支持的时机 " + key)
		return
	var execution_key := str(p.get_instance_id()) + ":" + trigger
	# R585：上半可以带**独立入场段** enter_effects —— 它不挂主扳机（跟犀牛 9016 的
	# passive 同一思路：卡自带的效果单独结算），只在 enter 时兑现一次；主扳机该触发时
	# 再按原口径拼 effects + lower_effects。两段共用同一个执行循环，判据不许另写一份。
	var enter_key := str(p.get_instance_id()) + ":enter_effects"
	var enter_q: Array = (p.card.assemble.get("enter_effects", []) as Array).duplicate(true)
	var has_enter := trigger == "enter" and not enter_q.is_empty() and not _assemble_active.has(enter_key)
	var has_main := key == trigger and not _assemble_active.has(execution_key)
	# R775：上半可带**独立回合开始段** turn_start_effects（幽灵「自己回合开始时自毁」）。
	# 与入场段同源：不挂主扳机，只在 turn_start 兑现一次（自毁后单位离场，天然不重复）。
	var ts_key := str(p.get_instance_id()) + ":turn_start_effects"
	var ts_q: Array = (p.card.assemble.get("turn_start_effects", []) as Array).duplicate(true)
	var has_ts := trigger == "turn_start" and not ts_q.is_empty() and not _assemble_active.has(ts_key)
	if not has_enter and not has_main and not has_ts:
		if key == trigger and _assemble_active.has(execution_key):
			_log("组合：跳过同一结算链中的重复触发 " + trigger)
		return
	var fx_queue: Array = []
	if has_enter:
		# 入场段是一次性的：enter_key 不随结算链 erase，同一实例只兑现一次。
		_assemble_active[enter_key] = true
		fx_queue.append_array(enter_q)
	if has_ts:
		_assemble_active[ts_key] = true
		fx_queue.append_array(ts_q)
	if has_main:
		_assemble_active[execution_key] = true
		fx_queue.append_array((p.card.assemble.get("effects", []) as Array).duplicate(true))
		# R716：下半 note 自带**结算时点**（黑暗领主「在本回合结束时」）时，主扳机这一刻
		# 只记账、不当场结算 —— 否则「攻击后：在本回合结束时回复5点费用」会变成攻击后
		# 立刻 +5（卡面写 A 时机、实际按 B 结算）。记账的段在回合结束走同一个执行循环。
		# 主扳机**本来就是**那一刻（turn_end）就不必绕，当场结算。
		var lower_q: Array = (p.card.assemble.get("lower_effects", []) as Array).duplicate(true)
		var defer_tr := AssembleRules.defer_of(str(p.card.assemble.get("lower_note", "")))
		if defer_tr != "" and defer_tr != trigger:
			_assemble_defer(p, lower_q, defer_tr)
		else:
			fx_queue.append_array(lower_q)
	for fx in fx_queue:
		_assemble_apply_fx(p, cell, fx)

	_assemble_active.erase(execution_key)

func _assemble_apply_fx(p: Placement, cell: Vector2i, fx: Variant) -> void:
	## R716：组合动作的**唯一执行循环** —— 上半段 / 入场段 / 下半段 / 延后段全走这一份。
	## 抽成函数只为让「下半 note 自带时机」的延后结算原样复用它；另写一份 match
	## 必然跟这里漂移（少一个动作就静默不结算，卡面和实际对不上）。
	if not AssembleRules.valid_effect(fx):
		_log("组合：无效动作 " + str(fx))
		return
	var value := int(fx.get("value", 0))
	match str(fx.type):
		"add_card":
			# R584：把指定卡加入手卡（组合只能由玩家发动）。每张都造独立实例，
			# 不共享 CardData 引用；手牌满时按既有口径改投弃牌区。
			# R585：from="deck" 时改成**从卡组捞**（与 _cluster_turret_reload 同口径）：
			# 卡组里没有就跳过，不凭空造卡；手牌满照样进弃牌区。
			# ⚠️ R970：**到手后的费用修饰必须跟着搬**。这条动作在母卡里有两条独立实现口
			#   ——`_water_element_fetch`（漩涡实例本体 `cost = 0`）与 `_feed_upgrade_card`
			#   （升级写 `state.hand_free`，离手恢复原价）。组合这里以前只 append 进手牌，
			#   于是「水元素 / 无限装甲当组合下半」时白送一张原价牌：卡面写着 0 费、实扣原价。
			#   * `cost`：直接改实例本体费用（< 0 = 不改）；
			#   * `free_in_hand`：写 `state.hand_free`（**在手牌里** 0 费，离手恢复）。
			var ac_cost: int = int(fx.get("cost", -1))
			var ac_free: bool = bool(fx.get("free_in_hand", false))
			var ac_src: CardData = CardRepo.load_json().get_card(int(fx.get("card_id", 0)))
			if ac_src == null:
				_log("组合：加卡目标不存在 %d" % int(fx.get("card_id", 0)))
			else:
				var ac_n: int = maxi(1, value)
				var ac_from_deck := str(fx.get("from", "")) == "deck"
				for ac_i in range(ac_n):
					var ac_inst: CardData = null
					if ac_from_deck:
						var ac_di := -1
						for ac_j in state.deck.size():
							if state.deck[ac_j].id == int(fx.get("card_id", 0)):
								ac_di = ac_j
								break
						if ac_di < 0:
							_log("组合：卡组里没有「%s」" % ac_src.card_name)
							continue
						ac_inst = _own_card(state.deck[ac_di])
						state.deck.remove_at(ac_di)
					else:
						ac_inst = _new_own_card(ac_src)
					# R970：本体 0 费在**进手之前**就烤进实例 —— 与 `_water_element_fetch` 同口径
					# （手牌满落进弃牌区也保持 0 费，之后洗回牌库再抽到仍是 0 费）。
					if ac_cost >= 0:
						ac_inst.cost = ac_cost
					if state.hand_full():
						state.discard.append(ac_inst)
					else:
						state.hand.append(ac_inst)
						# `hand_free` 只在**真进了手牌**时才写：判据是 `cost_of` 里
						# 「此刻还在不在手牌里」，写进弃牌区那张没有任何意义。
						if ac_free:
							state.hand_free[ac_inst] = true
				var ac_note := ""
				if ac_cost >= 0:
					ac_note = "（费用 %d）" % ac_cost
				elif ac_free:
					ac_note = "（在手牌里 0 费）"
				_log("组合：加入 %d 张「%s」%s" % [ac_n, ac_src.card_name, ac_note])
		"add_card_to_deck":
			# R585：集束炮台入场句 —— 往抽牌库塞 N 张指定卡的独立实例。
			# 与 _cluster_turret_enter 同一条路：from_dict 复制，不共享卡库引用。
			if p.owner != SIDE_SELF:
				_log("组合：非我方跳过入库")
			else:
				var ad_src: CardData = CardRepo.load_json().get_card(int(fx.get("card_id", 0)))
				if ad_src == null:
					_log("组合：入库目标不存在 %d" % int(fx.get("card_id", 0)))
				else:
					var ad_n: int = maxi(1, value)
					for ad_i in range(ad_n):
						var ad_inst := CardData.from_dict(ad_src.to_dict())
						_deck_add_random(ad_inst)
						action.emit("deck_added", {"card": ad_inst, "side": p.owner})
					_log("组合：抽牌库 +%d 张「%s」" % [ad_n, ad_src.card_name])
		"draw":
			if p.owner == SIDE_SELF:
				_draw_many(value)
			else:
				_assemble_opponent_draw(value)
		"draw_if_third":
			# R846：影子猫 8006 的下半句 —— 本回合**其他**卡已用满 SHADOW_CAT_NEED 张才抽 value 张。
			# 判据与母卡 `_shadow_cat_trigger` 同源（`*_card_plays` 在组合结算时**不含**产物自己）。
			var dft_plays: int = state.self_card_plays if p.owner == SIDE_SELF else state.opp_card_plays
			if dft_plays < SHADOW_CAT_NEED:
				_log("组合：抽牌条件不满足（本回合已用 %d 张其他卡，需 %d 张）" % [
						dft_plays, SHADOW_CAT_NEED])
				return
			if p.owner == SIDE_SELF:
				_draw_many(value)
			else:
				_assemble_opponent_draw(value)
		"buff":
			p.card = _renew_field_card(p)
			p.upgrade_atk += value
			p.upgrade_hp += value
			p.card.health += value
			p.health += value
		"buff_per_cannon":
			# R980：聚能机兵 8073 的下半句 —— 本次对战每用过一张「聚能炮击」→ 力量 +N。
			# 计数据唯一口 `state.self_cannon_plays`（记账口 `_note_card_played`），与母卡
			# `_cannon_mech_enter` 同源；母卡只加力量不加生命，这里照同口径。
			var bpc_n: int = state.self_cannon_plays
			if bpc_n <= 0:
				_log("组合：本次对战还没用过「聚能炮击」 → 力量不变")
				return
			p.card = _renew_field_card(p)
			p.upgrade_atk += bpc_n * value
			_log("组合：聚能炮击 %d 张 → 力量 +%d（→%d 攻）" % [
					bpc_n, bpc_n * value, p.effective_power()])
		"heal":
			p.health = mini(p.card.health, p.health + value)
		"shield":
			p.first_hit_shield = true
		"taunt":
			p.card = _renew_field_card(p)
			p.card.add_affix("嘲讽")
		"absorb_linked":
			# R583：嵌合暴君 8047 的下半零件，与 R96 共用 `_fuse_linked_allies`。
			var al_got := _fuse_linked_allies(p, 0)
			_log("组合：接通吸收 %d 张 → 力量 +%d、生命 +%d" % [
					int(al_got.get("absorbed", 0)), int(al_got.get("atk", 0)),
					int(al_got.get("hp", 0))])
		"paint_ally_random_mech":
			# R949：涂装机器人 8080 的下半零件 —— 与母卡共用唯一口 `_paint_bot_enter`：
			#   挂 pending 让玩家选一个**其他**己方单位（自己那格排除），选完 `paint_pick`
			#   → `_paint_morph` 原地变成随机机械之心单位。不另写一套选择 / 变身逻辑
			#   （另写必然跟母卡漂移：池子口径、是否跑入场效果、道具加成都会各走一边）。
			# ⚠️ 产物不在场上（例如死亡时触发）→ `_cell_of` 返回 (-1,-1)，`_paint_bot_enter`
			#   自己会判空落空，不挂 pending。
			_paint_bot_enter(p)
		"summon":
			_summon_token(int(fx.get("value", 0)), cell, p.owner, int(fx.get("count", 1)))
		"upgrade":
			p.card = _renew_field_card(p)
			p.card.traits = (p.card.traits as Array).duplicate()
			p.upgrade_atk += value
			p.upgrade_hp += value
			_add_upgrade_stack(p)
			p.card.health += value
			p.health += value
		"bonus_hp_per_upgrade":
			# R775：堡垒「每拥有一层改造 +N 生命」—— 只在「被改造」扳机下额外加生命，
			# 不加力量、不加层数（否则与 `upgrade` 动作重复计层）。
			p.card = _renew_field_card(p)
			p.upgrade_hp += value
			p.card.health += value
			p.health += value
		"range":
			# R565：攻击距离+N（榴弹击手「每次获得改造时，攻击距离+1」的零件）。
			# 与 trait「改造攻程」同一套记法：`upgrade_range` 记加成，卡面按差值显示基础值。
			p.card = _renew_field_card(p)
			p.card.attack_range += value
			p.upgrade_range += value
		"purge_curse":
			# R569：火元素式的「清除自己的全部诅咒，每清 1 张 → 随机敌人 N 伤」。
			# 与 `_fire_primal_enter` 共用唯一口 `_purge_self_curses`（两处各写一遍必然走形）。
			# ⚠️ 组合只能由玩家发动，这里固定清**自己**；敌方没有真实牌库。
			_purge_self_curses(value, "组合")
		"add_random_effect":
			# R569：随机一张**效果卡**加入手卡。
			#   · 默认「凭空给」：从本职业奖励池取（无尽加护 9061 同口径），牌库不减少。
			#   · `from = "deck"`：**从牌库取**（猫头鹰 9073「从卡组加入手卡」），牌库当场少一张。
			# 两条路都走引擎 rng → 回放可复现；`from_dict` 复制后再给，不污染卡库。
			if str(fx.get("from", "")) == "deck":
				var ae_got := 0
				for _j in maxi(1, value):
					var ae_idx: Array[int] = []
					for di in state.deck.size():
						var dc: CardData = state.deck[di]
						if dc != null and dc.is_effect():
							ae_idx.append(di)
					if ae_idx.is_empty():
						break
					var di2: int = ae_idx[rng.randi_range(0, ae_idx.size() - 1)]
					var ae_taken: CardData = state.deck[di2]
					state.deck.remove_at(di2)
					_grant_to_hand(CardData.from_dict(ae_taken.to_dict()), "组合")
					ae_got += 1
				if ae_got == 0:
					_log("组合：牌库里没有效果卡，取牌落空")
			else:
				var ae_pool: Array[CardData] = []
				var ae_repo := CardRepo.load_json()
				if ae_repo != null:
					for c: CardData in ae_repo.reward_pool_for(RunState.player_class):
						if c.is_effect():
							ae_pool.append(c)
				if ae_pool.is_empty():
					_log("组合：没有可以给予的效果卡")
				else:
					for _j in maxi(1, value):
						var ae_pick: CardData = ae_pool[rng.randi_range(0, ae_pool.size() - 1)]
						_grant_to_hand(CardData.from_dict(ae_pick.to_dict()), "组合")
		"hand_upgrade":
			# R569：手牌里的盟友各获得一次改造：生命 +N（改装者 8076 同口径，
			# 共用 `_upgrade_hand_allies`；改造走唯一口 → 素体 / 战斗骨骼照常响应）。
			_upgrade_hand_allies(value, "组合")
		"hand_discount":
			# R569：随机一张手牌本回合费用 -N（雪豹 8081 同口径，共用 `_discount_random_hand`）。
			_discount_random_hand(value, "组合")
		"buff_per_ally":
			# R570：狗 9040「自己场上每有一个其他盟友，获得 +N 力量」
			# （共用 `_buff_per_other_ally`；「其他」= 排除本卡自己）。
			_buff_per_other_ally(p, value, "组合")
		"buff_per_energy":
			# R570：地狱猫 8019 / 鲜血堡垒 8020「剩余费用每有 1 点 → +A 力 +H 血」
			# （共用 `_buff_by_surplus_energy`；组合没有 end_turn 那层上下文，自己读费用）。
			_buff_by_surplus_energy(p, int(fx.get("atk", 0)), int(fx.get("hp", 0)), "组合")
		"damage_per_energy":
			# R845：夜蚀 8062 从「回血」改成「群体伤害」后，组合素材同步换成这一条 ——
			# 「X = 剩余费用 → 对所有敌人造成 X 点伤害」（与母卡共用 `_night_erosion_strike`）。
			_night_erosion_strike(p, state.energy_of(p.owner), p.owner,
					int(fx.get("value", 1)))
		"draw_random_skill":
			# R570：赤狐 9034「从卡组随机抽一张技能牌，该卡本回合费用 -N」
			# （共用 `_fetch_skill_card`，牌库当场少一张、减费只挂那一张）。
			_fetch_skill_card("组合", value)
		"fetch_skill":
			# R775：幽灵 8008「从卡组随机技能卡入手」（无减费）。
			# ⚠️ R846：影子猫 8006 的下半句已改成 `draw_if_third`（抽 2 张），
			#    这里不再有 `if_third` 分支 —— 别再按旧口径判「本回合第 3 张」。
			if p.owner != SIDE_SELF:
				_assemble_opponent_draw(1)
				return
			_fetch_skill_from_deck(0)
		"hand_cost_raise":
			# R570：契约签订者 8024「本回合手卡中所有卡费用 +N」
			# （共用 `_raise_hand_cost`；赋同一个值不累加，回合结束随表清空）。
			_raise_hand_cost(value, "组合")
		"add_copy":
			# R570：野兔 9032「手牌增加一张此卡的短暂复制」
			# （共用 `_spawn_self_clone`：复制品带次元 + is_ephemeral，离场/回合结束消失）。
			# ⚠️ `p.card` 是组合产物本身 —— 复制出来的也是产物，保留同一套 assemble。
			for _j in maxi(1, value):
				_spawn_self_clone(p.card)
		"buff_allies_atk":
			# R570b：老虎 9038「自己场上其他盟友攻击 +N」（共用 `_buff_other_allies_atk`）。
			_buff_other_allies_atk(p, value, "组合")
		# ── R589：七条新动作。每条都复用母卡那一个实现口，别在这里重写一份。 ──
		"next_effect_discount":
			# 小精灵 9074（共用 `_sprite_trigger`）。
			_sprite_trigger(value, "组合")
		"next_ally_discount":
			# 斑鸠 9052（共用 `_dove_trigger`）。
			_dove_trigger(value, "组合")
		"add_effect_from_deck":
			# 「从卡组将 N 张效果卡加入手卡，每张减 discount 费」（共用 `_demon_fetch`）。
			# R690：水元素 9068 已改用 `add_card`（抓漩涡），本条暂无卡使用。
			for _j in maxi(1, value):
				_demon_fetch(p, int(fx.get("discount", 0)), "组合")
		"hand_skill_discount":
			# 影魔 8007 前半（共用 `_discount_hand_skills`）：只减费、不算生命。
			_discount_hand_skills(p, value, 0, "组合")
		"hp_per_zero_skill":
			# 影魔 8007 后半：只算生命、不再减一次费（n = 0）。
			_discount_hand_skills(p, 0, value, "组合")
		"fetch_cheapest_ally":
			# 巨鼠 9046（共用 `_rat_trigger`）。
			_rat_trigger("组合")
		"recall_ally_from_discard":
			# 乌鸦 9039（共用 `crow_trigger`）：设 `crow_pending`，由战斗页弹选择面板。
			crow_trigger()
		"energy":
			if p.owner == SIDE_SELF:
				state.energy += value
			else:
				state.opp_energy += value
		"knockback":
			var kb_cell := _assemble_nearest_enemy_cell(p, cell)
			if kb_cell != Vector2i(-1, -1):
				_knockback(p.owner, kb_cell, value)
		"freeze":
			var fr_cell := _assemble_nearest_enemy_cell(p, cell)
			if fr_cell != Vector2i(-1, -1):
				_apply_frozen(state.board[fr_cell], "组合")
		"stun":
			var st_cell := _assemble_nearest_enemy_cell(p, cell)
			if st_cell != Vector2i(-1, -1):
				_apply_stun(state.board[st_cell], "组合")
		"damage":
			var targets: Array[Vector2i] = _assemble_enemy_cells(p)
			if targets.is_empty():
				_log("组合：没有敌方目标")
				return
			match str(fx.get("target", "nearest")):
				"nearest":
					targets = [_pick_nearest(cell, targets)]
				"random":
					targets = [targets[rng.randi_range(0, targets.size() - 1)]]
			for target in targets:
				if state.board.has(target):
					_hit_unit(state.board[target], value, "组合")
		"self_destruct":
			# R775：幽灵「自己回合开始时，这张卡破坏」—— 走 _destroy 触发完整死亡流程
			# （含 _deathrattle → death 扳机 → 下半效果）。
			if state.board.has(cell):
				_destroy(cell)

func _assemble_defer(p: Placement, fx_list: Array, when: String) -> void:
	## R716：把下半这段「还没到时机」的效果记在本方账上，等 `when` 那一刻再结算。
	## 记 `iid` 而不是 `Placement` 引用：结算时按实例 id 回场上找人，
	## 中途被打死 / 离场就落空（与母卡 8021「黑暗领主还站着才 +5」同一口径）。
	_assemble_deferred.append({
		"side": p.owner,
		"iid": int(p.get_instance_id()),
		"name": str(p.card.card_name),
		"when": when,
		"effects": fx_list.duplicate(true),
	})
	_log("组合：「%s」——%s结算（此刻只记账）" % [
			p.card.card_name, str(AssembleRules.LABELS.get(when, when))])

func _assemble_deferred_turn_end(side: String) -> void:
	## R716：回合结束时的延后结算口。在 `_end_turn_surplus` 里、重读剩余费用**之前**调用，
	## 与黑暗领主 8021 的「优先结算」同一档 —— 这 5 点要能被地狱猫 / 鲜血堡垒 / 活力转移读到。
	if _assemble_deferred.is_empty():
		return
	var keep: Array = []
	for item in _assemble_deferred:
		if str(item.get("when", "")) != "turn_end" or str(item.get("side", "")) != side:
			keep.append(item)
			continue
		var dp: Placement = _placement_of_iid(int(item.get("iid", 0)))
		if dp == null:
			_log("组合：「%s」的回合结束结算落空（已离场）" % str(item.get("name", "")))
			continue
		var dcell := _cell_of(dp)
		for fx in item.get("effects", []):
			_assemble_apply_fx(dp, dcell, fx)
	_assemble_deferred = keep

func _placement_of_iid(iid: int) -> Placement:
	## 按实例 id 回场上找人（`_assemble_deferred_turn_end` 用）。
	## ⚠️ `get_instance_id()` 不是正整数：Godot 4 在 ObjectID 高位打标记，转成 int64 会变成
	##    **负数**（实测 -9223371981389298014）。所以这里只能排除 0，写 `<= 0` 会把所有
	##    合法 id 全挡掉 —— 表现是「记了账、回合结束永远不兑现」（R716 踩过一次）。
	if iid == 0:
		return null
	for q: Placement in state.board.values():
		if int(q.get_instance_id()) == iid:
			return q
	return null

func _assemble_enemy_cells(p: Placement) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for target: Vector2i in state.board:
		if state.board[target].owner != p.owner:
			cells.append(target)
	return cells

func _assemble_nearest_enemy_cell(p: Placement, cell: Vector2i) -> Vector2i:
	var cells := _assemble_enemy_cells(p)
	if cells.is_empty():
		_log("组合：没有敌方目标")
		return Vector2i(-1, -1)
	return _pick_nearest(cell, cells)

# ── R559 组合（传授 8084）：从全角色卡池拖 3 张卡组合一张盟友卡 ──

func _assemble_busy() -> bool:
	return assemble_combo_pending

func _combo_candidate_cards(class_scope := "") -> Array:
	## 可组合候选：同时带 upper_effect + lower_effect 的盟友/工事卡。
	## 排除名单：构装体 8026（强制底座）/ 素体 8025（万用素材）/ 忒修斯奇械 9222（R979）。
	## R572：`class_scope` = "" → 全角色卡池（传授卡沿用的既有行为）；
	## 否则只取该角色的卡（用户口径「没有声明全卡池则默认本角色卡池」，见 `_combo_scope_of`）。
	var out: Array = []
	var repo := CardRepo.load_json()
	for c: CardData in repo.all_cards():
		if class_scope != "" and c.card_class != class_scope:
			continue
		# R583：构装体 8026 **不是正常候补**，只有技术结合 9193 的
		# force_attr_id 能把它以「强制底座」身份带进 6 个待选。
		# 即使将来有人给它补了零件，这里也照样挡住。
		if c.id == TECH_FUSION_BASE_ID:
			continue
		# R948（用户口径「堡垒移除出组合池」）：堡垒 8034 的 upper/lower 已从 cards.json 删掉，
		# 靠「没有零件」自然出池，不写死 id（与 R775「不必写死」同一条原则）。
		# R589（用户口径「记录一下素体永不加入」）：素体 8025 是**万用素材** ——
		# 任何改造都额外吃一口血、还带「留手」不弃，放进候选池就等于让人用一张
		# 1 费白板当属性槽白嫖身材。这是硬约束，不是「它现在没零件所以进不来」的巧合。
		# （R948：堡垒 8034 已移出池 —— 与 upgraded 家族其余四张相比没有独立价值。）
		if c.id == PROTO_ID:
			continue
		# R979（店长口径「忒修斯奇械需要移除」）：9222 出池。
		# ⚠️ 与 R948 堡垒的「删数据自然出池」**不适用**：忒修斯的 upper/lower 既是它
		#    自身 lethal 玩法（超负荷 + 次元 + 每次降到 0 加炮击）的产物模板，也是
		#    老存档里既有产物卡的复原依据（`CardData.from_dict` 靠 assemble 段重建）。
		#    删了会连本体和存档一起伤到 —— 这里照 R589 素体 8025 的写法**写死 id 挡**，
		#    只不给它当零件的机会，卡本身照常上场、照常触发 lethal。
		if c.id == THESEUS_ID:
			continue
		if (c.kind == "盟友" or c.kind == "工事") and c.group == "player" \
				and not c.upper_effect.is_empty() and not c.lower_effect.is_empty():
			out.append(c)
	return out

func _pick_random_cards(pool: Array, n: int) -> Array:
	## 从 pool 无放回随机抽 min(n, pool.size()) 张（不改变原池）。
	var src := pool.duplicate()
	var out: Array = []
	while out.size() < n and not src.is_empty():
		out.append(src.pop_at(rng.randi_range(0, src.size() - 1)))
	return out

func _combo_scope_of(card: CardData) -> String:
	## R572：组合候选池范围 —— 卡上声明 `combo_scope = "all"` → 全角色卡池；
	## 否则**本角色**（用户口径「没有声明全卡池则默认本角色卡池」）。
	return "" if card != null and str(card.combo_scope) == "all" else \
			(str(card.card_class) if card != null else "")


func _open_combo(label: String, class_scope := "", dark_fusion := false, power_bonus := 0, force_attr_id := 0) -> bool:
	## R572：「组合一张卡」的**唯一入口**。三条来源共用这一段：
	##   · 传授卡 8084/8085/8086 打出（`_teach_spell`，`class_scope = ""` 全角色，既有行为）
	##   · 宝石兽 9246 死亡时（`_deathrattle`）／拼装工厂 9247 回合开始时（`_combo_tick`）
	##     —— 传自己的角色 = 本角色卡池
	## ⚠️ pending 期间又来一次机会 → **排队**，不许直接覆盖（覆盖 = 前一次组合机会白丢）。
	if over:
		return false
	if assemble_combo_pending:
		_combo_queue.append({"label": label, "scope": class_scope, "fusion": dark_fusion,
				"power": power_bonus, "force": force_attr_id})
		_log("组合：%s 的机会已排队（当前这次完成后继续）" % label)
		return true
	var pool := _combo_candidate_cards(class_scope)
	var forced: CardData = null
	if force_attr_id > 0:
		for fi in range(pool.size() - 1, -1, -1):
			if (pool[fi] as CardData).id == force_attr_id:
				forced = pool.pop_at(fi) as CardData
				break
		if forced == null:
			var fr := CardRepo.load_json()
			forced = fr.get_card(force_attr_id)
		if forced == null:
			_log("组合：%s 找不到强制底座 %d" % [label, force_attr_id])
			return false
	var need: int = 5 if forced != null else 3
	if pool.size() < need:
		_dark_fusion_active = false
		_dark_fusion_power_bonus = 0
		_log("组合：%s 可用的盟友/工事卡不足（%d 张）" % [label, pool.size()])
		return false
	_combo_cards = _pick_random_cards(pool, 6 if forced == null else 5)
	if forced != null:
		_combo_cards.insert(0, forced)
	combo_force_attr = forced != null
	_combo_attr = 0 if forced != null else -1
	_combo_upper = -1
	_combo_lower = -1
	_dark_fusion_active = dark_fusion
	_dark_fusion_power_bonus = power_bonus
	assemble_combo_pending = true
	_log("组合：%s，从 %d 张%s卡中拖 3 张" % [label, _combo_cards.size(),
			"全角色" if class_scope == "" else class_scope])
	action.emit("assemble_combo", {})
	return true


func _combo_tick(side: String, trigger: String) -> void:
	## R572：卡自带的「组合一张卡」钩子（遍历**场上**单位）。
	## 死亡时那一路在 `_deathrattle` 里单独挂 —— 死亡的单位已经不在 board 上，遍历不到。
	## ⚠️ 不走 `assemble` 字段：那是「组合产物的效果」，会进 `ASSEMBLE_EFFECT_TYPES` 白名单，
	## 玩家就能组合出「再组合一张卡」的动作（无限套娃）。卡自带能力与 R570 静态句同一口径。
	if side != SIDE_SELF or over:
		return
	for p: Placement in state.board.values().duplicate():
		if p.owner != side or p.card == null:
			continue
		if _cell_of(p) == Vector2i(-1, -1):
			continue
		if str(p.card.combo_trigger) != trigger:
			continue
		_open_combo("%s（%s）" % [p.card.card_name, "回合开始时" if trigger == "turn_start" else trigger],
				_combo_scope_of(p.card))


func _teach_spell(side: String) -> String:
	## R572：传授卡的「组合一张卡」也收敛到 `_open_combo` —— 与宝石兽 / 拼装工厂共用同一段，
	## 免得「打开组合页」出现第二份实现（排队 / pending / 候选池口径一漂移就是两套行为）。
	## 传授卡不声明 `combo_scope` → 沿用既有行为：全角色卡池。
	if side != SIDE_SELF:
		return "（传授：敌方 AI 不使用这张卡）"
	if not _open_combo("传授", ""):
		return "（传授：组合机会未开启）"
	return "进入组合"

func assemble_combo_cards() -> Array:
	return _combo_cards


func assemble_combo_locked_attr() -> int:
	## R582：第①槽被强制底座占用时返回它的下标，否则 -1（UI 据此锁槽）。
	return 0 if combo_force_attr and _combo_cards.size() > 0 else -1

func assemble_combo_set_slot(slot: String, index: int) -> void:
	## UI 把第 index 张待选卡拖进某个槽位（slot = attr / upper / lower）。
	## R564：index == -1 = 清空该槽（把已放入的卡拖回左栏撤回）。原来负数一律被拒，
	## 卡一旦放进槽就再也拿不出来，玩家只能把整次组合取消掉。
	if combo_force_attr and (slot == "attr" or index == 0):
		return
	if index < -1 or index >= _combo_cards.size():
		return
	## R571：槽位要**接得住**这张卡。组合页已经没有「取消组合」了，塞一张当不了上半/下半
	## 的卡进来，三槽填满也 build 不出产物 —— 玩家没有出口，只能退出整局。
	## 判据与 `AssembleRules.valid_pool` 同一个口（valid_upper / valid_lower），不另写一份。
	if index >= 0:
		var c: CardData = _combo_cards[index]
		if slot == "upper" and not AssembleRules.valid_upper(c.upper_effect):
			return
		if slot == "lower" and not AssembleRules.valid_lower(c.lower_effect):
			return
	match slot:
		"attr": _combo_attr = index
		"upper": _combo_upper = index
		"lower": _combo_lower = index

func assemble_combo_preview() -> CardData:
	if not assemble_combo_pending:
		return null
	if _combo_attr < 0 or _combo_upper < 0 or _combo_lower < 0:
		return null
	return _assemble_combo_build()

func _assemble_combo_build() -> CardData:
	var attr: CardData = _combo_cards[_combo_attr]
	var upper: CardData = _combo_cards[_combo_upper]
	var lower: CardData = _combo_cards[_combo_lower]
	var result := AssembleRules.build(attr, upper.upper_effect, lower.lower_effect, false)
	if result == null:
		return null
	# R565：产物带**专属印记**（卡面费用正下方），不再挂「组合」字段 ——
	# 用户口径「要有组合的专属附魔标记，不需要组合这个 buff」。
	result.combine_mark = true
	return result

func assemble_combo_commit() -> bool:
	## 确认组合：组合卡加入手牌，清掉 pending。手牌满则落空。
	if not assemble_combo_pending:
		return false
	var was_dark_fusion := _dark_fusion_active
	var was_fusion_bonus := _dark_fusion_power_bonus
	var result := assemble_combo_preview()
	if result == null:
		return false
	if state.hand_full():
		_log("传授：手牌已满，组合卡落空")
		assemble_combo_cancel()
		return false
	result.own_copy = true
	state.hand.append(result)
	if was_dark_fusion:
		result.add_affix("保存")
		# R662（店长口径）：黑暗嵌合 9191 **算技能伤害** —— 但它要等组合确认才结算，
		# 此刻 `_run_spell_effect()` 早已返回、作用域已关，所以自己开一次口，才吃得到
		# 快速符文的 +5% 与「对不能行动敌人加倍」（后者在 `_hit_unit` 里按目标判）。
		# 传 card=null：附魔 +10 已并进 base，且产物是盟友卡，不能再按卡面 power 并一次。
		_spell_scope_depth += 1
		var df_dmg:= _spell_dmg(SIDE_SELF, maxi(0, result.power) + was_fusion_bonus, null)
		# ⚠️ 全场伤害必须在**作用域内**落地：`_hit_unit` 的「对不能行动敌人加倍」
		# 要读 `_in_spell_scope()`，放在 `-= 1` 之后补就永远补不上（R662 自测抓到过）。
		_dark_fusion_aoe(df_dmg)
		_spell_scope_depth -= 1
	var label := result.card_name
	assemble_combo_cancel()
	_log("传授：组合出「%s」加入手牌" % label)
	action.emit("assemble_combo_done", {"card": result})
	return true

func assemble_combo_cancel() -> void:
	assemble_combo_pending = false
	combo_force_attr = false
	_dark_fusion_active = false
	_dark_fusion_power_bonus = 0
	_combo_cards.clear()
	_combo_attr = -1
	_combo_upper = -1
	_combo_lower = -1
	# R572：排队中的组合机会 → 立刻开下一次。UI 的关页走 `close.call_deferred()`，
	# 下一帧 `_sync_pick` 看到 pending 又为 true 且页已关，会用新候选重开页面。
	if over:
		_combo_queue.clear()
		return
	if _combo_queue.is_empty():
		return
	var next: Dictionary = _combo_queue.pop_front()
	_open_combo(str(next.get("label", "组合")), str(next.get("scope", "")),
			bool(next.get("fusion", false)), int(next.get("power", 0)),
			int(next.get("force", 0)))

func _assemble_opponent_draw(count: int) -> void:
	# Enemy uses an abstract hand counter; mirror its actual count gain.
	var before: int = state.opp_hand_count
	state.opp_draw(count)
	if state.opp_hand_count > before:
		_assemble_tick(SIDE_OPPONENT, "after_draw")

func _assemble_draw_one() -> CardData:
	# Legacy conditional draws bypass _draw_many; preserve their returned card/burn report.
	var card: CardData = state.draw()
	var burned: CardData = state.last_burn_card
	if card != null or burned != null:
		_assemble_tick(SIDE_SELF, "after_draw")
	state.last_burn_card = burned
	return card
