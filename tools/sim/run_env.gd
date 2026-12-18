extends SceneTree
## R1005：局外（整局）环境服务 —— TCP + JSON lines，端口 8792。
##
## ── 它解决什么问题 ─────────────────────────────────────────────
## 单场环境（env_server / battle_driver）只能回答「这一场怎么打」。店长要的是
## 「**整局**怎么决策」：选路 / 选卡 / 商店买什么 / 事件拿哪个 / 火堆休息还是锻造。
## 这些决策的目标不是「少掉血」，而是「把这一局打通」—— 所以必须有一个能把
## 一整局跑完、并在每个**局外决策点**停下来问策略的环境。
##
## ── 三条设计原则（每一条都是踩过坑才定下来的）─────────────────
## ① **规则只有一份**。地图进房分流、战斗结算、奖励队列、事件效果、商店货架 —— 全部
##    调用真游戏的同一批函数（`RunState.*` / `battle_driver` / 真实场景脚本），
##    本文件只做「状态机 + 协议」，不重新实现任何规则。
## ② **事件效果用真实场景跑**。`event_scene.gd` 4227 行、35 种子事件，效果全写在选项
##    闭包里 —— 抄一份必然漂移。所以直接实例化 `scenes/event.tscn`，点它自己的按钮
##    （4 个固定动作：主选项 / 烤肉 / 第三选项 / 离开）。零偏差。
## ③ **拦下场景转场**。真实场景点完按钮会 `SceneFx.goto(...)`；`--headless` 下它是
##    立即换场景（实测一帧装了 3.5 秒的 battle.tscn）。本脚本**就是 SceneTree**，
##    这里遮蔽 `change_scene_to_file` / `change_scene_to_packed`，把目标路径记下来
##    直接返回 —— 既不装载场景，又白拿到「这个场景想去哪」这条状态机需要的信息。
##    （GDScript 方法会遮蔽原生方法；`call_deferred` 按名字查方法，走的就是这条。）
##
## ── 协议（一行一个 JSON）──────────────────────────────────────
##   reset  {"cmd":"reset", "difficulty":13, "seed":12345, "cls":"", "battle":"auto|ext"}
##   obs    {"cmd":"obs"}
##   step   {"cmd":"step", "a":3}                  # 选第 3 个选项（见 obs.opts）
##   bstep  {"cmd":"bstep", "a":["play",0,7]}      # 战斗内逐动作（battle="ext" 时）
##   levels {"cmd":"levels"}                       # 本局可用关卡清单（调试）
##   ping / quit
##
## ── 战斗两种模式（R1006）──────────────────────────────────────
##   auto  ：本文件用内置贪心把这场打完（基线 / 烟测用，不需要外部策略）
##   ext   ：停住，`scene="battle"`，`obs.battle` 给整份战斗观测（含 actions）。
##           客户端用**同一个 TCP 连接**逐动作推进 `bstep` —— 局面只有一份，
##           没有「导出状态 → 另一个进程重放」的漂移风险。
##           打完自动结算并回到下一个局外决策点（`battle_done=true`）。
##
## ── 观测（每个局外决策点）────────────────────────────────────
##   {"scene": "map|reward|deck|event|shop|relic|over",
##    "opts": [{"i","kind","label","id","type","cost","price",...}],
##    "run": {layer, hp, max_hp, gold, deck, relics[], keys, chocolate, difficulty},
##    "reward", "done", "result", "step"}
##
## 启动：godot --headless --path . --script res://tools/sim/run_env.gd [--port=8792]

const DRIVER = preload("res://tools/sim/battle_driver.gd")
const DEFAULT_PORT := 8792

## ── 奖励口径（店长 R1005 定案：「局外以输赢为主，附带类别加权战斗损血」）──
## R1006 重新标定：原来战损 0.10/百分点 意味着「一场掉 20% 血 = −2」，
## 而「吃掉一块巧克力（进一格新房间）」只值 +1 —— 于是**绕圈躲战斗成了局部最优**：
## 实测 150 步里 145 步走进已走过的格子，一层都推不动。这与「输赢为主、
## 战损为辅」也相反：战损应该只用来在同分选项之间排序，不该盖过推进本身。
const R_HP_PER_PCT := 0.02
## ── R1037：精英掉血不再打折 ──
## 原来 `elite: 0.6`（「店长口径：精英/Boss 掉血算得轻」）—— Boss 那一档说得通
## （打完就进下一层），但**精英说不通**：精英掉的血会直接决定下一个房间活不活得下来。
## 实测（`probe_death_trace`，s16 权重 8 局）：精英 8 场**均损 47.1 血**（满血 70 的 67%），
## 8 局里 5 局死在精英；而回报里 47 血 × 0.02 × 0.6 = **−0.56**，遗物给 +3.0 —— 
## 「一场五五开、掉半管血的精英」在账面上净赚 +2.4，于是它敢进。
## 改成 1.0 后同一场是 −1.34，与一场普通战掉 47 血同价。
const ROOM_WEIGHT := {"battle": 1.0, "elite": 1.0, "boss": 0.4, "event": 1.0, "chest": 0.0}
const R_LAYER_STEP := 15.0      ## 每推进一层（覆盖这一层累计的战损罚分）
const R_CLEAR := 60.0           ## 三层通关
const R_NEAR := 10.0            ## 打通二层但三层上锁 / 信物不齐（结算标题「胜利？」）
const R_LOSE := -10.0           ## 死亡：输赢为主，重罚
## R1017：截断（步数/空转）原来**完全不扣分**，注释写的是「截断不是输」。
## 但训练侧一局有决策上限，于是「永远在两个房间之间来回走」成了
## 严格优于「打一场可能输的战斗」的策略：绕圈 0 分 vs 死亡 −10 分。
## 实测 `macro_auto` 每轮 16 局里有 5 局被截断（31%），层数钉死在 1.06。
##
## 第一次改成 −8（「比死亡略轻」）是错的：−8 和 −10 只差 2 分，
## 而绕圈还能顺带躲掉战损，于是策略直接学成「赢一场就地循环」——
## `macro_auto3` 第 27 轮 16/16 全部截断、层数 1.0、战斗 26 胜 0 负。
## 口径按店长的「以输赢为主」：没通关就是没通关，截断与死亡**同分** −10。
const R_CUT := -10.0
## R1017：**期末没花掉的金币按 0.02/枚 折成损失**。整局结束时金币不带出去，
## 留着就是白扔 —— 但 0.02/百分点 的血量罚分和 15/层的推进加分都跟金币无关，
## 于是策略学不到「该买东西」。实测诊断（diag_macro）：一层清完走到二层时
## 身上 335 金一分没花、身上 0 信物、上限只有 85 血，二层第一场就死。
## 这条只把「金币的价值」接到终局，不改变任何选项的评分口径。
##
## ⚠️ R1036：0.02 → 0.005。这条**不能再抬**了 —— `ret -= 0.02 × 剩余金` 意味着
## 「每花掉 1 金就少罚 0.02」，它对**所有**商品一视同仁：买 50 金的上限得分，
## 买 15 金的陷阱也得分。s14 实拍（20 局）正是这么长歪的：商店消费
## 陷阱 121 次 / 卡 65 次 / +5 上限 26 次 / **删卡 0 次**，卡组从 17 张滚到 23~27 张，
## 层均只有 1.25。原来以为是「不花钱」，真相是**钱花在了不涨强度的地方**。
## 所以这里退回近乎中性，把「变强」的学分全部交给 R_MAXHP / R_RELIC 定向发放。
const R_GOLD_LEFT := 0.005
## R1025：**每做一次局外决策扣一点点**（-0.02/步）。
## 为什么需要：把「已走过的房间可以零消耗回走」和「回合数不设限」放在一起，
## 会让「原地打转」变成**完全免费**的行为。实拍：策略在节点 28（商店）与 29（战斗）
## 之间来回跳了 260 步，`战斗 2/2` 一次都没打，末态 `phi=-3`（新房间就在 3 步外），
## 血还是满的 —— 它不是没路走，是**没有理由走**。
## 而截断与死亡的罚分都是 −10，于是「打一场可能会输」与「白转到超时」同分，
## 策略自然挑不花血的那条。加一个极小的步长代价就能把这两个排序分开，
## 20 步 0.4 分、200 步 4 分，远小于一层 +15 / 通关 +60，不会改变「以输赢为主」。
const R_STEP := -0.02
## R1025：连续这么多步没推进任何新房间 → 直接结算为截断。
## 目的有二：① 不把 220 步预算全喂给空转；② 让「转圈」这件事有一个明确的终点，
## 而不是靠 MAX_DECISIONS 兜底（那样每局的回报长度都在 220 上下，优势估计极噪声）。
## 60 步的余量：商店连买 + 战斗后连选奖励（实测最长约 20 步）都远达不到。
const R_STALL_LIMIT := 60
## R1023：**上限点数与遗物**的增量单独给分（不靠 hp% 间接体现）。
## 为什么：`R_HP_PER_PCT` 是百分比口径，买「+5 最大生命」时 hp% 几乎不动，
## 于是「花钱变强」在回报里不可见（实拍：连买三次 +5 上限、150 金，hp% 71→74）。
## 而按关卡拆开的评估证明血量就是胜负本身：同一卡组 62 血 Boss 10% → 130 血 36%。
## 量级：+1 上限 0.20（R1031 从 0.04 抬上来的，理由见下）；
##       1 件遗物 1.2（远小于一次死亡 −10，不至于为了信物去送死）。
##
## ⚠️ R1031：0.04 太小了，小到「买 +5 上限」在回报里净亏。
##   算术：买一次 50 金 → 期末少 50 金 = −1.0 分（`R_GOLD_LEFT`），而上限只给 +0.2 分，
##   净 −0.8；把钱留着到期末是 −1.0 —— 两者只差 0.2 分，完全埋在 PPO 的价值噪声里，
##   于是 12 局统计里 service 只买了 7 次（提供 145 次）、且全是 maxhp，买得极少。
##   而一层的死亡是可以**算**出来的：普通战平均损 13.7 血、一层 6~7 场 ≈ 90~100 血，
##   起点只有 75 —— 不买上限的那条线在算术上就走不到 Boss。0.20 让「50 金换 5 点上限」
##   正好抵消金币罚分（净 0），剩下的全靠「多这 5 点血真的能多赢一场」去推动。
##
## ⚠️ R1036：0.20 → 0.30。金币罚分退到 0.005 之后，「买 +5 上限」在回报里
##   只剩 +1.0，而一次普通战损（11.4/75 ≈ 15%）就是 −0.3、两场就吃掉它。
##   一层能买到上限的机会只有 1~2 家店（每店限一次），这条是**唯一**能把金
##   转成硬血量的通道 —— 得让它明显压过噪声。0.30×5 = 1.5 分/次。
const R_MAXHP_PER_POINT := 0.30
## R1036：1.2 → 3.0。s14 实拍：一层 + 二层共 36 个精英节点可选，**一次没进**；
##   整局遗物恒为 0，而 Boss 只有 5/11 胜。算术上它是「理性」的 ——
##   精英均损 44 血（约 59% → −1.2 分），一件遗物 1.2 分，净收益 ≈ 0，还要担死亡风险。
##   但遗物是打 Boss 的唯一成长来源（上限每店只能买 5 点），于是形成死结：
##   不打精英 → 没遗物 → Boss 崩 → 层均 1.25。把遗物抬到 3.0（仍远小于一层 +15，
##   不会为了一件遗物去送死），让「吃精英」的期望值转正。
##
## ⚠️ R1037：3.0 → 1.5 —— 上一版的期望值算错了，错在**精英掉血打了六折**。
##   按 `ROOM_WEIGHT.elite=0.6` 算：赢 +3.0−0.56=+2.4，看着很赚。把折扣去掉（改 1.0）
##   并且按实测（精英 8 场均损 47 血、胜率 44%、5/8 局死在这里）重算：
##   赢一次 +1.5−1.34=+0.16（近乎白打），输一次 −10 还搭掉整层 +15。
##   于是「进精英」在正确计价下是**负期望**，遗物价该退回中性附近，让
##   「血够 + 牌好」时才进，而不是被一个虚高的 +3.0 拉进去送。
##   实测佐证：s14（遗物 1.2，精英 0/36）层均 1.25；s16（遗物 3.0，精英 10/36、
##   5/8 局死在精英）层均 1.30 —— 多打精英并**没有**换来更深的层。
const R_RELIC := 1.5

