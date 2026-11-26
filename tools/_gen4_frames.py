# -*- coding: utf-8 -*-
"""R882：卡框素材统一重排（gen4 图生图 → 728x878 游戏资产）。

与 R880 的 `_gen3_frame.py` 的差别：
  · 不再做分段映射（分段映射会把上边框的叶纹拉长/压扁）。gen4 的生成图**本身就是**
    目标版式（大牌匾 + 直线上沿），所以整张等比拉伸到 728×878 即可，零变形；
  · 牌匾染色层不再画圆角矩形，而是**直接用纸面像素的形状**——这版牌匾是
    「四角内凹 + 双层台阶」的花窗形，矩形盖不住也不贴合。

产出（每个 kind）：
  assets/ui/card_outer_frame_<kind>.png          728×878 整框（框外 + 卡图窗 alpha=0）
  assets/ui/card_outer_frame_<kind>_compact.png  同源副本
  assets/ui/card_plate_<kind>.png                纸面灰度层（乘稀有度色）
  _shots/_gen4_frame/<kind>/_cmp.png             预览

用法：python tools/_gen4_frames.py [kind ...]
"""
import os
import sys
from collections import deque

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "_shots", "_gen4_frame")
TW, TH = 728, 878
TW_SRC = 1024  # gen4 生成图的边长（牌匾居中用）

# gen4 生成图（1024×1024，白底）
## 目标牌匾高度（源图 1024 口径）。R877 在 728×878 上是 143 高 → 源图 167；
## 这里取 160（≈ +20% 纵向放大，四角叶纹几乎不变形），落到 728 口径是 137。
PLATE_H = 160

## ⚠️ 只放不缩：纵向缩放会把「四角叶纹 / 齿轮」一并拉长，所以**只在牌匾偏矮时放大**，
## 已经够高的（mech 178 / shadow 192 / bard 165）原样保留 —— 硬缩回去会在窗顶留一条
## 旧绿边（缩放只能覆盖 band 顶部，band 底下那几行还是原来的颜色，反而更脏）。

SOURCES = {
    "forest": "_shots/frames_gen4/这是一张奇幻卡牌外框素材_正方形_白底__请以输入图为唯一依_2026-11-26T04-30-48.png",
    "mech": "_shots/frames_gen5/这是一张奇幻卡牌外框素材_正方形_白底__主题是琥珀铜橙色珐_2026-11-26T04-37-15.png",
    "shadow": "_shots/frames_gen5/这是一张奇幻卡牌外框素材_正方形_白底__主题是深紫珐琅___2026-11-26T04-37-28.png",
    "enemy": "_shots/frames_gen5/这是一张奇幻卡牌外框素材_正方形_白底__主题是暗红珐琅___2026-11-26T04-37-49.png",
    "bard": "_shots/frames_gen5/这是一张奇幻卡牌外框素材_正方形_白底__主题是雾蓝色珐琅__2026-11-26T04-37-58.png",
    "common": "_shots/frames_gen5/这是一张奇幻卡牌外框素材_正方形_白底__主题是象牙白珐琅__2026-11-26T04-38-18.png",
}


def _flood(mask, seeds):
    h, w = mask.shape
    seen = np.zeros((h, w), bool)
    q = deque()
    for y, x in seeds:
        if mask[y, x] and not seen[y, x]:
            seen[y, x] = True
            q.append((y, x))
    while q:
        y, x = q.popleft()
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            ny, nx = y + dy, x + dx
            if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and not seen[ny, nx]:
                seen[ny, nx] = True
                q.append((ny, nx))
    return seen


def _largest(mask, y0=0, y1=None):
    h, w = mask.shape
    y1 = h if y1 is None else y1
    lab = np.zeros((h, w), np.int32)
    best = (0, None)
    cur = 0
    for y in range(y0, y1):
        for x in range(w):
            if mask[y, x] and lab[y, x] == 0:
                cur += 1
                q = deque([(y, x)])
                lab[y, x] = cur
                cnt = 0
                mnx = mxx = x
                mny = mxy = y
                while q:
                    cy, cx = q.popleft()
                    cnt += 1
                    mnx = min(mnx, cx)
                    mxx = max(mxx, cx)
                    mny = min(mny, cy)
                    mxy = max(mxy, cy)
                    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                        ny, nx = cy + dy, cx + dx
                        if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and lab[ny, nx] == 0:
                            lab[ny, nx] = cur
                            q.append((ny, nx))
                if cnt > best[0]:
                    best = (cnt, (mnx, mny, mxx, mxy), lab == cur)
    if best[0] == 0:
        return None, None, None
    return best[0], best[1], best[2]


