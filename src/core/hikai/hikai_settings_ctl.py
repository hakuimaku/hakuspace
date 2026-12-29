#!/usr/bin/env python3
# HAKU-DESC: Validates, migrates and persists native Hikai shell preferences.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"settings","interface":"hikai_settings_ctl.py"}
# HAKU-TAGS: preferences, shell, validation
"""Validate and atomically persist native Hikai shell preferences."""
import copy
import ctypes
import fcntl
import hashlib
import io
import json
import os
import re
import secrets
import selectors
import signal
import stat
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path
from typing import NamedTuple

class Scalar(NamedTuple):
    catalog_id: str
    default: bool | int | str
    domain: tuple
    label: str
    description: str
    aliases: tuple = ()
    unit: str | None = None
    ui_step: int | None = None
    dependencies: tuple = ()

    @property
    def kind(self):
        return {bool: "boolean", int: "integer", str: "enum"}[type(self.default)]

    def accepts(self, value):
        if type(value) is not type(self.default):
            return False
        if self.kind == "integer":
            low, high, step = self.domain
            return low <= value <= high and value % step == 0
        return self.kind == "boolean" or value in self.domain


# This table owns the cataloged scalar preferences. QML retains its existing presentation.
FIELDS = {
    'shell.topbar.clock24h': Scalar('shell.topbar.clock24h', True, (),
        '24-hour clock', ''),
    'shell.topbar.clockSeconds': Scalar('shell.topbar.clockSeconds', False, (),
        'Show seconds', ''),
    'shell.topbar.weekStart': Scalar('shell.topbar.weekStart', 'monday', ('monday', 'sunday'),
        'Week starts on', ''),
    'shell.chrome.notificationTimeoutSeconds': Scalar('shell.chrome.notificationTimeoutSeconds', 5, (2, 30, 1),
        'Popup timeout', '', unit='s', ui_step=1),
    'shell.chrome.barVisibilityMode': Scalar('shell.chrome.barVisibilityMode', 'always', ('always', 'autohide'),
        'Shell visibility', 'Keep the active shell bar visible or reveal it when the pointer approaches the screen edge.', aliases=('visibility',)),
    'shell.chrome.notificationPopupPosition': Scalar('shell.chrome.notificationPopupPosition', 'center', ('center', 'anchor'),
        'Popup position', 'Show notification popups at the top center or attached to the Notification Center.'),
    'shell.chrome.actionLayerAnimation': Scalar('shell.chrome.actionLayerAnimation', 'scale', ('scale', 'fade', 'unfold', 'blur', 'slide'),
        'Open and close animation', 'Choose the transition style used when opening and closing Action Menu and Shutdown layers.'),
    'shell.chrome.hakuMenuHoverScale': Scalar('shell.chrome.hakuMenuHoverScale', '1.05', ('1.00', '1.05', '1.10'),
        'Hover scale', 'Choose how much rows and controls enlarge when hovered in HakuMenu.'),
    'shell.chrome.hakuMenuTabStyle': Scalar('shell.chrome.hakuMenuTabStyle', 'underline', ('underline', 'pill'),
        'Tab style', 'Choose how the Menu, Hub, and Performance tabs appear at the top of HakuMenu.'),
    'shell.chrome.hakuMenuAnimation': Scalar('shell.chrome.hakuMenuAnimation', 'expand', ('expand', 'slide', 'reveal'),
        'Open and close animation', 'Choose whether HakuMenu expands from the center, slides vertically, or reveals smoothly like the Agent layer.'),
    'shell.chrome.navigationOpenTrigger': Scalar('shell.chrome.navigationOpenTrigger', 'hover', ('hover', 'click'),
        'Logo trigger', 'Open Navigation on logo hover or scale on hover and open on click.'),
    'shell.chrome.hakuMenuOpenTrigger': Scalar('shell.chrome.hakuMenuOpenTrigger', 'hover', ('hover', 'click'),
        'Top edge trigger', 'Open HakuMenu on top edge hover or require a click while hovering.'),
    'shell.chrome.agentOpenTrigger': Scalar('shell.chrome.agentOpenTrigger', 'click', ('hover', 'click'),
        'Bottom edge trigger', 'Open Agent after hovering the bottom edge for 2 seconds, or require a click while hovering.'),
    'shell.appearance.baseRadius': Scalar('radius', 12, (0, 24, 1),
        'Shell radius', 'Round the corners of shell panels and controls.', aliases=('radius',), unit='px', ui_step=1),
    'shell.appearance.surfaceTone': Scalar('surface', 'dark', ('ink', 'dark', 'soft', 'slate'),
        'Surface tone', 'Choose the background tone used by shell panels.', aliases=('surface',)),
    'shell.appearance.colorMode': Scalar('colorMode', 'dark', ('dark', 'light'),
        'Theme Mode', 'Use a dark or light appearance for shell panels and controls.', aliases=('colorMode',)),
    'shell.appearance.workareaEdgeEmphasis': Scalar('shell.appearance.workareaEdgeEmphasis', True, (),
        'Shell edge border & shadow', 'Draw a subtle border and drop shadow where the shell meets the workarea.'),
    'shell.appearance.workareaEdgeBorder': Scalar('shell.appearance.workareaEdgeBorder', True, (),
        'Edge border', 'Draw a subtle border where the shell meets the workarea.',
        dependencies=(('shell.appearance.workareaEdgeEmphasis', True, 'collapse'),)),
    'shell.appearance.workareaEdgeBorderColor': Scalar('shell.appearance.workareaEdgeBorderColor', 'default', ('default', 'accent'),
        'Edge border color', 'Use the neutral theme border color or match the active accent color.',
        dependencies=(('shell.appearance.workareaEdgeEmphasis', True, 'collapse'), ('shell.appearance.workareaEdgeBorder', True, 'collapse'))),
    'shell.appearance.workareaEdgeShadow': Scalar('shell.appearance.workareaEdgeShadow', True, (),
        'Edge shadow', 'Cast a subtle drop shadow where the shell meets the workarea.',
        dependencies=(('shell.appearance.workareaEdgeEmphasis', True, 'collapse'),)),
    'shell.appearance.visualEcosystem': Scalar('shell.appearance.visualEcosystem', True, (),
        'Visual ecosystem', 'Automatically apply HakuSpace GTK, icon, and cursor themes across Hikai and Classic.'),
    'shell.appearance.visualEcosystemGtk': Scalar('shell.appearance.visualEcosystemGtk', True, (),
        'Sync GTK theme', 'Automatically apply Hikaide GTK theme for Dark and Light mode.',
        dependencies=(('shell.appearance.visualEcosystem', True, 'collapse'),)),
    'shell.appearance.visualEcosystemIcons': Scalar('shell.appearance.visualEcosystemIcons', True, (),
        'Sync icon theme', 'Automatically apply Hikaide-Symbols icons and match the active accent color.',
        dependencies=(('shell.appearance.visualEcosystem', True, 'collapse'),)),
    'shell.appearance.visualEcosystemCursor': Scalar('shell.appearance.visualEcosystemCursor', True, (),
        'Sync cursor theme', 'Automatically apply Haku cursor theme for Dark and Light mode.',
        dependencies=(('shell.appearance.visualEcosystem', True, 'collapse'),)),
    'shell.appearance.hyprbarFollowColorMode': Scalar('shell.appearance.hyprbarFollowColorMode', True, (),
        'Follow theme mode', 'Match Hyprbar colors to the active light or dark theme mode.'),
    'shell.appearance.hyprbarColorMode': Scalar('shell.appearance.hyprbarColorMode', 'dark', ('dark', 'light'),
        'Hyprbar color mode', 'Choose whether Hyprbar uses dark or light colors when not following theme mode.',
        dependencies=(('shell.appearance.hyprbarFollowColorMode', False, 'collapse'),)),
    'shell.sound.enabled': Scalar('shell.sound.enabled', True, (),
        'Sound effects', 'Play futuristic audio feedback for shell interactions and system events.'),
    'shell.sound.volume': Scalar('shell.sound.volume', 70, (0, 100, 1),
        'Volume', 'Adjust the master volume for Hikai sound effects.', unit='%', ui_step=5, dependencies=(('shell.sound.enabled', True, 'collapse'),)),
    'shell.sound.system': Scalar('shell.sound.system', True, (),
        'System & alerts', 'Notifications, focus timer, lock screen, screen recorder, power profile and OSD feedback.', dependencies=(('shell.sound.enabled', True, 'collapse'),)),
    'shell.sound.panels': Scalar('shell.sound.panels', True, (),
        'Drawers & navigation', 'Status bar drawers, Dashboard/Sidebar handoff and switching tabs.', dependencies=(('shell.sound.enabled', True, 'collapse'),)),
    'shell.sound.controls': Scalar('shell.sound.controls', True, (),
        'Buttons & controls', 'Button clicks, switches and slider ticks.', dependencies=(('shell.sound.enabled', True, 'collapse'),)),
    'shell.sound.hover': Scalar('shell.sound.hover', True, (),
        'Hover feedback', 'Subtle tactile sound when hovering status bar modules and interactive buttons.', dependencies=(('shell.sound.enabled', True, 'collapse'),)),
    'shell.roundedScreen.enabled': Scalar('shell.roundedScreen.enabled', True, (),
        'Rounded Screen', 'Round the outer corners and frame border around the desktop.'),
    'shell.roundedScreen.radius': Scalar('shell.roundedScreen.radius', 20, (0, 24, 1),
        'Screen corner radius', 'Round the outer corners of the desktop frame.', unit='px', ui_step=1,
        dependencies=(('shell.roundedScreen.enabled', True, 'collapse'),)),
    'shell.roundedScreen.borderThickness': Scalar('shell.roundedScreen.borderThickness', 4, (0, 6, 1),
        'Screen border', 'Set the width of the border around the desktop.', unit='px', ui_step=1,
        dependencies=(('shell.roundedScreen.enabled', True, 'collapse'),)),
    'shell.dock.visibilityMode': Scalar('shell.dock.visibilityMode', 'autohide', ('autohide', 'always'),
        'Dockbar visibility', 'Keep Dockbar visible or reveal it when the pointer approaches.', aliases=('visibility',), dependencies=(('runtime.layout.mode', ('topbar', 'leftbar'), 'disable'),)),
    'shell.dock.exclusiveSpace': Scalar('shell.dock.exclusiveSpace', False, (),
        'Reserve screen space', 'Reserve space for Dockbar so windows do not cover it.', dependencies=(('runtime.layout.mode', ('topbar', 'leftbar'), 'disable'),)),
    'shell.dock.iconSize': Scalar('shell.dock.iconSize', 36, (24, 72, 4),
        'Icon size', 'Set the app icon size in Taskbar and Dockbar.', unit='px', ui_step=4),
    'shell.dock.hoverLift': Scalar('shell.dock.hoverLift', 14, (0, 48, 1),
        'Hover lift', 'Raise app icons by this distance when hovered.', unit='px', ui_step=1),
    'shell.dock.hoverScale': Scalar('shell.dock.hoverScale', 0, (0, 100, 1),
        'Hover scale', 'Enlarge app icons by this percentage when hovered.', unit='%', ui_step=1),
    'shell.dock.showTrash': Scalar('shell.dock.showTrash', True, (),
        'Show Trash', 'Show the Trash shortcut beside app icons.'),
    'shell.dock.showDevices': Scalar('shell.dock.showDevices', True, (),
        'Show mounted devices', 'Show shortcuts to mounted storage devices beside app icons.'),
    'shell.topbar.workspaces': Scalar('shell.topbar.workspaces', True, (),
        'Workspaces', 'Show workspace indicators on the status bar.'),
    'shell.topbar.windowTitle': Scalar('shell.topbar.windowTitle', True, (),
        'Window title', 'Show the title of the focused window on the status bar.'),
    'shell.topbar.center': Scalar('shell.topbar.center', True, (),
        'Center module', 'Show media and system information in the center of Top Bar.'),
    'shell.topbar.cava': Scalar('shell.topbar.cava', True, (),
        'Cava', 'Show the audio visualizer beside the center module.'),
    'shell.topbar.tray': Scalar('shell.topbar.tray', True, (),
        'System tray', 'Show application tray icons on the status bar.'),
    'shell.topbar.quickControls': Scalar('shell.topbar.quickControls', True, (),
        'Quick controls', 'Show shortcuts for appearance, audio and battery controls.'),
    'shell.topbar.drawerOptions': Scalar('shell.topbar.drawerOptions', True, (),
        'Drawer options', 'Show the expandable options drawer for power profile, wallpaper workspace and screen recorder.'),
    'shell.topbar.clock': Scalar('shell.topbar.clock', True, (),
        'Clock', 'Show the date and time on the status bar.'),
    'shell.topbar.notifications': Scalar('shell.topbar.notifications', True, (),
        'Notifications', 'Show the notification indicator and notification center button.'),
    'shell.topbar.centerPromptEnabled': Scalar('shell.topbar.centerPromptEnabled', True, (),
        'Center periodic messages', 'Periodically show a greeting, encouragement, or sarcastic remark in the center module.', dependencies=(('shell.topbar.center', True, 'disable'),)),
    'shell.topbar.cavaStyle': Scalar('shell.topbar.cavaStyle', 'box', ('box', 'pill', 'fluid'),
        'Cava style', 'Choose the visualizer wave style: box, pill, or fluid.', dependencies=(('shell.topbar.cava', True, 'collapse'),)),
    'shell.idle.enabled': Scalar('idle-enabled', True, (),
        'Idle management', 'Run the dim, lock, screen-off and suspend sequence after inactivity.', aliases=('idle-enabled',)),
    'shell.idle.dimEnabled': Scalar('idle-dimEnabled', True, (),
        'Screen dim', 'Lower screen brightness after the dim interval.', aliases=('idle-dimEnabled',)),
    'shell.idle.dimTimeout': Scalar('idle-dimTimeout', 300, (10, 86400, 10),
        'Dim after', 'First delay in the cumulative idle sequence. Disabled stages contribute no delay.', aliases=('idle-dimTimeout',), unit='s', ui_step=10, dependencies=(('shell.idle.dimEnabled', True, 'disable'),)),
    'shell.idle.dimPercent': Scalar('idle-dimPercent', 10, (1, 100, 1),
        'Dim brightness', 'Lower screen brightness to this percentage while idle.', aliases=('idle-dimPercent',), unit='%', ui_step=1),
    'shell.idle.lockEnabled': Scalar('idle-lockEnabled', True, (),
        'Lock session', 'Lock the session at the lock milestone in the idle sequence.', aliases=('idle-lockEnabled',)),
    'shell.idle.lockTimeout': Scalar('idle-lockTimeout', 30, (10, 86400, 10),
        'Lock after dim', 'Add this delay to the enabled earlier stages when scheduling the idle lock.', aliases=('idle-lockTimeout',), unit='s', ui_step=10, dependencies=(('shell.idle.lockEnabled', True, 'disable'),)),
    'shell.idle.displayOffEnabled': Scalar('idle-displayOffEnabled', True, (),
        'Turn displays off', 'Turn the displays off at the screen-off milestone.', aliases=('idle-displayOffEnabled',)),
    'shell.idle.displayOffTimeout': Scalar('idle-displayOffTimeout', 30, (10, 86400, 10),
        'Screen off after lock', 'Add this delay to the enabled earlier stages when scheduling screen-off.', aliases=('idle-displayOffTimeout',), unit='s', ui_step=10, dependencies=(('shell.idle.displayOffEnabled', True, 'disable'),)),
    'shell.idle.suspendEnabled': Scalar('idle-suspendEnabled', True, (),
        'Suspend', 'Suspend the computer at the final idle milestone.', aliases=('idle-suspendEnabled',)),
    'shell.idle.suspendTimeout': Scalar('idle-suspendTimeout', 300, (10, 86400, 10),
        'Suspend after screen off', 'Add this delay to the enabled earlier stages when scheduling suspend.', aliases=('idle-suspendTimeout',), unit='s', ui_step=10, dependencies=(('shell.idle.suspendEnabled', True, 'disable'),)),
    'shell.idle.respectAppInhibitors': Scalar('idle-respectAppInhibitors', True, (),
        'Respect application inhibitors', 'Let applications delay idle actions while they request to stay awake.', aliases=('idle-respectAppInhibitors',)),
    'shell.idle.inhibitOnAudio': Scalar('idle-inhibitOnAudio', True, (),
        'Keep awake while audio is playing', 'Pause the idle countdown while audio is playing.', aliases=('idle-inhibitOnAudio',)),
}


