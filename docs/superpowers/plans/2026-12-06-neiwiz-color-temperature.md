# NeiWiz Color Temperature Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a per-bulb color-temperature control to the NeiWiz panel: a thermometer button that expands the row inline with a 2200–6500 K slider and Warm/Neutral/Cool presets.

**Architecture:** The Python helper reads `temp` from `getPilot` and sends `temp` in `setPilot`, keeping its stdlib-only CLI contract. The QML model carries a `temperature` role (0 = unsupported) with the same optimistic-update, busy and revision guards used by brightness. `BulbRow` grows a second, inline control; `FullRepresentation` keeps at most one row expanded.

**Tech Stack:** Plasma 6 QML (`org.kde.plasma.components`), Python 3.11+ stdlib, `pytest`, QtQuick Test via system PySide6.

**Spec:** `docs/superpowers/specs/2026-12-06-neiwiz-color-temperature-design.md`

## Global Constraints

- Helper stays Python 3.11+ and standard-library only; no new dependencies.
- WiZ range: 2200–6500 K. Slider step: 100. Presets: 2700 (Warm), 4000 (Neutral), 6500 (Cool).
- Wire contract: `setPilot` param `temp` (Kelvin). App/helper contract: `temperature` (int, or `null` from the helper when unsupported).
- QML model sentinel: `temperature === 0` means unsupported; no control is rendered.
- Temperature follows brightness rules: only enabled when online, on, controls enabled and not busy; commit on release; presets on click; no command when the value is unchanged.
- UI copy in English; no `qsTr()` (matches existing QML).
- No new config keys, no new packaged files, no persistence of temperature.
- Verification: `.venv/bin/pytest -q`, `bash scripts/qml-test.sh`, `bash scripts/check-plasmoid.sh`, `git diff --check`.
- QML tests run with the venv's PySide6 when present; `scripts/qml-test.sh` exposes its shared libraries automatically. Without PySide6 the script exits 2.

## Review Focus

- A bulb whose `getPilot` has no `temp` shows no thermometer and the row looks exactly as before; it must never display `0 K`.
- Values outside 2200–6500, or non-numeric ones, are clamped or dropped before the wire; the UI never shows an out-of-range value.
- The temperature section is hidden and its controls are disabled when the bulb is off, offline or busy, just like brightness.
- A preset click and a slider release each send exactly one command; dragging must not emit a command per pixel.
- Only one temperature section is open at a time, and a refresh during an in-flight change must not clobber the optimistic value (existing busy/revision guard).

## File Structure

- `plasmoid/contents/helper/wizhelper.py` — state parsing, `set` action and CLI.
- `plasmoid/contents/ui/NeiWizModel.js` — temperature clamping and state normalization.
- `plasmoid/contents/ui/main.qml` — model roles, optimistic command and signal wiring.
- `plasmoid/contents/ui/BulbRow.qml` — thermometer button, inline temperature section, commits.
- `plasmoid/contents/ui/FullRepresentation.qml` — exclusive expansion state and delegate wiring.
- `tests/test_wizhelper.py`, `tests/qml/tst_model.qml`, `tests/qml/tst_bulbrow.qml`, `tests/qml/tst_fullrepresentation.qml` — tests.
- `README.md` — user-facing feature description.

---

### Task 1: Helper reports color temperature in bulb state

**Files:**
- Modify: `plasmoid/contents/helper/wizhelper.py` (`TEMP_MIN`/`TEMP_MAX` near `PORT`; new `clamp_temperature`; `parse_pilot_result`; the two offline state dicts in `query_bulb` and `query_many`)
- Test: `tests/test_wizhelper.py`

**Interfaces:**
- Consumes: nothing.
- Produces: `clamp_temperature(value: object) -> int | None`; `parse_pilot_result(...)["temperature"]`; every state row from `query_bulb`/`query_many` has a `temperature` key.

- [ ] **Step 1: Write the failing tests**

In `tests/test_wizhelper.py`, update the four parse tests:

- `test_parse_pilot_result_on`: add `"temp": 2700` to the input and `"temperature": 2700` to the expected dict.
- `test_parse_pilot_result_off_with_zero_dimming`, `test_parse_pilot_result_missing_dimming_defaults_to_100` and `test_parse_pilot_result_none_is_off`: add `"temperature": None` to the expected dict.

