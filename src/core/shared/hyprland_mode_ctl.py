#!/usr/bin/env python3
# HAKU-DESC: Verifies and journals ownership of Hyprland's optional titlebar plugin.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"session","interface":"hyprland_mode_ctl.py"}
# HAKU-TAGS: hyprland, window-mode, recovery

import argparse
from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import socket
import stat
import subprocess
import sys
import tempfile
import time
import uuid

if (Path(__file__).resolve().parent.parent / "lib" / "haku_state.py").is_file():
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "lib"))

from haku_state import bin_dir, state_root
import hyprland_titlebar_style as titlebar
from hikai_settings_ctl import SettingsProtocolError
from theme_settings_ctl import ThemeProtocolError
from hyprland_window_policy import Failure, WindowPolicy, token_valid, valid_policy
from hyprland_minimize import Minimize, unmanaged_action, window_snapshot


PLUGIN = "hyprbars"
PLUGIN_REPO = "https://github.com/omacom/omarchy-hyprland-titlebars.git"
MODES = {"tiling", "floating"}
MANIFEST = {
    "schema": 1,
    "version": "v0.7.4",
    "revision": "7e901cb8f3e9b5c04fac26ffc36a93f209307521",
    "source_sha256": "01d9f2800bcf37adc095f799b828b4bbbd1624a320a89adc2cc8deb296b08dd2",
    "artifact_sha256": "d2cbc37e0e0c4d0deba1580b373acfd94903a8f54e9d176f5b133093d480ed02",
    "abi": "11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947_aq_0.16_hu_0.14_hg_0.8_hc_0.1_hlg_0.6",
    "compiler": "GCC 16.2.1 20260810",
}
HEX64 = re.compile(r"[a-f0-9]{64}")
HEX40 = re.compile(r"[a-f0-9]{40}")
DEFAULT = {
    "schema": 2, "requested": "tiling", "owned": None, "pending": None, "quarantine": None, "failure": None,
    "policy": None,
}
MAX_ARTIFACT = 16 * 1024 * 1024
SIGNATURE = re.compile(r"[a-f0-9]{40}_[0-9]+_[0-9]+")
HANDLE = re.compile(r"[a-f0-9]+")
LEASE_NAME = re.compile(r"[a-f0-9]{32}\.so")
STATE_FIELDS = {"runtime", "signature", "pid", "uid", "start", "boot", "socket"}
LEASE_FIELDS = {"name", "device", "inode", "session", "handle"}


def identity(path):
    info = path.lstat()
    return info.st_dev, info.st_ino


def owned_dir(path, create=False):
    if create:
        path.mkdir(parents=True, exist_ok=True, mode=0o700)
    info = path.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o022:
        raise Failure("unsafe_directory", str(path))


