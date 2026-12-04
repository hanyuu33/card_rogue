class_name Placement
extends RefCounted

## 重甲战车（8058）：状态条要按层数显示「受伤 -N」—— 与 `GameEngine.HEAVY_TANK_ID` 同值。
## 写成本地常量而不是引 GameEngine，是因为两边互相 import 会形成循环依赖。
const HEAVY_TANK_CARD_ID := 8058
## 战场某格上的一张卡（对应 Python 版 field.Placement）。

var card: CardData
var tapped: bool = false      # True = 横置（本回合已无行动权）
var moved: bool = false       # 本回合已移动（移动后未攻击仍保留攻击权）
## **本回合是否真的挪过格子**（`move()` 成功才置 true，回合开始复位）。
## 原本与 `moved` 分开记，是为了「陷阱对原地不动的敌人也照踩」那条判定（R238）。
## ⚠️ R503 起**没有任何读取方**：陷阱体系移除后用途一并消失，字段与写入保留只为旧存档认得这个键。
var did_move: bool = false
var health: int = 0           # 当前生命
var owner: String = "self"    # "self" / "opponent"（按卡算，不按行算）
## R464：**入场序号**（本场战斗第几个落到台上，由 `FieldState.entry_counter` 递增发放）。
## 冰冻术士 1031 的战吼要「冰封敌方本场战斗第一个入场的单位」—— 「第一个」不能靠
## 棋盘字典的迭代顺序（Dictionary 顺序不可依赖，回放 / 续档都不稳），必须有个显式序号。
## 判据：**仍在场**的最小 `entry_seq` = 最早入场且还活着的那个。
var entry_seq: int = 0
# ---- 回合级状态效果（削弱/寒冰箭）----
var atk_debuff: int = 0       # 攻击力减值（正数 = 减多少）
var debuff_stage: int = 0     # 0 = 未生效（下回合才生效） 1 = 生效中（回合结束清除）
var frozen: bool = false      # 寒冰箭：下回合开始时不重置（横置的不再恢复、不能行动）
var atk_buff: int = 0         # 攻击力增益（鸭子之力等成长光环累计值，有上限）
var atk_growth: int = 0       # 关卡成长曲线修正（二层「低开高走」：可为负，随回合回升）
var acts_left: int = 1        # 本回合剩余行动轮数（鸭子队长 = 2：第一轮结束后立即新一轮）
## R462：**本回合已经发出去几轮行动**（疾行账本）。`acts_left` 只记「还剩几轮」，
## 中途被赋予疾行 / 哈气 / 狂暴时没法判断「这轮是白补的还是已经补过」——
## 有了这个账本，补行动一律按 `want - acts_total` 差额补，绝不重复发放。
var acts_total: int = 1       # R462：本回合已发放的行动轮数（唯一口 FieldState.grant_actions）
var battlecry_done: bool = false  # 战吼：是否已在「首个回合开始」结算过（每个单位只触发一次）
var ability_used: bool = false    # 主动发动（熊 8004「回春」）：在场只能发动一次（离场再上场算新单位）
var guarding: bool = false    # 森林守护：我方 HP 受伤时由它代为承受（同一单位不可重复获得）
## R663 森林守护（9037）追加的亡语：**这个单位**被破坏时抽一张卡。
## 单独一个字段而不是复用 AFFIX_DEATH —— 后者只是「它有个死亡效果」的通用标记，
## 具体内容各卡不同（生命循环 / 辅助刃 / 隐藏能源各认自己的 Placement 标记）。
var guard_last_word: bool = false
# ---- R856 鸭蛋投手 / 金鸭蛋（第一层普通困难「鸭蛋投手」）----
## 仅金鸭蛋 9285：**是否还挂在投手手上**（true = 还没扔出去，躺在投手正前方一格）。
## 扔蛋时置 false；蛋被破坏后由 `_golden_egg_death()` 在新蛋上重新置 true。
## 「投手持不持蛋」一律由它推出来（`GameEngine._golden_egg_of`），不另设布尔。
## ⚠️ **默认 true**：所有落地路径（关卡布阵 / 死亡重生 / 召唤）都走 `FieldState.place()`
##    → `Placement.new()`，默认值就是「刚到手」的语义。R856 实机抓过：默认 false 时
##    关卡一开局投手就进无蛋形态（速 3、每回合 +3 力），卡面那句「持有金鸭蛋」等于没写。
var egg_held: bool = true
## 仅鸭蛋投手 9284：**当前是不是无蛋形态**。引擎在蛋扔出 / 蛋死亡 / 自己回合开始
## 三处刷新（判据同 `_golden_egg_of`）。effective_speed 读它 → 移动 / AI 队列自然吃到 3 速。
var egg_less: bool = false
## 仅鸭蛋投手 9284：无蛋形态累计的力量成长（每个自己回合开始 +3，无上限）。
## 单开字段而不是复用 `end_atk` / `atk_growth`：那两个各有明确的回合钩子与卡面语义，
## 混用会让「到底谁在加攻」在日志里查不出来。effective_power 里加这一项。
var egg_fury: int = 0
## 仅鸭蛋投手 9284：**蛋碎了、还没重新摆过炮位**（R944 店长口径：随机换位只在
## **玩家回合开始**结算，不在蛋碎的瞬间）。蛋碎时置 true、`_egg_pitcher_relocate_tick()`
## 结算完清零。⚠️ 必须续档：漏存的话读档回来投手就永久留在被打碎的那一列了。
var egg_pending_relocate: bool = false

var last_hit_by: Vector2i = Vector2i(-1, -1)  # 击杀记功：最后一下是谁打的（鸭子骑士靠它 +2 攻击力）
var atk_buff_turn: int = 0    # 本回合攻击力加成（撕咬 9042：回合结束时由 end_turn 清除）
var ramp_atk: int = 0         # 潜影者 8009：每用一张牌 +1 的力量累计值（攻击或离场后清零）
## ⚠️ R503（暗影刺客陷阱体系移除）后，`rooted` / `trap_trig_turn` 已经没有施加者
## （冰霜陷阱 8012 / 暗影狩猎 9107 随批删除，写入点消失，字段保留只为旧档读得动）。
## ⚠️ 但 `poison_left` / `poison_dmg` 在 **R556（毒沼 8082）重新激活**：
##   施加唯一入口 `GameEngine._apply_poison`，伤害结算 `GameEngine._poison_tick`
##   （该单位所属方**回合结束**各结算一次，与旧剧毒陷阱的「回合开始」不同）。
## 中毒角标 / 状态条仍读这两个字段，值 > 0 即显示。
var rooted: int = 0           # 禁足：0 无 / 1 已挂待生效 / 2 生效中（本回合不能移动，仍可攻击）—— 曾由冰霜陷阱 8012 施加
var poison_left: int = 0      # 中毒剩余结算回合数（所属方回合结束各结算一次）—— R556 由毒沼 8082 施加
var poison_dmg: int = 0       # 中毒每跳伤害（取高，见 `_apply_poison`）—— R556 由毒沼 8082 施加
## ── R930「背击」命中后挂在**目标**身上的两条本回合减益 ──
##   * `atk_debuff_turn`  —— 卑劣佣兵 9291：本回合力量 -N（走 `effective_power()` 出口，裁到 0）；
##   * `speed_debuff_turn` —— 锁链行刑者 9292：本回合移动速度 -N（多层取相加）。
## ⚠️ 只活到**当前回合结束**：清零口在 `GameEngine.end_turn()`，而且是**双方所有单位**
##    一起清 —— 减益挂在敌人身上，若按「自己回合结束」清就要等两个回合，卡面那句
##    「本回合」会变成「两回合」。
var atk_debuff_turn: int = 0   # 本回合力量 -N（卑劣佣兵 9291 背击：2）
var speed_debuff_turn: int = 0

