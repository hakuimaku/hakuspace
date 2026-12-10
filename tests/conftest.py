"""Sandbox fixtures: every test runs against a throwaway HOME and repo copy."""

import os
import shutil
import subprocess
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[1]

# Everything install.sh executes for real that would write. Real ones are kept:
# select_wm.sh, deploy_mode.sh, packages.sh (only for --plan), run_log.sh and
# the sourced libraries.
STUBBED = (
    "dependencies directories nixos once_configs link core legacy_copy setup "
    "assets state hakucfg shell_setup display_manager desktop_defaults doctor"
).split()

STUB = """#!/usr/bin/env bash
printf '%s|%s\\n' "$(basename "$0")" "$*" >> "$HAKUSPACE_TEST_CALLS"
printf 'ASSUME_YES=%s STDIN_TTY=%s DEPLOY_MODE=%s\\n' \\
    "${HAKUSPACE_ASSUME_YES:-}" "${HAKUSPACE_STDIN_TTY:-}" "${HAKUSPACE_DEPLOY_MODE:-}" \\
    >> "$HAKUSPACE_TEST_ENV"
if [[ -f "$HAKUSPACE_TEST_FAIL" ]]; then
    while read -r name code; do
        [[ "$name" == "$(basename "$0")" ]] && exit "$code"
    done < "$HAKUSPACE_TEST_FAIL"
fi
exit 0
"""

# A fake interpreter that answers the `import textual` probe and records any
# attempt to launch the deck, so a TUI regression fails instead of hanging.
FAKE_PY = """#!/bin/sh
case "$*" in
  *"import textual"*) exit 0 ;;
esac
echo "TUI-LAUNCHED" >> "$HAKUSPACE_TEST_MARKER"
exit 0
"""


# packages.sh is real for --plan (read-only preview) but must never reach the
# install path: that calls yay/sudo against the host.
PACKAGES_STUB = """#!/usr/bin/env bash
if [[ " $* " == *" --plan "* || " $* " == *" --list "* || " $* " == *" --audit-runtime "* ]]; then
    exec "$HAKU_DIR/scripts/packages.real.sh" "$@"
fi
printf '%s|%s\\n' "packages.sh" "$*" >> "$HAKUSPACE_TEST_CALLS"
printf 'ASSUME_YES=%s STDIN_TTY=%s DEPLOY_MODE=%s\\n' \\
    "${HAKUSPACE_ASSUME_YES:-}" "${HAKUSPACE_STDIN_TTY:-}" "${HAKUSPACE_DEPLOY_MODE:-}" \\
    >> "$HAKUSPACE_TEST_ENV"
if [[ -f "$HAKUSPACE_TEST_FAIL" ]]; then
    while read -r name code; do
        [[ "$name" == "packages.sh" ]] && exit "$code"
    done < "$HAKUSPACE_TEST_FAIL"
fi
exit 0
"""


@pytest.fixture
def sandbox(tmp_path: Path) -> Path:
    repo = tmp_path / "repo"
    repo.mkdir()
    shutil.copy2(REPO / "install.sh", repo / "install.sh")
    shutil.copytree(REPO / "scripts", repo / "scripts")
    shutil.copytree(REPO / "src", repo / "src")
    (repo / ".venv" / "bin").mkdir(parents=True)
    fake = repo / ".venv" / "bin" / "python"
    fake.write_text(FAKE_PY)
    fake.chmod(0o755)
    (tmp_path / "home").mkdir()
    (tmp_path / "bin").mkdir()
    for name in STUBBED:
        path = repo / "scripts" / f"{name}.sh"
        path.write_text(STUB)
        path.chmod(0o755)
    real = repo / "scripts" / "packages.real.sh"
    shutil.copy2(repo / "scripts" / "packages.sh", real)
    dispatcher = repo / "scripts" / "packages.sh"
    dispatcher.write_text(PACKAGES_STUB)
    dispatcher.chmod(0o755)
    return repo


@pytest.fixture
def home(tmp_path: Path) -> Path:
    return tmp_path / "home"


@pytest.fixture
def env(tmp_path: Path, sandbox: Path, home: Path) -> dict[str, str]:
    return {
        "HOME": str(home),
        "PATH": f"{tmp_path / 'bin'}:/usr/bin:/bin",
        "TERM": "dumb",
        "SHELL": "/bin/bash",
        "LANG": "C.UTF-8",
        "HAKUSPACE_TEST_CALLS": str(tmp_path / "calls.log"),
        "HAKUSPACE_TEST_ENV": str(tmp_path / "env.log"),
        "HAKUSPACE_TEST_FAIL": str(tmp_path / "fail.conf"),
        "HAKUSPACE_TEST_MARKER": str(tmp_path / "tui.marker"),
    }


@pytest.fixture
def run_install(sandbox: Path, env: dict[str, str]):
    def _run(
        *args: str, stdin: bytes = b"", timeout: int = 90, extra_env: dict[str, str] | None = None
    ) -> subprocess.CompletedProcess:
        return subprocess.run(
            ["./install.sh", *args],
            cwd=sandbox,
            env={**env, **(extra_env or {})},
            input=stdin,
            capture_output=True,
            timeout=timeout,
        )

    return _run


@pytest.fixture
def calls(tmp_path: Path):
    def _read() -> str:
        path = tmp_path / "calls.log"
        return path.read_text() if path.exists() else ""

    return _read


def tree(root: Path) -> set[str]:
    return {str(p.relative_to(root)) for p in root.rglob("*")}