def read_regular(path, limit, private=True):
    flags = os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC
    if private:
        flags |= os.O_NOFOLLOW
    with os.fdopen(os.open(path, flags), "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_size > limit:
            raise Failure("invalid_file", str(path))
        if private and (info.st_uid != os.getuid() or info.st_mode & 0o022):
            raise Failure("invalid_file", str(path))
        data = stream.read(limit + 1)
    if len(data) > limit:
        raise Failure("invalid_file", str(path))
    return data


def read_json(path, default=None, maximum=32 * 1024):
    try:
        return json.loads(read_regular(path, maximum))
    except FileNotFoundError:
        return default
    except (ValueError, UnicodeError) as exc:
        raise Failure("invalid_json", str(path)) from exc


def fsync_dir(path):
    descriptor = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(descriptor)
    finally:
        os.close(descriptor)


def atomic_write(path, data):
    fd, name = tempfile.mkstemp(dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(name, path)
        fsync_dir(path.parent)
    finally:
        Path(name).unlink(missing_ok=True)


def write_json(path, data):
    atomic_write(path, (json.dumps(data, sort_keys=True) + "\n").encode())


def process_start(pid, allow_stopped=True):
    parts = Path(f"/proc/{pid}/stat").read_text().rsplit(") ", 1)[1].split()
    if parts[0] in {"Z", "X"} or not allow_stopped and parts[0] in {"T", "t"}:
        return None
    return int(parts[19])


def boot_id():
    return Path("/proc/sys/kernel/random/boot_id").read_text().strip()


def is_hyprland_exe(name):
    return name.removesuffix(" (deleted)") in {"Hyprland", ".Hyprland-wrapped"}


def same_process(record):
    try:
        return record["boot"] == boot_id() and record["start"] == process_start(record["pid"])
    except FileNotFoundError:
        return False


class Deadline:
    def __init__(self, seconds):
        self.end = time.monotonic() + seconds

    def remaining(self, maximum=3.0):
        result = min(self.end - time.monotonic(), maximum)
        if result <= 0:
            raise Failure("deadline_exceeded")
        return result

    @contextmanager
    def reserve(self, seconds):
        original = self.end
        self.end -= seconds
        try:
            yield
        finally:
            self.end = original


class Session:
    def __init__(self, deadline):
        self.deadline = deadline
        sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
        desktop = os.environ.get("XDG_CURRENT_DESKTOP", "").lower()
        if (desktop and "hyprland" not in desktop.split(":")) or not sig:
            raise Failure("unsupported_session")
        if not SIGNATURE.fullmatch(sig):
            raise Failure("invalid_session")
        runtime = Path(os.environ.get("XDG_RUNTIME_DIR", ""))
        if not runtime.is_absolute() or runtime.resolve() != runtime:
            raise Failure("invalid_session", "XDG_RUNTIME_DIR must name the private runtime directory")
        self.runtime = runtime
        self.signature = sig
        self.directory = runtime / "hypr" / sig
        self.command = self.directory / ".socket.sock"
        self.events = self.directory / ".socket2.sock"
        self.display = os.environ.get("WAYLAND_DISPLAY", "")
        self.record = self.current_identity()

    def current_identity(self):
        owned_dir(self.runtime)
        owned_dir(self.directory)
        for path in (self.command, self.events):
            if len(os.fsencode(path)) > 107:
                raise Failure("invalid_session", "Hyprland IPC socket path is too long")
            info = path.lstat()
            if info.st_uid != os.getuid() or not stat.S_ISSOCK(info.st_mode):
                raise Failure("invalid_session", "Hyprland IPC must be a local, owned socket")
        record = read_regular(self.directory / "hyprland.lock", 1024).decode().splitlines()
        if (len(record) != 2 or not record[0].isdecimal() or not record[1]
                or not self.display or self.runtime / self.display != self.runtime / record[1]):
            raise Failure("invalid_session", "The Wayland display does not match the selected Hyprland instance")
        display = self.runtime / record[1]
        info = display.lstat()
        if info.st_uid != os.getuid() or not stat.S_ISSOCK(info.st_mode):
            raise Failure("invalid_session", "Wayland display must be a local, owned socket")
        pid = int(record[0])
        process = Path(f"/proc/{pid}")
        start = process_start(pid)
        if (pid < 2 or start is None or process.stat().st_uid != os.getuid()
                or not is_hyprland_exe((process / "exe").readlink().name)):
            raise Failure("invalid_session", "The selected instance does not name a live Hyprland process")
        return {
            "runtime": str(self.runtime), "signature": self.signature, "pid": pid, "uid": os.getuid(),
            "start": start, "boot": boot_id(), "socket": list(identity(self.command)),
        }

    def confirm(self):
        if self.current_identity() != self.record:
            raise Failure("session_changed")

    def ipc(self, *args):
        self.confirm()
        try:
            result = subprocess.run(
                ["hyprctl", "-i", self.signature, *args], capture_output=True, text=True,
                timeout=self.deadline.remaining(),
            )
        except subprocess.TimeoutExpired as exc:
            raise Failure("ipc_timeout") from exc
        self.confirm()
        if result.returncode != 0:
            raise Failure("ipc_failure", (result.stdout or result.stderr).strip()[:300])
        return result.stdout.strip()

    def json_ipc(self, *args):
        try:
            return json.loads(self.ipc("-j", *args))
        except (ValueError, UnicodeError) as exc:
            raise Failure("invalid_ipc_reply") from exc

    def version_info(self):
        version = self.json_ipc("version")
        if not isinstance(version, dict) or not isinstance(version.get("abiHash"), str) or not version["abiHash"]:
            raise Failure("invalid_ipc_reply")
        return version

    def verify_abi(self, expected_abi=None):
        version = self.json_ipc("version")
        target = expected_abi or MANIFEST["abi"]
        if not isinstance(version, dict) or version.get("abiHash") != target or version.get("dirty") is not False:
            raise Failure("abi_mismatch")

    def plugin_handle(self):
        plugins = self.json_ipc("plugin", "list")
        if not isinstance(plugins, list) or any(
            not isinstance(item, dict) or not isinstance(item.get("name"), str) for item in plugins
        ):
            raise Failure("invalid_ipc_reply")
        matches = [item for item in plugins if item["name"].casefold() == PLUGIN]
        if len(matches) > 1:
            raise Failure("plugin_conflict")
        handle = matches[0].get("handle") if matches else None
        if matches and (not isinstance(handle, str) or not HANDLE.fullmatch(handle)):
            raise Failure("invalid_ipc_reply")
        return handle

    def verify_config(self):
        errors = self.ipc("configerrors")
        if errors:
            raise Failure("config_errors", errors[:300])

    @contextmanager
    def watch_reload(self):
        with socket.socket(socket.AF_UNIX) as events:
            events.settimeout(self.deadline.remaining())
            try:
                events.connect(str(self.events))
            except OSError as exc:
                raise Failure("reload_event_unavailable") from exc
            yield events

    def wait_for_reload(self, events):
        pending = b""
        received = 0
        try:
            while received < 65536:
                events.settimeout(self.deadline.remaining())
                chunk = events.recv(4096)
                if not chunk:
                    break
                received += len(chunk)
                *lines, pending = (pending + chunk).split(b"\n")
                if b"configreloaded>>" in lines:
                    self.confirm()
                    return
        except TimeoutError as exc:
            raise Failure("reload_event_timeout") from exc
        raise Failure("reload_event_unavailable")

    def lease_path(self, lease):
        return self.runtime / "hakuspace" / "hyprland-titlebars" / lease["name"]

    def create_lease(self, data):
        directory = self.runtime / "hakuspace" / "hyprland-titlebars"
        owned_dir(directory.parent, create=True)
        owned_dir(directory, create=True)
        path = directory / (uuid.uuid4().hex + ".so")
        if re.search(r"\s", str(path)):
            raise Failure("unsupported_plugin_path", "Hyprland's plugin command does not support whitespace in paths")
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_CLOEXEC, 0o600)
        with os.fdopen(fd, "wb") as out:
            out.write(data)
            out.flush()
            os.fsync(out.fileno())
        fsync_dir(directory)
        device, inode = identity(path)
        return {
            "name": path.name, "device": [os.major(device), os.minor(device)], "inode": inode,
            "session": self.record, "handle": None,
        }

    def mapping_present(self, lease):
        self.confirm()
        path = str(self.lease_path(lease))
        with Path(f"/proc/{self.record['pid']}/maps").open() as mappings:
            for line in mappings:
                fields = line.rstrip("\n").split(maxsplit=5)
                if len(fields) == 6 and fields[5] in {path, path + " (deleted)"}:
                    device = [int(part, 16) for part in fields[3].split(":")]
                    if device == lease["device"] and int(fields[4]) == lease["inode"]:
                        self.confirm()
                        return True
        self.confirm()
        return False

    def revoke(self, lease):
        path = self.lease_path(lease)
        try:
            info = path.lstat()
        except FileNotFoundError:
            return
        owned_dir(path.parent.parent)
        owned_dir(path.parent)
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid()
                or info.st_ino != lease["inode"]
                or [os.major(info.st_dev), os.minor(info.st_dev)] != lease["device"]):
            raise Failure("lease_identity_changed")
        path.unlink()
        fsync_dir(path.parent)


def valid_session(record):
    return (
        isinstance(record, dict) and record.keys() == STATE_FIELDS
        and isinstance(record["signature"], str) and SIGNATURE.fullmatch(record["signature"])
        and isinstance(record["runtime"], str) and Path(record["runtime"]).is_absolute()
        and isinstance(record["boot"], str) and len(record["boot"]) == 36
        and isinstance(record["socket"], list) and len(record["socket"]) == 2
        and all(type(value) is int and value >= 0 for value in record["socket"])
        and type(record["pid"]) is int and record["pid"] > 1
        and type(record["start"]) is int and record["start"] >= 0
        and type(record["uid"]) is int and record["uid"] == os.getuid()
    )


def valid_lease(lease):
    return (
        isinstance(lease, dict) and lease.keys() == LEASE_FIELDS
        and isinstance(lease["name"], str) and LEASE_NAME.fullmatch(lease["name"])
        and isinstance(lease["device"], list) and len(lease["device"]) == 2
        and all(type(value) is int and value >= 0 for value in lease["device"])
        and type(lease["inode"]) is int and lease["inode"] > 0 and valid_session(lease["session"])
        and (lease["handle"] is None or isinstance(lease["handle"], str) and HANDLE.fullmatch(lease["handle"]))
    )


def plugin_checkout_dir():
    raw = os.environ.get("XDG_DATA_HOME", "")
    base = Path(raw) if raw.startswith("/") else Path.home() / ".local" / "share"
    return base / "hakuspace" / "hyprbars"


