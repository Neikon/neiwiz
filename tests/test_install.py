import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[1]


def test_release_contains_a_standalone_helper(tmp_path):
    source_metadata = json.loads((ROOT / "plasmoid" / "metadata.json").read_text(encoding="utf-8"))
    version = source_metadata["KPlugin"]["Version"]
    archive = Path(subprocess.check_output(
        ["bash", str(ROOT / "scripts/package-plasmoid.sh"), str(tmp_path)],
        text=True,
    ).strip())
    assert archive.name == f"neiwiz-{version}.plasmoid"
    with ZipFile(archive) as package:
        metadata = json.loads(package.read("metadata.json"))
        assert metadata["KPlugin"]["Id"] == "org.neikon.neiwiz"
        assert metadata["KPlugin"]["Version"] == version
        assert package.read("LICENSE") == (ROOT / "LICENSE").read_bytes()
        assert "contents/ui/main.qml" in package.namelist()
        assert not any("__pycache__" in name for name in package.namelist())
        helper = package.extract("contents/helper/wizhelper.py", tmp_path)

    output = subprocess.check_output(
        [sys.executable, "-I", "-S", helper, "names"],
        env={**os.environ, "XDG_CONFIG_HOME": str(tmp_path / "config")},
        text=True,
    )
    assert json.loads(output) == {"ok": True, "names": {}}


def test_local_installer_installs_the_same_package_format(tmp_path):
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    for command in ("bash", "cat", "dirname", "mktemp", "rm"):
        (bin_dir / command).symlink_to(shutil.which(command))
    (bin_dir / "python3").symlink_to(sys.executable)
    package_tool = bin_dir / "kpackagetool6"
    package_tool.write_text(
        '#!/bin/sh\n[ "$3" = "--install" ] || exit 1\n'
        'python3 -c \'from zipfile import ZipFile; import sys; '
        'assert "contents/helper/wizhelper.py" in ZipFile(sys.argv[1]).namelist()\' "$4"\n',
        encoding="utf-8",
    )
    package_tool.chmod(0o755)
    data_dir = tmp_path / "data"
    result = subprocess.run(
        ["/bin/bash", str(ROOT / "install.sh")],
        env={**os.environ, "PATH": str(bin_dir), "XDG_DATA_HOME": str(data_dir)},
        capture_output=True,
        text=True,
    )

    assert result.returncode == 0, result.stderr
    assert not (data_dir / "neiwiz").exists()
