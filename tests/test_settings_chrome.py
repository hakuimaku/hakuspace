"""Mount actual content hosts and exercise the isolated Chrome owner."""

import fcntl
import json
import os
import secrets
import signal
import tempfile
import unittest
from pathlib import Path
from urllib.parse import quote

from test_settings_owner import QualificationFixture
from test_settings_runtime import tools_available

CLOCK, TITLE, TRASH, DEVICES = (
    "shell.topbar.clock", "shell.topbar.windowTitle", "shell.dock.showTrash", "shell.dock.showDevices"
)
MOUNTS = [{"target": name, "percent": 10} for name in ("/", "/home", "/boot/efi", "/media/fixture-a", "/media/fixture-b")]


class ChromeFixture(QualificationFixture):
    def __init__(self, *args, grant_delay=0, **kwargs):
        super().__init__(*args, **kwargs)
        self.grant_delay = grant_delay

    def prepare(self):
        super().prepare()
        shell = self.shell / "shell.qml"
        shell.write_text(shell.read_text().replace('import "services"', 'import "services"\nimport "components" as Components')
                         .replace("qualification: true", f"qualification: true\n            chromeQualification: true\n            fixtureGrantDelay: {self.grant_delay}")
                         .replace("ShellRoot {", """ShellRoot {
    property bool mountHosts: true
    Variants {
        model: mountHosts ? Quickshell.screens : []
        Components.TopBar {}
    }
    Variants {
        model: mountHosts ? Quickshell.screens : []
        Components.LeftBar {}
    }
    Variants {
        model: mountHosts ? Quickshell.screens : []
        Components.Taskbar {}
    }
    Variants {
        model: mountHosts ? Quickshell.screens : []
        Components.DockBar {}
    }""")
                         .replace('target: "settingsFixture"', '''target: "settingsFixture"
        function chromeLayout(bottom: bool, dock: bool) {
            AppState.taskbarManualState = bottom
            AppState.dockbarManualState = dock
        }
        function chromeMounts(data: string): string { SysStats.fixtureMounts = JSON.parse(decodeURIComponent(data)); return JSON.stringify(SysStats.mounts) }
        function chromeDraft(section: string, key: string, data: string) {
            ShellSettingsStore.setValue(section, key, JSON.parse(data))
        }
        function chromeHosts(mounted: bool) { mountHosts = mounted }
        function chromeTransition(active: bool) { BarTransitionState.phase = active ? "moving" : "idle" }'''))
        stats = self.shell / "services/SysStats.qml"
        stats.write_text(stats.read_text().replace("    property var mounts: []",
                         "    property var fixtureMounts: []\n    property var mounts: fixtureMounts")
                         .replace("root.mounts =", "root.fixtureActualMounts =")
                         .replace("    property var fixtureMounts:", "    property var fixtureActualMounts: []\n    property var fixtureMounts:"))
        self.env["HAKUSPACE_REDUCED_MOTION"] = "1"
        self.calls = self.area / "operational-calls"
        helpers = self.home / ".local/bin"
        self.env["PATH"] = str(helpers) + ":/usr/bin:/bin"
        self.env["CHROME_OPERATIONAL_CALLS"] = str(self.calls)
        for name in ("gio", "mount", "umount", "timedatectl", "pinned_apps_ctl.py"):
            helper = helpers / name
            helper.write_text('''#!/bin/sh
if [ "${0##*/}" = pinned_apps_ctl.py ] && [ "$1" = list ]; then
    printf '[]\n'
    exit 0
fi
printf '%s\n' "${0##*/}" >> "$CHROME_OPERATIONAL_CALLS"
exit 1
''')
            helper.chmod(0o700)

    def activate(self):
        values = self.defaults()
        values["sound"]["enabled"] = False
        for section, key in (name.split(".")[1:] for name in (CLOCK, TITLE, TRASH, DEVICES)):
            values[section][key] = True
        self.publish(values)
        self.start_shell()
        self.wait_state(lambda state: state["compositorReady"] and state["daemon"] == "stopped", "Chrome without Sound")
        self.call("chromeLayout", "false", "true")
        self.call("chromeMounts", quote(json.dumps(MOUNTS), safe=""))
        self.activate_owner(chrome=True)

    def domain(self, ids, op="get"):
        request = {"version": 6, "op": op}
        if op == "get":
            request.update(domain="chrome", ids=list(ids))
        return self.read_protocol(request)

    def observe(self, name, value):
        def verified():
            response = self.domain((name,))
            row, = response.get("settings", [{}])
            return row if row.get("effective") == {"status": "verified", "reason": "configured_consumer", "value": value} else None
        return self.wait_for(verified, f"{name} configured policy {value}")


