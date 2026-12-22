#!/usr/bin/env python3
# HAKU-DESC: Converts discovered desktop entries into JSON metadata for the shortcut picker.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"launcher","interface":"shortcut_metadata.py"}
# HAKU-TAGS: desktop-entries, metadata, picker
"""Convert discovered desktop entries to native picker metadata."""

import configparser
import json
import os
import re
from pathlib import Path
import sys


ACTION_NAMES = {
    "launcher": "Applications", "open_browser": "Browser", "settings_manager": "Settings",
    "notif": "Notifications", "clipboard_menu": "Clipboard", "display_share": "Screen share",
    "record": "Record screen", "hakumenu": "Haku Menu", "navigation": "Navigation",
    "wallpaper_select": "Wallpaper", "exit": "Exit session", "shutdown": "Power menu",
    "screenshot": "Screenshot", "temp_note": "Temp note", "cava_manager": "Cava",
    "statusbar_manager": "Status bar", "taskbar_manager": "Taskbar",
    "level_control": "Level", "haku_backend": "Shell backend", "window_navigator": "Window navigator",
}


def action_title(action):
    script = re.search(r"([\w-]+)\.sh(?:\s+([^\";)]*))?", action)
    if script:
        name, args = script.groups()
        title = ACTION_NAMES.get(name, name.replace("_", " ").title())
        return title + (" · " + args.strip() if args and args.strip() else "")
    command = re.search(r'hl\.dsp\.exec_cmd\("([^"\n]+)"', action)
    if command:
        return command[1].replace("$HOME", "~")
    dispatch = re.search(r'hl\.dsp\.([\w.]+)\((.*)', action)
    if dispatch:
        detail = re.findall(r'"([^"\n]+)"', dispatch[2])
        return dispatch[1].replace(".", " ").replace("_", " ").title() + (" · " + " ".join(detail) if detail else "")
    if action.strip() == "zoom)":
        return "Toggle zoom"
    callback = re.search(r'(windowNavigator|zoom)\("?([\w.-]*)', action)
    if callback:
        return callback[1].replace("windowNavigator", "Window navigator") + " " + callback[2]
    return action.strip().rstrip("; }").replace("-", " ").replace("_", " ")[:90] or "Window action"


def bindings(compositor):
    """Read static binding declarations without evaluating compositor configuration."""
    config = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    sources = {
        "hyprland": ("hypr/config/keybinding.lua", "hyprland-custom.lua"),
        "niri": ("niri/keybinds.kdl", "niri-custom.kdl"),
        "mango": ("mango/bind.conf", "mango-custom.conf"),
    }
    if compositor not in sources:
        return []
    base, custom = sources[compositor]
    rows = []
    for path in (config / base, Path.home() / "hakucfg/wm" / custom):
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8")
        modifier = re.search(r'local mainMod\s*=\s*"([^"\n]+)"', text)
        main_mod = modifier[1] if modifier else "SUPER"
        for line in text.splitlines():
            line = line.strip()
            combo = action = title = ""
            if compositor == "hyprland":
                match = re.match(r'hl\.bind\((.*?),\s*(.*)', line)
                if not match:
                    continue
                key_expr, action = match.groups()
                key_expr = key_expr.replace("mainMod", json.dumps(main_mod))
                parts = key_expr.split("..")
                if any(not re.fullmatch(r'\s*"[^"\n]*"\s*', part) for part in parts):
                    continue
                combo = "".join(json.loads(part.strip()) for part in parts)
                if action.startswith("function") and not re.search(r'(windowNavigator|zoom)\(', action):
                    title = "Window action"
            elif compositor == "niri":
                match = re.match(r'([\w+.-]+)\s+([^{}]*)\{\s*(.*?)\s*}', line)
                if not match:
                    continue
                combo, options, action = match.groups()
                label = re.search(r'hotkey-overlay-title="([^"\n]+)"', options)
                title = label[1] if label else ""
            else:
                match = re.match(r'(?:bind|mousebind|axisbind)\s*=\s*([^,]+),([^,]+),(.*)', line)
                if not match:
                    continue
                mods, key, action = match.groups()
                combo = (mods + "+" if mods.lower() != "none" else "") + key
            keys = [key.strip() if key.strip().startswith("XF86") else key.strip().title() if len(key.strip()) > 1 else key.strip().upper()
                    for key in combo.split("+") if key.strip()]
            if not keys:
                continue
            category = "Media" if "XF86" in combo else "Applications" if any(
                token in action for token in ("spawn", "exec_cmd")) else "Windows"
            rows.append({"keys": keys, "title": title or action_title(action), "category": category})
    return rows


# Read the same paths discovered by shortcut_ctl.sh.
def main():
    if len(sys.argv) > 1:
        if len(sys.argv) != 3 or sys.argv[1] != "--bindings":
            raise SystemExit("Usage: shortcut_metadata.py [--bindings hyprland|niri|mango]")
        print(json.dumps(bindings(sys.argv[2].lower()), ensure_ascii=False))
        return
    entries = []
    for line in sys.stdin:
        path = Path(line.rstrip("\n"))
        parser = configparser.ConfigParser(interpolation=None, strict=False)
        try:
            parser.read(path, encoding="utf-8")
            desktop = parser["Desktop Entry"]
            if desktop.get("Hidden", "false").lower() == "true" or desktop.get("NoDisplay", "false").lower() == "true":
                continue
            name = desktop.get("Name", path.stem).strip()
            if name:
                entries.append({"name": name, "path": str(path),
                                "categories": desktop.get("Categories", ""),
                                "icon": desktop.get("Icon", "").strip() or "application-x-executable"})
        except (OSError, UnicodeError, configparser.Error, KeyError):
            continue
    print(json.dumps(sorted(entries, key=lambda item: item["name"].casefold()), ensure_ascii=False))


if __name__ == "__main__":
    main()
