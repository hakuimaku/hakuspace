#!/usr/bin/env python3
# HAKU-DESC: Validates and persists native wallpaper playback, proxy and browser preferences.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"settings","interface":"hikai_wallpaper_settings_ctl.py"}
# HAKU-TAGS: wallpaper, playback, preferences
"""Validate and persist the native wallpaper draft independently of shell settings."""
import copy
import errno
import fcntl
import hashlib
import json
import os
import re
import stat
import sys
import tempfile
from pathlib import Path
from typing import NamedTuple


PROVIDER = "hakuspace.hikai.wallpaper"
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
SETTING_ID = re.compile(r"[A-Za-z][A-Za-z0-9]*(?:\.[A-Za-z][A-Za-z0-9]*){1,4}", re.ASCII)
REQUEST_ID = re.compile(r"[a-zA-Z0-9_-]{1,48}", re.ASCII)

# Playback defaults bound decoded frame sizes and release hidden players.
DEFAULTS = {
    "version": 1,
    "playback": {"profile": "screen", "hardwareDecode": "auto", "pauseWhenFullscreen": True,
                 "unloadWhenHidden": True, "unloadDelaySec": 20, "loop": True},
    "proxy": {"buildPolicy": "on-select", "maxCacheMiB": 4096},
    "browser": {"filter": "static", "sort": "name", "showMetadata": True, "motionPreview": False},
}
# Exact enum and integer constraints are shared by reads and patches.
CHOICES = {"profile": ("original", "screen", "low-memory"), "hardwareDecode": ("auto", "prefer", "software"),
           "buildPolicy": ("on-select", "background", "manual"), "filter": ("static", "video"), "sort": ("name", "name-desc", "newest")}
BOUNDS = {"unloadDelaySec": (1, 600), "maxCacheMiB": (64, 65536)}


class WallpaperProtocolError(Exception):
    pass


class WallpaperScalar(NamedTuple):
    section: str
    key: str
    label: str
    description: str
    aliases: tuple = ()
    unit: str | None = None
    ui_step: int | None = None

    @property
    def storage_key(self):
        return f"{self.section}.{self.key}"

    @property
    def default(self):
        return DEFAULTS[self.section][self.key]

    @property
    def kind(self):
        if self.key in CHOICES:
            return "enum"
        if self.key in BOUNDS:
            return "integer"
        return "boolean"


# Qualified read-only v4 Wallpaper settings (browser.showMetadata deferred; browser.motionPreview internal).
WALLPAPER_FIELDS = {
    "wallpaper.browser.filter": WallpaperScalar(
        "browser", "filter", "Library filter",
        "Select whether the wallpaper browser lists static images or videos (legacy 'all' migrates in memory to 'static').",
        aliases=("wallpaper filter", "browser filter"),
    ),
    "wallpaper.browser.sort": WallpaperScalar(
        "browser", "sort", "Library sort order",
        "Choose how wallpapers are ordered in the browser.",
        aliases=("wallpaper sort", "browser sort"),
    ),
    "wallpaper.playback.hardwareDecode": WallpaperScalar(
        "playback", "hardwareDecode", "Hardware decode",
        "Select hardware video decoding preference for animated wallpapers.",
        aliases=("hardware decode", "wallpaper hardware decode"),
    ),
    "wallpaper.playback.loop": WallpaperScalar(
        "playback", "loop", "Loop video wallpaper",
        "Loop video wallpaper playback continuously.",
        aliases=("wallpaper loop", "loop wallpaper"),
    ),
    "wallpaper.playback.pauseWhenFullscreen": WallpaperScalar(
        "playback", "pauseWhenFullscreen", "Pause when fullscreen",
        "Pause animated wallpaper playback when a fullscreen window is active.",
        aliases=("pause when fullscreen", "wallpaper pause fullscreen"),
    ),
    "wallpaper.playback.profile": WallpaperScalar(
        "playback", "profile", "Playback quality profile",
        "Choose video wallpaper playback quality and memory profile.",
        aliases=("wallpaper profile", "playback profile"),
    ),
    "wallpaper.playback.unloadDelaySec": WallpaperScalar(
        "playback", "unloadDelaySec", "Unload delay",
        "Delay in seconds before unloading hidden video wallpaper players.",
        aliases=("unload delay", "wallpaper unload delay"),
        unit="s", ui_step=1,
    ),
    "wallpaper.playback.unloadWhenHidden": WallpaperScalar(
        "playback", "unloadWhenHidden", "Unload when hidden",
        "Unload video wallpaper decoders when the desktop is covered or hidden.",
        aliases=("unload when hidden", "wallpaper unload hidden"),
    ),
    "wallpaper.proxy.buildPolicy": WallpaperScalar(
        "proxy", "buildPolicy", "Proxy build policy",
        "Control when optimized video wallpaper proxies are generated.",
        aliases=("proxy build policy", "wallpaper proxy policy"),
    ),
    "wallpaper.proxy.maxCacheMiB": WallpaperScalar(
        "proxy", "maxCacheMiB", "Maximum proxy cache",
        "Maximum disk cache size for video wallpaper proxies in MiB (backend accepts 64-65536 MiB in steps of 1; UI uses steps of 64).",
        aliases=("proxy cache size", "wallpaper cache size", "max cache"),
        unit="MiB", ui_step=64,
    ),
}