Add:

```python
def test_clamp_temperature_rejects_unsupported_values(helper):
    assert helper.clamp_temperature(None) is None
    assert helper.clamp_temperature("warm") is None
    assert helper.clamp_temperature(True) is None


@pytest.mark.parametrize(
    ("value", "expected"),
    [(1000, 2200), (2200, 2200), (2700, 2700), (6500, 6500), (9000, 6500), ("3000", 3000)],
)
def test_clamp_temperature_clamps_to_wiz_range(helper, value, expected):
    assert helper.clamp_temperature(value) == expected
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `.venv/bin/pytest tests/test_wizhelper.py -k "parse_pilot or clamp_temperature" -v`

Expected: FAIL with `AttributeError: module ... has no attribute 'clamp_temperature'` and `KeyError: 'temperature'`.

- [ ] **Step 3: Implement the read path**

Add beside `PORT`:

```python
TEMP_MIN = 2200
TEMP_MAX = 6500
```

Add before `parse_pilot_result`:

```python
def clamp_temperature(value: object) -> int | None:
    """Return a valid Kelvin value, or None when the bulb has no temperature."""
    if value is None or isinstance(value, bool):
        return None
    try:
        kelvin = int(round(float(value)))
    except (TypeError, ValueError, OverflowError):
        return None
    return max(TEMP_MIN, min(TEMP_MAX, kelvin))
```

`parse_pilot_result` returns `"temperature": clamp_temperature(data.get("temp"))`.

Add `"temperature": None` to the offline dicts returned by `query_bulb` (when `pilot` raises) and by `query_many` (when a query raises) so every state row has the key.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `.venv/bin/pytest tests/test_wizhelper.py -q`

Expected: PASS (the exact-dict parse tests now include the new key).

- [ ] **Step 5: Commit**

```bash
git add plasmoid/contents/helper/wizhelper.py tests/test_wizhelper.py
git commit -m "feat: report color temperature in bulb state"
```

---

### Task 2: Helper sends color temperature

**Files:**
- Modify: `plasmoid/contents/helper/wizhelper.py` (`set_bulb`, `main`)
- Test: `tests/test_wizhelper.py`

**Interfaces:**
- Consumes: `clamp_temperature(value) -> int | None` from Task 1.
- Produces: `set_bulb(..., action="temperature", value=<Kelvin>)` sends `setPilot {"state": True, "temp": <int>}`; CLI `set --temperature <K>`.

- [ ] **Step 1: Write the failing tests**

Add:

```python
@pytest.mark.parametrize(("value", "temp"), [(1000, 2200), (2700, 2700), (9000, 6500)])
def test_temperature_uses_kelvin_on_the_wire(helper, monkeypatch, value, temp):
    packets = []

    async def request(ip, method, params, **kwargs):
        packets.append((method, params))
        return {"success": True}

    monkeypatch.setattr(helper, "request_result", request)
    result = asyncio.run(helper.set_bulb("192.168.1.10", "temperature", value))
    assert result["ok"] is True
    assert packets == [("setPilot", {"state": True, "temp": temp})]


def test_temperature_requires_a_value(helper):
    result = asyncio.run(helper.set_bulb("192.168.1.10", "temperature"))
    assert result == {"ok": False, "error": "missing temperature value"}


def test_main_set_temperature_maps_kelvin(helper, monkeypatch, capsys):
    calls = []

    async def fake_set(ip, action, value=None, expected_mac=None):
        calls.append((ip, action, value))
        return {"ok": True, "ip": ip}

    monkeypatch.setattr(helper, "set_bulb", fake_set)
    code = helper.main(["set", "--ip", "192.168.1.10", "--temperature", "2700"])

    capsys.readouterr()
    assert code == 0
    assert calls == [("192.168.1.10", "temperature", 2700)]
