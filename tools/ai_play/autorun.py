# -*- coding: utf-8 -*-
"""自动推进（会自己选路），跑到**一层结束**或**本局结束**为止。

和 pushrun 的分工：
  · pushrun 只做「战斗 / 奖励」这两件毫无歧义的事，其余一律停手；
  · 这里多接管三件有规则可循的事：地图选路、事件选项、商店只买删卡。

策略（都是保守口径，宁可少赚也不作死）：
  · 血 < 55% → 可达的休息点优先；否则按 精英 > 大宝箱 > 战斗 > 事件 > 商店 排；
    同分优先「行号更小」（这一层是从后往前走，行号小 = 更深入）。
  · 事件 → 一律选第一个选项，选完就继续（不认得具体事件，硬猜更危险）。
  · 商店 → 只买「删除一张卡」，钱不够就走。
  · 卡组 >= MAX_DECK → 奖励一律放弃，不再贪。

    python autorun.py            # 跑到这一层结束
    python autorun.py -v         # 逐步打印
"""
import re
import sys

import ai_cli as A
import fighter as F
import pushrun as P

MAX_STEPS = 400
REST_HP = 0.75          # 低于这个血量，路线上有休息点就先去
ELITE_HP = 0.85         # 精英只在这个血量以上才碰（R997：64/70 硬闯第 1 层精英 = 送）

# 精英排最后（初始卡组碰不得）；事件降到商店之后 —— 事件常掉最大生命、
# 还可能直接开一场「洞穴战斗」（R997 实测：一串事件把 70 血磨到 52，再被那场战斗打死）。
PRI = {"大宝箱": 1, "宝箱": 1, "战斗": 2, "商店": 3, "事件": 4, "?": 5, "休息": 6, "精英": 8}


def row_of(hint):
    m = re.search(r"第(\d+)行", hint or "")
    return int(m.group(1)) if m else 99


def room_kind(hint):
    h = hint or ""
    for k in ("精英", "大宝箱", "宝箱", "战斗", "休息", "商店", "事件"):
        if k in h:
            return k
    return "?"


def parse_hints(state_txt):
    """从 describe 的「未走的房间」那段解析出 {nID: 类型}。"""
    out = {}
    for ln in state_txt.splitlines():
        for m in re.finditer(r"(n\d+):(\S+)", ln):
            out[m.group(1)] = m.group(2)
    return out


def plan_step(cur, links, visited, hints, need_rest=False):
    """从当前房间出发，BFS 找最近的一个「没走过」的房间，返回**第一步**。

    为什么不是「只在相邻里挑」：地图是图不是树，想去的房间常常要经过
    已经走过的中转房（R997：只挑未访问的相邻房 → 走遍大半张图也没摸到 Boss，
    最后停在 n18 说「相邻房间全部走过」）。中转可以走，只是不要把它当目的地。
    """
    from collections import deque
    start = int(str(cur).replace("n", ""))
    dist = {start: 0}
    prev = {}
    q = deque([start])
    while q:
        n = q.popleft()
        for to in links.get(n, []):
            t = int(str(to).replace("n", ""))
            if t in dist:
                continue
            dist[t] = dist[n] + 1
            prev[t] = n
            q.append(t)
    todo = []
    for t, d in dist.items():
        nid = "n%d" % t
        if t == start or nid in visited or nid not in hints:
            continue
        todo.append((t, d))
    if not todo:
        return None

    def score(item):
        t, d = item
        kind = room_kind(hints["n%d" % t])
        rest_bonus = 0 if (need_rest and kind == "休息") else 1
        return (rest_bonus, PRI.get(kind, 9), d)

    target = min(todo, key=score)[0]
    # 回溯到起点后的第一步
    n = target
    while dist[n] > 1:
        n = prev[n]
    return "n%d" % n


def full_links(s):
    """整张图的邻接表（describe 里「连线」那段给的是**全图**，不只是相邻）。"""
    links = {}
    for e in (s.get("links") or []):
        links[int(e.get("id"))] = [int(str(x).replace("n", "")) for x in (e.get("to") or [])]
    return links


def bfs_dist(start, links):
    from collections import deque
    dist = {start: 0}
    q = deque([start])
    while q:
        n = q.popleft()
        for t in links.get(n, []):
            if t not in dist:
                dist[t] = dist[n] + 1
                q.append(t)
    return dist


