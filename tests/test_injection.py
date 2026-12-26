#!/usr/bin/env python3
"""Option injection: hostile caller names/numbers through the real
omarchy-notification-send, with a fake `busctl` that logs the Notify call."""
import sys; sys.dont_write_bytecode = True
import atexit, importlib.machinery, importlib.util, json, os, re, shutil, subprocess, tempfile
TESTS = os.path.dirname(os.path.abspath(__file__))
PHONE_BIN = os.environ.get("PHONE_BIN") or os.path.join(os.path.dirname(TESTS), "bin", "phone")
WORK = tempfile.mkdtemp(prefix="omarchy-phone-inj.")
atexit.register(shutil.rmtree, WORK, True)
os.environ["PHONE_CONFIG_DIR"] = WORK + "/cfg"; os.environ["PHONE_STATE_DIR"] = WORK + "/state"
loader = importlib.machinery.SourceFileLoader("phone", PHONE_BIN)
spec = importlib.util.spec_from_loader("phone", loader); ph = importlib.util.module_from_spec(spec); loader.exec_module(ph)
SEND = shutil.which("omarchy-notification-send") or "/usr/share/omarchy/bin/omarchy-notification-send"
if not os.access(SEND, os.X_OK):
    print("SKIP: omarchy-notification-send not found")
    print("RESULT: 0 passed, 0 failed")
    sys.exit(0)
FLAGS = ["--exec", "--action", "--with", "-u", "-g", "-i", "--image", "--app-name", "-t", "-r",
         "--replace-id=5", "--expire-time=1", "--urgency=low", "--image=/etc/passwd", "--help", "-50"]
P = F = 0
def run(argv):
    log = tempfile.mktemp(dir=WORK)
    env = dict(os.environ, PATH=TESTS + "/fakebin:" + os.environ["PATH"], BUSCTL_LOG=log)
    r = subprocess.run([SEND] + argv, env=env, capture_output=True, text=True)
    text = open(log).read() if os.path.exists(log) else ""
    if os.path.exists(log): os.unlink(log)
    args = re.findall(r"ARG\[(.*?)\]\n(?=ARG\[|\Z)", text, re.S)
    return r, args
def parse(args):
    i = args.index("susssasa{sv}i") + 1
    app, rid, icon, summary, body, nact, nh = args[i:i + 7]
    hints, j = {}, i + 7
    for _ in range(int(nh)):
        hints[args[j]] = (args[j + 1], args[j + 2]); j += 3
    return dict(app=app, rid=rid, summary=summary, body=body, nact=nact, hints=hints, timeout=args[j])
def check(desc, cond, detail=""):
    global P, F
    if cond: P += 1
    else: F += 1; print("FAIL:", desc, detail)
for flag in FLAGS:
    for role, call in (("name", {"path": "/org/pipewire/Telephony/ag1/call1", "number": "8015550100", "name": flag, "contact": None}),
                       ("number", {"path": "/org/pipewire/Telephony/ag1/call1", "number": flag, "name": "", "contact": None})):
        desc = "%s as caller %s" % (flag, role)
        argv = ph.ringing_argv(call, ph.HEADLINE_INCOMING)
        body = ph.caller_description(call)
        r, args = run(argv)
        ok = r.returncode == 0 and "susssasa{sv}i" in args
        check(desc + ": exit 0 and Notify sent", ok, r.stderr)
        if not ok: continue
        n = parse(args)
        acts = json.loads(n["hints"]["omarchy-actions"][1])
        num = ph.normalize_number(call["number"])
        want_acts = [{"label": "Ignore", "argv": ["/usr/bin/true", "--call", call["path"], "--expect-number=" + num]},
                     {"label": "Answer", "argv": [ph.SELF_PATH, "answer", "--notify-errors", "--call", call["path"], "--expect-number=" + num]},
                     {"label": "Decline", "argv": [ph.SELF_PATH, "decline", "--notify-errors", "--call", call["path"], "--expect-number=" + num]}]
        check(desc + ": body is the literal 'From: ...' text", n["body"] == body and body.startswith("From: "), n["body"])
        check(desc + ": summary fixed", n["summary"] == "Incoming call", n["summary"])
        check(desc + ": app default omarchy-action", n["app"] == "omarchy-action", n["app"])
        check(desc + ": replaces_id 0, timeout -1", n["rid"] == "0" and n["timeout"] == "-1", (n["rid"], n["timeout"]))
        check(desc + ": urgency critical", n["hints"].get("urgency") == ("y", "2"), n["hints"].get("urgency"))
        check(desc + ": exactly the 3 expected actions", acts == want_acts, json.dumps(acts))
        check(desc + ": card click = Ignore", json.loads(n["hints"]["omarchy-exec-argv"][1]) == want_acts[0]["argv"])
        check(desc + ": hint set exactly as expected",
              set(n["hints"]) == {"urgency", "omarchy-glyph", "transient", "omarchy-sticky", "omarchy-actions", "omarchy-exec-argv"}, sorted(n["hints"]))
        # missed-call card with the same hostile data
        r, args = run(ph.missed_argv(call))
        ok = r.returncode == 0 and "susssasa{sv}i" in args
        check(desc + ": missed card exit 0", ok, r.stderr)
        if ok:
            n = parse(args)
            check(desc + ": missed card fields", n["app"] == "Phone" and n["summary"] == "Missed call" and n["body"] == body
                  and n["hints"].get("urgency") == ("y", "1") and set(n["hints"]) == {"urgency", "omarchy-glyph"}, n)
    # error card with the flag as the message
    r, args = run(ph.error_argv("Phone: answer failed", flag))
    ok = r.returncode == 0 and "susssasa{sv}i" in args
    check(flag + " as error text: exit 0", ok, r.stderr)
    if ok:
        n = parse(args)
        check(flag + " as error text: fields", n["summary"] == "Phone: answer failed" and n["body"] == "Error: " + flag
              and set(n["hints"]) == {"urgency", "omarchy-glyph"}, n)
print("RESULT: %d passed, %d failed (%d flags as caller name and number; ringing, missed and error cards)" % (P, F, len(FLAGS)))
sys.exit(1 if F else 0)
