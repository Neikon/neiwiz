# Stdlib-only helper (KDE Store distribution) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the `pywizlight`-based Python helper with a stdlib-only helper bundled inside the plasmoid, so the KDE Store package works with no venv, no `pip` and no `install.sh`.

**Architecture:** The WiZ protocol only needs four JSON messages over UDP 38899 (`registration`, `getPilot`, `setPilot`). The helper moves into `plasmoid/contents/helper/` and uses `socket` + `json` + `threading` from the standard library. `main.qml` runs it with the system `python3` and the path resolved from the installed package. The CLI contract stays byte-for-byte compatible, so the QML logic does not change beyond its two default paths.

**Tech Stack:** Python 3.8+ standard library, Qt 6 / Plasma 6 QML, bash test scripts, pytest.

**Spec:** `docs/superpowers/specs/2026-11-03-neiwiz-design.md` (helper contract) plus the 2026-11-09 conversation decision to drop `pywizlight`.

## Global Constraints

- The helper must import only the Python standard library. No `pywizlight`, no `click`, no `pytest` at runtime.
- It must keep the existing CLI and JSON contract: `discover`, `state --ip …`, `set --ip … (--on|--off|--brightness N)`, `names`, `set-name --mac … --name=…`.
- Expected errors return `{"ok": false, "error": "…"}` with exit code 0; unexpected exceptions exit 1.
- One-shot process: no daemon, no port left listening after exit. Discovery may bind UDP 38899 for at most `DISCOVERY_WAIT` seconds.
- `PORT = 38899`, `BULB_TIMEOUT = 2.5`, `DISCOVERY_WAIT = 2.0`, brightness stays 1..100 in the JSON and 1..255 on the wire.
- All UI and diagnostics text stays in English (the 2026-11-09 translation).
- Do not change the discovery/merge behavior of `main.qml`. It already re-discovers when any known bulb is offline.

## Review Focus

- A bulb answers discovery but its `getPilot` times out: it must appear `online: false` and keep the MAC learned from discovery.
- A bulb replies `{"error": …}` or non-JSON: it must be marked offline without raising.
- Broadcast is blocked (`SO_BROADCAST` fails, no global interface, or nothing answers): discovery returns an empty list, the CLI still prints `{"ok": true, "bulbs": []}`, and `main.qml` keeps the previous entries.
- A known IP is stale and another host refuses the port: that row is offline with its error, and the other bulbs keep their state.
- The names file is corrupt: `set-name` refuses and leaves the file untouched (regression while rewriting the module).

---

### Task 1: Stdlib-only helper with a UDP test double

**Files:**
- Create: `plasmoid/contents/helper/wizhelper.py` (moved from `helper/wizhelper.py`, then rewritten)
- Delete: `helper/wizhelper.py` (and the empty `helper/` directory)
- Modify: `tests/test_wizhelper.py`
- Modify: `scripts/check-plasmoid.sh`

**Interfaces:**
- Consumes: nothing from later tasks.
- Produces (module-level names later tasks and tests rely on):
  - `PORT: int = 38899`, `BULB_TIMEOUT: float = 2.5`, `DISCOVERY_WAIT: float = 2.0`.
  - `send_message(ip: str, payload: dict[str, Any], port: int = PORT, timeout: float = BULB_TIMEOUT) -> dict[str, Any] | None`
  - `query_bulb(ip: str, port: int = PORT, timeout: float = BULB_TIMEOUT) -> dict[str, Any]`
  - `query_many(ips: list[str], port: int = PORT) -> list[dict[str, Any]]`
  - `discover_addresses(broadcasts: list[str] | None = None, port: int = PORT, wait: float = DISCOVERY_WAIT) -> dict[str, str]` (IP → MAC)
  - `discover_bulbs(broadcasts: list[str] | None = None, port: int = PORT, wait: float = DISCOVERY_WAIT) -> list[dict[str, Any]]`
  - `set_bulb(ip: str, action: str, value: int | None = None, port: int = PORT) -> dict[str, Any]`
  - Unchanged: `safe_ip`, `safe_mac`, `percent_to_raw`, `parse_pilot_result`, `local_broadcasts`, `names_path`, `load_names`, `save_names`, `set_name`, `main`.

Protocol values to use verbatim:

