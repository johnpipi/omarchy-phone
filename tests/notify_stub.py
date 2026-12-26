#!/usr/bin/env python3
# Stub for omarchy-notification-send / -dismiss: logs exact argv as one JSON line.
import json, os, sys
kind = os.environ.get("STUB_KIND", "send")
with open(os.path.join(os.environ["STUB_DIR"], "notify.jsonl"), "a") as f:
    f.write(json.dumps([kind] + sys.argv[1:]) + "\n")
if kind == "send" and "-p" in sys.argv[1:]:
    print(4242)
