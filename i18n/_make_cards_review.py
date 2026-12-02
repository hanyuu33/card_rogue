# -*- coding: utf-8 -*-
"""R956 卡牌译文人工审阅页：中文 / 俄语 / 巴西葡语 三列对照（361 张）。

用法：python i18n/_make_cards_review.py
产出：i18n/_cards_review.html（自包含；可搜索，可只看「长名」「我改过的」）

筛选标记：
  * 长名 —— 译名 ≥22 字符（卡名框会缩到很小，供判断是否要改短）
  * 本轮修正 —— 我把「费用」误译成「能量」以及格变问题的那些条目
"""
import io
import json
import os

ROOT = os.path.dirname(os.path.abspath(__file__))

FIXED = {
    "ru": ["9083", "8019", "8020", "9110", "8021", "9112", "9113", "8022", "8023", "9114",
           "8024", "8049", "9213", "9233", "9271", "9272", "9273", "9274", "9275", "9277",
           "9288", "9289"],
    "pt": ["9143", "9248", "9249", "8062", "9120", "9156", "9170", "9213", "9233", "9271",
           "9272", "9273", "9274", "9275", "9277", "9288", "9289"],
}

HTML = """<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<title>R956 卡牌译文审阅 · 俄语 / 巴西葡语</title>
<style>
:root{--ink:#1f2328;--dim:#6b7280;--line:#e5e7eb;--bg:#fbfaf7;--head:#f3efe7;--accent:#8a5a2b}
*{box-sizing:border-box}
body{margin:0;padding:28px 32px 60px;background:var(--bg);color:var(--ink);
 font:14px/1.55 "Segoe UI","PingFang SC","Microsoft YaHei",sans-serif}
h1{font-size:20px;margin:0 0 6px}
.sub{color:var(--dim);font-size:13px;margin-bottom:18px}
.bar{position:sticky;top:0;z-index:5;background:var(--bg);padding:10px 0 12px;
 border-bottom:1px solid var(--line);margin-bottom:14px;display:flex;gap:10px;align-items:center;flex-wrap:wrap}
input[type=search]{width:300px;padding:8px 12px;border:1px solid var(--line);border-radius:8px;
 background:#fff;font-size:14px;outline:none}
input[type=search]:focus{border-color:var(--accent)}
.chip{padding:4px 10px;border:1px solid var(--line);border-radius:999px;background:#fff;
 cursor:pointer;font-size:12px;color:var(--dim);user-select:none}
.chip.on{background:var(--accent);border-color:var(--accent);color:#fff}
.count{margin-left:auto;color:var(--dim);font-size:12px}
table{border-collapse:collapse;width:100%;background:#fff;border:1px solid var(--line);border-radius:8px;overflow:hidden}
th,td{padding:8px 10px;text-align:left;border-bottom:1px solid var(--line);vertical-align:top}
th{background:var(--head);font-weight:600;font-size:12px;color:#4b5563;position:sticky;top:57px}
tr:last-child td{border-bottom:none}
td.id{width:52px;color:var(--dim);font-size:12px}
td.zh{width:26%}
td.zh b{font-size:13.5px}
td.ru,td.pt{width:34%}
td.ru b,td.pt b{font-size:13.5px;color:#111}
.n{color:var(--dim);font-size:13px;display:block;margin-top:2px}
.tag{display:inline-block;padding:1px 6px;border-radius:4px;font-size:11px;margin-left:4px;
 background:#f3e3d0;color:#8a5a2b}
.tag.fix{background:#e0ecff;color:#1d4ed8}
tr:hover td{background:#fdfbf6}
.hide{display:none}
</style></head><body>
<h1>卡牌译文审阅 · 俄语 / 巴西葡语</h1>
<div class="sub">361 张卡 · 数据源 <code>i18n/cards_{ru,pt}.json</code> · 标记：<span class="tag">长名</span>译名 ≥22 字符（卡名框会缩字）；<span class="tag fix">本轮修正</span>费用/格变修订</div>
<div class="bar">
 <input type="search" id="q" placeholder="搜中文、俄语或葡语…">
 <span class="chip" data-f="long">只看长名</span>
 <span class="chip" data-f="fix">只看本轮修正</span>
 <span class="count" id="cnt"></span>
</div>
<table><thead><tr><th>ID</th><th>中文</th><th>Русский</th><th>Português (BR)</th></tr></thead>
<tbody>
__ROWS__
</tbody></table>
<script>
const q=document.getElementById('q'),cnt=document.getElementById('cnt');
const rows=[...document.querySelectorAll('tbody tr')];
let filter=null;
function apply(){
  const s=q.value.trim().toLowerCase();
  let n=0;
  rows.forEach(r=>{
    let ok=(!s||r.dataset.txt.includes(s));
    if(ok&&filter) ok=r.dataset.tags.includes(filter);
    r.classList.toggle('hide',!ok); if(ok)n++;
  });
  cnt.textContent=n+' / '+rows.length;
}
q.addEventListener('input',apply);
document.querySelectorAll('.chip').forEach(c=>c.addEventListener('click',()=>{
  const f=c.dataset.f;
  if(filter===f){filter=null;c.classList.remove('on');}
  else{filter=f;document.querySelectorAll('.chip').forEach(x=>x.classList.remove('on'));c.classList.add('on');}
  apply();
}));
apply();
</script>
</body></html>
"""


def esc(s):
    return (s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
             .replace("\n", "<br>"))


def main():
    zh = json.load(io.open(os.path.join(ROOT, "zh_canonical.json"), encoding="utf-8"))["cards"]
    ru = json.load(io.open(os.path.join(ROOT, "cards_ru.json"), encoding="utf-8"))["cards"]
    pt = json.load(io.open(os.path.join(ROOT, "cards_pt.json"), encoding="utf-8"))["cards"]

    rows = []
    for k in sorted(zh, key=lambda x: int(x) if x.isdigit() else 0):
        z = zh[k]
        r = ru.get(k, {})
        p = pt.get(k, {})
        tags = []
        if len(r.get("name", "")) >= 22 or len(p.get("name", "")) >= 22:
            tags.append("long")
        if k in FIXED["ru"] or k in FIXED["pt"]:
            tags.append("fix")
        marks = ""
        if "long" in tags:
            marks += '<span class="tag">长名</span>'
        if "fix" in tags:
            marks += '<span class="tag fix">本轮修正</span>'
        txt = (z["name"] + z["effect_text"] + r.get("name", "") + r.get("effect_text", "")
               + p.get("name", "") + p.get("effect_text", "")).lower()
        rows.append(
            '<tr data-tags="%s" data-txt="%s"><td class="id">%s</td>'
            '<td class="zh"><b>%s</b>%s<span class="n">%s</span></td>'
            '<td class="ru"><b>%s</b>%s<span class="n">%s</span></td>'
            '<td class="pt"><b>%s</b>%s<span class="n">%s</span></td></tr>'
            % (" ".join(tags), esc(txt).replace('"', "&quot;"), k,
               esc(z["name"]), marks, esc(z["effect_text"]),
               esc(r.get("name", "—")), "", esc(r.get("effect_text", "")),
               esc(p.get("name", "—")), "", esc(p.get("effect_text", ""))))

    out = os.path.join(ROOT, "_cards_review.html")
    io.open(out, "w", encoding="utf-8", newline="\n").write(
        HTML.replace("__ROWS__", "\n".join(rows)))
    print("生成 %s  %d 行  %d 字节" % (out, len(rows), os.path.getsize(out)))


if __name__ == "__main__":
    main()
