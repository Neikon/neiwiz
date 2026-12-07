#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

PYTHON="python3"
VENV_PYTHON="$ROOT/.venv/bin/python3"
if [ -x "$VENV_PYTHON" ]; then
    # A distro-built PySide6 keeps its shared libs beside the Python modules.
    VENV_SITE="$("$VENV_PYTHON" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')"
    export LD_LIBRARY_PATH="$VENV_SITE${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    if "$VENV_PYTHON" -c 'import PySide6.QtQuickTest' >/dev/null 2>&1; then
        PYTHON="$VENV_PYTHON"
    fi
fi

if ! "$PYTHON" -c 'import PySide6.QtQuickTest' >/dev/null 2>&1; then
    echo "FAIL: PySide6 QML modules are missing (python3-pyside6 or PySide6 in .venv)." >&2
    exit 2
fi

QT_QPA_PLATFORM=offscreen "$PYTHON" - "$ROOT" <<'PY'
import sys
from pathlib import Path
from PySide6.QtQuickTest import QUICK_TEST_MAIN

root = Path(sys.argv[1])
raise SystemExit(QUICK_TEST_MAIN("neiwiz", [sys.argv[0]], str(root / "tests" / "qml")))
PY
