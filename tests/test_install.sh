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
PL=plugin/johnpipi.omarchy-phone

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
same()      { diff -r "$R/$PL" "$DST" >/dev/null 2>&1; }
no_links()  { [ -d "$DST" ] && [ ! -L "$DST" ] && [ -z "$(find "$DST" -type l)" ]; }
backups()   { find "$PLUGINS" -maxdepth 1 -name '.johnpipi.omarchy-phone.bak.*' | wc -l; }
no_stage()  { [ -z "$(find "$PLUGINS" "$R/plugin" -maxdepth 1 -name '.*.new.*' 2>/dev/null)" ]; }

echo "== install"
run "$R/install.sh"
check "fresh install exits 0" [ "$RC" = 0 ]
check "phone and unit are symlinks into the repo" \
  [ "$(readlink -f "$HOME/.local/bin/phone")" = "$R/bin/phone" -a "$(readlink -f "$HOME/.config/systemd/user/phone-monitor.service")" = "$R/systemd/phone-monitor.service" ]
check "plugin is a real directory with no symlinks inside (find -type l empty)" no_links
check "plugin copy is identical to the repo (diff -r)" same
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
scrub "$DST"; ln -s "$R/$PL" "$DST"
run "$R/install.sh"
check "symlinked plugin replaced by a copy without --force (exit 0)" eval '[ "$RC" = 0 ] && no_links && same'
check "the repo copy behind the old symlink is intact" eval '[ -f "$R/$PL/manifest.json" ] && [ -z "$(git -C "$R" status --short "$PL" 2>/dev/null)" ]'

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
ln -s /etc/hostname "$R/$PL/evil-link"
OUT=$(HOME=$H2 "$R/install.sh" 2>&1); RC=$?
check "a symlink inside the repo plugin is refused" eval '[ "$RC" = 1 ] && grep -q "contains symlinks" <<<"$OUT"'
scrub "$R/$PL/evil-link"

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
echo "// pending repo edit" >> "$R/$PL/PhonePanel.qml"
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
mkdir -p "$R/$PL/__pycache__"; : > "$R/$PL/__pycache__/y.pyc"; : > "$R/$PL/stray.pyc"; : > "$R/$PL/.PhonePanel.qml.swp"
echo "// repo edit 3" >> "$R/$PL/PhonePanel.qml"
run "$R/sync-plugin.sh"
check "repo -> live copies the change but none of the repo's junk" \
  eval '[ "$RC" = 0 ] && grep -q "repo edit 3" "$DST/PhonePanel.qml" && [ ! -e "$DST/stray.pyc" ] && [ ! -e "$DST/.PhonePanel.qml.swp" ] && [ ! -e "$DST/__pycache__/y.pyc" ]'
check "the summary listed only the real change" eval '! grep -q "pyc\|swp" <<<"$OUT" && grep -q "changed:  PhonePanel.qml" <<<"$OUT"'
: > "$DST/.BarWidget.qml.swp"; : > "$DST/old~"; mkdir -p "$DST/__pycache__"; : > "$DST/__pycache__/z.pyc"
echo "// live edit 3" >> "$DST/BarWidget.qml"
run "$R/sync-plugin.sh" --from-live
check "live -> repo copies the change but none of the live junk" \
  eval '[ "$RC" = 0 ] && grep -q "live edit 3" "$R/$PL/BarWidget.qml" && [ ! -e "$R/$PL/.BarWidget.qml.swp" ] && [ ! -e "$R/$PL/old~" ] && [ ! -e "$R/$PL/__pycache__/z.pyc" ]'
if command -v git >/dev/null; then
  mkdir -p "$R/$PL/__pycache__"; : > "$R/$PL/__pycache__/left.pyc"
  echo "// live edit 4" >> "$DST/BarWidget.qml"
  run "$R/sync-plugin.sh" --from-live
  # The replaced repo folder (junk and all) went into the backup; the
  # ignored-files list shows it, and the new copy has no junk.
  newest=$(basename "$(ls -td "$R"/plugin/.johnpipi.omarchy-phone.bak.* | head -1)")
  check "--from-live lists ignored files under plugin/ (the new backup)" \
    eval 'grep -q "ignored by git under plugin/" <<<"$OUT" && grep -qF "!! plugin/$newest/" <<<"$OUT" && [ ! -e "$R/$PL/__pycache__" ] && [ -f "$R/plugin/$newest/__pycache__/left.pyc" ]'
fi
scrub "$R/$PL/stray.pyc" "$R/$PL/.PhonePanel.qml.swp"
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
echo "// repo edit" >> "$R/$PL/PhonePanel.qml"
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
echo "// repo edit 2" >> "$R/$PL/PhonePanel.qml"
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
check "--from-live copies live into the repo" eval '[ "$RC" = 0 ] && same && grep -q "live edit" "$R/$PL/BarWidget.qml"'
newest=$(ls -td "$R"/plugin/.johnpipi.omarchy-phone.bak.* 2>/dev/null | head -1)
check "--from-live backed up the repo copy under plugin/ first" \
  eval '[ -n "$newest" ] && ! grep -qx "// live edit" "$newest/BarWidget.qml"'
if command -v git >/dev/null; then
  check "--from-live prints git status --short plugin/ (backup is git-ignored)" \
    eval 'gs=$(sed -n "/^git status --short plugin/,/^\$/p" <<<"$OUT"); grep -q "^ M plugin/johnpipi.omarchy-phone/BarWidget.qml" <<<"$gs" && ! grep -q "bak" <<<"$gs"'
