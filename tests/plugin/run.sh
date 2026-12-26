#!/bin/bash
# Bar-widget harness: loads the real BarWidget.qml + PhonePanel.qml from
# <repo>/plugin/johnpipi.omarchy-phone inside a quickshell instance built from
# the Omarchy shell's QML kit, drives it against stub `phone` commands
# (tests/plugin/stub, which never touch Bluetooth), prints "HARNESS ..." lines
# and saves one PNG per step.
#
# Requirements: a running Hyprland session (the harness is launched with
# `hyprctl dispatch` as a floating window - it is VISIBLE, not offscreen),
# quickshell, jq, and the Omarchy shell at $OMARCHY_PATH/shell
# (default /usr/share/omarchy/shell).
#
#   tests/plugin/run.sh [shell.qml|keys.qml|round3.qml|round4.qml|round5.qml|all]
#
# Screenshots go to $OUT (default: a new temp dir, printed at the end).
# Exit status: 0 if every harness reached HARNESS_DONE without "HARNESS ERROR".
# The printed values and screenshots are meant to be read by a person; the
# harnesses don't assert on them.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
PLUGIN=${PLUGIN_DIR:-$REPO/plugin/johnpipi.omarchy-phone}
OMARCHY_PATH=${OMARCHY_PATH:-/usr/share/omarchy}

for tool in quickshell hyprctl jq; do
  command -v "$tool" >/dev/null || { echo "SKIP: $tool not found (needs a Hyprland session with quickshell)"; exit 0; }
done
[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || { echo "SKIP: not inside a Hyprland session"; exit 0; }
[ -d "$OMARCHY_PATH/shell" ] || { echo "SKIP: Omarchy shell not found at $OMARCHY_PATH/shell"; exit 0; }

OUT=${OUT:-$(mktemp -d "${TMPDIR:-/tmp}/omarchy-phone-shots.XXXXXX")}
mkdir -p "$OUT"
harnesses=("${1:-all}")
[ "${harnesses[0]}" = all ] && harnesses=(shell.qml keys.qml round3.qml round4.qml round5.qml)

failed=0
for h in "${harnesses[@]}"; do
  [ -f "$HERE/harness/$h" ] || { echo "no such harness: $h" >&2; exit 2; }
  work=$(mktemp -d "${TMPDIR:-/tmp}/omarchy-phone-harness.XXXXXX")
  mkdir -p "$work/config"
  cp -r "$HERE/stub" "$work/stub"          # the stubs edit their favorites fixtures
  for item in "$OMARCHY_PATH"/shell/*; do
    [[ $(basename "$item") == "shell.qml" ]] || ln -s "$item" "$work/config/$(basename "$item")"
  done
  cp "$HERE/harness/$h" "$work/config/shell.qml"
  sed -i "s|@PLUGIN@|file://$PLUGIN|g; s|@STUB@|$work/stub|g; s|@OUT@|$OUT|g" "$work/config/shell.qml"
  command="export HOME=${HOME@Q} OMARCHY_PATH=${OMARCHY_PATH@Q} QT_QPA_PLATFORMTHEME= QT_STYLE_OVERRIDE=; exec timeout 120 quickshell -p ${work@Q}/config --no-color >${work@Q}/log 2>&1"
  echo "=== $h"
  hyprctl dispatch "hl.dsp.exec_cmd($(jq -Rn --arg c "bash -c ${command@Q}" '$c'), { float = true${FOCUS:-, no_initial_focus = true} })" >/dev/null
  for _ in {1..250}; do
    grep -q "HARNESS_DONE" "$work/log" 2>/dev/null && break
    sleep 0.5
  done
  grep "HARNESS" "$work/log" 2>/dev/null | sed 's/^.*HARNESS /  /'
  if ! grep -q "HARNESS_DONE" "$work/log" 2>/dev/null || grep -q "HARNESS ERROR" "$work/log"; then
    echo "FAIL: $h (full log: $work/log)"; failed=1
  else
    echo "ok: $h"; rm -rf "$work"
  fi
done
echo "screenshots: $OUT"
exit $failed
