"""Fixture checks for the read-only Runtime State v4 endpoint, per-file provenance, and zero side effects."""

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
CONTROLLER = ROOT / "src/core/hikai/hikai_runtime_state_ctl.py"
SPEC = importlib.util.spec_from_file_location("hikai_runtime_state_ctl", CONTROLLER)
runtime_ctl = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(runtime_ctl)

RUNTIME_IDS = (
    "runtime.cava.colorMode",
    "runtime.cava.dynamicPosition",
    "runtime.cava.enabled",
    "runtime.cava.height",
    "runtime.cava.position",
    "runtime.dockbar.enabled",
    "runtime.idle.keepAwake",
)


class RuntimeProtocolTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.home = Path(work.name)
        self.state_dir = self.home / ".local/state/hakuspace/state"
        env = patch.dict(os.environ, {"HOME": work.name})
        env.start()
        self.addCleanup(env.stop)

    def request(self, op, ids=None, **fields):
        payload = {"version": 4, "op": op, "request_id": "runtime-fixture", **fields}
        if ids is not None:
            payload["ids"] = ids
        return runtime_ctl.scalar_response(json.dumps(payload).encode("ascii"))

    def test_capabilities_list_describe_dependencies_and_deferred_layout(self):
        cap = self.request("capabilities")
        self.assertEqual(cap["status"], "ok")
        self.assertEqual(cap["provider"], "hakuspace.hikai.runtime")
        self.assertEqual(cap["preference_schema"], 1)
        self.assertEqual(cap["catalog_size"], 7)
        self.assertFalse(cap["write"])
        rev = cap["catalog_revision"]

        listed = self.request("list", catalog_revision=rev, prefix="runtime")
        self.assertEqual([row["id"] for row in listed["settings"]], list(RUNTIME_IDS))
        self.assertEqual(self.request("list", catalog_revision=rev, prefix="runtime.cava")["total"], 5)

        described = self.request("describe", list(RUNTIME_IDS), catalog_revision=rev)
        rows = {row["id"]: row for row in described["settings"]}
        self.assertEqual(rows["runtime.cava.colorMode"]["constraints"], {"values": ["surface", "accent"]})
        self.assertEqual(rows["runtime.cava.position"]["constraints"], {"values": ["top", "bottom", "left", "right"]})
        self.assertEqual(rows["runtime.cava.height"]["constraints"], {"minimum": 32, "maximum": 300, "quantum": 1})
        self.assertEqual(rows["runtime.cava.height"]["unit"], "px")
        self.assertEqual(rows["runtime.cava.height"]["ui_step"], 1)
        self.assertEqual(rows["runtime.cava.enabled"]["storage_key"], "[cava].enabled")
        self.assertEqual(rows["runtime.dockbar.enabled"]["dependencies"], [
            {"id": "runtime.layout.mode", "behavior": "disable", "one_of": ["topbar", "leftbar"]},
        ])
        self.assertEqual(rows["runtime.cava.position"]["dependencies"], [
            {"id": "runtime.cava.enabled", "behavior": "collapse", "equals": True},
            {"id": "runtime.cava.dynamicPosition", "behavior": "hide", "equals": False},
        ])

        self.assertEqual(self.request("get", ["runtime.layout.mode"], catalog_revision=rev)["status"], "unsupported_setting")
        self.assertEqual(self.request("describe", ["runtime.layout.mode"], catalog_revision=rev)["status"], "unsupported_setting")

    def test_defaults_per_file_provenance_dependencies_and_zero_side_effects(self):
        rev = self.request("capabilities")["catalog_revision"]
        missing = self.request("get", list(RUNTIME_IDS), catalog_revision=rev)
        self.assertEqual(missing["status"], "ok")
        self.assertEqual(missing["document_source"], "default_derived")
        self.assertIsNone(missing["revision"])
        self.assertFalse((self.home / ".local").exists())

        self.state_dir.mkdir(parents=True)
        files = {
            "[cava].enabled": "1\n",
            "[cava].color-mode": "0\n",
            "[cava].dynamic-position": "on\n",
            "[cava].height": "60\n",
            "[cava].position": "bottom\n",
            "[desktop].dockbar.requested": "0\n",
        }
        for name, text in files.items():
            (self.state_dir / name).write_text(text, encoding="utf-8")

        partial = self.request("get", ["runtime.cava.position", "runtime.dockbar.enabled", "runtime.idle.keepAwake"], catalog_revision=rev)
        self.assertEqual(partial["status"], "ok")
        self.assertEqual(partial["document_source"], "migrated_in_memory")
        self.assertTrue(partial["revision"].startswith("sha256:"))
        by_id = {row["id"]: row for row in partial["settings"]}
        self.assertEqual(by_id["runtime.cava.position"]["preference"], {"source": "persisted", "value": "bottom", "persisted": "bottom"})
        self.assertEqual(by_id["runtime.cava.position"]["dependency_status"], [
            {"id": "runtime.cava.enabled", "status": "satisfied", "evidence": "preference_snapshot"},
            {"id": "runtime.cava.dynamicPosition", "status": "inactive", "evidence": "preference_snapshot"},
        ])
        self.assertEqual(by_id["runtime.dockbar.enabled"]["preference"], {"source": "persisted", "value": False, "persisted": False})
        self.assertEqual(by_id["runtime.dockbar.enabled"]["dependency_status"], [
            {"id": "runtime.layout.mode", "status": "unverified", "evidence": "runtime_not_observed"},
        ])
        self.assertEqual(by_id["runtime.idle.keepAwake"]["preference"], {"source": "migrated_in_memory", "value": False})
        self.assertEqual(by_id["runtime.cava.position"]["effective"], {"status": "unverified", "reason": "no_authoritative_runtime_observation"})

        (self.state_dir / "[system].idle-inhibit.enabled").write_text("1\n", encoding="utf-8")
        full = self.request("get", list(RUNTIME_IDS), catalog_revision=rev)
        self.assertEqual(full["status"], "ok")
        self.assertEqual(full["document_source"], "persisted")
        expected_manifest = [
            [runtime_ctl.RUNTIME_FIELDS[name].storage_key, hashlib.sha256((self.state_dir / runtime_ctl.RUNTIME_FIELDS[name].storage_key).read_bytes()).hexdigest()]
            for name in sorted(RUNTIME_IDS)
        ]
        self.assertEqual(full["revision"], "sha256:" + hashlib.sha256(json.dumps(expected_manifest, separators=(",", ":")).encode("ascii")).hexdigest())
        self.assertEqual({p.name for p in self.state_dir.iterdir()}, {*files, "[system].idle-inhibit.enabled"})

    def test_sealed_standalone_execution_security_symlinks_and_override(self):
        standalone = self.home / "standalone_runtime_ctl.py"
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
        self.assertEqual(cap["catalog_size"], 7)
        rev = cap["catalog_revision"]

        self.state_dir.mkdir(parents=True)
        for fname, bad in (
            ("[cava].enabled", "maybe\n"),
            ("[cava].color-mode", "neon\n"),
            ("[cava].dynamic-position", "2\n"),
            ("[cava].height", "12\n"),
            ("[cava].height", "500\n"),
            ("[cava].position", "center\n"),
            ("[system].idle-inhibit.enabled", "$(touch pwned)\n"),
        ):
            with self.subTest(fname=fname, bad=bad):
                p = self.state_dir / fname
                p.write_text(bad, encoding="utf-8")
                self.assertEqual(self.request("get", list(RUNTIME_IDS), catalog_revision=rev)["status"], "preferences_invalid")
                p.unlink()

        link = self.state_dir / "[cava].enabled"
        link.symlink_to("/etc/passwd")
        self.assertEqual(self.request("get", ["runtime.cava.enabled"], catalog_revision=rev)["status"], "preferences_invalid")
        link.unlink()

        big = self.state_dir / "[cava].height"
        big.write_bytes(b"72" + b" " * (runtime_ctl.MAX_FILE_BYTES + 1))
        self.assertEqual(self.request("get", ["runtime.cava.height"], catalog_revision=rev)["status"], "preferences_too_large")
        big.unlink()

        env_payload = {"version": 4, "request_id": "env-test", "op": "get", "catalog_revision": rev, "ids": ["runtime.cava.enabled"]}
        override_proc = subprocess.run(
            [sys.executable, "-B", str(CONTROLLER), "settings-protocol"],
            input=json.dumps(env_payload).encode("ascii"),
            capture_output=True, check=True,
            env={**os.environ, "HOME": str(self.home), "HAKUSPACE_STATE_DIR": "/tmp"},
        )
        self.assertEqual(json.loads(override_proc.stdout)["status"], "preference_override")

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
