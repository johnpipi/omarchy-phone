#!/bin/bash
# Copy the bar widget between the repository and the installed plugin folder,
# for the edit loop. (The CLI and the systemd unit are symlinked by
# install.sh and need no syncing; the plugin is a copy because Omarchy's
# validator rejects symlinked plugin folders.)
#
# Usage: ./sync-plugin.sh [--from-live] [--force] [--dry-run]
#
#   (default)    repo -> live: the widget's files at the top of the repo
#                (manifest.json, *.qml, ...; not bin/, tests/, .git etc.) are
#                copied to ~/.config/omarchy/plugins/johnpipi.omarchy-phone.
#                The shell reloads the widget.
#   --from-live  live -> repo: the installed files are copied to the top of
#                the repo (for when the widget was edited in place), then
#                `git status --short` for them is shown. Only the widget's own
#                files are ever replaced or removed there; refused if the
#                installed folder holds anything that is not on the list of
#                those (PAYLOAD in lib/plugin_tool.py), --force or not.
#   --force      run even while `phone status --json` shows a call, and
#                replace a destination symlink that points outside this repo
#                (the link only, never its target).
#   --dry-run    print what would be done and change nothing (a call in
#                progress is reported, not treated as an error).
#
# If this folder is itself the installed plugin (it came from `omarchy plugin
# add`) there is nothing to sync, and the script says so and exits 0. An
# installed plugin that is some other git checkout, or a full copy of this
# project that the phone or unit link points into, is refused, --force or not.
#
# Nothing is deleted without a backup: what is being replaced is first moved
# to .johnpipi.omarchy-phone.bak.<timestamp> (the whole folder, in the plugins
# folder; or just the replaced files, in the repo, git-ignored). Nothing happens
# if both sides are already identical apart from junk files (editor swap
# files, *.pyc, .DS_Store, ...; see lib/plugin.sh), which are never copied.
# --from-live refuses if git tracks a junk-named file of the widget. Runs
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
    -h|--help) sed -n '2,37p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "sync-plugin.sh: unknown option: $arg" >&2; exit 2 ;;
  esac
done
# shellcheck source=lib/plugin.sh
. "$REPO/lib/plugin.sh"

if plugin_is_self; then
  echo "ok       $REPO is itself the installed plugin folder; nothing to sync"
  exit 0
fi

if ((from_live)); then
  if [ -L "$PLUGIN_DST" ]; then
    echo "error    $PLUGIN_DST is a symlink (an older install?). Run ./install.sh to replace it with a copy." >&2
    exit 1
  fi
  if [ ! -d "$PLUGIN_DST" ]; then
    echo "error    $PLUGIN_DST does not exist" >&2
    exit 1
  fi
fi

# Not even with --force: the phone and unit links may point into that folder,
# and this script doesn't manage those, so replacing it would leave them
# dangling. install.sh --force moves the links first.
if root=$(plugin_other_root); then
  plugin_other_root_message "$root" >&2
  if ((from_live)) && [ "$root" = git ]; then
    echo "         To bring edits made there into this repo, use git." >&2
  elif ((from_live)); then
    echo "         To bring edits made there into this repo, copy the files by hand." >&2
  else
    echo "         To back it up and use this repo's plugin and CLI instead: ./install.sh --force" >&2
  fi
  exit 1
fi

plugin_stage_payload || exit 1
if ((from_live)); then
  src=$PLUGIN_DST; dst=$PLUGIN_SRC; lsrc=live; ldst=repo; shown="the plugin files in $REPO"
else
  src=$PLUGIN_SRC; dst=$PLUGIN_DST; lsrc=repo; ldst=live; shown=$PLUGIN_DST
fi

if plugin_same "$src" "$dst"; then
  echo "ok       $PLUGIN_DST and the plugin files in $REPO are already identical"
  exit 0
fi

if [ -L "$PLUGIN_DST" ] && ! link_into_repo "$PLUGIN_DST" && ! ((FORCE)); then
  echo "refused  $PLUGIN_DST is a symlink to $(readlink -- "$PLUGIN_DST"), not into this repo" >&2
  echo "         (use --force to remove the link - never its target - and copy)" >&2
  exit 1
fi

# --from-live writes into the top of the repo, next to bin/, tests/, .git, ...,
# so it only takes names known to be widget files.
if ((from_live)); then
  unknown=$(python3 -I "$PLUGIN_TOOL" unknown-top "$PLUGIN_DST") || {
    echo "error    could not read $PLUGIN_DST" >&2
    printf '%s\n' "$unknown" >&2; exit 1; }
  if [ -n "$unknown" ]; then
    echo "refused  $PLUGIN_DST contains names not known as plugin files:" >&2
    printf '%s\n' "$unknown" | sed 's/^/           /' >&2
    echo "         Nothing was changed. If it is a real plugin file, add its name to PAYLOAD in" >&2
    echo "         lib/plugin_tool.py; otherwise move it out of the installed folder." >&2
    exit 1
  fi
fi

# --from-live leaves junk-named files out of the copy (*.pyc, *~, .*.swp, ...).
# If git tracks such a file among the widget's files, the copy would silently
# drop it from the repo, so refuse instead.
if ((from_live)) && command -v git >/dev/null && git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
  tracked_junk=$(git -C "$REPO" ls-files -z | python3 -I "$PLUGIN_TOOL" match-junk) || {
    echo "error    could not check the plugin files git tracks" >&2; exit 1; }
  if [ -n "$tracked_junk" ]; then
    echo "refused  git tracks plugin files whose names a copy leaves out" >&2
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
else
  echo "sync     $lsrc -> $ldst: $dst"
fi
if ((from_live)); then
  plugin_copy_to_root "$PLUGIN_DST" || exit 1
else
  plugin_copy "$PLUGIN_SRC" "$PLUGIN_DST" backup || exit 1
fi
((DRY)) && exit 0
echo "done     $shown"

if ((from_live)) && command -v git >/dev/null && git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
  # The widget's files, whether on disk or only still known to git (removed).
  mapfile -d '' -t paths < <(git -C "$REPO" ls-files -z | python3 -I "$PLUGIN_TOOL" payload-names "$REPO")
  echo
  echo "git status --short (plugin files):"
  git -C "$REPO" --literal-pathspecs status --short -- "${paths[@]}"
  # Files git ignores never show up above. Junk is not copied, but list
  # whatever ignored files are present so nothing sits there unnoticed.
  for p in "$REPO/.$PLUGIN_ID".*; do
    [ ! -e "$p" ] || paths+=("${p##*/}")
  done
  ignored=$(git -C "$REPO" --literal-pathspecs status --short --ignored -- "${paths[@]}" | grep '^!!' || true)
  if [ -n "$ignored" ]; then
    echo
    echo "ignored by git among the plugin files (not committed; backups are expected):"
    printf '%s\n' "$ignored"
  fi
fi
