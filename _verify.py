# -*- coding: utf-8 -*-
"""十六套回归一键跑（2026-10-01 重建；R663 增补 assemble / mana / traps；R667 增补 trapinput；R789 增补 content；R816 增补 mod；R870 增补 fortauto；R871 增补 rngsplit；R953b 增补 assets；R1080 增补 uibase；R1082 增补 aicoord；R1083 增补 impact 命中时机）。

用法：python _verify.py
先跑三道纯 Python 闸门（assets 素材卫生 / i18n 翻译结构 / pack 导出预设排除规则），再逐套跑
assemble / mana / engine / reward / bgm / traps / trapinput / content / mod / fortauto / rngsplit / l10n / uibase / aicoord / impact / smoke，
统计 ✓/✗，任一失败则进程退出码 1。输出落盘 _*.txt 便于事后检查。

assets 套件不是 Godot 脚本：它调 tools/check_staged.py 查**已跟踪文件**里
有没有「没正式进游戏的图片素材」（硬禁路径 / 未被引用的图），见那边的注释。
"""
import os
import re
import subprocess
import sys

# 引擎定位顺序：环境变量 GODOT_BIN > 同目录 console 版 > 普通版 > PATH 里的 godot。
# 官方只发布普通版（*_win64.exe），console 版（*_console.exe）并非每个版本都有，
# 所以这里做多路回退，换机器 / 换版本都不会因为文件名对不上而直接报错。
_GODOT_DIR = os.path.join(os.path.expanduser("~"), ".workbuddy", "binaries", "godot")
_GODOT_CANDIDATES = [
    os.environ.get("GODOT_BIN", ""),
    os.path.join(_GODOT_DIR, "Godot_v4.3-stable_win64_console.exe"),
    os.path.join(_GODOT_DIR, "Godot_v4.3-stable_win64.exe"),
    "godot",
]


def _find_godot():
    for p in _GODOT_CANDIDATES:
        if not p:
            continue
        if os.path.isabs(p) and os.path.isfile(p):
            return p
        if not os.path.isabs(p):
            from shutil import which
            found = which(p)
            if found:
                return found
    sys.exit("[_verify] 找不到 Godot 4.3：请安装到 %s，"
             "或用环境变量 GODOT_BIN 指定引擎路径" % _GODOT_DIR)


# 以脚本自身位置推导工程根目录，双机（D:\work / E:\work）通用
ROOT = os.path.dirname(os.path.abspath(__file__))
GODOT = _find_godot()
OK = "\u2713"
BAD = "\u2717"

