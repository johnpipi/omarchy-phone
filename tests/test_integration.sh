#!/bin/bash
# CLI + monitor against the mock service. Run under: dbus-run-session -- bash test_integration.sh
# Set MOCK_REUSE_IDS=1 to run every section with PipeWire-style call ids
# (lowest free id is reused); the monitor section always uses them.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
REUSE_IDS_DEFAULT=${MOCK_REUSE_IDS:-}
export PHONE_BUS_NAME=org.example.MockTelephony
export PHONE_CONFIG_DIR=$WORK/cfg PHONE_STATE_DIR=$WORK/state
export STUB_DIR=$WORK/stub
rm -rf $WORK/state $WORK/stub $WORK/cfg/favorites.tsv; mkdir -p $WORK/stub
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "PASS: $1"; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL: $1"; echo "      output: $2"; }
# expect DESC RC PATTERN -- cmd...
expect() {
  local desc=$1 rc=$2 pat=$3; shift 4
  local out; out=$("$@" 2>&1); local got=$?
  if [ "$got" = "$rc" ] && grep -qE -- "$pat" <<<"$out"; then ok "$desc"; echo "      $(head -c 300 <<<"$out" | tr '\n' '|')"
  else bad "$desc (rc=$got want $rc, pattern /$pat/)" "$out"; fi
}
ctl() { python3 $TESTS/mock_telephony.py ctl "$@"; }
mocklog() { ctl GetLog; }
logged() { local desc=$1 pat=$2; if mocklog | grep -qE -- "$pat"; then ok "$desc"; else bad "$desc" "$(mocklog | tail -5 | tr '\n' '|')"; fi; }
start_mock() { MOCK_CALLS_IN=${1:-phone} python3 $TESTS/mock_telephony.py serve 2>>$WORK/mock.err & MOCK=$!; for i in $(seq 50); do ctl GetLog >/dev/null 2>&1 && return; sleep 0.1; done; echo "mock failed to start"; exit 1; }
stop_mock() { kill $MOCK 2>/dev/null; wait $MOCK 2>/dev/null; }
wait_state() { for i in $(seq 40); do phone status --json | grep -q "\"state\": \"$1\"" && return 0; sleep 0.1; done; return 1; }
wait_nocalls() { for i in $(seq 40); do phone status --json | grep -q '"calls": \[\]' && return 0; sleep 0.1; done; return 1; }
: > $WORK/mock.err

echo "== service absent"
expect "status, no service" 1 "telephony service org.example.MockTelephony is not running" -- phone status
expect "status --json, no service" 0 '^\{"service": false, "phones": \[\], "calls": \[\]\}$' -- phone status --json
expect "dial, no service" 1 "^phone: No phone connected" -- phone dial 123

start_mock phone
echo "== service up, no phone"
expect "status, no phone" 1 "^No phone connected over Bluetooth" -- phone status
expect "status --json, no phone" 0 '^\{"service": true, "phones": \[\], "calls": \[\]\}$' -- phone status --json
expect "answer, no phone" 1 "^phone: No phone connected over Bluetooth" -- phone answer
expect "hangup, no phone" 1 "^phone: No phone connected over Bluetooth" -- phone hangup
expect "tones, no phone" 1 "^phone: No phone connected over Bluetooth" -- phone tones 1

AG=$(ctl ConnectPhone AA:BB:CC:DD:EE:FF)
echo "== phone connected ($AG)"
expect "status with phone" 0 "Phone AA:BB:CC:DD:EE:FF .*ag1.*audio: idle" -- phone status
expect "status --json with phone" 0 '"phones": \[\{"path": "/org/example/MockTelephony/ag1", "address": "AA:BB:CC:DD:EE:FF", "transport_state": "idle"\}\], "calls": \[\]' -- phone status --json
expect "answer with nothing ringing" 1 "No incoming call to answer" -- phone answer
expect "hangup with no call" 1 "No call to hang up" -- phone hangup

echo "== dial by number"
ctl ClearLog
expect "dial formatted number" 0 "Dialling Alice Anderson \(\+18015550100\)" -- phone dial "+1 (801) 555-0100"
logged "mock got Dial +18015550100" "^Dial \+18015550100$"
wait_state dialing && ok "state dialing seen" || bad "state dialing" "$(phone status)"
wait_state alerting && ok "state alerting seen" || bad "state alerting" "$(phone status)"
wait_state active && ok "state active seen" || bad "state active" "$(phone status)"
expect "status shows active call w/ contact" 0 "active +Alice Anderson \(\+18015550100\)" -- phone status
expect "status --json call schema" 0 '"calls": \[\{"path": "/org/example/MockTelephony/ag1/call[0-9]+", "phone": "/org/example/MockTelephony/ag1", "state": "active", "number": "\+18015550100", "name": "Alice Anderson"\}\]' -- phone status --json
expect "tones" 0 "Sent tones 123#" -- phone tones "12 3#"
logged "mock got SendTones 123#" "^SendTones 123#$"
expect "tones invalid chars (client-side)" 1 "Tones must be digits" -- phone tones 12x
expect "hangup active" 0 "Hung up Alice Anderson" -- phone hangup
logged "mock got Hangup on the call" "^Hangup .*/call[0-9]+$"
wait_nocalls && ok "call gone after hangup" || bad "call gone" "$(phone status)"
expect "tones with no active call -> readable InvalidState" 1 "^phone: That isn't possible in the current call state: no active call$" -- phone tones 1

