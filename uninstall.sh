#!/bin/bash
# Remove what install.sh installed:
#   - the phone and phone-monitor.service symlinks, only if they point into
#     this repository (anything else at those paths is left alone);
#   - the installed plugin folder, only if it is identical to the repo copy.
#     If it differs (edited in place?) it is left alone, unless --force: then
#     it is moved to .johnpipi.omarchy-phone.bak.<timestamp> in the plugins
#     folder. A symlinked plugin folder from an older install is removed if it
#     points into this repository.
#
# Usage: ./uninstall.sh [--force] [--dry-run]
#
# It does not stop or disable the service or touch the bar layout; it prints
# the commands for that. Your favorites and contacts in ~/.config/phone and
# the state in ~/.local/state/phone are kept. HOME and PREFIX can be
# overridden the same way as for install.sh.
set -euo pipefail

REPO=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
PREFIX=${PREFIX:-$HOME/.local}

FORCE=0; DRY=0
for arg in "$@"; do
  case $arg in
    --force) FORCE=1 ;;
    --dry-run) DRY=1 ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "uninstall.sh: unknown option: $arg" >&2; exit 2 ;;
  esac
done
# shellcheck source=lib/plugin.sh
. "$REPO/lib/plugin.sh"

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
      ((DRY)) || rm -f "$dst"
      ;;
    *) echo "kept     $dst (points to $(readlink "$dst"), not into $REPO)" ;;
  esac
}

remove_plugin() {
  local dst=$PLUGIN_DST backup
  if [ -L "$dst" ] || [ ! -e "$dst" ]; then
    unlink_ours "$dst"
  elif plugin_same "$PLUGIN_SRC" "$dst"; then
    echo "removed  $dst (identical to the repo copy)"
    ((DRY)) || rm -rf "$dst"
  elif ((FORCE)); then
    backup=$(plugin_backup_name "$dst")
    echo "backup   $dst -> $backup (it differed from the repo copy)"
    ((DRY)) || mv -T "$dst" "$backup"
  else
    echo "kept     $dst (differs from the repo copy:"
    plugin_diff_summary "$PLUGIN_SRC" "$dst"
    echo "         Use --force to move it to a backup, or ./sync-plugin.sh --from-live to keep the changes.)"
  fi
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
remove_plugin

cat <<EOF

To finish removing it:
  systemctl --user disable --now phone-monitor.service   (if not done already)
  systemctl --user daemon-reload
  Remove the "$PLUGIN_ID" entry from .bar.layout in ~/.config/omarchy/shell.json
  (or from the bar settings), and delete the SUPER + ALT + P line from
  ~/.config/hypr/bindings.lua if you added it.
Data kept: ~/.config/phone/ and ~/.local/state/phone/
EOF
