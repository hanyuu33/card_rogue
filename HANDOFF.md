## 2026-11-26 R887 新增暗影刺客稀有技能「残像」9290（手卡跟随变化 + 淡紫虚影）

**口径（店长）**：「新增暗影刺客稀有技能 残像：手卡的这张卡变成你上一张使用的技能卡（会一直变化，如果这张卡在手卡时没有打出过技能卡，则处于不能打出状态）。并且需要一个特效表现这张卡是变化的，比如参考炉石的淡蓝色虚影特效，做一个淡紫色版本」。

### 一、机制（三条判据）

| 判据 | 落地方式 |
|---|---|
| 变成**上一张使用的技能卡** | 我方打出任意**技能卡**后，手牌里那张残像被整个换成目标卡的**独立副本**：id / 费用 / 卡名 / 卡图 / 效果文 / `target_mode` / `x_cost` / 次元去向 / 留手 / 回响回手 —— 全部按真卡走 |
| **会一直变化** | 每再打出一张技能卡就换一次；回合结束**不清**，本场战斗内一直跟随（`FieldState.last_skill_card`，每场新战斗自然归零） |
| 在手卡时没打出过技能卡 → **不能打出** | 判据是「**它进入手牌之后**有没有技能卡被打出」（`CardData.afterimage_armed`），不是「本场有没有打过」——后者会让抽到手当场就白嫖上一张 |

配套：未激活时 `unplayable = true` → 费用徽章画 **×**（复用诅咒「麻痹」那条既有通道），点击只给一句「它进入手牌后你还没有使用过技能卡」。

### 二、为什么是「换实例」而不是「打出时再解析身份」

换成真副本之后，**结算层一行残像分支都不用写**：两段式技能（系统升级 / 合体 / 潜入…）、X 费卡（流星雨）、次元消失、回响回手、留手，全都天然走原逻辑；界面也不需要学「这张牌其实是什么」——它拿到的 `CardData` 本来就是那张卡。代价是变形时手牌数组里的**对象引用会换人**（下面第三点就是为此补的）。

| 文件 | 改动 |
|---|---|
| `cards.json` | 新增 9290 残像（技能 · 暗影刺客 · 1 费 · rarity 1 · `afterimage: true`）；总卡数 350 → **351**，暗影刺客 67 → **68** |
| `card_data.gd` | 新字段 `afterimage`（这张是残像，本体与变形形态都带）+ `afterimage_armed`（进入手牌后是否见过技能卡）；两个都进 `to_dict / from_dict`（复制 / 离场还原 / 联机重放共用这条通道，漏了标记变形卡洗回牌库就退化成普通卡） |
| `field_state.gd` | 新字段 `last_skill_card`（存**干净副本**，不是 played 引用 —— 那张卡打出后可能进弃牌区被改造 / 消耗） |
| `game_engine.gd` | `AFTERIMAGE_ID` / `afterimage_morph_seq` + 三个函数：`_afterimage_tick`（打出技能卡后记录 + 变形）、`_afterimage_form`（造变形副本）、`_afterimage_sync`（抽牌后 / 回合开始 / 加卡后对齐）；`can_use_card` 与 `_use_spell_body` 双保险拦「未激活」 |
| `battle_scene.gd` | `_draw_afterimage_fx`（淡紫虚影）+ `_hand_sync` 的变形识别（见第三点）|
| `i18n/cards_{en,ja,es,zh_canonical}.json` | 四语条目，count 350 → 351 |

### 三、三个踩到的坑（都已修，别再踩回去）

| 坑 | 现象 | 修法 |
|---|---|---|
| **界面按 id 序列差分** | 手牌只有 2 张，画面里却多出一个半透明「残像」卡影 —— `_hand_sync` 把「9290 变成 9102」读成「9290 离手了」，于是画一张根本不存在的卡飞向弃牌堆 | 引擎发 `afterimage_morph_seq` 计数；界面发现它变了就**整帧静默对齐快照**、不播飞入/飞出。代价：触发变形的那一张技能卡这一帧没有飞行动画 |
| **暗影刺客卡底本身就偏紫** | 只叠紫雾的话，虚影和普通暗影卡几乎分不出来 | 双雾：**先一层白**（褪色 = 半透明感）再一层淡紫；紫边三层（外扩 3px 的辉光 + 2px + 1.2px 实线）；4 颗上浮紫光点 |
| **手牌卡底沉出窗口 12px** | 「残像」小字写在卡底正中 = 直接被视口裁掉，截图里根本看不到 | 小字挪到**卡图区上方 0.30** 处，且只在变形形态上画（本体卡名已经叫残像，不用自我重复） |

### 四、验证

| 项 | 结果 |
|---|---|
| engine | **7410 ✓ / 0 ✗**（新增 16 条 R887 断言：数据层 / 未激活拦截 / 会一直变 / 按目标卡身份进弃牌区 / 时机判据 / X 费 / 序列化通道 / 源码锁） |
| 其他十一套 | assemble 0✗ · mana PASS · reward **26 ✓** · bgm 39 ✓ · traps 250 ✓ · trapinput 77 ✓ · content **15 ✓** · mod **37 ✓** · fortauto 55 ✓ · rngsplit 22 ✓ · smoke 77 ✓ —— `python _verify.py` 结论「全部通过」 |
| 顺带修的断言把口 | `test_reward.gd` 奖励池 206→**207**、「注入后」224→**225**；`_probe_content_override.gd` 四处 350→**351**；`_probe_mod_loader.gd` 全套 +1（基线 351 / 单 mod 352 / 双 mod 353 / 剔除后 354 / 卸载回 351） |
| `_verify.py` 假阳性（R887 修） | 原来按**全文**数 ✓/✗ 并全文搜 `Parse Error` / `SCRIPT ERROR`，被 engine 的**源码回显用例**（打印断言原文与注释）撞上 → 虚增 6 ✓ / 1 ✗ 且门禁假红。改为**只看行首符号** + **只认顶格报错行**（Godot 报错顶格、源码回显缩进）。已用一个故意写坏的脚本反验：新口径仍能抓到 `SCRIPT ERROR: Parse Error` |
| 出图 | `art_src/2026-11-26_R887_残像虚影/` —— `A_未激活` / `B_变形闪光` / `C_虚影常驻` 三张全屏 + `zoom_三态.png`（手牌区 3× 放大对比：同一张「回响」，左边是残像变的带紫虚影、右边是真卡） |



## 2026-11-26 R877 卡框修补（卡名条规整化 · 卡图窗四边形）＋ 稀有度蓝绿提亮

**口径（店长）**：「我发现现在卡框上方有一块黑色的空区域，修一下卡框（委托 codex 生成）让卡框中间放卡图的地方是四边形。另外，稀有度的绿色和蓝色都可以亮一点」。

### 一、病灶（三层，前两层都在素材上）

| 现象 | 根因 |
|---|---|
| 卡名条中间一块**不规则黑区** | `card_plate_<kind>.png` 的可染色区是一块**斑块**（forest 实测 bbox 170..565 × 42..167，边缘锯齿 + 局部挖空），乘上深色稀有度就是那块「黑色空区域」 |
| 只改色块形状也没用，边缘永远毛糙 | 绘制顺序是 plate → frame，而 frame 的牌匾纸面里带着**不规则透明洞**：色块只能从洞里透出来 |
| 卡图区四角不像四边形 | 卡图窗 bbox 内还压着框的内圆角 / 拱形装饰（占该区 0.7%~2.3% 像素） |

### 二、改法

| 文件 / 素材 | 改动 |
|---|---|
| `tools/_fix_r872_cardframe.py`（新） | 修素材的**可复现脚本**：`preview` 输出到 `_shots/_fix_preview`；`apply` 覆盖 assets 并把原图备份到 `art_src/2026-11-23_frames/_bak_r872/` |
| `card_plate_<kind>.png` ×6 | 取旧斑块外接框、内缩 8px → **圆角 10px 的规整四边形**，边缘羽化 1px |
| `card_outer_frame_<kind>.png` ×6（含 `_compact` 同源副本） | 卡图窗 bbox 内 alpha 清零 → 卡图区 = 干净矩形 |
| `card_face.gd` | `_draw_outer_frame` 提到 `_draw_plate` **之前**（`draw()` 与 `draw_pick()` 两处）。素材与顺序**必须成对改**，单改一处会退回旧观感 |
| `card_data.gd` / `ui_theme.gd` | 稀有蓝 `1f5fbf → 2f80dd`、初始绿 `1d7a4f → 22a267`（同色相提亮，两套常量同步） |

### 三、验证

| 项 | 结果 |
|---|---|
| engine | 全部通过（含 R863 源码断言 —— `_draw_plate(canvas, card, rect)` 行文本未变） |
| smoke | 77 通过 / 2 失败（R148 / R655 既有环境失败，与 R872 基线一致） |
| 出图 | `_shots/r863_r872frame.png`（满 6×3）、`_shots/r872_frame_compare_hand.png`（手牌前后对比） |

### 四、遗留

牌匾两端的**凹角阴影**（框自身的立体装饰）还在，卡名条外侧能看到一小块深色 —— 那是素材设计的一部分，不是本次修掉的黑洞。要清掉得改框的造型，等店长确认。

## 2026-11-25 R873 新增「备用电池」9288 / 「播种」9289

**口径（店长）**：「新增机械之心稀有技能卡 备用电池：0费。自己当前费用变为2。新增森林精魄稀有技能卡 播种：1费。下回合获得2费并抽一张卡。」

### 一、两张卡

| id | 卡名 | 职业 | 费 | 稀有度 | 效果 |
|---|---|---|---|---|---|
| 9288 | 备用电池 | 机械之心 | **0** | 稀有（rarity 1） | 将自己的**当前费用设为 2** |
| 9289 | 播种 | 森林精魄 | **1** | 稀有（rarity 1） | **下个回合开始** +2 费、多抽 1 张 |

字段：均 `kind=技能` / `target_mode=none` / 无需选目标；9288 带 `traits:["机械"]`、`color=雷`，9289 `traits:[]`、`color=自然`。本轮**未生成卡图**，`assets/pics/9288.png`、`9289.png` 缺图走既有回退（同 R872）。

### 二、口径判定：「变为 2」是**设为**，不是 +2

基础发费 5 点（`FieldState.ENERGY_PER_TURN`），所以这张卡三种起点的结果完全不同：

| 打出前费用 | 打出后 | 读法 |
|---|---|---|
| 5（没花过） | **2** | 净亏 3 —— 这是卡的设计代价，不是 bug |
| 0 ~ 1（主电池花光） | **2** | 正面用法：备用电池把见底的费用补回 2 |
| 2 | 2 | 不变化，卡照样打掉 |

- 卡面文案已写明「（原本高于 2 时同样降为 2）」，玩家出牌前就知道代价，不至于当成程序错误。
- 若店长其实想要「+2」或「至少补到 2」：只改 `_spare_battery` 一处（`state.energy = SPARE_BATTERY_ENERGY` → `maxi(...)`），`_test_r873` 里三条断言会一起亮红提醒。
- 不进 `max_energy()` 分母（它不是「每回合都给」），费用条显示 **2/5**，与活力转移 9110 同口径。
- 不碰 `self_energy_spent`：那是「本回合已花掉多少」的记录（暗影之刃 9111 读它），重设当前费用不等于退回已花的费用。

### 三、实现

| 文件 | 改动 |
|---|---|
| `cards.json` | +2 张（9288 / 9289），348 → 350 |
| `scripts/game_engine.gd` | 常量块 `SPARE_BATTERY_*` / `SOW_*` + `_run_spell_effect_body` 两个分支；**播种复用** `state.self_next_energy` / `state.self_next_draw`（与活力转移 9110 / 负重减轻 8066 / Do 9277 同一个 `_begin_turn` 发放口），**不新增引擎字段**、存档天然覆盖 |
| `scripts/battle_scene.gd` | 新飘字 `spare_battery`（补费绿 / 降费红 —— 5→2 不给提示会被当成 bug）、`sow`（「下回合 +2 费、多抽 1 张」） |
| `i18n/cards_{en,ja,es}.json` + `i18n/zh_canonical.json` | 各 +2 条，`count` 348 → 350 |
| `scripts/test_engine.gd` | 计数基线同步（图鉴 350 / 玩家 270 / 奖励池 206 / 森林精魄 79 / 机械之心 77 / R226 技能 121 / 池过滤 72）+ 新增 `_test_r873`（16 条断言） |
| `scripts/test_reward.gd` | 348→350、204→206、222→224 |
| `tools/_probe_content_override.gd` / `tools/_probe_mod_loader.gd` | 基线 348→350；mod 探针三个派生值同步（349→351、350→352、351→353） |

### 四、副产品修正：两条飘字改中性措辞

`self_next_draw` / `self_next_energy` 被**负重减轻 8066 / 活力转移 9110 / Do 9277 / 播种 9289** 共用，原日志与飘字写死了卡名：

| 位置 | 改前 | 改后 |
|---|---|---|
| `_begin_turn` 抽牌结转 `_log` | 「负重减轻：本回合多抽 N 张卡」 | 「上回合结转：本回合多抽 N 张卡」 |
| `_begin_turn` 发费结转 `_log` | 「活力转移：上回合结转，费用 +N」 | 「上回合结转：费用 +N」 |
| 回合头日志括号 | 「（+N 活力转移）」 | 「（+N 上回合结转）」 |
| `battle_scene` 飘字 `lighten_draw` | 「👻 负重减轻 · 多抽 N 张」 | 「👻 上回合结转 · 多抽 N 张」 |
| `battle_scene` 飘字 `vitality` | 「活力转移 · 本回合费用 +N」 | 「上回合结转 · 本回合费用 +N」 |

不改就会出现「播种给的抽牌被记在负重减轻头上」。

### 五、回归

| 套件 | 结果 |
|---|---|
| assemble / mana / engine / reward / bgm | 全部通过（engine 7400 ✓，含 R873 16 条） |
| traps / trapinput / content / mod | 全部通过（mod 37 pass / 0 fail） |
| fortauto / rngsplit / smoke | 全部通过（smoke 77 通过 / 0 失败） |

`fortauto`（随机池每张技能卡凭空释放一遍）自动覆盖了这两张新卡 —— 都不弹待选面板，符合预期。

## 2026-11-25 R872 手牌下沉 12px · 战场撑高 12px（格高 86 → 88）

**口径（店长）**：「新式卡图高度降低了，可以把手卡位置降低 10% 卡高，之后多出来的空间用于扩充 3x6 的战斗区域」＋「下移，底边看不到无所谓」。

### 一、改动

| 项 | 改前 | 改后 |
|---|---|---|
| `HAND_CROP_BOTTOM` | 0（R843：卡底贴窗口下沿） | **12**（≈10% 卡高，卡底沉出窗口） |
| 手牌卡顶 `OWN_HAND_Y` | 601 | **613** |
| 手牌底板 / 徽标 y | 600 / 628 | **612 / 640** |
| 战场可视窗 `GRID_H` | 540（下沿 592） | **552**（下沿 604） |
| 格高 `CELL` | 86 | **88**（6 行 528 + 带 20 = 548 ≤ 552） |
| 格宽 `CELL_W` | 124 | 124（不动，右栏一像素不挪） |
| 战场卡 `BOARD_CARD_H` | 80 | 80（格高 +2 → 上下缝 3 → 4px） |

### 二、这笔账怎么算的

- 手牌区只有 592~720 这 128px，卡高 119 刚好装满。往下沉 12px，卡底必然出窗：卡底 6% 纯留白（7.1px）先被吃掉，剩下约 5px 是属性栏下沿 —— **这一条推翻了 R843「属性栏完整可见」**。店长看过代价后确认「底边看不到无所谓」，要恢复就把 `HAND_CROP_BOTTOM` 改回 0。
- 抬手上限仍守不变量 `OWN_HAND_Y - HAND_FAN_HOVER_LIFT ≥ GRID_Y + GRID_H - 2`（613 − 10 = 603 ≥ 602），**只剩 1px 余量**，以后动底板 / 抬手前先回来算这一行。
- 格子必须真长：只拉高窗口而不改 `CELL`，内容 536 与可视窗差 16px，底下会留一条空白带。取 `CELL = 88` 后余量 4px（与 R863 的 4px 一致），回归新增断言把这 4px 钉死。

### 三、回归

| 套件 | 结果 |
|---|---|
| engine | 全部通过 |
| reward | 全部通过 |
| smoke | 77 通过 / 2 失败（**R148 菜单暂停 / R655 设置浮层暂停**）—— 已用 `git stash` 在改动前的基线上复现同样 2 条，本机环境既有问题，与本轮无关 |

`test_smoke.gd` 的配套改写：
- `_check_hand_fan`：R843 的两条（卡底贴窗 / 属性栏完整）作废 → 改成「卡底按 `HAND_CROP_BOTTOM` 沉出、下沉量锁在 8%~12% 卡高、露出高度 ≥ 85% 卡高」；
- `_check_grid_no_scroll`：`CELL` 应为 88；新增「可视窗 − 内容 − 边框带 = 余量 0~6px」，防止以后只改窗口不空格子。

### 四、出图

`_shots/r872_new_layout.png`（L0 正常局）、`_shots/r863_r872full.png`（满 6×3 战场）。
第 6 行完整、下带与上带对称、手牌卡名与卡图完整 —— 只裁到底部数值。

## 2026-11-25 R871 战斗随机链与非战斗随机链分家

**口径（店长）**：「需要专门有一个战斗随机数，依然来自种子，但是和非战斗随机数不通用。战斗随机数需要决定包括工具使用，卡牌随机的随机数。确保这两个都能被种子确定但是不互相干涉。」

### 一、旧口径的病灶（两个方向都在污染）

战斗种子原来是 `battle_seed = RunState.run_rng.randi()` —— 「每开一场战斗，就从非战斗链上摘一颗」。于是：

| 方向 | 表现 |
|---|---|
| 战斗 → 非战斗 | 打了多少场、什么时候打，会改变之后的地图 / 掉落 / 商店随机 |
| 非战斗 → 战斗 | 前面多抽一次（买件东西、水晶骰子重摇地图），下一场战斗的技能序列就全变 |

「同一条种子重跑必然一致」这件事，之前是靠「全局只有一条链、顺序刚好对上」维持的 —— 只要任何一处多抽一颗就崩。这不是确定性，是巧合。

### 二、改动

| 文件 | 改动 |
|---|---|
| `scripts/run_state.gd` | 新增战斗链：`battle_seq` / `battle_seed` / `battle_rng` + `next_battle_seed()`；`start_run` 一并复位；`fill_toolbar_with_shop_tools(rng_override)` 支持吃战斗流（不传时行为一字不变） |
| `scripts/battle_scene.gd` | `load_level` 改用 `RunState.next_battle_seed()`，不再从 `run_rng` 摘颗 |
| `scripts/game_engine.gd` | `use_tool` 的快送鸭填栏传 `RunState.battle_rng` |
| `scripts/run_save.gd` | 存档带上 `battle_seq`（续档重打这一场拿回同一个种子） |
| `scripts/test_rng_split.gd`（新） | 第 12 套回归 `rngsplit`，22 条关系断言 |

### 三、分工

| 链 | 管什么 | 播种 |
|---|---|---|
| `run_rng`（非战斗） | 地图 / 房间 / 商店 / 事件 / 奖励 / 掉落 / 五换一 | `run_seed`（抽取点一个没动） |
| `battle_rng` + `engine.rng`（战斗） | 洗牌 / AI / 技能随机 / 随机目标 / 工具使用 | 每场 `seed_of("battle", seq)`（卡牌）、`seed_of("battle_tools", seq)`（工具） |

两条链都源出 `run_seed` → 同一条种子重跑，每条链的每一颗都相同；但谁抽多少颗都不改变对方。

卡牌与工具用**不同分类名**派生（`battle` / `battle_tools`）：同一个 seed 的 RNG 序列是相同的，如果共用，工具的第一抽就等于卡牌的第一抽。

### 四、必然的副作用

战斗种子不再消耗 `run_rng`，所以**同一旧种子下，地图之后的所有非战斗随机都会整体位移一位**（少抽了那一次）。这是解耦的必然代价，不是 bug：旧行为本身就是「战斗在偷非战斗链的随机」。实测 engine 7357 条断言全部原样通过 —— 既有测试钉的是规则与关系，不是具体数值。

### 五、验收

* `_verify.py` **十二套**全过：engine 7357✓ / rngsplit 22✓ / fortauto 54✓ / smoke 77✓ / traps 250✓ / trapinput 77✓ / mod 37✓ / bgm 39✓ / reward 26✓ / content 15✓。
* `rngsplit` 只钉**关系**不钉数值：① 非战斗多抽 50 次 → 战斗种子不变；② 打 5 场（每场抽 200 次）→ 非战斗链指纹不变；③ 同种子同场次可复现；④ 快送鸭填栏不推进 `run_rng`；⑤ 场次派生唯一、两条子流不重合；⑥ 真实洗牌两次一致；⑦ 存档带 `battle_seq`；⑧ 源码闸门（不许再出现 `run_rng.randi()` 取战斗种子）。
* 另加两条**反证**：非战斗多抽 5 次必须让指纹变化、模拟旧写法「每场摘一颗」必须让指纹变化 —— 防这两条断言变成「永远相等」的空转。

### 六、踩坑

* 汇总行必须写成 `N 通过 / N 失败`（`_verify.py` 的正则是 `(\d+) 通过 / (\d+) 失败`）；写成「22 条通过，0 条失败」会被数成 `0✓ / 0✗`，看着像没跑 —— R870 的 smoke 踩过同一个坑。
* `battle_seq` 只在 `load_level` 的 **run 分支**推进：演示 / 单关 / 截图验证（`run_active == false`）不该让序号白白 +1。

## 2026-11-25 R870 失控要塞「全自动」：所有要玩家选的操作改成随机选

**口径（店长）**：「不，抽到组合改为随机组合。这张卡是失控要塞，所有要玩家选择的操作都要检查一下，改为随机选，包括选目标选格子选卡组选弃牌区选组合等等，你要确保玩家不进行操作它自动进行。」
→ 这是 R869 的收口：R869 只让立卡「让路等玩家点」，R870 要求**一个面板都不许出现**。

### 一、改动

| 文件 | 改动 |
|---|---|
| `scripts/game_engine.gd` | 新增自动选择器 `has_pending_player_choice()` / `auto_resolve_choices()` / `_auto_resolve_one()` / `_auto_pick_combo()` / `_auto_pick_index()`；`_fort_play()` 收尾改为调用它（原先只收返修 + 淘汰两条）；鸭语耳环自动出牌也接同一口 |
| 同上 | 失控要塞目标白名单补 **9167 合体**（己方盟友/工事）与 **9192 援护炮击**（敌方）；`_merge_spell()` 的「没有预取素体」分支改成 `_random_proto_index()` 随机取一张 |
| `scripts/battle_scene.gd` | 仅注释：`_fort_modal_open()` 降级为安全网（R870 之后正常永不命中） |
| `scripts/test_fort_auto.gd`（新） | 把随机池里**每张**技能卡凭空释放一遍，断言 0 残留待选；`_verify.py` 增第 11 套 `fortauto`（54 条） |

### 二、唯一的关键取舍：自动选牌**不共用主 `rng`**

R869 已经踩过一次：替玩家选「淘汰」时多调一次 `rng.randi()`，就把之后整局的随机序列推后一位，连带撞歪了毫不相干的 R769 开局手牌断言。

所以自动选牌走**独立**随机源：`_auto_rng.seed = hash("%d:%d" % [rng.seed, _auto_seq])`。
* 同一 seed 回放照样可复现（`rng_seed` 已进存档，`_auto_seq` 同序推进）；
* 主序列一动没动 → 引擎其余 7357 条断言全部原样通过，不需要动任何既有期望值。

### 三、覆盖面（`_auto_resolve_one()` 逐条列，漏一条就是死锁）

组合 · 预判①② · 手牌选牌（系统升级/轻量化/回收/填充/淘汰/报废/创意/聚变）· 卡组选牌（许愿/惊喜运单/专注/合体素体）· 弃牌区取牌（返修/复活/暗影步/乌鸦/鲸鱼/懊悔）· 场上格子（涂装）· 招募。
「选 N 张」的分步面板一次解一步，由循环点到没有待办为止（`max_rounds=64` 防呆）。

### 四、顺带发现并修掉的真 bug

`合体 9167` 与 `援护炮击 9192` 都是 `target_mode = unit` 的技能，但**从来不在** `_fort_board_targets()` 的白名单里 → 落进 `_:` 返回空池 → 抽到它们永远当场白跳。验收图第 2/3 张就是「合体」，说明现在真的打得出去了。

### 五、验收

* `_verify.py` 十一套全过：engine **7357✓**、fortauto **54✓**、smoke 77✓、traps 250✓、trapinput 77✓、mod 37✓、bgm 39✓、reward 26✓、content 15✓。
* `fortauto` 的池子是**动态捞的**（机械之心 · kind=技能 · rarity<=2）：以后谁加一张会弹面板的技能，这条立刻红，不需要有人记得回来改测试。
* 出图：`_R870_a.png`（失控要塞第 2/3 张 = 合体，居中立卡、无任何面板覆盖）。

### 六、踩过的坑（写进纪律）

* `FieldState` / `start_game()` 会洗牌并摸 5 张 —— 测试里构造牌库必须在 `start_game()` **之后**重置，否则「3 张素体」有时被摸进手牌又被清掉，合体偶发落空、测试时红时绿（实测 5 次跑出 2 种结果）。
* 别用 `rng` 之外的全局随机给「自动选择」抽签：`_auto_rng` 是为了不扰动主序列，不是为了好玩。

## 2026-11-25 R869 失控要塞随机释放：先立卡、再结算

**口径（店长）**：「那张每使用过一次聚能射击就释放一个随机技能的，需要有技能使用动画：对应技能卡出现在屏幕中央，之后再结算。」
指 **9161「失控要塞」**（本次对战中每**变化过**一张牌 → 随机释放一张机械之心技能卡；「用过聚能炮击」是 R404 之前的旧口径）。

### 一、改动（2 个文件 + 1 个探针）

| 文件 | 改动 |
|---|---|
| `scripts/game_engine.gd` | 三条新事件：`out_of_control_fort_begin`（入场开场）/ `fort_cast_announce`（这一张要放了）/ `fort_cast_result`（放没放成）。**结算顺序、`fort_casts`、rng 消耗一字未动** |
| `scripts/battle_scene.gd` | 事件缓冲 → 分组 → 逐张立卡（`_fort_collect` / `_replay_fort_events` / `_tick_fort_show` / `_draw_fort_show`）；`_curse_busy()` 纳入立卡锁；模态页让路 |
| `tools/_probe_fort_anim.gd`（新） | 30 个种子验证「分组数 = 实际释放数 / 落空组剔除 / 选牌页清理」 |

### 二、为什么不改引擎的结算顺序（本轮唯一的关键取舍）

第一版把 `_fort_play` 拆成 peek / commit 两段，让界面「先亮卡、再结算」，探针立刻抓到分叉：同步路径抽签会**试打失败再换一张**，而「预判这张打不打得出去」永远无法与 `use_spell` 的真实成败严格等价（淘汰 / 合体 / 炮火就位等都有额外拦截）。判错一次，两条路径的 rng 消耗就分家，同一 seed 释放出的技能序列直接不同（实测 20 个种子里有 2〜12 个不一致）。

最终改成：**引擎照旧一口气结算**（`fort_casts` / rng 序完全不变 → 回放、联机、回归零风险），界面把 `begin` 到 `out_of_control_fort` 之间的事件**先缓冲**，按 `fort_cast_announce` 切成「一张卡一组」，再逐组「立卡 → 回放这一组事件」。玩家看到的顺序是「先亮这张卡、再看到它的效果」，引擎侧什么都没动。分工与 R362 诅咒展示一致（那边注释原话：「排队只发生在界面：引擎那几张早已同时入账」）。

### 三、演出参数

| 项 | 值 | 说明 |
|---|---|---|
| `FORT_SHOW_MS` | 620 | 卡面居中（前 200ms 从下方升起 + 0.62→1.0 缩放） |
| `FORT_OUT_MS` | 190 | 缩小 + 八向火星散去（与结算飘字重叠，不额外空等） |
| `FORT_GAP_MS` | 90 | 两张之间留一口气 |
| 卡面缩放 | 2.35 | 与诅咒展示同尺寸 |
| 暗幕 | `(0.05,0.03,0.02) @ 0.62` | 比诅咒更重一档：要压住整块棋盘，卡面是唯一焦点 |

卡面费用按**原值**画（不传 `cost_override`）：用 `engine.cost_of()` 会把当前减费算进去，2 费的双向传送曾显示成 0 费。

### 四、顺手修掉的两处（都在「失控要塞不留交互给玩家」这条既有设计意图里）

1. **淘汰 9174**：`target_mode = none`，走通用分支会挂起 `eliminate_pending` 等玩家从卡组挑一张 —— 立卡演完、界面上还杵着一个选卡页。现就地收掉，且**刻意不抽签**（多消耗一次 `rng.randi()` 会把之后整局的随机序列推后一位，实撞歪了 R769 的开局手牌准备），取卡组第一张合法卡。
2. **模态页让路**：合体 / 传授一类技能会弹出组合页、全屏选卡页，盖在立卡之上。`_fort_modal_open()` 检测到它们就先按住立卡，页面关掉再继续 —— 否则玩家既看不到卡、又要面对一个来路不明的面板。

### 五、验收

- `_verify.py` 十套全过（engine 7357✓ / reward 26✓ / bgm 39✓ / traps 250✓ / trapinput 77✓ / content 15✓ / mod 37✓ / smoke 77✓）。
- 探针：30 seed × 5 张，分组数与 `fort_casts` 逐一对齐，淘汰选牌页无残留。
- 出图：`battle.tscn -- --screenshot --level 0 --r288fort --shotframe 55 / 88`（升起态 / 展示态）。

## 2026-11-23 R863 新卡框接入 · 卡名框 = 稀有度 · 数值下沉到格子

**口径（店长）**：「尝试把最新卡框应用上（卡名框更大的那一款），注意这些卡框可能有微小的大小不同。原本的稀有度旗子丢弃，改用卡名框的颜色来决定稀有度。盟友和工事的下方数值（力量生命速度距离这些）不再绑在卡图下，而是在使用到格子上后，在格子底部显示。格子上也不再需要显示↑和→标记（现在有可行动效果了）。你看看这样操作的话，是否可以减小格子大小？如果可以的话，减小到不需要滚动就可以在战场里显示完整战场的状态。注意需要考虑所有目前和格子关联的特效的适配。」

### 一、改动（4 个文件 + 6 张新素材）

| 文件 | 改动 |
|---|---|
| `assets/ui/card_outer_frame_<六类>.png`（含 `_compact`） | 换成 `art_src/2026-11-23_frames/title18` 的**卡名框加高版**（12 张，全部重导） |
| `assets/ui/card_plate_<六类>.png`（新） | 卡名框**纸面灰度层**，与外框同尺寸同坐标系，`modulate = 稀有度色` |
| `scripts/ui_assets.gd` | 新增 `card_plate(kind)` 取图口（缺图回 null，`CardFace` 回退纯色板） |
| `scripts/card_face.gd` | 本文件是主战场，见下 |
| `scripts/battle_scene.gd` | `CELL` / 卡高 / 边框带 / 格底数值条 / 删箭头，见下 |
| `scripts/test_engine.gd` `test_smoke.gd` `test_assemble.gd` | 旧版式锁改 R863 口径 + 新增 20 余条断言 |
| `tools/_shot_r863_board.gd` `_shot_r863_fx.gd` `_shot_r863_card_style.gd`（新） | 出图核验工具（满场 / 特效 / 卡面六类×三尺寸×七档稀有度） |

### 二、六类框几何：不再假设「六套一样」

`_plate_boxes.json` 里是逐类实测 bbox，直接固化成 GDScript 常量：

```gdscript
const FRAME_PLATE := {  # 卡名框纸面（x0, y0, x1, y1，按卡宽 / 卡高归一化）
	"bard":   [0.1607, 0.0080, 0.8475, 0.2642],
	"enemy":  [0.1703, 0.0000, 0.8283, 0.2563],
	"forest": [0.1882, 0.0114, 0.8324, 0.2221],
	"mech":   [0.1854, 0.0080, 0.8214, 0.2301],
	"common": [0.1690, 0.0080, 0.8379, 0.2301],
	"shadow": [0.1607, 0.0068, 0.8475, 0.2733],
}
const FRAME_ART := { ... }   # 卡图窗，同类结构
```

- 版式判定唯一口仍是 `art_frame_kind(card)`（`other` 映射到 `common`）。
- 三个新几何口：`plate_rect()` / `art_window_rect()` / `name_box()` —— 绘制、跳字、回归共用。
- 卡图窗底边 = 卡名框顶边（六类都是**恰好相接**，不是估算），所以卡图不会被卡名框压住，也不会被框线切断。
- 实测六类确实不同：`shadow` 的卡名框最高（0.2733）、`forest` 最矮（0.2221），差 5% 卡高 —— 按同一个比例切，必有一类错位。

### 三、稀有度：从「缎带」换成「卡名框底色」

- 新增 `rarity_plate_color(card)` = `card.rarity_color().lerp(WHITE, 0.30)`：纸面灰度 × 稀有度色，
  纹理 / 磨损 / 明暗全保留（不是一块平涂色块）。
- `draw()` / `draw_pick()` 的绘制链换成 **卡图 → 卡名框纸面 → 整卡外框 → 字段标志 → 卡名 → 费用**，
  `_draw_rarity_ribbon()` / `_draw_rarity_tag()` **保留实现但不再被调用**（R863 起稀有度只有一条通道）。
- 卡名改浅米白 + 深描边（`PLATE_INK` / `PLATE_INK_OUTLINE`），压在任意稀有度色上都读得出来。

### 四、数值下沉：卡面只留费用，四属性搬到格底

- `_draw_badges()` 剪到只剩费用徽章（力 / 程 / 速 / 生 一律不画，也不再有底部深色属性条）；
  签名保留 `hp / power_override / ... / armor` 只为不动十几处调用方。
- 新口 `cell_stats_rect()` / `cell_stat_cell_rect()` / `cell_stats_values()` / `draw_cell_stats()`：
  战场格子底部 12px 一条，读序固定 **力 / 程 / 速 / 生**（工事无速度 = 三格）。
- 取数仍是 `effective_power()` 等**当前生效值**（R387 硬约束不变）；染色对卡库原型。
- 力量跳字也搬到格底线第一格 —— 卡面属性栏没了，旧坐标会飞到卡外。

### 五、格子缩小：6 行一屏装下，滚动整套退化

| 常量 | 旧 | 新 |
|---|---|---|
| `CELL`（格高） | 110 | **86** |
| `CELL_W` | 124 | 124（不变） |
| `GRID_CONTENT_H` | 660 | **516** |
| `GRID_FRAME_BAND_T` / `_B` | 16 / 10 | **12 / 8** |
| `BOARD_CARD_H` | 92（按格宽等比） | **80**（固定，宽 66.3） |

- `516 + 12 + 8 = 536 ≤ GRID_H 540` → `_grid_scrollable()` **恒假**，`scroll` 钉在 `_grid_scroll_min() = -12`。
  不是「靠 clamp 夹住」，是**范围本身退化成一个点**。
- ⚠️ 上下边框带必须一起收窄：带宽也计入滚动范围，只缩格子不减带宽会得到「内容塞得下、差值 2px」的**假滚动**。
- 删掉 `p.tapped` 时画的 `"→"`（横置改由青色就绪光环表达）；格子上不再有任何 `↑` / `→` 字面量（回归源码锁）。

### 六、格关联特效适配（逐套核过）

| 特效 | 处理 |
|---|---|
| 格底数值条 | 新增，见上 |
| 就绪光环（横置） | 未改：半径本来就相对格子算 |
| 陷阱标记 | 图标从**写死 30px** 改成 `min(CELL_W, CELL) * 0.40`；描边先铺 3.5px 深墨再叠 2px 彩色 —— 浅色陷阱（冰冻 / 毒瓶）压在浅水面 / 草地上时纯彩色边看不见（出图实测） |
| 封锁（大蒜 7017） | 图标从 `CELL_W * 0.50`（62）改成 `min(CELL_W, CELL) * 0.55`（47）：格子变矮后按宽度算会顶到上下边框、把右上角回合数挤掉 |
| 场地标记 | 未改：`FieldArt.draw_frame` 用整格 rect |
| 空袭准星 | 未改：11px 臂长 + 5px 内缩在 124×86 里仍读得出 |
| 敌方行动预览 / 高亮 / 教程 cue / 镜头段 | 全部按 `_cell_rect()` / `_cell_center()` 算，无写死像素；镜头段的**分段语义**变了，见下 |

**镜头语义随几何变化（测试锁也一起改）**：

- `cue_shot_rows([0,5])`：原来跨 6 行塞不进一屏 → 切 2 段；现在整块可见 → **恒 1 段**。
- `cue_should_pan(...)`：原来「目标行在屏幕外才挪」；现在任何行都在画面里 → **恒 false**。
- `intro_pose()`（开场巡场）：横向位移退化（`smax == smin`），只保留放大段；且 `_draw_grid()` 在不可滚动分支里
  直接把 `_grid_intro_t` 置 -1，实战里根本不演。

### 七、验证

- engine **7349✓ / 0✗**（`== 结果：全部通过 ==`）
- smoke **77 / 0**（新增 `_check_r863_board`：CELL=86 / 内容 516≤540 / 不可滚 / 战场卡 66.3×80 / 最后一格在窗内 / 格底数值已接 / 无箭头字面量）
- traps 250 / trapinput 77 / reward 26 / bgm 39 / assemble 0 failures / mana `MANA HUD PASS`
- 出图：`_shots/r863_after2.png`（满场）、`_shots/r863_fx.png`（陷阱 / 封锁 / 场地 / 空袭同屏）、
  `art_src/2026-11-23_frames/r863_card_style.png`（六类×三尺寸）、`r863_rarity.png`（七档稀有度并列）

### 八、附注

- **奖励页 / 选卡页费用徽章没有丢**：`draw_pick()` 仍调 `_draw_badges()`（只剩费用那一个）。
- 「杜鹃」卡图 `assets/pics/9263.png` 缺失，六类验收图里 `bard` 一格显示占位色 —— 素材问题，不是本轮代码。
- 长卡名在 99×119 手牌上字号偏小但不出框，符合「单行 + 自适应缩放」的既有口径。
- 存档兼容：格子尺寸 / 卡面版式都不进存档，旧档可继续读。
- 本轮**没有**重导 exe / APK；发布前仍要走 `fix_guards_loop.py` 等三步包内守卫重放。

## 2026-11-16 R763d 奇异雕像从第二层挪到第一层

**口径（店长）**：「改为一层事件。」（原为 R754 加的第二层专属事件）

### 一、改动（3 个文件，19 增 13 删）

| 文件 | 改动 |
|---|---|
| `scripts/game_layers.gd` | `LAYERS[1]["events"]` 加 `"statue": 16`；`LAYERS[2]` 删掉 statue，原注释改成「R763d 已挪走，别照旧文档补回来」 |
| `scripts/event_scene.gd` | 两处注释「第二层专属」→「第一层专属（R763d 从第二层挪来）」；**逻辑零改动**（`_is_statue()` 只认 `pending_kind`，与层无关）|
| `scripts/test_engine.gd` | 第一层事件池 10 → **11** 种、第二层 15 → **14** 种；新增一条「雕像在一层、不在二层」断言；`R447` 那条硬编码 `size() == 10` 同步改 11 |

### 二、权重怎么定的

沿用原来的 16，没有为了保持占比而重新配平。结果：

- 第一层 11 种 / 总权重 **172** → 雕像 **9.30%**（挪之前第二层是 16/248 = 6.45%）
- 第一层现在的档位：`delivery` 20 → 11.63%｜`struggle` / `arcane` 18 → 10.47%｜`lake_lady` / `martial` / **statue** 16 → 9.30%｜`oblivion` / `divination` / `snow_leopard` / `adventurer` 14 → 8.14%｜`smith` 12 → 6.98%
- 想回到旧观感（约 6.5%）就把权重调到 11；本次**没有**擅自动它。

### 三、验证

- engine **6221 通过 / 0 失败**（`== 结果：全部通过 ==`，EXIT=0）
- assemble 0 failures / mana `MANA HUD PASS` / reward 26 / bgm 39 / traps 183 / trapinput 70 / smoke 75
- `git diff --stat` 19 增 13 删，`-c core.whitespace=cr-at-eol diff --check` rc=0

### 四、附注

- **逻辑本来就不分层**：事件内容由 `pending_event` 决定，层只影响「能不能被抽到」。所以这轮是纯粹的登记表挪动，没有新分支、没有新文案、没有新素材。
- 一局内事件不重复（R68 / R374）：第一层池子从 10 涨到 11，等于多一个事件房能出不同事件。
- 第三层仍无事件节点（5 固定格），登记表里也没有 statue。

## 2026-11-16 R763c 陷阱（放置型工具）可以埋到敌方场地

**口径（店长）**：「陷阱类工具，需要可以放到对方场地上。」

### 一、改动（3 个文件，35 增 5 删）

| 文件 | 改动 |
|---|---|
| `scripts/game_engine.gd` | `TRAP_SELF_HALF_ONLY: true → false`（第 12 行）；`trap_legal_cells()` 注释同步 |
| `scripts/test_traps.gd` | 合法格断言改新口径 + 新增 ④b 段 8 条（敌方半场可放 / 写表 / 敌人踩到 18 伤 / 触发后消失）|
| `scripts/battle_scene.gd` | `_start_trap_drag()` 拖放提示：「拖到绿色格子放置（我方或敌方场地都可以）」；石头仍走「拖到敌方单位身上」|

### 二、为什么只动一个常量就够

- **唯一判据**：`trap_legal_cells()` 里的 `if TRAP_SELF_HALF_ONLY and x < OPPONENT_ROWS: continue`。
- **界面**（拖拽高亮 `_draw_trap_drag` + 松手判定）走 `engine.trap_drop_cells()` → 同一个口，自动跟随；
  它自己不算半场（R78 起就是这条纪律）。
- **渲染** `_draw_trap_markers()` 遍历整个 `trap_fields`，本来就无半场过滤 —— 敌方半场的陷阱照常画。
- **触发** `_trap_path_check()` 只认 `side == SIDE_OPPONENT`，与陷阱埋在哪半边无关；敌方移动
  `path[1..]` 经过即结算（起点不算）。
- 仍排除「敌人进不去的我方 row5」（`forbidden_row_for(SIDE_OPPONENT)`）—— 埋那儿永远踩不到，
  等于白丢一个消耗品。

### 三、新口径

合法格 = 6×3 全盘 **减我方 row5 三格** = **15 格**（再减已被单位 / 场地 / 陷阱占用的）。

### 四、验证

- traps **183 通过 / 0 失败**（原 176，+7 条 R763c 断言）
- trapinput 70 / 0；smoke 75 / 0；engine「结果：全部通过」；assemble 0 failures；
  mana `MANA HUD PASS`；reward 26；bgm 39
- `git diff --stat` 35 增 5 删，`git diff --check` rc=0

### 五、留给下次

- `玩法说明.txt` 至今**没有「工具栏 / 工具」这一节**（R663 起就没写），本次只在 UI 提示里
  说明了「可放敌方场地」。要补玩家文档得单开一轮。
- 炼金炸弹 / 毒瓶埋进敌方 **row0**（敌人起始行）几乎踩不到 —— 那是玩家自己的判断，没加限制。
- `traps.json` 的 desc 原文是「拖到战场空格上放置」，本来就不排斥敌方半场，**没有改**；
  改它会牵扯 `traps_en/ja/es.json` 三份同步。

## 2026-11-16 R763b 打包：Quackill 测试版 exe + APK（顺带修掉三个发布阻塞）

**口径（店长）**：「打包apk和exe」，构建类型选的是**测试版（全解锁）**。

### 一、成品

| 文件 | 大小 | 位置 |
|---|---|---|
| `Quackill.exe`（单文件，pck 内嵌）| 266,076,480 B / **253.75 MB** | `D:\work\卡牌肉鸽_独立版\` |
| `Quackill.apk`（已签名）| 226,721,050 B / **216.22 MB** | `dist/`，另存 `D:\work\卡牌肉鸽_R763b.apk` |

exe 版本资源实测：`ProductName=Quackill` / `CompanyName=risusumai` / `FileVersion=1.0.0` /
`ProductVersion=1.0.0` / `LegalCopyright` 为 risusumai 版权行。
APK：`com.hanyuu.cardrogue` / versionCode 1 / **versionName 1.0.0** / sdk 21→34 /
arm64-v8a + armeabi-v7a，v1+v2+v3 签名全 true（CN=Android Debug），
`assets/{cards,relics,stories}.json` 与工程逐字节一致（178,620 / 16,450 / 9,481 B）。

### 二、先修掉的三个发布阻塞

1. **`_release.py` 漏改产物名** —— R763 只改了 `export_presets.cfg` / `release/玩法说明.txt` /
   `release/自检.bat` / `release/build_apk.sh`，根目录脚本的 `EXE_NAME`/`PCK_NAME` 还是
   `DuckCardsRogue.*`，与说明里「双击 Quackill.exe」直接冲突。已统一为 Quackill（含 `_release` 后缀分支）。
2. **`test_engine.gd` 两条 R763 守卫用了裸 `check()`**，读的是 `res://export_presets.cfg`
   （`.cfg` 不进 pck）→ 第 4 步必红 2 条。已改 `check_src()`（76451 / 76457）。
3. **`export/windows/rcedit` 为空** —— 预设里 `product_name` / `file_version` / `modify_resources`
   都在，但没 rcedit 时 Godot 跳过资源改写，exe 属性仍是模板默认。
   经 gh-proxy 装了 `rcedit-x64.exe` 并写进编辑器设置，本轮 exe 属性才对。
   ⚠️ 这是**机器级**配置、不进仓库，换机要重配（步骤见发布 skill 关键坑 9）。

### 三、验证

- 包内自检（`_release.py` 第 4 步，拿成品 exe 跑）：
  `engine:5383✓ reward:26✓ bgm:31✓ smoke:74通过`，0✗、EXIT=0。
- dev engine 复跑：`== 结果：全部通过 ==`、EXIT=0（日志里 7 条 `ERROR` 全是负例用例的预期输出：
  两条格式化串故意写错、五条 `FieldState.place 拒绝` 是拒绝路径断言）。
- 发布目录清理：删掉遗留的 `DuckCardsRogue.exe`（R698b），现在恰好 3 个文件。

### 四、记账

- `scan_guard.py` 两个漏报 bug 已修：`var X: Type = ...` 不识别、var 行自己被当成守卫。
  正是它报「0 条」才让第一轮白导了一次 exe。
- APK 导出日志有一条 `No suitable library found for GDExtension: godotsteam` —— **预期**，
  GodotSteam 没有 android 变体，移动端本来就用不上 Steam。
- `dist/` 里旧的历史包（R510/R511/R694/R698b/release 各版本）仍在，未清理。

## 2026-11-16 R763b 血条「待扣冻结」泄漏：敌人顶着几十上百血被一刀打死

**反馈（店长转述玩家）**：「昨晚打一半，敌人经常几十上百血一碰就死，所有伤害都可能有这个问题」。

### 一、判定：不是伤害数值，是**卡面数字**停住了

| 层 | 结论 | 依据 |
|---|---|---|
| 引擎扣血 | **无问题** | 探针实测 60 血敌人挨一刀 3 点 → `p.health` 57、仍在场上、`_destroy_dead()` 没误删；`_unit_damage_taken` / `_reap` 全是 `health <= 0` 才删 |
| 卡面显示 | **有 bug（本轮修的就是它）** | `battle_scene` 的「一冻一掉」配对断了，数字永久停在扣血前 |

链路：`_hit_unit()` 先发 `fx_impact`，`battle_scene` 用 `_freeze_hp()` 把卡面数字**冻结在扣血前**，
等那条 `fx_hit` 的真落点事件到点才 `_drop_hp()` 放手；而 `_fx_claim()` → `_fx_unqueue_hit()`
会把同格**已排队**的 `fx_hit` 整条删掉 —— 冻的那笔从此没人放。
→ 该单位**第一次挨打就中招**时，卡面就永远显示满血（60 / 100），实际血一路掉，直到被打死：
玩家看到的就是「几十上百血一碰就死」。`_hp_pending` 只有重开战斗 / 关卡才清，所以整场都不自愈。

### 二、改动（`scripts/battle_scene.gd` `_fx_unqueue_hit()`，+10 行）

删那条 `fx_hit` 之前先判断：`hold == true` 且 `pl` 还有效 → 先 `_drop_hp(pl)` 再删。
`hold` 是「这一笔已冻结」的标记（`_fx_retime_hit()` 补冻的也会置 true），所以只放该放的。

### 三、验证

- 探针 `tools/_t_r763b_hp_pending_probe.gd`（headless 可跑）：
  修前 `pending=[3]`、显示 **50** / 实际 47；修后 `pending=[]`、显示 **47** / 实际 47。
- 八套回归全绿：assemble ✓ / mana ✓ / engine **6220✓** / reward 26 / bgm 39 / traps 176 / trapinput 70 / smoke 75。
- ⚠️ 这条没并进 `test_smoke` 的自动用例（只留独立探针）—— 下次动血条演出时建议补一条，防再静默复发。

### 四、顺带确认「不是 bug」的两处

- 常数测量员 9260「由近及远、每个目标吃满它**当前**生命」：卡面口径，`mini(left, q.health)` 逐字实现，打谁都是刚好打倒。
- 精密计算者 9261 把**我方**入场的盟友/工事压到 15 生命：也是卡面写明的「对方」，别当成误伤。

### 五、其余已知边缘（本轮不修，先记账）

`shield_redirect`（护盾生成器）冻结在**生成器**身上、`absorb_fx` 按**落点单位**放手：
生成器当场被打死时那笔无人放（单位已死、看不到）；若生成器格随后站进别的单位，会放错一笔。
属边缘，需要在 `absorb` 那条链上按「同一实例」匹配，别顺手改成按格匹配。

## 2026-11-16 R763 正式构建身份 + 单实例 + 诊断包；能本地处理的发布阻塞先收口

**口径（店长）**：「能替我处理的阻塞现在就动手；不行的话先做建议完成的内容」。

### 一、本轮实际落地

| 线 | 内容 | 验证 |
|---|---|---|
| B1/B6 构建身份 | `GameBrand.VERSION=1.0.0`、`FOOTER` 改纯 `v{v}`；标题页改走 `footer_text()`；四个导出预设统一 `Quackill*.exe/apk`、厂牌 `risusumai`、`modify_resources=true` | engine 源码锁 + 真实 exe 属性 |
| A6 单实例 | 新增 `scripts/app_instance_guard.gd`，autoload 首位；`user://instance.lock/` 目录锁，活 PID 拒绝、死 PID 回收；headless / 截图探针跳过 | 抢锁 / 第二进程拒绝 / stale 回收 / 正常释放四项回归 |
| A8 诊断包 | `logs/godot.log` 5 份轮转；新增 `scripts/diagnostic_bundle.gd`，设置页「对局」页可导出本机 zip；不收遥测；回归只收测试档 | engine zip 可读回 `system_info.txt`；中英文按钮截图验收 |
| 工具链 | 本机补 `rcedit v2.0.0`，写入 Godot 编辑器设置 `export/windows/rcedit` | 重新导出后 exe 属性不再是 Godot Engine |

### 二、真实导出结果（不是预估）

- 文件：`dist/Quackill_release.exe`，**260.1MB**，嵌入 pck。
- Windows 属性：`FileDescription=Quackill`、`ProductName=Quackill`、`CompanyName=risusumai`、`FileVersion/ProductVersion=1.0.0`。
- 导出目录无 `steam_appid.txt`；仓库根也没有该文件；导出预设 `*.txt` 排除规则保留。
- 导出包 `--headless --quit-after 2` 启动通过；只有预期的「No appID found，成就跳过，游戏照常」警告。
- ⚠️ `rcedit` 位于 `C:\Users\Administrator\.workbuddy\binaries\rcedit\rcedit-x64.exe`，是**机器本地工具**；换机不重配会退回 Godot Engine 版本资源。

### 三、测试与边界

- engine **6220✓ / 0✗**（R762 的 6203 基础上新增 17 条 R763 断言）。
- smoke **75 / 0**；新增设置页诊断按钮几何与不越界断言。
- `i18n/validate_interface.py` 仍只剩 5 个既有失效锚点（`REWARD_TOOL_FULL_SWAP` / `REWARD_TOOL_FULL_BTN` / `GALLERY_SUMMARY_LOCKED` / `STORY_GRANTS_BOTH` / `RECORD_MORE_RELICS`），本轮没有新增红项。
- `i18n/validate_spanish.py` 从 23 项降到 **14 项**：补齐 privacy / telemetry / diag 四组西语骨架，剩余是既有卡牌术语与事件选项数锁。
- 中 / 英 / 西三语设置页诊断按钮均已截图验收；英文长描述会按可用宽自动缩字。
- **没有改 `project.godot` 的 `config/name`**：它决定 `user://` 路径，改了等于老玩家存档换目录；展示名走 `GameBrand` / `product_name`。

### 四、仍然不能替店长做的阻塞

1. **Steamworks 后台建 9 个成就并 Publish**：需要店长账号；代码与图标已备好，后台未建之前 A3 仍不算过。
2. **自有 AppID 的成就真解锁 / 每日排行榜建榜、上传、前十读取**：本机只能验接线与离线降级，不能拿 Spacewar 冒充。
3. **Steam 构建上传、干净 Windows 机 / 非管理员 / 中文路径启动**：需要构建账号与另一台干净机；本机导出只能算包体自检。
4. **商店页素材与 Capsule / 5 张 1920×1080 截图 / AI 披露 / 年龄分级**：需要设计定稿与后台填写，不能由代码替代。
5. **云存档后台规则（Auto-Cloud 白名单）**：代码文件和排除项已列，但必须到 Steamworks 后台配置后跨机验收。
6. **A6 真机双开弹窗**：单元测试已覆盖锁逻辑，仍建议在正式包上人工开两次确认提示与退出观感。

## 2026-11-15 R757 漩涡 9186 恢复成普通卡池卡（3 费）；水元素给的那张才是 0 费

**问题（店长）**：「漩涡现在 0 费吗？正常是 3 费，水元素效果才会变 0」→「漩涡本身应该在卡池里，作为 3 费卡」。

**根因不是单点**：R691 把「费用变为 0」按「被拿到的那张」落地时，直接把卡库本体改成了 0 费，
同时又受 R382 的剧情锁约束，于是三层口径一起偏了：

| 层 | 改前（R691 / R382） | 改后（R757） |
|---|---|---|
| `cards.json` 9186 | `cost: 0` + `locked: true` | `cost: 3`，无 `locked` |
| 获取渠道 | 只靠故事 2 解锁（grants `[9186, 9187]`） | 随机池 / 商店直接可拿 |
| 水元素给的副本 | 本体 0 费 → 副本自然 0 费 | 本体 3 费，**只有副本被写成 0 费** |

**改动**：

- `cards.json`：9186 `cost 0 → 3` 并删 `locked`；9068 卡面补「，其费用变为 0」。
- `game_engine._water_element_fetch()`：`from_dict` 出来的副本显式 `vortex.cost = 0`
  —— 本体已是 3 费，不能再靠「继承卡库」白拿。
- `stories.json`：`episode2.grants.cards` `[9186, 9187]` → `[9187]`。
  ⚠️ 不能只删 `locked` 留着 grants —— R355 的守卫（「grants 点到的卡必须 locked」）就是拦这个，
  第一次跑就红在「卡 9186 没标 locked（本来就在池里）」。
- 测试：奖励池 201→202（reward 注入用例 219→220）、森林精魄池 70→71；
  R382 段从「两张」改成「只剩鹅」（claim 1 张 / ban 名额 +1 / 连禁 1 张就撞额度）；
  R690 段加「本体 3 费 + 副本 0 费」双断言。
- i18n 四语（含 zh_canonical）：水元素「其费用变为 0 / Its Cost becomes 0 / そのコストは0になる / Su Coste se reduce a 0」。

**回归**：assemble 0 失败 / mana PASS / engine **6132✓ 0✗** / reward 26✓ / bgm 39✓ / traps 176✓ /
trapinput 70✓ / smoke 74✓；userdata 已备份还原（RESTORE_VERIFY OK）。

**踩坑记录**：验证期间另一个 headless `test_smoke` 进程（19:19）和本轮 engine 抢同一份 `user://`，
engine 两次莫名中退（352 ✓ / 3502 ✓ 处，无 ✗、无 Parse Error）。空出进程后同一条命令 6132✓ 全绿
—— **与引擎无关，是存档目录被两个进程同时读写**。以后跑回归前先确认没有别的 godot headless 在跑。

## 2026-11-14 R724 手牌命中按「画出来的」几何算：修「点手牌却选中滚下来的后排单位」

**症状（用户）**：「点击手牌时，有可能会点击到自己后排的卡（如果后排滚动到下面去了的话）」。

**根因不是层级、也不是遮挡**：手牌的**命中矩形**和**绘制几何**是两套。
`_hand_hit` 只做了`反向旋转`，用的是 `_hand_rect` 的**未放大**矩形；而 `_draw_hand_card` 画的时候：

| 视觉处理 | 位移 | 进不进旧命中 |
|---|---|---|
| 选中放大 `HAND_SELECT_SCALE=1.30`（绕卡底中心） | 卡顶 619 → **583**（高 119→155） | ❌ 没算缩放 |
| 悬停抬手 `HAND_FAN_HOVER_LIFT=28` | 再往上 28 | ❌ 没算抬手 |
| 回合归属 `_hand_turn_dy`（我方 −3 / 敌方 +6） | ±3~6 | ❌ 没算 |

三样叠起来（选中 + 悬停）卡顶能升到 **y≈524**，而棋盘可视窗下沿是 **y=592** —— 也就是
**68px 的卡面画在棋盘上面，点它却算给了棋盘**。最后一行（玩家后排）滚到 y 458..582 时，
那 68px 正好盖住它，于是「点自己的手牌 → 选中自己后排的单位」。

**修法（唯一几何口）** —— 新增 `_hand_hit_geom(i, pos, lift, selected)`，与 `_draw_hand_card`
**逐行对齐**（`_hand_rect` → 减 lift → 加 `_hand_turn_dy` → 绕卡底中心旋转 ÷ 缩放）：

- `_hand_hit_painted(i, pos)`：点击 / 拖拽 / `_hand_index_at` 用。含 lift + `HAND_SELECT_SCALE`。
- `_hand_hit(i, pos)`：**保持静态**（lift=0、不放大）—— 只给悬停用。
  ⚠️ 悬停判定**绝不能**把 lift 算进来：抬手由悬停本身驱动，会「抬起 → 点不在卡上 → 落下 → 又命中」地闪。
  悬停这边只补了「选中放大」（`_hand_hit_geom(i, pos, 0.0, _is_hand_selected(i))`）。
- `_on_left_click(pos, hand_hint := -1)`：松手分支把按下时命中的 `_press_idx` 带过去。
  否则「按下在卡上 → 松手前 hover 被清 → 重算算不到」这一下又漏给棋盘。

**回归**：`test_smoke` 的 `_check_hand_fan` 加 R724 守卫 —— 取**中间那张**（满手时两端卡横向
已探出棋盘列 x>776，够不到格子，第一版取 `n-1` 直接空转），对「选中+悬停 / 选中 / 悬停」
三种形态各扫 5×5 个绘制点：
- 新几何必须 75 点全中（否则报「放大/抬手没进命中判定」）；
- 同时用旧几何（lift=0、不放大）对照，**必须漏 >0 点**，否则报「用例没踩到旧漏点」——
  防的是以后布局一变、用例变成空转还照样绿。当前实测：**75 全中，其中 15 点是旧逻辑会漏给棋盘的**。

**行为变化（有意）**：选中卡放大后盖住的那几十像素，现在归手牌（= 再点一次 = 使用 / 取消），
不再归棋盘。放置随从想点最后一行的被盖住的格子 → 先取消选中，或点该行没被盖住的部分。
`test_smoke 73✓ 0✗`、`engine 6068✓ 0✗`，八套全绿；userdata 已备份还原（RESTORE_VERIFY OK）。

## 2026-11-14 R696b 入牌库动画修好：起点移出弃牌槽 + 「+1」飘字 + 落库金环

**口径（用户）**：上一轮给了三个方向，用户选「后两条」—— ② 加「+1」飘字 + 牌堆脉冲、
③ 只挪起点。**没有**采纳 ①（9002 从出牌位置起飞），所以飞行仍是短程，但起点换了地方。

- **起点移出弃牌槽**（这才是「看不见」的根因）：新增
  `const DECK_FLY_FROM := Vector2(DECK_X - 230.0, DECK_Y + CARD_H / 2.0)` = **(930, 622)**。
  旧值 `(DECK_X + ZONE_W/2, DECK_Y - 130)` = (1200, 454) 整段压在弃牌槽里
  （弃牌区 = `DISCARD_Y..+ZONE_H` = 442..538），卡背叠卡背。
  新起点落在牌堆**左侧空草地**：x 在满 10 张手牌最右沿（≈875）之外、y 低于「我方生命」
  面板 —— 261px 横飞，全程不穿任何 UI。来源仍可由 payload 的 `from` 覆盖。
- **落库脉冲**（新队列，语义单一）：`_deck_pulse: Array` + `_draw_deck_pulse(drect)`。
  金色方框从 `grow 1` 外扩到 15 + 双层描边，衰减用 `pow(1-t, 0.55)`（线性到一半就看不见了）。
  **不复用** `_transform_fx` 的紫环 —— 那支的 deck 分支会写「变幻」二字，
  用在「库存整理」上是对的，挂在「入牌库」上词不达意（这也是上一轮看起来「没有加入动画」
  的一层原因）。两环叠加：紫环 = 卡组区变了，金环 = 有卡加入。
- **「+1」飘字**：金色 `Color("ffd76a")`，落点 `(DECK_X - 30, DECK_Y + 26)`（牌堆左沿外
  17px，不压张数徽章、不压弃牌区名字），`start = n + 300`（等 320ms 飞行结束再冒，
  否则被卡背盖住）、`dur 620`。
- **接线**：`deck_added` 一处 + 「能量屏障」/「过载」两处（都是真往抽牌库塞了一张卡）
  各 append 一次脉冲；飘字只在 `deck_added` 加（另两处本来就有自己的长飘字）。
- `_deck_pulse` 必须**自己 filter 收掉 + 计入 busy**：不收会钉死 busy（回合推不动），
  不计入会不逐帧重绘（动画卡在中间一格）—— 这是本场的坑，第一版补丁就漏了 busy 那行。
- **新增出图入口 `--deckfly`**：`battle.tscn -- --screenshot --deckfly --shotframe 145|215|700`。
  截图模式默认跳过 `deck_added` 的演出（`if not _shot_pending`），这个入口临时放行一次。
  ⚠️ 出牌帧**固定 120**，不写成 `_shot_frame - N`：那样每次截图都落在出牌后同一毫秒，
  拍不到「飞行中 / 落库后」两个阶段（本场连拍三张一模一样的图才发现）。
- 测试：`test_traps` 92 → **100**。几何不靠硬编码 —— `load(...).get_script_constant_map()`
  读出 `DECK_FLY_FROM / DISCARD_Y / ZONE_H / DECK_X` 现算，断言「起点不在弃牌槽」。
  另有源码守卫：队列 / 绘制口 / filter / busy / 飘字 / `--deckfly` 六道。

## 2026-11-14 R696 检查：安卓看故事 / 幽深回响入牌库动画（**只查不改**）

**口径（用户）**：「检查一下安卓端能不能正确查看下面的故事。然后，检查一下幽深回响发动后有没有
正确的加入卡组动画」。本轮没有改任何代码，`git status` 干净；结论与复现法记在这里，方向等定。

### 一、故事页在安卓上没问题（实机链路验证，不是读代码推断）

- 输入全走 `UiDrag`，只收鼠标事件；安卓触摸由 `emulate_mouse_from_touch`（默认开）模拟成鼠标，
  所以滑动有效（R405 那条注释写的就是这个结论，本轮实测确认它还成立）。
- 用真实 `InputEventScreenTouch / InputEventScreenDrag` 走同一条链路：
  - 列表上滑 `0 → 4`（共 11 段，720 高只露 7 行），滑到底后最后一段在屏内；
  - 上滑**不会**被误判成点击（`sel` 仍 `-1`）；
  - 正文拖滚动 `0 → 1` 且 `sel` 保持 —— 拖正文**不会**触发「点任意位置关闭」。
- `window/stretch/aspect=expand` ⇒ 逻辑尺寸恒 ≥ 1280×720，只会更宽；20:9（1600×720）实拍列表 /
  正文 / 档案段（第 11 段「档案·通缉令」）排版都正常，「第 1-7 段 / 共 11 段」与滚动条都在。
- 导出：`stories.json` 没被 `exclude_filter` 干掉，方向锁 landscape + immersive 全屏。

### 二、幽深回响（9002）入牌库：链路对，但肉眼等于没有

数据层完全正确（探针实测）：`_echo_cast()` 先 `state.deck.append(copy)` 再
`action.emit("deck_added")` → `_on_engine_action` 的 `deck_added` 分支 →
`_deck_fly` + `_transform_fx(zone="deck")`；`_tick_anims()` 把它算进 busy，320ms 后清空。
抽牌库 8→9、副本是独立实例、飞行 1 条且按时收尾 —— 判据全绿。

**看不见的原因在坐标**（`battle_scene.gd` 约 12038 行）：

- 起点默认 `Vector2(DECK_X + ZONE_W / 2.0, DECK_Y - 130.0)` ≈ `(1200, 454)`，而弃牌区正好是
  `DECK_Y - 142 … DECK_Y - 46` —— **一开始就生在弃牌堆范围里**；
- 落点约 `(1191, 622)` 就是牌堆中心，`scale` 收到 `1.0`，最后又被 `_draw_card_back(r)` 盖成同一张卡背；
- 全程 168px、卡背叠卡背。实拍三帧：只有临时加洋红描边那帧能看出飞行卡位置。

**同病相怜**：`game_engine.gd` 五个 `deck_added` 发射点（6713 / 10614 / 10750 / 15138 / 18984
= 镜面反射 / 幽深回响 / 生产订单 / 组合 / 集束炮台）**全都没传 `from`**，一律吃那个默认起点。

**方向已定**（用户选 ②③，已在上一条 R696b 落地；① 未采纳）：
1. 9002 从**出牌位置**起飞（payload 带来源，手牌区 → 抽牌库，约 550px，全程空地，看得清、不跨屏）；
2. 加「+1」飘字 + 牌堆脉冲（五个发射点一起受益，不动轨迹，最省）；
3. 只挪起点（移出弃牌堆，不再像「从弃牌堆里冒出来」，但飞行仍短）。

### 三、以后验效要避开的两件事

- `deck_added` 分支带 `if not _shot_pending:` —— **截图模式天然不播**，靠 `--screenshot` 取证会
  得到「没动画」的假象。要么临时关掉这个开关，要么走真实链路探针。
- `_ready()` 里的演示早于 `engine.action.connect` —— 在那里打牌，信号发了**没人听**；必须延到
  后续帧（本轮实测第 12 帧起才接得上）。

## 2026-11-14 R695 满栏照掉 + 工具可丢弃 + 奖励「不拿也能过」

**口径（用户，两条）**：①「我希望满栏掉落，并且现有道具可以丢弃。」②「现在所有奖励界面的
『放弃这件』都可以改为返回。不需要专门点放弃，而是允许玩家不拿直接过（并且在到下一个未探索
的格子前都可以回来拿回忘拿的奖励。注意暗动力之类的强制机制要正确）。」

- **满栏掉落**：`roll_battle_tool_drop()` 删掉 `if trap_free_slots() <= 0: return -1`。旧版
  3/3 的玩家 10% 掉率悄悄变成 0%（而且掉了也进不了队列），这才是「满栏永远刷不出工具」的根因。
  现在满栏照掉、照进队列；装不进去由下面两条出路解决。
- **工具可丢弃**：`RunState.discard_trap(slot)`（与 `consume_trap` 同形不同义：一个是「用了」，
  一个是「不要了」——无退款、无记录）。战斗工具栏每个已填槽的右上角多一枚「×」小徽章
  （`_trap_discard_rect` / `_try_discard_tool`，20×20 骑在槽角外，命中排在「按下槽」**之前**，
  否则永远点不到）；**两段式**：第一下只上膛（`TOOL_DISCARD_MS` 2600ms 内有效），第二下才真丢，
  过期自动熄火。不做模态确认框：战斗里每一秒都在读盘面，而丢弃不可逆，同一个小 × 点两次最省事。
- **满栏领工具**：`claim_pending_reward()` 对满栏仍然返回 false（数据层防线不动），界面把
  「点了没反应」换成**摊开换一个**：工具详情页在 `trap_free_slots() <= 0` 时于正文下方画 3 个
  旧槽（图标 + 名字 + 「丢掉它」），点一个 = `discard_trap` 后立刻 `claim_pending_reward`
  （顺序不能反，先领后丢会白丢一个）。正文 `body_h` / `bottom` 同步让开 `TOOL_SWAP_H = 100`。
- **奖励不拿也能过**：五枚「放弃」按钮**全部撤掉** —— `放弃这件`（道具 / 二选一）、`放弃这组` /
  `不可放弃`（卡牌三选一）、`放弃这次删卡`、`放弃这次兑换`。留按钮不叫「返回」，直接删：每个视图
  左上角本来就有「← 返回列表」，再并排一枚同义按钮只是重复。条目留在队列里（state 仍是 pending）。
  卡牌三选一的底部排版从 5 枚变 4 枚（`"skip"` 键保留但宽 0，外部探针按名字取几何不会炸）。
- **自动离开判据改口径**：`RewardPanel.can_auto_leave_after_reward(over_shown, blocked)` —— 第二参
  从「待领条数」变成「暗动力是否扣着卡牌」。R389 的「必须领完才走」撤销：关窗即走，没领的跟着
  地图左上「✦ 待领奖励 N」走。
- **作废窗口（唯一到期点）**：`RunState.forfeit_pending_rewards()` 内部走
  `skip_pending_reward()`（不另写一套账：道具登记 `skipped_relics` / 清 `pending_relic_drop` 全都算数，
  暗动力拒绝放弃卡牌的闸门也照旧生效）。三处触发：`advance()` 的 `is_new` 分支、`flyer_teleport()`
  的落点、`advance_layer()` 的换层。**原路走回走过的房间不作废**（用户口径只到「下一个未探索的格子」）。
  三处都把条数放进返回值 `"forfeited"`，`map_scene` 据此弹 `MAP_REWARD_FORFEIT`。
- **暗动力（6054）**：代价一点没减 —— 卡牌页不再有「不可放弃」，改为把强制落在**两处可见处**：
  列表「完成」置灰（原本就是这条判据）+ 卡牌页底部新增红字「暗动力：必须当场拿取一张卡，不能留到
  以后领」。作废那条后门也被 `skip_pending_reward` 拦住（`forfeit_pending_rewards` 返回 0 条）。
  跨场景闸门（`map_scene._ready` 重开面板）原样保留。
- **i18n**：删 5 键（`REWARD_SKIP_THIS` / `REWARD_SKIP_GROUP` / `REWARD_CANNOT_SKIP` /
  `REWARD_SKIP_DELETE` / `REWARD_CORE_SKIP`），加 4 键（`REWARD_TOOL_FULL_SWAP` /
  `REWARD_TOOL_SWAP_TAG` / `REWARD_TOOL_SWAP_NOTE` / `REWARD_TOOL_FULL_BTN`），
  `REWARD_MANUAL_PROCESSING_NOTE` 改写成「关掉界面不会丢，进下一个新格子前都能回来领」；
  `map` 加 1 键（`MAP_REWARD_FORFEIT`）。四语同步（zh / en / ja / es），
  分域计数 reward 124→123、map 244→245、总数仍是 **794**（es 校验器的总数锁不动）。
  canonical 里 4 条失衡的 `glossary_reuse` 锚点（放弃这次删卡 / 放弃这次兑换 / 不可放弃 / 放弃这组）一并删除。
- **作废要覆盖每一类条目**：`skip_pending_reward` 末尾那句「统一置 skipped」以前只对「非 relic」生效，
  二选一（`relic_or_key`）与核心兑换会顺带被置灰、但二选一的候选道具**没登记** `skipped_relics`。
  现在二选一走它自己的放弃口 `skip_key_choice(idx)`，其余结构性条目走统一置灰 —— 否则漏一种，
  地图入口那个「✦ 待领奖励 N」就永远不归零。
- **测试改口径**：`test_traps` 44→**92**（满栏照掉 200 场 8~32 次、满栏入队→拒绝→丢弃→领进来全链、
  作废幂等、暗动力不作废卡牌、二选一/核心也能作废、`can_auto_leave` 三种组合、
  源码级锁「再无放弃按钮」+ × 命中顺序）；
  `test_engine` R389 三条判据改写成 R695 三条、R440 的「放弃这组→不可放弃」锁改成「已撤」；
  `test_smoke` 的 R389 用例改成「没领也走 + 暗动力不动」、R442 第 ② 步改成「按钮宽 0 且退出不改状态」。
  临时探针（已删）验过两段式：`20×20` 命中区、第一下不丢、第二下丢、上膛过期不误丢 7/7。
- **出图**：`battle.tscn -- --screenshot --tooldemo --level 0 --shotframe 200`（工具栏三枚 × 徽章）；
  `-- --screenshot --tooldemo --toolfull --shotframe 260`（满栏道具详情页的「换一个」栏位 +
  右下「工具栏已满」灰按钮 + 底部说明）。
- **验证**：`python _verify.py` → assemble / mana 通过，engine **5963✓ 0✗**、reward **26✓ 0✗**、
  bgm **39✓ 0✗**、traps **92✓ 0✗**、trapinput **36✓ 0✗**、smoke **72✓ 0✗**，`== _verify：全部通过 ==`；
  `validate_interface.py` → **794 条全过**（reward 123 / map 245）、`validate_spanish.py` **22113 checks**、
  `validate_glossary.py` 全过；跑前备份 `app_userdata/卡牌肉鸽`（22 文件，含 `profile.json` +
  `run_save.sav`），跑完逐文件还原 `RESTORE_VERIFY OK`。
- **已知取舍**：满栏掉出来的工具**不会**自动顶替任何一个旧工具 —— 必须玩家自己点 × 或点「换一个」；
  「顺手自动丢最旧的」这种省事做法会替玩家做不可逆的决定，不做。
- **提交边界**：`run_state.gd` / `reward_panel.gd` / `battle_scene.gd` / `map_scene.gd` +
  四份 interface JSON + 三套测试 + 本文件。`battle_scene.gd` / `test_engine.gd` / `test_smoke.gd` 保持 CRLF。

## 2026-11-13 R669 图鉴左栏说明溢出：按语言撑高羊皮纸边框

**口径（用户）**：「gallery 左侧，文字明显溢出边框。修复，可以加大边框，或者把文字整段移到下面」。采用**加大边框**，中文版式保持原样。

- **根因**：`gallery.tscn` 里 `Hint` 的 rect 底边（相对 `LeftPanel` 402）本来就超过面板底边（412 - 52 = 360）42px；中文只有 4 行所以看不出来，西语玩家页 7 行 / 敌人页 8 行自动换行后，`La búsqueda incluye nombres /` 起整段画到框外。不是翻译文本或字体问题，是矩形与面板都没跟着语言变。
- **实测行数**（一次性探针 `_preview/r669_hint_probe.gd`，192px 宽 / 12px 字号 / WORD_SMART）：zh 4、ja 5、en 6、es 玩家 7 / 敌人 8。headless 后端 `get_line_height()` 会放大到 36，窗口实测行距约 19px，因此**不直接用行高定值**。
- **修复**：`scripts/gallery_scene.gd` 新增 `_fit_hint_panel()`，在 `_rebuild_kinds()` 写完 hint 后 `call_deferred` 调用；中文直接 return（维持场景原值 412 / 402），其余语言按 `hint_label.get_minimum_size().y` 与「行数 × 19px」取大者，撑高 `LeftPanel.offset_bottom` 与 `Hint.offset_bottom`，底部留 14px 呼吸位。`HINT_MIN_LINES`（ja 5 / en 6 / es 8）保证切到敌人页或 minsize 尚未刷新时不会算小。只动两个显示层 offset，不改场景文件、网格、右栏或任何战斗逻辑。
- **截图证据**（隔离档案 `E:/tmp/r668_*_appdata`）：`_preview/r668_spanish/gallery.png`（西语玩家页，7 行全在框内）、`gallery_enemy.png`（西语敌人页，8 行全在框内）、`gallery_zh.png`（中文对照，仍是原 412px 框、三行完整）。配套 `*_left_zoom.png` 为 2 倍放大裁图。
- **验证**：`test_i18n.gd` **31/0**、`validate_spanish.py` **21978 checks**、`validate_interface.py` **788 条全过**；`tools/_run_r663_verify.py` → assemble / mana 通过，engine **3786✓ 0✗**、reward **26✓ 0✗**、bgm **39✓ 0✗**、traps **44✓ 0✗**、trapinput **36✓ 0✗**、smoke **70✓ 0✗**，`[RESTORE_VERIFY] OK（70 项）`、`[REGRESSION] GREEN`。engine / traps 计数随并行工作区档案浮动，判据只看 0 失败。
- **提交边界**：只提交 `scripts/gallery_scene.gd` 与 `HANDOFF.md`；R663/R667 陷阱、9005/9037/9055 机制及并行 engine/shop/map/battle hunks 继续留工作区。

## 2026-11-13 R668 西班牙语版本：运行时、术语、战斗与图鉴验收

**目标**：交付可选、可运行、可回归的 Español 版本，不停留在静态 JSON。中文权威数据、内部 ID、存档字段、AI 与战斗判断不改；显示层按 `es → en → 调用方中文 fallback` 回退，中文直接返回中文。

- **运行时桥**：`GameI18n` 统一读取 `res://i18n/<domain>_<lang>.json`，领域、原文、模板、反向映射与卡面缓存按语言隔离；显式 `L10n.t(key, "en")` 不受当前西语影响。标题、首次选择、设置语言页与系统 `es` locale 已接入。
- **界面装订**：canonical 六域共 **788 条**（shop 68 / reward 120 / map 244 / battle 72 / shell 195 / shared 89），英、日、西三语键完整。战斗含 41 个稳定关卡 key、洞穴事件关、5 个分级、回合横幅、HUD、费用、效果区、胜利与结算；`GameLevels.display_name()` 只翻译显示名。
- **全内容数据**：西语覆盖 315 卡、62 道具、3 角色、4 陷阱、26 事件/64 段正文、11 剧情/54 行、11 成就提示、155 条事件交互、788 条界面与 56 条骨架。卡牌、道具优先按稳定 ID；事件与正文保留占位符、前导换行及书名号提及扫描。
- **术语与图鉴**：卡库 199 种特性中，83 种复用卡名/canonical，剩余 116 种由 `glossary_es.json` 补齐；既有 `glossary.json` 继续服务英日。图鉴标题、计数、搜索、筛选、详情卡名、特性与正文均已本地化；筛选显示值与中文内部值分离，搜索同时保留中文与译文索引。
- **长文本与中文素材**：费用、效果区和图鉴标题按宽度缩字；西语搜索提示缩短但不丢语义。非中文胜利标题用本地化面板，中文仍显示原 `battle_win_ribbon.png`，未改定稿素材。
- **截图暴露的显示修复**：自绘大按钮与后续回合横幅接入既有 battle key；空 `_hover_relic_tip` 不再画出 480px 黑色底板。该黑条是原有显示守卫缺失，不是横幅或西语译文；修复仅为空文本提前返回，不改陷阱/战斗逻辑。
- **截图证据**（均用 `E:/tmp/r668_*_appdata` 隔离档案，不读写真实玩家进度）：`_preview/r668_spanish/title.png`、`event.png`、`gallery.png`、`battle.png`、`victory.png`、`victory_zh.png`。最新战斗大图完整显示 `Fin del turno`，胜利页为 `Victoria / Oro obtenido / Ver recompensas`，中文胜利对照仍为原美术字。
- **验证**：
  - `python i18n/validate_spanish.py` → **SPANISH I18N OK: 21978 checks**；
  - `validate_interface.py` / `validate_noncard.py` / `validate_narrative.py` / `validate_event_ui.py` 全过；
  - `test_i18n.gd` → **31 通过 / 0 失败**；临时 `--export-pack` 后以 `--main-pack` 从包内重跑同为 **31/0**，新增 JSON 无需额外修改导出预设；
  - 干净 HEAD + 仅本提交暂存内容的独立快照：西语校验 **21906 项**（R663 真源缺席时陷阱/三项增强断言按权威数据休眠），运行时 **31/0**；完整回归 assemble / mana 通过，engine **5870✓ 0✗**、reward **26✓ 0✗**、bgm **39✓ 0✗**、smoke **70✓ 0✗**。快照复用主工程有效导入缓存以避免 Godot 冷导入预载崩溃，源码与数据全部由 git index 生成；
  - `python tools/_run_r663_verify.py` → assemble / mana 通过，engine **5887✓ 0✗**、reward **26✓ 0✗**、bgm **39✓ 0✗**、traps **36✓ 0✗**、trapinput **33✓ 0✗**、smoke **70✓ 0✗**；`[RESTORE_VERIFY] OK（68 项，新增搬走 6 个）`，`[REGRESSION] GREEN`。
- **已知限制**：固定 180px 顶栏中的超长开战状态会先缩字、再按原设计省略，完整文本在 tooltip；右侧关卡铭牌完整。旧 `title.log` 留有一条 Godot `_shape_run: fd is null` 警告，标题实际渲染正常，不写成“完全无警告”。未主动制作发布包。
- **提交边界**：只提交本地化数据、运行时与对应测试/文档；R663/R667 陷阱、三张卡数值效果、并行 engine/shop/map/battle hunks 及其素材继续留在工作区，不混入本提交。共享文件按 hunk staged，CRLF 文件保持 CRLF。9005/9037/9055 的提交内译文对齐 HEAD 旧机制，工作区新机制译文保留为未提交修改；traps 真源缺席时校验只检查译文包结构，真源存在即恢复完整 ID/效果锁。
- **对应提交**：R668 西班牙语运行时与全内容本地化（本提交）。

## 2026-11-11 R572 两张「组合」钩子卡：宝石兽 9246 / 拼装工厂 9247


**口径（用户）**：「新增森林精魄稀有盟友：宝石兽。1费1/1/1/1。死亡时，组合一张卡。（没有声明全卡池则默认
本角色卡池，组合后加入手卡）新增机械之心稀有工事：拼装工厂：3费0/12/0。回合开始时，组合一张卡。」

- **数据**：9246 宝石兽（森林精魄 · 稀有盟友 · 1 费 1/1/1/1）、9247 拼装工厂（机械之心 · 稀有工事 ·
  3 费 0/12/0，距离 0）。卡面文本 = 「死亡时，组合一张卡。」／「回合开始时，组合一张卡。」
- **新字段**（`CardData`）：`combo_trigger`（"" / "death" / "turn_start"）与 `combo_scope`
  （"" = **本角色**、`"all"` = 全卡池）。两者都随 `to_dict / from_dict` 深拷贝走 —— 漏了它，
  复制 / 离场还原出来的宝石兽就不再给组合（测试锁了这条通道）。
- **入口收敛**：`_open_combo(label, class_scope)` 是唯一「打开组合页」的口。传授卡 `_teach_spell`
  也改走它（scope = "" 全角色，行为不变）；两张新卡分别从 `_deathrattle`（死亡时）与
  `_combo_tick`（回合开始时）进去，传自己的角色 → 候选池只来自本角色。
  源码锁：`gs.count("_open_combo(") >= 4`、`_combo_cards = _pick_random_cards` 只出现一次。
- **⚠️ 不许做成 assemble 动作**：`ASSEMBLE_EFFECT_TYPES` 是**组合产物**的动作白名单；把「组合一张卡」
  塞进去，玩家就能组合出「再组合一张卡」（无限套娃）。这是卡自带能力，与 R570 老虎的静态句同一口径，
  所以走独立字段。测试锁了白名单里没有 `combo` / `combo_grant`。
- **排队**：pending 期间又来一次机会 → `_combo_queue`（不覆盖前一次），`assemble_combo_cancel()`
  末尾消费队列、立刻开下一次。拼装工厂（每回合开始）+ 宝石兽（同回合死亡）会撞在一起。
- **AI 冻结**：`_ai_step()` 早退到 `assemble_combo_pending` —— 宝石兽可能在**敌方回合**被打死，
  页面全屏盖着；AI 要是继续打，玩家就只能盲着拖卡（pending 期间玩家操作本来也被锁）。
- **测试**：`_test_r572_combo_hooks()` —— 两张卡数据 4 条、序列化通道 1 条、死亡钩子（候选全森林精魄）、
  回合开始钩子（排队 → 结束当前立刻开 → 候选全机械之心）、敌方不触发、源码锁 4 条。
  另：图鉴 310 → **312**、奖励池 197 → **199**（注入后 215 → **217**）、玩家卡 235 → **237**、
  森林精魄 73 → **74** / 机械之心 72 → **73**、奖励池过滤森林精魄 67 → **68**（6 处计数断言同步）。
  机械之心满足「上下半都有」的候选只有 4 张（森林精魄 6 张够抽满），拼装工厂仍能开出组合但选择面窄。
- **R561 的「cards.json 不含『拼装』字样」放宽**：新卡就叫「拼装工厂」，字面锁当场失效。原意是
  「旧拼装机制的**措辞**不许复活」→ 判据改成「卡面 `effect_text` 不含『拼装』」（卡名不算）。
- 回归：assemble 0 / engine **5466** / reward 26 / bgm 39 / smoke **67-0** / mana PASS。
  卡图两张待出（`_art_index.py --check` 通过，自动计入待做）。

## 2026-11-11 R571 组合页去掉「取消组合」：使用了效果就必须组合完（第八轮反馈）

**口径（用户）**：「去掉取消组合按钮。使用了效果，必须组合。」

- **UI**：`assemble_overlay.gd` 删 `signal cancelled` / `_cancel_rect()` / 取消按钮绘制 / 点击分支；
  右键与 ESC 从「请点下方『取消组合』」改成「组合一旦开始就必须完成 —— 把 3 个槽位拖满，再点『确认组合』」。
  底部只剩一颗「确认组合」（位置不变，`size.y - 64` 居中；两个效果框底边离它约 83px）。
- **场景**：`battle_scene.gd` 删 `_assemble_overlay.cancelled.connect(...)` 与
  `_on_assemble_combo_cancelled()`（连那句「已放弃本次组合」的 `status_text` 一起）。
  引擎的 `assemble_combo_cancel()` **保留** —— 它是 commit 成功 / 手牌满落空时的内部清理口，不是玩家出口。
- **不给退路就必须保证每条路都走得到**（本轮真正的改动量在这里）：

  | 死锁风险 | 补法 |
  |---|---|
  | 没有下半效果的卡塞进③ → 三槽看着满了，`build` 永远返回 null | `AssembleRules` 抽出 `valid_upper` / `valid_lower`（`valid_pool` 改为复用同一口），`fill_slot` 填槽前判一次，放不进就提示「「X」没有可用的下半效果 —— 试试拖进②上半」 |
  | UI 拦不住的路（回放 / AI / 旧存档） | 引擎 `assemble_combo_set_slot` 用同一口拒收；撤回（index = -1）永远放行 |
  | 按钮亮着但按下去没反应 | 确认可用判据从「三槽填满」改成「填满 **且** `_preview_card() != null`」，绘制与点击共用这一个口 |

- **测试**：新增 `_test_r571_no_cancel()` —— 半边判据行为 6 条、候选池 24 张逐张「两边都接得住」、
  引擎拒收探针（造一张 `lower_effect = {effects: []}` 的卡塞③被拒、塞②通过、撤回放行）、
  源码锁 5 条（无 `_cancel_rect` / 无 `cancelled` 信号 / 场景无取消回调 / 填槽走 `_slot_accepts` /
  确认判据含 preview）。R562 那段「取消组合后关页要延迟到帧末」的锁随回调一起删除，确认那段改成
  「确认回调到 `_abort_empty_pick` 之间只剩一个关页口」。
- 回归：assemble 0 / engine **5466** / reward 26 / bgm 39 / smoke **67-0** / mana PASS。
  截图 `_preview/r571_combo_nocancel.png`（野兔 / 犀牛 / 火元素预填态，底部只有一颗「确认组合」）。

## 2026-11-10 R570 候选池 16 → 24：七条「母卡已有实现」的动作（第七轮反馈）

**口径（用户）**：「目前 ok，排查一下还有其他可以做的卡吗？」

- **判据补了一条（关键）**：除了「上半钩子 + 下半可执行效果」，还要求**下半能完整兑现原卡的效果**。
  影魔 8007 的两句都是「打出时」结算（手卡技能牌 -1 费；每张 0 费技能卡 +3 生命），
  要做到完整得再补两条动作 → 本轮不进。
- **但「静态句」不占下半**：老虎 9038 前半句「弃牌区每盟友 -1 费」是**卡自身的静态能力**
  （跟卡走，不跟扳机走），与 R568 的 `passive` 同理，不进下半。所以老虎真正缺的只有
  `buff_allies_atk` 一条动作 —— 本轮已补，**老虎入池**。这条记下来：判「整条效果能否表达」时
  先分清「哪些句子是扳机结算、哪些是卡自带」。
- **另一条误判被纠正**：R569 把猎犬 9040 归为「条件或动态数值」而淘汰。错在**把动态数量当淘汰理由** ——
  正解是**为它加一条动作**（`buff_per_ally` 数场上其他盟友），母卡本来就有实现。动态数量不是缺陷，
  是缺一个动作。
- **七条新动作各抽唯一实现口，母卡与组合共用**（源码锁逐条断言 ≥3 处引用）：
  | 动作 | 母卡 | 唯一实现口 |
  |---|---|---|
  | `buff_per_ally` | 猎犬 9040 | `_buff_per_other_ally`（排除自己、只数盟友、按 `p.owner` 遍历） |
  | `buff_allies_atk` | 老虎 9038 | `_buff_other_allies_atk`（加 `atk_buff`，工事不加） |
  | `buff_per_energy` | 地狱猫 8019 / 鲜血堡垒 8020 | `_buff_by_surplus_energy`（`left` 可外部传入） |
  | `heal_per_energy` | 夜蚀 8062 | `_night_erosion_heal`（新增 `per` 参数） |
  | `draw_random_skill` | 赤狐 9034 | `_fetch_skill_card`（新增 `discount` 参数） |
  | `hand_cost_raise` | 契约签订者 8024 | `_raise_hand_cost`（赋同值不累加，`quiet` 给契约复用） |
  | `add_copy` | 野兔 9032 | `_spawn_self_clone` |
  | — | （`energy` 已有） | 契约下半 = 回复 4 费 + 手卡涨价 4，两句都保真 |
- **顺手把 地狱猫/鲜血堡垒 的回合结束结算也抽了口**：`_end_turn_surplus` 里那段内联的
  `atk_gain/hp_gain` 现在调 `_buff_by_surplus_energy`，与组合动作同一段。
  ⚠️ `left` 必须由调用方传入 —— 原生那边算的 `left` 含黑暗领主的 +5，组合那边没有那层上下文。
- **数据**：池 16 → **24**（+9040 猎犬 / 9038 老虎 / 8019 地狱猫 / 8020 鲜血堡垒 / 8062 夜蚀 /
  9034 赤狐 / 8024 契约签订者 / 9032 野兔）。八张的上半一律空钩子。
- **仍未进池（附原因，免得下次重试）**：影魔 8007（两句都要动作，缺「0 费技能卡计数」）；
  重甲战车 8058（「每层改造 -1 伤」要 passive 支持按层数）；无限装甲 8038（要 `add_card` 0 费语义）；
  素体 8025（静态件 + 「被改造时」）；恐惧之影 9228（伤害减半 passive）；罐子 9158（反面效果 + 次元）；
  其余为静态光环（魔法塔/荧光草/侦察塔/风元素…）、需要玩家选择（巨鼠/乌鸦/涂装机器人/量产型代达罗斯）、
  或特殊机制（接通/超负荷/枭熊/土元素）。
- 测试新增 `_test_r570_actions()`（10 组）：结算 7 条 + 空动作判废 4 条 + 8 张点名 + 7 条源码锁；
  `_fx_in_text` 补 7 条保真判据；池规模断言 16 → 24。
- **UI 修正（出图才发现的）**：组合页上下效果框高 96，而羊皮纸九宫格上下花纹各占 16px → **纸面只有 64px**；
  正文区此前按 `er.size` 算（y+46、高 `-50`），底边落在 y+92、比纸面下沿（y+80）低 12px。
  犀牛那种两行看不出问题，夜蚀的三行长句就把第三行压到框线上（实测纸面 465~529、墨迹顶到 529）。
  现在框高 96 → **112**、两框间距 12 → 8（总高不变），正文 y+44 / 高 `-60` → 底边正好落在纸面下沿。
  ⚠️ 以后调这个框，正文的可用高度要**从纸面算**（`框高 - 32`），不能拿 `er.size.y` 当可用高度。
- 回归：assemble 0 / engine **5466** / reward 26 / bgm 39 / smoke 67-0 / mana PASS。
  截图 `_preview/r570_combo.png`（猎犬+地狱猫）、`r570_tiger2.png`（老虎+夜蚀，三行不压线）。

## 2026-11-10 R569 火元素回池 + 「无法移动」清零 + 扩池到 16 张 + 超框缩字号（第六轮反馈）

**口径（用户实测）**：「火元素也没道理退出，如果后半是整体，那就全放到下句。上半：入场时，下半：清除你的
抽牌堆、手卡、弃牌区中的所有诅咒；每清除 1 张，对随机一个敌人造成 2 点伤害。无法移动全部删除，空白文本
也无所谓，没有效果就应该是空白，反而是之前有过一些没效果也不是空白的卡。另外，参考火元素的方式，可以再
增加一些卡」+「之后，继续找所有能做的填入，上半需要至少有一个钩子，下半需要至少有一个可执行效果」+
「犀牛文本超过框了。文字应该增加自适应大小，超框需要缩小」。

- **R567 的误判**：我按「下半依赖『每清除 1 张』的前提」把火元素移出池子 —— 判据错在**问错了问题**。
  真正要问的不是「下半这句话是否依赖别处」，而是「下半有没有兑现原卡效果」。火元素整条效果本来就是
  一个整体（清诅咒 → 按清掉的张数打伤害），整体放进下半就完全保真。用户口径「如果后半是整体，那就全
  放到下句」= 形态规则：**上半只留钩子，整条效果放下半**。
- **池子形状规则（本轮定案，测试里逐张锁）**：
  ① 上半必须有合法扳机（`AssembleRules.TRIGGERS`），且 `effects` 为空 —— 只有钩子（可选 `passive` 永续段）；
  ② 下半不许有 `trigger` / `extra_affixes`，`effects` 至少一条且每条都 `valid_effect`；
  ③ 每条下半动作的文字特征必须能在原卡 `effect_text` 里找到（保真锁，与 R565 同一条纪律）。
- **新动作 4 个，每个都抽了唯一实现口、与母卡共用**（不许两处各写一遍，用户对「效果和原本对不上」极敏感）：
  - `purge_curse`（火元素 9236）→ `_purge_self_curses(dmg, tag)`：清自己抽牌堆 / 手卡 / 弃牌区的
    所有诅咒，每清 1 张对随机敌人造成 N 伤。火元素入场钩子与组合动作共用。
  - `add_random_effect`（猫头鹰 9073）→ 默认从本职业奖励池凭空给；`from = "deck"` 时**从牌库取**
    （牌库当场 -1，与猫头鹰「从卡组加入手卡」一致）。
  - `hand_discount`（雪豹 8081）→ `_discount_random_hand(amount, tag)`：随机一张手牌本回合费用 -N，
    走 `state.hand_cost_turn`（与雪豹同一张表）。
  - `hand_upgrade`（改装者 8076）→ `_upgrade_hand_allies(hp_gain, tag)`：手卡里的盟友各获得一次改造
    （生命 +N、`upgrade_stacks` +1）。改造走唯一口 → 素体 / 战斗骨骼照常响应。
- **为什么只多这 3 张卡而不是把 310 张全塞进去**：候选池只收 `kind ∈ {盟友, 工事}` 且 `group == player`
  （`_combo_candidate_cards`）。我把全池按「扳机 + 效果句 → 白名单动作」跑了一遍派生扫描，整条效果能被
  现有动作 100% 表达、且扳机写在文本里的，一共只有这些。剩下的都卡在「需要玩家选择」（巨鼠 / 乌鸦 /
  惊喜运单 / 新生 / 涂装机器人）、「条件数值」（猎犬 / 智慧喷涌 / 噩兆）或「特殊机制」（集束炮台 /
  失控要塞 / 普罗诺亚之影）—— 硬做会变成手编效果，就是 R565 用户否掉的那条路。
- **数据**：`cards.json` 池子 12 → **16 张**（火元素回池 + 猫头鹰 9073 / 雪豹 8081 / 改装者 8076 三张新卡）。
  火元素 `upper = {trigger: enter, effects: []}`、`lower = {effects: [purge_curse, 2]}`。
- **「无法移动」全部删除**（用户口径「空白文本也无所谓，没有效果就应该是空白」）：
  木栅栏 8001 / 箭塔 9019 → `effect_text` 置**空串**（不是剩一个句号）；
  侦察塔 8032 / 罐子 9158 → 去掉句首那句，保留各自真正有效果的部分。
  测试里加了两条锁：全卡池不许再出现「无法移动」字样；8001 / 9019 必须是真空串。
- **超框缩字号**（用户口径「文字应该增加自适应大小，超框需要缩小」）：
  `CardFace.fit_text_lines(font, text, max_w, max_h, fs_max, fs_min, max_lines)` —— 从上限字号逐级
  往下试，取第一个「折行数 ≤ max_lines 且整块行高 ≤ max_h」的字号；缩到底仍放不下才返回该字号的结果，
  **由调用方决定截断**（不悄悄丢字）。两处接入：
  - 卡面效果文字（`_draw_effect_lines`）：原来字号固定、只按「放得下几行」截断 → 现在先缩字号；
  - 组合页上 / 下效果框（`assemble_overlay._draw_wrapped`）：原来固定 `FS_CAPTION` + 行距 `fs+3`
    硬塞 4 行，犀牛那三行最后一行的基线直接顶出框底。现在走同一个口，字号下限 8。
  另外两处配套修正：正文区起点 `y+50 → y+46`、高度 `-60 → -50`（火元素 45 字那股在 9px 下要 3 行，
  差 3px 就被截成「对随…」）；能画几行改成按 `ascent + (n-1)·line_h + descent` 精确算 —— 只按
  `rect.size.y / line_h` 取整会在字体 ascent 偏大时把最后一行压到框线上（出图实测）。
- **测试**：test_assemble 新增三节。
  `_test_r569_purge()`：火元素回池且形态正确、下半逐字等于原卡、产物只印一个「入场时：」、结算
  5 张诅咒 → 5 次 2 伤（40 → 30）、源码锁（`_purge_self_curses` 只有一个实现口）。
  `_test_r569_actions()`：三个新动作各自的结算（牌库 -1 手牌 +1 / 手牌 -1 费 / 手牌 +4 血 +1 层）、
  `value = 0` 全部判废、两个实现口的源码锁。
  `_test_r569_pool_forms()`：全池逐张锁形状规则 + 保真 + 「无法移动」清零 + 空文本 + 字号自适应源码锁。
  同时把 R567 的两条旧断言按新口径改掉：候选数 12 → ≥16；「下半不许有任何冒号」收紧成「不许出现
  **扳机式**冒号」（原写法把「获得改造：生命 +4」这种效果内部结构也一起判死了）。
- **回归**：assemble 0 / engine 5466 / reward 26 / bgm 39 / smoke 67-0 / mana PASS。
- **截图验收**：`_preview/r569_combo3.png`（组合页：承载体分裂之影 / 上半犀牛 / 下半火元素）、
  `_preview/r569_boxes_zoom3.png`（两个效果框放大：上半两行、下半三行整条显示，都不压框线）。

## 2026-11-10 R568 上半「永续段」passive（第五轮反馈，试玩顺利后第一条）

**口径（用户实测）**：「本次测试很顺利。但是永续效果似乎被吞了。犀牛既然有受到伤害 -1 的持续效果，
应该加入上半：受到伤害减少 1 点，但至少仍要受到 1 点。每回合结束时」。

- **定性**：犀牛的减伤不是数据缺失 —— 它挂在 `traits: ["犀牛"]` 上，引擎 `_unit_damage_taken` 里判这个
  trait 减 1。丢的是**组合页的上半段**：上半只印了一个空钩子「回合结束时：」，那半句在 `effect_text`
  里有、却没进上半。而且上半那张犀牛**不当承载体**时 trait 不会跟到产物上，所以只补文本会变成
  「卡面写着减伤、一点没减」—— 显示与结算必须一起做。
- **结构（本次定案）**：`upper_effect` 新增可选 `passive`（永续段，**没有扳机、永远生效**，
  因此不能塞进跟着扳机走的 `effects`）：
  `{"text": 逐字取自原卡, "reduce": 可结算数值, "source_trait": 该卡自带的 trait}`。
  下半**不允许**带 passive（同 R567 口径：下半只有跟着扳机走的效果）。
  `AssembleRules` 新增 `valid_passive()` / `passive_text()`；`fragment_text()` 把永续句印在扳机**前面**
  （原卡语序）；`build()` 把 `passive` 写进 `assemble`，**承载体本身已带同一 trait 时把 `reduce` 清零**
  只留文本（否则同一机制算两次、减 2 而不是 1）；`assembled_text()` 前置永续句。
  `CardData.from_dict` 重建 `assemble` 时带上 `passive`（漏了它，组合卡一被复制就丢减伤描述）。
- **引擎**：`_unit_damage_taken` 在犀牛 trait 那条之后新增一段，读 `assemble.passive.reduce` 减伤，
  下限同犀牛「至少仍要受到 1 点」；`dmg <= 0` 时整段跳过（0 伤害不能被「减」成负数）。
- **数据**：`cards.json` 给犀牛 9016 补
  `passive = {text: "受到伤害减少 1 点，但至少仍要受到 1 点。", reduce: 1, source_trait: "犀牛"}`。
  产物文本因此是「受到伤害减少 1 点，但至少仍要受到 1 点。回合结束时：回复2点生命」，与原卡一字不差。
- **12 张逐张复查**：只有犀牛存在真正的「永续半句」。另外两处是别的性质、本轮未动（见待办）：
  鹅 9187「…自己前进 1 格（被挡住则不动）」是同一扳机下的第二种效果；厄运的使者 9232
  「攻击**被标记的**敌人时」是限定条件，都被下半吞掉了。
- **测试**：test_assemble 新增 `_test_r568_passive()` —— ①保真锁（永续段文本必须逐字出现在原卡
  `effect_text` 里、`source_trait` 必须是本卡自带 trait）；②犀牛上半框逐字；③产物文本逐字；
  ④结算（5→4 / 1→1 / 0→0）；⑤承载体已是犀牛时 `reduce` 清零且只减 1（不是 3）；⑥复制通道；
  ⑦`valid_pool` 三条判废（空文本 / 负减伤 / 非字典）；⑧源码锁。
- **回归**：assemble 0 / engine 5466 / reward 26 / bgm 39 / smoke 67-0 / mana PASS。
- **截图验收**：`_preview/r568_rhino_upper.png`（组合页：上半「受到伤害减少 1 点，但至少仍要受到 1 点。
  回合结束时：」+ 下半「抽1张牌」）、`_preview/r568_cards.png`（卡面对照：原卡 / 承载体=分裂之影 /
  承载体=犀牛，三张文本一致，后两者的 `passive` 一个带 `reduce` 一个不带）。

## 2026-11-10 R567 下半「结构上不许有扳机」（第三轮反馈，本次定案）

**口径（用户第三轮实测）**：「你应该修复所有此类问题：惊奇盒子下半应该是眩晕最近的敌人，但是现在是完整效果，
火元素更是直接变成下半入场时对随机敌人造成 2 点伤害了（甚至跟原本效果不符）。机器鸟活体栅栏作为下半也不对，
给了完整效果。你应该全面排查，下半不应该是完整效果，需要裁掉上半部分（至少大部分卡扳机是在上半的，
不应该也分发到下半）」。补充：「黑暗祭坛实际使用下半攻击时回复 1 点费用的，确实是回复 1 费用而不是攻击时，
可能是文本问题。你排查时需要分清」—— 即「扳机」与「效果」必须分开看。

- **R566 为什么不够**：R566 只做到「上下半同时机 → 不重复印扳机」，跨时机仍会补 `回合结束时：` 这种前缀。
  玩家随便挑两张不同时机的卡，下半立刻又变整句；更糟的是产物卡面写 A 时机、引擎按 `lower_trigger` 的
  B 时机结算 —— **显示与结算打架**。所以这一轮不修补文本，直接把结构改掉。
- **结构（本次定案）**：`lower_effect` **不允许出现 `trigger`**（`AssembleRules.valid_pool` 见到就判废）。
  下半只承载 `effects` + 可选 `note`（**描述性前缀，不是扳机**，不带冒号）。产物 `assemble` 回到
  **单一扳机** `{trigger, effects, lower_effects, lower_note, extra_affixes}`：扳机永远来自上半那张卡，
  下半效果挂在同一个扳机上一起结算。R565 的 `lower_trigger` 机制整体删除（引擎/序列化/测试全清）。
  `AssembleRules.lower_text` 删除，组合页下半改走 `body_text(part)` = `note + effects_text`（永不带扳机）。
- **cards.json**：13 张候选全部去掉 `lower_effect.trigger`；黑暗领主 8021 下半补
  `"note": "在本回合结束时"`（→ 产物文本「使用时：在本回合结束时回复5点费用」，与原卡措辞一致）。
  **火元素 9236 移出候选池（13 → 12）**：它下半「对随机一个敌人造成 2 点伤害」是「每清除 1 张」的**结果**，
  单独拿出来数量就不再是 2 —— 这正是用户说的「甚至跟原本效果不符」。
- **逐张核对（12 张，保留下来的理由都是「下半能独立成立」）**：
  9016 犀牛（每回合结束回复2生命）/ 8018 活体栅栏（抽1张牌）/ 8021 黑暗领主（note + 5 费）/
  8022 地狱咏唱者、8023 黑暗祭坛（回复1点费用）/ 8029 战斗骨骼（+2力量/+2生命）/
  8057 榴弹击手（攻击距离+1）/ 8059 机器鸟（抽1张牌）/ 8067 分裂之影（抽1张牌）/
  9179 惊奇盒子（眩晕最近敌人）/ 9187 鹅（击退1格）/ 9232 厄运的使者（回复3点生命）。
  ⚠️ 组合产物是**借用原卡的两个半句**造新卡，原卡里那些「另一条常驻效果」不会跟过来（犀牛的减伤、
  鹅的「自己前进1格」），这是玩法本身，不算偏差。
- **测试**：test_assemble 的 `_test_r566_split_text` 整体重写为 R567 口径 —— ①全候选逐张断言
  「下半不许有 trigger」「下半文案不许出现冒号 / 不许以扳机名开头」；②用户点名的四张逐字
  （分裂之影/机器鸟/活体栅栏 = 抽1张牌，惊奇盒子 = 眩晕最近敌人）；③火元素已移出池；④黑暗领主
  note 文本；⑤跨时机组合产物 `trigger == "use"` + 卡面「使用时：抽1张牌」；⑥`valid_pool` 结构锁
  （下半带 trigger 判废）；⑦下半效果 + note 随 `to_dict/from_dict` 走；⑧源码锁（`lower_text` 已删、
  引擎无 `lower_trigger`、组合页走 `body_text`）。候选池断言 13 → 12。
- **回归**：assemble 0 / engine 5466 / reward 26 / bgm 39 / smoke 67-0 / mana PASS。
- **截图验收**：`_preview/r567_cross.png`（黑暗领主 use + 机器鸟下半 → 下半只写「抽1张牌」）、
  `_preview/r567_box.png`（分裂之影上半 + 惊奇盒子下半 → 下半「眩晕最近敌人」）。

## 2026-11-10 R566 组合上下半「文案口径」修正 + 惊奇盒子文本（试玩反馈两条）

**口径（用户第二轮实测）**：「切分依然不对：混乱之影下半应该是抽一张牌，现在虽然上半切对了，但是下半是
完整的效果，黑暗祭坛也是类似的问题，我想这样的问题应该还不少。惊奇盒子文本里的无法移动这句话删掉，
他自己是工事。」（他说的「混乱之影」= **分裂之影 8067**，全池没有叫混乱之影的卡。）

- **定性**：数据层一直是对的 —— 13 张卡的 `lower_effect` 只存了效果（8067 下半就是 `{draw 1}`）。
  错在**组合页取文本**：下半框调 `AssembleRules.fragment_text`，它会把下半的时机一并印出来 →
  13 张**全部**显示成「回合开始时：抽一张卡」这种整句，看着像上下半各抄了一遍整卡。
- **修法（assemble_rules.gd）**：拆出 `body_text(part)`（只出效果、不带时机）与
  `lower_text(lower, upper_trigger)`（下半框专用）——
  下半**只写效果**；**只有当下半时机与上半不同**（黑暗领主 = 上半 `use` / 下半 `turn_end`）才补时机前缀，
  否则玩家读不出那半句挂在另一个时机上；上半槽还空着时（`upper_trigger == ""`）也补，因为框里没有上下文。
  `assembled_text` 同时修「上半空钩子」分支：产物是**一张独立卡**，卡面没别处能读时机，必须写出
  （8067 的产物 = 「回合开始时：抽1张牌」，不是光秃秃的「抽1张牌」）。
- **修法（assemble_overlay.gd）**：下半取文本改 `lower_text(lo.lower_effect, 上半时机)`；
  `fragment_text` 只剩上半一处引用（上半保留钩子「攻击后：」，符合用户「上半只有钩子也无所谓」）。
- **惊奇盒子 9179**：`effect_text` 去掉「无法移动。」→「被攻击时，使攻击者下回合眩晕（不能行动）。」。
  ⚠️ 全池有 5 张工事带这句（8001 木栅栏 / 9019 箭塔 / 8032 侦察塔 / 9158 罐子 / 9179），
  但木栅栏和箭塔**整条文本就只有「无法移动。」**，删了就空 → 本轮只改用户点名的惊奇盒子。
- **出图能力**：`--combodemo --combodemofill --combocards 8067,8067,8067` 可指定候选（只走 --combodemo
  出图捷径，不进正式逻辑），用来稳定复现「同一时机 / 跨时机」两种下半文案。
- **测试**：test_assemble 新增 `_test_r566_split_text()` —— ①全 13 张逐张断言「下半效果本体不含『：』」+
  「同时机 == 本体 / 跨时机 == 时机+本体」；②分裂之影下半逐字 ==「抽1张牌」、黑暗祭坛 ==「回复1点费用」；
  ③上半未填时补时机 ==「回合开始时：抽1张牌」；④产物卡面完整 ==「回合开始时：抽1张牌」；
  ⑤惊奇盒子文本逐字；⑥源码锁：组合页走 `lower_text`、`fragment_text` 只剩 1 处（上半）。
- **回归**：assemble 0 / engine 5466 / reward 26 / bgm 39 / smoke 67-0 / mana PASS（跑前备份存档、跑后 cmp 还原）。
- **截图验收**：`_preview/r566_shadow.png`（分裂之影：上半「回合开始时：」/ 下半「抽1张牌」）、
  `_preview/r566_same_trigger.png`（黑暗祭坛：上半「攻击后：」/ 下半「回复1点费用」——同时机不重复印时机）、
  `_preview/r566_filled.png`（跨时机：上半「使用时：」/ 下半「入场时：抽1张牌」）。

## 2026-11-10 R565 组合拆分「保真」+ 下半独立时机 + 专属附印（试玩反馈两条）

**口径（用户实测反馈）**：「这里所有的效果都和原本对不上」——黑暗领主本体是「使用后，你在本回合结束时
获得 5 点费用」，我却写成「回合结束获得 1 费 + 造成 3 点伤害」；榴弹击手本体只有「每次获得改造时，
攻击距离+1」，我却给它加了「造成 2 点伤害」。「如果效果只有两个半句，上半只有钩子也无所谓，
就当开了个空效果 + 下半效果」。第二条：「组合后的卡没有正确的附魔标记，只有一个组合的 buff ——
它需要有组合的专属附魔标记（费用下面那个），而不需要「组合」这个 buff」。

- **根因**：R559e 那轮为了让候选池凑到 25 张，上半/下半是**凭印象手编**的，没有从 `effect_text` 派生；
  产物则用 `add_affix("组合")` 标记，字段必然渲染成卡面 buff 条。
- **数据（cards.json）**：候选池 **25 → 13**，全部从原卡文本派生（脚本扫全池 82 张玩家盟友/工事卡，
  按「时机关键词 + 动作模式」切句，人工逐条审核）。**上半 = 原卡的触发时机**（可以是空钩子），
  **下半 = 原卡的效果半句**。13 张：9016 犀牛 / 8018 活体栅栏 / 8021 黑暗领主 / 8022 地狱咏唱者 /
  8023 黑暗祭坛 / 8029 战斗骨骼 / 8057 榴弹击手 / 8059 机器鸟 / 8067 分裂之影 / 9179 惊奇盒子 /
  9187 鹅 / 9232 厄运的使者 / 9236 火元素。其余 18 张（常驻被动 / 动态数值 / 给别人加成）全部清掉
  upper/lower，**不编造**，卡本身照常可用。图鉴 / 玩家 / 奖励池数量不变（没增删卡）。
- **引擎**：`assemble` 结构 `{trigger, effects}` → `{trigger, effects, lower_trigger, lower_effects}`
  —— **下半可以自带时机**（黑暗领主 = 上半 `use` 空 + 下半 `turn_end` 5 费），
  下半不写 `lower_trigger` 就跟随上半（旧数据照旧能跑）；`_assemble_execute` 两个时机各自匹配各自结算。
  `AssembleRules.valid_pool` 放开下半的 trigger 限制、新增 `assembled_text()`（上半空钩子不写占位）。
  **新动作 `range`**（攻击距离 +N，走 `p.card.attack_range` + `p.upgrade_range`，与 trait「改造攻程」同记法），
  榴弹击手那句才落得下去。`CardData.from_dict` 重建 assemble 时必须带 lower_trigger/lower_effects，
  否则组合卡一被复制下半就没了。
- **专属印记**：产物改 `combine_mark = true`（新字段，随 to_dict/from_dict 走），不再 `add_affix("组合")`；
  **`「组合」已从 `AFFIX_DEFS` 字段表下线**（11 → 10 个字段）。`CardFace._draw_combine_mark` 画在
  `enchant_badge_center()` 那条竖列（费用正下方）：深色圆盘 + 金环 + `CardInfoBoxes.draw_glyph("combine")`
  自绘符号；同时带商店附魔时由 `combine_badge_center(rect, has_enchant)` 自动让开一格。
  不写 `ENCHANT_DEFS` → 不进随机附魔池、不算「已附魔」、不挂 affixes。
  组合页结果卡下方说明条文案：「组合 · 生成它」→「组合产物 · 卡面金印为记」。
- **测试**：test_assemble 新增 `_test_r565_fidelity()` —— ①**保真锁**：每张候选卡下半的每个动作，
  其特征串必须出现在原卡 `effect_text` 里（`_fx_in_text`，heal→「N 点生命」/ energy→「N 点费用」/
  range→「攻击距离+N」…）；②用户点名的两张逐字段断言；③下半时机进 assemble、空钩子不写占位；
  ④引擎分时机结算（use 不加费、turn_end +5）；⑤range 动作；⑥印记随复制走 + 卡面 draw/draw_pick 都画。
  候选池数量断言 25 → 13；字段表 11 → 10（test_engine）。
- **回归**：assemble 0 / engine 5466 / reward 26 / bgm 39 / smoke 67-0 / mana PASS（跑前备份存档、跑后逐个 cmp 还原）。
- **截图验收**：`_preview/r565_cards.png`（探针：产物卡面 4 张对照，含附魔+组合双印记让位）、
  `_preview/r565_filled.png`（组合页填满态）；交付页 `_preview/R565_组合拆分保真与专属印记.html`。

## 2026-11-10 R564 组合页可撤回 / 左栏去重 / 卡牌详情（试玩反馈三条）

**口径（用户实测反馈）**：「放进去的卡要能撤掉」「卡进了槽，左边就不该还留着那张」「这页看不了卡牌详情，
卡组/弃牌的选牌页也要能看」。编号让位说明：R563 / R563b 已被并行线占用（土元素嘲讽 / 送葬升史诗）。

- **撤回**：槽内卡右上角加 ✕ 角标（点一下撤回）；也可以把卡**拖回左栏**任意位置撤回；
  槽位之间拖动 = 移动 / 互换。引擎 `assemble_combo_set_slot(slot, -1)` = 清空该槽
  （原来 `index < 0` 一律被拒 → 卡放进去再也拿不出来，只能整局取消）。
- **左栏去重**：已进槽的卡不再在待选区画卡，原位留一个淡金空框（写「已放入」），位置固定不跳动，
  拖回原位即收回。同一张卡只能占一个槽（`_slot_of_index`；填进新槽会自动清掉旧槽）。
- **卡牌详情**：新增 `scripts/card_detail_overlay.gd`（`class_name CardDetailOverlay`）——
  全屏浮层：左大卡（`CardFace.draw` 完整卡面）+ 右文字（种类·职业·稀有度·费用 / 数值 /
  本局永久成长 / 效果文全文 / 调用方 note）。点任意处、右键、ESC 关闭（帧末 hide，R562 的坑）。
  - 组合页：点待选卡 / 槽内卡 / 结果预览卡都能看，预览卡带「确认后才会生成」说明。
  - 选卡页 `PickOverlay`（含**弃牌区浏览**）：描述条右侧加「详情」按钮。
    ⚠️ 这些页面的卡面走 `draw_pick` 只留卡名（R191 口径），原来完全看不到规则全文。
- **顺手修**：提示条位置 —— R562 放在「取消组合」按钮上方，实测压在战斗「我方生命」条上；
  移到顶栏右侧空白区（顶栏下方是三栏标题行，压在 y≈TITLE_H+26 同样会盖住「拖入槽位」）。
- **测试**：test_assemble 加引擎清槽 5 条（填满 → 清上半 → 预览 null → 越界不写入 → 拖回恢复）
  + 源码锁 9 条（`_slot_of_index` / `_draw_left_gap` / `_slot_close_rect` / 拖回左栏 /
  `set_slot(-1)` / 两页都接了详情 / 详情层帧末关闭 + `z_index = 200`）。
- **回归**：assemble 0 / engine 5466 / reward 26 / bgm 39 / smoke 67-0 / mana PASS。
- **探针实测**（必须非 headless，`tools/_r564_probe.gd`）：✕ 撤回后 UI 与引擎槽位同步清空
  （0,1,2 → 0,-1,2）；从左栏空位再拖回引擎同步（→ -1,-1,2）；组合页详情与选卡页详情均能开合。

## 2026-11-10 R563b 送葬升史诗 + 土元素 13 血 + 传承记忆 5 费（带场上减费）

**口径（用户决定）**：「送葬改为史诗卡。土元素下调到 13 血，传承记忆改为 5 费，场上每个盟友使这张卡费用 -1」。

- **送葬 9175**：`rarity 1 → 2`（稀有 → 史诗）。2 费 / 效果 / 文案 / 抽牌机制不变，
  只改稀有度（奖励池总数仍 197，史诗档 +1、稀有档 −1）。
- **土元素 9235**：`health 15 → 13`。嘲讽、「留手」、3X 入场伤害、−2/盟友减费全部沿用。
- **传承记忆 9078**：`cost 4 → 5`，新增第二条机制「场上每有 1 个己方盟友，手卡中的这张卡费用 -1」。
  - 引擎：`_earth_primal_discount()` 广义化为 **`_field_allies_discount()`**（唯一口）：
    土元素 ×2 / 传承记忆 ×1，共用 `state.hand.has(card)` 判据与实时的 `_ally_count_on_field()`。
  - 新常量 `LEGACY_FIELD_COST_CUT := 1`。
  - 扣费走 `_pay() → cost_of()`，**卡面显示 = 判定 = 实扣**同源；离手即恢复 5 费。
  - ⚠️ 与「盟友被击破回手卡时那张 −1」的 `LEGACY_COST_CUT`（走 `hand_cost_delta`）是两回事，别合并。
- **测试**：R327 送葬 rarity 改 2；R523 土元素 health 改 13；两处传承记忆改 5 费；
  新增 7 条减费断言（无盟友 5 / 2 盟友 3 / 工事不算盟友 / 副本不减 / 掉一个盟友立刻回 4 /
  打出实扣 3 / 进效果区）。engine **5466✓**，五套全绿。

## 2026-11-10 R563 土元素加嘲讽 + 传承记忆下调 4 费

**口径（用户决定）**：「土元素新增嘲讽，传承记忆调整到 4 费」。

- **土元素 9235**（森林精魄 · 8 费史诗盟友 5/15 程1 速1）：`traits` 加「嘲讽」，与「留手」并存；
  卡面文本前置「嘲讽：敌方单位必须优先攻击它。」（`affix_line()` 只读 `affixes`，traits 不会
  自动上关键词行 → 文本必须手写）。判据沿用 R487 唯一口 `GameEngine.card_has_taunt()`
  （traits / affixes 都认），**没有新增任何嘲讽分支**。
- **传承记忆 9078**：`cost 5 → 4`（R539 曾由 2 费普通上调为 5 费史诗），rarity / 效果 / 目标
  方式全部不动。⚠️ **同日 R563b 已改回 5 费并加「场上每 1 个盟友 -1」**（见上一节），本条只作历史。
- **测试**：R523 段扩为「traits 含嘲讽 + `card_has_taunt` + 上场后 `unit_has_taunt` 成立」；
  R539 段与第 37 轮段的两条 5 费断言同步改 4 费。engine 5458 → **5459✓**，五套全绿。
- **顺带修**：并行线（`--comboplay` 试玩）注释里写的「能量给 6」撞了 R345「法力一律叫费用」
  的源码守卫 → 改成「费用给 6」（该文件其余改动属并行线，未随本轮入库）。
- **口径备忘（回答用户提问时核实）**：森林精魄那张「破坏就抽 1」是 **送葬 9175**
  （2 费稀有效果卡 · 词条「送葬」）。引擎 `_funeral_tick()` 挂在 `_destroy()` 出口上 →
  场**任意**单位被破坏都抽，**不分敌我**、多张不叠加（`_zone_has`）。

## 2026-11-10 R562 标记（9224）删除按回合成长：只保留最初 +1

**口径（用户决定）**：「标记删除根据回合增伤的效果（所有标记），只保留最初的 +1」。

- **引擎**：删 `MARK_GROWTH` 常量与 `_mark_tick()`（原「每个我方回合开始 +1」）；
  新增 `_mark_clamp(side)` 只为**旧存档兼容** —— 成长时代存下的 >1 数值（如 +5）在我方
  回合开始被钳回 `MARK_BASE_BONUS`（+1），敌方回合不碰。`mark_bonus` 字段保留（恒 = 1），
  仍走唯一写入口 `_place_mark()` / 加伤挂在 `_unit_damage_taken()` + `preview_hit_damage()`。
- **覆盖范围**：整个标记体系一视同仁 —— 手牌「标记」、死亡预告 9225、恐惧投射 9229、
  致命 9226 的自动落标，全部固定 +1，**不再有任何回合成长路径**。
- **文案**：cards.json 9224 effect_text 去「每个我方回合开始时该数值 +1」，改为
  「+1（固定，不随回合成长）」；battle_scene 角标照旧读 `mark_bonus`（显示「标记 +1」）。
- **未动**：空袭 9209 的「每回合此伤害 +1」是独立机制（`air_raid_cells`，不是标记场地），
  按用户口径只处理标记 → 保持原样。
- **测试**：R503 原成长断言（+2）全部改为「不成长」；新增旧存档钳制三条。
  engine 5453 → 5458✓；assemble / mana / reward / bgm / smoke 全绿。

## 2026-11-10 R561 拼装并入组合（删除独立入口）

**口径（用户决定）**：「拼装」是炉石术语，本游戏只叫**组合**。组合不需要专门的承载体卡 ——
三张候选里第①张就是承载体，身材（费用 / 攻血 / 射程）、卡名、卡图、稀有度全部沿用，
差异只体现在产物带「组合」附魔印记；底层怎么实现不对外暴露。

- **删卡 −3**：8083 拼装原型（机械之心）/ 8087 树灵雏形（森林精魄）/ 8088 影偶（暗影刺客）。
  图鉴 313→310、玩家 238→235、奖励池 200→197（注入后 218→215）、
  森林精魄 74→73、暗影刺客 65→64、机械之心 73→72。
- **删机制**：`assemble_pools.json`（上半 10 + 下半 13 = 23 条半句）整体删除；引擎
  `assemble_begin / assemble_choose / assemble_choices / assemble_cancel / register_assemble_pool /
  load_assemble_pools / assemble_pools / assemble_pending / assemble_stage /
  _assemble_base|cell|upper|lower|u|l` 全部删除；`play_from_hand` 的 `traits.has("拼装")` 拦截删除；
  `CardData.assemble_pool` 字段删除；`battle_scene` 的三步选卡配置与确认/取消分支删除。
- **保留**：组合三栏拖拽（`assemble_overlay.gd`）+ `AssembleRules`（valid_pool / build / fragment_text）
  + 13 时机结算层（`_assemble_execute` / `_assemble_tick`）。`assemble` 字段 = 组合产出的效果记号。
- **唯一入口**：传授类技能 8084 传授（森林精魄）/ 8085 影缚（暗影刺客）/ 8086 重构（机械之心），
  由 `TEACH_IDS` 集合触发；产物带「组合」印记。
- **文案**：组合页标题「组合」、取消按钮「取消组合」（⚠️ R571 已删，见顶部条目）；战斗日志与守卫提示改为「请先完成组合」。
- **测试**：`test_assemble.gd` 重写 —— 删三步选卡用例，保留 `build` + 13 时机 + 12 动作；
  新增 `_test_retired_assemble()` 锁死「不许复活」（卡 id 不存在 / cards.json 无「拼装」字样 /
  无 `assemble_pool` / 池文件不存在 / 引擎无入口 API）；组合断言新增「卡名·卡图（同 id）·稀有度沿用属性卡」
  与「组合 pending 期间结束回合被挡」。
- **回归**：assemble 0 / engine 5453 / reward 26 / bgm 39 / smoke 67-0 / mana PASS。

## 2026-11-09 R543 难度11「上锁」：信物系统 + 第三层解锁机制

**口径（多轮澄清后锁定）**：任何难度都开放第三层；**只有难度 ≥11** 需要
凑齐三样信物才能进第三层，且**信物相关机制全部只在难度 ≥11 生效**。

- **信物 ≠ 道具**：不入 relics.json、不进道具栏；独立存 `RunState.key_relics`
  （进存档 snapshot/load_run/start_run/end_run 清理）。id：完美螺钉 6061 /
  生命之种 6062 / 屠戮匕首 6063（KEY_RELIC_IDS，desc 统一「解锁第三层所需的信物」）。
- **难度系统**：DIFFICULTY_COUNT 11→12，第 12 档名「上锁」；
  `DIFF_LOCK_FROM=11`；选职业页难度 ≥11 时难度框整体变橙（数字底框 b46512 + 边框）。
- **三处获取（全部 third_layer_locked() 门槛）**：
  ① 二层 Boss 普通卡牌奖励组 → 完美螺钉（battle_scene on_battle_won）；
  ② 大宝箱不持有生命之种 → 「道具 / 生命之种」二选一（新 kind `relic_or_key` +
     reward_panel VIEW_KEY_CHOICE 视图 + claim_key_choice/skip_key_choice）；
  ③ 商店第三排 3 格→4 格售卖屠戮匕首 75 金（_row3_template + _buy_row3 "dagger"）。
- **三层上锁**：`RunState.can_enter_third_layer()`（难度<11 恒 true；≥11 查三信物）；
  battle_scene `_run_next_layer==LAYER_THREE` 但不放行 → 0，直接结算（layer 快照=2）。
- **结算/记录**：结算标题 layer==3 显示「胜利」、否则「胜利？」；
  记录页 win + layer<3 显示「胜利？（第 2 层）」（result_label 加可选 layer 参数，
  默认 -1 不改旧行为，test 断言「通关」不动）。
- **地图信物徽章**：左下竖排（标记按钮列之下 y=240 起）+「信物」标签垫底条；
  显示条件 = 上锁难度 或 已持有信物；`--keys` 出图口子；金边=已获得/暗灰=未获得，
  悬停弹说明。⚠️ 不放右下角：道具栏右侧竖带 y 滚动可到底（--relicmany 已核验不撞）。
- **图标**：assets/ui/key_icon_{screw,seed,dagger}.png（512 透明底，取图唯一口
  `UiAssets.key_relic_icon`）；匕首按暗影刺客 CG（银刃深紫柄）；槽位已登记
  图片命名说明.txt + UI设计规范.md。
- **测试**：engine 5403✓（+13 条 R543 断言：信物存取/门槛/二选一/商店/记录标签）；
  五套全绿；出图核验：难度 11 橙框 / 信物徽章 / relicmany 同屏不撞。


- 用户口径：「文字超过了中间文本框的长度。文字应该能自适应大小，换行，防止超出框体」。
  指的是战场中央那块木牌（`adventure_shared/button_forest`）上的横幅文字：R541 普罗诺亚之影的
  开场白「你打出的每一张牌，我都会记住。」（15 字 × 25 号 ≈ 375px）比木牌还长，单行居中画法
  一画就**两头同时探出**，压住棋盘和右侧面板。
- **根因**：`battle_scene._draw_banner()` 原先写死 `draw_texture_rect(ribbon, 350×80)` +
  `_draw_string_center(_font_bold, 25, text, …)` —— `draw_string` 本身**不折行**，字号也不缩。
- **解法**：新增唯一口 `scripts/banner_fit.gd`（`class_name BannerFit`，纯静态、可回归）：
  ① 字号优先 —— 25 号塞得下就一个字不改（「我方回合 · 第 N 回合」实测 227px，观感零变化）；
  ② 放不下才折行，走 `TextWrap.wrap_plain`（R292 唯一口，行首禁则 / 数字成词都照顾到），`MAX_LINES = 3`；
  ③ 折得难看（末行不足最长行的 35%，例「14 字 + 1 字」）宁可再降一号字号；
  ④ 连 `FS_MIN(12)` 都塞不下 → 按能放的行数硬截、末行补「…」，且**补完回量宽度**
  （首版漏了这一步，被 R542 断言当场抓到「300 的框排出 310 的行」）。
- **文字安全区**（`battle_scene` 常量 `BANNER_*`）：木牌画成 350×80，而贴图 400×92 是**六边形**
  （中间满宽、上下两端收窄），所以按**最窄处**取 `BANNER_TEXT_W = 300` / `BANNER_TEXT_H = 52` ——
  宁可窄一点，也不让字压到金边上。
- **实测**（真字体 `UiTheme.font_bold()`）：短句 227@25 → 25 号单行不变；开场白 375@25 →
  19 号单行（285）；55 字长句 → 12 号 2 行 + 省略号，每行 ≤ 300。
- **验证**：`_verify.py` 全绿 —— mana 0✗ / engine **5390✓**（R541 是 5385，+5）/ reward 26✓ /
  bgm 39✓ / smoke 65✓。`test_engine.gd` 新增 R542 断言块 5 条：短句不缩、中句缩到单行且实测 ≤ 300、
  长句每行不超宽且总高不超框、空串不崩、源码锁（旧的 25 号单行直画必须删干净）。
- **出图** `_probe_r542_banner.gd`（真实战斗场景，按**毫秒**卡时机而不是帧号 —— 本机帧率 5~60fps 乱跳，
  按帧号容易拍到还没淡入或已经淡出的那一帧）：A 短句 25 号单行 / B 15 字缩到 19 号单行 /
  C 55 字折 2 行 + 省略号，三张都完整落在木牌里。
- 影响面：所有 `_show_banner()` 的调用（回合横幅 / 关卡开场白 / Boss 阶段 / 鸭语耳环自动出牌）
  一起受益；短文本仍走原路径，观感不变。

## 2026-11-09 R541 二层精英简单「普罗诺亚之影」：按玩家出牌类型换形态

- 用户口径：「新增二层精英普通关卡：普罗诺亚之影 8攻/150血/1/1。根据敌人行动改变策略
  （敌人当回合使用的盟友卡/工事最多 → 炮击；技能/场地最多 → 护盾；其他最多 → 迅捷。
  若此卡是场上唯一的己方单位，损失 10 生命召唤对应构状体；否则当前构状体变成对应形态、保留受伤）」。
  「二层精英普通」按 `TIER_ELITE_EASY`（精英敌人-简单）落地；用户明确「括号内不写入文本」，
  所以卡面 `effect_text` 只写机制、不写实现备注。
- **卡片**（4 张，卡库 302→306，敌 71→75）：
  - `9242 普罗诺亚之影`：盟友 8/150 程 1 速 1，traits `["普罗诺亚","变形"]`；
  - `9243 炮击构状体`：15/50 程 3 速 1，traits `["构状体","炮击"]`；
  - `9244 护盾构状体`：10/50 程 1 速 1，traits `["构状体","护盾"]`；
  - `9245 迅捷构状体`：10/50 程 1 速 2，`actions: 2` + **affix `["疾行"]`**
    （R91 一致性要求 `actions >= 2` 的卡必须带「疾行」**词条**，是 `affixes` 不是 `traits`）。
- **关卡** `_pronoia_shadow()` / key `pronoia_shadow`：第二层 · 精英敌人-简单，后排中央 (0,1) 只有它自己。
  `enemy_hp: 50`（→ (50 + 精英 10) × 2 = 120）：场上总血量 150 + 50 = 200，若按标准的 30（→ 80），
  玩家可以靠程 3 直击后排 HP 绕过整套机制 —— 与「洞穴」R467 同一条理由。**不带** `LAYER2_GROWTH`
  （这关的成长轴是形态切换，再叠关卡级攻击成长会双倍膨胀）。
- **机制**（`game_engine.gd` 的 R541 块）：
  - `FieldState.self_turn_kinds`：本回合我方打出的卡按 `kind` 计数。累加口 = `_note_card_played()`
    （出牌唯一收尾），清零点 = `_begin_turn()` 的 SIDE_SELF 分支（与 `self_card_plays` 同生命周期）。
  - `_pronoia_mode()`：盟友 + 工事 / 技能 + 场地 / 其余（效果 · 诅咒…）三档取最多；
    **平手按这个顺序取前面的**（`>=`，可预测、玩家能主动操控）；一张牌都没用 → `""`（保持当前形态）。
  - `_pronoia_morph(side)`：敌方回合开始时结算。场上没有构状体 → 扣 10 生命 `place(summon = true)` 召唤；
    已有构状体 → `_pronoia_transform()` **原地换卡、按「已损失量」平移生命**（**不走 `place`**，
    否则会重置满血 / 重发行动轮 / 重跑入场），三档最大生命都是 50 所以不会因换档被打死。
    生命 ≤ 10 时**不召唤**（不让这关的胜负变成「对面自爆」）。
  - `_siege_construct_tick(side)`：炮击构状体每回合给「力量最高的其他友方」`atk_buff += 1`
    （可叠加、无上限；同力量取 `entry_seq` 小的 —— 确定性、回放可复现）。
    **排在 `_pronoia_morph` 之前**：与「回合开始成长先于召唤」同口径，新召出的炮击构状体当回合不吃那一口。
  - 护盾光环：`FieldState.has_shield_construct(side)`（实时扫场面、按 trait 判，构状体被打掉立刻失效）
    + `_unit_damage_taken()` 的 **③c2**（除光源自己以外，**向上取整、至少 1**）；
    `preview_hit_damage()` 同步加同一条（预览值 == 实扣值）。
  - 迅捷那一支**没有引擎代码**：`actions: 2` 走现成的 `FieldState.unit_actions()`。
  - 演出：`action.emit("pronoia_morph", …)`，`battle_scene` 新分支（变形走 `_transform_fx`，
    召唤复用 `place` 的 `summon` 播报 + 本体「生命 -10」飘字）；力量成长事件族加 `construct_grow`。
- **验证**：`_verify.py` 全绿 —— mana 0✗ / engine **5385✓**（R540 是 5352，+33）/
  reward 26✓ / bgm 39✓ / smoke 65✓。`test_engine.gd` 新增 R541 断言块（10 段）：
  四张卡数值、关卡 tier/layer/key/编成与卡面同源、形态判定 5 种输入、唯一 → 召唤（-10 血 + 9243 + 1 轮行动）、
  已有 → 变形（保留 20 点已受伤害、不重复扣血、按新卡重算行动轮、同形态重复触发不变）、
  护盾光环正反两面（9 伤 → 5、光源自己全额、拆掉立刻失效）、炮击 +1 落点与可叠加、
  生命不足不召唤、**真实 `_begin_turn(SIDE_OPPONENT)` 挂点**（不是死代码）、
  源码锁（三步顺序 + 变形不走 `place`）。
- **探针** `_probe_r541_pronoia.gd`（真实战斗场景，三张截图）：
  开局「普罗诺亚之影 力 8 血 150/150 程 1 速 1」→ 盟友 3 / 技能 1 → `siege` →
  「本体血 140｜炮击构状体 50/50 力 15 行动 1」→ 技能 3 / 场地 1 → `shield` →
  「护盾构状体 血 30/50 力 10 行动 1｜本体血 140」（保留 20 点已受伤害）。
- **文档**：`_p14_gendoc.py` 的 `LEVEL_NOTES['pronoia_shadow']` 手写备注（含三档形态对照表）；
  重跑生成器刷新 `关卡与敌人配置总览.md`（39 关 / L2 21 / 精英简单 L2=5）与 `卡图索引.md`（73 张待做）。
  基线同步：图鉴 306 / 敌人 75 / 内建 39 / 二层 21 / 二层精英池 8 / 三层精英池 8 / 角色系统「敌人」75。
- **已知项**：9242~9245 四张卡都没有卡图（走半透明占位 + 黄色 pending 三角）；
  `dist/` 里的 exe / apk 仍不含 R514~R541。

## 2026-11-09 R540 巨炮防线「三合一」：一门激光巨炮，一轮打满三列（当前最新）

- 用户口径：「巨炮防线：激光巨炮三合一，5力/400血/？，沉睡2回合。不能常规攻击，作为行动的代替，
  对每列第一个敌人造成等同于力量伤害（没有则攻击HP）。每回合力+1」。
  「？」仍按 `enemy_units` 元组口径解为**射程**，激光巨炮取程 0（不能常规攻击）。
- **卡片**：9241 由「激光炮 5/125」改名为 **「激光巨炮」5/400**（125×3 合并、血更厚以便当三座拆），
  其余不动：`kind:"工事"`、`程 0`、`速 0`、`rarity 4`、traits `["工事","机械","沉睡","激光炮"]`。
  卡库总数不变（302）—— 这是改造不是新增，**没有占新 id**。
- **关卡编成**：`_laser_line()` 的 `enemy_units` 从三行（row 1 · col 0/1/2）收成**一行**
  `[9241, "激光巨炮", 5, 400, 0, 0, Vector2i(1, 1)]`（中排正中）。tier / layer / player_hp /
  enemy_hp / 成长曲线（`LASER_GROWTH` 每回合 +1 不封顶）全部不变。
- **行动 `_laser_cannon_act()`**：从「只打自己那一列」改成 **`for col in FieldState.BOARD_COLS` 打满三列**，
  每列各取该列第一个敌方单位；哪列空就哪列直击 HP。**三列是三次独立结算** —— 特意**不**套
  `_hp_once_*`（那是「单次多格 AOE 只落地一次」的规则，套上去会把「一列一发」压成一发）；
  实测三列全空 → 一次行动掉 3×力量。另有 `if over: break`：某列打空 HP 后剩余列不再开火。
  `_tap()` 文案改成「N 列命中 / M 列直击 HP」，`_check_game_over()` 仍放在最后只调一次。
- **视觉**：敌人一轮要打三格，`battle_scene` 的 `attack` 分支本来就按 `_anim_end_for()` 排队，
  所以三次炮击会依次播放（不是同时闪），弹道 / 飘字 / 伤害数字都照旧。
- **验证**：`_verify.py` 全绿 —— mana 0✗ / engine **5352✓**（R539 是 5350，+1 三列全空、+1 源码锁）/
  reward 26✓ / bgm 39✓ / smoke 65✓。`test_engine.gd` 的 R539/R540 断言块改口径：
  卡面 5/400 + 名字「激光巨炮」、关卡只剩一门在 (1,1)、右列取 row 3（不取 row 4）、
  一次行动左列/中列后排各 -5 且右列空 → HP -5、三列全空 → HP -15、源码锁加 `BOARD_COLS` 遍历。
- **探针**：`_probe_r539_laser.gd` 改跑新编成，真实战斗日志确认
  「激光巨炮 力 6 血 400 沉眠 2」→ 开火后「左列 8→2｜中列后排 8→2｜我方 HP 70→64（右列空 → 直击）」，
  即 6 点 = 5 力 + 第 1 回合成长，且只漏**一个**空列的 HP。截图 `_probe_r539_laser_a/b.png` 本地留档。
- **文档**：`_p14_gendoc.py` 的 `laser_line` 备注改写为「三列都得站」口径后重跑，
  `关卡与敌人配置总览.md` / `卡图索引.md` 刷新（后者卡名同步成「激光巨炮」）。
- **已知项**（同 R539，未变）：9241 仍无卡图，`dist/` 里的 exe / apk 仍不含 R514~R540。

## 2026-11-09 R539b 激光炮的沉睡并入既有「沉睡」（不再另造「深眠」）

- 用户口径：「不需要新机制，和沉睡一样，挨打回合-1」。即激光炮 9241 直接用恶魔鸭 9116 那套
  `FieldState.SLEEP_TRAIT`，**删掉 R539 新造的 `DEEP_SLEEP_TRAIT`「深眠」**。
- 回滚清单：`field_state.gd` 删常量 + `place()` 恢复 `if card.traits.has(SLEEP_TRAIT):`；
  `placement.status_entries` / `battle_scene` 悬停 / `game_engine._sleep_tick` 日志三处文案分支全部撤回
  单一写法（「回合/受伤各 -1」）；`game_engine.gd` 头注释同步。
- `cards.json` 9241：traits `["工事","机械","深眠","激光炮"]` → `["工事","机械","沉睡","激光炮"]`，
  `effect_text` 去掉「（挨打不会提前醒）」。
- `test_engine.gd` R539 断言块改口径：traits 断言改为**带「沉睡」且不带「深眠」**；
  ④ 段改为「激光炮挨打也 -1」+ 恶魔鸭对照同样 -1（证明两者共用一套）；
  ⑦ 源码锁改为「`place()` 只认 SLEEP_TRAIT，且源码里不存在 DEEP_SLEEP_TRAIT」。
- 文档：`_p14_gendoc.py` 的 `laser_line` 备注改口径后重跑，`关卡与敌人配置总览.md` / `卡图索引.md` 刷新。
- 验证：`_verify.py` 五套全绿 —— mana 0✗ / engine **5350✓** / reward 26✓ / bgm 39✓ / smoke 65✓
  （断言条数与 R539 相同：删掉一条「挨打不减」、加成一条「挨打 -1」，总数不变）。
- 行为差异只有一个：**打它 2 次就能提前催醒**（原本要等满 2 回合）。炮的专属行动 / 成长 / 站位都没动。

## 2026-11-09 R539 传承记忆改 5 费史诗 + 新关卡「巨炮防线」

- 用户口径（两条）：「传承记忆 改为5费史诗卡」；「新增二层普通困难关卡：巨炮防线：敌人中排3激光炮：
  工事，5/125/？。沉睡2回合。不能常规攻击，作为行动的代替，对同列第一个敌人造成等同于力量伤害
  （没有则攻击HP）。每回合力+1」。规格里的「？」按 `enemy_units` 元组 `[id,名,力,生,程,速]` 口径
  解为**射程**，激光炮「不能常规攻击」取程 0；125 是血量。
- **改动 1｜传承记忆 9078**：`cards.json` 里 `cost 2→5`、`rarity 0→2`（普通→史诗），其余不动
  （仍 `kind:"效果"`、traits `["传承"]`）。因为只改数值不动机制，无需碰引擎。
- **改动 2｜新卡 9241 激光炮**：`kind:"工事"`、`5 力 / 125 血 / 程 0 / 速 0`、`rarity 4`（怪物）、
  `group:"enemy"`、traits `["工事", "机械", "沉睡", "激光炮"]`、`target_mode:"none"`、金色。
  卡库 **301→302**（敌 70→71）。
- **改动 3｜沉睡**：直接复用 `FieldState.SLEEP_TRAIT`「沉睡」（恶魔鸭 9116 同一套：回合结束 -1、
  **挨打也 -1**），`place()` 是唯一初始化口。R539 当时曾另造 `DEEP_SLEEP_TRAIT`「深眠」（挨打不减），
  **R539b 已按用户要求删除**，见上一条。
- **改动 4｜专属行动 `_laser_cannon_act()`**（`game_engine.gd`）：`LASER_TRAIT := "激光炮"`，
  在 `_ai_act()` 里直接分派（与枭熊 `_owlbear_act` / 暗杀者 `_assassin_act` 同构，不进通用流程）。
  - 「不能常规攻击」靠**程 0** 天然实现（`attack_targets`/`hp_targets` 恒空），不用额外禁手。
  - `_laser_column_target(cell, foe)`：从炮所在行朝对方半场**单向**扫描取同列第一个敌方单位
    （不回头取身后）。
  - 有目标 → `_hit_unit` 结算，溢出只在打穿后排单位时漏 HP（与 `attack()` 同口径）；无目标 →
    `_damage_player` **直击 HP**（复用 attack_hp 的同一伤害口）。两条路都发 `action` 信号，
    所以炮击有正常弹道 / 伤害飘字。
  - 力量取值走 `effective_power() + _turn_dmg_bonus + _ally_dmg_bonus`，与普通攻击同源。
- **改动 5｜关卡 `_laser_line()` / key `laser_line`**（`game_levels.gd`）：二层·**普通敌人-困难**，
  三座炮摆**中排 row 1** 的 col 0/1/2，`player_hp 20 / enemy_hp 30`、`starting_hand 0`。
  成长用新常量 `LASER_GROWTH = {start_turn 1, period 1, inc 1, cap 99}` —— **每回合 +1、不封顶**，
  走现成 `_tick_enemy_growth()`（我方回合开始推进），与沉睡（回合结束 -1）互不干扰：睡着的两回合
  力量照涨。普通困难 9→10、内置合计 37→38。
  关卡设计意图写进函数注释：三列各站一个 → 三门炮都有活干；只站一两列 → 空列直接轰脸（挡不住），
  所以取舍是「站哪一列」；两回合沉睡是免费的抢血窗口；正解是拆炮（清光场上单位即胜），
  不该靠程 3 去绕过 375 点总血量。
- **验证**：`_verify.py` 五套全绿 —— mana 0✗ / engine **5350✓** / reward **26✓** / bgm **39✓** /
  smoke **65✓**。`test_engine.gd` 同步了全部计数断言（卡库 302 / 敌 71 / 传承记忆 5 费 rarity 2 /
  二层关卡 20 / 二层普通池 10 / 内置 38），并新增 **R539 断言块**：卡面与 traits 组合（带
  `沉睡` 且**不带** `深眠`）、关卡 tier/layer/key 与三炮中排列、编成与 `cards.json` 同源、
  成长曲线数值、只进二层普通池、沉睡初始化 = 2、**挨打也 -1**（与恶魔鸭 9116 对照同值）、
  程 0 候选为空、`_laser_column_target` 取最前、`_laser_cannon_act` 前排掉血后排不掉、
  空列直击 HP、每回合 +1，以及源码锁（`LASER_TRAIT` 分派 + `place()` 只认 `SLEEP_TRAIT`）。
- **探针**：`_probe_r539_laser.gd` 拉真实战斗场景跑了一轮，日志确认「炮 力 6 沉眠 2」、
  开火后同列目标 `血 8→2`（6 点 = 力量）、空列 `直击 HP 5`，符合预期；截图
  `_probe_r539_laser_a.png` / `_b.png` 留本地（`/_probe_*.png` 已 gitignore）。
- **文档**：`_p14_gendoc.py` 的 `LEVEL_NOTES` 加了 `laser_line` 手写备注（重跑不丢），
  `关卡与敌人配置总览.md` 与 `卡图索引.md` 均由脚本重跑刷新（后者把 9241 列进「待做」）。
- **已知项**：
  1. 激光炮 9241 **暂无卡图**（`assets/pics/9241.png` 不存在）→ 战斗/图鉴走缺图回退（半透明占位 +
     黄色 pending 三角），按本仓库「缺图不算 bug」的纪律留待出图批次。
  2. `dist/` 里的 `DuckCardsRogue.exe` / `DuckCardsRogue_R511.apk` 仍是旧包，**不含 R514~R539**；
     要真机演示需重导。
- **改动文件**：`cards.json`、`scripts/field_state.gd`、`scripts/placement.gd`、
  `scripts/game_engine.gd`、`scripts/game_levels.gd`、`scripts/battle_scene.gd`、
  `scripts/test_engine.gd`、`scripts/test_reward.gd`、`_p14_gendoc.py`、
  `关卡与敌人配置总览.md`、`卡图索引.md`。

## 2026-11-08 R519q 枭熊之怒改咆哮 + 声音特效

- 用户反馈：「枭熊之怒做成枭熊在咆哮的状态，最好有声音特效」。
- 重出 `assets/pics/9212.png`（448×403）：仰头张嘴咆哮，从喙口放射加粗高对比青白同心声波环 +
  音浪弧 + 速度线，把「声音」视觉化；黄眼发光，四爪完整。
- 过程：第一版咆哮声波太细、后脚掌贴底、图鉴小卡不明显 → 弃用；第二版声波加粗、脚掌底 y≈961，
  裁 `(0,0,1024,921)` 保声波（声波外圈本已贴顶，属放射特效自然效果），水印 y≥955 裁掉无需修补。
- 图鉴赏收：`--group enemy --card 9212` 卡面正常、声波波纹可见、脚掌轻微贴边、无黄三角/水印、
  属性与效果文本正确。
- 归档：`art_src/2026-11-08_敌人卡图寒霜枭熊R519p/`（raw 含初版扑击 + 咆哮两版原图）。

## 2026-11-08 R519p 敌人卡图：寒霜结界 + 枭熊之怒

- 用户口径：「继续生成敌人的」—— 敌人待做剩 9210 寒霜结界、9212 枭熊之怒。
- 新增 `assets/pics/9210.png`、`assets/pics/9212.png`（各 448×403）：均走「日式动漫赛璐璐、禁止写实」。
  9210 冰霜魔法结界（青色符文圈 + 冰晶，冷蓝白暗调）；9212 枭熊发怒扑击（枭首熊身，张嘴嘶吼）。
- 画风锚点：9210 借 `8081.png`（雪豹，冷蓝灰赛璐璐）只借画风；9212 借 `9214.png`（枭熊形象）
  只借角色设计。均不沿用 9011/9214 旧写实厚涂。
- 水印：9212 裁切避开；9210「AI生成」极淡文字用 `patch_from_left`（左侧暗色地面水平镜像）覆盖
  —— 上方是亮冰晶时「上方镜像」会贴回亮色被误判残留，见 README 教训。
- 图鉴赏收：`--group enemy --card 9210 / 9212` 均正常、无黄三角、无水印、属性文本正确。
- 数量：正式图 **210 / 296（70.9%）**，待做 **71**，暂不做 **15**。
- 归档：`art_src/2026-11-08_敌人卡图寒霜枭熊R519p/`。

## 2026-11-08 R519o 执法者加警帽

- 用户反馈：「执法者需要有警官的感觉，比如有个帽子之类」。
- 编辑二版：以 R519n 原图为底（input_fidelity=high），只加一顶黑色巡警大檐帽 + 金色警徽 + 帽带，
  与科幻装甲同风格；帽檐轻遮发光面罩上沿、面罩仍可读，主体与持枪姿势不变。
- `assets/pics/9223.png` 已替换为加帽版；帽顶 y≈55，裁切上移 `(0,40,1024,961)`，水印 `patch_wm()` 无痕。
  二版原图 / 提示词 / 脚本更新在 `art_src/2026-11-08_执法者卡图R519n/`。
- 图鉴赏收：`--group enemy --card 9223` 卡面正常、无黄色 pending 三角、属性与效果文本正确。

## 2026-11-08 R519n 执法者卡图

- 用户口径：「执法者：持枪的警员机器人，注意科幻感」。
- 新增 `assets/pics/9223.png`（448×403）：直立持枪警员机器人，深灰炭黑装甲 + 黄色警示条纹 +
  青色发光面罩 / 胸灯 + 液压护甲，科幻感冷峻肃杀，符合「机械 + 执法」定位。
- 画风锚点：`assets/pics/9131.png`（量产型俄倪厄，执法者同阵营机械单位）。出图一次通过；
  裁 `(0,70,1024,991)`，水印在右下背景地面，`patch_wm()` 修补无痕。
  原图 / 提示词 / 处理脚本 / 图鉴截图在 `art_src/2026-11-08_执法者卡图R519n/`。
- 图鉴赏收：`--group enemy --card 9223` 卡面正常、无黄色 pending 三角、属性与效果文本正确。
- 数量：正式图 **208 / 296（70.3%）**，待做 **73**，暂不做 **15**。

## 2026-11-07 R519m R478–R479 待确认卡图整批转正

- 用户口径：「将之前那批转正」。原 `_pending` 32 张中，28 张仍对应现有 `cards.json` 卡牌，
  全部移入 `assets/pics/<id>.png` 并在 manifest 标 approved；`_pending` 已无待确认 PNG。
- 包含 8074 量产型代达罗斯；其独立履带战车图正式生效，不再走「复用 8060」的旧计划口径。
  本轮解除 8 个本批对应的 skip，并清掉另外 8 个已有正式图却遗留的 skip，`_art_index.py --check` 恢复通过。
- 4 张当前卡表已删除的旧卡（8013 冻结陷阱 / 8017 巨物陷阱 / 8063 黑暗陷阱 / 9107 暗影狩猎）
  不入正式图库，连 PNG 与 import 侧车归档 `art_src/2026-11-07_卡图批量转正R519m/removed_cards/`；
  manifest 标 `archived_removed_card`，保留出生档案。
- 数量：正式图 **207 / 296（69.9%）**，待做 **74**，暂不做 **15**。
- 图鉴赏收：8074 / 8022 / 9043 / 9125 均显示各自旧稿且无黄色 pending 三角；
  敌方卡必须加 `--group enemy`，否则 `--card 9125` 会留在玩家图鉴并回退选中 8001。
- 回归：`_verify.py` 全通过 —— mana PASS / engine 5236 / reward 26 / bgm 39 / smoke 64。

## 2026-11-07 R519l 雪豹按事件出卡图 + 量产型旧稿去向核查

- 用户口径：「雪豹可以根据事件生成」→ 以 `bg_snow_leopard.png` 的雪夜 / 足迹 / 赛璐璐画风为参考，
  新增 `assets/pics/8081.png`（448×403）：近景完整雪豹，月亮与枯树延续事件氛围，无 pending 三角。
  原图 / 提示词 / 裁切脚本 / 图鉴截图在 `art_src/2026-11-07_雪豹卡图R519l/`。
- 量产型代达罗斯核查：R478–R479（`ce2b97e`）确实生成过 `_pending/8074.png`（履带式自行炮车）。
  游戏 `CardFace.art_for()` 会在主图缺失时回退读取 pending 并显示黄色三角；图鉴截图证明它**有显示**，
  只是尚未转正，并非文件没被用上。R478 同批另有 31 张直接转正、32 张待确认。
- 口径纠偏：`art_plan.json` 的 8074 skip 写「复用本体 8060」，但 `art_for()` 没有 8074→8060 的映射；
  实际显示的是 8074 pending 战车。该计划注释与实际机制不一致，本轮只记录，不擅自转正旧稿或改复用。
- 回归：`_verify.py` 全通过 —— mana PASS / engine 5236 / reward 26 / bgm 39 / smoke 64。
- 索引：正式图 179 / 待做 94 / 暂不做 23；雪豹已从待做移除。既有 8 条 skip 已转正式的过期状态未在本轮顺手改。

## 2026-11-07 R519k 苹果链接文字重影修复

- 用户反馈：苹果与医生正文里可悬浮的「苹果」与普通文字重叠。
- 根因：R519j 把该事件改为左右布局后，正文变成**左对齐 + 自动折行**；但 `_ref_layout()`
  仍按「居中 + 只按换行符分行」复算链接坐标，金色叠字落到了后面的普通文字上。
- 修复：新增 `_desc_visual_lines()`，用 `TextParagraph` + `TextServer.shaped_text_get_range()`
  取实际可见行；`_ref_layout()` 按 `desc.horizontal_alignment` 处理左 / 中 / 右对齐。
  Godot 4.3 的 `TextParagraph` 用 `break_flags`（WORD_SMART 对应 MANDATORY / WORD_BOUND /
  GRAPHEME_BOUND / ADAPTIVE），没有 `autowrap_mode` 属性。
- 截图：`_review/apple_doctor_link_fix_{1280,1920}.png`，两处「苹果」均只覆盖自己的原文；
  `_review/smith_link_regression_1280.png` 验证居中事件的「铁栅栏」链接未偏。
- 回归：`_verify.py` 全通过 —— mana PASS / engine 5236 / reward 26 / bgm 39 / smoke 64。

## 2026-11-07 R519j 苹果与医生补侧图

- 用户口径：「木制的餐桌上放着一个苹果。左右构图。其他暂不生成」。
- 新增 `assets/ui/side_apple_doctor.png`（742×742）：暗调卡通、粗黑描边，一只完整红苹果放在木桌上；
  无医生、人物或餐具。`SIDE_LAYOUT_KINDS` 只新增 `apple_doctor`，左图右文。
- 第一版右侧有硬竖向暗带，已返工消除；水印用 `patch_wm()` 清理。
  原图、废稿、提示词与处理脚本均在 `art_src/2026-11-07_事件背景R519e/`。
- 截图：同目录 `_review/apple_doctor_1280.png`、`_review/apple_doctor_1920.png`，两种宽度均无遮挡。
- 审计：苹果与医生 OK；待补仅剩 `pear` / `hero` / `bluefish`，本轮未生成它们。
- 回归：`_verify.py` 全通过 —— mana PASS / engine 5236 / reward 26 / bgm 39 / smoke 64。

## 2026-11-07 R518 宽度自适应（不再写死接缝/卡片宽度）+ 湖中仙女最后一句改文案

- 用户口径：「最好不要硬编码布局，让文本框/按钮可以根据情况自适应宽度以兼容更多文字的情况。」
- 做法：所有宽度改成**先量文案、后定宽度**，一处口径 `_content_natural_width()`：
  标题 / 正文每行 / 结果行 / 每个可见按钮（文字宽 + 它自己 stylebox 的左右 content_margin）取最大。
  结果行以前不参与测宽，像「冒险笔记…回到地图时会看见那格亮着金光」这种长句在 460 的卡片里
  直接顶出去；现在一起算，超上限还有 autowrap 兜底。
  - 居中页 `_apply_center_width()`：`col = clamp(自然宽 + 48, 460, min(760, 屏宽−120))`。
    460 是原来写死的 ±230，保底＝现有观感不变；只有文案更宽时才加宽。
  - 左右布局 `_apply_side_metrics()`：`col = clamp(自然宽, 300, min(屏宽×0.46, 屏宽×0.60))`，
    `split = 1 − (col + 44 + 52)/屏宽` 再夹到 `[0.40, 0.62]`。接缝由文案反推，图片吃剩下的宽度。
  - 撞上限时靠 `desc` / `event_name` / `result_label` 的 `AUTOWRAP_WORD_SMART` 折行兜底
    （文案没超宽时折行不生效，观感不变）。压测方式：临时把 `CENTER_MAX_W` 调到 420 跑 `--hero`，
    长句会折进卡片内不越界（存图 `_review/r518_stress_wrap.png`，常量已改回 760）。
  - 重算时机：根 `resized` + `desc.item_rect_changed` + 四个按钮的 `minimum_size_changed`
    → `_queue_relayout()` 合并成每帧一次；值没变就不动手（居中 <0.5px / 接缝 <0.002），
    这是「布局→信号→布局」回环的刹车。
  - `_fit_center()` 里加了左右布局分支：垂直位置仍归 `_recenter_side_text()` 管，两边各管一半不再互相覆盖。
- ⚠️ 两个新踩的坑：
  1. **按钮测宽必须用基础字号 `FS_SUBHEAD`** —— 读按钮当前字号会把「按宽度缩过」的结果当输入，
     形成 宽度→字号→宽度 的互相追逐（越量越窄）。`_button_natural_width()` 里已固定。
  2. `Center` 锚点在屏幕中心，offset 是**相对锚点**的。第一版把左边算成 `屏宽×0.5 − col/2`，
     卡片直接飞到右半屏外（奥秘之泉当场翻车）。左右必须取 `±col/2`。
- 收益（实测）：奥秘之泉第二行 25 字的按钮**不再被迫缩字号**，整页三行按钮同高同字号；
  卡片商人 / 熔炉 / 绝赞五换一 这类长文案页的按钮也回到 `FS_SUBHEAD`。
- 文案：湖中仙女最后一句改成「这是你丢的吗？」（承接银/金两张卡的「你丢了哪一把」）。
- 回归：`_verify.py` 全通过 —— mana PASS / engine **5236** / reward 26 / bgm 39 / smoke 64。
- 截图验收：`art_src/2026-11-07_事件插图R515/_review/r518_{lake_lady,lake_lady_done,arcane,cardmerchant,furnace,rest}.png`
  + `_review/sweep_r518/`（12 个事件回归扫图）与拼图 `_review/sweep_r518.png`；
  工具 `tools/shoot_r518.py`、`tools/shoot_r518_sweep.py`。

## 2026-11-07 R517 按钮换回缎带素材 + 渐变改为「颜色沉入底色」+ 湖中仙女重出图

- 用户反馈三条（逐条）：
  1. **按钮颜色变了风格没保留** → R516 用 `_btn_box` 画了纯色小圆角矩形，把原本的
     **两端尖角 + 黄铜金线 + 纸纹 + 两侧四角星**全丢了。现在改用离线生成的
     `adventure_shared/button_night{,_hover,_pressed,_disabled}.png`（400×92），
     形状/金线/纹理全部保留，只换配色。九宫格边距左右 46 / 上下 16。
     ⚠️ 不能用 `modulate_color`：乘色会把比纸暗的金线压成暗红、直接消失。
     生成脚本 `art_src/2026-11-07_暗紫按钮/tools/make_night_buttons.py`
     （按 R−B 暖度分离纸面与金线后各自重映射）。
  2. **第二行按钮更矮、字更小** → 两个独立成因，都修了：
     - 高度：`_fit_action_button` 按 `size.y <= 44` 判 compact，而场景里四个按钮是 46 / 42 / 38 / 38
       → 第一个大档、其余小档。现在 night 路径强制 `compact = false`，`scenes/event.tscn` 四个按钮统一 **46 高**。
     - 字号：原先逐个按钮各自缩字，长文案掉到 `FS_LABEL`、短的是 `FS_SUBHEAD`。
       新增 `UiTheme._night_group_font_size()`：取「组里每个按钮都放得下」的最大字号整组统一下发，
       并挂到 `resized` **和** `minimum_size_changed`（改 `text` 不会发 `resized`）。
  3. **渐变不该强行加白** → 原来只淡 alpha，图里的亮块会一路亮到边界才消失。
     改成两段：`SIDE_FADE_RGB = 0.62` 起把 **RGB 推向页面底色**（按 `UV.y` 与纵向渐变对齐），
     `SIDE_FADE_ALPHA = 0.74` 起才收 alpha。
- `side_lake_lady.png` **重出图**：旧版卡牌背后有一大圈向外扩散的白柔光、右侧一路亮到边界，
  任何渐变都只能压成灰雾带。新图 1:1 满画幅、卡牌背后无光晕、右三分之一是暗水面。
- 回归：`_verify.py` 全通过 —— mana PASS / engine **5236** / reward 26 / bgm 39 / smoke 64。
- 截图验收：`art_src/2026-11-07_事件插图R515/_review/r516_{arcane,lake_lady,gaze,delivery}.png`。

## 2026-11-07 R516 事件页统一暗紫肤 + 新增左右布局

- 用户口径（逐条）：事件页里「文字部分大块白色底 + 接近白的背景」观感不好 →
  **全部换成深色底（暗紫）+ 米色字 + 深色按键（风格不变）**，`gaze` 也一样；
  **新增左右布局**：`lake_lady` 用它并重新出图，图片占满整个左边、文字与按键在右边
  （**不再需要专门的框**），图片加**渐变边**，且渐变**不依赖图片本身**（换图不用重做）。
- 配色（`ui_theme.gd` 新增 `NIGHT_*` 常量，只作用于事件页）：
  底 `#141020→#1d1628`、信息卡 `#241a2e`（悬浮 `#2e2239`）、
  按钮 `#2b2135`（悬浮 `#3a2c48` / 按下 `#221a2b`）、正文米色 `#e8dfc8`、次要 `#a99c86`。
  标题仍用 `ACCENT_LIT` 金；按钮**造型不变**（同胶囊圆角 + 1px 黄铜边 + 原内距）。
- `event_scene._is_dark_page()` 改为**恒 true**（`DARK_PAGE_KINDS` 留作历史记录）；
  `_apply_page_ink()` 正文改用 `NIGHT_INK`；`_on_fallback_draw()` 的暗分支底色由近黑抬成暗紫。
- 左右布局（`SIDE_LAYOUT_KINDS = ["lake_lady"]`，左栏 58%）：
  - 左图 `assets/ui/side_lake_lady.png`（742×742，重新出图：**银卡 + 金卡悬浮于湖面**）；
  - 右缘渐隐用**内联 shader** 按 `UV.x` 淡出（`SIDE_FADE_FROM = 0.66`），**不烘进图**；
  - 右侧**不画信息卡框**，标题与正文左对齐。
- 三个踩过的坑（都已写进 `UI设计规范.md`）：
  1. Control 绘制顺序＝子节点顺序，**后者在上** → 左栏图必须 `move_child` 到兜底渐变层 index+1，
     否则图加载成功却一点看不见（被渐变整块盖住）；
  2. `anchor_bottom` 必须留 0，否则算出的绝对 y 会被再加一个屏高（容器被撑到 1038 高）；
  3. `get_combined_minimum_size()` 在 VBox 里偏大（664 vs 实际 ~250），
     居中要按**子节点实际 rect 范围**算。
- 顺手修：`UiTheme._fit_action_button` 在 resize 时会重设 stylebox，把深色胶囊换回浅色贴图
  → 加 `night` 参数（`apply_night_button` 传 true）。
- 文案（图改了要跟上）：`LAKE_DESC` 由「一只戴着水草冠的手从雾里伸出来」改为
  「两张卡牌悬在雾的上方——一张泛着银光，一张泛着金光」；`LAKE_DONE_DESC` 的
  「手心里那点温度」改「牌角上」。另修 `DELIVERY_DESC` 里裸露的 `**` 星号（Label 没有 bbcode）。
- 截图验收：`art_src/2026-11-07_事件插图R515/_review/r516_{arcane,lake_lady,gaze,delivery}.png`。
- 回归：`_verify.py` 全通过 —— mana PASS / engine **5236** / reward 26 / bgm 39 / smoke 64。

## 2026-11-07 R515b 事件素材修正：delivery / arcane 改整屏 CG + 湖中仙女改稿

- 用户口径（逐条）：`delivery` / `arcane` **还是采用大图整张 CG**；`arcane` 的**泉不是井**；
  `lake_lady` 改成**湖面上方悬浮一银一金两张卡牌**。
- 落地：
  - 新增 `assets/ui/bg_delivery.png`、`bg_arcane.png`（1280×720 整屏）；
    **删掉** `event_delivery.png` / `event_arcane.png`（含 `.import`）—— 插图与背景同时存在时，
    320×240 插图会叠在 CG 上重复表达（插图在层 1、背景压到层 0）。
  - `event_lake_lady.png` 重画：一银一金两张悬浮卡牌（对应"说谎 / 说实话"两选），
    卡面只放纹章、不写文字；仍是 640×480 插图。
- `arcane` 首版画成了**圆形石砌井栏** → 改用「岩缝涌出 → 汇成小潭 → 溢成细流」的地涌泉眼，
  提示词显式写死 `NO stone well / NO well house / NO pulley / NO bucket`。
- 构图约束（写进 `UI设计规范.md`）：正文卡片约从 y 45% 开始 →
  CG 的**关键物件全放上半部与左右两侧，下三分之刻意留空压暗**。实测 delivery 货台、
  arcane 护符与光柱都完整露在卡片之上。
- 水印（本批最麻烦的一处）：后端水印固定贴右下角（约 130×44，距右 6px、距底 12px）。
  **绝对亮度检测不可用** —— 半透明压在原画上，暗部只有 ~160（1536 宽 CG 完全检不到），
  亮部又和湖面白高光（255）混。改为**固定框 + 局部修补**：取正上方等高画面垂直镜像 →
  `GaussianBlur(2.0)` → 软边遮罩羽化贴回。1536×1024 的 CG 裁 16:9 时水印本就落在裁切区外，不用补。
- 工具：`art_src/2026-11-07_事件插图R515/tools/process_r515b.py`（`--write` 落盘，默认干跑）。
- 文档：`图片命名说明.txt`（两行改「改用整屏背景」、bg 段新增两行、lake_lady 改描述）、
  `UI设计规范.md`（背景列表 + 「插图 vs 整屏 CG 二选一」判据 + R515 出图口径）、
  本批 `art_src/2026-11-07_事件插图R515/README.md`（含采用/弃用表）。
- **遗留**：`lake_lady` 正文仍写「一只戴着水草冠的手从雾里伸出来」→ 与新图（两张卡牌）不符，
  文案待用户口径。

## 2026-11-07 R515 事件插图第二批（delivery / arcane / lake_lady）

- 用户口径：从「第一层权重前六」里挑了 `delivery` / `arcane` / `lake_lady` 三张先做。
  `whisper` 已在 R514 并入二层起点池、`struggle` 暂不生成 → 这两张不做。
- 产出（3 张插图，无背景）：`assets/ui/event_delivery.png` / `event_arcane.png` /
  `event_lake_lady.png`，**640 × 480（4:3，2× 素材）**，与 `event_gaze` 同规格。
- 画面：`delivery` = 苔石台上一排木箱／麻袋／卷包 + 半截手推车，暖午后、无人物；
  `arcane` = 林中石砌泉池、泉眼泛青光 + 枝上悬挂蓝宝石护符；
  `lake_lady` = 蓝调黄昏湖面伸出一只手、同心涟漪、水下模糊人影倒影、芦苇与浮花。
- 只做插图**不做整屏背景**：三张在默认纸底上实测不吃字、不抢按钮（截图见
  `art_src/2026-11-07_事件插图R515/_review/`）。
- 流水线（`art_src/2026-11-07_事件插图R515/tools/`）：
  - `process_r515.py`：后端默认水印「AI生成 WORKBUDDY」固定在右下 y≈728~760 →
    **统一保留到 y=706**（不逐张检测：`lake_lady` 的白色花瓣会把检测顶到 673，多切 39px），
    再居中裁 4:3 → resize 640×480（LANCZOS）→ UnsharpMask(1.2/55/2) 补锐度。
  - 提示词沿用 `art_src/_style_prompts.md` A 套（日式动漫赛璐璐），显式写死
    `NO border / NO frame / NO letterbox / NO black bars`——AI 仍会在底部塞纯色带（R512 的坑）。
  - `shoot_r515.py`：`res://scenes/event.tscn -- <kind> --screenshot`，三张 4~5 秒出图。
- 顺带：新图跑过一次 `godot --headless --import`，三张 `.import` 已入版本库
  （`UiAssets` 虽有「导入失败就直读原始 PNG」的兜底，但项目里其余素材都带 `.import`，保持一致）。
- 文档：`assets/ui/图片命名说明.txt` 三行标 ★R515；`UI设计规范.md` 插图节改写为
  「已提供插图 4 张」+ R515 出图口径。
- **待出图（剩 8 种）**：一层 `martial`(人类老者/无烟斗限制不适用) / `oblivion` / `snow_leopard`(不画烟斗) /
  `adventurer` / `smith`；二层 `apple_doctor`；特殊 `relic_chest`（大宝箱房必现）/ `delivery_done`（可与 delivery 共用）。
  R512 暂缓仍挂着的：`pear` / `hero` / `bluefish`。

## 2026-11-06 R514 鸭鸭低语并入二层起点三选一 + 事件池收敛

- 用户口径（逐条）：`struggle`（挣扎）**标记暂不生成**；`whisper`（鸭鸭低语）**改为第二层初始事件
  （起点「卷卷三选一」）的一个选项，不再单独作为事件**；`martial`（武术大师）**是人类**，不是鸭；
  `snow_leopard`（雪豹出现）出图**不需要烟斗**。
- 落地（代码两处）：
  - `game_layers.LAYERS[1].events` 删 `"whisper": 27` → 第一层事件池 **11 → 10 种**。
    `event_scene` 的 whisper 分支**保留**，只服务旧存档 / `--whisper` 演示（与 R512 的 treasure 同口径）。
  - `RelicRepo.layer2_ids()` 加 `6010` → 二层起始池 **7 → 8 件**。`RunState._roll_relic_choice()`
    本来就是「从池里随机抽 3 件不重复」，所以**仍是三选一**，鸭之低语每局约 3/8 概率出现、不是必出
    （用户口径「随机池新增一件，仍然三选一」）。
  - `6010` 是**双池特例**：它同时留在 `event_ids()` 里（事件道具分类、旧存档、图鉴都不变），
    所以 `test_engine` 的「二层起始池不与初始/奖励/事件池重叠」断言为它开了显式例外。
- `martial` 无需改代码：文案本来就是「树底下坐着一位老人」，只是把「人类」写进出口径文档。
- 断言同步（4 处）：第一层池 6549 / 20310 两处 `11 → 10`（20310 由「11 种」改「10 种」）；
  二层起始池 7646 `7 → 8`（新增 6010）、20598 `7 → 8`；`seen_kinds` 里 whisper 由「必须出现」
  改成「必须不出现」；重叠判定跳过 6010。
- 文档：`assets/ui/图片命名说明.txt`（whisper 不做图 / struggle 暂不生成 / martial 人类 / 雪豹无烟斗，
  插图与背景两段都标）、`UI设计规范.md` 事件插图节加「R514 口径（出图前必读）」。
- 回归：`_verify.py` 全通过 —— mana PASS / engine **5236** / reward 26 / bgm 39 / smoke 64。

## 2026-11-06 R512 事件素材第一批 + 宝箱事件退场

- 用户口径（逐条）：`hero` / `struggle` / `pear` / `bluefish` **暂缓不做**；**宝箱从事件中移除**；
  赏月 = 月夜天空下画架上的月夜写生；鸭之凝视 = 黑暗中恶魔鸭两只眼盯着你 + 分层明暗；
  熔炉 = 机械里红热的炉子；洞穴 / 卡片商人按前案；契约的核心 = **契约文刻在石台上**，
  且**核心的标志已有素材**（不重画，复用 `reward_icons/core.png`）；其余事件本轮不生成。
- **宝箱退场**：`game_layers.LAYERS[1].events` 删 `"treasure": 31`，`roll_event_kind()` 的三处
  兜底 `return "treasure"` 改 `return ""`（调用方 `_make_cells` 本就把空串降级成普通战斗）。
  `event_scene` 的 treasure 分支保留，只服务旧存档 / `--treasure` 演示。
  第一层事件池 12 → **11 种**（第二层本来就是 14 种，不含 treasure）。
- **顺手修 bug**：`martial`（武术大师 R473）**一直没进 `_kind()`**，落到末尾 `return "rest"`
  → 房间里点亮休息处的篝火 + 铺休息处空地背景 + 暖橙主题色。现在补 `_kind()` 分支、
  主题色归「交易 / 匠人」金。
- **6 张素材**（详细过程见 `art_src/2026-11-06_事件插图R512/README.md`）：
  `bg_moon` / `bg_furnace` / `bg_cave` / `bg_card_merchant` / `bg_core_contract`（1280×720）
  + `event_gaze`（640×480，2× 基准 320×240，四边羽化）。
- **契约的核心**：底图的石台中央**故意留成空凹槽**（圆心 648,406，外沿 363×118 透视椭圆），
  核心本体由 `event_scene._make_core_icon()` 叠 `reward_icons/core.png`
  （常量 `CORE_ICON_CX/CY/SIZE = 648/350/200`，与占卜球同一套 KEEP_ASPECT_COVERED 重算）；
  取走核心（`_core_pick == "core"` 或已有道具）后隐掉 —— 对应文案「只剩一圈浅浅的凹痕」。
- **两个潜伏坑（`event_*.png` 一张都没有时一直是死代码，本轮首爆）**：
  ① `TextureRect` 默认 `EXPAND_KEEP_SIZE` 会把 320×240 的框顶成贴图原生 640×480 → 图位移 + 溢出；
  ② `add_child` 是「加到最上层」→ 插图盖住文案与按钮。修法 `EXPAND_IGNORE_SIZE` + `move_child(tr, 1)`，
  两条都进了 `check_src` 断言。
- 回归 `_verify.py` 全通过：mana PASS / engine **5228**（+12 条 R512 断言）/ reward 26 / bgm 39 / smoke 64。
- 六态截图已核验（`--moon` / `--furnace` / `--cave` / `--cardmerchant` / `--corecontract` / `--gaze`）。
- **下一步（R514 起）**：剔除项 = `whisper`（已不是独立事件）/ `struggle`（暂不生成）/
  `treasure`（已下线）/ `rest`（内置篝火）；`hero` / `pear` / `bluefish` 仍是 R512 暂缓。
  第一层待出图：`delivery` / `arcane` / `martial`（**人类老者**）/ `lake_lady` / `oblivion` /
  `snow_leopard`（**不画烟斗**）/ `adventurer` / `smith`；第二层待出图：`apple_doctor`；
  特殊：`relic_chest`（大宝箱房必现）、`delivery_done`（可与 delivery 共用）。

## 2026-11-06 R510 削弱火墙术 + APK 出包（当前最新）
- 用户口径：「削弱火墙术：基础伤害和基础单体伤害上限都调整到 14 点，延迟伤害下调到 7 点。之后打包 APK」
- 落地：`FIRE_WALL_DMG 15→14`、`FIRE_WALL_CAP 15→14`、`FIRE_WALL_PASS_DMG 8→7`；`SPELL_BASE_DMG[9084] 15→14`（R348「表 == 卡面首个 N 点伤害」口径）；cards.json 卡面文案同步 14 / 7 / 14。
- **语义后果（不是 bug）**：上限 == 即时之后，「开场就站在这行」的单位一次吃满 14、之后再穿过不再追加；开场不在、后来走进去的先吃 7，还能再穿一次补到 14。R387 的「上限 = CAP + 即时伤害增量」公式没动，附魔 +10 → 即时 24 / 经过 17 / 上限 24（R387 断言已同步）。
- 顺手：`battle_scene` 的 `--fire` 演示文案改成读常量（旧文案写死 15 / 10，那个 10 早就和 8 脱节）；`_cardtable.py` 重生成 `release/卡牌总表_R506.md/.html`。
- 回归：`_verify.py` 全通过 —— mana PASS / engine **5208** / reward 26 / bgm 39 / smoke 64。
- 出包：`dist/DuckCardsRogue_R510.apk`，203,883,963 B（194.4 MB），md5 `d0ddbe0d42ff07e7309c8cf41a2fe780`；v1/v2/v3 全 true / 1 signer；包内 `cards.json`(160,255 B) / `relics.json`(15,551 B) / `stories.json`(3,035 B) 与工作区逐字节一致、卡 296 张、9084 卡面已是 14 / 7 / 14、垃圾条目 0。出包前清 `.godot/imported` 孤儿缓存 214 个文件（39.8 MB，全是源图早删的废弃版本图）。本轮**没有**重出桌面包（`dist/DuckCardsRogue.exe` 仍是旧的）。
- 提交：`c769dc4`（数值 + 断言 + 卡表）、`7c3ba87`（两处测试注释 15→14），文档提交随后。APK 不入库。
## 2026-11-05 商店货架重做（R508 · 当前最新）
- 用户报的四件事全部落地：①「神秘商店」标题框不再被卡牌压住 ②左上角生命条不再压卡牌
  ③第一行整行收到 y=100、行距 10→8 ④货架素材重做，去掉护栏、加后挡板。
- 「上一轮只做了一半」的根因：`_draw_shelves()` 改成读 `UiAssets.get_tex("shelf_open")`，
  而 `shelf_open.png` **从来没有生成过** → 一路走缺图回退，画出「深棕横条 + 两端 8px 竖撑」，
  这就是用户口中的"护栏"。现在拆成 `_draw_shelf_backs()`（后挡板，画在商品之前）+
  `_draw_shelf_boards()`（层板，画在商品之后，板下 9 条渐隐横带当投影）。
- 新素材 `shelf_board.png`（1070×32，从旧 shelf.png 裁真实横板，两端 alpha 淡出）+
  `shelf_back.png`（512×176 程序化竖木纹背板，左右 10px alpha 渐隐）。
  旧 `assets/ui/shelf.png` 已归档为 `art_src/2026-11-05_商店货架/source_shelf.png` 并从
  assets/ui 删除（游戏代码不再引用，留着只是多 1.6MB 包体）。复现：`python tools/gen_shelf_textures.py`。
- 顺带修掉的两处：`_goods_icon_box()` 收成图标几何唯一口（绘制 / 悬浮详情共用）；商店图标纹理
  64 → 96px（实际画到 84~120px，64 是被放大在用）。
- 新门禁 `tools/verify_shop_shelf.gd`（三分辨率布局断言 + 截图，输出 `SHOP SHELF PASS`，
  **断言读 `scene.size` 逻辑尺寸，不是 root.size 物理窗口**）；`verify_shop_popup.gd` 仍 PASS。
- `_verify.py` 全通过：mana / engine **5298** / reward **26** / bgm **39** / smoke **64**。
  engine 的 R481 源码锁下界从 `func _draw_shelves()` 改为 `func _draw_shelf_backs()`。
- 细节、截图清单与边界见 `art_src/2026-11-05_商店货架/README.md`。

## 2026-11-05 UI polish 接手收尾（当前最新）
- 另一 agent 留下的未提交 UI 统一批次已完成验收并收尾：高清浅纸面板九宫格、卡面/徽章 Lanczos 分桶缓存、商店与附魔图标统一、 compact 按钮自适应、战斗地图总览浅纸化、记录/故事关闭按钮共用、设置开关与列表边框统一。
- 新增素材 `panel_journal_light_hd.png` 与 `service_vitality.png` 已登记；附魔图标实际映射已同步 `UI设计规范.md`。实现、三种分辨率截图与验证说明见 `art_src/2026-11-05_ui_polish/README.md`。
- 接手后只清理两处同值三元表达式，没有扩大视觉改动；缺失旧卡图继续按用户要求排除，CG 布局与命中区域未改。
- 最终 `_verify.py`：mana 通过；engine 5298 / reward 26 / bgm 39 / smoke 64，全部通过。截图覆盖 1280×720、1920×1080、1024×768，日志无脚本错误；不宣称逐分支人工通关。
- 提交与推送状态以 git log 和远端 main 为准；本机此前 `4420fa2`、`e82db9f` 两条交接收尾提交也应随本次一起推送。

## 2026-11-05 本轮收尾（优先于以下历史待办）
- 缺失卡图按用户要求排除，不改动。
- 故事关闭按钮完成：参考共享绿色黄铜按钮生成 close_forest.png，保持唯一命中矩形与原CG布局。故事详情在1280×720、1024×768、1600×900检查并测试关闭；记录页补截图。
- 法力专项已接入 _verify.py，真实战斗0/5/6/7/12/99/125截图、布局断言通过；素材登记及README补齐。125仅压力测试，不表示真实费用上限。
- 地图0/1/21/22/42/55件数量边界、两列不重叠/不遮固定UI、滚轮两端饱和、点击完整列表通过。三层截图与战斗内第三层全明已检查；修复地图总览上叠加回合横幅。
- 已核实关卡文字与回合横幅传-1禁描边；横幅此前已使用共享素材，不重复改造。清理道具栏过时说明。
- 完整回归：engine5298/reward26/bgm39/smoke64及新增mana均通过；随后烟测绘制调用修正单独复跑64/0。绘制报错来自测试直接调用draw API，现改为draw信号回调，复跑无此报错。
- 标题真实截图退出无资源警告；headless烟测仍有音频退出资源告警，属于已知引擎边界，不宣称消除。验证日志见 art_src/2026-11-05_handoff_completion/。
- 验收范围是受控正式场景及上述尺寸，不是逐分支人工通关或所有设备穷举。可选缓存优化暂不需要；保持现有布局，不另造平行组件。
- 本轮本地提交，未推送。实现及截图由同一阶段提交保留。

## 2026-11-05 接手审计（当前状态，优先于历史暂停记录）
- 当前用户已授权继续工作；历史“暂停/只记录”不是现行限制。
- Git 起点为 84304e9，main 与本地 origin/main 跟踪引用一致，工作区干净；未联网核验远端。
- 已完成：地图实现 aa1da91、第三层全明复验 8bdb4a0、R367 修复 f32dbcd、奖励分类图标 21096da、小尺寸图标 84304e9。旧文中“第三层截图未更新”“R367 尚未定位”“地图未提交”均已过期。
- 待完成：故事详情关闭按钮素材；战斗法力 HUD 专项门禁/文档登记；缺失旧卡图；地图战斗总览及道具 0/1/21/22/42/>42 数量边界、滚动后交互人工验收；非常规分辨率检查。
- 待核实：关卡提示去描边是否已全面完成；历史 Drawing is only allowed 和退出资源提示是否仍可复现。
- 美术约束继续沿用浅纸、森林绿、旧黄铜；优先原素材裁切，缺素材时参考现有风格生成。CG 与正式 curtain 布局保留。
- 本次仅完成交接审计与状态更新。尝试追加边界验证时系统 python 别名不可用，脚本未改；已启动现有地图验证，结果需查 visual.log，不作为新增边界验证通过的证据。
## 2026-11-05 图标小尺寸清晰度
- 奖励原始大图直接缩到64px时细节采样噪点明显，UiAssets.small_icon增加Lanczos预缩放和缓存；奖励使用64px纹理，地图使用128px纹理。
- 删卡重新生成单独剪刀，无卡牌。地图原素材为64×64，新增9张大轮廓、少细节透明素材 assets/ui/map_icons/，地图页、图例、战斗地图总览通过 node_icon 共用；无素材的首领仍用原文字回退。
- 内置imagegen生成；完整提示词见 art_src/2026-11-05_icon_clarity/prompts.txt。原地图素材保留。
- 实机奖励及地图截图已更新原验证目录；改前对照保存在本目录。原生1280×720下检查64px奖励与约73px地图图标，未声称所有屏幕缩放比例均已验收。
- verify_reward_icons / verify_map_concept 通过；_verify.py：5298+26+39+64=5427 全通过；diff --check通过。
- 本轮本地提交未推送，原未跟踪奖励素材未动。
## 2026-11-04 奖励分类图标与难度数字框体
- 按用户纠正，从奖励含义独立生成五种透明图标：卡牌三选一、传说卡、道具、删卡、核心；不是改造旧数值徽章。两张误生成盾牌未接入项目。
- 正式 reward_panel_adventure_v2 按 kind/legendary 选择 assets/ui/reward_icons/ 素材；旧奖励样式仍使用原徽章，领取逻辑未修改。
- class_pick_scene：难度数字独立绿底黄铜框，左右箭头使用共享按钮框；保留原命中区域和难度逻辑。
- 实际战斗奖励浮层、角色选择 0/5/10 截图：art_src/2026-11-04_reward_icons/；工具 tools/verify_reward_icons.gd。使用受控奖励数据在正式场景验收，不是通关截图。
- _verify.py：engine 5298 / reward 26 / bgm 39 / smoke 64，5427 全通过。视觉日志无报错。生成工具为内置 imagegen，完整提示词见该目录 prompts.txt。
- 本轮本地提交未推送；原有未跟踪奖励页素材保留。
## 2026-11-04 R367 烟测失败已修复
- 根因：本机 run_records 已达 KEEP=100，新增会淘汰旧记录；旧断言要求数量 +1，产生误报，游戏写入逻辑无需修改。
- scripts/test_smoke.gd：检查保留上限、旧记录顺序、新败北内容与两次调用的完整结果一致；补充 pending 文件备份恢复。
- 验证：python -X utf8 _verify.py：engine 5298 / reward 26 / bgm 39 / smoke 64，5427 全通过；git diff --check 通过。
- 本轮本地提交，未推送；原有未跟踪奖励页素材未修改。地图其他人工验收待办仍保留。
## 2026-11-04 换机接手验证（E:/work）
- 已重建 Godot 4.3 素材导入缓存，重跑 verify_map_concept.gd，MAP UI PASS。
- 已更新 map/relic_scroll/layer3 截图；目视确认第三层五个房间全明、无探索雾、无巧克力控件。
- 本机完整回归：engine 5298、reward 26、bgm 39 通过；smoke 64 通过 / 1 失败：R367 失败记录调两次新增 0 条（预期 1）。尚未定位，不得称完整回归通过。
- 待继续：定位 R367 的记录状态/写入问题；战斗地图总览与其他道具边界人工验收尚未完成。
- 原有未跟踪奖励页素材保留，未加入本轮提交。此次仅本地提交，未推送。
# UI 改造交接（2026-11-03）

## 最新暂停点：2026-11-04 地图实现尚未提交

用户要求暂停，只记录TODO，由另一个agent推送并转另一台电脑。**先读根目录 `TODO_MAP_HANDOFF.md`**：完整列出当前文件、素材、验证时间点、接手步骤与命令。**推送已完成**：地图实现已提交为 `aa1da91` 并推到 `main`（远端此前为 b84a2ab，只有概念图），本地/远端一致、工作区干净；推送后复跑完整回归 5427 项全通过，但第三层全明的专用视觉验收与 `layer3.png` 截图仍未更新。

地图两列道具/顶部第一行控件/新地形材质/清晰桥与内缩云已做，补丁前5427项回归通过。最后新增第三层known_node全明规则及断言尚未跑；现有layer3截图仍是旧有云图，必须更新后再交付。以本节为准，后文旧状态仅历史记录。

## 最新进度：2026-11-04 概念图确认后落地

用户已要求按概念图修改战场/卡框。已替换战场素材外框、战斗内卡牌材质和姓名牌；保留现有卡图/数值/稀有度/附魔。战场格子和滚动逻辑保持。结束按钮无副文案、HP单行、无敌方手牌；上方明确“完整卡组”，右下明确“抽牌库”。真实入口验证分别打开4张构筑和1张剩余牌，详见 `art_src/2026-11-04_battle_instruments/README.md` 和对应截图。先前暂停状态已结束，以此节为准。

## 最新：2026-11-04 战斗 UI

后续微调：效果图 34×34、粗框44×44；×N/余N 移至右侧、无底色，双方共用。原点击/悬停仍按整行命中，浏览大卡角标未改。真实场景截图与验证见 `art_src/2026-11-04_effect_strip/`，复现脚本 `tools/verify_effect_strip.gd`。

用户已授权继续实施战斗 UI（覆盖此前“只记录”在战斗部分的限制）。已调整双方 HP、手牌提示、效果缩略图栏、回合横幅与三层地形。第一层桥按中列 1/3 宽裁切；第二层按纠正取消桥、改机械地板与压格界接缝；第三层甲板/云海。保留原逻辑格子、滚动、选目标高亮、效果悬停/展开/拖放。

源图、素材几何、生成提示词、真实场景截图、验证方式：`art_src/2026-11-04_battle_ui/README.md`。专用截图/槽位断言：`tools/verify_battle_style.gd`；裁切可由 `tools/prepare_battle_terrain.py` 重现。
本轮回归 engine 5298 / reward 26 / bgm 39 / smoke 64 全部通过。仍需用户视觉反馈；未逐关人工通关。旧卡图缺失仍以卡名回退；故事 X 素材仍待办，CG 页面未动。此节优先于下方历史待办状态。

## 当前任务
统一全游戏 UI。共享控件第一批已落地；接下来扩大到真实游戏场景的专用布局/材质，允许更明亮的配色。

## 已有工作
- UiTheme：共享按钮、标签、面板、表单主题；TopBar：生命/金币与可复用圆形头像。
- 暂停菜单、卡组/道具浮窗、提及提示、轻提示接入。
- reward_panel.gd：原分层素材奖励页；reward_panel_adventure_v2.gd：保留式冒险风变体，本批正式 attach 默认切到 v2（--legacy-rewards 可看原版）。
- adventure_ui_preview.tscn 与 reward_adventure_preview.tscn 是开发预览，不是正常流程页面。
- 原始素材、截图、改动前副本与生成提示词位于 art_src/2026-11-03_*。

## 验证
共享改造：test_smoke.gd 64 通过 / 0 失败；主菜单、图鉴、暂停菜单真实场景已截图。圆形头像已在开发预览验证，本批已在真实地图场景验证。
烟测会打印直接调用绘制函数的 Drawing is only allowed 诊断；title 截图退出有资源未释放提示，详见共享 UI README，尚未定位。

## 仓库边界
_backups/ 在本会话开始前就存在，不属于本轮成果；作为本机备份通过 .git/info/exclude 排除，不提交、不删除。
本批已覆盖13个现行正式场景的截图，细分分支依靠5427项自动验证，未声称逐个事件分支人工通关。不要把开发预览的通过等同于所有游戏交互已验证。

## 下一步
主场景统一已完成。后续细化需按用户反馈做小范围调整；保持现有CG事件布局；逐个特殊事件分支和非常规分辨率仍需按需人工体验，避免为统一而改写已有完成度较高的界面。

## 本批完成（共享之后的全页面统一）
共享阶段提交并推送：424b142。当前批统一正式场景、切换正式奖励入口到 v2、加入浅布面底板和林间篝火背景，删除过时一次性迁移工具。详细变更、素材提示词、截图和日志：art_src/2026-11-03_full_adventure_ui/README.md。
自动回归：5298 engine、26 reward、39 bgm、64 smoke，全部通过。
运行环境：Windows PowerShell，Python 需 `-X utf8`；Godot 路径 D:/work/card_godot_demo/Godot.exe。
当前批提交将使用说明性提交消息；完成推送后以 git log 和远端 main 哈希为准。

## 用户纠正：CG 起始事件
起始道具三选一正式路由一直为 map -> curtain（有CG），未改成 relic_pick。之前将旧 relic_pick 纳入截图展示与样式修改不当，现恢复其原始脚本；curtain 的对话框额外覆盖也已移除，只继承共用按钮新样式。后续不得拿旧页面当正式流程。

## 待办交接（2026-11-03 20:12 本机记录，均未开工）

用户口述的下一批 UI 修整，**只记录、不动手**，按下列顺序做：

### 1. 关卡提示去掉字体描边
战斗里所有居中/左上文字默认都吃自动描边：`battle_scene.gd::_auto_outline(px)`（约 8865 行）
= `clampi(int(round(px / 4.0)), 2, 5)`，由 `_draw_string_center()` / `_draw_string_nw()` 在
`outline == 0` 时自动套用（`_draw_string_box_center` 也走 `_draw_string_center`）。
「明确不描边」的既有口径（R309）是 **outline 传负数** → 函数内归 0。
做法：只在关卡提示那几处调用点传 `-1`，**不要**把 `_auto_outline` 全局改成 0 ——
卡牌名、飘字、单位徽标还靠这圈描边压在花背景上，一改全糊。

### 2. 回合切换提示要重做
现实现 `battle_scene.gd::_draw_banner()`（约 16077 行）：300×60 白底 0.72 透明矩形 + 2px 彩色描边
+ `UI_FS_HEADING` 大字，alpha 淡入 → 停留 → 上浮 18px 淡出；数据在 `_banner = {text, col, start, dur}`。
用户口径是「目前不好看」，需要重新设计（建议往新亮色 UI 靠：素材带 / 图形化 / 少描边），
不是调颜色。注意：`_banner = {}` 在十几处出图分支里被手动清场（1403 / 3043 / 3070 / 3474 /
3493 / 3518 / 3553 / 3579 / 3913 …），重构结构时别把这些清场点漏掉。

### 3. 故事界面「×」关闭按钮要素材
`story_scene.gd::_draw_detail()` 里用 `draw_string(_font_bold, …, "×")` 画（约 490~493 行），
命中区是 `_detail_close_rect()`（约 194 行）。需要一张自己的关闭按钮素材（圆形 / 盾形，
与新亮色 UI 同色系），接入后 `_detail_close_rect()` 必须仍然是唯一命中矩形，
`_draw()` 与 `_input` 两处都读它，别另起一套坐标。

## 本机未完成 / 已知问题（接手前先看）

- **战斗法力面板（R507，本机已提交 `2475e14`）**：`scripts/battle_energy_hud.gd` 把费用数字 / 蓄力层数 /
  闪躲提示从 `battle_scene.gd::_draw_cost_zone()` 抽成独立自绘 HUD，底图是
  `assets/ui/adventure_shared/battle_mana_meter.png`；`battle_scene` 只负责传
  `_roll("energy", state.energy)` 与 `engine.max_energy()`。已用 `tools/verify_battle_mana.gd`
  跑过 0 / 5 / 125 三档 + 蓄力 + 闪躲，真实战斗场景截图在 `art_src/2026-11-03_battle_mana/`
  （`mana_verify.log` = `MANA HUD PASS`，errors 日志为空）。**尚未完成的四件事**：
  1. `tools/verify_battle_mana.gd` 是独立 SceneTree 脚本，**没接进 `_verify.py`**，四套门禁跑不到它；
  2. 只有一条源码锁（X/Y 分母来源，`test_engine.gd` 的 R507 那条），没有 smoke 级断言；
  3. `README` / `玩法说明.txt` / `图片命名说明.txt` 都还没登记 `battle_mana_meter.png`；
  4. 125 是脚本里强塞的极端值，真实上限 5~7；多位数排版只在 15px 小字下压测过，不够细。
- `record_list_scene.gd` / `story_scene.gd` 剩下的硬编码色改 `UiTheme`（`PAGE_MUTED` /
  `ADVENTURE_INPUT` / `draw_panel_bg`）：功能无风险，但**没有为这两处单独补截图**。
- 老卡卡图缺失：`协同攻击`、`快速出击`、`自愈`(9102) 等，卡图区显示半透明绿占位
  （R506 出图时发现，一直没处理）。
- 烟测里的 `Drawing is only allowed` 诊断、title 截图退出时资源未释放提示 —— 上一批就留着，仍未定位。

## 2026-11-04 最新暂停点：先审完整概念图
用户要求暂停实现，先看 art_src/2026-11-04_battle_instruments/concept.png 再决定。此图为生成提案，不是实机；最新口径为HP单行、结束按钮无副文案、无敌方手牌。暂停前九宫格材质/道具三列/按钮左移的代码保存为WIP。engine/reward/bgm通过；smoke 64通过2失败（满手横向界限、按钮高度旧断言），尚未处理。详见该目录README，后续先等用户反馈。

## 2026-11-04 地图概念图（仅图稿）
沿用战斗材质生成 art_src/2026-11-04_map_concept/concept.png；核心为云雾内缩、格边连接带、清晰桥面和状态区分。地图代码未改；7×5布局保留。图中路线是示意，正式实现必须读doors，并兼顾战斗内地图总览与第三层直道。等用户图稿反馈，详细思路/提示词见同目录README与prompt.txt。

## 2026-11-05 商店恢复
第二三层改图标陈列、悬浮详情和选中环；安卓首击查看再次点击购买。实机验证尚未完成。保留其他已有修改。

## 2026-11-05 商店弹窗修正
详情统一在三排商品之后绘制；320宽、22标题/18正文，按文本高度和商品中心定位，位于图标上方并限制屏幕边界。真实shop场景截图shop_popup_2/3.png已检查；verify_shop_popup.gd运行输出SHOP POPUP PASS。其他已有修改保留，未推送。

## 2026-11-05 UI遗留逐项同步
商店选卡/触屏按钮、价格与提示、故事领取与继续按钮、Mention浅纸浮窗、战斗滚动提示、牌库徽标已同步。新增共用自绘文字按钮，按宽高缩字并保留内边距；AGENTS登记文字禁止压边纪律。选卡标题增加独立浅纸底避免背景标题干扰。
验证：_verify.py全通过（mana、engine5298、reward26、bgm39、smoke64）；verify_ui_followup.gd在1280x720及1024x768出图，检查商店及故事文字留白；sync_mention为正式场景上的组件受控展示，不等同于真实悬停流程验收。截图sync_*.png。已有战斗地图/职业选择修改及旧截图保留，不混入本提交。未推送。

## 2026-11-07 R519 宽屏适配（1280 舞台 + 背景溢出）+ 两张职业 CG 重裁

用户口径两条：「暗影刺客和机械之心CG裁剪怎么还是把上面头部裁剪掉了一部分？找到原图，尽可能裁剪不动头部。」
「目前对于不同屏幕比例适配有点差，尽可能不要因为屏幕比例宽就在右边留下大量空区域。」

**宽屏**：`aspect=expand` 会把逻辑视口拉宽成 1920×720，而坐标全是 0..1280 → UI 贴左、右侧空 640px。
做法是**舞台化**：`UiTheme.attach_stage(self)` 把场景根压成居中的 1280×720，全屏背景改
`UiTheme.bleed_rect(self)` 溢到窗口外。已接 battle / map / shop / title / gallery / class_pick /
deck_edit / record_list / story / settings / ban / relic_pick；`TopBar`（CanvasLayer autoload）
用 `stage_origin()` 自己对原点。**event 页故意不接**（R518 起已按视口自适应，底图是整屏 cover）。
细节与清单见 `UI设计规范.md` §4.50。

**CG 头部**：`CardFace.cover_region` 居中裁，屏越宽纵向越少、先削头顶 → 新增
`cover_region_top()`（顶部对齐），class_pick 的 CG 铺 bleed 时走它。
暗影刺客按原图 `(0,0,1536,864)` 重裁（上一版从 `y=80` 起裁是为了躲原图左上角的 HUD，
结果削了兜帽）；HUD 用原地重度模糊 + 抹顶边亮线解决，笑嘴从旧图羽化贴回。
脚本：`art_src/2026-11-07_职业CG裁切/tools/process_r519.py`（`--write` 才落盘，先写 `.bak_r519`）。

**验证**：`_verify.py` 全通过 —— mana / engine **5236** / reward 26 / bgm 39 / smoke 64。
出图（`tools/shoot_wide.gd`，支持 `--tag=` / `--only=` / `--cls=`）在
`art_src/2026-11-07_职业CG裁切/_review/`：`after_*` = 1920×720 舞台版、`n16_*` = 16:9 基线、
`mech_wide` / `mech16` = 机械之心头顶余量对照。

**遗留**：① 舞台化的前提是「所有界面都按 1280×720 排」，将来若新增按视口自适应的页面，
要单独确认它该不该接舞台（event 就是反例）。② 背景在宽屏下是**拉伸**铺满（沿用改前行为），
不是 cover 裁切 —— 观感上更接近原设计，但 21:9 会略微横向拉长，若日后觉得别扭再换 cover。

## 2026-11-07 R519b 顶栏通屏 + 选职业页「随机」

用户口径：「选人物界面新增一个随机。另外，顶部的工具栏还是希望等同于屏幕宽度，只是上面的元素位置调整。」

- `UiTheme.stretch_topbar(bar)`：底带铺满窗口，直接子节点里 **`Button` 且 `offset_left >= 640`** 的
  改右锚（按距设计右缘的距离换算）；左端信息与中间标题不动。已接 battle($Toolbar)、
  gallery / class_pick / deck_edit / relic_pick($TopBar)。
  ⚠️ 只认 `Button` —— 战斗顶栏的 `StatusLabel` 若跟着右锚会和血条断开。
- `DeckViewer` / `RelicViewer`（CanvasLayer）改贴**窗口**右缘：`attach()` 算 `_right_gap`，
  `_pin_to_window()` + `size_changed` 重贴。地图页右上（巧克力 / 完整卡组 / 齿轮）用
  `UiTheme.win_dx(self)` 平移，`_relayout_topright()` 负责节点重摆。
- 选职业页「随机」：头像行右端、垂直居中、整组居中（`_av_row_w()`）；只选中不开局；
  保证换人；实底纸面（CG 明暗不定，半透明底读不清）。
- 修 bug：`story` / `ban` 的「← 返回」被全局状态条整块盖住（`(14,14)` vs `(8,8) 266×52`），
  两页加进 `_is_menu_scene`。

验证：`_verify.py` 全通过（mana / engine 5236 / reward 26 / bgm 39 / smoke 64）；
1920 出图 `_review/d_*`、1280 基线 `_review/n2_*`（顶栏在 16:9 下与改前逐像素一致）。
细节见 `UI设计规范.md` §4.51。

## 2026-11-07 R519c 选职业页：头像行不再压左面板 + 「随机」升级成黑底问号方块

用户口径：「目前，选人界面人物图标会重叠在左侧详情上。另外，随机不能只做按钮，再生成一个黑底的"？"图标。」

**重叠**：R519b 加「随机」让头像行整组 348→454 宽，居中点中移 → 整组左移 53px，第一枚头像
（413..509）撞进详情面板（40..456），实测重叠 43×66。改成 `_av_row_x0()`：
在「面板右缘 + ROW_PAD」到「种子面板左缘 − ROW_PAD」这段**空档**里居中，塞不下就贴左界。
不再用 `(size.x - row_w) * 0.5` —— 那是假定左右没东西的居中。

**随机**：从 84×38 横条改成与头像**同构**的 88×88 方块（黑底问号图标 + 同尺寸名牌「随机 / 换一个」），
是头像行里的第四个选项而不是工具栏按钮。外框用黄铜色（用 `class_color(ids()[_selected])`
在未选时会越界）。

**图标**：`assets/ui/icon_random.png`（256²，透明圆角），由
`art_src/2026-11-07_职业CG裁切/tools/make_rand_icon.py` 生成：只从生成图里抠问号，
黑底 / 金边 / 圆角自己画 —— 原图的外框与右下角模型水印都不进包。
⚠️ 必须先压色阶（46/168）再 `lighter` 合成，否则原图 `~#2a2a2a` 的深灰底会在问号四周浮出矩形亮块。

验证：`_verify.py` 全通过（mana / engine 5236 / reward 26 / bgm 39 / smoke 64）；
1280×720 出图 `_review/r1_class_pick.png`、1920×720 三位职业 `_review/w0..w2_class_pick.png`。
细节见 `UI设计规范.md` §4.52。目录 `art_src/**/_review/` 已在 .gitignore 里，只提交 tools/ 与素材。

## 2026-11-07 R519d 补齐第一层六个事件背景 + EventBG 改顶部对齐

用户口径：「那么继续寻找还没有背景的事件」。

**先让它可查**：缺背景不报错，只会悄悄退回 `_add_fallback_bg()` 的程序化兜底，
所以漏图没人发现。新增 `tools/audit_event_bgs.py`（`--json` / `--strict`）：
按 `EVENT_NAMES` 逐个查 `bg_<kind>.png` / `event_<kind>.png`，并区分
「真缺」「仅插图」（gaze / lake_lady 按约定不需要整屏背景）「特殊分支」（whisper / treasure /
delivery_done / relic_chest 不在随机池里）。审计结果：24 个事件里待补 10 个。

**本轮补 6 张**（第一层 + 一二层共用，按权重）：
oblivion / smith / martial / struggle / snow_leopard / adventurer，1280×720 整屏 CG。
构图契约照旧：主体在上三分之二，下三分之一留空压暗（正文卡片从 y≈47% 开始）。
生成 1536×1024 → 居中裁 16:9（取 y=80..944，右下角水印自然被裁掉）→ 缩 1280×720。
脚本 `art_src/2026-11-07_事件背景R519d/tools/{process_r519d,shoot_r519d}.py`（`--write` 才落盘）。

**EventBG 改「顶部对齐」**（`event_scene._fit_event_bg`）：
`STRETCH_KEEP_ASPECT_COVERED` 居中裁，1920×720 下纵向切 360px（原图 1/3），
人物类背景直接切头（martial 的老人宽屏下只剩胡子）。
做法是把 TextureRect 的**框**撑到与图同比：`offset_bottom = max(0, 屏宽×0.5625 − 屏高)`，
框与图同比就不再裁切，多出的高度落到屏幕外 = 顶部对齐。1280×720 下该值为 0，
**16:9 逐像素不变**（ImageChops 差异框 None）。
连带把 `_layout_orb_layers` / `_layout_core_icon` 复现 cover 的纵向偏移同步改成 0，
否则占卜球与核心会错位。

**遗留（下一批）**：第二层还缺 `pear` / `hero` / `bluefish` / `apple_doctor` 四张。
`gaze` / `lake_lady` 有插图、按约定不需要整屏背景。
验证：`_verify.py` 全通过（mana / engine 5236 / reward 26 / bgm 39 / smoke 64）；
出图 `art_src/2026-11-07_事件背景R519d/_review/`（六张 1280、martial/struggle/divination 的 1920 版）。

## 2026-11-07 R519e 事件背景画风返工：写实厚涂 → 卡通赛璐璐

用户口径：「这些事件图的风格太写实了。注意生成时契合游戏风格，你可以参考占卜那种风格」。

**定性**：R519d 不是模型跑偏，是**提示词写的就是写实厚涂** —— 六张 raw 的文件名
`semi_realistic_painted_fantasy` 就是当初下的单。而 `art_src/2026-11-02_占卜室事件图/`
里本来就躺着 `废弃_v1_写实厚涂.png`，同一课两个月前判过死刑，只是结论没进速查表，于是又犯一次。

**参照锁定 `bg_divination.png`**：粗黑描边包住每个形体、平涂色块 + 2 级明暗（色区内无渐变）、
石块概括成方块 + 一道亮边、烟雾是一条硬边曲线、低饱和冷灰蓝 + 单一暖点。
R519d 那批反过来：无描边、厚涂渐变、照片级石木纹理、体积雾、暗黄泥浆，缩到 1280 糊成暗块。

**做法**：`image1 = bg_divination.png` + `input_fidelity: low` + 「只借画风」声明，
后面接新写的风格底（已作为 `art_src/_style_prompts.md` **§一·C「场景整屏背景」**固化）。
构图契约、水印裁切口径、`EventBG` 顶部对齐实现全部沿用 —— 那些没问题，别一起动。

**返工两张（明度没锁住）**：
- `snow_leopard` 原写「雪坡 + 淡紫黄昏」→ 发白粉彩，混在四张暗调里像贴错图。
  改 `NIGHT scene`，明写 `snow is NOT white, muted blue-grey in shadow`、
  `must NOT read as bright / pastel / washed out`，加一轮月亮当唯一亮点。
- `struggle` 原天空成了粉紫粉彩。改 `dark storm-grey, NOT pastel / pink / lavender / magenta`，
  龙改成「画面里最亮的东西」。
判据：**六张拼一张，一眼跳出来的那张就是明度没锁住**。光写 `dark` 不够，明度得单独一条显式约束。

**⚠️ 流程坑（差点误判）**：改完 `assets/ui/*.png` 直接 `godot --path . res://scenes/event.tscn`
截图，屏幕上是 `.godot/imported/` 里的旧 `.ctex` —— 第一次六张截图全是 R519d 的旧图。
换贴图后截图前必须 `godot --headless --path . --import`。
判据：`.ctex` 的 mtime 晚于 `assets/ui/` 里那张。

验证：`_verify.py` 全通过（mana PASS / engine 5236 / reward 26 / bgm 39 / smoke 64）。
验收图：`art_src/2026-11-07_事件背景R519e/_review/{r519e_sheet,ingame_sheet}.png`；
脚本 `tools/{process_r519e,shoot_r519e}.py`；提示词存档同目录 `prompts.md`。

**遗留（下一批，等确认）**：第二层还缺 `pear` / `hero` / `bluefish` / `apple_doctor` 四张，
按新的 §一·C 风格底出，别再走写实。

## 2026-11-07 R519f 构图契约修正：画面要铺满，「留空」不是「画块纯色」

用户口径：「雪豹为什么要刻意做成半张图的效果？没有必要」。

**不是模型的问题，是契约写错了。** R519d 起一直沿用这句话：

> 主体全部放上三分之二，下三分之一留空并压暗。

它有两个隐含误解，这次一起爆掉：

**①「留空」≠「不画」**
模型把「下三分之一留空压暗 / keep it clean and simple」理解成**刷一块纯色**。
`snow_leopard` 地形到中线就收边，下面整片一个色值 → 观感就是**被横切的半张图**。
改成明写「画面铺满整张、地面画到画面底边、有草/石/根/影/两级明暗，
明写 `NOT a flat single-colour fill, NOT a black bar`、`NO horizontal line where detail stops`」。
「留空」的准确含义是**不放主体**，不是**不放画面**。

**②「主体放上三分之二」对坐地/躺地题材不成立**
人物只能在中段，而中段正是卡片的位置。`martial` 的老人坐在正中，
游戏里被卡片整块盖住 —— 事件叫「武术大师」，画面里没有大师。
改成「主体摆左三分之一 / 右三分之一，或上三分之二，中间那条留空给卡片」。
卡片实际遮挡：纵向 y≈47% 往下、横向约 26%–74%。

**返工两张**：
- `snow_leopard`：前景雪堤铺满下半、跑出画面底边，加碎石与枯草，脚印延续到前景。
- `martial`：老人移到左侧约 18%、身体落在 38%–62% 高度线之间；捶裂的石头移右侧同高；
  中间只留树干与草地。中间试过「把人整体上移」那版 —— 坐地题材做不到，
  反而把天空画成橙粉落日、明度跳出整套，废掉重出。

契约已同步到 `art_src/_style_prompts.md` §一·C 与 `UI设计规范.md` §4.54
（新增「⛔ 构图契约的两处硬伤」小节，验收清单第 5/6 条改成
「卡片两侧是不是空块」「截游戏内的图看主角看不看得见」）。

追加出图 3 张（`snow_leopard` ×1、`martial` ×2，中间一版废）。
第二层 `pear` / `hero` / `bluefish` / `apple_doctor` 四张按新契约出。

## 2026-11-07 R519g 武术大师改成左右布局（不再硬调背景）

用户口径：「武术大师：人物会被选项框挡住。这样吧，这个事件也做成湖中仙女那样的左右的格式」。

**为什么不该再改背景**：R519f 已经把老人挪到左侧 18% 避开了卡片，但那是"绕着卡片摆"。
坐地的人物天生在中段，怎么调都在赌。左右布局直接换赛道：侧图独占左栏，
卡片去右栏，人物完整可见。

**落地三步**：
1. `assets/ui/side_martial.png` 742×742（与 `side_lake_lady.png` 同口径，
   `KEEP_ASPECT_COVERED` 铺满左侧全高）。
2. `event_scene.gd` 的 `SIDE_LAYOUT_KINDS` 加 `"martial"`。
3. 删 `assets/ui/bg_martial.png`（+`.import`）—— 左右布局走 `_add_fallback_bg()` 的暗紫渐变，
   不吃整屏图；留着白占 1 MB 安装包，还让人以为它是活的。

**侧图出图**：方形 1:1。第一版写成「右三分之一留白」→ 模型刷了一条**硬边纯色竖带**
（x≈72.5%），而 `_side_fade_material()` 的 alpha 从 74% 才收，正好露出一条竖缝 → 废。
改成「整张都是画出来的地面，只是越往右越安静越暗」→ 一次性过。
**「留白 / 留空 / keep it clean」这几个词在出图提示词里一律不许用**（和 R519f 同一个坑）。

接缝**不需要额外压暗**：草地轮廓自己淡出 + shader 收 alpha 就够了。试过在图里叠一道
从 52% 起的线性压暗，反而把坐在 60%~74% 的老人一起压暗 → 撤掉。

**水印是裁掉不是修补**：原图 1536×1024，水印在 x≈1400 之后；侧图要方形，
直接取左侧 `1024×1024` → 水印自然出界。脚本 `tools/process_side_martial.py`。

**审计脚本跟着改**（否则会误报「缺」）：`tools/audit_event_bgs.py` 现在**从
`event_scene.gd` 的 `SIDE_LAYOUT_KINDS` 直接读名单**（不手抄，防漂移），
左右布局的 kind 改查 `side_<kind>.png`，表格标「侧✓」。
当前结果：24 个事件 / 有背景 15 / 待补 4（pear、hero、bluefish、apple_doctor）。

验证：`_verify.py` 全通过（mana PASS / engine 5236 / reward 26 / bgm 39 / smoke 64）；
截图 `_review/martial_side.png`（1280）与 `martial_1920.png`（1920×720，事件页不接 stage，
侧图贴屏幕左缘、文字栏按文案反推）。
规范 §4.55 记录了「什么时候该换左右布局」的判定表。

## 2026-11-07 R519h 休息处换篝火 + 补 1280 截图（两处欠账一起还）

用户口径：「只看到了宽的，不宽的呢？另外休息处的图需要更换，换成正在燃烧的篝火」。

**第一处欠账是我自己的**：R519g 附的 `martial_side.png`（1280）截于 14:15，
而 `side_martial.png` 14:16 才重新落盘（撤掉右缘压暗渐变）—— 交的是**旧版截图**。
已重截。教训：**验收图的 mtime 必须晚于素材**，跟 .ctex 那条是同一类自检。

**第二处：休息处换篝火，最后走的是左右布局，不是整屏背景。**

旧 `adventure_shared/rest_clearing.png` 是黄昏黄绿林间空地（写实厚涂），
篝火埋在正文卡片正后方，游戏里只剩一缕烟 + 右侧一个茶壶。

整屏试了 **4 版全废**，失败方式比结果有用：
1. 「篝火在左三分之一」→ 中心落 25%，卡片左缘 26%，右半被切。
2. 「中心 11%、整堆不超过 22%」→ 没听，中心落 20%。
3. 位置约束提到最前 + 「bottom-left corner」→ 火焰右缘仍贴到 24.5%。
4. 换维度「整堆放上半部」→ 火被挪到正中央，只剩一点火苗在卡片上方。

**结论：别用百分比 / 方位词跟模型赌「主体必须避开某块区域」。**
它对「画面里要有一堆篝火」的服从度远高于「篝火必须待在 x<22%」。
这类需求直接换左右布局（§4.55），侧图独占左栏，一次到位。

落地：
- 新增 `assets/ui/side_rest.png` 742×742，`SIDE_LAYOUT_KINDS` 加 `"rest"`。
- 删 `assets/ui/adventure_shared/rest_clearing.png`（+`.import`）和
  `UiAssets.event_bg()` 的 rest 特判（死代码）。
- 废弃的整屏方案一并清理：`tools/process_rest.py`、`raw/rest.png`、`processed/rest_clearing.png`。

**方图水印只能修补**：`side_martial` 靠「裁左方形」让水印出界；
`side_rest` 是原生 1024×1024，水印在画面内 → `patch_wm()` 镜像条带修补。
脚本 `tools/process_side_rest.py`。

**`--rest` 演示参数（新增）**：休息处不是 event 房，地图节点 `type == "rest"`。
写成 `{"type":"event"} + pending_event="rest"` 会被 `_is_treasure()`（其余 event 子类型的
兜底分支）认领 → 截出来是宝箱。正确：`pending_node={"type":"rest"}` 且 `pending_event=""`。
顺带补 `--lake_lady` 作版式对照入口。

**审计盲区**：rest 不在事件池（`read_names()` 读 `game_layers.gd` 的事件表），
审计表格永远不含它 —— 这次被忽略就有这个原因。现在表格后单列一行
「休息处 rest（地图节点，不在事件池）」，`--strict` 也算它。

验证：`_verify.py` 全通过（mana PASS / engine 5236 / reward 26 / bgm 39 / smoke 64）。
截图 `_review/martial_side.png`（1280 重截）、`rest_after.png`（1280）、`rest_1920.png`（1920×720）。
规范新增 §4.56。

## 2026-11-07 R519i 金属龙卡图重出（不是缺图，是画风统一）

用户口径：「既然挣扎已经有图了，那么可以给金属龙也加上卡图了」。

**先澄清**：`assets/pics/9018.png` 本来就有（2026-11-01 批、manifest approved），
游戏里正常显示。它是**写实厚涂**，与 R519e 的卡通赛璐璐不符 → 本轮是**重出**。
旧图归档 `assets/pics/_legacy3d/9018__old_realistic.png`。

**两个参照各管一件事**（这个拆法以后照用）：
- 画风 → `assets/pics/9207.png`（已验收的赛璐璐卡图），作 `image1` + `input_fidelity: low`。
- 形象 → `bg_struggle.png` 里那只金属板龙，但**不把背景图当 image 喂进去**，
  改用文字写死「大块板甲 + 铆钉 / 钢银躯干 + 黄铜胸腹 / 平涂黄铜箔翼 / 三分之四展翅」。
  背景图里龙只是远景剪影，喂进去只会带偏构图。
一次过，无返工。

裁切 1024×1024 → (0,20,1024,941) → 448×403，水印随裁切出界，不用修补。
脚本 `art_src/2026-11-07_金属龙卡图R519i/tools/process_9018.py`（自动归档旧图）。
manifest 的 9018 条目已更新 ref / prompt / note。

**演示参数重名坑**：湖中仙女是 `--lakelady`（**无下划线**），且带 `deck_ids` +
`lake_victim = 4` —— 悬浮提示要有牌可锁才出得来。R519h 误加的 `--lake_lady` 是空参数，
截不出悬浮卡，已撤。截卡面用：
`--lakelady --tip 金属龙 --screenshot`。

验证：`_verify.py` 全通过；`_review/card_tip.png` 显示新图、4 费附魔、6 力 21 血、无未确认角标。

## 2026-11-09 R542 战场横幅文字自适应：先缩字号、再折行，绝不探出木牌



## 2026-11-09 拼装引擎（首批）
- 基于现有未提交的 CardData.assemble 序列化继续接入；保留该实现，新增 assemble_pool。
- 新增 assemble_rules.gd、assemble_pools.json（空正式池）、三步选卡界面及池注册/加载/预览/确认/取消接口。
- 首批 use/enter/death/upgraded/turn_end，六种动作；抽牌区分双方。复用 _on_ally_entered 共同入口并转入 _note_unit_entered。
- 配置方式见《拼装引擎接入.md》。尚不新增正式卡；其余 11 个触发时机明确拒绝。未完成选择退出后重新选择；网络对战选择流程未作实机验收。
- 验证：五套完整回归通过（engine 5405、reward 26、bgm 39、smoke 65、mana PASS）；新增专项 test_assemble.gd 通过，已纳入 _verify.py。UI 复用 PickOverlay，通过场景加载检查，未进行人工视觉验收。
- 外部内容保留：_preview/、拼装机制设计.md；测试运行可能刷新 mana_headless.log。未推送。


## 2026-11-09 拼装候选名单
- 新增《拼装可用半句名单.md》：按当前卡库和已实现动作筛选，上半句5项、下半句15项（去重8种动作）；明确独立片段提取范围，附入选卡原文。
- 不改引擎、不填正式池。已用 cards.json 核对来源 ID、名称和原文；排除不支持的目标、条件与动态参数。

## 2026-11-09 精英战斗图标强化
- 替换 assets/ui/map_icons/elite.png，保留原有切面、深棕描边、黄铜护手与绿柄，增加红色凶面盔甲及橙红碰撞标记。
- 使用内置 image_gen；提示词核心：保持原双剑图标风格，强化精英危险感，中央暗红威胁徽记、三枚碰撞尖芒、透明背景、小尺寸清晰，无文字。
- 验证：生成图视觉检查通过；node_icon 优先读取此素材，无需修改代码。未进行游戏内场景验收，未推送。
- 外部改动保留：mana_headless.log、_preview/、拼装机制设计.md。


## 2026-11-09 拼装名单口径纠正（替代前一版筛选结论）
- 用户明确：上半句允许只有时机；有时机+效果时优先带效果。不能用当前分发器动作能力排除设计素材。
- 重写《拼装可用半句名单.md》：16种纯时机、114个时机+效果片段、24个特殊事件主体片段；下半句列96个技能来源动作与74个触发卡独立动作，按来源保留重复。
- 猎犬9040、乌鸦9039、嵌合暴君8047均列入use上半句；原卡限制与附带字段分别保留。
- 已扫描cards.json的306张卡并校验全部229张入选来源ID与名称；附完整原文。文档明确当前实现状态、事件主体、动态参数与目标需求。
- 仅更新名单及交接；未修改代码或正式池。本轮文档变更不重复运行引擎测试。

## 2026-11-10 火元素头部裁剪修正
用户反馈实机头部被挡。仅重新取景 assets/pics/9236.png：原始方图缩至448宽、下移30px，输出448×403，顶部补原背景色，裁去尾焰。前后图归档 art_src/2026-11-10_火元素裁剪修正。已检查图片预览；未完成实机截图验证。其他已有修改未动。

## 2026-11-11 元素入场伤害特效与时序
新增透明岩刺/火焰贴图及逐段入场伤害队列。土元素先分配目标与伤害；火元素每段重新选择存活目标；命中时扣血与出字，次数>6加速。按用户澄清，整批伤害完成后才结算亡语；破坏表现仍逐次完成。独立验证 tools/verify_primal_fx.gd 覆盖规则、7次同目标命中、加速、致死后剩余分配先于亡语；真实battle场景截图归档。test_engine 全通过。仅单机启用延迟，联机保持现有同步路径。已有其他未提交代码/卡图修改保留，提交按本轮差异单独暂存。


## 2026-11-11 R573 事件背景收口 + 蓝色大肥鱼删除
- 用户口径：「绝赞5换1可以参考这个构图，但是要注意卡牌风格和数量，尽可能不要用这张参与图生图」／
  「蓝色大肥鱼事件删除」／「鸭梨山大，生成一张很大的梨（最好有参照物）」／「飞行器：喷气式背包」。
- 出图**一律委托 codex**（R562 管线 `art_src/2026-11-10_机械之心放量_R562/_run_batch.py`），三张全部纯文生图、
  不带 `-i`；游戏王截图只转成文字构图，不进图生图。误用内置出图的第一张废稿已弃用（raw/ 里 `_discard_imagegen_*`）。
- 画风沿用 R519e 契约（粗黑描边／平涂两级明暗／低饱和冷灰蓝 + 一处暖点／主体避开中央正文区／画面铺满整幅）。
  产物 1536×1024 → 居中裁 16:9 → 1280×720，落地 `assets/ui/bg_{hero,pear,flyer}.png`，已 `--import` 重导入。
  `hero` = 上方 5 张 + 手中 1 张、本游戏羊皮纸深蓝标题条蓝宝石卡面；`pear` = 巨梨 + 小人／小车／梨树参照物；
  `flyer` = 双喷嘴喷气背包，无桨叶无机翼无座舱。
- 游戏内截图 `art_src/2026-11-11_事件背景R573/_review/ingame_{pear,hero,flyer}.png` 三张均通过；
  `flyer` 右下少许被实心正文卡片压住，属「中央留空」契约预期，主体一眼可辨，不返工。为此补 `--flyer` 演示参数。
- 代码：bluefish 事件删除（game_layers 事件名/权重、event_scene 分支/文案/演示入口、test_engine 断言与源码锁、
  `_playthrough.gd`、`assets/ui/图片命名说明.txt`），旧存档只留 `RETIRED_EVENT_DESC` 兜底页、不发奖励。
  R512 那档「暂缓」至此全部收口；源码锁判据只禁旧实现常量/状态/演示参数，兜底页不算违规。
- 审计 `python tools/audit_event_bgs.py --strict`：24 个事件 / 已有背景 19 / **待补 0**。
- 回归 `_verify.py`：assemble 0 / engine 5475✓ 0✗ / reward 26 / bgm 39 / smoke 67-0 / mana PASS；
  userdata 先备份再逐文件 cmp 还原，`RESTORE_VERIFY OK`。
  还原判据只看「文件集合 + 内容」：`settings.cfg` 会被 Godot 退出时重写、mtime 必变，拿 mtime 当最终判据会误报。
- 环境：codex 需 Clash Verge 的 7897 代理；本轮启动 `D:\新建文件夹\clash-verge.exe` 后 `verge-mihomo.exe` 才监听 7897
  （只跑 service 不够）。预检必须真连 HTTPS 且把 HTTPError 视为链路通（Cloudflare 会因默认 UA 回 403，curl 带 UA 是 200）；
  端口可用 `CODEX_PROXY` 覆盖，`_run_codex.py` 会先预检再开工。


## 2026-11-11 R574 飞行器：巧克力不足时遇不到事件（不是遇到不能用）
- 用户口径：「飞行器逻辑有问题：是巧克力不足遇不到这个事件，而不是遇到不能用」。
- 时序要点：事件 kind 在 `RogueMap._make_cells` 生成地图时就写进格子（那时巧克力是满的），
  巧克力却随 `advance()` 一路扣 —— 所以过滤**不能挂在生成期**，必须挂在进房统一入口
  `map_scene._dispatch_node()`（正常进房 / 飞行器传送共用这一条）。
- 落地：
  ① `GameLayers.FLYER_MIN_CHOCOLATE = 2` + `event_kind_available(kind, chocolate)` 唯一判据口；
     `roll_event_kind(..., chocolate = -1)` 加可选参数（>= 0 时按判据过滤，-1 保持测试 / 工具旧行为）。
  ② `RunState.resolve_event_kind(cell)`：进房时若该格是 flyer 且巧克力 < 2 → 用分类种子派生 rng
     （`seed_of("event_alt", ...)`，不消耗 `run_rng`、保回放确定性）重摇一个当下可用的事件，
     与生成期共用 `event_kinds_used` 账本（先把 flyer 摘掉）；池空按 R374 老口径降级成一般战斗。
     只改返回副本，不污染 `map_cells`。
  ③ `map_scene._dispatch_node()` 开头调用它，排在 delivery_override 之前。
  ④ `event_scene` 拆掉 `rest_btn.disabled = RunState.chocolate < 2` 的灰按钮；
     旧存档 / 演示参数才可能遇到的「没油」态改成 `FLYER_NO_FUEL_DESC` 收尾页（单个「离开」）。
     `run_state.flyer_teleport` 只留最后一道防死局兜底。
  ⑤ 演示参数 `--flyer` 补 `RunState.chocolate = chocolate_per_layer()`（演示默认 0 会误落兜底页），
     另加 `--flyerlow` 验没油态。
- 测试 `test_engine` 新增 12 条：判据（阈值 / 边界 / 其它事件不受限）、抽取过滤（不足 400 次抽不到、
  充足能抽到）、进房替换（低 / 足两态 + 不污染本体）、分发与源码锁（_dispatch_node / run_state /
  事件页无禁用按钮 / 常量只在 GameLayers 一处）。
- 截图 `art_src/2026-11-11_飞行器入口过滤_R574/_review/{flyer_ok,flyer_low}.png`：
  正常态两个亮按钮、无「巧克力不足」文案；没油态单「离开」收尾页，两处都无灰按钮。
- 回归：assemble 0 / engine **5487✓ 0✗** / reward 26 / bgm 39 / smoke 67-0 / mana PASS；
  userdata 备份后逐文件还原 `RESTORE_VERIFY OK`。


## 2026-11-11 R575 事件在触发时才决定 + 飞行器不消耗巧克力
- 用户口径：「不。飞行器不消耗巧克力。然后事件格子在生成时只是事件格子，触发时才确定事件。」
  → 推翻 R574 的「生成期写死 kind + 进房替换」架构，也去掉「飞一次扣 1 块巧克力」。
- ① 生成期：`RogueMap._make_cells` / `reroll_as_unknown` 对 event 格只写 `event_kind: ""`，
  不预定子类型、不记 `event_kinds_used` 账本、不再池空降级；仍调用一次
  `GameLayers.roll_event_kind(layer, rng, {})` 并把结果丢弃，只为固定地图布局 / 回放的随机链（R312 口径）。
- ② 触发期：`RunState.resolve_event_kind(cell)` 重写 —— 进房统一入口 `map_scene._dispatch_node()`
  调用（正常进房 / 飞行器传送共用），按**当下的巧克力**过滤候选（`GameLayers.event_kind_available`），
  用 `seed_of("event_pick", id + layer*1000)` 派生 rng（不消耗 `run_rng`），
  与 `event_kinds_used` 账本（一局只出一次）一起落地；池空按 R374 老口径在触发时降级成一般战斗。
  结果**写回 `map_cells` 里那一格**（只决定一次，读档不重摇）；R575 之前的老档已带 kind 则原样沿用。
- ③ 飞行器：`FLYER_MIN_CHOCOLATE` 2 → **1**（不再扣巧克力，「不足」= 见底 / 入夜）；
  `flyer_teleport` cost 恒 0，删掉防死局判据 / 扣减 / `sync_fatigue`；
  事件页删掉 `FLYER_NO_FUEL_DESC` 与「没油」收尾页、按钮改「使用飞行器（飞到一个没去过的房间）」、
  正文改「不用你掏巧克力」、地图选格提示改「不消耗巧克力」；去掉 `--flyerlow` 演示与 chocolate 初始化。
- ④ 顺带修既有 UI bug：`event_scene._refresh()` 白名单漏了 `_is_flyer()`，
  把「不移动（离开）」刷成「离开（不烤肉）」；补登记并加源码锁。
- 测试：test_engine 加 helper `_r575_trigger_all()`（把生成图的事件格逐个触发，历史断言按触发期语义迁移）；
  R68 / R374 / R445 / R512 等「图上 event_kind」断言全部改到触发期；R555 传送断言改成「不扣巧克力」；
  R574 块 12 条整体重写成 R575 的 17 条（数据层 / 生成期 / 触发期 / 定型 / 池空 / 不消耗 / 源码锁）。
- 截图 `art_src/2026-11-11_事件触发时定事件_R575/_review/flyer_no_chocolate_cost.png`：
  两个亮按钮「使用飞行器（飞到一个没去过的房间）」/「不移动（离开）」，正文无消耗、无「不足」、无灰按钮。
- 回归：assemble 0 / engine **5492✓ 0✗** / reward 26 / bgm 39 / smoke 67-0 / mana PASS；
  userdata 备份后逐文件还原 `RESTORE_VERIFY OK`。
- 工程经验：①「遇不到」的门槛要从**消耗**里摘出来 —— 不消耗就没有「扣完剩 1」的依据，阈值 2 → 1。
  ② 把决定从生成期挪到触发期，历史断言别删，加一个「触发 helper」让它们按新语义继续验。
  ③ 生成期保留等量 rng 消耗，能保住地图布局与回放链，避免整张图统计类断言漂移。
  ④ 别忘扫玩家可见文案（事件页按钮 / 正文 / 地图选格提示 / 注释禁词），并逐条加源码锁。

## 2026-11-12 Title key art banner
- Goal: generate a new bright duck-village title illustration with blank parchment banner and quiet lower button area.
- Added assets/ui/title_key_art_banner_v1.png; original title_bg.png preserved; no scene integration.
- Validation: visually inspected generated art: blank banner, brass duck/gear emblem, two lower-left ducks, low-contrast center, no visible text. This is an asset review, not an in-game scene acceptance.
- Git status attempt failed: git.exe Access is denied. Existing changes could not be inventoried; no commit or push performed.
- Next: review in actual title scene if integration is requested; commit explicit asset, prompt and handoff files when Git is available.


## 2026-11-12 Duck lettering title key art
- Goal: generate a new 16:9 title illustration with four Chinese characters and ducks integrated into strokes.
- Added assets/ui/title_key_art_duck_letters_v1.png using built-in image_gen; original artwork preserved. No scene integration.
- Validation: inspected generated image visually; four title characters, integrated duck heads, feather tail, webbed foot, two lower ducks and peeking duck present. Asset-only review, not actual game scene acceptance.
- Known deviations: central distant gate remains visible in mist; bottom ducks larger than requested quarter-letter height; letter outlines touch in places. Needs refinement before strict visual acceptance.
- Git status --short failed with git.exe Access is denied. Existing external uncommitted work could not be inventoried. No commit or push performed.
- Next: refine noted deviations if needed; verify actual title scene only when integrated; commit explicit asset and handoff files when Git works.

## 2026-11-12 Wooden signs title key art
- Goal: new 16:9 title art with four separate Chinese character wooden signs and four duck interactions.
- Added assets/ui/title_key_art_wood_signs_v1.png and matching .prompt.txt using built-in image_gen. Original assets preserved; no scene integration.
- Validation: visually reviewed generated output: four separate signs, title characters, perched ducks, hanging plush and dangling duck; quiet lower center. Asset review only, no in-game acceptance.
- Known deviations: plush uses a separate nearby rope; carved lettering reads somewhat raised; extra duck costume details present. Strict refinement may be needed.
- Git status --short failed: git.exe Access is denied. External modifications could not be inventoried. No commit or push performed.
- Next: refine if requested; actual title-scene verification upon integration; commit these explicit files and HANDOFF.md when Git execution is restored.

## 2026-11-12 R604–R609 开场片头 / 定名 / 标题页 + 素材归档

- **品牌（R603）**：`GameBrand.NAME_CN = 嘎嘎乱杀` / `NAME_EN = Quackill` 为唯一口；
  `export_presets.cfg` 的 `application/product_name → Quackill`、`package/name → 嘎嘎乱杀`；
  ⚠️ `project.godot` 的 `config/name` **不动**（它决定 `user://` 存档目录）。
- **开场（R604）**：`scenes/opening.tscn` + `scripts/opening_scene.gd` + `shaders/studio_reveal.gdshader`（`progress` 勾线显现）；
  厂牌 risusumai + 徽记 `assets/ui/studio_mark.png`（512×512 透明底）；boot splash 换该图并配底色；
  `--no-opening` 可跳过；缺图直接交接（不进黑屏）。
- **标题页（R608 / R609）**：`assets/ui/title_art.png` = 9011 鸭嘴版铺满 1920×1080（字烘焙在图里，故无副标题）；
  按钮改两行 `Buttons/Row1`（开始/继续/百科/记录）+ `Buttons/Row2`（设置/鸣谢/退出），
  无存档时上排 3 个；按钮宽 220、高度自适应（**店长口径：不许改风格**），路径变 `$Buttons/Row1/StartBtn`。
- **鸣谢页（R604 / R605）**：作者署名「栗鼠大怪兽」；新增「素材说明 / 本作部分美术素材使用 AI 工具辅助生成」
  （Steam 不强制游戏内标注，这是主动披露；Steamworks 内容调查仍必须如实填预生成内容）。
- **素材归档**：`python tools/archive_pending_r595c.py` 实跑 —— 补空缺 0 / 覆盖 0 / 内容相同 115 /
  孤儿不搬 `8083.png`（卡表已无此 id，留在 `_pending`）。新增卡图与 UI 图标（`affix_*`、`relic_icon/rim_6064/6065`）一并入库。
- **包体卫生**：`generated-images/`（87MB codex 原始出图）补 `.gdignore`；
  三版候选大图 `title_key_art_*` 从 `assets/ui/` 移到 `_review/r606_keyart_candidates/`
  （`_review/` 已被 `.gdignore` + gitignore 双挡，7.9MB 无用候选不再进包）；
  `.gitignore` 增补 `/.workbuddy/`、`/generated-images/` 与根目录一次性补丁/日志模式。
- **回归**：assemble 0 / engine **5766✓** / reward 26 / bgm 39 / smoke 68 / mana PASS；
  存档目录备份后逐文件还原，`RESTORE_VERIFY OK`。

## 2026-11-12 Workshop engineer CG
- Goal: generate workshop engineer illustration using rogue CG solely as drawing-technique reference.
- Added assets/ui/workshop_engineer_cg_v1.png using built-in image_gen. No scene integration or existing asset replacement.
- Validation: visually reviewed output: black ponytail, glasses, neutral expression, light mechanic overalls, soldering pose, open construct, workshop depth and drone present. Asset-only review, not in-game verification.
- Known deviations: drone has a small cyan panel; background remains relatively sharp; pendant glow is restrained. Full six-head height cannot be verified in cropped composition.
- Git status --short failed because git.exe execution was denied. Existing external changes could not be inventoried. No commit or push performed.
- Next: review asset; if integrating, verify real scene and narrow viewport. Commit explicit new asset and HANDOFF.md when Git works.

## 2026-11-12 Mechanical engineer cel redraw
- Goal: rendering-only anime cel-shading edit of assets/ui/class_cg_mech.png.
- Added assets/ui/class_cg_mech_cel_v1.png using built-in image_gen; reference preserved, no scene integration.
- Prompt: preserve exact reference framing, identity, pose, objects and palette; thin black outlines, flat base colours and two hard-edged shadow steps; no gradients, bloom, blur, textures or light spill. Reference arm placement takes precedence over prose description.
- Validation: visually inspected generated image; hard cel shadows and crisp outlines present. Fine mechanical geometry, face details and some colours differ; not pixel-identical preservation. Asset review only, no game-scene acceptance.
- Git status --short failed: git.exe execution denied. External changes could not be inventoried. No commit or push performed.
- Next: review fidelity before integration; commit explicit new asset and this handoff addition when Git access is restored.

## 2026-11-12 R624 同一张卡一回合只减一次费 / 复制品不继承附魔
- 店长口径两条：①**同一张卡的减费一个回合不能生效两次**；②**复制卡的事件 / 遗物不能复制卡上的附魔**。
- ① 唯一判据 `GameEngine._turn_discount_taken(card)`：两张**回合级**减费表（`turn_card_discount` / `hand_cost_turn`）任一已有正数 → 本回合不再减（负数 = 涨价，不占额度）。接入三处：`_discount_hand_skills`（影魔 8007 / 组合 `hand_skill_discount`）、`_discount_random_hand`（雪豹 8081 / 组合 `hand_discount`，候选池直接排除已减过的卡）、`_spell_play_tick` 的魔像术 9079。永久减费（`card_discount`：陨石术 9077 / 灵魂收割者）与「新入手 / 刚变化出来」的卡（机械臂 6065 / 随心组装 9144 / 森林的朋友们 9183 / 取牌）不在此列 —— 后者天然是新实例。
- ② 新增 `RunState.strip_enchant(card)`：只认 `c.enchant`，按 `enchant_mod()` 反算把 cost / power / health 减回去、erase 附魔 affix、删掉「【附魔】…」标注、清 `enchant` + `enchant_label`。接入 `_spawn_self_clone`（野兔 9032）与 `_duplicate_spell`（复制术 9165，注意放在 `affixes` 复制**之后**，否则又把附魔 affix 抄回来；力量基数改成 `copy.power + p.upgrade_atk`）。本局永久成长 `card_growth` **不属于附魔**，照旧跟着卡种走。
- 卡组级复制（鸭血 6024 `duplicate_deck_cards`）本来就走 `deck_mods.append({})`，实测复制品 cost 回原价、`enchant` 为空；这次补了回归锁。事件侧没有「复制卡」入口（鸭鸭工匠 = 变形、五换一 = 删 5 加 1、遗忘之泉 = 删）。
- 文案：9079 魔像术「每使用一张技能卡…-1」→「每回合第一次使用技能卡时…-1」（机制改了文案必须同步）。8007 影魔 / 8081 雪豹保留原文（通用规则不重复写进卡面）。
- 回归：新增 9 条断言（两张影魔只减一次 / 跨 `hand_cost_turn` 不叠 / 野兔复制品 / 复制术复制品 / 鸭血 deck_mods / 2 条源码锁），魔像术原「累加」断言改成「仍 3 费」。六套全绿：assemble 0 / engine **5796✓** 0✗ / reward 26 / bgm 39 / smoke 68 / mana PASS；userdata 备份后逐文件还原 `RESTORE_VERIFY OK`。


## 2026-11-13 R646 元素入场逐段发射间隔压到 70ms（停留不动）
- 店长口径三段演进：「土元素的动画有点慢，播放间隙调为 30ms」→（追问后澄清）「不减少停留，而是下一段更快发射」→「30ms 太短，改成 70ms」。
- **病灶不是某个时长太大，而是架构串行**：`_start_primal_hit()` 靠「上一段 `primal_end` 播完 + `anim_busy` 落回 false」才起下一段，`_primal_fx` 与 `primal_active` 都是**单槽**。土元素 X=3 时每段 340 飞行 + 520 爆发 = 860ms，整批约 2.6s。
- **改法（发射节奏与单段时长脱钩）**：
  ① 引擎 `primal_active` 由 `Dictionary` 改 **FIFO `Array`**，`next_primal_hit()` 取消「active 非空就返回空」的幂等保护（改为出队即入 active），`resolve_primal_hit()` 改 `pop_front()`。同批 `count` 相同 → travel 相同 → 落地顺序 = 发射顺序，FIFO 拿到的正是此刻落地那段。
  ② 新增 `can_launch_primal_next()` 安全阀：`primal_active` 里只要有 `random` 段（火元素**发射那一刻才挑存活敌人**）就不许抢跑，否则会选到即将被打死的目标、打在尸体上；土元素目标在 `_earth_primal_enter` 里一次分配完，可以连射。**这条是火元素没有被连射改坏的唯一原因。**
  ③ 表现层 `_primal_fx` 单字典改 **数组**，每段自带 `id / start / land / end`；`_delayed` 的 `primal_land` / `primal_end` 带 `id`，`_primal_seg(id)` 按序号认领。爆发淡出的时间分母改 `end - land`（跨批 count 不同时各段时长不一致，别再用全局 `_primal_hit_ms` 当分母）。
  ④ `_process` 驱动：首段仍等 `anim_busy` 清场，这批一开跑就只看 `PRIMAL_LAUNCH_GAP_MS`。⚠️ **原来那句 `if not anim_busy` 在连射时永远等不到** —— `_primal_fx` / `_delayed` 非空本身就把 busy 顶成 true。
- 常量 `PRIMAL_LAUNCH_GAP_MS := 70`（`battle_scene` 常量区，紧挨 `FX_MULTI_HIT_GAP_MS`）。数值演进 30 → 70：30ms 时两段几乎同帧、岩刺扩散糊成一片。
- **验证**：`tools/verify_primal_fx.gd` 补断言「土元素两段发射间隔 70~130ms」（帧对齐会落在 70~120）；规则 / 火元素 7 段 / 土元素致死+亡语三条序列全 PASS。
- **回归**：assemble 0 / mana PASS / engine **5838✓** 0✗ / reward 26✓ / bgm 39✓ / smoke 69✓。注：5838 含并行线 R645 的 11 项，本线没动 `test_engine.gd`。
- **提交卫生**：`battle_scene.gd` 与 `game_engine.gd` 里混着并行线未提交的 **R645 龙息多段**改动（`FX_SEG_HIT_GAP_MS` / `fi_seg` / `_hit_unit(seg)`），按纪律走**干净 HEAD + index-only**（`hash-object` + `update-index --cacheinfo`），提交里 0 处 R645。
- **编号**：R642 已被并行线占用（图鉴「见过才解锁」`93fe1635`），R643 稀有度缎带 / R644 老虎卡图 / R645 龙息在用，本轮让到 **R646**。

## 2026-11-13 R648 多段伤害逐段补漏 + 机械之心 CG 归档
- **代码**（`battle_scene.gd` / `game_engine.gd`）：R645 定的「多段伤害必须带 seg」有几处没接上，表现为一次连打只飘最后一个数字。
  ① `_meteor_shower` 逐颗 `_hit_unit(..., -1, i)` 带上第 i 颗的 `seg`（以前只有 `seq`，同格命中被去重）；
  ② `_on_engine_action` 去重判据改 `if not fi_owned or fi_seg >= 0`，且只有第 0 段 `_fx_claim()`，后续段跟着它演；
  ③ `_delayed` 的 `fx_hit` 数据带 `seg`；④ `_tick_anims` 的 busy 判据补 `_breaths`（`_breaths` 按 `start+dur` 自然过期，不会永久阻塞）；
  ⑤ `_draw_flames` 真正应用 `ftint`（R645 取了 tint 仍画白色 → 紫龙焰是橙的）；⑥ `--r645breath` 截图档位直连 `_dragon_breath_spell`，不走 `use_spell()`（出图帧上回合状态未就绪会静默拒绝，首版空跑两次）。
- **美术归档**：并行线的「机械之心 CG 画风统一」产物落地 —— `assets/ui/class_cg_mech.png` 换成 landed 版（1280x720，尺寸不变，4 的倍数，Android VRAM 压缩无风险）；新增两张**尚未接入场景**的候选 `class_cg_mech_cel_v1.png`（硬边赛璐璐重绘）/ `workshop_engineer_cg_v1.png`（工坊工程师），均为 1672x941。HANDOFF 里另两条英文记录由该线写入，原样保留。
- **杂项**：`tools/probe_r633_ban.gd` / `probe_r633_save.gd`（r633 期探针）补入库；`art_src` 两张回归产物（`fire_live.png` 重存、`mana_headless.log` 去掉 exit 泄漏警告）刷新。
- **回归**：assemble 0 / mana PASS / engine **5843✓** 0✗ / reward 26✓ / bgm 39✓ / smoke 69-0。存档目录 `_bk_r648_userdata` 备份后逐文件还原。
- **出包**：测试版（非 release）—— Windows 单文件 exe（`_release.py`）+ Android APK（`release/build_apk.sh`）。

## 2026-11-13 R650 角色选择面板：难度档位下方的「数值摘要」整行删除
- **口径（用户）**：「选择难度 11 时，下方没有把难度 11 的文本追加上去。为了以后考虑，不如干脆把下方完整文本删掉吧」→ 澄清一句后定为「只删掉更下面的数值摘要」：档位下方那句 debuff 文本**保留**，删的是它下面那行「初始金钱 … · 巧克力 … · 敌血 …」。
- **11 档为什么只有一行**：R224 起 `difficulty_note()` 只返回**当前档新增**这一条，不再把 1..当前档拼起来；11 档新增 = 「第三层上锁，获取三个信物以解锁第三层」（R731 补的后半句），屏幕上仍是一行 —— 不是漏追加。截图档 `-- --screenshot --diff 11` + `--diff 0` 各拍一张复核过（11 = 「11 上锁 / 第三层上锁」橙色档位框；0 = 「0 轻松 / 无」）。
- **改动**（`scripts/class_pick_scene.gd`）：`_draw_difficulty_block()` 删掉 `difficulty_summary()` 的绘制循环；连带删除只服务它的 `_summary_rect()` 与 `SUM_LINES` / `SUM_LH` 常量（避免留死代码）。`RunState.difficulty_summary()` **保留** —— 回归仍在断言它的取值，将来想查数值也还有唯一口。区块现在 = 难度档位行 + 当前档文本 + 确认进入，文本底到确认钮之间留 34px 呼吸。
- **测试**（`scripts/test_engine.gd`，+1 条源码锁）：`_summary_rect` 不得复活、`_wrap_text(RunState.difficulty_summary()` 不得出现在 `class_pick_scene.gd`、当前档文本绘制必须在位。判据刻意收窄到「绘制调用」而不是函数名 —— 首版按 `RunState.difficulty_summary` 判 0 次出现，被同文件注释里的字面误伤，engine 当场红 1 条。
- **回归**：assemble 0 / mana PASS / engine **5844✓** 0✗（5838 基线 + 本轮 1 条 + 并行线）+ reward 26✓ / bgm 39✓ / smoke 69✓；存档备份 `E:\tmp650_userdata_bk` → `RESTORE_VERIFY OK`（71 项）。驱动脚本 `tools/_run_r650_verify.py` 一并入库。

## 2026-11-13 R655 ESC 菜单「音效开关」→「设置」（设置页浮层，回来还是这一局）
- **口径（用户）**：「esc 菜单里，把音效开关按钮改成设置按钮，直接进入设置界面，并且确保这个方式进入可以通过按钮正确返回战斗。」
- **为什么不能切场景**：`SceneFx.goto(settings)` 会把战斗场景整个换掉 —— 棋盘 / 手牌 / 引擎实例都在场景里，回来就是重开一局。所以设置页走**浮层**：`settings_scene.open_overlay(host)` 把设置页实例挂到宿主的 `CanvasLayer(layer=28)` 上，盖住战场并 `paused = true`；左上角「← 返回战斗」和 Esc 都只关浮层，宿主原封不动（已实测：`_settings_overlay` 打开后 `paused=true`、关掉 `paused=false`、`engine` 实例不变）。
- **浮层模式的四处岔口**（`_overlay` 开关）：① `process_mode = ALWAYS`（场景树暂停时只有它能收点击 / Esc）；② **不动 BGM**（背后那局还在，切成标题曲像已经回标题页了）；③ **不挂自己的 ESC 菜单**（两层菜单抢 Esc，且「返回标题」宿主菜单里本来就有）；④ **不接 `--screenshot` 钩子** —— 这条是踩出来的：设置页那个 0.6s 后 `quit()` 的截图钩子一进树就把进程掐了，拍出来的是上一张旧图，排查了半小时才定位。
- **暂停归属**：浮层只还自己开的暂停（`_overlay_paused`），`_exit_tree` 兜底 —— 与 `UiMenu` 同一条纪律（忘了还就是整局假死）。
- **战斗侧**：`_menu_items()` 换成「设置 / 返回标题」；`_open_settings()` **`call_deferred` 一帧**再开浮层 —— 菜单项回调之后 UiMenu 还会 `close()` → `_release_pause()` 把暂停还回去，当场开会被紧跟着解冻（`_open_level_menu` 同一口径）。顺带删掉只剩一处调用的 `_toggle_sound()`。
- **测试**：smoke 新增 `_check_settings_overlay()`（浮层挂宿主下 + 打开暂停 + 引擎实例不变 + 关掉恢复暂停）；engine 新增 2 条源码锁（战斗菜单是「设置」且不含音效开关、设置页 open/close/ALWAYS/标题页旧路都在）。⚠️ 源码锁又踩了同一个坑：判「某字面 0 次出现」时被**自己写的注释**撞（注释里写了「音效：开/关」）—— 判 0 出现的锁，锚点就别在注释里复述那个字面。
- **回归**：assemble 0 / mana PASS / engine **5839✓ 0✗** / reward 26 / bgm 39 / smoke 69-0；存档备份 `E:\tmp651_userdata_bk` → `RESTORE_VERIFY OK`。
  ⚠️ 计数口径：同环境用 `git show HEAD:scripts/test_engine.gd` 单跑得 **5837**，本轮 5839 = 恰好 +2 条新断言（R650 记的 5844 是当时档案 / 解锁状态带出来的浮动数，别拿它当基线）。
- **出图**：`tools/_shot_r651_settings.gd`（探针，SceneTree 自己数帧，避开「浮层暂停 → 战斗帧数走不到截图帧」的死结）→ `_shot_r651_overlay.png`；菜单那张走 `--menu` + `--shotframe`。

## 2026-11-13 R657 Esc 菜单按钮整列同号字（主按钮 24 → 20）
- **口径（用户）**：「很奇怪，字体大小是不一致吗？」→ 追问后确认指 **Esc 菜单那三个按钮**：`返回战斗` 比 `设置` / `返回标题` 大一圈。
- **根因（不是手误，是全局规则）**：`UiTheme.apply_button()` 里 `FS_HEADING(24) + bold` 给 primary、`FS_SUBHEAD(20) + regular` 给次按钮；`_fit_action_button()` 里同样一行 `FS_HEADING if primary else FS_SUBHEAD`。菜单三项都是 286×46，尺寸一致 → 差异**纯粹来自「是不是主按钮」**。
- **改法**：`apply_button(btn, primary, _on_dark, fs_override := 0)` 新增第 4 参，>0 时写进 button meta 并强制该字号；`_fit_action_button()` 读 meta 优先，且**指定过字号的按钮不吃 compact 分档**（否则同尺寸两个按钮又会因 primary 一个 24 一个 20）。`ui_menu._rebuild()` 统一传 `FS_SUBHEAD` → 整列 20 号，主按钮只靠**深绿底 + 粗体**分层次。
- **影响面**：只有 `UiMenu`（9 个界面的 ESC 菜单）。标题页开始按钮 / 结算重启 / 胜利 / 卡组编辑确认都是各自的**单主按钮**，身边没有次按钮可比，仍 24，不动。
- **测试**：`test_smoke._check_menu` +1 条 —— 菜单容器里所有 `Button` 的 `font_size` 必须一致（凑不到 2 个视为拿错容器）。
- **回归**：assemble 0✗ / smoke **69✓ 0✗**；存档 `E:\tmp657_userdata_bk` → `RESTORE_VERIFY OK`（69 项）。
  ⚠️ 本轮**只跑这两套**：并行会话正在改 R656（`battle_scene` / `card_face` / `card_info_boxes` / `test_engine` 在工作区里都是脏的），跑全六套既会跟它抢 `_e.txt` 等中间文件，也会把它的半成品算进我的基线 —— engine / reward / bgm / mana 按「未触及」处理。驱动脚本 `tools/_run_r657_verify.py`。
- **编号**：开工时 HEAD = R655，并行线已占 R656（工作区有 `tools/_run_r656_verify.py`、`_shot_r656_slots.gd`）→ 本轮让到 **R657**。
- **出图**：`battle.tscn -- --screenshot --level 0 --menu --shotframe 120`；改前 `_shot_r651_menu.png`、改后 `_shot_r657_menu20.png`，并排对比 `_z_cmp_menu.png`（三个按钮现在等高）。
- **顺带发现（未改，待定）**：设置页种子框里「随机种子」是 FS_BODY(16)、「下一局种子」是 FS_LABEL(14)，同一框内同级标题差一号，像手误；店长没点名，先记着。

## 2026-11-13 R660 / R660c 语言切换（设置分页 + 正式版首次选择）
- **入口**：设置页「语言」页签里的内嵌列表（R660c 改掉了原先右上角下拉）；正式版第一次启动（片头之后、首页之前）进 `scenes/language_pick.tscn`。测试版不弹，老玩家（有 profile / 存档 / 对战记录）视为已选择，不打断；`--force-language-pick` 可强制出图。
- **可扩展**：`scripts/l10n.gd` 的 `LANGUAGES` 是唯一注册表（当前 zh / en / ja），列表行由 `scripts/language_menu.gd` 绘制；3 项目前刚好排满，超过可视行数自动出现滚动条，支持滚轮 / ↑↓ / 拖动。新增语言只加注册表 + 文案，不改两个入口。
- **UI**：设置页按类分页 —— 音频 / 画面 / 语言 / 对局四个页签（R660d 起是一条**贴紧等分的整栏**，总宽 = 下方框体 ROW_W，零间隙，整条只画一圈外框），每页只摊本类的东西；语言列表内嵌在语言页，种子输入框只在「对局」页显示；画面页顺手把早就存在 `GameSettings.foe_speed` 的「敌人行动速度」搬了上来（和战斗里那颗按钮同一份设置）。首次选择页用一只木牌标题 + 纸卡列表 + 主按钮。背景 `assets/ui/language_bg.png`（1920×1080）由 codex 纯文生图，无文字 / UI；源图与 prompt 在 `art_src/2026-11-13_语言选择_R660/`。
- **文案范围**：本批只翻界面骨架（标题页按钮、设置页、语言选择页、页脚）。卡牌 / 道具 / 事件正文仍由并行 i18n 流水线处理，本批**没动** `i18n/cards_*`、`noncard_*` 或 `battle_scene.gd`。
- **品牌名取值**：非中文标题走 `GameBrand.title_text_localized()`，英文名只在这个函数里读。`title_scene.gd` 直接引用 `NAME_EN` 会踩 R607 源码锁（`test_assemble` 用 `find("NAME_EN") < 0` 硬拦，本轮踩过一次，报 `Combination tests failures: 1`）。
- **验证**：`python _verify.py` 全绿（assemble 0 失败 / mana PASS / engine 5930✓ 0✗ / reward 26 / bgm 39 / smoke 70）；`test_engine` 有 R660 落盘 / 回退 / 路由 / 12 项滚动 9 条用例；截图 `screenshot_language.png`、`screenshot_settings.png` 及英文 / 日文首页、设置页各一张；`smoke` 新增 R660c 结构用例（4 页签 / 列表与输入框按页显隐）。开发口：`--lang=en`、`--force-language-pick`、`--screenshot --tab=audio|display|language|run`（`--lang-menu` 仍等同 language）。

## 2026-11-14 R691 水元素改抓漩涡（漩涡 0 费）；生命循环 2 费
- **水元素 9068**：删掉「从卡组取一张效果卡加入手卡、费用 -2」，改为「使用时，将一张『漩涡』加入手卡」。引擎唯一实现口 `_water_element_fetch()`：**不查卡组**（漩涡 9186 是 locked 剧情卡，牌库里本来就没有它），按卡库造独立副本（`own_copy`）后走 `_grant_to_hand()`，手牌满仍改投弃牌区；界面提示 action 换成 `water_element`。旧 `_demon_fetch()` 保留 —— 拼装动作 `add_effect_from_deck` 还在白名单里，暂时没有卡用它。
- **漩涡 9186**：3 费 → **0 费**。店长原话「费用变为 0」按**被拿到的那张漩涡**算：水元素自带「每有一张效果卡费用 -1」，若把本体改成 0 费，这条 trait 就成了摆设，所以 6 费本体不动。
- **生命循环 9150**：1 费 → **2 费**（R689 已是「己方全体」，本轮只调费）。
- **拼装**：水元素下半首动作 `add_effect_from_deck` → `add_card`（card_id 9186）；`test_assemble` 期待值同步。`add_effect_from_deck` 的校验与文案实现保留（它仍是合法素材）。
- **三语**：ja「使用時、「渦」1枚を手札に加える。」/ en add a "Vortex" to your Hand / es añade un «Vórtice» a la mano（英文引号走 json 转义，R688 那个非法 JSON 的坑不再犯）。
- **文档**：`拼装可用半句名单.md` 水元素三处文案 + 状态列（待扩展 → 基础片段可表达）。
- **回归**：engine 5947✓ 0✗（水元素用例改写为「抓漩涡 / 卡组不动 / 独立副本」+ 漩涡 0 费 + 生命循环 2 费）/ reward 26 / bgm 39 / traps 44 / trapinput 36 / smoke 72 / assemble·mana PASS；i18n 四组校验全绿（西语 22063 项）；`RESTORE_VERIFY OK`（12/12）。
- **编号**：R690 已被并行美术线的 `art_src/2026-11-14_缺图收口_R690` 占用，本轮记为 R691。

## 2026-11-14 R692b 护甲数值上卡面：生命徽章正上方一颗护甲徽章 + 真值数字
- **来由**：R613b 取缔卡面文字徽标条之后，护甲只在左侧信息栏与悬停提示里能看到 —— 卡面上完全看不出「还剩几点」。可它决定「这一下打不打得穿」，是纯决策数值，必须常驻可见。
- **图标**：委托 codex 图生图（参考 `affix_shield.png`，只借画风：深色圆盘 + 细亮描边 + 单色符号 + 硬描边高光）→ `assets/ui/affix_armor.png`，128² 画布、内容缩到 124² 居中留 2px，与现有 `affix_*` 同一构图口径。中间那版薄荷绿叠盾 `affix_armor_mint_v1.png`（内置 imagegen 出的）**未采用、未入库** —— 当时那条 handoff 记录卡在「git access denied」没能提交，最终只留 codex 这张；`.godot/imported/` 里可能还留着它的导入缓存，属正常残留。
- **位置**：生命徽章**正上方**、与它同一条竖线，竖着读就是「甲 / 血」；不吃底部那一排的固定坐标（力 程 速 生 是玩家的肌肉记忆）。
- **数字**：**不截断**的真值角标挂在图标右上角（右下角会压到下面的生命徽章）。`count` 的「9+」是沉睡 / 倒数的口径，护甲 10 / 20 被截成 9+ 就是在说错话。
- **缺图回退**：语义色圆底 + 矢量盾（`CardInfoBoxes.draw_glyph` 新增 `"armor"`），素材没导入时照常可读。
- **提交卫生**：`battle_scene.gd` 只暂存本轮三个 hunk，并行线的 `_say` 分支留在工作树；`22688d5` 把验收脚本输出名 / 日志前缀统一到 `r692b_`。
- **编号**：并行线已占 R692（鸭妈妈 9250 / 小鸭 9251 / 幽深回响 6→8），本轮记为 R692b。

## 2026-11-14 R693 地图：左上 / 右上都是大宝箱 + 商店开局随机标记
- **用户口径**：1、2 层地图的左上、右上两个角都改成大宝箱；商店改成开局随机标记一处。
- **生成**（`rogue_map.gd`）：`BIGCHEST_POS` 从 `[(0,0)]` 恢复成 `[(0,0),(6,0)]`，R243~R692 的「右上角固定商店」就此结束，**`SHOP_POS` 常量删除**（位置每张图现摇，再钉一个坐标就等于退回 R243）。`_make_cells` 开头新增随机标记：从起点 BFS 出发、距离 ≤ `MAX_STEPS`(12)、不压起点 / 两个大宝箱、不与起点相邻的格里抽一格。
- **代价（要记住）**：这一抽消耗一次 rng → **每个种子生成出来的图都与 R692 之前不同**，这是「位置随机」的必然；同种子仍完全确定，回放不受影响。
- **存档**：`cell.shop_mark` 随 `map_cells` 一起进快照，读档后 `is_fixed_shop()` 认得出同一格；`is_fixed_open()` 也改按 cell 判（水晶骰子重摇 / 笔记改宝箱 / 燧石改篝火照旧绕开这间）。新增 `RunState.ensure_shop_mark()` 给 R243~R692 的老档补标记（优先认右上角，其次第一间 shop，都没有就不凭空造），在 `apply()` 里 **`reveal_known()` 之前**调用 —— 那一步靠 `is_landmark_node()` 恢复视野，晚一步商店就被算进迷雾。
- **测试**：`test_engine` 的 R243 固定格断言 → R693（两角都是 bigchest），新增「恰好一间 shop_mark / 可见 / 不压起点与宝箱」4 条，60 张统计 bigchest 60 → 120；`test_smoke` 改按 `shop_mark` 断言恰好一间；新增 `tools/_t_r693_mark.gd`（两层各 200 张生成 + 存读档往返 + 老档迁移，22 条全过）。
- **截图**：`_shots/r693_map.png`（第一层）、`_shots/r693_map_layer2.png`（第二层）。

## 2026-11-14 R692 飓风咆哮 / 幽深回响 / 鸭蛋 / 鸭妈妈 + 小鸭 / 卡面文案清理
- **飓风咆哮 9063**：去掉「每回合前 X 次」门槛 → 每次使用效果卡都触发；叠加改成打 X 下（X = 效果区张数），每下各自重挑目标；`_roar_fires` 退役，和风守护仍用它那套 `_space_fires`。
- **幽深回响 9002**：伤害 6 → 8（value 与卡面同步）。
- **鸭蛋 9022**：孵化从「回合结束」搬到「我方回合开始」，排在 `reset_units` 之前 → 刚孵出的宠物鸭当回合就能行动；遗物生蛋鸭 6018 的描述同源更新。
- **新增 9250 鸭妈妈**（森林精魄 · 4 费稀有盟友 3/15/程1/速1）：使用时同一行左右各召唤一只小鸭，越界 / 占用那侧直接跳过不替补（卡面「如果可能」）。
- **新增 9251 小鸭**（1/1 程1 速1 · rarity 5 token · 次元）：入场时随机使手卡一张效果卡 -1 费，走 `state.hand_cost_delta`，离手恢复原价。
- **文案清理**：删除「由 XXX…」来源句与「字段「次元」：…」说明（字段由卡面 glyph + 悬停承载），破绽 9154 保留「本场对战不再出现」这半句；覆盖 46 张中文卡 + 三语同步。
- **反转旧锁**：R239 / R240 / R410 / R411「卡面必须写明次元后果」→ 改为「不许写」。
- **计数**：图鉴 317 → 319、玩家 242 → 244、奖励池 200 → 201、森林精魄 76 → 78。

## 2026-11-14 R690 缺图收口 4 张 +「陷阱」改名「工具」+ 新增小血瓶 / 法力药剂 + 工具三语
- **卡图**：9248 种子 / 9249 被眷顾者 / 9250 鸭妈妈 / 9251 小鸭 由 codex 出图（一次过、零重试），`cardart.py approve` 逐张转正 → `_art_index.py` **319/319，待做 0**（项目首次卡图 100%）。源图、prompt 与验收页在 `art_src/2026-11-14_缺图收口_R690/`。开工时缺图只剩 2 张，出图那十分钟里玩法线把 9250 / 9251 写进 `cards.json`，一并收口。
- **改名**：玩家可见文案「陷阱」→「工具」共 9 处（战斗 5 / 商店 3 / 地图栏头），另加数据描述里的「随后陷阱消失」→「用掉后从工具栏移除」。**内部 `trap` / `TrapData` / `trap_fields` / 7001 号段一个字没动**；具体道具仍叫「冰冻陷阱」「穿刺陷阱」。注释里的「陷阱」是内部实现叙述，保留。
- **新工具**：7005 小血瓶（`heal_pct` 20 / 50 金）、7006 法力药剂（`energy` 2 / 35 金）。`TrapData` 加 `heal_pct` / `energy` + `is_usable()`，判据只看数据（不靠 id 硬编码）；引擎 `use_tool()`：回血走 `_op_heal`、回费直接 `state.energy +=`，发出 `tool_used`；界面「使用型轻点即用、拒绝进入拖放」，放置型四条不变。
- **图标**：codex 出同族药瓶 `assets/ui/trap_icon_7005.png` / `7006.png`（与 7003 毒瓶同瓶型，只换液体色与中央标记：红十字 / 蓝菱形），补 `.import` 才能打包。第一版只有引擎的程序化兜底，截图放大一看跟隔壁有素材的四个陷阱完全不是一族，才补的图。
- **描述写清发动方式（本轮重点）**：`traps.json` 六条全部重写 —— 放置型「**拖到战场空格上放置**。敌人踩到时造成 N 点伤害…」，使用型「**轻点即可使用，无需拖到战场格子上**。立即回复…」。玩家能读到操作方式的入口只有这条 desc（商店悬浮折行面板 + 战斗里轻点工具栏），而顶栏那句只有 180px、超长会先缩字号再省略**尾部** —— 所以把操作方式放在句首，缩了也一定先读到。
- **三语**：新建 `i18n/traps_en.json` / `traps_ja.json`，重写 `traps_es.json`。此前只有 es 有文件，**英文 / 日文玩家看到的工具名与说明全是中文原文**（缺条目回退调用方中文），这是本轮真正补上的洞。术语按 `glossary.json`：Freeze / 氷結、Root / 移動不可、Poisoned / 毒、Poison Mire / 毒沼 / Ciénaga Venenosa、Health / HP / vida、Cost / コスト；「用掉」译 used up / 消費される / se consume，**刻意避开机制「消失」（Banish / 消滅）**。`glossary.json` 的 mechanics 新增「工具 / Tool / ツール / Herramienta」词条。注意 `glossary_es.json` 是「traits 短词」的自动推导表，`validate_spanish.py` 要求集合精确相等，**不许手工加词**（加过，被拦了）。
- **顺手修**：`cards_es.json` 五张卡（9012 鸭子队长 / 9031 白狼 / 9080 魔像 / 9134 钢铁要塞 / 9245 迅捷构状体）中文 `effect_text` 为空、西语却多写一句（双动 / 嘲讽），卡面会「徽章 + 正文」重复两遍 → 清空。
- **商店保底复核**：`SHOP_MIN` / `SHOP_MAX` 早已是 2（R369 定案），加上固定那间，每层至少 3 间，**无需改**，`test_engine` 的 R369 段一直钉着。
- **回归**：assemble 0 / mana PASS / engine **5963✓** / reward 26 / bgm 39 / traps **56✓**（新增「六件工具都写明发动方式」与使用型结算 9 条）/ trapinput 36 / smoke **72✓**；`test_i18n` **35✓**（新增工具三语 5 条：条目齐全 / 无中文残留（**日文查假名**，不能查汉字）/ 操作口径 / 桥路逐语言非回退）；`validate_spanish.py` 22073 项 OK、`validate_glossary.py` OK。
- **踩过的坑**：`test_i18n` 切语言会写 `profile.json` → 跑之前务必备份 `app_userdata/卡牌肉鸽` 并断言含 `profile.json` + `run_save.sav`，跑完逐文件还原、`RESTORE_VERIFY OK`。
## 2026-11-14 R694 任何战斗 10% 概率掉落工具（带工具自己的图标）
- **用户口径**：任何战斗都有 10% 概率掉落工具，用对应（那件工具的）图标显示。
- **判定位置**：`battle_scene` 的胜利结算里、`offer_relic_drop` 之后 —— `RunState.roll_battle_tool_drop()`。
  **不收 node_type**：普通 / 精英 / Boss / 事件里的遭遇战走的是同一个调用点，不存在「某类战斗漏掉」。
- **随机流（关键）**：走 `seed_of("tool_drop", tool_roll_seq)` 的**派生流**，**不碰 `run_rng`**（R312 口径）。
  战斗结算里多抽一个 `run_rng` 会把同一 seed 下后续的道具 / 关卡整体推歪。
  `tool_roll_seq` = 本局第几次战斗结算，**随存档走**（`run_save` 新键，老档缺键 → 0），
  每场结算 +1（与「摇没摇中」「有没有空位」无关），所以同一条种子不会被摇第二遍。
  五个种子各 1000 场的实测掉率：106 / 99 / 120 / 99 / 89（‰，即 8.9%~12.0%），无偏。
- **满栏不掉**：`trap_free_slots() <= 0` 直接返回 -1 —— 掉了也装不进 3 格工具栏，
  塞进奖励队列只会变成一条「领不了、又卡着不让走」的待办。
- **队列口径**：与道具掉同一套「先看后领」——`queue_tool_reward()` 入 `pending_rewards`，
  `kind = "tool"`；`claim_pending_reward()` 领取时 `gain_trap()` 填第一个空槽，
  `skip_pending_reward()` 放弃则只置灰（**不登记 skipped**：工具没有「本局不再出」的语义）。
- **界面**：`reward_panel` 复用道具那条详情页（标题 + 图标 + 完整 desc + 领取 / 放弃）。
  列表行与详情标题都走 `UiAssets.trap_icon(id)` —— 与战斗工具栏 / 商店格**同一个取图口**，
  缺图才退回语义色盾。标签按 `TrapData.is_usable()` 分两种：
  「战斗掉落 · 放置型（拖到战场空格）」/「战斗掉落 · 使用型（轻点即用）」。
  详情正文直接用 `TrapData.desc`（已是当前语言，且「拖到战场空格上放置 / 轻点即可使用」在句首）。
- **文案**：`interface` 新增 4 条（REWARD_TOOL_NAME / TAG_PLACE / TAG_USE / DESC_MISSING），
  四语齐；`REWARD_CLAIM_ALL_NOTE` 与 `REWARD_MANUAL_PROCESSING_NOTE` 补上「工具」二字
  （否则挂着一条工具时，底部说明列的三类里没有它）。`expected_counts.reward` 120 → 124，
  `validate_spanish.py` 的 interface 锁 790 → 794。
- **出图核验**：新增演示入口 `-- --screenshot --tooldemo`（列表：毒瓶 + 小血瓶）与 `--tooldemo --tooldetail`
  （详情页）。截图 `_shots/r694_tool_drop_list.png` / `_shots/r694_tool_drop_detail.png`
  （`_shots/` 是 gitignore 的，只在本地）。
- **回归**：assemble 0 / mana PASS / engine 5963✓ / reward 26 / bgm 39 / **traps 68✓**（新增 12 条：
  概率常量、1000 场掉率 70~130、满栏不掉、入队 / 领取进栏 / 置已领、放弃不进栏、三处接线守卫）/
  trapinput 36 / smoke 72✓；`test_i18n` 35✓；`validate_interface` 794 条 OK、`validate_spanish` 22113 项 OK、
  `validate_glossary` OK；`RESTORE_VERIFY OK`。

## 2026-11-14 R697 效果入牌库 / 弃牌全线体检（批量入库错开 + 弃牌区回手起点）
- **用户口径**：「检查一下所有这些用效果加入卡组和弃牌的正不正常，比如镜像之类」→ 全线体检，查出 4 处演出问题并修。
- **体检结论（引擎侧全部正常，无需改）**：
  - 新增入库的**发射点只有 5 个**：幽深回响 9002 `_echo_cast` / 镜像 9056 `_mirror_reflect` / 生产订单 8048 / 集束炮台 9166 `_cluster_turret_enter` / 组合 `add_card_to_deck`。五个都带 `side`、都 `from_dict` 复制（不污染卡库）、都发 `deck_added`。
  - 另外 4 处 `state.deck` 写入**不该发**信号：破绽诅咒走 `curse_added`（有 R362 的卡面展示队列）；本能「打回原位」、警觉 9109 / 起手附魔「挪到牌库顶」都是重排不是新增。
  - 镜像语义复核：`self_effect_plays += 1` 在 `_on_effect_card_played()` **之前**、而 `mir_n` 读的是**入区前**的效果区 → 打出镜像那一回合不触发（否则自我复制指数增殖），下一回合起每回合前 X 次各触发一次，X 叠加正确。
  - 生产订单入库是 `1 攻 / 3+4+1=8 血`（卡面「+4 血」之外的 +1 是素体自带的改造加成，R120/R522 口径，注释已写明）。
  - 弃牌侧：手牌满 `hand_burn`、满手「加入手卡」`_grant_to_hand`、回合结束 `discard_hand`、麻痹 `paralysis_added` 都齐；拒绝命运 / 猫鼠游戏的整批弃手牌靠 `_hand_sync` 的 LCS diff 兜底播「飞向弃牌堆」。
- **修 ①：批量入库三件套完全重合**。生产订单 2 张 / 集束炮台 2 张 / 组合 N 张同一帧 emit，卡背起点、落点、金环、「+1」飘字共用同一组常量 → 视觉上只像加了 1 张。`deck_added` 的演出收进 `_on_deck_added(data, n)` 唯一口，按队列里「还在播 / 刚播完（<600ms）」的条目逐个后移 `DECK_FLY_GAP_MS = 70`；卡背 / 金环 / 飘字三者共用同一个 `at`。busy 判据含 `_deck_fly`，后移的几张会被等完，不会提前放开出牌。
- **修 ②：金环语义被借走**。R696b 给「有卡入库」加的金环，被 `barrier_grant`（能量屏障 8033）与过载也 append 了 —— 那两条是「把库里的卡**改了**」，加金环会让玩家以为「加了 1 张」。撤掉两处，只留紫环（变幻）；全文件 `_deck_pulse.append` 现在只剩 1 处。
- **修 ③：`deck_added` 没有 side 判断**。界面一律往玩家牌堆上画；引擎目前五个点都保证只有我方 emit，属防御性补齐 —— 现在 `_on_deck_added` 内判 `side != SIDE_SELF` 直接 return。
- **修 ④：从弃牌区回手的卡从抽牌堆起飞**。怒涛 9095 / 鲸鱼之怒 9050 / 暗影步 9121 / 乌鸦 9039 / 传承记忆 9078 等都是「弃牌区 → 手牌」，`_play_hand_flyin` 却写死从 `DECK` 起飞，观感是「又凭空抽了一张」。改：`_hand_sync` 新增弃牌区张数快照 `_discard_known`，diff 期间净减少（`dd < 0`）即判为回手；`_play_hand_flyin(added, from_discard)` 从 `DISCARD` 中心起飞。拒绝命运 9098「先丢 N 再捞 M」净值为正判不出来 → 引擎捞回时补 `card_gained{from:"discard"}` 点名（界面 `_gained_from_discard` 一次性标记）。
- **回归**：assemble 0 / mana PASS / engine **5964✓**（+1：拒绝命运捞回张数全带 `from=discard`）/ reward 26 / bgm 39 / traps **109✓**（+9：唯一口 / side / 错开常量 / 金环只剩 1 处 / 弃牌区起点 / 快照判据 / 点名 / 引擎点名 / 5 个发射点带 side）/ trapinput 36 / smoke **73✓**（+1：喂三条 `deck_added` 量 start 等差 70ms，敌方 side 不排演出）；`RESTORE_VERIFY OK`。
- **没做的**：批量入库的错开是时序行为，`_shot_pending` 下不播、静态帧也看不出来，所以只上了行为断言（`test_smoke` 直接调 `_on_deck_added` 量差值），没出截图。

## 2026-11-15 R735 故事列表「按住拖」的换算单位（安卓模拟器实测）
- **口径（用户）**：「重新检查安卓版故事界面是否能下拉，用安卓模拟器试一试。实在不行就改成翻页形式。」
- **实测结论：能下拉，不需要翻页。** 用的是 SDK 里现成的 AVD `cr_test`（android-34，2340x1080 横屏），
  装 `dist/DuckCardsRogue.apk` 后 `adb shell input swipe` 真滑：列表 1-7 段 ⇄ 5-11 段双向都到位，滚动条跟着走。
- **真问题是灵敏度 2.9 倍**：`story_scene._drag_rows()` 列表与正文共用 `BODY_LINE_H`(26) 折行，
  而列表行高是 `ROW_H`(76)。模拟器上 120px 慢拖直接跳 3 行、500px 就到底，玩家会觉得「一碰就飞 / 抓不住」。
  改成 `var unit := BODY_LINE_H if _sel >= 0 else ROW_H` 后，同样 120px 正好 1 行。
- **为什么以前没人发现**：桌面只有滚轮（步进 2 行），触摸拖拽这条路径只有安卓走得到；
  R671 起「按下只记意图、抬起才执行」把误开修好了，但换算单位一直没人量。
- **顺带确认**：正文面板最长一篇（档案·闲谈 188 字）在 2340x1080 上仍一屏放得下 → 正文滚动实际用不到，
  短故事拖不动是正常现象（`_body_max_scroll()` = 0），不是坏了。
- **回归**：smoke 新增 `_check_r735_story_drag_rows`（喂 76px 拖动必须正好滚 1 行；再喂 38px 只留余量），
  74✓ 0✗；engine 6070 / 八套全绿；`RESTORE_VERIFY OK`。

## 2026-11-15 Bard class-select CG
- Goal: redraw reference bard standing on the right, open forest on left.
- Added assets/ui/bg_bard_class_select_v2.png using built-in imagegen; original unchanged; no scene wiring.
- Prompt: preserve reference character, dress, golden lyre and watercolor anime style; upright pose, one hand holding lyre and one relaxed, left-facing three-quarter composition, mid-thigh crop, 16:9 sunlit forest, no text/UI.
- Verification: visually inspected generated image; right placement, upright pose, clear left background. Facing remains near frontal.
- Git status/commit blocked: git.exe execution returned Access is denied. No commit or push performed.
- Next: review asset and integrate if approved.


## 2026-11-15 Bard head-only avatar
- Goal: square reference-matched bard portrait on solid #FF00FF for game UI.
- Added assets/ui/avatar_bard_magenta_v1.png using built-in imagegen; no scene wiring.
- Prompt: same soft anime guinea-pig bard, cream wavy hair, round fluffy ears, daisies, amber eyes, gentle smile; oversized head with minimal collar and gold brooch; slight image-left turn, viewer gaze; solid #FF00FF without spill; no hands, harp, text or border.
- Verification: visually inspected generated output; ears and daisies intact, square tight portrait, magenta backdrop. Turn is near frontal; exact pixel color not programmatically checked.
- Git status command failed: git.exe Access is denied. Existing modifications could not be enumerated; no commit or push performed.
- Next: commit this asset and this handoff addition when Git execution is available; UI integration outside this request.

## 2026-11-15 Curtain bard class-select redraw
- Goal: reference-identical bard, standing close portrait on right with open left third.
- Added assets/ui/bg_curtain_class_select_v1.png via built-in imagegen. Existing reference and scenes preserved.
- Prompt: preserve reference watercolor anime style, cream/sage lace outfit, round ears, daisies and golden lyre; upright three-quarter left-facing pose, harp at chest, other hand beside skirt; head at top, mid-thigh bottom crop; right placement, airy forest, 16:9, no text/UI.
- Verification: visually inspected generated output: upright, right placement, open left third, thigh crop and no UI. Face turn is subtle, near frontal. No runtime changes or tests needed.
- Git status failed with git.exe Access is denied; existing external changes cannot be enumerated. No commit or push performed.
- Next: commit this asset and handoff addition when Git execution is available. Scene integration not requested.


## 2026-11-15 Bard poem icon
- Goal: generate one transparent square bard poem inventory icon using the harp reference style.
- Scope: assets/ui/bard_poem_generated_v1.png; no game scene or existing asset replacement.
- Tool: built-in image_gen. Prompt: cream rolled parchment diagonal, crimson ribbon at center, curling top edge, one floating golden eighth note; thick navy outline, flat cel shading, soft top-left highlight; centered transparent square; no text or background elements; readable at 128px.
- Validation: visually reviewed generated output for subject, composition and absence of text. No game integration or scene acceptance requested.
- Limitation: git status could not execute (git.exe access denied); existing uncommitted changes could not be inventoried. No commit or push performed.
- Next: review icon before game integration; commit these explicit files when Git is available.

## 2026-11-15 R761 隐藏职业「吟游诗人」（默认玩家不可感知）
- **口径（店长）**：「这个职业目前不可见，不可选，卡牌不可在图鉴查到，不能被随机到，总之就是玩家不能感知到，
  只能我自己用指令打开能玩吟游诗人的特殊版本。」「吟游诗人头像放到森林精魄头像正上方。」
- **三条约束各留一个判据口**（不是「每个界面各藏一次」）：界面 `PlayerClass.ids()`（可见三职业，
  `playable_ids()` = 它 + 开关）；卡池 `CardRepo.obtainable_cards()` 默认拦 `is_hidden_class()`；
  图鉴 `gallery_scene.gallery_visible()` 恒 false（与发布/测试版无关）。
- **开关**：`PlayerClass.bard_enabled()`（`_bard_forced` → 命令行 `-- --bard` → `OS.get_cmdline_user_args()`）；
  写口只有 `set_bard_enabled(true)`；AI 对局桥 `POST /mode {"bard":true}`。
- **内容**：杜鹃 9263（盟友 3 费 3/1/1/8 · 水风）、招募 9264（0 费技能，三职业各一张盟友三选一）、
  赠品道具「诗」6069（每回合第一次用别职业盟友回 1 费；别职业盟友 +2 力量，`Placement.poem_atk`
  与竖琴 6052 逐字同构、赋值不累加、绝不写回 `card.power`）。
- **初始卡组 13 张** = 木栅栏×5 + 攻击×5 + 杜鹃×2 + 招募×1（`starter_substitute(BARD) = -1`），最大生命 64。
- **招募**：候选在出牌那一刻摇定并缓存（引擎 rng，可复现），走 `PickOverlay` 的新 `"recruit"` 形态
  （`_pick_active_kind` / `_build_pick_cfg` / `_on_pick_confirmed` 各一条分支）。
- **头像槽位**：`_bard_rect()` = `_av_rect(0)` 上方 56px、同宽同名牌；`_draw_bard_slot()` 首行
  `if not PlayerClass.bard_enabled(): return` → 默认版本零像素差异。头像行塞不进第四枚
  （空档 228px，需 498px），所以是独立槽位不是第四列。
- **美术**：`assets/ui/class_cg_bard.png`（1280×720，codex 图生图 v2 定稿）、
  `class_avatar_bard.png`（320² 透明）、`relic_icon_6069.png`（128² 卷轴 + 音符）；
  源图 / prompt / 验收页在 `art_src/2026-11-15_吟游诗人CG_R761/`。
- **回归**：`_verify.py` 全绿 —— engine **6188✓ 0✗**（+34 条 `_test_r761()`）、reward 26、bgm 39、
  traps 176、trapinput 70、smoke 74。计数锁：卡牌 325 / 玩家卡 247 / 敌 78 / 道具 63 / 玩家技能卡 104。
- **截图**：`_R761_pick_default.png`（无槽位）/ `_R761_pick_bard.png`（槽位在森林精魄正上方）/
  `_R761_pick_bardsel.png`（选中态：CG 站姿略朝左、面板 64 血、槽位青边）。新增出图开关
  `-- --screenshot --bard --bardsel`。
- **i18n**：cards 三语 + `zh_canonical` + `glossary`（道具名要登记 id）+ noncard 四语；
  五个校验脚本剩下的都是**既有**红项（计量工坊 / 奇异雕像 / 巅峰之上 / 6027「生命值」/ l10n 隐私页）。
- **没动**：`关卡与敌人配置总览.md`（工作区那批 39→40 属另一条线未提交）；
  `assets/ui/avatar_bard_magenta_v1.png` / `bard_poem_generated_v1.png` /
  `bg_curtain_class_select_v1.png` / `bg_bard_class_select_v2.png` 是另一条线出的图、**无代码引用**，
  本轮没删没换，等店长定夺。

## 2026-11-16 R762 模式选择 + 每日挑战本地闭环 + Steam 榜桥
- **口径（店长）**：点击「开始游戏」后先选标准 / 每日；实装 roadmap D3-2「一天一次」和
  D3-5「Steam 排行榜」。标准模式仍进原选人页，不在标题页堆第二个开局按钮。
- **固定配置**：`DailyChallenge.config_for_date()` 以 **UTC 日期 + RULES_VERSION** 独立派生根种子，
  不消耗 `run_rng`；可见三职业轮换、难度固定 2、该职业标准 13 张初始卡组。发布版的账号难度上限
  不会把每日难度钳回 0；后续战斗奖励仍沿用标准账号的解锁 / 禁卡规则，文档未把它说成独立全卡池。
- **一天一次**：`begin_attempt()` 在开局前写 `user://daily_challenge.json`；同日拒绝重开，
  写盘失败会回滚内存、不白扣次数。`RunSave.snapshot/apply` 与 `RunRecord.pending` 都带
  `daily_date / daily_rules`，标题「继续游戏」恢复原局，不再次消耗次数；老档缺字段 = 标准局。
- **成绩**：复用 `RunRecord.finish()` 收尾，本地分 = 层数×1000 + 普通战×100 + 精英×250
  + 剩余 HP×5 + 金币，胜利另 +10000。每日页本地榜按高分排序；战绩页普通 / 每日分页签**未做**。
- **Steam**：`DailyLeaderboard` 通过 GodotSteam 反射调用 `findOrCreateLeaderboard`（降序 / Numeric）、
  `uploadLeaderboardScore(..., true, ...)`（keep-best）与 `downloadLeaderboardEntries(1, 10, ...)`。
  榜名 `DAILY_YYYYMMDD_V规则`；读取前十、卡片当前展示前三。Steam 未连接时拒绝上传，本地成绩和游玩不受影响。
  **自有 AppID 的真实建榜 / 上传 / 下载仍未验收，源码锁与离线断言不等于联机成功。**
- **测试隔离修复**：收尾发现 R762 初版测试会直接 `RunRecord.clear_all()` 真实路径；现新增
  `RunRecord.set_test_mode()`，engine / smoke 入口统一改走 `run_records_test.json` 与
  `run_pending_test.json`。核查时真实 `run_records.json` 已为 `[]`、pending 不存在，缺之前副本，
  无法判断是否由初版测试造成；最终回归后真实文件保持 `[]`，未再改写。
- **最终回归**：`_verify.py` 八套全绿 —— assemble 0 / mana PASS / engine **6203✓ 0✗**（R762 +15）/
  reward 26 / bgm 39 / traps 176 / trapinput 70 / smoke **75**（新增模式页真实实例化与按钮几何断言）。
- **截图**：`screenshot_mode_select_zh.png` / `_en.png` 重拍通过；Steam「刷新 / Refresh」缩到标题右侧，
  不再压标题；英文难度使用 `Harsh`，状态文本可折两行。`mode_select.tscn` 已进 smoke。
- **i18n**：四份 interface 各 +24 键，canonical 数量锁 827；英 / 日 key 覆盖与 JSON 解析通过。
  中文校验器已能处理无行号 source，剩余 5 个旧失效锚点；西语校验从 25 降至 23（本轮 mazo 与数量锁已修），
  其余为既有卡牌 / 隐私页等红项，未借本轮夹带清理。
- **文档**：`release/steam_roadmap.md` 已按实际完成度更新 D3 / Q3 / 八套 DoD / 云存档白名单；
  `release/玩法说明.txt` 已写新模式入口、UTC 换日、每日一次、续档和本地 / Steam 成绩。
- **并行边界**：`关卡与敌人配置总览.md`、Bard 散图、宣传视频工具与既有补丁脚本均不属于本轮提交；
  不使用无选择的批量暂存。

## 2026-11-23 吟游诗人卡图预览
生成杜鹃9263、招募9264带框候选图，保存于 art_src/2026-11-23_bard_preview。使用内置image_gen。已目视核验。此为美术预览，非游戏运行截图，未接入assets/pics。初始git状态干净。

## 2026-11-16 R767 安卓进场不再卡 + 每日挑战重做（修饰池 / 随机卡组）

### 一、安卓「选标准模式进去卡一段时间」

- **病因分两层**：
  1. `change_scene_to_file()` 是同步的 —— 主线程读盘、解析场景、解码 1280×720 的 CG，安卓上几百毫秒起步；
  2. 更要命的是 `SceneFx` 的**擦入计时起点记在卡之前**：等主线程回来，`IN_MS + SETTLE_MS` 早已过期，
     擦入动画整段被吞 —— 玩家看到的就是「黑屏一阵，画面啪地蹦出来」。
- **修法**（新增 `scripts/scene_warm.gd`，改 `scripts/scene_fx.gd`）：
  - 后台线程预加载：`warm(path)` → `load_threaded_request`，成品进 `_done`，`take()` 拿走即删（不是资源池）；
  - 预热链：标题页预热 `mode_select + class_pick`；模式选择页预热 `class_pick + 今日 CG + 4 张头像 + map`；
    选人页预热 `map + 另外两张 CG`。玩家在这几页停留的几秒就够读完；
  - 换场景唯一收口 `SceneFx._swap_now()`：优先 `change_scene_to_packed`（用预加载成品），拿不到才回退同步加载；
  - 擦出满 220ms 时若下一站还在读，就在**已经全黑**的画面上再等最多 `WARM_WAIT_MS = 900ms`；
  - **擦入从「新场景真的出现那一帧」起表**（`_t0 = -1` 哨兵）—— 这是「画面突变」的直接修复；
  - `_on_cv_draw` 在 `_t0 < 0` 时画全黑，避免拿 -1 当起点算 p 把旧场景闪一下；
  - 慢切换日志 `[SceneFx] 慢切换 %dms → path`（阈值 400ms），以后看数字不用猜。
- **安全闸**：headless / `--screenshot` / `--demo` 全部跳过预热（不把线程引进回归与出图）。

### 二、每日挑战重做

原来只有「固定角色 + 固定难度 + 固定种子」，第三天就长一个样。现在：

- **修饰池 20 条**（`scripts/daily_modifiers.gd`）：10 增益 + 10 减益，每天各摇 2 条。

  | 增益 | 减益 |
  |---|---|
  | 富裕 初始金币 +80 | 贫瘠 初始金币 −50 |
  | 强健 最大生命 +15% | 贫血 最大生命 −12% |
  | 旅粮 每层巧克力 +3 | 饥饿 每层巧克力 −3 |
  | 幸运 稀有卡 ×1.6 | 倒霉 稀有卡 ×0.5 |
  | 温暖 休息回复 +15% | 阴冷 休息回复 −15% |
  | 工具箱 开局多一件工具 | 诅咒 卡组塞 2 张木栅栏 |
  | 杂牌 卡组多 3 张随机卡 | 敌之顽强 敌人生命 +20% |
  | 敌之孱弱 敌人生命 −15% | 凶猛 敌人攻击 +1 |
  | 冷清 精英 ×0.75 | 拥挤 精英 ×1.5 |
  | 灵光 每回合费用 +1 | 滞涩 每回合费用 −1 |

- **效果全部落在既有唯一取数口**：`start_gold` / `chocolate_per_layer` / `max_hp_mul` /
  `rare_weight_mul` / `elite_weight_mul` / `rest_pct` / `enemy_hp_bonus_pct` / `enemy_power_bonus` /
  `fatigue_active`，外加新增的 `RunState.energy_per_turn()`（替换 `state.energy = FieldState.ENERGY_PER_TURN`
  的两处赋值）。修饰模块**不直接改任何数值**，加一条先找它的取数口。
- **每回合费用**：`energy_per_turn()` = `FieldState.ENERGY_PER_TURN` + 修饰，**下限 1**。
  敌方 `state.opp_energy` 不读它 —— 修饰只针对玩家。
- **随机卡组 15 张**：木栅栏 4~6 + 攻击补足到 10 + 5 张本职业可达卡（其中至少 1 张盟友）。
  不整组随机的原因：栅栏与攻击是这个游戏的**下限**，抽不到就是「手里 5 张全下不去」的死局。
- **每日池刻意不看账号**：`_daily_pool()` 自己过滤，**不看剧情锁、不看个人禁卡** ——
  `reward_pool_for()` 会按 `ProfileData` 过滤，拿它当池子会让同一天不同账号摇出不同卡组，Steam 榜失去意义。
- **规则版本 1 → 2**（`DailyChallenge.RULES_VERSION` 与 `DailyModifiers.RULES_VERSION` 必须同步）：
  榜名变成 `DAILY_<yyyymmdd>_V2`，旧成绩留在 V1 榜。
- **续档**：`daily_fx` 进 `RunSave.snapshot / apply`。**漏了它，续档后换层金币与费用会跳变**。
- **界面**：模式选择页每日面板改成「日期·角色 / 固定难度·卡组 / 今日种子 / 今日修正 4 条 / 每日一次」，
  增益绿、减益赭红；西语等长文案超过一行时压成一行加省略号，不撑破面板。
- **i18n**：`interface_*.json` 新增 `daily` 域 43 条（20 名称 + 20 效果 + 3 界面），四语齐。
- **回归**：`_verify.py` 全绿；engine **6279✓ 0✗**（+27 条 `_test_r767`）。
- 顺带：`_test_r762` 两条旧断言按新口径更新（卡组改随机构筑；榜名里的版本号写成表达式）。

## 2026-11-22 R853 回血口径归位 + 难度 1 改工具掉率 + 苹果代价

- **口径（店长）**：之前把「除到达新的一层外不能回复 HP」当成 R224 的全局难度规则，是记串了。
  真相＝**苹果 6027 的代价**；难度 2 的「战斗胜利不再回复生命值」只关**战斗胜利默认回血**
  那一条，其他途径（篝火 / 圣餐 / 道具 / 换层）照常。
- **难度 1 文本**：`DIFFICULTY_TEXTS[1]` 由「篝火回复生命值降低」换成「工具掉落率下降」；
  篝火数值表 `DIFFICULTY_REST_PCT` **一律不动**（0 档 0.40 / 1+ 档 0.25）。
- **工具掉落率**：新增唯一口 `RunState.tool_drop_chance()` / `tool_drop_chance_at(d)`，
  难度 0 = 33%（`TOOL_DROP_CHANCE_EASY`）、难度 1+ = 10%（`TOOL_DROP_CHANCE`）。
  `roll_battle_tool_drop()` 读这里；兔脚 6076 仍加算 +10%（0 档 33→43%，1+ 档 10→20%）。
  `test_traps` ⑥c 段显式钉难度 0（1000 场 285~375）与难度 1（70~130），末尾还原。
- **战斗胜利默认回血**：`DIFFICULTY_BATTLE_HEAL` 由全 0 改成 `[3,3,0×11]`（0/1 档 +3）。
  `battle_scene._show_over()` 胜利分支在写回 hp 后真正调用 `RunState.heal(battle_win_heal())`；
  此前 `battle_win_heal()` 没有任何调用点，只有测试在读（空壳函数）。
- **苹果代价（锁血）**：新增唯一口 `RunState.hp_recovery_locked()`＝`has_relic(6027)`。
  `heal()` 开头挡（篝火 / 圣餐 / 止血绷带 / 三层起点补给 / 战斗胜利默认 +3 全覆盖）；
  `gain_max_hp()` 与类固醇 6001 / 重鸭 6017 的直接写 hp 也挡——**上限照涨、附带回血不给**。
  **三个例外**：① 换层回满（`advance_layer` 直接写 `hp = max_hp`）；
  ② 拿苹果瞬间 +7 与 20% 两口直接写 hp（此时 `relics` 已 append、锁已生效，
  不能再走 `gain_max_hp()`，否则 +7 那口被自己的锁吞掉）；③ 战斗内自愈 9065 / 黄桃罐头走
  `engine.battle_end_heal()`，不受此锁影响。
- **i18n**：`difficulty_notes` 换词条（保留 13 条）；`build_glossary.py` 源同步；
  `validate_glossary` / `validate_spanish` / `_audit_text_sources` 三套全绿。
  ⚠️ 校验器锚点 `## R224：全局规则` 必须留在 `DIFFICULTY_TEXTS` 之后——注释改名会断锚。
- **测试**：新增苹果锁血 8 条断言（持有即锁 / 篝火 / heal / 上限 / 源码守卫 / 移除恢复）；
  修两条旧口径断言——`BATTLE_HEAL[0]` 0→3、R237/R853 那条原本漏设档位跑在 0 档、
  现补 `set_difficulty(12)`（旧代码全 0 时侥幸没红）。
- **回归**：`_verify.py` 十套；engine 断点见当轮日志。用户数据备份 `/e/tmp/wt_r851b_userdata_bk`。

## 2026-11-22 English duck lettering illustration
- Goal: finished QUACKILL title illustration, duck anatomy integrated into Q/C/final L.
- Scope: new art_src/2026-11-22_title_en/finished_quackill_duck_lettering_v1.png and matching prompt file; existing art and game scenes preserved.
- Validation: inspected generated illustration for exact QUACKILL lettering and integrated duck features; System.Drawing checked final PNG at 1920x1080. Built-in imagegen used; final sized with bicubic resampling.
- Known limitation: git status failed because git.exe execution was denied. Existing uncommitted changes could not be enumerated. No commit or push performed. No runtime integration or game-scene acceptance claimed.
- Next: review asset in real title scene if integration is requested; commit this explicit asset/prompt file list and HANDOFF.md once Git execution is available.
- Commit: unavailable (Git execution denied).

## 2026-11-22 QUACKILL finished title illustration v2
- Goal: complete English title screen with exact QUACKILL spelling and integrated Q/U/K/final-L duck anatomy.
- Scope: added art_src/2026-11-22_title_en/finished_quackill_duck_lettering_v2.png and matching .prompt.txt. Existing images and scenes preserved.
- Validation: visually inspected generated art for eight-letter spelling, duck features, unclipped title and clear lower menu area; System.Drawing verified final export at 1920x1080. Built-in image_gen used.
- Known issues: git status failed with git.exe access denied; external uncommitted changes could not be identified. No commit or push performed. Asset-only delivery, no runtime scene integration or scene acceptance claimed.
- Next: if integrating, inspect the actual title scene including narrow windows. Commit only the two v2 files plus this handoff entry when Git execution is available.
- Corresponding commit: unavailable, Git execution denied.

## 2026-11-22 R855 英文主视觉鸭子字形定稿
- 店长反馈 R854 普通英文粗体没有参考中文版的鸭子字形；本轮选择 codex 候选 v2。
- `QUACKILL` 八字母拼写与顺序已逐字验收；Q 鸭头、K 翅膀、末尾 L 鸭掌均直接参与字形。
- 正式替换 `assets/ui/title_art_en.png`（1920×1080）；中文图、语言分支及 R607 无副标题规则不变。
- 已重新导入并用 `tools/_shot_title_lang.gd --lang=en` 实机截图：标题无裁切、不遮六个菜单按钮。
- 对照图：`art_src/2026-11-22_title_en/preview_ingame_zh_vs_en.png`；候选与旧版备份均保留在同目录。
- 纯美术资产与生成工程变更，无玩法代码改动，未跑全量玩法回归。
- R855b 增补：`release/store/quackill_title_en.png` 为商店宣传用标题横幅（1760×570）；
  由 `_crop_title_logo.py` 按 `(80,60,1840,630)` 从定稿裁出，保留天空背景，全部鸭子字形无裁断。
- R855c 透明版：`release/store/quackill_title_en_alpha.png`（1685×467 RGBA，37.47% 全透明）。
  生成脚本 `art_src/2026-11-22_title_en/_matte_title_logo.py`；三底验收图 `preview_title_alpha.png`。
  不含天空、云、银杏、房屋；尾部小鸭与橙色鸭掌完整，外缘为深棕+暖金薄边。

## 2026-11-23 R862 难度插档（初始卡削弱）+ 初始卡数值上调

- 店长口径：
  * 低难度（0~10 档）攻击 8002 = **5 伤**、木栅栏 8001 = **8 血**，**图鉴也改**；
  * 插入新档 **11「初始卡削弱」**：初始卡组里的攻击回到 4 伤、木栅栏回到 6 血；
  * 原 11「第三层上锁」→ **12**，原 12「昂贵」→ **13**（总档位 13 → 14）；
  * 角色选择界面**从 11 档起橙色**（原来橙色挂在「上锁」档上）。
- 落地：
  * `cards.json` 8001 `health` 6→8；8002 文案「造成 5 点伤害」并补 `value: 5`。
  * `RunState`：`DIFFICULTY_COUNT` 14；NAMES / TEXTS 插入「初始卡削弱」；BATTLE_HEAL / REST_PCT 补第 14 项；
    `DIFF_LOCK_FROM` 11→12、`DIFF_SHOP_PRICE_FROM` 12→13；新增 `DIFF_STARTER_WEAK_FROM = 11` 与
    `STARTER_FENCE_HP / STARTER_ATTACK_DMG / STARTER_WEAK_*`；唯一口
    `starter_card_weak()` / `starter_fence_hp(_at)` / `starter_attack_dmg(_at)`。
  * **削弱落在卡组实例层**：`card_with_mod()` 对 8001 / 8002 复制后改 `health` / `value`，并写
    `body_number_swap = {"from": 5, "to": 4}`；`CardText.parse_card()` 只换正文数字（`inline_amount`，不染红），
    **绝不改 `effect_text`** —— i18n 译文按中文原串整句硬编码，改原文会掉回中文（R702 教训）。
  * 引擎取数收口 `GameEngine.spell_base_of(card)`：攻击 / 蓄势 / 猎杀走实例 `value`，其余读 `SPELL_BASE_DMG`
    （8002 原型值 4→5）；`_run_spell_effect_body` 的 8002 分支、`spell_now`、拖牌预览、`spell_first_hit` 全走它。
  * `class_pick_scene._draw_difficulty_block()` 橙色判据由 `DIFF_LOCK_FROM` 换成 `DIFF_STARTER_WEAK_FROM`。
  * `ProfileData`：新增 `diff_schema` 迁移（老档案已解锁难度 ≥ 11 一律 +1）。**必须放在 `ensure_loaded` 末尾
    并立刻 `save()`**：提前调用会把还没解析的禁卡表冲成空，不落盘则每次读档都 +1。
- 验证：十套全绿（engine **7327✓ / 0✗**、traps 250、smoke 77、trapinput 77、mod 37、reward 26、bgm 39、
  content 15、assemble 0、mana PASS）；`validate_glossary`（difficulties / difficulty_notes 各 14）、
  `validate_spanish` 24634 项、`_audit_text_sources` 0 问题。
- 教训：
  * 测试里 `RunState.deck_ids` 未必是初始卡组 → 断言「卡组实例」前必须**显式摆 deck**（本轮自己踩过一次）。
  * 旧断言写死 8001 = 6 血 / 8002 = 4 伤的一共 **35 处**（叠栅栏 / R67 离场还原 / R792 墙砖 / R811 回满 /
    鸭之眼 / 鸭之低语 / R316 易伤 / R223 敌血缩放 …），数值一上调必须同步，否则「功能对、断言红」。

## 2026-11-23 六类卡框候选
art_src/2026-11-23_frames 包含六类独立卡框和提示词框架。内置image_gen生成并目视核验；吟游诗人为雾蓝银色。候选未接入游戏。外部已有GodotSteam删除及addons/_gs_off变更，未触碰。

## 2026-11-23 卡名框加高
六类候选保存于 art_src/2026-11-23_frames/title18。按纸面标题区约18%卡高重新生成，已目视检查；生成尺寸有少量差异，尚未接入游戏。机械框去花叶。旗帜暂停。

## 2026-11-23 R864 出图提示词归档 + 三处约束

**目标**：并行进程（Codex 出图会话）这轮为选人 CG 反推出来的新风格提示词，必须能被下一次出图直接看到并照用，
不能再靠会话记录里翻。

**落地**（4 个文件）：
- 新增 `art_src/2026-11-23_选人CG重绘R864/PROMPTS.md` —— 提示词**全文**：
  现行风格底 v2（11:27）、已弃 v1（10:45，存档对照）、四职业角色块、年龄写死、出图自查 7 条、迭代史、落图命令。
- `art_src/_style_prompts.md` 第一节标题改「四套专用，按题材选一套，不许混用」，新增 **D. 选人界面职业 CG 风格底（R864 现行）**，
  含三条几何契约与年龄表。
- `AGENTS.md` 新增「出图前必看 —— 三类风格底，选错就整批返工」：卡图 / 选人 CG / 事件背景各指向唯一权威文件，
  并写死「风格底整段照贴不许改写」「选人 CG 年龄 8~9 / 11~12」「出图后必须跑 _apply_cg.py，不得手工 resize」。
- `art_src/2026-11-23_选人CG重绘R864/README.md` 顶部加 PROMPTS.md 指针。

**为什么这么放**：Codex 自动读 `AGENTS.md`，所以约束放那里才有强制力；`_style_prompts.md` 是人的速查入口；
`PROMPTS.md` 是原文级复现。三处交叉指路，任一入口进来都能找到唯一口径。

**未推送**：按要求等并行进程的选人 UI 定稿后一起推。

**验证**：纯文档改动，不动代码；引擎回归不受影响（待与 UI 一起跑）。

## 2026-11-23 俄倪厄卡图重设计
新增 art_src/2026-11-23_俄倪厄重设计/9132_v1.png 与 PROMPT.txt，内置 image_gen 生成；按现行卡图风格底，保留犬娘、人类外观战斗机器人。已视觉检查；设计候选，未接入游戏。既有 scripts/class_pick_scene.gd 修改未触碰。未推送。

### 俄倪厄 v2：现代战术服
根据用户反馈去掉复古甲胄披风，改现代功能夹克、战术裤与轻护具，保留柔和绘画风格。内置 image_gen 生成，视觉检查完成。候选 9132_v2.png，未替换游戏资产；提示词 PROMPT_v2.txt。未推送。

## 2026-11-23 森林攻击卡图重绘
- 内置 image_gen 参考现役森林 CG 重绘攻击，v2 修正深黑外耳和尾巴；候选位于 art_src/2026-11-23_森林攻击重绘，未接入正式素材。
- 已目视检查动作、颜色及近 448:403 构图；提示词见同目录 PROMPT.md。未运行游戏测试。
- 外部 class_pick_scene.gd 与 R864/PROMPTS.md 改动未触碰；本阶段提交见 git log。

## Steam 商店主视觉候选
已确认 assets/ui/title_art_en.png 英文标题 QUACKILL 存在，结合四位现行角色 CG 以内置 image_gen 生成 art_src/2026-11-23_Steam主视觉/quackill_keyart_v1.png。已视觉检查标题拼写与角色。横向主题原画，尚未按 Steam 各上传槽位适配、未发布。鸭子弓手和赫菲新图尚未在目录发现，本版未使用。提示词同目录 PROMPT.txt；未推送。

## 2026-11-23 本轮生成图归档与应用
用户授权应用：俄倪厄现代战术服 v2 已复制至 assets/pics/9132.png，沿用现有资源导入配置；SHA256 与源图一致。旧游戏卡图归档为 art_src/2026-11-23_俄倪厄重设计/9132_before_apply.png，v1 保留为历史方案。Steam 主视觉及完整提示词已归档，未接入游戏。未改动并行 class_pick_scene.gd 和 class_pick 素材。未运行游戏，未推送。

## 2026-11-23 生成图归档与森林攻击应用
- 归档森林攻击 v1 弃稿、v2 定稿及旧正式图；归档刺客屋顶动画静态首帧，视频尚未生成。
- 用户授权后替换 assets/pics/8002_forest.png，保持 448×403，等比微裁无拉伸。
- 验证：成品目视检查通过；Godot --headless --editor --import --quit 退出 0；职业卡图路由继续使用原路径。未进行游戏实景截图。
- 外部 scripts/class_pick_scene.gd 和 art_src/2026-11-23_class_pick/ 未触碰；本轮本地提交未推送。

## 2026-11-23 Boss 卡图应用
- 用户授权将本轮生成图归档并应用。归档：art_src/2026-11-23_boss_card_refresh，包含七张原图与替换前素材。
- 应用赫菲斯托斯 v2、启示者、舰炮、电磁屏障、紧急呼叫和三层背景；阶段 p2/p3 复用新版屏障/援军图，已有 pending 副本同步。
- Godot 4.3 --headless --editor --import --quit 通过；map.tscn --layer 3 与 battle.tscn --level 40 截图目视通过，无 stderr，截图随归档保存。未改玩法代码，未跑全量玩法回归。
- 外部 scripts/class_pick_scene.gd 与 art_src/2026-11-23_class_pick/ 保持不动。未推送；本阶段提交见 git log。

## 2026-11-23 选人界面暂停
用户要求停手，仅记录交接。当前 class_pick_scene.gd 为未验收草稿，种子已迁移顶栏并替代标题；未提交、未推送、未打包。完整状态、截图限制与后续步骤见 CLASS_PICK_NEXT_STEPS.md。不要将中间截图视为最终验收。

## 2026-11-23 9074 小精灵重绘
使用内置 image_gen，按现行卡图水彩风格与用户提供的中央小精灵形象生成。源图与完整提示词保存在 art_src/2026-11-23_9074重绘/。已目视核验人物、翅膀、花冠与无文字无边框；当前为新图候选，尚未接入 assets/pics/9074.png。仓库已有大量无关未跟踪文件，未改动。


9074 后续：用户确认手指修正版并要求归档。v2 采用图已保存，双手改为胸前分离姿势，目视核验；保留初版。未改游戏运行素材。


## 2026-11-23 森林 CG 手指微修
- 内置 imagegen 修正触鹿与扶膝双手指节、重叠和轮廓；提示：仅修双手，保留人物、构图、光色与场景。原图保留，新增 cg_forest_v4_hands.png。
- _apply_cg.py 采用 v4，已运行落图脚本，1280×720 保头流程通过；已目视检查生成图。未运行游戏场景。
- 工作区原有大量无关未跟踪文件未纳入。


9074 正式接入：按用户要求将采用的手指修正版等比居中裁切到 448×403，替换 assets/pics/9074.png。已目视核验缩图，头部、翅膀及脚完整；Godot --headless --import 退出码 0，ASTC/BPTC 导入缓存时间晚于素材。未做游戏场景截图；未推送。


## 卡图风格修复首批续作
新增独立钟形构装体 v2、升级、过载，归档于 art_src/2026-11-23_卡图风格修复_batch01，提示见 PROMPTS.md。原同形构装体弃用。目视检查完成；尚未裁切接入游戏、未做实景验证。累计四张候选。


## 2026-11-24 第二批机械卡图修复
内置 image_gen 生成 8031 集体改造、8033 能量屏障、8035 自我修复，归档 art_src/2026-11-24_卡图风格修复_batch02，提示与限制见 PROMPTS.md。独立机械结构，已目视检查；未覆盖游戏素材、未运行导入或实景验收。累计七张候选，下一批建议维修间、改造工厂、系统升级。


## 2026-11-24 宣传视频美术重制
- 新增 tools/trailer_refresh_20261124.py；使用当前正式四职业CG、鸭子弓手、四元素、赫菲斯托斯。
- 输出 release/trailer/out/quackill_refresh_20261124_zh.mp4，27.5秒，1080p H.264/AAC；美术运镜展示版，非新生成角色动画，无实机段。
- 验证：导出成功，ffprobe 参数检查与关键帧拼图检查；旧版本保留。
- 工作区原有大量未跟踪素材和工具未改动；视频输出按现有忽略规则留本地。


## 2026-11-24 动画与双语实机介绍计划
- 新增 release/trailer/refresh_20261124/制作方案与双语录制脚本.md，包含连续剧情动画分镜、双语逐段旁白及实机录制清单。
- 已读人工录制、AI Bridge 与指定手牌工具；未启动录屏，未修改游戏。
- 缺视频生成接口，待用户说明旧生成工具；动画和语音尚未生成。


## 2026-11-24 剧情逐帧动画测试
- 阅读 stories.json，采用第三章森林精魄阻止刺客追鸭的情节。
- 生成12帧动作序列，导出6秒2fps动作测试（30fps封装），非完整宣传片，动作流畅度尚不达成片标准。
- 工具 tools/assemble_story_animation_test.py；素材 release/trailer/story_animation_20261124；未开展实机录制。


## 2026-11-24 第三批卡图修复接续记录
用户授权自主持续生成、统一审阅并记录交接。第三批新增 8036、8037、8039、8041、8042，原图及完整提示词位于 art_src/2026-11-24_卡图风格修复_batch03。累计 12 张候选（第一批4、第二批3、第三批5），全部未接入游戏；不要误报已修复运行素材。未创建自动监控重启任务，用户已接受。下一张 8045 自主升级，再继续清单机械之心 A+B。机械必须独立设计，不能用素体图生图衍生同形机器人。风格固定见 frames/style-prompt.md。生成后立即复制归档并更新此文件；已有候选勿重复生成。未推送。


## 2026-11-24 多组角色关键帧交付
- 根据用户要求新增4组新生成场景、16张独立关键帧，保留4张原始四格表；原图位于 release/trailer/keyframes_20261124。
- 已逐组检查猫耳尾巴、银色短发、眼镜马尾、熊耳雏菊等身份特征；附中英使用说明和视频提示词。
- 已注明工坊门结构与援护末帧机位连续性问题，建议切镜处理。图片原生约832×467，未伪称高清逐帧成片。
- 导出 release/trailer/quackill_keyframes_20261124.zip（16帧+4原表+提示词+说明）；未录制实机。
- 验证：Python切图/PNG写入/ZIP打包成功；素材生成预览逐组检查。


第三批追加 8045_自主升级.png（多臂机械自行换齿轮），完整提示 8045_prompt.txt。累计13张候选，第三批现为6张。下一批优先 8034 堡垒、8038 无限装甲、8043 模仿者、8044 加厚装甲，先读取 cards.json 效果再独立设计。所有候选未接入游戏。


## 2026-11-24 R860 道具平衡调整
- 刺墙 6073：反伤由 5 下调为 4（`SPIKE_WALL_DMG`），工事 / 玩家 HP 两条触发共用；relics.json 与 zh/en/ja/es 四语 desc、R793 图标 README 同步。
- 兵 6071：由「本场第一个盟友双动」改为「第三个盟友双动」。引擎 `_pawn_first_ally_done` 布尔换成 `_pawn_ally_used` 计数（`PAWN_AT:= 3`），`Placement.first_ally_twice` 更名 `pawn_ally_twice`，`start_game` 归零；板甲 / 圣剑注释同步说明判据差异。
- 测试：`_test_r792` 放 3 张龙裔验证「1、2 单动，3 双动」；`_test_r793` / `_test_r796` 的 -5 断言全部改为 -4。
- 验证：四个改动 .gd 的 `--check-only` 全过；`python _verify.py` 十套全绿（engine 7350✓ / 0✗，reward 26✓，smoke 77✓）。
- 仅纳入相关源文件与 HANDOFF.md；工作区原有未跟踪素材、草稿与本次补丁脚本未提交。

## 2026-11-24 用户调整优先级：先非机械之心
第四批森林精魄9032野兔、9033山猫、9034赤狐已归档，说明和完整提示见 art_src/2026-11-24_卡图风格修复_batch04/修复说明与提示词.md。累计16张候选，均未接入游戏。下一批优先9038、9039、9040，然后其他非机械职业。用户要求每批提供说明。落图注意野兔耳尖和赤狐尾部安全边距。


## 2026-11-24 第一部分森林剧情重制v2
- 用户纠正：第一部分没有鸭子参与，发生在森林，CG仅作为人物识别参考。
- 依据第一章重做3组12张关键帧：演奏失准、关切交谈、结伴出发。采用琴弓演奏，不照搬CG里拉琴。
- 新目录 release/trailer/forest_part1_v2_20261124；zip为 quackill_forest_part1_v2_20261124.zip；附提示词与切镜注意事项。
- 验证：逐组检查生成画面、12张PNG拆分及ZIP导出成功；仍为关键帧素材，不是动画成片。未进行实机录制。


## 2026-11-24 第五批卡图续作
新增9038老虎，原图与完整提示词见 art_src/2026-11-24_卡图风格修复_batch05。 合并注记：远程修订版保留在原路径 9038_老虎.png，本地早期水彩候选另存为 9038_老虎_水彩候选.png，两版均入库。内置image_gen，参考最新山猫水彩风格，目视检查通过，未接入游戏。下一张9039乌鸦、9040猎犬。未运行游戏测试，未推送。

## 2026-11-24 全关卡专属战斗背景接入（R868）
- 校验三类图覆盖：战斗背景 main 原本仅 `cave_owlbear` 一张（43 关缺 42）；地图背景 `map_bg_1/2/3` 齐全且与批次哈希一致；事件图 29 在册 kind 全有归属（side 5/5、bg 26 张，bluefish 已删 / delivery_done 共用 / relic_chest 走宝箱层，均按设计不出图）。
- 图源在并行 worktree `card_art_continue` 的 `art_src/2026-11-24_battle_backgrounds/`（41 张）+ 工作区既有 `cave_owlbear`、`boss_revelator` = 43 张，与 `GameLevels.all_keys()` 43 个 key 一一对应，无漏无多。
- 落地：复制 42 张新图到主目录 `assets/ui/battle_bg_<key>.png`（`cave_owlbear` 已存在且哈希一致，跳过），逐张 sha256 校验通过；Godot 4.3 `--headless --editor --import --quit` 退出 0，43 张 `.import` 齐全。
- 取图链路无需改代码：`battle_scene._refresh_bg_texture()` → `UiAssets.battle_bg(bg_key, layer)` 本就是「专属图优先，缺图才退当层/全局」。逐关模拟 `battle_bg_path()` 校验：43 关全命中专属图，回退 0 关。
- 回归：`scripts/test_engine.gd` 增补两条断言（每关命中专属图 + cave_owlbear 专属图），`--check-only` 退出 0；`python _verify.py` 十套全绿，engine 7352✓/0✗（较接入前 +2，即新增断言）。
- 实机截图：第一关（鸭子骑士来袭）背景为森林石桥专属图，非纯色兜底，存 `_shots/r868_*.png`。⚠️ `battle.tscn -- --level N` 出图机制存在历史问题：截图里关卡名仍是第一关（参数似被后续流程覆盖），故 5 张截图实为同一关，不作为多关验收依据；逐关覆盖以引擎断言为准。
- 未改玩法代码 / 未改地图与事件图 / 未推送。回归日志 `mana_headless.log` 已被还原，不纳入提交。

## 第五批森林精魄候选
9038 老虎、9039 乌鸦、9040 猎犬已生成并归档到 art_src/2026-11-24_卡图风格修复_batch05，附设计说明与完整提示。累计19张候选，待审阅、卡窗验证。后续继续非机械职业。

## 9038 老虎候选修订与人物参考
第五批 9038 已替换为傲虎、鹿、狼与飞鸟，已目检，待装框。后续卡图需要人物时，优先参考对应角色 CG 与生成时最近 24 小时内尚未应用的新卡图人物，检索范围包括该时间窗内的远程推送。

## Steam 主视觉手臂修复（2026-11-24）
用森林精魄屈肘扶膝版替换主视觉，已验证原路径 PNG 与修复稿 SHA-256 一致。

## 2026-11-24 R866 已删除事件的翻译资源残留清理（蓝色大肥鱼 bluefish）
- 用户口径：「蓝色大肥鱼不是从事件池移除了吗？但是游戏内依然注册为事件？确保这些过去被移除的不会被打包到游戏里」。
- 判定：R573 只删了事件池 / EVENT_NAMES / 场景主分支，**翻译资源层没删** —— `bluefish` 仍作为第 31 个正式事件
  留在四份 `narrative_*.json`（带 name「蓝色大肥鱼」+ 正文 `RETIRED_EVENT_DESC`），四份 `event_ui_*.json`
  还有 `results.bluefish`。这些 JSON 不在导出排除表里，会被 `GameI18n._build_source_map()` 收集进 source map
  并打进包；`build_narrative_source.py` 每次重跑还会把它生成回来 —— 这就是「游戏内依然注册为事件」。
- 落地：
  - `i18n/narrative_{zh_canonical,en,ja,es}.json`：删 `events.bluefish`（31→30 组 / 77→76 段）。
  - `i18n/event_ui_{zh_canonical,en,ja,es}.json`：删 `results.bluefish`（77→76 条）。
  - `i18n/build_narrative_source.py`：`EVENT_NAMES` / `CONSTANT_EVENTS` 去掉 bluefish 映射，正文断言 64→63。
  - `i18n/validate_narrative.py` / `validate_event_ui.py`：计数同步（30 / 76），删 `event_terms["bluefish"]` 硬编码。
  - `tools/probe_all_assets.gd`：事件种类清单 26→25，去掉 bluefish。
  - `scripts/event_scene.gd`：`RETIRED_EVENT_DESC` 由三引号常量改为单行字符串，不再被 i18n 生成脚本当作
    正式事件正文收集；**保留** `_is_bluefish()` 判据与「已移除」兜底页 —— R573 的旧存档 / 脏数据安全阀，
    删掉会让旧档的 bluefish 事件掉进 `_is_treasure()` 误开宝箱发奖励。
  - `scripts/test_engine.gd`：新增 5 条源码锁 —— 四语 `narrative` / `event_ui` 不得再注册 bluefish、
    i18n 生成脚本不得重新生成。
- 验证：i18n 双校验绿（30 events / 76 texts、104 options / 76 results）；engine 新增 5 条断言全过。
  `git log --all --oneline --grep` 查重：R864/R865 均被占用（含在途工作），本轮改用 **R866**。
- 遗留（与本轮无关）：engine 唯一失败是 R354 背景尺寸断言（三层底图被在途工作换成 1672×941，
  断言仍要求 1280×720）；工作树里还有在途的 R863 卡框 / R864 背景改动，本轮一律未碰、未纳入提交。
## 2026-11-25 R869 难度档位重排 + 三级配色（绿/橙/红）

- 用户口径：基础卡削弱从 11 档提前到 **5 档**、第三层上锁从 12 档提前到 **10 档**，其余按原相对顺序顺延；
  难度数字框配色从「11 档起橙色」改为 **6 档起橙色、10 档起红色**（0~5 保持森林绿）。
- 最终 14 档：0 轻松 / 1 微恙 / 2 严酷 / 3 顽强 / 4 稀缺 / 5 初始卡削弱 / 6 疲惫 / 7 凶暴 /
  8 贫瘠 / 9 匆忙 / 10 上锁 / 11 虚弱 / 12 噩梦 / 13 昂贵。
- `scripts/run_state.gd`：
  - `DIFFICULTY_NAMES` / `DIFFICULTY_TEXTS` 按新顺序重排，`DIFFICULTY_COUNT` 仍 14。
  - 所有「从哪档起」收进唯一口 `*_FROM` 常量：ENEMY_HP 3 / RARE 4 / STARTER_WEAK 5 /
    FATIGUE 6 / ENEMY_POWER 7 / GOLD 8 / CHOCO 9 / LOCK 10 / MAX_HP 11 / ELITE 12 / SHOP_PRICE 13；
    原先散落在 `difficulty_summary()` / `start_gold()` / `chocolate_per_layer()` / `max_hp_mul()` /
    `enemy_hp_bonus_pct()` / `enemy_power_bonus()` / `rare_weight_mul()` 的字面档号全部改读常量。
  - 新增 `DIFF_ORANGE_FROM := 6` / `DIFF_RED_FROM := 10`。
- `scripts/class_pick_scene.gd`：难度数字框三级绘制 —— 0~5 森林绿、6~9 焦糖橙
  （沿用 e08a20 / c96a14 / f0a336 / c9700f）、10~13 砖红（b23c2e / 8f2d24 / d9604a / 9d2f22，
  与暖棕调性同系、不用刺眼纯红）；数字字 fff3d5 三态共用。
- 注释同步：`profile_data.gd`（R862 历史迁移保留；R869 不改总档数，class_diff 存最高解锁档，无需再迁移）、
  `steam_achievements.gd`、`map_scene.gd`、`shop_scene.gd`、`battle_scene.gd` 里的旧档号。
- 回归：`test_engine.gd` 全部难度测试按新档号重锚，新增 4 条 R869 断言（九档 FROM 阈值 /
  配色阈值 / 档位名顺序 / 界面源码锁）。全套 10 套件 9 绿；engine 唯一失败是 R354 背景尺寸
  （底图 1672×941、断言仍要 1280×720，在途 R868 改动导致，与本轮无关）。
- 截图验收：`tools/_shot_r869_diff.gd` 在真实 ClassPickScene 上截 4/6/10 三档，
  `art_src/2026-11-25_frames/r869_diff_{green,orange,red}.png` —— 绿/橙/红三态清晰、风格一致。
- 轮次号查重：R868 已被占用（背景接入），R869/R872 空闲 → 本轮用 **R869**。

## 2026-11-25 R872 吟游诗人「邂逅」9286 / 「即兴演奏」9287

- 用户口径：新增吟游诗人**稀有「邂逅」**（1 费：2 张随机音符 + 2 张随机其他职业盟友 → 卡组）、
  **史诗「即兴演奏」**（2 费：使用时 + 接下来两个回合开始，各 1 张随机音符 → 手卡）。
- `cards.json`：9286 邂逅 / 9287 即兴演奏（技能 · 吟游诗人 · `target_mode: none` · 颜色「水风」），
  卡库 346 → 348；两张都是隐藏职业卡，默认随机池不收，只有吟游诗人自己的池子里有。
- `scripts/game_engine.gd`：
  - 常量 `ENCOUNTER_ID / ENCOUNTER_NOTES / ENCOUNTER_ALLIES`、`IMPROV_ID / IMPROV_TURNS`；
    新增引擎变量 `_improv_left`（引擎实例 = 一场战斗，`start_game()` 归零，不进存档字段）。
  - 邂逅走 `RunState.add_card()` —— **卡组**（跨战斗），本场抽牌库不掺、刻意不发 `deck_added`
    （那是「进抽牌库」的动画）；音符取 `_note_cards()` 的 trait 名单，盟友取 `reward_pool()` ∩
    `_other_class_card()`；敌方没有真实卡组 → 只推进 `opp_deck_count`（与余音同口径）。
  - 即兴演奏：使用时用 `_grant_to_hand` 塞 1 张随机音符，并把 `_improv_left += 2`；
    `_begin_turn(SIDE_SELF)` 新增 `_improv_tick()`（排在 `_claw_tick()` 之后，抽牌已完成），
    每回合 -1、归零即停；连打两张额度叠加。
- i18n：`cards_en / cards_ja / cards_es / zh_canonical` 各 +2 条（`count` 346 → 348），
  译文沿用既有术语（Note / Nota / 音符、Deck / mazo / デッキ、Hand / mano / 手札）。
- 回归：`test_engine` 图鉴 346 → 348、玩家 266 → 268、吟游诗人 16 → 18、R226 技能 117 → 119；
  `test_reward` 与 content / mod 两个探针的基线计数一并同步；新增 `_test_r872()`（数据层 / 卡组口径 /
  延后两回合 / 获取口径 / 源码锁，共 16 条断言）。
- 素材：**本轮按要求未生成卡图** → `assets/pics/9286.png`、`9287.png` 仍缺图，卡面走既有缺图回退。
- 轮次号查重：R865 在途（启示者二阶段）、R866~R869 已用 → 本轮用 **R872**。

## 2026-11-25 8006 影子猫候选卡图
- 目标：按用户给定完整卡图风格底生成小黑猫融入酒馆巷道墙角阴影的独立候选。
- 修改范围：新增 art_src/2026-11-25_暗影卡图修订/8006_影子猫_v1.png；未接入正式卡图。
- 生成：内置 image_gen；提示词为本轮用户原文，追加所附地狱猫图仅作画风参考、小型家猫而非狮子、眼睛和消散轮廓可读。
- 验证：目视核对琥珀眼、黑猫后身烟化、石墙与暖光，无人物、文字或边框。未进行游戏场景验收（候选素材）。
- 已知问题：git status --short 执行被系统拒绝访问，无法确认外部未提交内容或完成提交；本轮未推送。
- 下一步：用户确认候选后再决定正式接入；恢复 Git 执行后按明确文件列表提交本图和本条交接记录。
- 对应提交：无（Git 执行受限）。

## 2026-11-25 8010 荧光草卡图
- 目标：按用户完整提示词生成方形荧光草卡图，内置 image_gen，风格底原文保留。
- 修改：art_src/2026-11-25_暗影卡图修订/8010_荧光草_v1.png；未接入游戏。
- 验证：已目视检查生成结果，主体为发光菌草、灰石地面及上浮孢子，无人物或文字。
- 已知问题：git.exe 执行被环境拒绝，无法检查状态或提交；未推送。
- 下一步：恢复 Git 执行后检查已有修改，并仅提交本轮图片与交接记录。

## 2026-11-25 契约签订者卡图
- 目标：按用户完整提示词生成 8024 卡图，使用内置 image_gen。
- 新增：art_src/2026-11-25_暗影卡图修订/8024_契约签订者_v1.png；未接入游戏。
- 验证：已目视检查爪手、封蜡、羽毛笔、墨水瓶和无脸构图。
- 问题：git.exe 执行被拒绝，无法检查状态或提交；未推送。
- 下一步：确认素材后接入；恢复 Git 执行权限后提交。

## 2026-11-25 8038 无限装甲卡图
- 目标：按用户提供的卡图风格底生成纯机械叠层装甲。
- 新增：art_src/2026-11-24_卡图风格修复_batch05/8038_无限装甲_v1.png；未接入游戏。
- 使用内置 imagegen，提示词为用户原文，补充非人形、无头和四肢约束。
- 验证：已目视检查生成图；无人物与文字，包含叠层装甲、齿轮及顶部吊装板。
- 问题：git status 执行被环境拒绝访问，无法确认其他未提交修改或创建提交；未推送。
- 下一步：用户审图，恢复 Git 可执行权限后按明确文件列表提交。

## 2026-11-25 8042 护盾生成器候选卡图
- 目标：按用户完整卡图风格底生成纯机械护盾生成器；内置 imagegen，附图仅作画风参考。提示词为用户原文，补充参考图用途。
- 新增：art_src/2026-11-24_卡图风格修复_batch05/8042_护盾生成器_v1.png；未接入游戏。
- 验证：目视检查黄铜陶瓷机器、琥珀镜片、六角护盾与受击火花，无人物及文字。
- 问题：git status --short 被环境拒绝访问，无法核实其他未提交内容或提交；未推送。
- 下一步：审阅候选；恢复 Git 执行后按明确文件列表提交图片与本条记录。
- 对应提交：无（Git 执行受限）。

## 2026-11-25 8043 模仿者候选卡图
- 目标：按用户完整风格底生成非人形变形机械模仿另一台机械的卡图；使用 imagegen 技能与内置工具，附图仅作风格参考。
- 新增：art_src/2026-11-24_卡图风格修复_batch05/8043_模仿者_v1.png；未接入游戏。
- 提示词：保留用户原文，补充两台非人形机械并列、前景主体通过滑动陶瓷板与伸缩黄铜支柱模仿相邻机械轮廓；参考图仅供画风。
- 验证：目视确认两台黄铜与象牙陶瓷四足机械、单琥珀镜片、前景展开装甲与齿轮、工坊；无人物及文字。未进行游戏场景验收（候选素材）。
- 问题：git status --short 执行被环境拒绝，无法核实外部未提交内容或创建提交；未推送。
- 下一步：审阅候选；Git 恢复后检查已有修改，仅按明确文件列表提交本图与本条交接记录。
- 对应提交：无（Git 执行受限）。

## 2026-11-25 8052 城墙候选卡图
- 目标：按用户完整风格底与描述生成纯钢铁城墙；使用内置 imagegen，附图仅作风格参考。
- 新增：art_src/2026-11-24_卡图风格修复_batch05/8052_城墙_v1.png；未接入游戏。
- 提示词：用户原文完整保留，补充卡名编号不入画、参考图仅供画风且不复制人物望远镜海景。
- 验证：目视确认铆接钢板、铁梁、厚重城垛、微弱琥珀接缝及奶油天空，无人物、文字或 UI；方形候选，未进行游戏场景验收。
- 问题：git status --short 执行被系统拒绝访问，无法核实已有外部修改或创建提交；未推送。
- 下一步：审阅候选；Git 恢复后检查状态，仅按明确文件列表提交本图与本条交接记录。
- 对应提交：无（Git 执行受限）。

## 2026-11-25 卡图 8055
- 目标：按用户提示与侦察塔风格参考生成钢铁卫士。
- 新增：art_src/8055_钢铁卫士_20261125.png；内置 imagegen，原始提示沿用用户全文，附加参考仅用于风格、完整机械轮廓。
- 验证：生成图目视检查，纯机械炮塔、多关节腿、琥珀镜片。尚未接入游戏。
- 问题：git.exe 执行被拒绝，无法检查状态或提交；未推送。
- 下一步：审图确认后接入，核验 448:403 裁切。

## 2026-11-25 共享护盾候选图
- 目标：生成8069共享护盾；内置image_gen，沿用用户风格底及参考图。
- 修改：art_src/2026-11-25_共享护盾8069/8069_共享护盾_v1.png；未接入游戏。
- 验证：生成图视觉检查，前景象牙光盾阻挡箭矢，后方兔形生物部分遮挡。
- 已知问题：git.exe执行被环境拒绝，无法检查状态或提交；未推送。
- 下一步：评审候选后决定是否接入。
- 对应提交：无（Git执行受限）。

## 2026-11-25 火球术9007
- 目标：按用户完整提示词，用内置 image_gen 生成方形火球术候选。
- 修改：art_src/2026-11-25_火球术9007/9007_火球术_v1.png；未接入游戏。提示词为本轮用户提供原文。
- 验证：目视检查，纯火焰球体、短尾、无文字边框；生成额外施法者和敌兵。
- 阻碍：git status 执行被环境拒绝，无法检查状态或提交；未推送。
- 下一步：用户评审候选，恢复 Git 后核验并明确文件列表提交。

## 2026-11-25 犀牛9016候选卡图
- 目标：按用户完整卡图风格底和附图参考，用内置 image_gen 生成方形犀牛卡图。
- 修改：art_src/2026-11-25_犀牛9016/9016_犀牛_v1.png；新增候选，未接入游戏。
- 提示词：用户完整英文提示保留，补充参考仅供画风、不复制主题构图，以及完整角与脚、留白要求。
- 验证：生成图目视检查，友好夸张比例、厚重甲片皮肤、完整犀角四足、森林暖光，无文字边框。生成额外蓝金披布、皮带与远景城堡；未做游戏场景验收。
- 已知问题：git status --short 执行被系统拒绝访问，无法核实外部修改及创建提交；未推送。
- 下一步：审阅候选，确认装饰是否接受；Git 恢复后核查状态并仅提交候选图和本交接条目。
- 对应提交：无（Git 执行受限）。

## 2026-11-25 箭塔卡图
- 目标：按用户完整提示词生成9019全木箭塔；使用内置imagegen。
- 新增：art_src/9019_箭塔_20261125_v1.png；未替换游戏素材。提示词采用用户原文，补充木榫木钉和完整塔身构图。
- 验证：目视检查生成图，木梁、木板、木梯、木顶清晰；塔顶接近上边，裁切前需检查。
- Git检查被环境拒绝访问，未能提交或推送；未修改已有素材。
- 下一步：确认构图裁切后再接入。

## 2026-11-25 卡图9041
- 目标/范围：使用内置 imagegen 按用户原始提示词及9045风格参考生成；新增 art_src/9041_快速出击_20261125_v1.png，未替换游戏资源。
- 验证：已目视确认动物群冲锋、方形无文字卡图。
- 问题：git.exe 被环境拒绝访问，无法检查状态或提交；本轮文件未提交、未推送。
- 下一步：人工审核卡图，恢复 Git 后明确文件列表提交。

## 2026-11-25 9050 鲸鱼之怒
- 目标：按用户原文提示词使用内置 image_gen 生成卡图。
- 新增：art_src/9050_鲸鱼之怒_20261125_v1.png；未替换游戏素材。
- 验证：已查看生成图，无文字、边框或 UI；尚未进行游戏场景验收。
- 阻碍：git.exe 执行被环境拒绝，无法读取状态或提交；未推送。
- 下一步：审核候选图，恢复 Git 后仅提交本轮明确文件；原有未提交状态未知。

## 2026-11-25 自然之力卡图
- 目标：按用户提示词及9045参考生成9051自然之力。
- 修改：art_src/2026-11-24_卡图风格修复_batch18/9051_自然之力_v1.png；内置imagegen，使用用户完整风格底与主题提示词，参考图仅用于画风。
- 验证：已目视检查生成图，藤蔓螺旋、森林场景、无人无文字。
- 已知问题：git.exe执行被环境拒绝，无法核对已有改动、提交或推送。
- 下一步：用户审核；尚未接入游戏。对应提交：无。

## 2026-11-25 9056 镜像卡图
- 目标：按用户提供的卡图风格生成单一生物及水面镜像，无植物或装饰杂物。
- 新增：art_src/2026-11-25_9056_镜像/9056_镜像_v1.png，内置 image_gen 生成；未替换游戏资源。
- 验证：已目视确认单一白色幻想狐及倒影、干净水面、无文字边框。耳尖靠近画幅边缘，正式接入前需核验 448:403 裁切。
- 提交：未提交；git status 执行被系统拒绝访问，无法辨认已有 Git 改动或创建提交；未推送。
- 下一步：裁切核验后决定是否接入。


## 2026-11-25 9057 威慑卡图
- 目标：使用内置 image_gen，沿用用户完整风格底及主题提示，9045图片仅作风格参考；补充完整耳部、虎脸与前身的裁切安全要求。
- 新增：art_src/2026-11-25_9057_威慑/9057_威慑_v1.png；独立候选，未接入游戏。
- 验证：已目视确认咆哮老虎、獠牙、森林暖光、水彩纸感，无文字边框；未进行游戏场景验收。
- 已知问题：git status --short 被系统拒绝访问，无法辨认外部改动或创建提交；未提交、未推送。
- 下一步：审核候选及448:403裁切；Git恢复后核对状态并按明确文件列表提交。对应提交：无。

## 2026-11-25 卡图 9064 和风守护
- 使用内置 imagegen，按用户原始提示词及 9045 风格参考生成；新增 art_src/9064_和风守护_20261125.png，未接入游戏。
- 目视检查：西式铠甲、城堡、推退敌人的风与乳白光，无文字边框。
- Git 状态命令被系统拒绝访问，无法提交或推送；下一步检查 Git 并提交此图片与本记录。


## 2026-11-25 9070 群起攻之候选图
- 目标：按用户提供固定卡图风格生成动物协同进攻插画。
- 修改：art_src/2026-11-25_9070_群起攻之/9070_群起攻之_v1.png；内置 image_gen，使用用户原始风格底与主体提示，补充协同动作及裁切要求。
- 验证：已目视检查狼、野猪、鸟、兔及暖光森林；无文字边框。未接入游戏。
- 问题：git status --short 执行被系统拒绝访问，无法检查外部改动或提交；未推送。
- 下一步：评审候选图后决定接入；对应提交：无（Git 执行受限）。

## 2026-11-25 连刺卡图
- 目标：按用户提示和卡图风格底生成 9087 连刺。
- 新增：art_src/2026-11-25_连刺生成/9087_连刺_v1.png；内置 imagegen，原提示追加真实敌人受击、无血腥、参考图仅用于风格。
- 验证：已目视检查连续刺击、真实披甲敌人、无文字边框。未接入游戏。
- 问题：git status 执行被环境拒绝访问，无法核对外部改动或提交；未推送。
- 下一步：用户确认后接入；环境恢复后核对差异并提交本轮明确文件。

## 2026-11-25 9100 潜入卡图
- 本轮：使用内置 imagegen 按用户完整风格底和攀墙刺客提示词生成，补充清晰手足、深紫衣与暗银细节。
- 新增 art_src/2026-11-25_暗影卡图修订/9100_潜入_v1.png；未接入游戏。
- 验证：已目视检查人物、攀墙动作和无文字；融入阴影表现较含蓄。
- Git status 被环境拒绝执行，无法检查既有修改、提交或推送。下一步：复核裁切和阴影表现，再提交指定新增图及本交接记录。


## 2026-11-25 9113 黑暗扩散候选图
- 目标/范围：内置 imagegen 按用户提示词及卡图固定风格底生成独立候选，保存 art_src/2026-11-25_暗影卡图修订/9113_黑暗扩散_candidate.png；未接入游戏。
- 验证：目视检查站姿、双臂和地面同心暗影环。
- 问题：git status --short 执行被系统拒绝访问，无法检查已有改动或提交；未推送。
- 下一步：评审候选图；恢复 Git 可执行权限后检查并按明确文件列表提交。
- 对应提交：无（Git 执行受阻）。

## 2026-11-25 9119 起手式候选图
- 本轮目标：使用内置 imagegen 生成低姿待击刺客，重点为清晰、前臂长度的完整匕首。
- 新增：art_src/2026-11-25_暗影卡图修订/9119_起手式_v1.png；未接入游戏。提示采用用户完整风格底与主体说明，追加刀刃侧向镜头、无遮挡、深紫衣料暗银细节。
- 验证：目视确认低姿、冷光石巷、完整长匕首、无文字边框；头罩靠近上边缘，正式裁切前需复核留白。
- 问题：git status --short 被系统拒绝访问，无法核对外部改动或提交；未推送。
- 下一步：评审候选与裁切；Git 恢复后检查差异并仅提交本图及交接条目。对应提交：无（执行受限）。

## 2026-11-26 9231 噩兆候选卡图
- 目标与范围：使用内置 image_gen，按用户完整提示词和卡图固定风格底生成黑猫、破石台、紫雾法阵夜间庭院；新增 art_src/9231_噩兆_20261126.png，不替换游戏素材。
- 验证：目视检查生成图，黑猫主体完整、无文字边框、方形构图。
- 已知问题：git status 被系统拒绝访问，无法辨认外部修改或提交；未推送。
- 下一步：用户确认后接入；Git 恢复后仅提交本轮图片与本记录。
- 对应提交：无（Git 执行被拒绝）。

## 2026-11-26 9272 连斩候选卡图
- 目标/范围：使用内置 imagegen，按用户完整固定风格底生成连续挥斩暗影刺客；新增 art_src/9272_连斩_20261126_v1.png，未接入游戏。提示词保留原文风格底与主题，补充低位突进、扭腰、分离的连续弧形刀光、紫衣暗银刀刃；狮子图仅参考绘画质感。
- 验证：目视确认扭身突进、双刀、多道连续斩击轨迹，无文字边框。外围刀光靠近画面边缘，正式接入前需复核448:403裁切；未进行游戏场景验收。
- 问题：git status --short 被环境拒绝访问，无法辨认外部未提交内容或创建提交；未推送。
- 下一步：审核候选及裁切；Git恢复后仅提交本轮图片与交接条目。对应提交：无。

## 2026-11-26 赫利俄斯卡图
- 生成 9130_赫利俄斯_v1.png，使用内置 imagegen、用户提示词与卡图固定风格底，参考 9135 v3。未替换正式游戏素材。
- 已目视核验人形头躯干双臂双腿与太阳光环。
- Git status 执行被环境拒绝访问，无法核验或提交；未推送。下一步：检查 Git 状态并提交本轮图片与交接记录。

## 2026-11-26 9139 充能巨炮候选卡图
- 目标/范围：使用内置 imagegen、完整固定卡图风格底及8032参考图生成；新增 art_src/9139_充能巨炮_20261126_v1.png，未接入游戏。
- 提示词：保留用户风格底与主体要求；补充炮管水平向右的清晰侧视、炮膛中心线/炮口中心/单束光束中心线严格同轴、控制炮口辉光，参考图仅作画风参考。
- 验证：已目视检查生成图，黄铜铁炮、琥珀充能、石墙、单束水平光束由炮口中心发出，无文字边框；未进行游戏场景验收。
- 问题：git status --short 执行被环境拒绝访问，无法辨认外部未提交修改或创建提交；未推送。
- 下一步：审核候选和448:403裁切；Git恢复后核对diff，仅提交本轮图片及交接条目。对应提交：无（Git受阻）。

## 2026-11-26 9193 技术结合卡图
- 目标：按用户提供的固定卡图风格底生成纯机械构装体组装场景。
- 修改：art_src/2026-11-26_9193_技术结合/9193_技术结合_v1.png；内置 imagegen，沿用用户完整提示词，补充胸腔齿轮及肩甲安装动作。
- 验证：目视检查纯机械主体、双悬挂机械臂、方形构图，无文字或边框。未接入游戏。
- 已知问题：git status --short 被环境拒绝访问，无法核验已有改动及提交；未推送。
- 下一步：可用 Git 环境中核验并按明确文件列表提交。


## 2026-11-26 9220 阵地保卫者卡图
- 目标：按用户提示生成机械守卫卡图；内置 imagegen，参考用户侦察塔画风。
- 新素材：art_src/2026-11-26_9220_阵地保卫者/9220_阵地保卫者_v1.png；未接入游戏。
- 验证：目视检查两个主体均为金属机械，倒地机体露出齿轮，无人体与文字。
- 已知问题：git.exe 执行被环境拒绝，无法检查已有修改、提交或推送；本轮素材与本条交接未提交。
- 下一步：恢复 Git 执行后核验状态并仅提交本轮文件。

## 2026-11-26 9268 管风琴候选卡图
- 目标/范围：内置 imagegen，使用用户完整固定风格底生成建筑尺度的露天管风琴；新增 art_src/9268_管风琴_20261126_v1.png，未接入游戏。完整生成提示词见同名 .prompt.txt。
- 验证：目视确认数层楼高黄铜管阵、石质支架、露天广场和底部小演奏者；无界面或边框。顶端石饰接近上边缘，448:403裁切需复核；未进行游戏场景验收。
- 问题：git status --short 被环境拒绝访问，无法辨认外部未提交内容或创建提交；未推送。
- 下一步：审核候选与裁切；Git恢复后核验状态，仅提交本轮图片、提示词和交接条目。对应提交：无（Git受阻）。

## 2026-11-26 9100 潜入角色锁定候选
- 目标：按图 A 锁定银白短发红眼刺客，参考图 B 攀墙构图，生成融入墙面暗影的卡图。
- 新增：art_src/2026-11-26_9100_潜入/9100_潜入_v4.png 与同名 prompt.txt；内置 imagegen，未覆盖或接入正式游戏素材。
- 验证：目视确认短发红眼、攀墙姿态、匕首及暗影吞没披风；无文字边框。匕首接近右上边缘，正式 448:403 裁切前需复核；贴墙手未生成手套。未做游戏场景验收。
- Git：git status --short 被环境拒绝执行，无法辨认外部未提交修改、创建提交或推送；本轮未提交、未推送。
- 下一步：审核候选与裁切，Git 可执行后核对差异并仅提交本轮图片、提示词及交接条目。对应提交：无。

## 2026-11-26 黑暗扩散 v4 候选
- 目标：按官方银白短发女性刺客设计生成黑暗扩散卡图。
- 修改：新增 art_src/2026-11-25_暗影机神修订_R871/raw/9113_黑暗扩散_v4.png；未替换正式资产。
- 验证：内置 imagegen 生成并目视检查人物、手掌朝下施法、暗影扩散；使用用户完整提示词与卡图固定风格底，两张参考分别锁定人物与魔法。
- 问题：git.exe 执行被环境拒绝，无法检查状态或提交；未推送。
- 下一步：复核 448:403 裁切后决定接入。
- 对应提交：无（环境拒绝执行 Git）。

## 2026-11-26 9120 影袭角色锁定候选
- 目标：按用户完整卡图风格底，图 A 锁定银白短发红眼女性刺客，图 B 参考受击动作，生成月夜石廊暗影突袭。
- 修改：新增 art_src/2026-11-25_暗影机神修订_R871/raw/9120_影袭_v4.png；内置 imagegen，未覆盖旧版本，未接入游戏。
- 验证：目视确认女性银发红眼、紫色披风、匕首命中活人士兵胸甲、黑紫暗影；方形无文字边框。448:403 裁切前需复核，未做游戏场景验收。
- 问题：git status --short 执行被环境拒绝，无法核验外部修改或提交；本轮未提交、未推送。
- 下一步：审核候选及裁切；恢复 Git 后仅提交本轮图片和交接条目。对应提交：无。

## 2026-11-26 9156 蓄势角色锁定 v4
- 目标：按官方短银发红眼刺客设计重绘，修正长辫与双手大弩，改为单手小型手弩与箭尖紫黑蓄能。
- 修改：新增 art_src/2026-11-25_暗影机神修订_R871/raw/9156_蓄势_v4.png 和同名 .prompt.txt；使用内置 imagegen，保留旧图，未接入游戏。
- 验证：目视确认短发红眼、单手握持紧凑手弩、另一手撑地、屋顶低姿与箭尖魔法，无文字边框。尚未进行实际游戏场景或 448:403 裁切验收；魔法外缘与撑地手靠近安全区边界。
- 问题：git status --short 被环境拒绝执行，无法辨认外部未提交改动或创建提交；本轮未提交、未推送。
- 下一步：复核卡窗裁切；Git 恢复后检查差异，仅提交本轮图片、提示词和交接条目。对应提交：无。

## 2026-11-26 9041 快速出击卡图
- 目标：按用户提示生成自然毛羽、无服饰装备的森林动物冲锋卡图。
- 新增：art_src/9041_快速出击_20261126_v1.png；使用内置 imagegen，提示词采用用户原文及既定卡图风格底。
- 目视核验：红狐、白兔、红松鼠、两只鸟均出现，无服装装备、文字或边框。
- 未接入游戏。Git status 执行被环境拒绝访问，未能提交或推送；其他已有改动状态未知。
- 下一步：恢复 Git 执行后检查差异并按明确文件列表提交。

## 2026-11-26 9016 犀牛候选卡图
- 目标/范围：内置 imagegen，沿用用户完整固定画风底与裸皮双角犀牛要求；参考图仅用于水彩质感。新增 art_src/9016_犀牛_20261126_v1.png，未接入游戏。
- 验证：目视确认双角、四足、自然皱皮、颈部粗毛及林间野花苔石；无装备、文字或边框。尚未进行正式卡窗裁切或游戏场景验收。
- 问题：git status --short 被环境拒绝执行，无法辨认外部未提交修改或创建提交；本轮未提交、未推送。
- 下一步：复核448:403裁切；Git恢复后检查差异，仅提交本轮图片、提示词和本条交接。对应提交：无。

## 2026-11-26 9139 炮口修订
- 目标/范围：使用内置 image_gen，按用户原提示词仅编辑炮口与光束；输出 art_src/9139_充能巨炮_20261126_v2.png，保留 v1。
- 验证：已目视检查生成图，暗色炮膛可见且光束连接中心；光束直径仍小于炮膛，未完全满足要求。
- 已知问题：git status 执行被系统拒绝访问，无法核验已有修改或提交；本轮未推送。
- 下一步：复核光束直径并继续精修。
- 对应提交：无（git.exe 拒绝访问）。

## 2026-11-26 技术结合卡图重绘
- 目标：使用 8026 钟形构装体作为 9193 升级主体，保留卡图风格底。
- 新增：art_src/2026-11-25_暗影机神修订_R871/raw/9193_技术结合_v4.png；内置 imagegen，原提示词加参考图身份约束，无覆盖旧图。
- 验证：已目视核验钟形机壳、单琥珀眼缝、机械爪和工坊升级模块；未接入游戏。
- 问题：git.exe 被环境拒绝访问，无法检查状态或提交；未推送。
- 下一步：确认卡图后接入并实际场景验收；提交尚未完成。

## 2026-11-26 R873 卡图：刺客 CG 对齐 / 去衣甲 / 构图修正
- 批次目录 `art_src/2026-11-26_刺客CG对齐_R873/`（prompts + raw + `_batch.log` + `_progress.txt`）；codex `exec -i` 多参考图，11 张 0 失败。注：R872 号已被手牌下沉/吟游诗人占用，本批改用 R873。
- 角色基准 = 新选人 CG `assets/ui/class_cg_rogue.png`（银白短发 / 红瞳 / 紫披风白褶边 / 皮束胸 X 扣 / 腰包 / 长靴 / 细长匕首）。7 张暗影刺客卡（9087 连刺、9100 潜入、9113 黑暗扩散、9119 起手式、9120 影袭、9156 蓄势、9272 连斩）双参考「CG + R871 v3」，旧约束（无假人标靶 / 必须有刺客 / 身体协调 / 匕首够长 / 目标非石雕 / 手弩 / 非摆 pose）全部写回 prompt。
- 9041 快速出击、9016 犀牛去衣甲：动物裸身，无披风/鞍具/皮带/甲胄/纹章；犀牛 prompt 显式压写实（非照片、非 3D）。
- 9139 充能巨炮以未替换新图 `art_src/9139_充能巨炮_20261126_v1.png` 为参考，只修炮膛圆孔与光束同轴；9193 技术结合改喂 8026 铜铃身构装体新图。
- 应用：11 张按 448×404 替换 `assets/pics/`（mtime 01:22），备份 `art_src/2026-11-26_应用备份_r873/` + `_apply_r873.json`（sha256）。未改玩法代码、未提交。
- 仍待定夺：9090 偷袭、9093 连环戏法、9095 怒涛、9160 弹跳飞刀、9175 送葬；9263 杜鹃 / 9264 招募维持弃用。
- 并发提示：R871/raw 下有隔壁并发写入的 9113/9120/9156/9193 `_v4`，与本批 R873 版不是同一张；报告「上一版」严格取 v3。

## 2026-11-26 9156 蓄势：保构图角色替换
- 目标：图1 v3 为编辑底图，图2 官方 CG 仅提供短银发红眼及服装；保留屋顶瞄准姿态、手弩、月亮及城镇。
- 新增：art_src/2026-11-25_暗影机神修订_R871/raw/9156_蓄势_角色替换_20261126_v1.png。内置 imagegen，使用用户完整风格底与角色/双手约束，补充明确两张输入角色说明。旧图未覆盖，未接入游戏。
- 验证：目视确认短银发、红眼、白褶领袖口、皮革束胸及两臂两手；构图与背景接近底图。生成式编辑不保证背景像素完全一致，手指遮挡仍需人工审核；未做游戏场景验收。
- 问题：git status --short 被环境拒绝执行，无法辨认外部改动或创建提交；未提交、未推送。
- 下一步：审核候选及448:403裁切；Git恢复后检查差异并仅提交本图及交接记录。对应提交：无。

## 2026-11-26 9139 原图炮口局部修正候选
- 目标：使用用户指定 batch18/v1 原图和完整风格底，仅修正炮膛与光束衔接；内置 image_gen 编辑。
- 新增：art_src/2026-11-24_卡图风格修复_batch18/9139_充能巨炮_炮口修正_20261126_v1.png 及同名 .prompt.txt；保留全部历史版本，未接入游戏。
- 验证：目视确认暗色炮膛与连续单束光束；仍未满足炮管轴线完全共线，炮口位于端面偏下，候选未验收。未做游戏场景验收。
- 问题：git status --short 执行被环境拒绝访问，无法识别外部未提交内容或创建提交；未提交、未推送。
- 下一步：继续修正端面中心与炮管轴线；Git 恢复后核对差异，仅提交本轮图片、提示词和交接条目。
- 对应提交：无。

## 2026-11-26 9041 原图去衣局部编辑 v2
- 目标：以应用备份 9041_before_r873.png 为编辑底图，仅移除动物衣物装备，保持原构图与水彩风格。
- 新增：art_src/9041_快速出击_去衣编辑_20261126_v2.png 及同名 .prompt.txt；内置 imagegen；未覆盖旧图或正式资产。
- 验证：目视确认所有可见动物均无衣物、皮带、包袋和徽章；保留原图可见的两只松鼠、两只兔、狐狸及三只鸟（用户文字数量与原图不符，按原图保留）。构图接近原图，生成式编辑不保证像素一致；未做实际游戏页面验收。
- 问题：git status --short 被环境拒绝访问，无法辨认外部未提交修改或创建提交；未提交、未推送。
- 下一步：审核候选与卡窗裁切；Git 恢复后检查差异，仅提交本轮图片、提示词和交接条目。
- 对应提交：无（Git 执行受阻）。

## 2026-11-26 犀牛去装备候选
- 目标/范围：以用户原图编辑裸身犀牛，新增 art_src/2026-11-26_应用备份_r873/9016_bare_rhino.png；未替换游戏资产。
- 内置 image_gen；提示词采用用户完整风格底，限定移除盔甲、布、绑带及配件，补自然皮肤与鬃毛，保持姿势、面部、森林与城堡。
- 验证：查看生成结果，装备已去除；生成式编辑存在局部笔触变化。
- 已知问题：git.exe 执行被拒绝，无法检查状态或提交；未推送。
- 下一步：人工审阅候选后决定是否接入；对应提交：无（执行受限）。

## 2026-11-26 9139 v6 炮口中心修正
- 目标/范围：仅编辑 v5 光束起点，内置 image_gen，生成 raw/9139_充能巨炮_v6.png；原图保留，未接入游戏。
- 提示词：用户完整风格底；限定光束从暗色炮膛几何中心连续直线射向原爆炸点，其余构图和物件保持。补充参考坐标约800,369。
- 验证：目视输出，起点已移至暗色炮膛中央，场景构图保留；生成式编辑无法保证其他像素一致，未做游戏验收。
- 问题：git status --short 执行拒绝访问，无法辨认外部修改或提交；未提交、未推送。
- 下一步：审核候选与裁切；Git可用后检查差异并仅提交本图和交接记录。对应提交：无。

## 2026-11-26 R874 定向修正：换底图 / 只改角色 / 只去衣甲
- 批次 `art_src/2026-11-26_角色与衣甲修正_R874/`。做法变了：**第一个 `-i` 永远是「要保留的底图」**，prompt 锁死构图/姿势/画风，只允许改指定部位；不再让模型整张重画。
- 9139 充能巨炮：底图换回 batch18 `9139_充能巨炮_v1.png`（闪电巨炮轰攻城器，之前未采用那张）——上一轮误用屋顶细光束版做底，方向走偏。v5 先修对轴，v6 再以 v5 为底只挪光束起点到炮膛孔心，取 v6。
- 9156 蓄势：底图 = R871 v3（蹲姿端手弩），角色参考 = class_cg_rogue，只换脸/发/服装；修掉上一版「两只右手」，现为一左手握枪托 + 一右手托前段。
- 9272 连斩：底图 = R871 v3（弓步三道刀光），只换角色并修正头部朝向（顺着挥斩方向，不再向后扭）。
- 9041 快速出击 / 9016 犀牛：底图 = 改前（穿衣/披甲）版，只去掉衣物甲胄、保留动漫水彩画风；修掉上一版「越改越写实」。
- 应用：5 张 448×404 入 `assets/pics/`，备份 `art_src/2026-11-26_应用备份_r874/` + `_apply_r874.json`。未改代码、未提交。
- 教训：**「只改某处」必须用目标图为第一参考 + 显式保留清单**；纯文字重画会同时改掉画风与人体。

## 2026-11-26 封闭炮口候选
- 目标：按用户双参考生成封闭炮口卡图；使用内置 image_gen，提示词为用户完整规格，强调实心端盖与中心透镜。
- 文件：art_src/9139_sealed_muzzle_candidate.png；未覆盖正式素材。
- 验证：已目视检查生成图；端盖封闭，但光束与炮管轴线仍有偏差，待修正。
- Git：git status 执行被系统拒绝访问，无法核对或提交；未推送。
- 下一步：修正轴线后复核，Git 可用时按明确文件列表提交。

## 2026-11-26 巨炮瞄准修图
- 目标：按用户参考仅调整炮身瞄准，保留封闭晶体炮口与场景。
- 产物：art_src/2026-11-26_巨炮与犀牛重绘_R875/raw/9139_充能巨炮_v8.png；内置 imagegen，以用户完整约束修图。保留 v7，未接入正式游戏。
- 验证：已目视检查生成图；炮管下转，封闭圆盘与单束光保留。精确共轴效果仍需用户审阅。
- 问题：git status --short 执行被拒绝访问，无法辨认 Git 改动及提交；未推送。
- 下一步：审阅 v8 的共轴透视，通过后再接入；Git 可用后按明确文件列表提交。

## 2026-11-26 犀牛裸头圆润比例 v4
- 目标：A 保留森林城堡与水彩技法，B 仅取圆润身形和短腿；裸头裸身，无装备。
- 新增：art_src/2026-11-26_巨炮与犀牛重绘_R875/raw/9016_犀牛_v4.png 与同名 .prompt.txt；内置 image_gen，未替换正式资产。
- 验证：目视确认额头与头顶裸皮、双角、笑口、短腿、无衣甲；颈后保留短硬鬃，背景保留。未进行游戏页面验收。
- 问题：git status --short 被环境拒绝访问，无法辨认外部未提交改动或提交；本轮未提交、未推送。
- 下一步：审核候选及 448:403 裁切；Git 可用后仅提交本轮两份产物与交接条目。对应提交：无。


## 2026-11-26 R875 巨炮与犀牛重绘（各出两版）
- 起因：R874 的 9139 炮口被画成能看穿的环洞（用户判「不是让你给炮另开一个口子」）；9016 v4 头顶长毛披到颈背，看着像戴了头巾。
- 9139 v7：单参考 v6，prompt 用正向形态锁死「封闭端盖 + 中央发光透镜 + 单束光，不许任何新开口」→ 炮口改对（封闭铜盘内嵌发光晶面，不透），但炮身仍上扬、光束下折约 20°。
- 9139 v8：以 v7 为底，只改炮管指向，令「炮管中轴 / 端面法线 / 光束」三者共线并命中右侧攻城器 → 取 v8 入库。
- 9016 v6：A = R873 的 v3（本来就没毛没甲、水彩质感），B = 11-25 v2（仅取圆润比例短腿），prompt 逐条禁掉鬃毛/兜帽/头巾/头盔/披发；结果额头与鼻梁全裸露，只剩颈背一窄条短硬鬃 → 取 v6 入库。
- 应用：2 张 448×404 入 assets/pics/，备份 art_src/2026-11-26_应用备份_r875/ + _apply_r875.json；Godot --headless --editor --import 通过。未提交。
- 教训：**否定式指令对图生图基本无效**（连写两轮「no hole」还是出洞）。有效做法是①给出正向目标形态的完整描述；②另附一张局部本来就正确的图当参考；③要去掉某样东西，就换一张本来没有它的图当底，别在带它的图上做减法。

## 2026-11-26 炮口局部修改 v9
- 目标：移除炮口圆盘及侧面圆饰，保留原场景和单束闪电。
- 修改：新增 raw/9139_充能巨炮_v9.png（R875 目录），原图保留；内置 imagegen 编辑。提示词按本轮用户要求：隐藏炮口内孔、末端素黄铜箍、侧面铁板铆钉，其余场景保留。
- 验证：已目视检查生成图；无可见炮口孔洞，侧面圆盘移除。未接入游戏。
- 已知问题：git.exe 执行拒绝访问，无法检查已有修改或提交；本轮未推送。
- 下一步：用户评审 v9；恢复 Git 后仅提交本轮图片及本条交接记录。
- 对应提交：无（Git 执行受限）。

## 2026-11-26 R876 充能巨炮去端面（其余四张确认归档）
- 判定修正：这门炮是侧视，炮口本来就不该看见。R875 v8 那块「封闭端盖 + 发光镜面」属于多余设计，透视上反而成了「炮口长在炮侧面」。v9 把端面设计整个删掉，炮管只留一道黄铜箍收口，管口朝右后方被透视压掉，光束从管口沿中轴射向右侧爆炸的攻城器。
- 批次 art_src/2026-11-26_充能巨炮炮口简化_R876/（prompts + raw + _batch.log），入 assets/pics/9139.png（448×404 RGBA），备份 art_src/2026-11-26_应用备份_r876/ + _apply_r876.json。Godot --import 通过，448×404 裁切后炮身/管口/光束/爆炸点全在画面内。
- 用户确认归档（不再改动）：9156 蓄势 v5、9272 连斩 v5、9041 快速出击 v4、9016 犀牛 v6。
- 教训：侧视角下「朝向离开镜头」的部件不要补端面细节 —— 那是给不可见的地方硬造一个正面，必然显得长在侧面。先判断该部件在这个视角该不该被看见，再决定画不画。


## 2026-11-26 卡图资源总库 + 更新工作清单

- 起因：卡图原图散在 236 个批次目录里，同一张卡跨批次的副本命名各异（`xxx_v3.png` / `裁切_xxx.png` / `20261126_v1.png`），
  找「上一版」得靠记忆。
- 新增 `art_src/卡图资源总库/`：902 张生成原图 / 315 卡，命名 `卡号_卡名_vNN.png`，
  版次按「批次目录日期 → 原文件名 _vN → mtime」排序后顺序编号；被判定有缺陷的版本剔除、不占号。
  全部为**硬链接**，不占额外空间，原批次目录一字未动。
- 收录口径：只收宽 > 600px 的生成原图、只收 `cards.json` 现存 350 卡；MD5 去重（合并 80 个跨批次副本）；
  448 入库件、店铺缩略、拼版预览、`*_应用备份_*`、`_originals_*`、`previous/` 全部排除。
- 判废 9 个版本写入 `_排除清单.md`（9139 v5–v8 + 端面候选、9016 v4/v5、9156 v4、9272 v4、9041 v3，逐条附原因）。
- 台账：`_总库清单.md`（1866 行，按卡分节）、`_总库清单.csv`（Excel 可筛）、`README.md`（规则/复原）、`_排除清单.md`。
- 「当前采用版」定位方式三级：`_apply_rXXX.json` 应用记录（确证 204）→ 中心裁切后与 `assets/pics` 像素比对（一致 48 / 接近 5）
  → 都对不上记「未定位」（56 张）。未定位说明入库图不是这批原图生成的，多半来自并行工作区或更早直出。
- 新增 `art_src/卡图更新工作清单.md`：P0 需求未闭环 5 张（9090/9093/9095/9160/9175）、
  P1 旧画风 64 张（按职业分组，逐张给需求要点与建议底图）、P2 缺图 8 张（9263/9264 弃用不补）、
  P3 非插画 8 张（5 张按设计保留，8078/8079/9142 建议替换）。
- 顺带查明两处缺口：**35 张卡在 art_src 里没有任何原图**（机神量产型、恶魔鸭复仇、鸭子暗杀者、枭熊等），
  重绘只能拿 448 入库图当底图；**56 张卡的入库图与现有原图对不上**，来源待人工确认。
- 维护链路：`_lib_plan.py`（盘点/去重/判废）→ `build_lib.py --go`（建库改名）→
  `build_manifest.py`（台账）→ `build_worklist.py`（待办清单）。重新跑即刷新，不要手改生成物。

## 2026-11-26 R877 未闭环五张：回捞隔壁 codex 最新版

- 检索法：`~/.codex/generated_images/<会话ID>/exec-<uuid>.png` 只有图没有提示词，但
  `~/.codex/sessions/**/rollout-*.jsonl` 里每次 `image_gen.generation` 都带完整 revisedPrompt（含卡名）。
  两边按「会话 ID + 生成时间」对齐 → 五张卡共 9 次生成全部定位；再 SHA256 与隔壁已命名文件比对确证同图。
- 来源会话 `01a21214-34a1-7290-b0de-8d6384be350c`（11-25 20:51–22:07），隔壁工作区
  `card_art_continue/art_src/2026-11-25_武器使用者与卡片修复/` 已按卡号命名。
- 落库三张（448×404）：9093 连环戏法 v3（21:44）、9095 怒涛 v3（21:47）、9160 弹跳飞刀 v3（22:01）。
  备份 `art_src/2026-11-26_应用备份_r877/`。
- 未落库两张：**9090 偷袭** v3 刀尖戳在盾面并迸火星（仍是原判废点）、v2 无火星但刀尖抵盾沿（读作格挡），
  两版头身朝向都已正常，缺的只剩「刺客在背后、匕首在无盾侧」的构图；**9175 送葬** v2 画成人类灵柩马车 +
  白衣女子引路，与「森林精魄送葬动物」不符，现役图概念对但仍是旧平涂。
- 归档：`art_src/2026-11-26_未闭环五张回捞_R877/raw/`（6 张）+ `_source.json`（codex exec id / 生成时间 / 不采用理由）。
- 坑：`art_src/2026-11-25_卡图修复_batch19/` 里也躺着同名 `9090_偷袭_v2/v3`，内容与 codex 出的不是一张，
  且是 1196×1315 **竖构图**（比例就不对），全盘反查不到出处 —— 两套 v 号撞车是此前拿错底图的根因之一。
- 总库已重建（908 张）：9093→v03、9095→v03、9160→v04、9090→v04/v05、9175→v04 均已入台账。

### R877 补充：整批判废（同日 11:40）

- 用户判「这几张都不行，丢弃」→ 六张全部作废，五张卡回到未闭环。
- 已入库的 9093 / 9095 / 9160 已回退到应用前版本（`assets/pics` 与 HEAD 逐字节一致，git status 零改动），Godot 已重新导入。
- 六张路径写进 `_lib_plan.py` 的 `REJECT`，总库重建后降至 902 张 / 排除 15 条，台账里不再出现 R877 版次。
- 原图不删：`art_src/2026-11-26_未闭环五张回捞_R877/raw/` 保留 + `_判废说明.md`，`_source.json` 每条置 `rejected: true`。
- 结论：隔壁这批不能用。**下次重绘这五张，不要拿 R877 当底图**；9090 缺的是「刺客在背后、匕首在无盾侧」的构图，
  9175 缺的是把现役那张（三只精魄兔/鸟/狐围无字碑）换成水彩画风而不是换概念。

## 2026-11-26 刺客背袭卡图预览

- 目标和范围：用官方刺客 CG 锁定角色，以「起手式」参考低伏姿势，生成夜巷背袭方形卡图。预览位于 art_src/2026-11-26_刺客CG对齐_R873/raw/刺客背袭_预览.png。
- 验证：目视核对头脸、撑地手、刀柄和盾牌的位置。448:403 居中裁切保留脸、撑地手和背袭接触点。
- 已知偏差：盾牌只露出边缘，左臂绑带不可辨，守卫姿势偏踉跄下沉。若用于正式卡牌，下一步确认目标卡牌和盾牌归属的可读性。
- Git：git status --short --branch 因 git.exe 执行被拒绝而失败。本轮未提交或推送。

## 2026-11-26 影袭刃光候选

- 目标和范围：按卡图风格底、刺客职业 CG 和既有影袭卡图生成石桥刃光构图。新增 art_src/2026-11-26_刺客CG对齐_R873/raw/9120_影袭_刃光候选.png。
- 验证：目检确认白紫刃光、石桥、跪倒士兵及飞脱头盔。Get-Item 确认 PNG 已写入。出图接近卡窗 448:403 比例，原图并非正方形。
- 已知问题与下一步：若采用候选，需处理正方形源图要求并在正式卡窗中验收。
- 提交：环境拒绝执行 git.exe，无法运行 git status --short 或创建提交。未推送。

## 暗影刺客弹射匕首卡图候选
- 候选图已放入 R874/raw，未接入游戏。目视核对单把匕首和三名敌人。原图为 1322×1190，接近卡图窗口比例，仍需方形母图，墙面反弹处的光轨需接顺。
- git status --short --branch 执行被拒绝，尚无提交或推送。

## R882 卡框整套重做（牌匾放大 + 卡图窗上沿拉直）

- 目标：R881 的 forest 牌匾只有 341×77，详情页卡名被压到 11px。回到 R877 那一档高度，
  并把同一套口径铺到全部 6 类框。
- 做法（`tools/_gen4_frames.py`）：
  1. 图生图：以**原版** `art_src/2026-11-23_frames/<kind>.png` 为唯一输入，指令只做两件事
     —— 牌匾放大、月牙金线下方那两处缺口填成实心底色（其余一个像素不动）。
  2. 落位：整张等比拉伸到 728×878（不分段映射 → 叶纹/齿轮零变形）。
  3. 牌匾偏矮的（forest 132、enemy 137、common 144）再把**上边框整条纵向放大**到牌匾 160；
     已经够高的（mech 178 / shadow 192 / bard 165）原样不动。
     纵向缩放只拉 high 不动宽，所以卡图窗上沿下移、两侧边框的竖线位置一个像素不变 ——
     这是本轮唯一没有接缝的放大方式（试过三种：平色垫底会露块、克隆底纹会铺出镜像叶子、
     逐行复制会出现横条，全部弃用）。
- 落地结果（728×878 口径的纸面尺寸）：

  | kind | 牌匾 | 卡图窗 | 详情页卡名字号 |
  |---|---|---|---|
  | forest | 379×137 | 633×621 | **19**（原 11） |
  | mech | 569×152 | 649×616 | ≈21 |
  | shadow | 645×164 | 636×610 | ≈23 |
  | bard | 551×141 | 653×664 | ≈20 |
  | enemy | 567×136 | 640×601 | ≈19 |
  | common | 637×141 | 653×626 | ≈20 |

- `card_face.gd`：`FRAME_PLATE` / `FRAME_ART` 六条全部换新；左右两列按**卡面中轴严格对称**取值
  （素材里纸面中心比框中心偏 5~9px，写实测值会让费用/状态徽章镜像断言差几像素，R880 栽过）。
- 回归：engine 全通过 / reward 全通过 / smoke 77 / assemble 0 / traps 250 / trap_input 77 / fort_auto 55。
- 备份：旧素材 `art_src/2026-11-23_frames/_bak_r880/`；生成图 `_shots/frames_gen4/` `_shots/frames_gen5/`。
- 已知：common（`other.png`）那版出图铺满了画布，没有外侧留白 —— 卡面本来就整块贴合，不影响；
  但若以后要给卡加外发光，得先补一圈透明边。

## 9175 森林葬礼卡图重绘候选（2026-11-26）
- 使用卡图固定风格底，参考原 9175 的题材与 9045 的水彩表现。候选为 art_src/2026-11-26_9175_forest_funeral_v2.png，正式素材未替换。
- 已目视核验无字石碑、兔鸟狐及主体安全区。原图 1322×1190，接近卡窗 448:403，待选定后在真实游戏场景验证。
- git status --short --branch 执行被拒绝，无法确认已有修改或提交。未推送。

## 2026-11-26 R878 未闭环五张全量重绘（codex gpt-6.2-sol）

- 起因：R877 的隔壁产出整批判废后，五张卡（9090 偷袭 / 9093 连环戏法 / 9095 怒涛 / 9160 弹跳飞刀 / 9175 送葬）
  回到未闭环。用户要求「直接这几张全部出一批」，改用 `-m gpt-6.2-sol` 全量重出。
- 驱动：`run_codex_batch7.py`，串行五张，一次全过、无重试，合计 16 分 47 秒（330/121/181/153/222s）。
  批次目录 `art_src/2026-11-26_未闭环五张重绘_R878/`（prompts + raw + _batch.log + _progress.txt）。
- 参考图排位（关键）：**A 位 = 必须保留的那张，B 位 = 只取画风或姿态的同类定稿图**。
  9090/9093/9095/9160 → A=`assets/ui/class_cg_rogue.png`（角色设定），B 依次为 9119 起手式 v4 / 9272 连斩 v5 /
  9120 影袭 v4 / 9272 连斩 v5。9175 → A=`assets/pics/9175.png`（保概念）、B=`9045_疾风之力_v1`（给水彩画风）。
- 落库（448×404 RGBA）：9090 v6、9093 v4、9095 v4、9160 v5、9175 v5。
  备份 `art_src/2026-11-26_应用备份_r878/` + `_apply_r878.json`（sha256）。Godot --import 通过。
  起始版号刻意跳过 R877 判废号段（9090 v04/v05、9093 v03、9095 v03、9160 v04、9175 v04），避免台账里与弃用版混淆。
  注意：**总库版次与批次文件名版次不是一回事** —— raw 里是 v6/v4/v4/v5/v5，总库按「日期→原v→时间」重新顺排成 v04/v03/v03/v04/v04
  （判废版已被 REJECT 剔除、不占号）。查图时以 `_总库清单.md` 的版次为准，找原文件用表里的「来源批次」。
- 需求核对（逐条过）：9090 敌人背对、匕首插后腰、盾在远端手臂不接触刀身、无格挡火星；
  9093 同一刺客无克隆、四道弧光首尾相衔、落点分四处、无卡牌无魔法阵；
  9095 **无海无水无漩涡无地面圆盘**，纯刀光叠成排浪压垮敌人——「怒涛」按形容词处理，这条这次算落实；
  9160 仅一把刀、折线轨迹盾→弓手→枪兵、刀尖顺飞行方向；9175 无字碑 + 精魄兔/鸟/狐三只动物，无人类棺车马，画风转明亮水彩。
- **遗留共性问题**：四张刺客图的姿势都落在「矮身伏低、一手撑地、披风后扬」同一架势，成组看有量产感；
  且受单张角色 CG 参考限制，皮面质感偏厚涂，比 9119/9272 那批水彩重一档。要打散需下一轮为每张单独指定站姿。
- 提示词方法沉淀：①A 位永远放要保留的图，顺序颠倒画风会被 B 带跑；②禁项写成「正向目标形态 + 末尾禁项清单」，
  纯否定句无效；③改画风不在旧图上做减法，换一张本来就对的底图当 B 位；④结尾加一句「读图优先」的断言
  （如 `Action must read instantly: an unseen strike from behind, not a duel, not a block`）。
- 报告：`report/R878_未闭环五张重绘.html`（旧图 / 新原图 / 448 裁切三格并排 + 逐条核对表，图片内嵌）。
- 本轮未 git 提交。

## R883 去掉卡边「假外框」+ 费用/状态徽章贴卡框最外沿

店长两条口径：① 「不需要那个外框」——卡牌最外那一圈；② 「费用再往左，左侧与卡框最左边同线，
右边标记也要保持对称」。

### 那圈「外框」是什么（两个来源同时存在）
1. **纸底自带的深色边框**：`card_paper.png`（640×772）最外圈是深棕细线 + 内侧米色窄带，
   缩放铺满 728×878 后约 22px。R112 起它一直铺满整卡，所以卡牌最外永远有一道深色框。
2. **外框素材边缘的白色羽化**：图生图输出是白底，抠图只清了轮廓外的 alpha，
   轮廓自己那 1~3px 羽化像素仍是纯白 RGB（forest 左缘实测 x=23 α=138 `(255,255,253)`、
   x=24 α=255 纯白，再往里才是金属色）。R882 之前被纸色压着看不出来，纸底一内缩就露白线。

### 做法
- `CardFace._draw_paper()`（新，`draw()` / `draw_pick()` 共用）：源侧跳过纸底最外 4.5%
  （去掉深色边 + 米色带）、目标侧内缩到 3.6%×2.8%（六类外框的透明边缘最大值）。
  纸底可见部分本来就被牌匾 / 卡图 / 外框盖着，多缩几像素没有观感损失。
- `tools/_bleed_frame_edges.py`（新）：从所有透明像素向外扩 3 层，把贴着它的近白像素
  alpha 置 0；再对 alpha=0 区域做颜色扩散（14 轮邻域均值），避免缩放插值把白色平均回来。
  六张框各清掉 5.5k~14.3k 像素。**Pillow 13 的 `ImageDraw.floodfill()` 对
  `Image.fromarray()` 出来的 L 图不生效**（实测 unique 仍是 {0,255}），别再用它做连通域。
- 徽章位置（`cost_badge_center` / `affix_badge_center`）：
  圆心 = **卡框可见外沿 ± 一个半径**，即徽章外切沿与卡框最左边 / 最右边共线。
  「可见外沿」= 外框素材的不透明边，新增 `FRAME_EDGE_X` 表（各类框左右透明内缩，
  取 max(左,右) 保证费用与状态严格镜像）。
- `name_box()`：让位量从「一个半径」改成「徽章实际压进纸面的量」——
  徽章移到框沿后基本不再压纸面，卡名可用宽度随之变宽（排版仍居中、字号仍由纸面高封顶）。

### 落地数值（728×878 口径的透明内缩，左右对称）
| kind | 内缩 | `FRAME_EDGE_X` |
|---|---|---|
| bard | 12 | 0.0165 |
| enemy | 18 | 0.0247 |
| forest | 25 | 0.0343 |
| mech | 16 | 0.0220 |
| common | 0 | 0.0000 |
| shadow | 15 | 0.0206 |

### 回归
engine 全通过 / reward 全通过 / smoke 77 / assemble 0 / traps 250 / trap_input 77 / fort_auto 55。

### 备份
素材原版：`art_src/2026-11-23_frames/_bak_r883/`（12 个文件 = 6 类 × 普通 + compact）。

## R884 卡框白底透明化（卡牌四周那圈白色底板）

店长口径：「现在卡片底根本不是透明的，是白色的，改成透明的去掉那个白底边」。

### 根因（在 `_gen4_frames.py` 的 alpha 重建里）
R882 重建 alpha 时只认两种像素：**卡图窗**置 0、**框外纯白**（`all(RGB) >= 244`）置 0，
其余一律 255 —— 于是生成图白底里凡是不够白的部分全被当成「框外深色描边」保留成不透明：

| kind | 残留位置 | 实测值 |
|---|---|---|
| bard | 顶部整条 | 顶行 `(238,231,231) alpha 255` |
| common | 顶部 + 左右 | 左上 `(251,250,252) alpha 255` |
| enemy | 顶部整条 + 底部 | 顶行 `(248,247,243) alpha 255` |
| shadow / mech / forest | 顶部 + 四角外侧 | 同上，量级 9.8k~23.5k px |

R883 只清了「贴着透明区的 3 层近白羽化」（`_bleed_frame_edges.py`），40 行厚的白带完全没动。

### 做法
`tools/_fix_frame_alpha.py`（新）—— 不再靠「够不够白」猜，改成**背景连通域**：
1. 背景候选 = 低饱和亮色（`min(RGB) >= 225` 且 `S <= 0.12`）。卡框本体是米黄（common S≈0.21）
   / 金线（S≈0.5）/ 珐琅色，全在判据之外；框内银色高光虽低饱和，但被描边围住、
   与画布四边**不连通**，不会误伤。
2. 只取与画布四边相连的那块（真正的「外部背景」），alpha 置 0。
3. 沿新边界再清 3 层近白羽化；4. 对 alpha=0 区域做 14 轮邻域颜色扩散（防缩放把白 RGB 平均回来）。
   六类各清 9.8k（forest）~57.5k（enemy）像素。

同时在 `_gen4_frames.py` 里把同一判据写进 alpha 重建（原 `alpha[outside & (a.max(axis=2) < 244)] = 255`
那行删掉），以后重跑 gen4 不会再长出白底。

### 验证
- 素材侧：六张（含 `_compact`）四边 `alpha max == 0`；棋盘格预览 `_shots/r884_after_check.png`
  与左上角 3 倍放大（`_shots/r884_after_zoom_common_tl.png` / `_bard_tl.png`）确认卡框轮廓完整、
  金/银描边无缺口。
- 游戏内：`_shots/r863_card_style.png`（手牌 99×119 / 战场 66×80 / 详情 198×238 三档）
  卡牌四周已无白色底板，直接叠在深色背景上；详情行 2 倍特写（`_shots/r884_detail_left|right.png`）干净。
- 回归：engine 全部通过 / reward 26 / assemble 0 / traps 250 / trap_input 77 / fort_auto 55 /
  rngsplit 22 / smoke 77 / content 15 / mod 37 / bgm 39 / mana 通过。
  （`_verify.py` 汇总里的 engine `1✗` 是 `test_engine.gd` 源码里 `"✗ 仍然是结算抢在演出前"`
  这条字面字符串被符号计数数到，套件自身结论是「全部通过」，非本轮引入。）

### 备份
素材原版：`art_src/2026-11-23_frames/_bak_r884/`（12 个文件）。

### 追加：就绪光环与格底数值条的层级（同日第二轮）

店长口径：「现在蓝色光圈会被战场边缘和黑色数值条压住。改掉。另外，注意场地的燃烧等等效果
不要影响到看黑色数值部分的数值。」

两个现象同一个病根：**绘制层级**。

| 现象 | 根因 |
|---|---|
| 青色就绪环被黑条切成几段 | `_draw_ready_aura()` 写在 `_draw_board_unit()` 里，紧接卡面 —— 之后 `CardFace.draw_cell_stats()` 把黑条压上来 |
| 就绪环被战场边框切 / 与上下邻格的环咬成一片 | 环是**正圆**，半径取卡对角线一半（≈52）再外圈外扩，直径 110+ > 格子高 88，纵向必然溢出 |
| 燃烧 / 转阶段 / 光带一过，黑条上的数字糊掉 | 数值条同样画在卡层，上面还有 `_draw_rev_fx` / `_draw_flames` / `_draw_breaths` 等整屏特效 |

做法：
- 数值条整体搬出 `_draw_board_unit()` → 新函数 `_draw_board_stats()`；就绪环同样搬出 →
  `_draw_board_ready_auras()`。两者在 `_draw()` 里排在 `_draw_shield_fx()` **之后**
  （即所有战场特效、遮罩、边框之后），用 `_begin_board_transform(_shake_cur)` 回放一次
  棋盘变换保证坐标一致，画完 `draw_set_transform(_shake_cur, …)` 复位。
- 环由**正圆改贴卡椭圆**（`_ellipse_ring()`，`draw_polyline` 自绘）：`rx = BOARD_CARD_W/2 + 13`
  （46）、`ry = CELL/2 - 1`（43）—— 两个都小于格子半宽/半高，整环落在格内，不再越界、
  不再与邻格相咬；卡 66×80 的四角仍在椭圆外，不会被切角。
  ⚠️ 不能用 `draw_set_transform` 缩放一个正圆：线宽会跟着被压成椭圆宽（竖 4px / 横 2.2px）。
  ⚠️ 正圆在这个格子里**没有解**：缩到不溢出（半径 ≤44）就会切掉卡的四角。
- 空单位判定：`iter_board()` 不过滤 null，新函数里补 `p == null → continue`
  （`_draw_board_cards()` 那一层靠调用方保证，新函数不沿用这个假设）。

验证：`_shots/r863_r884final.png`（实机 1280×720，六行满场）环完整不越界；
`_shots/r863_r884flames.png`（`--flames` 注入四团火，t≈0.35 火焰最大帧）黑条数字
`3/1/2/30`、`4/1/2/18` 清晰压在火舌之上。回归 engine / smoke 77 / traps 250 /
trap_input 77 / fort_auto 55 全通过。

已知：嘲讽 / 冰封 / 眩晕等**状态环**仍走旧口径（正圆、卡层），本次未动 ——
它们的半径各自不同，要统一得逐个调参，等店长确认。

## 2026-11-26 R878 弹跳飞刀 v6

- 目标和范围：用内置 imagegen 局部重绘飞刀与轨迹，按「指尖 → 圆盾 → 弓手护腕 → 枪兵胸甲」连成三段，单刀位于第二段。输出为 art_src/2026-11-26_未闭环五张重绘_R878/raw/9160_弹跳飞刀_v6.png（候选卡图）。
- 验证：人工查看出图全图，三段连续、左右接点可见，飞刀朝向弓手。Get-FileHash 确认仓库副本与生成文件一致。保留约 448:403 的参考构图，未跑游戏内验收。
- Git：git status --short --branch 在当前环境被拒绝执行，提交和推送未完成，外部改动状态无法确认。后续可在 Git 可用时检查差异并按文件提交；如采用候选图，再进游戏核验。


## 2026-11-26 R878 「偷袭」右手和匕首候选

- 目标：以 v6 为底稿、职业 CG 为角色参考，使用内置 imagegen 局部修正右手握姿和匕首轴线。
- 修改范围：新增 raw/9090_偷袭_v7.png 候选。正式素材和场景未改动。
- 验证：目检方图及握姿，短刃在肩背甲边缘收住，与用户指定的下背位置有差异。生成图与工作区副本的 SHA-256 已比对。未进行正式场景验收。
- 下一步：如需正式替换，先确认刀刃遮挡位置，再检查 448:403 卡窗与实际场景。
- 提交：git status --short --branch 启动 git.exe 时被拒绝，未能核查外部未提交改动或创建提交。当前 HEAD 指向 main，未推送。

## 2026-11-26 R879 两张定点修正（匕首结构 / 飞刀轨迹）

- 起因：用户指 9090「匕首画的不对」、9160「轨迹应该是有始有终的一次多段，而不是分立的」。
- 批次 `art_src/2026-11-26_轨迹与匕首修正_R879/`，驱动 `run_codex_batch8.py`（新增 `--only` 参数）。
- 做法：上一版当第一参考图 A 锁构图与人物，提示词先写 `KEEP EVERYTHING FROM REFERENCE IMAGE A … ONLY REPAINT ...`，
  再单独描述要改的那一件东西；B 位放角色 CG 锁外观。
- 9090 v7：把匕首当「一根直线」重述 —— 刀身 / 护心 / 握柄同轴且与小臂同线，柄尾在小指后、护手贴拳面、
  刀刃自拳正前方笔直伸出，可见部分到甲缝为止。入库后握姿与刀形读得通，不再是「握棍、刀从护手斜生」。
- 9160 v6：要求「一笔画连通」——从指尖出发，三段两折，每段在撞击点物理接上下一段，折点必须落在物体表面，
  终点扎在第三名敌人身上，中途不许断口；三个落点写死为左盾兵圆盾 → 弓手皮护臂 → 右侧枪兵胸甲。
  入库后一条线从指尖连到右兵肩甲，四处撞击有火星。
- **踩坑（重要）**：9090 首轮两次被模型拒绝，日志原文
  `我不能按指定的护甲缝隙和刺入深度绘制这一击` —— 提示词写了「没入三分之二」「血顺着甲缝流下」触发内容限制。
  删掉深度与血的描述、只写「可见部分到甲缝为止，其余没入阴影」后同张一次过。
  **画受伤、刺入类画面：写可见部分，不写伤情。**
- 应用：2 张 448×404 入 assets/pics/，备份 `art_src/2026-11-26_应用备份_r879/` + `_apply_r879.json`。
  总库 908 → 910 张，9090 采用版 → 总库 v05、9160 → 总库 v05（raw 里分别为 v7 / v6，两套编号不同源）。
- 报告：`report/R879_匕首与轨迹修正.html`（上一版 / 修正后 / 关键部位放大 / 入库效果 四格 + 问题-改法-现在三行表）。
- 本轮未 git 提交。

## 2026-11-26 偷袭卡图 v06

- 目标与范围：用内置 imagegen 重绘 9090 偷袭，按卡图固定风格块出图。新增 `art_src/卡图资源总库/9090_偷袭_v06.png` 作为候选。
- 验证：目视确认匕首、血迹和瞄准线均未出现，弩箭仍在弩上，刺客面向右侧背行的守卫。按 448:403 居中裁切范围核对，人物面部、弩和守卫头盔均保留。守卫仍偏右，后颈未落在正中央。
- Git：`git status --short --branch` 两次均被系统拒绝执行。当前无对应提交，未推送。
- 下一步：候选定稿后接入正式素材并在实际卡牌场景核验。

## 8057 榴弹击手暖色重绘候选

- 目标与范围：使用内置 imagegen 按卡图风格底重绘，候选见 art_src/卡图资源总库/8057_榴弹击手_暖色重绘.png。
- 验证：目检方图，448:403 中心裁切范围内保留罐体、机械爪、头部和双脚。候选未接入正式场景。
- Git：git status --short 被环境拒绝，未核实其他工作区改动，未提交或推送。后续可在 Git 可用时核对状态并提交本图与本条交接记录。

## 2026-11-26 弹跳飞刀 v06 卡图候选

- 目标与范围：以 v05 为底图局部重绘飞刀和轨迹，新增 art_src/卡图资源总库/9160_弹跳飞刀_v06.png。
- 验证：目视检查盾面、弓手护腕和胸甲的接触顺序及唯一飞刀的末端位置。起点沿伸出的投掷手指缘与高光相接。Get-Item 确认 PNG 已落盘。
- 已知问题与下一步：git status --short --branch 返回拒绝访问，未能确认工作树或提交。恢复 Git 后核对并仅提交候选图及本条交接。
- 对应提交：未提交、未推送。


## 2026-11-26 R881 机械之心 21 张旧画风替换

- 来源：`art_src/卡图更新工作清单.md` 第三节 P1 机械之心 21 张。出图委托 codex（`codex exec --json -i 底图…`，prompt 走 stdin，7897 代理），模型 `gpt-6.2-sol`。
- 批次：`art_src/2026-11-26_卡图机械之心替换_R881/`（`_prompts_r881.py` 21 条提示词、`prompts/` 归档、`raw/` 1254² 原图、`_log_*.jsonl`、`_review.html` 三格验收页）。
- 风格口径：统一转「暖象牙 + 古铜黄铜 + 水彩」，去掉原图的冷蓝灰塑料与青色灯带，与 batch01/batch02 的机械卡同源。
- 底图判定（逐张核过 21 张原图后修正）：8060 底图是白衣人、8072 底图是白衣女性、9143 底图是实验室女性 —— 三张改「人→机体」硬约束；8074 底图是带卡框和中文数值的成品卡截图、9170 底图是白底产品图 —— 这两张撤掉底图，改纯风格参考（避免把卡框/白底棚拍带进画面）。
- 结果：21/21 一次通过（9166 首轮空返一次，重试成功）；1254×1254 原图 → 中心裁切 → LANCZOS → 448×404 RGBA 写入 `assets/pics/`，旧图备份 `art_src/2026-11-26_应用备份_r881/`（含 `_apply_r881.json` 记录覆盖关系）。
- 常见坑（已写进 `_run_r881.py` 的 CONSTRAINT 段）：`codex exec` 是完整 agent，不加约束会顺手改 `HANDOFF.md`、往 `卡图资源总库` 丢副本、跑 `git status`。每次调用前先声明「只出一张图、不许动任何其它文件」即可，单张耗时也从 340s 降到 110~160s。
- 未做：清单与总库台账重跑、总库收录（新图暂只在批次 raw）、git 以外的验收截图。

## 2026-11-26 偷袭卡图 v09

- 目标与范围：用内置 imagegen 重构帘后偷袭场景，按卡图固定画风生成方图，新增 art_src/卡图资源总库/9090_偷袭_v09.png，供候选评审。
- 验证：Get-FileHash 核对源图与仓库副本；目检红眼、手弩与守卫落在 448:403 居中裁切的可见范围。
- 已知问题：画面右侧开口由门框界定，宽于原提示词的一线帘缝。git.exe 执行被拒，无法核查工作树或提交。
- 下一步：确认采用该候选图后，再通过实际卡牌场景验收。对应提交：暂无。


## 2026-11-26 R885 机械之心四张按店长口径修正

- 口径（用户）：8057 榴弹击手有炮管，不该用手投掷；8060 代达罗斯、8072 谟涅摩叙涅是「人形」；8075 量产型谟涅摩叙涅改为「类数据库的装置」。
- 批次：`art_src/2026-11-26_R885_机械之心四张修正/`，模型 `gpt-6.2-sol`，21 张那轮的批次目录原样保留。
- 8057：改为炮管发射 —— 弹丸刚出膛、炮口压力环、全身被后坐顶住、双手抱炮（画面里没有任何手投动作）。
- 8060 / 8072：从「非人形机械」改回「人形机神」——约七头身、黄铜/青铜装甲、象牙瓷面甲、琥珀镜带，无皮肤无头发；8060 背后三只工具臂，8072 裙片 + 环绕卷轴。
- 8075：全新设计成数据库装置 —— 抽屉阵列（8×6）、圆形选号盘、双卷轴喂纸、玻璃卡片格、指示灯，明确非人形、无头无臂无腿。
- 8072 连废两版：模型两次都画成「红斗篷少女在走廊射光」的固定构图（与 R881 里 8060 首轮误绘同款）。最后改成「拿它自己 R881 那版当底图 + 显式七头身比例 + 构图改成 3/4 静止站姿」才成。两版废图留在 `raw/_discarded/`。
- 入库：4 张 1254² → 中心裁切 → LANCZOS → 448×404 RGBA；上一版（R881 那版）备份 `art_src/2026-11-26_应用备份_r885/`。

## 2026-11-26 弹跳飞刀 v09 候选
- 目标与范围：以 v08 为底图、暗影刺客选人 CG 为角色参考，通过内置 ImageGen 局部重绘飞刀和光带。候选文件为 art_src/卡图资源总库/9160_弹跳飞刀_v09_候选.png。
- 验证：目视检查生成图。两处折返、刀柄中部终点、旋转残影及金色旋转弧可见。第一段光带靠近手背，未精确接到指尖。
- 下一步：精修光带起点后再验收。
- 提交：未提交或推送。git status --short --branch 被环境拒绝执行，无法确认工作区原有修改。


## 2026-11-26 R887 人形机神降机器感（8060 / 8072）

> 编号说明：批次原按 R886 建，与同日 16:41 另一会话的「偷袭掩体与飞刀自旋_R886」撞号，已整体改为 R887；对方 `应用备份_r886/_apply_r886.json` 已用 git 恢复原样。

- 口径（用户 17:33）：R885 那版「机器感太重」。点名三张成品参照 —— 赫菲斯托斯 9135、俄倪厄 9132、机械之心 CG（`assets/ui/class_cg_mech.png`）。
- 三张成品的共同点（本次提取的硬标准）：**人本身就是完整的人** —— 皮肤、头发、睫毛、表情都在；机械感只落在护具（护腕/肩甲）、工具臂、作坊道具与局部装置（臂环、耳侧小件）上。它们全都不穿全身甲、不戴面甲、不遮头发。
- 改法：R885 版当底图保住场景与道具（作坊/工具臂、档案厅/卷轴环），提示词顶层加 `HUMAN_RULE` 段 —— 皮肤要可见、头发要一根根画、脸要有人的五官、机械只许「几件装备」；负面词加 `full-body metal plating / porcelain mask face / glowing eye-slit visor / faceless head`。
- 新增 `HUMAN_REF` 参考：拿 `9135_赫菲斯托斯_v04.png` 当「人味尺度」标尺（只借皮肤/毛发/面部的人类质感比例，明令不许借它的角色、配色、服装、构图）。这条比纯文字约束管用。
- 结果：8060 / 8072 各一次通过，146s / 170s。1254² → 448×404 入 `assets/pics/`，R885 版备份 `art_src/2026-11-26_应用备份_r887/`。
- 8060：银白长发工匠少女，皮肤脸手全露，皮革围裙 + 黄铜护腕 + 左臂一道细铜接缝，背后三只工具臂（锤/钳/卡尺），双手捧发光的黄铜心脏。
- 8072：银白长辫、象牙长裙 + 灰玫瑰腰带、上臂黄铜环，铜环悬卷轴在肩后，手抱卷轴匣，档案厅无旁人。


## 2026-11-26 R889 代达罗斯改正为男性

- 口径（用户 18:44）：代达罗斯是男性。R887 那张画成了女性工匠，重画。
- 人味口径不变（赫菲斯托斯 / 俄倪厄 / 机械之心 CG）。男性人物质感的参考换成 `9130_赫利俄斯_v02.png` —— 那张是「上身裸肤 + 局部装甲」的男性人形机神，正好当男性人肉的标尺（同样只借肤质与肌肉处理，不借角色/甲型/构图）。
- 写法要点：
  - 外型写死 —— 三十出头、宽肩厚颈、平胸、肋骨收腰、粗前臂带血管与旧烫疤、方手方指节。
  - 脸写死 —— 方下颌 + 深色胡茬、鼻梁断过一次微歪、粗直眉、左眉一道浅疤、眼尾纹、专注时半笑。
  - 头发写死 —— 砂褐短发两鬓泛灰，向后推，颈后汗湿，额前落一缕。
  - 反向硬约束 —— `No female figure, no feminine silhouette, no long flowing hair on the subject`，并在正段落里重复「若可读成女性即错」。
- 结果：一次通过（186s）。机械件与 R887 同口径：右前臂铰链黄铜护腕、左肩肩甲、左前臂一道细铜接缝、背后三只工具臂。1254² → 448×404 入 `assets/pics/8060.png`，R887 女性版备份 `art_src/2026-11-26_应用备份_r889/`。

## 2026-11-26「偷袭」9090 门帘构图候选

- 目标与范围：使用内置 image_gen，以 v06 为场景参考、选人 CG 为角色参考，新增 `art_src/卡图资源总库/9090_偷袭_v10.png`，供选图确认。
- 验证：目视检查方图和 448:403 居中裁切范围。红眼、双手、弩与守卫仍可辨认。开口比要求的窄缝宽，前托手靠近光影交界。
- 下一步：确认候选后再决定是否收窄门缝或接入正式卡牌。
- 对应提交：Git 可执行文件启动时被拒绝访问，无法核验工作树或提交。本轮未推送。


## 2026-11-26 R893 俄倪厄 9132 加外置骨骼机甲

- 口径（用户 18:50）：给俄倪厄加机甲，参考「闪燕」那样的外置骨骼。
- 闪燕考据（已查证，Kotobukiya FAG Stiletto / Stylet XF-3，岛田文金设计）：原设是**空战型**机体，设计语言是「轻」——薄、透、有翼，不是重装。核心是「素体 + 外骨骼」：人是素体，骨架在外面**挂着**装甲与武器，不是把人包进封闭甲壳。官方 Exosuit Unit 说明里也写明是「給 FAG 穿上外骨骼動力裝甲」的连接结构（腰挂、背部臂、腿部支架、手臂控制臂）。
- 本卡提取的设计语言：背后 T 型中心柱 + 多喷口、肩后开放式肩架 + 窄薄翼、腰侧矢量推进器、腿部骨杆支架 + 鸟距式机械高跟、可分离浮翼、关节外露见销与铰接。
- 落地口径：俄倪厄本人一笔不动（白发兽耳 / 高马尾 / 蓝眼 / 白夹克深红条纹 / 工装裤护膝 / 战术靴 / 短剑 / 大尾巴），只在外面加骨架子；配色改成机械之心族的暖象牙 + 黄铜 + 深红点缀，**不取闪燕的白蓝塑料配色**。
- 硬约束：`No sealed armour suit / no full-body plating / no helmet / no visor / no mecha head`，头部完全裸露；骨架在尾根留干净空隙（尾巴自由）；她的衣服必须从骨架缝隙里可见。
- 结果：一次通过（283s）。1254² → 448×404 入 `assets/pics/9132.png`，旧图备份 `art_src/2026-11-26_应用备份_r893/`。
- 可复用点：这套「素体 + 骨架外挂」的部件清单（Backbone / Shoulders / Hips / Legs / Left arm / Tail gap / Detail rule）可直接搬到同族其他卡。

- 归档说明：本批 12 个文件（批次目录 + 应用备份_r893 + assets/pics/9132.png + 本段 HANDOFF）实际落在提交 `dfd21fbe`（信息写的是「R892 偷袭去掉抓帘的手」）—— 并行会话执行 `git commit` 时把当时暂存区里本批的文件一起带走了。内容完整无误，仅提交信息不对应。未 amend，保留原历史。

## 偷袭卡图 v12 重绘

- 目标与范围：以 v11 为构图参考，以暗影刺客选人 CG 为角色参考，使用内置 imagegen 和卡图固定画风块生成候选图。新增同目录 raw/9090_偷袭_v12.png。
- 验证：目视检查方图，确认短银发、深色合身上装、双手持弩、右拇指贴在外侧木面，关键区域处于 448:403 居中裁切范围内。袖口褶边在护腕两端均有可见部分。
- 下一步：如采用候选图，在实际游戏卡图窗验收。
- 提交：当前环境拒绝执行 git.exe，未能检查工作树状态或创建提交。未推送。


## 2026-11-26 R895 机械之心 6 张：提示词改由 codex 自写

- 口径（用户 19:06）：归档到游戏；继续补图；**提示词也要求 codex gpt-6.2-sol 写**，不只让它生图。
- 工作流：`art_src/2026-11-26_R895_codex自写提示词/_gen_by_codex.py` —— 只给 codex「卡资料 + 族内母版 + 风格锚 + 硬设定 + 四段式提示词骨架（STYLE / SUBJECT / SETTING&LIGHT / NEGATIVE）」，正文由它自己写；要求它把写好的提示词全文回在回复的 `PROMPT:` 段，脚本从 jsonl 里抓出来存 `prompts/<卡号>_<卡名>.txt` 留档（每张 2200~2400 字）。
- 本批 6 张（均一次通过）：
  - 9131 量产型俄倪厄：外骨骼降到肩背支架 + 腰环，素亚麻制服、表情平淡，背景一列同样量产型 → 呼应「总是还有一个」
  - 9138 量产型赫菲斯托斯：原版三只工具臂全去掉，改两只手 + 一把钳；帆布围裙打补丁、铁箱炉、台面一排相同成品
  - 9136 赫卡同克瑞斯：**旧图是穿科幻甲的男人**，整张重画 → 暖铜三首犬，青绿玻璃核心是全卡唯一冷色（并写明不要灯带），孤身守空岗
  - 9133 量产型赫卡同克瑞斯：**旧图是方形装甲箱**，重画 → 灰哑冲压件、三头齐平、平板耳、琥珀小灯、侧挂备用甲板
  - 9140 赫尔墨斯：**旧图是抱臂壮汉 + 橙色科幻背景**，重画 → 男性信使，踝与太阳穴小铜翼（不是头盔，头脸全裸）、双翼信使杖
  - 9141 阿斯克勒庇厄斯：**旧图是白大褂医生拿水晶**，重画 → 男性医神，单蛇铜杖，掌上悬叠六七片白铜护甲片表现「护甲积攒未花」；白铜刻意做成族内唯一冷金属
- 参考口径：人形机神用同族母版（9132 / 9135）+ 男性人物质感锚（9130 赫利俄斯）；旧图内容本身错的（9133/9136/9140/9141）一律不拿旧图当底图，只做纯质感锚。
- 归档：链路已重跑，总库 963 文件 / 324 卡；清单 待替换 43 → 37，已完成 297。

## 偷袭卡图 v13 候选

- 目标与范围：以 v12 为构图参考、以暗影刺客选人 CG 为角色参考，使用内置 imagegen 生成方形候选。仅新增 raw/9090_偷袭_v13_候选.png 和本条交接。
- 验证：人工查看生成图，双手都连接袖口，右拇指在木托近侧可见，部分手指被遮挡，无法逐一确认五指。Get-Item 确认 PNG 已落盘。
- 下一步：若五指全部可数是入选条件，需继续调整手部。候选尚未接入游戏。
- 提交：git status --short --branch 执行时系统拒绝运行 git.exe，未提交或推送。

## 2026-11-26 旋刃飞刀卡图

- 目标与范围：生成单把半扭转飞刀的水彩卡图。交付 art_src/spinning-dagger-card.png，未指定卡牌绑定。
- 生成：内置 imagegen，原样使用卡图固定风格底，再调整匕首角度与留白。
- 验证：目测方图，整把匕首位于中央 80%，448:403 中心裁切保留完整轮廓。匕首约占画面高度 40%，轴线约 30°。
- 提交与下一步：git status 执行被环境拒绝，.git 为只读，未提交、未推送。可在有 Git 写权限时按文件显式提交。

## 2026-11-26 R884d 八种状态环统一椭圆 + 提到读数层（店长口径「全修复」）

**问题（R884c 出图查出来的）**：除就绪青环与免伤六边形力场外，嘲讽 / 冰封 / 眩晕 / 沉睡 /
铸造 / 屏障 / 承伤 / 可发动 八种环仍是**正圆 + 画在 `_draw_board_unit()` 卡层**：
半径普遍取卡对角线一半（≈52）→ 直径 110+ > 格子高 88，纵向必然溢出，最上排冲出战场边框、
同列上下相邻两张互咬；且之后绘制的黑底数值条会把环切成一段一段（与 R884b 修就绪环前同一个病）。

**做法**

| 项 | 原来 | 现在 |
|---|---|---|
| 形状 | 正圆 `draw_arc(center, base + …)` | 贴卡椭圆 `_ellipse_ring()` / `_ellipse_arc()` |
| 半径 | 卡对角线一半，逐环各算 | 共享常量 `AURA_RX = READY 口径 46.2` / `AURA_RY = 43` |
| 层级 | `_draw_board_unit()` 卡层 | 新 `_draw_board_state_auras()`，在 `_draw_board_stats()` 之后 |
| 眩晕星点 | `center + Vector2(cos,sin) * (r+6)` | `_ellipse_point(center, rx+4, ry+1, a)` |

- 新增 `_ellipse_arc()`（椭圆弧，`draw_arc` 只有正圆）、`_ellipse_point()`；
  `_draw_guard_aura()`、`_draw_shield_aura()` 把原来内联在 `_draw_board_unit()` 里的两段抽成函数。
- 眩晕的整卡摇晃偏移（`sin/cos` 1.6 / 0.7px）在总入口里**补回**：原来写在
  `_draw_board_unit()` 的 `center` 上，挪层不补，环会脱开正在发抖的卡。
- 「可发动」的 callout 一起挪（`_draw_activate_callout(center, BOARD_CARD_W, BOARD_CARD_H, sel, cell)`），
  `test_engine` 的 R658 断言同步改成新调用形态。
- 免伤力场**不动**（贴卡框素材、尺寸跟卡走），仍留在 `_draw_board_unit()`。

**验证**：`test_engine` 新增三条 R884d 断言（椭圆半径 < 格子半宽/半高、总入口排在读数层之后、
`_draw_board_unit()` 里不再出现六个环函数），全通过；`_verify.py` 全套见提交时输出。
出图：`_shots/r884fx_states.png`（八种状态同屏）、`r884fx_activate_sel.png`、
`r884fx_combat.png`（龙息糊住卡面但数值条清晰）。

**代价**：椭圆横向比卡宽 13px（视觉上比正圆「扁」），与 R884b 就绪环比例一致 —— 这是
「整环落在格内」的唯一解，正圆在该格子尺寸下无解。
