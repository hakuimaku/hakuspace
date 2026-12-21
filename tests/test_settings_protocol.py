"""Fixture checks for the authoritative, read-only Hikai Settings endpoint."""

import copy
import fcntl
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
CONTROLLER = ROOT / "src/core/hikai/hikai_settings_ctl.py"
SPEC = importlib.util.spec_from_file_location("settings_protocol", CONTROLLER)
settings = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(settings)

PILOT = {
    "shell.sound.enabled": (True, "boolean"), "shell.sound.volume": (70, "integer"),
    "shell.sound.system": (True, "boolean"), "shell.sound.panels": (True, "boolean"),
    "shell.sound.controls": (True, "boolean"), "shell.sound.hover": (True, "boolean"),
    "shell.chrome.barVisibilityMode": ("always", "enum"),
    "shell.chrome.navigationOpenTrigger": ("hover", "enum"),
    "shell.dock.showTrash": (True, "boolean"), "shell.dock.showDevices": (True, "boolean"),
}


class SettingsProtocolTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.home = Path(work.name)
        self.path = self.home / "hakucfg/hikai/hikai-shell.json"
        env = patch.dict(os.environ, {"HOME": work.name})
        env.start()
        self.addCleanup(env.stop)

    def request(self, op, ids=None, **fields):
        payload = {"version": 1, "op": op, "request_id": "fixture", **fields}
        if ids is not None:
            payload["ids"] = ids
        return settings.settings_response(json.dumps(payload).encode())

    def put(self, values):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.path.write_text(json.dumps(values), encoding="utf-8")
        return self.path.read_bytes()

    def test_schema_backend_and_ui_parity(self):
        response = self.request("describe", list(PILOT))
        catalog = ROOT / "src/home/.config/quickshell/hakuspace/config/SettingsCatalog.js"
        defaults = catalog.with_name("Defaults.js").read_text()
        self.assertRegex(defaults, rf'(?m)^var shellSchemaVersion = {response["preference_schema"]}$')
        self.assertEqual(response["preference_schema"], 20)
        self.assertEqual(response["provider"], "hakuspace.hikai.shell")
        self.assertEqual(response["request_id"], "fixture")
        self.assertEqual(set(self.request("capabilities")["ids"]), set(PILOT))
        self.assertFalse(self.request("capabilities")["write"])
        rows = {}
        for line in catalog.read_text().splitlines():
            if match := re.match(r'^\s*(\{"id": "shell\..*\}),?$', line):
                item = json.loads(match[1])
                rows[item["id"]] = item
        for row in response["settings"]:
            setting_id = row["id"]
            with self.subTest(id=setting_id):
                default, kind = PILOT[setting_id]
                section, key = setting_id.split(".")[1:]
                self.assertEqual(row["storage_key"], f"{section}.{key}")
                self.assertIs(type(row["default"]), type(default))
                self.assertEqual((row["default"], row["type"]), (default, kind))
                self.assertEqual(row["access"], {"read": True, "write": False, "verify_runtime": False})
                ui = rows[setting_id]
                self.assertEqual(ui["defaultValue"], default)
                self.assertEqual(row["ui_step"], ui.get("step"))
                self.assertEqual(row["dependencies"],
                                 [{"id": d["id"], "equals": d["equals"], "ui": d["behavior"]}
                                  for d in ui.get("dependsOn", [])])
                if kind == "integer":
                    good, bad = range(101), [-1, 101, True, False, 0.0, 100.0, "5", None]
                    self.assertEqual(row["constraints"], {"minimum": 0, "maximum": 100, "step": None})
                elif kind == "enum":
                    good, bad = [x["value"] for x in ui["options"]], ["", "invalid", True, 1, None]
                    self.assertEqual(row["constraints"]["values"], good)
                else:
                    good, bad = [True, False], [1, 0, "true", "false", [], None]
                for value in good:
                    self.assertEqual(settings.validate({section: {key: value}}, partial=True)[section][key], value)
                for value in bad:
                    with self.assertRaises(ValueError):
                        settings.validate({section: {key: value}}, partial=True)

    def test_default_persisted_revision_and_unverified_effective(self):
        ids = list(PILOT)
        returned = self.request("get", ids)
        self.assertEqual(returned["document_source"], "default_derived")
        self.assertIsNone(returned["revision"])
        self.assertFalse(self.path.parent.exists())
        for row in returned["settings"]:
            self.assertEqual(row["preference"], {"source": "default_derived", "value": PILOT[row["id"]][0]})
            self.assertEqual(set(row["effective"]), {"status", "reason"})
            self.assertEqual(row["effective"]["status"], "unverified")
        values = copy.deepcopy(settings.DEFAULTS)
        values["sound"].update(enabled=False, volume=37)
        first = self.put(values)
        original_stat = self.path.stat()
        before = self.request("get", ids)
        volume = next(row for row in before["settings"] if row["id"] == "shell.sound.volume")
        self.assertEqual(volume["preference"], {"source": "persisted", "value": 37, "persisted": 37})
        self.assertEqual(volume["dependency"]["status"], "inactive")
        self.assertEqual(volume["effective"]["status"], "unverified")
        self.assertEqual(before["revision"], "sha256:" + hashlib.sha256(first).hexdigest())
        self.assertEqual(self.path.read_bytes(), first)
        self.assertEqual((self.path.stat().st_mtime_ns, self.path.stat().st_ino),
                         (original_stat.st_mtime_ns, original_stat.st_ino))
        values["idle"]["enabled"] = False
        self.put(values)
        self.assertNotEqual(self.request("get", ids)["revision"], before["revision"])

    def test_migration_remains_in_memory(self):
        values = copy.deepcopy(settings.DEFAULTS)
        values["version"] = 12
        values.pop("sound")
        del values["chrome"]["navigationOpenTrigger"]
        original = self.put(values)
        got = self.request("get", ["shell.sound.volume", "shell.chrome.navigationOpenTrigger", "shell.dock.showTrash"])
        self.assertEqual(got["document_source"], "migrated_in_memory")
        self.assertEqual([x["preference"]["source"] for x in got["settings"]],
                         ["migrated_in_memory", "migrated_in_memory", "persisted"])
        self.assertEqual([x["preference"]["value"] for x in got["settings"]], [70, "hover", True])
        self.assertEqual(self.path.read_bytes(), original)

    def test_invalid_large_busy_and_symlink_preferences(self):
        self.path.parent.mkdir(parents=True)
        for raw, expected in [(b"\xff", "preferences_invalid"), (b'{"version":16,"version":16}', "preferences_invalid"),
                              (b" " * (settings.PREFERENCES_BYTES + 1), "preferences_too_large")]:
            self.path.write_bytes(raw)
            self.assertEqual(self.request("get", ["shell.sound.volume"])["status"], expected)
            self.assertEqual(self.path.read_bytes(), raw)
        parent = os.open(self.path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            fcntl.flock(parent, fcntl.LOCK_EX)
            self.assertEqual(self.request("get", ["shell.sound.volume"])["status"], "preferences_busy")
        finally:
            os.close(parent)
        self.path.unlink()
        self.path.symlink_to("/dev/null")
        self.assertEqual(self.request("get", ["shell.sound.volume"])["status"], "preferences_invalid")

    def test_request_limits_read_only_and_no_environment_overrides(self):
        self.assertEqual(settings.settings_response(b"x" * 2049)["status"], "request_too_large")
        self.assertEqual(settings.settings_response(b'{"op":"get","op":"write"}')["status"], "invalid_json")
        self.assertEqual(settings.settings_response(b'{"op":NaN}')["status"], "invalid_json")
        self.assertEqual(self.request("capabilities", version=True)["status"], "unsupported_protocol")
        self.assertEqual(self.request("write", ["shell.sound.volume"])["status"], "unsupported_operation")
        self.assertEqual(self.request("get", ["shell.sound.volume"], path="/tmp/target")["status"], "invalid_request_fields")
        self.assertEqual(self.request("get", ["shell.sound.volume"] * 2)["status"], "invalid_setting_ids")
        self.assertEqual(self.request("get", ["shell.sound.volume"] * 11)["status"], "invalid_setting_ids")
        self.assertEqual(self.request("get", ["shell.idle.enabled"])["status"], "unsupported_setting")
        params = {"version": 1, "request_id": "fixture", "op": "get", "ids": ["shell.sound.volume"]}
        run = subprocess.run([sys.executable, "-B", str(CONTROLLER), "settings-protocol"],
                             input=json.dumps(params).encode(), capture_output=True, check=True, timeout=3,
                             env={**os.environ, "XDG_CURRENT_DESKTOP": "labwc",
                                  "HAKUSPACE_HIKAI_SETTINGS_FILE": "/dev/null",
                                  "HAKUSPACE_HIKAI_SETTINGS_JSON": '{"sound":{"volume":0}}'})
        response = json.loads(run.stdout)
        self.assertEqual(response["document_source"], "default_derived")
        self.assertEqual(response["settings"][0]["effective"]["status"], "unverified")
        self.assertFalse(self.path.parent.exists())

    def test_bounded_response_has_correlated_error(self):
        params = b'{"version":1,"request_id":"fixture","op":"describe","ids":["shell.sound.volume"]}'
        with patch.object(settings, "RESPONSE_BYTES", 256), patch.object(settings, "setting_definition",
                                                                         return_value={"label": "x" * 300}):
            stdin = type("Input", (), {"buffer": io.BytesIO(params)})()
            stdout = type("Output", (), {"buffer": io.BytesIO()})()
            with patch.object(sys, "stdin", stdin), patch.object(sys, "stdout", stdout):
                settings.serve_settings_protocol()
        self.assertEqual(json.loads(stdout.buffer.getvalue())["status"], "response_too_large")
        self.assertEqual(json.loads(stdout.buffer.getvalue())["request_id"], "fixture")

    def test_attestation_deploy_doctor_tamper_and_unlink(self):
        repo = self.home / "source"
        core = repo / "src/core"
        (core / "hikai").mkdir(parents=True)
        shutil.copy2(CONTROLLER, core / "hikai" / CONTROLLER.name)
        shutil.copy2(ROOT / "src/core/.hakuspace-settings.json", core)
        shutil.copy2(ROOT / "src/core/.hakuspace-settings-owner.json", core)
        (core / ".hakuspace-core.json").write_text(json.dumps({
            "owner": "hakuspace", "version": 1, "paths": ["hikai/" + CONTROLLER.name],
        }))
        shutil.copytree(ROOT / "scripts", repo / "scripts", ignore=shutil.ignore_patterns("__pycache__"))
        for script in ("migrate.sh", "packages.sh", "state.sh", "hakucfg.sh"):
            (repo / "scripts" / script).write_text("#!/usr/bin/env bash\nexit 0\n")
        for mode in ("copy", "symlink"):
            with self.subTest(mode=mode):
                bin_dir = self.home / mode
                env = {"PATH": os.environ["PATH"], "HOME": str(self.home), "HAKU_DIR": str(repo),
                       "HAKU_BIN_DIR": str(bin_dir), "HAKUSPACE_DEPLOY_MODE": mode}

                def run(script, *args):
                    return subprocess.run(["bash", str(repo / "scripts" / script), *args], env=env,
                                          text=True, capture_output=True, timeout=8)

                deployed = run("core.sh", "--mode", mode)
                self.assertEqual(deployed.returncode, 0, deployed.stderr)
                receipt = bin_dir / ".hakuspace-settings.json"
                owner_receipt = bin_dir / ".hakuspace-settings-owner.json"
                manifest = json.loads((bin_dir / ".hakuspace-core.json").read_bytes())
                self.assertEqual(json.loads(receipt.read_bytes())["revision"], manifest["revision"])
                self.assertIn("Validated core metadata for 1 scripts", run("doctor.sh").stdout)
                owner = json.loads(owner_receipt.read_bytes())
                self.assertEqual(owner["revision"], manifest["revision"])
                self.assertEqual(owner["entrypoint"], "settings-owner-worker")
                saved = owner_receipt.read_bytes()
                owner_receipt.unlink()
                self.assertEqual(run("doctor.sh").returncode, 1)
                alternate = self.home / "alternate-receipt.json"
                alternate.write_bytes(saved)
                owner_receipt.symlink_to(alternate)
                self.assertEqual(run("doctor.sh").returncode, 1)
                owner_receipt.unlink()
                owner_receipt.write_text(json.dumps({**owner, "role": "untrusted"}))
                self.assertEqual(run("doctor.sh").returncode, 1)
                self.assertEqual(run("core.sh", "--mode", mode).returncode, 0)
                if mode == "copy":
                    target = bin_dir / CONTROLLER.name
                    official = target.read_bytes()
                    target.write_bytes(official + b"\n# Updated after deployment\n")
                    doctor = run("doctor.sh")
                    self.assertEqual(doctor.returncode, 1, doctor.stdout)
                    self.assertIn("differs from its source attestation", doctor.stderr)
                    recovered = run("core.sh", "--mode", mode)
                    self.assertEqual(recovered.returncode, 0, recovered.stderr)
                    self.assertEqual(target.read_bytes(), official)
                removal = run("unlink.sh", "core")
                self.assertEqual(removal.returncode, 0, removal.stderr)
                self.assertEqual(receipt.exists(), mode == "copy")
                self.assertEqual(owner_receipt.exists(), mode == "copy")


if __name__ == "__main__":
    unittest.main()
