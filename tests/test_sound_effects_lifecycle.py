"""Exercise the real sound daemon and singleton in the isolated runtime fixture."""

import os
import signal
import tempfile
import time
import unittest
from pathlib import Path

from test_settings_runtime import RuntimeFixture, VOLUME, tools_available


class SoundFixture(RuntimeFixture):
    def prepare(self):
        super().prepare()
        self.starts = self.home / "sound-starts"
        worker = self.shell / "services/sound/hikai_sound_daemon.py"
        # Record starts in the test copy while keeping the actual daemon and its stdin protocol.
        source = worker.read_text()
        worker.write_text(source.replace('    sys.exit(main())', '    with open(os.path.join(os.environ["HOME"], "sound-starts"), "a") as starts:\n'
                                                             '        print(os.getpid(), file=starts)\n'
                                                             '    sys.exit(main())'))
        shell = self.shell / "shell.qml"
        shell.write_text(shell.read_text().replace('        function state(): string {', '''        function finishSoundFixture(code: int) {
            if (code === 0) Qt.quit()
            else { Qt.exit(code); throw new Error("intentional fixture failure") }
        }
        function state(): string {''').replace('daemon: SoundEffects.daemonState,', 'daemon: SoundEffects.daemonState, soundRetry: SoundEffects.restartTimer.running,'))

    def worker_pids(self):
        return [int(pid) for pid in self.starts.read_text().splitlines()] if self.starts.exists() else []


@unittest.skipUnless(tools_available(), "Quickshell, Labwc and Niri are required")
class SoundEffectsLifecycleTests(unittest.TestCase):
    def fixture(self):
        directory = self.enterContext(tempfile.TemporaryDirectory(prefix="hikai-sound-"))
        fixture = self.enterContext(SoundFixture(Path(directory)))
        fixture.publish(fixture.defaults())
        fixture.start_shell()
        fixture.wait_state(lambda s: s["daemon"] == "ready" and s["compositorReady"], "ready daemon and compositor")
        return fixture

    def effective(self, fixture, status):
        response = fixture.query((VOLUME,))
        self.assertEqual(response["settings"][0]["effective"]["status"], status, response)

    def assert_clean_exit(self, fixture, code):
        started = fixture.worker_pids()
        fixture.call("finishSoundFixture", str(code))
        self.assertEqual(fixture.session.wait(timeout=5), code)
        fixture.wait_for(lambda: all(not (Path("/proc") / str(pid)).exists() for pid in started), "sound child exit")
        self.assertEqual(fixture.worker_pids(), started)
        log = next(fixture.area.glob("quickshell-*.log")).read_text()
        self.assertNotRegex(log, r"SoundEffects\.qml.*(?:Unable to assign|TypeError|ReferenceError)")

    def test_normal_and_failed_exit_with_ready_worker(self):
        for code in (0, 1):
            with self.subTest(code=code):
                fixture = self.fixture()
                self.assertEqual(len(fixture.worker_pids()), 1)
                self.effective(fixture, "verified")
                self.assert_clean_exit(fixture, code)

    def test_disable_stops_child_and_runtime_is_inactive(self):
        fixture = self.fixture()
        pids = fixture.worker_pids()
        document = fixture.defaults()
        document["sound"]["enabled"] = False
        revision = fixture.publish(document)
        fixture.wait_state(lambda s: s["revision"] == revision and s["daemon"] == "stopped" and not s["pending"], "disabled sound")
        self.effective(fixture, "inactive")
        self.assertEqual(fixture.worker_pids(), pids)
        self.assert_clean_exit(fixture, 0)

    def test_restart_and_exit_with_retry_pending(self):
        fixture = self.fixture()
        first, = fixture.worker_pids()
        os.kill(first, signal.SIGKILL)
        fixture.wait_state(lambda s: s["daemon"] == "stopped" and s["soundRetry"], "retry scheduled")
        self.effective(fixture, "unavailable")
        fixture.wait_state(lambda s: s["daemon"] == "ready" and len(fixture.worker_pids()) == 2, "replacement sound child ready")
        self.effective(fixture, "verified")
        os.kill(fixture.worker_pids()[-1], signal.SIGKILL)
        fixture.wait_state(lambda s: s["soundRetry"], "second retry pending")
        self.assert_clean_exit(fixture, 1)
        time.sleep(0.55)
        self.assertEqual(len(fixture.worker_pids()), 2)


if __name__ == "__main__":
    unittest.main()
