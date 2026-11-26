# -*- coding: utf-8 -*-
"""卡框素材「白底」透明化（R884）。

## 问题
R882 的 `_gen4_frames.py` 重建 alpha 时只做两件事：卡图窗置 0、**框外纯白**
（`all(RGB) >= 244`）置 0，其余一律 255。于是生成图残留的白底里，凡是不够白的
（灰白 238 / 浅粉白 / 渐变阴影）全被当成"框外深色描边"保留成不透明 —— 卡牌四周
就多出一圈白色矩形底板。实测 bard 顶行 `(238,231,231) alpha 255`、common 左上
`(251,250,252) alpha 255`、enemy 顶行 `(248,247,243) alpha 255`。

## 做法
不再靠"够不够白"猜，改成**从画布边缘做背景连通域**：
  1. 背景候选 = 低饱和亮色（`min(RGB) >= 225` 且 `S <= 0.12`）。
     卡框本体是米黄（common S≈0.21）/ 金线（S≈0.5）/ 珐琅色，全在判据之外；
     框内的银色金属高光虽然低饱和，但被描边围住、与边缘**不连通**，不会误伤。
  2. 只取与画布四边相连的那一块（即真正的"外部背景"），alpha 置 0。
  3. 沿新边界再清 3 层近白羽化（与 `_bleed_frame_edges.py` 同口径）。
  4. 对 alpha=0 区域做 14 轮邻域颜色扩散 —— 否则缩放插值会把白 RGB 平均回来，
     白边以"淡一点的白"复现。

跑法：`python tools/_fix_frame_alpha.py`（原图先备份到 `art_src/2026-11-23_frames/_bak_r884/`）。
`--dry` 只写预览到 `_shots/r884_dry/`，不动 assets。
"""
import os
import shutil
import sys
from collections import deque

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "assets", "ui")
BAK = os.path.join(ROOT, "art_src", "2026-11-23_frames", "_bak_r884")
DRY = os.path.join(ROOT, "_shots", "r884_dry")
KINDS = ["bard", "enemy", "forest", "mech", "common", "shadow"]

BG_MIN = 225      # 背景候选：三通道最小值下限
BG_SAT = 0.12     # 背景候选：饱和度上限
EDGE_DEPTH = 3    # 新边界外再清几层近白羽化
WHITE_MIN = 228   # 羽化判据
BLEED_ITERS = 14


def _dilate(m):
    r = m.copy()
    r[1:, :] |= m[:-1, :]
    r[:-1, :] |= m[1:, :]
    r[:, 1:] |= m[:, :-1]
    r[:, :-1] |= m[:, 1:]
    return r


def _flood(mask, seeds):
    """4 邻域连通域（只要与 seeds 相连的 mask 像素）。纯 Python BFS，几十万像素也够快。"""
    h, w = mask.shape
    seen = np.zeros((h, w), bool)
    q = deque()
    for y, x in seeds:
        if mask[y, x] and not seen[y, x]:
            seen[y, x] = True
            q.append((y, x))
    while q:
        y, x = q.popleft()
        if y > 0 and mask[y - 1, x] and not seen[y - 1, x]:
            seen[y - 1, x] = True
            q.append((y - 1, x))
        if y + 1 < h and mask[y + 1, x] and not seen[y + 1, x]:
            seen[y + 1, x] = True
            q.append((y + 1, x))
        if x > 0 and mask[y, x - 1] and not seen[y, x - 1]:
            seen[y, x - 1] = True
            q.append((y, x - 1))
        if x + 1 < w and mask[y, x + 1] and not seen[y, x + 1]:
            seen[y, x + 1] = True
            q.append((y, x + 1))
    return seen


