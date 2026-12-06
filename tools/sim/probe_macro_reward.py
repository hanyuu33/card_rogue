"""探针：验证「买上限 / 拿遗物」在局外回报里真的变成了正分（R1023）。

为什么单独写：奖励改动最容易「看起来改了、其实没生效」——
常量加进去了，但发分的那条路径没走到（或者被 _refresh 里的重置吃掉）。
这里直接开一局，走到含「+5 最大生命」的商店选项，单步执行并打印 reward。

用法：python probe_macro_reward.py --port 8794 --seed 4242
"""
import argparse

from run_env_client import RunEnvClient


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8794)
    ap.add_argument("--seed", type=int, default=4242)
    ap.add_argument("--max-decisions", type=int, default=260)
    args = ap.parse_args()

    env = RunEnvClient(port=args.port)
    o = env.reset(difficulty=0, seed=args.seed, battle="auto")
    found = 0
    for t in range(args.max_decisions):
        if o.get("done"):
            break
        opts = o.get("opts") or []
        labels = [str(x.get("label", "")) for x in opts]
        run = o.get("run") or {}
        # 挑「+N 最大生命」或「删除一张卡」这类花钱变强的选项
        pick = -1
        for i, s in enumerate(labels):
            if "最大生命" in s or "信物" in s or "遗物" in s:
                pick = i
                break
        if pick >= 0:
            before = (int(run.get("max_hp", 0)), int(run.get("hp", 0)),
                      int(run.get("gold", 0)), len(run.get("relics") or []))
            r = env.step(pick)
            run2 = r.get("run") or {}
            after = (int(run2.get("max_hp", 0)), int(run2.get("hp", 0)),
                     int(run2.get("gold", 0)), len(run2.get("relics") or []))
            print("第 %d 步 │ 选「%s」\n  (上限,血,金,遗物) %s → %s\n  reward = %+0.3f"
                  % (t, labels[pick], before, after, float(r.get("reward", 0.0))))
            found += 1
            o = r
            if found >= 4:
                break
            continue
        # 其他情况就走第一个选项，把局面推下去
        o = env.step(0)
    if not found:
        print("⚠️ 这一局没走到「买上限 / 遗物」类选项（换个 seed 再试）")
    env.close()
    print("DONE")


if __name__ == "__main__":
    main()