def next_step(start, target, links):
    """从 start 到 target 的最短路，返回**走出第一步**的那个格子号。"""
    from collections import deque
    dist = {start: 0}
    prev = {}
    q = deque([start])
    while q:
        n = q.popleft()
        if n == target:
            break
        for t in links.get(n, []):
            if t not in dist:
                dist[t] = dist[n] + 1
                prev[t] = n
                q.append(t)
    if target not in dist:
        return None
    n = target
    while dist.get(n, 0) > 1:
        n = prev.get(n, n)
        if n is None:
            return None
    return n


def choco_of(s):
    """剩余步数 = 巧克力。R-巧克力机制：**只有踏入没探索过的格子才扣 1 块**，
    走回走过的房间一块不扣（run_state.gd:4078）。归零 → boss_pending → 当前房间
    处理完就入夜打 Boss（map_scene.gd:1022）。所以这个数就是「本层还能开几个新房间」。
    """
    v = s.get("chocolate")
    return None if v is None else int(v)


def choose_node(s, visited=None):
    """地图选路。返回 (目标 id, 说明)。

    ⚠️ 核心约束（R997 实测 + 源码核对）：每层 **12 块巧克力 = 12 个新房间的预算**，
    走满就入夜打 Boss。所以选路不是「往哪走更爽」，而是「这 12 步怎么花最值」：
      · 只考虑「距离 <= 剩余巧克力」的房间（走不到的白算）；
      · 血薄 → 优先休息；血厚 → 宝箱/战斗优先，休息留到后面；
      · **最后一个房间**优先落在休息 / 商店（回血、买巧克力能撤销入夜再走）；
      · 精英一律避开（初始卡组压不住，血满也不行 —— 本文件头部有两次实测）。
    """
    cands = [t for t in s["targets"] if str(t["id"]).startswith("n")]
    if not cands:
        return None, ""
    visited = visited or set()
    links = full_links(s)
    # 目标池**只认 describe 的「未走的房间」段** —— 它由服务端按 cleared_ids 算，
    # 是唯一权威的「还能开的新房间」。不要再 merge targets 的 hint：R997 之后
    # targets 会把走过的中转房也列出来（hint 带「已走过」），merge 进来会污染目标池。
    hints = parse_hints(A.state())
    if not hints:
        return None, "本层已无未走房间"
    cur = int(str(s.get("node", "0")).replace("n", ""))
    dist = bfs_dist(cur, links)
    budget = choco_of(s)
    if budget is None:
        budget = 99
    ratio = real_hp(s) / max(1, s.get("max_hp") or 1)
    deck = P.deck_size(s)

    # 候选 = 未走过的房间（hints 的键就是「未走」），且这一步真的能点到
    open_ids = set(hints.keys())
    adj = ["n%d" % t for t in links.get(cur, [])]
    reachable = [i for i in open_ids if i in dist and dist[i] <= max(1, budget)]
    if not reachable:
        reachable = list(open_ids)

    def kind_of(i):
        return room_kind(hints.get(i, ""))

    def score(i):
        k = kind_of(i)
        d = dist.get(i, 99)
        # 血薄 → 休息最优先；否则休息放后面（留到快没血再说）
        if ratio < REST_HP:
            base = {"休息": 0, "大宝箱": 1, "宝箱": 1, "战斗": 2,
                    "商店": 3, "事件": 4, "精英": 9}.get(k, 6)
        else:
            base = PRI.get(k, 6)
        # 离预算下限只差一步 → 这一格就是「入夜前最后一间」，优先能回血/能补给的
        if budget <= 2 and k in ("休息", "商店", "大宝箱", "宝箱"):
            base -= 2
        return (base, d)

    pool = [i for i in reachable if kind_of(i) != "精英"] \
        if not (ratio >= 0.99 and deck >= 20 and budget >= 6) else reachable
    if not pool:
        pool = reachable

    target = min(pool, key=score)
    step = next_step(cur, int(target[1:]), links)
    if step is None:
        return None, "到 %s 无路" % target
    # 第一步必须在可点列表里，否则说明 targets 与连线不同步
    step_id = "n%d" % step
    if step_id not in adj:
        for a in adj:
            if a in hints:
                return a, hints.get(a, "")
        return None, "第一步不在可点范围（%s）" % step_id
    return step_id, "目标 %s(%s) 距离%d 预算%d" % (
        target, kind_of(target), dist.get(target, 99), budget)


