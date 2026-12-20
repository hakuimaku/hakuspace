# HAKU-DESC: Projects existing HakuSpace theme values to data for Hyprland titlebars.
# HAKU-META: {"v":1,"scope":"shared","kind":"library","domain":"appearance","interface":"hyprland_titlebar_style.py"}
# HAKU-TAGS: hyprland, titlebar, theme

import hashlib
import json
import os
from pathlib import Path
import re
import stat
import sys

core = Path(__file__).resolve().parent.parent
if (core / "classic/classic_palette.py").is_file():
    sys.path.extend(str(core / folder) for folder in ("classic", "hikai", "lib"))

from accent_palette import derive
from classic_palette import PALETTES, labwc_themerc_lines, resolve_scheme
from haku_state import state_path
from hikai_settings_ctl import canonical_preferences, preference_snapshot as hikai_preferences
from theme_settings_ctl import THEME_FIELDS, parse_appearance_env, validate_font_family, validate_font_size


COLOR = re.compile(r"#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?")
THEME_SOURCE = "quickshell/hakuspace/config/Design.qml"
COLOR_FIELDS = {
    "active", "inactive", "title_active", "title_inactive", "frame_active", "frame_inactive",
    "button", "button_close", "button_maximize", "button_minimize",
    "button_inactive", "button_glyph", "button_border",
}
DIMENSIONS = {
    "height": (20, 64), "font_size": (8, 32), "radius": (0, 24), "border": (0, 8),
    "button_size": (12, 40), "button_radius": (0, 20), "button_outline": (0, 3),
    "padding": (0, 24), "button_gap": (0, 24),
}


def read_input(path, limit):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    except FileNotFoundError:
        return None
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_size > limit:
            raise ValueError(f"Invalid titlebar input {path.name}")
        content = stream.read(limit + 1)
    if len(content) > limit:
        raise ValueError(f"Titlebar input too large: {path.name}")
    return content.decode()


def design_path():
    config = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    installed = config / THEME_SOURCE
    if installed.is_file():
        return installed.resolve(strict=True)
    return core.parent / "home/.config" / THEME_SOURCE


def source_signature():
    inputs = (
        state_path("shell.backend"), state_path("theme.appearance.env"), state_path("theme.classic.palette"),
        state_path("theme.classic.palette.effective"), canonical_preferences(), design_path(),
    )
    result = []
    for path in inputs:
        try:
            info = path.stat()
            result.append((info.st_dev, info.st_ino, info.st_mtime_ns, info.st_size))
        except FileNotFoundError:
            result.append(None)
    return hashlib.sha256(json.dumps(result).encode()).hexdigest()


def theme_values():
    source = read_input(state_path("theme.appearance.env"), 32768)
    fields = parse_appearance_env(source) if source is not None else {}
    defaults = {field.storage_key: field.default for field in THEME_FIELDS.values()}
    font = validate_font_family(fields.get("FONT_FAMILY", (None, defaults["FONT_FAMILY"]))[1])
    size = validate_font_size(*fields["FONT_SIZE"]) if "FONT_SIZE" in fields else defaults["FONT_SIZE"]
    seed = fields.get("ACCENT_SEED", fields.get("ACCENT_COLOR", (None, "#ffffff")))[1]
    if not re.fullmatch(r"#[0-9a-fA-F]{6}", seed):
        raise ValueError("Invalid accent seed")
    accents = derive(seed)
    for mode in ("dark", "light"):
        if f"ACCENT_{mode.upper()}" in fields:
            accent = fields[f"ACCENT_{mode.upper()}"][1]
            if not re.fullmatch(r"#[0-9a-fA-F]{6}", accent):
                raise ValueError("Invalid accent")
            accents[mode] = accent
    return font, min(max(size, 8), 32), accents


def design_tokens(text):
    # Read only literal shared tokens. QML expressions and fonts are never executed or interpolated as code.
    return dict(re.findall(
        r'^\s*readonly property (?:color|int) (\w+):\s*("(?:#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?)"|\d+)\s*$',
        text, re.MULTILINE,
    ))


