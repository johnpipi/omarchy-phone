#!/bin/bash
# Remove what install.sh installed:
#   - the phone and phone-monitor.service symlinks, only if they point into
#     this repository, or into a plugin folder that --force moves aside
#     (anything else at those paths is left alone);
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
#     into this repository. A plugin folder that is a git checkout (from
#     `omarchy plugin add`), or a full copy of this project that the links
#     above point into, is left alone without --force; with it, the folder is
#     moved to the backup name. If it is the very folder this script is in, it
#     is never touched, --force or not: remove it afterwards with
#     `omarchy plugin remove johnpipi.omarchy-phone`.
#   - While phone-monitor.service is enabled its link is kept, because systemd
#     can't disable a unit whose file is gone. If the unit file is in a plugin
#     folder that --force would move aside, nothing at all is removed: disable
#     the service first.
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
    -h|--help) sed -n '2,37p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "uninstall.sh: unknown option: $arg" >&2; exit 2 ;;
  esac
done
# shellcheck source=lib/plugin.sh
. "$REPO/lib/plugin.sh"

# Links to remove: into this repo, or into the other install root about to be
# moved away (they would dangle).
link_is_ours() {
  link_into_repo "$1" || { [ "$plan" = backup-root ] && link_into "$1" "$PLUGIN_DST"; }
}

unlink_ours() {
  local dst=$1
  if [ ! -L "$dst" ]; then
    if [ -e "$dst" ]; then echo "kept     $dst (not a symlink)"; else echo "absent   $dst"; fi
    return 0
  fi
  if link_is_ours "$dst"; then
    if link_into_repo "$dst"; then echo "removed  $dst"
    else echo "removed  $dst (pointed into $PLUGIN_DST)"
    fi
    ((DRY)) || rm -f "$dst"
  else
    echo "kept     $dst (points to $(readlink "$dst"), not into $REPO)"
  fi
}

# Decide what happens to the plugin folder (nothing is changed here):
#   self | unlink | delete | backup-junk | backup-force | backup-root |
#   keep-root | keep | none
plugin_plan() {
  local dst=$PLUGIN_DST
  if plugin_is_self; then
    echo self
  elif [ -L "$dst" ]; then
    if link_into_repo "$dst"; then echo unlink; else echo none; fi
  elif [ ! -e "$dst" ]; then
    echo none
  elif [ -n "$root" ]; then
    if ((FORCE)); then echo backup-root; else echo keep-root; fi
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
    self)
      echo "kept     $dst (this folder; remove it with:"
      echo "         omarchy plugin remove $PLUGIN_ID)" ;;
    none|unlink) unlink_ours "$dst" ;;
    keep-root)
      if [ "$root" = git ]; then
        echo "kept     $dst (a git checkout, installed with omarchy plugin add; remove it with:"
      else
        echo "kept     $dst (a full copy of this project that the phone command or the service"
        echo "         is linked into; run the uninstall.sh in it, then:"
      fi
      echo "         omarchy plugin remove $PLUGIN_ID"
      echo "         or use --force to move it to a backup)" ;;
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
    backup-root)
      backup=$(plugin_backup_name "$dst")
      echo "backup   $dst -> $backup ($([ "$root" = git ] && echo "a git checkout from omarchy plugin add" || echo "a full copy of this project"))"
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
root=$(plugin_other_root) || root=""     # git | linked | empty
if ! plugin_is_self && [ -z "$root" ] && [ -d "$PLUGIN_DST" ] && [ ! -L "$PLUGIN_DST" ]; then
  plugin_stage_payload || true     # then nothing compares as the same, so it is kept
fi
plan=$(plugin_plan)

# The widget's buttons run `phone` from PATH and removing the plugin unloads
# the widget, so like sync-plugin.sh this refuses while a call is in progress,
# before removing anything at all.
cli_will_go=0
if link_is_ours "$PHONE_LINK"; then cli_will_go=1; fi
case $plan in unlink|delete|backup-junk|backup-force|backup-root) plugin_will_go=1 ;; *) plugin_will_go=0 ;; esac
if { ((cli_will_go)) || ((plugin_will_go)); } && ! plugin_call_guard "uninstalling"; then
  echo "Nothing was removed." >&2
  exit 1
fi

unit=$UNIT_LINK
unit_enabled=0
real_home=$(getent passwd "$(id -u)" | cut -d: -f6)
# systemd can't disable a unit whose file is gone, so while the real user
# manager still has it enabled, leave the unit link in place.
if [ "$HOME" = "$real_home" ] && [ -L "$unit" ] \
   && systemctl --user is-enabled --quiet phone-monitor.service 2>/dev/null; then
  unit_enabled=1
fi
if ((unit_enabled)) && [ "$plan" = backup-root ] && link_into "$unit" "$PLUGIN_DST"; then
  # Keeping the link is no use if its target is moved away.
  if ((DRY)); then
    echo "note     phone-monitor.service is still enabled and its unit file is in"
    echo "         $PLUGIN_DST; a real run would refuse"
  else
    echo "refused  phone-monitor.service is still enabled and its unit file is in $PLUGIN_DST." >&2
    echo "         Run 'systemctl --user disable --now phone-monitor.service', then uninstall.sh again." >&2
    echo "Nothing was removed." >&2
    exit 1
  fi
fi
if ((unit_enabled)); then
  echo "kept     $unit (phone-monitor.service is still enabled: run"
  echo "         'systemctl --user disable --now phone-monitor.service', then uninstall.sh again)"
else
  unlink_ours "$unit"
fi
unlink_ours "$PHONE_LINK"
remove_plugin "$plan"
# With the plugin folder gone, the lock file beside it has no further use.
if [ -e "$PLUGIN_DST" ] || [ -L "$PLUGIN_DST" ]; then plugin_unlock; else plugin_unlock_remove; fi

last=""
[ "$plan" != self ] || last="
  omarchy plugin remove $PLUGIN_ID   (deletes this folder)"
cat <<EOF

To finish removing it:
  systemctl --user disable --now phone-monitor.service   (if not done already)
  systemctl --user daemon-reload$last
  Remove the "$PLUGIN_ID" entry from .bar.layout in ~/.config/omarchy/shell.json
  (or from the bar settings), and delete the SUPER + ALT + P line from
  ~/.config/hypr/bindings.lua if you added it.
Data kept: ~/.config/phone/ and ~/.local/state/phone/
EOF
