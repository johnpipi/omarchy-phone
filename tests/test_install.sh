#!/bin/bash
# install.sh / sync-plugin.sh / uninstall.sh against a temporary HOME and a
# throwaway copy of the repository (sync --from-live writes into the repo).
# Never touches the real home directory or desktop session:
#   - OMARCHY_PHONE_STATUS is a stub that prints a status JSON file;
#   - OMARCHY_PHONE_VALIDATE is the real omarchy-plugin-validate when present
#     (it only reads the folder it is given), else "skip".
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
P=0; F=0
ok()  { P=$((P+1)); echo "PASS: $1"; }
bad() { F=$((F+1)); echo "FAIL: $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/      /' | head -30; }
check() { local desc=$1; shift; if "$@"; then ok "$desc"; else bad "$desc" "${OUT:-}"; fi; }

# A copy of the repo, as a git checkout with one commit (for --from-live's git status).
R=$WORK/repo
mkdir -p "$R"
(cd "$REPO" && tar --exclude=.git --exclude=__pycache__ -cf - .) | (cd "$R" && tar -xf -)
if command -v git >/dev/null; then
  git -C "$R" init -q -b main && git -C "$R" add -A \
    && git -C "$R" -c user.name=test -c user.email=test@example.invalid commit -qm base
fi
# What the plugin consists of, spelled out again on purpose: the "layout" checks
# below compare it with PAYLOAD in lib/plugin_tool.py.
PAYLOAD=(BarWidget.qml PhoneModel.js PhonePanel.qml i18n manifest.json)
OLD_LAYOUT=plugin/johnpipi.omarchy-phone     # where the plugin used to be in the repo
NAME=.johnpipi.omarchy-phone

export HOME=$WORK/home
mkdir -p "$HOME"
DST=$HOME/.config/omarchy/plugins/johnpipi.omarchy-phone
PLUGINS=$HOME/.config/omarchy/plugins

echo '{"service": true, "phones": [], "calls": []}' > "$WORK/status.json"
printf '#!/bin/sh\ncat "%s"\n' "$WORK/status.json" > "$WORK/status-stub"; chmod +x "$WORK/status-stub"
export OMARCHY_PHONE_STATUS=$WORK/status-stub
if command -v omarchy-plugin-validate >/dev/null; then
  export OMARCHY_PHONE_VALIDATE=omarchy-plugin-validate; echo "(validating with omarchy-plugin-validate)"
else
  export OMARCHY_PHONE_VALIDATE=skip; echo "(omarchy-plugin-validate not found: validation skipped)"
fi
call_on()  { echo '{"service": true, "phones": [], "calls": [{"path": "/x/call1", "state": "active", "number": "8015550100"}]}' > "$WORK/status.json"; }
call_off() { echo '{"service": true, "phones": [], "calls": []}' > "$WORK/status.json"; }

run() { OUT=$("$@" 2>&1); RC=$?; }
# Remove test files and folders, but only ever inside $WORK (the mktemp dir).
scrub() {
  local p
  for p in "$@"; do
    case $p in
      "${WORK:?}"/?*) rm -rf -- "$p" ;;
      *) echo "scrub: refusing to remove '$p' (outside the test directory)" >&2; exit 2 ;;
    esac
  done
}
# payload_is REPO DIR: DIR holds exactly REPO's five plugin entries, nothing else.
payload_is() {
  scrub "$WORK/ref"; mkdir "$WORK/ref"
  (cd "$1" && cp -a -- "${PAYLOAD[@]}" "$WORK/ref/") && diff -r "$WORK/ref" "$2" >/dev/null 2>&1
}
same()      { payload_is "$R" "$DST"; }
root_backup() { ls -td "$R/$NAME".bak.* 2>/dev/null | head -1; }
# Checksums, modes and names of everything in a repo that is not plugin: .git included.
rest_of()   { (cd "$1" && find . \( -path './.johnpipi.*' -o -path ./i18n \) -prune -o -type f ! -path ./manifest.json \
                ! -path './*.qml' ! -path ./PhoneModel.js -printf '%m ' -exec sha256sum {} \; | sort -k3); }
no_links()  { [ -d "$DST" ] && [ ! -L "$DST" ] && [ -z "$(find "$DST" -type l)" ]; }
backups()   { find "$PLUGINS" -maxdepth 1 -name '.johnpipi.omarchy-phone.bak.*' | wc -l; }
no_stage()  { [ -z "$(find "$PLUGINS" "$R" -maxdepth 1 -name '.*.new.*' 2>/dev/null)" ]; }

echo "== layout"
tracked_repo=$REPO; git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 || tracked_repo=$R
if command -v git >/dev/null; then
  check "no tracked symlinks" eval '! git -C "$tracked_repo" ls-files -s | grep "^120000"'
  # Prints the tracked plugin entries, then any tracked top-level name that
  # lib/plugin_tool.py doesn't know: add that one to PAYLOAD there (and above)
  # if it is part of the plugin, else to REPO_ONLY there.
  layout_of() {
    git -C "$1" ls-files -z | python3 -I -c '
import sys
sys.path.insert(0, sys.argv[1]); sys.dont_write_bytecode = True
from plugin_tool import PAYLOAD, REPO_ONLY
tops = {p.split("/")[0] for p in sys.stdin.read().split("\0") if p}
print("plugin:", *sorted(tops & PAYLOAD)); print("unknown:", *sorted(tops - PAYLOAD - REPO_ONLY))' "$REPO/lib"
  }
  OUT=$(layout_of "$tracked_repo")
  check "every tracked top-level entry is a known plugin file or known repo-only" \
    [ "$OUT" = "plugin: ${PAYLOAD[*]}"$'\n'"unknown:" ]
  # Some of these may already exist in the repo: only create the missing ones,
  # and put the copy back with a hard reset, which also restores real ones.
  for f in "Brand New.txt" LICENSE preview.png preview-light.png; do
    [ -e "$R/$f" ] || : > "$R/$f"
  done
  git -C "$R" add -f "Brand New.txt" LICENSE preview.png preview-light.png
  OUT=$(layout_of "$R")
  check "the layout check catches a new tracked file, and expects LICENSE and the previews" \
    grep -qx "unknown: Brand New.txt" <<<"$OUT"
  git -C "$R" reset -q --hard HEAD
fi
if [ "$OMARCHY_PHONE_VALIDATE" != skip ]; then
  run omarchy-plugin-validate "$R"
  check "the whole repo root passes the validator" [ "$RC" = 0 ]
else
  echo "SKIP: omarchy-plugin-validate not found: repo root not validated"
fi

echo "== install"
run "$R/install.sh"
check "fresh install exits 0" [ "$RC" = 0 ]
check "phone and unit are symlinks into the repo" \
  [ "$(readlink -f "$HOME/.local/bin/phone")" = "$R/bin/phone" -a "$(readlink -f "$HOME/.config/systemd/user/phone-monitor.service")" = "$R/systemd/phone-monitor.service" ]
check "plugin is a real directory with no symlinks inside (find -type l empty)" no_links
check "plugin copy is exactly the plugin files, identical to the repo" same
check "the copy holds no bin/, tests/, .git, scripts or README" \
  eval '[ "$(ls -A "$DST" | LC_ALL=C sort | tr "\n" " ")" = "$(printf "%s\n" "${PAYLOAD[@]}" | LC_ALL=C sort | tr "\n" " ")" ]'
check "no staging folder left behind" no_stage
check "next steps printed" grep -q "omarchy bar put johnpipi.omarchy-phone --section right" <<<"$OUT"

run "$R/install.sh"
check "rerun: exit 0 and 'up to date'" eval '[ "$RC" = 0 ] && grep -q "(up to date)" <<<"$OUT"'

echo "== non-symlink CLI and unit"
scrub "$HOME/.local/bin/phone"; echo mine > "$HOME/.local/bin/phone"
run "$R/install.sh"
check "regular file at ~/.local/bin/phone refused (exit 1) and kept" eval '[ "$RC" = 1 ] && [ "$(cat "$HOME/.local/bin/phone")" = mine ] && grep -q "refused .*bin/phone" <<<"$OUT"'
run "$R/install.sh" --force
check "--force backs up the file and links phone" eval '[ "$RC" = 0 ] && [ -L "$HOME/.local/bin/phone" ] && [ "$(cat "$HOME"/.local/bin/phone.bak.*)" = mine ]'
ln -sf /usr/bin/true "$HOME/.config/systemd/user/phone-monitor.service"
run "$R/install.sh"
check "foreign symlink for the unit is relinked without --force" eval '[ "$RC" = 0 ] && [ "$(readlink -f "$HOME/.config/systemd/user/phone-monitor.service")" = "$R/systemd/phone-monitor.service" ]'

