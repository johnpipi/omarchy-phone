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
rm "$HOME/.local/bin/phone"; echo mine > "$HOME/.local/bin/phone"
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
rm -rf "$DST"; ln -s "$R/$PL" "$DST"
run "$R/install.sh"
check "symlinked plugin replaced by a copy without --force (exit 0)" eval '[ "$RC" = 0 ] && no_links && same'
check "the repo copy behind the old symlink is intact" eval '[ -f "$R/$PL/manifest.json" ] && [ -z "$(git -C "$R" status --short "$PL" 2>/dev/null)" ]'

echo "== validation failure"
H2=$WORK/home2; mkdir -p "$H2"
OUT=$(HOME=$H2 OMARCHY_PHONE_VALIDATE=false "$R/install.sh" 2>&1); RC=$?
check "failing validator: exit 1, loud message" eval '[ "$RC" = 1 ] && grep -q "INVALID" <<<"$OUT"'
check "failing validator: plugin not installed, no staging left" \
  eval '[ ! -e "$H2/.config/omarchy/plugins/johnpipi.omarchy-phone" ] && [ -z "$(find "$H2/.config/omarchy/plugins" -mindepth 1)" ]'
ln -s /etc/hostname "$R/$PL/evil-link"
OUT=$(HOME=$H2 "$R/install.sh" 2>&1); RC=$?
check "a symlink inside the repo plugin is refused" eval '[ "$RC" = 1 ] && grep -q "contains symlinks" <<<"$OUT"'
rm -f "$R/$PL/evil-link"

echo "== dry run"
H3=$WORK/home3; mkdir -p "$H3"
OUT=$(HOME=$H3 "$R/install.sh" --dry-run 2>&1); RC=$?
check "install --dry-run creates nothing" eval '[ "$RC" = 0 ] && [ -z "$(find "$H3" -mindepth 1)" ] && grep -q "would copy" <<<"$OUT"'

echo "== backups made in the same second"
"$R/install.sh" >/dev/null 2>&1; echo x >> "$DST/BarWidget.qml"; "$R/install.sh" --force >/dev/null 2>&1
echo y >> "$DST/BarWidget.qml"; "$R/install.sh" --force >/dev/null 2>&1
check "repeated --force backups never nest inside each other" \
  eval '[ -z "$(find "$PLUGINS"/.johnpipi.omarchy-phone.bak.* -mindepth 1 -maxdepth 1 -name "johnpipi.omarchy-phone*")" ] && same'

echo "== sync repo -> live"
run "$R/sync-plugin.sh"
check "sync when identical: exit 0, nothing to do" eval '[ "$RC" = 0 ] && grep -q "already identical" <<<"$OUT"'
nb=$(backups)
echo "// repo edit" >> "$R/$PL/PhonePanel.qml"
run "$R/sync-plugin.sh" --dry-run
check "sync --dry-run changes nothing" eval '[ "$RC" = 0 ] && ! same && [ "$(backups)" = "$nb" ]'
call_on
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
check "--from-live backed up the repo copy under plugin/ first" \
  eval 'ls -d "$R"/plugin/.johnpipi.omarchy-phone.bak.* >/dev/null 2>&1 && ! grep -q "live edit" "$R"/plugin/.johnpipi.omarchy-phone.bak.*/BarWidget.qml'
if command -v git >/dev/null; then
  check "--from-live prints git status --short plugin/ (backup is git-ignored)" \
    eval 'gs=$(sed -n "/^git status --short plugin/,\$p" <<<"$OUT"); grep -q "^ M plugin/johnpipi.omarchy-phone/BarWidget.qml" <<<"$gs" && ! grep -q "bak" <<<"$gs"'
fi
rm -rf "$DST.tmp"; mv "$DST" "$DST.tmp"; ln -s "$R/$PL" "$DST"
run "$R/sync-plugin.sh" --from-live
check "--from-live refuses a symlinked live folder" eval '[ "$RC" = 1 ] && grep -q "is a symlink" <<<"$OUT"'
rm "$DST"; mv "$DST.tmp" "$DST"

echo "== uninstall"
run "$R/uninstall.sh"
check "uninstall with identical plugin: exit 0, plugin and links removed" \
  eval '[ "$RC" = 0 ] && [ ! -e "$DST" ] && [ ! -L "$HOME/.local/bin/phone" ] && [ ! -L "$HOME/.config/systemd/user/phone-monitor.service" ]'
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

echo "RESULT: $P passed, $F failed"
[ $F = 0 ]