def valid_manifest(data):
    if data == MANIFEST:
        return True
    return (
        isinstance(data, dict)
        and data.keys() == {"schema", "origin", "version", "revision", "artifact_sha256", "abi", "compiler"}
        and data["schema"] == 2
        and data["origin"] == PLUGIN_REPO
        and isinstance(data["version"], str) and 0 < len(data["version"]) <= 64
        and isinstance(data["revision"], str) and bool(HEX40.fullmatch(data["revision"]))
        and isinstance(data["artifact_sha256"], str) and bool(HEX64.fullmatch(data["artifact_sha256"]))
        and isinstance(data["abi"], str) and 0 < len(data["abi"]) <= 256
        and isinstance(data["compiler"], str) and len(data["compiler"]) <= 256
    )


class Store:
    def __init__(self):
        self.directory = state_root() / "hyprland-mode"
        self.journal = self.directory / "state.json"
        self.lockfile = self.directory / "transition.lock"
        self.rollback_fence = self.directory / "installation-rollback.json"
        self.artifact = self.directory / "titlebars.so"
        self.manifest = self.directory / "prepared.json"
        self.checkout = plugin_checkout_dir()

    def read(self):
        if not self.directory.exists() and not self.directory.is_symlink():
            return DEFAULT.copy()
        owned_dir(self.directory)
        data = read_json(self.journal, DEFAULT.copy(), 1024 * 1024)
        if isinstance(data, dict) and data.get("schema") == 1 and data.keys() == DEFAULT.keys() - {"policy"}:
            data = {**data, "schema": 2, "policy": None}
        policy = data.get("policy") if isinstance(data, dict) else None
        if isinstance(policy, dict) and policy.keys() == {"epoch", "session", "phase", "worker", "windows", "seen"}:
            windows = policy["windows"]
            if isinstance(windows, dict) and all(isinstance(item, dict) and isinstance(item.get("address"), str) for item in windows.values()):
                policy.update(parked={}, first_addresses={item["address"]: stable for stable, item in windows.items()})
        if (not isinstance(data, dict) or data.keys() != DEFAULT.keys() or data["schema"] != 2
                or not valid_policy(data["policy"], valid_session)
                or data["requested"] not in ("tiling", "floating")
                or any(data[key] is not None and not isinstance(data[key], str) for key in ("quarantine", "failure"))
                or data["owned"] is not None and (not valid_lease(data["owned"]) or data["owned"]["handle"] is None)):
            raise Failure("invalid_state")
        pending = data["pending"]
        if pending is not None and (not isinstance(pending, dict) or pending.keys() != {"action", "lease"}
                or pending["action"] not in ("load", "unload") or not valid_lease(pending["lease"])
                or pending["action"] == "unload" and data["owned"] != pending["lease"]
                or pending["action"] == "load" and (data["owned"] is not None or pending["lease"]["handle"] is not None)):
            raise Failure("invalid_state")
        if data["policy"] and (not data["owned"] or data["policy"]["session"] != data["owned"]["session"]):
            raise Failure("invalid_state")
        return data

    @staticmethod
    def verify_lock(fd):
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o022:
            raise Failure("invalid_lock")

    def rollback_state(self):
        absent = object()
        data = read_json(self.rollback_fence, absent)
        if data is absent:
            return None
        if (not isinstance(data, dict) or data.keys() != {"phase", "token"}
                or data["phase"] not in ("pending", "complete") or not token_valid(data["token"])):
            raise Failure("invalid_rollback_fence")
        return data

    def verify_enable_allowed(self):
        if self.rollback_state() is not None:
            raise Failure("installation_rollback_disabled")

    def transition_busy(self):
        try:
            owned_dir(self.directory)
            fd = os.open(self.lockfile, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK)
        except FileNotFoundError:
            return False
        try:
            self.verify_lock(fd)
            try:
                fcntl.flock(fd, fcntl.LOCK_SH | fcntl.LOCK_NB)
            except BlockingIOError:
                return True
            return False
        finally:
            os.close(fd)

    @contextmanager
    def lock(self, deadline):
        owned_dir(self.directory, create=True)
        fd = os.open(self.lockfile, os.O_RDWR | os.O_NOFOLLOW | os.O_CREAT | os.O_CLOEXEC | os.O_NONBLOCK, 0o600)
        try:
            self.verify_lock(fd)
            end = time.monotonic() + deadline.remaining(2.5)
            while True:
                try:
                    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    break
                except BlockingIOError as exc:
                    if time.monotonic() >= end:
                        raise Failure("transition_busy") from exc
                    time.sleep(0.025)
            yield fd
        finally:
            os.close(fd)

    def write(self, state):
        write_json(self.journal, state)

    @staticmethod
    def verified_bytes(path, expected_sha256=None, private=True):
        try:
            data = read_regular(path, MAX_ARTIFACT, private=private)
        except FileNotFoundError as exc:
            raise Failure("artifact_missing") from exc
        target_hash = expected_sha256 or MANIFEST["artifact_sha256"]
        if hashlib.sha256(data).hexdigest() != target_hash:
            raise Failure("artifact_integrity")
        return data

    def prepared_manifest(self):
        data = read_json(self.manifest)
        if not valid_manifest(data):
            raise Failure("manifest_unavailable")
        return data

    def prepared_bytes(self):
        manifest = self.prepared_manifest()
        return self.verified_bytes(self.artifact, manifest["artifact_sha256"])

    def prepare(self, source):
        data = self.verified_bytes(source, MANIFEST["artifact_sha256"], private=False)
        atomic_write(self.artifact, data)
        write_json(self.manifest, MANIFEST)

    def install_built(self, source, manifest):
        if not valid_manifest(manifest):
            raise Failure("invalid_json", "Invalid built plugin manifest")
        data = self.verified_bytes(source, manifest["artifact_sha256"], private=False)
        if not data.startswith(b"\x7fELF"):
            raise Failure("invalid_file", "Built plugin is not a valid ELF shared library")
        atomic_write(self.artifact, data)
        write_json(self.manifest, manifest)


def read_titlebar(policy, inputs=None):
    document = read_json(policy.style_path)
    if (not isinstance(document, dict) or document.keys() != {"inputs", "style"}
            or not isinstance(document["inputs"], str) or not re.fullmatch(r"[a-f0-9]{64}", document["inputs"])
            or inputs is not None and document["inputs"] != inputs):
        raise ValueError("Titlebar snapshot is missing or stale")
    try:
        return titlebar.validate(document["style"])
    except ThemeProtocolError as exc:
        raise ValueError("Invalid titlebar font") from exc


def style_file_stamp(policy):
    try:
        info = policy.style_path.stat()
        return info.st_ino, info.st_mtime_ns
    except FileNotFoundError:
        return None


