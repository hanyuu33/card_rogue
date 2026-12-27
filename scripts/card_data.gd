class_name CardData
extends RefCounted
## 一张卡的数据（对应 Python 版 cardtool.models.Card）。
##
## ⚠️ **const 字典里不能放 Color(...) 构造调用**（GDScript 的 const 必须是编译期常量，
## `Color()` 是运行时构造 → 整份 `card_data.gd` 解析失败、**所有**脚本都跟着挂，
## 而且报错只说 "Could not parse global class CardData"，完全看不出是哪一行）。
## 所以 `AFFIX_DEFS` 里只存**十六进制色串**，由 `affix_colors()` 运行时构造 Color。

const RARITY_NAMES: Array[String] = ["普通", "稀有", "史诗", "初始", "怪物", "事件", "诅咒"]
## 卡面边框色：普通=黑 稀有=蓝 史诗=紫 初始=绿 怪物=暗红 事件=亮紫 诅咒=暗紫灰（R223）
## R872（店长口径「稀有度的绿色和蓝色都可以亮一点」）：稀有蓝 1f5fbf → 2f80dd、
## 初始绿 1d7a4f → 22a267。两个都是**提亮同一色相**，不换色位 —— 蓝仍是蓝、绿仍是绿。
const RARITY_COLORS: Array[Color] = [Color("2c2c2a"), Color("2f80dd"),
		Color("8a30b8"), Color("22a267"), Color("7a1f1f"), Color("a44ad0"),
		Color("4e4560")]

## R947：**独行 9189 的正文基础值**，只给「正文数字跟着卡内累积长」用（`body_growth_note()`
## / `body_amount_note()`）。数值必须与引擎那份一致 —— `GameEngine.LONE_WALK_DMG` = 7、
## `LONE_WALK_DEBUFF` = 1；`test_engine.gd` 有一条守卫断言两边相等，改一边漏一边会被拦下。
## ⚠️ 这里**不能** `preload("game_engine.gd")`：卡数据层被引擎反向依赖，preload 会成环。
const LONE_WALK_ID := 9189
const LONE_WALK_BODY_DMG := 7
const LONE_WALK_BODY_DEBUFF := 1

## ── 【字段系统】（R91）`affixes` = 这张卡当前带有的**字段名**列表 ──
##
## **为什么要有字段**：以前每个机制都是「一个 trait + 一句手写文案」，于是
##   * 引擎改属性时**要同步改好几处文案**（卡面 / 悬停 / 提示），漏一处就前后矛盾；
##   * 别的卡**赋予**这个效果时（过载给 actions、能量屏障给护盾…）没有任何地方能显示它。
## 字段把「效果」抽象成**一个名字**，三个消费点自动同步：
##   ① **卡面**：`affix_line()` 在效果下方追加「疾行 · 嘲讽 · 幻影」；
##   ② **战场**：`_draw_affix_badges()` 在单位上方**轮流显示**（复用状态徽标底座）；
##   ③ **悬停**：列出该单位 / 该卡当前的全部字段。
##
## 现有 8 个字段（引擎判据都读这里，**不再按卡名 / trait 硬编码**）：
##   * **疾行** = 一回合行动两次（判据 `actions >= 2`；场上读 `acts_left > 1`）
##   * **嘲讽** = 敌方只能攻击这张卡
##   * **死亡** = 被破坏时生效（**只做标记**，具体内容看卡面 effect_text）
##   * **幻影** = 打出后手牌里多一张自身的短暂复制（回合结束消失）
##     ⚠️ R613（店长口径 2026-11-12）：**卡库原卡不再自带这个字段** —— 野兔 9032 已摘掉。
##     原卡只是「会造复制」，它自己不会消失；卡面右上圆槽的标记只属于它**造出来的复制品**
##     （复制品带「次元」）。字段本身继续保留：别的卡被 `add_affix("幻影")` 赋予时照旧获得
##     造复制的能力（R91 不变量），所以引擎一行都不用改。
##   * **护盾** = 第一次受到的伤害为 0（一次性；由「能量屏障」8033 赋予）
##   * **次元** = 使用后 / 离开战场后消失，**不进弃牌区**（R93）
##     技能卡用后的去向**唯一口径** = `GameEngine._spell_card_gone()`（R211）：带本字段的
##     技能卡打完即 `void_count += 1` 进消耗区，不写弃牌区；加新次元技能卡只改数据、不用改引擎。
##     ⚠️ 与「幻影」是**两种不同的消失**，别混：
##       · 次元 = **打出使用后**消失，或**在场上离场**时消失；
##       · 幻影 = 复制品**躺在手牌里**到回合结束消失 —— 那种**不给**次元。
##       所以衍生物（野兔 9032 / 幻影的复制卡）是**上场那一刻**才挂上次元
##       （唯一写入口 `FieldState.place`，与「沉睡 / 护盾」同一套路）。
##   * **超负荷** = 生命降到 0 以下不会立即死亡、以负血继续存活（R98）
##   * **交换** = 可放置在已有友方单位的格子上，把原单位顶回手（R101）
##
## ⚠️ **`on_board`（R118）**：字段定义里多一个键，回答「这张卡**已经站在场上**
##   之后，这个字段还有意义吗」—— 默认 true，只有**打出手 / 放置那一刻的规则**
##   才写 false：
##     · 交换 = 管的是「能不能放在已有友方单位上」，卡一落到格子上就再无作用；
##     · 幻影 = 管的是「打出时往手牌塞一张复制」，同样只在出手那一刻说话。
##   于是**战场卡面**（`CardFace.draw(..., on_board=true)` → `field_affix_line()`）
##   与**战场徽标 / 悬停**（`active_affixes()`）都会把它们滤掉 —— 用户口径
##   「像交换这种、在场后已经不再有用的字段，就不需要标明了」。
##   ⚠️ **手牌 / 图鉴 / 牌库 / 卡组编辑不过滤**：那几处正是这两种字段唯一有意义的
##   地方（玩家要靠它知道「这张牌能顶掉我场上的单位」）。
const AFFIX_DEFS: Dictionary = {
	"疾行": {"label": "疾行", "desc": "一回合可以行动两次。", "glyph": "run", "bg": "0e2e1a", "fg": "3fbf6f"},
	"嘲讽": {"label": "嘲讽", "desc": "可以攻击到这张卡的单位只能攻击这张卡。", "glyph": "taunt", "bg": "331c05", "fg": "ffa41f"},
	"死亡": {"label": "死亡", "desc": "这张卡被破坏时生效（具体效果见卡面）。", "glyph": "death", "bg": "330f14", "fg": "ff7a7a"},
	"幻影": {"label": "幻影", "desc": "打出时手牌里多一张这张卡的短暂复制（回合结束消失）。", "glyph": "ghost", "on_board": false, "bg": "1f1a38", "fg": "b79cff"},
	"护盾": {"label": "护盾", "desc": "第一次受到的伤害为 0（一次性，用完消失）。", "glyph": "shield", "bg": "0f2a33", "fg": "6ec6ff"},
	"次元": {"label": "次元", "desc": "使用时 / 离开战场时消失，不会进入弃牌区。", "glyph": "portal", "bg": "2a0d33", "fg": "e58cff"},
	"超负荷": {"label": "超负荷", "desc": "生命降到 0 以下不会立即死亡，会以负数血量继续存活；在自己回合结束时若生命仍是负数则死亡（伤害不会溢出）。", "glyph": "overload", "bg": "33120a", "fg": "ff7a3c"},
	# R592d：**恢复卡面图标**（店长口径「交换图标也是有用的，短暂、次元、交换都需要手卡上显示」）。
	# R592c 曾把它关掉（理由是「放下之前怎么放，图标给不出这个信息」），现按店长口径撤销。
	# R957d（店长口径）：**带「交换」的卡，effect_text 里也必须写「交换」**。
	# 字段名只活在卡面圆槽与「种类 · 字段」行里，一旦换到只读正文的地方（报告 / AI 视角 /
	# 译文 / 搜索 / 图鉴摘要），就只剩一句空气，玩家读不出这张牌能顶掉自家单位。
	# 已经落成回归锁（`test_engine.gd` 的 R957d 段扫全库），新卡漏写会直接红。
	"交换": {"label": "交换", "desc": "可放置在已有友方单位的格子上，原本在那个格子上的友方单位返回手卡。", "glyph": "swap", "on_board": false, "bg": "0a2a2e", "fg": "5fe0d0"},
	"保存": {"label": "保存", "desc": "回合结束时，手牌里的这张卡不会丢弃。", "glyph": "save", "on_board": false, "bg": "1a2a0a", "fg": "b9e85a"},
	"共享护盾": {"label": "共享护盾", "desc": "我方 HP 要受到伤害时，改由这张卡承受（每次都能顶，顶到它死亡）。", "glyph": "share", "bg": "33161c", "fg": "ff8fa8"},
}

