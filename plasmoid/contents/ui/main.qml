import QtQuick
import QtQuick.Layouts
import QtCore

import org.kde.kirigami as Kirigami
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid

import "NeiWizModel.js" as NeiWizModel

PlasmoidItem {
    id: root

    readonly property string defaultHelperCommand: "python3"
    readonly property string defaultHelperScript:
        toLocalPath(Qt.resolvedUrl("../helper/wizhelper.py"))
    readonly property url bulbOnIcon: Qt.resolvedUrl("../icons/neiwiz-bulb-on.svg")
    readonly property url bulbOffIcon: Qt.resolvedUrl("../icons/neiwiz-bulb-off.svg")

    property ListModel bulbsModel: ListModel {}
    property var customNames: ({})
    property var changedNameKeys: ({})
    property var pendingNameSaves: ({})
    property int namesLoadVersion: 0
    property bool busy: false
    property bool discovering: false
    property bool discoveryPending: false
    property int pendingControls: 0
    property bool ready: false
    property bool autoDiscoverTried: false
    property int onCount: 0
    readonly property bool anyOn: onCount > 0
    property bool allOffline: false
    property bool anyOffline: false
    property string lastError: ""

    Plasmoid.icon: "games-hint-symbolic"
    Plasmoid.status: PlasmaCore.Types.ActiveStatus
    toolTipMainText: "NeiWiz"
    toolTipSubText: root.bulbsModel.count === 0
        ? "Open the panel to find bulbs"
        : (root.anyOn
            ? root.onCount + " on"
            : "All off")

    function toLocalPath(value) {
        const text = String(value || "");
        if (text.indexOf("file://") !== 0) {
            return text;
        }
        try {
            return decodeURIComponent(text.substring(7));
        } catch (error) {
            return text.substring(7);
        }
    }

    function expandPath(value) {
        const path = toLocalPath(value);
        const home = toLocalPath(StandardPaths.writableLocation(StandardPaths.HomeLocation));
        if (path === "~") {
            return home;
        }
        if (path.indexOf("~/") === 0) {
            return home + path.substring(1);
        }
        if (path.indexOf("$HOME") === 0) {
            return home + path.substring(5);
        }
        return path;
    }

    function shellQuote(value) {
        return "'" + String(value).replace(/'/g, "'\\''") + "'";
    }

    function helperCommandLine(subcommand, args) {
        const command = Plasmoid.configuration.helperCommand || defaultHelperCommand;
        const script = Plasmoid.configuration.helperScript || defaultHelperScript;
        return shellQuote(expandPath(command))
            + " " + shellQuote(expandPath(script))
            + " " + subcommand
            + (args ? " " + args : "");
    }

    function customNameFor(mac) {
        const clean = NeiWizModel.normalizeMac(mac);
        if (clean.length === 0 || !customNames || typeof customNames !== "object") {
            return "";
        }
        const value = customNames[clean];
        return typeof value === "string" ? value : "";
    }

    function bulbName(mac, ip) {
        const custom = customNameFor(mac);
        if (custom.length > 0) {
            return custom;
        }
        const clean = NeiWizModel.normalizeMac(mac);
        if (clean) {
            return "Bulb " + clean.slice(-4);
        }
        const octets = String(ip || "").split(".");
        return "Bulb " + (octets.length > 0 ? octets[octets.length - 1] : "WiZ");
    }

    function loadCustomNames() {
        const version = ++namesLoadVersion;
        execRunner.run(helperCommandLine("names"), function(stdout, stderr, exitCode) {
            if (version !== namesLoadVersion) {
                return;
            }
            const payload = parsePayload(stdout, stderr, exitCode);
            if (!payload) {
                return;
            }

            let names = {};
            const parsed = payload.names;
            if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                for (const key in parsed) {
                    if (typeof parsed[key] !== "string") {
                        continue;
                    }
                    const clean = NeiWizModel.normalizeMac(key);
                    const name = parsed[key].trim();
                    if (clean.length > 0 && name.length > 0) {
                        names[clean] = name;
                    }
                }
            }
            for (const key in changedNameKeys) {
                if (Object.prototype.hasOwnProperty.call(customNames, key)) {
                    names[key] = customNames[key];
                } else {
                    delete names[key];
                }
            }
            customNames = names;
            updateModelNames();
        });
    }

    function updateModelNames() {
        for (let i = 0; i < bulbsModel.count; ++i) {
            const item = bulbsModel.get(i);
            bulbsModel.setProperty(i, "customName", customNameFor(item.mac));
            bulbsModel.setProperty(i, "name", bulbName(item.mac, item.ip));
            bulbsModel.setProperty(i, "renameBusy", pendingNameSaves[NeiWizModel.normalizeMac(item.mac)] === true);
        }
    }

    function renameBulb(mac, name) {
        const key = NeiWizModel.normalizeMac(mac);
        if (!key || pendingNameSaves[key]) {
            return;
        }

        const previousName = customNames[key];
        const next = Object.assign({}, customNames);
        const trimmed = String(name || "").trim();
        if (trimmed.length > 0) {
            next[key] = trimmed;
        } else {
            delete next[key];
        }

        pendingNameSaves[key] = true;
        changedNameKeys[key] = true;
        customNames = next;
        updateModelNames();
        lastError = "";

        const command = helperCommandLine(
            "set-name",
            "--mac " + shellQuote(key) + " --name=" + shellQuote(trimmed)
        );
        execRunner.run(command, function(stdout, stderr, exitCode) {
            delete pendingNameSaves[key];
            const payload = parsePayload(stdout, stderr, exitCode);
            if (!payload) {
                const reverted = Object.assign({}, customNames);
                if (previousName === undefined) {
                    delete reverted[key];
                } else {
                    reverted[key] = previousName;
                }
                customNames = reverted;
                delete changedNameKeys[key];
                loadCustomNames();
            }
            updateModelNames();
        });
    }

    function appendBulb(ip, mac, state) {
        bulbsModel.append({
            ip: ip,
            mac: mac,
            name: bulbName(mac, ip),
            customName: customNameFor(mac),
            online: state ? state.online === true : false,
            on: state ? state.on === true : false,
            brightness: state ? NeiWizModel.clampBrightness(state.brightness) : 100,
            temperature: state ? NeiWizModel.clampTemperature(state.temperature) : 0,
            busy: false,
            renameBusy: pendingNameSaves[NeiWizModel.normalizeMac(mac)] === true,
            revision: 0,
        });
    }

    function loadKnownBulbs() {
        let entries = [];
        try {
            const parsed = JSON.parse(Plasmoid.configuration.knownBulbs || "[]");
            if (Array.isArray(parsed)) {
                entries = parsed;
            }
        } catch (error) {
            lastError = "The saved bulb list is not valid.";
        }

        bulbsModel.clear();
        for (let i = 0; i < entries.length; ++i) {
            const entry = entries[i];
            if (!entry || typeof entry.ip !== "string") {
                continue;
            }
            const mac = typeof entry.mac === "string" ? entry.mac : "";
            if (entry.ip || NeiWizModel.normalizeMac(mac)) {
                appendBulb(entry.ip, mac, null);
            }
        }
        recompute();
    }

    function saveKnownBulbs() {
        const entries = [];
        for (let i = 0; i < bulbsModel.count; ++i) {
            const item = bulbsModel.get(i);
            entries.push({ ip: item.ip, mac: item.mac || "" });
        }
        Plasmoid.configuration.knownBulbs = JSON.stringify(entries);
    }

    function indexOfIp(ip) {
        for (let i = 0; i < bulbsModel.count; ++i) {
            if (bulbsModel.get(i).ip === ip) {
                return i;
            }
        }
        return -1;
    }

    function recompute() {
        let count = 0;
        let onlineCount = 0;
        for (let i = 0; i < bulbsModel.count; ++i) {
            const item = bulbsModel.get(i);
            if (item.online) {
                onlineCount += 1;
                if (item.on) {
                    count += 1;
                }
            }
        }
        onCount = count;
        allOffline = bulbsModel.count > 0 && onlineCount === 0;
        anyOffline = bulbsModel.count > 0 && onlineCount < bulbsModel.count;
    }

    function parsePayload(stdout, stderr, exitCode) {
        if (exitCode === 127) {
            lastError = "The NeiWiz Python engine is missing. Install Python 3.11 or newer.";
            return null;
        }
        if (exitCode !== 0) {
            const message = String(stderr || "").trim();
            lastError = message.length > 0
                ? message.split("\n").pop()
                : "The helper failed.";
            return null;
        }

        const text = String(stdout || "").trim();
        if (text.length === 0) {
            lastError = "The helper returned no response.";
            return null;
        }

        try {
            const payload = JSON.parse(text);
            if (!payload || typeof payload !== "object") {
                throw new Error("empty response");
            }
            if (payload.ok !== true) {
                lastError = String(payload.error || "Unknown helper error.");
                return null;
            }
            return payload;
        } catch (error) {
            lastError = "The helper response is not valid JSON.";
            return null;
        }
    }

    function applyStates(bulbs, revisions) {
        let learnedMac = false;
        const states = Array.isArray(bulbs) ? bulbs : [];
        for (let i = 0; i < states.length; ++i) {
            const state = states[i];
            if (!state) {
                continue;
            }
            const index = indexOfIp(state.ip);
            if (index < 0) {
                continue;
            }
            const item = bulbsModel.get(index);
            if (!NeiWizModel.shouldApplyRefresh(revisions[state.ip], item.revision)) {
                continue;
            }
            const update = NeiWizModel.applyState(item, state);
            if (!update) {
                continue;
            }
            bulbsModel.setProperty(index, "online", update.online);
            bulbsModel.setProperty(index, "on", update.on);
            bulbsModel.setProperty(index, "brightness", update.brightness);
            bulbsModel.setProperty(index, "temperature", update.temperature);
            if (update.mac && !NeiWizModel.normalizeMac(item.mac)) {
                bulbsModel.setProperty(index, "mac", update.mac);
                learnedMac = true;
            }
        }
        if (learnedMac) {
            updateModelNames();
            saveKnownBulbs();
        }
        recompute();
    }

    function refreshState() {
        if (busy || discoveryPending) {
            return;
        }

        const ipArguments = [];
        const revisions = Object.create(null);
        for (let i = 0; i < bulbsModel.count; ++i) {
            const item = bulbsModel.get(i);
            if (item.ip) {
                ipArguments.push("--ip " + shellQuote(item.ip));
                revisions[item.ip] = item.revision;
            }
        }
        if (ipArguments.length === 0) {
            discover();
            return;
        }

        busy = true;
        lastError = "";
        execRunner.run(helperCommandLine("state", ipArguments.join(" ")), function(stdout, stderr, exitCode) {
            busy = false;
            const payload = parsePayload(stdout, stderr, exitCode);
            if (!payload) {
                return;
            }
            applyStates(payload.bulbs, revisions);
            if (anyOffline && !autoDiscoverTried) {
                autoDiscoverTried = true;
                discover();
            }
        });
    }

    function discover() {
        if (busy) {
            return;
        }
        if (pendingControls > 0) {
            discoveryPending = true;
            return;
        }

        discoveryPending = false;
        discovering = true;
        busy = true;
        lastError = "";
        execRunner.run(helperCommandLine("discover"), function(stdout, stderr, exitCode) {
            busy = false;
            discovering = false;
            const payload = parsePayload(stdout, stderr, exitCode);
            if (!payload) {
                return;
            }

            const bulbs = Array.isArray(payload.bulbs) ? payload.bulbs : [];
            const previous = [];
            const previousMacByIp = Object.create(null);
            for (let i = 0; i < bulbsModel.count; ++i) {
                const item = bulbsModel.get(i);
                previous.push({ ip: item.ip, mac: item.mac || "" });
                if (item.ip) {
                    previousMacByIp[item.ip] = item.mac;
                }
            }

            const discoveredMacs = Object.create(null);
            const discoveredIps = Object.create(null);
            bulbsModel.clear();
            for (let i = 0; i < bulbs.length; ++i) {
                const bulb = bulbs[i];
                if (!bulb || typeof bulb.ip !== "string" || !bulb.ip || discoveredIps[bulb.ip]) {
                    continue;
                }
                const mac = NeiWizModel.normalizeMac(bulb.mac) ? bulb.mac : (previousMacByIp[bulb.ip] || "");
                const key = NeiWizModel.normalizeMac(mac);
                if (key) {
                    if (discoveredMacs[key]) {
                        continue;
                    }
                    discoveredMacs[key] = true;
                }
                discoveredIps[bulb.ip] = true;
                appendBulb(bulb.ip, mac, bulb);
            }

            for (let i = 0; i < previous.length; ++i) {
                const entry = previous[i];
                const key = NeiWizModel.normalizeMac(entry.mac);
                const addressTaken = discoveredIps[entry.ip];
                if (key ? discoveredMacs[key] : addressTaken) {
                    continue;
                }
                appendBulb(addressTaken ? "" : entry.ip, entry.mac, null);
            }

            saveKnownBulbs();
            recompute();
        });
    }

    function togglePower(index, on) {
        runBulbCommand(index, "on", on, on ? "--on" : "--off");
    }

    function setBrightness(index, pct) {
        const value = NeiWizModel.clampBrightness(pct);
        runBulbCommand(index, "brightness", value, "--brightness " + value);
    }

    function setTemperature(index, kelvin) {
        const value = NeiWizModel.clampTemperature(kelvin);
        if (value === 0) {
            return;
        }
        runBulbCommand(index, "temperature", value, "--temperature " + value);
    }

    function runBulbCommand(index, role, value, args) {
        if (discovering || discoveryPending || index < 0 || index >= bulbsModel.count) {
            return;
        }
        const item = bulbsModel.get(index);
        if (item.busy || !item.online || !item.ip
                || ((role === "brightness" || role === "temperature") && !item.on)) {
            return;
        }
        ++pendingControls;
        lastError = "";

        const ip = item.ip;
        const mac = NeiWizModel.normalizeMac(item.mac);
        const identity = mac ? " --mac " + shellQuote(mac) : "";
        const previous = item[role];
        bulbsModel.setProperty(index, "revision", item.revision + 1);
        bulbsModel.setProperty(index, role, value);
        bulbsModel.setProperty(index, "busy", true);
        recompute();

        const command = helperCommandLine("set", "--ip " + shellQuote(ip) + identity + " " + args);
        execRunner.run(command, function(stdout, stderr, exitCode) {
            const payload = parsePayload(stdout, stderr, exitCode);
            // Discovery waits for pending commands, so the row stays at this index.
            if (!payload) {
                bulbsModel.setProperty(index, role, previous);
            }
            bulbsModel.setProperty(index, "revision", bulbsModel.get(index).revision + 1);
            bulbsModel.setProperty(index, "busy", false);
            --pendingControls;
            recompute();
            if (pendingControls === 0 && discoveryPending) {
                discover();
            }
        });
    }

    onExpandedChanged: function(expanded) {
        if (expanded && ready) {
            autoDiscoverTried = false;
            resetTemperatureExpansion();
            refreshState();
        }
    }

    function resetTemperatureExpansion() {
        if (fullRepresentationItem) {
            fullRepresentationItem.expandedTempMac = "";
        }
    }

    Component.onCompleted: {
        loadCustomNames();
        loadKnownBulbs();
        ready = true;
        if (expanded) {
            autoDiscoverTried = false;
            resetTemperatureExpansion();
            refreshState();
        }
    }

    ExecRunner {
        id: execRunner
    }

    compactRepresentation: MouseArea {
        id: compact

        implicitWidth: Kirigami.Units.iconSizes.small
        implicitHeight: Kirigami.Units.iconSizes.small
        hoverEnabled: true

        onClicked: root.expanded = !root.expanded

        Kirigami.Icon {
            anchors.fill: parent
            source: root.anyOn ? root.bulbOnIcon : root.bulbOffIcon
            isMask: true
            color: Kirigami.Theme.textColor
            active: compact.containsMouse
        }
    }

    fullRepresentation: FullRepresentation {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 22
        Layout.minimumHeight: Kirigami.Units.gridUnit * 12

        bulbsModel: root.bulbsModel
        busy: root.busy || root.discoveryPending
        controlsEnabled: !root.discovering && !root.discoveryPending
        lastError: root.lastError
        anyOn: root.anyOn
        onCount: root.onCount
        allOffline: root.allOffline

        onRefreshRequested: {
            root.autoDiscoverTried = false;
            root.refreshState();
        }
        onDiscoverRequested: root.discover()
        onPowerToggled: function(index, on) {
            root.togglePower(index, on);
        }
        onBrightnessChanged: function(index, value) {
            root.setBrightness(index, value);
        }
        onTemperatureChanged: function(index, value) {
            root.setTemperature(index, value);
        }
        onRenameRequested: function(mac, name) {
            root.renameBulb(mac, name);
        }
    }
}
