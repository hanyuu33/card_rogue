"""把 v17 的权重「升级」成 v18 的观测维度（1578 -> 2178），让新段 warm start。

为什么要做
----------
v18 打开了 `SIM_OBS_CTX=1`，观测向量从 1578 扩到 2178。扩出来的那 600 维是**追加在末尾**的
（encode.py: `STATE_DIM = BASE_STATE_DIM + CTX_DIM`），前 1578 列的语义一个都没变。
所以不需要从零学：把第一层 `body.0.weight` 的列补齐、新列置 0，网络输出与 v17 完全一致，
新输入先不参与决策，之后由梯度自己学权重。

只改一个张量
------------
实测 state_dict 里只有 `body.0.weight` (384, 1578) 的输入维是老维度；其余是 384x384 或
策略头，与观测宽度无关。`body.0.bias` 是 (384,) 也不用动。

优化器状态**故意丢掉**：Adam 的 exp_avg 形状跟着第一层走，硬搬会错位。
train_ppo 里 `opt.load_state_dict` 本来就有 try/except，没有 opt 就从头建 —— 相当于
优化器重启，动量损失可接受（比策略归零便宜得多）。

输出：runs/ppo_v18/last.pt，iter 写成上一段的目标收尾号（默认 4732），
train_ppo 以 `--resume` 读进来就从 4733 继续，编号体系与 v16/v17 一脉相承。
"""

import argparse
import os
import sys

import torch


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default="runs/_snap_v17_warm.pt")
    ap.add_argument("--dst", default="runs/ppo_v18/last.pt")
    ap.add_argument("--iter", type=int, default=4732, help="写进新 ckpt 的迭代号")
    ap.add_argument("--dry", action="store_true")
    args = ap.parse_args()

    sim = os.path.dirname(os.path.abspath(__file__))
    src = args.src if os.path.isabs(args.src) else os.path.join(sim, args.src)
    dst = args.dst if os.path.isabs(args.dst) else os.path.join(sim, args.dst)

    d = torch.load(src, map_location="cpu", weights_only=False)
    sd = d["model"]

    sys.path.insert(0, sim)
    os.environ["SIM_OBS_CTX"] = "1"
    import encode
    # ⚠️ 不能用「第一个二维张量的第二维」当老宽度 —— 实测第一个是 a_emb (1119, 64)，
    #    会把策略嵌入表当成输入层去补齐。老宽度只有一个权威来源：编码器的固定基数。
    old = encode.BASE_STATE_DIM
    new = encode.STATE_DIM
    print("对齐：老输入宽 %d -> 新输入宽 %d（BASE=%d）" % (old, new, encode.BASE_STATE_DIM))
    if new <= old:
        raise SystemExit("新维度没有变大（%d <= %d），不该走本脚本" % (new, old))

    n_pad = 0
    for k, v in list(sd.items()):
        if v.dim() == 2 and v.shape[1] == old:
            w = torch.zeros((v.shape[0], new), dtype=v.dtype)
            w[:, :old] = v
            sd[k] = w
            n_pad += 1
            print("  补齐 %s: %s -> %s" % (k, tuple(v.shape), tuple(w.shape)))
    if n_pad == 0:
        raise SystemExit("没找到输入维为 %d 的权重，状态字典结构可能变了" % old)

    out = {"model": sd, "iter": int(args.iter), "stage": 0,
           "arch": d.get("arch", "v2"), "hidden": d.get("hidden", 384),
           "score": None, "src": os.path.basename(src)}
    print("新 ckpt：iter=%d arch=%s hidden=%s（无 opt，优化器重启）"
          % (out["iter"], out["arch"], out["hidden"]))
    if args.dry:
        print("[dry] 不写盘")
        return 0

    os.makedirs(os.path.dirname(dst), exist_ok=True)
    torch.save(out, dst)
    print("已写 %s（%.1f MB）" % (dst, os.path.getsize(dst) / 1e6))

    # 严格校验：按新维度建网，strict=True 必须一次过
    import train_ppo
    m = train_ppo.Policy(int(out["hidden"]), str(out["arch"]))
    m.load_state_dict(out["model"], strict=True)
    print("校验：Policy(%d,%s).load_state_dict(strict=True) 通过" % (out["hidden"], out["arch"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
