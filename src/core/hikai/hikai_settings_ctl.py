#!/usr/bin/env python3
# HAKU-DESC: Validates, migrates and persists native Hikai shell preferences.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"settings","interface":"hikai_settings_ctl.py"}
# HAKU-TAGS: preferences, shell, validation
"""Validate and atomically persist native Hikai shell preferences."""
import copy
import fcntl
import json
import os
import stat
import sys
import tempfile
from pathlib import Path

# Keep runtime state outside this versioned preference schema.
DEFAULTS = {
    "version": 16,
    "chrome": {
        "statusEdge": "top",
        "barVisibilityMode": "always",
        "notificationPopupPosition": "center",
        "actionLayerAnimation": "scale",
        "hakuMenuHoverScale": "1.05",
        "hakuMenuTabStyle": "underline",
        "hakuMenuAnimation": "expand",
        "navigationOpenTrigger": "hover",
        "hakuMenuOpenTrigger": "hover",
        "agentOpenTrigger": "hover",
    },
    "appearance": {"baseRadius": 12, "surfaceTone": "dark", "colorMode": "dark"},
    "sound": {"enabled": True, "volume": 70, "system": True, "panels": True, "controls": True, "hover": True},
    "roundedScreen": {"radius": 20, "borderThickness": 4},
    "dock": {"visibilityMode": "autohide", "exclusiveSpace": False, "iconSize": 36,
             "hoverLift": 14, "hoverScale": 0, "showTrash": True, "showDevices": True},
    "topbar": {**dict.fromkeys(("workspaces", "windowTitle", "center", "cava", "tray",
                               "quickControls", "drawerOptions", "clock", "notifications",
                               "centerPromptEnabled"), True),
               "cavaStyle": "box",
               "centerPromptInterval": 300,
               "centerPromptDuration": 20,
               "centerPromptList": [
                    "System nominal. Ready when you are!",
                    "May your coffee be strong and your builds green :)",
                    "Still procrastinating, or is this 'research'? o_O",
                    "Hydrate. Unclench your jaw. Fix your posture. :O",
                    "Time for a sip of water. Stay hydrated. :D",
                    "Blink more. Give your eyes a quick rest. :(",
                    "Posture check: sit up straight, drop shoulders. ^_^"
               ]},
    "idle": {"enabled": True, "dimEnabled": True, "dimTimeout": 300, "dimPercent": 10,
             "lockEnabled": True, "lockTimeout": 30, "displayOffEnabled": True,
             "displayOffTimeout": 30, "suspendEnabled": True, "suspendTimeout": 300,
             "respectAppInhibitors": True, "inhibitOnAudio": False},
}


CHROME_ALLOWED = {
    "statusEdge": ("top", "left"),
    "barVisibilityMode": ("always", "autohide"),
    "notificationPopupPosition": ("center", "anchor"),
    "actionLayerAnimation": ("scale", "fade", "unfold", "blur", "slide"),
    "hakuMenuHoverScale": ("1.00", "1.05", "1.10"),
    "hakuMenuTabStyle": ("underline", "pill"),
    "hakuMenuAnimation": ("expand", "slide", "reveal"),
    "navigationOpenTrigger": ("hover", "click"),
    "hakuMenuOpenTrigger": ("hover", "click"),
    "agentOpenTrigger": ("hover", "click"),
}