## ── 【机制词条】（R614）正文里会提到、但**不是字段**的机制名 ──
##
## 和字段的分工：
##   * `AFFIX_DEFS`  = **持久状态**。进卡面右上圆槽、战场徽标、引擎判据（`affixes` 数组）。
##   * `MECH_KEYWORDS` = **一次性流程的名字**。没有状态可挂，不进 `affixes`。
##
## 「组合」为什么不能塞进 `AFFIX_DEFS`（R559 踩过）：`add_affix("组合")` 之后卡面立刻多出
## 一条 buff 条 + 一枚不存在的「状态」图标（`_draw_affix_badges`），而那根本不是状态。
## 但它同样需要「玩家能查到解释」——所以单独一张表，**与字段共用同一套解释浮窗 / 词条框**
## （`CardFace.affix_index_items()` 与 `BattleScene._info_blocks()` 都读 `word_def()`）。
##
## 用户口径（R614）：「确保在商店、奖励卡、查看完整卡组界面都能联系到组合这个词条。」
const MECH_KEYWORDS: Dictionary = {
	"组合": {"label": "组合", "desc": "从随机 6 张候选卡中拖 3 张，分别决定属性值、上半效果、下半效果，生成一张带「组合」金印的新卡。", "glyph": "combine", "bg": "2b2410", "fg": "ffd76e"},
	# R707：「接通」= 闪电链那种**四方向相邻连通**，只算我方单位（引擎 `_connected_components()`）。
	# 充电装置 8041 / 护盾生成器 8042 / 模仿者 8043 三张卡按这一串整体结算，
	# 但它没有可挂的状态（不进 `affixes`、不上卡面圆槽）→ 只能走这张表。
	# ⚠️ 漏了这一条，奖励页「关键字：接通」就点不出任何解释（用户实测报的）。
	"接通": {"label": "接通", "desc": "四方向相邻、连成一串的我方单位互为「接通」（闪电链那种传导，只算我方）。以「接通」结算的卡，效果都作用于这一整串。", "glyph": "link", "bg": "0b2430", "fg": "69d9f0"},
	"持续场地": {"label": "持续场地", "desc": "铺下后一直留在格子上，不会被经过的单位消耗；每个我方回合结束时自动结算一次。", "glyph": "field", "bg": "132a10", "fg": "9fd85c"},
	"场地生效·双": {"label": "场地生效·双", "desc": "这张场地对双方都生效，所以任意半场都能铺。", "glyph": "field", "bg": "0f2633", "fg": "6ec6ff"},
	"场地生效·友": {"label": "场地生效·友", "desc": "这张场地只对我方生效，只能铺在我方半场。", "glyph": "field", "bg": "12301f", "fg": "6fe0a0"},
	"离场消失": {"label": "离场消失", "desc": "离开战场时直接消失，不会进入弃牌区。", "glyph": "portal", "bg": "2a0d33", "fg": "e58cff"},
	"留手": {"label": "留手", "desc": "回合结束时留在手牌里，不会被弃掉。", "glyph": "save", "bg": "1a2a0a", "fg": "b9e85a"},
	"破绽": {"label": "破绽", "desc": "带此标记的单位，每个自己回合开始时往对方牌库塞一张诅咒「破绽」（2 费，打出无效果）。", "glyph": "down", "bg": "330f14", "fg": "ff7a7a"},
	"战吼": {"label": "战吼", "desc": "入场时立刻触发的效果。", "glyph": "roar", "bg": "331c05", "fg": "ffa41f"},
	"自愈": {"label": "自愈", "desc": "战斗结束时回复生命。效果区有多张「自愈」也只按一张算，不叠加。", "glyph": "heal", "bg": "0e2e1a", "fg": "3fbf6f"},
	"沉睡": {"label": "沉睡", "desc": "入场后要先睡 2 点：每到自己回合 -1，受到伤害也 -1。睡着时不能移动、攻击或直击生命。", "glyph": "sleep", "bg": "1c2033", "fg": "8fa4ff"},
	"践踏": {"label": "践踏", "desc": "击杀目标后，多余的伤害沿这一列继续打下去，不会浪费。", "glyph": "run", "bg": "33120a", "fg": "ff7a3c"},
	"改造": {"label": "改造", "desc": "机械之心的强化：让己方盟友 / 工事获得力量与生命加成。加成只在场上有效，离场时还原。", "glyph": "gear", "bg": "2a2410", "fg": "ffcf6e"},
	"仅玩家可放置": {"label": "仅玩家可放置", "desc": "这张场地只对己方有利，敌方不会主动铺它。", "glyph": "player", "bg": "1f1a2e", "fg": "b79cff"},
	"跳跃": {"label": "跳跃", "desc": "行动方式改为跳跃：可以越过单位落到更远的空格（不能落对方后排）。", "glyph": "up", "bg": "0a2a2e", "fg": "5fe0d0"},
	# R930 暗影刺客扩展的两个新机制。两条都**没有可挂的状态**（背击是一次攻击的判定，
	# 埋伏是一条放置规则），所以不进 `AFFIX_DEFS`，走这张表 —— 正文里出现即可被查解释、
	# 奖励页的「关键字」行也会列出来。
	# ⚠️ 「背击」的方位定义要写清楚：玩家最容易误解成「我在自己后排也算」。
	"背击": {"label": "背击", "desc": "攻击同列的敌人、且自己位于它的背后（敌人朝我方，所以它的背后就是更靠近对方后排行那一侧）时，这一击触发背击：按卡面放大伤害或附加效果。", "glyph": "down", "bg": "330f14", "fg": "ff7a7a"},
	"埋伏": {"label": "埋伏", "desc": "这张卡可以直接放在敌方半场（对方的后排行除外），不受「只能放自己半场」的限制。", "glyph": "portal", "bg": "1f1a2e", "fg": "b79cff"},
}


## 字段 / 机制词条的**统一解释查询**：先 AFFIX_DEFS，再 MECH_KEYWORDS。
## 新增一个「正文里查得到」的机制名时，只改 `MECH_KEYWORDS` 一处。
static func word_def(name: String) -> Dictionary:
	var d: Dictionary = AFFIX_DEFS.get(name, {})
	if not d.is_empty():
		return d
	return MECH_KEYWORDS.get(name, {})

## ── 【商店附魔】（R214）`enchant` = 这张卡吃过的商店附魔 id（"" = 没附魔）──
##
## **为什么不能只靠「数值变了」推断**：附魔本体在 `RunState._apply_mod` 里就被**烤进**了
## 副本的 cost / power / health / affixes（费用 -1、伤害 +8、次元 +2力+10血、保存），
## 烤完之后这张卡和「一张原生就长这样的卡」**完全一样** —— 卡面无从知道「它被附魔过」。
## 于是另记一个 id：玩家花了钱，就必须在**任何看到这张卡的地方**都能认出它（用户口径
## R214「带有附魔效果的卡片，应该在任何地方，都显示附魔标记」）。
##
## 显示（`CardFace` 的附魔标记 / 左栏 / 商店）读这里，**不许各处自己写白名单**：
##   * `label` 附魔显示名（**唯一来源**：`shop_scene.ENCHANTS` 的 name 必须与它一致，smoke 有守卫）
##     ⚠️ R240：附魔名**不许和「字段」(AFFIX_DEFS) 同名** —— 原来附魔「次元」与字段「次元」
##     撞了命名空间，玩家分不清「这是卡上的字段还是商店附魔」，故改名为「次元之力」。
##   * `icon`  `assets/ui/` 下的素材名（就是商店第二行那张图标 —— 「与附魔种类相同」）
##   * `col`   附魔种类色：标记描边环 / 左栏文字 / 商店悬停描边共用
const ENCHANT_DEFS: Dictionary = {
	"costdown": {"label": "费用 -1", "icon": "shop_icon_costdown", "col": "6db2f0",
			"desc": "这张卡的打出费用一次性降低 1 点（最低 0），之后一直保持；同一张卡不能重复附魔。"},
	"damage": {"label": "伤害 +8", "icon": "shop_icon_damage", "col": "f08a5a",
			"desc": "这张技能卡造成的伤害 +8。"},
	"dimension": {"label": "次元之力", "icon": "shop_icon_dimension", "col": "c08cf0",
			"desc": "获得「次元」字段，并 +2 力量 / +10 生命。"},
	"save": {"label": "保存", "icon": "shop_icon_save", "col": "8fdc9f",
			"desc": "回合结束时这张卡留在手里，不会被丢弃。"},
	"opening": {"label": "起手", "icon": "shop_icon_opening", "col": "f0c860",
			"desc": "第一回合必定抽到这张卡。"},
	# R370：打出后抽一张（售价 40，商店与牛奶随机附魔都能出）。
	# ⚠️ `label` 是显示名**唯一真源** —— `shop_scene.ENCHANTS` 的 `name` 必须与它逐字一致
	#    （smoke 逐条比对，分叉即红）。
	"draw": {"label": "抽牌 +1", "icon": "shop_icon_draw", "col": "5fd8c8",
			"desc": "打出这张卡后抽一张卡。"},
	# R458「契约的核心」：把一张伤害技能卡的**第一段伤害**献祭过来，加到另一张上。
	# 与「伤害 +8」共用同一套消费点（`GameEngine._spell_dmg()` 把 `card.power`
	# 并进每一段），区别只在**数值不固定** —— 所以标签不写死在这里，
	# 由 `enchant_label` 逐卡携带、经 `enchant_title()` 读（见下）。
	"core": {"label": "契约核心", "icon": "shop_icon_damage", "col": "d06be0",
			"desc": "这张技能卡的伤害提高，数值等于被献祭的那张技能卡的第一段伤害。"},
	# R842（店长口径「新增一层事件 龙石板」选项 1）：**事件独有**附魔 —— 给盟友 / 工事
	# +5 力量（R1066 店长口径：由 +8 下调为 +5）。视觉沿用「伤害 +8」那枚标记（同图标、同环色）；
	# 但它不进商店（`shop_scene.ENCHANTS` 里没有）、也不进随机池
	# （`ENCHANT_RANDOM_EXCLUDE`）—— 只有龙石板发得出来。
	"brawn": {"label": "力量 +5", "icon": "shop_icon_damage", "col": "f08a5a",
			"desc": "这张盟友或工事的力量 +5。"},
}