echo "== differing installed plugin"
echo "// edited in place" >> "$DST/BarWidget.qml"; echo '{}' > "$DST/extra.json"
run "$R/install.sh"
check "differing plugin refused without --force (exit 1)" [ "$RC" = 1 ]
check "refusal names the changed file and the extra file" eval 'grep -q "changed:  BarWidget.qml" <<<"$OUT" && grep -q "only in installed: extra.json" <<<"$OUT"'
check "refused plugin left untouched" eval 'grep -q "edited in place" "$DST/BarWidget.qml" && [ -f "$DST/extra.json" ]'
check "no backup made when refusing" [ "$(backups)" = 0 ]
run "$R/install.sh" --force
check "--force exits 0" [ "$RC" = 0 ]
check "--force made one dot-prefixed timestamped backup holding the edits" \
  eval '[ "$(backups)" = 1 ] && grep -q "edited in place" "$PLUGINS"/.johnpipi.omarchy-phone.bak.*/BarWidget.qml'
check "--force replaced the plugin with the repo copy, no symlinks" eval 'same && no_links'

echo "== stale symlink from an older install"
scrub "$DST"; ln -s "$R/$OLD_LAYOUT" "$DST"     # dangling since the plugin moved to the root
run "$R/install.sh"
check "symlinked plugin replaced by a copy without --force (exit 0)" eval '[ "$RC" = 0 ] && no_links && same'
check "the repo copy behind the old symlink is intact" eval '[ -f "$R/manifest.json" ] && [ -z "$(git -C "$R" status --short 2>/dev/null)" ]'
scrub "$DST"; ln -s "$R" "$DST"
run "$R/install.sh"
check "a symlink to the repo root is also replaced by a copy; the repo is intact" \
  eval '[ "$RC" = 0 ] && no_links && same && [ -z "$(git -C "$R" status --short 2>/dev/null)" ]'

echo "== plugin-path symlink pointing outside the repo"
mkdir -p "$WORK/elsewhere"; echo keep > "$WORK/elsewhere/precious.txt"
scrub "$DST"; ln -s "$WORK/elsewhere" "$DST"
run "$R/install.sh"
check "foreign plugin symlink refused without --force, message names the target" \
  eval '[ "$RC" = 1 ] && [ -L "$DST" ] && grep -q "symlink to $WORK/elsewhere" <<<"$OUT"'
run "$R/install.sh" --force
check "--force removes only the link and installs a copy; the target is untouched" \
  eval '[ "$RC" = 0 ] && no_links && same && [ "$(cat "$WORK/elsewhere/precious.txt")" = keep ] && [ "$(ls -A "$WORK/elsewhere")" = precious.txt ] && grep -q "removing the symlink to $WORK/elsewhere" <<<"$OUT"'

echo "== validation failure"
H2=$WORK/home2; mkdir -p "$H2"
OUT=$(HOME=$H2 OMARCHY_PHONE_VALIDATE=false "$R/install.sh" 2>&1); RC=$?
check "failing validator: exit 1, loud message" eval '[ "$RC" = 1 ] && grep -q "INVALID" <<<"$OUT"'
check "failing validator: plugin not installed, no staging left" \
  eval '[ ! -e "$H2/.config/omarchy/plugins/johnpipi.omarchy-phone" ] && [ -z "$(find "$H2/.config/omarchy/plugins" -mindepth 1 ! -name .johnpipi.omarchy-phone.lock)" ]'
ln -s /etc/hostname "$R/i18n/evil-link"
OUT=$(HOME=$H2 "$R/install.sh" 2>&1); RC=$?
check "a symlink inside the repo plugin is refused" eval '[ "$RC" = 1 ] && grep -q "contains symlinks" <<<"$OUT"'
scrub "$R/i18n/evil-link"

echo "== dry run"
H3=$WORK/home3; mkdir -p "$H3"
OUT=$(HOME=$H3 "$R/install.sh" --dry-run 2>&1); RC=$?
check "install --dry-run creates nothing" eval '[ "$RC" = 0 ] && [ -z "$(find "$H3" -mindepth 1)" ] && grep -q "would copy" <<<"$OUT"'

echo "== two backups with the same timestamp"
export OMARCHY_PHONE_STAMP=20200101-000000
B1=$PLUGINS/.johnpipi.omarchy-phone.bak.20200101-000000
"$R/install.sh" >/dev/null 2>&1
echo "// marker-one" >> "$DST/BarWidget.qml"; "$R/install.sh" --force >/dev/null 2>&1
echo "// marker-two" >> "$DST/BarWidget.qml"; run "$R/install.sh" --force
check "first backup takes the plain name, second gets -2" \
  eval '[ -d "$B1" ] && [ -d "$B1-2" ] && grep -qx "// marker-one" "$B1/BarWidget.qml" && grep -qx "// marker-two" "$B1-2/BarWidget.qml" && ! grep -qx "// marker-two" "$B1/BarWidget.qml" && ! grep -qx "// marker-one" "$B1-2/BarWidget.qml"'
check "the backup path is printed" grep -q "backup .* -> $B1-2" <<<"$OUT"
check "no backup is nested inside another" \
  eval '[ -z "$(find "$PLUGINS"/.johnpipi.omarchy-phone.bak.* -mindepth 1 -maxdepth 1 -name "*johnpipi.omarchy-phone*")" ] && same'
unset OMARCHY_PHONE_STAMP

echo "== interrupted copy"
echo "// pending repo edit" >> "$R/PhonePanel.qml"
OMARCHY_PHONE_VALIDATE="sleep 2; true" "$R/sync-plugin.sh" >"$WORK/int.out" 2>&1 &
spid=$!
for _ in $(seq 50); do [ -n "$(find "$PLUGINS" -maxdepth 1 -name '.johnpipi.omarchy-phone.new.*')" ] && break; sleep 0.1; done
staged=$(find "$PLUGINS" -maxdepth 1 -name '.johnpipi.omarchy-phone.new.*' | wc -l)
kill -TERM $spid; wait $spid; irc=$?
OUT=$(cat "$WORK/int.out")
check "sync was interrupted while validating its staged copy (exit 143)" eval '[ "$staged" = 1 ] && [ "$irc" = 143 ]'
check "interrupted copy: no staging folder left" no_stage
check "interrupted copy: installed plugin intact (old version)" \
  eval '[ -d "$DST" ] && ! grep -q "pending repo edit" "$DST/PhonePanel.qml" && no_links && [ -f "$DST/manifest.json" ]'

echo "== stale staging folders"
mkdir -p "$PLUGINS/.johnpipi.omarchy-phone.new.12345" "$PLUGINS/.johnpipi.omarchy-phone.new.999" \
  "$PLUGINS/.johnpipi.omarchy-phone.new.abc" "$PLUGINS/.other.new.12345"
touch -d "2 hours ago" "$PLUGINS/.johnpipi.omarchy-phone.new.12345" "$PLUGINS/.johnpipi.omarchy-phone.new.abc" "$PLUGINS/.other.new.12345"
run "$R/sync-plugin.sh"
check "stale .<name>.new.<digits> older than an hour removed" \
  eval '[ "$RC" = 0 ] && [ ! -e "$PLUGINS/.johnpipi.omarchy-phone.new.12345" ] && grep -q "stale staging folder" <<<"$OUT" && same'
check "recent or non-matching staging-like names left alone" \
  eval '[ -d "$PLUGINS/.johnpipi.omarchy-phone.new.999" ] && [ -d "$PLUGINS/.johnpipi.omarchy-phone.new.abc" ] && [ -d "$PLUGINS/.other.new.12345" ]'
scrub "$PLUGINS/.johnpipi.omarchy-phone.new.999" "$PLUGINS/.johnpipi.omarchy-phone.new.abc" "$PLUGINS/.other.new.12345"

echo "== junk files"
mkdir -p "$DST/__pycache__"; : > "$DST/__pycache__/x.cpython-314.pyc"
: > "$DST/.BarWidget.qml.swp"; : > "$DST/notes~"; : > "$DST/.DS_Store"; : > "$DST/i18n/.en.json.swo"
run "$R/install.sh"
check "junk in the installed folder doesn't count as a difference (install: up to date)" \
  eval '[ "$RC" = 0 ] && grep -q "(up to date)" <<<"$OUT"'
