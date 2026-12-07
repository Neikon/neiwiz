from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import asyncio
from collections import deque
import importlib.util
import json
import subprocess
import threading

import pytest


HELPER_PATH = Path(__file__).resolve().parents[1] / "plasmoid" / "contents" / "helper" / "wizhelper.py"


@pytest.fixture
def helper():
    if not HELPER_PATH.is_file():
        pytest.fail(f"no existe el helper: {HELPER_PATH}")
    spec = importlib.util.spec_from_file_location("wizhelper", HELPER_PATH)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_parse_pilot_result_on(helper):
    assert helper.parse_pilot_result(
        {"state": True, "dimming": 42, "temp": 2700, "mac": "a8bb50a4f94d"}
    ) == {"on": True, "brightness": 42, "temperature": 2700, "mac": "a8bb50a4f94d"}


def test_parse_pilot_result_off_with_zero_dimming(helper):
    assert helper.parse_pilot_result({"state": False, "dimming": 0}) == {
        "on": False,
        "brightness": 1,
        "temperature": None,
        "mac": None,
    }


def test_parse_pilot_result_missing_dimming_defaults_to_100(helper):
    assert helper.parse_pilot_result({"state": True}) == {
        "on": True,
        "brightness": 100,
        "temperature": None,
        "mac": None,
    }


def test_parse_pilot_result_none_is_off(helper):
    assert helper.parse_pilot_result(None) == {
        "on": False,
        "brightness": 100,
        "temperature": None,
        "mac": None,
    }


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


def test_safe_ip_accepts_ipv4(helper):
    assert helper.safe_ip("192.168.1.10") == "192.168.1.10"


@pytest.mark.parametrize("value", ["999.1.1.1", "example.com", "::1", "", None])
def test_safe_ip_rejects_invalid(helper, value):
    assert helper.safe_ip(value) is None


def test_safe_mac_accepts_compact_uppercase(helper):
    assert helper.safe_mac("A8BB50A4F94D") == "a8bb50a4f94d"


def test_safe_mac_accepts_colon_separated(helper):
    assert helper.safe_mac("a8:bb:50:a4:f9:4d") == "a8bb50a4f94d"


@pytest.mark.parametrize("value", ["A8BB50", "garbage", "a8:bb:50:a4:f9:zz", None, 12345])
def test_safe_mac_rejects_invalid(helper, value):
    assert helper.safe_mac(value) is None


def test_local_broadcasts_parses_all_unique_interfaces(helper, monkeypatch):
    output = (
        "2: eno1    inet 192.168.1.250/24 brd 192.168.1.255 scope global eno1\\"
        "       valid_lft forever preferred_lft forever\n"
        "3: wlan0   inet 10.0.0.5/24 brd 10.0.0.255 scope global wlan0\\"
        "       valid_lft forever preferred_lft forever\n"
        "4: eno1    inet 192.168.1.250/24 brd 192.168.1.255 scope global eno1\\"
        "       valid_lft forever preferred_lft forever\n"
    )
    completed = subprocess.CompletedProcess(args=[], returncode=0, stdout=output, stderr="")
    monkeypatch.setattr(helper.subprocess, "run", lambda *args, **kwargs: completed)
    assert helper.local_broadcasts() == ["192.168.1.255", "10.0.0.255"]


def test_local_broadcasts_returns_empty_when_command_fails(helper, monkeypatch):
    def raise_error(*args, **kwargs):
        raise subprocess.CalledProcessError(1, "ip")

    monkeypatch.setattr(helper.subprocess, "run", raise_error)
    assert helper.local_broadcasts() == []


def test_query_many_marks_timeouts_offline(helper, monkeypatch):
    async def timeout(ip):
        raise TimeoutError("No response")

    monkeypatch.setattr(helper, "query_bulb", timeout)
    result = asyncio.run(helper.query_many(["192.168.1.10"]))

    assert len(result) == 1
    assert result[0]["ip"] == "192.168.1.10"
    assert result[0]["online"] is False
    assert result[0]["error"]


def test_missing_temp_falls_back_to_the_model_cct_range(helper, monkeypatch):
    async def request(ip, method, params, **kwargs):
        if method == "getPilot":
            return {"state": True, "dimming": 100, "sceneId": 6, "mac": "aabbccddeeff"}
        if method == "getModelConfig":
            return {"cctRange": [2700, 2700, 6500, 6500], "lightType": 2}
        return {"moduleName": "ESP24_SHTWW_01"}

    monkeypatch.setattr(helper, "request_result", request)
    state = asyncio.run(helper.query_bulb("192.168.1.10"))
    assert state["temperature"] == 2700