var id: int = 0
## R637：**卡面表现（卡图 / 未确认角标 / 数值染色基准）认的 id**；0 = 用自身 id。
## 为什么要多一个字段：组合产物（`combine_mark`）的 `id` 现在归 0 —— 否则产物会照旧命中
## 引擎里「按 `card.id` 派发」的母卡效果（用户实测：赤狐 9034 当属性槽 → 产物上场又抽一张
## 技能牌并减费）。但卡图、卡面底色、染色基准都还认那张母卡，所以另开一个字段只给表现层用。
## ⚠️ 卡图取图口一律走 `pic_id()`，别再直接传 `card.id`。
var art_id: int = 0
var card_name: String = ""
var kind: String = ""          # 盟友 / 法术 / 工事 / 场地 / 效果
var cost: int = 0
var power: int = 0
var health: int = 0
var attack_range: int = 0
var move_speed: int = 0
## 元素族（R738 起「卡色」= 属性，不是色相）：火 / 冰 / 雷 / 毒 / 暗影 / 圣光 /
## 自然 / 物理 / 水风。空串 = 没有明显属性 → 战斗特效按职业兜底
##（`FxArt.family_of()`）。旧值「红/蓝/紫…」是色相词，R738 已全表迁移，别再写回来。
var color: String = ""
var traits: Array = []
var effect_text: String = ""
## 技能是否需要选目标：none=不需要 / unit=选一个单位 / cell=选一个格子 /
## hand_unit=选手牌里的一张盟友或工事（R90「系统升级」8039）；
## hand_any=选手牌里**任意一张**卡（R198「回收」8064 —— 目标被换成素体，种类不限）。
var target_mode: String = "none"
var value: int = 0
## R952：成长光环的触发周期（回合）。1 = 每回合（缺省）；2 = 每 2 回合一次。
##   目前只有「鸭子之力 9013 / 齿轮升腾 9049」用。
var growth_period: int = 1
## R1086：成长周期 > 1 的效果卡开战是否额外 +1 力量（R952 的补偿）。
##   缺省 true = 沿用 R952（齿轮升腾 9049）；鸭子之力 9013 置 false（只保留每 2 回合 +1）。
var growth_open_bonus: bool = true
## R862：卡面正文里**首个伤害数字**的显示替换（当前只有初始卡削弱用）。
##   `{}` = 不替换；`{"from": 5, "to": 4}` = 正文里的 5 画成 4。
## ⚠️ **只改显示**，绝不改 `effect_text`：i18n 译文按中文原串整句硬编码，
##    改写原文会让非中文环境直接掉回中文（R702 踩过）。见 `CardText.parse_card()`。
## ⚠️ 必须随 `to_dict()` 走：复制 / 离场还原 / 联机都会重建卡实例。
var body_number_swap: Dictionary = {}
## 「一回合行动两次」的次数（1 = 普通）。**没有对应 trait**（R91 统一成字段「疾行」）。
var actions: int = 1
var rarity: int = 0             # 0普通 1稀有 2史诗 3初始 4怪物 5事件
var group: String = "player"
var card_class: String = "森林精魄"
## R271：**「以随机变化的方式加入手卡」**的标记（创意 / 报废 / 随心组装 / 填充等
## `_transform_hand_card` 复制出来的卡）。
##   * 谟涅摩叙涅 8072：带这个标记 → 手卡内费用 -2（`state.hand_cost_delta`）；
##   * 量产型代达罗斯 8074：带这个标记 → +2 攻 +2 血（复制那一刻就烤进数值）。
## ⚠️ 必须随 `to_dict()` 走：卡被复制 / 离场还原之后标记不能丢，否则「随机出来的卡」
##    在弃牌区洗回牌库再抽到时就不认了（-2 费凭空消失）。
## R455：**只在战斗内产生** —— 战斗外的卡组变化（源数之力 6002 / 卡片商人·旧换新 /
##    鸭鸭工匠…）无论换出什么卡都不打这个标记；`RunState.build_deck()` 进战斗时还会
##    把卡组那侧残留的标记清零（战斗外带来的标记一律无效）。
var random_born := false
## R123：「按张记账」的卡（留手 / 魔像）**第一次**抽到时已换成独立副本的标记
## （见 FieldState.draw）。副本离开手卡（打出 → 弃牌区 → 洗回牌库 → 再抽到）沿用
## 同一个对象 → 实例级**永久**减费（陨石术 9077）不再重置。
var own_copy := false
## X 费卡（流星雨 9083）：费用 = 施放瞬间该方剩余的全部费用（一次性消耗），卡面显示「X」。
var x_cost: bool = false
## **一次性陷阱的触发类型**（R84，**纯数据**）。
## ⚠️ R503：暗影刺客陷阱体系整体移除后，**cards.json 里已经没有一张卡带这个键**
## （非空值 0 张），引擎也从没读过它。字段与序列化保留，只为旧存档 / 旧卡表读得动。
## 新卡不要再填 —— 现存 5 张场地卡（清泉 / 维修间 / 改造工厂 / 漩涡 / 标记）
## 都是「到点自动结算」或「站在上面就生效」，没有「经过触发」这条路。
var trigger: String = ""
## **被「升级」（8027）改造时的额外加成**（R84，机械之心系）。
##   * 素体 8025：hp=3（被改造时额外 +1 生命）
##   * 战斗骨骼 8029：atk=2 / hp=2（被改造时额外 +2 力量 +2 生命）
## 0 = 没有这类额外加成。加成**只在场上有效**，与改造本体一起由
## `GameEngine._card_leaving_field` 离场还原。
## 放在卡面（而不是引擎里按卡名/trait 硬编码）是为了**加新卡不用改引擎**。
var upgrade_atk_bonus: int = 0
var upgrade_hp_bonus: int = 0
## **这张卡随身携带的「改造层数」**（R209）—— 手牌 / 牌库 / 弃牌区里被改造过几次。
##
## 与 `Placement.upgrade_stacks` 是同一口径的**两段**：
##   * **上桌前**的改造（系统升级 8039 / 集体改造 8031 / 批量传输 8040 / 自主升级 8045 /
##     生产订单 8048 / 回收 8064 / 返修 9127）把数值烤进这张卡的副本，层数记在这里 ——
##     否则那些卡上场后 `upgrade_stacks` 从 0 开始，侦察塔的光环（每层 +1 易伤）与卡面
##     「改造 ×N」徽标都看不到改造（用户实测报「系统升级改造侦查塔后没有获得一层改造」）。
##   * **上场后**的改造（升级 8027 / 自我修复 / 改造工厂…）只加 `Placement.upgrade_stacks`，
##     **不写回这里** —— 那是「只在场上有效」的加固，离场即消失（R86 口径不变）。
## `FieldState.place()` 是唯一衔接口：`p.upgrade_stacks = card.upgrade_stacks`。
var upgrade_stacks: int = 0
## **持续型场地每回合的回血量**（R88；R524 清泉 2→3）：清泉 8028 = 3、维修间 8036 = 4，其余 = 0。
## 0 = 这张持续型场地不回血（判据：`GameEngine._field_aura_tick` 靠它决定要不要结算，
## 以及结算多少 —— 之前那里硬编码 `f.id == FOUNTAIN_ID`，加第二张持续型场地就会被忽略）。
## 放卡面而不是引擎常量：**加新的治疗型场地只要填这个数字，引擎一行都不用改**。
var field_heal: int = 0
## **毒沼每跳伤害 / 持续回合数**（R556）：毒沼 8082 = 10 / 2，其余 = 0。
## 0 = 这张持续型场地不施加中毒（判据：`GameEngine._field_owner_tick` 靠 `field_poison_dmg > 0`
## 决定要不要施加，`field_poison_turns` 决定持续几回合）。施加时点 = **使用者回合结束**
## （R681 通则「地形效果的回合按使用者来」）；中毒伤害仍按各单位所属方回合结算。放卡面而不是引擎常量：与 `field_heal` 同族。
## 「取伤害高」由 `_apply_poison` 结算（刷新时伤害取 max、持续取 max），字段本身只存卡面原值。
var field_poison_dmg: int = 0
var field_poison_turns: int = 0
## **漩涡每回合结算的基础伤害**（R557）：漩涡 9186 = 15，其余 = 0。
## 0 = 这张持续型场地不造成漩涡伤害（判据：`GameEngine._field_owner_tick` 靠 `field_vortex_dmg > 0`
## 决定要不要结算）。实际伤害 = 基础值 + 该单位已受漩涡伤害的次数（`Placement.vortex_stacks`，
## 「后续受到的漩涡伤害 +1」），递增记在单位上、不写回卡面。放卡面而不是引擎常量：与 `field_heal` 同族。
var field_vortex_dmg: int = 0
## **卡面自带的「每回合结束回血」**（R233）：犀牛 9016 = 2，其余 = 0。
## 0 = 这张单位不回血。由 `GameEngine._regen_tick` 在**该单位所属方回合结束**时
## 与 `Placement.regen`（自我修复给的）、太阳熔炉光环**相加**结算；
## 放卡面而不是引擎常量：加新的「自带回血」单位只要填这个数字，引擎一行都不用改。
var regen_per_turn: int = 0
## **字段系统（R91）**：这张卡当前带有的字段名列表。见上方 AFFIX_DEFS。
var affixes: Array[String] = []
## **商店附魔 id**（R214，见上方 ENCHANT_DEFS；"" = 没附魔）。
## 附魔的效果本身早烤进了 cost/power/health/affixes —— 这个 id **只负责“让人看出来”**：
## 卡面费用正下方的附魔标记、战斗左栏、商店/牌库/地图的卡面都读它。
## 必须随 `to_dict` 走（复制 / 离场还原 / 联机都是同一条通道），否则标记会静默消失。
var enchant: String = ""
## R458 契约核心：**可变数值**附魔的逐卡显示名（"" = 用 `ENCHANT_DEFS` 的固定名）。
## 「伤害 +8」那种数值写死的附魔用不到它；契约核心的 +N 每张卡都可能不同，
## 所以名字跟着卡走 —— 显示口统一走 `enchant_title()`，别各处直接读 `enchant_name`。
var enchant_label: String = ""
## R1093：**本场战斗内**这张 costdown（费用 -1）附魔卡已经打出过（减费已兑现）的标记。
## 纯视觉：附魔图标据此变灰，表示「这个 -1 已经用过一次了」，不参与任何机制结算。
## ⚠️ **不进 `to_dict`**（同 `is_ephemeral`）：它是战斗内的运行时状态，跨战斗 / 存读档都要
##    归零 —— 否则「上一场打出过」会带着灰图标漏到下一场，还顺带污染存档。
## 第一次抽到会复制成独立副本（`own_copy`），之后弃牌→牌库→再抽回保持同一实例，
## 所以这个标记能正确地在「整场战斗」内跟随这张卡。
var costdown_used: bool = false
## **本场战斗内的衍生物**（R82：野兔 9032 复制出来的那些）—— 不进牌库也不进弃牌区。
## 为什么要单独一个字段而不是只靠 trait「自我复制」：
## **卡库里的原卡也带同一个 trait**（否则引擎认不出该给谁发复制），
## 若只判 trait，原卡被打死时也会被当成衍生物「消失」—— 它就该老实地进弃牌区被洗回牌库。
## 于是规矩是：trait 决定「**会不会自己复制**」，本字段决定「**是不是衍生物**」。
## **难度档位带来的开场加成**（R325）：生命 +10%（难度 ≥3）/ 攻击 +1（难度 ≥6）。
##
## 为什么单独记一份，而不是让它混进 `power` / `health` 就算完：
## 卡面染色（`CardFace._draw_badges`）是拿**卡库原型**当基准比大小的 —— 难度加成混进去
## 就会让整场怪的攻 / 血全变绿，看起来像是「这怪被强化过」。用户口径是
## 「因难度选择而增加的生命和攻击，依然显示白色（视为没有增加过）」，
## 所以这里把难度给的那一份**单独记账**，染色时把它算进基准（base + diff）。
## ⚠️ 不影响任何结算：引擎读的仍是 `power` / `health`（已经把加成烤进去了）。
## ⚠️ 必须随 `to_dict` 走 —— 复制副本（改造 / 离场还原 / 联机）时这份账不能丢，
##    否则染色又会把难度加成当成「变强」。
var diff_power: int = 0
var diff_health: int = 0
## ⚠️ 不是 cards.json 的字段，**不进 to_dict** —— 序列化出去时衍生物应当退化成普通卡。
var is_ephemeral: bool = false
## **是否默认锁在随机池外**（R346 剧情解锁系统）。
##   * `false`（缺省）= 老行为：这张卡一直在奖励池 / 商店里；
##   * `true` = **默认拿不到**，必须先在故事界面解锁（`ProfileData.is_card_unlocked`）才进池。
## 解锁**状态**不存在卡数据里（卡数据是只读原型），只存 `ProfileData.unlocked_cards`；
## 这里只回答「这张卡要不要先解锁」。
## ⚠️ 判据唯一口 = `CardRepo.reward_pool()`，别在商店 / 事件里各写一遍。
var locked: bool = false
## R351：不可从卡组删除（事件专属卡 / 陶罐诅咒）。删卡界面据此拦住，**删不掉**。
var no_remove: bool = false
## R467：**只从事件 / 关卡奖励得到**的卡（洞穴的传说卡「枭熊」9213）——
## 不进随机奖励池（`CardRepo.reward_pool()` 唯一判据），免得「专属奖励」变成随处可见的史诗。
## 与 `locked` 的区别：那个是「还没解锁」，这个是「本来就不该随机出现」（永远不进池）。
var event_only: bool = false

