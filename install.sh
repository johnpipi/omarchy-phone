#!/bin/bash
# Install omarchy-phone into your home directory:
#
#   bin/phone                      symlink  $PREFIX/bin/phone   (PREFIX defaults to $HOME/.local)
#   systemd/phone-monitor.service  symlink  $HOME/.config/systemd/user/phone-monitor.service
#   the bar widget's files         COPY     $HOME/.config/omarchy/plugins/johnpipi.omarchy-phone
#
# The bar widget (manifest.json, *.qml, ... at the top of the repo) is only
# copied when this is a clone somewhere else, for development. It is copied,
# not linked, because Omarchy's plugin validator rejects symlinked plugin
# folders; after editing it in the repo, run ./sync-plugin.sh to update the
# installed copy. When this folder is itself the installed plugin (it came
# from `omarchy plugin add`), nothing is copied: the folder is validated and
# only the two links are made.
#
# Usage: ./install.sh [--force] [--enable] [--dry-run]
#
#   --force    replace an existing file that is not our symlink, or an
#              installed plugin that differs from the repo copy, after moving
#              it aside to <name>.bak.<timestamp> (.<name>.bak.<timestamp> for
#              the plugin, so the Omarchy shell doesn't load the backup).
#              A plugin-path symlink pointing outside this repo is removed
#              (the link only, never its target). Also needed to replace an
#              installed plugin that is a git checkout of its own, or a full
#              copy of this project that the two links point into.
#   --enable   also run the follow-up commands: reload systemd, enable and
#              start phone-monitor.service, and put the widget on the bar.
#   --dry-run  print what would be done and change nothing.
#
# CLI/unit symlinks that point elsewhere, and a plugin-path symlink into this
# repo (left by an older install), are replaced without --force. Junk files
# (editor swap files, *.pyc, ...) are not copied and don't count when deciding
# "up to date"; a replaced plugin folder is always moved to a backup first,
# junk included (see lib/plugin.sh). The copied plugin is checked
# with `omarchy plugin validate`. (Unlike sync-plugin.sh, install.sh does not
# check for a call in progress.)
# HOME and PREFIX can be overridden, e.g. HOME=/tmp/fakehome ./install.sh
# (see lib/plugin.sh for the OMARCHY_PHONE_* test hooks).
set -euo pipefail

REPO=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
PREFIX=${PREFIX:-$HOME/.local}

FORCE=0; enable=0; DRY=0
for arg in "$@"; do
  case $arg in
    --force) FORCE=1 ;;
    --enable) enable=1 ;;
    --dry-run) DRY=1 ;;
    -h|--help) sed -n '2,38p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "install.sh: unknown option: $arg" >&2; exit 2 ;;
  esac
done
# shellcheck source=lib/plugin.sh
. "$REPO/lib/plugin.sh"

run() { if ((DRY)); then echo "  would run: $*"; else "$@"; fi; }

# link SOURCE TARGET
link() {
  local src=$1 dst=$2 backup n
  if [ -L "$dst" ]; then
    if [ "$(readlink -f "$dst")" = "$(readlink -f "$src")" ]; then
      echo "ok       $dst (already linked)"
      return 0
    fi
    echo "relink   $dst (was -> $(readlink "$dst"))"
    run rm -f "$dst"
  elif [ -e "$dst" ]; then
    if ! ((FORCE)); then
      echo "refused  $dst exists and is not a symlink (use --force to back it up and replace it)" >&2
      return 1
    fi
    backup="$dst.bak.$STAMP"; n=1
    while [ -e "$backup" ] || [ -L "$backup" ]; do n=$((n + 1)); backup="$dst.bak.$STAMP-$n"; done
    echo "backup   $dst -> $backup"
    run mv "$dst" "$backup"
  else
    echo "link     $dst"
  fi
  run mkdir -p "$(dirname "$dst")"
  run ln -s "$src" "$dst"
}

install_plugin() {
  local dst=$PLUGIN_DST target
  if plugin_is_self; then
    plugin_has_symlinks "$REPO" && { echo "error    $REPO contains symlinks" >&2; return 1; }
    plugin_validate "$REPO" || return 1
    echo "ok       $dst (this folder is the installed plugin; nothing to copy)"
    return 0
  fi
  plugin_stage_payload || return 1
  if link_into_repo "$dst"; then
    echo "copy     $dst (replacing the symlink into this repo left by an older install)"
    plugin_copy "$PLUGIN_SRC" "$dst"
  elif [ -L "$dst" ]; then
    target=$(readlink -- "$dst")
    if ! ((FORCE)); then
      echo "refused  $dst is a symlink to $target, not into this repo" >&2
      echo "         (use --force to remove the link - never its target - and install a copy)" >&2
      return 1
    fi
    echo "copy     $dst (removing the symlink to $target; the target is left alone)"
    plugin_copy "$PLUGIN_SRC" "$dst"
  elif [ ! -e "$dst" ]; then
    echo "copy     $dst"
    plugin_copy "$PLUGIN_SRC" "$dst"
  elif plugin_same "$PLUGIN_SRC" "$dst"; then
    echo "ok       $dst (up to date)"
    plugin_has_symlinks "$dst" && { echo "error    $dst contains symlinks" >&2; return 1; }
    plugin_validate "$dst"
  else
    if ! ((FORCE)); then
      echo "refused  $dst differs from the repo copy:" >&2
      plugin_diff_summary "$PLUGIN_SRC" "$dst" >&2
      echo "         Use --force to back it up and replace it, or ./sync-plugin.sh --from-live" >&2
      echo "         to bring the installed version into the repo first." >&2
      return 1
    fi
    echo "replace  $dst (differs from the repo copy):"
    plugin_diff_summary "$PLUGIN_SRC" "$dst"
    plugin_copy "$PLUGIN_SRC" "$dst" backup
  fi
}

# Checked before anything is linked: that folder's own install.sh may have made
# the links, and a refusal must not leave them pointing here instead.
if ! ((FORCE)) && root=$(plugin_other_root); then
  plugin_other_root_message "$root" >&2
  echo "         (Use --force to back it up and replace it with a copy of this repo's plugin.)" >&2
  echo "         Nothing was changed." >&2
  exit 1
fi

status=0
link "$REPO/bin/phone" "$PHONE_LINK" || status=1
link "$REPO/systemd/phone-monitor.service" "$UNIT_LINK" || status=1
install_plugin || status=1

if [ "$PREFIX" != "$HOME/.local" ]; then
  echo
  echo "Note: phone-monitor.service runs %h/.local/bin/phone, and the bar widget runs"
  echo "\`phone\` from PATH. With PREFIX=$PREFIX make sure both can find it."
fi

if ((status)); then
  echo
  echo "Some targets were not installed (see above)." >&2
  exit 1
fi

followup=(
  "systemctl --user daemon-reload"
  "systemctl --user enable --now phone-monitor.service"
  "omarchy bar put $PLUGIN_ID --section right"
)
echo
if ((enable)); then
  for cmd in "${followup[@]}"; do
    echo "+ $cmd"
    # shellcheck disable=SC2086  # each entry is a simple command line
    run $cmd
  done
else
  echo "Next steps (or rerun with --enable to do the first three):"
  for cmd in "${followup[@]}"; do echo "  $cmd"; done
fi
echo
echo "Optional keybinding for the dial pad, in ~/.config/hypr/bindings.lua:"
echo "  o.bind(\"SUPER + ALT + P\", \"Phone\", { panel = \"$PLUGIN_ID\" })"