| Purpose | Payload |
| --- | --- |
| discovery | `{"method":"registration","params":{"phoneMac":"AAAAAAAAAAAA","register":false,"phoneIp":"1.2.3.4","id":"1"}}` |
| state | `{"method":"getPilot","params":{}}` |
| on | `{"method":"setPilot","params":{"state":true}}` |
| off | `{"method":"setPilot","params":{"state":false}}` |
| brightness | `{"method":"setPilot","params":{"state":true,"dimming":percent_to_raw(value)}}` |

- [ ] **Step 1: Move the helper and update the test loader**

```bash
mkdir -p plasmoid/contents/helper
git mv helper/wizhelper.py plasmoid/contents/helper/wizhelper.py
rmdir helper
```

In `tests/test_wizhelper.py`, change line 14 to:

```python
HELPER_PATH = (
    Path(__file__).resolve().parents[1]
    / "plasmoid"
    / "contents"
    / "helper"
    / "wizhelper.py"
)
```

- [ ] **Step 2: Add the fake bulb fixture and the new network tests**

Add `import socket` to the test imports. Keep the existing loader fixture and pure-function tests.

Rewrite the tests that mock the old async/pywizlight API; the new helper is synchronous. Delete `test_query_many_marks_timeouts_offline`. Change these fakes to plain `def` (remove `async`) and the corresponding `asyncio.run(...)` wrappers: `test_discover_uses_global_then_local_broadcast`, `test_main_state_outputs_json`, `test_main_state_skips_invalid_saved_ips`, `test_main_set_brightness_maps_percent`, `test_main_set_on_and_off_actions`, `test_main_discover_with_no_bulbs`. Rename the discovery test to `test_discover_addresses_sends_to_every_broadcast` and assert the fake socket received both broadcast addresses. Drop the now-unused `asyncio` and `SimpleNamespace` imports.

Add to `tests/test_wizhelper.py`:

```python
class FakeBulb(threading.Thread):
    """Minimal WiZ bulb: answers getPilot/setPilot on 127.0.0.1."""

    def __init__(self, mac="aabbccddeeff", state=True, dimming=80, silent=False):
        super().__init__(daemon=True)
        self.mac = mac
        self.state = state
        self.dimming = dimming
        self.silent = silent
        self.requests = []
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.sock.settimeout(0.1)
        self.port = self.sock.getsockname()[1]
        self.stop_event = threading.Event()

    def run(self):
        while not self.stop_event.is_set():
            try:
                data, addr = self.sock.recvfrom(4096)
            except socket.timeout:
                continue
            if self.silent:
                continue
            message = json.loads(data.decode())
            self.requests.append(message)
            if message.get("method") == "getPilot":
                reply = {"method": "getPilot", "result": {
                    "mac": self.mac, "state": self.state, "dimming": self.dimming}}
            else:
                reply = {"method": "setPilot", "result": {"success": True}}
            self.sock.sendto(json.dumps(reply).encode(), addr)

    def stop(self):
        self.stop_event.set()
        self.sock.close()


@pytest.fixture
def bulb():
    server = FakeBulb()
    server.start()
    yield server
    server.stop()
```

Add these tests:

