# R1014：把「核心献祭读卡组实例 + 木栅栏叠栅栏高难度取实例」钉进 engine 回归
import io, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
P = os.path.join(ROOT, "scripts", "test_engine.gd")

with io.open(P, "r", encoding="utf-8", newline="") as f:
    s = f.read()
s = s.replace("\r\n", "\n")          # 先归一到 LF 再做锚点匹配（文件本身是 CRLF）

anchor = """\tRunState.deck_ids = r458_sv_ids

\tRunState.deck_mods = r458_sv_mods

\t# \u2465 \u5492\u7f1a\uff08R497\uff1a\u7b2c\u4e00\u5f20\u5361\u300c-3 \u8d39\u300d\uff1bR756\uff1a\u90a3\u5f20\u5361\u4e0d\u518d\u6da8\u4ef7 \u2014\u2014 \u4ee3\u4ef7\u6539\u6210\u4e00\u5f20\u300c\u4ee3\u507f\u300d\uff09"""

body = """\tRunState.deck_ids = r458_sv_ids

\tRunState.deck_mods = r458_sv_mods

\t# ---- R1014\uff1a\u5951\u7ea6\u6838\u5fc3\u7684\u732e\u796d\u6570\u503c\u5fc5\u987b\u8bfb**\u5361\u7ec4\u5b9e\u4f8b**\uff08\u96be\u5ea6\u524a\u5f31\u540e\u7684\u5361\u9762\u6570\uff09----

\tvar r1014_sv_ids: Array = RunState.deck_ids.duplicate()

\tvar r1014_sv_mods: Array = RunState.deck_mods.duplicate()

\tvar r1014_sv_diff: int = RunState.difficulty

\tRunState.deck_ids = [8001, 8002, 8002]

\tRunState.deck_mods = []

\tRunState.ensure_deck_mods()

\tRunState.difficulty = 0

\tcheck(RunState.core_sacrifice_damage(r458_repo, 1) == 5

\t\t\tand RunState.core_sacrifice_damage(r458_repo, 0) == 0,

\t\t\t"R1014 \u6838\u5fc3\uff1a0 \uff5e %d \u6863\u653b\u51fb\u7b2c\u4e00\u6bb5 = 5\uff08\u5de5\u4e8b\u6ca1\u6bb5\u4f24 = 0\uff09"

\t\t\t% (RunState.DIFF_STARTER_WEAK_FROM - 1))

\tRunState.difficulty = RunState.DIFF_STARTER_WEAK_FROM

\tcheck(RunState.starter_attack_dmg() == 4

\t\t\tand RunState.core_sacrifice_damage(r458_repo, 1) == 4,

\t\t\t"R1014 \u6838\u5fc3\uff1a\u96be\u5ea6 %d \u8d77\u653b\u51fb\u5361\u9762 = 4\uff0c\u732e\u796d\u6570\u503c\u8ddf\u5361\u9762\u8d70\uff08\u5b9e\u9645 %d\uff0c\u5361\u5e93\u539f\u578b\u4ecd %d\uff09"

\t\t\t% [RunState.DIFF_STARTER_WEAK_FROM, RunState.core_sacrifice_damage(r458_repo, 1),

\t\t\tGameEngine.spell_first_hit(r458_repo.get_card(8002))])

\tvar r1014_ap := RunState.core_contract_apply(r458_repo, 1, 2)

\tcheck(bool(r1014_ap.get("ok", false)) and int(r1014_ap.get("dmg", 0)) == 4,

\t\t\t"R1014 \u6838\u5fc3\u7ed3\u7b97\uff1a\u9ad8\u96be\u5ea6\u732e\u796d\u653b\u51fb\u53ea\u7ed9 +4\uff08\u4ee5\u524d\u7ed9 5\uff0c\u767d\u8d5a 1 \u70b9\uff1b%s\uff09"

\t\t\t% str(r1014_ap))

\tvar r1014_dst := RunState.card_with_mod(r458_repo, 1)   # \u796d\u54c1\u5220\u6389\u540e\u63a5\u6536\u5361\u524d\u79fb

\tcheck(r1014_dst != null and r1014_dst.power == 4

\t\t\tand r1014_dst.enchant_label == "\u4f24\u5bb3 +4",

\t\t\t"R1014 \u6838\u5fc3\u7ed3\u7b97\uff1a\u63a5\u6536\u5361 +4\uff08power %d / \u540d %s\uff09"

\t\t\t% [r1014_dst.power if r1014_dst != null else -1,

\t\t\tr1014_dst.enchant_label if r1014_dst != null else "?"])

\tRunState.difficulty = r1014_sv_diff

\tRunState.deck_ids = r1014_sv_ids

\tRunState.deck_mods = r1014_sv_mods

\t# ---- R1014\uff1a\u6728\u6805\u680f\u53e0\u6805\u680f\u5728\u9ad8\u96be\u5ea6\u4e5f\u5fc5\u987b\u7528**\u5361\u7ec4\u5b9e\u4f8b**\u7684 6 \u8840 ----

\tvar r1014f_sv_ids: Array = RunState.deck_ids.duplicate()

\tvar r1014f_sv_mods: Array = RunState.deck_mods.duplicate()

\tvar r1014f_sv_diff: int = RunState.difficulty

\tRunState.difficulty = RunState.DIFF_STARTER_WEAK_FROM

\tRunState.deck_ids = [8001, 8001, 8002]

\tRunState.deck_mods = []

\tRunState.ensure_deck_mods()

\tvar r1014f_deck: Array[CardData] = RunState.build_deck(r458_repo)

\tcheck(r1014f_deck.size() == 3 and r1014f_deck[0].health == 6

\t\t\tand r458_repo.get_card(8001).health == 8,

\t\t\t"R1014 \u6728\u6805\u680f\uff1a\u96be\u5ea6 %d \u8d77\u5361\u7ec4\u5b9e\u4f8b 6 \u8840\u3001\u5361\u5e93\u539f\u578b\u4ecd 8"

\t\t\t% RunState.DIFF_STARTER_WEAK_FROM)

\tvar r1014f_e := _new_engine(r1014f_deck, 20, 20, -1, false)

\tr1014f_e.self_relics = [GameEngine.FENCE_REPAIR_RELIC_ID]

\tr1014f_e.start_game()

\tvar r1014f_pl: Placement = r1014f_e.state.place(r1014f_deck[1], Vector2i(4, 1), GameEngine.SIDE_SELF)

\tvar r1014f_hand: Array[CardData] = [r1014f_deck[2], r1014f_deck[0]]

\tr1014f_e.state.hand = r1014f_hand

\tr1014f_e.state.energy = 9

\tr1014f_e.play_from_hand(1, Vector2i(4, 1))

\tcheck(r1014f_pl.card.health == 12 and r1014f_pl.health == 12,

\t\t\t"R1014 \u6728\u6805\u680f\u53e0\u6805\u680f\uff1a6 + 6 \u2192 12/12\uff08\u8bfb\u5361\u5e93\u539f\u578b\u4f1a\u9519\u6210 16\uff1b\u5b9e\u9645 %d/%d\uff09"

\t\t\t% [r1014f_pl.health, r1014f_pl.card.health])

\tRunState.difficulty = r1014f_sv_diff

\tRunState.deck_ids = r1014f_sv_ids

\tRunState.deck_mods = r1014f_sv_mods

\t# \u2465 \u5492\u7f1a\uff08R497\uff1a\u7b2c\u4e00\u5f20\u5361\u300c-3 \u8d39\u300d\uff1bR756\uff1a\u90a3\u5f20\u5361\u4e0d\u518d\u6da8\u4ef7 \u2014\u2014 \u4ee3\u4ef7\u6539\u6210\u4e00\u5f20\u300c\u4ee3\u507f\u300d\uff09"""

assert s.count(anchor) == 1, "anchor hit %d" % s.count(anchor)
s = s.replace(anchor, body)
s = s.replace("\n", "\r\n")      # 写回 CRLF

with io.open(P, "w", encoding="utf-8", newline="") as f:
    f.write(s)
print("test_engine.gd patched")
