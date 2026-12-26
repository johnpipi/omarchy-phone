# Shared by install.sh, sync-plugin.sh and uninstall.sh: copying the bar
# widget between the repository and ~/.config/omarchy/plugins.
#
# The plugin is installed as a real directory, not a symlink: Omarchy's
# plugin validator rejects a plugin folder that is (or contains) a symlink.
#
# The caller sets REPO and HOME and may set DRY=1. Two environment hooks
# exist so the scripts can be tested without touching the desktop session:
#
#   OMARCHY_PHONE_VALIDATE  command that validates a plugin folder (given as
#                           its last argument). Default: omarchy-plugin-validate,
#                           or `omarchy plugin validate`. "skip" skips it.
#   OMARCHY_PHONE_STATUS    command that prints `phone status --json`.
#                           Default: <repo>/bin/phone status --json. "skip"
#                           skips the check for calls in progress.

PLUGIN_ID=johnpipi.omarchy-phone
PLUGIN_SRC=$REPO/plugin/$PLUGIN_ID
PLUGINS_DIR=$HOME/.config/omarchy/plugins
PLUGIN_DST=$PLUGINS_DIR/$PLUGIN_ID
STAMP=$(date +%Y%m%d-%H%M%S)
DRY=${DRY:-0}

# The backup name for a plugin folder: dot-prefixed so the Omarchy shell's
# plugin scan (which skips hidden folders) does not load it as a second copy.
# Never an existing name: a second backup in the same second gets -2, -3, ...
plugin_backup_name() {
  local base n=1 name
  base="$(dirname "$1")/.$(basename "$1").bak.$STAMP"
  name=$base
  while [ -e "$name" ] || [ -L "$name" ]; do n=$((n + 1)); name="$base-$n"; done
  echo "$name"
}

# plugin_same A B: true if both are real directories with identical contents.
plugin_same() {
  [ -d "$1" ] && [ ! -L "$1" ] && [ -d "$2" ] && [ ! -L "$2" ] && diff -rq "$1" "$2" >/dev/null 2>&1
}

# plugin_diff_summary FROM TO [FROM-LABEL] [TO-LABEL]: a short list of what differs.
plugin_diff_summary() {
  local a=$1 b=$2 la=${3:-repo} lb=${4:-installed} n=0 line
  while IFS= read -r line; do
    n=$((n + 1))
    if [ $n -gt 12 ]; then echo "    ..."; break; fi
    case $line in
      "Files "*" differ")
        line=${line#Files "$a"/}; echo "    changed:  ${line%% and *}" ;;
      "Only in $a"*)
        line=${line#Only in "$a"}; line=${line#/}; line=${line/: //}; line=${line#/}
        echo "    only in $la: $line" ;;
      "Only in $b"*)
        line=${line#Only in "$b"}; line=${line#/}; line=${line/: //}; line=${line#/}
        echo "    only in $lb: $line" ;;
      *) echo "    $line" ;;
    esac
  done < <(diff -rq "$a" "$b" 2>&1)
}

plugin_has_symlinks() { [ -n "$(find "$1" -type l -print -quit 2>/dev/null)" ]; }

# plugin_validate DIR: run the Omarchy validator. Returns non-zero (after
# printing why) if it fails; prints a note and succeeds if it can't be run.
plugin_validate() {
  local dir=$1 cmd=${OMARCHY_PHONE_VALIDATE:-}
  if [ "$cmd" = skip ]; then return 0; fi
  if [ -z "$cmd" ]; then
    if command -v omarchy-plugin-validate >/dev/null; then cmd=omarchy-plugin-validate
    elif command -v omarchy >/dev/null; then cmd="omarchy plugin validate"
    else
      echo "note     omarchy plugin validate not found; plugin not validated"
      return 0
    fi
  fi
  local out
  # shellcheck disable=SC2086  # cmd is a command line
  if ! out=$($cmd "$dir" 2>&1); then
    echo "INVALID  $dir failed validation:" >&2
    [ -n "$out" ] && printf '%s\n' "$out" | sed 's/^/         /' >&2
    return 1
  fi
  return 0
}

# plugin_call_guard: refuse (return 1) while `phone status --json` reports a
# call, because replacing the widget reloads it. FORCE=1 skips the check.
plugin_call_guard() {
  [ "${FORCE:-0}" = 1 ] && return 0
  local cmd=${OMARCHY_PHONE_STATUS:-} json n
  [ "$cmd" = skip ] && return 0
  [ -n "$cmd" ] || cmd="$REPO/bin/phone status --json"
  # shellcheck disable=SC2086
  if ! json=$($cmd 2>/dev/null); then
    echo "note     could not run '$cmd'; not checking for calls in progress"
    return 0
  fi
  n=$(printf '%s' "$json" | python3 -c 'import json,sys
try: print(len(json.load(sys.stdin).get("calls") or []))
except Exception: print("?")' 2>/dev/null)
  if [ "$n" = "?" ] || [ -z "$n" ]; then
    echo "note     could not read phone status; not checking for calls in progress"
    return 0
  fi
  if [ "$n" != 0 ]; then
    echo "refused  a call is in progress ($n call(s) in 'phone status'); replacing the" >&2
    echo "         widget now would reload it mid-call. Retry after the call, or use --force." >&2
    return 1
  fi
  return 0
}

# plugin_copy SRC DST [backup]: replace DST with a copy of SRC.
#   SRC must be a real directory without symlinks. The copy is staged next to
#   DST under a hidden name, validated, then swapped in. An existing DST is
#   moved to the timestamped backup name first when the third argument is
#   "backup"; a symlink DST is just removed. Prints what it did.
plugin_copy() {
  local src=$1 dst=$2 backup_mode=${3:-} stage parent backup=""
  if [ ! -d "$src" ] || [ -L "$src" ]; then
    echo "error    $src is not a directory" >&2; return 1
  fi
  if plugin_has_symlinks "$src"; then
    echo "error    $src contains symlinks: $(find "$src" -type l | head -3 | tr '\n' ' ')" >&2; return 1
  fi
  parent=$(dirname "$dst")
  if [ "$DRY" = 1 ]; then
    if [ -L "$dst" ]; then echo "  would remove symlink $dst"
    elif [ -e "$dst" ] && [ "$backup_mode" = backup ]; then echo "  would move $dst -> $(plugin_backup_name "$dst")"
    fi
    echo "  would copy $src -> $dst"
    return 0
  fi
  mkdir -p "$parent"
  stage="$parent/.$(basename "$dst").new.$$"
  rm -rf "$stage"
  cp -r "$src" "$stage" || { rm -rf "$stage"; return 1; }
  if plugin_has_symlinks "$stage" || ! plugin_validate "$stage"; then
    rm -rf "$stage"
    echo "error    the copy did not validate; $dst left unchanged" >&2
    return 1
  fi
  if [ -L "$dst" ]; then
    rm -f "$dst"
  elif [ -e "$dst" ]; then
    if [ "$backup_mode" != backup ]; then
      rm -rf "$stage"; echo "error    $dst exists (internal: no backup requested)" >&2; return 1
    fi
    backup=$(plugin_backup_name "$dst")
    mv -T "$dst" "$backup" || { rm -rf "$stage"; return 1; }
    echo "backup   $dst -> $backup"
  fi
  mv -T "$stage" "$dst" || { echo "error    could not move the copy into place (backup: ${backup:-none})" >&2; return 1; }
  if plugin_has_symlinks "$dst" || ! plugin_validate "$dst"; then
    echo "error    $dst does not validate after copying (backup: ${backup:-none})" >&2
    return 1
  fi
  return 0
}