def open_parent(path, create):
    """Walk directories without following symlinks, retaining a stable parent fd."""
    parent_fd = os.open(path.anchor, os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC)
    try:
        for part in path.parts[1:-1]:
            if create:
                try:
                    os.mkdir(part, mode=0o700, dir_fd=parent_fd)
                except FileExistsError:
                    pass
            next_fd = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC, dir_fd=parent_fd)
            os.close(parent_fd)
            parent_fd = next_fd
        return parent_fd
    except BaseException:
        os.close(parent_fd)
        raise


def replace_file(parent_fd, name, values, mode):
    """Flush a sibling temporary file before atomically replacing the canonical entry."""
    fd, temp_path = tempfile.mkstemp(prefix=".hikai-wallpaper-", dir=f"/proc/self/fd/{parent_fd}")
    temp_name = Path(temp_path).name
    try:
        payload = (json.dumps(values, indent=2) + "\n").encode("utf-8")
        with os.fdopen(fd, "wb") as stream:
            os.fchmod(stream.fileno(), mode)
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        try:
            metadata = os.stat(name, dir_fd=parent_fd, follow_symlinks=False)
            if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.getuid():
                raise ValueError("unsafe wallpaper settings target")
        except FileNotFoundError:
            pass
        os.replace(temp_name, name, src_dir_fd=parent_fd, dst_dir_fd=parent_fd)
        os.fsync(parent_fd)
    finally:
        try:
            os.unlink(temp_name, dir_fd=parent_fd)
        except FileNotFoundError:
            pass


def validate(values, partial=False):
    """Reject unknown keys, missing fields and coercible but incorrectly typed values."""
    if type(values) is not dict or set(values) - set(DEFAULTS):
        raise ValueError("invalid wallpaper settings fields")
    if not partial and set(values) != set(DEFAULTS):
        raise ValueError("missing wallpaper settings fields")
    if "version" in values and (type(values["version"]) is not int or values["version"] != 1):
        raise ValueError("unsupported wallpaper settings version")
    for section in ("playback", "proxy", "browser"):
        if section not in values:
            continue
        fields = values[section]
        if type(fields) is not dict or set(fields) - set(DEFAULTS[section]):
            raise ValueError(f"{section}: invalid fields")
        if not partial and set(fields) != set(DEFAULTS[section]):
            raise ValueError(f"{section}: missing fields")
        for key, value in fields.items():
            if key in CHOICES:
                valid = type(value) is str and value in CHOICES[key]
            elif key in BOUNDS:
                valid = type(value) is int and BOUNDS[key][0] <= value <= BOUNDS[key][1]
            else:
                valid = type(value) is bool and (key != "motionPreview" or not value)
            if not valid:
                raise ValueError(f"{section}.{key}: invalid value")
    return values


def _read_existing_file(parent_fd, name):
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC, dir_fd=parent_fd)
    with os.fdopen(fd) as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
            raise ValueError("wallpaper settings must be a user-owned regular file")
        values = json.load(stream)
        # Retire the mixed library tab without resetting other saved preferences.
        if isinstance(values, dict) and isinstance(values.get("browser"), dict) and values["browser"].get("filter") == "all":
            values["browser"]["filter"] = "static"
        return validate(values)


