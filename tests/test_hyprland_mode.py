from contextlib import nullcontext
import importlib.util
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, call, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "src/core/shared"))
SPEC = importlib.util.spec_from_file_location("hyprland_mode_ctl", ROOT / "src/core/shared/hyprland_mode_ctl.py")
mode = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(mode)

from hyprland_window_policy import MODAL, OPT_OUT, WindowPolicy, eligible, preferred_size, workarea
from hyprland_minimize import Minimize


class ModeTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        with patch.object(mode, "state_root", return_value=root):
            self.store = mode.Store()
        self.session = Mock(spec=mode.Session)
        self.session.runtime = Path("/run/user/99")
        self.session.record = {
            "runtime": "/run/user/99",
            "signature": "a" * 40 + "_1_2",
            "pid": 50,
            "uid": mode.os.getuid(),
            "start": 100,
            "boot": "0" * 36,
            "socket": [1, 2],
        }
        self.lease = {
            "name": "b" * 32 + ".so", "device": [1, 2], "inode": 3, "session": self.session.record, "handle": None,
        }
        self.pending = {
            **mode.DEFAULT, "requested": "floating", "pending": {"action": "load", "lease": self.lease},
        }

    def test_corrupt_lease_path_refused_without_using_it(self):
        self.lease["name"] = "../../outside.so"
        with self.store.lock(mode.Deadline(2)):
            self.store.write(self.pending)
            with self.assertRaisesRegex(mode.Failure, "invalid_state"):
                self.store.read()

    def test_status_lock_probe_is_read_only_and_detects_an_exclusive_holder(self):
        self.assertFalse(self.store.transition_busy())
        self.assertFalse(self.store.directory.exists())
        with self.store.lock(mode.Deadline(2)):
            self.assertTrue(self.store.transition_busy())
            result = mode.observe_status(self.store, mode.DEFAULT, self.session)
            self.assertTrue(result["busy"])
            self.assertEqual(result["effective"], "unknown")
            self.assertEqual(result["reason"], "transition_busy")
            self.session.ipc.assert_not_called()
        self.assertFalse(self.store.transition_busy())
        self.assertFalse(self.store.journal.exists())

    def test_status_discards_snapshot_if_lock_or_journal_changes_while_reading(self):
        snapshot = mode.status_result(mode.DEFAULT)
        snapshot.update(effective="tiling", prepared=True)
        with (patch.object(self.store, "transition_busy", side_effect=(False, True)),
              patch.object(mode, "observation", return_value=snapshot)):
            result = mode.observe_status(self.store, mode.DEFAULT, self.session)
            self.assertTrue(result["busy"])
            self.assertEqual(result["effective"], "unknown")
        with (patch.object(self.store, "transition_busy", return_value=False),
              patch.object(self.store, "read", return_value=self.pending),
              patch.object(mode, "observation", return_value=snapshot)):
            result = mode.observe_status(self.store, mode.DEFAULT, self.session)
            self.assertFalse(result["busy"])
            self.assertEqual(result["reason"], "window_policy_pending")

    def test_rollback_from_wrong_session_keeps_files_and_fences_new_transitions(self):
        self.store.read = Mock(return_value=self.pending)
        with (self.store.lock(mode.Deadline(2)) as lock_fd,
              patch.object(mode, "same_process", return_value=True),
              patch.object(mode, "Session", side_effect=mode.Failure("unsupported_session")),
              patch.object(mode.subprocess, "run") as restore):
            with self.assertRaisesRegex(mode.Failure, "inside the Hyprland session"):
                mode.run_installation_rollback(self.store, self.pending, Path("/unused"), mode.Deadline(2), lock_fd)
        self.assertEqual(self.store.rollback_state()["phase"], "pending")
        restore.assert_not_called()
        with self.assertRaisesRegex(mode.Failure, "installation_rollback_disabled"):
            self.store.verify_enable_allowed()
        with self.assertRaisesRegex(mode.Failure, "installation_rollback_incomplete"):
            mode.rearm_preparation(self.store, self.session, Path("/unused"))

    def test_timeout_revokes_before_retry_and_preserves_unverified_journal(self):
        actions = []
        self.session.revoke.side_effect = lambda lease: actions.append("revoke")

        def lost_ipc():
            actions.append("ipc")
            raise mode.Failure("ipc_timeout")

        self.session.plugin_handle.side_effect = lost_ipc
        with self.store.lock(mode.Deadline(2)):
            with self.assertRaisesRegex(mode.Failure, "Rollback unverified"):
                mode.rollback_load(self.store, self.pending, self.session, self.lease, mode.Failure("ipc_timeout"))
            data = self.store.read()
        self.assertEqual(actions, ["revoke", "ipc"])
        self.assertEqual(data["pending"]["lease"], self.lease)
        self.assertEqual(data["quarantine"], "rollback_unverified")

    def test_failed_commit_unloads_even_when_journal_cannot_be_rewritten(self):
        store = Mock(spec=mode.Store)
        store.write.side_effect = [None, OSError("read-only store"), OSError("read-only store")]
        self.session.deadline = mode.Deadline(18)
        self.session.create_lease.return_value = self.lease
        self.session.lease_path.return_value = Path("/run/user/99/lease.so")
        self.session.watch_reload.side_effect = lambda: nullcontext(None)
        self.session.plugin_handle.side_effect = [None, None, "aabb", "aabb", None]
        self.session.mapping_present.side_effect = [False, True, True, False]
        self.session.ipc.return_value = "ok"

        with self.assertRaises(mode.Failure) as result:
            mode.load(store, {**mode.DEFAULT, "requested": "floating"}, self.session)

        self.assertEqual(result.exception.reason, "state_commit_failed")
        self.assertIn("Journal write failed", str(result.exception))
        self.assertEqual(self.session.ipc.call_args_list, [
            call("plugin", "load", "/run/user/99/lease.so"),
            call("plugin", "unload", "/run/user/99/lease.so"),
        ])
        self.session.revoke.assert_called_once_with(self.lease)

    def test_reconcile_revokes_and_quarantines_then_recover_clears(self):
        with self.store.lock(mode.Deadline(2)):
            self.store.write(self.pending)
            mode.reconcile(self.store, self.pending, self.session)
            self.session.revoke.assert_called_once_with(self.lease)
            self.session.ipc.assert_not_called()
            journal = self.store.read()
            self.assertEqual(journal["quarantine"], "interrupted_transition")
            self.assertIsNotNone(journal["pending"])
            self.session.plugin_handle.return_value = None
            self.session.mapping_present.return_value = False
            mode.recover(self.store, journal, self.session)
            self.assertEqual(self.store.read(), mode.DEFAULT)
            self.session.ipc.assert_not_called()

    def test_foreign_plugin_with_new_handle_is_not_unloaded(self):
        owned = {**self.lease, "handle": "aabb"}
        self.session.plugin_handle.return_value = "bbcc"
        self.session.mapping_present.return_value = True
        with self.assertRaisesRegex(mode.Failure, "plugin_conflict"):
            mode.unload(self.session, owned)
        self.session.ipc.assert_not_called()

    def test_reload_confirmation_requires_complete_event_line(self):
        session = object.__new__(mode.Session)
        session.confirm = Mock()
        session.deadline = mode.Deadline(2)
        events = Mock()
        events.recv.side_effect = [
            b"activewindow>>prefix configreloaded>>suffix\nconfigrel", b"oaded>>\n",
        ]
        session.wait_for_reload(events)
        self.assertEqual(events.recv.call_count, 2)
        session.confirm.assert_called_once_with()


