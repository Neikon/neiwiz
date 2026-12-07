# NeiWiz

- Version: 0.3.0
- Category: Plasma 6 Extensions → Plasma 6 Applets
- License: MIT
- Source: https://github.com/Neikon/neiwiz
- Package: neiwiz-0.3.0.plasmoid
- Preview: neiwiz-0.2.0-preview.png

## Description

Discover and control WiZ lights from the Plasma system tray. Turn lights on or off, adjust brightness, set a warm-to-cool color temperature, and give each light a custom name. NeiWiz keeps known bulbs in the list when they go offline and can rediscover them if their addresses change.

After installing, open Configure System Tray → System Entries and enable NeiWiz. Requires Plasma 6, Python 3.11 or newer available as `python3`, and WiZ bulbs on the same local network. The Python helper is included in the widget. Install `iproute2` for discovery across multiple IPv4 interfaces.

## What's new in 0.3.0

Per-bulb color temperature: a thermometer button expands the row with a 2200–6500 K slider and Warm, Neutral and Cool presets, one row at a time. Bulbs that support tunable white are detected from the bulb model, so the control still appears when the current scene hides the temperature. The section always starts collapsed when the panel opens.