## R983 超级发条（6102）：**上场当回合**的移速加成（+N）。
## 走 `effective_speed()` = 移动路径 / AI 队列 / 界面绿格自动一致；
## 由 `_end_turn` 按归属方清零，所以只活「使用的回合」。
var spring_spd: int = 0
## R983 超级发条：本回合还有一轮「额外行动」没发 / 额外那轮已用掉、待眩晕。
## 发放点在 `GameEngine._consume_spring_extra()`（`_tap` 里最后一轮走完时）。
var spring_extra_pending: bool = false
var spring_stun_next: bool = false
## 夜刃 9293：本回合是否已经因背击拿到过「再行动一次」（一回合只发一次）。
## 复位口在 `FieldState.reset_units()`（自己回合开始）。
var backstab_extra_used: bool = false
## R663（店长 2026-11-13）：毒瓶与毒沼**统一口径**，共用 poison_left / poison_dmg，
## 结算统一在所属方回合结束（GameEngine._poison_tick）。曾短暂给毒瓶单开过
## trap_poison_* 账本，已撤除；老档若还带这两个键，apply_save 会自然忽略。
## **已受漩涡伤害的次数**（R557 漩涡 9186）：站在漩涡格上每结算一次 +1，
## 实际伤害 = 卡面 `field_vortex_dmg` + 本值（「后续受到的漩涡伤害 +1」）。
## 记在单位上（不写回卡面）→ 单位死亡/离场随 Placement 消失；离开漩涡格不清零，
## 「后续」再站上来仍按已累积的次数递增。结算见 `GameEngine._field_owner_tick`。
var vortex_stacks: int = 0
var trap_trig_turn: int = -1  # 「最近一次触发工事的全局半回合号」—— 曾由暗影狩猎 9107 记录
var end_atk: int = 0          # 回合结束成长（地狱猫 8019 / 鲜血堡垒 8020，R55）：按剩余费用永久累加的力量，无上限、不随回合结束清除
var fence_bonus_hp: int = 0   # 栅栏修复术 6021（R67）叠加累计的**额外生命**：**只在场上有效**，离场时由 _card_leaving_field 还原成原卡
var fence_bonus_traits: Array[String] = []   # 同上，叠加时**新加进**的特性名（卡面原本没有的那些）：离场时从交出的卡上去掉
# ---- 改造（升级 8027，R82）：机械之心的「+2 攻 / +8 血」----
# 同样是**只在场上有效**的加固：离场时由 _card_leaving_field 还原（不烤进 CardData，
# 否则被击破后那张加过血的卡会永久留在弃牌区、再抽到仍是强化版）。
# ⚠️ 加攻**不能**复用 atk_buff —— 那个被 GROW_CAP 封顶 4，且语义是「成长光环」；
# 改造要能无限叠（+2/+2/+2…），所以单开这个字段并直接进 effective_power。
var upgrade_atk: int = 0      # 改造累计加攻（无上限）
var upgrade_hp: int = 0       # 改造累计加血（含「素体被改造时额外 +1」那部分）
var upgrade_stacks: int = 0   # **改造层数**（R86）：被改造过几次
# 「改造生命层」（堡垒 8034，R274）：**已按层数烘进 `health` 的额外生命**。
# 用「目标值 vs 已结算值」的**差量法**重算（`GameEngine._refresh_stack_hp`）——
# 层数不管在哪里获得（手牌 / 牌库 / 场上），都汇到 `upgrade_stacks`，
# 这里只记「已经结算过多少」，保证重算幂等。
var stack_hp_applied: int = 0
var upgrade_range: int = 0   # 改造加攻程累计（R101，榴弹击手）：只在场上有效，离场由 _card_leaving_field 还原
## ⚠️ R275：重甲战车 8058 已移除「改造移速」（改成「每层改造受到的伤害 -1」），
## `upgrade_speed` 与 trait「改造移速」目前**没有卡在用**，机制保留给未来的卡。
var upgrade_speed: int = 0   # 改造加移速累计（原 R101 重甲战车）：只在场上有效，离场还原
## 「加厚装甲」（8044，R275）：**受到的伤害 -1 / 次**（每次施加累计 1 点）。
## 只记 Placement —— 与改造层数不同，它**不随身**（回手再上场就没了，卡面写明「只在场上有效」）。
## 结算在 `GameEngine._unit_damage_taken()`（单位受击减伤唯一口），下限同犀牛：至少仍受 1 点。
var dmg_reduce: int = 0
# 「侦察塔」（8032，trait「改造层数」）：**光环易伤**（R120 用户口径）——
# 它**攻击范围内**的敌人，受到**任何来源**的伤害都 +1 / 层改造。
# 判据 = trait「改造层数」+ `upgrade_stacks`，结算在
# `GameEngine._scout_aura_bonus()`（挂在 `_hit_unit` 开头 = 所有伤害路径的唯一口）。
# ⚠️ **不进 `effective_power()`**：塔自身 0 攻就是 0 攻、改造也不给它加攻
# （见 `GameEngine._upgrade_atk_gain`），它的改造收益全在**敌人身上**。
# 别的卡（树人 / 木栅栏…）改造后 `upgrade_stacks` 也会 +1，但没有这个 trait 就没有光环。
# 「堡垒」（8034，trait「改造生命层」）：**每层 +3 生命**（R87）——
# 加的血并进 `upgrade_hp`，于是离场还原走的是同一条路。
var first_hit_shield: bool = false   # 能量屏障（8033，R87）：**本场战斗中第一次受伤免掉**
## 「护甲」（R162，阿斯克勒庇厄斯 9141）：临时护盾，受到伤害时优先代替生命扣除；只记 Placement。
var armor: int = 0
var regen: int = 0           # 自我修复（8035，R87）：每回合结束回复的生命（离场还原）
## 「无限装甲」（8038，R89，trait「改造供能」）：**本回合是否已经供过能**。
## 记的是 `GameEngine.turn_total`（当初触发时的值），-1 = 还没触发过。
## ⚠️ 记在**这个单位实例**上而不是全局 → 换一张装甲上场就有一份额度，
## 且这张被打死离场后额度随之消失（新的那张重新算，符合「这张卡每回合一次」的字面）。
var upgrade_feed_turn: int = -1
## 「量产型谟涅摩叙涅」（8075，R341）：**这座工事本回合的炮击加成额度**。
## 记的是 `GameEngine.turn_total`（当初用掉额度时的值），-1 = 这回合还没用。
## ⚠️ 用户口径「各触发一次」→ 额度记在**每座工事自己身上**：
##    场上两座 = 一回合能触发两次（各自 +7、各自给抽到的卡减费）；
##    这座被打掉 / 回手后额度随之消失（新上场的那座重新算）。
var mass_mnemo_turn: int = -1
var sleep_left: int = 0       # 沉睡（恶魔鸭 9116）：还要睡几点（>0 = 本回合不行动）；自己的回合结束 -1，受伤也 -1（R122）
## 「眩晕」（R341，惊奇盒子 9179 被攻击时挂给攻击者）：>0 = 下个自己回合不能行动。
## 走的是与冰封 / 沉睡**同一条**「横置不重置」通道（见 FieldState.reset_units），
## 所以 move / attack / attack_hp / AI 队列全部自然被拦住；`cannot_act_next_turn()`
## 也认它（快速符文的「对不能行动的敌人加倍」照样吃）。到点自动清零，只挡一个回合。
var stun_left: int = 0
## R372 竖琴（6052）：「所有盟友 +2 力量」是**持续 buff** —— 只记在这个字段上，
## 由 `effective_power()` 并进攻击力，**绝不写回 `card.power`**。
## 为什么改成这样（用户口径「竖琴的效果是持续 buff 类，不论如何都只 +2」）：
## 原来是把 +2 烤进 `card.power`（卡面基础值），而 `state.place()` 用的是**共享的
## CardData 实例** —— 同一个单位回手 / 原卡再次上场时，卡上已经是 +2 的基数，
## 再吃一次就变成 +4。改成字段+出口之后：
##   * 赋值而不是累加 → 重复同步永远还是 2；
##   * 卡本体不被污染 → 同一张卡反复上场，每次也只 +2；
##   * 离场即随 Placement 消失（离场再上场重新拿 2，不会越滚越大）。
var harp_atk: int = 0
## R745 野性图腾（工具 7008）：「使用后本场所有己方盟友 +2 力量」—— 与竖琴**同一套**
## 持续 buff 写法（字段 + `effective_power()` 出口，绝不写回 `card.power`）。
## 与竖琴唯一的差别是生效判据：竖琴看「现在是否持有道具」，图腾看「本场是否已经用过」
## —— 工具用掉就从工具栏移除，按「持有」判会当场失效。赋值而不是累加，用两次还是 +2。
var totem_atk: int = 0
## R792 道具给的**额外生命**（板甲 6070 +6 / 墙砖 6072 +4）—— 与 `fence_bonus_hp` 同构：
## 已经并进 `p.card.health` 与 `p.health`（血条 / 上限 / 重组都能直接读到），
## 只在这里记「有多少是道具给的」，离场由 `_card_leaving_field()` 减回去。
## ⚠️ 单独开字段而不是复用 `fence_bonus_hp`：那条徽标写的是「栅栏加固」，
##    共用会让玩家看到一件道具加成被标成另一件。
var relic_bonus_hp: int = 0
## R792 板甲（6070）：移动速度**上限**（0 = 不设限）。「变为 1」走 `effective_speed()`
## 出口 —— 移动、AI 队列、界面全部自动读到，不必在 `_move_bfs` 里另写分支。
## 取 `mini` 而不是硬赋值：本来就不动（0 速）的工事不该被板甲**加**成 1 速。
var speed_cap: int = 0
## R805 蜂蜜（6079）：友方盟友的移速加成 —— 与竖琴 6052 同构，只写这个字段，
## 由 `effective_speed()` 唯一出口读；单位离场字段随之消失（不烤进共享 CardData）。
## ⚠️ 判据在 `_relic_on_enter_buffs()` 里：`owner == SIDE_SELF and kind == "盟友"` ——
##    工事是 0 速建筑，被 +1 的话栅栏会自己走起来。
var honey_spd: int = 0
## R860 兵（6071）：本场第三个盟友可以行动两次。读在 `FieldState.unit_actions()` ——
## 与疾行 / 哈气 / 赫利俄斯同一条「取最大」通道，落地与回合重置自动一致。
## 「第几个」由引擎计数判定（`_pawn_ally_used == PAWN_AT`），这里只标记已授予。
var pawn_ally_twice: bool = false
## R761 诗（6069，吟游诗人初始道具）：「**其他职业**的盟友 +2 力量」——
## 与竖琴 / 野性图腾**逐字同构**的持续 buff（赋值不累加、绝不写回 `card.power`）。
## 与竖琴唯一的差别是判据：只看「这张盟友不是吟游诗人自己的」（杜鹃不算）。
var poem_atk: int = 0
## R793 圣剑（6075）：**每场战斗第一个盟友** +10 力量 —— 与竖琴 / 诗 / 骑士剑
## 逐字同构的持续 buff（字段 + `effective_power()` 出口，绝不写回 `card.power`）。
## 「第一个」由引擎判断（`_master_sword_first_ally_done`），这里只负责「在场上就生效」。
## ⚠️ 与 `sword_atk`（骑士剑 6053）分开：两件道具可同时持有，共用字段会互相覆盖。
var master_sword_atk: int = 0
## R797 龟壳（6078）：「**上一个自己的回合**有没有攻击过」。
## 置位只在 `attack()` / `attack_hp()`（普攻的两个结算口），复位只在
## `FieldState.reset_units()`（自己的回合开始）—— 于是**敌方回合**里读到的就是这个单位
## 「上回合打没打过」，正是龟壳的判据窗口。别用 `tapped` 代替：横置会被眩晕 / 冰冻 /
## 沉睡复用，那是「不能行动」不是「没攻击」。
var attacked_prev_turn: bool = false
## R383 骑士剑（6053）：「己方所有盟友 +1 力量」（R634 起）与竖琴是**同一套持续 buff 写法** ——
## 只记这个字段、由 `effective_power()` 并进攻击力，**绝不写回 `card.power`**。
## 触发条件由引擎记（本场第一次击杀），这里只管「在场上就生效」：
##   * 赋值而不是累加 → 重复同步永远还是 2，不会因为多次击杀变成 +4；
##   * 离场即随 Placement 消失，重新上场时由 `place()` / `_sync_knight_sword()` 重新给。
var sword_atk: int = 0
## 铸造倒计时（量产型赫卡同克瑞斯 9133，R149）：还剩几个**我方回合**就会「破坏自身、
## 在原地立起一座钢铁要塞」。0 = 不带这个倒计时。
## ⚠️ 递减口只有一处（`GameEngine._fuse_tick`，我方回合结束），且**不是死亡** ——
##    被提前打掉时 `fuse_left` 随单位一起消失，什么都不会留下。
var fuse_left: int = 0
## 「锻造」（赫菲斯托斯 9135，R150，第二层 Boss）：
##   * `forge_period` —— 连续**几个我方回合**没能亲手击杀就会成长（上场时由
##     `place()` 按 trait「锻造」**唯一初始化**，0 = 不带这个机制）；
##   * `forge_idle` —— 已经空转了几个我方回合（亲手击杀即清零）；
##   * `forge_range` —— 已累计的**攻击距离**加成（每满 period 一次 +1）。
## ⚠️ 同 R111 暗影领主 / R149 铸造：只记在 Placement、**绝不烤进 CardData** ——
##    关卡敌方单位用的是卡库共享实例（battle_scene 直接 `repo.get_card`），
##    直接改 `card.attack_range` 会把加成写进卡库、跨局泄漏。
##    力量那一半走 `atk_buff`（与鸭子骑士同口径：永久累计、无上限），所以这里只存射程。
var forge_period: int = 0
var forge_idle: int = 0
var forge_range: int = 0
## 「暗影领主」（鸭之暗面 9124，R111）：每个**存活的鸭子暗杀者**给它 +3 力 +1 速。
## ⚠️ 只记在 Placement 上、**绝不烤进 CardData** —— 敌方关卡单位用的是卡库共享实例，
## 直接改 card 会把加成写进卡库、跨局泄漏（R111 特意不走 R101 那条 `p.card.move_speed +=` 的路）。
## 因此无需 `_card_leaving_field` 还原：单位一离场，这两个字段随之消失。
var dark_lord_atk: int = 0     # +3 × 存活暗杀者数（进 effective_power）
## R271 谟涅摩叙涅 8072：场上**每张**本卡的改造层数之和 → 敌方单位力量 -N。
## 与 dark_lord_atk 同范式：只写 Placement、不碰 card，由 `_refresh_mnemosyne()` 重算。
var mnemo_down: int = 0
var dark_lord_speed: int = 0   # +1 × 存活暗杀者数（进 effective_speed）
# ---- R525 叛逃机械（第二层 Boss）----
# 三只机械的「同伴阵亡」成长线都只记在 Placement 上（**不烤进 CardData** —— 关卡里
# `repo.get_card()` 给的是**卡库共享实例**，就地改会跨战斗泄漏）。
var defector_range: int = 0    # 安西-β 9238：同伴阵亡 → 攻程 +1（只加一次，不可叠加）
var defector_speed: int = 0    # 同上：移速 +1
var defector_hunt: bool = false     # 塔基尼-γ 9239：已获得「猎杀」（每个己方回合开始开一枪）
var wanted_dimension: bool = false  # 通缉令 9240：被标记「次元」——离场即消失、不进弃牌区
## 「赫卡同克瑞斯」（9136，R152）：场上**只有它一个**己方单位时的孤军 buff —— 力量 +2、
## 受到的攻击伤害减半（减伤那一半在引擎 `_unit_damage_taken` 实时判定，不进本类）。
## 力量由 `GameEngine._refresh_hecaton()` 在「开局/召唤/击破/回合开始」五处实时重算写值，
## 与暗影领主同范式（只记 Placement、**绝不烤进 CardData**，敌方单位用的是卡库共享实例）。
var hecaton_atk: int = 0       # 孤军成立时 = HECATON_ATK_BUFF(2)，否则 0（进 effective_power）
	## 「行动力成长」（R161，赫尔墨斯 9140）：每过 ACTION_GROWTH_PERIOD 个回合，
	## 该单位本回合行动次数 +1（只记 Placement，不写回 CardData）。
