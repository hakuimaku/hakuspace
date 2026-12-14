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
import secrets
import selectors
import stat
import subprocess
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
RUNTIME_SETTINGS_PROTOCOL = 2
SETTINGS_PROVIDER = "hakuspace.hikai.shell"
RUNTIME_VERSION = 1
RUNTIME_IDS = ("shell.sound.volume", "shell.sound.controls", "shell.sound.hover")
RUNTIME_PROVIDER = "hakuspace.hikai.sound"
REVISION = re.compile(r"sha256:[a-f0-9]{64}", re.ASCII)
INSTANCE_ID = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9_-]{5,63}", re.ASCII)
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
        payload = (json.dumps(values, indent=2) + "\n").encode("ascii")
        with os.fdopen(fd, "wb") as stream:
            os.fchmod(stream.fileno(), mode)
            stream.write(payload)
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
        return document_revision(payload)
    finally:
        try:
            os.unlink(temp_name, dir_fd=parent_fd)
        except FileNotFoundError:
            pass


def run(action):
    """Persist shell edits and synchronize explicitly saved Dock icon sizes."""
    if action not in ("read", "write", "check", "reset"):
        raise ValueError("usage: hikai_settings_ctl.py read|write|check|reset")
    override = os.environ.get("HAKUSPACE_HIKAI_SETTINGS_FILE")
    path = Path(os.path.abspath(override or canonical_preferences()))
    if action == "read":
        _, values, source, revision = preference_snapshot(path)
        return {"ok": True, "path": str(path), "values": values,
                "needsMigration": source == "migrated_in_memory",
                "observation": store_observation(revision, source, override)}
    ui_base = os.environ.get("HAKUSPACE_HIKAI_UI_BASE") if action == "write" else None
    try:
        parent_fd = open_parent(path, action in ("write", "reset"))
    except FileNotFoundError:
        return {"ok": True, "path": str(path), "values": copy.deepcopy(DEFAULTS), "needsMigration": False}
    try:
        fcntl.flock(parent_fd, fcntl.LOCK_EX)
        if ui_base is None:
            values, mode, migrated = read_file(parent_fd, path.name)
        else:
            contents, metadata = read_bounded_file(parent_fd, path.name)
            if ui_base != (document_revision(contents) if contents is not None else "missing"):
                raise SettingsProtocolError("Preferences changed on disk. Review the refreshed draft before applying.")
            values, migrated = migrate(strict_json(contents)) if contents is not None else (copy.deepcopy(DEFAULTS), False)
            mode = stat.S_IMODE(metadata.st_mode) & 0o640 if metadata else 0o600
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
            revision = replace_file(parent_fd, path.name, values, mode)
            return {"ok": True, "path": str(path), "values": values, "needsMigration": False,
                    "observation": store_observation(revision, "persisted", override)}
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


def canonical_preferences():
    return Path.home() / "hakucfg/hikai/hikai-shell.json"


def document_revision(contents):
    return "sha256:" + hashlib.sha256(contents).hexdigest()


def store_observation(revision, source, override):
    return {"revision": revision, "source": source, "canonical": not bool(override)}


def read_bounded_file(parent, name):
    try:
        with open_preferences(parent, name) as (stream, before):
            if before.st_size > PREFERENCES_BYTES:
                raise SettingsProtocolError("preferences_too_large")
            contents = stream.read(PREFERENCES_BYTES + 1)
            after = os.fstat(stream.fileno())
            try:
                current = os.stat(name, dir_fd=parent, follow_symlinks=False)
            except FileNotFoundError:
                raise SettingsProtocolError("preferences_changed") from None
            signatures = {(s.st_dev, s.st_ino, s.st_size, s.st_mtime_ns, s.st_ctime_ns)
                          for s in (before, after, current)}
            if len(signatures) != 1:
                raise SettingsProtocolError("preferences_changed")
            if len(contents) > PREFERENCES_BYTES:
                raise SettingsProtocolError("preferences_too_large")
            return contents, before
    except FileNotFoundError:
        return None, None


def preference_snapshot(path=None):
    path = canonical_preferences() if path is None else path
    try:
        parent = open_parent(path, False)
    except FileNotFoundError:
        return None, copy.deepcopy(DEFAULTS), "default_derived", None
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
        contents, _ = read_bounded_file(parent, path.name)
    finally:
        os.close(parent)
    if contents is None:
        return None, copy.deepcopy(DEFAULTS), "default_derived", None
    raw = strict_json(contents)
    values, migrated = migrate(raw)
    return raw, values, "migrated_in_memory" if migrated else "persisted", document_revision(contents)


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


class RuntimeObservationError(ValueError):
    pass


