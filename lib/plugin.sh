# Shared by install.sh, sync-plugin.sh and uninstall.sh: copying the bar
# widget between the repository and ~/.config/omarchy/plugins.
#
# The plugin is installed as a real directory, not a symlink: Omarchy's
# plugin validator rejects a plugin folder that is (or contains) a symlink.
#
# Two comparisons (see lib/plugin_tool.py):
#   strict   every file, symlink and directory counts. Only a strict match
#            ever lets something be deleted without a backup.
#   lenient  junk FILES are ignored, by file name only: *.pyc, *.pyo, *.swp,
#            *.swo, *~, .DS_Store, .*.bak.*, .*.new.* (plus a __pycache__
#            folder holding only bytecode). Used for "up to date / nothing
#            to do", and copies leave the same files out. Whenever a folder is
#            replaced or removed after only a lenient match, it is moved to a
#            backup, so junk such as an editor's recovery file is never lost.
# Any error while comparing means "not the same".
#
# Copy+swap runs under a lock (flock on .<name>.lock beside the target), so two
# runs never interleave; the second fails at once.
#
# The caller sets REPO and HOME and may set DRY=1 and FORCE=1. Environment
# hooks, so the scripts can be tested without touching the desktop session:
#
#   OMARCHY_PHONE_VALIDATE  shell command line that validates a plugin folder;
#                           the folder is appended as its last argument (it is
#                           run with bash -c, so quote paths with spaces).
#                           Default: omarchy-plugin-validate, or
#                           `omarchy plugin validate`. "skip" skips it.
#   OMARCHY_PHONE_STATUS    shell command line (run with bash -c) that prints
#                           `phone status --json`. Default: <repo>/bin/phone
#                           status --json. "skip" skips the check for calls.
#   OMARCHY_PHONE_STAMP     timestamp used in backup names (default: now,
#                           as YYYYmmdd-HHMMSS).

PLUGIN_ID=johnpipi.omarchy-phone
PLUGIN_SRC=$REPO/plugin/$PLUGIN_ID
PLUGINS_DIR=$HOME/.config/omarchy/plugins
PLUGIN_DST=$PLUGINS_DIR/$PLUGIN_ID
PLUGIN_TOOL=$REPO/lib/plugin_tool.py
STAMP=${OMARCHY_PHONE_STAMP:-$(date +%Y%m%d-%H%M%S)}
DRY=${DRY:-0}
FORCE=${FORCE:-0}
STAGE_MAX_AGE_MIN=60

# ---- interruption safety -----------------------------------------------------
# While a copy is in flight these name what to clean up: the staging folder,
# and during the swap the backup to move back if the new copy never landed.
_PLUGIN_STAGE=""
_PLUGIN_SWAP_DST=""
_PLUGIN_SWAP_BACKUP=""

_plugin_cleanup() {
  if [ -n "$_PLUGIN_STAGE" ] && [ -e "$_PLUGIN_STAGE" ]; then
    rm -rf -- "$_PLUGIN_STAGE"
  fi
  _PLUGIN_STAGE=""
  if [ -n "$_PLUGIN_SWAP_BACKUP" ] && [ ! -e "$_PLUGIN_SWAP_DST" ] && [ -e "$_PLUGIN_SWAP_BACKUP" ]; then
    if mv -T -- "$_PLUGIN_SWAP_BACKUP" "$_PLUGIN_SWAP_DST"; then
      echo "restored $_PLUGIN_SWAP_DST from $_PLUGIN_SWAP_BACKUP (interrupted)" >&2
    else
      echo "WARNING  interrupted mid-swap: the previous copy is at $_PLUGIN_SWAP_BACKUP" >&2
    fi
  fi
  _PLUGIN_SWAP_BACKUP=""; _PLUGIN_SWAP_DST=""
}
trap '_plugin_cleanup' EXIT
trap '_plugin_cleanup; trap - EXIT; exit 130' INT
trap '_plugin_cleanup; trap - EXIT; exit 143' TERM
trap '_plugin_cleanup; trap - EXIT; exit 129' HUP