var repo: CardRepo
var server: TCPServer
var peer: StreamPeerTCP = null
var buf := PackedByteArray()
var port := DEFAULT_PORT
var _quit_requested := false
## 店长 12-10 口径：最高难度（≥10）三层需凑齐 3 信物才开放；二层打完却凑不齐，
## 真游戏结算标题是「胜利？」——店长要求这条分支 **win 直接判 0**，
## 但只在 result 文本上标「判负」，ret 里前面攒的小分（含 near +10）照旧保留，
## 不额外倒扣：判负与前面拿的小分无关。
## 默认 false 保持旧文本「胜利？」；命令行带 --strict-keys 才标「判负」。
var strict_keys := false

var sc := "over"            ## 当前决策场景
var opts: Array = []        ## [{i, kind, label, ...}]
var done := true
var result := ""
var step_i := 0
var ret := 0.0              ## 本回合累计奖励（reset 时清零）

## 真实场景实例（事件 / 商店 / 卡组编辑）—— 决策期间常驻，离开时释放。
var _ev = null
var _shop = null
## R1030：本局已作废的「选卡第二步」商品（键 "ench:slot" / "delete:slot"）。
## 为什么需要：真游戏取消后货架原样、可以再点；仿真器若也允许这样，
## 「进选卡页 → 取消」就成了零变化、零消耗的合法动作 —— 步惩罚只是变慢，
## 空转熔断才是底线。直接把放弃过的商品标死，既省一个循环又不会误伤别的商品。
var _pick_dead := {}
## R1032：**「点了没反应」的选项名单**（通用兜底，按「局面对不上」自动发现）。
## 为什么需要：灰按钮（买不起 / 栏位满 / 没有合格目标 / 模式没有对应分支）在真游戏里
## 是画成灰的、点不动，仿真器却把它当正常动作 —— 于是策略连点 12 次撞空转熔断，
## 一整局白扔。前面几轮逐个修了「买不起」「工具栏满」「没有合格卡」三类，
## 但每加一种商品/模式就得再补一条判据（鸭血这次的漏就是这么来的）。
## 这里换成从**结果**反推：动作走完局面一点没变 → 这一项就是灰的 → 下一轮直接摘掉。
var _noop_dead := {}
var _deck = null
## 被拦截的转场目标（"这个场景点完想去哪"）—— 状态机用它确认意图。
var _goto_target := ""

## 战斗驱动器
var _drv = null
## true = 内置贪心自己打完（默认，基线/烟测用）
## false = 停住等外部求解器（客户端逐动作 bstep）—— 训练走这条
var _auto_battle := true
var _battle_hp0 := 0        ## 进场血量（算掉血百分比）
var _battle_max0 := 1       ## 进场上限（归一化除数）
var _battle_w := 1.0        ## 房间类别权重（店长口径：精英/Boss 掉血算得轻）
var _battle_prev_loss := 0  ## 本场已累计的净掉血（ext 模式逐步算差量用）
var _rng := RandomNumberGenerator.new()
## 一局的决策步上限。**不是为了赢**，是因为「在同一批已走过的格子里来回走」是合法动作
## 但永远不会推进（巧克力只在**新**格子扣）—— 没有上限的话，一个来回走的策略能
## 无限跑下去，训练里就是一整条 rollout 全在空转。
const MAX_DECISIONS := 300
var _battles := 0
var _battles_won := 0
var _last_battle := ""
## 按房间种类分开统计战斗：`type -> {n, won, loss, max}`。
## 通关率还是 0 的时候，「哪一类战斗在吃掉血量」才是能推动优化的刻度 ——
## 只报一个总胜率会把「精英打得好、Boss 打崩」和「普通战全是补刀」混成同一个数。
var _stats := {}
## 连续「动作成功但局面零变化」的次数（见 `_do_step` 的兜底）
var _noop_streak := 0
## 连续「没推进新房间」的决策数（R1025）。与 `_noop_streak` 的区别：
## 空转是「局面一点没变」，而这个是「局变在变（人在走）但**没走到新地方**」——
## 在两个已走过的房间之间来回跳就属于后者，`_fp()` 每次都会变，抓不到。
var _stall := 0


## 局面指纹：只用于判断「这一步到底动没动」，不进观测。
func _fp() -> String:
	var labels := []
	for x: Dictionary in opts:
		labels.append(str(x.get("label", "")))
	return "%s|%d|%d|%d|%d|%d|%d|%d|%s" % [sc, RunState.current_node_id,
			RunState.hp, RunState.gold, RunState.deck_ids.size(), RunState.key_relics.size(),
			RunState.pending_reward_count(), RunState.current_layer, str(labels)]


# ══════════════════════════════════════════════════════════════ 转场拦截
## ⚠️ 这两个是**故意遮蔽**原生方法。引擎会警告 native_method_override，但
##    `SceneFx._swap_now` 走的是 `tree.change_scene_to_file.call_deferred(path)`
##    （按名字动态查方法）→ 会落到脚本方法上。probe_shadow.gd 已实测确认。
@warning_ignore("native_method_override")
func change_scene_to_file(path: String) -> int:
	_goto_target = path
	return OK


@warning_ignore("native_method_override")
func change_scene_to_packed(_ps: PackedScene) -> int:
	_goto_target = "<packed>"
	return OK


# ══════════════════════════════════════════════════════════════ 服务
func _initialize() -> void:
	for a in OS.get_cmdline_args():
		if a.begins_with("--port="):
			port = int(a.substr(7))
		elif a == "--strict-keys":
			strict_keys = true
	repo = CardRepo.load_json()
	# 训练进程绝不碰玩家档案：战斗记录 / ProfileData 都改写测试文件。
	RunState.set_records_test_mode()
	ProfileData.set_test_mode()
	server = TCPServer.new()
	var err := server.listen(port, "127.0.0.1")
	print("[run] 端口 %d 监听 %s" % [port, "成功" if err == OK else "失败 %d" % err])
	Engine.max_fps = 0


func _process(_delta: float) -> bool:
	if _quit_requested:
		return true
	if peer == null:
		if server.is_connection_available():
			peer = server.take_connection()
			peer.set_no_delay(true)
			buf = PackedByteArray()
			print("[run] 客户端接入")
		return false
	peer.poll()
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		print("[run] 客户端断开")
		peer = null
		return false
	var n: int = peer.get_available_bytes()
	if n <= 0:
		return false
	var chunk: Array = peer.get_partial_data(n)
	if int(chunk[0]) != OK:
		return false
	# R1218-2300：按**字节**攒行、整行再解 UTF-8。旧写法逐块 get_string_from_utf8()，
	# 分片落在多字节字符中间时该字符解成 U+FFFD（实测 9235「留手」→「�手」，留手失效
	# → 回合结束被弃 → 同种子同动作轨迹漂移）；整行字节到位再解码不受分片影响。
	var pb: PackedByteArray = chunk[1]
	buf.append_array(pb)
	while true:
		var cut := buf.find(10)
		if cut < 0:
			break
		var line_b := buf.slice(0, cut)
		buf = buf.slice(cut + 1)
		var line := line_b.get_string_from_utf8().strip_edges()
		if line != "":
			_handle(line)
	return false


func _handle(line: String) -> void:
	var req: Variant = JSON.parse_string(line)
	if not (req is Dictionary):
		_send({"ok": false, "err": "不是 JSON 对象"})
		return
	var cmd := str(req.get("cmd", ""))
	match cmd:
		"reset":
			_send(_do_reset(req))
		"obs":
			_send({"ok": true, "obs": _obs()})
		"step":
			_send(_do_step(int(req.get("a", -1))))
		"bstep":
			_send(_do_bstep(req.get("a", [])))
		"levels":
			_send({"ok": true, "levels": _level_names()})
		# 卡组**实例**导出（R1015）：`deck_ids` 只有 id，丢掉了商店附魔与本局永久成长
		# （`RunState.card_with_mod()`）。用 id 重建出来的卡组比真游戏**更弱** ——
		# 实测同一个战斗策略：整局内 普通战 97% 胜，用 id 重建后只有 62~75%。
		"deck":
			_send({"ok": true, "cards": _deck_dump()})
		"ping":
			_send({"ok": true})
		"quit":
			_send({"ok": true})
			_quit_requested = true
		_:
			_send({"ok": false, "err": "未知命令 %s" % cmd})


func _send(d: Dictionary) -> void:
	if peer == null:
		return
	peer.put_data((JSON.stringify(d) + "\n").to_utf8_buffer())


## `RunState.build_deck()` 的**实际卡实例**逐张序列化（含附魔 / 成长 / 弱点）。
## 只给 id 是不够的：那等于把「+8 伤害的锻造卡」还原成原卡。
func _deck_dump() -> Array:
	var out := []
	for c: CardData in RunState.build_deck(repo):
		out.append(c.to_dict())
	return out


