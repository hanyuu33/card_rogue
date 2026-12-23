extends Control
## 对战主界面（Godot 副本）—— 布局与 Python/tkinter 版 1280x720 设计一致。
##
## 交互与 tkinter 版保持一致：
##   * 点手牌选中 → 点自己半场空格上场；双击/再点法术直接使用
##   * 点自己单位 → 绿色可移动 / 红色可攻击 / 深红打 HP 高亮
##   * 寒冰护盾需要选目标：紫色高亮所有战场单位，点一个结算
##   * 右键 / 点空白取消；「回合结束」后敌方 AI 逐单位行动
##
## 窗口缩放由 Godot 的 canvas_items 拉伸模式天然支持，无需手工适配。

# ------------------------------------------------------------ 布局常量（设计坐标 1280x720）

const UiTheme = preload("res://scripts/ui_theme.gd")
## R577d：战斗道具格排版的唯一口（纯静态脚本，故意不写 class_name）。
const RelicBarLayout = preload("res://scripts/relic_bar_layout.gd")
## R577f：光效参数唯一口（同样无 class_name，显式 preload headless 才读得到）。
const RelicFx = preload("res://scripts/relic_fx.gd")
const ScrollHint = preload("res://scripts/ui_scroll_hint.gd")
const MapBridge = preload("res://scripts/map_bridge.gd")
const UiRoll = preload("res://scripts/ui_roll.gd")
const UiPop = preload("res://scripts/ui_pop.gd")
## R655：ESC 菜单「设置」= 设置页浮层（`open_overlay`）。preload 而非 load：
## 设置页与 battle 无循环依赖（它只 preload ui_theme），编译期就能查错。
const SettingsScene = preload("res://scripts/settings_scene.gd")
## R474：卡牌入组演出（浮起 → 停住 → 收进卡组堆）。**故意没有 class_name** ——
## 同 ui_theme.gd：全局类缓存只能由编辑器重建，headless 回归读不到它。
const UiCardGrant = preload("res://scripts/ui_card_grant.gd")
const UiDrag = preload("res://scripts/ui_drag.gd")   # R405：滚轮 / 触屏拖动 的唯一口
const CardInfoBoxes = preload("res://scripts/card_info_boxes.gd")
## R386：战场对话气泡（自绘，见该文件头部的设计与时间轴说明）
const SpeechBubble = preload("res://scripts/speech_bubble.gd")

const AI_STALL_LIMIT := 8                # R400：同一单位连续排在队首这么多拍 → 强制跳过
const WINDOW_W := 1280.0
const WINDOW_H := 720.0
const CARD_W := 63.0
const CARD_H := 76.0
## R863：**格子高度收回可视窗内 —— 战场不再需要滚动**。
##   店长口径「格子上也不再需要显示 ↑/→ 标记（现在有可行动效果了）……可否减小格子，
##   减小到不需要滚动就可以显示完整战场」。
##   · 纵边 `CELL` 86 → 6 行 = 516，加外框上下带（12 + 8）= 536 ≤ 可视窗 540
##     → `_grid_scrollable()` 恒假；滚轮 / 拖动 / 收场停在半场的旧行为全部退化成 0；
##   · 横边 `CELL_W` **保持 124**：左沿 404（效果区右沿 398 + 6px）、右沿 776
##     —— 右栏（敌方效果区 / 敌方 HP / 道具栏 / 牌库）一像素不动；
##     卡宽 66 居中，左右各约 29px 是战场底纹，读起来是「格位」而不是「卡片挨着贴」；
##   · 战场卡不再与格子等比：卡高 = `BOARD_CARD_H`（80），比格高小 6px，
##     空出的下沿正好给**格底数值条**（`CardFace.draw_cell_stats()`）。
##   · ⚠️ 上下边框带同步收窄（16/10 → 12/8）：带宽也计入滚动范围，
##     带宽不收就会「内容塞得下、但差值 > 0.5px」→ 又变成可滚 2px 的假滚动。
##
## R872：**手牌下沉 12px，换战场 12px** —— 店长口径「新式卡图高度降低了，可以把手卡位置
##   降低 10% 卡高，之后多出来的空间用于扩充 3x6 的战斗区域」＋「下移，底边看不到无所谓」。
##   · 手牌卡高 119 不变，整组下沉 `HAND_CROP_BOTTOM` 12px（≈ 10% 卡高）：卡顶 601 → 613，
##     卡底沉出窗口 12px。**这一条推翻了 R843「属性栏完整可见」**：属性栏下沿约 5px 看不见
##     （卡底 6% 纯留白先被吃掉 ≈7px），店长已确认接受；要恢复就 HAND_CROP_BOTTOM 改回 0；
##   · 战场可视窗 `GRID_H` 540 → 552（下沿 592 → 604）、`CELL` 86 → 88：
##     6 行 528 + 外框带（12 + 8）= 548 ≤ 552，仍是「一屏装得下、不滚动」，
##     格子纵向净增 2px（124×86 → 124×88）—— 腾出来的空间真的用掉了，不留空白条；
##   · 战场卡 `BOARD_CARD_H` 保持 80（格高 88 − 上下各 4px，缝比 R863 略宽 1px）；
##   · 手牌抬手后卡顶 603 仍高于战场下沿 604 —— 不变量只剩 1px 余量，别再调大抬手或底板。
const CELL_W := 124.0
## R872：86 → 88。横边不动（右栏 / 道具栏一像素不挪），纵向把 R872 手牌下沉腾出的 12px 吃干净。
const CELL := 88.0
const TAP_W := CARD_H
const TAP_H := CARD_W
const PANEL_LIFT := 44.0
const EE_POP_W := 768.0
const EE_POP_H := 540.0
const EE_TEXT_HW := 178.0   # R718：168 → 178（三阶段说明搬进效果卡后正文 7 行，旧宽只能塞到 12px）
const EE_TEXT_HH := 145.0   # R718：126 → 145（同上；虚空门 r=225，最外侧字半径约 220）
const EE_POPUP_SEC := 5.0
const RELIC_PANEL_W := 860.0
const RELIC_P_NAME := 16          # 名称字号
const RELIC_P_DESC := 13          # 说明字号（悬浮提示是 12）
const RELIC_P_ROWH := 24.0        # 名称行高
const RELIC_P_LINE := 17.0        # 说明行高

const BattleHudMaterial = preload("res://scripts/battle_hud_material.gd")
const GRID_X := 404.0
const GRID_Y := 52.0
const GRID_W := 3.0 * CELL_W
const GRID_H := 552.0               # **可视窗**高度（R872：540 → 552，下沿 592 → 604）
const GRID_CONTENT_H := 6.0 * CELL  # R872：528 + 带 20 = 548 ≤ 552 → 整块战场一屏可见，不滚动
## R863：战场卡的尺寸改由**格高**决定（不再是「格宽 ÷ 102」的等比放大）——
## 新卡框的卡名框在顶部、卡图铺满整卡，高度才是它最要紧的一维：
##   · 卡高 80 = 格高 88 − 上下各 4px（R872 格高 +2、卡高不动 → 缝略宽），
##     相邻格之间留出可辨认的缝；
##   · 卡宽 = 80 × 63/76 ≈ 66.3（**锁死卡面比例**，不随格子变形）；
##   · 卡底 3px + 格底 12px 数值条在 `_cell_rect()` 里画，不吃卡高。
const BOARD_CARD_H := 80.0
const BOARD_CARD_W := BOARD_CARD_H * (CARD_W / CARD_H)
## 兼容口：老调用方（`HAND_CARD_H / BOARD_CARD_H` 之类）仍读它。
const BOARD_SCALE := BOARD_CARD_H / CARD_H
const BOARD_TAP_W := TAP_W * BOARD_SCALE
const BOARD_TAP_H := TAP_H * BOARD_SCALE
## 格底数值条高度（与 `CardFace.cell_stats_rect()` 的默认值同源）。
const CELL_STATS_H := 12.0
## R884d：战场**状态环**的统一椭圆半径（嘲讽 / 冰封 / 眩晕 / 沉睡 / 铸造 / 屏障 / 承伤 /
## 可发动）。与就绪环同一口径：横向包住卡（66/2=33）再留 13px 光晕，纵向贴到格子内沿。
## ⚠️ 两个数都必须 < 格子半宽 62 / 半高 44 —— 只有这样整环才落在格内：不溢出到邻格、
##    不被战场边框切、不与同列上下相邻的环互咬。正圆（取卡对角线一半 ≈52）在这格子里
##    **没有解**：直径 110+ 必然纵向溢出，缩到不溢出又会切掉卡的四角。
const AURA_RX := BOARD_CARD_W * 0.5 + 13.0
const AURA_RY := CELL * 0.5 - 1.0
const GRID_SCROLL_STEP := 56.0      # 滚轮一步
## R137：棋盘边框（日漫西幻风）。四只角花来自 AI 生成素材 assets/ui/grid_frame.png
## （2x 分辨率）；四条直边用程序画的「暗石底 + 双金线」衔接 —— AI 原框接近方形，
## 直边要拉长 2 倍以上才能包住 3:4.6 的战场，花纹会拉成色斑，角块是局部采样
## （压 3~4 倍）仍在可读范围。
## ⚠️ R139：边框**锚在 3×6 战场本体（GRID_CONTENT_H）上**，不再是围可视窗的固定框 ——
## 拖动 / 滚轮滚动时边框跟着内容一起上下走。纵向溢出由后画的 _draw_grid_mask()
## 用不透明背景纹理裁掉，所以 _draw() 里**边框必须排在遮罩前面**。
## 每边厚度由现场空间逐边定（相对内容区外侧）：
##   左 12（392 起，效果卡右沿 390）/ 上 16（工具栏高 36）/ 右 16（右栏 794 起）/
##   下 10（滚到底时下沿 592 = 可视窗下沿）。角花向内容区伸 PROTRUDE(14px)，
## 只盖角格的空白边距（战场卡距格沿 23.7/8.8px，四个角都碰不到卡面）。
const GRID_FRAME_BAND_L := 12.0
const GRID_FRAME_BAND_T := 12.0   # R863：16 → 12（见 CELL 注释：带宽计入滚动范围）
const GRID_FRAME_BAND_R := 16.0
const GRID_FRAME_BAND_B := 8.0    # R863：10 → 8（同上）
const GRID_FRAME_PROTRUDE := 14.0
## R146：遮罩（`_draw_grid_mask`）横向范围的**额外余量**。边框的金色描边（1.5px 线宽）与
## 外圈投影（`outer.grow(2.0)` + 3px 线宽）还会再往外探出几个像素 —— 开场放大时棋盘外溢，
## 余量不够就会在侧栏上漏出一条**通高竖金线**（实测 z=1.15 在 x≈822 处一条到底的金线）。
## ⚠️ 别调小于 4：漏出来的是 1px 级线条，肉眼在整图上极难发现，靠像素比对才抓得到。
const GRID_MASK_PAD := 6.0
## R136/R146：开场巡场 —— 镜头按**四段**走一遍战场，让玩家第一眼就知道它是 3×6：
##   ① 停在自己这半场（HOLD0）；② 平移到对方那半场、**同时放大到 ZOOM**；
##   ③ 停在对方那半场（HOLD1）；④ **拖回我方这边、同时还原到原大小**（BACK）。
## R137 把 HOLD0 从 0.30 提到 0.70（用户要求「至少停 0.5 秒」，太短还没看清自己半场就滑走）。
## R146 按用户口径补上 ② 的放大与 ④ 的「拖回来 + 还原」——
##   时间轴由 `intro_pose(t)` **唯一**给出（回归直接钉死它），这里只放各段时长。
const GRID_INTRO_DUR := 3.0
const GRID_INTRO_HOLD0 := 0.70
const GRID_INTRO_HOLD1 := 0.80
const GRID_INTRO_BACK := 0.90
## 推到对方那半场时的放大倍率（1.0 = 原大小）。R547 从 1.15 提到 1.30（店长口径：
## 「放大直到能清晰看到敌人配置」——1.15 太轻，肉眼几乎读不出放大）。⚠️ 别超过 1.35：
## 棋盘左右几乎没有余量（左沿 404 距效果区右沿 398 只有 6px），放大后棋盘/边框的外溢
## 全靠 `_draw_grid_mask` 把遮罩范围按同一比例摊开来裁 —— 1.35 已实测左右面板只盖到水面、
## 不遮格子；再大必须重新出图核那张遮罩。
const GRID_INTRO_ZOOM := 1.30
# R127：双箭头相对棋盘可视窗上下沿的内缩量（ScrollHint.GAP + 6）。
#   ⚠️ 必须**小于**「棋盘下沿到手牌顶」的间隙：R872 起只有 604 → 613 = 9px（比 22 还小）。
#   好在 R863 之后战场不可滚动、这对箭头根本不画；将来若恢复滚动，先重算这个值。
const GRID_HINT_INSET := 22.0
const COST_X := 310.0
const COST_Y := GRID_Y
const ENERGY_H := 132.0        # 左栏顶部费用面板高度（下面是效果区）
                            # R391：96 → 132 —— 里面现在有三行：角色 / 费用 X-Y /
                            # 蓄力·闪躲（状态行）；13~30px 的字需要这个高度
## R393（用户口径）：「卡组 / 弃牌 / 消耗三块位置放大一点点，占用右侧区域」。
## 以前它们直接借手牌尺寸（63×76），在 1280 宽的窗口里显得又小又空，右边还留着 60px 白边。
## 现在给一套**独立尺寸**：比手牌大一圈，右沿贴到 40px 边距（1257 → 1240... 见 DECK_X）。
const ZONE_W := 80.0
const ZONE_H := 96.0
const DECK_X := WINDOW_W - ZONE_W - 40.0
const DECK_Y := WINDOW_H - ZONE_H - 40.0
const DISCARD_X := DECK_X
const DISCARD_Y := DECK_Y - ZONE_H - 46.0
## R140：这三块连成右列一竖 —— 「消耗区」在上、「弃牌区」居中（**位置不变**，用户口径）、
## 「卡组」在下。弃牌区不再显示顶牌卡面，改成 图标 + 张数徽章；卡组张数改成骑在卡背顶边上。
const VOID_X := DECK_X
const VOID_Y := DISCARD_Y - ZONE_H - 22.0
## R696：入牌库飞行的**默认起点** —— 必须落在任何堆之外。旧值
## `(DECK_X + ZONE_W/2, DECK_Y - 130)` 整段压在弃牌槽里（弃牌区 = DISCARD_Y..+ZONE_H
## = DECK_Y-142..DECK_Y-46），卡背叠卡背，玩家等于看不见这张卡在飞。
## 改成从牌堆左侧的空草地水平飞入：x 在满 10 张手牌最右沿（≈875）之外、
## y 与牌堆同高且低于「我方生命」面板 —— 全程不穿任何 UI。
const DECK_FLY_FROM := Vector2(DECK_X - 230.0, DECK_Y + CARD_H / 2.0)
const DECK_PULSE_MS := 640      # 落库脉冲时长（飞行 320ms 结束后仍留一段余光）
## R697：同一次效果塞多张（生产订单 2 / 集束炮台 2 / 组合 N）时，逐张错开的间隔。
## 三个演出（卡背飞行 / 金环 / 「+1」飘字）共用这个 lag，否则同帧完全重合 = 只看到 1 张。
const DECK_FLY_GAP_MS := 70
const ZONE_ICON := 62.0     # 区域内图标的绘制边长（正方形素材等比缩进这个方框）
const ZONE_NAME_H := 18.0   # 区域名压条的厚度（压在方块下沿；R393 14 → 18 配 13px 字）
# ---- R667 陷阱栏：右侧资源列**正上方**，与卡组/弃牌/消耗同列（同一中轴 x=1200）----
## 位置账：关卡铭牌 y50~84、消耗区张数徽章 y309.6 起；中间 y96~308 是真空带。
## 3 槽 56×56 + gap 8 = 184 → y96~280，底部 y298 写「n/3」，两头都不碰。
## ⚠️ 三块资源方块是 ZONE_W=80（x1160~1240、中轴 1200），真空带只有 212px 高，
##    放不下 3 个 80×80 方槽（3×80+2×8=256）。所以槽保持 56 方形、整列居中在
##    80 宽里：x = DECK_X + (ZONE_W - SIZE)/2 = 1172；底板也取 DECK_X / ZONE_W。
##    别再写 TRAP_BAR_X - 10 那套 grow 窄带 —— 那样中轴会偏 12px，看着就没对齐。
const TRAP_BAR_Y := 96.0
const TRAP_BAR_SIZE := 56.0
const TRAP_BAR_GAP := 8.0
const TRAP_BAR_X := DECK_X + (ZONE_W - TRAP_BAR_SIZE) * 0.5
## R695：丢工具「上膛」的有效期（ms）—— 超过这个时间再点 × 只算重新上膛。
const TOOL_DISCARD_MS := 2600
## R752（用户口径「使用型工具需要可以双击使用，或者单击后弹出使用按钮使用」）：
## 用同一个机制同时满足两种说法 —— 第一下点**只上膛**（槽上浮出「使用」罩层），
## 第二下点**同一槽的任何位置**才真正结算。手机上「连点两下」和「点一下再点按钮」
## 是同一条路径（罩层盖满整格，第二下必然落在里面），PC 上双击同理。
## 有效期与丢弃上膛同口径 2.6 秒：过时自动收起，不会一直挂着等误触。
const TOOL_USE_ARM_MS := 2600
## R754（用户口径「不管是哪种类型的道具，都要有单击后弹出丢弃按钮。使用型两个按钮用同一个栏」）：
## 单击任意有货的槽 → 在槽**左侧**弹出一个小按钮栏。使用型 = 「使用」+「丢弃」两格；
## 其余（放置型 / 直接伤害型）= 同一栏里一格更宽的「丢弃」。
## 位置算法与命中判定共用 `_tool_bar_layout()` 一份几何 —— 画在一处、判在另一处迟早错位。
const TOOL_BAR_BTN_W := 52.0
const TOOL_BAR_BTN_H := 32.0
const TOOL_BAR_GAP := 6.0
const TOOL_BAR_PAD := 5.0
const TOOL_BAR_OFFSET := 10.0     ## 按钮栏右缘与槽左缘的间距
# ---- 手牌：比战场小卡大一号 ----
# 空间账（R872）：手牌区 592~720 这 128px 本来刚好装下 119 高的卡，店长口径
# 「下移，底边看不到无所谓」→ 卡高不变、整组下沉 12px（≈10% 卡高）：卡顶 601 → 613，
# 卡底沉出窗口 12px（属性栏下沿约 5px 看不见，已知取舍）。换来的 12px 全给战场。
# 悬停只抬 10px（卡顶 603），仍不盖战场下沿 604。
const COL_FRAME_STONE := Color("221a10")       # 边框直边的暗石底（与角花素材的深色石头同系）
const COL_FRAME_GOLD := Color("b9924a")        # 边框外沿金线
const COL_FRAME_GOLD_DIM := Color("6b5426")    # 边框外沿内侧的暗金细线
const COL_FRAME_GOLD_IN := Color("e6c87e")     # 边框内沿亮金收边（压住可视窗边界）
const COL_COST_LOW_BG := Color("1d7a3f")        # 减费后的费用圆（深绿底）
const COL_COST_LOW_FG := Color("b9f6ca")        # 减费后的费用数字（浅绿字，绿色系）
const COL_GUARD := Color("1d9e4f")              # 替 HP 承伤（森林守护/大树守卫/铁栅栏）：绿环标记
## R142：**可主动发动**（熊 8004「回春」）—— 亮黄绿脉动环 + 四向内箭头 + 「可发动 F」徽标。
## 用「黄绿」而不是普通绿：我方单位框本身就是深绿（SIDE_SELF），同色环会被读成「框变粗了」。
const COL_ACTIVATABLE := Color(0.78, 1.0, 0.35)
const COL_READY := Color(0.50, 0.90, 1.0)      ## R165「可行动」就绪光环（亮青，区别于黄绿「可发动」）
## R658：「可发动」邀请图标从卡框上沿正中「长大到卡心」的过渡时长（选中那一下的弹入）
const ACT_CALLOUT_POP_MS := 240
## R180/R956：脉冲动画（呼吸/脉动光环）的重绘节流。PC 用 33ms（约 30fps），
## 安卓保留 90ms（约 11fps），避免 GL Compatibility 的全量 _draw 负载反弹。
## 仅驱动持续型脉冲动画；短时爆发特效（攻击/击破/飘字）不受影响、仍走正常帧率。
const PULSE_FRAME_MS := 33     # PC：300Hz/100fps 下每 3 帧采样一次 = 33.3fps
const LP_MS := 500              # R186：触屏长按判定时长（毫秒）—— 长按 = 右键等价
const LP_SLOP := 18.0           # R186：长按允许的最大位移（px，超过视为拖拽）
const COL_TAUNT := UiTheme.STATE_TAUNT              # 嘲讽：战场单位的橙色脉冲光环（必须优先打它）
const COL_FROZEN := UiTheme.STATE_FROZEN             # 冰封（寒冰箭/冻结陷阱/冰冻战吼）：冷蓝脉冲环 + 寒霜（这回合动不了）
const COL_SLEEP := UiTheme.STATE_SLEEP              # 沉睡（带「沉睡」trait 的单位：恶魔鸭 9116 / 激光巨炮 9241）：紫脉冲环 + Zzz（还差 N 点伤害就醒）
const COL_FUSE := UiTheme.STATE_FUSE                # 铸造倒计时（R149）：橙红脉冲环 +「倒数 N」徽标
const COL_STUN := UiTheme.STATE_STUN                # 眩晕（R341 惊奇盒子 / 摇篮曲 / 组合）：金色虚线环 + 绕头星点
const COL_FIELD_SELF := Color("ffb03a")         # 场地效果（R74）：我方放的 —— 琥珀色斜纹 + 名字角标
const COL_FIELD_FOE := Color("ff5d5d")          # 敌方放的场地 —— 红斜纹（一眼分清敌我）
const COL_FIELD_PERSIST := Color("5ad0e6")      # 持续型场地（R83：清泉）—— 冷青，静止描边（不是陷阱）
## ⚠️ R117：这个倍数**由不变量反推**，不能随手取。手牌卡高被「抬手后卡顶
## 不盖战场下沿」卡死在 ≈119（见下面 OWN_HAND_Y 的推导）；战场卡从 70 长到 76
## 之后，倍数必须同步降下来（1.70 → 1.565），否则手牌会顶穿棋盘下沿。
## 手牌卡尺寸因此与 R116 完全一致（98.6 × 119）——手牌扇形布局一行都不用改。
const HAND_CARD_SCALE := 1.565                  # ≈ 119 / 76
const HAND_CARD_W := CARD_W * HAND_CARD_SCALE   # ≈ 98.6
const HAND_CARD_H := CARD_H * HAND_CARD_SCALE   # ≈ 119.0（整张，含沉出屏幕的部分）
## R872：0 → 12 —— 店长口径「下移，底边看不到无所谓」。整组下沉 ≈10% 卡高
## （119 × .10 ≈ 11.9 → 取整 12），卡底沉出窗口 12px。
## ⚠️ 这推翻了 R843「属性栏完整可见」：属性栏底在卡高 94% 处（= 111.9），露出 107 → 下沿约 5px
## 被裁（卡底 6% 的纯留白先吃掉 ≈7px）。要恢复 R843 口径就把这里改回 0.0。
const HAND_CROP_BOTTOM := 12.0                  # 卡底沉出窗口的高度（0 = 整张可见）
const OWN_HAND_Y := WINDOW_H - HAND_CARD_H + HAND_CROP_BOTTOM   # = 613（卡顶）
# ---- 手牌扇形布局 ----
# 手牌整体可用宽度：卡变宽（98.6）后要留神右边 x=900 起的道具栏 —— 最右那张会绕底部中心
# 转出去（sin12° × 露出高度 ≈ 21px），356 是「满手也不越界」的上限（见 test_smoke 的越界断言）。
const HAND_FAN_WIDTH := 356.0     # 手牌整体可用宽度（装不下就靠重叠压缩）

## R786：手牌扇形 / 手牌底板 / 手牌数徽标的**横向基准** = 站场（棋盘）中轴。
## 窗口 1280 的中线是 640，棋盘 3 列的中线是 590（GRID_X 404 + GRID_W 372 / 2），
## 差整整 50px：以前整组按窗口居中，看着比上面对齐的棋盘偏右半个格子。
## ⚠️ 凡是「跟着手牌走」的横坐标都读 HAND_CX，别再写 WINDOW_W / 2。
const HAND_CX := GRID_X + GRID_W / 2.0
## 徽标宽度：128 是按「本回合用卡 10」在 15px 下量出来的（5 个汉字 75 + 数字 9 + 两侧留白）
## —— 110 装不下，`_draw_string_center_fit` 会降字号，两只徽标字号就不一致了（R786 实拍）。
const HAND_BADGE_W := 128.0
const HAND_BADGE_H := 42.0
const HAND_BADGE_Y := 640.0   # R872：628 → 640，随手牌整组下沉 12
const HAND_BADGE_GAP := 20.0   # 手牌数徽标右沿 ↔ 手牌底板左沿
const PLAYS_BADGE_GAP := 8.0   # 「本回合用卡」徽标 ↔ 手牌数徽标（并排成一对，留 8px 缝）
# R154：手牌羊皮纸底板的几何（扇形居中于 HAND_CX；底板略宽于扇形活动范围）
const HAND_BASE_W := 420.0
const HAND_BASE_X := HAND_CX - HAND_BASE_W / 2.0
const HAND_BASE_Y := 612.0        # R872：600 → 612 —— 保持「板顶比卡顶高 1px」的原关系
const HAND_BASE_H := WINDOW_H - HAND_BASE_Y
const HAND_FAN_MIN_STEP := 0.40   # 最小步进 = 卡宽 × 此比例（即最多 60% 重叠）
const HAND_FAN_MAX_DEG := 12.0    # 两端最大倾角（度）
const HAND_FAN_DEG_PER := 4.0     # 相邻两张的倾角差（度）
const HAND_FAN_DROP := 3.0        # 两端略下沉；最外侧属性栏仍完整露出
# R114：数值徽章改成**骑在卡框上**（圆心在框线、一半露在框外）之后，
# 沉在窗口下沿之外的那截从「底部留白」变成了「四个数值徽章」——
# 抬手高度必须补上徽章外露的一个半径（手牌 k=1.7 → 约 12px）才看得见。
# ⚠️ 上限被一条**既有不变量**卡住（见 test_smoke `_check_hand_fan`）：
#     OWN_HAND_Y - HAND_FAN_HOVER_LIFT >= GRID_Y + GRID_H - 2   （R872 起 = 602）
#   即「抬手后的卡顶不能盖住战场下沿」。613 - 10 = 603 ≥ 602 ✓ —— 只剩 1px 余量，
#   底板 / 常量再往下走之前先回来看这一行（抬手调大会盖住棋盘最下一行单位）。
const HAND_FAN_HOVER_LIFT := 10.0 # R872：613 - 10 = 603，仍不盖战场下沿 604
const HAND_SELECT_RAISE := 28.0   # 选中手牌时抬起的高度
const HAND_SELECT_SCALE := 1.30   # 选中手牌时整张卡放大倍率（点击选中 / 拖拽均生效）
const INFO_X := 8.0
const INFO_W := 296.0   # 左栏（详细效果 / 对局记录）：宽一点，效果正文少折几行
                        # R391：272 → 296 —— 正文 10 → 13px 后要有对应的宽度，
                        # 否则每行只剩十几个字（COST_X = 310，还留 6px 缝）。

# ── R391：战斗界面 UI 字号（**卡面 / 道具栏 / 卡内角标不走这里**）──
## 用户口径「除了卡面、商店，战斗界面 UI 中字体需要加大，对应窗体也同步加大；
## 道具栏暂时不动」。
## 为什么不直接改 `UiTheme.FS_*`：那 9 档是**全工程共用**的（商店 / 地图 / 标题页 /
## 图鉴 / 卡组编辑全读它），改一处就连锁改七处。这里只抬高**战斗界面自己画**的那些
## 文字，每档 +2~6px，档与档之间的层级差保持不变。
## 不进这套的（= 视觉上属于「卡面」的一部分）：`card_face.gd` 的 CARD_FS_*、
## 战场单位的**状态槽位**（R656 起改成卡面右上角图标，旧文字底座已删）、效果卡的「×N / 剩 N」角标、
## 区域方块（卡组/弃牌/消耗 63×76）的区域名与张数徽章、以及**道具栏**。
const UI_FS_MICRO := 15      ## 原 FS_MICRO 10（表头 / 计数 / 面板脚注）
const UI_FS_CAPTION := 18    ## 原 FS_CAPTION 12（说明 / HP / 区域标题）
const UI_FS_LABEL := 20      ## 原 FS_LABEL 14
const UI_FS_BODY := 22       ## 原 FS_BODY 16
const UI_FS_SUBHEAD := 28    ## 原 FS_SUBHEAD 20
const UI_FS_HEADING := 32    ## 原 FS_HEADING 24（费用数字 / 大按钮 / 结算大字）
## 顶栏血量条（`_draw_hp_strip` 自绘，原来写死 14）
const HP_STRIP_FS := 19
## 左栏详情正文（`CardInfoBoxes` 的 size；框高 / 行高会按它同比放大）
## R416：从 13 提到 19（约 +46%，呼应「明细字号放大约 50%」）；`k_of` 会把框高 /
## 行高 / 内距 / 图标列同步放大，版面随之适应。
const INFO_BODY_FS := 19

# ------------------------------------------------------------ 颜色

const COL_BG := UiTheme.BOARD_BG
## R133：战斗背景改成「当层的地图底图」后，画面比原来那张平涂米黄**亮得多、也花得多**
## （实测平均亮度 165→180、标准差 14→33）→ 压一层暗罩，棋盘格线与右栏白字才读得清。
## 与地图页同一手法，只是**更淡**（战斗界面密得多，罩太厚会把底图闷死）。
const COL_BG_SCRIM := Color(0.03, 0.04, 0.07, 0.16)
const COL_CELL_LINE := UiTheme.BOARD_GRID_LINE
const COL_OWN_FRAME := UiTheme.SIDE_SELF
const COL_ENEMY_FRAME := UiTheme.SIDE_FOE
const COL_MOVE := Color(0.184, 0.682, 0.306, 0.55)
const COL_ATTACK := Color(0.831, 0.227, 0.184, 0.55)
const COL_HP := Color(0.545, 0.102, 0.102, 0.75)
const COL_SPELL := Color(0.416, 0.290, 0.839, 0.55)
## R467：枭熊「落地重击」覆盖到的格子（琥珀）—— 与移动绿 / 攻击红刻意分开：
## 那些是「点下去就发生」，这一层只是**预告**（真正落点是玩家悬停的那个绿格）。
const COL_SLAM := Color(0.851, 0.608, 0.235, 0.60)
const COL_FENCE_MERGE := Color(0.851, 0.545, 0.098, 0.60)   # 叠栅栏（栅栏修复术）：目标格 = 已有栅栏
## R102：两段式技能「已选中第一个单位」的标记 —— 金黄粗描边 + 角标「已选」。
## 与 COL_SPELL（候选目标）刻意区分开：那个是"还能点"，这个是"已经点过了"。
const COL_PICKED := Color(1.0, 0.784, 0.0, 0.95)
const COL_OPP_BACKROW := Color(0.541, 0.353, 0.165, 0.5)
const COL_OWN_BACKROW := Color(0.165, 0.353, 0.541, 0.5)
const COL_WIN := UiTheme.STAT_HEALTH
const COL_LOSE := Color("1d3557")
## 手卡「现在打出能吃到额外效果」的金色高亮（R65）：与「减费绿」区分开，一眼看出是收益提醒。
const COL_HAND_BONUS := UiTheme.ACCENT_LIT
## R117：拖拽时「松手即生效」的**区域**外框色。与目标格填充（绿=移动 / 紫=技能 /
## 橙=叠栅栏）和选中态（金黄）都不撞色 —— 它表达的是「一整块区域」，不是某一格。
const COL_DROP_ZONE := Color(0.13, 0.55, 0.86, 0.85)
## 拖拽「将要命中的那一格」的光圈色（原来直接写在 _draw_drag 里，R117 收成令牌）。
const COL_SPELL_RING := Color(0.55, 0.90, 1.00, 0.90)
# R242：AOE 释放范围（橙=波及格）· 自伤警告（红，脉冲）· 条件额外效果（金）
const COL_AOE := Color(0.95, 0.55, 0.20, 0.26)
const COL_AOE_EDGE := Color(0.98, 0.62, 0.24, 0.92)
const COL_AOE_DANGER := Color(0.95, 0.26, 0.26, 0.95)
const COL_BONUS := Color(1.00, 0.82, 0.29, 0.95)
## R118：左键误点空位后的「再点一次就取消」上膛色 —— 偏橙，与两段式技能的「已选」
## 金黄（COL_PICKED 1.0/0.784/0.0）明确分开，也压得住 `_draw_grid()` 已经画在
## 同一格上的绿 / 暗红**敌我框**（0.7 透明度的琥珀压上去会混成说不清的黄绿）。
const COL_CANCEL_ARMED := Color(1.00, 0.55, 0.10, 1.0)

# 战斗内地图总览（R128）：房间配色统一走 `UiTheme.MAP_NODE_COLORS`，
# 短标记 / 类型名统一走 `RogueMap.type_mark` / `type_label` —— 不再各存一份表。

# 攻击投射演出时间轴（比例 × ATK_DUR_MS）
const ATK_DUR_MS := 1500        # 总时长
const ATK_WINDUP_T := 0.10      # 开始后仰蓄力
const ATK_LAUNCH_T := 0.30      # 弹体发射
const ATK_IMPACT_T := 0.62      # 弹体命中目标
const DESTROY_HOLD_MS := 140    # 命中后卡牌「留一帧」再消失：先看得见伤害，再击破
# R459：击杀类增益（鸭子骑士「每击杀一个敌人 +2 攻」）要排在**破坏之后**才飘。
# 原来它挂 `_now()` 立刻播 —— 引擎是先发 `attack`、再在 `_destroy` 里发 `knight_grow`，
# 而攻击演出 930ms 才撞上、破灭还要 `DESTROY_HOLD_MS`，于是演出倒着走：
# 「+2 攻 → 拳头落地 → 卡碎掉」。这个常量 = 破灭之后再留的呼吸。
const GROW_AFTER_BREAK_MS := 120
## R363：**一次效果打多个目标**（灰烬龙战吼 / 全场 AOE）时，每一格之间的落地间隔。
## 原来所有格子同帧起爆 —— 一排「-4」同时冒出来，看不出是谁打的、也读不出扫过去的感觉。
const FX_MULTI_HIT_GAP_MS := 90
## R645：**同一目标的多段伤害**逐段间隔（龙息 4×5 = 5 段）。
## 90ms 太赶、字还没飘起来下一个就盖上去；150ms 时 5 段刚好铺满 600ms，
## 每段都有独立的爆点 + 掉血，玩家才数得清「打了几下」。
const FX_SEG_HIT_GAP_MS := 150
## R645：多段飘字的横向 / 纵向阶梯偏移（第 N 段往右上走一格）。
## 只靠时间错开不够 —— 飘字存活 1150ms，前一个还在屏上时后一个从同一点冒出来，
## 叠在一起照样读成一个数。错位量比字宽（「-5」约 26px）略大，才不互相压。
const FX_SEG_FLOAT_STEP := Vector2(27.0, -17.0)
## R645：龙息喷流的总时长。**必须覆盖 5 段的数字**（4 × 150 + 一段的停留 ≈ 600ms）——
## 喷流中途断掉、只剩数字在冒，读起来就像「火没烧到却在掉血」。
const BREATH_MS := 620
## 喷流长度长到满所占的比例。0.26 × 620 ≈ 161ms —— 与 `fx_impact` 的 +160ms 落地
## 对齐：火苗够着目标的那一帧，伤害数字正好冒出来。
const BREATH_GROW := 0.26
## 超过这个比例开始淡出（前面的时间留给「持续烧」）。
const BREATH_FADE := 0.58
## R646（用户口径「土元素的动画有点慢，播放间隙调为 30ms」→「30ms 太短，改成 70ms」）：
## 元素入场**逐段发射**的间隔。注意它只压「下一段什么时候起手」，
## 每段的飞行 / 爆发 / 飘字停留一律不动（「不减少停留，而是下一段更快发射」）。
const PRIMAL_LAUNCH_GAP_MS := 70
## R360：卡被抹掉 / 白闪 / 爆点起播之后，再等这么久才结算「死亡效果」（辅助刃回手、
## 生命循环、送葬抽牌…）—— 落在幽灵淡出最浓的那一段，读起来就是「卡碎了 → 刃飞回来」。
const DEATH_SETTLE_DELAY_MS := 180
const MOVE_SLIDE_BASE_MS := 160     # 移动滑行：起步耗时（1 格 = 420ms，与旧版一致）
const MOVE_SLIDE_PER_STEP_MS := 260 # 移动滑行：每多走 1 格再加这么久
## R388：战斗内「敌方演出倍速」—— 顶栏一个按钮在 1× / 1.5× / 2× 之间循环（落盘）。
## 它缩放的是**演出时间轴**（`_now()`），所以敌人的走位 / 攻击 / 命中 / 击破 / 飘字
## 会一起变快；引擎结算是同步的、不读时间 —— 数值与判定一分不变。
const AI_STEP_SEC := 1.6           # 敌方 AI 每步的真实间隔（1× 时）

# R288：通用效果演出（cue）的时间轴 —— 一段演出 = 一个镜头段，够玩家看清「谁对谁做了什么」。
const CUE_MS := 760              # 单个镜头段的长度（占时间让玩家反应，不是一帧闪过）
const CUE_CAM_MS := 300          # 镜头滑到目标格
const CUE_SHOT_U := 0.34         # 出图时钉住的演出进度（脉冲中段，环/线都还亮着）
const CUE_MERGE_MS := 900        # 同一笔结算里「发动 → 命中」的间隔内并成一条演出

# ------------------------------------------------------------ 状态

var repo: CardRepo
var engine: GameEngine
var selection = null            # ["hand", idx] / ["board", Vector2i] / null
var move_targets: Array[Vector2i] = []
var attack_targets_arr: Array[Vector2i] = []
var hp_targets_arr: Array[Vector2i] = []
var spell_pending: int = -1     # 手牌序号（-1 = 不在选目标模式）
var spell_targets: Array[Vector2i] = []
var _infiltrate_src := Vector2i(-1, -1)   # 潜入（9100）第一段选中的己方盟友格
## 「双向传送」（8061，R102）的**两段式**第一段：已选中的**第一个单位**所在格
## （敌我皆可，所以不像 `_infiltrate_src` 那样限己方）。第二段点另一个单位即交换。
var _swap_src := Vector2i(-1, -1)
## ── R209：手牌目标卡的三位「自己」下标（-1 = 不在选卡）──
## 「系统升级」8039 / 「回收」8064 / 「填充」9146 的目标都在**手牌里**（不是棋盘），
## 所以不能走 `spell_targets`（那套是棋盘格）。三者**统一**：点第二下只记下标，
## `_sync_pick()` 下一帧弹**全屏选卡页**，确认时才调 `cast_*` 结算。
## ⚠️ 旧版是「再点一张手牌」的两段式：手牌是扇形叠着画的，目标常被压住点不准，
##    用户实测报「除了填充，还有一些选手卡的没有弹出选卡界面」。别再写回点击式。
var _sys_upgrade_idx := -1
var _recycle_idx := -1
var _reload_idx := -1
var status_text := ""
## R123：棋盘滚动偏移（0 .. _grid_scroll_max()）；滚轮 / 空格左键拖动改变它。
var _grid_scroll := 0.0
## 左键在棋盘**可视窗内**按下 → 可能是想拖动棋盘：拖过阈值才算滚动（不再结算点击）；
## 松手时没拖过阈值就照常补发这次点击（保留原有点击语义）。
## ⚠️ 别再要求「点在空格」：可视窗里几乎每一点都落在某一格上（_cell_at 恒不为 null），
## 那条件恒不成立 —— 左键拖动会整个失效（R136 修的就是这个）。
var _grid_drag_arm := false
var _grid_dragging := false
var _grid_drag_pos := Vector2.ZERO
## R136：开场巡场已播时长（秒）；< 0 = 没在播（播完 / 被玩家打断 / 回放模式）。
var _grid_intro_t := -1.0
## R146：开场巡场当前的**棋盘缩放倍率**（1.0 = 原大小）。只由 `intro_pose()` 驱动；
## 玩家一打断就立刻归 1.0 —— 命中判定 `_cell_at` 不认识缩放，留在半路会整体错位。
var _grid_zoom := 1.0
## R197：敌方效果开场弹窗开着（入场巡场**完整播完**后弹一次；点任意处/Esc/右键关）。
## R215：**不点也会自己关** —— 5 秒后自动收起（倒计时画在底部提示行上）。
var _ee_popup := false
var _ee_popup_t0 := 0            # 弹窗开启时刻（msec）—— 自动关闭的计时起点
var _ee_popup_at := 0            # R356：转阶段排队重弹的时刻（0 = 没有排队）
## R710：效果区换卡的演出状态（空 = 没在演）。字段见 `_process` 的 `boss_phase` 分支：
## old_id / new_id / start / from / sc / col / t_out / gap / t_in / land / said。
var _ee_swap := {}
## R357：转阶段的演出三段（用户口径「先移回后排 → 播特效动画 → 播完再改换卡面」）。
## 三个状态必须分开存 —— 只有分开，卡面才能比引擎晚一拍：
##   `_rev_fx`        正在播的那段特效（{} = 没在播）
##   `_rev_fx_phase`  这段特效播完要换上的阶段（0 = 没有排队）
##   `_rev_face_phase` 当前**显示**用的卡面阶段（0 = 跟随引擎的 `boss_phase`）
var _rev_fx := {}
var _rev_fx_phase := 0
var _rev_face_phase := 0
const REV_RETURN_MS := 460      # 本体滑回后排的时长（先演这个）
const REV_FX_MS := 900          # 屏障 / 燃烧覆盖卡面的时长（后演这个）
const REV_FACE_GAP_MS := 160    # 特效收尾 → 重弹敌方效果的间隔
## R710：转阶段的**效果区换卡**演出（店长口径「效果更新不明显」）。
## 引擎早在这之前就把效果卡换好了（`boss_phase` 事件里的 `from_effect_id` 是换掉的那张），
## 界面要补的是「换」这个动作本身 —— 四段固定节奏，读起来才是「旧的被抽走、新的补进来」：
##   ① 旧卡上飘 + 缩小 + 灰化淡出 → ② 空槽一瞬 → ③ 新卡从启示者卡面飞进槽位 → ④ 落位外扩环。
## 起点排在「卡面换完」那一刻，和阶段横幅 / 屏障特效错开，不抢戏。
const EE_SWAP_DELAY_MS := REV_RETURN_MS - 60 + REV_FX_MS + REV_FACE_GAP_MS
const EE_SWAP_OUT_MS := 280     # ① 旧卡离场
const EE_SWAP_GAP_MS := 80      # ② 空槽（让「被抽走」读得出来，别无缝衔接）
const EE_SWAP_IN_MS := 420      # ③ 新卡飞入
const EE_SWAP_LAND_MS := 620    # ④ 落位环（不占「藏新卡」窗口，落位即交还正常绘制）
const EE_SWAP_TAIL_MS := 200    # 落位环播完 → 重弹敌方效果弹窗的间隔（弹窗会盖住右栏）
var _status_hold_until := 0     # 操作反馈的保护期：期间悬停文本不覆盖
## R391：最近一次悬停/点击的**画布坐标** —— 自绘的大号「回合结束」按钮用它判 hover。
var _mouse_ui := Vector2(-9999.0, -9999.0)
## R388：倍速状态 + 演出时钟。
##   * `_foe_speed` —— 1.0 / 1.5 / 2.0（按钮循环，落盘在 GameSettings）；
##   * `_foe_phase` —— 敌方回合窗口（含最后一击的收尾演出），只有它里面按倍速走；
##   * `_clock_ms`  —— `_now()` 的唯一来源：每帧按「真实 delta × 当前倍率」累加。
var _foe_speed := 1.0
var _foe_phase := false
var _clock_ms := 0.0
var _strip_values: Array = []
var _strip_was_rolling := false
## R118：左键点「空位」**不再一步取消**。为 true = 本轮的第一次空位点击已经发生 ——
## 选区、绿色移动格、红色攻击格、深红 HP 格**全部原样保留**（于是这时点目标照样能打），
## **再点一次空位**才真取消（含「已移动未攻击 → 放弃攻击并就地横置」）。
## 为什么：取消是不可逆的 —— 误点一下草地就永久废掉这一击，是玩家最常踩的坑。
## 右键 / Esc 仍是一步取消（想快速撤销的人并没有被拿走快路）。
## 归位口：`_clear_selection()` / `_select_board()`（选区一变就重新计）
var _cancel_armed := false
var _whisper_txt := ""          # 道具「鸭之低语」：本回合随机到的强化（常驻显示）
var _hover_relic_tip := ""      # 道具悬停：完整说明走浮动折行面板（工具栏一行放不下）
## R302：效果文本里「提到的卡 / 道具」的**命中矩形**（每帧由左栏绘制重建）。
## 以前这些摘要是**固定列在详情底部**的（用户口径：不要固定显示，只要悬停时弹窗）。
var _mention_hits: Array = []
var _hover_mention: Dictionary = {}   # 鼠标压在提及上 → 画真实卡面 / 道具说明
var _mention_pin: Dictionary = {}     # 触屏（安卓）：点一下钉住，再点别处撤掉
## R417：左栏明细**滚动**状态（替代旧「……」截断）。
var _info_scroll := 0.0          # 当前滚动偏移（px，>=0）
var _info_scroll_max_v := 0.0    # 本张卡可滚的最大距离（每帧由绘制重算）
var _info_card_id := -1          # 当前明细卡 id（换卡归零滚动）
var _info_drag_arm := false      # 在左栏按下、准备滚动拖拽
var _info_drag_pos := Vector2.ZERO
var _info_dragging := false      # 正在滚动拖拽中（松手不再当点击）
var _demo_tip_text := ""       # --relictip 演示：每帧重设悬停提示（warp 的合成移动会清掉一次性设置）
var _demo_hover_idx := -1      # --xtext 演示：每帧重设悬停手牌卡（合成鼠标移动会清掉一次性设置）
var _demo_pick_sel := -1       # --reloadpick 演示：选卡页展开后预选第 N 张（一次性，出图看选中态）

# 拖拽释放：按住技能/效果卡拖到目标格（或棋盘）上松手即生效
const DRAG_THRESHOLD := 14.0    # 超过此位移判定为拖拽（否则视为点击）
var _press_idx := -1            # 按下的手牌下标（-1 = 按下点不在手牌）
var _press_pos := Vector2.ZERO
var _drag_idx := -1             # 正在拖拽的手牌下标（-1 = 无）
var _drag_pos := Vector2.ZERO
## R186：触屏长按 = 右键（只认 InputEventScreenTouch；PC 鼠标永不进这条路径）。
var _lp_active := false
var _lp_fired := false
var _lp_pos := Vector2.ZERO
var _lp_t0 := 0
var _drag_spell_cells: Array[Vector2i] = []   # 拖拽中技能的有效目标格
var _drag_anywhere := false     # 拖到棋盘任意处即可释放（无目标技能/效果卡）
var _drag_place := false        # 拖拽的是随从/工事：落到自己半场空格放置
var _drag_place_cells: Array[Vector2i] = []   # 随从/工事的合法放置格（自己半场空格）
var _drag_to_effects := false   # R106：拖的是效果卡 → 可**直接拖到左侧效果区**启用
## R663：陷阱栏**独立拖拽状态**。绝不复用 _drag_idx —— `_drag_zone_rect()` /
## `_finish_drag()` 一开口就拿它当手牌下标索引 engine.state.hand，混进去会读到
## 一张不存在的卡（或更糟：把真手牌打出去）。
var _trap_press_slot := -1      # 按下的陷阱槽（-1 = 没按在槽上）
var _trap_press_pos := Vector2.ZERO
var _trap_drag_slot := -1       # 正在拖的陷阱槽（-1 = 无）
var _trap_drag_pos := Vector2.ZERO
var _trap_drag_cells: Array[Vector2i] = []   # 本次拖放的合法格
## R695：丢弃工具的「两段式确认」——`_trap_discard_arm` 是上膛的槽（-1 = 没上膛），
## `_trap_discard_until` 是上膛失效时刻（ms）。第一次点 × 只上膛，2.6 秒内再点同一个才真丢。
var _trap_discard_arm := -1
var _trap_discard_until := 0
## R752：使用型工具「点两下」的上膛槽（-1 = 没有），以及失效时刻（ms）。
## 与 `_trap_discard_arm` 是**两套独立状态**：一个是「要丢掉」，一个是「要用掉」，
## 混用一个变量的话，丢完工具上膛会顺手把使用上膛也点亮（下一击直接白用一件）。
var _tool_use_arm := -1
## R754：按钮栏的绘制层（独立 CanvasItem、z_index 高）。见 `_ready` 里的创建处。
var _tool_bar_layer: Control = null
var _tool_use_until := 0
## R752：选卡型工具（万能牌 / 神秘牌）是从哪个槽点出来的 ——
## 只有「确认」那一刻才该摘槽，所以要记着它（引擎不知道槽号，槽是界面的事）。
var _tool_pick_slot := -1
## R782：鼠标此刻压着的工具槽（-1 = 没压）——电脑端悬浮就靠它弹出完整效果说明。
## 安卓没有 MouseMotion 事件：点一下上膛（`_tool_use_arm`）走同一条绘制。
## 两条路合成一个判据 `_tool_tip_anchor_slot()`，别在绘制处各写一份。
var _tool_tip_slot := -1


func _say(text: String) -> void:
	## 操作反馈消息：2.5 秒内不被悬停信息覆盖。
	status_text = text
	_status_hold_until = Time.get_ticks_msec() + 2500

func say_bubble(cell: Vector2i, text: String, opts := {}) -> void:
	## R386 唯一口：让**某一格上的卡**开口说话 —— 气泡从卡片顶边冒出来。
	##
	##     say_bubble(Vector2i(4, 1), "这一下我来。")
	##     say_bubble(Vector2i(1, 0), "站住。", {"speaker": UiTheme.SIDE_FOE})
	##     say_bubble(cell, "第二句", {"delay": 220})     # 错开 220ms 再冒
	##
	## opts：
	##   speaker : Color —— 尾巴颜色。默认按该格单位的阵营取（我方绿 / 敌方红），
	##             空格用金色；想按职业上色就自己传 `UiTheme.class_color(...)`。
	##   delay   : int   —— 延后多少毫秒开始（连排多句时错开，别一起冒）。
	##   stack   : bool  —— 同一格正在说话时是否排队（默认 true）。
	##
	## ⚠️ 气泡是**纯表现**：不阻塞回合、不参与结算、不进录像。想让它和某次结算对齐，
	## 就在那条播报后面调它（布景例子见 `_demo_bubbles()`）。
	var msg := str(text).strip_edges()
	if msg == "":
		return
	var now := _now()
	if bool(opts.get("stack", true)):
		for b: SpeechBubble in _bubbles:
			if b.cell == cell and not b.is_finished(now):
				b.stack(msg)
				return
	while _bubbles.size() >= BUBBLE_MAX_ALIVE:
		# 挤掉最老的一句：新台词优先，不能因为排队把新的话吞掉
		var old: SpeechBubble = _bubbles.pop_front()
		if old.has_queue():
			old.queue.clear()
	var nb := SpeechBubble.new(_font)
	nb.cell = cell
	nb.speaker = opts.get("speaker", _bubble_speaker_color(cell))
	nb.restart(msg, now + maxi(int(opts.get("delay", 0)), 0))
	_bubbles.append(nb)
	queue_redraw()


func clear_bubbles() -> void:
	## 收干净（换关 / 结算 / 打开全屏面板时）—— 气泡是「这一场这一格」的临时表现。
	if _bubbles.is_empty():
		return
	_bubbles.clear()
	queue_redraw()


func speaking_cells() -> Array:
	## 当前正在说话的格子（探针 / 断言用；将来「点气泡快进」也从这里接）。
	var out: Array = []
	for b: SpeechBubble in _bubbles:
		out.append(b.cell)
	return out


func _bubble_speaker_color(cell: Vector2i) -> Color:
	var p: Placement = null
	if engine != null:
		p = engine.state.unit_at(cell)
	if p == null:
		return UiTheme.ACCENT_GOLD
	return UiTheme.SIDE_SELF if p.owner == GameEngine.SIDE_SELF else UiTheme.SIDE_FOE


func _bubble_anchor(cell: Vector2i) -> Vector2:
	## 锚点 = 该格**卡片的顶边中心**。走 `_display_center` 而不是格心：单位滑动 /
	## 突进时气泡跟着卡走，不会留在原地。空格退回格心（关卡也可能让空格上的
	## 场地 / 标记说话）。
	var r := _cell_rect(cell)
	var p: Placement = null
	if engine != null:
		p = engine.state.unit_at(cell)
	var center: Vector2 = r.get_center() if p == null else _display_center(p, cell)
	return Vector2(center.x, center.y - BOARD_CARD_H * 0.5)

var _ai_timer: Timer
var _bg_tex: Texture2D
var _back_tex: Texture2D
var _frame_tex: Texture2D      # R137：棋盘边框角花素材（assets/ui/grid_frame.png）
## R433：战斗特效贴图（assets/fx/*.png，由 tools/gen_fx_textures.py 生成）。
## 为什么改用贴图：`draw_circle` / `draw_line` 只有硬边，光晕没法做真正的柔和衰减，
## 缩到 448 卡面就发薄发假。贴图把衰减、噪声、色阶一次烘焙好，绘制端只剩旋转与缩放。
var _fx_meteor_tex: Texture2D = null   # 流星（亮核 + 火尾，头部在正中偏下）
var _fx_beam_tex: Texture2D = null     # 激光柱横截面（红→橙→黄→白）
var _fx_shine_tex: Texture2D = null    # 柱身流动亮带
var _fx_knife_tex: Texture2D = null    # 飞刀（刀尖朝上）
var _fx_glow_tex: Texture2D = null     # 通用柔光（落地亮斑 / 拖尾 / 预热点）
var _fx_laser_tex: Texture2D = null    # R449：充能巨炮的激光柱（冷色 蓝→青→冰白）
var _fx_hit_burst_tex: Texture2D = null   # R449：命中爆点（白核 + 光刺 + 冲击环）
var _fx_breath_tex: Texture2D = null      # R645：龙息喷流（左窄右宽的锥形幽紫火焰）
var _fx_breath_impact_tex: Texture2D = null  # R645：龙息命中爆点
var _shake_cur := Vector2.ZERO         # 本帧震屏偏移 —— 自绘贴图用完必须还原成它
## R434：灰烬龙战吼 / 启示者清场的**火焰**，以及阶段 2 电磁屏障的**护盾球 + 电弧**。
## 全部走 `assets/fx/*.png`（程序化生成，见 tools/gen_fx_textures.py），
## 不再用 `draw_circle` 叠硬边圆 —— 448 下同心圆做不出柔和衰减，一眼「低质量」。
var _fx_flame_tex: Texture2D = null    # 火焰（火球 + 3 条火舌，锚点在火球中心）
var _fx_ember_tex: Texture2D = null    # 火星
var _fx_shield_tex: Texture2D = null   # 电磁护盾球（六边形网格 + rim）
var _fx_arc_tex: Texture2D = null      # 一截电弧
var _fx_wave_tex: Texture2D = null     # 冲击波环（清场）
## R628：独行（9189）吞卡演出专用贴图 —— 店长口径「不要文字特效，用素材图做」。
## 三张都由 codex 纯文生图出（黑底 → 亮度转 alpha），管线见 art_src/2026-11-12_独行特效_R628/。
var _fx_lone_col_tex: Texture2D = null   # 竖直吸取光柱（底端在图的底部，顶端在顶部）
var _fx_lone_maw_tex: Texture2D = null   # 虚空漩涡（圆形，吞噬点）
var _fx_lone_ring_tex: Texture2D = null  # 收束光环（圆形，空心）
## R785：免伤力场的环形素材（codex 纯文生图 → 黑底亮度转 alpha，
## 管线见 art_src/2026-11-17_免伤力场素材_R785/，三版候选可切换）。
##   1 = 金色六角晶格结界 / 2 = 琥珀符文结界 / 3 = 白金色棱镜力场
const CAP_AURA_VARIANT := 1
## 环带厚度（屏幕像素）：从卡边向外 11.5px。**不能用圆环**（R785 首版实拍）：
## 圆环直径必须 ≥ 卡牌对角线 120，而格子宽只有 124 —— 相邻两个满额度单位的
## 光环会咬在一起，还会在卡边外留一圈空气。贴卡框总宽 ≈ 111.5 < 124，相邻不咬。
## 素材画布 = 卡宽高各加 2×(CAP_AURA_GAP + CAP_AURA_BAND + CAP_AURA_PAD_PX)，见 _finish_fx.py。
const CAP_AURA_BAND := 11.5
## 环带内缘与卡边之间的空气（屏幕像素）：严丝合缝压上去会被读成「边框加粗」。
const CAP_AURA_GAP := 3.0
const CAP_AURA_PAD_PX := 6.0
var _cap_aura_tex: Texture2D = null

var _flames: Array = []                # {pos, sc, start, dur, size, seed[, tint]}   正在烧的火
var _breaths: Array = []         # R645：{from, to, sc, start, dur} 龙息喷流（格锚像素中心）
var _breath_src: Dictionary = {} # R645：{"cell", "at"} 最近一次「龙息」的发动者 ——
                                 #       随后同帧到达的 fx_impact(seg=0) 靠它配对受影者
var _shield_fx: Dictionary = {}        # {cell, src, start, dur, land}      电磁屏障被击中
var _purge_wave: Dictionary = {}       # {cell, start, dur}                 第三阶段清场冲击波
const FLAME_RISE := 30.0               # 火苗在生命周期里往上窜的像素
const SHIELD_ARC_MS := 240             # 护盾亮起 → 电弧打到攻击者的时长（伤害就在这一刻落地）
const PURGE_WAVE_MS := 900             # 冲击波从启示者扫到全场边缘的时长（含尾段淡出）
## R436：诅咒「麻痹」（9185）塞进**弃牌库**的演出 —— 一张小卡从启示者飞到弃牌区，
## 落地那一刻弃牌区被一圈**黄色电流**缠住（用户口径「塞入动画后在卡组上播放黄色电流特效」）。
## ⚠️ 麻痹实际入的是 `state.discard`（弃牌库），所以电流打在**弃牌区**上，不是卡组：
##    打在卡组上会读成「抽牌池被污染了」，和「本回合抽牌顺序不变、要等洗回才生效」正好相反。
var _fx_arc_elec_tex: Texture2D = null   # 黄色电弧（与蓝色那张同一套锯齿，只换配色）
var _paralyze_fly: Array = []            # {from, to, start, dur, count}  飞向弃牌区的小卡
var _paralyze_fx: Dictionary = {}        # {start, dur, power}           弃牌区上正在流的电
var _paralyze_last := -99999             # 上一次塞牌的时刻（连塞合并用）
const PARALYZE_FLY_MS := 380             # 小卡从启示者飞到弃牌区的时长
const PARALYZE_FX_MS := 620              # 落地后电流缠住弃牌区的时长
const PARALYZE_MERGE_MS := 340           # 这个窗口内的后续张数并进同一次演出（不重新起飞）
var _discard_tex: Texture2D    # R140：弃牌区图标（assets/ui/discard_icon.png）
var _void_tex: Texture2D       # R140：消耗（消失）区次元图标（assets/ui/void_icon.png）
var _hp_icon: Texture2D        # R156：双方血量图标（icon_health.png，与生命徽章同款血滴）
var _font: FontFile
var _font_bold: Font

# 关卡与教程：
var _cur_level: Dictionary = {}
var _tutorial: Array = []       # 教程步骤（Dictionary 数组，空 = 非教程关）
var tutorial_step := 0
var _tutorial_finished := true
var _level_menu: PopupMenu
const TUT_BAR_TOP := 36.0       # 工具栏高度之下
## R117：棋盘第一行从 y=136 上移到 52，引导条只剩 36..52 这 16px —— 装不下正文。
## 当前各级关卡的 `tutorial` 数组**全为空**（引导条是休眠代码），所以这里只把上限
## 收到 46（仍会盖住棋盘第一行上沿 30px）。⚠️ 将来若要真正启用教程，
## **必须先改版引导条**（改成侧栏或收窄成单行），否则会挡住敌方后排教学卡。
const TUT_BAR_MAX_H := 46.0

# 教程引导条控件（_ready 里构建）
var _tut_bar: Panel
var _tut_title: Label
var _tut_prog: Label
var _tut_body: Label
var _tut_task: Label
var _tut_check: Label
var _tut_next_btn: Button
var _tut_close_btn: Button

# R658：「可发动」邀请图标选中后「放大到卡心」的弹入起点（记这次选中的格子与时刻）
var _act_sel_cell := Vector2i(-1, -1)
var _act_sel_ms := 0

# 动画状态（tkinter 版做不到的部分）：
var _slides := {}               # Placement -> {from,to: 像素中心, start, dur[, pts]} 上场/移动
                                # pts = 逐格路径的中心点数组；给了就按它分段滑行（多格移动走真实轨迹）
var _attacks := {}              # Placement -> {dir, src, dst, start, dur}     分阶段攻击动画
var _delayed: Array = []        # {at, kind, data}                             命中/击破定时特效
var _ai_stall_cell := Vector2i(-1, -1)   # R400：上一拍的队首格（看它会不会一直不变）
var _ai_stall_n := 0                     # R400：同一格连续排在队首的拍数
var _ghosts: Array = []         # {center, name, start, dur}                  击破淡出
var _dying: Array = []          # {cell, card, p, hide_at}                    已归零但仍要显示到命中时刻的卡
var _floaters: Array = []       # {pos, text, col, start, dur}                伤害/治疗飘字
## R764：宣传录制模式（`--trailer-clean`）。只压显示，不动规则：状态栏留空、
## 飘字只画伤害数字、左栏卡牌详情不弹 —— 这三处仍是中文硬编码，英文片里会串味。
var _trailer_clean := false
## R770：伤害数字底板（只有拖卡预览用）。每帧 new 一个 StyleBoxFlat 太浪费 →
## 复用同一实例，只改颜色 / 圆角。
var _dmg_plate_box: StyleBoxFlat = null
## R770b：说明类飘字（胶囊徽标）的 1px 色相细边。同样复用实例。
var _dmg_edge_box: StyleBoxFlat = null
## R386：战场对话气泡（`SpeechBubble` 实例）。台词由关卡 / 道具 / 引擎播报通过
## `say_bubble()` 排进来；本层只负责按格锚点绘制、排队推进与回收。
## 同时最多 3 句 —— 再多就互相盖住；同一张卡连说两句走**队列**（一句接一句），
## 不是并排两句。
const BUBBLE_MAX_ALIVE := 3
var _bubbles: Array = []
var _flashes := {}              # Placement -> {col, start, dur}              受击闪色覆盖
## R180/R956：脉冲动画重绘节流。呼吸/脉动类光环（就绪/嘲讽/冰封/沉睡/铸造/屏障/可发动/
## 场地标记/取消环/地图绿环/棋盘双箭头）不再**每帧** queue_redraw：PC 每 33ms、
## 安卓每 90ms 一次。动画相位取当前时间，降采样不会改变播放速度。
## ⚠️ 短时爆发动画（攻击/击破/飘字/手牌飞/数字滚动）**不**走这里，仍保正常帧率。
var _pulse_redraw_at := 0
var _pulse_ms := 0              # 实际节流窗口（懒初始化；PC 33ms，安卓固定 90ms）
# R151 批 1（动效设计 §三）：手牌因果动画 —— 抽牌飞入（P0-1）/ 弃牌·消耗飞出（P0-2）
var _hand_fly: Array = []       # {mode:"in"|"out_d"|"out_v"|"fade", card?, from/from_rect, slot?, start, dur}
## R625 独行（9189）专属演出：手卡被「吞掉」→ 数值并进这张卡 → 再打出伤害。
## 店长口径：「伤害显示不正常，实际打出伤害正常，需要做特效」—— 引擎先报 `lone_walk`
## （吞了哪张、并了多少），界面把这一口演完，`fx_impact` 的伤害数字才落地，因果不反。
## `_lone_hit_cell` = 正在演吞卡的那一格；`_lone_hit_at` = 吞卡演完的时刻（fx_impact 读）。
var _lone_hit_cell := Vector2i(-1, -1)
var _lone_hit_at := 0
## 吞卡演出条目：{from, pos, sc, start, dur, hold, name, hp, pw}（全部走 assets/fx 素材）
var _lone_fx: Array = []
## R669：陷阱触发特效队列 —— {pos, sc, start, dur, id}；素材图由 TrapArt 取。
## 起点比 fx_impact 早 ~100ms：先看见机关炸开、再看见伤害数字落下。
var _trap_fx: Array = []
## R670：通用战斗特效队列 —— {pos, sc, start, dur, name, size}；素材由 `FxArt` 取。
## P0 断链（漩涡 / 中毒 / 空袭）、P1 技能通用施法图、P2 的 B 档素材化全走这一条，
## 不再每个事件各开一份队列。带 `sc` 的跟棋盘滚动补正，不带的是屏幕锚点。
var _battle_fx: Array = []
## 同一帧的 fx_impact 靠它认出「这是陷阱那一格」，把通用紫爆点换成陷阱本色。
var _trap_hit_mark := {"cell": Vector2i(-1, -1), "at": 0, "id": -1}
const TRAP_FX_MS := 620
## R670：通用特效的默认时长（与陷阱触发同一节奏：620ms 起、爆开、收）。
const BATTLE_FX_MS := 620
## R670：**已经有专属素材图演出**的伤害来源 —— 这些别再叠一张通用施法图，
## 否则龙息那一格会「紫焰锥 + 通用图」糊成一团。名字与引擎 `_hit_unit()` 的
## source 字面量逐字一致（含把 source 写成卡名的那几条）。
const FX_OWN_SOURCES: Array[String] = ["龙息", "流星雨", "舰炮", "灰烬龙", "弹跳飞刀",
		"陷阱", "独行", "电磁屏障",
		# R675：机制类伤害（不是卡）也各有专属图，别让卡色分族在它们身上乱贴。
		# 名字与引擎 `_hit_unit()` 的 source 字面量逐字一致，见 `_mech_fx_of()`。
		"闪电", "噩兆", "疾风之力", "废弃机器人", "护甲爆发", "黑暗嵌合"]
## 吸取段总长（ms）：光柱走到目标位的那一刻。
const LONE_ABSORB_MS := 340
## R629（店长：「吸取到一半就开始吞噬，减少吞噬时间，让总体在1秒内」）：
## 吞噬**不等吸取演完** —— 吸取过半（= 本常量）就张嘴：光柱还在往上吸，
## 目标处已经开始收拢。两段重叠成一次连贯动作，而不是「吸完 → 停 → 再吞」两拍。
const LONE_BITE_MS := 170
## 吞噬段时长（ms）：420 → 260。配合上面的 170，整体 430ms 演完。
const LONE_SWALLOW_MS := 260
var _hand_known: Array = []     # 手牌 id 快照（保序双指针 diff，见 _hand_sync）
var _hand_known_init := false   # 首次 sync 只建快照不播（开场发牌不飞，留给巡场）
var _flyout_skip: Array = []    # 本帧「是打出不是消失」的卡 id（place/spell/effect 事件喂入，sync 消费并清空）
var _flyout_skip_all := false   # batch_transfer（手牌洗回牌库）：整批移除不播飞出
var _flyin_skip: Array = []     # 本帧「来源不是抽牌堆」的入手卡 id（swap 顶回手）
## R396（用户报「聚能炮击的抽卡动画有可能被吞，如果抽到的是另一张聚能炮击」）：
## 引擎通过 `card_gained` 报上来的「真的进了手牌」的**实例**（不是 id）。
## `_hand_sync` 靠手牌 id 序列做 diff，可「打出一张 9145 又抽到一张 9145」时序列
## 一模一样 → diff 判「没变化」→ 飞入动画被吞。这个队列专门补那种 diff 看不出的情形。
var _drawn_pending: Array = []
var _deck_fly: Array = []       # R283：卡入牌库飞行动画 {card, from, start, dur, curse}
# R362：诅咒（破绽 9154）入牌库的**展示队列** —— 用户口径「展示诅咒『破绽』，然后那张卡
# 进入卡组；一个动画完了才能结算另外一个」。三只厄倪俄同回合各塞一张时，原来三张卡背
# 同帧一起掠进牌库，根本看不清（用户报「不太明显」）。现在逐张播：
#   ① 卡面放大居中（暗幕 + 紫光 + 「诅咒」标签 + 来源）→ ② 缩小收进卡组堆 → 下一张。
# ⚠️ 排队只发生在**界面**：引擎那几张早已同时入账（牌库张数 / 抽牌顺序 / 回放一字未变）。
# ⚠️ 展示期间 `_curse_busy()` 让操作 / AI / 耳环全让路，否则玩家能在半空里出牌。
const CURSE_SHOW_MS := 560.0    # 卡面居中展示（含前 240ms 升起 + 缩放入场）
const CURSE_FLY_MS := 400.0     # 收进牌库（缩小 + 飞向卡组堆 + 换成卡背落库）
var _curse_queue: Array = []    # 待播 [{card, from}]
var _curse_cur: Dictionary = {} # 正在播 {card, from, t0, dur}
var _transform_fx: Array = []   # R284：变幻特效 {zone, slot, start, dur}（zone: hand/deck/discard）
var _deck_pulse: Array = []     # R696：卡真的进了抽牌库 → 牌堆金色脉冲 {start, dur}
# R869：失控要塞（9161）随机释放技能的**立卡**演出 —— 与上面诅咒展示同构，
# 但结尾**不飞向牌堆**（这张卡凭空释放、没有落点，飞走会误导），改成缩小 + 火光散去。
# 时序：立卡（FORT_SHOW_MS）→ **这时才回放这张卡的结算事件** → 收尾（FORT_OUT_MS）→ 下一张。
# ⚠️ 引擎是同步一口气放完的（`fort_casts` / rng 序都没改），所以这一小段事件先被
#    `_on_engine_action` 缓冲起来，再由这里按「一张卡一组」重新排播 —— 玩家看到的
#    顺序才是「先亮这张卡，再看到它的效果」，而不是「一堆飘字 + 一行总报」。
const FORT_SHOW_MS := 620.0     # 卡面居中展示（含前 200ms 升起 + 缩放入场）
const FORT_OUT_MS := 190.0      # 收尾：缩小 + 火星散去（与结算飘字重叠，不额外空等）
const FORT_GAP_MS := 90.0       # 两张之间留一口气，连放时不至于糊成一片
var _fort_buffering := false    # 正在缓冲失控要塞那一段事件
var _fort_buffer: Array = []    # 缓冲下来的 [{kind, data}]
var _fort_groups: Array = []    # 分好组的待播 [{card, name, index, total, events}]
var _fort_cur: Dictionary = {}  # 正在播 {card, group, index, total, t0, phase: show/out}
var _fort_next_at := 0          # 下一张的开始时间（错开 FORT_GAP_MS）
var _earring_missed := 0        # 耳环连出期间压下的飞出数（>3 → 收尾合并一次整体淡出）
var _void_known := 0            # void_count 快照：增量 = 这段时间被「消耗」的张数（飞出改上飞）
## R697：弃牌区张数快照。diff 期间**净减少** = 有卡从弃牌区被捞回手牌 →
## 飞入动画的起点要用弃牌堆（原来一律从抽牌堆起飞，玩家看到「凭空从牌堆抽来一张」）。
var _discard_known := 0
## R697：引擎报「这张是从弃牌区回手」的一次性标记（拒绝命运那种「先丢 N 再捞 M」
## 净值为正、靠张数快照判不出来的情形）。消费一次即清空。
var _gained_from_discard := false
# R151 批 1 · P0-4：出牌落位 —— 「place」事件用它把 _slides 的 from 换成真实松手/手牌位置
var _place_from := {}           # {pos, card_id, at}；_finish_play 武装，"place" 事件消费
# R151 批 1 · P0-3：费用变化量飘字（HP 掉血已有飘字体系，费用原来什么都没有）
var _energy_known := -1
# R151 批 2（动效设计 §四/§五）：回合归属 / 手牌下沉 / 冲击帧 / 力量跳动 / 治疗粒子 / 非法抖动
var _hand_turn_dy := 0.0     # P1-6/7：手牌区纵向偏移（敌方回合 +6 下沉；我方回合 −3 上浮）
var _turn_dim := 0.0         # P1-7：手牌区暗罩 alpha（敌方回合 0.22 —— 自绘卡面的「降饱和」等效）
var _impacts: Array = []     # {pos, start, dur}  P1-18：击破冲击白闪（60ms，锐利高光）
var _screen_flash := {}      # {start, dur}       P1-18：全屏黑白闪（仅 Boss 击破与胜利，≤40ms）
var _pow_fx: Array = []      # {cell, start, dur} P2-13：力量成长跳动 + 扩散环
var _heal_fx: Array = []     # {pos, start, dur, seed} P2-14：治疗上升光点
var _shake_card := {}        # {idx, start, dur}  P2-15：被拒的手牌回弹抖动
## R887 残像（9290）：手牌「变形瞬间」的闪光 + 上一帧每格手牌的 id（用来发现「这张刚变过」）。
## 两个都是纯界面状态：引擎里的变形是**同步**完成的，这里只是补一段 320ms 的紫光扫过，
## 让玩家看见「刚才那一下它变了」。不进引擎、不碰 RNG（相位全取 `_now()`）。
var _ai_flash := {}          # 手牌序号 -> 变形开始时刻（ms）
var _ai_seen := {}           # 手牌序号 -> 上一帧那张卡的 id
var _ai_morph_seq := 0       # 已消费的「引擎变形序号」（见 GameEngine.afterimage_morph_seq）
var _reject_flash := {}      # {"energy"?/"cell"?: {cell?, start, dur}} P2-15：目标红闪
var _pending_armor := {}
var _hp_pending: Dictionary = {}
## R1013：上一帧看到的「实际 HP」（缺键 = 还没对齐过）。HP 兜底演出的唯一判据。
## `_hp_pending` 非空 = 这一方已有专属演出（trample / hp / meteor / naval_gun / 攻击）
## 冻过这一笔 → 兜底直接跳过，绝不重复飘字。
var _hp_seen: Dictionary = {}
## R1013：格间穿透线（践踏击穿下一个单位）—— **棋盘空间**，与格心一起随滚动。
var _pierce_lines: Array = []
## R1013：「漏到 HP」冲击线 —— **屏幕空间**（HP 横幅在棋盘外，不能跟着棋盘缩放）。
var _hp_surge: Array = [] # 尚未在「命中演出」中体现的待扣生命：
								 #   单位卡面 / HP 横幅 把显示数字冻结在「实际值 + 未演出伤害之和」，
								 #   等对应的 hit / hp_hit 定时特效触发时才移除这一笔，数字才往下掉。
var _bursts: Array = []         # {pos, start, dur, col, big}                 打击爆点（扩散环+火花）
## R836：缺陷时钟「时针转动」演出 —— 棋盘正中的一只大钟面，指针转一整圈后卡住抖两下。
## 时长 1.15s：引擎侧 `end_turn(true)` 是**同步**跑完的（丢手牌 + 起新回合同一帧），
## 这段动画只负责把「时间被跳过去」演出来，不排队、不延迟、不碰时序。
## `{pos, sc, start, dur}` —— 与 `_bursts` 同一套 `_fx_pos()` 取位（跟棋盘滚动补正）。
const CLOCK_FX_MS := 1150
const CLOCK_FX_D := 240.0       # 表盘直径（棋盘坐标，随棋盘缩放）
## 素材里轴座相对纹理中心偏 (+6, +9)（512 空间，程序测的质心）——
## 绘制时整张表盘反向平移这点偏移，指针从**轴座**出发而不是从几何中心出发。
const CLOCK_FACE_PIVOT := Vector2(6.0, 9.0) / 512.0
var _clock_fx := {}
## R430：流星雨（9083）逐颗坠落 —— 引擎一批同步发 N 条 `meteor`，节奏只能在演出侧排：
## 按 `idx` 把落地时刻依次错开，每颗从屏幕上方飞 `METEOR_FLY_MS`，
## **落地那一帧**才出爆点 / 飘字 / 掉血（`_apply_delayed` 的 `meteor_land`）。
var _meteors: Array = []        # {start, land, from, to, sc, seed}           空中正在坠落的流星
var _meteor_land_at := 0        # 本批上一颗的落地时刻（下一颗从它往后排）
const METEOR_FLY_MS := 280      # 一颗的飞行时长（配合下面的起点：屏幕内能看清整段下坠）
const METEOR_GAP_MIN := 110     # 颗间最小间隔（X 很大时压到这里为止）
const METEOR_GAP_MAX := 260     # 颗间最大间隔（X = 2~3 时用这个）
const METEOR_BATCH_MS := 1500   # 一整批的飞行预算：颗数越多间隔越紧，总量压在这附近
## R431：舰炮（9201，启示者阶段 1）的**竖直激光** —— 直接在被打的那一列从天而降，
## **不从启示者身上发出**（用户口径：光柱落在「伤害那一列」）。一段三拍：
## 预热细线（从上划到列底）→ 主光柱张开 → 淡出。
var _naval_beam: Dictionary = {}   # {col, land, end, bot_row}   正在打的这道光柱
const NAVAL_BEAM_PRE_MS := 180     # 预热：一道细亮线从上垂到列底（伤害就落在这时）
const NAVAL_BEAM_HOLD_MS := 420    # 主光柱全亮
const NAVAL_BEAM_FADE_MS := 240    # 淡出
## R449：充能巨炮（9139，第二层「双机炮阵」）的**竖直炮击** —— 用户口径「炮为纵向，
## 从敌人 HP 后方发射」。炮口钉在画面顶端（敌方 HP 行之上、被顶栏挡住 → 读作「从 HP
## 后方打出来」），光柱沿这一列**只落被点名的那一格**。与舰炮 9201 的区分：舰炮是整列
## 覆盖的暖色火柱，这边是点穴式冷色激光（蓝→青→冰白）。三拍：蓄能 → 主光柱 → 淡出。
var _cannon_beams: Array = []       # {cell, start, land, end}   正在落的炮击
const CANNON_BEAM_CHARGE_MS := 260  # 蓄能：细光丝从顶端划到目标格（伤害就落在这时）
const CANNON_BEAM_HOLD_MS := 420    # 主光柱全亮（比舰炮短，但要够看清「炮打下来」这一下）
const CANNON_BEAM_FADE_MS := 220    # 淡出
const CANNON_HIT_RING_MS := 520     # R449 命中处冲击环扩散时长（锚在卡牌中心）
const CANNON_MUZZLE_Y := -14.0      # 炮口在画面顶端之外（被顶栏 / 敌方 HP 行挡住）
const CANNON_BEAM_W := 168.0        # 主光柱全宽（比舰炮 118 更宽：激光是「点穴但很粗」的一击）
## R722：激光巨炮（9241，巨炮防线）的**两列齐射**。与充能巨炮的区别只在炮口位置 ——
## 它是棋盘上的工事（中排正中），所以光柱从**它自己身上**往下走，而不是从画面顶端；
## 画法整套复用 `_cannon_beams`（同一个字典、同一个 `_draw_cannon_beams`），
## 只多带一个 `top` 键覆盖起画 y。两列之间错开 `LASER_SALVO_GAP_MS`，
## 读得出「两炮」而不是「一整片光」。
var _laser_lands: Dictionary = {}   # {col: land}   这一轮两列各自的落地时刻（hp 分支对齐用）
const LASER_SALVO_GAP_MS := 150     # 两列之间的错峰
## R957i 聚能塔（9300，机械之心 2 费稀有工事）：**攻击作为代替** —— 把抽牌库里的一发
## 「聚能炮击」朝目标打出去。与上面两种炮的区别：它打的是**技能卡**，炮口在塔自己身上，
## 弹道是一串沿直线的火点（时间差冒充飞行，同 R856 金鸭蛋），命中仍交给
## `fx_impact` 的火族爆点 —— 这里不另画第二张命中图。
## `_cannon_tower_lands` = {目标格: 炮弹落地时刻}，给 `fx_impact` 查：
## 伤害数字与爆点要等炮弹真的飞到才落，否则读起来是「血先掉、弹后到」（R361 那个毛病）。
var _cannon_tower_lands: Dictionary = {}
const CANNON_TOWER_FLY_GAP_MS := 70    # 弹道每格之间的错峰
const CANNON_TOWER_LAND_PAD_MS := 90   # 最后一格火点之后再过多久算「命中」
## R433：弹跳飞刀（9160）—— 主刀 + 每一跳排成一条**飞行链**（刀从上一个目标飞向下一个）。
## 引擎同步算完所有伤害，节奏只能在演出侧排；伤害数字与掉血由 `_fx_retime_hit`
## 把那一格的通用受击推到刀落地那一刻（删掉会连生命冻结一起丢，数字就永远不动了）。
var _knives: Array = []         # {start, land, from, to, sc, seed}
var _knife_last_at := 0         # 本批上一刀的落地时刻
const KNIFE_FLY_MS := 240       # 一刀的飞行时长
const KNIFE_GAP_MS := 80        # 刀与刀之间的最小间隔
## R431：流星雨色阶 —— **由外到内 红 → 橙 → 黄 → 白**（用户口径）。
## 尾迹从尾到头走 红→橙，头部四层同心圆补上黄与白；落地爆点复用同一套色阶，
## 保证「天上飞的那颗」和「地上炸的那一圈」是同一个东西。
const METEOR_C_OUT := Color(1.0, 0.22, 0.10, 0.30)     # 外层红晕（最外、最淡）
const METEOR_C_TAIL := Color(1.0, 0.34, 0.12, 0.90)    # 红：尾迹末端 / 落地外圈
const METEOR_C_MID := Color(1.0, 0.68, 0.16, 0.95)     # 橙：尾迹中段 / 落地中圈
const METEOR_C_CORE := Color(1.0, 0.95, 0.55, 1.0)     # 黄：亮核中层 / 落地内圈
const METEOR_C_WHITE := Color(1.0, 0.99, 0.96, 1.0)    # 白：最内芯
# R288：通用效果演出队列 + 镜头跟随（唯一口）。一场演出 = 若干**镜头段**：
# 发动者与受影者能同屏就一段演完；不能同屏就一段一个目标，**轮流**滚过去。
var _cues: Array = []           # 待播 [{cells, rows, label, col, at}]
var _cue_cur: Dictionary = {}   # 正在播的那条
var _cue_t0 := 0                # 当前 cue 的起点（0 = 空闲）
var _cue_cells: Array = []      # 本条涉及的格（cells[0] = 发动者，其余 = 受影者）
var _cue_shots: Array = []      # 镜头段 [{rows, scroll}]
var _cue_home := 0.0            # 本条开始时的滚动位置（播完回到这里）
## R321：本条的**发动者**格（-1 = 没有发动者，只有「某格受了伤」）。
## 只有它存在时才画脉冲 / 光带 / 拉镜头 —— 见 `_draw_cues()` 的注释。
var _cue_src := Vector2i(-1, -1)
var _cam_from := 0.0
var _cam_to := 0.0
var _cam_t0 := 0
var _cam_ms := 0                # >0 = 镜头正在补间（玩家一操作就取消）
var _fx_claimed: Dictionary = {}   # 护盾转发先于 fx_impact，只认领同帧同来源的下一笔
var _wake_rings: Array = []     # {pos, start, dur, col}                       沉睡单位苏醒的挣脱环（R72）
var _shake_until := 0           # 屏幕震动截止时刻
var _shake_mag := 0.0           # 屏幕震动幅度（像素）

# 打磨：音效 / 回合横幅 / 胜利彩带 / 对局记录 / 结算覆盖层
var sfx: Sfx
var _banner := {}               # {text, col, start, dur}  回合切换大字横幅
var _confetti: Array = []       # {pos, vel, rot, vr, size, col}  胜利彩带
var _log_visible := false       # 对局记录面板开关
var _menu: UiMenu = null         # Esc 主菜单（R148）—— 顶栏「记录/音效/标题/选关/地图」的收容所
var _settings_overlay: Control = null   # R655：设置页浮层（ESC 菜单「设置」开的那个）
var _map_visible := false       # 冒险地图总览面板开关（R64：战斗内查看地图，只读）
# R127：滚动容器的「上下还能滚」提示开关 —— **只在**新玩家第一局为真（判据见 ScrollHint.is_new_player）。
# 地图总览 / 棋盘格子区都**不再画滚动条**，改画半透明双箭头（画法见 ScrollHint，规范 §4.12）。
# ⚠️ R141：**棋盘**已改成常显（不再看这个开关）—— 战场 3×6 上下有空间就画；
#        这一支现在只剩「地图总览」那类进新手的容器在用。
var _show_scroll_hint := false
var _effects_visible := false   # 效果区浏览面板开关（点左侧效果区查看）
var _enemy_effects_visible := false  # 敌方效果区浏览面板开关
var _deck_visible := false      # 卡组（抽牌堆）浏览面板开关（点卡组牌堆查看，不显示顺序）
## R207：**完整卡组**面板开关（顶栏「卡组」按钮）。用户口径：「战斗内上方应该查看
## 完整卡组，右下角才是查看现有卡组」—— 上方 = `RunState.deck_ids`（本局构筑，跨战斗、
## 含附魔）；右下牌堆 = `engine.state.deck`（本场还没抽到的牌）。两者**互斥**打开。
var _run_deck_visible := false
## 完整卡组面板的卡实例缓存（见 `_run_deck_cards()`；开 / 关面板时清空）
var _run_deck_cache: Array = []
var _standalone_deck: Array[CardData] = []
var _void_visible := false      # 消耗区浏览面板开关（R155：点消耗区图标回看本局消失的卡）
var _zone_page := 0             # 区域浏览面板页码（R155 分页：滚轮 / ‹ › 翻页）
var _relics_visible := false    # 道具浏览面板开关（道具栏装不下时点它查看全部）
var _relic_scroll := 0.0        # 道具浏览面板滚动量（道具太多时滚轮翻动）
# 「英雄」（9023）的弃牌代价：上场前让玩家自己挑 4 张手牌丢掉
# _hero_pick_idx = 待上场的英雄手牌下标（-1 = 没有待付代价的卡）
var _hero_pick_idx := -1
var _hero_pick_cell := Vector2i(-1, -1)   # 英雄要落到的空格
var _pick: PickOverlay = null            # R189：全屏选卡页（8 套旧小面板的统一替换）
var _assemble_overlay: AssembleOverlay = null   # R559：拖拽组合页（传授 8084）
var _combodemo_fill := false                     # R559b 出图：预填三槽标记
var _hover_card: CardData = null  # 鼠标悬停的卡（左侧信息栏优先显示）
var _hover_zone_rect := Rect2()  # R614：区域面板里悬停那张卡的矩形（解释浮窗贴它画，见 `_draw()` 末尾）
var _hover_pl: Placement = null   # 悬停的战场单位（可显示当前生命）
var _hover_hand := -1             # 悬停的手牌下标（-1 = 无）：仅用于绘制时抬手
var _over_shown := false        # 结算覆盖层是否已弹出（边沿检测）
var over_route_fn: Callable = Callable()   # R389 烟测接缝：只记录目标，不真换场景
var _demo_story_notice := ""                 # R389 出图：--storyunlock 时假装新解锁一段
var _over_panel: PanelContainer
var _over_title: Label
var _over_hint: Label            # 结算面板副标题（难度档位信息等）
var _over_gold: Label            # R423：结算面板的金币结算行（战斗 / 硬币 / 赏金猎人 分项）
var _over_btn_restart: Button
var _over_btn_level: Button
var _over_btn_title: Button
## R546：战斗胜利面板 —— 用户口径「胜利窗口和整体风格不搭，按游戏风格重做」。
## 底板 `assets/ui/battle_win_plate.png` 是美术侧出的**空白**版（米色羊皮纸 +
## 森林绿缎带 + 黄铜包边，缎带里没有字），标题 / 金币 / 按钮全部运行时绘制。
## 与老 `_over_panel` 并存：胜利走它，失败仍走老面板 —— 缎带是「胜利」语义，
## 同一个绿缎带上写「失败」会自相矛盾。
const WIN_PANEL_SIDE := 580.0
## R548/R549：缎带标题**是美术素材** —— `assets/ui/battle_win_ribbon.png` 里是
## 「金色战斗胜利四个字 + 一圈绿缎带」的矩形裁块，运行时不再画字。
## 为什么不用 Label / 自绘金字：常规字体撑不起这块缎带（字重、压纹、字距都要逐个调），
## 自绘的金色浮雕字放大看仍是「平涂」，用户两次否过。
## ⚠️ R549 修正（用户反馈「四个字带上了很多预期外的绿色色块」）：R548 用三路遮罩把整条
## 缎带连形状一起抠（逐列绿段 + 金字补洞 + 连通域过滤），判据互相打架，字内部的中暗调像素
## 哪一路都不满足 → 被挖成小洞，贴到底板上透出底层绿色，看着就是「字上长绿斑」。
## R549 改成**矩形裁块**：四边都落在纯绿缎带内部（字 bbox 各扩 8px），矩形内像素原样保留、
## 完全不透明 —— 物理上不可能出洞；边缘只做 4px 柔化（边两侧本来就是同一块绿）。
## 盾徽 / 月桂 / 两端飘带翼全部用空白底板原生那套（少抠一块就少一处错位）。
## 2026-12-17 水彩补绘版：底板改为米色圆角板 + 顶部一块扁平绿带（无飘带翼），
## 缎带素材 `battle_win_ribbon.png` 改为**透明底纯金字**（只有「战斗胜利」四个字，
## 绿带已经画在底板里）。所以叠放坐标按新底板绿带实测重新定：
## 底板 1160→580 显示，绿带 (94,54)-(485,137) 中心 (289.5, 95.5)；
## 素材 417×95 按 0.5 显示成 208.5×47.5（半宽 104.25 / 半高 23.75）
## → 位置 (185.25, 71.75)。非中文的兜底标题框共用同一中心锚点，跟着一起走。
## 素材 417×95 按 0.5 显示成 208.5×47.5（2x 出图）。
const WIN_RIBBON_POS := Vector2(185.25, 71.75)
var _win_panel: Control
var _win_gold_box: Control            # 金币整块（本场没发金币时整块收掉）
var _win_gold_num: Label              # 「+50」大字
var _win_gold_parts: Label            # 分项来源 + 现有金币
var _win_btn: Button                  # 唯一主按钮：查看奖励 / 进入下一层 / 回地图 / 再来一局
var _win_ribbon: TextureRect = null    # R548/R549：金字+缎带矩形裁块（417×95，按 0.5 显示）
## R367：本场「输」是否已经落过记录 —— `_record_defeat()` 的幂等标记。
## 结算面板要等演出播完才弹，但记录必须在 `engine.over` 那一刻就写。
var _lose_recorded := false
var _run_boss_win := false      # run 结算：本场是否为 Boss 通关（决定按钮路由）
var _run_next_layer := 0        # Boss 通关后要进入的下一层（0 = 没有下一层 → 结束 run）
## R530：本场是**整局通关**（最后一层 Boss 打完）→ 不弹「胜利」小面板，
## 末尾改跳 `run_summary.tscn` 结算界面。判据只有 `_run_boss_win and _run_next_layer <= 0`。
var _summary_pending := false
var _summary_fail := false     # R551：_summary_pending 为真时的**失败**分支（标题/转场走失败口径）
var _lose_elapsed := 0         # R551：败北那一刻的用时（finish 会删 pending，之后 peek_elapsed 读不到）
## R339：**进战斗之前**的一份局状态快照（战斗检查点写它，而不是写当下状态）。
## 为什么：`_load_entry_level()` → `start_game()` 会跑第 1 个我方回合，
## 而 lucky 7 的跨战斗计数就在那一步 +1。检查点若在这之后写盘，
## 「继续游戏」重打这一场就等于从「已 +1」的计数起步 → 每续一次多算一格（用户报的计数错乱）。
## 顺带把开场就改动的其它局状态（回血 / 随机源步进）一起回滚成开打前的样子。
var _pre_battle_snap: Dictionary = {}
var _reward_panel: RewardPanel = null   # R119：奖励悬浮窗（掉落道具 / 卡牌奖励都在这里处理）

# 联机模式（NetSession.active 时启用）：镜像引擎 + 动作收发回放
var _net_mode := false
var _net_queue: Array = []      # 收到的对方消息（待回放）
var _net_replaying := false     # 回放间隔锁（看清对方做了什么）
var _net_wait := 0.0

@onready var toolbar: Panel = $Toolbar
@onready var turn_label: Label = $Toolbar/TurnLabel
@onready var hp_strip: Control = $Toolbar/HpStrip
@onready var status_label: Label = $Toolbar/StatusLabel
@onready var log_btn: Button = $Toolbar/LogBtn
@onready var deck_btn: Button = $Toolbar/DeckBtn
@onready var map_btn: Button = $Toolbar/MapBtn
@onready var end_turn_btn: Button = $Toolbar/EndTurnBtn
@onready var menu_btn: Button = $Toolbar/MenuBtn
# R341 洞窟绳（6048）：Boss 以外的战斗、且还带着绳子时才显示（见 `_refresh_flee_btn`）。
@onready var flee_btn: Button = $Toolbar/FleeBtn
# R388：顶栏最左的「敌方动画倍速」按钮（×1 → ×1.5 → ×2 → ×1，状态永久保存）。
@onready var speed_btn: Button = $Toolbar/SpeedBtn
# R417：左栏明细滚动视口的裁剪子节点（clip_contents=true）。父节点每帧把要画的块
# 与参数塞给它再 queue_redraw()，它负责把越界的块 / 文本像素级裁掉（Godot 4 无 draw_set_clip）。
# 节点在 _ready 里 new 出来挂上（纯绘制裁剪辅助，不进 .tscn）。
var info_clip: Control


func _ready() -> void:
	_setup_battle_layers()
	# R388：演出时钟先从真实毫秒起步（`_now()` 唯一来源）；倍速读玩家上次的选择。
	_clock_ms = float(Time.get_ticks_msec())
	GameSettings.ensure_loaded()
	_foe_speed = GameSettings.foe_speed
	_setup_battle_textures()
	_setup_battle_controls()
	_build_tut_bar()
	_build_level_menu()
	_build_over_panel()
	_build_win_panel()
	# 调试参数必须**先于** `_load_entry_level()` 解析：`--deckjson` 会把 run_active
	# 置 false，否则这次加载会按存档里那个 run 走一遍，并顺手写一份开战检查点
	# （`_mark_battle_checkpoint` 只看那时的 run_active）—— 等于污染玩家的进度。
	var _early_args := OS.get_cmdline_user_args()
	for i in _early_args.size():
		if _early_args[i] == "--deckjson" and i + 1 < _early_args.size():
			_load_debug_deck(str(_early_args[i + 1]))
	# R339：**必须在 `_load_entry_level()` 之前**抓 —— 那一句会跑开局第 1 个我方回合，
	#       跨战斗计数（lucky 7）当场 +1。检查点要的是「这一场开打之前」的局状态。
	if RunState.run_active:
		_pre_battle_snap = RunSave.snapshot()
	_load_entry_level()
	_mark_battle_checkpoint()
	# R113：顶栏按钮统一走 chip（实心 + compact —— 顶栏按钮只有 28px 高，标准内距会撑出格子）
	for _tb: Button in [log_btn, deck_btn, map_btn, end_turn_btn, menu_btn, flee_btn, speed_btn]:
		UiTheme.apply_chip(_tb, true, true)
	_sync_speed_btn()   # R388：文字 / 染色跟着上次保存的倍速
	# R119：奖励悬浮窗 —— 战斗胜利后的掉落道具 / 卡牌奖励都先入队，由它逐项展示
	_reward_panel = RewardPanel.attach(self, Vector2(12, 40))
	# R216：领到「要立刻选卡」的即时道具时，奖励界面会当场转去卡组选择页 ——
	# 跳走之前先让本场把尾收掉（房间标记完成 / Boss 推进层），否则结算会被甩掉。
	_reward_panel.on_before_pick = _settle_before_pick
	# R389：玩家自己关掉奖励窗 → 领完了就直接回地图（不再点一次结算按钮）
	_reward_panel.on_closed = _on_reward_panel_closed
	# R189：全屏选卡页 —— 乌鸦/鲸鱼/无尽/取牌/预判/命运/专注/英雄代价的统一入口。
	# 作为最后一个子节点挂上（盖住按钮栏，展开时吃掉全部点击）。
	_pick = PickOverlay.new()
	_pick.confirmed.connect(_on_pick_confirmed)
	_pick.cancelled.connect(_on_pick_cancelled)
	add_child(_pick)
	# R559：拖拽组合页（传授 8084）—— 盖在最上层，pending 时吃掉全部点击。
	_assemble_overlay = AssembleOverlay.new()
	_assemble_overlay.confirmed.connect(_on_assemble_combo_confirmed)
	# R571：`cancelled` 信号已随「取消组合」按钮一起删掉 —— 组合页只有「确认组合」一个出口。
	add_child(_assemble_overlay)
	# 命令行 -- --screenshot / -- --demo：自动化演示与截图（验证视觉效果用）
	var args := _early_args
	_demo_args = args
	_shot_pending = "--screenshot" in args or "--demo" in args
	# R764：宣传录制专用（`--trailer-clean`）—— 战斗内的说明文字（状态栏提示 / 说明类
	# 飘字 / 左栏卡牌详情）仍是硬编码中文，英文宣传片里会串味。这个开关**只影响显示**：
	# 状态栏留空、飘字只画伤害数字、左栏详情不弹，战斗规则与数值一律不动。
	# 未传该参数时行为与之前完全一致。
	_trailer_clean = "--trailer-clean" in args
	_show_scroll_hint = ScrollHint.is_new_player()   # ⚠️ 会读盘 → 只在 _ready 调一次
	_demo_pending = "--demo" in args
	if _shot_pending:
		_demo_frame = 0
		_shot_frame = 45 if "--spellshot" in args else 150  # 45 = 法术飘字进行中
	# `--deckjson` 已在 _ready 开头解析（必须早于 _load_entry_level），这里不再重复。
	_setup_demo_options(args)
	_setup_demo_common_to_relics(args)
	_setup_demo_effects_and_picks(args)
	_setup_demo_forts_and_cards(args)
	_setup_demo_skills_and_probes(args)
	_setup_demo_units_and_panels(args)
	if NetSession.active:
		_setup_net()   # 联机已停用：NetSession.active 恒为 false（大厅已移除）
	# R148：Esc 主菜单（齿轮按钮 / Esc 键都走它）—— 顶栏原来那排按钮全收进这里。
	# ⚠️ items 传的是**函数引用**：每次打开菜单重新求值，文案 / 禁用态因此总是最新的
	#    （比如「查看地图」要看本局有没有地图）。
	# （`--menu` 演示由 UiMenu 自己识别：它开着菜单出图时会强制不暂停）
	_menu = UiMenu.attach(self, _menu_items, {
		"back": "返回战斗",
		"sub": "战斗中",
	})


func _setup_battle_layers() -> void:
	# R519：宽屏适配 —— 内容固定 1280×720 舞台居中，两侧交给背景铺满（bleed）。
	# 不做这步的话，`stretch/aspect = expand` 会把逻辑视口拉成 1920×720，而坐标还写死在
	# 0..1280，于是整块 UI 贴左、右侧空一大片（顶栏右侧按钮最明显）。
	UiTheme.attach_stage(self)
	UiTheme.stretch_topbar($Toolbar)   # R519b：顶栏通屏宽，右侧按钮组贴窗口右缘
	# R417：左栏明细的可滚动裁剪视口子节点。clip_contents=true 负责像素级裁掉越界块／文本；
	# mouse_filter=IGNORE 让它不拦截父节点的左栏命中判定（仍走 _info_panel_rect().has_point）。
	var _ic := Control.new()
	_ic.name = "InfoClip"
	_ic.set_script(load("res://scripts/info_clip.gd"))
	_ic.clip_contents = true
	_ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_ic)
	info_clip = _ic
	# R754：工具按钮栏画在**独立的高层 CanvasItem** 上。它要盖住右侧那些面板
	# （敌方生命 / 回合结束 / 消耗 / 弃牌），而它们是子节点、绘制顺序在 `self._draw()`
	# **之后** —— 直接在本体里画会被整块盖掉（R754 实测：截图里只有槽、没有按钮）。
	# mouse_filter = IGNORE：它只负责画，命中判定仍走 `_gui_input` 的矩形判断。
	# ⚠️ 必须是 **CanvasLayer**，不能只是高 z_index 的 Control：右侧那排资源面板
	#    属于同一棵子树的兄弟，z_index 在这种「一边是整棵子树」的场合判不过它
	#    （R754 实测：DBG 显示每帧都在画，画面上却一点都看不到）。
	var cl := CanvasLayer.new()
	cl.name = "ToolBarLayer"
	cl.layer = 20
	add_child(cl)
	var tbl := Control.new()
	tbl.name = "ToolBarCanvas"
	tbl.set_anchors_preset(Control.PRESET_FULL_RECT)
	tbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tbl.draw.connect(func(): _paint_tool_bar(tbl))
	cl.add_child(tbl)
	_tool_bar_layer = tbl


func _setup_battle_textures() -> void:
	# 顶栏的 HpLabel / StatusLabel 在 battle.tscn 里声明了溢出策略：
	# clip_text + text_overrun_behavior=3（省略号）。状态行会串进战斗日志，长度不可控，
	# 固定 310px 会把后半句静默切掉（R113 修的）。⚠️ .tscn 里不能写 # 注释，说明只能挂在这里。
	# 战斗背景（R133）：默认按**当层**取（关卡专属图在 load_level 里换）。
	_bg_tex = UiAssets.battle_bg("", RunState.current_layer)
	# R154：卡背换新素材（assets/ui/card_back.png，清单 §2.4）—— 右下「卡组」牌堆
	# 与抽牌动画共用 `_draw_card_back` / `_draw_card_back_fade`，换这里一处全跟着变。
	_back_tex = UiAssets.card_back()
	if _back_tex == null:
		_back_tex = DataPaths.load_texture("res://assets/cardback.png")
	_frame_tex = DataPaths.load_texture("res://assets/ui/grid_frame.png")
	_fx_meteor_tex = DataPaths.load_texture("res://assets/fx/fx_meteor.png")
	_fx_beam_tex = DataPaths.load_texture("res://assets/fx/fx_beam.png")
	_fx_shine_tex = DataPaths.load_texture("res://assets/fx/fx_shine.png")
	_fx_knife_tex = DataPaths.load_texture("res://assets/fx/fx_knife.png")
	_fx_glow_tex = DataPaths.load_texture("res://assets/fx/fx_glow.png")
	_fx_laser_tex = DataPaths.load_texture("res://assets/fx/fx_laser.png")
	_fx_hit_burst_tex = DataPaths.load_texture("res://assets/fx/fx_hit_burst.png")
	# R645：龙息吐息（codex 出图 → 黑底亮度转 alpha，见 art_src/2026-11-13_龙息特效_R645）
	_fx_breath_tex = DataPaths.load_texture("res://assets/fx/fx_breath_cone.png")
	_fx_breath_impact_tex = DataPaths.load_texture("res://assets/fx/fx_breath_impact.png")
	_fx_flame_tex = DataPaths.load_texture("res://assets/fx/fx_flame.png")
	_fx_ember_tex = DataPaths.load_texture("res://assets/fx/fx_ember.png")
	_fx_shield_tex = DataPaths.load_texture("res://assets/fx/fx_shield.png")
	_fx_arc_tex = DataPaths.load_texture("res://assets/fx/fx_arc.png")
	_fx_wave_tex = DataPaths.load_texture("res://assets/fx/fx_shockwave.png")
	_fx_arc_elec_tex = DataPaths.load_texture("res://assets/fx/fx_arc_elec.png")
	_fx_lone_col_tex = DataPaths.load_texture("res://assets/fx/fx_lone_column.png")
	_fx_lone_maw_tex = DataPaths.load_texture("res://assets/fx/fx_lone_maw.png")
	_fx_lone_ring_tex = DataPaths.load_texture("res://assets/fx/fx_lone_ring.png")
	# R785：免伤力场素材（三版里挑 CAP_AURA_VARIANT 那一张）
	var _cap_aura_path := "res://assets/fx/fx_cap_aura_%02d_card.png" % CAP_AURA_VARIANT
	if ResourceLoader.exists(_cap_aura_path):
		_cap_aura_tex = load(_cap_aura_path)

	_discard_tex = DataPaths.load_texture("res://assets/ui/discard_icon.png")
	_void_tex = DataPaths.load_texture("res://assets/ui/void_icon.png")
	_hp_icon = DataPaths.load_texture("res://assets/ui/icon_health.png")
	_font = UiTheme.font()
	_font_bold = UiTheme.font_bold()


func _setup_battle_controls() -> void:
	sfx = Sfx.new()
	add_child(sfx)
	end_turn_btn.pressed.connect(_on_end_turn)
	menu_btn.pressed.connect(_open_menu)
	flee_btn.pressed.connect(_on_flee)
	speed_btn.pressed.connect(_on_speed_pressed)   # R388
	# R155：顶栏操作按钮 —— 记录（偏左）/ 卡组·地图（右侧）。不再只藏在 Esc 菜单里。
	log_btn.pressed.connect(_toggle_log)
	deck_btn.pressed.connect(_toggle_deck_panel)
	log_btn.text = GameI18n.ui("battle", "BATTLE_LOG", "记录")
	deck_btn.text = GameI18n.ui("battle", "BATTLE_FULL_DECK", "完整卡组")
	deck_btn.tooltip_text = GameI18n.ui("battle", "BATTLE_FULL_DECK_HINT", "查看本局完整卡组（包括已抽到、弃牌和消耗的构筑卡）")
	map_btn.text = GameI18n.ui("battle", "BATTLE_MAP", "地图")
	end_turn_btn.text = GameI18n.ui("battle", "BATTLE_END_TURN", "回合结束")
	flee_btn.text = GameI18n.ui("battle", "BATTLE_FLEE", "逃跑")
	map_btn.pressed.connect(_toggle_map)
	hp_strip.draw.connect(_draw_hp_strip)
	# 齿轮图标**自绘**（字体里的 ⚙ 不保证有，缺字会变成一个方框）—— 见 UiTheme.draw_gear
	menu_btn.draw.connect(_draw_menu_gear)
	for b: Button in [log_btn, deck_btn, map_btn, end_turn_btn, menu_btn, flee_btn, speed_btn]:
		b.pressed.connect(func(): sfx.play("click"))
	_ai_timer = Timer.new()
	_ai_timer.wait_time = _ai_step_sec()   # R388：按当前倍速折算（1× = 1.6s）
	_ai_timer.timeout.connect(_ai_step)
	add_child(_ai_timer)


func _setup_demo_options(args: PackedStringArray) -> void:
	if "--customdeck" in args:
		pass  # 卡组构筑已移除（肉鸽版固定初始卡组），参数保留兼容旧命令
	# R325：`--diff N` = 难度档位（出图核验「难度加成仍是白字」用）。
	# ⚠️ 必须**先于** `--level` 生效 —— 敌方攻 / 血是在 load_level 里按难度缩放的。
	# R718 出图：`--lang en|ja|es` 临时换语言 —— 核验译文与弹窗排版时不必去改 settings.cfg
	# （那份的 `chosen=false` 会被「自动探测系统语言」顶掉，手改 language 根本不生效）。
	# 只改内存里的静态值，进程退出即恢复，不落盘。
	for i in args.size():
		if args[i] == "--lang" and i + 1 < args.size():
			var want_lang := str(args[i + 1]).strip_edges().to_lower()
			if GameI18n.LANGS.has(want_lang):
				GameSettings.language = want_lang
				GameI18n.reset_cache()
	for i in args.size():
		if args[i] == "--diff" and i + 1 < args.size():
			RunState.set_difficulty(clampi(int(args[i + 1]), 0,
					RunState.DIFFICULTY_COUNT - 1))
	for i in args.size():
		if args[i] == "--level" and i + 1 < args.size():
			var li := int(args[i + 1])
			var levels := GameLevels.builtin_levels()
			if li >= 0 and li < levels.size():
				load_level(levels[li])  # 截图验证用：--level 0
		if args[i] == "--cave":
			# R467 出图：事件专属关卡「洞穴」（不在 builtin_levels 里，--level 索引不到）
			load_level(GameLevels.cave_level())
		if args[i] == "--shotframe" and i + 1 < args.size():
			_shot_frame = maxi(int(args[i + 1]), 10)  # 截图时机（帧），捕弹体/爆点用
		if args[i] == "--tutpage" and i + 1 < args.size():
			_tutshot_page = maxi(int(str(args[i + 1])), 0)
		if args[i] == "--tutid" and i + 1 < args.size():
			_tutshot_id = str(args[i + 1])
		if args[i] == "--r363col" and i + 1 < args.size():
			_r363_col = clampi(int(args[i + 1]), 0, FieldState.BOARD_COLS - 1)
		if args[i] == "--tooldemo":
			# R690 出图：工具栏塞三种（炼金炸弹 + 两个使用型），核验新药瓶图标与栏位观感。
			# 出图：`battle.tscn -- --screenshot --tooldemo --level 0 --shotframe 200`
			# R695：`--toolfull` 时故意塞满三个（核验满栏照样掉 / 换一个 / × 丢弃徽章）。
			# ⚠️ 必须写成分支：`RunState.traps` 是 `Array[int]`，三元表达式产出的是无类型
			#    Array，赋值会直接报「Invalid assignment」。
			if "--toolfull" in args:
				RunState.traps = [7001, 7002, 7004]
			elif "--bbqtool" in args:
				# R743 出图：工具栏里放一份烤肉（核验程序化图标与「使用型」观感）。
				# 出图：`battle.tscn -- --screenshot --bbqtool --level 0 --shotframe 200`
				RunState.traps = [7007, 7005, 7006]
			elif "--totemtool" in args:
				# R745 出图：工具栏里放野性图腾（核验图标 + 用掉之后的力量来源条）。
				# 出图：`battle.tscn -- --screenshot --totemtool --level 0 --shotframe 200`
				RunState.traps = [7008, 7005, 7006]
			elif "--newtools" in args:
				# R752 出图：三件新工具（万能牌 / 快送鸭 / 神秘牌）核验图标与槽内观感。
				# 出图：`battle.tscn -- --screenshot --tooldemo --newtools --level 0 --shotframe 200`
				RunState.traps = [7009, 7010, 7011]
			else:
				RunState.traps = [7001, 7005, 7006]
			RunState.run_active = true   # 栏位绘制的前置：非 run 态整条工具栏不画
		if args[i] == "--stonetool":
			# R754 出图：石头（7012，直接伤害型）+ 小血瓶 + 炸弹，核验程序化石头图标与按钮栏。
			# ⚠️ **不能挂在 `--tooldemo` 下面**：那个参数同时被 `reward_panel` 认领，
			#    会顺手弹出「获得奖励」面板把工具栏整个盖住（R754 踩过一次）。
			# 出图：`battle.tscn -- --screenshot --stonetool --toolarm --level 0 --shotframe 200`
			RunState.traps = [7012, 7005, 7001]
			RunState.run_active = true
			# 出图直接上膛（`--toolarm` 在截图模式下要等第 60 帧，这里更稳）
			_tool_use_arm = 0
			_tool_use_until = Time.get_ticks_msec() + 600000
		if args[i] == "--totemtip":
			# R782 出图：工具栏塞野性图腾并**直接上膛**，核验「使用 / 丢弃」双按钮
			# 与槽左侧的完整效果说明面板（图腾描述较长 → 折两行）。
			# 出图：`battle.tscn -- --screenshot --totemtip --level 0 --shotframe 200`
			# ⚠️ 不能挂在 `--tooldemo` 下面：那个参数被 `reward_panel` 认领，
			#    会弹出「获得奖励」面板把工具栏整个盖住（R754 踩过，R782 复现一次）。
			RunState.traps = [7008, 7005, 7006]
			RunState.run_active = true
			_tool_use_arm = 0
			_tool_use_until = Time.get_ticks_msec() + 600000
		if args[i] == "--shotms" and i + 1 < args.size():
			_shot_ms = maxi(int(args[i + 1]), 10)  # 截图时机（距演示动作的毫秒数）
		if args[i] == "--gridscroll" and i + 1 < args.size():
			# R139 演示：直接把棋盘滚动量钉在指定值（出图核验「边框跟着 3×6 战场本体滚」）。
			# 免等 3 秒巡场动画 —— 900 帧出图在本机要跑好几分钟（实测 ~5fps）。
			# ⚠️ 要写在 --level **之后**；load_level 会把 _grid_scroll 重置成 max。
			_grid_intro_t = -1.0
			_grid_scroll = clampf(float(int(args[i + 1])),
					_grid_scroll_min(), _grid_scroll_max())
		if args[i] == "--cuepin" and i + 1 < args.size():
			# R288 出图：跨屏演出有多个镜头段时，钉在第几段（0 = 发动者，1 = 第二个受影者…）
			_cue_pin = maxi(int(args[i + 1]), 0)
		if args[i] == "--gridzoom" and i + 1 < args.size():
			# R146 演示：把开场巡场的**缩放**钉在指定值（配 --gridscroll 出图核验
			# 「拖向敌方那半场时放大 / 拖回我方时还原大小」）。
			_grid_intro_t = -1.0
			_grid_zoom = clampf(float(args[i + 1]), 1.0, 2.0)


func _setup_demo_common_to_relics(args: PackedStringArray) -> void:
	if "--r328common" in args and engine != null:
		## R328 出图：**公用初始卡**（木栅栏 8001 / 攻击 8002）的卡面颜色 + 卡图跟着当前职业走。
		## 三张对拍（其余条件完全相同，只有职业不同）：
		##   `battle.tscn -- --screenshot --level 0 --r328common forest --shotframe 600`
		##   `... --r328common shadow` / `... --r328common mech`
		## 期望：森林=绿纸+爪击图 / 暗影=紫纸+匕首图 / 机械=黄铜纸+浮游炮图；
		##      木栅栏三张暂时都用同一张 8001.png（职业变体图还没做），但**纸色各自不同**。
		var rc_key := "forest"
		for i in args.size():
			if args[i] == "--r328common" and i + 1 < args.size():
				rc_key = args[i + 1]
		var rc_map := {"forest": PlayerClass.DRUID, "shadow": PlayerClass.ROGUE,
				"mech": PlayerClass.MECH}
		RunState.player_class = String(rc_map.get(rc_key, PlayerClass.DRUID))
		_grid_intro_t = -1.0            # 关掉开场巡场，钉死构图
		engine.ai_enabled = false
		engine.state.board.clear()
		engine.state.hand.clear()
		var rc_repo := CardRepo.load_json()
		engine.state.hand.append(CardData.from_dict(rc_repo.get_card(8001).to_dict()))
		engine.state.hand.append(CardData.from_dict(rc_repo.get_card(8002).to_dict()))
		engine.state.energy = 10
		status_text = "公用初始卡 · " + RunState.player_class
		_clear_hover_state()
		selection = null
		queue_redraw()
	if "--salvo" in args and engine != null:
		# R722 出图：巨炮防线（配合 `--level 16`）—— 把炮直接唤醒、重摇提示列，
		# 再在 ~1.1s 后自动交回合，用来截「玩家回合的提示线」和「两列齐射的光柱」两张图。
		# 出图：`--screenshot --level 16 --salvo --shotms 800`    → 提示线
		#       `--screenshot --level 16 --salvo --shotms 1500`   → 光柱
		_grid_intro_t = -1.0            # 关掉开场巡场（它会抢镜头，出图必须钉死构图）
		engine.ai_enabled = true
		var sv_repo := CardRepo.load_json()
		# 三列各摆一个我方单位：两列会被光柱打到、剩下那列留作「没被点名」的对照
		for sv_c in FieldState.BOARD_COLS:
			engine.state.place(CardData.from_dict(sv_repo.get_card(9014).to_dict()),
					Vector2i(4, sv_c), GameEngine.SIDE_SELF)
		# 炮原本睡 2 回合，出图等不起 —— 直接唤醒（只影响演示）
		for sv_cell: Vector2i in engine.state.board:
			var sv_q := engine.state.unit_at(sv_cell)
			if sv_q != null and sv_q.card.traits.has(GameEngine.LASER_TRAIT):
				sv_q.sleep_left = 0
		engine.state.laser_aim_cols.clear()
		engine._laser_aim_mark(GameEngine.SIDE_SELF)   # 演示专用：立刻产出提示列
		_delayed.append({"at": _now() + 1100, "kind": "salvo_demo", "data": {}})
		_shot_t0 = _now()   # 让 `--shotms` 从这一刻起算（否则会落到默认帧，拍不到提示线）
		status_text = "巨炮防线 · 两列齐射"
		queue_redraw()
	if "--r288pulse" in args and engine != null:
		# R288 出图：通用效果演出 —— 虚骨龙吐息（我方 4,1 → 敌方 2,1，两格同屏一段演完）。
		# 期望画面：龙身两圈扩散脉冲 + 上方卡名标签「龙息」+ 指向受影者的光带。
		# 出图：`battle.tscn -- --screenshot --level 0 --r288pulse --shotframe 600`
		_cue_demo = true
		_grid_intro_t = -1.0            # 关掉开场巡场（它会抢镜头，出图必须钉死构图）
		engine.ai_enabled = false
		engine.state.board.clear()
		var rp_repo := CardRepo.load_json()
		engine.state.place(CardData.from_dict(rp_repo.get_card(9014).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(rp_repo.get_card(9001).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		engine.state.hand.clear()
		status_text = "远古虚骨龙 · 龙息"
		queue_redraw()
	if "--r645breath" in args and engine != null:
		# R645 出图：龙息吐息动画 + 5 段伤害数字。
		# 期望画面：一道锥形幽紫火焰从龙口（4,1）喷向受影者（2,1），目标格在烧，
		# 伤害数字「-4」沿右上阶梯排开（5 段依次落地，不是叠成一个）。
		# 出图：`battle.tscn -- --screenshot --level 0 --r645breath --shotframe 600`
		_cue_demo = true
		_grid_intro_t = -1.0            # 关掉开场巡场，钉死构图
		engine.ai_enabled = false
		engine.state.board.clear()
		var rb_repo := CardRepo.load_json()
		engine.state.place(CardData.from_dict(rb_repo.get_card(9014).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(rb_repo.get_card(9001).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		status_text = "远古虚骨龙 · 龙息 4×5"
		_clear_hover_state()
		selection = null
		queue_redraw()
	if "--r654stun" in args and engine != null:
		# R654 出图：眩晕的常驻标记 —— 与冰封、嘲讽同屏对拍，确认形状不撞。
		# 出图：`battle.tscn -- --screenshot --level 0 --r654stun --shotframe 200`
		_grid_intro_t = -1.0            # 关掉开场巡场，钉死构图
		engine.ai_enabled = false
		engine.state.board.clear()
		engine.state.hand.clear()
		var r6_repo := CardRepo.load_json()
		engine.state.place(CardData.from_dict(r6_repo.get_card(9080).to_dict()),
				Vector2i(4, 2), GameEngine.SIDE_SELF)          # 魔像：嘲讽
		var r6_stun: Placement = engine.state.place(
				CardData.from_dict(r6_repo.get_card(8003).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_OPPONENT)      # 树人：眩晕
		var r6_frozen: Placement = engine.state.place(
				CardData.from_dict(r6_repo.get_card(8005).to_dict()),
				Vector2i(2, 2), GameEngine.SIDE_OPPONENT)      # 幽影：冰封（对照）
		engine._apply_stun(r6_stun, "演示")
		r6_frozen.frozen = true
		_banner = {}                    # 收掉「我方回合」大字横幅，别压住卡顶徽标
		status_text = "R654 眩晕标记：眩晕（金虚线环 + 星点）/ 冰封 / 嘲讽"
		_clear_hover_state()
		selection = null
		queue_redraw()
	if "--r288span" in args and engine != null:
		# R288 出图：**跨屏轮流**取证 —— 发动者 (5,1) 与受影者 (0,1) 相隔 6 行，
		# 一屏塞不下（6*110=660 > GRID_H=552），演出必须切成两段轮流看。
		# 出图：`battle.tscn -- --screenshot --level 0 --r288span --shotframe 600`
		#       `battle.tscn -- --screenshot --level 0 --r288span --cuepin 1 --shotframe 600`
		_cue_demo = true
		_grid_intro_t = -1.0            # 关掉开场巡场（它会抢镜头，出图必须钉死构图）
		engine.ai_enabled = false
		engine.state.board.clear()
		var sp_repo := CardRepo.load_json()
		engine.state.place(CardData.from_dict(sp_repo.get_card(9014).to_dict()),
				Vector2i(5, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(sp_repo.get_card(9001).to_dict()),
				Vector2i(0, 1), GameEngine.SIDE_OPPONENT)
		engine.state.hand.clear()
		status_text = "跨屏轮流：先看发动者，再看受影者"
		queue_redraw()
	if "--r288knife" in args and engine != null:
		# R288b 出图：弹跳飞刀（9160）—— 主刀 + 两跳合成**一条**演出。
		# R321 起：技能卡在手里、棋盘上没有「发动者」→ **只画三格落点环**，不连线、
		# 不挪镜头（用户口径：普通伤害不需要激光）。要看光带请用 --r288pulse（虚骨龙）。
		# 出图：`battle.tscn -- --screenshot --level 0 --r288knife --shotframe 600`
		_cue_demo = true
		_grid_intro_t = -1.0            # 关掉开场巡场（它会抢镜头）
		engine.ai_enabled = false
		engine.state.board.clear()
		var rk_repo := CardRepo.load_json()
		for rk_c: Vector2i in [Vector2i(2, 1), Vector2i(0, 1), Vector2i(1, 2)]:
			engine.state.place(CardData.from_dict(rk_repo.get_card(8003).to_dict()),
					rk_c, GameEngine.SIDE_OPPONENT)
		engine.state.hand.clear()
		status_text = "弹跳飞刀：1 费 · 主刀 5 伤 + 两跳各 3 伤"
		queue_redraw()
	if "--r285swap" in args and engine != null:
		# R285 出图：双向传送选中我方单位后，第二段候选**不能包含敌方后排**。
		# 布景：(4,1) 我方、(0,1) 敌方（敌方后排 = HP 行）、(2,2) 敌方中场。
		# 期望：只有 (2,2) 亮 —— (0,1) 换过去会把我方送进对方后排，候选里没有它。
		# 出图：`battle.tscn -- --screenshot --level 0 --r285swap --shotframe 600`
		engine.ai_enabled = false
		engine.state.board.clear()
		var rs_repo := CardRepo.load_json()
		var rs_ally: CardData = rs_repo.get_card(8003)
		var rs_foe: CardData = rs_repo.get_card(9001)
		engine.state.place(CardData.from_dict(rs_ally.to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(rs_foe.to_dict()),
				Vector2i(0, 1), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(rs_foe.to_dict()),
				Vector2i(2, 2), GameEngine.SIDE_OPPONENT)
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(
				rs_repo.get_card(GameEngine.SWAP_UNITS_ID).to_dict()))
		_swap_src = Vector2i(4, 1)
		spell_pending = 0
		spell_targets = []
		for c: Vector2i in engine.state.board:
			if c != _swap_src and engine.swap_pair_allowed(_swap_src, c):
				spell_targets.append(c)
		spell_targets.sort()
		_demo_hover_idx = 0
		status_text = "双向传送：只能换中场，后排不给换"
		queue_redraw()

	if "--enchmark" in args and engine != null:
		# R214 演示：**真实的附魔数据**出图 —— 给卡组前 4 张各塞一种商店附魔
		# （走 `RunState.enchant_mod()` 唯一口，与商店买到的完全同源），再用本关重载一次。
		# 出图核验三处：① 手牌 / 战场卡面「费用正下方的附魔标记」；
		#   ② 左栏「附魔：」行（`_demo_hover_idx = 0` 常驻悬停第 1 张）；
		#   ③ 右上「牌库」面板（deck_viewer 走 build_deck，同 id 的附魔卡不再被并进原卡）。
		# 出图：`battle.tscn -- --screenshot --level 0 --enchmark --shotframe 20`
		if not RunState.run_active:
			seed(0x214)
			RunState.start_run([], GameLayers.LAYER_DEFAULT)
		RunState.ensure_deck_mods()
		# ⚠️ 按**商店的合法条件**挑卡（不然出图里会出现「工事带伤害 +8」这种玩家
		#    永远做不到的状态，图就没法用来验收）：费用 -1 要 cost>1 且非 X 费 /
		#    伤害 +8 只给技能卡 / 次元之力只给盟友·工事 / 保存任意。一张卡只吃一个附魔。
		var em_ids := ["costdown", "damage", "dimension", "save"]
		var em_used := {}
		var em_repo := CardRepo.load_json()
		for em_id in em_ids:
			for i in RunState.deck_ids.size():
				if em_used.has(i):
					continue
				var ec: CardData = em_repo.get_card(RunState.deck_ids[i])
				if ec == null:
					continue
				var em_ok := false
				match em_id:
					"costdown": em_ok = ec.cost > 1 and not ec.x_cost
					"damage": em_ok = ec.kind == "技能"
					"dimension": em_ok = (ec.kind == "盟友" or ec.is_fort()) \
							and not ec.has_affix("次元")
					"save": em_ok = true
				if em_ok:
					RunState.deck_mods[i] = RunState.enchant_mod(em_id)
					em_used[i] = true
					break
		var em_lvl: Dictionary = RunState.pending_level
		RunState.pending_level = {}
		load_level(em_lvl if not em_lvl.is_empty() else GameLevels.builtin_levels()[0])
		# 场上也摆一张带附魔的单位 —— 战场卡面（`on_board=true`）同样要画标记
		# （`Placement` 持有的是卡副本，附魔 id 随 to_dict 走过来，smoke 里也钉着这条）。
		for em_hi2 in engine.state.hand.size():
			var hc2: CardData = engine.state.hand[em_hi2]
			if hc2.has_enchant() and (hc2.kind == "盟友" or hc2.is_fort()) \
					and engine.state.unit_at(Vector2i(4, 1)) == null:
				engine.state.place(CardData.from_dict(hc2.to_dict()), Vector2i(4, 1),
						GameEngine.SIDE_SELF)
				break
		# 左栏「附魔：」行要看出图 → 悬停**第一张带附魔的手牌**（手牌是随机抽的，
		# 不能写死下标 0 —— 那张经常正好没附魔）。
		_demo_hover_idx = -1
		for em_hi in engine.state.hand.size():
			if (engine.state.hand[em_hi] as CardData).has_enchant():
				_demo_hover_idx = em_hi
				break
		status_text = "R214 演示：卡组前 4 张带附魔（费用正下方标记 / 左栏「附魔：」行 / 牌库面板）"
		queue_redraw()
	if "--foresightdemo" in args and engine != null:
		# R472 出图：直接摊开预判的二选一面板，核验选项文字不越框。
		engine.foresight_mode = true
	if "--grantpin" in args:
		# R474 出图：把卡牌入组演出的时间轴**钉死**在指定毫秒，与帧率无关
		#（渲染帧率一抖，按 `--shotframe` 抓帧就会落在不同段落上）。
		# 200 = 浮起中 / 500 = 停住展示 / 900 = 收向卡组途中。
		var gpi := args.find("--grantpin")
		if gpi + 1 < args.size():
			UiCardGrant.set_demo_pin(maxi(int(args[gpi + 1]), 0))
			if "--grantdemo" in args:
				# R474 出图：强制播一次「卡牌入组」演出。**必须排在钉帧之后** ——
				# `grant()` 会按 `demo_pin_ms` 决定时间基准，先播再钉等于白钉。
				UiCardGrant.grant(GameEngine.FLYING_KICK_ID, _deck_pile_center(), 0)
	if "--over" in args:
		# 演示：直接进入结算（验证结算覆盖层 / 彩带 / 胜利音效）
		engine._finish("胜利", "演示：结算界面")
	if "--storyunlock" in args:
		# R389 出图：假装刚解锁一段**有正文**的剧情 —— 核验结算面板副标题 + 底部轻提示。
		# 出图：`battle.tscn -- --screenshot --over --storyunlock --shotframe 40`
		_demo_story_notice = "✦ 新剧情解锁：第一章-游移的音准"
	if "--windemo" in args and engine != null:
		# R546 出图：**胜利结算面板**（金币行 + 「查看奖励」）。走 run 模式 + 普通关，
		# 这样金币行与主按钮都跑真实路径（`gold_for_tier` / `pending_reward_count`）。
		# 出图：`battle.tscn -- --screenshot --windemo --shotframe 60`
		if not RunState.run_active:
			seed(0x546)
			RunState.start_run([], GameLayers.LAYER_DEFAULT)
		RunState.pending_node = {"type": "battle"}
		engine._finish("胜利", "演示：胜利结算面板")
	if "--combodemo" in args and engine != null:
		# R559 出图：组合组合 UI（传授 8084 全屏拖拽三栏）。直接进组合 pending。
		# 出图：`battle.tscn -- --screenshot --combodemo --shotframe 60`
		if not RunState.run_active:
			seed(0x559)
			RunState.start_run([], GameLayers.LAYER_DEFAULT)
		engine._teach_spell(GameEngine.SIDE_SELF)
		# R566 出图：`--combocards 8023,8022,8023` 把候选换成指定卡（走不到正式逻辑，
		# 只有 --combodemo 这条出图捷径会读）。用来稳定复现「同一时机」/「跨时机」两种下半文案。
		for ci in args.size():
			if args[ci] == "--combocards" and ci + 1 < args.size():
				var crepo := CardRepo.load_json()
				var clist: Array = []
				for tok in String(args[ci + 1]).split(",", false):
					var cd: CardData = crepo.get_card(int(str(tok).strip_edges()))
					if cd != null:
						clist.append(cd)
				if clist.size() >= 3:
					engine._combo_cards = clist
		if "--combodemofill" in args:
			# R559b 出图：预填三槽，看填满态（结果卡 + 绿色确认按钮 + 效果文字）。
			# overlay 在 _sync_pick 里才 open，这里打标记，open 后由 _sync_pick 补填。
			_combodemo_fill = true
	if "--comboplay" in args and engine != null:
		# R562 人工试玩：`battle.tscn -- --comboplay [forest|shadow|mech]`
		# 与 `--combodemo`（出图捷径：直接 _teach_spell + 自动截图退出）不同，这条走**真实出牌链路**：
		# 手牌里放一张该职业的传授卡，玩家自己点牌打出 → `play_from_hand` → `_teach_spell` → 三栏拖拽。
		# 费用给 6：传授卡 1 费，剩 5 费够把组合产物（按第①张卡的费用，多为 2~3 费）当场打出去看效果。
		var cp_key := "forest"
		for i in args.size():
			if args[i] == "--comboplay" and i + 1 < args.size() \
					and not String(args[i + 1]).begins_with("--"):
				cp_key = String(args[i + 1])
		var cp_map := {"forest": PlayerClass.DRUID, "shadow": PlayerClass.ROGUE,
				"mech": PlayerClass.MECH}
		var cp_teach := {"forest": 8084, "shadow": 8085, "mech": 8086}
		if not cp_map.has(cp_key):
			cp_key = "forest"
		var cp_cid: String = String(cp_map[cp_key])
		var cp_tid: int = int(cp_teach[cp_key])
		seed(0x562)
		RunState.start_run([], GameLayers.LAYER_DEFAULT, cp_cid)
		RunState.pending_level = {}
		load_level(GameLevels.builtin_levels()[0])   # 最弱的第 1 关：想试第二次也不会被打死
		# load_level 会重建 engine / 手牌，塞卡必须放在它后面。
		engine.state.hand.clear()
		var cp_repo := CardRepo.load_json()
		var cp_card := cp_repo.get_card(cp_tid)
		if cp_card != null:
			engine.state.hand.append(CardData.from_dict(cp_card.to_dict()))
		engine.state.energy = 6
		status_text = "试玩组合 · 点手牌里的传授卡（%d）打出" % cp_tid
		_clear_hover_state()
		selection = null
		queue_redraw()
	if "--bosswin" in args and engine != null:
		# R179 演示：**Boss 通关结算**（核验短按钮文案 + Boss 档卡牌三选一）。
		# 必须配 `--level <Boss 关下标>` 用（`_run_boss_win` 由关卡 tier 决定）。
		# 出图：`-- --screenshot --level 26 --bosswin --shotframe 30`
		if not RunState.run_active:
			seed(0x179)
			RunState.start_run([], GameLayers.LAYER_DEFAULT)
		RunState.pending_node = {"type": "boss"}
		engine._finish("胜利", "演示：Boss 关卡结算")
	if "--r367spent" in args and engine != null:
		# R367 出图：盆用尽 → **灰在道具栏里**（不是消失）。旁边留两件正常道具做对比。
		# 出图：`-- --screenshot --r367spent --shotframe 600`
		RunState.relics = [RunState.BASIN_RELIC_ID, 6001, 6002]
		RunState.spent_relics.clear()
		RunState.spend_relic(RunState.BASIN_RELIC_ID)
		RunState.basin_charge = 0
		engine.basin_charge = 0
		engine.self_relics = RunState.active_relics()
		if "--relicpanel" in args:
			_relics_visible = true
		status_text = "R367：不锈钢盆已耗尽 → 灰在道具栏里（其余道具照常）"
		queue_redraw()
	if "--relics" in args and engine != null:
		# 演示：右栏道具栏（截图验证用；放在 args 循环后，避免被 --level 重建覆盖）
		engine.self_relics = [6001, 6005, 6010]   # 初始白 / 奖励黄 / 事件紫
		_whisper_txt = "本回合造成的伤害 +1"
	if "--reliccount" in args and engine != null:
		# R577d 出图：按件数验「数量适应 / 满了换行 / 按行平均分配」。
		# 用法：`battle.tscn -- --screenshot --reliccount 7 --shotframe 600`
		var r577d_n := 4
		for r577d_i in args.size():
			if args[r577d_i] == "--reliccount" and r577d_i + 1 < args.size():
				r577d_n = clampi(int(args[r577d_i + 1]), 1, 16)
		var r577d_ids: Array[int] = []
		for r577d_k in r577d_n:
			r577d_ids.append(6001 + r577d_k)
		RunState.relics = r577d_ids
		engine.self_relics = r577d_ids.duplicate()
		status_text = "R577d：%d 件道具按行平均分配" % r577d_n
		queue_redraw()
	if "--relichl" in args and engine != null:
		# R577e 出图：亮的（下一次 / 本回合生效）与不亮的（常驻被动）同屏对比。
		# 用法：`battle.tscn -- --screenshot --relichl --shotframe 600`
		var hl_ids: Array[int] = [6042, 6012, 6022, 6037, 6058, 6060,
				6006, 6044, 6041, 6009, 6043, 6052]
		RunState.relics = hl_ids
		engine.self_relics = hl_ids.duplicate()
		engine.turn_number = 3
		engine.state.self_card_plays = 4      # 6042 风妖精：下一张就是第 5 张
		engine._three_bots_destroyed = 2      # 6060 三个机器人：差一个
		engine.state.curse_free = true        # 6058 咒缚：第一张卡还没打
		engine._rice_used = false             # 6012 一袋米：本回合还没受过伤
		engine.state.wild_form_used = false   # 6022 荒野形态：本场还没触发
		engine._thorn_ring_turn = -1          # 6037 荆棘指环：本回合还没触发
		status_text = "R577e：亮 = 下一次/本回合生效；不亮 = 一直在被动生效"
		queue_redraw()
	if "--r352harp" in args and engine != null:
		# R352 出图：竖琴（**一般档**）与传奇道具并排 —— 确认档位徽章与名字色都对，
		# 而不是被 R289 那条「传奇档只能是奖励道具」逼成传奇。
		# 出图：`-- --screenshot --r352harp --relicpanel --shotframe 600`
		engine.self_relics = [GameEngine.HARP_RELIC_ID, RunState.HARVEST_KNIFE_RELIC_ID]
		if "--relicpanel" in args:
			_relics_visible = true
		status_text = "R352：竖琴（一般档·深棕名字）vs 采集刀（传奇·金橙名字）"
		queue_redraw()
	if "--r343names" in args and engine != null:
		# R343 出图：道具栏 / 道具面板里「传奇 vs 普通」的名字色对比。
		# 出图命令：`-- --screenshot --r343names --shotframe 600`
		#           加 `--relicpanel` 看放大的道具面板（名字与标签是分开画的）。
		engine.self_relics = [RunState.MATCH_RELIC_ID, RunState.HARVEST_KNIFE_RELIC_ID]
		if "--relicpanel" in args:
			_relics_visible = true
		status_text = "传奇「采集刀」名字金橙，普通「火柴」仍是深棕"
		queue_redraw()
	if "--layer2" in args and engine != null:
		# 演示：第二层起始道具（截图验证用）—— 冰淇淋与汽水开场 -3 生命
		# R1068：生蛋鸭 6018 已删除，这里只演示 6016。
		engine.self_relics = [6016]
		engine.apply_battle_start_relics(repo)
		status_text = "第二层起始道具：冰淇淋与汽水（开场 -3 生命）"
		queue_redraw()


func _setup_demo_effects_and_picks(args: PackedStringArray) -> void:
	if "--p1fx" in args and engine != null:
		# R151 批 2 演示：把 P1/P2 新动画全部钉在中段（dur 拉长 → 慢帧截图也截得到）。
		# 出图命令：`-- --screenshot --level 0 --p1fx --shotframe 20`
		var pf_n := _now()
		# ① 摆一个我方单位 + 一个敌方单位（冲击白闪 / 力量跳动 / 治疗粒子 / 敌方红边的载体）
		engine.state.place(repo.get_card(8003), Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(repo.get_card(1053), Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		# ② P1-18 冲击白闪（钉在 t=0.5）
		_impacts.append({"pos": _cell_center(Vector2i(2, 1)), "sc": _grid_scroll, "start": pf_n - 30000, "dur": 60000})
		# ③ P2-13 力量跳动（钉在 t=0.5，弹跳峰值 1.35 + 扩散环中段）
		_pow_fx.append({"cell": Vector2i(4, 1), "start": pf_n - 30000, "dur": 60000})
		# ④ P2-14 治疗上升光点（钉在上升中段）
		for pf_i in 4:
			_heal_fx.append({"pos": _cell_center(Vector2i(4, 1)), "sc": _grid_scroll,
					"start": pf_n - 30000 - pf_i * 2000, "dur": 60000, "seed": pf_i})
		# ⑤ P1-6/7 敌方回合态（直接钉死缓动终值：红边呼吸 + 手牌下沉 + 暗罩 + 敌方费用框）
		engine.current_side = GameEngine.SIDE_OPPONENT
		_hand_turn_dy = 6.0
		_turn_dim = 0.22
		# ⑥ P2-15 拒绝抖动 + 费用面板红闪（钉在 t=0.5）
		if not engine.state.hand.is_empty():
			_shake_card = {"idx": 0, "start": pf_n - 30000, "dur": 60000}
		_reject_flash["energy"] = {"start": pf_n - 30000, "dur": 60000}
		status_text = "演示：P1/P2 新动画钉帧（敌方回合态 / 冲击闪 / 力量跳动 / 治疗粒子 / 拒绝抖动）"
		queue_redraw()
	if "--demonretal" in args and engine != null:
		# R958 演示：恶魔鸭 9116 醒着挨打 → 反击 2 点，爪痕落在**受伤者**身上。
		# ⚠️ 走**真实引擎路径**（_hit_unit → _demon_duck_hurt → _demon_duck_retaliate →
		#    事件 → 本文件的 "demon_retaliate" 分支），不手搓特效塞队列 ——
		#    这样出图顺带核验了整条因果链，图对了就说明链路没断。
		# 出图：`battle.tscn -- --screenshot --level 0 --demonretal --shotms 300`
		var dd_card := repo.get_card(GameEngine.DEMON_DUCK_ID)
		var dd_duck: Placement = null
		if dd_card != null:
			# 落在 (2,2)：关卡自带敌人在 y=1，避开它，别让 place 因占位静默失败。
			# ⚠️ place() 返回 Placement（拒绝时 null），**不是** bool。
			dd_duck = engine.state.place(dd_card, Vector2i(2, 2), GameEngine.SIDE_OPPONENT)
		if dd_duck != null:
			dd_duck.sleep_left = 0   # 醒着（>0 时只走「挨打 -1 沉睡」，轮不到反击）
			dd_duck.armor = 0        # 甲已破（甲还在时 dealt<=0，判据直接 return）
			# 只放**一个**我方单位 → 反击目标池只有它，随机也必然落在它身上（出图可复现）
			# ⚠️ 列只能是 0..2（棋盘 3 列）；y=3 是越界格，会画到棋盘外压住右侧面板。
			engine.state.place(repo.get_card(8003), Vector2i(4, 1), GameEngine.SIDE_SELF)
			_banner = {}                 # 收掉「我方回合」大字横幅，别压住棋盘
			_shot_t0 = _now()
			engine._hit_unit(dd_duck, 1, "演示")
		status_text = ("演示：恶魔鸭醒着受伤 → 反击 2 点（爪痕落在受伤者身上）"
				if dd_duck != null else "演示失败：恶魔鸭没落位（格子被占）")
		queue_redraw()
	if "--moveslide" in args and engine != null:
		# R171 演示：钉一段「移动滑行」中段（dur 拉长），配合 --gridscroll 验证滚动补正 ——
		# 修正前单位按「创建时滚动量」渲染、脱离棋盘点；修正后贴着格间轨道走。
		# ⚠️ sc 钉 max：本旗标在参数循环**之后**执行，此时 --gridscroll 已生效，
		#    要模拟「创建时滚动=max、之后玩家滚到 -16」必须显式写死。
		# 出图命令：`-- --screenshot --level 0 --moveslide --gridscroll -16 --shotframe 40`
		var ms_pl: Placement = null
		var ms_cell := Vector2i(-1, -1)
		for ms_pair in engine.state.iter_board():
			ms_cell = ms_pair[0]
			ms_pl = ms_pair[1]
		if ms_pl != null:
			# 取**最后**一个单位（通常在我方底排），从上一格滑入 —— 位移量看得见
			var ms_from := Vector2i(maxi(ms_cell.x - 1, 0), ms_cell.y)
			if ms_from == ms_cell:
				ms_from = Vector2i(ms_cell.x + 1, ms_cell.y)
			_slides[ms_pl] = {"from": _cell_center(ms_from), "to": _cell_center(ms_cell),
					"sc": _grid_scroll_max(), "from_grid": true,
					"start": _now() - 150, "dur": 180000}
		status_text = "演示：移动滑行钉帧（--gridscroll 验证滚动补正）"
		queue_redraw()
	if "--handfly" in args and engine != null:
		# R151 演示：P0 手牌因果动画钉在飞行中段（dur 拉长 → 慢帧截图也截得到）。
		# 出图命令：`-- --screenshot --level 0 --handfly --shotframe 20`
		var hf_n := _now()
		# ① P0-4 落位：走真实武装 + 出牌路径，再把 slide 拉长钉住（from_scale 视觉）
		var play_idx := -1
		for hi in engine.state.hand.size():
			var hc: CardData = engine.state.hand[hi]
			if (hc.kind == "盟友" or hc.is_fort()) and engine.cost_of(hc) <= engine.state.energy:
				play_idx = hi
				break
		if play_idx >= 0 and engine.state.unit_at(Vector2i(4, 1)) == null:
			_place_from = {"pos": Vector2(HAND_CX, OWN_HAND_Y - 60),
					"card_id": (engine.state.hand[play_idx] as CardData).id, "at": hf_n}
			engine.play_from_hand(play_idx, Vector2i(4, 1))
			var placed: Placement = engine.state.unit_at(Vector2i(4, 1))
			if placed != null and _slides.has(placed):
				_slides[placed]["start"] = hf_n - 60
				_slides[placed]["dur"] = 180000
		# ② P0-1/2：飞入卡背 ×2 + 弃牌飞出 + 消耗上飞（t 钉在 ~0.35）
		_hand_known = []
		for c in engine.state.hand:
			_hand_known.append(c.id)
		_hand_known_init = true
		var hn: int = engine.state.hand.size()
		if hn >= 1:
			_hand_fly.append({"mode": "in", "card": engine.state.hand[0],
					"from": Vector2(DECK_X + ZONE_W / 2.0, DECK_Y + ZONE_H / 2.0),
					"slot": 0, "start": hf_n - 21000, "dur": 60000})
		if hn >= 2:
			_hand_fly.append({"mode": "out_d", "card": engine.state.hand[1],
					"from_rect": _hand_old_rect(maxi(hn, 4), 2),
					"start": hf_n - 21000, "dur": 60000})
		if hn >= 3:
			_hand_fly.append({"mode": "out_v", "card": engine.state.hand[2],
					"from_rect": _hand_old_rect(maxi(hn, 4), 1),
					"start": hf_n - 21000, "dur": 60000})
		status_text = "演示：手牌飞行动画钉帧（飞入 ×1 / 弃牌 ×1 / 消耗 ×1 / 落位缩放 ×1）"
		queue_redraw()
	if "--icecream" in args and engine != null:
		# 演示：冰淇淋与汽水（6016）—— 第 1 回合 +4 费用 / 多抽 3 张 → 台词飘字。
		# 必须重跑 load_level：第 1 回合结算发生在 start_game 内部，
		# 而 load_level 会用 RunState.relics 覆盖 engine.self_relics。
		RunState.relics = [6016]
		load_level(GameLevels.builtin_levels()[0])
		status_text = "冰淇淋与汽水：第 1 回合 +4 费用 / 多抽 3 张 ——「你跑不过我你信吗」"
		_shot_t0 = _now()
		queue_redraw()
	if "--fan" in args and engine != null:
		# 演示：扇形手牌 + 手牌上限 —— 继续抽到满手 10 张（第 3 次会广播 hand_full），
		# 并把中间一张伪装成「悬停抬起」（截图验证用）
		engine._draw_many(4)
		_hover_hand = engine.state.hand.size() / 2
		# 悬停 = 抬手 + 左侧详细效果面板（真机上是同一件事，截图要一起验证）
		_hover_card = engine.state.hand[_hover_hand]
		status_text = "扇形手牌：%d/%d 张（重叠 + 弧线），悬停抬起" % [
				engine.state.hand.size(), FieldState.HAND_LIMIT]
		_shot_t0 = _now()
		queue_redraw()

	if "--hero" in args and engine != null:
		# 演示：二层事件「绝赞五换一」的奖励卡「英雄」（9023）——
		# 上场必须额外丢弃 4 张手牌 → 直接打开「选择 4 张丢弃」面板（截图验证用）。
		var hero_card := repo.get_card(GameEngine.HERO_CARD_ID)
		if hero_card != null:
			while engine.state.hand.size() < 6:   # 英雄 + 至少 5 张可弃的
				if engine.state.draw() == null:
					break
			engine.state.hand.append(hero_card)
			_hero_pick_idx = engine.state.hand.size() - 1
			_hero_pick_cell = Vector2i(4, 1)
			status_text = "英雄的代价：选择 4 张手牌丢弃"
			_shot_t0 = _now()
			queue_redraw()
	if "--wmheal" in args and engine != null:
		# 演示：白魔法师回合开始的治疗（白魔法师压到 30%、骑士压到 40% →
		# 百分比最低的是白魔法师 → 结束回合后它给自己 +10）
		for c: Vector2i in engine.state.board.keys():
			var pp: Placement = engine.state.board[c]
			if pp.card.id == 9001:
				pp.health = 12          # 12/30 = 40%
			elif pp.card.id == 9021:
				pp.health = 30          # 30/100 = 30% ← 百分比最低
		_on_end_turn()
		_shot_t0 = _now()
	if "--pear" in args and engine != null:
		# 演示：鸭梨（6019）——我方 HP 受伤 → 最大生命 +1（只提高上限，不回复生命）
		engine.self_relics = [6019]
		var pear_before: int = engine.state.max_hp_self
		engine._damage_player(GameEngine.SIDE_SELF, 5, "演示：鸭梨")
		status_text = "鸭梨：受到 5 点伤害 → 最大生命 %d → %d（当前生命不回复）" % [
				pear_before, engine.state.max_hp_self]
		_shot_t0 = _now()
		queue_redraw()
	if "--runclear" in args and engine != null:
		# R530 出图：**第三层 Boss 通关** → 应当跳过「胜 利」小面板，直接切到结算界面。
		# 用法：`battle.tscn -- --screenshot --runclear --shotframe 9999`
		# （`--shotframe 9999` = 战斗侧不抓帧，让结算页自己的 1.6s 定时器去拍）。
		load_level(GameLevels.boss_level(GameLayers.LAYER_THREE))
		RunState.run_active = true
		RunState.current_layer = GameLayers.LAYER_THREE
		RunState.pending_node = {"type": "boss"}
		RunState.total_damage = 13847
		RunState.total_battle_wins = 24
		RunState.total_elite_wins = 5
		engine._finish("胜利", "演示：第三层 Boss 通关")
		queue_redraw()
	if "--bossnext" in args and engine != null:
		# 演示：第一层 Boss 通关 → 结算面板出现「进入第二层」按钮（截图验证用；
		# 配合 --level <Boss 关下标>）
		RunState.run_active = true
		RunState.current_layer = GameLayers.LAYER_DEFAULT
		RunState.hp = 30
		RunState.pending_node = {"type": "boss"}
		engine._finish("胜利", "演示：第一层 Boss 通关")
		queue_redraw()
	if "--newcards" in args and engine != null:
		# 演示：三张新卡（2026-09-30）的视觉验证 ——
		#   协同攻击 9035：我方场上 2 个盟友 → 实际费用 3-2=1，手牌费用圆显绿
		#   森林守护 9037：给一个盟友加「守护」→ 战场单位画绿环
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(GameEngine.COORD_ATTACK_ID))
		engine.state.hand.append(repo.get_card(GameEngine.BEAST_HEART_ID))
		engine.state.energy = 5
		engine.state.place(repo.get_card(8003), Vector2i(4, 0), GameEngine.SIDE_SELF)  # 农民（盟友）
		engine.state.place(repo.get_card(8003), Vector2i(4, 2), GameEngine.SIDE_SELF)  # 农民（盟友）
		engine._forest_guard(GameEngine.SIDE_SELF, Vector2i(4, 0))   # 4,0 的农民获得森林守护（绿环）
		_hover_hand = 0
		_hover_card = engine.state.hand[0]
		status_text = "三张新卡：协同攻击（2 盟友 → 费用 3→1，绿色）+ 森林守护（绿环）"
		_shot_t0 = _now()
		queue_redraw()
	if "--reloadpick" in args and engine != null:
		# 演示（R205）：填充（9146）现在**弹全屏选卡页**选目标 —— 出图核验候选、描述条与底栏按钮
		# （`_sync_pick()` 在 `_process` 里自动 open）。
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(8002))                  # 攻击（候选）
		engine.state.hand.append(repo.get_card(GameEngine.RELOAD_ID))  # 填充（自己，不入候选）
		engine.state.hand.append(repo.get_card(8004))                  # 熊（候选）
		engine.state.energy = 3
		_reload_idx = 1
		# 选卡页由 `_sync_pick()` 在 `_process` 里自动开（`_ready` 阶段 anchors 还没结算，
		# 这里 open 会告警「size overridden after _ready」）→ 只记下「展开后预选第 1 张」。
		_demo_pick_sel = 0
		status_text = "R205：填充 → 弹出选卡页，点一张手牌变形成聚能炮击"
		_shot_t0 = _now()
		queue_redraw()
	if "--transcendvoid" in args and engine != null:
		# 演示（R213）：超越极限（8053）带「次元」→ 打出后进**消耗区**（右列 VOID），
		# 不再进弃牌区。出图核验：`battle.tscn -- --screenshot --transcendvoid --shotframe 20`
		RunState.player_class = PlayerClass.MECH
		engine.state.board.clear()
		engine.state.discard.clear()
		engine.state.void_cards.clear()
		engine.state.void_count = 0
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.TRANSCEND_ID).to_dict()))
		engine.state.energy = 5
		engine.use_spell(0, Vector2i(4, 1))
		status_text = "R213：超越极限带「次元」→ 打出后进消耗区（VOID %d / 弃牌区 %d）" % [
				engine.state.void_count, engine.state.discard.size()]
		_shot_t0 = _now()
		queue_redraw()
	if "--reloaddrag" in args and engine != null:
		# 演示（R213）：填充**拖拽也能发动** —— 拖到棋盘任意处松手 = 弹选卡页。
		# 出图核验三件事：① 棋盘整片「可释放区域」外框；② 标签写「松手 → 弹出选卡页」
		# （不是含糊的「可释放区域」，免得玩家以为拖上去就直接打出去了）；
		# ③ 卡跟着光标走。出图：`battle.tscn -- --screenshot --reloaddrag --shotframe 20`
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(GameEngine.RELOAD_ID))
		engine.state.hand.append(repo.get_card(8002))
		engine.state.hand.append(repo.get_card(8004))
		engine.state.energy = 3
		_start_drag(0, _hand_rect(0).get_center())
		_drag_pos = _cell_center(Vector2i(4, 1))
		status_text = "R213：填充拖到棋盘任意处松手 → 弹出选卡页（拖拽也能发动）"
		_shot_t0 = _now()
		queue_redraw()
	if "--sysuppick" in args and engine != null:
		# 演示（R209）：系统升级（8039）也弹全屏选卡页 —— 候选**只列盟友 / 工事**，
		# 技能卡（攻击 8002）不进候选（旧点击式会让人点了才被拒）。
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(8004))                  # 熊（候选）
		engine.state.hand.append(repo.get_card(GameEngine.SYS_UPGRADE_ID))
		engine.state.hand.append(repo.get_card(8002))                  # 攻击（技能，不入候选）
		engine.state.energy = 3
		_sys_upgrade_idx = 1
		_demo_pick_sel = 0
		status_text = "R209：系统升级 → 选卡页只列盟友 / 工事（技能卡不在候选里）"
		_shot_t0 = _now()
		queue_redraw()
	if "--recyclepick" in args and engine != null:
		# 演示（R209）：回收（8064）—— 候选 = 手里**任意**一张卡（技能卡也能回收）。
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(8002))                  # 攻击（技能，候选）
		engine.state.hand.append(repo.get_card(GameEngine.RECYCLE_ID))
		engine.state.hand.append(repo.get_card(8004))                  # 熊（候选）
		engine.state.energy = 3
		_recycle_idx = 1
		_demo_pick_sel = 0
		status_text = "R209：回收 → 选卡页列出全部手牌（除回收自己）"
		_shot_t0 = _now()
		queue_redraw()
	if "--lightenpick" in args and engine != null:
		# 演示（R269）：轻量化（8068）也有全屏选卡页 —— 候选**只列盟友**
		# （工事不进候选：移速对工事恒为 0，用户口径是「一个随从」；技能卡同理）。
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(8004))                  # 熊（候选）
		engine.state.hand.append(repo.get_card(GameEngine.HAND_LIGHTEN_ID))
		engine.state.hand.append(repo.get_card(8001))                  # 木栅栏（工事，不入候选）
		engine.state.hand.append(repo.get_card(8002))                  # 攻击（技能，不入候选）
		engine.state.energy = 9
		_sys_upgrade_idx = 1
		_demo_pick_sel = 0
		status_text = "R269：轻量化 → 选卡页只列盟友（工事 / 技能卡不在候选里）"
		_shot_t0 = _now()
		queue_redraw()
	if "--sharedshield" in args and engine != null:
		# 演示（R269）：共享护盾（8069）→ 己方盟友挂字段「共享护盾」+ 算一层改造；
		# 之后**我方 HP 要掉血时改由它承受**（战场绿环与结算都读 `absorbs_for_hp()`）。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 9
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.SHARED_SHIELD_ID).to_dict()))
		engine.use_spell(0, Vector2i(4, 1))
		var r269_demo_tp: Placement = engine.state.unit_at(Vector2i(4, 1))
		engine._damage_player(GameEngine.SIDE_SELF, 5, "演示：共享护盾")
		_hover_card = r269_demo_tp.card
		_hover_pl = r269_demo_tp
		_hover_hand = -1
		status_text = "R269：共享护盾 → 树人 %d 层改造；我方 HP 吃 5 点全由它承受（HP %d / 树人 %d）" % [
				r269_demo_tp.upgrade_stacks, engine.state.hp_self, r269_demo_tp.health]
		_shot_t0 = _now()
		queue_redraw()
	if "--nightduck" in args and engine != null:
		# 演示（R270）：夜鸭 9027 的「惧光」—— **奇数回合**移速 -1、攻击距离 -1、力量减半。
		# 配 `--level 11`（夜鸭阵：中排两只夜鸭）出图；再加 `--nightduckeven` 看偶数回合对照。
		engine.turn_number = 2 if "--nightduckeven" in args else 1
		engine._refresh_night_owl()
		var r270_p: Placement = null
		for cc: Vector2i in engine.state.board:
			var q: Placement = engine.state.board[cc]
			if q.card != null and q.card.id == GameEngine.NIGHT_DUCK_ID:
				r270_p = q
				break
		if r270_p != null:
			_hover_pl = r270_p
			_hover_card = r270_p.card
			_hover_hand = -1
			_banner = {}   # 出图清横幅：否则「我方回合 · 第 N 回合」会压住卡顶的惧光徽标
			status_text = "R324：夜鸭 第 %d 回合 → 场上 速 %d / 攻程 %d / 攻 %d（卡面 %d / %d / %d）" % [
					engine.turn_number, r270_p.effective_speed(), r270_p.effective_range(),
					r270_p.effective_power(),
					r270_p.card.move_speed, r270_p.card.attack_range, r270_p.card.power]
		_shot_t0 = _now()
		queue_redraw()
	if "--r271" in args and engine != null:
		# 演示（R271）：创意（8070）—— 效果区一张 → **回合开始**选一张手卡变形成一张
		# 随机「被改造时有额外效果」的卡，并使其获得改造：生命 +2。
		# 出图看的是**选卡页**（`_sync_pick()` 每帧驱动，pending 一置上就弹出）。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		for r271_nid: int in [8003, 8019, 8055]:
			engine.state.hand.append(CardData.from_dict(repo.get_card(r271_nid).to_dict()))
		engine.state.effects.clear()
		engine.state.effects.append(
				CardData.from_dict(repo.get_card(GameEngine.CREATION_ID).to_dict()))
		engine.state.energy = 7
		engine._creation_tick(GameEngine.SIDE_SELF)
		status_text = "R271：创意（8070）→ 回合开始，选 1 张手牌变成随机「被改造有额外效果」的卡，并获改造：生命 +2"
		_shot_t0 = _now()
		queue_redraw()
	if "--r271cannon" in args and engine != null:
		# 演示（R271）：报废（8071）—— 手牌里**其他所有卡**变成「聚能炮击」，
		# 且这些卡**本回合**费用为 0（左栏「费用 0」；离开手卡即恢复原价 1）。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(repo.get_card(GameEngine.SCRAP_ID).to_dict()))
		for r271_nid2: int in [8003, 8019, 8055]:
			engine.state.hand.append(CardData.from_dict(repo.get_card(r271_nid2).to_dict()))
		engine.state.energy = 9
		engine.use_spell(0)
		if not engine.state.hand.is_empty():
			_hover_card = engine.state.hand[0]
			_hover_hand = 0
			_hover_pl = null
		status_text = "R271：报废（8071）→ 手牌其余 %d 张全变「聚能炮击」，本回合费用 %d（原价 1）" % [
				engine.state.hand.size(), engine.cost_of(engine.state.hand[0]) if not engine.state.hand.is_empty() else -1]
		_shot_t0 = _now()
		queue_redraw()
	if "--r271mnemo" in args and engine != null:
		# 演示（R271）：谟涅摩叙涅（8072）—— 在场时**所有敌人力量 -X**（X = 本卡改造层数）。
		# 这里给 2 层改造 → 每个敌人 -2 力；悬停一个敌人看左栏力量被压后的数值。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 7
		var r271_mn: CardData = CardData.from_dict(
				repo.get_card(GameEngine.MNEMOSYNE_ID).to_dict())
		r271_mn.upgrade_stacks = 2
		engine.state.place(r271_mn, Vector2i(4, 1), GameEngine.SIDE_SELF)
		var r271_mn_p: Placement = engine.state.unit_at(Vector2i(4, 1))
		if r271_mn_p != null:
			r271_mn_p.upgrade_stacks = 2
		engine._refresh_mnemosyne()
		var r271_enemy: Placement = null
		for r271_c: Vector2i in engine.state.board:
			var r271_q: Placement = engine.state.board[r271_c]
			if r271_q != null and r271_q.owner == GameEngine.SIDE_OPPONENT:
				r271_enemy = r271_q
				break
		if r271_enemy != null:
			_hover_pl = r271_enemy
			_hover_card = r271_enemy.card
			_hover_hand = -1
			status_text = "R271：谟涅摩叙涅 %d 层改造 → %s 力量 %d（卡面 %d）" % [
					r271_mn_p.upgrade_stacks if r271_mn_p != null else 0,
					r271_enemy.card.card_name, r271_enemy.effective_power(),
					r271_enemy.card.power]
		_shot_t0 = _now()
		queue_redraw()
	if "--r271daedalus" in args and engine != null:
		# 演示（R271）：代达罗斯（8060）重做 —— 入场时**本次对战中每用过一张聚能炮击 → 生命 +3**，
		# 且本回合手卡里的「聚能炮击」费用为 0。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 9
		engine.state.self_cannon_plays = 3
		engine.state.hand.append(
				CardData.from_dict(repo.get_card(GameEngine.ENERGY_CANNON_ID).to_dict()))
		engine.state.hand.append(
				CardData.from_dict(repo.get_card(GameEngine.ENERGY_CANNON_ID).to_dict()))
		var r271_dd: CardData = CardData.from_dict(repo.get_card(GameEngine.DAEDALUS_ID).to_dict())
		engine.state.place(r271_dd, Vector2i(4, 0), GameEngine.SIDE_SELF)
		var r271_dp: Placement = engine.state.unit_at(Vector2i(4, 0))
		if r271_dp != null:
			engine._daedalus_enter(r271_dp)
			_hover_pl = r271_dp
			_hover_card = r271_dp.card
			_hover_hand = -1
			status_text = "代达罗斯 16+3×%d=%d 血 / 手卡炮击 %d 费" % [
					engine.state.self_cannon_plays, r271_dp.health,
					engine.cost_of(engine.state.hand[0]) if not engine.state.hand.is_empty() else -1]
		_shot_t0 = _now()
		queue_redraw()


func _setup_demo_forts_and_cards(args: PackedStringArray) -> void:
	if "--r288fort" in args and engine != null:
		# 演示（R288）：失控要塞（9161）—— 本次对战中每用过一张「聚能炮击」
		# → 随机释放一张机械之心技能卡（随机目标 / 落点，不消耗费用）。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 6
		# R404：失控要塞的 X 从「用过的聚能炮击」改成「变化过的牌」
		engine.state.self_card_changes = 3
		engine.state.hand.append(
				CardData.from_dict(repo.get_card(GameEngine.OUT_OF_CONTROL_FORT_ID).to_dict()))
		# 手牌里留一张盟友，给「系统升级 / 轻量化」这类需要**选手牌**的技能当目标。
		engine.state.hand.append(
				CardData.from_dict(repo.get_card(8029).to_dict()))
		engine.play_from_hand(0, Vector2i(5, 0))
		var r288_names := ""
		for r288_n: String in engine.fort_casts:
			r288_names = r288_n if r288_names == "" else "%s, %s" % [r288_names, r288_n]
		status_text = "失控要塞 入场（本次对战已变化 %d 张牌）→ 随机释放 %d 张技能：%s" % [
				engine.state.self_card_changes, engine.fort_casts.size(), r288_names]
		_shot_t0 = _now()
		queue_redraw()
	if "--r118" in args and engine != null:
		# 演示（R118）—— 一屏同时看两件事：
		#   ① 救援构装体 8056（交换 + 超负荷，R957d）同时放**手牌**与**战场**：手牌卡面写
		#      「盟友 · 交换　超负荷」，战场卡面**只剩「超负荷」**（交换上场后已不起作用）。
		#      两处可直接对照。
		#   ② 一个「已移动、还没攻击」的单位 + 一次**误点空位**之后的状态：
		#      选区 / 绿色移动格 / 红色攻击格全部留着，选中格挂琥珀「取消?」角标
		#      —— 再点一次空位才真取消（放弃攻击并横置）。
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(8056))
		engine.state.hand.append(repo.get_card(8001))
		engine.state.energy = 9
		engine.state.place(repo.get_card(8056), Vector2i(4, 1), GameEngine.SIDE_SELF)
		var r118_u := engine.state.unit_at(Vector2i(4, 1))
		if r118_u != null:
			r118_u.moved = true
			r118_u.tapped = false
		_hover_hand = 0
		_hover_card = engine.state.hand[0]
		_on_board_click(Vector2i(4, 1))        # 选中它（已移动 → 只剩攻击权）
		var r118_far := Vector2i(-1, -1)
		for r118_r in FieldState.BOARD_ROWS:
			for r118_c in FieldState.BOARD_COLS:
				var r118_cl := Vector2i(r118_r, r118_c)
				if engine.state.unit_at(r118_cl) != null:
					continue
				if (r118_cl - Vector2i(4, 1)).length() < 3.0:
					continue
				r118_far = r118_cl
				break
			if r118_far.x >= 0:
				break
		if r118_far.x >= 0:
			_on_board_click(r118_far)          # 误点一个空位 → 只「上膛」
		status_text = "R118：① 战场卡面只标「超负荷」，「交换」只在手牌写"
		status_text += "② 误点空位只上膛 —— 琥珀「取消?」= 再点一次才取消"
		_shot_t0 = _now()
		queue_redraw()
	if "--r307statue" in args and engine != null:
		# R307 演示：道具栏里「雕像（3）」—— 名字旁显示累计使用张数（出图核验）。
		RunState.relics = [6039, 6035]
		engine.self_relics = [6039, 6035]
		RunState.statue_charge = 3
		status_text = "R307：雕像（3）= 道具名旁显示累计张数（每 10 张回 1 费用）"
		queue_redraw()
	if "--r303tip" in args and engine != null:
		# R303 演示：提及浮窗**完整版**（卡面 + 效果正文 + 字段解释）——
		# 用一张自带字段的卡（救援构装体 8056 带「交换」），钉住浮窗不看鼠标。
		# 出图：`battle.tscn -- --screenshot --level 0 --r303tip --shotframe 600`
		var rt_c: CardData = repo.get_card(8056)
		_mention_pin = {"kind": "card", "id": rt_c.id, "name": rt_c.card_name,
				"rect": Rect2(INFO_X + 24.0, 250.0, 70.0, 16.0)}
		_hover_mention = {}
		_hover_card = null
		_hover_hand = -1
		selection = null
		status_text = "R303：提及浮窗 = 卡面 + 效果正文 + 字段解释（不只是卡面）"
		queue_redraw()
	if ("--r297hand" in args or "--r302mention" in args) and engine != null:
		# R297 演示②：**手牌技能卡**（没有力量 / 生命框）—— 效果框 + 字段框 + 附魔框。
		# 出图：`battle.tscn -- --screenshot --level 0 --r297hand --shotframe 600`
		engine.state.hand.clear()
		engine.state.energy = 9
		var rh_card: CardData = null
		for rh_c: CardData in repo.all_cards():
			if rh_c.kind == "技能" and rh_c.group == "player" \
					and rh_c.effect_text.length() > 28:
				rh_card = CardData.from_dict(rh_c.to_dict())
				break
		if rh_card != null:
			rh_card.add_affix("次元")
			rh_card.enchant = "damage"
			engine.state.hand.append(rh_card)
			_demo_hover_idx = engine.state.hand.size() - 1
			_hover_pl = null
			selection = null
		status_text = ("R302：悬停「素体」才弹卡面 —— 详情底部不再固定列提及"
				if "--r302mention" in args
				else "R297：手牌技能卡 —— 只有效果框 / 字段框 / 附魔框（没有数值框）")
		queue_redraw()
	if "--r297boxes" in args and engine != null:
		# R297 演示：左栏「框体流」验收 —— 一个单位同时带「字段 ×3 / buff ×5 / 附魔 ×1」，
		# 效果文案也够长（效果框因此比别人高，正好验「框高随文字量变」）。
		# 出图：`battle.tscn -- --screenshot --level 0 --r297boxes --shotframe 600`
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 9
		var rb_card: CardData = CardData.from_dict(repo.get_card(8056).to_dict())
		rb_card.add_affix("嘲讽")
		rb_card.add_affix("疾行")
		rb_card.enchant = "save"      # 附魔选「保存」：不改数值，出图不会自相矛盾
		rb_card.add_affix("保存")      # 附魔本身就会赋这个字段
		var rb_u: Placement = engine.state.place(rb_card, Vector2i(4, 1), GameEngine.SIDE_SELF)
		if rb_u != null:
			rb_u.upgrade_stacks = 2
			rb_u.upgrade_atk = 2
			rb_u.upgrade_hp = 5
			rb_u.atk_buff = 2
			rb_u.armor = 3
			rb_u.first_hit_shield = true
			rb_u.moved = true
			rb_u.tapped = false
		_hover_card = null
		_hover_hand = -1
		_hover_pl = null
		selection = ["board", Vector2i(4, 1)]
		status_text = "R297：左栏框体流（数值两框 / 效果自适应框 / 字段框 / buff 框）"
		queue_redraw()
	if "--r120" in args and engine != null:
		# 演示（R120）—— 侦察塔 8032 的**光环易伤**：
		#   * 塔落 (4,1)，攻程 2；改造**两次** —— 改造**不给它加攻**（塔面仍是 0 攻 / 血厚了 16）。
		#   * (3,1) 与 (4,2) 两个敌人**在范围内**，(0,0) 那个**在范围外**（曼哈顿 5）。
		#     （放 (0,0) 而不是 (1,x)：中部「我方回合」横幅会盖住第 1 行，截图上看不见。）
		#   * 打一下范围内的敌人 → 飘字「光环 +2」；范围外那个只吃基础伤害（没有飘字）。
		#   左栏信息面板里应能看到一条「光环：范围内敌人受伤 +2」。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 9
		engine.state.place(CardData.from_dict(
				repo.get_card(GameEngine.SCOUT_TOWER_ID).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine._upgrade_unit(Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine._upgrade_unit(Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(4, 2), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(0, 0), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(0, 2), GameEngine.SIDE_OPPONENT)   # 范围外对照（曼哈顿 4）
		engine._hit_unit(engine.state.unit_at(Vector2i(3, 1)), 6, "演示")
		engine._hit_unit(engine.state.unit_at(Vector2i(0, 0)), 6, "演示：范围外")
		var r120_tp2 := engine.state.unit_at(Vector2i(4, 1))
		status_text = "R120：塔 %d攻/%d血/%d层（改造不给塔加攻）→ 范围内(3,1) 6伤变8；范围外(0,0) 只吃6" % [
				r120_tp2.effective_power(), r120_tp2.health, r120_tp2.upgrade_stacks]
		_shot_t0 = _now()
		queue_redraw()
	if "--sysupfield" in args and engine != null:
		# 演示（R209）：**系统升级改的侦察塔上场自带 1 层**（用户报的那条）——
		# 走真实路径（cast_sys_upgrade → play_from_hand），不手工摆层数；
		# 出图核验：卡面徽标「改造 ×1」+ 左栏「光环：范围内敌人受伤 +1」+ 飘字。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 9
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.SCOUT_TOWER_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.SYS_UPGRADE_ID).to_dict()))
		engine.cast_sys_upgrade(1, 0)
		engine.play_from_hand(0, Vector2i(4, 1))
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_OPPONENT)
		engine._hit_unit(engine.state.unit_at(Vector2i(3, 1)), 6, "演示：系统升级过的塔")
		var r209_demo_tp: Placement = engine.state.unit_at(Vector2i(4, 1))
		# 左栏信息面板只在 `_hover_card != null`（或选中）时才画 —— 只设 `_hover_pl` 不够。
		_hover_card = r209_demo_tp.card
		_hover_pl = r209_demo_tp
		_hover_hand = -1
		status_text = "R209：系统升级改的侦察塔上场 → %d 层 / %d 攻 / %d 血；范围内 6 伤变 %d" % [
				r209_demo_tp.upgrade_stacks, r209_demo_tp.effective_power(),
				r209_demo_tp.health,
				6 + engine._scout_aura_bonus(engine.state.unit_at(Vector2i(3, 1)),
						Vector2i(3, 1))]
		_shot_t0 = _now()
		queue_redraw()
	if "--reloadhover" in args and engine != null:
		# 演示（R211）：填充 9146 挂了「次元」字段 —— 手牌塞一张并悬停，左栏应出现「字段：次元」
		# （R211 起左栏补列 affix；以前只有 traits 的「词条：」行）。
		# 出图：`battle.tscn -- --screenshot --reloadhover --shotframe 20`
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 9
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.RELOAD_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.ENERGY_CANNON_ID).to_dict()))
		_hover_card = engine.state.hand[0]
		_hover_pl = null
		_hover_hand = 0
		status_text = "R211：填充带「次元」→ 左栏「字段：次元」；用后进消耗区（不进弃牌区）"
		_shot_t0 = _now()
		queue_redraw()
	if "--hovercard" in args and engine != null:
		# 出图（R396）：把**任意一张**卡放进手牌并悬停，核验左栏的「字段 / 效果 / 数值」框。
		# 图鉴右栏不画字段框（那是图鉴自己的版式），要看「字段：次元」必须进战斗左栏。
		# 用法：`battle.tscn -- --screenshot --hovercard 8071 --shotframe 320`
		var hc_id := -1
		for hi in args.size():
			if args[hi] == "--hovercard" and hi + 1 < args.size() \
					and not str(args[hi + 1]).begins_with("--"):
				hc_id = int(args[hi + 1])
		var hc_card: CardData = repo.get_card(hc_id) if hc_id >= 0 else null
		if hc_card != null:
			engine.state.hand.clear()
			engine.state.energy = 9
			engine.state.hand.append(CardData.from_dict(hc_card.to_dict()))
			engine.state.hand.append(CardData.from_dict(
					repo.get_card(GameEngine.ENERGY_CANNON_ID).to_dict()))
			_hover_card = engine.state.hand[0]
			_hover_pl = null
			_hover_hand = 0
			status_text = "出图：%s 的左栏详情" % hc_card.card_name
			_shot_t0 = _now()
			queue_redraw()
	if "--xtext" in args and engine != null:
		# 演示（2026-10-01）：长描述效果卡。
		# 悬停最长的那张（和风守护 9064）→ 左栏信息面板用于像素级核验「长描述不溢出」。
		# 镜像 9056 自 R35 起不再是「每回合第 X 次」组，但仍是长描述卡 → 留在演示里。
		engine.state.hand.clear()
		for _tid in [9057, 9056, 9063, 9064, 9069]:
			engine.state.hand.append(repo.get_card(_tid))
		engine.state.energy = 9
		_demo_hover_idx = 3
		status_text = "长描述改版：威慑 / 镜像 / 飓风咆哮 / 和风守护 / 鸭窝"
		_shot_t0 = _now()
		queue_redraw()
	if "--r333card" in args and engine != null:
		# 演示（R333）：卡图批次 F —— 报废 8071 / 聚能炮击 9145 / 填充 9146。
		# 三张并排：缩到 99×119 也能靠色块分开（暖金光柱 / 青白激光 / 蓝白电弧）。
		engine.state.hand.clear()
		engine.state.energy = 9
		for _cid in [8071, 9145, 9146]:
			engine.state.hand.append(CardData.from_dict(repo.get_card(_cid).to_dict()))
		_demo_hover_idx = 1
		_hover_hand = 1
		_hover_card = engine.state.hand[1]
		status_text = "批次 F：报废 / 聚能炮击 / 填充"
		_shot_t0 = _now()
		queue_redraw()
	if "--r348bt" in args and engine != null:
		# 演示（R348 立 · R349 改）：左栏**伤害内联**的两张代表卡。
		#   R349 起不再单独画「现在打出：N 点伤害」，改成要塞进效果正文里：
		#   0 = 集中突破 9162（场上改造 2 层 → `造成 18（10＋8）点伤害`，正是用户举的例子）
		#   1 = 火焰箭 9003（附魔 +10   → `造成 25（15＋10）点伤害`）
		engine.state.hand.clear()
		engine.state.energy = 9
		var bt1: Placement = engine.state.place(
				CardData.from_dict(repo.get_card(8001).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_SELF)
		if bt1 != null:
			bt1.upgrade_stacks = 2
		engine.state.hand.append(CardData.from_dict(repo.get_card(9162).to_dict()))
		var fx: CardData = CardData.from_dict(repo.get_card(9003).to_dict())
		fx.power = 8      # 附魔「伤害 +8」烤进 power
		engine.state.hand.append(fx)
		var bidx := 0
		for bi in args.size():
			if args[bi] == "--r348bt" and bi + 1 < args.size() \
					and str(args[bi + 1]).is_valid_int():
				bidx = clampi(int(args[bi + 1]), 0, 1)
		_demo_hover_idx = bidx
		_hover_hand = bidx
		_hover_card = engine.state.hand[bidx]
		status_text = "R349 伤害内联 · 集中突破 / 附魔火焰箭"
		_shot_t0 = _now()
		queue_redraw()
	if "--nowshow" in args and engine != null:
		# 演示（R348）：**任意一张伤害技能**的左栏「现在打出：N 点伤害」—— 逐张验收用。
		# 参数 = 卡 id（如 --nowshow 9104）。手牌**只放这一张**：收尾 9104 的强化判据是
		# 「手牌仅剩它」，多放一张就测不到强化分支。
		var nid := 0
		for ni in args.size():
			if args[ni] == "--nowshow":
				if ni + 1 < args.size() and str(args[ni + 1]).is_valid_int():
					nid = int(args[ni + 1])
		engine.state.hand.clear()
		engine.state.energy = 9
		var ncard: CardData = repo.get_card(nid) if nid > 0 else null
		if ncard != null:
			engine.state.hand.append(CardData.from_dict(ncard.to_dict()))
		_demo_hover_idx = 0
		_hover_hand = 0
		_hover_card = engine.state.hand[0] if not engine.state.hand.is_empty() else null
		status_text = "R349 伤害内联 · %d" % nid
		_shot_t0 = _now()
		queue_redraw()
	if "--r330card" in args and engine != null:
		# 演示（R330）：水元素 9068 费用 5 → 6 / 代达罗斯 8060 5 费 8/18 → 4 费 5/16。
		#   效果区摆 2 张效果卡 → 水元素实际 6-2=4 费（手卡绿圈），左栏详情仍是原价 6 费。
		engine.state.hand.clear()
		engine.state.effects.clear()
		engine.state.energy = 9
		engine.state.effects.append(repo.get_card(9002))
		engine.state.effects.append(repo.get_card(9058))
		engine.state.hand.append(CardData.from_dict(repo.get_card(9068).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(8060).to_dict()))
		_demo_hover_idx = 1
		_hover_hand = 1
		_hover_card = engine.state.hand[1]
		status_text = "水元素 6-2=4 费 / 代达罗斯 4 费 5/16"
		_shot_t0 = _now()
		queue_redraw()
	if "--mage" in args and engine != null:
		# 演示（2026-10-01）：白魔法师「精进」——每个自己的回合开始力量 +1（永久累计，无前置条件）。
		# 场上再摆一个农民 → 证明「不再要求只剩它自己」也成长：力量 2 → 3，飘字「精进 +1 攻」。
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(9021))
		engine.state.energy = 7
		engine.state.place(CardData.from_dict(repo.get_card(9021).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(repo.get_card(8003), Vector2i(5, 1), GameEngine.SIDE_SELF)
		engine._mage_growth(GameEngine.SIDE_SELF)
		_demo_hover_idx = 0
		status_text = "「精进」：每回合开始 +1 攻（已去掉「只剩它自己」）"
		_shot_t0 = _now()
		queue_redraw()
	if "--meteor" in args and engine != null:
		# 演示（2026-10-01；R124 改）：流星雨（9083）—— X 费：消耗全部费用，打 9 伤 X 次。
		# 先用 5 费用打一次（5 颗、每次随机选目标）→ 看陨石爆点/飘字；
		# 再把费用清零、补一张进手牌并悬停。R124 的核验点有两个：
		#   ① 0 费用时这张卡**仍然可点**（不再提示「费用不足」）；
		#   ② 左栏写「费用 X（X = 剩余全部费用）」、卡面费用圆是「X」。
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(GameEngine.METEOR_SHOWER_ID))
		engine.state.energy = 5
		engine.state.place(CardData.from_dict(repo.get_card(9001).to_dict()),
				Vector2i(1, 0), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(1, 1), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(1053).to_dict()),
				Vector2i(1, 2), GameEngine.SIDE_OPPONENT)
		engine.use_spell(0)
		engine.state.energy = 0
		engine.state.hand.append(repo.get_card(GameEngine.METEOR_SHOWER_ID))
		_demo_hover_idx = 0
		status_text = "R124：流星雨 0 费用也能用（X 记 0）—— 点它只会空放，不砸任何流星"
		_shot_t0 = _now()
		queue_redraw()
	if "--fire" in args and engine != null:
		# 演示（2026-10-01，R247 起不分敌我）：火墙术（9084）—— 3 费，对一横行的所有单位造成 FIRE_WALL_DMG 点伤害；
		# 该行燃烧到下次自己回合开始，期间任何单位（不分敌我）经过 → 再受 FIRE_WALL_PASS_DMG 点。
		# 沿用默认关卡的两只鸭子骑士（1,0)/(1,2)，烧中间那条行；再让白魔法师穿过（吃经过灼烧）。
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(GameEngine.FIRE_WALL_SPELL_ID))
		engine.state.energy = 5
		engine.use_spell(0, Vector2i(1, 1))
		engine.state.place(CardData.from_dict(repo.get_card(9021).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_SELF)
		engine.move(Vector2i(2, 1), Vector2i(1, 1))
		engine.state.hand.append(repo.get_card(GameEngine.FIRE_WALL_SPELL_ID))
		_demo_hover_idx = 0
		status_text = "火墙术：第 1 行所有单位 -%d（不分敌我），穿过的单位再 -%d" % [GameEngine.FIRE_WALL_DMG, GameEngine.FIRE_WALL_PASS_DMG]
		_shot_t0 = _now()
		queue_redraw()
	if "--charge" in args and engine != null:
		# 演示（2026-10-01）：蓄力（9085）—— 1 费史诗（R429 由 2 费下调），本方使用的下一张技能生效 2 次。
		# 亡灵领主 8/55 摆在 (1,1)，先蓄力再火焰箭（15 伤）→ 15×2 = 30 → 55→25。
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(repo.get_card(GameEngine.CHARGE_SPELL_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(9003).to_dict()))
		engine.state.energy = 5
		engine.use_spell(0)   # 蓄力（2 费）
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(1, 1), GameEngine.SIDE_OPPONENT)
		engine.use_spell(0, Vector2i(1, 1))   # 火焰箭 → 生效 2 次
		engine.state.hand.append(CardData.from_dict(repo.get_card(GameEngine.CHARGE_SPELL_ID).to_dict()))
		_demo_hover_idx = 0
		_hover_hand = 0   # 让左栏信息面板走 cost_of
		status_text = "蓄力：下一张技能生效 2 次 —— 火焰箭 15 伤 ×2 = 30（亡灵领主 55→25）"
		_shot_t0 = _now()
		queue_redraw()
	if "--druid" in args and engine != null:
		# 演示（2026-10-01）：角色「森林精魄」—— 熊（8004）上场 / 发动回春 / 荒野形态反伤。
		# 亡灵领主（8/55）贴脸打熊 → 自己吃到「荒野形态」3 点（55→52）；
		# 熊被压到 9 血后发动回春 → 9+6 被**生命上限**截到 **14**（R125 上限 12 → 14），横置。
		RunState.player_class = PlayerClass.DRUID   # 左栏「角色：」也要跟着演示走
		engine.self_relics = [GameEngine.WILD_FORM_RELIC_ID]
		engine.state.hand.clear()
		var dr_bear := engine.state.place(
				CardData.from_dict(repo.get_card(GameEngine.BEAR_ID).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		engine.attack(Vector2i(2, 1), Vector2i(3, 1), GameEngine.SIDE_OPPONENT)
		dr_bear.health = 9
		engine.activate(Vector2i(3, 1))
		engine.state.hand.append(repo.get_card(GameEngine.BEAR_ID))
		_demo_hover_idx = 0
		_hover_hand = 0
		status_text = "森林精魄：熊发动回春 9+6 被上限截到 14 并横置；打它的敌人吃「荒野形态」3 点反伤"
		_shot_t0 = _now()
		queue_redraw()
	if "--activate" in args and engine != null:
		# 演示（R142 / R658）：场上「可主动发动」的三种样子，同一列自上而下 ——
		# ① 已经发动过（横置 → 卡面发灰，环与图标全消失）
		# ② 现在能发动、但**没选中**（黄绿环 + 四向内箭头 + 卡框上沿正中一颗会呼吸的图标）
		# ③ 能发动且**已选中**（同一颗图标放大到卡心 + 更快的涟漪 = 「按这里」）
		# ⚠️ 判据是引擎的 `can_activate()` —— 所以①连图标都不该有。
		# ⚠️ R658：「可发动」图标**不在**右上角槽位（那是状态的位置），改走 `_draw_activate_callout()`。
		_grid_intro_t = -1.0            # 关掉开场巡场 + 回合大字横幅，否则压住卡面
		engine.ai_enabled = false
		_banner = {}
		_clear_hover_state()
		RunState.player_class = PlayerClass.DRUID   # 左栏「角色：」也跟着演示走
		engine.self_relics = [GameEngine.WILD_FORM_RELIC_ID]
		engine.state.board.clear()                  # 清掉 --level 自带的敌人，只留对拍的两只熊
		engine.state.hand.clear()
		var ab_left := engine.state.place(
				CardData.from_dict(repo.get_card(GameEngine.BEAR_ID).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_SELF)
		ab_left.health = 9
		engine.activate(Vector2i(2, 1))             # 左：发动 → 横置 + ability_used
		var ab_right := engine.state.place(
				CardData.from_dict(repo.get_card(GameEngine.BEAR_ID).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_SELF)
		ab_right.health = 9
		var ab_sel := engine.state.place(
				CardData.from_dict(repo.get_card(GameEngine.BEAR_ID).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		ab_sel.health = 9
		selection = ["board", Vector2i(4, 1)]       # ③ 选中：图标放大到卡心
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 0), GameEngine.SIDE_OPPONENT)
		status_text = "R658：上=已发动（全消失）；中=可发动（呼吸图标在上沿正中）；下=选中（放大到卡心）"
		_shot_t0 = _now()
		queue_redraw()
	if "--rhino" in args and engine != null:
		# 演示（R125）：犀牛（9016，原「骑兵」）—— **受到的伤害 -1，最低 1 点**。
		#   亡灵领主（程 1）贴脸打它：5 点伤害 → 只掉 4；同时把熊（生命 14）摆在场上，
		#   一眼能看出新的生命上限。开着战斗记录，日志里能读到减伤那一行。
		_log_visible = true
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(repo.get_card(9016).to_dict()))
		engine.state.energy = 5
		engine.state.place(CardData.from_dict(repo.get_card(9016).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(GameEngine.BEAR_ID).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		engine.attack(Vector2i(2, 1), Vector2i(3, 1), GameEngine.SIDE_OPPONENT)
		_demo_hover_idx = 0
		_hover_hand = 0
		_hover_card = engine.state.hand[0]
		status_text = "R125：犀牛（原「骑兵」）受到伤害 -1（亡灵领主 5 攻 → 只掉 4）；右侧熊生命 14"
		_shot_t0 = _now()
		queue_redraw()
	if "--rogue" in args and engine != null:
		# 演示（2026-10-01）：角色「暗影刺客」—— 终结（9086）的 4+X 与「幻影斗篷」6023。
		#   先出 2 张牌（本回合已用 2 张）→ 突袭 X=2 → 4+2=6 伤（亡灵领主 55→49）；
		#   三张牌各触发一次斗篷 → 亡灵领主共 -3 力量（8 → 5）。
		RunState.player_class = PlayerClass.ROGUE   # 左栏「角色：」也要跟着演示走
		engine.self_relics = [GameEngine.PHANTOM_CLOAK_RELIC_ID]
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(repo.get_card(8001).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(8005).to_dict()))
		engine.state.hand.append(
				CardData.from_dict(repo.get_card(GameEngine.RAID_SPELL_ID).to_dict()))
		engine.state.energy = 5
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		engine.play_from_hand(0, Vector2i(4, 0))   # 木栅栏 → 本回合第 1 张
		engine.play_from_hand(0, Vector2i(4, 2))   # 幽影   → 本回合第 2 张
		engine.use_spell(0, Vector2i(2, 1))        # 突袭 → 4 + 2 = 6
		_demo_hover_idx = 0
		_hover_hand = 0
		status_text = "暗影刺客：本回合已用 2 张牌 → 终结 4+2=6 伤；幻影斗篷三张牌共 -3 力量"
		_shot_t0 = _now()
		queue_redraw()
	if "--nowdmg" in args and engine != null:
		# R262 出图核验：左栏「现在打出：N 点伤害」。
		#   手牌只放一张终结（9086），本回合已用 2 张 → 面板应写「现在打出：4 点伤害」+
		#   小字「2 + 本回合已用 2 张」。（`battle.tscn -- --screenshot --nowdmg --shotframe 20`）
		RunState.player_class = PlayerClass.ROGUE
		engine.state.hand.clear()
		engine.state.hand.append(
				CardData.from_dict(repo.get_card(GameEngine.RAID_SPELL_ID).to_dict()))
		engine.state.self_card_plays = 2
		engine.state.energy = 3
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		_demo_hover_idx = 0
		_hover_hand = 0
		_hover_card = engine.state.hand[0]
		status_text = "R262：左栏「现在打出：4 点伤害」= 2 + 本回合已用 2 张"
		_shot_t0 = _now()
		queue_redraw()


func _setup_demo_skills_and_probes(args: PackedStringArray) -> void:
	if "--bounce" in args and engine != null:
		# R263 出图核验：新卡「弹跳飞刀」（9160）—— 手牌一张 + 场上三个敌人。
		#   左栏应写「#9160 弹跳飞刀 / 技能 · 费用 1 · 普通」，
		#   卡面文案「对一个敌人造成 5 点伤害，再对随机最多两个其他敌人各造成 3 点伤害。」
		#   （`battle.tscn -- --screenshot --bounce --shotframe 20`）
		RunState.player_class = PlayerClass.ROGUE
		engine.state.hand.clear()
		engine.state.hand.append(
				CardData.from_dict(repo.get_card(GameEngine.BOUNCE_KNIFE_ID).to_dict()))
		engine.state.energy = 3
		for _bn_i in 3:
			engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
					Vector2i(_bn_i + 1, 1), GameEngine.SIDE_OPPONENT)
		_demo_hover_idx = 0
		_hover_hand = 0
		_hover_card = engine.state.hand[0]
		status_text = "R263 弹跳飞刀：1 费 · 主目标 5 伤 + 随机最多两个其他敌人各 3 伤"
		_shot_t0 = _now()
		queue_redraw()
	if "--rogue2" in args and engine != null:
		# 演示（2026-10-02）：暗影刺客 R45 —— 终结 / 连刺 / 偷袭 / 潜影者 / 影魔 / 幽光。
		#   终结(X=0)→连刺(带卡组 0 费技能卡)→偷袭(满血 12 伤)→潜影者上场→
		#   影魔（手里两张 0 费终结 → 生命 11→17）→幽光进效果区→再用终结（潜影者 +1 力量）。
		RunState.player_class = PlayerClass.ROGUE
		engine.state.hand.clear()
		for rid in [GameEngine.RAID_SPELL_ID, GameEngine.GOUGE_ID, GameEngine.SNEAK_ID,
				GameEngine.LURKER_ID, GameEngine.SHADOW_DEMON_ID, GameEngine.GLOW_ID,
				GameEngine.RAID_SPELL_ID]:
			engine.state.hand.append(CardData.from_dict(repo.get_card(rid).to_dict()))
		engine.state.deck.append(CardData.from_dict(repo.get_card(GameEngine.RAID_SPELL_ID).to_dict()))
		engine.state.energy = 15
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 0), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 2), GameEngine.SIDE_OPPONENT)
		engine.use_spell(0, Vector2i(2, 0))        # 终结（X=0）→ 4 伤
		engine.use_spell(0, Vector2i(2, 0))        # 连刺 → 4 伤 + 卡组 0 费技能卡入手
		engine.use_spell(0, Vector2i(2, 2))        # 偷袭：满血 → 12 伤
		engine.play_from_hand(0, Vector2i(4, 1))   # 潜影者（本回合已用 3 张）
		engine.play_from_hand(0, Vector2i(4, 2))   # 影魔：手卡 0 费技能卡 ×2 → 生命 11→17
		engine.use_effect(0)                       # 幽光 → 效果区（下回合开始给荧光草）
		engine.use_spell(0, Vector2i(2, 0))        # 终结（X=6）→ 10 伤；潜影者 +1 力量
		_demo_hover_idx = 0
		_hover_hand = 0
		status_text = "暗影刺客 R45：潜影者每用一张牌 +1 力量；影魔吃 0 费技能卡 +3 生命/张；幽光待发"
		_shot_t0 = _now()
		queue_redraw()
	if "--echo" in args and engine != null:
		# 演示（2026-10-02，R48）：回响（9102）—— 1 费稀有，所有敌人各 2 伤 + 力量 -1，
		#   使用后**返回手卡**（手卡里还在，费用最低 1）。
		RunState.player_class = PlayerClass.ROGUE
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(repo.get_card(GameEngine.ECHO_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(GameEngine.ECHO_ID).to_dict()))
		engine.state.energy = 5
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 0), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 2), GameEngine.SIDE_OPPONENT)
		engine.use_spell(0, null)                  # 回响：两个敌人各 -2、力量 -1，卡回手
		engine.use_spell(0, null)                  # 再用一次（费用 5 → 4 → 3）
		_demo_hover_idx = 0
		_hover_hand = 0
		status_text = "回响：所有敌人各 2 伤 + 力量 -1；使用后返回手卡（费用最低 1，费用 5→3）"
		_shot_t0 = _now()
		queue_redraw()
	if "--dodge" in args and engine != null:
		# 演示（2026-10-02，R48；R846 改效果）：闪躲（9103）—— 0 费**稀有**；
		#   使一个敌方单位力量 -X，X = 本回合打出的牌数。先垫 3 张牌再打它 → X = 3。
		RunState.player_class = PlayerClass.ROGUE
		engine.state.hand.clear()
		engine.state.energy = 9
		engine.state.place(CardData.from_dict(repo.get_card(8005).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		engine.state.self_card_plays = 3           # 本回合已经打过 3 张
		engine.state.hand.append(CardData.from_dict(repo.get_card(GameEngine.DODGE_ID).to_dict()))
		engine.use_spell(0, Vector2i(2, 1))        # 闪躲：敌方力量 -3
		_demo_hover_idx = 0
		_hover_hand = 0
		status_text = "闪躲：敌方力量 -X（X = 本回合已打出的牌数）"
		_shot_t0 = _now()
		queue_redraw()
	if "--finisher" in args and engine != null:
		# 演示（2026-10-02，R49）：收尾（9104）—— 1 费普通（R329 由稀有降）；平时 6 伤，
		#   **打出时它是手卡里仅剩的一张** → 22 伤。这里连着打两张：第一张（手卡还剩一张）
		#   打左敌 6 伤，第二张（只剩它）打右敌 22 伤 —— 两张飘字并排，一眼看出差别。
		#   实际出牌延到第 80 帧（_demo_tick），避开开局「我方回合」横幅压住飘字。
		RunState.player_class = PlayerClass.ROGUE
		engine.state.hand.clear()
		for i in 2:
			engine.state.hand.append(CardData.from_dict(
					repo.get_card(GameEngine.FINISHER_ID).to_dict()))
		engine.state.energy = 5
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 0), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 2), GameEngine.SIDE_OPPONENT)
	if "--lonewalk" in args and engine != null:
		# 演示（R625）：独行（9189）—— 手卡只留一张「饲料」（树人 8 血 / 3 力），
		# 打出时它被吞掉，数值并进这张卡：伤害 7 + 8 = 15、降力 1 + 3 = 4。
		# 只放一张 → 吞哪张是确定的，出图可复现（多张时随机挑）。
		#   出图（吞卡流光）：`battle.tscn -- --screenshot --lonewalk --shotframe 60 --shotms 200`
		#   出图（炸开+飘字）：`... --lonewalk --shotframe 60 --shotms 620`
		RunState.player_class = "暗影刺客"
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.LONE_WALK_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(8003).to_dict()))
		engine.state.energy = 9
		var r622_foe := engine.state.place(
				CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		if r622_foe != null:
			r622_foe.health = 90
	if "--markdemo" in args and engine != null:
		# 演示（R503）：标记（9224）—— 0 费场地，**全场同时只存在一个**，
		#   此格上的敌人受到伤害 +1，且**每个我方回合 +1**（换格子则重置）。
		#   ① 死亡预告（9225）先把标记钉在 (3,0)、再打 6 伤 → 这一下已经吃到新标记的 +1（共 7）；
		#   ② 死神降临（9227）打同一个目标：**被标记 → 改为 20 伤 + 抽 2 张**；
		#   ③ 恐惧投射（9229）标住 (3,2) —— 旧标记被摘掉（全场唯一），数值回到 1。
		RunState.player_class = "暗影刺客"
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(repo.get_card(GameEngine.DEATH_OMEN_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(GameEngine.DEATH_DESCENT_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(GameEngine.FEAR_PROJECTION_ID).to_dict()))
		engine.state.energy = 9
		var r503_a := engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(3, 0), GameEngine.SIDE_OPPONENT)
		r503_a.health = 80
		var r503_b := engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(3, 2), GameEngine.SIDE_OPPONENT)
		r503_b.health = 80
		engine.use_spell(0, Vector2i(3, 0))      # 死亡预告：标记 (3,0) + 6 伤（吃 +1 → 7）
		engine.use_spell(0, Vector2i(3, 0))      # 死神降临：被标记 → 20 伤 + 抽 2 张
		engine.use_spell(0, Vector2i(3, 2))      # 恐惧投射：标记挪到 (3,2) + 力量 -11
		_demo_hover_idx = 0
		_hover_hand = 0
		status_text = "标记：死亡预告标住 (3,0) → 6 伤吃 +1；死神降临打被标记目标 → 20 伤 + 抽 2；恐惧投射把标记挪到 (3,2)（全场唯一，数值重置为 1）"
		_shot_t0 = _now()
		queue_redraw()
	if "--fountain" in args and engine != null:
		# 演示（R83）：持续型场地「清泉」——
		#   ① 清泉落在 (4,1)，一只受伤的树人站在上面 → 我方回合结束 +3 血；
		#   ② 敌方速 2 的单位**经过** (2,1) 上另一格清泉 → **不被拦停、不被消耗**。
		#   与 --r80 的穿刺陷阱对照：脉冲描边 vs 冷青静止描边。
		RunState.player_class = PlayerClass.DRUID
		engine.state.hand.clear()
		engine.state.energy = 5
		# 我方树人（先打伤，让清泉有东西可治）
		var r83_tree := CardData.from_dict(repo.get_card(8003).to_dict())
		engine.state.place(r83_tree, Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.hand.append(CardData.from_dict(repo.get_card(GameEngine.FOUNTAIN_ID).to_dict()))
		engine.play_from_hand(0, Vector2i(4, 1))          # 清泉放在树人脚下
		engine._hit_unit(engine.state.unit_at(Vector2i(4, 1)), 3, "演示")
		# 敌方半场也放一格清泉 + 一只速 2 的敌人，稍后让它路过
		var r83_far_card: CardData = CardData.from_dict(repo.get_card(8003).to_dict())
		r83_far_card.move_speed = 2
		engine.state.place(r83_far_card, Vector2i(2, 0), GameEngine.SIDE_OPPONENT)
		engine.state.set_field(CardData.from_dict(repo.get_card(GameEngine.FOUNTAIN_ID).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_SELF)
		engine.state.reset_units(GameEngine.SIDE_SELF)
		status_text = "R83：清泉（冷青静止描边）= **持续型场地**，不因经过而触发；" + \
				"站在上面的单位在**自己回合结束**时 +3 血（树人已受伤）"
		_shot_t0 = _now()
		queue_redraw()
	if "--charge" in args and engine != null:
		# 演示（R91）：① 充电装置 8041（接通己方上下两格）② 战场字段徽标轮流显示
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 5
		# 装置在 (4,1)，己方树人 (4,0) / 木栅栏 (4,2) 与它四方向相邻 → 接通
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(4, 0), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(8001).to_dict()),
				Vector2i(4, 2), GameEngine.SIDE_SELF)
		var r91_st: Placement = engine.state.place(
				CardData.from_dict(repo.get_card(GameEngine.CHARGE_STATION_ID).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		# 一只带「幻影 + 死亡」字段的树人，用来展示战场字段徽标
		var r91_ghost := CardData.from_dict(repo.get_card(8003).to_dict())
		r91_ghost.add_affix(GameEngine.AFFIX_PHANTOM)
		r91_ghost.add_affix(GameEngine.AFFIX_DEATH)
		var r91_gp: Placement = engine.state.place(r91_ghost, Vector2i(5, 1),
				GameEngine.SIDE_SELF)
		engine.state.unit_at(Vector2i(4, 0)).health = 2
		engine.state.unit_at(Vector2i(4, 2)).health = 2
		r91_st.health = 1
		r91_gp.health = 4
		engine.state.reset_units(GameEngine.SIDE_SELF)
		engine.end_turn()      # 我方回合结束 → 接通的己方单位各 +2 血
		_demo_hover_idx = -1
		status_text = "R91 充电装置（1费工事）：**接通**=闪电链的四方向相连，" + \
			"但**只算我方** —— (4,0)/(4,2) 各回 2 血；右侧树人头顶**轮流显示**" + \
			"「幻影 / 死亡」字段徽标"
		_shot_t0 = _now()
		queue_redraw()
	if "--sysup" in args and engine != null:
		# 演示（R90 / R209）：两张「改造手牌」的技能——
		#   ① 系统升级：弹**全屏选卡页**（候选只列盟友 / 工事；R209 前是手牌上点第二下）；
		#   ② 批量传输：手牌 3 张一起改造 + 抽 1 张。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.deck = [CardData.from_dict(repo.get_card(8004).to_dict())]
		engine.state.hand.append(CardData.from_dict(repo.get_card(8003).to_dict()))  # 树人
		engine.state.hand.append(CardData.from_dict(repo.get_card(8001).to_dict()))  # 木栅栏
		engine.state.hand.append(CardData.from_dict(repo.get_card(8002).to_dict()))  # 攻击
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.SYS_UPGRADE_ID).to_dict()))
		engine.state.energy = 5
		engine.state.reset_units(GameEngine.SIDE_SELF)
		_clear_selection()
		selection = ["hand", 3]
		_use_hand_card(3)          # 记下「系统升级」自己 → `_sync_pick()` 弹选卡页
		status_text = "R90/R209 系统升级：选卡页只列盟友 / 工事（技能卡不在候选）；" + \
			"选树人 → 4 费 6 攻 14 血（本场战斗永久，+1费/+3力/+6血）"
		_shot_t0 = _now()
		queue_redraw()
	if "--batcht" in args and engine != null:
		# 演示（R90）：批量传输 —— 手牌全体改造 + 抽 1 张。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.deck = [CardData.from_dict(repo.get_card(8004).to_dict())]
		engine.state.hand.append(CardData.from_dict(repo.get_card(8003).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(8001).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(8002).to_dict()))
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.BATCH_TRANSFER_ID).to_dict()))
		engine.state.energy = 5
		engine.state.reset_units(GameEngine.SIDE_SELF)
		engine.use_spell(3, null)
		status_text = "R90 批量传输：手牌各 +1 攻 / +4 血（费用不变）+ 抽 1 张"
		_demo_hover_idx = 0
		_hover_hand = 0     # 让左栏把改完的树人数值显示出来
		_shot_t0 = _now()
		queue_redraw()
	if "--r273up" in args and engine != null:
		# 演示（R273）：升级 8027 基数改为 +2 攻 / +10 血 —— 树人 3/8 → 5/18。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 9
		var r273_demo_up: Placement = engine.state.place(
				CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.UPGRADE_ID).to_dict()))
		engine.use_spell(0, Vector2i(4, 1))
		engine.state.place(CardData.from_dict(repo.get_card(8004).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_OPPONENT)
		_hover_card = r273_demo_up.card
		_hover_pl = r273_demo_up
		_hover_hand = -1
		status_text = "R273 升级：树人 3/8 → %d 攻 / %d 血（+2 攻 / +10 血）" % [
				r273_demo_up.effective_power(), r273_demo_up.health]
		_shot_t0 = _now()
		queue_redraw()
	if "--r273ov" in args and engine != null:
		# 演示（R273）：过载 8030 改成 0 费 —— 费用 0 也能打出，牌库里随机一张盟友永久双动。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.deck = [CardData.from_dict(repo.get_card(8004).to_dict())]
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.OVERLOAD_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(8003).to_dict()))
		engine.state.energy = 0
		_demo_hover_idx = 0
		_hover_hand = 0
		status_text = "R273 过载：0 费（费用 0 也能打）→ 牌库一张盟友永久双动"
		_shot_t0 = _now()
		queue_redraw()
	if "--r274fort" in args and engine != null:
		# 演示（R274）：堡垒「每拥有一层改造 +3 生命」——层数在**手牌**里攒的也照算。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 9
		engine.state.hand = [CardData.from_dict(repo.get_card(GameEngine.FORT_ID).to_dict())]
		for _n274 in 2:
			engine.state.hand.append(CardData.from_dict(
					repo.get_card(GameEngine.SYS_UPGRADE_ID).to_dict()))
			engine.cast_sys_upgrade(engine.state.hand.size() - 1, 0)
		engine.play_from_hand(0, Vector2i(4, 1))
		var r274_demo_fort: Placement = engine.state.unit_at(Vector2i(4, 1))
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_OPPONENT)
		_hover_card = r274_demo_fort.card
		_hover_pl = r274_demo_fort
		_hover_hand = -1
		status_text = "R274 堡垒：手牌改造 2 层 → 上场 %d 血（10 + 6×2 + 3×2）" % [
				r274_demo_fort.health]
		_shot_t0 = _now()
		queue_redraw()
	if "--r327funeral" in args and engine != null:
		# 演示（R327）：效果区挂一张「送葬」，再当场打掉己方一个树人 → 抽 1 张。
		# 手牌不清空（留几张才看得出「多了一张」）；费用给 6，效果区那张是白送的。
		RunState.player_class = PlayerClass.DRUID
		engine.state.energy = 6
		engine.state.effects.append(CardData.from_dict(repo.get_card(9175).to_dict()))
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		# ⚠️ 击杀动作**不在这里**：放在截图前 40 帧（见 `_demo_tick`），
		#    否则 `--shotframe 600` 时 1600ms 的「送葬 +N 张」飘字早就消失了。
		_hover_hand = -1
		_shot_t0 = _now()
		queue_redraw()
	if "--r331hidden" in args and engine != null:
		# 演示（R331）：隐藏能源 8078 —— 效果区挂它 → 友方单位入场获得改造 +「死亡」。
		# 敌方单位摆在 (3,1)，与出牌的 (4,1) 曼哈顿距离正好 1（死亡必中它）。
		# ⚠️ 「打掉那个单位」不在这里：放在截图前 40 帧（见 `_demo_tick`），
		#    否则 `--shotframe 600` 时 1600ms 的「隐藏能源 -8」飘字早就消失了。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 8
		engine.state.effects.append(CardData.from_dict(repo.get_card(8078).to_dict()))
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_OPPONENT)
		engine.state.hand.append(CardData.from_dict(repo.get_card(8003).to_dict()))
		engine.play_from_hand(0, Vector2i(4, 1))   # 农民上场 → 触发隐藏能源
		_hover_hand = -1
		_shot_t0 = _now()
		queue_redraw()
	if "--r331surprise" in args and engine != null:
		# 演示（R331）：惊喜运单 8079 —— 回合开始「从卡组选一张」的面板。
		# 牌库清空后只塞 4 张，截图里候选列表才看得清。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.deck.clear()
		engine.state.energy = 8
		engine.state.effects.append(CardData.from_dict(repo.get_card(8079).to_dict()))
		for _sid in [8025, 8044, 9145, 8070]:
			engine.state.deck.append(CardData.from_dict(repo.get_card(_sid).to_dict()))
		engine._surprise_tick(GameEngine.SIDE_SELF)   # 弹面板由 `_sync_pick` 接管
		_hover_hand = -1
		_shot_t0 = _now()
		queue_redraw()
	if "--r360probe" in args and engine != null:
		# R360 时序探针（headless）：给树人挂上「辅助刃」的「死亡」，再由 `_demo_tick`
		# 打掉它，逐帧记录「卡什么时候消失 / 死亡什么时候才入账」。
		#   godot --headless --path . battle.tscn -- --r360probe
		# 期望：`hand` 变多的时刻 **晚于** 卡被抹掉的时刻（R360 之前是同一帧甚至更早）。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 8
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		var r360_ret: String = engine._blade_gift(Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.hand.clear()
		var r360_tree: Placement = engine.state.unit_at(Vector2i(4, 1))
		print("[R360] 挂「死亡」：%s｜blade_gift=%s｜力量 %d" % [
				r360_ret, str(r360_tree.blade_gift if r360_tree != null else false),
				r360_tree.effective_power() if r360_tree != null else -1])
		_r360_probe = true
		_r360_hand0 = engine.state.hand.size()
		_clear_hover_state()
		selection = null
		print("[R360] 场景就绪：树人 (4,1) 已挂「死亡」，手牌 %d 张" % _r360_hand0)
	if "--r363trace" in args and engine != null:
		# R363 追踪：真场景打掉一只幼龙，看另一只是不是也被换成龙裔。
		_r363_trace = true
		_clear_hover_state()
		selection = null
	if "--r361probe" in args and engine != null:
		# R361 时序探针：我方树人 (1,0) 打敌方树人 (1,1) / 或直击敌方 HP (0,0)，
		# 逐帧记录「攻击动画走到哪」与「伤害特效排在何时」。
		#   godot --headless --path . scenes/battle.tscn -- --r361probe [--r361hp]
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 99
		_r361_mode = "hp" if "--r361hp" in args else "unit"
		if "--r361ai" in args:
			_r361_mode = "ai"
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(1, 0), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(1, 1), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(2, 2), GameEngine.SIDE_OPPONENT)
		if _r361_mode == "ai":
			# AI 实测：敌方树人在 (1,1) 打我方 (1,0)；我方后排全空 → 顺带测「移动 + 直击 HP」。
			engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
					Vector2i(3, 1), GameEngine.SIDE_OPPONENT)
		_r361_probe = true
		_clear_hover_state()
		selection = null
		print("[R361] 就绪：模式 %s" % _r361_mode)
	if "--r326chimera" in args and engine != null:
		# 演示（R326）：嵌合暴君入场「融合」→ **每破坏 1 张回复 1 费**（这条不写进卡面文本）。
		# 摆两张己方树人接通、手上放暴君：4 费打出 → 破坏 2 张、回 2 费（费用 6 → 4）。
		# ⚠️ 不设 `_hover_card`：让 `_say()` 那句留在状态栏，截出来就是战斗内的真实提示。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 6
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(4, 0), GameEngine.SIDE_SELF)
		engine.state.hand = [CardData.from_dict(
				repo.get_card(GameEngine.CHIMERA_ID).to_dict())]
		engine.play_from_hand(0, Vector2i(4, 1))
		_hover_hand = -1
		_shot_t0 = _now()
		queue_redraw()
	if "--r275tank" in args and engine != null:
		# 演示（R275）：重甲战车「每拥有一层改造，受到的伤害 -1（至少 1）」——
		# 层数在**手牌**里攒的也算（与 R274 同口径），所以先改造 2 次再上场。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 99
		engine.state.place(CardData.from_dict(
				repo.get_card(GameEngine.HEAVY_TANK_ID).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		for _n275 in 2:
			engine._upgrade_unit(Vector2i(4, 1), GameEngine.SIDE_SELF)
		var r275_demo_tank: Placement = engine.state.unit_at(Vector2i(4, 1))
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_OPPONENT)
		_hover_card = r275_demo_tank.card
		_hover_pl = r275_demo_tank
		_hover_hand = -1
		status_text = "重甲战车：改造 ×%d → 受伤 -%d（最低 1）" % [
				r275_demo_tank.upgrade_stacks, r275_demo_tank.upgrade_stacks]
		_shot_t0 = _now()
		queue_redraw()
	if "--r275plate" in args and engine != null:
		# 演示（R275）：加厚装甲「+4 生命 + 受到伤害 -1」—— 施加两次 → 累计受伤 -2。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 99
		var r275_demo_tree: Placement = engine.state.place(
				CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		for _n275b in 2:
			engine._armor_plate(Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_OPPONENT)
		_hover_card = r275_demo_tree.card
		_hover_pl = r275_demo_tree
		_hover_hand = -1
		status_text = "加厚装甲 ×2 → 生+8 / 受伤 -%d" % [
				r275_demo_tree.dmg_reduce]
		_shot_t0 = _now()
		queue_redraw()
	if "--r276asm" in args and engine != null:
		# 演示（R276）：随心组装 9144 —— 手牌全变随机奖励卡，其中**变出来的盟友卡
		# 本回合费用 -1**（工事 / 技能 / 效果不减），离手即恢复原价、回合结束清空。
		# 演示要稳定看到一张盟友卡：反复重变，直到手里出现盟友。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 9
		for _n276a in 6:
			engine.state.hand.append(CardData.from_dict(
					repo.get_card(8003).to_dict()))
		var r276_demo_ally: CardData = null
		for _try276 in 8:
			engine._assemble_at_will(GameEngine.SIDE_SELF)
			for c: CardData in engine.state.hand:
				if c.kind == "盟友":
					r276_demo_ally = c
					break
			if r276_demo_ally != null:
				break
		_hover_card = null
		_hover_pl = null
		_demo_hover_idx = -1
		if r276_demo_ally != null:
			var r276_idx: int = engine.state.hand.find(r276_demo_ally)
			# 手牌悬停要走 `_demo_hover_idx`（每帧重设），`_hover_hand` 只管绘制时抬手。
			_demo_hover_idx = r276_idx
			status_text = "随心组装：「%s」%d 费 → %d 费" % [
					r276_demo_ally.card_name, r276_demo_ally.cost,
					engine.cost_of(r276_demo_ally)]
		else:
			status_text = "随心组装：本轮没变出盟友卡"
		_shot_t0 = _now()
		queue_redraw()


func _setup_demo_units_and_panels(args: PackedStringArray) -> void:
	if "--r276bar" in args and engine != null:
		# 演示（R276）：能量屏障 8033 —— 从抽牌堆挑一张加护盾，**然后抽 3 张**。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 9
		engine.state.deck = []
		for _n276b in 12:
			engine.state.deck.append(CardData.from_dict(
					repo.get_card(8003).to_dict()))
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.BARRIER_ID).to_dict()))
		engine.use_spell(0)
		engine.state.reset_units(GameEngine.SIDE_SELF)
		_hover_card = null
		_hover_pl = null
		_demo_hover_idx = 0
		status_text = "能量屏障：1 张获护盾 + 抽 %d 张" % GameEngine.BARRIER_DRAW
		_shot_t0 = _now()
		queue_redraw()
	if "--r277hep" in args and engine != null:
		# 演示（R277）：赫菲斯托斯（9135）**位移免疫** —— 击退 / 换位一概无效。
		# 场上摆两只：赫菲斯托斯（敌方）与我方一只树人，然后对它放一发击退，
		# 让状态栏把「免疫位移」当场播出来（截图核验用）。
		engine.state.hand.clear()
		engine.state.energy = 9
		engine.state.board.clear()
		engine.state.place(CardData.from_dict(repo.get_card(9135).to_dict()),
				Vector2i(1, 1), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		var r277_kb: String = engine._knockback(GameEngine.SIDE_SELF, Vector2i(1, 1), 2)
		engine.state.reset_units(GameEngine.SIDE_SELF)
		_hover_card = null
		_hover_pl = engine.state.unit_at(Vector2i(1, 1))
		_demo_hover_idx = -1
		status_text = "击退 2 格 → %s" % r277_kb
		_shot_t0 = _now()
		queue_redraw()
	if "--armor" in args and engine != null:
		# 演示（R89）：无限装甲（8038）——
		#   ① 场上放装甲 + 手牌塞一张「升级」→ 打出去改造它
		#   ② 立刻多一张**手牌里 0 费**的改造牌（卡面原费 1~2）
		#   ③ 再打一次「升级」→ **本回合不再供能**（每回合一次）
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 5
		var r89_armor: Placement = engine.state.place(
			CardData.from_dict(repo.get_card(GameEngine.INF_ARMOR_ID).to_dict()),
			Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.hand.append(CardData.from_dict(
			repo.get_card(GameEngine.UPGRADE_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(
			repo.get_card(GameEngine.UPGRADE_ID).to_dict()))
		engine.use_spell(0, Vector2i(4, 1))      # 第 1 次改造 → 供一张 0 费牌
		var r89_fed: CardData = null
		for c: CardData in engine.state.hand:
			if engine.state.hand_free.has(c) and engine.state.hand.has(c):
				r89_fed = c
		engine.state.reset_units(GameEngine.SIDE_SELF)
		status_text = "无限装甲：供「%s」入手 · 0 费" % \
			("?" if r89_fed == null else r89_fed.card_name)
		_shot_t0 = _now()
		queue_redraw()
	if "--factory" in args and engine != null:
		# 演示（R88）：持续型场地的第二族（机械之心）——
		#   ① 维修间 8036（冷青）落在 (4,1)，受伤的树人站上面；
		#   ② 改造工厂 8037 落在 (5,1)，一只战斗骨骼站上面 → 每回合 +1 力 / +1 血；
		#   ③ 敌方后排也放一格维修间 —— **敌方单位站上去不受益**（「友」生效）。
		#   与 --fountain 对照：清泉是「双」（敌我双方都回血），这两张只治自己人。
		RunState.player_class = PlayerClass.MECH
		engine.state.hand.clear()
		engine.state.energy = 5
		# 我方：受伤的树人站维修间
		var r88_tree := CardData.from_dict(repo.get_card(8003).to_dict())
		var r88_tree_p: Placement = engine.state.place(r88_tree, Vector2i(4, 1),
				GameEngine.SIDE_SELF)
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.REPAIR_BAY_ID).to_dict()))
		engine.play_from_hand(0, Vector2i(4, 1))
		engine._hit_unit(r88_tree_p, 4, "演示")
		# 我方：战斗骨骼站改造工厂
		var r88_bone: Placement = engine.state.place(
				CardData.from_dict(repo.get_card(GameEngine.BATTLE_BONE_ID).to_dict()),
				Vector2i(5, 1), GameEngine.SIDE_SELF)
		engine.state.set_field(CardData.from_dict(
				repo.get_card(GameEngine.UPGRADE_FACTORY_ID).to_dict()),
				Vector2i(5, 1), GameEngine.SIDE_SELF)
		# 敌方：一只受伤的敌人站在**我方放的维修间**上（敌方后排 row 0）→ 不受益
		var r88_foe: Placement = engine.state.place(
				CardData.from_dict(repo.get_card(1011).to_dict()),
				Vector2i(0, 1), GameEngine.SIDE_OPPONENT)
		r88_foe.health = maxi(1, r88_foe.health - 3)
		engine.state.set_field(CardData.from_dict(
				repo.get_card(GameEngine.REPAIR_BAY_ID).to_dict()),
				Vector2i(0, 1), GameEngine.SIDE_SELF)
		engine.state.reset_units(GameEngine.SIDE_SELF)
		status_text = "维修间回 %d / 改造工厂 +1+1（只自己人）" \
			% repo.get_card(GameEngine.REPAIR_BAY_ID).field_heal
		_shot_t0 = _now()
		queue_redraw()
	if "--surplus" in args and engine != null:
		# 演示（2026-10-03，R55）：活力转移（9110）+ 地狱猫（8019）+ 鲜血堡垒（8020）。
		#   三张都读「自己回合结束时的剩余费用」：本回合留 3 点费用 →
		#   地狱猫 +3 力 +6 生、鲜血堡垒 +3 力 +9 生；活力转移 3/2 = 结转 1 点费用，
		#   结束本回合后进入下个我方回合，费用栏可见 5+1=6（飘字提示）。
		RunState.player_class = PlayerClass.ROGUE
		engine.state.hand.clear()
		engine.state.effects.append(CardData.from_dict(
				repo.get_card(GameEngine.VITALITY_ID).to_dict()))
		engine.state.place(CardData.from_dict(repo.get_card(GameEngine.HELL_CAT_ID).to_dict()),
				Vector2i(4, 2), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(GameEngine.BLOOD_FORT_ID).to_dict()),
				Vector2i(5, 1), GameEngine.SIDE_SELF)
		engine.state.energy = 3          # 故意留 3 点不花
		engine.end_turn()               # 我方回合结束 → 结算剩余费用（成长 + 结转）
		engine.end_turn()               # 敌方空回合结束 → 回到我方回合，发放结转的费用
		_demo_hover_idx = -1
		_hover_hand = -1
		status_text = "剩余费用 3 → 地狱猫 +3力+6生、鲜血堡垒 +3力+9生；活力转移结转 1（%d/2）→ 下回合费用 5+1" \
				% GameEngine.VITALITY_COST
		_shot_t0 = _now()
		queue_redraw()
	if "--blade" in args and engine != null:
		# 演示（2026-10-03，R56）：黑暗领主 8021 + 暗影之刃 9111 + 暗影锁链 9112。
		#   ① 打出黑暗领主（4 费）→ 本回合只剩 1 点；回合结束时它**优先结算** +5 → 6 点，
		#      这 6 点被剩余费用类效果一起读到（地狱猫 +6力+12生、活力转移结转 3）；
		#   ② 暗影之刃：X = 本回合**已花掉**的 4 点 → 随机敌人受 4 伤；
		#   ③ 暗影锁链：6/3 = 2 次击退，每次把随机敌人往后推 2 格。
		RunState.player_class = PlayerClass.ROGUE
		engine.state.hand.clear()
		engine.state.energy = 5
		engine.state.effects.append(CardData.from_dict(
				repo.get_card(GameEngine.DARK_BLADE_ID).to_dict()))
		engine.state.effects.append(CardData.from_dict(
				repo.get_card(GameEngine.DARK_CHAIN_ID).to_dict()))
		engine.state.place(CardData.from_dict(repo.get_card(8019).to_dict()),
				Vector2i(4, 2), GameEngine.SIDE_SELF)   # 地狱猫：看它吃到 +6
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.DARK_LORD_ID).to_dict()))
		var r56_foe := engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(3, 0), GameEngine.SIDE_OPPONENT)
		r56_foe.health = 40
		engine.play_from_hand(0, Vector2i(4, 1))   # 黑暗领主上场（花掉 4 费 → 剩 1）
		engine.end_turn()                        # 结算：+5 优先 → 1+5=6，其余读 6 点
		engine.end_turn()                        # 敌方空过 → 回我方回合，看结转与飘字
		_demo_hover_idx = -1
		_hover_hand = -1
		status_text = "黑暗领主回合结束 +5（优先结算）→ 剩余费用 6：地狱猫 +6力+12生、活力转移结转 3、暗影锁链 2 次击退；暗影之刃按已花 4 费打 4 伤"
		_shot_t0 = _now()
		queue_redraw()
	if "--abyss" in args and engine != null:
		# 演示（2026-10-03，R57）：地狱咏唱者 8022 + 黑暗祭坛 8023 + 黑暗扩散 9113 + 无尽黑暗 9114。
		#   ① 地狱咏唱者（1/11 程2）与黑暗祭坛（1/15 程1）各攻击一次 → 每次攻击 +1 费用；
		#   ② 留 3 点费用结束回合 → 黑暗扩散：3 × 2 = 对两个敌人各 6 伤；
		#   ③ 进入下个回合：无尽黑暗**弹面板让玩家选 1 张手牌弃掉**（R70），
		#      选完才给费用 +2 —— 所以这帧看到的是弃牌面板（费用还是 5）。
		#      要看费用到账的样子，演示里再点面板上的一张即可。
		RunState.player_class = PlayerClass.ROGUE
		engine.state.hand.clear()
		engine.state.energy = 5
		engine.state.effects.append(CardData.from_dict(
				repo.get_card(GameEngine.DARK_SPREAD_ID).to_dict()))
		engine.state.effects.append(CardData.from_dict(
				repo.get_card(GameEngine.ENDLESS_DARK_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.CHANTER_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(8023).to_dict()))
		var r57_f1 := engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(3, 0), GameEngine.SIDE_OPPONENT)
		var r57_f2 := engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_OPPONENT)
		r57_f1.health = 40
		r57_f2.health = 40
		engine.play_from_hand(0, Vector2i(4, 0))     # 地狱咏唱者 (4,0)
		engine.play_from_hand(0, Vector2i(4, 1))     # 黑暗祭坛 (4,1)
		# 两者各攻击一次（程2 / 程1 都够得着 (3,0)）→ 各 +1 费用
		engine.attack(Vector2i(4, 0), Vector2i(3, 0), GameEngine.SIDE_SELF)
		engine.attack(Vector2i(4, 1), Vector2i(3, 1), GameEngine.SIDE_SELF)
		engine.state.energy = 3                      # 留 3 点不花
		engine.end_turn()                            # 黑暗扩散：3×2=6，敌人各挨 6
		_demo_hover_idx = 0
		_hover_hand = 0
		status_text = "咏唱者/祭坛攻击各 +1 费；黑暗扩散 3×2=6 伤打到两个敌人（40→34）；无尽黑暗弹出弃牌面板"
		_shot_t0 = _now()
		queue_redraw()
	if "--demon" in args and engine != null:
		# 演示（2026-10-04，R63）：契约签订者 8024 + 恶魔鸭 9116 + 恶魔使魔 9117。
		#   ① 打出契约签订者（3 费）→ 回 4 费（本回合共 6 点）+ 本回合手卡全体涨价 4；
		#   ② 打出第二张契约签订者 → 看涨价**叠加**在费用之外（费用已回满再打一次）；
		#   ③ 我方 8 攻单位打恶魔鸭一下 → 沉睡 -1（100 → 92，还差 1 下才醒）；
		#   ④ 再打一下 → 完全醒来；此后再打 → 每挨一下力量永久 +1（5 → 6 → 7）。
		RunState.player_class = PlayerClass.ROGUE
		engine.state.hand.clear()
		engine.state.effects.clear()
		engine.state.board.clear()
		engine.state.energy = 5
		engine.enable_enemy_effects([CardData.from_dict(repo.get_card(9117).to_dict())])
		var dm_demo := engine.state.place(
				CardData.from_dict(repo.get_card(GameEngine.DEMON_DUCK_ID).to_dict()),
				Vector2i(0, 1), GameEngine.SIDE_OPPONENT)   # 恶魔鸭：敌方后排中央
		var dm_fam := engine.state.place(
				CardData.from_dict(repo.get_card(GameEngine.FAMILIAR_DUCK_ID).to_dict()),
				Vector2i(2, 0), GameEngine.SIDE_OPPONENT)   # 使魔鸭子：吃恶魔使魔的成长
		var dm_hero := engine.state.place(CardData.from_dict(repo.get_card(8007).to_dict()),
				Vector2i(3, 0), GameEngine.SIDE_SELF)          # 影魔 5 攻：够得着后排恶魔鸭
		engine.state.hand.append(CardData.from_dict(
				repo.get_card(GameEngine.CONTRACTOR_ID).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(8002).to_dict()))
		engine.play_from_hand(0, Vector2i(3, 1))            # 契约签订者上场
		_demo_hover_idx = 0
		_hover_hand = 0
		_hover_card = engine.state.hand[0]                  # 悬停手牌看涨价后的费用
		engine.attack(Vector2i(3, 0), Vector2i(0, 1), GameEngine.SIDE_SELF)
		status_text = "契约签订者：花 3 回 4（费用 %d）+ 本回合手卡涨价 4；影魔打恶魔鸭 → 提前醒来（%d/%d）" \
				% [engine.state.energy, maxi(0, dm_demo.health), dm_demo.card.health]
		_shot_t0 = _now()
		queue_redraw()
	if "--handbonus" in args and engine != null:

		# 演示（R783）：手牌里「影魔 8007 + 0 费终结 9086」→ 影魔满足
		# `hand_bonus_ready`（手卡里有 0 费技能）→ 金色额外效果框。
		# 出图：`battle.tscn -- --screenshot --handbonus --level 0 --shotframe 200`
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(repo.get_card(8007).to_dict()))
		engine.state.hand.append(CardData.from_dict(repo.get_card(9086).to_dict()))
		engine.state.energy = 5
		_demo_hover_idx = 0
		_hover_hand = 0
		status_text = "影魔：手卡有 0 费技能 → 现在打出去每张 +生命（金框＝可触发额外效果）"
		_shot_t0 = _now()
		queue_redraw()
	if "--mapview" in args and engine != null:
		# 演示（R64）：战斗内地图总览面板。
		# R128：演示模式默认没有 run（run_active=false → 面板打不开）→ 先开一局假 run。
		if not RunState.run_active:
			seed(0x128)   # 固定演示种子 → 截图可复现
			RunState.start_run([], GameLayers.LAYER_DEFAULT)
		# R177：总览里也演示玩家标记（与 map_scene --marks 同数据，截图核验用）
		if RunState.map_strokes.is_empty() and RunState.map_flags.is_empty():
			var mv_col := UiTheme.class_color(RunState.player_class)
			if mv_col.a <= 0.0:
				mv_col = UiTheme.ACCENT_GOLD
			RunState.map_strokes = [{"pts": PackedVector2Array([Vector2(300, 300),
					Vector2(380, 260), Vector2(460, 320), Vector2(540, 250)]), "col": mv_col}]
			RunState.map_flags = [{"pos": Vector2(520, 400), "col": mv_col}]
		_toggle_map()
		_demo_hover_idx = -1
		_hover_hand = -1
		status_text = "战斗内地图总览：金框＝当前房间，绿框＝可以走过去，迷雾＝看不清里面"
		_shot_t0 = _now()
		queue_redraw()
	if "--mapwalk" in args and _map_visible:
		# R128/R145 核验用：伪造「从起点向上走过 3 格」→ 看清
		# 「通路全图可见 + 内容迷雾（走过的 / 下一步看得见）」。
		_mapview_demo_walk()
		queue_redraw()
	if "--guard" in args and engine != null:
		# 演示（2026-10-01）：「替己方 HP 承伤」的三种卡必须**同一特效** ——
		#   森林守护盟友（9037）/ 铁栅栏（9072）/ 大树守卫（9067）各画一圈绿环，
		#   普通盟友（8003 农民）不画。判定走 engine.absorbs_for_hp()，与结算同源。
		engine.state.energy = 5
		engine.state.place(repo.get_card(8003), Vector2i(4, 2), GameEngine.SIDE_SELF)
		engine._forest_guard(GameEngine.SIDE_SELF, Vector2i(4, 2))
		engine.state.place(CardData.from_dict(repo.get_card(9072).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(9067).to_dict()),
				Vector2i(5, 1), GameEngine.SIDE_SELF)
		engine.state.place(repo.get_card(8003), Vector2i(5, 0), GameEngine.SIDE_SELF)
		status_text = "替 HP 承伤统一特效：森林守护 / 铁栅栏 / 大树守卫 都画绿环，普通农民不画"
		_shot_t0 = _now()
		queue_redraw()
	if "--tiger" in args and engine != null:
		# 演示：老虎（9038，2026-09-30）—— ① 自己弃牌区每有一个盟友费用 -1（手牌费用圆显绿）
		#   ② 使用时自己场上其他盟友攻击 +2（不含老虎自己）
		for i in 3:
			engine.state.discard.append(repo.get_card(8003))   # 弃牌区 3 个盟友 → 费用 4-3 = 1
		engine.state.discard.append(repo.get_card(8002))       # 技能牌不计入减费
		engine.state.energy = 5
		engine.state.place(repo.get_card(8003), Vector2i(4, 0), GameEngine.SIDE_SELF)  # 农民（盟友）3 攻
		engine.state.place(repo.get_card(8003), Vector2i(4, 2), GameEngine.SIDE_SELF)  # 农民（盟友）3 攻
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(GameEngine.TIGER_ID))
		engine.state.hand.append(repo.get_card(GameEngine.TIGER_ID))
		engine.play_from_hand(0, Vector2i(3, 1))   # 打出一只：场上两个盟友 3 → 5 攻
		_hover_hand = 0
		_hover_card = engine.state.hand[0]         # 手里另一只 → 绿色费用「1」（原 4）
		status_text = "老虎：弃牌区 3 盟友 → 费用 4→1（绿色）；使用时场上盟友攻击 +2（3→5），自己保持 6"
		_shot_t0 = _now()
		queue_redraw()
	if "--crow" in args and engine != null:
		# 演示：乌鸦（9039，2026-09-30）—— 使用后必须从弃牌堆选一张盟友回到手牌（弹出选择面板）
		engine.state.energy = 5
		engine.state.place(repo.get_card(8003), Vector2i(4, 0), GameEngine.SIDE_SELF)
		for cid in [8003, 9031, 9032, 9033]:
			engine.state.discard.append(repo.get_card(cid))   # 4 个盟友 → 都会出现在面板里
		engine.state.discard.append(repo.get_card(8002))       # 攻击（技能）→ 不应出现在面板里
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(GameEngine.CROW_ID))
		engine.play_from_hand(0, Vector2i(4, 1))               # 打乌鸦 → 进入待选，弹面板
		_hover_card = null
		status_text = "乌鸦：使用后从弃牌堆选一张盟友回到手牌（面板只列盟友，必须选一张）"
		_shot_t0 = _now()
		queue_redraw()
	if "--hound" in args and engine != null:
		# 演示：狗（9040）+ 快速出击（9041）——
		#   ① 狗上场快照：场上 2 个其他盟友 → +4 力量（3 → 7）
		#   ② 快速出击：本回合手牌中的盟友费用 -1（手牌费用圆显绿）
		engine.state.energy = 5
		engine.state.place(repo.get_card(8003), Vector2i(4, 0), GameEngine.SIDE_SELF)
		engine.state.place(repo.get_card(8003), Vector2i(4, 2), GameEngine.SIDE_SELF)
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(GameEngine.QUICK_STRIKE_ID))
		engine.state.hand.append(repo.get_card(GameEngine.HOUND_ID))
		engine.state.hand.append(repo.get_card(8003))
		engine.use_spell(0)                                    # 快速出击：本回合盟友 -1
		engine.play_from_hand(0, Vector2i(4, 1))               # 打狗：3 → 7 力量（+4 快照）
		_hover_hand = 0
		_hover_card = engine.state.hand[0]                     # 手里的农民 → 绿色费用「2」（原 3）
		status_text = "狗：上场时 2 个其他盟友 → +4 力量（3→7）；快速出击：手牌盟友费用 -1（绿色）"
		_shot_t0 = _now()
		queue_redraw()
	if "--overflows" in args and engine != null:
		# 演示（2026-09-30）：效果/道具「过多」时的显示兜底 ——
		#   我方效果 7 张（同名合并后 6 种，可见 4）→ 末位改画「+N」摘要；
		#   敌方效果 5 张（合并后 4 种，可见 3）；道具 8 个（可见 6）。
		#   同名卡合并显示、左下角 ×N 张数角标（2026-10-01 用户要求）。
		#   配合 --relicpanel / --effectpanel 打开浏览面板（装不下时的查看入口）。
		engine.state.effects.clear()
		for eo_id in [9056, 9057, 9057, 9002, 9045, 9036, 9024]:
			var eo_c := repo.get_card(eo_id)
			if eo_c != null:
				engine.state.effects.append(eo_c)
		engine.state.enemy_effects.clear()
		for eo_eid in [9013, 9015, 9024, 9049, 9013]:
			var eo_e := repo.get_card(eo_eid)
			if eo_e != null:
				engine.state.enemy_effects.append(eo_e)
		engine.self_relics = [6001, 6002, 6005, 6006, 6007, 6008, 6010]
		if "--relicpanel" in args:
			_relics_visible = true
		if "--effectpanel" in args:
			_effects_visible = true
			# 顺带验证面板悬停链路：模拟鼠标悬停在面板第 2 张卡上 → 左侧信息栏显示明细
			var zl := _zone_panel_layout(_zone_panel_cards().size())
			_on_hover(_zone_card_rect(1, zl).get_center())
		status_text = "效果 %d 张（合并 %d 种）/ 敌方效果 %d 张（合并 %d 种）/ 道具 %d 个——点区域查看全部" % [
				engine.state.effects.size(), _merged_effects(engine.state.effects).size(),
				engine.state.enemy_effects.size(), _merged_effects(engine.state.enemy_effects).size(),
				engine.self_relics.size()]
		_shot_t0 = _now()
		queue_redraw()
	if "--stoneskin" in args and engine != null:
		# 演示（2026-09-30）：效果区卡面的「剩余次数」角标（石肤 9066 还剩几次挡刀）
		engine.state.effects.clear()
		for sk_id in [9066, 9002, 9063, 9064]:
			var sk_c := repo.get_card(sk_id)
			if sk_c != null:
				engine.state.effects.append(sk_c)
		engine._stoneskin_left = 3
		status_text = "石肤：效果区卡面右下角显示剩余次数（当前剩 3 次，可叠加、跨回合保留）"
		_shot_t0 = _now()
		queue_redraw()
	if "--bubbles" in args and engine != null:
		## R386 出图：战场对话气泡。三句不同长度 + 两个阵营同框，一次核验：
		## 自适应宽度 / 折行 / 尾巴朝向（下半场朝上、上半场朝下）/ 说话者配色。
		##   battle.tscn -- --screenshot --level 0 --bubbles --shotframe 60
		_demo_bubbles(true)
		status_text = "对话气泡：自适应大小 + 弹出 / 收起 + 文字流式出现（尾巴色 = 说话者阵营）"
		_shot_t0 = _now()
		queue_redraw()
	if "--taunt" in args and engine != null:
		# 演示（2026-10-01）：嘲讽单位的橙色脉冲光环 + 顶部「嘲讽」徽标
		var taunt_cells := [Vector2i(2, 0), Vector2i(2, 2)]
		var taunt_ids := [1011, 1055]
		for ti in taunt_ids.size():
			var tc := repo.get_card(taunt_ids[ti])
			if tc != null:
				engine.state.place(tc, taunt_cells[ti], GameEngine.SIDE_OPPONENT)
		status_text = "嘲讽：带嘲讽的单位有橙色脉冲光环 + 嘲讽徽标（敌方必须先打它）"
		_shot_t0 = _now()
		queue_redraw()
	if "--weaken" in args and engine != null:
		# 演示（R143）：削弱（9010）**打出当场生效并显示** —— 敌方那个单位的力量立刻变小、
		# 左侧信息栏当场列出「力量 -9」，不必等结束回合、轮到对手才显示。
		# 出图：--screenshot --level 0 --gridscroll 0 --weaken --shotframe 20
		engine.state.energy = 5
		var wk_cell := Vector2i(1, 1)
		engine.state.place(repo.get_card(9014), wk_cell, GameEngine.SIDE_OPPONENT)
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(9010))
		engine.use_spell(0, wk_cell)
		var wk_pl: Placement = engine.state.unit_at(wk_cell)
		_hover_card = wk_pl.card
		_hover_pl = wk_pl
		status_text = "削弱：打出**当场**生效并显示 —— 力量 -%d（当前 %d），信息栏已列出" \
				% [wk_pl.atk_debuff, wk_pl.effective_power()]
		_shot_t0 = _now()
		queue_redraw()
	if "--zoneview" in args and engine != null:
		# 演示（R155）：区域浏览面板 facelift —— 羊皮纸 + 标题栏 + × + 分页。
		#   --zoneview deck：卡组面板；--zoneview void：消耗区面板（塞 6 张演示消失卡）。
		# 出图：--screenshot --level 0 --zoneview deck --shotframe 20
		_close_zone_panels()
		var zv_i := args.find("--zoneview")
		if zv_i >= 0 and zv_i + 1 < args.size() and args[zv_i + 1] == "void":
			engine.state.hand.clear()
			for vid: int in [9010, 9010, 9102, 9078, 8001, 9032]:
				var vc: CardData = repo.get_card(vid)
				if vc != null:
					engine.state.void_cards.append(vc)
					engine.state.void_count += 1
			_void_visible = true
		else:
			_deck_visible = true
		_shot_t0 = _now()
		queue_redraw()
	if "--logview" in args and engine != null:
		# 演示（R155）：对局记录面板（顶栏「记录」按钮同一个）。
		# 出图：--screenshot --level 0 --logview --shotframe 20
		_log_visible = true
		_shot_t0 = _now()
		queue_redraw()
	if "--stonelimit" in args and engine != null:
		# 演示（R144）：**荒野形态先结算 + 石肤只在 >= 2 点伤害时才挡**。
		# 出图：--screenshot --level 0 --gridscroll 0 --stonelimit --shotframe 20
		#   ① 12 攻敌人直击 HP：荒野形态 12 → 8，再交给石肤（8 >= 2）→ 1（石肤 2 → 1 次）
		#   ② 1 攻敌人直击 HP：1 点本来就只掉 1，石肤**不触发**（次数仍 1）
		RunState.player_class = PlayerClass.DRUID
		engine.self_relics = [GameEngine.WILD_FORM_RELIC_ID]
		engine.state.effects.append(repo.get_card(GameEngine.STONESKIN_ID))
		engine._stoneskin_left = 2
		engine.state.hand.clear()
		engine.state.place(repo.get_card(9014), Vector2i(4, 1), GameEngine.SIDE_OPPONENT)
		engine.attack_hp(Vector2i(4, 1), Vector2i(5, 1), GameEngine.SIDE_OPPONENT)
		var sk_weak: Placement = engine.state.place(
				CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(4, 2), GameEngine.SIDE_OPPONENT)
		sk_weak.card.power = 1
		engine.attack_hp(Vector2i(4, 2), Vector2i(5, 2), GameEngine.SIDE_OPPONENT)
		var sk_badge: CardData = engine.state.effects[0] if engine.state.effects.size() > 0 else null
		if sk_badge != null:
			_hover_card = sk_badge
		status_text = "石肤只在 >=2 点伤害时触发：荒野形态先结算（12→8），石肤再压成 1（剩 %d 次）；1 点伤害不扣次数" % engine._stoneskin_left
		# 演示是「瞬间打完两下」，不等撞击演出 —— 清掉 HP 横幅的待扣冻结数，
		# 否则截图会停在「扣血前」的中间态（2026-10-11 实测过 48 显示成 61）。
		_hp_pending.clear()
		_shot_t0 = _now()
		queue_redraw()
	if "--whale" in args and engine != null:
		# 演示：鲸鱼之怒（9050）—— 打出后弹出「从弃牌堆取 2 张」面板（可选、可跳过）
		engine.state.energy = 5
		engine.state.place(repo.get_card(9001), Vector2i(0, 1), GameEngine.SIDE_OPPONENT)
		for cid in [8003, 9031, 9032, 9033, 8002]:
			engine.state.discard.append(repo.get_card(cid))   # 弃牌堆 5 张：面板里任意卡都能取
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(GameEngine.WHALE_WRATH_ID))
		engine.use_spell(0, Vector2i(0, 1))                    # 打鲸鱼之怒 → 进入取牌待选
		_hover_card = null
		status_text = "鲸鱼之怒：造成 11 伤 → 从弃牌堆取 2 张卡加入手卡（可选、可跳过）"
		_shot_t0 = _now()
		queue_redraw()
	if "--deckpanel" in args and engine != null:
		# 演示（2026-10-01）：卡组（抽牌堆）浏览面板 —— 相同卡合并、不显示抽牌顺序
		_deck_visible = true
		_banner = {}    # 只截图：别让「我方回合」横幅压在面板标题上
		status_text = "剩余牌堆：点开浏览（相同卡合并 ×N，按费用排序，不显示抽牌顺序）"
		_shot_t0 = _now()
		queue_redraw()
	if "--rundeckpanel" in args and engine != null:
		# 演示（R207）：顶栏「卡组」= **完整卡组**（本局构筑，含奖励卡与商店附魔），
		# 与右下「剩余牌堆」（本场还没抽到的牌）是两个口径。
		# 出图：--screenshot --level 0 --rundeckpanel --shotframe 20
		if not RunState.run_active:
			# 单关演示没有 run → 临时造一份「本局构筑」：现有牌堆 + 3 张奖励卡，
			# 其中一张「攻击」带附魔（验证同 id 的附魔副本按卡面签名单列，不被并掉）。
			RunState.run_active = true
			var demo_ids: Array[int] = []
			for dc: CardData in engine.state.deck:
				demo_ids.append(dc.id)
			var extras: Array[int] = [8004, 9032, 9010]
			if "--combohover" in args:
				extras.append(8084)   # R614：把「传授」塞进完整卡组，供浮窗出图
			for extra: int in extras:
				if repo.get_card(extra) != null:
					demo_ids.append(extra)
			RunState.deck_ids = demo_ids
			RunState.deck_mods = []
			RunState.ensure_deck_mods()
			for di in RunState.deck_ids.size():
				if RunState.deck_ids[di] == 8002:
					RunState.enchant_deck_card(di, {"power": 8})
					break
		_close_zone_panels()
		_run_deck_visible = true
		_banner = {}    # 只截图：别让「我方回合」横幅压在面板标题上
		status_text = "完整卡组：本局构筑 %d 张（含附魔副本）—— 右下角牌堆才是本场剩余" \
				% _run_deck_cards().size()
		_shot_t0 = _now()
		queue_redraw()
	if "--fence" in args and engine != null:
		# 演示（2026-10-01）：道具「栅栏修复术」（6021）——栅栏可以打在已有栅栏的格子上。
		# 橙色「叠」格 = 与已有栅栏合并（生命 + 特性叠加）；绿色格 = 普通放置。
		RunState.relics = [6021]
		load_level(GameLevels.builtin_levels()[0])
		engine.self_relics = [6021]
		engine.state.hand.clear()
		for _k in 3:
			engine.state.hand.append(CardData.from_dict(repo.get_card(8001).to_dict()))
		engine.state.energy = 5
		var f_whole := CardData.from_dict(repo.get_card(8001).to_dict())
		var f_hurt := CardData.from_dict(repo.get_card(8001).to_dict())
		engine.state.place(f_whole, Vector2i(4, 0), GameEngine.SIDE_SELF)
		var f_pl := engine.state.place(f_hurt, Vector2i(4, 1), GameEngine.SIDE_SELF)
		f_pl.health = 4        # 半血（4/6）→ 叠一张后是 10/12
		selection = ["hand", 0]
		_hover_card = engine.state.hand[0]
		status_text = "栅栏修复术：橙格「叠」= 与已有栅栏合并（生命+特性叠加）；绿格 = 普通放置"
		_shot_t0 = _now()
		queue_redraw()
	if "--relictip" in args and engine != null:
		# 演示（2026-10-01）：道具悬停浮动说明面板 —— 长描述折行，不再溢出工具栏
		RunState.relics = [6013]
		load_level(GameLevels.builtin_levels()[0])
		engine.self_relics = [6013]
		var rel := RelicRepo.load_json().get_relic(6013)
		_demo_tip_text = "「%s」（%s）%s\n当前复活概率 100%%。" % [rel.relic_name,
				rel.tag_line(), rel.desc_display()]
		_hover_relic_tip = _demo_tip_text
		Input.warp_mouse(_relic_rect(0).get_center())  # 真窗口下把鼠标挪到徽章上，走真实悬停路径
		_shot_t0 = _now()
		queue_redraw()
	if "--newspells" in args and engine != null:
		# 演示（2026-10-01，第 37 轮）：5 张新卡一起上手 ——
		# 魔法塔 9075 / 魔力核心 9076 / 陨石术 9077 / 复活术 9078 / 魔像术 9079。
		# （R429：魔法学徒 9081 已删卡，不再进演示手牌）
		# 悬停最长的陨石术 → 左栏信息面板核验长文案折行；场上摆一座魔法塔 + 一个召唤出的魔像。
		engine.state.hand.clear()
		for _nid in [9075, 9076, 9077, 9078, 9079]:
			engine.state.hand.append(repo.get_card(_nid))
		engine.state.energy = 9
		engine.state.place(repo.get_card(9075), Vector2i(5, 0), GameEngine.SIDE_SELF)
		engine._golem_spell(GameEngine.SIDE_SELF, Vector2i(4, 1))
		_demo_hover_idx = 2
		status_text = "第 37 轮新卡：魔法塔 / 魔力核心 / 陨石术 / 复活术 / 魔像术 / 魔法学徒"
		_shot_t0 = _now()
		queue_redraw()
	if "--voidlord" in args and engine != null:
		# 演示（2026-10-01，第 38 轮）：风元素（9082）——
		# 手卡里的本卡：本次对战已用技能对敌造成 3 次伤害 → 8 - 3 = 5 费；
		# 场上已有一座 → 手卡里的技能牌费用 -1（陨石术 10 → 9、魔像术 4 → 3）。
		engine.state.hand.clear()
		engine.state.energy = 30
		engine.state.void_dmg_spells = 3
		engine.state.hand.append(CardData.from_dict(repo.get_card(9082).to_dict()))
		for _vid in [9077, 9007, 9079]:
			engine.state.hand.append(CardData.from_dict(repo.get_card(_vid).to_dict()))
		engine.state.place(CardData.from_dict(repo.get_card(9082).to_dict()),
				Vector2i(5, 0), GameEngine.SIDE_SELF)
		_hover_card = engine.state.hand[0]
		_hover_hand = 0   # 让左栏信息面板走 cost_of（显示当前实际费用，低于卡面标绿）
		status_text = "风元素：场上 1 张 → 技能牌 -1 费；已对敌伤害 3 次 → 本卡 8-3 = 5 费"
		_shot_t0 = _now()
		queue_redraw()
	if "--revive" in args and engine != null:
		# 演示（2026-10-01，第 37 轮）：从弃牌区取一张盟友 —— 面板本身与卡无关，
		# R528 起 9078 改成效果卡（传承记忆），这里直接调机制进面板，演示仍然有效。
		engine.state.energy = 5
		for _rid in [8003, 9031, 9032, 9033, 8002]:
			engine.state.discard.append(repo.get_card(_rid))
		engine.state.hand.clear()
		engine._revive_spell(GameEngine.SIDE_SELF)
		_hover_card = null
		status_text = "从弃牌区选择一张盟友回到手卡（必须选一张）"
		_shot_t0 = _now()
		queue_redraw()


# R77：鸭语耳环（6015）逐张自动出牌的播放状态。
# 原来自动出牌在引擎的 _begin_turn 里一次跑完，玩家完全看不到过程。
var _earring_at := 0            # 上一次出牌的时刻（_now）
var _earring_i := 0             # 已播到第几张
var _earring_gap := 620         # 每张之间的停顿（ms）—— 严格按动画节奏走，不赶
var _earring_done := false      # 播完了（用来撤掉提示 / 解锁操作）
var _shot_pending := false
var _demo_pending := false
var _demo_args: Array = []      # -- 后的用户参数（demo 分支判断用）
## 调试：`--deckjson <path>` 注入的卡组快照（人类复现训练题面用）。
## 非空时 `load_level()` 直接拿它建牌库，绕过 RunState.build_deck / 关卡默认卡组。
## **不置 run_active** —— 那会触发开战前的存档快照，污染正在跑的那一局。
var _dbg_deck_ids: Array[int] = []
var _demo_frame := 0
var _shot_frame := 150
## R361 时序探针（只服务 `--r361probe`）：记录「攻击动画 / 伤害特效」的先后。
var _r361_probe := false
var _r361_frame := 0
var _r361_t0 := 0
var _r361_mode := "unit"
var _r361_cell := Vector2i(1, 0)
var _r361_last := ""
var _r361_ai_at := 0
## R360 时序探针（只服务 `--r360probe`，不进正式流程）：记录「击破演出 / 死亡结算」的先后。
var _r360_probe := false
var _r360_probe_frame := 0
var _r360_t_kill := 0
var _r360_t_hide := 0        # 那张卡真正被抹掉（击破演出起播）的时刻
var _r360_t_hand := 0        # 手牌第一次变多的时刻
var _r360_hand0 := 0
## R363 事件追踪（只服务 `--r363trace`）：把 place / destroy 事件连同棋盘快照打出来，
## 查「一只幼龙死了，另一只也变成龙裔」到底发生在引擎还是界面。
var _r363_trace := false
var _r363_frame := 0
var _r363_t0 := 0
var _r363_stage := 0
var _r363_col := 0
var _shot_ms := 0               # --shotms：距演示动作的毫秒数（比帧号稳定）
var _shot_t0 := 0               # 演示动作起始时刻（_now）
var _cue_demo := false          # R288：--r288pulse 出图时允许演出队列照常推进
var _cue_pin := 0               # R288：出图时钉在第几个镜头段（跨屏轮流取证用）


func _r361_note(kind: String) -> void:
	## R361 探针：伤害特效**真正触发**的那一刻，攻击者动画处于什么相位。
	## 相位 < 0.62 = 还没撞上（特效早到）；无动画 = 根本没演。
	if kind != "hit" and kind != "hp_hit" and kind != "fx_hit":
		return
	var t := _now() - _r361_t0
	var act := ""
	for pp: Placement in _attacks.keys():
		var a: Dictionary = _attacks[pp]
		var ph := float(_now() - int(a.start)) / float(a.dur)
		act += "%s(%s 相位%.2f) " % [pp.card.card_name, str(a.get("kind", "unit")), ph]
	if act == "":
		act = "无动画"
	print("[R361] ★特效 %s @t=%dms ｜ %s" % [kind, t, act])


func _r361_probe_tick() -> void:
	## R361 探针：每帧打印「动画相位 / 特效排队」的变化，跑完自动退出。
	if _r361_t0 == 0:
		_r361_frame += 1
		if _r361_frame < 4 or engine == null:
			return
		_r361_t0 = _now()
		_shot_t0 = _r361_t0
		if _r361_mode == "hp":
			engine.attack_hp(_r361_cell, Vector2i(0, 0), GameEngine.SIDE_SELF)
		elif _r361_mode == "ai":
			engine.end_turn()
		else:
			engine.attack(_r361_cell, Vector2i(1, 1), GameEngine.SIDE_SELF)
		print("[R361] ── %s 触发 t=0 ──" % _r361_mode)
		return
	var t := _now() - _r361_t0
	if _r361_mode == "ai" and _r361_t0 > 0 and t - _r361_ai_at >= 700:
		_r361_ai_at = t
		_ai_step()
	var att: Placement = engine.state.unit_at(_r361_cell)
	var desc := "无"
	var off := 0.0
	if att != null and _attacks.has(att):
		var a := _visible_attack(att, _now())
		desc = "kind=%s start=%d dur=%d" % [str(a.get("kind", "")),
				int(a.start) - _r361_t0, int(a.dur)]
		var dv: Vector2 = _display_center(att, _r361_cell) - _cell_center(_r361_cell)
		off = dv.dot((a.dir as Vector2))
	var dly := ""
	for ev: Dictionary in _delayed:
		dly += "%s@%d " % [str(ev.kind), int(ev.at) - _r361_t0]
	var sig := "%s|%s|%d|%d" % [desc, dly, _floaters.size(), _bursts.size()]
	if sig != _r361_last:
		_r361_last = sig
		print("[R361] t=%4dms  %s  前冲=%.1f  延迟[%s] 飘字=%d 爆点=%d" % [
				t, desc, off, dly, _floaters.size(), _bursts.size()])
	var t_end := 8000 if _r361_mode == "ai" else 2400
	if t >= t_end:
		print("[R361] 结束。")
		get_tree().quit()


func _board_brief() -> String:
	## R363 追踪用：一行棋盘摘要（格子=卡名 id）。
	if engine == null:
		return "-"
	var keys: Array[Vector2i] = []
	for c: Vector2i in engine.state.board.keys():
		keys.append(c)
	keys.sort()
	var out: Array[String] = []
	for c: Vector2i in keys:
		var p: Placement = engine.state.unit_at(c)
		if p != null:
			out.append("%s=%s%d" % [str(c), p.card.card_name, p.card.id])
	return " ".join(out)


func _r363_trace_tick() -> void:
	## R363 追踪：真场景里打掉 (1,0) 的幼龙，再结束回合让 AI 参与，全程打印事件 + 棋盘。
	if _r363_t0 == 0:
		_r363_frame += 1
		if _r363_frame < 6 or engine == null:
			return
		_r363_t0 = _now()
		print("[R363] ── 开局棋盘：%s" % _board_brief())
		var rc := Vector2i(1, _r363_col)
		engine.damage_cell(rc, 99, "追踪")
		engine._destroy_dead()
		print("[R363] t=0 打掉 %s：%s" % [str(rc), _board_brief()])
		return
	var t := _now() - _r363_t0
	if _r363_stage == 0 and not engine.has_pending_death_effects():
		_r363_stage = 1
		print("[R363] t=%dms 队列已清空：%s" % [t, _board_brief()])
	if _r363_stage == 1 and t > 2400:
		_r363_stage = 2
		print("[R363] t=%dms 结束回合（让 AI 动）" % t)
		engine.end_turn()
	if t > 12000:
		print("[R363] 终态：%s" % _board_brief())
		get_tree().quit()


func _r360_probe_tick() -> void:
	## R360 时序探针：只打印**状态变化**那几行，跑完自动退出（headless 用）。
	## ⚠️ 不挂在 `_demo_tick` 上：那个函数只有 `--screenshot` 才会被调用。
	if _r360_t_kill == 0:
		_r360_probe_frame += 1
		if _r360_probe_frame < 4:
			return
		if engine == null:
			return
		# 第 4 帧打掉那个挂了「死亡」的树人 —— 之后全交给引擎队列 + 界面闹钟。
		engine.damage_cell(Vector2i(4, 1), 99, "演示")
		engine._destroy_dead()
		_r360_t_kill = _now()
		_shot_t0 = _r360_t_kill      # 出图时 `--shotms` 从这一刻起算
		print("[R360] 击杀：t=0ms（damage_cell + _destroy_dead）")
		return
	var t := _now() - _r360_t_kill
	# 卡被抹掉 = `_dying` 里那一格消失（`destroy_fx` 到点把它移出 `_dying`）
	if _r360_t_hide == 0 and _dying.is_empty():
		_r360_t_hide = t
		print("[R360] t=%dms  卡被抹掉 → 击破演出起播（幽灵淡出 800ms）" % t)
	if _r360_t_hand == 0 and engine.state.hand.size() > _r360_hand0:
		_r360_t_hand = t
		print("[R360] t=%dms  手牌 %d → %d 张：「%s」入账" % [
				t, _r360_hand0, engine.state.hand.size(),
				engine.state.hand[engine.state.hand.size() - 1].card_name])
	if t >= 1300:
		var ok := _r360_t_hide > 0 and _r360_t_hand > _r360_t_hide
		print("[R360] 结论：卡抹掉 %dms / 死亡入账 %dms → %s" % [
				_r360_t_hide, _r360_t_hand,
				"✓ 先死亡演出、后结算" if ok else "✗ 仍然是结算抢在演出前"])
		print("[R360] 末态：hand=%d  pending=%s  dying=%d  delayed=%d" % [
				engine.state.hand.size(), str(engine.has_pending_death_effects()),
				_dying.size(), _delayed.size()])
		if not _shot_pending:
			get_tree().quit()     # 出图模式交给 `--shotms` 截图后自己退


func _demo_tick() -> void:
	_demo_frame += 1
	if "--combohover" in _demo_args and _run_deck_visible \
			and _demo_frame == _shot_frame - 30:
		# 出图（R614）：完整卡组里把「鼠标」钉在「传授」上 —— 验证解释浮窗
		# 是画在区域面板**之上**的（面板会盖住左栏信息面板，卡组一多就全遮住）。
		# 用法：--screenshot --level 0 --rundeckpanel --combohover --shotframe 60
		var zcards := _zone_panel_cards()
		var zlay := _zone_panel_layout(zcards.size())
		for zi in zcards.size():
			if (zcards[zi] as CardData).id == 8084:
				_hover_card = zcards[zi]
				_hover_zone_rect = _zone_card_rect(zi, zlay)
				queue_redraw()
				break
	if "--r302mention" in _demo_args and engine != null and not _mention_hits.is_empty():
		# R302 演示：鼠标压在第一个「提及」命中矩形上 → 左栏底部没有固定摘要块，
		# 而是弹出真实卡面（触屏路径是「点一下钉住」，走 `_on_left_click`）。
		var rm: Dictionary = _mention_hits[0]
		_on_hover((rm["rect"] as Rect2).get_center())
	if _shot_pending and "--r327funeral" in _demo_args \
			and _demo_frame == _shot_frame - 40 and engine != null:
		# R327 出图：截图前 40 帧（≈0.67s）再打掉那个树人 —— 既躲过开局横幅
		# （`--shotframe 600`），又让「送葬 +1 张」飘字还在屏上（1600ms 生命周期）。
		engine.damage_cell(Vector2i(4, 1), 99, "演示")
		engine._destroy_dead()
		# 窗口开局时系统鼠标会投一次 MouseMotion（正好压在树人身上）→ 左栏详情
		# 会盖住「效果区」。出图前把悬停 + 选中一起清掉（左栏也认 `selection` 兜底）。
		_clear_hover_state()
		selection = null
	if _shot_pending and "--deckfly" in _demo_args \
			and _demo_frame == 120 and engine != null:
		# R696 出图：打出幽深回响（9002）→ 副本从牌堆**左侧空地**飞入 + 「+1」+ 金环。
		# ⚠️ `deck_added` 分支带 `if not _shot_pending`（截图模式跳过动态演出），
		#    这里临时放行一次，演完立刻还原。
		# ⚠️ 出牌帧**固定 120**（不在 `_shot_frame` 之前若干帧）—— 否则截图永远落在
		#    出牌后的同一毫秒，拍不到「飞行中 / 落库后」两个阶段。
		# 出图：`battle.tscn -- --screenshot --deckfly --level 0 --shotframe 145|215|700`
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(repo.get_card(9002).to_dict()))
		engine.state.energy = 9
		var df_keep := _shot_pending
		_shot_pending = false
		engine.use_effect(0)
		_shot_pending = df_keep
		_clear_hover_state()
		selection = null
	if _shot_pending and "--toolarm" in _demo_args and _demo_frame == 60:
		# R752 出图：「使用」上膛罩层的实况（双击的第一下之后长什么样）。
		# 出图：`battle.tscn -- --screenshot --tooldemo --newtools --toolarm --level 0 --shotframe 200`
		# 有效期给足（10 分钟），否则跑到截图那一帧时罩层已经自己收起来了。
		_tool_use_arm = 0
		_tool_use_until = Time.get_ticks_msec() + 600000
		queue_redraw()
	if _shot_pending and "--toolpick" in _demo_args and _demo_frame == 60 and engine != null:
		# R752 出图：选卡型工具的选卡页（万能牌 7009 / 神秘牌 7011）—— 核验标题与说明排版。
		# 出图：`battle.tscn -- --screenshot --toolpick 7011 --level 0 --shotframe 220`
		var tp_demo := 7009
		for tp_i in _demo_args.size():
			if _demo_args[tp_i] == "--toolpick" and tp_i + 1 < _demo_args.size():
				tp_demo = int(str(_demo_args[tp_i + 1]))
		if engine.begin_tool_pick(tp_demo):
			RunState.traps = [tp_demo, 7005, 7006]
			RunState.run_active = true
			_tool_pick_slot = 0        # 出图用：让摘槽路径与真实流程一致
			queue_redraw()
	if _shot_pending and "--r331hidden" in _demo_args \
			and _demo_frame == _shot_frame - 40 and engine != null:
		# R331 出图：截图前 40 帧打掉那个带「死亡」的单位 —— 躲过开局横幅，
		# 又让「隐藏能源 -8」飘字还在屏上（1600ms 生命周期）。
		engine.damage_cell(Vector2i(4, 1), 99, "演示")
		engine._destroy_dead()
		_clear_hover_state()
		selection = null
	# ⚠️ 触发点用**固定帧 300**：`_shot_frame` 到点就会截图，而帧号推进比毫秒快得多，
	# 用 `-40` 会让「截图」总是抢在延后 0.7s 的重弹之前（实测两次都拍在同一个 66ms）。
	# 配 `--shotframe 99999 --shotms N` 才真正按毫秒控制时机。
	if _shot_pending and "--bossphase" in _demo_args \
			and _demo_frame == 300 and engine != null:
		# R356 出图：把启示者的转阶段**当场演一遍** —— 阶段横幅 + 震屏 + 本体爆点 +
		# 重新弹出敌方效果。配 `--shotms 80` 看爆点、`--shotms 1400` 看换过的效果卡。
		# 出图：`battle.tscn -- --screenshot --level 33 --bossphase 2 --shotframe 600 --shotms 400`
		var bp_want := 2
		for bp_i in _demo_args.size():
			if _demo_args[bp_i] == "--bossphase" and bp_i + 1 < _demo_args.size():
				bp_want = clampi(int(_demo_args[bp_i + 1]), 2, 3)
		var bp_p := engine.state.unit_at(GameEngine.REVELATOR_HOME)
		if bp_p != null:
			# 出图：开场那份「敌方效果」弹窗还挂着（5 秒才收），
			# 而重弹走的是 `_maybe_open_enemy_effect_popup()`，它见 `_ee_popup` 为真会直接 return
			# —— 不先收掉，`--bossphase` 永远拍不到「重弹后的效果卡全文」（实测 3000ms 空手）。
			_ee_popup = false
			while bp_p.boss_phase < bp_want:
				engine._revelator_enter_phase(bp_p, bp_p.boss_phase + 1)
		_shot_t0 = _now()
		_clear_hover_state()
		selection = null
	if _shot_pending and "--revface" in _demo_args \
			and _demo_frame == 300 and engine != null:
		# R357 出图：**不播转阶段**，只把「当前显示哪一阶段卡面」钉死。
		# 用途 = 单独核对三张卡图（引擎的 `boss_phase` 不动，界面也不会自动改回去）。
		# 出图：`battle.tscn -- --screenshot --level 33 --revface 2 --shotframe 600`
		for rvf_i in _demo_args.size():
			if _demo_args[rvf_i] == "--revface" and rvf_i + 1 < _demo_args.size():
				_rev_face_phase = clampi(int(_demo_args[rvf_i + 1]), 1, 3)
		_shot_t0 = _now()
		_clear_hover_state()
		selection = null
	if _shot_pending and "--r288knife" in _demo_args \
			and _demo_frame == _shot_frame - 12 and engine != null:
		# 真走引擎结算：主刀 `_op_deal_damage` + 两跳 `_hit_unit`，
		# 三条 fx_impact 会被界面合并成一条演出（光带才连得起来）。
		var rk_card := CardRepo.load_json().get_card(9160)
		engine._bounce_knife(GameEngine.SIDE_SELF, Vector2i(2, 1), rk_card)
	if _shot_pending and "--r645breath" in _demo_args \
			and _demo_frame == _shot_frame - 150 and engine != null:
		# 真走引擎：`_dragon_breath_spell` 连打 5 段 → 5 条带 seg 的 fx_impact。
		# ⚠️ 不用 `use_spell()`：出图模式下靠前的帧上回合状态还没就绪，它会静默拒绝
		#    （手牌还在、费用没扣、一点伤害都没有 —— 首版就这么空跑了两次）。
		#    直接调引擎的龙息结算口，伤害 / fx_impact / 日志全部照常，与帧号无关。
		engine._dragon_breath_spell(GameEngine.SIDE_SELF, Vector2i(2, 1),
				CardRepo.load_json().get_card(9054))

	if _shot_pending and "--r288span" in _demo_args \
			and _demo_frame == _shot_frame - 12 and engine != null:
		# 跨屏：发动者 (5,1) 与受影者 (0,1) 一起入队 → _begin_cue 自动切成两段
		_push_cue([Vector2i(5, 1), Vector2i(0, 1)], "龙息", Color("8f5ad0"),
				Vector2i(5, 1))   # R321：带上发动者，出图才还有光带
	if _shot_pending and "--r288pulse" in _demo_args \
			and _demo_frame == _shot_frame - 12 and engine != null:
		# R288：只播表现、不真扣血（出图要可重复，不能被伤害次数带偏）
		var rp_card := CardRepo.load_json().get_card(9014)
		engine._fx_pulse(Vector2i(4, 1), rp_card, "龙息")
		_push_cue([Vector2i(2, 1)], "", Color("8f5ad0"))
	if "--griddrag" in _demo_args:
		# ⚠️ 这里**不能 return** —— 截图与退出在 _demo_tick 末尾，提前返回游戏永远不退出。
		_demo_grid_drag()      # R136：左键拖棋盘的出图演示（只服务截图）
	if _shot_pending and "--fan" in _demo_args and not engine.state.hand.is_empty():
		# 截图窗口打开时系统鼠标会触发一次真实 _on_hover，把 _ready 里设置的
		# 悬停清掉 → 截图期间每帧重新钉住（验证「抬手 + 左栏详情面板」用）
		_hover_hand = engine.state.hand.size() / 2
		_hover_card = engine.state.hand[_hover_hand]
	if _shot_pending and ("--newcards" in _demo_args or "--tiger" in _demo_args or "--hound" in _demo_args) and not engine.state.hand.is_empty():
		# 同上：钉住 0 号手牌的悬停，让左栏详情显示「费用 N（原 M）」标绿
		_hover_hand = 0
		_hover_card = engine.state.hand[0]
	if "--r299burn" in _demo_args and _demo_frame == 40 and engine != null:
		# R299 出图演示①（`--screenshot --r299burn --shotms 120`）：手牌满 → 再抽 3 张，
		# 3 张都不进手、各发一条 hand_burn → 界面播「牌堆 → 弃牌堆」的飞行 + 提示。
		for _i in 20:
			if engine.state.hand_full():
				break
			if engine.state.draw() == null:
				break
		engine._draw_many(3)
		status_text = "R299：手牌满 → 抽到的 3 张没进手，改飞弃牌堆"
		_shot_t0 = _now()
		queue_redraw()
	if "--r299dry" in _demo_args and _demo_frame == 40 and engine != null:
		# R299 出图演示②（`--screenshot --r299dry --shotms 200`）：牌库与弃牌区都抽干
		# → deck_empty 横幅（醒目但不拦操作）。
		engine.state.deck.clear()
		engine.state.discard.clear()
		engine._draw_many(2)
		status_text = "R299：牌库与弃牌区都已空 → 抽不到卡（不拦操作）"
		_shot_t0 = _now()
		queue_redraw()
	if "--r300inspire" in _demo_args and _demo_frame == 40 and engine != null:
		# R300 出图演示（`--screenshot --r300inspire --shotms 150`）：效果区两张「激发」，
		# 场上一个己方单位被「升级」改造 → 全体敌人各 -6（3 × 2 轮）。
		var insp := CardRepo.load_json().get_card(GameEngine.INSPIRE_ID)
		if insp != null:
			engine.state.effects.append(CardData.from_dict(insp.to_dict()))
			engine.state.effects.append(CardData.from_dict(insp.to_dict()))
		var demo_repo := CardRepo.load_json()
		if not engine.state.board.has(Vector2i(1, 0)):
			engine.state.place(demo_repo.get_card(1011), Vector2i(1, 0), GameEngine.SIDE_OPPONENT)
		if not engine.state.board.has(Vector2i(1, 2)):
			engine.state.place(demo_repo.get_card(1011), Vector2i(1, 2), GameEngine.SIDE_OPPONENT)
		if not engine.state.board.has(Vector2i(4, 1)):
			engine.state.place(demo_repo.get_card(8003), Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine._upgrade_unit(Vector2i(4, 1), GameEngine.SIDE_SELF)
		status_text = "R300/R362 激发 ×2：一次改造 → 每轮随机 2 个敌人各 -3（两轮共 -6）"
		_shot_t0 = _now()
		queue_redraw()
	if "--r363ash" in _demo_args and _demo_frame == 40 and engine != null:
		# R363 出图（`--screenshot --level 20 --r363ash --shotms N`）：灰烬龙战吼的演出。
		# 时间轴：0 起播发动者（橙红爆点 + 战吼播报）→ 160ms 起我方单位逐格 -4（每格 +90ms）。
		_banner = {}
		var as_repo := CardRepo.load_json()
		engine.state.board.clear()
		engine.state.place(CardData.from_dict(as_repo.get_card(1013).to_dict()),
				Vector2i(0, 1), GameEngine.SIDE_OPPONENT)
		for as_c in [Vector2i(3, 0), Vector2i(3, 2)]:
			engine.state.place(CardData.from_dict(as_repo.get_card(8003).to_dict()),
					as_c, GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(as_repo.get_card(8001).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(as_repo.get_card(1014).to_dict()),
				Vector2i(1, 0), GameEngine.SIDE_OPPONENT)
		engine._run_battlecries(GameEngine.SIDE_OPPONENT)
		status_text = "R363 灰烬龙战吼：我方全场 -4（发动者脉冲 → 逐格落地）"
		_shot_t0 = _now()
		queue_redraw()
	if "--r363nest" in _demo_args and _demo_frame == 40 and engine != null:
		# R363 复现（`--screenshot --level 20 --r363nest --shotms N`）：打掉 (1,0) 的幼龙，
		# 看死亡召出的龙裔会不会把另一只幼龙 (1,2) 一起换掉。
		_banner = {}
		engine.damage_cell(Vector2i(1, 0), 99, "演示")
		engine._destroy_dead()
		status_text = "R363 幼龙死亡复现：(1,0) 被打掉"
		_shot_t0 = _now()
		queue_redraw()
	if "--r362curse" in _demo_args and _demo_frame == 40 and engine != null:
		# R362 出图（`--screenshot --r362curse --shotframe 99999 --shotms N`）：
		# 三张「破绽」压进队列 —— 对应「三只量产型俄倪俄同回合各塞一张」。
		# 截图模式下 `curse_added` 事件**不排队**（否则暗幕会把整张图糊住），
		# 所以这里直接往队列里塞，专门拍这段演出。
		# 时间轴：0~560 展示 → 560~960 飞入 → 960 起第二张。三张 ≈ 2.88s。
		var cr_repo := CardRepo.load_json()
		var cr_card: CardData = cr_repo.get_card(GameEngine.BREACH_CURSE_ID)
		if cr_card != null:
			for _i in 3:
				_curse_queue.append({"card": CardData.from_dict(cr_card.to_dict()),
						"from": "量产型俄倪俄"})
			status_text = "R362 破绽展示：三只俄倪俄 → 逐张展示后进卡组"
		_shot_t0 = _now()
		queue_redraw()
	if "--r301color" in _demo_args and _demo_frame == 40 and engine != null:
		# R301 出图演示①（`--screenshot --r301color --shotms 200`）：四项数值相对**卡库原型**
		# 的涨跌染色 —— 力/程/速 高绿低红；生命四态（受伤红 / 高于原本绿 / 等于白 / 低于黄）。
		# 手卡：白（原样）· 绿（改造过）· 黄+红（削过，满血上限低 → 黄，力量低 → 红）
		_banner = {}          # 出图：先收掉「我方回合」大字横幅，别挡住棋盘徽章
		var rr := CardRepo.load_json()
		var base_hand: CardData = rr.get_card(8003)   # 树人 3/8/1/1
		engine.state.hand.clear()
		engine.state.hand.append(CardData.from_dict(base_hand.to_dict()))
		var c_up := CardData.from_dict(base_hand.to_dict())
		c_up.power += 2
		c_up.health += 6
		engine.state.hand.append(c_up)
		var c_dn := CardData.from_dict(base_hand.to_dict())
		c_dn.power -= 2
		c_dn.health -= 3
		engine.state.hand.append(c_dn)
		# 场上：一个**受过伤**的己方单位（生命 = 红），一个**改造过且满血**的（生命 = 绿）
		var up1: Placement = engine.state.unit_at(Vector2i(2, 2))
		if up1 == null:
			up1 = engine.state.place(rr.get_card(8003), Vector2i(2, 2), GameEngine.SIDE_SELF)
		if up1 != null:
			up1.health = maxi(1, up1.card.health - 3)   # 受伤 → 红
		var up2: Placement = engine.state.unit_at(Vector2i(3, 2))
		if up2 == null:
			up2 = engine.state.place(CardData.from_dict(base_hand.to_dict()),
					Vector2i(3, 2), GameEngine.SIDE_SELF)
		if up2 != null:
			up2.card.power += 2
			up2.card.health += 6
			up2.health = up2.card.health            # 满血 → 绿
		status_text = "R301：力/程/速 高=绿 低=红；生命 受伤=红 · 高于原本且满血=绿 · 持平=白 · 低于原本且满血=黄"
		_shot_t0 = _now()
		queue_redraw()
	if "--r314relic" in _demo_args and _demo_frame == 40 and engine != null:
		# R314 出图演示（`--screenshot --r314relic --shotms 900`）：道具栏**高亮**。
		# 亮 = 这一刻真的会 / 正在触发：
		#   风妖精（下一张就是第 5 张）· 鸭翼（第 3 回合）· lucky 7（生效回合）
		# 不亮 = 一直在被动生效：鸭嘴 · 储物箱（用户口径：这类不做）
		_banner = {}
		var r314_ids: Array[int] = [6042, 6045, 6007, 6006, 6044]
		engine.self_relics = r314_ids
		engine.turn_number = 3            # 鸭翼：第 3 回合
		engine.state.self_turn_no = 3
		engine.state.self_card_plays = 4  # 风妖精：下一张就是第 5 张
		engine._lucky7_active = true      # lucky 7：本回合生效
		status_text = "R314：亮 = 这一刻会触发（风妖精/鸭翼/lucky 7）；常亮失效的不亮（鸭嘴/储物箱）"
		_shot_t0 = _now()
		queue_redraw()
	if "--r301view" in _demo_args and _demo_frame == 40 and engine != null:
		# R301 出图演示②（`--screenshot --r301view --shotms 260`）：弃牌区 = 全屏浏览窗
		# （复用选卡页排版：每行 5 张放大卡 + 滚动 + 底部描述条）。
		var rv := CardRepo.load_json()
		engine.state.discard.clear()
		for sid: int in [8003, 8001, 8002, 8004, 9007, 8003, 1011, 1053, 8003, 8001, 8002, 9001]:
			engine.state.discard.append(CardData.from_dict(rv.get_card(sid).to_dict()))
		_open_discard_view()
		status_text = "R301：弃牌区改成选卡页那种全屏窗口（每行 5 张 · 滚动 · 底部描述）"
		_shot_t0 = _now()
		queue_redraw()
	if "--r311dice" in _demo_args and _demo_frame == 40 and engine != null:
		# R311 出图（`--screenshot --r311dice --shotms 700`）：水晶骰子掷骰 → 飘字 + 状态栏。
		# ⚠️ 走真实入口 `apply_battle_start_relics()`（用**战斗种子**掷），只是开局已经
		#    过了，第 1 回合那份加费在 `_begin_turn` 里发不出来 —— 这里按同一条规则补一次，
		#    好让出图能看到「费用 6」而不是「费用 5」。真实路径由回归断言钉住。
		_banner = {}          # 出图：收掉「我方回合」大字横幅，别挡住飘字
		engine.self_relics = [GameEngine.DICE_RELIC_ID]
		engine.dice_battle = true
		engine.apply_battle_start_relics(repo)
		if engine.dice_energy_turns > 0:
			engine.state.energy += GameEngine.DICE_ENERGY
		status_text = "R311 水晶骰子：骰出 %d 点 → 前 %d 回合每回合 +1 费" % [
				engine.dice_roll, engine.dice_energy_turns]
		_shot_t0 = _now()
		queue_redraw()
	if _demo_pending and _demo_frame == 20 and _tutorial.is_empty():
		# 演示确定性：手牌里没有寒冰护盾就换进一张（仅新手试炼演示用）
		var has_shield := false
		for c in engine.state.hand:
			if c.id == 7202:
				has_shield = true
				break
		if not has_shield:
			var shields := repo.starter_deck().filter(func(c): return c.id == 7202)
			if not shields.is_empty():
				engine.state.hand[engine.state.hand.size() - 1] = shields[0]
	if _demo_pending and _demo_frame == 30:
		# 演示①：寒冰护盾完整走一遍「选中 → 进入选目标 → 点击目标结算」
		# （第 1 回合费用恰好 2，先放护盾，剑士让给后面的回合）
		for i in engine.state.hand.size():
			if engine.state.hand[i].id == 7202 and engine.can_pay(2) \
					and not engine.state.board.is_empty():
				_clear_selection()
				selection = ["hand", i]
				_use_hand_card(i)
				if spell_pending >= 0 and not spell_targets.is_empty():
					var target: Vector2i = spell_targets[0]
					_on_board_click(target)
					status_text = "演示：寒冰护盾选目标 %s 结算 ✓" % target
				break
		queue_redraw()
	if _demo_pending and _demo_frame == 60 and not engine.state.board.has(Vector2i(4, 1)):
		# 演示②：费用够就上场一名见习剑士，选中它展示高亮
		var idx := -1
		for i in engine.state.hand.size():
			if engine.state.hand[i].id == 7001:
				idx = i
				break
		if idx >= 0 and engine.can_pay_card(engine.state.hand[idx]):
			engine.play_from_hand(idx, Vector2i(4, 1))
			_select_board(Vector2i(4, 1))
			status_text = "演示：见习剑士上场，绿色=移动 红色=攻击 深红=打HP"
		queue_redraw()
	if _demo_frame == 90 and _demo_pending and engine.current_side == GameEngine.SIDE_SELF:
		_on_end_turn()  # 演示：结束回合，让 AI 推进
	if _demo_pending and "--projshot" in _demo_args and _demo_frame == 80:
		# 演示：构造一次攻击捕捉弹体投射（配合 --shotframe 125 截飞行中段）
		engine.state.place(repo.get_card(7001), Vector2i(3, 1), GameEngine.SIDE_SELF)
		engine.state.place(repo.get_card(7001), Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		engine.attack(Vector2i(3, 1), Vector2i(2, 1))
		status_text = "演示：弹体投射特效"
		_hover_card = repo.get_card(8002)  # 模拟悬停：验证信息栏渲染
		queue_redraw()
	if "--killshot" in _demo_args and _demo_frame == 80:
		# 演示：构造一次「击杀」，用于验证「先掉血 → 卡牌才消失」的时序
		var atk_card := repo.get_card(8003)   # 农民 力3
		var weak := repo.get_card(1053)       # 骷髅兵 生2
		if atk_card != null and weak != null:
			engine.state.place(atk_card, Vector2i(3, 1), GameEngine.SIDE_SELF)
			engine.state.place(weak, Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
			engine.attack(Vector2i(3, 1), Vector2i(2, 1))
			_shot_t0 = _now()
			status_text = "演示：击杀时序（先掉血，再击破）"
			queue_redraw()
	if "--aiattack" in _demo_args and _demo_frame == 70:
		# 演示：敌方「移动 + 攻击」连击 —— 验证动画排队（先滑行到位、再蓄力出手），
		# 而不是像以前那样攻击段被滑行盖住、动作一闪而过。
		for c: Vector2i in engine.state.board.keys():
			engine.state.board.erase(c)
		engine.state.place(repo.get_card(1053), Vector2i(1, 1), GameEngine.SIDE_OPPONENT)
		engine.state.place(repo.get_card(8003), Vector2i(3, 1), GameEngine.SIDE_SELF)
		status_text = "演示：敌方移动+攻击（滑行完再出手）"
		queue_redraw()
	if "--aiattack" in _demo_args and _demo_frame == 90:
		_on_end_turn()          # 交给 AI：它会先推进、再攻击挡路的农民
		_shot_t0 = _now()
	if "--r433knife" in _demo_args and _demo_frame == 200 and engine != null:
		# R433 出图专用：弹跳飞刀（9160）的验收镜头 —— 主刀 + 两跳的飞行链。
		# 与 r430meteor / r431naval 同样的两个坑：等开局横幅散掉（第 200 帧）、
		# 首帧渲染没完成时截图是白图（`_shot_t0` 从这一帧起算）。
		#   出图：`scenes/battle.tscn -- --screenshot --r433knife --shotframe 9999 --shotms 180`
		RunState.player_class = PlayerClass.ROGUE
		engine.state.hand.clear()
		engine.state.hand.append(
				CardData.from_dict(repo.get_card(GameEngine.BOUNCE_KNIFE_ID).to_dict()))
		engine.state.energy = 5
		for kf_i in 3:
			engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
					Vector2i(1, kf_i), GameEngine.SIDE_OPPONENT)
		engine.use_spell(0, Vector2i(1, 1))
		status_text = "R433 演示：弹跳飞刀 —— 主刀 + 两跳，伤害跟着刀落地"
		_shot_t0 = _now()
		queue_redraw()
	if "--r436paralyze" in _demo_args and _demo_frame == 200 and engine != null:
		# R436 出图：麻痹塞牌（9185）—— 小卡从启示者飞进弃牌区，落地后弃牌区被黄色电流缠住。
		#   `--shotms 240` 卡还在空中；`--shotms 560` 电流正亮（落地 = 380ms）。
		#   出图：`scenes/battle.tscn -- --screenshot --r436paralyze --shotframe 9999 --shotms 560`
		for pd_i in 3:
			engine.state.discard.append(CardData.from_dict(repo.get_card(1053).to_dict()))
		engine.action.emit("paralysis_added", {"cell": Vector2i(1, 2), "discard": 4,
				"card": CardData.from_dict(repo.get_card(1053).to_dict())})
		status_text = "R436 演示：麻痹塞牌 —— 小卡飞入弃牌区 + 落地黄色电流"
		_shot_t0 = _now()
		queue_redraw()
	if "--r449cannon" in _demo_args and _demo_frame == 200 and engine != null:
		# R449 出图：充能巨炮的**竖直激光炮击**（炮口在画面顶端 = 敌方 HP 后方）。
		#   出图：`scenes/battle.tscn -- --screenshot --r449cannon --shotframe 9999 --shotms 320`
		engine.enable_enemy_effects([CardData.from_dict(repo.get_card(9139).to_dict())])
		engine.state.place(CardData.from_dict(repo.get_card(1053).to_dict()),
				Vector2i(3, 1), GameEngine.SIDE_SELF)   # 只放一只 → 巨炮必定点它
		engine.state.place(CardData.from_dict(repo.get_card(9013).to_dict()),
				Vector2i(1, 0), GameEngine.SIDE_OPPONENT)
		engine._cannon_fire(GameEngine.SIDE_OPPONENT)
		status_text = "R449 演示：充能巨炮 —— 竖直激光从敌方 HP 后方落下"
		_shot_t0 = _now()
		queue_redraw()
	if "--r434flame" in _demo_args and _demo_frame == 200 and engine != null:
		# R434 出图：灰烬龙战吼的**火焰**（贴图版）。
		#   出图：`scenes/battle.tscn -- --screenshot --r434flame --shotframe 9999 --shotms 300`
		engine.state.place(CardData.from_dict(repo.get_card(1013).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(4, 0), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(1053).to_dict()),
				Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(9001).to_dict()),
				Vector2i(5, 2), GameEngine.SIDE_SELF)
		var fd_p: Placement = engine.state.unit_at(Vector2i(2, 1))
		if fd_p != null:
			engine._battlecry_ash(Vector2i(2, 1), fd_p)
		status_text = "R434 演示：灰烬龙战吼的火焰"
		_shot_t0 = _now()
		queue_redraw()
	if "--r434shield" in _demo_args and _demo_frame == 200 and engine != null:
		# R434 出图：启示者阶段 2 电磁屏障被攻击（护盾球 + 电弧）。
		#   出图：`scenes/battle.tscn -- --screenshot --r434shield --shotframe 9999 --shotms 180`
		engine.state.place(CardData.from_dict(repo.get_card(GameEngine.REVELATOR_ID).to_dict()),
				Vector2i(1, 1), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_SELF)
		var sr_p: Placement = engine.state.unit_at(Vector2i(1, 1))
		if sr_p != null:
			sr_p.boss_phase = 2
		engine.attack(Vector2i(2, 1), Vector2i(1, 1))
		status_text = "R434 演示：电磁屏障 —— 护盾球亮起 + 电弧甩到攻击者"
		_shot_t0 = _now()
		queue_redraw()
	if "--r434purge" in _demo_args and _demo_frame == 200 and engine != null:
		# R434 出图：启示者进入第三阶段的**清场冲击波**。
		#   出图：`scenes/battle.tscn -- --screenshot --r434purge --shotframe 9999 --shotms 420`
		engine.state.place(CardData.from_dict(repo.get_card(GameEngine.REVELATOR_ID).to_dict()),
				Vector2i(0, 1), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(3, 0), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(1053).to_dict()),
				Vector2i(3, 2), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(9011).to_dict()),
				Vector2i(5, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(1051).to_dict()),
				Vector2i(4, 2), GameEngine.SIDE_OPPONENT)
		var pg_p: Placement = engine.state.unit_at(Vector2i(0, 1))
		if pg_p != null:
			pg_p.boss_phase = 2
			engine._revelator_enter_phase(pg_p, 3)
		status_text = "R434 演示：第三阶段清场 —— 冲击波扫过全场，扫到哪格哪格起火"
		_shot_t0 = _now()
		queue_redraw()
	if "--r430meteor" in _demo_args and _demo_frame == 200 and engine != null:
		# R430 出图专用：流星雨（9083）**逐颗坠落**的验收镜头。
		# 三个坑都在这儿避开：① 开局「我方回合」横幅正好压在敌人那一行（实测落点
		# 像素 y≈233，横幅 205~260）→ 必须等它散掉，延到第 200 帧；
		# ② 首帧渲染没完成时截图是白图 → `_shot_t0` 从这一帧起算，配合 --shotms 抓；
		# ③ 默认 `_shot_frame = 150` 会先截一刀 → 出图要带 `--shotframe 9999`。
		#   出图：`scenes/battle.tscn -- --screenshot --r430meteor --shotframe 9999 --shotms 200`
		engine.state.hand.clear()
		engine.state.hand.append(repo.get_card(GameEngine.METEOR_SHOWER_ID))
		engine.state.energy = 5
		engine.state.place(CardData.from_dict(repo.get_card(9001).to_dict()),
				Vector2i(2, 0), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
				Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		engine.state.place(CardData.from_dict(repo.get_card(1053).to_dict()),
				Vector2i(2, 2), GameEngine.SIDE_OPPONENT)
		engine.use_spell(0)
		status_text = "R430 演示：流星雨逐颗坠落 —— 每颗落地那一刻才出伤害"
		_shot_t0 = _now()
		queue_redraw()
	if "--r431naval" in _demo_args and _demo_frame == 200 and engine != null:
		# R431 出图专用：舰炮（9201）竖直激光的验收镜头。
		# 两个我方单位摆在中间列 —— 引擎只挑「有目标的列」，所以必打这一列；
		# 再把舰炮挂进敌方效果区，直接调 `_naval_gun` 走完整链路（含 fx_impact 的延迟）。
		#   出图：`scenes/battle.tscn -- --screenshot --r431naval --shotframe 9999 --shotms 260`
		engine.state.hand.clear()
		engine.state.place(CardData.from_dict(repo.get_card(1053).to_dict()),
			Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(CardData.from_dict(repo.get_card(8003).to_dict()),
			Vector2i(5, 1), GameEngine.SIDE_SELF)
		var ng_have := false
		for ng_e: CardData in engine.state.enemy_effects:
			if int(ng_e.id) == 9201:
				ng_have = true
		if not ng_have:
			engine.state.enemy_effects.append(CardData.from_dict(repo.get_card(9201).to_dict()))
		engine._naval_gun(GameEngine.SIDE_OPPONENT)
		status_text = "R431 演示：舰炮激光落在被打的那一列"
		_shot_t0 = _now()
		queue_redraw()
	if "--finisher" in _demo_args and _demo_frame == 80 and engine != null:
		# 收尾演示的实际出牌（延到第 80 帧，避开开局「我方回合」横幅盖住飘字）。
		engine.use_spell(0, Vector2i(2, 0))        # 手卡还剩一张 → 6 伤
		engine.use_spell(0, Vector2i(2, 2))        # 只剩它自己 → 22 伤
		_demo_hover_idx = -1
		_hover_hand = -1
		status_text = "收尾 6 伤 / 手卡仅剩它 22 伤"
		_shot_t0 = _now()
		queue_redraw()
	if "--lonewalk" in _demo_args and _demo_frame == 240 and engine != null:
		# R628：出牌延到第 240 帧 —— 开场「我方回合」横幅正好横在光柱路径上。
		engine.use_spell(0, Vector2i(2, 1))
		_demo_hover_idx = -1
		_hover_hand = -1
		status_text = "R625 独行：吞一张盟友 → 数值并入 → 大号「独行 -15」飘字"
		_shot_t0 = _now()
		queue_redraw()
	if "--bypassshot" in _demo_args and _demo_frame == 60:
		# 演示：摆两格「不拦路」的工事（中路 + 我方后排），
		# 看 AI 是绕过去直击 HP（而不是像以前那样见工事就拆）。
		_log_visible = true
		engine.state.place(repo.get_card(8001), Vector2i(4, 1), GameEngine.SIDE_SELF)
		engine.state.place(repo.get_card(8001), Vector2i(5, 0), GameEngine.SIDE_SELF)
		status_text = "演示：工事不拦路 → AI 应当绕行直击 HP"
		queue_redraw()
	if "--bypassshot" in _demo_args and _demo_frame == 80:
		_on_end_turn()          # 交给 AI 行动，让它自己选路线
		_shot_t0 = _now()
	if _shot_pending and "--dragshot" in _demo_args:
		_demo_dragshot()          # R117 临时演示：钉住一次拖拽（见函数注释）
	if _shot_pending and "--spellsel" in _demo_args:
		_demo_spell_select()      # R393 演示：点手卡 → 选目标（核验可打单位上都报最终伤害）
	if _shot_pending and "--aoe" in _demo_args:
		_demo_aoe_drag()          # R242 演示：AOE 范围 / 自伤警告 / 条件额外加成
	var shot_due := _shot_pending and _demo_frame == _shot_frame
	if _shot_pending and _shot_t0 > 0 and _now() - _shot_t0 >= _shot_ms \
			and "--shotms" in _demo_args \
			and (not _r360_probe or _r360_t_kill > 0):
		# R360：`--r360probe` 的毫秒要从「击杀」起算 —— 场景加载本身就要几百毫秒，
		# 不拦这一下，250ms 那张会拍在开局横幅上。
		shot_due = true   # 按「距击杀动作的毫秒数」触发，比帧号稳定
	if shot_due:
		var img := get_viewport().get_texture().get_image()
		img.save_png(ProjectSettings.globalize_path("res://screenshot.png"))
		get_tree().quit()


func _demo_dragshot() -> void:
	## R117 演示（配合 `--screenshot --dragshot --shotframe N`）：把一次拖拽**钉住**在
	## 屏幕上若干帧，让截图能拍到「拖拽进行中」的画面。与 `--fan` / `--projshot` /
	## `--killshot` / `--bypassshot` / `--trapper` 同族。可核两件事 ——
	##   ① 「松手即生效」的区域外框（`_drag_zone_rect`）画得对不对；
	##   ② 光标被推到区域**之外**（松手 = 取消）时，目标光圈**不再**画出
	##      （`_drag_hit_cell` 返回 null）。
	## 参数：`--dragpos x,y` 指定光标（不给 = 钉在第一个合法目标格的中心，即区域内）；
	##       `--dragkind effect` 改拖效果卡 9002（投放区 = `_effect_drop_rect()`）。
	## ⚠️ 只服务出图，不进任何正式流程。
	if engine == null:
		return
	if _drag_idx < 0:
		# 摆三个靶子：一个敌方（前排）、两个己方（后排左右）—— 目标格连成一大片，
		# 「可释放区域」的外框才有意义（只有一个目标格时外框 = 那一格，看不出效果）。
		if not engine.state.board.has(Vector2i(1, 1)):
			engine.state.place(repo.get_card(1053), Vector2i(1, 1), GameEngine.SIDE_OPPONENT)
			engine.state.place(repo.get_card(8003), Vector2i(3, 0), GameEngine.SIDE_SELF)
			engine.state.place(repo.get_card(8003), Vector2i(3, 2), GameEngine.SIDE_SELF)
			# 再补一个**正下方**的单位（row2,col1 在 row1,col1 骷髅兵的正下方）——
			# 用来目视核对「上下相邻行的数值徽章会不会互相压住」。
			engine.state.place(repo.get_card(8003), Vector2i(2, 1), GameEngine.SIDE_SELF)
		# 手牌里找一张**目标型技能**来拖（攻击 8002，初始卡组 ×5，稳在手里）。
		var idx := -1
		if "--dragkind" in _demo_args and "effect" in _demo_args:
			# 效果卡（`is_effect()`）：投放区是**左栏整条**，不是效果区那一小块。
			var eff := repo.get_card(9002)   # 迅捷，2 费效果卡
			if eff == null:
				return
			engine.state.hand[0] = eff
			idx = 0
		elif "--dragkind" in _demo_args and "place" in _demo_args:
			# R286 出图：拖**工事**（木栅栏 8001）→ 放置高亮应只有自己半场（下 3 行），
			# R285 曾放宽成「除对方后排全图」。`--dragkind place`。
			var pl := repo.get_card(8001)
			if pl == null:
				return
			engine.state.hand[0] = pl
			idx = 0
		else:
			for i in engine.state.hand.size():
				if engine.state.hand[i].id == 8002:   # 攻击：target_mode=unit，初始卡组 ×5
					idx = i
					break
		if idx < 0:
			return
		_start_drag(idx, _cell_center(Vector2i(3, 0)))
		queue_redraw()
		return
	# 已经在拖了 → 每帧把光标钉回目标点（截图窗口打开时系统鼠标会往别处跑）。
	var p := _demo_drag_pos()
	if p != Vector2.ZERO:
		_drag_pos = p
	queue_redraw()


func _demo_spell_select() -> void:
	## R393 演示（**只服务出图**）：把「点手卡 → 进选目标」这一步钉在屏幕上。
	## 用法：`scenes/battle.tscn -- --screenshot --spellsel --shotframe 120`
	## 验的是：**每个可打单位格上都报最终伤害**（以前只有鼠标停在哪一格才报一次，
	## 触摸屏根本没有 hover）。摆位与 `_demo_aoe_drag` 同一套靶子。
	if engine == null or spell_pending >= 0:
		return
	var want := 8002
	for i in _demo_args.size():
		# ⚠️ 必须判「下一个不是 --xxx」：不然 `--spellsel --shotframe 320` 会拿
		# "--shotframe" 去 int() → 0 → 找不到卡，演示静默不跑。
		if _demo_args[i] == "--spellsel" and i + 1 < _demo_args.size() \
				and not str(_demo_args[i + 1]).begins_with("--"):
			want = int(_demo_args[i + 1])
	# ⚠️ 卡名字段叫 `card_name`（不是 `name`）—— 写 `c.name` 会报
	# 「Invalid access to property 'name' on RefCounted (CardData)」。
	var c: CardData = repo.get_card(want)
	if c == null:
		return
	if not engine.state.board.has(Vector2i(2, 1)):
		engine.state.place(repo.get_card(1053), Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
	if not engine.state.board.has(Vector2i(2, 2)):
		engine.state.place(repo.get_card(1053), Vector2i(2, 2), GameEngine.SIDE_OPPONENT)
	if engine.state.hand.is_empty():
		engine.state.hand.append(CardData.from_dict(c.to_dict()))
	else:
		engine.state.hand[0] = CardData.from_dict(c.to_dict())
	_banner = {}
	engine.state.energy = 99
	var targets := _spell_target_cells(engine.state.hand[0])
	if targets.is_empty():
		return
	spell_pending = 0
	spell_targets = targets
	status_text = "演示：%s 选目标 —— 可打单位上都该有 -N" % c.card_name
	# 出图时把「每格报多少」打到控制台：截图看不清字号时，用它核对数字对不对
	for t: Vector2i in targets:
		if engine.state.unit_at(t) != null:
			print("  [spellsel] 格 %s → %s" % [str(t),
					str(engine.preview_spell_damage(engine.state.hand[0], t))])
	queue_redraw()


func _demo_aoe_drag() -> void:
	## R242 演示（**只服务出图**，不进任何正式流程）：把一张 AOE / 条件加成技能拖住并钉在指定格。
	## 用法：`battle.tscn -- --screenshot --aoe 9007 --aoepos x,y --shotframe 90`
	##   `--aoe <id>`   拖哪张卡（9007 火球 / 9084 火墙 / 9090 偷袭）
	##   `--aoepos x,y` / `--aoecell 行,列` 光标钉在哪（不给 = 第一个合法目标格）
	## 摆位只做一次：我方两个树人（4,0 / 4,2）+ 敌方一个满血骷髅（2,1），于是
	##   * 火球砸 (4,1) → 同时演「波及自己人 ×2」与「会伤到自己 HP」；
	##   * 火墙选第 4 行 → 演「我方单位在这行，走过去会被烧」；
	##   * 偷袭打 (2,1) 的满血敌人 → 演金色双环「满血：6 → 12」。
	if engine == null:
		return
	if _drag_idx < 0:
		var want := GameEngine.FIREBALL_ID
		for i in _demo_args.size():
			if _demo_args[i] == "--aoe" and i + 1 < _demo_args.size():
				want = int(_demo_args[i + 1])
		var c := repo.get_card(want)
		if c == null:
			return
		if not engine.state.board.has(Vector2i(4, 0)):
			engine.state.place(repo.get_card(8003), Vector2i(4, 0), GameEngine.SIDE_SELF)
		if not engine.state.board.has(Vector2i(4, 2)):
			engine.state.place(repo.get_card(8003), Vector2i(4, 2), GameEngine.SIDE_SELF)
		if not engine.state.board.has(Vector2i(2, 1)):
			engine.state.place(repo.get_card(1053), Vector2i(2, 1), GameEngine.SIDE_OPPONENT)
		# 手牌此刻可能还没抽上来（开局前几帧是空数组）→ 空了就先 append。
		# 走 from_dict 复制：`get_card()` 的静态类型是 RefCounted，直接塞进
		# `Array[CardData]` 会被运行时拒（实见 Invalid assignment）。
		var hc := CardData.from_dict(c.to_dict())
		if engine.state.hand.is_empty():
			engine.state.hand.append(hc)
		else:
			engine.state.hand[0] = hc
		_banner = {}    # 只截图：回合横幅会压在 AOE 范围顶部
		engine.state.energy = 99        # 出图不该卡在「费用不足」
		_start_drag(0, _cell_center(Vector2i(4, 0)))
		queue_redraw()
		return
	var p := _demo_aoe_pos()
	if p != Vector2.ZERO:
		_drag_pos = p
	queue_redraw()


func _demo_aoe_pos() -> Vector2:
	## `--aoepos x,y`（像素）或 `--aoecell 行,列`（格子）指定的光标；
	## 都不给 = 第一个合法目标格的中心。出图用手算像素容易偏，优先用 --aoecell。
	for i in _demo_args.size():
		if _demo_args[i] == "--aoecell" and i + 1 < _demo_args.size():
			var rc := str(_demo_args[i + 1]).split(",")
			if rc.size() == 2:
				return _cell_center(Vector2i(int(rc[0]), int(rc[1])))
	for i in _demo_args.size():
		if _demo_args[i] == "--aoepos" and i + 1 < _demo_args.size():
			var parts := str(_demo_args[i + 1]).split(",")
			if parts.size() == 2:
				return Vector2(float(parts[0]), float(parts[1]))
	if not _drag_spell_cells.is_empty():
		return _cell_center(_drag_spell_cells[0])
	return Vector2.ZERO


func _demo_drag_pos() -> Vector2:
	## `--dragpos x,y` 指定的光标；不给则取「第一个合法目标格的中心」（落在区域内）。
	for i in _demo_args.size():
		if _demo_args[i] == "--dragpos" and i + 1 < _demo_args.size():
			var parts := str(_demo_args[i + 1]).split(",")
			if parts.size() == 2:
				return Vector2(float(parts[0]), float(parts[1]))
	if _drag_to_effects:
		var ez := _effect_drop_rect()
		return ez.position + ez.size / 2.0
	if not _drag_spell_cells.is_empty():
		return _cell_center(_drag_spell_cells[0])
	return Vector2.ZERO


func _demo_grid_drag() -> void:
	## R136 演示：合成一串「按住棋盘 → 往下拖 60px → 松手」的输入事件，
	## **直接喂给 `_gui_input`** 走完整的上膛 / 阈值 / 滚动 / 松手流程，
	## 用来验证左键拖动真的在滚棋盘。配合 `-- --screenshot --shotframe 80`：
	## 巡场动画会在按下那一刻被打断（或已播完，终点 = 我方半场 = max），随后拖动把它
	## 推到别处 —— 巡场自己只会停在两端（max 我方 / min 敌方），中间值只能是拖出来的。
	## ⚠️ 只服务出图，不进任何正式流程。
	if _demo_frame == 40:
		_feed_mouse_btn(MOUSE_BUTTON_LEFT, true, Vector2(GRID_X + 60, GRID_Y + 300))
	elif _demo_frame > 40 and _demo_frame <= 50:
		_feed_mouse_motion(Vector2(GRID_X + 60, GRID_Y + 300 + (_demo_frame - 40) * 6.0))
	elif _demo_frame == 51:
		_feed_mouse_btn(MOUSE_BUTTON_LEFT, false, Vector2(GRID_X + 60, GRID_Y + 360))
		_say("演示：左键在棋盘上拖动 60px → 滚动了 %d px" % int(_grid_scroll))


func _feed_mouse_btn(btn: MouseButton, pressed: bool, pos: Vector2) -> void:
	## 合成鼠标按键事件（局部坐标 = 设计坐标）直接喂给 _gui_input（出图演示用）。
	var ev := InputEventMouseButton.new()
	ev.button_index = btn
	ev.pressed = pressed
	ev.position = pos
	_gui_input(ev)
	queue_redraw()


func _feed_mouse_motion(pos: Vector2) -> void:
	## 合成鼠标移动事件（同上）。
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	_gui_input(ev)
	queue_redraw()


func _load_entry_level() -> void:
	## 进入战斗场景时的**首次开局**（原来叫 _restart，是「重开一局」按钮的处理函数；
	## R64 那个按钮没做用已删除，这里只保留开局装载的职责，名字改成不含「重开」）。
	if RunState.run_active:
		# 地图流程：进战斗前由 map_scene 设置 pending_level
		if not RunState.pending_level.is_empty():
			var lvl := RunState.pending_level
			RunState.pending_level = {}
			load_level(lvl)
		else:
			load_level(GameLevels.builtin_levels()[0])
		return
	load_level(GameLevels.builtin_levels()[0])  # 默认：怪物遭遇战


# ------------------------------------------------------------ 联机模式

func _setup_net() -> void:
	## 联机开局（对应 Python 版 NetFieldWindow）：双方各跑一份镜像引擎，
	## 我方动作发出去、对方动作收进来按 450ms 间隔回放。
	_net_mode = true
	var deck: Array[CardData] = repo.starter_deck()
	# R312（种子审计）：**洗牌种子必须可复现**。这里原来不传 rng → `FieldState` 退回
	# 「全局随机洗牌」，两台机器会各自洗出不同顺序，镜像引擎从第一回合就对不上。
	# 现在用**卡组内容哈希**当种子：双方用同一套卡组时必然同一顺序（默认新手卡组即如此）。
	var net_rng := RandomNumberGenerator.new()
	var net_h := 2166136261
	for nc: CardData in deck:
		net_h = ((net_h ^ nc.id) * 16777619) & 0x7FFFFFFF
	net_rng.seed = net_h
	var state := FieldState.new(deck, 20, 20, -1, "联机对战", true, net_rng)
	engine = GameEngine.new(state)
	engine.ai_enabled = false
	engine.action.connect(_on_engine_action)
	engine.start_game(5, NetSession.opp_deck_size, NetSession.i_start)
	_clear_selection()
	_slides.clear()
	_attacks.clear()
	_delayed.clear()
	_ghosts.clear()
	_dying.clear()
	_floaters.clear()
	_flashes.clear()
	_bursts.clear()
	_trap_fx.clear()
	_battle_fx.clear()
	_pending_armor.clear()
	_hp_pending.clear()
	_hp_seen.clear()
	_pierce_lines.clear()
	_hp_surge.clear()
	_shake_until = 0
	_hover_card = null
	_hover_pl = null
	_cur_level = {}
	_tutorial = []
	tutorial_step = 0
	_tutorial_finished = true
	_tut_update_bar()
	_over_panel.visible = false
	if _win_panel != null:
		_win_panel.visible = false
	_over_shown = false
	_lose_recorded = false
	_summary_fail = false
	_lose_elapsed = 0
	_confetti.clear()
	status_text = "联机对局 vs %s —— %s" % [NetSession.opp_name,
			"你先手，请行动" if NetSession.i_start else "等待对方行动…"]
	if NetSession.i_start:
		_show_banner(GameI18n.ui("battle", "BATTLE_TURN_SELF", "我方回合 · 第 %d 回合") % 1)
	else:
		_show_banner("%s 行动中" % NetSession.opp_name, Color("8a2b2b"))
	queue_redraw()


func _net_locked() -> bool:
	## 联机时锁操作：对方回合 / 回放中。
	return _net_mode and (engine.current_side != GameEngine.SIDE_SELF or _net_replaying)


func _net_send(msg: Dictionary) -> void:
	## 发消息给对方（非联机模式是空操作）；失败按断线处理。
	if not _net_mode:
		return
	var link = NetSession.link
	if link == null or not link.send(msg):
		_net_disconnect()


func _net_poll(delta: float) -> void:
	## 每帧：收信 → 回放队列逐条出（间隔 NET_GAP）。
	var link = NetSession.link
	if link != null:
		link.poll()
		if link.drain_into(_net_queue):
			_net_disconnect()
			return
	if _net_replaying:
		_net_wait -= delta
		if _net_wait <= 0.0:
			_net_replaying = false
	if engine.over or _net_replaying or _net_queue.is_empty():
		return
	var msg: Dictionary = _net_queue.pop_front()
	_clear_selection()
	_apply_net_msg(msg)
	_net_replaying = true
	_net_wait = Net.NET_GAP_MS / 1000.0
	queue_redraw()


func _apply_net_msg(msg: Dictionary) -> void:
	## 对方一条消息在本机引擎上重放（镜像引擎，动作信号自动带动画/音效）。
	var t := str(msg.get("type"))
	if t == "bye":
		NetSession.opp_left = true
		return
	if engine.over or t != "action":
		return
	var args: Array = msg.get("args", []) if msg.has("args") else []
	match str(msg.get("act")):
		"play":
			engine.remote_play(CardData.from_dict(msg["card"]), _net_vec(msg["cell"]))
		"spell":
			engine.remote_spell(CardData.from_dict(msg["card"]),
					_net_cell_or_null(msg.get("target")))
		"move":
			engine.move(_net_vec(args[0]), _net_vec(args[1]), GameEngine.SIDE_OPPONENT)
		"attack":
			engine.attack(_net_vec(args[0]), _net_vec(args[1]), GameEngine.SIDE_OPPONENT)
		"hp":
			engine.attack_hp(_net_vec(args[0]), _net_vec(args[1]), GameEngine.SIDE_OPPONENT)
		"pass":
			# 对方移动后放弃攻击 → 镜像横置
			engine.pass_attack(_net_vec(args[0]), GameEngine.SIDE_OPPONENT)
		"activate":
			# 对方主动发动（熊 8004「回春」）
			engine.activate(_net_vec(args[0]), GameEngine.SIDE_OPPONENT)
		"curse":
			# R223：对方打出诅咒（无效果）—— 镜像侧扣费用、手牌数 -1、记一次出牌
			engine.remote_curse(CardData.from_dict(msg["card"]))


func _net_vec(a: Array) -> Vector2i:
	return Vector2i(int(a[0]), int(a[1]))


func _net_cell_or_null(v) -> Variant:
	if v is Array and v.size() == 2:
		return _net_vec(v)
	return null


func _net_disconnect() -> void:
	## 对方断线 / 离开：提示后 2 秒回标题。
	if NetSession.opp_left:
		return
	status_text = "对方已离开对局或连接断开"
	NetSession.opp_left = true
	NetSession.clear()   # 关闭连接
	queue_redraw()
	var t := Timer.new()
	t.wait_time = 2.0
	t.one_shot = true
	t.timeout.connect(func(): SceneFx.goto("res://scenes/title.tscn"))
	add_child(t)
	t.start()


func _refresh_flee_btn() -> void:
	## R341 洞窟绳（6048）：按钮显隐 = `RunState.can_use_cave_rope()` 那一处判据。
	## ⚠️ `engine` 可能还没建（`load_level` 之前）→ 直接藏起来，别访问 null。
	if engine == null:
		flee_btn.visible = false
		return
	flee_btn.visible = RunState.run_active \
			and RunState.can_use_cave_rope(engine.battle_kind)

func _on_flee() -> void:
	## R341 洞窟绳：**逃跑 = 放弃本场**。
	##   * 不拿任何奖励（金币 / 道具 / 卡牌全不发），也不记胜场；
	##   * 体力在**进房间时**已经照常扣掉了，这里不再补扣；
	##   * 当前生命原样带回（逃跑不是「重置」）；
	##   * 道具用掉即消失（一次性），并且清掉续档检查点 —— 逃跑的这场不该还能「继续游戏」。
	if engine == null or not RunState.run_active or _over_shown:
		return
	if not RunState.can_use_cave_rope(engine.battle_kind):
		return
	# R367：用掉 = **灰在道具栏里**（不凭空消失），引擎侧同步摘掉。
	if not RunState.spend_relic(RunState.CAVE_ROPE_RELIC_ID):
		return
	engine.self_relics = RunState.active_relics()
	RunState.cave_rope_refund()   # R772：逃跑退还进房扣掉的 1 块巧克力（第三层不返还）
	_ai_timer.stop()
	_foe_phase = false
	_clear_battle_checkpoint()
	# 叠加态的鸭（6013）：逃跑同样算「这一场已经把复活概率用掉了」——
	# ⚠️ 旧写法只在结算面板那条路径写回，逃跑后存档里还是 100%，
	#    玩家每场都能满概率复活（本场掉到 75% 也不落盘）。
	RunState.duck_revive_chance = engine.duck_revive_chance
	RunState.hp = maxi(0, engine.state.hp_self)
	RunState.max_hp = maxi(RunState.max_hp, engine.state.max_hp_self)
	# R757 遥测：逃跑同样是一场战斗的结局。不记的话，这场会从统计里彻底消失 ——
	# 「打不过就跑」的敌人会被算成「从没遇上」，胜率虚高。
	Telemetry.note_battle_end(false, {
		"turns": engine.turn_number,
		"hp1": maxi(0, engine.state.hp_self),
		"dmg_in": engine.state.self_hp_damage_taken,
		"out": "flee",
	})
	RunState.complete_current()
	SceneFx.goto("res://scenes/map.tscn")


func _on_back_to_title() -> void:
	_ai_timer.stop()
	_foe_phase = false
	if RunState.run_active:
		# R367：结算面板还没弹就先跳走（死亡演出期间点「返回标题」）—— 这一局已经
		# 定了输，先补一条记录再走；否则盘上只剩一个 pending，下次启动被补成「中断」。
		if engine != null and engine.over and engine.result != "胜利":
			_record_defeat()
		# R167：回标题**不再放弃本局** —— 只复位内存状态，续档保留，
		# 标题页「继续游戏」可以从上一次地图检查点接着打。
		# R640：但**已经收尾的一局**（通关 / 失败已定）回标题不是「先离开一下」，
		# 而是真的结束：`end_run(false)` 会把 `run_finished` 抹掉、留一局通关了还说
		# 「在打」的内存残局，紧接着任何一次检查点都会把它原样写回盘上 ——
		# 用户报的「通关后又能继续、又去打已经打过的母舰空袭」就是这么复活的。
		# 判据只看 `run_finished`（结算流程早就算过了），这里不重算输赢。
		RunState.end_run() if RunState.run_finished else RunState.end_run(false)
	if _net_mode:
		_net_send({"type": "bye"})
	NetSession.clear()
	SceneFx.goto("res://scenes/title.tscn")


func _refresh_bg_texture() -> void:
	## 战斗背景（R133）：**每关独立可替换** —— 三级取图见 `UiAssets.battle_bg_name()`。
	## 关卡换一次就重取一次，所以「同一场景里换关」也会跟着换背景。
	## ⚠️ 必须在 `_cur_level = lvl` **之后**调：先知道是哪一关，才知道取哪张图。
	_bg_tex = UiAssets.battle_bg(GameLevels.bg_key(_cur_level),
			GameLevels.layer_of(_cur_level))


func _load_debug_deck(path: String) -> void:
	## 调试专用（`--deckjson <path>`）：读一份 {deck:[卡id], relics:[道具id], hp, max_hp}
	## 快照塞进 RunState，让人类用**和 AI 训练时完全相同**的牌 / 遗物 / 血量打同一关。
	## 用途 = 人机对照：同一题面人打一把，判断卡点出在「卡组构筑」还是「打法」。
	## 只改内存静态量；不动 run_active（false 才不会写开战存档快照）。
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_warning("--deckjson 打不开：%s" % path)
		return
	var d: Variant = JSON.parse_string(f.get_as_text())
	if not (d is Dictionary):
		push_warning("--deckjson 解析失败（要 JSON 对象）：%s" % path)
		return
	var obj: Dictionary = d
	_dbg_deck_ids.clear()
	for v: Variant in obj.get("deck", []):
		_dbg_deck_ids.append(int(v))
	RunState.hp = int(obj.get("hp", RunState.hp))
	RunState.max_hp = int(obj.get("max_hp", RunState.max_hp))
	var rel: Array[int] = []
	for v: Variant in obj.get("relics", []):
		rel.append(int(v))
	RunState.relics = rel
	RunState.run_active = false
	print("[deckjson] 牌 %d 张 / 遗物 %d 件 / hp %d/%d" % [
		_dbg_deck_ids.size(), rel.size(), RunState.hp, RunState.max_hp])


func load_level(lvl: Dictionary) -> void:
	## 按关卡配置开局（对应 Python 版 Level.build_engine）。
	repo = CardRepo.load_json()
	# 肉鸽 run：用当前卡组（初始 + 奖励卡）；单关/演示模式用关卡默认卡组
	var deck: Array[CardData]
	if not _dbg_deck_ids.is_empty():
		# 调试卡组（`--deckjson`）：逐张取卡库共享实例，缺定义的 id 跳过（同 build_deck 口径）。
		for _dbcid: int in _dbg_deck_ids:
			var _dbcard := repo.get_card(_dbcid)
			if _dbcard != null:
				deck.append(_dbcard)
	else:
		deck = RunState.build_deck(repo) \
				if RunState.run_active and not RunState.deck_ids.is_empty() \
				else GameLevels.deck_for(str(lvl["deck_key"]), repo)
	# 玩家生命来自肉鸽 run 状态（最大/当前，跨战斗保留）；关卡里的 player_hp 仅作兜底
	var p_hp: int = RunState.hp if RunState.hp > 0 else int(lvl["player_hp"])
	# R871：战斗种子来自**战斗链**（`RunState.next_battle_seed()`），不再从 `run_rng` 摘一颗。
	# 旧写法两个方向都在互相污染：开几场战斗会改之后地图 / 掉落的随机；地图上多抽一次
	# （买件东西、水晶骰子重摇）会改这场战斗的技能序列。现在两条链各自从 `run_seed` 派生 ——
	# 同一条种子仍逐场可复现，但谁抽多少颗都不影响对方。
	_run_deck_cache.clear()
	_standalone_deck.clear()
	if not RunState.run_active:
		_standalone_deck.assign(deck)
	var battle_seed: int = RunState.next_battle_seed() if RunState.run_active else 0
	var brng := RandomNumberGenerator.new()
	brng.seed = battle_seed
	var state := FieldState.new(
			deck, p_hp, GameLevels.enemy_hp_of(lvl),
			int(lvl["turn_limit"]), str(lvl["name"]), bool(lvl["shuffle"]), brng)
	state.max_hp_self = RunState.max_hp   # 上限独立于当前值（休息事件可回复）
	engine = GameEngine.new(state)
	if not RunState.run_active:
		engine.standalone_deck_size = _standalone_deck.size()
	# R360：单机战斗开启「死亡效果延迟结算」—— 死亡要等那张卡的击破演出到点才跑
	# （否则辅助刃先回手、场上那张卡还站着）。联机镜像模式**不开**：见引擎侧注释。
	engine.defer_death_effects = true
	engine.defer_primal_effects = true
	if RunState.run_active:
		engine.rng.seed = battle_seed   # 战斗内全部随机（含 AI）可复现
	engine.ai_enabled = bool(lvl["enemy_ai"])
	# R367：给引擎的是**排除已耗尽**的那份 —— 灰掉的盆 / 绳子在引擎眼里不该还算持有。
	engine.self_relics = RunState.active_relics()
	# R245：战斗类型只在这里判一次（勇气徽章等「按战斗类型生效」的道具读引擎这个字段）。
	# 用**关卡 tier** 而不是 pending_node 的 type：演示参数 / 单关入口也走同一条路，
	# 不会出现「地图说是精英、结算按普通」这种两处判据分叉。
	var _tier_for_kind := int(lvl.get("tier", -1))
	engine.battle_kind = "boss" if _tier_for_kind == GameLevels.TIER_BOSS \
			else ("elite" if _tier_for_kind >= GameLevels.TIER_ELITE_EASY else "battle")
	# R356：第三层 Boss 关（启示者）的两条特殊规则 —— 必须在摆单位 / 启用效果卡之前写入：
	# `enemy_hp_infinite` 决定「敌方 HP 归零」这条胜利条件失效、界面显示 ∞；
	# `win_on_boss` 决定唯一的胜利条件是击破本体（三阶段打完场上还剩一堆量产型）。
	engine.enemy_hp_infinite = bool(lvl.get("enemy_hp_infinite", false))
	engine.win_on_boss = int(lvl.get("win_on_boss", 0))
	# R311 水晶骰子：本场是不是从「?」房进来的？判据用地图节点的 `hidden` ——
	# 那是**房间生来就有的性质**（揭晓后 `revealed` 变 true，`hidden` 不变），
	# 所以「走进 ? 房、看到是精英、开打」这一路仍然算「? 房的战斗」。
	# ⚠️ 不用 `display_type()`：它按 revealed 判，开打那一刻已经揭晓了。
	engine.dice_battle = RunState.run_active \
			and bool(RunState.pending_node.get("hidden", false))
	# R311 不锈钢盆：剩余点数跨战斗累计（存在局状态里），由引擎在承伤时递减。
	engine.basin_charge = RunState.basin_charge
	# R77：鸭语耳环（6015）改成**逐张**自动出牌 —— 由 _tick_earring_autoplay 每帧推进一步，
	# 这样每张牌的抽牌 / 出牌 / 落位动画都能看清。
	engine.autoplay_stepwise = true
	# R869：失控要塞（9161）随机释放技能改成「逐张立卡」——但**不动引擎**：引擎仍同步放完，
	# 界面把这一段事件缓冲起来按「立卡 → 效果」重新排播（见 _on_engine_action / _tick_fort_show）。
	# 这样随机序列与回放一字未变，联机镜像也不受影响。
	engine.duck_revive_chance = RunState.duck_revive_chance   # 叠加态的鸭：复活概率跨战斗保留
	engine.action.connect(_on_engine_action)
	for e: Array in lvl["enemy_units"]:
		var card := CardData.new()
		var from_repo := repo.get_card(int(e[0]))
		if from_repo != null:
			card = from_repo  # 卡牌库里有定义（如鸭子骑士）：直接用，保证数据同源
		else:
			card.id = int(e[0])
			card.card_name = str(e[1])
			card.kind = "盟友"
			card.cost = 1
			card.power = int(e[2])
			card.health = int(e[3])
			# R366：元组第 4 项写的是**加成后的实际程**，所以这里要先减回卡库基础值 ——
			# 加成统一由下面的 `with_unit_override` 套一次，不然这条兜底路会双计。
			card.attack_range = int(e[4]) - GameLevels.unit_range_bonus(e)
			card.move_speed = int(e[5])
		# R366：编成元组第 8 项可以**单独**给这只单位加成（百臂工场两座塔程 +1）。
		# 卡库命中时 `card` 是原卡，就地改 = 改全局 → `with_unit_override` 返回副本。
		card = GameLevels.with_unit_override(card, e)
		# R223 难度 3 / 6：敌方开场缩放（生命 +10% / 攻击 +1）。scaled_enemy_card
		# 内部按需返回**副本**、否则原样返回 —— 绝不改卡库原卡（卡库与关卡编成同源）。
		# 与下面的 configure_growth（atk_growth 独立叠加）互不相干。
		card = RunState.scaled_enemy_card(card)
		engine.state.place(card, e[6], GameEngine.SIDE_OPPONENT)
	# 太阳熔炉（R135）：双动光环的来源是**场上的单位**（赫利俄斯），而 `enemy_units`
	# 的摆放顺序不保证「光环源先上场」→ 摆完统一补一次（与 `enable_enemy_effects`
	# 里那句同理，只是那次是因为效果卡在单位之后才启用）。
	engine.state.apply_extra_actions(GameEngine.SIDE_OPPONENT)
	# 关卡成长曲线（二层「低开高走」）：开局削攻击力、之后随回合回升。
	# 必须在敌方单位摆好之后调用（它要按每张卡的基础攻击力算开局修正）。
	engine.configure_growth(lvl.get("enemy_growth", {}))
	# 关卡有敌方单位 → 消灭所有敌方场上单位即获胜（不依赖打空敌方 HP）
	engine.state.clear_win = not (lvl["enemy_units"] as Array).is_empty()
	# 敌方效果卡：开局即启用（进入敌方效果区，持续生效）
	var enemy_effect_cards: Array[CardData] = []
	for eid in lvl.get("enemy_effects", []):
		var ecard := repo.get_card(int(eid))
		if ecard != null:
			enemy_effect_cards.append(ecard)
	engine.enable_enemy_effects(enemy_effect_cards)
	# 先清掉上一局的显示残留（start_game 会掷出第 1 回合的鸭之低语，
	# 它的飘字/状态必须在 clear 之前进入 —— 否则会被下面这批 clear 抹掉）
	_whisper_txt = ""
	_floaters.clear()
	# 第二层起始道具的开场结算（冰淇淋与汽水 -3 生命）：
	# 必须在 start_game 之前 —— 这样开局血量与场上单位的初始状态就是结算后的。
	engine.apply_battle_start_relics(repo)
	engine.start_game(int(lvl["starting_hand"]))
	_clear_selection()
	_slides.clear()
	_attacks.clear()
	_delayed.clear()
	_ghosts.clear()
	_dying.clear()
	# 注意：_floaters 不在这里 clear —— start_game 掷出的第 1 回合
	# 鸭之低语飘字需要在开场后正常展示（clear 已提前到 start_game 之前）。
	_flashes.clear()
	_bursts.clear()
	_trap_fx.clear()
	_battle_fx.clear()
	_pending_armor.clear()
	_hp_pending.clear()
	_hp_seen.clear()
	_pierce_lines.clear()
	_hp_surge.clear()
	_shake_until = 0
	_hero_pick_idx = -1          # 换关/重开：待付代价的面板一并收掉
	if _pick != null:
		_pick.close()
	_hover_card = null
	_hover_pl = null
	_cur_level = lvl
	# R757 遥测：**战斗开局快照**（发布版才写）。层号只有 run 里才有意义，
	# 单关演示给 0 —— 分析时按 layer 分层比较，演示局不会混进正式数据里。
	Telemetry.note_battle_start(lvl, p_hp, RunState.max_hp, deck.size(),
			RunState.current_layer if RunState.run_active else 0)
	_refresh_flee_btn()   # R341 洞窟绳：换关（含重开）后重新判一次能不能逃跑
	# R176：战斗 BGM 按关卡分级取（一般 Dramatic / 精英 EpicBattle / Boss Raid_FolkMetal）。
	# R364：启示者（key = boss_revelator）**按阶段**换曲（Soaring / Relentless / Havoc），
	# 开局要按「当前阶段」起 —— 续档/中断重进时可能已经在第 2、3 阶段，不能一律从第一首起。
	# 挂在这里而不是 _ready —— load_level 是「换关」的唯一入口，选关 / 换层都走到。
	Bgm.play_battle(int(lvl.get("tier", -1)), GameLevels.bg_key(lvl), _rev_bgm_phase(lvl))
	_refresh_bg_texture()
	_tutorial = lvl["tutorial"]
	tutorial_step = 0
	_tutorial_finished = _tutorial.is_empty()
	_tut_update_bar()
	_over_panel.visible = false
	if _win_panel != null:
		_win_panel.visible = false
	_over_shown = false
	_lose_recorded = false
	_summary_fail = false
	_lose_elapsed = 0
	_confetti.clear()
	var limit: int = int(lvl["turn_limit"])
	var shown_level := GameLevels.display_name(lvl)
	if limit > 0:
		status_text = "%s：%d 回合内把敌方 HP（%d）打到 0！" % [
				shown_level, limit, GameLevels.enemy_hp_of(lvl)]
	elif not _tutorial.is_empty():
		status_text = "%s：跟着顶部引导条一步步做。" % shown_level
	else:
		var tier_prefix := ""
		if lvl.has("tier"):
			tier_prefix = "【%s】" % GameLevels.tier_name(int(lvl["tier"]))
		status_text = GameI18n.ui("battle", "BATTLE_BATTLE_START", "%s%s 开始！") % [tier_prefix, shown_level]
	var intro := str(lvl.get("intro", ""))
	if intro != "":
		# 关卡开场台词（如「哈气骑士团」的「我要闹了」）：盖过回合横幅，停留更久
		_show_banner(intro, UiTheme.STAT_POWER, 2400)
	else:
		_show_banner(GameI18n.ui("battle", "BATTLE_TURN_SELF", "我方回合 · 第 %d 回合") % 1)
	# R136/R146：开场巡场 —— 停自己半场 → 推进到对方半场（放大）→ **拖回我方 + 还原大小**。
	_ee_popup = false   # R197：新一场战斗，开场弹窗重新计一次
	_ee_popup_at = 0    # R356：上一场排队中的「转阶段重弹」不许漏到这一场
	_ee_swap = {}       # R710：换卡演出同样不许漏场（新一场从旧槽位凭空飞出一张卡会读成 bug）
	# R357：转阶段特效 / 待换卡面同样不许漏场（新一场的启示者必须从第 1 张图开始）。
	_rev_fx = {}
	_rev_fx_phase = 0
	_rev_face_phase = 0
	if _grid_scrollable():
		_grid_scroll = _grid_scroll_max()
		_grid_zoom = 1.0
		_grid_intro_t = 0.0
	else:
		# R863/R872：整块战场一屏可容（CELL 88、可视窗 552）→ 不巡场、不滚动。但 `_grid_scroll` 必须
		# 钉在 `_grid_scroll_min()`（= −GRID_FRAME_BAND_T）：留在 0 的话外框上带会被
		# 画在 GRID_Y 之上、被遮罩裁掉，边框顶部就缺一条。min 与 max 此时相等，
		# 直接取 max 也行，这里写 min 是为了让「顶带贴住可视窗上沿」这层意图可读。
		_grid_scroll = _grid_scroll_min()
		_grid_intro_t = -1.0
		_grid_zoom = 1.0
	queue_redraw()


# ------------------------------------------------------------ 选中 / 高亮

func _clear_selection() -> void:
	# R118：选区被清掉 = 这一轮结束，上膛状态一并归位（否则下一次选中的单位会带着
	# 「再点一次就取消」的旧账）。
	_cancel_armed = false
	selection = null
	move_targets = []
	_act_sel_cell = Vector2i(-1, -1)   # R658：选区变了 → 「可发动」图标的弹入重新计
	attack_targets_arr = []
	hp_targets_arr = []
	spell_pending = -1
	spell_targets = []
	_infiltrate_src = Vector2i(-1, -1)
	# R102：「双向传送」的两段式状态同样在这里收掉 —— 右键取消 / 换牌 / 敌方回合都走它。
	_swap_src = Vector2i(-1, -1)
	# R90：「系统升级」的两段式状态也在这里收掉 —— 它不在棋盘选中体系里，
	# 但换关 / 敌方回合 / 选别的牌时都该自动取消（否则面板会一直挂着）。
	_sys_upgrade_idx = -1
	# R198：「回收」的两段式状态同理（右键取消 / 换牌 / 敌方回合都走这里）。
	_recycle_idx = -1
	# R202：「填充」的两段式状态也在这里收掉。
	_reload_idx = -1


func _select_board(cell: Vector2i) -> void:
	_cancel_armed = false   # R118：换了个选中目标 → 上膛重新计
	selection = ["board", cell]
	_act_sel_cell = Vector2i(-1, -1)   # R658：选区变了 → 「可发动」图标的弹入重新计
	var p := engine.state.unit_at(cell)
	if p != null and p.moved and not p.tapped:
		# R462（用户口径）：**移动之后只剩「攻击」和「结束这一轮」两条路**。
		# 以前多动单位会把绿格一直留着（点一下 = 消耗一次行动接着走）—— 玩家读成
		# 「必须马上再走一格」，而且那一走会把**本轮的这记攻击**悄悄作废，顺序全乱。
		# 现在要再走就先把这一轮结束，新一轮再走：一步一件事，账算得清。
		move_targets = []
		if p.acts_left > 1:
			status_text = ("%s：已移动。红色/深红=攻击；点其他地方 = 结束这一轮（还剩 %d 次行动）"
					% [p.card.card_name, p.acts_left])
		else:
			status_text = ("%s：已移动。点红色/深红目标攻击，点其他地方 = 放弃攻击（横置）"
					% p.card.card_name)
	else:
		move_targets = engine._reachable(cell, GameEngine.SIDE_SELF)
	attack_targets_arr = engine.legal_attack_targets(cell)
	# 主动发动（熊 8004「回春」）：可发动时把发动方式写进提示
	if p != null and engine.can_activate(cell, GameEngine.SIDE_SELF):
		status_text = ("%s：绿色=移动 红色=攻击 深红=打HP；再点它一次或按 F = 主动发动（回复 %d 生命，之后横置）"
				% [p.card.card_name, GameEngine.BEAR_HEAL])
	# 嘲讽：射程内有对方嘲讽单位 → 只能打它，不能直击 HP（隐藏深红 HP 格）
	if engine.taunt_in_range(cell, GameEngine.SIDE_SELF):
		hp_targets_arr = []
	else:
		hp_targets_arr = engine.hp_targets(cell)
	# R467 枭熊「跳跃」：绿格 = 落点（**含自己脚下那一格 = 原地起跳**）；
	# 红 / 深红恒空 —— 卡面程 0，它本来就不能进行常规攻击。
	if p != null and engine.is_leaper(p):
		status_text = ("%s：绿色 = 跳跃落点（点到它自己那格 = 原地起跳）；"
				+ "落地对四邻的敌方单位各造成 %d 伤害") % [p.card.card_name, p.effective_power()]


func _pass_moved_pending() -> int:
	## 选中的单位若已移动未攻击：任何非攻击操作 = 放弃攻击（结束这一轮）。
	## R462：返回这一轮结束之后还剩什么 —— 0 = 本来就没这回事 /
	##       1 = 就地横置（本回合到此为止）/ 2 = 多动单位，**新一轮立刻可动**。
	## 界面拿它决定提示语（「还能再行动一次」），引擎侧的规则一条都没多。
	if selection != null and selection[0] == "board":
		var src: Vector2i = selection[1]
		var p := engine.state.unit_at(src)
		if p != null and p.owner == GameEngine.SIDE_SELF and p.moved and not p.tapped:
			engine.pass_attack(src, GameEngine.SIDE_SELF)
			if _net_mode:
				_net_send({"type": "action", "act": "pass",
						"args": [[src.x, src.y]]})
			return 2 if not p.tapped else 1
	return 0


# ------------------------------------------------------------ 输入

func _death_wait() -> bool:
	## R360：还有死亡效果在等击破演出 → 这段时间不收操作、也不让 AI 推进。
	## 窗口很短（卡抹掉后 180ms）；判据只有引擎那一条队列，界面不自己算。
	return engine != null and (engine.has_pending_death_effects() or engine.has_pending_primal_effects() or not _primal_fx.is_empty())


func _curse_busy() -> bool:
	## R362：诅咒展示还在播（或队列里还有没播的）→ 这一小段不收操作。
	## 窗口 = 每张 CURSE_SHOW_MS + CURSE_FLY_MS（≈0.96s）；三只厄倪俄 ≈ 2.9s。
	## ⚠️ 纯界面状态，**不进引擎**：联机镜像两侧都跑同一份事件流，各自播各自的。
	## R869：这里一并把「失控要塞逐张立卡」算进来 —— 两者都是「有卡盖在屏幕中央」的状态，
	## 这一小段同样不能让玩家出牌 / 让 AI 推进（否则会在半空里改局面）。
	return not _curse_cur.is_empty() or not _curse_queue.is_empty() or _fort_busy()


func _fort_busy() -> bool:
	## R869：失控要塞立卡演出还在进行 —— 正在缓冲这一段事件，或排队里还有没播的组，
	## 或当前正有一张卡盖在屏幕中央。
	## ⚠️ 战斗一结束就不算 busy —— 否则最后一张技能打死 Boss 时会把操作锁挂住。
	if engine == null or engine.over:
		return false
	return _fort_buffering or not _fort_cur.is_empty() or not _fort_groups.is_empty()


func _fort_modal_open() -> bool:
	## R869 的**安全网**：失控要塞立卡期间如果有个「要玩家点的页面」盖在卡面上
	## （组合页 / 卡组选卡页 / 全屏选卡页），先按住立卡，别让卡被面板切一半。
	##
	## R870 之后正常情况下**永远不会命中**：引擎在 `_fort_play()` 收尾就调
	## `auto_resolve_choices()` 把这一张顺手拉出来的所有待选替玩家随机点完了，
	## 等界面这一帧读到状态时 pending 已经是空的、页面根本没机会打开。
	## 保留它是因为「漏一条 pending」的代价是立卡被面板盖住（可恢复）；
	## 而删掉它的好处只是省一次判断 —— 留作兜底更划算。
	## ⚠️ 只看**当前真的开着**的节点，不看引擎 pending —— 引擎侧的 pending 是
	##    「待办」，界面可能还没把它画出来，按它判会误暂停一帧。
	if _assemble_overlay != null and _assemble_overlay.visible:
		return true
	if _pick != null and (_pick.is_picking() or _pick.is_view()):
		return true
	return false


func _gui_input(event: InputEvent) -> void:
	# R667：安卓触摸松手的兜底结算。ScreenTouch 比 emulate_mouse_from_touch 合成的
	# MouseButton 更早到，且这条不能受下面「战斗结束 / 演出中」的 early return 影响 ——
	# 否则手指抬起时拖拽状态会永远挂在屏幕上。只认主触点 index 0，多指不误触发；
	# 随后到达的合成松手只会空转（_trap_drag_slot 已清空），不会重复放置。
	if event is InputEventScreenTouch:
		var st0 := event as InputEventScreenTouch
		if not st0.pressed and st0.index == 0 and _trap_drag_slot >= 0:
			_finish_trap_drag(st0.position)
			queue_redraw()
	if engine == null or engine.over or _net_locked() or _death_wait() or _curse_busy():
		return
	# R136：巡场动画播放中，玩家一按鼠标就停（动画只是提示，绝不吞操作）。
	if event is InputEventMouseButton and event.pressed and _grid_intro_t >= 0.0:
		_grid_intro_stop()
	# R186：触屏长按 = 右键。emulate_mouse_from_touch 会把同一次触摸再发一遍左键事件，
	# 那条路径照旧走（点选 / 拖牌）；这里只额外计时，到时在 _process 里转成右键。
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			_lp_active = true
			_lp_fired = false
			_lp_pos = st.position
			_lp_t0 = _now()
		else:
			_lp_active = false
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if _lp_active and sd.position.distance_to(_lp_pos) > LP_SLOP:
			_lp_active = false   # 位移超阈值 = 拖拽，不是长按
		# R667：原生触摸拖动也喂给陷阱拖放 —— 不再只依赖 emulate_mouse_from_touch。
		# 模拟开启时同一次位移还会来一条 MouseMotion，那条只会重复赋值，无副作用。
		if sd.index == 0 and _trap_press_slot >= 0 and _trap_drag_slot < 0 and sd.position.distance_to(_trap_press_pos) > DRAG_THRESHOLD:
			_start_trap_drag(_trap_press_slot, sd.position)
		if sd.index == 0 and _trap_drag_slot >= 0:
			_trap_drag_pos = sd.position
			queue_redraw()
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			# R663：陷阱槽优先于手牌/棋盘 —— 槽是自绘的，点它不该走进 _on_left_click
			# （那会顺手把当前选中清掉）。记下按下槽，等松手 / 拖过阈值再分派。
			var ts := _trap_slot_at(event.position)
			# R754：按钮栏（单击任意有货的槽弹出）优先级最高 —— 它画在槽外侧、压着棋盘，
			# 所以必须在「是不是点在槽里」之前判。
			if _tool_use_arm >= 0 and RunState.trap_at(_tool_use_arm) > 0 \
					and Time.get_ticks_msec() <= _tool_use_until:
				var bs := _tool_use_arm
				var lay := _tool_bar_layout(bs)
				var use_r: Rect2 = lay["use"]
				var drop_r: Rect2 = lay["drop"]
				if use_r.size.x > 0.5 and use_r.has_point(event.position):
					var tud: TrapData = TrapRepo.load_json().get_trap(RunState.trap_at(bs))
					_tool_use_arm = -1
					_tool_use_until = 0
					_trap_press_slot = -1
					_press_idx = -1
					_grid_drag_arm = false
					_grid_dragging = false
					_info_drag_arm = false
					_info_dragging = false
					if tud != null and tud.is_usable():
						_use_tool_slot(bs, tud)
					queue_redraw()
					return
				if drop_r.has_point(event.position):
					_trap_press_slot = -1
					_press_idx = -1
					_grid_drag_arm = false
					_grid_dragging = false
					_info_drag_arm = false
					_info_dragging = false
					_discard_tool_now(bs)
					_tool_use_arm = -1
					_tool_use_until = 0
					return
			# R695：槽角上的「×」优先 —— 它压在槽里，先判它才能点到丢弃。
			if ts >= 0 and _trap_discard_rect(ts).has_point(event.position) \
					and RunState.trap_at(ts) > 0:
				_try_discard_tool(ts)
				_tool_use_arm = -1          # R752：「要丢掉」与「要用掉」不能同时上膛
				_trap_press_slot = -1
				_press_idx = -1
				_grid_drag_arm = false
				_grid_dragging = false
				_info_drag_arm = false
				_info_dragging = false
				return
			# R752：使用型工具已上膛 → 这一下就是「确认使用」（双击的第二下 / 点「使用」）。
			# ⚠️ 必须排在「按在槽上」之前：否则第二下又只是重新上膛，永远用不出去。
			if ts >= 0 and _tool_use_arm == ts and RunState.trap_at(ts) > 0 \
					and Time.get_ticks_msec() <= _tool_use_until:
				var utd: TrapData = TrapRepo.load_json().get_trap(RunState.trap_at(ts))
				_tool_use_arm = -1
				_tool_use_until = 0
				_trap_press_slot = -1
				_trap_discard_arm = -1
				if utd != null and utd.is_usable():
					_use_tool_slot(ts, utd)
				_press_idx = -1
				_grid_drag_arm = false
				_grid_dragging = false
				_info_drag_arm = false
				_info_dragging = false
				queue_redraw()
				return
			_tool_use_arm = -1     # 点在别处 → 收起「使用」罩层
			_tool_use_until = 0
			if ts >= 0 and RunState.trap_at(ts) > 0:
				_trap_press_slot = ts
				_trap_press_pos = event.position
				_press_idx = -1
				_grid_drag_arm = false
				_grid_dragging = false
				_info_drag_arm = false
				_info_dragging = false
				queue_redraw()
				return
			_trap_press_slot = -1
			# 手牌按下：先不触发点击逻辑，等松手判定是点击还是拖拽
			_press_idx = _hand_index_at(event.position)
			_press_pos = event.position
			# R136：按下点落在棋盘**可视窗内**（且不是在手牌上）→ 先不立即结算点击，
			# 可能是想上下拖动棋盘；松手时没拖过阈值再补发这次点击。
			# ⚠️ R123 这里还要求「点在空格 / 无选中 / 未上膛」，而可视窗内几乎每一处
			# 都落在某一格上（_cell_at 恒不为 null）→ 左键拖动实际从未接上。
			_grid_drag_arm = _press_idx < 0 and _grid_scrollable() \
					and _cell_in_view(event.position)
			_grid_dragging = false
			_grid_drag_pos = event.position
			_info_drag_arm = false
			if _press_idx < 0 and not _grid_drag_arm:
				# R417：点在左栏明细区且内容可滚 → 先 arm 滚动拖拽；松手没拖动才当点击（钉提及）
				# R712：**不再要求 `_info_scroll_max_v > 0`** —— 那个值由上一帧的绘制算出，
				# 刚切到一张长卡的第一帧它还是旧卡的（甚至是 0），这时按住就滑不动，
				# 玩家读成「详情里的字拖不了」。arm 只是「可能想滑」的意图：真滚到头上
				# `clampf` 自然停住，多 arm 一次没有任何副作用。
				if _info_panel_rect().has_point(event.position):
					_info_drag_arm = true
					_info_drag_pos = event.position
				else:
					_on_left_click(event.position)
		else:
			# 松手：拖拽中 → 落点结算；否则按点击处理
			if _trap_drag_slot >= 0:
				_finish_trap_drag(event.position)
				_grid_drag_arm = false
				_grid_dragging = false
				_info_drag_arm = false
				_info_dragging = false
				_press_idx = -1
				queue_redraw()
				return
			elif _trap_press_slot >= 0:
				# 轻点 = 只读看说明（不消耗）；「用了就没」只发生在成功放置那一刻。
				# R690：使用型工具没有落点 → 轻点结算。R752 改成**两段式**：这一下只上膛
				# （槽上浮出「使用」罩层），再点一下同一格才真的结算 —— 消耗品被误触
				# 直接吃掉太贵，而弹模态确认框要两次点击、还挡住战场，同格点两下最省事。
				var tid := RunState.trap_at(_trap_press_slot)
				var td: TrapData = TrapRepo.load_json().get_trap(tid)
				# R754：**所有**工具点一下都弹按钮栏（不只使用型）——
				# 「丢弃」从此不需要去够右上角那个小 ×。
				if td != null:
					_tool_use_arm = _trap_press_slot
					_tool_use_until = Time.get_ticks_msec() + TOOL_USE_ARM_MS
					if td.is_usable():
						_say("「%s」：点「使用」或再点一下即使用 —— %s" % [td.trap_name, td.desc])
					else:
						_say("「%s」：%s" % [td.trap_name, td.desc])
				_trap_press_slot = -1
				_grid_drag_arm = false
				_grid_dragging = false
				_info_drag_arm = false
				_info_dragging = false
				_press_idx = -1
				queue_redraw()
				return
			elif _drag_idx >= 0:
				_finish_drag(event.position)
			elif _press_idx >= 0:
				# R724：把按下时命中的那张带过去 —— 松手前悬停若被清掉，重算会算不到
				# （命中区随抬手缩回），这一下就又漏给棋盘了。
				_on_left_click(event.position, _press_idx)
			elif _grid_drag_arm and not _grid_dragging:
				_on_left_click(event.position)   # 没拖动 → 还是原来那下点击
			elif _info_drag_arm and not _info_dragging:
				_on_left_click(event.position)   # 左栏轻点 = 钉提及（没拖动）
			_grid_drag_arm = false
			_grid_dragging = false
			_info_drag_arm = false
			_info_dragging = false
			_press_idx = -1
		queue_redraw()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE:
		# R123：中键按下 = 直接进入棋盘拖动（不用管点在空格还是单位上）
		_grid_drag_arm = event.pressed and _cell_in_view(event.position)
		_grid_dragging = false
		_grid_drag_pos = event.position
		queue_redraw()
	elif event is InputEventMouseButton and event.pressed \
			and (event.button_index == MOUSE_BUTTON_WHEEL_UP
					or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		# 地图总览（R128）：5×7 格子整屏装得下 → 不再滚动，滚轮在此吞掉
		if _map_visible:
			return
		# R155：区域浏览面板（卡组/消耗/效果区）开着 → 滚轮翻页
		# （弃牌区 R301 起走全屏浏览窗，滚轮由 PickOverlay 自己处理）
		if _effects_visible or _enemy_effects_visible \
				or _deck_visible or _run_deck_visible or _void_visible:
			if event.button_index == MOUSE_BUTTON_WHEEL_UP:
				_zone_page = maxi(0, _zone_page - 1)
			else:
				_zone_page += 1   # 上限在绘制处钳
			queue_redraw()
			return
		# 道具浏览面板：内容放不下时用滚轮翻动
		if _relics_visible:
			_relic_scroll += -34.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 34.0
			queue_redraw()
			return
		# R417：左栏明细内容超高 → 滚轮上下滚动（触屏无滚轮，靠拖拽）
		if _info_panel_rect().has_point(event.position) and _info_scroll_max_v > 0.0:
			_info_scroll = clampf(_info_scroll
					+ (-30.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP
							else 30.0), 0.0, _info_scroll_max_v)
			queue_redraw()
			return
		# R123：棋盘可视窗内容超高 → 滚轮上下滚动
		if _grid_scrollable() and _cell_in_view(event.position):
			_cam_cancel()   # R288：玩家要自己滚 → 交还镜头
			_grid_scroll = clampf(_grid_scroll
					+ (-GRID_SCROLL_STEP if event.button_index == MOUSE_BUTTON_WHEEL_UP
							else GRID_SCROLL_STEP), _grid_scroll_min(), _grid_scroll_max())
			queue_redraw()
	elif event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_RIGHT:
		_on_right_click()
		queue_redraw()
	elif event is InputEventMouseMotion and _relics_visible:
		# R405（用户口径「安卓端要看全遗物」）：道具浏览面板也要能**按住拖**。
		# 触屏没有滚轮，旧版这里只认 `MOUSE_BUTTON_WHEEL_*` → 底下那几件永远翻不到。
		# 放下层所有 motion 逻辑（棋盘拖动 / 手牌 drag）之前先吃掉 —— 面板是模态的。
		_relic_scroll = maxf(0.0, _relic_scroll + UiDrag.scroll_delta(event, 34.0))
		queue_redraw()
		return
	elif event is InputEventMouseMotion:
		# R663：陷阱拖动优先。拖过 DRAG_THRESHOLD 才进入拖放，轻点仍走「看说明」。
		if _trap_press_slot >= 0 and _trap_drag_slot < 0 and event.position.distance_to(_trap_press_pos) > DRAG_THRESHOLD:
			_start_trap_drag(_trap_press_slot, event.position)
		if _trap_drag_slot >= 0:
			_trap_drag_pos = event.position
			queue_redraw()
			return
		# R417：左栏明细滚动拖拽（鼠标拖 / 触屏拖通用 —— 触屏经 emulate_mouse_from_touch 走这条）。
		# 拖过阈值才进入滚动，轻点仍走 `_on_left_click`（钉提及）。
		if _info_drag_arm:
			if not _info_dragging and event.position.distance_to(_info_drag_pos) > DRAG_THRESHOLD:
				_info_dragging = true
			if _info_dragging:
				_info_scroll = clampf(_info_scroll - (event.position.y - _info_drag_pos.y),
						0.0, _info_scroll_max_v)
				_info_drag_pos = event.position
				queue_redraw()
				return
		# R123：棋盘拖动滚动（空格左键 / 中键，拖过阈值生效；向上拖 = 内容上移）
		if _grid_drag_arm and _drag_idx < 0:
			if not _grid_dragging and event.position.distance_to(_grid_drag_pos) > DRAG_THRESHOLD:
				_grid_dragging = true
			if _grid_dragging:
				_cam_cancel()   # R288：玩家拖棋盘 → 交还镜头
				_grid_scroll = clampf(
						_grid_scroll - (event.position.y - _grid_drag_pos.y),
						_grid_scroll_min(), _grid_scroll_max())
				_grid_drag_pos = event.position
				queue_redraw()
				return
		if _press_idx >= 0 and _drag_idx < 0 \
				and event.position.distance_to(_press_pos) > DRAG_THRESHOLD:
			_start_drag(_press_idx, event.position)
		if _drag_idx >= 0:
			_drag_pos = event.position
			queue_redraw()
		_on_hover(event.position)


func _hand_index_at(pos: Vector2) -> int:
	## 手牌会互相重叠 → 从**最上层**（画得最晚的那张）往前找。
	## R724：用**绘制几何**版 —— 点到的必须是眼睛看到的那张卡。
	for i in range(engine.state.hand.size() - 1, -1, -1):
		if _hand_hit_painted(i, pos):
			return i
	return -1


func _unhandled_key_input(event: InputEvent) -> void:
	## 键盘快捷键：Esc 主菜单（R148 改，原来是「取消选中」）/ E 结束回合 / M 地图 /
	## L 记录面板 / F 主动发动。
	if engine == null or not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	# 菜单开着时屏蔽其余快捷键。正常路径上 `paused` 已经替我们挡住了（菜单打开会暂停
	# 场景树，PAUSABLE 的节点收不到输入），这里是**演示模式（不暂停）**的双保险。
	if _menu != null and _menu.is_open() and k.keycode != KEY_ESCAPE:
		return
	# R667：安卓返回键（映射为 KEY_ESCAPE）在拖陷阱途中 = 取消，不弹主菜单。
	if k.keycode == KEY_ESCAPE and (_trap_drag_slot >= 0 or _trap_press_slot >= 0):
		_cancel_trap_drag()
		queue_redraw()
		return
	match k.keycode:
		KEY_ESCAPE:
			# R301：全屏选卡页 / 弃牌浏览窗开着 → Esc 先关它。
			# 正常情况下 PickOverlay 自己的 `_unhandled_key_input` 已经吃掉这个键；
			# 这里只是**兜底**：万一节点顺序让战斗场景先收到，也不能在窗上直接弹主菜单。
			if _pick != null and _pick.is_picking():
				if _pick.visible:
					_pick.collapse()
				return
			# R148：Esc = 主菜单。层级仍是「先关更上层的浮层」：菜单自己 → 地图总览 →
			# 才轮到开菜单。⚠️ 原来这里做的是「取消选中」，那一支交给右键
			# （`_on_right_click` / 再点一次，两个口子都还在）。
			if _menu != null and _menu.is_open():
				_menu.close()
				return
			if _map_visible:
				_map_visible = false
				queue_redraw()
				return
			# R197：敌方效果开场弹窗也是一层浮层 → Esc 先关它再轮到区域面板
			if _ee_popup:
				_ee_popup = false
				queue_redraw()
				return
			# R155：区域浏览面板（卡组/消耗/效果/道具）也是一层浮层 → 先关它再轮到自己开菜单
			if _effects_visible or _enemy_effects_visible or _relics_visible \
					or _deck_visible or _run_deck_visible or _void_visible:
				_close_zone_panels()
				queue_redraw()
				return
			if _menu != null:
				_menu.open()
			return
		KEY_E:
			if _death_wait() or _curse_busy():
				return          # R360/R362：死亡效果未结算 / 诅咒还没展示完，别抢着结束回合
			_on_end_turn()
			queue_redraw()
		KEY_M:
			_toggle_map()
		KEY_L:
			_toggle_log()
		KEY_F:
			# 主动发动（熊 8004「回春」）：选中它之后按 F
			if selection != null and selection[0] == "board":
				var fc: Vector2i = selection[1]
				if engine.can_activate(fc, GameEngine.SIDE_SELF):
					engine.activate(fc, GameEngine.SIDE_SELF)
					_clear_selection()
			queue_redraw()


func _hand_cue_rect(i: int) -> Rect2:
	## 引导框用的手牌矩形：卡底沉出窗口时只圈**看得见的部分**（否则框线被裁掉一半）。
	var r := _hand_rect(i)
	return Rect2(r.position, Vector2(r.size.x, minf(r.size.y, WINDOW_H - r.position.y)))


func _hand_step(count: int) -> float:
	## 相邻手牌的横向步进：手牌少时不重叠，多了逐步压到最小步进（重叠最多 55%）。
	if count <= 1:
		return HAND_CARD_W
	return clampf(HAND_FAN_WIDTH / float(count - 1),
			HAND_CARD_W * HAND_FAN_MIN_STEP, HAND_CARD_W)


func _hand_fan_k(i: int) -> float:
	## 第 i 张相对扇心的偏移：-1 = 最左，0 = 中间，+1 = 最右。
	var n := engine.state.hand.size()
	if n <= 1:
		return 0.0
	return (float(i) - float(n - 1) / 2.0) / (float(n - 1) / 2.0)


func _hand_angle(i: int) -> float:
	## 第 i 张的旋转弧度（绕卡牌底部中心）：左负右正，两端不超过 ±HAND_FAN_MAX_DEG。
	var n := engine.state.hand.size()
	if n <= 1:
		return 0.0
	var span := minf(HAND_FAN_MAX_DEG * 2.0, HAND_FAN_DEG_PER * float(n - 1))
	return deg_to_rad(span / 2.0 * _hand_fan_k(i))


func _hand_drop(i: int) -> float:
	## 扇弧：越靠两边越往下沉（两端相对扇心下沉 HAND_FAN_DROP，一起沉进窗口下沿）。
	return HAND_FAN_DROP * _hand_fan_k(i) * _hand_fan_k(i)


func _hand_vis_h(i: int) -> float:
	## 第 i 张**露在屏幕内**的高度（**不含**悬停/选中的视觉抬手）——仅测试断言用，
	## 用来确认「卡沉下去之后还剩多少是看得见的」。卡面绘制**不用**它（整张排版后由视口裁）。
	return WINDOW_H - (OWN_HAND_Y + _hand_drop(i))


func _hand_rect(i: int) -> Rect2:
	## 手牌第 i 张的**未旋转**矩形；命中判定 / 拖拽起点 / 引导框都基于它。
	## R872：HAND_CROP_BOTTOM=12 —— 卡底按店长口径沉出窗口；命中与绘制仍共用同一矩形
	## （沉出屏幕的那截本来也点不到、看不见，两边行为一致）。
	var n := engine.state.hand.size()
	var step := _hand_step(n)
	var total: float = step * (n - 1) + HAND_CARD_W
	var x: float = HAND_CX - total / 2.0 + step * i
	var raised := HAND_SELECT_RAISE \
			if selection != null and selection[0] == "hand" and selection[1] == i else 0.0
	return Rect2(x, OWN_HAND_Y - raised + _hand_drop(i), HAND_CARD_W, HAND_CARD_H)


func _hand_pivot(i: int) -> Vector2:
	## 旋转轴心 = 卡牌底部中心（扇形就是绕这里张开的）。
	## 手牌卡底比窗口下沿低 HAND_CROP_BOTTOM（R872 起 12px），轴心仍在屏幕边缘附近 →
	## 扇形的圆心也在那里。
	var r := _hand_rect(i)
	return Vector2(r.position.x + HAND_CARD_W / 2, r.position.y + HAND_CARD_H)


func _is_hand_selected(i: int) -> bool:
	## 第 i 张手牌是否处于「选中」态（点击选中，或拖拽中）。R416 放大 / 置顶共用。
	return selection != null and selection[0] == "hand" and selection[1] == i


func _hand_hit(i: int, pos: Vector2) -> bool:
	## **静态**命中（不含悬停抬手 / 选中放大）—— 只给悬停判定用（`_on_hover`）。
	## 精确：把鼠标点**反向旋转**回卡牌本地坐标再判矩形。
	## （卡是转着画的，直接拿轴对齐矩形判会在两端错位；这里用同一条 _hand_angle。）
	## 注意：悬停抬手只影响绘制、不进 _hand_rect，所以不会出现「抬起→不再命中→闪」。
	## ⚠️ R724：点击 / 拖拽**不要**走这条，用 `_hand_hit_painted`（按画出来的几何判）。
	return _hand_hit_geom(i, pos, 0.0, false)


func _hand_hit_painted(i: int, pos: Vector2) -> bool:
	## R724：按**画出来的**那张卡判命中 —— 含悬停抬手（HAND_FAN_HOVER_LIFT）、选中放大
	## （HAND_SELECT_SCALE）与回合归属位移（_hand_turn_dy），与 `_draw_hand_card` 同一套几何。
	## 旧版只按未放大的轴对齐矩形判（R416 原话「不挪命中矩形」），于是「看到的卡面」比
	## 「能点中的卡面」大一圈：选中 1.3 倍 + 悬停再抬 28 → 卡顶探进棋盘可视窗几十像素，
	## 玩家点在自己手牌上，结算出来的却是**自己后排滚下来的单位**（用户报告）。
	## 悬停仍走静态版 `_hand_hit`：那里若把抬手算进来，就成了
	##   「抬起 → 点不在卡上 → 落下 → 又命中」的闪。
	var lift := HAND_FAN_HOVER_LIFT if i == _hover_hand else 0.0
	return _hand_hit_geom(i, pos, lift, _is_hand_selected(i))


func _hand_hit_geom(i: int, pos: Vector2, lift: float, selected: bool) -> bool:
	## 命中判定的**唯一几何口**：与 `_draw_hand_card` 的行序逐行对齐
	## （_hand_rect → 减 lift → 加 _hand_turn_dy → 绕卡底中心旋转 + 缩放）。
	## 那边以后再加偏移（除 `_shake_card` 那种纯视觉抖动），这里必须同改。
	var r := _hand_rect(i)
	r.position.y -= lift
	r.position.y += _hand_turn_dy
	var pivot := Vector2(r.position.x + HAND_CARD_W / 2.0, r.position.y + HAND_CARD_H)
	var scl := HAND_SELECT_SCALE if selected else 1.0
	var local := pivot + ((pos - pivot).rotated(-_hand_angle(i))) / scl
	return r.has_point(local)


## ⚠️ R146：这两个是 **static** —— `intro_pose()` 要当纯函数被回归直接调用
##   （static 也能从实例方法里照常 `_grid_scroll_min()` 调用）。
static func _grid_scroll_min() -> float:
	## R139：边框贴着 3×6 战场本体之后，滚动范围要把**上边框带**也算进来 ——
	## 滚到最上时外框上沿正好落在可视窗上沿（顶带 + 上面两只角花能看全）。
	return -GRID_FRAME_BAND_T


static func _grid_scroll_max() -> float:
	## R123：可滚动的最大距离（内容总高 - 可视窗高）。
	## ⚠️ R139：左端要多留一个**下边框带**，滚到底时外框下沿正好落在可视窗下沿。
	return maxf(_grid_scroll_min(), GRID_CONTENT_H + GRID_FRAME_BAND_B - GRID_H)


func _grid_scrollable() -> bool:
	## R139：内容 + 边框超出可视窗 → 有得滚（原先到处都是 `_grid_scroll_max() > 0.0`）。
	return _grid_scroll_max() - _grid_scroll_min() > 0.5


static func intro_pose(t: float) -> Dictionary:
	## R146：开场巡场在 t 秒时的**位置 + 缩放** —— 时间轴的唯一来源（纯函数，回归直接钉它）。
	## 四段：停自己半场 → 推到对方半场（同时放大）→ 停对方半场 → **拖回我方 + 还原大小**。
	## 返回 {"scroll": float, "zoom": float}。
	## ⚠️ 终点（t = GRID_INTRO_DUR）必须落在 `_grid_scroll_max()` + 缩放 1.0：
	##    巡场结束后玩家就在自己这半场出牌，镜头绝不能停在对方那边、更不能停在放大态。
	var pan := GRID_INTRO_DUR - GRID_INTRO_HOLD0 - GRID_INTRO_HOLD1 - GRID_INTRO_BACK
	if t < GRID_INTRO_HOLD0:
		return {"scroll": _grid_scroll_max(), "zoom": 1.0}
	if t < GRID_INTRO_HOLD0 + pan:
		var e := _intro_ease((t - GRID_INTRO_HOLD0) / pan)
		return {"scroll": lerpf(_grid_scroll_max(), _grid_scroll_min(), e),
				"zoom": lerpf(1.0, GRID_INTRO_ZOOM, e)}
	if t < GRID_INTRO_HOLD0 + pan + GRID_INTRO_HOLD1:
		return {"scroll": _grid_scroll_min(), "zoom": GRID_INTRO_ZOOM}
	var e2 := _intro_ease((t - GRID_INTRO_HOLD0 - pan - GRID_INTRO_HOLD1) / GRID_INTRO_BACK)
	return {"scroll": lerpf(_grid_scroll_min(), _grid_scroll_max(), e2),
			"zoom": lerpf(GRID_INTRO_ZOOM, 1.0, e2)}


static func _intro_ease(u: float) -> float:
	## smoothstep：两头慢、中间快（两段平移共用同一条缓动，别各写一份）。
	var p := clampf(u, 0.0, 1.0)
	return p * p * (3.0 - 2.0 * p)


func _grid_intro_tick(delta: float) -> void:
	## R136/R146：开场巡场的推进 —— 只把 `intro_pose()` 的结果写进
	## `_grid_scroll` / `_grid_zoom`，自己不掺任何时间逻辑。
	## 目的：让玩家第一眼就知道战场是 3×6，再回到自己半场准备出牌。玩家一动就停。
	if _grid_intro_t < 0.0:
		return
	_grid_intro_t += delta
	if _grid_intro_t >= GRID_INTRO_DUR:
		_grid_intro_t = -1.0
		var end := intro_pose(GRID_INTRO_DUR)
		_grid_scroll = end["scroll"]
		_grid_zoom = end["zoom"]
		_maybe_open_enemy_effect_popup()   # R197：巡场完整播完 → 弹敌方效果
		queue_redraw()
		return
	var pose := intro_pose(_grid_intro_t)
	_grid_scroll = pose["scroll"]
	_grid_zoom = pose["zoom"]
	queue_redraw()


static func _board_zoom_center() -> Vector2:
	## R146：放大**绕棋盘可视窗中心**（窗在屏幕上不动，只有内容放大）——
	## 于是 transform 的偏移 = 中心 × (1 - 缩放)。
	return Vector2(GRID_X + GRID_W / 2.0, GRID_Y + GRID_H / 2.0)


func _begin_board_transform(shake: Vector2) -> void:
	## R146：棋盘区（含边框）**唯一的绘制入口变换** —— 震动 + 开场缩放叠在一条 transform 上。
	## ⚠️ `draw_set_transform` 是 CanvasItem 的共享状态：画完棋盘区必须复位。
	var z := _grid_zoom
	var c := _board_zoom_center()
	draw_set_transform(shake + c * (1.0 - z), 0.0, Vector2(z, z))


func _grid_intro_stop() -> void:
	## R136：巡场只是提示 —— 玩家一按鼠标（点击 / 滚轮 / 拖动）就立刻停在当前位置，
	## 既不吞掉这次操作，也不会让棋盘继续在指针底下滑走。
	## ⚠️ R146：缩放必须**当场归位**（不能停在半路）—— 命中判定不认识缩放，
	##    留着 1.15 会让「看到的那一格」和「点中的那一格」整体错开。
	if _grid_intro_t >= 0.0:
		_grid_intro_t = -1.0
		_grid_scroll = clampf(_grid_scroll, _grid_scroll_min(), _grid_scroll_max())
		_grid_zoom = 1.0


func _cell_in_view(pos: Vector2) -> bool:
	## 这一点是否落在棋盘**可视窗**里（滚动手势与格子命中只认窗内）。
	return Rect2(GRID_X, GRID_Y, GRID_W, GRID_H).has_point(pos)


func _cell_at(pos: Vector2) -> Variant:
	var c := int(floor((pos.x - GRID_X) / CELL_W))
	var r := int(floor((pos.y - GRID_Y + _grid_scroll) / CELL))
	if r >= 0 and r < FieldState.BOARD_ROWS and c >= 0 and c < FieldState.BOARD_COLS \
			and _cell_in_view(pos):
		return Vector2i(r, c)
	return null


func _on_left_click(pos: Vector2, hand_hint := -1) -> void:
	## hand_hint：R724 —— 按下那一刻命中的手牌下标（没有则 -1）。只有 `_gui_input`
	## 的松手分支会传；其余入口（没拖动的棋盘 / 左栏轻点）走默认值，行为不变。
	# R288：玩家一动手就交还镜头（滚轮 / 拖棋盘已有，点击这条别漏 ——
	# 否则演到一半点张牌，棋盘还停在敌方半场，自己出的牌在哪都看不见）。
	_cam_cancel()
	# R302：触屏没有 hover —— 点「提及」那两个字 = 钉住说明（再点别处收起）。
	for h: Dictionary in _mention_hits:
		if (h["rect"] as Rect2).has_point(pos):
			_mention_pin = h
			_hover_mention = {}
			queue_redraw()
			return
	if not _mention_pin.is_empty():
		_mention_pin = {}
		queue_redraw()
	# R294：**点击 = 「指针确实在这里」**，顺手按落点把悬停状态刷一次。
	# 悬停只在 MouseMotion 里更新，却是左栏描述的**最高优先级**来源 →
	# 出牌后手牌左移、或触屏（根本没有 motion 事件）时，缓存会停在旧卡上，
	# 玩家点了别的卡，左栏描述却一动不动（用户报告）。放在最前面：
	# 后面各分支自己的 `_say()` / status_text 仍会覆盖掉悬停写的那句提示。
	_on_hover(pos)
	# R197：敌方效果开场弹窗开着 → 本次点击只关弹窗，不落进战场
	if _ee_popup:
		_ee_popup = false
		queue_redraw()
		return
	# R712：点在卡牌详情里 = 只是想看、想滑，**到此为止**。底下那些分支（点空白取消、
	# 区域面板、回合结束…）在左栏里一个都不该生效 —— 手指在长文本上滑完一抬手，
	# 落到「点空白」就等于把正在看的那张卡关掉。提及钉选在更上面已经处理过了。
	if _info_panel_rect().has_point(pos):
		return
	# R189：全屏选卡页接管 8 套旧面板。展开时点击被子节点吃掉、根本到不了这里；
	# 收起态（看战场）点「查看待选牌」浮条回来，点其他地方只提示 —— pending
	# 还在引擎里，不能让玩家绕过选择直接打牌。
	if _pick != null and _pick.is_picking():
		if not _pick.visible and _pick_banner_rect().has_point(pos):
			_pick.reopen()
			queue_redraw()
		elif not _pick.visible:
			_say("选择进行中：点顶部「查看待选牌」回到选卡页")
		return
	# 预判（9097）：二选一面板（选的是模式不是卡，不进选卡页）
	if engine.foresight_mode:
		_on_foresight_mode_click(pos)
		return
	# 浏览面板：开着时点任意处关闭
	if _map_visible:
		# 地图总览：纯只读，点任意处关闭（不能在这里改路线）
		_map_visible = false
		queue_redraw()
		return
	if _effects_visible or _enemy_effects_visible or _relics_visible\
			or _deck_visible or _run_deck_visible or _void_visible:
		# R155：‹ › 翻页 / 右上「×」/ 点面板**外**才关闭 —— 旧版「点任意处关闭」
		# 让面板内的点击（想看另一页、想细看）都变成了关面板，太毛躁。
		if _zone_prev_page_rect().has_point(pos):
			_zone_page = maxi(0, _zone_page - 1)
			queue_redraw()
			return
		if _zone_next_page_rect().has_point(pos):
			_zone_page += 1   # 上限在绘制处钳（页数随卡数变）
			queue_redraw()
			return
		if _zone_close_rect().has_point(pos) or not _zone_panel_rect().has_point(pos):
			_close_zone_panels()
			queue_redraw()
		return
	# R391：大号「回合结束」按钮（自绘 → 这里判矩形）。放在浏览面板之后：
	# 面板开着时点它是「关面板」，与点面板外任意处一致。
	if _end_turn_big_rect().has_point(pos):
		_on_end_turn()
		return
	# 效果区：点击查看全部效果卡（持续生效中）
	var effects_rect := _own_effect_zone_rect()
	if effects_rect.has_point(pos) and not engine.state.effects.is_empty():
		_pass_moved_pending()
		_effects_visible = true
		queue_redraw()
		return
	# 敌方效果区：点击查看敌方效果卡（开局启用，持续生效中）
	if _enemy_zone_rect().has_point(pos) and not engine.state.enemy_effects.is_empty():
		_pass_moved_pending()
		_enemy_effects_visible = true
		queue_redraw()
		return
	# 道具栏：悬浮已能逐个看描述；**只有装不下（栏里出现「+N」摘要）时**才允许点开浏览面板
	if _relic_zone_rect().has_point(pos) and _relic_bar_overflowed():
		_pass_moved_pending()
		_relics_visible = true
		_relic_scroll = 0.0
		queue_redraw()
		return
	var discard_rect := _zone_rect("discard")
	if discard_rect.has_point(pos) and not engine.state.discard.is_empty():
		_pass_moved_pending()
		_open_discard_view()   # R301：全屏浏览窗（与选卡页同一套排版）
		return
	# R155 消耗（消失）区：点开浏览面板 —— 本局消失的卡逐张可回看（相同卡合并 ×N）
	if _zone_rect("void").has_point(pos) and engine.state.void_count > 0:
		_pass_moved_pending()
		_close_zone_panels()
		_void_visible = true
		queue_redraw()
		return
	# 卡组（抽牌堆）：点开浏览 —— 相同卡合并显示张数，不泄露抽牌顺序
	# R207：这里 = **现有卡组**（本场还没抽到的牌），顶栏按钮才是完整卡组 → 先关干净再开
	var deck_rect := _zone_rect("deck")
	if deck_rect.has_point(pos) and not engine.state.deck.is_empty():
		_pass_moved_pending()
		_close_zone_panels()
		_deck_visible = true
		queue_redraw()
		return
	# 手牌：必须和**画出来的**几何用同一套判定（卡是转着画的、还会互相重叠、选中还会放大），
	# 否则会出现「悬停显示 A、点下去选中 B」，或者更糟：点在卡上却选中了背后棋盘上的单位。
	var hi := _hand_index_at(pos)
	if hi < 0 and hand_hint >= 0 and hand_hint < engine.state.hand.size():
		# R724：按下时点在卡上，松手前悬停状态变了（抬手消失 → 命中区缩回去）——
		# 仍按按下时那张结算，别把这一下漏给棋盘。
		hi = hand_hint
	if hi >= 0:
		# R71：同样只允许我方回合出牌（与 _on_board_click 的门禁成对；否则玩家能在敌方
		# 回合抢先出牌 → `_ai_step` 随后驱动的 AI 队列与实际战场状态对不上）。
		if engine.current_side != GameEngine.SIDE_SELF:
			_say("现在是敌方回合，等对手行动完再出牌")
			return
		_pass_moved_pending()  # 切去选手牌 = 放弃已移动单位的攻击
		# R209：手牌点击**不再**承担「再点一张 = 选目标」的第二段 —— 系统升级 / 回收 /
		# 填充三种手牌目标卡都在弹出选卡页后就由 `_pick` 接管，这里只剩「再点一次 = 使用」。
		if selection != null and selection[0] == "hand" and selection[1] == hi:
			_use_hand_card(hi)  # 再点一次 = 使用
		else:
			_clear_selection()
			selection = ["hand", hi]
			var card := engine.state.hand[hi]
			if card.is_curse():
				# R239：带「次元」的诅咒（破绽 9154）打出后消失，提示里说清楚
				var curse_gone: String = "，打出后消失" \
						if card.has_affix(GameEngine.AFFIX_DIMENSION) else ""
				status_text = "%s（诅咒）：再点一次打出（无效果%s）" % [card.card_name, curse_gone]
			elif card.is_effect():
				status_text = "%s（效果卡）：再点一次启用，放入左侧效果区持续生效" % card.card_name
			elif card.is_spell() and card.needs_target():
				status_text = "%s（技能）：再点一次使用，需点击一个目标" % card.card_name
			elif card.needs_target():
				# R1053 滚球（场地卡 · 选列目标）
				status_text = "%s（场地）：再点一次使用，点击某一列任意一格" % card.card_name
			elif card.is_spell() and card.x_cost:
				# R124：0 费用也能用（X 记 0）—— 这时别再说「消耗 0 点」，
				# 直接讲清「这一下砸不出流星」，玩家自己决定要不要空放。
				if engine.energy_of() > 0:
					status_text = "%s（技能）：再点一次使用 —— 消耗当前全部费用 %d 点，随机砸 %d 次" % [
							card.card_name, engine.energy_of(), engine.energy_of()]
				else:
					status_text = "%s（技能）：再点一次使用 —— 当前没有费用，X 记 0（砸不出流星）" % card.card_name
			elif card.is_spell():
				status_text = "%s（技能）：再点一次使用" % card.card_name
			elif engine.discard_cost_of(card) > 0:
				status_text = "%s：点击自己半场（下 3 行）空格放置 —— 上场需额外丢弃 %d 张手牌" \
						% [card.card_name, engine.discard_cost_of(card)]
			elif not card.is_spell() and not engine.can_pay_card(card):
				_energy_fail(card, hi)   # R151 P2-15：提示 + 抖动 + 费用框红闪
			elif engine.fence_merge_allowed(card):
				status_text = "%s：点绿格放置；点橙色「叠」格 = 与已有栅栏合并；再点一次 = 使用" % card.card_name
			else:
				status_text = "%s：点击自己半场（下 3 行）空格放置；再点一次 = 使用" % card.card_name
		return
	# 棋盘格
	var cell = _cell_at(pos)
	if cell != null:
		_on_board_click(cell)


func _use_hand_card(i: int) -> void:
	var card := engine.state.hand[i]
	# R373：**不能打出**的诅咒（麻痹 9185）—— 拦在所有分支之前，任何点击路径都只给说明。
	# 引擎侧三个入口（play_from_hand / use_spell / use_curse）另有兜底。
	if card.unplayable:
		# R887 残像：同样是「不能打出」，但原因不是快消失了 —— 说清楚它缺什么。
		if card.afterimage:
			_say("「残像」还不能打出 —— 它进入手牌后你还没有使用过技能卡")
		else:
			_say("「%s」不能打出 —— 回合结束还留在手牌就会消失" % card.card_name)
		_clear_selection()
		queue_redraw()
		return
	if card.is_curse():
		# R223：诅咒卡（「疲惫」9149）—— 唯一打出入口 use_curse（付费用、无效果；
		# 打完之后去哪由引擎 `_spell_card_gone` 定：带「次元」的破绽 9154 消失，其余进弃牌区）。
		# 必须拦在随从 / 技能分支**之前**：诅咒既不是单位也不是技能，掉进任一条都会被拒。
		if not engine.can_pay_card(card):
			_energy_fail(card, i)   # R151 P2-15
		else:
			engine.use_curse(i)
			_net_send({"type": "action", "act": "curse", "card": card.to_dict()})
		_clear_selection()
		queue_redraw()
		return
	if card.is_effect():
		# 效果卡：支付费用 → 进入左侧效果区持续生效
		if not engine.can_pay_card(card):
			_energy_fail(card, i)   # R151 P2-15
		else:
			engine.use_effect(i)
			_net_send({"type": "action", "act": "effect", "card": card.to_dict()})
		_clear_selection()
		queue_redraw()
		return
	if not card.is_spell() and not card.needs_target():
		return  # 随从/工事：等待点击棋盘格放置（R1053：选列目标卡如滚球走下面的选目标分支）
	if not engine.can_pay_card(card):
		_energy_fail(card, i)   # R151 P2-15
		_clear_selection()
		return
	if not engine.can_use_card(card):
		_say("%s：本回合还需先使用 %d 张其他卡（已用 %d）" % [
				card.card_name, GameEngine.WHIRL_BLADE_NEED, engine.state.self_card_plays])
		_clear_selection()
		return
	# 「系统升级」（8039，R209）：目标在**手牌**里，所以**不进 spell_targets**
	# （那套是棋盘格）。与「填充」统一 —— 只记下标，`_sync_pick()` 下一帧弹**全屏选卡页**。
	# R269：轻量化（8068）与系统升级（8039）共用这一条「手牌目标」流，
	# 文案与候选范围按**是哪张卡**区分（`_sysup_word` / `_sysup_options`）。
	if card.id == GameEngine.SYS_UPGRADE_ID or card.id == GameEngine.HAND_LIGHTEN_ID:
		var su_word := _sysup_word(card)
		if _sysup_options(i).is_empty():
			_say("%s：手牌里没有可改造的%s（%s 仍在手牌）" % [
					card.card_name, su_word, card.card_name])
			_clear_selection()
			return
		_sys_upgrade_idx = i
		status_text = "%s：在弹出的选卡页里点一张%s" % [card.card_name, su_word]
		return
	# 「回收」（8064，R209）：目标在手牌里且**不限种类**，同样走选卡页。
	if card.id == GameEngine.RECYCLE_ID:
		if _recycle_options(i).is_empty():
			_say("回收：手牌里没有可回收的卡（回收仍在手牌）")
			_clear_selection()
			return
		_recycle_idx = i
		status_text = "回收：在弹出的选卡页里点一张手牌"
		return
	# 「填充」（9146，R202 / R205）：目标在**手牌**里且不限种类。
	# 最早就是选卡页（R205 从点击式改过来），R209 让系统升级 / 回收照同一套路走。
	#   `_reload_idx` 一置，`_sync_pick()` 下一帧自动 open；选完点「确认填充」才结算。
	if card.id == GameEngine.RELOAD_ID:
		if _reload_options(i).is_empty():
			_say("填充：手牌里没有可改变的卡（填充仍在手牌）")
			_clear_selection()
			return
		_reload_idx = i
		status_text = "填充：在弹出的选卡页里点一张手牌"
		return
	if card.needs_target():
		# 需要选目标的技能：进入选目标模式（技能还在手牌，费用未付）
		var targets := _spell_target_cells(card)
		if targets.is_empty():
			if card.id in [8002, 9003]:
				engine.use_spell(i)  # 没有单位可打：伤害直接结算给对方玩家
				_net_send({"type": "action", "act": "spell",
						"card": card.to_dict(), "target": null})
			else:
				_say("没有可指定的目标")
			_clear_selection()
		else:
			spell_pending = i
			spell_targets = targets
			var target_hint := "一个格子" if card.id == GameEngine.FIREBALL_ID else "一个目标"
			if card.id == GameEngine.FIRE_WALL_SPELL_ID:
				target_hint = "一条横行（不分敌我；点该行任意一格）"
			elif card.id == GameEngine.INFILTRATE_ID:
				target_hint = "一个自己的盟友（之后再点目的格）"
			elif card.id == GameEngine.SWAP_UNITS_ID:
				target_hint = "第一个单位（之后再点第二个单位）"
			elif card.id == GameEngine.SHADOW_STRIKE_ID:
				target_hint = "**一个目标**（8 伤；本回合含这张卡已用 3 张 → 回 1 费）"
			elif card.id == GameEngine.SHADOW_STEP_ID:
				target_hint = "**一个目标**（8 伤；之后从弃牌区任选一张卡回手）"
			elif card.id == GameEngine.UPGRADE_ID:
				target_hint = "**自己的一个盟友或工事**（+2 攻 / +8 血）"
			elif card.id == GameEngine.MERGE_ID:
				target_hint = "**自己的一个盟友或工事**（之后从卡组选一张素体）"
			elif card.id == GameEngine.ARMOR_PLATE_ID:
				target_hint = "**自己的一个盟友**（生命 +4，算一层改造）"
			elif card.id == GameEngine.DEMOLISH_ID:
				target_hint = "**自己的一个盟友或工事**：破坏它、回 3 费、手牌+素体；被改造则额外+升级"
			elif card.id == GameEngine.REORG_ID:
				target_hint = "**自己的一个盟友或工事**：回复至满生命"
			elif card.id == GameEngine.TRANSCEND_ID:
				target_hint = "**自己的一个盟友或工事**（还没超负荷）：挂上超负荷 + 算一层改造"
			elif card.id == GameEngine.REBOOT_ID:
				target_hint = "**自己的一个盟友或工事**：返回手卡（0 费）"
			elif card.id == GameEngine.BLADE_GIFT_ID:
				target_hint = "**自己的一个盟友**（改造：力 +%d，并获得「死亡」）" \
						% GameEngine.BLADE_ATK
			elif card.id == GameEngine.DUPLICATE_ID:
				target_hint = "**自己的一个盟友或工事**：复制 %d 张带「次元」的副本到手卡（本回合 0 费）" \
						% GameEngine.DUPLICATE_COUNT
			elif card.id == GameEngine.BREAKTHROUGH_ID:
				target_hint = "**一个敌人**（%d 伤；场上己方每层改造再 +%d）" % [
						GameEngine.BREAKTHROUGH_DMG, GameEngine.BREAKTHROUGH_PER_STACK]
			elif card.id == GameEngine.IMPACT_CANNON_ID:
				target_hint = "**一个敌人**（%d 伤，并击退 %d 格）" % [
						GameEngine.IMPACT_CANNON_DMG, GameEngine.IMPACT_CANNON_STEPS]
			# R473 武术大师的两张定向技能：提示写清「只打一个」还是「附带其余」。
			elif card.id == GameEngine.FLYING_KICK_ID:
				target_hint = "**一个敌人**（%d 伤；击杀时溢出的伤害沿同一列继续）" % GameEngine.FLYING_KICK_DMG
			elif card.id == GameEngine.RUSH_PUNCH_ID:
				target_hint = "**一个敌人**（%d 伤 + 击退 %d 格；其余敌人各 %d 伤）" % [
						GameEngine.RUSH_PUNCH_DMG, GameEngine.RUSH_PUNCH_STEPS,
						GameEngine.RUSH_PUNCH_SPLASH]
			elif card.id == GameEngine.WHIRL_BLADE_ID:
				target_hint = "十字中心格"
			elif card.id == GameEngine.ROLL_BALL_ID:
				target_hint = "**一列**（点该列任意一格：对第一个敌人 %d 伤，之后滚落到其下方一格）" \
						% GameEngine.ROLL_BALL_DMG
			status_text = "%s：点击%s（右键取消）" % [card.card_name, target_hint]
	else:
		engine.use_spell(i)
		_net_send({"type": "action", "act": "spell",
				"card": card.to_dict(), "target": null})
		_clear_selection()
	queue_redraw()


# ------------------------------------------------------------ 拖拽释放

func _start_drag(i: int, pos: Vector2) -> void:
	## 开始拖拽一张手牌：诅咒/技能/效果卡拖到棋盘释放；随从/工事拖到自己半场空格放置。
	var card := engine.state.hand[i]
	_pass_moved_pending()   # 拖拽 = 放弃已移动单位的攻击
	_clear_selection()
	_drag_idx = i
	_drag_pos = pos
	_drag_place = false
	_drag_place_cells = []
	_drag_to_effects = false
	if card.is_curse():
		# R223：诅咒卡（「疲惫」9149）—— 拖到棋盘任意处松手即打出（无效果）。
		# 必须拦在随从分支**之前**：诅咒不是单位，掉进去会被当随从摆上场。
		_drag_spell_cells = []
		_drag_anywhere = true
		if not engine.can_pay_card(card):
			status_text = "%s：费用不足（需要 %d，当前 %d）——松手不会生效" % [
					card.card_name, engine.cost_of(card), engine.energy_of()]
		else:
			status_text = "%s：拖到棋盘任意处打出（无效果）" % card.card_name
		queue_redraw()
		return
	if not card.is_spell() and not card.is_effect() and not card.needs_target():
		# 随从 / 工事：拖到自己半场（下 3 行）的空格放置；
		# 持「栅栏修复术」且手里是栅栏 → 已有栅栏的格子也可落（叠栅栏，橙色）
		# R1053：选列目标卡（滚球 9301，kind=场地、target_mode=column）不在此列 —— 它走下面的目标分支。
		_drag_spell_cells = []
		_drag_anywhere = false
		_drag_place = true
		_drag_place_cells = _own_place_cells(card)
		if not engine.can_pay_card(card):
			status_text = "%s：费用不足（需要 %d，当前 %d）——松手不会生效" % [
					card.card_name, engine.cost_of(card), engine.energy_of()]
		elif card.is_field():
			status_text = "%s：拖到高亮格放置（可落在已有单位上）" % card.card_name
		elif engine.fence_merge_allowed(card):
			status_text = GameI18n.ui("battle", "BATTLE_DRAG_PLACE_MERGE", "%s：拖到绿色格子放置；拖到橙色「叠」格 = 与已有栅栏合并") % card.card_name
		elif card.has_affix(GameEngine.AFFIX_SWAP):
			status_text = "%s：拖到绿色空格放置；也可拖到己方单位上 → 把它顶回手" % card.card_name
		elif card.traits.has(GameEngine.AMBUSH_TRAIT):
			# R930 埋伏：落点不再只有自己半场 —— 提示语要跟着改，否则玩家看到
			# 敌方半场亮绿格，却被这句「自己半场空格」绕回原点。
			status_text = "%s：拖到绿色格子放置（「埋伏」：可以放进敌方半场，对方后排行除外）" % card.card_name
		else:
			status_text = GameI18n.ui("battle", "BATTLE_DRAG_PLACE_SELF", "%s：拖到绿色格子放置（自己半场空格）") % card.card_name
		queue_redraw()
		return
	if card.id == GameEngine.INFILTRATE_ID:
		# R76：潜入是**两段式**技能，拖拽也必须走两段（原来拖拽直接落到 use_spell 的
		# 单段分支，引擎自己挑「第一个空格」= 前排左边，看起来就是卡片自己跑掉了）。
		# 第一段：拖到己方盟友上 → 只记下它，高亮所有可去的空格，等第二次点/拖。
		_drag_spell_cells = _spell_target_cells(card)
		_drag_anywhere = false
		if _drag_spell_cells.is_empty():
			status_text = "潜入：场上没有可移动的己方盟友（已取消）"
			_drag_spell_cells = []
		else:
			status_text = "潜入：拖到一个己方盟友上（第二段再拖到目的格）"
		queue_redraw()
		return
	if card.id == GameEngine.SWAP_UNITS_ID:
		# R102：双向传送同样是**两段式**，拖拽也必须走两段（否则会掉进 use_spell
		# 的单段分支被引擎拒绝，或者自动挑一对自动交换掉）。
		_drag_spell_cells = _spell_target_cells(card)
		_drag_anywhere = false
		if _drag_spell_cells.size() < 2:
			status_text = "双向传送：场上不足两个单位（已取消）"
			_drag_spell_cells = []
		else:
			status_text = "双向传送：拖到第一个单位上（第二段再拖到另一个单位）"
		queue_redraw()
		return
	if _hand_target_pick_kind(card) != "":
		# R213：目标在**手牌**里的技能（系统升级 8039 / 回收 8064 / 填充 9146）—— 拖拽也能发动。
		# 用户口径「填充当前不能拖拽使用，检查此类卡片是否可以拖拽到战场中发动」：
		# R198 / R202 当年把这几张的拖拽显式关掉（`_drag_anywhere = false`），理由是怕松手
		# 落进 `use_spell` 分支被引擎拒、联机还会白发一条 spell。现在改成「拖到棋盘任意处
		# 松手 → 与点击**同一个入口** `_use_hand_card()`」：只记下标、下一帧弹选卡页，
		# **不调 use_spell、不发联机消息、不扣费**（扣费发生在选卡页确认时）。
		# `_drag_anywhere` 在这里只表示「这块区域能松手」，分流在 `_finish_drag` 里按 kind 做。
		_drag_spell_cells = []
		_drag_anywhere = true
		status_text = "%s：拖到棋盘任意处松手 → 弹出选卡页" % card.card_name
		queue_redraw()
		return
	if card.needs_target():
		# R1053：`needs_target()` 不只技能 —— 滚球 9301（场地卡 · 选列）也走这里。
		_drag_spell_cells = _spell_target_cells(card)
		# 目标格为空但可直击对方玩家的技能（攻击/火焰箭）：拖到棋盘任意处释放
		_drag_anywhere = _drag_spell_cells.is_empty() and card.id in [8002, 9003]
	else:
		_drag_spell_cells = []
		_drag_anywhere = true   # 无目标技能 / 效果卡：拖到棋盘任意处生效
	# R106：效果卡除了拖到棋盘，还能**直接拖到左侧效果区**上松手启用（那是它的「家」）。
	_drag_to_effects = card.is_effect()
	if card.is_effect():
		status_text = "%s：拖到左侧效果区（或自己半场）启用" % card.card_name
	elif card.id == GameEngine.ROLL_BALL_ID:
		status_text = "%s：拖到某一列任意一格上释放（高亮整列）" % card.card_name
	elif not _drag_spell_cells.is_empty():
		status_text = "%s：拖到高亮目标上释放" % card.card_name
	else:
		status_text = "%s：拖到棋盘上释放" % card.card_name
	queue_redraw()


func _own_place_cells(card: CardData) -> Array[Vector2i]:
	## 合法放置格。
	## 场地卡（R74）：**不要求格子空着** —— 已有场地会被顶掉、已有单位也允许
	## （场地不是单位，两套数据互不影响）。
	## 能放哪些格由**这张场地的生效对象**决定（R78）：
	##   * 陷阱（等敌人踩）→ 我方后排禁放（敌人永远进不去）；敌方半场 0..4 全允许。
	##   * 只对己方生效 → 敌方后排禁放（我们自己进不去）。
	##   * 对双方生效 → 全场无限制。
	## 判据是「目标方能不能走到这一格」，不是「后排」这个位置本身。
	if card.is_field():
		return _field_place_cells(card)
	## 普通随从/工事：自己半场（下 3 行）的空格 + 可合并的己方栅栏格
	## （持「栅栏修复术」且手里是栅栏卡时，栅栏可以打在已有栅栏上）。
	## 带「交换」字段的卡（R101，救援构装体）：还能打在**已有己方单位**的格子上
	## （原单位被顶回手、新卡占据该格；引擎 play_from_hand 里的交换分支负责顶回手）。
	## R494 结合者（9221）：同样能打在**已有己方单位**的格子上 —— 差别是原单位被
	## **破坏**（不走回手），新卡吸收它的卡面力量与生命（引擎 play_from_hand 的结合分支）。
	var out: Array[Vector2i] = []
	# R286：手牌放置读引擎唯一口 `hand_place_allowed`（自己半场）—— 界面上
	# 「能放哪」与引擎「实际放不放」同一个真相；R285 曾误放宽成只禁对方后排。
	# R930：改走 `hand_place_allowed_for(cell, side, card)` —— 与引擎同一个口，
	# 带「埋伏」的卡（夜刃）才会在他方半场也亮绿格。这里若继续读旧的两参版本，
	# 引擎允许、界面不给格，玩家永远点不到。
	for x in FieldState.BOARD_ROWS:
		for y in FieldState.BOARD_COLS:
			var c := Vector2i(x, y)
			if not GameEngine.hand_place_allowed_for(c, GameEngine.SIDE_SELF, card):
				continue
			if engine.cell_sealed(c):
				continue          # R839 大蒜：封锁格「不可使用」，别亮成绿格
			if not engine.state.board.has(c):
				out.append(c)
			elif engine.fence_merge_target(c, card):
				out.append(c)
			elif card.has_affix(GameEngine.AFFIX_SWAP) \
					and engine.state.board[c].owner == GameEngine.SIDE_SELF:
				out.append(c)
			elif card.id == GameEngine.BINDER_ID \
					and engine.state.board[c].owner == GameEngine.SIDE_SELF:
				out.append(c)
	return out


func _field_place_cells(card: CardData) -> Array[Vector2i]:
	## 场地卡的合法格：按**这张卡的生效对象**逐格问引擎（field_place_allowed）。
	## 刻意**不**自己算禁行 —— R78 之前界面算一遍 ban 行、引擎也算一遍，
	## 两边万一不同步极难查。委托唯一口就只有一个真相。
	## card 传 null 时引擎按「敌」处理（陷阱默认口径）。
	var aim := GameEngine.field_aim(card)
	var out: Array[Vector2i] = []
	for x in FieldState.BOARD_ROWS:
		for y in FieldState.BOARD_COLS:
			var c := Vector2i(x, y)
			# R839 大蒜：`field_place_allowed()` 是 static（拿不到 state），
			# 封锁格由引擎的 `cell_sealed()` 这一刀挡 —— 高亮与真实可放必须一致。
			if GameEngine.field_place_allowed(c, aim) and not engine.cell_sealed(c):
				out.append(c)
	return out


func _fence_merge_cells(card: CardData) -> Array[Vector2i]:
	## 可「叠栅栏」的己方栅栏格（仅用于高亮提示）。
	var out: Array[Vector2i] = []
	if not engine.fence_merge_allowed(card):
		return out
	for x in range(FieldState.OPPONENT_ROWS, FieldState.BOARD_ROWS):
		for y in FieldState.BOARD_COLS:
			var c := Vector2i(x, y)
			if engine.fence_merge_target(c, card):
				out.append(c)
	return out


func _finish_drag(pos: Vector2) -> void:
	## 松手：按落点结算拖拽（有效 → 释放/放置；否则取消，卡留在手牌）。
	## R71：拖拽是**独立于 `_on_board_click` 的另一条出手路径**，所以回合门禁要单独写一份
	## （只加在 `_on_board_click` 的话，敌方回合照样能拖牌上场）。
	# R77：鸭语耳环自动出牌播送中 → 拖拽也锁住（与 _on_left_click 同一条理由）。
	if engine != null and engine.earring_autoplay_active():
		_drag_idx = -1
		_press_idx = -1
		_drag_spell_cells = []
		_drag_anywhere = false
		_drag_place = false
		_drag_place_cells = []
		_drag_to_effects = false
		_say("鸭语耳环正在自动出牌，等它出完（%d 张）" % engine.earring_played)
		return
	if engine == null or engine.over or engine.current_side != GameEngine.SIDE_SELF:
		_drag_idx = -1
		_press_idx = -1
		_drag_spell_cells = []
		_drag_anywhere = false
		_drag_place = false
		_drag_place_cells = []
		_drag_to_effects = false
		_say("现在是敌方回合，等对手行动完再出牌")
		return
	var i := _drag_idx
	_drag_idx = -1
	var cells := _drag_spell_cells
	var anywhere := _drag_anywhere
	var place := _drag_place
	var place_cells := _drag_place_cells
	var to_effects := _drag_to_effects
	_drag_spell_cells = []
	_drag_anywhere = false
	_drag_place = false
	_drag_place_cells = []
	_drag_to_effects = false
	var card := engine.state.hand[i]
	# R223：诅咒卡拖到棋盘上 = 打出（无效果）。必须拦在最前面：诅咒不是单位 /
	# 技能 / 效果，掉进后面任一条分支都会被当成别的东西结算。
	if card.is_curse():
		var curse_cell: Variant = _cell_at(pos)   # _cell_at 返回 Variant（空格返回 null）
		if curse_cell == null:
			_say("%s：拖到棋盘上打出（已取消）" % card.card_name)
			return
		if not engine.can_pay_card(card):
			_energy_fail(card, i)   # R151 P2-15
			return
		engine.use_curse(i)
		_net_send({"type": "action", "act": "curse", "card": card.to_dict()})
		var curse_done: String = "，本场消失" \
				if card.has_affix(GameEngine.AFFIX_DIMENSION) else ""
		status_text = "%s：已打出（无效果%s）" % [card.card_name, curse_done]
		queue_redraw()
		return
	# R106：效果卡拖到**左侧效果区**上松手 = 直接启用（与「拖到棋盘任意处」等效，
	# 但落点就是它以后待着的地方，手感更自然）。必须放在 `_cell_at(pos)` 之前 ——
	# 效果区不在棋盘格上，走那条路会被判成「无效落点」而取消。
	# R117：可用投放区从「效果区那 88px」放大到**左栏整条**（见 _effect_drop_rect）。
	if to_effects and _effect_drop_rect().has_point(pos):
		if not engine.can_pay_card(card):
			_energy_fail(card, i)   # R151 P2-15
			return
		engine.use_effect(i)
		_net_send({"type": "action", "act": "effect", "card": card.to_dict()})
		status_text = "%s：已放入效果区，持续生效" % card.card_name
		queue_redraw()
		return
	# R117：技能落点走 `_drop_cell()` —— 光标没正压在目标格上时，只要**卡牌本身**
	# 盖住了那个格就算命中（可用区域从「一个点」放大到「整张卡」）。
	var infil_drop = _drop_cell(pos, cells)
	if card.id == GameEngine.INFILTRATE_ID and cells.has(infil_drop):
		# R76 潜入第一段：拖到己方盟友 = 选定它，然后高亮所有可去的空格。
		# 这里**不结算**（卡还在手上、也没扣费），等第二段点/拖目的格才真正施放。
		_infiltrate_src = infil_drop
		_drag_spell_cells = _infiltrate_dst_cells()
		if _drag_spell_cells.is_empty():
			_clear_selection()
			_drag_idx = -1
			_say("潜入：没有可去的空格，技能仍在手牌")
			return
		spell_pending = i
		spell_targets = _drag_spell_cells
		_drag_idx = -1
		queue_redraw()
		return
	if card.id == GameEngine.SWAP_UNITS_ID and _swap_src.x >= 0 \
			and infil_drop != null and cells.has(infil_drop) \
			and infil_drop != _swap_src:
		# R102 双向传送第二段：拖到另一个单位 = 真正交换（清选中 → 引擎两段结算）。
		var sw_a := _swap_src
		_clear_selection()
		spell_pending = -1
		spell_targets = []
		if not engine.can_pay_card(card):
			_energy_fail(card, i)   # R151 P2-15
			return
		status_text = "双向传送 → %s" % engine.cast_swap_units(i, sw_a, infil_drop)
		_net_send({"type": "action", "act": "spell", "card": card.to_dict(),
				"target": null})
		queue_redraw()
		return
	if card.id == GameEngine.SWAP_UNITS_ID and cells.has(infil_drop):
		# R102 双向传送第一段：拖到任意单位 = 选定它，然后高亮其余单位。
		_swap_src = infil_drop
		_drag_spell_cells = []
		for c: Vector2i in engine.state.board:
			# R285：与点击路径同一判据 —— 非法配对不进高亮
			if c != infil_drop and engine.swap_pair_allowed(infil_drop, c):
				_drag_spell_cells.append(c)
		_drag_spell_cells.sort()
		if _drag_spell_cells.is_empty():
			_clear_selection()
			_drag_idx = -1
			_say("双向传送：没有能换的单位")
			return
		spell_pending = i
		spell_targets = _drag_spell_cells
		_drag_idx = -1
		queue_redraw()
		return
	if place:
		# 随从/工事：落到自己半场空格 = 上场
		var drop = _cell_at(pos)
		if drop != null and place_cells.has(drop):
			if not engine.can_pay_card(card):
				_energy_fail(card, i)   # R151 P2-15
				return
			_try_play_hand_card(i, drop, pos)   # 英雄要先付「弃 4 张」的代价；pos = 松手点（P0-4 落位起点）
		elif engine.fence_merge_allowed(card):
			_say("%s：拖到绿色空格；或拖到橙色「叠」格与已有栅栏合并（已取消）" % card.card_name)
			_reject_fx(i, "", drop)   # R151 P2-15：落点非法 → 卡回弹抖动
		else:
			_say("%s：拖到自己半场（下 3 行）的空格放置（已取消）" % card.card_name)
			_reject_fx(i, "", drop)   # R151 P2-15
		return
	var cell = _cell_at(pos)
	if card.id == GameEngine.INFILTRATE_ID and _infiltrate_src.x >= 0 \
			and cell != null and _infiltrate_dst_cells().has(cell):
		# R76 潜入第二段：拖到空格 = 真正施放（清选中 → cast_infiltrate 两段结算）。
		var src := _infiltrate_src
		_infiltrate_src = Vector2i(-1, -1)
		spell_pending = -1
		spell_targets = []
		if not engine.can_pay_card(card):
			_clear_selection()
			_energy_fail(card, i)   # R151 P2-15
			return
		_clear_selection()
		status_text = "潜入 → %s" % engine.cast_infiltrate(i, src, cell)
		_net_send({"type": "action", "act": "spell", "card": card.to_dict(),
				"target": null})
		queue_redraw()
		return
	if card.is_spell() or card.needs_target():
		if not cells.is_empty():
			# 需要目标：必须落在有效目标格（目标单位/格子）上。
			# R117：这里同样走吸附（`_drop_cell`）——判定口径与 `_draw_drag` 的光圈完全同源。
			# R1053：滚球（场地卡 · 选列）也从这里落 —— cells 是整列 6 格，落哪格都只取列号。
			var spell_drop = _drop_cell(pos, cells)
			if spell_drop != null:
				if not engine.can_pay_card(card):
					_energy_fail(card, i)   # R151 P2-15
					return
				_cast_spell(i, spell_drop, card)
			else:
				_say("%s：拖到高亮目标上释放（已取消）" % card.card_name)
			return
		if anywhere and cell != null:
			# R213：目标在**手牌**里（系统升级 / 回收 / 填充）→ 与点击同一入口：只记下标、
			# 下一帧弹选卡页。⚠️ **绝不能**掉进下面的 use_spell —— `use_spell` 对这三张
			# 只有一句「先点手牌里的…」的拒绝文案，联机时还会白发一条 spell 给对手。
			if _hand_target_pick_kind(card) != "":
				_use_hand_card(i)
				return
			if not engine.can_pay_card(card):
				_energy_fail(card, i)   # R151 P2-15
				return
			engine.use_spell(i)
			_net_send({"type": "action", "act": "spell",
					"card": card.to_dict(), "target": null})
			return
		_say("%s：拖到棋盘上释放（已取消）" % card.card_name)
		return
	# 效果卡（R484）：**只在自己半场**启用。
	# ⚠️ 原来这里接受任意格（`cell != null`）—— 效果卡没有目标，拖到敌方后排那排
	# 「打 HP」的格子上松手也照样生效，看起来就像「效果打到了敌人的 HP 上」（用户实测）。
	# 现在与 `_drag_zone_rect` 同源：外框只框自己半场，落点也只认自己半场。
	if cell != null and FieldState.cell_owner(cell.x) == "self":
		if not engine.can_pay_card(card):
			_energy_fail(card, i)   # R151 P2-15
			return
		engine.use_effect(i)
		_net_send({"type": "action", "act": "effect", "card": card.to_dict()})
		return
	if cell != null:
		_say("%s 是效果卡：拖到左侧效果区或自己半场启用（已取消）" % card.card_name)
		return
	_say("%s：拖到棋盘上启用（已取消）" % card.card_name)


func _cast_spell(i: int, cell: Vector2i, card: CardData) -> void:
	## 释放指定目标的技能（点击选目标与拖拽共用）。
	# R76：潜入的两段判定都收在 _infiltrate_src 上 —— 它是「已选盟友」的**唯一标记**。
	# 为 -1 说明这是第一段（还没选盟友），此时**不能**施放，否则会掉进 use_spell 的
	# 单段分支、由引擎自己挑落点（表现为卡片自己跑到前排左边）。
	if card.id == GameEngine.INFILTRATE_ID and _infiltrate_src.x < 0:
		_clear_selection()
		_say("潜入：先点一个己方盟友，再点目的格")
		return
	if card.id == GameEngine.INFILTRATE_ID and _infiltrate_src.x >= 0:
		# 潜入第二段：盟友已选，这里点的是目的格
		var src := _infiltrate_src
		_clear_selection()
		status_text = "潜入 → %s" % engine.cast_infiltrate(i, src, cell)
		_net_send({"type": "action", "act": "spell", "card": card.to_dict(),
				"target": null})
		queue_redraw()
		return
	# R102：双向传送的两段判定同样收在 _swap_src 上（与潜入同套路）。
	if card.id == GameEngine.SWAP_UNITS_ID and _swap_src.x < 0:
		_clear_selection()
		_say("双向传送：先点第一个单位，再点第二个单位")
		return
	if card.id == GameEngine.SWAP_UNITS_ID and _swap_src.x >= 0:
		var sw_a := _swap_src
		_clear_selection()
		status_text = "双向传送 → %s" % engine.cast_swap_units(i, sw_a, cell)
		_net_send({"type": "action", "act": "spell", "card": card.to_dict(),
				"target": null})
		queue_redraw()
		return
	if not engine.can_use_card(card):
		_say("%s：本回合还需先使用 %d 张其他卡（已用 %d）" % [
				card.card_name, GameEngine.WHIRL_BLADE_NEED, engine.state.self_card_plays])
		_clear_selection()
		return
	# R298 合体（9167）：先在场上点了目标 → 只**挂起**并弹出「从卡组选素体」面板。
	# ⚠️ 这里不扣费、不吃手牌：真正的付费在面板确认之后（引擎 cast_merge / merge_pick
	#    的注释）。面板里放弃 = 什么都没发生，不会白丢 1 费 + 一张史诗牌。
	if card.id == GameEngine.MERGE_ID:
		_clear_selection()
		status_text = "合体 → %s" % engine.cast_merge(i, cell)
		queue_redraw()
		return
	_clear_selection()
	engine.use_spell(i, cell)
	_net_send({"type": "action", "act": "spell", "card": card.to_dict(),
			"target": [cell.x, cell.y]})


# ------------------------------------------------------------ 英雄（9023）的弃牌代价

func _try_play_hand_card(i: int, cell: Vector2i, from_pos := Vector2.ZERO) -> void:
	## 手牌落到自己半场空格：普通卡直接上场；
	## 「英雄」这类有额外代价的卡 → 先弹「选择 N 张手牌丢弃」面板，由玩家自己挑。
	var card := engine.state.hand[i]
	var need := engine.discard_cost_of(card)
	if need <= 0:
		_finish_play(i, cell, from_pos)
		return
	var others: int = engine.state.hand.size() - 1
	if others < need:
		_say("%s 需要额外丢弃 %d 张手牌，手牌不足（除它以外只有 %d 张）"
				% [card.card_name, need, others])
		return
	_hero_pick_idx = i
	_hero_pick_cell = cell
	status_text = "英雄的代价：选择 %d 张手牌丢弃" % need
	queue_redraw()   # _sync_pick 会打开全屏选卡页


func _finish_play(i: int, cell: Vector2i, from_pos := Vector2.ZERO) -> void:
	## 手牌上场（无额外代价的普通卡）：清选中 → 放置 → 联机同步。
	_clear_selection()
	var card := engine.state.hand[i]
	# R151 P0-4：武装落位动画的起点 —— 拖拽路径 = 松手时光标；点击路径 = 手牌槽位中心
	if from_pos == Vector2.ZERO:
		from_pos = _hand_rect(i).get_center()
	_place_from = {"pos": from_pos, "card_id": card.id, "at": _now()}
	engine.play_from_hand(i, cell)
	_net_send({"type": "action", "act": "play", "card": card.to_dict(),
			"cell": [cell.x, cell.y]})
	queue_redraw()   # 乌鸦上场会立刻弹出「从弃牌堆选盟友」面板


func _hero_pick_options() -> Array[int]:
	## 可以拿来当代价的手牌下标（不含英雄自己）。
	var out: Array[int] = []
	if _hero_pick_idx < 0:
		return out
	for i in engine.state.hand.size():
		if i != _hero_pick_idx:
			out.append(i)
	return out
func _infiltrate_dst_cells() -> Array[Vector2i]:
	## 潜入（9100）第二段的目的格：全棋盘任意空格，对方后排（移动禁区）除外。
	var out: Array[Vector2i] = []
	for x in FieldState.BOARD_ROWS:
		for y in FieldState.BOARD_COLS:
			var c := Vector2i(x, y)
			if not engine.state.board.has(c)\
					and GameEngine.unit_slot_allowed(c, GameEngine.SIDE_SELF):
				out.append(c)
	out.sort()
	return out


func _foresight_mode_rects() -> Array:
	var bw := 460.0
	var bh := 40.0
	var x := WINDOW_W / 2.0 - bw / 2.0
	var y0 := WINDOW_H / 2.0 - 58.0
	return [Rect2(x, y0, bw, bh), Rect2(x, y0 + bh + 14.0, bw, bh)]


func _draw_foresight_mode() -> void:
	## 预判（9097）二选一面板。
	var rs: Array = _foresight_mode_rects()
	var box := Rect2(rs[0].position.x - 26.0, rs[0].position.y - 54.0,
			rs[0].size.x + 52.0, 168.0)
	UiTheme.draw_panel_bg(self, box)
	draw_rect(box, UiTheme.INK_600, false, 2.0)
	_draw_string_center(_font_bold, UI_FS_LABEL, "预判：选择一个效果（之后本卡消失）",
			Vector2(WINDOW_W / 2, rs[0].position.y - 28), UiTheme.INK_800, -1)
	var labels := [
		"① 从弃牌区选一张费用为 0 的技能卡加入手卡",
		"② 从卡组将一张随机费用不为 0 的技能卡加入手卡",
	]
	for k in 2:
		draw_rect(rs[k], Color("e8e2f4") if k == 0 else Color("e2ecf4"))
		draw_rect(rs[k], Color("7a5ea8") if k == 0 else Color("4a7ea8"), false, 1.5)
		# R472：定宽框里必须用 fit 版，否则「① 从弃牌区选一张费用为 0 的技能卡加入手卡
		#（之后本卡消失）」这种长句会左右探出底色块。
		_draw_string_center_fit(_font, UI_FS_CAPTION, labels[k],
				rs[k].position + rs[k].size / 2.0, rs[k].size.x - 16.0, Color("222222"))


func _on_foresight_mode_click(pos: Vector2) -> void:
	var rs: Array = _foresight_mode_rects()
	for k in 2:
		if (rs[k] as Rect2).has_point(pos):
			engine.foresight_choose(k + 1)
			_clear_selection()
			queue_redraw()
			return
func _recall_mode() -> String:
	## 当前开着的是哪个「从弃牌区取牌」面板：""（无）/ "复活术" / "暗影步"。
	## R108：两套面板同构，只是候选口径不同（复活术仅盟友、暗影步任意卡），
	## 所以共用绘制/点击代码，由本函数分流，**不去改复活术的既有行为**。
	if engine.shadow_step_pending:
		return "暗影步"
	if engine.overhaul_pending:
		return "返修"
	if engine.revive_pending:
		return "复活术"
	return ""


func _recall_pending() -> bool:
	## 任一取牌面板开着（点棋盘/手牌时的模态拦截）。
	return engine.revive_pending or engine.shadow_step_pending or engine.overhaul_pending


func _recall_options() -> Array[int]:
	if engine.shadow_step_pending:
		return engine.shadow_step_options()
	if engine.overhaul_pending:
		return engine.overhaul_options()
	return engine.revive_options()


func _recall_remaining() -> int:
	if engine.shadow_step_pending:
		return engine.shadow_step_remaining
	if engine.overhaul_pending:
		return engine.overhaul_remaining
	return engine.revive_remaining


func _recall_discard_index(idx: int) -> bool:
	if engine.shadow_step_pending:
		return engine.shadow_step_recall(idx)
	if engine.overhaul_pending:
		return engine.overhaul_recall(idx)
	return engine.revive_recall(idx)



# ── R189 全屏选卡页（PickOverlay）─────────────────────────────

func _pick_active_kind() -> String:
	## 当前活跃的选卡场景（"" = 无）。优先级同原小面板的拦截顺序。
	# R752：选卡型工具（万能牌 7009 / 神秘牌 7011）—— 玩家刚在工具栏上点出来的，
	# 排最前：面板一旦打开就不该被别的待选场景抢走（同一时刻不可能有两个）。
	if engine.tool_pick_kind != "":
		return "toolpick"
	if _hero_pick_idx >= 0:
		return "hero"
	# R205：「填充」（9146）也用全屏选卡页 —— 用户口径「使用后应该弹出选择卡界面，
	# 选一张卡变化」。原来靠「再点一张手牌」两段式，手牌被扇形压住时很难点中。
	if _reload_idx >= 0:
		return "reload"
	# R209：系统升级 / 回收也走选卡页（与填充同一套，见 `_build_pick_cfg`）
	if _sys_upgrade_idx >= 0:
		return "sysup"
	if _recycle_idx >= 0:
		return "recycle"
	if engine.wish_pending:
		return "wish"
	if engine.crow_pending:
		return "crow"
	# R766 懊悔（9265）：从弃牌区选一张其他职业卡让它消失。
	if engine.regret_pending:
		return "regret"
	if engine.whale_pending:
		return "whale"
	if engine.endless_pending:
		return "endless"
	if engine.rebirth_pending:
		return "rebirth"
	# R271：创意（8070）回合开始 / 量产型代达罗斯（8074）入场 —— 都是「选一张手卡变化」。
	if engine.creation_pending:
		return "creation"
	if engine.cannonize_pending:
		return "cannonize"
	# R331：惊喜运单（8079）回合开始 —— 候选是**卡组**（与淘汰 9174 同形态）。
	if engine.surprise_pending:
		return "surprise"
	# R761：招募（9264）—— 候选是**三个其他职业的盟友**（引擎在出牌那一刻就摇定了）。
	if engine.recruit_pending:
		return "recruit"
	if _recall_pending():
		return "recall"
	if engine.foresight_pick:
		return "foresight"
	# R292：拒绝命运（9098）改自动结算 → 不再有 "fate" 选卡场景。
	# R298 合体（9167）：场上目标已选 → 弹「从卡组选素体」面板。
	# 放在 focus 之前：合体有自己的待办字段（merge_pending），与专注互斥但不共用面板。
	# R317 淘汰（9174）：从卡组选一张盟友 / 工事变成素体。
	# 与合体互斥但**不共用字段**（各有 pending）：混用会在取消时清错状态。
	if engine.eliminate_pending:
		return "eliminate"
	# R957h 能量物质（9299）：从卡组选一张变成「聚能炮击」（单选面板，R967 两张 → 一张）。
	if engine.energy_matter_pending:
		return "energymatter"
	if engine.merge_pending:
		return "merge"
	if engine.focus_pending:
		return "focus"
	return ""


func _hand_target_pick_kind(card: CardData) -> String:
	## R213：「目标在**手牌**里、靠全屏选卡页挑」的技能 → 选卡页 kind（"" = 不是这类卡）。
	## 这是**唯一判据口**：`_start_drag`（能不能拖）、`_finish_drag`（松手走哪条路）、
	## `_drag_zone_label`（画什么文案）三处共用它，加新卡只改这里。
	## 全量排查（R213）：按 `target_mode in [hand_unit, hand_any]` 筛，只有这三张。
	## 其余选卡页技能（预判 9097 / 拒绝命运 9098 / 警觉 9109 / 返修 9127 / 回响 9102）
	## 都是 `target_mode=none` → 拖到棋盘任意处就走 `use_spell`，本来就能拖，不在此列。
	if card == null:
		return ""
	# R269：轻量化（8068）与系统升级共用 "sysup" 这条手牌改造流（文案按卡名区分）。
	if card.id == GameEngine.SYS_UPGRADE_ID or card.id == GameEngine.HAND_LIGHTEN_ID:
		return "sysup"
	if card.id == GameEngine.RECYCLE_ID:
		return "recycle"
	if card.id == GameEngine.RELOAD_ID:
		return "reload"
	return ""


func _reload_options(skip: int) -> Array:
	## 「填充」的候选 = 手牌里**除它自己以外**的所有卡（业务下标 = 手牌下标）。
	## `skip` = 填充自己那张的手牌下标（调用方传 `_reload_idx` 或刚点的那张）。
	var out: Array = []
	for i in engine.state.hand.size():
		if i != skip:
			out.append(i)
	return out


func _sysup_word(card) -> String:
	## R269：手牌改造类技能的**目标范围文案**（唯一口）。
	## 系统升级 8039 吃「盟友或工事」，轻量化 8068 只吃「盟友」（工事移速恒为 0）。
	if card is CardData and (card as CardData).id == GameEngine.SYS_UPGRADE_ID:
		return "盟友或工事"
	return "盟友"


func _sysup_options(skip: int) -> Array:
	## 「系统升级」（8039）/**「轻量化」**（8068，R269）的候选 =
	## 手牌里**除它自己以外**可改造的卡（业务下标 = 手牌下标）。
	## 与引擎 `_sys_upgrade_hand_card` / `_lighten_hand_card` 的判定同口径 ——
	## 提前把技能 / 场地 / 效果卡滤掉，玩家不会「选了才被拒」（旧点击式常有这个白试）。
	## ⚠️ 两者的差别只在「要不要工事」：轻量化只吃盟友。
	var out: Array = []
	var ally_only := skip >= 0 and skip < engine.state.hand.size() \
			and engine.state.hand[skip].id == GameEngine.HAND_LIGHTEN_ID
	for i in engine.state.hand.size():
		if i == skip:
			continue
		var c: CardData = engine.state.hand[i]
		if ally_only:
			if c.kind == "盟友":
				out.append(i)
			continue
		if c.kind == "盟友" or c.is_fort():
			out.append(i)
	return out


func _recycle_options(skip: int) -> Array:
	## 「回收」（8064）的候选 = 手牌里**除它自己以外**的任意一张卡（不限种类 ——
	## 回收就是把卡换成素体，技能 / 场地卡同样能当目标）。
	var out: Array = []
	for i in engine.state.hand.size():
		if i != skip:
			out.append(i)
	return out


func _build_pick_cfg(k: String) -> Dictionary:
	## 各场景的选卡页配置：cards 与 opts 平行（opts[i] = 网格第 i 张卡的业务下标；
	## focus 例外：opts 存代表卡的 id，确认时按 id 在卡组找第一张）。
	var disc_cards := func(i: int) -> CardData: return engine.state.discard[i]
	match k:
		"hero":
			var hopts := _hero_pick_options()
			return {"kind": k, "short": "英雄的代价", "opts": hopts,
					"title": "英雄的代价：选择 %d 张手牌丢弃" % GameEngine.HERO_DISCARD,
					"note": "点卡选中 / 再点取消；选满后点确认 —— 英雄随即上场",
					"cards": hopts.map(func(i: int) -> CardData: return engine.state.hand[i]),
					"max_sel": GameEngine.HERO_DISCARD,
					"confirm_label": "确认丢弃", "cancel_label": "取消上场"}
		"toolpick":
			# R752：选卡型工具（万能牌 = 抽牌库复制 / 神秘牌 = 3 张随机本职业奖励卡）。
			# 候选在 `begin_tool_pick()` 那一刻就摇定并缓存了（`engine.tool_pick_cards()`），
			# 这里只负责画；opts[i] = 候选下标，确认时原样交回引擎。
			var tp_cards: Array = engine.tool_pick_cards()
			var tp_opts: Array = []
			for tp_i in tp_cards.size():
				tp_opts.append(tp_i)
			var tp_data: TrapData = TrapRepo.load_json().get_trap(engine.tool_pick_id)
			var tp_name := tp_data.trap_name if tp_data != null else "工具"
			if engine.tool_pick_kind == "deck_copy":
				return {"kind": k, "short": tp_name, "opts": tp_opts,
						"title": "%s：从抽牌库选择一张卡复制进手卡（牌库 %d 张）"
								% [tp_name, engine.state.deck.size()],
						"note": "点卡选中，再点确认 —— 复制品费用 0、回合结束消失",
						"cards": tp_cards, "max_sel": 1, "confirm_label": "确认复制",
						"cancel_label": "不使用"}
			# R841 润滑油 7019：候选是**手牌本身**（不是抽牌库），改的是这张卡的当场所价。
			if engine.tool_pick_kind == "hand_down":
				var tp_down := 3
				if tp_data != null:
					tp_down = maxi(1, tp_data.cost_down)
				return {"kind": k, "short": tp_name, "opts": tp_opts,
						"title": "%s：选择一张手牌，它的费用本场 -%d（手牌 %d 张）"
								% [tp_name, tp_down, tp_cards.size()],
						"note": "点卡选中，再点确认 —— 确认后工具才会从工具栏移除",
						"cards": tp_cards, "max_sel": 1, "confirm_label": "确认上油",
						"cancel_label": "不使用"}
			return {"kind": k, "short": tp_name, "opts": tp_opts,
					"title": "%s：从这 3 张里选一张加入手卡" % tp_name,
					"note": "点卡选中，再点确认 —— 本回合它的费用为 0",
					"cards": tp_cards, "max_sel": 1, "confirm_label": "确认",
					"cancel_label": "不使用"}
		"wish":
			# R306 许愿（9168）：从**卡组**选一张卡加入手卡。
			var wopts: Array = engine.wish_options()
			return {"kind": k, "short": "许愿", "opts": wopts,
					"title": "许愿：从卡组选择一张卡加入手卡（卡组 %d 张）"
							% engine.state.deck.size(),
					"note": "点卡选中，再点确认 —— 它立即进入你的手牌（从卡组取走）",
					"cards": wopts.map(func(i: int) -> CardData:
						return engine.state.deck[i]),
					"max_sel": 1, "confirm_label": "确认", "cancel_label": "放弃许愿"}
		"crow":
			var copts: Array = engine.crow_options()
			return {"kind": k, "short": "乌鸦", "opts": copts,
					"title": "乌鸦：选择弃牌堆一张盟友回到手卡（必须选一张）",
					"note": "点卡选中，再点确认 —— 它立即回到你的手牌",
					"cards": copts.map(disc_cards),
					"max_sel": 1, "confirm_label": "确认", "cancel_label": ""}
		"regret":
			# R766 懊悔（9265）：候选只列**其他职业卡**（引擎 `regret_options()` 唯一判据）。
			var gopts: Array = engine.regret_options()
			return {"kind": k, "short": "懊悔", "opts": gopts,
					"title": "懊悔：选择弃牌区一张其他职业卡，让它消失（必须选一张）",
					"note": "点卡选中，再点确认 —— 它本场对战消失（不回手牌、也不进消耗区）",
					"cards": gopts.map(disc_cards),
					"max_sel": 1, "confirm_label": "确认", "cancel_label": ""}
		"whale":
			var wopts: Array = engine.whale_options()
			return {"kind": k, "short": "鲸鱼之怒", "opts": wopts,
					"title": "鲸鱼之怒：从弃牌堆取卡加入手卡（还可取 %d 张）" % engine.whale_remaining,
					"note": "点卡选中，再点确认 —— 它立即回到你的手牌；也可以放弃剩余取牌",
					"cards": wopts.map(disc_cards),
					"max_sel": 1, "confirm_label": "确认", "cancel_label": "不选了（结束取牌）"}
		"endless":
			var eopts: Array = engine.endless_options()
			return {"kind": k, "short": "无尽黑暗", "opts": eopts,
					"title": "无尽黑暗：选择 1 张手牌弃掉（不能不选）→ 之后费用 +%d"
							% GameEngine.ENDLESS_DARK_ENERGY,
					"note": "点卡选中，再点确认 —— 它被弃掉",
					"cards": eopts.map(func(i: int) -> CardData: return engine.state.hand[i]),
					"max_sel": 1, "confirm_label": "确认", "cancel_label": ""}
		"rebirth":
			# R222：新生（9148）—— 候选是全部手牌；确认后目标本场对战消失，
			# 并随机拿一张本职业奖励卡（界面文案由 action 处理器播报）。
			var bopts: Array = engine.rebirth_options()
			return {"kind": k, "short": "新生", "opts": bopts,
					"title": "新生：选择 1 张手牌使其消失（不能不选）→ 之后随机一张本职业奖励卡加入手牌",
					"note": "点卡选中，再点确认 —— 它本场对战消失（不进弃牌区）",
					"cards": bopts.map(func(i: int) -> CardData: return engine.state.hand[i]),
					"max_sel": 1, "confirm_label": "确认", "cancel_label": ""}
		"creation":
			# R271 创意（8070）：候选 = 全部手牌；确认后随机变形成「被改造有额外效果」的卡，
			# 并获得改造：生命 +2。**不能不选**（效果区几张就选几次）。
			var cr_opts: Array = engine.creation_options()
			return {"kind": k, "short": "创意", "opts": cr_opts,
					"title": "创意：选择 1 张手牌，让它变成随机的「被改造有额外效果」卡牌",
					"note": "点卡选中，再点确认 —— 它随机变形，并获得改造：生命 +2",
					"cards": cr_opts.map(func(i: int) -> CardData: return engine.state.hand[i]),
					"max_sel": 1, "confirm_label": "确认变化", "cancel_label": ""}
		"cannonize":
			# R271 量产型代达罗斯（8074）：候选 = 全部手牌；确认后原位变成「聚能炮击」。
			var ca_opts: Array = engine.cannonize_options()
			return {"kind": k, "short": engine.cannonize_src, "opts": ca_opts,
					"title": "%s：选择 1 张手牌，把它变成「聚能炮击」" % engine.cannonize_src,
					"note": "点卡选中，再点确认 —— 它原位变成「聚能炮击」",
					"cards": ca_opts.map(func(i: int) -> CardData: return engine.state.hand[i]),
					"max_sel": 1, "confirm_label": "确认变化", "cancel_label": ""}
		"recall":
			var ropts: Array = _recall_options()
			var rtitle := "复活术：选择弃牌区一张盟友回到手卡（必须选一张）"
			if _recall_mode() == "暗影步":
				rtitle = "暗影步：选择弃牌区一张卡回到手卡（必须选一张）"
			elif _recall_mode() == "返修":
				rtitle = "返修：选择弃牌区一张盟友或工事回到手卡（生命+3）"
			return {"kind": k, "short": _recall_mode(), "opts": ropts,
					"title": rtitle,
					"note": "点卡选中，再点确认 —— 它立即回到你的手牌（还要选 %d 张）"
							% _recall_remaining(),
					"cards": ropts.map(disc_cards),
					"max_sel": 1, "confirm_label": "确认", "cancel_label": ""}
		"foresight":
			var fopts: Array = engine.foresight_options()
			return {"kind": k, "short": "预判", "opts": fopts,
					"title": "预判①：选择弃牌区一张费用为 0 的技能卡（必须选一张，之后本卡消失）",
					"note": "点卡选中，再点确认 —— 它立即回到你的手牌",
					"cards": fopts.map(disc_cards),
					"max_sel": 1, "confirm_label": "确认", "cancel_label": ""}
		"reload":
			# R205：填充（9146）—— 候选是手牌（除它自己），确认后目标原位变成「聚能炮击」。
			var lopts: Array = _reload_options(_reload_idx)
			return {"kind": k, "short": "填充", "opts": lopts,
					"title": "填充：选择一张手牌，把它变成「聚能炮击」",
					"note": "点卡选中，再点确认 —— 它原位变成「聚能炮击」；填充本身 0 费",
					"cards": lopts.map(func(i: int) -> CardData: return engine.state.hand[i]),
					"max_sel": 1, "confirm_label": "确认填充",
					"cancel_label": "取消（不扣费）"}
		"sysup":
			# R209：系统升级（8039）/ R269：轻量化（8068）—— 候选只列可改造的手牌；
			# 确认后就地改造（**本场战斗永久**）。文案按是哪张卡区分。
			var uopts: Array = _sysup_options(_sys_upgrade_idx)
			var ucard = engine.state.hand[_sys_upgrade_idx] \
					if _sys_upgrade_idx >= 0 and _sys_upgrade_idx < engine.state.hand.size() \
					else null
			var u_title := "改造"
			var u_note := "费用 +1 / 力量 +3 / 生命 +6（本场战斗永久），并记一层改造"
			if ucard is CardData:
				u_title = (ucard as CardData).card_name
			if ucard is CardData and (ucard as CardData).id == GameEngine.HAND_LIGHTEN_ID:
				u_note = "费用 -1 / 移动速度 +1（本场战斗永久），并记一层改造"
			return {"kind": k, "short": u_title, "opts": uopts,
					"title": "%s：选择一张手牌（%s）施加「改造」" % [u_title, _sysup_word(ucard)],
					"note": u_note,
					"cards": uopts.map(func(i: int) -> CardData: return engine.state.hand[i]),
					"max_sel": 1, "confirm_label": "确认改造",
					"cancel_label": "取消（不扣费）"}
		"recycle":
			# R209：回收（8064）—— 候选 = 手里任意一张卡（除它自己），目标被换成素体。
			var copts2: Array = _recycle_options(_recycle_idx)
			return {"kind": k, "short": "回收", "opts": copts2,
					"title": "回收：选择一张手牌，把它换成「素体」",
					"note": "目标不限种类；素体带一层改造（1 费 1 攻 / 12 血，回合结束不弃牌）",
					"cards": copts2.map(func(i: int) -> CardData: return engine.state.hand[i]),
					"max_sel": 1, "confirm_label": "确认回收",
					"cancel_label": "取消（不扣费）"}
		"focus":
			# 专注 / 负重减轻（8066，R201）共用本场景：文案按 engine.focus_label 切换。
			# 沿用「卡组合并视图」：同名合并 + ×N 张数角标（整副卡组铺开没法看）。
			var fl := engine.focus_label
			var merged := _merged_deck(engine.state.deck)
			return {"kind": k, "short": fl,
					"opts": merged.map(func(m: Dictionary) -> int: return (m["card"] as CardData).id),
					"title": "%s：从卡组中移除 %d 张卡（本次对战中消失）" % [fl, engine.focus_remaining],
					"note": "点卡选中，再点确认 —— 它从卡组移除（本场对战消失）；已移除的不回收",
					"cards": merged.map(func(m: Dictionary) -> CardData: return m["card"]),
					"counts": merged.map(func(m: Dictionary) -> int: return m["count"]),
					"max_sel": 1, "confirm_label": "确认移除", "cancel_label": "取消%s" % fl}
		"eliminate":
			# R317 淘汰（9174）：候选 = 卡组里的**盟友 / 工事**（下标，不按 id ——
			# 同名卡可能有被改造过的副本，按 id 会改错那一张）。
			var elopts := engine.eliminate_options()
			return {"kind": k, "short": "淘汰",
					"opts": elopts,
					"title": "淘汰：从卡组选一张盟友或工事，把它变成「素体」",
					"note": "变成 1 费 1/3 的「素体」（回合结束不弃牌）；原来的改造不保留",
					"cards": elopts.map(func(i: int) -> CardData: return engine.state.deck[i]),
					"max_sel": 1, "confirm_label": "确认淘汰", "cancel_label": "取消（不改卡组）"}
		"energymatter":
			# R957h 能量物质（9299）：候选 = 卡组**全部卡**（下标，不按 id —— 同名卡可能有
			# 被改造过 / 被库存整理换过的副本，按 id 会改错那一张）。
			# min_sel 0：不选就确认 = 放弃变形（卡面写的是「一张」，0 张也算合法选择）。
			var emopts := engine.energy_matter_options()
			var em_max := GameEngine.ENERGY_MATTER_PICK
			return {"kind": k, "short": "能量物质",
					"opts": emopts,
					"title": "能量物质：从卡组选 %d 张，把它变成「聚能炮击」" % em_max,
					"note": "点卡选中 / 再点取消；选 %d 张，也可以不选直接确认（卡组不变）" % em_max,
					"cards": emopts.map(func(i: int) -> CardData: return engine.state.deck[i]),
					"max_sel": em_max, "min_sel": 0,
					"confirm_label": "确认变形", "cancel_label": "取消变形"}
		"surprise":
			# R331 惊喜运单（8079）：候选 = 卡组**全部**卡（下标，不按 id —— 卡组里可能
			# 有被生产订单 / 自主升级 / 淘汰改过数值的同 id 副本）。
			var sp_opts := engine.surprise_options()
			return {"kind": k, "short": "惊喜运单",
					"opts": sp_opts,
					"title": "惊喜运单：从卡组选一张卡，把它变成一张随机卡并加入手卡",
					"note": "点卡选中，再点确认 —— 它离开卡组，随机卡进手牌（还要选 %d 张）"
							% engine.surprise_remaining,
					"cards": sp_opts.map(func(i: int) -> CardData: return engine.state.deck[i]),
					"max_sel": 1, "confirm_label": "确认变化", "cancel_label": "跳过"}
		"recruit":
			# R761 招募（9264）：候选 = 三个其他职业的盟友各一张（引擎出牌时摇定）。
			# `opts[i]` = 候选下标（与 toolpick 同构：确认时原样交回引擎）。
			var rc_cards: Array = engine.recruit_cards()
			var rc_opts: Array = []
			for rc_i in rc_cards.size():
				rc_opts.append(rc_i)
			return {"kind": k, "short": "招募", "opts": rc_opts,
					"title": "招募：从这 %d 张里选一张加入手卡" % rc_cards.size(),
					"note": "点卡选中，再点确认 —— 它是**其他职业**的盟友，加入你的手牌",
					"cards": rc_cards, "max_sel": 1, "confirm_label": "确认招募",
					"cancel_label": ""}
		"merge":
			# R298 合体（9167）：候选 = 卡组里**所有素体**（8025）。
			# ⚠️ opts 存的是**卡组下标**（不是 id）：卡组里可能同时有未经改造的原版素体
			#    和被生产订单 8048 / 自主升级改过数值的副本 —— 按 id 取第一张会吃错那一只。
			var mopts := engine.merge_deck_options()
			return {"kind": k, "short": "合体",
					"opts": mopts,
					"title": "合体：从卡组选一张「素体」，让它消失",
					"note": "它的力量与生命加到场上的目标身上（本场对战消失，不进弃牌区）",
					"cards": mopts.map(func(i: int) -> CardData: return engine.state.deck[i]),
					"max_sel": 1, "confirm_label": "确认合体", "cancel_label": "取消合体"}
	return {}


func _open_discard_view() -> void:
	## R301（用户口径）：弃牌区点开后**不再是那个居中的窄面板**，改成「选卡页那种全屏窗口」。
	## 实现上直接复用 `PickOverlay` 的排版（整屏半透明罩 + 每行 5 张放大卡 + 垂直滚动 +
	## 底部描述条），只把 cfg 标成 `view_only` —— 于是点卡不选中、「关闭」= 关窗，
	## 与选卡流程的行为差异全部收在 `PickOverlay.is_view()` 里。
	##
	## ⚠️ 顺序 = **先弃的在前**（`state.discard` 原序，不排序不打乱）—— 玩家看得见「哪几张
	##    是被挤掉进弃牌堆的」，与旧面板标题的「从左到右：先弃的在前」同一口径。
	## ⚠️ 不做同名合并：弃牌区每一张都是**独立实例**（可能被生产订单 / 自主升级改过数值），
	##    按 id 合并会把「+N 的那张」并进原卡（与 `_merged_deck` 的理由相同）。
	if _pick == null:
		return
	var n := engine.state.discard.size()
	if n == 0:
		return
	var opts: Array = []
	var cards: Array = []
	for i in n:
		opts.append(i)
		cards.append(engine.state.discard[i])
	_pick.open({
		"kind": "view_discard",
		"short": "弃牌区",
		"view_only": true,
		"title": "弃牌区 %d 张（从左到右：先弃的在前）" % n,
		"note": "",
		"opts": opts,
		"cards": cards,
		"max_sel": 0,
		"confirm_label": "关闭",
		"cancel_label": "",
	})
	status_text = "弃牌区：%d 张（先弃的在前）" % n
	queue_redraw()


func _sync_pick() -> void:
	## 全屏选卡页的驱动器（每帧一次，开销极小）：pending 出现 → 打开；消失 → 关闭；
	## 场景切换 → 重开。回放模式不弹（回放 act 直接结算）。
	if _pick == null or engine == null:
		return
	# R942 缺陷时钟：这张牌挂着「待选」时引擎**故意不切回合**（见 `game_engine._clock_maybe_switch`，
	# 店长实报「先跳过回合再处理效果」）。玩家把选卡页点完、引擎也没有别的待办 → 这里补上那一刀。
	# ⚠️ 必须排在下面几条 early return（浏览窗 / 组合页）**之前**：那些分支会直接 return，
	#    放在后面的话「选完最后一张 → 面板收起」这一帧就补不到，要拖到下一次交互才切回合。
	if engine.clock_pending_hold() and _pick_active_kind() == "" \
			and not engine.has_pending_player_choice():
		engine.clock_flush()
	# R301：全屏**浏览**窗（弃牌区）没有引擎待办 —— 它自己开、自己关。
	# ⚠️ 必须先放行：否则下一步 `_pick_active_kind()` 返回 "" 就会把它每帧关掉。
	if _pick.is_view():
		return
	# R559 组合（传授 8084）：pending 出现 → 打开拖拽组合页（独立于 PickOverlay）。
	if engine.assemble_combo_pending:
		if not _assemble_overlay.visible:
			_assemble_overlay.open(engine, engine.assemble_combo_cards())
			queue_redraw()
		if _combodemo_fill:
			# R559b 出图：预填三槽（0=属性 1=上半 2=下半），看填满态。
			_combodemo_fill = false
			_assemble_overlay.fill_slot(0, 0)
			_assemble_overlay.fill_slot(1, 1)
			_assemble_overlay.fill_slot(2, 2)
			queue_redraw()
		return
	elif _assemble_overlay.visible:
		_assemble_overlay.close()
	var k := _pick_active_kind()
	# R376：候选空了（手牌被抽干 / 被别的东西吃光）→ 立刻落空收掉待选。
	# 否则会开出一个**点不动的空网格**：面板在、没有东西可选、回合也结束不了。
	if k == "endless" and engine.endless_options().is_empty():
		engine.endless_abort()
		return
	if k == "":
		if _pick.is_picking():
			_pick.close()
			queue_redraw()
		return
	if not _pick.is_picking() or _pick.kind() != k:
		if k == "focus":
			_close_zone_panels()   # 专注走选卡页，不再复用卡组浏览面板
		var cfg := _build_pick_cfg(k)
		# R395（用户报「选卡页弹出来、有返回按钮和提示，但没有待选卡，选不了，
		# 回合也结束不了」）：**候选为空就不许开页**。开出来是一个「有壳没卡」的空网格 ——
		# 玩家既选不了、又被 `is_picking()` 挡着收尾，只能退出重进。
		if (cfg.get("cards", []) as Array).is_empty():
			_abort_empty_pick(k)
			return
		_pick.open(cfg)
		queue_redraw()


func _on_assemble_combo_confirmed() -> void:
	## 拖拽组合页「确认组合」：引擎结算（组合卡加入手牌），关页。
	## ⚠️ R562：**关页必须延迟到帧末**。这个信号是在 overlay 的 `_gui_input` 里同步发出的，
	## 当场 `visible = false` 会让 viewport 的鼠标 over 目标留在一个已隐藏的控件上，
	## 之后所有点击都落空（玩家看到的就是「关了界面，什么都点不动」）。
	if engine != null:
		engine.assemble_combo_commit()
	if _assemble_overlay != null:
		_assemble_overlay.close.call_deferred()
	queue_redraw()


func _abort_empty_pick(kind: String) -> void:
	## R395：选卡页的候选**空了**（手牌/卡组在「点了技能」和「开页」之间被吃掉、
	## 或读档恢复出的局面本来就没有可选项）→ 收起待选、说一句原因，**绝不留空网格**。
	## 只收**本场景自己的**那几个下标（引擎侧的 pending 各有自己的「不选了」出口，
	## 不在这里替它们做决定）。
	match kind:
		"toolpick":
			engine.tool_pick_cancel()
			_tool_pick_slot = -1
		"hero":
			_hero_pick_idx = -1
			_hero_pick_cell = Vector2i(-1, -1)
		"reload":
			_reload_idx = -1
		"sysup":
			_sys_upgrade_idx = -1
		"recycle":
			_recycle_idx = -1
	if _pick != null and _pick.is_picking():
		_pick.close()
	_say("没有可选的卡，已自动取消（%s）" % kind)
	status_text = "没有可选的卡 —— 请重新选择要使用的卡"
	queue_redraw()


func _on_pick_confirmed(sel: Array) -> void:
	## 选卡页「确认」的唯一结算口：网格下标 → 业务下标 → 引擎。
	if _pick == null:
		return
	if sel.is_empty():
		# R957h：能量物质（9299）的 min_sel 是 0 —— 「一张都不选」也能按确认，等于放弃变形。
		# 其余场景 min_sel >= 1，确认键在空选时本就点不动，这条分支对它们是死路。
		if _pick.kind() == "energymatter":
			_on_pick_cancelled()
		return
	var k := _pick.kind()
	var opts: Array = _pick.opts()
	match k:
		"hero":
			var drop: Array = sel.map(func(g: int) -> int: return int(opts[g]))
			var i := _hero_pick_idx
			var cell := _hero_pick_cell
			_hero_pick_idx = -1
			var card := engine.state.hand[i]
			if engine.play_hero_from_hand(i, cell, drop) == null:
				_say("%s：代价结算失败，卡仍在手牌" % card.card_name)
			else:
				_clear_selection()
				_net_send({"type": "action", "act": "play", "card": card.to_dict(),
						"cell": [cell.x, cell.y]})
				status_text = "%s 上场：付出代价（丢弃 %d 张手牌）" % [card.card_name, drop.size()]
		"toolpick":
			# R752：确认 → 引擎结算（复制 / 入手 + 费用 0），**成功才摘槽**。
			# 失败（手牌在面板打开后被别的东西塞满之类）→ 工具留在工具栏里。
			var tp_all: Array = engine.tool_pick_cards()
			# R841：**确认前**先把 kind / 数据取下来 —— `tool_pick_confirm()` 成功后会
			# 立刻 `tool_pick_cancel()` 把这两个字段清空，之后再读就永远是空。
			var tp_kind := engine.tool_pick_kind
			var tp_td: TrapData = TrapRepo.load_json().get_trap(engine.tool_pick_id)
			var tp_pick := int(opts[sel[0]])
			var tp_nm := ""
			if tp_pick >= 0 and tp_pick < tp_all.size():
				tp_nm = (tp_all[tp_pick] as CardData).card_name
			var tp_slot := _tool_pick_slot
			_tool_pick_slot = -1
			if engine.tool_pick_confirm(tp_pick):
				if tp_slot >= 0:
					RunState.consume_trap(tp_slot)
					# R958：这件工具用掉了 → 它的候选缓存一起作废，
					# 免得同一槽位换上新的一件神秘牌时继承旧的三张候选。
					engine.clear_tool_offer(tp_slot)
				# R841：hand_down（润滑油）不是「加入手卡」——照抄万能牌那句会告诉玩家
				# 「加入手卡（费用 0）」，其实什么都没加，只是把手里那张改便宜了。
				if tp_kind == "hand_down":
					var tp_down := 3
					if tp_td != null:
						tp_down = maxi(1, tp_td.cost_down)
					status_text = "工具：%s 的费用本场 -%d" % [tp_nm, tp_down]
					_say("「%s」上油了：这张卡在本场战斗中 -%d 费" % [tp_nm, tp_down])
				else:
					status_text = "工具：%s 加入手卡（本回合费用 0）" % tp_nm
					_say("「%s」加入手牌" % tp_nm)
			else:
				status_text = "工具没有生效 —— 栏位保留"
				_say("卡没能进入手牌，工具留在工具栏里")
			_clear_selection()
		"wish":
			# R306 许愿：确认 → 卡组那张进手牌。
			var wi := int(opts[sel[0]])
			var wnm := "?"
			if wi >= 0 and wi < engine.state.deck.size():
				wnm = engine.state.deck[wi].card_name
			if engine.wish_pick(wi):
				status_text = "许愿：%s 从卡组加入手卡" % wnm
			_clear_selection()
		"crow":
			var ci := int(opts[sel[0]])
			var cnm := "?"
			if ci >= 0 and ci < engine.state.discard.size():
				cnm = engine.state.discard[ci].card_name
			if engine.crow_recall(ci):
				status_text = "乌鸦：%s 从弃牌堆回到手牌" % cnm
			_clear_selection()
		"regret":
			var gi := int(opts[sel[0]])
			var gnm := "?"
			if gi >= 0 and gi < engine.state.discard.size():
				gnm = engine.state.discard[gi].card_name
			if engine.regret_pick(gi):
				status_text = "懊悔：弃牌区的「%s」消失" % gnm
			_clear_selection()
		"whale":
			var wi := int(opts[sel[0]])
			var wnm := "?"
			if wi >= 0 and wi < engine.state.discard.size():
				wnm = engine.state.discard[wi].card_name
			if engine.whale_pick(wi):
				status_text = "鲸鱼之怒：%s 从弃牌堆回到手牌" % wnm
			_clear_selection()
		"endless":
			var ei := int(opts[sel[0]])
			var enm := "?"
			if ei >= 0 and ei < engine.state.hand.size():
				enm = engine.state.hand[ei].card_name
			if engine.endless_pick(ei):
				status_text = "无尽黑暗：弃掉 %s → 费用 +%d" % [enm, GameEngine.ENDLESS_DARK_ENERGY]
			else:
				# R376：原来这里静默失败 —— 玩家点了没反应，只会觉得「卡住了」。
				_say("无尽黑暗：这张牌已经不在手牌里了，请重新选一张")
			_clear_selection()
		"rebirth":
			# R222：新生（9148）—— 确认 → 目标手牌消失 + 随机一张本职业奖励卡进手牌。
			var bi := int(opts[sel[0]])
			var bnm := "?"
			if bi >= 0 and bi < engine.state.hand.size():
				bnm = engine.state.hand[bi].card_name
			if engine.rebirth_pick(bi):
				status_text = "新生：%s 消失" % bnm
			_clear_selection()
		"creation":
			# R271 创意（8070）：确认 → 随机变形 + 改造（生命 +2）。
			var cri := int(opts[sel[0]])
			var crnm := "?"
			if cri >= 0 and cri < engine.state.hand.size():
				crnm = engine.state.hand[cri].card_name
			if engine.creation_pick(cri):
				status_text = "创意：%s 随机变形并获得改造：生命 +2" % crnm
			_clear_selection()
		"cannonize":
			# R271 量产型代达罗斯（8074）：确认 → 目标原位变成「聚能炮击」。
			# ⚠️ source 要在 pick 之前抓（pick 成功后 `cannonize_src` 可能已被下一组覆盖）。
			var ca_src: String = engine.cannonize_src
			var cai := int(opts[sel[0]])
			var canm := "?"
			if cai >= 0 and cai < engine.state.hand.size():
				canm = engine.state.hand[cai].card_name
			if engine.cannonize_pick(cai):
				status_text = "%s：%s 变成「聚能炮击」" % [ca_src, canm]
			_clear_selection()
		"recall":
			var ri := int(opts[sel[0]])
			var rnm := "?"
			if ri >= 0 and ri < engine.state.discard.size():
				rnm = engine.state.discard[ri].card_name
			if _recall_discard_index(ri):
				status_text = "%s：%s 从弃牌区回到手牌" % [_recall_mode(), rnm]
			_clear_selection()
		"foresight":
			var fi := int(opts[sel[0]])
			var fnm := "?"
			if fi >= 0 and fi < engine.state.discard.size():
				fnm = engine.state.discard[fi].card_name
			if engine.foresight_pick_card(fi):
				status_text = "预判：%s 回到手卡（本卡已消失）" % fnm
			_clear_selection()
		"reload":
			# R205：确认 → 结算 `cast_reload(填充手牌下标, 目标手牌下标)`。
			# 先抓卡对象（cast 会把填充从手牌拿走），再结算、再补联机消息 —— 与旧两段式同口径。
			var ridx := int(opts[sel[0]])
			var rsrc := _reload_idx
			_reload_idx = -1
			var rl_card: CardData = engine.state.hand[rsrc] \
					if rsrc >= 0 and rsrc < engine.state.hand.size() else null
			if rl_card == null:
				_say("填充：手牌已变化，请重新使用")
			else:
				status_text = "填充 → %s" % engine.cast_reload(rsrc, ridx)
				_net_send({"type": "action", "act": "spell",
						"card": rl_card.to_dict(), "target": null})
			_clear_selection()
		"sysup":
			# R209：确认 → `cast_sys_upgrade(系统升级下标, 目标手牌下标)`。
			# 先抓卡对象（cast 会把它从手牌拿走），再结算、再补联机消息（与填充同口径）。
			var uidx := int(opts[sel[0]])
			var usrc := _sys_upgrade_idx
			_sys_upgrade_idx = -1
			var su_card: CardData = engine.state.hand[usrc] \
					if usrc >= 0 and usrc < engine.state.hand.size() else null
			if su_card == null or (su_card.id != GameEngine.SYS_UPGRADE_ID \
					and su_card.id != GameEngine.HAND_LIGHTEN_ID):
				_say("改造：手牌已变化，请重新使用")
			elif su_card.id == GameEngine.HAND_LIGHTEN_ID:
				# R269：轻量化 → `cast_lighten(轻量化下标, 目标手牌下标)`
				status_text = "轻量化 → %s" % engine.cast_lighten(usrc, uidx)
				_net_send({"type": "action", "act": "spell",
						"card": su_card.to_dict(), "target": null})
			else:
				status_text = "系统升级 → %s" % engine.cast_sys_upgrade(usrc, uidx)
				_net_send({"type": "action", "act": "spell",
						"card": su_card.to_dict(), "target": null})
			_clear_selection()
		"recycle":
			# R209：确认 → `cast_recycle(回收下标, 目标手牌下标)`。
			var ridx2 := int(opts[sel[0]])
			var rsrc2 := _recycle_idx
			_recycle_idx = -1
			var rc_card: CardData = engine.state.hand[rsrc2] \
					if rsrc2 >= 0 and rsrc2 < engine.state.hand.size() else null
			if rc_card == null or rc_card.id != GameEngine.RECYCLE_ID:
				_say("回收：手牌已变化，请重新使用")
			else:
				status_text = "回收 → %s" % engine.cast_recycle(rsrc2, ridx2)
				_net_send({"type": "action", "act": "spell",
						"card": rc_card.to_dict(), "target": null})
			_clear_selection()
		"focus":
			# opts 存的是代表卡 id：按 id 找卡组里第一张（与合并视图口径一致）。
			var cid := int(opts[sel[0]])
			var di := -1
			for q in engine.state.deck.size():
				if engine.state.deck[q].id == cid:
					di = q
					break
			if di < 0:
				_say("%s：牌堆里已经没有这张卡了" % engine.focus_label)
			else:
				var qnm := engine.state.deck[di].card_name
				engine.focus_pick(di)
				if engine.focus_pending:
					status_text = "%s：已移除 %s，还要移除 %d 张" % [
						engine.focus_label, qnm, engine.focus_remaining]
				else:
					status_text = "%s：已移除 %d 张卡，它们本次对战中消失" % [
						engine.focus_label, engine.focus_total]
		"eliminate":
			# R317 淘汰（9174）：确认 → 卡组那张原位变成新素体，**然后**补抽 4 张（R966）。
			var eli := int(opts[sel[0]])
			var elnm := "?"
			if eli >= 0 and eli < engine.state.deck.size():
				elnm = engine.state.deck[eli].card_name
			if engine.eliminate_pick(eli):
				status_text = "淘汰：卡组里的 %s → 「素体」，抽 %d 张" % [
						elnm, engine.eliminate_last_drawn]
			else:
				_say("淘汰：没能选中这张卡（它仍在卡组里）")
			_clear_selection()
		"energymatter":
			# R957h 能量物质（9299）：**单选**（R967 两张 → 一张）→ 选中的那张原位变成「聚能炮击」。
			# opts[i] 是卡组下标；sel 是网格下标数组（max_sel 张），换成业务下标交回引擎。
			# ⚠️ 上限在引擎侧（`ENERGY_MATTER_PICK`）也截一刀，这里多传了也只会变一张。
			var em_idx: Array[int] = []
			for em_g in sel:
				em_idx.append(int(opts[int(em_g)]))
			var em_n: int = engine.energy_matter_pick(em_idx)
			if em_n > 0:
				status_text = "能量物质：卡组 %d 张变成「聚能炮击」，抽 %d 张" % [
						em_n, engine.energy_matter_last_drawn]
				# R968：这里不再 `_say` —— 引擎的 `deck_transform` 已经播报过「A → 聚能炮击」，
				# 再补一句只是同一件事说两遍（且那句排在抽牌动画之后，观感更乱）。
			else:
				_say("能量物质：没有变出任何卡（卡组可能已变化）")
			_clear_selection()
		"surprise":
			# R331 惊喜运单（8079）：确认 → 卡组那张离开卡组，随机奖励卡加入手卡。
			var spi := int(opts[sel[0]])
			var spnm := "?"
			if spi >= 0 and spi < engine.state.deck.size():
				spnm = engine.state.deck[spi].card_name
			if engine.surprise_pick(spi):
				status_text = "惊喜运单：卡组里的 %s → 一张随机卡入手" % spnm
			else:
				_say("惊喜运单：没能选中这张卡（它仍在卡组里）")
			_clear_selection()
		"recruit":
			# R761 招募（9264）：确认 → 那张盟友的独立副本加入手卡。
			var rci := int(opts[sel[0]])
			var rc_all: Array = engine.recruit_cards()
			var rcnm := "?"
			if rci >= 0 and rci < rc_all.size():
				rcnm = (rc_all[rci] as CardData).card_name
			if engine.recruit_pick(rci):
				status_text = "招募：%s 加入手卡" % rcnm
				_say("「%s」加入手牌" % rcnm)
			else:
				_say("招募：卡没能进入手牌（手牌可能已满）")
			_clear_selection()
		"merge":
			# R298 合体（9167）：确认 → 素体**本场消失**（进消耗区）→ 再调 use_spell 真正打出。
			# 付费 / 弃牌 / 出牌计数 / 次元判定全部由 use_spell 统一收尾，这里不重复一遍。
			var mgi := int(opts[sel[0]])
			var mhi := engine.merge_hand_index
			var mcell := engine.merge_cell
			var mnm := "素体"
			if mgi >= 0 and mgi < engine.state.deck.size():
				mnm = engine.state.deck[mgi].card_name
			if engine.merge_pick(mgi):
				var mdet := engine.use_spell(mhi, mcell)
				status_text = "合体：「%s」消失 → %s" % [mnm, mdet]
			else:
				_say("合体：没能选中这张素体（它仍在卡组里）")
			_clear_selection()
	# 累计型（鲸鱼 / 命运 / 取牌 / 专注）确认一张后 pending 可能还在：
	# 候选变了 → 用新 cfg 刷新（标题里的剩余数同步更新）；pending 没了由 _sync_pick 关。
	if _pick.is_picking() and _pick_active_kind() == k:
		_pick.update_cfg(_build_pick_cfg(k))
	queue_redraw()


func _on_pick_cancelled() -> void:
	## 底栏「放弃」按钮（仅 whale / hero / focus 有）。
	## R301：全屏浏览窗的「关闭 / 返回 / Esc / 右键」也走这里 —— 纯查看，不动引擎状态。
	if _pick == null:
		return
	if _pick.kind() == "view_discard":
		_pick.close()
		queue_redraw()
		return
	match _pick.kind():
		"toolpick":
			# R752：取消 = 什么也没发生 —— 工具还在工具栏里（面板里从没摘过槽）。
			engine.tool_pick_cancel()
			_tool_pick_slot = -1
			status_text = "已取消：工具仍在工具栏里（没有消耗）"
			_clear_selection()
		"wish":
			# R990：许愿的「放弃许愿」按钮 —— 此前按钮在、分支没有，点了什么都不发生。
			engine.wish_cancel()
			status_text = "许愿：已放弃（卡组不变）"
			_clear_selection()
		"whale":
			var left := engine.whale_remaining
			engine.whale_skip()
			status_text = "鲸鱼之怒：放弃剩余 %d 张的取牌" % left
			_clear_selection()
		"focus":
			var fc_label := engine.focus_label
			engine.focus_cancel()
			status_text = "%s：已取消剩余的移除" % fc_label
		"eliminate":
			engine.eliminate_cancel()
			status_text = "已取消：卡组不变（照抽 %d 张）" % engine.eliminate_last_drawn
		"energymatter":
			engine.energy_matter_cancel()
			status_text = "已取消：卡组不变（照抽 %d 张）" % engine.energy_matter_last_drawn
		"surprise":
			# R969：惊喜运单的「跳过」—— 卡组原封不动，只放弃剩余份数的变形。
			# 它是这块面板的**逃生口**：候选一旦与 pending 对不上（老存档 / 回放），
			# 没有它玩家会卡在「0 候选 + 没有取消按钮」上，回合永远推进不了。
			engine.surprise_skip()
			status_text = "惊喜运单：跳过剩余的变化（卡组不变）"
			_clear_selection()
		"merge":
			engine.merge_cancel()
			status_text = "已取消：合体仍在手牌（未扣费）"
			_clear_selection()
		"reload":
			_reload_idx = -1
			status_text = "已取消：填充仍在手牌（未扣费）"
			_clear_selection()
		"sysup":
			_sys_upgrade_idx = -1
			status_text = "已取消：系统升级仍在手牌（未扣费）"
			_clear_selection()
		"recycle":
			_recycle_idx = -1
			status_text = "已取消：回收仍在手牌（未扣费）"
			_clear_selection()
		"hero":
			var hnm := engine.state.hand[_hero_pick_idx].card_name
			_hero_pick_idx = -1
			status_text = "已取消：%s 仍在手牌（未付代价）" % hnm
	# pending 已清 → _sync_pick 下一帧关掉 overlay
	queue_redraw()


func _pick_banner_rect() -> Rect2:
	## 选卡页收起态的「查看待选牌」浮条（顶部中央；绘制与点击判定共用）。
	return Rect2(WINDOW_W / 2.0 - 240.0, 74.0, 480.0, 40.0)


func _draw_pick_banner() -> void:
	## 收起态浮条：pending 与选中都还在，点击回到选卡页。
	var r := _pick_banner_rect()
	draw_rect(r, Color(0.14, 0.12, 0.20, 0.95))
	draw_rect(r, Color("ffd27d"), false, 2.0)
	# R479：与选卡页左上角的「看战场」按钮成对 —— 一个收、一个回。
	_draw_string_center(_font_bold, UI_FS_LABEL,
			"查看待选牌：%s（点击继续）" % String(_pick.cfg_short()),
			r.get_center(), Color("ffd27d"), -1)
func _close_zone_panels() -> void:
	## 关掉所有区域浏览面板（专注选完 / 取消后收干净）。
	_effects_visible = false
	_enemy_effects_visible = false
	_relics_visible = false
	_deck_visible = false
	_run_deck_visible = false
	_run_deck_cache = []
	_void_visible = false
	_ee_popup = false   # R197：一并收掉敌方效果开场弹窗
	_zone_page = 0
	_relic_scroll = 0.0
# ── R242：AOE 释放范围预览（纯函数，便于回归）────────────────────

static func spell_aoe_kind(card: CardData) -> String:
	## 这张技能的 AOE 形状（"" = 不是 AOE）。**唯一判据口** —— 与引擎实现逐条对齐：
	##   * "cross" 十字（中心 + 四邻，越界裁剪）：
	##       火球 9007（`_blast(..., radius=1)`，manhattan ≤ 1）/
	##       陨石 9077（`_meteor`）/ 回旋斩 9096（`_whirl_blade`）；
	##   * "row" 一整横行：火墙术 9084（`_fire_wall_spell` 取 target.x）；
	##   加新的 AOE 技能只改这里，绘制与提示都跟着走。
	if card == null:
		return ""
	match card.id:
		GameEngine.FIREBALL_ID, GameEngine.METEOR_ID, GameEngine.WHIRL_BLADE_ID:
			return "cross"
		GameEngine.FIRE_WALL_SPELL_ID:
			return "row"
	return ""


static func spell_aoe_hits_ally(card: CardData) -> bool:
	## 这一发的 AOE **会不会打到自己人**（与引擎一致）：
	##   火球 9007 / 陨石 9077 / 火墙 9084（R247 起不分敌我）= true；
	##   回旋斩 9096 只打敌方 → false（火墙该行还会燃烧，另行 burn 提示）。
	if card == null:
		return false
	return card.id in [GameEngine.FIREBALL_ID, GameEngine.METEOR_ID,
			GameEngine.FIRE_WALL_SPELL_ID]


static func aoe_cells(kind: String, center: Vector2i) -> Array[Vector2i]:
	## AOE 形状 → 具体格集合（棋盘外的不收）。"" / 未知形状按「只有中心格」处理。
	var out: Array[Vector2i] = []
	match kind:
		"row":
			for y in FieldState.BOARD_COLS:
				out.append(Vector2i(center.x, y))
		"cross":
			out.append(center)
			for d: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
				var c: Vector2i = center + d
				if c.x < 0 or c.x >= FieldState.BOARD_ROWS or c.y < 0 or c.y >= FieldState.BOARD_COLS:
					continue
				out.append(c)
		_:
			out.append(center)
	return out


static func aoe_danger(state: FieldState, card: CardData, center: Vector2i) -> Dictionary:
	## 「这一发会不会伤到自己」的**唯一判定口**（绘制与测试共用）。返回：
	##   cells  —— 会被波及的格（浅橙）
	##   own    —— 其中的**己方单位**个数
	##   hp     —— 会不会**伤到我方 HP**（后排被覆盖：空格直接打 HP / 单位死了溢出）
	##   burn   —— 我方单位站在火墙那一行（施放不受伤，但该行燃烧，经过会被灼烧）
	var kind := spell_aoe_kind(card)
	var cells: Array[Vector2i] = aoe_cells(kind, center)
	var info := {"kind": kind, "cells": cells, "own": 0, "hp": false, "burn": false}
	if kind == "" or state == null:
		return info
	var my_back: int = GameEngine.back_row(GameEngine.SIDE_SELF)
	# ⚠️ 回旋斩（9096）也是十字，但**只打敌方** —— 十字里有自己人并不算「波及」，
	# 不能报红（否则玩家会以为这一刀会砍到自己人）。只有「不分敌我」的 AOE 才数自己人。
	if kind != "row" and not spell_aoe_hits_ally(card):
		return info
	for c: Vector2i in cells:
		var p: Placement = state.unit_at(c)
		if p == null or p.owner != GameEngine.SIDE_SELF:
			continue
		info["own"] = int(info["own"]) + 1
	if kind == "row":
		# 火墙（R247 起不分敌我）：站在该行的己方单位**立刻**吃 FIRE_WALL_DMG；
		# 该行同时燃烧，之后移动经过另受灼烧（同一单位合计上限 FIRE_WALL_CAP）。
		# 火墙只打**单位**、不打空格 → 恒不直接掉我方 HP（hp 保持 false）。
		info["burn"] = int(info["own"]) > 0
		return info
	# 不分敌我的真 AOE：覆盖到我方后排行 → 掉的是自己的 HP
	# （火球 `_blast` 会挑最近的**空格**直击 HP；后排单位被击破同样溢出漏 HP）
	for c2: Vector2i in cells:
		if c2.x == my_back:
			info["hp"] = true
			break
	return info


static func shared_shield_target_ok(p: Placement) -> bool:
	## 共享护盾 8069（R269）的**可点目标**判据 —— 与引擎 `_shared_shield()` 的三条拒因
	## 一一对应：只认**己方盟友**，且**还没有这个字段**（敌方 / 工事 / 重复给都会被拒）。
	## 单独抽成 static 是为了让回归能直接钉死它。R287 修复：8069 加卡时漏了下面
	## `_spell_target_cells()` 的分支 → 落进 else = 敌我全列，敌方格子也能点。
	if p == null or p.card == null:
		return false
	return p.owner == GameEngine.SIDE_SELF \
			and p.card.kind == "盟友" \
			and not p.card.has_affix(GameEngine.AFFIX_SHARED_SHIELD)


func _spell_target_cells(card: CardData) -> Array[Vector2i]:
	## 技能的可点目标格：火球术=任意格；击退/龙息=敌方单位；狂暴=己方盟友；其余=战场上所有单位。
	var out: Array[Vector2i] = []
	if card.target_mode == "column":
		# R1053 滚球（9301）：**选列** —— 整列 6 格都亮（点该列任意一格 = 选这一列）。
		# 只有「这一列存在第一个敌人」的列才是合法目标（与引擎 `roll_ball_cells()` 同一口）。
		return engine.roll_ball_cells(GameEngine.SIDE_SELF)
	if card.id == GameEngine.FIREBALL_ID:
		for x in FieldState.BOARD_ROWS:
			for y in FieldState.BOARD_COLS:
				out.append(Vector2i(x, y))
	elif card.id == 9004 or card.id == GameEngine.DRAGON_BREATH_ID \
			or card.id == GameEngine.DODGE_ID or card.id == GameEngine.SPIN_DRAW_ID:
		# R846：闪躲（使敌方单位降力）/ 回转（对目标造成 X 伤）也只列**敌方单位** ——
		# 默认分支会把己方单位一起高亮，点上去引擎只会回一句「需要指定一个敌方单位」。
		for c: Vector2i in engine.state.board:
			if engine.state.board[c].owner == GameEngine.SIDE_OPPONENT:
				out.append(c)
		out.sort()
	elif card.id == GameEngine.FRENZY_ID:
		# 狂暴：只认己方「盟友」（工事/随从以外的单位不可选，敌方单位也不可选）
		for c: Vector2i in engine.state.board:
			var fp: Placement = engine.state.board[c]
			if fp.owner == GameEngine.SIDE_SELF and fp.card.kind == "盟友":
				out.append(c)
		out.sort()
	elif card.id == GameEngine.FOREST_GUARD_ID:
		# 森林守护（9037，R180）：只认己方「盟友」。原走 else 分支会把**工事**也列为
		# 可选目标（高亮可点），但引擎 `_forest_guard` 只认 `kind == "盟友"`、点工事会被拒
		# （用户实测报「森林守护可以以工事为对象使用」）。这里与狂暴 / 加厚装甲同口径，
		# 提前把工事从可选集合里滤掉，别等玩家付了费、点了格子才被拒。
		for c: Vector2i in engine.state.board:
			var gp: Placement = engine.state.board[c]
			if gp.owner == GameEngine.SIDE_SELF and gp.card.kind == "盟友":
				out.append(c)
		out.sort()
	elif card.id == GameEngine.LIFE_CYCLE_ID:
		# 生命循环（9150，R227）：只列**己方盟友**（工事不是盟友 → 不列，
		# 免得玩家点了才被引擎拒；与森林守护 / 狂暴同口径）。已获得的也不再列出。
		for c: Vector2i in engine.state.board:
			var lcp: Placement = engine.state.board[c]
			if lcp.owner == GameEngine.SIDE_SELF and lcp.card.kind == "盟友" \
					and not lcp.life_cycle:
				out.append(c)
		out.sort()
	elif card.id == GameEngine.UPGRADE_ID or card.id == GameEngine.MERGE_ID:
		# 升级 8027（R82）/ 合体 9167（R298）：只列**己方盟友或工事**（合体的目标同样是
		# 「场上一张卡」，而工事也能被改造 —— 与 `_upgrade_unit` / `_field_upgrade_grant`
		# 的受理口径一致）。
		# 必须在这里过滤掉敌方 —— 引擎侧 `_upgrade_unit` 也会拒敌方单位，
		# 但那时玩家已经付了费用、点了格子，提示「只能改造自己的单位」太晚。
		for c: Vector2i in engine.state.board:
			var up: Placement = engine.state.board[c]
			if up.owner == GameEngine.SIDE_SELF \
					and (up.card.kind == "盟友" or up.card.is_fort()):
				out.append(c)
		out.sort()
	elif card.id == GameEngine.ARMOR_PLATE_ID:
		# 加厚装甲 8044（R95，机械之心）：只列**己方盟友**（工事不能选，
		# 与「升级」不同）。同样必须在这里过滤，别等玩家付了费才被拒。
		for c: Vector2i in engine.state.board:
			var ap: Placement = engine.state.board[c]
			if ap.owner == GameEngine.SIDE_SELF and ap.card.kind == "盟友":
				out.append(c)
		out.sort()
	elif card.id == GameEngine.SHARED_SHIELD_ID:
		# 共享护盾 8069（R269，机械之心）：只列**己方盟友**、且**还没有这个字段**的
		# （工事不是随从、敌方不可改造、重复给没意义 —— 三条都与引擎 `_shared_shield()`
		# 的拒因一一对应）。R180 森林守护 9037 踩过同一个坑：落进 else = 敌方单位也
		# 高亮可点，点下去 `use_spell` 先把卡从手牌吃掉，才回一句「只能改造自己的单位」
		# —— 牌白丢。判据见上方的 shared_shield_target_ok()（static，回归直接调）。
		for c: Vector2i in engine.state.board:
			if shared_shield_target_ok(engine.state.board[c]):
				out.append(c)
		out.sort()
	elif card.id == GameEngine.DEMOLISH_ID:
		# 拆解 8049（R97，机械之心）：只列**己方盟友或工事**（与升级同口径）。
		# ⚠️ 必须在这里过滤掉敌方 —— 引擎侧 `_demolish` 也会拒，但那时已付费。
		for c: Vector2i in engine.state.board:
			var dp: Placement = engine.state.board[c]
			if dp.owner == GameEngine.SIDE_SELF \
					and (dp.card.kind == "盟友" or dp.card.is_fort()):
				out.append(c)
		out.sort()
	elif card.id == GameEngine.REORG_ID:
		# 重组 8051（R99，机械之心）：只列**己方盟友或工事**（与升级同口径）。
		for c: Vector2i in engine.state.board:
			var rp: Placement = engine.state.board[c]
			if rp.owner == GameEngine.SIDE_SELF \
					and (rp.card.kind == "盟友" or rp.card.is_fort()):
				out.append(c)
		out.sort()
	elif card.id == GameEngine.TRANSCEND_ID:
		# 超越极限 8053（R99，机械之心）：只列**己方盟友或工事**，且**还没有超负荷**
		# （有了就别列，避免点上去被引擎拒「已拥有超负荷」）。
		for c: Vector2i in engine.state.board:
			var tp: Placement = engine.state.board[c]
			if tp.owner == GameEngine.SIDE_SELF \
					and (tp.card.kind == "盟友" or tp.card.is_fort()) \
					and not tp.card.has_affix(GameEngine.AFFIX_OVERLOAD):
				out.append(c)
		out.sort()
	elif card.id == GameEngine.REBOOT_ID:
		# 重启 8054（R100，机械之心）：只列**己方盟友或工事**（与升级同口径）。
		for c: Vector2i in engine.state.board:
			var rp: Placement = engine.state.board[c]
			if rp.owner == GameEngine.SIDE_SELF \
					and (rp.card.kind == "盟友" or rp.card.is_fort()):
				out.append(c)
		out.sort()
	elif card.id == GameEngine.BLADE_GIFT_ID:
		# 辅助刃 9164（R291，机械之心）：只列**己方盟友**（工事不是「盟友」）。
		for bgc: Vector2i in engine.state.board:
			var bgp: Placement = engine.state.board[bgc]
			if bgp.owner == GameEngine.SIDE_SELF and bgp.card.kind == "盟友":
				out.append(bgc)
		out.sort()
	elif card.id == GameEngine.DUPLICATE_ID:
		# 复制术 9165（R291，机械之心）：己方盟友或工事。
		# ⚠️ 落进下面的 else 会敌我全列 —— 玩家能点敌人，付费后才发现「不能被复制」。
		for dpc: Vector2i in engine.state.board:
			var dpp: Placement = engine.state.board[dpc]
			if dpp.owner == GameEngine.SIDE_SELF \
					and (dpp.card.kind == "盟友" or dpp.card.is_fort()):
				out.append(dpc)
		out.sort()
	elif card.id == GameEngine.BREAKTHROUGH_ID \
			or card.id == GameEngine.IMPACT_CANNON_ID:
		# 集中突破 9162 / 冲击炮 9163（R290，机械之心）：只列**敌方**单位。
		# ⚠️ 两张都是「对一个敌人造成伤害」，落进下面的 else 会把己方单位也高亮 ——
		#    玩家能点自己人、付费后才挨一发（R287 共享护盾 8069 踩过同一个坑）。
		for c: Vector2i in engine.state.board:
			var bp: Placement = engine.state.board[c]
			if bp.owner == GameEngine.SIDE_OPPONENT:
				out.append(c)
		out.sort()
	elif card.id == GameEngine.FIRE_WALL_SPELL_ID:
		# 火墙术：任意一条横行都能烧 → 全棋盘任意格都可点（点该行任一格即选中整行）
		for x in FieldState.BOARD_ROWS:
			for y in FieldState.BOARD_COLS:
				out.append(Vector2i(x, y))
	elif card.id == GameEngine.ICE_WALL_SPELL_ID:
		# 冰墙术：目标是自己半场的一条横行 → 自己半场（下 3 行）的任一格都可点
		for x in range(FieldState.OPPONENT_ROWS, FieldState.BOARD_ROWS):
			for y in FieldState.BOARD_COLS:
				out.append(Vector2i(x, y))
	elif card.id == GameEngine.IRON_FENCE_SPELL_ID:
		# 坚固围栏（原「在启动了」，R217 改名）：在自己半场选一格召唤铁栅栏 → 只列出自己半场的空格
		for x in range(FieldState.OPPONENT_ROWS, FieldState.BOARD_ROWS):
			for y in FieldState.BOARD_COLS:
				var c := Vector2i(x, y)
				if not engine.state.board.has(c):
					out.append(c)
	elif card.id == GameEngine.SWAP_UNITS_ID:
		# 双向传送（8061，R102）：第一段 = 场上**任意单位**（敌我皆可）；
		# 第二段的可选集合在 _on_board_click 里按「除已选那个」现算。
		for c: Vector2i in engine.state.board:
			out.append(c)
		out.sort()
	elif card.id == GameEngine.INFILTRATE_ID:
		# 潜入：第一段只认己方「盟友」（工事不能动）；第二段目的格另给
		for c: Vector2i in engine.state.board:
			var ip: Placement = engine.state.board[c]
			if ip.owner == GameEngine.SIDE_SELF and ip.card.kind == "盟友":
				out.append(c)
		out.sort()
	elif card.id == GameEngine.WHIRL_BLADE_ID:
		# 回旋斩：十字中心格 = 全棋盘任意格（只有敌方单位吃伤害）
		for x in FieldState.BOARD_ROWS:
			for y in FieldState.BOARD_COLS:
				out.append(Vector2i(x, y))
	elif card.id == GameEngine.METEOR_ID:
		# 陨石术：十字范围不分敌我 → 全棋盘任意格都能砸（含空格：打后排放 HP）
		for x in FieldState.BOARD_ROWS:
			for y in FieldState.BOARD_COLS:
				out.append(Vector2i(x, y))
	elif card.id == GameEngine.NOTE_FA_ID or card.id == GameEngine.NOTE_SOL_ID:
		# Fa / Sol（音符，R826）：主目标只能点敌方单位（Fa 打 18 溅射、Sol 眩晕 + AOE）——
		# 落进 else 会把己方单位也高亮，点下去才被引擎拒「没有敌方目标」。
		for c: Vector2i in engine.state.board:
			var np: Placement = engine.state.board[c]
			if np.owner == GameEngine.SIDE_OPPONENT:
				out.append(c)
		out.sort()
	elif card.id == GameEngine.GOLEM_SPELL_ID:
		# 魔像术：在自己半场选一格召唤魔像 → 只列出自己半场的空格
		for x in range(FieldState.OPPONENT_ROWS, FieldState.BOARD_ROWS):
			for y in FieldState.BOARD_COLS:
				var gc := Vector2i(x, y)
				if not engine.state.board.has(gc):
					out.append(gc)
	else:
		for c: Vector2i in engine.state.board.keys():
			out.append(c)
	return out


func _on_board_click(cell: Vector2i) -> void:
	# **R71：只能在「我方回合」操作我方单位。**
	# 原来这里没有任何回合门禁 → 敌方 AI 正在行动时，玩家仍能点选/移动/攻击自己的单位，
	# 于是「AI 动到一半被我抢走操作权」，看起来就像 AI 在错误地操作我方没行动过的单位。
	# 放在函数最前面：技能选目标、点手牌上场等后续分支都一并被挡住（它们也全是玩家操作）。
	if engine == null or engine.over:
		return
	# R77：鸭语耳环自动出牌播送中 —— 玩家不能插手，否则会跟自动出牌抢手牌/格子。
	if engine.earring_autoplay_active():
		_say("鸭语耳环正在自动出牌，等它出完（%d 张）" % engine.earring_played)
		return
	if engine.current_side != GameEngine.SIDE_SELF:
		_say("现在是敌方回合，等对手行动完再操作自己的单位")
		return
	# R404 涂装机器人 8080：入场后等玩家在**场上**点一个己方单位（不是技能选目标那套）。
	# 与 spell_pending 互斥 —— 它由引擎的入场效果直接挂起，玩家当时并没有在选技能。
	if engine.paint_pending:
		if engine.paint_options().has(cell):
			if engine.paint_pick(cell):
				status_text = "涂装机器人：那只单位变成了一只随机机械之心单位"
			else:
				status_text = "涂装机器人：这次没能变成（没有可变成的单位）"
		else:
			status_text = "涂装机器人：请点一个己方单位（右键放弃）"
		queue_redraw()
		return
	# 技能选目标模式
	if spell_pending >= 0:
		var sp_card: CardData = engine.state.hand[spell_pending]
		if spell_targets.has(cell):
			var idx := spell_pending
			# 潜入（9100）两段操作：第一段点己方盟友 → 第二段点目的格空格
			if sp_card.id == GameEngine.INFILTRATE_ID and _infiltrate_src.x < 0:
				_infiltrate_src = cell
				spell_targets = _infiltrate_dst_cells()
				if spell_targets.is_empty():
					_clear_selection()
					status_text = "潜入：没有可去的空格，技能仍在手牌"
				else:
					status_text = "潜入：再点一个空格作为目的地（右键取消）"
				queue_redraw()
				return
			# 双向传送（8061，R102）两段操作：第一段点单位甲 → 第二段点单位乙
			if sp_card.id == GameEngine.SWAP_UNITS_ID and _swap_src.x < 0:
				_swap_src = cell
				# 第二段的可选集合 = 场上**除它以外**的所有单位（敌我皆可），但
				# R285：换完会有人落进对方后排的配对**不给点**（唯一判据 swap_pair_allowed）
				spell_targets = []
				for c: Vector2i in engine.state.board:
					if c != cell and engine.swap_pair_allowed(cell, c):
						spell_targets.append(c)
				spell_targets.sort()
				var picked: Placement = engine.state.unit_at(_swap_src)
				if spell_targets.is_empty():
					_clear_selection()
					status_text = "双向传送：没有能换的单位"
				else:
					status_text = "双向传送：已选 %s，再点另一个单位交换位置（右键取消）" % \
							picked.card.card_name
				queue_redraw()
				return
			_cast_spell(idx, cell, sp_card)
		else:
			_clear_selection()
			status_text = "已取消目标选择，技能仍在手牌"
		return
	# 已选中我方单位：执行移动 / 攻击 / 打 HP
	if selection != null and selection[0] == "board":
		var src: Vector2i = selection[1]
		# 再点自己一次 = 主动发动（熊 8004「回春」）
		if cell == src and engine.can_activate(src, GameEngine.SIDE_SELF):
			engine.activate(src, GameEngine.SIDE_SELF)
			_clear_selection()
			_net_send({"type": "action", "act": "activate", "args": [[src.x, src.y]]})
			return
		if hp_targets_arr.has(cell):
			_clear_selection()
			engine.attack_hp(src, cell)
			_net_send({"type": "action", "act": "hp",
					"args": [[src.x, src.y], [cell.x, cell.y]]})
			return
		if attack_targets_arr.has(cell):
			_clear_selection()
			engine.attack(src, cell)
			_net_send({"type": "action", "act": "attack",
					"args": [[src.x, src.y], [cell.x, cell.y]]})
			return
		if move_targets.has(cell):
			engine.move(src, cell)
			_net_send({"type": "action", "act": "move",
					"args": [[src.x, src.y], [cell.x, cell.y]]})
			var moved := engine.state.unit_at(cell)
			if moved != null and not moved.tapped:
				_select_board(cell)  # 已移动：只剩攻击或放弃
			else:
				_clear_selection()
			return
		# R748（用户口径）：点**自身**（既不是主动发动、也不是枭熊原地起跳）= 什么都不发生。
		# 原来这里会掉进下面「另一个己方单位 → 切换选中」，而那条以 `_pass_moved_pending()`
		# 开头 —— 移动后手一抖点到自己，这一记攻击就被永久作废；`_cancel_armed` 时点自己
		# 还会真的走「第二次点击 = 取消」。两条都不该由「点自己」触发。
		if cell == src:
			return
		# 落到这里 = 没点中任何有效目标（空格 / 打不到的敌人）——
		# 说明可做的事，然后按「切换选中 / 上膛 / 取消」处理。
		var sel_p := engine.state.unit_at(src)
		var reachable: bool = hp_targets_arr.size() + attack_targets_arr.size() + move_targets.size() > 0
		# ── R118：点到的若是**另一个还能被选中的己方单位** → 这是「切换选中」，
		#    不是误点空位 —— 保持老语义一步到位（并放弃已移动单位的攻击）。──
		var nxt := engine.state.unit_at(cell)
		if nxt != null and nxt.owner == GameEngine.SIDE_SELF and not nxt.tapped:
			_pass_moved_pending()
			_select_board(cell)
			status_text = "%s：绿色=移动 红色=攻击 深红=打HP" % nxt.card.card_name
			return
		# ── R118：其余（空格 / 打不到的敌人）都算「空位」，**第一次点只上膛** ──
		# 已移动未攻击的单位，「取消」= 就地横置、这一击**永久作废**且不可逆。
		# 用户口径：「不应该直接取消攻击，而是在第二次点击才取消，这个状态点击目标
		# 卡片依然可以攻击」。所以第一次只把选区标记成「待取消」：选区、绿色移动格、
		# 红色攻击格、深红 HP 格**一个都不动** → 这时点红/深红目标照样打出去；
		# 再点一次空位才真的取消。右键 / Esc 仍是一步取消。
		if _cancel_armed:
			_cancel_armed = false
			var pend := _pass_moved_pending()
			var pend_name := ""
			if pend > 0 and sel_p != null:
				pend_name = sel_p.card.card_name
			_clear_selection()
			status_text = "已取消选择"
			# R462：多动单位结束这一轮 ≠ 打完收工 —— 明确告诉玩家「还能再来一轮」，
			# 否则会以为这一取消把整回合的行动都作废了。
			if pend == 2:
				status_text = "%s 结束这一轮，还能再行动一次（重新点它继续）" % pend_name
			elif pend == 1:
				status_text = "%s 放弃攻击，本回合横置" % pend_name
			return
		_cancel_armed = true
		# ⚠️ 消息长度受顶栏 StatusLabel 限制（310px，超了会省略尾部）：
		#    只写到「取消」为止，「点红/深红仍可攻击」由**留着的红格**自己说明。
		if sel_p != null and reachable:
			_say("%s 到不了那里 · 再点空位=取消" % sel_p.card.card_name)
		else:
			_say("再点空位=取消选择")
		return
	# 已移动未攻击的单位：非攻击操作 = 放弃攻击（横置）
	_pass_moved_pending()
	# 点自己半场空格 + 手牌选中 → 上场（分步给失败原因）
	var p := engine.state.unit_at(cell)
	if selection != null and selection[0] == "hand":
		var i: int = selection[1]
		var card := engine.state.hand[i]
		# R484：**效果卡不是单位**，点格子不能把它摆上场。
		# 原来这里没有这一条 → 直接掉进下面 `if not card.is_spell()` 的放置分支，
		# `play_from_hand` 把 kind="效果" 的卡当随从放进 board（用户实测：场上多出
		# 一张「智慧喷涌」，还带着未横置的就绪光环、卡面标着「效果」）。
		# 口径与拖拽一致：**自己半场**点一下 = 启用（等于「拖到棋盘任意处启用」）；
		# 敌方半场（含敌方后排那排「打 HP」的格）点一下 = 提示 + 取消选中。
		if card.is_curse():
			# R485：诅咒卡（疲惫 9149 / 麻痹 9185）**没有场上实体**，点格子不是放置。
			# 原来这里没有分支 → 掉进随从分支，被引擎 R484 闸门拒掉，提示却是
			# 「不是单位，不能作为单位上场（效果卡走效果区）」—— 文案把人指到错的地方。
			# 口径与拖拽一致：诅咒拖到棋盘上 = 打出（无效果）。
			_say("%s 是诅咒：拖到棋盘上即可打出（已取消选中）" % card.card_name)
			_clear_selection()
			return
		if card.is_effect():
			if FieldState.cell_owner(cell.x) != "self":
				_say("%s 是效果卡：拖到左侧效果区或自己半场启用（已取消选中）" % card.card_name)
				_clear_selection()
			elif not engine.can_pay_card(card):
				_energy_fail(card, i)   # R151 P2-15
				_clear_selection()
			else:
				engine.use_effect(i)
				_net_send({"type": "action", "act": "effect", "card": card.to_dict()})
				_clear_selection()
				status_text = "%s：已放入效果区，持续生效" % card.card_name
				queue_redraw()
			return
		if card.is_field():
			# R277（安卓触屏）：场地卡**允许落在已有单位 / 已有场地的格子**上 ——
			# 场地不是单位，两套数据互不影响（引擎 set_field 顶掉同格旧场地）。
			# 原来这里直接掉进下面「占用格拒绝」的随从分支 → 手机上「点卡 → 点格子」
			# 在有己方单位的格子上永远提示「那格已有 X，换一格放置」；
			# 而拖拽路径（_own_place_cells → _field_place_cells）本来就是对的。
			# 现在两条路径**同源**：合法格一律问 `_field_place_cells`（内部再问引擎）。
			if not _field_place_cells(card).has(cell):
				# R321（用户口径）：点了不正确的对象 → **取消选中手里的牌**
				# （原来是「只提示、卡还举着」，玩家会以为点了没反应）。
				_say("%s：这一格放不了场地（已取消选中）" % card.card_name)
				_clear_selection()
			elif not engine.can_pay_card(card):
				_energy_fail(card, i)   # R151 P2-15
			else:
				_try_play_hand_card(i, cell)
			return
		if not card.is_spell():
			# 带「交换」字段的卡（R101）可以落在己方已有单位上 → 顶回手；R494 结合者
			# （9221）也能落 → 破坏原单位并吸收；其余占用格拒绝
			if p != null and not engine.fence_merge_target(cell, card) \
					and not (card.has_affix(GameEngine.AFFIX_SWAP) \
					and p.owner == GameEngine.SIDE_SELF) \
					and not (card.id == GameEngine.BINDER_ID \
					and p.owner == GameEngine.SIDE_SELF):
				_say("那格已有 %s（已取消选中）" % p.card.card_name)
				_clear_selection()
			elif FieldState.cell_owner(cell.x) != "self":
				_say("%s 只能放到自己半场（下 3 行）（已取消选中）" % card.card_name)
				_clear_selection()
			elif not engine.can_pay_card(card):
				_energy_fail(card, i)   # R151 P2-15
			else:
				_try_play_hand_card(i, cell)   # 英雄要先付「弃 4 张」的代价
				return
		else:
			# 技能卡：选中它只是「准备」，真正施放要**再点一次手牌上的它**。
			# 点棋盘格不算目标确认 → 取消选中（R321 用户口径）。
			_say("%s 是技能：再点一次手牌上的它才能选目标（已取消选中）" % card.card_name)
			_clear_selection()
		return
	# 选中战场单位
	if p != null and p.owner == GameEngine.SIDE_SELF and not p.tapped:
		_select_board(cell)
		status_text = "%s：绿色=移动 红色=攻击 深红=打HP" % p.card.card_name
		return
	_clear_selection()
	status_text = ""


func _on_right_click() -> void:
	# R663：拖陷阱途中右键 / 触屏长按 = 取消（不消耗，槽里的东西还在）。
	if _trap_drag_slot >= 0 or _trap_press_slot >= 0:
		_cancel_trap_drag()
		queue_redraw()
		return
	# R752：使用型工具已上膛（槽上盖着「使用」）→ 右键 = 收起那层罩层，什么都不用。
	if _tool_use_arm >= 0:
		_tool_use_arm = -1
		_tool_use_until = 0
		_say("已收起「使用」—— 工具还在工具栏里")
		queue_redraw()
		return
	_cam_cancel()                  # R288：右键取消 = 玩家要自己看，演出让位
	# R197：敌方效果开场弹窗开着 → 右键只关弹窗
	if _ee_popup:
		_ee_popup = false
		queue_redraw()
		return
	# R404 涂装机器人：右键 = 放弃这次变化（卡面没有「必须选」，与合体面板同口径）
	if engine.paint_pending:
		engine.paint_cancel()
		status_text = "涂装机器人：已放弃这次变化"
		queue_redraw()
		return
	# 乌鸦的回手面板：必须选一张（不接受取消）
	if engine.crow_pending:
		_say("乌鸦：必须从弃牌堆选择一张盟友回到手牌")
		return
	# R766 懊悔的消失面板：同样必须选一张（不接受取消）
	if engine.regret_pending:
		_say("懊悔：必须从弃牌区选择一张其他职业卡")
		return
	# 鲸鱼之怒的取牌面板：右键 = 放弃剩余的取牌（本效果可选）
	if engine.whale_pending:
		engine.whale_skip()
		status_text = "鲸鱼之怒：放弃剩余取牌"
		queue_redraw()
		return
	# 无尽黑暗 9114（R70）：**不能不选** → 右键/Esc 只提示，不取消（与乌鸦同款）
	if engine.endless_pending:
		_say("无尽黑暗：必须从手牌里选一张弃掉（不能不选）")
		return
	# 新生 9148（R222）：**不能不选** → 右键/Esc 只提示，不取消（与无尽黑暗同款）
	if engine.rebirth_pending:
		_say("新生：必须从手牌里选一张使其消失（不能不选）")
		return
	# 取牌面板：必须选一张（不接受取消）
	if _recall_pending():
		_say("%s：必须从弃牌区选择一张卡回到手牌" % _recall_mode())
		return
	# 专注（9122）/ 负重减轻（8066，R201）：右键 = 取消剩余的移除（已移除的**不回收**，它们已经消失了）
	if engine.focus_pending:
		var rc_label := engine.focus_label
		engine.focus_cancel()
		_close_zone_panels()
		status_text = "%s：已取消剩余的移除" % rc_label
		queue_redraw()
		return
	if engine.foresight_mode:
		_say("预判：必须选择一个效果")
		return
	if engine.foresight_pick:
		_say("预判：必须从弃牌区选择一张费用为 0 的技能卡")
		return
	# 英雄的弃牌代价面板：右键 = 取消支付（卡留在手牌）
	if _hero_pick_idx >= 0:
		var hero_nm := engine.state.hand[_hero_pick_idx].card_name
		_hero_pick_idx = -1
		status_text = "已取消：%s 仍在手牌（未付代价）" % hero_nm
		queue_redraw()
		return
	_pass_moved_pending()  # 右键取消 = 已移动单位放弃攻击（横置）
	var pick_src := _picked_src()   # R102：两段式技能「已选的第一个单位」（潜伏/双向传送共用）
	_clear_selection()
	if pick_src.x >= 0 and engine.state.board.has(pick_src):
		# 明确告诉玩家"取消的是哪一个" —— 否则金黄标记消失后不知道刚才点的是谁。
		status_text = "已取消：%s 的选择已撤销，技能仍在手牌（右键取消）" % \
				engine.state.board[pick_src].card.card_name
	else:
		status_text = "已取消"


func _clear_hover_state() -> void:
	## 清空全部悬停态（左侧信息栏 + 状态栏提示 + 道具浮动说明）。
	_hover_card = null
	_hover_pl = null
	_hover_hand = -1
	_hover_zone_rect = Rect2()   # R614：跟着一起清，否则浮窗会留在屏幕上
	_hover_relic_tip = ""
	# R782：工具说明跟着一起收；只在「本来挂着」时重绘一次 ——
	# 本函数每次鼠标移动都会走，无条件 queue_redraw 会把安卓的节流重绘打回每帧。
	var had_tool_tip: bool = _tool_tip_slot >= 0
	_tool_tip_slot = -1
	if had_tool_tip:
		queue_redraw()
	_hover_mention = {}          # R302：提及浮窗跟着一起收


func _hover_purge_stale() -> void:
	## R294：悬停缓存可能已经**过期** —— 手牌出掉 / 弃掉 / 洗回之后，
	## `_hover_hand` 指的那个位置上已经不是原来那张卡了。
	## 不清掉的话左栏会一直停在「刚刚打出去的那张」，点别的卡也不换描述。
	## ⚠️ 只清**手牌**那一份（`_hover_hand >= 0` 才判）：战场单位 / 场地 / 区域面板的
	##    悬停不带下标，别误伤（那几类由 `_on_hover` 每次重算）。
	if engine == null or _hover_card == null or _hover_hand < 0:
		return
	if _hover_hand >= engine.state.hand.size() \
			or engine.state.hand[_hover_hand] != _hover_card:
		_hover_card = null
		_hover_hand = -1


func _hover_covered() -> bool:
	## R121：当前有没有「满屏覆盖层」压住了道具栏 / 棋盘。
	##   * `UiGate` 登记的外部覆盖层（奖励悬浮窗等跨场景面板）；
	##   * 战斗内自带的全屏面板：地图总览 / 道具浏览 / 对局记录。
	## 它们的共同点：鼠标坐标仍落在下层元素上，但玩家看不见 —— 此时再按鼠标位置
	## 弹说明，就会出现「看不见道具栏却在它上面弹出悬浮效果」（R121 用户报告）。
	## ⚠️ **不含** `_effects_visible` / `_enemy_effects_visible` / `_deck_visible` /
	##    `_run_deck_visible` —— 那些区域面板里的卡是**要**悬停查看的，
	##    由 `_on_hover` 的 ⓪ 分支单独处理，别在这里误杀。
	##    （弃牌区 R301 起改成 PickOverlay 全屏窗 —— 它自己是 Control、直接吃掉鼠标事件，
	##      `_on_hover` 根本收不到，因此也不需要在这里列。）
	if UiGate.blocked():
		return true
	if _reward_panel != null and _reward_panel.is_open():
		return true
	return _map_visible or _relics_visible or _log_visible


func _on_hover(pos: Vector2) -> void:
	## 悬停任何有信息的卡（战场/手牌/费用区/弃牌区）→ 左侧信息栏 + 状态栏。
	## 操作反馈保护期只保护状态栏文字；信息栏始终跟随悬停。
	## 英雄的弃牌代价面板、以及 R121 的各类满屏覆盖层：都不跟手牌/棋盘
	## （面板挡在上面，避免信息栏乱跳、避免在看不见的道具栏上弹说明）。
	_mouse_ui = pos            # R391：自绘按钮的 hover 判定要读它
	if _hero_pick_idx >= 0 or _hover_covered():
		_clear_hover_state()
		return
	# R302：左栏本身是「可停留区」—— 鼠标从手牌滑进左栏时**不清卡**，否则要悬停
	# 「提及」那两个字的一瞬间左栏已经空了，根本没东西可悬停。提及判定排在最前。
	if _info_panel_rect().has_point(pos):
		_hover_mention = {}
		_tool_tip_slot = -1   # R782：进左栏 = 离开工具槽，说明面板跟着收（这里没走 _clear_hover_state）
		for h: Dictionary in _mention_hits:
			if (h["rect"] as Rect2).has_point(pos):
				_hover_mention = h
				break
		return
	_hover_mention = {}
	_clear_hover_state()
	var tip := ""
	# ⓪ 区域浏览面板（效果区 / 敌方效果区 / 弃牌区）开着时：面板盖住了棋盘与手牌，
	#    只认面板里的卡 → 悬停哪张就在左侧信息栏看哪张，面板空白处什么都不显示。
	var zp := _zone_panel_cards()
	if not zp.is_empty():
		var zl := _zone_panel_layout(zp.size())
		for i in zp.size():
			# R155 分页：非当前页的卡（矩形落在面板外）不响应悬停
			var zr := _zone_card_rect(i, zl)
			if zr.position.y < float(zl["py"]) + 30.0 or zr.end.y > float(zl["py"]) + float(zl["ph"]) - 30.0:
				continue
			if zr.has_point(pos):
				var zc: CardData = zp[i]
				_hover_card = zc
				_hover_zone_rect = zr   # R614：解释浮窗要贴这张卡画
				if Time.get_ticks_msec() >= _status_hold_until:
					status_text = "%s 费用%d（效果见左侧）" % [zc.card_name,
							engine.cost_of(zc)]
				return
		return
	# ① 战场单位（双方都可查看）
	for cell: Vector2i in engine.state.board:
		var rect := _cell_rect(cell)
		if rect.has_point(pos):
			var p: Placement = engine.state.board[cell]
			_hover_card = p.card
			_hover_pl = p
			tip = "%s 力%d 生%d 程%d 速%d" % [p.card.card_name,
					p.effective_power(), p.health, p.effective_range(), p.effective_speed()]
			# R68：冰封 / 禁足是看不见的状态，悬停时直接说明「为什么它动不了」
			if p.frozen:
				tip += "　❄ 冰封（本回合不能行动）"
			elif p.rooted > 0:
				tip += "　⊥ 禁足（不能移动，仍可攻击）"
			# R654：眩晕此前在悬停提示里也是缺的（只有左侧信息栏有），一并补上。
			if p.stun_left > 0:
				tip += "　💫 眩晕（下回合不能行动）"
			# R122：沉睡有**两个**递减口 —— 自己的回合结束 -1（回合口）、每次受伤 -1
			#（受伤口）。写清「还剩几点」，玩家才知道该不该现在就打。
			# R122：沉睡有**两个**递减口 —— 自己的回合结束 -1（回合口）、每次受伤 -1
			#（受伤口）。写清「还剩几点」，玩家才知道该不该现在就打。
			if p.sleep_left > 0:
				tip += "　💤 沉睡（还剩 %d：自己的回合结束 -1，受到伤害也 -1）" % p.sleep_left
			# R87：护盾 / 自我修复都是隐藏状态，悬停必须写明「为什么它没掉血」。
			if p.first_hit_shield:
				tip += "　🛡 能量屏障（**第一次受到的伤害为 0**，用完消失）"
			# R162：护甲是临时护盾，悬停必须写明剩余量。
			if p.armor > 0:
				tip += "　🛡 护甲 %d（受到伤害时优先代替生命扣除）" % p.armor
			if p.regen > 0:
				tip += "　✚ 自我修复（每回合结束回 %d 血）" % p.regen
			if p.upgrade_stacks > 0:
				tip += "　改造 %d 层" % p.upgrade_stacks
			# R89：无限装甲（trait「改造供能」）——「本回合已用过 / 本回合还没用」是
			# 玩家必须能看到的信息（每回合一次的额度），否则会以为机制没生效。
			if p.card != null and p.card.traits.has(GameEngine.INF_ARMOR_TRAIT):
				if p.upgrade_feed_turn == engine.turn_total:
					tip += "　⟳ 本回合已供能（下回合再用改造刷新）"
				else:
					tip += "　⟳ 被改造时供一张 0 费改造牌"
			# 【字段系统 R91】列出这张卡**此刻生效**的字段（自动，不用为每个字段写一行）。
			# 读 `active_affixes`：疾行用掉一轮后、护盾用掉后都会自动从列表里消失。
			if p.card != null and not p.card.affixes.is_empty():
				for a in p.card.active_affixes(p.acts_left, p.first_hit_shield):
					tip += "　【%s】%s" % [CardData.affix_label(a),
						CardData.affix_desc(a)]
			break
	# ①b 场地（R84）：场地**不是单位**，上面那条循环查不到它 —— 挂在有场地、
	#   即使没单位的格子上，把 `trigger`（触发类型）显式写出来。
	#   这是 trigger 字段的**第一个消费者**：玩家在战场上就能看到「这格踩上去会发生什么」。
	if _hover_card == null and tip == "":
		for cell2: Vector2i in engine.state.field_effects:
			var frect := _cell_rect(cell2)
			if not frect.has_point(pos):
				continue
			var fc: CardData = engine.state.field_at(cell2)
			if fc == null:
				continue
			_hover_card = fc
			var fc_aim := GameEngine.field_aim(fc)
			if GameEngine.is_persistent_field(fc):
				# 持续型：没有「触发类型」可言，它的口径就是持续生效。
				# ⚠️ **必须按生效对象分文案**（R88）：清泉是「双」→ 敌我双方都受益；
				# 维修间 / 改造工厂是「友」→ 只有自己人受益。写成统一的「敌我双方都算」
				# 会让玩家以为敌方也能占便宜，白往敌方半场放。
				var fc_who := "敌我双方都算"
				if fc_aim == GameEngine.FIELD_AIM_ALLY:
					fc_who = "只对自己的单位生效"
				tip = "场地「%s」（持续生效，%s）" % [fc.card_name, fc_who]
				if fc.traits.has(GameEngine.PERSIST_UPGRADE_TRAIT):
					tip += "　每回合获得改造 +1 力 / +1 血（可无限叠）"
			else:
				tip = "场地「%s」（敌人移动经过时触发并停止移动）" % fc.card_name
			if fc.trigger != "":
				tip += "　触发：%s" % fc.trigger
			break
	# ② 己方手牌（会重叠 → 从最上层往前找）
	# R724：悬停跟「选中放大」走（整张放大后的卡都能查出说明），但**不含**悬停抬手 ——
	# 抬手由悬停本身驱动，算进来就成了「抬起 → 点不在卡上 → 落下 → 又命中」的闪。
	if _hover_card == null:
		for i in range(engine.state.hand.size() - 1, -1, -1):
			if _hand_hit_geom(i, pos, 0.0, _is_hand_selected(i)):
				_hover_hand = i
				_hover_card = engine.state.hand[i]
				# 效果详情显示在左侧信息栏（自动换行），顶部状态栏只留简短提示
				tip = "%s 费用%d" % [_hover_card.card_name,
						_hover_card.cost]
				# R65：这张现在打出去能吃到额外效果 → 状态栏补一句金色高亮的理由
				var bonus_txt := engine.hand_bonus_text(_hover_card)
				if bonus_txt != "":
					tip += "　★ " + bonus_txt
				break
	# ③ 左栏：费用面板 / 效果区（正面朝上，可逐张悬停查看）
	if _hover_card == null:
		var energy_rect := Rect2(COST_X, COST_Y, TAP_W + 12, ENERGY_H)
		if energy_rect.has_point(pos):
			tip = "费用 %d/%d：每回合回到 %d 点（不累积），出牌消耗" % [
					engine.state.energy, engine.max_energy(), engine.max_energy()]
			var charge := engine.charge_count(GameEngine.SIDE_SELF)
			if charge > 0:
				tip += "；蓄力 %d：下一张技能结算 %d 次" % [charge, charge + 1]
	if _hover_card == null:
		var merged_eff := _merged_effects(engine.state.effects)
		for i in merged_eff.size():
			if _effect_rect(i).has_point(pos):
				var m: Dictionary = merged_eff[i]
				_hover_card = m["card"]
				var cnt: int = m["count"]
				tip = "效果区 %d/%d 种：%s%s" % [i + 1,
						merged_eff.size(), _hover_card.card_name,
						" ×%d" % cnt if cnt > 1 else ""]
				break
	if _hover_card == null:
		var zone_rect := Rect2(COST_X, COST_Y + ENERGY_H, TAP_W + 12, GRID_H - ENERGY_H)
		if zone_rect.has_point(pos):
			if engine.state.effects.is_empty():
				tip = "效果区（空）：效果卡使用后放在这里，持续生效"
			else:
				tip = "效果区 %d 张，持续生效中" % engine.state.effects.size()
	# ③' 右栏：敌方效果区（开局启用，正面朝上，可逐张悬停查看）
	if _hover_card == null:
		var merged_ee := _merged_effects(engine.state.enemy_effects)
		for i in merged_ee.size():
			if _enemy_effect_rect(i).has_point(pos):
				var m: Dictionary = merged_ee[i]
				_hover_card = m["card"]
				var cnt: int = m["count"]
				tip = "敌方效果 %d/%d 种：%s%s" % [i + 1,
						merged_ee.size(), _hover_card.card_name,
						" ×%d" % cnt if cnt > 1 else ""]
				break
	if _hover_card == null and _enemy_zone_rect().has_point(pos):
		if engine.state.enemy_effects.is_empty():
			tip = "敌方效果区（空）"
		else:
			tip = "敌方效果 %d 张，持续生效中" % engine.state.enemy_effects.size()
	# ③''' R782：工具槽悬停 → 弹出完整效果说明（电脑端）。
	# 用户口径「工具栏看不到工具的效果描述」：描述有四五十字，状态栏一行读不完，
	# 所以走与道具说明同一套浮动折行面板。安卓没有 MouseMotion，
	# 点一下槽上膛（`_tool_use_arm`）时同一个面板照样弹（见 `_tool_tip_anchor_slot`）。
	if _hover_card == null:
		var want_tool_tip := -1
		for ti in RunState.TRAP_SLOTS:
			if RunState.trap_at(ti) > 0 and _trap_slot_rect(ti).has_point(pos):
				want_tool_tip = ti
				break
		if want_tool_tip != _tool_tip_slot:
			_tool_tip_slot = want_tool_tip
			# 进/出槽这一下立刻重绘：敌方回合画面是静止的，脉冲节流不一定在跑，
			# 只改状态不重绘会出现「鼠标压上去半天才弹」。
			queue_redraw()
	# ③'' 右栏道具栏：悬停看道具描述（装不下时悬停「+N」摘要 → 提示点开看全部）
	if _hover_card == null:
		var rel_hit := false
		# R171b：只检测**看得见的**徽章 —— 道具溢出时，不可见徽章的矩形会一路排到
		# 道具栏外（下面）；长说明悬浮窗翻到栏下时正好压在这些「幽灵矩形」上 →
		# 鼠标明明悬在悬浮窗 / 空白处也弹说明（用户实测）。可见数与 _draw_relic_bar 同源。
		var hids := _relic_bar_ids()
		var rel_shown: int = hids.size() \
				if hids.size() <= _relic_max_slots() \
				else _relic_max_slots() - 1
		for i in rel_shown:
			if _relic_rect(i).has_point(pos):
				rel_hit = true
				var rel := RelicRepo.load_json().get_relic(hids[i])
				if rel != null:
					# 道具描述可能很长（叠加态的鸭等）：完整说明走浮动折行面板，
					# 不再塞进工具栏一行（会横向溢出窗口）
					var note := RunState.relic_state_note(hids[i])
					_hover_relic_tip = "「%s」（%s）%s%s" % [
							RunState.relic_display_name(hids[i],
									engine.state.self_card_plays),
							rel.tag_line(), rel.desc_display(),
							("\n" + note) if note != "" else ""]
				break
		if not rel_hit and tip == "" and _relic_zone_rect().has_point(pos):
			# 悬浮就能逐个看描述；装不下时才有「点开看全部」这条路
			tip = GameI18n.ui("battle", "BATTLE_RELIC_TIP", "道具 %d 个") % _relic_bar_ids().size()
	# ④ 弃牌区（R140 改图标后不再显示顶牌 → 悬停只报张数，详情进点击面板）
	if _hover_card == null:
		var discard_rect := _zone_rect("discard")
		if discard_rect.has_point(pos):
			var dis := engine.state.discard
			if dis.is_empty():
				tip = "弃牌区（空）：被击破/用掉/弃掉的卡会进这里"
			else:
				tip = "弃牌区 %d 张" % dis.size()
	# ⑤ 卡组：点击查看（相同卡合并，不泄露抽牌顺序）
	if _hover_card == null:
		var deck_rect := _zone_rect("deck")
		if deck_rect.has_point(pos):
			if engine.state.deck.is_empty():
				tip = "剩余牌堆（空）：抽牌堆用完了会把弃牌洗回来"
			else:
				tip = "剩余牌堆 %d 张" % engine.state.deck.size()
	# ⑥ R140 消耗（消失）区：本局消失的卡
	if _hover_card == null:
		if _zone_rect("void").has_point(pos):
			tip = "消耗区 %d 张：本局「消失」的卡（离场消失 / 用后消失 / 从牌库抹除，不进弃牌区）" \
					% engine.state.void_count
	if tip != "" and Time.get_ticks_msec() >= _status_hold_until:
		status_text = tip


# ------------------------------------------------------------ 教程引导条

func _build_tut_bar() -> void:
	## 教程关卡的引导条：叠放在棋盘上方那条空档里
	## （R117 起顶部**已没有**对手手牌区，见 `TUT_BAR_MAX_H` 的说明）。
	_tut_bar = Panel.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("fff3d6")
	sb.border_color = Color("c8a03c")
	sb.set_border_width_all(2)
	_tut_bar.add_theme_stylebox_override("panel", sb)
	_tut_bar.position = Vector2(0, TUT_BAR_TOP)
	_tut_bar.size = Vector2(WINDOW_W, TUT_BAR_MAX_H)
	_tut_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_tut_bar.visible = false
	add_child(_tut_bar)

	_tut_title = Label.new()
	_tut_title.position = Vector2(12, 2)
	_tut_title.add_theme_font_size_override("font_size", UI_FS_LABEL)
	_tut_title.add_theme_color_override("font_color", Color("7a5200"))
	_tut_bar.add_child(_tut_title)

	_tut_prog = Label.new()
	_tut_prog.position = Vector2(WINDOW_W - 330, 2)
	_tut_prog.add_theme_font_size_override("font_size", UI_FS_CAPTION)
	_tut_prog.add_theme_color_override("font_color", Color("c08a1a"))
	_tut_bar.add_child(_tut_prog)

	_tut_check = Label.new()
	_tut_check.position = Vector2(WINDOW_W - 190, 2)
	_tut_check.add_theme_font_size_override("font_size", UI_FS_CAPTION)
	_tut_check.add_theme_color_override("font_color", UiTheme.SIDE_SELF)
	_tut_bar.add_child(_tut_check)

	_tut_body = Label.new()
	_tut_body.position = Vector2(12, 20)
	_tut_body.size = Vector2(WINDOW_W - 170, 56)
	_tut_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tut_body.add_theme_font_size_override("font_size", UI_FS_CAPTION)
	_tut_body.add_theme_color_override("font_color", Color("3d3325"))
	_tut_bar.add_child(_tut_body)

	_tut_task = Label.new()
	_tut_task.position = Vector2(12, TUT_BAR_MAX_H - 22)
	_tut_task.size = Vector2(WINDOW_W - 170, 20)
	_tut_task.add_theme_font_size_override("font_size", UI_FS_CAPTION)
	_tut_task.add_theme_color_override("font_color", Color("a05a00"))
	_tut_bar.add_child(_tut_task)

	_tut_next_btn = Button.new()
	_tut_next_btn.text = "下一步 ▸"
	_tut_next_btn.position = Vector2(WINDOW_W - 148, 30)
	_tut_next_btn.size = Vector2(136, 28)
	_tut_next_btn.pressed.connect(_tut_advance)
	_tut_bar.add_child(_tut_next_btn)

	_tut_close_btn = Button.new()
	_tut_close_btn.text = "✓ 关闭引导条"
	_tut_close_btn.position = Vector2(WINDOW_W - 148, 64)
	_tut_close_btn.size = Vector2(136, 28)
	_tut_close_btn.pressed.connect(_tut_close)
	_tut_bar.add_child(_tut_close_btn)
	for _tbtn: Button in [_tut_next_btn, _tut_close_btn]:
		UiTheme.apply_chip(_tbtn, true, true)


func _build_level_menu() -> void:
	_level_menu = PopupMenu.new()
	for i in GameLevels.level_names().size():
		_level_menu.add_item(GameLevels.level_names()[i], i)
	_level_menu.id_pressed.connect(func(idx: int):
		load_level(GameLevels.builtin_levels()[idx]))
	add_child(_level_menu)


# ------------------------------------------------------------ 结算覆盖层 / 横幅 / 彩带 / 记录面板

func _deck_pile_center() -> Vector2:
	## R474：右下角卡组堆的中心 —— 卡牌入组演出的落点（`UiCardGrant.grant` 的 `to_pos`）。
	## 别在演出一侧硬编码坐标：卡组堆位置只有这里说了算。
	return Vector2(DECK_X + CARD_W / 2.0, DECK_Y + CARD_H / 2.0)


func _build_over_panel() -> void:
	## 胜负结算覆盖层：弹出「再来一局 / 选关 / 回到标题」。
	_over_panel = PanelContainer.new()
	# R154：白底红框 → 羊皮纸底（清单 §2.4）。边框色照旧在 _show_over 按胜负染
	# （胜 = 金 COL_WIN / 败 = 墨 COL_LOSE）；ribbon 飘带是 P2 素材待办，暂不做。
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.945, 0.914, 0.835, 0.97)   # 羊皮纸奶油底
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(12)
	sb.set_content_margin_all(20.0)
	_over_panel.add_theme_stylebox_override("panel", sb)
	_over_panel.position = Vector2(GRID_X + GRID_W / 2 - 140, GRID_Y + GRID_H / 2 - 150)
	_over_panel.custom_minimum_size = Vector2(280, 0)
	_over_panel.visible = false
	add_child(_over_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	_over_panel.add_child(box)
	_over_title = Label.new()
	_over_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_over_title.add_theme_font_size_override("font_size", UiTheme.FS_TITLE)
	box.add_child(_over_title)
	var hint := Label.new()
	hint.name = "Hint"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_size_override("font_size", UI_FS_CAPTION)
	hint.add_theme_color_override("font_color", UiTheme.INK_600)
	box.add_child(hint)
	_over_hint = hint
	# R423：金币结算行（分项说清「这几十从哪来」，见 `_set_over_gold`）。
	_over_gold = Label.new()
	_over_gold.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_over_gold.add_theme_font_size_override("font_size", UI_FS_LABEL)
	_over_gold.add_theme_color_override("font_color", UiTheme.ACCENT_GOLD)
	_over_gold.visible = false
	box.add_child(_over_gold)
	_over_btn_restart = Button.new()
	_over_btn_restart.text = GameI18n.ui("reward", "REWARD_VICTORY_RESTART", "再来一局")
	_over_btn_restart.custom_minimum_size = Vector2(220, 40)
	_over_btn_restart.pressed.connect(_on_over_restart)
	box.add_child(_over_btn_restart)
	_over_btn_level = Button.new()
	_over_btn_level.text = "选关"
	_over_btn_level.custom_minimum_size = Vector2(220, 40)
	_over_btn_level.pressed.connect(func():
		_level_menu.position = _over_panel.get_screen_position() + Vector2(30, 60)
		_level_menu.popup())
	box.add_child(_over_btn_level)
	_over_btn_title = Button.new()
	_over_btn_title.text = "回到标题"
	_over_btn_title.custom_minimum_size = Vector2(220, 40)
	_over_btn_title.pressed.connect(_on_back_to_title)
	box.add_child(_over_btn_title)
	UiTheme.apply_button(_over_btn_restart, true)     # 结算面板的**唯一主按钮**
	UiTheme.apply_button(_over_btn_level, false)
	UiTheme.apply_button(_over_btn_title, false)
	for b: Button in [_over_btn_restart, _over_btn_level, _over_btn_title]:
		b.custom_minimum_size = Vector2(220, 46)      # 24px 字 + 内距需要的高度
		b.pressed.connect(func(): sfx.play("click"))


func _build_win_panel() -> void:
	## R546：胜利面板的壳。底板 1160×1160 等比缩到 580（四角黄铜不变形），
	## 子控件全按 580 的局部坐标手摆 —— 缎带、分隔线、按钮必须跟着素材的固定
	## 像素走，交给 Container 反而会被内容边距挤歪。
	_win_panel = Control.new()
	_win_panel.name = "WinPanel"
	_win_panel.size = Vector2(WIN_PANEL_SIDE, WIN_PANEL_SIDE)
	_win_panel.position = Vector2((WINDOW_W - WIN_PANEL_SIDE) * 0.5,
			(WINDOW_H - WIN_PANEL_SIDE) * 0.5)
	_win_panel.visible = false
	_win_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_win_panel)

	var plate := TextureRect.new()
	# ⚠️ 顺序要紧：`expand_mode` 必须**先于**贴图设置，否则 minimum_size 被纹理的
	# 1160 撑住，后面 `size = 580` 会被 clamp 回去 —— 底板就会按原尺寸画，
	# 缎带直接糊到面板外（2026-11-09 踩过一次，截图里缎带横穿半个屏幕）。
	plate.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	plate.stretch_mode = TextureRect.STRETCH_SCALE
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_win_panel.add_child(plate)
	plate.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	plate.texture = UiAssets.get_tex("battle_win_plate")

	# 缎带标题：**美术素材**（透明底纯金字，叠在底板自带的绿带上），运行时不再画字。
	# 素材 417×95 → 按 0.5 显示成 208.5×47.5，位置由量出来的 WIN_RIBBON_POS 固定。
	# 尺寸从纹理算：素材重出（换「失败」字样 / 换配色）只替换 png，这里不用动。
	var ribbon := TextureRect.new()
	ribbon.name = "RibbonArt"
	ribbon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ribbon.stretch_mode = TextureRect.STRETCH_SCALE
	ribbon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ribbon.texture = UiAssets.get_tex("battle_win_ribbon")
	_win_panel.add_child(ribbon)
	_win_ribbon = ribbon
	var rsz := Vector2(208.5, 47.5)                     # 素材缺失时的兜底尺寸
	if ribbon.texture != null:
		rsz = ribbon.texture.get_size() * 0.5
	ribbon.size = rsz
	ribbon.position = WIN_RIBBON_POS
	# 中文保留定稿金字素材；其它语言不能把素材里的中文继续露出来。
	ribbon.visible = GameI18n.language() == "zh"
	if not ribbon.visible:
		var localized_ribbon := Panel.new()
		localized_ribbon.position = WIN_RIBBON_POS + Vector2(-35.75, -3.25)
		localized_ribbon.size = Vector2(280.0, 54.0)
		localized_ribbon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var ribbon_style := StyleBoxFlat.new()
		ribbon_style.bg_color = Color("173c2a")
		ribbon_style.border_color = Color("b99a5e")
		ribbon_style.set_border_width_all(2)
		localized_ribbon.add_theme_stylebox_override("panel", ribbon_style)
		_win_panel.add_child(localized_ribbon)
		var victory_title := Label.new()
		victory_title.text = GameI18n.ui("battle", "BATTLE_VICTORY_TITLE", "战斗胜利")
		victory_title.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		victory_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		victory_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		victory_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		victory_title.add_theme_font_override("font", UiTheme.font_bold())
		victory_title.add_theme_font_size_override("font_size", 30)
		victory_title.add_theme_color_override("font_color", Color("ffe7a3"))
		victory_title.add_theme_color_override("font_outline_color", Color("3c2b16"))
		victory_title.add_theme_constant_override("outline_size", 3)
		localized_ribbon.add_child(victory_title)

	# 金币整块：小标题 + （图标 + 大字）+ 分项。整块可整体隐藏。
	_win_gold_box = Control.new()
	_win_gold_box.size = Vector2(WIN_PANEL_SIDE, 152.0)
	_win_gold_box.position = Vector2(0, 194.0)
	_win_gold_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_win_panel.add_child(_win_gold_box)

	var cap := Label.new()
	cap.text = GameI18n.ui("reward", "REWARD_VICTORY_GOLD_HEADING", "获得金币")
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cap.size = Vector2(WIN_PANEL_SIDE, 28.0)
	cap.position = Vector2.ZERO
	cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap.add_theme_font_override("font", UiTheme.font())
	cap.add_theme_font_size_override("font_size", 21)
	cap.add_theme_color_override("font_color", Color("6d5940"))
	_win_gold_box.add_child(cap)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.size = Vector2(WIN_PANEL_SIDE, 80.0)
	row.position = Vector2(0, 28.0)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 14)
	_win_gold_box.add_child(row)

	var coin := TextureRect.new()
	coin.texture = UiAssets.get_tex("reward_icons/gold")
	coin.custom_minimum_size = Vector2(78, 78)
	coin.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	coin.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	coin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(coin)

	_win_gold_num = Label.new()
	_win_gold_num.text = "+0"
	_win_gold_num.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_win_gold_num.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_win_gold_num.add_theme_font_override("font", UiTheme.font_bold())
	_win_gold_num.add_theme_font_size_override("font_size", 56)
	_win_gold_num.add_theme_color_override("font_color", Color("4a3a22"))
	row.add_child(_win_gold_num)

	_win_gold_parts = Label.new()
	_win_gold_parts.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_win_gold_parts.size = Vector2(WIN_PANEL_SIDE - 80.0, 26.0)
	_win_gold_parts.position = Vector2(40.0, 108.0)
	_win_gold_parts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_win_gold_parts.add_theme_font_override("font", UiTheme.font())
	_win_gold_parts.add_theme_font_size_override("font_size", 16)
	_win_gold_parts.add_theme_color_override("font_color", Color("6f5a3c"))
	_win_gold_box.add_child(_win_gold_parts)

	# 分隔线：效果图里是细金线 + 中间小菱形，这里用两根 1px 线夹一个菱形字。
	const LINE_Y := 370.0
	for lx: float in [118.0, 332.0]:
		var ln := ColorRect.new()
		ln.color = Color(0.72, 0.63, 0.47, 0.85)
		ln.position = Vector2(lx, LINE_Y)
		ln.size = Vector2(130.0, 1.0)
		ln.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_win_panel.add_child(ln)
	var dot := Label.new()
	dot.text = "◆"
	dot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dot.size = Vector2(24.0, 18.0)
	dot.position = Vector2((WIN_PANEL_SIDE - 24.0) * 0.5, LINE_Y - 9.0)
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot.add_theme_font_size_override("font_size", 12)
	dot.add_theme_color_override("font_color", Color("b99a5e"))
	_win_panel.add_child(dot)

	_win_btn = Button.new()
	_win_btn.text = GameI18n.ui("reward", "REWARD_VICTORY_VIEW_REWARDS", "查看奖励")
	_win_btn.size = Vector2(348.0, 64.0)
	_win_btn.position = Vector2((WIN_PANEL_SIDE - 348.0) * 0.5, 432.0)
	_win_btn.pressed.connect(func():
		sfx.play("click")
		_on_win_primary())
	_win_panel.add_child(_win_btn)
	# 主按钮用冒险风格（button_forest = 绿色六边形 + 黄铜边），与底板同一套材质语言。
	UiTheme.apply_button(_win_btn, true)


func _on_win_primary() -> void:
	## R546：胜利面板的唯一出口（用户口径「这个提示后应该是奖励领取界面」）。
	## 有奖励 → 进奖励领取页；关掉奖励窗时 `_on_reward_panel_closed` 会自己把玩家送走。
	## 没奖励 → 直接按老路由走（进下一层 / 回地图 / 再来一局），一步都不多。
	if RunState.pending_reward_count() > 0 and _reward_panel != null:
		_reward_panel.open()
		return
	_on_over_restart()


func _present_win_panel(gold_total: int, gold_parts: Array[String]) -> void:
	## R546：把这一场的结算填进素材面板。金币**取实际结算值**（战斗 / 硬币 /
	## 赏金猎人 三段合计，记账在 `_show_over`），不写死任何数字。
	if _win_panel == null:
		return
	_win_gold_box.visible = gold_total > 0
	if gold_total > 0:
		_win_gold_num.text = "+%d" % gold_total
		_win_gold_parts.text = GameI18n.ui("reward", "REWARD_VICTORY_GOLD_PARTS", "%s　现有 %d") % [" · ".join(gold_parts), RunState.gold]
	# 主按钮文案：有奖励才叫「查看奖励」，否则就是送走玩家的那一步。
	if RunState.pending_reward_count() > 0:
		_win_btn.text = GameI18n.ui("reward", "REWARD_VICTORY_VIEW_REWARDS", "查看奖励")
	elif RunState.run_active and _run_next_layer > 0:
		_win_btn.text = GameI18n.ui("reward", "REWARD_VICTORY_ENTER_LAYER", "进入%s") % GameLayers.layer_name(_run_next_layer)
	elif RunState.run_active:
		_win_btn.text = GameI18n.ui("reward", "REWARD_VICTORY_RETURN_MAP", "返回冒险地图 →")
	else:
		_win_btn.text = GameI18n.ui("reward", "REWARD_VICTORY_RESTART", "再来一局")
	_win_panel.modulate.a = 1.0
	_win_panel.scale = Vector2.ONE
	_win_panel.visible = true
	UiPop.play(_win_panel)




func _mark_battle_checkpoint() -> void:
	## R323：**进战斗时写一份存档**，记下「我正停在这一场」——
	## 玩家在战斗里点「返回标题」，标题页的「继续游戏」才能回到这一场。
	## 原来存档只在地图检查点写，于是回到地图时那一格早被标成「已走过」
	## （`advance()` 在点格子那一刻就标了），这场战斗再也打不到。
	## ⚠️ 只在真实游玩时写：出图 / headless 探针不落盘。
	if not RunState.run_active or _shot_pending or _net_mode:
		return
	# R640：**已收尾的局不许再写检查点**。下面的 `save_snapshot()` 是绕过
	# `RunSave.save_run()` 直接落盘的（它要写「进战斗之前」那份快照），
	# 所以那道 `run_finished` 守卫管不到这里 —— 必须自己挡一次。
	if RunState.run_finished:
		return
	# R477：但 AI 对局（`--ai-bridge`，本来就无窗口跑）必须写 —— 那个进程被系统回收过
	# 两次，没档就是整局白打。出图 / 回归探针没有这个参数，照旧不落盘。
	if DisplayServer.get_name() == "headless":
		var _ai_on := false
		for _a: String in OS.get_cmdline_user_args():
			if _a == "--ai-bridge" or _a.begins_with("--ai-bridge="):
				_ai_on = true
				break
		if not _ai_on:
			return
	if _cur_level.is_empty():
		return
	RunState.resume_battle = {"node": RunState.pending_node, "level": _cur_level}
	# R339：写「进战斗之前」那份快照（不是当前状态）—— 见 `_pre_battle_snap` 的说明。
	# 快照为空（例如老路径 / 非 run）时退回写当下状态，行为与 R323 一致。
	# R477：这也是**唯一**一处战斗检查点 —— 续档永远回到这一场开打之前
	# （原来的「回合级检查点」已删，见 `_process` 里那段说明）。
	if _pre_battle_snap.is_empty():
		RunSave.save_run()
		return
	var d: Dictionary = _pre_battle_snap.duplicate(true)
	d["resume_battle"] = RunState.resume_battle
	RunSave.save_snapshot(d)


func _clear_battle_checkpoint() -> void:
	## R323：这一场打完了（胜 / 负）→ 立刻清掉「正在打的这场」并落盘，
	## 否则继续游戏会把你送回一场已经打完的战斗。
	if RunState.resume_battle.is_empty():
		return
	RunState.resume_battle = {}
	if RunState.run_active and DisplayServer.get_name() != "headless":
		RunSave.save_run()


func _settle_before_pick() -> void:
	## R216：奖励界面为了「即时道具立刻结算」要跳走时，先把本场的收尾做完。
	## 口径与 `_on_over_restart` 一致：Boss 通关有下一层 → 推进层；普通胜利 → 房间完成。
	if not RunState.run_active:
		return
	if _run_next_layer > 0:
		RunState.advance_layer(_run_next_layer)
		_run_next_layer = 0        # 防重入：结算按钮再点也不会推两次
	elif not _run_boss_win:
		RunState.complete_current()


func _on_over_restart() -> void:
	## 结算面板主按钮 / R389 领完奖励的自动出口：
	##   * Boss 通关且有下一层 → 推进到下一层（满血 + 新地图）→ 起始道具三选一；
	##   * run 中（非 Boss 通关）→ 回冒险地图（奖励已由结算悬浮窗处理，R137 文案同步）；
	##   * 其余（通关无下一层 / 失败 / 单关）→ 回标题。
	#
	# R442 暗动力（6054）：卡牌奖励必须**当场**领掉，这是道具的代价 —— 所以任何
	# 「离开战斗」的出口都要先过这道闸。能走到这里说明玩家绕开了奖励窗（关窗后点
	# 结算按钮 / 别处调进来），一律拽回奖励窗，不许把卡留成「待领」。
	# 判据只在 `RunState` 一处（本局已收尾时它自己放行）。
	if RunState.must_take_card_reward():
		if _reward_panel != null:
			_reward_panel.open()
		UiToast.toast(GameI18n.ui("reward", "REWARD_DARK_POWER_CLAIM_REQUIRED", "暗动力：卡牌奖励必须领取"), 2200)
		return
	if RunState.run_active and _run_next_layer > 0:
		var next_lay: int = _run_next_layer
		RunState.advance_layer(next_lay)
		# R310：进新层的起点 = 卷卷的对话事件（原「起始道具三选一」面板）
		# R470（用户口径「进入第三层时依然会触发第一层的起始事件」）：
		# 第三层是直道，起点**只回血、没有任何开场事件** —— 这里按层直接去地图。
		# 旧写法无条件走卷卷，而 `curtain_scene` 有「候选为空就自己摇一组」的自愈，
		# 于是三层照样演一遍「卷卷 + 三选一」，而且摇的是**第一层**初始池
		# （`start_ids_for_layer(3)` 落到 `initial_ids()`）。
		if next_lay == GameLayers.LAYER_THREE:
			_goto_scene("res://scenes/map.tscn")
		else:
			_goto_scene("res://scenes/curtain.tscn")
	elif RunState.run_active and not _run_boss_win:
		# R119：卡牌奖励已由奖励悬浮窗处理（没收的会留在「待领奖励」入口里），
		# 这里只把节点标记完成、回地图 —— 不再切到独立的卡牌奖励场景。
		RunState.complete_current()
		_goto_scene("res://scenes/map.tscn")
	else:
		# R471：通关时可能还欠着「要选卡」的待办（鸭血 / 源数 / 失忆）——
		# `RunState.run_active` 这时候还得是真的，`waiting_pick_scene()` 才认；
		# 判据走 `route_target_after_pick()` 而不是裸问 `waiting_pick_scene()`：
		# 本批奖励没处理完时它返回空串（R340 那条规矩不能在这里破）。
		if RunState.run_finished:
			var _tgt: String = RewardPanel.route_target_after_pick()
			if _tgt != "":
				_goto_scene(_tgt)
				return     # 办完待办由那个场景自己收尾（deck_edit → 标题）
		if RunState.run_finished:
			RunState.end_run()     # 通关真的收尾清干净（续档已在 `mark_run_won()` 删掉）
		_goto_scene("res://scenes/title.tscn")


func _goto_scene(path: String, fx := "wipe") -> void:
	## R389：切场景的唯一收口 —— 烟测里用 `over_route_fn` 截获目标，不真换场景树
	## （headless 下真换会把用例自己的树掀掉）。
	## R551：`fx` 选转场模式（"wipe" 斜切 / "eye" 闭眼黑屏），失败结算用 "eye"。
	if over_route_fn.is_valid():
		over_route_fn.call(path)
	else:
		SceneFx.goto(path, false, fx)


func _on_reward_panel_closed() -> void:
	## R389 / R695：玩家**自己点关**奖励窗之后走这里（转场关闭已被 `_closing_to_route` 挡掉）。
	## R695（用户口径「不需要专门点放弃，允许玩家不拿直接过」）：关窗就**直接走** ——
	## 以前要「这一批全领完」才放行，于是不想要奖励的人被扣在结算页里。
	## 没领的条目不会丢：它们跟着地图左上「✦ 待领奖励 N」走，
	## 只有走进**下一个未探索的格子**才作废（`RunState.forfeit_pending_rewards()`）。
	## ⚠️ 例外是 **Boss 奖励**（R990 补注）：关窗就换层，旧地图整张作废，没领的在
	## `RunState.advance_layer()` 里一并作废、回不去（R695 既定口径）—— 关窗前没有二次确认。
	if not RewardPanel.can_auto_leave_after_reward(_over_shown, RunState.must_take_card_reward()):
		return
	_on_over_restart()


func _record_defeat() -> void:
	## R367：**输掉的那一刻就落记录**，不等死亡演出播完弹结算面板。
	## 原来只在 `_show_over()` 里写 —— 玩家在演出那一两秒里点「返回标题」/ 关窗口，
	## 这一局就什么都不剩（下次启动被 `recover()` 补成「中断」，看起来像「失败没记录」）。
	## 幂等：`_lose_recorded` 挡住第二次调用。
	if _lose_recorded or not RunState.run_active or engine == null:
		return
	_lose_recorded = true
	# R551：先把本局用时取下 —— 下面 `finish()` 会删 pending，之后 `peek_elapsed()`
	# 读不到，而失败结算页的「花费时间」要用它。
	_lose_elapsed = RunRecord.peek_elapsed()
	var lvl: Dictionary = _cur_level if not _cur_level.is_empty() else {}
	RunState.record_battle(repo, str(lvl.get("name", "?")), int(lvl.get("tier", -1)),
			false, maxi(0, engine.state.hp_self))
	# `true` = 允许在 pending 缺失时用内存状态兜底 —— 这一局确实打完了。
	RunRecord.finish("lose", true)


func _show_over(win: bool) -> void:
	# R757 遥测：本场结算（发布版才写）。挂在这里而不是 `_record_defeat()`：
	# 胜 / 负两条路都会走到这个函数，且此刻 `engine.state` 还没被清。
	# `ehp0` 取 `max_hp_opponent`（关卡配置的敌方总血），`ehp1` 取当前值 ——
	# 两者之差就是「这一场打掉了多少」，比胜负更能区分难度。
	if engine != null:
		Telemetry.note_battle_end(win, {
			"turns": engine.turn_number,
			"hp1": maxi(0, engine.state.hp_self),
			"dmg_in": engine.state.self_hp_damage_taken,
			"out": "win" if win else "lose",
		})
	_over_shown = true
	queue_redraw()
	flee_btn.visible = false   # R341：打完了就不该再挂着一个「逃跑」
	_clear_battle_checkpoint()   # R323：这场结束了 → 续档不再指向它
	_run_next_layer = 0
	_over_hint.text = ""
	_over_hint.add_theme_color_override("font_color", UiTheme.INK_600)
	# R546：金币合计提到函数级 —— 胜利面板要读它填大字（原来只在 run 分支里声明）。
	var gold_total := 0
	var gold_parts: Array[String] = []
	if _win_panel != null:
		_win_panel.visible = false
	# R423：金币行先整行收掉 —— 败北 / 单关演示不发金币，别留着上一场的数字。
	if _over_gold != null:
		_over_gold.visible = false
		_over_gold.text = ""
	# 叠加态的鸭（6013）：本场消耗掉的复活概率写回 run（跨战斗永久保留）
	RunState.duck_revive_chance = engine.duck_revive_chance
	# 自愈（9065）：战斗结束后回复生命（写回 run 血量之前结算，才不会白回）
	if win:
		engine.battle_end_heal()
	var lvl: Dictionary = _cur_level if not _cur_level.is_empty() else {}
	var tier: int = int(lvl.get("tier", -1))
	if RunState.run_active:
		# 肉鸽 run 结算：写战斗记录（卡组内容 / 是否失败 / 最终血量）
		if win:
			RunState.hp = maxi(0, engine.state.hp_self)
			# R853（店长口径）：战斗胜利默认回血 +3（0/1 档，2+ 档为 0），
			# 走 run 层的 `heal()` —— 苹果 6027 持有期间自动锁住（换层回满例外）。
			RunState.heal(RunState.battle_win_heal())
			# 鸭梨（6019）：战斗内每次 HP 受伤累计的最大生命提升，写回 run（跨战斗保留）
			RunState.max_hp = maxi(RunState.max_hp, engine.state.max_hp_self)
			# R234 止血绷带（6029）：本场受伤合计 > 20 → 本层下次休息额外 +8（同层累计）。
			if RunState.has_relic(RunState.BANDAGE_RELIC_ID) \
					and engine.state.self_hp_damage_taken > RunState.BANDAGE_THRESHOLD:
				RunState.bandage_add(RunState.BANDAGE_HEAL)
			var node_type := str(RunState.pending_node.get("type", ""))
			RunState.on_battle_won(node_type)
			RunState.record_battle(repo, str(lvl.get("name", "?")), tier,
					true, RunState.hp)
			_run_boss_win = tier == GameLevels.TIER_BOSS
			# R597：精英关也按关卡名记账（profile2「量产型」= 击败普罗诺亚之影）。
			# 与 boss_kill 分开：只在 run 的真实胜利分支记录；单关演示、失败与普通关均不算。
			if tier == GameLevels.TIER_ELITE_EASY or tier == GameLevels.TIER_ELITE_HARD:
				ProfileData.bump(ProfileData.K_ELITE_KILL + str(lvl.get("name", "?")))
			# R346 成就统计：击败的是**哪一只** Boss —— 按关卡名记账（「打过特定 boss」
			# 这类成就读它；`RunState.on_battle_won` 那边只记「赢了几个 Boss」的总数）。
			if _run_boss_win:
				ProfileData.bump(ProfileData.K_BOSS_KILL + str(lvl.get("name", "?")))
				# R367：记下「这一层打的是哪只 Boss」—— 对战记录详情按层列出。
				# 用 `current_layer`（推进层在 `_on_over_restart` 才发生，此刻还是本层）。
				RunState.note_boss_kill(RunState.current_layer,
						str(lvl.get("key", "")), str(lvl.get("name", "?")))
				# R550（发布版解锁）：打通 2 层（击败第二层 Boss）→ 该职业难度上限 +1。
				if RunState.current_layer == GameLayers.LAYER_TWO:
					UnlockSystem.note_layer_two_cleared()
			# R181：战斗胜利掉金币（按关卡分级：普通简单 20 / 普通困难 30 / 精英 50/65 / Boss 100）
			# R423（用户口径「赏金猎人 / 硬币 加的金币不明显」）：三处来源逐笔记账，
			# 结算面板要能说清「这些钱从哪来」，而不是只有一个闷声变大的数字。
			var gold_gain := RunState.gold_for_tier(tier)
			if gold_gain > 0:
				RunState.gain_gold(gold_gain)
				gold_total += gold_gain
				gold_parts.append(GameI18n.ui("reward", "REWARD_GOLD_PART_BATTLE", "战斗 %d") % gold_gain)
			# R796 兔脚（6076）：战后金币 +10。**单独记一项**（不并进上面那条「战斗 %d」）——
			# R423 的口径就是「结算面板要说清这些钱从哪来」，并进去等于把道具效果藏了。
			var rabbit_gold := RunState.rabbit_foot_gold()
			if rabbit_gold > 0:
				RunState.gain_gold(rabbit_gold)
				gold_total += rabbit_gold
				gold_parts.append(GameI18n.ui("reward", "REWARD_GOLD_PART_RABBIT_FOOT", "兔脚 %d") % rabbit_gold)
			# R351：**效果卡**的战斗结束收益（月亮 9180 / 硬币 9181）。
			# 只管入队 / 加钱 —— 队列后面交给结算面板的奖励悬浮窗，别在这里弹界面。
			var fx := engine.battle_end_rewards()
			if int(fx.get("coin", 0)) > 0:
				RunState.gain_gold(int(fx["coin"]))
				gold_total += int(fx["coin"])
				gold_parts.append(GameI18n.ui("reward", "REWARD_GOLD_PART_COIN", "硬币 %d") % int(fx["coin"]))
			if bool(fx.get("moon", false)):
				RunState.queue_deck_delete_reward(1)
			# R393：卡组里的「赏金猎人」战斗结束给金币（同名多张不叠加，取 20）。
			# 走 `RunState` 而不是效果区：它是盟友卡，不需要打出也按卡组拥有结算。
			var deck_gold := RunState.battle_end_card_gold(repo)
			if deck_gold > 0:
				RunState.gain_gold(deck_gold)
				gold_total += deck_gold
				gold_parts.append(GameI18n.ui("reward", "REWARD_GOLD_PART_BOUNTY_HUNTER", "赏金猎人 %d") % deck_gold)
			_set_over_gold(gold_total, gold_parts)
			# R151 P1-18：Boss 击破与胜利 → 全屏黑白闪（≤40ms，绝不滥用 —— 只有这一处）
			if win and _run_boss_win and not _shot_pending:
				_screen_flash = {"start": _now(), "dur": 40}
			RunState.reward_type = "boss" if _run_boss_win else "normal"
			# R119：奖励**先入队**，交给结算面板上的奖励悬浮窗 ——
			#   * 精英 / Boss 掉落道具（不与已拥有的重复；奖励池掉空则不掉）；
			#   * 卡牌三选一：普通 / 精英 / **Boss** 都给（R179 起）。
			#     Boss 走 `reward_type = "boss"` 的**好概率档**（普通 35% / 稀有 45% /
			#     史诗 20%，明显优于普通过的 68/27/5）——在此之前 Boss 不发卡牌奖励，
			#     `reward_type = "boss"` 实际是**死数据**（没有任何消费方）。
			# 「入队」不等于「发放」：玩家在悬浮窗里看过介绍、点过「领取」才真进袋子。
			var dropped := RunState.offer_relic_drop(node_type)
			if dropped > 0:
				RunState.queue_relic_reward(dropped)
			# R694（用户口径「任何战斗都有 10% 概率掉落工具」）：普通 / 精英 / Boss / 事件里的
			# 遭遇战**一视同仁** —— 概率、随机流、满栏判据全在 `roll_battle_tool_drop()`，
			# 这里只负责摇一次 + 入队。掉的是 traps.json 那六件工具之一，奖励页里带它
			# 自己的图标（`UiAssets.trap_icon`），领取之后才填进工具栏。
			# ⚠️ R695 起**满栏照掉**（旧注释说「满栏不掉」是 R694 的写法，已废）：
			#    装不进去的走待领队列，奖励页里摊开 3 个旧工具让你换一个。
			var tool_drop := RunState.roll_battle_tool_drop()
			if tool_drop > 0:
				RunState.queue_tool_reward(tool_drop)
			# R342：战斗胜利的卡牌奖励**只走这一个口** —— 持有「采集刀」6050 时
			# 它内部会多入队一组（各自独立三选一）。别在这里直接调 queue_card_reward。
			# R467：关卡若点名了 `reward_cards`（洞穴 → 传说卡「枭熊」），这一场的卡牌奖励
			# 就**只有那一张**，不再摇三选一（采集刀也不叠加 —— 不然洞穴会给两张传说卡）。
			var fixed_cards: Array = lvl.get("reward_cards", [])
			# R543（用户口径「第二层 Boss 少掉落一份普通卡牌奖励而是掉落完美螺钉」）：
			# 第二层 Boss 胜利时，那组普通卡牌奖励（queue_battle_card_rewards）改成
			# 掉落信物「完美螺钉」6061（直接进 key_relics，不进奖励队列）。
			# ⚠️ 用户口径「所有信物改动只在难度 ≥ 11 生效」→ 低难度下仍掉落普通卡牌。
			if _run_boss_win and RunState.current_layer == GameLayers.LAYER_TWO \
					and RunState.third_layer_locked() and fixed_cards.is_empty():
				RunState.gain_key(RunState.SCREW_RELIC_ID)
			elif fixed_cards.is_empty():
				RunState.queue_battle_card_rewards(RunState.reward_type, engine.battle_kind)
			else:
				for fc in fixed_cards:
					RunState.queue_fixed_card_reward(int(fc), true)
			# R458 核心（6059）：**战斗中累计失去 15 点生命值**后，这一场胜利的奖励页里
			# 会多出一条「核心」——献祭一张伤害技能牌，把它的第一段伤害变成另一张的附魔。
			# 累计与「已触发」都在 RunState（唯一口），这里只把本场受伤合计交过去；
			# `core_ready_to_use()` 顺带把「卡组凑不出一对」的情况挡在入队之前。
			RunState.core_note_battle_loss(engine.state.self_hp_damage_taken)
			RunState.queue_core_reward()
			# R473 武术大师的延迟发卡：**这一场胜利**推进挂单。
			# 「2 场战斗」与「2 场精英 / Boss」是两张不同的单，谁该推进由 `RunState` 自己分；
			# 这里只负责把「是不是精英 / Boss」告诉它（Boss 也算，别只认 node_type）。
			# 到账的卡直接进卡组，用轻提示报一句 —— 结算面板的副标题留给剧情解锁。
			var late_cards := RunState.bump_delayed_cards(
					node_type == "elite" or _run_boss_win)
			# R474：到账的卡走**卡面演出**（浮起 → 停住 → 收进右下角卡组堆 + 落点「+1」），
			# 不再只弹一句 toast —— 卡「凭空」进卡组的话，玩家会怀疑到底有没有拿到。
			# lead 320ms：结算面板的 UiPop 是 160ms，等它进完场卡再浮起来，两层别一起动。
			# 同一场到账两张时由 `UiCardGrant` 自己排队（后一张的停留段自动压短）。
			for lc: Dictionary in late_cards:
				UiCardGrant.grant(int(lc.get("id", -1)), _deck_pile_center(), 320)
				sfx.play("draw")
			# R531（用户口径）：精英战**不再固定送删卡**，改成按概率摇一项「追加奖励」：
			#   25% 最大生命 +7（同时回血）/ 30% 额外一组卡牌 / 15% 删一张卡 /
			#   20% 额外 50 金币 / 10% 道具。概率表与落地都在 `RunState.queue_elite_bonus()`
			#   （唯一口，这里只负责「精英 + 非 Boss」这一个条件）。
			# 放在卡牌组之后：追加奖励**最后入队** → 奖励页里排在列表末尾，
			# 并有专门的「追加奖励」分隔带（`RewardPanel._draw_bonus_head`）。
			# R392：再看一次关卡 tier，Boss 即使房间数据误标成 elite 也不发这份追加奖励。
			# 月亮 9180 自己的 deck_delete 在上面独立结算，不受这条限制。
			if node_type == "elite" and not _run_boss_win:
				RunState.queue_elite_bonus()
			# R390（用户口径）：**Boss** 额外一组「必定史诗」的卡牌奖励。
			# 走独立的 "epic" 档（权重只留史诗），和上面那组 boss 档是两组
			# **各自独立**的三选一 —— 玩家可以各选一张，也可以只选一组。
			if _run_boss_win:
				RunState.queue_card_reward("epic")
			if _run_boss_win:
				# R339：Boss 已击破 → 记账（`boss_beaten` + 清 `boss_pending`）。
				# ⚠️ 放在算 `_run_next_layer` **之前**：advance_layer 会清这个标记，
				#    顺序反了就等于白记；而这里记的是「刚刚这一层」。`on_battle_won` 里也调了一次
				#    （pending_node 不是 boss 的极端路径），幂等。
				RunState.mark_boss_beaten()
				# Boss 通关：本层打完了 —— 有下一层就推进（满血 + 新地图 + 起始道具
				# 三选一），没有下一层才结束整局 run。
				_run_next_layer = GameLayers.next_layer(RunState.current_layer)
				# R543（用户口径「任何难度都开放第三层，但难度 10 及以上需要凑齐三样信物」）：
				# 下一层是第三层、且当前难度上锁、且信物没凑齐 → 不进第三层，直接结算。
				# 结算标题据此显示「胜利？」（见 run_summary_scene）。
				if _run_next_layer == GameLayers.LAYER_THREE \
						and not RunState.can_enter_third_layer():
					_run_next_layer = 0
				# R814 试玩版：内容只到第二层 —— 打完二层 Boss 直接收尾，不进第三层。
				# 结算标题不用另写：`run_summary_scene._draw_head()` 的判据是「该局没停在
				# 第三层」→ 自动显示「胜利？」，与「信物不齐」那条路共用一个口径。
				# ⚠️ 必须放在算 `_run_next_layer` 之后、清 `pending_rewards` 之前：
				#    下面那段 R756 的判据读的就是它（进结算页不该还挂着「待领 N 件」）。
				if GameBuild.is_demo() and _run_next_layer == GameLayers.LAYER_THREE:
					_run_next_layer = 0
			# R472（用户口径「打完 3 层 boss 游戏都胜利了，不需要结算奖励了，直接提示胜利」）：
			# **这一局到此为止**时，卡组 / 道具 / 金币都不会再被用到 —— 留一批「待领 N 件」
			# 纯属多此一举（奖励窗的打开判据就是 `pending_reward_count() > 0`）。
			# R756：判据从「没有下一层」改成「这次真的结束」—— 原来只认最后一层，
			# 「打通二层但信物不齐 = 胜利？」那条路会把整批奖励（含雕像祝福必掉的工具）
			# 一起带进结算页，玩家还能从胜利面板点「查看奖励」进去领一堆带不走的东西。
			# ⚠️ 必须放在 `_run_next_layer` 算完之后（它可能被上面那段清成 0）。
			# ⚠️ 金币 / boss 记账 / 击杀统计都在上面已经结算完，别一起清。
			# ⚠️ 必须带 `_run_boss_win`：普通战斗胜利时 `_run_next_layer` 恒为 0，
			#    少了这半句就会把**每一场**普通胜利的奖励全清掉。
			if _run_boss_win and _run_next_layer <= 0:
				RunState.pending_rewards = []
				RunState.pending_relic_drop = -1
				RunState.relic_choice = []
			# R179：按钮文案只留几个字（用户报「字太多」）——掉落道具、回血 / 恢复生命
			# 这些细节都在奖励悬浮窗与结算提示行里，不必塞进按钮。
			if _run_boss_win:
				if _run_next_layer > 0:
					_over_btn_restart.text = "进入%s" % GameLayers.layer_name(_run_next_layer)
				else:
					_over_btn_restart.text = "返回标题"
			else:
					# R137：奖励在结算悬浮窗里就已经领过了，这里只是「回去」——
				# 再写「领取奖励」会让人以为按钮才是领取入口。
				_over_btn_restart.text = GameI18n.ui("reward", "REWARD_VICTORY_RETURN_MAP", "返回冒险地图 →")
			_over_btn_restart.visible = true
			_over_btn_restart.disabled = false
			_over_btn_level.visible = false
			_over_btn_title.visible = false
			if _run_boss_win and _run_next_layer <= 0:
				# R530：**通关结算快照** —— 角色 / 伤害 / 用时 / 胜场。
				# ⚠️ 必须在下面 `RunRecord.finish("win")` **之前**取用时：那一步会把
				#    pending 文件删掉，之后再问 `peek_elapsed()` 就只剩 0 了。
				RunState.run_summary = {
					"class": RunState.player_class,
					"difficulty": RunState.difficulty,
					"layer": RunState.current_layer,
					"damage": RunState.total_damage,
					"seconds": RunRecord.peek_elapsed(),
					"battles": RunState.total_battle_wins,
					"elites": RunState.total_elite_wins,
					"seed": RunState.run_seed,
				}
				_summary_pending = true
				# R346 成就统计：通关 —— 「用该职业通关该难度」。
				# ⚠️ 必须在 `end_run()` **之前**读 player_class / difficulty：
				#    它俩会被 end_run 直接复位，读完就没了（顺序反了 = 记成全默认值）。
				ProfileData.bump(ProfileData.K_CLEAR + "%s:%d"
					% [RunState.player_class, RunState.difficulty])
				ProfileData.bump(ProfileData.K_RUN_WIN)
				# R576 Steam 成就：真通关（打通第三层）→ 完整通关 + 职业通关 + 高难度通关。
				if RunState.current_layer == GameLayers.LAYER_THREE:
					SteamAchievements.note_game_clear(RunState.player_class, RunState.difficulty)
				RunRecord.finish("win")   # 通关：整局结果记一行
				# R471：**不再当场 `end_run()`**。结算面板弹出来的这一刻奖励面板往往还没
				# 处理完，而 `end_run()` 会把 `pending_relic` / 卡组 / 道具一起清掉 —— 于是
				# 通关时领到的鸭血们「选了也没地方去」（`run_active` 假 → `waiting_pick_scene()`
				# 恒空）。改成只落章 `run_finished`，等玩家真离开再清（见 `_on_over_restart`）。
				RunState.mark_run_won()
				# R757 遥测：这一局到这里已经定了 —— **不等结算页点「确定」**。
				# 玩家很可能直接关窗口，那样这局在统计里就整条消失（只剩半截 run_start）。
				Telemetry.end_run(true, {"cls": RunState.player_class,
						"diff": RunState.difficulty})
		else:
			# R367：正常路径下这里已经是第二次（`engine.over` 首帧就记过了）——
			# `_record_defeat()` 自带幂等，不会写出两条「失败」。
			_record_defeat()
			# R551（用户口径「失败后不弹小窗，直接闭眼黑屏进结算界面」）：
			# 与整局通关同一条路 —— 填好结算快照、标「失败」，末尾切 `run_summary.tscn`。
			# 用时取 `_lose_elapsed`（`_record_defeat` 里已在 finish 删 pending 之前取下，
			# 此刻 `peek_elapsed()` 已经读不到 pending 了）。
			RunState.run_summary = {
				"class": RunState.player_class,
				"difficulty": RunState.difficulty,
				"layer": RunState.current_layer,
				"damage": RunState.total_damage,
				"seconds": _lose_elapsed,
				"battles": RunState.total_battle_wins,
				"elites": RunState.total_elite_wins,
				"seed": RunState.run_seed,
				"result": "lose",
			}
			_summary_pending = true
			_summary_fail = true
			# 只落章「本局结束」+ 删档（镜像整局通关的 mark_run_won），真正的清空交给
			# 结算页点「确定」时再跑 end_run() —— 否则 run_summary 会被 reset_run_stats 清掉。
			RunState.mark_run_lost()
			# R757 遥测：失败同理 —— 这是「死在哪一层 / 哪一关」的唯一记录点。
			Telemetry.end_run(false, {"cls": RunState.player_class,
					"diff": RunState.difficulty})
			_run_boss_win = false
	else:
		# 单关/演示模式：胜利 → 剩余生命带回 run（下一场接着用）；失败 → 重置满血再来
		_run_boss_win = false
		if win:
			RunState.hp = maxi(0, engine.state.hp_self)
			RunState.max_hp = maxi(RunState.max_hp, engine.state.max_hp_self)
		else:
			RunState.reset(RunState.max_hp)
		_over_btn_restart.text = GameI18n.ui("reward", "REWARD_VICTORY_RESTART", "再来一局")
		_over_btn_restart.visible = true
		_over_btn_level.visible = true
		_over_btn_title.text = "回到标题"
		_over_btn_title.visible = true
	if _net_mode:
		_net_send({"type": "bye"})
		_over_btn_restart.disabled = true   # 联机不能重开（同 Python 版）
	# R346 剧情解锁：本场战斗的统计（出牌 / 道具 / 胜场 / Boss）已经记完 →
	# 刷一次成就、落盘一次。**不在 `bump()` 里写盘**是这个设计的核心纪律：
	# 一场战斗要打十几张牌，每张都写一次 JSON 纯属浪费。
	var story_repo := StoryRepo.load_json()
	var story_new := ProfileData.check_achievements(story_repo)
	ProfileData.flush()
	# R389：真的解锁了**有正文**的剧情 → 结算面板副标题报一句。
	# 任意没写正文的段落都不提示 —— `unlock_notice()` 里已经挡掉。
	# R739：右下角那张跨界面的卡片由 `ProfileData.check_achievements()` 统一弹，本处不重复。
	var story_note := story_repo.unlock_notice(story_new)
	if story_note == "" and _demo_story_notice != "":
		story_note = _demo_story_notice   # 出图用（真实路径永远是上面那一行）
	if story_note != "":
		_over_hint.text = story_note
		# 结算面板是米色羊皮卷底：亮金（ACCENT_LIT）在上面发灰，用深一档的金
		_over_hint.add_theme_color_override("font_color", UiTheme.ACCENT_GOLD)
		# R739：这里不再补一句 `UiToast` —— 解锁那一刻 `ProfileData.check_achievements()`
		# 已经统一弹了右下角的 StoryUnlockToast（跨界面、4.8s）。这里只留静止的副标题：
		# 同一件事报两遍（底中胶囊 + 右下卡）纯噪声，且底中那条 1.6s 就散了。
	# R530（用户口径「打通第三层后不要弹出通关提示，而是进入结算界面」）：
	# 整局通关 → 这张「胜  利」小面板一次都不显示，直接切结算页。
	# 放在这里（而不是函数开头）是为了让上面那串记账 / 成就 / 剧情解锁 / 胜负音效
	# 的**副作用**照旧跑完 —— 只是不再画那四个字。
	if _summary_pending:
		# R551：失败走「闭眼黑屏」转场，通关仍走默认斜切擦除。
		_goto_scene("res://scenes/run_summary.tscn", "eye" if _summary_fail else "wipe")
		return
	sfx.play("win" if win else "lose")
	if win:
		# R546（用户口径「战斗胜利窗口和整体风格不搭」）：胜利走素材面板
		# （米色羊皮纸 + 森林绿缎带 + 黄铜包边 + 绿色六边形主按钮）。
		# 失败仍走老的简化面板 —— 缎带是「胜利」语义，绿缎带上写「失败」自相矛盾。
		_over_panel.visible = false
		_present_win_panel(gold_total, gold_parts)
		_spawn_confetti()
	else:
		var sb := _over_panel.get_theme_stylebox("panel") as StyleBoxFlat
		sb.border_color = COL_LOSE
		_over_title.text = "失  败"
		_over_title.add_theme_color_override("font_color", COL_LOSE)
		_over_panel.visible = true
		UiPop.play(_over_panel)   # R151 P1-9：结算面板入场 scale 0.92→1.0 + 淡入 160ms
	# R546（用户口径「继续冒险改为查看奖励，这个提示后应该是奖励领取界面」）：
	# **不再自动弹奖励窗** —— 玩家先看清这一场拿了多少金币，再点「查看奖励」进去。
	# 奖励不会丢：`RunState.pending_rewards` 一直在，左上角常驻「✦ 待领奖励 N」；
	# 关掉奖励窗时 `_on_reward_panel_closed` 会照旧把玩家送走。
	# R825：函数开头 `_clear_battle_checkpoint()` 写的是「清掉战斗续点」那一瞬，
	# 当时战后生命与奖励还没入账；若玩家在胜利 / 奖励页退出，旧档会表现为无故回血 + 吞奖励。
	# 这里在整段结算全部完成后覆盖一份：普通胜利与「Boss 已打、尚未换层」都保留当下状态。
	if RunState.run_active and not RunState.run_finished and not _shot_pending \
			and not _net_mode and DisplayServer.get_name() != "headless":
		RunSave.save_run()


func _spawn_confetti() -> void:
	## 胜利彩带：从棋盘上方撒下 70 条彩色纸屑。
	var palette := [Color("e63946"), Color("f4a261"), Color("2a9d8f"),
			Color("457b9d"), Color("ffb703"), Color("9b5de5")]
	for i in 70:
		_confetti.append({
			"pos": Vector2(randf_range(GRID_X - 30, GRID_X + GRID_W + 30),
					randf_range(-160, -8)),
			"vel": Vector2(randf_range(-24, 24), randf_range(90, 190)),
			"rot": randf_range(0, TAU),
			"vr": randf_range(-4.0, 4.0),
			"size": Vector2(randf_range(5, 9), randf_range(9, 16)),
			"col": palette[randi() % palette.size()],
		})


func _tick_confetti(delta: float) -> bool:
	var alive := false
	for c: Dictionary in _confetti:
		c.pos += c.vel * delta
		c.rot += c.vr * delta
		c.vel.y = minf(c.vel.y + 60.0 * delta, 260.0)
		if c.pos.y < WINDOW_H + 40:
			alive = true
	return alive


func _show_banner(text: String, col := Color("1d3557"), dur := 1100) -> void:
	_banner = {"text": text, "col": col, "start": _now(), "dur": dur}


func _whisper_suffix() -> String:
	## 状态栏后缀：本回合鸭之低语随机到的强化。
	return "（鸭之低语：%s）" % _whisper_txt if _whisper_txt != "" else ""


func _menu_items() -> Array:
	## 战斗中的主菜单项 —— R155 起**只放设置类**（设置 / 返回标题）：
	## 地图 / 战斗记录 / 卡组都有顶栏专属按钮（用户口径：不该只藏在设置里），
	## 「选择关卡」从菜单下线（用户口径）。
	##
	## ⚠️ 本函数**每次打开菜单都会重新调用**（attach 传的是函数引用），禁用态总是当下值。
	## R655：原来那个只管音效的开关换成「设置」—— 音效 / 音乐 / 音量 / 全屏都在设置页，
	## 菜单里再留一个只管音效的开关，等于让玩家在两处改同一件事（店长口径）。
	return [
		{"text": "设置", "fn": _open_settings},
		{"text": "返回标题", "fn": _on_back_to_title},
	]


func _open_settings() -> void:
	## R655：菜单项「设置」—— 直接进设置页，但**不切场景**：设置页以浮层盖在战场上，
	## 关掉就回到这一局（棋盘 / 手牌 / 引擎实例原封不动，见 `settings_scene.open_overlay`）。
	## ⚠️ 必须延后一帧：本回调之后 UiMenu 还会 `close()` → `_release_pause()` 把暂停
	##    还回去；当场开浮层会被紧跟着解冻（`_open_level_menu` 同一口径）。
	_show_settings_overlay.call_deferred()


func _show_settings_overlay() -> void:
	if _settings_overlay != null and is_instance_valid(_settings_overlay):
		return   # 已经开着（连点）→ 不叠第二层
	_settings_overlay = SettingsScene.open_overlay(self)


func _open_menu() -> void:
	## 顶栏齿轮按钮。
	if _menu != null:
		_menu.open()


func _open_level_menu() -> void:
	## 菜单项「选择关卡」：按下时场景树还在暂停态 → **延后一帧**再弹，
	## 那时菜单已经关闭、暂停也恢复了（否则 PopupMenu 会卡在一个暂停的帧里）。
	_pop_level_menu.call_deferred()


func _pop_level_menu() -> void:
	_level_menu.position = Vector2i(int(GRID_X + GRID_W * 0.5 - 60.0),
			int(GRID_Y + 60.0))
	_level_menu.popup()


func _draw_menu_gear() -> void:
	## 顶栏齿轮图标（自绘）：hover 时提亮，轴孔的底色跟着按钮底板走
	## —— 孔用死色的话，hover 换底会在中心留一个突兀的深点。
	var hot := menu_btn.is_hovered()
	var col: Color = UiTheme.CHIP_SOLID_TEXT_HOVER if hot else UiTheme.CHIP_SOLID_TEXT
	var bg: Color = UiTheme.CHIP_SOLID_BG_HOVER if hot else UiTheme.CHIP_SOLID_BG
	UiTheme.draw_gear(menu_btn, menu_btn.size * 0.5, 8.2, col, bg)


func _toggle_log() -> void:
	_log_visible = not _log_visible
	queue_redraw()


func _toggle_deck_panel() -> void:
	## 顶栏「卡组」按钮（R155 上线 / R207 改口径）：打开的是**完整卡组** ——
	## 本局构筑的整副牌（`RunState.deck_ids`，跨战斗累积、含商店附魔）。
	## ⚠️ 旧版这里和点右下牌堆打开的是**同一个**面板（都读 `engine.state.deck`），
	##    于是玩家点上方按钮只看到「本场还剩几张」，整副牌根本看不到（用户反馈）。
	##    现在的分工见 `_run_deck_cards()` 与 `_deck_visible` 的注释。
	var cards := _run_deck_cards()
	if cards.is_empty() and not _run_deck_visible:
		return
	var was := _run_deck_visible
	_close_zone_panels()
	if not was:
		_run_deck_cache = []      # 每次打开重建（关闭期间卡组可能变过）
		_run_deck_visible = true
	queue_redraw()


func _run_deck_cards() -> Array:
	## 「完整卡组」的卡列表（R207）：
	##   * run 中 → `RunState.deck_ids` 经 `build_deck()` 展开（附魔卡是独立副本，
	##     卡面直接带附魔后的数值）；
	##   * 单关 / 演示 → 使用开局洗牌前的完整快照。
	## 与右下「剩余牌堆」的区别：那份是 `engine.state.deck`，会随出牌越抽越少；
	## 这份是本局**拥有的全部牌**，整场不变（除非胜利后加了新卡）。
	## ⚠️ 结果**缓存到面板关闭**：`build_deck()` 会为每张附魔卡复制一份 CardData，
	##    而 `_draw()` 每帧要问 `_zone_panel_cards()` 五六次（布局 / 分页 / 关闭按钮）——
	##    不缓存就是每帧复制整副牌。缓存作废点只放在开 / 关面板（战斗内改不了卡组）。
	if not _run_deck_cache.is_empty():
		return _run_deck_cache
	var out: Array = []
	if RunState.run_active and not RunState.deck_ids.is_empty() and repo != null:
		out.assign(RunState.build_deck(repo))
	elif not _standalone_deck.is_empty():
		out.assign(_standalone_deck)
	elif engine != null:
		out.assign(engine.state.deck)
	_run_deck_cache = out
	return out


func _draw_hp_strip() -> void:
	## 顶栏血量条（R156）：双方 HP 图标化 —— 血滴素材 + 滚动数字（取代纯文字 HpLabel）。
	## 颜色沿用战场语言：我方绿 / 敌方红；画在 HpStrip 自己的画布上（顶栏子节点）。
	if engine == null:
		return
	var cy := hp_strip.size.y / 2.0
	var icon := 20.0
	var x := 2.0
	if _hp_icon != null:
		hp_strip.draw_texture_rect(_hp_icon, Rect2(x, cy - icon / 2.0, icon, icon), false)
	x += icon + 4.0
	var self_txt := "%d/%d" % [_roll("hp_self_bar", _show_hp("hp_self", engine.state.hp_self)), engine.state.max_hp_self]
	hp_strip.draw_string(_font_bold, Vector2(x, cy + 6), self_txt,
			HORIZONTAL_ALIGNMENT_LEFT, -1, HP_STRIP_FS, Color("a9e6a0"))
	x += _font_bold.get_string_size(self_txt, HORIZONTAL_ALIGNMENT_LEFT, -1,
			HP_STRIP_FS).x + 18.0
	if _hp_icon != null:
		hp_strip.draw_texture_rect(_hp_icon, Rect2(x, cy - icon / 2.0, icon, icon), false, Color("ffb0a8"))
	x += icon + 4.0
	hp_strip.draw_string(_font_bold, Vector2(x, cy + 6),
			"∞/∞" if engine.enemy_hp_infinite \
					else "%d/%d" % [_roll("hp_opp_bar", _show_hp("hp_opp", engine.state.hp_opponent)),
							engine.state.max_hp_opponent],
			HORIZONTAL_ALIGNMENT_LEFT, -1, HP_STRIP_FS, Color("f0a89e"))


# ------------------------------------------------------------ 战斗内地图总览（R64）
#
# 布局约定（**唯一来源就是这几个常量 + _mapview_view_rect**）：
#   面板 = 标题区(MAPVIEW_TOP) + 地图区 + 底部图例区(MAPVIEW_BOT)。
#   R128：地图是固定的 5×7 网格，7×74 = 518 宽、5×74 = 370 高 —— 面板装得下，
#   所以旧的「纵向滚动 + 双箭头提示」整块移除（滑块/箭头都不再需要）。
const MAPVIEW_CELL := 74.0           # 总览里的格子边长（正方形，彼此相接）
const MAPVIEW_TOP := 92.0            # 面板内标题区高度
const MAPVIEW_BOT := 70.0            # 面板内底部图例区高度


func _mapview_available() -> bool:
	## 能不能看地图：必须在 run 中且本局确实有地图。
	return RunState.run_active and not RunState.map_cells.is_empty()


func _toggle_map() -> void:
	## 「地图」按钮 / M 键：开关战斗内的地图总览面板。
	if not _mapview_available():
		return
	_map_visible = not _map_visible
	if _map_visible:
		_effects_visible = false
		_enemy_effects_visible = false
		_deck_visible = false
		_run_deck_visible = false
		_relics_visible = false
		_log_visible = false
	queue_redraw()


func _mapview_demo_walk() -> void:
	## 核验用：伪造「从起点一路向上走过 3 格」的状态。
	var cells := RunState.map_cells
	if cells.size() != RogueMap.CELLS:
		return
	RunState.cleared_ids = []
	var cur := int(RogueMap.start_cell(cells)["id"])
	RunState.cleared_ids.append(cur)
	for step in 3:
		var nxt := -1
		for nid in RogueMap.neighbor_ids(cells[cur]):
			var c: Dictionary = cells[int(nid)]
			if int(c["row"]) < int(cells[cur]["row"]) \
					and not RunState.cleared_ids.has(int(nid)):
				nxt = int(nid)
				break
		if nxt < 0:
			break
		RunState.cleared_ids.append(nxt)
		cur = nxt
	RunState.current_node_id = cur
	RunState.chocolate = RogueMap.MAX_STEPS - (RunState.cleared_ids.size() - 1)


func _mapview_panel_rect() -> Rect2:
	## 总览面板矩形（居中；整体比窗口小一圈，四边都留出背景）。
	var pw := minf(WINDOW_W - 220.0, 640.0)
	var ph := minf(WINDOW_H - 80.0, 660.0)
	return Rect2((WINDOW_W - pw) * 0.5, (WINDOW_H - ph) * 0.5, pw, ph)


func _mapview_view_rect() -> Rect2:
	## 地图**可视区**（标题区与图例区之间的那块）。
	var pr := _mapview_panel_rect()
	return Rect2(pr.position.x, pr.position.y + MAPVIEW_TOP,
			pr.size.x, maxf(40.0, pr.size.y - MAPVIEW_TOP - MAPVIEW_BOT))


func _mapview_cell_rect(cell: Dictionary) -> Rect2:
	## 某一格在窗口里的矩形 —— **唯一入口**（格子位置与命中都以它为准）。
	var view := _mapview_view_rect()
	var w := RogueMap.COLS * MAPVIEW_CELL
	var h := RogueMap.ROWS * MAPVIEW_CELL
	var x0 := view.position.x + (view.size.x - w) * 0.5
	var y0 := view.position.y + (view.size.y - h) * 0.5
	return Rect2(x0 + int(cell["col"]) * MAPVIEW_CELL,
			y0 + int(cell["row"]) * MAPVIEW_CELL, MAPVIEW_CELL, MAPVIEW_CELL)


func _mapview_is_current(node: Dictionary) -> bool:
	return int(node["id"]) == RunState.current_node_id


func _mapview_is_next(node: Dictionary) -> bool:
	## 「可以走过去」：RunState.available_nodes 是唯一判定口（与地图场景点击判定同源）。
	for n in RunState.available_nodes():
		if int(n["id"]) == int(node["id"]):
			return true
	return false


func _draw_map_panel() -> void:
	## 战斗内地图总览：**只读**的全局地图 —— 看清走过哪些房间、还剩几块巧克力、
	## 本层 Boss 是谁。战斗进行中不能在这里改路线，所以不可点房间。
	var pr := _mapview_panel_rect()
	draw_rect(UiTheme.bleed_rect(self), Color(0, 0, 0, 0.55))
	UiTheme.draw_panel_bg(self, pr)
	_draw_string_center(_font_bold, UI_FS_BODY, "冒 险 地 图（战斗中查看）",
			Vector2(pr.position.x + pr.size.x * 0.5, pr.position.y + 40.0), UiTheme.PAGE_INK, -1)
	# R357：第三层没有步数机制 → 这一行里不再出现「巧克力 ×N」（否则永远显示满格的
	# 12，玩家会以为「还有 12 步可以走」）。
	var mv_info := "%s    已探索 %d / %d 间    生命 %d/%d    卡组 %d 张" % [
			GameLayers.layer_name(RunState.current_layer),
			RunState.cleared_ids.size(), RunState.map_cells.size(),
			RunState.hp, RunState.max_hp, RunState.deck_ids.size()]
	if RunState.current_layer != GameLayers.LAYER_THREE:
		mv_info = "%s    已探索 %d / %d 间    巧克力 ×%d    生命 %d/%d    卡组 %d 张" % [
				GameLayers.layer_name(RunState.current_layer),
				RunState.cleared_ids.size(), RunState.map_cells.size(),
				RunState.chocolate, RunState.hp, RunState.max_hp,
				RunState.deck_ids.size()]
	_draw_string_center(_font, UI_FS_CAPTION, mv_info,
			Vector2(pr.position.x + pr.size.x * 0.5, pr.position.y + 62.0), UiTheme.PAGE_MUTED, -1)
	_draw_string_center(_font, UI_FS_CAPTION,
			"本层 Boss：%s　·　战斗中不能改路线"
			% GameLevels.display_name(RunState.boss_level()),
			Vector2(pr.position.x + pr.size.x * 0.5, pr.position.y + 82.0), Color("8f8b80"), -1)
	# ⚠️ 顺序不可换：格子底 → 通路（小桥） → 图标（与冒险地图同一套）。
	_draw_map_tiles()
	_draw_map_fog()
	_draw_map_bridges()      # R145：内容看不见的格子盖迷雾（桥不盖）
	_draw_map_nodes()
	_draw_mapview_marks()    # R177：玩家标记（与冒险地图同一份数据，只读）
	_draw_map_legend(pr)


func _mapview_bridge_kind(cell: Dictionary, nb: Dictionary) -> int:
	## 通路语义：与冒险地图 `map_scene._bridge_kind` **同一口径**
	## （判定口 = MapBridge.kind_for，这里只负责把三个 bool 算出来）。
	var lit := (_mapview_is_current(cell) and _mapview_is_next(nb)) \
			or (_mapview_is_current(nb) and _mapview_is_next(cell))
	return MapBridge.kind_for(RunState.cleared_ids.has(int(cell["id"])),
			RunState.cleared_ids.has(int(nb["id"])), lit)


func _draw_map_bridges() -> void:
	## 通路（R130）：与冒险地图**同一套视觉**（都走 MapBridge 唯一绘制口）、
	## **同一套视野规则**（R145：通路全图可见 —— 路线要看得见，玩家才规划得了）。
	## 画在格子底之上、图标之下（调用顺序 tiles → bridges → fog → nodes）。
	var pulse := 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) * 0.004)
	var drawn := {}          # 去重：两格之间只盖一座桥
	for cell: Dictionary in RunState.map_cells:
		var ctr := _mapview_cell_rect(cell).get_center()
		for nid in cell["doors"]:
			var nb: Dictionary = RunState.map_cells[int(nid)]
			var key := mini(int(cell["id"]), int(nid)) * RogueMap.CELLS \
					+ maxi(int(cell["id"]), int(nid))
			if drawn.has(key):
				continue
			drawn[key] = true
			var kind := _mapview_bridge_kind(cell, nb)
			MapBridge.draw_bridge(self, ctr, _mapview_cell_rect(nb).get_center(), kind,
					MAPVIEW_CELL, pulse if kind == MapBridge.LIT else 0.0)


func _draw_mapview_marks() -> void:
	## R177：战斗内地图总览显示玩家标记（`RunState.map_strokes` / `map_flags`，
	## 与冒险地图同一份数据，这里只读）。用户口径：「当局内不论从哪种方式访问
	## 地图都能看到」。
	## 坐标系映射：冒险地图区 = (227, 94) 起 826×590（118/格），总览格子阵列
	## = (x0, y0) 起 7×74 / 5×74（74/格）—— 两边都是 7×5 等比 → 线性缩放即可。
	var view := _mapview_view_rect()
	var w := RogueMap.COLS * MAPVIEW_CELL
	var h := RogueMap.ROWS * MAPVIEW_CELL
	var x0 := view.position.x + (view.size.x - w) * 0.5
	var y0 := view.position.y + (view.size.y - h) * 0.5
	var s := MAPVIEW_CELL / 118.0
	var base := Vector2(227.0, 94.0)
	var off := Vector2(x0, y0)
	for st: Dictionary in RunState.map_strokes:
		var pts: PackedVector2Array = st["pts"]
		if pts.size() < 2:
			continue
		var mv := PackedVector2Array()
		for p: Vector2 in pts:
			mv.append(off + (p - base) * s)
		draw_polyline(mv, Color(0, 0, 0, 0.45), 3.5 * s + 1.6)
		draw_polyline(mv, Color(st["col"]), 3.5 * s)
	for f: Dictionary in RunState.map_flags:
		var fp: Vector2 = off + (Vector2(f["pos"]) - base) * s
		var pole := Vector2(fp.x, fp.y - 26.0 * s)
		draw_line(fp, pole, UiTheme.SAND, 2.2 * s)
		var tri := PackedVector2Array([pole, pole + Vector2(16, 5) * s, pole + Vector2(0, 10) * s])
		draw_colored_polygon(tri, Color(f["col"]))
		draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[0]]),
				Color(0, 0, 0, 0.55), 1.2 * s)
		draw_circle(fp, 2.6 * s, Color(0, 0, 0, 0.55))


func _draw_map_fog() -> void:
	## 总览里的迷雾：与冒险地图**同一口径**（判定口 = RunState.known_node），
	## 只是格子小一圈 → 云团也按比例缩小（半径都取 `r.size.x` 的百分比）。
	## ⚠️ 只在总览面板内部画，绝不越出面板。
	for cell: Dictionary in RunState.map_cells:
		if RogueMap.is_void(cell):
			continue          # R356：第三层直道之外没有地面
		var id := int(cell["id"])
		if RunState.known_node(id):
			continue
		_draw_map_fog_cell(_mapview_cell_rect(cell), id)


func _draw_map_fog_cell(r: Rect2, _id: int) -> void:
	preload("res://scripts/map_visual.gd").draw_fog(self, r)


func _draw_map_tiles() -> void:
	## 格子底 + 类型色描边（与冒险地图同一套）。与图标分两趟画 —— 中间夹一层通路。
	## R145：看不见内容的格子走**中性底**（按类型染色等于把内容漏出去）。
	for cell: Dictionary in RunState.map_cells:
		if RogueMap.is_void(cell):
			continue          # R356：第三层直道之外没有地面
		var r := _mapview_cell_rect(cell)
		if not RunState.known_node(int(cell["id"])):
			preload("res://scripts/map_visual.gd").draw_room(self, r, false, false)
			continue
		var dtype := RogueMap.display_type(cell)
		var done: bool = RunState.cleared_ids.has(int(cell["id"]))
		var base: Color = UiTheme.MAP_NODE_COLORS.get(dtype, UiTheme.INK_500)
		preload("res://scripts/map_visual.gd").draw_room(self, r, RunState.known_node(int(cell["id"])), done)
		draw_rect(r, Color(base.r, base.g, base.b, 0.85), false, 1.4)


func _draw_map_nodes() -> void:
	var t := float(Time.get_ticks_msec()) * 0.004
	for cell: Dictionary in RunState.map_cells:
		if RogueMap.is_void(cell):
			continue          # R356：第三层直道之外没有地面
		var r := _mapview_cell_rect(cell)
		var id := int(cell["id"])
		var known := RunState.known_node(id)
		# R145：看得见的才画内容（迷雾格的图标一个像素都不画）。
		var dtype := RogueMap.display_type(cell) if known else ""
		var done: bool = RunState.cleared_ids.has(id)
		# 内容：与冒险地图同一套 —— **只用图标**，缺图才回退汉字。
		var icon := UiAssets.node_icon(dtype) if known else null
		if icon != null:
			var ib := MAPVIEW_CELL * 0.62
			var box := Rect2(r.position.x + (r.size.x - ib) * 0.5,
					r.position.y + (r.size.y - ib) * 0.5, ib, ib)
			draw_texture_rect(icon, CardFace.fit_rect(icon.get_size(), box), false,
					Color(1, 1, 1, 0.55) if done else Color.WHITE)
		elif known:
			draw_string(_font_bold, Vector2(r.position.x, r.position.y + 44.0),
					RogueMap.type_mark(dtype), HORIZONTAL_ALIGNMENT_CENTER, r.size.x,
					UI_FS_SUBHEAD, UiTheme.PAGE_MUTED if done else UiTheme.PAGE_INK)
		if _mapview_is_current(cell):
			draw_rect(r.grow(2.5), UiTheme.ACCENT_LIT, false, 2.2)
		elif _mapview_is_next(cell):
			var pulse := 0.5 + 0.5 * sin(t * 3.0)
			draw_rect(r.grow(2.0), Color(0.45, 0.9, 0.5, 0.45 + 0.30 * pulse), false, 2.0)


func _draw_map_legend(pr: Rect2) -> void:
	## 底部图例：八种房间类型各一格 + 两条状态说明。
	var y := pr.position.y + pr.size.y - MAPVIEW_BOT + 8.0
	var x := pr.position.x + 28.0
	for type in ["start", "battle", "elite", "rest", "event", "chest", "bigchest", "unknown"]:
		var base: Color = UiTheme.MAP_NODE_COLORS.get(type, UiTheme.INK_500)
		draw_rect(Rect2(x, y - 10.0, 12.0, 12.0), base, true)
		draw_string(_font, Vector2(x + 16.0, y), RogueMap.type_label(type),
				HORIZONTAL_ALIGNMENT_LEFT, 58, UI_FS_CAPTION, UiTheme.PAGE_INK)
		x += 70.0
	draw_string(_font, Vector2(pr.position.x + 28.0, y + 24.0),
			"金框：当前房间　绿框：可前往　小桥：通路　云：未探索",
			HORIZONTAL_ALIGNMENT_LEFT, pr.size.x - 24.0, UI_FS_CAPTION, UiTheme.PAGE_MUTED)


func _tut_step() -> Dictionary:
	if _tutorial_finished or tutorial_step >= _tutorial.size():
		return {}
	return _tutorial[tutorial_step]


func _tut_update_bar() -> void:
	var step := _tut_step()
	if step.is_empty():
		_tut_bar.visible = false
		return
	_tut_bar.visible = true
	_tut_title.text = "%s · %s" % [GameLevels.display_name(_cur_level), step["title"]]
	# 进度点：◆ 当前 ● 已走完 ○ 还没到
	var dots := ""
	for i in _tutorial.size():
		dots += "◆" if i == tutorial_step else ("●" if i < tutorial_step else "○")
	_tut_prog.text = "%s  步骤 %d/%d" % [dots, tutorial_step + 1, _tutorial.size()]
	_tut_body.text = str(step["text"])
	_tut_task.text = "▶ %s" % step["task"]
	_tut_check.text = ""
	# 高度按正文行数自适应。⚠️ 上限 TUT_BAR_MAX_H(46) **就是**实际高度：
	# 棋盘上沿已上移到 52，36..52 只有 16px，正文行数再多也装不下（引导条现为休眠代码）。
	var lines: int = str(step["text"]).split("\n").size()
	var h: float = clampf(24.0 + lines * 14.0 + 26.0, 40.0, TUT_BAR_MAX_H)
	_tut_bar.size = Vector2(WINDOW_W, h)
	_tut_task.position.y = h - 22.0
	_tut_next_btn.position.y = h - 68.0
	_tut_close_btn.position.y = h - 34.0


func _tut_advance() -> void:
	if _tutorial_finished:
		return
	if tutorial_step < _tutorial.size() - 1:
		tutorial_step += 1
		_tut_update_bar()
	else:
		_tut_close()


func _tut_close() -> void:
	_tutorial_finished = true
	_tut_bar.visible = false
	status_text = "教程完成，自由对局！"
	queue_redraw()


func _tutorial_check(key: String) -> bool:
	## 教程步骤完成判定（对应 Python 版 levels.py 的 _check_* 函数）。
	var own: Array[Placement] = []
	for cell: Vector2i in engine.state.board:
		var p: Placement = engine.state.board[cell]
		if p.owner == GameEngine.SIDE_SELF:
			own.append(p)
	if key == "played":
		return not own.is_empty()
	if key == "moved":
		return own.any(func(p): return p.moved or p.tapped)
	if key == "tapped":
		return own.any(func(p): return p.tapped)
	if key == "dummy_hit":
		# 训练木桩受伤或已离场 = 发生过攻击
		for cell2: Vector2i in engine.state.board:
			var q: Placement = engine.state.board[cell2]
			if q.owner != GameEngine.SIDE_SELF and q.card.id == GameLevels._DUMMY_ID:
				return q.health < GameLevels._DUMMY_HEALTH
		return true  # 木桩不在场 = 已被摧毁
	if key == "fort_played":
		return own.any(func(p): return p.card.kind == "工事")
	if key == "spell_used":
		return engine.log.any(func(line): return str(line).begins_with("使用技能"))
	if key == "turn2":
		return engine.turn_number >= 2
	if key == "practiced":
		return not own.is_empty() or _tutorial_check("spell_used")
	if key == "attack_mode":
		return selection != null and selection[0] == "board" \
				and not attack_targets_arr.is_empty()
	if key.begins_with("card:"):
		var cid := int(key.substr(5))
		return own.any(func(p): return p.card.id == cid)
	if key.begins_with("moved_card:"):
		var nm := key.substr(11)
		return engine.log.any(func(line): return str(line).begins_with("%s 移动" % nm))
	return false


func _tut_poll() -> void:
	## 每帧轮询：当前步骤的完成条件满足 → 显示 ✓（不自动跳步）。
	var step := _tut_step()
	if step.is_empty():
		return
	var key := str(step["check"])
	_tut_check.text = "✓ 本步已完成" if key != "" and _tutorial_check(key) else ""


func _tut_pick_hand(cue_card: String) -> int:
	## 教程提示挑手牌：指定卡名优先；否则付得起 → 费用低 → 靠前。
	var hand := engine.state.hand
	if cue_card != "":
		for i in hand.size():
			if hand[i].card_name == cue_card:
				return i
	var best := -1
	for i in hand.size():
		if best < 0:
			best = i
			continue
		var pa := engine.can_pay_card(hand[i])
		var pb := engine.can_pay_card(hand[best])
		if pa != pb:
			if pa:
				best = i
		elif hand[i].cost_sort_key() < hand[best].cost_sort_key():
			best = i
	return best


func _tut_play_cell() -> Vector2i:
	## 教程提示的目标空格：指定格优先；否则我方半场最前排第一个空格。
	var step := _tut_step()
	if step["cue_cell"] != null:
		return step["cue_cell"]
	for row in [3, 4, 5]:
		for col in FieldState.BOARD_COLS:
			var t := Vector2i(row, col)
			if not engine.state.board.has(t):
				return t
	return Vector2i(5, 0)


func _tut_unit_cell() -> Variant:
	## 教程提示操作的单位格：指定格优先；否则第一个未横置的我方单位。
	var step := _tut_step()
	if step["cue_cell"] != null:
		return step["cue_cell"]
	var fallback = null
	for cell: Vector2i in engine.state.board:
		var p: Placement = engine.state.board[cell]
		if p.owner == GameEngine.SIDE_SELF:
			if fallback == null:
				fallback = cell
			if not p.tapped:
				return cell
	return fallback


func _tutorial_cue_rects() -> Array:
	## 当前步骤的操作提示 → 一组琥珀色闪烁矩形（对应 Python 版 TutorialCue）。
	var step := _tut_step()
	if step.is_empty() or _tutorial_finished:
		return []
	var cue := str(step["cue"])
	var rects: Array = []
	match cue:
		GameLevels.CUE_OWN_HALF:
			rects.append(Rect2(GRID_X, GRID_Y + 3 * CELL - _grid_scroll, GRID_W,
					3 * CELL).intersection(Rect2(GRID_X, GRID_Y, GRID_W, GRID_H)))
		GameLevels.CUE_HAND:
			var n := engine.state.hand.size()
			if n > 0:
				var r0 := _hand_rect(0)
				var r1 := _hand_rect(n - 1)
				# 卡底沉出窗口，框只圈看得见的那一截
				rects.append(Rect2(r0.position,
						Vector2(r1.end.x - r0.position.x, WINDOW_H - r0.position.y)))
		GameLevels.CUE_COST:
			rects.append(Rect2(COST_X, COST_Y, TAP_W + 12, GRID_H))
		GameLevels.CUE_PLAY:
			var ci := _tut_pick_hand(str(step["cue_card"]))
			if ci >= 0:
				rects.append(_hand_cue_rect(ci))
			rects.append(_cell_rect(_tut_play_cell()))
		GameLevels.CUE_UNIT:
			var uc = _tut_unit_cell()
			if uc != null:
				rects.append(_cell_rect(uc))
		GameLevels.CUE_TAPPED:
			for cell: Vector2i in engine.state.board:
				var p: Placement = engine.state.board[cell]
				if p.owner == GameEngine.SIDE_SELF and p.tapped:
					rects.append(_cell_rect(cell))
					break
		GameLevels.CUE_FORT:
			for cell: Vector2i in engine.state.board:
				var p: Placement = engine.state.board[cell]
				if p.owner == GameEngine.SIDE_SELF and p.card.kind == "工事":
					rects.append(_cell_rect(cell))
					break
		GameLevels.CUE_SPELL:
			for i in engine.state.hand.size():
				if engine.state.hand[i].is_spell():
					rects.append(_hand_rect(i))
					break
		GameLevels.CUE_NEXT:
			rects.append(_control_rect(_tut_next_btn))
		GameLevels.CUE_END:
			rects.append(_control_rect(end_turn_btn))
	return rects


func _cell_rect(cell: Vector2i) -> Rect2:
	## R123：格子矩形容器 = 屏幕位置（y 带滚动偏移）。
	return Rect2(GRID_X + cell.y * CELL_W, GRID_Y + cell.x * CELL - _grid_scroll,
			CELL_W, CELL)


func _control_rect(c: Control) -> Rect2:
	## 控件在画布（本节点）坐标系里的矩形：父容器位置 + 控件位置。
	var parent := c.get_parent() as Control
	return Rect2(parent.position + c.position, c.size)


func _draw_tutorial_cue() -> void:
	var rects := _tutorial_cue_rects()
	if rects.is_empty():
		return
	var step := _tut_step()
	var label := str(step["cue_label"])
	var t := Time.get_ticks_msec() / 1000.0
	var alpha := 0.55 + 0.35 * sin(t * 5.0)
	var col := Color(1.0, 0.62, 0.0, alpha)
	for r: Rect2 in rects:
		draw_rect(r, col, false, 3.0)
	_draw_string_nw(_font_bold, UI_FS_CAPTION, label,
			rects[0].position + Vector2(4, -2), Color("a05a00"))
	# 动态鼠标图标：按键侧压下 + 点击波纹（对应 Python 版 guide.draw_mouse_icon）
	var right_click: bool = label.contains("右键")
	var arrow: bool = str(step["cue"]) == GameLevels.CUE_NEXT \
			or str(step["cue"]) == GameLevels.CUE_END
	var focus: Rect2 = rects[0]
	var mouse_pos := Vector2(focus.get_center().x,
			focus.position.y + focus.size.y - 24.0)
	if focus.size.y > CELL * 2:  # 大区域（整片半场/整排手牌）放中上，别挡住目标
		mouse_pos.y = focus.position.y + 40
	_draw_mouse_icon(mouse_pos, right_click, t, arrow)


func _draw_mouse_icon(pos: Vector2, right_click: bool, t: float, arrow: bool) -> void:
	## 简化版鼠标图标：22×32 白色鼠标，按下的那半键高亮 + 两道扩散波纹。
	var w := 22.0
	var h := 32.0
	var body := Rect2(pos - Vector2(w / 2, h / 2), Vector2(w, h))
	var cycle := fmod(t, 1.2) / 1.2          # 1.2 秒一个点击周期
	var pressed := cycle < 0.45
	var phase := cycle * 2.2                 # 波纹相位 0..1
	var col := Color("f77f00")
	# 波纹（从按键半边中心扩散，ease_out 收敛）
	var cx := body.position.x + (w * 0.72 if right_click else w * 0.28)
	var cy := body.position.y + 8
	for k in 2:
		var p: float = fposmod(phase + k * 0.5, 1.0)
		var r := 7.0 + 20.0 * (1.0 - pow(1.0 - p, 2.0))
		draw_arc(Vector2(cx, cy), r, 0, TAU, 24,
				Color(col.r, col.g, col.b, clampf(1.0 - p, 0.05, 1.0)), 2.0)
	# 指工具栏按钮的向上箭头
	if arrow:
		var tip := Vector2(body.get_center().x, body.position.y - 6)
		draw_line(tip, tip + Vector2(0, -16), Color("a05a00"), 3.0)
		draw_colored_polygon(PackedVector2Array([Vector2(tip.x, tip.y - 24),
				Vector2(tip.x - 6, tip.y - 14), Vector2(tip.x + 6, tip.y - 14)]),
				Color("a05a00"))
	# 鼠标本体 + 左右键 + 滚轮
	draw_rect(body, Color.WHITE)
	draw_rect(body, Color("37474f"), false, 2.0)
	var split := body.position.y + h * 0.42
	var hit_dy := 2.0 if pressed else 0.0
	var active := col if pressed else Color("f2f2f2")
	# 左键半边
	var lrect := Rect2(body.position.x, body.position.y, w / 2 - 1, split - body.position.y + hit_dy)
	draw_rect(lrect, active if not right_click else Color("f2f2f2"))
	draw_rect(lrect, Color("37474f"), false, 1.0)
	# 右键半边
	var rrect := Rect2(body.position.x + w / 2 + 1, body.position.y, w / 2 - 1, split - body.position.y + hit_dy)
	draw_rect(rrect, active if right_click else Color("f2f2f2"))
	draw_rect(rrect, Color("37474f"), false, 1.0)
	# 滚轮
	draw_rect(Rect2(body.get_center().x - 2, body.position.y + 3, 4, 8), Color("cfd8dc"))


# ------------------------------------------------------------ 回合流程

func _ensure_pick_visible(kind: String) -> void:
	## R376：**收起的选卡页必须点得回来**。
	## 玩家按 Esc / 右键把选卡页收起（`_pick.collapse()`）之后，选卡页只是 `visible`
	## 变 false、`_cfg` 还在 → `_sync_pick()` 认为「已经在选」不会重开。
	## 于是点「结束回合」只会得到一句「请先选择」，面板却要玩家自己去点顶部那条
	## 「继续选择」浮条 —— 实战里极容易被当成「回合卡死」（用户报的就是这个）。
	## 现在凡是被 pending 拦下的收尾口都先过这一道：面板不可见就当场弹回来。
	if _pick == null or engine == null or kind == "":
		return
	if _pick.is_view():
		return
	if _pick.is_picking() and _pick.kind() == kind:
		if not _pick.visible:
			_pick.reopen()
			queue_redraw()
		return
	_pick.open(_build_pick_cfg(kind))
	queue_redraw()


func _on_end_turn() -> void:
	if engine == null or engine.over:
		return
	# R376：这几条「要先选完才能过回合」的守卫，一律先把选卡页弹回来再说 ——
	# 只发一句提示而不弹面板，就是玩家眼里的「卡住了」。
	if engine.crow_pending:
		_ensure_pick_visible("crow")
		_say("乌鸦：请先选择一张要回到手牌的盟友")
		return
	if engine.regret_pending:
		_ensure_pick_visible("regret")
		_say("懊悔：请先选择一张要让它消失的其他职业卡")
		return
	if engine.whale_pending:
		_ensure_pick_visible("whale")
		_say("鲸鱼之怒：请先点一张卡取回，或点「不选了」结束取牌")
		return
	if engine.endless_pending:
		_ensure_pick_visible("endless")
		_say("无尽黑暗：请先从手牌里选一张弃掉（不能不选）")
		return
	if engine.rebirth_pending:
		_ensure_pick_visible("rebirth")
		_say("新生：请先从手牌里选一张使其消失（不能不选）")
		return
	if engine.recruit_pending:
		_ensure_pick_visible("recruit")
		_say("招募：请先从这三张里选一张加入手牌")
		return
	if _recall_pending():
		_ensure_pick_visible("recall")
		_say("%s：请先选择一张要回到手牌的卡" % _recall_mode())
		return
	if engine.foresight_mode or engine.foresight_pick:
		if engine.foresight_pick:
			_ensure_pick_visible("foresight")
		_say("预判：请先完成选择")
		return
	if engine.paint_pending:
		_say("涂装：请先点一个己方单位，或右键放弃")
		return
	# R395（用户报「提示选择进行中，最上方旧的按钮却好像能点」）：场景级的几个手牌目标
	# 选卡（填充 / 系统升级 / 回收 / 英雄代价）以前**不在**这条守卫里 —— 选卡页是全屏的，
	# 大按钮点不到，但顶栏那个 Button 画在本层之上照样收得到点击，于是能「选到一半就把回合交了」。
	if _pick != null and _pick.is_picking() and not _pick.is_view():
		_ensure_pick_visible(_pick.kind())
		_say("请先完成当前的选择")
		return
	if _net_mode:
		# 联机：发给对方 → 本机进入对方回合 → 等待回放
		if engine.current_side != GameEngine.SIDE_SELF or _net_replaying:
			status_text = "等待 %s 行动…" % NetSession.opp_name
			return
		_pass_moved_pending()
		_net_send({"type": "end_turn"})
		_clear_selection()
		engine.end_turn()
		if not engine.over:
			status_text = "等待 %s 行动…" % NetSession.opp_name
		queue_redraw()
		return
	if engine.current_side != GameEngine.SIDE_SELF:
		return
	_pass_moved_pending()
	_clear_selection()
	engine.end_turn()
	if engine.over:
		queue_redraw()
		return
	if not engine.ai_enabled:
		# 教程关：对手不行动，直接轮回我方
		engine.end_turn()
		status_text = "第 %d 回合：费用重置为 %d，抽 5 张%s" % [engine.turn_number,
				engine.max_energy(), _whisper_suffix()]
		_show_banner(GameI18n.ui("battle", "BATTLE_TURN_SELF", "我方回合 · 第 %d 回合") % engine.turn_number, UiTheme.SIDE_SELF_TEXT)
		sfx.play("turn")
		queue_redraw()
		return
	status_text = GameI18n.ui("battle", "BATTLE_TURN_OPPONENT", "对手回合") + "…"
	_show_banner(GameI18n.ui("battle", "BATTLE_TURN_OPPONENT", "对手回合"), Color("8a2b2b"))
	sfx.play("turn")
	queue_redraw()
	_foe_phase = true                      # R388：这条回合的演出按倍速走
	_ai_stall_n = 0                        # R400：新的一轮敌方回合，停滞计数归零
	_ai_stall_cell = Vector2i(-1, -1)
	_ai_timer.wait_time = _ai_step_sec()
	_ai_timer.start()


func _ai_step() -> void:
	# R360：死亡效果还在等击破演出 → 这一拍先跳过（下一次 timer 再来）。
	# 不这样的话 AI 会在「死亡未结算」的中间态上继续决策。
	# R362：诅咒展示同理 —— 演出没播完就别推 AI 的下一步。
	if _death_wait() or _curse_busy():
		return
	# R572：组合页挂着 → AI 这一拍不动。宝石兽可能在**敌方回合**被打死并立刻给一次组合，
	# 页面全屏盖着；AI 要是继续打，玩家就只能盲着拖卡（而且 pending 期间玩家操作本来就被锁）。
	# 玩家确认 / 落空后 pending 清掉，时间器下一拍自然续上。
	if engine.assemble_combo_pending:
		return
	if engine.over:
		_ai_timer.stop()
		status_text = "对局结束：%s（%s）" % [engine.result, engine.result_reason]
		queue_redraw()
		return
	var queue := engine.ai_action_queue()
	if queue.is_empty():
		_ai_timer.stop()
		engine.end_turn()
		if not engine.over:
			status_text = "第 %d 回合：费用重置为 %d，抽 5 张%s" % [engine.turn_number,
				engine.max_energy(), _whisper_suffix()]
			_show_banner(GameI18n.ui("battle", "BATTLE_TURN_SELF", "我方回合 · 第 %d 回合") % engine.turn_number, UiTheme.SIDE_SELF_TEXT)
			sfx.play("turn")
		queue_redraw()
		return
	# R400：**AI 卡死兜底**。同一格连着好几拍都还排第一 —— 说明它这次行动既没
	# 横置、也没换人（`_assassin_act` 闪现未落地 / 被禁足就是这种）。
	# 用户报过「敌方回合一直不动」，代价太大，这里宁可强行跳过它。
	var head: Vector2i = queue[0]
	if head == _ai_stall_cell:
		_ai_stall_n += 1
	else:
		_ai_stall_cell = head
		_ai_stall_n = 1
	if _ai_stall_n >= AI_STALL_LIMIT:
		_ai_stall_n = 0
		_ai_stall_cell = Vector2i(-1, -1)
		if engine.ai_force_tap(head):
			_say("对手停滞，已跳过该单位")
	engine.run_ai_unit(queue[0])
	queue_redraw()


# ------------------------------------------------------------ 绘制

func _draw() -> void:
	if engine == null:
		return
	# 背景：铺满整个窗口（R133 起是**当层的地图底图**，见 _refresh_bg_texture）
	# R519：宽屏下舞台只有 1280 宽，背景要往外溢出去覆盖两侧留白。
	var bleed := UiTheme.bleed_rect(self)
	if _bg_tex != null:
		draw_texture_rect(_bg_tex, bleed, false)
		draw_rect(bleed, COL_BG_SCRIM, true)
	else:
		draw_rect(bleed, COL_BG)
	# 屏幕震动：棋盘相关绘制整体偏移（面板/结算不受影响）
	var shake := Vector2.ZERO
	if _now() < _shake_until:
		shake = _shake_offset()
	_shake_cur = shake   # R433：自绘贴图要临时改 transform，用完必须还原成这个值
	# ---- R146：棋盘区（唯一受开场缩放影响的段落）----
	# 震动与缩放叠在**同一条 transform** 上。`draw_set_transform` 是 CanvasItem 的共享
	# 状态 → 棋盘区画完必须复位，下面的遮罩 / 面板 / 手牌全在屏幕空间。
	_begin_board_transform(shake)
	_draw_grid()
	_draw_board_cards()
	_draw_dying()
	_draw_attack_fx()  # 弹道必须在卡面上方，近距离也能看到接触帧。
	_draw_flashes()
	_draw_ghosts()
	_draw_air_raid_marks()   # R451：空袭标记格（红色准星）—— 在可点高亮之下
	_draw_laser_aim()        # R722：激光巨炮的两列瞄准提示线（整列警告，压在准星同层）
	_draw_highlights()
	_draw_bursts()
	_draw_pierce_lines()   # R1013：践踏的格间穿透线（棋盘空间）
	_draw_clock_fx()     # R836：缺陷时钟的时针转动（压在爆点之上）
	_draw_trap_fx()      # R669：陷阱触发素材图（压在卡牌之上、通用光带之下）
	_draw_battle_fx()    # R670：通用特效素材图（断链 / 技能通用 / B 档）
	_draw_primal_fx()
	_draw_cues()          # R288：通用效果演出（脉冲 / 光带 / 卡名）—— 压在卡牌之上才看得见
	_draw_rev_fx()        # R357：转阶段特效（蜂窝电磁屏障 / 燃烧）—— 盖在启示者卡面上
	_draw_wake_rings()
	# R139：边框跟着战场本体滚动 → 顶带 / 底带会越过可视窗上下沿，必须**先画边框、
	# 再画遮罩**把溢出裁掉；顺序反了边框就会糊在工具栏与手牌上。
	# R146：放大后边框的**左右边带**也会外推 → 遮罩范围要四周一起按比例摊开（见该函数）。
	_draw_grid_frame()
	draw_set_transform(shake, 0.0, Vector2.ONE)   # 复位缩放，回到屏幕空间（只留震动）
	_draw_grid_mask()
	_draw_lone_fx()     # R628：独行吞卡演出（光柱要斜着拉，必须在屏幕空间）
	_draw_meteors()          # R430：流星画在遮罩**之后** —— 上方空间本来就窄，
	_draw_naval_beam()       # R431：舰炮竖直激光（同样要越过遮罩，从画面顶端下来）
	_draw_cannon_beams()     # R449：充能巨炮的竖直炮击（炮口在顶端，落一格）
	_draw_knives()           # R433：飞刀（主刀 + 弹跳链）
	                         # 放在棋盘变换里会被裁成「凭空冒爆点」
	_draw_purge_wave()       # R434：启示者清场冲击波（从它身上径向扫开，越过遮罩）
	_draw_flames()           # R434：火焰（灰烬龙战吼 / 清场落点）
	_draw_breaths()          # R645：龙息喷流（压在火焰之上，火舌才盖得住目标格）
	_draw_shield_fx()        # R434：电磁屏障被击中（护盾球 + 电弧）
	# R884：战场读数层 —— 数值条与就绪光环**最后画**，任何特效、任何边框都盖不住。
	#   坐标回放一次棋盘变换（震动 + 开场缩放），画完复位回当前的屏幕空间（只留震动）。
	_begin_board_transform(_shake_cur)
	_draw_board_stats()
	_draw_board_ready_auras()
	_draw_board_state_auras()   # R884d：状态环压在就绪环之上（状态比「还能动」更紧急）
	_draw_board_damage_caps()   # R1015：锁血剩余量（压在环之上 —— 它是数字）
	draw_set_transform(_shake_cur, 0.0, Vector2.ONE)
	_draw_grid_caption()
	_draw_speech_bubbles()   # R386：对话气泡 —— 压在卡牌之上、面板与手牌之下
	_draw_floaters()
	# ---- 面板区：一律画在遮罩**之后** ----
	# R146 起遮罩会横向加宽（棋盘放大时把外溢的石色裁掉）→ 两侧栏位若先画就会被裁掉。
	_draw_cost_zone()
	_draw_deck_and_discard()
	_draw_deck_fly()
	_draw_hp_banner()
	_draw_hp_surge()        # R1013：漏到 HP 的冲击线（屏幕空间，压在横幅上）
	_draw_hp_damage_cap_plate()   # R1015：玩家 HP 侧锁血剩余量（排在冲击线之后，读数不被盖）
	_draw_enemy_effects()
	_draw_end_turn_big()     # R391：道具栏上方的大号「回合结束」
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)  # 结束震动，后续 UI 不抖
	_draw_level_plate()
	_draw_trap_bar()             # R663：右侧资源列上方的 3 槽陷阱栏
	_draw_hand_base()
	_draw_hand()
	_draw_hand_fly()
	_draw_transform_fx()
	_draw_turn_owner_fx()
	_draw_pow_fx()
	_draw_heal_fx()
	_draw_impacts()
	_draw_reject_fx()
	_draw_screen_flash()
	_draw_curse_show()     # R362：诅咒展示（暗幕 + 卡面）—— 盖在手牌与面板之上
	_draw_fort_show()      # R869：失控要塞随机释放的立卡（暗幕 + 卡面）—— 同一层
	# R436：麻痹塞牌（小卡飞向弃牌区 + 落地后的黄色电流）。
	# ⚠️ 必须画在**这之后**：飞卡要从棋盘横穿到右栏，路上正好压着大号「回合结束」
	#    按钮，插在 `_draw_deck_and_discard()` 后面会整段被那个面板盖掉 —— 出图
	#    只看得见电流、看不见「有一张牌飞进去了」。
	_draw_paralyze_fx()
	_draw_drag()
	_draw_trap_drag()            # R663：陷阱拖拽幽灵图压在最上层
	_draw_info_panel()
	_draw_mention_tip()
	if _log_visible:
		_draw_log_panel()
	if _map_visible:
		_draw_map_panel()

	if _deck_visible:
		# R207：右下牌堆 = **现有卡组**（本场还没抽到的牌，会越抽越少）
		var deck_title := "剩余牌堆 %d 张（本场未抽到 · 同名合并）" % engine.state.deck.size()
		_draw_zone_panel(deck_title,
				_zone_panel_cards(), _zone_panel_counts())
	if _run_deck_visible:
		# R207：顶栏「卡组」= **完整卡组**（本局构筑的整副牌）
		var run_title := "完整卡组 %d 张（本局构筑 · 同名合并）" % _run_deck_cards().size()
		_draw_zone_panel(run_title, _zone_panel_cards(), _zone_panel_counts())
	if _void_visible:
		_draw_zone_panel("消耗区 %d 张（相同卡合并；消失的卡本场对战不再出现）" % engine.state.void_count,
				_zone_panel_cards(), _zone_panel_counts())
	if _effects_visible:
		_draw_zone_panel("效果区 %d 张（同名合并，正面朝上，持续生效中）" % engine.state.effects.size(),
				_zone_panel_cards(), _zone_panel_counts())
	if _enemy_effects_visible:
		_draw_zone_panel("敌方效果 %d 张（同名合并，开局启用，持续生效中）" % engine.state.enemy_effects.size(),
				_zone_panel_cards(), _zone_panel_counts())
	# R614：区域面板（完整卡组 / 牌堆 / 消耗区 / 效果区）会盖住左栏信息面板 ——
	#   卡组一多 `pw` 几乎满屏（实测 30 张时 px≈73，左栏被整个吃掉），
	#   悬停那张卡的「字段 / 机制词条」解释必须画在面板**之上**，
	#   否则玩家在「查看完整卡组」里永远查不到「次元」「组合」是什么。
	#   底下一层（左栏 `_draw_info_panel()`）留着：卡组小时两处都看得到，不冲突。
	if _hover_card != null and _hover_zone_rect.size.x > 0.0:
		CardFace.draw_affix_index(self, _hover_card, _hover_zone_rect, _font, _font_bold,
				172.0, Rect2(0.0, 0.0, WINDOW_W, WINDOW_H))
	if _relics_visible:
		_draw_relic_panel()
	_draw_relic_tip_panel()
	_draw_tool_tip_panel()   # R782：工具槽的完整效果说明（电脑悬浮 / 安卓点一下上膛）
	_draw_tutorial_cue()
	_draw_confetti()
	_draw_banner()
	# R189：选卡面板已统一为 PickOverlay 子节点（自己画自己）；
	# 这里只画「收起态」的继续选择浮条（画在横幅之后，不能被盖住）。
	if _pick != null and _pick.is_picking() and not _pick.visible:
		_draw_pick_banner()
	if engine.foresight_mode:
		_draw_foresight_mode()
	if _ee_popup:
		_draw_enemy_effect_popup()   # R197：开场敌方效果弹窗（画在最上层）
	if engine.over and _over_shown:
		_draw_game_over()


func _art(card: CardData, rect: Rect2) -> void:
	var tex := CardFace.art_for(card.pic_id())   # R637：产物 id 归 0，取图认 pic_id
	if tex == null:
		return
	# 保持比例放进插图区
	var tr := CardFace.fit_rect(tex.get_size(), rect)
	draw_texture_rect(tex, tr, false)


func _draw_card_face(card: CardData, rect: Rect2, hp: int, selected: bool, is_tapped: bool,
		cost_override := -1, power_override := -1, on_board := false, sleeping := false,
		phase := 0, speed_override := -1, range_override := -1,
		state_slots: Array = [], armor := 0) -> void:
	## 卡面一律按 rect 完整排版（含手牌）—— 卡底沉出窗口下沿的那截由视口裁掉，
	## 卡面内容**不做**任何偏移补偿：卡片是一个整体，被挡住就挡住。
	## cost_override >= 0 且不等于卡面费用 → 在费用圆上重画**绿色**数字，
	## 让玩家一眼看出「这张卡现在更便宜」（协同攻击等动态减费）。
	## power_override >= 0 → 用实际力量重画左下角标（战场单位传 effective_power()）。
	## speed_override / range_override >= 0（R387）→ 同理重画鞋 / 弓（战场单位传
	##   effective_speed() / effective_range()）—— 启示者阶段 2 的「速 -1」以前只进了
	##   引擎与左侧详情栏，卡面鞋子还在写卡库原值 2（用户实测报的显示 bug）。
	## on_board = true → 卡面的「种类 · 字段」行只写**上场之后仍然有用**的字段
	##   （R118：交换 / 幻影 是打出那一刻的规则，落在格子上之后再标就是噪音）。
	## name_only = true（战斗内一律）→ 卡面**只画卡名**，不画种类·字段与效果文 ——
	##   效果详情由悬停/点选的描述面板提供（左侧信息栏「悬停优先，其次选中的卡」）。
	# ⚠️ 位置参数：第 16 = `adventure_frame`（战斗卡面**要**冒险框，原样传 true）、
	#    第 17 = `record_seen`（画出来 = 玩家见过，必须 true）、第 18 才是 `state_slots`、
	#    第 19 = `armor`（R692b：战场单位传 `Placement.armor`，画在生命徽章正上方）。
	#    漏一个就会让数组落到 bool 位上（R656 第一次改就是这么炸的）。
	CardFace.draw(self, card, rect, hp, selected, is_tapped, _font, _font_bold, power_override,
			on_board, sleeping, true, phase, speed_override, range_override, true, true,
			state_slots, armor)
	if not card.x_cost and cost_override >= 0 and cost_override != card.cost:
		# ⚠️ R122：**必须走 CardFace.draw_badge()**（同一个槽位的唯一绘制口）。
		# 这里原来自己 `draw_circle` 盖一个纯色圆盘 —— R115 把费用徽章换成
		# 「水晶图标 + 数字」之后，那一圈圆盘会把图标整个盖掉，于是「降费后
		# 宝石图标不再能正确显示」（用户实测反馈）。改调公开口之后，
		# 图标照旧、只有**数字**变绿，减费的信号一点没丢。
		CardFace.draw_badge(self, _font_bold,
				CardFace.cost_badge_center(rect, CardFace.art_frame_kind(card)),
				CardFace.badge_radius(rect), CardFace.badge_font(rect), "cost",
				str(cost_override), COL_COST_LOW_BG, COL_COST_LOW_FG)


func _draw_card_back(rect: Rect2, tags := "") -> void:
	if _back_tex != null:
		draw_texture_rect(_back_tex, rect, false)
	else:
		draw_rect(rect, Color.BLACK)
		var inset: float = minf(rect.size.x, rect.size.y) * 0.18
		draw_line(rect.position + Vector2(inset, inset),
				rect.end - Vector2(inset, inset), Color.WHITE, 2.0)
		draw_line(Vector2(rect.end.x - inset, rect.position.y + inset),
				Vector2(rect.position.x + inset, rect.end.y - inset), Color.WHITE, 2.0)
	draw_rect(rect, Color("20283f"), false, 1.5)


## R138：背景换成**当层地图底图**（R133）之后，直接画在图上的文字必须自带描边才看得清。
## 两个文字助手在**没有显式指定**描边时（`outline <= 0`）自动补一圈近黑的暖色描边，
## 宽度随字号自适应（`_auto_outline`）—— 亮底（信息栏 / 各类面板）上几乎看不出，
## 底图上却能压住杂色。徽标那套**显式**白描边（传 `outline > 0`）完全不受影响。
const TEXT_OUTLINE_COL := Color(0.05, 0.04, 0.03, 0.85)


# ------------------------------------------------------------ R140：图底文字「带背景条」
## 描边压不住花哨的当层地图底图（用户实测「即使描边还是看不清」）→ 统一改成
## **深色半透明底条 + 细亮边 + 亮字**。只给**画在地图上**的文字用；
## 卡面 / 面板 / 徽章 / 铭牌内部本来就有底，保持原样不动。
## ⚠️ 用了底条之后字必须换成**亮色** —— 原来的 INK_600(#555) / STAT_POWER(#8a5f00) /
## SIDE_SELF_TEXT(#1b5e20) 都是给**浅底**挑的深色，压在深底条上等于看不见。
const TEXT_BG := Color(0.05, 0.043, 0.035, 0.76)
const TEXT_BG_EDGE := Color(1.0, 0.95, 0.80, 0.16)
const TEXT_BG_PAD_X := 6.0
const TEXT_BG_PAD_Y := 3.0
const TXT_LIGHT := Color("f2ecdd")    # 一般文字（亮米白）
const TXT_SELF := Color("9fe0a6")     # 我方（绿）
const TXT_FOE := Color("ffb3b3")      # 敌方（红）
const TXT_POWER := Color("ffd27a")    # 费用 / 力量（金）
const TXT_WARN := Color("ff9a76")     # 警示（手牌满 / 闪躲）
const FX_ENERGY_SPEND := Color("8fb4d8")  # 费用支出飘字（收入复用 TXT_POWER 金）


func _auto_outline(px: int) -> int:
	return clampi(int(round(px / 4.0)), 2, 5)


func _draw_string_box_center(font: Font, px: int, text: String, center: Vector2,
		col: Color, bg := TEXT_BG) -> void:
	## R140：居中 + 背景条。先量文本尺寸铺底，再走 _draw_string_center 写字。
	if px < 7:
		px = 7
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px)
	var block_h := font.get_height(px) * float(text.split("\n").size())
	var rect := Rect2(center.x - sz.x * 0.5 - TEXT_BG_PAD_X,
			center.y - block_h * 0.5 - TEXT_BG_PAD_Y,
			sz.x + TEXT_BG_PAD_X * 2.0, block_h + TEXT_BG_PAD_Y * 2.0)
	_text_bg_plate(rect, bg)
	_draw_string_center(font, px, text, center, col, -1)


func _draw_string_box_nw(font: Font, px: int, text: String, pos: Vector2,
		col: Color, bg := TEXT_BG) -> void:
	## R140：左上锚（pos = 首行**基线**，与 _draw_string_nw 同语义）+ 背景条。
	if px < 7:
		px = 7
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px)
	var block_h := font.get_height(px) * float(text.split("\n").size())
	var rect := Rect2(pos.x - TEXT_BG_PAD_X, pos.y - font.get_ascent(px) - TEXT_BG_PAD_Y,
			sz.x + TEXT_BG_PAD_X * 2.0, block_h + TEXT_BG_PAD_Y * 2.0)
	_text_bg_plate(rect, bg)
	_draw_string_nw(font, px, text, pos, col, -1)


func _text_bg_plate(rect: Rect2, bg: Color) -> void:
	## 文字底条本体：深色半透明块 + 一圈细亮边（把字从地图底图上托出来）。
	draw_rect(rect, bg, true)
	draw_rect(rect.grow(0.5), Color(TEXT_BG_EDGE.r, TEXT_BG_EDGE.g, TEXT_BG_EDGE.b,
			TEXT_BG_EDGE.a * (bg.a / maxf(0.001, TEXT_BG.a))), false, 1.0)


func _draw_string_center_fit(font: Font, px: int, text: String, center: Vector2,
		max_w: float, col: Color) -> void:
	## R472（用户报「预判这张卡选项文本太长溢出框了」）：**定宽居中**画一行字。
	## 与 `_draw_string_center()` 的唯一区别 —— 它保证文字不超出 `max_w`：
	##   ① 逐级降字号直到放得下（最低 FIT_MIN_PX）；
	##   ② 降到最低还放不下，就按宽度截断、末尾补省略号。
	## 定宽框（预判①②选项、选卡页标题）一律用它 —— 裸的 `_draw_string_center`
	## 是按文字宽度算起点的，文字一长就往两边一起探出框外。
	const FIT_MIN_PX := 9
	var size: int = px
	var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	while w > max_w and size > FIT_MIN_PX:
		size -= 1
		w = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var shown := text
	if w > max_w:
		# 截断循环必须有硬上限：绘制代码里不留「只靠条件终将成立」的死循环。
		var cut: int = text.length()
		var guard := 0
		while cut > 1 and guard < 256:
			cut -= 1
			shown = text.substr(0, cut) + "…"
			if font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= max_w:
				break
			guard += 1
	_draw_string_center(font, size, shown, center, col)


func _draw_string_center(font: Font, px: int, text: String, center: Vector2, col: Color,
		outline := 0, outline_col := UiTheme.SURFACE) -> void:
	if px < 7:
		px = 7
	# Godot 4 在 width=-1（不换行）时会忽略对齐参数，文字会从 pos 点向右延伸（即左对齐）。
	# 因此这里手动按文本宽度计算偏移，使文字真正以 center 为中心居中。
	var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var pos := Vector2(center.x - w * 0.5, center.y + px * 0.36)
	# R309（用户口径）：outline 传**负数** = 明确不描边。小字号上 `_auto_outline()` 给 2px，
	# 笔画本来就细，描一圈反而糊成一片（道具栏的「雕像（3）」就是这样看不清的）。
	if outline < 0:
		outline = 0
	elif outline == 0:
		outline = _auto_outline(px)
		outline_col = TEXT_OUTLINE_COL
	if outline > 0:
		draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px,
				outline, outline_col)
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, col)


func _draw_string_nw(font: Font, px: int, text: String, pos: Vector2, col: Color,
		outline := 0, outline_col := UiTheme.SURFACE, max_w := 0.0) -> void:
	if px < 7:
		px = 7
	# R602：给了宽度就按宽度**缩字号**（单行）。左栏的卡名 / 费用 / 词条行原本用
	# width=-1 硬画，长名字会直接冲出 296px 的信息栏、压到战场或面板框线上。
	if max_w > 1.0:
		px = UiTheme.fit_font_size(font, text, max_w, 9999.0, px, 8)
	if outline < 0:
		outline = 0            # R309：负数 = 明确不描边
	elif outline == 0:
		outline = _auto_outline(px)
		outline_col = TEXT_OUTLINE_COL
	if outline > 0:
		draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px,
				outline, outline_col)
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, col)


func _draw_grid() -> void:
	# Continuous terrain follows the logical board and its existing scroll transform.
	var terrain := UiAssets.get_tex("adventure_shared/battlefield_%d" % clampi(RunState.current_layer, 1, 3))
	if terrain != null:
		draw_texture_rect(terrain, Rect2(GRID_X, GRID_Y - _grid_scroll, GRID_W, GRID_CONTENT_H), false)
	_draw_field_markers()
	if not engine.state.trap_fields.is_empty():
		_draw_trap_markers()      # R663：已布置的陷阱（非卡牌场地，独立一张表）
	if not engine.state.sealed_cells.is_empty():
		_draw_seal_markers()      # R839：大蒜封住的格子（不可使用）
	# 火墙术（9084）：正在燃烧的横行（引擎是唯一数据源，施放方下次回合开始自动熄灭）
	for fw_row in engine.fire_wall_rows():
		var fw_rect := Rect2(GRID_X, GRID_Y + fw_row * CELL - _grid_scroll, GRID_W, CELL)
		draw_rect(fw_rect, Color(1.0, 0.42, 0.10, 0.20))
		draw_rect(fw_rect, Color("ff6a00"), false, 2.0)
		_draw_string_box_center(_font_bold, UI_FS_MICRO, "火墙",
				Vector2(GRID_X + GRID_W - 18, GRID_Y + fw_row * CELL + 11 - _grid_scroll),
				Color("ff9a3c"))
	# ⚠️ R863：这里原本有「敌我下框线 + 横置『→』角标」，两项都已删除：
	#   · 横置标记：店长口径「格子上也不再需要显示 ↑/→ 标记（现在有可行动效果了）」——
	#     「还能不能动」由青色就绪光环（`_draw_ready_aura`）表达，方向箭头是重复信息，
	#     而且在 66px 宽的卡上它会直接压住卡名框右端；
	#   · 敌我下框线：格底数值条（`_draw_cell_stats`）的顶线已经按敌我分色，
	#     旧线现在正好落在条底下，留着只是被盖住。


func _board_has_pulsing_field() -> bool:
	## 场上**有没有会脉动的场地**（一次性场地）。R83：持续型场地（清泉）是静止的，
	## 只有一个清泉在场上时不需要逐帧重绘 —— 这是 `_process` 里的重绘判据。
	if engine != null and not engine.state.trap_fields.is_empty():
		return true   # R663：陷阱格带呼吸描边，得逐帧重绘
	if engine != null and not engine.state.sealed_cells.is_empty():
		return true   # R839：大蒜封锁格同样带呼吸描边
	if engine == null or engine.state.field_effects.is_empty():
		return false
	for c: Vector2i in engine.state.field_effects:
		if not GameEngine.is_persistent_field(engine.state.field_at(c)):
			return true
	return false


func _draw_air_raid_marks() -> void:
	## R451：空袭（9209，敌方效果卡）的**标记格** —— 玩家回合开始时引擎随机点 5 格，
	## 敌方行动前逐一砸落。
	## 画法刻意与「场地（陷阱）」区分开：陷阱是斜纹底 + 名字角标，空袭是**红色准星**
	## （四角括号 + 中心十字）+ 呼吸描边 —— 读成「这一格被点名了」，而不是「这格埋了东西」。
	## 判据只读 `engine.state.air_raid_cells`（引擎是唯一数据源）；伤害数字读
	## `engine.air_raid_damage()` —— 界面**绝不**自己算 10 + 2n，两处口径分叉就会变成
	## 「角标写 12、实际掉 10」。
	if engine == null:
		return
	var cells: Array[Vector2i] = engine.state.air_raid_cells
	if cells.is_empty():
		return
	var t := float(_now()) / 1000.0
	var pulse := (sin(t * 3.4) + 1.0) * 0.5
	var col := Color(1.0, 0.34, 0.26, 0.55 + pulse * 0.40)
	var cross_col := Color(1.0, 0.42, 0.32, 0.70 + pulse * 0.30)
	var arm := 11.0
	var inset := 5.0
	for cell: Vector2i in cells:
		var rect := _cell_rect(cell)
		var a := rect.position + Vector2(inset, inset)
		var b := rect.position + rect.size - Vector2(inset, inset)
		# 四角括号
		draw_line(a, a + Vector2(arm, 0), col, 2.5)
		draw_line(a, a + Vector2(0, arm), col, 2.5)
		draw_line(Vector2(b.x, a.y), Vector2(b.x - arm, a.y), col, 2.5)
		draw_line(Vector2(b.x, a.y), Vector2(b.x, a.y + arm), col, 2.5)
		draw_line(Vector2(a.x, b.y), Vector2(a.x + arm, b.y), col, 2.5)
		draw_line(Vector2(a.x, b.y), Vector2(a.x, b.y - arm), col, 2.5)
		draw_line(b, b - Vector2(arm, 0), col, 2.5)
		draw_line(b, b - Vector2(0, arm), col, 2.5)
		# 中心十字：只画四段短线，别拉满整格 —— 拉满会把卡面糊掉
		var c := rect.position + rect.size * 0.5
		for d in [Vector2(1.0, 0.0), Vector2(0.0, 1.0)]:
			draw_line(c - d * 10.0, c - d * 4.0, cross_col, 2.0)
			draw_line(c + d * 4.0, c + d * 10.0, cross_col, 2.0)
	# 角标只写一次：挂在这批标记格**外接框的上沿居中**（夹在棋盘可视范围内），
	# 写「空袭 -N」—— N 是这一轮真正会落下来的伤害（含每回合 +1，R483）。
	# ⚠️ 原来塞在第一个格子的右下角：9px 红字压在卡面描边和数值徽章上，实机基本读不出来。
	var tag := "空袭 -%d" % engine.air_raid_damage()
	var bbox := _cells_bbox(cells)
	var tag_pos := Vector2(bbox.position.x + bbox.size.x * 0.5,
			maxf(GRID_Y + 13.0, bbox.position.y - 3.0))
	_draw_string_box_center(_font_bold, UI_FS_LABEL, tag, tag_pos, Color(1.0, 0.88, 0.82))


# ------------------------------------------------------------ R663 陷阱栏 / 拖放

func _trap_slot_rect(i: int) -> Rect2:
	## 3 槽竖排、与右侧资源列同列同中轴（唯一几何口：绘制与命中都走这里）。
	return Rect2(TRAP_BAR_X, TRAP_BAR_Y + float(i) * (TRAP_BAR_SIZE + TRAP_BAR_GAP),
			TRAP_BAR_SIZE, TRAP_BAR_SIZE)


func _trap_slot_at(pos: Vector2) -> int:
	for i in RunState.TRAP_SLOTS:
		if _trap_slot_rect(i).has_point(pos):
			return i
	return -1


func _trap_discard_rect(i: int) -> Rect2:
	## R695（用户口径「现有道具可以丢弃」）：「×」小徽章骑在槽的右上角之外。
	## ⚠️ 20×20 不算大，所以它只占「角上那一块」——槽中心的正常点按 / 拖放一点都不受影响；
	##    并且在命中判定里**排在槽本身之前**，否则永远点不到。
	var r := _trap_slot_rect(i)
	return Rect2(r.position.x + r.size.x - 12.0, r.position.y - 8.0, 20.0, 20.0)


func _try_discard_tool(slot: int) -> void:
	## R695：丢弃栏位里的工具。**两段式**：第一次点只「上膛」，`TOOL_DISCARD_MS` 内
	## 再点同一个 × 才真的丢。理由：丢工具不可逆，而战斗界面里每一秒都在读盘面，
	## 弹一个模态确认框要两次动作才能消掉、还挡住战场 —— 同一个小 × 点两次最省事。
	var id := RunState.trap_at(slot)
	if id <= 0:
		return
	var td: TrapData = TrapRepo.load_json().get_trap(id)
	var nm := td.trap_name if td != null else "工具"
	var now := Time.get_ticks_msec()
	if _trap_discard_arm == slot and now <= _trap_discard_until:
		RunState.discard_trap(slot)
		_trap_discard_arm = -1
		_trap_discard_until = 0
		_say("已丢弃「%s」，栏位空出来了" % nm)
	else:
		_trap_discard_arm = slot
		_trap_discard_until = now + TOOL_DISCARD_MS
		_say("再点一次「×」就丢弃「%s」（不可撤销）" % nm)
	queue_redraw()


func _discard_tool_now(slot: int) -> void:
	## R754：按钮栏上的「丢弃」——**点它就是确认**（栏本身已经是第二段动作，
	## 再套一层「同一个 × 点两次」就要按三下）。右上角「×」那条两段式路径保留不动。
	var id := RunState.trap_at(slot)
	if id <= 0:
		return
	var td: TrapData = TrapRepo.load_json().get_trap(id)
	var nm := td.trap_name if td != null else "工具"
	RunState.discard_trap(slot)
	_trap_discard_arm = -1
	_trap_discard_until = 0
	_say("已丢弃「%s」，栏位空出来了" % nm)
	queue_redraw()


func _tool_bar_layout(slot: int) -> Dictionary:
	## R754：工具按钮栏的**唯一几何口**（绘制与命中都读它）。
	## 返回 {bar, use, drop}：`use` 对非使用型是空 Rect2（不画、也不吃点击）。
	## 栏宽固定两格 —— 非使用型让「丢弃」占满整条内宽，位置与眼睛的预期一致。
	var sr := _trap_slot_rect(slot)
	var w := TOOL_BAR_BTN_W * 2.0 + TOOL_BAR_GAP + TOOL_BAR_PAD * 2.0
	var h := TOOL_BAR_BTN_H + TOOL_BAR_PAD * 2.0
	var bar := Rect2(sr.position.x - TOOL_BAR_OFFSET - w,
			sr.get_center().y - h * 0.5, w, h)
	var inner := bar.grow(-TOOL_BAR_PAD)
	var td: TrapData = TrapRepo.load_json().get_trap(RunState.trap_at(slot))
	var use_r := Rect2()
	var drop_r := inner
	if td != null and td.is_usable():
		use_r = Rect2(inner.position, Vector2(TOOL_BAR_BTN_W, inner.size.y))
		drop_r = Rect2(inner.position + Vector2(TOOL_BAR_BTN_W + TOOL_BAR_GAP, 0.0),
				Vector2(TOOL_BAR_BTN_W, inner.size.y))
	return {"bar": bar, "use": use_r, "drop": drop_r}


func _draw_tool_bar() -> void:
	## R754：本体的 `_draw()` 每次重绘时，把按钮栏那一层也排一次重绘。
	## 真正的笔画在 `_paint_tool_bar()` 里（画在独立高层上，见 `_ready`）。
	if _tool_bar_layer != null:
		_tool_bar_layer.queue_redraw()


func _paint_tool_bar(ci: CanvasItem) -> void:
	## R754：按钮栏本体。只在「栏开着 + 没过期 + 槽里有货」时画 —— 与命中判定同一条闸门。
	## 用户口径「使用型两个按钮用同一个栏」：使用与丢弃并排在一栏里，不拆成两个浮层。
	if _tool_use_arm < 0 or Time.get_ticks_msec() > _tool_use_until:
		return
	var slot := _tool_use_arm
	if RunState.trap_at(slot) <= 0:
		return
	var lay := _tool_bar_layout(slot)
	var bar: Rect2 = lay["bar"]
	ci.draw_rect(bar, Color(0.06, 0.07, 0.10, 0.94), true)
	ci.draw_rect(bar, Color("ffd76a"), false, 2.0)
	var use_r: Rect2 = lay["use"]
	if use_r.size.x > 0.5:
		_tool_bar_btn(ci, "使用", use_r, Color("ffe6a2"), Color(0.26, 0.21, 0.09, 0.96))
	var drop_r: Rect2 = lay["drop"]
	_tool_bar_btn(ci, "丢弃", drop_r, Color("ffb9a0"), Color(0.28, 0.11, 0.10, 0.96))


func _tool_bar_btn(ci: CanvasItem, txt: String, r: Rect2, fg: Color, bg: Color) -> void:
	## 自绘按钮（不挂 Button 节点：那会在拖牌经过时抢走松手事件，R391 的老教训）。
	var px := 14
	ci.draw_rect(r, bg, true)
	ci.draw_rect(r, Color(fg.r, fg.g, fg.b, 0.55), false, 1.5)
	var fw := _font_bold.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var asc := _font_bold.get_ascent(px)
	var dsc := _font_bold.get_descent(px)
	var p := Vector2(r.get_center().x - fw * 0.5,
			r.get_center().y + (asc - dsc) * 0.5)
	ci.draw_string(_font_bold, p, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px, fg)


func _start_trap_drag(slot: int, pos: Vector2) -> void:
	if engine == null or engine.current_side != GameEngine.SIDE_SELF:
		_trap_press_slot = -1
		_say("现在是敌方回合，等对手行动完再使用工具")
		return
	if RunState.trap_at(slot) <= 0:
		_trap_press_slot = -1
		return
	var t0: TrapData = TrapRepo.load_json().get_trap(RunState.trap_at(slot))
	if t0 != null and t0.is_usable():
		# R690：使用型工具（小血瓶 / 法力药剂）不需要落点 → 拒绝进入拖放。
		# 松手那一下会把「拖」转成按钮栏（R752/R754：点「使用」才结算，见 `_tool_use_arm`）。
		_trap_press_slot = -1
		_say("「%s」点「使用」就能用，不用拖" % t0.trap_name)
		return
	_clear_selection()          # 与拖手牌同口径：放下当前选中，别留两套高亮
	_trap_drag_slot = slot
	_trap_press_slot = -1
	_trap_drag_pos = pos
	_lp_active = false   # R667：进入拖放即作废长按计时（14 < 18 的窗口会误取消）
	# R754：落点候选的唯一口 —— 石头（直接伤害型）要的是**敌方单位格**，
	# 放置型要的是**空格**，两种都在 `GameEngine.trap_drop_cells()` 里分。
	_trap_drag_cells = engine.trap_drop_cells(RunState.trap_at(slot))
	if _trap_drag_cells.is_empty():
		if t0 != null and (t0.direct_damage > 0 or t0.direct_stun > 0):
			_say("场上没有可以砸的敌人")
		else:
			_say("没有可以放置工具的空格")
	elif t0 != null and (t0.direct_damage > 0 or t0.direct_stun > 0):
		status_text = "「%s」：拖到高亮的敌方单位身上砸出去" % t0.trap_name
	else:
		# R763c（用户口径「陷阱类工具，需要可以放到对方场地上」）：
		# 提示里必须说出来 —— 否则玩家沿用旧印象，仍然以为只能放自己这半边。
		status_text = GameI18n.ui("battle", "BATTLE_DRAG_PLACE_TRAP", "「%s」：拖到绿色格子放置（我方或敌方场地都可以）") % t0.trap_name
	queue_redraw()


func _use_tool_slot(slot: int, td: TrapData) -> void:
	## R690：使用型工具（小血瓶 / 法力药剂 / R743 烤肉 / R745 野性图腾 / R752 快送鸭 /
	## 万能牌 / 神秘牌）的界面唯一口。
	## 结算在 engine，这里只管「能不能点」「点完摘槽」「说什么」。
	## 回血满了也允许使用（会把栏位浪费掉，但那是玩家的选择，不替他拦）；
	## 敌方回合不允许 —— 与放置型工具同一条闸门。
	## R752：本函数只在**第二下**（上膛之后再点）被调用，见 `_gui_input` 的 `_tool_use_arm`。
	## 摘槽分三种，别一刀切：
	##   ① 选卡型（`pick_kind`）→ 现在还不能摘：面板取消时工具必须还在，确认后由
	##      `_on_pick_confirmed` 摘；
	##   ② 快送鸭（`fill_toolbar`）→ 引擎先腾空本格再填满，界面**不能再摘一次**
	##      （再摘一次会把刚填进来的最后一件工具抹掉）；
	##   ③ 其余 → 这里摘。
	if engine == null or td == null or not td.is_usable():
		return
	if engine.current_side != GameEngine.SIDE_SELF:
		_say("现在是敌方回合，等对手行动完再使用工具")
		return
	var id := RunState.trap_at(slot)
	if id <= 0:
		return
	if td.pick_kind != "":
		if not engine.begin_tool_pick(id, slot):
			_say("「%s」现在用不了（手牌已满，或抽牌库里没有可复制的卡）" % td.trap_name)
			return
		_tool_pick_slot = slot
		_say("「%s」：选一张卡，确认后才会从工具栏移除" % td.trap_name)
		queue_redraw()      # 下一帧 `_sync_pick` 把选卡页弹出来
		return
	if not engine.use_tool(id, slot):
		return
	if not td.fill_toolbar:
		RunState.consume_trap(slot)   # 用了就没：从栏位移除（放置型在放下去那一刻移除）
	if td.fill_toolbar:
		_say("已使用「%s」，工具栏用商店工具补满了（%d/%d）" % [td.trap_name,
				RunState.TRAP_SLOTS - RunState.trap_free_slots(), RunState.TRAP_SLOTS])
	elif td.heal_pct > 0:
		_say("已使用「%s」，回复 %d%% 生命" % [td.trap_name, td.heal_pct])
	elif td.ally_atk > 0:
		_say("已使用「%s」，本场所有盟友 +%d 力量" % [td.trap_name, td.ally_atk])
	elif td.fill_hand:
		# R796 卡牌包 7013：报「补进来几张」而不是「手牌满了」——
		# 手牌本来就满时 `use_tool` 直接拒绝（见那边的早退），走不到这里。
		_say("已使用「%s」，手牌补到 %d 张" % [td.trap_name, engine.state.hand.size()])
	elif td.draw_cards > 0:
		# R796 智慧药剂 7014：手牌满时抽到的会直接进弃牌区（与战斗中一切抽卡同口径），
		# 所以这里只报「抽了几张」，不承诺「全都进手里」。
		_say("已使用「%s」，抽 %d 张卡" % [td.trap_name, td.draw_cards])
	else:
		_say("已使用「%s」，回复 %d 点费用" % [td.trap_name, td.energy])
	queue_redraw()


func _cancel_trap_drag() -> void:
	_trap_drag_slot = -1
	_trap_press_slot = -1
	_trap_drag_cells = []
	queue_redraw()   # R667：取消后幽灵图 / 合法格高亮立刻消失


func _finish_trap_drag(pos: Vector2) -> void:
	var slot := _trap_drag_slot
	var cells := _trap_drag_cells   # 先留快照：_cancel_trap_drag 会清空它
	_cancel_trap_drag()
	if engine == null or engine.current_side != GameEngine.SIDE_SELF:
		return
	var id := RunState.trap_at(slot)
	if id <= 0:
		return
	var cell: Variant = _cell_at(pos)
	if cell == null or not cells.has(cell):   # 拖到非法区 = 只取消，不消耗
		_say("工具没有放置（松手要落在高亮空格里）")
		return
	var c2 := Vector2i(int(cell.x), int(cell.y))
	var td: TrapData = TrapRepo.load_json().get_trap(id)
	# R754 石头（7012）/ R841 锤子（7018）：落点是**敌方单位**，砸下去当场结算，不埋进格子。
	# 效果与致死收尾都在 `use_tool_on_unit()`（唯一口）；这里只负责摘槽与提示。
	if td != null and (td.direct_damage > 0 or td.direct_stun > 0):
		if not engine.use_tool_on_unit(id, c2):
			_say("这一下没砸到人（要有敌方单位才砸得下去）")
			return
		RunState.consume_trap(slot)
		if td.direct_stun > 0:
			_say("「%s」砸中目标：眩晕 %d 回合" % [td.trap_name, td.direct_stun])
		else:
			_say("「%s」砸中目标：%d 点伤害" % [td.trap_name, td.direct_damage])
		queue_redraw()
		return
	if not engine.place_trap(id, c2):
		_say("这格已经不能放置工具了")
		return
	RunState.consume_trap(slot)   # 放置那一刻才从栏位移除（R663 口径）
	var nm := td.trap_name if td != null else "工具"
	# R839 大蒜：封锁型不是「等人踩」，提示语必须换口径（照抄会骗玩家「踩了会触发」）。
	if td != null and td.block_turns > 0:
		_say("已封住这一格：「%s」生效期间任何单位都无法进入或经过" % nm)
	else:
		_say("已布置「%s」，敌人踩到就会触发" % nm)
	queue_redraw()


func _draw_trap_bar() -> void:
	## 3 个固定槽：**自绘，不挂 Button 节点**（R391：Button 会在拖牌经过时抢走松手事件）。
	if not RunState.run_active:
		return
	# R663：整条竖栏底图（缺图时下面每个槽仍各自画程序化深色底）。
	# R667：底板与卡组/弃牌/消耗同一 x、同一宽（ZONE_W=80），中轴才不会偏。
	var bar := Rect2(DECK_X, TRAP_BAR_Y - 10.0,
			ZONE_W,
			3.0 * (TRAP_BAR_SIZE + TRAP_BAR_GAP) - TRAP_BAR_GAP + 20.0)
	TrapArt.draw_bar_bg(self, bar)
	var filled := 0
	for i in RunState.TRAP_SLOTS:
		var r := _trap_slot_rect(i)
		var id := RunState.trap_at(i)
		if id > 0:
			filled += 1
		draw_rect(r, Color(0.06, 0.07, 0.10, 0.82), true)
		TrapArt.draw_slot_frame(self, r)
		var dragging := _trap_drag_slot == i
		var col := TrapArt.color_of(id) if id > 0 else Color(0.45, 0.45, 0.48)
		draw_rect(r, col, false, 3.0 if dragging else 2.0)
		if id > 0 and not dragging:
			TrapArt.draw(self, r.grow(-5.0), id, false)
			# R754：栏开着的那一格加一圈金边 —— 「你正在操作的是它」。
			# 按钮本身不再盖在槽里（那会挡住图标），改成画在槽左侧的按钮栏里。
			if _tool_use_arm == i and Time.get_ticks_msec() <= _tool_use_until:
				draw_rect(r.grow(-2.0), Color("ffd76a"), false, 2.5)
			# R695：右上角「×」= 丢弃这个工具（两段式确认，见 `_try_discard_tool`）。
			# 只在工具栏里画（`_draw_trap_bar` 本来就只在局内走）—— 没拿到工具的槽不画。
			var br := _trap_discard_rect(i)
			var armed := _trap_discard_arm == i
			draw_circle(br.get_center(), br.size.x * 0.5,
					Color(0.55, 0.10, 0.08, 0.96) if armed else Color(0.10, 0.09, 0.12, 0.92))
			draw_arc(br.get_center(), br.size.x * 0.5, 0.0, TAU, 18,
					Color("ffb38a") if armed else Color(0.90, 0.80, 0.58, 0.85), 1.5, true)
			var cc := br.get_center()
			var dd := Vector2(4.0, 4.0)
			var lc := Color(1.0, 0.95, 0.90) if armed else Color(0.93, 0.85, 0.68, 0.92)
			draw_line(cc - dd, cc + dd, lc, 2.0, true)
			draw_line(Vector2(cc.x - dd.x, cc.y + dd.y), Vector2(cc.x + dd.x, cc.y - dd.y),
					lc, 2.0, true)
		elif id < 0:
			draw_line(r.position + Vector2(12, r.size.y * 0.5),
					r.position + Vector2(r.size.x - 12, r.size.y * 0.5),
					Color(0.55, 0.55, 0.58, 0.35), 1.5, true)
	_draw_string_center(_font_bold, 12, "%d/%d" % [filled, RunState.TRAP_SLOTS],
			Vector2(TRAP_BAR_X + TRAP_BAR_SIZE * 0.5,
					TRAP_BAR_Y + 3.0 * (TRAP_BAR_SIZE + TRAP_BAR_GAP) + 10.0),
			Color("e4bd62"), -1)
	# R754：按钮栏画在最后 —— 必须压在槽之上（它探到槽左侧的棋盘上）。
	_draw_tool_bar()


func _draw_trap_drag() -> void:
	## 跟手幽灵图 + 合法格高亮。排在 `_draw_drag()` 之后，压在所有面板之上（R391 同款理由）。
	if _trap_drag_slot < 0:
		return
	var id := RunState.trap_at(_trap_drag_slot)
	if id <= 0:
		return
	for c in _trap_drag_cells:
		_hl(c, Color(0.30, 0.88, 0.92, 0.26))
	var cell: Variant = _cell_at(_trap_drag_pos)
	if cell != null and _trap_drag_cells.has(cell):
		var cc := Vector2i(int(cell.x), int(cell.y))
		draw_arc(_cell_center(cc), minf(CELL, CELL_W) * 0.42, 0, TAU, 32,
				Color("7ef0ff"), 3.0, true)
	var ghost := Rect2(_trap_drag_pos - Vector2(TRAP_BAR_SIZE * 0.5, TRAP_BAR_SIZE * 0.5),
			Vector2(TRAP_BAR_SIZE, TRAP_BAR_SIZE))
	TrapArt.draw(self, ghost, id, false)


func _draw_trap_markers() -> void:
	## 已布置的陷阱画在格子中心：**不写文字**（R656 口径：图案底 + 小图标）。
	## 判据只读 engine.state.trap_fields（引擎是唯一数据源）。
	var t := float(_now()) / 1000.0
	var pulse := 0.55 + 0.25 * sin(t * 3.0)
	for cell: Vector2i in engine.state.trap_fields:
		var id := int(engine.state.trap_fields[cell])
		if id <= 0:
			continue
		var r := _cell_rect(cell)
		var col := TrapArt.color_of(id)
		draw_rect(r.grow(-3.0), Color(col.r, col.g, col.b, 0.09 + 0.05 * pulse), true)
		# R863：描边先铺一道深墨再叠彩色 —— 冰冻 / 毒瓶这类**浅色**陷阱直接压在
		# 浅水面 / 草地上时，纯彩色 2px 边几乎看不见（缩小格子后出图实测）。
		draw_rect(r.grow(-3.0), Color(0.05, 0.05, 0.07, 0.55), false, 3.5)
		draw_rect(r.grow(-3.0), Color(col.r, col.g, col.b, 0.70 + 0.25 * pulse), false, 2.0)
		# R863：图标尺寸**跟格子走**（原来写死 30 —— 格子从 110 缩到 86 之后，
		# 30px 相对变大反而糊住格底数值条，且不同分辨率下比例不一致）。
		var s := minf(CELL_W, CELL) * 0.40
		TrapArt.draw(self, Rect2(r.get_center() - Vector2(s * 0.5, s * 0.5), Vector2(s, s)),
				id, false)


func _draw_seal_markers() -> void:
	## R839 大蒜 7017：被封住的格子 = **「这一格不可使用」**。
	## 画法与场上另外三套标记刻意分开，别让玩家读混：
	##   * 陷阱 = 小图标 + 呼吸方框（「埋着东西，踩了会炸」）；
	##   * 场地 = 45° 斜纹 + 名字角标（「这格挂着效果」）；
	##   * 空袭 = 红色准星（「这格被点名了」）；
	##   * **封锁 = 满格暗底 + 两道对角封条 + 中央蒜图标 + 右上角剩余回合数**
	##     （「这格被封死了，谁都别想用」）。
	## 判据只读 `engine.state.sealed_cells`（引擎是唯一数据源）；回合数也直接读表 ——
	## 界面**绝不**自己按「放下时记几」倒推，两套账必然分叉。
	var t := float(_now()) / 1000.0
	var pulse := 0.5 + 0.5 * sin(t * 2.4)
	for cell: Vector2i in engine.state.sealed_cells:
		var left := int(engine.state.sealed_cells[cell])
		if left <= 0:
			continue
		var r := _cell_rect(cell)
		draw_rect(r.grow(-3.0), Color(0.24, 0.22, 0.31, 0.56), true)
		draw_rect(r.grow(-3.0), Color(0.78, 0.76, 0.88, 0.55 + 0.35 * pulse), false, 2.5)
		# 两道对角封条（不是斜纹：斜纹是场地卡的语汇）
		var pad := 9.0
		var seal_col := Color(0.84, 0.82, 0.92, 0.50 + 0.20 * pulse)
		draw_line(r.position + Vector2(pad, pad), r.end - Vector2(pad, pad), seal_col, 3.0)
		draw_line(Vector2(r.end.x - pad, r.position.y + pad),
				Vector2(r.position.x + pad, r.end.y - pad), seal_col, 3.0)
		# 中央蒜图标：**只画图案、不画底框**（暗格上再叠一个深色方块就认不出是蒜了），
		# 尺寸按格子走 —— R863 起取**短边**的 0.55：只按 CELL_W 算的话，格子变矮后
		# 图标会顶到上下边框、把右上角的回合数挤得没地方站。
		var gs := minf(CELL_W, CELL) * 0.55
		TrapArt.draw_glyph(self, Rect2(r.get_center() - Vector2(gs * 0.5, gs * 0.5),
				Vector2(gs, gs)), 7017)
		# 右上角剩余我方回合数（「3」= 还能封 3 个我方回合）。不带底条 ——
		# 底条会压住格子右上边框，而这一格本身已经是深色底，白字 + 描边就够读。
		_draw_string_center(_font_bold, UI_FS_CAPTION, str(left),
				Vector2(r.end.x - 21.0, r.position.y + 23.0), Color("f4efff"))


func _draw_field_markers() -> void:
	## 场地效果标记（R74）：画在格子上的**角标 + 斜纹底**，不是一张卡。
	## 为什么这么画：场地**不是单位**（不能被攻击、不占位），所以不能画成卡面 ——
	## 画成卡面会让玩家以为那是个能被点掉的东西。用「斜纹底 + 右下角小标签」表达
	## 「这格挂着个一次性效果」，斜纹是「陷阱/机关」的通用视觉语汇。
	## 判据直接读 engine.state.field_effects（引擎是唯一数据源）。
	var t := float(_now()) / 1000.0
	for cell: Vector2i in engine.state.field_effects:
		var card: CardData = engine.state.field_at(cell)
		if card == null:
			continue
		var rect := _cell_rect(cell)
		var mine: bool = str(engine.state.field_owner.get(cell, "")) == GameEngine.SIDE_SELF
		# 持续型场地（清泉 8028，R83）用**冷色**（青蓝）+ 静止描边 ——
		# 一次性场地是琥珀/红 + 呼吸描边（=「活的、会被踩爆」）。两族必须一眼能分开：
		# 玩家看到脉动的就知道那是陷阱，看到静止的就知道那是长期挂着的效果区。
		var persistent := GameEngine.is_persistent_field(card)
		var col := (COL_FIELD_PERSIST if persistent
				else (COL_FIELD_SELF if mine else COL_FIELD_FOE))
		# R847：优先用**每张场地自己的边框素材**（`FieldArt`，文件名带 id）；
		# 缺图才回落到「45° 斜纹 + 冷色描边」这套程序化画法。
		# 两套**互斥不叠加**：斜纹是「这格挂着个效果」的兜底语汇，有了真边框之后再叠
		# 一层斜纹只会把画面弄脏（而且斜纹只画左上三角，本来就没盖满格）。
		# 店长口径（R847）：场地要有真边框素材，且「漩涡和清泉不该一样」→ 按 id 分图。
		var framed := FieldArt.draw_frame(self, rect, card.id)
		if not framed:
			# 斜纹底（4 条45° 短线）
			for k in 4:
				var off := float(k) * CELL / 4.0
				draw_line(rect.position + Vector2(off, 0),
						rect.position + Vector2(0, off), Color(col.r, col.g, col.b, 0.30), 2.0)
			draw_rect(rect, col, false, 2.0)
		# 名字角标：**有边框素材时不画**（R847）。边框本身就是「这是哪张场地」的答案，
		# 再叠一行字只会压在卡面数值行上（实机核验：标签有一半被卡框吃掉）。
		# 缺素材（mod 去图 / 旧包没带图）时照旧写出来 —— 那种情况下文字是唯一辨识手段。
		# R503/R562：标记角标直接写当前加伤数值 —— 现在固定 +1，但照旧读 `mark_bonus`
		# （数值出口只有一个，将来若调档位/加变体，画法不用跟着改）。
		# R1053：场地上**像陷阱一样摆物品**——物品图（field_item_<id>.png）画在格子正中，
		# 读法与 `_draw_trap_markers()` 的图标一致（那格摆着的是什么东西）；缺图不画。
		# 摆在边框之后（边框中心全透，叠上去不挡），压过角标前先出图。
		var isz := minf(CELL_W, CELL) * FieldArt.ITEM_RATIO
		FieldArt.draw_item(self, Rect2(rect.get_center() - Vector2(isz * 0.5, isz * 0.5),
				Vector2(isz, isz)), card.id)
		if not framed:
			var tag := card.card_name
			if card.id == GameEngine.MARK_ID:
				tag = "标记 +%d" % engine.state.mark_bonus
			var px := 10
			while px > 7 and _font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > CELL_W - 10.0:
				px -= 1
			_draw_string_box_nw(_font_bold, px, tag, rect.position + Vector2(5, CELL - 6), col)
		# R84：触发类型角标（一次性场地）。「范围伤害」这类标签太长塞不进 6 字宽的角，
		#   缩字号 + 靠左排；清泉是持续型、**没有** trigger，不画这个（别误导成「会被触发」）。
		if not persistent and card.trigger != "":
			var tpx := 9
			while tpx > 6 and _font.get_string_size(card.trigger,
					HORIZONTAL_ALIGNMENT_LEFT, -1, tpx).x > CELL_W - 8.0:
				tpx -= 1
			_draw_string_box_nw(_font_bold, tpx, card.trigger,
					rect.position + Vector2(4, 13), col)
	# 缓慢呼吸的高亮描边（提示「这是活的、会被触发」）—— 有场地时才需逐帧重绘。
	# ⚠️ **持续型场地不画这个**（R83）：清泉是长期挂着、不会因经过而触发的效果区，
	# 画脉动描边等于骗玩家「走过去它会炸」→ 误导走位。
	if not engine.state.field_effects.is_empty():
		var pulse := (sin(t * 2.2) + 1.0) * 0.5
		for cell2: Vector2i in engine.state.field_effects:
			if GameEngine.is_persistent_field(engine.state.field_at(cell2)):
				continue
			var r2 := _cell_rect(cell2)
			draw_rect(r2, Color(1.0, 0.85, 0.35, 0.10 + pulse * 0.14), false, 2.0)


func _draw_board_cards() -> void:
	# 动画中的单位最后画（浮在其他卡之上）
	var animating: Array = []
	for pair: Array in engine.state.iter_board():
		var cell: Vector2i = pair[0]
		var p: Placement = pair[1]
		if _slides.has(p) or _attacks.has(p):
			animating.append(pair)
			continue
		_draw_board_unit(cell, p)
	for pair2: Array in animating:
		_draw_board_unit(pair2[0], pair2[1])


## R1015（店长口径）：「每回合最多受到 N 点伤害」的锁血效果要能看见**本回合还剩多少**。
## 位置 = 格子**卡片右侧那条空缝**（格宽 124 − 卡宽 66.3 ≈ 29px）：不压卡图、
## 不压格底数值条、不溢出到邻格；玩家读「这张卡 → 右边那块牌」是一个视线动作。
## 形状固定（战场格缝与「我方 HP」横幅右侧**同一块**）：免伤环图标 + 剩余数 + `/上限`。
## ⚠️ 钉在**格子**上（`_cell_rect`），不跟卡的位移 / 击退 / 落下动画 —— 与 R884 数值条
##    同一条纪律：读数是钉在格位上的，不是贴在卡上的。
const CAP_PLATE_W := 26.0
const CAP_PLATE_H := 58.0
## 我方 HP 横幅内部的**横向芯片**（横幅 338×48，卡名与数值之间那段空着的位置）。
const CAP_CHIP_W := 78.0
const CAP_CHIP_H := 26.0


func _draw_board_damage_caps() -> void:
	## 战场单位侧：赫尔墨斯 9140 / 量产型 9188 的「每回合最多 20 点」。
	## 判据与剩余量一律读引擎 `damage_cap_left()`（`-1` = 不吃这条上限 → 不画）。
	## ⚠️ 额度吃满（== 0）时**照样画 0/20**：玩家要读得到「没额度了」。
	##    卡面的力场与「免伤」槽位说的是「打不动」，这块牌说的是「为什么 / 还剩多少」。
	if engine == null:
		return
	for pair: Array in engine.state.iter_board():
		var cell: Vector2i = pair[0]
		var p: Placement = pair[1]
		if p == null:
			continue
		var left: int = engine.damage_cap_left(p)
		if left < 0:
			continue
		var cr := _cell_rect(cell)
		var box := Rect2(cr.end.x - CAP_PLATE_W - 2.0,
				cr.position.y + (CELL - CAP_PLATE_H) * 0.5, CAP_PLATE_W, CAP_PLATE_H)
		_draw_cap_plate(box, left, GameEngine.HERMES_DMG_CAP)


func _draw_hp_damage_cap_plate() -> void:
	## 玩家 HP 侧：应急装甲 6074 的「每回合最多 20 点」（`player_damage_cap_left()`）。
	## 贴在我方血条横幅的**右**边（右下角那块本来就空着）——与战场格缝那块同形，
	## 于是玩家只要见过一次，就知道「这个盾环牌 = 本回合还能吃多少」。
	if engine == null:
		return
	var left: int = engine.player_damage_cap_left()
	if left < 0:
		return
	# ⚠️ R1015b：**不能贴在横幅右边** —— 那块被右侧资源列（陷阱计数 / 抽牌库）占着，
	#    叠上去像一块没人认领的黑牌。改到横幅**内部**：卡名「我方生命」与数值之间的空位。
	var r := _hp_banner_rect(true)
	var box := Rect2(r.position.x + 138.0, r.get_center().y - CAP_CHIP_H * 0.5,
			CAP_CHIP_W, CAP_CHIP_H)
	_draw_cap_chip(box, left, GameEngine.EMERGENCY_ARMOR_CAP)


func _draw_cap_chip(box: Rect2, left: int, cap: int) -> void:
	## 横向芯片（只给我方 HP 横幅内部用）：`[盾环] 12/20`。
	## 与战场格缝那块**同一套符号**（盾环 + 分数），只是排成一行 —— 方块读「还剩多少」，
	## 长条读「这一行是什么」，两种形状共用一眼就懂的同一组元素。
	## ⚠️ 分数是 `剩余/上限`，不是 `已受/上限`：挨打后数字**变小**才对。
	## ⚠️ R1015c（实拍后改）：**不铺深色底板** —— 横幅是羊皮纸材质，一块黑板贴上去
	##    像外挂件、也不像「我方生命」的一部分。改成**墨色字 + 琥珀盾环**，
	##    与左边「我方生命」那行同一种「直接写在羊皮上」的读法。
	var live: bool = left > 0
	var ink := Color(0.63, 0.36, 0.06) if live else Color(0.46, 0.45, 0.42)
	var ic := Vector2(box.position.x + 9.0, box.get_center().y)
	draw_arc(ic, 5.6, 0.0, TAU, 20, ink, 1.9)
	draw_circle(ic, 2.0, ink)
	_draw_string_nw(_font_bold, 15, "%d/%d" % [left, cap],
			Vector2(box.position.x + 20.0, box.get_center().y + 6.0), ink, -1)


func _draw_cap_plate(box: Rect2, left: int, cap: int) -> void:
	## 锁血剩余量（R1015）的唯一画法 —— 战场格缝 / 我方 HP 横幅右侧共用。
	## 读法：**盾环 + 剩余数 + /上限**；左侧那条竖条是额度表 —— **从下往上**填剩余，
	## 挨打时条子往下退，「还能吃这么多」在空间上就成立了，不必只靠数字。
	## ⚠️ 数字是**剩余**，不是已受、也不是「免伤量」（`damage_capped` 飘字那个才是已挡）。
	## ⚠️ 剩余 0 时整块转灰、但**照常显示 `0/上限`**：静默消失等于让玩家以为效果没了。
	var t: float = float(_now()) / 1000.0
	var ratio: float = 0.0 if cap <= 0 else clampf(float(left) / float(cap), 0.0, 1.0)
	var live: bool = left > 0
	var pulse: float = (sin(t * 2.4) + 1.0) * 0.5
	var edge := Color(1.0, 0.84, 0.36) if live else Color(0.56, 0.54, 0.51)
	edge.a = (0.74 + 0.22 * pulse) if live else 0.60
	# 底板与格底数值条同一块深墨 —— 这块是「读数」，不是装饰。
	draw_rect(box, Color(0.055, 0.048, 0.052, 0.86), true)
	draw_rect(box, Color(edge.r, edge.g, edge.b, 0.42), false, 1.0)
	# 顶沿一道琥珀（与格底数值条同一种「这一格属于我」的读法）
	draw_line(box.position + Vector2(1.0, 1.0), Vector2(box.end.x - 1.0, box.position.y + 1.0),
			Color(edge.r, edge.g, edge.b, 0.55), 1.6)
	# 额度表（左缘竖条）：底槽常暗，剩余从下往上填。
	var bar_h: float = box.size.y - 8.0
	var bar := Rect2(box.position + Vector2(3.0, 4.0), Vector2(4.0, bar_h))
	draw_rect(bar, Color(0.0, 0.0, 0.0, 0.5), true)
	var fill_h: float = bar_h * ratio
	if fill_h > 0.5:
		draw_rect(Rect2(Vector2(bar.position.x, bar.end.y - fill_h), Vector2(4.0, fill_h)),
				edge, true)
	# 盾环：手工画（`CardInfoBoxes.draw_glyph` 的 `immune` 是给 14px 圆槽用的，
	# 4.4 半径下那圈 1.6px 的线在战场背景上直接消失 —— R1015b 实拍）。
	# 形状仍是「粗环 + 中心实点」，与卡面右上角的「免伤」槽位一致。
	var icx: float = box.position.x + 16.5
	var icy: float = box.position.y + 14.0
	draw_arc(Vector2(icx, icy), 5.4, 0.0, TAU, 20, edge, 2.0)
	draw_circle(Vector2(icx, icy), 2.2, edge)
	var num_col := Color(1.0, 0.96, 0.86) if live else Color(0.76, 0.74, 0.70)
	_draw_string_center(_font_bold, 16, str(left),
			Vector2(icx, box.position.y + 31.0), num_col, -1)
	_draw_string_center(_font_bold, 10, "/%d" % cap,
			Vector2(icx, box.position.y + 48.0), Color(edge.r, edge.g, edge.b, 0.92), -1)


func _draw_board_stats() -> void:
	## R884：格底数值条**统一最后一趟画**（店长口径：「场地的燃烧等等效果不要影响到
	## 看黑色数值部分的数值」）。
	## 原来这条和卡面一起画在 `_draw_board_unit()` 里 —— 之后任何战场特效
	## （燃烧 `_draw_flames` / 转阶段 `_draw_rev_fx` / 光带 `_draw_cues` / 龙息 `_draw_breaths`）
	## 都会盖上来，半透明火舌一过，黑底上的数字就糊掉。数值是**读数**、不是装饰，
	## 顺序上它排在**卡面与所有战场特效之上**（读数永远看得见）。
	## 数值取生效值（`effective_*`），染色对比卡库原型 —— 与 R387 同一口径。
	for pair: Array in engine.state.iter_board():
		var cell: Vector2i = pair[0]
		var p: Placement = pair[1]
		if p == null:
			continue   # 空格子（`iter_board` 不过滤空值，与 `_draw_board_cards` 同一层）
		_draw_unit_stats(cell, p)
	for d: Dictionary in _dying:
		var p: Placement = d.get("p")
		if p != null and _hp_pending.has(p) and _show_hp(p, p.health) > 0 and not engine.state.board.has(d.cell):
			_draw_unit_stats(d.cell, p)


func _draw_unit_stats(cell: Vector2i, p: Placement) -> void:
	CardFace.draw_cell_stats(self, p.card, _cell_rect(cell), _font_bold,
				_show_hp(p, p.health), p.effective_power(), p.effective_speed(),
				p.effective_range(), _shown_armor(p),
				COL_OWN_FRAME if p.owner == GameEngine.SIDE_SELF else COL_ENEMY_FRAME,
				CELL_STATS_H, true)


func _draw_board_ready_auras() -> void:
	## R884：青色就绪光环（「还能动」）—— 压在战场边框 / 格底数值条 / 所有战场特效之上。
	## ⚠️ 必须排在 `_draw_board_stats()` **之后**：环是 4px 细弧，压过黑条只遮住一点点，
	##    反过来（环在下）会被黑条切成一段一段，看着像环断了。
	## ⚠️ 平移动画（滑动 / 攻击突进 / 击退 / 眩晕摇晃）沿用 `_display_center`，
	##    与卡面、徽标同一口 —— 用 `_cell_center` 环会脱离卡牌。
	for pair: Array in engine.state.iter_board():
		var p: Placement = pair[1]
		if p == null or p.tapped:
			continue
		# 椭圆半径：横向包住卡（66/2=33）再多留 13px 光晕空间，纵向贴到格子内沿
		# （88/2 - 1 = 43，卡高 80/2 = 40 → 环在卡上下各露 3px）。
		# 两个数都小于格子半宽/半高，整环落在格内 —— 不与邻格相咬、不被边框压。
		_draw_ready_aura(_display_center(p, pair[0]),
				BOARD_CARD_W * 0.5 + 13.0, CELL * 0.5 - 1.0)


func _draw_board_state_auras() -> void:
	## R884d（店长口径「全修复」）：嘲讽 / 冰封 / 眩晕 / 沉睡 / 铸造 / 屏障 / 承伤 / 可发动
	## 八种环的统一出口 —— 与就绪环同一层，排在 `_draw_board_stats()` 之后，
	## 任何战场特效、遮罩、边框、黑底数值条都盖不住。
	## ⚠️ 一律是**贴卡椭圆**（`AURA_RX` / `AURA_RY`），整环落在格内：不溢出到邻格、
	##    不被战场边框切、同列上下相邻两张不会互咬。正圆在这格子里无解。
	## ⚠️ 位置沿用 `_display_center`（滑动 / 突进 / 击退的位移动画），眩晕的整卡摇晃
	##    偏移也在这里补回来 —— 不补的话环会脱开正在发抖的卡。
	## ⚠️ 判据全部走引擎（`absorbs_for_hp` / `unit_has_taunt` / `can_activate`）与 Placement
	##    字段，不在这里另算一套。
	for pair: Array in engine.state.iter_board():
		var cell: Vector2i = pair[0]
		var p: Placement = pair[1]
		if p == null:
			continue
		var center := _display_center(p, cell)
		if p.stun_left > 0:
			var sw_t := float(_now()) / 1000.0
			center += Vector2(sin(sw_t * 11.0) * 1.6, cos(sw_t * 8.3) * 0.7)
		if engine.absorbs_for_hp(p):
			_draw_guard_aura(center)
		if engine.unit_has_taunt(p):
			_draw_taunt_aura(center)
		if p.frozen:
			_draw_frozen_aura(center, BOARD_CARD_W, BOARD_CARD_H)
		if p.stun_left > 0:
			_draw_stun_aura(center, BOARD_CARD_W, BOARD_CARD_H)
		if p.sleep_left > 0:
			_draw_sleep_aura(center, BOARD_CARD_W, BOARD_CARD_H)
		if p.fuse_left > 0:
			_draw_fuse_aura(center)
		if p.first_hit_shield:
			_draw_shield_aura(center)
		if p.owner == GameEngine.SIDE_SELF and engine.can_activate(cell, GameEngine.SIDE_SELF):
			_draw_activatable_aura(center, BOARD_CARD_W, BOARD_CARD_H)
			var sel: bool = selection != null and selection[0] == "board" \
					and selection[1] == cell
			_draw_activate_callout(center, BOARD_CARD_W, BOARD_CARD_H, sel, cell)


func _draw_guard_aura(center: Vector2) -> void:
	## 替己方 HP 承伤（森林守护 9037 / 大树守卫 9067 / 铁栅栏 9072 / 宠物鸭 / 共享护盾）：
	## 判定直接问引擎 `absorbs_for_hp()`，「同一机制 = 同一特效」。
	## R884d：正圆 → 贴卡椭圆（原来是 `Vector2(w,h).length()*0.5` ≈52，纵向溢出格子）。
	var pulse := (sin(float(_now()) / 1000.0 * 2.2) + 1.0) * 0.5
	_ellipse_ring(center, AURA_RX + pulse * 1.2, AURA_RY + pulse * 0.8, 2.4, COL_GUARD)


func _draw_shield_aura(center: Vector2) -> void:
	## 能量屏障（8033，R87）：**首次受伤免掉**的一次性护盾 —— 卡面不写、图标看不出，
	## 只有这圈呼吸青环说明「还剩一次」。R884d：正圆 → 贴卡椭圆。
	var sh_t := float(_now()) / 1000.0
	var sh_pulse := (sin(sh_t * 3.0) + 1.0) * 0.5
	_ellipse_ring(center, AURA_RX + 1.0 + sh_pulse * 2.0,
			AURA_RY + 1.0 + sh_pulse * 1.2, 2.0,
			Color(0.50, 0.84, 0.94, 0.40 + sh_pulse * 0.30))


func _draw_board_unit(cell: Vector2i, p: Placement) -> void:
	var center := _display_center(p, cell)
	var selected: bool = selection != null and selection[0] == "board" and selection[1] == cell
	var w := BOARD_CARD_W
	var h := BOARD_CARD_H
	# R151 P0-4：从手牌飞来的落位动画带缩放回稳（from_scale → 1，与位移同一条 ease-out）
	if _slides.has(p):
		var sl: Dictionary = _slides[p]
		var fs := float(sl.get("from_scale", 1.0))
		if not is_equal_approx(fs, 1.0):
			var n2 := _now()
			if n2 >= int(sl.start):
				var t2 := clampf(float(n2 - int(sl.start)) / int(sl.dur), 0.0, 1.0)
				var sc2 := lerpf(fs, 1.0, 1.0 - pow(1.0 - t2, 3.0))
				w *= sc2
				h *= sc2
	# R656：眩晕时**整张卡轻微摇晃** —— 「晕」是运动语义，一圈静止的金环只能说明
	# 「它身上有个状态」，晃起来才一眼看出「它这回合转了向」。
	# ⚠️ 幅度压到 1.6px：再大，相邻格子看着像在挪位（紧凑棋盘上会被误读成移动）；
	#    相位 11.0 / 8.3 故意不成整数比 —— 整数比会走成规则椭圆，看着像瞄准而不是发抖。
	# ⚠️ 命中判定按 cell 独立算 rect，不吃这个偏移；差 1.6px 玩家感知不到。
	if p.stun_left > 0:
		var sw_t := float(_now()) / 1000.0
		center += Vector2(sin(sw_t * 11.0) * 1.6, cos(sw_t * 8.3) * 0.7)
	# R656：右上角圆槽的**状态**槽位（店长口径：卡面不许有文字标记，状态一律图标化）。
	# 环照旧单独画（见下），槽位只负责「图标 + 数字角标」。
	var _slots := _state_slots(p, cell)
	# R118：`on_board = true` —— 战场卡面的「种类 · 字段」行**不再标出**上场后已无作用的
	# 字段（交换 / 幻影）。判据在 `CardData.affix_on_board()`，这里只负责声明「我在战场上」。
	# 沉睡（恶魔鸭 9116，sleep_left>0）→ 换沉睡专用卡图；其余状态用普通卡图。
	# R705：费用也走 `cost_of`（原来写死 `-1` = 按卡库原价画）——实例级减费
	# （`state.card_discount`：灵魂收割者 9233 打中被标记的敌人 -1 / 陨石术 9077）
	# 只记在表里，卡面不读它就永远显示原价，玩家在场上会以为效果没生效。
	# 与 R387 的速度/射程同一类坑：显示层漏了「实际值」。
	# ⚠️ 必须带 `p.owner`：敌方单位不能被套上我方的减费表。
	_draw_card_face(p.card, Rect2(center - Vector2(w, h) / 2.0, Vector2(w, h)),
			_show_hp(p, p.health), selected, false, engine.cost_of(p.card, p.owner),
			p.effective_power(), true,
			p.sleep_left > 0, _rev_art_phase(p), p.effective_speed(), p.effective_range(),
			_slots, _shown_armor(p))
	# R165：青色**就绪光环**（「还能动」）—— 敌我同标，取代被移除的「横置」表现。
	# ⚠️ R884（店长口径：「蓝色光圈会被战场边缘和黑色数值条压住」）：**不在这一层画**。
	#    环原来跟着卡一起画，随后绘制的格底数值条与战场边框会把它切成一段一段；
	#    现在统一由 `_draw_board_ready_auras()` 在所有战场特效之后补画（见 `_draw()`）。
	# R884d（店长口径「全修复」）：嘲讽 / 冰封 / 眩晕 / 沉睡 / 铸造 / 屏障 / 承伤 /
	# 可发动这八种环**不在这里画**了。它们原来跟着卡面画，之后绘制的格底数值条与战场
	# 边框会把环切成一段一段、外圈还会溢出格子与相邻卡互咬（与 R884b 修就绪环前同一个病）。
	# 现在统一交给 `_draw_board_state_auras()`：同层、椭圆、在所有战场特效与读数之上。
	# ⚠️ 免伤力场（`damage_cap_left(p) == 0`）仍留在这里 —— 它贴的是**卡框素材**、
	#    不是环，尺寸跟着卡走。
	if engine.damage_cap_left(p) == 0:
		_draw_damage_cap_aura(center, w, h)
	# R863：**格底数值条** —— 画在格子上（`_cell_rect`），不跟卡的位移动画走：
	# 单位被打飞 / 落下时卡会位移，数字却应该钉在格位上（挪动的数字读起来像掉血）。
	# 数值取**生效值**（effective_*），染色对比卡库原型 —— 与 R387 同一口径。
	# ⚠️ R884：格底数值条**不在这里画**了 —— 见 `_draw_board_stats()`。
	#    这一层之上还有燃烧 / 转阶段 / 光带 / 龙息等战场特效，半透明火舌一过，
	#    黑条上的数字就糊掉（店长口径：「场地的燃烧等等效果不要影响到看黑色数值部分的数值」）。
	# ⚠️ R613b（店长口径）：战场单位卡**不再叠文字徽标条**。
	#   · 字段（次元 / 护盾 / 疾行 …）已由卡面右上角 glyph 承载（CardFace._draw_affix_badges，on_board 过滤），
	#     早年那版同名文字条在此重复绘制，已删（次元回归 glyph）。
	#   · 增益 / 减益摘要（Placement.status_badges()）完整逐条列表在**左侧信息栏**，
	#     顶部不再另画文字芯片（店长：「只留可发动的标签」）。
	# ⚠️ R656（店长口径）：**连带环的那六块文字底板也一并取缔** —— 嘲讽 / 冰封 / 眩晕 /
	#     沉睡 N / 倒数 N / 可发动 F 原来各画一块「底板 + 文字」压在卡上沿，现在全部改图标，
	#     排进卡面右上角那个圆槽轮播（`_state_slots()` → `CardFace.badge_slots()`）。
	#     环本身保留：环说「有这个状态」，图标说「是哪个状态」，两者不重复。
	#     于是这个函数里**一行文字都不该出现**（`_draw_state_badge` 已删除）。


func _state_slots(p: Placement, cell: Vector2i) -> Array:
	## R656：卡面右上角圆槽里的**状态**槽位（卡面自带的字段由 `CardFace.badge_slots()` 接在后面）。
	## 店长口径：卡面不许有文字标记，状态一律图标化 → 这里是「该出哪些状态」的唯一判据口。
	## 顺序 = 紧急度：不能行动的三种（冰封 / 眩晕 / 沉睡）→ 倒计时 → 临时嘲讽。
	## ⚠️ R658（店长口径）：「可发动」**不进这条队列**。槽位回答的是「它身上有什么」，
	##    可发动回答的是「你现在能按它」—— 一个是状态、一个是邀请，混进同一条轮播
	##    要等 1.8 秒才轮到，等于没提示。它改由 `_draw_activate_callout()` 单独画在
	##    卡框上沿正中，并且是**动态**的：选中后放大到卡心。
	## ⚠️ 嘲讽默认**不在这里**：它是卡面字段（`AFFIX_DEFS.嘲讽`），字段队列已经会画图标。
	##    唯一要补的是「嘲讽来自 traits」（卡面字段没写）—— 否则那个橙色环就成了唯一线索。
	##    ⚠️ R846：闪躲 9103 改成敌方降力后，不再有任何「卡面外临时嘲讽」的窗口。
	## ⚠️ 沉睡 / 倒数的 `count` 是**决策信息**（还剩几下 / 几回合），不是文字标记，必须带。
	var out: Array = []
	if p == null or p.card == null:
		return out
	if engine.damage_cap_left(p) == 0:
		# R780b：本回合额度吃满 = 现在打它没用。**排在队列最前** —— 冰封 / 眩晕说的是
		# 「它不能动」，这条说的是「你打不动」，玩家下一步怎么打直接取决于它。
		out.append({"glyph": "immune", "label": "免伤"})
	if p.frozen:
		out.append({"glyph": "frozen", "label": "冰封"})
	if p.stun_left > 0:
		out.append({"glyph": "stun", "label": "眩晕"})
	if p.sleep_left > 0:
		out.append({"glyph": "sleep", "label": "沉睡", "count": p.sleep_left})
	if p.fuse_left > 0:
		out.append({"glyph": "fuse", "label": "铸造", "count": p.fuse_left})
	if engine.unit_has_taunt(p) and not p.card.has_affix("嘲讽"):
		out.append({"glyph": "taunt", "label": "嘲讽"})
	return out

func _draw_damage_cap_aura(center: Vector2, w: float, h: float) -> void:
	## 免伤力场（`GameEngine.damage_cap_left(p) == 0` 的唯一表现口，R780b）。
	## 赫尔墨斯 9140 / 量产型赫尔墨斯 9188 本回合的 20 点伤害额度已经吃满，
	## 接下来所有伤害都被上限吃掉、一点血也扣不动。
	## ⚠️ R785（店长口径）：R780b 那版程序化六边形金线「不好看」，改成**贴素材** ——
	##    codex 纯文生图出的环形结界（黑底 → 亮度转 alpha，见
	##    art_src/2026-11-17_免伤力场素材_R785/）。程序化那版降级为**兜底**：
	##    素材没导入 / 被裁掉时仍然要有「打不动」的表现，不能静默消失。
	## ⚠️ 用的是**贴卡框**素材（不是圆环）；且**只套一圈** —— 卡牌自带华丽金框，
	##    再叠一道高对比金线就读成「描边加粗」而不是「多了个力场」。
	## ⚠️ 呼吸只动 alpha 和 ±0.8% 缩放：环带是贴着卡边的，缩放大一点就会一进一出
	##    地啃卡框，看起来像卡在抖。
	if _cap_aura_tex != null:
		var ct := float(_now()) / 1000.0
		var cp := (sin(ct * 2.6) + 1.0) * 0.5
		# 尺寸口径：卡宽高各加 2×(GAP+BAND+PAD)，与素材画布严格 4x 对应（470x534）。
		# 缩放只给 0.8%：环带是贴着卡边的，缩放一大就会一进一出地啃卡框。
		var ext := (CAP_AURA_GAP + CAP_AURA_BAND + CAP_AURA_PAD_PX) * 2.0 * (1.0 + 0.008 * cp)
		var dw := w + ext
		var dh := h + ext
		# R884d：纵向**必须**压进格子 —— 格子高 88、卡高 80，只剩 8px；素材按 4x 画布等比
		# 外扩时是 121px，上下各溢出 16px，会盖到上一格（乃至上一行）的黑底数值条。
		# 横向有余量（格宽 124、卡宽 66），保持原比例；纵向非等比压到 CELL-2，
		# 环带上下会细约 3 成，但仍是「贴卡一圈」的读法，且不再压任何读数。
		if dh > CELL - 2.0:
			dh = CELL - 2.0
		draw_texture_rect(_cap_aura_tex,
				Rect2(center - Vector2(dw, dh) * 0.5, Vector2(dw, dh)), false,
				Color(1.0, 1.0, 1.0, 0.86 + cp * 0.14))
		return
	# ---- 以下是 R780b 的程序化兜底：仅在素材缺失时才会走到 ----
	var dc_t := float(_now()) / 1000.0
	var dc_pulse := (sin(dc_t * 2.6) + 1.0) * 0.5
	var dc_col := Color(1.0, 0.90, 0.55)
	# 罩子与光环**同形**（六边形填充）：卡面会盖住中心，只剩卡框外那圈金色薄雾。
	# 矩形罩会在卡角露出直角金块，和六边形互相打脸（R780b 实拍）。
	var wash := PackedVector2Array()
	for i in 6:
		var wa: float = -PI * 0.5 + TAU * float(i) / 6.0
		wash.append(center + Vector2(cos(wa) * (w * 0.5 + 12.0), sin(wa) * (h * 0.5 + 12.0)))
	draw_colored_polygon(wash, Color(dc_col.r, dc_col.g, dc_col.b, 0.10 + dc_pulse * 0.07))
	for k in 2:
		var hw := w * 0.5 + 12.0 + float(k) * 8.0 + dc_pulse * 1.8
		var hh := h * 0.5 + 12.0 + float(k) * 8.0 + dc_pulse * 1.8
		var pts := PackedVector2Array()
		for i in 6:
			var a: float = -PI * 0.5 + TAU * float(i) / 6.0
			pts.append(center + Vector2(cos(a) * hw, sin(a) * hh))
		pts.append(pts[0])
		# 深底必须比亮金**宽一倍**：亮水面上细半透线会被背景吃掉（实拍调出来的）
		draw_polyline(pts, Color(0.06, 0.05, 0.02, 0.80), 6.2 if k == 0 else 4.2, true)
		draw_polyline(pts, Color(dc_col.r, dc_col.g, dc_col.b,
				(0.94 if k == 0 else 0.60) + dc_pulse * 0.06), 3.4 if k == 0 else 1.9, true)
	# 六个顶点各点一颗小方块（深底 + 亮金）：呼吸时跟着亮，远看也认得出「有东西罩着」
	for i in 6:
		var a2: float = -PI * 0.5 + TAU * float(i) / 6.0
		var vp := center + Vector2(cos(a2) * (w * 0.5 + 12.0 + dc_pulse * 1.8),
				sin(a2) * (h * 0.5 + 12.0 + dc_pulse * 1.8))
		var sq := 2.6 + dc_pulse * 1.2
		draw_rect(Rect2(vp - Vector2(sq, sq) * 1.6, Vector2(sq, sq) * 3.2),
				Color(0.06, 0.05, 0.02, 0.80), true)
		draw_rect(Rect2(vp - Vector2(sq, sq), Vector2(sq, sq) * 2.0),
				Color(dc_col.r, dc_col.g, dc_col.b, 0.84 + dc_pulse * 0.16), true)

func _draw_stun_aura(center: Vector2, w: float, h: float) -> void:
	## 眩晕特效（`Placement.stun_left` 的唯一表现口，R654）：**金色虚线环**旋转 +
	## 环上三颗星。
	## ⚠️ 刻意**不画实线同心环**：嘲讽（橙）/ 冰封（冷蓝）/ 沉睡（紫）/ 倒数（橙红）/
	##    可发动（黄绿）已经把实线环这个形状用满，再加一个只能靠颜色分辨；
	##    虚线 + 绕头星是「晕」的既有语义，形状上就能和那五个一眼分开
	##    （与「禁足」只改形状、不抢颜色的做法同源）。
	## ⚠️ 就绪光环（未横置的青色环）**不在这里屏蔽**：眩晕只挡「下一个自己回合」，
	##    本回合没行动的单位确实还有行动权 —— 屏蔽它会说出与规则相反的话。
	##    代价是浅色背景上两层环会叠在一起，所以虚线要「暗底 + 亮金」双描才立得住。
	## R656：文字徽标取缔（「眩晕」二字改成右上角槽位里的三星图标）。
	var t := float(_now()) / 1000.0
	# R884d：虚线环与星点都改成**椭圆**（正圆半径取对角线一半 ≈55 + 6 的星点会溢到邻格）
	var rx := AURA_RX + 0.5
	var ry := AURA_RY + 0.5
	# 12 段短划逆时针转：转动本身就是在说「它在晕」
	var spin := -fposmod(t * 1.1, 1.0) * TAU
	for i in 12:
		var a0 := spin + float(i) * TAU / 12.0
		var a1 := a0 + TAU / 12.0 * 0.55
		var da := 0.70 + 0.30 * (sin(t * 3.0 + float(i) * 0.7) + 1.0) * 0.5
		# 只压亮金、不铺暗底：暗底断块在浅色木纹 / 水面上会变成「脏点」。
		# 半径与就绪光环同圈 —— 虚线直接「切」在青环上，读作「这条环被金线打断」。
		_ellipse_arc(center, rx, ry, a0, a1, 5, 2.6,
				Color(COL_STUN.r, COL_STUN.g, COL_STUN.b, da))
	# 三颗星骑在环外侧（相位差 120°），比虚线更亮一档
	for i in 3:
		var a := spin + float(i) * TAU / 3.0
		var pos := _ellipse_point(center, rx + 4.0, ry + 1.0, a)
		_draw_sparkle(pos, 5.0, Color(1.0, 0.96, 0.72))


func _draw_sparkle(pos: Vector2, r: float, col: Color) -> void:
	## 四角小星（眩晕绕头的星点）：两枚交错菱形，只用多边形、不引素材。
	## 不用 `draw_circle`：小圆点在卡面上会糊成一团，看不出「星」。
	## 先画一圈深色描边（1.5 倍大）再压亮色 —— 星点太小，没有描边在浅背景上会消失。
	for i in 2:
		var rr := r * 1.5 if i == 0 else r
		var cc := Color(0.18, 0.11, 0.02, 0.70) if i == 0 else col
		draw_colored_polygon(PackedVector2Array([
				pos + Vector2(0.0, -rr), pos + Vector2(rr * 0.42, 0.0),
				pos + Vector2(0.0, rr), pos + Vector2(-rr * 0.42, 0.0)]), cc)
		draw_colored_polygon(PackedVector2Array([
				pos + Vector2(-rr * 0.72, 0.0), pos + Vector2(0.0, rr * 0.30),
				pos + Vector2(rr * 0.72, 0.0), pos + Vector2(0.0, -rr * 0.30)]), cc)


func _draw_frozen_aura(center: Vector2, w: float, h: float) -> void:
	## 冰封特效（`Placement.frozen` 的唯一表现口）：冷蓝双环脉冲 + 卡面覆一层寒霜。
	## 判据直接读 `p.frozen`，保证「同一状态 = 同一特效」。
	## 与「禁足 rooted」（只是不能移动、仍可攻击）刻意做出形状差异，避免玩家看混。
	## R656：文字徽标取缔（「冰封」二字改成右上角槽位里的六角冰晶图标）。
	var t := float(_now()) / 1000.0
	var pulse := (sin(t * 2.6) + 1.0) * 0.5                 # 0..1 呼吸（比嘲讽慢）
	# 卡面寒霜：半透明白蓝薄纱（tapped 时更明显，因为那时它真的动不了）
	draw_rect(Rect2(center - Vector2(w, h) / 2.0, Vector2(w, h)),
			Color(0.62, 0.84, 1.0, 0.16 + pulse * 0.10), true)
	# 双环：内环贴卡、外环外扩，冷蓝 → 近白（R884d：椭圆，口径同 `AURA_RX/RY`）
	_ellipse_ring(center, AURA_RX + pulse * 1.8, AURA_RY + pulse * 1.2, 2.4,
			Color(COL_FROZEN.r, COL_FROZEN.g, COL_FROZEN.b, 0.55 + pulse * 0.35))
	_ellipse_ring(center, AURA_RX + 2.0, AURA_RY + 1.0, 1.4,
			Color(0.85, 0.95, 1.0, 0.22 + pulse * 0.22))
	# 四角冰晶：短斜线，随呼吸伸缩
	var arm := 5.0 + pulse * 3.0
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			var corner := center + Vector2(w / 2.0 * sx, h / 2.0 * sy)
			var dir := Vector2(-sx, 0.0)
			var dir2 := Vector2(0.0, -sy)
			draw_line(corner, corner + dir * arm, Color(0.88, 0.97, 1.0, 0.75), 2.0)
			draw_line(corner, corner + dir2 * arm, Color(0.88, 0.97, 1.0, 0.75), 2.0)


func _draw_sleep_aura(center: Vector2, w: float, h: float) -> void:
	## 沉睡特效（`Placement.sleep_left` 的唯一表现口）：**紫色**脉冲环（与冰封的冷蓝
	## 明显区分）+ 卡面暗紫薄纱 + 右上角飘「Zzz」。
	## 槽位角标**写出还剩几点**是刻意的：沉睡的代价是「白站几回合」，R122 起
	## 「自己回合结束 -1」和「每次受伤 -1」两条都会减它，
	## 玩家得能一眼判断「现在打它值不值」（R76：每挨一下沉睡 -1、打空立刻能行动），
	## 光有月亮图标等于把这个决策藏起来。
	## R656：文字徽标取缔（「沉睡 N」改成「月亮图标 + 数字角标」）。
	var t := float(_now()) / 1000.0
	var pulse := (sin(t * 1.7) + 1.0) * 0.5                # 0..1 呼吸（比冰封更慢 = 睡得更沉）
	draw_rect(Rect2(center - Vector2(w, h) / 2.0, Vector2(w, h)),
			Color(0.42, 0.24, 0.70, 0.18 + pulse * 0.10), true)
	# R884d：正圆 → 贴卡椭圆（口径同 `AURA_RX/RY`）
	_ellipse_ring(center, AURA_RX + pulse * 2.0, AURA_RY + pulse * 1.2, 2.4,
			Color(COL_SLEEP.r, COL_SLEEP.g, COL_SLEEP.b, 0.50 + pulse * 0.35))
	_ellipse_ring(center, AURA_RX + 2.0, AURA_RY + 1.0, 1.4,
			Color(0.86, 0.76, 1.0, 0.20 + pulse * 0.20))
	# 「Zzz」：三个字母依次向上飘并淡出（相位错开），卡在右上角内侧。
	for i in 3:
		var ph := fposmod(t * 0.55 - float(i) * 0.33, 1.0)
		var zpos := center + Vector2(w / 2.0 - 12.0 - float(i) * 3.0,
				-h / 2.0 + 14.0 - ph * 22.0)
		var za := (1.0 - ph) * 0.9
		var zs := 13 - i * 2
		_draw_string_center(_font_bold, zs, "Z", zpos,
				Color(0.90, 0.82, 1.0, za), 2, Color(0.20, 0.10, 0.34, za * 0.8))


func _draw_fuse_aura(center: Vector2) -> void:
	## 铸造倒计时（`Placement.fuse_left` 的唯一表现口）：橙红脉冲环。
	## 剩余回合数由槽位角标给出（不是文字底板）：玩家要靠它判断「先拆它还是先处理别的」。
	## ⚠️ 颜色刻意与嘲讽（STATE_TAUNT 橙 ff8f00）拉开：钢铁要塞身上两个状态会同时出现。
	## R656：文字徽标取缔（「倒数 N」改成「沙漏图标 + 数字角标」）。
	var t := float(_now()) / 1000.0
	var pulse := (sin(t * 4.0) + 1.0) * 0.5                # 0..1（比沉睡快 = 更「催」）
	# R884d：正圆 → 贴卡椭圆（口径同 `AURA_RX/RY`）
	_ellipse_ring(center, AURA_RX + pulse * 2.0, AURA_RY + pulse * 1.2, 2.4,
			Color(COL_FUSE.r, COL_FUSE.g, COL_FUSE.b, 0.45 + pulse * 0.40))


## R656：`_draw_state_badge()`（卡上沿的「底板 + 文字」状态芯片）**已整体删除**。
## 店长口径：卡面不许再出现任何文字标记 —— 状态一律进卡面右上角圆槽（图标 + 数字角标），
## 数据由 `_state_slots()` 给、绘制由 `CardFace.badge_slots()` / `_draw_one_badge()` 完成。
## 想加新状态时：① 在 `CardInfoBoxes.draw_glyph()` 加一个符号；
## ② 在 `_state_slots()` 追加一条；③ 需要「还剩几次」就填 `count`。**别再往卡上写字。**


func _draw_taunt_aura(center: Vector2) -> void:
	## 嘲讽特效：外圈脉冲光环 —— 敌方单位射程内有它就必须打它。
	## R656：文字徽标取缔（图标由 `_state_slots()` 送进卡面圆槽；卡面自带嘲讽字段时那边已画）。
	var t := float(_now()) / 1000.0
	var pulse := (sin(t * 3.4) + 1.0) * 0.5                  # 0..1 呼吸
	var a := 0.50 + pulse * 0.45
	## R884d：正圆 → 贴卡椭圆（`AURA_RX` / `AURA_RY`）。外圈横向最多 +1.6、纵向 +1.0，
	## 合计仍落在格子内（62 / 44），不会压到邻格、也不会被战场边框切。
	_ellipse_ring(center, AURA_RX + pulse * 2.2, AURA_RY + pulse * 1.2, 3.2,
			Color(COL_TAUNT.r, COL_TAUNT.g, COL_TAUNT.b, a))
	_ellipse_ring(center, AURA_RX + 1.6, AURA_RY + 1.0, 1.4,
			Color(1.0, 0.78, 0.35, a * 0.40))


func _draw_activatable_aura(center: Vector2, w: float, h: float) -> void:
	## 可主动发动特效（R142）：**黄绿双环脉动 + 四向指向卡面的内箭头**。
	## 为什么不用又一个纯色圆环：嘲讽（橙）/ 冰封（冷蓝）/ 沉睡（紫）/ 屏障（青）已经把
	## 圆环用满了，再来一个只能靠颜色区分；箭头是**动作**语义（「点它 / 按 F」），
	## 形状上就和那四种「状态」分开 —— 瞄一眼就知道这张卡现在还能操作。
	## R656：文字徽标取缔（「可发动 F」→「键帽 + 上箭头」图标）。
	## R658：那个图标**不再进卡面圆槽**（槽位是「状态」，这是「邀请」），改由
	##       `_draw_activate_callout()` 画在卡框上沿正中 + 选中放大到卡心。这里只管环与箭头。
	var t := float(_now()) / 1000.0
	var pulse := (sin(t * 5.0) + 1.0) * 0.5                # 0..1（比嘲讽 3.4 更快 = 更「催」）
	# R884d：正圆 → 贴卡椭圆（口径同 `AURA_RX/RY`），外圈四段短弧也跟着走椭圆
	var rx := AURA_RX + pulse * 2.0
	var ry := AURA_RY + pulse * 1.2
	_ellipse_ring(center, rx, ry, 2.8,
			Color(COL_ACTIVATABLE.r, COL_ACTIVATABLE.g, COL_ACTIVATABLE.b, 0.55 + pulse * 0.40))
	# 外环：四段短弧随时间绕着转（相位错开 = 「在等你操作」的转动感，不引入新素材）
	var spin := fposmod(t * 0.9, 1.0) * TAU
	for i in 4:
		var a0 := spin + float(i) * TAU / 4.0
		_ellipse_arc(center, rx + 2.0, ry + 1.0, a0, a0 + 0.55, 5, 2.0,
				Color(0.96, 1.0, 0.72, 0.30 + pulse * 0.35))
	# 四向内箭头：箭尖朝卡心 = 「对它做点什么」
	# ⚠️ 必须落在**卡框内侧**：R142 原来摆在 `base + 7.0`，
	#    正好和上面那圈旋转短弧（`r1 + 5.0` ≈ `base + 6..9`）
	#    同色同位置重叠，出图四个箭头全被环吃掉了 ——
	#    注释写着「内箭头」、落点却在环上，等于没画。
	#    R656 出图返工：挪进卡框 10px，箭尖朝中、底边朝卡边，
	#    压在深色卡图上才立得住。
	var arm := 7.0 + pulse * 3.0
	var inset := 10.0
	var half := Vector2(w * 0.5, h * 0.5) - Vector2(inset, inset)
	var dirs: Array[Vector2] = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
	for d: Vector2 in dirs:
		var tip := center + d * Vector2(half.x * absf(d.x), half.y * absf(d.y))
		var back := tip + d * arm
		var side := Vector2(-d.y, d.x) * (arm * 0.60)
		draw_colored_polygon(PackedVector2Array([tip, back + side, back - side]),
				Color(COL_ACTIVATABLE.r, COL_ACTIVATABLE.g, COL_ACTIVATABLE.b, 0.55 + pulse * 0.40))


func _draw_activate_callout(center: Vector2, w: float, h: float,
		selected: bool, cell: Vector2i) -> void:
	## **「可发动」的邀请图标**（R658，店长口径）—— 这个游戏里唯一一个「催你按」的标记。
	## 它与状态图标的区别不是画法，是**含义**：
	##   · 右上角槽位答「它身上有什么」（冰封 / 眩晕 / 沉睡 / 倒数 / 字段）；
	##   · 这里答「**你现在能按它**」—— 是邀请，不是状态，所以不排队、不轮播、常亮。
	## 位置（未选中）= 卡框上沿**正中**，与右上角标志**同一条水平线**：
	##   视线扫过卡顶时，左中右一条带子；标志在角上，邀请在中间，不会互相抢。
	## 动态（店长点名「不要静态图标」）：
	##   ① 呼吸缩放（0.94~1.06）+ 上下轻浮 1.6px，两个频率故意不成整数比；
	##   ② 两圈错相位的**向外扩散涟漪**，自带「哒、哒」的节拍；
	##   ③ 选中后 240ms ease-out **放大到卡心**（约 2.6 倍），涟漪加快加粗 ——
	##      这一刻它就是个可按的按钮，不是一枚装饰章。
	## ⚠️ 选中后钉在卡心、停止上下漂（漂着的东西不像能点准的按钮）。
	## ⚠️ 不做逐个 Placement 的动画状态：只记「这次选中的是哪一格 + 什么时候」，
	##    换格才重置 —— 否则每帧重绘都会把弹入进度打回 0。
	var t := float(_now()) / 1000.0
	## ⚠️ 归位**不能**写在这里的 else 分支：同一帧里别的可发动单位会以
	##    `selected = false` 走进来，把这个全局记录清成 (-1,-1) —— 于是选中那张
	##    每帧都「刚刚开始弹入」，永远长不大（R658 首版就这么卡住）。
	##    归位交回选区归位口：`_clear_selection()` / `_select_board()`。
	if selected and _act_sel_cell != cell:
		_act_sel_cell = cell
		_act_sel_ms = _now()
	var prog := 0.0
	if selected:
		prog = clampf(float(_now() - _act_sel_ms) / float(ACT_CALLOUT_POP_MS), 0.0, 1.0)
		prog = 1.0 - pow(1.0 - prog, 3.0)          # ease-out cubic：起步快、落定稳
	# 起点 = 卡框上沿正中；终点 = 卡心。半径从「与右上角标志同尺寸」长到卡高的 0.30
	var r_idle := maxf(8.0, h * 0.115)
	var r_sel := h * 0.30
	var pos := Vector2(center.x, center.y - h * 0.5).lerp(center, prog)
	var speed := lerpf(3.0, 5.6, prog)            # 选中后呼吸更快 = 更催
	var breathe := 1.0 + sin(t * speed) * lerpf(0.06, 0.045, prog)
	var bob := sin(t * 1.9) * lerpf(1.6, 0.0, prog)
	var c := pos + Vector2(0.0, bob)
	var r := lerpf(r_idle, r_sel, prog) * breathe
	# ① 向外扩散的涟漪（两圈错开半个周期）—— 「在等你按」的节拍感
	var wave_period := lerpf(1.5, 0.9, prog)
	var wave_a := lerpf(0.30, 0.46, prog)
	for i in 2:
		var ph := fposmod(t / wave_period + float(i) * 0.5, 1.0)
		var wr: float = r * (1.04 + ph * lerpf(0.85, 1.10, prog))
		draw_arc(c, wr, 0.0, TAU, 40,
				Color(COL_ACTIVATABLE.r, COL_ACTIVATABLE.g, COL_ACTIVATABLE.b,
						(1.0 - ph) * wave_a), lerpf(1.8, 2.6, prog))
	# ② 圆底 + 亮描边（按钮质感：底色压深，符号才立得住）
	# 选中时圆底**留一点透**（0.78）：卡图还能看出是谁，但已经明确「这是一个按钮」。
	# 全实心（0.93）首版出图把整张卡挡死了，看不出在按哪张。
	draw_circle(c, r * 1.08, Color(0.01, 0.05, 0.01, lerpf(0.20, 0.42, prog)))
	draw_circle(c, r, Color(0.05, 0.14, 0.03, lerpf(0.86, 0.78, prog)))
	draw_arc(c, r * 0.92, 0.0, TAU, 36,
			Color(COL_ACTIVATABLE.r, COL_ACTIVATABLE.g, COL_ACTIVATABLE.b,
					lerpf(0.70, 0.95, prog)), maxf(1.4, r * 0.15))
	# ③ 键帽 + 上箭头（复用状态 glyph，语义不变：「这是个能按的东西」）
	preload("res://scripts/card_info_boxes.gd").draw_glyph(
			self, c, r * 0.62, "activate", Color(0.96, 1.0, 0.82))


func _draw_ready_aura(center: Vector2, rx: float, ry: float) -> void:
	## R165：「可行动」就绪光环（敌我同标）—— 取代被移除的「横置」表现。
	## 亮青脉动环 + 内侧亮线，和黄黄绿「可发动 F」主动技环区分开（「还能动」≠「能发动技能」）。
	##
	## ⚠️ R884（店长口径：「蓝色光圈会被战场边缘和黑色数值条压住」）：原来是**正圆**，
	##    半径取卡的对角线一半（`Vector2(w,h).length()*0.5` ≈ 52）再逐圈外扩 ——
	##    直径 110+ 已经超过格子高 88，纵向必然溢出：最上/最下排被战场边框切，
	##    同一列相邻两张的环互相咬成一片。
	##    正圆在这个格子里**没有解**（缩到不溢出就会切掉卡的四角），所以改**椭圆**：
	##    `rx`/`ry` 由 `_draw_board_ready_auras()` 按「包住卡 + 落在格子内」推出来，
	##    整环不越界、不与邻格相咬；体量仍是环绕卡面的一圈，读法不变。
	##    线宽靠 `draw_polyline` 自己给 —— `draw_arc` 只能画正圆。
	var t := float(_now()) / 1000.0
	var pulse := (sin(t * 3.2) + 1.0) * 0.5
	_ellipse_ring(center, rx + 0.8 + pulse * 1.6, ry + 0.8 + pulse * 1.6, 4.0,
			Color(COL_READY.r, COL_READY.g, COL_READY.b, 0.46 + pulse * 0.44))
	_ellipse_ring(center, rx - 2.2, ry - 2.2, 1.5,
			Color(0.85, 0.97, 1.0, 0.20 + pulse * 0.30))


func _ellipse_ring(c: Vector2, rx: float, ry: float, width: float, col: Color) -> void:
	## 自绘椭圆环（`draw_arc` 只有正圆）。56 段在 66×80 的卡上已看不出折线。
	## ⚠️ 不能用 `draw_set_transform` 缩放一个正圆：线宽会跟着被压成椭圆宽
	##    （竖线 4px、横线 2.2px），一眼看出粗细不匀。
	var pts := PackedVector2Array()
	var n := 56
	for i in n + 1:
		var a := TAU * float(i) / float(n)
		pts.append(c + Vector2(cos(a) * rx, sin(a) * ry))
	draw_polyline(pts, col, width, true)


func _ellipse_arc(c: Vector2, rx: float, ry: float, a0: float, a1: float,
		seg: int, width: float, col: Color) -> void:
	## 椭圆**弧段**（`draw_arc` 只有正圆）—— 眩晕虚线环、可发动外圈短弧都靠它。
	## 与 `_ellipse_ring()` 同一口径：不给 `draw_set_transform` 缩放正圆，
	## 否则线宽会被压成椭圆宽（竖粗横细），一眼看出不匀。
	var pts := PackedVector2Array()
	for i in seg + 1:
		var a := lerpf(a0, a1, float(i) / float(seg))
		pts.append(c + Vector2(cos(a) * rx, sin(a) * ry))
	draw_polyline(pts, col, width, true)


func _ellipse_point(c: Vector2, rx: float, ry: float, a: float) -> Vector2:
	## 椭圆上一点（眩晕那三颗星要骑在环外侧，不能按正圆算）。
	return c + Vector2(cos(a) * rx, sin(a) * ry)


func _board_has_activatable() -> bool:
	## 棋盘上是否有「我方现在就能主动发动」的单位 —— 那层环与内箭头是脉冲动画，
	## 需要逐帧重绘（R142）。判据与绘制同源（都走 `engine.can_activate`）。
	if engine == null:
		return false
	for c: Vector2i in engine.state.board:
		var p: Placement = engine.state.board[c]
		if p != null and p.owner == GameEngine.SIDE_SELF \
				and engine.can_activate(c, GameEngine.SIDE_SELF):
			return true
	return false


func _board_has_actable() -> bool:
	## R165：棋盘上是否有「本回合还能行动」的单位（未横置）—— 就绪光环是脉冲动画，
	## 需要逐帧重绘。判据与绘制同源（都看 `p.tapped`）。
	if engine == null:
		return false
	for c: Vector2i in engine.state.board:
		var p: Placement = engine.state.board[c]
		if p != null and not p.tapped:
			return true
	return false


func _board_has_taunt() -> bool:
	## 棋盘上是否有带「嘲讽」的单位（有 → _process 需要逐帧重绘来驱动脉冲）。
	for cell: Vector2i in engine.state.board:
		if engine.unit_has_taunt(engine.state.board[cell]):
			return true
	return false


func _board_has_shield() -> bool:
	## 棋盘上是否有带「能量屏障」（首次受伤免掉）护盾的单位 —— 护盾环是脉冲动画，
	## 需要逐帧重绘（R87）。判据读 `Placement.first_hit_shield`。
	if engine == null:
		return false
	for _c: Vector2i in engine.state.board:
		if engine.state.board[_c].first_hit_shield:
			return true
	return false


func _board_has_frozen() -> bool:
	## 棋盘上是否有被冰封的单位（冰封环是脉冲动画 → 需要逐帧重绘）。
	for _cell: Vector2i in engine.state.board:
		if engine.state.board[_cell].frozen:
			return true
	return false


func _board_has_sleep() -> bool:
	## 棋盘上是否有沉睡中的单位（沉睡环 + 飘 Zzz 是动画 → 需要逐帧重绘）。
	for _cell: Vector2i in engine.state.board:
		if engine.state.board[_cell].sleep_left > 0:
			return true
	return false


func _board_has_fuse() -> bool:
	## 棋盘上是否有「铸造倒计时」中的单位（脉冲环是动画 → 需要逐帧重绘）。
	## 判据读 `Placement.fuse_left`，与绘制同源（R149）。
	if engine == null:
		return false
	for _cell: Vector2i in engine.state.board:
		if engine.state.board[_cell].fuse_left > 0:
			return true
	return false


func _draw_dying() -> void:
	## 垂死卡：引擎已把它移出场，但为了让「先受伤害 → 再消失」的次序看得见，
	## 在命中演出结束前仍在原位把它画出来（叠一层淡红表示已归零）。
	for d: Dictionary in _dying:
		var cell: Vector2i = d.cell
		var p: Placement = d.get("p")
		if p != null and _hp_pending.has(p) and _show_hp(p, p.health) > 0:
			_draw_board_unit(cell, p)
			continue
		var center := _cell_center(cell)
		var rect := Rect2(center - Vector2(BOARD_CARD_W, BOARD_CARD_H) / 2.0,
				Vector2(BOARD_CARD_W, BOARD_CARD_H))
		_draw_card_face(d.card as CardData, rect, 0, false, false)
		draw_rect(rect, Color(0.85, 0.12, 0.1, 0.30))


# ------------------------------------------------------------ 动画


func _now() -> int:
	## R388：**演出时钟**（毫秒）—— 敌方回合窗口里按倍速快进，其它时候 1×。
	## 全场所有动画（滑行 / 攻击 / 命中 / 击破 / 飘字 / 横幅 / 气泡）都以它为准，
	## 所以倍速是「一处改、整层生效」；引擎结算不读时间，数值完全不受影响。
	return int(_clock_ms)


func _advance_clock(delta: float) -> void:
	## R388：每帧推进演出时钟。倍速只在 `_foe_phase` 里生效 —— 玩家自己的
	## 出牌 / 拖拽 / 飘字始终 1×，符合「只改敌人动画速度」。
	_clock_ms += delta * 1000.0 * (_foe_speed if _foe_phase else 1.0)


func _ai_step_sec() -> float:
	## R388：敌方 AI 每步的真实间隔（1× = 1.6s，1.5× ≈ 1.07s，2× = 0.8s）。
	return AI_STEP_SEC / maxf(1.0, _foe_speed)


func _foe_speed_text() -> String:
	## 纯倍率，给状态栏播报 / tooltip 用（不带播放三角，念出来才顺）。
	match _foe_speed:
		1.5:
			return "1.5×"
		2.0:
			return "2×"
	return "1×"


func _foe_speed_icon() -> String:
	## R388b：按钮上的「播放 / 快进」标志。
	##
	## ⚠️ 为什么不是 ⏩：⏩（U+23E9）在**思源黑体和 Microsoft YaHei 里都没有字形**，
	## 硬写只会画成豆腐块；▶（U+25B6）也只有思源黑体有（battle.tscn 的 SystemFont 没有）。
	## 所以按钮字体在 `_sync_speed_btn` 里换成 `UiTheme.font()`，快进则用**三角个数**
	## 递进表达：1× 一个、1.5× 两个、2× 三个 —— 一眼看出快了几档，也不依赖 emoji 字体。
	match _foe_speed:
		1.5:
			return "▶▶"
		2.0:
			return "▶▶▶"
	return "▶"


func _sync_speed_btn() -> void:
	## R388：按钮文字 = 播放标志 + 当前档位；开着倍速染金（1× 是常态亮字）
	## R388b：顺手把字体换成工程的思源黑体 —— ▶ 只有它有字形（幂等，重复设无害）。
	if speed_btn == null:
		return
	speed_btn.add_theme_font_override("font", UiTheme.font())
	speed_btn.text = _foe_speed_icon() + _foe_speed_text()
	var on := _foe_speed > 1.0
	speed_btn.add_theme_color_override("font_color",
			UiTheme.BTN_PRIMARY_LINE if on else UiTheme.CHIP_SOLID_TEXT)
	speed_btn.add_theme_color_override("font_hover_color",
			UiTheme.BTN_PRIMARY_LINE_FOCUS if on else UiTheme.CHIP_SOLID_TEXT_HOVER)
	speed_btn.tooltip_text = "敌方动画速度 %s（点击切换 1× / 1.5× / 2×）" % _foe_speed_text()


func _on_speed_pressed() -> void:
	## R388：1× → 1.5× → 2× → 1×。**立即生效**（敌人回合中途点也能提速），
	## 并且落盘 —— 下次开游戏还是这一档。
	_foe_speed = GameSettings.next_foe_speed(_foe_speed)
	GameSettings.set_foe_speed(_foe_speed)
	_sync_speed_btn()
	_apply_ai_speed()
	_say("敌方动画速度 %s（只影响敌方演出）" % _foe_speed_text())


func _apply_ai_speed() -> void:
	## R388：改倍速时把 AI 的**当前**周期按比例折算 —— Timer 改 `wait_time` 只对
	## 下一个周期生效，敌人正在「想事情」的那一步会多等一整档，体感就是点了没反应。
	var sec := _ai_step_sec()
	var old := _ai_timer.wait_time
	if is_equal_approx(sec, old):
		return
	var left := _ai_timer.time_left
	var running := not _ai_timer.is_stopped() and left > 0.0
	_ai_timer.wait_time = sec
	if running:
		_ai_timer.start(maxf(0.02, left * sec / maxf(0.02, old)))


func _pulse_redraw() -> void:
	## R180/R956：脉冲动画节流重绘。相位基于 `_now()`，降采样不会改变播放速度。
	## 安卓 GL Compatibility 上这是「越打越卡」的关键缓解：己方回合 `_board_has_actable()`
	## 恒真、棋盘 `_grid_scrollable()` 恒真，原来每帧触发全量 `_draw`（80+ 子绘制）。
	if _pulse_ms <= 0:
		# R956：PC 22→30fps；安卓沿用 R187 的 90ms，不随 PC 常量提高负载。
		_pulse_ms = 90 if OS.get_name() == "Android" else PULSE_FRAME_MS
	var n := _now()
	if n < _pulse_redraw_at:
		return
	_pulse_redraw_at = n + _pulse_ms
	queue_redraw()


func _set_attack_anim(p: Placement, a: Dictionary) -> void:
	# 保留未播完的动作。结算查询队尾，绘制查询当前时刻对应的动作。
	if _attacks.has(p):
		var old: Dictionary = _attacks[p]
		if _now() < int(old.start) + int(old.dur):
			a["previous"] = old
	_attacks[p] = a


func _visible_attack(p: Placement, n: int) -> Dictionary:
	var a: Dictionary = _attacks[p]
	while n < int(a.start) and a.has("previous"):
		a = a.previous
	return a


func _anim_end_for(p: Placement, cap_ms := ATK_DUR_MS) -> int:
	# 只限制等候滑行的时间，已排队的攻击必须完整播放。
	var n0 := _now()
	var until := n0
	if _slides.has(p):
		var s: Dictionary = _slides[p]
		until = clampi(int(s.start) + int(s.dur), n0, n0 + cap_ms)
	if _attacks.has(p):
		var a0: Dictionary = _attacks[p]
		until = maxi(until, int(a0.start) + int(a0.dur))
	return until


func _pending_impact_ms() -> int:
	## R393（用户口径：「代替承受伤害的受伤动画依然会快过攻击动画，测试时为一倍速」）。
	## 攻击演出是先冲刺、到 `ATK_IMPACT_T`（0.62 × 1500ms ≈ 930ms）才撞到目标；
	## 而代受这类事件是引擎在**同一批**里紧接着发的，以前一律按「当下」就播 ——
	## 于是「-N」和爆点比攻击动画还早 900 多毫秒，看起来像伤害先到、拳头后到。
	## 这里取「已经排上但还没撞到」的**最早**那个撞击帧；没有pending 攻击就返回 now
	## （纯法术触发的代受保持原样，不会凭空多等）。
	var now_ms := _now()
	var best := -1
	# ⚠️ `_attacks` 是 **Dictionary**（Placement -> {start, dur, ...}），不是数组 ——
	# 直接 `for a in _attacks` 拿到的是 Placement，`.get("start")` 会当场报错。
	for p: Placement in _attacks:
		var a := _visible_attack(p, now_ms)
		var imp := int(a.get("start", 0)) + int(ATK_IMPACT_T * int(a.get("dur", ATK_DUR_MS)))
		if imp < now_ms:
			continue
		if best < 0 or imp < best:
			best = imp
	return best if best >= 0 else now_ms


func _attack_impact_at(cell: Vector2i) -> int:
	## R459：**这一格上的单位**正在播的那一次攻击，什么时候撞到目标（没有就 0）。
	## 与 `_pending_impact_ms()` 的分工：那个取「全屏最早的一下还没撞到的一击」，
	## 用于代替承受这类「同一批里紧接着发」的附带事件；这里是「**自己这一拳**」，
	## 击杀记功只该等打出去的那一下，不该被别的单位的攻击拖后。
	## ⚠️ 不能拿 `_cell_center()` 比对 `src`：那个返回值里烘了 `_grid_scroll`，
	##    动画入库时的滚动量和现在不同就永远对不上 → 直接按 Placement 查单槽。
	var p: Placement = engine.state.unit_at(cell)
	if p == null or not _attacks.has(p):
		return 0
	var a: Dictionary = _attacks[p]
	var imp := int(a.get("start", 0)) + int(ATK_IMPACT_T * int(a.get("dur", ATK_DUR_MS)))
	return imp if imp >= _now() else 0


func _slide_floor_at(cell: Vector2i) -> int:
	## R460：**这一格上的单位**当前还在播的滑行什么时候走完（没有就 0）。
	## 移动踏入场地 / 被冰封 / 被眩晕 / 走到一半被打死 —— 这些「跟着移动一起结算」
	## 的附带演出都得等主体滑行落地，否则卡面血在**出发格**先掉、人再滑过去，
	## 读起来就是「扣血快过移动」（用户口径）。
	## 与 `_attack_impact_at()` 互补：那个管「打出去的一拳」，这个管「走的那几步」。
	## ⚠️ 演示钉帧用的超长 slide（`--handfly` / `--gridscroll` 的 180000ms）不算 ——
	##    那不是真实移动，拿来当基准会把后面所有特效挂到三分钟后。
	var p: Placement = engine.state.unit_at(cell)
	if p == null or not _slides.has(p):
		return 0
	var s: Dictionary = _slides[p]
	if int(s.get("dur", 0)) > 5000:
		return 0
	return int(s.start) + int(s.dur)


func _max_slide_floor() -> int:
	## R465：**全场**还在跑的滑行里最晚的那一个走完时刻（没有就 0）。
	## 与 `_slide_floor_at(cell)` 的分工：那个问「这一格」，这个问「画面上还有谁在走」——
	## 代受这类事件只知道「承受方在哪」，不知道是谁打过来的，
	## 而移动 + 攻击打包成一步时，滑行是这批演出里最早的一段。
	## ⚠️ 演示钉帧的超长 slide（180000ms）不算，与 `_slide_floor_at` 同一条过滤。
	var now_ms := _now()
	var best := 0
	for s0: Dictionary in _slides.values():
		var dur0 := int(s0.get("dur", 0))
		if dur0 > 5000:
			continue
		var end0 := int(s0.get("start", 0)) + dur0
		if end0 > now_ms and end0 > best:
			best = end0
	return best


func _hit_cue_at(cell: Vector2i = Vector2i(-1, -1)) -> int:
	## R466：**这一格马上要挨的那一下**什么时候落地（cell = -1 就只问「全屏最早未落地的一击」）。
	## 受击反馈类事件（石肤 / 荒野形态 / 恶魔鸭暴怒·复仇 / 不锈钢盆 / 剧毒·黑暗陷阱 /
	## 爆炸场地 / 火墙灼烧）都是引擎在「伤害算完那一刻」紧跟发出来的，而画面上的拳头
	## （≈930ms）或脚步还在路上 —— 这些反馈必须落到撞上的那一帧，否则读起来就是
	## 「字先出、人后挨打」。移动触发的那些再叠一层滑行落地（`_slide_floor_at`）。
	## 与 `_absorb_cue_at()` 的分工：那个是「代受」，取全屏最早未落地的一击 + 全场最晚滑行；
	## 这个按格取，且允许没有 cell（道具类反馈不绑格子）。
	var at := _pending_impact_ms()
	if cell.x >= 0:
		var mv := _slide_floor_at(cell)
		if mv > at:
			at = mv
	return at


func _absorb_cue_at() -> int:
	## R465：代受演出的落地时刻 = `max(还没撞到的那一拳, 还在走的那几步)`。
	## 为什么延后到下一帧算（而不是事件入队时算）：引擎 `attack_hp()` 是
	## 「先代受、后发 hp」——事件到达时攻击动画尚未入队，当场算只会得到「现在」。
	## 等到这批事件全部落完（下一帧 `_tick_anims`）再问，就一定能看见那一拳。
	var at := _pending_impact_ms()
	var mv := _max_slide_floor()
	return maxi(at, mv)


func _freeze_hp(key: Variant, dmg: int) -> void:
	## 记录一笔「尚未在命中演出中体现」的伤害：卡面 / HP 横幅数字冻结在扣血前，
	## 等对应的 hit / hp_hit 定时特效触发才移除这一笔，数字才往下掉。
	if dmg <= 0:
		return
	if not _hp_pending.has(key):
		_hp_pending[key] = []
	(_hp_pending[key] as Array).append(dmg)


func _release_armor(p: Placement, amount: int) -> void:
	var left := int(_pending_armor.get(p, 0)) - amount
	if left > 0:
		_pending_armor[p] = left
	else:
		_pending_armor.erase(p)


func _shown_armor(p: Placement) -> int:
	return p.armor + int(_pending_armor.get(p, 0))


func _show_hp(key: Variant, actual: int) -> int:
	## 取某把「卡面 / HP 横幅」的显示数字：实际值 + 尚未演出的伤害之和（即扣血前的值）。
	if not _hp_pending.has(key):
		return actual
	var s := 0
	for x in (_hp_pending[key] as Array):
		s += int(x)
	return actual + s


func _drop_hp(key: Variant, amount := -1) -> void:
	## 命中演出到点：移除最早一笔待扣伤害（数字自此开始往下掉）。
	if not _hp_pending.has(key):
		return
	var arr: Array = _hp_pending[key] as Array
	# 多个来源的命中先后可以和引擎结算顺序不同。
	if amount > 0:
		arr.erase(amount)
	elif not arr.is_empty():
		arr.pop_front()
	if arr.is_empty():
		_hp_pending.erase(key)


func _display_center(p: Placement, cell: Vector2i) -> Vector2:
	## 单位当前显示位置：静态格心 / 滑动插值 / 攻击突进。
	## 只认「已开始」的那一段：排队中的动画（start 未到）不参与，
	## 否则它会盖住正在播的动作，看起来就是「一闪而过」。
	var base := _cell_center(cell)
	var n := _now()
	if _slides.has(p):
		var a: Dictionary = _slides[p]
		if n >= int(a.start):
			var t := clampf(float(n - int(a.start)) / int(a.dur), 0.0, 1.0)
			var e := 1.0 - pow(1.0 - t, 3.0)  # ease-out
			# R171：创建后棋盘又滚过 → from/to/pts 里的像素位置已过期，按滚动差补回。
			# from_grid=false 时 from 是手牌屏位（不随棋盘滚）→ 只补「到格端」，
			# 补正量随插值权重 e 渐进生效（t=1 时正好落在当前格心，无瞬移）。
			var dy := _scroll_dy(float(a.get("sc", _grid_scroll)))
			var pts: Array[Vector2] = []
			if a.has("pts"):
				pts = a.get("pts", [])
			if pts.size() < 2:
				if bool(a.get("from_grid", true)):
					return (a.from as Vector2).lerp(a.to as Vector2, e) + dy
				return (a.from as Vector2).lerp((a.to as Vector2) + dy, e)
			# 逐格路径：整段按格数均分，每格内部单独 ease-out（看起来是一格一格走过去）
			var segs := pts.size() - 1
			var f := t * segs
			var si := mini(int(floor(f)), segs - 1)
			var e2 := 1.0 - pow(1.0 - clampf(f - si, 0.0, 1.0), 3.0)
			return pts[si].lerp(pts[si + 1], e2) + dy
	if _attacks.has(p):
		var l := _visible_attack(p, n)
		if n >= int(l.start):
			var t2 := clampf(float(n - int(l.start)) / int(l.dur), 0.0, 1.0)
			var adir := l.dir as Vector2
			var asrc := l.src as Vector2
			var is_hp := str(l.get("kind", "unit")) == "hp"
			# 攻击者原地演出：后仰蓄力 → 发射时前倾后坐 → 缓缓回正（弹体负责飞行）
			# 直击 HP 是「冲锋撞击」：没有弹体，前冲幅度更大、撞击感更强。
			# R361：直击 HP 的「冲锋」原来只有 30px（约 1/4 格），而伤害特效落在
			# 离单位很远的 HP 横幅上 —— 画面读起来就是「数字先炸、单位没动」。
			# 幅度加到 76px（撞到目标格上），撞击那一刻才到位，撞后顿 12% 再回正。
			var back := -32.0 if is_hp else -22.0
			var push := 76.0 if is_hp else 14.0
			var distance := asrc.distance_to(l.dst)
			if is_hp:
				push = minf(distance, CELL)
			elif absf(adir.x) > 0.99 and distance <= CELL_W + 0.1:
				push = distance - BOARD_CARD_W + 6.0
			var off := 0.0
			if t2 < ATK_LAUNCH_T:
				var k := clampf((t2 - ATK_WINDUP_T) / (ATK_LAUNCH_T - ATK_WINDUP_T), 0.0, 1.0)
				off = back * sin(k * PI * 0.5)           # 后仰蓄力
			elif t2 < ATK_IMPACT_T:
				# R361：`k2 * 2.2` 会让单位在 0.45 进度就趴在目标脸上干等爆点（提前 260ms）
				# → 改成加速曲线，**撞上那一刻才到位**，位移与爆点同一帧。
				var k2 := (t2 - ATK_LAUNCH_T) / (ATK_IMPACT_T - ATK_LAUNCH_T)
				off = lerpf(back, push, k2 * k2)
			else:
				var k3 := (t2 - ATK_IMPACT_T) / (1.0 - ATK_IMPACT_T)
				if k3 < 0.12:
					off = push                              # 顿帧：撞住不放
				else:
					var kr := (k3 - 0.12) / 0.88
					off = push * (1.0 - pow(kr, 1.6))        # 快速回正
			return asrc + adir * off + _scroll_dy(float(l.get("sc", _grid_scroll)))
	return base


func _tick_earring_autoplay() -> bool:
	## 鸭语耳环自动出牌的**逐张播放**驱动（R77 唯一口）：每 `_earring_gap` 毫秒推进一步。
	## 返回 true = 还在播（界面要继续逐帧重绘、且玩家操作应被锁住）。
	if engine == null or not engine.earring_autoplay_active():
		return false
	# R360：死亡效果等击破演出 → 这一帧不推下一张（否则会在半结算状态下出牌）
	# R362：诅咒展示中同理（展示卡盖在屏幕上，这时候出牌会穿过暗幕）
	if _death_wait() or _curse_busy():
		return true
	var n := _now()
	if n - _earring_at < _earring_gap:
		return true
	_earring_at = n
	# 推进一步（引擎在 _autoplay_step 里真的出牌，并发 earring_autoplay_step 事件）
	engine._autoplay_step(_earring_i)
	_earring_i += 1
	return true


static func _hand_diff(old: Array, cur: Array) -> Dictionary:
	## 手牌差异（R157）：LCS 最长公共子序列 —— **同 id 重复卡也各归各位**。
	## 旧的保序双指针在重复 id 时必然错配：[A,B,A] 打出首张 A → B 被误判「新增」
	## （播抽卡飞入）、尾张 A 被判移除 —— 「用一张卡，其它卡播放抽卡动画」的病灶。
	## LCS 取**最长**匹配 → 增删条目最少且唯一确定。手牌 ≤ 12 张，O(n·m) 可忽略。
	## 返回 {"removed": [{id, idx}], "added": [{id, idx}]}（idx 各属旧/新数组）。
	var n := old.size()
	var m := cur.size()
	var dp: Array = []
	dp.resize(n + 1)
	for i in n + 1:
		var row: Array = []
		row.resize(m + 1)
		row.fill(0)
		dp[i] = row
	for i in range(n - 1, -1, -1):
		for j in range(m - 1, -1, -1):
			if old[i] == cur[j]:
				dp[i][j] = int(dp[i + 1][j + 1]) + 1
			else:
				dp[i][j] = maxi(int(dp[i + 1][j]), int(dp[i][j + 1]))
	var removed: Array = []
	var added: Array = []
	var i2 := 0
	var j2 := 0
	while i2 < n and j2 < m:
		if old[i2] == cur[j2]:
			i2 += 1
			j2 += 1
		elif int(dp[i2 + 1][j2]) >= int(dp[i2][j2 + 1]):
			removed.append({"id": old[i2], "idx": i2})
			i2 += 1
		else:
			added.append({"id": cur[j2], "idx": j2})
			j2 += 1
	while i2 < n:
		removed.append({"id": old[i2], "idx": i2})
		i2 += 1
	while j2 < m:
		added.append({"id": cur[j2], "idx": j2})
		j2 += 1
	return {"removed": removed, "added": added}


func _hand_sync() -> void:
	## R151 P0-1/2：手牌差异 → 抽牌飞入 / 弃牌·消耗飞出（每帧调用）。
	## R157：diff 改走 `_hand_diff`（LCS）—— 重复 id 卡不再错配（旧双指针 [A,B,A] 打 A → B 误播抽卡）。
	if engine == null:
		return
	var cur := _hand_known
	var same := _hand_known_init and engine.state.hand.size() == _hand_known.size()
	if same:
		for i in _hand_known.size():
			if engine.state.hand[i].id != _hand_known[i]:
				same = false
				break
	if not same:
		cur = []
		for c in engine.state.hand:
			cur.append(c.id)
	if not _hand_known_init:
		_hand_known = cur
		_hand_known_init = true
		_void_known = engine.state.void_count
		_discard_known = engine.state.discard.size()
		# R151 P0-3：新一场战斗的滚动从「当前实际值」起锚（UiRoll 是 static 跨场景共享，
		# 不起锚会从上一场的残值滚过来 —— 观感 = 血条空降 / 费用乱跳）
		UiRoll.snap("hp_self", engine.state.hp_self)
		UiRoll.snap("hp_opp", engine.state.hp_opponent)
		UiRoll.snap("hp_self_bar", engine.state.hp_self)
		UiRoll.snap("hp_opp_bar", engine.state.hp_opponent)
		UiRoll.snap("energy", engine.state.energy)
		UiRoll.snap("opp_energy", engine.state.opp_energy)
		_energy_known = engine.state.energy
		return
	if same:
		_flyout_skip.clear()
		_flyin_skip.clear()
		_flyout_skip_all = false
		_void_known = engine.state.void_count
		# R697：这一帧没有 diff，弃牌区快照也要跟上，否则差值会累积到下一次误判。
		_discard_known = engine.state.discard.size()
		_gained_from_discard = false
		# R396：**id 序列一样 ≠ 没有抽牌** —— 打出一张 9145 又抽到另一张 9145 时，
		# 序列一个字节都没变，diff 什么都看不出来。此时靠引擎报的 `_drawn_pending` 补播。
		_play_hand_flyin(_take_drawn_pending([]))
		return
	# R887 残像：引擎刚把手牌里那张 9290 **换成了目标卡实例** —— 这一帧的 diff 会把
	# 「9290 变成 9122」读成「9290 离手了」，从而画一张根本不存在的残像飞向弃牌堆
	#（实测就是这样：手牌只有 2 张，画面里却多出一个半透明的「残像」卡影）。
	# 对策：整帧只静默对齐快照、不播任何飞入 / 飞出；变形演出交给 `_ai_flash` 的紫闪。
	# 代价：触发变形的那一张技能卡这一帧没有「飞向弃牌堆」的动画（其余卡不受影响）。
	if engine.afterimage_morph_seq != _ai_morph_seq:
		_ai_morph_seq = engine.afterimage_morph_seq
		_hand_known = cur
		_flyout_skip.clear()
		_flyin_skip.clear()
		_flyout_skip_all = false
		_void_known = engine.state.void_count
		_discard_known = engine.state.discard.size()
		_gained_from_discard = false
		_drawn_pending.clear()
		return
	var old_n := _hand_known.size()
	# R157：diff 走 LCS 纯函数（重复 id 不错配；回归可直接调 _hand_diff 验证）
	var d: Dictionary = _hand_diff(_hand_known, cur)
	var removed: Array = d["removed"]   # {id, idx}（旧数组下标）
	var added: Array = []               # {card, idx}（新数组下标）
	for a: Dictionary in d["added"]:
		added.append({"card": engine.state.hand[int(a["idx"])], "idx": int(a["idx"])})
	added = _take_drawn_pending(added)   # R396：diff 看不出来的「同 id 换了一张」
	_hand_known = cur
	var vd: int = engine.state.void_count - _void_known   # 这段时间被「消耗」的张数
	_void_known = engine.state.void_count
	# R697：弃牌区净减少 = 有卡被捞回手牌（怒涛 / 鲸鱼之怒 / 暗影步 / 乌鸦 / 传承记忆 …）
	var dd: int = engine.state.discard.size() - _discard_known
	_discard_known = engine.state.discard.size()
	if _shot_pending:
		# 探针 / 演示钉帧：只维护快照、不播（否则 --shotframe 会截到飞行中的卡）
		_flyout_skip.clear()
		_flyin_skip.clear()
		_flyout_skip_all = false
		_drawn_pending.clear()
		_earring_missed = 0
		_gained_from_discard = false
		return
	var n := _now()
	# 新增 → 卡背飞入手牌位（逐张错开 60ms）。
	# R697：来源判据 —— 弃牌区净减少（dd < 0）或引擎点名从弃牌区回手 → 从**弃牌堆**起飞。
	var from_discard := dd < 0 or _gained_from_discard
	_gained_from_discard = false
	_play_hand_flyin(added, from_discard)
	# 移除 → 默认飞弃牌区；消耗的份额（void 增量）改上飞；skip 名单 / 耳环连出不播
	var earring := engine.earring_autoplay_active()
	for r0 in removed:
		var rid := int(r0["id"])
		if _flyout_skip_all:
			continue
		if _flyout_skip.has(rid):
			_flyout_skip.erase(rid)
			if earring:
				_earring_missed += 1
			continue
		if earring:
			_earring_missed += 1
			continue
		var card: CardData = repo.get_card(rid) if repo != null else null
		if card == null:
			continue
		var mode := "out_d"
		if vd > 0:
			mode = "out_v"
			vd -= 1
		_hand_fly.append({"mode": mode, "card": card,
				"from_rect": _hand_old_rect(old_n, int(r0["idx"])),
				"start": n, "dur": 220})
	_flyout_skip.clear()
	_flyin_skip.clear()
	_flyout_skip_all = false


func _play_hand_flyin(added: Array, from_discard := false) -> void:
	## 新增 → 卡背飞入手牌位（逐张错开 60ms）。
	## R396：从 `_hand_sync` 里抽出来，因为「id 序列没变、但其实抽了一张」那条路也要播。
	## R697：`from_discard` —— 从弃牌区捞回手牌的效果（怒涛 / 鲸鱼之怒 / 暗影步 …）
	## 原来一律从**抽牌堆**起飞，玩家看到的是「凭空又抽了一张」；改从弃牌堆起飞。
	if _shot_pending or added.is_empty():
		return
	var origin := Vector2(DECK_X + ZONE_W / 2.0, DECK_Y + ZONE_H / 2.0)
	if from_discard:
		origin = Vector2(DISCARD_X + ZONE_W / 2.0, DISCARD_Y + ZONE_H / 2.0)
	var n := _now()
	var seq := 0
	for a: Dictionary in added:
		var card: CardData = a.get("card")
		if card == null:
			continue
		if _flyin_skip.has(card.id):
			_flyin_skip.erase(card.id)
			continue
		_hand_fly.append({"mode": "in", "card": card, "from": origin,
				"slot": int(a["idx"]), "start": n + 60 * seq, "dur": 260})
		seq += 1


func _take_drawn_pending(added: Array) -> Array:
	## R396：把引擎 `card_gained` 报过、而 `_hand_diff` **看不出来**的入手补进 `added`。
	## 判据必须是**实例同一张**（CardData 没重载 `==`，引用比较即可）——
	## 用 id 比会把「原本就在手上的同 id 卡」误判成同一个。
	## 已经由 diff 算进 `added` 的不重复补；已不在手牌的（满手被 burn / 被换走）跳过。
	if engine == null:
		_drawn_pending.clear()
		return added
	if _drawn_pending.is_empty():
		return added
	var seen: Dictionary = {}
	for a: Dictionary in added:
		seen[a.get("card")] = true
	var extra: Array = []
	for card: CardData in _drawn_pending:
		if card == null or seen.has(card):
			continue
		var idx := -1
		for i in engine.state.hand.size():
			if engine.state.hand[i] == card:
				idx = i
				break
		if idx < 0:
			continue
		extra.append({"card": card, "idx": idx})
	_drawn_pending.clear()
	if extra.is_empty():
		return added
	var out: Array = added.duplicate()
	out.append_array(extra)
	out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		return int(x["idx"]) < int(y["idx"]))
	return out


func _hand_old_rect(n: int, idx: int) -> Rect2:
	## 移除发生前、手牌还是 n 张时第 idx 张的未旋转矩形（飞出动画起点；与 _hand_rect 同一套扇形数学）。
	var step := _hand_step(n)
	var total: float = step * (n - 1) + HAND_CARD_W
	var x: float = (WINDOW_W - total) / 2 + step * idx
	var kk := 0.0
	if n > 1:
		kk = (float(idx) - float(n - 1) / 2.0) / (float(n - 1) / 2.0)
	return Rect2(x, OWN_HAND_Y + HAND_FAN_DROP * kk * kk, HAND_CARD_W, HAND_CARD_H)


func _hand_fly_in_slot(i: int) -> bool:
	## 第 i 张手牌是否还在飞入中（在 → 静态卡不画，由 _draw_hand_fly 画卡背）。
	var n := _now()
	for f in _hand_fly:
		if str(f["mode"]) == "in" and int(f["slot"]) == i and n - int(f["start"]) < int(f["dur"]):
			return true
	return false


func _energy_tick() -> void:
	## R151 P0-3：费用变化量飘字（打出 −N / 回合重置 +N）；滚动数字本身走 _roll（UiRoll）。
	if engine == null:
		return
	if _shot_pending:
		_energy_known = engine.state.energy
		return
	var e := engine.state.energy
	if _energy_known >= 0 and e != _energy_known:
		var d := e - _energy_known
		var sign := "+" if d > 0 else ""
		_floaters.append({"pos": Vector2(COST_X + (TAP_W + 12) / 2.0, COST_Y + 30),
				"text": "%s%d 费用" % [sign, d],
				"col": TXT_POWER if d > 0 else FX_ENERGY_SPEND, "size": 15,
				"start": _now(), "dur": 900})
	_energy_known = e


func _roll(key: String, target: float) -> int:
	## P0-3：探针钉帧（--screenshot/--demo）直接钉死、不出中间值；否则走滚动唯一口。
	if _shot_pending:
		UiRoll.snap(key, target)
		return roundi(target)
	return roundi(UiRoll.value(key, target))


# ── R288：通用效果演出（cue）＋ 镜头跟随 ─────────────────────────────
# 目标：让「一张卡发动了效果」这件事本身可见 —— 卡身脉冲 → 卡名标签 →
# 光带指向受影者；发动者与受影者不在同一屏时，镜头**依次**滚到它们身上
# （每个镜头段 CUE_MS，不共用同一个短窗口，所以两边都来得及看清）。

static func row_in_view(row: int, scroll: float) -> bool:
	## 这一行在给定滚动量下是否**完整落在棋盘可视窗**内（R288，纯函数）。
	var top := float(row) * CELL - scroll
	return top >= -1.0 and top + CELL <= GRID_H + 1.0


static func cue_scroll_for(rows: Array) -> float:
	## 让这些行**同时可见**所需的滚动量；放不下（跨度 > 可视窗）时只保证第一行居中。
	## 纯函数（只读棋盘常量）→ 回归可以直接钉，不需要造一个战场实例。
	var lo := 99
	var hi := -1
	for r in rows:
		lo = mini(lo, int(r))
		hi = maxi(hi, int(r))
	if hi < 0:
		return -1.0
	var span := float(hi - lo + 1) * CELL
	if span <= GRID_H:
		return clampf(float(lo) * CELL - (GRID_H - span) * 0.5,
				_grid_scroll_min(), _grid_scroll_max())
	return clampf(float(lo) * CELL + CELL * 0.5 - GRID_H * 0.5,
			_grid_scroll_min(), _grid_scroll_max())


func _cue_dur() -> int:
	## 当前这条演出的总时长：每个镜头段各占 CUE_MS，不共用一个短窗口。
	return CUE_MS * maxi(1, _cue_shots.size())


func _push_cue(cells: Array, label: String, col: Color,
		src := Vector2i(-1, -1)) -> void:
	## 收一条通用演出（R288 唯一入口）。出图模式不排队（否则 --shotframe 时序全乱）；
	## 积压时只留最近 8 条，避免一次大结算把队列撑成十几秒。
	##
	## R321（用户口径）：`src` = **发动者**格。
	##   * 给了（`card_pulse` 那条路，典型是「远古虚骨龙」原地吐息）→ 脉冲 + 光带 + 拉镜头；
	##   * 没给（`fx_impact` 通用受击 / 陷阱 / 反伤 / 各种被动）→ 只在受影者那格画落点环。
	##     这些伤害要么本来就有专属动作（普通攻击的卡牌位移），要么根本不知道该算谁打的，
	##     再补一条激光 + 挪镜头就是纯干扰。
	if _shot_pending and not _cue_demo:
		return
	var uniq: Array = []
	for c in cells:
		if c is Vector2i and (c as Vector2i).x >= 0 and not uniq.has(c):
			uniq.append(c)
	if uniq.is_empty():
		return
	var rows: Array = []
	for c: Vector2i in uniq:
		if not rows.has(c.x):
			rows.append(c.x)
	# 同一次结算里接连到达的事件（发动 → 命中）**并成一条**：分成两条就画不出
	# 「指向受影者」的光带，玩家也看不出谁打的谁。
	var tail: Dictionary = {}
	var tail_live := false
	if _cue_t0 != 0 and not _cue_cur.is_empty():
		tail = _cue_cur
		tail_live = true
	elif not _cues.is_empty():
		tail = _cues[_cues.size() - 1]
	if not tail.is_empty() and _now() - int(tail.get("at", 0)) <= CUE_MERGE_MS:
		_cue_absorb(tail, uniq, label, tail_live, src)
		queue_redraw()
		return
	_cues.append({"cells": uniq, "rows": rows, "label": label,
			"col": col, "at": _now(), "src": src})
	if _cues.size() > 8:
		_cues = _cues.slice(_cues.size() - 8)
	queue_redraw()


func _fx_claim(cell: Vector2i) -> void:
	## 这一格已经有**专属命中表现**（普通攻击 / 践踏 / 直击）→ 通用受击演出让路，
	## 免得同一个伤口炸两次。
	#
	# ⚠️ R325：认领的同时**必须撤掉这一格已经排着的通用受击**（`fx_hit`）。
	# 引擎 `_hit_unit()` 是**先发 `fx_impact`、后发 `attack`** 的：battle_scene 收到
	# `fx_impact` 那一刻这一格还没被认领 → 通用受击（紫爆点 + `-N`）先排队了，
	# 等 `attack` 到了再认领已经来不及 —— 同一次攻击于是飘出**两个**伤害数字
	# （用户报「攻击会弹出两次伤害显示」，就是这条时序）。
	# 认领处顺手撤销是唯一可靠的时机：谁声明「这一下我有专属演出」，谁负责清场。
	_fx_unqueue_hit(cell)


func _fx_unqueue_hit(cell: Vector2i, source := "") -> void:
	## 专属落点表现（meteor 这类）到了 → 撤掉**同一格**还排着的通用 `fx_hit`，
	## 否则那一格会「紫色爆点 + -N」连演两遍。cue 的脉冲 / 光带**不撤**
	## —— 那是「谁打谁」的因果连线，跟爆点是两件事。
	for i in range(_delayed.size() - 1, -1, -1):
		var ev: Dictionary = _delayed[i]
		if str(ev.get("kind", "")) != "fx_hit":
			continue
		var d: Dictionary = ev.get("data", {})
		if d.get("cell") == cell and d.get("issued") == _now() \
				and (source == "" or d.get("source") == source):
			# R763b：撤掉这条演出的同时，**必须把它冻的那笔待扣一起放掉**。
			# `_freeze_hp()` 是「一冻一掉」配对：这条 fx_hit 的 `_drop_hp` 就在
			# `_apply_delayed("fx_hit")` 里，事件被删掉 = 配对断掉，于是卡面数字
			# 永远停在扣血前 —— 单位顶着几十上百血被下一刀打死（2026-11-16 反馈
			# 「敌人几十上百血一碰就死」，探针 `_probe_hp.gd` 可复现）。
			# 只放 `hold == true` 的：那才是 `_freeze_hp` 过、等着这一下掉血的那笔
			# （`_fx_retime_hit` 补冻的也会把 hold 置 true）。
			var rp: Variant = d.get("pl")
			if bool(d.get("hold", false)) and rp != null and is_instance_valid(rp):
				_drop_hp(rp, int(d.get("dmg", 0)))
			_delayed.remove_at(i)
			return


func _fx_retime_hit(cell: Vector2i, at_ms: int, col: Variant = null) -> void:
	## R433：把**同一格**还排着的通用受击推到 `at_ms`（弹跳飞刀的刀还没飞到）。
	## 与 `_fx_unqueue_hit` 的分工：
	##   · 卸下（unqueue）= 「这一格我另有演出」→ 删掉，自己负责全部表现；
	##   · 改期（retime）= 「同一套演出，只是晚一点」→ 保留，只把时刻往后推。
	## 弹跳飞刀必须走后者：fx_hit 里存着 `_freeze_hp` 捕获的 Placement 和 `hold` 标记，
	## 删掉就等于「血条数字永远停在扣血前」。
	## `col` 给了就顺手换掉爆点色（刀是冷白火花，不是技能的紫）。
	for i in range(_delayed.size() - 1, -1, -1):
		var ev: Dictionary = _delayed[i]
		if str(ev.get("kind", "")) != "fx_hit":
			continue
		var d: Dictionary = ev.get("data", {})
		if d.get("cell") != cell or d.get("issued") != _now():
			continue
		ev["at"] = maxi(int(ev.get("at", 0)), at_ms)
		if col != null:
			d["col"] = col
		# 原来没冻结的（`fi_seq` / 光柱都为假时 hold=false）→ 这里补冻，
		# 否则数字会在**刀还没飞到时**先掉下去，白排这一趟。
		var pl: Variant = d.get("pl")
		if not bool(d.get("hold", false)) and pl != null and is_instance_valid(pl) \
				and (pl as Placement).health > 0 and int(d.get("dmg", 0)) > 0:
			_freeze_hp(pl, int(d.get("dmg", 0)))
			d["hold"] = true
		return


func _impact_floor(n: int) -> int:
	## R361：**画面上还没落地的那一击**会在什么时候撞上（取最近的一次，+60ms 余波）。
	## 没有在播的攻击动画就返回 0（调用方自己兜 `n + 160`）。
	## 存在的意义：让「跟着攻击一起结算的附带伤害」跟主体攻击**同时**落地，
	## 而不是按入队时刻抢跑（攻击 HP 时最容易看出来）。
	var best := 0
	for pp: Placement in _attacks.keys():
		var a := _visible_attack(pp, n)
		var hit_at := int(a.start) + int(ATK_IMPACT_T * int(a.dur))
		if hit_at > n and (best == 0 or hit_at < best):
			best = hit_at
	return best + 60 if best > 0 else 0


func _cam_to_scroll(target: float, ms: int) -> void:
	_cam_from = _grid_scroll
	_cam_to = clampf(target, _grid_scroll_min(), _grid_scroll_max())
	_cam_t0 = _now()
	_cam_ms = maxi(1, ms)


func _cam_cancel() -> void:
	## 玩家一动（滚轮 / 拖棋盘 / 点格子）就交还镜头控制权，并清空排队演出。
	_cam_ms = 0
	_cues.clear()
	_cue_t0 = 0
	_cue_cur = {}
	_cue_cells = []
	_cue_src = Vector2i(-1, -1)
	_cue_shots = []


static func cue_shot_rows(rows: Array) -> Array:
	## 把「要展示的行」切成镜头段（唯一口）：塞得进一屏就一段；
	## 塞不进就一行一段 —— 发动者和受影者轮流进画面，总比两边都看不见强。
	var lo := 99
	var hi := -1
	for r in rows:
		lo = mini(lo, int(r))
		hi = maxi(hi, int(r))
	if hi < 0:
		return []
	if float(hi - lo + 1) * CELL <= GRID_H:
		return [rows]
	var out: Array = []
	for r in rows:
		out.append([r])
	return out


func _cue_shots_of(rows: Array) -> Array:
	## 镜头段 = 行分组 + 该组的落位滚动量（滚动量只算一次，纯函数）。
	var shots: Array = []
	for grp: Array in cue_shot_rows(rows):
		shots.append({"rows": grp, "scroll": cue_scroll_for(grp)})
	return shots


func _cue_absorb(cue: Dictionary, cells: Array, label: String,
		live: bool, src := Vector2i(-1, -1)) -> void:
	## 把后来的格子并进已有演出（发动者 + 受影者 = 一条完整的因果）。
	## R321：后到的这条若带来了**发动者**（先入队的恰是受影者），要把它补进 cue ——
	## 否则光带会以「第一个受害者」为起点，画成两个受害者之间的激光。
	var had_src: bool = int((cue.get("src", Vector2i(-1, -1)) as Vector2i).x) >= 0
	if not had_src and int(src.x) >= 0:
		cue["src"] = src
		if live:
			_cue_src = src
	var dst: Array = cue["cells"]
	var rows: Array = cue["rows"]
	var grew := false
	for c: Vector2i in cells:
		if not dst.has(c):
			dst.append(c)
			grew = true
		if not rows.has(c.x):
			rows.append(c.x)
	if label != "" and str(cue.get("label", "")) == "":
		cue["label"] = label
	cue["at"] = _now()
	if not live:
		return
	_cue_cells = dst
	var shots := _cue_shots_of(rows)
	if not shots.is_empty():
		_cue_shots = shots
		# 只并进格子、段数没变时不要重排镜头（否则正在滑的补间会被打断）
		if grew and _cam_ms == 0:
			_cue_pan_to(shots, 0)


static func cue_rows_visible(rows: Array, scroll: float) -> bool:
	## R321：这些行**整段**是不是已经在可视窗里（纯函数 → 回归直接钉）。
	## 原来只要「落位滚动量 != 当前滚动量」就滑一下，于是**同屏内的伤害也会把画面扯一下**
	## （用户口径：「其他原因造成伤害，也不要拉动屏幕了」）。
	var lo := 99
	var hi := -1
	for r in rows:
		lo = mini(lo, int(r))
		hi = maxi(hi, int(r))
	if hi < 0:
		return true
	var top := float(lo) * CELL
	var bottom := float(hi + 1) * CELL
	return top >= scroll - 0.5 and bottom <= scroll + GRID_H + 0.5


static func cue_should_pan(has_src: bool, rows: Array, scroll: float) -> bool:
	## R321：cue 要不要挪镜头 —— **唯一判据**（纯函数，回归直接钉）。
	##   ① 没有发动者 → 不挪：只有「谁发动 → 谁受伤」这种因果才值得把画面带走，
	##      只是「某格掉了血」（陷阱 / 反伤 / 各类被动）不该让人头晕；
	##   ② 要展示的行已经在画面里 → 不挪：落位只是「居中」，居中不是目的。
	return has_src and not cue_rows_visible(rows, scroll)


func _cue_pan_to(shots: Array, i: int) -> void:
	## R321：cue 的唯一镜头口 —— 判据全在 `cue_should_pan()`（纯函数，回归可钉）。
	if i < 0 or i >= shots.size():
		return
	var has_src: bool = _cue_src.x >= 0 and _cue_cells.has(_cue_src)
	if not cue_should_pan(has_src, shots[i]["rows"], _grid_scroll):
		return
	var want := float(shots[i]["scroll"])
	if absf(want - _grid_scroll) > 1.0:
		_cam_to_scroll(want, CUE_CAM_MS)


func _begin_cue(cue: Dictionary) -> void:
	var n := _now()
	_cue_cur = cue
	_cue_t0 = n
	_cue_home = _grid_scroll
	_cue_src = cue.get("src", Vector2i(-1, -1))
	_cue_cells = cue["cells"]
	var shots := _cue_shots_of(cue["rows"])
	_cue_shots = shots
	_cue_pan_to(shots, 0)
	queue_redraw()


func _end_cue() -> void:
	_cue_t0 = 0
	_cue_cur = {}
	_cue_cells = []
	_cue_src = Vector2i(-1, -1)
	_cue_shots = []
	if _cues.is_empty():
		# 演完回到玩家原本的位置 —— 别把人留在敌方半场
		if absf(_grid_scroll - _cue_home) > 1.0:
			_cam_to_scroll(_cue_home, CUE_CAM_MS)
	else:
		_begin_cue(_cues.pop_front())


func _tick_cues(_delta: float) -> bool:
	## 推进镜头补间 + 演出队列。返回 true = 还在演（界面要逐帧重绘）。
	if _shot_pending and not _cue_demo:
		return false
	if _cue_demo and _shot_pending:
		# 出图：队列照常开播，但**进度与镜头都钉住** —— 截图要的是稳定构图，
		# 不能让补间把画面带着跑，更不能因为进度没走完就永远不入场。
		if _cue_t0 == 0:
			if _cues.is_empty():
				return false
			_begin_cue(_cues.pop_front())
			_cam_ms = 0                     # 掐掉 _begin_cue 里排的补间
		# ⚠️ 每帧都要钉一次：开场巡场（_grid_intro_tick）会写 _grid_scroll，
		# 只钉第一帧等于没钉 —— 镜头会被巡场拖走，跨屏两段就变成一模一样的图。
		if not _cue_shots.is_empty():
			var pin := clampi(_cue_pin, 0, _cue_shots.size() - 1)
			_grid_scroll = clampf(float(_cue_shots[pin]["scroll"]),
					_grid_scroll_min(), _grid_scroll_max())
		return true
	var n := _now()
	var busy := false
	if _cam_ms > 0:
		var t := clampf(float(n - _cam_t0) / float(_cam_ms), 0.0, 1.0)
		var e := 1.0 - pow(1.0 - t, 3.0)       # ease-out cubic：起步快、落位稳
		_grid_scroll = lerpf(_cam_from, _cam_to, e)
		busy = true
		if t >= 1.0:
			_cam_ms = 0
	if _cue_t0 == 0:
		if _cues.is_empty():
			return busy
		_begin_cue(_cues.pop_front())
		return true
	var el := n - _cue_t0
	var shots: Array = _cue_shots
	for i in shots.size():
		var t0 := CUE_MS * i
		if el >= t0 and el < t0 + CUE_MS:
			if _cam_ms == 0:
				_cue_pan_to(shots, i)
			break
	if el >= _cue_dur():
		if _cue_demo and _shot_pending:
			_cue_t0 = n          # 出图：原地重来，画面永远停在演出态
		else:
			_end_cue()
	return true


func _draw_cues() -> void:
	## 通用演出本体（唯一口）：发动脉冲 ＋ 指向受影者的光带 ＋ 受影者落点环 ＋ 卡名。
	## 画在棋盘 transform 内（跟着开场缩放 / 震动一起动），并压在卡牌之上。
	##
	## ⚠️ R321（用户口径）：**只有「有发动者」的演出才画脉冲 / 光带 / 卡名**。
	##   * 有发动者 = 引擎 `_fx_pulse()`（`card_pulse`）报过来的那一格。典型就是
	##     「远古虚骨龙」吐息：它**原地不动**、伤害来自效果，没有位移动作可看，
	##     不画那条光带，玩家根本不知道是谁打的。
	##   * 没有发动者 = 只是「某格受了伤」（`fx_impact` 通用受击 / 陷阱 / 反伤 / 被动）。
	##     这些**只画落点环**（原地指示）：普通攻击本来就有卡牌位移 + 爆点，
	##     再补一条激光纯属重复；连起来了还会把「两个受害者」画成因果关系，纯误导。
	var n := _now()
	if _cue_t0 == 0 or _cue_cur.is_empty() or _cue_cells.is_empty():
		return
	var total := maxi(1, _cue_dur())
	var u := clampf(float(n - _cue_t0) / float(total), 0.0, 1.0)
	if _cue_demo and _shot_pending:
		u = CUE_SHOT_U   # 出图：钉住进度，免得抓到的永远是尾声（alpha 已衰减到看不见）
	var has_src: bool = _cue_src.x >= 0 and _cue_cells.has(_cue_src)
	var src_cell: Vector2i = _cue_src if has_src else (_cue_cells[0] as Vector2i)
	var src: Vector2 = _cell_center(src_cell)
	var col: Color = _cue_cur.get("col", UiTheme.KIND_SKILL)
	# ① 发动脉冲：两圈错相位向外扩散（单圈一闪太容易被当成卡面自带光环）
	#    只在**有发动者**时画 —— 没有发动者时「源头」只是第一个受害者，画了就是撒谎。
	if has_src:
		for i in 2:
			var k := fmod(u * 2.2 + float(i) * 0.5, 1.0)
			var rr := 22.0 + 46.0 * k
			draw_arc(src, rr, 0.0, TAU, 28,
					Color(col.r, col.g, col.b, 0.85 * (1.0 - k)), 3.5)
	# ② 受影者落点环（每格一个）；光带只在有发动者时画 ——
	#    那条线表达的是「谁打谁」，没有发动者就无从谈起。
	var a := clampf(1.0 - u * 0.7, 0.15, 1.0)
	for j in _cue_cells.size():
		var c: Vector2i = _cue_cells[j]
		if has_src and c == _cue_src:
			continue                 # 发动者自己那格有脉冲，不再套环
		var dst: Vector2 = _cell_center(c)
		if has_src:
			draw_line(src, dst, Color(col.r, col.g, col.b, a * 0.20), 18.0)
			draw_line(src, dst, Color(col.r, col.g, col.b, a * 0.70), 7.0)
			draw_line(src, dst, Color(1, 1, 1, a * 0.85), 2.5)
		draw_arc(dst, 34.0 + 10.0 * u, 0.0, TAU, 26,
				Color(col.r, col.g, col.b, a * 0.90), 3.5)
		draw_arc(dst, 34.0 + 10.0 * u, 0.0, TAU, 26,
				Color(1, 1, 1, a * 0.50), 1.5)
	var label := str(_cue_cur.get("label", ""))
	if label != "" and has_src:
		_draw_string_box_center(UiTheme.font_bold(), 15, label,
				src + Vector2(0, -BOARD_CARD_H * 0.5 - 18), Color.WHITE,
				Color(0.10, 0.09, 0.13, 0.88))


func _tick_anims() -> bool:
	## 清理过期动画，返回是否仍有活动动画。
	var n := _now()
	# R1013：必须在下面「到点触发」之前 —— 兜底排的 hp_hit 要吃到同一帧的时钟，
	# 而「先冻后画」也靠它抢在任何 _draw 之前（见 `_hp_auto_fx_tick` 的时序说明）。
	_hp_auto_fx_tick(n)
	var any := false
	for key in _slides.keys():
		var a: Dictionary = _slides[key]
		if n - int(a.start) >= int(a.dur):
			_slides.erase(key)
		else:
			any = true
	for key2 in _attacks.keys():
		var l: Dictionary = _attacks[key2]
		if n - int(l.start) >= int(l.dur):
			_attacks.erase(key2)
		else:
			any = true
	# R465：`at = -1` = 「时刻待定」（代受）—— 在这一帧统一定时。
	# 必须排在下面「到点触发」之前：-1 ≤ now 会被当成已到点，当场就播掉了。
	for evd: Dictionary in _delayed:
		if int(evd.get("at", 0)) < 0:
			evd["at"] = _absorb_cue_at()
			# 代受可能早于攻击动画入队，连同致死时的两只闹钟一起定时。
			var victim = evd.data.get("pl")
			if victim != null:
				var hide := int(evd.at) + DESTROY_HOLD_MS
				for dying: Dictionary in _dying:
					if dying.p == victim:
						dying.hide_at = maxi(dying.hide_at, hide)
				for timer: Dictionary in _delayed:
					if timer.data.get("victim") == victim:
						var settle := DEATH_SETTLE_DELAY_MS if timer.kind == "death_effects" else 0
						timer.at = maxi(timer.at, hide + settle)
	_fx_claimed.clear()
	# 延时特效：到点触发（命中 / 击破）
	while true:
		var due := -1
		var earliest := n + 1
		for i in _delayed.size():
			var at := int(_delayed[i].at)
			if at < earliest:
				earliest = at
				due = i
		if due < 0:
			break
		var ev: Dictionary = _delayed.pop_at(due)
		_apply_delayed(str(ev.kind), ev.data as Dictionary)
		any = true
	for key3 in _flashes.keys():
		var fl: Dictionary = _flashes[key3]
		if n - int(fl.start) >= int(fl.dur):
			_flashes.erase(key3)
		else:
			any = true
	_ghosts = _ghosts.filter(func(g): return n - int(g.start) < int(g.dur))
	_dying = _dying.filter(func(x): return int(x.hide_at) > n)
	_floaters = _floaters.filter(func(f): return n - int(f.start) < int(f.dur))
	_bursts = _bursts.filter(func(b): return n - int(b.start) < int(b.dur))
	# R669：触发贴图按自己的时长收掉，否则 busy 永远为真、回合推进会卡住。
	_trap_fx = _trap_fx.filter(func(f): return n - int(f.start) < int(f.dur))
	# R670：通用特效同理 —— 不收掉就会把 busy 永久钉死、回合推不动。
	_battle_fx = _battle_fx.filter(func(f): return n - int(f["start"]) < int(f["dur"]))
	# R1013：穿透 / 冲击线按自己的时长收掉（和上面几条同理：不收会把 busy 钉死）。
	_pierce_lines = _pierce_lines.filter(func(ln): return n - int(ln.start) < int(ln.dur))
	_hp_surge = _hp_surge.filter(func(sg): return n - int(sg.start) < int(sg.dur))
	_meteors = _meteors.filter(func(m): return n < int(m.land))   # R430：落地即交给爆点
	if not _naval_beam.is_empty() and n > int(_naval_beam.get("end", 0)):
		_naval_beam = {}   # R431：光柱淡出后收掉（留着会让 busy 永远为真、队列不走）
	# R449：炮击同理 —— 必须自己收掉并计入 busy，否则不逐帧重绘、动画卡在中间一格
	_cannon_beams = _cannon_beams.filter(func(cb): return n <= int(cb.get("end", 0)))
	# R957i：聚能塔的落点表同理 —— 过期的必须自己收掉，否则同一格下一轮会被旧时刻抬坏。
	if not _cannon_tower_lands.is_empty():
		var ctl_keep := {}
		for ctl_k: Vector2i in _cannon_tower_lands:
			if n <= int(_cannon_tower_lands[ctl_k]) + 700:
				ctl_keep[ctl_k] = _cannon_tower_lands[ctl_k]
		_cannon_tower_lands = ctl_keep
	if _cannon_beams.is_empty() and not _laser_lands.is_empty():
		_laser_lands = {}   # 光柱都收完了 → 落地表一起清（留着只会让 hp 分支读到旧时刻）
	_knives = _knives.filter(func(k): return n < int(k.land))   # R433：落地即交给火花
	# R434：火焰 / 护盾 / 冲击波按各自时长收掉。**要和 `_bursts` 一样计入 busy** ——
	# 不给 busy 就不会逐帧重绘，动画会卡在中间一格。
	_flames = _flames.filter(func(f): return n - int(f.get("start", 0)) < int(f.get("dur", 1)))
	# R645：喷流同样要按各自时长收掉（收不掉 = busy 永远为真，回合推进会卡死）
	_breaths = _breaths.filter(func(b): return n - int(b.get("start", 0)) < int(b.get("dur", 1)))
	if not _shield_fx.is_empty() \
			and n - int(_shield_fx.get("start", 0)) >= int(_shield_fx.get("dur", 1)):
		_shield_fx = {}
	if not _purge_wave.is_empty() \
			and n - int(_purge_wave.get("start", 0)) >= int(_purge_wave.get("dur", 1)):
		_purge_wave = {}
	# R436：麻痹小卡**落地**的那一刻才把电流挂到弃牌区上 —— 先落袋、再通电，
	# 顺序反了就是「牌还没进去，弃牌区已经开始电了」。连塞的张数早并进同一个 count。
	if not _paralyze_fly.is_empty():
		var pf_keep: Array = []
		for pf in _paralyze_fly:
			if n < int(pf.get("start", 0)) + int(pf.get("dur", 1)):
				pf_keep.append(pf)
				continue
			_paralyze_fx = {"start": n, "dur": PARALYZE_FX_MS,
					"power": 1.0 + 0.22 * float(int(pf.get("count", 1)) - 1)}
			sfx.play("hit")
			_shake(4.0, 200)
		_paralyze_fly = pf_keep
	if not _paralyze_fx.is_empty() \
			and n - int(_paralyze_fx.get("start", 0)) >= int(_paralyze_fx.get("dur", 1)):
		_paralyze_fx = {}
	_wake_rings = _wake_rings.filter(func(r): return n - int(r.start) < int(r.dur))
	_impacts = _impacts.filter(func(f): return n - int(f.start) < int(f.dur))
	_pow_fx = _pow_fx.filter(func(f): return n - int(f.start) < int(f.dur))
	_heal_fx = _heal_fx.filter(func(f): return n - int(f.start) < int(f.dur))
	_deck_fly = _deck_fly.filter(func(f): return n - int(f.start) < int(f.dur))
	_transform_fx = _transform_fx.filter(func(x): return n - int(x.start) < int(x.dur))
	# R696：脉冲同理 —— 不自己收掉会把 busy 永久钉死，回合推不动。
	_deck_pulse = _deck_pulse.filter(func(dp): return n - int(dp["start"]) < int(dp["dur"]))
	# R710：效果区换卡同理，整段走完（land 也收掉）才清空。
	if not _ee_swap.is_empty() and ee_swap_stage(_ee_swap, n) == "done":
		_ee_swap = {}
	# R362：诅咒展示队列（逐张：展示 → 收进卡组 → 下一张）
	var curse_busy := _tick_curse_show(n)
	# R869：失控要塞逐张立卡（立卡 → 引擎结算 → 收尾 → 下一张）
	var fort_busy := _tick_fort_show(n)
	if not _screen_flash.is_empty() and n - int(_screen_flash.start) >= int(_screen_flash.dur):
		_screen_flash = {}
	# R360：死亡效果还没结算 → 仍然算「演出中」（结算面板 / 回合推进都别抢跑）。
	# 兜底：闹钟丢了（`_delayed` 被清 / 演出被打断）就一次跑完 ——
	# 宁可死亡早到账，也不能让「待结算」把玩家操作永久锁死。
	var death_busy := engine != null and engine.has_pending_death_effects() and not engine.has_pending_primal_effects()
	if death_busy and _delayed.is_empty():
		engine.flush_all_death_effects()
		death_busy = engine.has_pending_death_effects()
	# R669：陷阱触发素材图还在播 → 逐帧重绘，别让动画卡在中间一格。
	if not _trap_fx.is_empty():
		any = true
	if not _battle_fx.is_empty():
		any = true
	return any or death_busy or not _ghosts.is_empty() or not _floaters.is_empty() \
			or not _bursts.is_empty() or not _dying.is_empty() \
			or not _meteors.is_empty() \
			or not _naval_beam.is_empty() \
			or not _cannon_beams.is_empty() \
			or not _knives.is_empty() \
			or not _flames.is_empty() or not _breaths.is_empty() \
			or not _shield_fx.is_empty() \
			or not _purge_wave.is_empty() \
			or not _paralyze_fly.is_empty() or not _paralyze_fx.is_empty() \
			or not _wake_rings.is_empty() \
			or not _delayed.is_empty() or n < _shake_until \
			or not _impacts.is_empty() or not _pow_fx.is_empty() \
			or not _heal_fx.is_empty() or not _screen_flash.is_empty() \
			or not _deck_fly.is_empty() or not _transform_fx.is_empty() \
			or not _deck_pulse.is_empty() \
			or not _ee_swap.is_empty() \
			or curse_busy or fort_busy


func _energy_fail(card: CardData, idx: int) -> void:
	## 费用不足统一口（R151 P2-15）：提示 + 卡面回弹抖动 + 费用面板红闪。
	_say("费用不足：%s 需要 %d，当前费用 %d" % [
			card.card_name, engine.cost_of(card), engine.energy_of()])
	_reject_fx(idx, "energy")


func _reject_fx(idx: int, reason := "", target = null) -> void:
	## R151 P2-15：打出被拒（费用不足 / 落点非法）→ 卡回弹抖动 + 目标红闪。
	if _shot_pending:
		return
	_shake_card = {"idx": idx, "start": _now(), "dur": 150}
	if reason == "energy":
		_reject_flash["energy"] = {"start": _now(), "dur": 220}
	if target is Vector2i and (target as Vector2i).x >= 0:
		_reject_flash["cell"] = {"cell": target, "start": _now(), "dur": 220}


func _on_engine_action(kind: String, data: Dictionary) -> void:
	## 引擎动作 → 动画 + 音效。
	## R869：失控要塞（9161）随机释放期间的事件**先收进缓冲**。
	## 引擎是同步一口气放完的（`fort_casts` 与 rng 序都没动），直接播出去玩家只能看到
	## 「一堆飘字 + 一行总报」，认不出放了哪几张。缓冲到收尾事件后再由
	## `_fort_collect()` 分组，按「立一项卡 → 播这张的效果」逐组回放。
	## ⚠️ 拦截必须在一切副作用之前 —— 下面每一行都在往画面 / 音效 / 队列里塞东西。
	if _fort_buffering:
		if kind != "out_of_control_fort":
			_fort_buffer.append({"kind": kind, "data": data})
			return
		# 收尾事件：先分组起播，再让它自己走下面的正常分支（状态栏总报照旧）
		_fort_buffering = false
		_fort_collect(data)
	var n := _now()
	if kind == "fx_impact" and _primal_landing and str(data.get("source", "")) in [
			"土元素", "火元素", GameEngine.SURVEYOR_NAME]:
		var cell: Vector2i = data.cell
		var pi_src := str(data.source)
		var col := Color("dba14b")
		if pi_src == "火元素":
			col = Color("ff742a")
		elif pi_src == GameEngine.SURVEYOR_NAME:
			col = Color("f0c860")   # 计量金：比土元素的土黄更亮一档，一眼分得开
		_floaters.append({"pos": _cell_center(cell) + Vector2(0, -32), "sc": _grid_scroll,
			"text": "-%d" % int(data.amount), "col": col, "start": n, "dur": _primal_hit_ms})
		var target := engine.state.unit_at(cell)
		if target != null:
			_flashes[target] = {"col": col, "start": n, "dur": 180}
		return
	# R459：击杀记功（鸭子骑士）的增益演出时刻。引擎的顺序是 `attack` → `_destroy`
	# → `knight_grow`，也就是「拳头已经挥出去、目标已经判死」才轮到增益 —— 但播出的
	# 时刻不能是当下：那一下还在飞（ATK_IMPACT_T × 1500 ≈ 930ms），破坏还要再等等。
	# 所以推到「命中 + 破灭留帧 + 呼吸」；没有在播的攻击（纯效果击杀）就当场播。
	var grow_at := n
	if kind == "knight_grow" and data.get("cell") is Vector2i and not _shot_pending:
		var ga_imp := _attack_impact_at(data["cell"] as Vector2i)
		if ga_imp > 0:
			grow_at = ga_imp + DESTROY_HOLD_MS + GROW_AFTER_BREAK_MS
	if _r363_trace and kind in ["place", "destroy", "deathrattle", "battlecry"]:
		var tc := "-"
		if data.has("cell"):
			tc = str(data["cell"])
		var tid := -1
		if data.get("card") is CardData:
			tid = (data["card"] as CardData).id
		print("[R363] %s cell=%s id=%d pending=%s | %s" % [
				kind, tc, tid, str(engine.has_pending_death_effects()), _board_brief()])
	# R151 P0-2：「打出 / 转移」不是「消失」—— 这些事件对应的移除不播飞出
	# （单位有 P0-4 落位、效果卡进效果区、技能当场结算，都已经看得见去向）。
	if kind == "spell" or kind == "effect" \
			or (kind == "place" and str(data.get("side", "")) == GameEngine.SIDE_SELF):
		if data.get("card") is CardData:
			_flyout_skip.append((data["card"] as CardData).id)
	elif kind == "batch_transfer":
		_flyout_skip_all = true     # 手牌洗回牌库（不是弃牌）→ 整批移除不播
	elif kind == "swap" and data.get("old") is CardData:
		# 交换：原单位从场上顶回手牌（不是抽的）→ 不播「从抽牌堆飞入」
		_flyin_skip.append((data["old"] as CardData).id)
	# R479 哈气：第 3/5/7 回合挑中的那个单位获得**永久**双动 → 顶部状态条提示一次
	# （徽标那边不用另写：`acts_left > 1` 的「行动 N」标记本来就会跟着出现）
	if kind == "haste_pick":
		_say("✦ 哈气：%s 获得双动（此后每回合行动两次）" % str(data.get("name", "")))
	# R151 P2-13：力量成长事件族（升级 / 骑士 / 锻造 / 夜行 / 精进 / 使魔）→ 卡面数字跳动 + 扩散环
	if kind in ["upgrade", "knight_grow", "heph_grow", "night_grow", "mage_grow", "familiar_grow",
			"revelator_grow", "construct_grow"]:
		var pg_cell = data.get("cell")
		if pg_cell is Vector2i and (pg_cell as Vector2i).x >= 0 and not _shot_pending:
			_pow_fx.append({"cell": pg_cell, "start": grow_at, "dur": 300})
	# R151 P2-14：格上治疗事件族 → 上升光点（与伤害的扩散爆点对称）
	if kind in ["heal", "regen", "charge_heal", "self_repair"]:
		var hl_cell = data.get("cell")
		if hl_cell is Vector2i and (hl_cell as Vector2i).x >= 0 and not _shot_pending:
			for hf_i in 4:
				_heal_fx.append({"pos": _cell_center(hl_cell), "sc": _grid_scroll, "start": n + hf_i * 70,
						"dur": 480, "seed": hf_i})
	elif kind == "self_heal" and not _shot_pending:
		for hf_j in 4:
			_heal_fx.append({"pos": Vector2(GRID_X + GRID_W + 46, GRID_Y + GRID_H - 20),
					"start": n + hf_j * 70, "dur": 480, "seed": hf_j})
	match kind:
		# ── R670 P0：三个「引擎发了事件、界面一个 case 都没有」的硬断链 ──
		# 这三条以前是「伤害数字照掉、画面毫无反应」，玩家读成卡了 / 掉帧。
		"vortex": _act_vortex(data, n)
		"poison": _act_poison(data, n)
		"air_raid_hit": _act_air_raid_hit(data, n)
		"trap_hit": _act_trap_hit(data, n)
		"out_of_control_fort_begin": _act_out_of_control_fort_begin(data)
		"fort_cast_announce": _act_fort_cast_announce(data)
		"out_of_control_fort": _act_out_of_control_fort(data)
		"paint_bot": _act_paint_bot(data, n)
		"pronoia_morph": _act_pronoia_morph(data, n)
		"place": _act_place(data, n)
		"fence_merge": _act_fence_merge(data, n)
		"void_lord": _act_void_lord(data)
		"move": _act_move(data, n)
		"owlbear_slam": _act_owlbear_slam(data, n)
		"owlbear_enter": _act_owlbear_enter(data, n)
		"cannon_tower_fire": _act_cannon_tower_fire(data, n)
		"cannon_tower_result": _act_cannon_tower_result(data, n)
		"cannon_tower_empty": _act_cannon_tower_empty(data, n)
		"attack": _act_attack(data, n)
		"soul_harvest": _act_soul_harvest(data, n)
		"hp": _act_hp(data, n)
		"paralysis_added": _act_paralysis_added(data, n)
		"paralysis_gone": _act_paralysis_gone(data)
		"curse_added": _act_curse_added(data)
		"transform": _act_transform(data, n)
		"deck_transform": _act_deck_transform(data, n)
		"deck_added": _act_deck_added(data, n)
		"trample_hit":
			# R225 践踏：击杀的溢出伤害沿**同一列**击穿下一个单位 —— 在**那个格子**
			# 补一次命中演出（不重播攻击者的攻击动作），排在这次攻击「命中」之后再播，
			# 视觉上就是「伤害穿过了前一具尸体」。
			var th_cell: Vector2i = data["cell"]
			# R325：践踏这一格同样要认领 —— 它的 `_hit_unit` 也先发过 `fx_impact`，
			# 不认领就会和上面那条一样「紫爆点 + 橙爆点」各飘一次。
			if int(data.get("amount", 0)) > 0:
				_fx_claim(th_cell)
			var th_pl := engine.state.unit_at(th_cell)
			var th_dmg := int(data.get("amount", 0))
			var th_at := n
			var th_src = data.get("src")
			var th_atk = engine.state.unit_at(th_src) if th_src is Vector2i else null
			if th_atk != null and _attacks.has(th_atk):
				var tha: Dictionary = _attacks[th_atk]
				th_at = int(tha.start) + int(ATK_IMPACT_T * int(tha.dur)) + 140
			if th_pl != null and th_dmg > 0:
				_freeze_hp(th_pl, th_dmg)   # 卡面生命也等命中演出到点才掉
			_delayed.append({"at": maxi(th_at, n), "kind": "hit",
					"data": {"pos": _cell_center(th_cell), "sc": _grid_scroll,
							"dmg": th_dmg, "def": th_pl,
							"say": "⚡ 践踏！溢出伤害沿同列传给 %s（-%d）" % [
									data.get("name", "?"), th_dmg]}})
			# R1013：补一条**格间穿透线** —— 原来只有落点爆点，看不出「从上一具尸体穿过来」。
			# 起点取 `from`（被击破的上一格），终点本格；线随命中那一下一起亮。
			var th_from = data.get("from")
			if th_from is Vector2i and (th_from as Vector2i).x >= 0:
				_pierce_push(_cell_center(th_from), _cell_center(th_cell),
						maxi(th_at, n), Color("ff8a3c"))
		"trample": _act_trample(data, n)
		"card_pulse": _act_card_pulse(data, n)
		"battlecry": _act_battlecry(data, n)
		"fx_impact": _act_fx_impact(data, n)
		"spell": _act_spell(data, n)
		"effect": _act_effect(data, n)
		"card_gained": _act_card_gained(data)
		"snow_leopard": _act_snow_leopard(data, n)
		"hand_burn": _act_hand_burn(data, n)
		"hand_full": _act_hand_full(data, n)
		"deck_empty": _act_deck_empty(data, n)
		"whisper": _act_whisper(data, n)
		"wisdom": _act_wisdom(data, n)
		"blessing": _act_blessing(data, n)
		"crow_token": _act_crow_token(n)
		"aether": _act_aether(data, n)
		"aether_hit": _act_aether_hit(data)
		"rice": _act_rice()
		"revive": _act_revive(data, n)
		"heal": _act_heal(data, n)
		"icecream": _act_icecream(data, n)
		"relic": _act_relic(data, n)
		"dice_roll": _act_dice_roll(data, n)
		"basin_absorb": _act_basin_absorb(data)
		"basin_break": _act_basin_break()
		"pear": _act_pear(data, n)			# 道具「鸭梨」：我方 HP 受伤 → 最大生命 +1（只提高上限，不回复生命）
		"hero_cost": _act_hero_cost(data, n)
		"self_clone": _act_self_clone(data, n)
		"barrier_grant": _act_barrier_grant(data, n)
		"damage_capped": _act_damage_capped(data)
		"armor_capped": _act_armor_capped(data)
		"barrier": _act_barrier(data)
		"self_repair": _act_self_repair(data, n)
		"charge_heal": _act_charge_heal(data, n)
		"shield_redirect": _act_shield_redirect(data)
		"mimic_upgrade": _act_mimic_upgrade(data, n)
		"chimera": _act_chimera(data, n)
		"binder_fuse": _act_binder_fuse(data, n)
		"guardian_backfill": _act_guardian_backfill(data, n)
		"recycler": _act_recycler(data, n)
		"prod_order": _act_prod_order(data)
		"demolish": _act_demolish(data, n)
		"overload_die": _act_overload_die(data, n)
		"overload_neg": _act_overload_neg(data, n)
		"regen": _act_regen(data, n)
		"night_erosion": _act_night_erosion(data, n)
		"batch_upgrade": _act_batch_upgrade(data, n)
		"overload": _act_overload(data, n)
		"auto_upgrade": _act_auto_upgrade(data, n)
		"scout_aura": _act_scout_aura(data, n)
		"upgrade": _act_upgrade(data, n)
		"sys_upgrade": _act_sys_upgrade(data, n)
		"lighten": _act_lighten(data, n)
		"batch_transfer": _act_batch_transfer(data, n)
		"inf_armor": _act_inf_armor(data, n)
		"crow_recall": _act_crow_recall(data)
		"regret_pick": _act_regret_pick(data)
		"whale_pick": _act_whale_pick(data)
		"endless_pick": _act_endless_pick(data, n)
		"rebirth_pick": _act_rebirth_pick(data, n)
		"revive_recall": _act_revive_recall(data)
		"overhaul_recall": _act_overhaul_recall(data, n)
		"shadow_step_recall": _act_shadow_step_recall(data)
		"golem": _act_golem()
		"apprentice": _act_apprentice(data)
		"aether_roar": _act_aether_roar(data, n)
		"space_guard": _act_space_guard(data)
		"stoneskin": _act_stoneskin(data)
		"stoneskin_hit": _act_stoneskin_hit(data)
		"fear_projection": _act_fear_projection(data, n)
		"fear_incarnate": _act_fear_incarnate(data, n)
		"harvest_hit": _act_harvest_hit(data)
		"armor_gain": _act_armor_gain(data, n)
		"guard_absorb": _act_guard_absorb(data)
		"echo": _act_echo(data, n)
		"deep_echo": _act_deep_echo(data, n)
		"dodge": _act_dodge(data, n)
		"finisher": _act_finisher(data, n)
		"egg_throw": _act_egg_throw(data, n)
		"egg_fury": _act_egg_fury(data, n)
		"egg_break": _act_egg_break(data, n)
		"egg_reset": _act_egg_reset(data, n)
		"egg_relocate": _act_egg_relocate(data, n)
		"egg_token": _act_egg_token(data)
		"aether_guard": _act_aether_guard(data)
		"water_element": _act_water_element(data)
		"duck_mother": _act_duck_mother(data)
		"duckling": _act_duckling(data)
		"owl_fetch": _act_owl_fetch(data)
		"iron_fence": _act_iron_fence(data)
		"knight_grow": _act_knight_grow(data, grow_at)
		"knight_sword": _act_knight_sword(data)
		"deterrence": _act_deterrence(data, n)
		"heph_grow": _act_heph_grow(data, n)
		"night_grow": _act_night_grow(data, n)
		"mage_grow": _act_mage_grow(data, n)
		"familiar_grow": _act_familiar_grow(data, n)
		"enemy_growth": _act_enemy_growth(data)
		"self_heal": _act_self_heal(data, n)
		"destroy": _act_destroy(data, n)
		"funeral": _act_funeral(data, n)
		"blast": _act_blast(data, n)
		"mine_blast": _act_mine_blast(data, n)
		"frozen": _act_frozen(data, n)
		"stun": _act_stun(data, n)
		"field_place": _act_field_place(data, n)
		"fountain": _act_fountain(data, n)
		"charge": _act_charge(data, n)
		"bear_heal": _act_bear_heal(data, n)
		"assemble_active": _act_assemble_active(data, n)
		"wild_form_guard": _act_wild_form_guard(data)
		"phantom_cloak": _act_phantom_cloak(data, n)
		"knife_fly": _act_knife_fly(data, n)
		"meteor": _act_meteor(data, n)
		"fire_wall": _act_fire_wall(data, n)
		"fire_wall_hit": _act_fire_wall_hit(data, n)
		"fire_wall_pass": _act_fire_wall_pass(data)
		"lone_walk": _act_lone_walk(data, n)
		"stun_blow": _act_stun_blow(data, n)
		"anthem": _act_anthem(data, n)
		"organ": _act_organ(data, n)
		"gale": _act_gale(data, n)
		"lurker": _act_lurker(data, n)
		"attack_energy": _act_attack_energy(data, n)
		"dark_spread": _act_dark_spread(data, n)
		"endless_dark": _act_endless_dark(data)
		"rebirth": _act_rebirth(data)
		"dark_lord": _act_dark_lord(data, n)
		"dark_blade": _act_dark_blade(data, n)
		"dark_chain": _act_dark_chain(data)
		"surplus": _act_surplus(data, n)
		"vitality": _act_vitality(data, n)
		"spare_battery": _act_spare_battery(data, n)
		"sow": _act_sow(data, n)
		"lighten_set": _act_lighten_set(data, n)
		"lighten_draw": _act_lighten_draw(data, n)
		"contractor": _act_contractor(data, n)
		"earring_autoplay_begin": _act_earring_autoplay_begin()
		"earring_autoplay_step": _act_earring_autoplay_step(data, n)
		"earring_autoplay_end": _act_earring_autoplay_end(data, n)
		"wake": _act_wake(data, n)
		"demon_retaliate": _act_demon_retaliate(data)
		"demon_revenge": _act_demon_revenge(data)
		"enforcer_rage": _act_enforcer_rage(data)
		"demon_summon": _act_demon_summon(data, n)
		"whirl_blade": _act_whirl_blade(data, n)
		"infiltrate": _act_infiltrate(data)
		"latent": _act_latent(data)
		"glowgrass": _act_glowgrass()
		"ghost_fetch": _act_ghost_fetch(data)
		"sleepless": _act_sleepless(data)
		"shadow_cat": _act_shadow_cat(data)
		"shadow_demon": _act_shadow_demon(data)
		"foresight": _act_foresight(data)
		"foresight_pick": _act_foresight_pick(data)
		"fate": _act_fate(data)
		"inspire": _act_inspire(data, n)
		"refract_shot": _act_refract_shot(data, n)
		"reflex": _act_reflex(data, n)
		"eliminate_pending": _act_eliminate_pending(data)
		"energy_matter_pending": _act_energy_matter_pending(data)
		"energy_matter_cancel": _act_energy_matter_cancel()
		"hidden_energy": _act_hidden_energy(data)
		"hidden_energy_death": _act_hidden_energy_death(data, n)
		"surprise": _act_surprise()
		"instinct": _act_instinct(data, n)
		"surprise_pick": _act_surprise_pick(data)
		"rapid": _act_rapid(data, n)
		"popcorn": _act_popcorn(data, n)
		"lucky7": _act_lucky7(data, n)
		"lucky7_immune": _act_lucky7_immune(data, n)
		"wind_fairy": _act_wind_fairy(data, n)
		"sun_ring": _act_sun_ring(data, n)
		"harpoon": _act_harpoon(data, n)
		"defect_clock":
			# R810 缺陷时钟（6084）：第 12 张牌打完 → 结束本回合、**跳过敌方回合**、
			# 直接开始新的我方回合。这是「白赚一个回合」的大事件，必须明确提示，
			# 否则玩家只会看到手牌突然全换掉、以为出 bug。
			# 不新增贴图：横幅 + 震屏 + 表盘金脉冲（棋盘中线一圈），全部复用现成件。
			sfx.play("turn")
			_show_banner("缺陷时钟 · 跳过敌方回合", Color("c8a24a"), 1700)
			_shake(6.0, 320)
			_bursts.append({"pos": Vector2(GRID_X + GRID_W * 0.5, GRID_Y + GRID_H * 0.5),
					"start": n, "dur": 780, "col": Color("e8d08a"), "big": true})
			# R836：棋盘正中浮起一只大钟面，指针转一整圈（用户要求「时针转动的小动画」）
			_start_clock_fx()
			_say("⏳ 缺陷时钟：本场第 %d 张牌 → 回合结束，立即开始新的我方回合" % int(data.get("at", 0)))
		"boss_phase":
			# R356 启示者转阶段 —— 用户口径「转换阶段需要有明确的动画提示，并重新弹出
			# 敌方效果显示」：横幅 + 震屏 + 本体双层爆点 + 镜头收过去，然后把
			# `_ee_popup` 放下来重弹一次（开场弹窗每场只弹一次的守卫在
			# `_maybe_open_enemy_effect_popup` 里，不先复位就永远弹不出来）。
			var bp_cell: Vector2i = data.get("cell", Vector2i(0, 0))
			var bp_ph := int(data.get("phase", 2))
			var bp_name := "启示者"
			if data.get("card") is CardData:
				bp_name = (data["card"] as CardData).card_name
			var bp_from: Vector2i = data.get("from", Vector2i(-1, -1))
			var bp_col := Color("b06be0") if bp_ph == 2 else Color("e2703a")
			sfx.play("spell")
			n = _now()
			# ① 先移回后排：引擎那边是瞬移（结算要先落地），这里把它**演**出来 ——
			#    本体从被击中的格子滑回后排中间，滑动期间不播特效。
			var bp_p := engine.state.unit_at(bp_cell)
			if bp_p != null and bp_from.x >= 0 and bp_from != bp_cell:
				_slides[bp_p] = {"from": _cell_center(bp_from), "to": _cell_center(bp_cell),
						"start": n, "dur": REV_RETURN_MS, "sc": _grid_scroll, "from_grid": true}
			_shake(9.0, 440)
			_bursts.append({"pos": _cell_center(bp_cell), "sc": _grid_scroll, "start": n,
					"dur": 940, "col": bp_col, "big": true})
			_bursts.append({"pos": _cell_center(bp_cell), "sc": _grid_scroll,
					"start": n + 170, "dur": 780, "col": Color("fff4d0"), "big": true})
			# R357：阶段飘字原来压在卡面上（-26 还在卡内），把正在播的屏障 / 燃烧挡住了 ——
			# 上移到卡顶之上（-52），字号略收（22 → 20），让「卡面在演什么」看得见。
			_floaters.append({"pos": _cell_center(bp_cell) + Vector2(0, -52), "sc": _grid_scroll,
					"text": "阶段 %d" % bp_ph, "col": bp_col, "size": 20,
					"start": n, "dur": 1700})
			_show_banner("第 %d 阶段 · %s" % [bp_ph, bp_name], bp_col, 1700)
			_push_cue([bp_cell], "阶段 %d" % bp_ph, bp_col)
			# ② 退回演完之后才起特效：1→2 蜂窝电磁屏障覆盖、2→3 燃烧掠过（见 `_draw_rev_fx`）。
			_rev_fx = {"kind": "honeycomb" if bp_ph == 2 else "burn",
					"start": n + REV_RETURN_MS - 60, "dur": REV_FX_MS, "cell": bp_cell}
			_rev_fx_phase = bp_ph
			queue_redraw()
			# ③ 卡面**不许现在换**（`_rev_face_phase` 留给特效收尾那一刻）——
			#    于是这段时间里读到的仍是上一阶段的图。
			_ee_popup = false                          # 收掉旧的（开场那份 / 上一阶段那份）
			# ④ 重弹敌方效果排到「特效播完 + 换好卡面」之后，不盖住演出。
			var ee_pop_at := n + EE_SWAP_DELAY_MS
			# R710：右栏效果区的「旧卡飞出 → 新卡飞入」—— 引擎那边已经换好了数据
			# （`from_effect_id` = 被换掉的那张），这里只负责把「换」演出来。
			# 新卡 id 为 0（库里查不到）时整段跳过，退回原来的「只重弹弹窗」。
			_ee_swap = {}
			var ee_new := int(data.get("effect_id", 0))
			if ee_new > 0:
				_ee_swap = {"old_id": int(data.get("from_effect_id", 0)), "new_id": ee_new,
						"start": ee_pop_at, "from": _cell_center(bp_cell),
						"sc": _grid_scroll, "col": bp_col, "said": false,
						"t_out": EE_SWAP_OUT_MS, "gap": EE_SWAP_GAP_MS,
						"t_in": EE_SWAP_IN_MS, "land": EE_SWAP_LAND_MS}
				# 弹窗等换卡演完再弹 —— 它正好盖在右栏上，抢在前面会白演。
				# ⚠️ 必须等**落位环也播完**才弹：弹窗（768x540 居中）会盖住右栏效果区，
				# 抢在落位之前弹，等于把刚飞进去的那张卡挡掉 —— 演出白做。
				ee_pop_at += EE_SWAP_OUT_MS + EE_SWAP_GAP_MS + EE_SWAP_IN_MS + EE_SWAP_LAND_MS + EE_SWAP_TAIL_MS
			_ee_popup_at = ee_pop_at
			_say("⚠ 启示者进入第 %d 阶段（生命 %d）" % [bp_ph, int(data.get("health", 0))])
		"defector_awaken": _act_defector_awaken(data)
		"defector_hunt": _act_defector_hunt(data)
		"wanted_expire": _act_wanted_expire()
		"laser_salvo": _act_laser_salvo(data, n)
		"laser_aim": _act_laser_aim(data)
		"survey_beam": _act_survey_beam(data)
		"compute_cap": _act_compute_cap(data, n)
		"deck_gift": _act_deck_gift(data)
		"cannon_fire": _act_cannon_fire(data, n)
		"naval_gun": _act_naval_gun(data, n)
		"revelator_shield_absorb": _act_revelator_shield_absorb(data)
		"revelator_shield": _act_revelator_shield(data, n)
		"emergency_call": _act_emergency_call(data, n)
		"revelator_cover": _act_revelator_cover(data, n)
		"revelator_clear": _act_revelator_clear(data, n)
		"revelator_purge": _act_revelator_purge(data, n)
		_: _act_fallback(data)


func _act_vortex(data: Dictionary, n: int) -> void:
	# 漩涡场地（8012）每回合的吸入伤害。引擎在 `_hit_unit` **之前**发，
	# 所以先看见漩涡把人往里卷、再看见数字掉。
	var vx_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	if vx_cell.x >= 0:
		var vx_at := maxi(n + 60, _slide_floor_at(vx_cell))
		_fx_push_cell(FxArt.VORTEX, vx_cell, vx_at, BATTLE_FX_MS, 162.0)
		sfx.play("spell")
		_shake(2.0, 180)


func _act_poison(data: Dictionary, n: int) -> void:
	# 中毒**施加**的那一下（毒沼 8082 / 毒瓶陷阱 7003 共用 `_apply_poison`）。
	# 店长定案「毒瓶与毒沼统一口径」→ 这里直接借毒瓶那张毒绿飞溅素材，
	# 不再单独出一张「毒雾」；每回合的毒伤仍走 `_hit_unit("中毒")` 的通用受击。
	var pz_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	if pz_cell.x >= 0:
		_trap_fx.append({"pos": _cell_center(pz_cell), "sc": _grid_scroll,
				"start": n + 40, "dur": TRAP_FX_MS, "id": 7003})
		sfx.play("spell")


func _act_air_raid_hit(data: Dictionary, n: int) -> void:
	# 空袭（9209）真的砸下来。R451 之前只有一格红色准星，命中那一下画面
	# 毫无反应。事件带 `cells`（全部标记格）与 `hits`（实际有我方单位的格）
	# → **只演 hits**：空响不必炸一格给玩家看；逐格错峰与其它多目标同口径。
	var ar_i := 0
	for ar_c in (data.get("hits", []) as Array):
		var ar_cell: Vector2i = ar_c
		_fx_push_cell(FxArt.AIR_RAID, ar_cell,
				n + 60 + ar_i * FX_MULTI_HIT_GAP_MS, BATTLE_FX_MS, 178.0)
		ar_i += 1
	if ar_i > 0:
		sfx.play("destroy")
		_shake(5.0, 280)
		_say("✈ 空袭：%d 格命中，各 -%d" % [ar_i, int(data.get("damage", 0))])
	else:
		_say("✈ 空袭：标记格上没有我方单位 —— 空响")


func _act_trap_hit(data: Dictionary, n: int) -> void:
	# R669：陷阱触发的素材图演出。敌人是「走完这一步」才踩爆的 ——
	# 跟着滑行落地一起演，不能人还没到就先炸；伤害数字仍由 fx_impact 照常落。
	var th_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var th_victim: Vector2i = data.get("victim", th_cell)
	var th_id := int(data.get("id", -1))
	if th_cell.x >= 0 and th_id > 0:
		var th_at := maxi(n + 160, _impact_floor(n))
		var th_slide := _slide_floor_at(th_victim)
		if th_slide > th_at:
			th_at = th_slide
		_trap_fx.append({"pos": _cell_center(th_cell), "sc": _grid_scroll,
				"start": maxi(n + 60, th_at - 100), "dur": TRAP_FX_MS,
				"id": th_id})
		_trap_hit_mark = {"cell": th_victim, "at": n, "id": th_id}
		var th_sfx := "spell"
		var th_shake := 2.5
		if th_id == 7001:
			th_sfx = "destroy"
			th_shake = 4.5
		elif th_id == 7004:
			th_sfx = "attack"
		sfx.play(th_sfx)
		_shake(th_shake, 260)


func _act_out_of_control_fort_begin(data: Dictionary) -> void:
	# R869：开场 —— 从现在起到 `out_of_control_fort` 之间的所有事件都进缓冲，
	# 由 `_tick_fort_show` 按「立一张卡 → 播这张效果」重新排播（见 `_on_engine_action` 开头）。
	_fort_buffering = true
	_fort_buffer.clear()
	_fort_groups.clear()
	_fort_cur = {}
	status_text = "失控要塞：本次对战已变化 %d 张牌 → 逐张释放技能" \
			% int(data.get("changes", 0))


func _act_fort_cast_announce(data: Dictionary) -> void:
	# R869：回放阶段走到这里 —— 卡面已经立起来了，补一行状态栏点名。
	status_text = "失控要塞：随机释放「%s」（第 %d / %d 张）" % [
			str(data.get("name", "")), int(data.get("index", 1)),
			int(data.get("total", 1))]


func _act_out_of_control_fort(data: Dictionary) -> void:
	# R288 失控要塞：入场随机释放职业技能 —— 这里只报总结果；每张技能自己
	# 已经走过上面的 "spell" 分支（音效 / 飘字都在那儿）。
	# R869：单机走逐张立卡时，这条由 `_finish_fort_casts()` 在**最后一张结算完**
	# 才发（同一份 payload），所以这段不用分两套写法。
	var ocf_names := ""
	for ocf_n in (data.get("casts", []) as Array):
		ocf_names = str(ocf_n) if ocf_names == "" \
				else "%s, %s" % [ocf_names, str(ocf_n)]
	if int(data.get("changes", 0)) <= 0:
		status_text = "失控要塞：本次对战还没变化过任何牌，没有技能可释放"
	else:
		status_text = "失控要塞：本次对战已变化 %d 张牌 → 随机释放 %d 张技能：%s" % [
				int(data.get("changes", 0)), (data.get("casts", []) as Array).size(), ocf_names]
	sfx.play("spell")


func _act_paint_bot(data: Dictionary, n: int) -> void:
	# R404 涂装机器人 8080：入场（pending=true）/ 已变成（old / new 都有）。
	# 变化视觉复用 `_transform_fx` 的「变幻」，只是落点从手牌位换成棋盘格。
	var pb_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var pb_new = data.get("new", null)
	# R949：组合产物触发时 `label` 是「涂装」（产物本体不是 8080）。
	var pb_label := str(data.get("label", "涂装机器人"))
	if pb_new == null:
		if bool(data.get("pending", false)):
			status_text = "%s：选一个友方单位，把它变成随机机械之心单位" % pb_label
		else:
			status_text = "%s：场上没有其他友方单位，效果落空" % pb_label
	else:
		status_text = "%s：%s → %s" % [pb_label, str(data.get("old_name", "")),
				(pb_new as CardData).card_name]
		if pb_cell.x >= 0:
			_transform_fx.append({"zone": "cell", "cell": pb_cell, "start": n, "dur": 520})
		sfx.play("place")


func _act_pronoia_morph(data: Dictionary, n: int) -> void:
	# R541 普罗诺亚之影（9242）：召唤 / 变形构装体。
	# 召唤那一半另有一条 `place`（带 summon）负责落位动画与「召唤 xxx」播报，
	# 这里只补「损失了多少生命」；变形那一半走 `_transform_fx`
	# （与涂装机器人 8080 的「变幻」同一条视觉）。
	var pm_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var pm_new = data.get("new", null)
	var pm_name := (pm_new as CardData).card_name if pm_new is CardData else "构装体"
	if bool(data.get("summon", false)):
		var pm_src: Vector2i = data.get("src", Vector2i(-1, -1))
		if pm_src.x >= 0:
			_floaters.append({"pos": _cell_center(pm_src) + Vector2(0, -30),
					"sc": _grid_scroll, "text": "生命 -%d" % int(data.get("cost", 0)),
					"col": Color("c85a5a"), "start": n, "dur": 1500, "size": 17})
		_say("◈ 普罗诺亚之影：损失 %d 点生命 → 召唤 %s" % [
				int(data.get("cost", 0)), pm_name])
	else:
		if pm_cell.x >= 0:
			_transform_fx.append({"zone": "cell", "cell": pm_cell, "start": n, "dur": 520})
			_bursts.append({"pos": _cell_center(pm_cell), "sc": _grid_scroll,
					"start": n, "dur": 520, "col": Color("a855d8"), "big": false})
		_say("◈ 普罗诺亚之影：%s → %s（保留已受 %d 点伤害）" % [
				str(data.get("old_name", "")), pm_name, int(data.get("lost", 0))])
		sfx.play("place")


func _act_place(data: Dictionary, n: int) -> void:
	sfx.play("place")
	var cell: Vector2i = data["cell"]
	var pl := engine.state.unit_at(cell)
	if pl != null:
		# R151 P0-4：玩家亲手放置 → 从松手/手牌真实位置飞来（缩放回稳），
		# 不再统一从 −110px 天上掉下来（AI / 效果召唤仍走默认）。
		var pl_from := _cell_center(cell) + Vector2(0, -110)
		var pl_dur := 450
		var pl_sc := 1.0
		var pl_from_grid := true
		if not _place_from.is_empty() and data.get("card") is CardData \
				and str(data.get("side", "")) == GameEngine.SIDE_SELF \
				and (data["card"] as CardData).id == int(_place_from.get("card_id", -1)) \
				and n - int(_place_from.get("at", 0)) < 2000:
			pl_from = _place_from["pos"]
			pl_dur = 180
			pl_sc = HAND_CARD_H / BOARD_CARD_H
			pl_from_grid = false   # 手牌屏位：不随棋盘滚动
			_place_from = {}
		_slides[pl] = {"from": pl_from, "to": _cell_center(cell),
				"start": n, "dur": pl_dur, "sc": _grid_scroll,
				"from_grid": pl_from_grid}
		if pl_sc != 1.0:
			_slides[pl]["from_scale"] = pl_sc
		# R363：**召唤**（死亡 / 效果）要报出「谁出来了」——
		# 幼龙死后原地变龙裔，原来只看到一张新卡凭空出现：玩家分不清是
		# 「这只幼龙死了变龙裔」还是「旁边那只幼龙被换了」。
		if bool(data.get("summon", false)):
			var sm_pos := _cell_center(cell)
			_bursts.append({"pos": sm_pos, "sc": _grid_scroll, "start": n, "dur": 560,
					"col": Color("7ad6a0"), "big": false})
			_floaters.append({"pos": sm_pos + Vector2(0, -22), "sc": _grid_scroll,
					"text": "召唤 %s" % pl.card.card_name,
					"col": Color("2f6f4f"), "start": n, "dur": 1600, "size": 18})
			_say("✚ 召唤：%s（%d 攻 / %d 血）@ %s" % [pl.card.card_name,
					pl.effective_power(), pl.health,
					"我方" if pl.owner == GameEngine.SIDE_SELF else "敌方"])


func _act_fence_merge(data: Dictionary, n: int) -> void:
	# 栅栏修复术（6021）：两张栅栏合并 → 加固爆点 + 「生+N」飘字
	sfx.play("place")
	var fm_cell: Vector2i = data["cell"]
	var fm_name := "栅栏"
	if data.get("card") is CardData:
		fm_name = (data["card"] as CardData).card_name
	_bursts.append({"pos": _cell_center(fm_cell), "sc": _grid_scroll, "start": n, "dur": 520,
			"col": Color("e08a2e"), "big": false})
	_floaters.append({"pos": _cell_center(fm_cell) + Vector2(0, -20), "sc": _grid_scroll,
			"text": "叠栅栏 生+%d" % int(data.get("gained", 0)),
			"col": Color("e08a2e"), "start": n, "dur": 1500, "size": 18})
	_say("▣ 栅栏修复术：两张栅栏合并 → %s 生命 %d（回满）" % [fm_name,
			int(data.get("health", 0))])


func _act_void_lord(data: Dictionary) -> void:
	# 风元素（9082）：本次对战中每用技能牌对敌方造成一次伤害 → 手卡里的本卡费用 -1
	_say("◈ 风元素：第 %d 次技能对敌造成伤害 → 本卡费用 -%d（现 %d 费）" % [
			int(data.get("count", 0)), int(data.get("discount", 0)),
			8 - int(data.get("discount", 0))])   # 8 = 9082 卡面基础费


func _act_move(data: Dictionary, n: int) -> void:
	var pl2 := engine.state.unit_at(data["dst"])
	if pl2 != null:
		# 多格移动：沿引擎给的逐格路径滑（不能从起点直连终点，那会穿墙/走捷径）
		var mv_pts: Array[Vector2] = []
		for mv_c in (data.get("path", []) as Array):
			mv_pts.append(_cell_center(mv_c as Vector2i))
		if mv_pts.size() < 2:
			mv_pts = [_cell_center(data["src"]),
					_cell_center(data["dst"])]
		var mv_steps := mv_pts.size() - 1
		# R467：枭熊跃击画成**抛物线**，而且**不按路程算时长** ——
		# 全场横跳若按 260ms/格，最远那一跳要 1.7 秒，读起来是慢动作。
		# 原地起跳（src == dst）同样走这条：上抛再落回原地，一眼能看出它「跳了一下」。
		# ⚠️ 折线插值是逐段 ease-out（`_display_center`），所以段数给足才圆。
		if engine.is_leaper(pl2) and mv_pts.size() >= 2:
			var l0 := mv_pts[0]
			var l1 := mv_pts[mv_pts.size() - 1]
			var lift := 58.0 + l0.distance_to(l1) * 0.10
			var arc: Array[Vector2] = []
			for k in 7:
				var tt := float(k) / 6.0
				arc.append(l0.lerp(l1, tt) + Vector2(0.0, -lift * 4.0 * tt * (1.0 - tt)))
			mv_pts = arc
			mv_steps = 1
		_slides[pl2] = {"from": mv_pts[0], "to": mv_pts[mv_steps],
				"pts": mv_pts, "sc": _grid_scroll,
				"start": maxi(n, _anim_end_for(pl2)),
				"dur": MOVE_SLIDE_BASE_MS + MOVE_SLIDE_PER_STEP_MS * mv_steps}


func _act_owlbear_slam(data: Dictionary, n: int) -> void:
	# R467：枭熊落地重击 —— 冲击环 / 播报一律排到**落地那一帧**
	# （跳跃是滑行动画，`_slide_floor_at` 给的就是它落地的时刻）。
	var sl_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var sl_at := maxi(n, _slide_floor_at(sl_cell))
	_delayed.append({"at": sl_at, "kind": "slam_fx",
			"data": {"pos": _cell_center(sl_cell), "sc": _grid_scroll,
				"cells": data.get("cells", []),
				"amount": int(data.get("amount", 0)),
				"side": str(data.get("side", "opponent")),
				"name": str(data["card"].card_name) if data.get("card") != null else "枭熊"}})


func _act_owlbear_enter(data: Dictionary, n: int) -> void:
	# R467：传说卡「枭熊」落地 —— X 快照那一刻报一句（力量 X / 生命 9X）。
	var oe_pos := _cell_center(data.get("cell", Vector2i(-1, -1)))
	_bursts.append({"pos": oe_pos, "sc": _grid_scroll, "start": n, "dur": 520,
			"col": Color("a855d8"), "big": true})
	_floaters.append({"pos": oe_pos + Vector2(0, -34), "sc": _grid_scroll,
			"text": "枭熊 X=%d → %d 攻 / %d 血" % [int(data.get("x", 0)),
				int(data.get("power", 0)), int(data.get("health", 0))],
			"col": Color("b06fd8"), "start": n, "dur": 1700, "size": 17})


func _act_cannon_tower_fire(data: Dictionary, n: int) -> void:
	# R957i 聚能塔 9300：**攻击作为代替** —— 从抽牌库抽出一发「聚能炮击」打向目标。
	# 三拍：塔身充能一张 → 沿直线逐格推火点（时间差冒充飞行，同 R856 金鸭蛋）→
	# 命中交给随后 `fx_impact` 的火族爆点（这里不另画，免得同一格炸两次）。
	# ⚠️ 落点时刻必须登记进 `_cannon_tower_lands`：`fx_impact` 会查它，把伤害数字与
	#    爆点一起推迟到炮弹真正飞到的时刻。引擎把这条事件排在 `use_spell` **之前**，
	#    就是为了让登记赶在 `fx_impact` 排队之前 —— 顺序反了就是「血先掉、弹后到」。
	var ctf_from: Vector2i = data.get("cell", Vector2i(-1, -1))
	var ctf_to: Vector2i = data.get("dst", Vector2i(-1, -1))
	var ctf_nm := "聚能炮击"
	if data.get("card") is CardData:
		ctf_nm = (data["card"] as CardData).card_name
	sfx.play("spell")
	_shake(2.0, 120)
	if ctf_from.x >= 0:
		_fx_push_cell(FxArt.SKILL_FIRE, ctf_from, n, 300, 118.0)   # 塔身充能
	if ctf_from.x >= 0 and ctf_to.x >= 0:
		var ctf_path := _cannon_tower_line(ctf_from, ctf_to)
		var ctf_land := n
		for ctf_i in ctf_path.size():
			ctf_land = n + (ctf_i + 1) * CANNON_TOWER_FLY_GAP_MS
			_fx_push_cell(FxArt.SKILL_FIRE, ctf_path[ctf_i], ctf_land, 320, 88.0)
		_cannon_tower_lands[ctf_to] = ctf_land + CANNON_TOWER_LAND_PAD_MS
	_say("◈ 聚能塔：抽出「%s」，打向 %s" % [
			ctf_nm, "目标" if ctf_to.x < 0 else "(%d,%d)" % [ctf_to.x, ctf_to.y]])
	queue_redraw()


func _act_cannon_tower_result(data: Dictionary, n: int) -> void:
	# 失败回执：炮弹被（夜行的）出牌上限之类挡下，牌已退回抽牌库。
	# 成功不另播 —— 命中演出已经由 `fx_impact` 演完，再说一句只会变成刷屏。
	if not bool(data.get("ok", false)):
		sfx.play("click")
		var ctr_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
		_say("◈ 聚能塔：这一发没能打出去，「聚能炮击」退回抽牌库")
		if ctr_cell.x >= 0:
			_floaters.append({"pos": _cell_center(ctr_cell) + Vector2(0, -30),
					"sc": _grid_scroll, "text": "卡壳 · 退回牌库",
					"col": Color("b26a00"), "size": 15, "start": n, "dur": 1500})
		queue_redraw()


func _act_cannon_tower_empty(data: Dictionary, n: int) -> void:
	# 抽牌库里一张炮击都没有 → 这一下打空（0 伤），但塔照样横置。
	# 必须说清楚：玩家看到「攻击了却没伤害」时，唯一的解释就靠这一句。
	sfx.play("click")
	var cte_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	_say("◈ 聚能塔：抽牌库里没有「聚能炮击」—— 这一下打空")
	if cte_cell.x >= 0:
		_floaters.append({"pos": _cell_center(cte_cell) + Vector2(0, -30),
				"sc": _grid_scroll, "text": "空仓 · 无炮弹",
				"col": Color("8a8a8a"), "size": 15, "start": n, "dur": 1500})
	queue_redraw()


func _act_attack(data: Dictionary, n: int) -> void:
	var src_c := _cell_center(data["src"])
	var dst_c := _cell_center(data["dst"])
	var adir: Vector2 = (dst_c - src_c).normalized()
	var atk_pl := engine.state.unit_at(data["src"])
	var def_pl := engine.state.unit_at(data["dst"])
	var armor_lost := int(data.get("armor_lost", 0))
	if def_pl != null and armor_lost > 0:
		_pending_armor[def_pl] = int(_pending_armor.get(def_pl, 0)) + armor_lost
	# 卡面生命冻结：伤害已在引擎里扣掉，但数字等到「命中」演出才往下掉
	if data.get("dst") is Vector2i and int(data["damage"]) > 0:
		_fx_claim(data["dst"])
	if def_pl != null:
		_freeze_hp(def_pl, int(data["damage"]))
	# 攻击演出排在「该单位已排队的动作」之后：AI 一步内常连做「移动 + 攻击」，
	# 若两段同时起播，滑行会盖住蓄力/后坐，看起来就是「怪物一闪就打完了」。
	var a_start := n
	# R722：炮台不打拳。激光巨炮是程 0 的工事，走通用攻击演出会看到一张
	# 不动的卡「冲过去撞人」—— 它的表现是光柱，这里只排伤害数字、不排动作。
	var a_laser := atk_pl != null and atk_pl.card.traits.has(GameEngine.LASER_TRAIT)
	if atk_pl != null and not a_laser:
		a_start = maxi(n, _anim_end_for(atk_pl))
		_set_attack_anim(atk_pl, {"kind": "unit", "dir": adir, "src": src_c,
				"dst": dst_c, "sc": _grid_scroll,
				# R466：记下「打的是哪一格」—— `dst` 是像素中心，里面烘了入库那一刻的
				# 滚动量；棋盘滚过之后 `_cell_center()` 算出来的中心就对不上了，
				# `destroy` 按像素比中心会找不到这一拳 → 卡先炸、数字后到。
				"dst_cell": data["dst"],
				"start": a_start, "dur": ATK_DUR_MS, "dmg": int(data["damage"])})
	# 弹体命中时刻 = ATK_IMPACT_T × 总时长：爆点/闪红/伤害数字那时才出现
	var a_hit_at := a_start + int(ATK_IMPACT_T * ATK_DUR_MS)
	# R722：激光巨炮的两列各自错峰落地 —— 数字跟着**这一格**的光柱走，
	# 不能两列同一刻跳字（那会读成「一次打了两列」）。
	if a_laser and data.get("dst") is Vector2i:
		var ab := _cannon_beam_land_for(data["dst"] as Vector2i)
		if ab > 0:
			a_hit_at = ab
	_delayed.append({"at": a_hit_at, "kind": "hit",
			"data": {"pos": dst_c, "sc": _grid_scroll,
					"dmg": int(data["damage"]), "def": def_pl, "armor_lost": armor_lost,
					# R361：播报跟撞击同一刻（原来 t=0 就写「攻击了」，比动画早 930ms）
					"say": "⚔ %s 攻击 %s！" % [data.get("atk_name", "?"),
							data.get("def_name", "?")]}})


func _act_soul_harvest(data: Dictionary, n: int) -> void:
	# R679 → R845 灵魂收割者 9233：击杀单位后原来是「生命回满」，R845 起改成
	# 「回复 2 点费用 + 抽 2 张牌」。演出沿用 R679 补的那张暗影图。
	# ⚠️ 文案必须短：飘字是 `_draw_string_box_center` **居中**画的，
	# 且 x 方向没有兜底。灵魂收割发生在敌方行，敌方格可能贴着棋盘左沿，
	# 长句会有一半被画到棋盘外。「+2 费 抽2」七个字宽 ≈ 84px，最左列也落得下。
	var sh_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	if sh_cell.x >= 0:
		var sh_pos := _cell_center(sh_cell)
		_fx_push_cell(FxArt.SKILL_SHADOW, sh_cell, n, BATTLE_FX_MS, 148.0)
		_floaters.append({"pos": sh_pos + Vector2(0, 6), "sc": _grid_scroll,
				"text": "+%d 费 抽%d" % [int(data.get("energy", 0)), int(data.get("draw", 0))],
				"col": Color("c07ad0"), "size": 16, "start": n, "dur": 1500})


func _act_hp(data: Dictionary, n: int) -> void:
	# 攻击方 side；被打的是对面 → 飘字/爆点落在对应 HP 横幅。
	# 直击 HP 也让单位「冲锋撞上去」——否则 AI 单位只闪一行数字、毫无动作。
	var hp_side := str(data.get("side", ""))
	var banner_y := GRID_Y + 22.0 if hp_side == GameEngine.SIDE_SELF \
			else GRID_Y + GRID_H - 20.0
	# 哪一方 HP 在掉：self 方攻击 → 敌方 HP 掉；opponent 方攻击 → 我方 HP 掉
	var hp_key: String = "hp_opp" if hp_side == GameEngine.SIDE_SELF \
			else "hp_self"
	# R145：`damage` 现在是**实际掉的血**（石肤 / 荒野形态 / 护心 / 挡下之后）。
	# 被完全挡下（0）时不冻结横幅、不飘字、不震屏 —— 引擎日志已经写了原因。
	var hp_dmg := int(data.get("damage", 0))
	if hp_dmg > 0:
		_freeze_hp(hp_key, int(data.get("hp_lost", hp_dmg)))   # 横幅数字冻结到撞击演出才掉
	var hp_atk := engine.state.unit_at(data["src"])
	# R722：炮台不冲锋 —— 激光巨炮「该列无目标 → 直击 HP」也是拉光柱打横幅，
	# 排冲锋动作会变成「一门不会动的工事冲上去撞 HP 横幅」。
	var hp_laser := hp_atk != null and hp_atk.card.traits.has(GameEngine.LASER_TRAIT)
	var h_start := n
	if hp_atk != null and not hp_laser:
		h_start = maxi(n, _anim_end_for(hp_atk))
		var hs := _cell_center(data["src"])
		var hd := _cell_center(data["dst"])
		var hdir: Vector2 = (hd - hs).normalized()
		_set_attack_anim(hp_atk, {"kind": "hp", "dir": hdir, "src": hs, "dst": hd,
				"sc": _grid_scroll, "dst_cell": data["dst"],
				"start": h_start, "dur": ATK_DUR_MS, "dmg": hp_dmg})
	if hp_dmg > 0:
		# 撞击时刻才出爆点/飘字/震屏，与单位动作对齐
		var h_hit_at := h_start + int(ATK_IMPACT_T * ATK_DUR_MS)
		if hp_laser:
			# 炮台：数字等**这一列**的光柱落到底（引擎在 hp 事件里带了 col）
			var hl := int(_laser_lands.get(int(data.get("col", -1)), 0))
			if hl > 0:
				h_hit_at = hl
		_delayed.append({"at": h_hit_at,
				"kind": "hp_hit",
				"data": {"pos": Vector2(GRID_X + GRID_W + 46, banner_y),
				"dmg": hp_dmg, "hpkey": hp_key,
				# R361：播报/数字都等冲锋撞到横幅那一刻
				"say": "⚔ %s 直击%s HP！-%d" % [data.get("atk_name", "?"),
						"敌方" if hp_side == GameEngine.SIDE_SELF else "我方",
						hp_dmg]}})


func _act_paralysis_added(data: Dictionary, n: int) -> void:
	# R373：启示者阶段 2 每吃一次技能伤害 → 一张「麻痹」进玩家**弃牌库**。
	# 一次多段技能可能连塞好几张，所以这里**不排队播卡面**（会卡住出牌节奏），
	# 只播一句 + 弃牌区闪一下；张数直接报给玩家，免得「怎么突然多了几张牌」。
	# R436：用户口径「塞入动画后在卡组上播放黄色电流特效」→ 走 `_paralyze_drop`。
	# ⚠️ 这里**不再按 `_shot_pending` 关掉演出**：R373 那套分支是为了不挡住
	#    出图画面，但小飞卡 + 620ms 电流并不会糊屏，关掉反而没法验收。
	var pa_n := int(data.get("discard", 0))
	_paralyze_drop(data, n)
	if _shot_pending:
		_say("⚡ 麻痹：一张「麻痹」进了弃牌区（共 %d 张）" % pa_n)
	else:
		_say("⚡ 电磁屏障：一张「麻痹」进入你的弃牌区（%d 张）" % pa_n)


func _act_paralysis_gone(data: Dictionary) -> void:
	# R373：回合结束仍在手卡 → 消失（引擎侧已经进消耗区，这里只播报）。
	var pg_n := int(data.get("count", 0))
	if pg_n > 0:
		_say("麻痹：%d 张「麻痹」随回合结束消散" % pg_n)


func _act_curse_added(data: Dictionary) -> void:
	# R231 破绽：俄倪厄往卡组塞诅咒 —— 牌库张数会自己跳，玩家不一定看得出来。
	# R362（用户口径「展示诅咒，然后那张卡进入卡组，一个动画完了才能结算另外一个」）：
	# 原来是一张**卡背**从棋盘右侧掠进牌库（360ms、无正文）—— 三只厄倪俄同回合
	# 三张一起飞，玩家只看见一坨紫色闪过去。现在改成队列：**卡面**放大居中展示，
	# 让玩家看清「这张是破绽、几费」，再收进卡组；播完一张才开下一张。
	# ⚠️ 排队只发生在界面：引擎侧那几张早已同时入账（见 `_curse_queue` 的定义处）。
	# ⚠️ 出图模式（`_shot_pending`）不排队 —— 否则截图会被一段 1 秒的暗幕糊住；
	#    那时只留播报，与 R231 的老行为一致。
	var ca_from := ""
	if data.get("from") is CardData:
		ca_from = (data["from"] as CardData).card_name
	if data.get("card") is CardData:
		var ca_card := data["card"] as CardData
		if _shot_pending:
			_say("⚡ 破绽：%s 把「%s」（%d 费诅咒）塞进了卡组" % [
					ca_from, ca_card.card_name, ca_card.cost])
		else:
			_curse_queue.append({"card": ca_card, "from": ca_from})


func _act_transform(data: Dictionary, n: int) -> void:
	# R283：随机变化卡进手卡 -> 不再走「从抽牌堆飞入」的抽牌动画；
	#   改为「变幻」特效（光环 + 火花），并跳过该卡的抽 / 弃飞行动画。
	var tr_new: CardData = data.get("new")
	var tr_old: CardData = data.get("old")
	if tr_old is CardData:
		_flyout_skip.append(tr_old.id)
	if tr_new is CardData:
		_flyin_skip.append(tr_new.id)
		if str(data.get("side", "")) == GameEngine.SIDE_SELF and not _shot_pending:
			_transform_fx.append({"zone": str(data.get("zone", "hand")),
				"slot": int(data.get("index", -1)),
				"id": tr_new.id, "start": n, "dur": 460})
	if data.has("recycle_hp"):
		# R292：回收 = 「变成」类（走同一条变化口）→ 播报仍写清改造后的数值，
		# 落点同系统升级 = 整排手牌的中点（目标在手牌里，不在棋盘上）。
		if tr_new is CardData:
			var rc_n: CardData = tr_new as CardData
			_say("◆ 回收：%s → 素体 %d 攻 / %d 血（改造 +%d，本场战斗永久）" % [
					str(data.get("recycled", "?")), rc_n.power, rc_n.health,
					int(data.get("recycle_hp", 0))])
			_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
				"text": "%s → 素体 %d/%d" % [str(data.get("recycled", "?")),
					rc_n.power, rc_n.health],
				"col": Color("8ad4f0"), "start": n, "dur": 2000})
	else:
		_say("✶ %s：%s -> %s" % [str(data.get("source", "")),
			(tr_old.card_name if tr_old is CardData else "?"),
			(tr_new.card_name if tr_new is CardData else "?")])


func _act_deck_transform(data: Dictionary, n: int) -> void:
	# R370 库存整理（9184）：**卡组里**两张卡被原位换成别的卡。
	# 卡组不在视野内 —— 不播报的话玩家只看到「卡打出去了、什么也没发生」，
	# 会误以为是废牌。所以这里给出「A → B、C → D」的明确播报 + 卡组区变幻特效。
	var dt_names: Array[String] = []
	for dt_p: Dictionary in (data.get("pairs", []) as Array):
		var dt_o: CardData = dt_p.get("old")
		var dt_n: CardData = dt_p.get("new")
		if dt_o != null and dt_n != null:
			dt_names.append("%s → %s" % [dt_o.card_name, dt_n.card_name])
	if not dt_names.is_empty():
		# R968：播报名前缀由引擎给（库存整理 9184 / 能量物质 9299 共用这条事件），
		# 别再写死「库存整理」—— 能量物质会顶着别人的名字播报。
		_say("✶ %s：%s" % [str(data.get("label", "库存整理")), "、".join(dt_names)])
		if not _shot_pending:
			_transform_fx.append({"zone": "deck", "start": n, "dur": 460})


func _act_deck_added(data: Dictionary, n: int) -> void:
	# R283：卡入牌库（镜面反射 / 生产订单）-> 卡背飞入卡组区（普通调，无紫）。
	# R697：抽成函数 —— ①只认我方（敌方牌库是抽象计数）；
	#       ②同一次效果塞多张时逐张错开。两条都在 `_on_deck_added` 里判。
	_on_deck_added(data, n)


func _act_trample(data: Dictionary, n: int) -> void:
	# 打穿挡在 HP 前面的单位 → 多出来的伤害漏到玩家 HP。
	# 排在这次攻击「命中」之后再播：弹体命中 → 击破 → 漏伤。
	var tr_side := str(data.get("side", ""))
	# R1013：`tr_side` 是**承受方**（`_destroy_dead` 里传的是被击破者那一侧）——
	# 我方挨漏伤 → 横幅在下方。原来写反，溢出的爆点/飘字全画到敌方血条那边。
	var tr_y := GRID_Y + GRID_H - 20.0 if tr_side == GameEngine.SIDE_SELF \
			else GRID_Y + 22.0
	var tr_key: String = "hp_self" if tr_side == GameEngine.SIDE_SELF \
			else "hp_opp"
	# R145：`amount` 现在是**实际掉的血**（溢出也可能被石肤 / 护心压掉、或被全挡）。
	var tr_amt := int(data.get("amount", 0))
	if tr_amt > 0:
		_freeze_hp(tr_key, tr_amt)   # 溢出也冻结到溢出演出才掉
	var tr_at := n
	# 溢出可能来自攻击（带 src，等弹体命中后再漏），也可能来自爆炎鸭炸击 /
	# 范围伤害的批量击杀收尾（没有 src）→ 那种就当场播。
	var tr_src = data.get("src")
	var tr_atk = engine.state.unit_at(tr_src) if tr_src is Vector2i else null
	if tr_atk != null and _attacks.has(tr_atk):
		var la: Dictionary = _attacks[tr_atk]
		tr_at = int(la.start) + int(ATK_IMPACT_T * int(la.dur)) + 140
	elif tr_atk != null and tr_atk.card.traits.has(GameEngine.LASER_TRAIT) and data.get("dst") is Vector2i:
		var land := int(_laser_lands.get(data["dst"].y, 0))
		if land > n:
			tr_at = land + 140
	if tr_amt > 0:
		var tr_side_cn := "我方" if tr_side == GameEngine.SIDE_SELF else "敌方"
		var msg := "💥 溢出伤害：%d 点越过 %s 直击%s HP！" % [tr_amt, data.get("def_name", "?"), tr_side_cn]
		if data.has("atk_name"):
			msg = "⚔ %s 打穿 %s，溢出 %d 点直击%s HP！" % [data["atk_name"],
					data.get("def_name", "?"), tr_amt, tr_side_cn]
		_delayed.append({"at": maxi(tr_at, n), "kind": "hp_hit",
				"data": {"pos": Vector2(GRID_X + GRID_W + 46, tr_y),
				"dmg": tr_amt, "say": msg,
				"label": "溢出 -%d" % tr_amt,
				"hpkey": tr_key}})
		# R1013：溢出到 HP 补一条冲进横幅的冲击线（原来只有爆点 + 播报，
		# 「从场上漏过来的」这层因果读不出来）。屏幕空间，压在横幅之上。
		_hp_surge_push(Vector2(GRID_X + GRID_W + 352.0, tr_y),
				Vector2(GRID_X + GRID_W + 160.0, tr_y), maxi(tr_at, n),
				Color("ff7043"))


func _act_card_pulse(data: Dictionary, n: int) -> void:
	# R288：卡效果发动（引擎 `_fx_pulse` 唯一口）→ 通用演出：脉冲 + 卡名 + 镜头。
	# 目标不在这里给：随后的 `fx_impact` 会再推一条「受影者」cue，
	# 于是「谁发动 → 谁中招」被**依次**演出来，两边不同屏也不会漏看。
	var cp_cell = data.get("cell")
	if cp_cell is Vector2i:
		var cp_col := UiTheme.KIND_SKILL
		if data.get("card") is CardData:
			var cp_card: CardData = data["card"]
			if cp_card.is_effect():
				cp_col = UiTheme.KIND_EFFECT
			elif cp_card.is_fort():
				cp_col = UiTheme.KIND_FORT
			elif cp_card.kind == "盟友":
				cp_col = UiTheme.KIND_ALLY
		# R321：这是**唯一**有发动者的来路 → 只有它会画脉冲 / 光带 / 拉镜头。
		_push_cue([cp_cell], str(data.get("label", "")), cp_col, cp_cell)
		# R645：龙息要有「从龙口喷出去」的方向 —— 先把发动者记下来，
		# 紧接着同帧到达的 fx_impact(seg=0) 才知道这道火该从哪儿出发。
		if str(data.get("label", "")) == "龙息":
			_breath_src = {"cell": cp_cell, "at": n}


func _act_battlecry(data: Dictionary, n: int) -> void:
	# R363：战吼的**发动者**演出。引擎这侧原来完全没接线（只有一行 `_log`）——
	# 灰烬龙对我方全场打 4 时，玩家看到的只是自己整排单位同时掉血，
	# 既没有「谁在发动」，也没有播报（用户口径：没有任何动画特效、很诡异）。
	# 事件在伤害**之前**发出 → 先演发动者、再逐格落地（`fx_impact` 排队）。
	if str(data.get("kind", "")) == "ash":
		var bc_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
		var bc_card = data.get("card")
		var bc_name := (bc_card as CardData).card_name if bc_card is CardData else "灰烬龙"
		if bc_cell.x >= 0:
			var bc_pos := _cell_center(bc_cell)
			sfx.play("destroy")
			# R434：用户口径「灰烬龙造成效果伤害要用火焰特效」，且要与流星 / 舰炮
			# 同一套贴图口径 —— 原来这里是两个 `draw_circle` 硬边爆点。
			# 现在：龙身上一团主火（火球 + 3 条火舌），周围四团小火错开起燃，
			# 读作「整条龙烧起来了」；再往外才是那圈橙红冲击环，负责「波及全场」。
			# 主火压在**卡的上沿**、而不是卡心：龙得看得见（第一版 size 136 居中，
			# 整张卡被一团橙子糊住，出图才发现「谁在放战吼」反而认不出来）。
			_flames.append({"pos": bc_pos + Vector2(0, -20), "sc": _grid_scroll,
					"start": n, "dur": 1000, "size": 88, "seed": 1})
			for fi in 4:
				var fa: float = TAU * float(fi) / 4.0 + 0.6
				_flames.append({"pos": bc_pos + Vector2(cos(fa), sin(fa) * 0.55) * 44.0
						+ Vector2(0, 8), "sc": _grid_scroll,
						"start": n + 70 + fi * 55,
						"dur": 780 - fi * 40, "size": 46 + fi * 5, "seed": 10 + fi})
			_bursts.append({"pos": bc_pos, "sc": _grid_scroll, "start": n, "dur": 700,
					"col": Color("ff6a2b"), "big": true})
			_floaters.append({"pos": bc_pos + Vector2(0, -62), "sc": _grid_scroll,
					"text": "战吼 · 全场 -%d" % int(data.get("amount", 0)),
					"col": Color("d84a12"), "start": n, "dur": 1600, "size": 20})
			_shake(7.5, 380)
		_say("🔥 %s 战吼：%d 个单位各 -%d" % [bc_name,
				int(data.get("hits", 0)), int(data.get("amount", 0))]
				if int(data.get("hits", 0)) > 0
				else "🔥 %s 战吼：场上没有目标" % bc_name)


func _act_fx_impact(data: Dictionary, n: int) -> void:
	# 先排通用受击，后到的专属表现只替换本次命中。
	var fi_cell = data.get("cell")
	if fi_cell is Vector2i:
		var fc: Vector2i = fi_cell
		# 普通伤害各自排队。只有护盾生成器先认领再收到实际伤害。
		var fi_seg := int(data.get("seg", -1))
		var fi_owned: bool = _fx_claimed.has(fc) and _fx_claimed[fc] == data.get("source") and fi_seg < 0
		if fi_owned:
			_fx_claimed.erase(fc)
		if not fi_owned or fi_seg >= 0:
			# R361：画面里还有一击没落地（`_attacks` 里撞击时刻在未来）→ 这笔受击
			# 跟着它一起落地。否则「攻击 HP 顺带的余波 / 溢出」会在 160ms 就炸，
			# 而主体攻击动画还要 930ms 才撞到 —— 读起来就是特效早于动画。
			var fi_at := maxi(n + 160, _impact_floor(n))
			# R625 独行：「吞卡」还没演完 → 这一下的数字等它演完再落。
			# 否则玩家先看见 -15、后看见手上的卡被吸走，因果是反的。
			# 时间窗兜住「同一格后续又挨了别的伤害」—— 过了窗口就不再算独行那一下
			var fi_lone := (fc == _lone_hit_cell and _lone_hit_at > 0
					and n <= _lone_hit_at + 600)
			if fi_lone:
				fi_at = maxi(fi_at, _lone_hit_at)
			# R363：带 `seq` = 一次效果打多个目标 → 按序号逐格错开落地。
			var fi_seq := int(data.get("seq", -1))
			if fi_seq >= 0:
				fi_at += fi_seq * FX_MULTI_HIT_GAP_MS
			# R645：同一目标的第 N 段 —— 排在前面那段之后 150ms 落地
			if fi_seg > 0:
				fi_at += fi_seg * FX_SEG_HIT_GAP_MS
			# 卡面生命也跟着冻结：数字等**这一格**的爆点落地才往下掉
			# （与普通攻击同一条口径）。原来 AOE 的卡面血量在事件到达时就变了，
			# 玩家看到的是「血先掉、然后才冒紫点」——用户说的「没有动画特效」。
			# ⚠️ 只冻**还活着**的：被这一下打死的卡由击破演出接管（卡面显示 0）。
			var fi_pl := engine.state.unit_at(fc)
			var fi_dmg := int(data.get("amount", 0))
			# R431：舰炮（9201）的激光还没落到这一列 → 这笔受击跟着光柱一起落地。
			# 否则「数字先冒出来、光柱后下来」，又是上一轮流星那个毛病。
			var fi_beam := _naval_beam_land_for(fc)
			if fi_beam > fi_at:
				fi_at = fi_beam
			# R957i 聚能塔：这一发是「炮弹还没飞到」的技能伤害 → 数字/爆点跟着炮弹落地。
			# 与舰炮光柱同一条口径（都是「等弹体到了再演」）。
			var fi_ct := _cannon_tower_land_for(fc)
			if fi_ct > fi_at:
				fi_at = fi_ct
			# R460：这一格正在滑行（移动触发的效果伤害）→ 跟着那几步一起落地
			var fi_mv := _slide_floor_at(fc)
			if fi_mv > fi_at:
				fi_at = fi_mv
			# R467 枭熊跃击：这笔伤害是「落地那一刻」砸出来的 —— 受击格自己没在滑，
			# 等的是**落地点**的滑行（引擎在 `fx_impact` 里带了 `land`）。
			var fi_land := 0
			if data.get("land") is Vector2i:
				fi_land = _slide_floor_at(data["land"] as Vector2i)
				if fi_land > fi_at:
					fi_at = fi_land
			# R645：多段也逐段冻 / 逐段掉 —— 血条跟着 5 个数字一节一节往下走，
			# 比「憋到最后一次性跳完」清楚得多（`_hp_pending` 是队列，一冻一掉正好配对）。
			var fi_hold := fi_pl != null and fi_dmg > 0
			if fi_hold:
				_freeze_hp(fi_pl, fi_dmg)
			# R625：独行那一下的颜色 / 文案 / 字号都在这里分叉（普通受击不变）
			var fi_src := str(data.get("source", ""))
			var fi_col: Color = METEOR_C_MID if fi_beam > 0 else Color("8f5ad0")
			# R679：中毒的伤害数字跟着毒绿走（原来混在一堆紫色里，看不出是毒）
			if fi_src == "中毒":
				fi_col = FxArt.color_of(FxArt.POISON)
			# R669：陷阱那一格改用陷阱本色，别在橙 / 冰蓝 / 毒绿的素材图上
			# 再压一坨紫色爆点；伤害数字与掉血时序完全不变。
			if fc == _trap_hit_mark.cell and n - int(_trap_hit_mark.at) < 120 and int(_trap_hit_mark.id) > 0:
				fi_col = TrapArt.color_of(int(_trap_hit_mark.id))
			if fi_lone:
				fi_col = Color("9b5cf0")
			_delayed.append({"at": fi_at, "kind": "fx_hit",
					"data": {"cell": fc, "dmg": fi_dmg, "seg": fi_seg, "issued": n,
					"source": str(data.get("source", "")),
					"pl": fi_pl, "hold": fi_hold,
					"col": fi_col,
					"label": "独行 -%d" % fi_dmg if fi_lone else "",
					"size": 26 if fi_lone else 0}})
			if fi_src != "战斗":
				_push_cue([fc], "", fi_col)
			# R670：技能卡（source 写「技能」的那条口）按**卡的元素族**选一张
			# 通用施法图。29 张伤害技能在此之前只有一坨紫色爆点，玩家看不出
			# 用的是哪张牌、什么属性。⚠️ 只演首段：多段技能逐段各贴一张会糊成
			# 一团；带专属演出的（龙息 / 独行 / 陷阱 / 流星 / 舰炮…）各有自己的
			# 图，这里不掺和（`_fx_claimed` 与 source 判定已经隔开）。
			# R738：取族走 `FxArt.family_of()` —— 卡自己写了元素就用它，写空则按
			# 职业兜底（森林打「攻击」不该喷冰，见 fx_art.gd 头注）。
			var fi_is_skill := fi_seg <= 0 and not FX_OWN_SOURCES.has(fi_src)
			if fi_is_skill and data.get("card") is CardData:
				var fi_scard: CardData = data["card"]
				_fx_push_cell(FxArt.skill_name_for(fi_scard), fc, fi_at,
						BATTLE_FX_MS, 150.0)

			# R675：机制类伤害连技能卡都不是（source 写的是机制名），卡色分族对它们
			# 无从下手 —— 按 source 查表直接指名。只演首段：多段机制伤害逐段各贴
			# 一张会糊成一团（与上面 P1 同一条纪律）。
			elif fi_seg <= 0:
				var mf_art := _mech_fx_of(fi_src)
				if not mf_art.is_empty():
					_fx_push_cell(str(mf_art[0]), fc, fi_at, BATTLE_FX_MS,
							float(mf_art[1]))
			# R645：龙息 —— 首段（seg=0）拉一道锥形喷流到受影者。
			# 只在首段起，后面 4 段共用同一条火（一口持续的吐息连烧 5 下），
			# 每段自己的爆点 / 数字仍由常规受击路径出。
			# 起点分两种：
			#   ① 有场上发动者（9014 远古虚骨龙的回合吐息）→ 从龙口喷；
			#   ② 技能卡 9054 **没有站位**（`_fx_pulse` 不会被调）→ 从目标格左上方
			#      的空中斜着灌下来。没有②的话技能版龙息会「只掉血、不见火」。
			# 时间窗兜住「发动者那一帧没记上」→ 宁可不画，也不能从十几秒前的
			# 旧格子上拉一道火过来。
			if fi_seg == 0 and str(data.get("source", "")) == "龙息":
				var br_to := _cell_center(fc)
				var br_from := br_to + Vector2(-CELL_W * 1.85, -CELL * 2.35)
				if not _breath_src.is_empty() \
						and n - int(_breath_src.get("at", 0)) < 900:
					var bs: Vector2i = _breath_src["cell"]
					if bs != fc:
						br_from = _cell_center(bs)
				if br_from.distance_to(br_to) > 8.0:
					_breaths.append({"from": br_from, "to": br_to,
							"sc": _grid_scroll, "start": n + 10, "dur": BREATH_MS})
				# 目标格烧起来：喷流一过，那一格得一直是火的 —— 否则 5 段数字
				# 冒了 600ms，画面却只剩一根静止的光柱。紫色 tint 与龙息同色。
				for bi in 3:
					var bx: float = (float(bi) - 1.0) * 24.0
					_flames.append({"pos": _cell_center(fc) + Vector2(bx, 16.0),
							"sc": _grid_scroll, "start": n + 120 + bi * 90,
							"dur": 620 - bi * 60, "size": 62 + bi * 6, "seed": 31 + bi,
							"tint": Color(0.66, 0.46, 1.0)})
				_breath_src = {}


func _act_spell(data: Dictionary, n: int) -> void:
	sfx.play("heal" if int(data["card"].id) in [2002, 7202] else "spell")
	var detail := str(data.get("detail", ""))
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y - 36),
			"text": detail, "col": UiTheme.KIND_SKILL,
			"start": n, "dur": 1600})


func _act_effect(data: Dictionary, n: int) -> void:
	sfx.play("place")
	var ecard: CardData = data["card"]
	_say("✦ 效果卡「%s」启用，持续生效中" % ecard.card_name)
	_floaters.append({"pos": Vector2(COST_X + (TAP_W + 12) / 2, COST_Y + ENERGY_H + 70),
			"text": "%s 生效" % ecard.card_name, "col": UiTheme.KIND_EFFECT,
			"start": n, "dur": 1500})


func _act_card_gained(data: Dictionary) -> void:
	# R396（用户报「聚能炮击的抽卡动画有可能被吞，如果抽到的是另一张聚能炮击」）：
	# 抽到 / 加入手牌**同一张 id** 的另一张时，手牌 id 序列前后一模一样，
	# `_hand_sync()` 的 diff 完全看不出来 → 飞入动画被吞。引擎在这里把
	# **实例**报上来，`_hand_sync()` 用 `_take_drawn_pending()` 补播。
	if data.get("card") is CardData:
		_drawn_pending.append(data["card"])
		# R697：引擎点名「这张是从弃牌区回手」→ 飞入起点改用弃牌堆
		#（拒绝命运这种「先丢 N 再捞 M」净值为正，靠张数快照判不出来）。
		if str(data.get("from", "")) == "discard":
			_gained_from_discard = true


func _act_snow_leopard(data: Dictionary, n: int) -> void:
	# R446 雪豹（8081）：攻击时随机一张手牌本回合 -1 费 → 手牌区上沿飘一条。
	sfx.play("click")
	var sl_name := str(data.get("name", ""))
	var sl_amt := int(data.get("amount", 1))
	_say("✦ 雪豹：手牌「%s」本回合费用 -%d" % [sl_name, sl_amt])
	_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
			"text": "雪豹 · 「%s」本回合 -%d 费" % [sl_name, sl_amt],
			"col": Color("7fc8e8"), "size": 17, "start": n, "dur": 2100})


func _act_hand_burn(data: Dictionary, n: int) -> void:
	# R299：手牌满时抽到 / 获得的牌 → **直接进弃牌区**。
	# 复用「飞向弃牌堆」那条动画（mode out_d：缩小 + 末段盖板 = 滑进牌堆），
	# 只把起点从手牌位换成**牌堆位** —— 玩家看到的是「牌堆里抽出一张，没进手，
	# 拐去弃牌堆了」，这正是规则本身。
	# ⚠️ 手牌阵列没变化 → `_hand_sync()` 的 diff 播不到任何东西，本条是唯一来路。
	sfx.play("click")
	var bcard: CardData = data.get("card")
	if bcard != null:
		var bdelay := 45 * int(data.get("seq", 0))
		_hand_fly.append({"mode": "out_d", "card": bcard,
				"from_rect": _zone_rect("deck"),
				"start": n + bdelay, "dur": 300})
		_floaters.append({"pos": Vector2(DISCARD_X + ZONE_W / 2.0, DISCARD_Y - 24),
				"text": "手牌已满 · 进弃牌", "col": Color("b26a00"), "size": 14,
				"start": n + bdelay, "dur": 1300})


func _act_hand_full(data: Dictionary, n: int) -> void:
	# 手牌达上限（FieldState.HAND_LIMIT）。R299：口径从「不再抽牌」改成
	# 「照抽，但抽到的牌进弃牌区」—— 文案要跟着改，否则界面在骗人。
	sfx.play("click")
	var hlim := int(data.get("limit", 0))
	var hburn := int(data.get("burned", 0))
	if hburn > 0:
		_say("手牌已满（%d 张）：%d 张抽到的牌已进弃牌区" % [hlim, hburn])
		_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
				"text": "手牌已满 %d/%d · %d 张进弃牌" % [
						int(data.get("hand", 0)), hlim, hburn],
				"col": Color("b26a00"), "size": 17,
				"start": n, "dur": 2200})
	else:
		_say("手牌已满（%d 张）" % hlim)
		_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
				"text": "手牌已满 %d/%d" % [int(data.get("hand", 0)), hlim],
				"col": Color("b26a00"), "size": 17,
				"start": n, "dur": 2200})


func _act_deck_empty(data: Dictionary, n: int) -> void:
	# R299：牌库与弃牌区**都空** → 一张也抽不到。
	# 用户口径「明显但不影响操作」：居中大号横幅 + 状态栏，不弹窗、不吃输入、
	# 不暂停回合 —— 玩家照常出牌，只是知道「别指望再抽牌了」。
	sfx.play("click")
	var dn_want := int(data.get("want", 0))
	var dn_got := int(data.get("got", 0))
	_say("牌库与弃牌区都已空，抽不到卡了")
	_floaters.append({"pos": Vector2(WINDOW_W / 2.0, WINDOW_H / 2.0 - 120.0),
			"text": "牌库与弃牌区都已空 · 抽不到卡（要 %d / 抽到 %d）" % [dn_want, dn_got],
			"col": Color("c0392b"), "size": 19, "start": n, "dur": 3000})


func _act_whisper(data: Dictionary, n: int) -> void:
	# 道具「鸭之低语」：每回合开始随机到的强化（费用/伤害/抽牌）
	_whisper_txt = str(data.get("text", ""))
	sfx.play("heal")
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y - 12),
			"text": "鸭之低语 · %s" % _whisper_txt, "col": Color("7b34b8"),
			"start": n, "dur": 2100})


func _act_wisdom(data: Dictionary, n: int) -> void:
	# 智慧喷涌（9059）：回合开始抽 1 张（效果卡还会被减费）
	sfx.play("draw")
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 30),
			"text": "智慧喷涌 · 额外抽 %d 张" % int(data.get("count", 0)),
			"col": Color("3f8fbf"), "start": n, "dur": 2100})


func _act_blessing(data: Dictionary, n: int) -> void:
	# 无尽加护（9061）：回合开始随机一张效果卡进手卡
	sfx.play("draw")
	_say("✦ 无尽加护：随机一张效果卡加入手卡（%d 张）" % int(data.get("count", 0)))
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 30),
			"text": "无尽加护 · 效果卡 +%d" % int(data.get("count", 0)),
			"col": Color("4a9a5a"), "start": n, "dur": 2100})


func _act_crow_token(n: int) -> void:
	# 使魔之夜（9062）：使用效果牌 → 一张乌鸦进手卡（本回合 0 费）
	sfx.play("draw")
	_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
			"text": "使魔之夜 · 乌鸦 +1（本回合 0 费）", "col": Color("6a6a9a"), "size": 17,
			"start": n, "dur": 2100})


func _act_aether(data: Dictionary, n: int) -> void:
	# 风暴屏障（9060）：本回合前 X 次受到的伤害变为 1
	sfx.play("heal")
	_say("✦ 风暴屏障：本回合前 %d 次受到的伤害变为 1" % int(data.get("left", 0)))
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 30),
			"text": "风暴屏障 · 前 %d 次伤害→1" % int(data.get("left", 0)),
			"col": Color("4a7fd8"), "start": n, "dur": 2100})


func _act_aether_hit(data: Dictionary) -> void:
	# 风暴屏障吸收了一次伤害
	# R466：这是「这一下打中时才压成 1」→ 飘字跟撞击帧（与石肤同一条口径）
	sfx.play("heal")
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 66),
			"text": "风暴屏障 · 伤害 %d → 1（还剩 %d 次）" % [
					int(data.get("amount", 0)), int(data.get("left", 0))],
			"col": Color("4a7fd8"), "size": 15, "start": _hit_cue_at(), "dur": 2000})


func _act_rice() -> void:
	# 道具「一袋米抗几楼」（R123）：我方 HP 首次受伤 → 抽 1 张卡 + 技能伤害 +1
	sfx.play("heal")
	_say("✦ 一袋米抗几楼：我方 HP 受伤 → 抽 1 张卡，本回合技能伤害 +1")
	# R466：触发点是「我方 HP 首次受伤」→ 等那一下撞到再飘
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 30),
			"text": "一袋米抗几楼 · 抽 1 张 / 技能 +1", "col": Color("d7a54a"),
			"start": _hit_cue_at(), "dur": 2100})


func _act_revive(data: Dictionary, n: int) -> void:
	# 道具「叠加态的鸭」：HP 归零 → 复活（回复 1 点生命，概率永久 -25%）
	sfx.play("heal")
	_say("✚ 叠加态的鸭：复活！回复 1 点生命（下次复活概率 %d%%）"
			% int(data.get("chance", 0)))
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 26),
			"text": "叠加态的鸭 · 复活（回复 1 点生命）", "col": Color("c0392b"),
			"start": n, "dur": 2400})


func _act_heal(data: Dictionary, n: int) -> void:
	# 白魔法师（9021）：自己回合开始时治疗生命百分比最低的己方单位
	sfx.play("heal")
	var hcell: Variant = data.get("cell")
	var hpos := Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 30)
	if hcell is Vector2i:
		hpos = _cell_center(hcell)
	var hname := str((data.get("card") as CardData).card_name) \
			if data.get("card") is CardData else "?"
	# R171：hpos 两个分支都活着（格治疗 / HP 横幅）→ 只给格分支打标
	var h_flo := {"pos": hpos + Vector2(0, -12),
			"text": "%s +%d" % [StatusBadge.word_of(StatusBadge.GLYPH_HEAL), int(data.get("amount", 0))],
			"col": Color("2fa36b"), "start": n, "dur": 1500}
	if hcell is Vector2i:
		h_flo["sc"] = _grid_scroll
	_floaters.append(h_flo)
	if str(data.get("side", "")) == GameEngine.SIDE_OPPONENT:
		_say("✚ 白魔法师治疗了 %s（+%d）" % [hname, int(data.get("amount", 0))])


func _act_icecream(data: Dictionary, n: int) -> void:
	# 道具「冰淇淋与汽水」（6016）：第 1 回合 +4 费用 / 多抽 3 张 → 飘出台词
	# （刻意比开场 -3 生命的 relic 飘字高 66px，两条同时出现也不会叠在一起；
	#   用深一号的蓝 + 18px 字号，浅色棋盘上才读得清）
	sfx.play("heal")
	var ice_line := str(data.get("text", ""))
	_say("✦ 冰淇淋与汽水：+%d 费用 / 多抽 %d 张 ——「%s」"
			% [int(data.get("energy", 0)), int(data.get("draw", 0)), ice_line])
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 96),
			"text": ice_line, "col": Color("1f7fc4"), "size": 18, "outline": 6,
			"start": n, "dur": 2600})


func _act_relic(data: Dictionary, n: int) -> void:
	# 第二层起始道具的持续/开场提示（黄桃罐头 / 冰淇淋与汽水 等）
	sfx.play("heal")
	var rtext := str(data.get("text", ""))
	_say("✦ %s" % rtext)
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 30),
			"text": rtext, "col": Color("3fc7d4"),
			"start": n, "dur": 1800})


func _act_dice_roll(data: Dictionary, n: int) -> void:
	# R311 水晶骰子：「?」房开战掷骰 → 前 X 回合每回合 +1 费。
	# 落点在棋盘上沿（作用对象是**整场战斗**，不绑某一格）。
	sfx.play("click")
	var dr_n := int(data.get("roll", 0))
	var dr_t := int(data.get("turns", 0))
	_say("✦ 水晶骰子：掷出 %d 点 —— 前 %d 回合每回合额外 %d 点费用"
			% [dr_n, dr_t, int(data.get("energy", 1))])
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2.0, GRID_Y + 34.0),
			"text": "骰子 %d 点 · 前 %d 回合 +%d 费"
					% [dr_n, dr_t, int(data.get("energy", 1))],
			"col": Color("7fd2f0"), "size": 18, "start": n, "dur": 2600})


func _act_basin_absorb(data: Dictionary) -> void:
	# R311 不锈钢盆：代替玩家承受伤害 → 棋盘上沿飘「-N（剩 M）」并同步局状态。
	# ⚠️ 点数**必须**回写 `RunState`：跨战斗累计，丢一次就等于白送一件消耗品。
	sfx.play("heal")
	var ba_take := int(data.get("take", 0))
	var ba_left := int(data.get("left", 0))
	RunState.basin_charge = ba_left
	if engine != null:
		engine.basin_charge = ba_left
	_say("✧ 不锈钢盆承受 %d 点伤害（剩余 %d 点）" % [ba_take, ba_left])
	# R466：盆是「替自己挨下这一下」→ 提示等撞击帧
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2.0, GRID_Y + 60.0),
			"text": "不锈钢盆 -%d（剩 %d）" % [ba_take, ba_left],
			"col": Color("b8c4cc"), "size": 16, "start": _hit_cue_at(), "dur": 1800})


func _act_basin_break() -> void:
	# R311 不锈钢盆：计数归零 → **失去此道具**（局状态与引擎两侧都得清）。
	# `engine.self_relics` 与 `RunState.relics` 是同一个数组，但这里仍显式重挂一次 ——
	# 将来若改成各持一份副本，这条也不会悄悄失效。
	sfx.play("click")
	# R367：**不再从栏里消失** —— 灰掉留在原位，记录页才统计得出「这局用过它」。
	RunState.spend_relic(RunState.BASIN_RELIC_ID)
	if engine != null:
		engine.basin_charge = 0
		engine.self_relics = RunState.active_relics()
	_say("✧ 不锈钢盆计数归零 —— 已耗尽")
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2.0, GRID_Y + 60.0),
			"text": "不锈钢盆 碎了", "col": Color("8a949c"),
			"size": 17, "start": _hit_cue_at(), "dur": 2200})


func _act_pear(data: Dictionary, n: int) -> void:
	sfx.play("heal")
	_say("✦ 鸭梨：受到伤害 → 最大生命 +1（当前 %d/%d）"
			% [int(data.get("hp", 0)), int(data.get("max_hp", 0))])
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 30),
			"text": "鸭梨 · 最大生命 +1", "col": Color("a9b83c"),
			"start": n, "dur": 2100})


func _act_hero_cost(data: Dictionary, n: int) -> void:
	# 「英雄」（9023）上场的代价：玩家选中的 4 张手牌已弃掉 → 飘一行提示
	sfx.play("place")
	var hc_names: Array = data.get("names", [])
	var hc_txt: String = "英雄的代价：弃 %d 张（%s）" % [
			int(data.get("count", 0)), "、".join(hc_names)]
	_say("◆ %s" % hc_txt)
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 66),
			"text": hc_txt, "col": Color("8a5a1a"), "size": 15,
			"start": n, "dur": 2200})


func _act_self_clone(data: Dictionary, n: int) -> void:
	# 野兔 9032（R82）：使用后手牌增加一张自己的复制 → 飘字告诉玩家多了一张。
	# 没有提示的话玩家会以为手牌凭空少了一张（打出 -1、复制 +1 净值为 0）。
	# 音效用现成的 "draw"→ 没有该音色，这里用 click（短促）+ place（落地感）。
	sfx.play("click")
	var sc_name := "?"
	if data.get("card") is CardData:
		sc_name = (data["card"] as CardData).card_name
	_say("✦ %s：手牌增加一张复制（回合结束前可以打出）" % sc_name)
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 30),
			"text": "%s · 复制入手" % sc_name, "col": Color("7fd6a0"),
			"start": n, "dur": 2000})


func _act_barrier_grant(data: Dictionary, n: int) -> void:
	# 能量屏障 8033（R87）：给抽牌堆里一张卡加上「首次受伤免掉」。
	if bool(data.get("ok", false)) and data.get("card") is CardData:
		var bg_card: CardData = data["card"]
		var bg_drw: int = int(data.get("drawn", 0))
		sfx.play("place")
		_say("✦ 能量屏障：%s 获得能量屏障（下次上场时第一次挨打完全免掉），抽 %d 张"
				% [bg_card.card_name, bg_drw])
		_floaters.append({"pos": Vector2(DECK_X + ZONE_W / 2, DECK_Y - 14),
				"text": "%s · 获得护盾" % bg_card.card_name,
				"col": Color("7fd6f0"), "start": n, "dur": 2200, "size": 14})
	else:
		_say("能量屏障：抽牌堆里没有「还没有能量屏障」的盟友 / 工事，效果落空（仍抽 %d 张）"
				% int(data.get("drawn", 0)))
	if bool(data.get("ok", false)) and data.get("card") is CardData and not _shot_pending:
		# R697：这两条是「把库里的卡**改了**」（屏障 / 双动），不是「加了 1 张」——
		#       金环 + 「+1」只认入库（`_on_deck_added`），这里只留紫环（变幻）。
		_transform_fx.append({"zone": "deck", "start": n, "dur": 460})


func _act_damage_capped(data: Dictionary) -> void:
	# R780b：赫尔墨斯 / 量产型赫尔墨斯本回合的 20 点伤害额度吃掉了多少。
	# 额度满时引擎把扣血压到 0，`fx_impact` 判的是 `dmg > 0` → 不会发，
	# 于是敌人一拳打上去**画面一动不动**，看着像卡死了。这条就是补那个反馈。
	# 文案写「免伤 N」而不是「0 伤」：N 是**被上限吃掉**的量，玩家据此判断
	# 「这回合还吃不吃得动」；与能量屏障的「护盾 · 0 伤」（护盾碎掉，另一种事）区分开。
	var dcap_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var dcap_blocked := int(data.get("blocked", 0))
	if dcap_cell.x >= 0 and dcap_blocked > 0:
		var dcap_at := _hit_cue_at(dcap_cell)
		_bursts.append({"pos": _cell_center(dcap_cell), "sc": _grid_scroll,
				"start": dcap_at, "dur": 460, "col": Color("ffd863"), "big": false})
		_floaters.append({"pos": _cell_center(dcap_cell) + Vector2(0, -14),
				"sc": _grid_scroll, "text": "免伤 %d" % dcap_blocked,
				"col": Color("ffd863"), "start": dcap_at, "dur": 1400, "size": 17})


func _act_armor_capped(data: Dictionary) -> void:
	# R793 应急装甲（6074）：玩家 HP 每回合最多受 20 点伤害 —— 这里报「被上限吃掉」的量。
	# 玩家 HP 没有格子可画环（赫尔墨斯那套 aura 用不了），引擎又把这一下压成 0 →
	# 血条一动不动。不补一句播报，玩家只会以为道具根本没生效。
	var acap_blocked := int(data.get("blocked", 0))
	var acap_cap := int(data.get("cap", 0))
	if acap_blocked > 0:
		_say("🛡 应急装甲：本回合已受满 %d 点，免伤 %d" % [acap_cap, acap_blocked])


func _act_barrier(data: Dictionary) -> void:
	# 护盾**挡下**伤害的瞬间（R87）：这是玩家最需要看到的反馈 —— 护盾消失且不扣血。
	sfx.play("heal")
	var ba_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var ba_name := "?"
	if data.get("card") is CardData:
		ba_name = (data["card"] as CardData).card_name
	_say("🛡 %s 的能量屏障挡住了 %d 点伤害（护盾消失）"
			% [ba_name, int(data.get("blocked", 0))])
	# R466：护盾是在**挨打那一刻**碎的 —— 与代受同一条口径，
	# 等这一拳撞到再演（否则「护盾已碎、拳头还在路上」）。
	if ba_cell.x >= 0:
		var ba_at := _hit_cue_at(ba_cell)
		_bursts.append({"pos": _cell_center(ba_cell), "sc": _grid_scroll, "start": ba_at,
				"dur": 520, "col": Color("7fd6f0"), "big": true})
		_floaters.append({"pos": _cell_center(ba_cell) + Vector2(0, -14), "sc": _grid_scroll,
				"text": "护盾 · 0 伤", "col": Color("7fd6f0"),
				"start": ba_at, "dur": 1600, "size": 17})


func _act_self_repair(data: Dictionary, n: int) -> void:
	# 自我修复 8035（R87）：改造一个己方盟友 → +2 最大生命 + 每回合回 4。
	sfx.play("heal")
	var sr_pos := _cell_center(data.get("cell", Vector2i(-1, -1)))
	_say("✚ 自我修复：%s 最大生命 +%d、每回合结束回 %d"
			% [str((data.get("card", null) as CardData).card_name),
				int(data.get("hp", 0)), int(data.get("regen", 0))])
	if (data.get("cell", Vector2i(-1, -1)) as Vector2i).x >= 0:
		# R301：血量增量交给卡面染色；「每回合回 N」是机制值不是数值增减 → 保留
		_floaters.append({"pos": sr_pos, "sc": _grid_scroll, "text": "自我修复 · 回 %d"
				% int(data.get("regen", 0)),
				"col": Color("8ce09a"), "start": n, "dur": 2000, "size": 14})


func _act_charge_heal(data: Dictionary, n: int) -> void:
	# 充电装置（8041，R91）：被「接通」的己方单位每回合结束回血 → 该格飘字。
	# 与「清泉 / 维修间 / 自我修复」共用冷青色系（都是 friendly 回血）。
	sfx.play("heal")
	var ch_pos := _cell_center(data.get("cell", Vector2i(-1, -1)))
	_floaters.append({"pos": ch_pos, "sc": _grid_scroll, "text": "+%d" % int(data.get("amount", 0)),
		"col": COL_FIELD_PERSIST, "start": n, "dur": 1400, "size": 18})


func _act_shield_redirect(data: Dictionary) -> void:
	# 护盾生成器（8042，R92）：接通的我方单位受伤 → 伤害**改由它承受**，溢出不再结算。
	# 演出分两头：受害格「接下 N」+ 生成器格爆点「-N」，让玩家看清伤害到底去了哪里。
	# R393：**不许当场播** —— 排队到攻击撞到那一帧（见 `_absorb_cue_at()`）。
	# R465：这条也有同一个坑 —— `_hit_unit()` 在 `action.emit("attack")` **之前**
	# 就转发到这里，此刻攻击动画还没入队，当场算只会得到「现在」。
	# 两条代受路径（护盾生成器 / 守护·栅栏）统一挂 `at = -1` 延后定时。
	var sr_src := data.get("cell", Vector2i(-1, -1)) as Vector2i
	var sr_dst := data.get("to", Vector2i(-1, -1)) as Vector2i
	var sr_n: int = int(data.get("amount", 0))
	var sr_gen := engine.state.unit_at(sr_dst) if sr_dst.x >= 0 else null
	if sr_gen != null:
		_freeze_hp(sr_gen, sr_n)
		_fx_claimed[sr_dst] = data.get("source")
	_delayed.append({"at": -1, "kind": "absorb_fx",
			"data": {"src": sr_src, "dst": sr_dst, "amount": sr_n, "pl": sr_gen,
			"say": "◈ %s 受到的 %d 点伤害被护盾生成器接下（溢出不再结算）"
					% [str((data.get("card", null) as CardData).card_name), sr_n]}})


func _act_mimic_upgrade(data: Dictionary, n: int) -> void:
	# 模仿者（8043，R92）：接通的我方盟友获得改造 → 它获得**相同改造**。
	var mu_cell := data.get("cell", Vector2i(-1, -1)) as Vector2i
	var mu_atk: int = int(data.get("atk", 0))
	var mu_hp: int = int(data.get("hp", 0))
	sfx.play("heal")
	_say("✧ 模仿者模仿 %s 的改造：+%d 攻 / +%d 血"
			% [str(data.get("from", "")), mu_atk, mu_hp])
	if mu_cell.x >= 0:
		# R301：数值交给卡面染色，飘字只写「模仿了改造」
		_floaters.append({"pos": _cell_center(mu_cell), "sc": _grid_scroll,
			"text": "模仿改造",
			"col": Color("8ce09a"), "start": n, "dur": 1800, "size": 15})


func _act_chimera(data: Dictionary, n: int) -> void:
	# 嵌合暴君（8047，R96）：使用时破坏接通的己方卡并吸收其攻/血。
	var ch_cell := data.get("cell", Vector2i(-1, -1)) as Vector2i
	var ch_abs: int = int(data.get("absorbed", 0))
	var ch_atk: int = int(data.get("atk", 0))
	var ch_hp: int = int(data.get("hp", 0))
	var ch_refund: int = int(data.get("refund", 0))   # R326：每破坏一个回复 1 费
	if ch_abs <= 0:
		_say("嵌合暴君：周围没有己方卡可融合")
	else:
		sfx.play("attack")
		# ⚠️ 状态栏**不写回费**：`StatusLabel` 只有 264px（≈19 全角字），
		# 加上「、回复 N 费」会被裁成省略号（R326 出图验证过）。回费改用卡上飘字。
		_say("嵌合暴君融合 %d 张卡：+%d 攻 / +%d 血" % [ch_abs, ch_atk, ch_hp])
		if ch_cell.x >= 0:
			_bursts.append({"pos": _cell_center(ch_cell), "sc": _grid_scroll, "start": n,
					"dur": 420, "col": COL_SPELL, "big": false})
			# R301：数值交给卡面染色，飘字只写「融合了几张」
			_floaters.append({"pos": _cell_center(ch_cell), "sc": _grid_scroll,
					"text": "融合 %d 张" % ch_abs,
					"col": Color("caa6ff"), "start": n, "dur": 1900, "size": 16})
			if ch_refund > 0:
				# R326：每破坏一个回复 1 费 —— 飘在卡下方（与「融合 N 张」错开一行）。
				_floaters.append({"pos": _cell_center(ch_cell) + Vector2(0, 30),
						"sc": _grid_scroll, "text": "+%d 费" % ch_refund,
						"col": TXT_POWER, "start": n + 120, "dur": 1600, "size": 15})


func _act_binder_fuse(data: Dictionary, n: int) -> void:
	# 结合者（9221，R494）：吞掉己方单位后吸收其卡面力量与生命。
	# 数值交给卡面染色（与嵌合暴君 R301 同口径），飘字只写「结合」二字，避免与卡面数字打架。
	var bf_cell := data.get("cell", Vector2i(-1, -1)) as Vector2i
	var bf_atk: int = int(data.get("atk", 0))
	var bf_hp: int = int(data.get("hp", 0))
	if bf_cell.x >= 0:
		sfx.play("attack")
		_say("结合者：获得 +%d 攻 / +%d 血（卡面上的初始值）" % [bf_atk, bf_hp])
		_bursts.append({"pos": _cell_center(bf_cell), "sc": _grid_scroll, "start": n,
				"dur": 420, "col": COL_SPELL, "big": false})
		_floaters.append({"pos": _cell_center(bf_cell), "sc": _grid_scroll,
				"text": "结合", "col": Color("caa6ff"), "start": n, "dur": 1900, "size": 16})


func _act_guardian_backfill(data: Dictionary, n: int) -> void:
	# 阵地保卫者（9220，R494）：超负荷盟友回合末死亡 → 从牌堆/手牌/弃牌区拉一张补位。
	var gb_cell := data.get("cell", Vector2i(-1, -1)) as Vector2i
	var gb_from: String = str(data.get("from", ""))
	if gb_cell.x >= 0:
		sfx.play("place")
		_say("阵地保卫者：从%s补位！" % gb_from)
		_bursts.append({"pos": _cell_center(gb_cell), "sc": _grid_scroll, "start": n,
				"dur": 420, "col": Color("7fd2ff"), "big": false})
		_floaters.append({"pos": _cell_center(gb_cell), "sc": _grid_scroll,
				"text": "阵地接管", "col": Color("7fd2ff"), "start": n,
				"dur": 1900, "size": 16})


func _act_recycler(data: Dictionary, n: int) -> void:
	# 零件回收者（8046，R96）：接通的己方「素体以外」卡被销毁 → 回收其力量 + 手牌加素体。
	# ⚠️ R221：被销毁的是「素体」→ 引擎根本不发这条 action（不触发即无动画）。
	# ⚠️ R208：被销毁的卡力量为 0（工事 / 被削到 0 的单位）时**不飘「+0 攻」** ——
	# 攻击力一点没变，飘字只会让玩家以为出了 bug（用户实测反馈）。素体照给。
	var rc_cell := data.get("cell", Vector2i(-1, -1)) as Vector2i
	var rc_pow: int = int(data.get("power", 0))
	sfx.play("spell")
	if rc_pow > 0:
		_say("零件回收者回收 %d 力量，手牌 +1 张「素体」" % rc_pow)
		if rc_cell.x >= 0:
			# R301：数值交给卡面染色，飘字只写「回收了什么」
			_floaters.append({"pos": _cell_center(rc_cell), "sc": _grid_scroll,
					"text": "回收力量",
					"col": Color("ffa41f"), "start": n, "dur": 1700, "size": 16})
	else:
		_say("零件回收者：被破坏的卡没有力量（攻击力不变），手牌 +1 张「素体」")


func _act_prod_order(data: Dictionary) -> void:
	# 生产订单（8048，R96）：往抽牌堆加两张改造「素体」。
	var po_cnt: int = int(data.get("count", 0))
	var po_atk: int = int(data.get("atk", 0))
	var po_hp: int = int(data.get("hp", 0))
	sfx.play("place")
	_say("生产订单：卡组 +%d 张改造「素体」（各 +%d 攻 / +%d 血）" % [po_cnt, po_atk, po_hp])


func _act_demolish(data: Dictionary, n: int) -> void:
	# 拆解 8049（R97，机械之心）：破坏己方单位、回 3 费、手牌+素体；被改造则额外+升级。
	var dm_cell := data.get("cell", Vector2i(-1, -1)) as Vector2i
	var dm_up := bool(data.get("upgraded", false))
	var dm_refund: int = int(data.get("refund", 0))
	var dm_proto: int = int(data.get("got_proto", 0))
	var dm_upg: int = int(data.get("got_upg", 0))
	sfx.play("attack")
	if dm_up:
		_say("拆解：破坏被改造单位，回复 %d 费，手牌 +%d 素体 +%d 升级" % [dm_refund, dm_proto, dm_upg])
	else:
		_say("拆解：破坏单位，回复 %d 费，手牌 +%d 素体" % [dm_refund, dm_proto])
	if dm_cell.x >= 0:
		_floaters.append({"pos": _cell_center(dm_cell), "sc": _grid_scroll,
			"text": "+%d 费" % dm_refund,
			"col": UiTheme.STATE_FROZEN, "start": n, "dur": 1500, "size": 16})


func _act_overload_die(data: Dictionary, n: int) -> void:
	# 超负荷（旧式机兵 8050，R98）：己方回合结束、生命仍为负 → 真正死亡。
	var od_cell := data.get("cell", Vector2i(-1, -1)) as Vector2i
	var od_card = data.get("card", null)
	var od_name: String = od_card.card_name if od_card != null else "单位"
	sfx.play("death")
	_say("超负荷：%s 生命仍为负（%d），回合结束死亡" % [od_name, int(data.get("health", 0))])
	if od_cell.x >= 0:
		_floaters.append({"pos": _cell_center(od_cell), "sc": _grid_scroll,
			"text": "超负荷死亡", "col": Color("ff7a3c"),
			"start": n, "dur": 1500, "size": 15})


func _act_overload_neg(data: Dictionary, n: int) -> void:
	# 超负荷（旧式机兵 8050，R98）：受到伤害后仍以负数血量存活 → 一格提示。
	var on_cell := data.get("cell", Vector2i(-1, -1)) as Vector2i
	if on_cell.x >= 0:
		_floaters.append({"pos": _cell_center(on_cell), "sc": _grid_scroll,
			"text": "负血存活 %d" % int(data.get("health", 0)),
			"col": Color("ff7a3c"), "start": n, "dur": 1400, "size": 14})


func _act_regen(data: Dictionary, n: int) -> void:
	# 自我修复的每回合回血（R87）：在该单位格上飘字。
	var rg_pos := _cell_center(data.get("cell", Vector2i(-1, -1)))
	_floaters.append({"pos": rg_pos, "sc": _grid_scroll, "text": "+%d" % int(data.get("amount", 0)),
			"col": Color("8ce09a"), "start": n, "dur": 1400, "size": 16})


func _act_night_erosion(data: Dictionary, n: int) -> void:
	# 夜蚀 8062（R103 → R845）：从「按剩余费用回血」改成「对所有敌人造成 X 点伤害」，
	# 演出对齐黑暗扩散 9113 —— 暗影图落在棋盘正中 + 一行「剩余 N 费 → 全体 -M」，
	# 逐格伤害数字由 `_hit_unit` 自己那条 `fx_impact` 出，这里不再逐格贴图。
	var ne_dmg := int(data.get("amount", 0))
	_fx_push_pos(FxArt.SKILL_SHADOW,
			Vector2(GRID_X + GRID_W / 2.0, GRID_Y + GRID_H / 2.0), n, 640, 224.0)
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H + 24),
			"text": "夜蚀 · 剩余 %d 费用 → 全体敌人 -%d"
				% [int(data.get("left", 0)), ne_dmg],
			"col": Color("5a2a8a"), "start": n, "dur": 2000})
	sfx.play("attack")


func _act_batch_upgrade(data: Dictionary, n: int) -> void:
	# 集体改造 8031（R86 → R394）：手牌 + 卡组里所有盟友/工事各 +3 生命。
	var bu_n: int = int(data.get("count", 0))
	if bu_n <= 0:
		_say("集体改造：手牌和卡组里没有盟友或工事，效果落空")
	else:
		sfx.play("heal")
		_say("✦ 集体改造：手牌 + 卡组 %d 张盟友/工事各 +3 生命（本场战斗内一直有效）"
				% bu_n)
		_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 30),
				"text": "集体改造 · %d 张" % bu_n,
				"col": Color("8ad4f0"), "start": n, "dur": 2000})


func _act_overload(data: Dictionary, n: int) -> void:
	# 过载 8030（R85，机械之心）：给牌库里一张盟友加上「一回合行动两次」。
	# 目标是**牌库**里的牌（不在场上），所以飘字落在抽牌堆旁边而不是某个格子。
	if bool(data.get("ok", false)) and data.get("card") is CardData:
		var ov_card: CardData = data["card"]
		sfx.play("place")
		_say("✦ 过载：%s 现在一回合行动两次（之后每次抽到它都是双动）"
				% ov_card.card_name)
		_floaters.append({"pos": Vector2(DECK_X + ZONE_W / 2, DECK_Y - 14),
				"text": "%s · 行动两次" % ov_card.card_name,
				"col": Color("b98cf0"), "start": n, "dur": 2200, "size": 14})
	else:
		# 落空要说清原因，否则玩家以为白花了 2 费
		_say("过载：牌库里没有「没有一回合行动两次」的盟友，效果落空")
	if bool(data.get("ok", false)) and data.get("card") is CardData and not _shot_pending:
		# R697：这两条是「把库里的卡**改了**」（屏障 / 双动），不是「加了 1 张」——
		#       金环 + 「+1」只认入库（`_on_deck_added`），这里只留紫环（变幻）。
		_transform_fx.append({"zone": "deck", "start": n, "dur": 460})


func _act_auto_upgrade(data: Dictionary, n: int) -> void:
	# 自主升级 8045（R95，机械之心；R275 改口径）：回合开始随机改造**手牌**里一张
	# 盟友 / 工事。飘字落在手牌区上方 —— 与「过载」（牌库）分开。
	if bool(data.get("ok", false)) and data.get("card") is CardData:
		var au_card: CardData = data["card"]
		sfx.play("spell")
		_say("✦ 自主升级：手牌里的「%s」被改造（+%d 攻 / +%d 血，本场有效）" % [
				au_card.card_name,
				GameEngine.AUTO_UPGRADE_ATK, GameEngine.AUTO_UPGRADE_HP])
		# R301：卡面染色已表达涨跌 → 飘字只报卡名与被改造，不再写「+N 攻 +N 血」
		_floaters.append({"pos": Vector2(HAND_BASE_X + HAND_BASE_W / 2, HAND_BASE_Y - 10),
				"text": "%s 改造" % au_card.card_name,
				"col": Color("ffc94d"), "start": n, "dur": 2200, "size": 14})
	else:
		_say("自主升级：手牌里没有盟友 / 工事，本回合落空")


func _act_scout_aura(data: Dictionary, n: int) -> void:
	# 「侦察塔」8032 光环易伤（R120）：攻击范围内的敌人受到**任何来源**的伤害 +N。
	# ⚠️ 飘字落在**受害者那一格** —— 加的是「敌人受到的伤害」，不是塔自己的攻击力
	# （「改造给塔加攻」的旧口径已废，见 GameEngine._upgrade_atk_gain）。
	var sa_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var sa_bonus := int(data.get("bonus", 0))
	if sa_cell.x >= 0 and sa_bonus > 0:
		_floaters.append({"pos": _cell_center(sa_cell) + Vector2(0, -18), "sc": _grid_scroll,
				"text": "光环 +%d" % sa_bonus, "col": Color("e08a2e"),
				"start": n, "dur": 1100})


func _act_upgrade(data: Dictionary, n: int) -> void:
	# 「升级」8027（R82）/ 改造工厂 8037（R88）：改造一个盟友 / 工事 → 在**那一格**上飘字。
	# ⚠️ 「升级」技能与改造工厂**共用这个事件**，所以提示要按 `field` 字段分文案 ——
	# 不然改造工厂的每回合结算会显示成「◆ 升级：…」，玩家以为自己在打「升级」那张牌。
	sfx.play("spell")
	var ug_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var ug_name := "?"
	if data.get("card") is CardData:
		ug_name = (data["card"] as CardData).card_name
	var ug_atk := int(data.get("atk", 0))
	var ug_hp := int(data.get("hp", 0))
	var ug_affix := str(data.get("affix", ""))
	# R269：纯挂字段的改造（共享护盾）不该飘「+0攻 +0血」—— 数值没动，飘了等于骗人。
	var ug_txt := "%s 获得「%s」" % [ug_name, ug_affix] if ug_atk == 0 and ug_hp == 0 \
			and ug_affix != "" else "%s +%d攻 +%d血" % [ug_name, ug_atk, ug_hp]
	var ug_from := str(data.get("field", ""))
	if ug_from != "":
		_say("◆ %s：%s（每回合结算，可叠加）" % [ug_from, ug_txt])
	else:
		_say("◆ 升级：%s" % ug_txt)
	if ug_cell.x >= 0:
		# R301（用户口径）：**卡面不再写「+2攻 +10血」这种字** —— 四项数值的涨跌
		# 已由徽章**颜色**表达（高 = 绿 / 低 = 红），完整数值在详情栏（左栏 / 悬停面板）
		# 里。飘字只留「发生了什么」，不重复数字。
		var ug_float: String = ug_txt
		if ug_atk != 0 or ug_hp != 0:
			ug_float = "%s 改造" % ug_name
		_floaters.append({"pos": _cell_center(ug_cell), "sc": _grid_scroll,
				"text": ug_float, "col": Color("8ad4f0"),
				"start": n, "dur": 2200})


func _act_sys_upgrade(data: Dictionary, n: int) -> void:
	# 系统升级 8039（R90）：手牌里一张牌被改造（+1费/+3力/+6血）→ 手牌区飘字。
	# 目标在**手牌**里（不是棋盘），所以落点用整排手牌的中点。
	var su_c = data.get("card", null)
	if su_c is CardData:
		var su_d: CardData = su_c as CardData
		sfx.play("spell")
		_say("◆ 系统升级：%s → %d 费 / %d 攻 / %d 血（本场战斗永久）" % [
			su_d.card_name, su_d.cost, su_d.power, su_d.health])
		# R301：同上 —— 费用与四项数值都由卡面染色 / 数字表达，飘字不重复
		_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
			"text": "%s 改造" % su_d.card_name,
			"col": Color("8ad4f0"), "start": n, "dur": 2000})
	else:
		_say("系统升级：手牌里没有可选的盟友或工事")
	if su_c is CardData and not _shot_pending:
		_transform_fx.append({"slot": int(data.get("hand_index", -1)),
			"zone": "hand", "start": n, "dur": 460})


func _act_lighten(data: Dictionary, n: int) -> void:
	# R269 轻量化（8068）：手牌里一张盟友被改造（-1 费 / +1 移速）→ 手牌区飘字。
	# 目标在**手牌**里（不是棋盘），落点同系统升级 = 整排手牌的中点。
	var li_c = data.get("card", null)
	if li_c is CardData:
		var li_d: CardData = li_c as CardData
		sfx.play("spell")
		_say("◆ 轻量化：%s → %d 费 / 移速 %d（本场战斗永久）" % [
			li_d.card_name, li_d.cost, li_d.move_speed])
		_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
			"text": "%s -1费 +1移速" % li_d.card_name,
			"col": Color("8ad4f0"), "start": n, "dur": 2000})
	else:
		_say("轻量化：手牌里没有可改造的盟友")
	if li_c is CardData and not _shot_pending:
		_transform_fx.append({"slot": int(data.get("hand_index", -1)),
			"zone": "hand", "start": n, "dur": 460})


func _act_batch_transfer(data: Dictionary, n: int) -> void:
	# 批量传输 8040（R90）：手牌全体改造 + 抽 1 张。
	var bt_n := int(data.get("count", 0))
	var bt_drw := int(data.get("draw", 0))
	sfx.play("spell")
	if bt_n > 0:
		_say("◆ 批量传输：%d 张手牌 +1 攻 / +4 血（不加费），抽 %d 张卡" % [bt_n, bt_drw])
	else:
		_say("批量传输：手牌里没有盟友或工事（未改造），仍抽 %d 张卡" % bt_drw)
	_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
		# R394：8031 改名「集体改造」后，这里再写「批量改造」会被读成那张卡
		"text": "改造 %d 张 · 抽 %d" % [bt_n, bt_drw],
		"col": Color("8ad4f0"), "start": n, "dur": 2000})


func _act_inf_armor(data: Dictionary, n: int) -> void:
	# 无限装甲（8038，R89）：被改造时供一张 0 费改造牌到手 —— 飘字落在**手牌区上方**，
	# 因为目标在手里、不在场上（与 `fetch_skill` 同一落点）。
	# ⚠️ 这是引擎内部结算（改造 → 供能），不经过任何「玩家动作」入口 ——
	# 界面只管飘字，别在这里再记一次动作。
	var ia_card = data.get("card", null)
	if ia_card is CardData:
		var ia_name: String = (ia_card as CardData).card_name
		sfx.play("draw")
		_say("◆ 无限装甲供能：「%s」入手（在手牌里 %d 费）"
			% [ia_name, GameEngine.INF_ARMOR_FEED_COST])
		_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
			"text": "%s · 0 费入手" % ia_name, "col": Color("8ad4f0"),
			"start": n, "dur": 2000})
	else:
		_say("◆ 无限装甲：本次供能落空（手牌已满）")


func _act_crow_recall(data: Dictionary) -> void:
	sfx.play("place")
	var cr_name := "?"
	if data.get("card") is CardData:
		cr_name = (data["card"] as CardData).card_name
	_say("乌鸦：%s 从弃牌堆回到手牌" % cr_name)


func _act_regret_pick(data: Dictionary) -> void:
	sfx.play("place")
	var rp_name := "?"
	if data.get("card") is CardData:
		rp_name = (data["card"] as CardData).card_name
	_say("懊悔：弃牌区的「%s」消失" % rp_name)


func _act_whale_pick(data: Dictionary) -> void:
	sfx.play("place")
	var wp_name := "?"
	if data.get("card") is CardData:
		wp_name = (data["card"] as CardData).card_name
	_say("鲸鱼之怒：%s 从弃牌堆回到手牌" % wp_name)


func _act_endless_pick(data: Dictionary, n: int) -> void:
	# 无尽黑暗 9114（R70）：玩家选定弃牌 → 弃牌飘字 + 拿到费用的提示
	sfx.play("destroy")
	var en_name := "?"
	if data.get("card") is CardData:
		en_name = (data["card"] as CardData).card_name
	var en_gain: int = int(data.get("energy", GameEngine.ENDLESS_DARK_ENERGY))
	_say("无尽黑暗：弃掉 %s → 费用 +%d" % [en_name, en_gain])
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 66),
			"text": "弃 %s　费用 +%d" % [en_name, en_gain],
			"col": Color("6a4a9a"), "size": 15, "start": n, "dur": 2000})


func _act_rebirth_pick(data: Dictionary, n: int) -> void:
	# 新生 9148（R222）：玩家选定消失 → 消失飘字 + 随机卡入手的播报
	sfx.play("destroy")
	var rb_name := "?"
	if data.get("card") is CardData:
		rb_name = (data["card"] as CardData).card_name
	var rb_given := String(data.get("given", ""))
	if rb_given != "":
		_say("新生：%s 消失 → 随机一张「%s」加入手牌" % [rb_name, rb_given])
	else:
		_say("新生：%s 消失" % rb_name)
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 66),
			"text": "%s 消失" % rb_name,
			"col": Color("3f8f5f"), "size": 15, "start": n, "dur": 2000})


func _act_revive_recall(data: Dictionary) -> void:
	sfx.play("place")
	var rv_name := "?"
	if data.get("card") is CardData:
		rv_name = (data["card"] as CardData).card_name
	_say("复活术：%s 从弃牌区回到手牌" % rv_name)


func _act_overhaul_recall(data: Dictionary, n: int) -> void:
	sfx.play("place")
	var oh_name := "?"
	if data.get("card") is CardData:
		oh_name = (data["card"] as CardData).card_name
	var oh_hp := int(data.get("hp", 0))
	_say("返修：%s 从弃牌区回到手牌（生命 +%d，本场战斗永久）" % [oh_name, oh_hp])
	_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
			"text": "%s 生命 +%d" % [oh_name, oh_hp],
			"col": Color("8ad4f0"), "start": n, "dur": 2000})


func _act_shadow_step_recall(data: Dictionary) -> void:
	sfx.play("place")
	var ss_name := "?"
	if data.get("card") is CardData:
		ss_name = (data["card"] as CardData).card_name
	_say("暗影步：%s 从弃牌区回到手牌" % ss_name)


func _act_golem() -> void:
	sfx.play("place")
	_say("魔像术：在己方半场召唤一个魔像")


func _act_apprentice(data: Dictionary) -> void:
	var ap_name := "?"
	if data.get("card") is CardData:
		ap_name = (data["card"] as CardData).card_name
	_say("魔法学徒：本回合出牌费用 -1；从卡组取到「%s」" % ap_name)


func _act_aether_roar(data: Dictionary, n: int) -> void:
	# 飓风咆哮（9063）：全体敌方 -N
	sfx.play("spell")
	var ar_dmg := int(data.get("dmg", 0))
	var ar_hits := int(data.get("hits", 0))
	_shake(6.0, 300)
	# R670：B 档素材化 —— 全体伤害落棋盘中心一张大风刃（事件不带格子，
	# 逐格贴会变成「随机几格莫名发光」）。
	_fx_push_pos(FxArt.GALE,
			Vector2(GRID_X + GRID_W / 2.0, GRID_Y + GRID_H / 2.0), n, 700, 250.0)
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 30),
			"text": "飓风咆哮 -%d" % ar_dmg,
			"col": Color("7a3fd0"), "start": n, "dur": 1600, "size": 20})
	_say("飓风咆哮：%d 个敌人各 -%d" % [ar_hits, ar_dmg] if ar_hits > 0
			else "飓风咆哮：场上没有敌人 → 直击敌方 HP -%d" % ar_dmg)


func _act_space_guard(data: Dictionary) -> void:
	# 和风守护（9064）：离己方 HP 最近的敌人被推回去
	sfx.play("spell")
	var sg_name := "?"
	if data.get("card") is CardData:
		sg_name = (data["card"] as CardData).card_name
	_say("和风守护：%s 后退 %d 格" % [sg_name, int(data.get("steps", 2))])


func _act_stoneskin(data: Dictionary) -> void:
	_say("石肤：己方 HP 接下来 %d 次伤害变为 1（累计剩余 %d 次）" % [
			int(data.get("add", 0)), int(data.get("left", 0))])


func _act_stoneskin_hit(data: Dictionary) -> void:
	var sk_left := int(data.get("left", 0))
	# R466：石肤是「这一下打中时才压成 1」→ 飘字跟着撞击帧（否则比拳头早 ≈930ms）
	_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
			"text": "石肤 → 1", "col": Color("6a6a6a"),
			"start": _hit_cue_at(), "dur": 1600, "size": 18})
	_say("石肤：这次伤害变为 1（原本 %d，还剩 %d 次）" % [
			int(data.get("amount", 0)), sk_left])


func _act_fear_projection(data: Dictionary, n: int) -> void:
	# R675：恐惧投射（9229）—— 标记 + 本回合力量 -N；打中已标记才补 8 伤。
	# 引擎一直有发这个事件，界面却没人接，玩家只看得到一行状态栏文字。
	var fp_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var fp_debuff := int(data.get("debuff", 0))
	if fp_cell.x >= 0:
		_floaters.append({"pos": _cell_center(fp_cell) + Vector2(0, -16),
				"sc": _grid_scroll, "text": "%s -%d" % [StatusBadge.word_of(StatusBadge.GLYPH_SWORD), fp_debuff],
				"col": Color("a06ae0"), "start": n, "dur": 1500, "size": 18})
	_say("恐惧投射：本回合力量 -%d（现 %d）" % [fp_debuff,
			int(data.get("power", 0))])


func _act_fear_incarnate(data: Dictionary, n: int) -> void:
	# R675：恐惧化身（9235）—— 被标记的敌人挨打后力量再降（效果区几张就 -几）。
	var fi3_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	if fi3_cell.x >= 0:
		_floaters.append({"pos": _cell_center(fi3_cell) + Vector2(0, -44),
				"sc": _grid_scroll, "text": "恐惧 -%d" % int(data.get("debuff", 0)),
				"col": Color("8f4ad8"), "start": n + 120, "dur": 1400, "size": 17})


func _act_harvest_hit(data: Dictionary) -> void:
	# R675：恐惧收割（9234）计数 —— 本回合第 N 次打中被标记目标，第 3 次发牌。
	var hh_n := int(data.get("count", 0))
	var hh_need := maxi(int(data.get("need", 3)), 1)
	_say("恐惧收割：%d / %d" % [hh_n, hh_need])


func _act_armor_gain(data: Dictionary, n: int) -> void:
	# R675：阿斯克勒庇厄斯（9141）每回合 +16 甲 —— 原来一点画面都没有。
	var ag_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	if ag_cell.x >= 0:
		_fx_push_cell(FxArt.SKILL_ICE, ag_cell, n, 460, 126.0)
		_floaters.append({"pos": _cell_center(ag_cell) + Vector2(0, -34),
				"sc": _grid_scroll, "text": "+%d 护甲" % int(data.get("gained", 0)),
				"col": Color("9fd8f0"), "start": n, "dur": 1200, "size": 16})


func _act_guard_absorb(data: Dictionary) -> void:
	var ga_name := "?"
	if data.get("card") is CardData:
		ga_name = (data["card"] as CardData).card_name
	var ga_cell := data.get("cell", Vector2i(-1, -1)) as Vector2i
	var ga_n: int = int(data.get("amount", 0))
	# R393：与护盾生成器同一处理 —— 等攻击撞击帧，别抢在动画前面
	# ⚠️ R465（用户报「铁栅栏代受的演出依然抢在移动 / 攻击之前」）：
	#    **时刻不能在这里算**。引擎 `attack_hp()` 是「先 `_absorb_by_guard()`
	#    发 guard_absorb → 再 emit `hp`」，这个事件到达时那一下直击 HP 的
	#    攻击动画还没入队 → `_pending_impact_ms()` 只能退回「现在」，
	#    特效于是比滑行（它连滑行都没看）和挥拳都早。
	#    先挂 `at = -1` 排队，由 `_tick_anims()` 在下一帧（这批事件到齐后）定时。
	var ga_pl := engine.state.unit_at(ga_cell) if ga_cell.x >= 0 else null
	# 先撤掉同笔通用受击，再冻结代受。不可清空其它尚未落地的伤害。
	if ga_pl != null and ga_n > 0:
		_fx_claim(ga_cell)
		_freeze_hp(ga_pl, ga_n)
	_delayed.append({"at": -1, "kind": "absorb_fx",
			"data": {"src": Vector2i(-1, -1), "dst": ga_cell, "amount": ga_n, "pl": ga_pl,
			"say": "%s：%s 替我方 HP 承受 %d 点伤害" % [
					str(data.get("how", "守护")), ga_name, ga_n]}})


func _act_echo(data: Dictionary, n: int) -> void:
	# 回响（9102）：每个敌人各吃 2 伤 + 力量 -1（紫色飘字压在卡上）
	sfx.play("spell")
	var ec_name := "?"
	if data.get("card") is CardData:
		ec_name = (data["card"] as CardData).card_name
	var ec_pos := _cell_center(data.get("cell", Vector2i(-1, -1)))
	_bursts.append({"pos": ec_pos, "sc": _grid_scroll, "start": n, "dur": 420,
			"col": Color("8e6cc8"), "big": false})
	_fx_push_cell(FxArt.SKILL_SHADOW, data.get("cell", Vector2i(-1, -1)), n, 480, 140.0)
	_floaters.append({"pos": ec_pos + Vector2(0, -12), "sc": _grid_scroll,
			"text": "回响 -%d / 力量 -%d" % [int(data.get("dmg", 0)),
					int(data.get("amount", 0))],
			"col": Color("6a4aa0"), "start": n, "dur": 1500, "size": 15})
	_say("回响：%s -%d，力量 -%d" % [ec_name, int(data.get("dmg", 0)),
			int(data.get("amount", 0))])


func _act_deep_echo(data: Dictionary, n: int) -> void:
	# R1010 幽深回响（9002）：回合开始按效果区张数打 X 下，每下一记独立。
	# 数字与波纹归 `fx_impact`（那边带 `seg` 逐段错开）；这里只补**施法图 + 音效**，
	# 让每一下都看得出是这张效果卡打的 —— 不再飘字（会和 `-8` 叠成两行）。
	var de_raw = data.get("cell", Vector2i(-1, -1))
	if de_raw is Vector2i and (de_raw as Vector2i).x >= 0:
		var de_cell: Vector2i = de_raw
		sfx.play("spell")
		_fx_push_cell(FxArt.SKILL_SHADOW, de_cell,
				n + int(data.get("seg", 0)) * FX_SEG_HIT_GAP_MS, 480, 140.0)


func _act_dodge(data: Dictionary, n: int) -> void:
	# 闪躲（9103，R846）：敌方单位力量 -X —— 与敲晕 / 威慑同一条降力表现（紫字 + 暗影图）。
	var dd_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var dd_n := int(data.get("amount", 0))
	sfx.play("spell")
	if dd_cell.x >= 0:
		_floaters.append({"pos": _cell_center(dd_cell) + Vector2(0, -6),
				"sc": _grid_scroll, "text": "力量 -%d" % dd_n,
				"col": Color("b06ad0"), "size": 16, "start": n, "dur": 1400})
	_say("闪躲：敌方力量 -%d（本回合已打出 %d 张）" % [dd_n, dd_n])


func _act_finisher(data: Dictionary, n: int) -> void:
	# 收尾（9104）：手卡里仅剩它 → 22 伤（金色大飘字）；平时 6 伤（普通飘字）。
	var fn_last := bool(data.get("last", false))
	var fn_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var fn_pos := _cell_center(fn_cell) if fn_cell.x >= 0 \
			else Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H / 2)
	_fx_push_cell(FxArt.SKILL_SHADOW, fn_cell, n, 520, 138.0)
	_floaters.append({"pos": fn_pos + Vector2(0, -12), "sc": _grid_scroll,
			"text": "收尾 -%d" % int(data.get("dmg", 0)),
			"col": UiTheme.STAT_POWER if fn_last else Color("6a4aa0"),
			"outline": 6 if fn_last else 0,
			"start": n, "dur": 1800 if fn_last else 1400,
			"size": 21 if fn_last else 15})
	if fn_last:
		sfx.play("spell")
		_say("收尾：这是你手卡里仅剩的一张 → %d 点伤害（平时只有 4 点）"
				% int(data.get("dmg", 0)))


func _act_egg_throw(data: Dictionary, n: int) -> void:
	# R856 鸭蛋投手：蛋沿**同一列**飞出去。
	# ⚠️ 没有单独画「抛物线」：`path` 是引擎给的真实落点序列，沿它逐格推一张
	#    `egg_gain`、每格错开 70ms —— 时间差冒充飞行，不必再改 `_draw` 的绘制层。
	#    最后在真正的落脚点补一张大的，玩家能看清「蛋停在哪里」。
	var et_path: Array = data.get("path", [])
	var et_to: Vector2i = data.get("to", Vector2i(-1, -1))
	var et_hit: Vector2i = data.get("hit", Vector2i(-1, -1))
	var et_spill := int(data.get("spilled", 0))
	var et_pierced := str(data.get("pierced", ""))
	for et_i in et_path.size():
		var et_c: Vector2i = et_path[et_i]
		_fx_push_cell(FxArt.EGG_GAIN, et_c, n + et_i * 70, 360, 96.0)
	if et_to.x >= 0:
		_fx_push_cell(FxArt.EGG_GAIN, et_to, n + et_path.size() * 70, 520, 140.0)
	sfx.play("place")
	_shake(2.0, 150)
	var et_msg := "🥚 鸭蛋投手：扔出金鸭蛋"
	if et_hit.x >= 0:
		et_msg += "，撞上第一个单位"
	if et_spill > 0:
		et_msg += "，%d 点穿到 HP" % et_spill
		if et_pierced != "":
			et_msg += "（打穿的是 %s）" % et_pierced
	_say(et_msg)
	queue_redraw()


func _act_egg_fury(data: Dictionary, n: int) -> void:
	# R856 无蛋形态：每个自己回合开始力量 +3。飘字写在投手头顶，
	# 让「它正在变强」这件事看得见 —— 否则玩家只会觉得莫名其妙越打越疼。
	var ef_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var ef_amt := int(data.get("amount", 0))
	if ef_cell.x >= 0:
		_fx_push_cell(FxArt.EGG_GAIN, ef_cell, n, 600, 124.0)
		_floaters.append({"pos": _cell_center(ef_cell) + Vector2(0, -34),
			"sc": _grid_scroll, "text": "力量 +%d" % ef_amt,
			"col": Color("ffcf4a"), "start": n, "dur": 1500})
	_say("🥚 鸭蛋投手：没有蛋了 → 力量 +%d（现 %d）" % [ef_amt, int(data.get("power", 0))])
	queue_redraw()


func _act_egg_break(data: Dictionary, n: int) -> void:
	# R856 金鸭蛋被打碎 —— 店长要的那个「重新获得金鸭蛋」特殊演出就在这里。
	# ⚠️ 光爆落在**投手脚下**（`pitcher`），不是蛋碎的位置：玩家要看懂的是
	#    「它又拿到蛋了」。
	# R944：**退回后排不在这里演** —— 换位已改成玩家回合开始才结算
	#    （`egg_relocate` 事件），这里若还写「并退回后排」就是骗人。
	var eb_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var eb_pit: Vector2i = data.get("pitcher", Vector2i(-1, -1))
	var eb_egg: Vector2i = data.get("egg", Vector2i(-1, -1))
	if eb_cell.x >= 0:
		_fx_push_cell(FxArt.BLAST, eb_cell, n, 380, 118.0)
	if eb_pit.x >= 0:
		_fx_push_cell(FxArt.EGG_GAIN, eb_pit, n + 180, 900, 210.0)
		_floaters.append({"pos": _cell_center(eb_pit) + Vector2(0, -44),
			"sc": _grid_scroll, "text": "重新获得金鸭蛋",
			"col": Color("ffd45e"), "outline": 6, "size": 19,
			"start": n + 180, "dur": 1900})
	sfx.play("spell")
	var eb_msg := "🥚 金鸭蛋破碎"
	if data.get("card") is CardData:
		eb_msg += "：你获得一张随机史诗卡「%s」" % (data["card"] as CardData).card_name
	if eb_pit.x >= 0:
		eb_msg += "；鸭蛋投手重新获得金鸭蛋"
		if eb_egg.x >= 0:
			eb_msg += "（下个我方回合开始才退回后排）"
	_say(eb_msg)
	queue_redraw()



func _act_egg_reset(data: Dictionary, n: int) -> void:
	# R1020：金鸭蛋不在投手正前方 → 这一轮先把蛋摆回炮位，且**不能扔蛋**，
	# 只能常规攻击。不播「扔出」的抛物线：这里蛋只是被搬回面前，没有任何伤害。
	var es_to: Vector2i = data.get("to", Vector2i(-1, -1))
	var es_from: Vector2i = data.get("from", Vector2i(-1, -1))
	if es_to.x >= 0:
		_fx_push_cell(FxArt.EGG_GAIN, es_to, n, 520, 122.0)
	if es_from.x >= 0:
		_fx_push_cell(FxArt.EGG_GAIN, es_from, n, 300, 74.0)
	sfx.play("place")
	_say("🥚 鸭蛋投手：金鸭蛋不在正前方 → 先摆回炮位（本轮只能常规攻击）")
	queue_redraw()



func _act_egg_relocate(data: Dictionary, n: int) -> void:
	# R944：蛋碎后的随机换位挪到了**玩家回合开始**，这里单独播一句 ——
	# 否则玩家只看到敌方投手在原地莫名挪了一列。
	var er_pit: Vector2i = data.get("pitcher", Vector2i(-1, -1))
	if bool(data.get("moved", false)) and er_pit.x >= 0:
		_fx_push_cell(FxArt.EGG_GAIN, er_pit, n, 700, 150.0)
		_floaters.append({"pos": _cell_center(er_pit) + Vector2(0, -44),
			"sc": _grid_scroll, "text": "退回后排",
			"col": Color("ffd45e"), "outline": 6, "size": 17,
			"start": n, "dur": 1500})
		_say("🥚 鸭蛋投手：回合开始，带着金鸭蛋重新摆回后排炮位")
		queue_redraw()



func _act_egg_token(data: Dictionary) -> void:
	sfx.play("place")
	var eg_name := "?"
	if data.get("card") is CardData:
		eg_name = (data["card"] as CardData).card_name
	_say("鸭窝：一张「%s」加入手卡" % eg_name)


func _act_aether_guard(data: Dictionary) -> void:
	_say("大树守卫：效果区 %d 张效果卡 → +%d 力量、+%d 生命" % [
			int(data.get("n", 0)), int(data.get("n", 0)), 2 * int(data.get("n", 0))])


func _act_water_element(data: Dictionary) -> void:
	var wv_name := "漩涡"
	if data.get("card") is CardData:
		wv_name = (data["card"] as CardData).card_name
	_say("水元素：将一张「%s」加入手卡" % wv_name)


func _act_duck_mother(data: Dictionary) -> void:
	_say("鸭妈妈：两侧共召唤 %d 只「小鸭」" % int(data.get("count", 0)))


func _act_duckling(data: Dictionary) -> void:
	var dk_name := ""
	if data.get("card") is CardData:
		dk_name = (data["card"] as CardData).card_name
	if dk_name == "":
		_say("小鸭：手卡没有效果卡 → 落空")
	else:
		_say("小鸭：手卡「%s」费用 -1" % dk_name)


func _act_owl_fetch(data: Dictionary) -> void:
	var ow_name := "?"
	if data.get("card") is CardData:
		ow_name = (data["card"] as CardData).card_name
	_say("猫头鹰：从卡组取到效果卡「%s」" % ow_name)


func _act_iron_fence(data: Dictionary) -> void:
	var if_name := "铁栅栏"
	if data.get("card") is CardData:
		if_name = (data["card"] as CardData).card_name
	_say("坚固围栏：召唤%s，它替你的 HP 承受伤害" % if_name)


func _act_knight_grow(data: Dictionary, grow_at: int) -> void:
	var kg_name := "鸭子骑士"
	if data.get("card") is CardData:
		kg_name = (data["card"] as CardData).card_name
	var kg_center := _cell_center(data["cell"]) if data.has("cell") \
			else Vector2(HAND_CX, OWN_HAND_Y - 30)
	# R459：`start` 走 `grow_at`（= 命中 + 破灭留帧 + 呼吸），不再是 `_now()`。
	# 否则这条「+2 攻」比自己的拳头还早 900 多毫秒冒出来，看起来像先加工再打人。
	_floaters.append({"pos": kg_center + Vector2(0, -24), "sc": _grid_scroll,
			"text": "+%d 攻" % int(data.get("amount", 0)),
			"col": UiTheme.STATE_TAUNT, "start": grow_at, "dur": 1500, "size": 20})
	_say("%s 击杀敌人 → 攻击力 +%d（当前 %d）" % [
			kg_name, int(data.get("amount", 0)), int(data.get("power", 0))])


func _act_knight_sword(data: Dictionary) -> void:
	# 骑士剑（6053，R383）：本场第一次击杀 → 己方盟友 +1 力量、技能伤害 +1（R634 起）。
	# 数值取事件里的 `amount` / `spell`（引擎常量），界面不写死。
	# 只有这一次机会，玩家必须看见 —— 否则道具生效了屏幕上什么都没有。
	_say("骑士剑：首次击杀 → 己方盟友 +%d 力量、技能伤害 +%d（本场战斗持续）"
			% [int(data.get("amount", 0)), int(data.get("spell", 0))])


func _act_deterrence(data: Dictionary, n: int) -> void:
	# 威慑（9057）：立即生效 —— 飘字 + 卡面力量当场变化（持续到下个自己回合开始）
	var dt_center := _cell_center(data["cell"]) if data.has("cell") \
			else Vector2(WINDOW_W / 2, GRID_Y + 40)
	var dt_name := "敌人"
	if data.get("card") is CardData:
		dt_name = (data["card"] as CardData).card_name
	_floaters.append({"pos": dt_center + Vector2(0, -24), "sc": _grid_scroll,
			"text": "威慑 -%d 攻" % int(data.get("amount", 0)),
			"col": Color("b0392f"), "start": n, "dur": 1600, "size": 20})
	_say("威慑：%s 力量 -%d，持续到你下个回合开始（当前 %d）" % [
			dt_name, int(data.get("amount", 0)), int(data.get("power", 0))])


func _act_heph_grow(data: Dictionary, n: int) -> void:
	# 锻造（9135，R150）：连续 3 个我方回合没击杀 → 力 +1 / 程 +1。
	# 此前触发瞬间只有引擎日志与「锻 N/3」徽标 —— 画面是哑的；P2-13 统一进跳动。
	var hg_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var hg_name := "赫菲斯托斯"
	if data.get("card") is CardData:
		hg_name = (data["card"] as CardData).card_name
	if hg_cell.x >= 0:
		_floaters.append({"pos": _cell_center(hg_cell) + Vector2(0, -24), "sc": _grid_scroll,
				"text": "锻造 +1 攻 +1 程", "col": UiTheme.STATE_TAUNT,
				"start": n, "dur": 1600, "size": 18})
	_say("%s 锻造：空转 %d 回合 → 力量 +1 / 射程 +1（现 %d 攻 %d 程）" % [
			hg_name, int(data.get("period", 1)),
			int(data.get("power", 0)), int(data.get("range", 0))])


func _act_night_grow(data: Dictionary, n: int) -> void:
	var ng_center := _cell_center(data["cell"]) if data.has("cell") \
			else Vector2(WINDOW_W / 2, GRID_Y + 40)
	var ng_name := "夜鸭"
	if data.get("card") is CardData:
		ng_name = (data["card"] as CardData).card_name
	_floaters.append({"pos": ng_center + Vector2(0, -24), "sc": _grid_scroll,
			"text": "夜行 +%d 攻" % int(data.get("amount", 0)),
			"col": UiTheme.STATE_TAUNT, "start": n, "dur": 1500, "size": 18})
	_say("%s 夜行：回合开始力量 +%d（当前 %d）" % [
			ng_name, int(data.get("amount", 0)), int(data.get("power", 0))])


func _act_mage_grow(data: Dictionary, n: int) -> void:
	# 精进（白魔法师 9021）：每个自己的回合开始力量 +1（永久累计，无前置条件）
	var mg_center := _cell_center(data["cell"]) if data.has("cell") \
			else Vector2(WINDOW_W / 2, GRID_Y + 40)
	var mg_name := "白魔法师"
	if data.get("card") is CardData:
		mg_name = (data["card"] as CardData).card_name
	_floaters.append({"pos": mg_center + Vector2(0, -24), "sc": _grid_scroll,
			"text": "精进 +%d 攻" % int(data.get("amount", 0)),
			"col": UiTheme.STATE_TAUNT, "start": n, "dur": 1500, "size": 18})
	_say("%s 精进：回合开始力量 +%d（当前 %d）" % [
		mg_name, int(data.get("amount", 0)), int(data.get("power", 0))])


func _act_familiar_grow(data: Dictionary, n: int) -> void:
	# 使魔之力（9115，R60）：回合开始带「使魔」trait 的单位力量 +1（永久）
	var fg_center := _cell_center(data["cell"]) if data.has("cell") \
			else Vector2(WINDOW_W / 2, GRID_Y + 40)
	var fg_name := "使魔鸭子"
	if data.get("card") is CardData:
		fg_name = (data["card"] as CardData).card_name
	_floaters.append({"pos": fg_center + Vector2(0, -24), "sc": _grid_scroll,
			"text": "使魔 +%d 攻" % int(data.get("amount", 0)),
			"col": Color("b06ad6"), "start": n, "dur": 1500, "size": 18})
	_say("%s 使魔之力：回合开始力量 +%d（当前 %d）" % [
		fg_name, int(data.get("amount", 0)), int(data.get("power", 0))])


func _act_enemy_growth(data: Dictionary) -> void:
	_floaters.append({"pos": Vector2(WINDOW_W / 2, GRID_Y - 16),
			"text": "敌方攻击力 %+d" % int(data.get("stacks", 0)),
			"col": UiTheme.SIDE_FOE, "start": _now(), "dur": 1800, "size": 20})
	_say("关卡成长：敌方 %d 个单位攻击力 %+d" % [
			int(data.get("count", 0)), int(data.get("stacks", 0))])


func _act_self_heal(data: Dictionary, n: int) -> void:
	_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30),
			"text": "+%d" % int(data.get("healed", 0)),
			"col": Color("2a9d55"), "start": n, "dur": 1800, "size": 22})
	var _sh := int(data.get("healed", 0))
	var _ph := int(data.get("peach", 0))
	var _src := "自愈 + 黄桃罐头" if _ph > 0 and _sh > _ph\
		else ("黄桃罐头" if _ph > 0 else "自愈")
	_say("%s：战斗结束回复 %d 点生命（剩余 %d）" % [
			_src, _sh, int(data.get("hp", 0))])
	if int(data.get("max_gain", 0)) > 0:
		_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 54),
				"text": "最大生命 +%d" % int(data.get("max_gain", 0)),
				"col": Color("a9b83c"), "start": n, "dur": 2000, "size": 18})
		_say("黄桃罐头：最大生命 +%d" % int(data.get("max_gain", 0)))


func _act_destroy(data: Dictionary, n: int) -> void:
	var cell: Vector2i = data["cell"]
	var center := _cell_center(cell)
	# 若这是一次攻击动画的目标：等弹体命中后再演出击破，
	# 否则会出现「卡牌先消失、伤害数字后出现」的时序倒错。
	# R466：优先按**格**匹配（`dst_cell`）—— 像素中心里烘了入库时的滚动量，
	# 棋盘滚过之后 `(a["dst"] == center)` 永远不成立，等于没有这道保护。
	var delay_ms := 0
	for a: Dictionary in _attacks.values():
		var a_hit := false
		if a.has("dst_cell"):
			a_hit = (a["dst_cell"] as Vector2i) == cell
		else:
			a_hit = (a["dst"] as Vector2) == center
		if a_hit:
			delay_ms = maxi(delay_ms,
					int(a["start"]) + int(ATK_IMPACT_T * int(a["dur"])) - n)
	# 无论哪种死法，都让这张卡在原位多留一小会儿：
	# 命中瞬间先闪红/掉血，稍后卡片才真正消失并播击破。
	# R430：被流星砸死的单位 —— 等那一颗**落地**再演击破。
	#（原来只认 `_attacks` 里的弹体，流星走自己的通道 →「星还在天上、卡先炸开」。）
	var mw := _meteor_land_for(center)
	if mw > 0:
		delay_ms = maxi(delay_ms, mw - n)
	# R431：被舰炮光柱打死的单位同理 —— 等光柱落到这一列再演击破
	#（它的伤害数字已经被拉到光柱落地那一刻，卡不能提前炸）。
	var bw := _naval_beam_land_for(cell)
	if bw > 0:
		delay_ms = maxi(delay_ms, bw - n)
	# R449：被充能巨炮点名的单位同理 —— 等激光落到这一格再演击破
	var cw := _cannon_beam_land_for(cell)
	if cw > 0:
		delay_ms = maxi(delay_ms, cw - n)
	# R433：被飞刀扎死的单位同理 —— 等那一刀落地再演击破
	var kw := _knife_land_for(center)
	if kw > 0:
		delay_ms = maxi(delay_ms, kw - n)
	# R460：被移动触发的伤害打死（踩场地 / 撞冰面）→ 等那几步滑完再击破。
	# ⚠️ 这里不能读 `unit_at(cell)`：引擎已经 `board.erase(cell)` 了，
	#    要拿 emit 里带的 `placement` 才查得到 `_slides`。
	var dd_pl = data.get("placement")
	if dd_pl != null and _slides.has(dd_pl):
		var dd_s: Dictionary = _slides[dd_pl]
		if int(dd_s.get("dur", 0)) <= 5000:
			delay_ms = maxi(delay_ms,
					int(dd_s.start) + int(dd_s.dur) - n)
	# 多段伤害与连续攻击按目标实例等待，避免击破先于最后一击。
	if dd_pl != null:
		for pending: Dictionary in _delayed:
			var hit_data: Dictionary = pending.data
			if hit_data.get("def") == dd_pl or hit_data.get("pl") == dd_pl:
				delay_ms = maxi(delay_ms, int(pending.at) - n)
	var hide_at := n + delay_ms + DESTROY_HOLD_MS
	_dying.append({"cell": cell, "card": data["card"],
			"p": data.get("placement"), "hide_at": hide_at})
	_delayed.append({"at": hide_at, "kind": "destroy_fx",
			"data": {"center": center, "sc": _grid_scroll,
					"card": data["card"], "cell": cell, "victim": dd_pl}})
	# R360：死亡（辅助刃回手 / 生命循环 / 送葬抽牌…）等**自己那张卡**的击破演出
	# 过去再结算 —— 卡抹掉 + 白闪 + 大爆点之后 `DEATH_SETTLE_DELAY_MS`。
	# 这里只给闹钟，结不结算由引擎的队列说了算（联机不开队列 → 空操作）。
	_delayed.append({"at": hide_at + DEATH_SETTLE_DELAY_MS,
			"kind": "death_effects", "data": {"cell": cell, "victim": dd_pl}})


func _act_funeral(data: Dictionary, n: int) -> void:
	# R327 送葬（9175）：**任意一方**单位被破坏 → 抽 1 张卡。抽牌本身有手牌动画，
	# 这里只在手牌上方飘一句「送葬 +N 张」，让玩家知道这张牌是**效果卡**给的。
	var fn_drawn := int(data.get("drawn", 0))
	if fn_drawn > 0:
		_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 62),
				"text": "送葬 +%d 张" % fn_drawn,
				"col": UiTheme.KIND_EFFECT, "start": n, "dur": 1600, "size": 20})


func _act_blast(data: Dictionary, n: int) -> void:
	# 爆炎鸭死亡 / 爆炸陷阱（R50）：尸体周围四格炸出的火焰（不分敌我）—— 同特效同源。
	# 起播稍微延后一点，读起来就是「先倒下 → 再爆开」。
	sfx.play("destroy")
	# R466：爆炸场地是「走进来」踩响的 —— 火焰等那几步滑完再炸。
	# 爆炎鸭死亡同样走这里，那时没有滑行 → `maxi` 取回原来的 n + 120。
	var bwhen := maxi(n + 120, _hit_cue_at(data.get("center", Vector2i(-1, -1)) as Vector2i))
	for c2 in data.get("cells", []):
		_bursts.append({"pos": _cell_center(c2 as Vector2i), "sc": _grid_scroll, "start": bwhen,
				"dur": 620, "col": Color("ff8a3d"), "big": true})
	# R670：四格爆炸补一张素材图（原来只有 620ms 的程序化橙色爆点）。
	var b_center: Vector2i = data["center"]
	_fx_push_cell(FxArt.BLAST, b_center, bwhen, 700, 200.0)
	var blast_center := _cell_center(data["center"])
	_floaters.append({"pos": blast_center + Vector2(0, -18), "sc": _grid_scroll,
			"text": "%s -%d" % [str(data["card"].card_name), int(data.get("amount", 0))],
			"col": Color("d84a12"), "start": bwhen, "dur": 1400, "size": 20})
	_shake(8.0, 360)
	_say("💥 %s 死亡爆炸：周围四格各 -%d" % [
			str(data["card"].card_name), int(data.get("amount", 0))])


func _act_mine_blast(data: Dictionary, n: int) -> void:
	# R493 压感地雷（9219 / 机械之心 · 普通工事）：生命为负时死亡 →
	# **敌方所有单位**各吃「低于 0 的那部分」伤害。特效与爆炎鸭同源，
	# 只有文案 / 范围不同（不是「周围四格」）。
	sfx.play("destroy")
	var mb_when := maxi(n + 120,
			_hit_cue_at(data.get("center", Vector2i(-1, -1)) as Vector2i))
	for mb_c in data.get("cells", []):
		_bursts.append({"pos": _cell_center(mb_c as Vector2i), "sc": _grid_scroll,
				"start": mb_when, "dur": 620, "col": Color("ffb03a"), "big": true})
	# R670：与 blast 同口径 —— 程序化爆点保留，素材图叠在上面。
	var mb_center: Vector2i = data["center"]
	_fx_push_cell(FxArt.BLAST, mb_center, mb_when, 700, 200.0)
	_floaters.append({"pos": _cell_center(data["center"]) + Vector2(0, -18),
			"sc": _grid_scroll,
			"text": "%s -%d" % [str(data["card"].card_name), int(data.get("amount", 0))],
			"col": Color("d84a12"), "start": mb_when, "dur": 1400, "size": 20})
	_shake(8.0, 360)
	_say("💥 %s：引爆，敌方所有单位各 -%d" % [
			str(data["card"].card_name), int(data.get("amount", 0))])


func _act_frozen(data: Dictionary, n: int) -> void:
	# 冰封（R68）：寒冰箭 9011 / 冰冻术士战吼 / 冻结陷阱 8013 的**唯一**施加特效。
	# 判据与常驻光环同源（引擎的 Placement.frozen），这里只演「施加的那一下」。
	# R460：施加源可能是「走进冰面 / 冰霜陷阱」→ 等滑行落地再冻结
	#（技能施加时该单位没在滑，`_slide_floor_at` 返回 0，行为不变）。
	var fz_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var fz_at := maxi(n, _slide_floor_at(fz_cell)) if fz_cell.x >= 0 else n
	var fz_pos := _cell_center(fz_cell)
	_bursts.append({"pos": fz_pos, "sc": _grid_scroll, "start": fz_at, "dur": 620,
			"col": Color("9ad8ff"), "big": false})
	_bursts.append({"pos": fz_pos, "sc": _grid_scroll, "start": fz_at + 90, "dur": 520,
			"col": Color("e8f6ff"), "big": false})
	_floaters.append({"pos": fz_pos + Vector2(0, -14), "sc": _grid_scroll, "text": StatusBadge.word_of(StatusBadge.GLYPH_ICE),
			"col": Color("2b6fb3"), "start": fz_at, "dur": 1500, "size": 20})
	_say("❄ %s 被冰封：下回合不能行动" % str(data.get("name", "")))


func _act_stun(data: Dictionary, n: int) -> void:
	# R341 惊奇盒子（9179）：攻击者被眩晕 —— 金黄爆点 + 「眩晕」飘字。
	# 常驻标记见 `_draw_stun_aura()`（R654 补：此前卡面 / 悬停都没有，只有这一下飘字）。
	# R460：同上 —— 眩晕也可能由「撞上场地」产生，等滑行落地
	var st_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var st_at := maxi(n, _slide_floor_at(st_cell)) if st_cell.x >= 0 else n
	var st_pos := _cell_center(st_cell)
	_bursts.append({"pos": st_pos, "sc": _grid_scroll, "start": st_at, "dur": 560,
			"col": Color("f0c040"), "big": false})
	_floaters.append({"pos": st_pos + Vector2(0, -14), "sc": _grid_scroll,
			"text": StatusBadge.word_of(StatusBadge.GLYPH_STAR), "col": Color("8a6d1f"), "start": st_at, "dur": 1500, "size": 20})
	_say("💫 %s 被眩晕：下回合不能行动" % str(data.get("name", "")))


func _act_field_place(data: Dictionary, n: int) -> void:
	# 场地卡（R74）放置：斜纹格亮一下 + 提示挂在哪一格
	var fp_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var fp_pos := _cell_center(fp_cell)
	var fp_persist := GameEngine.is_persistent_field(data.get("card", null) as CardData)
	# 持续型场地（R83）用冷色 + 「持续生效」字样，别用一次性场地的「场地就位」。
	var fp_col := COL_FIELD_PERSIST if fp_persist else (
			COL_FIELD_SELF if str(data.get("side", GameEngine.SIDE_SELF)) == GameEngine.SIDE_SELF
			else COL_FIELD_FOE)
	var fp_text := "持续生效" if fp_persist else "场地就位"
	_floaters.append({"pos": fp_pos + Vector2(0, -6), "sc": _grid_scroll,
			"text": fp_text,
			"col": fp_col, "start": n, "dur": 1200, "size": 15})
	_bursts.append({"pos": fp_pos, "sc": _grid_scroll, "start": n, "dur": 420,
		"col": fp_col, "big": false})
	if fp_persist:
		# 持续型场地（R83 清泉 / R88 维修间·改造工厂）：不会因经过而触发 →
		# 别说「移动经过时触发」，否则玩家会以为敌人走过去就把它引爆了。
		# 同样要**按生效对象分文案**：「友」的话明说只治自己人。
		var fpc := data.get("card", null) as CardData
		var fp_who := "只对自己的单位生效"
		if GameEngine.field_aim(fpc) == GameEngine.FIELD_AIM_ALLY:
			fp_who = "只对自己的单位生效"
		else:
			fp_who = "敌我双方都算"
		var fp_what := "站在这里的单位在自己回合结束时回血"
		if fpc.traits.has(GameEngine.PERSIST_UPGRADE_TRAIT):
			fp_what = "每回合获得改造 +1 力 / +1 血（可无限叠）"
		_say("%s → %s（持续生效：%s，%s）" % [
			fpc.card_name, fp_cell, fp_what, fp_who])
	else:
		_say("%s → %s（敌人移动经过时触发并停止移动）" % [
			str((data.get("card", null) as CardData).card_name), fp_cell])


func _act_fountain(data: Dictionary, n: int) -> void:
	# 持续型场地回血（清泉 8028 / 维修间 8036，R88）：自己回合结束时给站着的单位回血
	# → 该格飘字。`field` 带场地名（维修间与清泉共用这个事件）。
	sfx.play("heal")
	var fo_pos := _cell_center(data.get("cell", Vector2i(-1, -1)))
	_floaters.append({"pos": fo_pos, "sc": _grid_scroll, "text": "+%d" % int(data.get("amount", 0)),
			"col": COL_FIELD_PERSIST, "start": n, "dur": 1400, "size": 18})


func _act_charge(data: Dictionary, n: int) -> void:
	# 蓄力（9085）：攒一层 —— 下一张技能生效 N+1 次（金色提示，压在技能结算飘字上方）
	sfx.play("spell")
	var ch_n: int = int(data.get("count", 0))
	_say("⚡ 蓄力 ×%d：下一张技能生效 %d 次" % [ch_n, ch_n + 1])
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y - 62),
			"text": "蓄力 ×%d → 下一张技能生效 %d 次" % [ch_n, ch_n + 1],
			"col": UiTheme.STAT_POWER, "size": 16, "outline": 6,
			"start": n, "dur": 2200})


func _act_bear_heal(data: Dictionary, n: int) -> void:
	# 熊（8004）发动回春：绿色爆点 + 「+N」飘字
	sfx.play("place")
	var bh_pos := _cell_center(data.get("cell", Vector2i(-1, -1)))
	_bursts.append({"pos": bh_pos, "sc": _grid_scroll, "start": n, "dur": 520,
			"col": Color("4caf50"), "big": false})
	_floaters.append({"pos": bh_pos + Vector2(0, -12), "sc": _grid_scroll,
			"text": "回春 +%d" % int(data.get("amount", 0)),
			"col": UiTheme.KIND_EFFECT, "start": n, "dur": 1400, "size": 18})
	_say("❦ %s 发动回春：回复 %d 点生命，之后横置" % [
			str(data.get("name", "熊")), int(data.get("amount", 0))])


func _act_assemble_active(data: Dictionary, n: int) -> void:
	# R589：组合产物的「主动发动」（上半扳机 = active）。与回春同样式，
	# 但台词不写具体效果 —— 效果由玩家组合出来的动作决定，可能根本不是回血。
	sfx.play("place")
	var aa_pos := _cell_center(data.get("cell", Vector2i(-1, -1)))
	_bursts.append({"pos": aa_pos, "sc": _grid_scroll, "start": n, "dur": 520,
			"col": Color("4caf50"), "big": false})
	var aa_amt := int(data.get("amount", 0))
	if aa_amt != 0:
		_floaters.append({"pos": aa_pos + Vector2(0, -12), "sc": _grid_scroll,
				"text": "主动发动 +%d" % aa_amt, "col": UiTheme.KIND_EFFECT,
				"start": n, "dur": 1400, "size": 18})
	_say("❦ %s 主动发动，之后横置" % str(data.get("name", "组合产物")))


func _act_wild_form_guard(data: Dictionary) -> void:
	# 荒野形态（6022，R60 重做）：每场第一次我方 HP 被普通攻击打中 →
	# 这次伤害 -4（最少 1）+ 对攻击者反伤 4。
	# R466：减伤 / 反伤都是「这一下打中时」才发生的 → 等撞击帧（cell 传的是**攻击者**
	# 那一格，滑行中的话再叠滑行落地）。
	var wg_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var wg_at := _hit_cue_at(wg_cell)
	var wg_pos := _cell_center(wg_cell)
	_bursts.append({"pos": wg_pos, "sc": _grid_scroll, "start": wg_at, "dur": 560,
			"col": Color("4caf50"), "big": true})
	_floaters.append({"pos": wg_pos + Vector2(0, -30), "sc": _grid_scroll,
			"text": "荒野形态 减伤 %d" % int(data.get("reduced", 0)),
			"col": Color("7fd18a"), "start": wg_at, "dur": 1500, "size": 17})
	_floaters.append({"pos": wg_pos + Vector2(0, -8), "sc": _grid_scroll,
			"text": "反伤 %d" % int(data.get("amount", 0)),
			"col": Color("e07a6a"), "start": wg_at, "dur": 1500, "size": 19})
	_say("❦ 荒野形态（每场第一次）：我方伤害 -%d，并对 %s 造成 %d 点伤害" % [
			int(data.get("reduced", 0)), str(data.get("name", "敌人")),
			int(data.get("amount", 0))])


func _act_phantom_cloak(data: Dictionary, n: int) -> void:
	# 幻影斗篷（6023，暗影刺客角色道具）：R60 起每使用**两张**牌 → 随机敌方单位力量 -1
	var pc_pos := _cell_center(data.get("cell", Vector2i(-1, -1)))
	_bursts.append({"pos": pc_pos, "sc": _grid_scroll, "start": n, "dur": 420,
			"col": Color("7e57c2"), "big": false})
	_floaters.append({"pos": pc_pos + Vector2(0, -12), "sc": _grid_scroll,
			"text": "幻影斗篷 力量 -%d" % int(data.get("amount", 0)),
			"col": Color("5e35b1"), "start": n, "dur": 1400, "size": 17})
	_say("❧ 幻影斗篷：本回合每用一张牌 → %s 力量 -%d（当前 %d）" % [
			str(data.get("name", "敌人")), int(data.get("amount", 0)),
			int(data.get("power", 0))])


func _act_knife_fly(data: Dictionary, n: int) -> void:
	# R433：弹跳飞刀（9160）—— 主刀 + 每一跳排成一条飞行链。
	# 引擎同步算完所有伤害，这里只排「飞」的节奏；伤害数字 / 掉血 / 闪红由
	# `_fx_retime_hit` 把那一格的通用受击**推迟到刀落地那一刻**。
	# ⚠️ 不能像 `_fx_unqueue_hit` 那样删掉 —— 删了会连已冻结的生命数字
	#    和捕获的 Placement 一起丢，血条就永远停在旧数字上。
	var kf_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	if kf_cell.x >= 0:
		var kf_to := _cell_center(kf_cell)
		# 第一刀没有「上一个目标」→ 从手牌方向（棋盘下方）甩出去
		var kf_from := Vector2(GRID_X + GRID_W * 0.5, GRID_Y + GRID_H + 26.0)
		var kf_prev: Variant = data.get("prev")
		if kf_prev is Vector2i and (kf_prev as Vector2i).x >= 0:
			kf_from = _cell_center(kf_prev)
		var kf_idx := maxi(0, int(data.get("idx", 0)))
		var kf_land := n + KNIFE_FLY_MS
		if kf_idx > 0:
			kf_land = maxi(kf_land, _knife_last_at + KNIFE_GAP_MS)
		_knife_last_at = kf_land
		_knives.append({"start": kf_land - KNIFE_FLY_MS, "land": kf_land,
				"from": kf_from, "to": kf_to, "sc": _grid_scroll, "seed": kf_idx})
		_fx_retime_hit(kf_cell, kf_land)
		_delayed.append({"at": kf_land, "kind": "knife_land",
				"data": {"pos": kf_to, "sc": _grid_scroll, "idx": kf_idx}})


func _act_meteor(data: Dictionary, n: int) -> void:
	# R430：流星雨（9083）—— **逐颗落下**。引擎是同步把这 X 颗一次算完的，
	# 所以节奏只能在这里排：按 idx 依次错开落地时刻，飞行段先画出来，
	# 爆点 / 飘字 / 掉血一律等到**这颗落地那一帧**（见 `_apply_delayed` 的 meteor_land）。
	var m_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	_fx_unqueue_hit(m_cell, "流星雨")
	var m_dmg := int(data.get("dmg", 0))
	var m_idx := maxi(0, int(data.get("idx", 0)))
	var m_total := maxi(1, int(data.get("total", 1)))
	var m_to_hp := bool(data.get("to_hp", false))
	var m_side := str(data.get("side", ""))
	# 颗间间隔：X 越大排得越紧，一整批压在 METEOR_BATCH_MS 附近
	var m_gap := METEOR_GAP_MAX
	if m_total > 1:
		m_gap = clampi(int(float(METEOR_BATCH_MS) / float(m_total - 1)),
				METEOR_GAP_MIN, METEOR_GAP_MAX)
	# 落地时刻：第一颗 = 现在 + 飞行时长；之后 = 上一颗落地 + 间隔
	#（间隔短于飞行时长时空中会同时有 2~3 颗 —— X 大时正好读成「密集流星雨」）
	var m_land := n + METEOR_FLY_MS
	if m_idx > 0:
		m_land = maxi(m_land, _meteor_land_at + m_gap)
	_meteor_land_at = m_land
	# 落点：直击 HP 时贴横幅那一行（引擎给的 cell 只是行中央的占位）
	var m_to := Vector2(GRID_X + GRID_W / 2, GRID_Y - 36)
	if m_to_hp:
		m_to = Vector2(GRID_X + GRID_W / 2,
				GRID_Y + 22.0 if m_side == GameEngine.SIDE_SELF
				else GRID_Y + GRID_H - 20.0)
	elif m_cell.x >= 0:
		m_to = _cell_center(m_cell)
	# 起点：画面正上方外（⭐ R430 实测两轮之后的口径）——
	# 落点在最上排（y≈110），棋盘遮罩会把上方一切裁掉，所以流星**画在遮罩之上**
	# （见 _draw 里的调用位置），起点也就直接放到屏幕外，整段落下来都看得见。
	# 按颗序微移，避免一整批叠成同一条线。
	# ⚠️ 起点别写太远：从 -300px 起算时，屏幕内那 140px 只占飞行的三成，
	# 加上加速曲线 → 星几乎是在屏幕外走完、最后一瞬才露头（实测两轮都是这毛病）。
	# 屏幕顶端上方一丁点（-30px）最稳：整段下坠都看得见，又不至于糊住顶栏太久。
	var m_from := Vector2(maxf(m_to.x - 58.0 - float(m_idx % 3) * 12.0, GRID_X + 10.0),
			-30.0 - float(m_idx % 2) * 16.0)
	_meteors.append({"start": m_land - METEOR_FLY_MS, "land": m_land,
			"from": m_from, "to": m_to, "sc": _grid_scroll, "seed": m_idx})
	# 卡面 / 横幅数字冻结在这一颗落地之前（否则 X 颗一打出，血条一次掉完）
	if m_dmg > 0:
		if m_to_hp:
			_freeze_hp("hp_opp" if m_side == GameEngine.SIDE_SELF else "hp_self", m_dmg)
		else:
			var m_pl: Variant = data.get("unit")
			if m_pl != null and is_instance_valid(m_pl):
				_freeze_hp(m_pl, m_dmg)
	_delayed.append({"at": m_land, "kind": "meteor_land",
			"data": {"cell": m_cell, "pos": m_to, "sc": _grid_scroll, "dmg": m_dmg,
					"pl": data.get("unit"), "to_hp": m_to_hp, "side": m_side,
					"idx": m_idx}})


func _act_fire_wall(data: Dictionary, n: int) -> void:
	# 火墙术（9084）：整行燃起 —— 三格同时起火 + 一行提示
	sfx.play("spell")
	var fw_row2: int = int(data.get("row", -1))
	for fw_col in FieldState.BOARD_COLS:
		_bursts.append({"pos": _cell_center(Vector2i(fw_row2, fw_col)), "sc": _grid_scroll,
				"start": n, "dur": 620, "col": Color("ff8a3d"), "big": false})
	_shake(6.0, 300)
	var fw_name := "火墙术"
	if data.get("card") is CardData:
		fw_name = (data["card"] as CardData).card_name
	# R387：经过灼烧与单位上限都跟着**这张卡的实际伤害**走（附魔 / 鸭之眼 …），
	# 所以读事件里带出来的值，不再写死在常量上。
	_say("🔥 %s：第 %d 行燃起火墙（经过者 -%d，同一单位上限 %d）" % [
			fw_name, fw_row2,
			int(data.get("pass_dmg", GameEngine.FIRE_WALL_PASS_DMG)),
			int(data.get("cap", GameEngine.FIRE_WALL_CAP))])


func _act_fire_wall_hit(data: Dictionary, n: int) -> void:
	# 正伤害已排 fx_hit，火焰素材、飘字和扣血共用落点。
	var cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var at := _fire_wall_impact(cell, data, n)
	_fx_push_cell(FxArt.SKILL_FIRE, cell, at, 520, 134.0)


func _fire_wall_impact(cell: Vector2i, data: Dictionary, fallback: int) -> int:
	var dmg := int(data.get("dmg", 0))
	for i in range(_delayed.size() - 1, -1, -1):
		var ev: Dictionary = _delayed[i]
		if ev.kind == "fx_hit" and ev.data.cell == cell and ev.data.source == "火墙" \
				and ev.data.issued == _now() and ev.data.dmg == dmg:
			ev.data.col = Color("ff6a00")
			ev.data.label = "火墙 -%d" % dmg
			return int(ev.at)
	# 全额格挡或只有独立提示时，没有 fx_impact，保留原演出。
	_bursts.append({"pos": _cell_center(cell), "sc": _grid_scroll, "start": fallback,
			"dur": 560, "col": Color("ff8a3d"), "big": false})
	_floaters.append({"pos": _cell_center(cell) + Vector2(0, -12), "sc": _grid_scroll,
			"text": "火墙 -%d" % dmg, "col": Color("d84a12"), "start": fallback, "dur": 1300, "size": 18})
	return fallback


func _act_fire_wall_pass(data: Dictionary) -> void:
	# 穿过燃烧横行的单位被灼烧（不分敌我）
	# R466：这一下只在**走过**火墙时才发（`_fire_wall_pass(path)`，cell = 路径终点）
	# → 等那几步滑完才冒火，否则「人还在半路，火先烧在原位」。
	var fwp_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	_fire_wall_impact(fwp_cell, data, _hit_cue_at(fwp_cell))


func _act_lone_walk(data: Dictionary, n: int) -> void:
	# R625 独行（9189）专属：手卡里随机一张盟友 / 工事被**吞掉**，生命 / 力量
	# 永久并进这张卡（引擎 `lone_walk` 事件，结算在伤害之前）。
	# 演出见 `_draw_lone_fx()`：R628 起改成纯素材画面（吸取光柱 → 虚空漩涡），
	# 不再贴「{卡名} 并入 +N」那种文字框。命中数字顺延到吞噬演完（见 fx_impact
	# 的 `_lone_hit_at`），画面里一个数值都不写死。
	var lw_nm := str(data.get("name", ""))
	var lw_cell2: Vector2i = data.get("cell", Vector2i(-1, -1))
	var lw_hp2 := int(data.get("health", 0))
	var lw_pw2 := int(data.get("power", 0))
	var lw_db := int(data.get("dmg_bonus", 0))
	var lw_sb := int(data.get("str_bonus", 0))
	if lw_nm == "":
		# 手卡里没有盟友 / 工事 → 没有可吞的，只报一句（不硬演一次吞卡）
		_say("独行：手卡里没有盟友或工事 → 这一下只按已累积的数值结算")
	else:
		sfx.play("spell")
		# 起点固定在屏幕下方中央（手牌区上方）—— 引擎事件不带手卡槽位，
		# 而卡在事件之前就已经离手了，取不到它原来那格。
		_lone_fx.append({"from": Vector2(HAND_CX, OWN_HAND_Y - 26.0),
				"pos": _cell_center(lw_cell2), "sc": _grid_scroll, "start": n,
				"dur": LONE_BITE_MS + LONE_SWALLOW_MS + 120,
				"hold": LONE_ABSORB_MS})
		_lone_hit_cell = lw_cell2
		# 伤害数字压到「嘴张开之后」——比吞噬零点晚 90ms，
		# 读起来仍是「吞进去 → 打出去」，因果不反（R625 定下的顺序）。
		_lone_hit_at = n + LONE_BITE_MS + 90

		_say("独行：手卡「%s」被吞掉 → 伤害 +%d、降力 +%d（累计 %d / %d）"
				% [lw_nm, lw_hp2, lw_pw2, lw_db, lw_sb])


func _act_stun_blow(data: Dictionary, n: int) -> void:
	# 敲晕（9088）：目标力量 -3（金色爆点 + 飘字）
	# R625：文案取事件里的 `label` —— 独行（9189）复用同一条降力通道，
	# 以前写死「敲晕」，打出独行也会飘「敲晕 力量 -4」，读起来是另一张卡的效果。
	var sb_lab := str(data.get("label", "敲晕"))
	var sb_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var sb_pos := _cell_center(sb_cell)
	# R625：独行的降力跟伤害是同一下打出来的，但「吞卡 → 命中」有先后 ——
	# 降力也压到吞卡演完，否则数字还没冒出来、横幅先报「力量 -4」。
	var sb_at := n
	var sb_off := Vector2(0, -12)
	if (sb_lab == "独行" and sb_cell == _lone_hit_cell
			and _lone_hit_at > 0 and n <= _lone_hit_at + 600):
		sb_at = maxi(n, _lone_hit_at + 90)
		# 独行的伤害数字占的是卡面正中 → 降力条往下让开一行，两条不叠在一起
		sb_off = Vector2(0, 26)
	_bursts.append({"pos": sb_pos, "sc": _grid_scroll, "start": sb_at, "dur": 480,
			"col": Color("ffd54f"), "big": false})
	# R670：敲晕补一张眩晕星环素材图（金色爆点留着，素材叠在上面）。
	_fx_push_cell(FxArt.STUN, sb_cell, sb_at, 560, 148.0)
	_floaters.append({"pos": sb_pos + sb_off, "sc": _grid_scroll,
			"text": "%s 力量 -%d" % [sb_lab, int(data.get("amount", 0))],
			"col": UiTheme.STAT_POWER, "start": sb_at, "dur": 1300, "size": 16})


func _act_anthem(data: Dictionary, n: int) -> void:
	# 激励乐章（9267，R776）：本回合全场盟友 +4 力量，其他职业盟友改为 +6。
	# 飘字写清两个数 —— 同一张卡两种数值，只写一个会被读成「另一个是 bug」。
	sfx.play("spell")
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y - 12),
			"text": "激励乐章 · %d 个盟友 +%d 力量（其他职业 +%d）"
				% [int(data.get("count", 0)), int(data.get("power", 0)),
					int(data.get("other_power", 0))],
			"col": Color("4fb0d8"), "start": n, "dur": 1500})


func _act_organ(data: Dictionary, n: int) -> void:
	# 管风琴（9268，R776）：每用一张技能卡 → 所有敌人各 3 伤（场上每台各结算一份）。
	# 飘字**按格逐个挂**（引擎给的是真正命中的格子）：命中几个写几处，
	# 不做「全体 -N」那种假汇总。
	sfx.play("hit")
	for og_c: Vector2i in (data.get("cells", []) as Array):
		var og_pos := _cell_center(og_c)
		_fx_push_cell(FxArt.SKILL_SHADOW, og_c, n, 460, 150.0)
		_floaters.append({"pos": og_pos + Vector2(0, -12), "sc": _grid_scroll,
				"text": "管风琴 -%d" % int(data.get("dmg", 0)),
				"col": Color("3d7fb8"), "start": n, "dur": 1200})


func _act_gale(data: Dictionary, n: int) -> void:
	# 疾风（9091）：随机敌人吃 2 伤
	var ga_pos := _cell_center(data.get("cell", Vector2i(-1, -1)))
	_bursts.append({"pos": ga_pos, "sc": _grid_scroll, "start": n, "dur": 420,
			"col": Color("9bdcff"), "big": false})
	# R670：疾风补一张风刃素材图。
	_fx_push_cell(FxArt.GALE, data.get("cell", Vector2i(-1, -1)), n, 460, 170.0)
	_floaters.append({"pos": ga_pos + Vector2(0, -12), "sc": _grid_scroll,
			"text": "疾风 -%d" % int(data.get("dmg", 0)),
			"col": Color("2a7ab8"), "start": n, "dur": 1200})


func _act_lurker(data: Dictionary, n: int) -> void:
	# 潜影者（8009）：每用一张牌 +1 力量
	var lk_pos := _cell_center(data.get("cell", Vector2i(-1, -1)))
	_floaters.append({"pos": lk_pos + Vector2(0, -12), "sc": _grid_scroll,
			"text": "潜影者 +1 力量",
			"col": Color("6a4fb8"), "start": n, "dur": 1100, "size": 15})


func _act_attack_energy(data: Dictionary, n: int) -> void:
	# 地狱咏唱者 8022 / 黑暗祭坛 8023：攻击时回复费用
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y - 12),
			"text": "%s · 攻击时费用 +%d" % [str(data.get("name", "")),
				int(data.get("amount", 0))],
			"col": Color("2f9e5e"), "start": n, "dur": 1500})
	sfx.play("heal")


func _act_dark_spread(data: Dictionary, n: int) -> void:
	# 黑暗扩散 9113：剩余费用换算的全体敌人伤害
	var ds_dmg := int(data.get("dmg", 0))
	# R670：黑暗扩散补一张暗影素材图，落在棋盘正中 —— 事件只带命中数、
	# 不带格子，逐格贴会变成「随机几格莫名发光」。
	_fx_push_pos(FxArt.SKILL_SHADOW,
			Vector2(GRID_X + GRID_W / 2.0, GRID_Y + GRID_H / 2.0), n, 640, 224.0)
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H + 24),
			"text": "黑暗扩散 · 剩余 %d 费用 → 全体敌人 -%d"
				% [int(data.get("left", 0)), ds_dmg],
			"col": Color("5a2a8a"), "start": n, "dur": 2000})
	sfx.play("attack")


func _act_endless_dark(data: Dictionary) -> void:
	# 无尽黑暗 9114（R70）：不再随机弃牌，改为**开面板让玩家选**。
	# pending=true → 只提示「请选一张」；pending=false 且费用 0 → 手牌为空、本回合落空。
	if bool(data.get("pending", false)):
		_say("∞ 无尽黑暗：请从手牌里选 1 张弃掉（不能不选）→ 之后费用 +%d"
				% int(data.get("energy", 0)))
	elif int(data.get("energy", 0)) > 0:
		_say("∞ 无尽黑暗：费用 +%d" % int(data.get("energy", 0)))
	else:
		_say("∞ 无尽黑暗：手牌为空，没有可弃的牌 → 本回合不弃也不给费用")


func _act_rebirth(data: Dictionary) -> void:
	# 新生 9148（R222）：抽牌之后开面板让玩家选一张手牌消失（不能不选）。
	# pending=true → 只提示「请选一张」；pending=false → 手牌为空，本回合落空。
	if bool(data.get("pending", false)):
		var rb_copies := int(data.get("copies", 1))
		if rb_copies > 1:
			_say("∞ 新生（%d 张）：请从手牌里选 1 张使其消失（不能不选）→ 之后随机一张本职业奖励卡加入手牌"
					% rb_copies)
		else:
			_say("∞ 新生：请从手牌里选 1 张使其消失（不能不选）→ 之后随机一张本职业奖励卡加入手牌")
	else:
		_say("∞ 新生：手牌为空，没有可消失的牌 → 本回合不触发")


func _act_dark_lord(data: Dictionary, n: int) -> void:
	# 黑暗领主（8021）：回合结束优先结算 → 费用 +5
	var dl_energy := int(data.get("amount", 0))
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H - 30),
			"text": "黑暗领主 · 回合结束费用 +%d" % dl_energy,
			"col": Color("8a2be2"), "start": n, "dur": 2000})
	sfx.play("heal")


func _act_dark_blade(data: Dictionary, n: int) -> void:
	# 暗影之刃（9111）：按本回合已花费用对随机敌人造成伤害
	var db_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	_floaters.append({"pos": _cell_center(db_cell) + Vector2(0, -12), "sc": _grid_scroll,
			"text": "暗影之刃 -%d" % int(data.get("dmg", 0)),
			"col": Color("6a4aa0"), "start": n, "dur": 1600, "size": 17})
	# R679：同族的黑暗扩散 / 噩兆早就用 `skill_shadow` 了，这条还停在纯色紫圈。
	# 纯色圈留着会和贴图叠成两层，所以直接换掉。
	_fx_push_cell(FxArt.SKILL_SHADOW, db_cell, n, BATTLE_FX_MS, 140.0)
	sfx.play("attack")


func _act_dark_chain(data: Dictionary) -> void:
	# 暗影锁链（9112）：击退提示（_knockback 自己会 emit "move" 播移动动画）
	var dc_times := int(data.get("times", 0))
	var dc_moved := int(data.get("moved", 0))
	if dc_times > 0:
		_say("⛓ 暗影锁链：剩余费用换算 %d 次击退（每次 2 格），实际移动 %d 次"
				% [dc_times, dc_moved])


func _act_surplus(data: Dictionary, n: int) -> void:
	# 回合结束 · 剩余费用（R55）：地狱猫 8019 / 鲜血堡垒 8020 永久成长
	var sp_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var sp_pos := _cell_center(sp_cell)
	_floaters.append({"pos": sp_pos + Vector2(0, -12), "sc": _grid_scroll,
			"text": "+%d 力 +%d 生" % [int(data.get("atk", 0)), int(data.get("hp", 0))],
			"col": Color("c0392b"), "start": n, "dur": 1500, "size": 16})
	sfx.play("heal")


func _act_vitality(data: Dictionary, n: int) -> void:
	# 活力转移（9110）/ 播种（9289）：上回合结转的额外费用在本回合开始发放（文案中性，来源可能两处）
	var vt_side := str(data.get("side", GameEngine.SIDE_SELF))
	var vt_pos := Vector2(GRID_X + GRID_W / 2, GRID_Y - 12) \
			if vt_side == GameEngine.SIDE_SELF \
			else Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H + 24)
	_floaters.append({"pos": vt_pos,
			"text": "上回合结转 · 本回合费用 +%d" % int(data.get("energy", 0)),
			"col": Color("2f9e5e"), "start": n, "dur": 2100})
	sfx.play("heal")


func _act_spare_battery(data: Dictionary, n: int) -> void:
	# 备用电池（9288，R873，机械之心 0 费稀有技能）：费用被**重设**为 2。
	# ⚠️ 一定要飘字：这张卡会把 5 费降成 2，没有提示玩家会当成 bug。
	# 升（补费）用绿、降（重设）用红，方向一眼能看出来。
	var sb_side := str(data.get("side", GameEngine.SIDE_SELF))
	var sb_pos := Vector2(GRID_X + GRID_W / 2, GRID_Y - 12) \
			if sb_side == GameEngine.SIDE_SELF \
			else Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H + 24)
	var sb_d := int(data.get("delta", 0))
	_floaters.append({"pos": sb_pos,
			"text": "🔋 备用电池 · 费用 %d → %d" % [int(data.get("before", 0)),
					int(data.get("after", 0))],
			"col": Color("2f9e5e") if sb_d > 0 else Color("c0392b"),
			"start": n, "dur": 2100})
	sfx.play("heal" if sb_d > 0 else "click")


func _act_sow(data: Dictionary, n: int) -> void:
	# 播种（9289，R873，森林精魄 1 费稀有技能）：记下「下回合 +2 费 +1 抽」
	var sow_side := str(data.get("side", GameEngine.SIDE_SELF))
	var sow_pos := Vector2(GRID_X + GRID_W / 2, GRID_Y - 12) \
			if sow_side == GameEngine.SIDE_SELF \
			else Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H + 24)
	var sow_draw_n := int(data.get("draw", 0))
	_floaters.append({"pos": sow_pos,
			"text": "🌱 播种 · 下回合 +%d 费%s" % [int(data.get("energy", 0)),
					"、多抽 %d 张" % sow_draw_n if sow_draw_n > 0 else ""],
			"col": Color("3f8f4f"), "start": n, "dur": 2100})
	sfx.play("heal")


func _act_lighten_set(data: Dictionary, n: int) -> void:
	# 负重减轻（8066，R201）：选卡消失完成 → 提示「下个回合多抽一张」
	var ls_side := str(data.get("side", GameEngine.SIDE_SELF))
	var ls_pos := Vector2(GRID_X + GRID_W / 2, GRID_Y - 12) \
			if ls_side == GameEngine.SIDE_SELF \
			else Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H + 24)
	_floaters.append({"pos": ls_pos,
			"text": "👻 负重减轻 · 下回合多抽 %d 张" % int(data.get("draw", 0)),
			"col": Color("6a4aa0"), "start": n, "dur": 2100})


func _act_lighten_draw(data: Dictionary, n: int) -> void:
	# 负重减轻（8066，R201）/ 播种（9289，R873）/ Do（9277）：回合开始正式发放额外抽牌
	# ⚠️ 文案写「上回合结转」而不是「负重减轻」：这个 action 由 `state.self_next_draw`
	#    统一发放，来源可能是负重减轻 / 播种 / Do —— 写死卡名会张冠李戴（R873 修正）。
	var ld_pos := Vector2(GRID_X + GRID_W / 2, GRID_Y - 12)
	_floaters.append({"pos": ld_pos,
			"text": "👻 上回合结转 · 多抽 %d 张" % int(data.get("draw", 0)),
			"col": Color("6a4aa0"), "start": n, "dur": 2100})
	sfx.play("heal")


func _act_contractor(data: Dictionary, n: int) -> void:
	# 契约签订者（8024，R63）：登场回 4 费 + 本回合手卡全体涨价 4
	var ct_pos:= _cell_center(data.get("cell", Vector2i(-1, -1)))
	_floaters.append({"pos": ct_pos + Vector2(0, -18), "sc": _grid_scroll,
		"text": "契约签订者 +%d 费" % int(data.get("energy", 0)),
		"col": Color("8a2be2"), "start": n, "dur": 1800, "size": 17})
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2, GRID_Y + GRID_H + 60),
		"text": "本回合手卡费用 +%d" % int(data.get("raise", 0)),
		"col": UiTheme.STAT_POWER, "start": n, "dur": 2200, "size": 16})
	sfx.play("heal")


func _act_earring_autoplay_begin() -> void:
	# 鸭语耳环自动出牌开始（R77）：横幅提示 + 复位播放状态。
	_earring_at = _now()
	_earring_i = 0
	_earring_done = false
	_banner = {"text": "鸭语耳环 · 自动出牌", "col": UiTheme.STATE_SLEEP,
			"start": _now(), "dur": 1600}
	status_text = "鸭语耳环：第 1 回合抽牌后开始自动出牌（会一张一张出）"
	_say("鸭语耳环：自动出牌开始（逐张播放）")


func _act_earring_autoplay_step(data: Dictionary, n: int) -> void:
	# 每出一张：飘出「第 N 张 · 卡名」，玩家能看清到底出了什么。
	var es_name: String = str(data.get("card_name", "?"))
	var es_i: int = int(data.get("total", 0))
	_floaters.append({"pos": Vector2(WINDOW_W / 2, GRID_Y + 26),
			"text": "自动出牌 %d · %s" % [es_i, es_name],
			"col": Color("c9a0f0"), "start": n, "dur": 1100, "size": 20})


func _act_earring_autoplay_end(data: Dictionary, n: int) -> void:
	# 收尾：横幅换成完成提示，解锁玩家操作。
	_earring_done = true
	var ee_why: String = str(data.get("why", ""))
	var ee_played: int = int(data.get("played", 0))
	_banner = {"text": "鸭语耳环 · 自动出牌 %d 张" % ee_played,
			"col": UiTheme.STATE_SLEEP, "start": _now(), "dur": 1500}
	status_text = "鸭语耳环：自动出牌结束（%d 张 · %s），可以行动了" % [ee_played, ee_why]
	_say("♬ 鸭语耳环：自动出牌 %d 张结束（%s）" % [ee_played, ee_why])
	# R151 P0-2：连出期间压下的飞出 —— 超过 3 张时合并成一次整体淡出（别一张一张等）
	if _earring_missed > 3 and not _shot_pending:
		_hand_fly.append({"mode": "fade", "start": n, "dur": 300})
	_earring_missed = 0


func _act_wake(data: Dictionary, n: int) -> void:
	# 沉睡单位（恶魔鸭 9116 / 激光巨炮 9241 …，R63 / R72 补特效）：沉睡结束 / 被击中提前醒来。
	# R72：原来只有一圈爆点 + 飘字，「挣脱束缚」的观感不足；补一圈向外扩散的
	# 紫色冲击环（从卡面中心扩散出去），和常驻的沉睡环在颜色上呼应 ——
	# 玩家扫一眼就知道「刚才那圈紫的就是这个状态，现在它没了」。
	var wk_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var wk_pos:= _cell_center(wk_cell)
	# R820：沉睡不再只属于恶魔鸭 —— 飘字按**卡名**取，谁醒就显示谁。
	var wk_card := data.get("card", null) as CardData
	var wk_name := str(wk_card.card_name) if wk_card != null else ""
	var wk_txt := ("%s 苏醒" % wk_name) if wk_name != "" else "苏醒"
	var wk_col := Color("9b6bff")
	if bool(data.get("hurt", false)):
		wk_txt = ("%s 提前醒来" % wk_name) if wk_name != "" else "提前醒来"
		wk_col = Color("d84a12")
	# 挣脱环：2 圈错峰扩散的描边圆（不是实心块，保留卡面可读性）
	for _wi in 2:
		_wake_rings.append({"pos": wk_pos, "sc": _grid_scroll, "start": n + _wi * 130,
			"dur": 620, "col": wk_col})
	_floaters.append({"pos": wk_pos + Vector2(0, -18), "sc": _grid_scroll, "text": wk_txt,
		"col": wk_col, "start": n, "dur": 1600, "size": 17})
	_bursts.append({"pos": wk_pos, "sc": _grid_scroll, "start": n, "dur": 520,
		"col": wk_col, "big": false})
	sfx.play("attack")


func _act_demon_retaliate(data: Dictionary) -> void:
	# 恶魔鸭（9116，R953）：醒着受伤 → 对随机一个我方单位（场上没有则我方 HP）反击 2 点。
	# 与「复仇」9118 刻意区分：这里是**固定 2 点伤害**，不是力量成长。
	# R466 同口径：被打中才触发 → 飘字等这一拳落地。
	var dk_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var dk_at := _hit_cue_at(dk_cell)
	var dk_pos := _cell_center(dk_cell)
	var dk_hp: bool = bool(data.get("to_hp", false))
	var dk_to: Vector2i = data.get("to", Vector2i(-1, -1))
	# R958：专属爪痕必须落在**受伤者**身上。以前只有恶魔鸭源格一圈红爆点，
	# 玩家看到鸭子发光、旁边某个单位掉 2 血，因果是断的。事件自带 `to`（引擎
	# `_demon_duck_retaliate` 唯一口），目标单位就用目标格；直击我方 HP 时没有
	# 格子，落在己方 HP 横幅。源格仍留一圈小脉冲表示「这一下是它还的」。
	var dk_hit_at := _hit_cue_at(dk_to) if dk_to.x >= 0 else dk_at
	if dk_to.x >= 0:
		_fx_push_cell(FxArt.DEMON_RETALIATE, dk_to, dk_hit_at, 760, 188.0)
	elif dk_hp:
		_fx_push_pos(FxArt.DEMON_RETALIATE,
				Vector2(GRID_X + GRID_W * 0.5, GRID_Y + 22.0), dk_at, 760, 176.0)
	# R958：说明飘字是**胶囊徽标**，比格子宽不少（实测「恶魔鸭 反击 2」≈ 200px
	# 宽，半宽 100）。恶魔鸭站到最左 / 最右列时，一行字会有一半压到左侧费用栏
	# 或右侧按钮上（出图实测：鸭子在第 3 列，右半截被「回合结束」吃掉）→ 先把
	# 中心钳进棋盘内沿。
	var dk_lbl := dk_pos + Vector2(0, -18)
	dk_lbl.x = clampf(dk_lbl.x, GRID_X + 100.0, GRID_X + GRID_W - 100.0)
	_floaters.append({"pos": dk_lbl, "sc": _grid_scroll,
		"text": "恶魔鸭 反击 %d%s" % [int(data.get("amount", 0)),
			"（我方 HP）" if dk_hp else ""],
		"col": Color("c0392b"), "start": dk_at, "dur": 1500, "size": 16})
	_bursts.append({"pos": dk_pos, "sc": _grid_scroll, "start": dk_at, "dur": 440,
		"col": Color("b03a2e"), "big": false})
	sfx.play("attack")


func _act_demon_revenge(data: Dictionary) -> void:
	# 恶魔鸭（复仇）9118：每次受伤 → **本回合**力量 +1（可叠加）。
	# 与 9116 的 `demon_rage`（永久 +1）刻意区分：这里飘的是**累计值**
	#（"本回合 +3"），让玩家一眼看到"我打得多，它就疼得多"，
	# 从而意识到「这一回合得收手了」——这是这只 Boss 的核心决策点。
	# R466：同暴怒 —— 受伤那一刻的反馈，等这一拳落地
	var rv_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var rv_at := _hit_cue_at(rv_cell)
	var rv_pos := _cell_center(rv_cell)
	_floaters.append({"pos": rv_pos + Vector2(0, -18), "sc": _grid_scroll,
		"text": "复仇 本回合 +%d（力量 %d）" % [int(data.get("stacked", 0)),
			int(data.get("power", 0))],
		"col": Color("ff5722"), "start": rv_at, "dur": 1500, "size": 16})
	_bursts.append({"pos": rv_pos, "sc": _grid_scroll, "start": rv_at, "dur": 460,
		"col": Color("ff8a3d"), "big": false})
	sfx.play("attack")


func _act_enforcer_rage(data: Dictionary) -> void:
	# 执法者（9223，R502）：自己场上的量产型俄倪厄受伤 → 执法者**本回合**力量 +1（可叠加）。
	# 与「复仇」9118 同口径：飘**累计值**，让玩家一眼看出「我磨它小弟一下、
	# 它下个回合就更疼一下」—— 这关的正确解法是「一回合打死一只」而不是来回磨血。
	# R466 同口径：受伤那一刻的反馈，等这一拳落地（`from` = 挨打的俄倪厄那格）。
	var en_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var en_from: Vector2i = data.get("from", en_cell)
	var en_at := _hit_cue_at(en_from)
	var en_pos := _cell_center(en_cell)
	_floaters.append({"pos": en_pos + Vector2(0, -18), "sc": _grid_scroll,
		"text": "执法 本回合 +%d（力量 %d）" % [int(data.get("stacked", 0)),
			int(data.get("power", 0))],
		"col": Color("1f8ad6"), "start": en_at, "dur": 1500, "size": 16})
	_bursts.append({"pos": en_pos, "sc": _grid_scroll, "start": en_at, "dur": 440,
		"col": Color("4fb3e8"), "big": false})
	sfx.play("attack")


func _act_demon_summon(data: Dictionary, n: int) -> void:
	# 恶魔使魔（9117）：每回合开始随机空格召唤使魔鸭子
	var dm_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	_bursts.append({"pos": _cell_center(dm_cell), "sc": _grid_scroll, "start": n, "dur": 560,
		"col": Color("9b6bff"), "big": true})
	_floaters.append({"pos": _cell_center(dm_cell) + Vector2(0, -22), "sc": _grid_scroll,
		"text": "恶魔使魔 召唤", "col": Color("6a3fb5"),
		"start": n, "dur": 1700, "size": 16})
	sfx.play("spell")


func _act_whirl_blade(data: Dictionary, n: int) -> void:
	# 回旋斩（9096）：十字命中提示
	# R670：原来只有一句播报、画面全空 —— 补一张横贯棋盘的大风刃。
	_fx_push_pos(FxArt.GALE,
			Vector2(GRID_X + GRID_W / 2.0, GRID_Y + GRID_H / 2.0), n, 520, 240.0)
	_say("🌀 回旋斩：命中 %d 个敌方单位（各 %d 伤）" % [
			int(data.get("hits", 0)), int(data.get("dmg", 0))])


func _act_infiltrate(data: Dictionary) -> void:
	# 潜入（9100）：移动 + 本回合力量 +4
	_say("❧ 潜入：%s 移动 → 本回合力量 +%d（当前 %d）" % [
			str(data.get("name", "盟友")), int(data.get("amount", 0)),
			int(data.get("power", 0))])


func _act_latent(data: Dictionary) -> void:
	# 潜伏（9092）：回合开始多抽
	_say("🌙 潜伏：回合开始多抽 1 张「%s」" % str(data["card"].card_name))


func _act_glowgrass() -> void:
	# 幽光（9099）：荧光草塞进手卡
	_say("🌿 幽光：一张「荧光草」加入手卡")


func _act_ghost_fetch(data: Dictionary) -> void:
	var ghf_c = data.get("card")
	_say("👻 幽灵消散：%s" % (("「%s」加入手卡" % ghf_c.card_name) if ghf_c != null else "卡组里没有技能卡"))


func _act_sleepless(data: Dictionary) -> void:
	# 不眠（9101）：没手牌时补抽
	_say("🌙 不眠：手里没牌 → 抽 1 张「%s」" % str(data["card"].card_name))


func _act_shadow_cat(data: Dictionary) -> void:
	# 影子猫（8006，R846）：本回合其他卡满 3 张 → 抽 2 张；不满就落空。
	var sc_got := int(data.get("draw", 0))
	if sc_got > 0:
		_say("🐈 影子猫：本回合已打 %d 张 → 抽 %d 张" % [
				int(data.get("plays", 0)), sc_got])
	else:
		_say("🐈 影子猫：本回合其他卡不足 3 张 → 没有抽牌")


func _act_shadow_demon(data: Dictionary) -> void:
	# 影魔（8007）：技能牌 -1 费 + 0 费技能卡加生命
	_say("😈 影魔：手卡技能牌本回合 -1 费；0 费技能卡 %d 张 → 生命 +%d（当前 %d）" % [
			int(data.get("zero", 0)), int(data.get("gained", 0)),
			int(data.get("health", 0))])


func _act_foresight(data: Dictionary) -> void:
	var fs_c = data.get("card")
	_say("🔮 预判②：%s" % (("「%s」加入手卡" % fs_c.card_name) if fs_c != null else "卡组里没有非 0 费技能卡"))


func _act_foresight_pick(data: Dictionary) -> void:
	_say("🔮 预判：%s 回到手卡（本卡已消失）" % str(data["card"].card_name))


func _act_fate(data: Dictionary) -> void:
	# 拒绝命运 9098（R292）：丢光手卡 → 弃牌区所有 0/1 费卡按顺序回手（自动结算）。
	var ft_n := int(data.get("picked", 0))
	sfx.play("draw")
	if ft_n > 0:
		_say("🃏 拒绝命运：丢 %d 张，捞回 %d 张 0/1 费卡" % [
				int(data.get("discarded", 0)), ft_n])
	else:
		_say("🃏 拒绝命运：丢 %d 张，弃牌区没有 0/1 费卡" % int(data.get("discarded", 0)))


func _act_inspire(data: Dictionary, n: int) -> void:
	# R300 激发 8077：一张卡被改造 → 敌人掉血（可叠加）。
	# R362（用户口径「改成对随机两个敌人造成 3 点」+「激发打出时不应该造成伤害」）：
	#   ① 目标不再固定是全体 → 飘字**绑在真正被命中的单位头上**（原来固定在棋盘
	#      上沿写「全体 -3」，改随机之后那样写就是假的）；
	#   ② 飘字写明来源「激发」、用紫色，与风妖精的绿色「风妖精 -4」分开 ——
	#      原来两条都是「· 全体 -N」压在同一个位置，玩家打出效果卡时若刚好凑满
	#      风妖精的第 5 张，就会读成「激发这张卡打出就打伤害」（实际是风妖精 4 点）。
	sfx.play("click")
	var in_n := int(data.get("count", 0))
	var in_d := int(data.get("dmg", 0))
	for ic: Vector2i in (data.get("cells", []) as Array):
		_fx_push_cell(FxArt.SKILL_SHADOW, ic, n, 520, 132.0)
		_floaters.append({"pos": _cell_center(ic) + Vector2(0, -24),
				"sc": _grid_scroll, "text": "激发 -%d" % in_d,
				"col": Color("b46ae0"), "size": 15, "start": n, "dur": 1400})
	if in_n > 1:
		_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2.0, GRID_Y + 34.0),
				"text": "激发 ×%d 轮 · 每轮随机 %d 个 -%d" % [
						in_n, int(data.get("targets", 1)), in_d],
				"col": Color("a05ad0"), "size": 15, "start": n, "dur": 1600})


func _act_refract_shot(data: Dictionary, n: int) -> void:
	# R465 折射炮 9211：主目标之外的那一发流弹。
	# 伤害数字由 `fx_impact`(seq=1) 的通用受击照常画 —— 这里**绝不再补一个
	# 「-N」**，否则同一格会飘两次（R325 那条「一次攻击飘两个数字」的老坑）。
	# 只补一句因果播报：玩家要能看出这一下是「折射出来的」，不是凭空掉血。
	sfx.play("attack")
	var rs_amt := int(data.get("amount", 0))
	_say("⌁ 折射炮：流弹折射向 %s（-%d）" % [str(data.get("name", "?")), rs_amt])
	# R679：流弹命中的那一格补一张小爆点。伤害数字仍由 `fx_impact(seq=1)` 画，
	# 这里**绝不补第二个数字**（R325 那条「一次攻击飘两个数字」的老坑）。
	# 落地时刻与 fx_impact 同源：撞击帧 + 一个多段间隔 —— 主目标先落地、
	# 流弹晚 90ms，图形和数字才对得上。
	if data.get("cell") is Vector2i:
		var rs_cell: Vector2i = data["cell"]
		var rs_at := maxi(n + 160, _impact_floor(n)) + FX_MULTI_HIT_GAP_MS
		_fx_push_cell(FxArt.BLAST, rs_cell, rs_at, BATTLE_FX_MS, 124.0)


func _act_reflex(data: Dictionary, n: int) -> void:
	# R317 身法 9173：抽 5 张，但本回合不能再用盟友 / 工事卡。
	_say("◇ 身法：抽 %d 张 —— 本回合不能再使用盟友和工事卡"
			% int(data.get("drawn", 0)))
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2.0, GRID_Y + 34.0),
			"text": "身法 · 本回合禁用盟友/工事",
			"col": Color("b9a6ff"), "size": 15, "start": n, "dur": 1700})


func _act_eliminate_pending(data: Dictionary) -> void:
	# R317 淘汰 9174：面板由 `_sync_pick` 自动弹（engine.eliminate_pending）。
	# R966：抽牌挪到选卡之后 —— 这里只能报「选完抽几张」，不能报「抽了几张」。
	_say("◆ 淘汰：从卡组选一张盟友或工事变成素体 —— 选完抽 %d 张"
			% int(data.get("draw_after", 0)))


func _act_energy_matter_pending(data: Dictionary) -> void:
	# R957h 能量物质 9299：面板由 `_sync_pick` 自动弹（engine.energy_matter_pending）。
	_say("◆ 能量物质：从卡组选 %d 张变成聚能炮击 —— 选完抽 %d 张"
			% [int(data.get("max", GameEngine.ENERGY_MATTER_PICK)),
			int(data.get("draw_after", 0))])


func _act_energy_matter_cancel() -> void:
	_say("◇ 能量物质：已取消变形（卡组不变）")


func _act_hidden_energy(data: Dictionary) -> void:
	# R331 隐藏能源 8078：单位入场 → 改造 +1 层，并获得「死亡」。
	var he_c: CardData = data.get("card", null)
	var he_st := int(data.get("stacks", 0))
	_say("◈ 隐藏能源：%s 改造 +%d 层 +「死亡」" % [
			he_c.card_name if he_c != null else "单位", he_st])


func _act_hidden_energy_death(data: Dictionary, n: int) -> void:
	# R331 隐藏能源 8078：被挂过「死亡」的单位被破坏 → 距离 1 随机一个敌人 8 伤。
	var hd_a := int(data.get("amount", 0))
	var hd_c: CardData = data.get("card", null)
	var hd_t: Vector2i = data.get("target", Vector2i(0, 0))
	_say("◈ 隐藏能源：距离 1 的敌人 -%d" % hd_a)
	# R679：原来只有一行紫飘字、连爆点图形都没有 —— 加了素材图才看得出
	# 是「炸了一下」，而不只是「屏幕上多了个字」。
	_fx_push_cell(FxArt.SKILL_SHADOW, hd_t, n, BATTLE_FX_MS, 132.0)
	_floaters.append({"pos": _cell_center(hd_t), "text": "隐藏能源 -%d" % hd_a,
			"col": Color("c07ad0"), "size": 16, "start": n, "dur": 1600})


func _act_surprise() -> void:
	# R331 惊喜运单 8079：回合开始开面板（由 `_sync_pick` 自动弹）。
	_say("◈ 惊喜运单：从卡组选一张卡 → 变成随机卡并加入手卡")


func _act_instinct(data: Dictionary, n: int) -> void:
	# R845 本能 9176（改成 2 费效果卡）：接下来一次 >1 的伤害变 1，然后抽 2 张。
	# 引擎在 `_damage_player()` 里发，此时 HP 飘字已经由 `hp` 事件自己出，
	# 这里只补一句因果 + 顶部飘字，别在 HP 横幅上再叠一层数字。
	_say("◈ 本能：挡下 %d 点伤害 → 变为 %d，抽 %d 张"
			% [int(data.get("blocked", 0)), int(data.get("capped", 0)),
			int(data.get("draw", 0))])
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2.0, GRID_Y + 34.0),
			"text": "本能 · 挡下 %d 点" % int(data.get("blocked", 0)),
			"col": Color("b9a6ff"), "size": 15, "start": n, "dur": 1700})


func _act_surprise_pick(data: Dictionary) -> void:
	# R331 惊喜运单 8079：选完一张。
	var sp_c: CardData = data.get("card", null)
	if sp_c != null:
		_say("◈ 惊喜运单：变出「%s」%s" % [sp_c.card_name,
				"入手" if bool(data.get("landed", false)) else "（手牌已满 → 进弃牌区）"])


func _act_rapid(data: Dictionary, n: int) -> void:
	# R316 极速 9171：抽到的 0 费张数 → 本回合所有敌人受到伤害 +N。
	var rp_zero := int(data.get("zero", 0))
	var rp_bonus := int(data.get("bonus", 0))
	_say("◆ 极速：抽 %d 张（0 费 %d 张）→ 本回合敌人受到伤害 +%d"
			% [int(data.get("drawn", 0)), rp_zero, rp_bonus])
	if rp_zero > 0:
		_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2.0, GRID_Y + 34.0),
				"text": "极速 · 敌人受伤 +%d" % rp_bonus,
				"col": Color("8fd8ff"), "size": 16, "start": n, "dur": 1700})


func _act_popcorn(data: Dictionary, n: int) -> void:
	# R315 爆米花 6046：本回合没用技能指向敌人 → 下回合多抽 1 张。
	# 飘字只写「拿到了什么」，有时间维度（start + dur → 位移 + 淡出）。
	var pc_d := int(data.get("draw", 1))
	_say("◇ 爆米花：没用技能指向敌人 → 下回合多抽 %d 张" % pc_d)
	_floaters.append({"pos": Vector2(HAND_CX, OWN_HAND_Y - 30.0),
			"text": "爆米花 · 下回合 +%d 抽" % pc_d,
			"col": Color("f0d68a"), "size": 15, "start": n, "dur": 1700})


func _act_lucky7(data: Dictionary, n: int) -> void:
	# R314 lucky 7 6045：满 7 回合 → 本轮回免疫 HP 伤害 + 技能 +7。
	# 只演「生效了」这一下：飘字有时长（start + dur → 位移 + 淡出），不是静态贴图。
	sfx.play("click")
	var l7_d := int(data.get("dmg", 7))
	_say("✦ lucky 7：第 %d 个回合生效 —— 本回合免疫所有 HP 伤害，技能额外 +%d"
			% [int(data.get("turns", 0)), l7_d])
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2.0, GRID_Y + 60.0),
			"text": "lucky 7 · 免疫 HP 伤害 / 技能 +%d" % l7_d,
			"col": Color("ffd25a"), "size": 17, "start": n, "dur": 2100})


func _act_lucky7_immune(data: Dictionary, n: int) -> void:
	# 免疫挡下了一笔 HP 伤害：飘在顶栏血量条下方，和掉血飘字区分开
	var imm := int(data.get("amount", 0))
	_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2.0, GRID_Y + 24.0),
			"text": "lucky 7 · 免疫 %d" % imm,
			"col": Color("ffe08a"), "size": 15, "start": n, "dur": 1500})


func _act_wind_fairy(data: Dictionary, n: int) -> void:
	# R313 风妖精 6042：一回合打出第五张牌 → 对所有敌人 4 点伤害。
	# 作用对象是**全体敌人**，落点放棋盘上沿中线（不绑某一格），与激发 8077 同口径。
	sfx.play("click")
	var wf_d := int(data.get("dmg", 0))
	var wf_n := int(data.get("hits", 0))
	_say("✦ 风妖精：本回合第 5 张牌 → 对所有敌人造成 %d 点伤害（%d 个目标）"
			% [wf_d, wf_n])
	# R362：飘字改成绑**被命中的单位** + 写明来源。原来一律压在棋盘上沿写
	# 「风妖精 · 全体 -4」，玩家打出效果卡（比如激发）刚好凑满第 5 张时，
	# 会以为是那张卡造成的伤害（实机反馈「激发打出时就掉血」）。
	for wc: Vector2i in (data.get("cells", []) as Array):
		_fx_push_cell(FxArt.GALE, wc, n, 520, 140.0)
		_floaters.append({"pos": _cell_center(wc) + Vector2(0, -24),
				"sc": _grid_scroll, "text": "风妖精 -%d" % wf_d,
				"col": Color("7fd2a0"), "size": 15, "start": n, "dur": 1500})


func _act_sun_ring(data: Dictionary, n: int) -> void:
	# R810 太阳指环（6082）：对所有敌方单位 3 点伤害。R812 起**每场战斗只放一次**。
	# 与风妖精同一套「全体 ping」演出，只换色：日轮 = 金 + 象牙白。
	# 一场就这一下 → 爆点换成 big + 加一次轻抖，让它有分量；
	# ⚠️ 仍**不弹横幅** —— 回合头本来就有「我方回合 · 第 N 回合」的横幅，
	#    这里是同一拍触发的，再压一条会被它盖掉（不是「每回合所以不弹」那个理由了）。
	sfx.play("spell")
	_shake(4.0, 260)     # R812：一场只这一下，给点分量（幅度小于缺陷时钟的 6.0）
	var sr_d := int(data.get("dmg", 0))
	var sr_n := int(data.get("hits", 0))
	_say("☀ 太阳指环：对所有敌方单位造成 %d 点伤害（%d 个目标）" % [sr_d, sr_n])
	var sr_i := 0
	for sc: Vector2i in (data.get("cells", []) as Array):
		var sr_at := n + sr_i * 60
		_fx_push_cell(FxArt.SKILL_HOLY, sc, sr_at, 560, 132.0)
		_bursts.append({"pos": _cell_center(sc), "sc": _grid_scroll,
				"start": sr_at, "dur": 620, "col": Color("f2c14e"), "big": true})
		_floaters.append({"pos": _cell_center(sc) + Vector2(0, -24),
				"sc": _grid_scroll, "text": "太阳指环 -%d" % sr_d,
				"col": Color("f0c24e"), "size": 15, "start": sr_at, "dur": 1400})
		sr_i += 1


func _act_harpoon(data: Dictionary, n: int) -> void:
	# R810 海妖鱼叉（6083）：同一回合第 3 次命中同一敌人 → 追加 HARPOON_DMG 点
	# （R812 起为 4 点，且这一笔**不进自身的命中计数**）。
	# 这一下是**追加伤害**，`fx_impact` 可能被「同格 700ms 只演一次」吞掉，
	# 所以这里单独给一次更重的爆点 + 自己的飘字，保证「追加的那一下」看得见。
	sfx.play("hit")
	var hp_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var hp_d := int(data.get("amount", 0))
	var hp_n := int(data.get("hits", 0))
	if hp_cell.x >= 0:
		# 45ms 往后挪一点：让它压在「第 3 次命中」那一下之后，读作「追加」而不是「同一击」。
		var hp_at := n + 45
		_bursts.append({"pos": _cell_center(hp_cell), "sc": _grid_scroll,
				"start": hp_at, "dur": 620, "col": Color("37b3c8"), "big": true})
		_floaters.append({"pos": _cell_center(hp_cell) + Vector2(0, -34),
				"sc": _grid_scroll, "text": "海妖鱼叉 +%d" % hp_d,
				"col": Color("6fe0ea"), "size": 17, "start": hp_at, "dur": 1500})
	_say("🔱 海妖鱼叉：本回合第 %d 次命中 → 追加 %d 点伤害" % [hp_n, hp_d])


func _act_defector_awaken(data: Dictionary) -> void:
	# R525 叛逃机械：同伴阵亡 → 剩下两只当场变强。这里只出一行状态条 + 顶部提示；
	# 卡面上的「行动 N」「程 +1」「速 +1」由 `status_badges()` 自己跟着变。
	var da_name := "未知单位"
	if data.get("card") is CardData:
		da_name = (data["card"] as CardData).card_name
	status_text = "%s：获得「%s」" % [da_name, str(data.get("what", ""))]
	_say("⚙ %s 觉醒：%s" % [da_name, str(data.get("what", ""))])
	queue_redraw()


func _act_defector_hunt(data: Dictionary) -> void:
	# R525 塔基尼-γ：有目标 → 随机破坏（`destroy` 事件自己播击破演出）；
	# 没目标 → 直击 HP（`_damage_player` 自带 HP 飘字）。
	if int(data.get("amount", 0)) > 0:
		status_text = "塔基尼-γ：场上已清空 → 直击 HP %d" % int(data.get("amount", 0))
		_say("🎯 塔基尼-γ：猎杀落空，改打 HP %d" % int(data.get("amount", 0)))
	else:
		status_text = "塔基尼-γ：猎杀锁定"
		_say("🎯 塔基尼-γ：猎杀")
		_shake(2.0, 160)
	queue_redraw()


func _act_wanted_expire() -> void:
	# R525 通缉令到期：敌方自毁（逐张 `destroy` 演出由那一路负责）
	status_text = "通缉令到期：敌方单位自毁"
	_say("⌛ 通缉令到期 —— 它们被自己的通缉令清算了")
	queue_redraw()


func _act_laser_salvo(data: Dictionary, n: int) -> void:
	# R722 激光巨炮（9241）：一轮随机**两列**，每列一道竖直光柱。
	# 炮口在**炮自己身上**（棋盘上的工事，不是画面顶端的舰炮 / 充能巨炮），
	# 所以复用 `_cannon_beams` 的画法，把起画 y 换成炮心略下方 ——
	# 从卡心起画会让光柱像「这张卡在自己漏光」，从卡脚起才读成「炮口开火」。
	var ls_src: Vector2i = data.get("src", Vector2i(-1, -1))
	var ls_shots: Array = data.get("shots", [])
	var ls_top := CANNON_MUZZLE_Y
	if ls_src.x >= 0:
		ls_top = _cell_center(ls_src).y + CELL * 0.34
	_laser_lands = {}
	var ls_i := 0
	for sh: Dictionary in ls_shots:
		var ls_col := int(sh.get("col", 0))
		var ls_tg: Vector2i = sh.get("cell", Vector2i(-1, -1))
		# 空列 → 光柱落到对面后排那一格（同一刻 `hp` 横幅掉血）
		var ls_cell: Vector2i = ls_tg if ls_tg.x >= 0 \
				else Vector2i(FieldState.BOARD_ROWS - 1, ls_col)
		var ls_start := n + ls_i * LASER_SALVO_GAP_MS
		var ls_land := ls_start + CANNON_BEAM_CHARGE_MS
		_cannon_beams.append({"cell": ls_cell, "start": ls_start, "land": ls_land,
				"end": ls_land + CANNON_BEAM_HOLD_MS + CANNON_BEAM_FADE_MS,
				"top": ls_top})
		_laser_lands[ls_col] = ls_land
		_delayed.append({"at": ls_land, "kind": "cannon_land",
				"data": {"cell": ls_cell}})
		ls_i += 1
	sfx.play("spell")
	_shake(2.5, 180)
	status_text = "激光巨炮：两列齐射"
	_say("🜂 激光巨炮：两列齐射")
	queue_redraw()


func _act_laser_aim(data: Dictionary) -> void:
	# R722：**玩家回合开始**的预告。提示线本体不在这里存副本 ——
	# `_draw_laser_aim()` 每帧直接读 `state.laser_aim_cols`，
	# 这里只负责播报 + 一声充能音，让玩家注意到「该看那两列了」。
	var la_cols: Array = data.get("cols", [])
	var la_txt: Array[String] = []
	for lc: Variant in la_cols:
		la_txt.append(str(int(lc) + 1))
	var la_join := "、".join(la_txt)
	status_text = "激光巨炮：本轮瞄准第 %s 列" % la_join
	_say("🎯 激光巨炮：锁定第 %s 列（这一回合还来得及挪人）" % la_join)
	sfx.play("spell")
	queue_redraw()


func _act_survey_beam(data: Dictionary) -> void:
	# R758 常数测量员（9260）：一发「分配 16 点」的计量。
	# 伤害本体的逐段投射由上面那套 `_primal_fx` 演（与土元素同一个队列、同一条时序），
	# 这里只播报 + 音效 + 轻微震屏 —— 不再另画一根光柱，否则会和分段投射叠成两层。
	var sb_total := int(data.get("total", 0))
	var sb_hits := int(data.get("hits", 0))
	var sb_spill := int(data.get("spilled", 0))
	var sb_stun := bool(data.get("stun", false))
	sfx.play("spell")
	_shake(1.6, 140)
	var sb_msg := "📏 常数测量员：分配 %d 点伤害" % sb_total
	if sb_hits > 0:
		sb_msg += "（%d 个目标）" % sb_hits
	if sb_spill > 0:
		sb_msg += "，溢出 %d 点打到 HP" % sb_spill
	else:
		sb_msg += "，全部被场上单位吃下"
	if sb_stun:
		sb_msg += " → 没打到 HP，自己眩晕一回合"
	_say(sb_msg)
	queue_redraw()


func _act_compute_cap(data: Dictionary, n: int) -> void:
	# R758 精密计算者（9261）：把刚入场的那个单位压到 15 血。
	# 飘字写「30 → 15」而不是「-15」，因为这不是一次伤害（不减护盾、不触发受击反应）。
	var cc_cell: Vector2i = data.get("cell", Vector2i(0, 0))
	var cc_from := int(data.get("from", 0))
	var cc_to := int(data.get("to", 0))
	var cc_name := "一个单位"
	if data.get("card") is CardData:
		cc_name = (data["card"] as CardData).card_name
	_floaters.append({"pos": _cell_center(cc_cell) + Vector2(0, -32),
		"sc": _grid_scroll, "text": "%d → %d" % [cc_from, cc_to],
		"col": Color("7fd3ff"), "start": n, "dur": 1500})
	_say("🧮 精密计算者：%s 入场生命 %d → %d" % [cc_name, cc_from, cc_to])
	queue_redraw()


func _act_deck_gift(data: Dictionary) -> void:
	# R758 负载增量员（9262）：往**抽牌库**塞真卡（不是诅咒）。
	# 与 `curse_added` 的区别：那边有整屏卡面展示队列（诅咒值得看清楚），
	# 这里只写一句播报 + 牌库张数自己跳 —— 每回合两张，排队展示会把节奏拖烂。
	var dg_name := "一张卡"
	if data.get("card") is CardData:
		dg_name = (data["card"] as CardData).card_name
	var dg_deck := int(data.get("deck", -1))
	if dg_deck >= 0:
		_say("📦 负载增量员：一张「%s」塞进你的抽牌库（牌库 %d 张）" % [dg_name, dg_deck])
	else:
		_say("📦 负载增量员：往对方抽牌库塞了一张「%s」" % dg_name)
	sfx.play("place")
	queue_redraw()


func _act_cannon_fire(data: Dictionary, n: int) -> void:
	# R449：充能巨炮（9139，双机炮阵）原来只有一行日志 + 目标卡直接消失，用户报
	# 「没有特效」。现在给一发竖直炮击：炮口在画面顶端，光柱落到被点名的这一格。
	# ⚠️ 引擎在 `_cannon_fire` 里先 emit 本动作、**再** `_destroy(t)` ——
	#    所以这里落地时刻一定早于 destroy，`_cannon_beam_land_for` 才拉得住
	#    「卡先炸开、激光才下来」的时序倒错。
	var cf_cell: Vector2i = data.get("cell", Vector2i(0, 0))
	var cf_land := n + CANNON_BEAM_CHARGE_MS
	_cannon_beams.append({"cell": cf_cell, "start": n, "land": cf_land,
			"end": cf_land + CANNON_BEAM_HOLD_MS + CANNON_BEAM_FADE_MS})
	_delayed.append({"at": cf_land, "kind": "cannon_land",
			"data": {"cell": cf_cell}})
	sfx.play("spell")
	_shake(2.0, 160)
	var cf_name := "未知单位"
	if data.get("card") is CardData:
		cf_name = (data["card"] as CardData).card_name
	status_text = "充能巨炮：锁定 %s → 竖直炮击" % cf_name
	_say("🜂 充能巨炮：瞄准 %s" % cf_name)
	queue_redraw()


func _act_naval_gun(data: Dictionary, n: int) -> void:
	# R356 舰炮 9201（阶段 1）：列号 -1 = 三列全空 → 改打 HP。
	# R431：原来只有一行飘字 + 几个小爆点，用户报「舰炮也没有特效」——
	# 现在改成**竖直激光柱**：直接在被打的那一列从天而降，不从启示者身上发出。
	var ng_d := int(data.get("damage", 0))
	var ng_col := int(data.get("col", -1))
	# 列号 -1 = 三列全空 → 改打 HP；光柱落在中间列（数字仍在 HP 横幅上）
	var ng_lane := ng_col if ng_col >= 0 else FieldState.BOARD_COLS / 2
	# 光柱打到这一列**最后一个有单位**的格子下沿；一个目标都没有就打到可视窗底
	var ng_bot_row := -1
	for ng_c: Vector2i in engine.state.board.keys():
		if (ng_c as Vector2i).y == ng_lane:
			ng_bot_row = maxi(ng_bot_row, (ng_c as Vector2i).x)
	var ng_land := n + NAVAL_BEAM_PRE_MS
	_naval_beam = {"col": ng_lane, "start": n, "land": ng_land,
			"end": ng_land + NAVAL_BEAM_HOLD_MS + NAVAL_BEAM_FADE_MS,
			"bot_row": ng_bot_row}
	# 预热先来一声充能，冲击声留给 naval_land（落地那一刻）
	sfx.play("spell")
	_shake(2.0, 150)
	if ng_col < 0:
		# HP 直击：横幅数字也等光柱落地才掉（否则「血先掉、光才下来」）
		# naval_gun 的 side 是受击方，与 meteor 相反。
		var hp_key := "hp_self" if str(data.get("side", "")) == GameEngine.SIDE_SELF else "hp_opp"
		_freeze_hp(hp_key, ng_d)
		_delayed.append({"at": ng_land, "kind": "naval_land",
				"data": {"col": ng_lane, "bot_row": ng_bot_row, "to_hp": true,
						"hpkey": hp_key, "dmg": ng_d}})
		_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2.0, GRID_Y + 32.0),
				"text": "舰炮 · 无目标 → 直击 HP -%d" % ng_d,
				"col": METEOR_C_MID, "size": 16, "start": ng_land, "dur": 1700})
		_say("🜂 舰炮：整片战场没有目标 → 直击 HP %d" % ng_d)
	else:
		_delayed.append({"at": ng_land, "kind": "naval_land",
				"data": {"col": ng_lane, "bot_row": ng_bot_row, "to_hp": false,
						"side": str(data.get("side", "")), "dmg": ng_d}})
		_floaters.append({"pos": Vector2(GRID_X + GRID_W / 2.0, GRID_Y + 32.0),
				"text": "舰炮 · 第 %d 列 各 -%d" % [ng_col + 1, ng_d],
				"col": METEOR_C_MID, "size": 16, "start": ng_land, "dur": 1700})
		_say("🜂 舰炮：轰击第 %d 列，每个目标 -%d" % [ng_col + 1, ng_d])
	queue_redraw()


func _act_revelator_shield_absorb(data: Dictionary) -> void:
	# R954 电磁屏障（阶段 2）：**每回合第一次伤害无效** —— 这一下整下没进去。
	# 与下面 R434 的 `revelator_shield` 刻意分开：那条是「攻击者挨电」（有电弧、
	# 改期到 land），这条是「盾把这一下吞掉」，只有盾面闪光 + 一个 0 值飘字。
	var ra_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	var ra_at := _hit_cue_at(ra_cell)
	var ra_pos := _cell_center(ra_cell)
	_floaters.append({"pos": ra_pos + Vector2(0, -20), "sc": _grid_scroll,
		"text": "电磁屏障 免疫（%d）" % int(data.get("blocked", 0)),
		"col": Color("5dade2"), "start": ra_at, "dur": 1500, "size": 16})
	_bursts.append({"pos": ra_pos, "sc": _grid_scroll, "start": ra_at, "dur": 420,
		"col": Color("5dade2"), "big": false})


func _act_revelator_shield(data: Dictionary, n: int) -> void:
	# R356 电磁屏障 9202（阶段 2）：电的是**攻击者**，不是启示者。
	# R434：用户口径「给启示者电磁护盾受到攻击时制作特效」—— 原来只在攻击者身上
	# 冒一个蓝点，读不出「它被一层盾罩着、是盾把这一下弹回去的」。现在三拍：
	#   ① 启示者身上**护盾球亮起**（贴图 fx_shield，六边形网格）；
	#   ② 从盾面甩一道**电弧**到攻击者；
	#   ③ 电弧落地那一刻攻击者才闪红 / 掉血 / 出伤害数字。
	# 所以攻击者那格的通用受击要**改期**到 `land`（`_fx_retime_hit`）——
	# 不能删（删了连生命冻结一起丢，血条数字永远停住）。
	var rs_c: Vector2i = data.get("src", Vector2i(0, 0))
	var rs_home: Vector2i = data.get("cell", Vector2i(0, 0))
	var rs_d := int(data.get("amount", 0))
	# 起播时刻要和**攻击动画撞上那一帧**对齐（R361 的老账）：
	# 引擎这侧是同步结算的，事件比动画早到 ~900ms，直接播就成了「盾先炸、人后撞」。
	var rs_t0 := n
	var rs_floor := _impact_floor(n)
	if rs_floor > 0:
		rs_t0 = maxi(n, rs_floor - 40)
	var rs_land := rs_t0 + SHIELD_ARC_MS
	sfx.play("hit")
	_shield_fx = {"cell": rs_home, "src": rs_c, "start": rs_t0,
			"dur": SHIELD_ARC_MS + 520, "land": rs_land}
	_fx_retime_hit(rs_c, rs_land, Color(0.62, 0.86, 1.0))
	_floaters.append({"pos": _cell_center(rs_c) + Vector2(0, -22), "sc": _grid_scroll,
			"text": "电磁屏障 -%d" % rs_d, "col": Color("6fd2f0"),
			"start": rs_land, "dur": 1500, "size": 15})
	_shake(4.0, 240)
	_say("⚡ 电磁屏障：攻击启示者的单位受到 %d 点伤害" % rs_d)


func _act_emergency_call(data: Dictionary, n: int) -> void:
	# R356 紧急呼叫 9203（阶段 3）：量产型落位（力量 +10 已烤在引擎那份副本上）。
	var ec_cell: Vector2i = data.get("cell", Vector2i(0, 0))
	var ec_name := "量产型"
	if data.get("card") is CardData:
		ec_name = (data["card"] as CardData).card_name
	sfx.play("place")
	var ec_p := engine.state.unit_at(ec_cell)
	if ec_p != null:
		_slides[ec_p] = {"from": _cell_center(ec_cell) + Vector2(0, -110),
				"to": _cell_center(ec_cell), "start": n, "dur": 420,
				"sc": _grid_scroll, "from_grid": true}
	_bursts.append({"pos": _cell_center(ec_cell), "sc": _grid_scroll, "start": n,
			"dur": 540, "col": Color("e2a03a"), "big": false})
	_floaters.append({"pos": _cell_center(ec_cell) + Vector2(0, -20), "sc": _grid_scroll,
			"text": "%s +%d" % [StatusBadge.word_of(StatusBadge.GLYPH_SWORD), GameEngine.EMERGENCY_CALL_ATK],
			"col": Color("e2a03a"), "size": 16, "start": n, "dur": 1500})
	_say("📣 紧急呼叫：%s 入场（力量 +%d）" % [ec_name, GameEngine.EMERGENCY_CALL_ATK])


func _act_revelator_cover(data: Dictionary, n: int) -> void:
	# R356 阶段 3「接通代受」：启示者身边接通的友军替它吃一半（去尾）。
	var rv_from: Vector2i = data.get("cell", Vector2i(0, 0))
	var rv_to: Vector2i = data.get("to", Vector2i(0, 0))
	var rv_d := int(data.get("amount", 0))
	var rv_name := "友军"
	if data.get("to_card") is CardData:
		rv_name = (data["to_card"] as CardData).card_name
	_bursts.append({"pos": _cell_center(rv_to), "sc": _grid_scroll, "start": n,
			"dur": 480, "col": Color("6fd2f0"), "big": false})
	_floaters.append({"pos": _cell_center(rv_to) + Vector2(0, -20), "sc": _grid_scroll,
			"text": "代受 -%d" % rv_d, "col": Color("6fd2f0"),
			"start": n, "dur": 1400, "size": 15})
	_say("🛡 %s 与启示者接通 → 代它承受 %d 点" % [rv_name, rv_d])


func _act_revelator_clear(data: Dictionary, n: int) -> void:
	# R356 转阶退回后排中间时，那一格原本有东西 → 消灭它。
	var rc_c: Vector2i = data.get("cell", Vector2i(0, 0))
	var rc_name := "单位"
	if data.get("card") is CardData:
		rc_name = (data["card"] as CardData).card_name
	_bursts.append({"pos": _cell_center(rc_c), "sc": _grid_scroll, "start": n,
			"dur": 560, "col": Color("b06be0"), "big": true})
	_say("⚠ 后排中间被 %s 占据 → 转阶前消灭它" % rc_name)


func _act_revelator_purge(data: Dictionary, n: int) -> void:
	# R371 启示者进入第三阶段：**破坏场上所有其他单位**（敌我双方）。
	# 引擎那边是逐个 `_destroy` 瞬结，逐个 `destroy` 事件演出来像「陆续死掉」——
	# 这里给一条**总括演出**：一圈冲击波从它身上扫过全场，波扫到哪一格，
	# 那一格才起火 / 才碎（R434 换成贴图版冲击波 + 火焰，原来是每格一个橙点一起冒）。
	var rp_ids: Array = data.get("cells", [])
	var rp_n := int(data.get("count", rp_ids.size()))
	var rp_home: Vector2i = data.get("cell", Vector2i(0, 0))
	sfx.play("spell")
	n = _now()
	_shake(12.0, 620)
	if not _shot_pending:
		_screen_flash = {"start": n, "dur": 70}
	_purge_wave = {"cell": rp_home, "start": n, "dur": PURGE_WAVE_MS}
	var rp_max := 1.0
	for rp_c0: Vector2i in rp_ids:
		rp_max = maxf(rp_max, _purge_dist(rp_c0, rp_home))
	for i in rp_ids.size():
		var rp_c: Vector2i = rp_ids[i]
		var rp_at := n + 60 + int(float(_purge_dist(rp_c, rp_home)) / rp_max * 560.0)
		_flames.append({"pos": _cell_center(rp_c) + Vector2(0, 6), "sc": _grid_scroll,
				"start": rp_at, "dur": 880, "size": 96, "seed": 30 + i})
	_purge_retime_deaths(rp_home, rp_max, n + 70)
	_say("✦ 启示者进入第三阶段：冲击波撕碎场上 %d 个单位" % rp_n)


func _act_fallback(data: Dictionary) -> void:
	# R288：兜底 —— 任何**还没有专属表现**的事件，只要带格子，就至少演一次
	# 「脉冲 + 镜头」。以后新加的事件不会再静悄悄发生（这是这套演出的兜底价值）。
	var g_cell = data.get("cell")
	if g_cell is Vector2i and int((g_cell as Vector2i).x) >= 0:
		_push_cue([g_cell], "", Color("8a8f9a"))


func _shake(mag: float, ms: int) -> void:
	## 触发屏幕震动（取更大幅度、更晚截止）。
	_shake_mag = maxf(_shake_mag if _now() < _shake_until else 0.0, mag)
	_shake_until = maxi(_shake_until, _now() + ms)


func _shake_offset() -> Vector2:
	var remain := _shake_until - _now()
	if remain <= 0:
		return Vector2.ZERO
	var t := float(remain) / 380.0  # 相对启动时长的衰减因子（近似）
	var m := _shake_mag * clampf(t, 0.15, 1.0)
	return Vector2(randf_range(-m, m), randf_range(-m, m))


func _draw_flashes() -> void:
	## 受击闪色：在卡片位置叠一层半透明色块（淡出）。
	## 也包括「垂死卡」——它们已离开棋盘，但仍在屏幕上显示到命中演出结束。
	var n := _now()
	var items: Array = []
	for pair: Array in engine.state.iter_board():
		var pl: Placement = pair[1]
		items.append([pl, pair[0], BOARD_CARD_W,
				BOARD_CARD_H])
	for d: Dictionary in _dying:
		if d.get("p") != null:
			items.append([d.p, d.cell, BOARD_CARD_W, BOARD_CARD_H])
	for it: Array in items:
		var p: Placement = it[0]
		if not _flashes.has(p):
			continue
		var fl: Dictionary = _flashes[p]
		var raw := float(n - int(fl.start)) / int(fl.dur)
		if raw <= 0.0:
			continue  # 延迟启动的闪色
		var t := clampf(raw, 0.0, 1.0)
		var cell: Vector2i = it[1]
		var w: float = it[2]
		var h: float = it[3]
		var rect := Rect2(_display_center(p, cell) - Vector2(w, h) / 2.0, Vector2(w, h))
		var col: Color = fl.col
		col.a = 0.62 * (1.0 - t)
		draw_rect(rect, col)
		draw_rect(rect, Color(col.r, col.g, col.b, 0.9 * (1.0 - t)), false, 2.5)


func _draw_meteors() -> void:
	## R430/R433：流星雨（9083）的**坠落段** —— 直接贴 `fx_meteor.png`
	## （亮核 + 火尾一体烘焙），绘制端只做旋转与缩放。
	## 为什么不再用 draw_circle 叠：同心圆只有硬边，光晕做不出柔和衰减，448 下必然发薄。
	## 只在 [start, land) 区间画；落地之后由 `_bursts`（`meteor_land` 排的那两圈）接手。
	## ⚠️ 位置只能走 `_scroll_dy` 补正 —— `_meteors` 里的键是 to/from，`_fx_pos` 会当场 KeyError。
	if _meteors.is_empty():
		return
	var n := _now()
	for m: Dictionary in _meteors:
		var st := int(m["start"])
		var ld := int(m["land"])
		if n < st:
			continue
		var t := clampf(float(n - st) / maxf(1.0, float(ld - st)), 0.0, 1.0)
		var to: Vector2 = (m["to"] as Vector2) + _scroll_dy(float(m["sc"]))
		# `from` 烘焙时也带着当时的滚动量，跟 `to` 同步补正（差值不变）
		var from: Vector2 = (m["from"] as Vector2) + (to - (m["to"] as Vector2))
		# 加速下坠：t^1.15 —— 有一点点「越落越快」，但不能陡到让星在屏幕外就走完
		var head := from.lerp(to, pow(t, 1.15))
		var dir := to - from
		if dir.length() < 0.01:
			dir = Vector2(0.2, 1)
		dir = dir.normalized()
		if _fx_meteor_tex == null:
			_draw_meteor_fallback(head, dir, t)
			continue
		# 精灵的尾巴朝 -Y，要转到「尾巴朝 -dir」：θ 满足 R(θ)(0,-1) = -dir
		#   ⇒ sinθ = -dir.x，cosθ = dir.y  ⇒  θ = atan2(-dir.x, dir.y)
		var ang := atan2(-dir.x, dir.y)
		var sc := 0.68 + 0.20 * t      # 越接近落点略大一点，读作「逼近」
		draw_set_transform(head, ang, Vector2(sc, sc))
		# 贴图 160×256，头部中心在 (80,176) → 用 (-80,-176) 起画，头部正好落在原点
		draw_texture_rect(_fx_meteor_tex, Rect2(-80, -176, 160, 256), false, Color.WHITE)
		draw_set_transform(_shake_cur, 0.0, Vector2.ONE)


func _draw_meteor_fallback(head: Vector2, dir: Vector2, t: float) -> void:
	## 贴图缺失时的兜底 = R431 那套硬边画法。宁可难看也不能「特效整段消失」，
	## 万一出包时 assets/fx 没跟上，至少还能看出有东西在往下掉。
	var fade := 0.35 + 0.65 * t
	for i in 6:
		var a0 := head - dir * (float(i) * 15.0)
		var a1 := head - dir * (float(i + 1) * 15.0)
		var ta := 0.92 * (1.0 - float(i) / 6.0) * fade
		var tc: Color = METEOR_C_TAIL.lerp(METEOR_C_MID, 1.0 - float(i) / 5.0)
		draw_line(a0, a1, Color(tc.r, tc.g, tc.b, ta), 7.0 - float(i) * 0.6)
	draw_circle(head, 19.0, METEOR_C_OUT)
	draw_circle(head, 13.5, METEOR_C_TAIL)
	draw_circle(head, 9.0, METEOR_C_MID)
	draw_circle(head, 5.5, METEOR_C_CORE)
	draw_circle(head, 3.0, METEOR_C_WHITE)

func _draw_knives() -> void:
	## R433：飞刀（9160）—— 贴图旋转 + 三颗递减柔光做拖尾，刀尖始终朝着飞行方向。
	## 只在 [start, land) 画；落地那一帧交给 `knife_land` 的白火花。
	if _knives.is_empty():
		return
	var n := _now()
	for k: Dictionary in _knives:
		var st := int(k["start"])
		var ld := int(k["land"])
		if n < st:
			continue
		var t := clampf(float(n - st) / maxf(1.0, float(ld - st)), 0.0, 1.0)
		var to: Vector2 = (k["to"] as Vector2) + _scroll_dy(float(k["sc"]))
		var from: Vector2 = (k["from"] as Vector2) + (to - (k["to"] as Vector2))
		# t^0.75：出手快、末段略收，读作「扎进去」而不是匀速平移
		var pos := from.lerp(to, pow(t, 0.75))
		var dir := to - from
		if dir.length() < 0.01:
			dir = Vector2(0.0, -1.0)
		dir = dir.normalized()
		# 拖尾：三颗柔光点，越靠后越淡（比 draw_line 的硬线柔和得多）
		if _fx_glow_tex != null:
			for i in 3:
				var gp := pos - dir * (12.0 + float(i) * 15.0)
				var ga := (0.30 - 0.09 * float(i)) * (1.0 - t * 0.5)
				draw_texture_rect(_fx_glow_tex, Rect2(gp - Vector2(13, 13), Vector2(26, 26)),
						false, Color(0.66, 0.42, 1.0, ga))
		if _fx_knife_tex == null:
			draw_circle(pos, 7.0, Color(1.0, 0.6, 0.15, 0.9))
			continue
		# 刀尖朝 -Y：R(θ)(0,-1) = dir ⇒ sinθ = dir.x，cosθ = -dir.y ⇒ θ = atan2(dir.x, -dir.y)
		var ang := atan2(dir.x, -dir.y)
		draw_set_transform(pos, ang, Vector2(0.62, 0.62))
		# 贴图 96×160，刀身在 y≈4..94 → 取 (48,52) 作轴心，刀尖正好朝前、柄向后拖
		draw_texture_rect(_fx_knife_tex, Rect2(-48, -52, 96, 160), false, Color.WHITE)
		draw_set_transform(_shake_cur, 0.0, Vector2.ONE)


func _knife_land_for(pos: Vector2) -> int:
	## R433：有没有一把**还没到**的飞刀正飞向 `pos`？返回它最晚的落地时刻（0 = 没有）。
	## 给 destroy 用 —— 被刀扎死的单位要等刀落地再演击破。
	var best := 0
	for k: Dictionary in _knives:
		var kt: Vector2 = (k["to"] as Vector2) + _scroll_dy(float(k["sc"]))
		if kt.distance_to(pos) > 6.0:
			continue
		best = maxi(best, int(k["land"]))
	return best


# ---------------------------------------------------------------- R434 火焰 / 护盾 / 冲击波

func _purge_dist(cell: Vector2i, home: Vector2i) -> float:
	## R434：清场冲击波的「波程」—— 按**像素**距离算，横竖格子比例不同也能对齐波前。
	## 用格子曼哈顿距会让「左右两格」与「上下两格」同时到，波看起来是方的。
	var dv := Vector2(float(cell.y - home.y) * CELL_W, float(cell.x - home.x) * CELL)
	return maxf(1.0, dv.length())


func _purge_retime_deaths(home: Vector2i, maxd: float, t0: int) -> void:
	## R434：把清场里每一格的「击破演出」推到**冲击波扫到它**的那一刻。
	## 引擎是先逐个 `_destroy` 再 emit `revelator_purge` —— 那些 destroy 事件早已排好队，
	## 所以这里只能**往后推**、不能重排。三处必须一起推：
	## `_dying`（卡面还在屏上多久）、`destroy_fx`（碎卡 + 爆点）、`death_effects`（死亡）。
	## 只推其中一个，就会出现「卡先碎、火后到」或「火还没到、死亡先结算」。
	var shift := {}
	for d: Dictionary in _dying:
		var c: Vector2i = d.get("cell", Vector2i(-1, -1))
		var want: int = t0 + int(float(_purge_dist(c, home)) / maxd * 560.0) + 170
		var cur: int = int(d.get("hide_at", 0))
		if want > cur:
			shift[c] = want - cur
			d["hide_at"] = want
	if shift.is_empty():
		return
	for ev: Dictionary in _delayed:
		var dd: Dictionary = ev.get("data", {})
		var c2 = dd.get("cell")
		if c2 is Vector2i and shift.has(c2):
			ev["at"] = int(ev.get("at", 0)) + int(shift[c2])


func _draw_breaths() -> void:
	## R645：龙息喷流。素材 `fx_breath_cone.png` 是**左窄右宽**（左端 = 龙口），
	## 所以把原点放在发动者格、按 from→to 的角度旋转，矩形从 0 起算向后铺长度。
	## 三拍：0~26% 吐出去长到满 → 保持（持续烧）→ 58% 之后淡出。
	## ⚠️ 必须在 `_draw_grid_mask()` **之后的屏幕空间**画：跨屏吐息会越过棋盘上下沿，
	##    关在棋盘变换里会被裁成「凭空先炸一下」。
	if _breaths.is_empty() or _fx_breath_tex == null:
		return
	var n := _now()
	for b: Dictionary in _breaths:
		var st := int(b.get("start", 0))
		var du := maxi(1, int(b.get("dur", BREATH_MS)))
		var t := float(n - st) / float(du)
		if t < 0.0 or t >= 1.0:
			continue
		var from: Vector2 = _fx_pos({"pos": b["from"], "sc": b.get("sc", _grid_scroll)})
		var to: Vector2 = _fx_pos({"pos": b["to"], "sc": b.get("sc", _grid_scroll)})
		var d := to - from
		var full := d.length()
		if full < 4.0:
			continue
		# 长度：先慢后快地「吐出去」（抛物线收尾 = 出膛后越飞越快）
		var reach := clampf(t / BREATH_GROW, 0.0, 1.0)
		var ln := maxf(6.0, full * (1.0 - pow(1.0 - reach, 2.2)))
		var a := 1.0
		if t > BREATH_FADE:
			a = 1.0 - clampf((t - BREATH_FADE) / (1.0 - BREATH_FADE), 0.0, 1.0)
		# 火舌高度：跟着张开一点，再叠一层低频抖动 —— 否则是一根静止的贴图棒
		var hh := full * 0.42 * (0.62 + 0.38 * clampf(t / 0.45, 0.0, 1.0))
		hh *= 1.0 + 0.10 * sin(t * 26.0)
		draw_set_transform(from, d.angle(), Vector2.ONE)
		draw_texture_rect(_fx_breath_tex, Rect2(0.0, -hh * 0.5, ln, hh), false,
				Color(1.0, 1.0, 1.0, a))
		draw_set_transform(_shake_cur, 0.0, Vector2.ONE)
		# 命中点：火苗够着之后才亮，跟着整段一起淡出
		if _fx_breath_impact_tex != null and t > BREATH_GROW * 0.82:
			var it := clampf((t - BREATH_GROW * 0.82) / 0.34, 0.0, 1.0)
			var isz := full * (0.26 + 0.20 * it)
			draw_texture_rect(_fx_breath_impact_tex,
					Rect2(to - Vector2(isz, isz) * 0.5, Vector2(isz, isz)), false,
					Color(1.0, 1.0, 1.0, (1.0 - it) * 0.95))


func _draw_flames() -> void:
	## R434：火焰（灰烬龙战吼 / 清场落点）。贴图 fx_flame.png 的锚点是**火球中心**
	## （192×256 里的 (96,178)）→ 绘制时把原点对到火球中心，`size` 就是火球直径。
	## 生命周期分两段：前 30% 迅速张开（火苗窜起来），之后慢慢收 + 淡出；
	## 整体再往上飘 `FLAME_RISE` —— 否则读作「原地放大的一张图」，不是火。
	if _flames.is_empty():
		return
	var n := _now()
	for f: Dictionary in _flames:
		var st := int(f.get("start", 0))
		var du := int(f.get("dur", 600))
		var t := float(n - st) / maxf(1.0, float(du))
		if t < 0.0 or t >= 1.0:
			continue
		var pos: Vector2 = (f["pos"] as Vector2) + _scroll_dy(float(f.get("sc", _grid_scroll)))
		pos.y -= FLAME_RISE * pow(t, 0.55)
		var base: float = float(f.get("size", 96.0))
		# `size` 的语义 = **火球直径**（贴图里火球是 122px）。原来这里漏乘 `base / 122`，
		# 缩放恒在 0.55~1.06 → 改 size 完全没效果，火焰永远按 192×256 原尺寸糊上去。
		var amp := base / 122.0
		var k := 0.0
		if t < 0.30:
			k = amp * (0.55 + 0.51 * clampf(t / 0.30, 0.0, 1.0))
		else:
			k = amp * (1.06 - 0.14 * clampf((t - 0.30) / 0.70, 0.0, 1.0))
		var sy := k * (1.0 + 0.30 * t)          # 纵向多拉一点 = 火往上窜
		var a: float = pow(1.0 - t, 0.75) * 0.95
		var seed := int(f.get("seed", 0))
		# 火星：6 颗，全部由 seed 确定性算出来（不额外维护数组，回放不抖）
		if _fx_ember_tex != null:
			for i in 6:
				var ph := _rev_hash(seed * 7 + i, 13, 5)
				var et := clampf(t * 1.5 - ph * 0.55, 0.0, 1.0)
				if et <= 0.0 or et >= 1.0:
					continue
				var ex: float = (ph - 0.5) * base * 0.95 + sin(et * 5.0 + ph * 9.0) * 5.0
				var ey: float = -base * 0.10 - et * base * (0.55 + 0.45 * ph)
				var es: float = 5.0 + 5.0 * ph
				draw_texture_rect(_fx_ember_tex,
						Rect2(pos + Vector2(ex, ey) - Vector2(es, es) * 0.5, Vector2(es, es)),
						false, Color(1.0, 0.84, 0.52, a * 0.9))
		if _fx_flame_tex == null:
			_draw_flame_fallback(pos, base * 0.62, a)
			continue
		draw_set_transform(pos, 0.0, Vector2(k, sy))
		# R645：`tint` 让同一张橙火贴图也能当紫色龙焰用（默认白色 = 原样）。
		var ftint: Color = f.get("tint", Color(1, 1, 1, 1))
		draw_texture_rect(_fx_flame_tex, Rect2(-96, -178, 192, 256), false,
				Color(ftint.r, ftint.g, ftint.b, a * ftint.a))
		draw_set_transform(_shake_cur, 0.0, Vector2.ONE)


func _draw_flame_fallback(pos: Vector2, r: float, a: float) -> void:
	## 贴图缺失时的兜底（硬边同心圆）。宁可难看也不能让火焰整段消失 ——
	## 万一出包时 assets/fx 没跟上，至少还能看出「这里在烧」。
	draw_circle(pos, r * 0.62, Color(1.0, 0.22, 0.10, 0.30 * a))
	draw_circle(pos, r * 0.44, Color(1.0, 0.34, 0.12, 0.80 * a))
	draw_circle(pos, r * 0.28, Color(1.0, 0.68, 0.16, 0.95 * a))
	draw_circle(pos, r * 0.15, Color(1.0, 0.95, 0.55, a))


func _draw_shield_fx() -> void:
	## R434：电磁屏障被打中 —— 护盾球亮起（贴图）+ 一道电弧甩到攻击者身上。
	## 三拍：0~20% 罩子涨起来，20~62% 保持（轻微脉动），62% 之后淡出。
	## 攻击者的闪红 / 掉血 / 伤害数字由 `_fx_retime_hit` 挪到 `land` 那一刻
	## —— 电弧到哪儿，伤就掉到哪儿。
	if _shield_fx.is_empty():
		return
	var n := _now()
	var st := int(_shield_fx.get("start", 0))
	var du := int(_shield_fx.get("dur", 1))
	var t := float(n - st) / maxf(1.0, float(du))
	if t < 0.0 or t >= 1.0:
		return
	var cell: Vector2i = _shield_fx.get("cell", Vector2i(0, 0))
	var src: Vector2i = _shield_fx.get("src", cell)
	var land := int(_shield_fx.get("land", st + SHIELD_ARC_MS))
	var center := _cell_center(cell)
	var target := _cell_center(src)
	var lit := 1.0
	if t < 0.20:
		lit = t / 0.20
	elif t > 0.62:
		lit = 1.0 - (t - 0.62) / 0.38
	lit = clampf(lit, 0.0, 1.0)
	if lit > 0.01:
		var pulse := 1.0 + 0.05 * sin(float(n) / 55.0)
		var k := (0.62 + 0.32 * minf(1.0, t / 0.20)) * pulse * 0.82
		if _fx_shield_tex != null:
			draw_set_transform(center, 0.0, Vector2(k, k))
			draw_texture_rect(_fx_shield_tex, Rect2(-96, -96, 192, 192), false,
					Color(1, 1, 1, lit))
			draw_set_transform(_shake_cur, 0.0, Vector2.ONE)
		else:
			draw_arc(center, 46.0 * k, 0.0, TAU, 32,
					Color(0.62, 0.92, 1.0, 0.85 * lit), 2.5)
	# 电弧只在「打进去」那一段可见，之后交给攻击者身上的爆点接力
	if n >= st + 50 and n <= land + 100:
		var bolt_a: float = clampf(float(n - (st + 50)) / 90.0, 0.0, 1.0)
		_draw_arc_bolt(center.lerp(target, 0.26), target, n, bolt_a)


func _paralyze_drop(data: Dictionary, n: int) -> void:
	## R436：麻痹塞牌的入袋演出 —— 一张小卡从启示者飞进弃牌区，落地那一刻弃牌区被电住。
	## · 连塞合并：`PARALYZE_MERGE_MS` 内的后续张数并进正在飞的那一张（角标 ×N），
	##   不重新起飞 —— 五段技能连塞 5 张若逐张飞，读起来像弃牌区在抽搐。
	## · 已经落地（`_paralyze_fx` 正在播）就只加强电流，不重放飞卡。
	## · 起点取启示者卡面上沿（它才是施法者）；从屏幕外飞进来会读成「凭空冒出一张牌」。
	var dst := _zone_rect("discard").get_center()
	if n - _paralyze_last < PARALYZE_MERGE_MS:
		_paralyze_last = n
		if not _paralyze_fly.is_empty():
			var cur: Dictionary = _paralyze_fly[_paralyze_fly.size() - 1]
			cur["count"] = int(cur.get("count", 1)) + 1
		elif not _paralyze_fx.is_empty():
			_paralyze_fx["power"] = minf(1.8, float(_paralyze_fx.get("power", 1.0)) + 0.35)
		return
	_paralyze_last = n
	var from := dst + Vector2(-300.0, -210.0)
	var src_cell: Vector2i = data.get("cell", Vector2i(-1, -1))
	if src_cell.x >= 0 and src_cell.y >= 0:
		from = _cell_center(src_cell) + Vector2(0, -CELL * 0.34)
	from.y = clampf(from.y, 96.0, dst.y - 60.0)
	_paralyze_fly.append({"from": from, "to": dst, "start": n,
			"dur": PARALYZE_FLY_MS, "count": 1})
	sfx.play("draw")


func _draw_paralyze_fx() -> void:
	## R436：麻痹塞牌 —— ① 小卡飞向弃牌区；② 落地后弃牌区被一圈黄色电流缠住。
	## 画在最上层 UI（`_draw_curse_show()` 之后），此时本帧的震屏变换已经复位，
	## 所以自绘贴图要还原成**零偏移**而不是 `_shake_cur` —— 临时换掉，退出时还原。
	var keep_shake := _shake_cur
	_shake_cur = Vector2.ZERO
	var n := _now()
	for f in _paralyze_fly:
		var t := clampf(float(n - int(f.get("start", 0))) / maxf(1.0, float(f.get("dur", 1))),
				0.0, 1.0)
		if t >= 1.0:
			continue
		var e := t * t * (3.0 - 2.0 * t)               # smoothstep：匀速飞像 UI 位移
		var fp: Vector2 = f.get("from", Vector2.ZERO)
		var tp: Vector2 = f.get("to", Vector2.ZERO)
		var p := fp.lerp(tp, e)
		p.y -= sin(t * PI) * 30.0                     # 抛物线：直线飞像 UI 位移，不像「扔牌」
		_draw_paralyze_mini(p, lerpf(1.0, 0.72, e), clampf(t / 0.10, 0.0, 1.0),
				int(f.get("count", 1)), lerpf(-0.16, 0.0, e))
	if _paralyze_fx.is_empty():
		return
	var st := int(_paralyze_fx.get("start", 0))
	var du := int(_paralyze_fx.get("dur", 1))
	var tt := float(n - st) / maxf(1.0, float(du))
	if tt < 0.0 or tt >= 1.0:
		return
	var rect := _zone_rect("discard")
	var ctr := rect.get_center()
	var power := float(_paralyze_fx.get("power", 1.0))
	var lit := 1.0
	if tt < 0.10:
		lit = tt / 0.10
	elif tt > 0.55:
		lit = 1.0 - (tt - 0.55) / 0.45
	lit = clampf(lit, 0.0, 1.0) * minf(1.25, power)
	if lit <= 0.01:
		return
	# ① 底光：一圈暖黄光晕把这一格点亮（缺贴图就跳过 —— 不用 draw_circle 凑硬边）
	if _fx_glow_tex != null:
		var gk := rect.size.x / 128.0 * 2.10
		draw_set_transform(ctr, 0.0, Vector2(gk, gk))
		draw_texture_rect(_fx_glow_tex, Rect2(-64, -64, 128, 128), false,
				Color(1.00, 0.80, 0.22, 0.55 * lit))
		draw_set_transform(_shake_cur, 0.0, Vector2.ONE)
	# ② 黄色描边：电缠住的是**这一格**，不是整块右栏。亮度吃帧号才像通电，
	#    恒定亮度会读成「这个方块被选中了」。
	var flick := 0.60 + 0.32 * sin(float(n) / 58.0)
	draw_rect(rect.grow(2.5), Color(1.00, 0.86, 0.32, flick * lit), false, 2.0)
	# ③ 电弧：从方块外沿各个方向甩进来，相位吃帧号 —— 静止的电弧读成一根发光管子
	# 4~6 条：第一版 3+power*2（最多 7 条）叠在一起是一团乱线，方块上的图标和
	# 「弃牌」两个字全被盖住，反而看不出被电的是哪一格；3 条又只在左右两撇。
	var bolts := clampi(3 + int(round(power * 1.5)), 4, 6)
	for i in bolts:
		var ph := float(n) / 70.0 + float(i) * 2.37
		# 起始相位偏 0.52 rad：不偏的话 4 条里正好有两条是正上/正下，
		# 顺方块竖边拉成一条，读起来像电流从上个方块「穿」下来的。
		var ang := TAU * float(i) / float(bolts) + 0.52 + 0.34 * sin(ph * 0.9 + float(i))
		# ⚠️ 方块是**矩形**（ZONE_W 80 × ZONE_H 96），别拿宽度当统一半径：
		#    第一版 `rect.size.x * 0.78` 在竖直方向整整多出 14px，出图就是一条电流
		#    从「消耗」直穿「弃牌」落到「卡组」。按 x/y 各自算才是贴边的椭圆。
		# x 往外多给一点（左右是空地，电花喷出去才读得出「在放电」），
		# y 收到 0.48 刚好贴边 —— 上下紧挨着「消耗」和「卡组」，一喷就穿到人家身上。
		var outer := ctr + Vector2(cos(ang) * rect.size.x * 0.62,
				sin(ang) * rect.size.y * 0.48)
		var inner := ctr + Vector2(cos(ang) * rect.size.x * 0.36,
				sin(ang) * rect.size.y * 0.34)
		_draw_arc_bolt(outer, inner, n + i * 53, lit * 0.92, _fx_arc_elec_tex, 0.36)
	# ④ 火星：从方块上沿往上窜 —— 接着 R434「火焰有火星」的同一套语汇
	if _fx_ember_tex != null:
		for i in 5:
			var life := fmod(float(n) / 520.0 + float(i) * 0.37, 1.0)
			var ex := ctr.x + (float(i) - 2.0) * (rect.size.x * 0.26) \
					+ sin(life * 7.0 + float(i)) * 5.0
			var ey := ctr.y - rect.size.y * 0.30 - life * 46.0
			draw_texture_rect(_fx_ember_tex, Rect2(ex - 7, ey - 7, 14, 14), false,
					Color(1.00, 0.86, 0.34, (1.0 - life) * 0.85 * lit))
	_shake_cur = keep_shake


func _draw_paralyze_mini(pos: Vector2, k: float, a: float, count: int, rot: float) -> void:
	## R436：飞向弃牌区的那张「麻痹」小卡 —— 黄框深底 + 两个字（缩到 0.34 还认得出）。
	## 不画完整卡面：这个尺寸下卡面细节全糊成一团，反而读不出「进去的是哪张」。
	## ⚠️ 尺寸别再往小改：42×52 + 落点 0.46 缩放在 720p 下只有 24px 宽，
	##    「麻痹」两字糊成一坨黄斑 —— 第一版就是这样，放大到 60×74 / 落点 0.72 才认得出。
	var r := Rect2(-30, -37, 60, 74)
	# 飞行中歪着、落袋才摆正：不转的话读成「一个 UI 元素在位移」，不像被扔过去
	draw_set_transform(pos, rot, Vector2(k, k))
	if _fx_glow_tex != null:                     # 黄光托底：空中一眼能追到它在飞
		draw_texture_rect(_fx_glow_tex, Rect2(-54, -54, 108, 108), false,
				Color(1.00, 0.82, 0.24, 0.58 * a))
	# 硬边外描边两层：柔光叠在浅色草地上几乎看不出（0.34 的黄 + 浅绿 ≈ 没变化），
	# 得靠边缘对比才立得住 —— 「贴图给形状、描边给对比」。
	draw_rect(r.grow(7.0), Color(1.00, 0.84, 0.30, 0.20 * a), false, 3.0)
	draw_rect(r.grow(3.0), Color(1.00, 0.88, 0.42, 0.42 * a), false, 2.0)
	draw_rect(r.grow(2.5), Color(0.06, 0.05, 0.03, 0.55 * a), true)
	draw_rect(r, Color(0.15, 0.12, 0.06, 0.96 * a), true)
	draw_rect(r, Color(1.00, 0.84, 0.28, a), false, 1.8)
	_draw_string_center(_font_bold, 16, "麻痹", Vector2(0, 6), Color(1.00, 0.91, 0.55, a), -1)
	if count > 1:
		_draw_string_center(_font_bold, 13, "×%d" % count, Vector2(0, -22),
				Color(1.00, 0.96, 0.80, a), -1)
	draw_set_transform(_shake_cur, 0.0, Vector2.ONE)


func _draw_arc_bolt(from: Vector2, to: Vector2, n: int, a: float,
		tex: Texture2D = null, thick := 1.0) -> void:
	## R434：一截贴图电弧沿两点连线铺开（每段旋转对齐 + 各自侧向抖动）。
	## 段长按 128px 缩放、段数按距离算，抖动相位吃帧号 → 读起来是会跳的电。
	## R436：`tex` 可换（默认蓝白 `fx_arc.png`）—— 麻痹塞牌走黄色的 `fx_arc_elec.png`。
	## `thick` = 贴图的**纵向**比例。贴图固定 64px 高，段长短的时候（麻痹那个环只有
	## 22px 一段）不压扁就会变成一根竖长条 —— 第一版出图是两条竖线从「消耗」直穿到
	## 「卡组」。护盾那条段长 30px 以上，用默认 1.0 保持 R434 的形状。
	var bolt_tex: Texture2D = _fx_arc_tex if tex == null else tex
	var vec := to - from
	var dist := vec.length()
	if dist < 4.0:
		return
	var dir := vec / dist
	var ang := dir.angle()
	var segs := clampi(int(dist / 34.0) + 1, 1, 8)
	var seg_len := dist / float(segs)
	for i in segs:
		var mid := from + dir * (seg_len * (float(i) + 0.5))
		var wob := sin(float(n) / 42.0 + float(i) * 2.1) * 9.0 * thick
		mid += Vector2(-dir.y, dir.x) * wob
		draw_set_transform(mid, ang, Vector2(seg_len / 128.0 * 1.35, thick))
		if bolt_tex == null:
			draw_line(Vector2(-seg_len * 0.5, 0), Vector2(seg_len * 0.5, 0),
					Color(1.0, 0.86, 0.40, a), 2.0)
		else:
			draw_texture_rect(bolt_tex, Rect2(-64, -32, 128, 64), false,
					Color(1, 1, 1, a))
		draw_set_transform(_shake_cur, 0.0, Vector2.ONE)


func _draw_purge_wave() -> void:
	## R434：第三阶段清场的冲击波 —— 一圈贴图环从启示者身上**径向放大**到铺满全场。
	## 主环 + 后面拖一圈暖色余波；火焰由各格 `_flames` 在波前扫到时点火。
	if _purge_wave.is_empty():
		return
	var n := _now()
	var st := int(_purge_wave.get("start", 0))
	var du := int(_purge_wave.get("dur", PURGE_WAVE_MS))
	var t := float(n - st) / maxf(1.0, float(du))
	if t < 0.0 or t >= 1.0:
		return
	var pc: Vector2i = _purge_wave.get("cell", Vector2i(0, 0))
	var center := _cell_center(pc)
	# 前 72% 的时间扩到最大，之后只淡出不扩 —— 波要「一下子扫过去」，
	# 按全程线性扩会读成「一圈慢慢长大的环」。
	var tw := clampf(t / 0.72, 0.0, 1.0)
	var rad: float = GRID_W * (0.16 + 1.05 * pow(tw, 0.55))
	var a: float = pow(1.0 - t, 1.10)
	if _fx_wave_tex == null:
		draw_arc(center, rad, 0.0, TAU, 48, Color(1.0, 0.90, 0.72, a), 4.0)
		draw_arc(center, rad * 0.82, 0.0, TAU, 48, Color(1.0, 0.58, 0.30, a * 0.5), 2.0)
		return
	var k := rad / 128.0
	draw_set_transform(center, 0.0, Vector2(k, k * 0.82))
	draw_texture_rect(_fx_wave_tex, Rect2(-128, -128, 256, 256), false,
			Color(1, 1, 1, minf(1.0, a * 1.45)))
	draw_set_transform(_shake_cur, 0.0, Vector2.ONE)
	if t > 0.10:
		var k2 := rad * 0.70 / 128.0
		draw_set_transform(center, 0.0, Vector2(k2, k2 * 0.82))
		draw_texture_rect(_fx_wave_tex, Rect2(-128, -128, 256, 256), false,
				Color(1.0, 0.82, 0.52, minf(1.0, a * 0.75)))
		draw_set_transform(_shake_cur, 0.0, Vector2.ONE)


func _draw_naval_beam() -> void:
	## R431/R433：舰炮（9201）的**竖直激光** —— 落在被打的那一列，不从启示者身上发出。
	## 三拍：预热细线（从上划到列底）→ 主光柱张开 → 淡出。
	## 光柱本体是 `fx_beam.png`：横向「红→橙→黄→白」的衰减已烘焙好，纵向拉伸即可
	## （原来用五条 draw_line 叠，边缘是刀的，柱身没有质感）。
	## 画在棋盘遮罩**之后**（屏幕空间）：光柱要从画面顶端一路下来，遮罩会把上半段裁掉。
	if _naval_beam.is_empty():
		return
	var n := _now()
	var ld := int(_naval_beam.get("land", 0))
	var ed := int(_naval_beam.get("end", 0))
	if n > ed:
		return
	var cx := GRID_X + float(int(_naval_beam.get("col", 0))) * CELL_W + CELL_W / 2.0
	var top := -14.0
	# 列底：这一列最后一个有单位的格子下沿（没有目标 → 可视窗底）
	var bot := GRID_Y + GRID_H
	var br := int(_naval_beam.get("bot_row", -1))
	if br >= 0:
		bot = GRID_Y + float(br + 1) * CELL - _grid_scroll + 6.0
	var hgt := maxf(24.0, bot - top)
	# ① 预热：一道细亮线从上往下「划」到列底 —— 划到底那一刻就是伤害落地
	if n < ld:
		var st0 := int(_naval_beam.get("start", n))
		var pt := clampf(float(n - st0) / float(maxi(1, ld - st0)), 0.0, 1.0)
		var tip := lerpf(top, bot, pt)
		if _fx_beam_tex != null:
			# 同一条柱体贴图横向压窄 = 细线，边缘自然是柔的（不是一根硬棍）
			draw_texture_rect(_fx_beam_tex, Rect2(cx - 9.0, top, 18.0, tip - top), false,
					Color(1, 1, 1, 0.9))
		else:
			draw_line(Vector2(cx, top), Vector2(cx, tip), Color(1, 0.62, 0.22, 0.45), 11.0)
			draw_line(Vector2(cx, top), Vector2(cx, tip), Color(1, 0.98, 0.92, 0.95), 2.5)
		if _fx_glow_tex != null:
			draw_texture_rect(_fx_glow_tex, Rect2(cx - 18, tip - 18, 36, 36), false,
					Color(1.0, 0.92, 0.70, 0.95))
		return
	# ② 主光柱：宽度先张开（0 → 全宽 130ms），末段淡出
	var fade := 1.0
	var hold_end := ld + NAVAL_BEAM_HOLD_MS
	if n > hold_end:
		fade = 1.0 - clampf(float(n - hold_end) / float(NAVAL_BEAM_FADE_MS), 0.0, 1.0)
	var grow := clampf(float(n - ld) / 130.0, 0.0, 1.0)
	var w := 118.0 * grow
	if _fx_beam_tex != null:
		draw_texture_rect(_fx_beam_tex, Rect2(cx - w * 0.5, top, w, hgt), false,
				Color(1, 1, 1, fade))
	else:
		draw_line(Vector2(cx, top), Vector2(cx, bot), Color(1.0, 0.22, 0.10, 0.46 * fade), 104.0)
		draw_line(Vector2(cx, top), Vector2(cx, bot), Color(1.0, 0.36, 0.12, 0.66 * fade), 62.0)
		draw_line(Vector2(cx, top), Vector2(cx, bot), Color(1.0, 0.72, 0.18, 0.88 * fade), 28.0)
		draw_line(Vector2(cx, top), Vector2(cx, bot), Color(1.0, 0.96, 0.58, 0.94 * fade), 8.0)
		draw_line(Vector2(cx, top), Vector2(cx, bot), Color(1, 1, 1, 0.98 * fade), 2.6)
	# 柱身往上流的三道亮带（相位错开，读作「持续灌注」）——
	# 用柔光贴图而不是细线，横向才有衰减、不会像三根铁箍
	if _fx_shine_tex != null:
		for k in 3:
			var ph := fmod(float(n - ld) * 0.00085 + float(k) / 3.0, 1.0)
			var yy := lerpf(bot, top, ph)
			var sw := w * 0.92
			draw_texture_rect(_fx_shine_tex, Rect2(cx - sw * 0.5, yy - 8.0, sw, 16.0), false,
					Color(1, 1, 1, 0.70 * fade * (1.0 - ph * 0.45)))
	# ③ 柱底：柔光亮斑 + 横向散光（打穿地面的那一下）
	if _fx_glow_tex != null:
		draw_texture_rect(_fx_glow_tex, Rect2(cx - 64 * grow, bot - 42 * grow, 128 * grow, 84 * grow),
				false, Color(1.0, 0.52, 0.18, 0.80 * fade))
		draw_texture_rect(_fx_glow_tex, Rect2(cx - 26 * grow, bot - 26 * grow, 52 * grow, 52 * grow),
				false, Color(1.0, 0.96, 0.74, 0.95 * fade))
		draw_texture_rect(_fx_glow_tex, Rect2(cx - 100 * grow, bot - 9, 200 * grow, 18),
				false, Color(1.0, 0.70, 0.26, 0.55 * fade))

func _draw_laser_aim() -> void:
	## R722：激光巨炮（9241）这一轮要打的两列的**提示线**（店长口径：玩家回合开始就要亮）。
	## 数据只读 `engine.state.laser_aim_cols` —— 引擎在**玩家回合开始**摇好，开火照单执行；
	## 界面**绝不**自己摇，否则提示线和真挨打的两列会分叉（那比不提示更糟）。
	## 只在**玩家回合**亮：敌方回合再提示没有任何操作空间，只会挡视线。
	## 与空袭准星（`_draw_air_raid_marks`，红角括号点单格）刻意分开：这是**整列**的警告。
	## 可读性上吃过一次亏（R722 出图）：单纯一层淡红底在这个关卡的水面 / 木桥底图上**基本
	## 看不见**，所以现在靠三样叠加 —— ① 更实的底色 ② 一条自上而下循环的**锁定扫描带**
	##（有东西在扫，眼睛才会停）③ 列底粗横杠 + 双箭头。
	if engine == null:
		return
	if engine.current_side != GameEngine.SIDE_SELF:
		return
	var cols: Array = engine.state.laser_aim_cols
	if cols.is_empty():
		return
	# 炮还在不在：拆掉之后残留的列号不该继续亮着（数据清空发生在下个回合开始）
	var gun_cell := Vector2i(-1, -1)
	for gc: Vector2i in engine.state.board:
		var gq := engine.state.unit_at(gc)
		if gq != null and gq.owner == GameEngine.SIDE_OPPONENT \
				and gq.card.traits.has(GameEngine.LASER_TRAIT):
			gun_cell = gc
			break
	if gun_cell.x < 0:
		return
	var t := float(_now()) / 1000.0
	var pulse := (sin(t * 2.6) + 1.0) * 0.5
	var fill_col := Color(1.0, 0.30, 0.20, 0.085 + pulse * 0.055)
	var edge_col := Color(1.0, 0.46, 0.24, 0.45 + pulse * 0.35)
	var bar_col := Color(1.0, 0.70, 0.36, 0.55 + pulse * 0.40)
	for cv: Variant in cols:
		var col := int(cv)
		var x0 := GRID_X + float(col) * CELL_W
		# 只铺**炮的前方**：炮身后那一格也铺会让它自己那张卡发红，读成「它在挨打」
		var top := GRID_Y + float(gun_cell.x + 1) * CELL - _grid_scroll
		var bot := GRID_Y + float(FieldState.BOARD_ROWS) * CELL - _grid_scroll
		if bot <= top:
			continue
		draw_rect(Rect2(x0, top, CELL_W, bot - top), fill_col, true)
		# ① 锁定扫描带：一条亮带自上而下循环（1.3s 一轮，两列相位错开）——
		#    静态色块在亮底图上会被洗掉，「有东西在扫」才读得出这两列被点名了。
		var sweep := fmod(t / 1.3 + float(col) * 0.17, 1.0)
		var sy := lerpf(top, bot, sweep)
		var fade_s := 1.0 - absf(sweep - 0.5) * 1.2
		draw_rect(Rect2(x0, sy, CELL_W, 34.0),
				Color(1.0, 0.55, 0.30, maxf(0.0, 0.16 * fade_s)), true)
		draw_line(Vector2(x0, sy), Vector2(x0 + CELL_W, sy),
				Color(1.0, 0.80, 0.54, 0.55 * pulse + 0.20), 2.0)
		# ② 两侧纵向虚线（13 实 / 10 空）：比实线更像「警告线」，又不抢卡面
		for sx in [x0 + 1.5, x0 + CELL_W - 1.5]:
			var yy := top
			while yy < bot:
				draw_line(Vector2(sx, yy), Vector2(sx, minf(yy + 13.0, bot)), edge_col, 2.5)
				yy += 23.0
		# ③ 列底：粗横杠 + 两个向下的箭头 —— 指「这一列要挨炮」
		draw_line(Vector2(x0 + 4.0, bot - 2.0), Vector2(x0 + CELL_W - 4.0, bot - 2.0),
				bar_col, 4.0)
		var cx := x0 + CELL_W * 0.5
		for k in 2:
			var ay := bot - 12.0 - float(k) * 11.0
			draw_line(Vector2(cx - 8.0, ay - 6.0), Vector2(cx, ay), bar_col, 2.5)
			draw_line(Vector2(cx + 8.0, ay - 6.0), Vector2(cx, ay), bar_col, 2.5)
	# 角标：挂在**炮的下方**（炮身那格下沿再往下 16px）。挂上方会被顶带 / 炮自己的卡面
	# 挤掉（R722 第一次出图就是这样，字被炮的美术和「敌方攻击力」压住），下方才是空的。
	var board_cx := GRID_X + float(FieldState.BOARD_COLS) * CELL_W * 0.5
	var tag_y := GRID_Y + float(gun_cell.x + 1) * CELL - _grid_scroll + 16.0
	tag_y = clampf(tag_y, GRID_Y + 14.0, GRID_Y + GRID_H - 14.0)
	_draw_string_box_center(_font_bold, UI_FS_LABEL, "瞄准 · 两列齐射",
			Vector2(board_cx, tag_y), Color(1.0, 0.88, 0.78))


func _naval_beam_land_for(cell: Vector2i) -> int:
	## R431：这一格所在列是不是正在挨舰炮的光柱？是 → 返回光柱**落地时刻**（0 = 没有）。
	## 给 `fx_impact` 用 —— 伤害数字 / 掉血要等光柱落到这一列，不能先冒出来。
	if _naval_beam.is_empty():
		return 0
	if cell.y != int(_naval_beam.get("col", -1)):
		return 0
	var ld := int(_naval_beam.get("land", 0))
	return ld if ld > _now() else 0

func _draw_cannon_beams() -> void:
	## R449：充能巨炮（9139，第二层「双机炮阵」）的**竖直激光炮击**。
	## 用户口径：「炮为纵向，从敌人 HP 后方发射」—— 炮口固定在画面顶端（敌方 HP 行之上、
	## 被顶栏挡住 = 读作「从 HP 后方打出来」），光柱沿这一列笔直落到**被点名的那一格**。
	## 三拍：蓄能（炮口聚光 + 细光丝划到目标格）→ 主光柱张开 → 淡出。
	## 与舰炮（9201）分工 —— 舰炮是整列覆盖的暖色火柱，这边是点穴式冷色激光。
	## 必须画在棋盘遮罩**之后**（屏幕空间）：光柱要从画面顶端一路下来，遮罩会把上半段裁掉。
	if _cannon_beams.is_empty():
		return
	var n := _now()
	for b: Dictionary in _cannon_beams:
		var st := int(b.get("start", n))
		var ld := int(b.get("land", n))
		var ed := int(b.get("end", n))
		if n > ed:
			continue
		var ctr := _cell_center(b.get("cell", Vector2i(0, 0)))
		var cx := ctr.x
		# R449 修正：命中点 = **卡牌中心**。原来取 `ctr.y + CELL / 2`（格子底部），
		# 光柱越过整张卡一直戳到卡脚，读起来像「光打在卡的下面」。现在光柱末端与
		# 所有落点特效统一以卡心 `hit_y` 为锚。
		var hit_y := ctr.y
		var bot := hit_y
		# R722：`top` 可由调用方覆盖 —— 激光巨炮从自己身上起画，充能巨炮仍用画面顶端。
		var top := float(b.get("top", CANNON_MUZZLE_Y))
		var hgt := maxf(24.0, bot - top)
		var chg := clampf(float(n - st) / float(maxi(1, ld - st)), 0.0, 1.0)
		# ① 蓄能：细光丝从上「画」到目标格 —— 划到底那一刻就是伤害落地
		if n < ld:
			var tip := lerpf(top, bot, chg)
			if _fx_laser_tex != null:
				# 同一条柱体横向压窄 = 光丝，边缘自然是柔的（不是一根硬棍）
				draw_texture_rect(_fx_laser_tex, Rect2(cx - 7.0, top, 14.0, tip - top), false,
						Color(1, 1, 1, 0.30 + 0.55 * chg))
			else:
				draw_line(Vector2(cx, top), Vector2(cx, tip), Color(0.40, 0.76, 1.0, 0.45), 9.0)
				draw_line(Vector2(cx, top), Vector2(cx, tip), Color(0.92, 0.99, 1.0, 0.90), 2.0)
			if _fx_glow_tex != null:
				# 炮口那一团蓝白光（越蓄越亮）；目标格给个渐渐亮起来的准星光斑
				draw_texture_rect(_fx_glow_tex, Rect2(cx - 30, top - 6, 60, 34), false,
						Color(0.55, 0.85, 1.0, 0.35 + 0.45 * chg))
				draw_texture_rect(_fx_glow_tex, Rect2(cx - 26, bot - 26, 52, 52), false,
						Color(0.62, 0.90, 1.0, 0.35 + 0.55 * chg))
			continue
		# ② 主光柱：宽度 0 → 全宽（110ms 张开），末段淡出
		var fade := 1.0
		var hold_end := ld + CANNON_BEAM_HOLD_MS
		if n > hold_end:
			fade = 1.0 - clampf(float(n - hold_end) / float(CANNON_BEAM_FADE_MS), 0.0, 1.0)
		var grow := clampf(float(n - ld) / 110.0, 0.0, 1.0)
		var w := CANNON_BEAM_W * grow
		if _fx_laser_tex != null:
			# 外泛光：比本体宽近一倍、低透明度 —— 贴着卡面的窄柱容易读成「一根线」，
			# 加这层才有「光束打在空气里」的体积感（舰炮靠整列铺开，这边只能靠加宽）。
			draw_texture_rect(_fx_laser_tex, Rect2(cx - w * 0.95, top, w * 1.9, hgt), false,
					Color(0.42, 0.70, 1.0, 0.30 * fade))
			draw_texture_rect(_fx_laser_tex, Rect2(cx - w * 0.5, top, w, hgt), false,
					Color(1, 1, 1, fade))
			# 白芯加压：贴图芯只有 5.5px，拉宽后容易发糊 → 叠一条窄柱提锐
			draw_texture_rect(_fx_laser_tex, Rect2(cx - w * 0.16, top, w * 0.32, hgt), false,
					Color(1, 1, 1, 0.55 * fade))
		else:
			draw_line(Vector2(cx, top), Vector2(cx, bot), Color(0.22, 0.45, 1.0, 0.42 * fade), w)
			draw_line(Vector2(cx, top), Vector2(cx, bot), Color(0.50, 0.88, 1.0, 0.72 * fade), w * 0.5)
			draw_line(Vector2(cx, top), Vector2(cx, bot), Color(1, 1, 1, 0.95 * fade), 3.0)
		# 柱身沿着**下落方向**流的两道亮带（相位错开 → 持续灌注；染成冷色，别抢激光的芯）
		if _fx_shine_tex != null:
			for k in 2:
				var ph := fmod(float(n - ld) * 0.0011 + float(k) / 2.0, 1.0)
				var yy := lerpf(top, bot, ph)
				var sw := w * 0.86
				draw_texture_rect(_fx_shine_tex, Rect2(cx - sw * 0.5, yy - 7.0, sw, 14.0), false,
						Color(0.66, 0.93, 1.0, 0.60 * fade * (0.4 + 0.6 * (1.0 - ph))))
		# ③ 炮口反冲：一炮打出去，顶端那团光最亮
		if _fx_glow_tex != null:
			draw_texture_rect(_fx_glow_tex, Rect2(cx - 74, top - 12, 148, 62), false,
					Color(0.70, 0.92, 1.0, 0.80 * fade))
		# ④ 命中光（**打底**）：大范围蓝晕 → 卡心白芯（竖直拉长 = 光束被「顶住」）→ 横向散光
		#    ⚠️ 绘制顺序必须是 光晕 → 冲击环 → 爆点 → 碎屑。第一版把光晕排在爆点**之后**，
		#    44×52 的白点配 0.95 alpha 直接把爆点的光刺盖成一块白饼（340ms 截图里只剩
		#    「一团白」）。爆点是这套特效里唯一有细结构的东西，必须压在最上层。
		if _fx_glow_tex != null:
			draw_texture_rect(_fx_glow_tex,
					Rect2(cx - 96 * grow, hit_y - 62 * grow, 192 * grow, 124 * grow), false,
					Color(0.34, 0.66, 1.0, 0.70 * fade))
			draw_texture_rect(_fx_glow_tex,
					Rect2(cx - 30 * grow, hit_y - 64 * grow, 60 * grow, 128 * grow), false,
					Color(0.82, 0.96, 1.0, 0.80 * fade))
			# 卡心白点缩到 32×38：它只负责「接触点亮一下」，最亮的那一点交给爆点白核
			draw_texture_rect(_fx_glow_tex,
					Rect2(cx - 16 * grow, hit_y - 19 * grow, 32 * grow, 38 * grow), false,
					Color(1, 1, 1, 0.72 * fade))
			draw_texture_rect(_fx_glow_tex,
					Rect2(cx - 132 * grow, hit_y - 10, 264 * grow, 20), false,
					Color(0.52, 0.86, 1.0, 0.55 * fade))
		# ⑤ 冲击环：两圈错峰的圆环（炸开），全部锚在卡牌中心
		if n >= ld and _fx_wave_tex != null:
			for k in 2:
				var rk := clampf(float(n - ld - k * 95) / CANNON_HIT_RING_MS, 0.0, 1.0)
				if rk <= 0.0 or rk >= 1.0:
					continue
				# 第二圈小一点、慢一档 = 冲击波有厚度，不是单层圆圈
				var rr := lerpf(30.0 - 7.0 * k, 112.0 - 22.0 * k, rk) * (0.62 + 0.38 * grow)
				draw_texture_rect(_fx_wave_tex,
						Rect2(cx - rr, hit_y - rr, rr * 2.0, rr * 2.0), false,
						Color(0.62, 0.92, 1.0, pow(1.0 - rk, 1.6) * 0.85))
		# ⑥ 爆点：白核 + 放射光刺 + 细环（R449 新贴图 `fx_hit_burst.png`）。
		#    用户口径「需要额外添加命中处特效」—— 光柱原来只是「穿过去」，这一层才是
		#    「打中」的那一下。炸开后缓慢放大 + 淡出，比单纯闪现更像被崩开的东西。
		if n >= ld and _fx_hit_burst_tex != null:
			var bt := clampf(float(n - ld) / CANNON_HIT_RING_MS, 0.0, 1.0)
			var bs := lerpf(0.55, 1.35, pow(bt, 0.45)) * (0.72 + 0.28 * grow)
			var ba: float = pow(1.0 - bt, 1.5)
			draw_texture_rect(_fx_hit_burst_tex,
					Rect2(cx - 96.0 * bs, hit_y - 96.0 * bs, 192.0 * bs, 192.0 * bs), false,
					Color(1, 1, 1, ba))
		# ⑦ 碎屑：自上而下打穿 → 往外迸并往下掉（`et*et` 那项就是重力）
		if n >= ld and _fx_ember_tex != null:
			for i in 8:
				var ph := _rev_hash(4491 + i, 17, 5)
				var et := clampf(float(n - ld) / 430.0 - ph * 0.20, 0.0, 1.0)
				if et <= 0.0 or et >= 1.0:
					continue
				var ang := TAU * float(i) / 8.0 + (ph - 0.5) * 0.8
				var spd: float = 1.0 - pow(1.0 - et, 2.0)
				var dist := (20.0 + 52.0 * ph) * spd
				var ex := cx + cos(ang) * dist
				var ey := hit_y + sin(ang) * dist * 0.70 + et * et * 52.0
				var es := 6.0 + 7.0 * ph
				draw_texture_rect(_fx_ember_tex,
						Rect2(ex - es * 0.5, ey - es * 0.5, es, es), false,
						Color(0.74, 0.94, 1.0, pow(1.0 - et, 1.3) * 0.95))

func _cannon_tower_line(from: Vector2i, to: Vector2i) -> Array[Vector2i]:
	## R957i：聚能塔的弹道格序列（**不含起点、含终点**）。逐格推火点用。
	## 每步只走一个轴（先走差值大的那根轴，平手先横走）—— 棋盘上「斜线」不是合法位移，
	## 走成斜的会让炮弹看起来穿过两个格子的夹角。
	var out: Array[Vector2i] = []
	var cur := from
	var guard := 0
	while cur != to and guard < 32:
		guard += 1
		var dx := to.x - cur.x
		var dy := to.y - cur.y
		if absi(dx) >= absi(dy):
			if dx != 0:
				cur = Vector2i(cur.x + signi(dx), cur.y)
			else:
				cur = Vector2i(cur.x, cur.y + signi(dy))
		else:
			if dy != 0:
				cur = Vector2i(cur.x, cur.y + signi(dy))
			else:
				cur = Vector2i(cur.x + signi(dx), cur.y)
		out.append(cur)
	return out


func _cannon_tower_land_for(cell: Vector2i) -> int:
	## R957i：这一格是不是正挨聚能塔的炮弹？是 → 返回**落地时刻**（0 = 没有）。
	## 给 `fx_impact` 用 —— 伤害数字与爆点要等炮弹飞到了才落。
	## 过期的（已经落过、或上一轮的）一律返回 0：与 `_cannon_beam_land_for` 同一条判据。
	var at := int(_cannon_tower_lands.get(cell, 0))
	return at if at > _now() else 0


func _cannon_beam_land_for(cell: Vector2i) -> int:
	## R449：这一格是不是正挨充能巨炮的激光？是 → 返回激光**落地时刻**（0 = 没有）。
	## 给 `destroy` 用 —— 被点名的单位要等激光落下来才演击破，不能卡先炸开。
	var hit := 0
	for b: Dictionary in _cannon_beams:
		if (b.get("cell", Vector2i(-1, -1)) as Vector2i) != cell:
			continue
		var ld := int(b.get("land", 0))
		if ld > _now():
			hit = maxi(hit, ld)
	return hit

func _meteor_land_for(pos: Vector2) -> int:
	## R430：有没有一颗**还没落地**的流星砸在 `pos` 附近？返回它最晚的落地时刻（0 = 没有）。
	## 给 destroy 用 —— 卡要等到砸中它那颗星落地之后才播击破。
	var best := 0
	for m: Dictionary in _meteors:
		var mt: Vector2 = (m["to"] as Vector2) + _scroll_dy(float(m["sc"]))
		if mt.distance_to(pos) > 6.0:
			continue
		best = maxi(best, int(m["land"]))
	return best


func _hp_auto_fx_tick(n: int) -> void:
	## R1013：**对玩家 HP 的伤害兜底演出**。
	## `_damage_player()` 是 HP 伤害的唯一口，但它不发任何表现事件 —— 界面只靠各调用方
	## 自己在 `action.emit(...)` 里顺手演。分配伤害（常数测量员 9260 溢出）/ 龙息 /
	## 管风琴 / 金鸭蛋 / 诅咒娃娃 … 这些调用方只播报、不冻横幅 → 血数字**瞬间跳**，
	## 屏幕上没有爆点、没有飘字、没有震屏（店长报「尤其是对玩家 HP」）。
	## 这里改成界面侧兜底：任何路径掉血都一样有演出，以后新增的路径也不会再漏。
	## ⚠️ 时序：必须在 `_tick_anims()` 出队**之前**、任何 `_draw` 之前跑 ——
	##    否则这一帧已经按新值画过，下一帧再冻回旧值会「掉下去 → 跳回来 → 再掉」地闪。
	## ⚠️ `_hp_pending` 非空 = 专属演出已经冻过这一笔 → 跳过（不重复）。
	##    已核对的专属路径都是**收到事件当场**冻（trample 13390 / hp 13239 /
	##    meteor 14965 / naval_gun 15831 / attack 13180），所以这里不会打架。
	if engine == null:
		return
	var pairs := [["hp_self", engine.state.hp_self],
			["hp_opp", engine.state.hp_opponent]]
	for pr: Array in pairs:
		var key := str(pr[0])
		var actual := int(pr[1])
		if not _hp_seen.has(key):
			_hp_seen[key] = actual       # 第一帧只对齐，不补演
			continue
		var seen := int(_hp_seen[key])
		if actual >= seen:
			_hp_seen[key] = actual       # 回血也照常同步
			continue
		var lost := seen - actual
		_hp_seen[key] = actual
		if _shot_pending:
			continue                     # 截图 / 演示：只同步数字，不排演出
		if _hp_pending.has(key):
			continue                     # 专属演出在管这一笔
		_freeze_hp(key, lost)
		# ⚠️ `key` 是**承受方**：我方 HP 横幅在**下方**（`_draw_hp_banner` 的 own 分支
		# 是 `GRID_Y + GRID_H - 48`）。写反了就会把爆点画到上方敌方血条那儿 ——
		# 那正是店长看到的「我方掉血却毫无表现」。
		var banner_y := GRID_Y + GRID_H - 20.0 if key == "hp_self" else GRID_Y + 22.0
		var who := "我方" if key == "hp_self" else "敌方"
		_delayed.append({"at": n + 140, "kind": "hp_hit",
				"data": {"pos": Vector2(GRID_X + GRID_W + 46, banner_y),
						"dmg": lost, "label": "-%d" % lost, "hpkey": key,
						"say": "💥 %s HP -%d" % [who, lost]}})
		_hp_surge_push(Vector2(GRID_X + GRID_W + 352.0, banner_y),
				Vector2(GRID_X + GRID_W + 160.0, banner_y), n, Color("ff3040"))


func _hp_surge_push(from: Vector2, to: Vector2, start: int, col: Color) -> void:
	## R1013：HP 横幅受击的冲击线（屏幕空间）。`dur` 与 `hp_hit` 的 140ms 延迟对齐。
	_hp_surge.append({"from": from, "to": to, "start": start, "dur": 320, "col": col})


func _draw_hp_surge() -> void:
	## 画在 `_draw_hp_banner()` **之后**：线要从横幅边缘冲进去，被横幅盖住就白画了。
	if _hp_surge.is_empty():
		return
	var n := _now()
	for sg: Dictionary in _hp_surge:
		var t := float(n - int(sg.start)) / float(sg.dur)
		if t < 0.0 or t > 1.0:
			continue
		var col: Color = sg.get("col", Color("ff5252"))
		var f: Vector2 = sg.from
		var to: Vector2 = sg.to
		var head := f.lerp(to, clampf(t * 1.9, 0.0, 1.0))
		var fade := 1.0 - t
		draw_line(f, head, Color(col.r, col.g, col.b, 0.30 * fade), 13.0)
		draw_line(f, head, Color(col.r, col.g, col.b, 0.92 * fade), 4.5)
		draw_circle(head, 5.0 + 6.0 * fade, Color(col.r, col.g, col.b, 0.95 * fade))


func _pierce_push(from: Vector2, to: Vector2, start: int, col: Color) -> void:
	## R1013：践踏「击穿下一个单位」的格间穿透线（**棋盘空间**，跟着格心滚动）。
	_pierce_lines.append({"from": from, "to": to, "start": start, "dur": 300, "col": col})


func _draw_pierce_lines() -> void:
	## 画在 `_draw_bursts()` 之后：爆点在落点，线从上一具尸体穿进来，先线后爆才读得通。
	if _pierce_lines.is_empty():
		return
	var n := _now()
	for ln: Dictionary in _pierce_lines:
		var t := float(n - int(ln.start)) / float(ln.dur)
		if t < 0.0 or t > 1.0:
			continue
		var col: Color = ln.get("col", Color("ff8a3c"))
		var f: Vector2 = ln.from
		var to: Vector2 = ln.to
		var head := f.lerp(to, clampf(t * 1.7, 0.0, 1.0))
		var fade := 1.0 - t
		draw_line(f, head, Color(col.r, col.g, col.b, 0.30 * fade), 6.0)
		draw_line(f, head, Color(col.r, col.g, col.b, 0.90 * fade), 2.5)
		draw_circle(head, 3.0 + 3.5 * fade, Color(col.r, col.g, col.b, 0.95 * fade))


func _draw_bursts() -> void:
	## 打击爆点：扩散环 + 放射火花线。
	var n := _now()
	for b: Dictionary in _bursts:
		var t := clampf(float(n - int(b.start)) / int(b.dur), 0.0, 1.0)
		if t <= 0.0:
			continue
		var pos: Vector2 = _fx_pos(b)
		# ⚠️ 用 `get` 兜底：`_bursts` 是「谁 push 谁负责带键」的松散结构，漏了 `big`
		# 以前会每帧 SCRIPT ERROR（R326 发现嵌合暴君那处一直漏），画错也不要炸画面。
		var big: bool = bool(b.get("big", false))
		var r_max := 52.0 if big else 34.0
		var col: Color = b.col
		# 扩散环（外圈）
		var ring_r := r_max * (0.3 + 0.7 * t)
		col.a = 0.85 * (1.0 - t)
		draw_arc(pos, ring_r, 0.0, TAU, 28, col, 3.0 if big else 2.2)
		# 内圈亮环（前半段）
		if t < 0.5:
			var col2 := Color(1, 1, 1, 0.7 * (1.0 - t * 2.0))
			draw_arc(pos, ring_r * 0.55, 0.0, TAU, 20, col2, 2.0)
		# 放射火花（8 条短线，随时间飞出变短）
		var lines := 10 if big else 7
		var rot0 := (b.pos as Vector2).x * 0.7 + (b.pos as Vector2).y * 1.3  # 固定相位（用烘焙原值：滚动补正不改相位）
		for i in lines:
			var ang := rot0 + TAU * i / lines
			var far := ring_r + 10.0
			var near := far * (0.55 - 0.35 * t)
			var dir := Vector2(cos(ang), sin(ang))
			var lcol := Color(col.r, col.g, col.b, 0.9 * (1.0 - t))
			draw_line(pos + dir * near, pos + dir * far, lcol, 2.0 if big else 1.5)


func _start_clock_fx() -> void:
	## R836：缺陷时钟的「时针转动」演出起点（用户口径：战斗区域正中）。
	## ⚠️ 与回合结算的关系写在这里，免得以后有人来「补齐时序」：
	##    引擎 `end_turn(true)` 是同步完成的（弃手牌 / 超负荷 / 起新回合都在同一帧里跑完），
	##    这一段动画**只是把它演出来**。不延迟换牌、不排队等动画 ——
	##    玩家看到的就是「钟开始转的那一下，手牌已经换了」，正是「同步进行」的意思。
	_clock_fx = {"start": _now(), "dur": CLOCK_FX_MS,
			"pos": Vector2(GRID_X + GRID_W * 0.5, GRID_Y + GRID_H * 0.5),
			"sc": _grid_scroll}


func _draw_clock_fx() -> void:
	## R836：缺陷时钟的时针转动。三段节奏：
	##   0.00~0.16  钟面弹入（0.84 → 1.0）+ 金色光晕环
	##   0.16~0.74  指针顺时针转**整整一圈**（ease-out，末段越来越慢）
	##   0.74~1.00  卡住抖两下（坏掉的钟）+ 整体淡出
	## 指针用代码画：连续旋转贴图会有像素偏移与描边锯齿，角度也对不上表盘刻度。
	if _clock_fx.is_empty():
		return
	var t := float(_now() - int(_clock_fx.get("start", 0))) / float(int(_clock_fx.get("dur", 1)))
	if t < 0.0 or t >= 1.0:
		return
	var c := _fx_pos(_clock_fx)
	# 弹入 + 收尾淡出
	var s := 1.0
	if t < 0.16:
		var p := t / 0.16
		s = lerpf(0.84, 1.0, 1.0 - pow(1.0 - p, 3.0))
	var a := 1.0
	# 淡出压到 92% 才开始：抖动那两下（74%~100%）得在还看得清的时候发生
	if t > 0.92:
		a = maxf(0.0, 1.0 - (t - 0.92) / 0.08)
	var d := CLOCK_FX_D * s
	# ① 外光晕：三层金色软环，往外越来越淡（把钟面从棋盘底里托出来）
	for i in 3:
		var gr := Color("e8d08a")
		gr.a = 0.20 * a * (1.0 - float(i) * 0.3)
		draw_arc(c, d * (0.5 + 0.040 * float(i + 1)), 0.0, TAU, 48, gr, 5.5 - float(i) * 1.6)
	# ② 表盘（缺图 → 程序化）
	var tex := UiAssets.clock_face()
	if tex != null:
		var fc := c - CLOCK_FACE_PIVOT * d      # 轴座落在 c：整张表盘反向平移
		draw_texture_rect(tex, Rect2(fc - Vector2(d, d) * 0.5, Vector2(d, d)), false,
				Color(1.0, 1.0, 1.0, a))
	else:
		_draw_clock_face_fallback(c, d, a)
	# ③ 指针：从 12 点位置转一整圈回到 12 点，末段卡顿抖两下
	var spin := clampf((t - 0.16) / 0.58, 0.0, 1.0)
	var ang := -PI * 0.5 + TAU * (1.0 - pow(1.0 - spin, 2.2))
	if spin >= 1.0:
		var jt := clampf((t - 0.74) / 0.26, 0.0, 1.0)
		ang += sin(jt * 34.0) * 0.085 * (1.0 - jt)
	var dir := Vector2(cos(ang), sin(ang))
	# 时针比例（用户口径「时针」）：短而粗，长度落在刻度内圈之内，不压刻度
	var tip := c + dir * (d * 0.29)
	var tail := c - dir * (d * 0.08)
	var hb := Color(0.16, 0.13, 0.09, a)
	var hg := Color(0.85, 0.66, 0.25, a)
	# 先深褐描边再压金芯 —— 与卡面同一套「细黑描边 + 平涂」
	draw_line(tail, tip, hb, maxf(1.0, 8.0 * s), true)
	draw_line(c - dir * (d * 0.05), tip - dir * 1.5, hg, maxf(1.0, 4.6 * s), true)
	# 针尖小菱形（时针的读法）：先深褐外廓、再金芯，才有描边感
	var side := Vector2(-dir.y, dir.x)
	draw_colored_polygon(PackedVector2Array([
			tip + dir * (6.0 * s), tip + side * (4.4 * s),
			tip - dir * (3.6 * s), tip - side * (4.4 * s)]), hb)
	draw_colored_polygon(PackedVector2Array([
			tip + dir * (4.0 * s), tip + side * (2.5 * s),
			tip - dir * (2.2 * s), tip - side * (2.5 * s)]), hg)
	# ④ 中心轴帽
	draw_circle(c, maxf(1.0, 6.4 * s), Color(0.16, 0.13, 0.09, a))
	draw_circle(c, maxf(0.5, 4.2 * s), Color(0.94, 0.90, 0.82, a))


func _draw_clock_face_fallback(c: Vector2, d: float, a: float) -> void:
	## R836：钟面素材缺失时的程序化表盘（暗底 + 金环 + 12 个刻度）。
	## 项目纪律：特效缺图必须能退化，不能黑屏也不能刷报错。
	draw_circle(c, d * 0.5, Color(0.13, 0.11, 0.09, 0.88 * a))
	draw_arc(c, d * 0.5, 0.0, TAU, 48, Color(0.85, 0.66, 0.25, a), 3.0)
	draw_circle(c, d * 0.42, Color(0.94, 0.90, 0.82, 0.92 * a))
	for i in 12:
		var ta := -PI * 0.5 + TAU * float(i) / 12.0
		var tv := Vector2(cos(ta), sin(ta))
		draw_line(c + tv * (d * 0.33), c + tv * (d * 0.39),
				Color(0.16, 0.13, 0.09, a), 3.2 if i % 3 == 0 else 2.0)


func _draw_trap_fx() -> void:
	## R669：陷阱触发的**素材图**演出 —— 四张 codex 黑底发光图（亮度转 alpha），
	## 由 UiAssets.trap_fx(id) / TrapArt.draw_trigger_fx() 取用。店长口径：
	## 不写「陷阱触发！」这类文字特效，只给画面。位置由 _fx_pos() 跟着棋盘滚动补正。
	if _trap_fx.is_empty():
		return
	var n := _now()
	for f: Dictionary in _trap_fx:
		var t := clampf(float(n - int(f.start)) / float(int(f.dur)), 0.0, 1.0)
		if t <= 0.0:
			continue
		var pos: Vector2 = _fx_pos(f)
		var id := int(f.id)
		var grow := lerpf(0.62, 1.34, pow(t, 0.45))
		var size := 156.0 * grow
		var rect := Rect2(pos - Vector2(size, size) * 0.5, Vector2(size, size))
		var a := pow(1.0 - t, 1.35) * 0.96
		# R669b：棋盘底常是绿 / 蓝，浅色发光贴图（尤其毒绿）会糊进背景 ——
		# 先垫一层柔和深光晕把底色压住，再叠素材图；只改绘制，素材本身不动。
		if _fx_glow_tex != null:
			var bs := size * 0.92
			draw_texture_rect(_fx_glow_tex,
					Rect2(pos - Vector2(bs, bs) * 0.5, Vector2(bs, bs)), false,
					Color(0.06, 0.09, 0.11, a * 0.42))
		if not TrapArt.draw_trigger_fx(self, rect, id, a):
			var col := TrapArt.color_of(id)
			col.a = a * 0.85
			draw_arc(pos, size * 0.34, 0.0, TAU, 28, col, 3.0, true)


func _mech_fx_of(src: String) -> Array:
	## R675：**机制类**伤害来源 → [素材名, 尺寸]；空数组 = 这条 source 没有专属图。
	## 为什么要单独一张表：R670 的 P1 是「按卡面 color 分五族」，前提是这笔伤害
	## 带着一张技能卡的 `card`。闪电（充电装置接通链）、噩兆、疾风之力、废弃机器人、
	## 护甲爆发、黑暗嵌合 全是机制自己算的伤害，没有卡 → 卡色分族无从下手，
	## 只剩那坨通用紫爆点。这里按 source 直接指名，名字与 `_hit_unit()` 逐字一致。
	match src:
		"闪电":
			return [FxArt.BOLT, 168.0]      # 青紫分叉闪电（codex 单独出的 bx_bolt）
		"噩兆":
			return [FxArt.SKILL_SHADOW, 150.0]
		"疾风之力":
			return [FxArt.GALE, 150.0]
		"废弃机器人":
			return [FxArt.BLAST, 150.0]
		"护甲爆发":
			return [FxArt.BLAST, 176.0]     # 攒了几回合的甲一起炸 → 比别处大一圈
		"黑暗嵌合":
			return [FxArt.SKILL_SHADOW, 190.0]   # 组合产物扫全场，图也最大
		"中毒":
			# R679：每回合 `_poison_tick` 的持续伤害。原来「施加」那一下有毒绿素材、
			# 每回合掉血却只剩紫爆点 —— 同一个机制两套表现，读起来像两种东西。
			return [FxArt.POISON, 118.0]
	return []


func _fx_push_cell(name: String, cell: Vector2i, start: int,
		dur := BATTLE_FX_MS, size := 156.0) -> void:
	## R670：往通用特效队列里塞一个**格锚**特效。格子坐标存中心点，绘制时由
	## `_fx_pos()` 按创建时的 `_grid_scroll` 补正 —— 与陷阱触发同一条口径。
	if cell.x < 0:
		return
	var pos := _cell_center(cell)
	# R670：同一格同一下**只留一张图**。「敲晕」这类牌的伤害走通用技能口、
	# 降力又单独发 `stun_blow`，两条路各推一张 → 金色星环上再糊一层紫光。
	# 口径：**专属图压过通用施法图**（通用图让位），反过来则直接不塞。
	var generic_new := name.begins_with("skill_")
	for fx_i in range(_battle_fx.size()):
		var fx: Dictionary = _battle_fx[fx_i]
		if Vector2(fx["pos"]).distance_to(pos) > 22.0:
			continue
		if absi(int(fx["start"]) - start) > 280:
			continue
		var generic_old := str(fx["name"]).begins_with("skill_")
		if generic_old and not generic_new:
			_battle_fx.remove_at(fx_i)
			break
		if not generic_old and generic_new:
			return
	_battle_fx.append({"pos": pos, "sc": _grid_scroll,
			"start": start, "dur": dur, "name": name, "size": size})


func _fx_push_pos(name: String, pos: Vector2, start: int,
		dur := BATTLE_FX_MS, size := 156.0) -> void:
	## 屏幕锚点版（黑暗扩散那种「全体、但事件不带格子」的场合）。
	_battle_fx.append({"pos": pos, "start": start, "dur": dur, "name": name, "size": size})


func _draw_battle_fx() -> void:
	## R670：通用战斗特效的**素材图**演出（唯一出口）。P0 断链（漩涡 / 中毒 / 空袭）、
	## P1 技能通用施法图、P2 的 B 档素材化都排在这条队列上。
	## 一个名字交给 `FxArt`，缺图自动退回程序化光环 —— 素材没到也绝不会「什么都不画」。
	## ⚠️ 字典键一律用下标取：`f.size` 会被解析成 Dictionary.size 方法而不是那个键。
	if _battle_fx.is_empty():
		return
	var n := _now()
	for f: Dictionary in _battle_fx:
		var start := int(f["start"])
		var dur := maxi(int(f["dur"]), 1)
		var t := clampf(float(n - start) / float(dur), 0.0, 1.0)
		if t <= 0.0:
			continue
		var pos: Vector2 = _fx_pos(f)
		var nm := str(f["name"])
		# R670b：首版按 0.62→1.28 起手、`pow(1-t, 1.35)` 淡出，实机一眼看过去偏淡
		# （t=0.24 时只剩 0.69 不透明，落在卡面上几乎被卡图吃掉）。改成起手更大、
		# 前 1/4 段保持接近满不透明再衰减 —— 与陷阱触发那四张同一观感。
		var size := float(f["size"]) * lerpf(0.74, 1.40, pow(t, 0.45))
		var rect := Rect2(pos - Vector2(size, size) * 0.5, Vector2(size, size))
		var a := clampf(pow(1.0 - t, 1.05) * 1.28, 0.0, 1.0)
		# 与陷阱触发同一条防糊处理：棋盘底常是绿 / 蓝，浅色发光图会糊进去，
		# 先垫一层柔和深光晕再叠素材图（只改绘制，素材本身一个像素不动）。
		if _fx_glow_tex != null:
			var bs := size * 0.9
			draw_texture_rect(_fx_glow_tex,
					Rect2(pos - Vector2(bs, bs) * 0.5, Vector2(bs, bs)), false,
					Color(0.06, 0.09, 0.11, a * 0.46))
		if not FxArt.draw(self, nm, rect, a):
			var col := FxArt.color_of(nm)
			col.a = a * 0.8
			draw_arc(pos, size * 0.3, 0.0, TAU, 26, col, 2.5, true)


func _draw_lone_fx() -> void:
	## R628：独行（9189）的「吞卡」演出 —— 全部走 codex 出的素材图：
	## `assets/fx/fx_lone_column.png`（竖直吸取光柱，绞股灵魂光 + 白芯）／
	## `fx_lone_maw.png`（虚空漩涡，吞噬点）／`fx_lone_ring.png`（收束光环）。
	## 店长口径：「不要用这种文字特效，委托 codex 生成素材图，然后用素材图做特效」
	## → 原来贴着目标卡的「{卡名} 并入 +N」文字框**整段删除**，只留画面。
	## 时序（R629 重叠版）：吸取段 0 ~ `hold`；吞噬段从 `LONE_BITE_MS`（= hold 的一半）
	## 就起手 —— 光柱还在往上吸，目标处已经开始张嘴，两段叠成一次连贯动作。
	## 伤害数字压到 `_lone_hit_at`（= 吞噬零点 + 90ms）落地，仍是「先吞、后打」。
	## ⚠️ 本函数在**屏幕空间**被调用（排在 `--draw_meteors()` 那一段），所以可以临时
	##    `draw_set_transform` 把光柱旋到 from→to 方向；用完必须还原成 `_shake_cur`。
	if _lone_fx.is_empty():
		return
	var n := _now()
	for f: Dictionary in _lone_fx:
		var t0 := n - int(f["start"])
		if t0 < 0:
			continue
		var hold := int(f.get("hold", 0))
		var to: Vector2 = _fx_pos(f)
		var from: Vector2 = f["from"]
		var dir := to - from
		var dist: float = maxf(dir.length(), 1.0)
		# 精灵的「上」是 -Y，要转到 from→to：R(θ)(0,1) = dir ⇒ θ = atan2(-dir.x, dir.y)
		var ang := atan2(-dir.x, dir.y)
		var prog := clampf(float(t0) / float(maxi(hold, 1)), 0.0, 1.0)
		# R629：吞噬一旦张嘴，吸取这边就逐步「交棒」——`tsink` 从吞噬零点起 0→1，
		# 光柱 / 收束环 / 头部漩涡按它淡出，视觉重心自然挪到目标处的吞噬上。
		var tsink := clampf(float(t0 - LONE_BITE_MS)
				/ float(maxi(LONE_ABSORB_MS - LONE_BITE_MS, 1)), 0.0, 1.0)
		# ---- 吸取段 ----
		if t0 <= hold:
			# ① 起手：手卡处一圈光被抽走（由外向内收，越收越淡）
			if _fx_lone_ring_tex != null:
				var r0 := lerpf(74.0, 20.0, pow(prog, 0.75))
				draw_texture_rect(_fx_lone_ring_tex,
						Rect2(from - Vector2(r0, r0), Vector2(r0, r0) * 2.0), false,
						Color(1, 1, 1, (1.0 - prog) * 0.9 * (1.0 - tsink * 0.7)))
			# ② 光柱：从 from 沿 from→to 长出来（素材下端在 from，上端朝 to）
			if _fx_lone_col_tex != null:
				# 整根铺满 from→to，靠 alpha 淡入 —— 不裁 region：素材下端本来就是
				# 渐隐的细尾，按进度裁出来再压扁，会变成一小截又细又淡的东西（R628 首版）。
				var tw := clampf(dist * 0.44, 130.0, 210.0)
				var grow := clampf(prog * 1.7, 0.0, 1.0)
				draw_set_transform(from, ang, Vector2.ONE)
				# ⚠️ 矩形从 0 起：旋转后局部 +Y 才是 from→to。写成 -dist 会把整根柱子
				# 甩到屏幕另一头（R628 首版就画到画面外面去了，只剩一小截露在手牌上方）。
				# 只取纹理中段（上下各让开 8%）：素材两头本身是渐隐的细尾，
				# 直接铺满会在半路淡掉，看起来像「光柱只长了一半」（R628 第二版）。
				var tex_w2 := float(_fx_lone_col_tex.get_width())
				var tex_h2 := float(_fx_lone_col_tex.get_height())
				draw_texture_rect_region(_fx_lone_col_tex,
						Rect2(-tw * 0.5, -dist * 0.10, tw, dist * 1.40),
						Rect2(0.0, tex_h2 * 0.08, tex_w2, tex_h2 * 0.84),
						# R629b：吞噬起手后光柱淡得更快（0.45→0.75）—— 否则中段还亮着，
						# 看起来像「一边在吸一边在吞」两件事并行；淡下去才读成「被吸进去了」。
						Color(1, 1, 1, grow * 0.95 * (1.0 - tsink * 0.75)))
				draw_set_transform(_shake_cur, 0.0, Vector2.ONE)
			# ③ 头部：漩涡球往前顶，读成「这张卡正被吸过去」
			var head: Vector2 = from.lerp(to, prog)
			if _fx_lone_maw_tex != null:
				# 头部漩涡在吞噬起手后快速淡出 —— 否则目标处会同时挂着「半路的头」
				# 和「张嘴的漩涡」两个球，读起来是两团东西。到 hold 时正淡到 0。
				var hs := lerpf(56.0, 96.0, prog)
				draw_texture_rect(_fx_lone_maw_tex,
						Rect2(head - Vector2(hs, hs) * 0.5, Vector2(hs, hs)), false,
						Color(1, 1, 1, 0.95 * clampf(1.0 - tsink * 2.2, 0.0, 1.0)))
			if _fx_glow_tex != null:
				draw_texture_rect(_fx_glow_tex,
						Rect2(head - Vector2(18, 18), Vector2(36, 36)), false,
						Color(0.95, 0.88, 1.0, 0.7 * clampf(1.0 - tsink * 2.2, 0.0, 1.0)))
		# ---- 吞噬段（时间零点 = LONE_BITE_MS —— 吸取过半就开吞，不等 hold）----
		if t0 < LONE_BITE_MS:
			continue
		var bt := clampf(float(t0 - LONE_BITE_MS) / float(LONE_SWALLOW_MS), 0.0, 1.0)
		if bt >= 1.0:
			continue
		# ④ 虚空漩涡：张开到最大再收拢熄灭
		# R629b：提速后每一帧都更挤 —— 220→196、顶到 1.30（原 1.55），
		# 并压一档亮度：否则 200~300ms 那两帧紫色糊满整格，敌人卡的血量读不出来。
		if _fx_lone_maw_tex != null:
			var ms := lerpf(0.66, 1.30, pow(bt, 0.45))
			draw_texture_rect(_fx_lone_maw_tex,
					Rect2(to - Vector2(98.0, 98.0) * ms, Vector2(196.0, 196.0) * ms), false,
					Color(1, 1, 1, pow(1.0 - bt, 0.7) * 0.88))
		# ⑤ 收束光环：吞下去的一瞬间向外炸一圈紫环
		if _fx_lone_ring_tex != null:
			var rs := lerpf(0.80, 1.72, pow(bt, 0.6))
			draw_texture_rect(_fx_lone_ring_tex,
					Rect2(to - Vector2(88.0, 88.0) * rs, Vector2(176.0, 176.0) * rs), false,
					Color(1, 0.84, 1.0, pow(1.0 - bt, 1.5) * 0.95))
		if _fx_hit_burst_tex != null:
			var bs := lerpf(0.50, 1.02, pow(bt, 0.45))
			draw_texture_rect(_fx_hit_burst_tex,
					Rect2(to - Vector2(80.0, 80.0) * bs, Vector2(160.0, 160.0) * bs), false,
					Color(0.9, 0.8, 1.0, pow(1.0 - bt, 1.6) * 0.8))

func _rev_art_phase(p: Placement) -> int:
	## 场上单位该用哪张「阶段卡图」（R357）。只有启示者有多阶段卡图，其余恒为 0。
	## `_rev_face_phase` 非 0 时以它为准 —— 那是「特效还没播完、先别改卡面」的延迟口径；
	## 为 0 时跟随引擎的 `boss_phase`（第 1 阶段 → 基础图 `<id>.png`）。
	if p == null or p.card == null or p.card.id != GameEngine.REVELATOR_ID:
		return 0
	if _rev_face_phase > 0:
		return _rev_face_phase
	return maxi(1, p.boss_phase)


func _rev_bgm_phase(lvl: Dictionary) -> int:
	## R364：开局该放启示者**第几阶段**的曲子。只有启示者按阶段换曲，其余关卡恒为 1。
	## 续档 / 中断重进时引擎那边可能已经是第 2、3 阶段（`Placement.boss_phase`）——
	## 按实际阶段起，否则会出现「卡面是第 3 阶段、音乐还是第一阶段」。
	if engine == null or GameLevels.bg_key(lvl) != "boss_revelator":
		return 1
	for c: Vector2i in engine.state.board.keys():
		var p := engine.state.unit_at(c)
		if p != null and p.card != null and p.card.id == GameEngine.REVELATOR_ID:
			return clampi(p.boss_phase, 1, Bgm.REV_PHASES)
	return 1


func _draw_rev_fx() -> void:
	## R357：转阶段的两段特效（用户口径）——
	##   1→2 **淡蓝色透明蜂窝（小正六边形）电磁屏障从上到下覆盖卡面**；
	##   2→3 **燃烧从上往下掠过卡面**。
	## 画在卡牌之后，所以是盖在启示者卡面上；仍在棋盘变换里 → 跟着震屏一起动，
	## 外溢部分由棋盘遮罩裁掉（不会糊到左右面板上）。
	if _rev_fx.is_empty():
		return
	var n := _now()
	var t: float = float(n - int(_rev_fx.start)) / maxf(1.0, float(_rev_fx.dur))
	if t < 0.0:
		return
	t = clampf(t, 0.0, 1.0)
	var cell: Vector2i = _rev_fx.get("cell", Vector2i(0, 0))
	var box := Rect2(_cell_center(cell) - Vector2(BOARD_CARD_W, BOARD_CARD_H) * 0.5,
			Vector2(BOARD_CARD_W, BOARD_CARD_H))
	if str(_rev_fx.get("kind", "")) == "honeycomb":
		_draw_rev_honeycomb(box, t, n)
	else:
		_draw_rev_burn(box, t)


func _draw_rev_honeycomb(box: Rect2, t: float, n: int) -> void:
	## 阶段 1→2：蜂窝电磁屏障。前 55% 的时间**从上到下**把卡面铺满，之后整片呼吸两下。
	## 淡蓝、低透明度 —— 卡面必须仍然看得清（这是「罩上去一层」，不是「糊一块板」）。
	var cover: float = 1.0 - pow(1.0 - clampf(t / 0.55, 0.0, 1.0), 3.0)   # ease-out
	var y_end: float = box.position.y + box.size.y * cover
	if y_end <= box.position.y + 0.5:
		return
	draw_rect(Rect2(box.position, Vector2(box.size.x, y_end - box.position.y)),
			Color(0.42, 0.78, 1.0, 0.13), true)
	# 小正六边形网格：横向步进 √3·r、纵向 1.5·r（尖顶六边形密铺的正确间距）
	var r: float = maxf(3.2, box.size.x / 9.0)
	var hw: float = r * 1.7320508
	var vh: float = r * 1.5
	var breathe: float = 0.78 + 0.22 * sin(float(n) / 210.0)
	var row := 0
	var y: float = box.position.y + r
	while y < y_end:
		var x: float = box.position.x + hw * (0.5 if row % 2 == 1 else 0.0)
		while x < box.end.x + hw * 0.5:
			if y + r * 0.5 <= y_end:   # 只画「已经铺到」的那部分
				var hex := PackedVector2Array([
						Vector2(x, y - r), Vector2(x + hw * 0.5, y - r * 0.5),
						Vector2(x + hw * 0.5, y + r * 0.5), Vector2(x, y + r),
						Vector2(x - hw * 0.5, y + r * 0.5),
						Vector2(x - hw * 0.5, y - r * 0.5), Vector2(x, y - r)])
				draw_polyline(hex, Color(0.62, 0.90, 1.0, 0.55 * breathe), 1.0)
			x += hw
		y += vh
		row += 1
	# 推进中的那条亮边 —— 全靠它读得出「从上往下覆盖」的方向
	if cover < 1.0:
		draw_line(Vector2(box.position.x, y_end), Vector2(box.end.x, y_end),
				Color(0.88, 0.97, 1.0, 0.9), 2.0)
		draw_rect(Rect2(box.position.x, y_end - 3.0, box.size.x, 3.0),
				Color(0.72, 0.93, 1.0, 0.35), true)
	# 铺满之后闪一下再收（屏障「立起来」的定格）
	if t > 0.75:
		var fade: float = 1.0 - (t - 0.75) / 0.25
		draw_rect(box, Color(0.80, 0.96, 1.0, 0.18 * fade), true)


func _draw_rev_burn(box: Rect2, t: float) -> void:
	## 阶段 2→3：一条火带从上往下**掠过**卡面，扫过的地方留一层焦黑。
	## ⚠️ 第一版画成三层不透明多边形 → 出图读成「一块实心橙板」，卡面全被糊住。
	## 现在：① 每层只画**带 + 向上火舌**（不是整块矩形）；② 三层透明度压到 0.34~0.42
	## （要能看见卡面在烧）；③ 火舌用确定性哈希取长短，锯齿幅度按带高比例放大。
	var band_h: float = box.size.y * 0.46
	var y: float = box.position.y - band_h + (box.size.y + band_h * 1.5) * t
	var scorch_to: float = minf(box.end.y, y - band_h * 0.1)
	if scorch_to > box.position.y:
		draw_rect(Rect2(box.position, Vector2(box.size.x, scorch_to - box.position.y)),
				Color(0.06, 0.035, 0.02, 0.26), true)
	# ① 火舌（向上翘的三角）先画，压在带子上就是「从带子里窜出来」的感觉
	var steps := 6
	for k in steps:
		var fx: float = box.position.x + box.size.x * (float(k) + 0.5) / float(steps)
		var fw: float = box.size.x / float(steps) * 0.42
		var fh: float = band_h * (0.35 + 0.5 * _rev_hash(k, 9, 3))
		var tongue := PackedVector2Array([
				Vector2(fx - fw * 0.5, y), Vector2(fx, y - fh), Vector2(fx + fw * 0.5, y)])
		draw_colored_polygon(tongue, Color(1.0, 0.62, 0.16, 0.40))
	# ② 色阶带：深橙 → 亮橙 → 奶白，上沿锯齿
	for i in 3:
		var hh: float = band_h * (1.0 - 0.30 * i)
		var yy: float = y + band_h * 0.12 * i
		var col: Color = Color(0.88, 0.26, 0.06, 0.42)
		if i == 1:
			col = Color(1.0, 0.55, 0.12, 0.38)
		elif i == 2:
			col = Color(1.0, 0.94, 0.76, 0.34)
		var pts := PackedVector2Array()
		pts.append(Vector2(box.position.x, yy + hh))
		var jag_n := 9
		for k in jag_n + 1:
			var fx: float = box.position.x + box.size.x * float(k) / float(jag_n)
			pts.append(Vector2(fx, yy + (_rev_hash(k, i, 11) * 0.7 - 0.3) * hh))
		pts.append(Vector2(box.end.x, yy + hh))
		draw_colored_polygon(pts, col)
	# ③ 火带前锋的亮线
	var front: float = y + band_h * 0.92
	if front > box.position.y and front < box.end.y:
		draw_line(Vector2(box.position.x, front), Vector2(box.end.x, front),
				Color(1.0, 0.88, 0.58, 0.72), 1.4)
	# ④ 余烬：几颗小亮点随火带往下飘
	for e in 7:
		var ex: float = box.position.x + box.size.x * _rev_hash(e, 3, 5)
		var ey: float = y + band_h * (0.4 + 0.7 * _rev_hash(e, 7, 2))
		if ey > box.position.y and ey < box.end.y:
			draw_circle(Vector2(ex, ey), 1.2, Color(1.0, 0.74, 0.32, 0.75))


static func _rev_hash(a: int, b: int, c: int) -> float:
	## 转阶段特效用的**确定性**伪随机（0~1）。不读 `run_rng` ——
	## 演出不许把随机数消耗带进回放（这是这个仓库反复踩过的坑）。
	var h: int = (a * 73856093) ^ (b * 19349663) ^ (c * 83492791)
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(absi(h) % 1000) / 1000.0


func _draw_wake_rings() -> void:
	## 沉睡单位苏醒（R72；恶魔鸭 / 激光巨炮等通用）：一圈圈向外扩散并淡出的**空心**挣脱环。
	## 为什么不用 _bursts：那个是打击爆点（带放射火花、收缩的内圈），观感是「被打」。
	## 苏醒是「挣脱束缚」，用**只扩张、不收缩、无线条**的环，且比爆点晚画（压在上层）——
	## 常驻的紫色沉睡环正在同一位置消失，这一圈紫色扩散正好接上，状态变化的因果一眼可见。
	var n := _now()
	for r: Dictionary in _wake_rings:
		var t := clampf(float(n - int(r.start)) / int(r.dur), 0.0, 1.0)
		if t <= 0.0:
			continue
		var pos: Vector2 = _fx_pos(r)
		var col: Color = r.col
		# 半径：卡面外扩到 ~1.6 倍卡宽；ease-out 让它「冲出去」再消失
		var ease := 1.0 - pow(1.0 - t, 2.0)
		var rad := 18.0 + ease * 52.0
		col.a = 0.9 * (1.0 - t)
		draw_arc(pos, rad, 0.0, TAU, 40, col, 3.0)
		if t < 0.55:
			# 内侧留一道更亮的细环，强化「冲破」的感觉
			var c2 := Color(1.0, 0.96, 1.0, 0.55 * (1.0 - t / 0.55))
			draw_arc(pos, rad * 0.86, 0.0, TAU, 32, c2, 1.5)


func _apply_delayed(kind: String, d: Dictionary) -> void:
	if _r361_probe:
		_r361_note(kind)
	## 定时特效到点：攻击在冲刺结束那一刻才"命中"。
	var n := _now()
	match kind:
		"primal_land":
			# R646：多段可能同时在播 → 先按序号认领「正在落地的这一段」，
			# 把飘字停留改成**这一段自己的**爆发时长（同批 count 相同，但跨批可能不同）。
			var land_seg := _primal_seg(int(d.get("id", -1)))
			if not land_seg.is_empty():
				_primal_hit_ms = int(land_seg.end) - int(land_seg.land)
			_primal_landing = true
			engine.resolve_primal_hit()
			_primal_landing = false
			sfx.play("hit")
			_shake(4.0, 180)
		"primal_end":
			var end_id := int(d.get("id", -1))
			if end_id < 0:
				_primal_fx = []
			else:
				_primal_fx = _primal_fx.filter(func(s): return int(s.id) != end_id)
		"death_effects":
			# R360：这张卡的击破演出到点 → 结算它的死亡效果（辅助刃回手等）。
			if engine != null:
				if engine.has_pending_primal_effects() or not _primal_fx.is_empty():
					return # Entire entry batch precedes its deathrattles.
				engine.flush_death_effects(d.get("cell", Vector2i(-1, -1)) as Vector2i)
				queue_redraw()
		"destroy_fx":
			_dying = _dying.filter(func(x): return x.p != d.get("victim") or x.cell != d.cell)
			# R171：center 烘焙于 destroy 事件时 → 先补正到当前滚动再演
			# （_play_destroy_fx 内部的特效以当前滚动重新打标）。
			_play_destroy_fx((d.center as Vector2) + _scroll_dy(float(d.get("sc", _grid_scroll))),
					d.card as CardData)
		"slam_fx":
			# R467：落地重击 —— 落点一个大琥珀爆点 + 被砸的每一格小爆点 + 震屏 + 播报。
			sfx.play("hit")
			_shake(6.0, 240)
			var sf_pos := (d.pos as Vector2) + _scroll_dy(float(d.get("sc", _grid_scroll)))
			_bursts.append({"pos": sf_pos, "sc": _grid_scroll, "start": n, "dur": 700,
					"col": Color("d79a3a"), "big": true})
			for sf_c in (d.get("cells", []) as Array):
				_bursts.append({"pos": _cell_center(sf_c as Vector2i), "sc": _grid_scroll,
						"start": n, "dur": 480, "col": Color("c9772a"), "big": false})
			var sf_n := (d.get("cells", []) as Array).size()
			if sf_n > 0:
				_say("💥 %s 落地重击：周围 %d 格各 %d 点伤害" % [
						str(d.get("name", "枭熊")), sf_n, int(d.get("amount", 0))])
			else:
				_say("💥 %s 落地重击：周围没有敌方单位" % str(d.get("name", "枭熊")))
		"hit":
			sfx.play("attack")
			if d.has("say"):
				_say(str(d["say"]))      # R361：播报与撞击同一刻
			var def = d.get("def")
			if def != null:
				_flashes[def] = {"col": Color(0.9, 0.15, 0.1), "start": n, "dur": 420}
				if int(d.dmg) > 0:
					_drop_hp(def, int(d.dmg))
				_release_armor(def, int(d.get("armor_lost", 0)))
			# R171：pos 烘焙于攻击创建时 → 先补正到当前滚动，爆点 / 飘字再重新打标
			var hit_pos := (d.pos as Vector2) + _scroll_dy(float(d.get("sc", _grid_scroll)))
			_bursts.append({"pos": hit_pos, "sc": _grid_scroll, "start": n, "dur": 520,
					"col": Color("ffb300"), "big": false})
			_floaters.append({"pos": hit_pos + Vector2(0, -10), "sc": _grid_scroll,
					"text": "-%d" % int(d.dmg), "col": UiTheme.SIDE_FOE,
					"start": n, "dur": 1150})
			_shake(5.0, 260)
		"knife_land":
			# R433：刀尖扎中那一帧 —— 一簇白火花 + 轻震屏。
			# 掉血 / 「-N」/ 闪红由被改期到同一刻的 `fx_hit` 负责（见 `_fx_retime_hit`）。
			sfx.play("hit")
			_shake(3.0, 140)
			var kl_pos: Vector2 = (d.pos as Vector2) + _scroll_dy(float(d.get("sc", _grid_scroll)))
			_bursts.append({"pos": kl_pos, "sc": _grid_scroll, "start": n, "dur": 360,
					"col": Color(0.92, 0.94, 1.0), "big": false})
		"salvo_demo":
			# R722 出图专用：直接让巨炮打一轮齐射 —— 不走「结束回合 → 对手回合横幅 → AI 队列」，
			# 那条路会被横幅动画挡住、拍不到光柱。只演给镜头看，不进正式流程。
			for sd_c: Vector2i in engine.state.board:
				var sd_q := engine.state.unit_at(sd_c)
				if sd_q != null and sd_q.card.traits.has(GameEngine.LASER_TRAIT):
					engine._laser_cannon_act(sd_c, sd_q)
					break
		"cannon_land":
			# R449：激光落到目标格那一帧 —— 白光爆点 + 横向散光 + 震屏（冷色阶，与舰炮的
			# 暖色一眼分得开）。被点中的单位由 `destroy` 分支延到这一刻才演击破。
			sfx.play("attack")
			_shake(8.0, 300)
			var cl_c := _cell_center(d.get("cell", Vector2i(0, 0)))
			_bursts.append({"pos": cl_c, "start": n, "dur": 540,
					"col": Color("2f7bff"), "big": true})
			_bursts.append({"pos": cl_c, "start": n + 55, "dur": 420,
					"col": Color("9fe6ff"), "big": false})
			_bursts.append({"pos": cl_c, "start": n + 110, "dur": 320,
					"col": Color("ffffff"), "big": false})
		"naval_land":
			# R431：舰炮（9201）的**光柱落到列底**那一帧 —— 冲击环 / 地面散光 / 震屏。
			# 每个受击单位的闪红 + 掉血 + 伤害数字由 `fx_hit` 跟着同一刻到（那笔的 `at`
			# 已被 `_naval_beam_land_for` 拉到这个时刻）。
			sfx.play("attack")
			_shake(7.5, 320)
			var nl_cx := GRID_X + float(int(d.get("col", 0))) * CELL_W + CELL_W / 2.0
			var nl_bot := GRID_Y + GRID_H
			if int(d.get("bot_row", -1)) >= 0:
				nl_bot = GRID_Y + float(int(d["bot_row"]) + 1) * CELL - _grid_scroll + 6.0
			# 列底冲击：外圈红 + 内圈黄（与流星同一套色阶 —— 一眼是同一个火力体系）
			_bursts.append({"pos": Vector2(nl_cx, nl_bot), "start": n, "dur": 560,
				"col": Color("ff4a1e"), "big": true})
			_bursts.append({"pos": Vector2(nl_cx, nl_bot), "start": n + 60, "dur": 440,
				"col": Color("ffd95e"), "big": false})
			if bool(d.get("to_hp", false)):
				_drop_hp(d.hpkey, int(d.dmg))
		"meteor_land":
			# R430：一颗流星**落地**那一帧 —— 爆点 / 飘字 / 闪红 / 掉血全在这一刻，
			# 和「飞下来的那颗」严丝合缝。这就是「伤害提示与动画相符」的唯一落点。
			sfx.play("attack")
			var ml_pos: Vector2 = (d.pos as Vector2) + _scroll_dy(float(d.get("sc", _grid_scroll)))
			var ml_dmg := int(d.get("dmg", 0))
			if bool(d.get("to_hp", false)):
				_drop_hp("hp_opp" if str(d.get("side", "")) == GameEngine.SIDE_SELF else "hp_self")
			else:
				var ml_pl: Variant = d.get("pl")
				if ml_pl != null and is_instance_valid(ml_pl):
					_flashes[ml_pl] = {"col": Color(0.9, 0.15, 0.1), "start": n, "dur": 420}
					_drop_hp(ml_pl)
			# R431：落地也走同一套色阶 —— 外圈红最大最慢，往里一圈比一圈小、快、亮
			_bursts.append({"pos": ml_pos, "sc": _grid_scroll, "start": n, "dur": 640,
				"col": METEOR_C_TAIL, "big": true})
			_bursts.append({"pos": ml_pos, "sc": _grid_scroll, "start": n + 60, "dur": 520,
				"col": METEOR_C_MID, "big": false})
			_bursts.append({"pos": ml_pos, "sc": _grid_scroll, "start": n + 120, "dur": 400,
				"col": METEOR_C_CORE, "big": false})
			if ml_dmg > 0:
				_floaters.append({"pos": ml_pos + Vector2(0, -14), "sc": _grid_scroll,
					"text": "-%d" % ml_dmg,
					"col": UiTheme.KIND_SKILL, "start": n, "dur": 1200})
			_shake(6.0, 240)
		"absorb_fx":
			# R393：代受演出到点（与攻击撞击同帧）。两头都画：
			# src（受害格）报「接下 N」，dst（承受格）爆点 + 「-N」。
			sfx.play("heal")
			if d.has("say"):
				_say(str(d["say"]))
			var ab_src: Vector2i = d.get("src", Vector2i(-1, -1))
			var ab_dst: Vector2i = d.get("dst", Vector2i(-1, -1))
			var ab_n: int = int(d.get("amount", 0))
			if ab_src.x >= 0 and ab_n > 0:
				_floaters.append({"pos": _cell_center(ab_src) + Vector2(0, -14),
						"sc": _grid_scroll, "text": "接下 %d" % ab_n,
						"col": COL_FIELD_PERSIST, "start": n, "dur": 1600, "size": 16})
			if ab_dst.x >= 0:
				var ab_pl: Placement = d.get("pl")
				if ab_pl != null:
					_flashes[ab_pl] = {"col": Color(0.9, 0.15, 0.1), "start": n, "dur": 420}
					if ab_n > 0 and _hp_pending.get(ab_pl, []).size() == 1:
						_drop_hp(ab_pl)
					elif ab_n > 0:
						_drop_hp(ab_pl, ab_n)
				_bursts.append({"pos": _cell_center(ab_dst), "sc": _grid_scroll,
						"start": n, "dur": 520, "col": COL_FIELD_PERSIST, "big": true})
				_floaters.append({"pos": _cell_center(ab_dst) + Vector2(0, -14),
						"sc": _grid_scroll, "text": "-%d" % ab_n,
						"col": Color("f0a0a0"), "start": n, "dur": 1600, "size": 17})
				_shake(4.0, 220)
		"fx_hit":
			# R288：通用受击到点 —— 爆点 + 伤害数字（不分来源，谁打的都看得见）
			sfx.play("attack")
			var fc2: Vector2i = d.get("cell", Vector2i(-1, -1))
			if fc2.x >= 0:
				var fpos: Vector2 = _cell_center(fc2)
				_bursts.append({"pos": fpos, "sc": _grid_scroll, "start": n, "dur": 520,
						"col": d.get("col", Color("8f5ad0")), "big": false})
				# R645：多段的第 N 段往右上走一格 —— 时间错开 + 位置错开，两层都做才读得清
				var fsx := int(d.get("seg", -1))
				var foff := Vector2.ZERO if fsx < 0 else FX_SEG_FLOAT_STEP * float(fsx)
				# R679：中毒的掉血数字改毒绿。受击数字原本一律 `SIDE_FOE`（敌方红），
				# 毒伤混在里面看不出是毒 —— 但只有中毒这一条分叉，其它来源保持原色
				# （R288 定的「受击数字统一敌方色」不动）。
				var ftxt_col: Color = UiTheme.SIDE_FOE
				if str(d.get("source", "")) == "中毒":
					ftxt_col = FxArt.color_of(FxArt.POISON)
				_floaters.append({"pos": fpos + Vector2(0, -10) + foff, "sc": _grid_scroll,
						"text": str(d.get("label", "")) if str(d.get("label", "")) != "" else "-%d" % int(d.get("dmg", 0)),
						"col": ftxt_col,
						"start": n, "dur": 1150,
						"size": int(d.get("size", 0)) if int(d.get("size", 0)) > 0 else 20})
				_shake(3.0, 180)
				# R363：多目标效果（带 `seq`）到点 → 受击闪红 + 卡面生命这一刻才掉，
				# 与普通攻击的「闪红 → 掉血」完全同一条读法。
				var fpl = d.get("pl")
				if fpl != null and bool(d.get("hold", false)):
					_flashes[fpl] = {"col": Color(0.9, 0.15, 0.1), "start": n, "dur": 420}
					_drop_hp(fpl, int(d.dmg))
		"hp_hit":
			if d.has("say"):
				_say(str(d["say"]))      # R361：播报与撞击同一刻
			var hk = d.get("hpkey")
			if hk != null:
				_drop_hp(hk)   # 撞击演出到点：HP 横幅数字才开始往下掉
			# 直击 HP 撞上横幅：爆点 + 掉血飘字 + 震屏（与冲锋动作对齐）；
			# 「溢出」用 label 字段区分，好认是哪一下漏过去的。
			sfx.play("attack")
			_bursts.append({"pos": d.pos as Vector2, "start": n, "dur": 600,
					"col": Color("ff7043"), "big": true})
			# R1013：飘字原来贴在血条中线上（`-6`），而 `_draw_floaters()` 排在
			# `_draw_hp_banner()` **之前** → 一直被血条盖住，看着就是「只掉数字没演出」。
			# 抬到血条上沿之外（`-34`）并放大一号，任何分辨率下都读得出来。
			_floaters.append({"pos": (d.pos as Vector2) + Vector2(0, -34),
					"text": str(d.get("label", "-%d" % int(d.dmg))),
					"col": UiTheme.SIDE_FOE, "start": n, "dur": 1400, "size": 23})
			_shake(6.5, 320)


func _play_destroy_fx(center: Vector2, card: CardData) -> void:
	## 击破演出：音效 + 卡牌幽灵淡出 + 大爆点 + 「击破」飘字 + 震屏。
	## R151 P1-18：先插一帧冲击白闪（60ms，日漫「锐利高光」），幽灵 / 爆点顺延 60ms。
	sfx.play("destroy")
	if not _shot_pending:
		_impacts.append({"pos": center, "sc": _grid_scroll, "start": _now(), "dur": 60})
	_ghosts.append({"center": center, "sc": _grid_scroll,
			"name": str(card.card_name), "start": _now() + 60, "dur": 800})
	_bursts.append({"pos": center, "sc": _grid_scroll, "start": _now() + 60, "dur": 640,
			"col": Color("e53935"), "big": true})
	_floaters.append({"pos": center + Vector2(0, -14), "sc": _grid_scroll,
			"text": "%s 击破" % str(card.card_name),
			"col": UiTheme.INK_600, "start": _now(), "dur": 1000})
	_shake(9.0, 380)


func _draw_attack_fx() -> void:
	## 「谁攻击了谁」投射演出：锁定环 → 攻击者蓄力 → 弹体沿轨迹飞向目标 → 命中。
	var n := _now()
	for pair: Array in engine.state.iter_board():
		var p: Placement = pair[1]
		if not _attacks.has(p):
			continue
		var a := _visible_attack(p, n)
		if n < int(a.start):
			continue   # 排队中：等前一段（如滑行）演完再开始，避免两段互相吞
		var t := clampf(float(n - int(a.start)) / int(a.dur), 0.0, 1.0)
		# R171：src/dst 是攻击创建时烘焙的像素 → 按滚动差补正
		# （adir 是两者差值方向，滚动对差值天然免疫，不用动）。
		var ady := _scroll_dy(float(a.get("sc", _grid_scroll)))
		var src := (a.src as Vector2) + ady
		var dst := (a.dst as Vector2) + ady
		var adir := a.dir as Vector2
		var dmg := int(a.get("dmg", 2))
		var is_hp := str(a.get("kind", "unit")) == "hp"
		if not is_hp:
			# ① 目标锁定环：脉动双圈，命中前钉在目标头上，命中后淡出
			var ring_a := 0.9 * (0.75 + 0.25 * sin(n / 90.0)) * minf(t * 6.0, 1.0)
			if t > ATK_IMPACT_T:
				ring_a *= 1.0 - (t - ATK_IMPACT_T) / (1.0 - ATK_IMPACT_T)
			draw_arc(dst, 30.0, 0.0, TAU, 28, Color(0.85, 0.12, 0.1, ring_a), 3.0)
			draw_arc(dst, 38.0, 0.0, TAU, 28, Color(0.85, 0.12, 0.1, ring_a * 0.4), 1.6)
			# ② 预告轨迹线：虚线感的淡色引导线（发射前显示）
			if t < ATK_LAUNCH_T + 0.08:
				var guide := Color(1.0, 0.55, 0.15, 0.28)
				draw_dashed_line(src + adir * 30.0, dst, guide, 2.0, 10.0)
		# ③ 攻击者蓄力光环（发射前脉动变亮）
		if t < ATK_LAUNCH_T:
			var charge := t / ATK_LAUNCH_T
			draw_arc(src, 34.0 + 4.0 * sin(n / 70.0), 0.0, TAU, 24,
					Color(1.0, 0.6, 0.1, 0.25 + 0.45 * charge), 2.0 + charge * 2.0)
		if is_hp and src.distance_to(dst) <= CELL:
			if t >= ATK_IMPACT_T and t <= ATK_IMPACT_T + 0.28:
				var kh := (t - ATK_IMPACT_T) / 0.28
				draw_line(src + adir * 12.0, src + adir * (36.0 + 30.0 * kh),
						Color(1.0, 0.68, 0.28, 0.75 * (1.0 - kh)), 4.0)
				draw_arc(dst, 34.0 + 66.0 * kh, 0.0, TAU, 26,
						Color(1.0, 0.45, 0.15, 0.85 * (1.0 - kh)), 3.5)
		elif t >= ATK_LAUNCH_T and t <= ATK_IMPACT_T + 0.06:
			# ④ 弹体：从攻击者飞向目标（加速），带拖尾与光晕
			var fk := clampf((t - ATK_LAUNCH_T) / (ATK_IMPACT_T - ATK_LAUNCH_T), 0.0, 1.0)
			var ke := fk * fk * 0.4 + fk * 0.6  # 轻微加速
			var pos := src.lerp(dst, ke)
			var r := 5.0 + minf(dmg, 6.0)       # 弹体大小随攻击力
			# 拖尾：沿飞行反方向渐隐
			var tail := pos - adir * (34.0 + 26.0 * (1.0 - fk))
			var trail := Color(1.0, 0.5, 0.1, 0.55 * (1.0 - fk * 0.5))
			draw_line(tail, pos, trail, r * 0.9)
			draw_line(tail - adir * 22.0, tail, Color(1.0, 0.5, 0.1, 0.22), r * 0.5)
			# 光晕 + 亮核
			draw_circle(pos, r + 6.0, Color(1.0, 0.55, 0.1, 0.35))
			draw_circle(pos, r, Color(1.0, 0.62, 0.12, 0.95))
			draw_circle(pos, r * 0.45, Color(1.0, 0.95, 0.75, 1.0))


func _draw_ghosts() -> void:
	var n := _now()
	for g: Dictionary in _ghosts:
		var t := clampf(float(n - int(g.start)) / int(g.dur), 0.0, 1.0)
		var alpha := 1.0 - t
		var center: Vector2 = (g.center as Vector2) + _scroll_dy(float(g.get("sc", _grid_scroll)))
		var rect := Rect2(center - Vector2(BOARD_CARD_W, BOARD_CARD_H) / 2.0,
				Vector2(BOARD_CARD_W, BOARD_CARD_H))
		draw_rect(rect, Color(1, 1, 1, 0.85 * alpha))
		draw_rect(rect, Color(0.6, 0.6, 0.6, alpha), false, 1.5)
		_draw_string_center(_font, UI_FS_MICRO, str(g.name), center + Vector2(0, 4),
				Color(0.3, 0.3, 0.3, alpha), -1)


func _draw_speech_bubbles() -> void:
	## R386：气泡画在**遮罩之后、面板之前**的屏幕空间（与飘字同层，共享震屏偏移）——
	## 这样它盖得住卡牌与状态徽标，又不会盖住手牌和左栏详情。
	if _bubbles.is_empty():
		return
	var n := _now()
	var bounds := Rect2(GRID_X, GRID_Y, GRID_W, GRID_H)
	for b: SpeechBubble in _bubbles:
		var at := _bubble_anchor(b.cell)
		# 说话者已经滚出可视窗 → 不画（否则气泡会被 clamp 成贴在棋盘边缘的一片）
		var off_top := at.y < bounds.position.y - BOARD_CARD_H * 0.5
		var off_bot := at.y > bounds.position.y + bounds.size.y + BOARD_CARD_H * 0.5
		if off_top or off_bot:
			continue
		b.draw(self, n, at, bounds)


func _tick_bubbles() -> void:
	## 气泡推进：演完的接队列里的下一句，没有下一句就回收。
	var n := _now()
	var i := 0
	while i < _bubbles.size():
		var b: SpeechBubble = _bubbles[i]
		if b.is_finished(n):
			if b.has_queue():
				b.restart(b.queue.pop_front(), n)
			else:
				_bubbles.remove_at(i)
				continue
		i += 1
	if not _bubbles.is_empty():
		queue_redraw()     # 吐字逐帧推进，不能走 _pulse_redraw 降频


func _demo_bubbles(place_first: bool) -> void:
	## `--bubbles` 出图布景。`place_first` 只有第一次为 true —— 演出循环时只重发台词，
	## 否则每循环一次都会再 place 一批单位（棋盘会越堆越满）。
	if engine == null:
		return
	if repo == null:
		repo = CardRepo.load_json()
	if place_first:
		engine.ai_enabled = false
		engine.state.board.clear()
		engine.state.hand.clear()
		var bb_rows := [
			{"cell": Vector2i(4, 1), "id": 8003, "say": "我准备好了。"},
			{"cell": Vector2i(1, 0), "id": 1011,
					"say": "站住。想从这儿过去，先问过我手里这面盾。"},
			{"cell": Vector2i(2, 2), "id": 1055, "say": "……嘎。"},
		]
		for row: Dictionary in bb_rows:
			var bb_cell: Vector2i = row["cell"]
			var bb_card: CardData = repo.get_card(int(row["id"]))
			if bb_card == null:
				continue
			var bb_side := GameEngine.SIDE_OPPONENT
			if bb_cell.x >= 3:
				bb_side = GameEngine.SIDE_SELF
			engine.state.place(bb_card, bb_cell, bb_side)
		_grid_intro_t = -1.0
		# 钉在棋盘顶部：row 0/1 的卡（上半场）不出画面，尾巴朝下才有对照
		_grid_scroll = _grid_scroll_min()
		_banner = {}                     # 开局「我方回合」横幅会盖住上半场的泡泡
	for row2: Dictionary in [
			{"cell": Vector2i(4, 1), "say": "我准备好了。"},
			{"cell": Vector2i(1, 0), "say": "站住。想从这儿过去，先问过我手里这面盾。"},
			{"cell": Vector2i(2, 2), "say": "……嘎。"}]:
		say_bubble(row2["cell"], str(row2["say"]))

func _draw_floaters() -> void:
	var n := _now()
	for f: Dictionary in _floaters:
		var t := clampf(float(n - int(f.start)) / int(f.dur), 0.0, 1.0)
		if t <= 0.0:
			continue  # 延迟启动的飘字
		# R171：格锚飘字随棋盘滚动补正
		var base_pos: Vector2 = _fx_pos(f)
		# R117：棋盘上沿从 136 移到 52，`GRID_Y - 36 / -62` 这类飘字起点会钻到顶栏
		# 底下（顶栏 36px，且是子节点、画在本层之上）→ 统一压在顶栏之下。
		base_pos.y = maxf(base_pos.y, 44.0)
		var col: Color = f.col
		var txt := str(f.text)
		# R770：数字与说明文字**分两套画法** —— 数字走 GBF 风弹字，说明保持带底条。
		# ⚠️ 形状判据只认「整串带符号整数」；**别拿正负当判据** —— 伤害数字本身是负数。
		var is_num := DmgNumber.is_number_text(txt)
		# R764 宣传录制：说明类飘字（「复制入手」「冰封」这类）固定是中文，直接不画；
		# 伤害 / 治疗数字照旧 —— 宣传片要的正是那套新数字素材。
		if _trailer_clean and not is_num:
			continue
		# 每轮都先把变换钉回屏幕空间的震动 —— 上一轮的数字改过 transform，
		# 说明类分支不改 → 不钉回来就会被上一张数字的缩放 / 旋转带歪。
		draw_set_transform(_shake_cur, 0.0, Vector2.ONE)
		if not is_num:
			# R770b：说明类飘字（法术名 / 「接下 5」/「冰封」）从「便利贴方块」换成
			# **胶囊徽标** —— 它们要**读**，所以不进数字那套弹性弹字；但样式得跟
			# 数字同代，不然同屏一个贴纸一个大字。
			var alpha := 1.0 - t * t
			_paint_status_label(_font_bold, base_pos + Vector2(0, -30.0 * t), txt,
					col, alpha, int(f.get("size", 15)))
			continue
		# R770：伤害 / 治疗数字 —— 弹性 pop + 双层描边 + 厚度层 + 顶高光。
		# 字号仍以调用方给的 `size`（历史默认 20）为基准，按分级再放大一档。
		var tier := DmgNumber.tier_of_amount(DmgNumber.amount_of_text(txt))
		var an := DmgNumber.anim(t)
		var px := int(round(float(f.get("size", 20)) * DmgNumber.size_scale(tier)))
		var sc := float(an["scale"])
		var center := base_pos + Vector2(float(an["dx"]), float(an["dy"]))
		# 变换叠在**屏幕空间的震动**上（此刻棋盘变换已在 _draw() 里复位）
		draw_set_transform(_shake_cur + center, float(an["rot"]), Vector2(sc, sc))
		_paint_dmg_number(_font_bold, Vector2.ZERO, px, txt, float(an["alpha"]),
				DmgNumber.palette(tier, col), tier)
	draw_set_transform(_shake_cur, 0.0, Vector2.ONE)


func _paint_dmg_number(font: Font, center: Vector2, px: int, text: String, alpha: float,
		pal: Dictionary, tier: int) -> void:
	## R770：GBF 风伤害数字的笔法 —— **R774d 起唯一实现在 `DmgNumber.paint()`**。
	## 留这一层只是为了不动调用点（飘字 / 拖卡预览两处坐标语义不同），内部纯转发。
	## ⚠️ 仍然不加变换：`center` 由调用方按自己那套空间算好再传进来。
	DmgNumber.paint(self, font, center, px, text, alpha, pal, tier)


func _draw_dmg_preview(cell: Vector2i, info: Dictionary) -> void:
	## R384（用户口径：「选目标前要能预览实际会造成多少伤害」）——
	## 目标格右下角那个「-N」，**最终值**（全部加成与减伤都算完），不是卡面数字。
	## 数值一律来自引擎的只读口（`preview_attack_damage` / `preview_attack_hp` /
	## `preview_spell_damage`）；`dmg < 0` = 引擎自己都拿不准 → **什么都不画**。
	## ⚠️ 0 也要画：玩家得知道「这一下打不穿护甲 / 被挡掉了」，不画会被读成「没生效」。
	## 位置挑右下角：卡面主体居中、血条在底部正中、状态徽标在顶部 —— 只剩这里不挡东西。
	##
	## R770：深红硬方块底板 → 粗描边数字。方块压在卡图上像贴纸、还挡掉一块画面；
	## 描边能同样地把数字抠出来却不挡内容。字号跟最终伤害分级（重击更大更金），
	## 扫一眼就知道这一下值不值得打。
	var d := int(info.get("dmg", -1))
	if d < 0:
		return
	var r := _cell_rect(cell)
	var txt := ("-%d" % d) if d > 0 else "0"
	var tier := DmgNumber.TIER_NORMAL
	var pal := {}
	if d > 0:
		tier = DmgNumber.tier_of_amount(d)
		pal = DmgNumber.palette(tier, UiTheme.SIDE_FOE)
	else:
		# 打不穿：灰调 —— 不是「没生效」，是「生效了但被吃掉了」，颜色要区别于普通伤害
		pal = {"core": Color("d9d3c6"), "depth": Color("5c564c"),
				"edge": Color("14120f"), "hi": Color(1.0, 1.0, 1.0, 0.26)}
	var px := DmgNumber.preview_size(tier)
	var w := _font_bold.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	# 右对齐、贴着格子右下角（字的下缘离格线只留 4px）—— 那里是卡面唯一没有
	# 正文 / 血条的区域；再往上就会被卡面自己的数值行吃掉。
	var center := Vector2(r.end.x - 10.0 - w * 0.5, r.end.y - 6.0 - float(px) * 0.45)
	# R770：卡图是亮的 —— 只靠描边，浅色卡面上根本读不出「-10」。垫一块**小圆角暗底**：
	# 比旧版那个硬方块窄一大圈，但压得够实（不然会和卡面数值糊成一片）。
	var plate := Rect2(center.x - w * 0.5 - 8.0, center.y - float(px) * 0.52 - 3.0,
			w + 16.0, float(px) + 6.0)
	_dmg_plate(plate, Color(0.045, 0.034, 0.027, 0.86), 7)
	# R770b：再加一圈同色相细边 —— 纯黑块压在浅卡面上像贴了块膏药，
	# 有边才像「数值芯片」，也顺手把它的边和卡面数值行分开。
	var dep: Color = pal["depth"]
	_dmg_edge(plate, Color(dep.r, dep.g, dep.b, 0.88), 7)
	_paint_dmg_number(_font_bold, center, px, txt, 1.0, pal, tier)


func _dmg_plate(rect: Rect2, col: Color, rad: int) -> void:
	## R770：伤害数字的**唯一底板**（圆角暗块）。复用同一个 StyleBoxFlat 实例 ——
	## 预览一次最多 5 格、每帧重画，逐帧 new 属于白给的分配。
	if _dmg_plate_box == null:
		_dmg_plate_box = StyleBoxFlat.new()
		_dmg_plate_box.anti_aliasing = true
	_dmg_plate_box.bg_color = col
	_dmg_plate_box.set_corner_radius_all(rad)
	draw_style_box(_dmg_plate_box, rect)


func _dmg_edge(rect: Rect2, col: Color, rad: int) -> void:
	## R770b：1px 色相细边（透明底 + 一圈 border）。Capsule 的圆角直接给 rad
	## （= 高的一半），StyleBoxFlat 会自动夹到合法范围。
	if _dmg_edge_box == null:
		_dmg_edge_box = StyleBoxFlat.new()
		_dmg_edge_box.anti_aliasing = true
		_dmg_edge_box.bg_color = Color(0.0, 0.0, 0.0, 0.0)
		_dmg_edge_box.set_border_width_all(1)
	_dmg_edge_box.border_color = col
	_dmg_edge_box.set_corner_radius_all(rad)
	draw_style_box(_dmg_edge_box, rect)


func _paint_status_label(font: Font, center: Vector2, text: String, tint: Color,
		alpha: float, px: int) -> void:
	## R770c：说明类飘字的**唯一入口**。真正的画法在 `StatusBadge.paint()` ——
	## 那里要按关键词配图案（冰封 → 雪晶 / 中毒 → 毒滴…），比一层「胶囊 + 描边字」
	## 重得多；留在本函数里会把 battle_scene 再撑长两百行。
	## ⚠️ 仍然**不改变换**（坐标是屏幕空间中心），与 `_paint_dmg_number()` 同规矩。
	# R770c：短状态名在 15px 上图案只有 8px，细节全糊 → 抬到 16 起画。
	StatusBadge.paint(self, font, center, text, tint, alpha, maxi(px, 16))



func _draw_highlights() -> void:
	# R384：攻击预览要先知道「谁在打」—— 只认**选中的己方单位**（选中敌方时
	# `preview_*` 一律返回 -1，数字不会冒出来）。
	var atk_src := Vector2i(-1, -1)
	if selection != null and selection[0] == "board" and engine != null:
		var sp := engine.state.unit_at(selection[1])
		if sp != null and sp.owner == GameEngine.SIDE_SELF:
			atk_src = selection[1]
	for cell in move_targets:
		_hl(cell, COL_MOVE)
	# R467 枭熊：悬停一个绿格 → 把**它落地会砸到的那几格**标成琥珀并报伤害。
	# 与技能卡的悬停预告同一套路（触屏没有 hover，靠选中时那行提示文字兜底）。
	if atk_src.x >= 0 and engine != null:
		var lsel: Placement = engine.state.unit_at(atk_src)
		if lsel != null and engine.is_leaper(lsel):
			var lhov: Variant = _cell_at(get_local_mouse_position())
			if lhov != null and move_targets.has(lhov):
				for sc2: Vector2i in engine._slam_cells(lhov as Vector2i, GameEngine.SIDE_SELF):
					_hl(sc2, COL_SLAM)
					_draw_dmg_preview(sc2, engine.preview_hit_damage(
							engine.state.unit_at(sc2), lsel.effective_power(), true, false))
	for cell in attack_targets_arr:
		_hl(cell, COL_ATTACK)
		if atk_src.x >= 0:
			_draw_dmg_preview(cell, engine.preview_attack_damage(atk_src, cell))
	for cell in hp_targets_arr:
		_hl(cell, COL_HP)
		_draw_string_box_center(_font_bold, UI_FS_LABEL, "HP", _cell_center(cell), Color.WHITE)
		if atk_src.x >= 0:
			_draw_dmg_preview(cell, engine.preview_attack_hp(atk_src))
	var spell_card: CardData = null
	if spell_pending >= 0 and engine != null and spell_pending < engine.state.hand.size():
		spell_card = engine.state.hand[spell_pending]
	# R404 涂装机器人：可点来「变成」的己方单位（与技能目标同色，但来源是引擎的入场待办）
	if engine != null and engine.paint_pending:
		for pcell in engine.paint_options():
			_hl(pcell, COL_SPELL)
	for cell in spell_targets:
		_hl(cell, COL_SPELL)
		# R393（用户口径）：**点选目标这条路上也要报最终伤害**。以前只有鼠标停在哪一格
		# 才由 `_draw_spell_preview` 临时报一次 —— 触摸屏根本没有 hover，等于永远看不到。
		# 口径与攻击卡一致：只给「这一格真的有单位」的，空格不猜（见 preview_spell_damage）。
		if spell_card != null and engine.state.unit_at(cell) != null:
			_draw_dmg_preview(cell, engine.preview_spell_damage(spell_card, cell))
	# R242：「点手卡 → 点目标」这条路上，鼠标停在某一格时同样给 AOE 范围 / 自伤警告。
	# 与拖拽共用 `_draw_spell_preview`，两条路的画法不会分叉。
	if spell_pending >= 0 and engine != null and spell_pending < engine.state.hand.size():
		var hov: Variant = _cell_at(get_local_mouse_position())
		if hov != null and spell_targets.has(hov):
			_draw_spell_preview(engine.state.hand[spell_pending], hov)
	# R102：两段式技能**已选中第一个单位**的标记（金黄粗描边 + 角标「已选」）。
	# 潜伏 9100 与双向传送 8061 共用这一套 —— 满足「选中哪个要看得见、右键能取消」。
	_draw_picked_marker()
	# R118：误点空位之后进入「再点一次才取消」的过渡态 —— 同样必须看得见。
	_draw_cancel_armed_marker()
	# 叠栅栏（栅栏修复术 6021）：选中的手牌是栅栏时，把可合并的己方栅栏格标成橙色「叠」
	if selection != null and selection[0] == "hand" \
			and selection[1] >= 0 and selection[1] < engine.state.hand.size():
		var sel_card: CardData = engine.state.hand[selection[1]]
		for mcell in _fence_merge_cells(sel_card):
			_hl(mcell, COL_FENCE_MERGE)
			_draw_string_box_center(_font_bold, UI_FS_LABEL, "叠", _cell_center(mcell), Color.WHITE)


func _picked_src() -> Vector2i:
	## 当前「两段式技能已选中的第一个单位」格 —— 潜入与双向传送共用一个入口。
	if _infiltrate_src.x >= 0:
		return _infiltrate_src
	if _swap_src.x >= 0:
		return _swap_src
	return Vector2i(-1, -1)


func _draw_picked_marker() -> void:
	## 在**已选中**的那个单位格上画金黄粗描边 + 角标「已选」。
	## 用描边而不是 `_hl` 的整格填充：填充会把单位本体盖住，正好违背"标明选中了哪个"。
	var src := _picked_src()
	if src.x < 0 or not engine.state.board.has(src):
		return
	var r := _cell_rect(src).grow(-1.0)
	draw_rect(r, COL_PICKED, false, 4.0)
	# 角标：右上角小方块 + 「已选」两字
	var tag := Rect2(r.position.x + r.size.x - 34.0, r.position.y + 1.0, 33.0, 14.0)
	draw_rect(tag, COL_PICKED)
	_draw_string_center(_font_bold, UI_FS_MICRO, "已选",
			tag.position + tag.size / 2.0, Color.BLACK, -1)


func _draw_cancel_armed_marker() -> void:
	## R118：`_cancel_armed` 为真时，在**选中的那个单位格**上挂脉冲橙环 + 角标「取消?」。
	## 为什么非要画：状态栏只有 310px、而且 2.5 秒后就被悬停信息接管 ——
	## 这时玩家手上还捏着一次「已移动、未攻击」的行动，必须一眼看得见
	## 「还差一次点击才会丢掉它」，否则会以为点一下就已经取消了。
	## ⚠️ 环必须**画粗 + 近乎不透明**（与 `_draw_picked_marker` 同为 4px 量级）：
	##    `_draw_grid()` 早在每张单位卡所在格上画了一圈 3px 的**敌我框**
	##    （`COL_OWN_FRAME` 绿 / `COL_ENEMY_FRAME` 暗红），同一位置上压一层半透明的
	##    琥珀会混成说不清的黄绿（R118 出图实测：0.7 透明度的琥珀 + 绿框 = 黄绿，读不出
	##    「这是额外的状态」）。所以这里用**近乎不透明的橙**明确盖住那一圈几帧：
	##    这是个瞬时状态，拿归属色换「一眼看出还差一次点击」是划算的。
	## 用描边 + 角标而不是整格填充：填充会盖住单位本体（与 `_draw_picked_marker` 同款理由）。
	if not _cancel_armed or selection == null or selection[0] != "board":
		return
	var cell: Vector2i = selection[1]
	if not engine.state.board.has(cell):
		return
	var r := _cell_rect(cell).grow(-1.0)
	var t := float(_now()) / 1000.0
	var pulse := (sin(t * 4.2) + 1.0) * 0.5          # 0..1 呼吸
	var col := Color(COL_CANCEL_ARMED.r, COL_CANCEL_ARMED.g, COL_CANCEL_ARMED.b,
			0.90 + 0.10 * pulse)
	draw_rect(r, col, false, 3.0 + 2.0 * pulse)
	var tag := Rect2(r.position.x + r.size.x - 45.0, r.position.y + 2.0, 44.0, 15.0)
	draw_rect(tag, COL_CANCEL_ARMED)
	_draw_string_center(_font_bold, UI_FS_MICRO, "取消?",
			tag.position + tag.size / 2.0, Color(0.10, 0.07, 0.02), -1)


func _cell_center(cell: Vector2i) -> Vector2:
	return Vector2(GRID_X + cell.y * CELL_W + CELL_W / 2,
			GRID_Y + cell.x * CELL + CELL / 2 - _grid_scroll)


func _scroll_dy(sc: float) -> Vector2:
	## R171：动画 / 特效创建时把当时的 _grid_scroll 烘进了像素位置；之后棋盘再滚动，
	## 这些位置就过期了 —— 单位卡看着「不跟板、慢半拍」，动画结束才瞬移回格位。
	## 按「创建时滚动量 − 当前滚动量」补回 y 差（x 不随滚动变）。
	return Vector2(0, sc - _grid_scroll)


func _fx_pos(f: Dictionary) -> Vector2:
	## 特效字典的当前绘制位置（R171 唯一取值口）：带 "sc" 标签（创建时的
	## _grid_scroll）的是格锚特效 → 做滚动补正；没标签的是 UI 锚点
	## （费用面板 / HP 横幅 / 手牌区 / 卡组列），本来就不随棋盘滚。
	var p: Vector2 = f["pos"]
	if f.has("sc"):
		p += _scroll_dy(float(f["sc"]))
	return p


func _hl(cell: Vector2i, col: Color) -> void:
	# ⚠️ R118 订正：R117 把格子拆成双轴（`CELL_W 102` × `CELL 90`）时**漏了这一处** ——
	# 横边仍按 `CELL` 算，于是移动 / 攻击 / HP / 法术格的高亮框整体**左移且变窄**
	# （最右一列偏 24px、宽 86 而非 98），与格子线、与卡牌位置都对不上。
	# 高亮是「这一格能做什么」的唯一通道，错位会直接读成「旁边那格能做什么」。
	draw_rect(_cell_rect(cell).grow(-2.0), col)


func _draw_grid_mask() -> void:
	## R123：把滚出棋盘可视窗的内容盖掉 —— 上面是工具栏、下面是手牌。
	## 有背景纹理时按同一比例采样对应区域补上，棋盘上下沿看起来就是「被窗口裁掉」；
	## 顺带画「上下还能滚」的双箭头（R127 起不再画右沿滚动条；只在第一局给新玩家）。
	if not _grid_scrollable():
		return
	# 下沿一直盖到窗口底部：手牌画在遮罩**之后**，有牌时自然会盖回来；
	# 没牌（空手牌区）也不能让棋盘内容漏到 619 以下。
	# ⚠️ R139：横向必须盖到**边框外沿**（GRID_X - BAND_L .. GRID_X + GRID_W + BAND_R）——
	#    边框跟着内容滚动后，它的顶带 / 底带会越过可视窗上下沿；只按 GRID_W 盖，
	#    左右两条竖直边带就会漏出石色（背景纹理不透明，盖住才是干净的裁断）。
	# R146：开场放大时整块棋盘（含边框）绕**可视窗中心**放大 → 边框的左右边带会推到
	#   原位之外。遮罩范围必须按同一比例摊开，否则石色边带会漏到左右两栏上。
	#   ⚠️ 可视窗本身在屏幕上不动（缩放中心就是它）→ 上下两条仍按 GRID_Y / GRID_Y+GRID_H 切；
	#      横向两条带的宽度 = 边带外推的那一段（不放大时正好 0 宽，被下面的守卫跳过）。
	var z := _grid_zoom
	var zc := GRID_X + GRID_W * 0.5
	# ⚠️ 余量只加在遮罩**范围**上（不是把带子变宽去盖别的东西）：带内取的是背景纹理 →
	#    z=1 时多出来的那几像素本来就是背景，看不出差别；左右两条新带也因此照旧无害。
	var pad := GRID_MASK_PAD
	var fx := zc + (GRID_X - GRID_FRAME_BAND_L - zc) * z - pad
	var fx2 := zc + (GRID_X + GRID_W + GRID_FRAME_BAND_R - zc) * z + pad
	var fl := GRID_X - GRID_FRAME_BAND_L
	var fr := GRID_X + GRID_W + GRID_FRAME_BAND_R
	var bands: Array[Rect2] = [
		Rect2(fx, 0, fx2 - fx, GRID_Y),
		Rect2(fx, GRID_Y + GRID_H, fx2 - fx, WINDOW_H - (GRID_Y + GRID_H)),
		Rect2(fx, GRID_Y, fl - fx, GRID_H),
		Rect2(fr, GRID_Y, fx2 - fr, GRID_H),
	]
	for r: Rect2 in bands:
		if r.size.x <= 0.0 or r.size.y <= 0.0:
			continue
		if _bg_tex != null:
			var ts := _bg_tex.get_size()
			draw_texture_rect_region(_bg_tex, r,
					Rect2(Vector2(r.position.x / WINDOW_W, r.position.y / WINDOW_H) * ts,
							Vector2(r.size.x / WINDOW_W, r.size.y / WINDOW_H) * ts))
			# ⚠️ 与主背景**同一个暗罩**：漏了这一条，棋盘上下沿补出来的那两条
			#    会比别处亮一截，看着像两块补丁。
			draw_rect(r, COL_BG_SCRIM, true)
		else:
			draw_rect(r, COL_BG)
	# R127：**不再画滚动条** → 改用半透明双箭头。棋盘只有 120px 滚动余量，
	#   滑块短得几乎读不出比例，箭头反而更直接。
	# ⚠️ 方向与地图两处**相反**：这里的内容偏移是 `- _grid_scroll` →
	#   越大看得越靠**下**（第 5、6 行），所以「还能往下」对应**未到顶**。
	# R141：**不再只给新玩家第一局** —— 战场 3×6 上下两个方向还有空间就画箭头
	#   （上方有内容 → 上箭头；下方有内容 → 下箭头），两端都到底才整组消失。
	var sm := _grid_scroll_max()
	ScrollHint.draw(self, GRID_X + GRID_W * 0.5,
			GRID_Y + GRID_HINT_INSET,
			GRID_Y + GRID_H - GRID_HINT_INSET,
			_grid_scroll > _grid_scroll_min() + 0.5,   # 还能往上（回到第 1 行）
			_grid_scroll < sm - 0.5,   # 还能往下（看第 5、6 行）
			ScrollHint.breath())


func _draw_level_plate() -> void:
	## R138：关卡名从「棋盘下沿 10px 灰字」挪到**右上角**的独立铭牌 ——
	## 深底 + 金边 + 更大字号，压在当层地图底图上也一眼可见。
	## ⚠️ 新手指引条（`_tut_bar`，横跨 y 36~82）会盖住这里 → 它开着时不画，少一层重复文字。
	if engine == null or engine.state == null or engine.state.level_name == "":
		return
	if _tut_bar != null and _tut_bar.visible:
		return
	var shown_level := GameLevels.display_name(_cur_level) if not _cur_level.is_empty() else engine.state.level_name
	var txt := GameI18n.ui("battle", "BATTLE_LEVEL", "关卡：%s") % shown_level
	var px := UI_FS_LABEL
	var tw := _font_bold.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var pad_x := 18.0
	var ph := 34.0
	var rect := Rect2(WINDOW_W - 18.0 - (tw + pad_x * 2.0), 50.0, tw + pad_x * 2.0, ph)
	draw_rect(rect.grow(2.0), Color(0, 0, 0, 0.22), true)          # 投影：把铭牌从底图上托出来
	UiTheme.draw_info_card(self, rect)          # 深色铭牌底
	draw_rect(rect, UiTheme.ACCENT_GOLD, false, 1.5)               # 金边
	var dm := rect.position + Vector2(pad_x * 0.42, ph * 0.5)       # 左侧小菱形（与角花呼应）
	draw_colored_polygon(PackedVector2Array([dm + Vector2(0, -5), dm + Vector2(5, 0),
			dm + Vector2(0, 5), dm + Vector2(-5, 0)]), UiTheme.ACCENT_GOLD)
	_draw_string_center(_font_bold, px, txt,
			rect.position + Vector2(rect.size.x / 2.0 + 6.0, ph * 0.5),
			UiTheme.PAGE_INK, -1)


func _draw_grid_frame() -> void:
	# Painted leather/brass rim follows the content, without covering terrain.
	BattleHudMaterial.draw_frame(self, Rect2(GRID_X - 8, GRID_Y - _grid_scroll - 8,
			GRID_W + 16, GRID_CONTENT_H + 16))


func _draw_grid_caption() -> void:
	## R931（店长口径）：「战场上方那两个字去掉」—— 棋盘上沿的「战场」栏目标题不再绘制。
	## 棋盘本身就是战场，这块文字只是重复信息，去掉后上沿只留金饰边框。
	## 历史：R139 把标题从会滚的边框挪到可视窗正上方 → R391 改成不铺底只描边 →
	##       R931 整块文字撤掉（`BATTLE_FIELD` 这条 i18n 键保留，将来若要做可开关的
	##       栏目标题还能直接接回来）。
	# ⚠️ **函数与调用点都必须留着**（现在是空实现）：R386 的源码锁用
	#    `find("_draw_grid_caption()")` 的**位置**当排序锚点（气泡 / 浮字 / 手牌都必须
	#    排在它之后），删掉这一行调用那条回归会直接变红。
	pass


func _draw_frame_corner(src: Rect2, at: Vector2, sz: Vector2) -> void:
	## R137：画一只角花（_frame_tex 的 2x 角块区域 -> 同尺寸逻辑块）。
	draw_texture_rect_region(_frame_tex, Rect2(at, sz), src)


func _hp_banner_rect(own: bool) -> Rect2:
	## R1015：血条横幅矩形 —— `_draw_hp_banner()` 与「锁血剩余量」读数共用这一口
	## （读数贴在横幅右侧，布局一改两边同时跟，不会各写一份 338/48 漂开）。
	return Rect2(GRID_X + GRID_W + 18, GRID_Y + GRID_H - 48 if own else GRID_Y + 40, 338, 48)


func _draw_hp_banner() -> void:
	for own in [false, true]:
		var r := _hp_banner_rect(own)
		BattleHudMaterial.draw(self, r)
		var col := Color("416449") if own else Color("8a4b49")
		if _hp_icon != null:
			draw_texture_rect(_hp_icon, Rect2(r.position + Vector2(10, 9), Vector2(28, 28)), false)
		var value := "%d/%d" % [_roll("hp_self", _show_hp("hp_self", engine.state.hp_self)), engine.state.max_hp_self] if own else ("∞" if engine.enemy_hp_infinite else str(_roll("hp_opp", _show_hp("hp_opp", engine.state.hp_opponent))))
		_draw_string_nw(_font_bold, 14, GameI18n.ui("battle", "BATTLE_HP_SELF", "我方生命") if own else GameI18n.ui("battle", "BATTLE_HP_OPPONENT", "敌方生命"), r.position + Vector2(46, 29), col, -1)
		_draw_string_center(_font_bold, 24, value, r.position + Vector2(258, 25), col, -1)


func _end_turn_big_rect() -> Rect2:
	return Rect2(794, 244, 338, 100)


func _end_turn_ready() -> bool:
	## 大按钮能不能按 —— 与 `_on_end_turn()` 的守卫**同源**：那边会直接 return 的
	## 几种状态（对手回合 / 已结算 / 有必须先选完的待办）在这里提前显形，
	## 按钮画灰并写明「对手行动中…」，别让玩家对着一个没反应的按钮点。
	if engine == null or engine.over:
		return false
	if engine.current_side != GameEngine.SIDE_SELF:
		return false
	if engine.crow_pending or engine.whale_pending or engine.endless_pending \
			or engine.rebirth_pending or engine.regret_pending or _recall_pending():
		return false
	if engine.foresight_mode or engine.foresight_pick:
		return false
	# R395：任何选卡页开着（含填充 / 系统升级 / 回收 / 英雄代价这些场景级待选）都不给结束回合
	if _pick != null and _pick.is_picking() and not _pick.is_view():
		return false
	return true


func _draw_end_turn_big() -> void:
	## R391：**自绘**而不是挂一个 Button 节点 —— 这个场景的点击判定全在
	## `_gui_input` / `_on_left_click` 里；插一个 Button 会在**拖牌经过**时抢走
	## 松手事件（牌就卡在手上放不下去了），而自绘只要在 `_on_left_click` 里
	## 判一个矩形。有效性的唯一判据是 `_end_turn_ready()`。
	var r := _end_turn_big_rect()
	var ready := _end_turn_ready()
	var hover: bool = ready and r.has_point(_mouse_ui)
	var t := float(_now()) / 1000.0
	var ph := 0.5 + 0.5 * sin(t * 2.2)          # 约 2.9 秒一个来回
	# 金晕只在**能按**的时候呼吸（常亮等于没有信息量）
	if ready:
		for i in 4:
			var g := r.grow(2.0 + float(i) * 5.0)
			var a := (0.20 - float(i) * 0.045) * (0.45 + 0.55 * ph)
			draw_rect(g, Color(1.0, 0.80, 0.30, maxf(a, 0.0)), true)
	UiTheme.draw_action(self, r, true, not ready, hover)
	# 左侧「推进」图标：两枚三角（字体里的 ▶ 不保证有字形 → 一律程序画）
	var icon_c := Vector2(r.position.x + 42.0, r.get_center().y)
	var icon_col := Color(1.0, 0.85, 0.45) if ready else Color(0.55, 0.55, 0.58)
	for k in 2:
		var ox := float(k) * 15.0
		draw_colored_polygon(PackedVector2Array([
				icon_c + Vector2(ox - 6.0, -13.0), icon_c + Vector2(ox + 7.0, 0.0),
				icon_c + Vector2(ox - 6.0, 13.0)]), icon_col)
	# 主文案 + 副文案
	var text_cx := r.position.x + r.size.x * 0.5 + 16.0
	_draw_string_center(_font_bold, UI_FS_HEADING, GameI18n.ui("battle", "BATTLE_END_TURN", "回合结束"),
			Vector2(text_cx, r.get_center().y),
			Color("fff2cf") if ready else Color("a8a8ac"), 2, Color(0, 0, 0, 0.55))



func _enemy_zone_rect() -> Rect2:
	return Rect2(794, 144, 338, 96)


func _enemy_effect_rect(i: int) -> Rect2:
	var z := _enemy_zone_rect()
	return Rect2(z.position + Vector2(12 + i * 104, 32), Vector2(76, 52))


func _enemy_effect_popup_rect() -> Rect2:
	return Rect2((WINDOW_W - EE_POP_W) / 2.0, (WINDOW_H - EE_POP_H) / 2.0,
			EE_POP_W, EE_POP_H)


func _maybe_open_enemy_effect_popup() -> void:
	## R197：开场巡场**完整播完**（_grid_intro_tick 走满 GRID_INTRO_DUR）后，
	## 若敌方带效果卡则弹窗展示。玩家点击打断巡场不算「播完」——效果明细
	## 仍可随时点右侧「敌方效果」区查看；回放不弹；每场至多一次。
	if _ee_popup:
		return
	# R710 出图：开场那份弹窗（768x540 居中）会盖住右栏效果区，拍「换卡」时按需掐掉。
	# 只影响 `--screenshot` 演示，实战里这段弹窗早在玩家打出第一阶段伤害前就收掉了。
	if "--nomepopup" in _demo_args:
		return
	if engine == null or engine.state.enemy_effects.is_empty():
		return
	_ee_popup = true
	_ee_popup_t0 = _now()
	queue_redraw()


static func ee_popup_left_sec(t0: int, now_ms: int) -> float:
	## 开场弹窗还剩多少秒（<= 0 = 该关了）。**纯函数**：headless 测试直接调它。
	return EE_POPUP_SEC - float(now_ms - t0) / 1000.0


func ee_popup_expired() -> bool:
	## 该不该自动收起 —— `_process` 每帧问一次（唯一判据口）。
	return _ee_popup and ee_popup_left_sec(_ee_popup_t0, _now()) <= 0.0


func _draw_void_portal_fallback(r: Rect2) -> void:
	## 缺图回退：深紫黑底 + 紫色洞口环 + 纯黑内圆（与素材同一形态，不空白不报错）。
	draw_rect(r, Color(0.055, 0.045, 0.085), true)
	var c := r.get_center()
	draw_circle(c, 236.0, Color(0.0, 0.0, 0.0))
	draw_arc(c, 240.0, 0.0, TAU, 72, Color(0.62, 0.36, 0.88), 5.0)
	draw_arc(c, 248.0, 0.0, TAU, 72, Color(0.30, 0.55, 0.78), 2.0)


static func ee_popup_layout(font: Font, items: Array, max_w: float,
		avail_h: float) -> Dictionary:
	## R718：敌方效果弹窗的**排版唯一口**（纯函数，headless 测试直接喂）。
	## 旧版正文行高**写死 17px**（字号 18）—— 两行的短文案看不出问题，
	## 换上三阶段说明（9202 约 150 字 → 7 行）后行与行直接叠成一团，末行还被
	## 「继续」按钮压住（出图实测）。
	## 口径：**行高恒 = 字号 × 1.32**，字号从 18 逐档降到 12，取第一个放得下的；
	## 降到 12 仍放不下就原样返回（`fits = false`），由调用方画「查看全部」的退路。
	## `items` = `[{name, desc}]`；返回 `{fs, name_sz, line_h, rows, fits}`。
	var sizes := [18, 17, 16, 15, 14, 13, 12]
	for idx in sizes.size():
		var cand: int = int(sizes[idx])
		var lh := float(cand) * 1.32
		var name_sz: int = cand + 4
		var need := 0.0
		var rows: Array = []
		for it: Dictionary in items:
			var lines: Array = TextWrap.wrap_plain(font, str(it.get("desc", "")), max_w, cand)
			rows.append({"name": str(it.get("name", "")), "lines": lines})
			need += float(name_sz) * 1.32 + float(lines.size()) * lh + 12.0
		if need <= avail_h or idx == sizes.size() - 1:
			return {"fs": cand, "name_sz": name_sz, "line_h": lh,
					"rows": rows, "fits": need <= avail_h}
	return {"fs": 12, "name_sz": 16, "line_h": 15.84, "rows": [], "fits": false}


func _draw_enemy_effect_popup() -> void:
	## R197：虚空洞口底 + 中心纯黑区白色文字。素材与弹窗 1:1（不缩放），
	## 纯黑圆盘圆心 = 弹窗中心；文字全部画在该圆盘内，白字黑底对比拉满。
	## R718：排版改成「字号自适应 + 行高跟随」——见 `ee_popup_layout()`。
	var r := _enemy_effect_popup_rect()
	var c := r.get_center()
	var tex := UiAssets.void_portal()
	if tex != null:
		draw_texture_rect(tex, r, false)
	else:
		_draw_void_portal_fallback(r)
	var merged := _merged_effects(engine.state.enemy_effects)
	var max_w := EE_TEXT_HW * 2.0 - 28.0
	# R718：标题走界面译文 —— 旧版硬编码中文，en / ja / es 下弹窗顶上挂着四个汉字。
	_draw_string_center(_font_bold, UI_FS_SUBHEAD,
			GameI18n.ui("battle", "BATTLE_ENEMY_EFFECTS_TITLE", "敌方效果"),
			c + Vector2(0.0, -EE_TEXT_HH + 26.0), Color.WHITE, -1)
	var top := c.y - EE_TEXT_HH + 62.0
	# R718：下边界**让开「继续」按钮**（按钮顶边在 `c.y + EE_TEXT_HH - 37`）。
	# 旧值 -30 正好压在按钮身上，文案一长末行就被盖掉（出图实测末句只剩半截）。
	var bottom := c.y + EE_TEXT_HH - 44.0
	var items: Array = []
	for m in merged:
		# R718：卡名也要走译文（`card_name` 是卡库原文）—— 否则正文是外语、名字是中文。
		var mc: CardData = m["card"]
		var nm: String = GameI18n.card_name(mc.id, mc.card_name)
		if int(m["count"]) > 1:
			nm += " ×%d" % int(m["count"])
		items.append({"name": nm,
				"desc": CardText.naturalize_detail(m["card"]).replace("\n", " ").strip_edges()})
	var lay := ee_popup_layout(_font, items, max_w, bottom - top)
	var lfs := int(lay["fs"])
	var lh := float(lay["line_h"])
	var name_lh := float(lay["name_sz"]) * 1.32
	var y := top
	var cut := false
	for row: Dictionary in (lay["rows"] as Array):
		if y > bottom - lh:
			cut = true
			break
		_draw_string_center(_font_bold, int(lay["name_sz"]), str(row["name"]),
				Vector2(c.x, y), Color.WHITE, -1)
		y += name_lh
		for ln: String in (row["lines"] as Array):
			if y > bottom - lh * 0.6:
				cut = true
				break
			_draw_string_center(_font, lfs, ln, Vector2(c.x, y), Color(0.93, 0.93, 0.97), -1)
			y += lh
		if cut:
			break
		y += 12.0
	if cut:
		# 退路：宁可少画几行也不许叠字 —— 全文在右栏「敌方效果」区点开可看。
		_draw_string_center(_font, UI_FS_CAPTION,
				"……共 %d 张，点右侧「敌方效果」区查看全部" % merged.size(),
				Vector2(c.x, bottom), Color(0.72, 0.72, 0.78), -1)
	var left := maxi(0, int(ceil(ee_popup_left_sec(_ee_popup_t0, _now()))))
	# R353：「继续」画成按钮 —— 可交互性靠 UI 表达，不写「点击任意处继续」。
	var ee_btn := Rect2(c.x - 70.0, c.y + EE_TEXT_HH - 37.0, 140.0, 30.0)
	draw_rect(ee_btn, Color(0.30, 0.40, 0.26, 0.95), true)
	draw_rect(ee_btn, Color("c8f0a0"), false, 1.5)
	# R718：按钮文案也走译文（原来 en / ja / es 下这里是四个汉字 + 「秒」）
	_draw_string_center(_font_bold, UI_FS_CAPTION,
			GameI18n.ui("battle", "BATTLE_EE_CONTINUE", "继续（%d 秒）") % left,
			ee_btn.get_center() + Vector2(0, 1), Color("0e2010"), -1)


func _draw_enemy_effects() -> void:
	## 右栏：敌方效果区（红色调，开局启用的效果卡正面朝上持续生效）。
	var state := engine.state
	var z := _enemy_zone_rect()
	BattleHudMaterial.draw(self, z)
	_draw_string_center(_font_bold, UI_FS_MICRO, GameI18n.ui("battle", "BATTLE_ENEMY_EFFECTS", "敌方效果 %d") % state.enemy_effects.size(),
			Vector2(z.position.x + z.size.x / 2, z.position.y + 22.0), Color("7a3a3a"), -1)
	# 同名合并显示（左下角 ×N 角标）
	var merged_e := _merged_effects(state.enemy_effects)
	var n_ee := merged_e.size()
	# R710：换卡演出期间**把新卡从槽位藏掉**（藏到落位那一刻，位置交给动画里的飞行卡）。
	# 不藏的话旧卡还在熄灭、新卡已经好端端插在槽里，「替换」就读不出来。
	var hide_ee := _ee_swap_hide_id()
	if n_ee == 1 and (merged_e[0]["card"] as CardData).id != hide_ee:
		# R718：同上，右栏这张卡名也走译文（原来一律印中文原文）。
		var e0: CardData = merged_e[0]["card"]
		_draw_string_nw(_font_bold, 17, GameI18n.card_name(e0.id, e0.card_name),
				z.position + Vector2(108, 63), UiTheme.PAGE_INK, -1)
	var cap_e := _enemy_effect_zone_max_slots()
	if n_ee <= cap_e:
		for i in n_ee:
			var m: Dictionary = merged_e[i]
			if (m["card"] as CardData).id == hide_ee:
				continue
			_draw_effect_thumbnail(m["card"], _enemy_effect_rect(i), m["count"])
	else:
		for i in cap_e - 1:
			var m2: Dictionary = merged_e[i]
			if (m2["card"] as CardData).id == hide_ee:
				continue
			_draw_effect_thumbnail(m2["card"], _enemy_effect_rect(i), m2["count"])
		_draw_more_tile(_enemy_effect_rect(cap_e - 1), "+%d" % (n_ee - (cap_e - 1)),
				"")
	_draw_relic_bar()
	_draw_ee_swap()   # R710：换卡演出压在效果区之上（旧卡上飘 / 新卡飞入 / 落位环）


static func ee_swap_stage(sw: Dictionary, now_ms: int) -> String:
	## R710：效果区换卡演出当前走到哪一段 —— `wait` / `out` / `gap` / `in` / `land` / `done`。
	## **纯函数**（不读 `_now()`）：headless 测试直接喂时间点验段落切分。
	## 段长全从字典里取（`t_out` / `gap` / `t_in` / `land`），所以测试能自己造一份快进表。
	var t_out := int(sw.get("t_out", EE_SWAP_OUT_MS))
	var gap := int(sw.get("gap", EE_SWAP_GAP_MS))
	var t_in := int(sw.get("t_in", EE_SWAP_IN_MS))
	var land := int(sw.get("land", EE_SWAP_LAND_MS))
	var d := now_ms - int(sw.get("start", 0))
	if d < 0:
		return "wait"
	if d < t_out:
		return "out"
	if d < t_out + gap:
		return "gap"
	if d < t_out + gap + t_in:
		return "in"
	if d < t_out + gap + t_in + land:
		return "land"
	return "done"


func _ee_swap_hide_id() -> int:
	## R710：此刻该从槽位藏掉的那张卡 id（-1 = 不藏）。
	## 藏到**落位那一帧**为止：落位环开始的同时交还正常绘制，飞行卡正好落在同一格，
	## 两张叠不出双层边框（`_draw_ee_swap` 的 land 段因此只画环、不画卡）。
	if _ee_swap.is_empty():
		return -1
	var st := ee_swap_stage(_ee_swap, _now())
	if st == "out" or st == "gap" or st == "in":
		return int(_ee_swap.get("new_id", -1))
	return -1


func _ee_swap_slot() -> int:
	## R710：新卡在「同名合并后」列表里的槽位（动画落点）。
	## 启示者只挂 1 张阶段效果 → 正常就是 0 号；关卡若另挂了别的敌方效果，新卡 append
	## 在末尾，这里也能落到它真正的格子上。找不到（被别的效果挤掉）→ 0。
	var want := int(_ee_swap.get("new_id", 0))
	if engine == null:
		return 0
	var merged := _merged_effects(engine.state.enemy_effects)
	for i in merged.size():
		if int((merged[i]["card"] as CardData).id) == want:
			return i
	return 0


func _ee_swap_from() -> Vector2:
	## R710：飞行起点 = 启示者卡面中心，但**必须夹进棋盘可视窗**。
	## 开局 `_grid_scroll` 落在最底（我方视角），启示者站在第 0 行时它的卡面在窗上沿之外，
	## 不夹的话新卡等于「从屏幕外飞进来」—— 读成凭空出现，「从它身上分离」的意思就丢了。
	## 夹的目标是**可视窗**（GRID_X/Y/W/H），不是棋盘内容坐标：向上滚过才知道上面还有多高。
	var p: Vector2 = _ee_swap.get("from", Vector2.ZERO)
	p += _scroll_dy(float(_ee_swap.get("sc", _grid_scroll)))
	p.x = clampf(p.x, GRID_X + 44.0, GRID_X + GRID_W - 44.0)
	p.y = clampf(p.y, GRID_Y + 52.0, GRID_Y + GRID_H - 40.0)
	return p


func _draw_ee_swap() -> void:
	## R710：转阶段的**效果区换卡**演出（店长口径「效果更新不明显」）。
	## 四段：① 旧卡上飘 / 缩小 / 灰化淡出 → ② 空槽一瞬 → ③ 新卡从启示者卡面飞进槽位
	## → ④ 落位外扩环（状态条那句「敌方效果更新：X」由 `_process` 在同段点名）。
	## ⚠️ 旧卡/新卡都走 `repo` 现取 CardData：旧卡此时已经**不在** `enemy_effects` 里了，
	##    想从场上数据找它是找不到的 —— 引擎把它 id 传过来了（`from_effect_id`）。
	var n := _now()
	if _ee_swap.is_empty() or repo == null:
		return
	var stage := ee_swap_stage(_ee_swap, n)
	if stage == "wait" or stage == "done":
		return
	var st := int(_ee_swap.get("start", 0))
	var t_out := int(_ee_swap.get("t_out", EE_SWAP_OUT_MS))
	var gap := int(_ee_swap.get("gap", EE_SWAP_GAP_MS))
	var t_in := int(_ee_swap.get("t_in", EE_SWAP_IN_MS))
	var land := int(_ee_swap.get("land", EE_SWAP_LAND_MS))
	var rect := _enemy_effect_rect(_ee_swap_slot())
	var base := rect.position + Vector2(22, 26)   # 缩略图框（pos + (0,4)，44x44）的中心
	var col: Color = _ee_swap.get("col", Color("b06be0"))
	if stage == "out":
		# ① 旧卡离场：向上飘 20px + 缩到 0.62 + 灰化，末尾淡出。灰调是「失效」的读法，
		#    和落位那道彩色环正好一冷一热。
		var oc: CardData = repo.get_card(int(_ee_swap.get("old_id", 0)))
		var t1 := clampf(float(n - st) / float(maxi(1, t_out)), 0.0, 1.0)
		if oc != null:
			_draw_ee_tile(oc, base + Vector2(0.0, -20.0 * t1), lerpf(1.0, 0.62, t1),
					Color(0.62, 0.60, 0.64), 1.0 - t1)
	elif stage == "in":
		# ③ 新卡飞入：启示者卡面中心 → 槽位（三次缓出），带 3 枚渐隐残影 + 一条尾光。
		var from := _ee_swap_from()
		var t2 := clampf(float(n - st - t_out - gap) / float(maxi(1, t_in)), 0.0, 1.0)
		var e := 1.0 - pow(1.0 - t2, 3.0)
		var nc: CardData = repo.get_card(int(_ee_swap.get("new_id", 0)))
		if nc != null:
			# 尾光两层（阶段色 + 暖白）：单层细线在亮背景（木桥 / 水面）上几乎看不见，
			# 而「新卡是从它身上分离出来的」这条读感全靠这一笔。
			var tail := from.lerp(base, e)
			draw_line(from, tail, Color(col.r, col.g, col.b, 0.62 * e), 5.5)
			draw_line(from, tail, Color(1.0, 0.97, 0.86, 0.40 * e), 2.2)
			for k in range(3, 0, -1):
				var te := clampf(e - 0.12 * float(k), 0.0, 1.0)
				_draw_ee_tile(nc, from.lerp(base, te), lerpf(1.32, 1.0, te),
						Color.WHITE, 0.30 * e * (1.0 - 0.22 * float(k - 1)))
			_draw_ee_tile(nc, from.lerp(base, e), lerpf(1.32, 1.0, e),
					Color.WHITE, clampf(0.35 + 0.65 * e, 0.0, 1.0))
	elif stage == "land":
		# ④ 落位：两圈外扩环（阶段色 + 暖白）。此时新卡已交还正常绘制，这里只加光。
		var t3 := clampf(float(n - st - t_out - gap - t_in) / float(maxi(1, land)), 0.0, 1.0)
		var a := 1.0 - t3
		var f := Rect2(base - Vector2(22, 22), Vector2(44, 44))
		var grow := lerpf(1.0, 13.0, t3)
		draw_rect(f.grow(grow), Color(col.r, col.g, col.b, 0.95 * pow(a, 0.55)), false, 3.4)
		draw_rect(f.grow(grow * 0.45), Color(1.0, 0.96, 0.78, pow(a, 0.7)), false, 2.0)


func _draw_ee_tile(card: CardData, ctr: Vector2, s: float, tint: Color, a: float) -> void:
	## R710：效果区缩略图的**可缩放 / 可染色 / 可半透明**版本 —— 只服务换卡演出。
	## `_draw_effect_thumbnail` 走固定 44x44 正常绘制（悬停命中、张数角标都绑在它上面），
	## 那里一个像素都不动，动画另开一份。
	## `tint` 乘进底框与卡图：旧卡离场喂灰调、新卡飞入喂白（保持原色）。
	if card == null or a <= 0.01:
		return
	var w := 44.0 * s
	var frame := Rect2(ctr - Vector2(w, w) * 0.5, Vector2(w, w))
	var bg := Color("e8dfc9")
	var bd := Color("68755c")
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(bg.r * tint.r, bg.g * tint.g, bg.b * tint.b, a)
	sb.border_color = Color(bd.r * tint.r, bd.g * tint.g, bd.b * tint.b, a)
	sb.set_border_width_all(maxi(1, int(round(4.0 * s))))
	sb.set_corner_radius_all(maxi(2, int(round(5.0 * s))))
	draw_style_box(sb, frame)
	var picture := frame.grow(-5.0 * s)
	var art := CardFace.art_for(card.pic_id())
	if art != null:
		var ts := art.get_size()
		var side := minf(ts.x, ts.y)
		draw_texture_rect_region(art, picture,
				Rect2((ts - Vector2.ONE * side) / 2.0, Vector2.ONE * side),
				Color(tint.r, tint.g, tint.b, a))
	else:
		_draw_string_center(_font_bold, maxi(8, int(12.0 * s)), card.card_name.substr(0, 2),
				picture.get_center(), Color(0.32, 0.39, 0.30, a), -1)


func _enemy_effect_zone_max_slots() -> int:
	return 3


func _relic_zone_rect() -> Rect2:
	## 容量契约 —— 固定装得下 12 格 44x44 图标
	## （test_smoke 的「第 12 个徽章不越界」锁的就是这条，不跟着件数缩）。
	## 视觉上不留空白：_draw_relic_bar() 另算 draw_z，只把底板画到实际行数。
	return Rect2(794, 348, 338, 232)


func _relic_layout_count() -> int:
	## 绘制 / 悬停 / 命中判定的唯一取数口：含溢出时末位那张「+N」摘要格。
	return clampi(_relic_bar_ids().size(), 1, _relic_max_slots())


func _relic_rect(i: int) -> Rect2:
	## R577d：格位按当前件数排 —— 一行最多 6 个，放不下才换行，
	## 换行后把总数按行平均分配（每行差 <= 1），间距随每行个数收紧。
	## i 超出当前件数时按「至少装得下 i+1 个」取布局，容量判据仍落在区域内。
	var want := clampi(maxi(_relic_layout_count(), i + 1), 1, _relic_max_slots())
	var counts := RelicBarLayout.row_counts(want, _relic_max_slots())
	return RelicBarLayout.rect_for(i, _relic_zone_rect(), counts)


func _relic_bar_ids() -> Array:
	## R367：道具栏显示的是**本局全部道具**（含已经用尽、画灰的那些）。
	## 引擎效果那一份是 `engine.self_relics` = `RunState.active_relics()`（排除灰掉的）——
	## 两者**不能混用**：显示要全，生效要有效。
	# 真实战斗 / 出图演示都可能直接铺 `RunState.relics`；两者都空才回退到引擎那份
	# （单关演示只设了 `engine.self_relics` 的情况）。
	if not RunState.relics.is_empty():
		return RunState.relics
	return engine.self_relics


func _relic_max_slots() -> int:
	return 12


func _relic_bar_overflowed() -> bool:
	## 道具栏装不下全部道具（会出现「+N」摘要）—— 点开浏览面板的**唯一**判定口。
	## 装得下时悬浮已能看全，不给点击入口（用户要求）。
	return _relic_bar_ids().size() > _relic_max_slots()


func _relic_bar_lit() -> bool:
	## R314：道具栏里**有没有亮着的图标**（有 → 需要逐帧呼吸重绘，见 `_process`）。
	## R577e：改成遍历绘制用的那份 ids（`_relic_bar_ids()`），与格位 / 图标同源，
	## 避免 RunState.relics 与 engine.self_relics 不一致时「画亮了却不呼吸」。
	var ids := _relic_bar_ids()
	for i in ids.size():
		if _relic_icon_lit(i):
			return true
	return false


func _relic_icon_lit(i: int) -> bool:
	## R577e 界面分发唯一口：这一格该不该亮。判据全在 `GameEngine.relic_highlight()`，
	## 界面只补一条「已耗尽（画灰）的不亮」。
	if engine == null:
		return false
	var ids := _relic_bar_ids()
	if i < 0 or i >= ids.size():
		return false
	if RunState.is_relic_spent(int(ids[i])):
		return false
	return engine.relic_highlight(int(ids[i]))


func _relic_lit_phase() -> float:
	## R577f：唯一动态层（暖黄转动弧）的主时钟相位 0..1，周期 2.4s。
	## 柔光 / 硬环 / 图标爆白三层都删了，只剩这一层在转，别再引入第二套节奏。
	return RelicFx.sweep_phase(float(_now()))


func _relic_sweep_angle(i: int) -> float:
	## R577f：转动弧起始角（度），每格按格位错相；test_smoke 直接调它验。
	return RelicFx.sweep_angle(float(_now()), i)


func _draw_relic_sweep(rect: Rect2, i: int) -> void:
	## R577f：**唯一动态层** —— 9 段短弧拼出 99° 渐隐拖尾，绕图标缓慢转动。
	## 没有完整硬环、没有中心亮斑、没有第二层柔光（店长口径：单层）。
	var cc := rect.get_center()
	var rad := rect.size.x * 0.5 + 9.0
	var a0 := _relic_sweep_angle(i)
	for j in RelicFx.SWEEP_SEGMENTS:
		var ang0 := deg_to_rad(a0 - (float(j) + 1.0) * RelicFx.SWEEP_SEG_DEG)
		var ang1 := deg_to_rad(a0 - float(j) * RelicFx.SWEEP_SEG_DEG)
		draw_arc(cc, rad, ang0, ang1, 5, RelicFx.sweep_color(j), RelicFx.SWEEP_WIDTH, true)


func _relic_icon_modulate(i: int) -> Color:
	## R577f：图标本体的着色 —— 亮着的只做极轻冷调（分量 <= 1，LDR 不爆白），
	## 灰掉的压灰，其余原色。高亮交给「蓝色边缘光 + 暖黄转动弧」两层。
	## 这是界面分发口（test_smoke 直接调它验，不靠截图猜）。
	var ids := _relic_bar_ids()
	if i < 0 or i >= ids.size():
		return Color.WHITE
	if RunState.is_relic_spent(int(ids[i])):
		return Color(0.52, 0.52, 0.55, 0.85)
	if _relic_icon_lit(i):
		return RelicFx.ICON_LIT
	return Color.WHITE


func _draw_relic_bar() -> void:
	## 右栏道具栏：本局获得的道具（来源色块 = 初始白 / 奖励黄 / 事件紫）。
	var ids := _relic_bar_ids()
	var z := _relic_zone_rect()
	# 底板只画到当前实际行数，避免只拿 3 件道具时留出一大块空白。
	# 输入命中 / 容量契约仍用 z（固定 12 格），两者分开，不互相牵连。
	var draw_rows := RelicBarLayout.row_counts(mini(ids.size(), _relic_max_slots()), _relic_max_slots()).size()
	var draw_z := Rect2(z.position, Vector2(z.size.x, 40.0 + draw_rows * RelicBarLayout.ROW_STEP))
	BattleHudMaterial.draw(self, draw_z)
	_draw_string_center(_font_bold, 14, GameI18n.ui("battle", "BATTLE_RELICS", "道具 %d") % ids.size(),
			Vector2(draw_z.position.x + draw_z.size.x / 2, draw_z.position.y + 16.0), Color("7a6230"), -1)
	var repo := RelicRepo.load_json()
	var n_rel := ids.size()
	var cap_r := _relic_max_slots()
	var shown_r := n_rel if n_rel <= cap_r else cap_r - 1
	for i in shown_r:
		var rel := repo.get_relic(ids[i])
		if rel == null:
			continue
		var rect := _relic_rect(i)
		# R367：已经用尽的（盆碎 / 绳用掉）**留在栏里画灰** —— 记录统计看得出，
		# 玩家也不会以为「我明明拿过，怎么不见了」。
		var rspent := RunState.is_relic_spent(int(ids[i]))
		var scol := Color("8a8f98") if rspent else rel.badge_color()
		# R577c（店长口径）：去掉每件道具的横条底 / 边框 / 来源色块，图标本身就是格子。
		# R577f：高亮 = 蓝色边缘光（恒定、贴轮廓）+ 唯一动态层暖黄转动弧。
		# 中心亮斑柔光 / 完整硬环 / 图标爆白三层全删（店长：单层 + 蓝边，不需要加深）。
		var lit577f := _relic_icon_lit(i)
		# R577b 的唯一取图口不变；缺图才回退到 R309 那套文字（导出包照常可玩）。
		var tex := UiAssets.relic_icon(int(ids[i]))
		if tex == null:
			draw_rect(rect, Color("d9d7cf") if rspent else scol.lerp(Color.WHITE, 0.62), true)
			# R309：**不描边**（outline = -1）—— 8~10 号字上 2px 描边会把笔画糊掉，
			# 「雕像（3）」这种带括号的名字尤其看不清。
			# R343：传奇道具名走**暗金**（底是来源色向白混 62% 的浅实色 → 亮金会糊），
			# 普通道具仍是原来的深棕。判据在 `RelicData.name_color()`，这里不写特例。
			var label := RunState.relic_display_name(ids[i], engine.state.self_card_plays)
			var label_size := 13
			while label_size > 9 and _font_bold.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size).x > rect.size.x - 18:
				label_size -= 1
			_draw_string_center(_font_bold, label_size,
					label,
					Vector2(rect.position.x + 12.0 + (rect.size.x - 12.0) / 2,
							rect.position.y + rect.size.y * 0.5 + 4.0),
					Color("9a9488") if rspent else rel.name_color(Color("4a3c14")), -1)
		else:
			draw_texture_rect(tex, rect, false, _relic_icon_modulate(i))
			# R577f：蓝色边缘光贴图标 alpha 轮廓，画在本体之后；缺 rim 时只画弧。
			var rim577f := UiAssets.relic_rim(int(ids[i]))
			if lit577f and rim577f != null:
				draw_texture_rect(rim577f, rect, false, Color.WHITE)
		# R577f：唯一动态层 —— 暖黄渐隐拖尾弧，画在蓝边之后，每格错相 22°。
		if lit577f:
			_draw_relic_sweep(rect, i)
		# R809：计数角标 —— 图标模式下不画名字，「还剩几次 / 还差几回合」得有地方露脸。
		_draw_relic_badge(rect, int(ids[i]))
	# 道具太多装不下 → 末位换成「+N 点击查看全部」摘要行（点道具栏打开浏览面板）
	if n_rel > shown_r:
		_draw_more_tile(_relic_rect(shown_r), "+%d" % (n_rel - shown_r), "")
	# 鸭之低语：本回合随机得到的强化，常驻显示在道具栏下方
	if engine.self_relics.has(6010):
		_draw_string_box_nw(_font_bold, UI_FS_CAPTION,
				"鸭之低语：%s" % (_whisper_txt if _whisper_txt != "" else "…"),
				Vector2(draw_z.position.x + 6.0, draw_z.position.y + draw_z.size.y + 20.0), Color("d9a8ff"))


func _draw_relic_badge(rect: Rect2, id: int) -> void:
	## R809：道具图标右下角的计数角标（lucky 7 剩余回合 / 火柴剩余刷新 / 洞窟绳 1 次 /
	## 雕像与不锈钢盆的余量）。数值唯一口 = `RunState.relic_badge_text()` ——
	## 界面不另算一遍，免得「角标写 3、悬停说 4」变成两套账。
	## 样式跟着 UI 的暖金描边走：深底 + 1px 金边 + 浅米字，压在弧与蓝边之上。
	# R832：缺陷时钟的计数在**引擎**里（本场已打出张数）—— 这里把引擎值递进去，
	# 界面不自己拿 `_clock_plays` 反算。其余道具不读这个参数，照旧只认 RunState。
	var txt := RunState.relic_badge_text(id, engine.defect_clock_left())
	if txt == "":
		return
	var fs := 12
	var tw := _font_bold.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var bw := maxf(14.0, tw + 6.0)
	var bh := 14.0
	# 贴图标右下角、往外探 1px：完全内缩时角标会被读成「图标缺了一角」。
	var br := Rect2(rect.position.x + rect.size.x - bw + 1.0,
			rect.position.y + rect.size.y - bh + 1.0, bw, bh)
	draw_rect(br.grow(1.0), Color(0.06, 0.05, 0.04, 0.55), true)   # 外描边：深色图标上也要立得住
	draw_rect(br, Color(0.11, 0.10, 0.08, 0.94), true)
	draw_rect(br, Color(0.96, 0.84, 0.48, 1.0), false, 1.0)
	# ⚠️ `_draw_string_center` 内部已经加了 `px * 0.36` 的基线补偿 ——
	#   这里传**视觉中心**（框中心），别再加一次偏移，否则数字会贴底被切。
	_draw_string_center(_font_bold, fs, txt,
			Vector2(br.position.x + bw * 0.5, br.position.y + bh * 0.5),
			Color(1.0, 0.96, 0.82), -1)


## R117：这里原本是 `_draw_opponent_hand()`（顶部一排**卡背** + 「（对手手牌区）」占位字）。
## 用户口径「敌人手牌实际不需要」→ 整段显示删掉，腾出的纵向空间全部给战场。
## ⚠️ 删的只是**显示**：`engine.state.opp_hand_count` 仍是敌方 AI 的施法依据
## （remote_spell 先扣它再结算），引擎侧一行都没动。
func _draw_cost_zone() -> void:
	## 左栏：顶部费用面板 + 下方效果区（效果卡正面朝上，持续生效）。
	var state := engine.state
	var mid_x := COST_X + (TAP_W + 12) / 2
	var bottom := GRID_Y + GRID_H
	var epanel := Rect2(COST_X, COST_Y, TAP_W + 12, ENERGY_H)
	preload("res://scripts/battle_energy_hud.gd").draw(self, _font_bold,
			_roll("energy", state.energy), engine.max_energy(), epanel,
			engine.charge_count(GameEngine.SIDE_SELF))
	# 效果区
	var zone := Rect2(COST_X, COST_Y + ENERGY_H, TAP_W + 12, bottom - COST_Y - ENERGY_H)
	BattleHudMaterial.draw(self, Rect2(zone.position, Vector2(zone.size.x, minf(zone.size.y, 46 + 58 * maxi(1, _merged_effects(state.effects).size())))))
	var effects_text := GameI18n.ui("battle", "BATTLE_EFFECTS", "效果区 %d") % state.effects.size()
	var effects_fs := UI_FS_MICRO
	while effects_fs > 9 and _font_bold.get_string_size(effects_text, HORIZONTAL_ALIGNMENT_LEFT, -1, effects_fs).x > TAP_W + 4:
		effects_fs -= 1
	_draw_string_center(_font_bold, effects_fs, effects_text,
			Vector2(mid_x, COST_Y + ENERGY_H + 22.0), Color("4a6a4a"), -1)
	# 效果卡：同名合并显示（左下角 ×N 角标），栏高固定、最多画满可见槽位；
	# 装不下的用一张「+N」摘要卡兜底（点区域看全部）
	var merged := _merged_effects(state.effects)
	var n_eff := merged.size()
	var cap := _effect_zone_max_slots()
	if n_eff <= cap:
		for i in n_eff:
			var m: Dictionary = merged[i]
			_draw_effect_thumbnail(m["card"], _effect_rect(i), m["count"], true)
	else:
		for i in cap - 1:
			var m2: Dictionary = merged[i]
			_draw_effect_thumbnail(m2["card"], _effect_rect(i), m2["count"], true)
		_draw_more_tile(_effect_rect(cap - 1), "+%d" % (n_eff - (cap - 1)), "")


func _merged_effects(cards: Array) -> Array:
	## 同名效果卡合并显示：[{card, count}]（按首次出现顺序；card 为该名第一张，作代表）。
	var order: Array = []
	var by_name := {}
	for c: CardData in cards:
		if not by_name.has(c.card_name):
			var e := {"card": c, "count": 0}
			by_name[c.card_name] = e
			order.append(e)
		by_name[c.card_name]["count"] += 1
	return order


func _draw_count_badge(rect: Rect2, count: int) -> void:
	## 同名合并的张数角标（「×N」）：只有合并了 2 张以上才画。
	## ⚠️ R114 起改画在**右上角** —— 卡片底部现在是数值徽章的地盘
	## （左下力/程、右下生/速），原来在左下会被「力」徽章整个盖住。
	if count < 2:
		return
	# R393：字号 10 → 13，底板同步放大（还是 16 高的框会把字顶出去）
	var bw := 32.0
	var badge := Rect2(rect.end.x - bw - 2.0,
			rect.position.y + 2.0, bw, 21.0)
	draw_rect(badge, Color(0.15, 0.18, 0.15, 0.88), true)
	draw_rect(badge, Color("a8d8a8"), false, 1.0)
	_draw_string_center(_font_bold, UI_FS_MICRO, "×%d" % count,
			Vector2(badge.position.x + bw / 2, badge.position.y + 15.5), Color("d8f0d8"), -1)


func _draw_counter_badge(c: CardData, rect: Rect2) -> void:
	## 效果卡的「剩余次数」角标（石肤 9066：己方 HP 还能把几次伤害变成 1）。
	## 没有计数概念的卡（engine.effect_counter < 0）不画。
	if engine == null or c == null:
		return
	var left := engine.effect_counter(c)
	if left < 0:
		return
	# R393：字号 10 → 13，底板同步放大，并整体下移到「×N」（21 高）之下
	var bw := 36.0
	## R114：同样让开底部数值条，堆在「×N」角标之下（两者可以同时出现）。
	var badge := Rect2(rect.end.x - bw - 2.0,
			rect.position.y + 25.0, bw, 21.0)
	draw_rect(badge, Color(0.15, 0.15, 0.18, 0.88), true)
	draw_rect(badge, Color("d8cfa8"), false, 1.0)
	_draw_string_center(_font_bold, UI_FS_MICRO, "剩 %d" % left,
			Vector2(badge.position.x + bw / 2, badge.position.y + 15.5), Color("f0e6c8"), -1)


func _effect_zone_max_slots() -> int:
	return maxi(1, int((_own_effect_zone_rect().size.y - 32) / 58))


func _draw_more_tile(rect: Rect2, label: String, sub: String) -> void:
	## 溢出摘要卡：某个区域装不下全部卡时，用这一张替代放不下的那些，
	## 标出还有多少张、并提示该区域可点开查看全部。
	var cx := rect.position.x + rect.size.x / 2
	draw_rect(rect, Color(0.96, 0.95, 0.88, 0.95), true)
	draw_rect(rect, Color("9a8f70"), false, 1.0)
	if rect.size.y >= 40.0:
		_draw_string_center(_font_bold, UI_FS_LABEL, label,
				Vector2(cx, rect.position.y + rect.size.y * (0.50 if sub == "" else 0.40)), Color("6a6040"), -1)
		if sub != "":
			_draw_string_center(_font, UI_FS_MICRO, sub,
					Vector2(cx, rect.position.y + rect.size.y * 0.72), Color("7a7050"), -1)
	else:
		_draw_string_center(_font_bold, UI_FS_MICRO, label if sub == "" else "%s %s" % [label, sub],
				Vector2(cx, rect.position.y + rect.size.y * 0.5 + 3.0), Color("6a6040"), -1)


func _effect_rect(i: int) -> Rect2:
	return Rect2(COST_X + 6, COST_Y + ENERGY_H + 32 + i * 58, 76, 52)


func _own_effect_zone_rect() -> Rect2:
	## 【R106】我方「效果区」的外框（左栏费用面板下方那一整块）。
	## 点它 = 打开浏览面板；把手里的一张**效果卡**拖到它上面松手 = 直接启用。
	## 两处共用这一个矩形 —— 免得点得到的范围和拖得到的范围对不上。
	return Rect2(COST_X, COST_Y + ENERGY_H, TAP_W + 12, GRID_H - ENERGY_H)


func _effect_drop_rect() -> Rect2:
	## R117：效果卡的「可用投放区」= **左半边整片**（信息栏 + 费用面板 + 效果区 + 棋盘）。
	## 此前只认效果区那 88px 宽的一小块（用户口径「拖拽使用的区域加大」）。
	## ⚠️ 为什么连**棋盘**也算：`_finish_drag` 里效果卡落到棋盘格上同样调 `use_effect()`
	##    （R106 起就是两条等效路径）。区域只画左栏、棋盘不画的话，玩家把卡拖到棋盘上时
	##    外框会显示「不在区域内」—— 而松手其实**会**生效，正是本次要消灭的那种
	##    「画的和做的不一致」。所以一次覆盖到棋盘右沿，让**外框 = 真判定域**。
	## 右栏（敌方效果区 / 道具栏 / 牌库 / 弃牌堆）不在内：松手会被拒。
	## ⚠️ 它**包含** `_own_effect_zone_rect()`（卡片真正待着的地方），所以两者不冲突：
	##    外框 = 可以松手的范围，内层高亮 = 它将会落在哪里。
	return Rect2(INFO_X, GRID_Y, (GRID_X + GRID_W) - INFO_X, GRID_H)


func _drag_footprint(pos: Vector2) -> Rect2:
	## 拖拽中那张卡在屏幕上的矩形。**吸附判定与绘制共用它**（`_draw_drag` 也调它），
	## 否则「看起来盖住了」和「算起来盖住了」会各算一份，迟早对不上。
	return Rect2(pos - Vector2(HAND_CARD_W, HAND_CARD_H) / 2.0,
			Vector2(HAND_CARD_W, HAND_CARD_H))


func _drop_cell(pos: Vector2, cells: Array) -> Variant:
	## R117 拖拽落点解析（**唯一口**：`_finish_drag` 与 `_draw_drag` 共用）。
	##   ① 光标所在格若就是合法格 → 直接命中；
	##   ② 否则**吸附**：取「拖拽卡牌所占矩形」覆盖到的合法格里、离光标最近的那个；
	##   ③ 都不沾边 → null（松手 = 取消）。
	## 这就是用户口径「技能牌的拖拽可用区域加大」：从「光标那一个点」放大到整张卡的 footprint
	## （手牌卡 98.6×119 ≈ 1.3×1.6 个格子）。
	if cells.is_empty():
		return null
	var direct: Variant = _cell_at(pos)
	if direct != null and cells.has(direct):
		return direct
	# R730：**光标已经离开棋盘可视窗**时一概不吸附。最典型的就是「把卡拖回手牌取消」——
	# 手牌卡 98.6×119 的 footprint 上沿会伸进棋盘最后一行，旧版于是把它吸到自己后排的
	# 单位上，玩家明明是松手放弃，技能却打在了自己人身上（用户实测）。
	# 现在 = 明确取消，光圈也不亮（`_drag_hit_cell` 与本函数同源，画的和做的一致）。
	if not _cell_in_view(pos):
		return null
	var sweep := _drag_footprint(pos)
	var best = null
	var best_d := INF
	for c: Vector2i in cells:
		if _cell_rect(c).intersects(sweep):
			var d: float = _cell_center(c).distance_squared_to(pos)
			if d < best_d:
				best_d = d
				best = c
	return best


func _drag_hit_cell() -> Variant:
	## 拖拽落点**实际会命中的那一格**（松手会取消则 null）。
	## ⚠️ 与 `_finish_drag` 必须同源：放置类**不吸附**（与那里一致，避免误放），
	## 技能类走 `_drop_cell`（按卡牌 footprint 吸附）。
	var cells: Array = _drag_place_cells if _drag_place else _drag_spell_cells
	if cells.is_empty():
		return null
	if _drag_place:
		var direct: Variant = _cell_at(_drag_pos)
		return direct if direct != null and cells.has(direct) else null
	return _drop_cell(_drag_pos, cells)


func _self_half_rect() -> Rect2:
	## 自己半场（下 3 行）格子的外接矩形 —— 效果卡的「松手即启用」区域（R484）。
	## 与 `_own_place_cells` 不同：这里只管**区域框**，不涉及单位落点。
	var cells: Array[Vector2i] = []
	for x in range(FieldState.OPPONENT_ROWS, FieldState.BOARD_ROWS):
		for y in FieldState.BOARD_COLS:
			cells.append(Vector2i(x, y))
	return _cells_bbox(cells)


func _cells_bbox(cells: Array) -> Rect2:
	## 一组格子的外接矩形（画「可释放区域」外框用）。空集合返回零矩形。
	if cells.is_empty():
		return Rect2()
	var r: Rect2 = _cell_rect(cells[0])
	for c: Vector2i in cells:
		r = r.merge(_cell_rect(c))
	return r


func _drag_zone_rect() -> Rect2:
	## 本次拖拽「松手即生效」的区域（R117 用户口径「标明拖拽后可以使用的区域」）。
	## 没在拖拽、或这一类拖拽没有区域概念时返回零矩形。
	if _drag_idx < 0 or engine == null or _drag_idx >= engine.state.hand.size():
		return Rect2()
	if _drag_to_effects:
		# R484：效果卡除了左栏效果区，**自己半场**也能松手启用 —— 敌方半场不算。
		# 原来这里直接返回左栏整条：屏幕上完全看不出「棋盘上哪儿能松手」，
		# 而松手判定又接受整盘（含敌方 HP 格）。现在两处同源。
		# 左栏那块绿框仍由 `_draw_drag` 单独画 —— 它兼「这张卡之后会落在哪」的说明。
		if engine.state.hand[_drag_idx].is_effect():
			return _self_half_rect()
		return _effect_drop_rect()
	if _drag_place:
		return _cells_bbox(_drag_place_cells)
	if not _drag_spell_cells.is_empty():
		return _cells_bbox(_drag_spell_cells)
	if _drag_anywhere:
		return Rect2(GRID_X, GRID_Y, GRID_W, GRID_H)
	return Rect2()


func _drag_zone_label() -> String:
	## 区域外框上的短标签（第一屏里玩家只需要知道「这里能不能松手」）。
	# R213：目标在手牌里的技能 —— 松手不结算、只弹选卡页，标签要说清（否则玩家会以为
	# 拖到棋盘就直接打出去了）。
	if _drag_idx >= 0 and engine != null and _drag_idx < engine.state.hand.size() \
			and _hand_target_pick_kind(engine.state.hand[_drag_idx]) != "":
		return "松手 → 弹出选卡页"
	if _drag_to_effects:
		return "可释放区域"
	if _drag_place:
		return "可放置区域"
	if not _drag_spell_cells.is_empty() or _drag_anywhere:
		return "可释放区域"
	return ""


static func _zone_rect(kind: String) -> Rect2:
	## R393：右列三块（卡组 / 弃牌 / 消耗）的矩形**唯一口**。
	## 尺寸从 CARD_W/CARD_H（手牌）换成了 ZONE_W/ZONE_H —— 凡是判定 / 起飞点 / 落点
	## 都要走这里，别在别处再写一遍 `Rect2(DECK_X, DECK_Y, ...)`：改大小的时候漏一处，
	## 就变成「看着在这儿、点不到」。
	match kind:
		"deck":
			return Rect2(DECK_X, DECK_Y, ZONE_W, ZONE_H)
		"discard":
			return Rect2(DISCARD_X, DISCARD_Y, ZONE_W, ZONE_H)
		_:
			return Rect2(VOID_X, VOID_Y, ZONE_W, ZONE_H)


func _draw_deck_and_discard() -> void:
	## R140：右列一竖三块 —— **消耗区**（最上）· **弃牌区**（中，位置不变）· **卡组**（最下）。
	## 用户口径：① 弃牌区只把「顶牌卡面」换成 图标 + 张数；② 卡组张数骑在卡背顶边上；
	##          ③ 消耗区（本局消失的卡）摆在弃牌区**正上方**。
	var state := engine.state
	# ---- 卡组（抽牌堆）：卡背 + 顶边张数徽章 ----
	var drect := _zone_rect("deck")
	if state.deck.is_empty():
		draw_rect(drect, Color(0, 0, 0, 0.28), true)
		draw_rect(drect, UiTheme.INK_300, false, 1.0)
	else:
		_draw_card_back(drect)
	_draw_zone_name(drect, GameI18n.ui("battle", "BATTLE_DRAW_PILE", "抽牌库"))
	_draw_zone_count(drect, state.deck.size())
	_draw_deck_pulse(drect)   # R696：落库金环画在卡背之上（纯外扩，不遮卡面）
	# ---- 弃牌区：图标 + 张数（不再显示卡面）----
	var crect := _zone_rect("discard")
	_draw_zone_icon(_discard_tex, crect, Color("a08a52"))
	_draw_zone_name(crect, GameI18n.ui("battle", "BATTLE_DISCARD_PILE", "弃牌"))
	_draw_zone_count(crect, state.discard.size())
	# ---- 消耗区：次元图标 + 本局消失张数 ----
	var vrect := _zone_rect("void")
	_draw_zone_icon(_void_tex, vrect, Color("b06ae0"))
	_draw_zone_name(vrect, GameI18n.ui("battle", "BATTLE_VOID", "消耗"))
	_draw_zone_count(vrect, state.void_count)


func _draw_zone_icon(tex: Texture2D, rect: Rect2, frame_col: Color) -> void:
	## R140：区域图标底板 —— 深色方块 + 主题色边 + 居中图标（无素材时退化成带边框的空方块）。
	var plate := rect.grow(-3.0)
	draw_rect(rect.grow(1.5), Color(0, 0, 0, 0.35), true)
	draw_rect(plate, Color(0.07, 0.06, 0.05, 0.74), true)
	draw_rect(plate, frame_col, false, 1.6)
	if tex != null:
		# 图标略微上移：给方块下沿的区域名压条让位
		var ic := Rect2(plate.get_center() + Vector2(0, -ZONE_NAME_H * 0.5)
				- Vector2(ZONE_ICON, ZONE_ICON) * 0.5, Vector2(ZONE_ICON, ZONE_ICON))
		draw_texture_rect(tex, ic, false)


func _draw_zone_name(rect: Rect2, label: String) -> void:
	## R140：区域名（小字）—— 压在方块**下沿**上，让「图标 + 数字」一眼知道是哪个区。
	var plate := rect.grow(-3.0)
	var strip := Rect2(plate.position.x, plate.end.y - ZONE_NAME_H, plate.size.x, ZONE_NAME_H)
	draw_rect(strip, Color(0.04, 0.035, 0.03, 0.82), true)
	var label_size := UiTheme.fit_font_size(_font_bold, label, strip.size.x - 4.0,
			ZONE_NAME_H, UI_FS_MICRO, 8)
	_draw_string_center(_font_bold, label_size, label,
			strip.get_center(), Color("e8dcc0"), -1)


func _draw_zone_count(rect: Rect2, count: int) -> void:
	## R140：区域张数徽章 —— **骑在方块顶边**上的小金牌（张数直接贴在区域上方）。
	## 卡组、弃牌区、消耗区三块共用这一个口，样式一致。
	var txt := str(count)
	var px := UI_FS_CAPTION
	var tw := _font_bold.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var bw := maxf(34.0, tw + 20.0)
	var bh := 24.0
	var r := Rect2(rect.position.x + rect.size.x * 0.5 - bw * 0.5,
			rect.position.y - bh * 0.6, bw, bh)
	draw_rect(r.grow(1.5), Color(0, 0, 0, 0.45), true)
	draw_rect(r, Color(0.12, 0.10, 0.07, 0.94), true)
	draw_rect(r, UiTheme.ACCENT_GOLD, false, 1.5)
	_draw_string_center(_font_bold, px, txt, r.get_center(), Color("f6e6bc"), -1)


func _draw_hand_base() -> void:
	## R154：手牌区垫一条**半透明羊皮纸**圆角条（清单 §2.4）—— 手牌直接浮在
	## 当层地图底图上时，森林/钢铁花纹会咬卡面下缘；垫一层暖纸色把扇形「托」住。
	## 程序画（素材 panel_paper 是 P2 待办，先用程序色），只铺在手牌活动范围内。
	if engine.state.hand.is_empty():
		return
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.93, 0.89, 0.78, 0.34)
	sb.border_color = Color(0.82, 0.72, 0.48, 0.42)
	sb.set_border_width_all(1)
	sb.corner_radius_top_left = 16
	sb.corner_radius_top_right = 16
	draw_style_box(sb, Rect2(HAND_BASE_X, HAND_BASE_Y, HAND_BASE_W, HAND_BASE_H))


func _hand_badge_rect() -> Rect2:
	## R786：手牌数徽标 —— 贴在**手牌底板左沿**外侧（底板跟着棋盘中轴走了，它也一起）。
	## 坐标全由常量算：以前写死 `Rect2(300, 628, 110, 42)`，手牌一挪就脱节。
	return Rect2(HAND_BASE_X - HAND_BADGE_GAP - HAND_BADGE_W, HAND_BADGE_Y,
			HAND_BADGE_W, HAND_BADGE_H)


func _plays_badge_rect() -> Rect2:
	## R786：暗影刺客的「本回合用卡数」徽标 —— 摆在手牌数徽标**左边**，同高同宽成一对。
	var hb := _hand_badge_rect()
	return Rect2(hb.position.x - PLAYS_BADGE_GAP - HAND_BADGE_W, HAND_BADGE_Y,
			HAND_BADGE_W, HAND_BADGE_H)


func _shows_plays_badge() -> bool:
	## 只给暗影刺客：终结 9086 的 4+X / 回转 9089 抽 X / 连环戏法 9093 / 疾风 9091 的 X
	## 读的都是 `state.self_card_plays`（本回合已用张数），以前玩家只能心里数。
	return RunState.player_class == PlayerClass.ROGUE


func _draw_hand() -> void:
	var n := engine.state.hand.size()
	var full: bool = engine.state.hand_full()
	var hand_badge := _hand_badge_rect()
	BattleHudMaterial.draw(self, hand_badge)
	_draw_string_center(_font_bold, 15, GameI18n.ui("battle", "BATTLE_HAND", "手牌 %d/%d") % [n, FieldState.HAND_LIMIT], hand_badge.get_center(), Color("9a493e") if full else Color("45654e"), -1)
	# R786：暗影刺客多一个「本回合用卡数」徽标，摆在手牌数徽标**左边**（同高同宽成一对）。
	# 计数读 `state.self_card_plays` —— 与终结 9086 的 X 是同一份数（`_note_card_played` 唯一口）。
	if _shows_plays_badge():
		var plays_badge := _plays_badge_rect()
		BattleHudMaterial.draw(self, plays_badge)
		_draw_string_center_fit(_font_bold, 15,
				GameI18n.ui("battle", "BATTLE_TURN_PLAYS", "本回合用卡 %d")
						% engine.state.self_card_plays,
				plays_badge.get_center(), HAND_BADGE_W - 12.0, Color("5b4276"))
	# 悬停的那张抬起来、并压在最上层（重叠时才看得清）；被选中的卡（点击 / 拖拽）
	# 也压到最上层，放大后才不会被相邻卡盖住（R416）。
	var order: Array[int] = []
	for i in n:
		if i == _hover_hand or _is_hand_selected(i):
			continue
		order.append(i)
	if _hover_hand >= 0 and _hover_hand < n:
		order.append(_hover_hand)
	for i in n:
		if _is_hand_selected(i) and i != _hover_hand:
			order.append(i)
	var ai_now := {}   # R887：本帧每格手牌的 id（帧末整体替换 `_ai_seen`，避免手牌左移后误判）
	for i in order:
		if _hand_fly_in_slot(i):
			continue  # R151 P0-1：这张还在从抽牌堆飞过来，由 _draw_hand_fly 画卡背
		var card := engine.state.hand[i]
		# R887 残像：同一格里那张卡「换了人」→ 记一次变形闪光（引擎已同步换好实例，这里只补演出）
		var ai_prev := int(_ai_seen.get(i, -1))
		if card.afterimage and ai_prev >= 0 and ai_prev != card.id:
			_ai_flash[i] = _now()
		ai_now[i] = card.id
		var sel: bool = selection != null and selection[0] == "hand" and selection[1] == i
		_draw_hand_card(i, card, sel, HAND_FAN_HOVER_LIFT if i == _hover_hand else 0.0)
	_ai_seen = ai_now


func _draw_hand_card(i: int, card: CardData, selected: bool, lift: float) -> void:
	## 按扇形角度画一张手牌：绕卡牌**底部中心**旋转。
	## lift 只是视觉抬手（不改 _hand_rect，所以命中判定不会因为抬手而抖）。
	## R872：整张手牌下沉 12px（卡底出窗）；lift 只负责轻微抬手。
	## 选中放大仍允许临时覆盖战场，命中判定继续跟随真实绘制几何。
	var r := _hand_rect(i)
	r.position.y -= lift
	# R151 P1-6/7：回合归属 —— 敌方回合手牌整体下沉 +6；我方回合上浮 −3（纯显示，不动命中）
	r.position.y += _hand_turn_dy
	# R151 P2-15：这张卡打出被拒 → 回弹抖动（±4px 衰减，150ms）
	if not _shake_card.is_empty() and int(_shake_card.idx) == i:
		var st := clampf(float(_now() - int(_shake_card.start)) / int(_shake_card.dur), 0.0, 1.0)
		if st < 1.0:
			r.position.x += sin(st * PI * 3.0) * 4.0 * (1.0 - st)
	var pivot := Vector2(r.position.x + HAND_CARD_W / 2, r.position.y + HAND_CARD_H)
	# R416：选中（点击 / 拖拽）的手牌整张放大 —— 绕卡底中心缩放，向上 / 两侧长出。
	# R724：命中判定**跟着放大 / 跟着抬手**（`_hand_hit_painted` → `_hand_hit_geom`）——
	# 以前这里「不挪命中矩形」，玩家点放大后的卡面上缘就会漏给棋盘（= 选中背后后排单位）。
	var scl := HAND_SELECT_SCALE if selected else 1.0
	draw_set_transform(pivot, _hand_angle(i), Vector2(scl, scl))
	# 「现在打出能吃到额外效果」→ 金色高亮框 + 顶部金星标（R65）。
	# 判定走 engine.hand_bonus_ready（唯一口），条件不满足就不画。
	var bonus := engine.hand_bonus_ready(card)
	# R783b：金环必须画在卡面**之前** —— 卡牌底部的力量 / 生命徽章圆心压在卡框下沿、
	# 一半探到卡外，画在之后再亮的环会横穿它们，把数字盖住（店长口径「框把数字挡住了」）。
	if bonus:
		_draw_hand_bonus_mark(Rect2(r.position - pivot, r.size))
	var fr := Rect2(r.position - pivot, r.size)
	_draw_card_face(card, fr, card.health, selected, false, engine.cost_of(card))
	# R887 残像：淡紫虚影（画在卡面之上、回合暗罩之下 —— 暗罩是「回合归属」，语义不同）
	if card.afterimage:
		_draw_afterimage_fx(fr, i, card)
	# R151 P1-7：敌方回合的暗罩（自绘卡面没法整体降饱和，罩子是唯一便宜的等效）
	if _turn_dim > 0.01:
		draw_rect(Rect2(r.position - pivot, r.size), Color(0.102, 0.110, 0.133, _turn_dim), true)
	if bonus:
		_draw_hand_bonus_star(Rect2(r.position - pivot, r.size))
	# R209：原来这里给「可改造 / 可回收」的手牌描青边 —— 系统升级 / 回收改走**全屏
	# 选卡页**后，选卡期间手牌根本点不到（`_on_left_click` 被 `_pick` 拦下），
	# 那两块高亮成了死代码，一并删掉（选卡页里每张候选都是可选的，不需要再标）。
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


const AI_VEIL := Color(0.62, 0.44, 0.98)   # R887 残像虚影主色（淡紫）
const AI_EDGE := Color(0.80, 0.63, 1.00)   # R887 虚影边缘 / 光点（更亮一档）


func _draw_afterimage_fx(fr: Rect2, i: int, card: CardData) -> void:
	## R887 残像（9290）：给「会变化的卡」罩一层**淡紫虚影**。
	## 参考炉石复制类卡的淡蓝虚影，店长指定换成淡紫。卡面本身仍是目标卡（玩家要认得出
	## 打出去是什么），这一层只负责说「它是假的、正在跟随上一张技能卡」。
	## ⚠️ 纯视觉：相位一律取 `_now()`，**不调 RNG** —— 回放 / 联机确定性不受影响。
	## ⚠️ 坐标是**卡牌局部**（调用点已经 `draw_set_transform(pivot, angle, scale)`），
	##    这里直接拿卡面矩形画，不要再转世界坐标。
	var n := _now()
	var ph := fmod(float(n) * 0.0009 + float(i) * 0.31, 1.0)
	# ① 变形瞬间（320ms）：整张紫闪 + 一道自下而上扫过的光带（「刚才那一下它变了」）
	var ft := float(n - int(_ai_flash.get(i, -999999))) / 320.0
	if ft >= 0.0 and ft < 1.0:
		draw_rect(fr, Color(0.88, 0.78, 1.0, (1.0 - ft) * 0.34), true)
		draw_rect(Rect2(fr.position.x, fr.position.y + fr.size.y * ft, fr.size.x,
				maxf(3.0, fr.size.y * 0.10)), Color(0.95, 0.89, 1.0, (1.0 - ft) * 0.55), true)
	# ② 常驻双雾：先一层白（「褪色」= 虚影的半透明感），再一层淡紫（染色）。
	# ⚠️ 暗影刺客的卡面纸底本身就偏紫（`CardFace.paper_tint` 是职业色 lerp 白）——
	#    只叠紫雾的话和「普通暗影卡」几乎分不出来，所以**白雾必须在前面**垫出褪色感。
	draw_rect(fr, Color(1.0, 0.97, 1.0, 0.15 + 0.04 * sin(ph * TAU)), true)
	draw_rect(fr, Color(AI_VEIL.r, AI_VEIL.g, AI_VEIL.b, 0.18 + 0.05 * sin(ph * TAU + 1.4)), true)
	# ③ 呼吸紫边：外发光 + 内实线（三层，外扩 3px 那层负责「辉光」）
	var breathe := 0.55 + 0.30 * sin(ph * TAU)
	draw_rect(fr.grow(3.0), Color(AI_EDGE.r, AI_EDGE.g, AI_EDGE.b, breathe * 0.22), false, 3.0)
	draw_rect(fr.grow(1.0), Color(AI_EDGE.r, AI_EDGE.g, AI_EDGE.b, breathe * 0.55), false, 2.0)
	draw_rect(fr, Color(0.92, 0.84, 1.0, minf(1.0, breathe + 0.25)), false, 1.2)
	# ④ 自下而上飘的紫色光点（4 颗错相位，到顶淡出）—— 「虚影在流动」的主要动感
	var lanes: Array[float] = [0.20, 0.42, 0.63, 0.84]
	for k in 4:
		var t := fmod(ph + float(k) * 0.25, 1.0)
		var px := fr.position.x + fr.size.x * lanes[k]
		var py := fr.position.y + fr.size.y * (0.94 - 0.86 * t)
		var a := sin(t * PI)
		draw_circle(Vector2(px, py), 2.6 + 1.4 * a,
				Color(0.94, 0.87, 1.0, a * 0.45))
		draw_circle(Vector2(px, py), 1.5 + 0.9 * a,
				Color(AI_EDGE.r, AI_EDGE.g, AI_EDGE.b, a * 0.85))
	# ⑤ 小标：让人一眼看出「这张不是真卡，是残像变的」。
	# ⚠️ 位置在**卡图区上部**，不是卡底 —— 手牌卡底比窗口下沿低 HAND_CROP_BOTTOM(12px)，
	#    写在卡底正中会被视口直接裁掉（第一版就是这样，截图里根本看不到）。
	# ⚠️ 只在**变形形态**上画：本体（9290）的卡名本来就是「残像」，再标一次是自我重复。
	if card.id != GameEngine.AFTERIMAGE_ID:
		_draw_string_center(_font_bold, 12, "残像",
				Vector2(fr.position.x + fr.size.x * 0.5, fr.position.y + fr.size.y * 0.30),
				Color(0.66, 0.44, 0.98, 0.95), 1, Color(0.98, 0.95, 1.0))


func _draw_turn_owner_fx() -> void:
	## R151 P1-6：回合归属的持续指示 —— 敌方回合：敌方单位极淡红边呼吸（硬边，不是辉光）
	## + 敌方费用框提亮；我方回合：手牌区轻微上浮（位移与暗罩在 _draw_hand_card）。
	if engine.over:
		return
	# R165：敌方「可行动」提示不再用红色呼吸边——统一改由 `_draw_ready_aura`
	# 的青色就绪环（敌我同标）表达，避免两种环叠在同一张敌卡上显得杂乱。


func _draw_pow_fx() -> void:
	## R151 P2-13：力量成长 —— 力量徽章跳动（1→1.35→1）+ 一圈扩散环（金，力量语义）。
	var n := _now()
	for f in _pow_fx:
		# R459：`start` 允许排在**未来**（击杀增益等目标破灭之后才亮）。
		# 以前直接 clamp 到 0..1 —— 未来的环会以 t=0 画出来：徽章原大小 + 一圈
		# 0.75 不透明度的满弧停在原地，看起来像「先加工再打人」的元凶之一。
		var ft := float(n - int(f.start)) / int(f.dur)
		if ft <= 0.0:
			continue   # 延迟启动：还没到点，什么都不画
		var t := clampf(ft, 0.0, 1.0)
		var p: Placement = engine.state.unit_at(f["cell"])
		if p == null:
			continue
		# R863：力量落在**格底数值条的第一格**，跳字跟着它走（卡面已无数值可跳）。
		var cnt: int = 4 if p.card.kind == "盟友" else 3
		var cell := CardFace.cell_stat_cell_rect(_cell_rect(f["cell"]), 0, cnt,
				CELL_STATS_H)
		var bc := cell.get_center()
		var br: float = minf(cell.size.y * 0.46, cell.size.x * 0.30)
		var bfs: int = maxi(8, roundi(cell.size.y * 0.76))
		var sc := 1.0 + 0.35 * sin(t * PI)
		CardFace.draw_badge(self, _font_bold, bc, br * sc, bfs, "power",
				str(p.effective_power()), UiTheme.BADGE_POWER)
		draw_arc(bc, br * (1.0 + t * 2.6), 0.0, TAU, 24,
				Color(1.0, 0.83, 0.48, 0.75 * (1.0 - t)), 2.0)


func _draw_heal_fx() -> void:
	## R151 P2-14：治疗上升光点 —— 硬边小圆 / 四角星交替（日漫 sparkle），生命语义绿。
	var n := _now()
	for f in _heal_fx:
		var t := float(n - int(f.start)) / int(f.dur)
		if t < 0.0:
			continue   # 错峰未到的粒子
		t = clampf(t, 0.0, 1.0)
		var e := 1.0 - pow(1.0 - t, 2.0)
		var seed := int(f.get("seed", 0))
		var base: Vector2 = _fx_pos(f)
		var off := Vector2(sin(seed * 2.1) * 14.0 + cos(seed * 1.3) * 6.0,
				cos(seed * 2.7) * 8.0 - 46.0 * e)
		var a := 1.0 - t
		if seed % 2 == 0:
			draw_circle(base + off, 2.6, Color(0.55, 0.88, 0.60, a))
		else:
			_draw_spark(base + off, 4.6, Color(0.55, 0.88, 0.60, a))


func _draw_spark(pos: Vector2, r: float, col: Color) -> void:
	## 硬边四角星（日漫 sparkle）：治疗光点 / 冲击帧共用。
	var q := r * 0.36
	draw_colored_polygon(PackedVector2Array([
			pos + Vector2(0, -r), pos + Vector2(q, -q), pos + Vector2(r, 0),
			pos + Vector2(q, q), pos + Vector2(0, r), pos + Vector2(-q, q),
			pos + Vector2(-r, 0), pos + Vector2(-q, -q)]), col)


func _draw_impacts() -> void:
	## R151 P1-18：击破冲击白闪 —— 60ms 的白卡形 + 白四角星（锐利高光，不是辉光）。
	var n := _now()
	for f in _impacts:
		var t := clampf(float(n - int(f.start)) / int(f.dur), 0.0, 1.0)
		var a := 1.0 - t
		var pos: Vector2 = _fx_pos(f)
		draw_rect(Rect2(pos - Vector2(BOARD_CARD_W, BOARD_CARD_H) / 2.0,
				Vector2(BOARD_CARD_W, BOARD_CARD_H)), Color(1, 1, 1, 0.92 * a), true)
		_draw_spark(pos, 34.0 + 10.0 * t, Color(1, 1, 1, 0.85 * a))


func _draw_reject_fx() -> void:
	## R151 P2-15：打出被拒 —— 费用面板红闪 / 目标格红闪（卡的抖动在 _draw_hand_card）。
	var n := _now()
	var ef = _reject_flash.get("energy")
	if ef != null:
		var t := clampf(float(n - int(ef.start)) / int(ef.dur), 0.0, 1.0)
		if t < 1.0:
			draw_rect(Rect2(COST_X, COST_Y, TAP_W + 12, ENERGY_H),
					Color(0.90, 0.18, 0.12, 0.75 * (1.0 - t)), false, 2.2)
	var cf = _reject_flash.get("cell")
	if cf != null:
		var t2 := clampf(float(n - int(cf.start)) / int(cf.dur), 0.0, 1.0)
		if t2 < 1.0:
			draw_rect(_cell_rect(cf["cell"]).grow(-1.0),
					Color(0.90, 0.18, 0.12, 0.75 * (1.0 - t2)), false, 2.2)


func _draw_screen_flash() -> void:
	## R151 P1-18：全屏黑白闪（仅 Boss 击破与胜利，≤40ms）—— 前半白、后半黑，硬切。
	if _screen_flash.is_empty():
		return
	var n := _now()
	var t := clampf(float(n - int(_screen_flash.start)) / int(_screen_flash.dur), 0.0, 1.0)
	draw_rect(UiTheme.bleed_rect(self),
			Color(1, 1, 1, 0.92) if t < 0.5 else Color(0, 0, 0, 0.92), true)


func _draw_hand_fly() -> void:
	## R151 P0-1/2：抽牌飞入（卡背，错开 60ms）/ 弃牌·消耗飞出（缩小移动）/ 耳环合并淡出。
	## ⚠️ 飞出的卡面不做整体 alpha：卡面是自绘的、没有统一调制口（CardFace.draw 签名无 alpha）。
	##    「淡出」用等价手段 —— 弃牌 = 缩小进牌堆（终段被弃牌区板盖回，「滑进牌堆」）；
	##    消耗 = 边升边缩（缩到 0.55 自然读成消散）；只有合并淡出用真 alpha（卡背有 modulate 口）。
	var n := _now()
	for f in _hand_fly:
		var t := float(n - int(f["start"])) / int(f["dur"])
		if t < 0.0:
			continue                      # 还在等错开（逐张 60ms）
		t = clampf(t, 0.0, 1.0)
		var mode := str(f["mode"])
		if mode == "in":
			var e := 1.0 - pow(1.0 - t, 3.0)          # ease-out
			var slot: Rect2 = _hand_rect(int(f["slot"]))
			var pos: Vector2 = (f["from"] as Vector2).lerp(slot.get_center(), e)
			var sc := lerpf(0.62, 1.0, e)
			# 落位回弹：最后 80ms 从 1.06 收到 1.0（设计稿口径）
			var tail := 80.0 / int(f["dur"])
			if t > 1.0 - tail:
				sc *= lerpf(1.06, 1.0, (t - (1.0 - tail)) / tail)
			_draw_card_back(Rect2(pos - slot.size * sc / 2.0, slot.size * sc))
		elif mode == "fade":
			# 耳环合并淡出：手牌区中央一张卡背整体淡掉
			var r3 := Rect2(Vector2(HAND_CX, OWN_HAND_Y + 40) - Vector2(CARD_W, CARD_H) / 2.0,
					Vector2(CARD_W, CARD_H))
			_draw_card_back_fade(r3, 1.0 - t)
		else:
			var e2 := 1.0 - pow(1.0 - t, 2.0)
			var fr: Rect2 = f["from_rect"]
			var pos2 := fr.get_center()
			var sc2 := 1.0
			if mode == "out_d":
				pos2 = fr.get_center().lerp(
						Vector2(DISCARD_X + CARD_W / 2.0, DISCARD_Y + CARD_H / 2.0), e2)
				sc2 = lerpf(1.0, 0.6, e2)
			else:  # out_v：消耗 → 向上飞 + 缩小消散（与弃牌区分）
				pos2 = fr.get_center() + Vector2(0, -140.0 * e2)
				sc2 = lerpf(1.0, 0.55, e2)
			var card: CardData = f["card"]
			_draw_card_face(card, Rect2(pos2 - fr.size * sc2 / 2.0, fr.size * sc2),
					card.health, false, false, engine.cost_of(card))
			if mode == "out_d" and t > 0.8:
				# 终段：把弃牌区板盖回飞来卡的上面 →「滑进牌堆」而不是「停在牌堆上」
				_draw_zone_icon(_discard_tex, Rect2(DISCARD_X, DISCARD_Y, CARD_W, CARD_H),
						Color("a08a52"))



func _tick_curse_show(n: int) -> bool:
	## R362：诅咒展示队列的推进口（`_tick_anims` 每帧调一次）。
	## 一条播完 → **同一帧**接下一张（留空帧画面会闪一下）。
	## 播报也是逐张播：原来 `curse_added` 事件到达时三条同帧互相覆盖，
	## 玩家只看到最后一条（「三只厄倪厄」时等于只报了一次）。
	while true:
		if _curse_cur.is_empty():
			if _curse_queue.is_empty():
				return false
			var item: Dictionary = _curse_queue.pop_front()
			var cc: CardData = item.get("card", null)
			if cc == null:
				continue          # 坏数据（不该发生）：跳过，绝不让队列卡死操作
			_curse_cur = {"card": cc, "from": str(item.get("from", "")),
					"t0": n, "dur": int(CURSE_SHOW_MS + CURSE_FLY_MS)}
			# 破绽是在**回合开始**结算的，那一刻正好也会弹「我方回合」大字横幅 ——
			# 两者叠在一起，卡面被横条切一半（实机出图确认）。展示优先，横幅让位。
			_banner = {}
			_say("⚡ 破绽：%s 把「%s」（%d 费诅咒）塞进了卡组" % [
					_curse_cur["from"], cc.card_name, cc.cost])
			sfx.play("spell")
		if n - int(_curse_cur["t0"]) < int(_curse_cur["dur"]):
			return true
		_curse_cur = {}
	return false


func _draw_curse_show() -> void:
	## R362：诅咒进牌库的展示演出（唯一口）。
	## ① 展示段（CURSE_SHOW_MS）：暗幕 + 卡面放大到 2.35 倍居中 + 紫光呼吸
	##    + 上方「诅咒」标签与卡名，下方写来源「量产型俄倪厄 → 你的卡组」。
	## ② 飞行段（CURSE_FLY_MS）：整卡缩小 + 加速飞向卡组堆，后 30% 换成**卡背**
	##    （那时尺寸只剩 1/4，切换看不出来），牌库位补一圈落库紫环。
	## ⚠️ 卡面走 `_draw_card_face()` —— 费用 / 卡名 / 种类全按卡库排版，
	##    所以玩家看到的是「这张真的是破绽、2 费」，不是一个抽象的紫方块。
	## ⚠️ 卡面没有 alpha 通道可调，所以飞行段靠**换卡背 + 落库光圈**收尾，
	##    不做整体淡出（淡不了，硬要的话得把整张卡重画成全透明色）。
	if _curse_cur.is_empty():
		return
	var card: CardData = _curse_cur.get("card", null)
	if card == null:
		return
	var n := _now()
	var el := float(n - int(_curse_cur["t0"]))
	var show_ms := CURSE_SHOW_MS
	var fly_ms := CURSE_FLY_MS
	var deck_ctr := Vector2(DECK_X + CARD_W / 2.0, DECK_Y + CARD_H / 2.0)
	var ctr := Vector2(WINDOW_W / 2.0, WINDOW_H / 2.0 - 18.0)
	var sc := 2.35
	var fly_t := 0.0
	var flying := el > show_ms
	if flying:
		fly_t = clampf((el - show_ms) / fly_ms, 0.0, 1.0)
		var e2 := fly_t * fly_t                      # 加速：先慢后快地「吸」进牌堆
		ctr = ctr.lerp(deck_ctr, e2)
		sc *= lerpf(1.0, 0.26, e2)
	else:
		# 升起 + 缩放入场（前 240ms，ease-out）—— 卡是从下方「浮」上来的
		var k := clampf(el / 240.0, 0.0, 1.0)
		var e1 := 1.0 - pow(1.0 - k, 3.0)
		ctr += Vector2(0.0, 92.0 * (1.0 - e1))
		sc *= lerpf(0.64, 1.0, e1)
	# 暗幕：展示段渐入，飞行后半段跟着缩回去（别挡着玩家看牌堆）
	var dim_a := 0.46 * clampf(el / 130.0, 0.0, 1.0)
	if flying:
		dim_a *= 1.0 - smoothstep(0.35, 1.0, fly_t)
	draw_rect(Rect2(Vector2.ZERO, Vector2(WINDOW_W, WINDOW_H)),
			Color(0.07, 0.02, 0.12, dim_a), true)
	var rect := Rect2(ctr - Vector2(CARD_W, CARD_H) * sc / 2.0,
			Vector2(CARD_W, CARD_H) * sc)
	var pulse := 0.5 + 0.5 * sin(el / 150.0)
	var out_a := 1.0 if not flying else 1.0 - smoothstep(0.55, 1.0, fly_t)
	# 紫光底衬 + 外框（呼吸）
	draw_rect(rect.grow(7.0 + 3.5 * pulse), Color(0.60, 0.26, 0.92, 0.26 * out_a), true)
	draw_rect(rect.grow(3.0), Color(0.82, 0.46, 1.0, 0.90 * out_a), false, 2.0)
	if flying and fly_t > 0.70:
		# 后段：正面 → 卡背（此时只剩 1/4 大小，切换读不出来）
		_draw_card_back(rect)
	else:
		_draw_card_face(card, rect, card.health, false, false, engine.cost_of(card))
	if flying:
		# 落库光环：越接近牌堆越亮
		var ring_a := smoothstep(0.45, 1.0, fly_t)
		if ring_a > 0.01:
			# ⚠️ 半径必须**大于**卡面（收尾时约 16×20）—— 原来 34→14 会缩到卡里，
			#    被卡面整块盖掉，等于没画。
			draw_arc(deck_ctr, lerpf(58.0, 26.0, fly_t), 0.0, TAU, 30,
					Color(0.85, 0.52, 1.0, 0.90 * ring_a), 3.0)
			draw_arc(deck_ctr, lerpf(78.0, 40.0, fly_t), 0.0, TAU, 30,
					Color(0.62, 0.30, 0.92, 0.60 * ring_a), 2.0)
	else:
		# 展示段文字：上面「诅咒」+ 卡名，下面来源
		var top := rect.position.y - 46.0
		_draw_string_center(_font_bold, UI_FS_CAPTION, "诅 咒",
				Vector2(ctr.x, top), Color(0.86, 0.58, 1.0, 0.95))
		_draw_string_center(_font_bold, UI_FS_HEADING, card.card_name,
				Vector2(ctr.x, top + 30.0), Color(1.0, 0.93, 1.0))
		var src: String = str(_curse_cur.get("from", ""))
		var sub := "→ 你的卡组" if src == "" else "%s → 你的卡组" % src
		_draw_string_center(_font_bold, UI_FS_CAPTION, sub,
				Vector2(ctr.x, rect.end.y + 26.0), Color(0.78, 0.62, 1.0, 0.9))


func _fort_collect(data: Dictionary) -> void:
	## R869：把缓冲下来的那一段事件按 `fort_cast_announce` 切成「一张卡一组」。
	## 判据：组里的 `fort_cast_result.ok` —— 引擎在 `_fort_play()` 收尾时发的成败。
	##   * 成功 → 立卡；
	##   * 落空（随机池抽到但此刻打不出去，比如场上没有合法目标）→ 整组丢掉、连卡都不立，
	##     否则玩家会看到一串「亮了卡却什么也没发生」的空壳。
	## ⚠️ 别改用「组里有没有 `spell` 事件」：手牌系 / 交换系那几张走的是专用入口
	##    （`cast_sys_upgrade` / `cast_lighten` / `cast_recycle` / `cast_reload` /
	##    `cast_swap_units`），它们不发 `spell`，那样判会把真放出来的卡丢掉。
	## ⚠️ 张数按**实际放出来的**重排成连续的 k/N —— 引擎那边登记的张数含落空的那几张。
	var groups: Array = []
	var cur: Dictionary = {}
	for ev: Dictionary in _fort_buffer:
		if str(ev.get("kind", "")) == "fort_cast_announce":
			var d: Dictionary = ev.get("data", {})
			cur = {"card": d.get("card", null), "name": str(d.get("name", "")),
					"index": int(d.get("index", 1)), "total": int(d.get("total", 1)),
					"events": []}
			groups.append(cur)
		elif not cur.is_empty():
			(cur["events"] as Array).append(ev)
	_fort_buffer.clear()
	var kept: Array = []
	for g: Dictionary in groups:
		if g.get("card", null) == null:
			continue
		var ok := false
		for ev2: Dictionary in (g["events"] as Array):
			if str(ev2.get("kind", "")) == "fort_cast_result":
				ok = bool((ev2["data"] as Dictionary).get("ok", false))
				break
		if ok:
			kept.append(g)
	var total := kept.size()
	for i in total:
		(kept[i] as Dictionary)["index"] = i + 1
		(kept[i] as Dictionary)["total"] = total
	_fort_groups = kept
	_fort_cur = {}
	_fort_next_at = 0


func _replay_fort_events(events: Array) -> void:
	## R869：把缓存的这一组事件按原顺序交回正常处理口 —— 立卡演完之后才轮到它们，
	## 于是「卡先亮、伤害后出」的顺序就成立了。
	## ⚠️ 时间戳一律取**当前** `_now()`（`_on_engine_action` 内部自己取）：这些事件
	##    已经被压了几百毫秒，按原时刻算会当场过期、飘字直接不显示。
	## ⚠️ 此刻 `_fort_buffering` 必须是 false，否则会被自己重新收回缓冲。
	for ev: Dictionary in events:
		var k := str(ev.get("kind", ""))
		if k == "":
			continue
		_on_engine_action(k, ev.get("data", {}))


func _tick_fort_show(n: int) -> bool:
	## R869：失控要塞立卡的推进口（`_tick_anims` 每帧调一次）。
	## 时序：取一组 → 立卡 FORT_SHOW_MS → **回放这一组的结算事件** → 收尾 FORT_OUT_MS
	##       → 隔 FORT_GAP_MS 接下一组。
	## ⚠️ 回放发生在立卡**之后**，这就是玩家看到的「先亮卡、再结算」。
	## ⚠️ 兜底：战斗结束 / 引擎没了 → 立刻清空，绝不让它把玩家操作永久锁死。
	if engine == null or engine.over:
		_fort_buffering = false
		_fort_buffer.clear()
		_fort_groups.clear()
		_fort_cur = {}
		return false
	if not _fort_cur.is_empty():
		var el := float(n - int(_fort_cur.get("t0", n)))
		if str(_fort_cur.get("phase", "show")) == "show":
			if el < FORT_SHOW_MS:
				return true
			# 卡看够了 → 这时才播这张卡的效果（伤害飘字 / 击破 / 抽牌 / 换卡）
			var grp: Dictionary = _fort_cur.get("group", {})
			_replay_fort_events(grp.get("events", []))
			_fort_cur["phase"] = "out"
			_fort_cur["t0"] = n
			return true
		if el < FORT_OUT_MS:
			return true
		_fort_cur = {}
		_fort_next_at = n + int(FORT_GAP_MS)
		return true
	if not _fort_groups.is_empty():
		if n < _fort_next_at or _fort_modal_open():
			return true
		var cur: Dictionary = _fort_groups.pop_front()
		_fort_cur = {"card": cur.get("card", null), "group": cur,
				"index": int(cur.get("index", 1)), "total": int(cur.get("total", 1)),
				"t0": n, "phase": "show"}
		_banner = {}      # 大字横幅让位（与诅咒展示同理：卡面不能被横条切一半）
		sfx.play("spell")
		return true
	return false


func _draw_fort_show() -> void:
	## R869：失控要塞随机释放的「技能卡立卡」演出（唯一口）。
	## ① FORT_SHOW_MS：暗幕 + 卡面放大到 2.2 倍居中 + 火色外框呼吸
	##    + 上方「机械之心 · 随机释放」与卡名，下方「失控要塞 → 第 k / N 张」。
	## ② FORT_OUT_MS：整卡缩小 + 外框散去 + 八向火星 —— 这时引擎已经结算完，
	##    伤害飘字正从棋盘上冒出来，「先看牌、再看结果」的顺序就成立了。
	## ⚠️ 刻意**不飞向牌堆**：这张卡是凭空释放的、没有落点，飞走会让玩家以为它进了牌库。
	## ⚠️ 卡面走 `_draw_card_face()` —— 费用 / 卡名 / 种类全按卡库排版，
	##    玩家一眼能认出「这是聚能炮击」「这是系统升级」，而不是一个抽象的火色方块。
	if _fort_cur.is_empty():
		return
	var card: CardData = _fort_cur.get("card", null)
	if card == null:
		return
	var n := _now()
	var el := float(n - int(_fort_cur.get("t0", n)))
	var ctr := Vector2(WINDOW_W / 2.0, WINDOW_H / 2.0 - 18.0)
	var sc := 2.35
	var ending := str(_fort_cur.get("phase", "show")) == "out"
	var out_t := 0.0
	if ending:
		out_t = clampf(el / FORT_OUT_MS, 0.0, 1.0)
		sc *= lerpf(1.0, 0.84, out_t)
		ctr += Vector2(0.0, 30.0 * out_t)
	else:
		# 升起 + 缩放入场（前 200ms，ease-out）—— 卡从下方「浮」上来
		var k := clampf(el / 200.0, 0.0, 1.0)
		var e1 := 1.0 - pow(1.0 - k, 3.0)
		ctr += Vector2(0.0, 96.0 * (1.0 - e1))
		sc *= lerpf(0.62, 1.0, e1)
	# 暗幕比诅咒展示更重一档：这里压住的是**整块棋盘**，卡面必须是唯一焦点，
	# 否则玩家会先去看伤害飘字、反而错过「放的是哪一张」。
	var dim_a := 0.62 * clampf(el / 120.0, 0.0, 1.0)
	if ending:
		dim_a *= 1.0 - smoothstep(0.0, 1.0, out_t)
	draw_rect(Rect2(Vector2.ZERO, Vector2(WINDOW_W, WINDOW_H)),
			Color(0.05, 0.03, 0.02, dim_a), true)
	var rect := Rect2(ctr - Vector2(CARD_W, CARD_H) * sc / 2.0,
			Vector2(CARD_W, CARD_H) * sc)
	var pulse := 0.5 + 0.5 * sin(el / 140.0)
	var out_a := (1.0 - smoothstep(0.55, 1.0, out_t)) if ending else 1.0
	# 火色底衬 + 外框（呼吸）
	draw_rect(rect.grow(8.0 + 4.0 * pulse), Color(1.0, 0.52, 0.16, 0.26 * out_a), true)
	draw_rect(rect.grow(3.0), Color(1.0, 0.72, 0.34, 0.92 * out_a), false, 2.0)
	# 费用按**卡面原值**画（不传 cost_override）：这张卡是凭空释放、不向玩家收费，
	# 用 `engine.cost_of()` 会把当前减费算进去（2 费的双向传送曾显示成 0 费），
	# 玩家会误以为这张卡本来就是 0 费。
	_draw_card_face(card, rect, card.health, false, false)
	if ending:
		# 收尾：八向火星（纯几何，不依赖贴图）
		for i in 8:
			var ang := TAU * float(i) / 8.0 + 0.28
			var p := ctr + Vector2(cos(ang), sin(ang)) * lerpf(36.0, 104.0, out_t)
			draw_circle(p, lerpf(3.4, 0.5, out_t),
					Color(1.0, 0.66, 0.24, 0.75 * (1.0 - out_t)))
	else:
		var top := rect.position.y - 54.0
		_draw_string_center(_font_bold, UI_FS_CAPTION, "机械之心 · 随机释放",
				Vector2(ctr.x, top), Color(1.0, 0.72, 0.36, 0.95))
		_draw_string_center(_font_bold, UI_FS_HEADING, card.card_name,
				Vector2(ctr.x, top + 30.0), Color(1.0, 0.96, 0.92))
		_draw_string_center(_font_bold, UI_FS_CAPTION,
				"失控要塞 → 第 %d / %d 张" % [int(_fort_cur.get("index", 1)),
				int(_fort_cur.get("total", 1))],
				Vector2(ctr.x, rect.end.y + 26.0), Color(1.0, 0.80, 0.56, 0.9))


func _on_deck_added(data: Dictionary, n: int) -> void:
	## R697：`deck_added` 的唯一演出入口（引擎 5 个发射点共用）。
	## ⚠️ 同一帧可能连来 N 条（生产订单 2 张 / 集束炮台 2 张 / 组合 N 张）——
	##    卡背起点、落点、金环、「+1」飘字全是同一组常量，不错开就**完全重合**，
	##    玩家只会读到「加了 1 张」。所以按队列里刚排进来的条目逐个后移 DECK_FLY_GAP_MS。
	##    busy 判据含 `_deck_fly`，后移的那几张也会被等完，不会提前放开出牌。
	# 敌方没有真实牌库（只有 `opp_deck_count`）→ 真有敌方 emit 也不该往玩家牌堆上飞。
	if str(data.get("side", GameEngine.SIDE_SELF)) != GameEngine.SIDE_SELF:
		return
	var card: CardData = data.get("card")
	if card == null or _shot_pending:
		return
	var from_pos: Vector2 = DECK_FLY_FROM
	# R696：来源仍可由 payload 指定（默认牌堆左侧空地）。
	if data.get("from") is Vector2:
		from_pos = data["from"]
	var at := n
	for f: Dictionary in _deck_fly:
		var fs := int(f["start"])
		if n - fs < 600:              # 只跟「还在播 / 刚播完」的那几条错开
			at = maxi(at, fs + DECK_FLY_GAP_MS)
	_deck_fly.append({"card": card, "from": from_pos,
			"start": at, "dur": 320, "curse": false})
	_transform_fx.append({"zone": "deck", "start": at, "dur": 460})
	# R696：卡背太小、320ms 一闪而过，玩家余光未必扫到右下角 →
	# 补「+1」飘字 + 牌堆金环。飘字落点在牌堆**左侧**空地，不压张数徽章。
	_deck_pulse.append({"start": at, "dur": DECK_PULSE_MS})
	_floaters.append({"pos": Vector2(DECK_X - 30.0, DECK_Y + 26.0),
			"text": "+1", "col": Color("ffd76a"),
			"start": at + 300, "dur": 620, "size": 19})


func _draw_deck_fly() -> void:
	## R283：卡入牌库（诅咒 / 镜面反射 / 生产订单）-> 卡背（诅咒紫调）飞入卡组区。
	var n := _now()
	for f in _deck_fly:
		var t := float(n - int(f["start"])) / int(f["dur"])
		if t < 0.0:
			continue
		t = clampf(t, 0.0, 1.0)
		var e := 1.0 - pow(1.0 - t, 3.0)
		var target := Vector2(DECK_X + CARD_W / 2.0, DECK_Y + CARD_H / 2.0)
		var pos := (f["from"] as Vector2).lerp(target, e)
		var sc := lerpf(0.55, 1.0, e)
		var r := Rect2(pos - Vector2(CARD_W, CARD_H) * sc / 2.0, Vector2(CARD_W, CARD_H) * sc)
		var curse := bool(f.get("curse", false))
		if curse:
			draw_rect(r.grow(5.0), Color(0.55, 0.20, 0.80, 0.45 * (1.0 - t)), true)
		_draw_card_back(r)
		if curse:
			draw_rect(r, Color(0.55, 0.18, 0.78, 0.40 * (1.0 - t * 0.5)), true)
			draw_rect(r, Color(0.78, 0.40, 0.95, 0.85 * (1.0 - t)), false, 2.5)

func _draw_deck_pulse(drect: Rect2) -> void:
	## R696：卡真的进了抽牌库时的「落库脉冲」—— 金色外扩环，配「+1」飘字。
	## 与 `_transform_fx` 的紫环分工：紫环 = 卡组区内容变了（含「库存整理」那种
	## 变形，那里写的字是「变幻」）；金环只认「有卡加入」，语义不会被借走。
	## 只画在堆的外圈（`grow` 一路向外），不碰卡面与张数徽章。
	var n := _now()
	for f: Dictionary in _deck_pulse:
		var t := float(n - int(f["start"])) / int(f["dur"])
		if t < 0.0:
			continue
		t = clampf(t, 0.0, 1.0)
		var a := 1.0 - t
		var grow := lerpf(1.0, 15.0, t)
		var glow := pow(a, 0.55)   # 线性衰减到一半就看不见了，压平一点留余光
		draw_rect(drect.grow(grow), Color(1.0, 0.66, 0.12, 0.95 * glow), false, 3.8)
		draw_rect(drect.grow(grow * 0.45), Color(1.0, 0.95, 0.72, glow), false, 2.0)


func _draw_transform_fx() -> void:
	## R283/R284：变幻特效 —— 扩散光环 + 火花 + 「变幻」字样，标记「这张卡被变化了」。
	## 按 zone 落点：hand=手牌位（slot）、deck=卡组堆、discard=弃牌堆 —— 同一套视觉跨区复用。
	var n := _now()
	for f in _transform_fx:
		var t := float(n - int(f["start"])) / int(f["dur"])
		if t < 0.0:
			continue
		t = clampf(t, 0.0, 1.0)
		var zone: String = str(f.get("zone", "hand"))
		var ctr: Vector2
		if zone == "hand":
			var slot: int = int(f.get("slot", -1))
			if slot < 0 or slot >= engine.state.hand.size():
				continue
			ctr = _hand_rect(slot).get_center()
		elif zone == "cell":
			# R404：棋盘格上的「变幻」（涂装机器人把场上的单位换成别的）——
			# 前三种落点是手牌位 / 卡组堆 / 弃牌堆，这次多一种「格子」。
			var fxc: Vector2i = f.get("cell", Vector2i(-1, -1))
			if fxc.x < 0:
				continue
			ctr = _cell_center(fxc)
		elif zone == "deck":
			ctr = Vector2(DECK_X + CARD_W / 2.0, DECK_Y + CARD_H / 2.0)
		else:  # discard
			ctr = Vector2(DISCARD_X + CARD_W / 2.0, DISCARD_Y + CARD_H / 2.0)
		var a := 1.0 - t
		# 格子比手牌小一圈 → 棋盘格那支按 0.82 收一点，环不会糊到隔壁两格。
		var rad := lerpf(CARD_W * 0.30, CARD_W * 1.10, t) * (0.82 if zone == "cell" else 1.0)
		draw_arc(ctr, rad, 0.0, TAU, 30, Color(0.78, 0.40, 0.95, a * 0.9), 3.0)
		draw_arc(ctr, rad * 0.6, 0.0, TAU, 26, Color(0.95, 0.72, 1.0, a * 0.7), 2.0)
		for k in 6:
			var ang := TAU * float(k) / 6.0 + float(n) * 0.004
			var p0 := ctr + Vector2(cos(ang), sin(ang)) * rad * 0.5
			var p1 := ctr + Vector2(cos(ang), sin(ang)) * rad * 1.05
			draw_line(p0, p1, Color(0.90, 0.62, 1.0, a * 0.8), 2.0)
		_draw_string_center(_font_bold, UI_FS_LABEL, "变幻",
			ctr + Vector2(0.0, -CARD_H * 0.5 - 8.0), Color(0.85, 0.50, 1.0, a))

func _draw_card_back_fade(rect: Rect2, alpha: float) -> void:
	## 带透明度的卡背（耳环合并淡出用）：有素材走 modulate，兜底图形用 alpha 色。
	if _back_tex != null:
		draw_texture_rect(_back_tex, rect, false, Color(1, 1, 1, alpha))
	else:
		draw_rect(rect, Color(0, 0, 0, alpha))
		var inset: float = minf(rect.size.x, rect.size.y) * 0.18
		draw_line(rect.position + Vector2(inset, inset),
				rect.end - Vector2(inset, inset), Color(1, 1, 1, alpha), 2.0)
		draw_line(Vector2(rect.end.x - inset, rect.position.y + inset),
				Vector2(rect.position.x + inset, rect.end.y - inset), Color(1, 1, 1, alpha), 2.0)
	var edge := Color("20283f")
	edge.a = alpha
	draw_rect(rect, edge, false, 1.5)


func _round_frame(rect: Rect2, rad: float, col: Color, w: float) -> void:
	## 圆角矩形描边（四条直边 + 四段圆弧）。Godot 没有 draw_round_rect，
	## 而卡面本身就是圆角金框 —— 直角套上去正是「粗糙」的来源，所以自己拼一个。
	## 只画线、不填充；`w` 会跟着手牌的选中缩放一起变（调用点在旋转/缩放坐标系里）。
	var r := clampf(rad, 0.0, minf(rect.size.x, rect.size.y) * 0.5)
	if r <= 0.5:
		draw_rect(rect, col, false, w)
		return
	var l := rect.position.x
	var t := rect.position.y
	var rt := rect.end.x
	var bt := rect.end.y
	draw_line(Vector2(l + r, t), Vector2(rt - r, t), col, w, true)
	draw_line(Vector2(l + r, bt), Vector2(rt - r, bt), col, w, true)
	draw_line(Vector2(l, t + r), Vector2(l, bt - r), col, w, true)
	draw_line(Vector2(rt, t + r), Vector2(rt, bt - r), col, w, true)
	draw_arc(Vector2(l + r, t + r), r, PI, PI * 1.5, 10, col, w, true)
	draw_arc(Vector2(rt - r, t + r), r, PI * 1.5, TAU, 10, col, w, true)
	draw_arc(Vector2(rt - r, bt - r), r, 0.0, PI * 0.5, 10, col, w, true)
	draw_arc(Vector2(l + r, bt - r), r, PI * 0.5, PI, 10, col, w, true)


func _draw_hand_bonus_mark(r: Rect2) -> void:
	## 手卡「额外效果可触发」的金色标记（判定在 `engine.hand_bonus_ready`，这里只管画）。
	## R783（店长口径「效果生效的框比较粗糙」）：旧版是一圈 2.2k 纯金**直角**粗线 + 0.20
	## 平涂，贴在圆角卡面上像绕了一圈黄胶带。改了两版才收住：
	##   · 圆角化之后发现"一个颜色一根线"永远像塑料 —— 金属感靠的是**明暗台阶**；
	##   · 金环还必须**离开卡边**，卡面自带金漆边，贴上去两条金会糊成一条。
	## 现在的画法（由外向内）：
	##   ① 外侧发丝线（与主环之间留 ~2.6k 的缝 → 双线）
	##   ② 主环四层叠出圆管的明暗：暗边 → 金身 → 亮芯 → 高光
	##   ③ 四角各一段更亮的短弧（角部聚光），是最见精致的一笔
	##   ④ 慢呼吸：金色分量的 alpha 随 sin 轻微起伏，读作"生效中"而非静态贴纸
	## ⚠️ 只画**环**，调用点在 `_draw_card_face` **之前** —— 卡牌底部的力量 / 生命徽章
	##    圆心压在卡框下沿、一半探到卡外，环画在之后会横穿它们把数字盖掉（R783b）。
	##    右上角金星另走 `_draw_hand_bonus_star()`，那个要压在卡面上。
	var k := r.size.y / CardFace.CARD_H_DESIGN
	var col := COL_HAND_BONUS
	var breath := 0.5 + 0.5 * sin(float(_now()) / 1000.0 * 2.2)
	var cr := 8.4 * k
	var ring := r.grow(3.6 * k)
	# ① 外侧发丝线（细、淡，只负责"这圈不是贴纸"）
	_round_frame(r.grow(6.8 * k), cr + 3.2 * k,
			Color(col.r, col.g, col.b, 0.34 + 0.22 * breath), 0.8 * k)
	# ② 主环：四层同心地叠出金属圆管的明暗
	_round_frame(ring, cr, Color(0.34, 0.22, 0.03, 0.92), 2.9 * k)
	_round_frame(ring, cr, Color(0.78, 0.55, 0.10, 0.96), 1.9 * k)
	_round_frame(ring, cr, Color(col.r, col.g, col.b, 0.98), 1.0 * k)
	_round_frame(ring, cr, Color(1.0, 0.94, 0.74, 0.30 + 0.30 * breath), 0.40 * k)
	# ③ 环内暖光：整体极淡（0.04）—— 卡面被"照亮"一点点，但不糊住画面
	draw_rect(ring, Color(col.r, col.g, col.b, 0.030 + 0.025 * breath), true)
	# ④ 四角聚光：只点亮角尖那一小段，比整圈加亮更"收"
	var hot := Color(1.0, 0.97, 0.82, 0.55 + 0.32 * breath)
	draw_arc(Vector2(ring.position.x + cr, ring.position.y + cr), cr, PI * 1.10, PI * 1.40, 8,
			hot, 2.0 * k, true)
	draw_arc(Vector2(ring.end.x - cr, ring.position.y + cr), cr, PI * 1.60, PI * 1.90, 8,
			hot, 2.0 * k, true)
	draw_arc(Vector2(ring.end.x - cr, ring.end.y - cr), cr, PI * 0.10, PI * 0.40, 8,
			hot, 2.0 * k, true)
	draw_arc(Vector2(ring.position.x + cr, ring.end.y - cr), cr, PI * 0.60, PI * 0.90, 8,
			hot, 2.0 * k, true)
func _draw_hand_bonus_star(r: Rect2) -> void:
	## 右上角金星（R783b 从 `_draw_hand_bonus_mark` 里拆出来的）。
	## **必须画在卡面之后**：金环让到卡面底下是为了不压住数值徽章，但星徽是"盖章"，
	## 得压在卡角上，所以单独留这一个调用点在 `_draw_card_face` 后面。
	var k := r.size.y / CardFace.CARD_H_DESIGN
	var col := COL_HAND_BONUS
	var breath := 0.5 + 0.5 * sin(float(_now()) / 1000.0 * 2.2)
	var star := r.position + Vector2(r.size.x + 1.8 * k, 0.8 * k)
	var sr := 7.0 * k
	draw_circle(star, sr * 1.45, Color(col.r, col.g, col.b, 0.10 + 0.07 * breath))
	draw_circle(star, sr, Color(0.09, 0.08, 0.11, 0.96))
	draw_arc(star, sr, 0, TAU, 24, Color(0.78, 0.55, 0.10, 0.98), 2.0 * k, true)
	draw_arc(star, sr - 1.1 * k, 0, TAU, 24,
			Color(col.r, col.g, col.b, 0.90), 1.0 * k, true)
	_draw_string_center(_font_bold, int(9 * k), "★", star, col, -1)


func _draw_drag() -> void:
	## 拖拽释放演出：目标格高亮 + 半透明卡牌跟随光标。
	if _drag_idx < 0 or _drag_idx >= engine.state.hand.size():
		return
	# R242：AOE 技能（火球 / 陨石 / 回旋斩 / 火墙）**不逐格刷紫** —— 它们的可选格往往是
	# 「全盘」或「整行」，紫色填充会把下面那层橙色范围盖得看不见；范围由
	# `_draw_spell_preview` 统一画（还能带上自伤警告）。单体技能照旧刷紫。
	var _dragging: CardData = engine.state.hand[_drag_idx]
	var _aoe_kind := spell_aoe_kind(_dragging)
	if _aoe_kind == "":
		for cell in _drag_spell_cells:
			_hl(cell, COL_SPELL)
	if _drag_place:
		for cell in _drag_place_cells:
			# 已有栅栏的格子（叠栅栏）用橙色 + 「叠」标记，与绿色空格区分
			if engine.state.board.has(cell):
				_hl(cell, COL_FENCE_MERGE)
				_draw_string_center(_font_bold, UI_FS_LABEL, "叠", _cell_center(cell), Color.WHITE)
			else:
				_hl(cell, COL_MOVE)
	var card := engine.state.hand[_drag_idx]
	# R242：拆解（8049）的「额外获得升级」金色提示已并入 `_draw_spell_preview` ——
	# 它和偷袭的「满血双倍」是同一类「条件额外效果」，不该各画一套。
	# R106：拖的是效果卡 → 高亮左侧效果区（**落点**就是它以后待着的地方）。
	# R117 订正文案：原来写「松手启用 / 拖到这里启用」，但 R117 把「松手生效的范围」
	# 扩到了**左半边整片**（见 `_effect_drop_rect`，外框由 `_drag_zone_rect` 统一画）。
	# 于是这块绿框只剩一个含义 —— **它会落在哪** —— 文案就直说这一件事，
	# 免得同一屏里出现两句都在说「松手点这里」的话（玩家要在两块高亮之间做选择）。
	if _drag_to_effects:
		var ez := _own_effect_zone_rect()
		var over := _drag_zone_rect().has_point(_drag_pos)
		draw_rect(ez, Color(0.30, 0.75, 0.55, 0.22 if over else 0.10), true)
		draw_rect(ez, Color(0.28, 0.82, 0.58, 0.95 if over else 0.45), false,
				3.0 if over else 1.5)
		_draw_string_center(_font_bold, UI_FS_MICRO, "效果卡放这里",
				ez.position + Vector2(ez.size.x / 2.0, ez.size.y - 12.0),
				Color(0.12, 0.42, 0.30))
	# ── R117：标出「松手即生效」的**区域**（用户口径「标明拖拽后可以使用的区域」）──
	# 目标格一个个高亮只说了「这些格可以」，说不出「这块地方整体都能松手」；
	# 外框把可用范围一次讲清，光标进入时加粗 —— 松手前就知道会不会生效。
	var zone := _drag_zone_rect()
	if zone.size.x > 0.0:
		var in_zone := zone.has_point(_drag_pos)
		# ⚠️ 填充要**很淡**：R117 的区域最大能到「左半边整片 / 整个棋盘」，
		# 0.14 会把卡面一起罩成蓝紫（出图实见）。区域越大，边框越是主角。
		draw_rect(zone, Color(COL_DROP_ZONE.r, COL_DROP_ZONE.g, COL_DROP_ZONE.b,
				0.09 if in_zone else 0.04), true)
		draw_rect(zone, COL_DROP_ZONE, false, 2.5 if in_zone else 1.5)
		_draw_string_center(_font_bold, UI_FS_CAPTION, _drag_zone_label(),
				Vector2(zone.position.x + zone.size.x / 2.0, zone.position.y - 8.0),
				COL_DROP_ZONE)
	# 跟着光标走的卡与手牌同尺寸（从手牌里"拿起来"不会突然变小）；
	# R416：拖拽中的卡整张放大（与点击选中同倍率），围绕光标中心增长，
	# 落点判定仍用未缩放的 `_drag_footprint`，不改动吸附 / 释放逻辑。
	var base := _drag_footprint(_drag_pos)
	var dscl := HAND_SELECT_SCALE
	var rect := Rect2(base.position + base.size * (1.0 - dscl) * 0.5, base.size * dscl)
	_draw_card_face(card, rect, card.health, true, false, engine.cost_of(card))
	# 目标光圈：**只在松手真的会生效时画，并且画在真的会命中的那一格上**。
	# 旧版无条件画「离光标最近的候选格」—— 光标已经在可释放区域之外（松手会取消）时，
	# 光圈还挂在一个目标上，玩家会以为已经打出去了（用户口径「有误导性」）。
	var hit = _drag_hit_cell()
	if hit != null:
		# R242：AOE 范围 / 自伤警告 / 条件额外效果（放置类不是施法，跳过）
		if not _drag_place:
			_draw_spell_preview(card, hit)
		var cc := _cell_center(hit)
		var rc := COL_SPELL_RING
		if _drag_place:
			rc = COL_FENCE_MERGE if engine.state.board.has(hit) else COL_MOVE
		draw_arc(cc, minf(CELL, CELL_W) * 0.62, 0, TAU, 32, rc, 3.0)


static func spell_bonus_note(card: CardData, p: Placement) -> String:
	## 这一发打在**这个单位**上，有没有「条件额外效果」（有 → 返回提示文案，"" = 没有）。
	## **纯函数**（绘制与回归共用），判据与引擎逐条对齐，加新的「条件加成」卡只改这里：
	##   * 偷袭 9090：目标**满血** → 5 改 12（引擎：`p.health >= p.card.health`）
	##   * 拆解 8049（R97）：目标被改造过 → 额外获得升级
	if card == null or p == null:
		return ""
	if card.id == GameEngine.SNEAK_ID and p.health >= p.card.health:
		return "满血：%d → %d" % [GameEngine.SNEAK_DMG, GameEngine.SNEAK_FULL_DMG]
	if card.id == GameEngine.DEMOLISH_ID \
			and (p.upgrade_stacks > 0 or p.upgrade_atk != 0 or p.upgrade_hp != 0):
		return "额外获得升级"
	return ""


func _spell_bonus_label(card: CardData, cell: Vector2i) -> String:
	## 屏幕坐标那一格 → 单位 → 交给纯函数判有没有额外效果。
	if card == null or engine == null:
		return ""
	return spell_bonus_note(card, engine.state.unit_at(cell))


func _draw_spell_preview(card: CardData, center: Vector2i) -> void:
	## R242：**释放预览的唯一绘制口** —— 拖拽释放与「点选目标后再悬停」两条路都调它。
	## 三层，从下到上：
	##   ① AOE 覆盖格（浅橙填充 + 橙框）：告诉玩家「这一发会打到哪几格」；
	##   ② 自伤警告（红色脉冲框 + 文字）：覆盖到己方单位 / 我方后排时才亮；
	##   ③ 条件额外效果（金色双环 + 文案）：偷袭满血、拆解打已改造目标。
	if card == null or engine == null:
		return
	var info := aoe_danger(engine.state, card, center)
	var cells: Array[Vector2i] = info["cells"]
	var drawn_center := false
	if String(info["kind"]) != "":
		for c: Vector2i in cells:
			var r := _cell_rect(c).grow(-2.0)
			draw_rect(r, COL_AOE, true)
			draw_rect(r, COL_AOE_EDGE, false, 1.6)
			# R384：AOE 也是逐格报最终伤害（每格的护甲 / 减伤都可能不同）。
			_draw_dmg_preview(c, engine.preview_spell_damage(card, c))
		drawn_center = cells.has(center)
	# R384（用户口径）：**这一发会掉多少血** —— 非 AOE 卡只有中心那一格。
	# ⚠️ R393 修：这里原来写的是 `if not cells.has(center)`，而 `aoe_cells("")` 返回的
	# 就是 `[center]` → 条件恒假 → **单体技能一个数字都不报**（用户报「技能卡拖到场上
	# 的卡上面没有显示最终伤害」）。AOE 分支已经逐格画过中心格，用 `drawn_center` 记一下再补。
	if not drawn_center:
		_draw_dmg_preview(center, engine.preview_spell_damage(card, center))
	# ② 自伤警告：红框按时间做呼吸（相位取 _now()，不额外开 Timer）
	# R417：单体技能打在**我方后排**也会漏到我方 HP（直击空格 / 击破单位溢出）
	# → 与 AOE 同样亮红框。`aoe_danger` 只覆盖 AOE，这里补上单体这一支。
	# 守卫「会造成伤害」（`dmg > 0`）—— 森林守护 / 狂暴这类打己方的增益牌不算。
	if info["kind"] == "" and engine != null:
		if engine.spell_now(card).get("dmg", 0) > 0 \
				and center.x == GameEngine.back_row(GameEngine.SIDE_SELF):
			info["hp"] = true
	var own := int(info["own"])
	if own > 0 or bool(info["hp"]):
		var pulse := 0.55 + 0.45 * absf(sin(float(_now()) * 0.004))
		var dcol := Color(COL_AOE_DANGER.r, COL_AOE_DANGER.g, COL_AOE_DANGER.b, pulse)
		var bb := _cells_bbox(cells).grow(2.0)
		draw_rect(bb, dcol, false, 3.0)
		var txt := ""
		if bool(info["hp"]):
			txt = "⚠ 会伤到自己 HP"
		elif bool(info["burn"]):
			txt = "⚠ 不分敌我：我行单位立刻 -%d，走过去还会被烧" % GameEngine.FIRE_WALL_DMG
		else:
			txt = "⚠ 会波及自己人 ×%d" % own
		_draw_string_box_center(_font_bold, UI_FS_LABEL, txt,
				Vector2(bb.get_center().x, bb.position.y - 13.0), Color("ffe2e2"),
				Color(0.22, 0.05, 0.05, 0.88))
	# ③ 条件额外效果：金色双环 + 文案（在格子下方，不挡飘字）
	var bonus := _spell_bonus_label(card, center)
	if bonus != "":
		var cc := _cell_center(center)
		var kw := minf(CELL, CELL_W)
		draw_arc(cc, kw * 0.60, 0, TAU, 32, COL_BONUS, 2.5)
		draw_arc(cc, kw * 0.72, 0, TAU, 32, COL_BONUS, 1.4)
		_draw_string_box_center(_font_bold, UI_FS_CAPTION, bonus,
				cc + Vector2(0, kw * 1.06), COL_BONUS, Color(0.14, 0.11, 0.03, 0.86))


static func _stat_col(cur: int, base: Variant, idle: Color) -> Color:
	## R711（店长口径）：左栏详细面板的**数值染色唯一判据** —— 高了绿、低了红、一样就 `idle`。
	## 哨兵：`base` 不是数字（卡库查不到原型 / 动态衍生物）→ 一律 `idle`，
	## 绝不给一个来路不明的红绿字（与 `CardFace._delta_col()` 的 null 口径一致）。
	## ⚠️ 用的是**浅底**那两级（`STAT_UP` / `STAT_DOWN`），不是卡面徽章的 `BADGE_*`。
	if not (base is int or base is float):
		return idle
	var b := int(base)
	if cur > b:
		return UiTheme.STAT_UP
	if cur < b:
		return UiTheme.STAT_DOWN
	return idle

static func _info_blocks(card: CardData, pl: Placement, now := {}) -> Array:
	## 左栏框体流的**唯一组装口**（R297）。顺序就是用户口径：
	##   数值两框 → 「效果」小标题 + 效果文本框 → 字段解释框（每个字段一个）
	##   → buff 框（每种一个；**附魔也算 buff**，排在最前面 —— 花钱买的，最该被看见）。
	## ⚠️ 字段 / buff 的**文案与图标一律从数据层读**（`CardData.AFFIX_DEFS` /
	##    `ENCHANT_DEFS` / `Placement.status_entries()`）：这里不许为某张卡写特例，
	##    否则新卡加进来又得回来补一段。
	## ⚠️ 数值不拆行：「力量 + 生命」一个框、「攻击距离 + 移动速度」一个框（图标 + 数字）。
	var out: Array = []
	# ① 数值框（只有场上单位 / 工事才有值意义）
	if card.kind == "盟友" or card.kind == "工事":
		# R711（店长口径）：**和卡库原型不同就上色** —— 高了绿、低了红，一样保持原色。
		# 面板不再写「11（原 8）」：它只回答「现在是多少」，来源由卡面染色与 buff 框交代。
		# 与卡面 `CardFace._delta_col()` 同一条规则，但两级色是**配浅底**的（`UiTheme.STAT_UP`）——
		# 卡面徽章那套 `BADGE_UP`(#2fd968) 压在羊皮纸 #f1e9d5 上只有 1.54:1，这号字读不出来。
		# 基准走 `CardFace.base_stats()`：与卡面染色同一口，含难度档位 diff（R325 不算「变强」）。
		var proto := CardFace.base_stats(card)
		var hp_now: int = pl.health if pl != null else card.health
		var hp_txt: String = "%d/%d" % [hp_now, card.health] if pl != null else str(card.health)
		var pw_now: int = pl.effective_power() if pl != null else card.power
		# 生命是唯一例外（店长原话「对于生命，这个绿色只在左侧详情显示最大生命时生效」）：
		# 绿只落在 `/` 后面那截**最大生命**上；当前血量照旧按生命色（红）走 ——
		# 受伤红和「上限被加强」是两件事，合成一个色就互相掩盖了（R301 同一个教训）。
		var hp_max_col: Color = UiTheme.STAT_HEALTH
		if proto.has("health") and card.health > int(proto["health"]):
			hp_max_col = UiTheme.STAT_UP
		var hp_segs: Array = []
		if pl != null:
			hp_segs.append({"text": str(hp_now), "col": UiTheme.STAT_HEALTH})
			hp_segs.append({"text": "/%d" % card.health, "col": hp_max_col})
		else:
			hp_segs.append({"text": str(card.health), "col": hp_max_col})
		out.append({
			"type": "stats", "kind": "stats", "col": Color("6b6155"),
			"items": [
				{"icon": UiAssets.badge_icon("power"), "text": str(pw_now),
						"col": _stat_col(pw_now, proto.get("power", null), UiTheme.STAT_POWER)},
				{"icon": UiAssets.badge_icon("health"), "text": hp_txt,
						"col": UiTheme.STAT_HEALTH, "segs": hp_segs},
			],
		})
		# ⚠️ 移速 / 射程一律走 `effective_*()`：夜鸭的奇数回合 -1、暗影领主、动员的
		# 场上修正都要看得见（旧注释里那条「栏里写速 2、实际只走得动 1 格」的教训）。
		# 被削弱（低于原型）同样写红字 —— 一条规则到底，不分「成长」还是「场上减益」。
		var rng_shown: int = pl.effective_range() if pl != null else card.attack_range
		var spd_shown: int = pl.effective_speed() if pl != null else card.move_speed
		var mv_items: Array = [
			{"icon": UiAssets.badge_icon("range"), "text": str(rng_shown),
					"col": _stat_col(rng_shown, proto.get("range", null), UiTheme.INK_600)},
		]
		if card.kind == "盟友":
			mv_items.append({"icon": UiAssets.badge_icon("speed"), "text": str(spd_shown),
					"col": _stat_col(spd_shown, proto.get("speed", null), UiTheme.INK_600)})
		out.append({"type": "stats", "kind": "stats", "col": Color("6b6155"), "items": mv_items})
	# ② 效果正文：单独一个框，**高度随文字量**（`CardInfoBoxes.box_h` 折行数出来）
	# R349（用户口径）：伤害**内联进正文**，不再另起一行「现在打出」。
	#   `now` 只有「这张卡正在手牌上」时才非空 → 弃牌区 / 卡组 / 敌方卡一律原样。
	#   例：集中突破 `造成 **10** 点伤害` → `造成 18（10＋8）点伤害`。
	# R702：正文走 `parse_card()` —— 本局成长（猎杀 +4/击杀）已经把卡库的 22 抬到 30 了，
	# 这里若还读 `effect_text` 原文，左栏会一直印基础伤害。
	var body_segs: Array = CardText.parse_card_detail(card)
	if not now.is_empty():
		if bool(now.get("amount", false)):
			# R706：`3X` 这种**整体标记**（土元素）→ `30（3×10）`。X=1 时只换字、不染红：
			# `inline_damage()` 那条「dmg == base 就静默不动」在这儿不适用 —— `3X` 本身
			# 读不出点数，永远得落到具体值才看得懂。
			body_segs = CardText.inline_amount(body_segs, str(now.get("anchor", "")),
					int(now.get("dmg", 0)), str(now.get("expr", "")),
					bool(now.get("hot", true)))
		else:
			body_segs = CardText.inline_damage(body_segs, int(now.get("dmg", 0)),
					int(now.get("base", 0)), str(now.get("expr", "")),
					str(now.get("anchor", "")))
	# R718（店长口径「本体不写，只展示面板」）：**正文为空就连「效果」标题一起不画**。
	# 启示者 9200 的三阶段说明全搬到「当前阶段那张效果卡」上了，本体只剩数值面板；
	# 不做这个判断的话，左栏会留一个小标题 + 一个空框，读起来像文案丢了。
	# ⚠️ 判据必须是「拼起来的字是不是空的」，**不能写 `body_segs.is_empty()`**：
	#    `CardText.parse("")` 会**兜底塞一个空文本段**（见 parse 尾部 `segs.append(_seg(""))`），
	#    数组永远非空 —— 这么写等于没判断（R718 第一版就踩了，出图才发现框还在）。
	if not CardText.segments_plain(body_segs).strip_edges().is_empty():
		out.append({"type": "caption", "kind": "caption", "title": "效果",
				"col": Color("2a5a8a")})
		out.append({"type": "text", "kind": "text", "col": Color("2a5a8a"),
				"segs": body_segs})
	# ③ 字段解释框：每个字段一个，框内「图标 名字：解释」
	for a: String in card.affixes:
		var ac := CardData.affix_colors(a)
		var col: Color = (ac[1] as Color).darkened(0.30)   # 亮色压暗，浅底上才读得清
		out.append({
			"type": "line", "kind": "affix",
			"glyph": CardData.affix_glyph(a),
			"col": col,
			"title": CardData.affix_label(a),
			"segs": [{"text": CardData.affix_label(a), "bold": true},
					{"text": "：" + CardData.affix_desc(a)}],
		})
	# R614：机制词条（「组合」）—— 和字段同一套框，但名字来自 `MECH_KEYWORDS`
	#   （按正文命中，不是 `affixes`；进 `affixes` 会被画成假 buff，R559 踩过）。
	for kw: String in card.mech_keywords():
		var kc := CardData.affix_colors(kw)
		out.append({
			"type": "line", "kind": "affix",
			"glyph": CardData.affix_glyph(kw),
			"col": (kc[1] as Color).darkened(0.30),
			"title": CardData.affix_label(kw),
			"segs": [{"text": CardData.affix_label(kw), "bold": true},
					{"text": "：" + CardData.affix_desc(kw)}],
		})
	# ④ buff 框：每种一个（附魔按用户口径也算 buff）
	if card.has_enchant():
		out.append({
			"type": "line", "kind": "enchant",
			"icon": UiAssets.enchant_icon(card.enchant),
			"col": CardData.enchant_color(card.enchant).darkened(0.12),
			"title": CardData.enchant_title(card),
			"segs": [{"text": "附魔 · " + CardData.enchant_title(card), "bold": true},
					{"text": "：" + CardData.enchant_desc(card.enchant)}],
		})
	if pl != null:
		for e: Dictionary in pl.status_entries():
			var k := str(e.get("kind", "buff"))
			out.append({
				"type": "line", "kind": "buff",
				"glyph": "up" if k == "buff" else ("down" if k == "debuff" else "dot"),
				"col": e.get("col", UiTheme.INK_600),
				"title": str(e.get("label", "")),
				"segs": [{"text": str(e.get("label", ""))}],
			})
	return out



func _draw_info_panel() -> void:
	## 左侧信息栏（悬停优先，其次选中的卡）：卡的**详细效果**。
	## 手牌卡底沉出窗口后，「程 / 速」这类小字只能在这里看全，所以这栏要写满：
	##   编号·名字 → 种类·费用·稀有度 → 数值（战场单位带当前/上限）→ 词条 →
	##   每回合行动数 → 效果正文（按面板宽度自动换行，放不下画省略号）。
	_hover_purge_stale()   # R294：手牌变了 → 先清掉过期的悬停，别让左栏停在旧卡上
	# R764 宣传录制：左栏详情（卡名 / 词条 / 效果正文）还没进 i18n，英文片里会露中文。
	# 走「没有卡」那条分支即可 —— 子节点也一并隐藏，不留残影。
	if _trailer_clean:
		_info_scroll_max_v = 0.0
		if info_clip != null:
			info_clip.visible = false
		_mention_hits.clear()
		return
	var card: CardData = null
	var pl: Placement = null
	if _hover_card != null:
		card = _hover_card
		pl = _hover_pl
	elif selection != null:
		if selection[0] == "hand":
			card = engine.state.hand[selection[1]]
		elif selection[0] == "board":
			pl = engine.state.unit_at(selection[1])
			if pl != null:
				card = pl.card
	if card == null:
		_info_scroll_max_v = 0.0
		# R422（用户报告「鼠标移开还有残留」）：明细块是 `info_clip` 子节点画的，
		# 父节点 early-return **不会**把它擦掉 —— 左栏底色 / 表头（父节点自绘）消失了，
		# 子节点里那几块「数值 / 效果」框却一直留在屏上（半透明底，糊在背景图上）。
		# 没有卡就显式隐藏；`_mention_hits` 也一起作废，否则旧卡的提及矩形还能悬停出说明。
		if info_clip != null:
			info_clip.visible = false
		_mention_hits.clear()
		return
	# R417：换了一张卡 → 滚动量归零，从左上角重新看（否则上一张卡滚到底、这张还在底）
	if card.id != _info_card_id:
		_info_card_id = card.id
		_info_scroll = 0.0
	var top := GRID_Y
	UiTheme.draw_panel_bg(self, Rect2(INFO_X, top, INFO_W, GRID_H))
	draw_rect(Rect2(INFO_X, top, INFO_W, GRID_H), UiTheme.INK_300, false, 1.0)
	# R602（用户口径「文字和外框重叠」）：`draw_panel_bg` 是**九宫格**面板，四角各占
	# 34px 的木框边饰 —— 原来内容从 +10 / +24 起，卡名与「技能 · 费用」直接压在左边框
	# 和上边框的花纹上（实测放大图：字被木框盖住一截）。内容安全区按边饰内缩。
	var left := INFO_X + 44.0
	var right := INFO_X + INFO_W - 34.0
	var inner_w := INFO_W - 78.0
	var y := top + 54.0
	# R349（用户口径）：左栏是**浅羊皮纸底**，文字一律不描边（`-1`）——
	# 小字号自动描 2~3px 会把笔画糊成一团（R309 的同一个坑，这次连正文一起清干净）。
	_draw_string_nw(_font_bold, UI_FS_CAPTION, card.card_name,
			Vector2(left, y), card.rarity_color(), -1, UiTheme.SURFACE, inner_w)
	y += 22.0
	# 费用：显示**当前实际费用**（悬停/选中手牌时套用本回合减费，低于卡面则标绿）
	var hand_idx := _hover_hand
	if hand_idx < 0 and selection != null and selection[0] == "hand":
		hand_idx = selection[1]
	var show_cost := card.cost
	var cost_low := false
	if hand_idx >= 0 and hand_idx < engine.state.hand.size() \
				and engine.state.hand[hand_idx] == card:
		show_cost = engine.cost_of(card)
		cost_low = show_cost < card.cost
	var cost_line: String = "%s · 费用 %d%s · %s" % [card.kind, show_cost,
			"（原 %d）" % card.cost if cost_low else "", card.rarity_name()]
	if card.x_cost:
		# X 费卡（流星雨）：费用随剩余费用浮动 → 左栏直接写「费用 X（X = 剩余全部费用）」
		cost_line = "%s · 费用 X（X = 剩余全部费用）· %s" % [card.kind, card.rarity_name()]
	_draw_string_nw(_font, UI_FS_MICRO, cost_line,
			Vector2(left, y), COL_COST_LOW_BG if cost_low else UiTheme.INK_600, -1,
			UiTheme.SURFACE, inner_w)
	y += 18.0
	draw_line(Vector2(left, y), Vector2(right, y), Color("cfcbc2"), 1.0)
	y += 20.0
	# R349（用户口径）：**不再单开一行「现在打出：N 点伤害」** —— 那个数改成在效果正文里
	# 内联显示（`造成 18（10＋8）点伤害`，18 醒目、算式次色），见 `CardText.inline_damage()`。
	# 数值仍与结算同源（`GameEngine.spell_now()` → `_spell_dmg()`）。
	# ⚠️ 只在**手牌**上算：费用区 / 弃牌区 / 敌方卡上算这个数没有意义。
	var now: Dictionary = {}
	if hand_idx >= 0 and hand_idx < engine.state.hand.size() \
				and engine.state.hand[hand_idx] == card:
		now = engine.spell_now(card)
		if now.is_empty():
			# R706：技能之外的**入场伤害**（土元素 `3X`）也要报「现在打出会是多少」——
			# `spell_now()` 只认技能、还被「会伤到自己 HP」的红色警告复用，不能往里塞盟友。
			now = engine.enter_damage_now(card)
	if not card.traits.is_empty():
		var tt := ""
		for t in card.traits:
			tt += (" · " if tt != "" else "") + str(t)
		_draw_string_nw(_font, UI_FS_MICRO, "词条：" + tt, Vector2(left, y),
				Color("886000"), -1, UiTheme.SURFACE, inner_w)
		y += 20.0
	# R297：**框体流**（用户口径）—— 数值两框 → 效果文本框 → 字段框 → buff 框。
	# 以前这些全是纯文本行「力量 3 生命 5 / 字段：嘲讽 · 次元 / · 护盾：免疫…」，
	# 一层层堆下来读不出结构；现在每类一个框，**框高随内容量变**（`CardInfoBoxes.box_h`）。
	var blocks := _info_blocks(card, pl, now)
	# R302：把「提及」的命中矩形交出去（悬停「素体」两个字才弹说明）。
	# 用户口径：**不要**再把摘要固定列在详情底部 —— 那块地方还给效果框 / buff 框。
	_mention_hits.clear()
	# R417：明细过长 → **滚动**而非截断「……」。视口 = 表头下方到面板底（留 26px 给提示）；
	# 整串块按 `_info_scroll` 偏移，只画落在视口里的**行**（越出表头的行由
	# `CardText.draw_wrapped_hits` 的 `min_y` 挡掉），底部画「▼ 下滑查看」。
	# ⚠️ R420：Godot 4.3 **没有** CanvasItem 级的 draw 裁剪（无 `draw_set_clip`，
	#    没有 scissor）—— 这里一律走「几何约束代替裁剪」，与 map_scene 的 §4.11 同口径。
	var blocks_top := y
	var vp_bottom := top + GRID_H - 26.0
	var avail := vp_bottom - blocks_top
	# 先量后画：max_scroll 必须在把块交给裁剪子节点**之前**算好（滚动量要跟着夹紧，
	# 否则滚过头的量会一直留着，回滚时头一段空白）。
	var content_h := CardInfoBoxes.measure(blocks, inner_w, INFO_BODY_FS)
	_info_scroll_max_v = maxf(0.0, content_h - avail)
	if _info_scroll > _info_scroll_max_v:
		_info_scroll = _info_scroll_max_v
	# 明细交给 `info_clip` 子节点画：它是唯一带 `clip_contents=true` 的节点，
	# 由它把越出视口的块 / 行**逐像素**裁掉（Godot 4 没有 CanvasItem 级的 draw 裁剪，
	# `draw_set_clip` 根本不存在 —— R420 把父节点上那句不存在的调用删了）。
	if info_clip != null:
		info_clip.visible = true
		info_clip.position = Vector2(INFO_X, blocks_top)
		info_clip.size = Vector2(INFO_W, avail)
		info_clip.render(blocks, left, inner_w, INFO_BODY_FS, _info_scroll, avail,
				_mention_hits, _info_scroll > 1.0)
	if content_h > avail:
		_draw_info_scroll_hint(top + GRID_H, false)   # 下面还有内容
	if _info_scroll > 1.0:
		# R712：滚下去之后也得告诉玩家「上面还有」—— 旧版只画了底部那一个提示，
		# 一滚到底就再没有任何回顶线索，安卓上只能靠盲试。
		_draw_info_scroll_hint(top, true)



func _info_panel_rect() -> Rect2:
	## 左栏（卡牌详情）的矩形 —— 绘制与「鼠标能不能停在上面」共用这一个口。
	return Rect2(INFO_X, GRID_Y, INFO_W, GRID_H)


func _draw_info_scroll_hint(y_anchor: float, top: bool) -> void:
	## R417：明细可滚动时的「还有内容」提示。底部 = 「▼ 下滑查看」（视口下方还有内容）；
	## 顶部 = 「▲ 上滑查看」（已经滚下去、上面还有内容）。画在裁剪区之外、面板最底边内侧，
	## 用暗底亮字药丸，在安卓 / PC 都一眼能看见。
	var cx := INFO_X + INFO_W / 2.0
	var pw := 138.0
	var ph := 20.0
	var ypos := y_anchor - (ph + 5.0) if not top else y_anchor + 5.0
	var r := Rect2(cx - pw / 2.0, ypos, pw, ph)
	var sb := StyleBoxFlat.new()
	sb.bg_color = UiTheme.PAGE_PAPER
	sb.border_color = UiTheme.ADVENTURE_BRASS
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	draw_style_box(sb, r)
	var txt := "▼ 下滑查看" if not top else "▲ 上滑查看"
	_draw_string_center(_font_bold, UI_FS_CAPTION, txt, r.get_center(),
			UiTheme.ADVENTURE_FOREST, -1)



func _draw_mention_tip() -> void:
	## R302：悬停（触屏：点住）效果文本里的「提及」→ 弹真实卡面 / 道具说明。
	## 与奖励面板 / 事件页**同一套**悬浮件（`Mention.draw_tip`：暗底 + 金边）。
	## 位置：优先贴命中矩形**右侧**，放不下换左侧，最后夹进窗口。
	var ref: Dictionary = _hover_mention if not _hover_mention.is_empty() else _mention_pin
	if ref.is_empty():
		return
	var sz := Mention.tip_size(_font, ref)
	var anchor: Rect2 = ref.get("rect", Rect2())
	var x := anchor.end.x + 10.0
	# 命中就在左栏里 → 浮窗放到左栏**右外侧**（它比左栏还宽，贴右侧会把左栏盖掉）
	if anchor.end.x <= INFO_X + INFO_W:
		x = INFO_X + INFO_W + 8.0
	if x + sz.x > WINDOW_W - 8.0:
		x = anchor.position.x - sz.x - 10.0
	x = clampf(x, 8.0, maxf(8.0, WINDOW_W - sz.x - 8.0))
	var y := clampf(anchor.position.y - 8.0, 8.0, maxf(8.0, WINDOW_H - sz.y - 8.0))
	Mention.draw_tip(self, _font, _font_bold, ref, Vector2(x, y))


func _draw_game_over() -> void:
	var win := engine.result == "胜利"
	var cx := GRID_X + GRID_W / 2
	var cy := GRID_Y + GRID_H / 2
	var col := COL_WIN if win else COL_LOSE
	UiTheme.draw_panel_bg(self, Rect2(GRID_X + 12, cy - 58, GRID_W - 24, 116))
	draw_rect(Rect2(GRID_X + 12, cy - 58, GRID_W - 24, 116), col, false, 3.0)
	_draw_string_center(_font_bold, UI_FS_HEADING, "胜  利" if win else "失  败", Vector2(cx, cy - 20), col, -1)
	_draw_string_center(_font, UI_FS_MICRO, engine.result_reason, Vector2(cx, cy + 28), UiTheme.INK_600, -1)


func _set_over_gold(total: int, parts: Array[String]) -> void:
	## R423：结算面板的金币结算行。
	## 形如「金币 ＋80（战斗 20 · 硬币 40 · 赏金猎人 20）　现有 245」——
	## 玩家一眼能看出**赏金猎人 / 硬币**这几张卡到底给了多少，而不是只看到总数变大。
	## 分项只列**实际发生过**的来源；`total <= 0` 整行不显示（败北 / 单关演示不发金币）。
	if _over_gold == null:
		return
	if total <= 0:
		_over_gold.text = ""
		_over_gold.visible = false
		return
	_over_gold.text = GameI18n.ui("reward", "REWARD_GOLD_LEGACY_SUMMARY", "金币 ＋%d（%s）　现有 %d") % [total, " · ".join(parts),
			RunState.gold]
	_over_gold.visible = true


## R542（用户报「文字超过了中间文本框的长度」）：横幅木牌 + **文字安全区**。
## 贴图 `button_forest` 是 400×92 的六边形（中间满宽、上下两端收窄），画成 350×80 之后
## 上下两端只剩 ~310 宽、约 52 高 —— 文字区按这个**最窄处**取，宁可窄一点也不探出牌子。
const BANNER_PLATE_W := 350.0
const BANNER_PLATE_H := 80.0
const BANNER_TEXT_W := 300.0
const BANNER_TEXT_H := 52.0


func _draw_banner() -> void:
	if _map_visible:
		return
	## 回合切换大字横幅：淡入 → 停留 → 上浮淡出。
	if _banner.is_empty():
		return
	var p := clampf(float(_now() - int(_banner.start)) / int(_banner.dur), 0.0, 1.0)
	var alpha: float = minf(p * 8.0, 1.0) * minf((1.0 - p) * 5.0, 1.0)
	var cx := GRID_X + GRID_W / 2
	var cy := GRID_Y + GRID_H * 0.42 - 18.0 * p
	var ribbon := UiAssets.get_tex("adventure_shared/button_forest")
	if ribbon != null:
		draw_texture_rect(ribbon, Rect2(cx - BANNER_PLATE_W / 2.0, cy - BANNER_PLATE_H / 2.0,
				BANNER_PLATE_W, BANNER_PLATE_H), false, Color(1, 1, 1, alpha))
	# R542（用户口径「文字超过了中间文本框的长度」）：文字**先折行、再缩字号**，
	# 永远落在木牌里 —— 排版规则（字号优先 / 折行 / 末行不许太短 / 兜底截断）见
	# `scripts/banner_fit.gd`，这里只管逐行居中。
	var lay: Dictionary = BannerFit.fit(_font_bold, str(_banner.text), BANNER_TEXT_W, BANNER_TEXT_H)
	var lines: Array = lay["lines"]
	var sz: int = int(lay["size"])
	var lh: float = float(lay["lh"])
	var y0: float = cy - lh * float(lines.size() - 1) * 0.5
	var txt_col := Color(1, 0.95, 0.81, alpha)
	for i in lines.size():
		_draw_string_center(_font_bold, sz, str(lines[i]), Vector2(cx, y0 + lh * float(i)), txt_col, -1)


func _draw_confetti() -> void:
	## 胜利彩带（旋转的小纸条）。
	for c: Dictionary in _confetti:
		draw_set_transform(c.pos, c.rot)
		var sz: Vector2 = c.size
		draw_rect(Rect2(-sz / 2.0, sz), c.col)
	draw_set_transform(Vector2.ZERO, 0.0)



func _zone_panel_cards() -> Array:
	## 当前打开的「区域浏览面板」里的卡（都没打开 → 空数组）。
	## 效果类面板同名合并 / 卡组面板同 id 合并：只放代表卡（与面板显示一致）。
	if _effects_visible:
		return _merged_effects(engine.state.effects).map(
				func(m: Dictionary) -> CardData: return m["card"])
	if _enemy_effects_visible:
		return _merged_effects(engine.state.enemy_effects).map(
				func(m: Dictionary) -> CardData: return m["card"])
	if _run_deck_visible:
		return _merged_deck(_run_deck_cards()).map(
				func(m: Dictionary) -> CardData: return m["card"])
	if _deck_visible:
		return _merged_deck(engine.state.deck).map(
				func(m: Dictionary) -> CardData: return m["card"])
	if _void_visible:
		return _merged_deck(engine.state.void_cards).map(
				func(m: Dictionary) -> CardData: return m["card"])
	# R301：弃牌区不再走本面板（改全屏浏览窗 `_open_discard_view()`）
	return []


func _zone_panel_counts() -> Array:
	## 与 _zone_panel_cards 平行的合并张数（弃牌区不合并 → 空数组）。
	if _effects_visible:
		return _merged_effects(engine.state.effects).map(
				func(m: Dictionary) -> int: return m["count"])
	if _enemy_effects_visible:
		return _merged_effects(engine.state.enemy_effects).map(
				func(m: Dictionary) -> int: return m["count"])
	if _run_deck_visible:
		return _merged_deck(_run_deck_cards()).map(
				func(m: Dictionary) -> int: return m["count"])
	if _deck_visible:
		return _merged_deck(engine.state.deck).map(
				func(m: Dictionary) -> int: return m["count"])
	if _void_visible:
		return _merged_deck(engine.state.void_cards).map(
				func(m: Dictionary) -> int: return m["count"])
	return []


func _merged_deck(cards: Array) -> Array:
	## 牌堆按**卡面签名**合并显示：[{card, count}]。
	## ⚠️ R207：不能只按 `id` 合并 —— 商店附魔（R181）生成的是**同 id 的独立副本**，
	##    按 id 合并会把「+10 攻击的那张」并进原卡、只留其中一个卡面，
	##    玩家在「完整卡组」里就看不见自己花钱买的附魔了（卡名一样、数值不一样）。
	## 排序用（费用, id）而非出现顺序 —— 玩家不能从面板推出抽牌顺序。
	var order: Array = []
	var by_key := {}
	for c: CardData in cards:
		var key := "%d|%d|%d|%d|%s" % [c.id, c.cost, c.power, c.health,
				",".join(c.affixes)]
		if not by_key.has(key):
			var e := {"card": c, "count": 0}
			by_key[key] = e
			order.append(e)
		by_key[key]["count"] += 1
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ca: CardData = a["card"]
		var cb: CardData = b["card"]
		if ca.cost_sort_key() != cb.cost_sort_key():
			return ca.cost_sort_key() < cb.cost_sort_key()
		if ca.id != cb.id:
			return ca.id < cb.id
		return ca.power < cb.power)
	return order


## 区域浏览面板里卡与卡的间距（R115）：卡 58×70 + 18 → 正好装下骑在框上的
## 数值（图标半径 8.5，左右各一份 = 17 ≤ 18）。绘制与悬停判定**共用**这一个常数。
## R117：卡从 58×70 长到 63×76（k = 76/70 ≈ 1.086）→ 每侧外溢 9.2×1.086 ≈ 10px。
## 18 只够 9px，抬到 20。代价是每行列数 14 → 13（卡本来就变大了，可接受）。
const ZONE_CARD_GAP := 20.0


func _zone_panel_layout(n: int) -> Dictionary:
	## 区域浏览面板的网格布局：绘制与悬停判定共用一份，改一处即可。
	## R155 分页：面板高度封顶 → 放不下的行走**翻页**（page_rows / pages）。
	## ⚠️ 不做滚动 —— Godot 4.3 画布没有裁剪，滚到一半的行会画出面板外。
	# 先按可用宽度尽量多排几列（至少 1 列），再按张数算行数
	var cols := maxi(1, int((WINDOW_W - 180.0) / (CARD_W + ZONE_CARD_GAP)))
	cols = mini(cols, maxi(n, 1))
	var rows := maxi(1, int(ceil(float(n) / float(cols))))
	var grid_w := cols * (CARD_W + ZONE_CARD_GAP) - ZONE_CARD_GAP
	var pw := minf(WINDOW_W - 80.0, grid_w + 60.0)
	# 98 = 顶部标题区（54）+ 底部翻页区（44）。R391：标题 14 → 17px、卡面上下各外溢
	# 约 10px，原来的 86 会让标题和第一行卡的徽章咬在一起（出图实测）。
	var rows_fit := maxi(1, int((WINDOW_H - 40.0 - 98.0 + ZONE_CARD_GAP) / (CARD_H + ZONE_CARD_GAP)))
	var page_rows := mini(rows, rows_fit)
	var pages := maxi(1, int(ceil(float(rows) / float(page_rows))))
	var ph := minf(WINDOW_H - 40.0, page_rows * (CARD_H + ZONE_CARD_GAP) + 98.0)
	var px := (WINDOW_W - pw) / 2
	var py := (WINDOW_H - ph) / 2
	var x0 := px + (pw - grid_w) / 2
	return {"cols": cols, "px": px, "py": py, "pw": pw, "ph": ph, "x0": x0,
			"page_rows": page_rows, "pages": pages}


func _zone_card_rect(i: int, L: Dictionary) -> Rect2:
	## 面板里第 i 张卡的矩形（悬停判定用）。R155：y 按**页内行号**算（非本页的卡落到面板外）。
	var cols: int = L["cols"]
	var row_in_page := int(i / cols) - _zone_page * int(L["page_rows"])
	return Rect2(L["x0"] + (i % cols) * (CARD_W + ZONE_CARD_GAP),
			L["py"] + 54.0 + row_in_page * (CARD_H + ZONE_CARD_GAP), CARD_W, CARD_H)


func _zone_panel_rect() -> Rect2:
	## 当前打开的区域面板外框（R155「点面板外才关闭」的判定；绘制与输入共用）。
	var L := _zone_panel_layout(maxi(_zone_panel_cards().size(), 1))
	return Rect2(L["px"], L["py"], L["pw"], L["ph"])


func _zone_close_rect() -> Rect2:
	## 面板右上「×」关闭按钮。
	var L := _zone_panel_layout(maxi(_zone_panel_cards().size(), 1))
	return Rect2(L["px"] + L["pw"] - 36.0, L["py"] + 8.0, 26.0, 26.0)


func _zone_prev_page_rect() -> Rect2:
	var L := _zone_panel_layout(maxi(_zone_panel_cards().size(), 1))
	return Rect2(L["px"] + 16.0, L["py"] + L["ph"] - 32.0, 34.0, 26.0)


func _zone_next_page_rect() -> Rect2:
	var L := _zone_panel_layout(maxi(_zone_panel_cards().size(), 1))
	return Rect2(L["px"] + L["pw"] - 50.0, L["py"] + L["ph"] - 32.0, 34.0, 26.0)


func _draw_zone_panel(title: String, cards: Array, counts: Array = []) -> void:
	## 区域浏览面板（R155 facelift）：羊皮纸 + 金边（与奖励悬浮窗同一语言）、标题栏、
	## 右上「×」、**分页**（滚轮或点 ‹ ›；旧版「点任意处关闭」改成「点面板外 / × 关闭」）。
	## 悬停任意一张 → 左侧信息栏显示它的明细（判定走 _zone_card_rect）。
	## counts 非空时与 cards 平行：>1 的在左下角画「×N」合并张数角标。
	var n := cards.size()
	var L := _zone_panel_layout(n)
	var pages: int = L["pages"]
	_zone_page = clampi(_zone_page, 0, pages - 1)   # 卡数会变 → 页码钳回合法区间
	var pw: float = L["pw"]
	var ph: float = L["ph"]
	var px: float = L["px"]
	var py: float = L["py"]
	# 面板不再压暗背景（用户要求：点开面板时后面区域不要变暗）
	UiTheme.draw_panel_bg(self, Rect2(px, py, pw, ph))
	draw_rect(Rect2(px, py, pw, ph), UiTheme.ACCENT_GOLD, false, 2.0)
	_draw_string_center(_font_bold, UI_FS_LABEL, title,
			Vector2(WINDOW_W / 2, py + 26), UiTheme.INK_800, -1)
	if pages > 1:
		_draw_string_center(_font, UI_FS_CAPTION, "第 %d/%d 页" % [_zone_page + 1, pages],
				Vector2(WINDOW_W / 2, py + ph - 15), UiTheme.INK_500, -1)
		_draw_string_center(_font_bold, UI_FS_HEADING, "<",
				_zone_prev_page_rect().get_center() + Vector2(0, 1),
				UiTheme.INK_600 if _zone_page > 0 else UiTheme.INK_300, -1)
		_draw_string_center(_font_bold, UI_FS_HEADING, ">",
				_zone_next_page_rect().get_center() + Vector2(0, 1),
				UiTheme.INK_600 if _zone_page < pages - 1 else UiTheme.INK_300, -1)
	# 右上「×」
	draw_rect(_zone_close_rect(), Color("c9bfa6"), true)
	draw_rect(_zone_close_rect(), UiTheme.INK_300, false, 1.0)
	_draw_string_center(_font_bold, UI_FS_LABEL, "×",
			_zone_close_rect().get_center() + Vector2(0, 1), UiTheme.INK_800, -1)
	if n == 0:
		return
	var page_rows: int = L["page_rows"]
	var cols: int = L["cols"]
	for i in n:
		var row_in_page := int(i / cols) - _zone_page * page_rows
		if row_in_page < 0 or row_in_page >= page_rows:
			continue
		var c: CardData = cards[i]
		var face := _zone_card_rect(i, L)
		_draw_card_face(c, face, c.health, false, false)
		_draw_counter_badge(c, face)
		if not counts.is_empty():
			_draw_count_badge(face, counts[i])


func _wrap_lines(font: Font, px: int, text: String, max_w: float) -> PackedStringArray:
	## 折行唯一口 = `TextWrap.wrap_plain`（R292）—— 以前这里是第七份「逐字累加」的
	## 私有实现，行首照样会撞标点。现在全工程共用一套规则。
	return PackedStringArray(TextWrap.wrap_plain(font, text, max_w, px))


func _relic_panel_rows() -> Array:
	## 道具面板的每行内容：[名称行, 描述折行数组, 来源色]。
	var ids := _relic_bar_ids()
	var repo := RelicRepo.load_json()
	var rows: Array = []
	for i in ids.size():
		var rel := repo.get_relic(ids[i])
		var nm := rel.relic_name if rel != null else str(ids[i])
		var desc := rel.desc_display() if rel != null else ""
		var scol := rel.badge_color() if rel != null else Color.GRAY
		var tag := rel.tag_line() if rel != null else "道具"
		# R367：已耗尽的留在列表里，名字后缀 + 标签前缀 + 色块压灰，正文补一句状态。
		var rspent := RunState.is_relic_spent(int(ids[i]))
		if rspent:
			nm += "（已耗尽）"
			tag = "已耗尽 · " + tag
			scol = Color("8a8f98")
		# R809：状态注**不再只给已耗尽的**。旧版把这段写在 `if rspent:` 里面，
		# 于是活着的 lucky 7 / 火柴在战斗内点开面板看不到倒计时；
		# 而 `map_scene._relic_panel_rows()` 一直是无条件拼 note —— 同一个名字两套口径。
		# 已耗尽时 note 本身就是「已耗尽，效果不再生效。」，与旧行为逐字一致。
		var s_note := RunState.relic_state_note(int(ids[i]))
		if s_note != "":
			desc += "  （%s）" % s_note
		# R343：名字与标签**分开画** —— 传奇道具名要单独换色，混在一整串里就得整串变金
		#（标签也跟着金，「来源 · 时机」就不好读了）。位置按名字实际宽度顺排。
		var ncol: Color = rel.name_color(Color("4a3c14")) if rel != null else Color("4a3c14")
		if rspent:
			ncol = Color("9a9488")
		rows.append(["「%s」" % nm, "（%s）" % tag,
				_wrap_lines(_font, RELIC_P_DESC, desc, RELIC_PANEL_W - 96.0), scol, ncol])
	return rows


func _relic_panel_rows_height() -> float:
	## R631：行距改走 `_relic_p_line()`（字体真实行高）—— 写死的 17px 配 13px 正文会叠字。
	var h := 0.0
	for r in _relic_panel_rows():
		h += RELIC_P_ROWH + (r[2] as PackedStringArray).size() * _relic_p_line() + 10.0
	return h


func _relic_p_line() -> float:
	## 道具面板说明行的行距（R631）。**不许写死**：字号一变，按经验值给的行距就叠字。
	## 取「字体真实行高」与「字号 × 1.3」的较大者，任何字号下都不会压到上一行。
	return maxf(_font.get_height(RELIC_P_DESC), float(RELIC_P_DESC) * 1.3)


func _draw_relic_panel() -> void:
	## 道具浏览面板：本局全部道具 + 完整说明（长描述自动折行；太多时滚轮翻动）。
	var ids := _relic_bar_ids()
	var n := ids.size()
	var pw := minf(WINDOW_W - 160.0, RELIC_PANEL_W)
	var ph := minf(WINDOW_H - 40.0, 620.0)
	var px := (WINDOW_W - pw) / 2
	var py := (WINDOW_H - ph) / 2
	var rows := _relic_panel_rows()
	var scroll_max := maxf(0.0, _relic_panel_rows_height() + 66.0 - ph)
	_relic_scroll = clampf(_relic_scroll, 0.0, scroll_max)
	# 面板不再压暗背景（用户要求：点开面板时后面区域不要变暗）
	UiTheme.draw_panel_bg(self, Rect2(px, py, pw, ph))
	draw_rect(Rect2(px, py, pw, ph), UiTheme.INK_600, false, 2.0)
	# R344：整块面板是浅底（羊皮纸），文字一律**不描边** —— 描边色是深色，
	# 描在小字号笔画外面等于给每个字套一圈灰边，13px 的说明读起来就是糊的。
	_draw_string_center(_font_bold, UI_FS_SUBHEAD,
			"我的道具（共 %d 件）" % n,
			Vector2(WINDOW_W / 2, py + 30), UiTheme.INK_800, -1)
	if n == 0:
		_draw_string_center(_font, UI_FS_BODY, "本局还没有道具",
				Vector2(WINDOW_W / 2, py + 76), UiTheme.INK_500, -1)
		return
	var y := py + 56.0 - _relic_scroll
	for r in rows:
		var name_str: String = r[0]
		var tag_str: String = r[1]
		var dlines: PackedStringArray = r[2]
		var scol: Color = r[3]
		var ncol: Color = r[4]
		var row_h: float = RELIC_P_ROWH + dlines.size() * _relic_p_line() + 10.0
		# 只画面板内可见的行（滚出面板的内容自然被面板矩形盖不住 → 手动跳过）
		# R405：只画整行都在内容区里的（旧的半行判定会让首行压在标题上，见 map_scene 同处）
		if y >= py + 52.0 and y + row_h <= py + ph - 6.0:
			draw_rect(Rect2(px + 16, y - 16, 10, row_h - 8.0), scol, true)
			_draw_string_nw(_font_bold, RELIC_P_NAME, name_str,
					Vector2(px + 36, y), ncol, -1)
			var nw: float = _font_bold.get_string_size(name_str,
					HORIZONTAL_ALIGNMENT_LEFT, -1, RELIC_P_NAME).x
			_draw_string_nw(_font_bold, RELIC_P_NAME, tag_str,
					Vector2(px + 36 + nw + 6.0, y), Color("4a3c14"), -1)
			for d_i in dlines.size():
				_draw_string_nw(_font, RELIC_P_DESC, dlines[d_i],
						Vector2(px + 36, y + RELIC_P_ROWH - 8.0 + d_i * _relic_p_line()),
						UiTheme.INK_600, -1)
		y += row_h


## 道具悬浮说明面板的排版常量（R107）：四周留白一致，每行基线取**行槽中心**，
## 于是文字块上下留白相等。原来「首行基线写死 y+22、面板高 = 24 + 18n」是贴顶的
## （上 ~6px / 下 ~17px），配合折行处行首多出的空格，看着就是「说明文字错位」。
const RELIC_TIP_W := 480.0
const RELIC_TIP_PAD := 12.0
const RELIC_TIP_SIZE := 13
const RELIC_TIP_SIZE_MIN := 10
const RELIC_TIP_LINE := 18.0


## R719：道具浮动说明「值不值得画」的**唯一判据**（纯函数，headless 直接喂）。
##
## 店长报过「回合结束上面挂着一个空框」：`_hover_relic_tip` 还是空串时，旧版无条件
## 往下画 —— `TextWrap.wrap_plain("")` 给回 `[""]`（1 行空白），于是
## `h = PAD*2 + 1*lh` 正好一行高，画出来就是**有金边、一个字都没有**的空框，
## 位置又恰好落在道具栏上方 10px（压着「回合结束」按钮）。R668 补了输入判空之后
## 不再出现；这里再把判据放到**可见字符**这一层，堵住同类复发。
##
## 为什么不写成 `tip.strip_edges().is_empty()`：`strip_edges()` 去的是 Unicode
## 「空白」，而零宽空格 U+200B / 零宽连接符 U+200D / BOM U+FEFF 都是**格式字符**，
## 不算空白、拦不住 —— 它们折完同样是「有长度、没墨迹」的一行。所以这里直接问
## 「有没有一个能看见的字符」，**判输出，不判输入**（与 R718 的
## `CardText.segments_plain(...).strip_edges()` 同一口径）。
static func relic_tip_visible_text(tip: String) -> bool:
	# R723：判零宽/不可见字符必须比**码点**（int），不能比字符串字面量。
	# 实测：导出包（binary tokens）里这行的 `"\ufeff"` 常量对不上 —— 编辑器里正常、
	# 打包后 `relic_tip_visible_text("\ufeff")` 却返回 true，害得发布自检唯一一条红。
	# 同一条比较写在普通脚本里是对的，只有这个超长脚本踩到；比 int 则两边一致。
	for i in tip.length():
		var code := tip.unicode_at(i)
		if code == 0x200b or code == 0x200c or code == 0x200d or code == 0xfeff:
			continue
		var ch := tip[i]
		if not ch.strip_edges().is_empty():
			return true
	return false


func _draw_relic_tip_panel() -> void:
	## 道具悬停说明：浮动折行面板（长描述如「叠加态的鸭」不溢出）。
	if not relic_tip_visible_text(_hover_relic_tip):
		return
	## 位置优先贴在道具栏上方；上方放不下就翻到下方。两个轴都夹进窗口内。
	##
	## R631（用户口径「暗影斗篷看不到力量 -1」「描述超过格子」）修掉两个硬伤：
	##   ① 以前每行是 `draw_string(..., width = inner, ...)` —— draw_string 的 width
	##      **不只是对齐宽度，超出部分会被直接裁掉**。折行时贴在右边界的那一小段
	##      （幻影斗篷的「力量 -1」正好卡在那儿）整块消失，玩家永远读不到。
	##      现在 width 一律传 -1（不裁），「每行不超宽」由折行 + 安全余量保证。
	##   ② 面板高 = 行数 × 固定行距，没有上限 —— 长描述会一路顶到窗口外。
	##      现在先按「道具栏上方 / 下方各自能腾出的高度」取大的那侧，放不下
	##      先缩字号（13 → 10），缩到底仍放不下才按高度截断补「…」。
	var w := RELIC_TIP_W
	var inner := w - RELIC_TIP_PAD * 2.0
	var z := _relic_zone_rect()
	var x: float = clampf(z.position.x + z.size.x - w, 8.0, maxf(8.0, WINDOW_W - w - 8.0))
	# 两个候选位置各自能腾出的高度（贴着窗口内边距 8）
	var room_up: float = z.position.y - 10.0 - 8.0
	var room_dn: float = WINDOW_H - (z.position.y + z.size.y + 10.0) - 8.0
	var max_h: float = minf(WINDOW_H - 16.0, maxf(room_up, maxf(room_dn, 60.0)))
	var fs := RELIC_TIP_SIZE
	var lines := CardFace.wrap_text(_font, _hover_relic_tip, inner, fs)
	var lh: float = maxf(_font.get_height(fs), float(fs))
	while fs > RELIC_TIP_SIZE_MIN:
		if RELIC_TIP_PAD * 2.0 + lines.size() * lh <= max_h:
			break
		fs -= 1
		lines = CardFace.wrap_text(_font, _hover_relic_tip, inner, fs)
		lh = maxf(_font.get_height(fs), float(fs))
	# 缩到下限仍超高 → 按可用高度截断（末行补「…」），绝不画到窗口外
	var max_lines: int = maxi(1, int(floor((max_h - RELIC_TIP_PAD * 2.0) / lh)))
	if lines.size() > max_lines:
		var keep: Array[String] = []
		for li in max_lines:
			keep.append(lines[li])
		keep[max_lines - 1] = CardFace.ellipsize(_font,
				keep[max_lines - 1] + "…", inner, fs)
		lines = keep
	# R719：折完再判一次（双保险）—— 输入那关没拦住的不可见字符，到这里一定现形。
	# 拼回去仍然凑不出一个可见字符，就整块不画：宁可什么都不显示，也不留一个只有
	# 金边的空框（那个框会正好压住「回合结束」按钮，看着像界面坏了）。
	var flat := ""
	for ln in lines:
		flat += ln
	if not relic_tip_visible_text(flat):
		return
	var h: float = RELIC_TIP_PAD * 2.0 + lines.size() * lh
	var y: float = z.position.y - h - 10.0
	if y < 8.0:
		y = z.position.y + z.size.y + 10.0
	y = clampf(y, 8.0, maxf(8.0, WINDOW_H - h - 8.0))
	draw_rect(Rect2(x, y, w, h), Color(0.10, 0.11, 0.15, 0.95), true)
	draw_rect(Rect2(x, y, w, h), UiTheme.ACCENT_GOLD, false, 1.2)
	for li in lines.size():
		# 行槽 = [y+pad + li*lh, +lh]，基线取槽中心下方 0.36em（与 _draw_string_center 同约定）
		var by: float = y + RELIC_TIP_PAD + lh * (float(li) + 0.5) + fs * 0.36
		draw_string(_font, Vector2(x + RELIC_TIP_PAD, by), lines[li],
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color("f0ead8"))


func _tool_tip_anchor_slot() -> int:
	## R782：工具说明面板**此刻该显示哪个槽**（-1 = 不显示）——绘制与回归共用的唯一判据。
	## ① 上膛期优先：安卓没有 hover 事件，「点一下」就是「我要看这个工具」；
	##    电脑端上膛后同样一直显示，直到用掉 / 丢掉 / 2.6 秒过期。
	## ② 否则看鼠标悬停的槽（电脑端）。
	if _tool_use_arm >= 0 and _tool_use_arm < RunState.TRAP_SLOTS \
			and Time.get_ticks_msec() <= _tool_use_until:
		return _tool_use_arm
	if _tool_tip_slot >= 0 and _tool_tip_slot < RunState.TRAP_SLOTS:
		return _tool_tip_slot
	return -1


func _draw_tool_tip_panel() -> void:
	## R782：工具槽的完整效果说明（用户口径「工具栏看不到工具的效果描述」）。
	## 版式与 `_draw_relic_tip_panel()` 共用同一套常量与折行，锚点换成**槽左侧**，
	## 并且让开按钮栏 —— 按钮栏画在独立高层 CanvasLayer 上，压在它下面会被整块盖住。
	var slot := _tool_tip_anchor_slot()
	if slot < 0:
		return
	var tid := RunState.trap_at(slot)
	if tid <= 0:
		return
	var td: TrapData = TrapRepo.load_json().get_trap(tid)
	if td == null:
		return
	var sr := _trap_slot_rect(slot)
	var w := 400.0
	var inner := w - RELIC_TIP_PAD * 2.0
	# 右缘：上膛时让开按钮栏（它开在槽左侧），否则只让开槽本身。
	var armed: bool = _tool_use_arm >= 0 and slot == _tool_use_arm \
			and Time.get_ticks_msec() <= _tool_use_until
	var right: float = sr.position.x - TOOL_BAR_OFFSET
	if armed:
		var bar: Rect2 = _tool_bar_layout(slot)["bar"]
		right = bar.position.x - TOOL_BAR_GAP
	var x: float = clampf(right - w, 8.0, maxf(8.0, WINDOW_W - w - 8.0))
	var fs := RELIC_TIP_SIZE
	var lines: Array[String] = ["「%s」" % td.trap_name]
	for ln in CardFace.wrap_text(_font, td.desc, inner, fs):
		lines.append(ln)
	var lh: float = maxf(_font.get_height(fs), float(fs))
	var max_h: float = WINDOW_H - 16.0
	while fs > RELIC_TIP_SIZE_MIN \
			and RELIC_TIP_PAD * 2.0 + float(lines.size()) * lh > max_h:
		fs -= 1
		lines = ["「%s」" % td.trap_name]
		for ln in CardFace.wrap_text(_font, td.desc, inner, fs):
			lines.append(ln)
		lh = maxf(_font.get_height(fs), float(fs))
	var h: float = RELIC_TIP_PAD * 2.0 + float(lines.size()) * lh
	var y: float = clampf(sr.position.y, 8.0, maxf(8.0, WINDOW_H - h - 8.0))
	draw_rect(Rect2(x, y, w, h), Color(0.06, 0.07, 0.10, 0.96), true)
	draw_rect(Rect2(x, y, w, h), Color("ffd76a"), false, 1.6)
	for li in lines.size():
		var by: float = y + RELIC_TIP_PAD + lh * (float(li) + 0.5) + fs * 0.36
		if li == 0:
			draw_string(_font_bold, Vector2(x + RELIC_TIP_PAD, by), lines[li],
					HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color("ffe6a2"))
		else:
			draw_string(_font, Vector2(x + RELIC_TIP_PAD, by), lines[li],
					HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color("f0ead8"))


func _draw_log_panel() -> void:
	## 对局记录面板：覆盖左侧信息栏区域，显示引擎日志尾部。
	var rect := Rect2(INFO_X, GRID_Y, INFO_W, GRID_H)
	draw_rect(rect, Color("2b2b2b"))
	draw_rect(rect, UiTheme.INK_300, false, 1.0)
	_draw_string_nw(_font_bold, UI_FS_CAPTION, "对局记录（L 关闭）",
			Vector2(INFO_X + 10, GRID_Y + 18), Color("f0f0f0"), -1)
	var lines := engine.log
	var lpx: int = UI_FS_MICRO
	var max_w := INFO_W - 20.0
	var show := mini(lines.size(), 21)
	var y := GRID_Y + 44.0
	for i in range(lines.size() - show, lines.size()):
		var t := str(lines[i])
		# ⚠️ 原来写死「超过 28 个字就截」—— 那是按 10px 量出来的经验值。字号涨到 13 之后
		#    28 个汉字 ≈ 364px，比左栏还宽，会直接糊到棋盘上。改成**按实际宽度**截。
		if _font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, lpx).x > max_w:
			while t.length() > 1 and _font.get_string_size(t + "…",
					HORIZONTAL_ALIGNMENT_LEFT, -1, lpx).x > max_w:
				t = t.substr(0, t.length() - 1)
			t += "…"
		_draw_string_nw(_font, UI_FS_MICRO, t, Vector2(INFO_X + 8, y), Color("d8d8d8"), -1)
		y += 21.0


# ------------------------------------------------------------ 每帧刷新工具栏文字

func _process(delta: float) -> void:
	_advance_clock(delta)   # R388：演出时钟（敌方回合窗口里按倍速走）
	# R281：卡名超宽时是**横向滚动**的 —— 需要连续重绘才会动。
	# 自持循环：`_draw_name_marquee()` 记时刻 → 这里看到 → 请求下一帧 → 继续画。
	if CardFace.scrolling_recent():
		queue_redraw()
	if _demo_tip_text != "":
		_hover_relic_tip = _demo_tip_text   # 演示：合成鼠标移动会清提示 → 每帧重设
	if _demo_hover_idx >= 0 and engine != null \
			and _demo_hover_idx < engine.state.hand.size():
		_hover_hand = _demo_hover_idx          # 演示：左栏信息面板常驻显示这张卡
		_hover_card = engine.state.hand[_demo_hover_idx]
		_hover_pl = null
	if engine == null:
		return
	_tutorial_poll()          # R744：新手教程（绑初次体验，不绑关卡）
	_tick_bubbles()          # R386：对话气泡推进（演完回收 / 接队列）
	if "--bubbles" in _demo_args and _bubbles.is_empty():
		_demo_bubbles(false)  # 演示循环播：任何 --shotframe 都截得到
	# R186：触屏长按到时 → 右键等价（放弃取牌 / 取消专注 / 取消选中）。
	# 同时摘掉待结算的左键按下 —— 否则松手时模拟鼠标会补发一发左键点击。
	_sync_pick()
	# R695：丢弃工具的「上膛」过期就熄掉（2.6 秒内不再点同一个 × 就不丢）。
	if _trap_discard_arm >= 0 and Time.get_ticks_msec() > _trap_discard_until:
		_trap_discard_arm = -1
		queue_redraw()
	if _tool_use_arm >= 0 and Time.get_ticks_msec() > _tool_use_until:
		_tool_use_arm = -1      # R752：使用上膛同样会过期
		queue_redraw()
	# 演示：选卡页一展开就补一次预选（一次性；出图能看到「选中金框 + 描述条」）。
	if _demo_pick_sel >= 0 and _pick != null and _pick.visible and _pick.is_picking():
		_pick._toggle(_demo_pick_sel)
		_demo_pick_sel = -1
	# R712：左栏（卡牌详情）里按住**不是**长按 —— 那里「按住」是「拖着看长文本」的手势。
	# 安卓上没有滚轮，玩家想看启示者那种七八行的效果只能按住往上滑；旧版按住 500ms 就
	# 转成右键 → `_on_right_click()` → `_clear_selection()` → 选中一清，面板当场消失，
	# 表现成「一碰详情就关、长文本根本看不了」。这里先把计时作废，别的长按场景不受影响。
	if _lp_active and _info_panel_rect().has_point(_lp_pos):
		_lp_active = false
	if _lp_active and not _lp_fired and _drag_idx < 0 and _trap_drag_slot < 0 and not _grid_dragging \
			and (_pick == null or not _pick.visible) and _now() - _lp_t0 >= LP_MS:
		_lp_fired = true
		_lp_active = false
		_press_idx = -1
		_grid_drag_arm = false
		_on_right_click()
		queue_redraw()
	if _shot_pending:
		_demo_tick()
	if _net_mode:
		_net_poll(delta)
	_grid_intro_tick(delta)         # R136/R146：开场巡场（自己半场 → 对方半场放大 → 拖回我方）
	# R357：转阶段特效到点 → **这时候才换卡面**（用户口径：特效动画播完再改卡面）。
	if not _rev_fx.is_empty() and _now() >= int(_rev_fx.start) + int(_rev_fx.dur):
		_rev_face_phase = maxi(_rev_face_phase, _rev_fx_phase)
		# R364：阶段曲与卡面**同一帧**换。提前进来会抢在屏幕特效之前，拖后又和
		# 「第 N 阶段」横幅错开 —— 这一帧正是「转阶段真正落地」的时刻。
		Bgm.play_battle(GameLevels.TIER_BOSS, "boss_revelator", _rev_face_phase)
		_rev_fx = {}
		_rev_fx_phase = 0
		queue_redraw()
	# R710：换卡落位那一刻在状态条点名新效果 —— 槽位只有 76x52，字塞不进右栏，
	# 而「更新了什么」必须有一处文字落点（店长口径：效果更新不明显）。
	if not _ee_swap.is_empty() and not bool(_ee_swap.get("said", false)):
		if ee_swap_stage(_ee_swap, _now()) == "land":
			_ee_swap["said"] = true
			var es_nm := ""
			if repo != null:
				var es_c: CardData = repo.get_card(int(_ee_swap.get("new_id", 0)))
				if es_c != null:
					es_nm = es_c.card_name
			if es_nm != "":
				_say("✦ 敌方效果更新：%s" % es_nm)
	# R356：转阶段的「重新弹出敌方效果」到点了 —— 横幅 / 爆点这时候已经演完。
	if _ee_popup_at > 0 and _now() >= _ee_popup_at:
		_ee_popup_at = 0
		_maybe_open_enemy_effect_popup()
	# R215：开场弹窗**不点也会关** —— 5 秒到点自动收起（倒计时由这里逐帧推进重绘）。
	if _ee_popup:
		if ee_popup_expired():
			_ee_popup = false
		queue_redraw()
	# R77：鸭语耳环逐张出牌 —— 放在 _tick_anims 之前，优先把「下一张」推出去，
	# 这样同一帧里刚出的牌动画能立刻开始播。
	var earring_busy := _tick_earring_autoplay()
	var anim_busy := _tick_anims()
	# R646：元素入场 —— **首段**照旧等别的演出清场；这批一旦开跑，后续段只受
	# `PRIMAL_LAUNCH_GAP_MS` 约束，不再看 `anim_busy`（那时 busy 里有一半就是这批元素段
	# 自己造成的，等它等于永远不发下一段）。
	if engine.has_pending_primal_effects():
		var batch_running := not _primal_fx.is_empty() or engine.has_active_primal()
		if batch_running or not anim_busy:
			_start_primal_hit()
		anim_busy = engine.has_pending_primal_effects()
	# R388：敌方演出窗口的收尾 —— AI 停了、动画也播完了才回 1×。
	# 不等这一步的话，最后一击的击破 / 飘字会被「已经轮到我方」砍回半速。
	if _foe_phase and _ai_timer.is_stopped() and not anim_busy and _delayed.is_empty() \
			and (engine == null or engine.over or engine.current_side == GameEngine.SIDE_SELF):
		_foe_phase = false
	# R477（用户口径）：**不再按回合落盘**。以前这里每到一个我方回合就把整份局面
	# 写进存档，于是「继续游戏」有时回到开打前（第一回合还没演完）、有时回到战斗中
	# 间（已演完的那一刻），同一个操作两种结果。现在续档一律回到这一场开打之前。
	if _tick_cues(delta):
		queue_redraw()   # R288：通用演出 / 镜头补间进行中
	_hand_sync()          # R151 P0-1/2：手牌差异 → 抽牌飞入 / 弃牌·消耗飞出
	_energy_tick()        # R151 P0-3：费用变化量飘字
	# R151 P1-6/7：回合归属 —— 敌方回合手牌下沉 +6 / 暗罩 0.22；我方回合上浮 −3 / 无罩（~150ms 缓动）
	var turn_foe: bool = engine.current_side != GameEngine.SIDE_SELF and not engine.over
	_hand_turn_dy = lerpf(_hand_turn_dy, 6.0 if turn_foe else -3.0, minf(1.0, delta * 8.0))
	_turn_dim = lerpf(_turn_dim, 0.22 if turn_foe else 0.0, minf(1.0, delta * 8.0))
	if not _hand_fly.is_empty():
		var n3 := _now()
		_hand_fly = _hand_fly.filter(func(f): return n3 - int(f.start) < int(f.dur))
		if not _hand_fly.is_empty():
			queue_redraw()  # 手牌飞行动画播放中
	if not _lone_fx.is_empty():
		var n5 := _now()
		_lone_fx = _lone_fx.filter(func(f): return n5 - int(f.start) < int(f.dur))
		if not _lone_fx.is_empty():
			queue_redraw()  # R625：独行吞卡演出播放中
	if UiRoll.rolling("energy") or UiRoll.rolling("hp_self") or UiRoll.rolling("hp_opp") \
			or UiRoll.rolling("opp_energy") or UiRoll.rolling("hp_self_bar") \
			or UiRoll.rolling("hp_opp_bar"):
		queue_redraw()      # P0-3：数字滚动中
	if anim_busy:
		queue_redraw()  # 动画播放中逐帧重绘
	if earring_busy:
		queue_redraw()
	# R180：脉冲动画统一**节流重绘**（_pulse_redraw 每 PULSE_FRAME_MS 才真正 queue_redraw）。
	# 原来这 9 个 _board_has_* 每个都逐帧 queue_redraw，且 _board_has_actable()（己方回合恒真）
	# 单独就能让整个场景每帧全量 _draw —— 安卓 GL Compatibility 上这是「越打越卡」的主因。
	if _now() >= _pulse_redraw_at and (_board_has_taunt() or _board_has_frozen() or _board_has_sleep() \
			or _board_has_fuse() or _board_has_shield() or _board_has_activatable() \
			or _board_has_actable() or _cancel_armed \
			or (engine != null and _board_has_pulsing_field()) \
			or _relic_bar_lit() \
			or _end_turn_ready()):         # R391：大按钮的金晕要呼吸（同一口节流）
		_pulse_redraw()
	if not _confetti.is_empty():
		if _tick_confetti(delta):
			queue_redraw()
		else:
			_confetti.clear()
			queue_redraw()
	if not _banner.is_empty():
		if _now() - int(_banner.start) < int(_banner.dur):
			queue_redraw()
		else:
			_banner = {}
	# R367：**败北立刻记账**（幂等）—— 面板要等演出播完才弹，但「输」在 `engine.over`
	# 那一刻就已经定了；记录不能跟着面板一起等（否则这期间的退出会变成「中断」）。
	if engine.over and not _over_shown and engine.result != "胜利":
		_record_defeat()
	# 结算面板：等所有攻击/命中/击破/飘字等动画特效播完后再弹出。
	if engine.over and not _over_shown and not anim_busy:
		_show_over(engine.result == "胜利")
	if _r363_trace:
		_r363_trace_tick()
	if _r360_probe:
		_r360_probe_tick()
	if _r361_probe:
		_r361_probe_tick()
	# 地图总览的「下一步可走」绿环 / 棋盘双箭头呼吸脉动 → 同走脉冲节流（R180）。
	if _map_visible or _grid_scrollable():
		_pulse_redraw()
	if not _tutorial_finished:
		_tut_poll()
	if _net_mode:
		if engine.over:
			turn_label.text = GameI18n.ui("battle", "BATTLE_TURN_OVER", "对局结束")
		elif engine.current_side == GameEngine.SIDE_SELF:
			turn_label.text = GameI18n.ui("battle", "BATTLE_TURN_SELF", "我方回合 · 第 %d 回合") % engine.turn_number
		else:
			turn_label.text = GameI18n.ui("battle", "BATTLE_TURN_NET_OPPONENT", "%s 行动中") % NetSession.opp_name
	elif engine.current_side == GameEngine.SIDE_SELF and not engine.over:
		turn_label.text = GameI18n.ui("battle", "BATTLE_TURN_SELF", "我方回合 · 第 %d 回合") % engine.turn_number
	elif engine.over:
		turn_label.text = GameI18n.ui("battle", "BATTLE_TURN_OVER", "对局结束")
	else:
		turn_label.text = GameI18n.ui("battle", "BATTLE_TURN_OPPONENT", "对手回合")
	# R155/R156：顶栏血量条改自绘（图标 + 滚动数字），这里只触发重绘 + 维护按钮禁用态
	var strip := [_show_hp("hp_self", engine.state.hp_self), engine.state.max_hp_self,
			_show_hp("hp_opp", engine.state.hp_opponent), engine.state.max_hp_opponent, engine.enemy_hp_infinite]
	var rolling := UiRoll.rolling("hp_self_bar") or UiRoll.rolling("hp_opp_bar")
	if strip != _strip_values or rolling or _strip_was_rolling:
		_strip_values = strip
		hp_strip.queue_redraw()
	_strip_was_rolling = rolling
	# R207：顶栏「卡组」看的是**完整卡组** → 本场牌堆抽空也不该变灰（整副牌还在）
	var has_any_deck := RunState.run_active and not RunState.deck_ids.is_empty()
	if not has_any_deck and engine != null and (not _standalone_deck.is_empty() or not engine.state.deck.is_empty()):
		has_any_deck = true
	deck_btn.disabled = not has_any_deck and not _run_deck_visible
	map_btn.disabled = not _mapview_available()
	# R602：顶栏状态是「一行 + 固定 180px 宽」，长消息原来直接省略尾部。
	# 先缩字号（17→11）把整句塞进去，缩到底仍不够才由 Label 的 overrun 省略。
	var shown_status := "" if _trailer_clean else GameI18n.source(status_text)
	if status_label.text != shown_status or not status_label.clip_text:
		status_label.tooltip_text = shown_status
		UiTheme.autoshrink_label(status_label, shown_status, 17, 10, Vector2(180.0, 28.0))


func _draw_effect_thumbnail(card: CardData, rect: Rect2, count := 1, show_counter := false) -> void:
	# A compact framed portrait and a separate, unbacked numeric column.
	var frame := Rect2(rect.position + Vector2(0, 4), Vector2(44, 44))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("e8dfc9")
	sb.border_color = Color("68755c")
	sb.set_border_width_all(4)
	sb.set_corner_radius_all(5)
	draw_style_box(sb, frame)
	draw_rect(frame.grow(-4), Color("bda575"), false, 1)
	var picture := frame.grow(-5)
	var art := CardFace.art_for(card.pic_id())   # R637：产物 id 归 0，取图认 pic_id
	if art != null:
		var ts := art.get_size()
		var side := minf(ts.x, ts.y)
		draw_texture_rect_region(art, picture, Rect2((ts - Vector2.ONE * side) / 2, Vector2.ONE * side))
	else:
		for line in 2:
			_draw_string_center(_font_bold, 12, card.card_name.substr(line * 2, 2), picture.get_center() + Vector2(0, -7 + line * 14), Color("52634c"), -1)
	var left := engine.effect_counter(card) if show_counter else -1
	var labels: Array[String] = []
	if count > 1:
		labels.append("×%d" % count)
	if left >= 0:
		labels.append("余%d" % left)
	for i in labels.size():
		var px := 14
		while px > 9 and _font_bold.get_string_size(labels[i], HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > 29:
			px -= 1
		var y := 26.0 if labels.size() == 1 else 17.0 + i * 20.0
		_draw_string_center(_font_bold, px, labels[i], rect.position + Vector2(61, y), Color("4d5943"), -1)


# Elemental entry VFX: rules resolve at contact, next hit waits for all aftermath.
## R646：同一批里前一段还在演，后一段已经在飞（间隔 `PRIMAL_LAUNCH_GAP_MS`）——
## 所以这里存的是**多条时间线**，不是单槽。每段自带 id / start / land / end。
var _primal_fx: Array = []
var _primal_landing := false
var _primal_hit_ms := 520           # 最近落地那一段的爆发时长（飘字停留 / verify 读它）
var _primal_seq := 0                # 段序号：`_delayed` 靠它认领自己那一段
var _primal_next_at := 0            # 下一段最早可发射的时刻（70ms 节流）
var _primal_tex_earth: Texture2D = preload("res://assets/fx/fx_primal_earth.png")
var _primal_tex_fire: Texture2D = preload("res://assets/fx/fx_primal_fire.png")
## R758：常数测量员（9260）的「计量」贴图 —— 金色刻度环，与土 / 火同尺寸同用法。
var _primal_tex_survey: Texture2D = preload("res://assets/fx/fx_survey_beam.png")

func _primal_seg(id: int) -> Dictionary:
	## 按序号找还在播的那一段（`primal_land` / `primal_end` 到点时用）。
	if id < 0:
		return {}
	for seg: Dictionary in _primal_fx:
		if int(seg.id) == id:
			return seg
	return {}

func _start_primal_hit() -> void:
	var n := _now()
	if n < _primal_next_at:
		return                      # 距上一段发射还没到 70ms
	if not engine.can_launch_primal_next():
		return                      # 火元素这类「发射时才挑目标」的段必须等前一段落地
	var hit := engine.next_primal_hit()
	if hit.is_empty():
		return
	var fast := int(hit.count) > 6
	var travel := 160 if fast else 340
	_primal_hit_ms = 240 if fast else 520
	_primal_seq += 1
	var seg := hit.duplicate()
	seg["id"] = _primal_seq
	seg["start"] = n
	seg["land"] = n + travel
	seg["end"] = n + travel + _primal_hit_ms
	_primal_fx.append(seg)
	_primal_next_at = n + PRIMAL_LAUNCH_GAP_MS
	_delayed.append({"at": n + travel, "kind": "primal_land",
			"data": {"id": _primal_seq}})
	_delayed.append({"at": n + travel + _primal_hit_ms, "kind": "primal_end",
			"data": {"id": _primal_seq}})
	queue_redraw()

func _draw_primal_fx() -> void:
	if _primal_fx.is_empty():
		return
	var n := _now()
	for seg: Dictionary in _primal_fx:
		_draw_primal_seg(seg, n)

func _draw_primal_seg(f: Dictionary, n: int) -> void:
	var dst := _cell_center(f.cell)
	var src: Vector2i = f.src
	var origin := _cell_center(src) if src.x >= 0 else dst + Vector2(0, -120)
	var src_name := str(f.source)
	var fire := src_name == "火元素"
	# R758：常数测量员走第三张图（金色刻度环）—— 与土 / 火共用同一条分段投射通道，
	# 只在「画哪张图 / 落地圈怎么转」上分开，不另起一套动画（否则三段时序要各写一遍）。
	var survey := src_name == GameEngine.SURVEYOR_NAME
	var tex := _primal_tex_earth
	if fire:
		tex = _primal_tex_fire
	elif survey:
		tex = _primal_tex_survey
	if n < int(f.land):
		var t := clampf(float(n - int(f.start)) / float(int(f.land) - int(f.start)), 0.0, 1.0)
		var pos := origin.lerp(dst, t)
		pos.y -= sin(t * PI) * (45.0 if fire else 12.0)
		if survey:
			# 「计量」的读法：一圈扫过去的表盘 —— 起始角随时间转，玩家看得出它在「读」。
			var spin := float(n - int(f.start)) * 0.008
			draw_arc(dst, 30.0, spin, spin + TAU * 0.72, 28,
					Color(1.0, 0.85, 0.45, 0.65), 2.0)
			draw_arc(dst, 20.0, - spin * 1.6, - spin * 1.6 + TAU * 0.5, 20,
					Color(1.0, 0.92, 0.62, 0.45), 1.5)
		else:
			draw_arc(dst, 28.0, 0, TAU, 32, Color(1, 0.7, 0.3, 0.6), 2.0)
		draw_texture_rect(tex, Rect2(pos - Vector2(30, 38), Vector2(60, 60)), false)
	else:
		var seg_ms := maxf(float(int(f.end) - int(f.land)), 1.0)
		var t := clampf(float(n - int(f.land)) / seg_ms, 0.0, 1.0)
		var size := Vector2(125, 140) * (0.65 + 0.35 * minf(t * 5.0, 1.0))
		draw_texture_rect(tex, Rect2(dst + Vector2(-size.x / 2.0, -size.y * 0.72), size), false, Color(1, 1, 1, 1.0 - t))
# ------------------------------------------------------------ R744：新手教程（绑初次体验）
#
# 与上面 `_tut_*` 那一套（按关卡挂、当前全休眠）**互不相干**：那套的判据写在
# `game_levels` 的 `tutorial` 数组里；这套的判据是玩家档案里的「看过没」，
# 所以同一段教程在任何关卡、任何职业下都只讲一次。
# 文案在 `tutorial_script.gd`，绘制在 `tutorial_overlay.gd`，这里只负责
# 「什么时候弹」和「高亮哪儿」。

var _tut_poll_t := 0.0                  # 工具类教程的轮询节流（要读 traps.json，别每帧读）
var _tut_trap_cache: TrapRepo = null
var _tutshot_page := 0                      # 出图验收用：直接停在第 N 页
var _tutshot_id := ""                       # 出图验收用：强制弹某一条教程


func tutorial_cue_rects(cue: String) -> Array:
	## 语义名 → **屏幕坐标**矩形。教程弹层是 CanvasLayer，坐标是屏幕坐标；
	## 这里的棋盘 / 手牌矩形都是 1280 舞台内的本地坐标，所以统一加 `position`。
	## HP 条例外：它挂在上层 HUD 的 CanvasLayer 里，`get_global_rect()` 已是屏幕坐标。
	var out: Array = []
	if engine == null:
		return out
	var off := position
	match cue:
		"hand":
			for i in mini(engine.state.hand.size(), 8):
				out.append(_tut_screen(_hand_rect(i), off))
		"hand_ally":
			for i in engine.state.hand.size():
				if out.size() >= 8:
					break
				var k: String = str(engine.state.hand[i].kind)
				if k == "盟友" or k == "工事":
					out.append(_tut_screen(_hand_rect(i), off))
		"cost":
			out.append(_tut_screen(Rect2(COST_X, COST_Y, TAP_W + 12.0, ENERGY_H), off))
		"hp":
			if hp_strip != null:
				out.append(hp_strip.get_global_rect().grow(4.0))
		"enemies":
			out.append(_tut_screen(Rect2(GRID_X, GRID_Y, GRID_W, 3.0 * CELL), off))
		"board_own":
			var h := minf(3.0 * CELL, GRID_H - 3.0 * CELL)
			out.append(_tut_screen(Rect2(GRID_X, GRID_Y + 3.0 * CELL, GRID_W, h), off))
		"tool_bar":
			var r := _trap_slot_rect(0)
			if RunState.TRAP_SLOTS > 1:
				r = r.merge(_trap_slot_rect(RunState.TRAP_SLOTS - 1))
			out.append(_tut_screen(r.grow(6.0), off))
	return out


static func _tut_screen(r: Rect2, off: Vector2) -> Rect2:
	return Rect2(r.position + off, r.size)


func _tutorial_poll() -> void:
	## 每帧调一次，很便宜：基础教程只在「第一回合 + 玩家回合 + 手里有牌」时讲
	##（否则会抢在发牌动画之前弹，对话框压在还没出现的手牌上）。
	## 工具类每 0.4 秒才查一次 —— 它要读 traps.json。
	if (_shot_pending and not ("--tutdemo" in _demo_args)) \
			or TutorialDirector.busy(self):
		return
	# 出图验收（--tutdemo）：**不暂停整棵树** —— 战斗页的截图按「第 N 帧」触发，
	# 树一停帧号就不走了，截不到。
	var still := _shot_pending
	if still and _tutshot_id != "":
		var fp := TutorialScript.pages(_tutshot_id)
		if not fp.is_empty():
			TutorialOverlay.play(self, fp, Callable(), false)
			return
	if engine.turn_number <= 1 and engine.current_side == GameEngine.SIDE_SELF \
			and not engine.state.hand.is_empty():
		var pages := TutorialScript.pages(TutorialScript.ID_BATTLE_BASIC)
		if _tutshot_page > 0:
			TutorialOverlay.play(self, pages.slice(_tutshot_page - 1), Callable(), not still)
			return
		if still:
			TutorialOverlay.play(self, pages, Callable(), false)
			return
		if TutorialDirector.play(self, TutorialScript.ID_BATTLE_BASIC) != null:
			return
	if TutorialScript.unseen(TutorialScript.ID_BATTLE_ALLY) and _tut_hand_has_ally():
		TutorialDirector.play(self, TutorialScript.ID_BATTLE_ALLY)
		return
	_tut_poll_t += get_process_delta_time()
	if _tut_poll_t < 0.4:
		return
	_tut_poll_t = 0.0
	if TutorialScript.unseen(TutorialScript.ID_TOOL_PLACE) and _tut_has_tool(false):
		TutorialDirector.play(self, TutorialScript.ID_TOOL_PLACE)
		return
	if TutorialScript.unseen(TutorialScript.ID_TOOL_USE) and _tut_has_tool(true):
		TutorialDirector.play(self, TutorialScript.ID_TOOL_USE)
		return


func _tut_hand_has_ally() -> bool:
	## 「第一次抽到盟友 / 工事」的判据：只看卡牌数据的 `kind`，不看具体哪张卡 ——
	## 以后新增盟友 / 工事卡不用回来改这里。
	for c: CardData in engine.state.hand:
		if c.kind == "盟友" or c.kind == "工事":
			return true
	return false


func _tut_has_tool(usable: bool) -> bool:
	## 「第一次拿到某一类工具」的判据：只看 `is_usable()`（放置型 false / 使用型 true）——
	## 以后往 traps.json 加新工具，自动落进对应那一类，不用改代码。
	if _tut_trap_cache == null:
		_tut_trap_cache = TrapRepo.load_json()
	for slot in RunState.TRAP_SLOTS:
		var id := RunState.trap_at(slot)
		if id <= 0:
			continue
		var td: TrapData = _tut_trap_cache.get_trap(id)
		if td != null and td.is_usable() == usable:
			return true
	return false
