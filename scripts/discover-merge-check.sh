#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_HOME="$(mktemp -d)"
TMP_DATA="$TMP_HOME/xdg-data"
LOG="$(mktemp)"
MARKER="$TMP_HOME/helper-calls"
CONFIG="$TMP_HOME/.config/plasmawindowedrc"
PID=""

cleanup() {
    if [[ -n "$PID" ]]; then
        kill "$PID" 2>/dev/null || true
        wait "$PID" 2>/dev/null || true
    fi
    rm -rf "$TMP_HOME" "$LOG"
}
trap cleanup EXIT

mkdir -p "$TMP_HOME/.config" "$TMP_HOME/.cache"
archive="$(bash "$ROOT/scripts/package-plasmoid.sh" "$TMP_HOME")"
XDG_DATA_HOME="$TMP_DATA" kpackagetool6 --type Plasma/Applet \
    --install "$archive" >/dev/null
INSTALLED="$TMP_DATA/plasma/plasmoids/org.neikon.neiwiz"

# Start the saved-state refresh in the test copy, even in a headless Qt session.
sed -i '/^    ExecRunner {/i\    Timer { interval: 400; running: true; onTriggered: root.refreshState() }' \
    "$INSTALLED/contents/ui/main.qml"

cat > "$INSTALLED/contents/helper/wizhelper.py" <<'PY'
import json
import os
import sys

args = sys.argv[1:]
with open(os.environ["NEIWIZ_TEST_MARKER"], "a", encoding="utf-8") as handle:
    handle.write(" ".join(args) + "\n")

command = args[0] if args else ""
if command == "state":
    print(json.dumps({"ok": True, "bulbs": [
        {
            "ip": "192.168.1.149",
            "online": True,
            "on": False,
            "brightness": 100,
            "mac": "444f8e318dc4",
        },
        {
            "ip": "192.168.1.228",
            "online": True,
            "on": False,
            "brightness": 100,
            "mac": "112233445566",
        },
        {
            "ip": "192.168.1.230",
            "online": True,
            "on": False,
            "brightness": 100,
            "mac": "a1b2c3d4e5f6",
        },
    ]}))
elif command == "discover":
    print(json.dumps({"ok": True, "bulbs": [
        {
            "ip": "192.168.1.149",
            "online": True,
            "on": False,
            "brightness": 100,
            "mac": "444f8e318dc4",
        },
        {
            "ip": "192.168.1.229",
            "online": True,
            "on": False,
            "brightness": 100,
            "mac": "cc408560da2c",
        },
        {
            "ip": "192.168.1.228",
            "online": True,
            "on": False,
            "brightness": 100,
            "mac": "112233445566",
        },
        {
            "ip": "192.168.1.230",
            "online": True,
            "on": False,
            "brightness": 100,
            "mac": "a1b2c3d4e5f6",
        },
    ]}))
else:
    print(json.dumps({"ok": True, "names": {}}))
PY

cat > "$CONFIG" <<'INI'
[Applets][4]
immutability=1
plugin=org.neikon.neiwiz

[Applets][4][Configuration][General]
knownBulbs=[{"ip":"192.168.1.149","mac":"444f8e318dc4"},{"ip":"192.168.1.228","mac":"cc408560da2c"},{"ip":"192.168.1.230","mac":"aabbccddeeff"}]
INI

HOME="$TMP_HOME" \
XDG_CONFIG_HOME="$TMP_HOME/.config" \
XDG_CACHE_HOME="$TMP_HOME/.cache" \
XDG_DATA_HOME="$TMP_DATA" \
NEIWIZ_TEST_MARKER="$MARKER" \
QT_FORCE_STDERR_LOGGING=1 \
plasmawindowed org.neikon.neiwiz >"$LOG" 2>&1 &
PID=$!

known=""
for _ in $(seq 1 40); do
    if [[ -f "$CONFIG" ]]; then
        known="$(python3 - "$CONFIG" <<'PY'
import sys

for line in open(sys.argv[1], encoding="utf-8"):
    if line.startswith("knownBulbs="):
        print(line.split("=", 1)[1].strip())
        break
PY
)"
        if [[ "$known" == *"192.168.1.229"* ]]; then
            break
        fi
    fi
    sleep 0.5
done

if [[ ! -f "$MARKER" ]] || ! grep -q '^state ' "$MARKER"; then
    echo "FAIL: the state of the known bulb was not queried" >&2
    cat "$LOG" >&2
    exit 1
fi

if ! grep -q '^discover$' "$MARKER"; then
    echo "FAIL: discovery was not launched after a bulb went offline" >&2
    cat "$MARKER" >&2
    exit 1
fi

python3 - "$known" <<'PY'
import json
import sys

expected = {
    "444f8e318dc4": "192.168.1.149",
    "cc408560da2c": "192.168.1.229",
    "112233445566": "192.168.1.228",
    "a1b2c3d4e5f6": "192.168.1.230",
    "aabbccddeeff": "",
}
entries = json.loads(sys.argv[1] or "[]")
actual = {entry["mac"]: entry["ip"] for entry in entries}
if actual != expected or len(entries) != len(expected):
    sys.exit(f"FAIL: discovery did not preserve and remap bulbs by MAC: {entries}")
PY

echo "OK: discovery remaps reused IPs and preserves offline bulbs"