def runtime_environment():
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", ""))
    if not runtime.is_absolute():
        raise RuntimeObservationError("runtime_directory_unavailable")
    info = runtime.lstat()
    if (not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid()
            or stat.S_IMODE(info.st_mode) != 0o700 or runtime.resolve(strict=True) != runtime):
        raise RuntimeObservationError("runtime_directory_unavailable")
    config = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    if not config.is_absolute():
        raise RuntimeObservationError("runtime_configuration_unavailable")
    env = {"HOME": str(Path.home()), "LANG": "C.UTF-8", "XDG_RUNTIME_DIR": str(runtime),
           "XDG_CONFIG_HOME": str(config)}
    display = os.environ.get("WAYLAND_DISPLAY")
    if display:
        if not re.fullmatch(r"[A-Za-z0-9_.-]{1,64}", display) or display in (".", ".."):
            raise RuntimeObservationError("runtime_display_unavailable")
        socket = (runtime / display).lstat()
        if not stat.S_ISSOCK(socket.st_mode) or socket.st_uid != os.getuid():
            raise RuntimeObservationError("runtime_display_unavailable")
        env["WAYLAND_DISPLAY"] = display
    return env, (config / "quickshell/hakuspace/shell.qml").resolve(strict=True)


@contextmanager
def trusted_quickshell():
    path = Path("/usr/bin/quickshell")
    for directory in path.parents:
        info = directory.lstat()
        if not stat.S_ISDIR(info.st_mode) or info.st_uid != 0 or info.st_mode & 0o022:
            raise RuntimeObservationError("untrusted_runtime_client")
    fd = os.open(path, os.O_PATH | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != 0 or info.st_mode & 0o022 or not info.st_mode & 0o111:
            raise RuntimeObservationError("untrusted_runtime_client")
        yield fd, info
    finally:
        os.close(fd)


def quickshell_command(fd, args, env, deadline, count, limit):
    if time.monotonic() >= deadline:
        raise RuntimeObservationError("runtime_timeout")
    with subprocess.Popen([f"/proc/self/fd/{fd}", *args], stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, pass_fds=(fd,),
                          cwd="/", env=env) as child, selectors.DefaultSelector() as selector:
        count[0] += 1
        try:
            selector.register(child.stdout, selectors.EVENT_READ)
            output = bytearray()
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0 or not selector.select(remaining):
                    raise RuntimeObservationError("runtime_timeout")
                data = os.read(child.stdout.fileno(), min(4096, limit + 1 - len(output)))
                if not data:
                    break
                output.extend(data)
                if len(output) > limit:
                    raise RuntimeObservationError("runtime_output_too_large")
            if child.wait(timeout=max(0.0, deadline - time.monotonic())) != 0:
                raise RuntimeObservationError("runtime_ipc_unavailable")
        except subprocess.TimeoutExpired:
            raise RuntimeObservationError("runtime_timeout") from None
        finally:
            if child.returncode is None:
                child.kill()
                child.wait()
    try:
        if args[0] == "list" and output.strip() == b"No running instances.":
            return []
        return strict_json(output)
    except (ValueError, RecursionError):
        raise RuntimeObservationError("invalid_runtime_response") from None


def runtime_session(rows, config):
    if not isinstance(rows, list) or len(rows) > 32:
        raise RuntimeObservationError("invalid_runtime_response")
    matches = []
    for row in rows:
        if not isinstance(row, dict) or not isinstance(row.get("config_path"), str):
            raise RuntimeObservationError("invalid_runtime_response")
        if Path(row["config_path"]).resolve() != config:
            continue
        instance, shell_id, pid = (row.get(key) for key in ("id", "shell_id", "pid"))
        if (not isinstance(instance, str) or not INSTANCE_ID.fullmatch(instance)
                or not isinstance(shell_id, str) or not INSTANCE_ID.fullmatch(shell_id)
                or type(pid) is not int or not 1 <= pid <= 2**31 - 1):
            raise RuntimeObservationError("invalid_runtime_response")
        matches.append((instance, shell_id, pid))
    if len(matches) != 1:
        raise RuntimeObservationError("ambiguous_runtime" if matches else "runtime_absent")
    return matches[0]


def process_identity(pid, executable):
    proc = Path("/proc") / str(pid)
    if proc.stat().st_uid != os.getuid() or not os.path.samestat((proc / "exe").stat(), executable):
        raise RuntimeObservationError("untrusted_runtime_instance")
    with (proc / "stat").open("rb") as stream:
        tail = stream.read(4096).rsplit(b")", 1)[-1].split()
    if len(tail) < 20 or tail[0] in (b"Z", b"X") or not tail[19].isdigit():
        raise RuntimeObservationError("runtime_session_changed")
    return tail[19]


RUNTIME_STORE_FLAGS = ("wayland", "compositor_ready", "ready", "loading", "saving", "pending", "dirty", "conflicted", "invalid")
RUNTIME_SOURCES = ("default_derived", "persisted", "migrated_in_memory")


def validate_runtime_sample(sample, session, nonce, ids, started_ms):
    flags = set(RUNTIME_STORE_FLAGS)
    if (type(sample) is not dict or sample.keys() != flags | set(
            "version provider nonce instance shell_id pid shell compositor canonical revision source sound settings sampled_ms".split())
            or type(sample["version"]) is not int or sample["version"] != RUNTIME_VERSION
            or sample["provider"] != RUNTIME_PROVIDER or sample["nonce"] != nonce
            or type(sample["pid"]) is not int or (sample["instance"], sample["shell_id"], sample["pid"]) != session
            or sample["shell"] not in ("hikai", "classic") or sample["compositor"] not in ("hyprland", "niri", "mango", "ext", "none")
            or any(type(sample[key]) is not bool for key in flags)
            or (sample["canonical"] is not None and type(sample["canonical"]) is not bool)
            or sample["source"] not in (None, *RUNTIME_SOURCES)):
        raise RuntimeObservationError("invalid_runtime_response")
    revision = sample["revision"]
    if (sample["source"] in (None, "default_derived") and revision is not None or
            sample["source"] in ("persisted", "migrated_in_memory") and
            (not isinstance(revision, str) or not REVISION.fullmatch(revision))):
        raise RuntimeObservationError("invalid_runtime_response")
    now_ms = time.time_ns() // 1_000_000
    sampled = sample["sampled_ms"]
    if type(sampled) is not int or not started_ms <= sampled <= now_ms or now_ms - sampled > 1000:
        raise RuntimeObservationError("stale_runtime_sample")
    sound = sample["sound"]
    if (type(sound) is not dict or sound.keys() != {"master", "enabled", "available", "master_draft", "daemon", "mute"}
            or any(type(sound[key]) is not bool for key in ("master", "enabled", "available", "master_draft"))
            or sound["daemon"] not in ("ready", "starting", "stopped", "failed")
            or sound["mute"] not in ("reported_muted", "reported_unmuted", "unknown")):
        raise RuntimeObservationError("invalid_runtime_response")
    rows = sample["settings"]
    if not isinstance(rows, list) or len(rows) != len(ids):
        raise RuntimeObservationError("invalid_runtime_response")
    for row, setting_id in zip(rows, ids):
        if (type(row) is not dict or row.keys() != {"id", "value", "draft", "conflict"} or row["id"] != setting_id
                or type(row["draft"]) is not bool or type(row["conflict"]) is not bool
                or (type(row["value"]) is not int or not SOUND_VOLUME_MIN <= row["value"] <= SOUND_VOLUME_MAX
                    if setting_id == RUNTIME_IDS[0] else type(row["value"]) is not bool)):
            raise RuntimeObservationError("invalid_runtime_response")


def runtime_observation(ids, source, revision):
    count = [0]
    try:
        env, config = runtime_environment()
        deadline = time.monotonic() + 0.7
        with trusted_quickshell() as (fd, executable):
            def selected_session():
                rows = quickshell_command(fd, ["list", "--all", "--json"], env, deadline, count, 16384)
                return runtime_session(rows, config)

            session = selected_session()
            identity = process_identity(session[2], executable)
            nonce = secrets.token_hex(16)
            started_ms = time.time_ns() // 1_000_000
            sample = quickshell_command(fd, ["ipc", "--id", session[0], "call", "hikaiSettingsObservation",
                                             "observeV1", nonce, ",".join(ids)], env, deadline, count, 4096)
            if selected_session() != session or process_identity(session[2], executable) != identity:
                raise RuntimeObservationError("runtime_session_changed")
        validate_runtime_sample(sample, session, nonce, ids, started_ms)
        if sample["canonical"] is False:
            raise RuntimeObservationError("preference_override")
        try:
            current = preference_snapshot()[2:]
        except (OSError, ValueError, RecursionError):
            current = None
        correlation = "matched"
        if current != (source, revision):
            correlation = "preference_changed"
        elif revision is None or sample["canonical"] is not True:
            correlation = "revision_unavailable"
        elif (sample["source"], sample["revision"]) != (source, revision):
            correlation = "revision_mismatch"
        age = time.time_ns() // 1_000_000 - sample["sampled_ms"]
        if not 0 <= age <= 1000:
            raise RuntimeObservationError("stale_runtime_sample")
        runtime = {key: sample[key] for key in (*RUNTIME_STORE_FLAGS, "version", "provider", "instance", "shell",
                                               "compositor", "revision", "source", "sound")}
        runtime.update(status="observed", correlation=correlation, age_ms=age, ipc_calls=count[0],
                       wayland=sample["wayland"] and "WAYLAND_DISPLAY" in env)
        return runtime, {row["id"]: row for row in sample["settings"]}
    except RuntimeObservationError as error:
        reason = str(error)
    except (OSError, ValueError, RecursionError):
        reason = "runtime_unavailable"
    return {"status": "unavailable", "reason": reason, "ipc_calls": count[0]}, {}


def classify_effective(row, observation, runtime):
    if not observation:
        return {"status": "unverified", "reason": runtime["reason"]}
    sound = runtime["sound"]
    checks = (
        (runtime["shell"] != "hikai", "inactive", "classic_shell"),
        (not runtime["wayland"] or runtime["compositor"] not in ("hyprland", "niri", "mango"), "unavailable", "unsupported_compositor"),
        (not runtime["compositor_ready"], "unavailable", "compositor_unconfirmed"),
        (observation["conflict"], "conflict", "target_conflict"),
        (runtime["conflicted"], "conflict", "store_conflict"),
        (not runtime["ready"] or runtime["invalid"], "unverified", "store_unavailable"),
        (runtime["loading"] or runtime["saving"] or runtime["pending"], "unverified", "store_busy"),
        (observation["draft"] or sound["master_draft"], "unverified", "draft_active"),
        (runtime["correlation"] != "matched", "unverified", runtime["correlation"]),
        (observation["value"] != row["preference"]["value"] or sound["master"] != (row["dependency"]["status"] == "satisfied"),
         "unverified", "consumer_mismatch"),
        (not sound["master"] or not sound["enabled"], "inactive", "sound_disabled"),
        (not sound["available"] or sound["daemon"] != "ready", "unavailable", "sound_backend_unavailable"),
    )
    for applies, status, reason in checks:
        if applies:
            return {"status": status, "reason": reason}
    return {"status": "verified", "reason": "configured_consumer", "value": observation["value"]}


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
        version = request.get("version")
        if type(version) is not int or version not in (SETTINGS_PROTOCOL, RUNTIME_SETTINGS_PROTOCOL):
            raise SettingsProtocolError("unsupported_protocol")
        response["version"] = version
        expected = {"version", "request_id", "op"}
        if op != "capabilities":
            expected.add("ids")
        if request.keys() != expected:
            raise SettingsProtocolError("invalid_request_fields")
        if op == "capabilities":
            capabilities = {**response, "status": "ok", "ids": list(PILOT_LABELS), "write": False}
            if version == RUNTIME_SETTINGS_PROTOCOL:
                capabilities["runtime_ids"] = list(RUNTIME_IDS)
            return capabilities
        ids = request["ids"]
        if (type(ids) is not list or not 1 <= len(ids) <= MAX_SETTING_IDS or any(
                not isinstance(i, str) or len(i) > 96 or not SETTING_ID.fullmatch(i) for i in ids
        ) or len(set(ids)) != len(ids)):
            raise SettingsProtocolError("invalid_setting_ids")
        if any(i not in PILOT_LABELS for i in ids):
            raise SettingsProtocolError("unsupported_setting")
        if op == "describe":
            definitions = [setting_definition(i) for i in ids]
            if version == RUNTIME_SETTINGS_PROTOCOL:
                for definition in definitions:
                    definition["access"]["verify_runtime"] = definition["id"] in RUNTIME_IDS
            return {**response, "status": "ok", "settings": definitions}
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
    output = {**response, "status": "ok", "document_source": source, "revision": revision,
              "settings": [setting_value(i, raw, values, source) for i in ids]}
    if version == RUNTIME_SETTINGS_PROTOCOL:
        requested = [i for i in ids if i in RUNTIME_IDS]
        output["runtime"] = None
        if requested:
            runtime, observed = runtime_observation(requested, source, revision)
            output["runtime"] = runtime
            for row in output["settings"]:
                if row["id"] in requested:
                    observation = observed.get(row["id"])
                    row["observed"] = {key: observation[key] for key in ("value", "draft", "conflict")} if observation else None
                    row["effective"] = classify_effective(row, observation, runtime)
    return output


def serve_settings_protocol():
    response = settings_response(sys.stdin.buffer.read(REQUEST_BYTES + 1))
    payload = json.dumps(response, ensure_ascii=True, separators=(",", ":")).encode("ascii")
    if len(payload) + 1 > RESPONSE_BYTES:
        payload = json.dumps({"version": response["version"], "preference_schema": DEFAULTS["version"],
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
