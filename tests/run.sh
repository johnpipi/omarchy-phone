#!/bin/bash
# Run the test suites. Exits non-zero if any suite fails.
#
#   tests/run.sh             CLI suites (units, injection, favorites, install, integration,
#                            integration-reuse, regressions, interactive pty)
#   tests/run.sh --plugin    also the bar-widget QML harness (opens a window in the
#                            running Hyprland session; see tests/plugin/README.md)
#   tests/run.sh NAME...     only the named suites
#
# The script under test is <repo>/bin/phone unless PHONE_BIN is set. Everything
# talks to a mock telephony service on a private D-Bus session bus; nothing
# touches Bluetooth, the real telephony service or your desktop notifications.
set -u
TESTS=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export PHONE_BIN=${PHONE_BIN:-$(dirname "$TESTS")/bin/phone}
export PYTHONDONTWRITEBYTECODE=1

ALL=(units injection favorites install integration integration-reuse regressions pty)
plugin=0; selected=()
for arg in "$@"; do
  case $arg in
    --plugin) plugin=1 ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) selected+=("$arg") ;;
  esac
done
[ ${#selected[@]} -eq 0 ] && selected=("${ALL[@]}")
((plugin)) && selected+=(plugin)

for tool in python3 dbus-run-session; do
  command -v "$tool" >/dev/null || { echo "missing required tool: $tool" >&2; exit 2; }
done

declare -A CMD=(
  [units]="python3 $TESTS/test_units.py"
  [injection]="python3 $TESTS/test_injection.py"
  [favorites]="bash $TESTS/test_favorites.sh"
  [install]="bash $TESTS/test_install.sh"
  [integration]="dbus-run-session -- bash $TESTS/test_integration.sh"
  [integration-reuse]="env MOCK_REUSE_IDS=1 dbus-run-session -- bash $TESTS/test_integration.sh"
  [regressions]="dbus-run-session -- bash $TESTS/test_regressions.sh"
  [pty]="dbus-run-session -- bash $TESTS/test_pty.sh"
  [plugin]="bash $TESTS/plugin/run.sh"
)

failed=0; summary=()
for name in "${selected[@]}"; do
  [ -n "${CMD[$name]:-}" ] || { echo "unknown suite: $name (known: ${ALL[*]} plugin)" >&2; exit 2; }
  echo "=================== $name"
  log=$(mktemp)
  # shellcheck disable=SC2086  # CMD entries are intentionally word-split
  ${CMD[$name]} 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  counts=$(grep -oE '[0-9]+ passed, [0-9]+ failed' "$log" | tail -1)
  rm -f "$log"
  if [ "$rc" -ne 0 ]; then failed=1; status=FAIL; else status=ok; fi
  summary+=("$(printf '%-18s %-4s %s' "$name" "$status" "${counts:-(no count)}")")
done

echo "=================== summary"
printf '%s\n' "${summary[@]}"
exit $failed
