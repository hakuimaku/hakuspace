#!/usr/bin/env python3
# HAKU-DESC: Validates, migrates and persists native Hikai shell preferences.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"settings","interface":"hikai_settings_ctl.py"}
# HAKU-TAGS: preferences, shell, validation
"""Validate and atomically persist native Hikai shell preferences."""
import copy
import fcntl
import hashlib
import io
import json
import os
import re
import stat
import sys
import tempfile
import time
from contextlib import contextmanager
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

SOUND_VOLUME_MIN = 0
SOUND_VOLUME_MAX = 100
SETTINGS_PROTOCOL = 1
SETTINGS_PROVIDER = "hakuspace.hikai.shell"
REQUEST_BYTES = 2048
RESPONSE_BYTES = 16384
PREFERENCES_BYTES = 262144
MAX_SETTING_IDS = 10
SETTING_ID = re.compile(r"[A-Za-z][A-Za-z0-9]*(?:\.[A-Za-z][A-Za-z0-9]*){1,4}", re.ASCII)
REQUEST_ID = re.compile(r"[a-zA-Z0-9_-]{1,48}", re.ASCII)
PILOT_LABELS = {
    "shell.sound.enabled": ("Sound effects", "Enable audio feedback for Hikai interactions and system events."),
    "shell.sound.volume": ("Sound effects volume", "Adjust Hikai sound-effects gain in percent."),
    "shell.sound.system": ("System and alert sounds", "Play Hikai cues for alerts and system events."),
    "shell.sound.panels": ("Drawer and navigation sounds", "Play Hikai cues for drawers, panels and tab changes."),
    "shell.sound.controls": ("Button and control sounds", "Play Hikai cues for buttons, switches and sliders."),
    "shell.sound.hover": ("Hover feedback", "Play Hikai cues when hovering over supported controls."),
    "shell.chrome.barVisibilityMode": ("Shell bar visibility", "Keep the active shell bar visible or reveal it at the screen edge."),
    "shell.chrome.navigationOpenTrigger": ("Navigation logo trigger", "Choose whether hovering or clicking the logo opens Navigation."),
    "shell.dock.showTrash": ("Show Trash", "Show the Trash shortcut beside app icons when Taskbar or Dockbar app content is active."),
    "shell.dock.showDevices": ("Show mounted devices", "Show eligible mounted devices when Taskbar or Dockbar app content is active."),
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
                    valid = type(value) is int and SOUND_VOLUME_MIN <= value <= SOUND_VOLUME_MAX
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


@contextmanager
def open_preferences(parent_fd, name):
    """Pin a regular user-owned entry before opening its contents."""
    fd = os.open(name, os.O_PATH | os.O_NOFOLLOW | os.O_CLOEXEC, dir_fd=parent_fd)
    try:
        metadata = os.fstat(fd)
        if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.getuid():
            raise ValueError("settings must be a regular file owned by the current user")
        with open(f"/proc/self/fd/{fd}", "rb", buffering=0) as stream:
            yield stream, metadata
    finally:
        os.close(fd)


def read_file(parent_fd, name):
    """Read regular user-owned files; absent preferences use private defaults."""
    try:
        with open_preferences(parent_fd, name) as (stream, metadata):
            with io.TextIOWrapper(stream) as text:
                values, migrated = migrate(json.load(text))
            return values, stat.S_IMODE(metadata.st_mode) & 0o640, migrated
    except FileNotFoundError:
        return copy.deepcopy(DEFAULTS), 0o600, False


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


def setting_definition(setting_id):
    _, section, key = setting_id.split(".")
    label, description = PILOT_LABELS[setting_id]
    default = DEFAULTS[section][key]
    value_type, constraints = "boolean", {}
    unit = ui_step = None
    if section == "chrome":
        value_type, constraints = "enum", {"values": list(CHROME_ALLOWED[key])}
    elif type(default) is int:
        value_type = "integer"
        constraints = {"minimum": SOUND_VOLUME_MIN, "maximum": SOUND_VOLUME_MAX, "step": None}
        unit, ui_step = "%", 5
    sound_dependency = section == "sound" and key != "enabled"
    requirements = []
    if section == "sound":
        requirements = ["sound_effects_backend_ready"]
    elif section == "dock":
        requirements = ["taskbar_or_dockbar_app_content_active"]
    elif key == "navigationOpenTrigger":
        requirements = ["navigation_logo_present"]
    return {
        "id": setting_id, "storage_key": f"{section}.{key}", "label": label, "description": description,
        "provider": SETTINGS_PROVIDER, "type": value_type, "default": default, "default_source": "schema_16",
        "constraints": constraints, "unit": unit, "ui_step": ui_step, "effect": "live_binding",
        "dependencies": ([{"id": "shell.sound.enabled", "equals": True, "ui": "collapse"}]
                         if sound_dependency else []),
        "conditions": {"shells": ["hikai"], "compositors": ["hyprland", "niri", "mango"],
                       "runtime_requirements": requirements},
        "availability": {"status": "supported", "reason": "qualified_pilot_read"},
        "access": {"read": True, "write": False, "verify_runtime": False},
    }


class SettingsProtocolError(ValueError):
    pass


def unique_fields(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate JSON key")
        result[key] = value
    return result


def reject_json_constant(_):
    raise ValueError("non-JSON constant")


def strict_json(data):
    return json.loads(data.decode("utf-8"), object_pairs_hook=unique_fields, parse_constant=reject_json_constant)


def preference_snapshot():
    # This protocol reads the canonical home location. UI/test overrides belong to the regular CLI.
    path = Path.home() / "hakucfg/hikai/hikai-shell.json"
    try:
        parent = open_parent(path, False)
    except FileNotFoundError:
        return None, DEFAULTS, "default_derived", None
    until = time.monotonic() + 0.25
    try:
        while True:
            try:
                fcntl.flock(parent, fcntl.LOCK_SH | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                remaining = until - time.monotonic()
                if remaining <= 0:
                    raise SettingsProtocolError("preferences_busy") from None
                time.sleep(min(0.01, remaining))
        try:
            with open_preferences(parent, path.name) as (stream, before):
                if before.st_size > PREFERENCES_BYTES:
                    raise SettingsProtocolError("preferences_too_large")
                contents = stream.read(PREFERENCES_BYTES + 1)
                after = os.fstat(stream.fileno())
                try:
                    current = os.stat(path.name, dir_fd=parent, follow_symlinks=False)
                except FileNotFoundError:
                    raise SettingsProtocolError("preferences_changed") from None
                signatures = {(s.st_dev, s.st_ino, s.st_size, s.st_mtime_ns, s.st_ctime_ns)
                              for s in (before, after, current)}
                if len(signatures) != 1:
                    raise SettingsProtocolError("preferences_changed")
                if len(contents) > PREFERENCES_BYTES:
                    raise SettingsProtocolError("preferences_too_large")
        except FileNotFoundError:
            return None, DEFAULTS, "default_derived", None
    finally:
        os.close(parent)
    raw = strict_json(contents)
    values, migrated = migrate(raw)
    return raw, values, "migrated_in_memory" if migrated else "persisted", "sha256:" + hashlib.sha256(contents).hexdigest()


def setting_value(setting_id, raw, values, source):
    _, section, key = setting_id.split(".")
    value = values[section][key]
    existing_section = raw.get(section) if raw else None
    original = existing_section.get(key) if isinstance(existing_section, dict) else None
    quality = ("persisted" if type(original) is type(value) and original == value else source)
    state = {"source": quality, "value": value}
    if quality == "persisted":
        state["persisted"] = original
    dependency = {"status": "none"}
    if section == "sound" and key != "enabled":
        enabled = values["sound"]["enabled"]
        dependency = {"status": "satisfied" if enabled else "inactive", "id": "shell.sound.enabled",
                      "evidence": "preference_snapshot"}
    definition = setting_definition(setting_id)
    return {"id": setting_id, "type": definition["type"], "unit": definition["unit"],
            "preference": state, "dependency": dependency,
            "effective": {"status": "unverified", "reason": "no_authoritative_runtime_observation"}}


def settings_response(data):
    response = {"version": SETTINGS_PROTOCOL, "preference_schema": DEFAULTS["version"],
                "provider": SETTINGS_PROVIDER, "request_id": None, "op": None}
    try:
        if len(data) > REQUEST_BYTES:
            raise SettingsProtocolError("request_too_large")
        request = strict_json(data)
        if type(request) is not dict:
            raise SettingsProtocolError("invalid_request")
        request_id = request.get("request_id")
        if not isinstance(request_id, str) or not REQUEST_ID.fullmatch(request_id):
            raise SettingsProtocolError("invalid_request_id")
        response["request_id"] = request_id
        op = request.get("op")
        if op not in ("capabilities", "describe", "get"):
            raise SettingsProtocolError("unsupported_operation")
        response["op"] = op
        if type(request.get("version")) is not int or request["version"] != SETTINGS_PROTOCOL:
            raise SettingsProtocolError("unsupported_protocol")
        expected = {"version", "request_id", "op"}
        if op != "capabilities":
            expected.add("ids")
        if request.keys() != expected:
            raise SettingsProtocolError("invalid_request_fields")
        if op == "capabilities":
            return {**response, "status": "ok", "ids": list(PILOT_LABELS), "write": False}
        ids = request["ids"]
        if (type(ids) is not list or not 1 <= len(ids) <= MAX_SETTING_IDS or any(
                not isinstance(i, str) or len(i) > 96 or not SETTING_ID.fullmatch(i) for i in ids
        ) or len(set(ids)) != len(ids)):
            raise SettingsProtocolError("invalid_setting_ids")
        if any(i not in PILOT_LABELS for i in ids):
            raise SettingsProtocolError("unsupported_setting")
        if op == "describe":
            return {**response, "status": "ok", "settings": [setting_definition(i) for i in ids]}
    except SettingsProtocolError as error:
        return {**response, "status": str(error)}
    except (ValueError, RecursionError):
        return {**response, "status": "invalid_json"}
    try:
        raw, values, source, revision = preference_snapshot()
    except SettingsProtocolError as error:
        return {**response, "status": str(error)}
    except OSError:
        return {**response, "status": "preferences_unavailable"}
    except (ValueError, RecursionError):
        return {**response, "status": "preferences_invalid"}
    return {**response, "status": "ok", "document_source": source, "revision": revision,
            "settings": [setting_value(i, raw, values, source) for i in ids]}


def serve_settings_protocol():
    response = settings_response(sys.stdin.buffer.read(REQUEST_BYTES + 1))
    payload = json.dumps(response, ensure_ascii=True, separators=(",", ":")).encode("ascii")
    if len(payload) + 1 > RESPONSE_BYTES:
        payload = json.dumps({"version": SETTINGS_PROTOCOL, "preference_schema": DEFAULTS["version"],
                              "provider": SETTINGS_PROVIDER, "request_id": response["request_id"],
                              "op": response["op"], "status": "response_too_large"}).encode("ascii")
    sys.stdout.buffer.write(payload + b"\n")


if __name__ == "__main__":
    if sys.argv[1:] == ["settings-protocol"]:
        serve_settings_protocol()
        sys.exit(0)
    try:
        print(json.dumps(run(sys.argv[1] if len(sys.argv) == 2 else "")))
    except (OSError, ValueError, UnicodeError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