def do_event(s, verbose=False):
    """事件 / 休息页：躲开「掉最大生命」的选项，其余选第一个。"""
    ids = [t["id"] for t in s["targets"]]
    # 事件房的平铺选卡页（承运）：接 3 张就够 —— 再多会把卡组稀释得转不动。
    picks = sorted([i for i in ids if re.match(r"^p\d+$", i)], key=lambda x: int(x[1:]))
    if picks and "pok" in ids:
        want = picks[:3]
        for i in want:
            A.act_reply(i)
        A.act_reply("pok")
        if verbose:
            print("  事件选卡页：接 %d 张" % len(want))
        return True
    btns = [i for i in ids if re.match(r"^b\d+$", i)]
    if not btns:
        if "leave" in ids:
            A.act_reply("leave")
            return True
        return False

    def cost_of(tid):
        hint = next((t["hint"] for t in s["targets"] if t["id"] == tid), "")
        bad = sum(3 for k in ("失去", "扣除", "受到", "撕下", "流失") if k in hint)
        # 「离开 / 不接 / 转身 / 收回手」这类退出项：比起掉血更安全，但比正常选项差一点
        exit_like = 1 if any(k in hint for k in ("离开", "不接", "转身", "收回", "不碰")) else 0
        # 篝火 / 休息 / 治疗：血不满时这就是最该点的那个。
        # R998 实测：一局到第 1 层 Boss 门前还是 70 血没满，休息房的选项被当成普通事件选掉了。
        heal_like = -2 if any(k in hint for k in
                              ("休息", "睡觉", "闭眼", "回复", "治疗", "烤火")) else 0
        return bad + exit_like + heal_like

    pick = min(btns, key=lambda b: (cost_of(b), btns.index(b)))
    A.act_reply(pick)
    if verbose:
        hint = next((t["hint"] for t in s["targets"] if t["id"] == pick), "")
        print("  事件：点「%s」" % hint[:44])
    return True


_hp = None


def real_hp(s):
    """当前真实血量。

    ⚠️ R997：`RunState.hp`（也就是 `/json` 的 hp 与 describe 的「生命」）在**战斗胜利后
    不一定写回**——实测一局连打十场、每场战斗内血从 70 掉到 33，地图上却一直显示 70/70，
    于是选路以为「满血」，一路往战斗和精英里撞。这里自己记账：
      · 战斗内 → 以 `battle.hp_self` 为准（唯一可靠的实时值）
      · 地图 / 其它场景 → 取「记账值」与 `RunState.hp` 的**较小者**（保守：宁可少估）
    """
    global _hp
    b = s.get("battle") or {}
    if b.get("hp_self") is not None:
        _hp = int(b["hp_self"])
        return _hp
    rs = s.get("hp")
    if _hp is None:
        _hp = rs
    elif rs is not None and rs < _hp:
        _hp = rs
    return _hp


def sync_hp(rs):
    """事件 / 休息真的会改血量 —— 那些场景以 RunState.hp 为准。"""
    global _hp
    if rs is not None:
        _hp = rs