echo "== dial by contact name"
ctl ClearLog
expect "dial 'bob' (contact)" 0 "Dialling Bob Smith \(3855550199\)" -- phone dial bob
logged "mock got Dial 3855550199" "^Dial 3855550199$"
wait_state dialing; phone hangup >/dev/null 2>&1; wait_nocalls
expect "dial 'dentist' (tsv)" 0 "Dialling Dentist \(8015550142\)" -- phone dial dentist
wait_state dialing; phone hangup >/dev/null; wait_nocalls
expect "dial multi-word name" 0 "Dialling Alice Anderson" -- phone dial alice anderson
wait_state dialing; phone hangup >/dev/null; wait_nocalls
expect "dial ambiguous 'smith'" 1 "matches 2 contacts: Bob Smith, Carol Smith-Jones" -- phone dial smith
expect "dial unknown name" 1 "No contact matches 'nobody'" -- phone dial nobody
expect "dial star code" 0 "Dialling Voicemail \(\*86\)" -- phone dial "*86"
wait_state dialing; phone hangup >/dev/null; wait_nocalls
ctl FailNext Dial CME
expect "Dial D-Bus error -> one line" 1 "^phone: The phone reported an error: mock-injected failure$" -- phone dial 5551234
ctl FailNext Dial InProgress
expect "Dial InProgress -> one line" 1 "^phone: Another request is already in progress" -- phone dial 5551234
expect "recents recorded (most recent first, deduped)" 0 "^[0-9]+	out	\*86	Voicemail" -- head -1 $WORK/state/recents.tsv
n=$(cut -f3 $WORK/state/recents.tsv | sort | uniq -d | wc -l); [ "$n" = 0 ] && ok "recents no dup numbers" || bad "recents dup" "$(cat $WORK/state/recents.tsv)"
grep -q 5551234 $WORK/state/recents.tsv && bad "failed dial must not be in recents" "$(cat $WORK/state/recents.tsv)" || ok "failed dial not recorded"

echo "== incoming: answer / decline via CLI"
ctl ClearLog
C=$(ctl IncomingCall "" "8015550100" "")
expect "status shows incoming w/ contact" 0 "incoming +Alice Anderson \(8015550100\)" -- phone status
expect "answer" 0 "Answered Alice Anderson" -- phone answer
logged "mock got Answer" "^Answer $C$"
wait_state active && ok "incoming -> active" || bad "incoming active" "$(phone status)"
echo "== call waiting + two calls -> HangupAll"
W=$(ctl IncomingCall "" "+44 20 7946 0958" "")
expect "status shows waiting" 0 "waiting +Carol Smith-Jones" -- phone status
expect "answer waiting -> HoldAndAnswer" 0 "Answered Carol" -- phone answer
logged "mock got HoldAndAnswer" "^HoldAndAnswer$"
expect "status held+active" 0 "held .*Alice.*|active .*Carol" -- phone status
expect "hangup with held+active -> ends only the active call" 0 "^Hung up Carol" -- phone hangup
expect "held call survives" 0 "held +Alice" -- phone status
W=$(ctl IncomingCall "" "3855550199" "")
expect "hangup --all with 2 calls -> HangupAll" 0 "Hung up 2 calls" -- phone hangup --all
logged "mock got HangupAll" "^HangupAll$"
wait_nocalls && ok "all calls gone" || bad "calls gone" "$(phone status)"

