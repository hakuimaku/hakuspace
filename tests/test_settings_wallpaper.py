"""Fixture checks for the read-only Wallpaper Settings v4 endpoint, lock-free reads, and legacy CLI."""

import copy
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
CONTROLLER = ROOT / "src/core/hikai/hikai_wallpaper_settings_ctl.py"
SPEC = importlib.util.spec_from_file_location("hikai_wallpaper_settings_ctl", CONTROLLER)
wall_ctl = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(wall_ctl)

WALLPAPER_IDS = (
    "wallpaper.browser.filter",
    "wallpaper.browser.sort",
    "wallpaper.playback.hardwareDecode",
    "wallpaper.playback.loop",
    "wallpaper.playback.pauseWhenFullscreen",
    "wallpaper.playback.profile",
    "wallpaper.playback.unloadDelaySec",
    "wallpaper.playback.unloadWhenHidden",
    "wallpaper.proxy.buildPolicy",
    "wallpaper.proxy.maxCacheMiB",
)


class WallpaperProtocolTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.home = Path(work.name)
        self.state_file = self.home / "hakucfg/hikai/hikai-wallpaper.json"
        env = patch.dict(os.environ, {"HOME": work.name})
        env.start()
        self.addCleanup(env.stop)

    def request(self, op, ids=None, **fields):
        payload = {"version": 4, "op": op, "request_id": "wallpaper-fixture", **fields}
        if ids is not None:
            payload["ids"] = ids
        return wall_ctl.scalar_response(json.dumps(payload).encode("ascii"))

    def test_capabilities_list_describe_and_deferred_show_metadata(self):
        cap = self.request("capabilities")
        self.assertEqual(cap["status"], "ok")
        self.assertEqual(cap["provider"], "hakuspace.hikai.wallpaper")
        self.assertEqual(cap["preference_schema"], 1)
        self.assertEqual(cap["catalog_size"], 10)
        self.assertFalse(cap["write"])
        rev = cap["catalog_revision"]

        listed = self.request("list", catalog_revision=rev, prefix="wallpaper")
        self.assertEqual([row["id"] for row in listed["settings"]], list(WALLPAPER_IDS))
        self.assertEqual(self.request("list", catalog_revision=rev, prefix="wallpaper.browser")["total"], 2)
        self.assertEqual(self.request("list", catalog_revision=rev, prefix="wallpaper.playback")["total"], 6)
        self.assertEqual(self.request("list", catalog_revision=rev, prefix="wallpaper.proxy")["total"], 2)

        described = self.request("describe", list(WALLPAPER_IDS), catalog_revision=rev)
        rows = {row["id"]: row for row in described["settings"]}
        self.assertEqual(rows["wallpaper.proxy.maxCacheMiB"]["type"], "integer")
        self.assertEqual(rows["wallpaper.proxy.maxCacheMiB"]["constraints"], {"minimum": 64, "maximum": 65536, "quantum": 1})
        self.assertEqual(rows["wallpaper.proxy.maxCacheMiB"]["unit"], "MiB")
        self.assertEqual(rows["wallpaper.proxy.maxCacheMiB"]["ui_step"], 64)
        self.assertEqual(rows["wallpaper.playback.unloadDelaySec"]["constraints"], {"minimum": 1, "maximum": 600, "quantum": 1})
        self.assertEqual(rows["wallpaper.playback.unloadDelaySec"]["unit"], "s")
        self.assertEqual(rows["wallpaper.playback.unloadDelaySec"]["ui_step"], 1)
        self.assertEqual(rows["wallpaper.browser.filter"]["constraints"], {"values": ["static", "video"]})
        self.assertEqual(rows["wallpaper.browser.filter"]["storage_key"], "browser.filter")
        self.assertEqual(rows["wallpaper.browser.filter"]["availability"]["shells"], ["hikai"])

        for deferred in ("wallpaper.browser.showMetadata", "wallpaper.browser.motionPreview"):
            self.assertEqual(self.request("get", [deferred], catalog_revision=rev)["status"], "unsupported_setting")
            self.assertEqual(self.request("describe", [deferred], catalog_revision=rev)["status"], "unsupported_setting")

    def test_defaults_persisted_legacy_filter_migration_and_zero_lock_side_effects(self):
        rev = self.request("capabilities")["catalog_revision"]
        missing = self.request("get", list(WALLPAPER_IDS), catalog_revision=rev)
        self.assertEqual(missing["status"], "ok")
        self.assertEqual(missing["document_source"], "default_derived")
        self.assertIsNone(missing["revision"])
        self.assertFalse((self.home / "hakucfg").exists())

        self.state_file.parent.mkdir(parents=True)
        empty_dir_read = self.request("get", list(WALLPAPER_IDS), catalog_revision=rev)
        self.assertEqual(empty_dir_read["status"], "ok")
        self.assertEqual(empty_dir_read["document_source"], "default_derived")
        self.assertEqual(list(self.state_file.parent.iterdir()), [])

        persisted_doc = copy.deepcopy(wall_ctl.DEFAULTS)
        persisted_doc["browser"]["sort"] = "newest"
        persisted_doc["proxy"]["maxCacheMiB"] = 4097
        self.state_file.write_text(json.dumps(persisted_doc, indent=2) + "\n", encoding="utf-8")
        raw = self.state_file.read_bytes()
        before_stat = self.state_file.stat()
        got = self.request("get", ["wallpaper.browser.sort", "wallpaper.proxy.maxCacheMiB"], catalog_revision=rev)
        self.assertEqual(got["status"], "ok")
        self.assertEqual(got["document_source"], "persisted")
        self.assertEqual(got["revision"], "sha256:" + hashlib.sha256(raw).hexdigest())
        self.assertEqual(got["settings"][0]["preference"], {"source": "persisted", "value": "newest", "persisted": "newest"})
        self.assertEqual(got["settings"][1]["preference"], {"source": "persisted", "value": 4097, "persisted": 4097})
        self.assertEqual(got["settings"][0]["effective"], {"status": "unverified", "reason": "no_authoritative_runtime_observation"})
        self.assertEqual(set(self.state_file.parent.iterdir()), {self.state_file})
        self.assertEqual((self.state_file.stat().st_mtime_ns, self.state_file.stat().st_ino),
                         (before_stat.st_mtime_ns, before_stat.st_ino))

        legacy_doc = copy.deepcopy(wall_ctl.DEFAULTS)
        legacy_doc["browser"]["filter"] = "all"
        legacy_doc["browser"]["sort"] = "name-desc"
        legacy_text = json.dumps(legacy_doc, indent=2) + "\n"
        self.state_file.write_text(legacy_text, encoding="utf-8")
        migrated = self.request("get", ["wallpaper.browser.filter", "wallpaper.browser.sort"], catalog_revision=rev)
        self.assertEqual(migrated["status"], "ok")
        self.assertEqual(migrated["document_source"], "migrated_in_memory")
        self.assertEqual(migrated["settings"][0]["preference"], {"source": "migrated_in_memory", "value": "static"})
        self.assertEqual(migrated["settings"][1]["preference"], {"source": "persisted", "value": "name-desc", "persisted": "name-desc"})
        self.assertEqual(self.state_file.read_text(encoding="utf-8"), legacy_text)
        self.assertEqual(set(self.state_file.parent.iterdir()), {self.state_file})

    def test_sealed_standalone_execution_and_legacy_read_write_cli(self):
        standalone = self.home / "standalone_wallpaper_ctl.py"
        shutil.copy2(CONTROLLER, standalone)
        payload = {"version": 4, "request_id": "sealed", "op": "capabilities"}
        proc = subprocess.run(
            [sys.executable, "-I", "-S", "-B", str(standalone), "settings-protocol"],
            input=json.dumps(payload).encode("ascii"),
            capture_output=True, check=True,
            env={"HOME": str(self.home), "PATH": os.environ["PATH"]},
        )
        cap = json.loads(proc.stdout)
        self.assertEqual(cap["status"], "ok")
        self.assertEqual(cap["catalog_size"], 10)

        self.state_file.parent.mkdir(parents=True)
        legacy_read = subprocess.run(
            [sys.executable, "-B", str(standalone), "read"],
            capture_output=True, text=True, check=True,
            env={"HOME": str(self.home), "PATH": os.environ["PATH"]},
        )
        self.assertEqual(json.loads(legacy_read.stdout), {"ok": True, "values": wall_ctl.DEFAULTS})
        self.assertEqual(list(self.state_file.parent.iterdir()), [])

        patch_json = json.dumps({"browser": {"sort": "newest"}, "proxy": {"maxCacheMiB": 2048}})
        legacy_write = subprocess.run(
            [sys.executable, "-B", str(standalone), "write"],
            capture_output=True, text=True, check=True,
            env={"HOME": str(self.home), "PATH": os.environ["PATH"], "HAKUSPACE_WALLPAPER_SETTINGS_JSON": patch_json},
        )
        written = json.loads(legacy_write.stdout)
        self.assertTrue(written["ok"])
        self.assertEqual(written["values"]["browser"]["sort"], "newest")
        self.assertEqual(written["values"]["proxy"]["maxCacheMiB"], 2048)
        self.assertTrue(self.state_file.is_file())
        self.assertTrue((self.state_file.parent / ".wallpaper-settings.lock").is_file())

    def test_rejects_invalid_json_schema_symlinks_oversize_and_override(self):
        rev = self.request("capabilities")["catalog_revision"]
        self.state_file.parent.mkdir(parents=True)
        bad_motion = copy.deepcopy(wall_ctl.DEFAULTS)
        bad_motion["browser"]["motionPreview"] = True
        bad_cache = copy.deepcopy(wall_ctl.DEFAULTS)
        bad_cache["proxy"]["maxCacheMiB"] = 63
        bad_unknown = copy.deepcopy(wall_ctl.DEFAULTS)
        bad_unknown["extra"] = 1
        invalid_docs = (
            "{invalid",
            '{"version": 1, "version": 1}',
            json.dumps(bad_motion),
            json.dumps(bad_cache),
            json.dumps(bad_unknown),
        )
        for text in invalid_docs:
            with self.subTest(text=text):
                self.state_file.write_text(text, encoding="utf-8")
                self.assertEqual(self.request("get", ["wallpaper.browser.filter"], catalog_revision=rev)["status"], "preferences_invalid")

        self.state_file.unlink()
        self.state_file.symlink_to("/etc/passwd")
        self.assertEqual(self.request("get", ["wallpaper.browser.filter"], catalog_revision=rev)["status"], "preferences_invalid")
        self.state_file.unlink()

        self.state_file.write_bytes(b" " * (wall_ctl.MAX_STATE_BYTES + 1))
        self.assertEqual(self.request("get", ["wallpaper.browser.filter"], catalog_revision=rev)["status"], "preferences_too_large")

        payload = {"version": 4, "request_id": "env-test", "op": "get", "catalog_revision": rev, "ids": ["wallpaper.browser.filter"]}
        proc = subprocess.run(
            [sys.executable, "-B", str(CONTROLLER), "settings-protocol"],
            input=json.dumps(payload).encode("ascii"),
            capture_output=True, check=True,
            env={**os.environ, "HOME": str(self.home), "HAKUSPACE_WALLPAPER_SETTINGS_FILE": "/dev/null"},
        )
        self.assertEqual(json.loads(proc.stdout)["status"], "preference_override")

    def test_multi_provider_attestation_and_deployment(self):
        repo = self.home / "source"
        core = repo / "src/core"
        (core / "hikai").mkdir(parents=True)
        (core / "shared").mkdir(parents=True)
        shutil.copy2(ROOT / "src/core/hikai/hikai_settings_ctl.py", core / "hikai")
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
            "owner": "hakuspace", "version": 1, "paths": sorted(paths),
        }))
        shutil.copytree(ROOT / "scripts", repo / "scripts", ignore=shutil.ignore_patterns("__pycache__"))
        for script in ("migrate.sh", "packages.sh", "state.sh", "hakucfg.sh"):
            (repo / "scripts" / script).write_text("#!/usr/bin/env bash\nexit 0\n")
        for mode in ("copy", "symlink"):
            with self.subTest(mode=mode):
                bin_dir = self.home / mode
                env = {"PATH": os.environ["PATH"], "HOME": str(self.home), "HAKU_DIR": str(repo),
                       "HAKU_BIN_DIR": str(bin_dir), "HAKUSPACE_DEPLOY_MODE": mode}
                self.assertEqual(subprocess.run(["bash", str(repo / "scripts/core.sh"), "--mode", mode], env=env, capture_output=True).returncode, 0)
                receipt = bin_dir / ".hakuspace-settings-providers.json"
                manifest = json.loads((bin_dir / ".hakuspace-core.json").read_bytes())
                self.assertEqual(json.loads(receipt.read_bytes())["revision"], manifest["revision"])
                doctor = subprocess.run(["bash", str(repo / "scripts/doctor.sh")], env=env, text=True, capture_output=True)
                self.assertIn(f"Validated core metadata for {len(paths)} scripts", doctor.stdout)
                if mode == "copy":
                    target = bin_dir / CONTROLLER.name
                    target.write_bytes(target.read_bytes() + b"\n# tamper\n")
                    tampered = subprocess.run(["bash", str(repo / "scripts/doctor.sh")], env=env, text=True, capture_output=True)
                    self.assertEqual(tampered.returncode, 1)
                    self.assertIn("differs from its source attestation", tampered.stderr)
                    self.assertEqual(subprocess.run(["bash", str(repo / "scripts/core.sh"), "--mode", mode], env=env, capture_output=True).returncode, 0)
                self.assertEqual(subprocess.run(["bash", str(repo / "scripts/unlink.sh"), "core"], env=env, capture_output=True).returncode, 0)
                self.assertEqual(receipt.exists(), mode == "copy")


if __name__ == "__main__":
    unittest.main()
