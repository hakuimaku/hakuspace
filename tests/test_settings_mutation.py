"""Qualify the experimental Settings v3 transaction in a disposable Hikai session."""

import hashlib
import json
import os
import secrets
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor

from test_settings_runtime import CONTROLS, HOVER, ROOT, VOLUME, RuntimeFixture, tools_available


class MutationFixture(RuntimeFixture):
    def __init__(self, *args, grant_delay=None, **kwargs):
        super().__init__(*args, **kwargs)
        self.permit = secrets.token_hex(16)
        self.client = secrets.token_hex(16)
        self.journal = self.home / self.controller.MUTATION_DIR
        if grant_delay is not None:
            self.env["HAKUSPACE_S22_GRANT_DELAY_MS"] = str(grant_delay)

    def prepare(self):
        super().prepare()
        self.journal.mkdir(mode=0o700)
        marker = self.journal / "activation.json"
        marker.write_text(json.dumps({"runtime": str(self.runtime), "permit_hash": self.controller.token_digest(self.permit),
                                      "boot_id": Path("/proc/sys/kernel/random/boot_id").read_text().strip()}))
        marker.chmod(0o600)
        self.set_worker((self.root / "src/core/hikai/hikai_settings_ctl.py").read_bytes())

    def set_worker(self, code):
        worker = self.journal / "controller.py"
        replacement = worker.with_suffix(".tmp")
        replacement.write_bytes(code)
        replacement.chmod(0o400)
        replacement.replace(worker)
        self.env["HAKUSPACE_S22_WORKER_DIGEST"] = hashlib.sha256(code).hexdigest()

    def start_ready(self, *, persisted=True):
        if persisted and not self.preferences.exists():
            self.publish(self.defaults())
        self.start_shell()
        self.wait_state(lambda s: s["daemon"] == "ready" and s["compositorReady"], "fixture compositor and worker")

    def request(self, op, *, client=None, **fields):
        request = {"version": 3, "request_id": secrets.token_hex(16), "op": op, "fixture": self.permit,
                   "client": client or self.client, **fields}
        return self.wire(json.dumps(request).encode())

    def wire(self, payload):
        result = subprocess.run([sys.executable, "-B", str(self.root / "src/core/hikai/hikai_settings_ctl.py"), "settings-protocol"],
                                input=payload, env=self.env, capture_output=True, check=True, timeout=3)
        return json.loads(result.stdout)

    def preview(self, setting, target, *, client=None):
        return self.request("preview", setting=setting, target=target, channel="isolated_test", client=client)

    def authorize(self, preview, *, decision="approve", **fields):
        evidence = {"operation": preview["operation"]["operation"], "challenge": preview["preview"]["challenge"], "decision": decision}
        return self.request("authorize", **(evidence | fields))

    def wait_operation(self, opid, *, outcome=None, runtime=None):
        def result():
            reply = self.request("status", operation=opid)
            row = reply.get("operation", {})
            evidence = reply.get("observation", {})
            return reply if row.get("phase") == "terminal" and (outcome is None or row.get("outcome") == outcome) and (
                runtime is None or evidence.get("runtime") == runtime) else None
        return self.wait_for(result, f"terminal operation {outcome} / {runtime}")

    def read_operation(self, opid):
        return json.loads((self.journal / (opid + ".json")).read_text())

    def write_operation(self, item):
        name = self.journal / (item["operation"] + ".json")
        name.write_text(json.dumps(item))
        name.chmod(0o600)

    def inject_worker_fault(self, fault):
        original = (self.root / "src/core/hikai/hikai_settings_ctl.py").read_text()
        if fault == "delay_before_lock":
            self.set_worker(original.replace("    locked_at = time.monotonic_ns()", "    time.sleep(0.35)\n    locked_at = time.monotonic_ns()").encode())
            return
        hook = {
            "after_publication": "\n    answer = _real_replace(*args, **kwargs)\n    os._exit(71)\n",
            "replace_error": "\n    original_rename = os.replace\n"
                "    def faulty_rename(source, target, **options):\n"
                "        if target == 'hikai-shell.json':\n            raise OSError('isolated rename failure')\n"
                "        return original_rename(source, target, **options)\n"
                "    os.replace = faulty_rename\n    return _real_replace(*args, **kwargs)\n",
        }[fault]
        modified = original.replace('\nif __name__ == "__main__":',
            '\n_real_replace = replace_file\ndef replace_file(*args, **kwargs):' + hook + '\nif __name__ == "__main__":')
        assert modified != original
        self.set_worker(modified.encode())


