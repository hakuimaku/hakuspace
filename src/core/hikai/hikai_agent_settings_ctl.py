#!/usr/bin/env python3
# HAKU-DESC: Reads allowlisted Tensey Agent preferences safely from ~/.config/tensey/.env without shell execution.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"agent","interface":"hikai_agent_settings_ctl.py"}
# HAKU-TAGS: agent, tensey, preferences
"""Read-only v4 provider for allowlisted HakuSpace Agent preferences in Tensey .env."""

import errno
import hashlib
import json
import os
import re
import stat
import sys
from pathlib import Path
from typing import NamedTuple


PROVIDER = "hakuspace.hikai.agent"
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
MAX_MODEL_BYTES = 64

SETTING_ID = re.compile(r"[A-Za-z][A-Za-z0-9]*(?:\.[A-Za-z][A-Za-z0-9]*){1,4}", re.ASCII)
REQUEST_ID = re.compile(r"[a-zA-Z0-9_-]{1,48}", re.ASCII)
ENV_LINE = re.compile(r"^[ \t]*(?:export[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)[ \t]*=([^\r\n]*)$")
MODEL_SELECTOR = re.compile(r"[a-z0-9][a-z0-9.-]*", re.ASCII)
NONNEG_INT = re.compile(r"0|[1-9][0-9]*", re.ASCII)
EXACT_INT_OR_DOT_ZERO = re.compile(r"(?:0|[1-9][0-9]*)(?:\.0+)?", re.ASCII)
UNESCAPED_FORBIDDEN = frozenset("$`\"';|&<>()*?[]{}~# \t\r\n\0\\")

VALID_LEVELS = ("low", "medium", "high")


class AgentProtocolError(Exception):
    pass


class AgentScalar(NamedTuple):
    storage_key: str
    default: str | int
    kind: str
    label: str
    description: str
    aliases: tuple = ()
    minimum: int | None = None
    maximum: int | None = None
    choices: tuple | None = None
    unit: str | None = None
    ui_step: int | None = None
    allow_dot_zero: bool = False


# Qualified allowlisted Agent settings (paths, GPU layers, and unrelated env/secrets excluded).
AGENT_FIELDS = {
    "agent.env.level": AgentScalar(
        "TENSEY_LEVEL", "medium", "enum", "Reasoning level",
        "Configured default Tensey effort/reasoning level in ~/.config/tensey/.env (configured preference only, not active inference state).",
        aliases=("agent level", "tensey level", "reasoning level"),
        choices=VALID_LEVELS,
    ),
    "agent.env.maxTempC": AgentScalar(
        "TENSEY_MAX_TEMP_C", 82, "integer", "Maximum temperature guard",
        "Configured maximum thermal guard threshold in degrees Celsius (50-100 °C; configured preference only).",
        aliases=("max temp", "agent max temp", "tensey max temp"),
        minimum=50, maximum=100, unit="°C", ui_step=1, allow_dot_zero=True,
    ),
    "agent.env.minAvailRamMb": AgentScalar(
        "TENSEY_MIN_AVAIL_RAM_MB", 3072, "integer", "Minimum available RAM",
        "Configured minimum available RAM threshold in MB before starting inference (backend accepts 512-65536 MB in steps of 1; UI uses steps of 256).",
        aliases=("min available ram", "agent min ram", "tensey min ram"),
        minimum=512, maximum=65536, unit="MB", ui_step=256,
    ),
    "agent.env.model": AgentScalar(
        "TENSEY_MODEL", "3b", "string", "Configured model",
        "Configured default Tensey model or profile selector in ~/.config/tensey/.env (configured preference only; does not report the currently running inference model).",
        aliases=("agent model", "tensey model", "configured model"),
    ),
    "agent.env.port": AgentScalar(
        "TENSEY_PORT", 8089, "integer", "Inference server port",
        "Configured TCP port for the local Tensey llama-server backend (1024-65535; configured preference only, not live listening state).",
        aliases=("agent port", "tensey port"),
        minimum=1024, maximum=65535, ui_step=1,
    ),
    "agent.env.threads": AgentScalar(
        "TENSEY_THREADS", 0, "integer", "CPU threads",
        "Configured CPU thread count for Tensey inference (0 = auto-detect physical CPU cores, or 1-128).",
        aliases=("agent threads", "tensey threads", "cpu threads"),
        minimum=0, maximum=128, ui_step=1,
    ),
}

