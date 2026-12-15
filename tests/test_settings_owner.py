"""Run the deployable Settings owner in a private Niri session."""

import fcntl
import hashlib
import json
import os
import secrets
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from test_settings_runtime import CONTROLS, HOVER, VOLUME, RuntimeFixture, tools_available


class QualificationFixture(RuntimeFixture):
    def __init__(self, *args, mode="source", **kwargs):
        super().__init__(*args, **kwargs)
        self.mode = mode
        self.authority = secrets.token_hex(16)
        self.client = secrets.token_hex(16)
        self.journal = self.home / self.controller.OWNER_JOURNAL

    def prepare(self):
        super().prepare()
        self.home.chmod(0o700)
        repo = self.area / "provider"
        core = repo / "src/core"
        relative = self.controller.CONTROLLER_RELATIVE
        self.source = core / relative
        self.source.parent.mkdir(parents=True)
        shutil.copy2(self.root / "src/core" / relative, self.source)
        for name in (".hakuspace-settings.json", self.controller.OWNER_RECEIPT):
            shutil.copy2(self.root / "src/core" / name, core / name)
        (core / ".hakuspace-core.json").write_text(json.dumps({"owner": "hakuspace", "version": 1, "paths": [relative]}))
        self.provider = core
        self.worker = self.source
        if self.mode != "source":
            shutil.copytree(self.root / "scripts", repo / "scripts")
            self.provider = self.area / "installed-bin"
            subprocess.run(["bash", str(repo / "scripts/core.sh"), "--mode", self.mode],
                           env=self.env | {"HAKU_DIR": str(repo), "HAKU_BIN_DIR": str(self.provider)},
                           check=True, capture_output=True, timeout=10)
            self.worker = (self.provider / self.source.name).resolve(strict=True)
        self.code = self.source.read_bytes()
        self.digest = hashlib.sha256(self.code).hexdigest()
        self.journal.mkdir(mode=0o700)
        shell = self.shell / "shell.qml"
        shell.write_text(shell.read_text().replace("SettingsMutationFixture { id: mutationIpc }", """
        Ipc.SettingsMutationOwner {
            id: mutationIpc
            qualification: true
            workerPath: Quickshell.env("HAKUSPACE_S23_WORKER")
            workerDigest: Quickshell.env("HAKUSPACE_S23_DIGEST")
        }
        """))
        self.env.update(HAKUSPACE_S23_WORKER=str(self.worker), HAKUSPACE_S23_DIGEST=self.digest)

    def activate(self):
        self.publish(self.defaults())
        self.start_shell()
        self.wait_state(lambda s: s["daemon"] == "ready" and s["compositorReady"], "qualification runtime")
        self.activate_owner()

    def activate_owner(self, *, geometry=False, chrome=False, visual=False):
        runtime = json.loads(self.call("state"))
        with self.controller.trusted_quickshell() as (_, executable):
            start = self.controller.process_identity(self.session.pid, executable).decode("ascii")
        marker = self.journal / "activation.json"
        data = {"runtime": str(self.runtime), "boot_id": Path("/proc/sys/kernel/random/boot_id").read_text().strip(),
                "authority_hash": self.controller.token_digest(self.authority), "session": runtime["instance"],
                "owner_pid": self.session.pid, "owner_start": start, "root": str(self.provider),
                "mode": self.mode, "sha256": self.digest}
        if geometry:
            data["geometry"] = True
        if chrome:
            data["chrome"] = True
        if visual:
            data["visual_effects"] = True
        marker.write_text(json.dumps(data))
        marker.chmod(0o600)

    def request(self, op, *, authority=None, sealed=True, **fields):
        request = {"version": 3, "request_id": secrets.token_hex(16), "op": op, "client": self.client,
                   "qualification": self.authority if authority is None else authority, **fields}
        command = ["/usr/bin/python3", "-I", "-S", "-B"]
        if not sealed:
            args = [str(self.source), "settings-protocol"]
            result = subprocess.run(command + args, env=self.env, input=json.dumps(request).encode(),
                                    capture_output=True, check=True, timeout=3)
            return json.loads(result.stdout)
        fd = os.memfd_create("owner-qualification-test", os.MFD_CLOEXEC | os.MFD_ALLOW_SEALING)
        try:
            assert os.write(fd, self.code) == len(self.code)
            fcntl.fcntl(fd, fcntl.F_ADD_SEALS, fcntl.F_SEAL_WRITE | fcntl.F_SEAL_GROW | fcntl.F_SEAL_SHRINK | fcntl.F_SEAL_SEAL)
            result = subprocess.run(command + [f"/proc/self/fd/{fd}", "settings-protocol"],
                                    env=self.env, input=json.dumps(request).encode(), pass_fds=(fd,),
                                    capture_output=True, check=True, timeout=3)
            return json.loads(result.stdout)
        finally:
            os.close(fd)


