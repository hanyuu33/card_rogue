# -*- coding: utf-8 -*-
"""R956 术语表收尾：修混译 + 合并 a/b 批 + 写入正文翻译必须遵守的规则段。

修的两处（实测发现）：
  * ru 把「构状体」也译成 Конструкт，与「构装体」撞车 —— 铁律要求两套机制必须区分，
    统一改为 Автоматон（对齐 en 的 Construct / Automaton 之分）。
"""
import io
import json
import os
import time

ROOT = os.path.dirname(os.path.abspath(__file__))
TASKS = os.path.join(ROOT, "_terms_tasks")

FIX = {
    "ru": {
        "names": {
            "炮击构状体": "Артиллерийский автоматон",
            "护盾构状体": "Щитовой автоматон",
            "迅捷构状体": "Проворный автоматон",
        },
    },
}

RULES = {
    "ru": [
        "术语表给的是主格单数 / 不定式原形；句中按格、性、数变形，但词根必须与本表一致，"
        "不得换成同义词。",
        "构装体 = Конструкт，构状体 = Автоматон：两套不同机制，禁止混用（英文是 Construct / Automaton）。",
        "消失 = Изгнание（本场对战移除），删除 = Удалить из колоды（跨战斗从卡组移除），严禁互译。",
        "接通 = Защитная связь（伤害转移链接），不要译成 связывать / подключать。",
        "抽牌 / 抽取 = Взять карту，购买 = Купить，两者不可混。",
        "区域名固定：卡组 Колода / 抽牌库 Стопка добора / 弃牌区 Сброс / 消耗区 Изгнанные карты。",
        "道具 = Реликвия（系统 relic），信物 = Ключевая реликвия（难度 11 的第三层钥匙），分开记账。",
        "合体 = Слияние（单张卡技能），组合 = Сборка（三槽生成卡流程），禁止共用同一个词。",
        "巧克力（地图资源）与旧文案「行动力」统一写 Шоколад。",
        "保留原文 **加粗**、阿拉伯数字、X / 2X 等变量写法，不得把数字写成单词。",
    ],
    "pt": [
        "巴西葡语（pt-BR）。禁止 ecrã / telemóvel / gerir / equipa / autocarro，"
        "对应写 tela / celular / gerenciar / equipe / ônibus。",
        "构装体 = Constructo，构状体 = Autômato：两套不同机制，禁止混用。",
        "消失 = Banir（本场对战移除），删除 = Remover do baralho（跨战斗从卡组移除）。",
        "接通 = Vínculo protetor（伤害转移链接），不要译成 conectar / ligação。",
        "抽牌 = Comprar carta（带宾语时写 comprar uma carta），购买 = Comprar。",
        "区域名固定：卡组 Baralho / 抽牌库 Pilha de compra / 弃牌区 Pilha de descarte / "
        "消耗区 Cartas banidas。",
        "道具 = Relíquia（系统 relic），信物 = Relíquia-chave（难度 11 的第三层钥匙）。",
        "合体 = Fundir（单张卡技能），组合 = Montar（三槽生成卡流程）。",
        "巧克力（地图资源）与旧文案「行动力」统一写 Chocolate。",
        "保留原文 **加粗**、阿拉伯数字、X / 2X 等变量写法，不得把数字写成单词。",
    ],
}


def apply_fix(lang):
    path = os.path.join(TASKS, "out_%s_a.json" % lang)
    data = json.load(io.open(path, encoding="utf-8"))
    n = 0
    for sec, rows in FIX.get(lang, {}).items():
        for k, v in rows.items():
            if k in data["sections"].get(sec, {}):
                old = data["sections"][sec][k]
                data["sections"][sec][k] = v
                print("  FIX %s/%s %s: %s -> %s" % (lang, sec, k, old, v))
                n += 1
    if n:
        io.open(path, "w", encoding="utf-8", newline="\n").write(
            json.dumps(data, ensure_ascii=False, indent=1) + "\n")
    return n


def merge(lang):
    a = json.load(io.open(os.path.join(TASKS, "out_%s_a.json" % lang), encoding="utf-8"))
    b = json.load(io.open(os.path.join(TASKS, "out_%s_b.json" % lang), encoding="utf-8"))
    terms, sections, conflicts = {}, {}, []
    for part in (a, b):
        for sec, rows in part["sections"].items():
            sections[sec] = rows
            for k, v in rows.items():
                if k in terms and terms[k] != v:
                    conflicts.append((k, terms[k], v))
                terms[k] = v
    if conflicts:
        print("  ⚠ 同词不同译 %d 处：%s" % (len(conflicts), conflicts[:5]))
    out = {
        "version": 1,
        "locale": lang,
        "base": "i18n/glossary.json",
        "updated": time.strftime("%Y-%m-%d"),
        "count": len(terms),
        "rules": RULES[lang],
        "terms": terms,
        "sections": sections,
    }
    path = os.path.join(ROOT, "glossary_%s.json" % lang)
    io.open(path, "w", encoding="utf-8", newline="\n").write(
        json.dumps(out, ensure_ascii=False, indent=1) + "\n")
    print("%s: 段 %d / 条 %d / %d 字节" % (path, len(sections), len(terms),
                                          os.path.getsize(path)))


def main():
    for lang in ("ru", "pt"):
        print("=== %s" % lang)
        apply_fix(lang)
        merge(lang)


if __name__ == "__main__":
    main()
