# -*- coding: utf-8 -*-
"""从 cards.json 实时生成「盟友与工事卡清单」Markdown。

用法（在工程根目录）：
    python tools/_build_ally_list.py

输出：release/盟友与工事清单.md

为什么要脚本而不是手写：这张表是**全库快照**，任何一次费用 / 力量 / 生命 / 射程 /
速度调整都会让它过期（R957c 调了火元素与契约签订者，R957e 调了榴弹击手，
手写版连着错了三轮）。表里的数值必须每次从 cards.json 现取。
"""
import io
import json
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "release", "盟友与工事清单.md")

RAR = {0: "普通", 1: "稀有", 2: "史诗", 3: "初始", 4: "怪物", 5: "事件", 6: "诅咒"}
CLASS_ORDER = [("森林精魄", "森林精魄"), ("暗影刺客", "暗影刺客"),
               ("机械之心", "机械之心"), ("吟游诗人", "吟游诗人（隐藏职业）"),
               ("", "公用 / 无职业")]


def eff(c):
    t = (c.get("effect_text") or "").replace("\n", " ").strip()
    return t if t else "—"


def row(c):
    return "| %d | %s | %s | %s/%s | %s | %s | %s | %s |" % (
        c["id"], c["name"], c["cost"], c["power"], c["health"],
        c["attack_range"], c["move_speed"], RAR.get(c["rarity"], c["rarity"]), eff(c))


def section(title, cards_all, cls, kind):
    """某个职业下的某一类（盟友 / 工事）。cls 为空串表示「公用 / 无职业」。"""
    arr = [c for c in cards_all if c["kind"] == kind and (c.get("class") or "") == cls]
    if not arr:
        return []
    arr.sort(key=lambda c: (c["cost"], c["id"]))
    out = ["### %s（%d 张）" % (title, len(arr)), "",
           "| ID | 名称 | 费 | 力/血 | 程 | 速 | 稀有度 | 效果 |",
           "|---|---|---|---|---|---|---|---|"]
    out += [row(c) for c in arr]
    out.append("")
    return out


def main():
    d = json.load(io.open(os.path.join(ROOT, "cards.json"), encoding="utf-8"))
    cards = d["cards"] if isinstance(d, dict) else d
    ally = [c for c in cards if c["kind"] == "盟友"]
    fort = [c for c in cards if c["kind"] == "工事"]

    L = ["# 盟友与工事卡清单", "",
         "来源：`cards.json` 全库快照，由 `tools/_build_ally_list.py` 生成（数据一变就重跑，别手改）。",
         "玩家卡按职业分组、同组内按费用升序；敌方单位单独成表。",
         "「力/血」= power / health；「程」= attack_range；「速」= move_speed。"
         "稀有度：0 普通 / 1 稀有 / 2 史诗 / 3 初始 / 4 怪物 / 5 事件。", ""]

    L.append("## 统计")
    L.append("")
    L.append("| 类 | 玩家 | 敌方 | 合计 |")
    L.append("|---|---|---|---|")
    for name, arr in (("盟友", ally), ("工事", fort)):
        p = len([c for c in arr if c.get("class") != "敌人"])
        e = len([c for c in arr if c.get("class") == "敌人"])
        L.append("| %s | %d | %d | %d |" % (name, p, e, len(arr)))
    L.append("")

    L.append("## 一、玩家 · 盟友")
    L.append("")
    for cls, title in CLASS_ORDER:
        L += section(title, ally, cls, "盟友")

    L.append("## 二、玩家 · 工事")
    L.append("")
    for cls, title in CLASS_ORDER:
        L += section(title, fort, cls, "工事")

    L.append("## 三、敌方 · 盟友（关卡单位）")
    L.append("")
    L += section("敌方单位", ally, "敌人", "盟友")
    L.append("## 四、敌方 · 工事")
    L.append("")
    L += section("敌方工事", fort, "敌人", "工事")

    txt = "\n".join(L) + "\n"
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    io.open(OUT, "w", encoding="utf-8", newline="\n").write(txt)
    print("写出 %s：%d 字符 / %d 行" % (OUT, len(txt), txt.count("\n")))
    print("玩家盟友 %d / 玩家工事 %d / 敌方盟友 %d / 敌方工事 %d" % (
        len([c for c in ally if c.get("class") != "敌人"]),
        len([c for c in fort if c.get("class") != "敌人"]),
        len([c for c in ally if c.get("class") == "敌人"]),
        len([c for c in fort if c.get("class") == "敌人"])))


if __name__ == "__main__":
    main()
