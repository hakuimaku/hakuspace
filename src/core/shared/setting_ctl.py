#!/usr/bin/env python3
# HAKU-DESC: Reads and atomically updates supported literal assignments in the user settings file.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"settings","interface":"setting_ctl.py"}
# HAKU-TAGS: settings, bash, validation
"""Read and atomically update the supported user options in setting.sh."""
import hashlib
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import NamedTuple

KINDS = {
    "WELCOME_MSG": "bool", "NIGHT_LIGHT_TEMPERATURE": "int", "SCREENSHOT_DIR": "path",
    "WALL_DIR": "path", "WALL_MPV_DIR": "path", "WALL_INTERVAL": "int",
    "ACCENT_COLOR_BASED_ON_WALLPAPER": "bool", "AWWW_OPTS": "text", "ACCENT_COLOR_MODE": "enum",
    "SCREENREC_SAVE_DIR": "path", "REC_COMMAND": "required", "REC_OPTS": "text",
    "HAKU_CLOCK_FONT_SIZE": "int", "HAKU_GENERAL_FONT_SIZE": "int",
    "HAKU_TERMINAL_FONT_SIZE": "int", "RAM_THRESHOLD_MB": "int", "EXIT_APP_LIST_USER": "list",
}
ASSIGNMENT = re.compile(r"^([ \t]*)([A-Za-z_][A-Za-z_0-9]*)=([^\r\n]*)(\r?\n?)$")
HOME = re.compile(r"\$(?:HOME\b|\{HOME\})")


def fail(message):
    raise ValueError(message)


def split_comment(raw):
    """Find a trailing comment without splitting inside quoted shell text."""
    quote = None
    escaped = False
    for index, char in enumerate(raw):
        if escaped:
            escaped = False
        elif char == "\\" and quote != "'":
            escaped = True
        elif quote:
            if char == quote:
                quote = None
        elif char in "\"'":
            quote = char
        elif char == "#" and (index == 0 or raw[index - 1].isspace()):
            return raw[:index].rstrip(), raw[len(raw[:index].rstrip()):]
    return raw.rstrip(), raw[len(raw.rstrip()):]


def parse_word(raw):
    """Read supported shell literals without evaluating commands or variables."""
    if not raw:
        return ""
    if raw[0] == "'" and raw.endswith("'") and "'" not in raw[1:-1]:
        return raw[1:-1]
    if raw[0] == '"' and raw.endswith('"'):
        raw = raw[1:-1]
        result = ""
        index = 0
        while index < len(raw):
            char = raw[index]
            if char == "\\":
                index += 1
                if index >= len(raw) or raw[index] not in '\\"$`':
                    fail("unsupported escape")
                result += raw[index]
            elif char == "$":
                match = HOME.match(raw, index)
                if not match:
                    fail("unsupported expansion")
                result += match.group()
                index = match.end() - 1
            elif char in '"`':
                fail("unsupported quoting")
            else:
                result += char
            index += 1
        return result
    if re.fullmatch(r"[A-Za-z0-9_./:+-]+", raw) or re.fullmatch(r"\$(?:HOME|\{HOME\})(?:/[A-Za-z0-9_./:+-]+)*", raw):
        return raw
    fail("unsupported shell expression")


def parse_value(raw, kind):
    if kind == "list":
        if not raw.startswith("(") or not raw.endswith(")"):
            fail("unsupported array")
        body = raw[1:-1].strip()
        if not body:
            return []
        # Canonical arrays contain quoted words; spaces inside words are preserved.
        words = re.findall(r'"(?:\\.|[^"\\])*"|\'(?:[^\']*)\'|[^\s]+', body)
        if " ".join(words) != body or any(not word.startswith(("\"", "'")) for word in words):
            fail("unsupported array syntax")
        return [parse_word(word) for word in words]
    value = parse_word(raw)
    if kind == "bool":
        if raw not in ("true", "false"):
            fail("expected true or false")
        return raw == "true"
    if kind == "int":
        if not re.fullmatch(r"[1-9][0-9]*", raw):
            fail("expected positive integer")
        return int(raw)
    if kind == "enum" and value not in ("vivid", "dominant", "brightest", "saturated"):
        fail("invalid accent mode")
    if kind in ("path", "required", "enum") and not value:
        fail("empty value")
    return value


