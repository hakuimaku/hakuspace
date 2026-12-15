"""Fixture checks for the read-only Agent Configuration v4 endpoint and allowlisted .env parser."""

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
CONTROLLER = ROOT / "src/core/hikai/hikai_agent_settings_ctl.py"
SPEC = importlib.util.spec_from_file_location("hikai_agent_settings_ctl", CONTROLLER)
agent_ctl = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(agent_ctl)

AGENT_IDS = (
    "agent.env.level",
    "agent.env.maxTempC",
    "agent.env.minAvailRamMb",
    "agent.env.model",
    "agent.env.port",
    "agent.env.threads",
)
DEFERRED_IDS = (
    "agent.env.balancedGpuLayers",
    "agent.env.fastGpuLayers",
    "agent.env.gpuLayers",
    "agent.env.llamaServer",
    "agent.env.powerGpuLayers",
    "agent.env.storageDir",
    "agent.repo.repoPath",
)


class AgentProtocolTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.home = Path(work.name)
        self.env_file = self.home / ".config/tensey/.env"
        env = patch.dict(os.environ, {"HOME": work.name}, clear=False)
        env.start()
        self.addCleanup(env.stop)
        os.environ.pop("XDG_CONFIG_HOME", None)

    def request(self, op, ids=None, **fields):
        payload = {"version": 4, "op": op, "request_id": "agent-fixture", **fields}
        if ids is not None:
            payload["ids"] = ids
        return agent_ctl.scalar_response(json.dumps(payload).encode("ascii"))

    def test_capabilities_list_describe_and_deferred_settings(self):
        cap = self.request("capabilities")
        self.assertEqual(cap["status"], "ok")
        self.assertEqual(cap["provider"], "hakuspace.hikai.agent")
        self.assertEqual(cap["preference_schema"], 1)
        self.assertEqual(cap["catalog_size"], 6)
        self.assertFalse(cap["write"])
        rev = cap["catalog_revision"]

        listed = self.request("list", catalog_revision=rev, prefix="agent")
        self.assertEqual([row["id"] for row in listed["settings"]], list(AGENT_IDS))
        self.assertEqual(self.request("list", catalog_revision=rev, prefix="agent.env")["total"], 6)

        described = self.request("describe", list(AGENT_IDS), catalog_revision=rev)
        rows = {row["id"]: row for row in described["settings"]}
        self.assertEqual(rows["agent.env.model"]["constraints"], {"min_length": 1, "max_bytes": 64})
        self.assertEqual(rows["agent.env.model"]["default"], "3b")
        self.assertEqual(rows["agent.env.level"]["constraints"], {"values": ["low", "medium", "high"]})
        self.assertEqual(rows["agent.env.port"]["constraints"], {"minimum": 1024, "maximum": 65535, "quantum": 1})
        self.assertEqual(rows["agent.env.threads"]["constraints"], {"minimum": 0, "maximum": 128, "quantum": 1})
        self.assertEqual(rows["agent.env.maxTempC"]["constraints"], {"minimum": 50, "maximum": 100, "quantum": 1})
        self.assertEqual(rows["agent.env.maxTempC"]["unit"], "°C")
        self.assertEqual(rows["agent.env.minAvailRamMb"]["constraints"], {"minimum": 512, "maximum": 65536, "quantum": 1})
        self.assertEqual(rows["agent.env.minAvailRamMb"]["unit"], "MB")
        self.assertEqual(rows["agent.env.minAvailRamMb"]["ui_step"], 256)
        self.assertEqual(rows["agent.env.model"]["availability"]["shells"], ["hikai"])

        for deferred in DEFERRED_IDS:
            self.assertEqual(self.request("get", [deferred], catalog_revision=rev)["status"], "unsupported_setting")
            self.assertEqual(self.request("describe", [deferred], catalog_revision=rev)["status"], "unsupported_setting")

    def test_defaults_persisted_partial_allowlist_and_zero_side_effects(self):
        rev = self.request("capabilities")["catalog_revision"]
        missing = self.request("get", list(AGENT_IDS), catalog_revision=rev)
        self.assertEqual(missing["status"], "ok")
        self.assertEqual(missing["document_source"], "default_derived")
        self.assertIsNone(missing["revision"])
        self.assertFalse((self.home / ".config").exists())

        self.env_file.parent.mkdir(parents=True)
        full_env = (
            "# User config\n"
            "TENSEY_STORAGE_DIR=/tmp/unexposed-path\n"
            "API_SECRET=super-secret-token-must-not-leak\n"
            "TENSEY_GPU_LAYERS=99\n"
            "TENSEY_MODEL=fast\n"
            "TENSEY_LEVEL='low'\n"
            "export TENSEY_PORT=8089\n"
            "TENSEY_THREADS=8\n"
            "TENSEY_MAX_TEMP_C=82.0\n"
            'TENSEY_MIN_AVAIL_RAM_MB="2560"\n'
        )
        self.env_file.write_text(full_env, encoding="utf-8")
        raw = self.env_file.read_bytes()
        before_stat = self.env_file.stat()
        got = self.request("get", list(AGENT_IDS), catalog_revision=rev)
        self.assertEqual(got["status"], "ok")
        self.assertEqual(got["document_source"], "persisted")
        self.assertEqual(got["revision"], "sha256:" + hashlib.sha256(raw).hexdigest())
        self.assertNotIn("super-secret-token", json.dumps(got))
        self.assertNotIn("unexposed-path", json.dumps(got))
        by_id = {row["id"]: row for row in got["settings"]}
        self.assertEqual(by_id["agent.env.model"]["preference"], {"source": "persisted", "value": "fast", "persisted": "fast"})
        self.assertEqual(by_id["agent.env.level"]["preference"], {"source": "persisted", "value": "low", "persisted": "low"})
        self.assertEqual(by_id["agent.env.port"]["preference"], {"source": "persisted", "value": 8089, "persisted": 8089})
        self.assertEqual(by_id["agent.env.threads"]["preference"], {"source": "persisted", "value": 8, "persisted": 8})
        self.assertEqual(by_id["agent.env.maxTempC"]["preference"], {"source": "persisted", "value": 82, "persisted": 82})
        self.assertEqual(by_id["agent.env.minAvailRamMb"]["preference"], {"source": "persisted", "value": 2560, "persisted": 2560})
        self.assertEqual(by_id["agent.env.model"]["effective"], {"status": "unverified", "reason": "no_authoritative_runtime_observation"})
        self.assertEqual(set(self.env_file.parent.iterdir()), {self.env_file})
        self.assertEqual((self.env_file.stat().st_mtime_ns, self.env_file.stat().st_ino),
                         (before_stat.st_mtime_ns, before_stat.st_ino))

        partial_env = (
            "TENSEY_MODEL=balanced\n"
            "TENSEY_LEVEL=medium\n"
            "TENSEY_PORT=8089\n"
            "TENSEY_MAX_TEMP_C=82.0\n"
            "TENSEY_MIN_AVAIL_RAM_MB=2560\n"
        )
        self.env_file.write_text(partial_env, encoding="utf-8")
        migrated = self.request("get", ["agent.env.model", "agent.env.threads"], catalog_revision=rev)
        self.assertEqual(migrated["status"], "ok")
        self.assertEqual(migrated["document_source"], "migrated_in_memory")
        self.assertEqual(migrated["settings"][0]["preference"], {"source": "persisted", "value": "balanced", "persisted": "balanced"})
        self.assertEqual(migrated["settings"][1]["preference"], {"source": "migrated_in_memory", "value": 0})
        self.assertEqual(self.env_file.read_text(encoding="utf-8"), partial_env)

    def test_sealed_standalone_execution_security_symlinks_and_override(self):
        standalone = self.home / "standalone_agent_ctl.py"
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
        self.assertEqual(cap["catalog_size"], 6)
        rev = cap["catalog_revision"]

        self.env_file.parent.mkdir(parents=True)
        marker = self.home / "pwned"
        malicious = (
            f"TENSEY_MODEL=$(touch {marker})\n",
            f"TENSEY_MODEL=`touch {marker}`\n",
            "TENSEY_MODEL=$OTHER\n",
            "TENSEY_MODEL=fast;id\n",
            "touch pwned\n",
            "TENSEY_MODEL=fast\nTENSEY_MODEL=power\n",
            "TENSEY_LEVEL=extreme\n",
            "TENSEY_PORT=80\n",
            "TENSEY_MAX_TEMP_C=82.5\n",
            "TENSEY_MIN_AVAIL_RAM_MB=256\n",
            "TENSEY_THREADS=999\n",
            "TENSEY_MODEL=BadUpperCase\n",
        )
        for text in malicious:
            with self.subTest(text=text):
                self.env_file.write_text(text, encoding="utf-8")
                self.assertEqual(self.request("get", list(AGENT_IDS), catalog_revision=rev)["status"], "preferences_invalid")
                self.assertFalse(marker.exists())

        self.env_file.unlink()
        self.env_file.symlink_to("/etc/passwd")
        self.assertEqual(self.request("get", list(AGENT_IDS), catalog_revision=rev)["status"], "preferences_invalid")
        self.env_file.unlink()

        self.env_file.write_bytes(b"# " + b"x" * (agent_ctl.MAX_STATE_BYTES + 1))
        self.assertEqual(self.request("get", list(AGENT_IDS), catalog_revision=rev)["status"], "preferences_too_large")

        env_payload = {"version": 4, "request_id": "env-test", "op": "get", "catalog_revision": rev, "ids": list(AGENT_IDS)}
        override_proc = subprocess.run(
            [sys.executable, "-B", str(CONTROLLER), "settings-protocol"],
            input=json.dumps(env_payload).encode("ascii"),
            capture_output=True, check=True,
            env={**os.environ, "HOME": str(self.home), "HAKUSPACE_TENSEY_ENV_FILE": "/dev/null"},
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
