#!/usr/bin/env python3
# HAKU-DESC: Bridges desktop widget requests to the live grid or standalone layout storage.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"desktop","interface":"desktop_grid_ctl.py"}
# HAKU-TAGS: desktop, grid, widgets, ipc
"""JSON-line desktop grid bridge; standalone operation never writes icon positions."""

import configparser
from copy import deepcopy
import fcntl
import json
import os
from pathlib import Path
import socket
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'lib'))
import desktop_grid as grid
from haku_state import state_path

OPS = {'get_state', 'set_geometry', 'add_widget', 'duplicate_widget', 'move_widget',
       'update_widget', 'remove_widget', 'reload_widgets', 'set_widgets_visible'}


def read_flag(key, default=''):
    try:
        return state_path(key).read_text(encoding='utf-8').strip()
    except FileNotFoundError:
        return default


def forward(request):
    """Only connect failures permit fallback; a lost reply must never replay a mutation."""
    path = Path(os.environ.get('XDG_RUNTIME_DIR', '/tmp')) / 'hakuspace/desktop-grid.sock'
    try:
        client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    except PermissionError:
        return None
    with client:
        client.settimeout(1.5)
        try:
            client.connect(str(path))
        except (FileNotFoundError, ConnectionRefusedError, PermissionError):
            return None
        client.sendall((json.dumps(request, allow_nan=False) + '\n').encode())
        response = bytearray()
        while b'\n' not in response:
            chunk = client.recv(65536)
            if not chunk:
                raise ValueError('socket_closed')
            response.extend(chunk)
            if len(response) > 4 * 1024 * 1024:
                raise ValueError('response_too_large')
        result = json.loads(response.split(b'\n', 1)[0])
        if not isinstance(result, dict) or type(result.get('ok')) is not bool:
            raise ValueError('invalid_response')
        return result


def cell_dimensions():
    conf = configparser.ConfigParser()
    conf.read(Path.home() / 'hakucfg/config/desktop-icons.conf')
    settings = conf['Settings'] if conf.has_section('Settings') else {}
    if 'icon_size' not in settings and 'font_size' not in settings:
        return 100, 100
    icon = max(24, min(int(settings.get('icon_size', 70)), 256))
    font = max(8, min(int(settings.get('font_size', 14)), 32))
    return (max(96, icon + max(36, round(font * 2.2))),
            max(96, icon + max(34, round(font * 2.8) + 8)))