def inspect(content):
    """Index managed assignments and report duplicates or unsupported syntax."""
    lines = content.splitlines(keepends=True)
    values, positions, unsupported, duplicates = {}, {}, [], []
    version = ""
    for index, line in enumerate(lines):
        match = ASSIGNMENT.match(line)
        if not match:
            continue
        key = match.group(2)
        if key not in KINDS and key != "SETTING_VERSION":
            continue
        if key in positions:
            duplicates.append(key)
            continue
        positions[key] = index
        raw, _ = split_comment(match.group(3))
        try:
            # Zero is a valid saved RAM threshold, while other integer options stay positive.
            value = 0 if key == "RAM_THRESHOLD_MB" and raw == "0" else parse_value(raw, "text" if key == "SETTING_VERSION" else KINDS[key])
            if key == "SETTING_VERSION":
                version = value
            else:
                values[key] = value
        except ValueError:
            if key in KINDS:
                unsupported.append(key)
    return lines, values, positions, sorted(set(unsupported)), sorted(set(KINDS) - positions.keys()), sorted(set(duplicates)), version


def validate(key, value):
    kind = KINDS[key]
    if key == "RAM_THRESHOLD_MB":
        valid = type(value) is int and 0 <= value <= 2048
    elif kind == "bool":
        valid = type(value) is bool
    elif kind == "int":
        valid = type(value) is int and value > 0
    elif kind == "list":
        valid = isinstance(value, list) and all(isinstance(item, str) and item and not any(char in item for char in "\n\r\0") for item in value)
    else:
        valid = isinstance(value, str) and not any(char in value for char in "\n\r\0") and (kind not in ("path", "required", "enum") or bool(value))
        if kind == "enum":
            valid = valid and value in ("vivid", "dominant", "brightest", "saturated")
    if not valid:
        fail(f"{key}: invalid {kind} value")


def quote(value, home=False):
    result = '"'
    index = 0
    while index < len(value):
        match = HOME.match(value, index) if home else None
        if match:
            result += match.group()
            index = match.end()
            continue
        char = value[index]
        result += "\\" + char if char in '\\"$`' else char
        index += 1
    return result + '"'


def serialize(key, value, original=""):
    kind = KINDS[key]
    if kind == "bool":
        return "true" if value else "false"
    if kind == "int":
        return str(value)
    if kind == "list":
        return "(" + " ".join(quote(item) for item in value) + ")"
    # Keep literal HOME text literal when the original assignment explicitly quoted it that way.
    literal_home = original.startswith("'") or "\\$HOME" in original or "\\${HOME}" in original
    return quote(value, kind in ("path", "required") and not literal_home)


def response(path, content):
    _, values, _, unsupported, missing, duplicates, version = inspect(content)
    return {"ok": True, "path": str(path), "settingVersion": version, "values": values,
            "unsupportedKeys": unsupported, "missingKeys": missing, "duplicateKeys": duplicates}