@unittest.skipUnless(tools_available(), "Chrome qualification requires private Niri and Quickshell")
class ChromeTests(unittest.TestCase):
    def fixture(self, mode="source", *, grant_delay=0):
        area = self.enterContext(tempfile.TemporaryDirectory(prefix="hikai-chrome-"))
        fixture = self.enterContext(ChromeFixture(Path(area), mode=mode, grant_delay=grant_delay))
        fixture.activate()
        return fixture

    def test_actual_hosts_and_empty_model(self):
        fixture = self.fixture()
        self.assertNotIn("chrome", fixture.domain((), "capabilities")["domains"])
        self.assertEqual(fixture.domain((), "discover")["domains"]["chrome"], [CLOCK, TITLE, TRASH, DEVICES])
        values = json.loads(fixture.preferences.read_bytes())
        layout_rows = []
        for edge, taskbar, host in (("top", False, "top"), ("left", False, "left"), ("top", True, "bottom")):
            for visibility in ("always", "autohide"):
                with self.subTest(host=host, visibility=visibility):
                    values["chrome"].update(statusEdge=edge, barVisibilityMode=visibility)
                    values["dock"]["visibilityMode"] = visibility
                    fixture.call("chromeLayout", str(taskbar).lower(), "true")
                    revision = fixture.publish(values)
                    fixture.call("reload")
                    fixture.wait_state(lambda state: state["revision"] == revision, "updated layout preferences")
                    for setting in (CLOCK, TITLE, TRASH, DEVICES):
                        row = fixture.observe(setting, True)
                        consumer, = row["observed"]["consumer"]
                        expected_host = host if setting in (CLOCK, TITLE) or taskbar else "dock"
                        self.assertEqual(consumer["host"], expected_host)
                        layout_rows.append({"setting": setting, "visibility_mode": visibility, **consumer})
                        if setting == DEVICES:
                            self.assertEqual((consumer["eligible"], consumer["count"]), (2, 2))
        fixture.call("chromeMounts", quote(json.dumps([{"target": "/"}]), safe=""))
        row = fixture.observe(DEVICES, True)
        self.assertEqual(row["observed"]["consumer"][0]["count"], 0)
        layout_rows.append({"setting": DEVICES, "fixture": "empty", **row["observed"]["consumer"][0]})
        values["dock"]["showDevices"] = False
        revision = fixture.publish(values)
        fixture.call("reload")
        fixture.wait_state(lambda state: state["revision"] == revision, "disabled empty model")
        disabled = fixture.observe(DEVICES, False)["observed"]["consumer"][0]
        self.assertEqual((disabled["eligible"], disabled["count"]), (0, 0))
        layout_rows.append({"setting": DEVICES, "fixture": "empty-disabled", **disabled})
        if report := os.environ.get("CHROME_LAYOUT_EVIDENCE"):
            Path(report).write_text(json.dumps(layout_rows, indent=2) + "\n")
        fixture.call("chromeHosts", "false")
        fixture.wait_for(lambda: fixture.domain((DEVICES,))["settings"][0]["effective"]["reason"] == "consumer_absent",
                         "removed host no longer verifies")

    def test_authorized_writes_and_guard(self):
        for mode in ("source", "copy", "symlink"):
            with self.subTest(mode=mode):
                fixture = self.fixture(mode)
                expected = json.loads(fixture.preferences.read_bytes())
                mountinfo = Path("/proc/self/mountinfo").read_bytes()
                fixture.draft("hover", not expected["sound"]["hover"])
                for name in (CLOCK, TITLE, TRASH, DEVICES):
                    _, section, key = name.split(".")
                    fixture.observe(name, True)
                    for invalid in (0, 1, "true", None):
                        self.assertEqual(fixture.request("preview", setting=name, target=invalid, channel="qualified_tty")["status"],
                                         "invalid_target")
                    for value in (False, True):
                        preview = fixture.request("preview", setting=name, target=value, channel="qualified_tty")
                        self.assertEqual(preview["status"], "ok", preview)
                        operation = preview["operation"]["operation"]
                        self.assertEqual(fixture.request("commit", operation=operation)["status"], "confirmation_required")
                        self.assertEqual(fixture.request("authorize", operation=operation, decision="approve",
                                         challenge=preview["preview"]["challenge"])["status"], "ok")
                        self.assertEqual(fixture.request("commit", operation=operation)["status"], "ok")
                        observed = fixture.observe(name, value)
                        expected[section][key] = value
                        self.assertEqual(json.loads(fixture.preferences.read_bytes()), expected)
                        if name == DEVICES:
                            self.assertEqual(observed["observed"]["consumer"][0]["count"], 2 if value else 0)
                        inode = fixture.preferences.stat().st_ino
                        fixture.request("commit", operation=operation)
                        self.assertEqual(fixture.preferences.stat().st_ino, inode)
                self.assertFalse(fixture.calls.exists())
                self.assertEqual(Path("/proc/self/mountinfo").read_bytes(), mountinfo)
                state = json.loads(fixture.call("state"))
                self.assertNotEqual(state["active"]["hover"], state["saved"]["hover"])
                self.assertEqual(state["daemon"], "stopped")
                fixture.call("chromeDraft", "chrome", "statusEdge", '"left"')
                self.assertEqual(fixture.domain((CLOCK,))["settings"][0]["effective"]["reason"], "draft_active")

    def test_rejects_forgery_stale_document_and_missing_host(self):
        fixture = self.fixture()
        for name in (CLOCK, TITLE, TRASH, DEVICES):
            with self.subTest(name=name):
                fields = {"setting": name, "target": False, "channel": "qualified_tty"}
                revision = fixture.revision()
                denied = fixture.request("preview", authority="0" * 32, **fields)
                self.assertEqual(denied["status"], "qualification_disabled")
                fixture.activate_owner()
                self.assertEqual(fixture.request("preview", **fields)["status"], "unsupported_setting")
                fixture.activate_owner(chrome=True)
                _, section, key = name.split(".")
                fixture.call("chromeDraft", section, key, "false")
                self.assertEqual(fixture.request("preview", **fields)["status"], "runtime_ineligible")
                fixture.call("discard")
                fixture.call("chromeTransition", "true")
                self.assertEqual(fixture.domain((name,))["settings"][0]["effective"]["reason"], "chrome_unsettled")
                self.assertEqual(fixture.request("preview", **fields)["status"], "runtime_ineligible")
                fixture.call("chromeTransition", "false")
                row = fixture.request("preview", **fields)
                self.assertEqual(row["status"], "ok", row)
                operation = row["operation"]["operation"]
                authorized = {"operation": operation, "decision": "approve", "challenge": row["preview"]["challenge"]}
                self.assertEqual(fixture.request("authorize", **(authorized | {"challenge": "0" * 32}))["status"],
                                 "confirmation_mismatch")
                self.assertEqual(fixture.request("authorize", **authorized)["status"], "ok")
                self.assertEqual(fixture.request("authorize", **authorized)["status"], "approval_consumed")
                self.assertEqual(fixture.revision(), revision)
                document = json.loads(fixture.preferences.read_bytes())
                document["appearance"]["baseRadius"] = (document["appearance"]["baseRadius"] + 1) % 24
                changed = fixture.publish(document)
                fixture.call("reload")
                fixture.wait_state(lambda state: state["revision"] == changed, "changed document revision")
                self.assertEqual(fixture.request("commit", operation=operation)["operation"]["reason"], "stale_revision")
                self.assertEqual(json.loads(fixture.preferences.read_bytes()), document)


    def test_expired_guard_worker_loss_and_wrong_session(self):
        for setting in (CLOCK, TITLE, TRASH, DEVICES):
            with self.subTest(setting=setting):
                fixture = self.fixture(grant_delay=1800)
                original = fixture.revision()

                def preview():
                    response = fixture.request("preview", setting=setting, target=False, channel="qualified_tty")
                    self.assertEqual(response["status"], "ok", response)
                    return response["operation"]["operation"], response["preview"]["challenge"]

                def approve(operation, challenge):
                    reply = fixture.request("authorize", operation=operation, challenge=challenge, decision="approve")
                    return reply

                def terminal(operation):
                    def finished():
                        row = fixture.request("status", operation=operation)
                        return row if row.get("operation", {}).get("phase") == "terminal" else None

                    return fixture.wait_for(finished, "terminal Chrome journal")

                operation, challenge = preview()
                self.assertEqual(approve(secrets.token_hex(16), challenge)["status"], "unknown_operation")
                journal = fixture.journal / (operation + ".json")
                record = json.loads(journal.read_text())
                record["expires_ms"] = 1
                journal.write_text(json.dumps(record))
                self.assertEqual(terminal(operation)["operation"]["reason"], "preview_expired")

                operation, challenge = preview()
                self.assertEqual(approve(operation, challenge)["status"], "ok")
                fixture.request("commit", operation=operation)
                fixture.wait_state(lambda state: state["awaitingGrant"], "Chrome owner awaits grant")
                descriptor = os.open(fixture.preferences.parent, os.O_RDONLY | os.O_DIRECTORY)
                try:
                    with self.assertRaises(BlockingIOError):
                        fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
                finally:
                    os.close(descriptor)
                self.assertEqual(terminal(operation)["operation"]["reason"], "guard_expired")
                fixture.wait_state(lambda state: not state["guard"], "expired Chrome guard released")

                operation, challenge = preview()
                self.assertEqual(approve(operation, challenge)["status"], "ok")
                fixture.request("commit", operation=operation)
                state = fixture.wait_state(lambda state: state["awaitingGrant"] and state["commitWorker"], "prepared Chrome worker")
                os.kill(state["commitWorker"], signal.SIGKILL)
                fixture.wait_state(lambda state: not state["guard"], "killed worker guard released")
                answer = terminal(operation)
                self.assertIn(answer["operation"]["outcome"], ("rejected", "publication_uncertain"))
                self.assertEqual(answer["observation"]["runtime"], "unverified")
                self.assertEqual(fixture.revision(), original)

                operation, challenge = preview()
                self.assertEqual(approve(operation, challenge)["status"], "ok")
                fixture.stop_shell()
                fixture.start_shell()
                self.assertEqual(fixture.request("commit", operation=operation)["status"], "session_changed")
                self.assertEqual(fixture.revision(), original)
