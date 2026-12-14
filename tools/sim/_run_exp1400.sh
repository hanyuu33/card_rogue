#!/usr/bin/env bash
# R1400 六臂串行启动器（NEW / OLD0 三对，隔离树 + 显式评估面板）。
set -eu

PY="C:/Users/Administrator/.workbuddy/binaries/python/versions/3.13.12/python.exe"
GD="C:/Users/Administrator/.workbuddy/binaries/godot/Godot_v4.3-stable_win64_console.exe"
SIMROOT="E:/work/card_rogue/tools/sim"
TREE="$SIMROOT/runs/_exp1400/tree"
OUTROOT="$SIMROOT/runs/_exp1400"
LOGS="$OUTROOT/logs"
MACRO="$SIMROOT/runs/l2_demo_weight_v1/macro_010.pt"
BATTLE="$SIMROOT/runs/codex_s7_seg5_from114/battle_046.pt"
INTEL="$SIMROOT/runs/power_net_iter3.pt"

mkdir -p "$LOGS"
export SIM_OBS_CTX=1 SIM_INTEL=1
unset SIM_OBS_LEVEL || true

test -f "$TREE/tools/sim/joint_ppo.py"
test -f "$MACRO"; test -f "$BATTLE"; test -f "$INTEL"
cd "$TREE/tools/sim"

arm() {
  name=$1; root=$2; panel=$3; old0=$4
  echo "ARM_START $name root=$root panel=$panel old0=$old0 $(date +%H:%M:%S)"
  SIM_EXP1400_PANEL="$panel" SIM_EXP1400_OLD0="$old0" \
  "$PY" -u -X utf8 joint_ppo.py --godot "$GD" --out "$OUTROOT/$name" \
    --macro "$MACRO" --battle "$BATTLE" --intel "$INTEL" \
    --freeze-macro --battle-step-budget 1024 --strict-keys --l2-course \
    --diff 13 --iters 16 --episodes 24 --eval-every 16 --games 96 \
    --workers 4 --seed "$root" --eval-seed "$panel" \
    > "$LOGS/$name.log" 2>&1
  echo "ARM_DONE $name rc=0 $(date +%H:%M:%S)"
}

arm P1NEW  150901 150000 0
arm P1OLD0 150901 150000 1
arm P2NEW  151901 151000 0
arm P2OLD0 151901 151000 1
arm P3NEW  152901 152000 0
arm P3OLD0 152901 152000 1
echo "EXP1400_ALL_DONE $(date +%H:%M:%S)"
