#!/usr/bin/env python3
# HAKU-DESC: Reads and applies desktop appearance settings and synchronizes managed GTK settings and CSS links.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"appearance","interface":"appearance_settings.py"}
# HAKU-TAGS: gtk, cursor, css
"""Keep native GTK settings and existing managed CSS links aligned with the mode."""
import ast
import configparser
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile


def current_themes(strict=False):
    """Read selected names; strict verification forbids native-settings fallback."""
    config = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    native = configparser.ConfigParser(interpolation=None)
    try:
        native.read(config / "gtk-3.0/settings.ini")
    except (OSError, configparser.Error):
        native.clear()
    result = {}
    for key, option in (("gtk", "gtk-theme-name"), ("icons", "gtk-icon-theme-name")):
        name = native.get("Settings", option, fallback="")
        try:
            output = subprocess.run(["gsettings", "get", "org.gnome.desktop.interface",
                                     "gtk-theme" if key == "gtk" else "icon-theme"],
                                    capture_output=True, text=True, timeout=5, check=True)
            selected = ast.literal_eval(output.stdout.strip())
            if not isinstance(selected, str) or '\n' in selected or '\r' in selected:
                raise ValueError('invalid theme-name readback')
            name = selected
        except (OSError, ValueError, SyntaxError, subprocess.SubprocessError) as error:
            if strict:
                raise ValueError(f'gsettings readback unverified for {option}: {error}') from error
        result[key] = name if "\n" not in name and "\r" not in name else ""
    return result


def write_settings(path, values):
    """Replace only GTK appearance keys, preserving other settings and comments."""
    if path.is_symlink():
        raise ValueError(f"Refusing symlinked GTK settings: {path}")
    original = path.read_text() if path.exists() else "[Settings]\n"
    section = re.search(r'(?ms)^\[Settings\][^\n]*\n(.*?)(?=^\[|\Z)', original)
    if section is None:
        original = original.rstrip() + "\n\n[Settings]\n"
        section = re.search(r'(?ms)^\[Settings\][^\n]*\n(.*?)(?=^\[|\Z)', original)
    body = section[1]
    for key, value in values.items():
        pattern = rf'(?m)^{re.escape(key)}\s*=.*$'
        line = f"{key}={value}"
        body = re.sub(pattern, lambda _: line, body) if re.search(pattern, body) else body.rstrip() + "\n" + line + "\n"
    updated = original[:section.start(1)] + body + original[section.end(1):]
    if updated == original and path.exists():
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=".appearance-", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as stream:
            os.fchmod(stream.fileno(), stat.S_IMODE(path.stat().st_mode) if path.exists() else 0o600)
            stream.write(updated)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


MANAGED_GTK_THEMES = ("Hikaide", "Hikaide-Light", "Cassettk")


