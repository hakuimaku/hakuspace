"""Isolated checks for visual preferences and actual Hikai consumers."""

import fcntl
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

from test_settings_owner import QualificationFixture
from test_settings_runtime import tools_available

LIFT = "shell.dock.hoverLift"
SCALE = "shell.dock.hoverScale"
TAB = "shell.chrome.hakuMenuTabStyle"
ACTION = "shell.chrome.actionLayerAnimation"
IDS = (LIFT, SCALE, TAB)


class VisualFixture(QualificationFixture):
    def __init__(self, *args, grant_delay=0, **kwargs):
        super().__init__(*args, **kwargs)
        self.grant_delay=grant_delay

    def prepare(self):
        super().prepare()
        source = self.root / "src/home/.config/quickshell/hakuspace"
        for folder in ("modules", "assets"):
            shutil.copytree(source / folder, self.shell / folder, dirs_exist_ok=True)
        shell = self.shell / "shell.qml"
        text = shell.read_text().replace('import "ipc" as Ipc', '''import "ipc" as Ipc
import "components" as Parts
import "components/hakumenu" as Menu
import "components/actionmenu" as Action''')
        text = text.replace("qualification: true", f"qualification: true\n            visualQualification: true\n            fixtureGrantDelay: {self.grant_delay}")
        text = text.replace("ShellRoot {", """ShellRoot {
    property bool mountDock: true
    property bool mountMenu: false
    property bool bottomMenu: false
    property bool menuFocus: false
    property bool mountAction: false
    property string page: "hakumenu"
    Variants {
        model: mountDock ? Quickshell.screens : []
        Parts.DockBar {}
    }
    Variants {
        model: mountDock ? Quickshell.screens : []
        Parts.Taskbar {}
    }
    FloatingWindow {
        visible: mountMenu
        implicitWidth: 640
        implicitHeight: 540
        Menu.HakuMenuRoot {
            id: menuRoot
            anchors.fill: parent
            screenName: Quickshell.screens[0]?.name ?? ""
            panelOpen: mountMenu
            bottomAttached: bottomMenu
            tab: page
            interactionOwned: menuFocus
        }
    }
    FloatingWindow {
        visible: mountAction
        implicitWidth: 540
        implicitHeight: 510
        Action.ActionMenuSurface {
            id: action
            anchors.centerIn: parent
            visible: mountAction
            screenWidth: 540
            screenHeight: 510
        }
    }""", 1)
        text = text.replace('target: "settingsFixture"', '''target: "settingsFixture"
        function visualHost(bottom: bool, dock: bool) {
            AppState.taskbarManualState = bottom
            AppState.dockbarManualState = dock
        }
        function visualDock(mounted: bool) { mountDock = mounted }
        function visualTransition(active: bool) { BarTransitionState.phase = active ? "moving" : "idle" }
        function visualMenu(mounted: bool, bottom: bool, focused: bool, tab: string) {
            mountMenu = mounted
            bottomMenu = bottom
            menuFocus = focused
            page = tab
        }
        function controlGrid(): string {
            const grid = menuRoot.controlCenter
            return JSON.stringify(grid ? [menuRoot.tabIndex, grid.columnCount, grid.rowCount,
                grid.actions.length, grid.servicesSubscribed, grid.width > grid.height] : [])
        }
        function powerRow(open: bool): string {
            const grid = menuRoot.controlCenter
            if (open) grid.openPowerMenu()
            let list
            for (const child of grid.children) {
                list = child.children.find(item => item.objectName === "control-center-power-list")
                if (list) break
            }
            const last = list.itemAtIndex(list.count - 1)
            return JSON.stringify([grid.powerMenuOpen, list.currentIndex, list.activeFocus, list.count,
                list.parent.width === grid.width, last?.y === 0 && Math.abs(last.x + last.width - list.width) < 1])
        }
        function visualAction(mounted: bool) { mountAction = mounted }
        function visualActionClose() { action.beginCloseAnimation() }
        function visualActionState(): string {
            return JSON.stringify({configured: action.configuredAnimationStyle, latched: action.transitionStyle,
                phase: action.phase, progress: action.transitionProgress, scale: action.scale,
                translateY: action.openTranslateY + action.closeTranslateY, effect: action.transitionEffectActive})
        }
        function visualDraft(section: string, key: string, data: string) {
            ShellSettingsStore.setValue(section, key, JSON.parse(data))
        }''')
        shell.write_text(text)
        self.pointer_process = None

    def activate(self, *, reduced_motion=True, initial_pointer=True):
        if reduced_motion:
            self.env["HAKUSPACE_REDUCED_MOTION"] = "1"
        defaults = self.defaults()
        defaults["sound"]["enabled"] = False
        defaults["dock"]["visibilityMode"] = "always"
        self.publish(defaults)
        self.start_shell()
        self.call("visualHost", "false", "true")
        self.wait_state(lambda state: state["compositorReady"] and state["daemon"] == "stopped", "Visual runtime with Sound stopped")
        self.activate_owner(visual=True)
        if initial_pointer:
            self.pointer(100, 100)

    def sample(self, *ids):
        return self.read_protocol({"version": 6, "op": "get", "domain": "visual-effects", "ids": list(ids)})

    def effective(self, setting, value):
        response = {}
        def settled():
            nonlocal response
            response = self.sample(setting)
            if response["status"] == "ok":
                row, = response["settings"]
                if row["effective"] == {"status": "verified", "reason": "configured_consumer", "value": value}:
                    return row
        try:
            return self.wait_for(settled, f"{setting} verified at {value!r}", timeout=3)
        except AssertionError as error:
            raise AssertionError(f"Last Visual Effects response: {response}") from error

    def set_document(self, **sections):
        values = json.loads(self.preferences.read_bytes())
        for section, keys in sections.items():
            values[section].update(keys)
        revision = self.publish(values)
        self.call("reload")
        self.wait_state(lambda state: state["revision"] == revision, "Visual fixture accepted new document")
        return revision

    def __exit__(self, *args):
        try:
            super().__exit__(*args)
        finally:
            if self.pointer_process is not None:
                self.pointer_process.stdin.close()

    def pointer(self, x, y, button=0):
        if self.pointer_process is None:
            path = self.root / "tests/support/fixtures/wayland_pointer.py"
            self.pointer_process = subprocess.Popen([sys.executable, "-B", str(path)], env=self.env, stdin=subprocess.PIPE,
                                                    stdout=subprocess.DEVNULL, start_new_session=True, text=True)
            self.processes.append(self.pointer_process)
        self.pointer_process.stdin.write(f"{x} {y} 1000 1000 {button}\n")
        self.pointer_process.stdin.flush()

    def set_value(self, setting, target, outcome="persisted_verified"):
        preview = self.request("preview", setting=setting, target=target, channel="qualified_tty")
        assert preview["status"] == "ok", (setting, target, preview)
        operation = preview["operation"]["operation"]
        authorization = self.request("authorize", operation=operation, decision="approve", challenge=preview["preview"]["challenge"])
        assert authorization["status"] == "ok", authorization
        assert self.request("commit", operation=operation)["status"] == "ok"
        status = self.wait_for(lambda: (result if (result := self.request("status", operation=operation))
                                       .get("operation", {}).get("phase") == "terminal" else None), "Visual mutation terminal")
        assert status["operation"]["outcome"] == outcome, status
        return preview, operation