def stretch_plate(im, plate, win_top, frame_bbox, target_h, dx=0):
    """把「上边框整条」按纵向放大，牌匾随之一同变高。

    ｜为什么是整条一起缩放｜—— 只缩放牌匾本身就必须给它垫底色：垫平色会露块、
    克隆底纹会铺出镜像的叶子、逐行复制会出现横条（三种都试过，都在 `_shots/_g4_*` 里）。
    整条纵向放大的好处是**零重采样接缝**：上边框内部的一切（外沿金边、四角叶纹、牌匾、
    珐琅底）按同一比例变高，本来就是一幅画；卡图窗上沿随之下移，窗内本来就是空的，
    接缝处上下都只有竖向的边框线，纵向缩放不影响它们的横向位置。

    代价：四角叶纹会纵向拉长，所以倍数控制在 1.2 以内（约 +20%，肉眼几乎看不出）。

    返回（新图, 新纸面 bbox, 新窗顶 y）。
    """
    w, h = im.size
    x0, y0, x1, y1 = plate
    f = target_h / float(y1 - y0)
    new_top = int(round(win_top * f))
    band = im.crop((0, 0, w, win_top)).resize((w, new_top), Image.LANCZOS)
    out = im.copy()
    out.paste(band, (0, 0))
    nb = (x0, int(round(y0 * f)), x1, int(round(y1 * f)))
    return out, nb, new_top


def analyze(path, white_th=244, cream_b=225):
    if not isinstance(path, Image.Image):
        path = Image.open(path)
    im = path.convert("RGB")
    a = np.asarray(im).astype(np.int16)
    h, w, _ = a.shape
    R, G, B = a[:, :, 0], a[:, :, 1], a[:, :, 2]

    white = (R >= white_th) & (G >= white_th) & (B >= white_th)
    seeds = [(y, x) for x in range(w) for y in (0, h - 1)]
    seeds += [(y, x) for y in range(h) for x in (0, w - 1)]
    ext = _flood(white, seeds)

    ys, xs = np.where(~ext)
    fb = (int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max()))

    # 卡图窗 = 被框围住的纯白最大连通域
    inner = white & ~ext
    _, wb, wmask = _largest(inner)

    # 牌匾纸面 = 顶部区域的米色（低饱和暖色）。
    # ⚠️ 纸面靠金边那一圈是**暗米色**（B≈122，比中心低 30），用 B>125 会把它判成"非纸面"，
    #    染完就在牌匾内侧留下一圈没上色的米边。改用「亮度 + 饱和度」判据：
    #    纸面 S≈0.33~0.47，金边 S≈0.5~0.94 —— S<0.50 这条线正好把金线挡在外面。
    mx = np.maximum(np.maximum(R, G), B).astype(np.float32)
    mn = np.minimum(np.minimum(R, G), B).astype(np.float32)
    sat = (mx - mn) / np.maximum(mx, 1.0)
    cream = (R > 190) & (G > 160) & (B > 100) & (B < cream_b) & (R - B > 18) & (sat < 0.50)
    cream[int(h * 0.30):, :] = False
    _, pb, pmask = _largest(cream, 0, int(h * 0.30))

    return dict(im=im, arr=a, frame_bbox=fb, win=wb, win_mask=wmask,
                plate=pb, plate_mask=pmask)


