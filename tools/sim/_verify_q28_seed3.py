"""seed 3 attempt_02 验收 + 与 attempt_01 的确定性对照（零训练、只读）。"""
import json, os, glob, hashlib
import torch

BASE = "runs/_q28_multiseed/s3"
r = json.load(open(os.path.join("runs/_q28_multiseed", "step_3.json"), encoding="utf-8"))
print("=== step_3.json ===")
for k in ("seed", "attempt", "rc", "secs", "integrity_ok", "games", "protocol",
          "wr190", "wr200", "wr250", "drop", "rebound", "residual", "reproduced",
          "best_iter", "best_loss"):
    print("  %-12s %s" % (k, r.get(k)))

a1 = os.path.join(BASE, "attempt_01")
a2 = os.path.join(BASE, "attempt_02")
snaps2 = sorted(glob.glob(os.path.join(a2, "snap_*.pt")))
print("=== attempt_02 快照 ===", len(snaps2), "份")

cv = json.load(open(os.path.join(a2, "curve.json"), encoding="utf-8"))
curve = cv["results"][0]["curve"]
print("  curve 点数", len(curve), "首末 iter", curve[0]["iter"], curve[-1]["iter"],
      "| 全点位", [row["iter"] for row in curve] == list(range(0, 251, 10)))

fl = json.load(open(os.path.join(a2, "flags.json"), encoding="utf-8"))
for k, v in fl.items():
    if isinstance(v, dict) and "flags" in v:
        print("  flags %-7s %d 局 胜 %d" % (k, len(v["flags"]), sum(v["flags"])))

print("=== 确定性：attempt_01 vs attempt_02 ===")
same = diff = 0
rows = []
for p in sorted(glob.glob(os.path.join(a1, "snap_*.pt"))):
    n = os.path.basename(p)
    q = os.path.join(a2, n)
    if not os.path.exists(q):
        print("  缺", n)
        continue
    h1 = hashlib.sha256(open(p, "rb").read()).hexdigest()
    h2 = hashlib.sha256(open(q, "rb").read()).hexdigest()
    if h1 == h2:
        same += 1
        continue
    diff += 1
    s1 = torch.load(p, map_location="cpu", weights_only=False)["model"]
    s2 = torch.load(q, map_location="cpu", weights_only=False)["model"]
    mx = max(float((s1[k].float() - s2[k].float()).abs().max()) for k in s1)
    rows.append((n, round(mx, 8)))
print("  字节全等 %d 份 / 字节不同 %d 份" % (same, diff))
if rows:
    print("  张量最大差（前 6）:", rows[:6])
    print("  首个差异:", rows[0])

# 退出码：全等 18 份 + 曲线 26 点 + 三组各 40 局才 0，否则非零（codex 2026-12-14 23:08 Q6 要求）
problems = []
if same != 18 or diff != 0:
    problems.append("快照字节全等 %d/18（差异 %d）" % (same, diff))
if [row["iter"] for row in curve] != list(range(0, 251, 10)):
    problems.append("曲线不是 0..250 步长 10")
for k in ("snap190", "snap200", "snap250"):
    got = fl.get(k, {}).get("flags") or []
    if len(got) != 40 or any(x not in (0, 1) for x in got):
        problems.append("%s flags 非法（%d 局）" % (k, len(got)))
if r.get("protocol") != 3 or not r.get("integrity_ok"):
    problems.append("step_3.json 协议/完整性不合格")
if problems:
    print("VERIFY_FAIL:", "；".join(problems))
    raise SystemExit(1)
print("VERIFY_OK 18/18 bytes identical, curve 26 points, flags 3x40")
raise SystemExit(0)