# ══════════════════════════════════════════════════════════════ 开局
func _do_reset(req: Dictionary) -> Dictionary:
	_release_scenes()
	var diff := int(req.get("difficulty", 0))
	var seed_v := int(req.get("seed", 0))
	if seed_v == 0:
		seed_v = randi()
	var cls := str(req.get("cls", ""))
	_rng.seed = seed_v
	_auto_battle = str(req.get("battle", "auto")) != "ext"
	RunState.reset()
	RunState.set_difficulty(diff)
	RunState.start_run([], GameLayers.LAYER_DEFAULT, cls, seed_v)
	# 起点回满（真游戏 start_run 的 max_hp/hp 已按难度算好，这里不用动）
	#
	# `hp0`（**仅采集用**）：强行改写起点血量。唯一用途是 `collect_decks.py`
	# 要采「打到精英 / Boss 时手上的卡组」，而一个还没练起来的战斗策略活不到那儿 ——
	# 卡组怎么长（选卡 / 商店 / 事件）完全走真实规则，这里只是让它活久一点。
	# ⚠️ 训练与评测**永不给**这个参数（它会把血量分布改成假的）。
	var hp0 := int(req.get("hp0", 0))
	if hp0 > 0:
		RunState.max_hp = hp0
		RunState.hp = hp0
	# `gold0`（**仅验证用**，R1030）：同样是把分布改假的参数，只给 `probe_shop_pick.py`
	# 用 —— 商店附魔 60 金、删卡 50 金，随机策略在一层就被打死，金从没到过那个数，
	# 「买下商品 → 枚举合格卡 → 成交」这条新路一次都走不到，等于没测。
	var gold0 := int(req.get("gold0", 0))
	if gold0 > 0:
		RunState.gold = gold0
	# ── 店长 12-10：一层开局「不裸」起步包 ──
	# 裸初始卡组（12~13 张）在一层精英 0 胜、Boss 27% 胜，训练样本里根本长不出
	# 「一层之后」的世界。这里给两种**等价形态**的起步包，二选一或叠加：
	#   starter_cards  N → 直接抓 N 次「战斗奖励三选一」（走真实 queue_card_reward）
	#   starter_events N → N 次「事件等价抽奖」，权重照 R200 委托兑付：
	#                      35% 卡牌奖励 / 25% 80 金币 / 30% 随机道具 / 10% 巧克力
	# 差别只在「卡组是否变厚」：卡牌形态战力强但抽到废牌概率升，事件形态不污染卡组。
	# 所有加卡走 RunState 唯一口（deck_ids / deck_mods / 评分器同源）——
	# intel 按 deck_ids 元组缓存，卡组一变立刻重算，不存在「评分器看不见新卡」。
	var n_starter := int(req.get("starter_cards", 0))
	var n_events := int(req.get("starter_events", 0))
	var starter_fatigue := int(req.get("starter_fatigue", 0))
	# 二层课程起点（Codex sol 12-10 建议）：与起步包互斥，固定构筑直接落二层。
	if bool(req.get("l2_course", false)):
		_setup_l2_course(int(req.get("l2_course_keys", 0)))
	elif n_starter > 0 or n_events > 0 or starter_fatigue > 0:
		_grant_starter_pack(n_starter, n_events, starter_fatigue)
	done = false
	result = ""
	step_i = 0
	ret = 0.0
	_battles = 0
	_battles_won = 0
	_stats = {}
	_last_battle = ""
	_noop_streak = 0
	_stall = 0
	# 上一局若停在战斗中途，驱动器必须丢掉 —— 否则 bstep 会打在旧局的引擎上
	_drv = null
	sc = "map"
	_refresh()
	return {"ok": true, "obs": _obs(), "reward": 0.0, "done": done}


func _setup_l2_course(preset_keys: int = 0) -> void:
	## 店长 12-10 授权的课程迁移：从「已过一层」的 D13 实战构筑起步，
	## 专练二层选路 / 三信物，再回填一层。卡组来自 runs/_pool_big_d13.json runs[22]
	## （D13 二层「量产流水线」胜局快照），血量取其真实到达区间的保守值 71。
	## 遗物按「已持有」直接赋值，避免重放 6004 的即时删卡副作用。
	var d: Array[int] = [8001, 8001, 8001, 8001, 8002, 8002, 8002, 8002, 8002,
			8003, 8003, 8004, 9040, 9062, 9235, 9039, 9003, 8082,
			9035, 9250, 9057, 9038, 9077]
	RunState.deck_ids = d
	RunState.deck_mods = []
	RunState.ensure_deck_mods()
	RunState.card_growth = {}
	var rl: Array[int] = [6022, 6004, 6007, 6049]
	RunState.relics = rl
	var kl: Array[int] = []
	if preset_keys >= 1:
		kl.append(6061)
	if preset_keys >= 2:
		kl.append(6062)
	RunState.key_relics = kl
	RunState.gold = 90
	RunState.max_hp = 71
	RunState.advance_layer(2)   # 满血 + 二层地图 + 二层起始道具三选一
	RunState.hp = RunState.max_hp


func _grant_starter_pack(n_cards: int, n_events: int, n_fatigue: int) -> void:
	## 开局起步包（地址见 `_do_reset` 调用处）。**只在 reset 里跑一次**。
	## 选卡一律用 `run_rng` 随机挑：不引入「上帝视角挑最优」的偏见，
	## 也不额外消耗战斗链（run_rng 与 battle_rng 是两条独立流）。
	for _i in n_cards:
		var qi := RunState.queue_card_reward("normal")
		if qi < 0:
			break
		var e: Dictionary = RunState.pending_rewards[qi]
		var cands: Array = e.get("candidates", [])
		if cands.is_empty():
			continue
		var pick := int(cands[RunState.run_rng.randi() % cands.size()])
		RunState.pick_pending_card(qi, pick)
	# 事件形态：一次抽奖 = 一个事件房的收益分布（出处 R200 `_delivery_settle`）
	for _j in n_events:
		var r: float = RunState.run_rng.randf()
		if r < 0.10:
			RunState.chocolate += 1
		elif r < 0.40:
			var rid: int = RunState.roll_reward_relic()
			if rid > 0:
				RunState.gain_relic(rid)
		elif r < 0.65:
			RunState.gain_gold(80)
		else:
			var qj := RunState.queue_card_reward("normal")
			if qj >= 0:
				var e2: Dictionary = RunState.pending_rewards[qj]
				var c2: Array = e2.get("candidates", [])
				if not c2.is_empty():
					RunState.pick_pending_card(qj, int(c2[RunState.run_rng.randi() % c2.size()]))
	if n_fatigue > 0:
		# 5 张版专用：模拟「贪抓 + 难度 6 起行动力低」的厚卡组形态。
		# 直接 add_card 而非 sync_fatigue —— 开局巧克力是满的，sync 会立刻把它洗掉。
		for _k in n_fatigue:
			RunState.add_card(RunState.FATIGUE_CARD_ID)
	# 起步包不留给奖励面板：候选已处理完的条目一并清掉，否则第一格就是奖励页。
	RunState.clear_pending_rewards()


func _level_names() -> Array:
	var out := []
	for l: Dictionary in GameLevels.builtin_levels():
		out.append(str(l["name"]))
	return out


# ══════════════════════════════════════════════════════════════ 决策推进
func _do_step(idx: int) -> Dictionary:
	if done or idx < 0 or idx >= opts.size():
		return {"ok": false, "err": "无效选项 %d（共 %d）" % [idx, opts.size()],
				"obs": _obs(), "reward": 0.0, "done": done}
	if sc == "battle":
		return {"ok": false, "err": "战斗进行中，请用 bstep 推进", "obs": _obs(),
				"reward": 0.0, "done": done}
	var o: Dictionary = opts[idx]
	var fp0 := _fp()
	var r0 := ret
	ret = 0.0
	# ── R1023：上限与遗物的增量必须单独给分 ──
	# 现场证据（diag_macro 实拍一层商店）：策略连买三次「+5 最大生命」（150 金），
	# 血 53/75 → 63/85，而 `R_HP_PER_PCT` 量的是**百分比** —— 71% → 74%，
	# 几乎不动。于是「花钱变强」这件事在回报里完全不可见，只留下了金币的罚分。
	# 另一条证据：整局下来信物恒为 0，而分类别评估显示 Boss 胜率对「这管血」极度敏感
	# （同一卡组 62 血 10% → 130 血 36%），遗物/上限正是血量的来源。
	var max0: int = RunState.max_hp
	var rel0: int = RunState.relics.size()
	var clr0: int = RunState.cleared_ids.size()
	_apply(o)
	step_i += 1
	_refresh()
	var dmax: int = int(RunState.max_hp) - max0
	if dmax > 0:
		ret += float(dmax) * R_MAXHP_PER_POINT
	var drel: int = int(RunState.relics.size()) - rel0
	if drel > 0:
		ret += float(drel) * R_RELIC
	# R1025：每一步都有极小的代价（见 R_STEP 注释），让「原地打转」不再免费
	ret += R_STEP
	# R1025：走了 60 步还没踏进任何新房间 → 判定停滞并结算（见 R_STALL_LIMIT）
	if not done:
		if int(RunState.cleared_ids.size()) > clr0:
			_stall = 0
		else:
			_stall += 1
			if _stall >= R_STALL_LIMIT:
				_finish("cut", "连续 %d 步没有推进新房间（原地打转）" % _stall)
	# 兜底：动作成功但**局面一点没变**（奖励领不掉 / 面板清不掉之类）→ 计空转。
	# 连续空转说明状态机卡在某个处理不掉的待办上，继续跑只会白烧 rollout。
	if not done and _fp() == fp0:
		_noop_streak += 1
		# R1032：这一项点了等于没点 —— 记进名单，下一轮不再摆到策略面前。
		# 只靠熔断（12 次）是不够的：那 12 次决策是纯浪费，而且整局会因此被判死。
		_noop_dead[_opt_key(o)] = true
		_drop_noop_opts()
		if _noop_streak >= 12:
			_finish("cut", "连续 12 次动作没有改变任何状态（原地空转）")
	else:
		_noop_streak = 0
		_noop_dead.clear()   # 局面动了 = 换了一个处境，旧名单不再适用
	if not done and step_i >= MAX_DECISIONS:
		_finish("cut", "超步数截断（%d 次决策）" % step_i)
	return {"ok": true, "obs": _obs(), "reward": ret, "done": done,
			"took": o.get("label", ""), "acc": r0}


## 战斗内一步（`battle="ext"`）。动作语义与 `env_server` 协议逐字相同
## （play/spell/effect/attack/move/end/pick），唯一的实现是 `battle_driver`。
##
## 奖励口径与 `battle_driver` 一致但**归一化除数用进场时的上限**：整局里上限会变
## （鸭梨抬高上限），用当前值会让「同一口血」在不同时刻折算成不同分数。
func _do_bstep(arr: Array) -> Dictionary:
	if done or sc != "battle" or _drv == null:
		return {"ok": false, "err": "现在不在战斗里（scene=%s）" % sc,
				"obs": _obs(), "reward": 0.0, "done": done}
	var r0 := ret
	ret = 0.0
	var r: Dictionary = _drv.step(arr if arr is Array else [])
	if not bool(r.get("ok", true)):
		ret = r0
		return {"ok": false, "err": str(r.get("err", "非法动作")), "obs": _obs(),
				"reward": 0.0, "done": done}
	# 用「相对进场血量的净损失」而不是「本步掉了多少」：战斗内回血时，
	# 净损失会退回去，奖励随之回吐 —— 这样整场战斗的累计奖励恒等于净掉血，
	# 与 auto 模式（一次性按净掉血算）完全同口径。
	var new_loss: int = _battle_hp0 - int(_drv.env.state.hp_self)
	ret += -float(new_loss - _battle_prev_loss) / float(_battle_max0) * 100.0 \
			* R_HP_PER_PCT * _battle_w
	_battle_prev_loss = new_loss
	var ended: bool = bool(_drv.done())
	if ended:
		_settle_battle()
		_refresh()
		return {"ok": true, "obs": _obs(), "reward": ret, "done": done,
				"battle_done": true, "took": "battle_end"}
	sc = "battle"
	opts = []
	return {"ok": true, "obs": _obs(), "reward": ret, "done": false,
			"battle_done": false, "took": str(arr[0]) if arr is Array and arr.size() > 0 else ""}


