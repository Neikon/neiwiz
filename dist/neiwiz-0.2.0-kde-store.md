# NeiWiz

- Version: 0.2.0
- Category: Plasma 6 Extensions → Plasma 6 Applets
- License: MIT
- Source: https://github.com/Neikon/neiwiz
- Package: neiwiz-0.2.0.plasmoid
- Preview: neiwiz-0.2.0-preview.png

## Description

Discover and control WiZ lights from the Plasma system tray. Turn lights on or off, adjust brightness, and give each light a custom name. NeiWiz keeps known bulbs in the list when they go offline and can rediscover them if their addresses change.

After installing, open Configure System Tray → System Entries and enable NeiWiz. Requires Plasma 6, Python 3.11 or newer available as `python3`, and WiZ bulbs on the same local network. The Python helper is included in the widget. Install `iproute2` for discovery across multiple IPv4 interfaces.

## What's new in 0.2.0

The Plasma package now includes its helper and works with the system Python. This release improves discovery across multiple interfaces, preserves bulb names and identities when addresses change, and keeps status updates in sync with commands sent from the panel.
