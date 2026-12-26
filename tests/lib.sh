# Shared setup for the shell test suites. Source it; it defines:
#   TESTS       this directory
#   REPO        the repository root
#   PHONE_BIN   the script under test (default: $REPO/bin/phone; override with PHONE_BIN)
#   PHONE_REAL  its resolved path (what notification buttons carry)
#   WORK        a fresh scratch directory, removed on exit
# and puts a `phone` symlink to PHONE_BIN first on PATH.
TESTS=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(dirname "$TESTS")
PHONE_BIN=${PHONE_BIN:-$REPO/bin/phone}
PHONE_REAL=$(readlink -f "$PHONE_BIN")
[ -x "$PHONE_REAL" ] || { echo "phone script not found or not executable: $PHONE_BIN" >&2; exit 2; }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/omarchy-phone-test.XXXXXX")
cleanup_work() {
  local pids
  pids=$(jobs -p)
  [ -n "$pids" ] && kill $pids 2>/dev/null
  chmod -R u+w "$WORK" 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup_work EXIT
mkdir -p "$WORK/bin" "$WORK/cfg"
ln -s "$PHONE_REAL" "$WORK/bin/phone"
cp "$TESTS/fixtures/contacts.vcf" "$TESTS/fixtures/contacts.tsv" "$WORK/cfg/"
export PATH="$WORK/bin:$PATH" PHONE_BIN PHONE_REAL TESTS REPO WORK
export PYTHONDONTWRITEBYTECODE=1
