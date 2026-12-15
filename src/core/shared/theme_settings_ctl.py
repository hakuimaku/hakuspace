#!/usr/bin/env python3
# HAKU-DESC: Reads canonical theme font preferences safely from [theme].appearance.env without shell execution.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"appearance","interface":"theme_settings_ctl.py"}
# HAKU-TAGS: theme, font, preferences
"""Read-only v4 provider for HakuSpace Theme font preferences."""

import errno
import hashlib
import json
import os
import re
import stat
import sys
from pathlib import Path
from typing import NamedTuple


PROVIDER = "hakuspace.theme.settings"
PREFERENCE_SCHEMA = 1
SCALAR_PROTOCOL = 4
SCALAR_OPERATIONS = ("capabilities", "list", "describe", "get")
REQUEST_BYTES = 2048
RESPONSE_BYTES = 16384
MAX_STATE_BYTES = 65536
MAX_SCALAR_IDS = 256
MAX_SCALAR_PAGE = 24
MAX_SETTING_IDS = 10
MAX_SETTING_ID_BYTES = 96
MAX_FONT_BYTES = 128
SETTING_ID = re.compile(r"[A-Za-z][A-Za-z0-9]*(?:\.[A-Za-z][A-Za-z0-9]*){1,4}", re.ASCII)
REQUEST_ID = re.compile(r"[a-zA-Z0-9_-]{1,48}", re.ASCII)
ASSIGNMENT = re.compile(r"^[ \t]*([A-Za-z_][A-Za-z_0-9]*)=([^\r\n]*)$")
INT_VALUE = re.compile(r"[1-9][0-9]*", re.ASCII)
UNESCAPED_FORBIDDEN = frozenset("$`\"';|&<>()*?[]{}~# \t\r\n\0")


class ThemeProtocolError(Exception):
    pass


class ThemeScalar(NamedTuple):
    catalog_id: str
    storage_key: str
    default: str | int
    label: str
    description: str
    aliases: tuple = ()
    unit: str | None = None
    ui_step: int | None = None

    @property
    def kind(self):
        return "integer" if type(self.default) is int else "string"


