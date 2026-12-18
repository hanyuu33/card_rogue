extends SceneTree
## headless 肉鸽奖励测试（卡牌肉鸽版）：godot --headless -s scripts/test_reward.gd
## 覆盖：稀有度字段与序列化（7 档，R223 起含诅咒）、真实奖励池（27 张奖励卡）、
## 初始/怪物不可获得、权重抽取（数量/去重/分布/可复现）。

var fails := 0


func check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		fails += 1
		printerr("  ✗ ", msg)


func _mk(id: int, name: String, rarity: int) -> CardData:
	var c := CardData.new()
	c.id = id
	c.card_name = name
	c.kind = "盟友"
	c.cost = 1
	c.rarity = rarity
	return c


func _init() -> void:
	# R668：本套件含中文显示断言；只固定当前进程，不写玩家设置。
	GameSettings.ensure_loaded()
	GameSettings.language = "zh"
	# R346：测试进程绝不许写玩家真实档案
	ProfileData.set_test_mode()
	# R378：存档也换独立文件 —— 否则跑一次测试就把玩家正在打的那一局删了
	RunSave.set_test_mode()
	print("== 肉鸽卡牌奖励测试（卡牌肉鸽版） ==")
	var repo := CardRepo.load_json()
	# R956：静态卡库重复取用走缓存；mod / 热更根变化必须让它失效重建。
	check(repo == CardRepo.load_json(), "R956：同一代次重复读卡库复用同一静态仓库")
	DataPaths.reset_root()
	var refreshed_repo := CardRepo.load_json()
	check(refreshed_repo != repo
			and refreshed_repo.get_card(8001).to_dict() == repo.get_card(8001).to_dict(),
			"R956：内容代次变化后重建，卡牌数据保持一致")

	# ---- 稀有度字段（6 档：含事件） ----
	var all := repo.all_cards()
	check(all.size() == 362, "卡牌库 362 张（R1053 +1：滚球 9301（机械之心 2 费稀有场地，进池）；R957i +1：聚能塔 9300（机械之心 2 费稀有工事）；R957h +1：能量物质 9299（机械之心 1 费普通技能）；R959 +1：大合唱 9298（吟游诗人 · 5 费史诗技能：手卡全消失换同数其他职业盟友，费用本局 0）；R957 +1：游隼 9297（森林精魄 · 2 费 8/1 稀有盟友，背击 ×2 命中回手）；R937 +1：喷气机甲 9296（第二层精英简单「喷气突袭」敌方单位，不进奖励池）；R936 +1：重锤守卫 9295（第二层普通简单「重锤阵线」敌方单位，不进奖励池）；R930 +4：卑劣佣兵 9291 / 锁链行刑者 9292（均普通）/ 夜刃 9293（史诗）/ 蝰蛇 9294（稀有）—— 暗影刺客四张，全部进池；R887 +1：残像 9290（暗影刺客 · 1 费稀有技能）；R873 +2：备用电池 9288（机械之心 · 0 费稀有技能 · rarity 1，进池）/ 播种 9289（森林精魄 · 1 费稀有技能 · rarity 1，进池）；R872 +2：邂逅 9286 / 即兴演奏 9287（吟游诗人 · 隐藏职业 → 不进奖励池）；R856 +2：鸭蛋投手 9284 / 金鸭蛋 9285；R826 +7：do/re/mi/fa/sol/la/si 9277~9283（吟游诗人 · 音符 · 次元 · rarity 5 不进奖励池）；R807 +1：诅咒娃娃 9276（0 费诅咒 · 不可打出 · 保存 · 回合结束 -3）；R800 +2：余音 9274（吟游诗人 · X 费稀有技能）/ 音符 9275（0 费技能 · 次元 · event_only 内部卡）；R799 +2：连斩 9272 / 炮火就位 9273；R794 +1：巧克力工厂 9271（事件卡 · 第二层「巧克力工厂」第④档产出 · 2 费工事 0/30 · 次元 · rarity 5 不进奖励池）；R777b +1：疾风乐章 9270（吟游诗人 · 2 费史诗效果，职业隐藏 → 不进奖励池）；R777 +1：彩虹诗 9269（吟游诗人 · 2 费稀有技能，同上）；R776 +2：激励乐章 9267 / 管风琴 9268（吟游诗人 · 隐藏职业 → 不进奖励池）；R773 +1：呼唤 9266（吟游诗人 · 0 费普通技能 · rarity 0，职业隐藏 → 默认不进奖励池）；R766 +1：懊悔 9265（猴爪的代价 · 1 费诅咒 · 次元 · 不进奖励池）；R761 +2：杜鹃 9263 / 招募 9264（吟游诗人 · 隐藏职业的初始卡，rarity 3 不进奖励池）；R756 +3：常数测量员 9253 / 精密计算者 9254 / 负载增量员 9255；R756 +1：代偿 9252；R692 +2：鸭妈妈 9250 / 小鸭 9251；R689 +2：种子 9248 / 被眷顾者 9249；R632 −1：删工事罐子 9158；R582 +9192/9193；R580 +9190/9191；R572 +宝石兽 9246 / 拼装工厂 9247（均稀有，进池）；R561 −3：删拼装主体 8083/8087/8088，拼装并入组合；R560 +传授 8085/8086；R559 +传授 8084；R556 +毒沼 8082；R541 +普罗诺亚之影 9242 / 炮击构装体 9243 / 护盾构装体 9244 / 迅捷构装体 9245；R539 +激光炮 9241；R536 删旧土元素 9218 −1；R525 +巴兰-α 9237 / 安西-β 9238 / 塔基尼-γ 9239 / 通缉令 9240（二层 Boss「叛逃机械」，敌方卡不进奖励池）；R523 +土元素 9235 / 火元素 9236；R505 +恐惧收割；R504 +4；R503 删 14 张陷阱系 + 加 6 张标记系；R502 +执法者 9223（二层精英「执法者的审判」敌方单位，不进奖励池）；R496 +忒修斯奇械 9222（机械之心 · 稀有盟友）；R494 +阵地保卫者 9220 / 结合者 9221；R493 +土元素 9218 / 压感地雷 9219；R473 +乱打 9215 / 飞踢 9216 / 冲拳 9217（武术大师事件专属，rarity 5 不进奖励池）；R467 +枭熊之怒 9212 / 枭熊 9213（传说卡 · event_only 不进随机池）/ 枭熊 9214；R465 +折射炮 9211（机械之心 · 3 费史诗效果卡）；R461 +寒霜结界 9210（寒冰防线敌方效果卡）；R451 +量产型阿斯克勒庇厄斯 9207 / 母舰 9208 / 空袭 9209（敌方卡，不进奖励池）；R446 +雪豹 8081（第一层事件「雪豹出现」；rarity 5 不进奖励池）；R429 删魔法学徒 9081 −1；R393 +赏金猎人 9204 / 猎杀 9205 / 秃鹰 9206（本局永久击杀成长三卡）；R406 +独行 9189（暗影刺客 · 2 费普通技能）；R404 +涂装机器人 8080（机械之心 · 稀有盟友）；R397 +量产型赫尔墨斯 9188（敌方 · 装甲运输车）；R381 +漩涡 9186 / 鹅 9187（森林精魄；漩涡 R757 起为普通池卡，鹅仍剧情锁）；R373 +麻痹 9185（0 费诅咒 · 不能打出）；R370 +库存整理 9184；R356 +启示者 9200 / 舰炮 9201 / 电磁屏障 9202 / 紧急呼叫 9203（第三层 Boss 与三阶段效果卡）；R351 +月亮 9180 / 硬币 9181（事件效果卡，rarity 5 不进奖励池）；R341 +惊奇盒子 9179；R340 +宠物鸭 9177 / 永夜 9178；R332 +本能 9176（暗影刺客稀有·技能）；R331 +隐藏能源 8078 / 惊喜运单 8079；R329 删**紧急埋伏 9106**；R327 +送葬 9175；R317 +身法 9173 / 淘汰 9174；R316 +极速 9171 / 激光扫射 9172；R315 +应急电源 9170；R306 +许愿 9168 / 烈火之剑 9169（占卜室）；R300 +激发 8077；R298 +集束炮台 9166 / 合体 9167；R291 +辅助刃 9164 / 复制术 9165；R271 +创意 8070 / 报废 8071 / 谟涅摩叙涅 8072 / 聚能机兵 8073 / 量产型代达罗斯 8074 / 量产型谟涅摩叙涅 8075；R269 轻量化 8068 / 共享护盾 8069；R263 弹跳飞刀 9160；R248 落石陷阱 9159；R245 +罐子 9157 / 工事罐子 9158；+ R150 赫菲斯托斯；+ 幽影 8005 / 终结 9086 / R45 扩展 / 回响·闪躲 R48 / 收尾 R49 / 爆炸陷阱 R50 / 冰霜·冻结·剧毒陷阱·陷阱精通 R51 / 紧急埋伏·陷阱工坊·暗影狩猎 R52 / 穿刺陷阱 R53 / 巨物捕获·活体栅栏·警觉 R54 / 地狱猫·鲜血堡垒·活力转移 R55 / 暗影之刃·黑暗领主·暗影锁链 R56 / 黑暗扩散·地狱咏唱者·黑暗祭坛·无尽黑暗 R57 / 使魔之力 9115 R60 / 契约签订者·恶魔鸭·恶魔使魔 R63 / 机械之心 素体·构装体·升级 R82 / 清泉 8028 R83 / 战斗骨骼 8029 R84 / 过载 8030 R85 / 批量改造 8031·侦察塔 8032 R86 / 能量屏障 8033·堡垒 8034·自我修复 8035 R87 / 维修间 8036·改造工厂 8037 R88 / 无限装甲 8038 R89 / 系统升级 8039·批量传输 8040 R90 / 充电装置 8041 R91 / 护盾生成器 8042·模仿者 8043 R92 / 零件回收者 8046·嵌合暴君 8047·生产订单 8048 R96 / 拆解 8049 R97 / 重组 8051·城墙 8052·超越极限 8053 R99 / 重启 8054·钢铁卫士 8055 R100 / 救援构装体 8056·榴弹击手 8057·重甲战车 8058·机器鸟 8059·代达罗斯 8060 R101 / 双向传送 8061 R102 / **夜蚀 8062 R103** / **起手式 9119 R104** / **黑暗陷阱 8063 R105** / **影袭 9120·暗影步 9121 R108** / **专注 9122 R109** / **鸭子暗杀者 9123·鸭之暗面 9124·暗影召唤 9125 R111** / **捕兽大师 9126 R116** / **赫卡同克瑞斯 9136·量产型赫利俄斯 9137 R152** / **量产型赫菲斯托斯 9138·充能巨炮 9139 R158** / **赫尔墨斯 9140 R161** / **阿斯克勒庇厄斯 9141 R162** / **量产型阿尔戈斯 9142 R174** / **返修 9127 R188**；回收 8064 R198；货物 8065 R200；负重减轻 8066 R201；**R202 发明专家·随心组装·聚能炮击·填充**；R217 分裂之影 8067；R219 流水线装配 9147；R222 新生 9148；R223 疲惫 9149（诅咒，新稀有度 6）；**R282 改装者 8076**；- R164 删除双重场地 9108）")
	var bad_rarity := 0
	for c in all:
		if c.rarity < 0 or c.rarity > 6:
			bad_rarity += 1
	check(bad_rarity == 0, "全部卡牌稀有度取值合法（0~6，R223 起含诅咒）")
	check(repo.get_card(8001).rarity == 3 and repo.get_card(8001).rarity_name() == "初始",
			"木栅栏 = 初始")
	check(repo.get_card(1053).rarity == 4 and repo.get_card(1053).rarity_name() == "怪物",
			"骷髅兵 = 怪物")
	check(CardData.RARITY_NAMES.size() == 7
			and CardData.RARITY_NAMES[3] == "初始" and CardData.RARITY_NAMES[4] == "怪物"
			and CardData.RARITY_NAMES[5] == "事件" and CardData.RARITY_NAMES[6] == "诅咒",
			"稀有度名称表 7 档（含初始/怪物/事件/**诅咒 R223**）")
	var rt := repo.get_card(8002).to_dict()
	check(int(rt.get("rarity", -1)) == 3 and CardData.from_dict(rt).rarity == 3,
			"to_dict/from_dict 保留稀有度")
	var sv := repo.get_card(9002).to_dict()
	check(CardData.from_dict(sv).value == 1,
			"to_dict/from_dict 保留效果数值 value（R688 幽深回响；R692 8 / R1011 7 / R1048 1）")
	var clamped := CardData.from_dict({"id": 1, "name": "x", "rarity": 9})
	check(clamped.rarity == 6, "非法稀有度被钳制到 6（诅咒）")

	# ---- 真实奖励池：初始 / 怪物 / 事件卡不可获得 ----
	var pool := repo.reward_pool()
	check(pool.size() == 215, "奖励池 215 张（R1053 +1：滚球 9301（稀有场地，进池）；R957i +1：聚能塔 9300（稀有工事，进池）；R957h +1：能量物质 9299；R957 +1：游隼 9297（稀有，进池）；R930 +4：卑劣佣兵 / 锁链行刑者 / 夜刃 / 蝰蛇（稀有度 0 / 0 / 2 / 1，四张都进池）；R887 +1：残像 9290（暗影刺客 · 1 费稀有技能 · rarity 1，进池）；R873 +2：备用电池 9288 / 播种 9289（均 rarity 1，进池）；R799 +2：连斩 9272 / 炮火就位 9273；R757 +1：漩涡 9186 由剧情锁改为普通池卡；R692 +1：鸭妈妈 9250 稀有进池（小鸭 9251 是 token 不进池）；R689 +1：被眷顾者 9249 史诗进池（种子 9248 是 token 不进池）；R572 +宝石兽 9246 / 拼装工厂 9247（均稀有，进池）；R561 −3：删拼装主体 8083/8087/8088（均稀有，原进池）；R560 +传授 8085/8086（均稀有，进池）；R559 +传授 8084（稀有，进池）；R556 +毒沼 8082（普通，进池）；R536 −1 = 删旧土元素 9218；R523 +2：土元素（史诗）/ 火元素（稀有）；R505 +恐惧收割；R504 +4；R503 删 12 张进池卡 + 加 4 张进池卡；R496 +忒修斯奇械 9222（稀有，进池）；R494 +阵地保卫者 9220（史诗，进池）/ 结合者 9221（史诗，进池）；R493 +土元素 9218（史诗，进池）/ 压感地雷 9219（普通，进池）；R465 +折射炮 9211（史诗，进池）；R429 删魔法学徒 9081 −1；R393 +赏金猎人 / 猎杀 / 秃鹰 进池；R406 +独行 9189（普通）进池；R404 +涂装机器人 8080（稀有）进池；R370 +库存整理 9184（史诗）进池；R332 +本能 9176（稀有，进池）；R331 +隐藏能源 / 惊喜运单 +2；R329：删紧急埋伏 −1、嵌合暴君升史诗进池 +1 → 仍 181；R327 +送葬 9175（稀有，进池）；R317 +身法 / 淘汰；R316 +极速 / 激光扫射；R315 +应急电源 9170；R300 激发（史诗）进池；R298 集束炮台（普通）· 合体（史诗）进池；R291 辅助刃 / 复制术进池；R275 重组降为普通进池；R271 创意·报废·谟涅摩叙涅·聚能机兵·量产型代达罗斯·量产型谟涅摩叙涅 +6，代达罗斯 8060 由「初始」改「史诗」+1；R269 轻量化（普通）·共享护盾（稀有）进池；R263 弹跳飞刀（普通）进池；R248 落石陷阱（史诗）进池；初始/怪物/事件卡不入池；R164 删 9108 后 141 + R188 返修 + R198 回收 + R201 负重减轻 + R202 四张 = 148；R217 分裂之影 +1 = 149；R222 新生 +1 = 150；R248 落石陷阱 +1 = 151；R200 货物 rarity 5 不入池；R223 疲惫 9149（诅咒 rarity 6）不入池；**R282 改装者 8076（普通，进池）**；实际 %d）" % pool.size())
	var pool_ids := {}
	var has_banned := false
	for c in pool:
		pool_ids[c.id] = true
		if c.rarity >= 3:
			has_banned = true
	check(pool_ids.has(9002) and pool_ids.has(9003) and pool_ids.has(9004)
			and pool_ids.has(9005) and pool_ids.has(9006) and pool_ids.has(9007)
			and pool_ids.has(9010) and pool_ids.has(9011) and pool_ids.has(9016)
			and pool_ids.has(9019) and pool_ids.has(9035) and pool_ids.has(9036)
			and pool_ids.has(9037) and pool_ids.has(9038)
			and pool_ids.has(9039) and pool_ids.has(9040) and pool_ids.has(9041)
			and pool_ids.has(9042) and pool_ids.has(9043) and pool_ids.has(9045)
			and pool_ids.has(9046) and pool_ids.has(9051) and pool_ids.has(9052)
			and pool_ids.has(9053) and pool_ids.has(9054) and pool_ids.has(9055)
			and pool_ids.has(9056) and pool_ids.has(9057) and pool_ids.has(9058)
			and pool_ids.has(9059) and pool_ids.has(9060) and pool_ids.has(9061)
			and pool_ids.has(9062) and pool_ids.has(9084) and pool_ids.has(9085),
			"奖励池含 削弱/寒冰箭/犀牛/箭塔 以及 9035~9062 全部新卡")
	check(pool_ids.has(8019) and pool_ids.has(8020) and pool_ids.has(9110),
			"奖励池含 R55 三张新卡：地狱猫 8019 / 鲜血堡垒 8020 / 活力转移 9110")
	check(pool_ids.has(9111) and pool_ids.has(8021) and pool_ids.has(9112),
			"奖励池含 R56 三张新卡：暗影之刃 9111 / 黑暗领主 8021 / 暗影锁链 9112")
	check(pool_ids.has(9113) and pool_ids.has(8022) and pool_ids.has(8023) and pool_ids.has(9114),
			"奖励池含 R57 四张新卡：黑暗扩散 9113 / 地狱咏唱者 8022 / 黑暗祭坛 8023 / 无尽黑暗 9114")
	# R63：契约签订者 8024 是**玩家**普通卡 → 进池；恶魔鸭 9116 / 恶魔使魔 9117 是敌方怪物/效果卡 → 不进池
	check(pool_ids.has(8024) and not pool_ids.has(9116) and not pool_ids.has(9117),
			"R63 奖励池：契约签订者 8024 进池，恶魔鸭 9116 / 恶魔使魔 9117 不进池")
	check(not pool_ids.has(8001) and not pool_ids.has(8004) and not pool_ids.has(9001)
			and not pool_ids.has(9018) and not pool_ids.has(9020) and not pool_ids.has(9050),
			"初始卡（木栅栏 / 熊）/ 鸭子骑士 / 金属龙 / 鲸鱼之怒（事件卡） / 爆炎鸭（怪物）不在奖励池")
	check(not has_banned, "初始/怪物/事件稀有度被排除在奖励池外")

	# 注入模拟卡池测试分布（避免与真实卡 id 冲突，用 7xxx 段）
	for i in 10:
		repo._cards[7100 + i] = _mk(7100 + i, "普通卡%d" % i, 0)
	for i in 6:
		repo._cards[7200 + i] = _mk(7200 + i, "稀有卡%d" % i, 1)
	for i in 2:
		repo._cards[7300 + i] = _mk(7300 + i, "史诗卡%d" % i, 2)
	repo._cards[7401] = _mk(7401, "初始卡X", 3)
	repo._cards[7501] = _mk(7501, "怪物卡X", 4)
	repo._cards[7601] = _mk(7601, "事件卡X", 5)
	var pool2 := repo.reward_pool()
	check(pool2.size() == 233, "注入后奖励池 233 张（R1053 +1：滚球 9301；R957i +1：聚能塔 9300；R957h +1：能量物质 9299；R957 +1：游隼 9297；R930 +4：卑劣佣兵 / 锁链行刑者 / 夜刃 / 蝰蛇；R887 +1：残像 9290；R873 +2：备用电池 9288 / 播种 9289；R799 +2：连斩 9272 / 炮火就位 9273；R757 +1：漩涡 9186 解除剧情锁；R692 +1；R689 +1；R572 +宝石兽 9246 / 拼装工厂 9247；R561 −3：删拼装主体 8083/8087/8088；R560 +传授 8085/8086；R559 +传授 8084；R556 +毒沼 8082；R536 −1 = 删旧土元素 9218；R523 +2；R505 +1；R504 +4；R503 −8；R496 +忒修斯奇械；R494 +阵地保卫者 / 结合者；R493 +土元素 / 压感地雷；R465 +折射炮 9211；R429 删魔法学徒 9081 −1；R393 +赏金猎人 / 猎杀 / 秃鹰；R406 +独行 9189；R404 +涂装机器人 8080；+ R370 库存整理；+ R332 本能 9176；+ R331 隐藏能源 / 惊喜运单；+ R327 送葬；+ R317 身法 / 淘汰；+ R316 极速 / 激光扫射；+ R315 应急电源；+ R300 激发；+ R298 集束炮台 / 合体；+ R291 辅助刃 / 复制术；+ R275 重组；+ R271 六张新卡与重做的代达罗斯；+ R269 轻量化·共享护盾；+ R263 弹跳飞刀；+ R248 落石陷阱；初始/怪物/事件/诅咒卡不入池；+ R201 负重减轻；+ R202 机械之心四卡；+ R217 分裂之影；+ R222 新生；+ R248 落石陷阱；**R282 改装者 8076（普通，进池）**；实际 %d）" % pool2.size())
	var has_banned2 := false
	for c in pool2:
		if c.rarity >= 3:
			has_banned2 = true
	check(not has_banned2, "注入后初始/怪物/事件卡仍被排除")

	# ---- 抽取：数量与去重 ----
	var r := CardReward.roll(repo, "normal")
	check(r.size() == 3, "普通过关奖励给 3 张候选")
	var names := {}
	var dup_name := false
	for c in r:
		if names.has(c.card_name):
			dup_name = true
		names[c.card_name] = true
	check(not dup_name, "三张候选互不重名")
	var r5 := CardReward.roll(repo, "boss", 5)
	check(r5.size() == 5, "自定义数量 5 张也可抽取")

	# ---- 可复现（注入 rng） ----
	var rng1 := RandomNumberGenerator.new()
	rng1.seed = 42
	var ra := CardReward.roll(repo, "boss", 3, rng1)
	var rng2 := RandomNumberGenerator.new()
	rng2.seed = 42
	var rb := CardReward.roll(repo, "boss", 3, rng2)
	var same := ra.size() == rb.size()
	if same:
		for i in ra.size():
			if ra[i].id != rb[i].id:
				same = false
	check(same, "同 seed 注入结果完全可复现")

	# ---- 概率分布 sanity ----
	var n_samples := 4000
	var cnt := {"normal": [0, 0, 0], "boss": [0, 0, 0]}
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for t: String in ["normal", "boss"]:
		for i in n_samples:
			for c in CardReward.roll(repo, t, 3, rng):
				cnt[t][c.rarity] += 1
	var total := n_samples * 3
	var n_common := float(cnt["normal"][0]) / total
	var n_epic := float(cnt["normal"][2]) / total
	var b_epic := float(cnt["boss"][2]) / total
	check(n_common > 0.60 and n_common < 0.80,
			"普通奖励：普通卡占比 ≈ 70%%（实测 %.1f%%）" % (n_common * 100))
	check(n_epic > 0.005 and n_epic < 0.10,
			"普通奖励：史诗卡占比小且存在（实测 %.1f%%）" % (n_epic * 100))
	check(b_epic > 0.10 and b_epic < 0.32,
			"Boss奖励：史诗占比 ≈ 20%%（实测 %.1f%%）" % (b_epic * 100))

	check(CardReward.type_label("boss") == "Boss过关奖励", "奖励类型标签")

	print("== 结果：", "全部通过" if fails == 0 else "%d 项失败" % fails, " ==")
	quit(1 if fails > 0 else 0)
