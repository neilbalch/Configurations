#!/usr/bin/env python3
"""Widget-facing helper for every Kasa device on the LAN.

This is separate from desklamp.py, which still talks to the desk lamp only.
Both share the same lock so they cannot open TCP to the bulb at the same time.

Discovery is UDP only (legacy port 9999 and newer port 20002). A scan never
opens TCP. Control is one request to one device, then a FIN, so the Kasa app
can use the device between commands. A local flock serializes our processes.

Legacy devices use the XOR protocol directly. Newer KLAP devices are driven
through one waited-for `kasa` command. Do not call `kasa discover`: that
opens TCP to every device, and a mid-TCP close knocks the LB120 off Wi-Fi.
"""
from __future__ import annotations

import argparse
import fcntl
import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import time
from contextlib import contextmanager
from pathlib import Path

# Set True only after the LB120 stays pingable. The widget must not
# open TCP while the bulb is recovering.
ENABLE_LAMP_IO = True

LIGHT = "smartlife.iot.smartbulb.lightingservice"
LOCK_PATH = Path.home() / ".cache" / "desklamp-lb120.lock"
MIN_INTERVAL = 0.0
KASA_TIMEOUT = 5
PORT = 9999
DISCOVERY_PORT_2 = 20002
# Same datagram python-kasa sends for the newer discovery protocol.
NEW_DISCOVERY_QUERY = bytes.fromhex("020000010000000000000000463cb5d3")
XOR_TIMEOUT = 2.0
XOR_IV = 171
MAX_PAYLOAD = 65535
# After FIN, give the bulb a beat to free its single accept slot for the
# Kasa app (or the next widget command). Never keep a socket across calls.
POST_CLOSE_IDLE = 0.05
DISCOVER_TIMEOUT = 3.0
DISCOVER_PACKETS = 3
DISCOVER_SPACING = 0.2
DISCOVER_QUIET = 0.45
AUTH_PATH = Path.home() / ".config" / "kasa" / "auth.json"


def emit(payload: dict, code: int = 0) -> None:
    print(json.dumps(payload), flush=True)
    raise SystemExit(code)


def find_kasa() -> str:
    explicit = os.environ.get("KASA_BIN")
    if explicit:
        return explicit
    for candidate in (
        str(Path.home() / ".local/bin/kasa"),
        shutil.which("kasa") or "",
    ):
        if candidate and os.access(candidate, os.X_OK):
            return candidate
    emit({"ok": False, "error": "kasa CLI not found (pipx install python-kasa)"}, 2)
    raise AssertionError("unreachable")


def last_json(stdout: str) -> dict:
    text = stdout.strip()
    if not text:
        raise ValueError("kasa produced no output")
    try:
        parsed = json.loads(text)
        if isinstance(parsed, dict):
            return parsed
    except json.JSONDecodeError:
        pass
    for line in reversed(text.splitlines()):
        line = line.strip()
        if not line.startswith("{"):
            continue
        parsed = json.loads(line)
        if isinstance(parsed, dict):
            return parsed
    raise ValueError(f"unparseable kasa output: {text[:200]}")


def xor_encrypt(plaintext: str) -> bytes:
    data = plaintext.encode("utf-8")
    key = XOR_IV
    out = bytearray(struct.pack(">I", len(data)))
    for byte in data:
        key ^= byte
        out.append(key)
    return bytes(out)


def xor_decrypt(ciphertext: bytes) -> str:
    key = XOR_IV
    out = bytearray()
    for byte in ciphertext:
        out.append(key ^ byte)
        key = byte
    return out.decode("utf-8")