def run(action):
    """Validate requested edits, preserve other lines, and atomically replace the file."""
    path = Path(os.environ.get("HAKUSPACE_SETTING_FILE") or Path.home() / "hakucfg/setting.sh")
    content = path.read_bytes().decode("utf-8")
    data = response(path, content)
    if action == "read":
        return data
    if data["duplicateKeys"]:
        fail("duplicate assignments: " + ", ".join(data["duplicateKeys"]))
    if action == "check":
        if data["unsupportedKeys"] or data["missingKeys"]:
            fail("unsupported or missing managed settings")
        checked = subprocess.run(["bash", "-n", str(path)], capture_output=True, text=True)
        if checked.returncode:
            fail(checked.stderr.strip() or "bash syntax check failed")
        return data
    if action != "write":
        fail("usage: setting_ctl.py read|write|check")
    payload = json.loads(os.environ.get("HAKUSPACE_SETTINGS_JSON", ""))
    if not isinstance(payload, dict):
        fail("settings payload must be an object")
    lines, _, positions, unsupported, missing, _, _ = inspect(content)
    for key, value in payload.items():
        if key not in KINDS:
            fail(f"{key}: unknown or read-only setting")
        if key in unsupported or key in missing:
            fail(f"{key}: unsupported or missing assignment")
        validate(key, value)
        match = ASSIGNMENT.match(lines[positions[key]])
        original, comment = split_comment(match.group(3))
        lines[positions[key]] = match.group(1) + key + "=" + serialize(key, value, original) + comment + match.group(4)
    updated = "".join(lines)
    if not payload:
        return data
    original_stat = path.stat()
    temp_name = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, prefix=".setting-", delete=False) as temp:
            temp_name = temp.name
            temp.write(updated)
            temp.flush()
            os.fchmod(temp.fileno(), stat.S_IMODE(original_stat.st_mode))
            os.fsync(temp.fileno())
        checked = subprocess.run(["bash", "-n", temp_name], capture_output=True, text=True)
        if checked.returncode:
            fail(checked.stderr.strip() or "bash syntax check failed")
        os.replace(temp_name, path)
        temp_name = None
    finally:
        if temp_name is not None:
            os.unlink(temp_name)
    return response(path, updated)


PROVIDER = "hakuspace.general.settings"
PREFERENCE_SCHEMA = 1
SCALAR_PROTOCOL = 4
SCALAR_OPERATIONS = ("capabilities", "list", "describe", "get")
REQUEST_BYTES = 2048
RESPONSE_BYTES = 16384
MAX_PREF_BYTES = 65536
MAX_SCALAR_IDS = 256
MAX_SCALAR_PAGE = 24
MAX_SETTING_IDS = 10
MAX_SETTING_ID_BYTES = 96
SETTING_ID = re.compile(r"[A-Za-z][A-Za-z0-9]*(?:\.[A-Za-z][A-Za-z0-9]*){1,4}", re.ASCII)
REQUEST_ID = re.compile(r"[a-zA-Z0-9_-]{1,48}", re.ASCII)


class GeneralProtocolError(Exception):
    pass


class GeneralScalar(NamedTuple):
    catalog_id: str
    default: bool | int | str
    domain: tuple
    label: str
    description: str
    aliases: tuple = ()
    unit: str | None = None
    ui_step: int | None = None
    dependencies: tuple = ()

    @property
    def kind(self):
        return {bool: "boolean", int: "integer", str: "enum"}[type(self.default)]


GENERAL_FIELDS = {
    "general.settings.accentColorBasedOnWallpaper": GeneralScalar(
        "ACCENT_COLOR_BASED_ON_WALLPAPER", True, (),
        "Accent from wallpaper", "Use a color from the active wallpaper for interface highlights.",
        aliases=("accent from wallpaper", "wallpaper accent"),
    ),
    "general.settings.accentColorMode": GeneralScalar(
        "ACCENT_COLOR_MODE", "vivid", ("vivid", "dominant", "brightest", "saturated"),
        "Wallpaper accent color", "Choose how the wallpaper accent color is extracted when enabled.",
        aliases=("wallpaper accent color", "accent color mode"),
        dependencies=(("general.settings.accentColorBasedOnWallpaper", True, "disable"),),
    ),
    "general.settings.hakuClockFontSize": GeneralScalar(
        "HAKU_CLOCK_FONT_SIZE", 10, (1, None, 1),
        "Widget clock size", "Clock font size for the Haku idle widget (backend accepts any integer >= 1; UI caps at 256).",
        aliases=("widget clock size", "haku clock font size"), ui_step=1,
    ),
    "general.settings.hakuGeneralFontSize": GeneralScalar(
        "HAKU_GENERAL_FONT_SIZE", 11, (1, None, 1),
        "Widget text size", "General text font size for the Haku idle widget (backend accepts any integer >= 1; UI caps at 256).",
        aliases=("widget text size", "haku general font size"), ui_step=1,
    ),
    "general.settings.hakuTerminalFontSize": GeneralScalar(
        "HAKU_TERMINAL_FONT_SIZE", 14, (1, None, 1),
        "Widget terminal size", "Terminal font size for the Haku idle widget (backend accepts any integer >= 1; UI caps at 256).",
        aliases=("widget terminal size", "haku terminal font size"), ui_step=1,
    ),
    "general.settings.nightLightTemperature": GeneralScalar(
        "NIGHT_LIGHT_TEMPERATURE", 4000, (1, None, 1),
        "Night light warmth", "Color temperature for Night Light in Kelvin (backend accepts any integer >= 1; UI uses 1000-6500 step 100).",
        aliases=("night light warmth", "night light temperature"), unit="K", ui_step=100,
    ),
    "general.settings.ramThresholdMb": GeneralScalar(
        "RAM_THRESHOLD_MB", 300, (0, 2048, 1),
        "RAM warning threshold", "Memory threshold in MB for flagging processes in the session exit dialog.",
        aliases=("ram warning threshold", "ram threshold"), unit="MB", ui_step=1,
    ),
    "general.settings.wallInterval": GeneralScalar(
        "WALL_INTERVAL", 300, (1, None, 1),
        "Change wallpaper every", "Delay in seconds between script-driven random wallpaper changes (backend accepts any integer >= 1; UI caps at 86400).",
        aliases=("wallpaper interval", "change wallpaper every"), unit="s", ui_step=1,
    ),
    "general.settings.welcomeMsg": GeneralScalar(
        "WELCOME_MSG", True, (),
        "Welcome message", "Show a welcome notification when the desktop session starts.",
        aliases=("welcome message", "welcome notification"),
    ),
}


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate JSON key")
        result[key] = value
    return result


