from contextlib import nullcontext
import importlib.util
from pathlib import Path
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


if __name__ == "__main__":
    unittest.main()