## 推进到「下一个需要决策的点」。
##
## 为什么是一个**循环**而不是一条直线：很多动作不产生决策，只产生「新的自动流程」
## —— 走进宝箱 → 入队奖励 → 要给选项；打完一场 → 可能掉道具/卡 → 要给选项；
## Boss 打完 → 换层 → 又要选开局道具。一次 `step` 之后可能连跑三四段。
## 每一轮由 `_resolve_once()` 判断「现在就停 / 还要继续」，停不下来就收局兜底。
func _refresh() -> void:
	_release_scenes_if_idle()
	for _pass in 80:
		if _resolve_once():
			return
	_finish("lose", "状态机无法推进（80 轮没有停在决策点）")


## 返回 true = 已经停在决策点（opts 就绪）；false = 又推进了一步，需要再跑一轮。
func _resolve_once() -> bool:
	if done:
		sc = "over"
		opts = []
		return true
	if not RunState.run_active:
		_finish("lose", "整局已结束")
		return true
	# ⓪ 战斗进行中（外部求解器驱动）—— 停在这里，由 bstep 一步一步推
	if sc == "battle" and _drv != null and not _drv.done():
		opts = []
		return true
	# ① 待领奖励（战斗 / 宝箱 / 事件入队的都在这里）—— R340：本批没处理完不许跳场景
	if RunState.pending_reward_count() > 0:
		sc = "reward"
		opts = _reward_opts()
		if not opts.is_empty():
			return true
		RunState.clear_pending_rewards()
		return false
	# ② 待选卡的即时道具 / 事件卡组操作（R216 的唯一判据口）
	if RunState.waiting_pick_scene() != "":
		sc = "deck"
		opts = _deck_opts()
		if not opts.is_empty():
			return true
		# 一张都删不了 / 没有候选项 → 与真场景同口径：就地收掉待办
		RunState.pending_deck_edit = ""
		RunState.pending_relic = -1
		return false
	# ③ 开局 / 换层的道具三选一
	if not RunState.relic_choice.is_empty():
		sc = "relic"
		opts = _relic_opts()
		if not opts.is_empty():
			return true
		RunState.relic_choice = []
		return false
	# ④ 本层 Boss 已打完 → 换层 / 终局
	# ⚠️ 先判「还有没有下一层」：三层 Boss 打完 = 通关；二层打完但三层上锁 = 胜利？
	if RunState.boss_beaten:
		var nxt := GameLayers.next_layer(RunState.current_layer)
		if nxt <= 0:
			_finish("clear", "通关")
			return true
		_next_layer()
		return false
	# ⑤ 巧克力见底 → 入夜 Boss 战（真游戏在回地图后触发，这里同样在回地图时做）
	if RunState.boss_pending and RunState.chocolate <= 0 \
			and RunState.current_layer != GameLayers.LAYER_THREE:
		RunState.boss_pending = false
		RunState.pending_level = RunState.boss_level()
		RunState.pending_node = {"type": "boss"}
		_run_battle_now()
		return false
	# ⑥ 已经停在真实场景里（事件 / 商店）—— 保持当前选项，别被地图覆盖
	if sc == "event" and _ev != null and not opts.is_empty():
		return true
	if sc == "shop" and _shop != null and not opts.is_empty():
		return true
	if sc == "shop_pick" and _shop != null and not opts.is_empty():
		return true
	# ⑦ 常规地图
	_enter_map()
	return not opts.is_empty()


func _enter_map() -> void:
	sc = "map"
	opts = []
	# 第三层起点 = 补给点（走到起点格就回满，真游戏同口径）
	if RunState.current_layer == GameLayers.LAYER_THREE:
		var cell0 := RunState.current_node()
		if str(cell0.get("type", "")) == "start":
			RunState.heal(RunState.max_hp - RunState.hp)
	for c: Dictionary in RunState.available_nodes():
		var id := int(c.get("id", -1))
		var dt := RogueMap.display_type(c)
		var known := RunState.known_node(id)
		opts.append({
			"i": opts.size(), "kind": "move", "id": id, "type": dt,
			"revealed": 1 if bool(c.get("revealed", false)) else 0,
			"hidden": 1 if bool(c.get("hidden", false)) else 0,
			"known": 1 if known else 0,
			"row": int(c.get("row", 0)), "col": int(c.get("col", 0)),
			"cleared": 1 if RunState.cleared_ids.has(id) else 0,
			"dist_next": _dist_unexplored_from(id),
			"label": "走进 %s" % _type_cn(dt),
		})
	# R1032：**已走过的房间不上桌**。
	# `_enter_node` 走进旧房间会自动沿最短路穿过、直到踏进新房间为止（R1025 的防呆），
	# 于是「走进 店（已走过）」这个选项的标签是**店**、实际却把你送到下一间新房 ——
	# 标签与实际结果不符，网络学到的是一堆噪声。实测（`probe_death_trace`，10 局）：
	# 一层只有 6 个房间（`COLS=7`、起点占第 0 列），却走出了 12~13 次地图决策，
	# 多出来的一半全是「在旧房间之间折返」。
	# 注意：**全部邻居都走过时必须退回原样**，否则 `_finish("lose", "原地无路可走")`
	# 会把「一格都没走错」的局判成失败。
	var fresh: Array = []
	for e: Dictionary in opts:
		if int(e.get("cleared", 0)) == 0:
			fresh.append(e)
	if not fresh.is_empty():
		opts = fresh
	for i: int in opts.size():
		opts[i]["i"] = i
	if opts.is_empty():
		# 无路可走（生成约束下不该发生）→ 直接结算，别把智能体钉死
		_finish("lose", "原地无路可走")


func _type_cn(t: String) -> String:
	return str(RogueMap.TYPE_LABELS.get(t, t))


# ────────────────────────────────────────────────────────────── 选项执行
func _apply(o: Dictionary) -> void:
	match str(o.get("kind", "")):
		"move":
			_enter_node(int(o["id"]))
		"reward":
			_do_reward(o)
		"deck":
			_do_deck(int(o["id"]))
		"relic":
			RunState.choose_start_relic(int(o["id"]))
			RunState.relic_choice = []
		"event":
			_do_event(str(o["act"]))
		"shop":
			# 同一个 kind，两种子状态：货架 / 选卡第二步
			if sc == "shop_pick":
				_do_shop_pick(o)
			else:
				_do_shop(o)
		_:
			push_error("[run] 未知选项 %s" % str(o.get("kind", "")))


## 走进一格：逐个照抄 `map_scene._commit_enter` + `_dispatch_node` 的判定顺序。
##
## R1025：**穿过已走过的房间**（对齐真游戏 `RunState.whisper_pick` 的口径）。
## 真游戏里走进已走过的房间「什么都不会发生」，鸭之低语甚至把它写成
## 「一路穿过走过的旧房间，直到踏进没走过的那间为止」（见 whisper_pick 注释 ①②③）。
## 仿真器原来把这一步当成**一次决策**，于是「在两个已走过房间之间来回跳」成了
## 合法、零消耗、零变化的动作。实测（新奖励口径、24 局）：19 局在同一个节点对上
## 转满 60 步被判停滞，末态 `phi=-3`（新房间就在 3 步外）、血还是满的 ——
## 它不缺路，缺的只是「别把这些空动作摆到策略面前」。
## 现在：走进已走过的房间就自动沿 BFS 最短路继续走，直到踏进新房间为止。
func _enter_node(id: int) -> void:
	var guard := 0
	var entered_new := false
	while id >= 0 and guard < 40:
		guard += 1
		var cell0 := RunState.cell_of(id)
		if cell0.is_empty():
			return
		var res := RunState.advance(id)
		if not bool(res.get("ok", false)):
			return
		if bool(res.get("is_new", false)):
			entered_new = true
			break
		# 已走过：什么都不发生（真游戏同口径）→ 朝最近的未探索格再走一步
		id = _step_toward_frontier()
	if not entered_new:
		return
	var cell := RunState.cell_of(RunState.current_node_id)
	var dk := RunState.delivery_override_kind()
	if dk != "" and str(cell.get("type", "")) == "event":
		cell = cell.duplicate()
		cell["event_kind"] = dk
	RunState.pending_node = cell
	var dt := RogueMap.display_type(cell)
	match dt:
		"battle", "elite", "boss":
			RunState.pending_level = RunState.next_level(cell)
			_run_battle_now()
		"rest", "event":
			_open_event()
		"chest":
			RunState.gain_gold(50)
			RunState.queue_card_reward("normal")
		"bigchest":
			RunState.grant_bigchest()
		"shop":
			_open_shop()
		"start":
			pass
		_:
			# 未知房：`advance` 已揭示真实类型 —— 再走一次分流
			RunState.complete_current()


# ────────────────────────────────────────────────────────────── 战斗
func _run_battle_now() -> void:
	var lvl: Dictionary = RunState.pending_level
	if lvl.is_empty():
		RunState.complete_current()
		return
	var deck := RunState.build_deck(repo)
	var seed_v := RunState.next_battle_seed()
	_drv = DRIVER.new_from_run(repo, lvl, deck, RunState.hp, RunState.max_hp, seed_v)
	# 进场快照：掉血按「进场时的上限」归一化（整局里上限会被道具抬高，用当前值
	# 会让同一口血在不同时刻折算成不同分数）
	_battle_hp0 = RunState.hp
	_battle_max0 = maxi(1, RunState.max_hp)
	_battle_w = float(ROOM_WEIGHT.get(str(RunState.pending_node.get("type", "")), 1.0))
	_battle_prev_loss = 0
	if not _auto_battle:
		sc = "battle"
		opts = []
		return
	var guard := 0
	while not _drv.done() and guard < 4000:
		guard += 1
		var acts: Array = _drv.legal()
		if acts.is_empty():
			break
		_drv.step(_pick_battle_action(acts))
	_settle_battle()