def reject_constant(_):
    raise ValueError("non-JSON constant")


def strict_json(data):
    return json.loads(data.decode("utf-8"), object_pairs_hook=unique_object, parse_constant=reject_constant)


def document_revision(raw):
    return "sha256:" + hashlib.sha256(raw).hexdigest()


def scalar_availability():
    return {"status": "supported", "shells": ["hikai", "classic"], "compositors": ["hyprland", "niri", "mango"]}


def scalar_summary(setting_id, field):
    return {"id": setting_id, "label": field.label, "type": field.kind, "availability": scalar_availability()}


def scalar_definition(setting_id, field):
    constraints = {}
    if field.kind == "integer":
        low, high, step = field.domain
        constraints = {"minimum": low, "maximum": high, "quantum": step}
    elif field.kind == "enum":
        constraints = {"values": list(field.domain)}
    dependencies = [
        {"id": target, "behavior": behavior, "equals": condition}
        for target, condition, behavior in field.dependencies
    ]
    return {
        **scalar_summary(setting_id, field),
        "catalog_id": field.catalog_id, "storage_key": field.catalog_id,
        "default": field.default, "description": field.description, "aliases": list(field.aliases),
        "constraints": constraints, "unit": field.unit, "ui_step": field.ui_step, "dependencies": dependencies,
        "access": {"read": True, "write": False, "verify_runtime": False},
    }


def scalar_revision():
    projection = [scalar_definition(name, GENERAL_FIELDS[name]) for name in sorted(GENERAL_FIELDS)]
    return document_revision(json.dumps(projection, sort_keys=True, separators=(",", ":")).encode("ascii"))


def scalar_id(value):
    return type(value) is str and len(value) <= MAX_SETTING_ID_BYTES and SETTING_ID.fullmatch(value) is not None


def scalar_page(request, revision):
    prefix = request.get("prefix")
    cursor = request.get("after_id")
    limit = request.get("limit", MAX_SCALAR_PAGE)
    if type(limit) is not int or not 1 <= limit <= MAX_SCALAR_PAGE:
        raise GeneralProtocolError("invalid_page_limit")
    if prefix is not None and (prefix != "general" and (not scalar_id(prefix) or not prefix.startswith("general."))):
        raise GeneralProtocolError("invalid_prefix")
    ordered = sorted(setting_id for setting_id in GENERAL_FIELDS if prefix is None or setting_id.startswith(prefix + "."))
    if not ordered:
        raise GeneralProtocolError("unsupported_prefix")
    start = 0
    if cursor is not None:
        if not scalar_id(cursor) or cursor not in ordered[:-1]:
            raise GeneralProtocolError("invalid_cursor")
        start = ordered.index(cursor) + 1
    page = ordered[start:start + limit]
    more = start + len(page) < len(ordered)
    return {"catalog_revision": revision, "prefix": prefix, "after_id": cursor, "limit": limit,
            "total": len(ordered), "count": len(page), "truncated": more,
            "next_after_id": page[-1] if more else None,
            "settings": [scalar_summary(setting_id, GENERAL_FIELDS[setting_id]) for setting_id in page]}