class ThemeInputsChanged(ValueError):
    pass


def publish_titlebar(policy):
    policy.directory.mkdir(mode=0o700, exist_ok=True)
    policy.check_directory()
    before = titlebar.source_signature()
    try:
        style = titlebar.project()
    except SettingsProtocolError as exc:
        if str(exc) in {"preferences_busy", "preferences_changed"}:
            raise ThemeInputsChanged("Hikai appearance snapshot is being updated") from exc
        raise
    if before != titlebar.source_signature():
        raise ThemeInputsChanged("Theme inputs changed while reading")
    try:
        current = read_titlebar(policy, before)
    except (Failure, OSError, ValueError):
        current = None
    if current != style:
        write_json(policy.style_path, {"inputs": before, "style": style})
    return style, before


def theme_publication(store, session):
    with store.lock(session.deadline):
        state = store.read()
        if not state["policy"] or state["quarantine"] or state["policy"]["session"] != session.record:
            return
        policy = WindowPolicy(store, session, state)
        if running_policy_worker(policy) and has_owner(session, state["owned"], session.plugin_handle()):
            publish_titlebar(policy)


def running_policy_worker(policy):
    worker = policy.data["worker"]
    if policy.data["phase"] != "active" or not worker:
        return False
    try:
        return process_start(worker[0], allow_stopped=False) == worker[1] and policy.heartbeat()
    except FileNotFoundError:
        return False


def verify_live_policy(policy):
    if not running_policy_worker(policy):
        raise Failure("window_worker_unverified")
    policy.verify_scope()
    policy.verify_windows()


def start_window_policy(store, state, session):
    if state["policy"]:
        verify_live_policy(WindowPolicy(store, session, state))
        return
    state["policy"] = {
        "epoch": uuid.uuid4().hex, "session": session.record, "phase": "starting", "worker": None, "windows": {}, "seen": [],
        "parked": {}, "first_addresses": {},
    }
    store.write(state)
    policy = WindowPolicy(store, session, state)
    style, _ = publish_titlebar(policy)
    with session.watch_reload() as stream:
        policy.arm(style)
        policy.admit(style)
        with (policy.directory / "worker.log").open("ab") as log:
            worker = subprocess.Popen(
                [sys.executable, str(Path(__file__).resolve()), "_worker", policy.data["epoch"], str(stream.fileno())],
                stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True, pass_fds=(stream.fileno(),),
            )
        end = time.monotonic() + session.deadline.remaining(2)
        while not (policy.directory / "worker-ready").is_file():
            if worker.poll() is not None or time.monotonic() >= end:
                raise Failure("window_worker_unverified")
            time.sleep(.025)
        worker_start = process_start(worker.pid, allow_stopped=False)
        if worker_start is None:
            raise Failure("window_worker_unverified")
        policy.data.update(phase="active", worker=[worker.pid, worker_start])
        if not running_policy_worker(policy):
            raise Failure("window_worker_unverified")
        policy.verify_scope()
        store.write(state)


def stop_window_policy(store, state, session):
    if not state["policy"]:
        return
    policy = WindowPolicy(store, session, state)
    if policy.data["session"] != session.record:
        if same_process(policy.data["session"]):
            raise Failure("other_session_active")
        if policy.data["session"]["runtime"] == str(session.runtime):
            policy.clear_files()
    else:
        policy.data["phase"] = "stopping"
        policy.save()
        policy.revoke()
        Minimize(policy).restore_all()
        if policy.data["windows"]:
            policy.rollback()
        if policy.directory.exists():
            try:
                policy.disarm(has_owner(session, state["owned"], session.plugin_handle()))
            finally:
                policy.revoke()
            policy.clear_files()
    state["policy"] = None
    store.write(state)


def worker_state(store, epoch, session):
    state = store.read()
    data = state["policy"]
    if data and data["epoch"] == epoch and data["session"] == session.record:
        return state
    return None


class PolicyEventStream:
    def __init__(self, connection):
        self.connection = connection
        self.partial = b""
        self.events = []

    def poll(self, seconds):
        self.connection.settimeout(seconds)
        try:
            chunk = self.connection.recv(65536)
        except TimeoutError:
            return
        if not chunk:
            raise Failure("window_event_stream_disconnected")
        *lines, self.partial = (self.partial + chunk).split(b"\n")
        for line in lines:
            name, _, value = line.partition(b">>")
            if (name in {b"configreloaded", b"openwindow", b"closewindow", b"changefloatingmode", b"movewindow", b"activespecial", b"fullscreen"}
                    or name == b"custom" and value.startswith(b"hakuspace-policy-ready-")):
                self.events.append((name.decode(), value.decode(errors="replace")))
        if len(self.partial) > 65536 or len(self.events) > 16384:
            raise Failure("window_event_stream_overflow")

    def take(self):
        events, self.events = self.events, []
        return events

    def until(self, token, deadline):
        return self.until_event(("custom", token), deadline)

    def until_event(self, expected, deadline):
        while True:
            for index, event in enumerate(self.events):
                if event == expected:
                    preceding, self.events = self.events[:index], self.events[index + 1:]
                    return preceding
            self.poll(deadline.remaining(.7))


def run_policy_worker(store, epoch, descriptor):
    if not token_valid(epoch) or descriptor < 3:
        raise Failure("invalid_worker")
    session = Session(Deadline(10))
    initial = worker_state(store, epoch, session)
    if not initial:
        return
    policy = WindowPolicy(store, session, initial)
    ready = policy.directory / "worker-ready"
    style = read_titlebar(policy)
    inputs = None
    published = style_file_stamp(policy)
    retry_after = 0.0
    ready.touch(mode=0o600, exist_ok=False)
    with socket.socket(fileno=descriptor) as connection:
        stream = PolicyEventStream(connection)
        try:
            while True:
                state = worker_state(store, epoch, session)
                if not state or state["quarantine"] or state["policy"]["phase"] == "stopping":
                    return
                if not stream.events or state["policy"]["phase"] != "active":
                    stream.poll(.7)
                try:
                    next_inputs = titlebar.source_signature()
                except OSError:
                    next_inputs = inputs
                changed = inputs != next_inputs and time.monotonic() >= retry_after
                next_published = style_file_stamp(policy)
                pending = any(entry["stage"] != "parked" for entry in state["policy"]["parked"].values())
                if (not stream.events and not changed and published == next_published and not pending) or state["policy"]["phase"] != "active":
                    ready.touch(exist_ok=True)
                    continue
                session.deadline = Deadline(14)
                try:
                    with store.lock(session.deadline):
                        state = worker_state(store, epoch, session)
                        if not state or state["quarantine"] or state["policy"]["phase"] != "active":
                            return
                        policy = WindowPolicy(store, session, state)
                        policy.revoke()
                        if not has_owner(session, state["owned"], session.plugin_handle()):
                            raise Failure("owned_plugin_missing")
                        next_style = style
                        if changed or published != next_published:
                            try:
                                try:
                                    next_style = read_titlebar(policy, next_inputs)
                                except (Failure, OSError, ValueError):
                                    if not changed:
                                        raise
                                    next_style, next_inputs = publish_titlebar(policy)
                            except ThemeInputsChanged:
                                retry_after = time.monotonic() + 0.25
                            except (Failure, ThemeProtocolError, ValueError, KeyError, OSError) as exc:
                                print(f"Hyprland titlebars retained previous style: {exc}", file=sys.stderr)
                                inputs = next_inputs
                            else:
                                inputs = next_inputs
                                retry_after = 0.0
                            published = style_file_stamp(policy)
                        policy.observe_events(stream.take(), stream, next_style, previous_style=style)
                        Minimize(policy).reconcile_journal()
                        style = next_style
                        ready.touch(exist_ok=True)
                except Failure as exc:
                    if exc.reason != "transition_busy":
                        raise
        except (Failure, OSError, ValueError, TypeError, KeyError) as exc:
            print(f"Hyprland window worker: {exc}", file=sys.stderr)
        session.deadline = Deadline(15)
        with store.lock(session.deadline):
            state = worker_state(store, epoch, session)
            if state:
                state["quarantine"] = "window_policy_interrupted"
                state["failure"] = "window_worker_unverified"
                store.write(state)
                recover(store, state, session, preserve_failure=True)