def do_shop(s, verbose=False):
    """商店：按血量排优先级花钱，花完就走。

    顺序（R997 实测 + 源码核对后重排）：
      1. 巧克力 <= 1 且血 < 55% → 先买一块巧克力（80）。
         理由：巧克力归零就是要入夜打 Boss，`add_chocolate()` 会**撤销 boss_pending**
         （run_state.gd:1367），等于花 80 金买「再多走几格去找休息点」，比硬着头皮
         用 20 血接 Boss 划算得多。
      2. 血 < 70% → +5 最大生命并回血（50），这是店里唯一的回血口。
      3. 否则 → 删一张杂牌（50）。**必须补 `pok`**：只点 `pN` 只是勾选，
         不确认的话卡根本没删掉（R997 手测踩过）。
    """
    ids = [t["id"] for t in s["targets"]]
    gold = s.get("gold") or 0
    ratio = real_hp(s) / max(1, s.get("max_hp") or 1)
    choco = choco_of(s)
    choco = 12 if choco is None else choco

    def buy(tid):
        A.act_reply(tid)
        if verbose:
            hint = next((t["hint"] for t in s["targets"] if t["id"] == tid), tid)
            print("  商店：%s" % str(hint)[:36])
        return A.snapshot()

    if "s3002" in ids and gold >= 80 and choco <= 1 and ratio < 0.55:
        s = buy("s3002")
        ids = [t["id"] for t in s["targets"]]
        gold = s.get("gold") or 0

    if "s3001" in ids and gold >= 50 and real_hp(s) < max(1, s.get("max_hp") or 1):
        s = buy("s3001")
        ids = [t["id"] for t in s["targets"]]
        gold = s.get("gold") or 0

    if "s3000" in ids and gold >= 50 and P.deck_size(s) > 10:
        A.act_reply("s3000")
        s2 = A.snapshot()
        picks = [t for t in s2["targets"] if re.match(r"^p\d+$", str(t["id"]))]
        if picks:
            idx = 0
            for t in picks:
                if any(k in t["hint"] for k in ("木栅栏", "罐子", "攻击")):
                    idx = int(t["id"][1:])
                    break
            A.act_reply("p%d" % idx)
            ids3 = [t["id"] for t in A.snapshot()["targets"]]
            if "pok" in ids3:
                A.act_reply("pok")
            if verbose:
                print("  商店：删卡 %d" % idx)

    if verbose:
        for t in s["targets"]:
            print("  货架 %s：%s" % (t["id"], str(t["hint"])[:46]))

    # ④ 买「能直接换伤害」的牌。这职业的死因只有一个：伤害密度不够
    #    （R998：两局都在第 1 层 Boss `远古虚骨龙` 200 血前磨到弹尽）。
    BUY_OK = ["流星雨", "削弱", "烈火之剑", "火墙术", "犀牛", "猎犬",
              "老虎", "金属龙", "协同攻击", "撕咬", "熊", "秃鹰"]
    for t in list(s["targets"]):
        hint = str(t["hint"])
        if not any(n in hint for n in BUY_OK):
            continue
        m = re.search(r"(\d+)\s*金", hint)
        price = int(m.group(1)) if m else 50
        if gold >= price:
            s = buy(t["id"])
            ids = [x["id"] for x in s["targets"]]
            gold = s.get("gold") or 0

    if "leave" in [t["id"] for t in A.snapshot()["targets"]]:
        A.act_reply("leave")
    return True