def test_model_without_a_cct_range_is_unsupported(helper, monkeypatch):
    async def request(ip, method, params, **kwargs):
        if method == "getPilot":
            return {"state": True, "dimming": 100, "mac": "aabbccddeeff"}
        if method == "getModelConfig":
            return {"cctRange": [2700, 2700, 2700, 2700], "lightType": 0}
        return {"moduleName": "ESP_FIXED_WHITE"}

    monkeypatch.setattr(helper, "request_result", request)
    state = asyncio.run(helper.query_bulb("192.168.1.10"))
    assert state["temperature"] is None


def test_reported_temp_skips_the_model_query(helper, monkeypatch):
    methods = []

    async def request(ip, method, params, **kwargs):
        methods.append(method)
        if method == "getPilot":
            return {"state": True, "dimming": 100, "temp": 3000, "mac": "aabbccddeeff"}
        return {}

    monkeypatch.setattr(helper, "request_result", request)
    state = asyncio.run(helper.query_bulb("192.168.1.10"))
    assert state["temperature"] == 3000
    assert "getModelConfig" not in methods


@pytest.mark.parametrize(("ratio", "on", "brightness"), [(None, False, 25), (60, True, 70)])
def test_dual_head_state_preserves_first_head_outside_ratio_mode(helper, monkeypatch, ratio, on, brightness):
    async def request(ip, method, params, **kwargs):
        if method == "getSystemConfig":
            return {"moduleName": "ESP_DH_TEST", "mac": "aabbccddeeff"}
        if params == {"devices": 0}:
            return {"devices": 1, "state": False, "dimming": 25}
        return {"state": True, "dimming": 70, "ratio": ratio}

    monkeypatch.setattr(helper, "request_result", request)
    state = asyncio.run(helper.query_bulb("192.168.1.10"))
    assert state == {
        "ip": "192.168.1.10", "online": True, "on": on,
        "brightness": brightness, "temperature": None, "mac": "aabbccddeeff",
    }


def test_discover_combines_replies_from_multiple_interfaces(helper, monkeypatch):
    replies = deque()
    bulbs = {
        "255.255.255.255": ("192.168.1.10", "a8bb50a4f94d"),
        "10.0.0.255": ("10.0.0.5", "112233445566"),
    }

    class DiscoverySocket:
        def __enter__(self):
            return self

        def __exit__(self, *args):
            pass

        def sendto(self, request, destination):
            address, port = destination
            assert port == 38899
            assert json.loads(request)["method"] == "registration"
            if address == "192.168.1.255":
                raise OSError("Interface disconnected")
            ip, mac = bulbs[address]
            replies.append((json.dumps({"result": {"mac": mac}}).encode(), (ip, port)))

    async def receive(sock, size):
        if not replies:
            await asyncio.Future()
        return replies.popleft()

    async def query(ip):
        return {"ip": ip, "online": True, "on": True, "brightness": 80, "mac": None}

    async def discover():
        monkeypatch.setattr(asyncio.get_running_loop(), "sock_recvfrom", receive)
        return await helper.discover_bulbs()

    monkeypatch.setattr(helper, "create_udp_broadcast_socket", lambda port: DiscoverySocket())
    monkeypatch.setattr(helper, "query_bulb", query)
    monkeypatch.setattr(helper, "local_broadcasts", lambda: ["192.168.1.255", "10.0.0.255"])
    monkeypatch.setattr(helper, "DISCOVERY_WAIT", 0.01)

    result = asyncio.run(discover())

    assert {item["ip"]: item["mac"] for item in result} == {
        "192.168.1.10": "a8bb50a4f94d",
        "10.0.0.5": "112233445566",
    }
    assert len(result) == 2


def test_discover_reports_socket_failure(helper, monkeypatch, capsys):
    def unavailable(*args, **kwargs):
        raise OSError("Discovery socket unavailable")

    monkeypatch.setattr(helper, "create_udp_broadcast_socket", unavailable)
    monkeypatch.setattr(helper, "local_broadcasts", lambda: [])

    assert helper.main(["discover"]) == 0

    assert json.loads(capsys.readouterr().out) == {
        "ok": False,
        "error": "Discovery socket unavailable",
    }


