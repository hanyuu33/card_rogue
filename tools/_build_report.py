# -*- coding: utf-8 -*-
"""生成 R957 系列图文报告（自包含 HTML，图片 base64 内嵌）。

用法（工程根目录）：python tools/_build_report.py → release/R957_改动报告.html
数据源：cards.json + assets/pics 与 art_src 的卡图；改完数值重跑即可刷新。
"""
import base64, io, json, os, html, re
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "release", "R957_改动报告.html")
os.makedirs(os.path.dirname(OUT), exist_ok=True)

PICS = [
    ("v1 · 背袭俯冲",
     os.path.join(ROOT, "assets/pics/9297.png"),
     "隼自右上俯冲，利爪扣住鹿背 —— 背击语义最直给，448 缩图仍读得懂。",
     "定版",
     "已落盘 assets/pics/9297.png，卡图索引 355 / 359。"),
    ("v2 · 雾中急转",
     os.path.join(ROOT, "art_src/2026-12-01_游隼卡图_R957/_R957_448x404_v2.png"),
     "单隼悬停展翼，右侧留白雾气，箭镞剪影；深处一头鹿正在退去。",
     "",
     "未采用：背击的「背后」要靠鹿的朝向去暗示，不如 v1 直白。"),
    ("v3 · 城堡远景",
     os.path.join(ROOT, "art_src/2026-12-01_游隼卡图_R957/_R957_v3_城堡远景_未采用.png"),
     "另一会话用 imagegen 出的 1254×1254 方图：花丛、溪石、远处城堡与鹿。",
     "",
     "未采用：方图裁 448×404 会切掉翼尖；原图已移出 pics 归档（_R957_v3_城堡远景_未采用.png）。"),
]


def b64(path, max_w=760, q=86):
    im = Image.open(path).convert("RGB")
    if im.width > max_w:
        im = im.resize((max_w, round(im.height * max_w / im.width)), Image.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, "JPEG", quality=q, optimize=True, progressive=True)
    return "data:image/jpeg;base64," + base64.b64encode(buf.getvalue()).decode()


cards = json.load(io.open(os.path.join(ROOT, "cards.json"), encoding="utf-8"))
cards = cards["cards"] if isinstance(cards, dict) else cards

AFFIX = {
    "交换": "可放置在已有友方单位的格子上，原本在那个格子上的友方单位返回手卡。",
    "疾行": "一回合可以行动两次。",
    "嘲讽": "可以攻击到这张卡的单位只能攻击这张卡。",
    "死亡": "这张卡被破坏时生效（具体效果见卡面）。",
    "幻影": "打出时手牌里多一张这张卡的短暂复制（回合结束消失）。",
    "护盾": "第一次受到的伤害为 0（一次性，用完消失）。",
    "次元": "使用时 / 离开战场时消失，不会进入弃牌区。",
    "超负荷": "生命降到 0 以下不会立即死亡，会以负数血量继续存活；自己回合结束时若生命仍是负数则死亡。",
    "保存": "回合结束时，手牌里的这张卡不会丢弃。",
    "共享护盾": "我方 HP 要受到伤害时，改由这张卡承受（顶到它死亡）。",
}

RAR = {0: ("普通", "r0"), 1: ("稀有", "r1"), 2: ("史诗", "r2"), 3: ("初始", "r3"),
       4: ("怪物", "r4"), 5: ("事件", "r5"), 6: ("诅咒", "r6")}
CLASSES = ["森林精魄", "暗影刺客", "机械之心", "吟游诗人", "", "敌人"]
CNAME = {"": "公用 / 无职业", "敌人": "敌方单位"}