def active_lease(state):
    return state["pending"]["lease"] if state["pending"] else state["owned"]


def has_owner(session, lease, handle):
    return lease and lease["session"] == session.record and handle and (
        lease["handle"] is None or lease["handle"] == handle
    ) and session.mapping_present(lease)


def verify_clear(session, lease=None):
    if session.plugin_handle() or lease and session.mapping_present(lease):
        raise Failure("plugin_conflict")


def unload(session, lease):
    session.revoke(lease)
    handle = session.plugin_handle()
    if not has_owner(session, lease, handle):
        if not handle and not session.mapping_present(lease):
            return
        raise Failure("plugin_conflict")
    with session.watch_reload() as watch:
        result = session.ipc("plugin", "unload", str(session.lease_path(lease)))
        if result != "ok":
            raise Failure("plugin_unload_failed", result[:300])
        session.wait_for_reload(watch)
    verify_clear(session, lease)


def recover(store, state, session, preserve_failure=False):
    stop_window_policy(store, state, session)
    lease = active_lease(state)
    if lease and lease["session"] == session.record:
        if not state["pending"]:
            state["pending"] = {"action": "unload", "lease": lease}
            store.write(state)
        unload(session, lease)
    else:
        if lease and same_process(lease["session"]):
            raise Failure("other_session_active")
        verify_clear(session)
        if lease and lease["session"]["runtime"] == str(session.runtime):
            session.revoke(lease)
    store.write({
        **DEFAULT,
        "requested": state["requested"] if preserve_failure else "tiling",
        "failure": state["failure"] if preserve_failure or state["failure"] == "minimize_geometry_degraded" else None,
        "quarantine": state["quarantine"] if preserve_failure else None,
    })


def reconcile(store, state, session):
    lease = active_lease(state)
    if not lease:
        return
    if lease["session"] != session.record and same_process(lease["session"]):
        raise Failure("other_session_active")
    policy = state["policy"]
    if policy and (policy["session"] != session.record or not running_policy_worker(WindowPolicy(store, session, state))):
        if policy["session"]["runtime"] == str(session.runtime):
            WindowPolicy(store, session, state).revoke()
        state["quarantine"] = "window_policy_interrupted"
        store.write(state)
    if state["pending"] or lease["session"] != session.record:
        # A disconnected permission request may still try to open its path.
        if lease["session"]["runtime"] == str(session.runtime):
            session.revoke(lease)
        state["quarantine"] = "interrupted_transition" if state["pending"] else "previous_session_unverified"
        store.write(state)


def run_installation_rollback(store, state, backup, deadline, lock_fd):
    script = Path(__file__).resolve().parents[3] / "rollback.sh"
    if not script.is_file():
        raise Failure("rollback_entry_unavailable")
    token = uuid.uuid4().hex
    write_json(store.rollback_fence, {"phase": "pending", "token": token})

    lease = active_lease(state)
    policy = state["policy"]
    records = ([lease["session"]] if lease else []) + ([policy["session"]] if policy else [])
    if any(same_process(record) for record in records):
        try:
            session = Session(deadline)
        except (Failure, OSError, ValueError) as exc:
            raise Failure("rollback_live_session", "Run rollback inside the Hyprland session that owns Floating Mode.") from exc
        if any(same_process(record) and record != session.record for record in records):
            raise Failure("rollback_live_session", "Run rollback inside the Hyprland session that owns Floating Mode.")
        recover(store, state, session)
    elif records:
        store.write(DEFAULT.copy())

    store.manifest.unlink(missing_ok=True)
    fsync_dir(store.directory)
    result = subprocess.run(
        [str(script), "--restore-quiesced", str(backup), str(lock_fd), token],
        pass_fds=(lock_fd,), check=False,
    )
    if result.returncode:
        raise Failure("installation_rollback_incomplete", f"File restoration exited {result.returncode}. Retry rollback.")
    write_json(store.rollback_fence, {"phase": "complete", "token": token})


def rearm_preparation(store, session, artifact):
    fence = store.rollback_state()
    if not fence or fence["phase"] != "complete":
        raise Failure("installation_rollback_incomplete" if fence else "rearm_not_required")
    installed = bin_dir()
    manifest = read_json(installed / ".hakuspace-core.json", maximum=256 * 1024)
    receipt = read_json(installed / ".hakuspace-settings.json")
    if (not isinstance(manifest, dict) or not isinstance(receipt, dict)
            or not isinstance(manifest.get("entries"), dict)
            or "shared/hyprland_mode_ctl.py" not in manifest["entries"]
            or not manifest.get("revision") or manifest["revision"] != receipt.get("revision")
            or (installed / Path(__file__).name).resolve() != Path(__file__).resolve()):
        raise Failure("installed_controller_unverified", "Reinstall and verify the release candidate before re-arming.")
    verify_clear(session)
    session.verify_abi()
    store.prepare(artifact)
    store.rollback_fence.unlink()
    fsync_dir(store.directory)


def rollback_load(store, state, session, lease, error):
    detail = str(error)
    try:
        unload(session, lease)
    except (Failure, OSError, ValueError) as rollback:
        state["quarantine"] = "rollback_unverified"
        detail += f". Rollback unverified: {rollback}"
    else:
        state["pending"] = None
        if error.reason in {"ipc_timeout", "session_changed", "deadline_exceeded"}:
            state["quarantine"] = "interrupted_transition"
    state["failure"] = error.reason
    try:
        store.write(state)
    except (Failure, OSError) as journal:
        detail += f". Journal write failed: {journal}"
    raise Failure(error.reason, detail) from error