run "$R/sync-plugin.sh"
check "junk in the installed folder: sync says identical" grep -q "already identical" <<<"$OUT"
mkdir -p "$R/__pycache__"; : > "$R/__pycache__/y.pyc"; : > "$R/stray.pyc"; : > "$R/.PhonePanel.qml.swp"
echo "// repo edit 3" >> "$R/PhonePanel.qml"
run "$R/sync-plugin.sh"
check "repo -> live copies the change but none of the repo's junk" \
  eval '[ "$RC" = 0 ] && grep -q "repo edit 3" "$DST/PhonePanel.qml" && [ ! -e "$DST/stray.pyc" ] && [ ! -e "$DST/.PhonePanel.qml.swp" ] && [ ! -e "$DST/__pycache__/y.pyc" ]'
check "the summary listed only the real change" eval '! grep -q "pyc\|swp" <<<"$OUT" && grep -q "changed:  PhonePanel.qml" <<<"$OUT"'
: > "$DST/.BarWidget.qml.swp"; : > "$DST/old~"; mkdir -p "$DST/__pycache__"; : > "$DST/__pycache__/z.pyc"
echo "// live edit 3" >> "$DST/BarWidget.qml"
run "$R/sync-plugin.sh" --from-live
check "live -> repo copies the change but none of the live junk" \
  eval '[ "$RC" = 0 ] && grep -q "live edit 3" "$R/BarWidget.qml" && [ ! -e "$R/.BarWidget.qml.swp" ] && [ ! -e "$R/old~" ] && [ ! -e "$R/__pycache__/z.pyc" ]'
if command -v git >/dev/null; then
  mkdir -p "$R/i18n/__pycache__"; : > "$R/i18n/__pycache__/left.pyc"
  echo " " >> "$DST/i18n/en.json"
  run "$R/sync-plugin.sh" --from-live
  # The replaced repo folder (junk and all) went into the backup; the
  # ignored-files list shows it, and the new copy has no junk. Junk beside the
  # plugin files is not part of any replaced entry and stays where it is.
  newest=$(basename "$(root_backup)")
  check "--from-live lists ignored files (the new backup), which holds the replaced folder's junk" \
    eval 'grep -q "^ignored by git among the plugin files" <<<"$OUT" && grep -qF "!! $newest/" <<<"$OUT" && [ ! -e "$R/i18n/__pycache__" ] && [ -f "$R/$newest/i18n/__pycache__/left.pyc" ]'
  check "junk at the top of the repo is left in place" eval '[ -f "$R/stray.pyc" ] && [ -f "$R/.PhonePanel.qml.swp" ] && [ -f "$R/__pycache__/y.pyc" ]'
fi
scrub "$R/stray.pyc" "$R/.PhonePanel.qml.swp" "$R/__pycache__"
"$R/sync-plugin.sh" >/dev/null 2>&1

echo "== file name with a space"
echo hi > "$DST/my notes.txt"
run "$R/install.sh"
check "a file name with spaces is listed whole in the summary" \
  eval '[ "$RC" = 1 ] && grep -q "only in installed: my notes.txt" <<<"$OUT"'
scrub "$DST/my notes.txt"

echo "== sync repo -> live"
run "$R/sync-plugin.sh"
check "sync when identical: exit 0, nothing to do" eval '[ "$RC" = 0 ] && grep -q "already identical" <<<"$OUT"'
nb=$(backups)
echo "// repo edit" >> "$R/PhonePanel.qml"
run "$R/sync-plugin.sh" --dry-run
check "sync --dry-run changes nothing" eval '[ "$RC" = 0 ] && ! same && [ "$(backups)" = "$nb" ]'
call_on
run "$R/sync-plugin.sh" --dry-run
check "sync --dry-run during a call: exit 0, says a real run would refuse, changes nothing" \
  eval '[ "$RC" = 0 ] && grep -q "a real run would refuse" <<<"$OUT" && ! same && [ "$(backups)" = "$nb" ]'
run "$R/sync-plugin.sh"
check "sync refused while a call is in progress (exit 1)" eval '[ "$RC" = 1 ] && grep -q "call is in progress" <<<"$OUT" && ! same'
run "$R/sync-plugin.sh" --force
check "sync --force runs during a call" eval '[ "$RC" = 0 ] && same'
call_off
check "sync backed up the previous live copy first" [ "$(backups)" = $((nb + 1)) ]
check "after sync: no symlinks, no staging" eval 'no_links && no_stage'
echo "not json" > "$WORK/status.json"
echo "// repo edit 2" >> "$R/PhonePanel.qml"
run "$R/sync-plugin.sh"
check "unreadable phone status: note, sync goes ahead" eval '[ "$RC" = 0 ] && grep -q "could not read phone status" <<<"$OUT" && same'
call_off

echo "== sync live -> repo (--from-live)"
echo "// live edit" >> "$DST/BarWidget.qml"
call_on
run "$R/sync-plugin.sh" --from-live
check "--from-live refused during a call" eval '[ "$RC" = 1 ] && ! same'
call_off
run "$R/sync-plugin.sh" --from-live
check "--from-live copies live into the repo" eval '[ "$RC" = 0 ] && same && grep -q "live edit" "$R/BarWidget.qml"'
newest=$(root_backup)
check "--from-live backed up the replaced file, and only that, in the repo root first" \
  eval '[ -n "$newest" ] && [ "$(ls -A "$newest")" = BarWidget.qml ] && ! grep -qx "// live edit" "$newest/BarWidget.qml"'
if command -v git >/dev/null; then
  check "--from-live prints git status --short of the plugin files (backup is git-ignored)" \
    eval 'gs=$(sed -n "/^git status --short/,/^\$/p" <<<"$OUT"); grep -q "^ M BarWidget.qml" <<<"$gs" && ! grep -q "bak" <<<"$gs"'
fi
scrub "$DST.tmp"; mv "$DST" "$DST.tmp"; ln -s "$R" "$DST"
run "$R/sync-plugin.sh" --from-live
check "--from-live refuses a symlinked live folder" eval '[ "$RC" = 1 ] && grep -q "is a symlink" <<<"$OUT"'
scrub "$DST"; mv "$DST.tmp" "$DST"

echo "== uninstall"
call_on
run "$R/uninstall.sh"
check "uninstall refused during a call: exit 1, nothing removed" \
  eval '[ "$RC" = 1 ] && grep -q "Nothing was removed" <<<"$OUT" && [ -d "$DST" ] && [ -L "$HOME/.local/bin/phone" ] && [ -L "$HOME/.config/systemd/user/phone-monitor.service" ]'
run "$R/uninstall.sh" --dry-run
check "uninstall --dry-run during a call: exit 0, reports it" eval '[ "$RC" = 0 ] && grep -q "a real run would refuse" <<<"$OUT" && [ -d "$DST" ]'
call_off
: > "$DST/.BarWidget.qml.swp"; mkdir -p "$DST/__pycache__"; : > "$DST/__pycache__/q.pyc"
nb=$(backups)
run "$R/uninstall.sh"
newest=$(ls -td "$PLUGINS"/.johnpipi.omarchy-phone.bak.* | head -1)
check "uninstall, plugin identical apart from junk: moved to a backup (not deleted) holding the junk" \
  eval '[ "$RC" = 0 ] && [ ! -e "$DST" ] && [ "$(backups)" = $((nb + 1)) ] && [ -f "$newest/.BarWidget.qml.swp" ] && [ -f "$newest/__pycache__/q.pyc" ] && grep -q "only in installed: .BarWidget.qml.swp" <<<"$OUT"'
check "uninstall removed the phone and unit links" \
  eval '[ ! -L "$HOME/.local/bin/phone" ] && [ ! -L "$HOME/.config/systemd/user/phone-monitor.service" ]'
check "uninstall leaves the backups alone" eval '[ "$(backups)" -ge 1 ]'
"$R/install.sh" >/dev/null 2>&1
echo "// local change" >> "$DST/PhonePanel.qml"
nb=$(backups)
run "$R/uninstall.sh"
check "uninstall with modified plugin: kept, says so" eval '[ "$RC" = 0 ] && [ -d "$DST" ] && grep -q "kept .*differs from the repo copy" <<<"$OUT" && grep -q "changed:  PhonePanel.qml" <<<"$OUT"'
run "$R/uninstall.sh" --force
check "uninstall --force: modified plugin moved to a backup" \
  eval '[ "$RC" = 0 ] && [ ! -e "$DST" ] && [ "$(backups)" = $((nb + 1)) ] && ls "$PLUGINS"/.johnpipi.omarchy-phone.bak.*/PhonePanel.qml >/dev/null'