def main(argv):
    verbose = "-v" in argv
    last_sig, stuck = "", 0
    layer_seen = None
    max_layer = 0
    for _ in range(MAX_STEPS):
        s = A.snapshot()
        scene = s.get("scene")
        ids = [t["id"] for t in s.get("targets") or []]
        layer = s.get("layer") or 1
        if layer_seen is None:
            layer_seen = layer
        if layer > max_layer:
            max_layer = layer
        if layer != layer_seen:
            print("◆ 进到第 %s 层" % layer)
            layer_seen = layer
            # 换层会**回满血**（第一层 70/80 → 第二层 90），记账值必须跟着抬，
            # 否则 real_hp() 的「取较小者」会一直把血量按上一层的残血算，
            # 于是一路狂找休息点、把巧克力浪费在回血上。
            sync_hp(s.get("hp"))
        line = "第%s层 n%s %s HP %s/%s 金 %s 卡组 %s 巧克力 %s" % (
            layer, s.get("node"), scene, real_hp(s), s.get("max_hp"),
            s.get("gold"), P.deck_size(s), choco_of(s))

        sig = s.get("sig") or ""
        stuck = stuck + 1 if (sig and sig == last_sig) else 0
        if stuck >= 4:
            print("!! 连续 4 步局面不变，停手：%s" % line)
            print("  可点：%s" % " ".join(ids[:12]))
            return 1
        last_sig = sig

        if scene == "run_summary":
            sm = s.get("summary") or {}
            print("◆ 本局结束：%s　第 %s 层　战斗 %s 场　精英 %s 场" % (
                "失败" if str(sm.get("result", "")) == "lose" else "通关",
                sm.get("layer"), sm.get("battles"), sm.get("elites")))
            A.act_reply("b0")
            return 2

        if any(i.startswith("rw") for i in ids) or "rwdone" in ids:
            if P.pick_reward(s, verbose):
                continue

        if "leave" in ids and scene not in ("title", "shop"):
            # ⚠️ 商店要排除：商店的 targets 里永远有一个 `leave`（离开商店），
            # 放在这里就会「进店 → 立刻走人」，删卡一次都买不到
            # （R997 实测：两家商店全白跑，卡组只从 13 长到 17 张就硬吃 Boss）。
            A.act_reply("leave")
            continue

        if scene == "battle":
            hp0 = real_hp(s)
            if not P.one_battle(verbose):
                return 1
            if verbose:
                print("  ▸ 打完：HP %s → %s" % (hp0, real_hp(A.snapshot())))
            continue

        if scene == "shop":
            do_shop(s, verbose)
            continue

        if scene == "event":
            if do_event(s, verbose):
                sync_hp(A.snapshot().get("hp"))   # 事件/休息会改血，以 RunState 为准
                continue

        if "reward" in ids:
            A.act_reply("reward")
            continue

        if scene == "curtain":
            # 开场：道具三选一（多按钮）→ 按偏好拿；只剩「离开」→ 走人
            btns = [t for t in s["targets"] if re.match(r"^b\d+$", str(t["id"]))]
            if not btns:
                if "leave" in ids:
                    A.act_reply("leave")
                continue
            if len(btns) == 1:
                A.act_reply(btns[0]["id"])
                continue
            pref = ["类固醇", "兼修", "快速符文", "荆棘指环", "圣餐", "鸭之眼",
                    "鸭语耳环", "工具箱", "陶罐", "空故事书", "洞窟绳",
                    "勇气徽章", "法术卷轴"]
            pick = None
            for name in pref:
                for t in btns:
                    if name in t["hint"]:
                        pick = t
                        break
                if pick:
                    break
            pick = pick or btns[0]
            A.act_reply(pick["id"])
            if verbose:
                print("  开场道具：%s" % pick["hint"][:30])
            continue

        if scene == "map":
            # headless 的崩溃保险：每进一次地图就写盘，进程被端了还能 `load` 续回来
            try:
                A._post("/save", {})
            except Exception:  # noqa: BLE001
                pass
            hints = parse_hints(A.state())
            if not hints and (choco_of(s) or 0) <= 0:
                # 死局：本层新房间走光、巧克力 0，但 boss_pending 不在（Boss 战输过一回、
                # 回档到「战斗前」那一步就会这样）。既能入夜也走不动，只能重开。
                print("!! 死局：未走房间 0 间 + 巧克力 0 + 未入夜（%s）" % line)
                print("   → 本局作废，需重开")
                return 3
            nid, hint = choose_node(s)
            if not nid:
                print("◆ 地图上没有可走的门：%s" % line)
                print("  未走：%s" % " ".join(sorted(hints)[:12]))
                return 0
            A.act_reply(nid)
            if verbose:
                print("→ %s（%s） HP %s 巧克力 %s" % (
                    nid, str(hint)[:40], real_hp(s), choco_of(s)))
            continue

        if scene == "relic_pick":
            # 换层后的「本层起始道具三选一」（advance_layer 会把候选填进 relic_choice）
            btns = [t for t in s["targets"] if re.match(r"^b\d+$", str(t["id"]))]
            if not btns:
                if "leave" in ids:
                    A.act_reply("leave")
                continue
            if len(btns) == 1:
                A.act_reply(btns[0]["id"])
                continue
            pref = ["类固醇", "兼修", "快速符文", "荆棘指环", "圣餐", "鸭之眼",
                    "鸭语耳环", "工具箱", "陶罐", "空故事书", "洞窟绳",
                    "勇气徽章", "法术卷轴"]
            pick = None
            for name in pref:
                for t in btns:
                    if name in t["hint"]:
                        pick = t
                        break
                if pick:
                    break
            pick = pick or btns[0]
            A.act_reply(pick["id"])
            if verbose:
                print("  本层道具：%s" % pick["hint"][:30])
            continue

        print("◆ 停在：%s" % line)
        print("  可点：%s" % " ".join(ids[:12]))
        return 0

    print("!! 跑满 %d 步" % MAX_STEPS)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