def build(kind, path, preview=True):
    d = analyze(path)
    if PLATE_H and (d["plate"][3] - d["plate"][1]) < PLATE_H:
        d2 = d
        im2, plate2, top2 = stretch_plate(d["im"], d["plate"], d["win"][1],
                                         d["frame_bbox"], PLATE_H)
        d = analyze(im2)
        # 起稿用的 plate/win 换成放大后的（analyze 重新量过，直接用）
        print("[%s] 牌匾 %s -> %s  窗顶 %d -> %d"
              % (kind, d2["plate"], d["plate"], d2["win"][1], d["win"][1]))
    fb, wb, pb = d["frame_bbox"], d["win"], d["plate"]
    a = d["arr"].astype(np.uint8)
    h, w = a.shape[:2]

    alpha = np.full((h, w), 255, np.uint8)
    alpha[d["win_mask"]] = 0
    # R884：框外背景**一律透明**，不再靠「够不够白」猜。
    # 旧写法只清 `all(RGB) >= 244` 的纯白，其余框外像素强制 255 —— 生成图白底里
    # 灰白 (238,231,231) / 浅粉白 / 渐变阴影全被当成「框外深色描边」留下来，
    # 卡牌四周就多出一圈白色矩形底板（R884 前的线上资产就是这个状态）。
    # 新判据：从画布四边做「低饱和亮色」连通域 = 外部背景。卡框本体是米黄（S≈0.21）
    # 或金/银/珐琅色，都不在判据内；框内的银色高光虽低饱和，但被描边围住、与四边
    # 不连通，不会被误清。清完仍建议跑一遍 `_bleed_frame_edges.py` 收尾化。
    ai = a.astype(np.int16)
    _mx = ai.max(axis=2).astype(np.float32)
    _mn = ai.min(axis=2).astype(np.float32)
    _sat = (_mx - _mn) / np.maximum(_mx, 1.0)
    _cand = (_mn >= 225) & (_sat <= 0.12)
    _seeds = [(0, x) for x in range(w)] + [(h - 1, x) for x in range(w)]
    _seeds += [(y, 0) for y in range(h)] + [(y, w - 1) for y in range(h)]
    alpha[_flood(_cand, _seeds)] = 0

    rgba = np.dstack([a, alpha])
    frame = Image.fromarray(rgba, "RGBA").resize((TW, TH), Image.LANCZOS)

    os.makedirs(os.path.join(OUT, kind), exist_ok=True)
    frame.save(os.path.join(OUT, kind, "card_outer_frame_%s.png" % kind))

    # 纸面 mask 会有斑驳小洞（纸纹的暗斑被判定成"非纸面"）→ 逐行填满。
    # 牌匾是横向凸形，逐行取 min..max 就是它的真实轮廓，比形态学闭运算稳。
    pm_mask = d["plate_mask"].copy()
    for y in range(pm_mask.shape[0]):
        xs = np.where(pm_mask[y])[0]
        if xs.size:
            pm_mask[y, xs.min():xs.max() + 1] = True

    # 牌匾染色层：直接用纸面像素形状（花窗形），灰度归一化后乘稀有度色。
    # 全程在**源图坐标**做，最后一次性缩到 728×878 —— 中途改尺寸会让纸纹和 mask 错位。
    pm = Image.fromarray((pm_mask * 255).astype(np.uint8))
    pm = pm.filter(ImageFilter.GaussianBlur(1.2))
    sm = np.asarray(pm).astype(np.float32) / 255.0
    rgb = np.asarray(d["im"].convert("RGB")).astype(np.float32)
    lum = 0.299 * rgb[:, :, 0] + 0.587 * rgb[:, :, 1] + 0.114 * rgb[:, :, 2]
    base = lum[sm > 0.5].mean() if (sm > 0.5).any() else 200.0
    g8 = np.clip(lum / max(1.0, base) * 255.0, 0, 255).astype(np.uint8)
    plate = np.dstack([g8, g8, g8, (sm * 253).astype(np.uint8)])
    Image.fromarray(plate, "RGBA").resize((TW, TH), Image.LANCZOS).save(
        os.path.join(OUT, kind, "card_plate_%s.png" % kind))

    def frac(box):
        return [round(box[0] / w, 4), round(box[1] / h, 4),
                round(box[2] / w, 4), round(box[3] / h, 4)]

    print("[%s] frame %s  window %s  plate %s" % (kind, fb, wb, pb))
    print("  FRAME_ART  %s" % frac(wb))
    print("  FRAME_PLATE %s" % frac(pb))
    print("  牌匾实尺寸 %dx%d" % (round((pb[2] - pb[0]) * TW / w), round((pb[3] - pb[1]) * TH / h)))

    if preview:
        f = Image.open(os.path.join(OUT, kind, "card_outer_frame_%s.png" % kind)).convert("RGBA")
        p = Image.open(os.path.join(OUT, kind, "card_plate_%s.png" % kind)).convert("RGBA")
        base_img = Image.new("RGBA", (TW, TH), (60, 80, 105, 255))
        base_img = Image.alpha_composite(base_img, f)
        t = Image.new("RGBA", (TW, TH), (34, 162, 103, 255))
        t.putalpha(p.split()[3].point(lambda v: int(v * 0.62)))
        base_img = Image.alpha_composite(base_img, t)
        base_img.convert("RGB").save(os.path.join(OUT, kind, "_prev.png"))
        Image.open(os.path.join(OUT, kind, "_prev.png")).resize((99, 119), Image.LANCZOS).resize(
            (99 * 6, 119 * 6), Image.NEAREST).save(os.path.join(OUT, kind, "_hand.png"))


if __name__ == "__main__":
    kinds = sys.argv[1:] or list(SOURCES)
    for k in kinds:
        build(k, os.path.join(ROOT, SOURCES[k]))