```python
def test_query_bulb_reads_state(helper, bulb):
    result = helper.query_bulb("127.0.0.1", port=bulb.port)
    assert result["online"] is True
    assert result["on"] is True
    assert result["brightness"] == 80
    assert result["mac"] == "aabbccddeeff"


def test_query_bulb_marks_silent_bulb_offline(helper):
    server = FakeBulb(silent=True)
    server.start()
    try:
        result = helper.query_bulb("127.0.0.1", port=server.port, timeout=0.2)
    finally:
        server.stop()
    assert result["online"] is False
    assert "error" in result


def test_query_many_dedupes_and_isolates_failures(helper, bulb):
    results = helper.query_many(["127.0.0.1", "127.0.0.1"], port=bulb.port)
    assert len(results) == 1
    assert results[0]["online"] is True
    dead = helper.query_many(["127.0.0.1"], port=1)
    assert dead[0]["online"] is False
    assert dead[0]["error"]


def test_set_bulb_sends_setpilot(helper, bulb):
    assert helper.set_bulb("127.0.0.1", "on", port=bulb.port)["ok"] is True
    assert bulb.requests[-1]["params"]["state"] is True
    helper.set_bulb("127.0.0.1", "off", port=bulb.port)
    assert bulb.requests[-1]["params"]["state"] is False
    helper.set_bulb("127.0.0.1", "brightness", 50, port=bulb.port)
    assert bulb.requests[-1]["params"] == {"state": True, "dimming": 128}


def test_discover_addresses_skips_invalid_replies(helper, monkeypatch):
    replies = [
        (b'{"result":{"mac":"AABBCCDDEEFF"}}', ("10.0.0.2", 38899)),
        (b"not json", ("10.0.0.3", 38899)),
        (b'{"result":{"mac":"112233445566"}}', ("10.0.0.2", 38899)),
    ]

    class FakeSocket:
        def __init__(self):
            self.sent = []

        def setsockopt(self, *args):
            pass

        def bind(self, *args):
            pass

        def settimeout(self, *args):
            pass

        def sendto(self, data, address):
            self.sent.append(address)

        def recvfrom(self, size):
            if not replies:
                raise socket.timeout
            return replies.pop(0)

        def close(self):
            pass

    fake = FakeSocket()
    monkeypatch.setattr(helper, "_open_discovery_socket", lambda port: fake)
    found = helper.discover_addresses(
        broadcasts=["255.255.255.255", "192.168.1.255"], wait=0)
    assert found == {"10.0.0.2": "aabbccddeeff"}
    assert fake.sent == [
        ("255.255.255.255", helper.PORT),
        ("192.168.1.255", helper.PORT),
    ]


def test_helper_uses_only_the_standard_library(helper):
    source = HELPER_PATH.read_text(encoding="utf-8")
    assert "pywizlight" not in source
```

`bulb.requests` records decoded JSON, so `setPilot` params can be asserted exactly. `percent_to_raw(50) == 128` is the existing rounding rule.

- [ ] **Step 3: Run the new tests to verify they fail**

Run: `.venv/bin/python -m pytest tests/test_wizhelper.py -q`
Expected: FAIL — the rewritten module is still the `pywizlight` one, so `query_bulb()` rejects the `port` keyword and `discover_addresses` does not exist.

- [ ] **Step 4: Rewrite `plasmoid/contents/helper/wizhelper.py`**

Keep the existing pure helpers and name-file code unchanged. Replace the `pywizlight` imports and the network functions with:

- `send_message`: create `AF_INET`/`SOCK_DGRAM`, `settimeout(timeout)`, `connect((ip, port))`, `send(json.dumps(payload).encode())`, `recv(4096)`, return `json.loads(...)` or `None` on any `OSError`/`ValueError`.
- `query_bulb`: call `send_message(ip, {"method": "getPilot", "params": {}}, port, timeout)`. If the reply has a `result` dict, return `{"ip": ip, "online": True, **parse_pilot_result(reply["result"])}`. Otherwise return `{"ip": ip, "online": False, "on": False, "brightness": 100, "mac": None, "error": …}` using `_error_text(exc)`; on a missing `result`, use `"no result in reply"`.
- `query_many`: deduplicate valid IPs, run `query_bulb` in a `ThreadPoolExecutor(max_workers=max(1, len(ips)))`, return results in input order.
- `_open_discovery_socket(port)`: create the socket, set `SO_BROADCAST` and `SO_REUSEADDR`, `bind(("", port))`, `settimeout(0.1)`, return it.
- `discover_addresses`: default `broadcasts` to `[GLOBAL_BROADCAST] + local_broadcasts()` deduplicated. Send the registration payload to every broadcast address **at least once**, then every 0.5 s until `wait` seconds elapse, draining replies with `recvfrom` in between; treat `socket.timeout`/`OSError` as "nothing left". Build `{ip: mac}` with `safe_ip`/`safe_mac`; later replies for the same IP overwrite earlier ones. Unlike the old `pywizlight` loop, it queries every broadcast address, not just until the first one answers.
- `discover_bulbs`: `addresses = discover_addresses(...)`; return `[]` when empty; otherwise `states = query_many(list(addresses), port=port)` and fill `state["mac"]` from `addresses[state["ip"]]` when the state has no MAC.
- `set_bulb`: build the payload from the table above, call `send_message`, and return `{"ok": True, "ip": ip}` when the reply contains `result`, or `{"ok": False, "error": …}` otherwise.

`_emit` and `main` keep their signatures and call the synchronous helpers directly (no `asyncio.run`). `main` passes no `port` (production default 38899).

