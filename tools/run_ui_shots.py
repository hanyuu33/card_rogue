# -*- coding: utf-8 -*-
"""UI 实机截图验收（R1080）：真实窗口渲染的多语言 / 两分辨率截图 + 基线像素差异。

`_verify.py` 里的 `uibase` 套件是 headless 的文本/布局度量基线；本工具补它测不到的一层：
**真实渲染**下的字体光栅化、缩放、九宫格边缘、文字压框等像素问题。

## 用法

    python tools/run_ui_shots.py --list                   # 看默认语言/分辨率/场景
    python tools/run_ui_shots.py --out _ui_shots          # 采集（会开一个游戏窗口，跑完自动关）
    python tools/run_ui_shots.py --base _ui_shots --out _ui_shots_new   # 采集 + 与基线比较
    python tools/run_ui_shots.py --compare _ui_shots _ui_shots_new      # 只比较（headless，纯 CPU 解码）

选项：--langs zh,en / --res 1280x720,1920x1080 / --scenes title,battle / --frames 12
      --threshold 0.01（采样像素差异比例阈值，默认 1%）

## 输出

    <out>/<lang>/<WxH>/<scene>.png   （窗口多大图就多大：1280x720 或 1920x1080）

## 注意

* 采集会**弹出一个真实游戏窗口**数十秒（逐场景渲染 12 帧后截图），请勿在演示/录屏时跑；
  `--compare` 不弹窗口（不需要渲染）。
* 像素比较是抽样的（步长 4，RGB 任一通道差 > 24 记为差异像素），阈值默认 1%：
  待机动画/粒子/字号 hinting 会让比率有小幅抖动，基线应在同一台机器、同一版本下采集；
  超过阈值只代表「需要人看一眼」，不自动等于 bug。
* 基线目录不要提交进 git（每张 1~2MB，几十张即上百 MB）；放本机或外部留档。

退出码：0 = 采集成功 / 比较全部在阈值内；1 = 有超阈值或缺失；2 = 用法/环境错误。
"""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GD_SCRIPT = "res://tools/ui_shots.gd"

LANGS = ["zh", "zh_hant", "en", "ja", "es", "ru", "pt"]
RES = ["1280x720", "1920x1080"]
SCENES = ["title", "class_pick", "map", "battle", "shop", "event_rest", "gallery", "settings"]


def _norm(p):
    """Godot 的 DirAccess/FileAccess 用正斜杠绝对路径更稳（Windows 反斜杠有时不认）。"""
    return os.path.abspath(p).replace("\\", "/")


def _find_godot():
    cands = [
        os.environ.get("GODOT_BIN", ""),
        os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64_console.exe"),
        os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot",
                     "Godot_v4.3-stable_win64.exe"),
    ]
    for p in cands:
        if p and os.path.isfile(p):
            return p
    from shutil import which
    found = which("godot")
    if found:
        return found
    sys.exit("[run_ui_shots] 找不到 Godot 4.3：设 GODOT_BIN 环境变量")


def main():
    args = sys.argv[1:]
    if "--list" in args or not args:
        print("默认语言：" + ",".join(LANGS))
        print("默认分辨率：" + ",".join(RES))
        print("默认场景：" + ",".join(SCENES))
        print("采集输出默认：user://ui_shots（建议显式 --out 到项目外/临时目录）")
        print(__doc__)
        return 0 if "--list" in args else 2
    godot = _find_godot()

    # 提取 --base / --out / --threshold；其余（--langs/--res/--scenes/--frames）透传给 gd
    kv = {}
    fwd = []
    i = 0
    while i < len(args):
        a = args[i]
        if a in ("--base", "--out", "--threshold") and i + 1 < len(args):
            kv[a] = _norm(args[i + 1]) if a != "--threshold" else args[i + 1]
            i += 2
            continue
        if a not in ("--base",):
            fwd.append(a)
        i += 1

    if "--compare" in args:
        # 只比较（headless，纯 CPU 解码 PNG）
        base = kv.get("--base") or _pos_after(args, "--compare", 0)
        new = kv.get("--out") or _pos_after(args, "--compare", 1)
        if not base or not new:
            print("用法：--compare <base_dir> <new_dir> [--threshold 0.01]")
            return 2
        cmd = [godot, "--headless", "--path", ROOT, "--script", GD_SCRIPT, "--",
               "--compare", _norm(base), _norm(new)]
        if "--threshold" in kv:
            cmd += ["--threshold", kv["--threshold"]]
        return subprocess.call(cmd, cwd=ROOT)

    # 采集：真实窗口
    out_arg = kv.get("--out")
    capture = [a for a in fwd if a != "--compare"]
    if out_arg:
        # --out 已在 kv 中，重建到 capture
        capture += ["--out", out_arg]
    cmd = [godot, "--path", ROOT, "--script", GD_SCRIPT, "--"] + capture
    rc = subprocess.call(cmd, cwd=ROOT)
    if rc != 0 or "--base" not in kv:
        return rc
    # 采集后自动与基线比较（headless）
    base = kv["--base"]
    new = out_arg or "user://ui_shots"
    if new.startswith("user://"):
        print("自动比较需要 --out 为实际目录（当前 user:// 路径），跳过比较")
        return rc
    cmp_cmd = [godot, "--headless", "--path", ROOT, "--script", GD_SCRIPT, "--",
               "--compare", _norm(base), _norm(new)]
    if "--threshold" in kv:
        cmp_cmd += ["--threshold", kv["--threshold"]]
    return subprocess.call(cmp_cmd, cwd=ROOT)


def _pos_after(args, flag, n):
    """取 `--compare a b` 里 flag 之后的第 n 个非 -- 参数。"""
    if flag not in args:
        return None
    idx = args.index(flag)
    rest = [a for a in args[idx + 1:] if not a.startswith("--")]
    return rest[n] if len(rest) > n else None


if __name__ == "__main__":
    sys.exit(main())
