# HAKU-DESC: Provides responsive desktop grid geometry, widget storage, and atomic move solvers.
# HAKU-META: {"v":1,"scope":"lib","kind":"library","domain":"desktop","interface":"desktop_grid.py"}
# HAKU-TAGS: desktop, grid, widgets
"""Pure desktop layout helpers. Coordinates are cells; no helper mutates inputs."""

from copy import deepcopy
from dataclasses import dataclass
import json
import math
import os
from pathlib import Path
import tempfile


WIDGET_CATALOG = {
    'audio': dict(title='Audio', colSpan=1, rowSpan=1, maxInstances=1, defaultConfig={}),
    'wifi': dict(title='Wi-Fi', colSpan=1, rowSpan=1, maxInstances=1, defaultConfig={}),
    'bluetooth': dict(title='Bluetooth', colSpan=1, rowSpan=1, maxInstances=1, defaultConfig={}),
    'dnd': dict(title='Do Not Disturb', colSpan=1, rowSpan=1, maxInstances=1, defaultConfig={}),
    'power_profile': dict(title='Power Profile', colSpan=1, rowSpan=1, maxInstances=1, defaultConfig={}),
    'logo': dict(title='HakuSpace', colSpan=1, rowSpan=1, maxInstances=1, defaultConfig={}),
    'clock_frameless': dict(title='Clock Text', colSpan=3, rowSpan=2, maxInstances=1, defaultConfig={}),
    'clock_only': dict(title='Analog Clock', colSpan=2, rowSpan=2, maxInstances=1, defaultConfig={}),
    'cava': dict(title='Cava', colSpan=3, rowSpan=2, maxInstances=1, defaultConfig={}),
    'cava_frameless': dict(title='Cava Wave', colSpan=7, rowSpan=2, maxInstances=1, defaultConfig={}),
    'media': dict(title='Media', colSpan=4, rowSpan=2, maxInstances=1, defaultConfig={}),
    'storage': dict(title='Storage', colSpan=4, rowSpan=3, maxInstances=1, defaultConfig={}),
    'performance': dict(title='Performance', colSpan=3, rowSpan=2, maxInstances=1, defaultConfig={}),
    'clock': dict(title='Clock', colSpan=2, rowSpan=2, maxInstances=1, defaultConfig={}),
    'calendar': dict(title='Calendar', colSpan=4, rowSpan=3, maxInstances=1,
                     defaultConfig={'monthOffset': 0}),
    'sticky_note': dict(title='Sticky Note', colSpan=3, rowSpan=2, maxInstances=3,
                        defaultConfig={'title': 'Note', 'text': ''}),
}


@dataclass(frozen=True)
class GridMetrics:
    cols: int
    rows: int
    cell_w: float
    cell_h: float
    gap_x: float
    gap_y: float
    left: float
    right: float
    top: float
    bottom: float
    usable_w: float
    usable_h: float