var action_growth_extra: int = 0   # 已累计的额外行动轮数
var action_growth_turns: int = 0   # 距离下次成长还剩几个回合
## R780 赫尔墨斯（9140）：「每回合最多受到 20 点伤害」。
## `turn_dmg_taken` = 本回合**已实际扣掉的血**（护甲吸收 / 被免掉的不计）；
## `turn_dmg_key` = 记账时的 `GameEngine.turn_number`（整轮口径：只有我方回合开始才 +1）。
## 换回合后 key 失配 → `GameEngine._cap_turn_damage()` 自动从 0 重算，
## 所以**不需要在回合开始扫全场清零**（漏扫一只就是静默错账）。
## 只记 Placement、**绝不烤进 CardData**：敌方关卡单位用的是卡库共享实例。
var turn_dmg_taken: int = 0
var turn_dmg_key: int = -1
## 「百眼动员」（量产型阿尔戈斯 9142，R174）：被它召唤出来的量产型俄倪厄移速 +1。
## ⚠️ 同暗影领主：只记在 Placement、**绝不烤进 CardData** —— 敌方关卡单位用的是卡库
## 共享实例，直接改 card.move_speed 会把加成写进卡库、跨局泄漏。单位一离场字段随之消失，
## 因此无需 `_card_leaving_field` 还原。
var summon_haste: int = 0          # 阿尔戈斯召唤加成（进 effective_speed）
## R936「重锤」（重锤守卫 9295）：**每次攻击后力量 -1** 的累计值（正数 = 减多少），
## 由 `effective_power()` 减去。与「惧光 / 暗影领主」同范式：只记 Placement、
## **绝不写回 CardData**（敌方关卡单位是卡库共享实例，写回去会跨局泄漏）。
## 与 `atk_debuff`（有生效回合、回合结束清）不同：这个是**永久**累积，续档必须带上。
var hammer_loss: int = 0
## R939：喷气机甲（9296）**不再减力量**，改成「攻击后自损 15 点生命」——
## 伤害直接落在 `health` 上，不需要记账字段；原 `jet_loss` 整条移除
##（旧存档里残留的键在 `apply_save()` 里会被忽略，不会报错）。
## 「惧光」（夜鸭 9027，R270 起，R324 改显示名）：**奇数回合**移速 / 攻击距离各 -1
## 且力量**临时减半**（0 = 不生效，1 = 生效）。
## 与暗影领主同范式：只记 Placement、**绝不烤进 CardData**（敌方关卡单位是卡库共享实例），
## 由 `GameEngine._refresh_night_owl()` 在回合开始时按 `turn_number` 的奇偶重算。
var night_owl_weak: int = 0
## 「生命循环」（9150，R227，森林精魄稀有技能）：
##   * `life_cycle` —— 这个单位被本卡点过（死亡时要「加一张随机盟友卡到手卡」）；
##   * `life_cycle_added` —— 本卡实际**新加**的字段（次元 / 死亡）。离场（重启 / 回收 /
##     返修）时由 `_card_leaving_field` **逐个摘掉**，于是回手的那张卡还是原样 ——
##     否则下次上场会带着一个不会触发的「死亡」标记（效果未生效却写在卡面上）。
## ⚠️ 不用 `has_affix("死亡")` 判效果：「死亡」字段是通用标记，幼龙 / 腐化尸鬼 / 捕兽大师
##    等卡也带它，各有各的死亡（按卡 id 结算）—— 认字段会串戏。
var life_cycle: bool = false
var life_cycle_added: Array[String] = []
## 「辅助刃」（9164，R291，机械之心普通技能）：
##   * `blade_gift` —— 这个单位被辅助刃点过（被破坏时要「把一张辅助刃加入手卡」）；
##   * `blade_added` —— 本卡实际**新加**的字段（「死亡」）。离场（重启 / 回收 / 返修 /
##     被击破进弃牌区）时由 `_card_leaving_field` **逐个摘掉** —— 与生命循环同口径，
##     否则那张卡再上场会带着一个不会触发的「死亡」标记。
## ⚠️ 判据只认这个标记，**不认** `has_affix("死亡")` —— 「死亡」是通用字段，
##    幼龙 / 腐化尸鬼 / 捕兽大师等各有各的死亡（按卡 id 结算），认字段会串戏。
var blade_gift: bool = false
var blade_added: Array[String] = []
## 「隐藏能源」（8078，R331，机械之心 3 费稀有效果）：
##   * `hidden_energy` —— 这个单位被本卡挂过「死亡」（被破坏时要「对距离 1 的随机一个敌人 8 伤」）；
##   * `hidden_energy_added` —— 本卡实际**新加**的字段（「死亡」）。离场（重启 / 回收 / 返修 /
##     被击破进弃牌区）时由 `_card_leaving_field` **逐个摘掉** —— 与生命循环 / 辅助刃同口径，
##     否则那张卡再上场会带着一个不会触发的「死亡」标记。
## ⚠️ 判据只认这两个标记，**不认** `has_affix("死亡")` —— 「死亡」是通用字段，认字段会串戏。
var hidden_energy: bool = false
var hidden_energy_added: Array[String] = []
## 「启示者」（9200，R356，第三层 Boss）：当前阶段，**1~3**（0 = 不是阶段 Boss）。
## ⚠️ 阶段**绝不烤进 CardData**（敌方关卡单位用的是卡库共享实例，改 trait / 数值会跨局泄漏），
##    三阶段的差异全部由引擎按这个字段实时判定：
##      * 阶段 1 → 每个（敌方）回合力量 +1；
##      * 阶段 2 → 践踏 + 受到的**技能**伤害减半（`GameEngine._unit_damage_taken`）；
##      * 阶段 3 → 移速 0（`effective_speed()`）+ 接通的友方单位代它承受一半伤害（`_hit_unit`）。
##    卡面上的「自身效果」也要跟着阶段变，所以信息栏 / 徽标都读这里。
var boss_phase: int = 0
## R954 启示者阶段 2「电磁屏障」：**每回合受到的第一次伤害无效**。
## 记的是「这个额度已经被用掉的轮次号」（-1 = 当回合还没用掉）。
## ⚠️ 用**轮次钥匙**而不是「每回合开始扫全场重置」：判据 `!= turn_number`
##    本身就等价于「本回合还没挨过」，漏扫 / 读档都不会静默失效
##    （与 `harpoon_turn` / 赫尔墨斯 `turn_dmg_key` 同一个范式）。
##    `turn_number` 只在我方回合开始 +1，所以**整轮只有一次额度**：我方回合
##    用掉之后，同一个敌方回合里的伤害也不会再被挡。
var revelator_shield_turn: int = -1
## 「哈气」（效果卡 9024，R479）：这个单位被哈气选中过 → **永久**每回合行动两次。
## 原口径（R449）是「该方第 3 个回合起**整方**双动」的纯光环；R479 改成
## 「第 3 / 5 / 7 个回合各挑**一个**生命最高且还没双动的单位」，所以必须逐单位记。
## ⚠️ 同暗影领主：只记 Placement、**绝不烤进 CardData**（敌方关卡单位是卡库共享实例，
##    写 `card.actions` 会跨局泄漏）。于是「原本就能行动两次的单位不会被选中」这条
##    只能靠 `FieldState.unit_actions` 读本字段来判断。
var haste_double: bool = false
## R952b 哈气（9024）：这次双动还剩几个「自己回合」的有效期（0 = 不是哈气给的）。
##   授予时 = 1；下一个自己回合开始时由 `FieldState.haste_expire_tick()` 递减到 0，
##   同时把 `haste_double` 清掉。巴兰-α / 狂暴给的是永久双动，这里始终 0，不会被误清。
var haste_round: int = 0
## R810 海妖鱼叉（6083）：**本回合**这个敌人已经挨了几次伤害（道具的 3 次 → 4 点就看它）。
## `harpoon_turn` = 记账那次的 `GameEngine.turn_number`（整轮口径：只有我方回合开始才 +1）。
## 换回合后钥匙失配 → `GameEngine._harpoon_tick()` 自动从 0 重算，所以**不需要**在回合开始
## 扫全场清零（漏扫一只就是静默错账，与赫尔墨斯 `turn_dmg_key` 同一范式）。
## 只记 Placement、**绝不烤进 CardData**：敌方关卡单位用的是卡库共享实例。
var harpoon_hits: int = 0
var harpoon_turn: int = -1

