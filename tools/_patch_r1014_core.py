# R1014：契约核心的献祭数值改读**卡组实例**（难度 ≥5 把攻击 5→4，原型仍是 5）
import io, sys, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
P = os.path.join(ROOT, "scripts", "run_state.gd")


def load(p):
    with io.open(p, "r", encoding="utf-8", newline="") as f:
        return f.read()


def save(p, s):
    with io.open(p, "w", encoding="utf-8", newline="") as f:
        f.write(s)


def patch(s, old, new, tag):
    n = s.count(old)
    assert n == 1, "anchor %s hit %d" % (tag, n)
    return s.replace(old, new)


s = load(P)

# ① 新增唯一口 core_sacrifice_damage()（挂在 core_enchant_mod 后面）
anchor_add = """static func core_contract_sources(repo: CardRepo) -> Array[int]:"""
helper = """static func core_sacrifice_damage(repo: CardRepo, idx: int) -> int:
\t## R1014：契约核心「被献祭那张卡的第一段伤害」—— **必须读卡组第 idx 张的实际卡**。
\t## 为什么（店长实测）：难度 ≥ `DIFF_STARTER_WEAK_FROM` 时「攻击」5 伤被削到 4，
\t## 削的是**卡组实例**（`card_with_mod()` 把 `value` 改小），卡库原型永远是 5。
\t## 以前这里直接拿 `repo.get_card()` 去算 → 奖励页按 R469 写「伤害 +4」，
\t## 结算却塞进 +5：白赚 1 点。
\t## ⚠️ 附魔的 `power` **不进**这个数（`spell_first_hit()` 只读 `value` / `SPELL_BASE_DMG`），
\t##    所以与 `reward_panel._draw_core()` 的展示口径天然一致；本局成长（蓄势 / 猎杀）
\t##    跟着卡实例走，也照旧算进去。
\t## ⚠️ 本函数**只读**。
\tif idx < 0 or idx >= deck_ids.size():
\t\treturn 0
\tvar c := card_with_mod(repo, idx)
\tif c == null:
\t\treturn 0
\treturn GameEngine.spell_first_hit(c)


static func core_contract_sources(repo: CardRepo) -> Array[int]:"""
s = patch(s, anchor_add, helper, "add helper")

# ② 候选：判据同源
s = patch(s, """\t\tif GameEngine.spell_first_hit(c) <= 0:
\t\t\tcontinue""",
          """\t\tif core_sacrifice_damage(repo, i) <= 0:
\t\t\tcontinue""",
          "sources use helper")

# ③ 结算：数值也同源
s = patch(s, "\tvar dmg: int = GameEngine.spell_first_hit(src)",
          "\tvar dmg: int = core_sacrifice_damage(repo, src_idx)",
          "apply use helper")

save(P, s)
print("run_state.gd patched, bytes", len(s.encode("utf-8")))
