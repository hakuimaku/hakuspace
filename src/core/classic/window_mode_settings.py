#!/usr/bin/env python3
# HAKU-DESC: Opens the Classic Window Mode dialog for the current Hyprland session.
# HAKU-META: {"v":1,"scope":"classic","kind":"adapter","domain":"settings","interface":"window_mode_settings.py"}
# HAKU-TAGS: hyprland, settings, gtk

import json
import os
from pathlib import Path
import re

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import Gdk, Gio, GLib, Gtk


REASONS = {
    "artifact_missing": "The prepared titlebar plugin is missing.",
    "manifest_unavailable": "The titlebar plugin has not been prepared.",
    "artifact_integrity": "The titlebar plugin failed its integrity check.",
    "invalid_file": "The prepared plugin or its manifest has invalid permissions or contents.",
    "invalid_json": "The prepared plugin manifest is invalid.",
    "abi_mismatch": "The titlebar plugin is incompatible with this Hyprland version.",
    "plugin_conflict": "An unowned titlebar plugin is loaded.",
    "other_session_active": "Another Hyprland session owns the titlebar plugin.",
    "config_errors": "Hyprland reported configuration errors.",
    "interrupted_transition": "A previous operation was interrupted. Recover to verify Tiling.",
    "recover_required": "Recover to verify Tiling before switching again.",
    "installation_rollback_disabled": "Floating is disabled after installation rollback. Verify and re-arm it after reinstalling.",
    "transition_busy": "A controller operation is in progress.",
    "window_policy_pending": "Window state is changing. Checking again…",
    "window_policy_unverified": "The window policy could not be verified. Recover to return to Tiling.",
    "window_worker_unverified": "The window policy worker stopped. Recover to return to Tiling.",
}
RECOVERY = {
    "recover_required", "interrupted_transition", "owned_plugin_missing", "window_policy_unavailable",
    "window_worker_unverified", "window_policy_unverified", "plugin_unverified",
}
ACTIONS = {
    "tiling": ("Tiling", "Switching to Tiling…", ["set", "tiling"]),
    "floating": ("Floating", "Switching to Floating…", ["set", "floating"]),
    "check": ("Check", "Checking controller…", ["check"]),
    "recover": ("Recover", "Recovering Tiling…", ["recover"]),
}


def explanation(reason):
    if not reason:
        return ""
    return REASONS.get(reason, "Controller reported " + reason.replace("_", " ") + ".")


def verified(data):
    return (
        isinstance(data, dict) and data.get("effective") in ("tiling", "floating", "unknown")
        and data.get("requested") in ("tiling", "floating")
        and type(data.get("prepared")) is bool and type(data.get("busy")) is bool
        and all(key in data and (data[key] is None or isinstance(data[key], str)) for key in ("reason", "quarantine"))
    )