def validate(values, partial=False):
    """Reject unknown fields and exact-type mismatches in documents or patches."""
    if type(values) is not dict or set(values) - set(DEFAULTS):
        raise ValueError("expected a shell settings object with known fields")
    if not partial and set(values) != set(DEFAULTS):
        raise ValueError("missing shell settings fields")
    if "version" in values and (type(values["version"]) is not int or values["version"] != 16):
        raise ValueError("unsupported schema version")
    for section in ("appearance", "roundedScreen", "topbar", "dock", "idle", "chrome", "sound"):
        if section not in values:
            continue
        # Validate sections before merging so an invalid patch cannot erase data.
        fields = values[section]
        if type(fields) is not dict or set(fields) - set(DEFAULTS[section]):
            raise ValueError(f"{section}: unknown fields or invalid object")
        if not partial and set(fields) != set(DEFAULTS[section]):
            raise ValueError(f"{section}: missing fields")
        for key, value in fields.items():
            if section == "chrome":
                allowed = CHROME_ALLOWED[key]
                valid = type(value) is str and value in allowed
            elif section == "idle":
                if type(DEFAULTS[section][key]) is bool:
                    valid = type(value) is bool
                else:
                    low, high = (1, 100) if key == "dimPercent" else (10, 86400)
                    valid = type(value) is int and low <= value <= high and (key == "dimPercent" or value % 10 == 0)
            elif section == "dock":
                if key == "visibilityMode":
                    valid = type(value) is str and value in ("autohide", "always")
                elif key in ("exclusiveSpace", "showTrash", "showDevices"):
                    valid = type(value) is bool
                elif key == "iconSize":
                    valid = type(value) is int and 24 <= value <= 72 and value % 4 == 0
                else:
                    valid = type(value) is int and 0 <= value <= (48 if key == "hoverLift" else 100)
            elif section == "topbar":
                if key == "cavaStyle":
                    valid = type(value) is str and value in ("box", "pill", "fluid")
                elif key == "centerPromptInterval":
                    valid = type(value) is int and 10 <= value <= 86400
                elif key == "centerPromptDuration":
                    valid = type(value) is int and 3 <= value <= 120
                elif key == "centerPromptList":
                    valid = (type(value) is list
                             and all(type(item) is str and item.strip() and not any(ch in item for ch in "\r\n\0") for item in value)
                             and len(set(value)) == len(value))
                else:
                    valid = type(value) is bool
            elif section == "roundedScreen":
                valid = type(value) is int and 0 <= value <= (24 if key == "radius" else 6)
            elif section == "sound":
                if key == "volume":
                    valid = type(value) is int and 0 <= value <= 100
                else:
                    valid = type(value) is bool
            elif key == "baseRadius":
                valid = type(value) is int and 0 <= value <= 24
            elif key == "colorMode":
                valid = type(value) is str and value in ("dark", "light")
            else:
                valid = type(value) is str and value in ("ink", "dark", "soft")
            if not valid:
                raise ValueError(f"{section}.{key}: invalid value")
    return values


