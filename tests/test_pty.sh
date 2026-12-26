#!/bin/bash
# Interactive (gum) mode through a pseudo-terminal. Run under: dbus-run-session -- bash test_pty.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
command -v gum >/dev/null || { echo "SKIP: gum not installed"; echo "RESULT: 0 passed, 0 failed"; exit 0; }
export PHONE_BUS_NAME=org.example.MockTelephony PHONE_CONFIG_DIR=$WORK/cfg PHONE_STATE_DIR=$WORK/state
P=0; F=0
run_mode() { if python3 "$TESTS/test_pty.py" "$1"; then P=$((P+1)); else F=$((F+1)); fi; }
ctl() { python3 "$TESTS/mock_telephony.py" ctl "$@"; }
python3 "$TESTS/mock_telephony.py" serve 2>/dev/null &
for _ in $(seq 50); do ctl GetLog >/dev/null 2>&1 && break; sleep 0.1; done
run_mode nophone
ctl ConnectPhone AA:BB:CC:DD:EE:FF >/dev/null
for m in ctrlc contact raw; do ctl ClearLog; run_mode $m; done
ctl ClearLog; ctl IncomingCall "" 8015550100 "" >/dev/null; run_mode ringing
echo "RESULT: $P passed, $F failed"
[ $F = 0 ]