## R814：**不进试玩版**（`GameBuild.is_demo()`）—— 试玩切片把每个职业的卡池
## 裁到 60 张，被裁的卡打这个标记。缺省 false → 老数据一行都不用改；完整版无视它。
## 判据只在 `CardRepo.obtainable_cards()` 与图鉴的 `demo_allows()` 两处。
var no_demo: bool = false
## R373：**这张卡不能打出**（诅咒「麻痹」9185）。
## 判据只认本字段 —— 界面置灰 / 引擎三个出牌入口（play_from_hand / use_spell /
## use_curse）全部读它，不许按 id 硬编码。
var unplayable: bool = false
## R887 残像（9290）：**这张卡是「残像」** —— 本体（id=9290，卡库里那条）与它的所有
## 变形形态（id = 被模仿的那张技能卡）都带这个标记。
## ⚠️ 它是**纯外观 + 变化资格**标记，不参与任何伤害 / 费用结算：变形形态的 id / cost /
##    effect_text 全都是真家伙，所以打法、两段式入口、X 费、次元去向都照常走原逻辑，
##    引擎里**不需要**为残像单独开一条结算分支。
## 进 to_dict 的原因：`from_dict(to_dict())` 是复制 / 离场还原 / 联机重放的统一通道，
## 漏了它 → 变形卡洗回牌库再抽出来就退化成普通卡（不再跟随变化、也不再画虚影）。
var afterimage: bool = false
## R887：**它进入手牌之后，是否已经出现过「技能卡被打出」**（= 有资格变形）。
## 店长口径是「如果这张卡在手卡时没有打出过技能卡，则不能打出」—— 所以判据不能是
## 「本场战斗有没有打过技能卡」：那样抽到手就能白嫖上一张。未激活时 `unplayable = true`
## （费用徽章显示 ×），一旦激活就一直跟随变化（回合结束不清）。
var afterimage_armed: bool = false
## R393：**击杀成长**（赏金猎人 9204 / 秃鹰 9206）—— 每场战斗**首次**击杀敌人时，
## 本局永久增加的数值。0 = 不带这条机制。
## ⚠️ 这里只写「每次加多少」；本局已经累计了多少由 `RunState.card_growth` 存，
##    生成牌库时由 `RunState.card_with_mod()` 烤进**独立副本**（绝不改卡库原型）。
var first_kill_power: int = 0
var first_kill_health: int = 0
## R393：**每次击杀成长**（猎杀 9205）—— 这张技能卡每击杀一个敌人，
## 本局永久增加的伤害。0 = 不带这条机制。
var per_kill_damage: int = 0
## R393：**战斗结束金币**（赏金猎人 9204）—— 战斗胜利后额外获得的金币。
## 同名卡同时存在时按一张结算（与月亮 / 硬币同口径，不叠乘）。
var battle_end_gold: int = 0
## R393b：**本局永久成长的展示记录**（只读，供卡面 / 卡组详情显示「力+1」这类增量）。
## 由 `RunState._apply_card_growth()` 写在**独立副本**上；卡库原型的这三个值恒为 0。
## ⚠️ 为什么不直接拿现值减原型值：附魔（次元之力 +2 力 +10 血）也会把数值抬高，
##    那样会把附魔算成成长。成长记在卡自己身上，来源才不含糊。
var growth_power: int = 0
var growth_health: int = 0
var growth_damage: int = 0
## **R406「独行」9189 的卡内累积**：本场战斗中每消失一张手卡，就把它的
## **生命值**并进 `lone_dmg_bonus`、**力量**并进 `lone_str_bonus`；这两个值直接
## 并进这张卡的伤害 / 降力（结算时 `LONE_WALK_DMG + lone_dmg_bonus`）。
##
## 「永久」的范围（用户 R406 括号里的口径）：**本次战斗有效** —— 战斗内只增不减，
## 跨战斗归零。归零**不需要额外代码**：每场战斗都由 `RunState.build_deck()` 重建卡实例。
## ⚠️ 必须随 `to_dict()` 走：这张卡被复制（幻影 / 改造 / 离场还原）时累积不能丢，
##    否则同一场战斗里复制出来的「独行」会凭空退回 7 伤。
var lone_dmg_bonus: int = 0
var lone_str_bonus: int = 0
## R544 组合（Assemble）：这张卡是「组合」出来的复合效果卡（{} = 非组合卡）。
## 结构：
##   assemble = {
##     "trigger": "use",           # 时机 key（唯一，白名单 ASSEMBLE_TRIGGERS，见拼装机制设计.md §2.1）
##     "effects": [                # 动作列表（顺序 = 结算顺序，玩家组合时定）
##       {"type": "draw", "value": 1},
##       {"type": "damage", "value": 3, "target": "nearest"},
##     ],
##     "extra_affixes": ["次元"],  # 附带关键词（非时机，组合后并入 affixes）
##   }
## ⚠️ 必须随 to_dict / from_dict 深拷贝走（复制 / 离场还原 / 联机共用一条通道），
##   漏了它组合效果会静默清空。
var assemble: Dictionary = {}
## R559 组合：这张卡作为待选卡被拖进组合槽时提供的上/下半效果。
## upper_effect = 上半句（时机 + 动作），lower_effect = 下半句（纯动作），
## 结构同 AssembleRules 的 fragment（见拼装机制设计.md）；{} = 不可组合。
var upper_effect: Dictionary = {}
var lower_effect: Dictionary = {}
## R565：组合产物的**专属印记**（卡面费用正下方那枚金色符号，见 `CardFace._draw_combine_mark`）。
## 与 `enchant` 刻意分开：它不是商店附魔 —— 不进随机附魔池，也不算「同一张卡不能重复附魔」的已附魔状态，
## 更不会在卡面上渲染成 buff 条（R565 用户口径：要费用下面的专属印记，不要「组合」这个 buff）。
var combine_mark: bool = false
## R572：卡自带的「组合一张卡」钩子 —— 与 `assemble` **刻意分开**。
## `assemble` 是「组合产物的效果」（那套动作白名单 `ASSEMBLE_EFFECT_TYPES` 是给组合产物用的，
## 若把「组合一张卡」也加进去，玩家就能组合出「再组合一张卡」的动作，无限套娃）。
## 这是卡自带能力（跟卡走、不跟扳机结算），和 R570 老虎的静态句同一个口径。
##   · `combo_trigger`："" = 不触发；"death" = 死亡时（宝石兽 9246）；"turn_start" = 自己回合开始时（拼装工厂 9247）
##   · `combo_scope`  ："" = **本角色卡池**（用户口径默认）；"all" = 全角色卡池
var combo_trigger: String = ""
var combo_scope: String = ""

