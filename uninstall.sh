#!/bin/bash
# Remove the symlinks install.sh created. Only symlinks that point into this
# repository are removed; anything else at those paths (a regular file, a
# directory, a symlink to somewhere else) is left alone and reported.
#
# Usage: ./uninstall.sh [--dry-run]
#
# It does not stop or disable the service or touch the bar layout; it prints
# the commands for that. Your favorites and contacts in ~/.config/phone and
# the state in ~/.local/state/phone are kept. HOME and PREFIX can be
# overridden the same way as for install.sh.
set -euo pipefail

REPO=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
PREFIX=${PREFIX:-$HOME/.local}
PLUGIN_ID=johnpipi.omarchy-phone

dry=0
for arg in "$@"; do
  case $arg in
    --dry-run) dry=1 ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "uninstall.sh: unknown option: $arg" >&2; exit 2 ;;
  esac
done

unlink_ours() {
  local dst=$1 target
  if [ ! -L "$dst" ]; then
    if [ -e "$dst" ]; then echo "kept     $dst (not a symlink)"; else echo "absent   $dst"; fi
    return 0
  fi
  target=$(readlink -f "$dst" || true)
  case $target in
    "$REPO"/*)
      echo "removed  $dst"
      ((dry)) || rm -f "$dst"
      ;;
    *) echo "kept     $dst (points to $(readlink "$dst"), not into $REPO)" ;;
  esac
}

unit=$HOME/.config/systemd/user/phone-monitor.service
real_home=$(getent passwd "$(id -u)" | cut -d: -f6)
# systemd can't disable a unit whose file is gone, so while the real user
# manager still has it enabled, leave the unit link in place.
if [ "$HOME" = "$real_home" ] && [ -L "$unit" ] \
   && systemctl --user is-enabled --quiet phone-monitor.service 2>/dev/null; then
  echo "kept     $unit (phone-monitor.service is still enabled: run"
  echo "         'systemctl --user disable --now phone-monitor.service', then uninstall.sh again)"
else
  unlink_ours "$unit"
fi
unlink_ours "$PREFIX/bin/phone"
unlink_ours "$HOME/.config/omarchy/plugins/$PLUGIN_ID"

cat <<EOF

To finish removing it:
  systemctl --user disable --now phone-monitor.service   (if not done already)
  systemctl --user daemon-reload
  Remove the "$PLUGIN_ID" entry from .bar.layout in ~/.config/omarchy/shell.json
  (or from the bar settings), and delete the SUPER + ALT + P line from
  ~/.config/hypr/bindings.lua if you added it.
Data kept: ~/.config/phone/ and ~/.local/state/phone/
EOF
