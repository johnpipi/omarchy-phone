# Shared by install.sh, sync-plugin.sh and uninstall.sh: copying the bar
# widget between the repository and ~/.config/omarchy/plugins.
#
# The plugin sits at the root of the repository, so it gets installed in one
# of two ways:
#   checkout  the repository itself is the installed plugin folder, as left by
#             `omarchy plugin add` (plugin_is_self). Nothing is ever copied.
#   copy      the repository is a clone somewhere else, and the plugin's own
#             files (the "payload": the PAYLOAD list in lib/plugin_tool.py is
#             the only place that names them) are copied to the plugins
#             folder; anything else in the clone is ignored. For comparing
#             and copying, the payload is first copied to a temporary folder,
#             PLUGIN_SRC (plugin_stage_payload).
#
# The copy is a real directory, not a symlink: Omarchy's plugin validator
# rejects a plugin folder that is (or contains) a symlink.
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
PLUGIN_SRC=""   # the staged payload; set by plugin_stage_payload
PLUGINS_DIR=$HOME/.config/omarchy/plugins
PLUGIN_DST=$PLUGINS_DIR/$PLUGIN_ID
PLUGIN_TOOL=$REPO/lib/plugin_tool.py
PHONE_LINK=${PREFIX:-$HOME/.local}/bin/phone
UNIT_LINK=$HOME/.config/systemd/user/phone-monitor.service
# Not a real path: the name from which the lock, staging and backup names used
# by --from-live are made, so they land in the repository root as
# .johnpipi.omarchy-phone.{lock,new.*,bak.*}.
PLUGIN_ROOT_KEY=$REPO/$PLUGIN_ID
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
# While --from-live replaces entries of the repository root: the backup folder,
# the names that existed before, and the names that are new.
_PLUGIN_ROOT_BACKUP=""
_PLUGIN_ROOT_ORIG=()
_PLUGIN_ROOT_NEW=()
_PLUGIN_TMP=""     # holds PLUGIN_SRC until the script exits

_present() { [ -e "$1" ] || [ -L "$1" ]; }

# Undo a partly done --from-live. What was done is read off the disk, so it
# doesn't matter where it stopped. Undone new copies go back into the staging
# folder (removed afterwards); nothing in the repository itself is deleted.
# Signals are ignored meanwhile, and the variable naming the backup is cleared
# only at the end: a signal must neither stop this half-way nor start a second
# cleanup that deletes the staging folder under it.
_plugin_root_rollback() {
  local name backup=$_PLUGIN_ROOT_BACKUP stage=$_PLUGIN_STAGE failed=0 undone=0
  [ -n "$backup" ] || return 0
  trap '' INT TERM HUP
  for name in "${_PLUGIN_ROOT_ORIG[@]}"; do
    _present "$backup/$name" || continue
    undone=1
    if _present "$REPO/$name"; then
      mkdir -p -- "$stage/.undone" && mv -T -- "$REPO/$name" "$stage/.undone/$name" || { failed=1; continue; }
    fi
    mv -T -- "$backup/$name" "$REPO/$name" || failed=1
  done
  for name in "${_PLUGIN_ROOT_NEW[@]}"; do
    if _present "$REPO/$name" && ! _present "$stage/$name"; then
      undone=1
      mv -T -- "$REPO/$name" "$stage/$name" || failed=1
    fi
  done
  [ ! -d "$backup" ] || rmdir -- "$backup" 2>/dev/null || failed=1
  if [ $failed = 1 ]; then
    echo "WARNING  could not put everything back; the previous plugin files are in $backup" >&2
  elif [ $undone = 1 ]; then
    echo "restored the plugin files in $REPO (interrupted or failed)" >&2
  fi
  _PLUGIN_ROOT_BACKUP=""
  [ "$_PLUGIN_EXITING" = 1 ] || _plugin_signal_traps
}