```

In `test_queries_and_controls_a_bulb_over_udp`, keep the fake bulb in sync with the new command:

- Add `self.temperature = 4000` in `connection_made`.
- In `setPilot`, update `self.dimming` and `self.temperature` only when those keys are present (a temperature command carries no `dimming`).
- Include `"temp": self.temperature` in the `getPilot` result.
- The first exact-dict assertion adds `"temperature": 4000`.
- After it, send `temperature` 2700 through `set_bulb` and assert a second exact dict with `"temperature": 2700`.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `.venv/bin/pytest tests/test_wizhelper.py -k "temperature or queries_and_controls" -v`

Expected: FAIL — `set_bulb` returns `unknown action: temperature` and `--temperature` is an unrecognized argument.

- [ ] **Step 3: Implement the write path**

In `set_bulb`:

- Allow `"temperature"` in the action check.
- For `"temperature"`, return `{"ok": False, "error": "missing temperature value"}` when `value is None`; otherwise set `params["temp"] = clamp_temperature(value)` and return `{"ok": False, "error": "invalid temperature value"}` if that is `None`.
- Update the docstring to say power, brightness or temperature.

In `main`, add `action.add_argument("--temperature", type=int)` to the mutually exclusive group and map it:

```python
if args.on:
    action_name, value = "on", None
elif args.off:
    action_name, value = "off", None
elif args.temperature is not None:
    action_name, value = "temperature", args.temperature
else:
    action_name, value = "brightness", args.brightness
```

- [ ] **Step 4: Run the full helper suite**

Run: `.venv/bin/pytest -q`

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add plasmoid/contents/helper/wizhelper.py tests/test_wizhelper.py
git commit -m "feat: send color temperature from the helper"
```

---

### Task 3: Carry temperature through the QML model and applet

**Files:**
- Modify: `plasmoid/contents/ui/NeiWizModel.js` (`clampTemperature`, `applyState`)
- Modify: `plasmoid/contents/ui/main.qml` (`appendBulb`, `applyStates`, `setTemperature`, `runBulbCommand`, `fullRepresentation` connections)
- Modify: `plasmoid/contents/ui/FullRepresentation.qml` (add signal only)
- Test: `tests/qml/tst_model.qml`

**Interfaces:**
- Consumes: helper rows with `temperature` (int or `null`).
- Produces: `NeiWizModel.clampTemperature(value) -> number` (0 means unsupported; otherwise 2200–6500); `applyState(...)` includes `temperature`; `main.setTemperature(index, kelvin)`; `FullRepresentation.temperatureChanged(int index, int value)`.

- [ ] **Step 1: Write the failing model tests**

Add to `tests/qml/tst_model.qml`:

```qml
function test_temperature_is_clamped() {
    compare(NeiWizModel.clampTemperature(null), 0)
    compare(NeiWizModel.clampTemperature("nope"), 0)
    compare(NeiWizModel.clampTemperature(1000), 2200)
    compare(NeiWizModel.clampTemperature(2700), 2700)
    compare(NeiWizModel.clampTemperature(9000), 6500)
}

function test_state_carries_temperature() {
    const update = NeiWizModel.applyState(
        {busy: false},
        {online: true, on: true, brightness: 80, temperature: 3000}
    )
    compare(update.temperature, 3000)
}

function test_missing_temperature_means_unsupported() {
    const update = NeiWizModel.applyState(
        {busy: false},
        {online: true, on: true, brightness: 80}
    )
    compare(update.temperature, 0)
}
```

In `test_reassigned_address_marks_saved_bulb_offline`, also `compare(update.temperature, 0)`.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `bash scripts/qml-test.sh`

Expected: FAIL — `clampTemperature` is not a function; `update.temperature` is undefined.

- [ ] **Step 3: Implement the model and plumbing**

`NeiWizModel.js`, after `clampBrightness`:

```js
function clampTemperature(value) {
    if (value === null || value === undefined || value === "") {
        return 0;
    }
    const number = Math.round(Number(value));
    if (!isFinite(number)) {
        return 0;
    }
    return Math.max(2200, Math.min(6500, number));
}
```

`applyState` adds `temperature: clampTemperature(state.temperature)`; its reassigned-address return adds `temperature: 0`.

`main.qml`:

- `appendBulb`: `temperature: state ? NeiWizModel.clampTemperature(state.temperature) : 0,`
- `applyStates`: set the `temperature` property next to `brightness`.
- Add after `setBrightness`:

