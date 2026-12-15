"""Exercise the extended Sound policy and the bounded owner on real isolated Niri."""

import json
import os
from pathlib import Path
import secrets
import signal
import subprocess
from tempfile import TemporaryDirectory
import unittest
from uuid import uuid4

from test_settings_owner import QualificationFixture
from test_settings_runtime import controller_module, ROOT, tools_available


SYSTEM = "shell.sound.system"
PANELS = "shell.sound.panels"
TARGETS = (SYSTEM, PANELS)


class ExtendedOwnerFixture(QualificationFixture):
    def __init__(self, *args, delay=None, **kwargs):
        super().__init__(*args, **kwargs)
        self.delay = delay

    def prepare(self):
        super().prepare()
        if self.delay is not None:
            shell = self.shell / "shell.qml"
            original = shell.read_text()
            needle = "            qualification: true\n"
            assert original.count(needle) == 1
            shell.write_text(original.replace(needle, needle + f"            fixtureGrantDelay: {self.delay}\n"))

    def preview(self, name, value, **fields):
        return self.request("preview", setting=name, target=value, channel="qualified_tty", **fields)

    def approve(self, preview, **fields):
        operation = preview["operation"]["operation"]
        return self.request("authorize", **({"operation": operation, "challenge": preview["preview"]["challenge"],
                                            "decision": "approve"} | fields))

    def authorized(self, name, value):
        preview = self.preview(name, value)
        approved = self.approve(preview)
        assert approved["operation"]["phase"] == "authorized", approved
        return preview["operation"]["operation"]

    def wait_terminal(self, operation, runtime=None):
        def terminal():
            result = self.request("status", operation=operation)
            if (result.get("operation", {}).get("phase") == "terminal"
                    and (runtime is None or result["observation"]["runtime"] == runtime)):
                return result
            return None

        return self.wait_for(terminal, "terminal result")


class ExtendedPolicyTests(unittest.TestCase):
    def test_owner_and_fixture_scopes_and_production_denial(self):
        controller = controller_module(ROOT)
        for name in TARGETS:
            self.assertEqual(controller.validate_mutation_target(name, False, qualified=True), name.rsplit(".", 1)[1])
            with self.assertRaisesRegex(controller.MutationError, "unsupported_setting"):
                controller.validate_mutation_target(name, False)
            for value in (0, 1, None, "true"):
                with self.assertRaisesRegex(controller.MutationError, "invalid_target"):
                    controller.validate_mutation_target(name, value, qualified=True)
        for name in ("shell.sound.enabled", "shell.dock.showTrash"):
            with self.assertRaisesRegex(controller.MutationError, "unsupported_setting"):
                controller.validate_mutation_target(name, True, qualified=True)
        with TemporaryDirectory() as home:
            for name in TARGETS:
                for credential, status in (("fixture", "experiment_disabled"), ("qualification", "qualification_disabled")):
                    request = {"version": 3, "op": "preview", "request_id": "s33a", "setting": name,
                               "target": False, "channel": "qualified_tty", credential: "a"*32, "client": "b"*32}
                    blob = subprocess.check_output([str(ROOT/"src/core/hikai/hikai_settings_ctl.py"), "settings-protocol"],
                                                   env={"HOME": home, "PATH": os.environ["PATH"]},
                                                   input=json.dumps(request).encode(), timeout=3)
                    self.assertEqual(json.loads(blob)["status"], status)
            self.assertFalse(list(Path(home).iterdir()))


