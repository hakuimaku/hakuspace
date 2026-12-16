#!/usr/bin/env python3
# HAKU-DESC: Reads requested Hikai runtime state files safely from ~/.local/state/hakuspace/state without side effects.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"settings","interface":"hikai_runtime_state_ctl.py"}
# HAKU-TAGS: runtime, state, cava, dockbar, idle
"""Read-only v4 provider for Hikai requested runtime state files."""

import errno
import hashlib
import json
import os
import re
import stat
import sys
from pathlib import Path
from typing import NamedTuple


PROVIDER = "hakuspace.hikai.runtime"
PREFERENCE_SCHEMA = 1
SCALAR_PROTOCOL = 4
SCALAR_OPERATIONS = ("capabilities", "list", "describe", "get")
REQUEST_BYTES = 2048
RESPONSE_BYTES = 16384
MAX_FILE_BYTES = 1024
MAX_SCALAR_IDS = 256
MAX_SCALAR_PAGE = 24
MAX_SETTING_IDS = 10
MAX_SETTING_ID_BYTES = 96

SETTING_ID = re.compile(r"[A-Za-z][A-Za-z0-9]*(?:\.[A-Za-z][A-Za-z0-9]*){1,4}", re.ASCII)
REQUEST_ID = re.compile(r"[a-zA-Z0-9_-]{1,48}", re.ASCII)
INT_HEIGHT = re.compile(r"[1-9][0-9]*", re.ASCII)

CAVACOLOR_CHOICES = ("surface", "accent")
CAVAPOS_CHOICES = ("top", "bottom", "left", "right")


class RuntimeProtocolError(Exception):
    pass


class RuntimeScalar(NamedTuple):
    catalog_id: str
    storage_key: str
    kind: str
    default: bool | int | str
    label: str
    description: str
    aliases: tuple = ()
    minimum: int | None = None
    maximum: int | None = None
    choices: tuple | None = None
    unit: str | None = None
    ui_step: int | None = None
    dependencies: tuple = ()


