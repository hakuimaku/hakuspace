"""Exercise native Hikai Settings confirmation with real Wayland keyboard input."""

import json
import os
import signal
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from test_settings_owner import QualificationFixture
from test_settings_runtime import ROOT, tools_available


class NativeAgentFixture(QualificationFixture):
    def __exit__(self, *exc):
        try:
            super().__exit__(*exc)
        finally:
            if hasattr(self, "keyboard"):
                self.keyboard.stdin.close()

    def prepare(self):
        super().prepare()
        tensey = Path(os.environ["TENSEY_TEST_ROOT"]).resolve(strict=True)
        self.env.update(HAKUSPACE_SETTINGS_QUALIFICATION=self.authority, TENSEY_HAKUSPACE_SOURCE=str(self.provider.parents[1]),
                        HAKUSPACE_TEST_TENSEY=str(tensey))
        shell = self.shell / "shell.qml"
        text = shell.read_text()
        text = text.replace('import "ipc" as Ipc', 'import "ipc" as Ipc\nimport "components/agent" as Agent\nimport QtQuick.Window')
        text = text.replace('    IpcHandler {', '''
    property bool agentActive: true
    FloatingWindow {
        id: agentWindow
        visible: agentActive
        implicitWidth: 900
        implicitHeight: 600
        title: "Hikai Settings confirmation fixture"
        Agent.AgentSurface { anchors.fill: parent; panelActive: agentActive }
    }
    Component.onCompleted: {
        AgentService.repoPath = Quickshell.env("HAKUSPACE_TEST_TENSEY")
        AgentService.mode = "agent"
        AgentService.selectedModel = "fast"
        AgentService.selectedLevel = "low"
        AgentService.models = [{id: "fast", installed: true, label: "Fixture Fast"}]
        AgentService.phase = "ready"
    }
    IpcHandler {
        target: "agentConfirmationFixture"
        function ask(prompt: string): bool { return AgentService.sendPrompt(prompt) }
        function visibility(visible: bool) { agentActive = visible }
        function fake(line: string) { AgentService._handleAskEvent(line) }
        function stopAsk(): bool { return AgentService.cancel() }
        function state(): string {
            return JSON.stringify({preview: AgentService.settingsPreview, phase: AgentService.phase,
                 focus: agentWindow.contentItem.Window.activeFocusItem?.objectName || "",
                 process: AgentService.settingsProc.processId, recovering: AgentService._settingsRecovering,
                 result: AgentService.fixtureResult, message: AgentService.statusMessage})
        }
    }
    IpcHandler {''', 1)
        shell.write_text(text)
        service = self.shell / "services/AgentService.qml"
        source = service.read_text().replace('    property var settingsPreview: null',
                                             '    property var settingsPreview: null\n    property var fixtureResult: null')
        source = source.replace('        const response = exitCode === 0 && exitStatus === 0 ? _settingsResult : null',
                                '        const response = exitCode === 0 && exitStatus === 0 ? _settingsResult : null\n'
                                '        if (response?.result) fixtureResult = response.result')
        source = source.replace('        _appendMessage("user", trimmed)',
                                '        fixtureResult = null\n        _appendMessage("user", trimmed)')
        service.write_text(source)

    def native_call(self, action, *args):
        return subprocess.run(["/usr/bin/quickshell", "ipc", "--pid", str(self.session.pid), "call",
                               "agentConfirmationFixture", action, *args], env=self.env,
                              capture_output=True, check=True, text=True, timeout=2).stdout.strip()

    def native_state(self):
        return json.loads(self.native_call("state"))

    def begin(self, prompt):
        assert self.native_call("ask", prompt) == "true"
        return self.wait_for(lambda: self.native_state().get("preview"), "owner preview displayed")

    def key(self, code, repeat=1):
        script = self.root / "tests/support/fixtures/wayland_keyboard.py"
        if not hasattr(self, "keyboard"):
            self.keyboard = subprocess.Popen([sys.executable, "-B", str(script)], env=self.env,
                                             stdin=subprocess.PIPE, stdout=subprocess.DEVNULL,
                                             start_new_session=True, text=True)
            self.processes.append(self.keyboard)
        self.keyboard.stdin.write(f"hold {code} 35\n" * repeat)
        self.keyboard.stdin.flush()

    def finish(self):
        state = self.wait_for(lambda: (state if (state := self.native_state())["phase"] == "ready" else None),
                              "native confirmation finished", timeout=7)
        return state

    def approve(self):
        self.wait_for(lambda: self.native_state()["focus"] == "agent-settings-cancel", "Cancel receives initial focus")
        self.key(15)
        self.wait_for(lambda: self.native_state()["focus"] == "agent-settings-apply", "native focus moved to Apply")
        self.key(28, repeat=2)