def preference_snapshot():
    """Read ~/hakucfg/setting.sh without creating directories, locks, or running shells."""
    if os.environ.get("HAKUSPACE_SETTING_FILE"):
        raise GeneralProtocolError("preference_override")
    defaults = {field.catalog_id: field.default for field in GENERAL_FIELDS.values()}
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
    home_fd = os.open(Path.home(), flags)
    cfg_fd = None
    file_fd = None
    try:
        try:
            cfg_fd = os.open("hakucfg", flags, dir_fd=home_fd)
        except FileNotFoundError:
            return defaults, "default_derived", None, set()
        try:
            file_fd = os.open("setting.sh", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC, dir_fd=cfg_fd)
        except FileNotFoundError:
            return defaults, "default_derived", None, set()
        before = os.fstat(file_fd)
        if not stat.S_ISREG(before.st_mode) or before.st_uid != os.getuid():
            raise GeneralProtocolError("preferences_invalid")
        if before.st_size > MAX_PREF_BYTES:
            raise GeneralProtocolError("preferences_too_large")
        with os.fdopen(file_fd, "rb", buffering=0) as stream:
            file_fd = None
            raw = stream.read(MAX_PREF_BYTES + 1)
        if len(raw) > MAX_PREF_BYTES:
            raise GeneralProtocolError("preferences_too_large")
        after = os.stat("setting.sh", dir_fd=cfg_fd, follow_symlinks=False)
        if (len(raw) != before.st_size
                or (before.st_dev, before.st_ino, before.st_mtime_ns, before.st_ctime_ns)
                != (after.st_dev, after.st_ino, after.st_mtime_ns, after.st_ctime_ns)):
            raise GeneralProtocolError("preferences_changed")
    finally:
        if file_fd is not None:
            os.close(file_fd)
        if cfg_fd is not None:
            os.close(cfg_fd)
        os.close(home_fd)
    content = raw.decode("utf-8")
    _, parsed, _, unsupported, missing, duplicates, _ = inspect(content)
    qualified_keys = {field.catalog_id for field in GENERAL_FIELDS.values()}
    if any(key in qualified_keys for key in (*unsupported, *duplicates)):
        raise GeneralProtocolError("preferences_invalid")
    values = {}
    present_keys = set()
    missing_qualified = set(missing) & qualified_keys
    for key in qualified_keys:
        if key in parsed:
            validate(key, parsed[key])
            values[key] = parsed[key]
            present_keys.add(key)
        else:
            values[key] = defaults[key]
    source = "migrated_in_memory" if missing_qualified else "persisted"
    return values, source, document_revision(raw), present_keys


def scalar_value(setting_id, values, source, present_keys):
    field = GENERAL_FIELDS[setting_id]
    value = values[field.catalog_id]
    if source == "default_derived":
        preference = {"source": "default_derived", "value": value}
    elif field.catalog_id in present_keys:
        preference = {"source": "persisted", "value": value, "persisted": value}
    else:
        preference = {"source": "migrated_in_memory", "value": value}
    states = []
    for target, condition, _ in field.dependencies:
        dep_field = GENERAL_FIELDS[target]
        dep_val = values[dep_field.catalog_id]
        status = "satisfied" if type(dep_val) is type(condition) and dep_val == condition else "inactive"
        states.append({"id": target, "status": status, "evidence": "preference_snapshot"})
    return {**scalar_definition(setting_id, field), "preference": preference, "dependency_status": states,
            "effective": {"status": "unverified", "reason": "no_authoritative_runtime_observation"}}


