import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SETTINGS = Path("hakucfg/hikai/hikai-shell.json")
WIDGET = Path(".local/bin/haku.sh")


class ReleaseMigrationTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.home = Path(temporary.name)
        self.backup = self.home / ".backup/Backup_upgrade"
        self.env = {"HOME": str(self.home), "PATH": os.environ["PATH"], "BACKUP_DIR": str(self.backup)}
        self.settings = self.home / SETTINGS
        self.widget = self.home / WIDGET
        self.settings.parent.mkdir(parents=True)
        self.widget.parent.mkdir(parents=True)

    def migrate(self, *args, code=0):
        result = subprocess.run(["bash", str(ROOT / "scripts/migrate.sh"), *args],
                                env=self.env, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, code, result.stdout + result.stderr)
        return result.stdout

    def test_upgrade_removes_owned_widget_and_leaves_hikai_settings_to_hikai(self):
        baseline = '{"version": 12, "topbar": {"clock": false}}\n'
        self.settings.write_text(baseline)
        old_target = ROOT / "src/core/facade/haku.sh"
        self.widget.symlink_to(old_target)

        self.migrate("--plan")
        self.assertFalse(self.backup.exists())
        self.assertTrue(self.widget.is_symlink())
        self.migrate("--apply")
        self.migrate("--audit", code=3)
        self.migrate("--complete")
        self.migrate("--audit")
        self.assertFalse(self.widget.is_symlink())
        self.assertEqual((self.backup / WIDGET).readlink(), old_target)
        state = json.loads(self.migrate("--status"))
        self.assertEqual(state["steps"]["v27.01-widget-cleanup"]["status"], "applied")
        self.assertEqual(self.settings.read_text(), baseline)
        self.assertFalse((self.backup / SETTINGS).exists())

    def test_old_target_and_custom_widget_are_preserved(self):
        old_target = ROOT / "src/core/facade/haku.sh"
        self.widget.symlink_to(old_target)
        self.migrate("--apply", "--to", "v26.12-1")
        self.migrate("--complete", "--to", "v26.12-1")
        self.assertEqual(self.widget.readlink(), old_target)
        self.widget.unlink()
        self.widget.write_text("#!/bin/sh\n# Customized\n")
        self.migrate("--apply")
        self.migrate("--complete")
        state = json.loads(self.migrate("--status"))
        self.assertEqual(state["source_version"], "v26.12-1")
        self.assertEqual(state["steps"]["v27.01-widget-cleanup"]["status"], "skipped")
        self.assertEqual(self.widget.read_text(), "#!/bin/sh\n# Customized\n")
        self.assertFalse((self.backup / WIDGET).exists())

    def test_conflicting_backup_leaves_owned_widget_in_place(self):
        old_target = ROOT / "src/core/facade/haku.sh"
        self.widget.symlink_to(old_target)
        backup_widget = self.backup / WIDGET
        backup_widget.parent.mkdir(parents=True)
        backup_widget.write_text("previous backup")
        self.migrate("--apply", code=1)
        self.assertEqual(self.widget.readlink(), old_target)
        self.assertEqual(backup_widget.read_text(), "previous backup")

    def test_remaining_owned_widget_blocks_finalization(self):
        old_target = ROOT / "src/core/facade/haku.sh"
        self.migrate("--apply")
        self.widget.symlink_to(old_target)
        self.migrate("--audit", code=1)
        self.migrate("--complete", code=1)
        self.assertEqual(self.widget.readlink(), old_target)
        self.migrate("--apply")
        self.migrate("--complete")
        self.migrate("--audit")