mkdir -p "$HOME/.local/bin"; ln -sf /usr/bin/true "$HOME/.local/bin/phone"; ln -s "$R/$OLD_LAYOUT" "$DST"
run "$R/uninstall.sh"
check "uninstall: foreign phone symlink kept, old-style plugin symlink removed" \
  eval '[ -L "$HOME/.local/bin/phone" ] && [ ! -L "$DST" ] && [ -f "$R/manifest.json" ]'

echo "== HOME with a space"
H4="$WORK/home with space"; mkdir -p "$H4"
D4="$H4/.config/omarchy/plugins/johnpipi.omarchy-phone"
OUT=$(HOME=$H4 "$R/install.sh" 2>&1); RC=$?
check "install into a HOME with a space" eval '[ "$RC" = 0 ] && [ -d "$D4" ] && [ -z "$(find "$D4" -type l)" ] && payload_is "$R" "$D4"'
echo "// spaced" >> "$D4/BarWidget.qml"
OUT=$(HOME=$H4 "$R/install.sh" 2>&1); RC=$?
check "differing plugin under a spaced HOME: refused with a clean summary" eval '[ "$RC" = 1 ] && grep -q "changed:  BarWidget.qml" <<<"$OUT"'
OUT=$(HOME=$H4 "$R/sync-plugin.sh" 2>&1); RC=$?
check "sync under a spaced HOME" eval '[ "$RC" = 0 ] && payload_is "$R" "$D4" && ls -d "$H4"/.config/omarchy/plugins/.johnpipi.omarchy-phone.bak.* >/dev/null'
OUT=$(HOME=$H4 "$R/uninstall.sh" 2>&1); RC=$?
check "uninstall under a spaced HOME" eval '[ "$RC" = 0 ] && [ ! -e "$D4" ] && [ ! -L "$H4/.local/bin/phone" ]'

echo "== repo path with a space"
RS="$WORK/repo with space"; cp -a "$R" "$RS"
H5="$WORK/home5 with space"; mkdir -p "$H5"
D5="$H5/.config/omarchy/plugins/johnpipi.omarchy-phone"
mkdir -p "$WORK/stub dir"; cp "$WORK/status-stub" "$WORK/stub dir/status stub"
OUT=$(HOME=$H5 "$RS/install.sh" 2>&1); RC=$?
check "install from a repo whose path has a space (default validator argv)" \
  eval '[ "$RC" = 0 ] && [ "$(readlink -f "$H5/.local/bin/phone")" = "$RS/bin/phone" ] && payload_is "$RS" "$D5"'
echo "// rs edit" >> "$RS/PhonePanel.qml"
call_on
OUT=$(HOME=$H5 OMARCHY_PHONE_STATUS="'$WORK/stub dir/status stub'" "$RS/sync-plugin.sh" 2>&1); RC=$?
check "status override with a quoted path containing spaces still detects the call" \
  eval '[ "$RC" = 1 ] && grep -q "call is in progress" <<<"$OUT"'
call_off
if command -v dbus-run-session >/dev/null; then
  # The default status command, <repo>/bin/phone status --json, on a private
  # bus where no telephony service exists: it must run (no "could not run").
  OUT=$(HOME=$H5 env -u OMARCHY_PHONE_STATUS PHONE_BUS_NAME=org.example.NoSuchService \
        dbus-run-session -- "$RS/sync-plugin.sh" 2>&1); RC=$?
  check "default status command runs from a repo path with a space" \
    eval '[ "$RC" = 0 ] && ! grep -q "could not" <<<"$OUT" && grep -q "rs edit" "$D5/PhonePanel.qml"'
fi
OUT=$(HOME=$H5 "$RS/uninstall.sh" 2>&1); RC=$?
check "uninstall from a repo path with a space" eval '[ "$RC" = 0 ] && [ ! -e "$D5" ] && [ ! -L "$H5/.local/bin/phone" ]'

# ---------------------------------------------------------------------------
# Second-review fixes, in a fresh HOME.
export HOME=$WORK/home6; mkdir -p "$HOME"
PLUGINS=$HOME/.config/omarchy/plugins; DST=$PLUGINS/johnpipi.omarchy-phone
"$R/sync-plugin.sh" >/dev/null 2>&1 || true   # (no-op: nothing installed yet)

echo "== uninstall never deletes unproven files (reviewer's reproduction)"
"$R/install.sh" >/dev/null 2>&1
: > "$DST/.PhonePanel.qml.swp"; echo old > "$DST/PhonePanel.qml~"
mkdir -p "$DST/drafts~" "$DST/.cfg.bak.1" "$DST/emptydir"
echo "Item {}" > "$DST/drafts~/NewFeature.qml"; echo x > "$DST/.cfg.bak.1/x"
REPRO=(".PhonePanel.qml.swp" "PhonePanel.qml~" "drafts~/NewFeature.qml" ".cfg.bak.1/x" "emptydir")
all_in() { local d=$1 p; for p in "${REPRO[@]}"; do [ -e "$d/$p" ] || return 1; done; }
run "$R/uninstall.sh"
check "repro: folders named like junk and an empty folder count -> plugin kept untouched" \
  eval '[ "$RC" = 0 ] && all_in "$DST" && grep -q "kept .*differs" <<<"$OUT" && grep -q "only in installed: drafts~/" <<<"$OUT" && grep -q "only in installed: emptydir/" <<<"$OUT"'
nb=$(backups)
run "$R/uninstall.sh" --force
newest=$(ls -td "$PLUGINS"/.johnpipi.omarchy-phone.bak.* 2>/dev/null | head -1)
check "repro with --force: moved to a backup holding every one of those files" \
  eval '[ "$RC" = 0 ] && [ ! -e "$DST" ] && [ "$(backups)" = $((nb + 1)) ] && all_in "$newest"'

"$R/install.sh" >/dev/null 2>&1
: > "$DST/.PhonePanel.qml.swp"; echo old > "$DST/PhonePanel.qml~"
nb=$(backups)
run "$R/uninstall.sh"
newest=$(ls -td "$PLUGINS"/.johnpipi.omarchy-phone.bak.* | head -1)
check "only junk FILES differ: moved to a backup (with them), extras listed, nothing deleted" \
  eval '[ "$RC" = 0 ] && [ ! -e "$DST" ] && [ "$(backups)" = $((nb + 1)) ] && [ -f "$newest/.PhonePanel.qml.swp" ] && [ "$(cat "$newest/PhonePanel.qml~")" = old ] && grep -q "only in installed: PhonePanel.qml~" <<<"$OUT"'

"$R/install.sh" >/dev/null 2>&1
nb=$(backups)
run "$R/uninstall.sh"
check "strictly identical folder: removed outright, no backup" \
  eval '[ "$RC" = 0 ] && [ ! -e "$DST" ] && [ "$(backups)" = "$nb" ] && grep -q "exactly identical" <<<"$OUT"'
LOCK=$PLUGINS/.johnpipi.omarchy-phone.lock
check "uninstall that removed the folder leaves no lock file behind" eval '[ ! -e "$LOCK" ]'
"$R/install.sh" >/dev/null 2>&1
check "install after that works and takes a fresh lock file" eval '[ -f "$DST/manifest.json" ] && [ -e "$LOCK" ]'
echo "// edited in place" >> "$DST/PhonePanel.qml"
run "$R/uninstall.sh"
check "uninstall that keeps the folder keeps its lock file" eval '[ "$RC" = 0 ] && [ -d "$DST" ] && [ -e "$LOCK" ]'
run "$R/uninstall.sh" --force
check "uninstall --force that moves the folder aside removes the lock file" eval '[ "$RC" = 0 ] && [ ! -e "$DST" ] && [ ! -e "$LOCK" ]'

echo "== replacing always keeps junk in a backup"
"$R/install.sh" >/dev/null 2>&1
: > "$DST/.BarWidget.qml.swp"; echo "// r1" >> "$R/PhonePanel.qml"
run "$R/sync-plugin.sh"
newest=$(ls -td "$PLUGINS"/.johnpipi.omarchy-phone.bak.* | head -1)
check "sync replacing a folder with junk: the junk survives in the backup" \
  eval '[ "$RC" = 0 ] && [ -f "$newest/.BarWidget.qml.swp" ] && [ ! -e "$DST/.BarWidget.qml.swp" ] && same'
