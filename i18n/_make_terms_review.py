# -*- coding: utf-8 -*-
"""R956 术语表人工审阅页：中文 / 英文 / 日文 / 俄语 / 葡语 五列对照。

用法：python i18n/_make_terms_review.py
产出：i18n/_terms_review.html（自包含，可搜索、可按段折叠）
"""
import io
import json
import os

ROOT = os.path.dirname(os.path.abspath(__file__))
SEC_CN = {
    "mechanics": "机制关键词", "kinds": "阵营", "classes": "敌我", "colors": "颜色",
    "traits": "单位特性", "names": "词缀/专名", "rarities": "卡牌稀有度",
    "relic_kinds": "道具类型", "relic_sources": "道具来源", "relic_tiers": "道具 tier",
    "key_relics": "信物", "difficulties": "难度名", "difficulty_notes": "难度说明",
    "rooms": "房间类型", "statuses": "状态", "enchantments": "附魔", "zones": "区域",
    "rewards": "奖励", "ui": "界面文案", "relics": "道具名", "levels": "关卡名",
    "events": "事件名", "stories": "剧情名", "achievements": "成就名",
}

HTML = """<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<title>R956 术语表审阅 · 俄语 / 巴西葡语</title>
<style>
:root{--ink:#1f2328;--dim:#6b7280;--line:#e5e7eb;--bg:#fbfaf7;--head:#f3efe7;--accent:#8a5a2b}
*{box-sizing:border-box}
body{margin:0;padding:28px 32px 60px;background:var(--bg);color:var(--ink);
 font:14px/1.55 "Segoe UI","PingFang SC","Microsoft YaHei",sans-serif}
h1{font-size:20px;margin:0 0 6px}
.sub{color:var(--dim);font-size:13px;margin-bottom:18px}
.bar{position:sticky;top:0;z-index:5;background:var(--bg);padding:10px 0 12px;
 border-bottom:1px solid var(--line);margin-bottom:14px;display:flex;gap:12px;align-items:center;flex-wrap:wrap}
input[type=search]{width:320px;padding:8px 12px;border:1px solid var(--line);border-radius:8px;
 background:#fff;font-size:14px;outline:none}
input[type=search]:focus{border-color:var(--accent)}
.chip{padding:4px 10px;border:1px solid var(--line);border-radius:999px;background:#fff;
 cursor:pointer;font-size:12px;color:var(--dim);user-select:none}
.chip.on{background:var(--accent);border-color:var(--accent);color:#fff}
.count{margin-left:auto;color:var(--dim);font-size:12px}
h2{font-size:15px;margin:26px 0 8px;color:var(--accent);font-weight:600}
h2 span{color:var(--dim);font-weight:400;font-size:12px;margin-left:6px}
table{border-collapse:collapse;width:100%;background:#fff;border:1px solid var(--line);border-radius:8px;overflow:hidden}
th,td{padding:7px 10px;text-align:left;border-bottom:1px solid var(--line);vertical-align:top}
th{background:var(--head);font-weight:600;font-size:12px;color:#4b5563;position:sticky;top:57px}
tr:last-child td{border-bottom:none}
td.zh{width:17%;font-weight:600}
td.en,td.ja{width:16%;color:var(--dim)}
td.ru,td.pt{width:25%}
tr:hover td{background:#fdfbf6}
.hide{display:none}
mark{background:#ffe9a8;padding:0 2px}
</style></head><body>
<h1>术语表审阅 · 俄语 / 巴西葡语</h1>
<div class="sub">R956 · 源 <code>i18n/glossary.json</code>（638 条 / 24 段）· 生成于 __DATE__<br>
英/日是已定稿参考；<b>俄语、葡语是本轮新建</b>，重点看这两列。</div>
<div class="bar">
  <input type="search" id="q" placeholder="搜索中文 / 译文 / 段名…">
  <span class="chip on" data-sec="*">全部</span>
  __CHIPS__
  <span class="count" id="cnt"></span>
</div>
__BODY__
<script>
const q=document.getElementById('q'), cnt=document.getElementById('cnt');
const secs=[...document.querySelectorAll('section')];
const chips=[...document.querySelectorAll('.chip')];
let active='*';
function apply(){
  const s=q.value.trim().toLowerCase();
  let n=0;
  for(const sec of secs){
    let shown=0;
    for(const tr of sec.querySelectorAll('tbody tr')){
      const okSec = active==='*' || sec.dataset.sec===active;
      const okTxt = !s || tr.dataset.k.toLowerCase().includes(s);
      const on = okSec && okTxt;
      tr.classList.toggle('hide', !on);
      if(on) shown++;
    }
    const box = sec.querySelector('.rows');
    sec.classList.toggle('hide', shown===0);
    box.textContent = shown;
    n += shown;
  }
  cnt.textContent = n + ' 条';
}
chips.forEach(c=>c.onclick=()=>{chips.forEach(x=>x.classList.remove('on'));
  c.classList.add('on'); active=c.dataset.sec; apply();});
q.oninput=apply; apply();
</script></body></html>
"""


def main():
    gloss = json.load(io.open(os.path.join(ROOT, "glossary.json"), encoding="utf-8"))
    ru = json.load(io.open(os.path.join(ROOT, "glossary_ru.json"), encoding="utf-8"))["sections"]
    pt = json.load(io.open(os.path.join(ROOT, "glossary_pt.json"), encoding="utf-8"))["sections"]

    chips, body = [], []
    total = 0
    for sec, rows in gloss.items():
        if not isinstance(rows, dict) or not rows:
            continue
        name = SEC_CN.get(sec, sec)
        chips.append('<span class="chip" data-sec="%s">%s</span>' % (sec, name))
        trs = []
        for zh, val in rows.items():
            en = val.get("en", "") if isinstance(val, dict) else str(val)
            ja = val.get("ja", "") if isinstance(val, dict) else ""
            r = ru.get(sec, {}).get(zh, "")
            p = pt.get(sec, {}).get(zh, "")
            note = val.get("note", "") if isinstance(val, dict) else ""
            if note:
                zh_cell = '%s<div style="font-weight:400;color:#9ca3af;font-size:11px">%s</div>' % (
                    zh, note)
            else:
                zh_cell = zh
            trs.append('<tr data-k="%s"><td class="zh">%s</td><td class="en">%s</td>'
                       '<td class="ja">%s</td><td class="ru">%s</td><td class="pt">%s</td></tr>' %
                       ((zh + " " + en).replace('"', "&quot;"), zh_cell, en, ja, r, p))
            total += 1
        body.append('<section data-sec="%s"><h2>%s<span>%s · <b class="rows">%d</b> 条</span></h2>'
                    '<table><thead><tr><th>中文</th><th>English</th><th>日本語</th>'
                    '<th>Русский</th><th>Português (BR)</th></tr></thead><tbody>%s</tbody></table>'
                    '</section>' % (sec, name, sec, len(trs), "".join(trs)))

    import time
    html = (HTML.replace("__DATE__", time.strftime("%Y-%m-%d %H:%M"))
            .replace("__CHIPS__", "".join(chips))
            .replace("__BODY__", "".join(body)))
    out = os.path.join(ROOT, "_terms_review.html")
    io.open(out, "w", encoding="utf-8", newline="\n").write(html)
    print("写出 %s  %d 条 / %d 段 / %d 字节" % (out, total, len(body), os.path.getsize(out)))


if __name__ == "__main__":
    main()
