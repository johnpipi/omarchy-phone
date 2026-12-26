#!/bin/bash
# favorites: --, name cleaning, atomic/locked writes, file modes, read-only dirs
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export PHONE_CONFIG_DIR=$WORK/cfgfav PHONE_STATE_DIR=$WORK/statefav PHONE_BUS_NAME=org.example.NoSuchService
rm -rf $PHONE_CONFIG_DIR $PHONE_STATE_DIR
P=0; F=0
t() { # desc want_rc stdout_pat stderr_pat -- args...
  local d=$1 rc=$2 op=$3 ep=$4; shift 5
  local out err got
  out=$(phone "$@" 2>$WORK/err.txt); got=$?; err=$(cat $WORK/err.txt)
  local nout=$(printf '%s' "$out" | grep -c ''); local nerr=$(printf '%s' "$err" | grep -c '')
  if [ $got = $rc ] && grep -qE -- "$op" <<<"$out" && grep -qE -- "$ep" <<<"$err" && [ $((nout+nerr)) -le 1 ]; then
    P=$((P+1)); echo "PASS: $d"; echo "      rc=$got out=[$out] err=[$err]"
  else F=$((F+1)); echo "FAIL: $d"; echo "      rc=$got out=[$out] err=[$err]"; fi
}
FJ() { phone favorites --json; }
t "add -- -x"            0 '^Added favorite -x: 8015550001$' '^$' -- favorites add -- -x 8015550001
t "add -- --json"        0 '^Added favorite --json: 8015550002$' '^$' -- favorites add -- --json 8015550002
t "add tab name"         0 '^Added favorite a b: 8015550003$' '^$' -- favorites add -- $'a\tb' 8015550003
t "add newline name"     0 '^Added favorite line1 line2: 8015550004$' '^$' -- favorites add -- $'line1\nline2\r' 8015550004
t "add 200-char name (capped 64)" 0 "^Added favorite $(printf 'n%.0s' $(seq 64)): 8015550005\$" '^$' -- favorites add -- "$(printf 'n%.0s' $(seq 200))" 8015550005
t "add #hash rejected"   1 '^$' "^phone: Favorite name must not start with '#'\.$" -- favorites add -- '#hash' 8015550006
t "add '  #x' rejected (after trim)" 1 '^$' "start with '#'" -- favorites add -- '   #x' 8015550006
t "add empty/whitespace name rejected" 1 '^$' '^phone: Favorite name must not be empty\.$' -- favorites add -- $' \t\n ' 8015550007
t "add control-chars-only name rejected" 1 '^$' 'must not be empty' -- favorites add -- $'\x01\x02' 8015550007
t "add <b>bold</b> stored literally" 0 '^Added favorite <b>bold</b>: 8015550008$' '^$' -- favorites add -- '<b>bold</b>' 8015550008
t "add multi-word after --" 0 '^Added favorite Aunt May: \+18015550009$' '^$' -- favorites add -- Aunt May '+1 801 555 0009'
t "add invalid number"   1 '^$' "^phone: 'abc' is not a valid phone number\.$" -- favorites add -- Bob abc
t "add number with newline -> one-line error" 1 '^$' "not a valid phone number" -- favorites add -- Bob $'12x\nzz'
t "add missing number"   1 '^$' "^phone: Usage: phone favorites add" -- favorites add -- OnlyName
t "update via -- (case-insensitive)" 0 '^Updated favorite -X: 8015550099$' '^$' -- favorites add -- -X 8015550099
t "add without -- unchanged" 0 '^Added favorite Plain: 8015550010$' '^$' -- favorites add Plain 8015550010
python3 - <<'PY' && { P=$((P+1)); echo "PASS: stored file + --json content"; } || { F=$((F+1)); echo "FAIL: stored content"; }
import json, subprocess
favs = json.loads(subprocess.run(["phone","favorites","--json"],capture_output=True,text=True).stdout)
names = [f["name"] for f in favs]; print("      names:", names)
assert names == ["-X", "--json", "a b", "line1 line2", "n"*64, "<b>bold</b>", "Aunt May", "Plain"], names
raw = open(__import__("os").environ["PHONE_CONFIG_DIR"] + "/favorites.tsv").read()
assert all(l.count("\t") == 1 for l in raw.splitlines()), raw
PY
t "remove -- --json"     0 '^Removed favorite --json$' '^$' -- favorites remove -- --json
t "remove -- tab/newline name matches sanitised" 0 '^Removed favorite a b$' '^$' -- favorites remove -- $'a\t b'
t "remove missing"       1 '^$' "^phone: No favorite named 'zzz'\.$" -- favorites remove -- zzz
t "remove #x rejected"   1 '^$' "start with '#'" -- favorites remove -- '#x'
t "dial -- -x resolves favorite (no service -> clean error)" 1 '^$' '^phone: No phone connected' -- dial -- -x
t "dial -- -5551234 (number starting with -)" 1 '^$' '^phone: No phone connected' -- dial -- -5551234
t "tones -- 1#"          1 '^$' '^phone: No phone connected' -- tones -- '1#'
t "tones -- -1 (client-side validation)" 1 '^$' "Tones must be digits" -- tones -- -1x
# malformed file tolerance
printf 'Good\t801\n\x00garbage no tab\n\tno name\nNoNumber\t\nBad\tnotanumber\n# c\tx\n\xff\xfe\t123\n' > $PHONE_CONFIG_DIR/favorites.tsv
t "malformed lines skipped, no crash" 0 '"name": "Good"' '^$' -- favorites --json
t "add into malformed file keeps going" 0 '^Added favorite New: 5550000$' '^$' -- favorites add -- New 5550000
# atomicity: reader never sees a partial/empty file while writer rewrites it
rm -f $PHONE_CONFIG_DIR/favorites.tsv
for i in $(seq 1 30); do phone favorites add -- "Person $i" "80155510$(printf %02d $i)" >/dev/null; done
python3 - <<'PY' && { P=$((P+1)); echo "PASS: concurrent reader never sees a partial file during 60 rewrites"; } || { F=$((F+1)); echo "FAIL: atomic write"; }
import os, subprocess, threading
path = os.environ["PHONE_CONFIG_DIR"] + "/favorites.tsv"
bad = []; stop = False; reads = 0
def reader():
    global reads
    while not stop:
        try: data = open(path).read()
        except FileNotFoundError: bad.append("missing"); continue
        reads += 1
        lines = data.splitlines()
        if not data.endswith("\n") or len(lines) < 30 or any(l.count("\t") != 1 for l in lines): bad.append(repr(data[-80:]))
