"""Validate HakuSpace core metadata from a NUL-delimited deployment catalog."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import sys
import tempfile


READ_BYTES = 1024
HEADER_BYTES = 768
CATALOG_NAME = ".hakuspace-core.json"
SETTINGS_ATTESTATION = ".hakuspace-settings.json"
OWNER_ATTESTATION = ".hakuspace-settings-owner.json"
PROVIDERS_ATTESTATION = ".hakuspace-settings-providers.json"
SETTINGS_PATH = "hikai/hikai_settings_ctl.py"
SETTINGS_ID = "hakuspace.hikai.shell"
OWNER_ROLE = "settings-owner-worker"
EXTRA_SETTINGS_PROVIDERS = {
    "hakuspace.general.settings": "shared/setting_ctl.py",
    "hakuspace.theme.settings": "shared/theme_settings_ctl.py",
    "hakuspace.hikai.wallpaper": "hikai/hikai_wallpaper_settings_ctl.py",
    "hakuspace.hikai.agent": "hikai/hikai_agent_settings_ctl.py",
    "hakuspace.hikai.runtime": "hikai/hikai_runtime_state_ctl.py",
}
CONTROLLER_BYTES = 131072
CATALOG_BYTES = 65536
MAX_ENTRIES = 256
CATALOG_ID = {"owner": "hakuspace", "version": 1}
SOURCE_PATH = re.compile(r"(?:classic|facade|hikai|lib|shared)/[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,62}\.(?:py|sh)", re.ASCII)
FIELDS = (b"HAKU-DESC", b"HAKU-META", b"HAKU-TAGS")
FIELD = re.compile(rb"^# (HAKU-[A-Z][A-Z0-9-]*):")
CODING = re.compile(rb"^[ \t\f]*#.*?coding[:=][ \t]*[-\w.]+")
COMMENT_OR_BLANK = re.compile(rb"^[ \t\f]*(?:#|\r?$)")
SLUG = re.compile(r"[a-z][a-z0-9]*(?:-[a-z0-9]+)*", re.ASCII)
INTERFACE = re.compile(r"[a-z][a-z0-9._-]{0,62}", re.ASCII)
ROLES = {
    "facade": {"command", "adapter"},
    "classic": {"adapter", "controller", "library", "service"},
    "hikai": {"controller", "library", "service"},
    "shared": {"command", "controller", "library", "service"},
    "lib": {"controller", "library"},
}


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON field {key!r}")
        result[key] = value
    return result


def read_header(path):
    # Installed symlinks are normal. Nonblocking open prevents an unexpected FIFO from hanging Doctor.
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
    with os.fdopen(fd, "rb", buffering=0) as stream:
        if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
            raise ValueError("expected a regular file or a symlink to one")
        return stream.read(READ_BYTES)


def header_start(lines, python):
    index = int(lines[0].startswith((b"#!", b"\xef\xbb\xbf#!")))
    if python:
        first = lines[0].removeprefix(b"\xef\xbb\xbf")
        if CODING.match(first) and index == 0:
            index = 1
        elif len(lines) > 1 and COMMENT_OR_BLANK.match(first) and CODING.match(lines[1]):
            index = 2
    return index


def metadata_prefix(stream, *, python=False):
    """Stop after the metadata block and the shortest adjacent-field lookahead."""
    prefix = stream.readline(READ_BYTES)
    prefix += stream.readline(READ_BYTES - len(prefix))
    count = header_start(prefix.split(b"\n", 2), python) + 3
    for _ in range(count - 2):
        prefix += stream.readline(READ_BYTES - len(prefix))
    if not prefix.endswith(b"\n") or len(prefix) > HEADER_BYTES:
        return prefix
    for byte in b"# HAKU-":
        char = stream.read(1)
        prefix += char
        if char != bytes((byte,)):
            return prefix
    while len(prefix) < READ_BYTES:
        char = stream.read(1)
        prefix += char
        if not char or not (b"A" <= char <= b"Z" or b"0" <= char <= b"9" or char == b"-"):
            break
    return prefix


def parse_header(prefix, *, python=False, expected_scope=None):
    """Read the version 1 block from a bounded source prefix."""
    prefix = prefix[:READ_BYTES]
    lines = prefix.split(b"\n", 6)
    index = header_start(lines, python)
    if len(lines) <= index + 3:
        raise ValueError("missing or unterminated metadata block within read limit")
    if sum(len(line) + 1 for line in lines[:index + 3]) > HEADER_BYTES:
        raise ValueError(f"metadata preamble exceeds {HEADER_BYTES} bytes")

    values = []
    found = set()
    for offset, expected in enumerate(FIELDS):
        line = lines[index + offset].removesuffix(b"\r")
        if index + offset == 0 and python:
            line = line.removeprefix(b"\xef\xbb\xbf")
        match = FIELD.match(line)
        if match and match[1] in found:
            raise ValueError(f"duplicate metadata field {match[1].decode()}")
        marker = b"# " + expected + b": "
        if not line.startswith(marker):
            raise ValueError(f"expected {expected.decode()} in position {offset + 1} of metadata block")
        values.append(line[len(marker):].decode("utf-8"))
        found.add(expected)

    extra = FIELD.match(lines[index + 3])
    if extra:
        field = extra[1]
        reason = "duplicate" if field in found else "unsupported"
        raise ValueError(f"{reason} metadata field {field.decode()}")
    description, raw_meta, raw_tags = values
    if not 1 <= len(description) <= 180 or description.strip() != description or not description.isprintable():
        raise ValueError("description must contain 1–180 printable characters without outer whitespace")

    meta = json.loads(raw_meta, object_pairs_hook=unique_object)
    required = {"v", "scope", "kind", "domain"}
    if not isinstance(meta, dict) or not required <= meta.keys() or meta.keys() - (required | {"interface"}):
        raise ValueError("metadata must contain v, scope, kind, domain and optional interface")
    if type(meta["v"]) is not int or meta["v"] != 1:
        raise ValueError("unsupported metadata version")
    scope, role, domain = (meta[key] for key in ("scope", "kind", "domain"))
    if not isinstance(scope, str) or scope not in ROLES or (expected_scope is not None and scope != expected_scope):
        raise ValueError(f"invalid scope {scope!r} for source scope {expected_scope!r}")
    if not isinstance(role, str) or role not in ROLES[scope]:
        raise ValueError(f"invalid role {role!r} for scope {scope!r}")
    if not isinstance(domain, str) or len(domain) > 32 or not SLUG.fullmatch(domain):
        raise ValueError("invalid domain slug")
    if "interface" in meta and (not isinstance(meta["interface"], str) or not INTERFACE.fullmatch(meta["interface"])):
        raise ValueError("invalid interface ID")
    tags = raw_tags.split(", ")
    if not 1 <= len(tags) <= 8 or len(set(tags)) != len(tags) or any(
        len(tag) > 32 or not SLUG.fullmatch(tag) for tag in tags
    ):
        raise ValueError("expected one to eight unique tag slugs separated by comma and space")
    return {**meta, "description": description, "tags": tags}


def validate_catalog(paths, source_root, deployed_bin=None):
    errors = []
    seen = {}
    for source in paths:
        try:
            relative = source.relative_to(source_root)
            if len(relative.parts) < 2 or ".." in relative.parts or source.suffix not in {".py", ".sh"}:
                raise ValueError("expected a shell or Python file below a scope directory")
        except ValueError as exc:
            errors.append(f"{source}: {exc}")
            continue
        if source.name in seen:
            errors.append(f"basename collision: {source} and {seen[source.name]}")
        seen[source.name] = source
        candidates = [source] if deployed_bin is None else [source, deployed_bin / source.name]
        headers = []
        for path in candidates:
            try:
                headers.append(parse_header(read_header(path), python=source.suffix == ".py", expected_scope=relative.parts[0]))
            except (OSError, ValueError) as exc:
                errors.append(f"{path}: {exc}")
        if len(headers) == 2 and headers[0] != headers[1]:
            errors.append(f"{candidates[1]}: deployed metadata differs from {source}")
    if not seen:
        errors.append("empty core source catalog")
    return errors


def catalog_bytes(document):
    return (json.dumps(document, sort_keys=True, indent=2) + "\n").encode("utf-8")


def source_catalog(paths, root):
    relative = sorted(path.relative_to(root).as_posix() for path in paths)
    if not 0 < len(relative) <= MAX_ENTRIES or any(not SOURCE_PATH.fullmatch(name) for name in relative):
        raise ValueError("invalid source catalog entries or count")
    if len({Path(name).name for name in relative}) != len(relative):
        raise ValueError("basename collision in source catalog")
    return {**CATALOG_ID, "paths": relative}


def deployed_catalog(catalog, source_root, deployed_bin, mode):
    entries = {}
    source_root = source_root.resolve(strict=True)
    for relative in catalog["paths"]:
        source = source_root / relative
        installed = deployed_bin / source.name
        if mode == "symlink":
            if not installed.is_symlink() or os.readlink(installed) != str(source):
                raise ValueError(f"invalid deployed symlink: {installed}")
        elif installed.is_symlink():
            raise ValueError(f"unexpected symlink in copy deployment: {installed}")
        prefix = checked_source_prefix(source)
        if read_metadata_prefix(installed) != prefix:
            raise ValueError(f"deployed prefix differs from source: {installed}")
        entries[relative] = hashlib.sha256(prefix).hexdigest()
    document = {**CATALOG_ID, "mode": mode, "entries": entries}
    if mode == "symlink":
        document["source_root"] = str(source_root)
    canonical = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("ascii")
    return {**document, "revision": hashlib.sha256(canonical).hexdigest()}


def controller_digest(path):
    fd = os.open(path, os.O_PATH | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        metadata = os.fstat(fd)
        if (not stat.S_ISREG(metadata.st_mode) or metadata.st_uid not in (os.getuid(), 0)
                or metadata.st_mode & 0o022 or not metadata.st_mode & 0o111
                or not 0 < metadata.st_size <= CONTROLLER_BYTES):
            raise ValueError("untrusted or oversized settings controller")
        with open(f"/proc/self/fd/{fd}", "rb", buffering=0) as stream:
            data = stream.read(CONTROLLER_BYTES + 1)
            if len(data) != metadata.st_size or os.fstat(fd).st_ctime_ns != metadata.st_ctime_ns:
                raise ValueError("settings controller changed while hashing")
        return hashlib.sha256(data).hexdigest()
    finally:
        os.close(fd)


def settings_attestation(source_root):
    path = source_root.resolve(strict=True) / SETTINGS_PATH
    if path.resolve(strict=True) != path:
        raise ValueError("redirected settings controller source")
    return {**CATALOG_ID, "provider": SETTINGS_ID, "sha256": controller_digest(path)}


def owner_attestation(source):
    return {**source, "role": OWNER_ROLE, "entrypoint": OWNER_ROLE}


def providers_attestation(source_root):
    root = source_root.resolve(strict=True)
    providers = {}
    for provider_id, relative in sorted(EXTRA_SETTINGS_PROVIDERS.items()):
        path = root / relative
        if path.resolve(strict=True) != path:
            raise ValueError(f"redirected settings provider source: {relative}")
        providers[provider_id] = {"controller": relative, "sha256": controller_digest(path)}
    return {**CATALOG_ID, "providers": providers}


def verify_source_attestations(source_root):
    source = settings_attestation(source_root)
    if read_catalog(source_root / SETTINGS_ATTESTATION) != source:
        raise ValueError("stale source settings attestation")
    if read_catalog(source_root / OWNER_ATTESTATION) != owner_attestation(source):
        raise ValueError("stale source settings owner attestation")
    providers_path = source_root / PROVIDERS_ATTESTATION
    if providers_path.exists() or providers_path.is_symlink():
        if read_catalog(providers_path) != providers_attestation(source_root):
            raise ValueError("stale source settings providers attestation")
    return source


def verify_settings_attestation(source_root, deployed_bin, manifest, publish, backup, owner_backup, providers_backup=None):
    checked_in = source_root / SETTINGS_ATTESTATION
    destination = deployed_bin / SETTINGS_ATTESTATION
    # A pre-S1 source archive can still validate and deploy its K2 metadata.
    if not checked_in.exists() and not checked_in.is_symlink():
        if any(p.exists() or p.is_symlink() for p in (
                destination, source_root / OWNER_ATTESTATION, deployed_bin / OWNER_ATTESTATION,
                source_root / PROVIDERS_ATTESTATION, deployed_bin / PROVIDERS_ATTESTATION)):
            raise ValueError("installed settings attestation has no source attestation")
        return
    source = verify_source_attestations(source_root)
    if SETTINGS_PATH not in manifest["entries"]:
        raise ValueError("stale source settings attestation")
    target = deployed_bin / Path(SETTINGS_PATH).name
    if manifest["mode"] == "symlink":
        target = source_root.resolve(strict=True) / SETTINGS_PATH
    if controller_digest(target) != source["sha256"]:
        raise ValueError("deployed settings controller differs from its source attestation")
    for path, document, prior in ((destination, source, backup),
                                  (deployed_bin / OWNER_ATTESTATION, owner_attestation(source), owner_backup)):
        expected = {**document, "revision": manifest["revision"]}
        if publish:
            publish_catalog(path, expected, backup=prior)
        elif read_catalog(path) != expected:
            raise ValueError(f"stale deployed settings attestation: {path.name}")
    source_providers = source_root / PROVIDERS_ATTESTATION
    deployed_providers = deployed_bin / PROVIDERS_ATTESTATION
    if not source_providers.exists() and not source_providers.is_symlink():
        if deployed_providers.exists() or deployed_providers.is_symlink():
            raise ValueError("installed settings providers attestation has no source attestation")
        return
    providers_doc = providers_attestation(source_root)
    for provider_id, entry in providers_doc["providers"].items():
        relative = entry["controller"]
        if relative not in manifest["entries"]:
            raise ValueError(f"stale source settings providers attestation: {provider_id}")
        deployed_target = deployed_bin / Path(relative).name
        if manifest["mode"] == "symlink":
            deployed_target = source_root.resolve(strict=True) / relative
        if controller_digest(deployed_target) != entry["sha256"]:
            raise ValueError(f"deployed settings provider differs from its source attestation: {provider_id}")
    expected_providers = {**providers_doc, "revision": manifest["revision"]}
    if publish:
        publish_catalog(deployed_providers, expected_providers, backup=providers_backup)
    elif read_catalog(deployed_providers) != expected_providers:
        raise ValueError(f"stale deployed settings attestation: {deployed_providers.name}")


def checked_source_prefix(path):
    if path.resolve(strict=True) != path:
        raise ValueError(f"redirected source path: {path}")
    prefix = read_metadata_prefix(path)
    parse_header(prefix, python=path.suffix == ".py", expected_scope=path.parent.name)
    return prefix


def read_metadata_prefix(path):
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
    with os.fdopen(fd, "rb", buffering=0) as stream:
        if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
            raise ValueError(f"nonregular metadata source: {path}")
        return metadata_prefix(stream, python=path.suffix == ".py")


def read_catalog(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb", buffering=0) as stream:
        if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
            raise ValueError(f"nonregular catalog: {path}")
        raw = stream.read(CATALOG_BYTES + 1)
    if len(raw) > CATALOG_BYTES:
        raise ValueError(f"catalog exceeds {CATALOG_BYTES} bytes: {path}")
    catalog = json.loads(raw.decode("utf-8"), object_pairs_hook=unique_object)
    if not isinstance(catalog, dict) or catalog.get("owner") != "hakuspace":
        raise ValueError(f"invalid catalog owner: {path}")
    if type(catalog.get("version")) is not int or catalog["version"] != 1:
        raise ValueError(f"unsupported catalog version: {path}")
    return catalog


def publish_catalog(path, document, backup=None):
    data = catalog_bytes(document)
    if len(data) > CATALOG_BYTES:
        raise ValueError("catalog exceeds byte limit")
    try:
        if read_catalog(path) == document:
            return
    except (FileNotFoundError, ValueError, RecursionError):
        pass
    if backup is not None and path.is_file() and not backup.exists():
        backup.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, backup, follow_symlinks=False)
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=CATALOG_NAME + ".", delete=False) as stream:
        temporary = Path(stream.name)
        try:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
            os.replace(temporary, path)
        finally:
            temporary.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_root", type=Path)
    parser.add_argument("--deployed-bin", type=Path)
    parser.add_argument("--deploy-mode", choices=("copy", "symlink"))
    parser.add_argument("--manifest-backup", type=Path)
    parser.add_argument("--settings-backup", type=Path)
    parser.add_argument("--settings-owner-backup", type=Path)
    parser.add_argument("--settings-providers-backup", type=Path)
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--write-source-catalog", action="store_true")
    action.add_argument("--check-source-catalog", action="store_true")
    action.add_argument("--publish-manifest", action="store_true")
    action.add_argument("--forget-symlink-manifest", action="store_true")
    action.add_argument("--write-settings-attestation", action="store_true")
    args = parser.parse_args()
    if args.forget_symlink_manifest:
        if args.deployed_bin is None:
            parser.error("--forget-symlink-manifest requires --deployed-bin")
        path = args.deployed_bin / CATALOG_NAME
        try:
            current = read_catalog(path)
        except (FileNotFoundError, ValueError, RecursionError):
            return 0
        if isinstance(current, dict) and (
            current.get("owner"), current.get("version"), current.get("mode"), current.get("source_root")
        ) == ("hakuspace", 1, "symlink", str(args.source_root.resolve())):
            for name in (SETTINGS_ATTESTATION, OWNER_ATTESTATION, PROVIDERS_ATTESTATION):
                attestation = path.with_name(name)
                try:
                    receipt = read_catalog(attestation)
                    matches_provider = receipt.get("provider") == SETTINGS_ID or (
                        name == PROVIDERS_ATTESTATION and isinstance(receipt.get("providers"), dict)
                    )
                    if matches_provider and receipt.get("revision") == current.get("revision"):
                        attestation.unlink()
                except (FileNotFoundError, ValueError, RecursionError):
                    pass
            path.unlink()
        return 0
    raw_paths = sys.stdin.buffer.read()
    if raw_paths and not raw_paths.endswith(b"\0"):
        parser.error("catalog must be NUL-terminated")
    paths = [Path(os.fsdecode(path)) for path in raw_paths.split(b"\0") if path]
    try:
        expected = source_catalog(paths, args.source_root)
        catalog_path = args.source_root / CATALOG_NAME
        if args.write_settings_attestation:
            if SETTINGS_PATH not in expected["paths"]:
                raise ValueError("settings controller missing from the source catalog")
            for provider_id, relative in EXTRA_SETTINGS_PROVIDERS.items():
                if relative not in expected["paths"]:
                    raise ValueError(f"settings provider {provider_id} missing from the source catalog")
            source = settings_attestation(args.source_root)
            publish_catalog(args.source_root / SETTINGS_ATTESTATION, source)
            publish_catalog(args.source_root / OWNER_ATTESTATION, owner_attestation(source))
            publish_catalog(args.source_root / PROVIDERS_ATTESTATION, providers_attestation(args.source_root))
            return 0
        if args.write_source_catalog:
            publish_catalog(catalog_path, expected)
            return 0
        if read_catalog(catalog_path) != expected:
            raise ValueError("source catalog differs from the deployment registry")
        if args.check_source_catalog:
            root = args.source_root.resolve(strict=True)
            for relative in expected["paths"]:
                checked_source_prefix(root / relative)
            receipt = root / SETTINGS_ATTESTATION
            owner_receipt = root / OWNER_ATTESTATION
            providers_receipt = root / PROVIDERS_ATTESTATION
            if any(p.exists() or p.is_symlink() for p in (receipt, owner_receipt, providers_receipt)):
                verify_source_attestations(root)
            return 0
        if args.publish_manifest or args.deploy_mode:
            if args.deployed_bin is None or args.deploy_mode is None:
                parser.error("manifest operations require --deployed-bin and --deploy-mode")
            path = args.deployed_bin / CATALOG_NAME
            expected_manifest = deployed_catalog(expected, args.source_root, args.deployed_bin, args.deploy_mode)
            if args.publish_manifest:
                publish_catalog(path, expected_manifest, backup=args.manifest_backup)
            elif read_catalog(path) != expected_manifest:
                raise ValueError(f"stale deployment manifest: {path}")
            verify_settings_attestation(args.source_root, args.deployed_bin, expected_manifest,
                                        args.publish_manifest, args.settings_backup, args.settings_owner_backup,
                                        args.settings_providers_backup)
            print(f"Validated core metadata for {len(paths)} scripts (source and deployment).")
            return 0
    except (OSError, ValueError, RecursionError) as exc:
        print(exc, file=sys.stderr)
        return 1
    errors = validate_catalog(paths, args.source_root, args.deployed_bin)
    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    deployment = " and deployment" if args.deployed_bin is not None else ""
    print(f"Validated core metadata for {len(paths)} scripts (source{deployment}).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