func effective_power() -> int:
	## 实际攻击力：卡面力量 + 生效中的增益 + 关卡成长修正 - 生效中的削弱，最低 0。
	##
	## ⚠️ R120：这里**不再**加「改造层数」。侦察塔（8032，trait「改造层数」）的改造收益
	## 从「加自己的攻击力」纠正为**光环易伤** —— 「攻击范围内的敌人受到的伤害 +1 / 层」，
	## 由 `GameEngine._scout_aura_bonus()` 加在**敌人身上**（用户原话：是敌人**受到**的伤害
	## +1，不是这张卡攻击时 +1）。于是塔自身 0 攻就是 0 攻，定位 = 标记一片区域的增伤辅助。
	var debuff := atk_debuff if debuff_stage == 1 else 0
	var total := maxi(0, card.power + atk_buff + atk_buff_turn + atk_growth + ramp_atk
			+ end_atk + upgrade_atk + dark_lord_atk + hecaton_atk + harp_atk + sword_atk
			+ totem_atk + poem_atk + master_sword_atk + egg_fury
			- debuff - mnemo_down - hammer_loss)
	# R324「惧光」：夜鸭奇数回合**力量临时减半**，只作用在这个出口 ——
	# 上面每一项（atk_buff / atk_growth / ramp_atk / upgrade_atk / dark_lord_atk …）
	# 都是「永久」或「本回合」的真实加成，**一个字段都不改**，所以：
	#   · 偶数回合自动回到原值，夜行（永久 +1/回合）累计的攻不会被吃掉；
	#   · 卡面 / 徽标 / 攻击结算全部读这个口，不会出现「显示减半、打出来是原值」。
	# 去尾口径与 `_spell_dmg_pct` 一致（整数除法向零截断，正数即 floor）：5 → 2。
	if night_owl_weak > 0:
		total = total / 2
	# R930 卑劣佣兵 9291 背击，R933 店长改为**定值扣减**：「使目标本回合力量 -2」。
	# 与惧光同款 —— 只作用在这个出口，不改任何字段，所以减益到期后数值自动回到原样。
	# 与「减半」的差别：高攻目标不再按比例掉（6 → 4，而不是 3），低攻目标也不会被
	# 压到负数 —— 与函数头一致，最低裁到 0。
	if atk_debuff_turn > 0:
		total = maxi(0, total - atk_debuff_turn)
	return total