def standalone(request):
    layout_path = state_path('desktop.widgets.layout.json')
    layout_path.parent.mkdir(parents=True, exist_ok=True)
    # Serializes standalone read-modify-replace across independent CLI invocations.
    with open(str(layout_path) + '.lock', 'a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        return standalone_locked(request, layout_path)


def standalone_locked(request, layout_path):
    raw = grid.load_widgets_layout(layout_path)
    if 'aliases' in request:
        aliases = request['aliases']
        if (not isinstance(aliases, dict)
                or any(not isinstance(key, str) or not isinstance(value, str)
                       for key, value in aliases.items())):
            raise ValueError('invalid')
        raw = grid.merge_monitor_aliases(raw, aliases)
    backend = 'hikai' if read_flag('shell.backend') == 'hikai' else 'classic'
    icons_enabled = read_flag('desktop.icons.enabled') == '1'
    conf_path = Path.home() / 'hakucfg/config/desktop-icons.conf'
    conf = configparser.ConfigParser()
    conf.read(conf_path)
    icons_visible = conf.getboolean('Settings', 'show_desktop_icons', fallback=True)
    widgets_visible = conf.getboolean('Settings', 'show_desktop_widgets', fallback=True)
    sizes = request.get('screenSizes', {})
    insets = request.get('insets', request.get('monitors', {}))
    if not isinstance(sizes, dict) or not isinstance(insets, dict):
        raise ValueError('invalid')
    cell_w, cell_h = cell_dimensions()
    metrics = {}
    for name, size in sizes.items():
        if not isinstance(name, str) or not name or not isinstance(size, dict):
            raise ValueError('invalid')
        metrics[name] = grid.compute_grid_metrics(size['width'], size['height'],
                                                  insets.get(name, {}), cell_w, cell_h, 6)

    def state():
        monitors = {}
        for name, metric in metrics.items():
            requested = grid.extract_monitor_widgets(raw, name)
            monitors[name] = dict(cols=metric.cols, rows=metric.rows, cellW=metric.cell_w,
                                  cellH=metric.cell_h, gapX=metric.gap_x, gapY=metric.gap_y,
                                  insets={edge: getattr(metric, edge) for edge in ('left', 'right', 'top', 'bottom')},
                                  width=sizes[name]['width'], height=sizes[name]['height'],
                                  requestedWidgets=requested,
                                  effectiveWidgets=grid.effective_monitor_widgets(requested, metric.cols, metric.rows))
        return dict(ok=True, backend=backend, widgetsEnabled=(backend == 'hikai' and icons_enabled), monitors=monitors,
                    iconsVisible=icons_visible, widgetsVisible=(backend == 'hikai' and widgets_visible),
                    catalog=deepcopy(grid.WIDGET_CATALOG), standalone=True)

    op = request['op']
    if op == 'set_widgets_visible':
        if type(request.get('visible')) is not bool:
            raise ValueError('invalid')
        if backend != 'hikai':
            raise ValueError('classic_locked')
        widgets_visible = request['visible']
        if not conf.has_section('Settings'):
            conf.add_section('Settings')
        conf.set('Settings', 'show_desktop_widgets', str(widgets_visible))
        conf_path.parent.mkdir(parents=True, exist_ok=True)
        with conf_path.open('w', encoding='utf-8') as stream:
            conf.write(stream)
        return dict(ok=True, state=state())
    if op in ('get_state', 'set_geometry', 'reload_widgets'):
        return state()
    if not icons_enabled:
        raise ValueError('icons_disabled')
    if backend != 'hikai':
        raise ValueError('classic_locked')
    name = request['monitor']
    if name not in metrics:
        raise ValueError('monitor_not_found')
    requested = grid.extract_monitor_widgets(raw, name)
    wid = request.get('id', '')
    if not isinstance(wid, str) or (not wid and op != 'add_widget'):
        raise ValueError('invalid')
    metric = metrics[name]
    effective = grid.effective_monitor_widgets(requested, metric.cols, metric.rows)
    if op == 'update_widget':
        requested = grid.update_widget_config(requested, wid, request['config'])
    elif op == 'remove_widget':
        if wid not in requested:
            raise ValueError('not_found')
        del requested[wid]
    else:
        if op in ('add_widget', 'duplicate_widget'):
            wid, result = grid.place_widget_addition(requested, effective, {}, request, metric.cols, metric.rows)
        else:
            if wid not in effective:
                raise ValueError('not_found')
            if any(type(request[field]) is not int or request[field] < 0 for field in ('col', 'row')):
                raise ValueError('invalid')
            result = grid.solve_move_widget(effective, {}, wid, request['col'], request['row'], metric.cols, metric.rows)
        if not result[0]:
            raise ValueError(result[3])
        for key, record in result[1].items():
            if key == wid or record != effective.get(key):
                requested[key] = record
    raw = grid.merge_monitor_widgets(raw, name, requested)
    grid.save_widgets_layout_atomic(layout_path, raw)
    response = dict(ok=True, state=state())
    if op in ('add_widget', 'duplicate_widget'):
        response['id'] = wid
    return response


def dispatch(request):
    if not isinstance(request, dict):
        raise ValueError('invalid')
    op = request.get('op')
    if op not in OPS:
        raise ValueError('unknown_op')
    response = forward(request)
    return response if response is not None else standalone(request)


def main():
    try:
        # Avoid argparse's stderr/SystemExit contract: every invocation returns JSON.
        if len(sys.argv) == 3 and sys.argv[1] == '--json':
            payload = sys.argv[2]
        elif len(sys.argv) == 1:
            payload = sys.stdin.readline()
        else:
            raise ValueError('invalid_arguments')
        request = json.loads(payload)
        response = dispatch(request)
    except json.JSONDecodeError:
        response = dict(ok=False, reason='invalid_json')
    except socket.timeout:
        response = dict(ok=False, reason='socket_timeout')
    except (KeyError, TypeError, OverflowError, AttributeError, RecursionError, configparser.Error):
        response = dict(ok=False, reason='invalid')
    except ValueError as error:
        reasons = {'unknown_op', 'classic_locked', 'monitor_not_found', 'not_found', 'icons_disabled',
                   'max_instances', 'already_exists', 'unsupported_type', 'bounds', 'no_space', 'invalid',
                   'invalid_arguments', 'socket_closed', 'response_too_large', 'invalid_response'}
        response = dict(ok=False, reason=str(error) if str(error) in reasons else 'invalid')
    except OSError:
        response = dict(ok=False, reason='io_error')
    try:
        payload = json.dumps(response, allow_nan=False)
    except (ValueError, TypeError, RecursionError):
        payload = '{"ok": false, "reason": "invalid_response"}'
    print(payload)
    return 0


if __name__ == '__main__':
    sys.exit(main())
