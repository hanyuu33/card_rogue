class_name PlayerClass
extends RefCounted
## 角色系统 —— 开局选定一个角色，角色决定两件事：
##   * 初始卡组追加的专属卡（森林精魄 → 熊 8004 ×1）；
##   * 进入战斗时自动获得的角色赠品道具（森林精魄 → 荒野形态 6022）。
##
## 卡牌自身的归属角色写在 cards.json 的 class 字段（CardData.card_class），
## 现有角色：森林精魄 / 暗影刺客 / 机械之心（R82 新增）。加新角色时：
##   1. 在 ids() 里加新角色 id；
##   2. 在 relic_of / bonus_deck_of 里登记它的赠品道具与专属初始卡；
##   3. 若新角色要换掉初始卡组里那两张「基础盟友」，在 starter_substitute() 里登记
##      （返回 -1 = 这张卡组**不含**基础盟友，见机械之心）；
##   4. 新角色的卡在 cards.json 里写对应的 class 字段（按它过滤奖励池 / 图鉴）。

const DRUID := "森林精魄"
const ROGUE := "暗影刺客"
const MECH := "机械之心"          # R82：0 费素体滚雪球 + 「升级」改造场面
## R761：**隐藏职业**。默认玩家感知不到 —— 不在选人界面、不进图鉴、不进任何随机池；
## 只有打开「特殊版本」开关（命令行 `-- --bard` / `PlayerClass.set_bard_enabled(true)` /
## AI 对局桥的 `/mode {"bard":true}`）才会多出一枚可选头像。
## 卡牌归属写在 cards.json 的 `class` 字段（"吟游诗人"），见 `is_hidden_class()`。
const BARD := "吟游诗人"
## 奖励池按角色过滤（R47）：cards.json 的 `class` 字段 = 该卡的**归属角色**，
## 只有本角色能摇到本角色卡（见 CardRepo.reward_pool_for）。
## `class` 留空 = 通用卡（两边都能摇到；当前库内暂无通用卡）。
# 开局卡组的**公共部分**（每个角色都一样）：木栅栏 8001 ×5 + 攻击 8002 ×5
const BASE_COMMON: Array[int] = [8001, 8001, 8001, 8001, 8001,
		8002, 8002, 8002, 8002, 8002]

## R328：**公用初始卡**（去重后的 BASE_COMMON）—— 木栅栏 8001 / 攻击 8002。
##
## 归属口径：这两张在 cards.json 里 `class` **留空**（= 公用，不归任何角色），
## 但三个职业的初始卡组都各带 5 张（见 BASE_COMMON）。
##
## ⚠️ 它们和「事件 / 诅咒」那类 class 留空的卡**不一样**：
##   公用初始卡在战斗中吃**当前职业**的颜色与卡图（`CardFace.paper_tint` /
##   `CardFace.art_for` 都走 `skin_class()`），事件 / 诅咒仍走中性灰。
const BASE_COMMON_IDS: Array[int] = [8001, 8002]


static func is_base_common(id: int) -> bool:
	## 是不是「公用初始卡」（三职业通用、战斗表现跟随当前职业）。
	return BASE_COMMON_IDS.has(id)


static func skin_class(id: int, own_class: String) -> String:
	## 卡面**表现**该用哪个职业的皮（颜色 + 卡图）—— **唯一口**。
	##   公用初始卡（8001/8002）→ `RunState.player_class`（当前在玩谁就穿谁的皮）；
	##   其它卡 → 原样返回自己的 `card_class`（class 空的仍走中性灰）。
	## 为什么不用 `card_class` 判断：公用初始卡的 class 是空的，
	## 直接读字段会让三职业的卡面都变成灰纸 —— 这正是 R328 要修的问题。
	if is_base_common(id):
		return RunState.player_class
	return own_class

## ── 隐藏职业开关（R761）──
## `-1` = 跟随命令行（默认）；`0` / `1` = 被 `set_bard_enabled()` 强制。
## ⚠️ 判据**只在这一个函数里**：界面 / 卡池 / 图鉴全都读 `bard_enabled()`，
##    别在别处再写一遍 `--bard in args`。
static var _bard_forced := -1
const BARD_ARG := "--bard"


static func bard_enabled() -> bool:
	## 吟游诗人这个隐藏职业此刻是否**可见可玩**（特殊版本）。
	## 默认关：命令行没带 `-- --bard` 时玩家完全感知不到它。
	if _bard_forced >= 0:
		return _bard_forced == 1
	return BARD_ARG in OS.get_cmdline_user_args()


static func set_bard_enabled(v: bool) -> void:
	## 开关的**唯一写入口**（AI 对局桥 `/mode`、测试注入）。
	## 生产代码里只有命令行那一条路径，不会自己打开。
	_bard_forced = 1 if v else 0