SUITES = [
    ("assemble", ["--headless", "--path", ROOT, "--script", "res://scripts/test_assemble.gd"], "_assemble_test.txt"),
    ("mana", ["--headless", "--path", ROOT, "--script", "res://tools/verify_battle_mana.gd"], "art_src/2026-11-05_handoff_completion/mana_headless.log"),
    ("engine", ["--headless", "--path", ROOT, "--script", "res://scripts/test_engine.gd"], "_e.txt"),
    ("reward", ["--headless", "--path", ROOT, "--script", "res://scripts/test_reward.gd"], "_r.txt"),
    # R176：BGM 套件 —— 7 槽位素材/loop、分级·分层映射、播放语义（不重启/交叉淡入）、
    #      场景挂点源码守卫。**必须 headless**（它自己手动喂帧推进淡入）。
    ("bgm", ["--headless", "--path", ROOT, "--script", "res://scripts/test_bgm.gd"], "_b.txt"),
    # ⚠️ smoke **必须** 也带 --headless：它原本是唯一一条不带  的套件，
    # 于是每次跑门禁都会**真的弹出一个游戏窗口**，在窗口里依次加载 21 个场景。
    # 后果有二：① 用户屏幕上冒出一个看起来「未响应」的游戏窗口；
    #          ② 那个窗口一旦被关闭/失去响应，smoke 进程就带着一个垃圾退出码死掉，
    #             门禁报  而**看不到任何有用信息**。
    # 已核实 test_smoke.gd **完全不依赖真实渲染**（无 viewport / 截图 / DisplayServer 调用），
    # 所以加 --headless 只是把窗口去掉，断言一条都不会变。
    # R663：陷阱消耗品专属回归（数据 / 存档 / 放置 / 触发 / 毒瓶统一口径 / 三处 UI 守卫）。
    ("traps", ["--headless", "--path", ROOT, "--script", "res://scripts/test_traps.gd"], "_traps.txt"),
    # R667：真实事件注入 —— PC 拖放 / 安卓 ScreenTouch+ScreenDrag / 三种取消 / 底图合一。
    ("trapinput", ["--headless", "--path", ROOT, "--script", "res://scripts/test_trap_input.gd"], "_trapinput.txt"),
    # R789：内容层热更（content/ 覆盖生效 / 坏文件回落 / 译文覆盖 / 清掉回基线）。
    # 只读仓库文件，临时目录在 user://patch_probe，跑完自删。
    ("content", ["--headless", "--path", ROOT, "--script", "res://tools/_probe_content_override.gd"], "_content.txt"),
    # R816：mod 层（多目录增量合并 / 只写部分字段的深合并 / priority 仲裁 /
    #       坏清单与坏 JSON 只伤自己 / 素材覆盖与压制 / 编辑器默认不扫）。
    # 与 content 套是两条链：那条测官方热更的「整份替换」，这条测 mod 的「增量合并」。
    ("mod", ["--headless", "--path", ROOT, "--script", "res://tools/_probe_mod_loader.gd"], "_mod.txt"),
    # R870：失控要塞（9161）「玩家不操作也能跑完」——把随机池里每张技能卡凭空释放一遍，
    # 断言不留任何待选面板；池子是动态捞的，新加会弹面板的技能卡这里立刻红。
    ("fortauto", ["--headless", "--path", ROOT, "--script", "res://scripts/test_fort_auto.gd"], "_fortauto.txt"),
    # R871：战斗随机链与非战斗随机链「各自被种子确定、彼此不干涉」——
    # 只钉关系不钉数值：非战斗多抽不改变战斗种子、战斗内抽多少不推进非战斗链、
    # 同 (种子, 场次) 可复现、存档带战斗序号。谁把战斗种子接回 run_rng 这里立刻红。
    ("rngsplit", ["--headless", "--path", ROOT, "--script", "res://scripts/test_rng_split.gd"], "_rngsplit.txt"),
    # R1075：运行时翻译桥（卡名/工具/界面/剧情/卡面缓存语言隔离/职业名），补上 cards 结构闸门测不到的一面。
    ("l10n", ["--headless", "--path", ROOT, "--script", "res://scripts/test_i18n.gd"], "_l10n.txt"),
    # R1080：UI 基线 —— 7 语言 × 两档视口（1280x720 / 1920x1080）× 13 个真实场景的
    # 文本溢出 / 控件越界 / 非中文语言残留中文 三项计数，与 tools/ui_baseline_expect.json 比较；
    # 任一计数高于基线即红（低于 = 可更新基线提示）。真实像素级两分辨率截图见 tools/run_ui_shots.py。
    ("uibase", ["--headless", "--path", ROOT, "--script", "res://scripts/test_ui_baseline.gd"], "_uibase.txt"),
    # R1082：敌方 AI 协调（第 11 项 AI 优化转正的专项）—— 击杀收益持有者让刀、非持有者垫到 1 血、
    # 已横置不留守、护甲不误判致死。用真实卡 + 引擎结算跑微局面。
    ("aicoord", ["--headless", "--path", ROOT, "--script", "res://scripts/test_ai_coordination.gd"], "_aicoord.txt"),
    ("impact", ["--headless", "--path", ROOT, "--script", "res://scripts/test_impact_timing.gd", "--", "--level", "0", "--nomusic"], "_impact.txt"),
    ("smoke", ["--headless", "--path", ROOT, "--script", "res://scripts/test_smoke.gd"], "_s.txt"),
]