# Preserve the historical document key order as well as the values.
def schema_defaults():
    values = {"version": 22, "chrome": {"statusEdge": "top"}}
    for setting_id, field in FIELDS.items():
        _, section, key = setting_id.split(".")
        values.setdefault(section, {})[key] = field.default
    values["topbar"].update(
        centerPromptInterval=300,
        centerPromptDuration=20,
        centerPromptList=
        ['System nominal. Ready when you are!',
         'May your coffee be strong and your builds green :)',
         "Still procrastinating, or is this 'research'? o_O",
         'Hydrate. Unclench your jaw. Fix your posture. :O',
         'Time for a sip of water. Stay hydrated. :D',
         'Blink more. Give your eyes a quick rest. :(',
         'Posture check: sit up straight, drop shoulders. ^_^']
    )
    return values


DEFAULTS = schema_defaults()
CHROME_ALLOWED = {"statusEdge": ("top", "left"), **{
    setting_id.rsplit(".", 1)[1]: field.domain for setting_id, field in FIELDS.items()
    if setting_id.startswith("shell.chrome.")
}}
SOUND_VOLUME_MIN, SOUND_VOLUME_MAX, _ = FIELDS["shell.sound.volume"].domain
SETTINGS_PROTOCOL = 1
RUNTIME_SETTINGS_PROTOCOL = 2
EXTENDED_RUNTIME_PROTOCOL = 5
DOMAIN_RUNTIME_PROTOCOL = 6
BASE_RADIUS = "shell.appearance.baseRadius"
SCREEN_RADIUS = "shell.roundedScreen.radius"
GEOMETRY_IDS = (BASE_RADIUS, SCREEN_RADIUS)
GEOMETRY_PROVIDER = "hakuspace.hikai.geometry"
MUTATION_SETTINGS_PROTOCOL = 3
SCALAR_SETTINGS_PROTOCOL = 4
SETTINGS_PROVIDER = "hakuspace.hikai.shell"
RUNTIME_VERSION = 1
RUNTIME_IDS = ("shell.sound.volume", "shell.sound.controls", "shell.sound.hover")
SOUND_VOLUME_ID = "shell.sound.volume"
EXTENDED_RUNTIME_IDS = (*RUNTIME_IDS, "shell.sound.system", "shell.sound.panels")
CHROME_IDS = ("shell.topbar.clock", "shell.topbar.windowTitle", "shell.dock.showTrash", "shell.dock.showDevices")
CHROME_PROVIDER = "hakuspace.hikai.chrome"
DOCK_DEVICES = "shell.dock.showDevices"
HOVER_LIFT = "shell.dock.hoverLift"
HOVER_SCALE = "shell.dock.hoverScale"
TAB_STYLE = "shell.chrome.hakuMenuTabStyle"
VISUAL_IDS = (HOVER_LIFT, HOVER_SCALE, TAB_STYLE)
VISUAL_DOMAIN = "visual-effects"
VISUAL_PROVIDER = "hakuspace.hikai.visual-effects"
RUNTIME_DOMAINS = {"sound": EXTENDED_RUNTIME_IDS, "geometry": GEOMETRY_IDS}
QUERY_DOMAINS = {**RUNTIME_DOMAINS, "chrome": CHROME_IDS, VISUAL_DOMAIN: VISUAL_IDS}
FIXTURE_MUTATION_IDS = ("shell.sound.volume", "shell.sound.controls", "shell.sound.hover")
OWNER_MUTATION_IDS = (*FIXTURE_MUTATION_IDS, "shell.sound.system", "shell.sound.panels")
MUTATION_TARGETS = {
    "shell.sound.volume": ("sound", "volume", "sound"),
    "shell.sound.controls": ("sound", "controls", "sound"),
    "shell.sound.hover": ("sound", "hover", "sound"),
    "shell.sound.system": ("sound", "system", "sound"),
    "shell.sound.panels": ("sound", "panels", "sound"),
    "shell.appearance.baseRadius": ("appearance", "baseRadius", "geometry"),
    "shell.roundedScreen.radius": ("roundedScreen", "radius", "geometry"),
    "shell.topbar.clock": ("topbar", "clock", "chrome"),
    "shell.topbar.windowTitle": ("topbar", "windowTitle", "chrome"),
    "shell.dock.showTrash": ("dock", "showTrash", "chrome"),
    "shell.dock.showDevices": ("dock", "showDevices", "chrome"),
    HOVER_LIFT: ("dock", "hoverLift", VISUAL_DOMAIN),
    HOVER_SCALE: ("dock", "hoverScale", VISUAL_DOMAIN),
    TAB_STYLE: ("chrome", "hakuMenuTabStyle", VISUAL_DOMAIN),
}
RUNTIME_PROVIDER = "hakuspace.hikai.sound"
REVISION = re.compile(r"sha256:[a-f0-9]{64}", re.ASCII)
INSTANCE_ID = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9_-]{5,63}", re.ASCII)
REQUEST_BYTES = 2048
RESPONSE_BYTES = 16384
PREFERENCES_BYTES = 262144
MAX_SETTING_IDS = 10
SCALAR_OPERATIONS = ("capabilities", "list", "describe", "get")
MAX_SCALAR_IDS = 256
MAX_SCALAR_PAGE = 24
MAX_SETTING_ID_BYTES = 96
SETTING_ID = re.compile(r"[A-Za-z][A-Za-z0-9]*(?:\.[A-Za-z][A-Za-z0-9]*){1,4}", re.ASCII)
REQUEST_ID = re.compile(r"[a-zA-Z0-9_-]{1,48}", re.ASCII)
PILOT_LABELS = {
    "shell.sound.enabled": ("Sound effects", "Enable audio feedback for Hikai interactions and system events."),
    "shell.sound.volume": ("Sound effects volume", "Adjust Hikai sound-effects gain in percent."),
    "shell.sound.system": ("System and alert sounds", "Play Hikai cues for alerts and system events."),
    "shell.sound.panels": ("Drawer and navigation sounds", "Play Hikai cues for drawers, panels and tab changes."),
    "shell.sound.controls": ("Button and control sounds", "Play Hikai cues for buttons, switches and sliders."),
    "shell.sound.hover": ("Hover feedback", "Play Hikai cues when hovering over supported controls."),
    "shell.chrome.barVisibilityMode": ("Shell bar visibility", "Keep the active shell bar visible or reveal it at the screen edge."),
    "shell.chrome.navigationOpenTrigger": ("Navigation logo trigger", "Choose whether hovering or clicking the logo opens Navigation."),
    "shell.dock.showTrash": ("Show Trash", "Show the Trash shortcut beside app icons when Taskbar or Dockbar app content is active."),
    "shell.dock.showDevices": ("Show mounted devices", "Show eligible mounted devices when Taskbar or Dockbar app content is active."),
}


def validate(values, partial=False):
    """Reject unknown fields and exact-type mismatches in documents or patches."""
    if type(values) is not dict or set(values) - set(DEFAULTS):
        raise ValueError("expected a shell settings object with known fields")
    if not partial and set(values) != set(DEFAULTS):
        raise ValueError("missing shell settings fields")
    if "version" in values and (type(values["version"]) is not int or values["version"] != 22):
        raise ValueError("unsupported schema version")
    for section in ("appearance", "roundedScreen", "topbar", "dock", "idle", "chrome", "sound"):
        if section not in values:
            continue
        # Validate sections before merging so an invalid patch cannot erase data.
        fields = values[section]
        if type(fields) is not dict or set(fields) - set(DEFAULTS[section]):
            raise ValueError(f"{section}: unknown fields or invalid object")
        if not partial and set(fields) != set(DEFAULTS[section]):
            raise ValueError(f"{section}: missing fields")
        for key, value in fields.items():
            field = FIELDS.get(f"shell.{section}.{key}")
            if field is not None:
                valid = field.accepts(value)
            elif key == "statusEdge":
                valid = type(value) is str and value in CHROME_ALLOWED[key]
            elif key == "centerPromptInterval":
                valid = type(value) is int and 10 <= value <= 86400
            elif key == "centerPromptDuration":
                valid = type(value) is int and 3 <= value <= 120
            else:
                valid = (type(value) is list
                         and all(type(item) is str and item.strip() and not any(ch in item for ch in "\r\n\0") for item in value)
                         and len(set(value)) == len(value))
            if not valid:
                raise ValueError(f"{section}.{key}: invalid value")
    return values


