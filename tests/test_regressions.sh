#!/bin/bash
# Review regression scenarios (call-path reuse, late caller ID, stale buttons,
# monitor restart, held+waiting). PipeWire gives each new call the lowest free
# id, so the mock runs with MOCK_REUSE_IDS=1 and paths are reused.
# Run under: dbus-run-session -- bash test_regressions.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export MOCK_REUSE_IDS=1 PHONE_BUS_NAME=org.example.MockTelephony
export PHONE_CONFIG_DIR=$WORK/cfg_reg PHONE_STATE_DIR=$WORK/state_reg STUB_DIR=$WORK/stub_reg
export PHONE_NOTIFY_CMD="env STUB_KIND=send $TESTS/notify_stub.py" PHONE_DISMISS_CMD="env STUB_KIND=dismiss $TESTS/notify_stub.py"
mkdir -p "$STUB_DIR" "$PHONE_CONFIG_DIR"; NJ=$STUB_DIR/notify.jsonl; : > "$NJ"
P=0; F=0
ok()  { P=$((P+1)); echo "PASS: $1"; }
bad() { F=$((F+1)); echo "FAIL: $1"; echo "      $2" | head -c 1500; echo; }
ctl() { python3 "$TESTS/mock_telephony.py" ctl "$@"; }
# summary of the notifier log: kind + headline/body/--expect-number/-r
summary() { python3 - "$NJ" <<'PY'
import json, sys
for l in open(sys.argv[1]):
    r = json.loads(l)
    keep = [a for a in r[1:] if a in ("Incoming call", "Call waiting", "Missed call", "-r")
            or a.startswith("From") or a.startswith("--expect")]
    print(r[0], " ".join(keep))
PY
}
missed() { grep -c "\"Missed call\", \"From: $1\"" "$NJ"; }

python3 "$TESTS/mock_telephony.py" serve 2>"$WORK/mock_reg.err" &
for _ in $(seq 50); do ctl GetLog >/dev/null 2>&1 && break; sleep 0.1; done
ctl ConnectPhone AA:BB:CC:DD:EE:FF >/dev/null
phone monitor 2>"$WORK/mon_reg.err" & MP=$!
sleep 1

echo "== A: decline, then the reused path rings again and the caller gives up"
: > "$NJ"
C=$(ctl IncomingCall "" 8015550001 ""); sleep 0.8
phone decline --call "$C" --expect-number=8015550001 >/dev/null; sleep 1.5
C2=$(ctl IncomingCall "" 8015550002 ""); sleep 0.8
[ "$C" = "$C2" ] && ok "A: path reused ($C)" || bad "A: path not reused" "$C vs $C2"
ctl RemoteHangup "$C2"; sleep 1.5
[ "$(missed 8015550002)" = 1 ] && [ "$(missed 8015550001)" = 0 ] \
  && ok "A: one 'Missed call' for the second caller, none for the declined one" || bad "A" "$(summary)"

echo "== B: caller ID arrives late on the same ringing call"
: > "$NJ"
C=$(ctl IncomingCall "" "" ""); sleep 0.8
ctl SetNumber "$C" "+1 801 555 0003"; sleep 1.5
s=$(summary)
[ "$(grep -c '^send' <<<"$s")" = 2 ] && grep -q "^send -r Incoming call From: +1 801 555 0003 --expect-number=+18015550003" <<<"$s" \
  && ! grep -q '^dismiss' <<<"$s" && ok "B: one card, replaced in place with the late number" || bad "B ring" "$s"
phone answer --call "$C" --expect-number=+18015550003 >/dev/null; sleep 1; ctl RemoteHangup "$C"; sleep 1.5
grep -q '"Missed call"' "$NJ" && bad "B: spurious Missed call after answer" "$(summary)" || ok "B: answered -> no missed-call card"

echo "== C: same number twice back to back on the reused path"
: > "$NJ"
C=$(ctl IncomingCall "" 8015550004 ""); sleep 0.8
C2=$(ctl ReplaceCall "$C" 8015550004); sleep 1
ctl RemoteHangup "$C2"; sleep 1.5
[ "$(missed 8015550004)" = 2 ] && ok "C: two sessions -> two 'Missed call' cards" || bad "C" "$(summary)"

echo "== D: bar widget passes the raw number from watch --json"
: > "$NJ"
C=$(ctl IncomingCall "" "+1 (801) 555-0005" ""); sleep 0.8
N=$(phone status --json | python3 -c 'import json,sys;print(json.load(sys.stdin)["calls"][0]["number"])')
phone decline --call "$C" --expect-number=8015550005 >/dev/null 2>&1; rc1=$?
phone decline --call "$C" --expect-number="$N" >/dev/null 2>&1; rc2=$?
[ "$N" = "+1 (801) 555-0005" ] && [ $rc1 = 1 ] && [ $rc2 = 0 ] \
  && ok "D: number without +1 refused (exact match), raw watch number accepted" || bad "D" "N=[$N] rc1=$rc1 rc2=$rc2"
sleep 1.5

echo "== E: monitor restarted mid-ring"
: > "$NJ"
C=$(ctl IncomingCall "" 8015550006 ""); sleep 0.8
kill $MP; wait $MP 2>/dev/null
phone monitor 2>>"$WORK/mon_reg.err" & MP=$!; sleep 1.5
s=$(summary)
[ "$(tail -1 <<<"$s")" = "send Incoming call From: 8015550006 --expect-number=8015550006" ] \
  && ok "E: restarted monitor shows the ringing card again (last action is the new card)" || bad "E restart" "$s"
ctl RemoteAnswer "$C"; sleep 0.5; ctl RemoteHangup "$C"; sleep 1.5
grep -q '"Missed call"' "$NJ" && bad "E: spurious Missed call" "$(summary)" || ok "E: answered on the phone -> no missed-call card"

echo "== F: hangup with a held call and a waiting call"
phone dial 5551111 >/dev/null; sleep 2
ctl IncomingCall "" 8015550007 "" >/dev/null; sleep 0.5
A=$(phone status --json | python3 -c 'import json,sys;print([c["path"] for c in json.load(sys.stdin)["calls"] if c["state"]=="active"][0])')
ctl SetCallState "$A" held; sleep 0.3; ctl ClearLog
phone hangup >/dev/null 2>&1; rc1=$?
phone hangup --call "$A" >/dev/null 2>&1; rc2=$?
[ $rc1 = 1 ] && [ $rc2 = 1 ] && ! ctl GetLog | grep -qE '^(Hangup|HangupAll)' \
  && ok "F: plain hangup and hangup --call <held> both refuse, nothing sent" || bad "F" "rc1=$rc1 rc2=$rc2 $(ctl GetLog | tr '\n' '|')"
phone hangup --all >/dev/null

kill $MP; wait $MP 2>/dev/null
grep -q Traceback "$WORK/mon_reg.err" && bad "traceback in monitor log" "$(cat "$WORK/mon_reg.err")" || ok "no tracebacks in monitor log"
echo "RESULT: $P passed, $F failed"
[ $F = 0 ]