static func is_hidden_class(cid: String) -> bool:
	## 是不是「隐藏职业」—— 图鉴 / 禁卡表 / 随机奖励池一律要把它筛掉。
	## 唯一判据口：`CardRepo` / `gallery_scene` 都读这里，不许各处比字符串。
	return cid == BARD


## 玩家初始最大生命的**基础值**（R182 起按职业加加成）。
## R1091（用户口径「玩家基础HP增加20，以难度0考虑」）：50 → 70。
## 角色选择界面读 base_hp_of 展示，RunState.start_run 用它初始化玩家生命。
const BASE_HP := 70

## **可见**角色（顺序 = 角色选择界面的展示顺序）。
## R761：隐藏职业**永远不在这里** —— 这一份是「玩家看得见的三个」，
## 图鉴职业下拉 / 禁卡表页签 / 随机摇人 / 解锁体系全都读它，于是吟游诗人
## 天然进不去任何玩家可见的列表。要连隐藏职业一起处理请用 `all_ids()`。
static func ids() -> Array[String]:
	return [DRUID, ROGUE, MECH]


static func hidden_ids() -> Array[String]:
	## 隐藏职业（R761 起只有吟游诗人）。
	return [BARD]


static func all_ids() -> Array[String]:
	## **全集**（可见 + 隐藏）。只给素材审计 / 存档校验 / 回归用 —— **别拿来画界面**。
	var out := ids()
	out.append_array(hidden_ids())
	return out


static func playable_ids() -> Array[String]:
	## 此刻**真能开局选到**的职业：可见三个 + （开关打开时）吟游诗人。
	## 选人界面与 AI 对局桥的 `new_run` 读这一份；随机摇人仍走 `ids()`。
	var out := ids()
	if bard_enabled():
		out.append(BARD)
	return out


static func default_id() -> String:
	return DRUID


static func legacy_id(cid: String) -> String:
	## 旧版角色名的兼容映射（2026-10-03 改名：德鲁伊 → 森林精魄 / 游荡者 → 暗影刺客）。
	## 只给**读旧数据**用（老存档 / 老记录里存的是老名字）；现行 id 原样返回。
	match cid:
		"德鲁伊":
			return DRUID
		"游荡者":
			return ROGUE
	return cid


static func name_of(cid: String) -> String:
	return GameI18n.class_name_of(cid)


static func display_name_of(cid: String) -> String:
	## 界面上显示职业名的**唯一口**：先把旧名归一到现行 id（德鲁伊 → 森林精魄），
	## 再按当前语言取译名。
	## 为什么不能只调其中一个：只做 `legacy_id()` 会把中文原名「森林精魄」直接画到
	## 英文 / 日文 / 西班牙语界面上（记录页原来的毛病，R795c 修）；只做 `name_of()`
	## 又认不出旧记录里存的「德鲁伊」（2026-10-03 改名前的老数据）。
	return name_of(legacy_id(cid))


static func subtitle_of(cid: String) -> String:
	return GameI18n.class_field(cid, "subtitle", _subtitle_zh(cid))


static func _subtitle_zh(cid: String) -> String:
	match cid:
		DRUID:
			return "自然之力 · 与熊、树人同行"
		ROGUE:
			return "疾影出手 · 幽影与快刀同行"
		MECH:
			return "拆解重组 · 用「升级」把单位越堆越强"
		BARD:
			return "弦上生风 · 借他人之力奏自己的歌"
	return ""


## 角色选择界面上的**概括性介绍**（R55，2026-10-03 由详细数值改为一段话概括）：
## 只讲这个角色的打法取向与优劣势，**不列具体卡牌 / 数值** —— 初始卡组与赠品道具的实际
## 效果由界面底部的「初始道具」块单独展示（读 relics.json 的 desc，class_pick_scene 负责）。
static func desc_of(cid: String) -> String:
	return GameI18n.class_field(cid, "desc", _desc_zh(cid))


