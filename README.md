# NeiWiz

A Plasma 6 widget for discovering and controlling WiZ bulbs on your local
network from the system tray: turn them on and off, adjust their brightness and
set a warm-to-cool color temperature.

It uses no daemon, systemd service, autostart entry, or persistent listening port. The
widget launches a short-lived Python helper when it needs one, and no resident
process is left behind afterwards.

![NeiWiz panel with the color temperature control expanded](dist/neiwiz-0.3.0-preview.png)

## Requirements

- Plasma 6 (tested on Plasma 6.7.5 on Bazzite 45).
- Python 3.11 or newer. Tested with Python 3.14 and 3.15.
- `python3` available in Plasma's `PATH`. Install `iproute2` for discovery
  across multiple IPv4 interfaces.
- WiZ bulbs and the computer on the same local network, with UDP 38899 allowed.
- No `sudo` or administrator permissions required.

## Installation

Install NeiWiz from the [KDE Store](https://store.kde.org/p/2383105/): open the
widget explorer (right-click the desktop or the system tray and choose
**Add or Manage Widgets**), pick **Get New Widgets → Download New Plasma
Widgets**, search for NeiWiz and install it. The widget includes the Python
helper.

Alternatively, install the `.plasmoid` from the
[GitHub releases](https://github.com/Neikon/neiwiz/releases) with **Install
Widget From Local File**, or build and install the current checkout:

```bash
./install.sh
```

To install a specific release archive, run
`./install.sh path/to/neiwiz-0.3.0.plasmoid`. An update preserves the list of
known bulbs and their custom names. Restart the Plasma shell if the widget
was already loaded.

### Adding it to the system tray

1. Right-click the Plasma system tray.
2. Choose **Configure System Tray…**.
3. Under **System Entries**, enable **NeiWiz**.

If the widget does not appear in the list, check that the package is installed:

```bash
kpackagetool6 --type Plasma/Applet --list | grep org.neikon.neiwiz
```

## Usage

- When the panel opens, NeiWiz queries the state of the known bulbs.
- The switch turns a bulb on or off.
- The slider adjusts brightness. Dragging sends the value on release;
  keyboard and mouse-wheel changes are sent immediately.
- The thermometer button expands a color-temperature control inside the row:
  a 2200–6500 K slider and the **Warm**, **Neutral** and **Cool** presets
  (2700, 4000 and 6500 K). The slider sends on release, presets on click, and
  only one row is expanded at a time. Bulbs that cannot vary their color
  temperature keep the button hidden; if the current scene hides the value,
  the control starts at the warm end of the bulb's range.
- The pencil button renames a bulb. The name is stored only in NeiWiz, keyed by
  the bulb's MAC address in
  `${XDG_CONFIG_HOME:-$HOME/.config}/neiwiz/bulb-names.json`; it is not written
  to the bulb or the WiZ app. Leave it empty to restore the automatic
  "Bulb XXXX" name.
- **Refresh state** queries every bulb again.
- **Discover bulbs** forces a new discovery. Known bulbs
  that do not respond at that moment are kept as "Offline"; they
  are not removed from the list.
- If a bulb does not respond, it is shown dimmed as "Offline" and does not
  block the others.
- If any known IP fails, NeiWiz attempts one automatic discovery to recover
  from DHCP address changes.

State is queried only when the panel opens or when you use the buttons. Changes
made from your phone appear the next time the panel opens; there is no
real-time synchronization or periodic polling.

## Architecture

```text
Plasma (plasmashell)
└── QML Plasmoid (org.neikon.neiwiz)
    ├── Tray icon
    ├── Panel: list, switches and sliders
    ├── ExecRunner: Plasma5Support.DataSource ("executable" engine)
    ├── knownBulbs: [{ip, mac}] stored in the applet configuration
    └── names: {MAC: name} in ${XDG_CONFIG_HOME:-$HOME/.config}/neiwiz/bulb-names.json
             │
             │  one-shot command, exits after replying
             ▼
python3 <installed plasmoid>/contents/helper/wizhelper.py
    ├── discover: UDP broadcast + state query
    ├── state: query known IPs
    ├── set: on/off/brightness/temperature
    ├── names: read custom names
    └── set-name: save or clear a name
             │
             ▼
WiZ bulbs (UDP 38899)
```

The helper always writes JSON to standard output. Expected errors are returned
as `{"ok": false, "error": "..."}` with exit code 0; an unexpected exception
exits with code 1. The QML side treats exit code 127 as a missing `python3` command and shows the Python requirement.

No on/off state is stored: only the list of known bulbs (`knownBulbs`, in the
applet configuration) and custom names
(`${XDG_CONFIG_HOME:-$HOME/.config}/neiwiz/bulb-names.json`, keyed by MAC).
Names live outside the applet configuration so they survive Plasma restarts,
which can recreate the widget instance.

## Troubleshooting

### No bulbs appear

- Make sure the WiZ bulbs are on and on the same network as the computer.
- Check that the network does not isolate clients (guest Wi-Fi, a separate
  VLAN, or client isolation often blocks broadcast traffic and UDP 38899).
- Check the local firewall: WiZ uses UDP 38899.
- Try discovery manually:

```bash
python3 "${XDG_DATA_HOME:-$HOME/.local/share}/plasma/plasmoids/org.neikon.neiwiz/contents/helper/wizhelper.py" discover
```

The helper combines replies from the global broadcast and each local IPv4
interface in one scan. It uses global broadcast alone if `ip` is unavailable.

### "NeiWiz engine is missing"

Check that `python3 --version` reports Python 3.11 or newer and that Plasma can
find it in its `PATH`.

### A bulb changed IP address

NeiWiz uses the MAC address to recognize a bulb after its IP changes. If a
known bulb stops responding or a different bulb replies at its address, NeiWiz
tries discovery automatically. You can also press **Discover bulbs** in the panel.

### The names file is corrupt

If `${XDG_CONFIG_HOME:-$HOME/.config}/neiwiz/bulb-names.json` does not contain a
valid JSON object, renaming fails without touching the file. Back it up, delete
or repair it, then try again.

### Phone changes do not appear immediately

This is expected: there is no daemon or background polling. Open the panel to
refresh the state.

### The widget does not load

```bash
bash scripts/smoke-plasmoid.sh
journalctl --user --since "10 minutes ago" | grep -i neiwiz
```

## Development

```bash
# Development environment
python3 -m venv .venv
.venv/bin/pip install -r requirements-dev.txt

# Helper tests
.venv/bin/pytest -v

# Static package validation
bash scripts/check-plasmoid.sh

# QML behavior tests (requires python3-pyside6)
bash scripts/qml-test.sh

# Load the plasmoid in a real window
bash scripts/smoke-plasmoid.sh

# Check the default helper path (clean configuration)
bash scripts/default-path-check.sh

# Check that discovery preserves known bulbs
bash scripts/discover-merge-check.sh

# Installation + real discovery + smoke test
bash scripts/integration-check.sh
```

Main files:

- `plasmoid/contents/ui/main.qml`: state, persistence, icon and actions.
- `plasmoid/contents/ui/FullRepresentation.qml`: panel.
- `plasmoid/contents/ui/BulbRow.qml`: bulb row.
- `plasmoid/contents/ui/ExecRunner.qml`: bridge to the `executable` engine.
- `plasmoid/contents/helper/wizhelper.py`: discovery and control helper.
- `tests/test_wizhelper.py`: helper tests.

## Building a release

```bash
bash scripts/package-plasmoid.sh
```

The command prints the path to `dist/neiwiz-<version>.plasmoid`. Its version
comes from `plasmoid/metadata.json`. Install that archive in a clean Plasma
profile before uploading it to KDE Store under **Plasma 6 Extensions →
Plasma 6 Applets**.

## Uninstallation

```bash
./uninstall.sh
```

This removes the plasmoid and any legacy helper environment under
`${XDG_DATA_HOME:-$HOME/.local/share}/neiwiz`. It preserves the applet configuration and the names in
`${XDG_CONFIG_HOME:-$HOME/.config}/neiwiz/bulb-names.json`. To also delete the
remembered bulbs, remove the widget from the system tray and its group from
`~/.config/plasma-org.kde.plasma.desktop-appletsrc`; to delete the names, remove
`${XDG_CONFIG_HOME:-$HOME/.config}/neiwiz/bulb-names.json`.

## License

MIT. See [LICENSE](LICENSE).
