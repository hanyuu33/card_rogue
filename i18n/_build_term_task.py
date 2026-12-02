# -*- coding: utf-8 -*-
"""R956 俄语 / 巴西葡语 术语表任务包生成。

把 i18n/glossary.json（638 条，18 段）切成两批，输出给 codex 的输入包：
  A 批 = 机制词 + 界面词（翻译正文时最常命中）
  B 批 = 专名（道具 / 关卡 / 事件 / 剧情 / 成就）

输出：
  i18n/_terms_tasks/batch_a.json
  i18n/_terms_tasks/batch_b.json

每条格式：{"zh": 中文, "en": 英文参考, "ja": 日文参考, "note": 备注(可无)}
段结构保留，方便回填与人工核对。
"""
import io
import json
import os

ROOT = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(ROOT, "_terms_tasks")

BATCH_A = [
    "mechanics", "kinds", "classes", "colors", "traits", "names", "rarities",
    "relic_kinds", "relic_sources", "relic_tiers", "key_relics",
    "difficulties", "difficulty_notes", "rooms", "statuses",
    "enchantments", "zones", "rewards", "ui",
]
BATCH_B = ["relics", "levels", "events", "stories", "achievements"]


def pack(gloss, sections):
    out, total = {}, 0
    for sec in sections:
        src = gloss.get(sec) or {}
        rows = {}
        for zh, val in src.items():
            if isinstance(val, dict):
                row = {"en": val.get("en", ""), "ja": val.get("ja", "")}
                for k in ("note", "id", "key"):
                    if k in val:
                        row[k] = val[k]
            else:
                row = {"en": str(val)}
            rows[zh] = row
            total += 1
        out[sec] = rows
    return out, total


def main():
    os.makedirs(OUT, exist_ok=True)
    gloss = json.load(io.open(os.path.join(ROOT, "glossary.json"), encoding="utf-8"))
    for name, secs in (("batch_a", BATCH_A), ("batch_b", BATCH_B)):
        data, n = pack(gloss, secs)
        path = os.path.join(OUT, name + ".json")
        io.open(path, "w", encoding="utf-8", newline="\n").write(
            json.dumps(data, ensure_ascii=False, indent=1) + "\n")
        print("%-8s %2d 段 %3d 条  %6d 字节" % (name, len(data), n, os.path.getsize(path)))
    # 漏段检查
    all_secs = set(gloss) - {"version", "updated", "source_lang", "targets",
                             "brand", "rules"}
    miss = all_secs - set(BATCH_A) - set(BATCH_B)
    print("未分派段：", sorted(miss) if miss else "无")


if __name__ == "__main__":
    main()