def test_main_state_outputs_json(helper, monkeypatch, capsys):
    async def fake_query_many(ips):
        return [
            {
                "ip": ips[0],
                "online": True,
                "on": True,
                "brightness": 50,
                "mac": "a8bb50a4f94d",
            }
        ]

    monkeypatch.setattr(helper, "query_many", fake_query_many)
    code = helper.main(["state", "--ip", "192.168.1.10"])

    payload = json.loads(capsys.readouterr().out)
    assert code == 0
    assert payload["ok"] is True
    assert len(payload["bulbs"]) == 1
    assert payload["bulbs"][0]["brightness"] == 50


def test_main_state_skips_invalid_saved_ips(helper, monkeypatch, capsys):
    calls = []

    async def fake_query(ip):
        calls.append(ip)
        return {"ip": ip, "online": True, "on": False, "brightness": 100, "mac": None}

    monkeypatch.setattr(helper, "query_bulb", fake_query)
    code = helper.main(["state", "--ip", "not-an-ip", "--ip", "192.168.1.10", "--ip", "192.168.1.10"])

    payload = json.loads(capsys.readouterr().out)
    assert code == 0
    assert payload["ok"] is True
    assert calls == ["192.168.1.10"]


def test_main_state_rejects_when_all_ips_are_invalid(helper, capsys):
    code = helper.main(["state", "--ip", "not-an-ip"])

    payload = json.loads(capsys.readouterr().out)
    assert payload["ok"] is False
    assert payload["error"]


def test_main_set_brightness_maps_percent(helper, monkeypatch, capsys):
    calls = []

    async def fake_set(ip, action, value=None, expected_mac=None):
        calls.append((ip, action, value))
        return {"ok": True, "ip": ip}

    monkeypatch.setattr(helper, "set_bulb", fake_set)
    code = helper.main(["set", "--ip", "192.168.1.10", "--brightness", "50"])

    capsys.readouterr()
    assert code == 0
    assert calls == [("192.168.1.10", "brightness", 50)]


def test_main_rejects_invalid_ip(helper, capsys):
    code = helper.main(["set", "--ip", "not-an-ip", "--on"])

    payload = json.loads(capsys.readouterr().out)
    assert code == 0
    assert payload["ok"] is False
    assert payload["error"]


def test_main_set_on_and_off_actions(helper, monkeypatch, capsys):
    calls = []

    async def fake_set(ip, action, value=None, expected_mac=None):
        calls.append((ip, action))
        return {"ok": True, "ip": ip}

    monkeypatch.setattr(helper, "set_bulb", fake_set)
    helper.main(["set", "--ip", "192.168.1.10", "--on"])
    helper.main(["set", "--ip", "192.168.1.10", "--off"])

    capsys.readouterr()
    assert calls == [("192.168.1.10", "on"), ("192.168.1.10", "off")]


@pytest.mark.parametrize(
    ("reported_mac", "expected_success"),
    [("AA:BB:CC:DD:EE:FF", True), ("112233445566", False), (None, False)],
)
def test_set_checks_bulb_identity(helper, monkeypatch, capsys, reported_mac, expected_success):
    calls = []

    async def request(ip, method, params, *, port, timeout):
        calls.append((method, params))
        if method == "getSystemConfig":
            return {"mac": reported_mac}
        return {"success": True}

    monkeypatch.setattr(helper, "request_result", request)
    assert helper.main(["set", "--ip", "192.168.1.10", "--mac", "aabbccddeeff", "--on"]) == 0

    assert json.loads(capsys.readouterr().out)["ok"] is expected_success
    expected = [("getSystemConfig", {})]
    if expected_success:
        expected.append(("setPilot", {"state": True}))
    assert calls == expected


@pytest.mark.parametrize(("value", "dimming"), [(0, 1), (50, 50), (101, 100)])
def test_brightness_uses_percent_on_the_wire(helper, monkeypatch, value, dimming):
    packets = []

    async def request(ip, method, params, **kwargs):
        packets.append((method, params))
        return {"success": True}

    monkeypatch.setattr(helper, "request_result", request)
    result = asyncio.run(helper.set_bulb("192.168.1.10", "brightness", value))
    assert result["ok"] is True
    assert packets == [("setPilot", {"state": True, "dimming": dimming})]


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