@unittest.skipUnless(tools_available(), "isolated Niri, Labwc and Quickshell are required")
class ExtendedSoundTests(unittest.TestCase):
    def fixture(self, **options):
        area = self.enterContext(TemporaryDirectory(prefix="hikai-s33a-"))
        fixture = self.enterContext(ExtendedOwnerFixture(Path(area), **options))
        fixture.activate()
        return fixture

    def test_runtime_matrix_and_ipc_bounds(self):
        f = self.fixture()
        ids = f.controller.EXTENDED_RUNTIME_IDS
        request = ",".join(reversed(ids))
        self.assertEqual(len(request), 95)
        before = f.revision()
        result = f.query(tuple(reversed(ids)), version=5)
        self.assertEqual([row["id"] for row in result["settings"]], list(reversed(ids)))
        self.assertEqual(result["runtime"]["version"], 2)
        for row in result["settings"]:
            self.assertEqual(row["effective"]["status"], "verified")
        for name in TARGETS:
            self.assertEqual(f.query((name,), version=2)["settings"][0]["effective"]["status"], "unverified")
        for requested in (",".join((*ids, SYSTEM)), SYSTEM + "," + SYSTEM, SYSTEM + " ", "shell.sound.enabled"):
            command = ["/usr/bin/quickshell", "ipc", "--pid", str(f.session.pid), "call", "hikaiSettingsObservation",
                       "observeV2", uuid4().hex, requested]
            self.assertFalse(subprocess.check_output(command, env=f.env, timeout=3).strip())
        self.assertEqual(f.query((SYSTEM, SYSTEM), version=5)["status"], "invalid_setting_ids")
        self.assertEqual(f.query((*ids, "shell.sound.enabled"), version=5)["status"], "invalid_setting_ids")
        self.assertEqual(f.query(("shell.sound.enabled",), version=5)["status"], "unsupported_setting")
        self.assertEqual(f.revision(), before)

    def test_both_targets_guard_authorization_replay_and_unchanged_draft(self):
        f = self.fixture(delay=450)
        for name in TARGETS:
            key = name.rsplit(".", 1)[1]
            with self.subTest(setting=name):
                before = f.preferences.read_bytes()
                for invalid in (0, 1, "false", None):
                    self.assertEqual(f.preview(name, invalid)["status"], "invalid_target")
                f.draft(key, False)
                self.assertEqual(f.preview(name, False)["status"], "runtime_ineligible")
                self.assertEqual(f.query((name,), version=5)["settings"][0]["effective"]["reason"], "draft_active")
                f.call("discard")

                preview = f.preview(name, False)
                op = preview["operation"]["operation"]
                self.assertEqual(f.request("commit", operation=op)["status"], "confirmation_required")
                self.assertEqual(f.approve(preview, challenge="0"*32)["status"], "confirmation_mismatch")
                self.assertEqual(f.approve(preview, client=secrets.token_hex(16))["status"], "unknown_operation")
                self.assertEqual(f.approve(preview, decision="decline")["operation"]["outcome"], "cancelled")
                self.assertEqual(f.preferences.read_bytes(), before)

                f.draft("volume", 37)
                preview = f.preview(name, False)
                self.assertTrue(preview["preview"]["unrelated_draft"])
                self.assertEqual(f.approve(preview)["operation"]["phase"], "authorized")
                op = preview["operation"]["operation"]
                f.request("commit", operation=op)
                f.wait_state(lambda state: state["awaitingGrant"], "bounded guard")
                f.draft(key, False)
                f.call("apply")
                self.assertEqual(f.preferences.read_bytes(), before)
                result = f.wait_terminal(op, runtime="verified")
                self.assertEqual(result["operation"]["outcome"], "persisted_verified")
                self.assertEqual(f.wait_state(lambda st: st["revision"] == f.revision(), "accepted revision")["active"]["volume"], 37)
                expected = json.loads(before)
                expected["sound"][key] = False
                self.assertEqual(json.loads(f.preferences.read_bytes()), expected)
                inode = f.preferences.stat().st_ino
                f.request("commit", operation=op)
                self.assertEqual(f.preferences.stat().st_ino, inode)
                noop = f.authorized(name, False)
                f.request("commit", operation=noop)
                self.assertEqual(f.wait_terminal(noop)["operation"]["outcome"], "authorized_noop")
                self.assertEqual(f.preferences.stat().st_ino, inode)
                f.call("discard")

    def test_expiry_stale_disabled_conflict_and_lost_worker(self):
        f = self.fixture(delay=500)
        for name in TARGETS:
            with self.subTest(setting=name):
                key = name.rsplit(".", 1)[1]
                original = f.defaults()
                revision = f.publish(original)
                f.call("reload")
                f.wait_state(lambda state: state["revision"] == revision and not state["pending"]
                             and state["daemon"] == "ready", "clean baseline")

                preview = f.preview(name, False)
                op = preview["operation"]["operation"]
                record = f.journal / (op + ".json")
                expired = json.loads(record.read_text())
                expired["expires_ms"] = 0
                record.write_text(json.dumps(expired))
                self.assertEqual(f.request("status", operation=op)["operation"]["reason"], "preview_expired")
                self.assertEqual(f.revision(), revision)

                op = f.authorized(name, False)
                changed = f.defaults()
                changed["dock"]["showTrash"] = False
                replacement = f.publish(changed)
                f.call("reload")
                f.wait_state(lambda state: state["revision"] == replacement and not state["pending"], "competing revision")
                f.request("commit", operation=op)
                self.assertEqual(f.wait_terminal(op)["operation"]["reason"], "stale_revision")
                self.assertEqual(f.revision(), replacement)

                f.draft("volume", 43)
                changed["sound"]["volume"] = 44
                replacement = f.publish(changed)
                f.call("reload")
                f.wait_state(lambda state: bool(state["conflicts"]), "detected unrelated conflict")
                self.assertEqual(f.preview(name, False)["status"], "runtime_ineligible")
                self.assertEqual(f.query((name,), version=5)["settings"][0]["effective"]["reason"], "store_conflict")
                f.call("discard")

                op = f.authorized(name, False)
                f.request("commit", operation=op)
                worker = f.wait_state(lambda state: state["awaitingGrant"], "worker awaits grant")
                os.kill(worker["commitWorker"], signal.SIGKILL)
                self.assertEqual(f.wait_terminal(op)["operation"]["outcome"], "publication_uncertain")
                self.assertEqual(f.revision(), replacement)
                self.assertIs(json.loads(f.preferences.read_bytes())["sound"][key], True)
                f.wait_state(lambda state: not state["pending"] and not state["guard"], "released guard")

                changed["sound"]["enabled"] = False
                replacement = f.publish(changed)
                f.call("reload")
                f.wait_state(lambda state: state["revision"] == replacement and state["daemon"] == "stopped"
                             and not state["pending"], "disabled master")
                self.assertEqual(f.preview(name, False)["status"], "runtime_ineligible")
                self.assertEqual(f.query((name,), version=5)["settings"][0]["effective"]["reason"], "sound_disabled")
                self.assertEqual(f.revision(), replacement)

    def test_guard_expiry_and_daemon_or_session_loss(self):
        f = self.fixture(delay=1800)
        revision = f.revision()
        for name in TARGETS:
            op = f.authorized(name, False)
            f.request("commit", operation=op)
            f.wait_state(lambda state: state["awaitingGrant"], "delayed grant")
            status = f.wait_terminal(op)
            self.assertEqual(status["operation"]["reason"], "guard_expired")
            self.assertEqual(status["observation"]["runtime"], "unverified")
            self.assertEqual(f.revision(), revision)
            f.wait_state(lambda state: not state["pending"] and not state["guard"], "released expired guard")
        pending = {name: f.authorized(name, False) for name in TARGETS}
        daemon_script = f.shell / "services/sound/hikai_sound_daemon.py"
        daemon_script.write_text("raise SystemExit(1)\n")
        children = Path(f"/proc/{f.session.pid}/task/{f.session.pid}/children")
        # Quickshell owns the SoundEffects worker. Scope the fault to this fixture PID.
        daemon = [int(pid) for pid in children.read_text().split()
                  if os.fsencode(daemon_script) in Path(f"/proc/{pid}/cmdline").read_bytes().split(b"\0")]
        self.assertEqual(len(daemon), 1)
        os.kill(daemon[0], signal.SIGKILL)
        f.wait_state(lambda state: state["daemon"] == "failed", "failed sound worker")
        for name in TARGETS:
            self.assertEqual(f.query((name,), version=5)["settings"][0]["effective"]["reason"], "sound_backend_unavailable")
            self.assertEqual(f.preview(name, False)["status"], "runtime_ineligible")

        f.stop_shell()
        for name in TARGETS:
            self.assertEqual(f.request("commit", operation=pending[name])["status"], "session_changed")
            self.assertEqual(f.query((name,), version=5)["settings"][0]["effective"]["status"], "unverified")
        self.assertEqual(f.revision(), revision)

    def test_cooperating_writer_wins_unchanged_target(self):
        f = self.fixture()
        controller = f.root / "src/core/hikai/hikai_settings_ctl.py"
        for name in TARGETS:
            with self.subTest(setting=name):
                requested = f.defaults()
                revision = f.publish(requested)
                f.call("reload")
                f.wait_state(lambda state: state["revision"] == revision and not state["pending"], "writer baseline")
                op = f.authorized(name, False)
                with f.lock_preferences():
                    env = f.env | {"HAKUSPACE_HIKAI_SETTINGS_JSON": '{"dock":{"showTrash":false}}'}
                    writer = subprocess.Popen([str(controller), "write"], env=env, stdout=subprocess.PIPE)
                    try:
                        self.assertIsNone(writer.poll())
                        denied = f.request("commit", operation=op)
                        self.assertEqual(denied["operation"]["outcome"], "rejected")
                        self.assertEqual(f.revision(), revision)
                    except BaseException:
                        writer.kill()
                        writer.communicate()
                        raise
                with writer:
                    output, _ = writer.communicate(timeout=4)
                    self.assertEqual(writer.returncode, 0, output)
                requested["dock"]["showTrash"] = False
                self.assertEqual(json.loads(f.preferences.read_bytes()), requested)