def load(store, state, session):
    manifest = None
    try:
        manifest = store.prepared_manifest()
    except Failure:
        pass
    expected_abi = manifest["abi"] if isinstance(manifest, dict) and isinstance(manifest.get("abi"), str) else None
    session.verify_abi(expected_abi)
    session.verify_config()
    verify_clear(session)
    lease = session.create_lease(store.prepared_bytes())
    state["pending"] = {"action": "load", "lease": lease}
    try:
        store.write(state)
    except (Failure, OSError):
        session.revoke(lease)
        raise
    try:
        with session.deadline.reserve(5), session.watch_reload() as watch:
            verify_clear(session, lease)
            result = session.ipc("plugin", "load", str(session.lease_path(lease)))
            if result != "ok":
                raise Failure("plugin_load_failed", result[:300])
            session.wait_for_reload(watch)
            session.verify_config()
            handle = session.plugin_handle()
            if not has_owner(session, lease, handle):
                raise Failure("plugin_unverified")
            try:
                store.write({**state, "owned": {**lease, "handle": handle}, "pending": None})
            except (Failure, OSError) as exc:
                raise Failure("state_commit_failed", str(exc)) from exc
    except (Failure, OSError, ValueError) as exc:
        error = exc if isinstance(exc, Failure) else Failure("ipc_failure", str(exc))
        rollback_load(store, state, session, lease, error)


def transition(store, state, session, mode):
    if mode != "tiling":
        store.verify_enable_allowed()
    lease = active_lease(state)
    if lease and lease["session"] != session.record:
        reconcile(store, state, session)
        raise Failure("recover_required")
    if state["pending"] or state["quarantine"]:
        raise Failure("recover_required")
    owned = state["owned"]
    handle = session.plugin_handle()
    if handle and not has_owner(session, owned, handle):
        raise Failure("plugin_conflict")
    if mode == "toggle":
        mode = "tiling" if owned and handle else "floating"
    state["requested"] = mode
    state["failure"] = None
    store.write(state)
    if mode == "tiling":
        recover(store, state, session)
        return
    try:
        if owned and not handle:
            raise Failure("owned_plugin_missing")
        if not owned:
            load(store, state, session)
            state = store.read()
        with session.deadline.reserve(6):
            manifest = None
            try:
                manifest = store.prepared_manifest()
            except Failure:
                pass
            expected_abi = manifest["abi"] if isinstance(manifest, dict) and isinstance(manifest.get("abi"), str) else None
            session.verify_abi(expected_abi)
            session.verify_config()
            start_window_policy(store, state, session)
    except (Failure, ThemeProtocolError, OSError, ValueError, TypeError, KeyError) as exc:
        failure = exc if isinstance(exc, Failure) else Failure("window_policy_unverified", str(exc))
        try:
            latest = store.read()
            latest["failure"] = failure.reason
            store.write(latest)
            if latest["owned"] and failure.reason != "owned_plugin_missing":
                recover(store, latest, session, preserve_failure=True)
        except (Failure, OSError, ValueError) as cleanup:
            raise Failure(failure.reason, f"{failure}. Recovery unverified: {cleanup}") from exc
        raise failure


def status_result(state, reason=None, *, busy=False):
    return {
        "requested": state["requested"], "effective": "unknown", "prepared": False,
        "installed": False, "version": None,
        "quarantine": state["quarantine"], "reason": reason, "busy": busy,
        "barsHidden": False,
    }


def _build_env():
    env = {**os.environ, "GIT_TERMINAL_PROMPT": "0"}
    pkg_check = subprocess.run(["pkg-config", "--exists", "hyprland"], env=env, capture_output=True)
    if pkg_check.returncode == 0:
        return env
    user = env.get("USER") or ""
    if user:
        hyprpm_pc = Path(f"/var/cache/hyprpm/{user}/headersRoot/share/pkgconfig")
        if (hyprpm_pc / "hyprland.pc").is_file():
            existing = env.get("PKG_CONFIG_PATH", "")
            env["PKG_CONFIG_PATH"] = f"{hyprpm_pc}:{existing}" if existing else str(hyprpm_pc)
            if subprocess.run(["pkg-config", "--exists", "hyprland"], env=env, capture_output=True).returncode == 0:
                return env
    raise Failure(
        "headers_missing",
        "Hyprland development headers were not found. Install hyprland headers or run 'hyprpm update'.",
    )


def _run_build_cmd(args, *, env, cwd=None, timeout=120, reason="build_failed"):
    try:
        result = subprocess.run(
            args, cwd=cwd, env=env, capture_output=True, text=True, errors="replace", timeout=timeout,
        )
    except FileNotFoundError as exc:
        raise Failure("build_tools_missing", f"Missing required tool: {args[0]}") from exc
    except subprocess.TimeoutExpired as exc:
        raise Failure(reason, f"{args[0]} timed out") from exc
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip().splitlines()
        summary = detail[-1][:280] if detail else f"{args[0]} exited {result.returncode}"
        raise Failure(reason, summary)
    return result.stdout.strip()


def _sync_plugin_checkout(checkout, env, update=False):
    if checkout.is_symlink():
        raise Failure("invalid_file", "Refusing to use symlinked Hyprbar source directory")
    checkout.parent.mkdir(parents=True, exist_ok=True, mode=0o755)

    def fresh_clone():
        stage = Path(tempfile.mkdtemp(prefix="hyprbars.tmp.", dir=checkout.parent))
        try:
            target = stage / "src"
            _run_build_cmd(
                ["git", "clone", "--depth", "1", "--branch", "main", "--", PLUGIN_REPO, str(target)],
                env=env, timeout=60, reason="clone_failed",
            )
            if checkout.exists():
                shutil.rmtree(checkout)
            os.replace(target, checkout)
        finally:
            shutil.rmtree(stage, ignore_errors=True)

    if update and (checkout / ".git").is_dir():
        try:
            origin = _run_build_cmd(
                ["git", "-C", str(checkout), "remote", "get-url", "origin"],
                env=env, timeout=10, reason="clone_failed",
            )
            if origin != PLUGIN_REPO:
                fresh_clone()
            else:
                _run_build_cmd(
                    ["git", "-C", str(checkout), "fetch", "--depth", "1", "--tags", "origin", "main"],
                    env=env, timeout=60, reason="clone_failed",
                )
                _run_build_cmd(
                    ["git", "-C", str(checkout), "checkout", "-B", "main", "origin/main"],
                    env=env, timeout=15, reason="clone_failed",
                )
        except Failure:
            fresh_clone()
    else:
        fresh_clone()