fi
scrub "$DST.tmp"; mv "$DST" "$DST.tmp"; ln -s "$R/$PL" "$DST"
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
mkdir -p "$HOME/.local/bin"; ln -sf /usr/bin/true "$HOME/.local/bin/phone"; ln -s "$R/$PL" "$DST"
run "$R/uninstall.sh"
check "uninstall: foreign phone symlink kept, old-style plugin symlink removed" \
  eval '[ -L "$HOME/.local/bin/phone" ] && [ ! -e "$DST" ] && [ -f "$R/$PL/manifest.json" ]'

echo "== HOME with a space"
H4="$WORK/home with space"; mkdir -p "$H4"
D4="$H4/.config/omarchy/plugins/johnpipi.omarchy-phone"
OUT=$(HOME=$H4 "$R/install.sh" 2>&1); RC=$?
check "install into a HOME with a space" eval '[ "$RC" = 0 ] && [ -d "$D4" ] && [ -z "$(find "$D4" -type l)" ] && diff -r "$R/$PL" "$D4" >/dev/null'
echo "// spaced" >> "$D4/BarWidget.qml"
OUT=$(HOME=$H4 "$R/install.sh" 2>&1); RC=$?
check "differing plugin under a spaced HOME: refused with a clean summary" eval '[ "$RC" = 1 ] && grep -q "changed:  BarWidget.qml" <<<"$OUT"'
OUT=$(HOME=$H4 "$R/sync-plugin.sh" 2>&1); RC=$?
check "sync under a spaced HOME" eval '[ "$RC" = 0 ] && diff -r "$R/$PL" "$D4" >/dev/null && ls -d "$H4"/.config/omarchy/plugins/.johnpipi.omarchy-phone.bak.* >/dev/null'
OUT=$(HOME=$H4 "$R/uninstall.sh" 2>&1); RC=$?
check "uninstall under a spaced HOME" eval '[ "$RC" = 0 ] && [ ! -e "$D4" ] && [ ! -L "$H4/.local/bin/phone" ]'

echo "== repo path with a space"
RS="$WORK/repo with space"; cp -a "$R" "$RS"
H5="$WORK/home5 with space"; mkdir -p "$H5"
D5="$H5/.config/omarchy/plugins/johnpipi.omarchy-phone"
mkdir -p "$WORK/stub dir"; cp "$WORK/status-stub" "$WORK/stub dir/status stub"
OUT=$(HOME=$H5 "$RS/install.sh" 2>&1); RC=$?
check "install from a repo whose path has a space (default validator argv)" \
  eval '[ "$RC" = 0 ] && [ "$(readlink -f "$H5/.local/bin/phone")" = "$RS/bin/phone" ] && diff -r "$RS/$PL" "$D5" >/dev/null'
echo "// rs edit" >> "$RS/$PL/PhonePanel.qml"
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

echo "== replacing always keeps junk in a backup"
"$R/install.sh" >/dev/null 2>&1
: > "$DST/.BarWidget.qml.swp"; echo "// r1" >> "$R/$PL/PhonePanel.qml"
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
  python3 -I "$R/lib/plugin_tool.py" compare lenient "$R/$PL" "$DST" >/dev/null 2>&1; c1=$?
  python3 -I "$R/lib/plugin_tool.py" compare strict "$R/$PL" "$DST" >/dev/null 2>&1; c2=$?
  chmod 755 "$DST/locked"
  check "the tool reports an unreadable folder as an error (exit 2), never as identical" eval '[ "$c1" = 2 ] && [ "$c2" = 2 ]'
fi
chmod -R u+rwx "$DST/locked" 2>/dev/null; scrub "$DST/locked"
"$R/install.sh" >/dev/null 2>&1; "$R/sync-plugin.sh" >/dev/null 2>&1

echo "== staging age and the lock"
echo "// r3" >> "$R/$PL/PhonePanel.qml"
touch -d "3 days ago" "$R/$PL"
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
echo "// r4" >> "$R/$PL/PhonePanel.qml"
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
  echo "// pending $sig" >> "$R/$PL/PhonePanel.qml"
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
  echo keep > "$R/$PL/keep~"
  git -C "$R" add -f "$PL/keep~" && git -C "$R" -c user.name=test -c user.email=test@example.invalid commit -qm "tracked junk name"
  echo "// live t" >> "$DST/BarWidget.qml"
  run "$R/sync-plugin.sh" --from-live
  check "--from-live refuses when git tracks a junk-named file, naming it" \
    eval '[ "$RC" = 1 ] && grep -qF "plugin/johnpipi.omarchy-phone/keep~" <<<"$OUT" && [ -f "$R/$PL/keep~" ] && ! grep -q "live t" "$R/$PL/BarWidget.qml"'
  git -C "$R" rm -q -f "$PL/keep~" && git -C "$R" -c user.name=test -c user.email=test@example.invalid commit -qm "drop it"
  run "$R/sync-plugin.sh" --from-live
  check "after untracking it, --from-live works" eval '[ "$RC" = 0 ] && grep -q "live t" "$R/$PL/BarWidget.qml"'
fi

echo "== uninstall call check covers the phone link too"
echo "// differs" >> "$DST/BarWidget.qml"     # plugin will be kept; only the link would go
call_on
run "$R/uninstall.sh"
check "call in progress, only the phone link would go: nothing removed" \
  eval '[ "$RC" = 1 ] && grep -q "Nothing was removed" <<<"$OUT" && [ -L "$HOME/.local/bin/phone" ] && [ -L "$HOME/.config/systemd/user/phone-monitor.service" ]'
call_off

echo "RESULT: $P passed, $F failed"
[ $F = 0 ]