# Remove staging folders left beside DST by an interrupted earlier run:
# exactly .<name>.new.<digits>, older than STAGE_MAX_AGE_MIN minutes.
plugin_clean_stale_stages() {
  local dst=$1 parent base d suffix
  parent=$(dirname -- "$dst"); base=$(basename -- "$dst")
  [ -d "$parent" ] || return 0
  for d in "$parent/.$base.new."*; do
    [ -d "$d" ] && [ ! -L "$d" ] || continue
    suffix=${d##*/".$base.new."}
    [[ $suffix =~ ^[0-9]+$ ]] || continue
    if [ -n "$(find "$d" -maxdepth 0 -mmin +"$STAGE_MAX_AGE_MIN" -print 2>/dev/null)" ]; then
      if [ "$DRY" = 1 ]; then
        echo "cleanup  would remove stale staging folder $d"
      else
        echo "cleanup  removing stale staging folder $d"
        rm -rf -- "$d"
      fi
    fi
  done
}

# ---- naming and comparing ----------------------------------------------------

# The backup name for a plugin folder: dot-prefixed so the Omarchy shell's
# plugin scan (which skips hidden folders) does not load it as a second copy.
# Never an existing name: a second backup with the same stamp gets -2, -3, ...
plugin_backup_name() {
  local base n=1 name
  base="$(dirname -- "$1")/.$(basename -- "$1").bak.$STAMP"
  name=$base
  while [ -e "$name" ] || [ -L "$name" ]; do n=$((n + 1)); name="$base-$n"; done
  printf '%s\n' "$name"
}

# plugin_same A B [strict|lenient]: both are real directories and the
# comparison (default lenient) proves them the same. Errors mean "no".
plugin_same() {
  [ -d "$1" ] && [ ! -L "$1" ] && [ -d "$2" ] && [ ! -L "$2" ] \
    && python3 -I "$PLUGIN_TOOL" compare "${3:-lenient}" "$1" "$2" >/dev/null 2>&1
}

# plugin_diff_summary FROM TO [FROM-LABEL] [TO-LABEL] [strict|lenient]:
# what differs, one per line (an error is shown as a line too).
plugin_diff_summary() {
  python3 -I "$PLUGIN_TOOL" compare "${5:-lenient}" "$1" "$2" "${3:-repo}" "${4:-installed}" || true
}

# ---- locking -------------------------------------------------------------------
# plugin_lock DST: take an exclusive lock on .<name>.lock beside DST, without
# waiting. Fails (printing why) if another run holds it. Released by
# plugin_unlock or when the process exits.
_PLUGIN_LOCK_FD=""
plugin_lock() {
  local dst=$1 lockfile
  lockfile="$(dirname -- "$dst")/.$(basename -- "$dst").lock"
  mkdir -p -- "$(dirname -- "$dst")" || return 1
  if ! exec {_PLUGIN_LOCK_FD}>>"$lockfile"; then
    echo "error    cannot open the lock file $lockfile" >&2; _PLUGIN_LOCK_FD=""; return 1
  fi
  if ! flock -n "$_PLUGIN_LOCK_FD"; then
    exec {_PLUGIN_LOCK_FD}>&-; _PLUGIN_LOCK_FD=""
    echo "locked   another install/sync/uninstall is working on $dst right now" >&2
    echo "         (lock: $lockfile). Try again when it has finished." >&2
    return 1
  fi
}
plugin_unlock() {
  if [ -n "$_PLUGIN_LOCK_FD" ]; then exec {_PLUGIN_LOCK_FD}>&-; _PLUGIN_LOCK_FD=""; fi
}

plugin_has_symlinks() { [ -n "$(find "$1" -type l -print -quit 2>/dev/null)" ]; }

# ---- validation and the call check ------------------------------------------

# plugin_validate DIR: run the Omarchy validator. Returns non-zero (after
# printing why) if it fails; prints a note and succeeds if it can't be run.
plugin_validate() {
  local dir=$1 out rc
  local -a cmd
  case ${OMARCHY_PHONE_VALIDATE:-} in
    skip) return 0 ;;
    "")
      if command -v omarchy-plugin-validate >/dev/null; then cmd=(omarchy-plugin-validate "$dir")
      elif command -v omarchy >/dev/null; then cmd=(omarchy plugin validate "$dir")
      else
        echo "note     omarchy plugin validate not found; plugin not validated"
        return 0
      fi ;;
    *) cmd=(bash -c "$OMARCHY_PHONE_VALIDATE \"\$1\"" plugin-validate "$dir") ;;
  esac
  out=$("${cmd[@]}" 2>&1); rc=$?
  if [ $rc -ne 0 ]; then
    echo "INVALID  $dir failed validation:" >&2
    [ -n "$out" ] && printf '%s\n' "$out" | sed 's/^/         /' >&2
    return 1
  fi
  return 0
}

# plugin_calls_in_progress: prints the number of calls `phone status --json`
# reports and returns 0 if there are any. Returns 1 (no output) when there are
# none, the check is skipped, or the status can't be read (with a note).
plugin_calls_in_progress() {
  local json n
  local -a cmd
  case ${OMARCHY_PHONE_STATUS:-} in
    skip) return 1 ;;
    "") cmd=("$REPO/bin/phone" status --json) ;;
    *) cmd=(bash -c "$OMARCHY_PHONE_STATUS") ;;
  esac
  if ! json=$("${cmd[@]}" 2>/dev/null); then
    echo "note     could not run phone status; not checking for calls in progress" >&2
    return 1
  fi
  n=$(printf '%s' "$json" | python3 -I -c 'import json,sys
try: print(len(json.load(sys.stdin).get("calls") or []))
except Exception: print("?")' 2>/dev/null)
  if [ "$n" = "?" ] || [ -z "$n" ]; then
    echo "note     could not read phone status; not checking for calls in progress" >&2
    return 1
  fi
  [ "$n" != 0 ] || return 1
  echo "$n"
}