## 战斗收尾：读结果 → 落账 → 释放驱动器。
## `auto` / `ext` 两条路共用这一段 —— 「谁打的」不能影响「打完之后世界怎么变」。
func _settle_battle() -> void:
	var eng = _drv.env.engine
	var win: bool = bool(eng.over and eng.result == "胜利")
	var hp1: int = maxi(0, eng.state.hp_self)
	var max1: int = int(eng.state.max_hp_self)
	var lvl: Dictionary = RunState.pending_level
	# ext 模式已在每个 bstep 里按净差量累计，这里再补一次总账就会把同一口血扣两遍。
	if _auto_battle:
		ret += -float(_battle_hp0 - hp1) / float(_battle_max0) * 100.0 \
				* R_HP_PER_PCT * _battle_w
	_battles += 1
	if win:
		_battles_won += 1
	# 按种类记账（见 `_stats` 的注释）。掉血用「净掉血 / 进场上限」的累计比，
	# 不走单场平均 —— 上限会被道具抬高，单场百分比直接平均会偏。
	var key := str(RunState.pending_node.get("type", "battle"))
	var s: Dictionary = _stats.get(key, {"n": 0, "won": 0, "loss": 0, "max": 0})
	s["n"] = int(s["n"]) + 1
	if win:
		s["won"] = int(s["won"]) + 1
	s["loss"] = int(s["loss"]) + maxi(0, _battle_hp0 - hp1)
	s["max"] = int(s["max"]) + _battle_max0
	_stats[key] = s
	_last_battle = "%s %s(%d)" % ["胜" if win else "负", str(lvl.get("name", "?")), hp1]
	_after_battle(win, hp1, max1, int(eng.state.self_hp_damage_taken))
	_drv = null


## 战斗内的临时策略（`--battle=greedy`）。
## ⚠️ 这**不是**训练目标，只是「把整局跑得下去」的兜底策略：局外环境必须能打完整局，
##    才谈得上训练局外决策。真正的战斗策略是 R1004 那个 PPO（或以后的搜索），
##    接进来的方式见记忆 §8（外部求解器钩子）。
##
## 比纯「取第一个」多做一件事：**攻击目标选择** —— 优先能一击斩杀的目标，
## 其次血量最低的目标。纯索引策略永远打「第一个敌人格」，对多单位局面明显吃亏。
func _pick_battle_action(acts: Array) -> Array:
	if str(acts[0][0]) == "pick":
		return acts[0]
	var attacks := []
	var plays := []
	var moves := []
	for a: Array in acts:
		match str(a[0]):
			"attack": attacks.append(a)
			"play", "spell", "effect": plays.append(a)
			"move": moves.append(a)
			"end": pass
	# ① 免费且立即见效：能斩杀就先斩杀
	var lethal: Variant = _lethal_attack(attacks)
	if lethal != null:
		return lethal
	# ② 出牌（建立场面 / 抽牌 / 上增益）
	if not plays.is_empty():
		return plays[0]
	# ③ 攻击：打最容易被清掉的那只
	if not attacks.is_empty():
		return _weakest_attack(attacks)
	# ④ 没得打就靠近（近战才需要），否则结束回合
	if not moves.is_empty():
		return moves[0]
	return ["end", 0, 0]


func _target_of(a: Array):
	var dst := Vector2i(int(a[2]) / 3, int(a[2]) % 3)
	return _drv.env.state.unit_at(dst)


func _lethal_attack(attacks: Array) -> Variant:
	for a: Array in attacks:
		var u = _target_of(a)
		if u == null:
			continue
		var src := Vector2i(int(a[1]) / 3, int(a[1]) % 3)
		var me = _drv.env.state.unit_at(src)
		if me == null:
			continue
		if me.effective_power() >= u.health:
			return a
	return null


func _weakest_attack(attacks: Array) -> Array:
	var best: Array = attacks[0]
	var best_hp := 1 << 30
	for a: Array in attacks:
		var u = _target_of(a)
		if u == null:
			continue
		if u.health < best_hp:
			best_hp = u.health
			best = a
	return best


## 战后落账：照抄 `battle_scene._show_over()` 的 run 分支（去掉演出 / 存档 / 成就）。
## ⚠️ 有意省略三件事，都不影响规则：① `RunState.record_battle`（每场重写整份
##    战斗记录文件，训练里纯统计）② `RunRecord` 局记录 ③ 成就 / 解锁计数。
func _after_battle(win: bool, hp1: int, max1: int, taken: int) -> void:
	var lvl: Dictionary = RunState.pending_level
	var tier := int(lvl.get("tier", -1))
	var node_type := str(RunState.pending_node.get("type", ""))
	if not win:
		RunState.hp = 0
		_finish("lose", "战斗失败：%s" % str(lvl.get("name", "?")))
		return
	RunState.hp = maxi(0, hp1)
	RunState.heal(RunState.battle_win_heal())
	# 鸭梨（6019）等会在战斗内抬高上限 —— 写回 run（真游戏同口径）
	RunState.max_hp = maxi(RunState.max_hp, max1)
	# 止血绷带（6029）：本场受伤合计 > 阈值 → 本层下次休息额外回血
	if RunState.has_relic(RunState.BANDAGE_RELIC_ID) and taken > RunState.BANDAGE_THRESHOLD:
		RunState.bandage_add(RunState.BANDAGE_HEAL)
	RunState.on_battle_won(node_type)
	var boss := tier == GameLevels.TIER_BOSS
	var gold := RunState.gold_for_tier(tier)
	if gold > 0:
		RunState.gain_gold(gold)
	var rabbit := RunState.rabbit_foot_gold()
	if rabbit > 0:
		RunState.gain_gold(rabbit)
	var deck_gold := RunState.battle_end_card_gold(repo)
	if deck_gold > 0:
		RunState.gain_gold(deck_gold)
	RunState.reward_type = "boss" if boss else "normal"
	var dropped := RunState.offer_relic_drop(node_type)
	if dropped > 0:
		RunState.queue_relic_reward(dropped)
	var tool := RunState.roll_battle_tool_drop()
	if tool > 0:
		RunState.queue_tool_reward(tool)
	# 第二层 Boss + 三层上锁 → 那组普通卡牌奖励换成信物「完美螺钉」
	if boss and RunState.current_layer == GameLayers.LAYER_TWO and RunState.third_layer_locked():
		RunState.gain_key(RunState.SCREW_RELIC_ID)
	else:
		RunState.queue_battle_card_rewards(RunState.reward_type, str(lvl.get("kind", "battle")))
	if node_type == "elite" and not boss:
		RunState.queue_elite_bonus()
	if boss:
		RunState.queue_card_reward("epic")
		RunState.mark_boss_beaten()
	RunState.complete_current()


## 选项里的「这张卡是什么」—— 网络要按数值判断选哪张，不能只给卡名。
## 与单场编码保持同一套字段名（cost/pow/hp/ckind），两条链路共用一套口径。
func _card_feat(c: CardData) -> Dictionary:
	if c == null:
		return {}
	return {"card": c.id, "cost": c.cost, "pow": c.power, "hp": c.health,
			"ckind": c.kind, "rng": c.attack_range}


# ────────────────────────────────────────────────────────────── 奖励
func _reward_opts() -> Array:
	var out := []
	for idx in RunState.pending_rewards.size():
		var e: Dictionary = RunState.pending_rewards[idx]
		if str(e.get("state", RunState.REWARD_PENDING)) != RunState.REWARD_PENDING:
			continue
		var kind := str(e.get("kind", ""))
		if kind == "cards":
			var cands: Array = e.get("candidates", [])
			for ci in cands.size():
				var cid := int(cands[ci])
				var c := repo.get_card(cid)
				var e_pick := {
					"i": out.size(), "kind": "reward", "op": "pick",
					"entry": idx, "card": cid, "rarity": int(c.rarity) if c != null else 0,
					"label": "选卡「%s」" % (c.card_name if c != null else str(cid)),
				}
				e_pick.merge(_card_feat(c), true)
				out.append(e_pick)
			out.append({"i": out.size(), "kind": "reward", "op": "skip", "entry": idx,
					"label": "放弃这组卡"})
		elif kind == "deck_delete":
			for di in RunState.deck_ids.size():
				if not RunState.deck_deletable(di):
					continue
				var dc := repo.get_card(int(RunState.deck_ids[di]))
				out.append({
					"i": out.size(), "kind": "reward", "op": "delete",
					"entry": idx, "deck": di,
					"label": "删掉「%s」" % (dc.card_name if dc != null else "?"),
				})
			out.append({"i": out.size(), "kind": "reward", "op": "skip", "entry": idx,
					"label": "放弃删卡"})
		elif kind == "relic":
			var rid := int(e.get("id", 0))
			out.append({"i": out.size(), "kind": "reward", "op": "claim", "entry": idx,
					"relic": rid, "label": "领取道具「%s」" % RunState.relic_display_name(rid)})
			out.append({"i": out.size(), "kind": "reward", "op": "skip", "entry": idx,
					"label": "放弃「%s」" % RunState.relic_display_name(rid)})
		elif kind == "tool":
			out.append({"i": out.size(), "kind": "reward", "op": "claim", "entry": idx,
					"label": "领取工具"})
			out.append({"i": out.size(), "kind": "reward", "op": "skip", "entry": idx,
					"label": "放弃工具"})
		elif kind == "relic_or_key":
			# R543 / 真游戏 `reward_panel.gd::_claim_key_choice(take_key)`：大宝箱的
			# 「奖励道具 / 生命之种」二选一。仿真器原来把它压成一条「领取」，而
			# `claim_pending_reward()` 不认这个 kind（内部直接转 `skip_key_choice`），
			# 于是 6062 在仿真里**没有任何获取路径** → strict-keys 恒 2/3、数学上不可通关。
			# 这里按真实面板展开成三条：拿道具 / 拿种子 / 放弃。
			var rid2 := int(e.get("relic_id", -1))
			if rid2 > 0:
				out.append({"i": out.size(), "kind": "reward", "op": "claim",
						"entry": idx, "relic": rid2, "take_key": false,
						"label": "领取道具「%s」" % RunState.relic_display_name(rid2)})
			var kid := int(e.get("key_id", RunState.SEED_RELIC_ID))
			out.append({"i": out.size(), "kind": "reward", "op": "claim",
					"entry": idx, "relic": kid, "take_key": true,
					"label": "领取信物「%s」" % RunState.relic_display_name(kid)})
			out.append({"i": out.size(), "kind": "reward", "op": "skip", "entry": idx,
					"label": "放弃二选一"})
		else:
			# 金币 / 最大生命 / 核心兑换等：点开就是领
			out.append({"i": out.size(), "kind": "reward", "op": "claim", "entry": idx,
					"label": "领取「%s」" % kind})
	if out.is_empty():
		# 队列里全是已处理条目 → 清空，回到地图
		RunState.clear_pending_rewards()
	return out