def build_and_install_plugin(store, state, session, *, update=False):
    store.verify_enable_allowed()
    missing = [tool for tool in ("git", "cmake", "pkg-config") if shutil.which(tool) is None]
    compiler_bin = shutil.which("c++") or shutil.which("g++")
    if compiler_bin is None:
        missing.append("g++")
    if missing:
        raise Failure(
            "build_tools_missing",
            f"Missing build tools: {', '.join(missing)}. Install base-devel and cmake first.",
        )
    env = _build_env()
    version_info = session.version_info()
    if version_info.get("dirty") is not False:
        raise Failure("abi_mismatch", "Hyprland reports a dirty build ABI")
    live_abi = version_info["abiHash"]

    was_floating = bool(update and state["requested"] == "floating" and state["owned"] and not state["quarantine"])
    if state["policy"] or state["owned"] or state["pending"] or state["quarantine"]:
        recover(store, state, session)

    _sync_plugin_checkout(store.checkout, env, update=update)

    with tempfile.TemporaryDirectory(prefix="hakuspace-hyprbar-build.") as build_root:
        build_dir = Path(build_root) / "build"
        cmake_args = ["cmake", "-S", str(store.checkout), "-B", str(build_dir), "-DCMAKE_BUILD_TYPE=Release"]
        if shutil.which("ninja"):
            cmake_args.extend(["-G", "Ninja"])
        _run_build_cmd(cmake_args, env=env, timeout=45, reason="build_failed")
        jobs = str(max(1, os.cpu_count() or 1))
        _run_build_cmd(["cmake", "--build", str(build_dir), "-j", jobs], env=env, timeout=120, reason="build_failed")
        built = build_dir / "titlebars.so"
        if not built.is_file():
            raise Failure("build_failed", "Build succeeded without producing titlebars.so")
        artifact_hash = hashlib.sha256(read_regular(built, MAX_ARTIFACT, private=False)).hexdigest()
        version = _run_build_cmd(
            ["git", "-C", str(store.checkout), "describe", "--tags", "--always"],
            env=env, timeout=10, reason="build_failed",
        ) or "main"
        revision = _run_build_cmd(
            ["git", "-C", str(store.checkout), "rev-parse", "HEAD"],
            env=env, timeout=10, reason="build_failed",
        )
        compiler_line = _run_build_cmd(
            [compiler_bin, "--version"], env=env, timeout=10, reason="build_failed",
        ).splitlines()[0][:256]
        manifest = {
            "schema": 2,
            "origin": PLUGIN_REPO,
            "version": version[:64],
            "revision": revision,
            "artifact_sha256": artifact_hash,
            "abi": live_abi,
            "compiler": compiler_line,
        }
        store.install_built(built, manifest)

    if was_floating:
        session.deadline = Deadline(18)
        transition(store, store.read(), session, "floating")


def set_bars_visibility(store, state, session, action):
    policy_data = state["policy"]
    if (not policy_data or policy_data["session"] != session.record
            or state["quarantine"] or state["pending"]):
        raise Failure("window_policy_unverified")
    policy = WindowPolicy(store, session, state)
    if not running_policy_worker(policy) or not has_owner(session, state["owned"], session.plugin_handle()):
        raise Failure("window_policy_unverified")
    desired_hidden = (not policy.bars_hidden()) if action == "toggle" else (action == "hide")
    policy.mutate(f"""
local scope=_G.hakuspace_window_policy
if not scope or scope.epoch~='{policy.data['epoch']}' or not scope.toggle_bars then return 'missing scope' end
if scope.bars_hidden~={str(desired_hidden).lower()} then scope.toggle_bars() end
return 'done'
""")
    policy.verify_scope()


def delete_plugin(store, state, session):
    if state["policy"] or state["owned"] or state["pending"] or state["quarantine"]:
        recover(store, state, session)
    store.artifact.unlink(missing_ok=True)
    store.manifest.unlink(missing_ok=True)
    (store.directory / "window-geometry.json").unlink(missing_ok=True)
    if store.directory.is_dir():
        fsync_dir(store.directory)
    if store.checkout.is_symlink():
        store.checkout.unlink(missing_ok=True)
    elif store.checkout.is_dir():
        shutil.rmtree(store.checkout, ignore_errors=True)
    if store.checkout.parent.is_dir():
        for leftover in store.checkout.parent.glob("hyprbars.tmp.*"):
            if leftover.is_symlink():
                leftover.unlink(missing_ok=True)
            elif leftover.is_dir():
                shutil.rmtree(leftover, ignore_errors=True)
    runtime_dir = session.runtime / "hakuspace" / "hyprland-titlebars"
    try:
        if runtime_dir.is_dir() and not runtime_dir.is_symlink():
            runtime_dir.rmdir()
    except OSError:
        pass
    store.write(DEFAULT.copy())


def minimize_snapshot(store, session):
    state = store.read()
    data = state["policy"]
    if not data or data["session"] != session.record:
        result = window_snapshot(session, "inactive", session.signature)
    else:
        policy = WindowPolicy(store, session, state)
        live = (not state["quarantine"] and running_policy_worker(policy)
                and has_owner(session, state["owned"], session.plugin_handle()) and policy.scope_live()
                and (not data["parked"] or policy.parking_hidden()))
        result = window_snapshot(session, "active" if live else "recovering", data["epoch"], policy)
    if store.read() != state:
        raise Failure("window_policy_pending")
    return result


def minimize_action(args, store, state, session):
    data = state["policy"]
    if args.epoch == session.signature and args.command in {"activate", "close"} and not data:
        unmanaged_action(session, args.target, args.command)
        return
    if not token_valid(args.epoch) or not data or data["epoch"] != args.epoch or data["session"] != session.record:
        raise Failure("window_policy_generation_changed")
    policy = WindowPolicy(store, session, state)
    action = Minimize(policy)
    if args.command in {"minimize", "_minimize-button"}:
        store.verify_enable_allowed()
        if (state["quarantine"] or not running_policy_worker(policy) or not policy.scope_live()
                or not has_owner(session, state["owned"], session.plugin_handle())):
            raise Failure("window_policy_unverified")
        if args.command == "minimize":
            action.minimize(args.target)
        else:
            action.minimize_button(args.target)
    elif args.command == "close":
        action.close(args.target)
    else:
        action.restore(args.target, focus=args.command == "activate")