th = threading.Thread(target=reader); th.start()
for i in range(60):
    subprocess.run(["phone","favorites","add","--","Person %d" % (i % 30 + 1),"80155520%02d" % i], capture_output=True)
stop = True; th.join()
leftover = [f for f in os.listdir(os.path.dirname(path)) if f.endswith(".tmp")]
print("      reads:", reads, "bad:", len(bad), "tmp leftovers:", leftover)
assert not bad and not leftover
PY
# concurrency: two adds at once, many rounds, nothing lost
rm -f $PHONE_CONFIG_DIR/favorites.tsv
for i in $(seq 1 40); do
  phone favorites add -- "A$i" "80155530$(printf %02d $i)" >/dev/null &
  phone favorites add -- "B$i" "80155540$(printf %02d $i)" >/dev/null &
  wait
done
n=$(phone favorites --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')
[ "$n" = 80 ] && { P=$((P+1)); echo "PASS: 40 rounds of 2 concurrent adds -> all 80 entries kept"; } || { F=$((F+1)); echo "FAIL: concurrent adds kept $n of 80"; }
# 4 writers at once on the same file
rm -f $PHONE_CONFIG_DIR/favorites.tsv
for i in $(seq 1 15); do for w in a b c d; do phone favorites add -- "$w$i" "5550${i}0" >/dev/null & done; wait; done
n=$(phone favorites --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')
[ "$n" = 60 ] && { P=$((P+1)); echo "PASS: 15 rounds of 4 concurrent adds -> all 60 entries kept"; } || { F=$((F+1)); echo "FAIL: 4-way concurrent adds kept $n of 60"; }
# file mode
rm -f $PHONE_CONFIG_DIR/favorites.tsv; phone favorites add -- New 5551000 >/dev/null
m=$(stat -c %a $PHONE_CONFIG_DIR/favorites.tsv); [ "$m" = 600 ] && { P=$((P+1)); echo "PASS: new favorites.tsv is 0600"; } || { F=$((F+1)); echo "FAIL: new mode $m"; }
chmod 640 $PHONE_CONFIG_DIR/favorites.tsv; phone favorites add -- Other 5551001 >/dev/null; phone favorites remove -- New >/dev/null
m=$(stat -c %a $PHONE_CONFIG_DIR/favorites.tsv); [ "$m" = 640 ] && { P=$((P+1)); echo "PASS: existing mode 0640 preserved across add/remove"; } || { F=$((F+1)); echo "FAIL: mode became $m"; }
# read-only config dir: one-line error, no traceback
RO=$WORK/ro_cfg; rm -rf $RO; mkdir -p $RO; chmod 500 $RO
PHONE_CONFIG_DIR=$RO t "add into read-only config dir" 1 '^$' "^phone: Cannot write in $RO: Permission denied$" -- favorites add -- Mom 8015550111
PHONE_CONFIG_DIR=$RO t "remove in read-only config dir" 1 '^$' "^phone: Cannot write in $RO: Permission denied$" -- favorites remove -- Mom
PHONE_CONFIG_DIR=$RO/sub t "add where the config dir can't be created" 1 '^$' "^phone: Cannot write in $RO/sub: Permission denied$" -- favorites add -- Mom 8015550111
chmod 700 $RO; rm -rf $RO
echo "RESULT: $P passed, $F failed"