func _do_reward(o: Dictionary) -> void:
	var idx := int(o.get("entry", -1))
	var ok := false
	match str(o.get("op", "")):
		"pick":
			ok = bool(RunState.pick_pending_card(idx, int(o.get("card", 0))))
		"delete":
			ok = bool(RunState.claim_deck_delete_reward(idx, int(o.get("deck", 0))))
		"claim":
			# 大宝箱二选一带 `take_key`（true=生命之种 / false=奖励道具）；
			# 其余「点开就是领」的条目没有这个字段，仍走统一领取。
			if o.has("take_key"):
				ok = bool(RunState.claim_key_choice(idx, bool(o.get("take_key"))))
			else:
				ok = bool(RunState.claim_pending_reward(idx))
		"skip":
			ok = bool(RunState.skip_pending_reward(idx))
	# ⚠️ 领取/选择**都可能被拒**（R1006 实测）：工具栏满时 `claim_pending_reward`
	#    的 `gain_trap` 返回 false、条目仍是 pending，于是奖励面板永远给同一个
	#    「领取工具」—— 随机基线在那一格原地转了 279 步。真游戏里玩家这时只能
	#    「放弃」，所以这里同口径：本条处理不掉就置为已放弃，绝不让队列卡住。
	if not ok:
		RunState.skip_pending_reward(idx)
	if RunState.pending_reward_count() == 0:
		RunState.clear_pending_rewards()


# ────────────────────────────────────────────────────────────── 卡组编辑（即时道具 / 事件）
## 用真实 `deck_edit.tscn` 的 `_apply(pick)`：四种模式（遗忘 / 锻造 / 旧换新 / 以卡易物）
## 加三种即时道具（鸭血 6024 / 源数之力 6002 / 失忆药水 6004）的落点全在那一个函数里。
## `_cards` 与 `RunState.deck_ids` 一一对应，所以选项下标 = 卡组下标。
func _deck_opts() -> Array:
	if _deck == null:
		var ps = load("res://scenes/deck_edit.tscn")
		if ps == null:
			return []
		_deck = ps.instantiate()
		root.add_child(_deck)
	var out := []
	var n := RunState.deck_ids.size()
	var remove_mode := bool(_deck.call("_is_remove_mode"))
	for di in n:
		if remove_mode and not RunState.deck_deletable(di):
			continue
		var c := repo.get_card(int(RunState.deck_ids[di]))
		var e_deck := {
			"i": out.size(), "kind": "deck", "id": di,
			"label": "选「%s」" % (c.card_name if c != null else "?"),
		}
		e_deck.merge(_card_feat(c), true)
		out.append(e_deck)
	return out


func _do_deck(di: int) -> void:
	if _deck == null:
		return
	var pr0: int = RunState.pending_relic
	var mode := str(_deck.call("_mode"))
	# R1032：**鸭血（duplicate）没有 `_apply` 分支** —— 它在真场景里是「点卡选中 → 点确定」
	# 两步（`_on_confirm()` → `_apply_duplicate()`）。原来无条件调 `_apply`，
	# 于是 duplicte 那一页点哪张都**什么也不发生**，12 次后撞空转熔断。
	# 实测（`probe_death_trace`，10 局）：领到「鸭血」的那一局整局报废。
	if mode == "duplicate":
		_deck.call("_toggle_sel", di)
		_deck.call("_on_confirm")
	else:
		_deck.call("_apply", di)
	# 真游戏离开这一页时由 `map_scene` 收掉待办（`pending_relic = -1`）；仿真器没有那个场景，
	# `_release_scenes()` 又把收尾一起扔掉 —— 不收的话 `waiting_pick_scene()` 恒非空，
	# 同一页永远重开，比空转更彻底。只在这一步**真的成交**（`_done`）时收。
	if bool(_deck.get("_done")):
		RunState.pending_deck_edit = ""
		if pr0 > 0:
			RunState.pending_relic = -1
	# `_apply` 末尾会挂一个 Timer 等 1.4~2.1s 再转场 —— 这里立刻释放场景，
	# Timer 跟着消失，转场不会发生（状态机自己继续）。
	_release_scenes()


# ────────────────────────────────────────────────────────────── 事件 / 火堆
## 4 个固定动作按钮（真场景里就这 4 个：主选项 / 烤肉 / 第三选项 / 离开）。
## 只把**可见的**进选项 —— 隐藏按钮在真游戏里玩家也点不到。
func _open_event() -> void:
	var ps = load("res://scenes/event.tscn")
	if ps == null:
		RunState.complete_current()
		return
	_ev = ps.instantiate()
	root.add_child(_ev)
	sc = "event"
	opts = []
	var pairs := [["main", "Center/RestBtn", "_ui_main"], ["bbq", "Center/BBQBtn", "_ui_bbq"],
			["alt", "Center/AltBtn", "_ui_alt"], ["leave", "Center/LeaveBtn", "_ui_leave"]]
	for p: Array in pairs:
		var b: Button = _ev.get_node_or_null(str(p[1])) as Button
		# 看不见 / 点不动 = 玩家也点不到 —— 一律不进选项（否则会把「不可选」当成「可选」）
		if b == null or not b.visible or b.disabled:
			continue
		opts.append({
			"i": opts.size(), "kind": "event", "act": str(p[0]),
			"label": b.text,
		})
	if opts.is_empty():
		_ev.queue_free()
		_ev = null
		RunState.complete_current()


func _do_event(act: String) -> void:
	if _ev == null:
		return
	_goto_target = ""
	if act == "leave":
		# 与 `_on_leave()` 逐字等价，但不触发转场（它本来也只是「标记完成 + 回地图」）。
		RunState.complete_current()
	else:
		_ev.call("_ui_%s" % act)
	_release_scenes()


# ────────────────────────────────────────────────────────────── 商店
func _open_shop() -> void:
	var ps = load("res://scenes/shop.tscn")
	if ps == null:
		RunState.complete_current()
		return
	_shop = ps.instantiate()
	root.add_child(_shop)
	# R1030：`_pick_dead` 的键是**货位下标**，只对这一家店有意义。换店必须清空，
	# 否则上一家店放弃过的「第 2 行第 0 号附魔」会把新店的同一个货位一起标死。
	_pick_dead.clear()
	sc = "shop"
	_shop_opts()


## 构造商店选项（R1026 + R1032）。三条「不上桌」规则：
## ① 已卖掉的不上桌；
## ② **买不起的不上桌** —— 真游戏里这些按钮是灰的、点不动，仿真器却当成正常动作，
##    于是「买不起还连点」变成零变化的空操作，12 次后被判「原地空转」直接结算。
## ③ **点了也做不成的不上桌**（R1032）—— R1026 只挡了「钱不够」，实测还有三类：
##    工具栏满时的陷阱（`_buy_trap` 直接 return）、
##    卡组为空 / 持暗动力时的「删除一张卡」、
##    一张合格卡都没有的附魔（`pick_targets()` 空）。
##    每一类都让「点一下」= 零变化，12 次后撞空转熔断 —— `probe_death_trace` 实测
##    10 局里有 2 局是**满血 70/70 在商店被判原地空转**，整局白扔。
## 实测（`probe_ladder --battle ext`）：金 7 时还在连点 13 金的卡，8/8 局全死在这里，
## 于是端到端评估得到「0/8 通关、一局 20 步」的假结果。
## 另：原来选项只在**进店那一刻**构造一次，买完不重建 —— 卖掉的、买不起的一直留在
## 桌上，所以过滤必须放到这里、并在每次成交后重跑。
func _shop_opts() -> void:
	opts = []
	# 第一行：本职业奖励卡（3~5 张）
	var row1: Array = _shop.get("_row1")
	for i in row1.size():
		var e: Dictionary = row1[i]
		if bool(e.get("sold", false)):
			continue
		var c: CardData = e["card"]
		var price := int(_shop.call("_row1_price", e))
		var e_card := {"i": opts.size(), "kind": "shop", "op": "card", "row": 1, "slot": i,
				"price": price, "card": c.id,
				"label": "买卡「%s」%d 金" % [c.card_name, price]}
		e_card.merge(_card_feat(c), true)
		opts.append(e_card)
	# 第二行：附魔（左 3）+ 陷阱（右 2）
	var row2: Array = _shop.get("_row2")
	for i in row2.size():
		var e2: Dictionary = row2[i]
		if bool(e2.get("sold", false)):
			continue
		if str(e2.get("kind", "")) == "trap":
			# 满栏时真游戏把按钮置灰、点了只弹一句提示 —— 不是一个可成交的动作
			if RunState.trap_free_slots() <= 0:
				continue
			var t: TrapData = e2["trap"]
			var p2 := int(_shop.call("_shelf_price", int(t.price)))
			opts.append({"i": opts.size(), "kind": "shop", "op": "trap", "row": 2, "slot": i,
					"price": p2, "trap": int(t.id),
					"label": "买工具「%s」%d 金" % [t.trap_name, p2]})
		else:
			if _pick_dead.has("ench:%d" % i):
				continue
			# 没有任何一张能吃的卡 → 选卡页只剩「取消」＝零变化动作。
			# ⚠️ 必须**显式把附魔种类传进去**：`pick_targets()` 无参时读的是覆盖层状态，
			#    而货架阶段覆盖层还没打开 —— 恒返回空，会把所有附魔一刀切掉（实测
			#    `probe_shop_pick` 的 `pick2_seen` 从 137 掉到 0）。
			var eid := str((e2["ench"] as Dictionary).get("id", ""))
			if (_shop.call("pick_targets", eid) as Array).is_empty():
				continue
			var nm := str(_shop.call("_ench_name", e2))
			# R1030：附魔也标价。原来这个选项**没有 price**，于是 R1026 的「买不起不摆上桌」
			# 过滤直接放过它（price 缺失 = -1）—— 「金 0 还去点 25 金的附魔」又是白点一次。
			var pe := int(_shop.call("_shelf_price", int((e2["ench"] as Dictionary).get("price", 0))))
			opts.append({"i": opts.size(), "kind": "shop", "op": "ench", "row": 2, "slot": i,
					"price": pe, "ench": str((e2["ench"] as Dictionary).get("id", "")),
					"label": "附魔「%s」%d 金" % [nm, pe]})
	# 第三行：固定服务（删卡 / 最大生命 / 巧克力 / 屠戮匕首=信物）
	var row3: Array = _shop.get("_row3")
	for k in row3.size():
		var e3: Dictionary = row3[k]
		if bool(e3.get("sold", false)):
			continue
		if str(e3.get("key", "")) == "delete":
			# R1032：三种「点了也白点」的情况，逐条与 `_buy_row3` 的预检对齐
			if _pick_dead.has("delete:%d" % k):
				continue
			if not RunState.shop_delete_allowed():
				continue
			if RunState.deck_ids.is_empty():
				continue
			if (_shop.call("pick_targets", "", true) as Array).is_empty():
				continue
		var key := str(e3.get("key", ""))
		var p3 := int(_shop.call("_shelf_price", int(e3["price"]), key == "dagger"))
		opts.append({"i": opts.size(), "kind": "shop", "op": "service", "row": 3, "slot": k,
				"price": p3, "key": key,
				"label": "%s（%d 金）" % [str(e3.get("name", key)), p3]})
	# R1026：**买不起的东西不摆上桌**。真游戏里这些按钮是灰的、点不动；仿真器原来把
	# 它们列成正常可选项，于是「金币不够还连点购买」变成一次**零变化的空操作**。
	# 实测（`probe_ladder --battle ext`，8/8 局）：策略在商店把金花到 7 之后继续点
	# 13 金的卡，12 次没改变任何状态 → 被判「原地空转」直接结算。8 局全是这样死的，
	# 于是端到端评估得到「0/8 通关、一局只有 20 步」的**假结果** —— 死因是灰按钮
	# 占着一个动作位，不是策略不会玩。灰按钮本来就不该是一个动作。
	## 判据与 `shop_scene._can_pay()` 同源：盆还在就付得起，别把能买的挡掉（R1032）。
	var can_pay_gold := RunState.has_basin()
	var affordable: Array = []
	for e: Dictionary in opts:
		var pr := int(e.get("price", -1))
		if pr > 0 and not can_pay_gold and pr > RunState.gold:
			continue
		affordable.append(e)
	opts = affordable
	for i: int in opts.size():
		opts[i]["i"] = i
	opts.append({"i": opts.size(), "kind": "shop", "op": "leave", "label": "离开商店"})