def observation(store, state, session, include_fallback=True):
    result = status_result(state, state["failure"] if include_fallback else None)
    manifest = None
    try:
        store.prepared_bytes()
        try:
            manifest = store.prepared_manifest()
        except Failure:
            manifest = None
        if isinstance(manifest, dict):
            result["version"] = manifest.get("version")
        result["installed"] = True
        expected_abi = manifest["abi"] if isinstance(manifest, dict) and isinstance(manifest.get("abi"), str) else None
        session.verify_abi(expected_abi)
        result["prepared"] = True
    except Failure as exc:
        if exc.reason == "abi_mismatch":
            result["installed"] = True
        elif store.artifact.is_file() or store.manifest.is_file():
            try:
                manifest = store.prepared_manifest()
                if isinstance(manifest, dict):
                    result["version"] = manifest.get("version")
            except Failure:
                pass
            result["installed"] = True
        result["reason"] = exc.reason
    try:
        lease = active_lease(state)
        handle = session.plugin_handle()
        if state["pending"] and lease["session"] == session.record:
            result["reason"] = "interrupted_transition"
        elif handle:
            if has_owner(session, state["owned"], handle):
                session.verify_config()
                if state["quarantine"]:
                    raise Failure("recover_required")
                if not state["policy"]:
                    raise Failure("window_policy_unavailable")
                verify_live_policy(WindowPolicy(store, session, state))
                if store.read() != state:
                    raise Failure("window_policy_pending")
                result["effective"] = "floating"
                result["barsHidden"] = WindowPolicy(store, session, state).bars_hidden()
            else:
                result["reason"] = "plugin_conflict"
        elif lease and lease["session"] == session.record and session.mapping_present(lease):
            result["reason"] = "plugin_unverified"
        else:
            if state["policy"] and state["policy"]["session"] == session.record:
                raise Failure("window_policy_unverified")
            result["effective"] = "tiling"
            if lease and lease["session"] != session.record:
                result["reason"] = "other_session_active" if same_process(lease["session"]) else "recover_required"
            elif state["owned"]:
                result["reason"] = "owned_plugin_missing"
            elif state["quarantine"]:
                result["reason"] = "recover_required"
    except (Failure, OSError, ValueError) as exc:
        result["reason"] = exc.reason if isinstance(exc, Failure) else "ipc_failure"
    return result


def observe_status(store, state, session, check=False):
    # Do not hold a shared lock across compositor IPC. A reader must not delay recovery.
    if store.transition_busy():
        return status_result(state, "transition_busy", busy=True)
    result = observation(store, state, session, include_fallback=not check)
    if check and result["reason"] is None:
        try:
            session.verify_config()
        except (Failure, OSError, ValueError) as exc:
            result["reason"] = exc.reason if isinstance(exc, Failure) else "ipc_failure"
    if store.transition_busy():
        return status_result(state, "transition_busy", busy=True)
    if store.read() != state:
        return status_result(state, "window_policy_pending")
    if store.rollback_state() is not None:
        result["prepared"] = False
        if not result["reason"] or result["reason"] in {"manifest_unavailable", "artifact_missing"}:
            result["reason"] = "installation_rollback_disabled"
    return result


def args_parse():
    parser = argparse.ArgumentParser(prog="hyprland_mode_ctl.sh", description="Manage the HakuSpace Hyprland titlebar lifecycle")
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("status", "check", "toggle", "recover", "reconcile", "list", "install", "update", "delete"):
        commands.add_parser(name)
    commands.add_parser("bars").add_argument("bars_action", choices=("show", "hide", "toggle"))
    for name in ("minimize", "restore", "activate", "close", "_minimize-button"):
        command = commands.add_parser(name)
        command.add_argument("epoch")
        command.add_argument("target")
    commands.add_parser("set").add_argument("mode", choices=sorted(MODES))
    prepare = commands.add_parser("prepare")
    prepare.add_argument("--artifact", required=True, type=Path)
    prepare.add_argument("--rearm", action="store_true")
    commands.add_parser("_rollback-installation").add_argument("backup", type=Path)
    return parser.parse_args()


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "_worker":
        try:
            run_policy_worker(Store(), sys.argv[2], int(sys.argv[3]))
        except (Failure, OSError, ValueError) as exc:
            print(f"Hyprland window worker: {exc}", file=sys.stderr)
            return 1
        return 0
    if sys.argv[1:] == ["_publish-titlebar-if-active"]:
        try:
            deadline = Deadline(3)
            theme_publication(Store(), Session(deadline))
        except Failure as exc:
            if exc.reason == "unsupported_session":
                return 0
            print(f"Hyprland titlebars: {exc}", file=sys.stderr)
            return 1
        except (ThemeProtocolError, OSError, ValueError, KeyError) as exc:
            print(f"Hyprland titlebars: {exc}", file=sys.stderr)
            return 1
        return 0
    args = args_parse()
    deadline = Deadline(180 if args.command in {"install", "update"} else 4 if args.command in {"reconcile", "list"} else 18)
    store = Store()
    try:
        if args.command in {"status", "check"}:
            state = store.read()
            try:
                session = Session(deadline)
            except (Failure, OSError, ValueError) as exc:
                reason = exc.reason if isinstance(exc, Failure) else "session_unavailable"
                result = status_result(state, reason)
            else:
                result = observe_status(store, state, session, check=args.command == "check")
            print(json.dumps(result))
            return int(args.command == "check" and bool(result["reason"] or state["quarantine"]))
        if args.command == "_rollback-installation":
            with store.lock(deadline) as lock_fd:
                run_installation_rollback(store, store.read(), args.backup, deadline, lock_fd)
            return 0
        session = Session(deadline)
        if args.command == "list":
            print(json.dumps(minimize_snapshot(store, session)))
            return 0
        with store.lock(deadline):
            state = store.read()
            if state["policy"] and state["policy"]["session"] == session.record:
                WindowPolicy(store, session, state).revoke()
            if args.command == "prepare":
                if args.rearm:
                    rearm_preparation(store, session, args.artifact)
                else:
                    store.verify_enable_allowed()
                    session.verify_abi()
                    store.prepare(args.artifact)
            elif args.command == "recover":
                recover(store, state, session)
            elif args.command == "reconcile":
                reconcile(store, state, session)
            elif args.command == "install":
                build_and_install_plugin(store, state, session, update=False)
            elif args.command == "update":
                build_and_install_plugin(store, state, session, update=True)
            elif args.command == "bars":
                set_bars_visibility(store, state, session, args.bars_action)
            elif args.command == "delete":
                delete_plugin(store, state, session)
            elif args.command in {"minimize", "restore", "activate", "close", "_minimize-button"}:
                minimize_action(args, store, state, session)
            else:
                transition(store, state, session, args.mode if args.command == "set" else "toggle")
    except (Failure, OSError, ValueError) as exc:
        reason = exc.reason if isinstance(exc, Failure) else "session_or_state_unavailable"
        if args.command == "reconcile" and reason == "unsupported_session":
            return 0
        print(json.dumps({"reason": reason, "detail": str(exc)}), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
