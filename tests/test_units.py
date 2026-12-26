#!/usr/bin/env python3
"""Unit tests: number normalisation/matching, vCard/TSV parsing, contact lookup, recents."""
import atexit, os, shutil, sys, tempfile, importlib.machinery, importlib.util
sys.dont_write_bytecode = True
TESTS = os.path.dirname(os.path.abspath(__file__))
PHONE_BIN = os.environ.get("PHONE_BIN") or os.path.join(os.path.dirname(TESTS), "bin", "phone")
WORK = tempfile.mkdtemp(prefix="omarchy-phone-units.")
atexit.register(shutil.rmtree, WORK, True)
os.environ["PHONE_CONFIG_DIR"] = TESTS + "/fixtures"; os.environ["PHONE_STATE_DIR"] = WORK + "/state"
loader = importlib.machinery.SourceFileLoader("phone", PHONE_BIN)
spec = importlib.util.spec_from_loader("phone", loader); ph = importlib.util.module_from_spec(spec); loader.exec_module(ph)
fails = 0
CHECKS = 0
def check(desc, got, want):
    global fails, CHECKS
    CHECKS += 1
    ok = got == want; fails += not ok
    print(("PASS" if ok else "FAIL"), desc, "->", repr(got), "" if ok else "(want %r)" % (want,))
N = ph.normalize_number
check("norm +1 (801) 555-0100", N("+1 (801) 555-0100"), "+18015550100")
check("norm 801.555.0100", N("801.555.0100"), "8015550100")
check("norm *86#", N(" *86# "), "*86#")
check("norm inner + dropped", N("1+2"), "12")
check("norm tel:", N("tel:+1-415-555-0123"), "+14155550123")
check("looks num '+1 (801) 555-0100'", ph.looks_like_number("+1 (801) 555-0100"), True)
check("looks num 'alice'", ph.looks_like_number("alice"), False)
check("looks num '*86'", ph.looks_like_number("*86"), True)
M = ph.numbers_match
check("match +1 801 555 0100 ~ 8015550100", M("+1 801 555 0100", "8015550100"), True)
check("match 0044.. vs +44..", M("+44 20 7946 0958", "00442079460958"), True)
check("no match diff", M("8015550100", "8015550101"), False)
check("short exact 611", M("611", "611"), True)
check("short vs long", M("0100", "8015550100"), False)
check("star codes", M("*86", "*86"), True)
cs = ph.parse_vcf(open(TESTS + "/fixtures/contacts.vcf").read())
for c in cs: print("   vcf:", c)
check("vcf count", len(cs), 6)
check("alice mobile grouped label", [c["label"] for c in cs if c["number"].startswith("+1 (801)")], ["mobile"])
check("alice home", [c["label"] for c in cs if c["number"] == "801.555.0101"], ["home"])
check("folded name", [c["name"] for c in cs if "7946" in c["number"]], ["Carol Smith-Jones"])
check("folded number", [N(c["number"]) for c in cs if "Carol" in c["name"]], ["+442079460958"])
check("N fallback + tel: uri", [(c["name"], c["number"], c["label"]) for c in cs if "Dan" in c["name"]], [("Dan Nguyen", "+1-415-555-0123", "iphone")])
check("escaped comma", [c["name"] for c in cs if "Pizza" in c["name"]], ["Pizza, Inc."])
check("tsv", ph.parse_tsv(open(TESTS + "/fixtures/contacts.tsv").read()), [{"name":"Voicemail","number":"*86","label":""},{"name":"Dentist","number":"801 555 0142","label":""}])
check("caller lookup", ph.contact_name_for("8015550100"), "Alice Anderson")
check("caller lookup intl", ph.contact_name_for("+1 385-555-0199"), "Bob Smith")
check("resolve alice (prefers mobile)", ph.resolve_contact("alice"), ("Alice Anderson", "+18015550100"))
check("resolve dentist (tsv)", ph.resolve_contact("DENT"), ("Dentist", "8015550142"))
for q in ("smith", "zzz"):
    try: ph.resolve_contact(q); check("resolve %s raises" % q, False, True)
    except ph.PhoneError as e: check("resolve %s raises: %s" % (q, e), True, True)
check("clean tones", ph.clean_tones("12 3#"), "123#")
# recents
shutil.rmtree(WORK + "/state", ignore_errors=True)
for i in range(60): ph.record_recent("801555%04d" % i, "out")
ph.record_recent("+1 801-555-0005", "in", "X")
r = ph.load_recents()
check("recents cap", len(r), 50)
check("recents most recent first + dedupe", (r[0]["number"], sum(1 for e in r if e["number"].endswith("0005"))), ("+18015550005", 1))
print("RESULT: %d passed, %d failed" % (CHECKS - fails, fails))
sys.exit(1 if fails else 0)