@unittest.skipUnless(tools_available(), "Quickshell, Labwc and Niri are needed for fixture mutations")
class MutationRuntimeTests(unittest.TestCase):
    def fixture(self, **kwargs):
        directory = tempfile.TemporaryDirectory(prefix="h22-")
        self.addCleanup(directory.cleanup)
        return self.enterContext(MutationFixture(Path(directory.name), **kwargs))

    def prepare_operation(self, fixture, setting=VOLUME, target=37):
        preview = fixture.preview(setting, target)
        self.assertEqual(preview["status"], "ok", preview)
        authorization = fixture.authorize(preview)
        self.assertEqual(authorization["operation"]["phase"], "authorized", authorization)
        return preview["operation"]["operation"]

    def test_single_field_mutations_noop_and_duplicate_commit(self):
        fixture = self.fixture()
        fixture.start_ready()
        expected = fixture.defaults()
        for setting, target in ((VOLUME, 0), (VOLUME, 100), (VOLUME, 37), (CONTROLS, False), (HOVER, False), (HOVER, True), (CONTROLS, True)):
            with self.subTest(setting=setting, target=target):
                key = setting.rsplit(".", 1)[1]
                opid = self.prepare_operation(fixture, setting, target)
                fixture.request("commit", operation=opid)
                status = fixture.wait_operation(opid, outcome="persisted_verified", runtime="verified")
                expected["sound"][key] = target
                self.assertEqual(json.loads(fixture.preferences.read_bytes()), expected)
                self.assertEqual(status["operation"]["result_revision"], fixture.revision())
                before = fixture.preferences.stat().st_ino
                replay = fixture.request("commit", operation=opid)
                self.assertEqual(replay["operation"]["outcome"], "persisted_verified")
                self.assertEqual(fixture.preferences.stat().st_ino, before)
        no_op = self.prepare_operation(fixture, VOLUME, 37)
        before = fixture.preferences.stat()
        revision = fixture.revision()
        fixture.request("commit", operation=no_op)
        fixture.wait_operation(no_op, outcome="authorized_noop", runtime="verified")
        self.assertEqual(fixture.revision(), revision)
        self.assertEqual((fixture.preferences.stat().st_ino, fixture.preferences.stat().st_mtime_ns), (before.st_ino, before.st_mtime_ns))

    def test_invalid_targets_forged_confirmation_cancel_and_session_change(self):
        fixture = self.fixture()
        fixture.start_ready()
        revision = fixture.revision()
        for setting, target, error in ((VOLUME, True, "invalid_target"), (VOLUME, -1, "invalid_target"),
                                       (VOLUME, 101, "invalid_target"), (VOLUME, 5.0, "invalid_target"),
                                       (HOVER, 0, "invalid_target"), ("shell.sound.enabled", False, "unsupported_setting"),
                                       ("shell.unknown", False, "unsupported_setting")):
            self.assertEqual(fixture.preview(setting, target)["status"], error)
        self.assertEqual(fixture.request("preview", setting=VOLUME, target=25, channel="isolated_test", extra=1)["status"], "invalid_request_fields")
        self.assertEqual(fixture.wire(b'{"version":3,"version":2}')["status"], "invalid_json")
        self.assertEqual(fixture.wire(b"x" * 2049)["status"], "request_too_large")
        preview = fixture.preview(VOLUME, 37)
        opid = preview["operation"]["operation"]
        self.assertEqual(fixture.request("commit", operation=opid)["status"], "confirmation_required")
        self.assertEqual(fixture.authorize(preview, decision="yes from model")["status"], "invalid_authorization")
        self.assertEqual(fixture.authorize(preview, challenge=secrets.token_hex(16))["status"], "confirmation_mismatch")
        self.assertEqual(fixture.authorize(preview, client=secrets.token_hex(16))["status"], "unknown_operation")
        self.assertEqual(fixture.authorize(preview, target=40)["status"], "invalid_request_fields")
        self.assertEqual(fixture.authorize(preview, decision="decline")["operation"]["outcome"], "cancelled")
        second = fixture.preview(VOLUME, 40)
        opid = second["operation"]["operation"]
        self.assertEqual(fixture.request("cancel", operation=opid)["operation"]["outcome"], "cancelled")
        old = fixture.preview(VOLUME, 31)
        current = fixture.preview(VOLUME, 32)
        self.assertEqual(fixture.authorize(old)["operation"]["reason"], "superseded_preview")
        self.assertEqual(fixture.authorize(current)["operation"]["phase"], "authorized")
        self.assertEqual(fixture.authorize(current)["status"], "approval_consumed")
        fixture.stop_shell()
        fixture.start_ready()
        after_restart = fixture.request("commit", operation=current["operation"]["operation"])
        self.assertEqual(after_restart["operation"]["reason"], "session_changed")
        self.assertEqual(fixture.revision(), revision)

    def test_guard_preserves_unrelated_draft_and_blocks_target_and_apply(self):
        fixture = self.fixture(grant_delay=350)
        fixture.start_ready()
        fixture.draft("hover", False)
        opid = self.prepare_operation(fixture)
        fixture.request("commit", operation=opid)
        fixture.wait_state(lambda s: s["guard"] == "volume" and s["awaitingGrant"], "guard held before publication")
        fixture.draft("volume", 42)
        fixture.draft("enabled", False)
        fixture.call("apply")
        fixture.call("discard")
        fixture.call("reset")
        fixture.wait_operation(opid, outcome="persisted_verified", runtime="verified")
        state = fixture.wait_state(lambda s: s["active"]["volume"] == 37 and not s["pending"], "merged settings")
        self.assertEqual(state["saved"]["hover"], True)
        self.assertEqual(state["active"]["hover"], False)
        self.assertTrue(state["active"]["enabled"])
        self.assertTrue(state["dirty"])

    def test_new_target_draft_and_stale_external_revision(self):
        fixture = self.fixture(grant_delay=400)
        fixture.start_ready()
        fixture.draft("volume", 56)
        self.assertEqual(fixture.preview(VOLUME, 37)["status"], "runtime_ineligible")
        fixture.call("discard")
        opid = self.prepare_operation(fixture)
        fixture.draft("volume", 56)
        self.assertEqual(fixture.request("commit", operation=opid)["operation"]["reason"], "runtime_ineligible")
        fixture.call("discard")
        opid = self.prepare_operation(fixture)
        fixture.request("commit", operation=opid)
        fixture.wait_state(lambda s: s["awaitingGrant"], "prepublication grant window")
        document = fixture.defaults()
        document["dock"]["showTrash"] = False
        revision = fixture.publish(document)
        fixture.wait_operation(opid, outcome="rejected")
        self.assertEqual(fixture.revision(), revision)
        self.assertEqual(json.loads(fixture.preferences.read_bytes()), document)

    def test_controller_write_invalidates_the_authorized_revision(self):
        fixture = self.fixture()
        fixture.start_ready()
        opid = self.prepare_operation(fixture)
        controller = fixture.root / "src/core/hikai/hikai_settings_ctl.py"
        with fixture.lock_preferences():
            fixture.call("reload")
            fixture.wait_state(lambda s: s["loading"], "pending owner reload")
            self.assertEqual(fixture.preview(VOLUME, 38)["status"], "preferences_unavailable")
        subprocess.run([sys.executable, "-B", str(controller), "write"],
                       env=fixture.env | {"HAKUSPACE_HIKAI_SETTINGS_JSON": '{"dock":{"showTrash":false}}'},
                       capture_output=True, check=True, timeout=2)
        revision = fixture.revision()
        fixture.wait_state(lambda s: s["revision"] == revision and not s["pending"], "owner write accepted")
        reply = fixture.request("commit", operation=opid)
        self.assertEqual(reply["operation"]["reason"], "stale_revision")
        self.assertEqual(fixture.revision(), revision)
        self.assertEqual(json.loads(fixture.preferences.read_bytes())["sound"]["volume"], 70)

    def test_guard_expiry_and_runtime_exit_protect_preferences(self):
        fixture = self.fixture(grant_delay=1800)
        fixture.start_ready()
        revision = fixture.revision()
        opid = self.prepare_operation(fixture)
        fixture.request("commit", operation=opid)
        fixture.wait_state(lambda s: s["awaitingGrant"], "delayed guard")
        self.assertEqual(fixture.wait_operation(opid, outcome="rejected")["operation"]["reason"], "guard_expired")
        fixture.wait_state(lambda s: not s["guard"] and s["canApply"], "expired guard released")
        self.assertEqual(fixture.revision(), revision)
        opid = self.prepare_operation(fixture)
        fixture.request("commit", operation=opid)
        fixture.wait_state(lambda s: s["awaitingGrant"], "publication not yet granted")
        fixture.session.kill()
        fixture.session.wait(timeout=3)
        fixture.session = None
        status = fixture.wait_operation(opid)
        self.assertIn(status["operation"]["outcome"], ("rejected", "publication_uncertain"))
        self.assertEqual(status["observation"]["runtime"], "unverified")
        self.assertEqual(fixture.revision(), revision)

    def test_crash_after_publication_recovery_and_superseding_writer(self):
        fixture = self.fixture()
        fixture.inject_worker_fault("after_publication")
        fixture.start_ready()
        opid = self.prepare_operation(fixture)
        fixture.request("commit", operation=opid)
        fixture.wait_state(lambda s: s["saved"]["volume"] == 37 and not s["guard"], "reload after worker died")
        self.assertEqual(fixture.read_operation(opid)["phase"], "publishing")
        result = fixture.wait_operation(opid, outcome="persisted_verified", runtime="verified")
        self.assertEqual(result["operation"]["reason"], "recovered_readback")
        self.assertEqual(fixture.read_operation(opid)["runtime_verification"]["status"], "verified")
        self.assertEqual(result["operation"]["result_revision"], fixture.revision())
        document = fixture.defaults()
        document["sound"]["volume"] = 45
        revision = fixture.publish(document)
        new = fixture.request("status", operation=opid)
        self.assertEqual(new["operation"]["outcome"], "persisted_verified")
        self.assertEqual(new["observation"]["current_revision"], revision)
        self.assertEqual(new["observation"]["reason"], "revision_superseded")
        self.assertEqual(fixture.request("rollback", operation=opid)["status"], "unsupported_operation")
        self.assertEqual(fixture.revision(), revision)

    def test_atomic_replace_error_retains_uncertainty(self):
        fixture = self.fixture()
        fixture.inject_worker_fault("replace_error")
        fixture.start_ready()
        revision = fixture.revision()
        opid = self.prepare_operation(fixture)
        fixture.request("commit", operation=opid)
        status = fixture.wait_operation(opid, outcome="publication_uncertain")
        self.assertEqual(status["observation"]["runtime"], "unverified")
        fixture.wait_state(lambda s: not s["guard"] and s["canApply"], "guard released after replace failure")
        self.assertEqual(fixture.revision(), revision)
        self.assertEqual(fixture.request("commit", operation=opid)["operation"]["outcome"], "publication_uncertain")

    def test_delayed_reload_reports_persistence_without_runtime_success(self):
        fixture = self.fixture()
        fixture.start_ready()
        fixture.call("reloadDelay", "4000")
        fixture.draft("hover", False)
        opid = self.prepare_operation(fixture)
        fixture.request("commit", operation=opid)
        first = fixture.wait_operation(opid, outcome="persisted_verified", runtime="unverified")
        self.assertIn(first["observation"]["reason"], ("store_busy", "revision_mismatch"))
        result_revision = first["operation"]["result_revision"]
        self.assertEqual(fixture.revision(), result_revision)
        before = fixture.preferences.stat()
        fixture.wait_state(lambda s: not s["guard"] and s["pending"], "deferred reload")
        state = json.loads(fixture.call("state"))
        self.assertEqual(state["saved"]["volume"], 70)
        self.assertFalse(state["active"]["hover"])
        fixture.call("reload")
        fixture.wait_operation(opid, outcome="persisted_verified", runtime="verified")
        state = fixture.wait_state(lambda s: s["revision"] == result_revision, "matching live revision")
        self.assertFalse(state["active"]["hover"])
        self.assertEqual(fixture.preferences.stat().st_ino, before.st_ino)
        self.assertEqual(fixture.preferences.stat().st_mtime_ns, before.st_mtime_ns)

    def test_concurrent_authorizations_and_request_replay(self):
        fixture = self.fixture(grant_delay=450)
        fixture.start_ready()
        first = self.prepare_operation(fixture)
        client_two = secrets.token_hex(16)
        preview = fixture.preview(CONTROLS, False, client=client_two)
        second = preview["operation"]["operation"]
        self.assertEqual(fixture.authorize(preview, client=client_two)["operation"]["phase"], "authorized")
        with ThreadPoolExecutor(max_workers=2) as pool:
            calls = (pool.submit(fixture.request, "commit", operation=first),
                     pool.submit(fixture.request, "commit", operation=first))
            replies = [future.result() for future in calls]
        self.assertTrue(all(reply["status"] == "ok" for reply in replies), replies)
        fixture.wait_state(lambda s: s["awaitingGrant"], "one guard for duplicate commits")
        # This writer cannot take the same owner lock while the guarded worker holds it.
        result = fixture.request("commit", operation=second, client=client_two)
        if result["status"] == "journal_busy":
            fixture.wait_operation(first, outcome="persisted_verified", runtime="verified")
            result = fixture.request("commit", operation=second, client=client_two)
        self.assertEqual(result["operation"]["outcome"], "rejected", result)
        fixture.wait_operation(first, outcome="persisted_verified", runtime="verified")
        sound = json.loads(fixture.preferences.read_bytes())["sound"]
        self.assertEqual(sound["volume"], 37)
        self.assertTrue(sound["controls"])

    def test_expired_preview_and_journal_capacity(self):
        fixture = self.fixture()
        fixture.start_ready()
        preview = fixture.preview(VOLUME, 37)
        opid = preview["operation"]["operation"]
        row = fixture.read_operation(opid)
        row["expires_ms"] = 1
        fixture.write_operation(row)
        self.assertEqual(fixture.authorize(preview)["operation"]["reason"], "preview_expired")
        row.update(phase="terminal", outcome="rejected", reason="preview_expired")
        for n in range(fixture.controller.JOURNAL_ENTRIES - 1):
            item = row | {"operation": secrets.token_hex(16)}
            fixture.write_operation(item)
        self.assertEqual(fixture.preview(VOLUME, 40)["status"], "journal_capacity")
        row["created_ms"] = fixture.controller.monotonic_ms() - fixture.controller.JOURNAL_RETENTION_MS - 1
        fixture.write_operation(row)
        self.assertEqual(fixture.preview(VOLUME, 40)["status"], "ok")

    def test_absent_migrated_disabled_and_daemon_failed(self):
        fixture = self.fixture()
        fixture.start_ready(persisted=False)
        self.assertEqual(fixture.preview(VOLUME, 37)["status"], "canonical_document_required")
        legacy = fixture.defaults()
        legacy["version"] = 15
        del legacy["chrome"]["agentOpenTrigger"]
        fixture.publish(legacy)
        self.assertEqual(fixture.preview(VOLUME, 37)["status"], "canonical_document_required")
        disabled = fixture.defaults()
        disabled["sound"]["enabled"] = False
        revision = fixture.publish(disabled)
        fixture.wait_state(lambda s: s["revision"] == revision and s["daemon"] == "stopped", "disabled dependency")
        self.assertEqual(fixture.preview(VOLUME, 37)["status"], "runtime_ineligible")
        fixture.stop_shell()
        daemon = fixture.shell / "services/sound/hikai_sound_daemon.py"
        daemon.write_text("raise SystemExit(1)\n")
        fixture.publish(fixture.defaults())
        fixture.start_shell()
        fixture.wait_state(lambda s: s["daemon"] == "failed", "failed sound worker")
        self.assertEqual(fixture.preview(VOLUME, 37)["status"], "runtime_ineligible")

    def test_lock_timeout_and_worker_kill_before_publication(self):
        fixture = self.fixture(grant_delay=600)
        fixture.start_ready()
        revision = fixture.revision()
        opid = self.prepare_operation(fixture)
        with fixture.lock_preferences():
            reply = fixture.request("commit", operation=opid)
            self.assertEqual(reply["operation"]["outcome"], "rejected")
        opid = self.prepare_operation(fixture)
        fixture.request("commit", operation=opid)
        state = fixture.wait_state(lambda s: s["awaitingGrant"], "prepublication worker paused")
        self.assertGreater(state["commitWorker"], 0)
        os.kill(state["commitWorker"], signal.SIGKILL)
        fixture.wait_operation(opid, outcome="publication_uncertain")
        fixture.wait_state(lambda s: not s["guard"] and s["canApply"], "worker death clears guard")
        self.assertEqual(fixture.revision(), revision)
        self.assertFalse(list(fixture.preferences.parent.glob(".hikai-shell-*")))

    def test_cancel_ungranted_guard(self):
        fixture = self.fixture(grant_delay=650)
        fixture.start_ready()
        revision = fixture.revision()
        opid = self.prepare_operation(fixture)
        fixture.request("commit", operation=opid)
        fixture.wait_state(lambda s: s["awaitingGrant"], "cancellable guard")
        self.assertEqual(fixture.request("cancel", operation=opid)["status"], "ok")
        fixture.wait_operation(opid, outcome="cancelled")
        fixture.wait_state(lambda s: not s["guard"] and s["canApply"], "cancelled guard released")
        self.assertEqual(fixture.revision(), revision)

    def test_worker_lock_timeout_and_worker_digest_enforcement(self):
        fixture = self.fixture()
        fixture.inject_worker_fault("delay_before_lock")
        fixture.start_ready()
        revision = fixture.revision()
        opid = self.prepare_operation(fixture)
        fixture.request("commit", operation=opid)
        fixture.wait_state(lambda s: s["guard"] == "volume", "worker admitted before lock")
        with fixture.lock_preferences():
            fixture.wait_for(lambda: fixture.read_operation(opid).get("reason") == "preferences_busy", "worker lock deadline")
        fixture.wait_state(lambda s: s["canApply"] and not s["guard"], "store recovered from lock timeout")
        self.assertEqual(fixture.wait_operation(opid)["operation"]["outcome"], "rejected")
        self.assertEqual(fixture.revision(), revision)
        fixture.set_worker(b"raise SystemExit(1)\n")
        opid = self.prepare_operation(fixture)
        fixture.request("commit", operation=opid)
        rejected = fixture.wait_operation(opid, outcome="rejected")
        self.assertEqual(rejected["operation"]["reason"], "dispatch_expired")
        fixture.wait_state(lambda s: s["canApply"] and not s["guard"], "tampered worker discarded")
        self.assertEqual(fixture.revision(), revision)


class DefaultExposureTests(unittest.TestCase):
    def test_production_wire_advertises_no_writes(self):
        with tempfile.TemporaryDirectory(prefix="h22-disabled-") as directory:
            env = {"HOME": directory, "LANG": "C.UTF-8"}
            command = [sys.executable, "-B", str(ROOT / "src/core/hikai/hikai_settings_ctl.py"), "settings-protocol"]
            for version in (1, 2, 3):
                request = {"version": version, "op": "capabilities", "request_id": "fixture"}
                raw = subprocess.run(command, env=env, input=json.dumps(request).encode(), capture_output=True, check=True, timeout=3).stdout
                self.assertIs(json.loads(raw)["write"], False)
            request = {"version": 3, "op": "preview", "request_id": "fixture", "fixture": "a" * 32, "client": "b" * 32,
                       "setting": VOLUME, "target": 37, "channel": "isolated_test"}
            raw = subprocess.run(command, env=env, input=json.dumps(request).encode(), capture_output=True, check=True, timeout=3).stdout
            self.assertEqual(json.loads(raw)["status"], "experiment_disabled")
            self.assertEqual(list(Path(directory).iterdir()), [])


if __name__ == "__main__":
    unittest.main()