# plugin_call_guard WHAT: return 1 (after explaining) if a call is in progress
# and neither FORCE nor DRY is set. In a dry run it only reports.
plugin_call_guard() {
  local what=$1 n
  [ "$FORCE" = 1 ] && return 0
  n=$(plugin_calls_in_progress) || return 0
  if [ "$DRY" = 1 ]; then
    echo "note     a call is in progress ($n in 'phone status'); a real run would refuse"
    return 0
  fi
  echo "refused  a call is in progress ($n in 'phone status'); $what now would reload" >&2
  echo "         or remove the bar widget mid-call. Retry after the call, or use --force." >&2
  return 1
}

# ---- copying ------------------------------------------------------------------

# plugin_copy SRC DST [backup]: replace DST with a copy of SRC (junk left out).
#   SRC must be a real directory without symlinks. The copy is staged next to
#   DST under a hidden name, validated, then swapped in. An existing DST is
#   moved to the timestamped backup name first when the third argument is
#   "backup"; a symlink DST (the link only, never its target) is removed.
#   An interruption at any point removes the staging folder, and puts the
#   backup back if the new copy hadn't landed yet.
plugin_copy() {
  local src=$1 dst=$2 backup_mode=${3:-} stage parent backup=""
  if [ ! -d "$src" ] || [ -L "$src" ]; then
    echo "error    $src is not a directory" >&2; return 1
  fi
  if plugin_has_symlinks "$src"; then
    echo "error    $src contains symlinks: $(find "$src" -type l | head -3 | tr '\n' ' ')" >&2; return 1
  fi
  parent=$(dirname -- "$dst")
  if [ "$DRY" = 1 ]; then
    plugin_clean_stale_stages "$dst"
    if [ -L "$dst" ]; then echo "  would remove the symlink $dst (not its target)"
    elif [ -e "$dst" ] && [ "$backup_mode" = backup ]; then echo "  would move $dst -> $(plugin_backup_name "$dst")"
    fi
    echo "  would copy $src -> $dst"
    return 0
  fi
  plugin_lock "$dst" || return 1
  local rc=0
  _plugin_copy_locked "$src" "$dst" "$backup_mode" || rc=$?
  plugin_unlock
  return $rc
}

_plugin_copy_locked() {
  local src=$1 dst=$2 backup_mode=$3 stage parent backup=""
  parent=$(dirname -- "$dst")
  plugin_clean_stale_stages "$dst"
  stage="$parent/.$(basename -- "$dst").new.$$"
  rm -rf -- "$stage"
  _PLUGIN_STAGE=$stage
  if ! python3 -I "$PLUGIN_TOOL" copy "$src" "$stage"; then
    _plugin_cleanup; echo "error    could not copy $src" >&2; return 1
  fi
  if plugin_has_symlinks "$stage" || ! plugin_validate "$stage"; then
    _plugin_cleanup
    echo "error    the copy did not validate; $dst left unchanged" >&2
    return 1
  fi
  if [ -L "$dst" ]; then
    rm -f -- "$dst" || { _plugin_cleanup; return 1; }
  elif [ -e "$dst" ]; then
    if [ "$backup_mode" != backup ]; then
      _plugin_cleanup; echo "error    $dst exists (internal: no backup requested)" >&2; return 1
    fi
    backup=$(plugin_backup_name "$dst")
    echo "backup   $dst -> $backup"
    _PLUGIN_SWAP_DST=$dst; _PLUGIN_SWAP_BACKUP=$backup
    if ! mv -T -- "$dst" "$backup"; then
      _PLUGIN_SWAP_BACKUP=""; _plugin_cleanup
      echo "error    could not move $dst aside; nothing changed" >&2; return 1
    fi
  fi
  if ! mv -T -- "$stage" "$dst"; then
    if [ -n "$backup" ] && mv -T -- "$backup" "$dst"; then
      echo "error    could not move the new copy into place; restored $dst from the backup" >&2
    elif [ -n "$backup" ]; then
      echo "error    could not move the new copy into place, nor restore it: the previous copy is at $backup" >&2
    else
      echo "error    could not move the new copy into place" >&2
    fi
    _PLUGIN_SWAP_BACKUP=""; _plugin_cleanup
    return 1
  fi
  _PLUGIN_STAGE=""; _PLUGIN_SWAP_BACKUP=""; _PLUGIN_SWAP_DST=""
  if plugin_has_symlinks "$dst" || ! plugin_validate "$dst"; then
    echo "error    $dst does not validate after copying (backup: ${backup:-none})" >&2
    return 1
  fi
  return 0
}
