#!/usr/bin/env python3
"""NeiWiz one-shot helper: discover and control WiZ bulbs over the LAN.

This module is imported by the test suite and executed as a short-lived CLI by
the Plasma applet. It never keeps a socket open after returning.
"""

from __future__ import annotations

import argparse
import asyncio
import fcntl
import ipaddress
import json
import os
import re
import socket
import subprocess
import sys
from pathlib import Path
from typing import Any

PORT = 38899
TEMP_MIN = 2200
TEMP_MAX = 6500
BULB_TIMEOUT = 2.5
DISCOVERY_WAIT = 2.0
GLOBAL_BROADCAST = "255.255.255.255"
REGISTER_MESSAGE = json.dumps({
    "method": "registration",
    "params": {
        "phoneMac": "AAAAAAAAAAAA", "register": False, "phoneIp": "1.2.3.4", "id": "1",
    },
}).encode("utf-8")

MAC_RE = re.compile(r"[0-9a-fA-F]{12}")
INET_RE = re.compile(r"\binet\s+(\d{1,3}(?:\.\d{1,3}){3})/(\d{1,2})\b")


def safe_ip(value: str) -> str | None:
    """Return a normalized IPv4 address or None if the value is not one."""
    try:
        return str(ipaddress.IPv4Address(value))
    except (ipaddress.AddressValueError, ValueError, TypeError):
        return None


def safe_mac(value: object) -> str | None:
    """Return a lowercase 12-hex-digit MAC or None if it is not one."""
    if not isinstance(value, str):
        return None
    compact = re.sub(r"[\s:.-]", "", value)
    if not MAC_RE.fullmatch(compact):
        return None
    return compact.lower()


NAMES_FILE = "bulb-names.json"


def names_path() -> Path:
    """Return the stable per-user file for custom bulb names."""
    config_home = os.environ.get("XDG_CONFIG_HOME")
    base = Path(config_home) if config_home else Path.home() / ".config"
    return base / "neiwiz" / NAMES_FILE