echo "== hangup / decline semantics"
phone dial 5551234 >/dev/null; wait_state active; A=$(phone status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["calls"][0]["path"])')
ctl ClearLog; W=$(ctl IncomingCall "" "8015550100" "")
expect "active+waiting: decline" 0 "^Declined Alice Anderson" -- phone decline
logged "decline -> Hangup on the waiting call" "^Hangup $W$"
mocklog | grep -qE "^(HangupAll|Hangup $A)$" && bad "decline touched active call" "$(mocklog)" || ok "decline did not touch the active call"
sleep 0.4; expect "active call survives decline" 0 '"calls": \[\{"path": "'$A'", "phone": "[^"]+", "state": "active"' -- phone status --json
ctl ClearLog; W=$(ctl IncomingCall "" "8015550100" "")
expect "active+waiting: hangup ends the active call" 0 "^Hung up 5551234" -- phone hangup
logged "hangup -> Hangup on the active call" "^Hangup $A$"
mocklog | grep -qE "^(HangupAll|Hangup $W)$" && bad "hangup touched waiting call" "$(mocklog)" || ok "hangup did not touch the waiting call"
sleep 0.4; expect "waiting call remains after hangup" 0 '"path": "'$W'", "phone": "[^"]+", "state": "waiting"' -- phone status --json
phone decline >/dev/null; wait_nocalls
C=$(ctl IncomingCall "" "8015550100" "")
expect "single incoming: hangup declines it" 0 "^Declined Alice" -- phone hangup
wait_nocalls
C=$(ctl IncomingCall "" "8015550100" "")
expect "single incoming: decline" 0 "^Declined Alice" -- phone decline
wait_nocalls
expect "decline with nothing ringing" 1 "^phone: No ringing call to decline\.$" -- phone decline
phone dial 5551234 >/dev/null; wait_state active; A=$(phone status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["calls"][0]["path"])')
expect "decline with only an active call" 1 "^phone: No ringing call to decline\.$" -- phone decline
expect "decline --call <active>" 1 "^phone: That call is not ringing \(active\)\.$" -- phone decline --call "$A"
expect "decline --call bad path" 1 "^phone: Invalid call path" -- phone decline --call "x;rm"
phone hangup >/dev/null; wait_nocalls
C=$(ctl IncomingCall "" "" "")
expect "status unknown caller (empty number)" 0 '"state": "incoming", "number": "", "name": ""' -- phone status --json
expect "decline incoming" 0 "Declined unknown number" -- phone hangup
logged "mock got Hangup on incoming" "^Hangup $C$"
wait_nocalls

echo "== favorites"
expect "favorites --json, missing file" 0 '^\[\]$' -- phone favorites --json
expect "favorites (none) human" 0 "No favorites" -- phone favorites
expect "favorites add Mom" 0 "Added favorite Mom: \+18015550111" -- phone favorites add Mom "+1 (801) 555-0111"
expect "favorites add multi-word" 0 "Added favorite Work Desk: 8015550122" -- phone favorites add Work Desk 801-555-0122
expect "favorites add replaces (case-insens.)" 0 "Updated favorite MOM: 8015550112" -- phone favorites add MOM 801.555.0112
expect "favorites add bad number" 1 "not a valid phone number" -- phone favorites add X notanumber
expect "favorites --json order+normalised" 0 '^\[\{"name": "MOM", "number": "8015550112"\}, \{"name": "Work Desk", "number": "8015550122"\}\]$' -- phone favorites --json
expect "favorites human" 0 "MOM +8015550112" -- phone favorites
ctl ClearLog
expect "dial favorite by name" 0 "Dialling MOM \(8015550112\)" -- phone dial mom
logged "mock got Dial fav number" "^Dial 8015550112$"
wait_state dialing; phone hangup >/dev/null; wait_nocalls
ctl ClearLog
expect "dial -- mom (end-of-options)" 0 "Dialling MOM \(8015550112\)" -- phone dial -- mom
wait_state active
expect "tones -- '1 2#'" 0 "Sent tones 12#" -- phone tones -- "1 2#"
logged "mock got SendTones 12#" "^SendTones 12#$"
phone hangup >/dev/null; wait_nocalls
ctl IncomingCall "" "8015550112" "" >/dev/null
expect "caller-name match from favorites" 0 '"number": "8015550112", "name": "MOM"' -- phone status --json
phone hangup >/dev/null; wait_nocalls
expect "favorites remove" 0 "Removed favorite Work Desk" -- phone favorites remove work desk
expect "favorites remove missing" 1 "No favorite named 'nobody'" -- phone favorites remove nobody
expect "favorites after remove" 0 '^\[\{"name": "MOM", "number": "8015550112"\}\]$' -- phone favorites --json

echo "== watch --json"
phone watch --json > $WORK/watch.out 2>$WORK/watch.err & WP=$!
sleep 0.8
L0=$(wc -l < $WORK/watch.out)
[ "$L0" = 1 ] && ok "watch: one line at start" || bad "watch start lines=$L0" "$(cat $WORK/watch.out)"
sleep 1.0
[ "$(wc -l < $WORK/watch.out)" = 1 ] && ok "watch: silent while unchanged" || bad "watch chatter" "$(cat $WORK/watch.out)"
C=$(ctl IncomingCall "" "8015550100" ""); sleep 0.5
ctl RemoteAnswer "$C"; sleep 0.5
ctl RemoteHangup "$C"; sleep 1.0
ctl DisconnectPhone ""; sleep 0.5
stop_mock; sleep 0.5
start_mock phone; sleep 0.5
AG=$(ctl ConnectPhone AA:BB:CC:DD:EE:FF); sleep 0.5
echo "      watch output:"; sed 's/^/        /' $WORK/watch.out
python3 - "$WORK/watch.out" <<'EOF' && ok "watch: one valid line per change, in order" || bad "watch sequence" "$(cat $WORK/watch.out)"
import json, os, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
def sig(r):
    return (r["service"], len(r["phones"]), tuple(c["state"] for c in r["calls"]))