ALLOWLIST_BY_KEY = {field.storage_key: (setting_id, field) for setting_id, field in AGENT_FIELDS.items()}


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


def parse_env_literal(raw):
    """Parse a bounded single-line .env literal without shell expansion."""
    text = raw.strip()
    if not text:
        raise ValueError("empty literal")
    if text.startswith("'") and text.endswith("'") and len(text) >= 2:
        value = text[1:-1]
        if "'" in value or not value or not value.isprintable():
            raise ValueError("invalid single-quoted literal")
        return value
    if text.startswith('"') and text.endswith('"') and len(text) >= 2:
        value = text[1:-1]
        if any(ch in value for ch in '$"`\\') or not value or not value.isprintable():
            raise ValueError("invalid double-quoted literal")
        return value
    if any(ch in UNESCAPED_FORBIDDEN for ch in text) or not text.isprintable():
        raise ValueError("unsafe unquoted literal")
    return text


def validate_field_value(field, raw_literal):
    value = parse_env_literal(raw_literal)
    if field.kind == "string":
        if len(value.encode("utf-8")) > MAX_MODEL_BYTES or not MODEL_SELECTOR.fullmatch(value):
            raise AgentProtocolError("preferences_invalid")
        return value
    if field.kind == "enum":
        if value not in field.choices:
            raise AgentProtocolError("preferences_invalid")
        return value
    if field.allow_dot_zero:
        if not EXACT_INT_OR_DOT_ZERO.fullmatch(value):
            raise AgentProtocolError("preferences_invalid")
        parsed = int(value.split(".", 1)[0])
    else:
        if not NONNEG_INT.fullmatch(value):
            raise AgentProtocolError("preferences_invalid")
        parsed = int(value)
    if not field.minimum <= parsed <= field.maximum:
        raise AgentProtocolError("preferences_invalid")
    return parsed


def parse_allowlisted_env(content):
    """Parse only the 6 allowlisted keys from .env; ignore unrelated keys/secrets without exposing them."""
    if "\0" in content:
        raise AgentProtocolError("preferences_invalid")
    parsed = {}
    for line in content.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        match = ENV_LINE.fullmatch(line)
        if not match:
            raise AgentProtocolError("preferences_invalid")
        key, raw_val = match.group(1), match.group(2)
        if key not in ALLOWLIST_BY_KEY:
            continue
        if key in parsed:
            raise AgentProtocolError("preferences_invalid")
        _, field = ALLOWLIST_BY_KEY[key]
        try:
            parsed[key] = validate_field_value(field, raw_val)
        except ValueError:
            raise AgentProtocolError("preferences_invalid") from None
    return parsed


def _open_config_root(dir_flags):
    xdg_raw = os.environ.get("XDG_CONFIG_HOME")
    if xdg_raw:
        if "\0" in xdg_raw:
            raise AgentProtocolError("preferences_invalid")
        xdg_path = Path(xdg_raw)
        if not xdg_path.is_absolute() or ".." in xdg_path.parts:
            raise AgentProtocolError("preferences_invalid")
        return os.open(xdg_path, dir_flags), ("tensey",)
    return os.open(Path.home(), dir_flags), (".config", "tensey")


