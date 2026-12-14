"""独立负测：不引用 test_eval_seed_plan 的任何断言，直接打模块接口（2026-12-15 02:10 档）。

覆盖 codex 硬化后的六条契约：
  1. 空排除集重生成 → 清单哈希必须 == 冻结 512BA0D8（证明排除集不改动历史结论）
  2. 注入任一历史题 → 该板整板跳过、起点顺延、哈希变化（证明排除是功能而非空跑）
  3. 坏输入（坏 JSON / 布尔 seed / 越界 / 文件内重复 / 空数组 / 缺件）→ ValueError
  4. 冻结原件被改 → main() 返回 3（且不生成候选）
  5. 冻结件已被污染 → main() 返回 3（且不生成候选）
  6. 任何路径下 runs/_eval_seed_plan.json 字节不变
"""
import contextlib
import hashlib
import io
import json
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

SIM = Path(__file__).resolve().parent
sys.path.insert(0, str(SIM))
import _eval_seed_plan as plan  # noqa: E402

FROZEN = "512BA0D8A46A73BED024D3715BBF10667B8A9461966A7DFF12E84F4D079BA642"
fails = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + (f"  [{detail}]" if detail and not cond else ""))
    if not cond:
        fails.append(name)


def main():
    before = plan.OUT.read_bytes()
    check("冻结原件开始时字节已知", hashlib.sha256(before).hexdigest().upper() == plan.FILE_SHA)

    # 1. 空排除集 → 与冻结清单同哈希（排除逻辑对历史不产生副作用）
    r = plan.generate({})
    check("1 空排除集 → 冻结哈希", r["manifest_sha256"] == FROZEN, r["manifest_sha256"])
    check("1 空排除集 → 0 跳过", len(r["skipped"]) == 0, str(len(r["skipped"])))
    check("1 ok=True", r["ok"] is True)

    # 2. 注入历史题 → 整板跳过 + 起点顺延 + 哈希变化
    first = plan.panel_seeds(plan.START_SEED)
    r2 = plan.generate({first[5]: {"unit:test"}})
    check("2 首板整板跳过", [s["eval_seed"] for s in r2["skipped"]] == [plan.START_SEED],
          json.dumps([s["eval_seed"] for s in r2["skipped"]]))
    check("2 起点顺延到 +1", r2["plan"][0]["eval_seed"] == plan.START_SEED + 1)
    check("2 哈希因此变化", r2["manifest_sha256"] != FROZEN)
    check("2 跳过记录字段齐", set(r2["skipped"][0]) == {"root", "panel", "eval_seed", "why", "hits", "sample", "source"},
          json.dumps(sorted(r2["skipped"][0])))
    check("2 命中数与样本一致", r2["skipped"][0]["hits"] == 1 and r2["skipped"][0]["sample"] == [first[5]])
    check("2 来源被记录", "unit:test" in r2["skipped"][0]["source"])

    # 3. 坏输入
    bad = ["{", "{}", "[]", "[null]", "[{}]", '[{"seed":true}]', '[{"seed":1.5}]',
           '[{"seed":1,"seed":2}]', '[{"seed":0}]', '[{"seed":1000000001}]',
           '[{"seed":1},{"seed":1}]', '[NaN]', '[{"seed":1e9}]']
    with TemporaryDirectory() as tmp:
        p = Path(tmp) / "eval_bad.json"
        for text in bad:
            p.write_text(text, encoding="utf-8")
            try:
                plan.read_eval(p)
                ok = False
            except ValueError:
                ok = True
            check(f"3 坏件拒绝 {text[:28]}", ok)
        # 缺件：索引存在但 runs 下没有这些文件
        try:
            plan.exclusions(Path(tmp))
            ok = False
        except ValueError:
            ok = True
        check("3 缺件非零（ValueError）", ok)

    # 4/5. main() 的冻结闸：原件被改 / 已污染 → 3，且不生成候选
    calls = {"n": 0}
    real_gen = plan.generate

    def spy(existing):
        calls["n"] += 1
        return real_gen(existing)

    plan.generate = spy
    try:
        # 4. 原件被改：必须打桩 exclusions，否则空临时目录会先报「缺历史」，
        # 落进 input/IO 分支（同为 3）而根本走不到 FILE_SHA 闸。断言具体文案才算钉死分支。
        with TemporaryDirectory() as tmp:
            tampered = Path(tmp) / "tampered.json"
            tampered.write_bytes(before + b" ")
            real_out, real_excl = plan.OUT, plan.exclusions
            plan.OUT = tampered
            plan.exclusions = lambda _runs: {}
            err = io.StringIO()
            try:
                with contextlib.redirect_stderr(err):
                    rc4 = plan.main()
            finally:
                plan.OUT = real_out
                plan.exclusions = real_excl
            check("4 原件被改 → rc=3", rc4 == 3, str(rc4))
            check("4 走的是 FILE_SHA 闸", "frozen file changed; quarantine" in err.getvalue(),
                  err.getvalue().strip()[:120])
            check("4 未被缺件分支截走", "missing history" not in err.getvalue(),
                  err.getvalue().strip()[:120])

        dirty = json.loads(before)
        dirty["plan"][0]["seeds"][0] = 987654321
        # 5. FILE_SHA 闸：同上，必须打桩 exclusions 才走得到。
        with TemporaryDirectory() as tmp:
            bad_out = Path(tmp) / "dirty.json"
            bad_out.write_bytes(json.dumps(dirty).encode())
            real_out, real_file_sha, real_excl = plan.OUT, plan.FILE_SHA, plan.exclusions
            plan.OUT = bad_out
            plan.exclusions = lambda _runs: {}
            err5 = io.StringIO()
            try:
                with contextlib.redirect_stderr(err5):
                    rc5 = plan.main()
            finally:
                plan.OUT = real_out
                plan.FILE_SHA = real_file_sha
                plan.exclusions = real_excl
            check("5 冻结件被篡改 → rc=3", rc5 == 3, str(rc5))
            check("5 走的是 FILE_SHA 闸且未报缺件",
                  "frozen file changed; quarantine" in err5.getvalue() and "missing history" not in err5.getvalue(),
                  err5.getvalue().strip()[:120])

        # 5b. 精确打到「污染闸」：文件哈希闸放行（FILE_SHA 改成脏件哈希），
        # 但排除集里含冻结清单中的题号 → 必须是 rc=3 且不调用 generate。
        with TemporaryDirectory() as tmp:
            bad_out = Path(tmp) / "dirty2.json"
            bad_out.write_bytes(json.dumps(dirty).encode())
            real_out, real_file_sha = plan.OUT, plan.FILE_SHA
            real_excl = plan.exclusions
            plan.OUT = bad_out
            plan.FILE_SHA = hashlib.sha256(bad_out.read_bytes()).hexdigest().upper()
            plan.exclusions = lambda _runs: {987654321: {"unit:dirty"}}
            err5b = io.StringIO()
            try:
                with contextlib.redirect_stderr(err5b):
                    rc5b = plan.main()
            finally:
                plan.OUT = real_out
                plan.FILE_SHA = real_file_sha
                plan.exclusions = real_excl
            check("5b 污染闸专测 → rc=3", rc5b == 3, str(rc5b))
            check("5b 走到污染分支", "STOP: retire and preregister" in err5b.getvalue(),
                  err5b.getvalue().strip()[:120])
            check("5b 报的是题号命中", "frozen_overlap" in err5b.getvalue(),
                  err5b.getvalue().strip()[:120])
    finally:
        plan.generate = real_gen

    check("4/5 冻结件异常时未调用 generate", calls["n"] == 0, str(calls["n"]))

    # 6. 原件字节不变
    check("6 原件字节不变", plan.OUT.read_bytes() == before)

    print(f"\nfails={len(fails)}")
    print("RESULT=" + ("PASS" if not fails else "FAIL:" + ",".join(fails)))
    return 0 if not fails else 2


if __name__ == "__main__":
    sys.exit(main())
