#!/usr/bin/env python3
# HAKU-DESC: Reports Wi-Fi state and performs basic NetworkManager actions for Hikai Settings.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"network","interface":"network_ctl.py"}
# HAKU-TAGS: wifi, network, nmcli
"""Headless Wi-Fi controller wrapping nmcli with JSON output."""
import json
import os
import re
import shutil
import subprocess
import sys

FREQ_RE = re.compile(r"(\d+)")


def split_terse(line, expected_fields=None):
    """Split an nmcli -t line on unescaped colons and unescape \\: and \\\\."""
    parts = []
    buf = []
    escaped = False
    for ch in line:
        if escaped:
            buf.append(ch)
            escaped = False
        elif ch == "\\":
            escaped = True
        elif ch == ":":
            parts.append("".join(buf))
            buf = []
        else:
            buf.append(ch)
    parts.append("".join(buf))
    if expected_fields is not None and len(parts) < expected_fields:
        parts.extend([""] * (expected_fields - len(parts)))
    return parts


def freq_to_band(freq):
    match = FREQ_RE.search(str(freq or ""))
    if not match:
        return ""
    mhz = int(match.group(1))
    if mhz >= 5925:
        return "6 GHz"
    if mhz >= 4900:
        return "5 GHz"
    if mhz >= 2400:
        return "2.4 GHz"
    return ""