THEME_FIELDS = {
    "theme.font.family": ThemeScalar(
        "font-family",
        "FONT_FAMILY",
        "monospace",
        "Font family",
        "Choose a monospace font family for HakuSpace (controller accepts any nonempty printable name up to 128 UTF-8 bytes).",
        aliases=("font family", "font-family", "typeface"),
    ),
    "theme.font.size": ThemeScalar(
        "font-size",
        "FONT_SIZE",
        14,
        "Font size",
        "Adjust the text size used by HakuSpace in pixels (backend accepts any positive integer >= 1; UI uses 8-32).",
        aliases=("font size", "font-size"),
        unit="px",
        ui_step=1,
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


def parse_ansi_c_literal(raw):
    body = raw[2:-1]
    out = []
    index = 0
    while index < len(body):
        char = body[index]
        if char == "'":
            raise ValueError("unescaped single quote in ANSI-C literal")
        if char != "\\":
            out.append(char)
            index += 1
            continue
        index += 1
        if index >= len(body):
            raise ValueError("unterminated escape in ANSI-C literal")
        esc = body[index]
        if esc in ("\\", "'", '"', "?"):
            out.append(esc)
            index += 1
        elif esc == "x" and index + 2 < len(body):
            hex_part = body[index + 1:index + 3]
            if not re.fullmatch(r"[0-9a-fA-F]{2}", hex_part):
                raise ValueError("invalid hex escape")
            out.append(chr(int(hex_part, 16)))
            index += 3
        elif esc in ("u", "U"):
            width = 4 if esc == "u" else 8
            hex_part = body[index + 1:index + 1 + width]
            if len(hex_part) != width or not re.fullmatch(r"[0-9a-fA-F]+", hex_part):
                raise ValueError("invalid unicode escape")
            out.append(chr(int(hex_part, 16)))
            index += 1 + width
        else:
            raise ValueError("unsupported escape in ANSI-C literal")
    value = "".join(out)
    if value and not value.isprintable():
        raise ValueError("non-printable ANSI-C literal")
    return value


def parse_bash_literal(raw):
    """Parse Bash printf %q, single-quoted, or double-quoted literals without executing shell."""
    if raw == "":
        return ""
    if raw.startswith("'") and raw.endswith("'") and len(raw) >= 2:
        value = raw[1:-1]
        if "'" in value or (value and not value.isprintable()):
            raise ValueError("invalid single-quoted literal")
        return value
    if raw.startswith('"') and raw.endswith('"') and len(raw) >= 2:
        body = raw[1:-1]
        out = []
        index = 0
        while index < len(body):
            char = body[index]
            if char == "\\":
                index += 1
                if index >= len(body) or body[index] not in '\\"$`':
                    raise ValueError("unsupported double-quoted escape")
                out.append(body[index])
            elif char in '$"`':
                raise ValueError("unsupported expansion or quote")
            else:
                out.append(char)
            index += 1
        value = "".join(out)
        if value and not value.isprintable():
            raise ValueError("non-printable double-quoted literal")
        return value
    if raw.startswith("$'") and raw.endswith("'") and len(raw) >= 3:
        return parse_ansi_c_literal(raw)
    out = []
    index = 0
    while index < len(raw):
        char = raw[index]
        if char == "\\":
            index += 1
            if index >= len(raw) or raw[index] in "\r\n\0":
                raise ValueError("invalid backslash escape")
            out.append(raw[index])
        elif char in UNESCAPED_FORBIDDEN:
            raise ValueError("unsafe unquoted shell syntax")
        else:
            out.append(char)
        index += 1
    value = "".join(out)
    if value and not value.isprintable():
        raise ValueError("non-printable shell literal")
    return value


def parse_appearance_env(content):
    """Strictly parse [theme].appearance.env lines without shell evaluation."""
    if "\0" in content:
        raise ThemeProtocolError("preferences_invalid")
    seen = {}
    for line in content.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        match = ASSIGNMENT.fullmatch(line)
        if not match:
            raise ThemeProtocolError("preferences_invalid")
        key, raw = match.group(1), match.group(2)
        if key in seen:
            raise ThemeProtocolError("preferences_invalid")
        try:
            seen[key] = (raw, parse_bash_literal(raw))
        except ValueError:
            raise ThemeProtocolError("preferences_invalid") from None
    return seen


def validate_font_family(value):
    if (type(value) is not str or not value or not value.strip()
            or not value.isprintable() or len(value.encode("utf-8")) > MAX_FONT_BYTES):
        raise ThemeProtocolError("preferences_invalid")
    return value


def validate_font_size(raw, value):
    if raw != value or not INT_VALUE.fullmatch(raw):
        raise ThemeProtocolError("preferences_invalid")
    parsed = int(raw)
    if not 1 <= parsed <= 2**53 - 1:
        raise ThemeProtocolError("preferences_invalid")
    return parsed


def preference_snapshot():
    """Walk ~/.local/state/hakuspace/state/[theme].appearance.env with O_NOFOLLOW and zero writes."""
    if os.environ.get("HAKUSPACE_THEME_STATE_FILE"):
        raise ThemeProtocolError("preference_override")
    defaults = {field.storage_key: field.default for field in THEME_FIELDS.values()}
    dir_flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
    fds = []
    file_fd = None
    try:
        current_fd = os.open(Path.home(), dir_flags)
        fds.append(current_fd)
        for segment in (".local", "state", "hakuspace", "state"):
            try:
                current_fd = os.open(segment, dir_flags, dir_fd=current_fd)
                fds.append(current_fd)
            except FileNotFoundError:
                return defaults, "default_derived", None, set()
            except OSError as error:
                if error.errno in (errno.ELOOP, errno.ENOTDIR):
                    raise ThemeProtocolError("preferences_invalid") from None
                raise
        state_dir_fd = current_fd
        try:
            file_fd = os.open(
                "[theme].appearance.env",
                os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC,
                dir_fd=state_dir_fd,
            )
        except FileNotFoundError:
            return defaults, "default_derived", None, set()
        except OSError as error:
            if error.errno == errno.ELOOP:
                raise ThemeProtocolError("preferences_invalid") from None
            raise
        before = os.fstat(file_fd)
        if not stat.S_ISREG(before.st_mode) or before.st_uid != os.getuid():
            raise ThemeProtocolError("preferences_invalid")
        if before.st_size > MAX_STATE_BYTES:
            raise ThemeProtocolError("preferences_too_large")
        with os.fdopen(file_fd, "rb", buffering=0) as stream:
            file_fd = None
            raw = stream.read(MAX_STATE_BYTES + 1)
        if len(raw) > MAX_STATE_BYTES:
            raise ThemeProtocolError("preferences_too_large")
        after = os.stat("[theme].appearance.env", dir_fd=state_dir_fd, follow_symlinks=False)
        if (len(raw) != before.st_size
                or (before.st_dev, before.st_ino, before.st_mtime_ns, before.st_ctime_ns)
                != (after.st_dev, after.st_ino, after.st_mtime_ns, after.st_ctime_ns)):
            raise ThemeProtocolError("preferences_changed")
    finally:
        if file_fd is not None:
            os.close(file_fd)
        for fd in reversed(fds):
            os.close(fd)
    parsed = parse_appearance_env(raw.decode("utf-8"))
    values = {}
    present = set()
    if "FONT_FAMILY" in parsed:
        values["FONT_FAMILY"] = validate_font_family(parsed["FONT_FAMILY"][1])
        present.add("FONT_FAMILY")
    else:
        values["FONT_FAMILY"] = defaults["FONT_FAMILY"]
    if "FONT_SIZE" in parsed:
        values["FONT_SIZE"] = validate_font_size(*parsed["FONT_SIZE"])
        present.add("FONT_SIZE")
    else:
        values["FONT_SIZE"] = defaults["FONT_SIZE"]
    version = parsed.get("THEME_STATE_VERSION")
    is_v2 = version is not None and version[1] == "2"
    source = "persisted" if is_v2 and len(present) == len(THEME_FIELDS) else "migrated_in_memory"
    return values, source, document_revision(raw), present


def scalar_availability():
    return {"status": "supported", "shells": ["hikai", "classic"], "compositors": ["hyprland", "niri", "mango"]}


def scalar_summary(setting_id, field):
    return {"id": setting_id, "label": field.label, "type": field.kind, "availability": scalar_availability()}


def scalar_definition(setting_id, field):
    if field.kind == "integer":
        constraints = {"minimum": 1, "maximum": None, "quantum": 1}
    else:
        constraints = {"min_length": 1, "max_bytes": MAX_FONT_BYTES}
    return {
        **scalar_summary(setting_id, field),
        "catalog_id": field.catalog_id,
        "storage_key": field.storage_key,
        "default": field.default,
        "description": field.description,
        "aliases": list(field.aliases),
        "constraints": constraints,
        "unit": field.unit,
        "ui_step": field.ui_step,
        "dependencies": [],
        "access": {"read": True, "write": False, "verify_runtime": False},
    }


def scalar_revision():
    projection = [scalar_definition(name, THEME_FIELDS[name]) for name in sorted(THEME_FIELDS)]
    return document_revision(json.dumps(projection, sort_keys=True, separators=(",", ":")).encode("ascii"))


def scalar_id(value):
    return type(value) is str and len(value) <= MAX_SETTING_ID_BYTES and SETTING_ID.fullmatch(value) is not None


def scalar_page(request, revision):
    prefix = request.get("prefix")
    cursor = request.get("after_id")
    limit = request.get("limit", MAX_SCALAR_PAGE)
    if type(limit) is not int or not 1 <= limit <= MAX_SCALAR_PAGE:
        raise ThemeProtocolError("invalid_page_limit")
    if prefix is not None and (prefix != "theme" and (not scalar_id(prefix) or not prefix.startswith("theme."))):
        raise ThemeProtocolError("invalid_prefix")
    ordered = sorted(setting_id for setting_id in THEME_FIELDS if prefix is None or setting_id.startswith(prefix + "."))
    if not ordered:
        raise ThemeProtocolError("unsupported_prefix")
    start = 0
    if cursor is not None:
        if not scalar_id(cursor) or cursor not in ordered[:-1]:
            raise ThemeProtocolError("invalid_cursor")
        start = ordered.index(cursor) + 1
    page = ordered[start:start + limit]
    more = start + len(page) < len(ordered)
    return {
        "catalog_revision": revision, "prefix": prefix, "after_id": cursor, "limit": limit,
        "total": len(ordered), "count": len(page), "truncated": more,
        "next_after_id": page[-1] if more else None,
        "settings": [scalar_summary(setting_id, THEME_FIELDS[setting_id]) for setting_id in page],
    }


def scalar_value(setting_id, values, source, present):
    field = THEME_FIELDS[setting_id]
    value = values[field.storage_key]
    if source == "default_derived":
        preference = {"source": "default_derived", "value": value}
    elif field.storage_key in present:
        preference = {"source": "persisted", "value": value, "persisted": value}
    else:
        preference = {"source": "migrated_in_memory", "value": value}
    return {
        **scalar_definition(setting_id, field),
        "preference": preference,
        "dependency_status": [],
        "effective": {"status": "unverified", "reason": "no_authoritative_runtime_observation"},
    }


def scalar_response(data):
    base = {"version": SCALAR_PROTOCOL, "preference_schema": PREFERENCE_SCHEMA,
            "provider": PROVIDER, "request_id": None, "op": None}
    try:
        if len(data) > REQUEST_BYTES:
            raise ThemeProtocolError("request_too_large")
        request = strict_json(data)
        if type(request) is not dict:
            raise ThemeProtocolError("invalid_request")
        request_id = request.get("request_id")
        if not isinstance(request_id, str) or not REQUEST_ID.fullmatch(request_id):
            raise ThemeProtocolError("invalid_request_id")
        base["request_id"] = request_id
        op = request.get("op")
        base["op"] = op if type(op) is str and len(op) <= 32 else None
        version = request.get("version")
        if type(version) is not int or version != SCALAR_PROTOCOL:
            raise ThemeProtocolError("unsupported_protocol")
        if op not in SCALAR_OPERATIONS:
            raise ThemeProtocolError("unsupported_operation")
        required = {"version", "op", "request_id"}
        if op != "capabilities":
            required.add("catalog_revision")
        if op in ("describe", "get"):
            required.add("ids")
        optional = {"prefix", "after_id", "limit"} if op == "list" else set()
        if not required <= request.keys() <= required | optional:
            raise ThemeProtocolError("invalid_request_fields")
        revision = scalar_revision()
        if op == "capabilities":
            return {
                **base, "status": "ok", "catalog_revision": revision, "catalog_size": len(THEME_FIELDS),
                "operations": list(SCALAR_OPERATIONS), "write": False,
                "limits": {"catalog_ids": MAX_SCALAR_IDS, "page_rows": MAX_SCALAR_PAGE,
                           "request_ids": MAX_SETTING_IDS, "id_bytes": MAX_SETTING_ID_BYTES,
                           "request_bytes": REQUEST_BYTES, "response_bytes": RESPONSE_BYTES},
            }
        if request["catalog_revision"] != revision:
            raise ThemeProtocolError("stale_catalog")
        if op == "list":
            return {**base, "status": "ok", **scalar_page(request, revision)}
        ids = request["ids"]
        if (type(ids) is not list or not 1 <= len(ids) <= MAX_SETTING_IDS
                or not all(scalar_id(name) for name in ids) or len(ids) != len(set(ids))):
            raise ThemeProtocolError("invalid_setting_ids")
        if any(name not in THEME_FIELDS for name in ids):
            raise ThemeProtocolError("unsupported_setting")
        if op == "describe":
            return {**base, "status": "ok", "catalog_revision": revision,
                    "settings": [scalar_definition(name, THEME_FIELDS[name]) for name in ids]}
        values, source, persisted_revision, present = preference_snapshot()
        return {
            **base, "status": "ok", "catalog_revision": revision,
            "document_source": source, "revision": persisted_revision,
            "settings": [scalar_value(name, values, source, present) for name in ids],
        }
    except ThemeProtocolError as error:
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
    print("usage: theme_settings_ctl.py settings-protocol", file=sys.stderr)
    sys.exit(2)
