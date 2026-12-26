#!/bin/bash
# Remove what install.sh installed:
#   - the phone and phone-monitor.service symlinks, only if they point into
#     this repository (anything else at those paths is left alone);
#   - the installed plugin folder:
#       * deleted only if it is exactly identical to the repo copy (every
#         file and folder, nothing ignored);
#       * if the only differences are junk files (editor swap/recovery files
#         such as .X.swp or X~, *.pyc, .DS_Store, ...), it is moved to
#         .johnpipi.omarchy-phone.bak.<timestamp> in the plugins folder
#         instead, and the extra files are listed;
#       * if it really differs (edited in place?), or can't be fully read, it
#         is left alone and the differences are listed; with --force it is
#         moved to the backup name instead.
#     A symlinked plugin folder from an older install is removed if it points
#     into this repository.
#   - If the phone link or the plugin would be removed while `phone status
#     --json` shows a call, nothing at all is removed (the widget's buttons
#     run `phone`, and removing the widget unloads it mid-call); --force
#     overrides this too.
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
    -h|--help) sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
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

# Decide what happens to the plugin folder (nothing is changed here):
#   unlink | delete | backup-junk | backup-force | keep | none
plugin_plan() {
  local dst=$PLUGIN_DST
  if [ -L "$dst" ]; then
    case $(readlink -f -- "$dst" || true) in "$REPO"/*) echo unlink ;; *) echo none ;; esac
  elif [ ! -e "$dst" ]; then
    echo none
  elif plugin_same "$PLUGIN_SRC" "$dst" strict; then
    echo delete
  elif plugin_same "$PLUGIN_SRC" "$dst" lenient; then
    echo backup-junk
  elif ((FORCE)); then
    echo backup-force
  else
    echo keep
  fi
}

remove_plugin() {
  local dst=$PLUGIN_DST backup
  case $1 in
    none|unlink) unlink_ours "$dst" ;;
    delete)
      echo "removed  $dst (exactly identical to the repo copy)"
      ((DRY)) || rm -rf -- "$dst" ;;
    backup-junk)
      backup=$(plugin_backup_name "$dst")
      echo "backup   $dst -> $backup"
      echo "         (same as the repo copy apart from these extra files, kept in the backup:"
      plugin_diff_summary "$PLUGIN_SRC" "$dst" repo installed strict
      echo "         )"
      ((DRY)) || mv -T -- "$dst" "$backup" ;;
    backup-force)
      backup=$(plugin_backup_name "$dst")
      echo "backup   $dst -> $backup (it differed from the repo copy:"
      plugin_diff_summary "$PLUGIN_SRC" "$dst"
      echo "         )"
      ((DRY)) || mv -T -- "$dst" "$backup" ;;
    keep)
      echo "kept     $dst (differs from the repo copy, or could not be fully read:"
      plugin_diff_summary "$PLUGIN_SRC" "$dst"
      echo "         Use --force to move it to a backup, or ./sync-plugin.sh --from-live to keep the changes.)" ;;
  esac
}

# Hold the plugin lock for the whole run, so an install or sync can't change
# the folder between deciding and acting.
if ! ((DRY)) && { [ -e "$PLUGIN_DST" ] || [ -L "$PLUGIN_DST" ]; }; then
  plugin_lock "$PLUGIN_DST" || { echo "Nothing was removed." >&2; exit 1; }
fi
plan=$(plugin_plan)

# The widget's buttons run `phone` from PATH and removing the plugin unloads
# the widget, so like sync-plugin.sh this refuses while a call is in progress,
# before removing anything at all.
cli_will_go=0
if [ -L "$PREFIX/bin/phone" ]; then
  case $(readlink -f -- "$PREFIX/bin/phone" || true) in "$REPO"/*) cli_will_go=1 ;; esac
fi
case $plan in unlink|delete|backup-junk|backup-force) plugin_will_go=1 ;; *) plugin_will_go=0 ;; esac
if { ((cli_will_go)) || ((plugin_will_go)); } && ! plugin_call_guard "uninstalling"; then
  echo "Nothing was removed." >&2
  exit 1
fi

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
remove_plugin "$plan"
plugin_unlock

cat <<EOF

To finish removing it:
  systemctl --user disable --now phone-monitor.service   (if not done already)
  systemctl --user daemon-reload
  Remove the "$PLUGIN_ID" entry from .bar.layout in ~/.config/omarchy/shell.json
  (or from the bar settings), and delete the SUPER + ALT + P line from
  ~/.config/hypr/bindings.lua if you added it.
Data kept: ~/.config/phone/ and ~/.local/state/phone/
EOF
