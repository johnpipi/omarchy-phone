#!/bin/bash
# Install omarchy-phone by symlinking the files in this repository into your
# home directory:
#
#   bin/phone                        -> $PREFIX/bin/phone              (PREFIX defaults to $HOME/.local)
#   systemd/phone-monitor.service    -> $HOME/.config/systemd/user/phone-monitor.service
#   plugin/johnpipi.omarchy-phone/   -> $HOME/.config/omarchy/plugins/johnpipi.omarchy-phone
#
# Usage: ./install.sh [--force] [--enable] [--dry-run]
#
#   --force    replace an existing file or directory that is not a symlink,
#              after moving it aside to <name>.bak.<timestamp>. (A plugin
#              folder backup also gets a leading dot so the Omarchy shell does
#              not load it as a second copy of the plugin.)
#   --enable   also run the follow-up commands: reload systemd, enable and
#              start phone-monitor.service, and put the widget on the bar.
#   --dry-run  print what would be done and change nothing.
#
# Existing symlinks are replaced without --force. Nothing outside the three
# targets above is touched. HOME and PREFIX can be overridden, e.g.
#   HOME=/tmp/fakehome ./install.sh
set -euo pipefail

REPO=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
PREFIX=${PREFIX:-$HOME/.local}
PLUGIN_ID=johnpipi.omarchy-phone

force=0; enable=0; dry=0
for arg in "$@"; do
  case $arg in
    --force) force=1 ;;
    --enable) enable=1 ;;
    --dry-run) dry=1 ;;
    -h|--help) sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "install.sh: unknown option: $arg" >&2; exit 2 ;;
  esac
done

run() { if ((dry)); then echo "  would run: $*"; else "$@"; fi; }
stamp=$(date +%Y%m%d-%H%M%S)

# link SOURCE TARGET [hidden-backup]
link() {
  local src=$1 dst=$2 hidden=${3:-0} backup
  if [ -L "$dst" ]; then
    if [ "$(readlink -f "$dst")" = "$(readlink -f "$src")" ]; then
      echo "ok       $dst (already linked)"
      return 0
    fi
    echo "relink   $dst (was -> $(readlink "$dst"))"
    run rm -f "$dst"
  elif [ -e "$dst" ]; then
    if ! ((force)); then
      echo "refused  $dst exists and is not a symlink (use --force to back it up and replace it)" >&2
      return 1
    fi
    if ((hidden)); then
      backup="$(dirname "$dst")/.$(basename "$dst").bak.$stamp"
    else
      backup="$dst.bak.$stamp"
    fi
    echo "backup   $dst -> $backup"
    run mv "$dst" "$backup"
  else
    echo "link     $dst"
  fi
  run mkdir -p "$(dirname "$dst")"
  run ln -s "$src" "$dst"
}

status=0
link "$REPO/bin/phone" "$PREFIX/bin/phone" || status=1
link "$REPO/systemd/phone-monitor.service" "$HOME/.config/systemd/user/phone-monitor.service" || status=1
link "$REPO/plugin/$PLUGIN_ID" "$HOME/.config/omarchy/plugins/$PLUGIN_ID" 1 || status=1

if [ "$PREFIX" != "$HOME/.local" ]; then
  echo
  echo "Note: phone-monitor.service runs %h/.local/bin/phone, and the bar widget runs"
  echo "\`phone\` from PATH. With PREFIX=$PREFIX make sure both can find it."
fi

if ((status)); then
  echo
  echo "Some targets were left alone (see above). Nothing else was changed for them." >&2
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