class WindowPolicyTests(unittest.TestCase):
    @staticmethod
    def ordinary_client():
        return {
            "mapped": True, "hidden": False, "acceptsInput": True, "pinned": False,
            "pinFullscreened": False, "fullscreen": 0, "fullscreenClient": 0, "workspace": {"type": "normal"},
            "grouped": [], "swallowing": "0x0", "class": "foot", "initialTitle": "terminal", "title": "terminal",
            "tags": [], "address": "0x123", "stableId": "18000000", "floating": False, "size": [1800, 900],
        }

    def test_activity_and_native_exceptions(self):
        client = self.ordinary_client()
        self.assertTrue(eligible(client))
        exceptions = (
            {"fullscreenClient": 2}, {"pinned": True}, {"workspace": {"type": "special"}}, {"grouped": ["0xabc"]},
            {"initialTitle": "Picture-in-Picture"}, {"tags": [OPT_OUT + "*"]}, {"tags": [MODAL + "*"]},
            {"class": "xdg-desktop-portal-gtk"}, {"swallowing": "0x1"},
        )
        for flags in exceptions:
            with self.subTest(flags=flags):
                self.assertFalse(eligible({**client, **flags}))

    def test_scaled_rotated_workarea_and_oversized_minimum(self):
        monitor = {
            "width": 1200, "height": 1920, "scale": 1.25, "transform": 1,
            "x": -1540, "y": 200, "reserved": [20, 38, 8, 32],
        }
        self.assertEqual(workarea(monitor), (-1516, 272, 1500, 852))
        self.assertEqual(preferred_size((1500, 852), self.ordinary_client(), [1700, 50], [None, 550]), [1700, 550])
        self.assertEqual(preferred_size((1500, 852), self.ordinary_client(), [50, 50], [800, None]), [800, 698])

    def test_unseen_and_pending_client_cannot_publish_floating(self):
        store, session = Mock(), Mock()
        session.record = {"runtime": "/tmp/isolated"}
        state = {"policy": {"session": session.record, "epoch": "a" * 32, "seen": [], "windows": {}}}
        policy = WindowPolicy(store, session, state)
        client = self.ordinary_client()
        with patch.object(policy, "clients", return_value={client["stableId"]: client}):
            with self.assertRaisesRegex(mode.Failure, "window_policy_pending"):
                policy.verify_windows()
            policy.data["seen"].append(client["stableId"])
            policy.data["windows"][client["stableId"]] = {"stage": "intent"}
            with self.assertRaisesRegex(mode.Failure, "window_policy_pending"):
                policy.verify_windows()
            policy.data["windows"][client["stableId"]] = {"stage": "override"}
            policy.verify_windows()

    def test_reload_barrier_keeps_events_after_boundary(self):
        sock = Mock()
        sock.recv.side_effect = [
            b"changefloatingmode>>123,0\ncustom>>hakuspace-policy-ready-receiver", b"\nopenwindow>>456,1,foot,T\n",
        ]
        stream = mode.PolicyEventStream(sock)
        events = stream.until("hakuspace-policy-ready-receiver", mode.Deadline(1))
        self.assertEqual(events, [("changefloatingmode", "123,0")])
        self.assertEqual(stream.take(), [("openwindow", "456,1,foot,T")])

    @unittest.skipUnless(shutil.which("lua"), "requires Lua")
    def test_toggle_bars_geometry(self):
        with tempfile.TemporaryDirectory() as tmp:
            session = Mock(signature="sig", record={"runtime": tmp})
            windows = {key: {"stage": "managed"} for key in ("1", "2", "3")}
            state = {"policy": {"session": session.record, "epoch": "a" * 32, "windows": windows}}
            policy = WindowPolicy(Mock(), session, state)
            policy.directory.mkdir(parents=True, mode=0o700)
            with patch.object(mode.titlebar, "read_input", return_value=None):
                style = {**mode.titlebar.project(), "height": 37, "border": 4}
            with patch.object(policy, "mutate") as mutate, patch.object(policy, "verify_scope"):
                policy.arm(style)
            script = mutate.call_args.args[0]
            policy.drain_scope_geometry()
            drain = session.ipc.call_args.args[1]
            harness = r"""
local bindings,events,windows={},{},{}
local function noop() end
local function window(id)
    local w={stable_id=id,class='foot',mapped=true,floating=true,workspace={},tags={'TAG'},
        fullscreen=0,fullscreen_client=0,at={x=100,y=130},size={x=800,y=600},
        monitor={x=0,y=0,width=1920,height=1080,scale=1,name='test',reserved={top=10,bottom=10,left=0,right=0}}}
    windows[#windows+1]=w
    return w
end
local w,limited,full,foreign=window('1'),window('2'),window('3'),window('4')
limited.limit=612
full.fullscreen=2
local enabled
hl={window_rule=noop,plugin={hyprbars={add_button=noop}},timer=noop,unbind=noop,
    exec_scheduled_prop_refresh_immediately=noop,get_windows=function() return windows end,
    get_window=function(sel) return windows[tonumber(sel:match('%d+$'))] end,
    get_active_window=function() return w end,
    bind=function(key,fn) bindings[key]=fn end,on=function(name,fn) events[name]=fn end,
    config=function(c) enabled=c.plugin.hyprbars.enabled end,
    dsp={window=setmetatable({},{__index=function(_,name)
        return function(a) a.name=name; return a end end})}}
function hl.dispatch(a)
    local client=hl.get_window(a.window)
    if a.name=='resize' then client.size={x=a.x,y=math.min(a.y,client.limit or a.y)}
    elseif a.name=='move' then client.at={x=a.x,y=a.y} end
end
local function arm()
ARM
end
local function drain()
DRAIN
end
assert(arm()=='done' and enabled)
local scope=hakuspace_window_policy

for i=1,5 do
    scope.toggle_bars()
    assert(not enabled and w.at.y==93 and w.size.y==637 and w.at.x==100 and w.size.x==800)
    assert(limited.at.y==118 and limited.size.y==612)
    assert(full.at.y==130 and full.size.y==600 and foreign.size.y==600)
    assert(drain():find('S\t1\t100\t130\t800\t600',1,true))
    scope.toggle_bars()
    assert(enabled and w.at.y==130 and w.size.y==600 and limited.size.y==600)
end
scope.toggle_bars()
local new=window('5')
scope.tracked['5']=true
scope.sync_bar(new)
assert(new.at.y==93 and new.size.y==637)
full.fullscreen=0
scope.sync_bars()
assert(full.at.y==93 and full.size.y==637)
bindings['SUPER + left']()
assert(w.at.y==14 and w.size.y==1052)
scope.toggle_bars()
assert(w.at.y==51 and w.size.y==1015)
bindings['SUPER + down']()
assert(w.at.y==130 and w.size.y==600)
bindings['SUPER + F']()
scope.toggle_bars()
assert(w.at.y==14 and w.size.y==1052)
bindings['SUPER + down']()
assert(w.at.y==93 and w.size.y==637)
hakuspace_window_policy=nil
assert(arm()=='done' and not enabled)
scope=hakuspace_window_policy
scope.toggle_bars()
assert(limited.at.y==130 and limited.size.y==600 and full.size.y==600)
scope.toggle_bars()
events['window.close'](w)
assert(drain():find('C\tfoot\t100\t130\t800\t600',1,true))
""".replace("TAG", policy.tag).replace("ARM", script).replace("DRAIN", drain)
            result = subprocess.run(["lua", "-"], input=harness, capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(policy.bars_hidden())
            session.json_ipc.side_effect = [{"bool": False}, {"str": policy.tag}]
            with patch.object(policy, "scope_live", return_value=True):
                policy.verify_scope()

    def test_arm_and_disarm_floating_policy_rules_and_binds(self):
        store, session = Mock(), Mock()
        session.signature = "sig"
        session.record = {"runtime": "/tmp/isolated"}
        state = {"policy": {"session": session.record, "epoch": "a" * 32, "seen": [], "windows": {}}}
        policy = WindowPolicy(store, session, state)
        with patch.object(mode.titlebar, "read_input", return_value=None):
            style = mode.titlebar.project()
        with patch.object(policy, "mutate", return_value="done") as mutate, patch.object(policy, "verify_scope"):
            policy.arm(style)
            arm_script = mutate.call_args.args[0]
            self.assertNotIn("hyprbars:no_bar", arm_script)
            self.assertIn(f"name='{policy.tag}-frame',match=scoped,border_size=", arm_script)
            self.assertIn("icon='',shape='',action=prefix..close", arm_script)
            self.assertIn(r"s.minimize_window(\'address:%WINDOW%\')", arm_script)
            self.assertIn("current.minimize_window=function(selector)", arm_script)
            self.assertIn("hl.bind('SUPER + '..d, function() snap_window(d) end)", arm_script)
            self.assertIn("hl.bind('SUPER + F', function() set_maximize(hl.get_active_window(), 'toggle') end)", arm_script)
            self.assertIn("tag='+{0}'".format("hakuspace-maximized"), arm_script)
            self.assertIn("action='unset'", arm_script)
            self.assertNotIn("action='enable'", arm_script)
            self.assertNotIn("action='disable'", arm_script)
            self.assertIn("hl.on('window.active'", arm_script)
            self.assertIn("hl.on('window.close'", arm_script)
            self.assertIn("'[\\t\\r\\n]'", arm_script)
            self.assertIn("'\\t'", arm_script)
            self.assertNotIn("\r", arm_script)
            self.assertIn("hl.dsp.window.alter_zorder({mode='top'", arm_script)
            self.assertNotIn("zorder=", arm_script)
            self.assertIn("hl.timer(drag_tick, {timeout=60, type='oneshot'})", arm_script)
            self.assertIn("type='oneshot'", arm_script)
            self.assertIn("hakuspace-drag-start", arm_script)
            self.assertIn("hakuspace-drag-end", arm_script)
            self.assertIn("ignore_drag_ticks", arm_script)
            self.assertIn("hl.get_monitor_at_cursor()", arm_script)
            policy.disarm(True)
            disarm_script = mutate.call_args.args[0]
            self.assertIn("scope.drag_active=false", disarm_script)
            self.assertIn("hakuspace-drag-end", disarm_script)
            self.assertIn("scope.raise_observer:remove()", disarm_script)
            self.assertIn("scope.close_observer:remove()", disarm_script)
            self.assertIn("hl.bind('SUPER + '..d, hl.dsp.focus({direction=d}))", disarm_script)
            self.assertIn("hl.bind('SUPER + F', hl.dsp.window.fullscreen({mode='maximized',action='toggle'}))", disarm_script)

    def test_observe_events_restores_tag_after_refloat(self):
        with tempfile.TemporaryDirectory() as tmp:
            store, session = Mock(), Mock()
            state = {
                "policy": {
                    "session": {"runtime": tmp},
                    "epoch": "a" * 32,
                    "seen": ["1"],
                    "windows": {"1": {"address": "0xabc", "workspace": "1", "stage": "managed"}},
                    "parked": {},
                    "first_addresses": {},
                }
            }
            policy = WindowPolicy(store, session, state)
            policy.directory.mkdir(parents=True, exist_ok=True)
            with patch.object(mode.titlebar, "read_input", return_value=None):
                style = mode.titlebar.project()
            stream = Mock()
            with (patch.object(policy, "save"),
                  patch.object(policy, "record_geometries"),
                  patch.object(policy, "admit"),
                  patch.object(policy, "mutate", return_value="done") as mutate):
                policy.observe_events([("changefloatingmode", "abc,0")], stream, style, style)
                self.assertEqual(state["policy"]["windows"]["1"]["stage"], "override")
                self.assertIn(f"tag='-{policy.tag}'", mutate.call_args.args[0])

                (policy.directory / "override-1").write_text("")
                policy.observe_events([("changefloatingmode", "abc,1")], stream, style, style)
                self.assertEqual(state["policy"]["windows"]["1"]["stage"], "managed")
                restore_script = mutate.call_args.args[0]
                self.assertIn(f"tag='+{policy.tag}'", restore_script)
                self.assertIn("scope.overrides['1']=nil", restore_script)
                self.assertIn("scope.tracked['1']=true", restore_script)
                self.assertFalse((policy.directory / "override-1").exists())

                (policy.directory / "override-1").write_text("")
                policy.observe_events(
                    [("changefloatingmode", "abc,0"), ("changefloatingmode", "abc,1")],
                    stream, style, style,
                )
                self.assertEqual(state["policy"]["windows"]["1"]["stage"], "managed")
                self.assertFalse((policy.directory / "override-1").exists())

    def test_geometry_store_save_load_and_lru_pruning(self):
        with tempfile.TemporaryDirectory() as tmp:
            store, session = Mock(), Mock()
            store.directory = Path(tmp)
            session.record = {"runtime": tmp}
            state = {"policy": {"session": session.record, "epoch": "a" * 32, "seen": [], "windows": {}, "parked": {}, "first_addresses": {}}}
            policy = WindowPolicy(store, session, state)
            entries = {
                f"app-{idx}": {"at": [10 + idx, 20], "size": [600, 400], "maximized": idx % 2 == 0, "monitor": "eDP-1", "updated": idx}
                for idx in range(135)
            }
            policy.save_geometry(entries)
            loaded = policy.load_geometry()
            self.assertEqual(len(loaded), 128)
            self.assertNotIn("app-0", loaded)
            self.assertIn("app-134", loaded)
            self.assertTrue(loaded["app-134"]["maximized"])

    def test_record_and_admit_restores_geometry_cascade_and_maximize(self):
        with tempfile.TemporaryDirectory() as tmp:
            store, session = Mock(), Mock()
            store.directory = Path(tmp)
            session.record = {"runtime": tmp}
            state = {"policy": {"session": session.record, "epoch": "a" * 32, "seen": [], "windows": {}, "parked": {}, "first_addresses": {}}}
            policy = WindowPolicy(store, session, state)
            session.ipc.return_value = "C\tthunar\t120\t90\t900\t650\t1\teDP-1"
            policy.record_geometries(clients={})
            saved = policy.load_geometry()["thunar"]
            self.assertEqual(saved["at"], [120, 90])
            self.assertEqual(saved["size"], [900, 650])
            self.assertTrue(saved["maximized"])

            # Existing floating window of same class at same coords triggers cascade for non-maximized window
            policy.save_geometry({
                "foot": {"at": [100, 80], "size": [800, 500], "maximized": False, "monitor": "eDP-1", "updated": 100},
                "thunar": {"at": [120, 90], "size": [900, 650], "maximized": True, "monitor": "eDP-1", "updated": 101},
            })
            existing = {**self.ordinary_client(), "stableId": "18000001", "address": "0x200", "monitor": 0, "floating": True, "at": [100, 80], "workspace": {"type": "normal", "address": "1"}}
            new_foot = {**self.ordinary_client(), "stableId": "18000002", "address": "0x201", "monitor": 0, "floating": False, "at": [0, 0], "workspace": {"type": "normal", "address": "1"}}
            new_thunar = {**self.ordinary_client(), "stableId": "18000003", "address": "0x202", "monitor": 0, "class": "Thunar", "floating": False, "at": [0, 0], "workspace": {"type": "normal", "address": "1"}}
            monitor = {"id": 0, "x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1, "transform": 0, "reserved": [46, 4, 4, 53]}
            session.json_ipc.side_effect = [
                [existing, new_foot, new_thunar],
                [monitor],
                {"min_size": [100, 100]}, {"max_size": [None, None]},
                {"min_size": [100, 100]}, {"max_size": [None, None]},
            ]
            with patch.object(mode.titlebar, "read_input", return_value=None):
                style = mode.titlebar.project()
            with patch.object(policy, "mutate", return_value="done") as mutate:
                policy.admit(style)
            scripts = [call_args.args[0] for call_args in mutate.call_args_list]
            self.assertEqual(len(scripts), 2)
            self.assertTrue(all("scope.sync_bar(w)" in script for script in scripts))
            # Foot collided at [100, 80], so cascaded by (+28, +28) -> (128, 108)
            self.assertIn("local x=128", scripts[0])
            self.assertIn("local y=108", scripts[0])
            self.assertIn("act('resize',{x=800,y=500})", scripts[0])
            # Thunar restored floating-maximized and primed scope.snapped
            self.assertIn("local tx=120", scripts[1])
            self.assertIn("local ty=90", scripts[1])
            self.assertIn("scope.snapped['18000003']={x=tx,y=ty,w=size.x,h=size.y}", scripts[1])
            self.assertIn("act('tag',{tag='+hakuspace-maximized'})", scripts[1])

    def test_window_snapshot_retains_windows_under_maximized_and_tags_floating_maximize(self):
        from hyprland_minimize import window_snapshot
        from hyprland_window_policy import MAXIMIZED
        session = Mock()
        session.signature = "sig"
        under_max = {
            **self.ordinary_client(), "stableId": "1800006e", "address": "0x101", "class": "kitty",
            "floating": True, "acceptsInput": False, "xwayland": False, "monitor": 0,
            "workspace": {"type": "normal", "address": "2"},
        }
        float_max = {
            **self.ordinary_client(), "stableId": "1800006f", "address": "0x102", "class": "kitty",
            "floating": True, "acceptsInput": True, "xwayland": False, "monitor": 0,
            "tags": [MAXIMIZED], "workspace": {"type": "normal", "address": "2"},
        }
        ghost = {
            **self.ordinary_client(), "stableId": "18000070", "address": "0x103", "class": "", "title": "",
            "floating": True, "acceptsInput": False, "xwayland": True, "monitor": 0,
            "workspace": {"type": "normal", "address": "2"},
        }
        session.json_ipc.side_effect = [
            [under_max, float_max, ghost],
            {"stableId": "1800006f"},
            [{"id": 0, "name": "eDP-1"}],
        ]
        snap = window_snapshot(session, "active", "a" * 32)
        by_id = {row["stableId"]: row for row in snap["windows"]}
        self.assertIn("1800006e", by_id)
        self.assertIn("1800006f", by_id)
        self.assertNotIn("18000070", by_id)
        self.assertTrue(by_id["1800006f"]["maximized"])
        self.assertFalse(by_id["1800006e"]["maximized"])


class MinimizeTests(unittest.TestCase):
    def setUp(self):
        self.stable = "18000000"
        self.address = "0x123"
        self.policy = Mock(spec=WindowPolicy)
        self.policy.session = Mock()
        self.policy.holding = "special:private"
        self.policy.tag = "owned"
        self.policy.state = {"failure": None}
        self.policy.data = {
            "parked": {},
            "windows": {self.stable: {"address": self.address}},
            "first_addresses": {self.address: self.stable},
        }
        self.minimize = Minimize(self.policy)

    def test_reused_titlebar_address_cannot_minimize_replacement(self):
        self.policy.data["first_addresses"][self.address] = None
        with patch.object(self.minimize, "minimize") as minimize:
            with self.assertRaisesRegex(mode.Failure, "window_button_identity_unverified"):
                self.minimize.minimize_button(self.address)
            minimize.assert_not_called()

    def test_restore_reports_geometry_degradation_after_safe_workspace_return(self):
        self.policy.data["parked"][self.stable] = {
            "workspace": "6", "monitor": "test-output", "stage": "parked",
            "at": [92, 76], "size": [800, 550],
        }
        self.policy.window_guard.return_value = ""
        self.policy.mutate.return_value = "geometry degraded"
        with patch("sys.stderr") as stderr:
            self.minimize.restore(self.stable)
        self.assertFalse(self.policy.data["parked"])
        self.assertEqual(self.policy.state["failure"], "minimize_geometry_degraded")
        self.assertIn(self.stable, stderr.write.call_args_list[0].args[0])
        self.assertEqual(self.policy.save.call_count, 2)


class TitlebarStyleTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        self.policy = Mock(spec=WindowPolicy)
        self.policy.directory = root
        self.policy.style_path = root / "titlebar-style.json"
        self.inputs = "a" * 64
        with patch.object(mode.titlebar, "read_input", return_value=None):
            self.style = mode.titlebar.project()

    def test_style_snapshot_validation_rejects_unknown_or_invalid_fields(self):
        for invalid in ({"extra": True}, {"height": True}, {"font": "line\nbreak"}, {"active": "rgb(blue)"}):
            with self.subTest(invalid=invalid):
                mode.write_json(self.policy.style_path, {"inputs": self.inputs, "style": {**self.style, **invalid}})
                with self.assertRaises(ValueError):
                    mode.read_titlebar(self.policy, self.inputs)
        mode.write_json(self.policy.style_path, {"inputs": self.inputs, "style": self.style})
        self.assertEqual(mode.read_titlebar(self.policy, self.inputs), self.style)
        with self.assertRaisesRegex(ValueError, "stale"):
            mode.read_titlebar(self.policy, "b" * 64)

    def test_publish_keeps_previous_snapshot_if_source_changes_mid_read(self):
        mode.write_json(self.policy.style_path, {"inputs": self.inputs, "style": self.style})
        original = self.policy.style_path.read_bytes()
        with (patch.object(mode.titlebar, "project", return_value={**self.style, "font_size": 18}),
              patch.object(mode.titlebar, "source_signature", side_effect=("b" * 64, "c" * 64))):
            with self.assertRaises(mode.ThemeInputsChanged):
                mode.publish_titlebar(self.policy)
        self.assertEqual(self.policy.style_path.read_bytes(), original)

        with (patch.object(mode.titlebar, "source_signature", return_value=self.inputs),
              patch.object(mode.titlebar, "project", side_effect=mode.SettingsProtocolError("preferences_busy"))):
            with self.assertRaises(mode.ThemeInputsChanged):
                mode.publish_titlebar(self.policy)
        self.assertEqual(self.policy.style_path.read_bytes(), original)

    def test_hikai_titlebar_style_uses_spacelg_padding_and_traffic_light_buttons(self):
        with (patch.object(mode.titlebar, "read_input", return_value="hikai"),
              patch.object(mode.titlebar, "theme_values", return_value=("sans-serif", 14, {"seed": "#ffffff", "dark": "#ffffff", "light": "#414141"})),
              patch.object(mode.titlebar, "hikai_preferences", return_value=(None, {"appearance": {"surfaceTone": "dark", "colorMode": "dark", "baseRadius": 12}}, None, None))):
            style = mode.titlebar.project()
        self.assertEqual(style["padding"], 16)
        self.assertEqual(style["button_radius"], style["button_size"] // 2)
        self.assertEqual(style["button_close"], "#fb4934")
        self.assertEqual(style["button_minimize"], "#fabd2f")
        self.assertEqual(style["button_maximize"], "#b8bb26")
        self.assertEqual(style["radius"], 8)


if __name__ == "__main__":
    unittest.main()