got = [sig(r) for r in rows]
want = [(True,1,()), (True,1,("incoming",)), (True,1,("active",)), (True,1,()),
        (True,0,()), (False,0,()), (True,0,()), (True,1,())]
print("      got ", got); print("      want", want)
assert got == want
assert set(rows[1]) == {"service","phones","calls"} and set(rows[1]["calls"][0]) == {"path","phone","state","number","name"}
assert rows[1]["calls"][0]["name"] == "Alice Anderson"
for l in open(sys.argv[1]): assert ": " not in l  # compact
EOF
kill -TERM $WP; sleep 0.5
kill -0 $WP 2>/dev/null && bad "watch did not exit on SIGTERM" "" || { wait $WP; ok "watch exits on SIGTERM (rc=$?)"; }
# closed stdout
python3 - <<'EOF' && ok "watch exits when stdout reader closes" || bad "watch stdout close" ""
import subprocess, time
p = subprocess.Popen(["phone", "watch", "--json"], stdout=subprocess.PIPE)
p.stdout.readline(); p.stdout.close()
try: rc = p.wait(timeout=5); print("      rc", rc)
except subprocess.TimeoutExpired: p.kill(); raise SystemExit(1)
EOF
[ -s $WORK/watch.err ] && echo "      watch stderr: $(cat $WORK/watch.err | tr '\n' '|')"

echo "== monitor (omarchy-notification-send, stubbed; mock reuses call ids like PipeWire)"
stop_mock; export MOCK_REUSE_IDS=1; start_mock phone; ctl ConnectPhone AA:BB:CC:DD:EE:FF >/dev/null
export PHONE_NOTIFY_CMD="env STUB_KIND=send $TESTS/notify_stub.py" PHONE_DISMISS_CMD="env STUB_KIND=dismiss $TESTS/notify_stub.py"
NJ=$WORK/stub/notify.jsonl; : > $NJ; rm -f $WORK/state/recents.tsv $WORK/state/declined.tsv
phone favorites add '<b>x</b> & "quotes"' 8015550177 >/dev/null
phone monitor 2>$WORK/monitor.err & MP=$!
sleep 1
lastn() { tail -n "${1:-1}" $NJ; }
count() { grep -c -- "$1" $NJ; }
DIS='^\["dismiss", "Incoming call"\]$'
# A) exact argv, hostile contact name
ctl ClearLog
C=$(ctl IncomingCall "" "8015550177" ""); sleep 0.8
python3 - "$NJ" "$C" <<'PY' && ok "monitor: exact ringing-card argv (3 actions Ignore/Answer/Decline, --transient, no --app-name, 'From: ' body)" || bad "monitor argv" "$(tail -1 $NJ)"
import json, os, sys
row = json.loads(open(sys.argv[1]).read().splitlines()[-1])
want = ["send", "-p", "-g", "\U000F03F2", "-u", "critical", "--sticky", "--transient",
        "Incoming call", "From: \u2039b\u203ax\u2039/b\u203a \uFF06 \"quotes\"\n8015550177",
        "--action", "Ignore", "/usr/bin/true",
        "--action", "Answer", os.environ["PHONE_REAL"], "answer", "--notify-errors",
        "--action", "Decline", os.environ["PHONE_REAL"], "decline", "--notify-errors",
        "--with", "--call", sys.argv[2], "--expect-number=8015550177"]
print("      argv:", json.dumps(row, ensure_ascii=False))
assert row == want, json.dumps(want, ensure_ascii=False)
assert "--app-name" not in row
PY
head -1 $WORK/state/recents.tsv | grep -qP '\tin\t8015550177\t' && ok "monitor: incoming recorded in recents" || bad "monitor recents" "$(cat $WORK/state/recents.tsv)"
# B) Answer
python3 $TESTS/click.py Answer | sed 's/^/      /'
logged "click Answer -> Call.Answer on that call" "^Answer $C$"
sleep 0.8; lastn | grep -qE "$DIS" && ok "monitor: card dismissed once answered" || bad "dismiss after answer" "$(lastn 2)"
ctl RemoteHangup "$C"; wait_nocalls; sleep 2
grep -q '"Missed call"' $NJ && bad "no Missed call expected" "$(cat $NJ)" || ok "monitor: no missed-call after answered call ended"
# C) Decline
ctl ClearLog; C=$(ctl IncomingCall "" "3855550199" ""); sleep 0.8
python3 $TESTS/click.py Decline | sed 's/^/      /'
logged "click Decline -> Hangup on that call" "^Hangup $C$"
sleep 2; lastn | grep -qE "$DIS" && ok "monitor: declined call dismissed, no 'Missed call'" || bad "decline dismiss" "$(lastn 2)"
# D) caller gives up
C=$(ctl IncomingCall "" "+1 415 555 0123" ""); sleep 0.8
ctl RemoteHangup "$C"; sleep 2
lastn 2 | head -1 | grep -qE "$DIS" && lastn | grep -qF '["send", "--app-name", "Phone", "-g", "\udb80\udff5", "-u", "normal", "Missed call", "From: Dan Nguyen\n+1 415 555 0123"]' \
  && ok "monitor: caller gave up -> ringing card dismissed + separate 'Missed call' (app Phone)" || bad "missed" "$(lastn 2)"