def migrate(values):
    """Upgrade legacy preferences in memory while preserving every valid user choice."""
    original_version = values.get("version") if type(values) is dict else None
    if type(original_version) is int and original_version == 1:
        if set(values) != {"version", "appearance", "topbar"} or type(values["topbar"]) is not dict:
            raise ValueError("invalid version 1 shell settings")
        # Legacy module omissions use their original enabled defaults.
        v1_topbar = values["topbar"]
        v1_keys = {"workspaces", "windowTitle", "center", "cava", "tray", "quickControls", "recorder", "clock", "notifications"}
        if set(v1_topbar) - v1_keys or any(type(v) is not bool for v in v1_topbar.values()):
            raise ValueError("topbar: invalid value")
        upgraded = copy.deepcopy(values)
        upgraded.update(version=2, roundedScreen=copy.deepcopy(DEFAULTS["roundedScreen"]))
        upgraded["topbar"] = {k: v for k, v in DEFAULTS["topbar"].items() if k not in ("drawerOptions", "cavaStyle")} | v1_topbar
        upgraded["topbar"].setdefault("recorder", True)
        upgraded["topbar"].setdefault("cavaStyle", "box")
        values = upgraded
    if type(original_version) is int and original_version in (1, 2):
        if set(values) != {"version", "appearance", "roundedScreen", "topbar"}:
            raise ValueError("invalid version 2 shell settings")
        values = copy.deepcopy(values)
        values.update(version=6, dock=copy.deepcopy(DEFAULTS["dock"]))
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 3:
        if type(values.get("dock")) is not dict or set(values["dock"]) != {"visibilityMode", "exclusiveSpace", "iconSize"}:
            raise ValueError("invalid version 3 shell settings")
        values = copy.deepcopy(values)
        values["dock"].update(hoverLift=14, hoverScale=0)
    if type(original_version) is int and original_version in (3, 4):
        if type(values.get("dock")) is not dict or set(values["dock"]) != {"visibilityMode", "exclusiveSpace", "iconSize", "hoverLift", "hoverScale"}:
            raise ValueError("invalid legacy Dock settings")
        values = copy.deepcopy(values)
        values["version"] = 6
        values["dock"].update(showTrash=True, showDevices=True)
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 5:
        values = copy.deepcopy(values)
        if type(values.get("dock")) is not dict or values["dock"].pop("style", None) not in ("dock", "bar"):
            raise ValueError("invalid version 5 Dock style")
        values["version"] = 6
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 6:
        if type(values.get("appearance")) is not dict or set(values["appearance"]) != {"baseRadius", "surfaceTone"}:
            raise ValueError("invalid version 6 appearance")
        values = copy.deepcopy(values)
        values["version"] = 7
        values["appearance"]["colorMode"] = "dark"
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 7:
        if set(values) != set(DEFAULTS) - {"idle", "chrome", "sound"}:
            raise ValueError("invalid version 7 shell settings")
        values = copy.deepcopy(values)
        values.update(version=9, idle=copy.deepcopy(DEFAULTS["idle"]))
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 8:
        if set(values) != set(DEFAULTS) - {"chrome", "sound"}:
            raise ValueError("invalid version 8 shell settings")
        values = copy.deepcopy(values)
        values["version"] = 9
        if type(values.get("idle")) is not dict or set(values["idle"]) != set(DEFAULTS["idle"]):
            raise ValueError("invalid version 8 idle settings")
        values["idle"]["inhibitOnAudio"] = False
        for stage in ("dim", "lock", "displayOff", "suspend"):
            tk = stage + "Timeout"
            if tk in values["idle"] and isinstance(values["idle"][tk], int) and values["idle"][tk] % 10 != 0:
                values["idle"][tk] = max(10, round(values["idle"][tk] / 10) * 10)
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 9:
        if "idle" in values and isinstance(values["idle"], dict):
            for stage in ("dim", "lock", "displayOff", "suspend"):
                tk = stage + "Timeout"
                if tk in values["idle"] and isinstance(values["idle"][tk], int) and values["idle"][tk] % 10 != 0:
                    values = copy.deepcopy(values)
                    values["idle"][tk] = max(10, round(values["idle"][tk] / 10) * 10)
        values = copy.deepcopy(values)
        values["version"] = 10
        # Preserve the former shared Quick Controls gate when splitting Power Profile.
        if type(values.get("topbar")) is dict:
            values["topbar"].setdefault("powerProfile", values["topbar"].get("quickControls", True))
            values["topbar"].setdefault("wallpaperWorkspace", True)
            values["topbar"].setdefault("cavaStyle", "box")
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 10:
        if set(values) not in (set(DEFAULTS) - {"chrome", "sound"}, set(DEFAULTS) - {"chrome"}):
            raise ValueError("invalid version 10 shell settings")
        values = copy.deepcopy(values)
        values.update(version=11, chrome=copy.deepcopy(DEFAULTS["chrome"]))
        if type(values.get("topbar")) is dict:
            values["topbar"].setdefault("cavaStyle", "box")
            for key in ("centerPromptEnabled", "centerPromptInterval", "centerPromptDuration", "centerPromptList"):
                values["topbar"].setdefault(key, copy.deepcopy(DEFAULTS["topbar"][key]))
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 11:
        values = copy.deepcopy(values)
        values["version"] = 12
        if type(values.get("chrome")) is dict:
            for key, default_val in DEFAULTS["chrome"].items():
                values["chrome"].setdefault(key, default_val)
        if type(values.get("topbar")) is dict:
            values["topbar"].setdefault("cavaStyle", "box")
            for key in ("centerPromptEnabled", "centerPromptInterval", "centerPromptDuration", "centerPromptList"):
                values["topbar"].setdefault(key, copy.deepcopy(DEFAULTS["topbar"][key]))
            legacy = [values["topbar"].pop(k) for k in ("powerProfile", "wallpaperWorkspace", "recorder") if k in values["topbar"]]
            if "drawerOptions" not in values["topbar"]:
                values["topbar"]["drawerOptions"] = any(bool(v) for v in legacy) if legacy else True
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 12:
        values = copy.deepcopy(values)
        if type(values.get("chrome")) is dict:
            for key in ("notificationPopupPosition", "actionLayerAnimation", "hakuMenuHoverScale", "hakuMenuTabStyle", "navigationOpenTrigger", "hakuMenuOpenTrigger"):
                current = values["chrome"].get(key)
                if key not in values["chrome"] or type(current) is not str or current not in CHROME_ALLOWED[key]:
                    values["chrome"][key] = DEFAULTS["chrome"][key]
        if type(values.get("topbar")) is dict:
            for key in ("centerPromptEnabled", "centerPromptInterval", "centerPromptDuration", "centerPromptList"):
                if key not in values["topbar"]:
                    values["topbar"][key] = copy.deepcopy(DEFAULTS["topbar"][key])
        values["version"] = 13
        values.setdefault("sound", copy.deepcopy(DEFAULTS["sound"]))
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 13:
        values = copy.deepcopy(values)
        if type(values.get("chrome")) is dict:
            current = values["chrome"].get("hakuMenuAnimation")
            if "hakuMenuAnimation" not in values["chrome"] or type(current) is not str or current not in CHROME_ALLOWED["hakuMenuAnimation"]:
                values["chrome"]["hakuMenuAnimation"] = DEFAULTS["chrome"]["hakuMenuAnimation"]
        values["version"] = 14
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 14:
        values = copy.deepcopy(values)
        if type(values.get("chrome")) is dict:
            for key in ("barVisibilityMode", "hakuMenuAnimation"):
                current = values["chrome"].get(key)
                if key not in values["chrome"] or type(current) is not str or current not in CHROME_ALLOWED[key]:
                    values["chrome"][key] = DEFAULTS["chrome"][key]
        values["version"] = 15
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 15:
        values = copy.deepcopy(values)
        if type(values.get("chrome")) is dict:
            current = values["chrome"].get("agentOpenTrigger")
            if "agentOpenTrigger" not in values["chrome"] or type(current) is not str or current not in CHROME_ALLOWED["agentOpenTrigger"]:
                values["chrome"]["agentOpenTrigger"] = DEFAULTS["chrome"]["agentOpenTrigger"]
        values["version"] = 16
        return validate(values), True
    return validate(values), False