def run(action):
    """Read defaults without writing or creating locks; merge validated patches under an exclusive lock."""
    if action not in ("read", "write"):
        raise ValueError("usage: hikai_wallpaper_settings_ctl.py read|write")
    path = Path(os.path.abspath(os.environ.get("HAKUSPACE_WALLPAPER_SETTINGS_FILE")
                               or Path.home() / "hakucfg/hikai/hikai-wallpaper.json"))
    values = copy.deepcopy(DEFAULTS)
    try:
        parent = open_parent(path, action == "write")
    except FileNotFoundError:
        return {"ok": True, "values": values}
    try:
        if action == "read":
            try:
                values = _read_existing_file(parent, path.name)
            except FileNotFoundError:
                pass
            return {"ok": True, "values": values}
        with os.fdopen(os.open(".wallpaper-settings.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | os.O_CLOEXEC,
                               0o600, dir_fd=parent), "r+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            try:
                values = _read_existing_file(parent, path.name)
            except FileNotFoundError:
                pass
            patch = validate(json.loads(os.environ.get("HAKUSPACE_WALLPAPER_SETTINGS_JSON", "")), partial=True)
            for section in ("playback", "proxy", "browser"):
                values[section].update(patch.get(section, {}))
            replace_file(parent, path.name, values, 0o600)
    finally:
        os.close(parent)
    return {"ok": True, "values": values}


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


def preference_snapshot():
    """Walk ~/hakucfg/hikai/hikai-wallpaper.json with O_NOFOLLOW, zero locks, and zero writes."""
    if os.environ.get("HAKUSPACE_WALLPAPER_SETTINGS_FILE"):
        raise WallpaperProtocolError("preference_override")
    defaults = copy.deepcopy(DEFAULTS)
    dir_flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
    fds = []
    file_fd = None
    try:
        current_fd = os.open(Path.home(), dir_flags)
        fds.append(current_fd)
        for segment in ("hakucfg", "hikai"):
            try:
                current_fd = os.open(segment, dir_flags, dir_fd=current_fd)
                fds.append(current_fd)
            except FileNotFoundError:
                return defaults, "default_derived", None, set()
            except OSError as error:
                if error.errno in (errno.ELOOP, errno.ENOTDIR):
                    raise WallpaperProtocolError("preferences_invalid") from None
                raise
        parent_fd = current_fd
        try:
            file_fd = os.open(
                "hikai-wallpaper.json",
                os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC,
                dir_fd=parent_fd,
            )
        except FileNotFoundError:
            return defaults, "default_derived", None, set()
        except OSError as error:
            if error.errno == errno.ELOOP:
                raise WallpaperProtocolError("preferences_invalid") from None
            raise
        before = os.fstat(file_fd)
        if not stat.S_ISREG(before.st_mode) or before.st_uid != os.getuid():
            raise WallpaperProtocolError("preferences_invalid")
        if before.st_size > MAX_STATE_BYTES:
            raise WallpaperProtocolError("preferences_too_large")
        with os.fdopen(file_fd, "rb", buffering=0) as stream:
            file_fd = None
            raw = stream.read(MAX_STATE_BYTES + 1)
        if len(raw) > MAX_STATE_BYTES:
            raise WallpaperProtocolError("preferences_too_large")
        after = os.stat("hikai-wallpaper.json", dir_fd=parent_fd, follow_symlinks=False)
        if (len(raw) != before.st_size
                or (before.st_dev, before.st_ino, before.st_mtime_ns, before.st_ctime_ns)
                != (after.st_dev, after.st_ino, after.st_mtime_ns, after.st_ctime_ns)):
            raise WallpaperProtocolError("preferences_changed")
    finally:
        if file_fd is not None:
            os.close(file_fd)
        for fd in reversed(fds):
            os.close(fd)
    parsed = strict_json(raw)
    migrated_keys = set()
    if isinstance(parsed, dict) and isinstance(parsed.get("browser"), dict) and parsed["browser"].get("filter") == "all":
        parsed["browser"]["filter"] = "static"
        migrated_keys.add("browser.filter")
    values = validate(parsed)
    source = "migrated_in_memory" if migrated_keys else "persisted"
    return values, source, document_revision(raw), migrated_keys


def scalar_availability():
    return {"status": "supported", "shells": ["hikai"], "compositors": ["hyprland", "niri", "mango"]}


def scalar_summary(setting_id, field):
    return {"id": setting_id, "label": field.label, "type": field.kind, "availability": scalar_availability()}


def scalar_definition(setting_id, field):
    if field.kind == "enum":
        constraints = {"values": list(CHOICES[field.key])}
    elif field.kind == "integer":
        low, high = BOUNDS[field.key]
        constraints = {"minimum": low, "maximum": high, "quantum": 1}
    else:
        constraints = {}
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
    projection = [scalar_definition(name, WALLPAPER_FIELDS[name]) for name in sorted(WALLPAPER_FIELDS)]
    return document_revision(json.dumps(projection, sort_keys=True, separators=(",", ":")).encode("ascii"))


def scalar_id(value):
    return type(value) is str and len(value) <= MAX_SETTING_ID_BYTES and SETTING_ID.fullmatch(value) is not None


def scalar_page(request, revision):
    prefix = request.get("prefix")
    cursor = request.get("after_id")
    limit = request.get("limit", MAX_SCALAR_PAGE)
    if type(limit) is not int or not 1 <= limit <= MAX_SCALAR_PAGE:
        raise WallpaperProtocolError("invalid_page_limit")
    if prefix is not None and (prefix != "wallpaper" and (not scalar_id(prefix) or not prefix.startswith("wallpaper."))):
        raise WallpaperProtocolError("invalid_prefix")
    ordered = sorted(setting_id for setting_id in WALLPAPER_FIELDS if prefix is None or setting_id.startswith(prefix + "."))
    if not ordered:
        raise WallpaperProtocolError("unsupported_prefix")
    start = 0
    if cursor is not None:
        if not scalar_id(cursor) or cursor not in ordered[:-1]:
            raise WallpaperProtocolError("invalid_cursor")
        start = ordered.index(cursor) + 1
    page = ordered[start:start + limit]
    more = start + len(page) < len(ordered)
    return {
        "catalog_revision": revision, "prefix": prefix, "after_id": cursor, "limit": limit,
        "total": len(ordered), "count": len(page), "truncated": more,
        "next_after_id": page[-1] if more else None,
        "settings": [scalar_summary(setting_id, WALLPAPER_FIELDS[setting_id]) for setting_id in page],
    }


def scalar_value(setting_id, values, source, migrated_keys):
    field = WALLPAPER_FIELDS[setting_id]
    value = values[field.section][field.key]
    if source == "default_derived":
        preference = {"source": "default_derived", "value": value}
    elif field.storage_key in migrated_keys:
        preference = {"source": "migrated_in_memory", "value": value}
    else:
        preference = {"source": "persisted", "value": value, "persisted": value}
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
            raise WallpaperProtocolError("request_too_large")
        request = strict_json(data)
        if type(request) is not dict:
            raise WallpaperProtocolError("invalid_request")
        request_id = request.get("request_id")
        if not isinstance(request_id, str) or not REQUEST_ID.fullmatch(request_id):
            raise WallpaperProtocolError("invalid_request_id")
        base["request_id"] = request_id
        op = request.get("op")
        base["op"] = op if type(op) is str and len(op) <= 32 else None
        version = request.get("version")
        if type(version) is not int or version != SCALAR_PROTOCOL:
            raise WallpaperProtocolError("unsupported_protocol")
        if op not in SCALAR_OPERATIONS:
            raise WallpaperProtocolError("unsupported_operation")
        required = {"version", "op", "request_id"}
        if op != "capabilities":
            required.add("catalog_revision")
        if op in ("describe", "get"):
            required.add("ids")
        optional = {"prefix", "after_id", "limit"} if op == "list" else set()
        if not required <= request.keys() <= required | optional:
            raise WallpaperProtocolError("invalid_request_fields")
        revision = scalar_revision()
        if op == "capabilities":
            return {
                **base, "status": "ok", "catalog_revision": revision, "catalog_size": len(WALLPAPER_FIELDS),
                "operations": list(SCALAR_OPERATIONS), "write": False,
                "limits": {"catalog_ids": MAX_SCALAR_IDS, "page_rows": MAX_SCALAR_PAGE,
                           "request_ids": MAX_SETTING_IDS, "id_bytes": MAX_SETTING_ID_BYTES,
                           "request_bytes": REQUEST_BYTES, "response_bytes": RESPONSE_BYTES},
            }
        if request["catalog_revision"] != revision:
            raise WallpaperProtocolError("stale_catalog")
        if op == "list":
            return {**base, "status": "ok", **scalar_page(request, revision)}
        ids = request["ids"]
        if (type(ids) is not list or not 1 <= len(ids) <= MAX_SETTING_IDS
                or not all(scalar_id(name) for name in ids) or len(ids) != len(set(ids))):
            raise WallpaperProtocolError("invalid_setting_ids")
        if any(name not in WALLPAPER_FIELDS for name in ids):
            raise WallpaperProtocolError("unsupported_setting")
        if op == "describe":
            return {**base, "status": "ok", "catalog_revision": revision,
                    "settings": [scalar_definition(name, WALLPAPER_FIELDS[name]) for name in ids]}
        values, source, persisted_revision, migrated_keys = preference_snapshot()
        return {
            **base, "status": "ok", "catalog_revision": revision,
            "document_source": source, "revision": persisted_revision,
            "settings": [scalar_value(name, values, source, migrated_keys) for name in ids],
        }
    except WallpaperProtocolError as error:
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
    except (OSError, ValueError, UnicodeError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
