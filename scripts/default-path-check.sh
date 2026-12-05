#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_HOME="$(mktemp -d)"
TMP_DATA="$TMP_HOME/xdg-data"
LOG="$(mktemp)"
MARKER="$TMP_HOME/helper-called"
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

cat > "$INSTALLED/contents/helper/wizhelper.py" <<'PY'
import json
import os
import sys

with open(os.environ["NEIWIZ_TEST_MARKER"], "a", encoding="utf-8") as handle:
    handle.write(" ".join(sys.argv[1:]) + "\n")

print(json.dumps({"ok": True, "names": {}}))
PY

HOME="$TMP_HOME" \
XDG_CONFIG_HOME="$TMP_HOME/.config" \
XDG_CACHE_HOME="$TMP_HOME/.cache" \
XDG_DATA_HOME="$TMP_DATA" \
NEIWIZ_TEST_MARKER="$MARKER" \
QT_FORCE_STDERR_LOGGING=1 \
QT_LOGGING_RULES="qml.debug=true" \
plasmawindowed org.neikon.neiwiz >"$LOG" 2>&1 &
PID=$!

found=0
for _ in $(seq 1 40); do
    if [[ -f "$MARKER" ]] && grep -qx 'names' "$MARKER"; then
        found=1
        break
    fi
    sleep 0.5
done

if [[ "$found" -ne 1 ]]; then
    echo "FAIL: the bundled helper was not run at startup; calls:" >&2
    cat "$LOG" >&2
    if [[ -f "$MARKER" ]]; then
        cat "$MARKER" >&2
    fi
    exit 1
fi

echo "OK: the archived widget runs its bundled helper without install.sh"
