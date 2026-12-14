#!/usr/bin/env bash
# R1400 六臂串行启动器（NEW / OLD0 三对，隔离树 + 显式评估面板）。
# R1420 起接入 `_iso_tree_guard.py` 七段闸门：建树/补丁/配置/首评/首训/逐轮/终评，
# 任一段 GUARD_FAIL 即 exit 1 阻断后续臂（见 `_iso_guard_1420_notes.md`）。
set -eu

PY="C:/Users/Administrator/.workbuddy/binaries/python/versions/3.13.12/python.exe"
GD="C:/Users/Administrator/.workbuddy/binaries/godot/Godot_v4.3-stable_win64_console.exe"
SIMROOT="E:/work/card_rogue/tools/sim"
TREE="$SIMROOT/runs/_exp1400/tree"
OUTROOT="$SIMROOT/runs/_exp1400"
LOGS="$OUTROOT/logs"
GATE="$SIMROOT/_iso_tree_guard.py"
MACRO="$SIMROOT/runs/l2_demo_weight_v1/macro_010.pt"
BATTLE="$SIMROOT/runs/codex_s7_seg5_from114/battle_046.pt"
INTEL="$SIMROOT/runs/power_net_iter3.pt"

BUDGET=1024; EPISODES=24; ITERS=16; PANEL_SIZE=96
SHA_MACRO="622a7a54f1b330caaec15fd0761c7d19ebf69ee05d339064e1d15ef4ad05acf7"
SHA_BATTLE="505fd84400e4a02418b2693cbec27d89bb81930345dfadf71ede738b432c3eea"
SHA_INTEL="2dbabbbe4ca52fc0292337b72a764afc84a66192978294f0010b664d0c245d92"
SHA_MACRO000="8631dae56f307a6513e75bb8e11639898ba3e2e0385e057eb3b04f61cc45614c"
SHA_PATCH="d1706bf4dbae07fab7675b5fad294a2d3df065462749eba58dac5a2abbb1001d"

mkdir -p "$LOGS"
export SIM_OBS_CTX=1 SIM_INTEL=1
unset SIM_OBS_LEVEL || true

test -f "$TREE/tools/sim/joint_ppo.py"
test -f "$MACRO"; test -f "$BATTLE"; test -f "$INTEL"

# ---- 起跑前：树对齐 + 补丁可证（真·启动前闸门）
echo "GATE_START tree $(date +%H:%M:%S)"
"$PY" -X utf8 "$GATE" tree --tree "$TREE" --require-l2-course
"$PY" -X utf8 "$GATE" patch --tree "$TREE" \
  --require-symbol SIM_EXP1400_PANEL --require-symbol SIM_EXP1400_OLD0 \
  --expect-changed-sha "$SHA_PATCH" --max-changed 12

cd "$TREE/tools/sim"

arm() {
  name=$1; root=$2; panel=$3; old0=$4
  echo "ARM_START $name root=$root panel=$panel old0=$old0 $(date +%H:%M:%S)"
  SIM_EXP1400_PANEL="$panel" SIM_EXP1400_OLD0="$old0" \
  "$PY" -u -X utf8 joint_ppo.py --godot "$GD" --out "$OUTROOT/$name" \
    --macro "$MACRO" --battle "$BATTLE" --intel "$INTEL" \
    --freeze-macro --battle-step-budget "$BUDGET" --strict-keys --l2-course \
    --diff 13 --iters "$ITERS" --episodes "$EPISODES" --eval-every "$ITERS" --games "$PANEL_SIZE" \
    --workers 4 --seed "$root" --eval-seed "$panel" \
    > "$LOGS/$name.log" 2>&1
  echo "ARM_DONE $name rc=0 $(date +%H:%M:%S)"

  # ---- 单臂闸门：配置/首评硬停/首训/逐轮/终评；任一段失败即阻断
  common=(--arm-dir "$OUTROOT/$name" --train-root "$root" --eval-seed "$panel" \
          --budget "$BUDGET" --episodes "$EPISODES" --iters "$ITERS" --panel-size "$PANEL_SIZE" \
          --expected-seeds "$SIMROOT/_exp1400_seeds.json")
  "$PY" -X utf8 "$GATE" prelaunch "${common[@]}" \
    --expect-macro000 "$SHA_MACRO000" \
    --weight "macro=$SHA_MACRO" --weight "battle=$SHA_BATTLE" --weight "intel=$SHA_INTEL"
  "$PY" -X utf8 "$GATE" eval0 "${common[@]}"
  "$PY" -X utf8 "$GATE" train1 "${common[@]}"
  "$PY" -X utf8 "$GATE" iters "${common[@]}"
  "$PY" -X utf8 "$GATE" final "${common[@]}"
  echo "ARM_GATED $name $(date +%H:%M:%S)"
}

arm P1NEW  150901 150000 0
arm P1OLD0 150901 150000 1
arm P2NEW  151901 151000 0
arm P2OLD0 151901 151000 1
arm P3NEW  152901 152000 0
arm P3OLD0 152901 152000 1
echo "EXP1400_ALL_DONE $(date +%H:%M:%S)"