class WindowModeDialog:
    def __init__(self, controller):
        self.controller = controller
        self.request = None
        self.action = None
        self.queued = None
        self.snapshot = None
        self.read_error = ""
        self.action_error = ""
        self.action_error_state = None

        self.dialog = Gtk.Dialog(title="Window Mode")
        self.dialog.set_default_size(450, -1)
        self.dialog.set_resizable(False)
        heading = Gtk.HeaderBar(title="Window Mode")
        heading.set_show_close_button(True)
        self.dialog.set_titlebar(heading)
        self.dialog.connect("destroy", lambda _dialog: Gtk.main_quit())
        self.dialog.connect("key-press-event", self.key_pressed)

        content = self.dialog.get_content_area()
        content.set_border_width(14)
        content.set_spacing(8)
        self.mode = self.add_label(content)
        self.plugin = self.add_label(content)
        self.message = self.add_label(content)
        buttons = Gtk.ButtonBox(orientation=Gtk.Orientation.HORIZONTAL)
        buttons.set_layout(Gtk.ButtonBoxStyle.START)
        buttons.set_spacing(6)
        content.pack_start(buttons, False, False, 0)

        self.buttons = {}
        for action, (label, _progress, _args) in ACTIONS.items():
            button = Gtk.Button.new_with_mnemonic("_" + label)
            button.connect("clicked", self.submit, action)
            buttons.add(button)
            self.buttons[action] = button

        self.dialog.show_all()
        self.update()
        GLib.timeout_add(900, self.refresh)
        self.refresh()

    @staticmethod
    def add_label(content):
        label = Gtk.Label(xalign=0)
        label.set_line_wrap(True)
        label.set_max_width_chars(54)
        content.pack_start(label, False, False, 0)
        return label

    @staticmethod
    def key_pressed(dialog, event):
        if event.keyval == Gdk.KEY_Escape:
            dialog.destroy()
            return True
        return False

    def update(self):
        data = self.snapshot or {}
        effective = "unknown" if self.action and self.action != "check" else data.get("effective", "unknown")
        reason = data.get("reason")
        busy = bool(self.action or data.get("busy"))
        self.mode.set_text("Effective mode: " + {"tiling": "Tiling", "floating": "Floating", "unknown": "Unverified"}[effective])
        if not data or data["busy"]:
            plugin = "Unverified"
        else:
            plugin = "Prepared for this Hyprland version" if data["prepared"] else "Not ready"
        self.plugin.set_text("Titlebar plugin: " + plugin)
        progress = ACTIONS[self.action][1] if self.action else explanation("transition_busy") if busy else ""
        status = explanation(reason)
        if data.get("effective") == "tiling" and reason == "config_errors":
            status = "The last switch failed because Hyprland reported configuration errors."
        text = progress or self.action_error or self.read_error or status
        self.message.set_text(text)
        self.message.set_visible(bool(text))

        for action, button in self.buttons.items():
            button.set_sensitive(self.action is None and self.allowed(action))

    def allowed(self, action):
        data = self.snapshot or {}
        if data.get("busy"):
            return False
        effective = data.get("effective")
        reason = data.get("reason")
        recover = bool(data and reason not in {"plugin_conflict", "other_session_active"}
                       and (data["quarantine"] is not None or reason in RECOVERY))
        if action == "check":
            return True
        if action == "recover":
            return recover
        if action == "tiling":
            return effective == "floating" and not recover
        return (action == "floating" and effective == "tiling" and data["prepared"] and not recover
                and reason not in {"plugin_conflict", "other_session_active"})

    def start(self, args):
        flags = Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE
        try:
            self.request = Gio.Subprocess.new([str(self.controller), *args], flags)
        except GLib.Error:
            self.request = None
            self.snapshot = None
            self.queued = None
            self.action = None
            self.read_error = "The Window Mode controller is unavailable."
            self.update()
        else:
            self.request.communicate_utf8_async(None, None, self.finished, args[0])

    def refresh(self):
        if self.request is None and self.action is None:
            self.start(["status"])
        return GLib.SOURCE_CONTINUE

    def submit(self, button, action):
        if self.action or not button.get_sensitive():
            return
        self.action_error = ""
        self.action_error_state = None
        self.action = action
        self.update()
        args = ACTIONS[action][2]
        if self.request is None:
            self.start(args)
        else:
            self.queued = args

    def finished(self, request, result, operation):
        self.request = None
        try:
            succeeded, output, errors = request.communicate_utf8_finish(result)
            succeeded = succeeded and request.get_successful()
        except GLib.Error:
            succeeded, output, errors = False, "", ""

        if operation == "status":
            try:
                data = json.loads(output)
                if not succeeded or not verified(data):
                    raise ValueError("Invalid controller status")
            except (TypeError, ValueError):
                self.snapshot = None
                self.read_error = "Window Mode could not be verified."
            else:
                self.snapshot = data
                self.read_error = ""
                if self.action_error and not data["busy"]:
                    state = tuple(data[key] for key in ("effective", "prepared", "quarantine", "reason"))
                    if self.action_error_state is None:
                        self.action_error_state = state
                    elif state != self.action_error_state:
                        self.action_error = ""
            if self.queued:
                args, self.queued = self.queued, None
                if self.allowed(self.action):
                    self.start(args)
                else:
                    self.action = None
            else:
                self.action = None
        else:
            if not succeeded:
                self.action_error = self.describe_error(operation, output, errors)
            self.start(["status"])
        self.update()

    @staticmethod
    def describe_error(operation, output, errors):
        try:
            reply = json.loads(output if operation == "check" and output else errors)
            reason = reply["reason"]
            text = explanation(reason)
            detail = reply.get("detail")
            if isinstance(detail, str) and detail != reason and reason not in {"config_errors", "transition_busy"}:
                text += " " + detail[:320]
            return text or "The controller could not complete the request."
        except (AttributeError, KeyError, TypeError, ValueError):
            return "The controller could not complete the request."


def main():
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    desktop = os.environ.get("XDG_CURRENT_DESKTOP", "").lower()
    if not re.fullmatch(r"[a-f0-9]{40}_[0-9]+_[0-9]+", signature) or desktop and "hyprland" not in desktop.split(":"):
        return 0

    directory = Path(os.environ.get("HAKU_BIN_DIR", str(Path.home() / ".local/bin")))
    WindowModeDialog(directory / "hyprland_mode_ctl.sh")
    Gtk.main()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
