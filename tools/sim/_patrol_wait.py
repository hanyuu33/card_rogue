# -*- coding: utf-8 -*-
"""巡检等待器：盯 v14->v15 交接、s23->s24 交接，一次性跑完写日志。"""
import os, time, csv

SIM = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(SIM, "runs", "_patrol_wait.log")


def log(msg):
    line = "%s %s" % (time.strftime("%H:%M:%S"), msg)
    print(line, flush=True)
    with open(OUT, "a", encoding="utf-8") as f:
        f.write(line + "\n")


def rows(p):
    if not os.path.exists(p):
        return []
    with open(p, newline="") as f:
        return [r for r in list(csv.reader(f))[1:] if len(r) > 5]


def last_iter(p):
    r = rows(p)
    return int(r[-1][0]) if r else -1


def main():
    open(OUT, "w", encoding="utf-8").close()
    t0 = time.time()
    v15_seen = False
    s24_seen = False
    deadline = t0 + 75 * 60
    while time.time() < deadline:
        p14 = os.path.join(SIM, "runs", "ppo_v14", "log.csv")
        p15 = os.path.join(SIM, "runs", "ppo_v15", "log.csv")
        p23 = os.path.join(SIM, "runs", "macro_s23", "log.csv")
        p24 = os.path.join(SIM, "runs", "macro_s24", "log.csv")
        i14, i15 = last_iter(p14), last_iter(p15)
        i23, i24 = last_iter(p23), last_iter(p24)
        if not v15_seen and i15 > 0:
            v15_seen = True
            log(">>> v15 已启动 iter=%d" % i15)
            tl = os.path.join(SIM, "runs", "ppo_v15", "train.log")
            hit = False
            if os.path.exists(tl):
                with open(tl, encoding="utf-8", errors="replace") as f:
                    txt = f.read()
                for line in txt.splitlines():
                    if "关卡加权" in line or "level" in line.lower() and "weight" in line.lower():
                        log("    train.log: " + line.strip())
                        hit = True
                        break
            if not hit:
                log("    !! train.log 未见关卡加权行，需核查")
        if not s24_seen and i24 > 0:
            s24_seen = True
            log(">>> s24 已启动 iter=%d" % i24)
        log("poll v14=%d v15=%d s23=%d s24=%d" % (i14, i15, i23, i24))
        if v15_seen and i15 >= 5 and s24_seen:
            log(">>> 两条交接均完成，退出")
            return
        time.sleep(60)
    log(">>> 等待超时")


if __name__ == "__main__":
    main()
