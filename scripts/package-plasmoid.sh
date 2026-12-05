#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

python3 -I - "$ROOT" "${1:-$ROOT/dist}" <<'PY'
import json
from pathlib import Path
import sys
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

root = Path(sys.argv[1])
output = Path(sys.argv[2]).resolve()
package = root / "plasmoid"
metadata = json.loads((package / "metadata.json").read_text(encoding="utf-8"))
version = metadata["KPlugin"]["Version"]
output.mkdir(parents=True, exist_ok=True)
archive = output / f"neiwiz-{version}.plasmoid"

files = [(root / "LICENSE", "LICENSE"), (package / "metadata.json", "metadata.json")]
for path in sorted((package / "contents").rglob("*")):
    relative = path.relative_to(package)
    if path.is_file() and "__pycache__" not in relative.parts and path.suffix not in {".pyc", ".pyo"}:
        files.append((path, relative.as_posix()))

with ZipFile(archive, "w") as zip_file:
    for path, name in files:
        entry = ZipInfo(name)
        entry.external_attr = 0o100644 << 16
        zip_file.writestr(entry, path.read_bytes(), compress_type=ZIP_DEFLATED)

print(archive)
PY
