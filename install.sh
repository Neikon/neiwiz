#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if ! command -v kpackagetool6 >/dev/null 2>&1; then
    echo "Error: kpackagetool6 not found; is Plasma 6 installed?" >&2
    exit 1
fi

if ! python3 -I -c 'import sys; sys.exit(sys.version_info < (3, 11))'; then
    echo "Error: NeiWiz requires Python 3.11 or newer." >&2
    exit 1
fi

if [[ $# -gt 1 ]]; then
    echo "Usage: ./install.sh [neiwiz-version.plasmoid]" >&2
    exit 2
fi

if [[ $# -eq 1 ]]; then
    archive="$1"
else
    package_dir="$(mktemp -d)"
    trap 'rm -rf "$package_dir"' EXIT
    archive="$(bash "$ROOT/scripts/package-plasmoid.sh" "$package_dir")"
fi

if ! kpackagetool6 --type Plasma/Applet --upgrade "$archive" >/dev/null 2>&1; then
    kpackagetool6 --type Plasma/Applet --install "$archive" >/dev/null
fi

cat <<'EOF'
NeiWiz installed successfully.
Enable NeiWiz under Configure System Tray → System Entries.
If the widget was already loaded, restart the Plasma shell to load the update.
EOF