```js
function setTemperature(index, kelvin) {
    const value = NeiWizModel.clampTemperature(kelvin);
    if (value === 0) {
        return;
    }
    runBulbCommand(index, "temperature", value, "--temperature " + value);
}
```

- In `runBulbCommand`, extend the on-check to
  `((role === "brightness" || role === "temperature") && !item.on)`.
- In the `fullRepresentation` block add:

```js
onTemperatureChanged: function(index, value) {
    root.setTemperature(index, value);
},
```

`FullRepresentation.qml`: add `signal temperatureChanged(int index, int value)` beside `brightnessChanged`; the delegate wiring arrives in Task 5.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `bash scripts/qml-test.sh`

Expected: PASS (model tests; UI tests still pass).

- [ ] **Step 5: Commit**

```bash
git add plasmoid/contents/ui/NeiWizModel.js plasmoid/contents/ui/main.qml \
  plasmoid/contents/ui/FullRepresentation.qml tests/qml/tst_model.qml
git commit -m "feat: model color temperature state and commands"
```

---

### Task 4: Add the inline temperature control to BulbRow

**Files:**
- Modify: `plasmoid/contents/ui/BulbRow.qml`
- Test: `tests/qml/tst_bulbrow.qml`

**Interfaces:**
- Consumes: `NeiWizModel` conventions from Task 3 (`temperature` 0 = unsupported).
- Produces: properties `temperature: int` (default 0), `temperatureExpanded: bool`; signals `temperatureCommitted(int index, int value)`, `temperatureToggleRequested(string mac)`; objectNames `temperatureButton`, `temperatureSection`, `temperatureSlider`, `temperaturePreset2700`, `temperaturePreset4000`, `temperaturePreset6500`.

- [ ] **Step 1: Write the failing tests**

Add spies and tests to `tests/qml/tst_bulbrow.qml`:

```qml
Component { id: temperatureSpyComponent; SignalSpy { signalName: "temperatureCommitted" } }
Component { id: temperatureToggleSpyComponent; SignalSpy { signalName: "temperatureToggleRequested" } }

function test_temperature_button_hidden_without_support() {
    const row = createTemporaryObject(rowComponent, testCase)
    compare(findChild(row, "temperatureButton").visible, false)
}

function test_temperature_button_asks_for_toggle() {
    const row = createTemporaryObject(rowComponent, testCase,
        {temperature: 2700, isOn: true})
    const button = findChild(row, "temperatureButton")
    verify(button.visible)
    const spy = temperatureToggleSpyComponent.createObject(testCase, {target: row})
    button.clicked()
    compare(spy.count, 1)
    compare(spy.signalArguments[0][0], "aabbccddeeff")
}

function test_temperature_slider_commits_on_release() {
    const row = createTemporaryObject(rowComponent, testCase,
        {temperature: 2700, temperatureExpanded: true, isOn: true})
    const slider = findChild(row, "temperatureSlider")
    verify(slider)
    const spy = temperatureSpyComponent.createObject(testCase, {target: row})
    slider.value = 4000
    slider.moved()
    compare(spy.count, 1)
    compare(spy.signalArguments[0][0], 3)
    compare(spy.signalArguments[0][1], 4000)
}

function test_temperature_preset_commits_once() {
    const row = createTemporaryObject(rowComponent, testCase,
        {temperature: 4000, temperatureExpanded: true, isOn: true})
    const warm = findChild(row, "temperaturePreset2700")
    verify(warm)
    const spy = temperatureSpyComponent.createObject(testCase, {target: row})
    warm.clicked()
    compare(spy.count, 1)
    compare(spy.signalArguments[0][0], 3)
    compare(spy.signalArguments[0][1], 2700)
}

function test_temperature_slider_has_accessible_name() {
    const row = createTemporaryObject(rowComponent, testCase,
        {temperature: 2700, temperatureExpanded: true, isOn: true})
    compare(findChild(row, "temperatureSlider").Accessible.name,
        "Color temperature of Bulb EEFF")
}

function test_temperature_section_hidden_when_off() {
    const row = createTemporaryObject(rowComponent, testCase,
        {temperature: 2700, temperatureExpanded: true, isOn: false})
    compare(findChild(row, "temperatureSection").visible, false)
    compare(findChild(row, "temperatureButton").enabled, false)
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `bash scripts/qml-test.sh`

Expected: FAIL — `findChild` returns null for `temperatureButton`.

- [ ] **Step 3: Implement the row**

At the top of `BulbRow.qml`, add the properties and signals from the Interfaces block, plus:

```qml
function commitTemperature() {
    const committed = Math.round(temperatureSlider.value);
    if (committed !== root.temperature) {
        root.temperatureCommitted(root.rowIndex, committed);
    }
}