_plugin_cleanup() {
  _plugin_root_rollback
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
_PLUGIN_EXITING=0
_plugin_exit_cleanup() {
  _PLUGIN_EXITING=1
  trap '' INT TERM HUP      # a second Ctrl-C must not stop the putting-back
  _plugin_cleanup
  [ -z "$_PLUGIN_TMP" ] || rm -rf -- "$_PLUGIN_TMP"
  _PLUGIN_TMP=""
}
_plugin_signal_traps() {
  trap '_plugin_exit_cleanup; trap - EXIT; exit 130' INT
  trap '_plugin_exit_cleanup; trap - EXIT; exit 143' TERM
  trap '_plugin_exit_cleanup; trap - EXIT; exit 129' HUP
}
trap '_plugin_exit_cleanup' EXIT
_plugin_signal_traps

# ---- where the plugin is -------------------------------------------------------

# Checkout mode: this repository IS the installed plugin folder. A symlink at
# the plugin path doesn't count, even one to this repository: the validator
# rejects it, and it is replaced by a copy like any other link into the repo.
plugin_is_self() {
  [ -d "$PLUGIN_DST" ] && [ ! -L "$PLUGIN_DST" ] \
    && [ "$(readlink -f -- "$PLUGIN_DST")" = "$(readlink -f -- "$REPO")" ]
}

# link_into LINK DIR: LINK is a symlink to DIR or something in it. The target
# need not exist (-m): links from older installs point at plugin/..., which is
# gone.
link_into() {
  local dir
  [ -L "$1" ] || return 1
  dir=$(readlink -m -- "$2")
  case $(readlink -m -- "$1") in "$dir"|"$dir"/*) return 0 ;; *) return 1 ;; esac
}
link_into_repo() { link_into "$1" "$REPO"; }

# plugin_other_root: the installed folder is not this repository but is an
# install root of its own, so it can't be treated as a mere copy of the widget.
# Prints why: "git" if it is a git checkout (from `omarchy plugin add`), else
# "linked" if the phone or unit link leads to an existing file in it (a full
# copy without .git whose install.sh was run); moving it would break the link.
# A link that already dangles doesn't count. All three scripts decide by this.
plugin_other_root() {
  local l
  [ -d "$PLUGIN_DST" ] && [ ! -L "$PLUGIN_DST" ] && ! plugin_is_self || return 1
  if _present "$PLUGIN_DST/.git"; then echo git; return 0; fi
  for l in "$PHONE_LINK" "$UNIT_LINK"; do
    if [ -e "$l" ] && link_into "$l" "$PLUGIN_DST"; then echo linked; return 0; fi
  done
  return 1
}

# plugin_other_root_message git|linked: the start of a refusal.
plugin_other_root_message() {
  if [ "$1" = git ]; then
    echo "refused  $PLUGIN_DST is a git checkout (installed with omarchy plugin add)."
    echo "         Update it with: omarchy plugin update $PLUGIN_ID"
    echo "         and run install.sh from inside that folder for the CLI and the service."
  else
    echo "refused  the phone command or phone-monitor.service is linked into"
    echo "         $PLUGIN_DST,"
    echo "         which is a full copy of this project, not just the widget. Replacing it"
    echo "         would break those links."
  fi
}

# plugin_stage_payload: copy the repository's payload (junk left out) to a
# temporary folder and set PLUGIN_SRC to it. After a failure PLUGIN_SRC names
# a folder that doesn't exist, which never compares as "the same". Calling it
# again makes a fresh copy.
plugin_stage_payload() {
  [ -z "$_PLUGIN_TMP" ] || rm -rf -- "$_PLUGIN_TMP"
  if ! _PLUGIN_TMP=$(mktemp -d "${TMPDIR:-/tmp}/omarchy-phone-payload.XXXXXX"); then
    _PLUGIN_TMP=""; PLUGIN_SRC=/nonexistent
    echo "error    could not make a temporary folder" >&2; return 1
  fi
  PLUGIN_SRC=$_PLUGIN_TMP/payload
  if ! python3 -I "$PLUGIN_TOOL" copy-payload "$REPO" "$PLUGIN_SRC" >&2; then
    rm -rf -- "$PLUGIN_SRC"
    echo "error    could not read the plugin files in $REPO" >&2; return 1
  fi
}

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
_PLUGIN_LOCK_FILE=""
plugin_lock() {
  local dst=$1 lockfile shown=$1 try
  [ "$dst" != "$PLUGIN_ROOT_KEY" ] || shown="the plugin files in $REPO"
  lockfile="$(dirname -- "$dst")/.$(basename -- "$dst").lock"
  mkdir -p -- "$(dirname -- "$dst")" || return 1
  for try in 1 2 3; do
    if ! exec {_PLUGIN_LOCK_FD}>>"$lockfile"; then
      echo "error    cannot open the lock file $lockfile" >&2; _PLUGIN_LOCK_FD=""; return 1
    fi
    if ! flock -n "$_PLUGIN_LOCK_FD"; then
      exec {_PLUGIN_LOCK_FD}>&-; _PLUGIN_LOCK_FD=""
      echo "locked   another install/sync/uninstall is working on $shown right now" >&2
      echo "         (lock: $lockfile). Try again when it has finished." >&2
      return 1
    fi
    # An uninstall deletes the lock file when it removes the plugin (see
    # plugin_unlock_remove). If that happened between our open and our flock,
    # we hold a lock on a file nobody else can see: take the current one.
    if [ "$lockfile" -ef "/proc/self/fd/$_PLUGIN_LOCK_FD" ]; then
      _PLUGIN_LOCK_FILE=$lockfile
      return 0
    fi
    exec {_PLUGIN_LOCK_FD}>&-; _PLUGIN_LOCK_FD=""
  done
  echo "error    the lock file $lockfile keeps being replaced; try again" >&2
  return 1
}
plugin_unlock() {
  if [ -n "$_PLUGIN_LOCK_FD" ]; then exec {_PLUGIN_LOCK_FD}>&-; _PLUGIN_LOCK_FD=""; fi
  _PLUGIN_LOCK_FILE=""
}
# Like plugin_unlock, but also deletes the lock file, while still holding the
# lock. For uninstall.sh once the plugin folder is gone, so nothing of ours is
# left in the plugins folder.
plugin_unlock_remove() {
  if [ -n "$_PLUGIN_LOCK_FD" ] && [ -n "$_PLUGIN_LOCK_FILE" ]; then
    rm -f -- "$_PLUGIN_LOCK_FILE" || true
  fi
  plugin_unlock
}

# .git is skipped, as the validator does.
plugin_has_symlinks() { [ -n "$(find "$1" -name .git -prune -o -type l -print -quit 2>/dev/null)" ]; }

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
  local src=$1 dst=$2 backup_mode=${3:-} shown=$1 links
  [ "$src" != "$PLUGIN_SRC" ] || shown=$REPO     # don't show the temporary path
  if [ ! -d "$src" ] || [ -L "$src" ]; then
    echo "error    $src is not a directory" >&2; return 1
  fi
  if plugin_has_symlinks "$src"; then
    links=$(find "$src" -type l | head -3 | tr '\n' ' ')
    echo "error    the plugin contains symlinks: ${links//"$src"/"$shown"}" >&2; return 1
  fi
  if [ "$DRY" = 1 ]; then
    plugin_clean_stale_stages "$dst"
    if [ -L "$dst" ]; then echo "  would remove the symlink $dst (not its target)"
    elif [ -e "$dst" ] && [ "$backup_mode" = backup ]; then echo "  would move $dst -> $(plugin_backup_name "$dst")"
    fi
    echo "  would copy the plugin files in $shown -> $dst"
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
    _plugin_cleanup; echo "error    could not copy the plugin files" >&2; return 1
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

# ---- copying into the repository root (sync-plugin.sh --from-live) ------------

# plugin_copy_to_root SRC: make the repository's payload match the plugin
# folder SRC (junk left out). Unlike plugin_copy this never replaces the
# destination folder, which here is the repository itself: only the top-level
# payload entries that differ are touched, one by one. The old versions are
# moved to .johnpipi.omarchy-phone.bak.<timestamp>/ in the repository root.
# The names come from `plugin_tool.py changed-top`, which only returns names in
# PAYLOAD and fails if SRC has any other. An interruption or a
# failure puts every entry back.
plugin_copy_to_root() {
  local src=$1 name rc=0
  local -a names
  if [ ! -d "$src" ] || [ -L "$src" ]; then
    echo "error    $src is not a directory" >&2; return 1
  fi
  if plugin_has_symlinks "$src"; then
    echo "error    $src contains symlinks: $(find "$src" -type l | head -3 | tr '\n' ' ')" >&2; return 1
  fi
  if [ "$DRY" = 1 ]; then
    plugin_clean_stale_stages "$PLUGIN_ROOT_KEY"
    _plugin_changed_names "$src" || return 1
    echo "  would save what is replaced or removed in $(plugin_backup_name "$PLUGIN_ROOT_KEY")"
    for name in "${names[@]}"; do
      if ! _present "$src/$name"; then echo "  would remove $REPO/$name"
      elif _present "$REPO/$name"; then echo "  would replace $REPO/$name"
      else echo "  would add $REPO/$name"
      fi
    done
    return 0
  fi
  plugin_lock "$PLUGIN_ROOT_KEY" || return 1
  _plugin_copy_to_root_locked "$src" || rc=$?
  plugin_unlock
  return $rc
}

# Sets the caller's array `names`.
_plugin_changed_names() {
  mapfile -d '' -t names < <(python3 -I "$PLUGIN_TOOL" changed-top "$1" "$REPO")
  if ! wait "$!"; then      # the output is then an error message, not names
    printf '%s\n' "${names[@]}" >&2
    echo "error    could not compare $1 with the plugin files in $REPO" >&2
    return 1
  fi
}

_plugin_copy_to_root_locked() {
  local src=$1 stage backup name
  local -a names
  plugin_clean_stale_stages "$PLUGIN_ROOT_KEY"
  stage="$REPO/.$PLUGIN_ID.new.$$"
  rm -rf -- "$stage"
  _PLUGIN_STAGE=$stage
  if ! python3 -I "$PLUGIN_TOOL" copy "$src" "$stage"; then
    _plugin_cleanup; echo "error    could not copy $src" >&2; return 1
  fi
  if plugin_has_symlinks "$stage" || ! plugin_validate "$stage"; then
    _plugin_cleanup
    echo "error    the copy did not validate; $REPO left unchanged" >&2
    return 1
  fi
  _plugin_changed_names "$stage" || { _plugin_cleanup; return 1; }

  backup=$(plugin_backup_name "$PLUGIN_ROOT_KEY")
  _PLUGIN_ROOT_ORIG=(); _PLUGIN_ROOT_NEW=()
  for name in "${names[@]}"; do
    if _present "$REPO/$name"; then _PLUGIN_ROOT_ORIG+=("$name"); else _PLUGIN_ROOT_NEW+=("$name"); fi
  done
  [ ${#_PLUGIN_ROOT_ORIG[@]} = 0 ] || echo "backup   ${_PLUGIN_ROOT_ORIG[*]} -> $backup/"
  _PLUGIN_ROOT_BACKUP=$backup
  mkdir -- "$backup" || { _PLUGIN_ROOT_BACKUP=""; _plugin_cleanup; return 1; }
  for name in "${names[@]}"; do
    if { ! _present "$REPO/$name" || mv -T -- "$REPO/$name" "$backup/$name"; } \
       && { ! _present "$stage/$name" || mv -T -- "$stage/$name" "$REPO/$name"; }; then
      continue
    fi
    echo "error    could not replace $REPO/$name" >&2
    _plugin_cleanup
    return 1
  done
  _PLUGIN_ROOT_BACKUP=""
  _plugin_cleanup                                  # the staging folder
  if [ ${#_PLUGIN_ROOT_ORIG[@]} = 0 ]; then rmdir -- "$backup"; fi
  # Check the result: the payload only, since what else is in the clone (a
  # virtualenv full of symlinks, say) is not this script's business.
  if ! plugin_stage_payload || plugin_has_symlinks "$PLUGIN_SRC" || ! plugin_validate "$PLUGIN_SRC"; then
    echo "error    the plugin files in $REPO do not validate after copying (backup: $backup)" >&2
    return 1
  fi
}