: > "$DST/notes~"; echo "// r2" >> "$DST/BarWidget.qml"
run "$R/install.sh" --force
newest=$(ls -td "$PLUGINS"/.johnpipi.omarchy-phone.bak.* | head -1)
check "install --force replacing a folder with junk: the junk survives in the backup" \
  eval '[ "$RC" = 0 ] && [ -f "$newest/notes~" ] && same'
mkdir -p "$DST/emptydir"
run "$R/install.sh"
check "an extra empty folder counts as a difference for install" \
  eval '[ "$RC" = 1 ] && grep -q "only in installed: emptydir/" <<<"$OUT"'
scrub "$DST/emptydir"

echo "== unreadable subfolder"
mkdir -p "$DST/locked"; echo secret > "$DST/locked/file.txt"; chmod 000 "$DST/locked"
if [ -r "$DST/locked" ]; then
  echo "SKIP: running as a user that can read mode-000 folders"
else
  run "$R/uninstall.sh"
  chmod 755 "$DST/locked"
  check "unreadable subfolder: uninstall keeps the folder untouched and says why" \
    eval '[ "$RC" = 0 ] && [ "$(cat "$DST/locked/file.txt")" = secret ] && [ -f "$DST/manifest.json" ] && [ -f "$DST/BarWidget.qml" ] && grep -q "error: cannot read .*locked" <<<"$OUT" && grep -q "kept " <<<"$OUT"'
  chmod 000 "$DST/locked"
  echo '{}' > "$WORK/cmp-a.json"
  python3 -I "$R/lib/plugin_tool.py" compare lenient "$WORK/ref" "$DST" >/dev/null 2>&1; c1=$?
  python3 -I "$R/lib/plugin_tool.py" compare strict "$WORK/ref" "$DST" >/dev/null 2>&1; c2=$?
  chmod 755 "$DST/locked"
  check "the tool reports an unreadable folder as an error (exit 2), never as identical" eval '[ "$c1" = 2 ] && [ "$c2" = 2 ]'
fi
chmod -R u+rwx "$DST/locked" 2>/dev/null; scrub "$DST/locked"
"$R/install.sh" >/dev/null 2>&1; "$R/sync-plugin.sh" >/dev/null 2>&1

echo "== staging age and the lock"
echo "// r3" >> "$R/PhonePanel.qml"
touch -d "3 days ago" "$R"
OMARCHY_PHONE_VALIDATE="sleep 3; true" "$R/sync-plugin.sh" >"$WORK/lockA.out" 2>&1 &
apid=$!
for _ in $(seq 50); do [ -n "$(find "$PLUGINS" -maxdepth 1 -name '.johnpipi.omarchy-phone.new.*')" ] && break; sleep 0.1; done
stage=$(find "$PLUGINS" -maxdepth 1 -name '.johnpipi.omarchy-phone.new.*' | head -1)
check "a fresh staging folder looks fresh even when the source tree is old" \
  eval '[ -n "$stage" ] && [ -n "$(find "$stage" -maxdepth 0 -mmin -60)" ]'
run "$R/sync-plugin.sh"
check "a concurrent second run fails at once, naming the lock" \
  eval '[ "$RC" = 1 ] && grep -q "another install/sync/uninstall is working on" <<<"$OUT" && [ -d "$stage" ]'
run "$R/uninstall.sh"
check "a concurrent uninstall also stops at the lock, removing nothing" \
  eval '[ "$RC" = 1 ] && grep -q "Nothing was removed" <<<"$OUT" && [ -L "$HOME/.local/bin/phone" ] && [ -d "$DST" ]'
wait $apid; arc=$?
check "the first run finishes normally" eval '[ "$arc" = 0 ] && same && no_stage'
mkdir -p "$PLUGINS/.johnpipi.omarchy-phone.new.4242"; touch -d "2 hours ago" "$PLUGINS/.johnpipi.omarchy-phone.new.4242"
echo "// r4" >> "$R/PhonePanel.qml"
run "$R/sync-plugin.sh" --dry-run
check "--dry-run says it WOULD remove a stale staging folder, and doesn't" \
  eval '[ "$RC" = 0 ] && grep -q "would remove stale staging folder" <<<"$OUT" && [ -d "$PLUGINS/.johnpipi.omarchy-phone.new.4242" ]'
scrub "$PLUGINS/.johnpipi.omarchy-phone.new.4242"
"$R/sync-plugin.sh" >/dev/null 2>&1

echo "== interrupted between the two renames"
REAL_MV=$(command -v mv)
mkdir -p "$WORK/fakemv"
cat > "$WORK/fakemv/mv" <<EOF
#!/bin/bash
# Test stand-in: pause before moving a staged copy into place.
for a in "\$@"; do
  case \$a in */.johnpipi.omarchy-phone.new.*) : > "\$MV_MARK"; sleep 5 ;; esac
done
exec "$REAL_MV" "\$@"
EOF
chmod +x "$WORK/fakemv/mv"
for sig in INT TERM HUP; do
  echo "// pending $sig" >> "$R/PhonePanel.qml"
  scrub "$WORK/before"; cp -a "$DST" "$WORK/before"
  nb=$(backups); scrub "$WORK/mv.mark"
  # A new process group with default signal handling (a background job would
  # otherwise ignore SIGINT); the fake mv is on PATH for this run only.
  PATH="$WORK/fakemv:$PATH" MV_MARK="$WORK/mv.mark" python3 -c 'import os, signal, sys
for s in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM): signal.signal(s, signal.SIG_DFL)
os.setpgrp(); os.execvp(sys.argv[1], sys.argv[1:])' "$R/sync-plugin.sh" >"$WORK/swap.out" 2>&1 &
spid=$!
  for _ in $(seq 100); do [ -e "$WORK/mv.mark" ] && break; sleep 0.1; done
  mid=0; [ -e "$WORK/mv.mark" ] && [ ! -e "$DST" ] && mid=1
  kill -"$sig" -- -"$spid"; wait "$spid"; src=$?
  OUT=$(cat "$WORK/swap.out")
  want=$(( $(kill -l "$sig") + 128 ))
  check "SIG$sig mid-swap: old folder restored intact, said so, no backup or staging left" \
    eval '[ "$mid" = 1 ] && [ "$src" = "$want" ] && grep -q "restored .*(interrupted)" <<<"$OUT" && diff -r "$WORK/before" "$DST" >/dev/null && [ "$(backups)" = "$nb" ] && no_stage'
done
"$R/sync-plugin.sh" >/dev/null 2>&1

echo "== --from-live and tracked junk-named files"
if command -v git >/dev/null; then
  echo keep > "$R/i18n/keep~"; echo keep > "$R/top~"
  git -C "$R" add -f "i18n/keep~" "top~" && git -C "$R" -c user.name=test -c user.email=test@example.invalid commit -qm "tracked junk name"
  echo "// live t" >> "$DST/BarWidget.qml"
  run "$R/sync-plugin.sh" --from-live
  check "--from-live refuses when git tracks a junk-named file, naming it" \
    eval '[ "$RC" = 1 ] && grep -qx " *i18n/keep~" <<<"$OUT" && ! grep -q "top~" <<<"$OUT" && [ -f "$R/i18n/keep~" ] && ! grep -q "live t" "$R/BarWidget.qml"'
  git -C "$R" rm -q -f "i18n/keep~" && git -C "$R" -c user.name=test -c user.email=test@example.invalid commit -qm "drop it"
  run "$R/sync-plugin.sh" --from-live
  check "after untracking it, --from-live works; a tracked junk name outside the plugin is no obstacle" eval '[ "$RC" = 0 ] && grep -q "live t" "$R/BarWidget.qml" && [ -f "$R/top~" ]'
  git -C "$R" rm -q -f "top~"
fi

echo "== uninstall call check covers the phone link too"
echo "// differs" >> "$DST/BarWidget.qml"     # plugin will be kept; only the link would go
call_on
run "$R/uninstall.sh"
check "call in progress, only the phone link would go: nothing removed" \
  eval '[ "$RC" = 1 ] && grep -q "Nothing was removed" <<<"$OUT" && [ -L "$HOME/.local/bin/phone" ] && [ -L "$HOME/.config/systemd/user/phone-monitor.service" ]'
call_off

