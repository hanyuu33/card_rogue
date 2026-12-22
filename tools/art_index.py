#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""图片素材总台账 —— 把 art_src/ 里所有过程图片收进一张可检索的表，并与 assets/ 对照。

规范见仓库根 `素材存放与命名规范.md`。本工具只读素材，只写 `art_src/素材台账/` 下四个文件：
  INDEX.csv    全量清单（一行一张图；Excel 可直接打开筛选）
  UNUSED.csv   未采用清单（是否采用 == 否）
  RUNTIME.csv  运行时素材反查（assets/ 每张图 ← art_src 同内容 / 同名候选）
  INDEX.md     人读总览：汇总、状态图例、按批次一览、新批次合规体检

用法（在仓库根执行）：
  python tools/art_index.py build                      # 重建台账
  python tools/art_index.py find title_art            # 路径含关键词
  python tools/art_index.py find --unused --batch 2026-12-22
  python tools/art_index.py find --status 同名候选
  python tools/art_index.py find --adopted title_char

判定口径：
  · 采用     = 文件内容 MD5 与当前 assets/ 某张图完全相同（强证据）
  · 同名候选 = 与某张运行时素材同名但内容不同（可能是裁切前原件、旧版或变体，需看批次 README）
  · 交付未采用 = delivery/ 里但当前 assets/ 没有同名文件
  · 过程候选 = raw/processed 等其余过程件（默认不是采用件）
  · 参考图 / 实机截图 / 历史备份 = 非候选素材，单独分类