def migrate(values):
    """Upgrade legacy preferences in memory while preserving every valid user choice."""
    original_version = values.get("version") if type(values) is dict else None
    if type(original_version) is int and original_version == 1:
        if set(values) != {"version", "appearance", "topbar"} or type(values["topbar"]) is not dict:
            raise ValueError("invalid version 1 shell settings")
        # Legacy module omissions use their original enabled defaults.
        v1_topbar = values["topbar"]
        v1_keys = {"workspaces", "windowTitle", "center", "cava", "tray", "quickControls", "recorder", "clock", "notifications"}
        if set(v1_topbar) - v1_keys or any(type(v) is not bool for v in v1_topbar.values()):
            raise ValueError("topbar: invalid value")
        upgraded = copy.deepcopy(values)
        upgraded.update(version=2, roundedScreen=copy.deepcopy(DEFAULTS["roundedScreen"]))
        upgraded["topbar"] = {k: v for k, v in DEFAULTS["topbar"].items() if k not in ("drawerOptions", "cavaStyle")} | v1_topbar
        upgraded["topbar"].setdefault("recorder", True)
        upgraded["topbar"].setdefault("cavaStyle", "box")
        values = upgraded
    if type(original_version) is int and original_version in (1, 2):
        if set(values) != {"version", "appearance", "roundedScreen", "topbar"}:
            raise ValueError("invalid version 2 shell settings")
        values = copy.deepcopy(values)
        values.update(version=6, dock=copy.deepcopy(DEFAULTS["dock"]))
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 3:
        if type(values.get("dock")) is not dict or set(values["dock"]) != {"visibilityMode", "exclusiveSpace", "iconSize"}:
            raise ValueError("invalid version 3 shell settings")
        values = copy.deepcopy(values)
        values["dock"].update(hoverLift=14, hoverScale=0)
    if type(original_version) is int and original_version in (3, 4):
        if type(values.get("dock")) is not dict or set(values["dock"]) != {"visibilityMode", "exclusiveSpace", "iconSize", "hoverLift", "hoverScale"}:
            raise ValueError("invalid legacy Dock settings")
        values = copy.deepcopy(values)
        values["version"] = 6
        values["dock"].update(showTrash=True, showDevices=True)
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 5:
        values = copy.deepcopy(values)
        if type(values.get("dock")) is not dict or values["dock"].pop("style", None) not in ("dock", "bar"):
            raise ValueError("invalid version 5 Dock style")
        values["version"] = 6
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 6:
        if type(values.get("appearance")) is not dict or set(values["appearance"]) != {"baseRadius", "surfaceTone"}:
            raise ValueError("invalid version 6 appearance")
        values = copy.deepcopy(values)
        values["version"] = 7
        values["appearance"]["colorMode"] = "dark"
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 7:
        if set(values) != set(DEFAULTS) - {"idle", "chrome", "sound"}:
            raise ValueError("invalid version 7 shell settings")
        values = copy.deepcopy(values)
        values.update(version=9, idle=copy.deepcopy(DEFAULTS["idle"]))
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 8:
        if set(values) != set(DEFAULTS) - {"chrome", "sound"}:
            raise ValueError("invalid version 8 shell settings")
        values = copy.deepcopy(values)
        values["version"] = 9
        if type(values.get("idle")) is not dict or set(values["idle"]) != set(DEFAULTS["idle"]):
            raise ValueError("invalid version 8 idle settings")
        values["idle"]["inhibitOnAudio"] = False
        for stage in ("dim", "lock", "displayOff", "suspend"):
            tk = stage + "Timeout"
            if tk in values["idle"] and isinstance(values["idle"][tk], int) and values["idle"][tk] % 10 != 0:
                values["idle"][tk] = max(10, round(values["idle"][tk] / 10) * 10)
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 9:
        if "idle" in values and isinstance(values["idle"], dict):
            for stage in ("dim", "lock", "displayOff", "suspend"):
                tk = stage + "Timeout"
                if tk in values["idle"] and isinstance(values["idle"][tk], int) and values["idle"][tk] % 10 != 0:
                    values = copy.deepcopy(values)
                    values["idle"][tk] = max(10, round(values["idle"][tk] / 10) * 10)
        values = copy.deepcopy(values)
        values["version"] = 10
        # Preserve the former shared Quick Controls gate when splitting Power Profile.
        if type(values.get("topbar")) is dict:
            values["topbar"].setdefault("powerProfile", values["topbar"].get("quickControls", True))
            values["topbar"].setdefault("wallpaperWorkspace", True)
            values["topbar"].setdefault("cavaStyle", "box")
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 10:
        if set(values) not in (set(DEFAULTS) - {"chrome", "sound"}, set(DEFAULTS) - {"chrome"}):
            raise ValueError("invalid version 10 shell settings")
        values = copy.deepcopy(values)
        values.update(version=11, chrome=copy.deepcopy(DEFAULTS["chrome"]))
        if type(values.get("topbar")) is dict:
            values["topbar"].setdefault("cavaStyle", "box")
            for key in ("centerPromptEnabled", "centerPromptInterval", "centerPromptDuration", "centerPromptList"):
                values["topbar"].setdefault(key, copy.deepcopy(DEFAULTS["topbar"][key]))
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 11:
        values = copy.deepcopy(values)
        values["version"] = 12
        if type(values.get("chrome")) is dict:
            for key, default_val in DEFAULTS["chrome"].items():
                values["chrome"].setdefault(key, default_val)
        if type(values.get("topbar")) is dict:
            values["topbar"].setdefault("cavaStyle", "box")
            for key in ("centerPromptEnabled", "centerPromptInterval", "centerPromptDuration", "centerPromptList"):
                values["topbar"].setdefault(key, copy.deepcopy(DEFAULTS["topbar"][key]))
            legacy = [values["topbar"].pop(k) for k in ("powerProfile", "wallpaperWorkspace", "recorder") if k in values["topbar"]]
            if "drawerOptions" not in values["topbar"]:
                values["topbar"]["drawerOptions"] = any(bool(v) for v in legacy) if legacy else True
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 12:
        values = copy.deepcopy(values)
        if type(values.get("chrome")) is dict:
            for key in ("notificationPopupPosition", "actionLayerAnimation", "hakuMenuHoverScale", "hakuMenuTabStyle", "navigationOpenTrigger", "hakuMenuOpenTrigger"):
                current = values["chrome"].get(key)
                if key not in values["chrome"] or type(current) is not str or current not in CHROME_ALLOWED[key]:
                    values["chrome"][key] = DEFAULTS["chrome"][key]
        if type(values.get("topbar")) is dict:
            for key in ("centerPromptEnabled", "centerPromptInterval", "centerPromptDuration", "centerPromptList"):
                if key not in values["topbar"]:
                    values["topbar"][key] = copy.deepcopy(DEFAULTS["topbar"][key])
        values["version"] = 13
        values.setdefault("sound", copy.deepcopy(DEFAULTS["sound"]))
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 13:
        values = copy.deepcopy(values)
        if type(values.get("chrome")) is dict:
            current = values["chrome"].get("hakuMenuAnimation")
            if "hakuMenuAnimation" not in values["chrome"] or type(current) is not str or current not in CHROME_ALLOWED["hakuMenuAnimation"]:
                values["chrome"]["hakuMenuAnimation"] = DEFAULTS["chrome"]["hakuMenuAnimation"]
        values["version"] = 14
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 14:
        values = copy.deepcopy(values)
        if type(values.get("chrome")) is dict:
            for key in ("barVisibilityMode", "hakuMenuAnimation"):
                current = values["chrome"].get(key)
                if key not in values["chrome"] or type(current) is not str or current not in CHROME_ALLOWED[key]:
                    values["chrome"][key] = DEFAULTS["chrome"][key]
        values["version"] = 15
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 15:
        values = copy.deepcopy(values)
        if type(values.get("chrome")) is dict:
            current = values["chrome"].get("agentOpenTrigger")
            if "agentOpenTrigger" not in values["chrome"] or type(current) is not str or current not in CHROME_ALLOWED["agentOpenTrigger"]:
                values["chrome"]["agentOpenTrigger"] = DEFAULTS["chrome"]["agentOpenTrigger"]
        values["version"] = 16
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 16:
        values = copy.deepcopy(values)
        if type(values.get("appearance")) is dict:
            current = values["appearance"].get("workareaEdgeEmphasis")
            if "workareaEdgeEmphasis" not in values["appearance"] or type(current) is not bool:
                values["appearance"]["workareaEdgeEmphasis"] = DEFAULTS["appearance"]["workareaEdgeEmphasis"]
        values["version"] = 17
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 17:
        values = copy.deepcopy(values)
        if type(values.get("appearance")) is dict:
            current = values["appearance"].get("visualEcosystem")
            if "visualEcosystem" not in values["appearance"] or type(current) is not bool:
                values["appearance"]["visualEcosystem"] = DEFAULTS["appearance"]["visualEcosystem"]
        values["version"] = 18
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 18:
        values = copy.deepcopy(values)
        if type(values.get("appearance")) is dict:
            for key in ("visualEcosystemGtk", "visualEcosystemIcons", "visualEcosystemCursor"):
                current = values["appearance"].get(key)
                if key not in values["appearance"] or type(current) is not bool:
                    values["appearance"][key] = DEFAULTS["appearance"][key]
        values["version"] = 19
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 19:
        values = copy.deepcopy(values)
        if type(values.get("appearance")) is dict:
            follow = values["appearance"].get("hyprbarFollowColorMode")
            if "hyprbarFollowColorMode" not in values["appearance"] or type(follow) is not bool:
                values["appearance"]["hyprbarFollowColorMode"] = DEFAULTS["appearance"]["hyprbarFollowColorMode"]
            mode = values["appearance"].get("hyprbarColorMode")
            if "hyprbarColorMode" not in values["appearance"] or mode not in ("dark", "light"):
                values["appearance"]["hyprbarColorMode"] = DEFAULTS["appearance"]["hyprbarColorMode"]
        values["version"] = 20
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 20:
        values = copy.deepcopy(values)
        for section, keys in (("topbar", ("clock24h", "clockSeconds", "weekStart")),
                              ("chrome", ("notificationTimeoutSeconds",))):
            if type(values.get(section)) is dict:
                for key in keys:
                    values[section].setdefault(key, DEFAULTS[section][key])
        values["version"] = 21
        return migrate(values)[0], True
    if type(original_version) is int and original_version == 21:
        values = copy.deepcopy(values)
        if type(values.get("appearance")) is dict:
            for key in ("workareaEdgeBorder", "workareaEdgeShadow"):
                current = values["appearance"].get(key)
                if key not in values["appearance"] or type(current) is not bool:
                    values["appearance"][key] = DEFAULTS["appearance"][key]
            color = values["appearance"].get("workareaEdgeBorderColor")
            if "workareaEdgeBorderColor" not in values["appearance"] or color not in ("default", "accent"):
                values["appearance"]["workareaEdgeBorderColor"] = DEFAULTS["appearance"]["workareaEdgeBorderColor"]
        if type(values.get("roundedScreen")) is dict:
            enabled = values["roundedScreen"].get("enabled")
            if "enabled" not in values["roundedScreen"] or type(enabled) is not bool:
                values["roundedScreen"]["enabled"] = DEFAULTS["roundedScreen"]["enabled"]
        values["version"] = 22
        return validate(values), True
    return validate(values), False


def open_parent(path, create):
    """Walk directories without following symlinks, retaining a stable parent fd."""
    parent_fd = os.open(path.anchor, os.O_RDONLY | os.O_DIRECTORY)
    try:
        for part in path.parts[1:-1]:
            if create:
                try:
                    os.mkdir(part, mode=0o700, dir_fd=parent_fd)
                except FileExistsError:
                    pass
            next_fd = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent_fd)
            os.close(parent_fd)
            parent_fd = next_fd
        return parent_fd
    except BaseException:
        os.close(parent_fd)
        raise


@contextmanager
def open_preferences(parent_fd, name):
    """Pin a regular user-owned entry before opening its contents."""
    fd = os.open(name, os.O_PATH | os.O_NOFOLLOW | os.O_CLOEXEC, dir_fd=parent_fd)
    try:
        metadata = os.fstat(fd)
        if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.getuid():
            raise ValueError("settings must be a regular file owned by the current user")
        with open(f"/proc/self/fd/{fd}", "rb", buffering=0) as stream:
            yield stream, metadata
    finally:
        os.close(fd)


def read_file(parent_fd, name):
    """Read regular user-owned files; absent preferences use private defaults."""
    try:
        with open_preferences(parent_fd, name) as (stream, metadata):
            with io.TextIOWrapper(stream) as text:
                values, migrated = migrate(json.load(text))
            return values, stat.S_IMODE(metadata.st_mode) & 0o640, migrated
    except FileNotFoundError:
        return copy.deepcopy(DEFAULTS), 0o600, False


def encoded_preferences(values):
    return (json.dumps(values, indent=2) + "\n").encode("ascii")


def replace_file(parent_fd, name, values, mode, *, before_replace=None):
    """Flush a sibling temporary file before replacing the canonical directory entry."""
    # Use the open directory fd so parent renames cannot redirect this write.
    fd, temp_path = tempfile.mkstemp(prefix=".hikai-shell-", dir=f"/proc/self/fd/{parent_fd}")
    temp_name = Path(temp_path).name
    try:
        payload = encoded_preferences(values)
        with os.fdopen(fd, "wb") as stream:
            os.fchmod(stream.fileno(), mode)
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
            prepared = os.fstat(stream.fileno())
        # Recheck target ownership and type immediately before replacement.
        try:
            metadata = os.stat(name, dir_fd=parent_fd, follow_symlinks=False)
            if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.getuid():
                raise ValueError("unsafe settings target")
        except FileNotFoundError:
            pass
        if before_replace is not None:
            before_replace(prepared, temp_name)
        os.replace(temp_name, name, src_dir_fd=parent_fd, dst_dir_fd=parent_fd)
        os.fsync(parent_fd)
        return document_revision(payload)
    finally:
        try:
            os.unlink(temp_name, dir_fd=parent_fd)
        except FileNotFoundError:
            pass


def run(action):
    """Persist shell edits and synchronize explicitly saved Dock icon sizes."""
    if action not in ("read", "write", "check", "reset"):
        raise ValueError("usage: hikai_settings_ctl.py read|write|check|reset")
    override = os.environ.get("HAKUSPACE_HIKAI_SETTINGS_FILE")
    path = Path(os.path.abspath(override or canonical_preferences()))
    if action == "read":
        _, values, source, revision = preference_snapshot(path)
        return {"ok": True, "path": str(path), "values": values,
                "needsMigration": source == "migrated_in_memory",
                "observation": store_observation(revision, source, override)}
    ui_base = os.environ.get("HAKUSPACE_HIKAI_UI_BASE") if action == "write" else None
    try:
        parent_fd = open_parent(path, action in ("write", "reset"))
    except FileNotFoundError:
        return {"ok": True, "path": str(path), "values": copy.deepcopy(DEFAULTS), "needsMigration": False}
    try:
        fcntl.flock(parent_fd, fcntl.LOCK_EX)
        if ui_base is None:
            values, mode, migrated = read_file(parent_fd, path.name)
        else:
            contents, metadata = read_bounded_file(parent_fd, path.name)
            if ui_base != (document_revision(contents) if contents is not None else "missing"):
                raise SettingsProtocolError("Preferences changed on disk. Review the refreshed draft before applying.")
            values, migrated = migrate(strict_json(contents)) if contents is not None else (copy.deepcopy(DEFAULTS), False)
            mode = stat.S_IMODE(metadata.st_mode) & 0o640 if metadata else 0o600
        if action == "write":
            patch = validate(json.loads(os.environ.get("HAKUSPACE_HIKAI_SETTINGS_JSON", "")), partial=True)
            for section in ("appearance", "roundedScreen", "topbar", "dock", "idle", "chrome", "sound"):
                values[section].update(patch.get(section, {}))
            validate(values)
        elif action == "reset":
            values = copy.deepcopy(DEFAULTS)
        if action in ("write", "reset"):
            if action == "reset" or "iconSize" in patch.get("dock", {}):
                # Import after initialization because pins reuse this module's safe path walker.
                sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "shared"))
                from pinned_apps_ctl import run as update_pins
                update_pins("size", [str(values["dock"]["iconSize"])])
            revision = replace_file(parent_fd, path.name, values, mode)
            return {"ok": True, "path": str(path), "values": values, "needsMigration": False,
                    "observation": store_observation(revision, "persisted", override)}
        return {"ok": True, "path": str(path), "values": values,
                "needsMigration": migrated and action in ("read", "check")}
    finally:
        os.close(parent_fd)


def setting_definition(setting_id):
    _, section, key = setting_id.split(".")
    label, description = PILOT_LABELS[setting_id]
    default = DEFAULTS[section][key]
    value_type, constraints = "boolean", {}
    unit = ui_step = None
    if section == "chrome":
        value_type, constraints = "enum", {"values": list(CHROME_ALLOWED[key])}
    elif type(default) is int:
        value_type = "integer"
        constraints = {"minimum": SOUND_VOLUME_MIN, "maximum": SOUND_VOLUME_MAX, "step": None}
        unit, ui_step = "%", 5
    sound_dependency = section == "sound" and key != "enabled"
    requirements = []
    if section == "sound":
        requirements = ["sound_effects_backend_ready"]
    elif section == "dock":
        requirements = ["taskbar_or_dockbar_app_content_active"]
    elif key == "navigationOpenTrigger":
        requirements = ["navigation_logo_present"]
    return {
        "id": setting_id, "storage_key": f"{section}.{key}", "label": label, "description": description,
        "provider": SETTINGS_PROVIDER, "type": value_type, "default": default, "default_source": "schema_16",
        "constraints": constraints, "unit": unit, "ui_step": ui_step, "effect": "live_binding",
        "dependencies": ([{"id": "shell.sound.enabled", "equals": True, "ui": "collapse"}]
                         if sound_dependency else []),
        "conditions": {"shells": ["hikai"], "compositors": ["hyprland", "niri", "mango"],
                       "runtime_requirements": requirements},
        "availability": {"status": "supported", "reason": "qualified_pilot_read"},
        "access": {"read": True, "write": False, "verify_runtime": False},
    }


class SettingsProtocolError(ValueError):
    pass


