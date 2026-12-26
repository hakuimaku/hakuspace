# HAKU-DESC: Detects and names the active compositor for Python callers.
# HAKU-META: {"v":1,"scope":"lib","kind":"library","domain":"compositor","interface":"haku_wm.py"}
# HAKU-TAGS: compositor, detection, session
"""Resolve compositor identity from session environment hints."""

import os

_SIGNATURES = (
    ("HYPRLAND_INSTANCE_SIGNATURE", "hyprland"),
    ("NIRI_SOCKET", "niri"),
    ("MANGO_INSTANCE_SIGNATURE", "mango"),
)
_DESKTOP_TOKENS = {
    "hyprland": ("hyprland",),
    "niri": ("niri",),
    "mango": ("mango", "mangowm", "mangowc"),
    "labwc": ("labwc",),
}
_DISPLAY_NAMES = {
    "hyprland": "Hyprland",
    "niri": "Niri",
    "mango": "MangoWM",
    "labwc": "LabWC",
}


def detect_wm(env=None) -> str:
    env = os.environ if env is None else env
    for key, wm in _SIGNATURES:
        if env.get(key):
            return wm

    for key in ("XDG_CURRENT_DESKTOP", "XDG_SESSION_DESKTOP"):
        desktop = (env.get(key) or "").lower()
        tokens = set(desktop.split(":"))
        for wm, aliases in _DESKTOP_TOKENS.items():
            if tokens.intersection(aliases):
                return wm
        for wm in _DESKTOP_TOKENS:
            if wm in desktop:
                return wm

    return "unknown"


def display_name(wm=None) -> str:
    return _DISPLAY_NAMES.get(detect_wm() if wm is None else wm, "Unknown")
