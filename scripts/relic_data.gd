class_name RelicData
extends RefCounted
## 道具数据 —— 与 CardData 同风格，从 relics.json 读取。
##
## kind 分类（生效时机，仅描述性，不再决定颜色）：
##   即时  获得时当场生效一次（可能有后续选择，见 needs_pick）；
##   战斗  战斗内持续/触发生效（引擎每场战斗读取）；
##   持续  战斗外持续生效（地图/事件层结算）。
##
## source 分类（获得途径 → 决定徽章颜色）：
##   初始  第一层起点三选一 → 白
##   奖励  精英 / Boss 掉落 → 黄
##   事件  事件获取 → 紫
##   二层  第二层起点三选一 → 青
##   角色  选定角色时发放 → 绿
##
## tier 分类（R289 奖励道具二级分档；只对 source == 奖励 有意义）：
##   一般  默认档（R391 起 15 件；剧情锁定的竖琴 / 骑士剑未解锁时各少一件）；
##   传奇  稀有档（R813 起 4 件：储物箱 6044 / lucky 7 6045 / 采集刀 6050 /
##         鸭嘴 6006），**只靠 legendary_chance 判定命中才出**。
##         R813：**水晶骰子 6040 由传奇降为一般**（店长口径「骰子降为普通道具」）。
##         它是「改地图 + 加费」的功能型道具，强度靠玩法而不是数值，放在传奇档太贵。
## ⚠️ 确切件数以 test_engine 的「奖励分档」断言为准，改动档位时同步改那边。
## ⚠️ 分档**直接决定掉落结构**，不是「只影响展示」——
##   `RunState.roll_reward_relic()` 先按 `legendary_chance()`（每层 5%，大宝箱 ×2、
##   Boss ×3）摇一次档位：命中才从传奇池取，否则从一般池取。
##   所以**传奇档的实际掉率远低于一般档**（第一层约 5% vs 95%），
##   把一件道具从传奇改到一般 = 让它进入那 95% 的主通道。
##   按档取池见 RelicRepo.reward_ids(tier)。

const KIND_INSTANT := "即时"
const KIND_BATTLE := "战斗"
const KIND_PASSIVE := "持续"

const SRC_INITIAL := "初始"
const SRC_REWARD := "奖励"
const SRC_EVENT := "事件"
const SRC_LAYER2 := "二层"
const SRC_CLASS := "角色"

const TIER_NORMAL := "一般"
const TIER_LEGENDARY := "传奇"
const RELIC_TIERS := [TIER_NORMAL, TIER_LEGENDARY]

var id := 0
var relic_name := ""
var kind := KIND_INSTANT
var source := SRC_INITIAL
var tier := TIER_NORMAL
var desc := ""
## **是否默认锁在随机池外**（R346 剧情解锁系统）。
##   * `false`（缺省）= 老行为：一直在奖励池里；
##   * `true` = 必须先在故事界面解锁（`ProfileData.is_relic_unlocked`）才进奖励池。
## ⚠️ 只影响**奖励池**（`RelicRepo.reward_ids()`）：初始池 / 二层池 / 事件池 / 角色赠品
##    是显式 id 列表，不走随机，锁定标记对它们没有意义。
var locked := false
## R476（用户报「初始事件惊奇盒子不能关联到卡片惊奇盒子」）：
## **这件道具会往卡组里加的那张卡**的 id（-1 = 不加卡）。
## 以前这层关系只活在 `RunState.gain_relic()` 的 match 分支里 + desc 的一句中文，
## 数据上没有引用 → 界面（起点浮窗 / 道具浮窗）没法把「道具」和「卡牌」连起来给玩家看。
## 现在以 relics.json 的 `card` 字段为准，`RunState` 发卡也读它（见 `_grant_linked_card`）。
## 消费方 = 起点事件浮窗 / 提及浮窗（`Mention.draw_tip`）/ 引擎回归断言。
var card_id := -1


static func normalize_tier(raw: String) -> String:
	## 非法 / 缺失的 tier 一律回落「一般」（旧数据、手写漏字段都安全）。
	return raw if RELIC_TIERS.has(raw) else TIER_NORMAL


static func from_dict(d: Dictionary) -> RelicData:
	var r := RelicData.new()
	r.id = int(d.get("id", 0))
	r.relic_name = GameI18n.relic_name(r.id, str(d.get("name", "")))
	r.kind = str(d.get("kind", KIND_INSTANT))
	r.source = str(d.get("source", SRC_INITIAL))
	r.tier = normalize_tier(str(d.get("tier", TIER_NORMAL)))
	r.desc = GameI18n.relic_desc(r.id, str(d.get("desc", "")))
	# R346：剧情解锁标记（缺省 false = 老数据不用改，一直在奖励池里）
	r.locked = bool(d.get("locked", false))
	# R476：关联卡牌（缺省 -1 = 这件道具不加卡）。字段缺失一律回落，旧数据安全。
	r.card_id = int(d.get("card", -1))
	return r