function commitPreset(kelvin) {
    if (root.temperature !== kelvin) {
        root.temperatureCommitted(root.rowIndex, kelvin);
    }
}
```

Turn the existing `content` RowLayout into a `ColumnLayout` (`id: content`, same anchors/margins, `spacing: 0`) whose first child is the current `RowLayout` (`id: mainRow`, `Layout.fillWidth: true`, current spacing) with the existing controls unchanged.

Insert the thermometer before the rename button:

```qml
PlasmaComponents3.ToolButton {
    id: temperatureButton
    objectName: "temperatureButton"
    Layout.alignment: Qt.AlignVCenter
    visible: root.temperature > 0
    enabled: root.controlsEnabled && root.online && root.isOn && !root.bulbBusy
    icon.name: "temperature-normal-symbolic"
    text: "Color temperature"
    display: PlasmaComponents3.AbstractButton.IconOnly
    onClicked: root.temperatureToggleRequested(root.mac)

    PlasmaComponents3.ToolTip {
        text: "Color temperature"
        visible: temperatureButton.hovered
    }
}
```

After `mainRow`, add the inline section:

```qml
ColumnLayout {
    id: temperatureSection
    objectName: "temperatureSection"
    Layout.fillWidth: true
    Layout.leftMargin: Kirigami.Units.gridUnit * 3
    spacing: 0
    visible: root.temperatureExpanded && root.temperature > 0
        && root.online && root.isOn

    RowLayout {
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing

        PlasmaComponents3.Slider {
            id: temperatureSlider
            objectName: "temperatureSlider"
            Accessible.name: "Color temperature of " + root.bulbName
            Layout.fillWidth: true
            from: 2200
            to: 6500
            stepSize: 100
            enabled: root.controlsEnabled && !root.bulbBusy
            onMoved: if (!temperatureSlider.pressed) commitTemperature()
            onPressedChanged: if (!temperatureSlider.pressed) commitTemperature()
            background: Item {
                x: temperatureSlider.leftPadding
                y: temperatureSlider.topPadding + (temperatureSlider.availableHeight - height) / 2
                width: temperatureSlider.availableWidth
                height: Kirigami.Units.smallSpacing
                Rectangle {
                    anchors.fill: parent
                    radius: height / 2
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: "#ff9a3c" }
                        GradientStop { position: 0.35; color: "#ffd6a5" }
                        GradientStop { position: 0.5; color: "#fff6e8" }
                        GradientStop { position: 0.7; color: "#d7e8ff" }
                        GradientStop { position: 1.0; color: "#9fc3ff" }
                    }
                }
            }
            Binding {
                target: temperatureSlider
                property: "value"
                value: root.temperature
                when: !temperatureSlider.pressed
                restoreMode: Binding.RestoreBindingOrValue
            }
        }

        PlasmaComponents3.Label {
            Layout.alignment: Qt.AlignVCenter
            Layout.minimumWidth: Kirigami.Units.gridUnit * 2
            horizontalAlignment: Text.AlignRight
            text: Math.round(temperatureSlider.value) + " K"
            font: Kirigami.Theme.smallFont
        }
    }

    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        PlasmaComponents3.ToolButton {
            objectName: "temperaturePreset2700"
            text: "Warm"
            display: PlasmaComponents3.AbstractButton.TextOnly
            font.bold: Math.abs(root.temperature - 2700) <= 100
            enabled: root.controlsEnabled && !root.bulbBusy
            onClicked: root.commitPreset(2700)
            Accessible.name: "Warm light for " + root.bulbName
        }
        PlasmaComponents3.ToolButton {
            objectName: "temperaturePreset4000"
            text: "Neutral"
            display: PlasmaComponents3.AbstractButton.TextOnly
            font.bold: Math.abs(root.temperature - 4000) <= 100
            enabled: root.controlsEnabled && !root.bulbBusy
            onClicked: root.commitPreset(4000)
            Accessible.name: "Neutral light for " + root.bulbName
        }
        PlasmaComponents3.ToolButton {
            objectName: "temperaturePreset6500"
            text: "Cool"
            display: PlasmaComponents3.AbstractButton.TextOnly
            font.bold: Math.abs(root.temperature - 6500) <= 100
            enabled: root.controlsEnabled && !root.bulbBusy
            onClicked: root.commitPreset(6500)
            Accessible.name: "Cool light for " + root.bulbName
        }
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `bash scripts/qml-test.sh`