"""
import argparse
import csv
import hashlib
import os
import re
import sys
import time
from datetime import datetime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ART = os.path.join(ROOT, "art_src")
ASSETS = os.path.join(ROOT, "assets")
OUT = os.path.join(ART, "素材台账")

EXTS = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp"}
SKIP_DIRS = {"素材台账", "__pycache__", ".git", ".godot"}

# 标准生效日：这天及以后新建的批次按规范检查（更早的历史目录冻结，只入台账不改名）
STD_CUTOFF = "2026-12-23"

ST_ADOPTED = "采用"
ST_REF = "参考图"
ST_SHOT = "实机截图"
ST_BACKUP = "历史备份"
ST_DELIVERY_UNUSED = "交付未采用"
ST_SAME_NAME = "同名候选"
ST_PROCESS = "过程候选"

# 是否采用列：是 / 否 / —（— = 非候选素材，不参与采用判定）
ADOPTED_YES, ADOPTED_NO, ADOPTED_NA = "是", "否", "—"

COLUMNS = ["路径", "批次", "位置", "状态", "是否采用", "当前采用文件", "字节", "宽", "高", "MD5"]
RUNTIME_COLUMNS = ["运行时路径", "字节", "MD5", "art_src同内容路径", "art_src同名候选路径"]
STATUS_ORDER = [ST_ADOPTED, ST_PROCESS, ST_SAME_NAME, ST_DELIVERY_UNUSED, ST_BACKUP, ST_REF, ST_SHOT]


def _fix_stdout():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass


def md5_file(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        while True:
            buf = f.read(1 << 20)
            if not buf:
                break
            h.update(buf)
    return h.hexdigest()


def image_size(path):
    """读图片头取宽高（PNG / GIF / JPEG），失败返回 (0, 0)。"""
    try:
        with open(path, "rb") as f:
            head = f.read(32)
            if head[:8] == b"\x89PNG\r\n\x1a\n":
                return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")
            if head[:6] in (b"GIF87a", b"GIF89a"):
                return int.from_bytes(head[6:8], "little"), int.from_bytes(head[8:10], "little")
            if head[:2] == b"\xff\xd8":
                f.seek(2)
                while True:
                    b = f.read(2)
                    if len(b) < 2:
                        break
                    if b[0] != 0xFF:
                        continue
                    m = b[1]
                    if m in (0xD8, 0xD9) or 0xD0 <= m <= 0xD7:
                        continue
                    ln = f.read(2)
                    if len(ln) < 2:
                        break
                    seg_len = int.from_bytes(ln, "big")
                    if m in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7,
                             0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
                        seg = f.read(5)
                        if len(seg) < 5:
                            break
                        return (int.from_bytes(seg[3:5], "big"),
                                int.from_bytes(seg[1:3], "big"))
                    f.seek(seg_len - 2, 1)
    except Exception:
        pass
    return 0, 0


def rel_posix(path):
    return os.path.relpath(path, ROOT).replace(os.sep, "/")


def scan_runtime():
    """assets/ 下所有运行时图片：路径 -> {size, md5, base}。"""
    rt = {}
    for dp, dn, fn in os.walk(ASSETS):
        dn[:] = [d for d in dn if d not in SKIP_DIRS]
        for f in fn:
            if os.path.splitext(f)[1].lower() not in EXTS:
                continue
            full = os.path.join(dp, f)
            rt[rel_posix(full)] = {
                "size": os.path.getsize(full),
                "md5": md5_file(full),
                "base": f.lower(),
            }
    return rt


def classify(batch, parts):
    """批次内位置 → 粗分类（shot/ref/backup/delivery/process）。"""
    low = [p.lower() for p in parts]
    if batch == "_shots" or "_shots" in low:
        return "shot"
    if batch == "_ref" or any(p in ("_ref", "refs", "reference", "参考") for p in low):
        return "ref"
    if (batch.lower().startswith("_originals") or "backup" in batch.lower()
            or any(p in ("previous", "old", "replaced", "_backup", "backup", "backups")
                   for p in low)):
        return "backup"
    if "delivery" in low:
        return "delivery"
    return "process"


def scan_art(runtime):
    """扫描 art_src/ 下全部图片并判定状态。返回行列表（dict）。"""
    rt_md5 = {}
    rt_names = set()
    rt_sizes = set()
    for p, info in runtime.items():
        rt_md5.setdefault(info["md5"], []).append(p)
        rt_names.add(info["base"])
        rt_sizes.add(info["size"])

    rows = []
    for dp, dn, fn in os.walk(ART):
        dn[:] = [d for d in dn if d not in SKIP_DIRS]
        for f in sorted(fn):
            if os.path.splitext(f)[1].lower() not in EXTS:
                continue
            full = os.path.join(dp, f)
            rel = rel_posix(full)
            inside = rel[len("art_src/"):] if rel.startswith("art_src/") else rel
            bits = inside.split("/")
            if len(bits) == 1:
                batch, parts = "(art_src根)", []
            else:
                batch, parts = bits[0], bits[1:-1]
            pos = parts[0] if parts else "(批次根)"
            kind = classify(batch, parts)
            try:
                size = os.path.getsize(full)
            except OSError:
                size = 0
            md5 = ""
            matched = []
            if kind not in ("shot", "ref"):
                if size in rt_sizes:
                    md5 = md5_file(full)
                    matched = rt_md5.get(md5, [])
            base_low = f.lower()
            if kind == "shot":
                status, adopted = ST_SHOT, ADOPTED_NA
            elif kind == "ref":
                status, adopted = ST_REF, ADOPTED_NA
            elif kind == "backup":
                status, adopted = ST_BACKUP, ADOPTED_NO
            elif matched:
                status, adopted = ST_ADOPTED, ADOPTED_YES
            elif kind == "delivery":
                if base_low in rt_names:
                    status, adopted = ST_SAME_NAME, ADOPTED_NO
                else:
                    status, adopted = ST_DELIVERY_UNUSED, ADOPTED_NO
            elif base_low in rt_names:
                status, adopted = ST_SAME_NAME, ADOPTED_NO
            else:
                status, adopted = ST_PROCESS, ADOPTED_NO
            w, h = image_size(full)
            rows.append({
                "路径": rel,
                "批次": batch,
                "位置": pos,
                "状态": status,
                "是否采用": adopted,
                "当前采用文件": " | ".join(sorted(matched)),
                "字节": size,
                "宽": w,
                "高": h,
                "MD5": md5,
            })
    rows.sort(key=lambda r: (r["批次"], r["路径"]))
    return rows


def write_csv(path, columns, rows):
    with open(path, "w", encoding="utf-8-sig", newline="") as f:
        w = csv.DictWriter(f, fieldnames=columns, extrasaction="ignore")
        w.writeheader()
        for r in rows:
            w.writerow(r)


def build_runtime_rows(runtime, rows):
    same_md5 = {}
    same_name = {}
    for r in rows:
        p = r["路径"]
        if r["状态"] == ST_ADOPTED and r["MD5"]:
            same_md5.setdefault(r["MD5"], []).append(p)
        if r["是否采用"] == ADOPTED_NO and r["状态"] in (ST_SAME_NAME, ST_DELIVERY_UNUSED):
            same_name.setdefault(os.path.basename(p).lower(), []).append(p)
    out = []
    for p in sorted(runtime):
        info = runtime[p]
        out.append({
            "运行时路径": p,
            "字节": info["size"],
            "MD5": info["md5"],
            "art_src同内容路径": " | ".join(sorted(same_md5.get(info["md5"], []))),
            "art_src同名候选路径": " | ".join(sorted(same_name.get(info["base"], []))),
        })
    return out


def batch_audit(rows):
    """按批次汇总；新批次（>= STD_CUTOFF）按规范检查。"""
    batch_names = set()
    for dp, dn, fn in os.walk(ART):
        dn[:] = [d for d in dn if d not in SKIP_DIRS]
        if dp == ART:
            for d in dn:
                batch_names.add(d)
    stats = {}
    for b in batch_names:
        stats[b] = {"total": 0, ST_ADOPTED: 0, ST_PROCESS: 0, ST_SAME_NAME: 0,
                    ST_DELIVERY_UNUSED: 0, ST_BACKUP: 0, ST_REF: 0, ST_SHOT: 0}
    for r in rows:
        b = r["批次"]
        if b not in stats:
            stats[b] = {"total": 0, ST_ADOPTED: 0, ST_PROCESS: 0, ST_SAME_NAME: 0,
                        ST_DELIVERY_UNUSED: 0, ST_BACKUP: 0, ST_REF: 0, ST_SHOT: 0}
        stats[b]["total"] += 1
        stats[b][r["状态"]] += 1

    audit = []
    for b in sorted(stats):
        p = os.path.join(ART, b)
        if not os.path.isdir(p):
            continue
        readme = os.path.isfile(os.path.join(p, "README.md"))
        manifest = os.path.isfile(os.path.join(p, "_apply_manifest.json"))
        stats[b]["readme"] = readme
        stats[b]["manifest"] = manifest
        m = re.match(r"^(\d{4}-\d{2}-\d{2})", b)
        if not m or m.group(1) < STD_CUTOFF:
            continue
        problems = []
        name_ok = re.match(r"^\d{4}-\d{2}-\d{2}_R\d+_[^\\/:*?\"<>|]+_(codex|manual|script|mixed)$", b)
        if not name_ok:
            problems.append("目录名不合规范（应为 YYYY-MM-DD_R<轮>_<主题>_<codex|manual|script|mixed>）")
        if not readme:
            problems.append("缺 README.md")
        if not os.path.isdir(os.path.join(p, "raw")):
            problems.append("缺 raw/")
        if stats[b][ST_ADOPTED] > 0:
            if not manifest:
                problems.append("有采用件但缺 _apply_manifest.json")
            if not os.path.isdir(os.path.join(p, "delivery")):
                problems.append("有采用件但缺 delivery/")
        if problems:
            audit.append((b, "、".join(problems)))
    return stats, audit


def build():
    t0 = time.time()
    os.makedirs(OUT, exist_ok=True)
    runtime = scan_runtime()
    rows = scan_art(runtime)
    write_csv(os.path.join(OUT, "INDEX.csv"), COLUMNS, rows)
    unused = [r for r in rows if r["是否采用"] == ADOPTED_NO]
    write_csv(os.path.join(OUT, "UNUSED.csv"), COLUMNS, unused)
    rt_rows = build_runtime_rows(runtime, rows)
    write_csv(os.path.join(OUT, "RUNTIME.csv"), RUNTIME_COLUMNS, rt_rows)

    stats, audit = batch_audit(rows)
    total = len(rows)
    cnt = {s: sum(1 for r in rows if r["状态"] == s) for s in STATUS_ORDER}
    total_bytes = sum(r["字节"] for r in rows)
    rt_unmatched = sum(1 for r in rt_rows if not r["art_src同内容路径"])
    new_batches = [b for b in stats if re.match(r"^(\d{4}-\d{2}-\d{2})", b)
                   and re.match(r"^(\d{4}-\d{2}-\d{2})", b).group(1) >= STD_CUTOFF]
    old_with_readme = sum(1 for b, s in stats.items()
                          if s.get("readme") and b not in new_batches)

    md = []
    md.append("# 图片素材总台账（art_src）\n")
    md.append("> 由 `python tools/art_index.py build` 自动生成，**重跑即刷新，请勿手改**。  ")
    md.append("> 规范：仓库根 `素材存放与命名规范.md` ｜ 生成时间：%s ｜ 耗时 %.1fs\n"
              % (datetime.now().strftime("%Y-%m-%d %H:%M:%S"), time.time() - t0))
    md.append("## 这是什么\n")
    md.append("`art_src/` 里**每一张**图片（含被弃用、未采用、参考、截图、历史备份）在这里各占一行，")
    md.append("并标出它和当前运行时 `assets/` 的关系。想找「当时没被采用的那张图」，直接筛 `是否采用=否` 或搜关键词。\n")
    md.append("## 汇总\n")
    md.append("| 指标 | 数值 |\n|---|---:|")
    md.append("| art_src 图片总数 | **%d** 张（%.2f GB） |" % (total, total_bytes / 1e9))
    md.append("| ├ 采用（MD5 与当前 assets 一致） | %d |" % cnt[ST_ADOPTED])
    md.append("| ├ 过程候选（raw/processed 等，未采用） | %d |" % cnt[ST_PROCESS])
    md.append("| ├ 同名候选（与运行时同名但内容不同） | %d |" % cnt[ST_SAME_NAME])
    md.append("| ├ 交付未采用（delivery 里但运行时没有） | %d |" % cnt[ST_DELIVERY_UNUSED])
    md.append("| ├ 历史备份（previous/old/_originals 等） | %d |" % cnt[ST_BACKUP])
    md.append("| ├ 参考图（_ref/refs） | %d |" % cnt[ST_REF])
    md.append("| └ 实机截图（_shots） | %d |" % cnt[ST_SHOT])
    md.append("| 未采用清单（是否采用=否） | **%d** 行 → `UNUSED.csv` |" % len(unused))
    md.append("| 运行时图片（assets/） | %d 张，其中 %d 张在 art_src 无同内容副本 → `RUNTIME.csv` |"
              % (len(runtime), rt_unmatched))
    md.append("| 批次目录 | %d 个（有 README 的历史批次 %d 个） |\n" % (len(stats), old_with_readme))

    md.append("## 状态图例\n")
    md.append("| 状态 | 是否采用 | 含义 |\n|---|---|---|")
    md.append("| 采用 | 是 | 文件内容 MD5 与 `assets/` 某张运行时图**完全相同**（强证据） |")
    md.append("| 过程候选 | 否 | 批次内 raw/processed/批次根 等过程件；默认不是采用件，看批次 README 的结局表 |")
    md.append("| 同名候选 | 否 | 与运行时素材同名但内容不同：可能是裁切前原件/旧版/变体，需结合 README/交接记录核对 |")
    md.append("| 交付未采用 | 否 | 放在 `delivery/` 但当前 `assets/` 没有同名文件 |")
    md.append("| 历史备份 | 否 | `previous/ old/ replaced/ _backup/ _originals_*` 等被替换件 |")
    md.append("| 参考图 | — | `_ref/ refs/` 出图参考，不参与采用 |")
    md.append("| 实机截图 | — | `_shots/` 实机验收截图 |\n")

    md.append("## 怎么查\n")
    md.append("- **按关键词**：`python tools/art_index.py find title_art`")
    md.append("- **只看未采用**：`python tools/art_index.py find --unused --batch 2026-12-22`")
    md.append("- **按状态**：`python tools/art_index.py find --status 同名候选`")
    md.append("- **Excel**：打开 `art_src/素材台账/UNUSED.csv`，按「是否采用 / 状态 / 批次」筛选")
    md.append("- **反查运行时素材来源**：`RUNTIME.csv` 按「运行时路径」查同内容/同名候选\n")

    md.append("## 新批次合规体检（%s 起，按规范检查）\n" % STD_CUTOFF)
    if not new_batches:
        md.append("暂无 %s 起的新批次（当前最新批次多为规范生效前历史目录，冻结不改名）。\n" % STD_CUTOFF)
    elif not audit:
        md.append("%d 个新批次全部合规。\n" % len(new_batches))
    else:
        md.append("| 批次 | 问题 |\n|---|---|")
        for b, msg in audit:
            md.append("| `%s` | %s |" % (b, msg))
        md.append("")

    md.append("## 按批次一览（新→旧）\n")
    md.append("| 批次 | 图数 | 采用 | 过程候选 | 同名候选 | 交付未采用 | 备份 | 参考 | 截图 | README | manifest |")
    md.append("|---|---:|---:|---:|---:|---:|---:|---:|---:|:-:|:-:|")

    def sort_key(b):
        m = re.match(r"^(\d{4}-\d{2}-\d{2})", b)
        return (m.group(1) if m else "0000-00-00", b)

    for b in sorted(stats, key=sort_key, reverse=True):
        s = stats[b]
        md.append("| `%s` | %d | %d | %d | %d | %d | %d | %d | %d | %s | %s |" % (
            b, s["total"], s[ST_ADOPTED], s[ST_PROCESS], s[ST_SAME_NAME],
            s[ST_DELIVERY_UNUSED], s[ST_BACKUP], s[ST_REF], s[ST_SHOT],
            "√" if s.get("readme") else "", "√" if s.get("manifest") else ""))
    md.append("")
    md.append("> 历史目录（%s 前）冻结：不改名、不迁移，仅在此登记；新批次必须按规范命名与分目录。\n" % STD_CUTOFF)

    with open(os.path.join(OUT, "INDEX.md"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(md))

    print("build ok: art_src %d images | adopted %d | unused %d | runtime %d | batches %d | %.1fs"
          % (total, cnt[ST_ADOPTED], len(unused), len(runtime), len(stats), time.time() - t0))
    print("out: %s" % OUT)
    return rows


def load_index():
    p = os.path.join(OUT, "INDEX.csv")
    if not os.path.exists(p):
        print("台账还没建：先跑 python tools/art_index.py build")
        sys.exit(2)
    with open(p, "r", encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def cmd_find(args):
    rows = load_index()
    kws = [k.lower() for k in args.keywords]
    out = []
    for r in rows:
        if kws and not all(k in r["路径"].lower() for k in kws):
            continue
        if args.status and args.status not in r["状态"]:
            continue
        if args.batch and args.batch not in r["批次"]:
            continue
        if args.adopted and r["是否采用"] != ADOPTED_YES:
            continue
        if args.unused and r["是否采用"] != ADOPTED_NO:
            continue
        out.append(r)
    if args.limit and len(out) > args.limit:
        shown = out[:args.limit]
    else:
        shown = out
    for r in shown:
        extra = ("  -> " + r["当前采用文件"]) if r["当前采用文件"] else ""
        print("%-6s %-7s %s%s" % (r["状态"], r["是否采用"], r["路径"], extra))
    print("-- %d 条命中（显示 %d 条）" % (len(out), len(shown)))
    if len(out) > len(shown):
        print("   （用 --limit 放大显示条数，或直接看 art_src/素材台账/INDEX.csv）")


def main():
    _fix_stdout()
    ap = argparse.ArgumentParser(description="图片素材总台账：构建 / 查找")
    sub = ap.add_subparsers(dest="cmd")
    sub.add_parser("build", help="重建 art_src/素材台账/")
    f = sub.add_parser("find", help="查询台账")
    f.add_argument("keywords", nargs="*", help="路径关键词（全部满足，不区分大小写）")
    f.add_argument("--status", default="", help="状态含该词：采用/过程候选/同名候选/交付未采用/历史备份/参考图/实机截图")
    f.add_argument("--batch", default="", help="批次目录名含该词")
    f.add_argument("--adopted", action="store_true", help="只看 是否采用=是")
    f.add_argument("--unused", action="store_true", help="只看 是否采用=否")
    f.add_argument("--limit", type=int, default=60, help="最多显示条数（0=全部）")
    args = ap.parse_args()
    if args.cmd == "find":
        cmd_find(args)
    else:
        build()


if __name__ == "__main__":
    main()
