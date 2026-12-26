#!/usr/bin/env python3
"""Drive `phone` interactive mode (gum) through a pseudo-terminal against the mock.

Usage: test_pty.py MODE   (run by test_pty.sh, which starts the mock)
Modes: nophone, ctrlc, contact, raw, ringing. Exit 0 if the mode's checks pass.
"""
import os, pty, re, select, subprocess, sys, time

TESTS = os.path.dirname(os.path.abspath(__file__))


def run(keys):
    pid, fd = pty.fork()
    if pid == 0:
        os.environ.update(TERM="xterm-256color", COLUMNS="100", LINES="30")
        os.execvp("phone", ["phone"])
    out = b""

    def pump(t):
        nonlocal out
        end = time.time() + t
        while time.time() < end:
            r, _, _ = select.select([fd], [], [], 0.05)
            if r:
                try:
                    out += os.read(fd, 65536)
                except OSError:
                    return
    pump(1.5)
    for k, wait in keys:
        os.write(fd, k)
        pump(wait)
    done, status = os.waitpid(pid, os.WNOHANG)
    if done == 0:
        os.kill(pid, 9)
        os.waitpid(pid, 0)
        status = None
    else:
        status = os.waitstatus_to_exitcode(status)
    text = re.sub(rb"\x1b\[[0-9;?$>]*[A-Za-z]", b"", out).decode(errors="replace")
    return status, text


def mocklog():
    return subprocess.run([sys.executable, TESTS + "/mock_telephony.py", "ctl", "GetLog"],
                          capture_output=True, text=True).stdout


def check(desc, cond, detail=""):
    print(("PASS: " if cond else "FAIL: ") + desc)
    if not cond:
        print("      " + detail.replace("\n", "|")[-600:])
    return cond


mode = sys.argv[1]
ok = True
if mode == "nophone":
    st, t = run([(b"x", 2.5)])
    ok &= check("pty: no phone -> message, waits for a key, exit 1",
                st == 1 and "No phone connected over Bluetooth" in t, "exit=%s %s" % (st, t))
elif mode == "ctrlc":
    st, t = run([(b"\x03", 2.0)])
    ok &= check("pty: Ctrl-C in the picker exits quietly, no call placed",
                st == 0 and "Dial" not in mocklog(), "exit=%s %s" % (st, mocklog()))
elif mode == "contact":
    st, t = run([(b"bob", 0.6), (b"\r", 3.0), (b"h", 2.5)])
    seen = [s for s in ("Dialling", "dialing", "alerting", "active", "Call ended") if s in t]
    log = mocklog()
    ok &= check("pty: pick contact 'bob' -> live view dialing/alerting/active, [h] hangs up",
                st == 0 and seen == ["Dialling", "dialing", "alerting", "active", "Call ended"]
                and "Dial 3855550199" in log and bool(re.search(r"^Hangup ", log, re.M)),
                "exit=%s seen=%s log=%s" % (st, seen, log))
elif mode == "raw":
    st, t = run([(b"5551234", 0.6), (b"\r", 1.5), (b"h", 2.5)])
    log = mocklog()
    ok &= check("pty: typed number with no match dials it (gum --no-strict), [h] hangs up",
                st == 0 and "Dial 5551234" in log and "Call ended" in t, "exit=%s log=%s" % (st, log))
elif mode == "ringing":
    st, t = run([(b"\r", 1.5), (b"h", 2.0)])
    log = mocklog()
    ok &= check("pty: incoming call -> choose Answer, then [h] hangs up",
                st == 0 and bool(re.search(r"^Answer ", log, re.M))
                and bool(re.search(r"^Hangup ", log, re.M)) and "Call ended" in t, "exit=%s log=%s" % (st, log))
else:
    sys.exit("unknown mode " + mode)
sys.exit(0 if ok else 1)