def open_parent(path, create):
    """Walk directories without following symlinks, retaining a stable parent fd."""
    parent_fd = os.open(path.anchor, os.O_RDONLY | os.O_DIRECTORY)
    try:
        for part in path.parts[1:-1]:
            if create:
                try:
                    os.mkdir(part, mode=0o700, dir_fd=parent_fd)
                except FileExistsError:
                    pass
            next_fd = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent_fd)
            os.close(parent_fd)
            parent_fd = next_fd
        return parent_fd
    except BaseException:
        os.close(parent_fd)
        raise


def read_file(parent_fd, name):
    """Read regular user-owned files; absent preferences use private defaults."""
    try:
        fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent_fd)
    except FileNotFoundError:
        return copy.deepcopy(DEFAULTS), 0o600, False
    with os.fdopen(fd) as stream:
        metadata = os.fstat(stream.fileno())
        if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.getuid():
            raise ValueError("settings must be a regular file owned by the current user")
        # Retain owner access and optional group read, dropping unsafe permission bits.
        mode = stat.S_IMODE(metadata.st_mode) & 0o640
        values, migrated = migrate(json.load(stream))
        return values, mode, migrated


def replace_file(parent_fd, name, values, mode):
    """Flush a sibling temporary file before replacing the canonical directory entry."""
    # Use the open directory fd so parent renames cannot redirect this write.
    fd, temp_path = tempfile.mkstemp(prefix=".hikai-shell-", dir=f"/proc/self/fd/{parent_fd}")
    temp_name = Path(temp_path).name
    try:
        with os.fdopen(fd, "w") as stream:
            os.fchmod(stream.fileno(), mode)
            json.dump(values, stream, indent=2)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        # Recheck target ownership and type immediately before replacement.
        try:
            metadata = os.stat(name, dir_fd=parent_fd, follow_symlinks=False)
            if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.getuid():
                raise ValueError("unsafe settings target")
        except FileNotFoundError:
            pass
        os.replace(temp_name, name, src_dir_fd=parent_fd, dst_dir_fd=parent_fd)
        os.fsync(parent_fd)
    finally:
        try:
            os.unlink(temp_name, dir_fd=parent_fd)
        except FileNotFoundError:
            pass


def run(action):
    """Persist shell edits and synchronize explicitly saved Dock icon sizes."""
    if action not in ("read", "write", "check", "reset"):
        raise ValueError("usage: hikai_settings_ctl.py read|write|check|reset")
    path = Path(os.path.abspath(os.environ.get("HAKUSPACE_HIKAI_SETTINGS_FILE")
                               or Path.home() / "hakucfg/hikai/hikai-shell.json"))
    try:
        parent_fd = open_parent(path, action in ("write", "reset"))
    except FileNotFoundError:
        return {"ok": True, "path": str(path), "values": copy.deepcopy(DEFAULTS), "needsMigration": False}
    try:
        fcntl.flock(parent_fd, fcntl.LOCK_EX)
        values, mode, migrated = read_file(parent_fd, path.name)
        if action == "write":
            patch = validate(json.loads(os.environ.get("HAKUSPACE_HIKAI_SETTINGS_JSON", "")), partial=True)
            for section in ("appearance", "roundedScreen", "topbar", "dock", "idle", "chrome", "sound"):
                values[section].update(patch.get(section, {}))
            validate(values)
        elif action == "reset":
            values = copy.deepcopy(DEFAULTS)
        if action in ("write", "reset"):
            if action == "reset" or "iconSize" in patch.get("dock", {}):
                # Import after initialization because pins reuse this module's safe path walker.
                sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "shared"))
                from pinned_apps_ctl import run as update_pins
                update_pins("size", [str(values["dock"]["iconSize"])])
            replace_file(parent_fd, path.name, values, mode)
        return {"ok": True, "path": str(path), "values": values,
                "needsMigration": migrated and action in ("read", "check")}
    finally:
        os.close(parent_fd)


if __name__ == "__main__":
    try:
        print(json.dumps(run(sys.argv[1] if len(sys.argv) == 2 else "")))
    except (OSError, ValueError, UnicodeError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