def recv_exact(sock: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise TimeoutError("lamp closed the connection")
        buf.extend(chunk)
    return bytes(buf)


def xor_query(host: str, payload: dict) -> dict:
    """One request, then a FIN close. The socket does not outlive this call."""
    raw = json.dumps(payload, separators=(",", ":"), ensure_ascii=True)
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.settimeout(XOR_TIMEOUT)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 0)
    try:
        sock.connect((host, PORT))
        sock.sendall(xor_encrypt(raw))
        header = recv_exact(sock, 4)
        (length,) = struct.unpack(">I", header)
        if length < 2 or length > MAX_PAYLOAD:
            raise ValueError(f"implausible response length {length}")
        body = recv_exact(sock, length)
        return json.loads(xor_decrypt(body))
    finally:
        try:
            sock.shutdown(socket.SHUT_WR)
        except OSError:
            pass
        sock.close()
        time.sleep(POST_CLOSE_IDLE)


def unwrap(resp: dict, module: str, method: str) -> dict:
    block = resp.get(module)
    if not isinstance(block, dict):
        raise RuntimeError(f"no {module} in response")
    if block.get("err_code") not in (None, 0):
        raise RuntimeError(f"{module}: {block}")
    result = block.get(method)
    if not isinstance(result, dict):
        raise RuntimeError(f"no {module}.{method} in response")
    if result.get("err_code") not in (None, 0):
        raise RuntimeError(f"{module}.{method}: {result}")
    return result


def kasa_command(host: str, module: str, method: str, params: dict | None = None) -> dict:
    cmd = [
        find_kasa(),
        "--type",
        "bulb",
        "--host",
        host,
        "--timeout",
        str(KASA_TIMEOUT),
        "--json",
        "command",
        "--module",
        module,
        method,
    ]
    if params is not None:
        cmd.append(repr(params))
    proc = subprocess.run(
        cmd,
        check=False,
        capture_output=True,
        text=True,
        timeout=KASA_TIMEOUT + 2,
    )
    if proc.returncode != 0:
        err = (proc.stderr or proc.stdout or f"kasa exited {proc.returncode}").strip()
        raise RuntimeError(err.splitlines()[-1] if err else f"kasa exited {proc.returncode}")
    return last_json(proc.stdout)


def format_mac(raw: object) -> str:
    hexmac = "".join(ch for ch in str(raw or "") if ch.isalnum())
    if len(hexmac) == 12:
        return ":".join(hexmac[i : i + 2] for i in range(0, 12, 2)).lower()
    return str(raw or "")


def mac_from_sysinfo(info: dict) -> str:
    return format_mac(info.get("mac") or info.get("mic_mac") or "")


def light_from_state(ls: dict, sysinfo: dict | None = None) -> dict:
    on = bool(ls.get("on_off"))
    src = ls
    if (not on) and isinstance(ls.get("dft_on_state"), dict):
        src = ls["dft_on_state"]
    info = sysinfo or {}
    return {
        "ok": True,
        "on": on,
        "brightness": int(src.get("brightness") or 0),
        "color_temp": int(src.get("color_temp") or 0),
        "alias": info.get("alias", ""),
        "model": info.get("model", ""),
        "mac": mac_from_sysinfo(info),
        "host": info.get("host", ""),
    }


def light_from_sysinfo(sysinfo: dict, host: str) -> dict:
    result = light_from_state(sysinfo.get("light_state") or {}, sysinfo)
    result["host"] = host
    return result


def cmd_get(host: str) -> dict:
    sysinfo = kasa_command(host, "system", "get_sysinfo")
    return light_from_sysinfo(sysinfo, host)


def cmd_set(host: str, params: dict) -> dict:
    # Sliders need to be snappy; spawning `kasa` is ~0.5s+. Same XOR payload
    # the CLI would send, without the Python-kasa import/process cost.
    ls = unwrap(
        xor_query(host, {LIGHT: {"transition_light_state": params}}),
        LIGHT,
        "transition_light_state",
    )
    result = light_from_state(ls if isinstance(ls, dict) else {})
    result["host"] = host
    return result


def cmd_toggle(host: str) -> dict:
    sysinfo = kasa_command(host, "system", "get_sysinfo")
    on = bool((sysinfo.get("light_state") or {}).get("on_off"))
    params = {"on_off": 0} if on else {"on_off": 1}
    ls = kasa_command(host, LIGHT, "transition_light_state", params)
    result = light_from_state(ls if isinstance(ls, dict) else {}, sysinfo)
    result["on"] = not on
    result["host"] = host
    return result


