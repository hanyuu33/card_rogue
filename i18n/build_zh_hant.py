# -*- coding: utf-8 -*-
"""繁中译文构建（R994 建立）。

用法：python i18n/build_zh_hant.py

从简中权威底本生成 7 份繁中文件，落 `i18n/<domain>_zh_hant.json`：
  cards / noncard / narrative / event_ui / interface / traps / l10n
底本与各语言同源（zh_canonical.json 等），保证键集、占位符、换行逐条对齐。

结构对齐原则：只保留各语言已有的展示字段（version / lang / source / count + 正文），
不复制底本里的 purpose / rules / implementation_notes 等流程元数据 —— 那些是给译者看的，
en / ja 文件本来也不带。外层键顺序照抄 en / ja 的同域文件，方便 diff。
"""
import json
import re
from datetime import date

from _zh_hant_core import I18N, ROOT, to_hant

TODAY = date.today().isoformat()


def _load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def _dump(path, payload):
    # newline="\n"：与同目录 cards_ja.json / interface_ja.json 保持 LF，
    # 不按 Windows 默认写成 CRLF（否则同目录两种换行并存，diff 会整文件翻红）。
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(json.dumps(payload, ensure_ascii=False, indent=2) + "\n")
    print("wrote %s" % path.relative_to(ROOT))


def _text_of(row):
    """interface 行统一是 {"source": ..., "zh": ...}，只取展示文案。"""
    if isinstance(row, dict):
        return str(row.get("zh", ""))
    return str(row)


def build_cards():
    src = _load(I18N / "zh_canonical.json")
    out = {}
    for cid, row in src["cards"].items():
        out[cid] = {
            "name": to_hant(str(row.get("name", ""))),
            "effect_text": to_hant(str(row.get("effect_text", ""))),
        }
    _dump(I18N / "cards_zh_hant.json", {
        "version": 1,
        "lang": "zh_hant",
        "source": "i18n/zh_canonical.json",
        "count": len(out),
        "cards": out,
    })


def build_noncard():
    src = _load(I18N / "noncard_zh_canonical.json")
    relics = {}
    for rid, row in src["relics"].items():
        relics[rid] = {
            "name": to_hant(str(row.get("name", ""))),
            "desc": to_hant(str(row.get("desc", ""))),
        }
    classes = {}
    for cid, row in src["classes"].items():
        # 底本里职业名就是 key（无 name 字段）；输出补 name，与 noncard_ja / _en 同形
        classes[cid] = {
            "name": to_hant(cid),
            "subtitle": to_hant(str(row.get("subtitle", ""))),
            "desc": to_hant(str(row.get("desc", ""))),
        }
    _dump(I18N / "noncard_zh_hant.json", {
        "version": 1,
        "updated": TODAY,
        "source": "i18n/noncard_zh_canonical.json",
        "relics": relics,
        "classes": classes,
    })


def build_narrative():
    src = _load(I18N / "narrative_zh_canonical.json")
    def conv(node):
        if isinstance(node, str):
            return to_hant(node)
        if isinstance(node, list):
            return [conv(i) for i in node]
        if isinstance(node, dict):
            return {k: conv(v) for k, v in node.items()}
        return node
    _dump(I18N / "narrative_zh_hant.json", {
        "version": int(src.get("version", 2)),
        "updated": TODAY,
        "source": "i18n/narrative_zh_canonical.json",
        "events": conv(src["events"]),
        "stories": conv(src["stories"]),
        "achievements": conv(src["achievements"]),
    })


def build_event_ui():
    src = _load(I18N / "event_ui_zh_canonical.json")
    scopes = {}
    for scope in ("options", "pickers", "results", "rest_dynamic"):
        if scope not in src:
            continue
        scopes[scope] = {
            key: {k: to_hant(str(v)) for k, v in row.items()}
            if isinstance(row, dict) else to_hant(str(row))
            for key, row in src[scope].items()
        }
    _dump(I18N / "event_ui_zh_hant.json", {
        "version": 1,
        "updated": TODAY,
        "source": "i18n/event_ui_zh_canonical.json",
        **scopes,
    })


def build_interface():
    src = _load(I18N / "interface_zh_canonical.json")
    scopes = {}
    for scope, rows in src["scopes"].items():
        scopes[scope] = {key: to_hant(_text_of(row)) for key, row in rows.items()}
    _dump(I18N / "interface_zh_hant.json", {"version": 1, "scopes": scopes})


def build_traps():
    src = _load(ROOT / "traps.json")
    traps = {}
    for row in src["traps"]:
        traps[str(int(row["id"]))] = {
            "name": to_hant(str(row.get("name", ""))),
            "desc": to_hant(str(row.get("desc", ""))),
        }
    _dump(I18N / "traps_zh_hant.json", {
        "version": 1,
        "lang": "zh_hant",
        "source": "traps.json",
        "traps": traps,
    })


TEXT_KEY = re.compile(r'"([a-z0-9_]+(?:\.[a-z0-9_]+)+)"\s*:\s*\{')
ZH_VALUE = re.compile(r'"zh"\s*:\s*("(?:[^"\\]|\\.)*")')


def build_l10n():
    """界面骨架文案：直接读 scripts/l10n.gd 的 TEXT，不另存一份简中底本，避免双源。"""
    text = (ROOT / "scripts/l10n.gd").read_text(encoding="utf-8")
    start = text.index("const TEXT := {")
    block = text[start:]
    out = {}
    for match in TEXT_KEY.finditer(block):
        key = match.group(1)
        zh = ZH_VALUE.search(block, match.end())
        if not zh:
            continue
        raw = json.loads(zh.group(1))
        out[key] = to_hant(raw)
    _dump(I18N / "l10n_zh_hant.json", out)


def main():
    build_cards()
    build_noncard()
    build_narrative()
    build_event_ui()
    build_interface()
    build_traps()
    build_l10n()


if __name__ == "__main__":
    main()