# Requested runtime state fields (runtime.layout.mode deferred for cross-source provenance).
RUNTIME_FIELDS = {
    "runtime.cava.colorMode": RuntimeScalar(
        "cava-color", "[cava].color-mode", "enum", "accent", "Cava color mode",
        "Requested Cava bar color mode from [cava].color-mode (requested state file only; does not verify running service or atomic multi-file snapshots).",
        aliases=("cava color", "cava color mode"),
        choices=CAVACOLOR_CHOICES,
        dependencies=(("runtime.cava.enabled", "collapse", True, None),),
    ),
    "runtime.cava.dynamicPosition": RuntimeScalar(
        "cava-dynamic", "[cava].dynamic-position", "boolean", False, "Cava dynamic position",
        "Requested automatic Cava edge alignment toggle from [cava].dynamic-position (requested state file only; does not verify active layout state).",
        aliases=("cava dynamic position", "cava dynamic"),
        dependencies=(("runtime.cava.enabled", "collapse", True, None),),
    ),
    "runtime.cava.enabled": RuntimeScalar(
        "cava", "[cava].enabled", "boolean", False, "Cava visualizer",
        "Requested desktop Cava audio visualizer toggle from [cava].enabled (requested state file only; does not verify active audio/layer process).",
        aliases=("cava", "cava visualizer", "cava enabled"),
    ),
    "runtime.cava.height": RuntimeScalar(
        "cava-height", "[cava].height", "integer", 72, "Cava height",
        "Requested Cava visualizer band height in pixels from [cava].height (32-300 px; requested state file only).",
        aliases=("cava height", "visualizer height"),
        minimum=32, maximum=300, unit="px", ui_step=1,
        dependencies=(("runtime.cava.enabled", "collapse", True, None),),
    ),
    "runtime.cava.position": RuntimeScalar(
        "cava-position", "[cava].position", "enum", "top", "Cava position",
        "Requested Cava visualizer screen edge from [cava].position (requested state file only; does not verify live overlay or dynamic alignment).",
        aliases=("cava position", "visualizer position"),
        choices=CAVAPOS_CHOICES,
        dependencies=(
            ("runtime.cava.enabled", "collapse", True, None),
            ("runtime.cava.dynamicPosition", "hide", False, None),
        ),
    ),
    "runtime.dockbar.enabled": RuntimeScalar(
        "dockbar", "[desktop].dockbar.requested", "boolean", False, "Dockbar enabled",
        "Requested bottom dockbar visibility from [desktop].dockbar.requested (requested state file only; does not verify active dockbar surface).",
        aliases=("dockbar", "dockbar enabled"),
        dependencies=(("runtime.layout.mode", "disable", None, ("topbar", "leftbar")),),
    ),
    "runtime.idle.keepAwake": RuntimeScalar(
        "idle-keep-awake", "[system].idle-inhibit.enabled", "boolean", False, "Keep screen awake",
        "Requested idle inhibitor toggle from [system].idle-inhibit.enabled (requested state file only; does not verify active Wayland idle inhibit lock).",
        aliases=("keep awake", "idle inhibit", "caffeine"),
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


def parse_state_token(setting_id, text):
    token = text.strip()
    if "\0" in text or not token or "\n" in token or "\r" in token:
        raise RuntimeProtocolError("preferences_invalid")
    lower = token.lower()
    if setting_id in ("runtime.cava.enabled", "runtime.dockbar.enabled", "runtime.idle.keepAwake"):
        if lower not in ("0", "1", "true", "false"):
            raise RuntimeProtocolError("preferences_invalid")
        return lower in ("1", "true")
    if setting_id == "runtime.cava.dynamicPosition":
        if lower not in ("0", "1", "true", "false", "on", "off"):
            raise RuntimeProtocolError("preferences_invalid")
        return lower in ("1", "true", "on")
    if setting_id == "runtime.cava.colorMode":
        if lower in ("0", "surface", "black"):
            return "surface"
        if lower in ("1", "accent"):
            return "accent"
        raise RuntimeProtocolError("preferences_invalid")
    if setting_id == "runtime.cava.position":
        if lower in ("0", "bottom"):
            return "bottom"
        if lower in ("1", "top"):
            return "top"
        if lower in ("left", "right"):
            return lower
        raise RuntimeProtocolError("preferences_invalid")
    if not INT_HEIGHT.fullmatch(token):
        raise RuntimeProtocolError("preferences_invalid")
    height = int(token)
    if not 32 <= height <= 300:
        raise RuntimeProtocolError("preferences_invalid")
    return height


def read_single_state_file(state_dir_fd, setting_id, filename):
    file_fd = None
    try:
        try:
            file_fd = os.open(
                filename,
                os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC,
                dir_fd=state_dir_fd,
            )
        except FileNotFoundError:
            return None, None
        except OSError as error:
            if error.errno == errno.ELOOP:
                raise RuntimeProtocolError("preferences_invalid") from None
            raise
        before = os.fstat(file_fd)
        if not stat.S_ISREG(before.st_mode) or before.st_uid != os.getuid():
            raise RuntimeProtocolError("preferences_invalid")
        if before.st_size > MAX_FILE_BYTES:
            raise RuntimeProtocolError("preferences_too_large")
        with os.fdopen(file_fd, "rb", buffering=0) as stream:
            file_fd = None
            raw = stream.read(MAX_FILE_BYTES + 1)
        if len(raw) > MAX_FILE_BYTES:
            raise RuntimeProtocolError("preferences_too_large")
        after = os.stat(filename, dir_fd=state_dir_fd, follow_symlinks=False)
        if (len(raw) != before.st_size
                or (before.st_dev, before.st_ino, before.st_mtime_ns, before.st_ctime_ns)
                != (after.st_dev, after.st_ino, after.st_mtime_ns, after.st_ctime_ns)):
            raise RuntimeProtocolError("preferences_changed")
    finally:
        if file_fd is not None:
            os.close(file_fd)
    value = parse_state_token(setting_id, raw.decode("utf-8"))
    return value, hashlib.sha256(raw).hexdigest()


def preference_snapshot(requested_ids):
    """Read each requested state file independently with O_NOFOLLOW and zero writes."""
    if os.environ.get("HAKUSPACE_STATE_DIR"):
        raise RuntimeProtocolError("preference_override")
    needed = set(requested_ids)
    for setting_id in requested_ids:
        for dep_id, _, _, _ in RUNTIME_FIELDS[setting_id].dependencies:
            if dep_id in RUNTIME_FIELDS:
                needed.add(dep_id)

    values = {name: RUNTIME_FIELDS[name].default for name in needed}
    digests = {}
    dir_flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
    fds = []
    try:
        current_fd = os.open(Path.home(), dir_flags)
        fds.append(current_fd)
        for segment in (".local", "state", "hakuspace", "state"):
            try:
                current_fd = os.open(segment, dir_flags, dir_fd=current_fd)
                fds.append(current_fd)
            except FileNotFoundError:
                return values, "default_derived", None, set()
            except OSError as error:
                if error.errno in (errno.ELOOP, errno.ENOTDIR):
                    raise RuntimeProtocolError("preferences_invalid") from None
                raise
        state_dir_fd = current_fd
        for setting_id in sorted(needed):
            field = RUNTIME_FIELDS[setting_id]
            parsed, digest = read_single_state_file(state_dir_fd, setting_id, field.storage_key)
            if digest is not None:
                values[setting_id] = parsed
                digests[setting_id] = digest
    finally:
        for fd in reversed(fds):
            os.close(fd)

    present_requested = {name for name in requested_ids if name in digests}
    if not present_requested:
        return values, "default_derived", None, present_requested
    source = "persisted" if len(present_requested) == len(requested_ids) else "migrated_in_memory"
    snapshot_manifest = [
        [RUNTIME_FIELDS[name].storage_key, digests.get(name)]
        for name in sorted(set(requested_ids))
    ]
    revision = document_revision(
        json.dumps(snapshot_manifest, separators=(",", ":")).encode("ascii")
    )
    return values, source, revision, present_requested


def scalar_availability():
    return {"status": "supported", "shells": ["hikai"], "compositors": ["hyprland", "niri", "mango"]}


def scalar_summary(setting_id, field):
    return {"id": setting_id, "label": field.label, "type": field.kind, "availability": scalar_availability()}


def format_dependencies(field):
    rows = []
    for dep_id, behavior, equals_val, one_of_vals in field.dependencies:
        row = {"id": dep_id, "behavior": behavior}
        if equals_val is not None:
            row["equals"] = equals_val
        else:
            row["one_of"] = list(one_of_vals)
        rows.append(row)
    return rows


def scalar_definition(setting_id, field):
    if field.kind == "boolean":
        constraints = {}
    elif field.kind == "enum":
        constraints = {"values": list(field.choices)}
    else:
        constraints = {"minimum": field.minimum, "maximum": field.maximum, "quantum": 1}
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
        "dependencies": format_dependencies(field),
        "access": {"read": True, "write": False, "verify_runtime": False},
    }


def scalar_revision():
    projection = [scalar_definition(name, RUNTIME_FIELDS[name]) for name in sorted(RUNTIME_FIELDS)]
    return document_revision(json.dumps(projection, sort_keys=True, separators=(",", ":")).encode("ascii"))


def scalar_id(value):
    return type(value) is str and len(value) <= MAX_SETTING_ID_BYTES and SETTING_ID.fullmatch(value) is not None


def scalar_page(request, revision):
    prefix = request.get("prefix")
    cursor = request.get("after_id")
    limit = request.get("limit", MAX_SCALAR_PAGE)
    if type(limit) is not int or not 1 <= limit <= MAX_SCALAR_PAGE:
        raise RuntimeProtocolError("invalid_page_limit")
    if prefix is not None and (prefix != "runtime" and (not scalar_id(prefix) or not prefix.startswith("runtime."))):
        raise RuntimeProtocolError("invalid_prefix")
    ordered = sorted(setting_id for setting_id in RUNTIME_FIELDS if prefix is None or setting_id.startswith(prefix + "."))
    if not ordered:
        raise RuntimeProtocolError("unsupported_prefix")
    start = 0
    if cursor is not None:
        if not scalar_id(cursor) or cursor not in ordered[:-1]:
            raise RuntimeProtocolError("invalid_cursor")
        start = ordered.index(cursor) + 1
    page = ordered[start:start + limit]
    more = start + len(page) < len(ordered)
    return {
        "catalog_revision": revision, "prefix": prefix, "after_id": cursor, "limit": limit,
        "total": len(ordered), "count": len(page), "truncated": more,
        "next_after_id": page[-1] if more else None,
        "settings": [scalar_summary(setting_id, RUNTIME_FIELDS[setting_id]) for setting_id in page],
    }


def scalar_value(setting_id, values, source, present_requested):
    field = RUNTIME_FIELDS[setting_id]
    value = values[setting_id]
    if source == "default_derived":
        preference = {"source": "default_derived", "value": value}
    elif setting_id in present_requested:
        preference = {"source": "persisted", "value": value, "persisted": value}
    else:
        preference = {"source": "migrated_in_memory", "value": value}
    dep_states = []
    for dep_id, _, equals_val, _ in field.dependencies:
        if dep_id not in RUNTIME_FIELDS:
            dep_states.append({"id": dep_id, "status": "unverified", "evidence": "runtime_not_observed"})
        else:
            dep_val = values[dep_id]
            matched = type(dep_val) is type(equals_val) and dep_val == equals_val
            dep_states.append({
                "id": dep_id,
                "status": "satisfied" if matched else "inactive",
                "evidence": "preference_snapshot",
            })
    return {
        **scalar_definition(setting_id, field),
        "preference": preference,
        "dependency_status": dep_states,
        "effective": {"status": "unverified", "reason": "no_authoritative_runtime_observation"},
    }


def scalar_response(data):
    base = {"version": SCALAR_PROTOCOL, "preference_schema": PREFERENCE_SCHEMA,
            "provider": PROVIDER, "request_id": None, "op": None}
    try:
        if len(data) > REQUEST_BYTES:
            raise RuntimeProtocolError("request_too_large")
        request = strict_json(data)
        if type(request) is not dict:
            raise RuntimeProtocolError("invalid_request")
        request_id = request.get("request_id")
        if not isinstance(request_id, str) or not REQUEST_ID.fullmatch(request_id):
            raise RuntimeProtocolError("invalid_request_id")
        base["request_id"] = request_id
        op = request.get("op")
        base["op"] = op if type(op) is str and len(op) <= 32 else None
        version = request.get("version")
        if type(version) is not int or version != SCALAR_PROTOCOL:
            raise RuntimeProtocolError("unsupported_protocol")
        if op not in SCALAR_OPERATIONS:
            raise RuntimeProtocolError("unsupported_operation")
        required = {"version", "op", "request_id"}
        if op != "capabilities":
            required.add("catalog_revision")
        if op in ("describe", "get"):
            required.add("ids")
        optional = {"prefix", "after_id", "limit"} if op == "list" else set()
        if not required <= request.keys() <= required | optional:
            raise RuntimeProtocolError("invalid_request_fields")
        revision = scalar_revision()
        if op == "capabilities":
            return {
                **base, "status": "ok", "catalog_revision": revision, "catalog_size": len(RUNTIME_FIELDS),
                "operations": list(SCALAR_OPERATIONS), "write": False,
                "limits": {"catalog_ids": MAX_SCALAR_IDS, "page_rows": MAX_SCALAR_PAGE,
                           "request_ids": MAX_SETTING_IDS, "id_bytes": MAX_SETTING_ID_BYTES,
                           "request_bytes": REQUEST_BYTES, "response_bytes": RESPONSE_BYTES},
            }
        if request["catalog_revision"] != revision:
            raise RuntimeProtocolError("stale_catalog")
        if op == "list":
            return {**base, "status": "ok", **scalar_page(request, revision)}
        ids = request["ids"]
        if (type(ids) is not list or not 1 <= len(ids) <= MAX_SETTING_IDS
                or not all(scalar_id(name) for name in ids) or len(ids) != len(set(ids))):
            raise RuntimeProtocolError("invalid_setting_ids")
        if any(name not in RUNTIME_FIELDS for name in ids):
            raise RuntimeProtocolError("unsupported_setting")
        if op == "describe":
            return {**base, "status": "ok", "catalog_revision": revision,
                    "settings": [scalar_definition(name, RUNTIME_FIELDS[name]) for name in ids]}
        values, source, persisted_revision, present_requested = preference_snapshot(ids)
        return {
            **base, "status": "ok", "catalog_revision": revision,
            "document_source": source, "revision": persisted_revision,
            "settings": [scalar_value(name, values, source, present_requested) for name in ids],
        }
    except RuntimeProtocolError as error:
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
    print("usage: hikai_runtime_state_ctl.py settings-protocol", file=sys.stderr)
    sys.exit(2)