func effective_speed() -> int:
	## 实际移动速度（R111）：卡面移速 + 场上加成（鸭之暗面的暗影领主）- 惧光（夜鸭奇数回合）。最低 0。
	## 与 effective_power 对称：**不写回 card**，所以 `_move_bfs` / AI 都要读这个口。
	if card == null:
		return 0
	# 启示者第三阶段（R356）：「移动速度变为 0」。走这个出口 = 移动 / AI 队列全部
	# 自然读到 0，不必在 `_move_bfs` 里另写一条分支。
	if boss_phase >= 3:
		return 0
	var sp := card.move_speed + dark_lord_speed + summon_haste + defector_speed + honey_spd - night_owl_weak
	# R930 锁链行刑者 9292 背击：「使目标本回合移动速度 -1」。走这个出口 = 移动路径 /
	# AI 队列 / 界面绿格自动一致，不必在 `_move_bfs` 里另写分支。
	sp -= speed_debuff_turn
	# R983 超级发条（6102）：「使用的回合移动速度 +1」。与背击 -1 同一条出口；
	# 写在 `speed_cap` 之前 —— 板甲那种「变为 1」的上限仍该盖得住它。
	sp += spring_spd
	# R936 重锤守卫 9295：「生命低于一半时，移动速度 +1」—— 走这个出口 = 移动路径 /
	# AI 队列 / 界面绿格自动一致，不必在 `_move_bfs` 另开分支。判据用 `card.health`
	# （卡面最大生命），**严格小于一半**：80 血 → 39 及以下才 +1，40 不算。
	# 放在 `speed_cap`（板甲「变为 1」上限）之前，封顶仍然盖得住它。
	if card.traits.has(GameEngine.HAMMER_GUARD_TRAIT) and health * 2 < card.health:
		sp += GameEngine.HAMMER_HURT_SPEED
	# R371：启示者阶段 2 起「移动速度 -1」（阶段 3 上面那行已经直接归零）。
	# 走这个出口 = 移动 / AI 队列全部自然读到，不必在 `_move_bfs` 里另写分支。
	if boss_phase >= 2:
		sp -= GameEngine.REVELATOR_SPEED_DOWN
	# R792 板甲（6070）：移速上限取 `mini` —— 「变为 1」只对本来更快的单位生效，
	# 原本 0 速（工事 / 不动单位）保持 0，不会反而被加成 1 速。
	if speed_cap > 0:
		sp = mini(sp, speed_cap)
	# R856 鸭蛋投手（9284）：**无蛋形态「移动速度变为 3」** —— 直接赋值，不叠加卡面那 1 速。
	# 走这个出口 = 移动路径 / AI 队列 / 界面绿格全部自动一致，不必在 `_move_bfs` 另开分支。
	# 放在 speed_cap 之后：板甲那种「变为 1」的封顶仍该盖住它（上限优先）。
	if egg_less and speed_cap <= 0:
		sp = GameEngine.EGG_PITCHER_EGGLESS_SPEED
	return maxi(0, sp)