def preference_snapshot():
    """Walk ~/.config/tensey/.env with O_NOFOLLOW, zero locks, and zero writes."""
    if os.environ.get("HAKUSPACE_TENSEY_ENV_FILE"):
        raise AgentProtocolError("preference_override")
    defaults = {field.storage_key: field.default for field in AGENT_FIELDS.values()}
    dir_flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
    fds = []
    file_fd = None
    try:
        try:
            current_fd, segments = _open_config_root(dir_flags)
            fds.append(current_fd)
        except FileNotFoundError:
            return defaults, "default_derived", None, set()
        except OSError as error:
            if error.errno in (errno.ELOOP, errno.ENOTDIR):
                raise AgentProtocolError("preferences_invalid") from None
            raise
        for segment in segments:
            try:
                current_fd = os.open(segment, dir_flags, dir_fd=current_fd)
                fds.append(current_fd)
            except FileNotFoundError:
                return defaults, "default_derived", None, set()
            except OSError as error:
                if error.errno in (errno.ELOOP, errno.ENOTDIR):
                    raise AgentProtocolError("preferences_invalid") from None
                raise
        env_dir_fd = current_fd
        try:
            file_fd = os.open(
                ".env",
                os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC,
                dir_fd=env_dir_fd,
            )
        except FileNotFoundError:
            return defaults, "default_derived", None, set()
        except OSError as error:
            if error.errno == errno.ELOOP:
                raise AgentProtocolError("preferences_invalid") from None
            raise
        before = os.fstat(file_fd)
        if not stat.S_ISREG(before.st_mode) or before.st_uid != os.getuid():
            raise AgentProtocolError("preferences_invalid")
        if before.st_size > MAX_STATE_BYTES:
            raise AgentProtocolError("preferences_too_large")
        with os.fdopen(file_fd, "rb", buffering=0) as stream:
            file_fd = None
            raw = stream.read(MAX_STATE_BYTES + 1)
        if len(raw) > MAX_STATE_BYTES:
            raise AgentProtocolError("preferences_too_large")
        after = os.stat(".env", dir_fd=env_dir_fd, follow_symlinks=False)
        if (len(raw) != before.st_size
                or (before.st_dev, before.st_ino, before.st_mtime_ns, before.st_ctime_ns)
                != (after.st_dev, after.st_ino, after.st_mtime_ns, after.st_ctime_ns)):
            raise AgentProtocolError("preferences_changed")
    finally:
        if file_fd is not None:
            os.close(file_fd)
        for fd in reversed(fds):
            os.close(fd)
    parsed = parse_allowlisted_env(raw.decode("utf-8"))
    values = {}
    present = set()
    for field in AGENT_FIELDS.values():
        key = field.storage_key
        if key in parsed:
            values[key] = parsed[key]
            present.add(key)
        else:
            values[key] = field.default
    source = "persisted" if len(present) == len(AGENT_FIELDS) else "migrated_in_memory"
    return values, source, document_revision(raw), present


def scalar_availability():
    return {"status": "supported", "shells": ["hikai"], "compositors": ["hyprland", "niri", "mango"]}


def scalar_summary(setting_id, field):
    return {"id": setting_id, "label": field.label, "type": field.kind, "availability": scalar_availability()}