func _do_shop(o: Dictionary) -> void:
	if _shop == null:
		return
	var op := str(o.get("op", ""))
	var slot := int(o.get("slot", -1))
	match op:
		"card":
			_shop.call("_buy_card", slot)
		"trap":
			_shop.call("_buy_trap", slot)
		"ench":
			# R1030：附魔要再选一张卡。真场景靠点坐标进场，headless 走 `_commit_pick(ci)`；
			# 「买下商品」≠「生效」，所以这里切到 shop_pick，而不是当场成交 / 当场放弃。
			_shop.call("_start_enchant", slot)
			if _enter_shop_pick("ench", slot):
				return
			# 没有一张合格卡（全是灰卡）：真游戏这一页只剩「取消」→ 商品就地作废
			_shop.call("_cancel_pick")
			_pick_dead["ench:%d" % slot] = true
			_mark_shelf_dead("row2", slot)
		"service":
			var key := str(o.get("key", ""))
			if key == "delete":
				_shop.call("_buy_row3", slot)
				if _enter_shop_pick("delete", slot):
					return
				_shop.call("_cancel_pick")
				_pick_dead["delete:%d" % slot] = true
				_mark_shelf_dead("row3", slot)
			else:
				_shop.call("_buy_row3", slot)
		"leave":
			RunState.complete_current()
			_release_scenes()
			sc = "map"
			opts = []
			return
	# 成交后立刻重建（R1026）：卖掉的、买不起的不能再留在桌上当空动作
	if sc == "shop":
		_shop_opts()


## 附魔 / 删卡的**第二步**：从卡组里挑一张（R1030 接上）。
##
## 为什么之前是缺口：真场景靠 `_pick_card_rect(i)` 的坐标命中，headless 下没有布局
## 尺寸 → 点不到 → 只能「收起状态、直接离开」，等于每次附魔/删卡都被**静默放弃**。
## 后果不是「少了一条动作」，而是**学出反向偏好**：选「附魔」的回报恒等于选「离开」，
## 于是 `run_stats.py` 里 ench / trap 的选择率精确地是 0% —— 策略学到的是「别碰」，
## 而不是「这东西没用」。R1030 把成交段抽成 `shop_scene._commit_pick(ci)`，这里就能
## 用下标走同一条路（同一份校验、同一份扣钱顺序）。
##
## `mode` = "ench" / "delete"；`slot` = 第 2/3 行的货位下标（作废标记要按它记）。
func _enter_shop_pick(mode: String, slot: int) -> bool:
	if _shop == null:
		return false
	# ⚠️ R1036：这里原来是无参 `pick_targets()` —— 等于**一律按附魔判据**筛目标。
	#   同 R1032 那次一摸一样：`_shop_opts` 里已经改成显式传参（附魔传 ench_id、
	#   删卡传 deleting=true），这里忘了跟上。后果不是「少一个选项」，而是
	#   **删卡永远成交不了**：`_buy_row3` 只置 `_deleting=true`、不扣钱，
	#   回来 `pick_targets()` 按附魔规则算出一个空/错的集合 → 返回 false →
	#   `_cancel_pick()`；而 `_pick_dead` 这一路又没能把商品摘掉，
	#   于是「删除一张卡」原地重摆，点满 12 次被判空转、整局白扔。
	#   实拍（`diag_macro`，s15 权重，一层商店，金 70 / 牌 17）：
	#   步 11~22 连点删除卡 12 次，血 64/75 满着，结局「连续 12 次动作没有改变任何状态」。
	var ts: Array = []
	if mode == "delete":
		ts = _shop.call("pick_targets", "", true)
	else:
		# 附魔的第二步也必须把**这一件**附魔的 id 传进去（判据同 `_shop_opts`）。
		var eid := ""
		var row2 = _shop.get("_row2")
		if row2 is Array and slot >= 0 and slot < (row2 as Array).size():
			var e2: Dictionary = row2[slot]
			if e2.get("ench") is Dictionary:
				eid = str((e2["ench"] as Dictionary).get("id", ""))
		ts = _shop.call("pick_targets", eid)
	if ts.is_empty():
		return false          # 一张合格卡都没有 → 交给调用方当场作废
	sc = "shop_pick"
	opts = []
	for t: Dictionary in ts:
		var e := {
			"i": opts.size(), "kind": "shop", "op": "pick2",
			"mode": mode, "slot": slot,
			"ci": int(t.get("ci", -1)), "id": int(t.get("idx", -1)),
			"pos": int(t.get("pos", 0)), "deck_n": int(t.get("deck_n", 0)),
			"mod": 1 if bool(t.get("mod", false)) else 0,
			"ench": str(t.get("ench", "")),
			"card": int(t.get("card", 0)),
			"label": str(t.get("label", "选这张")),
		}
		for k in ["cost", "pow", "hp", "rng", "rarity", "ckind"]:
			e[k] = t.get(k, 0)
		opts.append(e)
	opts.append({"i": opts.size(), "kind": "shop", "op": "pick_cancel",
			"mode": mode, "slot": slot,
			"label": "放弃这次%s" % ("附魔" if mode == "ench" else "删卡")})
	return true


## 把某个商品在**本店内存里**标成售罄（不写存档）。`row` = "row2"（附魔/陷阱）/"row3"（服务）。
##
## ⚠️ R1036：`_pick_dead` 是按 "delete:<row3 下标>" 这种字符串键查的，一旦哪天
##   选项重排、字段漂移让键对不上，失败的商品就原地重摆，点满 12 次被判空转 ——
##   s15 实拍（`diag_macro`，一层商店，血 64/75、金 70、牌 17）：步 11~22 连点
##   「删除一张卡」12 次，金与牌数纹丝不动，结局「连续 12 次动作没有改变任何状态」。
##   这道保险**不依赖键**：`_shop_opts` 每个行循环的第一句就是 `if sold: continue`。
##   ⚠️ 只改内存里的行数据，**不调 `_sync_shop_state()`** —— 存档里的售罄位不该被
##   一个「没成交」的商品污染（`_restore_shop` 会按 key 反查，写进去会漂到别家店）。
func _mark_shelf_dead(row: String, slot: int) -> void:
	if _shop == null:
		return
	var arr = _shop.get("_%s" % row)
	if not (arr is Array) or slot < 0 or slot >= (arr as Array).size():
		return
	var e = (arr as Array)[slot]
	if e is Dictionary:
		(e as Dictionary)["sold"] = true


## 选卡第二步的动作落地。两种结果都要**回货架重建选项**（R1026 的同一条规矩：
## 变化过的东西不能留在桌上），且失败与放弃都要把该商品标死（见 `_pick_dead`）。
func _do_shop_pick(o: Dictionary) -> void:
	if _shop == null:
		return
	var mode := str(o.get("mode", ""))
	var slot := int(o.get("slot", -1))
	var key := "%s:%d" % [mode, slot]
	var ok := false
	if str(o.get("op", "")) == "pick_cancel":
		_shop.call("_cancel_pick")
	else:
		ok = bool(_shop.call("_commit_pick", int(o.get("ci", -1))))
		if not ok:
			_shop.call("_cancel_pick")   # 预检拦下（钱不够 / 带锁 / 已附魔）
	if not ok:
		_pick_dead[key] = true
	sc = "shop"
	_shop_opts()


func _relic_opts() -> Array:
	var out := []
	for rid in RunState.relic_choice:
		out.append({"i": out.size(), "kind": "relic", "id": int(rid),
				"label": "开局道具「%s」" % RunState.relic_display_name(int(rid))})
	return out


# ────────────────────────────────────────────────────────────── 换层 / 终局
func _next_layer() -> void:
	var nxt := GameLayers.next_layer(RunState.current_layer)
	if nxt == GameLayers.LAYER_THREE and (not RunState.can_enter_third_layer() \
			or (strict_keys and not RunState.has_all_keys())):
		# 二层打完、三层上锁且信物不齐：真游戏结算标题是「胜利？」（near +10）。
		# 店长 12-10：这条分支 win 直接判 0——result 文本标「判负」，
		# 让 startswith("通关") / startswith("胜利？") 都为 false（macro_ppo 的 0.5 半胜也归零）。
		# 但 kind 仍是 near：前面二层攒的小分照拿，判负与前面的奖励无关，不倒扣成 R_LOSE。
		if strict_keys:
			_finish("near", "判负：未凑齐 3 信物进三层（信物 %d/3）" % RunState.key_relics.size())
		else:
			_finish("near", "胜利？（三层未开放：信物 %d/3）" % RunState.key_relics.size())
		return
	RunState.advance_layer(nxt)
	ret += R_LAYER_STEP
	sc = "map"
	opts = []


## 结束整局。`kind` 决定终局学分与结果串，别用字符串匹配去猜（旧写法就这么错了一次）。
func _finish(kind: String, text: String) -> void:
	done = true
	result = text
	sc = "over"
	opts = []
	match kind:
		"clear":
			ret += R_CLEAR
		"near":
			ret += R_NEAR
		"cut":
			ret += R_CUT
		_:
			ret += R_LOSE
	# 期末金币作废（见 R_GOLD_LEFT）：不清零 RunState，只折算进回报
	ret -= R_GOLD_LEFT * float(RunState.gold)
	RunState.run_active = false


