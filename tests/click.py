#!/usr/bin/env python3
# Simulate clicking a button on the newest actionable notification, parsing
# --action/--with exactly like omarchy-notification-send does, and run the argv.
import json, os, subprocess, sys
label = sys.argv[1]
nth = int(sys.argv[2]) if len(sys.argv) > 2 else 1   # 1 = newest actionable card
rows = [json.loads(l) for l in open(os.path.join(os.environ["STUB_DIR"], "notify.jsonl"))]
row = [r for r in rows if r[0] == "send" and "--action" in r][-nth]
args = row[row.index("--action"):]
actions, withargs, i = [], [], 0
while i < len(args):
    if args[i] == "--action":
        lab, words = args[i + 1], []
        i += 2
        while i < len(args) and args[i] not in ("--action", "--with", "--exec"):
            words.append(args[i]); i += 1
        actions.append((lab, words))
    elif args[i] == "--with":
        withargs = args[i + 1:]; break
    else:
        i += 1
argv = dict(actions)[label] + withargs
print("click", label, "->", argv)
r = subprocess.run(argv, capture_output=True, text=True)
print("rc", r.returncode, (r.stdout + r.stderr).strip())
