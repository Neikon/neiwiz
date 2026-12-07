.pragma library

function clampBrightness(value) {
    const number = Math.round(Number(value));
    if (!isFinite(number)) {
        return 100;
    }
    return Math.max(1, Math.min(100, number));
}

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

function normalizeMac(mac) {
    const clean = String(mac || "").toUpperCase().replace(/[\s:.-]/g, "");
    return /^[0-9A-F]{12}$/.test(clean) ? clean : "";
}

function applyState(row, state) {
    if (!row || !state || row.busy) {
        return null;
    }
    const savedMac = normalizeMac(row.mac);
    const receivedMac = normalizeMac(state.mac);
    if (savedMac && receivedMac && savedMac !== receivedMac) {
        return { online: false, on: false, brightness: 100, temperature: 0, mac: "" };
    }
    return {
        online: state.online === true,
        on: state.on === true,
        brightness: clampBrightness(state.brightness),
        temperature: clampTemperature(state.temperature),
        mac: receivedMac ? state.mac : "",
    };
}

function shouldApplyRefresh(generation, currentGeneration) {
    return generation === currentGeneration;
}