def test_queries_and_controls_a_bulb_over_udp(helper):
    class Bulb(asyncio.DatagramProtocol):
        def connection_made(self, transport):
            self.transport = transport
            self.state = False
            self.dimming = 80
            self.temperature = 4000
            self.ignore_next_pilot = True

        def datagram_received(self, packet, address):
            command = json.loads(packet)
            method = command["method"]
            if method == "setPilot":
                self.state = command["params"]["state"]
                if "dimming" in command["params"]:
                    self.dimming = command["params"]["dimming"]
                if "temp" in command["params"]:
                    self.temperature = command["params"]["temp"]
                result = {"success": True}
            elif method == "getPilot":
                if self.ignore_next_pilot:
                    self.ignore_next_pilot = False
                    return
                result = {
                    "state": self.state,
                    "dimming": self.dimming,
                    "temp": self.temperature,
                    "mac": "aabbccddeeff",
                }
            else:
                result = {"mac": "aabbccddeeff"}
            self.transport.sendto(json.dumps({"method": method, "result": result}).encode(), address)

    async def scenario():
        loop = asyncio.get_running_loop()
        try:
            transport, _ = await loop.create_datagram_endpoint(Bulb, local_addr=("127.0.0.1", 0))
        except PermissionError:
            pytest.skip("UDP loopback bind is unavailable in this sandbox")
        try:
            port = transport.get_extra_info("sockname")[1]
            result = await helper.set_bulb(
                "127.0.0.1", "brightness", 47, "aabbccddeeff", port=port, timeout=0.3,
            )
            assert result["ok"] is True
            assert await helper.query_bulb("127.0.0.1", port=port, timeout=0.3) == {
                "ip": "127.0.0.1", "online": True, "on": True,
                "brightness": 47, "temperature": 4000, "mac": "aabbccddeeff",
            }
            result = await helper.set_bulb(
                "127.0.0.1", "temperature", 2700, "aabbccddeeff", port=port, timeout=0.3,
            )
            assert result["ok"] is True
            assert await helper.query_bulb("127.0.0.1", port=port, timeout=0.3) == {
                "ip": "127.0.0.1", "online": True, "on": True,
                "brightness": 47, "temperature": 2700, "mac": "aabbccddeeff",
            }
        finally:
            transport.close()

    asyncio.run(scenario())


def test_main_discover_with_no_bulbs(helper, monkeypatch, capsys):
    async def fake_discover():
        return []

    monkeypatch.setattr(helper, "discover_bulbs", fake_discover)
    code = helper.main(["discover"])

    payload = json.loads(capsys.readouterr().out)
    assert code == 0
    assert payload == {"ok": True, "bulbs": []}


def test_names_path_uses_xdg_config_home(helper, monkeypatch, tmp_path):
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path))
    assert helper.names_path() == tmp_path / "neiwiz" / "bulb-names.json"


def test_names_path_falls_back_to_home(helper, monkeypatch, tmp_path):
    monkeypatch.delenv("XDG_CONFIG_HOME", raising=False)
    monkeypatch.setenv("HOME", str(tmp_path))
    assert helper.names_path() == tmp_path / ".config" / "neiwiz" / "bulb-names.json"


def test_save_and_load_names_roundtrip(helper, tmp_path):
    path = tmp_path / "names.json"
    helper.save_names({"AABBCCDDEEFF": "Despacho"}, path)
    assert helper.load_names(path) == {"aabbccddeeff": "Despacho"}


@pytest.mark.parametrize("content", ["{not json", '["not", "an", "object"]'])
def test_load_names_ignores_invalid_file(helper, tmp_path, content):
    path = tmp_path / "names.json"
    path.write_text(content, encoding="utf-8")
    assert helper.load_names(path) == {}


def test_load_names_filters_invalid_entries(helper, tmp_path):
    path = tmp_path / "names.json"
    path.write_text(
        json.dumps(
            {
                "AA:BB:CC:DD:EE:FF": "Despacho",
                "not-a-mac": "Cocina",
                "AABBCCDDEEFF": "   ",
                "112233445566": 42,
            }
        ),
        encoding="utf-8",
    )
    assert helper.load_names(path) == {"aabbccddeeff": "Despacho"}


