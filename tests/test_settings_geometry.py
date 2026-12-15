"""Exercise mounted Geometry consumers and the attested owner on isolated Niri."""

import json
import tempfile
import unittest
from pathlib import Path

from test_settings_owner import QualificationFixture
from test_settings_runtime import tools_available


BASE, SCREEN, BORDER = "shell.appearance.baseRadius", "shell.roundedScreen.radius", "shell.roundedScreen.borderThickness"


class GeometryFixture(QualificationFixture):
    def prepare(self):
        super().prepare()
        shell = self.shell / "shell.qml"
        shell.write_text(shell.read_text().replace('import "services"', 'import "services"\nimport "components" as Components')
                         .replace("qualification: true", "qualification: true\n            geometryQualification: true")
                         .replace("ShellRoot {", """ShellRoot {
    Variants {
        model: Quickshell.screens
        Components.RoundedScreen {}
    }""")
                         .replace('target: "settingsFixture"', '''target: "settingsFixture"
        function geometryLayout(taskbar: bool) { AppState.taskbarManualState = taskbar }
        function geometryTransition(active: bool) { BarTransitionState.phase = active ? "moving" : "idle" }
        function geometryFrames(): string { return JSON.stringify(GeometrySettingsState.outputEvidence()) }
        function geometryDraft(section: string, key: string, json: string) {
            ShellSettingsStore.setValue(section, key, JSON.parse(json))
        }'''))
        self.env["HAKUSPACE_REDUCED_MOTION"] = "1"

    def activate(self):
        document = self.defaults()
        document["sound"]["enabled"] = False
        self.publish(document)
        self.start_shell()
        self.wait_state(lambda state: state["compositorReady"] and state["daemon"] == "stopped", "Niri without Sound")
        self.wait_for(lambda: json.loads(self.call("geometryFrames")), "mounted Geometry frames")
        self.activate_owner(geometry=True)

    def query(self, ids=(BASE, SCREEN), version=6, *, domain="geometry", op="get"):
        request = {"version": version, "op": op}
        if op == "get":
            request.update(ids=list(ids))
            if version == 6:
                request["domain"] = domain
        return self.read_protocol(request)

    def geometry_draft(self, section, key, value):
        self.call("geometryDraft", section, key, json.dumps(value))