## 组合已知时机 key（用于识别历史数据；实际允许列表和黑名单以 assemble_rules.gd 为准）。
const ASSEMBLE_TRIGGERS: Array[String] = [
	"enter", "use", "turn_start", "turn_end", "death", "upgraded",
	"attack", "attacked", "kill", "damaged", "card_played",
	"effect_played", "turn_first_play", "random_gained", "after_draw", "action_end",
	# R589：主动发动 / 使用后 / 生命降到 0 或更低。
	"active", "use_after", "lethal",
]
## 组合动作 type 白名单（见拼装机制设计.md §2.2）。
const ASSEMBLE_EFFECT_TYPES: Array[String] = [
	"draw", "buff", "damage", "heal", "shield", "taunt",
	"summon", "upgrade", "energy", "knockback", "freeze", "stun", "range",
	"purge_curse", "add_random_effect", "hand_discount", "hand_upgrade",
	"buff_per_ally", "buff_per_energy", "damage_per_energy",
	"draw_random_skill", "hand_cost_raise", "add_copy", "buff_allies_atk",
	"absorb_linked",
	# R584：把指定卡加入手卡（机械之心「加入一张升级/聚能炮击」族）。
	"add_card",
	# R585：把指定卡加入抽牌库（集束炮台 9166 的入场句）。
	"add_card_to_deck",
	# R589：七条新动作 —— 每条都有母卡实现口，组合与母卡共用同一个函数：
	#   小精灵 9074 / 斑鸠 9052 / 水元素 9068 / 影魔 8007（两条）/ 巨鼠 9046 / 乌鸦 9039。
	"next_effect_discount", "next_ally_discount", "add_effect_from_deck",
	"hand_skill_discount", "hp_per_zero_skill",
	"fetch_cheapest_ally", "recall_ally_from_discard",
	# R775：三条新动作 —— 堡垒「每层改造 +生命」/ 影子猫·幽灵「从卡组随机技能卡入手」/ 幽灵「自毁」。
	#   ⚠️ R948：堡垒 8034 已移出组合池（上半是 upgraded 空钩子、下半只有一条「每层改造 +生命」，
	#      跟其他 upgraded 素材同构，却更依赖改造铺垫）。`bonus_hp_per_upgrade` 仍留作**合法素材**
	#      （与 R585 的 `add_effect_from_deck` 同例：暂时没卡用 ≠ 要删动作）。
	"bonus_hp_per_upgrade", "fetch_skill", "self_destruct",
	# R846：影子猫 8006 的下半句改成「其他卡满 3 张 → 抽 N 张」（原来是 fetch_skill + if_third）。
	"draw_if_third",
	# R949：涂装机器人 8080 入池 —— 上半 `enter` 空钩子，下半「选场上其他一个友方单位
	#   → 变成随机机械之心单位」。无 value；结算口与母卡共用 `_paint_bot_enter`。
	"paint_ally_random_mech",
	# R980：聚能机兵 8073 入池 —— 上半 `enter` 空钩子，下半「本次对战每用过一张
	#   「聚能炮击」→ 力量 +N」。计数据唯一口 `state.self_cannon_plays`（与母卡同源）。
	"buff_per_cannon",
]


static func from_dict(d: Dictionary) -> CardData:
	var c := CardData.new()
	c.id = int(d.get("id", 0))
	# R637：取图 id 随复制 / 离场还原 / 联机 / 存档通道走（缺省 0 → 老数据全走自身 id）。
	c.art_id = int(d.get("art_id", 0))
	c.card_name = str(d.get("name", ""))
	c.kind = str(d.get("kind", ""))
	c.cost = int(d.get("cost", 0))
	for key in ["power", "health", "attack_range", "move_speed"]:
		var v = d.get(key)
		c.set(key, 0 if v == null else int(v))
	c.color = str(d.get("color", ""))
	# R613：**必须切断与源卡的共享引用** —— 以前这里直接接 `d["traits"]` 那个数组，
	# 于是 `from_dict(x.to_dict())` 出来的副本与源卡**共用同一个 Array**：副本 append 一个
	# trait，写回的就是卡库那份（跨战斗 / 跨 run 泄漏，表现为「商店里的卡莫名带上标记」）。
	# 全项目此前靠在每个调用点手写 `traits = traits.duplicate()` 兜底，漏一处就出事 ——
	# 现在在唯一反序列化口就切干净，调用点那些 duplicate 变成无害的幂等兜底。
	c.traits = (d.get("traits", []) as Array).duplicate()
	c.effect_text = str(d.get("effect_text", ""))
	c.target_mode = str(d.get("target_mode", "none"))
	c.value = int(d.get("value", 0))
	# R952：成长周期必须随序列化走（复制 / 离场还原 / 联机共用这一条通道）。
	c.growth_period = maxi(1, int(d.get("growth_period", 1)))
	c.growth_open_bonus = bool(d.get("growth_open_bonus", true))
	# R862：正文数字替换（深拷贝 —— 别让副本与源卡共用同一个 Dictionary）。
	var bn: Variant = d.get("body_number_swap", {})
	c.body_number_swap = (bn as Dictionary).duplicate() if bn is Dictionary else {}
	c.actions = maxi(1, int(d.get("actions", 1)))
	c.rarity = clampi(int(d.get("rarity", 0)), 0, 6)
	c.group = str(d.get("group", "player"))
	c.card_class = str(d.get("class", "森林精魄"))
	c.x_cost = bool(d.get("x_cost", false))
	c.trigger = str(d.get("trigger", ""))
	c.upgrade_atk_bonus = int(d.get("upgrade_atk_bonus", 0))
	c.upgrade_hp_bonus = int(d.get("upgrade_hp_bonus", 0))
	c.upgrade_stacks = maxi(0, int(d.get("upgrade_stacks", 0)))
	c.field_heal = int(d.get("field_heal", 0))
	c.field_poison_dmg = maxi(0, int(d.get("field_poison_dmg", 0)))
	c.field_poison_turns = maxi(0, int(d.get("field_poison_turns", 0)))
	c.field_vortex_dmg = maxi(0, int(d.get("field_vortex_dmg", 0)))
	c.regen_per_turn = maxi(0, int(d.get("regen_per_turn", 0)))
	c.own_copy = bool(d.get("own_copy", false))
	c.random_born = bool(d.get("random_born", false))
	# R346：剧情解锁标记（缺省 false = 老数据不用改，一直在池子里）
	c.locked = bool(d.get("locked", false))
	c.event_only = bool(d.get("event_only", false))
	# R814：试玩版裁剪标记（缺省 false → 老卡一行都不用改）
	c.no_demo = bool(d.get("no_demo", false))
	# R351：**这张卡不能从卡组删除**（月亮 9180 / 硬币 9181 / 罐子 9157）。
	# 缺省 false → 老数据一行都不用改；判据只认本字段，界面里不许按 id 硬编码。
	c.no_remove = bool(d.get("no_remove", false))
	# R373：不能打出的诅咒（麻痹 9185）；缺省 false → 老数据一行都不用改
	c.unplayable = bool(d.get("unplayable", false))
	# R887 残像：标记 + 激活状态（缺省 false → 老卡一行都不用改）
	c.afterimage = bool(d.get("afterimage", false))
	c.afterimage_armed = bool(d.get("afterimage_armed", false))
	# R393：击杀成长 / 战斗结束金币（缺省 0 → 老卡一行都不用改）
	c.first_kill_power = maxi(0, int(d.get("first_kill_power", 0)))
	c.first_kill_health = maxi(0, int(d.get("first_kill_health", 0)))
	c.per_kill_damage = maxi(0, int(d.get("per_kill_damage", 0)))
	c.battle_end_gold = maxi(0, int(d.get("battle_end_gold", 0)))
	c.growth_power = maxi(0, int(d.get("growth_power", 0)))
	c.growth_health = maxi(0, int(d.get("growth_health", 0)))
	c.growth_damage = maxi(0, int(d.get("growth_damage", 0)))
	# R406：独行的卡内累积（缺省 0 → 老数据一行都不用改）
	c.lone_dmg_bonus = maxi(0, int(d.get("lone_dmg_bonus", 0)))
	c.lone_str_bonus = maxi(0, int(d.get("lone_str_bonus", 0)))
	# R325：难度档位加成（只给染色用，结算早已烤进 power / health）
	c.diff_power = int(d.get("diff_power", 0))
	c.diff_health = int(d.get("diff_health", 0))
	# R214：附魔 id 随序列化走（烤数值之后它是「这张卡被附魔过」的唯一凭据）
	c.enchant = str(d.get("enchant", ""))
	# R458：契约核心的可变显示名也要随序列化走（复制 / 离场还原是同一条通道）。
	c.enchant_label = str(d.get("enchant_label", ""))
	# ⚠️ 数组字段**必须逐个 append**（不能直接接字典里那个 Array）：
	# `from_dict` 只接引用的话，赋给场上那张副本后引擎往里 append 字段会
	# **连带改到卡库**（MEMORY 里「from_dict 只复制壳」那个老坑）。
	c.affixes = []
	for a in (d.get("affixes", []) as Array):
		c.affixes.append(str(a))
	# R544 组合：assemble 必须深拷贝反序列化 —— effects 是嵌套数组、extra_affixes 是数组，
	# 逐个重建，不能直接接引用（与 affixes 同一条纪律：接引用会连卡库一起改）。
	c.assemble = {}
	var asm_in: Dictionary = d.get("assemble", {})
	if not asm_in.is_empty():
		var fx_out: Array = []
		for fx in (asm_in.get("effects", []) as Array):
			fx_out.append((fx as Dictionary).duplicate(true))
		var xa_out: Array = []
		for xa in (asm_in.get("extra_affixes", []) as Array):
			xa_out.append(str(xa))
		# R567：产物只有**一个扳机**（上半那张卡的）。下半只有效果 + 可选 `note`（描述性前缀），
		# 没有扳机 —— 但 lower_effects / lower_note 必须一起重建，否则组合卡一被复制下半效果就没了。
		var lfx_out: Array = []
		for fx in (asm_in.get("lower_effects", []) as Array):
			lfx_out.append((fx as Dictionary).duplicate(true))
		# R585：上半的**独立入场段**（集束炮台「入场加两张炮击」）也要一起重建 ——
		# 漏了它，组合卡一被复制入场效果就凭空消失。
		var efx_out: Array = []
		for fx in (asm_in.get("enter_effects", []) as Array):
			efx_out.append((fx as Dictionary).duplicate(true))
		# R568：上半的**永续段**（犀牛「受到伤害减少 1 点…」）也要一起重建 ——
		# 漏了它，组合卡一被复制就丢掉减伤描述（显示没写、引擎却还在减，两边对不上）。
		var pv_out: Dictionary = {}
		if asm_in.get("passive", {}) is Dictionary:
			pv_out = (asm_in.get("passive", {}) as Dictionary).duplicate(true)
		# R775：上半的**独立回合开始段**（幽灵「自己回合开始时自毁」）也要一起重建 ——
		# 漏了它，组合卡一被复制回合开始自毁就凭空消失。
		var ts_out: Array = []
		for fx in (asm_in.get("turn_start_effects", []) as Array):
			ts_out.append((fx as Dictionary).duplicate(true))
		c.assemble = {
			"trigger": str(asm_in.get("trigger", "")),
			"effects": fx_out,
			"lower_effects": lfx_out,
			"lower_note": str(asm_in.get("lower_note", "")),
			"passive": pv_out,
			"extra_affixes": xa_out,
			"enter_effects": efx_out,
			"turn_start_effects": ts_out,
		}
	# R559 组合：上下半句随复制通道走（深拷贝），漏了它待选卡拖进槽位取不到效果。
	c.upper_effect = (d.get("upper_effect", {}) as Dictionary).duplicate(true)
	c.lower_effect = (d.get("lower_effect", {}) as Dictionary).duplicate(true)
	c.combine_mark = bool(d.get("combine_mark", false))
	# R637：**组合产物一律没有自己的 id**。老存档 / 联机 / 复制通道里可能还带着母卡 id，
	# 在唯一反序列化口兜一次：产物（combine_mark）的 id 归 0，原 id 转成取图用的 art_id。
	# 不这么兜，旧存档里的产物读回来会继续执行母卡那套按 id 派发的效果。
	if c.combine_mark:
		if c.id > 0:
			c.art_id = c.id
			c.id = 0
		c.strip_inherited_effects()
		# R970b：**产物自己的字段存在 `assemble.extra_affixes` 里**，`build()` 里那次
		# `add_affix` 只是当场那一份的副本 —— `strip_inherited_effects()` 把 `affixes`
		# 清空后必须从这段重建，否则任何一次复制（存档回读 / `_renew_field_card` 换副本 /
		# 离场还原 / 联机）都会把产物抹成白板：用户报「忒修斯奇械 9222 当上半没有超负荷」。
		# ⚠️ 只写在这里、不写进 `strip_inherited_effects()`：那个函数 `build()` 也在调，
		#    而 build 时属性槽若正好是一张旧产物，重建会把它的字段抄进新产物（R637 禁止）。
		for af in (c.assemble.get("extra_affixes", []) as Array):
			c.add_affix(str(af))
	# R572：组合钩子必须随复制 / 离场还原 / 联机通道走 —— 漏了它，一张宝石兽被复制出来就不会再给组合。
	c.combo_trigger = str(d.get("combo_trigger", ""))
	c.combo_scope = str(d.get("combo_scope", ""))
	return c