def rows(items):
    out = []
    for cls in CLASSES:
        grp = sorted([c for c in items if c.get("class", "") == cls], key=lambda c: (c["cost"], c["id"]))
        if not grp:
            continue
        out.append('<tr class="grp"><td colspan="9">%s<span>%d 张</span></td></tr>' % (CNAME.get(cls, cls), len(grp)))
        for c in grp:
            rar, rc = RAR.get(c["rarity"], (str(c["rarity"]), "r0"))
            txt = (c.get("effect_text") or "").replace("\n", " ").strip()
            if txt:
                # `**字段**` 是数据里的极简 Markdown（与游戏内 CardText 同源），报告里也画成粗体，
                # 否则表格会原样吐出星号（8052「**嘲讽**。**超负荷**。」最早漏的就是这处）。
                eff = re.sub(r"\*\*(.+?)\*\*", lambda m: "<b>" + m.group(1) + "</b>", html.escape(txt))
            else:
                afs = [a for a in (c.get("affixes") or []) if a]
                eff = "<br>".join(
                    '<span class="aff">词条 · %s</span>　%s'
                    % (html.escape(a), html.escape(AFFIX.get(a, "（未登记的字段）")))
                    for a in afs) or "—"
            new = ' new' if c["id"] == 9297 else ""
            out.append(
                '<tr class="row%s"><td class="mono">%d</td><td class="nm">%s</td><td class="mono">%s</td>'
                '<td class="mono">%s</td><td class="mono">%s</td><td class="mono">%s</td><td class="mono">%s</td>'
                '<td><span class="badge %s">%s</span></td><td class="eff">%s</td></tr>'
                % (new, c["id"], html.escape(c["name"]), c["cost"], c["power"], c["health"],
                   c["attack_range"], c["move_speed"], rc, rar, eff))
    return "\n".join(out)


al = [c for c in cards if c["kind"] == "盟友"]
fo = [c for c in cards if c["kind"] == "工事"]
p_al = [c for c in al if c.get("class") != "敌人"]
p_fo = [c for c in fo if c.get("class") != "敌人"]
e_al = [c for c in al if c.get("class") == "敌人"]
e_fo = [c for c in fo if c.get("class") == "敌人"]

SUITES = [("engine", 7620), ("traps", 250), ("smoke", 77), ("trapinput", 77),
          ("fortauto", 55), ("bgm", 39), ("mod", 37), ("reward", 28),
          ("rngsplit", 22), ("content", 15), ("mana", 0), ("assemble", 0),
          ("assets", 3185)]

ART = "".join(
    """
    <figure class="art">
      <div class="frame"><img src="%s" alt="%s"></div>
      <figcaption><b>%s</b>%s<p>%s</p><p class="note">%s</p></figcaption>
    </figure>""" % (b64(p), html.escape(t), html.escape(t),
                    (' <span class="pick">%s</span>' % pick) if pick else "",
                    html.escape(desc), html.escape(note))
    for t, p, desc, pick, note in PICS)

