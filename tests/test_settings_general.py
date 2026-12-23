"""Fixture checks for the read-only General Settings v4 endpoint and multi-provider attestation."""

import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
CONTROLLER = ROOT / "src/core/shared/setting_ctl.py"
SPEC = importlib.util.spec_from_file_location("general_setting_ctl", CONTROLLER)
setting_ctl = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(setting_ctl)

QUALIFIED_GENERAL = (
    "general.settings.accentColorBasedOnWallpaper",
    "general.settings.accentColorMode",
    "general.settings.nightLightTemperature",
    "general.settings.ramThresholdMb",
    "general.settings.wallInterval",
    "general.settings.welcomeMsg",
)
DEFERRED_GENERAL = (
    "general.settings.awwwOpts",
    "general.settings.exitAppListUser",
    "general.settings.recCommand",
    "general.settings.recOpts",
    "general.settings.screenrecSaveDir",
    "general.settings.screenshotDir",
    "general.settings.wallDir",
    "general.settings.wallMpvDir",
)


class GeneralProtocolTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.home = Path(work.name)
        self.path = self.home / "hakucfg/setting.sh"
        env = patch.dict(os.environ, {"HOME": work.name})
        env.start()
        self.addCleanup(env.stop)

    def request(self, op, ids=None, **fields):
        payload = {"version": 4, "op": op, "request_id": "gen-fixture", **fields}
        if ids is not None:
            payload["ids"] = ids
        return setting_ctl.scalar_response(json.dumps(payload).encode("ascii"))

    def test_capabilities_list_and_describe_parity(self):
        cap = self.request("capabilities")
        self.assertEqual(cap["status"], "ok")
        self.assertEqual(cap["provider"], "hakuspace.general.settings")
        self.assertEqual(cap["preference_schema"], 1)
        self.assertEqual(cap["catalog_size"], 6)
        self.assertFalse(cap["write"])
        rev = cap["catalog_revision"]

        listed = self.request("list", catalog_revision=rev)
        self.assertEqual(listed["status"], "ok")
        self.assertEqual([row["id"] for row in listed["settings"]], list(QUALIFIED_GENERAL))
        self.assertFalse(listed["truncated"])
        self.assertIsNone(listed["next_after_id"])

        prefixed = self.request("list", catalog_revision=rev, prefix="general.settings")
        self.assertEqual(prefixed["total"], 6)

        paged = self.request("list", catalog_revision=rev, limit=4)
        self.assertTrue(paged["truncated"])
        self.assertEqual(paged["next_after_id"], QUALIFIED_GENERAL[3])

        described = self.request("describe", list(QUALIFIED_GENERAL), catalog_revision=rev)
        self.assertEqual(described["status"], "ok")
        rows = {row["id"]: row for row in described["settings"]}
        self.assertEqual(rows["general.settings.ramThresholdMb"]["constraints"], {"minimum": 0, "maximum": 2048, "quantum": 1})
        for unbounded in (
            "general.settings.nightLightTemperature",
            "general.settings.wallInterval",
        ):
            self.assertEqual(rows[unbounded]["constraints"], {"minimum": 1, "maximum": None, "quantum": 1})
        self.assertEqual(
            rows["general.settings.accentColorMode"]["dependencies"],
            [{"id": "general.settings.accentColorBasedOnWallpaper", "behavior": "disable", "equals": True}],
        )
        for deferred_id in DEFERRED_GENERAL:
            self.assertEqual(self.request("get", [deferred_id], catalog_revision=rev)["status"], "unsupported_setting")

    def test_default_persisted_migrated_and_zero_side_effects(self):
        rev = self.request("capabilities")["catalog_revision"]
        missing = self.request("get", list(QUALIFIED_GENERAL), catalog_revision=rev)
        self.assertEqual(missing["status"], "ok")
        self.assertEqual(missing["document_source"], "default_derived")
        self.assertIsNone(missing["revision"])
        self.assertFalse(self.path.parent.exists())

        template = (ROOT / "src/home/hakucfg/setting.sh").read_text(encoding="utf-8")
        marker = self.home / "pwned"
        content = (
            template
            .replace("NIGHT_LIGHT_TEMPERATURE=4000", "NIGHT_LIGHT_TEMPERATURE=7000")
            .replace("RAM_THRESHOLD_MB=300", "RAM_THRESHOLD_MB=512")
            .replace('REC_OPTS="-f 60"', f'REC_OPTS="$(touch {marker})"')
        )
        self.path.parent.mkdir(parents=True)
        self.path.write_text(content, encoding="utf-8")
        raw = self.path.read_bytes()
        before_stat = self.path.stat()

        got = self.request("get", list(QUALIFIED_GENERAL), catalog_revision=rev)
        self.assertEqual(got["status"], "ok")
        self.assertEqual(got["document_source"], "persisted")
        self.assertEqual(got["revision"], "sha256:" + hashlib.sha256(raw).hexdigest())
        by_id = {row["id"]: row for row in got["settings"]}
        self.assertEqual(by_id["general.settings.nightLightTemperature"]["preference"]["value"], 7000)
        self.assertEqual(by_id["general.settings.ramThresholdMb"]["preference"]["value"], 512)
        self.assertEqual(by_id["general.settings.accentColorMode"]["dependency_status"],
                         [{"id": "general.settings.accentColorBasedOnWallpaper", "status": "satisfied", "evidence": "preference_snapshot"}])
        self.assertFalse(marker.exists())
        self.assertEqual(set(self.path.parent.iterdir()), {self.path})
        self.assertEqual((self.path.stat().st_mtime_ns, self.path.stat().st_ino),
                         (before_stat.st_mtime_ns, before_stat.st_ino))

        self.path.write_text(
            template.replace("ACCENT_COLOR_BASED_ON_WALLPAPER=true\n", "ACCENT_COLOR_BASED_ON_WALLPAPER=false\n")
            .replace("WELCOME_MSG=true\n", ""),
            encoding="utf-8",
        )
        migrated = self.request("get", ["general.settings.welcomeMsg", "general.settings.accentColorMode"], catalog_revision=rev)
        self.assertEqual(migrated["status"], "ok")
        self.assertEqual(migrated["document_source"], "migrated_in_memory")
        self.assertEqual(migrated["settings"][0]["preference"], {"source": "migrated_in_memory", "value": True})
        self.assertEqual(migrated["settings"][1]["dependency_status"][0]["status"], "inactive")

    def test_validation_override_and_legacy_cli(self):
        rev = self.request("capabilities")["catalog_revision"]
        self.path.parent.mkdir(parents=True)
        self.path.write_text("RAM_THRESHOLD_MB=2049\n", encoding="utf-8")
        self.assertEqual(self.request("get", ["general.settings.ramThresholdMb"], catalog_revision=rev)["status"],
                         "preferences_invalid")

        payload = {"version": 4, "request_id": "env-test", "op": "get", "catalog_revision": rev,
                   "ids": ["general.settings.welcomeMsg"]}
        proc = subprocess.run(
            [sys.executable, "-B", str(CONTROLLER), "settings-protocol"],
            input=json.dumps(payload).encode("ascii"),
            capture_output=True,
            check=True,
            env={**os.environ, "HOME": str(self.home), "HAKUSPACE_SETTING_FILE": "/dev/null"},
        )
        self.assertEqual(json.loads(proc.stdout)["status"], "preference_override")

        template = (ROOT / "src/home/hakucfg/setting.sh").read_text(encoding="utf-8")
        self.path.write_text(template, encoding="utf-8")
        legacy = subprocess.run(
            [sys.executable, "-B", str(CONTROLLER), "read"],
            capture_output=True, text=True, check=True,
            env={**os.environ, "HOME": str(self.home), "HAKUSPACE_SETTING_FILE": str(self.path)},
        )
        self.assertTrue(json.loads(legacy.stdout)["ok"])

    def test_legacy_widget_keys_are_ignored_and_preserved(self):
        template = (ROOT / "src/home/hakucfg/setting.sh").read_text(encoding="utf-8")
        marker = self.home / "legacy-expression-executed"
        legacy = (
            "HAKU_CLOCK_FONT_SIZE=10\n"
            "HAKU_CLOCK_FONT_SIZE=20 # duplicate legacy assignment\n"
            f'HAKU_GENERAL_FONT_SIZE="$(touch {marker})"\n'
            "HAKU_TERMINAL_FONT_SIZE=obsolete\n"
            "UNKNOWN_USER_SETTING=retained\n"
        )
        self.path.parent.mkdir(parents=True)
        self.path.write_text(template + legacy, encoding="utf-8")
        rev = self.request("capabilities")["catalog_revision"]
        got = self.request("get", list(QUALIFIED_GENERAL), catalog_revision=rev)
        self.assertEqual(got["status"], "ok")
        self.assertEqual(got["document_source"], "persisted")

        with patch.dict(os.environ, {"HAKUSPACE_SETTING_FILE": str(self.path)}):
            for action in ("read", "check"):
                result = setting_ctl.run(action)
                self.assertTrue(result["ok"])
                self.assertEqual(result["unsupportedKeys"], [])
                self.assertEqual(result["duplicateKeys"], [])
                self.assertEqual(result["missingKeys"], [])
                self.assertFalse(any(key.startswith("HAKU_") for key in result["values"]))
            with patch.dict(os.environ, {"HAKUSPACE_SETTINGS_JSON": '{"RAM_THRESHOLD_MB":512}'}):
                self.assertEqual(setting_ctl.run("write")["values"]["RAM_THRESHOLD_MB"], 512)
            self.assertEqual(self.path.read_text(encoding="utf-8"),
                             template.replace("RAM_THRESHOLD_MB=300", "RAM_THRESHOLD_MB=512") + legacy)
            with patch.dict(os.environ, {"HAKUSPACE_SETTINGS_JSON": '{"HAKU_CLOCK_FONT_SIZE":12}'}):
                with self.assertRaisesRegex(ValueError, "unknown or read-only setting"):
                    setting_ctl.run("write")
        self.assertFalse(marker.exists())

    def test_multi_provider_attestation_and_deployment(self):
        repo = self.home / "source"
        core = repo / "src/core"
        (core / "hikai").mkdir(parents=True)
        (core / "shared").mkdir(parents=True)
        shutil.copy2(ROOT / "src/core/hikai/hikai_settings_ctl.py", core / "hikai")
        shutil.copy2(CONTROLLER, core / "shared")
        shutil.copy2(ROOT / "src/core/.hakuspace-settings.json", core)
        shutil.copy2(ROOT / "src/core/.hakuspace-settings-owner.json", core)
        shutil.copy2(ROOT / "src/core/.hakuspace-settings-providers.json", core)
        providers_receipt = json.loads((ROOT / "src/core/.hakuspace-settings-providers.json").read_text(encoding="utf-8"))
        paths = ["hikai/hikai_settings_ctl.py"]
        for entry in providers_receipt["providers"].values():
            rel = entry["controller"]
            if rel not in paths:
                shutil.copy2(ROOT / "src/core" / rel, core / rel)
                paths.append(rel)
        (core / ".hakuspace-core.json").write_text(json.dumps({
            "owner": "hakuspace", "version": 1,
            "paths": sorted(paths),
        }))
        shutil.copytree(ROOT / "scripts", repo / "scripts", ignore=shutil.ignore_patterns("__pycache__"))
        for script in ("migrate.sh", "packages.sh", "state.sh", "hakucfg.sh"):
            (repo / "scripts" / script).write_text("#!/usr/bin/env bash\nexit 0\n")
        for mode in ("copy", "symlink"):
            with self.subTest(mode=mode):
                bin_dir = self.home / mode
                env = {"PATH": os.environ["PATH"], "HOME": str(self.home), "HAKU_DIR": str(repo),
                       "HAKU_BIN_DIR": str(bin_dir), "HAKUSPACE_DEPLOY_MODE": mode}
                self.assertEqual(subprocess.run(["bash", str(repo / "scripts/core.sh"), "--mode", mode], env=env).returncode, 0)
                receipt = bin_dir / ".hakuspace-settings-providers.json"
                manifest = json.loads((bin_dir / ".hakuspace-core.json").read_bytes())
                self.assertEqual(json.loads(receipt.read_bytes())["revision"], manifest["revision"])
                doctor = subprocess.run(["bash", str(repo / "scripts/doctor.sh")], env=env, text=True, capture_output=True)
                self.assertIn(f"Validated core metadata for {len(paths)} scripts", doctor.stdout)
                if mode == "copy":
                    self.assertEqual(doctor.returncode, 0, doctor.stdout)
                    target = bin_dir / CONTROLLER.name
                    official = target.read_bytes()
                    target.write_bytes(official + b"\n# tamper\n")
                    tampered = subprocess.run(["bash", str(repo / "scripts/doctor.sh")], env=env, text=True, capture_output=True)
                    self.assertEqual(tampered.returncode, 1)
                    self.assertIn("differs from its source attestation", tampered.stderr)
                    self.assertEqual(subprocess.run(["bash", str(repo / "scripts/core.sh"), "--mode", mode], env=env, capture_output=True).returncode, 0)
                self.assertEqual(subprocess.run(["bash", str(repo / "scripts/unlink.sh"), "core"], env=env, capture_output=True).returncode, 0)
                self.assertEqual(receipt.exists(), mode == "copy")


if __name__ == "__main__":
    unittest.main()
