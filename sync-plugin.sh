#!/bin/bash
# Copy the bar widget between the repository and the installed plugin folder,
# for the edit loop. (The CLI and the systemd unit are symlinked by
# install.sh and need no syncing; the plugin is a copy because Omarchy's
# validator rejects symlinked plugin folders.)
#
# Usage: ./sync-plugin.sh [--from-live] [--force] [--dry-run]
#
#   (default)    repo -> live: plugin/johnpipi.omarchy-phone is copied to
#                ~/.config/omarchy/plugins/johnpipi.omarchy-phone. The shell
#                reloads the widget.
#   --from-live  live -> repo: the installed folder is copied into
#                plugin/johnpipi.omarchy-phone (for when the widget was edited
#                in place), then `git status --short plugin/` is shown.
#   --force      run even while `phone status --json` shows a call, and
#                replace a destination symlink that points outside this repo
#                (the link only, never its target).
#   --dry-run    print what would be done and change nothing (a call in
#                progress is reported, not treated as an error).
#
# Nothing is deleted without a backup: the folder being replaced is first
# moved to .johnpipi.omarchy-phone.bak.<timestamp> beside it (in the plugins
# folder, or in plugin/ in the repo; those are git-ignored). Nothing happens
# if both sides are already identical apart from junk files (editor swap
# files, *.pyc, .DS_Store, ...; see lib/plugin.sh), which are never copied.
# --from-live refuses if git tracks a junk-named file under the plugin. Runs
# under a lock, so two syncs/installs can't interleave. The copy must pass
# `omarchy plugin validate`. HOME can be overridden for testing.
set -euo pipefail

REPO=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
FORCE=0; DRY=0; from_live=0
for arg in "$@"; do
  case $arg in
    --from-live) from_live=1 ;;
    --force) FORCE=1 ;;
    --dry-run) DRY=1 ;;
    -h|--help) sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "sync-plugin.sh: unknown option: $arg" >&2; exit 2 ;;
  esac
done
# shellcheck source=lib/plugin.sh
. "$REPO/lib/plugin.sh"

if ((from_live)); then
  src=$PLUGIN_DST; dst=$PLUGIN_SRC; lsrc=live; ldst=repo
else
  src=$PLUGIN_SRC; dst=$PLUGIN_DST; lsrc=repo; ldst=live
fi

if [ -L "$src" ]; then
  echo "error    $src is a symlink (an older install?). Run ./install.sh to replace it with a copy." >&2
  exit 1
fi
if [ ! -d "$src" ]; then
  echo "error    $src does not exist" >&2
  exit 1
fi

if plugin_same "$src" "$dst"; then
  echo "ok       $dst is already identical to $src"
  exit 0
fi

if [ -L "$dst" ]; then
  case $(readlink -f -- "$dst" || true) in
    "$REPO"/*) ;;
    *) if ! ((FORCE)); then
         echo "refused  $dst is a symlink to $(readlink -- "$dst"), not into this repo" >&2
         echo "         (use --force to remove the link - never its target - and copy)" >&2
         exit 1
       fi ;;
  esac
fi

# --from-live leaves junk-named files out of the copy (*.pyc, *~, .*.swp, ...).
# If git tracks such a file under the plugin folder, the copy would silently
# drop it from the repo, so refuse instead.
if ((from_live)) && command -v git >/dev/null && git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
  tracked_junk=$(git -C "$REPO" ls-files -z -- "plugin/$PLUGIN_ID" | python3 -I "$PLUGIN_TOOL" match-junk) || {
    echo "error    could not check tracked files under plugin/$PLUGIN_ID" >&2; exit 1; }
  if [ -n "$tracked_junk" ]; then
    echo "refused  git tracks files under plugin/$PLUGIN_ID whose names a copy leaves out" >&2
    echo "         (editor/bytecode junk patterns); --from-live would drop them from the repo:" >&2
    printf '%s\n' "$tracked_junk" | sed 's/^/           /' >&2
    echo "         Rename them, or remove them from git, first." >&2
    exit 1
  fi
fi

plugin_call_guard "syncing" || exit 1

if [ -e "$dst" ] && [ ! -L "$dst" ]; then
  echo "sync     $lsrc -> $ldst; differences ($lsrc vs $ldst):"
  plugin_diff_summary "$src" "$dst" "$lsrc" "$ldst"
  plugin_copy "$src" "$dst" backup
else
  echo "sync     $lsrc -> $ldst: $dst"
  plugin_copy "$src" "$dst" backup
fi
((DRY)) && exit 0
echo "done     $dst"

if ((from_live)) && command -v git >/dev/null && git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
  echo
  echo "git status --short plugin/:"
  git -C "$REPO" status --short plugin/
  # Files git ignores never show up above. Junk is not copied, but list
  # whatever ignored files are present so nothing sits there unnoticed.
  ignored=$(git -C "$REPO" status --short --ignored plugin/ | grep '^!!' || true)
  if [ -n "$ignored" ]; then
    echo
    echo "ignored by git under plugin/ (not committed; backups are expected):"
    printf '%s\n' "$ignored"
  fi
fi