def run_nmcli(args, timeout=15):
    try:
        return subprocess.run(
            ["nmcli", *args],
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        return subprocess.CompletedProcess(["nmcli", *args], 1, "", str(exc))


def get_saved_profiles():
    result = run_nmcli(["-t", "-f", "NAME,TYPE,AUTOCONNECT", "connection", "show"], timeout=8)
    if result.returncode != 0:
        return []
    profiles = []
    for line in result.stdout.splitlines():
        if not line:
            continue
        name, ctype, autoconnect = split_terse(line, 3)[:3]
        if ctype not in ("802-11-wireless", "wifi") or not name:
            continue
        ssid_res = run_nmcli(["-g", "802-11-wireless.ssid", "connection", "show", "id", name], timeout=5)
        ssid = ssid_res.stdout.strip() if ssid_res.returncode == 0 and ssid_res.stdout.strip() else name
        profiles.append({
            "name": name,
            "ssid": ssid,
            "autoconnect": autoconnect.strip().lower() == "yes",
        })
    return profiles


def get_wifi_device():
    result = run_nmcli(["-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "dev"], timeout=8)
    if result.returncode != 0:
        return None
    fallback = None
    for line in result.stdout.splitlines():
        if not line:
            continue
        device, dtype, state, conn = split_terse(line, 4)[:4]
        if dtype != "wifi":
            continue
        entry = {"device": device, "state": state, "connection": conn}
        if state.startswith("connected"):
            return entry
        if fallback is None:
            fallback = entry
    return fallback


def get_device_ip_info(device):
    info = {"ipv4": "", "gateway": "", "dns": ""}
    if not device:
        return info
    result = run_nmcli(["-t", "-f", "IP4.ADDRESS,IP4.GATEWAY,IP4.DNS", "dev", "show", device], timeout=8)
    if result.returncode != 0:
        return info
    for line in result.stdout.splitlines():
        if line.startswith("IP4.ADDRESS") and not info["ipv4"]:
            parts = split_terse(line, 2)
            if len(parts) >= 2 and parts[1]:
                info["ipv4"] = parts[1].split("/", 1)[0]
        elif line.startswith("IP4.GATEWAY") and not info["gateway"]:
            parts = split_terse(line, 2)
            if len(parts) >= 2 and parts[1] and parts[1] != "--":
                info["gateway"] = parts[1]
        elif line.startswith("IP4.DNS") and not info["dns"]:
            parts = split_terse(line, 2)
            if len(parts) >= 2 and parts[1]:
                info["dns"] = parts[1]
    return info


def parse_networks(stdout, saved_profiles):
    saved_ssids = {p["ssid"] for p in saved_profiles} if saved_profiles and isinstance(saved_profiles[0], dict) else set(saved_profiles or ())
    by_ssid = {}
    for line in stdout.splitlines():
        if not line:
            continue
        parts = split_terse(line, 6)
        in_use, ssid, signal_raw, security, freq, rate = parts[:6]
        if not ssid:
            continue
        try:
            signal = max(0, min(100, int(signal_raw)))
        except ValueError:
            signal = 0
        active = in_use.strip() == "*"
        sec = security.strip()
        if sec == "--":
            sec = ""
        freq_str = freq.strip()
        rate_str = rate.strip()
        if rate_str == "--":
            rate_str = ""
        candidate = {
            "ssid": ssid,
            "signal": signal,
            "security": sec,
            "secured": bool(sec),
            "freq": freq_str,
            "band": freq_to_band(freq_str),
            "rate": rate_str,
            "inUse": active,
            "saved": ssid in saved_ssids,
        }
        existing = by_ssid.get(ssid)
        if existing is None:
            by_ssid[ssid] = candidate
        else:
            if active and not existing["inUse"]:
                candidate["inUse"] = True
                by_ssid[ssid] = candidate
            elif existing["inUse"]:
                if signal > existing["signal"]:
                    existing["signal"] = signal
                if not existing["rate"] and rate_str:
                    existing["rate"] = rate_str
            elif signal > existing["signal"]:
                by_ssid[ssid] = candidate
    networks = list(by_ssid.values())
    networks.sort(key=lambda item: (not item["inUse"], not item["saved"], -item["signal"], item["ssid"].lower()))
    return networks


def cmd_status():
    if not shutil.which("nmcli"):
        return {"available": False, "enabled": False, "device": "", "active": None, "networks": [], "savedProfiles": [], "error": "nmcli is not installed"}
    radio = run_nmcli(["radio", "wifi"], timeout=8)
    if radio.returncode != 0:
        return {"available": False, "enabled": False, "device": "", "active": None, "networks": [], "savedProfiles": [], "error": (radio.stderr or "NetworkManager is unavailable").strip()}
    enabled = radio.stdout.strip().lower() == "enabled"
    dev = get_wifi_device()
    saved_profiles = get_saved_profiles()
    if dev is None:
        return {"available": False, "enabled": enabled, "device": "", "active": None, "networks": [], "savedProfiles": saved_profiles, "error": "No Wi-Fi adapter detected"}
    if not enabled:
        return {"available": True, "enabled": False, "device": dev["device"], "active": None, "networks": [], "savedProfiles": saved_profiles, "error": ""}
    listing = run_nmcli(["-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY,FREQ,RATE", "dev", "wifi", "list", "--rescan", "no"], timeout=10)
    networks = parse_networks(listing.stdout, saved_profiles) if listing.returncode == 0 else []
    active = next((dict(n) for n in networks if n["inUse"]), None)
    if active is None and dev["connection"] and dev["state"].startswith("connected"):
        saved_ssids = {p["ssid"] for p in saved_profiles}
        active = {
            "ssid": dev["connection"],
            "signal": 0,
            "security": "",
            "secured": False,
            "freq": "",
            "band": "",
            "rate": "",
            "inUse": True,
            "saved": dev["connection"] in saved_ssids,
        }
    if active is not None:
        active["device"] = dev["device"]
        active["profileName"] = dev["connection"] or active["ssid"]
        active.update(get_device_ip_info(dev["device"]))
    return {
        "available": True,
        "enabled": True,
        "device": dev["device"],
        "active": active,
        "networks": networks,
        "savedProfiles": saved_profiles,
        "error": "" if listing.returncode == 0 else (listing.stderr or "Failed to list Wi-Fi networks").strip(),
    }


def cmd_radio(state):
    if state not in ("on", "off"):
        raise ValueError("radio expects on or off")
    res = run_nmcli(["radio", "wifi", state], timeout=10)
    if res.returncode != 0:
        return {"ok": False, "error": (res.stderr or res.stdout or "Failed to toggle Wi-Fi radio").strip()}
    return {"ok": True, **cmd_status()}


def cmd_scan():
    res = run_nmcli(["device", "wifi", "rescan"], timeout=15)
    err = ""
    if res.returncode != 0:
        msg = (res.stderr or res.stdout or "").strip()
        if "not allowed immediately" not in msg.lower():
            err = msg
    status = cmd_status()
    if err and not status.get("error"):
        status["error"] = err
    return {"ok": err == "", **status}


def _find_profile_for_ssid(ssid, saved_profiles):
    for profile in saved_profiles:
        if profile["ssid"] == ssid or profile["name"] == ssid:
            return profile["name"]
    return ""


def _is_auth_error(message):
    lower = (message or "").lower()
    return any(token in lower for token in ("secrets were required", "password", "auth", "no secrets", "incorrect"))


def cmd_connect(ssid):
    ssid = ssid.strip()
    if not ssid or "\n" in ssid or "\r" in ssid:
        return {"ok": False, "error": "Invalid SSID"}
    password = os.environ.get("HAKUSPACE_WIFI_PASSWORD", "")
    saved_profiles = get_saved_profiles()
    profile_name = _find_profile_for_ssid(ssid, saved_profiles)
    if profile_name and not password:
        res = run_nmcli(["connection", "up", "id", profile_name], timeout=25)
    elif profile_name and password:
        mod = run_nmcli(["connection", "modify", "id", profile_name, "wifi-sec.key-mgmt", "wpa-psk", "wifi-sec.psk", password], timeout=10)
        if mod.returncode != 0:
            run_nmcli(["connection", "delete", "id", profile_name], timeout=10)
            res = run_nmcli(["device", "wifi", "connect", ssid, "password", password], timeout=30)
        else:
            res = run_nmcli(["connection", "up", "id", profile_name], timeout=25)
    else:
        argv = ["device", "wifi", "connect", ssid]
        if password:
            argv.extend(["password", password])
        res = run_nmcli(argv, timeout=30)
    if res.returncode != 0:
        msg = (res.stderr or res.stdout or "Failed to connect").strip()
        # Delete partial unsaved profile so retrying prompts cleanly instead of sticking on missing secrets.
        if not profile_name and _is_auth_error(msg):
            run_nmcli(["connection", "delete", "id", ssid], timeout=10)
        return {"ok": False, "error": msg}
    return {"ok": True, **cmd_status()}


def cmd_connect_hidden(ssid):
    ssid = ssid.strip()
    if not ssid or "\n" in ssid or "\r" in ssid:
        return {"ok": False, "error": "Invalid SSID"}
    password = os.environ.get("HAKUSPACE_WIFI_PASSWORD", "")
    argv = ["device", "wifi", "connect", ssid, "hidden", "yes"]
    if password:
        argv.extend(["password", password])
    res = run_nmcli(argv, timeout=30)
    if res.returncode != 0:
        msg = (res.stderr or res.stdout or "Failed to connect to hidden network").strip()
        if _is_auth_error(msg):
            run_nmcli(["connection", "delete", "id", ssid], timeout=10)
        return {"ok": False, "error": msg}
    return {"ok": True, **cmd_status()}


def cmd_autoconnect(profile, state):
    profile = profile.strip()
    if not profile or "\n" in profile or "\r" in profile:
        return {"ok": False, "error": "Invalid profile name"}
    if state not in ("on", "off"):
        raise ValueError("autoconnect expects on or off")
    res = run_nmcli(["connection", "modify", "id", profile, "connection.autoconnect", "yes" if state == "on" else "no"], timeout=10)
    if res.returncode != 0:
        return {"ok": False, "error": (res.stderr or res.stdout or "Failed to update autoconnect").strip()}
    return {"ok": True, **cmd_status()}


def cmd_disconnect(target):
    target = target.strip()
    if not target:
        dev = get_wifi_device()
        target = dev["device"] if dev else ""
    if not target:
        return {"ok": False, "error": "No active Wi-Fi connection"}
    res = run_nmcli(["device", "disconnect", target], timeout=15)
    if res.returncode != 0:
        res = run_nmcli(["connection", "down", "id", target], timeout=15)
    if res.returncode != 0:
        return {"ok": False, "error": (res.stderr or res.stdout or "Failed to disconnect").strip()}
    return {"ok": True, **cmd_status()}


def cmd_forget(target):
    target = target.strip()
    if not target or "\n" in target or "\r" in target:
        return {"ok": False, "error": "Invalid profile or SSID"}
    saved_profiles = get_saved_profiles()
    profile_name = _find_profile_for_ssid(target, saved_profiles) or target
    res = run_nmcli(["connection", "delete", "id", profile_name], timeout=15)
    if res.returncode != 0:
        return {"ok": False, "error": (res.stderr or res.stdout or "Failed to forget network").strip()}
    return {"ok": True, **cmd_status()}


def main(argv):
    if len(argv) < 2:
        print(json.dumps({"ok": False, "error": "usage: network_ctl.py status|radio on|off|scan|connect SSID|connect-hidden SSID|autoconnect PROFILE on|off|disconnect [TARGET]|forget SSID"}))
        return 2
    action = argv[1]
    try:
        if action == "status":
            payload = cmd_status()
        elif action == "radio" and len(argv) == 3:
            payload = cmd_radio(argv[2])
        elif action == "scan":
            payload = cmd_scan()
        elif action == "connect" and len(argv) == 3:
            payload = cmd_connect(argv[2])
        elif action == "connect-hidden" and len(argv) == 3:
            payload = cmd_connect_hidden(argv[2])
        elif action == "autoconnect" and len(argv) == 4:
            payload = cmd_autoconnect(argv[2], argv[3])
        elif action == "disconnect":
            payload = cmd_disconnect(argv[2] if len(argv) >= 3 else "")
        elif action == "forget" and len(argv) == 3:
            payload = cmd_forget(argv[2])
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