func to_dict() -> Dictionary:
	## 序列化（联机时随「play / spell」消息发给对方重放）。
	return {
		"id": id, "art_id": art_id, "name": card_name, "kind": kind, "cost": cost,
		"power": power, "health": health,
		"attack_range": attack_range, "move_speed": move_speed,
		"color": color, "traits": traits,
		"effect_text": effect_text, "target_mode": target_mode,
		"rarity": rarity, "value": value, "actions": actions, "growth_period": growth_period,
		"growth_open_bonus": growth_open_bonus,
		"group": group, "class": card_class, "x_cost": x_cost,
		# ⚠️ `is_ephemeral` **故意不进** —— 衍生物序列化出去应当退化成普通卡。
		"trigger": trigger,
		"upgrade_atk_bonus": upgrade_atk_bonus, "upgrade_hp_bonus": upgrade_hp_bonus,
		# R209：随身改造层数必须随序列化走（复制 / 离场还原 / 联机共用这一条通道），
		# 漏了它 = 上场后层数静默归 0（侦察塔光环失效）。
		"upgrade_stacks": upgrade_stacks,
		# ⚠️ `field_heal` **必须**在这里 —— `from_dict(card.to_dict())` 是复制 /
		# 改造 / 离场还原 / 联机序列化的统一通道，漏了它字段会静默归 0
		#（持续型场地直接失效）。
		"field_heal": field_heal,
		# R556：毒沼的中毒数值同样必须随序列化走（复制 / 离场还原 / 联机同一条通道），
		# 漏了它 = 毒沼一放就失效。
		"field_poison_dmg": field_poison_dmg,
		"field_poison_turns": field_poison_turns,
		"field_vortex_dmg": field_vortex_dmg,
		# R233：自带每回合回血必须随序列化走（复制 / 离场还原 / 联机共用这条通道），
		# 漏了它 = 犀牛一上场 / 一复制就失去回血。
		"regen_per_turn": regen_per_turn,
		# R123：独立副本标记随序列化走 —— 复制 / 离场还原之后减费记账仍跟着这一张。
		"own_copy": own_copy,
		# R271：「随机变化入手」标记同样必须随序列化走（复制 / 离场还原共用这条通道）。
		"random_born": random_born,
		# R346：剧情解锁标记随复制通道走（复制出来的卡不该突然变成「已解锁」的普通卡）。
		"locked": locked,
		"event_only": event_only,
		# R814：裁剪标记必须随复制通道走，否则试玩包里复制出来的卡会绕过池过滤
		"no_demo": no_demo,
		# R351：不可删除标记同样随复制通道走（复制出来的月亮 / 硬币也不许删）。
		"no_remove": no_remove,
		"unplayable": unplayable,
		# R887 残像：标记必须随复制 / 离场还原 / 联机通道走，否则变形卡一洗回牌库就退化。
		"afterimage": afterimage,
		"afterimage_armed": afterimage_armed,
		# R393：成长字段必须随复制 / 离场还原 / 联机通道走，漏了它 = 击杀成长静默失效。
		"first_kill_power": first_kill_power,
		"first_kill_health": first_kill_health,
		"per_kill_damage": per_kill_damage,
		"battle_end_gold": battle_end_gold,
		"growth_power": growth_power,
		"growth_health": growth_health,
		"growth_damage": growth_damage,
		# R406：独行的卡内累积随复制通道走（复制 / 离场还原之后不能退回 7 伤）。
		"lone_dmg_bonus": lone_dmg_bonus, "lone_str_bonus": lone_str_bonus,
		# R325：难度加成必须随复制通道走（否则复制后的怪染色又变绿）。
		"diff_power": diff_power, "diff_health": diff_health,
		# R214：附魔 id **必须**在这里 —— 复制 / 离场还原 / 联机共用这条通道，
		# 漏了它 = 卡一进战场附魔标记就没了（数值还在，看不出是附魔来的）。
		"enchant": enchant,
		# R458：可变附魔名（契约核心「伤害 +N」）—— 漏了它，复制出来的卡会退回固定名。
		"enchant_label": enchant_label,
		# ⚠️ `affixes` 同样**必须**在这里 —— 漏了字段会静默清空
		#（「这张卡被别的卡赋了疾行/幻影/护盾」的强化就没了）。
		"affixes": affixes.duplicate(),
		# R544 组合：assemble 必须随复制 / 离场还原 / 联机通道走（深拷贝），漏了它组合效果静默清空。
		"assemble": assemble.duplicate(true),
		# R559 组合：上下半句随复制 / 离场还原 / 联机通道走，漏了它待选卡无法组合。
		"upper_effect": upper_effect.duplicate(true),
		"lower_effect": lower_effect.duplicate(true),
		# R565：组合专属印记随复制 / 离场还原通道走，漏了它卡一进战场印记就没了。
		"combine_mark": combine_mark,
		# R572：组合钩子同理（宝石兽 / 拼装工厂）。
		"combo_trigger": combo_trigger,
		"combo_scope": combo_scope,
		# R862：卡面正文数字替换必须随复制 / 离场还原 / 联机通道走，漏了它削弱版又画回 5 伤。
		"body_number_swap": body_number_swap.duplicate(),
	}


func strip_inherited_effects() -> void:
	## R637：**组合产物不许继承属性槽原卡的任何效果** —— 唯一清理口。
	##
	## 用户实测：赤狐 9034 当第①张 → 产物上场又「从卡组取一张技能牌，本回合费用 -1」。
	## 根因是产物由 `base.to_dict()` 整份复制而来：id / traits / 各种效果字段全带了过来，
	## 引擎里按 `card.id` 派发的那一整套母卡入场效果照旧命中。
	##
	## 口径：产物 = 费用 / 力量 / 生命 / 射程 / 移速 + 卡名卡图 + 种类 / 职业 + `assemble` 那一段。
	## `id` 归 0 与 `art_id` 的取舍在 `AssembleRules.build()` 里做（卡图还要认母卡），
	## 这里只管「效果类字段一律归零」。调用点只有两处：生成口与旧存档兜底。
	traits = []
	affixes = []
	enchant = ""
	enchant_label = ""
	trigger = ""
	combo_trigger = ""
	combo_scope = ""
	random_born = false
	own_copy = false
	upper_effect = {}
	lower_effect = {}
	for f in ["field_heal", "field_poison_dmg", "field_poison_turns", "field_vortex_dmg",
			"regen_per_turn", "first_kill_power", "first_kill_health", "per_kill_damage",
			"battle_end_gold", "growth_power", "growth_health", "growth_damage",
			"lone_dmg_bonus", "lone_str_bonus", "upgrade_atk_bonus", "upgrade_hp_bonus",
			"upgrade_stacks", "diff_power", "diff_health"]:
		set(f, 0)