class FindError(Exception):
    """Expected discovery failure with a message safe to show in the widget."""


def ipv4_broadcasts() -> list[str]:
    """Global broadcast plus each interface's directed broadcast.

    255.255.255.255 follows the default route, which is the wrong NIC when a
    VPN is up. Directed broadcasts still reach the lamp's subnet.
    """
    targets = ["255.255.255.255"]
    ip_bin = shutil.which("ip")
    if not ip_bin:
        return targets
    try:
        proc = subprocess.run(
            [ip_bin, "-4", "-o", "addr", "show", "up"],
            check=False,
            capture_output=True,
            text=True,
            timeout=2,
        )
    except (OSError, subprocess.TimeoutExpired):
        return targets
    for line in proc.stdout.splitlines():
        parts = line.split()
        if "brd" not in parts:
            continue
        idx = parts.index("brd")
        if idx + 1 >= len(parts):
            continue
        brd = parts[idx + 1]
        if brd and brd not in targets and brd != "0.0.0.0":
            targets.append(brd)
    return targets


def decode_discovery_datagram(data: bytes) -> dict | None:
    """Legacy discovery replies are XOR'd and have no length header."""
    blobs = [data]
    if len(data) > 4:
        blobs.append(data[4:])
    for blob in blobs:
        try:
            info = json.loads(xor_decrypt(blob).strip("\x00").strip())
        except (json.JSONDecodeError, UnicodeDecodeError, ValueError):
            continue
        if not isinstance(info, dict):
            continue
        system = info.get("system")
        if isinstance(system, dict) and isinstance(system.get("get_sysinfo"), dict):
            return system["get_sysinfo"]
        if "alias" in info or "mic_type" in info or "mac" in info:
            return info
    return None


def select_lamp(devices: dict[str, dict], name: str, mac: str) -> tuple[str, dict]:
    """Pick the desk lamp. MAC wins; otherwise a unique alias match."""
    want_mac = format_mac(mac)
    want_name = name.strip().lower()
    if not want_mac and not want_name:
        raise FindError("find needs a device name or MAC")

    by_name: list[tuple[str, dict]] = []
    for ip, info in devices.items():
        if want_mac and mac_from_sysinfo(info) == want_mac:
            return ip, info
        alias = str(info.get("alias") or "").strip().lower()
        if want_name and alias == want_name:
            by_name.append((ip, info))

    if len(by_name) == 1:
        return by_name[0]
    if len(by_name) > 1:
        hosts = ", ".join(sorted(ip for ip, _ in by_name))
        raise FindError(f"more than one device is named {name}: {hosts}")
    raise FindError(f"Could not find {name} on the network")