# ══════════════════════════════════════════════════════════════ 观测
func _release_scenes_if_idle() -> void:
	## 保留钩子：真实场景只在它自己的决策态里常驻，切到别的态就该释放。
	## 目前释放统一走 `_release_scenes()`（每次决策后立即调用），这里只做兜底。
	if sc != "event" and _ev != null:
		_ev.queue_free()
		_ev = null
	if sc != "shop" and sc != "shop_pick" and _shop != null:
		# ⚠️ R1030：`shop_pick`（附魔/删卡的选卡页）也必须留住商店场景。
		#    原来只认 `sc == "shop"`，于是「买下附魔 → 进选卡页」的**下一步**就被
		#    这里 queue_free 掉，`_resolve_once` 随即判「没有商店」→ 退回地图。
		#    症状极隐蔽：`pick2` 选项一次都没出现过（不是崩，是这一步被静默吞掉）。
		_shop.queue_free()
		_shop = null
	if sc != "deck" and _deck != null:
		_deck.queue_free()
		_deck = null


func _release_scenes() -> void:
	for n in [_ev, _shop, _deck]:
		if n != null and is_instance_valid(n):
			n.queue_free()
	_ev = null
	_shop = null
	_deck = null
	if current_scene != null:
		current_scene.queue_free()
		current_scene = null


## 选项的唯一标识：**只取「点哪个按钮」相关的字段**，不含价格/血量这些会变的量。
## 同一张卡在下一轮里价格可能变（难度加价），但「点它」还是同一个动作。
func _opt_key(o: Dictionary) -> String:
	return "%s|%s|%s|%s|%s|%s" % [sc, str(o.get("kind", "")), str(o.get("id", "")),
			str(o.get("slot", "")), str(o.get("op", "")), str(o.get("act", ""))]


## 把名单里的选项从当前 `opts` 摘掉并重排下标。
## 摘到只剩一项就停手：全摘空会让状态机无路可走（那才是真的死）。
func _drop_noop_opts() -> void:
	if opts.size() <= 1:
		return
	var keep: Array = []
	for e: Dictionary in opts:
		if _noop_dead.has(_opt_key(e)):
			continue
		keep.append(e)
	if keep.is_empty() or keep.size() == opts.size():
		return
	opts = keep
	for i: int in opts.size():
		opts[i]["i"] = i


## 势能：当前格到「最近的未探索格」的步数（取负）。全探索完 = 0。
##
## 为什么需要它：局外的原始奖励里「推进一层 +10 / 通关 +50」离决策点太远
## （一局要 40~60 步），GAE 的有效视野只有 ~20 步 —— 于是策略只看得见「打输 −3、
## 掉血为负」，学会了在已走过的格子之间来回走（实测 150 步里 145 步走进已走过格），
## 靠「不打架」把分数保住。这是彻底的死局。
##
## 势能型塑形（Ng 1999）在数学上**不改变最优策略**，只把「离未探索区还有多远」
## 这个信息变成每步都有的稠密信号：走近 +1、走远 −1。它不告诉智能体该进哪个房，
## 只告诉它「你在浪费步数」。
func _phi() -> int:
	if RunState.current_node_id < 0:
		return 0
	var dist: Dictionary = RogueMap.steps_from(RunState.map_cells, RunState.current_node_id)
	var best := 1 << 30
	for c: Dictionary in RunState.map_cells:
		var cid := int(c.get("id", -1))
		if cid < 0 or RunState.cleared_ids.has(cid):
			continue
		var d := int(dist.get(cid, 1 << 30))
		if d < best:
			best = d
	if best >= (1 << 30):
		return 0
	return -best


## 从某个**候选**节点出发，走到最近未探索格的步数（-1 = 该格走进去之后没有未探索格）。
## 为什么要按候选格算：局外最核心的决策是「往哪个方向走」，而原来的选项里只带了
## 「这格是什么房型 / 是否已走过」，**没有任何「这一步是在推进还是在原地折返」的信息**。
## 全局那维 `phi` 只描述「当前所在格」，而策略面对的是「从 A 走和从 B 走，哪边更接近
## 没去过的地方」，这个差值在观测里根本不存在（R1024）。
## 候选格自己若还没走过，dist 就是 0 —— 正是我们要的「这一步就是新房间」。
func _dist_unexplored_from(node_id: int) -> int:
	if node_id < 0:
		return -1
	var dist: Dictionary = RogueMap.steps_from(RunState.map_cells, node_id)
	var best := 1 << 30
	for c: Dictionary in RunState.map_cells:
		var cid := int(c.get("id", -1))
		if cid < 0 or RunState.cleared_ids.has(cid):
			continue
		var d := int(dist.get(cid, 1 << 30))
		if d < best:
			best = d
	if best >= (1 << 30):
		return -1
	return best


## 从**当前**所在格朝最近的未探索格走一步，返回目标节点 id（走不动时返回 -1）。
## 与 `_dist_unexplored_from` 同一张 BFS 表：挑「离未探索格更近」的邻居。
## 只在「刚走过的房间还是旧的」时被 `_enter_node` 调用 —— 也就是真游戏里
## 玩家会毫不停顿地穿过去的那些格子。
func _step_toward_frontier() -> int:
	var cur := RunState.current_node_id
	if cur < 0:
		return -1
	var here := _dist_unexplored_from(cur)
	if here < 0:
		return -1                       # 全图已探索完，别乱走
	var best_id := -1
	var best := here
	for c: Dictionary in RunState.available_nodes():
		var nid := int(c.get("id", -1))
		if nid < 0 or nid == cur:
			continue
		var d := _dist_unexplored_from(nid)
		if d < 0:
			continue
		if d < best:
			best = d
			best_id = nid
	return best_id


func _obs() -> Dictionary:
	var run := {
		"layer": RunState.current_layer,
		# 当前所在节点 id —— 玩家在界面上看得见自己在哪一格；缺了它，
		# 策略与评测脚本都无法判断「这一步是不是原路返回」（R1006）。
		"cur": RunState.current_node_id,
		"hp": RunState.hp, "max_hp": RunState.max_hp,
		"gold": RunState.gold, "deck": RunState.deck_ids.size(),
		# 卡组内容（不只是张数）。战斗训练要用**整局里真实长出来的卡组** ——
		# 只用初始卡组练到顶也只有「普通·易 75% / 精英 35% / Boss 10%」（R1006 实测），
		# 那道墙不在训练而在卡组。采集脚本据此把 (类别, 卡组) 快照存下来，
		# 再喂回 env_server 的 `deck_ids`（R1010）。
		"deck_ids": RunState.deck_ids,
		"chocolate": RunState.chocolate, "difficulty": RunState.difficulty,
		"keys": RunState.key_relics.size(), "keys_all": 1 if RunState.has_all_keys() else 0,
		"third_open": 1 if RunState.can_enter_third_layer() else 0,
		"relics": RunState.active_relics(),
		# R1022（店长口径 2026-12-07 21:58）：局外决策的上下文不能只有张数 ——
		#   职业定卡池与难度上限、工具/道具定「这一格敢不敢打」、本层 Boss 定整层规划。
		#   卡组构成已经由 `deck_ids` 给出（多重集；**顺序未知**，也不该给）。
		"cls": RunState.player_class,
		"tools": RunState.active_relics(),
		"boss": _layer_boss_id(RunState.current_layer),
		# R1023（店长口径 22:29）：「凡是当前能看到的东西都要作为参考」——
		#   本层地图上**还剩哪些种类的房间**（篝火几个 / 商店几个 / 精英几个）是玩家
		#   做整层规划时最常用的一眼；原来网络只看到「当前这一步的候选类型」。
		"map_left": _map_left(),
		"battles": RunState.battle_wins, "elites": RunState.elite_wins,
		"n_battles": _battles, "n_won": _battles_won, "last_battle": _last_battle,
		# 按房间种类的战斗账（n / won / loss / max），供「没通关时」看趋势
		"by_type": _stats,
		# 势能（见 `_phi()`）：训练侧据此做潜力塑形；不做塑形的策略可以直接忽略它
		"phi": _phi(),
		# 进度势能 = **(本层已走过格数)**，往前走变大。吃掉一块巧克力（进新格）就 +1，
		# 原路返回不加。这才是「推进」的稠密信号 —— 距离势能在本作里几乎恒为 -1
		# （未探索格几乎总在隔壁），带不出任何梯度（R1006 实测）。
		#
		# ⚠️ R1019：这里原来带负号（`-size()`），配合 `phi_coef=1.0` 与
		#    势能塑形 `r += β(γΦ(s') − Φ(s))`，结果**每进一个新房间都被扣 −1**。
		#    于是一层里走 30 格要白扣 30 分，而打通一层才 +15 —— 「走两步就原地绕圈」
		#    成了最优解。macro_auto2/3/4 三次「层数塌回 1.0、全局限截断」都是这个。
		#    塑形项必须让「前进」为正，Φ 随进度**递增**。
		"phi_prog": RunState.cleared_ids.size(),
	}
	var out := {
		"scene": sc, "opts": opts, "run": run,
		"reward": ret, "done": done, "result": result, "step": step_i,
		"pending_rewards": RunState.pending_reward_count(),
	}
	# 战斗态：把整份战斗观测挂出来（含 actions），客户端在同一连接上逐动作推。
	# 战斗不在 sc="battle" 时给 null —— 客户端因此不需要分支判断「现在该用哪套动作」。
	if sc == "battle" and _drv != null:
		out["battle"] = _drv.obs()
		var lvl: Dictionary = RunState.pending_level
		out["battle_info"] = {
			"level": str(lvl.get("name", "?")),
			"tier": int(lvl.get("tier", -1)),
			"node": str(RunState.pending_node.get("type", "")),
			"hp0": _battle_hp0, "max0": _battle_max0, "weight": _battle_w,
		}
	else:
		out["battle"] = null
	return out


# ------------------------------------------------------------ R1022：本层 Boss 查表
## 关卡表里 tier=Boss 且同层的第一只单位 id；按层缓存（观测每步都要用）。
static var _boss_lut: Dictionary = {}

static func _layer_boss_id(layer: int) -> int:
	if _boss_lut.has(layer):
		return int(_boss_lut[layer])
	var fid := 0
	for l in GameLevels.builtin_levels():
		if int(l.get("tier", -1)) != GameLevels.TIER_BOSS:
			continue
		if int(l.get("layer", -1)) != layer:
			continue
		var eu_v = l.get("enemy_units")
		var eu: Array = eu_v if eu_v is Array else []
		if not eu.is_empty() and eu[0] is Array and (eu[0] as Array).size() >= 1:
			fid = int((eu[0] as Array)[0])
		break
	_boss_lut[layer] = fid
	return fid


## 本层未清理房间按类型的计数（`map_cells` 对玩家是全部可见的）。
func _map_left() -> Dictionary:
	var out := {}
	var cells: Array = RunState.map_cells
	for i in cells.size():
		var c: Dictionary = cells[i]
		var cid := int(c.get("id", i))
		if RunState.cleared_ids.has(cid):
			continue
		var t := str(c.get("type", ""))
		if t == "":
			t = "unknown"
		out[t] = int(out.get(t, 0)) + 1
	return out
