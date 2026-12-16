"""Fixture checks for the read-only Theme Settings v4 endpoint and Bash %q parser."""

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
CONTROLLER = ROOT / "src/core/shared/theme_settings_ctl.py"
SPEC = importlib.util.spec_from_file_location("theme_settings_ctl", CONTROLLER)
theme_ctl = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(theme_ctl)

THEME_IDS = ("theme.font.family", "theme.font.size")


class ThemeProtocolTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.home = Path(work.name)
        self.state_file = self.home / ".local/state/hakuspace/state/[theme].appearance.env"
        env = patch.dict(os.environ, {"HOME": work.name})
        env.start()
        self.addCleanup(env.stop)

    def request(self, op, ids=None, **fields):
        payload = {"version": 4, "op": op, "request_id": "theme-fixture", **fields}
        if ids is not None:
            payload["ids"] = ids
        return theme_ctl.scalar_response(json.dumps(payload).encode("ascii"))

    def test_capabilities_list_and_describe(self):
        cap = self.request("capabilities")
        self.assertEqual(cap["status"], "ok")
        self.assertEqual(cap["provider"], "hakuspace.theme.settings")
        self.assertEqual(cap["preference_schema"], 1)
        self.assertEqual(cap["catalog_size"], 2)
        self.assertFalse(cap["write"])
        rev = cap["catalog_revision"]

        listed = self.request("list", catalog_revision=rev, prefix="theme")
        self.assertEqual([row["id"] for row in listed["settings"]], list(THEME_IDS))
        self.assertEqual(self.request("list", catalog_revision=rev, prefix="theme.font")["total"], 2)

        described = self.request("describe", list(THEME_IDS), catalog_revision=rev)
        rows = {row["id"]: row for row in described["settings"]}
        self.assertEqual(rows["theme.font.family"]["type"], "string")
        self.assertEqual(rows["theme.font.family"]["default"], "monospace")
        self.assertEqual(rows["theme.font.family"]["storage_key"], "FONT_FAMILY")
        self.assertEqual(rows["theme.font.family"]["constraints"], {"min_length": 1, "max_bytes": 128})
        self.assertEqual(rows["theme.font.size"]["type"], "integer")
        self.assertEqual(rows["theme.font.size"]["default"], 14)
        self.assertEqual(rows["theme.font.size"]["storage_key"], "FONT_SIZE")
        self.assertEqual(rows["theme.font.size"]["constraints"], {"minimum": 1, "maximum": None, "quantum": 1})
        self.assertEqual(rows["theme.font.size"]["unit"], "px")
        self.assertEqual(rows["theme.font.size"]["ui_step"], 1)
        self.assertEqual(self.request("get", ["theme.font.other"], catalog_revision=rev)["status"], "unsupported_setting")

    def test_bash_printf_q_parsing_persisted_migrated_and_zero_side_effects(self):
        rev = self.request("capabilities")["catalog_revision"]
        missing = self.request("get", list(THEME_IDS), catalog_revision=rev)
        self.assertEqual(missing["status"], "ok")
        self.assertEqual(missing["document_source"], "default_derived")
        self.assertIsNone(missing["revision"])
        self.assertFalse((self.home / ".local").exists())

        self.state_file.parent.mkdir(parents=True)
        for sample in (
            "MartianMono Nerd Font",
            "JetBrains Mono",
            "Foo's Mono",
            "Noto Sans Mono CJK",
            "A&B Mono",
        ):
            with self.subTest(sample=sample):
                quoted = subprocess.run(
                    ["bash", "-c", 'printf "%q\\n" "$1"', "_", sample],
                    capture_output=True, text=True, check=True,
                ).stdout.strip()
                content = (
                    "THEME_STATE_VERSION=2\n"
                    "ACCENT_SEED=\\#61462e\n"
                    f"FONT_FAMILY={quoted}\n"
                    "FONT_SIZE=16\n"
                )
                self.state_file.write_text(content, encoding="utf-8")
                raw = self.state_file.read_bytes()
                before_stat = self.state_file.stat()
                got = self.request("get", list(THEME_IDS), catalog_revision=rev)
                self.assertEqual(got["status"], "ok", got)
                self.assertEqual(got["document_source"], "persisted")
                self.assertEqual(got["revision"], "sha256:" + hashlib.sha256(raw).hexdigest())
                self.assertEqual(got["settings"][0]["preference"], {"source": "persisted", "value": sample, "persisted": sample})
                self.assertEqual(got["settings"][1]["preference"], {"source": "persisted", "value": 16, "persisted": 16})
                self.assertEqual(got["settings"][0]["effective"], {"status": "unverified", "reason": "no_authoritative_runtime_observation"})
                self.assertEqual(set(self.state_file.parent.iterdir()), {self.state_file})
                self.assertEqual((self.state_file.stat().st_mtime_ns, self.state_file.stat().st_ino),
                                 (before_stat.st_mtime_ns, before_stat.st_ino))

        legacy_v1 = "THEME_STATE_VERSION=1\nACCENT_COLOR=\\#ffffff\nFONT_FAMILY='Fira Code'\n"
        self.state_file.write_text(legacy_v1, encoding="utf-8")
        migrated = self.request("get", list(THEME_IDS), catalog_revision=rev)
        self.assertEqual(migrated["status"], "ok")
        self.assertEqual(migrated["document_source"], "migrated_in_memory")
        self.assertEqual(migrated["settings"][0]["preference"], {"source": "persisted", "value": "Fira Code", "persisted": "Fira Code"})
        self.assertEqual(migrated["settings"][1]["preference"], {"source": "migrated_in_memory", "value": 14})
        self.assertEqual(self.state_file.read_text(encoding="utf-8"), legacy_v1)

        for legacy_both in (
            "THEME_STATE_VERSION=1\nACCENT_COLOR=\\#ffffff\nFONT_FAMILY='Fira Code'\nFONT_SIZE=16\n",
            "ACCENT_COLOR=\\#ffffff\nFONT_FAMILY='Fira Code'\nFONT_SIZE=16\n",
        ):
            with self.subTest(legacy_both=legacy_both):
                self.state_file.write_text(legacy_both, encoding="utf-8")
                migrated_both = self.request("get", list(THEME_IDS), catalog_revision=rev)
                self.assertEqual(migrated_both["status"], "ok")
                self.assertEqual(migrated_both["document_source"], "migrated_in_memory")
                self.assertEqual(migrated_both["settings"][0]["preference"], {"source": "persisted", "value": "Fira Code", "persisted": "Fira Code"})
                self.assertEqual(migrated_both["settings"][1]["preference"], {"source": "persisted", "value": 16, "persisted": 16})
                self.assertEqual(self.state_file.read_text(encoding="utf-8"), legacy_both)

    def test_rejects_unsafe_syntax_invalid_values_symlinks_and_override(self):
        rev = self.request("capabilities")["catalog_revision"]
        self.state_file.parent.mkdir(parents=True)
        marker = self.home / "pwned"
        malicious = (
            f"FONT_FAMILY=$(touch {marker})\nFONT_SIZE=14\n",
            f"ACCENT_SEED=`touch {marker}`\nFONT_FAMILY=monospace\nFONT_SIZE=14\n",
            "FONT_FAMILY=$HOME\nFONT_SIZE=14\n",
            "FONT_FAMILY=${FONT}\nFONT_SIZE=14\n",
            "FONT_FAMILY=monospace;id\nFONT_SIZE=14\n",
            "touch pwned\nFONT_FAMILY=monospace\nFONT_SIZE=14\n",
            "FONT_FAMILY=monospace\nFONT_FAMILY=other\nFONT_SIZE=14\n",
            "FONT_FAMILY=''\nFONT_SIZE=14\n",
            "FONT_FAMILY=\\ \\ \nFONT_SIZE=14\n",
            "FONT_FAMILY=monospace\nFONT_SIZE=0\n",
            "FONT_FAMILY=monospace\nFONT_SIZE=-5\n",
            "FONT_FAMILY=monospace\nFONT_SIZE=abc\n",
            f"FONT_FAMILY={'a' * 129}\nFONT_SIZE=14\n",
            "FONT_FAMILY=$'foo\\nbar'\nFONT_SIZE=14\n",
        )
        for text in malicious:
            with self.subTest(text=text):
                self.state_file.write_text(text, encoding="utf-8")
                self.assertEqual(self.request("get", list(THEME_IDS), catalog_revision=rev)["status"], "preferences_invalid")
                self.assertFalse(marker.exists())

        self.state_file.unlink()
        self.state_file.symlink_to("/etc/passwd")
        self.assertEqual(self.request("get", list(THEME_IDS), catalog_revision=rev)["status"], "preferences_invalid")
        self.state_file.unlink()

        self.state_file.write_bytes(b"# " + b"x" * (theme_ctl.MAX_STATE_BYTES + 1))
        self.assertEqual(self.request("get", list(THEME_IDS), catalog_revision=rev)["status"], "preferences_too_large")

        payload = {"version": 4, "request_id": "env-test", "op": "get", "catalog_revision": rev, "ids": list(THEME_IDS)}
        proc = subprocess.run(
            [sys.executable, "-B", str(CONTROLLER), "settings-protocol"],
            input=json.dumps(payload).encode("ascii"),
            capture_output=True, check=True,
            env={**os.environ, "HOME": str(self.home), "HAKUSPACE_THEME_STATE_FILE": "/dev/null"},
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
