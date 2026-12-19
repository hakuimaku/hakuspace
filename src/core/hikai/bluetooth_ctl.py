#!/usr/bin/env python3
# HAKU-DESC: Reports BlueZ adapter/device state and performs basic Bluetooth actions for Hikai Settings.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"bluetooth","interface":"bluetooth_ctl.py"}
# HAKU-TAGS: bluetooth, bluez, busctl
"""Headless Bluetooth controller backed by BlueZ D-Bus via busctl and bluetoothctl pairing agent."""
import json
import re
import shutil
import subprocess
import sys

MAC_RE = re.compile(r"^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$")


def unwrap(props, key, default=None):
    raw = props.get(key, default)
    if isinstance(raw, dict) and "data" in raw:
        return raw["data"]
    return raw


def run_busctl(args, timeout=15):
    try:
        return subprocess.run(
            ["busctl", "--system", *args],
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return subprocess.CompletedProcess(["busctl", "--system", *args], 1, "", str(exc))


def get_managed_objects():
    if not shutil.which("busctl"):
        return None, "busctl is not installed"
    res = run_busctl(["--json=short", "call", "org.bluez", "/", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects"], timeout=8)
    if res.returncode != 0:
        return None, (res.stderr or res.stdout or "BlueZ is unavailable").strip()
    try:
        payload = json.loads(res.stdout)
    except json.JSONDecodeError as exc:
        return None, f"Invalid BlueZ response: {exc}"
    data = payload.get("data") if isinstance(payload, dict) else None
    if isinstance(data, list) and data and isinstance(data[0], dict):
        return data[0], ""
    if isinstance(data, dict):
        return data, ""
    return {}, ""


def parse_bluez_objects(objects):
    adapter_path = ""
    adapter = None
    devices = []
    for path, ifaces in objects.items():
        if not isinstance(ifaces, dict):
            continue
        if "org.bluez.Adapter1" in ifaces and adapter is None:
            props = ifaces["org.bluez.Adapter1"]
            adapter_path = path
            adapter = {
                "path": path,
                "address": str(unwrap(props, "Address", "")),
                "alias": str(unwrap(props, "Alias", unwrap(props, "Name", "Bluetooth"))),
                "powered": bool(unwrap(props, "Powered", False)),
                "discovering": bool(unwrap(props, "Discovering", False)),
                "discoverable": bool(unwrap(props, "Discoverable", False)),
                "pairable": bool(unwrap(props, "Pairable", False)),
            }
    if adapter is None:
        return {
            "available": False,
            "adapterPath": "",
            "alias": "",
            "powered": False,
            "discovering": False,
            "discoverable": False,
            "pairable": False,
            "devices": [],
            "error": "No Bluetooth adapter detected",
        }
    prefix = adapter_path + "/"
    for path, ifaces in objects.items():
        if not path.startswith(prefix) or not isinstance(ifaces, dict):
            continue
        dev_props = ifaces.get("org.bluez.Device1")
        if not isinstance(dev_props, dict):
            continue
        address = str(unwrap(dev_props, "Address", ""))
        if not address:
            continue
        raw_name = str(unwrap(dev_props, "Name", "") or "").strip()
        raw_alias = str(unwrap(dev_props, "Alias", "") or "").strip()
        has_name = bool(raw_name) or (bool(raw_alias) and raw_alias.upper().replace("-", ":") != address.upper())
        name = raw_name or raw_alias or address
        bat_props = ifaces.get("org.bluez.Battery1")
        battery = None
        if isinstance(bat_props, dict):
            pct = unwrap(bat_props, "Percentage", None)
            if isinstance(pct, int) and 0 <= pct <= 100:
                battery = pct
        devices.append({
            "path": path,
            "address": address,
            "name": name,
            "hasName": has_name,
            "icon": str(unwrap(dev_props, "Icon", "")),
            "paired": bool(unwrap(dev_props, "Paired", False)),
            "connected": bool(unwrap(dev_props, "Connected", False)),
            "trusted": bool(unwrap(dev_props, "Trusted", False)),
            "rssi": unwrap(dev_props, "RSSI", None),
            "battery": battery,
        })
    devices.sort(key=lambda d: (not d["connected"], not d["paired"], not d["hasName"], d["name"].lower(), d["address"]))
    return {
        "available": True,
        "adapterPath": adapter["path"],
        "alias": adapter["alias"],
        "powered": adapter["powered"],
        "discovering": adapter["discovering"],
        "discoverable": adapter["discoverable"],
        "pairable": adapter["pairable"],
        "devices": devices,
        "error": "",
    }


def cmd_status():
    objects, err = get_managed_objects()
    if objects is None:
        return {
            "available": False,
            "adapterPath": "",
            "alias": "",
            "powered": False,
            "discovering": False,
            "discoverable": False,
            "pairable": False,
            "devices": [],
            "error": err,
        }
    return parse_bluez_objects(objects)


def find_device_path(mac):
    if not MAC_RE.match(mac):
        return "", "", "Invalid Bluetooth MAC address"
    status = cmd_status()
    if not status["available"]:
        return "", "", status["error"] or "Bluetooth unavailable"
    target = mac.upper()
    for dev in status["devices"]:
        if dev["address"].upper() == target:
            return status["adapterPath"], dev["path"], ""
    return status["adapterPath"], "", f"Device {target} not found"


def cmd_power(state):
    if state not in ("on", "off"):
        raise ValueError("power expects on or off")
    status = cmd_status()
    if not status["available"]:
        return {"ok": False, **status}
    val = "true" if state == "on" else "false"
    res = run_busctl(["set-property", "org.bluez", status["adapterPath"], "org.bluez.Adapter1", "Powered", "b", val], timeout=10)
    if res.returncode != 0:
        return {"ok": False, "error": (res.stderr or res.stdout or "Failed to toggle Bluetooth power").strip()}
    return {"ok": True, **cmd_status()}


def cmd_discoverable(state):
    if state not in ("on", "off"):
        raise ValueError("discoverable expects on or off")
    status = cmd_status()
    if not status["available"]:
        return {"ok": False, **status}
    val = "true" if state == "on" else "false"
    res = run_busctl(["set-property", "org.bluez", status["adapterPath"], "org.bluez.Adapter1", "Discoverable", "b", val], timeout=10)
    if res.returncode != 0:
        return {"ok": False, "error": (res.stderr or res.stdout or "Failed to toggle discoverable mode").strip()}
    return {"ok": True, **cmd_status()}


def cmd_scan(action):
    status = cmd_status()
    if not status["available"]:
        return {"ok": False, **status}
    method = "StartDiscovery" if action == "scan-start" else "StopDiscovery"
    res = run_busctl(["call", "org.bluez", status["adapterPath"], "org.bluez.Adapter1", method], timeout=10)
    if res.returncode != 0:
        msg = (res.stderr or res.stdout or f"{method} failed").strip()
        if action == "scan-stop" and "no discovery started" in msg.lower():
            return {"ok": True, **cmd_status()}
        if action == "scan-start" and "in progress" in msg.lower():
            return {"ok": True, **cmd_status()}
        return {"ok": False, "error": msg}
    return {"ok": True, **cmd_status()}


def pair_with_agent(mac):
    """Run bluetoothctl with NoInputNoOutput agent so JustWorks/SSP devices pair reliably."""
    script = "\n".join([
        "agent NoInputNoOutput",
        "default-agent",
        f"pair {mac}",
        f"trust {mac}",
        f"connect {mac}",
        "quit",
        "",
    ])
    try:
        return subprocess.run(
            ["bluetoothctl"],
            input=script,
            capture_output=True,
            text=True,
            timeout=25,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return subprocess.CompletedProcess(["bluetoothctl"], 1, "", str(exc))


def cmd_trust(mac, state):
    if state not in ("on", "off"):
        raise ValueError("trust expects on or off")
    _, dev_path, err = find_device_path(mac)
    if err:
        return {"ok": False, "error": err}
    val = "true" if state == "on" else "false"
    res = run_busctl(["set-property", "org.bluez", dev_path, "org.bluez.Device1", "Trusted", "b", val], timeout=10)
    if res.returncode != 0:
        return {"ok": False, "error": (res.stderr or res.stdout or "Failed to update trusted state").strip()}
    return {"ok": True, **cmd_status()}


def cmd_device_action(action, mac):
    adapter_path, dev_path, err = find_device_path(mac)
    if err:
        return {"ok": False, "error": err}
    if action == "connect":
        res = run_busctl(["call", "org.bluez", dev_path, "org.bluez.Device1", "Connect"], timeout=25)
    elif action == "disconnect":
        res = run_busctl(["call", "org.bluez", dev_path, "org.bluez.Device1", "Disconnect"], timeout=15)
    elif action == "pair":
        if shutil.which("bluetoothctl"):
            res = pair_with_agent(mac.upper())
            updated = cmd_status()
            paired = any(d["address"].upper() == mac.upper() and d["paired"] for d in updated.get("devices", []))
            if not paired:
                msg = (res.stderr or res.stdout or "Bluetooth pair failed").strip()
                return {"ok": False, "error": msg, **updated}
            return {"ok": True, **updated}
        res = run_busctl(["call", "org.bluez", dev_path, "org.bluez.Device1", "Pair"], timeout=30)
        if res.returncode == 0:
            run_busctl(["set-property", "org.bluez", dev_path, "org.bluez.Device1", "Trusted", "b", "true"], timeout=10)
            run_busctl(["call", "org.bluez", dev_path, "org.bluez.Device1", "Connect"], timeout=25)
    elif action == "remove":
        res = run_busctl(["call", "org.bluez", adapter_path, "org.bluez.Adapter1", "RemoveDevice", "o", dev_path], timeout=15)
    else:
        raise ValueError(f"Unknown action: {action}")
    if res.returncode != 0:
        return {"ok": False, "error": (res.stderr or res.stdout or f"Bluetooth {action} failed").strip()}
    return {"ok": True, **cmd_status()}


def main(argv):
    if len(argv) < 2:
        print(json.dumps({"ok": False, "error": "usage: bluetooth_ctl.py status|power on|off|discoverable on|off|scan-start|scan-stop|trust MAC on|off|connect|disconnect|pair|remove MAC"}))
        return 2
    action = argv[1]
    try:
        if action == "status":
            payload = cmd_status()
        elif action == "power" and len(argv) == 3:
            payload = cmd_power(argv[2])
        elif action == "discoverable" and len(argv) == 3:
            payload = cmd_discoverable(argv[2])
        elif action == "trust" and len(argv) == 4:
            payload = cmd_trust(argv[2], argv[3])
        elif action in ("scan-start", "scan-stop"):
            payload = cmd_scan(action)
        elif action in ("connect", "disconnect", "pair", "remove") and len(argv) == 3:
            payload = cmd_device_action(action, argv[2])
        else:
            print(json.dumps({"ok": False, "error": "invalid arguments"}))
            return 2
    except ValueError as exc:
        print(json.dumps({"ok": False, "error": str(exc)}))
        return 2
    print(json.dumps(payload))
    return 0 if payload.get("ok", True) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
