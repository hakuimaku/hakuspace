"""Run the real Settings store, sound consumer and IPC in a private Wayland session."""

import copy
import fcntl
import hashlib
import importlib.util
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from contextlib import contextmanager
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
VOLUME, CONTROLS, HOVER = ("shell.sound.volume", "shell.sound.controls", "shell.sound.hover")
PILOT = (VOLUME, CONTROLS, HOVER)
SYSTEM_QS = "/usr/bin/quickshell"


def tools_available():
    return all(shutil.which(command, path="/usr/bin:/bin") for command in ("quickshell", "labwc", "niri"))


def controller_module(root):
    spec = importlib.util.spec_from_file_location("hikai_runtime_test_controller", root / "src/core/hikai/hikai_settings_ctl.py")
    controller = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(controller)
    return controller


class RuntimeFixture:
    def __init__(self, area, *, root=ROOT, home=None):
        self.area = area
        self.home = home or area / "home"
        self.root = root
        self.controller = controller_module(root)
        self.preferences = self.home / "hakucfg/hikai/hikai-shell.json"
        self.state = self.home / ".local/state/hakuspace/state/[shell].backend"
        self.runtime = area / "runtime"
        self.shell = self.home / ".config/quickshell/hakuspace"
        self.processes = []
        self.session = None
        self.env = {"PATH": "/usr/bin:/bin", "HOME": str(self.home), "LANG": "C.UTF-8",
                    "XDG_RUNTIME_DIR": str(self.runtime), "XDG_CONFIG_HOME": str(self.home / ".config"),
                    "XDG_STATE_HOME": str(self.home / ".local/state"), "XDG_CACHE_HOME": str(self.home / ".cache"),
                    "XDG_DATA_HOME": str(self.home / ".local/share"), "LIBGL_ALWAYS_SOFTWARE": "1",
                    "QT_QUICK_BACKEND": "software", "PYTHONDONTWRITEBYTECODE": "1",
                    "PULSE_SERVER": "unix:" + str(self.runtime / "unused-pulse"), "PIPEWIRE_REMOTE": "isolated-none",
                    "DBUS_SYSTEM_BUS_ADDRESS": "unix:path=" + str(self.runtime / "unused-system-bus")}

    def __enter__(self):
        try:
            self.prepare()
            self.start_compositor()
            return self
        except BaseException:
            self.__exit__()
            raise

    def __exit__(self, *_):
        for process in reversed(self.processes):
            self.stop_process(process)

    def prepare(self):
        self.runtime.mkdir(parents=True, mode=0o700)
        self.state.parent.mkdir(parents=True)
        self.state.write_text("hikai\n")
        source = self.root / "src/home/.config/quickshell/hakuspace"
        for folder in ("services", "config", "components", "ipc", "assets/sounds"):
            shutil.copytree(source / folder, self.shell / folder)
        shutil.copy2(self.root / "tests/settings_runtime_fixture.qml", self.shell / "shell.qml")
        shutil.copy2(self.root / "tests/SettingsMutationFixture.qml", self.shell / "SettingsMutationFixture.qml")
        bin_dir = self.home / ".local/bin"
        bin_dir.mkdir()
        (bin_dir / "hikai_settings_ctl.py").symlink_to(self.root / "src/core/hikai/hikai_settings_ctl.py")

    def start_process(self, name, args, env):
        with (self.area / f"{name}.log").open("wb") as output:
            process = subprocess.Popen(args, env=env, cwd=self.area, stdin=subprocess.DEVNULL,
                                       stdout=output, stderr=subprocess.STDOUT, start_new_session=True)
        self.processes.append(process)
        return process

    def stop_process(self, process):
        if process.poll() is None:
            os.killpg(process.pid, signal.SIGTERM)
            try:
                process.wait(timeout=2)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait(timeout=2)

    def start_compositor(self):
        labwc = self.area / "labwc"
        labwc.mkdir()
        (labwc / "rc.xml").write_text("<labwc_config/>\n")
        env = self.env | {"WLR_BACKENDS": "headless", "WLR_HEADLESS_OUTPUTS": "1", "WLR_RENDERER": "pixman",
                          "WLR_LIBINPUT_NO_DEVICES": "1"}
        self.start_process("labwc", ["labwc", "-C", str(labwc)], env)
        display = self.wait_for(lambda: next(iter(self.runtime.glob("wayland-*[0-9]")), None), "Labwc display")
        self.labwc_display = display.name
        config = self.area / "niri.kdl"
        config.write_text("environment { }\n")
        self.start_process("niri", ["niri", "-c", str(config)], self.env | {"WAYLAND_DISPLAY": display.name})
        socket = self.wait_for(lambda: next(iter(self.runtime.glob("niri.*.sock")), None), "Niri socket")
        display_name = re.fullmatch(r"niri\.(wayland-[0-9]+)\.[0-9]+\.sock", socket.name)[1]
        self.env.update(WAYLAND_DISPLAY=display_name, NIRI_SOCKET=str(socket), QT_QPA_PLATFORM="wayland")

    def start_shell(self, *, environment=None, secondary=False):
        env = self.env | (environment or {})
        process = self.start_process(f"quickshell-{len(self.processes)}", [SYSTEM_QS, "-c", "hakuspace"], env)
        if not secondary:
            self.session = process
            self.wait_state(lambda x: x["ready"] and not x["loading"] and not x["pending"], "Settings initial read")
        return process

    def stop_shell(self):
        if self.session:
            self.stop_process(self.session)
            self.session = None

    def call(self, action, *args):
        if self.session is None:
            raise RuntimeError("No fixture shell")
        return subprocess.run([SYSTEM_QS, "ipc", "--pid", str(self.session.pid), "call", "settingsFixture", action, *args],
                              env=self.env, capture_output=True, text=True, check=True, timeout=2).stdout

    def wait_for(self, condition, label, timeout=5):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            try:
                result = condition()
                if result:
                    return result
            except (subprocess.CalledProcessError, ValueError):
                pass
            time.sleep(0.025)
        logs = {p.name: p.read_text(errors="replace")[-1700:] for p in self.area.glob("*.log")}
        raise AssertionError(f"Timed out waiting for {label}. Fixture output: {logs}")

    def wait_state(self, predicate, label):
        def check():
            state = json.loads(self.call("state"))
            return state if predicate(state) else None
        return self.wait_for(check, label)

    def defaults(self):
        return copy.deepcopy(self.controller.DEFAULTS)

    def publish(self, document):
        self.preferences.parent.mkdir(parents=True, exist_ok=True)
        encoded = document if isinstance(document, bytes) else json.dumps(document).encode()
        staging = self.preferences.with_name("replacement.json")
        staging.write_bytes(encoded)
        staging.replace(self.preferences)
        return self.revision()

    def revision(self):
        return "sha256:" + hashlib.sha256(self.preferences.read_bytes()).hexdigest()

    def draft(self, key, value):
        self.call("draft", key, json.dumps(value))

    def query(self, ids=PILOT, version=2):
        return self.read_protocol({"version": version, "op": "get", "ids": list(ids)})

    def read_protocol(self, request):
        request = {"request_id": "fixture", **request}
        command = [sys.executable, "-B", str(self.root / "src/core/hikai/hikai_settings_ctl.py"), "settings-protocol"]
        result = subprocess.run(command, input=json.dumps(request).encode(), env=self.env, capture_output=True, check=True, timeout=3)
        return json.loads(result.stdout)

    @contextmanager
    def lock_preferences(self):
        parent = os.open(self.preferences.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            fcntl.flock(parent, fcntl.LOCK_EX)
            yield
        finally:
            os.close(parent)


@unittest.skipUnless(tools_available(), "Quickshell, Labwc and Niri are needed for the isolated runtime fixtures")
class HikaiRuntimeTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="hikai-s21-")
        self.addCleanup(directory.cleanup)
        self.fixture = self.enterContext(RuntimeFixture(Path(directory.name)))

    def assert_effective(self, expected, **kwargs):
        response = self.fixture.query(**kwargs)
        self.assertEqual(response["status"], "ok", response)
        self.assertEqual([row["effective"]["status"] for row in response["settings"]], expected, response)
        return response

    def test_revision_and_draft_merge(self):
        fixture = self.fixture
        document = fixture.defaults()
        fixture.publish(document)
        fixture.start_shell()
        fixture.wait_state(lambda s: s["daemon"] == "ready" and s["compositorReady"], "audio worker and compositor")
        initial = self.assert_effective(["verified"] * 3)
        self.assertEqual(initial["runtime"]["revision"], fixture.revision())
        self.assertEqual([row["effective"]["value"] for row in initial["settings"]], [70, True, True])
        fixture.draft("hover", False)
        document["sound"]["volume"] = 42
        revision = fixture.publish(document)
        fixture.wait_state(lambda s: s["revision"] == revision and not s["pending"], "external volume rebase")
        update = self.assert_effective(["verified", "verified", "unverified"])
        self.assertEqual(update["settings"][0]["observed"]["value"], 42)
        self.assertEqual(update["settings"][2]["observed"], {"value": False, "draft": True, "conflict": False})
        fixture.draft("volume", 23)
        document["sound"]["volume"] = 62
        revision = fixture.publish(document)
        state = fixture.wait_state(lambda s: s["revision"] == revision and not s["pending"], "target conflict")
        self.assertFalse(state["canApply"])
        self.assertEqual(state["active"]["volume"], 23)
        self.assertFalse(state["active"]["hover"])
        self.assertEqual(state["conflicts"], {"sound.volume": True})
        self.assert_effective(["conflict"] * 3)
        fixture.call("apply")
        self.assertEqual(fixture.revision(), revision)
        fixture.draft("volume", 62)
        fixture.call("apply")
        fixture.wait_state(lambda s: not s["dirty"] and not s["pending"] and s["saved"]["hover"] is False, "explicit UI apply")
        self.assert_effective(["verified"] * 3)
        fixture.call("reset")
        self.assertTrue(json.loads(fixture.call("state"))["dirty"])
        fixture.call("discard")
        self.assertFalse(json.loads(fixture.call("state"))["dirty"])
        self.assertEqual(json.loads(fixture.call("state"))["active"]["volume"], 62)

    def test_unrelated_revision_reload_and_restart(self):
        fixture = self.fixture
        document = fixture.defaults()
        fixture.publish(document)
        fixture.start_shell()
        fixture.wait_state(lambda s: s["daemon"] == "ready" and s["compositorReady"], "audio worker and compositor")
        first = self.assert_effective(["verified"] * 3)
        fixture.call("watch", "false")
        document["dock"]["showTrash"] = False
        revision = fixture.publish(document)
        stale = self.assert_effective(["unverified"] * 3)
        self.assertEqual(stale["runtime"]["correlation"], "revision_mismatch")
        fixture.call("reload")
        fixture.wait_state(lambda s: s["revision"] == revision and not s["pending"], "revision refresh")
        self.assert_effective(["verified"] * 3)
        fixture.stop_shell()
        self.assertEqual(self.assert_effective(["unverified"] * 3)["runtime"]["reason"], "runtime_absent")
        fixture.start_shell()
        fixture.wait_state(lambda s: s["daemon"] == "ready" and s["compositorReady"], "audio worker and compositor")
        second = self.assert_effective(["verified"] * 3)
        self.assertNotEqual(first["runtime"]["instance"], second["runtime"]["instance"])
        extra = fixture.start_shell(secondary=True)
        fixture.wait_for(lambda: "Configuration Loaded" in (fixture.area / f"quickshell-{len(fixture.processes)-1}.log").read_text(), "second shell")
        self.assertEqual(self.assert_effective(["unverified"] * 3)["runtime"]["reason"], "ambiguous_runtime")
        fixture.stop_process(extra)

    def test_missing_migration_and_classic(self):
        fixture = self.fixture
        fixture.start_shell()
        fixture.wait_state(lambda s: s["daemon"] == "ready" and s["compositorReady"], "audio worker and compositor")
        missing = self.assert_effective(["unverified"] * 3)
        self.assertEqual(missing["document_source"], "default_derived")
        self.assertFalse(fixture.preferences.exists())
        legacy = fixture.defaults()
        legacy["version"] = 15
        del legacy["chrome"]["agentOpenTrigger"]
        revision = fixture.publish(legacy)
        fixture.wait_state(lambda s: s["revision"] == revision and not s["pending"], "migration snapshot")
        migrated = self.assert_effective(["verified"] * 3)
        self.assertEqual(migrated["runtime"]["source"], "migrated_in_memory")
        self.assertEqual(fixture.revision(), revision)
        legacy["sound"]["enabled"] = False
        revision = fixture.publish(legacy)
        fixture.wait_state(lambda s: s["revision"] == revision and s["daemon"] == "stopped" and not s["pending"], "disabled sound")
        self.assert_effective(["inactive"] * 3)
        fixture.state.write_text("classic\n")
        classic = fixture.wait_for(lambda: (x if (x := fixture.query())["runtime"].get("shell") == "classic" else None), "Classic backend")
        self.assertTrue(all(row["effective"]["reason"] == "classic_shell" for row in classic["settings"]))
        self.assertEqual(fixture.revision(), revision)

    def test_backend_failure_override_and_invalid_snapshot(self):
        fixture = self.fixture
        document = fixture.defaults()
        fixture.publish(document)
        daemon = fixture.shell / "services/sound/hikai_sound_daemon.py"
        daemon.write_text("raise SystemExit(1)\n")
        fixture.start_shell()
        fixture.wait_state(lambda s: s["daemon"] == "failed", "daemon stopped after failure")
        self.assert_effective(["unavailable"] * 3)
        fixture.draft("controls", False)
        fixture.publish(b"{broken")
        state = fixture.wait_state(lambda s: s["invalid"] and not s["pending"], "invalid replacement")
        self.assertTrue(state["dirty"])
        self.assertFalse(state["active"]["controls"])
        self.assertFalse(state["canApply"])
        self.assertEqual(fixture.query()["status"], "preferences_invalid")
        fixture.publish(document)
        fixture.stop_shell()
        other = fixture.area / "override.json"
        other.write_text(json.dumps(document))
        fixture.start_shell(environment={"HAKUSPACE_HIKAI_SETTINGS_FILE": str(other)})
        self.assertEqual(self.assert_effective(["unverified"] * 3)["runtime"]["reason"], "preference_override")

    def test_unsupported_compositor(self):
        fixture = self.fixture
        fixture.publish(fixture.defaults())
        fixture.env["WAYLAND_DISPLAY"] = fixture.labwc_display
        fixture.env.pop("NIRI_SOCKET")
        fixture.start_shell()
        response = self.assert_effective(["unavailable"] * 3)
        self.assertTrue(all(row["effective"]["reason"] == "unsupported_compositor" for row in response["settings"]))

    def test_pending_io_and_stale_ui_save(self):
        fixture = self.fixture
        document = fixture.defaults()
        fixture.publish(document)
        fixture.start_shell()
        fixture.draft("volume", 37)
        with fixture.lock_preferences():
            fixture.call("reload")
            fixture.wait_state(lambda s: s["loading"], "pending store read")
            self.assertEqual(fixture.query()["status"], "preferences_busy")
        fixture.wait_state(lambda s: not s["loading"], "contended read completion")
        fixture.call("reload")
        fixture.wait_state(lambda s: s["canApply"], "store recovery")
        with fixture.lock_preferences():
            fixture.call("apply")
            fixture.wait_state(lambda s: s["saving"], "pending store save")
            fixture.draft("hover", False)
            document["sound"]["volume"] = 32
            revision = fixture.publish(document)
        state = fixture.wait_state(lambda s: s["revision"] == revision and not s["pending"], "stale save recovery")
        self.assertEqual(state["active"]["volume"], 37)
        self.assertFalse(state["active"]["hover"])
        self.assertEqual(state["conflicts"], {"sound.volume": True})
        self.assertEqual(fixture.revision(), revision)


