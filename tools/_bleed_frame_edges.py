"""卡框素材边缘清理（R883）：去掉生成图残留的**白色羽化描边**，并给透明区做颜色扩散。

## 为什么要做
图生图的输出是白底，抠图时把轮廓外的 alpha 清零了，但**轮廓本身那 1~3px 的羽化像素**
还留着纯白 RGB（实测 forest 左缘：x=23 alpha 138 `(255,255,253)`、x=24 alpha 255 纯白，
再往里才是金属色）。728 口径下只有 2px，缩到 99×119 的手牌是 0.27px —— 但它对比度极高，
渲染出来就是卡牌外面一道白线。

R882 之前看不出来，是因为纸底 `card_paper` 铺满整卡、把这圈白边压在纸色上；R883 把纸底
内缩到框内之后，白边直接垫在战场 / 手牌背景上，一眼就看得到。

## 做两件事
1. **外沿白羽化清零**：从外部透明区向内最多 3px 的近白像素（`min(RGB) ≥ 228`）alpha 置 0。
   只处理贴着外部的一层，框体内部的金色高光（也有纯白像素）不受影响。
2. **颜色扩散（color bleed）**：所有 alpha=0 的像素 RGB 用邻近不透明像素的颜色迭代填满。
   不做这步的话，缩放插值仍会把透明区的白色平均进来 —— 白边会以"淡一点的白色"回来。

做完 alpha 通道不变（除了第 1 步清掉的羽化层），RGB 在不可见区域被换掉，肉眼无差。
用 `python tools/_bleed_frame_edges.py` 跑；原素材先备份到 `art_src/2026-11-23_frames/_bak_r883/`。
"""
import os
import shutil

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "assets", "ui")
BAK = os.path.join(ROOT, "art_src", "2026-11-23_frames", "_bak_r883")
KINDS = ["bard", "enemy", "forest", "mech", "common", "shadow"]

WHITE_MIN = 228      # 近白判据：三通道最小值
EDGE_DEPTH = 3       # 从外部透明区向内清多少层羽化像素
BLEED_ITERS = 14     # 颜色扩散迭代次数（只需覆盖缩放采样跨度，约 8~10px）


def _dilate(m):
    r = m.copy()
    r[1:, :] |= m[:-1, :]
    r[:-1, :] |= m[1:, :]
    r[:, 1:] |= m[:, :-1]
    r[:, :-1] |= m[:, 1:]
    return r


def process(path):
    im = Image.open(path).convert("RGBA")
    a = np.array(im).astype(np.int16)
    h, w = a.shape[:2]
    al = a[:, :, 3].astype(np.int16)
    rgb = a[:, :, :3].astype(np.int16)
    white = rgb.min(axis=2) >= WHITE_MIN

    # ① 外沿白羽化清零：从**所有**透明像素向外扩 `EDGE_DEPTH` 层，把贴着它的近白像素 alpha 置 0。
    # ⚠️ 不区分「外部」与「内部洞」（卡图窗 / 牌匾洞）：两处的白羽化都该清，且不必做 flood fill ——
    #    Pillow 13 的 `ImageDraw.floodfill()` 对 `Image.fromarray()` 出来的 L 图**不生效**
    #    （实测 unique 仍是 {0,255}，换成 `Image.new()` 才正常），所以第一版脚本清了 0 个像素。
    ext = al < 8
    cleared = 0
    for _ in range(EDGE_DEPTH):
        grow = _dilate(ext)
        cand = grow & (al > 0) & white
        if not cand.any():
            break
        al[cand] = 0
        cleared += int(cand.sum())
        ext = ext | cand

    # ② 颜色扩散：alpha=0 的像素用邻域不透明像素的颜色迭代填充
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
    Image.fromarray(out, "RGBA").save(path)
    return cleared, int((~known).sum())


def main():
    os.makedirs(BAK, exist_ok=True)
    for k in KINDS:
        for name in ("card_outer_frame_%s.png" % k, "card_outer_frame_%s_compact.png" % k):
            p = os.path.join(ASSETS, name)
            if not os.path.exists(p):
                continue
            bp = os.path.join(BAK, name)
            if not os.path.exists(bp):
                shutil.copy2(p, bp)
            cleared, left = process(p)
            print("%-34s 清掉白羽化 %5d px / 未填充 %d px" % (name, cleared, left))


if __name__ == "__main__":
    main()