def test_set_name_saves_and_deletes(helper, tmp_path):
    path = tmp_path / "names.json"

    result = helper.set_name("AA:BB:CC:DD:EE:FF", "  Despacho  ", path)
    assert result["ok"] is True
    assert helper.load_names(path) == {"aabbccddeeff": "Despacho"}

    result = helper.set_name("aabbccddeeff", "   ", path)
    assert result["ok"] is True
    assert helper.load_names(path) == {}


def test_set_name_rejects_invalid_mac(helper, tmp_path):
    result = helper.set_name("not-a-mac", "Despacho", tmp_path / "names.json")
    assert result["ok"] is False
    assert "MAC" in result["error"]


def test_main_names_outputs_json(helper, monkeypatch, capsys, tmp_path):
    path = tmp_path / "names.json"
    helper.save_names({"aabbccddeeff": "Despacho"}, path)
    monkeypatch.setattr(helper, "names_path", lambda: path)

    code = helper.main(["names"])

    payload = json.loads(capsys.readouterr().out)
    assert code == 0
    assert payload == {"ok": True, "names": {"aabbccddeeff": "Despacho"}}


def test_main_set_name_outputs_json(helper, monkeypatch, capsys, tmp_path):
    path = tmp_path / "names.json"
    monkeypatch.setattr(helper, "names_path", lambda: path)

    code = helper.main(["set-name", "--mac", "AABBCCDDEEFF", "--name", "Despacho"])

    payload = json.loads(capsys.readouterr().out)
    assert code == 0
    assert payload["ok"] is True
    assert payload["names"] == {"aabbccddeeff": "Despacho"}


def test_main_set_name_accepts_equals_form_with_dash(helper, monkeypatch, capsys, tmp_path):
    path = tmp_path / "names.json"
    monkeypatch.setattr(helper, "names_path", lambda: path)

    code = helper.main(["set-name", "--mac", "AABBCCDDEEFF", "--name=-luz"])

    payload = json.loads(capsys.readouterr().out)
    assert code == 0
    assert payload["ok"] is True
    assert helper.load_names(path) == {"aabbccddeeff": "-luz"}


def test_set_name_keeps_both_names_when_saves_overlap(helper, tmp_path, monkeypatch):
    path = tmp_path / "names.json"
    path.write_text("{}", encoding="utf-8")
    original_read = helper._read_names_file
    original_flock = helper.fcntl.flock
    first_snapshot = threading.Event()
    second_attempted_lock = threading.Event()

    def read_file(source):
        names = original_read(source)
        if not first_snapshot.is_set():
            first_snapshot.set()
            assert second_attempted_lock.wait(timeout=5)
        return names

    def observe_flock(lock, operation):
        if first_snapshot.is_set():
            second_attempted_lock.set()
        return original_flock(lock, operation)

    def save_second():
        try:
            return helper.set_name("112233445566", "Cocina", path)
        finally:
            second_attempted_lock.set()

    monkeypatch.setattr(helper, "_read_names_file", read_file)
    monkeypatch.setattr(helper.fcntl, "flock", observe_flock)

    with ThreadPoolExecutor(max_workers=2) as pool:
        first = pool.submit(helper.set_name, "AABBCCDDEEFF", "Despacho", path)
        assert first_snapshot.wait(timeout=5)
        second = pool.submit(save_second)
        assert first.result(timeout=5)["ok"]
        assert second.result(timeout=5)["ok"]

    assert helper.load_names(path) == {
        "aabbccddeeff": "Despacho",
        "112233445566": "Cocina",
    }


@pytest.mark.parametrize("content", ["{not json", '["not", "an", "object"]'])
def test_set_name_refuses_to_overwrite_corrupt_file(helper, tmp_path, content):
    path = tmp_path / "names.json"
    path.write_text(content, encoding="utf-8")

    result = helper.set_name("AABBCCDDEEFF", "Despacho", path)

    assert result["ok"] is False
    assert "names file" in result["error"].lower()
    assert path.read_text(encoding="utf-8") == content


def test_set_name_keeps_unrelated_valid_names(helper, tmp_path):
    path = tmp_path / "names.json"
    path.write_text(
        json.dumps({"112233445566": "Cocina", "not-a-mac": "Basura"}),
        encoding="utf-8",
    )

    helper.set_name("AABBCCDDEEFF", "Despacho", path)

    assert helper.load_names(path) == {
        "112233445566": "Cocina",
        "aabbccddeeff": "Despacho",
    }