class RuntimeTransportTests(unittest.TestCase):
    def test_ipc_timeout_oversized_and_malformed(self):
        controller = controller_module(ROOT)
        fd = os.open(sys.executable, os.O_PATH | os.O_CLOEXEC)
        try:
            for code, error in (("import time; time.sleep(10)", "runtime_timeout"),
                                ("print('x' * 5000)", "runtime_output_too_large"),
                                ("print('bad')", "invalid_runtime_response")):
                with self.subTest(error=error), self.assertRaisesRegex(controller.RuntimeObservationError, error):
                    controller.quickshell_command(fd, ["-c", code], {}, time.monotonic() + 0.2, [0], 4096)
        finally:
            os.close(fd)

    def test_invalid_session_and_stale_sample(self):
        controller = controller_module(ROOT)
        session = ("instance1", "shellid1", 123)
        now = time.time_ns() // 1_000_000
        sample = dict.fromkeys(controller.RUNTIME_STORE_FLAGS, False) | {
            "version": 1, "provider": controller.RUNTIME_PROVIDER, "nonce": "nonce", "pid": session[2],
            "instance": session[0], "shell_id": session[1], "sampled_ms": now - 3000, "shell": "hikai",
            "compositor": "niri", "revision": None, "source": "default_derived", "canonical": True,
            "sound": {"master": True, "enabled": True, "available": True, "master_draft": False,
                      "daemon": "ready", "mute": "unknown"},
            "settings": [{"id": VOLUME, "value": 42, "draft": False, "conflict": False}],
        }
        with self.assertRaisesRegex(controller.RuntimeObservationError, "stale_runtime_sample"):
            controller.validate_runtime_sample(sample, session, "nonce", (VOLUME,), now - 4000)
        with self.assertRaisesRegex(controller.RuntimeObservationError, "invalid_runtime_response"):
            controller.validate_runtime_sample(sample, session, "different", (VOLUME,), now - 4000)


if __name__ == "__main__":
    unittest.main()
