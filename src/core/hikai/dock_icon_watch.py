#!/usr/bin/env python3
# HAKU-DESC: Streams fresh Dock icon URLs as the GTK theme or resolved icon files change.
# HAKU-META: {"v":1,"scope":"hikai","kind":"service","domain":"shell-chrome","interface":"dock_icon_watch.py"}
# HAKU-TAGS: dock, icons, watcher
"""Stream fresh Dock icon file URLs when GTK themes or displayed files change."""
import configparser
import json
import os
from pathlib import Path
import sys

import gi
gi.require_version('Gtk', '3.0')
from gi.repository import Gio, GLib, Gtk


class IconWatcher:
    # Share one native theme index and file-monitor set across every Dock output.
    def __init__(self):
        self.icons = []
        self.size = 48
        self.pending = 0
        self.monitors = {}
        self.input_buffer = b''
        self.config = Path(os.environ.get('XDG_CONFIG_HOME') or Path.home() / '.config') / 'gtk-3.0/settings.ini'
        source = Gio.SettingsSchemaSource.get_default()
        schema = source.lookup('org.gnome.desktop.interface', True) if source else None
        self.settings = Gio.Settings.new_full(schema, None, None) if schema else None
        if self.settings:
            self.settings.connect('changed::icon-theme', self.settings_changed)
        Gtk.init_check()
        gtk_settings = Gtk.Settings.get_default()
        self.theme_name = gtk_settings.get_property('gtk-icon-theme-name') if gtk_settings else self.config_theme()
        os.set_blocking(sys.stdin.fileno(), False)
        GLib.io_add_watch(sys.stdin, GLib.IO_IN | GLib.IO_HUP, self.read_request)

    # Honor the same GTK theme file used by the shell's GTK platform integration.
    def config_theme(self):
        config = configparser.ConfigParser(interpolation=None)
        try:
            config.read(self.config)
            name = config.get('Settings', 'gtk-icon-theme-name', fallback='').strip().strip('"\'')
            if name:
                return name
        except (configparser.Error, OSError):
            pass
        return self.settings.get_string('icon-theme') if self.settings else 'Adwaita'

    # Desktop theme changes take effect without restarting the image consumer.
    def settings_changed(self, settings, key):
        self.theme_name = settings.get_string(key)
        self.schedule()

    # Coalesce editor replacements and batches of regenerated icon assets.
    def schedule(self, *args, immediate=False):
        if immediate:
            if self.pending:
                GLib.source_remove(self.pending)
            self.pending = GLib.idle_add(self.publish)
        elif not self.pending:
            self.pending = GLib.timeout_add(120, self.publish)

    # Watch both a symlink and its target, including atomic file replacement.
    def watch(self, paths):
        for path in self.monitors.keys() - paths.keys():
            self.monitors.pop(path).cancel()
        for path in paths.keys() - self.monitors.keys():
            try:
                file = Gio.File.new_for_path(path)
                monitor = (file.monitor_directory if paths[path] else file.monitor_file)(Gio.FileMonitorFlags.NONE, None)
                monitor.connect('changed', self.file_changed)
                self.monitors[path] = monitor
            except GLib.Error:
                continue

    # Reload theme configuration before resolving another batch of file URLs.
    def file_changed(self, monitor, file, other, event):
        if file.get_path() in (str(self.config), str(self.config.resolve())):
            self.theme_name = self.config_theme()
        self.schedule()

    # Monitor the active theme, its inherited directories and roots for newly added icons.
    def theme_paths(self, theme):
        paths = {str(self.config): False, str(self.config.resolve()): False}
        pending = [self.theme_name, 'hicolor']
        visited = set()
        for root in theme.get_search_path():
            parent = Path(root)
            while not parent.is_dir() and parent != parent.parent:
                parent = parent.parent
            paths[str(parent)] = True
        while pending:
            name = pending.pop()
            if name in visited:
                continue
            visited.add(name)
            for root in theme.get_search_path():
                directory = Path(root) / name
                if not directory.is_dir():
                    continue
                paths[str(directory)] = True
                index = directory / 'index.theme'
                paths[str(index)] = False
                config = configparser.ConfigParser(interpolation=None, strict=False)
                try:
                    config.read(index)
                    pending.extend(name.strip() for name in config.get('Icon Theme', 'Inherits', fallback='').split(',') if name.strip())
                    for key in ('Directories', 'ScaledDirectories'):
                        for folder in config.get('Icon Theme', key, fallback='').split(','):
                            if folder.strip():
                                paths[str(directory / folder.strip())] = True
                except (configparser.Error, OSError):
                    continue
        return paths

    @staticmethod
    def icon_candidates(name):
        candidates = []
        def add(value):
            if value and value not in candidates:
                candidates.append(value)

        add(name)
        lower = name.lower()
        for ext in ('.png', '.svg', '.xpm', '.ico'):
            if lower.endswith(ext):
                stem = name[:-len(ext)]
                add(stem)
                add(stem.lower())
                break
        add(lower)
        if '.' in name:
            tail = name.rsplit('.', 1)[-1]
            if tail and tail.lower() not in ('bin', 'exe', 'app', 'desktop'):
                add(tail)
                add(tail.lower())
        return candidates

    def resolve_icon_filename(self, theme, name):
        if os.path.isabs(name):
            return name if os.path.isfile(name) else None
        candidates = self.icon_candidates(name)
        flags = Gtk.IconLookupFlags.FORCE_SIZE
        # Try non-symbolic names first so theme fallbacks do not shadow hicolor app icons.
        non_sym = [c for c in candidates if not c.endswith('-symbolic')]
        info = theme.choose_icon_for_scale(non_sym, self.size, 1, flags) if non_sym else None
        if info is None:
            info = theme.choose_icon_for_scale(candidates, self.size, 1, flags)
        if info is not None:
            return info.get_filename()
        for root in ('/usr/share/pixmaps', '/usr/share/icons', '/usr/local/share/pixmaps', '/usr/local/share/icons'):
            for candidate in candidates:
                for ext in ('.svg', '.png', '.xpm'):
                    probe = os.path.join(root, candidate + ext)
                    if os.path.isfile(probe):
                        return probe
        return None

    # File versions invalidate Qt image decoding without changing the application model.
    def publish(self):
        self.pending = 0
        theme = Gtk.IconTheme.new()
        theme.set_custom_theme(self.theme_name)
        sources = {}
        paths = self.theme_paths(theme)
        for name in self.icons:
            filename = self.resolve_icon_filename(theme, name)
            if not filename:
                continue
            path = Path(filename)
            if str(path.parent) not in paths:
                paths[str(path)] = False
            resolved = path.resolve()
            if resolved != path and str(resolved.parent) not in paths:
                paths[str(resolved)] = False
            try:
                stat = path.stat()
                sources[name] = path.as_uri() + '?v=' + str(stat.st_mtime_ns) + '-' + str(stat.st_ctime_ns)
            except OSError:
                continue
        self.watch(paths)
        print(json.dumps(sources), flush=True)
        return GLib.SOURCE_REMOVE

    # Receive only the icon names currently represented in the shared Dock model.
    def read_request(self, stream, condition):
        chunk = os.read(stream.fileno(), 65536)
        if not chunk:
            loop.quit()
            return GLib.SOURCE_REMOVE
        self.input_buffer += chunk
        while b'\n' in self.input_buffer:
            line, self.input_buffer = self.input_buffer.split(b'\n', 1)
            self.accept_request(line)
        return GLib.SOURCE_CONTINUE

    # Validate a complete request before replacing the active icon set.
    def accept_request(self, line):
        try:
            request = json.loads(line)
            icons, size = request['icons'], request['size']
            if not isinstance(icons, list) or any(not isinstance(icon, str) or '\0' in icon for icon in icons):
                raise ValueError('Invalid icon names')
            if type(size) is not int or not 1 <= size <= 512:
                raise ValueError('Invalid icon size')
            self.icons = list(dict.fromkeys(icon for icon in icons if icon))
            self.size = size
            self.schedule(immediate=True)
        except (ValueError, KeyError, TypeError) as error:
            print('Dock icon request: ' + str(error), file=sys.stderr, flush=True)


if __name__ == '__main__':
    loop = GLib.MainLoop()
    watcher = IconWatcher()
    loop.run()
