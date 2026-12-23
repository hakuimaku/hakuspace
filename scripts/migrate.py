#!/usr/bin/env python3
"""Plan and migrate HakuSpace release artifacts without executing user shell code."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile

# Use current backend validation without producing source-tree bytecode.
sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'src/core/shared'))
from general_menu_ctl import open_parent, parse, read as read_menu_file, validate
import setting_ctl

HOME = Path.home().absolute()
STATE_ROOT = Path(os.environ.get('XDG_STATE_HOME') or HOME / '.local/state')
STATE = STATE_ROOT / 'hakuspace/migrations'
MENU = HOME / 'hakucfg/config/hakumenu-general.json'
MANIFEST = json.loads((ROOT / 'scripts/migrations/v26.10-1.json').read_text())
RETIRED_WIDGET = json.loads((ROOT / 'scripts/migrations/v27.01.json').read_text())
RETIRED_WIDGET_PATH = HOME / RETIRED_WIDGET['destination']
CURRENT_TARGET = 'v27.01'
WIDGET_CLEANUP_STEP = 'v27.01-widget-cleanup'
TARGETS = ('v26.11', 'v26.12', 'v26.12-1', CURRENT_TARGET)
STEP_IDS_BY_TARGET = {
    'v26.11': {'v26.11-cleanup', 'v26.11-menu'},
    'v26.12': {'v26.11-cleanup', 'v26.11-menu', 'v26.12-advisory'},
    'v26.12-1': {'v26.11-cleanup', 'v26.11-menu', 'v26.12-advisory', 'v26.12-1-recorder'},
}
STEP_IDS_BY_TARGET[CURRENT_TARGET] = STEP_IDS_BY_TARGET['v26.12-1'] | {WIDGET_CLEANUP_STEP}
RETIRED_WAYBAR_MODES = (
    'coredge', 'island', 'left', 'legacy', 'minimal',
    'module', 'neon', 'tokyo', 'top', 'taskbar',
)


def receipt_path(target):
    """Return the migration receipt path for the selected target version."""
    return STATE / f'{target}.json'


# Reject redirected ancestors before writing or deleting destination artifacts.
def safe_path(path):
    if not path.is_absolute() or '..' in path.parts:
        raise ValueError(f'unsafe path preserved: {path}')
    path.relative_to(HOME)
    for parent in [path, *path.parents]:
        if parent == HOME:
            break
        if parent.is_symlink():
            raise ValueError(f'redirected path preserved: {parent}')
    return path


# Open state independently of HOME while retaining no-follow traversal and private ownership.
def state_directory(create):
    if not STATE_ROOT.is_absolute() or '..' in STATE_ROOT.parts:
        raise ValueError(f'XDG_STATE_HOME must be an absolute path without ..: {STATE_ROOT}')
    descriptor = None
    try:
        descriptor = open_parent(STATE_ROOT / '.migration-root', create)
        for name in (None, 'hakuspace', 'migrations'):
            if name is not None:
                if create:
                    try:
                        os.mkdir(name, mode=0o700, dir_fd=descriptor)
                    except FileExistsError:
                        pass
                child = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=descriptor)
                os.close(descriptor)
                descriptor = child
            metadata = os.fstat(descriptor)
            if metadata.st_uid != os.getuid() or metadata.st_mode & 0o022:
                raise ValueError(f'unsafe state directory ownership/permissions: {STATE}')
            if create and metadata.st_mode & 0o300 != 0o300:
                raise ValueError(f'state directory is not writable/searchable: {STATE}')
        return descriptor
    except FileNotFoundError:
        if descriptor is not None:
            os.close(descriptor)
        if create:
            raise
        return None
    except BaseException:
        if descriptor is not None:
            os.close(descriptor)
        raise


# Hash only bounded regular file content at migration boundaries.
def digest(path):
    if not path.is_file() or path.stat().st_size > 1024 * 1024:
        raise ValueError(f'unsupported file preserved: {path}')
    return hashlib.sha256(path.read_bytes()).hexdigest()


# Publish receipts and converted JSON with atomic replacement.
def atomic_json(path, value, parent_fd=None, expected=...):
    own_parent = parent_fd is None
    if own_parent:
        safe_path(path)
        parent_fd = open_parent(path, True)
    name = None
    try:
        fcntl.flock(parent_fd, fcntl.LOCK_EX)
        fd, temporary = tempfile.mkstemp(prefix='.migration-', dir=f'/proc/self/fd/{parent_fd}')
        name = Path(temporary).name
        with os.fdopen(fd, 'w') as stream:
            json.dump(value, stream, indent=2, ensure_ascii=False)
            stream.write('\n')
            stream.flush()
            os.fsync(stream.fileno())
        if expected is not ...:
            try:
                current, _ = read_menu_file(parent_fd, path.name)
            except FileNotFoundError:
                current = None
            if current != expected:
                raise ValueError(f'destination changed during migration; preserved: {path}')
        os.replace(name, path.name, src_dir_fd=parent_fd, dst_dir_fd=parent_fd)
        os.fsync(parent_fd)
    finally:
        if name is not None:
            try:
                os.unlink(name, dir_fd=parent_fd)
            except FileNotFoundError:
                pass
        if own_parent:
            os.close(parent_fd)


# Persist backup entries and newly created ancestor directories before destructive cleanup.
def sync_backup_directories(directory):
    for path in (directory, *directory.parents):
        descriptor = open_parent(path / '.backup-sync', False)
        try:
            os.fsync(descriptor)
        finally:
            os.close(descriptor)
        if path == HOME:
            break


# Retain exact originals in the shared run backup without overwriting prior backups.
def backup(path):
    target = Path(os.environ['BACKUP_DIR']) / path.relative_to(HOME)
    safe_path(target.parent)
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists() or target.is_symlink():
        if path.is_symlink() and target.is_symlink() and os.readlink(path) == os.readlink(target):
            sync_backup_directories(target.parent)
            return
        if not path.is_symlink() and not target.is_symlink() and digest(path) == digest(target):
            with target.open('rb') as stream:
                os.fsync(stream.fileno())
            sync_backup_directories(target.parent)
            return
        raise ValueError(f'backup collision: {target}')
    if path.is_symlink():
        target.symlink_to(os.readlink(path))
    else:
        fd, temporary = tempfile.mkstemp(prefix='.migration-backup-', dir=target.parent)
        os.close(fd)
        try:
            shutil.copy2(path, temporary)
            with open(temporary, 'rb') as stream:
                os.fsync(stream.fileno())
            # Publish only a complete backup and never replace an existing one.
            os.link(temporary, target)
        finally:
            os.unlink(temporary)
    sync_backup_directories(target.parent)
    print(f'BACKUP: {path} -> {target}')


# Support the original heredoc/case/spawn grammar; reject all other shell constructs.
def convert_menu(raw):
    source = '\n'.join(line for line in raw.splitlines() if not line.lstrip().startswith('#')).strip()
    match = re.fullmatch(r'''spawn\(\) \{ \( "\$@" & \) >/dev/null 2>&1; \}
\s*if \[\[ \$# -eq 0 \]\]; then\s*cat <<'EOF'\n(.*?)\nEOF
\s*exit 0\s*fi\s*chosen="\$\*"\s*case "\$chosen" in\n(.*?)\nesac\s*exit 0''', source, re.S)
    if not match:
        raise ValueError('manual migration required: unsupported legacy menu structure')
    labels = [line.strip() for line in match[1].splitlines() if line.strip()]
    actions = {}
    for line in match[2].splitlines():
        action = re.fullmatch(r'\s*\*"([^"$`]+)"\*\) spawn (.+?)\s*;;\s*', line)
        if not action or action[1] in actions:
            raise ValueError('manual migration required: unsupported or duplicate menu action')
        if re.search(r"'[^']*\$[^']*'", action[2]):
            raise ValueError('manual migration required: literal variable syntax')
        command = re.sub(r'\$(?:\{HOME\}|HOME(?=/|["\s]|$))', '~', action[2])
        if any(char in command for char in '$`;&|<>()\n\\'):
            raise ValueError('manual migration required: shell expansion or control syntax')
        actions[action[1]] = shlex.split(command)
    if any(left != right and left in right for left in actions for right in actions):
        raise ValueError('manual migration required: overlapping legacy case patterns')
    rows = []
    for index, line in enumerate(labels):
        matched = [label for label in actions if line == label or line.endswith('  ' + label)]
        if len(matched) != 1:
            raise ValueError('manual migration required: ambiguous menu label')
        label = matched[0]
        icon = line[:-len(label)].strip()
        argv = actions.pop(label)
        # Only the original icon, label and launcher command identify the system action.
        identity = 'app-menu' if line == '  App Menu' and argv == ['rofi', '-show', 'drun'] else (
            'legacy-' + hashlib.sha256(f'{index}:{line}'.encode()).hexdigest()[:20])
        rows.append({'id': identity, 'label': label, 'icon': icon, 'argv': argv})
    if actions:
        raise ValueError('manual migration required: actions absent from displayed menu')
    return validate({'schemaVersion': 1, 'items': rows})


# Inspect the explicit manifest and exact repo-owned bytecode links without mutating HOME.
def cleanup_plan(target):
    result = []
    for entry in MANIFEST['files']:
        path = HOME / entry['destination']
        if not path.exists() and not path.is_symlink():
            continue
        try:
            safe_path(path.parent)
            if path.is_symlink():
                owned = os.path.abspath(path.parent / os.readlink(path)) == str(ROOT / entry['source'])
            else:
                safe_path(path)
                owned = digest(path) == entry['sha256']
            # Current facade names are replaced by deploy, never deleted from the new catalog.
            current = list((ROOT / 'src/core').rglob(path.name)) if entry['source'].startswith('src/core/') else []
            action = 'replace-on-deploy' if owned and current else 'remove' if owned else 'preserve'
            result.append((path, action, 'legacy manifest target/checksum' if owned else 'ownership unproven'))
        except (OSError, ValueError) as error:
            result.append((path, 'preserve', str(error)))
    if target == CURRENT_TARGET:
        widget = retired_widget_action()
        if widget is not None:
            result.append((RETIRED_WIDGET_PATH, *widget))
    binary = HOME / '.local/bin'
    try:
        safe_path(binary)
    except ValueError as error:
        return result + [(binary, 'preserve', str(error))]
    if binary.is_dir():
        for path in sorted(binary.iterdir()):
            if path.suffix not in ('.pyc', '.pyo') or not path.is_symlink():
                continue
            target = Path(os.path.abspath(path.parent / os.readlink(path)))
            if (target.is_relative_to(ROOT / 'src/core') and target.parent.name == '__pycache__'
                    and target.suffix in ('.pyc', '.pyo') and path.name == target.name):
                result.append((path, 'remove', 'exact repo bytecode symlink target'))
    return result


def retired_widget_action():
    path = RETIRED_WIDGET_PATH
    try:
        safe_path(path.parent)
        metadata = path.lstat()
        owned = False
        if metadata.st_uid == os.getuid():
            if stat.S_ISLNK(metadata.st_mode):
                owned = os.path.abspath(path.parent / os.readlink(path)) == str(ROOT / RETIRED_WIDGET['source'])
            elif stat.S_ISREG(metadata.st_mode):
                owned = digest(path) in RETIRED_WIDGET['sha256']
        if owned:
            return 'remove', 'retired HakuSpace widget target/checksum'
        return 'preserve', 'custom or unverified haku.sh retained'
    except FileNotFoundError:
        return None
    except (OSError, ValueError) as error:
        return 'preserve', str(error)


def retire_widget():
    path = RETIRED_WIDGET_PATH
    try:
        parent_fd = open_parent(path, False)
    except FileNotFoundError:
        return False
    try:
        fcntl.flock(parent_fd, fcntl.LOCK_EX)
        try:
            original = os.stat(path.name, dir_fd=parent_fd, follow_symlinks=False)
        except FileNotFoundError:
            return False
        if (action := retired_widget_action()) is None or action[0] != 'remove':
            return False
        backup(path)
        current = os.stat(path.name, dir_fd=parent_fd, follow_symlinks=False)
        if not os.path.samestat(original, current) or original.st_ctime_ns != current.st_ctime_ns:
            raise ValueError(f'destination changed during migration; preserved: {path}')
        os.unlink(path.name, dir_fd=parent_fd)
        os.fsync(parent_fd)
        print(f'LEGACY CLEANUP: removed: {path}')
        return True
    finally:
        os.close(parent_fd)


def expected_setting_version():
    """Read SETTING_VERSION from the shipped hakucfg template without executing it."""
    template = ROOT / 'src/home/hakucfg/setting.sh'
    if not template.is_file():
        return '26.12-1'
    match = re.search(r'^SETTING_VERSION=["\']?([^"\'\s#]+)', template.read_text(encoding='utf-8'), re.M)
    return match.group(1) if match else '26.12-1'


def collect_v26_12_warnings(suppress_version_mismatch=False):
    """Inspect retired v26.12 user overrides and stale Classic leftovers read-only."""
    warnings = []
    setting_path = HOME / 'hakucfg/setting.sh'
    if setting_path.exists() or setting_path.is_symlink():
        try:
            safe_path(setting_path)
            parent_fd = open_parent(setting_path, False)
            try:
                raw, _ = read_menu_file(parent_fd, setting_path.name)
            finally:
                os.close(parent_fd)
            text = raw.decode('utf-8')
            expected_ver = expected_setting_version()
            ver_match = re.search(r'^SETTING_VERSION=["\']?([^"\'\s#]+)', text, re.M)
            installed_ver = ver_match.group(1) if ver_match else 'unknown'
            if installed_ver != expected_ver and not suppress_version_mismatch:
                warnings.append(
                    f'~/hakucfg/setting.sh version is {installed_ver} (expected {expected_ver}); '
                    'back up and run scripts/hakucfg.sh sync to update.'
                )
            if re.search(r'^\s*(?:export\s+)?WAYBAR_MODE_USER\b', text, re.M):
                warnings.append(
                    'WAYBAR_MODE_USER in ~/hakucfg/setting.sh is retired in v26.12 '
                    '(Classic uses a single Waybar layout); back up and remove it.'
                )
        except (OSError, ValueError, UnicodeError) as error:
            warnings.append(f'could not inspect ~/hakucfg/setting.sh ({error}); review and back up manually.')

    rofi_custom = HOME / 'hakucfg/config/rofi'
    if rofi_custom.exists() or rofi_custom.is_symlink():
        warnings.append(
            '~/hakucfg/config/rofi is retired in v26.12 (Classic uses a single Rofi layout); '
            'back up and remove unused overrides.'
        )

    waybar_dir = HOME / '.config/waybar'
    for mode in RETIRED_WAYBAR_MODES:
        leftover = waybar_dir / mode
        if leftover.exists() or leftover.is_symlink():
            warnings.append(
                f'retired Waybar mode directory retained at ~/.config/waybar/{mode}; '
                'back up and remove if unused.'
            )

    hyprlock_tiny = HOME / '.config/hypr/hyprlock_tiny.conf'
    if hyprlock_tiny.exists() or hyprlock_tiny.is_symlink():
        warnings.append(
            'retired ~/.config/hypr/hyprlock_tiny.conf retained; back up and remove if unused.'
        )
    return warnings


# Read operational history as inert JSON and never infer installed versions from Git HEAD.
def read_receipt_file(path, parent_fd, expected_target, step_ids):
    raw, metadata = read_menu_file(parent_fd, path.name)
    if metadata.st_mode & 0o022:
        raise ValueError('migration receipt is writable by other users')
    document = parse(raw.decode('utf-8'))
    if (not isinstance(document, dict) or document.get('target_version') != expected_target
            or document.get('status') not in ('pending', 'applied', 'failed', 'skipped')
            or not isinstance(document.get('steps'), dict)
            or set(document['steps']) - step_ids
            or any(not isinstance(step, dict) or step.get('status') not in ('pending', 'applied', 'failed', 'skipped')
                   for step in document['steps'].values())):
        raise ValueError('invalid migration receipt')
    return document


def read_receipt(source, parent_fd, target):
    receipt_file = receipt_path(target)
    step_ids = STEP_IDS_BY_TARGET[target]
    try:
        if parent_fd is None:
            raise FileNotFoundError
        return read_receipt_file(receipt_file, parent_fd, target, step_ids), True
    except FileNotFoundError:
        pass
    except (OSError, ValueError, UnicodeError) as error:
        raise ValueError(f'{receipt_file}: {error}') from error

    inferred_source = source
    steps = {}
    # Upgrading carries verified prior history into the next receipt while still checking live artifacts.
    if parent_fd is not None:
        prior_targets = reversed(TARGETS[:TARGETS.index(target)])
        for prior_target in prior_targets:
            prior_path = receipt_path(prior_target)
            try:
                prior = read_receipt_file(prior_path, parent_fd, prior_target, STEP_IDS_BY_TARGET[prior_target])
                if prior.get('status') == 'applied':
                    inferred_source = inferred_source or prior_target
                    for key in STEP_IDS_BY_TARGET[prior_target]:
                        if key in prior['steps']:
                            steps[key] = prior['steps'][key]
                    break
            except (FileNotFoundError, OSError, ValueError, UnicodeError):
                pass

    return {'source_version': inferred_source or 'legacy-unknown', 'target_version': target,
            'status': 'pending', 'steps': steps}, False


# Use the backend's bounded parser and no-follow file reader for migration inputs.
def read_menu(path):
    safe_path(path)
    parent_fd = open_parent(path, False)
    try:
        fcntl.flock(parent_fd, fcntl.LOCK_SH)
        raw, _ = read_menu_file(parent_fd, path.name)
        return parse(raw.decode('utf-8')), raw
    finally:
        os.close(parent_fd)


# History never substitutes for the validity of the user's current destination.
def menu_destination(receipt):
    result = {'path': str(MENU)}
    try:
        document, _ = read_menu(MENU)
    except FileNotFoundError:
        legacy = HOME / 'hakucfg/general-menu.sh'
        required = receipt['steps'].get('v26.11-menu', {}).get('status') == 'applied' or legacy.exists() or legacy.is_symlink()
        return {**result, 'status': 'missing' if required else 'not-required'}
    except json.JSONDecodeError as error:
        return {**result, 'status': 'malformed', 'reason': str(error)}
    except (OSError, ValueError, UnicodeError) as error:
        return {**result, 'status': 'invalid', 'reason': str(error)}
    try:
        validate(document)
    except ValueError as error:
        return {**result, 'status': 'schema-invalid', 'reason': str(error)}
    return {**result, 'status': 'valid'}


# Convert legacy actions once; completed receipts leave later user data untouched.
def migrate_menu(apply, receipt):
    previous = receipt['steps'].get('v26.11-menu', {})
    if previous.get('status') == 'applied':
        return previous
    legacy = HOME / 'hakucfg/general-menu.sh'
    if not legacy.exists() and not legacy.is_symlink():
        return {'status': 'skipped', 'reason': 'no legacy menu'}
    affected = legacy
    try:
        safe_path(legacy)
        fingerprint = digest(legacy)
        document = convert_menu(legacy.read_text())
        destination = safe_path(MENU)
        affected = destination
        original = None
        if destination.exists():
            existing, original = read_menu(destination)
            existing = validate(existing)
            default = validate(parse((ROOT / 'src/home/hakucfg/config/hakumenu-general.json').read_text()))
            if existing != default and existing != document:
                raise ValueError('manual migration required: existing custom JSON preserved')
        if apply:
            backup(legacy)
            # A published conversion may outlive an interrupted receipt write.
            if original is None or existing != document:
                if destination.exists():
                    backup(destination)
                atomic_json(destination, document, expected=original)
            return {'status': 'applied', 'source_sha256': fingerprint, 'output_sha256': digest(destination)}
        return {'status': 'pending', 'reason': f'convert {len(document["items"])} actions; retain legacy source'}
    except (OSError, ValueError, UnicodeError) as error:
        return {'status': 'failed', 'reason': f'manual migration required: {affected}: {error}'}


def rewrite_rec_opts_for_gsr(rec_opts, was_wl):
    """Convert wl-screenrec --max-fps flags in REC_OPTS to gpu-screen-recorder -f."""
    warnings = []
    try:
        tokens = shlex.split(rec_opts)
    except ValueError:
        if was_wl:
            warnings.append(
                'could not parse custom REC_OPTS in ~/hakucfg/setting.sh; '
                'review it for gpu-screen-recorder compatibility.'
            )
        return None, warnings

    rewritten = []
    converted_fps = False
    other_tokens = False
    index = 0
    while index < len(tokens):
        token = tokens[index]
        if token == '--max-fps' and index + 1 < len(tokens) and re.fullmatch(r'[1-9][0-9]*', tokens[index + 1]):
            rewritten.extend(['-f', tokens[index + 1]])
            converted_fps = True
            index += 2
            continue
        if token.startswith('--max-fps='):
            fps = token.split('=', 1)[1]
            if re.fullmatch(r'[1-9][0-9]*', fps):
                rewritten.extend(['-f', fps])
                converted_fps = True
                index += 1
                continue
        rewritten.append(token)
        other_tokens = True
        index += 1

    if converted_fps and other_tokens and was_wl:
        warnings.append(
            'migrated --max-fps to -f in ~/hakucfg/setting.sh REC_OPTS; '
            'review remaining custom options for gpu-screen-recorder compatibility.'
        )
    elif not converted_fps and other_tokens and was_wl:
        warnings.append(
            'custom REC_OPTS in ~/hakucfg/setting.sh was preserved; '
            'verify its flags work with gpu-screen-recorder.'
        )

    if not converted_fps:
        return None, warnings
    new_value = ' '.join(rewritten) if all(re.fullmatch(r'[A-Za-z0-9_./:+-]+', t) for t in rewritten) else shlex.join(rewritten)
    return (new_value if new_value != rec_opts else None), warnings


# Migrate wl-screenrec defaults in ~/hakucfg/setting.sh without executing shell code.
def migrate_recorder_settings(apply, receipt):
    previous = receipt['steps'].get('v26.12-1-recorder', {})
    setting_path = HOME / 'hakucfg/setting.sh'
    if not setting_path.exists() and not setting_path.is_symlink():
        return {'status': 'skipped', 'reason': 'no ~/hakucfg/setting.sh'}, []
    try:
        safe_path(setting_path)
        parent_fd = open_parent(setting_path, False)
        try:
            raw, metadata = read_menu_file(parent_fd, setting_path.name)
        finally:
            os.close(parent_fd)
        text = raw.decode('utf-8')
        lines, values, positions, unsupported, missing, duplicates, version = setting_ctl.inspect(text)
    except (OSError, ValueError, UnicodeError) as error:
        return {'status': 'failed', 'reason': f'manual migration required: {setting_path}: {error}'}, []

    if 'REC_COMMAND' in duplicates or 'REC_OPTS' in duplicates:
        return {'status': 'failed', 'reason': f'manual migration required: duplicate recorder setting in {setting_path}'}, []

    changes = {}
    warnings = []
    rec_cmd = values.get('REC_COMMAND')
    was_wl = rec_cmd in ('wl-screenrec', '$HOME/.cargo/bin/wl-screenrec', '${HOME}/.cargo/bin/wl-screenrec')
    if was_wl:
        changes['REC_COMMAND'] = 'gpu-screen-recorder'

    if 'REC_OPTS' in values:
        new_opts, opt_warnings = rewrite_rec_opts_for_gsr(values['REC_OPTS'], was_wl)
        warnings.extend(opt_warnings)
        if new_opts is not None:
            changes['REC_OPTS'] = new_opts
    elif 'REC_OPTS' in unsupported and was_wl:
        warnings.append(
            'custom REC_OPTS shell expression in ~/hakucfg/setting.sh was preserved; '
            'verify its flags work with gpu-screen-recorder.'
        )

    expected_ver = expected_setting_version()
    bump_ver = (
        'SETTING_VERSION' in positions
        and version == '26.12'
        and version != expected_ver
        and not missing
        and not unsupported
        and not duplicates
    )

    if not changes and not bump_ver:
        if previous.get('status') == 'applied':
            return previous, warnings
        return {'status': 'skipped', 'reason': 'no wl-screenrec settings to migrate'}, warnings

    updated_keys = sorted(list(changes.keys()) + (['SETTING_VERSION'] if bump_ver else []))
    if not apply:
        return {'status': 'pending', 'reason': f'update {", ".join(updated_keys)}'}, warnings

    try:
        backup(setting_path)
        for key, value in changes.items():
            match = setting_ctl.ASSIGNMENT.match(lines[positions[key]])
            original, comment = setting_ctl.split_comment(match.group(3))
            lines[positions[key]] = match.group(1) + key + '=' + setting_ctl.serialize(key, value, original) + comment + match.group(4)
        if bump_ver:
            match = setting_ctl.ASSIGNMENT.match(lines[positions['SETTING_VERSION']])
            _, comment = setting_ctl.split_comment(match.group(3))
            lines[positions['SETTING_VERSION']] = match.group(1) + 'SETTING_VERSION=' + setting_ctl.quote(expected_ver) + comment + match.group(4)
        updated_text = ''.join(lines)

        parent_fd = open_parent(setting_path, False)
        temp_name = None
        try:
            fcntl.flock(parent_fd, fcntl.LOCK_EX)
            current, _ = read_menu_file(parent_fd, setting_path.name)
            if current != raw:
                raise ValueError('destination changed during migration; preserved')
            fd, temporary = tempfile.mkstemp(prefix='.migration-setting-', dir=f'/proc/self/fd/{parent_fd}')
            temp_name = Path(temporary).name
            with os.fdopen(fd, 'w', encoding='utf-8') as stream:
                stream.write(updated_text)
                stream.flush()
                os.fchmod(stream.fileno(), stat.S_IMODE(metadata.st_mode))
                os.fsync(stream.fileno())
            checked = subprocess.run(['bash', '-n'], input=updated_text, capture_output=True, text=True)
            if checked.returncode:
                raise ValueError(checked.stderr.strip() or 'bash syntax check failed')
            os.replace(temp_name, setting_path.name, src_dir_fd=parent_fd, dst_dir_fd=parent_fd)
            temp_name = None
            os.fsync(parent_fd)
        finally:
            if temp_name is not None:
                try:
                    os.unlink(temp_name, dir_fd=parent_fd)
                except FileNotFoundError:
                    pass
            os.close(parent_fd)
        return {'status': 'applied', 'updated': updated_keys}, warnings
    except (OSError, ValueError, UnicodeError) as error:
        return {'status': 'failed', 'reason': f'manual migration required: {setting_path}: {error}'}, warnings


# Separate destination changes from completion, which belongs to the final update gate.
def run(args, state_fd):
    target = args.target
    step_ids = STEP_IDS_BY_TARGET[target]
    receipt_file = receipt_path(target)
    receipt, recorded = read_receipt(args.source, state_fd, target)
    has_recorder = 'v26.12-1-recorder' in step_ids
    has_advisory = 'v26.12-advisory' in step_ids
    changes = cleanup_plan(target)
    menu = migrate_menu(False, receipt)
    recorder, rec_warnings = migrate_recorder_settings(False, receipt) if has_recorder else ({'status': 'skipped'}, [])
    suppress_ver_warn = (
        recorder.get('status') == 'pending'
        and 'SETTING_VERSION' in recorder.get('reason', '')
    )
    warnings = (collect_v26_12_warnings(suppress_ver_warn) + rec_warnings) if has_advisory else []
    destination = menu_destination(receipt)
    invalid_destination = destination['status'] not in ('valid', 'missing', 'not-required') or (
        receipt['steps'].get('v26.11-menu', {}).get('status') == 'applied' and destination['status'] != 'valid')
    eligible = (set(receipt['steps']) == step_ids
                and all(step['status'] in ('applied', 'skipped') for step in receipt['steps'].values())
                and not any(action in ('remove', 'replace-on-deploy') for _, action, _ in changes)
                and menu['status'] in ('applied', 'skipped')
                and recorder['status'] in ('applied', 'skipped')
                and destination['status'] in ('valid', 'not-required'))
    if args.status:
        payload = {**receipt, 'receipt_present': recorded, 'menu_destination': destination,
                   'completion_eligible': eligible}
        if has_advisory:
            payload['advisory_warnings'] = warnings
        if has_recorder:
            payload['recorder_migration'] = recorder
        print(json.dumps(payload, indent=2))
        return 0
    for path, action, evidence in changes:
        if action == 'preserve' and evidence == 'ownership unproven':
            continue
        print(f'LEGACY CLEANUP: {action}: {path} ({evidence})')
    if args.audit:
        if (destination['status'] not in ('valid', 'not-required') or menu['status'] == 'failed'
                or recorder['status'] in ('failed', 'pending')
                or any(action in ('remove', 'replace-on-deploy') for _, action, _ in changes)):
            print(f'MIGRATION AUDIT: incomplete; receipt={receipt["status"]}; '
                  f'destination={destination}; menu={menu}', file=sys.stderr)
            return 1
        if not recorded:
            if destination['status'] == 'not-required':
                print('MIGRATION AUDIT: not-required; no receipt, legacy menu or destination')
                return 0
            print('MIGRATION AUDIT: unverified; destination valid but receipt missing')
            return 2
        if eligible and receipt['status'] in ('applied', 'skipped'):
            print(f'MIGRATION AUDIT: {receipt["status"]}; destination={destination["status"]}')
            return 0
        if eligible and receipt['status'] == 'pending':
            print('MIGRATION AUDIT: pending-finalization; steps and destination valid')
            return 3
        print(f'MIGRATION AUDIT: {receipt["status"]}; migration not complete', file=sys.stderr)
        return 1
    if args.complete:
        if not eligible:
            receipt['status'] = 'failed'
            atomic_json(receipt_file, receipt, state_fd)
            print(f'migrate: completion refused: destination={destination}; menu={menu}; '
                  f'check unfinished steps; backup={os.environ["BACKUP_DIR"]}', file=sys.stderr)
            return 1
        receipt['status'] = 'applied'
        atomic_json(receipt_file, receipt, state_fd)
        return 0
    if args.plan or os.environ.get('HAKUSPACE_MIGRATION_PLAN_SHOWN') != '1':
        plan_extra = f'; recorder={recorder}' if has_recorder else ''
        print(f'MIGRATION PLAN: source_version={receipt["source_version"]}; to={target}; menu={menu}{plan_extra}')
        print(f'MIGRATION DESTINATION: {destination}; completion_eligible={eligible}')
        for warning in warnings:
            print(f'MIGRATION WARNING [{target}]: {warning}')
        print(f'BACKUP: {os.environ["BACKUP_DIR"]}')
    blocked = menu['status'] == 'failed' or recorder['status'] == 'failed' or invalid_destination
    if args.plan:
        return int(blocked)
    if blocked:
        if menu['status'] == 'failed':
            receipt['steps']['v26.11-menu'] = menu
        if recorder['status'] == 'failed':
            receipt['steps']['v26.12-1-recorder'] = recorder
        receipt['status'] = 'failed'
        atomic_json(receipt_file, receipt, state_fd)
        return 1
    receipt['status'] = 'pending'
    atomic_json(receipt_file, receipt, state_fd)
    widget_removed = False
    for path, action, _ in changes:
        if action == 'remove':
            if path == RETIRED_WIDGET_PATH:
                widget_removed = retire_widget()
                continue
            backup(path)
            path.unlink()
            print(f'LEGACY CLEANUP: removed: {path}')
    # Facades still pointing at old paths require deployment before completion.
    remaining = cleanup_plan(target)
    unresolved = any(action in ('remove', 'replace-on-deploy') for path, action, _ in remaining
                     if path != RETIRED_WIDGET_PATH)
    receipt['steps']['v26.11-cleanup'] = {'status': 'failed' if unresolved else 'applied'}
    if target == CURRENT_TARGET:
        widget = next(((action, evidence) for path, action, evidence in remaining
                       if path == RETIRED_WIDGET_PATH), None)
        if widget is not None:
            cleanup = {'status': 'failed' if widget[0] == 'remove' else 'skipped', 'reason': widget[1]}
        elif widget_removed:
            cleanup = {'status': 'applied'}
        else:
            cleanup = receipt['steps'].get(WIDGET_CLEANUP_STEP, {'status': 'skipped', 'reason': 'no haku.sh'})
        receipt['steps'][WIDGET_CLEANUP_STEP] = cleanup
    receipt['steps']['v26.11-menu'] = migrate_menu(True, receipt)
    if has_recorder:
        recorder, rec_warnings = migrate_recorder_settings(True, receipt)
        receipt['steps']['v26.12-1-recorder'] = recorder
        for warning in rec_warnings:
            print(f'MIGRATION WARNING [{target}]: {warning}')
        warnings = collect_v26_12_warnings() + rec_warnings
    if has_advisory:
        receipt['steps']['v26.12-advisory'] = {
            'status': 'applied' if warnings else 'skipped',
            'warnings': warnings,
        }
    failed = any(step['status'] == 'failed' for step in receipt['steps'].values())
    destination = menu_destination(receipt)
    if destination['status'] not in ('valid', 'not-required'):
        failed = True
    if failed:
        receipt['status'] = 'failed'
        recorder_info = f'; recorder={receipt["steps"].get("v26.12-1-recorder")}' if has_recorder else ''
        print(f'MIGRATION FAILED: menu={receipt["steps"]["v26.11-menu"]}{recorder_info}; '
              f'destination={destination}; backup={os.environ["BACKUP_DIR"]}', file=sys.stderr)
    atomic_json(receipt_file, receipt, state_fd)
    return int(failed)


# Serialize apply/finalize calls while inspection remains entirely read-only.
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    for name in ('plan', 'apply', 'status', 'audit', 'complete'):
        mode.add_argument('--' + name, action='store_true')
    parser.add_argument('--from', dest='source', choices=('v26.10-1', *TARGETS[:-1], 'legacy-unknown'))
    parser.add_argument('--to', '--target', dest='target', default=CURRENT_TARGET, choices=TARGETS)
    args = parser.parse_args()
    try:
        descriptor = state_directory(args.apply or args.complete)
        try:
            if descriptor is not None:
                fcntl.flock(descriptor, fcntl.LOCK_EX)
            return run(args, descriptor)
        finally:
            if descriptor is not None:
                os.close(descriptor)
    except (OSError, ValueError, KeyError, UnicodeError, RecursionError) as error:
        print(f'migrate: {error}; backup={os.environ.get("BACKUP_DIR", "unset")}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