@unittest.skipUnless(tools_available(), "Visual qualification requires isolated Niri and Quickshell")
class SettingsVisualTests(unittest.TestCase):
    def fixture(self, mode="source", *, grant_delay=0, **kwargs):
        path = self.enterContext(tempfile.TemporaryDirectory(prefix="hikai-visual-"))
        fixture = self.enterContext(VisualFixture(Path(path), mode=mode, grant_delay=grant_delay))
        fixture.activate(**kwargs)
        return fixture

    def test_dock_boundaries_and_interaction(self):
        f = self.fixture()
        client = f.start_process("workarea", ["/usr/bin/quickshell", "-p",
                                 str(f.root / "tests/hikai/leftbar/harness/client.qml")], f.env)
        def native():
            raw = subprocess.run(["/usr/bin/quickshell", "ipc", "--pid", str(client.pid), "call", "leftbarClient", "geometry"],
                                 env=f.env, capture_output=True, check=True, timeout=2)
            return json.loads(raw.stdout)
        rows = []
        for host in ("dock", "bottom"):
            f.call("visualHost", str(host == "bottom").lower(), "true")
            native_sizes = {}
            for lift, scale, size in ((0, 0, 24), (0, 100, 72), (48, 0, 72), (48, 100, 24), (20, 30, 48)):
                with self.subTest(host=host, lift=lift, scale=scale, size=size):
                    if size not in native_sizes:
                        f.set_document(dock={"hoverLift":0,"hoverScale":0,"iconSize":size})
                        f.effective(LIFT,0)
                        time.sleep(.22)
                        reference = f.wait_for(lambda: (value if (value := native())["height"] > 0 else None), "maximized native probe")
                        native_sizes[size] = (reference["width"], reference["height"])
                    f.set_document(dock={"hoverLift": lift, "hoverScale": scale, "iconSize": size})
                    for setting, expected in ((LIFT, lift), (SCALE, scale)):
                        row = f.effective(setting, expected)["observed"]["consumer"][0]
                        self.assertEqual(row["host"], host)
                        self.assertTrue(row["input_safe"])
                        rows.append({"id":setting, "value":expected, **row})
                    native_size = f.wait_for(lambda: (value if (value := native())["height"] > 0 else None), "maximized native probe")
                    self.assertEqual((native_size["width"], native_size["height"]), native_sizes[size])
            click_count = native()["clicks"]
            f.pointer(100, 100, 272)
            f.wait_for(lambda: native()["clicks"] == click_count + 1, "outside click delivered to underlying native client")
            rows.append({"host":host,"maximized_sizes_by_icon_size":native_sizes,"outside_click_passed_through":True})
        f.stop_process(client)
        f.call("visualHost", "false", "true")
        f.set_document(dock={"visibilityMode":"autohide", "hoverLift":20, "hoverScale":30})
        f.pointer(100,100)
        f.wait_for(lambda: not f.effective(LIFT,20)["observed"]["consumer"][0]["shown"], "autohide Dock is hidden")
        displays=json.loads(subprocess.check_output(["niri","msg","--json","outputs"],env=f.env))
        transform=next(iter(displays.values()))["logical"]["transform"]
        self.assertIn(transform,("Normal","Flipped180"))
        output_y=lambda y: 1000-y if transform=="Flipped180" else y
        f.pointer(500,output_y(995))
        shown=f.wait_for(lambda: (row if (row:=f.effective(LIFT,20)["observed"]["consumer"][0])["shown"] else None), "pointer revealed Dock")
        f.set_document(dock={"visibilityMode":"always"})
        f.pointer(100,100)
        f.wait_for(lambda: f.effective(LIFT,20)["observed"]["consumer"][0]["shown"], "always-visible Dock restored")
        def sweep(predicate, positions):
            samples=[]
            for y in (910, 950, 980, 860):
                for x in positions:
                    f.pointer(x,output_y(y))
                    time.sleep(.24)
                    row=f.effective(LIFT,20)["observed"]["consumer"][0]
                    samples.append((x,y,row["influence"],row["moving"]))
                    if not row["moving"] and predicate(row["influence"]):
                        return row
            self.fail(f"No matching settled hover geometry in {samples}")
        full=sweep(lambda influence: influence>.98,(500,485,515))
        self.assertLess(abs(full["icon_lift"]-20),0.5)
        self.assertLess(abs(full["icon_scale"]-1.3),0.01)
        middle=sweep(lambda influence:.05<influence<.98,(550,450,535,465))
        self.assertEqual(f.request("preview",setting=LIFT,target=10,channel="qualified_tty")["status"],"runtime_ineligible")
        f.pointer(100,100)
        zero=f.wait_for(lambda: (row if (row:=f.effective(LIFT,20)["observed"]["consumer"][0])["influence"]==0
                                 and not row["moving"] else None), "hover geometry returned to its resting size")
        rows.append({"host":"dock", "autohide_reveal":shown,"full":full,"intermediate":middle,"rest":zero})
        if path := os.environ.get("VISUAL_DOCK_EVIDENCE"):
            Path(path).write_text(json.dumps(rows, indent=2))

    def test_control_center_tab(self):
        f = self.fixture()
        for style, bottom in (("underline", "false"), ("pill", "true")):
            if style == "pill":
                f.set_document(chrome={"hakuMenuTabStyle": style})
            f.call("visualMenu", "true", bottom, "false", "controlCenter")
            self.assertEqual(json.loads(f.call("controlGrid")), [1, 8, 3, 8, True, True])
            self.assertEqual(f.effective(TAB, style)["observed"]["consumer"][0]["page"], "controlCenter")
            f.call("visualMenu", "true", bottom, "false", "taskManager")
            self.assertEqual(json.loads(f.call("controlGrid")), [])
            self.assertEqual(f.effective(TAB, style)["observed"]["consumer"][0]["page"], "performance")

    def test_control_center_power_row(self):
        f = self.fixture()
        f.call("visualMenu", "true", "false", "true", "controlCenter")
        keyboard = f.root / "tests/support/fixtures/wayland_keyboard.py"
        f.call("powerRow", "true")

        def row():
            return json.loads(f.call("powerRow", "false"))

        f.wait_for(lambda: row() == [True, 0, True, 6, True, True], "six horizontal power actions")
        with subprocess.Popen([sys.executable, "-B", str(keyboard)], env=f.env,
                              stdin=subprocess.PIPE, text=True) as keys:
            for code, expected in ((106, [True, 1]), (105, [True, 0]), (1, [False, 0])):
                keys.stdin.write(f"key {code}\n")
                keys.stdin.flush()
                f.wait_for(lambda: row()[:2] == expected, f"power key {code}")

    def test_tab_styles_mount_and_noop(self):
        f = self.fixture()
        initial = f.sample(TAB)["settings"][0]
        self.assertEqual(initial["effective"]["reason"], "consumer_absent")
        for bottom in ("false", "true"):
            f.call("visualMenu", "true", bottom, "false", "hakumenu")
            self.assertEqual(f.effective(TAB, "underline")["observed"]["consumer"][0]["page"], "menu")
            f.set_value(TAB, "pill")
            self.assertTrue(f.effective(TAB, "pill")["observed"]["consumer"][0]["pill"])
            f.call("visualMenu", "true", bottom, "false", "taskManager")
            f.wait_for(lambda: f.effective(TAB, "pill")["observed"]["consumer"][0]["page"] == "performance", "performance tab")
            f.set_value(TAB, "pill", "authorized_noop")
            f.set_value(TAB, "underline")
        f.call("visualMenu", "false", "false", "false", "hakumenu")
        f.wait_for(lambda: f.sample(TAB)["settings"][0]["effective"]["reason"]=="consumer_absent", "unmounted menu")

    def test_visual_opt_in_types_and_admission(self):
        f=self.fixture()
        for setting, target, invalid in ((LIFT,20,(True,20.0,"20",-1,49)),
                                         (SCALE,30,(False,30.0,"30",101)),
                                         (TAB,"pill",(True,1,"Pill","unknown","../pill"))):
            with self.subTest(setting=setting):
                if setting == TAB:
                    f.call("visualMenu","true","false","false","hakumenu")
                    f.effective(TAB,"underline")
                request={"setting":setting,"target":target,"channel":"qualified_tty"}
                original=f.preferences.read_bytes()
                f.activate_owner(chrome=True)
                self.assertEqual(f.request("preview",**request)["status"],"unsupported_setting")
                f.activate_owner(visual=True)
                for wrong in invalid:
                    self.assertEqual(f.request("preview",**(request|{"target":wrong}))["status"],"invalid_target")
                self.assertEqual(f.request("preview",authority="0"*32,**request)["status"],"qualification_disabled")
                _,section,key=setting.split(".")
                f.call("visualDraft",section,key,json.dumps(target))
                self.assertEqual(f.request("preview",**request)["status"],"runtime_ineligible")
                f.call("discard")
                draft_section,draft_key,draft_value = ("chrome","hakuMenuAnimation","reveal") if setting==TAB else ("dock","iconSize",40)
                f.call("visualDraft",draft_section,draft_key,json.dumps(draft_value))
                self.assertEqual(f.request("preview",**request)["status"],"runtime_ineligible")
                f.call("discard")
                f.draft("hover",not f.defaults()["sound"]["hover"])
                preview=f.request("preview",**request)
                self.assertEqual(preview["status"],"ok",preview)
                self.assertTrue(preview["preview"]["unrelated_draft"])
                op=preview["operation"]["operation"]
                proof={"operation":op,"challenge":preview["preview"]["challenge"],"decision":"approve"}
                self.assertEqual(f.request("commit",operation=op)["status"],"confirmation_required")
                self.assertEqual(f.request("authorize",**(proof|{"challenge":"0"*32}))["status"],"confirmation_mismatch")
                self.assertEqual(f.request("authorize",**proof)["status"],"ok")
                self.assertEqual(f.request("authorize",**proof)["status"],"approval_consumed")
                self.assertEqual(f.request("cancel",operation=op)["operation"]["outcome"],"cancelled")
                self.assertEqual(f.preferences.read_bytes(),original)
                f.call("discard")
                if setting == TAB:
                    f.call("visualMenu","true","false","true","hakumenu")
                    self.assertEqual(f.request("preview",**request)["status"],"runtime_ineligible")
                    f.call("visualMenu","false","false","false","hakumenu")
                    self.assertEqual(f.request("preview",**request)["status"],"runtime_ineligible")

    def test_expiry_stale_revisions_worker_failure_and_session_for_each_target(self):
        diagnostics=[]
        for setting,target in ((LIFT,20),(SCALE,30),(TAB,"pill")):
            with self.subTest(setting=setting):
                f=self.fixture(grant_delay=1800)
                if setting==TAB:
                    f.call("visualMenu","true","false","false","hakumenu")
                request={"setting":setting,"target":target,"channel":"qualified_tty"}
                def preview():
                    result=f.request("preview",**request)
                    self.assertEqual(result["status"],"ok",result)
                    return result["operation"]["operation"],result["preview"]["challenge"]
                def approve(op,challenge):
                    return f.request("authorize",operation=op,challenge=challenge,decision="approve")
                def terminal(op,reason):
                    def completed():
                        reply=f.request("status",operation=op)
                        item=reply.get("operation",{})
                        return item if item.get("phase")=="terminal" else None
                    item=f.wait_for(completed,"terminal Visual Effects outcome")
                    if reason:
                        self.assertEqual(item["reason"],reason,item)
                    return item

                start=f.preferences.read_bytes()
                f.call("visualTransition","true")
                self.assertEqual(f.request("preview",**request)["status"],"runtime_ineligible")
                f.call("visualTransition","false")
                op,challenge=preview()
                self.assertEqual(approve(secrets.token_hex(16),challenge)["status"],"unknown_operation")
                journal=f.journal/(op+".json")
                state=json.loads(journal.read_bytes())
                state["expires_ms"]=1
                journal.write_text(json.dumps(state))
                terminal(op,"preview_expired")

                op,challenge=preview()
                self.assertEqual(approve(op,challenge)["status"],"ok")
                f.request("commit",operation=op)
                f.wait_state(lambda state:state["awaitingGrant"],"Visual worker owns publication lock")
                directory=os.open(f.preferences.parent,os.O_RDONLY|os.O_DIRECTORY)
                try:
                    with self.assertRaises(BlockingIOError):
                        fcntl.flock(directory,fcntl.LOCK_EX|fcntl.LOCK_NB)
                finally:
                    os.close(directory)
                terminal(op,"guard_expired")
                f.wait_state(lambda state:not state["guard"],"expired guard released")

                op,challenge=preview()
                self.assertEqual(approve(op,challenge)["status"],"ok")
                f.request("commit",operation=op)
                worker=f.wait_state(lambda state:state["awaitingGrant"] and state["commitWorker"],"prepared Visual worker")["commitWorker"]
                os.kill(worker,signal.SIGKILL)
                f.wait_state(lambda state:not state["guard"],"killed worker guard released")
                result=terminal(op,None)
                self.assertIn(result["outcome"],("rejected","publication_uncertain"))
                self.assertEqual(f.preferences.read_bytes(),start)

                op,challenge=preview()
                self.assertEqual(approve(op,challenge)["status"],"ok")
                revision=f.set_document(appearance={"baseRadius":10})
                stale=f.request("commit",operation=op)
                self.assertEqual(stale["operation"]["reason"],"stale_revision")
                self.assertEqual(f.revision(),revision)

                op,challenge=preview()
                self.assertEqual(approve(op,challenge)["status"],"ok")
                f.stop_shell()
                f.start_shell()
                self.assertEqual(f.request("commit",operation=op)["status"],"session_changed")
                self.assertEqual(f.revision(),revision)
                diagnostics.append({"setting":setting,"wrong_operation":"unknown_operation","preview_expiry":"preview_expired",
                                    "lock_contention":"held_by_worker","guard_expiry":"guard_expired","worker_failure":result["outcome"],
                                    "external_revision":"stale_revision","new_session":"session_changed",
                                    "transition_guard":"runtime_ineligible"})
        if output:=os.environ.get("VISUAL_SAFETY_EVIDENCE"):
            Path(output).write_text(json.dumps(diagnostics,indent=2)+"\n")

    def test_action_remains_read_only_and_latches_next_transition(self):
        f = self.fixture()
        f.call("visualAction", "true")
        def action():
            return json.loads(f.call("visualActionState"))
        f.wait_for(lambda: action()["phase"] == "ready", "Action Layer ready")
        self.assertEqual(action()["latched"], "scale")
        self.assertEqual(f.sample(ACTION)["status"], "unsupported_setting")
        self.assertEqual(f.request("preview", setting=ACTION, target="fade", channel="qualified_tty")["status"],
                         "unsupported_setting")
        f.set_document(chrome={"actionLayerAnimation":"fade"})
        self.assertEqual((action()["configured"],action()["latched"]),("fade","scale"))
        f.call("visualActionClose")
        self.assertEqual(action()["latched"],"fade")
        f.wait_for(lambda: action()["phase"]=="closed","closing transition finished")
        f.call("visualAction","false")