# ---------------------------------------------------------------------------
# The plugin at the repository root: what --from-live may touch, and checkouts.
new_home() {
  export HOME=$WORK/$1; mkdir -p "$HOME"
  PLUGINS=$HOME/.config/omarchy/plugins; DST=$PLUGINS/johnpipi.omarchy-phone
}
commit() { git -C "$1" add -A && git -C "$1" -c user.name=test -c user.email=test@example.invalid commit -qm "$2"; }

echo "== an install made from the old layout"
new_home home7
mkdir -p "$DST"; (cd "$R" && cp -a -- "${PAYLOAD[@]}" "$DST/")     # the same five entries
run "$R/install.sh"
check "old-layout install is up to date without --force" eval '[ "$RC" = 0 ] && grep -q "(up to date)" <<<"$OUT" && [ "$(backups)" = 0 ]'
run "$R/sync-plugin.sh"
check "old-layout install: sync says identical" eval '[ "$RC" = 0 ] && grep -q "already identical" <<<"$OUT"'
run "$R/uninstall.sh"
check "old-layout install: uninstall treats it as identical" eval '[ "$RC" = 0 ] && [ ! -e "$DST" ] && [ "$(backups)" = 0 ] && grep -q "exactly identical" <<<"$OUT"'

echo "== --from-live in the repo root"
if command -v git >/dev/null; then commit "$R" "so far"; fi
"$R/install.sh" >/dev/null 2>&1
echo "// live root edit" >> "$DST/BarWidget.qml"; echo '{"x": 1}' > "$DST/i18n/de.json"
scrub "$DST/PhoneModel.js"
cp -a "$R/PhoneModel.js" "$WORK/model.before"
# `git status` may rewrite the index's cached timestamps; settle that first.
git -C "$R" status >/dev/null 2>&1
rest_of "$R" > "$WORK/rest.before"; ls -A "$R" > "$WORK/ls.before"
run "$R/sync-plugin.sh" --from-live --dry-run
ls -A "$R" > "$WORK/ls.after"
check "--from-live --dry-run names each change and makes none" \
  eval '[ "$RC" = 0 ] && grep -q "would remove .*/PhoneModel.js" <<<"$OUT" && grep -q "would replace .*/i18n" <<<"$OUT" && cmp -s "$WORK/ls.before" "$WORK/ls.after" && ! grep -q "live root edit" "$R/BarWidget.qml"'
run "$R/sync-plugin.sh" --from-live
newest=$(root_backup)
check "--from-live replaces and removes plugin entries" \
  eval '[ "$RC" = 0 ] && cmp -s "$DST/BarWidget.qml" "$R/BarWidget.qml" && diff -r "$DST/i18n" "$R/i18n" && [ ! -e "$R/PhoneModel.js" ] && no_stage'
check "the backup holds exactly what was replaced or removed" \
  eval '[ "$(ls -A "$newest" | LC_ALL=C sort | tr "\n" " ")" = "BarWidget.qml PhoneModel.js i18n " ] && cmp -s "$newest/PhoneModel.js" "$WORK/model.before" && ! grep -q "live root edit" "$newest/BarWidget.qml"'
if command -v git >/dev/null; then
  check "the status report shows the removed and the new file" eval 'grep -q "^ D PhoneModel.js" <<<"$OUT" && grep -q "^?? i18n/de.json" <<<"$OUT"'
fi
rest_of "$R" > "$WORK/rest.after"
check "--from-live left .git, bin/, lib/, tests/, README.md and the scripts byte-identical" \
  eval '[ "$(wc -l < "$WORK/rest.before")" -gt 50 ] && { [ ! -d "$R/.git" ] || grep -q "./.git/HEAD" "$WORK/rest.before"; } && grep -q "./bin/phone" "$WORK/rest.before" && OUT=$(diff <(grep -v " ./.git/index$" "$WORK/rest.before") <(grep -v " ./.git/index$" "$WORK/rest.after"))'
cp -a "$WORK/model.before" "$DST/PhoneModel.js"; scrub "$DST/i18n/de.json"
run "$R/sync-plugin.sh" --from-live --dry-run
check "--from-live --dry-run names an entry the repo lacks" eval '[ "$RC" = 0 ] && grep -q "would add .*/PhoneModel.js" <<<"$OUT" && [ ! -e "$R/PhoneModel.js" ]'
run "$R/sync-plugin.sh" --from-live
check "--from-live adds a plugin entry the repo lacks" eval '[ "$RC" = 0 ] && same'

echo "== --from-live refuses top-level names that are not in PAYLOAD"
for name in New.qml notes README.md LICENSE bin .git .gitignore .idea; do
  echo "// collide" >> "$DST/BarWidget.qml"
  case $name in *.qml|*.md|LICENSE|.gitignore) echo clobber > "$DST/$name" ;; *) mkdir "$DST/$name"; echo clobber > "$DST/$name/f" ;; esac
  rest_of "$R" > "$WORK/rest.before"
  run "$R/sync-plugin.sh" --from-live --force
  rest_of "$R" > "$WORK/rest.after"
  # A .git entry makes it a checkout, which has a message of its own.
  want="^ *$(sed 's/\./\\./g' <<<"$name")\$"; [ "$name" != .git ] || want="is a git checkout"
  hint="add its name to PAYLOAD"; [ "$name" != .git ] || hint="use git"
  check "live folder containing $name: refused even with --force, nothing written" \
    eval '[ "$RC" = 1 ] && grep -q "$want" <<<"$OUT" && grep -q "$hint" <<<"$OUT" && cmp -s "$WORK/rest.before" "$WORK/rest.after" && ! grep -q "// collide" "$R/BarWidget.qml"'
  scrub "$DST/$name"; "$R/sync-plugin.sh" --force >/dev/null 2>&1
done

echo "== other things in the clone are ignored"
echo "(c)" > "$R/LICENSE"
if command -v git >/dev/null; then commit "$R" "add a licence"; fi
mkdir -p "$R/work-notes" "$R/venv/bin" "$R/.venv/bin"; echo todo > "$R/work-notes/todo.txt"
ln -s /usr/bin/python3 "$R/venv/bin/python"; ln -s /usr/bin/python3 "$R/.venv/bin/python"
git -C "$R" status >/dev/null 2>&1
rest_of "$R" | grep -v " ./.git/index$" > "$WORK/rest.before"; ls -A "$R" | grep -v '^\.johnpipi' > "$WORK/ls.before"
others_intact() {
  rest_of "$R" | grep -v " ./.git/index$" > "$WORK/rest.after"; ls -A "$R" | grep -v '^\.johnpipi' > "$WORK/ls.after"
  cmp -s "$WORK/rest.before" "$WORK/rest.after" && cmp -s "$WORK/ls.before" "$WORK/ls.after" \
    && [ -L "$R/venv/bin/python" ] && [ -L "$R/.venv/bin/python" ]
}
run "$R/install.sh"
check "LICENSE, notes and virtualenvs in the clone: install still up to date" eval '[ "$RC" = 0 ] && grep -q "(up to date)" <<<"$OUT" && others_intact'
for a in "" --from-live; do
  # shellcheck disable=SC2086
  run "$R/sync-plugin.sh" $a
  check "the same: sync-plugin.sh $a says identical" eval '[ "$RC" = 0 ] && grep -q "already identical" <<<"$OUT" && others_intact'
done
echo "// clutter 1" >> "$R/BarWidget.qml"
run "$R/sync-plugin.sh"
check "the same: repo -> live copies the edit and only the plugin" eval '[ "$RC" = 0 ] && same && others_intact'
echo "// clutter 2" >> "$DST/BarWidget.qml"
run "$R/sync-plugin.sh" --from-live
check "the same: live -> repo succeeds (exit 0, status report) and touches nothing else" \
  eval '[ "$RC" = 0 ] && same && others_intact && grep -q "^git status --short" <<<"$OUT" && [ "$(ls -A "$(root_backup)")" = BarWidget.qml ]'
run "$R/uninstall.sh"
check "the same: uninstall finds the copy exactly identical" eval '[ "$RC" = 0 ] && [ ! -e "$DST" ] && grep -q "exactly identical" <<<"$OUT" && others_intact'
run "$R/install.sh"
check "the same: a fresh install copies only the plugin" eval '[ "$RC" = 0 ] && same && others_intact'
scrub "$R/work-notes" "$R/venv" "$R/.venv"