- [ ] **Step 5: Run the helper tests**

Run: `.venv/bin/python -m pytest tests/test_wizhelper.py -q`
Expected: PASS (all previous pure/name tests plus the six new ones).

- [ ] **Step 6: Add the package checks to `scripts/check-plasmoid.sh`**

After the existing `missing` list, add:

```python
    "plasmoid/contents/helper/wizhelper.py",
```

After reading `main_qml`, add:

```python
helper_path = root / "plasmoid" / "contents" / "helper" / "wizhelper.py"
helper_source = helper_path.read_text(encoding="utf-8")
if "pywizlight" in helper_source:
    sys.exit("the helper must not import pywizlight")
for token in ("discover_addresses", "query_many", "set_bulb"):
    if token not in helper_source:
        sys.exit(f"helper does not contain {token}")
```

- [ ] **Step 7: Run the package check**

Run: `bash scripts/check-plasmoid.sh`
Expected: `OK: plasmoid package is valid`.

- [ ] **Step 8: Commit**

```bash
git add -A
git commit -m "refactor: rewrite the helper with the Python standard library"
```

---

### Task 2: Run the bundled helper by default

**Files:**
- Modify: `plasmoid/contents/ui/main.qml:16-19`
- Modify: `scripts/default-path-check.sh`
- Modify: `scripts/discover-merge-check.sh`

**Interfaces:**
- Consumes: `plasmoid/contents/helper/wizhelper.py` from Task 1.
- Produces: `defaultHelperCommand == "python3"` and `defaultHelperScript == <installed package>/contents/helper/wizhelper.py`.

- [ ] **Step 1: Update the default-path check to expect the bundled helper**

In `scripts/default-path-check.sh`, delete the venv lines (20-21) and the `$TMP_DATA/neiwiz/wizhelper.py` heredoc (23-32). Keep the temp directories with:

```bash
mkdir -p "$TMP_HOME/.config" "$TMP_HOME/.cache"
```

After the `kpackagetool6 --install` line, overwrite the installed helper with the marker script:

```bash
INSTALLED="$TMP_DATA/plasma/plasmoids/org.neikon.neiwiz/contents/helper/wizhelper.py"
cat > "$INSTALLED" <<'PY'
import json
import os
import sys

with open(os.environ["NEIWIZ_TEST_MARKER"], "a", encoding="utf-8") as handle:
    handle.write(" ".join(sys.argv[1:]) + "\n")

print(json.dumps({"ok": True, "bulbs": []}))
PY
```

Replace the final echo with:

```bash
echo "OK: the bundled helper runs with the default python3"
```

- [ ] **Step 2: Run it to verify it fails**

Run: `bash scripts/default-path-check.sh`
Expected: FAIL — `the helper was not run with discover`, because `main.qml` still points at the old venv path.

- [ ] **Step 3: Change the defaults in `main.qml`**

Replace lines 16-19 with:

```qml
    readonly property string defaultHelperCommand: "python3"
    readonly property string defaultHelperScript:
        toLocalPath(Qt.resolvedUrl("../helper/wizhelper.py"))
```

`toLocalPath` already strips `file://`, and `helperCommandLine` still passes both through `expandPath`/`shellQuote`.

- [ ] **Step 4: Run it to verify it passes**

Run: `bash scripts/default-path-check.sh`
Expected: `OK: the bundled helper runs with the default python3`.

- [ ] **Step 5: Apply the same installation override to `scripts/discover-merge-check.sh`**

Delete its venv setup (lines 21-22) and its fake helper heredoc (lines 30-58); keep `mkdir -p "$TMP_HOME/.config" "$TMP_HOME/.cache"`. After `kpackagetool6`, overwrite `$TMP_DATA/plasma/plasmoids/org.neikon.neiwiz/contents/helper/wizhelper.py` with the same fake. Keep the config and assertions unchanged.

- [ ] **Step 6: Run both integration scripts**

```bash
bash scripts/discover-merge-check.sh
bash scripts/qml-test.sh
```

Expected: `OK: discovery re-maps a bulb whose IP changed` and `20 passed, 0 failed`.

- [ ] **Step 7: Commit**

```bash
git add plasmoid/contents/ui/main.qml scripts/default-path-check.sh scripts/discover-merge-check.sh
git commit -m "feat: run the helper bundled in the plasmoid package"
```

---

### Task 3: Drop the venv and the installer dependency