func effective_range() -> int:
	## 实际攻击距离（R150）：卡面射程 + **只在场上有效**的加成（赫菲斯托斯的锻造成长）
	## - 惧光（夜鸭 9027 奇数回合 -1）。
	## R279：「改造攻程」（榴弹击手）的 +N **已经烤在这张卡的副本上**（`card.attack_range`），
	## 所以这里不再加 `upgrade_range`（加了会双计）。`upgrade_range` 只负责两件事：
	## ① 徽标显示 / ② 离场时 `_card_leaving_field` 按它减回去。
	## 与 `effective_power` / `effective_speed` 对称：**不写回 card**。
	## ⚠️ 引擎里凡是判断「够不够得着」的地方都要走这个口（或 `GameEngine.eff_range`），
	##    别再直接读 `card.attack_range` —— 那个不含场上加成。
	if card == null:
		return 0
	# R371：启示者阶段 3「攻击距离 +2」。与 effective_speed 同款 —— 走这个出口，
	# 于是 `attack_targets` 的够不够得着、AI 选目标、界面射程圈全部自动生效。
	var rev_rng := GameEngine.REVELATOR_RANGE_UP if boss_phase >= 3 else 0
	return maxi(0, card.attack_range + forge_range - night_owl_weak + rev_rng + defector_range)


## 【R106】这张卡**此刻已获得**的增益 / 减益，逐条列出（一条一个 Dictionary）。
##
## 键：`label`（正文）、`col`（颜色）、`kind`（"buff" / "debuff" / "info"）。
## 左侧信息栏按行显示、战场卡面顶部徽标另取 `status_badges()` —— 两处读的是同一份
## 字段，保证「栏里写了什么，卡面就有什么」，不会两边各算各的。
##
## 只列**此刻真的成立**的项：`atk_debuff` 未到生效回合（debuff_stage==0）不算，
## 满血（regen 等）该显示的还是显示 —— 它是「拥有」这个状态，不是「正在生效的数值」。
func cannot_act_next_turn() -> bool:
	## R313（快速符文 6043）：「下回合不能行动」状态的**唯一判据口**。
	## 目前三只：
	##   * 冰封 `frozen`（寒冰箭 / 冰霜新星）—— 下回合开始时不重置，横置着动不了；
	##   * 沉睡 `sleep_left > 0`（恶魔鸭 9116）—— 还要睡几点，期间不行动；
	##   * 眩晕 `stun_left > 0`（R341 惊奇盒子 9179）—— 下个自己回合不能行动。
	## ⚠️ **禁足 `rooted` 不算**：它只拦移动，照样能攻击 —— 卡面口径是「不能行动」。
	## 引擎（伤害加成加倍）与界面（提示文案）共用这一处，别再各写各的。
	return frozen or sleep_left > 0 or stun_left > 0