def apply(gtk_theme, icon_theme, mode, gtk_directory):
    """Update native settings without creating global CSS overrides or changing cursors."""
    if mode not in ("dark", "light") or any("\n" in value or "\r" in value for value in (gtk_theme, icon_theme)):
        raise ValueError("Invalid appearance mode or theme name")
    config = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    values = {"gtk-theme-name": gtk_theme} if gtk_theme else {}
    # Theme names carry the mode; a sticky dark preference would select Light's dark fallback.
    if gtk_theme in MANAGED_GTK_THEMES:
        values["gtk-application-prefer-dark-theme"] = "0"
    if icon_theme and icon_theme != "system":
        values["gtk-icon-theme-name"] = icon_theme
    if not values:
        return
    paths = [config / f"gtk-{version}/settings.ini" for version in ("3.0", "4.0")]
    for path in paths:
        if path.is_symlink() or path.exists() and not path.is_file():
            raise ValueError(f"Unsafe GTK settings: {path}")
    replacements = []
    # Existing managed overrides must follow the selected theme, including dark fallback imports.
    roots = (Path.home() / ".themes", Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share")) / "themes")
    for name in ("gtk.css", "gtk-dark.css"):
        path = config / "gtk-4.0" / name
        if not path.is_symlink():
            continue
        target = path.resolve(strict=False)
        managed = any(target == root / theme / "gtk-4.0" / name
                      for root in roots for theme in MANAGED_GTK_THEMES)
        if not managed or not gtk_theme:
            continue
        replacement = Path(gtk_directory) / "gtk-4.0" / name
        if gtk_theme in MANAGED_GTK_THEMES and not replacement.is_file():
            raise ValueError(f"Missing GTK override target: {replacement}")
        replacements.append((path, replacement if gtk_theme in MANAGED_GTK_THEMES else None))
    for path in paths:
        write_settings(path, values)
    for path, replacement in replacements:
        if replacement is None:
            path.unlink()
        else:
            with tempfile.TemporaryDirectory(prefix=".appearance-", dir=path.parent) as directory:
                staged = Path(directory) / path.name
                staged.symlink_to(replacement)
                os.replace(staged, path)


def _read_cursor_env(config):
    """Read XCURSOR_THEME and XCURSOR_SIZE from environment.d fallback."""
    env_path = config / "environment.d/90-hakuspace-cursor.conf"
    theme = ""
    size = None
    if env_path.is_file() and not env_path.is_symlink():
        try:
            for line in env_path.read_text().splitlines():
                if line.startswith("XCURSOR_THEME="):
                    val = line.split("=", 1)[1].strip()
                    if val and "\n" not in val and "\r" not in val:
                        theme = val
                elif line.startswith("XCURSOR_SIZE="):
                    raw = line.split("=", 1)[1].strip()
                    if re.fullmatch(r"[1-9][0-9]*", raw):
                        size = int(raw)
        except OSError:
            pass
    return theme, size


def _gsettings_get(key):
    try:
        output = subprocess.run(
            ["gsettings", "get", "org.gnome.desktop.interface", key],
            capture_output=True, text=True, timeout=5, check=True,
        )
        return output.stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return None


def _unique_roots(paths):
    seen = set()
    roots = []
    for path in paths:
        key = str(path)
        if key not in seen:
            seen.add(key)
            roots.append(path)
    return roots


def list_gtk_themes():
    xdg_data = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share"))
    roots = _unique_roots((
        Path.home() / ".themes",
        xdg_data / "themes",
        Path("/usr/local/share/themes"),
        Path("/usr/share/themes"),
    ))
    found = {}
    for root in roots:
        if not root.is_dir():
            continue
        try:
            entries = list(root.iterdir())
        except OSError:
            continue
        for entry in entries:
            name = entry.name
            if name.startswith(".") or not entry.is_dir():
                continue
            if any((entry / marker).exists() for marker in ("gtk-3.0", "gtk-4.0", "index.theme")):
                found.setdefault(name, name)
    return sorted(found.values(), key=str.casefold)


def _icon_roots():
    xdg_data = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share"))
    return _unique_roots((
        Path.home() / ".icons",
        xdg_data / "icons",
        Path("/usr/local/share/icons"),
        Path("/usr/share/icons"),
    ))


def is_icon_theme(entry):
    if entry.name.startswith(".") or entry.name in ("default", "hicolor") or not entry.is_dir():
        return False
    parser = configparser.ConfigParser(interpolation=None, strict=False)
    try:
        with (entry / "index.theme").open(encoding="utf-8-sig", errors="replace") as stream:
            parser.read_file(stream)
        if parser.get("Icon Theme", "Directories", fallback="").strip():
            return True
        if (not (entry / "cursors").is_dir()
                and parser.get("Icon Theme", "Inherits", fallback="").strip()):
            return True
    except (OSError, configparser.Error):
        pass
    return any((entry / marker).is_dir() for marker in (
        "scalable", "symbolic", "16x16", "24x24", "32x32", "48x48", "64x64",
        "apps", "places", "actions", "status",
    ))


def icon_theme_directory(name):
    if not name or any(char in name for char in ("/", "\r", "\n", "\0")):
        return None
    return next((entry for root in _icon_roots()
                 if is_icon_theme(entry := root / name)), None)


def list_icon_and_cursor_themes():
    icons = {}
    cursors = {}
    for root in _icon_roots():
        if not root.is_dir():
            continue
        try:
            entries = list(root.iterdir())
        except OSError:
            continue
        for entry in entries:
            name = entry.name
            if name.startswith(".") or name == "default" or not entry.is_dir():
                continue
            if (entry / "cursors").is_dir():
                cursors.setdefault(name, name)
            if is_icon_theme(entry):
                icons.setdefault(name, name)
    return (
        sorted(icons.values(), key=str.casefold),
        sorted(cursors.values(), key=str.casefold),
    )


def inspect_appearance():
    """Return current and installed GTK, icon, and cursor themes and cursor size."""
    config = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    current = current_themes(strict=False)
    native = configparser.ConfigParser(interpolation=None)
    try:
        native.read(config / "gtk-3.0/settings.ini")
    except (OSError, configparser.Error):
        native.clear()
    env_cursor, env_size = _read_cursor_env(config)

    cursor_theme = ""
    raw_cursor = _gsettings_get("cursor-theme")
    if raw_cursor:
        try:
            selected = ast.literal_eval(raw_cursor)
            if isinstance(selected, str) and "\n" not in selected and "\r" not in selected:
                cursor_theme = selected
        except (ValueError, SyntaxError):
            pass
    if not cursor_theme:
        ini_cursor = native.get("Settings", "gtk-cursor-theme-name", fallback="")
        if "\n" not in ini_cursor and "\r" not in ini_cursor:
            cursor_theme = ini_cursor
    if not cursor_theme:
        cursor_theme = env_cursor

    cursor_size = None
    raw_size = _gsettings_get("cursor-size")
    if raw_size:
        match = re.search(r"([1-9][0-9]*)", raw_size)
        if match:
            cursor_size = int(match.group(1))
    if cursor_size is None:
        raw_ini_size = native.get("Settings", "gtk-cursor-theme-size", fallback="").strip()
        if re.fullmatch(r"[1-9][0-9]*", raw_ini_size):
            cursor_size = int(raw_ini_size)
    if cursor_size is None:
        cursor_size = env_size if env_size is not None else 24

    current["cursor"] = cursor_theme
    current["cursorSize"] = cursor_size
    gtk_list = list_gtk_themes()
    icon_list, cursor_list = list_icon_and_cursor_themes()
    return {
        "current": current,
        "available": {
            "gtk": gtk_list,
            "icons": icon_list,
            "cursors": cursor_list,
        },
    }


def apply_cursor(cursor_theme, cursor_size):
    """Update GTK 3/4 cursor theme and size in native settings.ini."""
    if not cursor_theme or "\n" in cursor_theme or "\r" in cursor_theme:
        raise ValueError("Invalid cursor theme name")
    if not re.fullmatch(r"[1-9][0-9]*", str(cursor_size)):
        raise ValueError("Invalid cursor size")
    config = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    values = {
        "gtk-cursor-theme-name": cursor_theme,
        "gtk-cursor-theme-size": str(cursor_size),
    }
    paths = [config / f"gtk-{version}/settings.ini" for version in ("3.0", "4.0")]
    for path in paths:
        if path.is_symlink() or path.exists() and not path.is_file():
            raise ValueError(f"Unsafe GTK settings: {path}")
    for path in paths:
        write_settings(path, values)


if __name__ == "__main__":
    try:
        if sys.argv[1:] in (["current"], ["current", "--strict"]):
            print(json.dumps(current_themes(strict=sys.argv[1:] == ["current", "--strict"])))
        elif len(sys.argv) == 3 and sys.argv[1] == "icon-directory":
            directory = icon_theme_directory(sys.argv[2])
            if directory is None:
                sys.exit(1)
            print(directory)
        elif sys.argv[1:] == ["inspect"]:
            print(json.dumps(inspect_appearance()))
        elif len(sys.argv) == 4 and sys.argv[1] == "cursor":
            apply_cursor(sys.argv[2], sys.argv[3])
        elif len(sys.argv) == 5:
            apply(*sys.argv[1:])
        else:
            raise ValueError("usage: appearance_settings.py current [--strict] | inspect | icon-directory THEME | cursor THEME SIZE | GTK_THEME ICON_THEME dark|light GTK_DIRECTORY")
    except (OSError, ValueError) as error:
        sys.exit(str(error))