**Files:**
- Modify: `install.sh`
- Modify: `uninstall.sh`
- Modify: `requirements-dev.txt`
- Delete: `requirements.txt`
- Modify: `scripts/integration-check.sh`
- Modify: `README.md`

**Interfaces:**
- Consumes: Tasks 1 and 2.
- Produces: `install.sh` only runs `kpackagetool6`; no `.venv`, no `uv`, no `pip`. Users need `python3` in `PATH` only.

- [ ] **Step 1: Reduce `install.sh`**

Keep `set -euo pipefail`, `ROOT`, `fail`, the `kpackagetool6` check and the upgrade/install block. Delete everything about `DATA_DIR`, `VENV`, `HELPER`, `create_venv`, `install_python_deps` and `command -v uv`. Final message:

```bash
cat <<'EOF'
NeiWiz installed successfully.

Add it to the system tray:
  1. Right-click the Plasma tray.
  2. Choose “Configure System Tray…”.
  3. Under “System Entries”, enable NeiWiz.

To update, run ./install.sh again.
Requirements: Plasma 6 and python3 in PATH.
EOF
```

- [ ] **Step 2: Keep `uninstall.sh` tidy but migration-safe**

Keep the plasmoid removal and the message. Replace the `rm -rf "$DATA_DIR"` block with a legacy cleanup that only removes the old environment if it exists:

```bash
LEGACY_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/neiwiz"
if [[ -d "$LEGACY_DIR" ]]; then
    rm -rf "$LEGACY_DIR"
    printf '%s\n' "Removed the legacy helper environment: $LEGACY_DIR"
fi
```

- [ ] **Step 3: Trim the requirements**

Delete `requirements.txt`. Make `requirements-dev.txt` exactly:

```
pytest>=8
```

- [ ] **Step 4: Update `scripts/integration-check.sh`**

Replace the `json="$(...venv/bin/python ... discover)"` line with:

```bash
json="$(python3 "$ROOT/plasmoid/contents/helper/wizhelper.py" discover)"
```

Delete the now-unused `DATA_DIR` variable at the top. Keep the rest.

- [ ] **Step 5: Update `README.md`**

- Requirements: Plasma 6, Python 3.8+ in `PATH`, UDP 38899. Remove `uv`, venv and "Python 3.11 or newer".
- Installation: `./install.sh` only installs the plasmoid; mention it can also be installed from the KDE Store / **Get New Widgets**.
- Architecture diagram: replace the venv path with `<plasmoid package>/contents/helper/wizhelper.py` and the `python3` command.
- Troubleshooting: update the manual discovery command to the bundled path; delete the "Very new Python versions" section; reword "engine is missing" as "`python3` or the bundled helper is missing"; replace the "tries the global broadcast first … until it finds bulbs" sentence with "sends the registration to every broadcast address".
- Development: `python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt` stays, but note the helper has no runtime dependencies.
- Main files: `plasmoid/contents/helper/wizhelper.py`.

- [ ] **Step 6: Verify the whole suite**

```bash
bash scripts/check-plasmoid.sh
.venv/bin/python -m pytest -q
bash scripts/qml-test.sh
bash scripts/default-path-check.sh
bash scripts/discover-merge-check.sh
```

Expected: `OK: plasmoid package is valid`, all pytest tests pass (`55 passed` expected), `20 passed, 0 failed`, `OK: the bundled helper runs with the default python3`, `OK: discovery re-maps a bulb whose IP changed`.

- [ ] **Step 7: Commit**

```bash
git add install.sh uninstall.sh requirements-dev.txt requirements.txt scripts/integration-check.sh README.md
git commit -m "chore: drop the venv and make the plasmoid self-contained"
```

---

## Manual store check (after Task 3)

1. Copy only `plasmoid/` into a `.plasmoid` zip (`cd plasmoid && zip -r ../neiwiz.plasmoid .`).
2. In a clean `XDG_DATA_HOME`, install it with `kpackagetool6 --type Plasma/Applet --install neiwiz.plasmoid` and add the widget to the tray **without running `install.sh`**.
3. Confirm it discovers and controls a bulb, and that renaming still writes `~/.config/neiwiz/bulb-names.json`.
4. Confirm `python3` absent: temporarily point `helperCommand` to `/nonexistent` in the applet settings and check the panel shows the "engine is missing" message.