func status_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var COL_B := Color("2f8f4f")   # 增益：绿
	var COL_D := Color("c0392b")   # 减益：红
	var COL_I := Color("6a5a8a")   # 中性提示：紫灰
	var debuff := atk_debuff if debuff_stage == 1 else 0

	# ---------------- 增益 ----------------
	if upgrade_stacks > 0:
		var extra := ""
		if upgrade_atk != 0:
			extra += " 力 +%d" % upgrade_atk
		if upgrade_hp != 0:
			extra += " 生 +%d" % upgrade_hp
		if upgrade_range != 0:
			extra += " 程 +%d" % upgrade_range
		if upgrade_speed != 0:
			extra += " 速 +%d" % upgrade_speed
		out.append({"label": "改造 ×%d%s" % [upgrade_stacks, extra],
				"col": COL_B, "kind": "buff"})
	# R120：侦察塔的光环要说清楚「加成去哪里了」——它自己不加攻，是**范围内的敌人**受伤 +N。
	# 只写「改造 ×N」会让玩家以为塔的攻击力涨了（那正是改掉的那个误解）。
	if upgrade_stacks > 0 and card != null and card.traits.has("改造层数"):
		out.append({"label": "光环：范围内敌人受伤 +%d" % upgrade_stacks,
				"col": COL_B, "kind": "buff"})
	if dark_lord_atk > 0 or dark_lord_speed > 0:
		out.append({"label": "暗影领主：力 +%d 速 +%d" % [dark_lord_atk, dark_lord_speed],
				"col": COL_B, "kind": "buff"})
	if hecaton_atk > 0:
		out.append({"label": "孤军：力 +%d，攻击伤害减半（场上无其他己方单位）" % hecaton_atk,
				"col": COL_B, "kind": "buff"})
	if mnemo_down > 0:
		out.append({"label": "谟涅摩叙涅：力 -%d" % mnemo_down,
				"col": COL_D, "kind": "debuff"})
	# R936 重锤守卫 9295：两条机制都要在信息栏看得见 —— 力量是被攻击一次掉一点、
	# 移速是「打残反而更快」，只在数值上体现很容易被当成 bug。
	if hammer_loss > 0:
		out.append({"label": "重锤：力 -%d（每次攻击后 -1，最低 %d）"
				% [hammer_loss, GameEngine.HAMMER_MIN_POWER],
				"col": COL_D, "kind": "debuff"})
	if card != null and card.traits.has(GameEngine.HAMMER_GUARD_TRAIT) \
			and health * 2 < card.health:
		out.append({"label": "重锤：生命低于一半，速 +%d" % GameEngine.HAMMER_HURT_SPEED,
				"col": COL_B, "kind": "buff"})
	# R939：喷气机甲改成自损 15 点生命 —— 掉的血直接体现在血条上，不再有力量衰减条目。
	# R384（用户口径「这种生效后无条件加伤害的要能看见」）：道具给的**本场持续**加力量，
	# 数值早就并进了 `effective_power()`，但信息栏此前只有「力量 5（原 3）」—— 看不出
	# 是谁加的。这里补一条来源，判据只看字段本身有没有值（不逐道具写特例）。
	if harp_atk > 0:
		out.append({"label": "竖琴：力量 +%d（本场，不叠加）" % harp_atk,
				"col": COL_B, "kind": "buff"})
	if totem_atk > 0:
		out.append({"label": "野性图腾：力量 +%d（本场，不叠加）" % totem_atk,
				"col": COL_B, "kind": "buff"})
	if poem_atk > 0:
		out.append({"label": "诗：力量 +%d（本场，不叠加）" % poem_atk,
				"col": COL_B, "kind": "buff"})
	if master_sword_atk > 0:
		out.append({"label": "圣剑：力量 +%d（本场第一个盟友）" % master_sword_atk,
				"col": COL_B, "kind": "buff"})
	# R792 三件道具的可见来源（数值早已并进 health / effective_speed / unit_actions，
	# 这里只补「是谁给的」，判据只看字段本身有没有值）。
	if relic_bonus_hp > 0:
		out.append({"label": "道具：额外生命 +%d（本场）" % relic_bonus_hp,
				"col": COL_B, "kind": "buff"})
	if speed_cap > 0:
		out.append({"label": "板甲：移动速度降为 %d" % speed_cap,
				"col": COL_B, "kind": "debuff"})
	if honey_spd > 0:
		out.append({"label": "蜂蜜：移动速度 +%d（本场）" % honey_spd,
				"col": COL_B, "kind": "buff"})
	if pawn_ally_twice:
		out.append({"label": "兵：本场可行动两次",
				"col": COL_B, "kind": "buff"})
	if sword_atk > 0:
		out.append({"label": "骑士剑：力量 +%d（本场首次击杀后）" % sword_atk,
				"col": COL_B, "kind": "buff"})
	if atk_buff > 0:
		out.append({"label": "力量 +%d（成长光环）" % atk_buff, "col": COL_B, "kind": "buff"})
	if atk_buff_turn > 0:
		out.append({"label": "本回合力量 +%d" % atk_buff_turn, "col": COL_B, "kind": "buff"})
	if atk_growth != 0:
		out.append({"label": "关卡成长 %+d" % atk_growth,
				"col": COL_B if atk_growth > 0 else COL_D,
				"kind": "buff" if atk_growth > 0 else "debuff"})
	if ramp_atk > 0:
		out.append({"label": "潜影累计 +%d" % ramp_atk, "col": COL_B, "kind": "buff"})
	if end_atk > 0:
		out.append({"label": "回合结束成长 +%d" % end_atk, "col": COL_B, "kind": "buff"})
	if summon_haste > 0:
		out.append({"label": "动员：速 +%d（阿尔戈斯召唤）" % summon_haste,
				"col": COL_B, "kind": "buff"})
	if regen > 0:
		out.append({"label": "自我修复：每回合回复 %d" % regen, "col": COL_B, "kind": "buff"})
	if first_hit_shield:
		out.append({"label": "护盾：免疫下一次伤害", "col": COL_B, "kind": "buff"})
	if armor > 0:
		out.append({"label": "护甲：%d" % armor, "col": Color("2a9d8f"), "kind": "buff"})
	# R275：重甲战车（8058）每层改造 -1 受伤；加厚装甲（8044）每次施加累计 -1 受伤。
	if card != null and card.id == HEAVY_TANK_CARD_ID and upgrade_stacks > 0:
		out.append({"label": "重甲战车：受伤 -%d" % upgrade_stacks,
				"col": COL_B, "kind": "buff"})
	if dmg_reduce > 0:
		out.append({"label": "加厚装甲：受伤 -%d" % dmg_reduce, "col": COL_B, "kind": "buff"})
	if guarding:
		var guard_txt:= "守护：代我方承受伤害"
		if guard_last_word:
			guard_txt += " · 死亡：抽一张卡"
		out.append({"label": guard_txt, "col": COL_B, "kind": "buff"})
	if acts_left > 1:
		out.append({"label": "额外行动 ×%d" % acts_left, "col": COL_B, "kind": "buff"})
	# R810 海妖鱼叉（6083）：这个单位本回合挨了几次 —— 「还差一次」得看得见，
	# 否则玩家没法判断下一张牌该不该打它。
	if harpoon_hits > 0 and harpoon_hits % GameEngine.HARPOON_HITS != 0:
		out.append({"label": "海妖鱼叉：本回合已命中 %d/%d"
				% [harpoon_hits % GameEngine.HARPOON_HITS, GameEngine.HARPOON_HITS],
				"col": COL_I, "kind": "info"})
	if fence_bonus_hp > 0:
		out.append({"label": "栅栏加固：额外生命 +%d" % fence_bonus_hp, "col": COL_B, "kind": "buff"})
	if upgrade_feed_turn >= 0:
		out.append({"label": "本回合已供过能", "col": COL_I, "kind": "info"})
	if fuse_left > 0:
		out.append({"label": "铸造：还剩 %d 个我方回合 → 原地变钢铁要塞" % fuse_left,
				"col": COL_I, "kind": "info"})
	if forge_period > 0:
		out.append({"label": "锻造：空转 %d/%d 个我方回合 → 已 +%d 力、+%d 程（亲手击杀则清零）"
				% [forge_idle, forge_period, forge_range, forge_range],
				"col": COL_I, "kind": "info"})
	# 启示者（9200，R356）：当前阶段。三条阶段效果写在卡面 effect_text 上，这里只报进度
	# —— 信息栏是「此刻的状态」，不是第二份卡面。
	if boss_phase > 0:
		out.append({"label": "阶段 %d/3（击破前不会离场）" % boss_phase,
				"col": COL_B, "kind": "buff"})

	# ---------------- 减益 ----------------
	if debuff > 0:
		out.append({"label": "力量 -%d（本回合）" % debuff, "col": COL_D, "kind": "debuff"})
	if frozen:
		out.append({"label": "冰封：下回合不能行动", "col": COL_D, "kind": "debuff"})
	if stun_left > 0:
		out.append({"label": "眩晕：下回合不能行动", "col": COL_D, "kind": "debuff"})
	if sleep_left > 0:
		out.append({"label": "沉睡：还剩 %d（回合/受伤各 -1）" % sleep_left,
				"col": COL_D, "kind": "debuff"})
	if rooted > 0:
		# R143：区分「已挂待生效」（rooted=1，本次只是挂上，**下个**自己回合才拦移动）
		# 与「生效中」（rooted=2）—— 两种都写「本回合不能移动」会让玩家以为现在就走不动。
		out.append({"label": "禁足：下回合不能移动" if rooted == 1 else "禁足：本回合不能移动",
				"col": COL_D, "kind": "debuff"})
	if poison_left > 0:
		out.append({"label": "中毒：剩 %d 跳，每跳 %d 伤" % [poison_left, poison_dmg],
				"col": COL_D, "kind": "debuff"})
	if night_owl_weak > 0:
		# R324：显示名统一为「惧光」（旧名「夜衰 / 畏光」），并把力量减半写进同一行。
		out.append({"label": "惧光（奇数回合）：移速 -%d、攻程 -%d、力量减半"
				% [night_owl_weak, night_owl_weak],
				"col": COL_D, "kind": "debuff"})
	return out