func body_growth_note() -> Dictionary:
	## R702/R703：本局永久成长要把**正文里的伤害数字**一起抬上去（猎杀「造成 22 点伤害」
	## 长到 30）—— 返回 `{base, cur, delta}`，交给 `CardText.parse_card()` 画成
	## **`30（22＋8）`**（30 红、括号褐），见 `CardText.growth_segs()`。
	## ⚠️ 只在显示层算，**不改 `effect_text`**：i18n 译文是整句硬编码（英文
	##    `Deal 22 damage…`），改写中文原文会让整串查不到译文，非中文环境直接掉回中文。
	## ⚠️ 基础值用 `value - growth_damage` 反推：附魔走 note 追加、不动 value（R210），
	##    所以这个差就是卡库原型写着的那个数，不需要再存一份「原文值」。
	## 空字典 = 这张卡的正文没有需要跟着长的数字（绝大多数卡）。
	var base := value - growth_damage
	if growth_damage > 0 and base > 0 and base != value:
		return {"base": base, "cur": value, "delta": growth_damage}
	# R947（店长报「独行不会正确显示当前伤害和减攻」）：独行 9189 吞掉的手卡数值是
	# **本场卡内累积**（`lone_dmg_bonus`），不是本局永久成长 —— 上面那条 `value -
	# growth_damage` 的反推对它恒为 0，所以正文一直印着基础的 7。
	# 累积值是**已确定**的（这张卡之前吞过什么已经发生），所以可以直接报当前值；
	# 随机只在「本次打出时会不会再吞一张」上，与 `spell_now()` 那条「不报最终伤害」不冲突。
	if id == LONE_WALK_ID and lone_dmg_bonus > 0:
		return {"base": LONE_WALK_BODY_DMG,
				"cur": LONE_WALK_BODY_DMG + lone_dmg_bonus,
				"delta": lone_dmg_bonus}
	return {}


func body_amount_note() -> Dictionary:
	## R947：正文里**第二处**要跟着变的基础值 —— 独行 9189 的「使其本回合失去 1 点力量」。
	## 结构与 `body_growth_note()` 完全同构（`{base, cur, delta}`），由 `CardText.parse_card()`
	## 在伤害那一处换完之后再换这一处，画成 `4（1＋3）`。
	## 空字典 = 这张卡没有第二处可变数值（绝大多数卡，包括成长卡）。
	## ⚠️ 换的顺序有意义：`inline_damage()` 认的是**首次独立出现**的那个数，先把伤害换掉，
	##    「失去 1 点力量」的 1 才是文本里第一个孤立的 1（伤害变成 15 / 17 这类时，
	##    那一位的 1 左右都贴着数字，边界判据会跳过它）。
	if id == LONE_WALK_ID and lone_str_bonus > 0:
		return {"base": LONE_WALK_BODY_DEBUFF,
				"cur": LONE_WALK_BODY_DEBUFF + lone_str_bonus,
				"delta": lone_str_bonus}
	return {}


func pic_id() -> int:
	## R637：卡面表现（卡图 / 待确认角标 / 染色基准）该用哪个 id —— 唯一口。
	## 组合产物 `id` 归 0、`art_id` 记着属性槽那张卡，所以**不许**在界面上直接读 `card.id`。
	return art_id if art_id > 0 else id


func rarity_name() -> String:
	return GameI18n.source(RARITY_NAMES[clampi(rarity, 0, 6)])


func rarity_color() -> Color:
	return RARITY_COLORS[clampi(rarity, 0, 6)]


## ── 卡种判定（R91 重建时补回；这几张卡种互不重叠，读法统一走这里）──

func is_spell() -> bool:
	## 技能卡：需要**使用**（选目标 / 立即结算），不是摆到场上。
	return kind == "技能"


func is_effect() -> bool:
	## 效果卡：使用后进入**效果区**持续生效（不占格子、不进场）。
	return kind == "效果"


func is_fort() -> bool:
	## 工事：会挡路的**站着的单位**（与「场地」相对 —— 场地只是格子上的标记）。
	return kind == "工事"


func is_field() -> bool:
	## 场地卡（R74）：**不是单位**，而是「钉在某个格子上的一次性/持续效果」。
	##   * 不能被攻击（没有 HP、没有攻击目标，也不算挡路）；
	##   * 一次性族：敌人**移动经过**该格时触发一次并停止移动，随后该格场地消失；
	##   * 持续型（trait「持续场地」）：永不触发、永不消失，每回合结束结算一次。
	##   * 每个格子最多 1 个场地效果（`FieldState.field_effects` 单一来源）。
	## 「工事」与「场地」是两种东西：工事是会挡住路的单位，场地是格子上的标记。
	return kind == "场地"


func is_curse() -> bool:
	## 诅咒卡（R223 难度 5「疲惫」9149）：**打出无效果**；真正的威力在手里 ——
	## 手牌里有它时，所有**技能卡**费用 +1（引擎 `cost_of` 是唯一消费点）。
	## ⚠️ 诅咒既不是单位也不是技能/效果：`play_from_hand`（单位）、`use_spell`（技能）、
	##    `use_effect`（效果）三条出牌路径都不该碰它 —— 引擎 `use_curse` 是唯一打出入口，
	##    界面（battle_scene）三处据此分流；鸭语耳环自动出牌显式跳过（否则会掉进
	##    `play_from_hand` 被当成单位摆上场）。
	return kind == "诅咒"


func is_damage_spell() -> bool:
	## 这张技能卡能不能**直接造成伤害**（R226：伤害 +8 附魔的资格判据）。
	## * 为什么不能看 `power`：技能卡的 `power` 在卡面上**恒为 0**，伤害写死在引擎结算里；
	## * 为什么用文案判据：cards.json 没有「是否造成伤害」字段，而当前 68 张玩家技能卡里，
	##   能直接造成伤害的 25 张都写成「造成 … 伤害」；提「受到 / 承受伤害」的防御卡
	##   （森林守护 9037 / 风暴屏障 9060 / 坚固围栏 9071 / 能量屏障 8033）与闪躲 9103
	##   （R846 起改为「对一个敌方单位降力」）都不含「造成」二字 → 天然排除（R226 逐张核对）。
	##   反过来：R846 回转 9089 加了「对一个目标造成 X 点伤害」→ 自动进判据（伤害数 48 → 49）。
	## ⚠️ 以后新增「造成伤害」的技能卡，effect_text 必须带「造成…伤害」四个字，否则附魔
	##    选不中它；回归里 `is_damage_spell` 有守卫（engine 计数 + 抽查）。
	return kind == "技能" and effect_text.contains("造成") and effect_text.contains("伤害")


func needs_target() -> bool:
	## 目标是单位（攻击/火焰箭/击退/削弱/寒冰箭）或格子（火球术）的技能，
	## 使用前必须先指定目标 —— UI 据此进入选目标模式，引擎据此拒绝空目标施放。
	## R1053：`column`（滚球 9301 —— 场地卡但「只选列」）同样要先选目标；
	## 它不走 `needs_cell()`（那判据只认整格目标）。
	## ⚠️ **不含 `hand_unit` / `hand_any`**（R90「系统升级」8039 / R198「回收」8064）：
	## 那两套目标都在**手牌**里，不走棋盘选目标（`_spell_target_cells` 返回的是棋盘格），
	## 界面另开分支（`_sys_upgrade_idx` / `_recycle_idx`）。
	return target_mode == "unit" or target_mode == "cell" or target_mode == "column"


func needs_cell() -> bool:
	## 目标是格子而不是单位（火球术 9007 / 闪电链等）。
	return target_mode == "cell"


func is_enemy_card() -> bool:
	## 图鉴归类：敌人卡（怪物 / 敌方衍生物）。**敌方关卡效果卡不算**（那是 is_level_effect）。
	return group == "enemy"


func is_level_effect() -> bool:
	## 敌方**关卡效果卡**（图鉴里单列一类）：`group == "enemy"` 且 `kind == "效果"`。
	## 当前 6 张：9013 鸭子之力 / 9015 鸭子号角 / 9024 哈气 / 9049 齿轮升腾 /
	## 9115 使魔之力 / 9117 恶魔使魔。它们只在敌方关卡里启用（图鉴过滤条件用它）。
	return group == "enemy" and kind == "效果"


## R521：X 费卡的费用**不可比较**（流星雨 9083 / 枭熊 9213）。用户口径：
##   「费用 X 不算低于任何数，也不算高于任何数，也不等于任何数。」
## 数据里 `cost` 只是占位用的 0 —— 直接读它等于把 X 费当成 0 费卡，
## 于是「0 费技能」「费用 ≤ N」「取最低费」这些判定全都会误命中。
## ⚠️ 只拦**比较 / 筛选**；不拦**支付**：`GameEngine.cost_of()` 对 X 费卡返回
##    该方当前剩余的全部费用（显示 = 判定 = 实扣同源），那条路径照旧读 cost_of。
func cost_is_fixed() -> bool:
	return not x_cost


## 按费用排序时的键（手牌 / 牌库 / 区域浏览共用）：X 费没有大小 → 统一排最后。
## ⚠️ 别直接拿 `cost` 排序，否则 X 费卡会顶到 0 费卡前面。
func cost_sort_key() -> int:
	return 9999 if x_cost else cost


## 这张卡带某个字段吗（**唯一判定口**，引擎与界面都读它）。
func has_affix(name: String) -> bool:
	return affixes.has(name)


## 给这张卡加一个字段（**唯一写口**，R91）。重复加不会重复写。
## ⚠️ 调用方负责保证 `card` 是**独立副本**（`from_dict` 过）——
## 直接改卡库共享实例会跨 run 泄漏。
func add_affix(name: String) -> bool:
	if affixes.has(name):
		return false
	affixes.append(name)
	return true


## 字段的显示名（未注册的字段回退到字段名本身 —— 加字段忘了写进 AFFIX_DEFS
## 也不至于显示空白，只是没有专属配色与说明）。
static func affix_label(name: String) -> String:
	var d: Dictionary = word_def(name)
	return GameI18n.source(str(d.get("label", name)))


## 字段的说明文字（卡面 / 悬停 / 图鉴用）。未注册 → 空串。
static func affix_desc(name: String) -> String:
	var d: Dictionary = word_def(name)
	return GameI18n.source(str(d.get("desc", "")))


## 字段的图标名（R297，自绘符号；`CardInfoBoxes.draw_glyph()` 认这些名字）。
## 未注册 → 空串（调用方回退成中性小菱形，不空白）。
static func affix_glyph(name: String) -> String:
	var d: Dictionary = word_def(name)
	return str(d.get("glyph", ""))


