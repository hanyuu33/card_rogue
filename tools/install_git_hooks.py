# -*- coding: utf-8 -*-
"""把仓库自带的 git hooks 装进 .git/hooks/（R953b）。

`.git/hooks/` 本身**不入库**（换机器 / 重新 clone 就没了），所以 hook 的源文件
放在 `tools/git-hooks/`，由这个脚本一键安装。

用法：
    python tools/install_git_hooks.py          # 安装（已有同名 hook 会先备份）
    python tools/install_git_hooks.py --check  # 只检查装没装
"""
import os
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "tools", "git-hooks")
DST = os.path.join(ROOT, ".git", "hooks")


def main():
    if not os.path.isdir(DST):
        sys.exit("[hooks] 找不到 .git/hooks —— 这里不是 git 工作区？")
    check_only = "--check" in sys.argv
    names = sorted(n for n in os.listdir(SRC) if not n.startswith("."))
    if not names:
        sys.exit("[hooks] tools/git-hooks/ 是空的")

    missing = []
    for n in names:
        s, d = os.path.join(SRC, n), os.path.join(DST, n)
        same = os.path.isfile(d) and open(s, "rb").read() == open(d, "rb").read()
        if same:
            print("[hooks] %-12s 已是最新" % n)
            continue
        missing.append(n)
        if check_only:
            print("[hooks] %-12s 未安装或内容不同" % n)
            continue
        if os.path.isfile(d):
            shutil.copy2(d, d + ".bak")
            print("[hooks] %-12s 旧文件已备份为 %s.bak" % (n, n))
        shutil.copy2(s, d)
        os.chmod(d, 0o755)
        print("[hooks] %-12s 已安装" % n)

    if check_only and missing:
        print("[hooks] 有 %d 个 hook 未安装：python tools/install_git_hooks.py" % len(missing))
        return 1
    print("[hooks] 完成（%d 个）" % len(names))
    return 0


if __name__ == "__main__":
    sys.exit(main())