# E) answered on the iPhone
m0=$(count '"Missed call"'); C=$(ctl IncomingCall "" "8015550142" ""); sleep 0.8
ctl RemoteAnswer "$C"; sleep 0.8; lastn | grep -qE "$DIS" && ok "monitor: answered elsewhere -> dismissed" || bad "dismiss elsewhere" "$(lastn)"
ctl RemoteHangup "$C"; sleep 2; [ "$(count '"Missed call"')" = "$m0" ] && ok "monitor: no missed-call for call answered on phone" || bad "spurious missed" "$(lastn)"
# F) Ignore, then caller gives up
ctl ClearLog; C=$(ctl IncomingCall "" "8015550100" ""); sleep 0.8
python3 $TESTS/click.py Ignore > $WORK/click.out; sed 's/^/      /' $WORK/click.out
grep -q "click Ignore -> \['/usr/bin/true', '--call', '$C', '--expect-number=8015550100'\]" $WORK/click.out && grep -q "^rc 0" $WORK/click.out && ok "Ignore runs /usr/bin/true (with --with args), rc 0" || bad "ignore" "$(cat $WORK/click.out)"
mocklog | grep -qE "^(Answer|Hangup)" && bad "Ignore touched the call" "$(mocklog)" || ok "Ignore leaves the call ringing"
ctl RemoteHangup "$C"; sleep 2; lastn | grep -q '"Missed call", "From: Alice Anderson' && ok "Ignore then caller gives up -> Missed call" || bad "ignore missed" "$(lastn)"
# G) call waiting
phone dial 5551234 >/dev/null; wait_state active; sleep 0.3
ctl ClearLog; W=$(ctl IncomingCall "" "8015550100" ""); sleep 0.8
lastn | grep -q '"Call waiting"' && ok "monitor: waiting call uses 'Call waiting' headline" || bad "waiting headline" "$(lastn)"
python3 $TESTS/click.py Decline | sed 's/^/      /'
logged "decline waiting -> Hangup on the waiting call only" "^Hangup $W$"
mocklog | grep -q HangupAll && bad "must not HangupAll" "$(mocklog)" || ok "active call untouched by declining waiting call"
sleep 0.5; W=$(ctl IncomingCall "" "8015550100" ""); sleep 0.8
python3 $TESTS/click.py Answer | sed 's/^/      /'
logged "answer waiting -> HoldAndAnswer" "^HoldAndAnswer$"
phone hangup --all >/dev/null; wait_nocalls; sleep 2
# H) stale click: call already ended
python3 $TESTS/click.py Answer > $WORK/click.out; sed 's/^/      /' $WORK/click.out
grep -q "rc 1 phone: That call has already ended." $WORK/click.out && ok "stale Answer click (call gone) refused, rc 1" || bad "stale click" "$(cat $WORK/click.out)"
lastn | grep -q '"Phone: answer failed", "Error: That call has already ended."' && ok "--notify-errors sends an error card" || bad "notify-errors" "$(lastn)"
# I) reviewer's reuse scenario: decline call1, new call1 rings, caller gives up -> Missed call
: > $NJ; rm -f $WORK/state/declined.tsv
C=$(ctl IncomingCall "" 8015550001 ""); echo "      first call $C"; sleep 0.8
phone decline --call $C >/dev/null; sleep 1
C2=$(ctl IncomingCall "" 8015550002 ""); echo "      second call $C2"; sleep 0.8
[ "$C" = "$C2" ] && ok "mock reused the path ($C)" || bad "path not reused" "$C vs $C2"
ctl RemoteHangup $C2; sleep 2
lastn | grep -q '"Missed call", "From: 8015550002"' && ok "reuse: declined call1 then new call1 gives up -> 'Missed call' sent" || bad "reuse missed" "$(cat $NJ)"
grep -q '"Missed call", "From: 8015550001"' $NJ && bad "declined call reported missed" "$(cat $NJ)" || ok "reuse: the declined call is not reported missed"
# J) new caller on a reused path within one rescan
: > $NJ
C=$(ctl IncomingCall "" 8015550003 ""); sleep 0.8
C2=$(ctl ReplaceCall "$C" 8015550004); sleep 1
[ "$C" = "$C2" ] && ok "ReplaceCall reused the path" || bad "ReplaceCall path" "$C vs $C2"
grep -q "path reused by a new call" $WORK/monitor.err && ok "monitor detected path reuse (no intermediate rescan)" || echo "      (note: monitor saw an intermediate state; reuse handled by normal path)"
lastn 3 | grep -q '"From: 8015550004", .*"--expect-number=8015550004"' && ok "reused path: new card shows the NEW caller" || bad "reuse new caller" "$(lastn 3)"
# K) stale-card click on a path reused by a different number: refused for answer and decline
ctl ClearLog
python3 $TESTS/click.py Answer 2 > $WORK/click.out; sed 's/^/      /' $WORK/click.out
grep -q -- "--expect-number=8015550003" $WORK/click.out && grep -q "rc 1 phone: That call has already ended." $WORK/click.out && ok "stale Answer (old card, reused path) refused" || bad "stale answer reuse" "$(cat $WORK/click.out)"
python3 $TESTS/click.py Decline 2 > $WORK/click.out; sed 's/^/      /' $WORK/click.out
grep -q "rc 1 phone: That call has already ended." $WORK/click.out && ok "stale Decline (old card, reused path) refused" || bad "stale decline reuse" "$(cat $WORK/click.out)"
mocklog | grep -qE "^(Answer|Hangup|HoldAndAnswer)" && bad "stale click reached the phone" "$(mocklog)" || ok "no Answer/Hangup reached the mock from stale cards"
expect "status: new caller still ringing" 0 '"number": "8015550004"' -- phone status --json
ctl RemoteHangup "$C2"; sleep 2
# M) caller ID arrives late on a ringing call: card updated in place, no spurious missed
: > $NJ
C=$(ctl IncomingCall "" "" ""); sleep 0.8
ctl SetNumber "$C" "+1 801 555 0003"; sleep 1
python3 - "$NJ" <<'PY' && ok "late caller ID: one card, replaced in place (-r 4242) with the new --expect-number" || bad "late caller id" "$(cat $NJ)"
import json, os, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
assert len(rows) == 2, rows
assert rows[0][:2] == ["send", "-p"] and "-r" not in rows[0] and "From: unknown caller" in rows[0] and "--expect-number=" in rows[0]
assert rows[1][:4] == ["send", "-p", "-r", "4242"] and "From: +1 801 555 0003" in rows[1] and "--expect-number=+18015550003" in rows[1]
PY
phone answer --call "$C" --expect-number=+18015550003 >/dev/null; sleep 0.5; ctl RemoteHangup "$C"; sleep 1.5
grep -q '"Missed call"' $NJ && bad "late caller ID answered: spurious Missed call" "$(cat $NJ)" || ok "late caller ID then answered: no missed-call card"
: > $NJ
C=$(ctl IncomingCall "" "" ""); sleep 0.8; ctl SetNumber "$C" "8015550009"; sleep 0.8; ctl RemoteHangup "$C"; sleep 1.5
[ "$(grep -c '"Missed call"' $NJ)" = 1 ] && grep -q '"Missed call", "From: 8015550009"' $NJ && ok "late caller ID then caller gives up: exactly one 'Missed call' with the real number" || bad "late id missed" "$(cat $NJ)"
# N) back-to-back on a reused path: new card stays (replaced in place, no summary dismiss after it)
: > $NJ
C=$(ctl IncomingCall "" 8015550011 ""); sleep 0.8
C2=$(ctl ReplaceCall "$C" 8015550012); sleep 1.2
python3 - "$NJ" <<'PY' && ok "back-to-back: new card replaces old in place and no dismiss is issued after it" || bad "back-to-back order" "$(cat $NJ)"
import json, os, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
sends = [i for i, r in enumerate(rows) if r[0] == "send" and "Incoming call" in r]
last = sends[-1]
assert "--expect-number=8015550012" in rows[last] and rows[last][2:4] == ["-r", "4242"], rows[last]
assert not any(r[0] == "dismiss" for r in rows[last + 1:]), rows[last + 1:]
assert not any(r[0] == "dismiss" for r in rows), rows   # handed over, never summary-dismissed
PY
ctl RemoteHangup "$C2"; sleep 1.5
# O) same number twice back to back, both unanswered: two sessions, two missed cards
: > $NJ
C=$(ctl IncomingCall "" 8015550013 ""); sleep 0.8
C2=$(ctl ReplaceCall "$C" 8015550013); sleep 1
ctl RemoteHangup "$C2"; sleep 1.5
[ "$(grep -c '"Missed call", "From: 8015550013"' $NJ)" = 2 ] && ok "same number back-to-back (removed+re-added): two sessions, two 'Missed call' cards" || bad "same-number back-to-back" "$(cat $NJ)"
grep -q "path reused by a new call" $WORK/monitor.err && ok "monitor logged path reuse" || bad "reuse log" ""
# L) service disappears / returns, phone disconnect while ringing
stop_mock; sleep 1
kill -0 $MP 2>/dev/null && ok "monitor survives service disappearing" || bad "monitor died" "$(tail $WORK/monitor.err)"
start_mock phone; ctl ConnectPhone AA:BB:CC:DD:EE:FF >/dev/null; sleep 0.8
n0=$(count '"Incoming call"'); C=$(ctl IncomingCall "" "8015550100" ""); sleep 0.8
[ "$(count '"Incoming call"')" -gt "$n0" ] && ok "monitor: notifies after service restart" || bad "monitor after restart" "$(lastn)"
ctl DisconnectPhone ""; sleep 2
grep -q "phone disconnected" $WORK/monitor.err && ok "monitor: logs phone disconnect" || bad "monitor disconnect" "$(tail $WORK/monitor.err)"
lastn | grep -qE "$DIS" && ok "monitor: ringing card dismissed when phone disconnects (no missed card)" || bad "dismiss on disconnect" "$(lastn)"
kill -TERM $MP; sleep 1; kill -0 $MP 2>/dev/null && bad "monitor not stopped by SIGTERM" "" || ok "monitor exits on SIGTERM"
ps -eo pid,pgid,stat,cmd | grep -E "notify_stub|omarchy-notification" | grep -v grep && bad "orphaned notifier processes" "" || ok "no orphaned/zombie notifier processes"
echo "      monitor log:"; sed 's/^/        /' $WORK/monitor.err
grep -q Traceback $WORK/monitor.err && bad "traceback in monitor log" "" || ok "no tracebacks in monitor log"
stop_mock; if [ -n "$REUSE_IDS_DEFAULT" ]; then export MOCK_REUSE_IDS=$REUSE_IDS_DEFAULT; else unset MOCK_REUSE_IDS; fi
phone favorites remove '<b>x</b> & "quotes"' >/dev/null
unset PHONE_NOTIFY_CMD PHONE_DISMISS_CMD