@unittest.skipUnless(tools_available(), "Quickshell, Labwc and Niri are needed for owner qualification")
class SettingsOwnerTests(unittest.TestCase):
    def fixture(self, mode="source"):
        area = self.enterContext(tempfile.TemporaryDirectory(prefix="hikai-owner-"))
        return self.enterContext(QualificationFixture(Path(area), mode=mode))

    def test_source_copy_and_symlink_owner_publish_only_after_authorization(self):
        cases = (("source", VOLUME, 37), ("copy", CONTROLS, False), ("symlink", HOVER, False))
        for mode, setting, target in cases:
            with self.subTest(mode=mode):
                fixture = self.fixture(mode)
                fixture.activate()
                before = fixture.revision()
                expected = fixture.defaults()
                expected["sound"][setting.rsplit(".", 1)[1]] = target
                preview = fixture.request("preview", setting=setting, target=target, channel="qualified_tty")
                self.assertEqual(preview["status"], "ok", preview)
                operation = preview["operation"]["operation"]
                self.assertEqual(fixture.request("commit", operation=operation)["status"], "confirmation_required")
                self.assertEqual(fixture.revision(), before)
                authorize = fixture.request("authorize", operation=operation,
                                            challenge=preview["preview"]["challenge"], decision="approve")
                self.assertEqual(authorize.get("operation", {}).get("phase"), "authorized", authorize)
                self.assertEqual(fixture.request("commit", operation=operation)["status"], "ok")

                def verified():
                    response = fixture.request("status", operation=operation)
                    return response if response.get("observation", {}).get("runtime") == "verified" else None

                status = fixture.wait_for(verified, "attested owner published and runtime verified")
                self.assertEqual(status["operation"]["outcome"], "persisted_verified")
                self.assertEqual(status["operation"]["result_revision"], fixture.revision())
                self.assertEqual(json.loads(fixture.preferences.read_text()), expected)
                inode = fixture.preferences.stat().st_ino
                fixture.request("commit", operation=operation)
                self.assertEqual(fixture.preferences.stat().st_ino, inode)

    def test_rejects_unsealed_worker_attestation_change_and_old_session(self):
        fixture = self.fixture("copy")
        fixture.activate()
        before = fixture.revision()
        fields = {"setting": VOLUME, "target": 100, "channel": "qualified_native"}
        expected = "qualification_disabled"
        self.assertEqual(fixture.request("preview", sealed=False, **fields)["status"], expected)
        self.assertEqual(fixture.request("preview", authority="0" * 32, **fields)["status"], expected)
        self.assertEqual(fixture.request("preview", **(fields | {"channel": "isolated_test"}))["status"], "invalid_channel")
        receipt = fixture.provider / fixture.controller.OWNER_RECEIPT
        original = receipt.read_bytes()
        receipt.unlink()
        self.assertEqual(fixture.request("preview", **fields)["status"], expected)
        receipt.write_bytes(original)
        preview = fixture.request("preview", **fields)
        self.assertEqual(preview["status"], "ok", preview)
        operation = preview["operation"]["operation"]
        self.assertEqual(fixture.request("authorize", operation=operation, decision="approve",
                                         challenge=preview["preview"]["challenge"])["status"], "ok")
        fixture.worker.write_bytes(fixture.code + b"\n# modified worker after authorization\n")
        self.assertEqual(fixture.request("commit", operation=operation)["status"], expected)
        fixture.worker.write_bytes(fixture.code)
        fixture.stop_shell()
        fixture.start_shell()
        self.assertEqual(fixture.request("commit", operation=operation)["status"], "session_changed")
        self.assertEqual(fixture.revision(), before)