static func affix_badge_on_card(name: String) -> bool:
	## 这个字段**要不要在卡面圆形槽位里出图**（默认要）。
	## ⚠️ R592d：**当前没有任何字段写 `badge: false`** —— R592c 曾用它关掉「交换」，
	## 店长随后改口径「交换图标也是有用的，短暂、次元、交换都需要手卡上显示」，
	## 于是撤销。这个开关留着：将来出现「图标反而误导」的字段还能一键关掉，
	## 而且它是**唯一判据**（`CardFace.affix_badge_queue()` 只读它，不写字段白名单）。
	var d: Dictionary = AFFIX_DEFS.get(name, {})
	return bool(d.get("badge", true))


## 这个字段在这张卡**已经站在场上**之后还有意义吗（R118，`AFFIX_DEFS.on_board`）。
## 只有「打出手 / 放置那一刻的规则」才是 false（当前：交换 / 幻影），其余一律 true。
## **唯一判定口** —— 战场卡面（`field_affix_line`）、战场徽标与悬停
## （`active_affixes`）都读它，不许各处自己写白名单。
## ⚠️ 未注册字段回退 true：宁可多标一个陌生字段，也不能凭空把它吞掉。
static func affix_on_board(name: String) -> bool:
	var d: Dictionary = AFFIX_DEFS.get(name, {})
	return bool(d.get("on_board", true))


## 字段徽标配色（战场用），返回 [底色, 字色]。
## 色值是**十六进制字符串**（const 里不能放 Color(...) 构造），这里运行时构造 ——
## 底色统一 0.92 透明度，保证字能读清；未注册字段回退到中性灰。
static func affix_colors(name: String) -> Array:
	var d: Dictionary = word_def(name)
	if d.is_empty():
		return [Color(0.15, 0.15, 0.15, 0.92), Color("dddddd")]
	var bg := Color(str(d["bg"]))
	bg.a = 0.92
	return [bg, Color(str(d["fg"]))]


## ── 附魔（R214）：显示口径的唯一入口（未注册 id 回退到 id 本身 / 中性紫，不空白）──

## 附魔的显示名（「费用 -1」/「伤害 +8」/「次元之力」/「保存」/「起手」）。
## ⚠️ 与**字段**名（`AFFIX_DEFS`，如「次元」）是两个命名空间，别重名（R240）。
static func enchant_name(id: String) -> String:
	if id == "":
		return ""
	var d: Dictionary = ENCHANT_DEFS.get(id, {})
	return GameI18n.source(str(d.get("label", id)))


## 附魔的种类色：卡面标记的描边环、左栏文字、商店悬停描边共用这一个色。
static func enchant_color(id: String) -> Color:
	var d: Dictionary = ENCHANT_DEFS.get(id, {})
	return Color(str(d.get("col", "9b6bd8")))


## 附魔图标素材名（`UiAssets.enchant_icon()` 的入参）；未注册 → 空串（调用方回退首字）。
static func enchant_desc(id: String) -> String:
	## 附魔的一句话解释（R297：左栏把它当 buff 框的正文）。未注册 → 空串。
	if id == "":
		return ""
	var d: Dictionary = ENCHANT_DEFS.get(id, {})
	return GameI18n.source(str(d.get("desc", "")))


static func enchant_icon_name(id: String) -> String:
	var d: Dictionary = ENCHANT_DEFS.get(id, {})
	return str(d.get("icon", ""))


## 这张卡带附魔吗（卡面标记 / 左栏 / 商店的唯一判据 —— 别各处写 `enchant != ""`）。
func has_enchant() -> bool:
	return enchant != "" and ENCHANT_DEFS.has(enchant)


## 附魔的**显示名**（R458）：逐卡可变名优先，没有就退回 `ENCHANT_DEFS` 的固定名。
## 所有「手里有一张卡」的显示点都该走这一口（卡面标记 / 战斗左栏 / 提及浮窗 /
## 地图卡组 / 奖励详情）—— 只认 id 的地方（记录页 / 商店商品名）退回固定名即可。
static func enchant_title(c: CardData) -> String:
	if c == null:
		return ""
	if c.enchant_label != "":
		return c.enchant_label
	return enchant_name(c.enchant)


## 能被**随机**摇到的附魔（牛奶 6028 / 附魔大师 6034 的唯一来源，R458）。
## ⚠️ 契约核心（`core`）**不在**里面：它的数值来自「被献祭的那张技能卡」，
##    随机给出来的只会是 +0 —— 那就成了一张空附魔，所以随机池必须把它排除。
## R842：`brawn`（力量 +5，R1066 由 +8 下调）同理 —— 它是事件「龙石板」专属，商店与牛奶 / 附魔大师
##    都不该摇到它（摇到就等于把事件奖励漏进了随机池）。
const ENCHANT_RANDOM_EXCLUDE := ["core", "brawn"]

## R1067（店长口径）：**商店里真正在卖**的附魔品种（顺序同 `shop_scene.ENCHANTS`）。
## 颜料盘 6106 的随机附魔只从这份名单里出 —— 事件专属（`brawn`）/ 献祭（`core`）
## 本来就不在店里；将来若新增非卖品，也不会漏进颜料盘。
## ⚠️ 与 `shop_scene.ENCHANTS` 的 id 集合 / 顺序必须一致（engine 测试有守卫）。
const SHOP_ENCHANT_IDS := ["costdown", "damage", "dimension", "save", "opening", "draw"]


static func shop_enchant_ids() -> Array[String]:
	## R1067：商店在售附魔 id（`SHOP_ENCHANT_IDS` 的防御副本：只返回 `ENCHANT_DEFS` 里真有的）。
	var out: Array[String] = []
	for eid: String in SHOP_ENCHANT_IDS:
		if ENCHANT_DEFS.has(eid):
			out.append(eid)
	return out


static func random_enchant_ids() -> Array[String]:
	var out: Array[String] = []
	for id: String in ENCHANT_DEFS.keys():
		if ENCHANT_RANDOM_EXCLUDE.has(id):
			continue
		out.append(id)
	return out


## 这张卡**正文里提到**的机制词条（按 `MECH_KEYWORDS` 顺序，去重）。
## 为什么按正文命中、而不是按数据挂载：这些名字没有持久状态（见 `MECH_KEYWORDS` 的说明），
## 但卡面写着它，玩家就得能查到解释 —— 商店 / 奖励卡 / 完整卡组的浮窗都读这里。
func mech_keywords() -> Array[String]:
	var out: Array[String] = []
	for k: String in MECH_KEYWORDS:
		if effect_text.contains(k) and not out.has(k):
			out.append(k)
	return out


## 卡面上要追加的那一行字段提示（引擎在卡被赋予新字段后会自动补上 ——
## 因为它改的就是 `affixes` 这个数组）。
func affix_line() -> String:
	var parts: Array[String] = []
	for a in affixes:
		parts.append(affix_label(a))
	return "　".join(parts)


## **战场卡面**要写的那一行字段（`affix_line()` 的战场版，R118）：
## 滤掉「上场之后已经不再有用」的字段（`affix_on_board()` 为 false 的那些）。
## ⚠️ 与 `affix_line()` 是两个口、刻意不合并：手牌 / 图鉴 / 牌库正需要完整的那一行。
func field_affix_line() -> String:
	var parts: Array[String] = []
	for a in affixes:
		if not affix_on_board(a):
			continue
		parts.append(affix_label(a))
	return "　".join(parts)


## 战场单位「此刻生效的字段」—— 与卡面 `affixes` 的差别：
## ① 上场之后已经不起作用的字段根本不进来（R118：交换 / 幻影，见 `affix_on_board()`）——
##    它的消费者是**战场徽标**与**悬停列表**，两处都在讲「这个单位此刻有什么」；
## ② 疾行看**场上剩余行动轮数**（`acts_left`）—— **不要求卡面自带这个字段**（R135 改）：
##    判据是「此刻还能不能多打一轮」，因为双动还有两个**不写在卡面上**的来源；
## ③ 护盾用掉了就不显示（`shield` 传 false）。
func active_affixes(acts_left: int, shield: bool) -> Array[String]:
	var out: Array[String] = []
	for a in affixes:
		if not affix_on_board(a):
			continue    # R118：交换 / 幻影 —— 上场后已无作用，不进战场徽标
		if a == "护盾" and not shield:
			continue    # 护盾已用掉 → 不再显示
		if a == "疾行":
			continue    # 疾行不在这趟里判，见下面（判据是 actions 而不是 affixes）
		out.append(a)
	# 疾行（R135 改判据）：从「**卡面有没有这个字段**」改成「**此刻还能不能多打一轮**」。
	# 原因：双动有两个**不写在卡面上**的来源 —— 效果卡「哈气」（所属阵营整方生效）
	# 与场上的赫利俄斯（只给量产型俄倪厄）。按卡面判的话，这两类单位身上
	# **一个徽标都没有**，玩家看不出「它这回合能打两次」。
	# 而「能打两次」正是**看卡面看不出来的隐藏状态**（与冰封 / 护盾同性质），必须常驻可见。
	# ⚠️ R322（用户口径）：**卡面自带的疾行要一直显示**。
	#    原来一律按 `acts_left > 1` 判 —— 鸭子队长动过一次徽标就没了、下回合才回来，
	#    等于把「它天生双动」这条卡面信息藏了一半（玩家以为它和普通单位一样）。
	#    现在分两种来源：
	#      · 卡面自带（`actions >= 2`，过载改造后也算）→ **常驻**；
	#      · 后来才获得的临时双动（哈气 / 场上的赫利俄斯）→ 仍按剩余轮数，用掉就收，
	#        否则会显示「疾行」却打不出第二下，那才是真误导（R135 的原意）。
	# ⚠️ 「常驻」的判据只能是 `actions >= 2`（卡面持久属性），**不能**看 affixes 里有没有
	#    「疾行」—— `add_affix("疾行")` 也会把它塞进 affixes，那样「后天获得的临时双动」
	#    就会被误判成常驻（本行第一版就这么错了，被 R322 断言抓出来）。
	if acts_left > 1 or actions >= 2:
		out.append("疾行")
	return out