def unique_fields(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate JSON key")
        result[key] = value
    return result


def reject_json_constant(_):
    raise ValueError("non-JSON constant")


def strict_json(data):
    return json.loads(data.decode("utf-8"), object_pairs_hook=unique_fields, parse_constant=reject_json_constant)


def canonical_preferences():
    return Path.home() / "hakucfg/hikai/hikai-shell.json"


def document_revision(contents):
    return "sha256:" + hashlib.sha256(contents).hexdigest()


def store_observation(revision, source, override):
    return {"revision": revision, "source": source, "canonical": not bool(override)}


def read_bounded_file(parent, name):
    try:
        with open_preferences(parent, name) as (stream, before):
            if before.st_size > PREFERENCES_BYTES:
                raise SettingsProtocolError("preferences_too_large")
            contents = stream.read(PREFERENCES_BYTES + 1)
            after = os.fstat(stream.fileno())
            try:
                current = os.stat(name, dir_fd=parent, follow_symlinks=False)
            except FileNotFoundError:
                raise SettingsProtocolError("preferences_changed") from None
            signatures = {(s.st_dev, s.st_ino, s.st_size, s.st_mtime_ns, s.st_ctime_ns)
                          for s in (before, after, current)}
            if len(signatures) != 1:
                raise SettingsProtocolError("preferences_changed")
            if len(contents) > PREFERENCES_BYTES:
                raise SettingsProtocolError("preferences_too_large")
            return contents, before
    except FileNotFoundError:
        return None, None


def preference_snapshot(path=None):
    path = canonical_preferences() if path is None else path
    try:
        parent = open_parent(path, False)
    except FileNotFoundError:
        return None, copy.deepcopy(DEFAULTS), "default_derived", None
    until = time.monotonic() + 0.25
    try:
        while True:
            try:
                fcntl.flock(parent, fcntl.LOCK_SH | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                remaining = until - time.monotonic()
                if remaining <= 0:
                    raise SettingsProtocolError("preferences_busy") from None
                time.sleep(min(0.01, remaining))
        contents, _ = read_bounded_file(parent, path.name)
    finally:
        os.close(parent)
    if contents is None:
        return None, copy.deepcopy(DEFAULTS), "default_derived", None
    raw = strict_json(contents)
    values, migrated = migrate(raw)
    return raw, values, "migrated_in_memory" if migrated else "persisted", document_revision(contents)


def setting_value(setting_id, raw, values, source):
    _, section, key = setting_id.split(".")
    value = values[section][key]
    existing_section = raw.get(section) if raw else None
    original = existing_section.get(key) if isinstance(existing_section, dict) else None
    quality = ("persisted" if type(original) is type(value) and original == value else source)
    state = {"source": quality, "value": value}
    if quality == "persisted":
        state["persisted"] = original
    dependency = {"status": "none"}
    if section == "sound" and key != "enabled":
        enabled = values["sound"]["enabled"]
        dependency = {"status": "satisfied" if enabled else "inactive", "id": "shell.sound.enabled",
                      "evidence": "preference_snapshot"}
    definition = setting_definition(setting_id)
    return {"id": setting_id, "type": definition["type"], "unit": definition["unit"],
            "preference": state, "dependency": dependency,
            "effective": {"status": "unverified", "reason": "no_authoritative_runtime_observation"}}


class RuntimeObservationError(ValueError):
    pass


def runtime_environment():
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", ""))
    if not runtime.is_absolute():
        raise RuntimeObservationError("runtime_directory_unavailable")
    info = runtime.lstat()
    if (not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid()
            or stat.S_IMODE(info.st_mode) != 0o700 or runtime.resolve(strict=True) != runtime):
        raise RuntimeObservationError("runtime_directory_unavailable")
    config = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    if not config.is_absolute():
        raise RuntimeObservationError("runtime_configuration_unavailable")
    env = {"HOME": str(Path.home()), "LANG": "C.UTF-8", "XDG_RUNTIME_DIR": str(runtime),
           "XDG_CONFIG_HOME": str(config)}
    display = os.environ.get("WAYLAND_DISPLAY")
    if display:
        if not re.fullmatch(r"[A-Za-z0-9_.-]{1,64}", display) or display in (".", ".."):
            raise RuntimeObservationError("runtime_display_unavailable")
        socket = (runtime / display).lstat()
        if not stat.S_ISSOCK(socket.st_mode) or socket.st_uid != os.getuid():
            raise RuntimeObservationError("runtime_display_unavailable")
        env["WAYLAND_DISPLAY"] = display
    return env, (config / "quickshell/hakuspace/shell.qml").resolve(strict=True)


@contextmanager
def trusted_quickshell():
    path = Path("/usr/bin/quickshell")
    for directory in path.parents:
        info = directory.lstat()
        if not stat.S_ISDIR(info.st_mode) or info.st_uid != 0 or info.st_mode & 0o022:
            raise RuntimeObservationError("untrusted_runtime_client")
    fd = os.open(path, os.O_PATH | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != 0 or info.st_mode & 0o022 or not info.st_mode & 0o111:
            raise RuntimeObservationError("untrusted_runtime_client")
        yield fd, info
    finally:
        os.close(fd)


_quickshell_subprocesses = 0


def quickshell_command(fd, args, env, deadline, count, limit):
    global _quickshell_subprocesses
    if time.monotonic() >= deadline:
        raise RuntimeObservationError("runtime_timeout")
    with subprocess.Popen([f"/proc/self/fd/{fd}", *args], stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, pass_fds=(fd,),
                          cwd="/", env=env) as child, selectors.DefaultSelector() as selector:
        count[0] += 1
        _quickshell_subprocesses += 1
        try:
            selector.register(child.stdout, selectors.EVENT_READ)
            output = bytearray()
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0 or not selector.select(remaining):
                    raise RuntimeObservationError("runtime_timeout")
                data = os.read(child.stdout.fileno(), min(4096, limit + 1 - len(output)))
                if not data:
                    break
                output.extend(data)
                if len(output) > limit:
                    raise RuntimeObservationError("runtime_output_too_large")
            if child.wait(timeout=max(0.0, deadline - time.monotonic())) != 0:
                raise RuntimeObservationError("runtime_ipc_unavailable")
        except subprocess.TimeoutExpired:
            raise RuntimeObservationError("runtime_timeout") from None
        finally:
            if child.returncode is None:
                child.kill()
                child.wait()
    try:
        if args[0] == "list" and output.strip() == b"No running instances.":
            return []
        return strict_json(output)
    except (ValueError, RecursionError):
        raise RuntimeObservationError("invalid_runtime_response") from None


def runtime_session(rows, config):
    if not isinstance(rows, list) or len(rows) > 32:
        raise RuntimeObservationError("invalid_runtime_response")
    matches = []
    for row in rows:
        if not isinstance(row, dict) or not isinstance(row.get("config_path"), str):
            raise RuntimeObservationError("invalid_runtime_response")
        if Path(row["config_path"]).resolve() != config:
            continue
        instance, shell_id, pid = (row.get(key) for key in ("id", "shell_id", "pid"))
        if (not isinstance(instance, str) or not INSTANCE_ID.fullmatch(instance)
                or not isinstance(shell_id, str) or not INSTANCE_ID.fullmatch(shell_id)
                or type(pid) is not int or not 1 <= pid <= 2**31 - 1):
            raise RuntimeObservationError("invalid_runtime_response")
        matches.append((instance, shell_id, pid))
    if len(matches) != 1:
        raise RuntimeObservationError("ambiguous_runtime" if matches else "runtime_absent")
    return matches[0]


def process_identity(pid, executable):
    proc = Path("/proc") / str(pid)
    if proc.stat().st_uid != os.getuid() or not os.path.samestat((proc / "exe").stat(), executable):
        raise RuntimeObservationError("untrusted_runtime_instance")
    with (proc / "stat").open("rb") as stream:
        tail = stream.read(4096).rsplit(b")", 1)[-1].split()
    if len(tail) < 20 or tail[0] in (b"Z", b"X") or not tail[19].isdigit():
        raise RuntimeObservationError("runtime_session_changed")
    return tail[19]


RUNTIME_STORE_FLAGS = ("wayland", "compositor_ready", "ready", "loading", "saving", "pending", "dirty", "conflicted", "invalid")
RUNTIME_SOURCES = ("default_derived", "persisted", "migrated_in_memory")


def validate_sample_envelope(sample, session, nonce, started_ms, provider, sample_version, domain_field):
    flags = set(RUNTIME_STORE_FLAGS)
    if (type(sample) is not dict or sample.keys() != flags | set(
            "version provider nonce instance shell_id pid shell compositor canonical revision source settings sampled_ms".split())
            | {domain_field}
            or type(sample["version"]) is not int or sample["version"] != sample_version
            or sample["provider"] != provider or sample["nonce"] != nonce
            or type(sample["pid"]) is not int or (sample["instance"], sample["shell_id"], sample["pid"]) != session
            or sample["shell"] not in ("hikai", "classic") or sample["compositor"] not in ("hyprland", "niri", "mango", "ext", "none")
            or any(type(sample[key]) is not bool for key in flags)
            or (sample["canonical"] is not None and type(sample["canonical"]) is not bool)
            or sample["source"] not in (None, *RUNTIME_SOURCES)):
        raise RuntimeObservationError("invalid_runtime_response")
    revision = sample["revision"]
    if (sample["source"] in (None, "default_derived") and revision is not None or
            sample["source"] in ("persisted", "migrated_in_memory") and
            (not isinstance(revision, str) or not REVISION.fullmatch(revision))):
        raise RuntimeObservationError("invalid_runtime_response")
    now_ms = time.time_ns() // 1_000_000
    sampled = sample["sampled_ms"]
    if type(sampled) is not int or not started_ms <= sampled <= now_ms or now_ms - sampled > 1000:
        raise RuntimeObservationError("stale_runtime_sample")


def validate_runtime_sample(sample, session, nonce, ids, started_ms, sample_version=RUNTIME_VERSION):
    validate_sample_envelope(sample, session, nonce, started_ms, RUNTIME_PROVIDER, sample_version, "sound")
    sound = sample["sound"]
    if (type(sound) is not dict or sound.keys() != {"master", "enabled", "available", "master_draft", "daemon", "mute"}
            or any(type(sound[key]) is not bool for key in ("master", "enabled", "available", "master_draft"))
            or sound["daemon"] not in ("ready", "starting", "stopped", "failed")
            or sound["mute"] not in ("reported_muted", "reported_unmuted", "unknown")):
        raise RuntimeObservationError("invalid_runtime_response")
    rows = sample["settings"]
    if not isinstance(rows, list) or len(rows) != len(ids):
        raise RuntimeObservationError("invalid_runtime_response")
    for row, setting_id in zip(rows, ids):
        if (type(row) is not dict or row.keys() != {"id", "value", "draft", "conflict"} or row["id"] != setting_id
                or type(row["draft"]) is not bool or type(row["conflict"]) is not bool
                or (type(row["value"]) is not int or not SOUND_VOLUME_MIN <= row["value"] <= SOUND_VOLUME_MAX
                    if setting_id == SOUND_VOLUME_ID else type(row["value"]) is not bool)):
            raise RuntimeObservationError("invalid_runtime_response")


def bounded_geometry_number(value):
    return type(value) in (int, float) and 0 <= value <= 32768


def valid_frame(frame):
    quantities = "width height frame_width frame_height radius mask border left_inset right_inset top_inset bottom_inset bar_left dock_zone".split()
    if (type(frame) is not dict or frame.keys() != set(quantities) | set("output edge visual horizontal left right".split())
            or any(not bounded_geometry_number(frame[field]) for field in quantities)
            or type(frame["output"]) is not str or not re.fullmatch(r"[A-Za-z0-9_.:-]{1,64}", frame["output"])
            or frame["edge"] not in ("top", "left", "bottom") or type(frame["visual"]) is not bool):
        return False
    for side, length in (("horizontal", 3), ("left", 2), ("right", 2)):
        reservation = frame[side]
        if (type(reservation) is not list or len(reservation) != length or type(reservation[0]) is not bool
                or not bounded_geometry_number(reservation[1]) or (length == 3 and type(reservation[2]) is not bool)):
            return False
    return True


def accepted_visual(setting, value):
    return FIELDS[setting].accepts(value)


def visual_number(value, maximum):
    return type(value) in (float, int) and 0 <= value <= maximum


def visual_consumer(row, setting):
    if (type(row) is not dict or type(row.get("output")) is not str
            or not re.fullmatch(r"[A-Za-z0-9_.:-]{1,64}", row["output"])
            or type(row.get("idle")) is not bool or type(row.get("shown")) is not bool):
        return False
    common = {"output", "host", "idle", "shown"}
    if setting in (HOVER_LIFT, HOVER_SCALE):
        flags = {"moving", "input_safe"}
        numbers = set("size slot_width slot_height icon_width pointer_width pointer_height headroom padding viewport_width viewport_height mask_width mask_height".split())
        return (row.keys() == common | numbers | flags | {"lift", "scale", "influence", "icon_lift", "icon_scale", "pointer_y"}
                and row["host"] in ("dock", "bottom") and all(type(row[k]) is bool for k in flags)
                and accepted_visual(HOVER_LIFT, row["lift"]) and accepted_visual(HOVER_SCALE, row["scale"])
                and all(visual_number(row[k], 16384) for k in numbers)
                and visual_number(row["influence"], 1) and visual_number(row["icon_lift"], 48)
                and visual_number(row["icon_scale"], 2) and row["icon_scale"] >= 1
                and type(row["pointer_y"]) in (float, int) and -200 <= row["pointer_y"] <= 0)
    return (setting == TAB_STYLE
            and row.keys() == common | {"style", "page", "underline", "pill", "indicator_width", "indicator_height"}
            and row["host"] in ("menu", "bottom") and accepted_visual(TAB_STYLE, row["style"])
            and row["page"] in ("menu", "controlCenter", "performance") and type(row["underline"]) is bool and type(row["pill"]) is bool
            and visual_number(row["indicator_width"], 16384) and visual_number(row["indicator_height"], 1024))


def visual_matches(row, setting, value):
    if setting in (HOVER_LIFT, HOVER_SCALE):
        size = row["size"]
        lift, scale, influence = row["lift"], row["scale"], row["influence"]
        headroom = lift + size * scale / 100
        def near(actual, expected):
            return abs(actual - expected) <= 0.02
        settled = row["moving"] or (near(row["icon_lift"], influence * lift)
                                    and near(row["icon_scale"], 1 + influence * scale / 100))
        return (row["lift" if setting == HOVER_LIFT else "scale"] == value
                and size > 0 and row["viewport_width"] > 0 and row["viewport_height"] > 0
                and near(row["slot_width"], size + 16) and near(row["slot_height"], size + 13)
                and near(row["icon_width"], size * row["icon_scale"]) and settled
                and near(row["headroom"], headroom + 4) and near(row["padding"], size * scale / 200)
                and near(row["pointer_width"], row["slot_width"]) and near(row["pointer_y"], -headroom)
                and near(row["pointer_height"], row["slot_height"] + headroom)
                and (not row["shown"] or row["input_safe"] and row["mask_width"] > 0 and row["mask_height"] > 0))
    return (row["style"] == value and row["underline"] is (value == "underline") and row["pill"] is (value == "pill")
            and row["indicator_width"] > 0 and row["indicator_height"] > 0 and row["shown"])


def valid_chrome_consumer(row, ident):
    devices = ident == DOCK_DEVICES
    host = ("top", "left", "bottom") if ident.startswith("shell.topbar.") else ("bottom", "dock")
    return (type(row) is dict and row.keys() == set("output host shown policy visible available count".split()) | ({"eligible"} if devices else set())
            and type(row["output"]) is str and re.fullmatch(r"[A-Za-z0-9_.:-]{1,64}", row["output"])
            and row["host"] in host and all(type(row[key]) is bool for key in ("shown", "policy", "visible", "available"))
            and type(row["count"]) is int and 0 <= row["count"] <= 1024
            and (type(row["eligible"]) is int and 0 <= row["eligible"] <= 1024 if devices else row["count"] == 0))


def validate_geometry_sample(sample, session, nonce, ids, started_ms, *, chrome=False, visual=False):
    provider = VISUAL_PROVIDER if visual else CHROME_PROVIDER if chrome else GEOMETRY_PROVIDER
    validate_sample_envelope(sample, session, nonce, started_ms, provider, RUNTIME_VERSION, "stable")
    if (type(sample["stable"]) is not bool or type(sample["settings"]) is not list
            or len(sample["settings"]) != len(ids)):
        raise RuntimeObservationError("invalid_runtime_response")
    for row, ident in zip(sample["settings"], ids, strict=True):
        if (type(row) is not dict or row.keys() != {"id", "value", "draft", "conflict", "dependencies_clean", "consumer"}
                or row["id"] != ident or not FIELDS[ident].accepts(row["value"])
                or any(type(row[flag]) is not bool for flag in ("dependencies_clean", "draft", "conflict"))
                or type(row["consumer"]) is not list):
            raise RuntimeObservationError("invalid_runtime_response")
        consumer = row["consumer"]
        if ident == BASE_RADIUS:
            if len(consumer) != 4 or any(type(x) is not int or not 0 <= x <= 96 for x in consumer):
                raise RuntimeObservationError("invalid_runtime_response")
        elif (len(consumer) > 8
              or not all(visual_consumer(frame, ident) if visual else valid_chrome_consumer(frame, ident) if chrome else valid_frame(frame)
                         for frame in consumer)
              or len({frame["output"] for frame in consumer}) != len(consumer)):
            raise RuntimeObservationError("invalid_runtime_response")


def qualified_frame(frame, value, edge_emphasis=False):
    border = frame["border"]
    mask = max(0, min(frame["radius"], (frame["frame_width"] - 2 * border) / 2,
                      (frame["frame_height"] - border) / 2))
    any_chrome = border > 0 or frame["frame_width"] < frame["width"] or frame["frame_height"] < frame["height"]
    expected_visual = value > 0 or border > 0 or (edge_emphasis and any_chrome)
    return (0 < frame["frame_width"] <= frame["width"] and 0 < frame["frame_height"] <= frame["height"]
            and frame["radius"] == value and frame["mask"] == mask
            and frame["visual"] is expected_visual)


def classify_geometry(ident, preference, obs, runtime, values=None):
    if not obs:
        return {"status": "unverified", "reason": runtime["reason"]}
    value = preference["value"]
    consumer = obs["consumer"]
    chrome = ident in CHROME_IDS
    visual = ident in VISUAL_IDS
    if visual:
        agrees = bool(consumer) and all(visual_matches(row, ident, value) for row in consumer)
    elif chrome:
        def matches(host):
            if host["policy"] is not value or host["visible"] and not (value and host["shown"]):
                return False
            if ident == DOCK_DEVICES:
                return host["count"] == (host["eligible"] if value else 0) and host["visible"] is (host["shown"] and host["count"] > 0)
            return host["visible"] is (value and host["shown"])

        agrees = bool(consumer) and len({host["host"] for host in consumer}) == 1 and all(map(matches, consumer))
    elif ident == BASE_RADIUS:
        agrees = consumer == [value, (8*value+3)//6, (14*value+3)//6, 4*value]
    else:
        appearance = (values or {}).get("appearance", {})
        edge_emphasis = bool(appearance.get("workareaEdgeEmphasis", False)) and (
            bool(appearance.get("workareaEdgeBorder", True)) or bool(appearance.get("workareaEdgeShadow", True))
        )
        rounded_enabled = bool((values or {}).get("roundedScreen", {}).get("enabled", True))
        expected_radius = value if rounded_enabled else 0
        agrees = bool(consumer) and all(qualified_frame(frame, expected_radius, edge_emphasis)
                                       for frame in consumer)
    checks = (
        (runtime["shell"] != "hikai", "inactive", "classic_shell"),
        (not runtime["wayland"] or runtime["compositor"] != "niri", "unavailable", "unsupported_compositor"),
        (not runtime["compositor_ready"], "unavailable", "compositor_unconfirmed"),
        (obs["conflict"], "conflict", "target_conflict"),
        (runtime["conflicted"], "conflict", "store_conflict"),
        (not runtime["ready"] or runtime["invalid"], "unverified", "store_unavailable"),
        (runtime["loading"] or runtime["saving"] or runtime["pending"], "unverified", "store_busy"),
        (not runtime["stable"], "unverified", "chrome_unsettled" if chrome or visual else "geometry_unsettled"),
        (obs["draft"] or not obs["dependencies_clean"], "unverified", "draft_active"),
        (runtime["correlation"] != "matched", "unverified", runtime["correlation"]),
        (runtime["source"] != "persisted", "unverified", "revision_unavailable"),
        ((chrome or visual) and not consumer, "unverified", "consumer_absent"),
        (obs["value"] != value or not agrees, "unverified", "consumer_mismatch"),
    )
    for condition, status, reason in checks:
        if condition:
            return {"status": status, "reason": reason}
    return {"status": "verified", "reason": "configured_consumer", "value": value}


def runtime_observation(ids, source, revision, *, extended=False, geometry=False, chrome=False, visual=False):
    count = [0]
    frame_domain = chrome or geometry or visual
    sample_version = 2 if extended and not frame_domain else RUNTIME_VERSION
    try:
        env, config = runtime_environment()
        deadline = time.monotonic() + 0.7
        with trusted_quickshell() as (fd, executable):
            def selected_session():
                rows = quickshell_command(fd, ["list", "--all", "--json"], env, deadline, count, 16384)
                return runtime_session(rows, config)

            session = selected_session()
            identity = process_identity(session[2], executable)
            nonce = secrets.token_hex(16)
            started_ms = time.time_ns() // 1_000_000
            endpoint = ("hikaiVisualObservation" if visual else "hikaiChromeObservation" if chrome
                        else "hikaiGeometryObservation" if geometry else "hikaiSettingsObservation")
            sample = quickshell_command(fd, ["ipc", "--id", session[0], "call", endpoint,
                                             f"observeV{sample_version}", nonce, ",".join(ids)], env, deadline, count,
                                       12288 if frame_domain else 4096)
            if selected_session() != session or process_identity(session[2], executable) != identity:
                raise RuntimeObservationError("runtime_session_changed")
        if frame_domain:
            validate_geometry_sample(sample, session, nonce, ids, started_ms, chrome=chrome, visual=visual)
        else:
            validate_runtime_sample(sample, session, nonce, ids, started_ms, sample_version)
        if sample["canonical"] is False:
            raise RuntimeObservationError("preference_override")
        try:
            current = preference_snapshot()[2:]
        except (OSError, ValueError, RecursionError):
            current = None
        correlation = "matched"
        if current != (source, revision):
            correlation = "preference_changed"
        elif revision is None or sample["canonical"] is not True:
            correlation = "revision_unavailable"
        elif (sample["source"], sample["revision"]) != (source, revision):
            correlation = "revision_mismatch"
        age = time.time_ns() // 1_000_000 - sample["sampled_ms"]
        if not 0 <= age <= 1000:
            raise RuntimeObservationError("stale_runtime_sample")
        runtime = {key: sample[key] for key in (*RUNTIME_STORE_FLAGS, "version", "provider", "instance", "shell",
                                               "compositor", "revision", "source", "stable" if frame_domain else "sound")}
        runtime.update(status="observed", correlation=correlation, age_ms=age, ipc_calls=count[0],
                       wayland=sample["wayland"] and "WAYLAND_DISPLAY" in env)
        return runtime, {row["id"]: row for row in sample["settings"]}
    except RuntimeObservationError as error:
        reason = str(error)
    except (OSError, ValueError, RecursionError):
        reason = "runtime_unavailable"
    return {"status": "unavailable", "reason": reason, "ipc_calls": count[0]}, {}


def classify_effective(row, observation, runtime):
    if not observation:
        return {"status": "unverified", "reason": runtime["reason"]}
    sound = runtime["sound"]
    checks = (
        (runtime["shell"] != "hikai", "inactive", "classic_shell"),
        (not runtime["wayland"] or runtime["compositor"] not in ("hyprland", "niri", "mango")
         or (row["id"] not in RUNTIME_IDS and runtime["compositor"] != "niri"),
         "unavailable", "unsupported_compositor"),
        (not runtime["compositor_ready"], "unavailable", "compositor_unconfirmed"),
        (observation["conflict"], "conflict", "target_conflict"),
        (runtime["conflicted"], "conflict", "store_conflict"),
        (not runtime["ready"] or runtime["invalid"], "unverified", "store_unavailable"),
        (runtime["loading"] or runtime["saving"] or runtime["pending"], "unverified", "store_busy"),
        (observation["draft"] or sound["master_draft"], "unverified", "draft_active"),
        (runtime["correlation"] != "matched", "unverified", runtime["correlation"]),
        (observation["value"] != row["preference"]["value"] or sound["master"] != (row["dependency"]["status"] == "satisfied"),
         "unverified", "consumer_mismatch"),
        (not sound["master"] or not sound["enabled"], "inactive", "sound_disabled"),
        (not sound["available"] or sound["daemon"] != "ready", "unavailable", "sound_backend_unavailable"),
    )
    for applies, status, reason in checks:
        if applies:
            return {"status": status, "reason": reason}
    return {"status": "verified", "reason": "configured_consumer", "value": observation["value"]}


MUTATION_OPERATIONS = ("preview", "authorize", "commit", "cancel", "status")
MUTATION_CHANNELS = ("isolated_tty", "isolated_test")
OWNER_CHANNELS = ("qualified_tty", "qualified_native")
MUTATION_TOKEN = re.compile(r"[a-f0-9]{32}", re.ASCII)
MUTATION_DIR = ".local/state/hakuspace/settings-mutation-fixture"
OWNER_JOURNAL = ".local/state/hakuspace/settings-mutation-qualification"
OWNER_ENTRY = "settings-owner-worker"
OWNER_RECEIPT = ".hakuspace-settings-owner.json"
CONTROLLER_RELATIVE = "hikai/hikai_settings_ctl.py"
OWNER_CODE_LIMIT = 131072
MUTATION_LIFETIME_MS = 30_000
MUTATION_COMMIT_MS = 1_200
JOURNAL_ENTRIES = 64
JOURNAL_BYTES = 4096
JOURNAL_RETENTION_MS = 3_600_000


class MutationError(ValueError):
    pass


def monotonic_ms():
    return time.monotonic_ns() // 1_000_000


def mutation_token(value):
    return isinstance(value, str) and MUTATION_TOKEN.fullmatch(value) is not None


def token_digest(value):
    return hashlib.sha256(value.encode("ascii")).hexdigest()


@contextmanager
def mutation_lock(fd, deadline, reason):
    while True:
        if monotonic_ms() >= deadline:
            raise MutationError(reason)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except BlockingIOError:
            time.sleep(0.005)
    try:
        yield
    finally:
        fcntl.flock(fd, fcntl.LOCK_UN)


def journal_read(directory, name):
    with open_preferences(directory, name) as (stream, info):
        if stat.S_IMODE(info.st_mode) != 0o600 or info.st_size > JOURNAL_BYTES:
            raise MutationError("journal_invalid")
        data = stream.read(JOURNAL_BYTES + 1)
        after = os.fstat(stream.fileno())
        if len(data) != info.st_size or after.st_ctime_ns != info.st_ctime_ns:
            raise MutationError("journal_invalid")
        record = strict_json(data)
        if type(record) is not dict:
            raise MutationError("journal_invalid")
        return record


@contextmanager
def experimental_journal(permit=None):
    # Only the disposable fixture creates this private activation record and enables the IPC component.
    home = Path.home()
    area = home.parent
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", ""))
    try:
        info = area.lstat()
        if (home.name != "home" or home.resolve(strict=True) != home or area == Path("/tmp")
                or info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700
                or not runtime.is_absolute() or runtime.parent != area or runtime.resolve(strict=True) != runtime
                or os.environ.get("HAKUSPACE_HIKAI_SETTINGS_FILE")):
            raise MutationError("experiment_disabled")
        directory = open_parent(home / MUTATION_DIR / "activation.json", False)
    except OSError:
        raise MutationError("experiment_disabled") from None
    try:
        info = os.fstat(directory)
        if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700:
            raise MutationError("experiment_disabled")
        try:
            activation = journal_read(directory, "activation.json")
        except (OSError, ValueError, RecursionError):
            raise MutationError("experiment_disabled") from None
        if (activation.keys() != {"runtime", "permit_hash", "boot_id"}
                or activation["runtime"] != str(runtime)
                or activation["boot_id"] != Path("/proc/sys/kernel/random/boot_id").read_text().strip()
                or not isinstance(activation["permit_hash"], str) or not re.fullmatch(r"[a-f0-9]{64}", activation["permit_hash"])
                or (permit is not None and not secrets.compare_digest(activation["permit_hash"], token_digest(permit)))):
            raise MutationError("experiment_disabled")
        yield directory
    finally:
        os.close(directory)


def owner_file(path, limit, *, executable=False):
    parent = open_parent(path, False)
    try:
        fd = os.open(path.name, os.O_PATH | os.O_NOFOLLOW | os.O_CLOEXEC, dir_fd=parent)
        try:
            before = os.fstat(fd)
            if (not stat.S_ISREG(before.st_mode) or before.st_uid not in (0, os.getuid())
                    or before.st_mode & 0o022 or (executable and not before.st_mode & 0o111)
                    or not 0 < before.st_size <= limit):
                raise MutationError("untrusted_owner_file")
            with open(f"/proc/self/fd/{fd}", "rb") as stream:
                data = stream.read(limit + 1)
            current = os.stat(path.name, dir_fd=parent, follow_symlinks=False)
            if (len(data) != before.st_size or file_identity(before) != file_identity(current)
                    or before.st_ctime_ns != current.st_ctime_ns):
                raise MutationError("owner_file_changed")
            return data
        finally:
            os.close(fd)
    finally:
        os.close(parent)


def read_owner_document(path, limit):
    document = strict_json(owner_file(path, limit))
    if type(document) is not dict:
        raise MutationError("invalid_owner_attestation")
    return document


def attested_owner(root, mode, expected):
    """Verify both roles, their registry membership and the exact worker destination."""
    if not root.is_absolute() or root.resolve(strict=True) != root:
        raise MutationError("untrusted_owner_path")
    catalog = read_owner_document(root / ".hakuspace-core.json", 65536)
    identity = {"owner": "hakuspace", "version": 1}
    read_receipt = {**identity, "provider": SETTINGS_PROVIDER, "sha256": expected}
    owner_receipt = {**read_receipt, "role": OWNER_ENTRY, "entrypoint": OWNER_ENTRY}
    source = root
    if mode == "source":
        if (root.parts[-2:] != ("src", "core") or catalog.keys() != identity.keys() | {"paths"}
                or not isinstance(catalog["paths"], list) or CONTROLLER_RELATIVE not in catalog["paths"]):
            raise MutationError("owner_not_cataloged")
        path = root / CONTROLLER_RELATIVE
    else:
        if (catalog.get("mode") != mode or type(catalog.get("entries")) is not dict
                or CONTROLLER_RELATIVE not in catalog["entries"]):
            raise MutationError("owner_not_cataloged")
        revision = catalog.pop("revision", None)
        digest = hashlib.sha256(json.dumps(catalog, sort_keys=True, separators=(",", ":")).encode("ascii")).hexdigest()
        if revision != digest:
            raise MutationError("owner_catalog_changed")
        path = root / Path(CONTROLLER_RELATIVE).name
        if mode == "symlink":
            source = Path(catalog["source_root"])
            target = source / CONTROLLER_RELATIVE
            if os.readlink(path) != str(target):
                raise MutationError("redirected_owner")
            attested_owner(source, "source", expected)
            path = target
        read_receipt["revision"] = owner_receipt["revision"] = revision
    if any(type(catalog.get(key)) is not type(value) or catalog[key] != value for key, value in identity.items()):
        raise MutationError("invalid_owner_catalog")
    for name, receipt in ((".hakuspace-settings.json", read_receipt), (OWNER_RECEIPT, owner_receipt)):
        actual = read_owner_document(root / name, JOURNAL_BYTES)
        if type(actual.get("version")) is not int or actual != receipt:
            raise MutationError("invalid_owner_attestation")
    if hashlib.sha256(owner_file(path, OWNER_CODE_LIMIT, executable=True)).hexdigest() != expected:
        raise MutationError("owner_digest_mismatch")
    return path


def check_owner_interpreter():
    alias = Path("/usr/bin/python3")
    executable = alias.resolve(strict=True)
    if executable.parent != alias.parent:
        raise MutationError("untrusted_owner_interpreter")
    for path in (alias, executable, *alias.parents):
        info = path.lstat()
        if info.st_uid != 0 or (not stat.S_ISLNK(info.st_mode) and info.st_mode & 0o022):
            raise MutationError("untrusted_owner_interpreter")
    if not stat.S_ISREG(executable.stat().st_mode) or not os.path.samefile(executable, "/proc/self/exe"):
        raise MutationError("untrusted_owner_interpreter")


def check_sealed_owner(expected):
    check_owner_interpreter()
    if not re.fullmatch(r"/proc/self/fd/[0-9]+", __file__):
        raise MutationError("unsealed_owner")
    with open(__file__, "rb") as stream:
        required = fcntl.F_SEAL_WRITE | fcntl.F_SEAL_GROW | fcntl.F_SEAL_SHRINK | fcntl.F_SEAL_SEAL
        if (fcntl.fcntl(stream, fcntl.F_GET_SEALS) & required != required
                or hashlib.sha256(stream.read(OWNER_CODE_LIMIT + 1)).hexdigest() != expected):
            raise MutationError("unsealed_owner")


@contextmanager
def qualification_journal(authority=None):
    """Recognize only a private qualification environment with separate owner attestation."""
    home = Path.home()
    area = home.parent
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", ""))
    directory = None
    try:
        def private(path):
            info = path.lstat()
            return stat.S_ISDIR(info.st_mode) and info.st_uid == os.getuid() and stat.S_IMODE(info.st_mode) == 0o700

        if (home.name != "home" or runtime != area / "runtime" or home.resolve(strict=True) != home
                or not all(private(path) for path in (area, home, runtime))
                or os.environ.get("HAKUSPACE_HIKAI_SETTINGS_FILE")):
            raise MutationError("qualification_disabled")
        directory = open_parent(home / OWNER_JOURNAL / "activation.json", False)
        info = os.fstat(directory)
        if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700:
            raise MutationError("qualification_disabled")
        activation = journal_read(directory, "activation.json")
        required = {"runtime", "boot_id", "authority_hash", "session", "owner_pid", "owner_start", "root", "mode", "sha256"}
        if (not required <= activation.keys() <= required | {"geometry", "chrome", "visual_effects"}
                or any(key in activation and activation[key] is not True for key in ("geometry", "chrome", "visual_effects"))
                or activation["runtime"] != str(runtime)
                or activation["boot_id"] != Path("/proc/sys/kernel/random/boot_id").read_text().strip()
                or not INSTANCE_ID.fullmatch(activation["session"])
                or type(activation["owner_pid"]) is not int or activation["owner_pid"] <= 1
                or not re.fullmatch(r"[0-9]+", activation["owner_start"])
                or activation["mode"] not in ("source", "copy", "symlink")
                or not re.fullmatch(r"[a-f0-9]{64}", activation["sha256"])
                or not re.fullmatch(r"[a-f0-9]{64}", activation["authority_hash"])
                or (authority is not None and not secrets.compare_digest(activation["authority_hash"], token_digest(authority)))):
            raise MutationError("qualification_disabled")
        check_sealed_owner(activation["sha256"])
        attested_owner(Path(activation["root"]), activation["mode"], activation["sha256"])
    except (OSError, TypeError, KeyError, RecursionError, ValueError) as error:
        if directory is not None:
            os.close(directory)
        raise MutationError("qualification_disabled") from error
    try:
        yield directory, activation
    finally:
        os.close(directory)


def check_qualification_session(activation):
    try:
        with trusted_quickshell() as (_, executable):
            observed = process_identity(activation["owner_pid"], executable).decode("ascii")
    except (OSError, RuntimeObservationError) as error:
        raise MutationError("session_changed") from error
    if observed != activation["owner_start"]:
        raise MutationError("session_changed")


def store_operation(directory, operation):
    before = time.monotonic_ns()
    payload = json.dumps(operation, separators=(",", ":")).encode("ascii")
    if len(payload) > JOURNAL_BYTES:
        raise MutationError("journal_invalid")
    fd, temp_path = tempfile.mkstemp(prefix=".operation-", dir=f"/proc/self/fd/{directory}")
    temp_name = Path(temp_path).name
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temp_name, operation["operation"] + ".json", src_dir_fd=directory, dst_dir_fd=directory)
        os.fsync(directory)
    finally:
        try:
            os.unlink(temp_name, dir_fd=directory)
        except FileNotFoundError:
            pass
    return (time.monotonic_ns() - before) // 1000


def load_operation(directory, operation, client=None):
    try:
        row = journal_read(directory, operation + ".json")
    except FileNotFoundError:
        raise MutationError("unknown_operation") from None
    if row.get("operation") != operation:
        raise MutationError("journal_invalid")
    if client is not None and not secrets.compare_digest(row["client"], token_digest(client)):
        raise MutationError("unknown_operation")
    return row


def finish_operation(operation, outcome, reason):
    operation.update(phase="terminal", outcome=outcome, reason=reason)


def reserve_journal_slot(directory, client):
    count = 0
    now = monotonic_ms()
    with os.scandir(directory) as entries:
        for index, entry in enumerate(entries):
            if index >= 2 * JOURNAL_ENTRIES + 4:
                raise MutationError("journal_capacity")
            name = entry.name
            if not name.endswith(".json") or not mutation_token(name[:-5]):
                continue
            row = journal_read(directory, name)
            if now - row["created_ms"] > JOURNAL_RETENTION_MS:
                os.unlink(name, dir_fd=directory)
                continue
            count += 1
            if row["phase"] in ("previewed", "authorized") and row["client"] == client:
                finish_operation(row, "cancelled", "superseded_preview")
                row.pop("challenge", None)
                store_operation(directory, row)
    if count >= JOURNAL_ENTRIES:
        raise MutationError("journal_capacity")


def qualified_mutation_snapshot(setting_id):
    try:
        raw, values, source, revision = preference_snapshot()
    except (OSError, ValueError, RecursionError):
        raise MutationError("preferences_unavailable") from None
    if source != "persisted" or revision is None:
        raise MutationError("canonical_document_required")
    runtime, observations = mutation_runtime(setting_id, source, revision)
    state = mutation_effective(setting_id, raw, values, source, observations, runtime)
    if (state["status"] != "verified" or runtime.get("compositor") != "niri"
            or setting_id in VISUAL_IDS and not all(row["idle"] for row in observations[setting_id]["consumer"])):
        raise MutationError("runtime_ineligible")
    return state["value"], revision, runtime


def mutation_runtime(setting_id, source, revision):
    return runtime_observation((setting_id,), source, revision, extended=setting_id not in RUNTIME_IDS,
                               geometry=setting_id in GEOMETRY_IDS, chrome=setting_id in CHROME_IDS, visual=setting_id in VISUAL_IDS)


def mutation_effective(ident, raw, values, source, observations, runtime):
    if ident in (*GEOMETRY_IDS, *CHROME_IDS, *VISUAL_IDS):
        row = scalar_value(ident, raw, values, source)
        return classify_geometry(ident, row["preference"], observations.get(ident), runtime, values)
    return classify_effective(setting_value(ident, raw, values, source), observations.get(ident), runtime)


def mutation_ids(qualified, geometry=False, chrome=False, visual=False):
    if not qualified:
        return FIXTURE_MUTATION_IDS
    return (*OWNER_MUTATION_IDS, *(GEOMETRY_IDS if geometry else ()), *(CHROME_IDS if chrome else ()),
            *(VISUAL_IDS if visual else ()))


def validate_mutation_target(setting_id, value, *, qualified=False, geometry=False, chrome=False, visual=False):
    if setting_id not in mutation_ids(qualified, geometry, chrome, visual):
        raise MutationError("unsupported_setting")
    _, key, _ = MUTATION_TARGETS[setting_id]
    if not FIELDS[setting_id].accepts(value):
        raise MutationError("invalid_target")
    return key


def operation_result(operation):
    result = {key: operation.get(key) for key in ("operation", "phase", "setting", "previous", "target", "revision",
                                                 "session", "channel", "outcome", "reason", "result_revision")}
    result["expires_in_ms"] = max(0, operation["expires_ms"] - monotonic_ms())
    result["timings_us"] = operation.get("timings_us", {})
    result["ipc_calls"] = operation.get("ipc_calls", 0)
    if result["outcome"] in ("rejected", "cancelled"):
        result["result_revision"] = None
    return {"status": "ok", "operation": result}


def preview_mutation(directory, request, activation=None):
    setting_id, target = request["setting"], request["target"]
    geometry = bool(activation and activation.get("geometry"))
    validate_mutation_target(setting_id, target, qualified=activation is not None, geometry=geometry,
                             chrome=bool(activation and activation.get("chrome")), visual=bool(activation and activation.get("visual_effects")))
    if request["channel"] not in (MUTATION_CHANNELS if activation is None else OWNER_CHANNELS):
        raise MutationError("invalid_channel")
    previous, revision, runtime = qualified_mutation_snapshot(setting_id)
    if activation is not None and runtime["instance"] != activation["session"]:
        raise MutationError("session_changed")
    challenge = secrets.token_hex(16)
    now = monotonic_ms()
    operation = {"operation": secrets.token_hex(16), "phase": "previewed", "setting": setting_id, "previous": previous,
                 "target": target, "revision": revision, "session": runtime["instance"], "channel": request["channel"],
                 "client": token_digest(request["client"]), "challenge": token_digest(challenge), "created_ms": now,
                 "expires_ms": now + MUTATION_LIFETIME_MS, "ipc_calls": runtime["ipc_calls"]}
    with mutation_lock(directory, monotonic_ms() + 250, "journal_busy"):
        reserve_journal_slot(directory, operation["client"])
        store_operation(directory, operation)
    domain = MUTATION_TARGETS[setting_id][2]
    definition = setting_definition(setting_id) if domain == "sound" else scalar_definition(setting_id, FIELDS[setting_id])
    effect, dependency = {
        "sound": ("configured_sound_consumer", "sound_enabled"),
        "geometry": ("configured_geometry_consumer", "settled_geometry"),
        "chrome": ("configured_chrome_visibility", "settled_chrome_host"),
        VISUAL_DOMAIN: ("configured_visual_effect", "idle_visual_consumer"),
    }[domain]
    return {**operation_result(operation), "preview": {"challenge": challenge, "no_op": previous == target,
            "constraints": definition["constraints"], "effect": effect, "dependency": dependency,
            "target_draft": False, "unrelated_draft": runtime["dirty"],
            "conflict": False, "eligible": True}}


def mutate_operation_state(directory, request):
    action = request["op"]
    authorization_error = None
    if action == "authorize" and request["decision"] == "approve":
        with mutation_lock(directory, monotonic_ms() + 250, "journal_busy"):
            candidate = load_operation(directory, request["operation"], request["client"])
        if candidate["phase"] == "previewed" and monotonic_ms() < candidate["expires_ms"]:
            if not secrets.compare_digest(candidate["challenge"], token_digest(request["challenge"])):
                raise MutationError("confirmation_mismatch")
            try:
                _, revision, runtime = qualified_mutation_snapshot(candidate["setting"])
                if runtime["instance"] != candidate["session"]:
                    authorization_error = "session_changed"
                elif revision != candidate["revision"]:
                    authorization_error = "stale_revision"
            except MutationError as error:
                authorization_error = str(error)
    with mutation_lock(directory, monotonic_ms() + 250, "journal_busy"):
        operation = load_operation(directory, request["operation"], request["client"])
        if operation["phase"] == "terminal":
            return operation_result(operation)
        if operation["phase"] not in ("previewed", "authorized"):
            raise MutationError("operation_in_progress")
        if monotonic_ms() >= operation["expires_ms"]:
            finish_operation(operation, "rejected", "preview_expired")
        elif action == "cancel":
            finish_operation(operation, "cancelled", "cancelled_by_client")
        elif operation["phase"] != "previewed":
            raise MutationError("approval_consumed")
        elif not secrets.compare_digest(operation["challenge"], token_digest(request["challenge"])):
            raise MutationError("confirmation_mismatch")
        elif request["decision"] == "decline":
            finish_operation(operation, "cancelled", "confirmation_declined")
        elif authorization_error:
            finish_operation(operation, "rejected", authorization_error)
        else:
            operation["phase"] = "authorized"
        operation.pop("challenge", None)
        store_operation(directory, operation)
    return operation_result(operation)


def guard_ipc(operation, method, arguments):
    deadline = time.monotonic() + 0.5
    count = [0]
    env, config = runtime_environment()
    with trusted_quickshell() as (fd, executable):
        session = runtime_session(quickshell_command(fd, ["list", "--all", "--json"], env, deadline, count, 16384), config)
        instance, _, pid = session
        if instance != operation["session"]:
            raise MutationError("session_changed")
        process_identity(pid, executable)
        endpoint = "hikaiSettingsMutationOwner" if operation["channel"] in OWNER_CHANNELS else "hikaiSettingsMutationFixture"
        answer = quickshell_command(fd, ["ipc", "--id", instance, "call", endpoint, method,
                                         *arguments], env, deadline, count, 256)
        if type(answer) is not bool:
            raise RuntimeObservationError("invalid_runtime_response")
    return answer, count[0]


def cancel_mutation(directory, request):
    # The atomic journal record binds the client even while the worker holds the journal lock.
    operation = load_operation(directory, request["operation"], request["client"])
    if operation["phase"] not in ("dispatching", "publishing"):
        return mutate_operation_state(directory, request)
    try:
        accepted, _ = guard_ipc(operation, "cancelV1", [operation["operation"], operation["session"]])
    except (OSError, ValueError):
        accepted = False
    if not accepted:
        raise MutationError("operation_in_progress")
    return operation_result(operation)


def commit_mutation(directory, request):
    with mutation_lock(directory, monotonic_ms() + 250, "journal_busy"):
        operation = load_operation(directory, request["operation"], request["client"])
        if operation["phase"] in ("terminal", "dispatching", "publishing"):
            return operation_result(operation)
        if operation["phase"] != "authorized":
            raise MutationError("confirmation_required")
        if monotonic_ms() >= operation["expires_ms"]:
            finish_operation(operation, "rejected", "preview_expired")
            store_operation(directory, operation)
            return operation_result(operation)
    reason = None
    try:
        _, revision, runtime = qualified_mutation_snapshot(operation["setting"])
        if runtime["instance"] != operation["session"]:
            reason = "session_changed"
        elif revision != operation["revision"]:
            reason = "stale_revision"
    except MutationError as error:
        reason = str(error)
    claim = secrets.token_hex(16)
    started = time.monotonic_ns()
    with mutation_lock(directory, monotonic_ms() + 250, "journal_busy"):
        operation = load_operation(directory, request["operation"], request["client"])
        if operation["phase"] != "authorized":
            return operation_result(operation)
        if monotonic_ms() >= operation["expires_ms"]:
            reason = "preview_expired"
        if reason:
            finish_operation(operation, "rejected", reason)
        else:
            operation.update(phase="dispatching", claim=token_digest(claim),
                             dispatch_until_ms=min(monotonic_ms() + MUTATION_COMMIT_MS, operation["expires_ms"]))
        store_operation(directory, operation)
    if reason:
        return operation_result(operation)
    spec = {key: operation[key] for key in ("operation", "setting", "revision", "session", "dispatch_until_ms")}
    spec["claim"] = claim
    try:
        accepted, ipc_calls = guard_ipc(operation, "beginV1", [json.dumps(spec, separators=(",", ":"))])
    except (RuntimeObservationError, OSError, ValueError):
        return operation_result(operation)
    operation["timings_us"] = {"guard": (time.monotonic_ns() - started) // 1000}
    operation["ipc_calls"] = runtime["ipc_calls"] + ipc_calls
    if not accepted:
        with mutation_lock(directory, monotonic_ms() + 250, "journal_busy"):
            latest = load_operation(directory, operation["operation"])
            if latest["phase"] == "dispatching":
                finish_operation(latest, "rejected", "guard_rejected")
                latest["timings_us"] = operation["timings_us"]
                store_operation(directory, latest)
            return operation_result(latest)
    return operation_result(operation)


def file_identity(info):
    return [info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns]


def worker_guard(spec, parent):
    if os.getppid() != parent:
        raise MutationError("session_changed")
    if monotonic_ms() >= spec["dispatch_until_ms"]:
        raise MutationError("guard_expired")


def worker_grant(spec, parent):
    worker_guard(spec, parent)
    print("prepared", flush=True)
    with selectors.DefaultSelector() as selector:
        selector.register(sys.stdin, selectors.EVENT_READ)
        remaining = max(0, (spec["dispatch_until_ms"] - monotonic_ms()) / 1000)
        if not selector.select(remaining):
            raise MutationError("guard_expired")
        decision = sys.stdin.buffer.readline(9)
        if decision == b"cancel\n":
            raise MutationError("cancelled_by_client")
        if decision != b"publish\n":
            raise MutationError("guard_rejected")
    worker_guard(spec, parent)


@contextmanager
def open_worker_preferences(deadline):
    path = canonical_preferences()
    parent = open_parent(path, False)
    try:
        with mutation_lock(parent, min(deadline, monotonic_ms() + 250), "preferences_busy"):
            yield parent, path
    finally:
        os.close(parent)


def read_persisted_document(directory, path):
    contents, info = read_bounded_file(directory, path.name)
    if contents is None:
        raise MutationError("canonical_document_required")
    try:
        document = validate(strict_json(contents))
    except (ValueError, RecursionError):
        raise MutationError("canonical_document_required") from None
    return document, document_revision(contents), info


def guarded_publication(journal, operation, spec, parent):
    timepoints = operation.setdefault("timings_us", {})
    locked_at = time.monotonic_ns()
    with open_worker_preferences(spec["dispatch_until_ms"]) as (directory, path):
        lock_start = time.monotonic_ns()
        timepoints["lock_wait"] = (lock_start - locked_at) // 1000
        document, revision, original = read_persisted_document(directory, path)
        ident = operation["setting"]
        section, key, domain = MUTATION_TARGETS[ident]
        validate_mutation_target(ident, operation["target"], qualified=operation["channel"] in OWNER_CHANNELS,
                                 geometry=domain == "geometry", chrome=domain == "chrome", visual=domain == VISUAL_DOMAIN)
        if revision != operation["revision"] or document[section][key] != operation["previous"]:
            raise MutationError("stale_revision")
        if domain == "sound" and document["sound"]["enabled"] is not True:
            raise MutationError("dependency_inactive")
        expected = copy.deepcopy(document)
        expected[section][key] = operation["target"]
        validate(expected)

        def final_guard():
            started = time.monotonic_ns()
            worker_grant(spec, parent)
            timepoints["guard_grant"] = (time.monotonic_ns() - started) // 1000

        def verify_base():
            fresh_parent = open_parent(path, False)
            try:
                if not os.path.samestat(os.fstat(directory), os.fstat(fresh_parent)):
                    raise MutationError("stale_revision")
                _, fresh_revision, fresh = read_persisted_document(fresh_parent, path)
                if fresh_revision != revision or file_identity(fresh) != file_identity(original):
                    raise MutationError("stale_revision")
            finally:
                os.close(fresh_parent)
            worker_guard(spec, parent)

        if expected == document:
            final_guard()
            verify_base()
            operation["result_revision"] = revision
            finish_operation(operation, "authorized_noop", "already_current")
        else:
            def before_replace(prepared, temporary_name):
                operation.update(phase="publishing", result_revision=document_revision(encoded_preferences(expected)),
                                 prepared_identity=file_identity(prepared), prepared_name=temporary_name)
                timepoints["journal"] = store_operation(journal, operation)
                try:
                    final_guard()
                    verify_base()
                except MutationError as error:
                    finish_operation(operation, "cancelled" if str(error) == "cancelled_by_client" else "rejected", str(error))
                    raise

            persist_started = time.monotonic_ns()
            replace_file(directory, path.name, expected, stat.S_IMODE(original.st_mode) & 0o640,
                         before_replace=before_replace)
            timepoints["persistence"] = (time.monotonic_ns() - persist_started) // 1000
            readback_started = time.monotonic_ns()
            readback_parent = open_parent(path, False)
            try:
                actual, actual_revision, actual_stat = read_persisted_document(readback_parent, path)
            finally:
                os.close(readback_parent)
            timepoints["read_back"] = (time.monotonic_ns() - readback_started) // 1000
            if (actual_revision == operation["result_revision"] and actual == expected
                    and file_identity(actual_stat) == operation["prepared_identity"]):
                finish_operation(operation, "persisted_verified", "independent_readback")
            else:
                finish_operation(operation, "published_superseded", "readback_diverged")
        timepoints["lock_held"] = (time.monotonic_ns() - lock_start) // 1000


@contextmanager
def open_worker_journal(qualified, spec, parent):
    if qualified:
        with qualification_journal() as (journal, activation):
            if (spec["session"] != activation["session"] or parent != activation["owner_pid"]):
                raise MutationError("invalid_guard")
            check_qualification_session(activation)
            if spec["setting"] not in mutation_ids(True, activation.get("geometry") is True, activation.get("chrome") is True,
                                                         activation.get("visual_effects") is True):
                raise MutationError("invalid_guard")
            yield journal
    else:
        with experimental_journal() as journal:
            yield journal


def run_mutation_worker(*, qualified=False):
    data = sys.stdin.buffer.readline(REQUEST_BYTES + 1)
    if len(data) > REQUEST_BYTES:
        raise MutationError("request_too_large")
    spec = strict_json(data)
    if (type(spec) is not dict or spec.keys() != {"operation", "claim", "session", "setting", "revision",
                                                  "dispatch_until_ms", "owner_pid"}
            or any(not mutation_token(spec[key]) for key in ("operation", "claim"))
            or type(spec["owner_pid"]) is not int or type(spec["dispatch_until_ms"]) is not int
            or not isinstance(spec["revision"], str) or not REVISION.fullmatch(spec["revision"])
            or spec["setting"] not in mutation_ids(qualified, geometry=True, chrome=True, visual=True)):
        raise MutationError("invalid_guard")
    parent = spec["owner_pid"]
    # Keep the worker subordinate to the runtime throughout the publication window.
    if ctypes.CDLL(None, use_errno=True).prctl(1, signal.SIGKILL, 0, 0, 0) != 0:
        raise MutationError("invalid_guard")
    worker_guard(spec, parent)
    with trusted_quickshell() as (_, executable):
        process_identity(parent, executable)
    with open_worker_journal(qualified, spec, parent) as journal, mutation_lock(
            journal, min(spec["dispatch_until_ms"], monotonic_ms() + 250), "journal_busy"):
        operation = load_operation(journal, spec["operation"])
        if (operation["phase"] != "dispatching" or not secrets.compare_digest(operation["claim"], token_digest(spec["claim"]))
                or any(operation[key] != spec[key] for key in ("session", "setting", "revision", "dispatch_until_ms"))):
            raise MutationError("invalid_guard")
        try:
            guarded_publication(journal, operation, spec, parent)
        except MutationError as error:
            if operation["phase"] not in ("publishing", "terminal"):
                finish_operation(operation, "cancelled" if str(error) == "cancelled_by_client" else "rejected", str(error))
        except (OSError, ValueError, RecursionError):
            if operation["phase"] != "publishing":
                finish_operation(operation, "rejected", "publication_unavailable")
        operation.pop("claim", None)
        store_operation(journal, operation)


def recover_publication(operation):
    try:
        with open_worker_preferences(monotonic_ms() + 250) as (parent, path):
            document, revision, info = read_persisted_document(parent, path)
            section, key, _ = MUTATION_TARGETS[operation["setting"]]
            if (revision == operation["result_revision"] and document[section][key] == operation["target"]
                    and file_identity(info) == operation["prepared_identity"]):
                os.fsync(parent)
                finish_operation(operation, "persisted_verified", "recovered_readback")
                return
            name = operation["prepared_name"]
            if re.fullmatch(r"\.hikai-shell-[a-z0-9_]{8}", name):
                candidate = os.stat(name, dir_fd=parent, follow_symlinks=False)
                if stat.S_ISREG(candidate.st_mode) and candidate.st_uid == os.getuid() and file_identity(candidate) == operation["prepared_identity"]:
                    os.unlink(name, dir_fd=parent)
                    os.fsync(parent)
    except (OSError, ValueError, RecursionError):
        pass
    finish_operation(operation, "publication_uncertain", "publication_unproven")


def mutation_status(directory, request):
    with mutation_lock(directory, monotonic_ms() + 250, "journal_busy"):
        operation = load_operation(directory, request["operation"], request["client"])
        if operation["phase"] in ("previewed", "authorized") and monotonic_ms() >= operation["expires_ms"]:
            finish_operation(operation, "rejected", "preview_expired")
            operation.pop("challenge", None)
            store_operation(directory, operation)
        elif operation["phase"] == "dispatching" and monotonic_ms() >= operation["dispatch_until_ms"]:
            finish_operation(operation, "rejected", "dispatch_expired")
            operation.pop("claim", None)
            store_operation(directory, operation)
        elif operation["phase"] == "publishing":
            recover_publication(operation)
            operation.pop("claim", None)
            store_operation(directory, operation)
    current_revision = None
    runtime_state = "unverified"
    runtime_reason = "not_eligible"
    ipc_calls = 0
    runtime_us = 0
    try:
        raw, values, source, current_revision = preference_snapshot()
        if operation.get("outcome") in ("persisted_verified", "authorized_noop"):
            if current_revision is None or current_revision != operation["result_revision"]:
                runtime_reason = "revision_superseded" if current_revision else "preferences_unavailable"
            else:
                started = time.monotonic_ns()
                setting_id = operation["setting"]
                runtime, observed = mutation_runtime(setting_id, source, current_revision)
                runtime_us = (time.monotonic_ns() - started) // 1000
                ipc_calls = runtime["ipc_calls"]
                effective = mutation_effective(setting_id, raw, values, source, observed, runtime)
                if runtime.get("instance") != operation["session"]:
                    runtime_reason = "session_changed" if runtime.get("instance") else effective["reason"]
                elif (runtime["compositor"] == "niri" and effective["status"] == "verified"
                      and effective["value"] == operation["target"]):
                    runtime_state, runtime_reason = "verified", "configured_consumer"
                else:
                    runtime_reason = effective["reason"] if effective["status"] != "verified" else "runtime_ineligible"
    except (OSError, ValueError, RecursionError):
        runtime_reason = "preferences_unavailable"
    if operation.get("outcome") in ("persisted_verified", "authorized_noop"):
        with mutation_lock(directory, monotonic_ms() + 250, "journal_busy"):
            latest = load_operation(directory, operation["operation"])
            evidence = latest.get("runtime_verification")
            if evidence is None or (evidence["status"] != "verified" and runtime_state == "verified"):
                latest["runtime_verification"] = {"status": runtime_state, "reason": runtime_reason,
                                                   "revision": current_revision, "observed_ms": monotonic_ms()}
                store_operation(directory, latest)
    return {**operation_result(operation), "observation": {"current_revision": current_revision,
            "runtime": runtime_state, "reason": runtime_reason, "ipc_calls": ipc_calls, "runtime_us": runtime_us}}


def mutation_response(request):
    action = request["op"]
    credential = "qualification" if "qualification" in request else "fixture"
    keys = {"version", "request_id", "op", credential, "client"}
    keys |= {"setting", "target", "channel"} if action == "preview" else {"operation"}
    if action == "authorize":
        keys |= {"challenge", "decision"}
    if request.keys() != keys:
        return {"status": "invalid_request_fields"}
    tokens = keys & {credential, "client", "operation", "challenge"}
    if any(not mutation_token(request[key]) for key in tokens) or (
            action == "authorize" and request["decision"] not in ("approve", "decline")):
        return {"status": "invalid_authorization"}
    try:
        if credential == "fixture":
            with experimental_journal(request["fixture"]) as directory:
                return dispatch_mutation(directory, request)
        with qualification_journal(request["qualification"]) as (directory, activation):
            if action in ("preview", "authorize", "commit"):
                check_qualification_session(activation)
            before = _quickshell_subprocesses
            if action != "preview":
                if action == "cancel":
                    existing = load_operation(directory, request["operation"], request["client"])
                else:
                    with mutation_lock(directory, monotonic_ms() + 250, "journal_busy"):
                        existing = load_operation(directory, request["operation"], request["client"])
                if existing["setting"] not in mutation_ids(True, activation.get("geometry") is True, activation.get("chrome") is True,
                                                         activation.get("visual_effects") is True):
                    raise MutationError("unsupported_setting")
            answer = dispatch_mutation(directory, request, activation)
            if "operation" in answer:
                answer["operation"]["ipc_calls"] = _quickshell_subprocesses - before
            return answer
    except MutationError as error:
        return {"status": str(error)}
    except (OSError, ValueError, RecursionError, KeyError, TypeError):
        return {"status": "experiment_unavailable"}


def dispatch_mutation(directory, request, activation=None):
    action = request["op"]
    if action == "preview":
        return preview_mutation(directory, request, activation)
    if action == "authorize":
        return mutate_operation_state(directory, request)
    if action == "cancel":
        return cancel_mutation(directory, request)
    if action == "commit":
        return commit_mutation(directory, request)
    return mutation_status(directory, request)


def scalar_availability():
    return {"status": "supported", "shells": ["hikai"], "compositors": ["hyprland", "niri", "mango"]}


def scalar_summary(setting_id, field):
    return {"id": setting_id, "label": field.label, "type": field.kind, "availability": scalar_availability()}


def scalar_definition(setting_id, field):
    constraints = {}
    if field.kind == "integer":
        low, high, step = field.domain
        constraints = {"minimum": low, "maximum": high, "quantum": step}
    elif field.kind == "enum":
        constraints = {"values": list(field.domain)}
    dependencies = []
    for target, condition, behavior in field.dependencies:
        rule = {"one_of": list(condition)} if type(condition) is tuple else {"equals": condition}
        dependencies.append({"id": target, "behavior": behavior, **rule})
    return {
        **scalar_summary(setting_id, field),
        "catalog_id": field.catalog_id, "storage_key": setting_id.split(".", 1)[1],
        "default": field.default, "description": field.description, "aliases": list(field.aliases),
        "constraints": constraints, "unit": field.unit, "ui_step": field.ui_step, "dependencies": dependencies,
        "access": {"read": True, "write": False, "verify_runtime": False},
    }


def scalar_revision():
    projection = [scalar_definition(name, FIELDS[name]) for name in sorted(FIELDS)]
    return document_revision(json.dumps(projection, sort_keys=True, separators=(",", ":")).encode("ascii"))


def scalar_id(value):
    return type(value) is str and len(value) <= MAX_SETTING_ID_BYTES and SETTING_ID.fullmatch(value)


def scalar_page(request, revision):
    prefix = request.get("prefix")
    cursor = request.get("after_id")
    limit = request.get("limit", MAX_SCALAR_PAGE)
    if type(limit) is not int or not 1 <= limit <= MAX_SCALAR_PAGE:
        raise SettingsProtocolError("invalid_page_limit")
    if prefix is not None and (prefix != "shell" and (not scalar_id(prefix) or not prefix.startswith("shell."))):
        raise SettingsProtocolError("invalid_prefix")
    ordered = sorted(setting_id for setting_id in FIELDS if prefix is None or setting_id.startswith(prefix + "."))
    if not ordered:
        raise SettingsProtocolError("unsupported_prefix")
    start = 0
    if cursor is not None:
        if not scalar_id(cursor) or cursor not in ordered[:-1]:
            raise SettingsProtocolError("invalid_cursor")
        start = ordered.index(cursor) + 1
    page = ordered[start:start + limit]
    more = start + len(page) < len(ordered)
    return {"catalog_revision": revision, "prefix": prefix, "after_id": cursor, "limit": limit,
            "total": len(ordered), "count": len(page), "truncated": more,
            "next_after_id": page[-1] if more else None,
            "settings": [scalar_summary(setting_id, FIELDS[setting_id]) for setting_id in page]}


def scalar_value(setting_id, raw, values, source):
    field = FIELDS[setting_id]
    _, section, key = setting_id.split(".")
    value = values[section][key]
    existing = raw.get(section) if raw else None
    original = existing.get(key) if type(existing) is dict else None
    quality = "persisted" if type(original) is type(value) and original == value else source
    preference = {"source": quality, "value": value}
    if quality == "persisted":
        preference["persisted"] = original
    states = []
    for target, condition, _ in field.dependencies:
        if target not in FIELDS:
            states.append({"id": target, "status": "unverified", "evidence": "runtime_not_observed"})
        else:
            _, group, name = target.split(".")
            value = values[group][name]
            allowed = condition if type(condition) is tuple else (condition,)
            status = "satisfied" if any(type(value) is type(item) and value == item for item in allowed) else "inactive"
            states.append({"id": target, "status": status, "evidence": "preference_snapshot"})
    return {**scalar_definition(setting_id, field), "preference": preference, "dependency_status": states,
            "effective": {"status": "unverified", "reason": "no_authoritative_runtime_observation"}}


def scalar_response(request, envelope):
    op = request.get("op")
    base = {**envelope, "version": SCALAR_SETTINGS_PROTOCOL, "op": op if type(op) is str and len(op) <= 32 else None}
    try:
        if op not in SCALAR_OPERATIONS:
            raise SettingsProtocolError("unsupported_operation")
        required = {"version", "op", "request_id"}
        if op != "capabilities":
            required.add("catalog_revision")
        if op in ("describe", "get"):
            required.add("ids")
        optional = {"prefix", "after_id", "limit"} if op == "list" else set()
        if not required <= request.keys() <= required | optional:
            raise SettingsProtocolError("invalid_request_fields")
        revision = scalar_revision()
        if op == "capabilities":
            return {**base, "status": "ok", "catalog_revision": revision, "catalog_size": len(FIELDS),
                    "operations": list(SCALAR_OPERATIONS), "write": False,
                    "limits": {"catalog_ids": MAX_SCALAR_IDS, "page_rows": MAX_SCALAR_PAGE, "request_ids": MAX_SETTING_IDS,
                               "id_bytes": MAX_SETTING_ID_BYTES, "request_bytes": REQUEST_BYTES,
                               "response_bytes": RESPONSE_BYTES}}
        if request["catalog_revision"] != revision:
            raise SettingsProtocolError("stale_catalog")
        if op == "list":
            return {**base, "status": "ok", **scalar_page(request, revision)}
        ids = request["ids"]
        if (type(ids) is not list or not 1 <= len(ids) <= MAX_SETTING_IDS
                or not all(scalar_id(name) for name in ids) or len(ids) != len(set(ids))):
            raise SettingsProtocolError("invalid_setting_ids")
        if any(name not in FIELDS for name in ids):
            raise SettingsProtocolError("unsupported_setting")
        if op == "describe":
            return {**base, "status": "ok", "catalog_revision": revision,
                    "settings": [scalar_definition(name, FIELDS[name]) for name in ids]}
        if os.environ.get("HAKUSPACE_HIKAI_SETTINGS_FILE"):
            raise SettingsProtocolError("preference_override")
        raw, values, source, persisted_revision = preference_snapshot()
        return {**base, "status": "ok", "catalog_revision": revision, "document_source": source,
                "revision": persisted_revision, "settings": [scalar_value(name, raw, values, source) for name in ids]}
    except SettingsProtocolError as error:
        return {**base, "status": str(error)}
    except OSError:
        return {**base, "status": "preferences_unavailable"}
    except (ValueError, RecursionError):
        return {**base, "status": "preferences_invalid"}


def domain_response(request, envelope):
    op, domain = request.get("op"), request.get("domain")
    domain = domain if type(domain) is str and len(domain) <= 16 else None
    base = {**envelope, "version": DOMAIN_RUNTIME_PROTOCOL,
            "op": op if type(op) is str and len(op) <= 16 else None, "domain": domain}
    try:
        required = {"version", "op", "request_id"}
        if op in ("capabilities", "discover"):
            if request.keys() != required:
                raise SettingsProtocolError("invalid_request_fields")
            domains = {**RUNTIME_DOMAINS, "chrome": CHROME_IDS} if op == "discover" else RUNTIME_DOMAINS
            return {**base, "status": "ok", "write": False, "domains": {key: list(ids) for key, ids in domains.items()}}
        if op == "domain_info":
            if request.keys() != required | {"domain"}:
                raise SettingsProtocolError("invalid_request_fields")
            if domain not in QUERY_DOMAINS:
                raise SettingsProtocolError("unsupported_setting")
            return {**base, "status": "ok", "ids": list(QUERY_DOMAINS[domain]), "write": False}
        if op != "get":
            raise SettingsProtocolError("unsupported_operation")
        if request.keys() != required | {"domain", "ids"}:
            raise SettingsProtocolError("invalid_request_fields")
        if domain not in QUERY_DOMAINS:
            raise SettingsProtocolError("unsupported_setting")
        allowed = QUERY_DOMAINS[domain]
        ids = request["ids"]
        if (type(ids) is not list or not 1 <= len(ids) <= len(allowed)
                or not all(type(item) is str for item in ids) or len(ids) != len(set(ids))):
            raise SettingsProtocolError("invalid_setting_ids")
        if any(ident not in allowed for ident in ids):
            raise SettingsProtocolError("unsupported_setting")
        if os.environ.get("HAKUSPACE_HIKAI_SETTINGS_FILE"):
            raise SettingsProtocolError("preference_override")
        raw, values, source, revision = preference_snapshot()
        frame_domain = domain != "sound"
        runtime, observed = runtime_observation(ids, source, revision, extended=True, geometry=domain == "geometry",
                                               chrome=domain == "chrome", visual=domain == VISUAL_DOMAIN)
        settings = []
        for ident in ids:
            row = scalar_value(ident, raw, values, source) if frame_domain else setting_value(ident, raw, values, source)
            obs = observed.get(ident)
            row["observed"] = obs if frame_domain else ({k: obs[k] for k in ("value", "draft", "conflict")} if obs else None)
            row["effective"] = (classify_geometry(ident, row["preference"], obs, runtime, values) if frame_domain
                                else classify_effective(row, obs, runtime))
            settings.append(row)
        return {**base, "status": "ok", "document_source": source, "revision": revision, "settings": settings, "runtime": runtime}
    except SettingsProtocolError as error:
        return {**base, "status": str(error)}
    except OSError:
        return {**base, "status": "preferences_unavailable"}
    except (ValueError, RecursionError):
        return {**base, "status": "preferences_invalid"}


def settings_response(data):
    response = {"version": SETTINGS_PROTOCOL, "preference_schema": DEFAULTS["version"],
                "provider": SETTINGS_PROVIDER, "request_id": None, "op": None}
    try:
        if len(data) > REQUEST_BYTES:
            raise SettingsProtocolError("request_too_large")
        request = strict_json(data)
        if type(request) is not dict:
            raise SettingsProtocolError("invalid_request")
        request_id = request.get("request_id")
        if not isinstance(request_id, str) or not REQUEST_ID.fullmatch(request_id):
            raise SettingsProtocolError("invalid_request_id")
        response["request_id"] = request_id
        op = request.get("op")
        version = request.get("version")
        if type(version) is int and version == DOMAIN_RUNTIME_PROTOCOL:
            return domain_response(request, response)
        if type(version) is int and version == SCALAR_SETTINGS_PROTOCOL:
            return scalar_response(request, response)
        if type(version) is int and version == MUTATION_SETTINGS_PROTOCOL and op in MUTATION_OPERATIONS:
            response.update(version=version, op=op)
            return {**response, **mutation_response(request)}
        if version == EXTENDED_RUNTIME_PROTOCOL and type(version) is int:
            response["version"] = version
            response["op"] = op if type(op) is str and len(op) <= 32 else None
            if op not in ("capabilities", "get"):
                raise SettingsProtocolError("unsupported_operation")
        if op not in ("capabilities", "describe", "get"):
            raise SettingsProtocolError("unsupported_operation")
        response["op"] = op
        if type(version) is not int or version not in (SETTINGS_PROTOCOL, RUNTIME_SETTINGS_PROTOCOL, MUTATION_SETTINGS_PROTOCOL,
                                                  EXTENDED_RUNTIME_PROTOCOL):
            raise SettingsProtocolError("unsupported_protocol")
        response["version"] = version
        expected = {"version", "request_id", "op"}
        if op != "capabilities":
            expected.add("ids")
        if request.keys() != expected:
            raise SettingsProtocolError("invalid_request_fields")
        extended = version == EXTENDED_RUNTIME_PROTOCOL
        runtime_ids = EXTENDED_RUNTIME_IDS if extended else RUNTIME_IDS
        available_ids = runtime_ids if extended else PILOT_LABELS
        if op == "capabilities":
            capabilities = {**response, "status": "ok", "ids": list(available_ids), "write": False}
            if version >= RUNTIME_SETTINGS_PROTOCOL:
                capabilities["runtime_ids"] = list(runtime_ids)
            return capabilities
        ids = request["ids"]
        if (type(ids) is not list or not 1 <= len(ids) <= (len(runtime_ids) if extended else MAX_SETTING_IDS) or any(
                not isinstance(i, str) or len(i) > 96 or not SETTING_ID.fullmatch(i) for i in ids
        ) or len(set(ids)) != len(ids)):
            raise SettingsProtocolError("invalid_setting_ids")
        if any(i not in available_ids for i in ids):
            raise SettingsProtocolError("unsupported_setting")
        if op == "describe":
            definitions = [setting_definition(i) for i in ids]
            if version >= RUNTIME_SETTINGS_PROTOCOL:
                for definition in definitions:
                    definition["access"]["verify_runtime"] = definition["id"] in RUNTIME_IDS
            return {**response, "status": "ok", "settings": definitions}
    except SettingsProtocolError as error:
        return {**response, "status": str(error)}
    except (ValueError, RecursionError):
        return {**response, "status": "invalid_json"}
    try:
        raw, values, source, revision = preference_snapshot()
    except SettingsProtocolError as error:
        return {**response, "status": str(error)}
    except OSError:
        return {**response, "status": "preferences_unavailable"}
    except (ValueError, RecursionError):
        return {**response, "status": "preferences_invalid"}
    output = {**response, "status": "ok", "document_source": source, "revision": revision,
              "settings": [setting_value(i, raw, values, source) for i in ids]}
    if version >= RUNTIME_SETTINGS_PROTOCOL:
        requested = [i for i in ids if i in runtime_ids]
        output["runtime"] = None
        if requested:
            runtime, observed = runtime_observation(requested, source, revision, extended=extended)
            output["runtime"] = runtime
            for row in output["settings"]:
                if row["id"] in requested:
                    observation = observed.get(row["id"])
                    row["observed"] = {key: observation[key] for key in ("value", "draft", "conflict")} if observation else None
                    row["effective"] = classify_effective(row, observation, runtime)
    return output


def serve_settings_protocol():
    response = settings_response(sys.stdin.buffer.read(REQUEST_BYTES + 1))
    payload = json.dumps(response, ensure_ascii=True, separators=(",", ":")).encode("ascii")
    if len(payload) + 1 > RESPONSE_BYTES:
        payload = json.dumps({"version": response["version"], "preference_schema": DEFAULTS["version"],
                              "provider": SETTINGS_PROVIDER, "request_id": response["request_id"],
                              "op": response["op"], "status": "response_too_large"}).encode("ascii")
    sys.stdout.buffer.write(payload + b"\n")


if __name__ == "__main__":
    if sys.argv[1:] == ["settings-protocol"]:
        serve_settings_protocol()
        sys.exit(0)
    if len(sys.argv) == 2 and sys.argv[1] in ("settings-fixture-worker", OWNER_ENTRY):
        try:
            run_mutation_worker(qualified=sys.argv[1] == OWNER_ENTRY)
        except (OSError, ValueError, RecursionError, KeyError, TypeError):
            sys.exit(1)
        sys.exit(0)
    try:
        print(json.dumps(run(sys.argv[1] if len(sys.argv) == 2 else "")))
    except (OSError, ValueError, UnicodeError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