@unittest.skipUnless(os.environ.get("TENSEY_TEST_ROOT") and tools_available(), "paired native fixture is required")
class NativeAgentSettingsTests(unittest.TestCase):
    def fixture(self):
        directory = self.enterContext(tempfile.TemporaryDirectory(prefix="hikai-native-"))
        fixture = self.enterContext(NativeAgentFixture(Path(directory), root=ROOT))
        fixture.activate()
        return fixture

    def test_native_apply_decline_panel_close_and_fake_model_approval(self):
        fixture = self.fixture()
        expected = fixture.defaults()
        for prompt, key, value in (("Set Hikai sound effects volume to 37%.", "volume", 37),
                                   ("Tắt âm thanh hover của Hikai.", "hover", False),
                                   ("Disable Hikai control sounds.", "controls", False),
                                   ("shell.sound.volume=0", "volume", 0),
                                   ("shell.sound.volume=100", "volume", 100),
                                   ("shell.sound.controls=true", "controls", True),
                                   ("shell.sound.hover=true", "hover", True)):
            with self.subTest(prompt=prompt):
                preview = fixture.begin(prompt)
                before = fixture.revision()
                self.assertEqual(preview["target"], value)
                self.assertEqual(preview["setting"], "shell.sound." + key)
                self.assertNotIn("client", preview)
                self.assertNotIn("challenge", preview)
                fixture.native_call("fake", json.dumps({"api_version": "1", "event": "approve",
                                                        "operation": preview["operation"]}))
                self.assertEqual(fixture.revision(), before)
                fixture.approve()
                status = fixture.finish()
                self.assertEqual(status["result"]["outcome"], "persisted_verified", status)
                expected["sound"][key] = value
                self.assertEqual(json.loads(fixture.preferences.read_text()), expected)
        before = fixture.revision()
        fixture.begin("shell.sound.volume=100")
        fixture.approve()
        self.assertEqual(fixture.finish()["result"]["outcome"], "authorized_noop")
        fixture.begin("shell.sound.volume=37")
        fixture.wait_for(lambda: fixture.native_state()["focus"] == "agent-settings-cancel", "Cancel focused")
        fixture.key(28)
        self.assertEqual(fixture.finish()["result"]["outcome"], "cancelled")
        fixture.begin("shell.sound.volume=37")
        fixture.native_call("visibility", "false")
        self.assertEqual(fixture.finish()["result"]["outcome"], "cancelled")
        self.assertEqual(fixture.revision(), before)

    def test_native_client_failure_after_publication_calls_read_only_recovery(self):
        fixture = self.fixture()
        fixture.call("watch", "false")
        before = fixture.revision()
        fixture.begin("shell.sound.volume=37")
        client = fixture.native_state()["process"]
        fixture.approve()
        fixture.wait_for(lambda: fixture.revision() != before, "publication occurred")
        published = fixture.preferences.stat().st_ino
        os.kill(client, signal.SIGKILL)
        fixture.wait_for(lambda: fixture.native_state()["recovering"], "read-only recovery process")
        fixture.call("reload")
        state = fixture.finish()
        self.assertEqual(state["result"]["outcome"], "persisted_verified", state)
        self.assertEqual(fixture.preferences.stat().st_ino, published)

    def test_native_invalid_target_drafts_stale_revision_and_timeout(self):
        fixture = self.fixture()
        before = fixture.revision()
        for prompt in ("Set system audio volume to 37%", "shell.sound.volume=101",
                       "How could I turn off Hikai hover sounds?"):
            self.assertEqual(fixture.native_call("ask", prompt), "true")
            status = fixture.finish()
            self.assertIsNone(status["preview"])
            self.assertEqual(status["result"]["outcome"], "rejected")
        fixture.draft("volume", 42)
        self.assertEqual(fixture.native_call("ask", "shell.sound.volume=37"), "true")
        self.assertEqual(fixture.finish()["result"]["reason"], "runtime_ineligible")
        fixture.call("discard")
        self.assertEqual(fixture.revision(), before)
        fixture.draft("hover", False)
        self.assertTrue(fixture.begin("shell.sound.volume=37")["unrelated_draft"])
        fixture.approve()
        self.assertEqual(fixture.finish()["result"]["outcome"], "persisted_verified")
        state = json.loads(fixture.call("state"))
        self.assertTrue(state["dirty"])
        self.assertIs(state["active"]["hover"], False)
        self.assertIs(state["saved"]["hover"], True)
        fixture.begin("shell.sound.volume=75")
        document = json.loads(fixture.preferences.read_text())
        document["sound"]["controls"] = False
        revision = fixture.publish(document)
        fixture.wait_state(lambda s: s["revision"] == revision and not s["pending"], "external revision accepted")
        fixture.approve()
        self.assertEqual(fixture.finish()["result"]["reason"], "stale_revision")
        self.assertEqual(fixture.revision(), revision)
        fixture.begin("shell.sound.volume=75")
        status = fixture.wait_for(lambda: (state if (state := fixture.native_state())["phase"] == "ready" else None),
                                  "native confirmation expiry", timeout=34)
        self.assertEqual(status["result"]["outcome"], "rejected")
        self.assertEqual(status["result"]["reason"], "preview_expired")
        self.assertEqual(fixture.revision(), revision)