HTML = """<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>R957f 改动报告 · 撕咬调价 · 游隼 · 字段正文规则</title>
<style>
:root{
  --bg:#efe8d6; --panel:#fbf7ec; --panel2:#f6efdd;
  --ink:#241f19; --soft:#655a49; --faint:#8d8069;
  --line:#dbcfb3; --line2:#e8dfc9;
  --forest:#2c5c44; --forest-d:#1d4130; --gold:#a87a2a; --gold-l:#d8b061;
  --crimson:#8c3a31;
}
*{box-sizing:border-box}
html{scroll-behavior:smooth}
body{margin:0;background:
   radial-gradient(1200px 600px at 80% -10%, #f7f1df 0%, transparent 60%),
   radial-gradient(900px 500px at -10% 30%, #f2ebd8 0%, transparent 55%), var(--bg);
  color:var(--ink);
  font:15px/1.75 "Iowan Old Style","Palatino Linotype","Songti SC","Noto Serif CJK SC",Georgia,serif;}
.wrap{max-width:1080px;margin:0 auto;padding:0 28px 96px}
.mono{font-family:"JetBrains Mono","Cascadia Mono",Consolas,monospace;font-variant-numeric:tabular-nums}

/* header */
header{padding:58px 0 26px;border-bottom:2px solid var(--ink);position:relative}
.kicker{letter-spacing:.32em;font-size:11px;color:var(--gold);text-transform:uppercase;margin-bottom:14px}
h1{margin:0;font-size:44px;line-height:1.15;letter-spacing:-.5px}
h1 .lite{color:var(--faint);font-weight:400}
.sub{margin:14px 0 0;color:var(--soft);max-width:640px}
.meta{display:flex;flex-wrap:wrap;gap:8px;margin-top:22px}
.chip{border:1px solid var(--line);background:var(--panel);border-radius:2px;padding:4px 10px;font-size:12px;color:var(--soft)}
.chip b{color:var(--ink)}

/* nav */
nav{position:sticky;top:0;z-index:9;background:rgba(239,232,214,.93);backdrop-filter:blur(6px);
  border-bottom:1px solid var(--line);margin-bottom:38px}
nav .in{max-width:1080px;margin:0 auto;padding:10px 28px;display:flex;gap:22px;overflow-x:auto}
nav a{color:var(--soft);text-decoration:none;font-size:13px;white-space:nowrap;padding:2px 0;border-bottom:1px solid transparent}
nav a:hover{color:var(--forest);border-color:var(--gold)}

h2{font-size:13px;letter-spacing:.24em;color:var(--gold);text-transform:uppercase;margin:56px 0 6px}
h2 + .lead{font-size:26px;margin:0 0 22px;line-height:1.35;letter-spacing:-.2px}
h3{font-size:16px;margin:30px 0 10px;letter-spacing:.02em}
p{margin:10px 0}

/* stat grid */
.stats{display:grid;grid-template-columns:repeat(4,1fr);gap:14px}
.stat{background:var(--panel);border:1px solid var(--line);border-top:3px solid var(--forest);padding:16px 16px 14px}
.stat .v{font-size:30px;line-height:1.1;letter-spacing:-1px}
.stat .k{font-size:12px;color:var(--faint);margin-top:6px;letter-spacing:.06em}
.stat.gold{border-top-color:var(--gold)}

/* before after */
.ba{display:grid;grid-template-columns:1fr 1fr;gap:16px;margin:18px 0 34px}
.cardface{background:var(--panel);border:1px solid var(--line);padding:18px 20px;position:relative}
.cardface.old{opacity:.78}
.cardface .ttl{font-size:19px;letter-spacing:.04em}
.cardface .cost{position:absolute;right:16px;top:14px;width:38px;height:38px;border-radius:50%;
  display:grid;place-items:center;font-size:19px;background:var(--forest);color:#f6f1e2;border:1px solid var(--forest-d)}
.cardface .txt{margin-top:10px;color:var(--soft);font-size:14px}
.cardface .txt s{color:var(--crimson);text-decoration-thickness:1px}
.cardface .txt em{font-style:normal;color:var(--forest);font-weight:700}
.tag{position:absolute;left:20px;bottom:-10px;background:var(--gold);color:#fff;font-size:11px;padding:1px 8px;letter-spacing:.1em}

/* art */
.arts{display:grid;grid-template-columns:repeat(3,1fr);gap:18px;margin-top:8px}
.art{margin:0}
.frame{border:1px solid var(--forest-d);padding:5px;background:linear-gradient(160deg,#2c5c44,#1d4130);
  box-shadow:0 10px 24px -14px rgba(30,40,30,.55)}
.frame img{display:block;width:100%;height:auto;aspect-ratio:448/404;object-fit:cover;border:1px solid rgba(216,176,97,.55)}
figcaption{font-size:13px;color:var(--soft);padding:10px 2px 0}
figcaption b{color:var(--ink);font-size:14px;letter-spacing:.04em}
figcaption p{margin:6px 0 0}
figcaption .note{color:var(--faint);font-size:12px}
.pick{font-size:11px;color:#fff;background:var(--forest);padding:1px 7px;margin-left:6px;letter-spacing:.1em}

/* tables */
table{width:100%;border-collapse:collapse;font-size:13px;background:var(--panel);border:1px solid var(--line)}
thead th{position:sticky;top:41px;background:var(--forest-d);color:#f3eddd;font-weight:500;
  text-align:left;padding:9px 10px;font-size:12px;letter-spacing:.1em;z-index:2}
tbody td{padding:7px 10px;border-top:1px solid var(--line2);vertical-align:top}
tbody tr:nth-child(even){background:var(--panel2)}
tbody tr:hover{background:#fdfaf1}
tr.grp td{background:#e9e0ca !important;font-weight:700;letter-spacing:.14em;font-size:12px;color:var(--forest-d);padding:6px 10px}
tr.grp td span{float:right;font-weight:400;color:var(--faint);letter-spacing:0}
tr.new td{box-shadow:inset 3px 0 0 var(--gold)}
td.nm{font-weight:600;white-space:nowrap}
td.eff{color:var(--soft);font-size:12.5px;min-width:260px}
.aff{font-weight:700;color:var(--forest-d);letter-spacing:.04em}
.nowrap{white-space:nowrap}
.badge{font-size:11px;padding:1px 7px;border:1px solid currentColor;white-space:nowrap}
.r0{color:#7d7159}.r1{color:#2f6386}.r2{color:#7c4d94}.r3{color:#9a7020}.r4{color:#7a4a3f}.r5{color:#3f6f4b}

/* tabs */
.tabs{display:flex;gap:6px;margin:20px 0 0;border-bottom:1px solid var(--line);flex-wrap:wrap}
.tabs button{font:inherit;font-size:13px;background:none;border:1px solid transparent;border-bottom:none;
  padding:8px 14px;cursor:pointer;color:var(--soft);letter-spacing:.04em}
.tabs button[aria-selected=true]{background:var(--panel);border-color:var(--line);color:var(--ink);
  box-shadow:0 -2px 0 var(--gold) inset}
.panel{display:none;padding-top:14px}
.panel.on{display:block}
.tblwrap{max-height:640px;overflow:auto;border:1px solid var(--line);border-top:none}

/* suites */
.suites{display:grid;grid-template-columns:repeat(7,1fr);gap:10px}
.suite{background:var(--panel);border:1px solid var(--line);padding:10px 8px;text-align:center}
.suite .ok{color:var(--forest);font-size:15px}
.suite .n{font-size:12px;color:var(--soft);letter-spacing:.04em;margin-top:2px}
.suite .c{font-size:15px;font-variant-numeric:tabular-nums}

/* code */
pre{background:#1d4130;color:#e8e2cf;padding:16px 18px;overflow:auto;font-size:12.5px;line-height:1.7;
  border:1px solid #163326;margin:14px 0}
pre .c{color:#8fae95}
pre .f{color:#d8b061}

/* steps */
.steps{counter-reset:s;list-style:none;padding:0;margin:16px 0}
.steps li{counter-increment:s;position:relative;padding:12px 0 12px 52px;border-top:1px dashed var(--line)}
.steps li:before{content:counter(s,decimal-leading-zero);position:absolute;left:0;top:12px;
  font-size:12px;color:var(--gold);border:1px solid var(--gold-l);width:34px;height:34px;border-radius:50%;
  display:grid;place-items:center;letter-spacing:.05em}
.steps b{letter-spacing:.03em}
.steps li > span{display:block;color:var(--soft);font-size:13px;margin-top:2px}
.steps li > span .mono{display:inline;color:var(--ink)}

.callout{border-left:3px solid var(--gold);background:var(--panel);padding:14px 18px;margin:18px 0;font-size:14px;color:var(--soft)}
.callout b{color:var(--ink)}
footer{margin-top:70px;border-top:2px solid var(--ink);padding-top:18px;color:var(--faint);font-size:12px;
  display:flex;justify-content:space-between;gap:20px;flex-wrap:wrap}
@media(max-width:900px){.stats{grid-template-columns:repeat(2,1fr)}.arts{grid-template-columns:1fr}
  .suites{grid-template-columns:repeat(3,1fr)}.ba{grid-template-columns:1fr}h1{font-size:32px}}
</style></head><body>

<header><div class="wrap">
  <div class="kicker">DuckCardsRogue · Release Note</div>
  <h1>R957f<span class="lite">　撕咬调价 · 游隼落地 · 字段正文规则</span></h1>
  <p class="sub">一次调价、三处数值上调、一张新卡落地。森林精魄补的是「低费高频」与「一次性爆发回手」两种手感，游隼卡面已定版。</p>
  <div class="meta">
    <span class="chip">日期 <b>2026-12-01</b></span>
    <span class="chip">基线 <b>R956 → R957f</b></span>
    <span class="chip">提交 <b>见 HANDOFF.md</b>（R957 ~ R957e）</span>
    <span class="chip">卡库 <b>359</b> 张</span>
    <span class="chip">回归 <b>十三套全绿</b></span>
    <span class="chip">卡图 <b>9297 已落盘</b></span>
  </div>
</div></header>

<nav><div class="in">
  <a href="#overview">概览</a><a href="#bite">撕咬 0 费</a><a href="#tune">数值调整</a><a href="#art">游隼卡面</a>
  <a href="#data">卡数据</a><a href="#engine">引擎实现</a><a href="#verify">回归</a>
  <a href="#lists">盟友与工事</a><a href="#risk">风险与待办</a>
</div></nav>

<div class="wrap">

<h2 id="overview">01 / 概览</h2>
<p class="lead">一次调价、三处数值上调、一张新卡，靠 6 条新断言兜住。</p>
<div class="stats">
  <div class="stat"><div class="v">0 <span style="font-size:15px;color:var(--faint)">费</span></div><div class="k">撕咬 · 原 1 费</div></div>
  <div class="stat"><div class="v">+5</div><div class="k">本回合力量 · 原 +8</div></div>
  <div class="stat gold"><div class="v">8 ×2</div><div class="k">游隼背击 · 16 伤害</div></div>
  <div class="stat"><div class="v">7620</div><div class="k">engine 断言通过</div></div>
</div>

<h2 id="bite">02 / 撕咬：1 费 → 0 费，+8 → +5</h2>
<p class="lead">从「一回合的翻倍器」退回「随手补一刀」。</p>

<div class="ba">
  <div class="cardface old"><div class="cost">1</div><div class="ttl">撕咬 · 改前</div>
    <div class="txt">指定一个己方盟友：本回合其力量 <b>+8</b>。</div>
    <div class="tag">旧</div></div>
  <div class="cardface"><div class="cost">0</div><div class="ttl">撕咬 · 改后</div>
    <div class="txt">指定一个己方盟友：本回合其力量 <em>+5</em>。</div>
    <div class="tag">新</div></div>
</div>

<p>「＋5 攻击力」落在既有的<b>本回合力量</b>通道：<span class="mono">_bite()</span> 加的是 <span class="mono">atk_buff_turn</span>，回合结束由 <span class="mono">end_turn</span> 清除、可叠加，不动永久基础攻击。目标限制一字未改——只认己方盟友，工事与敌人照旧被拒。</p>
<p>连带同步：<span class="mono">test_engine.gd</span> 撕咬四段断言（0 费 / 3→8 / 再撕一次 13 / 拒绝工事与敌方），以及 <span class="mono">tools/ai_play/memory</span> 里森林精魄的对战笔记——配犀牛 15→12 伤、配老虎 14→11 伤，P3 的「翻倍器」说法改成「稳定加伤」，否则 AI 出牌会照旧数字算。</p>

<h2 id="tune">03 / 数值调整</h2>
<p class="lead">三张上调成能打的，一张补回被字段吞掉的效果文本，一个职业多给 5 点命。</p>
<table>
<thead><tr><th style="width:14%">卡</th><th style="width:8%">ID</th><th style="width:28%">改动</th><th>理由</th></tr></thead>
<tbody>
<tr><td class="nm">吟游诗人（职业）</td><td class="mono">—</td><td class="mono nowrap">初始最大生命 64 → <b>69</b></td>
<td class="eff">职业加成 14 → 19（基础 50）。隐藏职业的身板只有起手两张杜鹃，64 血在一层普通战斗里两回合就被打穿，常常还没等到「招募」把主力借出来。改完仍比森林精魄（70）薄 1 点。</td></tr>
<tr><td class="nm">火元素</td><td class="mono">9236</td><td class="mono nowrap">4 力 / 6 血 → <b>7 力 / 3 血</b></td>
<td class="eff">从「中等身材的清诅咒工具」变成「打得出伤害的脆皮法师」——2 费 7 攻逼着对手必须先处理它，代价是挨一下就倒。</td></tr>
<tr><td class="nm">契约签订者</td><td class="mono">8024</td><td class="mono nowrap">3 力 / 程 1 → <b>5 力 / 程 2</b></td>
<td class="eff">3 费 9 血却只有 3 攻、还得贴身才打得到，几乎等于站着不还手；程 2 让它留在后排也能参与交换。</td></tr>
<tr><td class="nm">榴弹击手</td><td class="mono">8057</td><td class="mono nowrap">4 力 / 6 血 → <b>7 力 / 3 血</b></td>
<td class="eff">4 攻打不动人、6 血又要贴脸站两回合，落在「改造前是空壳」的死区里。改成 7/3 后它是一台<b>脆炮台</b>：改造一次射程就涨，摆后排一回合能换掉一个中型单位，只是挨不住第二下。</td></tr>
<tr><td class="nm">救援构装体</td><td class="mono">8056</td><td class="mono nowrap">字段「交换」→ <b>「交换 + 超负荷」</b><br>正文 <span class="mono">""</span> → <b>「交换。超负荷。」</b></td>
<td class="eff">原来效果只写在字段上、正文是空串，任何只读正文的地方（报告、AI 视角、译文、搜索）都读成「没有效果」。R957d 起，带「交换」的卡正文一律要写「交换」，并加了全库回归锁。</td></tr>
</tbody></table>
<p style="font-size:13px;color:var(--soft)">回归断言同步：<span class="mono">test_engine.gd</span> 里吟游诗人初始生命 50+14 → 50+19、火元素 4/6 → 7/3、契约签订者 3/9 程1 → 5/9 程2、榴弹击手 4/6 → 7/3、救援构装体补「超负荷」；另加一条 <b>全库锁</b>：带「交换」字段的卡，正文必须含「交换」。</p>

<h2 id="art">04 / 游隼卡面：定版 v1</h2>
<p class="lead">都按 <span class="mono">9016.png</span> 的技法底走，已裁 448×404。</p>
<div class="arts">%ART%</div>

<h2 id="data">05 / 卡数据 · 9297 游隼</h2>
<p class="lead">2 费 8 力 1 血，速 2 —— 全族最快也最脆。</p>
<table>
<thead><tr><th>ID</th><th>名称</th><th>费</th><th>力</th><th>血</th><th>程</th><th>速</th><th>稀有</th><th>卡面文本</th></tr></thead>
<tbody>
<tr><td class="mono">9297</td><td class="nm">游隼</td><td class="mono">2</td><td class="mono">8</td><td class="mono">1</td><td class="mono">1</td><td class="mono">2</td>
<td><span class="badge r1">稀有</span></td>
<td class="eff">背击：从同列后方攻击敌人时，伤害变为 2 倍，之后这张卡返回手卡。　<span class="mono">traits: ["背击","隼"]</span></td></tr>
</tbody></table>
<div class="callout"><b>ID 选取</b>：森林精魄 90xx 段已排满，<span class="mono">9000 / 9030 / 9081</span> 是<b>已删卡的空位、不可复用</b>（复用旧 ID 会污染存档与图鉴），新卡统一接在 9296 之后。</div>

<h2 id="engine">06 / 引擎实现</h2>
<p class="lead">背击 ×2 复用旧判定，回手是新的那一段。</p>
<ol class="steps">
  <li><b>常量</b><span><span class="mono">PEREGRINE_ID = 9297</span> / <span class="mono">PEREGRINE_MULT = 2</span>，<span class="mono">backstab_mult()</span> 加一条分支 —— 与既有的 9291 背击共用同一套「同列 + 在背后」判定。</span></li>
  <li><b>伤害</b><span>普攻走 <span class="mono">attack()</span>：8 攻 × 2 = 16；<span class="mono">preview_attack_damage()</span> 同源，界面不会「预览 8、实打 16」。</span></li>
  <li><b>横置收尾</b><span><span class="mono">_tap(attacker, "行动完毕")</span> 先跑完，攻击动画落点才对。</span></li>
  <li><b>回手</b><span><span class="mono">_peregrine_return()</span>：走 <span class="mono">_card_leaving_field()</span> + <span class="mono">_own_card()</span>，与「重启 8054」同一口——场上加血 / 加特性 / 改造一律还原，回手的是原本那张卡。</span></li>
  <li><b>手牌上限</b><span>满 10 张则进弃牌区（与 <span class="mono">draw()</span>、回响 9102 同口径，不静默吞卡）。</span></li>
  <li><b>边界</b><span>只在普攻生效；<span class="mono">attack_hp()</span> 直击玩家 HP 不经过背击判定——背击本来就是「打单位」的规则。</span></li>
</ol>
<pre><span class="c"># 调用点必须排在 _tap 之后：先横置、播完攻击收尾再离场。
# 若在 _tap 前收走，_cell_of() 已是 (-1,-1)，横置事件会播在空格子上。</span>
_tap(attacker, <span class="f">"行动完毕"</span>)
_peregrine_return(attacker, bs_on)
_check_game_over()</pre>

<h2 id="verify">07 / 回归验证</h2>
<p class="lead">十三套全绿，assets 3185 项检查 0 硬禁。</p>
<div class="suites">%SUITES%</div>
<p style="margin-top:16px;font-size:13px;color:var(--soft)">新增 6 条游隼断言：数据 / 16 伤 / 预览 16 / 离场 / 回手 / 正面不回手；另加「手牌满进弃牌区」边界。计数断言连带 +1：卡库 358、玩家图鉴 276、森林精魄 80、奖励池 212、森林精魄池 73。</p>

<h2 id="lists">08 / 盟友与工事清单</h2>
<p class="lead">玩家 73 + 24，敌方 59 + 6。</p>
<div class="tabs" role="tablist">
  <button role="tab" aria-selected="true" data-t="t1">玩家 · 盟友（%C1%）</button>
  <button role="tab" aria-selected="false" data-t="t2">玩家 · 工事（%C2%）</button>
  <button role="tab" aria-selected="false" data-t="t3">敌方 · 盟友（%C3%）</button>
  <button role="tab" aria-selected="false" data-t="t4">敌方 · 工事（%C4%）</button>
</div>
<div class="panel on" id="t1"><div class="tblwrap"><table>
<thead><tr><th>ID</th><th>名称</th><th>费</th><th>力</th><th>血</th><th>程</th><th>速</th><th>稀有</th><th>效果</th></tr></thead>
<tbody>%T1%</tbody></table></div></div>
<div class="panel" id="t2"><div class="tblwrap"><table>
<thead><tr><th>ID</th><th>名称</th><th>费</th><th>力</th><th>血</th><th>程</th><th>速</th><th>稀有</th><th>效果</th></tr></thead>
<tbody>%T2%</tbody></table></div></div>
<div class="panel" id="t3"><div class="tblwrap"><table>
<thead><tr><th>ID</th><th>名称</th><th>费</th><th>力</th><th>血</th><th>程</th><th>速</th><th>稀有</th><th>效果</th></tr></thead>
<tbody>%T3%</tbody></table></div></div>
<div class="panel" id="t4"><div class="tblwrap"><table>
<thead><tr><th>ID</th><th>名称</th><th>费</th><th>力</th><th>血</th><th>程</th><th>速</th><th>稀有</th><th>效果</th></tr></thead>
<tbody>%T4%</tbody></table></div></div>

<h2 id="risk">09 / 风险与待办</h2>
<div class="callout"><b>并行会话卷入了本轮代码。</b>R959（吟游诗人「大合唱」9298）提交时，把我尚未提交的游隼代码一起带进了 <span class="mono">bb5cf7ed</span>。内容无误、回归已验，但归属混在一起；随后补了干净的 <span class="mono">f7f13033</span> 放交接条目与清单。教训：并行会话多时，改完尽快提交。</div>
<div class="callout"><b>字段与正文的重复。</b>8056 现在字段行写「交换　超负荷」、正文也写「交换。超负荷。」—— 这是店长明确要求的可见性代价：战场字段行会滤掉「交换」（R118），手牌 / 图鉴两处则在字段行与正文各出现一次，读起来是重复的。要消掉只能二选一：字段行不再写、或正文不写，本轮按「正文必须写」执行。</div>
<div class="callout"><b>待确认口径。</b>「＋5 攻击力」目前按<b>本回合力量</b>实现；若要做成永久 +5 基础攻击，需另开一条通道。</div>

<footer>
  <div>DuckCardsRogue · R957f · 2026-12-01</div>
  <div>数据源 cards.json（359 张）· 回归 _verify.py 十三套</div>
</footer>
</div>

<script>
document.querySelectorAll('.tabs button').forEach(function(b){
  b.addEventListener('click',function(){
    document.querySelectorAll('.tabs button').forEach(function(x){x.setAttribute('aria-selected','false')});
    document.querySelectorAll('.panel').forEach(function(p){p.classList.remove('on')});
    b.setAttribute('aria-selected','true');
    document.getElementById(b.dataset.t).classList.add('on');
  });
});
</script>
</body></html>"""

SUITE_HTML = "".join(
    '<div class="suite"><div class="ok">✓</div><div class="c mono">%s</div><div class="n">%s</div></div>'
    % (n if n else "—", k) for k, n in SUITES)

out = (HTML.replace("%ART%", ART).replace("%SUITES%", SUITE_HTML)
       .replace("%T1%", rows(p_al)).replace("%T2%", rows(p_fo))
       .replace("%T3%", rows(e_al)).replace("%T4%", rows(e_fo))
       .replace("%C1%", str(len(p_al))).replace("%C2%", str(len(p_fo)))
       .replace("%C3%", str(len(e_al))).replace("%C4%", str(len(e_fo))))
io.open(OUT, "w", encoding="utf-8", newline="\n").write(out)
print("写出", OUT, len(out), "字符 /", round(len(out.encode()) / 1024), "KB")
print("盟友", len(p_al), "工事", len(p_fo), "敌方盟友", len(e_al), "敌方工事", len(e_fo))