def main():
    # ⚠️ 先跑一次 `--import`：新增 / 删除 `class_name`（如 R119 的 RewardPanel）之后，
    # `.godot/global_script_class_cache.cfg` 还是**旧的** —— 直接跑套件会报
    # 「Identifier not found: RewardPanel / RelicViewer」这种**看起来像语法错**的假失败。
    # `--import` 只刷新「脚本类缓存 + 资源导入表」，不跑游戏逻辑，几秒钟。
    subprocess.call([GODOT, "--headless", "--path", ROOT, "--import"],
                    cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    fail = False
    # 素材闸门（R953b）—— 唯一一套**不是 Godot 脚本**的套件，所以单独跑。
    # 查的是「已跟踪文件」：硬禁路径（art_src/_pending/_bk_ 等）命中即挂红；
    # 「图已有、代码没引用」只打告警计数（存量有二十来条历史遗留，见脚本内注释）。
    # 这道闸放在最前面：素材进了索引再发现，就得 rm --cached 重来一遍，代价最大。
    _gate = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "check_staged.py"), "--tracked"],
                           cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    _gd = _gate.stdout.decode("utf-8", "replace")
    _gl = [l for l in _gd.strip().splitlines() if l.strip()]
    print("%-7s exit=%d  %s" % ("assets", _gate.returncode, _gl[-1][:110] if _gl else "(no output)"))
    if _gate.returncode != 0:
        for _l in _gl[:-1][:5]:
            print("        !! " + _l[:120])
        fail = True
    # R1075：i18n 结构闸门 —— 拦住「译文存在但游戏取不到」（如卡牌译文落在 cards 对象外层）。
    _ig = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "check_i18n.py"), "--quiet"],
                         cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    _il = [l for l in _ig.stdout.decode("utf-8", "replace").strip().splitlines() if l.strip()]
    print("%-7s exit=%d  %s" % ("i18n", _ig.returncode, _il[-1][:110] if _il else "(no output)"))
    if _ig.returncode != 0:
        _full = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "check_i18n.py")],
                               cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        for _l in _full.stdout.decode("utf-8", "replace").strip().splitlines()[-8:]:
            print("        !! " + _l[:120])
        fail = True
    # R1079：发行包预设闸门 —— export_presets.cfg 每个预设的 exclude_filter 必须排除
    # 测试脚本（scripts/test_*.gd）/ 开发预览场景 / i18n 审稿任务目录 / 根目录审计 JSON /
    # output 出图目录等（否则 all_resources 会把它们全打进包，历史包实测 1.6MB 的 test_engine.gdc）。
    # 这只是**配置门禁**；实际导出后还要对产物跑：
    #   python tools/check_release_pack.py <dist/xxx.exe | xxx.pck | xxx.apk>
    _pg = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "check_release_pack.py"), "--presets"],
                         cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    _pl = [l for l in _pg.stdout.decode("utf-8", "replace").strip().splitlines() if l.strip()]
    print("%-7s exit=%d  %s" % ("pack", _pg.returncode, _pl[-1][:110] if _pl else "(no output)"))
    if _pg.returncode != 0:
        for _l in _pl[:-1][:10]:
            print("        !! " + _l[:150])
        fail = True
    for name, args, out_name in SUITES:
        out = os.path.join(ROOT, out_name)
        with open(out, "wb") as f:
            rc = subprocess.call([GODOT] + args, cwd=ROOT, stdout=f,
                                 stderr=subprocess.STDOUT)
        d = open(out, "rb").read().decode("utf-8", "replace")
        # ⚠️ 统计口径：engine/reward/bgm 逐条打 ✓/✗，但 **smoke 只在结尾打一行
        #    「SMOKE === 结束：64 通过 / 1 失败 ===」**，正文里没有符号。
        #    早先这里只数符号，于是 smoke 永远显示 `0✓ / 0✗`，看着像没跑（实际跑了 64 条）。
        #    所以优先认中文汇总行，认不到再退回符号计数。
        #    ⚠️（R887 修）**只数行首符号**，不能 `d.count()` 全文数。
        #    engine 套件里有几处「源码回显」用例会把被测脚本的原文打出来
        #    （形如 `\t\t\t\t"✓ 先死亡演出、后结算" if ok else "✗ 仍然是结算抢在演出前"])`），
        #    全文计数会把这些**字符串字面量**当成断言 —— 实测虚增 6 个 ✓、1 个 ✗，
        #    于是「7410 全通过」被报成「7416✓ / 1✗」并让整道门禁挂红（假阳性）。
        #    真实断言一律是「缩进 + 符号 + 空格 + 文案」，行首剥离后必以符号开头，
        #    所以按行首统计既准确又不误伤。
        _cn = re.search(r"(\d+)\s*通过\s*/\s*(\d+)\s*失败", d)
        if _cn:
            good, bad = int(_cn.group(1)), int(_cn.group(2))
        else:
            _ls = [l.strip() for l in d.splitlines()]
            good = sum(1 for l in _ls if l.startswith(OK))
            bad = sum(1 for l in _ls if l.startswith(BAD))
        lines = d.strip().splitlines()
        # ⚠️ 退出噪音：headless 下**播过音**（bgm 套件、smoke 实例化场景）再退出时，
        #    引擎会打这两行「ObjectDB instances leaked / N resources still in use」。
        #    实测是引擎侧的（dummy 音频驱动的 playback 由 AudioServer 持有，脚本清不掉
        #    —— 加 `--nomusic` 就完全不出现），**不是失败**，但会把最后一行的真实结论
        #    顶掉、看着像挂。这里只在**取 tail / 判 Parse 错误**时过滤，原始文本仍留在
        #    `_*.txt` 里可查。
        _noise = ("ObjectDB instances leaked", "resources still in use",
                  "at: cleanup (core/object", "at: clear (core/io/resource")
        clean = [l for l in lines
                 if l.strip() and not any(n in l for n in _noise)]
        tail = clean[-1].strip()[:120] if clean else "(no output)"
        # ⚠️ **Parse Error 必须显眼**：GDScript 缩进错会让某个脚本整个加载失败，
        # 而 smoke 的「N 通过 / 0 失败」里**照样全绿**（失败发生在用例跑完之后，
        # 例如 battle 场景已跑完才发现 battle_scene.gd 解析不了）。
        # 所以这里把解析错误单独抽出来打在最后一行，判绿时先看它。
        # smoke 没有引擎负向用例，普通 ERROR 也必须挂红；engine 等套件会故意走拒绝路径，不能一刀切。
        # ⚠️ 例外（R740 起）：装了 GodotSteam 后，退出期偶发（实测 4 次里 1~2 次）
        #    `ERROR: N resources still in use at exit` —— 那几个对象是 GDExtension 内部持有的，
        #    脚本侧调过 steamShutdown 也未必立刻释放（title.tscn 的 _ready 会 init Steam）。
        #    A/B 实测：把 addons/godotsteam 移走后同一条命令连跑 3 次 → 0 次出现。
        #    所以只放行这一条「资源残留」提示；`ObjectDB instances leaked`（节点泄漏）照旧挂红。
        smoke_errors = [l.strip() for l in lines
                        if name == "smoke" and l.startswith("ERROR:")
                        and "resources still in use" not in l]
        #    ⚠️（R887 修）同样不能**全文**搜关键字：engine 的源码回显用例把
        #    「# 以前会每帧 SCRIPT ERROR（R326 发现…）」这样的**注释原文**打了出来，
        #    于是 `broken` 被置真、整道门禁假红（而实际 7410 条断言全过）。
        #    Godot 的报错行一律**顶格**（`SCRIPT ERROR: …` / `ERROR: Parse Error: …`），
        #    源码回显一律带制表符缩进 —— 按「行首无缩进」判即可精确区分。
        _err_lines = [l.strip() for l in lines
                      if not l[:1].isspace()
                      and ("Parse Error" in l or "SCRIPT ERROR" in l)]
        broken = bool(_err_lines) or bool(smoke_errors)
        parse_lines = _err_lines + smoke_errors
        smoke_ok = name != "smoke" or "0 失败" in d
        print("%-7s exit=%d  %d%s / %d%s" % (name, rc, good, OK, bad, BAD))
        print("        " + tail)
        if broken:
            for pl in parse_lines[:5]:
                print("        !! " + pl[:120])
        if rc != 0 or bad > 0 or broken or not smoke_ok or (name == "mana" and "MANA HUD PASS" not in d):
            fail = True
    print("== _verify：%s ==" % ("有失败" if fail else "全部通过"))
    sys.exit(1 if fail else 0)


if __name__ == "__main__":
    main()
