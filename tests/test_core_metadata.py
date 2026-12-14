import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("core_metadata", ROOT / "scripts/core_metadata.py")
metadata = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(metadata)

HEADER = (
    b"# HAKU-DESC: Provides a test controller.\n"
    b'# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"test"}\n'
    b"# HAKU-TAGS: alpha, beta\n"
)


class HeaderTests(unittest.TestCase):
    def test_allowed_prologues(self):
        for prologue in (
            b"", b"#!/usr/bin/env python3\n", b"# coding: latin-1\n",
            b"#!/usr/bin/env python3\n# coding: latin-1\n", b"# Copyright\n# coding: latin-1\n",
            b"\xef\xbb\xbf", b"\xef\xbb\xbf# coding: utf-8\n",
        ):
            with self.subTest(prologue=prologue):
                header = metadata.parse_header(prologue + HEADER, python=True, expected_scope="shared")
                self.assertEqual(header["tags"], ["alpha", "beta"])
        self.assertEqual(metadata.parse_header(HEADER.replace(b"\n", b"\r\n"))["v"], 1)

    def test_invalid_headers(self):
        for label, prefix in {
            "missing": b"print(1)\n",
            "wrong position": b"# other comment\n" + HEADER,
            "wrong version": HEADER.replace(b'"v":1', b'"v":2'),
            "boolean version": HEADER.replace(b'"v":1', b'"v":true'),
            "invalid JSON": HEADER.replace(b'"v":1', b'"v":'),
            "duplicate JSON field": HEADER.replace(b'"v":1', b'"v":1,"v":1'),
            "duplicate line": HEADER + b"# HAKU-TAGS: alpha\n",
            "unknown line": HEADER + b"# HAKU-OTHER: alpha\n",
            "wrong scope": HEADER.replace(b'"shared"', b'"hikai"'),
            "bad role": HEADER.replace(b'"controller"', b'"widget"'),
            "bad tags": HEADER.replace(b"alpha, beta", b"alpha, alpha"),
            "extra property": HEADER.replace(b'"v":1', b'"v":1,"extra":0'),
            "oversize": b"#!" + b"/" * metadata.HEADER_BYTES + b"\n" + HEADER,
            "unterminated": HEADER.rstrip(b"\n"),
        }.items():
            with self.subTest(label=label), self.assertRaises(ValueError):
                metadata.parse_header(prefix, expected_scope="shared")

    def test_reader_limits_and_rejects_special_files(self):
        with tempfile.TemporaryDirectory() as work:
            path = Path(work) / "large.sh"
            path.write_bytes(HEADER + b"# normal comment\n" * metadata.READ_BYTES)
            self.assertEqual(len(metadata.read_header(path)), metadata.READ_BYTES)
            pipe = Path(work) / "fifo.sh"
            os.mkfifo(pipe)
            with self.assertRaisesRegex(ValueError, "regular file"):
                metadata.read_header(pipe)

    def test_duplicate_basename_and_stale_destination(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            source = root / "shared/test.sh"
            collision = root / "hikai/test.sh"
            target = root / "bin/test.sh"
            for path in (source, collision, target):
                path.parent.mkdir()
            source.write_bytes(HEADER)
            collision.write_bytes(HEADER.replace(b'"shared"', b'"hikai"'))
            target.write_bytes(b"#!/usr/bin/env bash\n")
            result = metadata.validate_catalog([source, collision], root, target.parent)
            self.assertTrue(any("basename collision" in item for item in result), result)
            self.assertTrue(any(str(target) in item for item in result), result)
            target.write_bytes(HEADER.replace(b"alpha, beta", b"alpha"))
            self.assertIn("deployed metadata differs", metadata.validate_catalog([source], root, target.parent)[0])
            target.unlink()
            self.assertIn("No such file", metadata.validate_catalog([source], root, target.parent)[0])


class DeploymentTests(unittest.TestCase):
    def test_deployment_retains_all_source_metadata(self):
        command = 'source "$HAKU_DIR/scripts/variables.sh"; registry_core_files'
        result = subprocess.run(["bash", "-c", command], env={**os.environ, "HAKU_DIR": str(ROOT)},
                                check=True, stdout=subprocess.PIPE)
        sources = [Path(os.fsdecode(name)) for name in result.stdout.split(b"\0") if name]
        core = ROOT / "src/core"
        self.assertEqual(metadata.validate_catalog(sources, core), [])
        with tempfile.TemporaryDirectory() as work:
            fixture = Path(work)
            repo = fixture / "repo"
            shutil.copytree(ROOT / "scripts", repo / "scripts", ignore=shutil.ignore_patterns("__pycache__"))
            isolated_core = repo / "src/core"
            isolated_core.mkdir(parents=True)
            shutil.copy2(core / metadata.CATALOG_NAME, isolated_core)
            isolated_sources = []
            for source in sources:
                isolated = isolated_core / source.relative_to(core)
                isolated.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, isolated)
                isolated_sources.append(isolated)
            for mode in ("copy", "symlink"):
                with self.subTest(mode=mode):
                    bin_dir = fixture / mode / "bin"
                    home = fixture / mode / "home"
                    home.mkdir(parents=True)
                    result = subprocess.run(
                        ["bash", str(repo / "scripts/core.sh"), "--mode", mode],
                        env={"PATH": os.environ["PATH"], "HOME": str(home), "HAKU_DIR": str(repo),
                             "XDG_STATE_HOME": str(home / "state"), "HAKU_BIN_DIR": str(bin_dir)},
                        text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                    )
                    self.assertEqual(result.returncode, 0, result.stdout)
                    self.assertEqual(metadata.validate_catalog(isolated_sources, isolated_core, bin_dir), [])
                    self.assertEqual({path.name for path in bin_dir.iterdir()},
                                     {path.name for path in sources} | {metadata.CATALOG_NAME})
                    manifest = json.loads((bin_dir / metadata.CATALOG_NAME).read_text())
                    self.assertEqual(manifest, metadata.deployed_catalog(
                        metadata.source_catalog(isolated_sources, isolated_core), isolated_core, bin_dir, mode,
                    ))
                    for source in isolated_sources:
                        deployed = bin_dir / source.name
                        self.assertEqual(deployed.is_symlink(), mode == "symlink")
                        self.assertEqual(deployed.read_bytes(), source.read_bytes())

    def test_manifest_refuses_stale_script_and_wrong_target(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            folder = root / "src/core/shared"
            folder.mkdir(parents=True)
            source = folder / "entry.sh"
            source.write_bytes(HEADER + b"printf foo\n")
            bin_dir = root / "bin"
            bin_dir.mkdir()
            dest = bin_dir / source.name
            catalog = metadata.source_catalog([source], folder.parent)
            dest.write_bytes(source.read_bytes().replace(b"alpha, beta", b"alpha"))
            with self.assertRaisesRegex(ValueError, "prefix differs"):
                metadata.deployed_catalog(catalog, folder.parent, bin_dir, "copy")
            dest.unlink()
            other = root / "other.sh"
            shutil.copyfile(source, other)
            dest.symlink_to(other)
            with self.assertRaisesRegex(ValueError, "invalid deployed symlink"):
                metadata.deployed_catalog(catalog, folder.parent, bin_dir, "symlink")


if __name__ == "__main__":
    unittest.main()