func granted_card() -> int:
	## R476：这件道具会加进卡组的那张卡（-1 = 不加卡）。
	## ⚠️ 唯一口 —— 界面要展示「获得卡牌」、`RunState` 要真发卡，都走这里；
	##    不要再在别处按道具 id 硬写一遍映射（那是本次缺陷的成因）。
	return card_id if card_id > 0 else -1


func needs_pick() -> bool:
	## 即时类道具中需要玩家再选卡的（源数之力 / 失忆药水 / 鸭血）。
	return id in [6002, 6004, 6024]


func source_color() -> Color:
	## 按获得途径着色：初始白 / 奖励黄 / 事件紫 / 二层青 / 角色绿。
	match source:
		SRC_REWARD:
			return Color("e0b23c")   # 黄（奖励）
		SRC_EVENT:
			return Color("a44ad0")   # 紫（事件）
		SRC_LAYER2:
			return Color("3fc7d4")   # 青（二层起始）
		SRC_INITIAL:
			return Color("f4f6fa")   # 白（初始）
		SRC_CLASS:
			return Color("4caf50")   # 绿（角色赠品）
	return Color.GRAY


func source_label() -> String:
	return GameI18n.ui("shared", "RELIC_SOURCE_LABEL", "%s道具") % GameI18n.source(source)


func is_initial() -> bool:
	return source == SRC_INITIAL


func is_legendary() -> bool:
	return tier == TIER_LEGENDARY


func tier_label() -> String:
	return GameI18n.ui("shared", "RELIC_TIER_LABEL", "%s道具") % GameI18n.source(tier)


func tier_color() -> Color:
	## 分档色：一般 = 中性灰（不抢来源色），传奇 = 橙金（徽章上要一眼看出来）。
	match tier:
		TIER_LEGENDARY:
			return Color("e8933a")
	return Color("9aa0a6")


## 名字色（R343，用户口径「传奇道具的名字颜色要和普通道具区分开」）。
##
## 传奇 = 金橙，普通道具**原样返回调用方给的正文色**（不抢眼、也不改现有观感）。
## 名字会画在两种底上，所以分两档：
##   · 浅底（羊皮纸 / 米白，正文是深墨 `#1a1c22` 那一类）→ 用**暗金**（亮金压米白会糊成一团）；
##   · 深底（墨蓝夜色，正文是米白 `#f2e6c8` 那一类）→ 用**亮金**。
## 判据 = 调用方原本的正文色 `base` 的亮度：亮 → 说明字是浅色的，底就是深的。
## 消费方 = 奖励列表 / 奖励详情 / 道具图鉴（列表 + 浮层）/ 地图道具栏 / 起点三选一 /
##          幕间提示 / 战斗道具栏 / 战斗道具面板 / 记录页 / 提及浮窗。
const NAME_LEGENDARY_ON_LIGHT := Color("a85a10")   # 浅底上的暗琥珀金（对 #efece4 ≈ 4.3:1）
const NAME_LEGENDARY_ON_DARK := Color("f2bb45")    # 深底上的亮金


func name_color(base: Color) -> Color:
	if not is_legendary():
		return base
	return NAME_LEGENDARY_ON_DARK if base.get_luminance() > 0.45 \
			else NAME_LEGENDARY_ON_LIGHT


func badge_color() -> Color:
	## 玩家看到的徽章色**唯一口**：传奇一律橙金（盖过来源色），其余沿用来源色。
	## 消费方 = 奖励悬浮窗 / 道具图鉴（浮层 + 列表）/ 提及浮窗 / 地图道具面板 / 记录页。
	return tier_color() if is_legendary() else source_color()


func tag_line() -> String:
	## 道具标签**唯一口**：来源 · 生效时机（奖励道具再追加档位）。
	## 消费方 = 奖励悬浮窗 / 道具图鉴 / 提及浮窗 / 地图道具面板 共 6 处。
	var base := "%s · %s" % [source_label(), GameI18n.source(kind)]
	if source == SRC_REWARD:
		return "%s · %s" % [base, GameI18n.source(tier)]
	return base


func desc_display() -> String:
	## R946：道具正文的**显示层唯一口** —— 把会随局内状态变的数字换成当前值
	## （空故事书 6089：「造成 0 伤害」→ 当前页数；见 `RunState.relic_desc_live()`）。
	## 数据层 `desc` 与 i18n 译文的原串必须保持不动，所以**不能**在这里改 `desc` 本身。
	## ⚠️ 界面印道具正文一律走这里（战斗悬停 / 战斗道具面板 / 地图悬停 + 面板 /
	##    奖励页 / 起始三选一 / 提及浮窗 / 幕间浮窗），别再直接 `rel.desc`。
	return RunState.relic_desc_live(id, desc)
