#!/usr/bin/env python3
# HAKU-DESC: Queries monitors and applies display modes and scale through compositor IPC.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"display","interface":"display_ctl.py"}
# HAKU-TAGS: display, monitors, scale
"""UI-free monitor configuration over compositor IPC."""
import argparse
import json
import math
import os
import re
import subprocess


def compositor():
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        return "hyprland"
    if os.environ.get("NIRI_SOCKET"):
        return "niri"
    return ""


def run(argv):
    result = subprocess.run(argv, capture_output=True, text=True, timeout=10, check=False)
    if result.returncode:
        raise ValueError((result.stderr or result.stdout).strip() or "Display command failed")
    return result.stdout


def mode_label(width, height, rate):
    return f"{width}x{height}@{rate:.2f}Hz"


def status(wm):
    monitors = []
    if wm == "hyprland":
        for output in json.loads(run(["hyprctl", "monitors", "-j"])):
            current = mode_label(output["width"], output["height"], output["refreshRate"])
            modes = list(dict.fromkeys([current, *output.get("availableModes", [])]))
            monitors.append({key: output.get(key) for key in (
                "name", "description", "width", "height", "refreshRate", "scale", "focused")})
            monitors[-1]["modes"] = modes
    elif wm == "niri":
        for name, output in json.loads(run(["niri", "msg", "-j", "outputs"])).items():
            modes = output.get("modes", [])
            index = output.get("current_mode")
            current = modes[index] if isinstance(index, int) and 0 <= index < len(modes) else {}
            monitors.append({
                "name": output.get("name", name),
                "description": " ".join(filter(None, [output.get("make"), output.get("model")])),
                "width": current.get("width", 0), "height": current.get("height", 0),
                "refreshRate": current.get("refresh_rate", 0) / 1000,
                "scale": (output.get("logical") or {}).get("scale", 1), "focused": False,
                "modes": list(dict.fromkeys(mode_label(m["width"], m["height"], m["refresh_rate"] / 1000) for m in modes)),
            })
    return {"available": bool(wm), "compositor": wm, "monitors": monitors}


def apply(wm, name, mode, scale):
    if not wm:
        raise ValueError("Unsupported compositor")
    if not re.fullmatch(r"[A-Za-z0-9_.:-]+", name):
        raise ValueError("Invalid monitor name")
    if not re.fullmatch(r"[1-9]\d*x[1-9]\d*@\d+(?:\.\d+)?(?:Hz)?", mode):
        raise ValueError("Invalid display mode")
    if not math.isfinite(scale) or scale <= 0:
        raise ValueError("Invalid scale")
    snapshot = status(wm)
    monitor = next((m for m in snapshot["monitors"] if m["name"] == name), None)
    if monitor is None or mode not in monitor["modes"]:
        raise ValueError("Monitor or mode is no longer available")
    native_mode = mode.removesuffix("Hz")
    if wm == "hyprland":
        reply = run(["hyprctl", "keyword", "monitor", f"{name},{native_mode},auto,{scale:g}"])
        if reply.strip() != "ok":
            raise ValueError(reply.strip() or "Monitor configuration failed")
    else:
        run(["niri", "msg", "output", name, "mode", native_mode])
        try:
            run(["niri", "msg", "output", name, "scale", f"{scale:g}"])
        except (OSError, ValueError, subprocess.TimeoutExpired) as exc:
            raise ValueError(f"Mode changed, but scale failed: {exc}") from exc
    return {"ok": True, "error": ""}


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("status")
    action = commands.add_parser("apply")
    action.add_argument("name")
    action.add_argument("mode")
    action.add_argument("scale", type=float)
    args = parser.parse_args()
    wm = compositor()
    try:
        payload = status(wm) if args.command == "status" else apply(wm, args.name, args.mode, args.scale)
    except (OSError, ValueError, KeyError, TypeError, subprocess.TimeoutExpired) as exc:
        payload = {"ok": False, "error": str(exc)}
        if args.command == "status":
            payload.update(available=False, compositor=wm, monitors=[])
        print(json.dumps(payload))
        return 1
    print(json.dumps(payload))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
