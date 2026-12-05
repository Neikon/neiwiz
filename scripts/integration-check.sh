#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
for script in install.sh uninstall.sh; do
    if [[ ! -f "$ROOT/$script" ]]; then
        echo "FAIL: missing $script" >&2
        exit 1
    fi
    bash -n "$ROOT/$script"
done

bash "$ROOT/install.sh"

json="$(python3 "$ROOT/plasmoid/contents/helper/wizhelper.py" discover)"
printf '%s\n' "$json" | python3 -c '
import json
import sys

payload = json.load(sys.stdin)
if payload.get("ok") is not True:
    raise SystemExit("FAIL: discover did not return ok=true: %r" % (payload,))

bulbs = payload.get("bulbs") or []
print("Bulbs discovered: %d" % len(bulbs))
for bulb in bulbs:
    state = "on" if bulb.get("on") else "off"
    print("  - %s (%s, %s)" % (bulb.get("ip"), bulb.get("mac", "?"), state))
'

bash "$ROOT/scripts/smoke-plasmoid.sh"
bash "$ROOT/scripts/default-path-check.sh"
bash "$ROOT/scripts/discover-merge-check.sh"
