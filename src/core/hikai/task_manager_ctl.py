#!/usr/bin/env python3
# HAKU-DESC: Checks a process identity and sends an allowlisted signal to the selected process.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"processes","interface":"task_manager_ctl.py"}
# HAKU-TAGS: signals, task-manager, process
"""Send allowlisted signals to an explicitly selected process identity."""
import argparse
import json
import os
from pathlib import Path
import signal

from task_manager_monitor import parse_stat


def control(action, pid, signal_name=None, start_time=None):
    """Pin a PID with pidfd before checking identity and sending a signal."""
    if pid <= 0 or (action == 'signal' and signal_name not in ('TERM', 'KILL')):
        return {'ok': False, 'status': 'invalidRequest', 'pid': pid}, 2
    descriptor = None
    try:
        # pidfd prevents a process exit/reuse between identity validation and signalling.
        descriptor = os.pidfd_open(pid)
        identity = parse_stat(Path(f'/proc/{pid}/stat').read_text())
        if start_time is not None and identity['startTime'] != start_time:
            return {'ok': True, 'status': 'alreadyExited', 'pid': pid}, 0
        if action == 'signal':
            signal.pidfd_send_signal(descriptor, getattr(signal, 'SIG' + signal_name))
        return {'ok': True, 'status': 'sent' if action == 'signal' else 'running',
                'pid': pid, 'startTime': identity['startTime']}, 0
    except (ProcessLookupError, FileNotFoundError):
        return {'ok': True, 'status': 'alreadyExited', 'pid': pid}, 0
    except PermissionError:
        return {'ok': False, 'status': 'permissionDenied', 'pid': pid}, 1
    except (OSError, ValueError, IndexError, AttributeError) as error:
        return {'ok': False, 'status': 'unavailable', 'pid': pid, 'error': str(error)}, 1
    finally:
        if descriptor is not None:
            os.close(descriptor)


def _sort_roots_first(targets):
    """Order group targets so processes whose parent is outside the group are signalled first."""
    pid_set = {pid for pid, _ in targets}
    roots = []
    children = []
    for pid, start_time in targets:
        try:
            ppid = parse_stat(Path(f'/proc/{pid}/stat').read_text())['ppid']
        except (OSError, ValueError, IndexError):
            ppid = -1
        if ppid not in pid_set:
            roots.append((pid, start_time))
        else:
            children.append((pid, start_time))
    return roots + children


def control_batch(signal_name, raw_targets):
    """Signal multiple explicitly identified processes with per-PID pidfd verification."""
    if signal_name not in ('TERM', 'KILL') or not raw_targets:
        return {'ok': False, 'status': 'invalidRequest'}, 2
    targets = []
    seen = set()
    for token in raw_targets:
        parts = token.split(':', 1)
        try:
            pid = int(parts[0])
            start_time = int(parts[1]) if len(parts) == 2 and parts[1] != '' else None
        except ValueError:
            return {'ok': False, 'status': 'invalidPid'}, 2
        if pid <= 0:
            return {'ok': False, 'status': 'invalidPid', 'pid': pid}, 2
        key = (pid, start_time)
        if key not in seen:
            seen.add(key)
            targets.append(key)

    sent = 0
    already_exited = 0
    failed = 0
    permission_denied = 0
    first_error = None

    for pid, start_time in _sort_roots_first(targets):
        result, code = control('signal', pid, signal_name, start_time)
        if result.get('ok') and code == 0:
            if result.get('status') == 'sent':
                sent += 1
            else:
                already_exited += 1
        else:
            failed += 1
            if result.get('status') == 'permissionDenied':
                permission_denied += 1
            if first_error is None:
                first_error = result.get('error') or result.get('status')

    total = len(targets)
    if failed == 0:
        status = 'sent' if sent > 0 else 'alreadyExited'
        return {'ok': True, 'status': status, 'total': total,
                'sent': sent, 'alreadyExited': already_exited, 'failed': 0}, 0
    if sent > 0:
        return {'ok': False, 'status': 'partial',
                'error': f'Signaled {sent}/{total} processes ({failed} failed)',
                'total': total, 'sent': sent, 'alreadyExited': already_exited, 'failed': failed}, 1
    status = 'permissionDenied' if permission_denied == failed else 'unavailable'
    return {'ok': False, 'status': status, 'error': first_error or status,
            'total': total, 'sent': 0, 'alreadyExited': already_exited, 'failed': failed}, 1


def main():
    """Return machine-readable status for valid and invalid command requests."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('signal', 'signal-batch', 'status'))
    parser.add_argument('target')
    parser.add_argument('rest', nargs='*')
    parser.add_argument('--start-time', type=int)
    args = parser.parse_args()
    if args.action == 'signal-batch':
        result, code = control_batch(args.target, args.rest)
    else:
        signal_name = args.rest[0] if args.rest else None
        try:
            pid = int(args.target)
        except ValueError:
            result, code = {'ok': False, 'status': 'invalidPid'}, 2
        else:
            result, code = control(args.action, pid, signal_name, args.start_time)
    print(json.dumps(result))
    raise SystemExit(code)


if __name__ == '__main__':
    main()