echo "== --from-live interrupted part-way"
# Changes land in name order: BarWidget.qml, PhoneModel.js (added: the repo
# lacks it here), PhonePanel.qml, i18n.
cat > "$WORK/fakemv/mv" <<EOF
#!/bin/bash
# Test stand-in for mv -T -- FROM TO. Once, when the staged PhonePanel.qml is to
# be moved in: pause, or fail with MV_FAIL. With MV_HOLD also wait, in the
# putting-back that follows, until \$MV_HOLD.go exists.
case \$3 in
  */.johnpipi.omarchy-phone.new.*/PhonePanel.qml)
    [ -e "\$MV_MARK" ] || { : > "\$MV_MARK"; [ -z "\${MV_FAIL:-}" ] || exit 1; exec sleep 5; } ;;
  */.johnpipi.omarchy-phone.bak.*/BarWidget.qml)
    if [ -n "\${MV_HOLD:-}" ]; then
      : > "\$MV_HOLD"
      for _ in {1..100}; do [ -e "\$MV_HOLD.go" ] && break; sleep 0.1; done
    fi ;;
esac
exec "$REAL_MV" "\$@"
EOF
# In a new process group with default signal handling, like the one above.
start_from_live() {
  PATH="$WORK/fakemv:$PATH" MV_MARK="$WORK/mv.mark" python3 -c 'import os, signal, sys
for s in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM): signal.signal(s, signal.SIG_DFL)
os.setpgrp(); os.execvp(sys.argv[1], sys.argv[1:])' "$R/sync-plugin.sh" --from-live >"$WORK/swap.out" 2>&1 &
  spid=$!
}
wait_for() { local _; for _ in $(seq 100); do [ -e "$1" ] && return 0; sleep 0.1; done; return 1; }
for f in BarWidget.qml PhonePanel.qml; do echo "// part-way" >> "$DST/$f"; done
echo " " >> "$DST/i18n/en.json"; scrub "$R/PhoneModel.js"
snap() { local f; scrub "$1"; mkdir "$1"; for f in "${PAYLOAD[@]}"; do [ ! -e "$R/$f" ] || cp -a -- "$R/$f" "$1/"; done; }
snap "$WORK/before"
ls -A "$R" | grep -v '\.lock$' > "$WORK/ls.before"
root_restored() {
  snap "$WORK/now"; ls -A "$R" | grep -v '\.lock$' > "$WORK/ls.after"
  cmp -s "$WORK/ls.before" "$WORK/ls.after" && diff -r "$WORK/before" "$WORK/now" >/dev/null
}
for sig in INT TERM HUP; do
  scrub "$WORK/mv.mark"
  start_from_live; wait_for "$WORK/mv.mark"
  mid=0; [ ! -e "$R/PhonePanel.qml" ] && grep -q "part-way" "$R/BarWidget.qml" && [ -e "$R/PhoneModel.js" ] && mid=1
  # The whole group: the paused mv dies too, so its move never happens.
  kill -"$sig" -- -"$spid"; wait "$spid"; src=$?
  OUT=$(cat "$WORK/swap.out"); want=$(( $(kill -l "$sig") + 128 ))
  check "SIG$sig part-way: every plugin entry put back, added file gone, no backup or staging left" \
    eval '[ "$mid" = 1 ] && [ "$src" = "$want" ] && grep -q "^restored the plugin files" <<<"$OUT" && root_restored'
done
scrub "$WORK/mv.mark"
OUT=$(PATH="$WORK/fakemv:$PATH" MV_MARK="$WORK/mv.mark" MV_FAIL=1 "$R/sync-plugin.sh" --from-live 2>&1); RC=$?
check "a failing move part-way: exit 1, everything put back" \
  eval '[ "$RC" = 1 ] && grep -q "could not replace .*/PhonePanel.qml" <<<"$OUT" && root_restored'
for sig in INT TERM HUP; do
  scrub "$WORK/mv.mark" "$WORK/hold" "$WORK/hold.go"
  MV_FAIL=1 MV_HOLD="$WORK/hold" start_from_live
  held=0; wait_for "$WORK/hold" && [ ! -e "$R/BarWidget.qml" ] && held=1
  # Delivered while the putting-back is under way; only then may it go on.
  kill -"$sig" -- -"$spid"; : > "$WORK/hold.go"; wait "$spid"; src=$?
  OUT=$(cat "$WORK/swap.out")
  check "SIG$sig while a failed move is being undone: the undoing still completes and says so" \
    eval '[ "$held" = 1 ] && [ "$src" = 1 ] && grep -q "^restored the plugin files" <<<"$OUT" && root_restored'
done
OUT=$(OMARCHY_PHONE_VALIDATE=false "$R/sync-plugin.sh" --from-live 2>&1); RC=$?
check "--from-live with a failing validator: exit 1, repo unchanged" eval '[ "$RC" = 1 ] && grep -q "INVALID" <<<"$OUT" && root_restored'
cp -a "$WORK/model.before" "$R/PhoneModel.js"
mkdir "$WORK/tmp"
OUT=$(TMPDIR=$WORK/tmp "$R/sync-plugin.sh" 2>&1); RC=$?
check "no temporary folder left in TMPDIR" eval '[ "$RC" = 0 ] && [ -z "$(ls -A "$WORK/tmp")" ]'
echo "// tmp" >> "$DST/BarWidget.qml"
OUT=$(TMPDIR=$WORK/tmp "$R/sync-plugin.sh" --from-live 2>&1); RC=$?
check "nor by --from-live" eval '[ "$RC" = 0 ] && [ -z "$(ls -A "$WORK/tmp")" ]'