def hikai_style(size, accents):
    _, prefs, _, _ = hikai_preferences()
    appearance = prefs["appearance"]
    tone = {"ink": "Ink", "dark": "Default", "soft": "Soft"}[appearance["surfaceTone"]]
    follow = appearance.get("hyprbarFollowColorMode", True)
    mode = appearance["colorMode"] if follow else appearance.get("hyprbarColorMode", "dark")
    polarity = mode.title()
    tokens = design_tokens(design_path().read_text(encoding="utf-8"))

    def color(name):
        value = tokens[name + polarity].strip('"')
        # QML 8-digit hex colors are #AARRGGBB; Hyprland rgba() expects #RRGGBBAA.
        return f"#{value[3:]}{value[1:3]}" if len(value) == 9 else value

    def dimension(name):
        return int(tokens[name])

    v_padding = dimension("spaceSm")
    padding = dimension("spaceLg")
    gap = dimension("spaceSm")
    bar_height = min(64, max(dimension("controlHeight"), size + 2 * v_padding))
    button_size = bar_height - 2 * v_padding
    radius = round(appearance["baseRadius"] * 0.65)
    return {
        "profile": f"hikai-{mode}-{appearance['surfaceTone']}",
        "height": bar_height, "radius": radius, "border": dimension("defaultBorderWidth"),
        "active": color("surface" + tone), "inactive": color("hover" + tone),
        "title_active": color("overlayInk"), "title_inactive": color("fgMuted"),
        "frame_active": accents[mode], "frame_inactive": color("hover" + tone),
        "button": "#00000000",
        "button_close": tokens["windowCloseColor"].strip('"'),
        "button_maximize": tokens["windowMaximizeColor"].strip('"'),
        "button_minimize": tokens["windowMinimizeColor"].strip('"'),
        "button_inactive": "#00000000", "button_glyph": tokens["overlayInkLight"].strip('"'),
        "button_border": color("overlayInk"), "button_outline": 0,
        "button_size": button_size, "button_radius": button_size // 2,
        "padding": padding, "button_gap": gap,
    }


def classic_style(size, accents):
    requested = (read_input(state_path("theme.classic.palette"), 256) or "auto").strip()
    previous = (read_input(state_path("theme.classic.palette.effective"), 256) or "").strip()
    if requested not in PALETTES and requested != "auto":
        raise ValueError("Invalid Classic palette")
    profile = resolve_scheme(accents["seed"], requested, previous)
    tokens = PALETTES[profile]
    labwc = dict(line.split(": ", 1) for line in labwc_themerc_lines(profile) if ": " in line)
    button = int(labwc["window.button.width"])
    vertical = int(labwc["window.titlebar.padding.height"])
    return {
        "profile": f"classic-{profile}",
        "height": max(button, size) + 2 * vertical, "border": int(labwc["border.width"]), "radius": 0,
        "active": tokens["title_bg"], "inactive": tokens["panel_bg"],
        "title_active": tokens["title_fg"], "title_inactive": tokens["text_muted"],
        "frame_active": tokens["select_bg"], "frame_inactive": tokens["window_bg"],
        "button": tokens["button_bg"],
        "button_close": tokens["button_bg"],
        "button_maximize": tokens["button_bg"],
        "button_minimize": tokens["button_bg"],
        "button_inactive": tokens["panel_bg"], "button_glyph": tokens["button_fg"],
        "button_border": tokens["border_light"], "button_outline": int(labwc["border.width"]),
        "button_size": button, "button_radius": 0, "padding": int(labwc["window.titlebar.padding.width"]),
        "button_gap": int(labwc["window.button.spacing"]),
    }


def validate(style):
    if (not isinstance(style, dict)
            or style.keys() != COLOR_FIELDS | DIMENSIONS.keys() | {"schema", "backend", "profile", "font"}
            or style["schema"] != 1 or style["backend"] not in ("hikai", "classic")
            or not isinstance(style["profile"], str)
            or not re.fullmatch(r"(hikai|classic)-[a-z-]{1,26}", style["profile"])
            or not style["profile"].startswith(style["backend"] + "-")):
        raise ValueError("Invalid titlebar style")
    for key in COLOR_FIELDS:
        if not isinstance(style[key], str) or not COLOR.fullmatch(style[key]):
            raise ValueError(f"Invalid titlebar color: {key}")
    for key, (low, high) in DIMENSIONS.items():
        if type(style[key]) is not int or not low <= style[key] <= high:
            raise ValueError(f"Invalid titlebar dimension: {key}")
    if style["button_size"] > style["height"]:
        raise ValueError("Titlebar buttons exceed titlebar height")
    validate_font_family(style["font"])
    return style


def project():
    backend = (read_input(state_path("shell.backend"), 256) or "classic").strip()
    font, size, accents = theme_values()
    if backend == "classic":
        style = classic_style(size, accents)
    elif backend == "hikai":
        style = hikai_style(size, accents)
    else:
        raise ValueError("Invalid shell backend")
    return validate({"schema": 1, "backend": backend, "font": font, "font_size": size, **style})


def revision(style):
    return hashlib.sha256(json.dumps(style, sort_keys=True).encode()).hexdigest()