def compute_grid_metrics(screen_w, screen_h, insets=None, cell_w=100, cell_h=100, min_gap=0):
    """Distribute spare space evenly between fixed-size cells and all four edges."""
    insets = insets or {}
    left, right, top, bottom = (insets.get(k, 0) for k in ('left', 'right', 'top', 'bottom'))
    values = (screen_w, screen_h, cell_w, cell_h, min_gap, left, right, top, bottom)
    if not all(math.isfinite(v) and v >= 0 for v in values) or cell_w <= 0 or cell_h <= 0:
        raise ValueError('Geometry must be finite and nonnegative, with positive cell dimensions')
    usable_w = max(cell_w, screen_w - left - right)
    usable_h = max(cell_h, screen_h - top - bottom)
    cols = max(1, int((usable_w - min_gap) // (cell_w + min_gap)))
    rows = max(1, int((usable_h - min_gap) // (cell_h + min_gap)))
    return GridMetrics(cols, rows, cell_w, cell_h,
                       (usable_w - cols * cell_w) / (cols + 1),
                       (usable_h - rows * cell_h) / (rows + 1),
                       left, right, top, bottom, usable_w, usable_h)


def cell_rect(metrics, col, row, col_span=1, row_span=1):
    return (round(metrics.left + metrics.gap_x + col * (metrics.cell_w + metrics.gap_x)),
            round(metrics.top + metrics.gap_y + row * (metrics.cell_h + metrics.gap_y)),
            round(col_span * metrics.cell_w + (col_span - 1) * metrics.gap_x),
            round(row_span * metrics.cell_h + (row_span - 1) * metrics.gap_y))


def hit_test(metrics, x, y):
    """Map pixels to a cell using the leading edge of each cell's pitch interval."""
    col = math.floor((x - metrics.left - metrics.gap_x) / (metrics.cell_w + metrics.gap_x))
    row = math.floor((y - metrics.top - metrics.gap_y) / (metrics.cell_h + metrics.gap_y))
    return min(max(0, col), metrics.cols - 1), min(max(0, row), metrics.rows - 1)


def _validate_widgets(widgets):
    if not isinstance(widgets, dict):
        raise ValueError('Widget map must be an object')
    for key, widget in widgets.items():
        if not isinstance(key, str) or not key or not isinstance(widget, dict):
            raise ValueError('Invalid widget ID or record')
        if not isinstance(widget.get('type'), str) or not isinstance(widget.get('config'), dict):
            raise ValueError('Widget type and config are required')
        for field in ('col', 'row', 'colSpan', 'rowSpan'):
            value = widget.get(field)
            if type(value) is not int or value < (1 if field.endswith('Span') else 0):
                raise ValueError('Invalid widget coordinate or span')


def _validate_layout(layout):
    if (not isinstance(layout, dict) or type(layout.get('version')) is not int
            or layout['version'] != 1 or not isinstance(layout.get('monitors'), dict)):
        raise ValueError('Expected widget layout schema version 1')
    if 'aliases' in layout and (not isinstance(layout['aliases'], dict)
            or any(not isinstance(key, str) or not isinstance(value, str)
                   for key, value in layout['aliases'].items())):
        raise ValueError('Monitor aliases must map strings to strings')
    for key, widgets in layout['monitors'].items():
        if not isinstance(key, str) or not key:
            raise ValueError('Invalid monitor key')
        _validate_widgets(widgets)


def load_widgets_layout(path):
    """Return an empty v1 layout if absent; reject corrupt or unsupported data."""
    try:
        with open(path, encoding='utf-8') as stream:
            layout = json.load(stream)
    except FileNotFoundError:
        return {'version': 1, 'monitors': {}}
    _validate_layout(layout)
    return layout


def save_widgets_layout_atomic(path, layout):
    """Validate before replacing; a failed write leaves the old file intact."""
    _validate_layout(layout)
    payload = json.dumps(layout, indent=2, allow_nan=False) + '\n'
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode='w', encoding='utf-8', dir=path.parent,
                                         prefix='.' + path.name + '.', delete=False) as stream:
            temporary = stream.name
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if temporary is not None and os.path.exists(temporary):
            os.unlink(temporary)


def resolve_monitor_key(layout, monitor_key):
    if monitor_key in layout['monitors']:
        return monitor_key
    target = layout.get('aliases', {}).get(monitor_key)
    return target if isinstance(target, str) and target else monitor_key


def merge_monitor_aliases(layout, aliases):
    _validate_layout(layout)
    if not isinstance(aliases, dict):
        raise ValueError('Monitor aliases must be an object')
    result = deepcopy(layout)
    merged = result.setdefault('aliases', {})
    merged.update({key: value for key, value in aliases.items()
                   if isinstance(key, str) and key and isinstance(value, str) and value})
    return result


def extract_monitor_widgets(layout, monitor_key):
    _validate_layout(layout)
    return deepcopy(layout['monitors'].get(resolve_monitor_key(layout, monitor_key), {}))


def merge_monitor_widgets(layout, monitor_key, widgets):
    _validate_layout(layout)
    result = deepcopy(layout)
    result['monitors'][monitor_key] = deepcopy(widgets)
    _validate_layout(result)
    return result


def iter_grid_cells(cols, rows, direction='column'):
    if direction not in ('column', 'row'):
        raise ValueError('Unknown grid direction')
    if direction == 'row':
        for row in range(rows):
            for col in range(cols):
                yield col, row
    else:
        for col in range(cols):
            for row in range(rows):
                yield col, row


def find_nearest_free_cell(start_col, start_row, cols, rows, occupied, direction='column', fallback_last=False):
    """Use Manhattan distance, then grid order; full grids normally return None."""
    if cols <= 0 or rows <= 0:
        return None
    start = min(max(0, start_col), cols - 1), min(max(0, start_row), rows - 1)
    candidates = (cell for cell in iter_grid_cells(cols, rows, direction) if cell not in occupied)
    return min(candidates, key=lambda p: abs(p[0] - start[0]) + abs(p[1] - start[1]),
               default=start if fallback_last else None)


def _widget_cells(widget, position=None):
    col, row = position if position is not None else (widget['col'], widget['row'])
    return {(c, r) for c in range(col, col + widget['colSpan'])
            for r in range(row, row + widget['rowSpan'])}


def reserved_cells_for_widgets(effective_widgets):
    return set().union(*(_widget_cells(w) for w in effective_widgets.values()))


def widget_at_cell(effective_widgets, col, row):
    """Return the owning widget ID, or None for a free cell."""
    return next((key for key, w in effective_widgets.items() if (col, row) in _widget_cells(w)), None)


def _nearest_widget_position(widget, cols, rows, locked, icons=(), direction='column', preferred=None):
    candidates = []
    for index, pos in enumerate(iter_grid_cells(cols - widget['colSpan'] + 1,
                                               rows - widget['rowSpan'] + 1, direction)):
        cells = _widget_cells(widget, pos)
        if cells & locked:
            continue
        distance = abs(pos[0] - widget['col']) + abs(pos[1] - widget['row'])
        displaced = sum(cell in cells for cell in icons)
        score = (0 if pos == preferred else 1, distance, displaced, index)
        candidates.append((score, pos))
    return min(candidates)[1] if candidates else None


def effective_monitor_widgets(widgets, cols, rows):
    """Clamp, relocate overlaps, and omit unplaceable widgets without changing requests."""
    _validate_widgets(widgets)
    result = {}
    locked = set()
    for key, widget in widgets.items():
        effective = deepcopy(widget)
        effective['col'] = max(0, min(widget['col'], cols - widget['colSpan']))
        effective['row'] = max(0, min(widget['row'], rows - widget['rowSpan']))
        pos = _nearest_widget_position(effective, cols, rows, locked)
        if pos is not None:
            effective['col'], effective['row'] = pos
            result[key] = effective
            locked.update(_widget_cells(effective))
    return result


def compute_auto_grid_positions(keys, cols, rows, direction='column', reserved=None):
    """Omit overflow keys rather than overlap icons or reserved cells."""
    cells = (p for p in iter_grid_cells(cols, rows, direction) if p not in (reserved or ()))
    return dict(zip(keys, cells))


def compute_manual_grid_layout(virtual_keys, normal_keys, saved_map, cols, rows,
                               direction='column', reserved=None):
    """Keep saved requests; persist only new entries and actual special-dir chain pushes."""
    cells = [p for p in iter_grid_cells(cols, rows, direction) if p not in (reserved or ())]
    occupied = set(reserved or ())
    placements, owners, entries = {}, {}, {}
    for key in [k for k in normal_keys if k in saved_map] + [k for k in virtual_keys if k in saved_map]:
        pos = find_nearest_free_cell(saved_map[key]['col'], saved_map[key]['row'],
                                     cols, rows, occupied, direction)
        if pos is not None:
            placements[key] = pos
            owners[pos] = key
            occupied.add(pos)
    unsaved_virtuals = [key for key in virtual_keys if key not in saved_map]
    changed = set()
    for key in reversed(unsaved_virtuals):
        carry = key
        for cell in cells:
            previous = owners.get(cell)
            owners[cell] = carry
            placements[carry] = cell
            occupied.add(cell)
            changed.add(carry)
            carry = previous
            if carry is None:
                break
        if carry is not None:
            placements.pop(carry, None)
    cell_iter = (p for p in cells if p not in occupied)
    for key in normal_keys:
        # Saved overflow must stay omitted, rather than becoming a new saved request.
        if key in placements or key in saved_map:
            continue
        pos = next(cell_iter, None)
        if pos is None:
            break
        placements[key] = pos
        changed.add(key)
    for key in changed:
        if key in placements:
            col, row = placements[key]
            entries[key] = {'col': col, 'row': row}
    return placements, entries


def _in_bounds(cell, cols, rows):
    return (len(cell) == 2 and all(type(v) is int for v in cell)
            and 0 <= cell[0] < cols and 0 <= cell[1] < rows)


def _validate_move_state(widgets, icons, cols, rows):
    _validate_widgets(widgets)
    occupied = set()
    for widget in widgets.values():
        cells = _widget_cells(widget)
        if any(not _in_bounds(p, cols, rows) for p in cells) or cells & occupied:
            return False
        occupied.update(cells)
    for cell in icons.values():
        if not _in_bounds(cell, cols, rows) or cell in occupied:
            return False
        occupied.add(cell)
    return True


def _relocate_widgets(widgets, colliding, locked, icons, cols, rows, direction, drag=None):
    """Unaffected widgets remain locked; colliders vacate their old rectangles together."""
    for key, widget in widgets.items():
        if key not in colliding:
            locked.update(_widget_cells(widget))
    for key in colliding:
        widget = widgets[key]
        preferred = None if drag is None else (widget['col'] + drag[0], widget['row'] + drag[1])
        pos = _nearest_widget_position(widget, cols, rows, locked, icons.values(), direction, preferred)
        if pos is None:
            return False
        widget['col'], widget['row'] = pos
        locked.update(_widget_cells(widget))
    return True


def _relocate_icons(widgets, icons, locked_icons, cols, rows, direction):
    occupied = reserved_cells_for_widgets(widgets)
    occupied.update(icons[key] for key in locked_icons)
    displaced = []
    for key, cell in icons.items():
        if key in locked_icons:
            continue
        if cell in occupied:
            displaced.append(key)
        else:
            occupied.add(cell)
    for key in displaced:
        pos = find_nearest_free_cell(*icons[key], cols, rows, occupied, direction)
        if pos is None:
            return False
        icons[key] = pos
        occupied.add(pos)
    return True


def solve_move_widget(widgets, icons, widget_id, target_col, target_row, cols, rows, direction='column'):
    if widget_id not in widgets:
        return False, widgets, icons, 'invalid'
    if not _validate_move_state(widgets, icons, cols, rows):
        return False, widgets, icons, 'invalid'
    if not _in_bounds((target_col, target_row), cols, rows):
        return False, widgets, icons, 'bounds'
    moved = deepcopy(widgets[widget_id])
    moved['col'], moved['row'] = target_col, target_row
    if any(not _in_bounds(p, cols, rows) for p in _widget_cells(moved)):
        return False, widgets, icons, 'bounds'
    new_widgets, new_icons = deepcopy(widgets), dict(icons)
    new_widgets[widget_id] = moved
    target = _widget_cells(moved)
    colliding = [key for key, w in widgets.items() if key != widget_id and _widget_cells(w) & target]
    if (not _relocate_widgets(new_widgets, colliding, set(target), new_icons, cols, rows, direction)
            or not _relocate_icons(new_widgets, new_icons, set(), cols, rows, direction)):
        return False, widgets, icons, 'no_space'
    return True, new_widgets, new_icons, 'ok'


def solve_move_icons(widgets, icons, moves, cols, rows, direction='column', allow_push_widgets=True):
    targets = set(moves.values())
    if not allow_push_widgets and targets & reserved_cells_for_widgets(widgets):
        return False, widgets, icons, 'reserved'
    if any(not _in_bounds(p, cols, rows) for p in targets):
        return False, widgets, icons, 'bounds'
    if (len(targets) != len(moves) or any(key not in icons for key in moves)
            or not _validate_move_state(widgets, icons, cols, rows)):
        return False, widgets, icons, 'invalid'
    new_widgets, new_icons = deepcopy(widgets), dict(icons)
    new_icons.update(moves)
    colliding = [key for key, w in widgets.items() if _widget_cells(w) & targets]
    deltas = {(pos[0] - icons[key][0], pos[1] - icons[key][1]) for key, pos in moves.items()}
    drag = None
    if len(deltas) == 1:
        dx, dy = next(iter(deltas))
        if (dx == 0) != (dy == 0):
            drag = ((dx > 0) - (dx < 0), (dy > 0) - (dy < 0))
    if (not _relocate_widgets(new_widgets, colliding, set(targets), new_icons, cols, rows, direction, drag)
            or not _relocate_icons(new_widgets, new_icons, set(moves), cols, rows, direction)):
        return False, widgets, icons, 'no_space'
    return True, new_widgets, new_icons, 'ok'


def validate_widget_addition(monitor_widgets, widget_type):
    if widget_type not in WIDGET_CATALOG:
        return False, 'unknown_type'
    count = sum(w['type'] == widget_type for w in monitor_widgets.values())
    if count >= WIDGET_CATALOG[widget_type]['maxInstances']:
        return False, 'max_instances'
    return True, 'ok'


def next_widget_id(monitor_widgets, widget_type):
    index = 1
    while f'{widget_type}-{index}' in monitor_widgets:
        index += 1
    return f'{widget_type}-{index}'


def clamp_widget_origin(metrics, col, row, col_span=1, row_span=1):
    return (max(0, min(col, metrics.cols - col_span)),
            max(0, min(row, metrics.rows - row_span)))


def prepare_widget_addition(requested, request):
    """Normalize catalog defaults without restricting legacy custom widget types."""
    request = deepcopy(request)
    if request.get('op') == 'duplicate_widget':
        source = requested.get(request.get('id'))
        if source is None:
            raise ValueError('not_found')
        if source['type'] != 'sticky_note':
            raise ValueError('unsupported_type')
        request = dict(op='add_widget', type='sticky_note', config=deepcopy(source['config']),
                       _near=(source['col'], source['row']))
    widget_type = request['type']
    if not isinstance(widget_type, str) or not widget_type:
        raise ValueError('invalid')
    wid = request.get('id') or next_widget_id(requested, widget_type)
    if not isinstance(wid, str):
        raise ValueError('invalid')
    if wid in requested:
        raise ValueError('already_exists')
    catalog = WIDGET_CATALOG.get(widget_type, {})
    if catalog and request.get('enforceLimit') is not False:
        ok, reason = validate_widget_addition(requested, widget_type)
        if not ok:
            raise ValueError(reason)
    record = dict(type=widget_type, config=deepcopy(request.get('config', catalog.get('defaultConfig', {}))))
    for field in ('col', 'row', 'colSpan', 'rowSpan'):
        record[field] = request.get(field, catalog.get(field, 0 if field in ('col', 'row') else None))
    _validate_widgets({wid: record})
    if ('col' in request) != ('row' in request):
        raise ValueError('invalid')
    return wid, record, request


def solve_add_widget(widgets, icons, widget_id, record, cols, rows, direction='column'):
    """Lock a new widget's target and relocate colliding widgets and icons atomically."""
    try:
        _validate_widgets({widget_id: record})
        if widget_id in widgets or not _validate_move_state(widgets, icons, cols, rows):
            return False, widgets, icons, 'invalid'
    except (ValueError, TypeError):
        return False, widgets, icons, 'invalid'
    target = _widget_cells(record)
    if any(not _in_bounds(cell, cols, rows) for cell in target):
        return False, widgets, icons, 'bounds'
    new_widgets, new_icons = deepcopy(widgets), dict(icons)
    new_widgets[widget_id] = deepcopy(record)
    colliding = [key for key, widget in widgets.items() if _widget_cells(widget) & target]
    if (not _relocate_widgets(new_widgets, colliding, set(target), new_icons, cols, rows, direction)
            or not _relocate_icons(new_widgets, new_icons, set(), cols, rows, direction)):
        return False, widgets, icons, 'no_space'
    return True, new_widgets, new_icons, 'ok'


def place_widget_addition(requested, effective, icons, request, cols, rows, direction='column'):
    """Normalize requests; auto-placement prefers blocks that leave icons untouched."""
    source_id = request.get('id') if request.get('op') == 'duplicate_widget' else None
    wid, record, request = prepare_widget_addition(requested, request)
    if 'col' in request:
        return wid, solve_add_widget(effective, icons, wid, record, cols, rows, direction)
    if source_id in effective:
        request['_near'] = (effective[source_id]['col'], effective[source_id]['row'])
    near = request.get('_near', (0, 0))
    locked = reserved_cells_for_widgets(effective)
    positions = [pos for pos in iter_grid_cells(cols - record['colSpan'] + 1,
                                               rows - record['rowSpan'] + 1, direction)
                 if not _widget_cells(record, pos) & locked]
    icon_cells = set(icons.values())
    positions.sort(key=lambda pos: (
        bool(_widget_cells(record, pos) & icon_cells),
        abs(pos[0] - near[0]) + abs(pos[1] - near[1])))
    for col, row in positions:
        candidate = dict(record, col=col, row=row)
        result = solve_add_widget(effective, icons, wid, candidate, cols, rows, direction)
        if result[0]:
            return wid, result
    reason = 'bounds' if record['colSpan'] > cols or record['rowSpan'] > rows else 'no_space'
    return wid, (False, effective, icons, reason)


def update_widget_config(requested, wid, config):
    if wid not in requested:
        raise ValueError('not_found')
    if not isinstance(config, dict):
        raise ValueError('invalid')
    updated = deepcopy(requested)
    updated[wid]['config'].update(deepcopy(config))
    return updated