def _read_names_file(source: Path) -> dict[str, str]:
    data = json.loads(source.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError("the file does not contain a JSON object")

    names: dict[str, str] = {}
    for key, value in data.items():
        mac = safe_mac(key)
        if mac is None or not isinstance(value, str):
            continue
        name = value.strip()
        if name:
            names[mac] = name
    return names


def load_names(path: Path | None = None) -> dict[str, str]:
    """Read custom names, ignoring missing, corrupt or invalid entries."""
    source = names_path() if path is None else path
    try:
        return _read_names_file(source)
    except (OSError, ValueError):
        return {}


def save_names(names: dict[str, str], path: Path | None = None) -> None:
    """Write names atomically so a crash cannot truncate the file."""
    target = names_path() if path is None else path
    target.parent.mkdir(parents=True, exist_ok=True)
    temporary = target.with_name(target.name + ".tmp")
    temporary.write_text(
        json.dumps(names, ensure_ascii=False, sort_keys=True), encoding="utf-8"
    )
    temporary.replace(target)


def set_name(mac: str, name: str, path: Path | None = None) -> dict[str, Any]:
    """Save a name, or delete it when the name is empty."""
    clean = safe_mac(mac)
    if clean is None:
        return {"ok": False, "error": "invalid MAC address"}

    target = names_path() if path is None else path
    target.parent.mkdir(parents=True, exist_ok=True)
    lock_path = target.with_name(target.name + ".lock")
    with lock_path.open("a", encoding="utf-8") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            names = _read_names_file(target)
        except FileNotFoundError:
            names = {}
        except (OSError, ValueError) as exc:
            return {"ok": False, "error": f"Could not read the names file: {exc}"}
        trimmed = str(name or "").strip()
        if trimmed:
            names[clean] = trimmed
        else:
            names.pop(clean, None)
        save_names(names, target)
    return {"ok": True, "names": names}


def clamp_temperature(value: object) -> int | None:
    """Return a valid Kelvin value, or None when the bulb has no temperature."""
    if value is None or isinstance(value, bool):
        return None
    try:
        kelvin = int(round(float(value)))
    except (TypeError, ValueError, OverflowError):
        return None
    return max(TEMP_MIN, min(TEMP_MAX, kelvin))


def cct_temperature(model: dict[str, Any]) -> int | None:
    """Return the warm end of a model's CCT range, or None when it cannot vary."""
    cct = model.get("cctRange")
    if not isinstance(cct, list) or len(cct) < 3:
        return None
    low, high = cct[0], cct[2]
    if not isinstance(low, int) or not isinstance(high, int) or high <= low:
        return None
    return clamp_temperature(low)


def parse_pilot_result(result: dict[str, Any] | None) -> dict[str, Any]:
    """Normalize a WiZ getPilot response for the applet contract."""
    data = result or {}
    try:
        brightness = int(data.get("dimming", 100))
    except (TypeError, ValueError, OverflowError):
        brightness = 100
    brightness = max(1, min(100, brightness))
    return {
        "on": bool(data.get("state", False)),
        "brightness": brightness,
        "temperature": clamp_temperature(data.get("temp")),
        "mac": safe_mac(data.get("mac")),
    }


def local_broadcasts() -> list[str]:
    """Return every unique broadcast address of global IPv4 interfaces."""
    try:
        completed = subprocess.run(
            ["ip", "-4", "-o", "addr", "show", "scope", "global"],
            capture_output=True,
            text=True,
            timeout=2,
            check=True,
        )
    except (OSError, subprocess.SubprocessError):
        return []

    broadcasts: list[str] = []
    for line in completed.stdout.splitlines():
        match = INET_RE.search(line)
        if not match:
            continue
        address, prefix = match.groups()
        try:
            interface = ipaddress.IPv4Interface(f"{address}/{prefix}")
        except ValueError:
            continue
        broadcast = str(interface.network.broadcast_address)
        if broadcast not in broadcasts:
            broadcasts.append(broadcast)
    return broadcasts


def _error_text(exc: BaseException) -> str:
    return str(exc) or type(exc).__name__


async def request_result(
    ip: str, method: str, params: dict[str, Any], *, port: int, timeout: float
) -> dict[str, Any]:
    """Send a UDP request and retry once if the first response is lost."""
    loop = asyncio.get_running_loop()
    request = json.dumps({"method": method, "params": params}).encode("utf-8")
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.setblocking(False)
        await loop.sock_connect(sock, (ip, port))
        for delay in (timeout * 0.375, timeout * 0.625):
            await loop.sock_sendall(sock, request)
            deadline = loop.time() + delay
            try:
                async with asyncio.timeout_at(deadline):
                    while loop.time() < deadline:
                        packet = await loop.sock_recv(sock, 4096)
                        try:
                            reply = json.loads(packet)
                        except ValueError:
                            continue
                        if not isinstance(reply, dict) or reply.get("method") != method:
                            continue
                        if "error" in reply:
                            error = reply["error"]
                            message = error.get("message") if isinstance(error, dict) else None
                            raise ValueError(message or str(error))
                        result = reply.get("result")
                        if isinstance(result, dict):
                            return result
            except TimeoutError:
                continue
    raise TimeoutError(f"No response to {method}")


async def query_bulb(ip: str, *, port: int = PORT, timeout: float = BULB_TIMEOUT) -> dict[str, Any]:
    """Query one bulb and always return an applet-friendly state row."""
    try:
        pilot, config = await asyncio.gather(
            request_result(ip, "getPilot", {}, port=port, timeout=timeout),
            request_result(ip, "getSystemConfig", {}, port=port, timeout=timeout),
            return_exceptions=True,
        )
        if isinstance(pilot, BaseException):
            raise pilot
    except (OSError, ValueError) as exc:
        return {
            "ip": ip,
            "online": False,
            "on": False,
            "brightness": 100,
            "temperature": None,
            "mac": None,
            "error": _error_text(exc),
        }
    config = config if isinstance(config, dict) else {}
    mac = safe_mac(pilot.get("mac")) or safe_mac(config.get("mac"))
    if "DH" in str(config.get("moduleName", "")).upper() and pilot.get("ratio") is None:
        try:
            first_head = await request_result(ip, "getPilot", {"devices": 0}, port=port, timeout=timeout)
            if type(first_head.get("devices")) is int and first_head["devices"] == 1:
                pilot = first_head
        except (OSError, ValueError):
            pass
    state = parse_pilot_result(pilot)
    if state["temperature"] is None:
        # Scenes and color modes omit temp, so ask the model if it can vary CCT.
        try:
            model = await request_result(ip, "getModelConfig", {}, port=port, timeout=timeout)
        except (OSError, ValueError):
            model = {}
        state["temperature"] = cct_temperature(model)
    state["mac"] = state["mac"] or mac
    return {"ip": ip, "online": True, **state}


async def query_many(ips: list[str]) -> list[dict[str, Any]]:
    """Query several bulbs concurrently, never letting one block the rest."""
    normalized: list[str] = []
    for ip in ips:
        value = safe_ip(ip)
        if value is not None and value not in normalized:
            normalized.append(value)

    results = await asyncio.gather(
        *(query_bulb(ip) for ip in normalized), return_exceptions=True
    )
    bulbs: list[dict[str, Any]] = []
    for ip, result in zip(normalized, results):
        if isinstance(result, BaseException):
            bulbs.append(
                {
                    "ip": ip,
                    "online": False,
                    "on": False,
                    "brightness": 100,
                    "temperature": None,
                    "mac": None,
                    "error": _error_text(result),
                }
            )
        else:
            bulbs.append(result)
    return bulbs


def create_udp_broadcast_socket(port: int) -> socket.socket:
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        sock.bind(("", port))
        sock.setblocking(False)
    except OSError:
        sock.close()
        raise
    return sock


async def discover_bulbs() -> list[dict[str, Any]]:
    """Broadcast on all interfaces in one window, then query the replies."""
    addresses = dict.fromkeys([GLOBAL_BROADCAST, *local_broadcasts()])
    found: dict[str, str] = {}
    loop = asyncio.get_running_loop()
    sent = False
    send_error = None
    with create_udp_broadcast_socket(PORT) as sock:
        # Retry each broadcast once within the discovery window.
        for _ in range(2):
            for address in addresses:
                try:
                    sock.sendto(REGISTER_MESSAGE, (address, PORT))
                    sent = True
                except OSError as exc:
                    send_error = exc

            try:
                deadline = loop.time() + DISCOVERY_WAIT / 2
                async with asyncio.timeout_at(deadline):
                    while loop.time() < deadline:
                        data, (address, _) = await loop.sock_recvfrom(sock, 4096)
                        try:
                            reply = json.loads(data)
                        except ValueError:
                            continue
                        result = reply.get("result") if isinstance(reply, dict) else None
                        mac = safe_mac(result.get("mac")) if isinstance(result, dict) else None
                        if mac is not None:
                            found[address] = mac
            except TimeoutError:
                pass

    if not sent and send_error is not None:
        raise send_error

    states = await query_many(list(found))
    for state in states:
        if not state.get("mac"):
            state["mac"] = found.get(state["ip"])
    return states


async def set_bulb(
    ip: str,
    action: str,
    value: int | None = None,
    expected_mac: str | None = None,
    *,
    port: int = PORT,
    timeout: float = BULB_TIMEOUT,
) -> dict[str, Any]:
    """Verify the identity when provided and send a power, brightness or temperature command."""
    if action not in ("on", "off", "brightness", "temperature"):
        return {"ok": False, "error": f"unknown action: {action}"}
    params: dict[str, Any] = {"state": action != "off"}
    if action == "brightness":
        if value is None:
            return {"ok": False, "error": "missing brightness value"}
        params["dimming"] = max(1, min(100, value))
    elif action == "temperature":
        if value is None:
            return {"ok": False, "error": "missing temperature value"}
        kelvin = clamp_temperature(value)
        if kelvin is None:
            return {"ok": False, "error": "invalid temperature value"}
        params["temp"] = kelvin

    try:
        if expected_mac is not None:
            mac = safe_mac(expected_mac)
            if mac is None:
                return {"ok": False, "error": "invalid MAC address"}
            config = await request_result(ip, "getSystemConfig", {}, port=port, timeout=timeout)
            if safe_mac(config.get("mac")) != mac:
                return {"ok": False, "error": "Could not verify the bulb at this address. Run Discover bulbs."}

        result = await request_result(ip, "setPilot", params, port=port, timeout=timeout)
        if result.get("success") is False:
            return {"ok": False, "error": "The bulb rejected the command."}
        return {"ok": True, "ip": ip}
    except (OSError, ValueError) as exc:
        return {"ok": False, "error": _error_text(exc)}


def _emit(payload: dict[str, Any], exit_code: int = 0) -> int:
    print(json.dumps(payload, ensure_ascii=False))
    return exit_code


def main(argv: list[str] | None = None) -> int:
    """Run the helper CLI and print exactly one JSON object on stdout."""
    if sys.version_info < (3, 11):
        return _emit({"ok": False, "error": "NeiWiz requires Python 3.11 or newer."})

    parser = argparse.ArgumentParser(prog="wizhelper")
    commands = parser.add_subparsers(dest="command", required=True)

    commands.add_parser("discover", help="find WiZ bulbs on the network")
    commands.add_parser("names", help="read the custom names")

    name_parser = commands.add_parser("set-name", help="save or delete a name")
    name_parser.add_argument("--mac", required=True)
    name_parser.add_argument("--name", default="")

    state_parser = commands.add_parser("state", help="query known bulbs")
    state_parser.add_argument("--ip", action="append", required=True, dest="ips")

    set_parser = commands.add_parser("set", help="turn on, turn off, dim or set temperature")
    set_parser.add_argument("--ip", required=True)
    set_parser.add_argument("--mac", help="verify the bulb's identity before sending the command")
    action = set_parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--on", action="store_true")
    action.add_argument("--off", action="store_true")
    action.add_argument("--brightness", type=int)
    action.add_argument("--temperature", type=int)

    args = parser.parse_args(argv)

    try:
        if args.command == "discover":
            try:
                bulbs = asyncio.run(discover_bulbs())
            except OSError as exc:
                return _emit({"ok": False, "error": _error_text(exc)})
            return _emit({"ok": True, "bulbs": bulbs})

        if args.command == "names":
            return _emit({"ok": True, "names": load_names()})

        if args.command == "set-name":
            return _emit(set_name(args.mac, args.name))

        if args.command == "state":
            bulbs = asyncio.run(query_many(args.ips))
            if not bulbs:
                return _emit({"ok": False, "error": "invalid IP address"})
            return _emit({"ok": True, "bulbs": bulbs})

        ip = safe_ip(args.ip)
        if ip is None:
            return _emit({"ok": False, "error": "invalid IP address"})

        if args.on:
            action_name, value = "on", None
        elif args.off:
            action_name, value = "off", None
        elif args.temperature is not None:
            action_name, value = "temperature", args.temperature
        else:
            action_name, value = "brightness", args.brightness

        return _emit(asyncio.run(set_bulb(ip, action_name, value, args.mac)))
    except Exception as exc:
        return _emit({"ok": False, "error": _error_text(exc)}, exit_code=1)


if __name__ == "__main__":
    raise SystemExit(main())