def process(path):
    im = Image.open(path).convert("RGBA")
    a = np.array(im).astype(np.int16)
    h, w = a.shape[:2]
    rgb = a[:, :, :3]
    al = a[:, :, 3]

    mx = rgb.max(axis=2).astype(np.float32)
    mn = rgb.min(axis=2).astype(np.float32)
    sat = (mx - mn) / np.maximum(mx, 1.0)
    cand = (mn >= BG_MIN) & (sat <= BG_SAT)

    seeds = [(0, x) for x in range(w)] + [(h - 1, x) for x in range(w)]
    seeds += [(y, 0) for y in range(h)] + [(y, w - 1) for y in range(h)]
    bg = _flood(cand, seeds)

    # ① 外部背景 → 透明
    killed = int((bg & (al > 0)).sum())
    al[bg] = 0

    # ② 沿新边界清近白羽化
    white = mn >= WHITE_MIN
    ext = al < 8
    feathered = 0
    for _ in range(EDGE_DEPTH):
        grow = _dilate(ext)
        c = grow & (al > 0) & white
        if not c.any():
            break
        al[c] = 0
        feathered += int(c.sum())
        ext = ext | c

    # ③ 颜色扩散（alpha=0 的 RGB 用邻域颜色迭代填满）
    known = al > 0
    col = rgb.astype(np.float32).copy()
    nb = ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1))
    for _ in range(BLEED_ITERS):
        acc = np.zeros_like(col)
        cnt = np.zeros((h, w), np.float32)
        for dy, dx in nb:
            ks = np.zeros((h, w), bool)
            cs = np.zeros((h, w, 3), np.float32)
            ys = slice(max(0, dy), h + min(0, dy))
            yd = slice(max(0, -dy), h + min(0, -dy))
            xs = slice(max(0, dx), w + min(0, dx))
            xd = slice(max(0, -dx), w + min(0, -dx))
            ks[yd, xd] = known[ys, xs]
            cs[yd, xd] = col[ys, xs]
            acc += cs * ks[:, :, None]
            cnt += ks
        fill = (~known) & (cnt > 0)
        if not fill.any():
            break
        col[fill] = acc[fill] / cnt[fill][:, None]
        known |= fill

    out = np.dstack([np.clip(col, 0, 255).astype(np.uint8),
                     np.clip(al, 0, 255).astype(np.uint8)])
    return Image.fromarray(out, "RGBA"), killed, feathered, bg


def main():
    dry = "--dry" in sys.argv
    if dry:
        os.makedirs(DRY, exist_ok=True)
    else:
        os.makedirs(BAK, exist_ok=True)
    tiles = []
    for k in KINDS:
        for name in ("card_outer_frame_%s.png" % k, "card_outer_frame_%s_compact.png" % k):
            p = os.path.join(ASSETS, name)
            if not os.path.exists(p):
                continue
            img, killed, feathered, bg = process(p)
            if dry:
                img.save(os.path.join(DRY, name))
            else:
                bp = os.path.join(BAK, name)
                if not os.path.exists(bp):
                    shutil.copy2(p, bp)
                img.save(p)
            print("%-34s 背景透明 %6d px / 羽化 %4d px" % (name, killed, feathered))
            if name.endswith("_compact.png") or "_compact" in name:
                continue
            t = img.copy().resize((260, 314), Image.LANCZOS)
            plate = Image.new("RGBA", t.size, (70, 70, 70, 255))
            # 棋盘格
            for cy in range(0, 314, 10):
                for cx in range(0, 260, 10):
                    if ((cx // 10) + (cy // 10)) % 2 == 0:
                        plate.paste((100, 100, 100, 255), (cx, cy, min(cx + 10, 260), min(cy + 10, 314)))
            plate.alpha_composite(t)
            tiles.append(plate)
    if tiles:
        cols = 3
        rows = (len(tiles) + cols - 1) // cols
        sheet = Image.new("RGBA", (260 * cols + 10 * (cols + 1), 314 * rows + 10 * (rows + 1)), (30, 30, 30, 255))
        for i, t in enumerate(tiles):
            x = 10 + (i % cols) * 270
            y = 10 + (i // cols) * 324
            sheet.alpha_composite(t, (x, y))
        sheet.convert("RGB").save(os.path.join(ROOT, "_shots", "r884_after_check.png"))
        print("预览 -> _shots/r884_after_check.png")


if __name__ == "__main__":
    main()