def load_auth() -> dict | None:
    try:
        data = json.loads(AUTH_PATH.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    if not isinstance(data, dict):
        return None
    username = str(data.get("username") or "")
    password = str(data.get("password") or "")
    if not username or not password:
        return None
    return {"username": username, "password": password}


def save_auth(username: str, password: str) -> None:
    if not username and not password:
        AUTH_PATH.unlink(missing_ok=True)
        return
    AUTH_PATH.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
    AUTH_PATH.write_text(
        json.dumps({"username": username, "password": password}),
        encoding="utf-8",
    )
    os.chmod(AUTH_PATH, 0o600)


def redact(text: str) -> str:
    creds = load_auth()
    if creds and creds["password"]:
        text = text.replace(creds["password"], "******")
    return text


def parse_new_discovery(data: bytes) -> dict | None:
    """Newer devices answer on UDP 20002 with a 16-byte header then JSON."""
    if len(data) <= 16 or data[16:17] != b"{":
        return None
    try:
        info = json.loads(data[16:].decode("utf-8", errors="strict"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return None
    if not isinstance(info, dict):
        return None
    result = info.get("result")
    if not isinstance(result, dict):
        return None
    if not (result.get("device_type") or result.get("device_model")):
        return None
    return result


def collect_discovery(
    *, stop_mac: str = "", timeout: float = DISCOVER_TIMEOUT
) -> list[tuple[str, str, dict]]:
    """Broadcast on UDP 9999 and 20002. Never opens TCP.

    Returns (ip, "legacy"|"new", payload) rows. Stops early once a requested
    MAC has answered, or after a short quiet period once broadcasts are out.
    """
    query = json.dumps({"system": {"get_sysinfo": {}}}, separators=(",", ":"))
    legacy_packet = xor_encrypt(query)[4:]
    want_mac = format_mac(stop_mac)
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    try:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    except OSError:
        pass
    found: list[tuple[str, str, dict]] = []
    seen: set[tuple[str, str]] = set()
    try:
        sock.bind(("0.0.0.0", 0))
        targets = ipv4_broadcasts()
        start = time.monotonic()
        deadline = start + timeout
        last_new = start
        sent = 0
        while time.monotonic() < deadline:
            now = time.monotonic()
            if sent < DISCOVER_PACKETS and now >= start + sent * DISCOVER_SPACING:
                for target in targets:
                    for port, packet in (
                        (PORT, legacy_packet),
                        (DISCOVERY_PORT_2, NEW_DISCOVERY_QUERY),
                    ):
                        try:
                            sock.sendto(packet, (target, port))
                        except OSError:
                            continue
                sent += 1
            if (
                not want_mac
                and found
                and sent >= 2
                and time.monotonic() - last_new >= DISCOVER_QUIET
            ):
                break
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            sock.settimeout(min(0.2, remaining))
            try:
                data, addr = sock.recvfrom(MAX_PAYLOAD)
            except TimeoutError:
                continue
            except OSError:
                continue
            ip = addr[0]
            kind = ""
            info: dict | None = None
            new_info = parse_new_discovery(data)
            if new_info is not None:
                kind, info = "new", new_info
            else:
                legacy_info = decode_discovery_datagram(data)
                if legacy_info is not None:
                    kind, info = "legacy", legacy_info
            if not kind or info is None or (ip, kind) in seen:
                continue
            seen.add((ip, kind))
            found.append((ip, kind, info))
            last_new = time.monotonic()
            mac = (
                mac_from_sysinfo(info)
                if kind == "legacy"
                else format_mac(info.get("mac"))
            )
            if want_mac and mac == want_mac:
                break
        return found
    finally:
        sock.close()


def discover_legacy(mac: str, timeout: float = DISCOVER_TIMEOUT) -> dict[str, dict]:
    """Legacy sysinfo keyed by IP. UDP only."""
    found: dict[str, dict] = {}
    for ip, kind, info in collect_discovery(stop_mac=mac, timeout=timeout):
        if kind == "legacy":
            found[ip] = info
    return found


def temp_range(model: str) -> tuple[int, int]:
    upper = model.upper()
    if "130" in upper:
        return 2500, 9000
    return 2700, 6500


def _controls_from_sysinfo(info: dict) -> tuple[str, bool | None, dict, list[dict]]:
    """Kind, on, light fields, child outlets. No energy readings."""
    dev_type = str(info.get("mic_type") or info.get("type") or "")
    children: list[dict] = []
    for child in info.get("children") or []:
        if not isinstance(child, dict):
            continue
        cid = str(child.get("id") or "")
        children.append(
            {
                "id": cid,
                "alias": str(child.get("alias") or cid or "Outlet"),
                "on": bool(child.get("state")),
            }
        )
    light: dict = {
        "brightness": None,
        "color_temp": None,
        "hue": None,
        "saturation": None,
    }
    if children:
        return "strip", any(child["on"] for child in children), light, children
    if dev_type == "IOT.SMARTBULB" or isinstance(info.get("light_state"), dict):
        ls = info.get("light_state") or {}
        on = bool(ls.get("on_off"))
        src = ls
        if (not on) and isinstance(ls.get("dft_on_state"), dict):
            src = ls["dft_on_state"]
        if info.get("is_dimmable"):
            light["brightness"] = int(src.get("brightness") or 0)
        if info.get("is_variable_color_temp"):
            light["color_temp"] = int(src.get("color_temp") or 0)
        if info.get("is_color"):
            light["hue"] = int(src.get("hue") or 0)
            light["saturation"] = int(src.get("saturation") or 0)
        return "bulb", on, light, []
    on = bool(info.get("relay_state")) if "relay_state" in info else None
    return "plug", on, light, []


def _control_names(kind: str, info: dict, light: dict, children: list[dict]) -> list[str]:
    if children:
        return []
    controls = ["state"]
    if kind != "bulb":
        return controls
    if info.get("is_dimmable") or light.get("brightness") is not None:
        controls.append("brightness")
    if info.get("is_variable_color_temp") or light.get("color_temp") is not None:
        controls.append("color_temp")
    if info.get("is_color"):
        controls.extend(["hue", "saturation"])
    return controls


def normalize_legacy(host: str, info: dict) -> dict:
    mac = mac_from_sysinfo(info)
    model = str(info.get("model") or "")
    kind, on, light, children = _controls_from_sysinfo(info)
    tmin, tmax = temp_range(model)
    return {
        "key": mac or host,
        "host": host,
        "mac": mac,
        "alias": str(info.get("alias") or model or host),
        "model": model,
        "kind": kind,
        "protocol": "xor",
        "family": str(info.get("mic_type") or info.get("type") or ""),
        "login_version": 0,
        "on": on,
        "brightness": light["brightness"],
        "color_temp": light["color_temp"],
        "color_temp_min": tmin,
        "color_temp_max": tmax,
        "hue": light["hue"],
        "saturation": light["saturation"],
        "controls": _control_names(kind, info, light, children),
        "children": children,
        "auth_required": False,
        "error": "",
    }


def normalize_new(host: str, result: dict) -> dict:
    mac = format_mac(result.get("mac"))
    model = str(result.get("device_model") or "")
    family = str(result.get("device_type") or "")
    schm = result.get("mgt_encrypt_schm") or {}
    encrypt = str(schm.get("encrypt_type") or "").upper()
    if encrypt == "KLAP":
        protocol = "klap"
    elif encrypt == "AES":
        protocol = "aes"
    else:
        protocol = "smart"
    kind = "bulb" if ("BULB" in family or "LIGHT" in family) else "plug"
    alias = str(result.get("device_name") or model or "Kasa device")
    return {
        "key": mac or host,
        "host": host,
        "mac": mac,
        "alias": alias,
        "model": model,
        "kind": kind,
        "protocol": protocol,
        "family": family,
        "login_version": int(schm.get("lv") or 2),
        "on": None,
        "brightness": None,
        "color_temp": None,
        "color_temp_min": 2700,
        "color_temp_max": 6500,
        "hue": None,
        "saturation": None,
        "controls": ["state"],
        "children": [],
        "auth_required": protocol in {"klap", "aes"},
        "error": "",
    }


def merge_records(records: list[dict]) -> list[dict]:
    """One row per MAC. Prefer the reply that already includes on/off."""
    by_key: dict[str, dict] = {}
    for rec in records:
        prev = by_key.get(rec["key"])
        if prev is None:
            by_key[rec["key"]] = rec
            continue
        if prev.get("on") is None and rec.get("on") is not None:
            by_key[rec["key"]] = rec
        elif rec.get("on") is None and prev.get("alias") in ("", prev.get("model")):
            prev["alias"] = rec.get("alias") or prev["alias"]
    return list(by_key.values())


def dig_sysinfo(obj: object) -> dict | None:
    if not isinstance(obj, dict):
        return None
    if "alias" in obj and (
        "relay_state" in obj or "light_state" in obj or "mic_type" in obj
    ):
        return obj
    for value in obj.values():
        found = dig_sysinfo(value)
        if found is not None:
            return found
    return None


def kasa_smart_argv(dev: dict, *extra: str) -> list[str]:
    creds = load_auth()
    if not creds:
        raise FindError("TP-Link sign-in required")
    if dev.get("protocol") != "klap":
        raise FindError("This device uses a protocol the widget cannot control yet")
    return [
        find_kasa(),
        "--host",
        dev["host"],
        "--type",
        "smart",
        "--device-family",
        dev.get("family") or "IOT.SMARTPLUGSWITCH",
        "--encrypt-type",
        "klap",
        "--login-version",
        str(dev.get("login_version") or 2),
        "--username",
        creds["username"],
        "--password",
        creds["password"],
        "--timeout",
        str(KASA_TIMEOUT),
        *extra,
    ]


def run_kasa(cmd: list[str]) -> subprocess.CompletedProcess[str]:
    try:
        return subprocess.run(
            cmd,
            check=False,
            capture_output=True,
            text=True,
            timeout=KASA_TIMEOUT + 3,
        )
    except subprocess.TimeoutExpired as exc:
        raise FindError("kasa timed out") from exc


def apply_sysinfo(dev: dict, info: dict) -> None:
    kind, on, light, children = _controls_from_sysinfo(info)
    dev["kind"] = kind
    dev["on"] = on
    dev["brightness"] = light["brightness"]
    dev["color_temp"] = light["color_temp"]
    dev["hue"] = light["hue"]
    dev["saturation"] = light["saturation"]
    dev["children"] = children
    dev["controls"] = _control_names(kind, info, light, children)
    if info.get("alias"):
        dev["alias"] = str(info["alias"])
    if info.get("model"):
        dev["model"] = str(info["model"])
        dev["color_temp_min"], dev["color_temp_max"] = temp_range(dev["model"])
    dev["auth_required"] = False
    dev["error"] = ""


def query_smart(dev: dict) -> None:
    proc = run_kasa(kasa_smart_argv(dev, "--json", "state"))
    if proc.returncode != 0:
        err = redact((proc.stderr or proc.stdout or "sign-in failed").strip())
        lowered = err.lower()
        if "password" in lowered or "challenge" in lowered or "credential" in lowered:
            raise FindError("TP-Link sign-in was rejected")
        raise FindError(err.splitlines()[-1] if err else "could not read device")
    try:
        payload = json.loads(proc.stdout)
    except json.JSONDecodeError as exc:
        raise FindError("unexpected device response") from exc
    info = dig_sysinfo(payload)
    if info is None:
        raise FindError("device did not report its state")
    apply_sysinfo(dev, info)


def enrich_authenticated(devices: list[dict]) -> list[dict]:
    """Fill in KLAP on/off only when credentials are already saved. One at a time."""
    creds = load_auth()
    for dev in devices:
        if dev.get("protocol") == "aes":
            dev["auth_required"] = True
            dev["controls"] = []
            dev["error"] = "This device uses a protocol the widget cannot control yet"
            continue
        if dev.get("protocol") != "klap":
            continue
        if not creds:
            dev["auth_required"] = True
            continue
        try:
            query_smart(dev)
        except FindError as exc:
            dev["auth_required"] = True
            dev["error"] = str(exc)
    return devices


def cmd_scan() -> dict:
    """Current state of every device that answers a UDP broadcast."""
    records: list[dict] = []
    for ip, kind, info in collect_discovery():
        if kind == "legacy":
            records.append(normalize_legacy(ip, info))
        else:
            records.append(normalize_new(ip, info))
    devices = enrich_authenticated(merge_records(records))
    devices.sort(key=lambda dev: str(dev.get("alias") or "").lower())
    return {"ok": True, "devices": devices}


def _relay(host: str, on: bool, child: str) -> dict:
    params: dict = {"system": {"set_relay_state": {"state": 1 if on else 0}}}
    if child:
        params = {"context": {"child_ids": [child]}, **params}
    resp = xor_query(host, params)
    block = resp.get("system")
    if not isinstance(block, dict):
        raise RuntimeError("plug did not accept the power command")
    result = block.get("set_relay_state")
    err = result.get("err_code") if isinstance(result, dict) else block.get("err_code")
    if err not in (None, 0):
        raise RuntimeError(f"set_relay_state failed ({err})")
    out = {"ok": True, "host": host, "on": on}
    if child:
        out["child"] = child
    return out


def _light_params(feature: str, operands: list[str]) -> dict:
    if feature == "state":
        if not operands or operands[0] not in {"0", "1"}:
            raise FindError("state requires 0 or 1")
        return {"on_off": int(operands[0])}
    if feature == "brightness":
        if not operands:
            raise FindError("brightness requires 1-100")
        value = int(operands[0])
        if not 1 <= value <= 100:
            raise FindError("brightness requires 1-100")
        return {"brightness": value, "ignore_default": 1}
    if feature == "color_temp":
        if not operands:
            raise FindError("color temperature out of range")
        value = int(operands[0])
        if not 2500 <= value <= 9000:
            raise FindError("color temperature out of range")
        return {"color_temp": value, "ignore_default": 1}
    if feature == "hsv":
        if len(operands) < 2:
            raise FindError("hsv requires hue and saturation")
        hue = int(operands[0])
        saturation = int(operands[1])
        if not 0 <= hue <= 360 or not 0 <= saturation <= 100:
            raise FindError("hsv out of range")
        return {
            "hue": hue,
            "saturation": saturation,
            "color_temp": 0,
            "ignore_default": 1,
        }
    raise FindError(f"unsupported control {feature}")


def set_xor(host: str, family: str, feature: str, operands: list[str], child: str) -> dict:
    bulb = "BULB" in family.upper() or feature in {
        "brightness",
        "color_temp",
        "hsv",
        "hue",
        "saturation",
    }
    if feature == "state" and not bulb:
        if not operands or operands[0] not in {"0", "1"}:
            raise FindError("state requires 0 or 1")
        return _relay(host, operands[0] == "1", child)
    result = cmd_set(host, _light_params(feature, operands))
    result["ok"] = True
    return result


def set_klap(dev: dict, feature: str, operands: list[str], child: str, login_version: int) -> dict:
    if feature != "state":
        # Brightness and color are light commands on the kasa CLI. Plugs reject them.
        if feature == "brightness" and operands:
            extra = ["brightness", operands[0]]
        elif feature == "color_temp" and operands:
            extra = ["temperature", operands[0]]
        else:
            raise FindError(f"cannot change {feature} on this device")
    else:
        if not operands or operands[0] not in {"0", "1"}:
            raise FindError("state requires 0 or 1")
        extra = ["on" if operands[0] == "1" else "off"]
    dev = {**dev, "login_version": login_version or dev.get("login_version") or 2}
    cmd = kasa_smart_argv(dev, *extra)
    if child:
        cmd.extend(["--child", child])
    proc = run_kasa(cmd)
    if proc.returncode != 0:
        err = redact((proc.stderr or proc.stdout or "command failed").strip())
        raise FindError(err.splitlines()[-1] if err else "command failed")
    out: dict = {"ok": True, "host": dev["host"]}
    if feature == "state":
        out["on"] = operands[0] == "1"
        if child:
            out["child"] = child
    elif feature == "brightness":
        out["brightness"] = int(operands[0])
    elif feature == "color_temp":
        out["color_temp"] = int(operands[0])
    return out


def dispatch_set(
    host: str,
    family: str,
    protocol: str,
    feature: str,
    operands: list[str],
    child: str,
    login_version: int,
) -> dict:
    if protocol in {"", "xor"}:
        return set_xor(host, family, feature, operands, child)
    if protocol == "klap":
        return set_klap(
            {"host": host, "family": family, "protocol": protocol},
            feature,
            operands,
            child,
            login_version,
        )
    raise FindError(f"unsupported protocol {protocol}")


def cmd_find(name: str, mac: str = "") -> dict:
    """Rediscover one legacy device by name or MAC. UDP only; no TCP."""
    ip, info = select_lamp(discover_legacy(mac), name, mac)
    result = light_from_sysinfo(info, ip)
    result["discovered"] = True
    return result


@contextmanager
def exclusive_session():
    LOCK_PATH.parent.mkdir(parents=True, exist_ok=True)
    with open(LOCK_PATH, "a+", encoding="utf-8") as fh:
        fcntl.flock(fh, fcntl.LOCK_EX)
        fh.seek(0)
        raw = fh.read().strip()
        try:
            last = float(raw)
        except ValueError:
            last = 0.0
        gap = MIN_INTERVAL - (time.time() - last)
        if gap > 0:
            time.sleep(gap)
        try:
            yield
        finally:
            fh.seek(0)
            fh.truncate()
            fh.write(str(time.time()))
            fh.flush()
            fcntl.flock(fh, fcntl.LOCK_UN)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Kasa helper for the Plasma widget")
    parser.add_argument("--host", default="", help="Device IP")
    parser.add_argument("--name", default="Desk Corner")
    parser.add_argument("--mac", default="", help="Prefer this MAC when rediscovering")
    parser.add_argument("--protocol", default="xor", choices=("xor", "klap"))
    parser.add_argument("--family", default="", help="Device family from discovery")
    parser.add_argument("--login-version", type=int, default=2)
    parser.add_argument("--child", default="", help="Child outlet id")
    parser.add_argument("--username", default="")
    parser.add_argument("--password", default="")
    parser.add_argument(
        "action",
        choices=(
            "get",
            "on",
            "off",
            "toggle",
            "brightness",
            "temperature",
            "find",
            "scan",
            "set",
            "auth-set",
        ),
    )
    parser.add_argument("operands", nargs="*")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    if not ENABLE_LAMP_IO:
        emit(
            {
                "ok": False,
                "error": "Lamp I/O disabled so the LB120 can stay on Wi-Fi",
            },
            1,
        )
    try:
        if args.action == "scan":
            emit(cmd_scan())
        if args.action == "auth-set":
            save_auth(args.username, args.password)
            emit({"ok": True})
        if args.action == "find":
            emit(cmd_find(args.name, args.mac))
        if args.action == "set":
            if not args.host:
                emit({"ok": False, "error": "--host is required"}, 2)
            if not args.operands:
                emit({"ok": False, "error": "set requires a control name"}, 2)
            emit(
                dispatch_set(
                    args.host,
                    args.family,
                    args.protocol,
                    args.operands[0],
                    args.operands[1:],
                    args.child,
                    args.login_version,
                )
            )
        if not args.host:
            emit({"ok": False, "error": "--host is required"}, 2)
        value = int(args.operands[0]) if args.operands else None
        if args.action == "get":
            emit(cmd_get(args.host))
        elif args.action == "toggle":
            emit(cmd_toggle(args.host))
        elif args.action == "on":
            emit(cmd_set(args.host, {"on_off": 1}))
        elif args.action == "off":
            emit(cmd_set(args.host, {"on_off": 0}))
        elif args.action == "brightness":
            if value is None or not 1 <= value <= 100:
                emit({"ok": False, "error": "brightness requires 1-100"}, 2)
            emit(cmd_set(args.host, {"brightness": value, "ignore_default": 1}))
        elif args.action == "temperature":
            if value is None or not 2700 <= value <= 6500:
                emit({"ok": False, "error": "temperature requires 2700-6500"}, 2)
            emit(cmd_set(args.host, {"color_temp": value, "ignore_default": 1}))
    except subprocess.TimeoutExpired:
        emit({"ok": False, "error": "kasa timed out"}, 1)
    except FindError as exc:
        emit({"ok": False, "error": str(exc)}, 1)
    except Exception as exc:
        emit({"ok": False, "error": f"{type(exc).__name__}: {exc}"}, 1)


if __name__ == "__main__":
    with exclusive_session():
        main()