def scalar_response(data):
    base = {"version": SCALAR_PROTOCOL, "preference_schema": PREFERENCE_SCHEMA,
            "provider": PROVIDER, "request_id": None, "op": None}
    try:
        if len(data) > REQUEST_BYTES:
            raise GeneralProtocolError("request_too_large")
        request = strict_json(data)
        if type(request) is not dict:
            raise GeneralProtocolError("invalid_request")
        request_id = request.get("request_id")
        if not isinstance(request_id, str) or not REQUEST_ID.fullmatch(request_id):
            raise GeneralProtocolError("invalid_request_id")
        base["request_id"] = request_id
        op = request.get("op")
        base["op"] = op if type(op) is str and len(op) <= 32 else None
        version = request.get("version")
        if type(version) is not int or version != SCALAR_PROTOCOL:
            raise GeneralProtocolError("unsupported_protocol")
        if op not in SCALAR_OPERATIONS:
            raise GeneralProtocolError("unsupported_operation")
        required = {"version", "op", "request_id"}
        if op != "capabilities":
            required.add("catalog_revision")
        if op in ("describe", "get"):
            required.add("ids")
        optional = {"prefix", "after_id", "limit"} if op == "list" else set()
        if not required <= request.keys() <= required | optional:
            raise GeneralProtocolError("invalid_request_fields")
        revision = scalar_revision()
        if op == "capabilities":
            return {**base, "status": "ok", "catalog_revision": revision, "catalog_size": len(GENERAL_FIELDS),
                    "operations": list(SCALAR_OPERATIONS), "write": False,
                    "limits": {"catalog_ids": MAX_SCALAR_IDS, "page_rows": MAX_SCALAR_PAGE,
                               "request_ids": MAX_SETTING_IDS, "id_bytes": MAX_SETTING_ID_BYTES,
                               "request_bytes": REQUEST_BYTES, "response_bytes": RESPONSE_BYTES}}
        if request["catalog_revision"] != revision:
            raise GeneralProtocolError("stale_catalog")
        if op == "list":
            return {**base, "status": "ok", **scalar_page(request, revision)}
        ids = request["ids"]
        if (type(ids) is not list or not 1 <= len(ids) <= MAX_SETTING_IDS
                or not all(scalar_id(name) for name in ids) or len(ids) != len(set(ids))):
            raise GeneralProtocolError("invalid_setting_ids")
        if any(name not in GENERAL_FIELDS for name in ids):
            raise GeneralProtocolError("unsupported_setting")
        if op == "describe":
            return {**base, "status": "ok", "catalog_revision": revision,
                    "settings": [scalar_definition(name, GENERAL_FIELDS[name]) for name in ids]}
        values, source, persisted_revision, present_keys = preference_snapshot()
        return {**base, "status": "ok", "catalog_revision": revision, "document_source": source,
                "revision": persisted_revision,
                "settings": [scalar_value(name, values, source, present_keys) for name in ids]}
    except GeneralProtocolError as error:
        return {**base, "status": str(error)}
    except OSError:
        return {**base, "status": "preferences_unavailable"}
    except (ValueError, UnicodeError, RecursionError):
        return {**base, "status": "preferences_invalid"}


def serve_settings_protocol():
    response_obj = scalar_response(sys.stdin.buffer.read(REQUEST_BYTES + 1))
    payload = json.dumps(response_obj, ensure_ascii=True, separators=(",", ":")).encode("ascii")
    if len(payload) + 1 > RESPONSE_BYTES:
        payload = json.dumps({
            "version": SCALAR_PROTOCOL, "preference_schema": PREFERENCE_SCHEMA,
            "provider": PROVIDER, "request_id": response_obj["request_id"],
            "op": response_obj["op"], "status": "response_too_large",
        }, separators=(",", ":")).encode("ascii")
    sys.stdout.buffer.write(payload + b"\n")


if __name__ == "__main__":
    if sys.argv[1:] == ["settings-protocol"]:
        serve_settings_protocol()
        sys.exit(0)
    try:
        print(json.dumps(run(sys.argv[1] if len(sys.argv) == 2 else "")))
    except (OSError, ValueError, UnicodeError, json.JSONDecodeError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