if command -v git >/dev/null; then
  git -C "$R" diff --quiet || commit "$R" "after from-live"
  echo "== the installed folder is a git checkout (copy mode, from another clone)"
  new_home home8
  mkdir -p "$PLUGINS"; git clone -q "$R" "$DST"
  "$DST/install.sh" >/dev/null 2>&1
  PHONE=$HOME/.local/bin/phone; UNIT=$HOME/.config/systemd/user/phone-monitor.service
  # links_into DIR: both links resolve to existing files in DIR.
  links_into() {
    [ -e "$PHONE" ] && [ -e "$UNIT" ] && [ "$(readlink -f "$PHONE")" = "$1/bin/phone" ] \
      && [ "$(readlink -f "$UNIT")" = "$1/systemd/phone-monitor.service" ]
  }
  for s in install.sh sync-plugin.sh "sync-plugin.sh --force" "sync-plugin.sh --from-live" "sync-plugin.sh --from-live --force"; do
    # shellcheck disable=SC2086
    run "$R"/$s
    check "$s refuses a checkout, points at omarchy plugin update, links still work" \
      eval '[ "$RC" = 1 ] && grep -q "is a git checkout" <<<"$OUT" && grep -q "omarchy plugin update johnpipi.omarchy-phone" <<<"$OUT" && [ -d "$DST/.git" ] && links_into "$DST" && [ "$(backups)" = 0 ]'
  done
  run "$R/sync-plugin.sh" --force
  check "sync --force names ./install.sh --force as the way" grep -q "\./install.sh --force" <<<"$OUT"
  run "$R/uninstall.sh"
  check "uninstall from another clone leaves the checkout and its links alone without --force" \
    eval '[ "$RC" = 0 ] && [ -d "$DST/.git" ] && grep -q "kept .*a git checkout" <<<"$OUT" && links_into "$DST"'
  run "$R/uninstall.sh" --force --dry-run
  check "uninstall --force --dry-run says both links would go, changes nothing" \
    eval '[ "$RC" = 0 ] && [ "$(grep -c "^removed .*pointed into " <<<"$OUT")" = 2 ] && [ -d "$DST/.git" ] && links_into "$DST" && [ "$(backups)" = 0 ]'
  # Pretend this is the real home with the service enabled.
  mkdir -p "$WORK/fakesys"
  printf '#!/bin/sh\necho "u:x:1:1::%s:/bin/sh"\n' "$HOME" > "$WORK/fakesys/getent"
  printf '#!/bin/sh\n[ "$2" = is-enabled ]\n' > "$WORK/fakesys/systemctl"
  chmod +x "$WORK/fakesys/getent" "$WORK/fakesys/systemctl"
  OUT=$(PATH="$WORK/fakesys:$PATH" "$R/uninstall.sh" --force 2>&1); RC=$?
  check "uninstall --force while the service is enabled from the checkout: refused, nothing removed" \
    eval '[ "$RC" = 1 ] && grep -q "still enabled" <<<"$OUT" && grep -q "Nothing was removed" <<<"$OUT" && [ -d "$DST/.git" ] && links_into "$DST"'
  OUT=$(PATH="$WORK/fakesys:$PATH" "$R/uninstall.sh" --force --dry-run 2>&1); RC=$?
  check "the same with --dry-run: says a real run would refuse, exit 0, changes nothing" \
    eval '[ "$RC" = 0 ] && grep -q "a real run would refuse" <<<"$OUT" && [ -d "$DST/.git" ] && links_into "$DST" && [ "$(backups)" = 0 ]'
  run "$R/uninstall.sh" --force
  check "uninstall --force moves the checkout to a backup and removes the links into it, saying so" \
    eval '[ "$RC" = 0 ] && [ ! -e "$DST" ] && [ "$(backups)" = 1 ] && [ ! -L "$PHONE" ] && [ ! -L "$UNIT" ] && [ "$(grep -c "^removed .*pointed into " <<<"$OUT")" = 2 ]'
  git clone -q "$R" "$DST"; "$DST/install.sh" >/dev/null 2>&1
  run "$R/install.sh" --force
  check "install --force backs the checkout up whole, installs a copy, repoints both links" \
    eval '[ "$RC" = 0 ] && same && [ "$(backups)" = 2 ] && [ -d "$(ls -td "$PLUGINS/$NAME".bak.* | head -1)/.git" ] && links_into "$R"'

  echo "== the installed folder is a full copy without .git, with its own install.sh run"
  new_home home11
  PHONE=$HOME/.local/bin/phone; UNIT=$HOME/.config/systemd/user/phone-monitor.service
  full_copy() {     # as from an unpacked tarball
    scrub "$DST"; mkdir -p "$DST"; git -C "$R" archive HEAD | tar -xf - -C "$DST"
    echo "// theirs" >> "$DST/BarWidget.qml"; "$DST/install.sh" >/dev/null 2>&1
  }
  untouched() { links_into "$DST" && [ "$(backups)" = 0 ] && grep -q "^// theirs" "$DST/BarWidget.qml" && ! grep -q "^// theirs" "$R/BarWidget.qml"; }
  full_copy
  check "(set-up: both links lead into the full copy)" eval 'untouched && [ ! -e "$DST/.git" ]'
  for s in sync-plugin.sh "sync-plugin.sh --force" "sync-plugin.sh --from-live" "sync-plugin.sh --from-live --force" install.sh; do
    # shellcheck disable=SC2086
    run "$R"/$s
    check "full copy: $s refuses because of the links, which still work" \
      eval '[ "$RC" = 1 ] && grep -q "^refused .*linked into" <<<"$OUT" && ! grep -q "git checkout" <<<"$OUT" && untouched'
  done
  for keep in "$PHONE" "$UNIT"; do        # one link is reason enough
    gone=$PHONE; [ "$keep" != "$PHONE" ] || gone=$UNIT
    scrub "$gone"
    run "$R/sync-plugin.sh" --force
    check "full copy, only ${keep##*/} linked into it: still refused, link works" \
      eval '[ "$RC" = 1 ] && [ "$(readlink -f "$keep")" != "$keep" ] && [ -e "$keep" ] && [ "$(backups)" = 0 ]'
    "$DST/install.sh" >/dev/null 2>&1
  done
  run "$R/uninstall.sh"
  check "full copy: uninstall from another clone without --force leaves it and its links" \
    eval '[ "$RC" = 0 ] && grep -q "kept .*a full copy of this project" <<<"$OUT" && untouched'
  printf '#!/bin/sh\necho "u:x:1:1::%s:/bin/sh"\n' "$HOME" > "$WORK/fakesys/getent"
  OUT=$(PATH="$WORK/fakesys:$PATH" "$R/uninstall.sh" --force 2>&1); RC=$?
  check "full copy: uninstall --force while the service is enabled from it: refused, nothing removed" \
    eval '[ "$RC" = 1 ] && grep -q "Nothing was removed" <<<"$OUT" && untouched'
  run "$R/uninstall.sh" --force
  check "full copy: uninstall --force moves it to a backup and removes both links" \
    eval '[ "$RC" = 0 ] && [ ! -e "$DST" ] && [ "$(backups)" = 1 ] && [ ! -L "$PHONE" ] && [ ! -L "$UNIT" ] && [ -x "$(echo "$PLUGINS/$NAME".bak.*)/bin/phone" ]'
  full_copy
  run "$R/install.sh" --force
  check "full copy: install --force repoints both links here, backs the folder up, installs the copy" \
    eval '[ "$RC" = 0 ] && same && links_into "$R"'
  # The ordinary copy this left: links go to the clone, so nothing is refused.
  echo "// more" >> "$DST/BarWidget.qml"
  run "$R/sync-plugin.sh"
  check "an ordinary copy whose links go to the clone still syncs" eval '[ "$RC" = 0 ] && same && links_into "$R"'
  # Links already dangling into a five-file copy (as an earlier version could leave).
  ln -sfn "$DST/bin/phone" "$PHONE"; ln -sfn "$DST/systemd/phone-monitor.service" "$UNIT"
  run "$R/install.sh"
  check "links dangling into an ordinary copy: a plain install repairs them" eval '[ "$RC" = 0 ] && links_into "$R" && grep -q "(up to date)" <<<"$OUT"'

  echo "== checkout mode (the repo is the installed plugin folder)"
  new_home "home9 with space"
  mkdir -p "$PLUGINS"; git clone -q "$R" "$DST"     # what omarchy plugin add leaves
  rest_of "$DST" > "$WORK/rest.before"
  # The checkout is unchanged, .git included, and nothing was put beside it.
  intact() {
    local f
    rest_of "$DST" > "$WORK/rest.after"
    for f in "${PAYLOAD[@]}"; do diff -r "$R/$f" "$DST/$f" >/dev/null || return 1; done
    cmp -s "$WORK/rest.before" "$WORK/rest.after" \
      && [ "$(ls -A "$PLUGINS" | grep -v '\.lock$')" = johnpipi.omarchy-phone ]
  }
  run "$DST/install.sh"
  check "checkout: install links the CLI and unit from the checkout" \
    eval '[ "$RC" = 0 ] && [ "$(readlink -f "$HOME/.local/bin/phone")" = "$DST/bin/phone" ] && [ "$(readlink -f "$HOME/.config/systemd/user/phone-monitor.service")" = "$DST/systemd/phone-monitor.service" ]'
  check "checkout: install copies nothing and says so" eval 'grep -q "nothing to copy" <<<"$OUT" && intact'
  OUT=$(OMARCHY_PHONE_VALIDATE=false "$DST/install.sh" 2>&1); RC=$?
  check "checkout: install validates the folder" eval '[ "$RC" = 1 ] && grep -q INVALID <<<"$OUT" && intact'
  echo "// local" >> "$DST/BarWidget.qml"
  for a in "" --from-live --force; do
    # shellcheck disable=SC2086
    run "$DST/sync-plugin.sh" $a
    check "checkout: sync-plugin.sh $a has nothing to do, exit 0" eval '[ "$RC" = 0 ] && grep -q "nothing to sync" <<<"$OUT" && grep -q "^// local" "$DST/BarWidget.qml"'
  done
  cp -- "$R/BarWidget.qml" "$DST/BarWidget.qml"
  call_on
  "$DST/install.sh" >/dev/null 2>&1
  run "$DST/uninstall.sh"
  check "checkout: uninstall refused during a call, links kept" eval '[ "$RC" = 1 ] && [ -L "$HOME/.local/bin/phone" ] && intact'
  call_off
  for a in "" --force; do
    "$DST/install.sh" >/dev/null 2>&1
    # shellcheck disable=SC2086
    run "$DST/uninstall.sh" $a
    check "checkout: uninstall $a removes the links, keeps the folder and .git, names omarchy plugin remove" \
      eval '[ "$RC" = 0 ] && [ ! -L "$HOME/.local/bin/phone" ] && [ ! -L "$HOME/.config/systemd/user/phone-monitor.service" ] && grep -q "omarchy plugin remove johnpipi.omarchy-phone" <<<"$OUT" && [ -d "$DST/.git" ] && intact'
  done
  # The plugins folder reached through a symlinked ~/.config is still a checkout.
  mkdir "$WORK/home10"; ln -s "$HOME/.config" "$WORK/home10/.config"
  OUT=$(HOME=$WORK/home10 "$DST/uninstall.sh" --force 2>&1); RC=$?
  check "checkout through a symlinked ~/.config: still recognised, folder kept" eval '[ "$RC" = 0 ] && grep -q "this folder" <<<"$OUT" && intact'
fi

echo "RESULT: $P passed, $F failed"
[ $F = 0 ]