Expected: PASS, including the existing brightness and rename tests.

- [ ] **Step 5: Commit**

```bash
git add plasmoid/contents/ui/BulbRow.qml tests/qml/tst_bulbrow.qml
git commit -m "feat: add inline color temperature control to bulb rows"
```

---

### Task 5: Wire the panel, expansion state, docs and full verification

**Files:**
- Modify: `plasmoid/contents/ui/FullRepresentation.qml` (state, function, delegate)
- Modify: `tests/qml/tst_fullrepresentation.qml`
- Modify: `README.md`

**Interfaces:**
- Consumes: `BulbRow.temperature`, `temperatureExpanded`, `temperatureToggleRequested`, `temperatureCommitted`; `FullRepresentation.temperatureChanged` from Task 3.
- Produces: `FullRepresentation.expandedTempMac: string`; `toggleTemperatureExpansion(mac)`; delegate wiring.

- [ ] **Step 1: Write the failing test**

Add to `tests/qml/tst_fullrepresentation.qml` (also add `temperature: 2700` to both `ListElement`s in the component):

```qml
function test_temperature_expansion_is_exclusive() {
    const panel = createTemporaryObject(fullComponent, testCase)
    panel.toggleTemperatureExpansion("aabbccddeeff")
    compare(panel.expandedTempMac, "aabbccddeeff")
    panel.toggleTemperatureExpansion("112233445566")
    compare(panel.expandedTempMac, "112233445566")
    panel.toggleTemperatureExpansion("112233445566")
    compare(panel.expandedTempMac, "")
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `bash scripts/qml-test.sh`

Expected: FAIL — `toggleTemperatureExpansion` is not a function.

- [ ] **Step 3: Implement the panel wiring**

In `FullRepresentation.qml` add:

```qml
property string expandedTempMac: ""

function toggleTemperatureExpansion(mac) {
    expandedTempMac = (mac.length > 0 && expandedTempMac !== mac) ? mac : "";
}
```

In the delegate, next to the brightness bindings:

```qml
temperature: model.temperature
temperatureExpanded: model.mac.length > 0 && root.expandedTempMac === model.mac
onTemperatureToggleRequested: function(mac) {
    root.toggleTemperatureExpansion(mac);
}
onTemperatureCommitted: function(index, value) {
    root.temperatureChanged(index, value);
}
```

`temperatureChanged` was added in Task 3 and `main.qml` already forwards it to `setTemperature`.

- [ ] **Step 4: Update README**

- Intro sentence: add “and set a warm-to-cool color temperature” after brightness.
- Usage: after the brightness bullet, add a bullet describing the thermometer button, the inline 2200–6500 K slider, Warm/Neutral/Cool presets, one row open at a time, and that bulbs without a reported temperature keep it hidden.
- Architecture: change `set: on/off/brightness` to `set: on/off/brightness/temperature`.

- [ ] **Step 5: Run every check**

Run:

```bash
.venv/bin/pytest -q
bash scripts/qml-test.sh
bash scripts/check-plasmoid.sh
git diff --check
```

Expected: all PASS. If `scripts/qml-test.sh` exits 2, put PySide6 in `.venv` (or install `python3-pyside6`) before claiming completion.

- [ ] **Step 6: Commit**

```bash
git add plasmoid/contents/ui/FullRepresentation.qml tests/qml/tst_fullrepresentation.qml README.md
git commit -m "feat: expand color temperature inline in the panel"
```