echo "== reviewer extras"
start_mock phone; ctl ConnectPhone AA:BB:CC:DD:EE:FF >/dev/null
# held + waiting -> plain hangup refuses
phone dial 5551234 >/dev/null; wait_state active
ctl IncomingCall "" 8015550100 "" >/dev/null; sleep 0.3; phone answer >/dev/null   # 5551234 held, Alice active
ctl IncomingCall "" 3855550199 "" >/dev/null; sleep 0.3
expect "hangup ends the active call (held+active+waiting)" 0 "^Hung up Alice" -- phone hangup
sleep 0.4; ctl ClearLog
expect "held+waiting: plain hangup refuses" 1 "^phone: A call is waiting while another is on hold: use 'phone decline' to reject the waiting call or 'phone hangup --all' to end both\.$" -- phone hangup
mocklog | grep -qE "^(Hangup|HangupAll)" && bad "refused hangup still sent something" "$(mocklog)" || ok "held+waiting: nothing sent to the phone"
expect "held+waiting: hangup --all" 0 "Hung up 2 calls" -- phone hangup --all
wait_nocalls
# hangup --call guard and --expect-number
phone dial 5551234 >/dev/null; wait_state active
ctl IncomingCall "" 8015550100 "" >/dev/null; sleep 0.3; phone answer >/dev/null
ctl IncomingCall "" 3855550199 "" >/dev/null; sleep 0.3; phone hangup >/dev/null; sleep 0.4
H=$(phone status --json | python3 -c 'import json,sys; print([c["path"] for c in json.load(sys.stdin)["calls"] if c["state"]=="held"][0])')
ctl ClearLog
expect "hangup --call <held> while another call is waiting" 1 "^phone: A call is waiting while another is on hold" -- phone hangup --call "$H"
mocklog | grep -qE "^(Hangup|HangupAll)" && bad "refused --call hangup sent something" "$(mocklog)" || ok "hangup --call <held>+waiting: nothing sent"
phone hangup --all >/dev/null; wait_nocalls
phone dial 5551234 >/dev/null; wait_state active
A=$(phone status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["calls"][0]["path"])')
expect "hangup --call --expect-number=<wrong> refused" 1 "^phone: That call has already ended\.$" -- phone hangup --call "$A" --expect-number=5559999
expect "hangup --call --expect-number=<right> works" 0 "^Hung up 5551234" -- phone hangup --call "$A" --expect-number=555-1234
wait_nocalls
# watch: a single query timeout must not flap to service:false; vanished bus name must
phone watch --json > $WORK/watch_stall.out 2>$WORK/watch_stall.err & WP=$!
sleep 0.8
C=$(ctl IncomingCall "" 8015550100 ""); sleep 0.6
ctl StallNext 5.5; ctl SetNumber "$C" 8015550100   # same value: triggers a rescan that times out (4 s)
sleep 0.5; ctl RemoteAnswer "$C"; t0=$(date +%s%N)
for i in $(seq 100); do grep -q '"state":"active"' $WORK/watch_stall.out && break; sleep 0.1; done
echo "      active line after $(( ($(date +%s%N) - t0) / 1000000 )) ms (query timeout is 4000 ms, first retry +1000 ms)"
grep -q '"state":"active"' $WORK/watch_stall.out && ok "watch recovered after the timed-out query" || bad "watch no recovery" "$(cat $WORK/watch_stall.out)"
grep -q '"service":false' $WORK/watch_stall.out && bad "watch flapped to service:false on one timeout" "$(cat $WORK/watch_stall.out)" || ok "single timeout: no service:false line"
grep -q "query failed (1 in a row)" $WORK/watch_stall.err && ok "watch logged the failed query and retried" || bad "no failure logged" "$(cat $WORK/watch_stall.err)"
ctl RemoteHangup "$C"; sleep 0.5
stop_mock; sleep 0.8
tail -1 $WORK/watch_stall.out | grep -qx '{"service":false,"phones":\[\],"calls":\[\]}' && ok "vanished bus name -> service:false emitted" || bad "vanish" "$(tail -2 $WORK/watch_stall.out)"
kill $WP; wait $WP 2>/dev/null
start_mock phone; ctl ConnectPhone AA:BB:CC:DD:EE:FF >/dev/null
# Call1.Name fallback in JSON
ctl IncomingCall "" 5550199 $'Carrier <Name>\t  CNAM' >/dev/null
expect "status --json name falls back to Call1.Name (sanitised)" 0 '"number": "5550199", "name": "Carrier <Name> CNAM"' -- phone status --json
phone decline >/dev/null; wait_nocalls
ctl IncomingCall "" 5550198 "" >/dev/null
expect "status --json name empty when no contact and no Call1.Name" 0 '"number": "5550198", "name": ""' -- phone status --json
phone decline >/dev/null; wait_nocalls
# answer/decline --expect-number forms
C=$(ctl IncomingCall "" "" "")
expect "decline --expect-number= (withheld) matches" 0 "^Declined unknown number" -- phone decline --call "$C" --expect-number=
wait_nocalls; C=$(ctl IncomingCall "" "8015550100" "")
expect "answer --expect-number=-5 (dash value, mismatch) refused" 1 "already ended" -- phone answer --call "$C" --expect-number=-5
expect "answer --expect-number wrong number refused" 1 "already ended" -- phone answer --call "$C" --expect-number=8015550101
expect "answer --expect-number right number" 0 "^Answered Alice" -- phone answer --call "$C" --expect-number=8015550100
phone hangup >/dev/null; wait_nocalls
# status --json robustness
expect "status --json, UnknownObject root -> schema, rc 0" 0 '^\{"service": false, "phones": \[\], "calls": \[\]\}$' -- env PHONE_ROOT_PATH=/no/such/object phone status --json
python3 $TESTS/hang_owner.py & HP=$!; sleep 0.8
t0=$(date +%s%N)
expect "status --json, owner never replies -> schema, rc 0" 0 '^\{"service": false, "phones": \[\], "calls": \[\]\}$' -- env PHONE_BUS_NAME=org.example.Hang phone status --json
echo "      took $(( ($(date +%s%N) - t0) / 1000000 )) ms"
PHONE_BUS_NAME=org.example.Hang phone watch --json > $WORK/watch_hang.out 2>$WORK/watch_hang.err & WH=$!
sleep 10; n10=$(wc -l < $WORK/watch_hang.out)
sleep 8; n18=$(wc -l < $WORK/watch_hang.out)
kill -0 $WH 2>/dev/null && alive=yes || alive=no; kill $WH 2>/dev/null; wait $WH 2>/dev/null
echo "      lines after 10s: $n10, after 18s: $n18, still running: $alive; $(grep -c 'query failed' $WORK/watch_hang.err) failures logged"
[ "$n10" = 0 ] && [ "$n18" = 1 ] && [ $alive = yes ] && grep -qx '{"service":false,"phones":\[\],"calls":\[\]}' $WORK/watch_hang.out \
  && ok "watch --json, owner never replies: no output for 2 failures, one fallback line after the 3rd, keeps running" || bad "watch hang" "$(cat $WORK/watch_hang.out)"
kill $HP 2>/dev/null; wait $HP 2>/dev/null
stop_mock

echo "== calls reported via root ObjectManager / both (dedupe)"
for mode in root both; do
  start_mock $mode; ctl ConnectPhone AA:BB:CC:DD:EE:FF >/dev/null
  ctl IncomingCall "" "8015550100" "" >/dev/null
  n=$(phone status --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["calls"]))')
  [ "$n" = 1 ] && ok "MOCK_CALLS_IN=$mode: exactly one call listed" || bad "mode $mode calls=$n" "$(phone status --json)"
  expect "MOCK_CALLS_IN=$mode: answer works" 0 "Answered Alice" -- phone answer
  stop_mock
done

echo
echo "RESULT: $PASS passed, $FAIL failed"
grep -q Traceback $WORK/mock.err && echo "(mock had tracebacks, see $WORK/mock.err)"
[ $FAIL = 0 ]
