# NeiWiz release for KDE Store

NeiWiz 0.2.0 ships the Python helper inside the plasmoid. It requires Plasma 6
and Python 3.11 or newer. The widget ID stays `org.neikon.neiwiz`, and existing
bulb addresses and names retain their formats.

## Implementation

- Run `contents/helper/wizhelper.py` with the system Python. Keep the helper CLI,
  including `set --mac` and the JSON responses used by Plasma.
- Use UDP directly from Python. Use `registration` for discovery, `getPilot`
  for status, `getSystemConfig` to confirm identity before a known-bulb write,
  and `setPilot` for power and dimming. Dimming on the wire is 1–100, as sent
  by the previous helper through `pywizlight`.
- Combine replies from the global IPv4 broadcast and available interfaces
  in the same discovery window. Keep an offline result for a timed-out bulb
  and report an unsuccessful scan separately from an empty scan.
- Build the release with `bash scripts/package-plasmoid.sh`. The installer
  accepts the resulting archive or builds and installs it from the checkout.
  The archive contains the MIT license, metadata, QML, and Python helper.

## Release checks

- Run the Python and QML tests and check that the archive installs with
  `kpackagetool6 --type Plasma/Applet --install` in a clean Plasma profile.
- Upgrade an existing installation using the archive and confirm that saved
  bulb IP addresses and custom names survive. Test discovery, power, brightness,
  and recovery after an address change with physical WiZ bulbs.
- Upload the tested archive with a panel screenshot, the MIT license selected,
  and the source repository linked. Use **Plasma 6 Extensions → Plasma 6
  Applets** and verify installation from **Get New Widgets**.