@unittest.skipUnless(tools_available(), "Geometry qualification requires isolated Niri, Labwc and Quickshell")
class SettingsGeometryTests(unittest.TestCase):
    def fixture(self, mode="source"):
        path = self.enterContext(tempfile.TemporaryDirectory(prefix="hikai-geometry-"))
        fixture = self.enterContext(GeometryFixture(Path(path), mode=mode))
        fixture.activate()
        return fixture

    def verify(self, fixture, ident, value):
        def verified():
            response = fixture.query((ident,))
            if response.get("settings", [{}])[0].get("effective") == {
                    "status": "verified", "reason": "configured_consumer", "value": value}:
                return response

        return fixture.wait_for(verified, f"{ident} verified at {value}")

    def test_consumer_boundaries_and_single_output_reservations(self):
        fixture = self.fixture()
        capabilities = fixture.query(op="capabilities")
        self.assertEqual(capabilities["domains"]["geometry"], [BASE, SCREEN])
        self.assertEqual(len(capabilities["domains"]["sound"]), 5)
        self.assertEqual(fixture.query((BORDER,))["status"], "unsupported_setting")
        self.assertEqual(fixture.request("preview", setting=BORDER, target=3, channel="qualified_tty")["status"],
                         "unsupported_setting")
        original = fixture.defaults()
        original["sound"]["enabled"] = False
        for edge in ("top", "left", "bottom"):
            fixture.call("geometryLayout", str(edge == "bottom").lower())
            for border in (0, 3, 6):
                with self.subTest(edge=edge, border=border):
                    original["chrome"]["statusEdge"] = "left" if edge == "left" else "top"
                    original["appearance"]["baseRadius"] = 24 if border else 0
                    original["roundedScreen"].update(radius=24 if border else 0, borderThickness=border)
                    revision = fixture.publish(original)
                    fixture.call("reload")
                    fixture.wait_state(lambda state: state["revision"] == revision, "accepted Geometry settings")
                    sample = self.verify(fixture, BASE, original["appearance"]["baseRadius"])
                    self.assertEqual(sample["settings"][0]["observed"]["consumer"],
                                     [24, 32, 56, 96] if border else [0, 0, 0, 0])
                    sample = self.verify(fixture, SCREEN, original["roundedScreen"]["radius"])
                    frame, = sample["settings"][0]["observed"]["consumer"]
                    self.assertEqual(frame["edge"], edge)
                    self.assertEqual((frame["border"], frame["left_inset"], frame["right_inset"]), (border,) * 3)
                    self.assertEqual(frame["right"], [bool(border), border])
                    self.assertEqual(frame["horizontal"],
                                     [bool(border) and (edge != "top" or not frame["dock_zone"]), border, edge != "top"])
                    self.assertEqual(frame["mask"], 24 if border else 0)
                    self.assertIs(frame["visual"], bool(border))

    def test_mutation_preserves_unrelated_draft_and_fails_closed(self):
        for mode, ident, targets in (("source", BASE, (0, 24)), ("copy", SCREEN, (0, 24)), ("symlink", BASE, (9, 17))):
            with self.subTest(mode=mode):
                fixture = self.fixture(mode)
                section, key = ident.split(".")[1:]
                channel = "qualified_tty"
                expected = json.loads(fixture.preferences.read_bytes())
                fixture.draft("hover", not expected["sound"]["hover"])
                for value in (True, 1.5, "16", -1, 25):
                    self.assertEqual(fixture.request("preview", setting=ident, target=value, channel=channel)["status"],
                                     "invalid_target")
                fixture.activate_owner()
                self.assertEqual(fixture.request("preview", setting=ident, target=targets[0], channel=channel)["status"],
                                 "unsupported_setting")
                fixture.activate_owner(geometry=True)
                for value in targets:
                    before = fixture.revision()
                    preview = fixture.request("preview", setting=ident, target=value, channel=channel)
                    self.assertEqual(preview["status"], "ok", preview)
                    operation = preview["operation"]["operation"]
                    self.assertEqual(fixture.request("commit", operation=operation)["status"], "confirmation_required")
                    self.assertEqual(fixture.revision(), before)
                    self.assertEqual(fixture.request("authorize", operation=operation, decision="approve",
                                                     challenge=preview["preview"]["challenge"])["status"], "ok")
                    result = fixture.request("commit", operation=operation)
                    self.assertEqual(result["status"], "ok", result)
                    self.verify(fixture, ident, value)
                    expected[section][key] = value
                    self.assertEqual(json.loads(fixture.preferences.read_bytes()), expected)
                    inode = fixture.preferences.stat().st_ino
                    fixture.request("commit", operation=operation)
                    self.assertEqual(fixture.preferences.stat().st_ino, inode)
                state = json.loads(fixture.call("state"))
                self.assertNotEqual(state["active"]["hover"], state["saved"]["hover"])
                self.assertEqual(state["daemon"], "stopped")
                fixture.call("geometryTransition", "true")
                row, = fixture.query((ident,))["settings"]
                self.assertEqual(row["effective"], {"status": "unverified", "reason": "geometry_unsettled"})
                fixture.call("geometryTransition", "false")
                fixture.geometry_draft("chrome", "statusEdge", "left")
                row, = fixture.query((ident,))["settings"]
                self.assertEqual(row["effective"], {"status": "unverified", "reason": "draft_active"})
                self.assertNotEqual(fixture.request("preview", setting=ident, target=3, channel=channel)["status"], "ok")