def scalar_definition(setting_id, field):
    if field.kind == "enum":
        constraints = {"values": list(field.choices)}
    elif field.kind == "integer":
        constraints = {"minimum": field.minimum, "maximum": field.maximum, "quantum": 1}
    else:
        constraints = {"min_length": 1, "max_bytes": MAX_MODEL_BYTES}
    return {
        **scalar_summary(setting_id, field),
        "catalog_id": setting_id,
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
    projection = [scalar_definition(name, AGENT_FIELDS[name]) for name in sorted(AGENT_FIELDS)]
    return document_revision(json.dumps(projection, sort_keys=True, separators=(",", ":")).encode("ascii"))


def scalar_id(value):
    return type(value) is str and len(value) <= MAX_SETTING_ID_BYTES and SETTING_ID.fullmatch(value) is not None


def scalar_page(request, revision):
    prefix = request.get("prefix")
    cursor = request.get("after_id")
    limit = request.get("limit", MAX_SCALAR_PAGE)
    if type(limit) is not int or not 1 <= limit <= MAX_SCALAR_PAGE:
        raise AgentProtocolError("invalid_page_limit")
    if prefix is not None and (prefix != "agent" and (not scalar_id(prefix) or not prefix.startswith("agent."))):
        raise AgentProtocolError("invalid_prefix")
    ordered = sorted(setting_id for setting_id in AGENT_FIELDS if prefix is None or setting_id.startswith(prefix + "."))
    if not ordered:
        raise AgentProtocolError("unsupported_prefix")
    start = 0
    if cursor is not None:
        if not scalar_id(cursor) or cursor not in ordered[:-1]:
            raise AgentProtocolError("invalid_cursor")
        start = ordered.index(cursor) + 1
    page = ordered[start:start + limit]
    more = start + len(page) < len(ordered)
    return {
        "catalog_revision": revision, "prefix": prefix, "after_id": cursor, "limit": limit,
        "total": len(ordered), "count": len(page), "truncated": more,
        "next_after_id": page[-1] if more else None,
        "settings": [scalar_summary(setting_id, AGENT_FIELDS[setting_id]) for setting_id in page],
    }


def scalar_value(setting_id, values, source, present):
    field = AGENT_FIELDS[setting_id]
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
            raise AgentProtocolError("request_too_large")
        request = strict_json(data)
        if type(request) is not dict:
            raise AgentProtocolError("invalid_request")
        request_id = request.get("request_id")
        if not isinstance(request_id, str) or not REQUEST_ID.fullmatch(request_id):
            raise AgentProtocolError("invalid_request_id")
        base["request_id"] = request_id
        op = request.get("op")
        base["op"] = op if type(op) is str and len(op) <= 32 else None
        version = request.get("version")
        if type(version) is not int or version != SCALAR_PROTOCOL:
            raise AgentProtocolError("unsupported_protocol")
        if op not in SCALAR_OPERATIONS:
            raise AgentProtocolError("unsupported_operation")
        required = {"version", "op", "request_id"}
        if op != "capabilities":
            required.add("catalog_revision")
        if op in ("describe", "get"):
            required.add("ids")
        optional = {"prefix", "after_id", "limit"} if op == "list" else set()
        if not required <= request.keys() <= required | optional:
            raise AgentProtocolError("invalid_request_fields")
        revision = scalar_revision()
        if op == "capabilities":
            return {
                **base, "status": "ok", "catalog_revision": revision, "catalog_size": len(AGENT_FIELDS),
                "operations": list(SCALAR_OPERATIONS), "write": False,
                "limits": {"catalog_ids": MAX_SCALAR_IDS, "page_rows": MAX_SCALAR_PAGE,
                           "request_ids": MAX_SETTING_IDS, "id_bytes": MAX_SETTING_ID_BYTES,
                           "request_bytes": REQUEST_BYTES, "response_bytes": RESPONSE_BYTES},
            }
        if request["catalog_revision"] != revision:
            raise AgentProtocolError("stale_catalog")
        if op == "list":
            return {**base, "status": "ok", **scalar_page(request, revision)}
        ids = request["ids"]
        if (type(ids) is not list or not 1 <= len(ids) <= MAX_SETTING_IDS
                or not all(scalar_id(name) for name in ids) or len(ids) != len(set(ids))):
            raise AgentProtocolError("invalid_setting_ids")
        if any(name not in AGENT_FIELDS for name in ids):
            raise AgentProtocolError("unsupported_setting")
        if op == "describe":
            return {**base, "status": "ok", "catalog_revision": revision,
                    "settings": [scalar_definition(name, AGENT_FIELDS[name]) for name in ids]}
        values, source, persisted_revision, present = preference_snapshot()
        return {
            **base, "status": "ok", "catalog_revision": revision,
            "document_source": source, "revision": persisted_revision,
            "settings": [scalar_value(name, values, source, present) for name in ids],
        }
    except AgentProtocolError as error:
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
    print("usage: hikai_agent_settings_ctl.py settings-protocol", file=sys.stderr)
    sys.exit(2)