## 【R106】战场卡面顶部**徽标**用的紧凑摘要（信息栏里是逐条列出的，这里只挑最要紧的）。
## 顺序即重要性：力量净变化 → 改造层数 → 护盾 → 中毒 → 禁足 → 守护。
## 调用方负责截断（徽标多了会盖住上一行的卡）。
func status_badges() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var net: int = effective_power() - card.power if card != null else 0
	if net != 0:
		out.append({"text": "力 %+d" % net,
				"col": Color("2f8f4f") if net > 0 else Color("c0392b")})
	if upgrade_stacks > 0:
		out.append({"text": "改造 ×%d" % upgrade_stacks, "col": Color("1d6fb8")})
	if first_hit_shield:
		out.append({"text": "护盾", "col": Color("2f8f4f")})
	if armor > 0:
		out.append({"text": "护甲 %d" % armor, "col": Color("2a9d8f")})
	if poison_left > 0:
		out.append({"text": "中毒 %d" % poison_left, "col": Color("5a9e2f")})
	if stun_left > 0:
		out.append({"text": "眩晕", "col": Color("b8860b")})
	if rooted > 0:
		out.append({"text": "禁足", "col": Color("8a6d1f")})
	if guarding:
		out.append({"text": "守护", "col": Color("2f8f4f")})
	# R387（用户口径「启示者 2 阶段减 1 速度的显示正常吗？」）：移速徽标改报
	# **effective_speed() 相对卡面的净变化** —— 之前只写「动员 +N」一个来源，
	# 阶段 2 的 -1 在卡面顶部完全看不见（只在左侧详情栏里）。判据只看净差，
	# 增 / 减都会出现；「惧光」本身另有一条，不在这里重复算来源。
	if card != null:
		var sp_net: int = effective_speed() - card.move_speed
		if sp_net != 0:
			out.append({"text": "速 %+d" % sp_net,
					"col": Color("2f8f4f") if sp_net > 0 else Color("c0392b")})
	if forge_period > 0:
		out.append({"text": "锻 %d/%d" % [forge_idle, forge_period], "col": Color("ff7043")})
	if night_owl_weak > 0:
		out.append({"text": "惧光", "col": Color("8a6d1f")})
	if boss_phase > 0:
		out.append({"text": "阶段 %d" % boss_phase, "col": Color("c0392b")})
	# R525 叛逃机械：程 / 速 的「同伴阵亡」成长（速那条上面已按净变化算过，这里只补程），
	# 以及通缉令挂上的「次元」标记。
	if defector_range > 0:
		out.append({"text": "程 +%d" % defector_range, "col": Color("2f8f4f")})
	if wanted_dimension:
		out.append({"text": "次元", "col": Color("8a5fb0")})
	return out


# ============================================================ R439 战斗存档
## 战斗检查点要序列化「场上单位」—— 它是战斗局面里最容易漏的一块：
## 单位上场后一堆加成只记在 Placement 上（不烤进 CardData），漏一个字段，
## 续档回来那张卡的数字就静默变回卡面值。
## ⚠️ **新增 Placement 字段时必须同步加进 _SAVE_FIELDS**，否则该字段续档归零。
##    R990 起由 `_test_r990f` 用 `get_property_list()` 遍历**全部**脚本变量做机器检查，
##    漏任何一个直接红（card 走 CardData.to_dict、七个集合字段在 to_save() 手工序列化）。
##    影响面说明：正式续档自 R477 起回到开打之前、不走这条路（见 game_engine.save_battle
##    头注释）；这条链路服务调试 / 回放 / 工具与单测往返。
##    `card` 走 CardData.to_dict（与复制 / 离场还原 / 联机同一条通道）。
const _SAVE_FIELDS: Array[String] = [
	"tapped", "moved", "did_move", "health", "owner", "entry_seq",
	"atk_debuff", "debuff_stage", "frozen", "atk_buff", "atk_growth",
	"acts_left", "acts_total", "battlecry_done", "ability_used", "guarding", "guard_last_word",
	"last_hit_by",
	"atk_buff_turn", "ramp_atk", "rooted", "poison_left", "poison_dmg",
	"vortex_stacks",
	"trap_trig_turn", "end_atk", "fence_bonus_hp", "upgrade_atk", "upgrade_hp",
	"upgrade_stacks", "stack_hp_applied", "upgrade_range", "upgrade_speed",
	"dmg_reduce", "first_hit_shield", "armor", "regen", "upgrade_feed_turn",
	"mass_mnemo_turn", "sleep_left", "stun_left", "harp_atk", "sword_atk", "poem_atk",
	"master_sword_atk",
	"egg_held", "egg_less", "egg_fury", "egg_pending_relocate",
	"fuse_left", "forge_period", "forge_idle", "forge_range", "dark_lord_atk",
	"mnemo_down", "dark_lord_speed", "hecaton_atk", "action_growth_extra",
	"action_growth_turns", "summon_haste", "night_owl_weak", "boss_phase",
	# R954：漏存 = 读档回来「本回合第一次伤害无效」静默失效（卡面还写着有）。
	"revelator_shield_turn",
	# R936 重锤：永久累积的力量损失，漏存 = 读档回来力量悄悄涨回去。
	# R939：喷气机甲改自损后不再有记账字段，`jet_loss` 已从表里移除。
	"hammer_loss",
	"turn_dmg_taken", "turn_dmg_key",
	"haste_double", "haste_round", "defector_range", "defector_speed", "defector_hunt",
	"harpoon_hits", "harpoon_turn",
	"wanted_dimension",
	# R930 背击：三条状态都必须续档 —— 漏一条，读档回来「力量 -2 / 移速 -1」
	# 就会静默失效，而卡面还写着本回合有效。
	"atk_debuff_turn", "speed_debuff_turn", "backstab_extra_used",
	# R983 超级发条：三个都是「本回合内」的状态，但跨场景重进（战斗中存档）必须还在 ——
	# 漏存 = 读档回来额外那一轮凭空消失 / 或者眩晕永远不会来。
	"spring_spd", "spring_extra_pending", "spring_stun_next",
	# R990 补齐（体检 P2-9）：此前 94 个脚本变量里只有这 6 个漏在表外 ——
	#   图腾 7008 的力量 / 板甲 6070·墙砖 6072 的额外生命 / 板甲的移速上限 /
	#   蜂蜜 6079 的移速 / 兵 6071 的双行动 / 龟壳 6078 的「上回合攻击过」。
	#   其中 `relic_bonus_hp` 尤其要存：离场时 `_card_leaving_field()` 靠它把道具给的
	#   血减回去，漏存 = 回放还原后单位离场漏减。
	"totem_atk", "relic_bonus_hp", "speed_cap", "honey_spd", "pawn_ally_twice", "attacked_prev_turn",
]


static func _str_array(v: Variant) -> Array[String]:
	## var_to_str/str_to_var 往返之后类型化数组会退化成普通 Array → 这里转回来。
	var out: Array[String] = []
	if v is Array:
		for x: Variant in v:
			out.append(str(x))
	return out


func to_save() -> Dictionary:
	var d: Dictionary = {"card": card.to_dict() if card != null else {}}
	for f: String in _SAVE_FIELDS:
		d[f] = get(f)
	d["fence_bonus_traits"] = Array(fence_bonus_traits)
	d["life_cycle_added"] = Array(life_cycle_added)
	d["blade_added"] = Array(blade_added)
	d["hidden_energy_added"] = Array(hidden_energy_added)
	d["life_cycle"] = life_cycle
	d["blade_gift"] = blade_gift
	d["hidden_energy"] = hidden_energy
	return d


func apply_save(d: Dictionary) -> void:
	if d.has("card") and d["card"] is Dictionary and not (d["card"] as Dictionary).is_empty():
		card = CardData.from_dict(d["card"])
	for f: String in _SAVE_FIELDS:
		if d.has(f):
			set(f, d[f])
	fence_bonus_traits = _str_array(d.get("fence_bonus_traits", []))
	life_cycle_added = _str_array(d.get("life_cycle_added", []))
	blade_added = _str_array(d.get("blade_added", []))
	hidden_energy_added = _str_array(d.get("hidden_energy_added", []))
	life_cycle = bool(d.get("life_cycle", false))
	blade_gift = bool(d.get("blade_gift", false))
	hidden_energy = bool(d.get("hidden_energy", false))