static func _desc_zh(cid: String) -> String:
	match cid:
		DRUID:
			return "稳扎稳打。用工事与厚血盟友换取优势，靠成长与恢复把战斗拖进自己的节奏。\n不擅长速攻，但很难被一次打垮。"
		ROGUE:
			return "抢先压制。用低费技能与持续削弱压低对手的血线，靠爆发在对方站稳之前结束战斗。\n节奏快、容错低，讲究先手与卡序。"
		MECH:
			## ⚠️ R94 修订：原文写着「素体在手里越攒越多」，但实现是**每场战斗固定 2 张**
			## （`GameEngine.MECH_CORE_PROTO`，由 `apply_battle_start_relics` 发放），
			## 且跨战斗不累积（每场都 `FieldState.new()`，手牌清零）——文案与实现不符。
			## 「留手」只能让素体在**一场战斗内**跨回合保留，天花版永远是 2 张。改这里之前先看这两处。
			return "积少成多。每场战斗开场就能握着 2 张素体，它们回合结束不会被弃掉，"\
					+ "可以留到合适的时机再逐个「升级」，养成难以击破的硬块。\n起手偏慢，一旦成型就很难被单个点破。"
		BARD:
			## R761：隐藏职业。打法取向 = 借牌 —— 自己的卡很少，靠「招募」把别职业盟友
			## 拉进手牌，再由初始道具「诗」把这些外来的盟友喂成主力。
			return ("借力打力。自己的卡只有两张杜鹃，主力全靠「招募」从别的职业借来，"
					+ "再用「诗」给这些外来盟友加力量、顺便回费。\n自己的底子薄，"
					+ "手牌一旦断档就会很难受。")
	return ""


static func relic_of(cid: String) -> int:
	## 角色赠品道具 id（-1 = 没有）。这一件**不入任何随机池**，只随角色发放。
	match cid:
		DRUID:
			return 6022
		ROGUE:
			return 6023
		MECH:
			return 6025
		BARD:
			return 6069   # R761「诗」：每回合第一次用别职业盟友回 1 费 + 别职业盟友力量 +2
	return -1


static func bonus_deck_of(cid: String) -> Array[int]:
	## 追加到初始卡组的角色专属卡（同一 id 出现几次就给几张）。
	match cid:
		DRUID:
			return [8004]   # 熊 ×1
		ROGUE:
			return [9086]   # 终结 ×1
		MECH:
			return [8026, 8026, 8027]   # 构装体 ×2 + 升级 ×1
		BARD:
			## R761：杜鹃 ×2（3 费 3/1/1/8 盟友，同时充当「基础盟友」那两张）+ 招募 ×1。
			## 合计 5 木栅栏 + 5 攻击 + 2 杜鹃 + 1 招募 = 13 张，与其它职业同宽。
			return [9263, 9263, 9264]
	return []


static func starter_substitute(cid: String) -> int:
	## 各角色的「基础盟友」替换卡 —— 初始卡组里有 2 张：森林精魄给树人 8003，暗影刺客给幽影 8005。
	## 两者费用 / 力量 / 生命 / 攻程 / 移速完全相同，只有名字与 traits 不同（见 cards.json）。
	## 机械之心**不用基础盟友**（它的两张厚单位是构装体，见 has_base_ally），返回 -1。
	match cid:
		ROGUE:
			return 8005
		MECH:
			return -1
		BARD:
			## R761：吟游诗人不用别职业的基础盟友 —— 那两张位置由它自己的杜鹃占掉
			## （杜鹃同样 3 费 3/1/1/8，见 `bonus_deck_of`）。
			return -1
	return 8003


static func has_base_ally(cid: String) -> bool:
	## 该角色的初始卡组里是否含那两张「基础盟友」。
	## 机械之心 = false：它的 13 张是 5 攻击 + 5 木栅栏 + 2 构装体 + 1 升级，
	## 位置由两张构装体（3 费 3/8）占掉 —— 塞两个 3 费基础盟友会让开局费用曲线爆掉。
	return starter_substitute(cid) > 0


static func start_deck_ids(cid: String) -> Array[int]:
	## 开局卡组的**全部** id（含重复）：公共部分 + 2 张角色基础盟友 + 角色专属卡。
	## CardRepo.starter_deck() 与 RunState.start_run() 都走这里 —— 单一入口，两边不会跑偏。
	var out: Array[int] = []
	out.append_array(BASE_COMMON)
	if has_base_ally(cid):
		var ally := starter_substitute(cid)
		for i in 2:
			out.append(ally)
	out.append_array(bonus_deck_of(cid))
	return out


## 各职业的**初始最大生命加成**（R182）：基础值 BASE_HP + 此加成。
## 森林精魄 +20（90）、暗影刺客 +10（80）、机械之心 +16（86）—— R1091 基础 70。
static func hp_bonus_of(cid: String) -> int:
	match cid:
		DRUID:
			return 20
		ROGUE:
			return 10
		MECH:
			return 16
		BARD:
			## R761 起为 14；**R957f 上调到 19**（R1091 基础 70 → 89 血）。
			## 隐藏职业的身板只有起手那两张杜鹃，64 血在一层普通战斗里两回合就被打穿，
			## 往往还没等到「招募」把主力借出来就倒了 —— 这 5 点是给它撑到第一次借牌的时间。
			return 19
	return 0


static func base_hp_of(cid: String) -> int:
	## 该职业的**初始最大生命**（基础值 + 职业加成）。
	return BASE_HP + hp_bonus_of(cid)
