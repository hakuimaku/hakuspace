"""Headless Textual tests for the control deck.

Every test runs against a sandbox repo whose install.sh is a stub, so a broken
modal or binding can never start a real pipeline.
"""

import asyncio
import os
import sys
import time
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "scripts"))

import hakudeck  # noqa: E402


def wait(seconds: float = 5.0):
    async def _wait_idle(screen, deadline=seconds):
        end = time.monotonic() + deadline
        while time.monotonic() < end:
            if not getattr(screen, "pipeline_active", False):
                return
            await asyncio.sleep(0.02)
        raise AssertionError("pipeline did not finish")

    return _wait_idle


def process_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


@pytest.fixture
def deck(tmp_path, monkeypatch):
    """Sandbox repo + isolated HOME; returns the repo path and an args reader."""
    repo = tmp_path / "deckrepo"
    repo.mkdir()
    args_file = tmp_path / "install.args"

    def write_script(name: str, body: str) -> None:
        path = repo / name
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)

    write_script("install.sh", f'printf "%s\\n" "$@" > "{args_file}"\necho "streaming install"')
    write_script("unlink.sh", 'echo "unlinked $*"\n')
    write_script("update.sh", 'echo "updated"\n')
    write_script("rollback.sh", 'echo "rolled back"\n')
    write_script("doctor.sh", 'echo "doctor ok"\n')

    home = tmp_path / "home"
    home.mkdir()
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setattr(hakudeck, "HAKU_DIR", repo)

    return {"repo": repo, "home": home, "args": args_file, "tmp": tmp_path}


def test_credit_mode_toggle_and_install_preview(deck):
    async def scenario():
        app = hakudeck.HakuSpaceDeck()
        async with app.run_test(size=(150, 48)) as pilot:
            cockpit = app.screen
            right = str(cockpit.query_one("#right-pane").content)
            assert "@hakuimaku" in right

            cockpit.cursor = 7  # Mode row
            cockpit.render_panes()
            await pilot.press("right")
            assert hakudeck.CockpitScreen.MODES[cockpit.mode_idx] == "copy"

            cockpit.cursor = 7
            await pilot.press("left")
            assert hakudeck.CockpitScreen.MODES[cockpit.mode_idx] == "symlink"

            cockpit.cursor = 0  # Install row
            await pilot.press("right")  # cycles the WM here, not the mode
            assert hakudeck.CockpitScreen.MODES[cockpit.mode_idx] == "symlink"

    asyncio.run(scenario())


@pytest.mark.parametrize("answer,expected_flag", [("y", False), ("n", True)])
def test_install_runs_in_deck_with_wallpaper_gate(deck, answer, expected_flag):
    async def scenario():
        app = hakudeck.HakuSpaceDeck()
        async with app.run_test(size=(150, 48)) as pilot:
            await pilot.press("enter")
            await pilot.pause()
            assert isinstance(app.screen, hakudeck.ConfirmModal)
            assert "wallpaper archive" in str(app.screen.query_one("#modal-body").content)

            await pilot.press(answer)
            await pilot.pause()
            screen = app.screen
            assert isinstance(screen, hakudeck.ExecutionScreen)
            expected = ["./install.sh", "--wm", "hyprland", "--mode", "symlink", "-y"]
            if expected_flag:
                expected.append("--no-wallpapers")
            assert screen.steps[0][1] == expected

            await wait()(screen)

            args = deck["args"].read_text().split()
            assert args == expected[1:]
            assert ("--no-wallpapers" in args) is expected_flag

            # Preference is persisted, no live service was started.
            state = deck["home"] / ".local/state/hakuspace/state/[shell].backend"
            assert state.read_text().strip() == "hikai"

    asyncio.run(scenario())


def test_ctrl_q_blocked_mid_run_and_cancel_kills_the_tree(deck):
    child_pids = deck["tmp"] / "child.pids"
    install = deck["repo"] / "install.sh"
    install.write_text(
        "#!/bin/sh\n"
        f'echo "$$" > "{child_pids}"\n'
        'sleep 30 &\n'
        f'echo "$!" >> "{child_pids}"\n'
        "wait\n"
    )
    install.chmod(0o755)

    async def scenario():
        app = hakudeck.HakuSpaceDeck()
        async with app.run_test(size=(150, 48)) as pilot:
            await pilot.press("enter")
            await pilot.pause()
            await pilot.press("n")
            await pilot.pause()
            screen = app.screen
            assert isinstance(screen, hakudeck.ExecutionScreen)
            assert screen.pipeline_active

            await pilot.press("ctrl+q")
            await pilot.pause()
            assert app.is_running
            assert app.screen is screen

            deadline = time.monotonic() + 5
            while not child_pids.exists() and time.monotonic() < deadline:
                await asyncio.sleep(0.02)
            pids = [int(p) for p in child_pids.read_text().split()]

            await pilot.press("escape")
            deadline = time.monotonic() + 5
            while any(process_alive(p) for p in pids) and time.monotonic() < deadline:
                await asyncio.sleep(0.05)
            assert not any(process_alive(p) for p in pids)
            assert app.is_running

            await pilot.pause()
            await pilot.press("q")
            await pilot.pause()
            assert isinstance(app.screen, hakudeck.CockpitScreen)

    asyncio.run(scenario())


def test_switch_requires_deployed_backend(deck):
    async def scenario():
        app = hakudeck.HakuSpaceDeck()
        async with app.run_test(size=(150, 48)) as pilot:
            cockpit = app.screen
            cockpit.cursor = 3  # Switch row
            cockpit.render_panes()
            assert "unavailable until install" in str(cockpit.query_one("#right-pane").content)

            await pilot.press("enter")
            await pilot.pause()
            assert app.screen is cockpit

            bindir = deck["home"] / ".local" / "bin"
            bindir.mkdir(parents=True)
            (bindir / "haku_backend_lib.sh").write_text("#!/bin/sh\n")
            backend = bindir / "haku_backend.sh"
            backend.write_text('#!/bin/sh\necho "switched $*"\n')
            backend.chmod(0o755)

            cockpit.render_panes()
            assert "Live switch  : [bold #a6e3a1]available[/]" in str(
                cockpit.query_one("#right-pane").content
            )

            await pilot.press("enter")
            await pilot.pause()
            screen = app.screen
            assert isinstance(screen, hakudeck.ExecutionScreen)
            await wait()(screen)
            assert screen.steps[0][1][1:] == ["set", "hikai"]

    asyncio.run(scenario())


def test_unlink_requires_modal_confirming_all_scope(deck):
    async def scenario():
        app = hakudeck.HakuSpaceDeck()
        async with app.run_test(size=(150, 48)) as pilot:
            cockpit = app.screen
            cockpit.cursor = 5  # Unlink row
            cockpit.render_panes()

            await pilot.press("enter")
            await pilot.pause()
            assert isinstance(app.screen, hakudeck.ConfirmModal)
            body = str(app.screen.query_one("#modal-body").content)
            assert "unlink.sh --all" in body
            assert "every window manager" in body

            await pilot.press("n")
            await pilot.pause()
            assert app.screen is cockpit

            await pilot.press("enter")
            await pilot.pause()
            await pilot.press("y")
            await pilot.pause()
            screen = app.screen
            assert isinstance(screen, hakudeck.ExecutionScreen)
            assert screen.steps[0][1] == ["./unlink.sh", "--all"]
            await wait()(screen)

    asyncio.run(scenario())


def test_rollback_preview_refreshes_on_resume(deck):
    async def scenario():
        app = hakudeck.HakuSpaceDeck()
        async with app.run_test(size=(150, 48)) as pilot:
            cockpit = app.screen
            assert "0 in ~/.backup" in str(cockpit.query_one("#right-pane").content)

            (deck["home"] / ".backup" / "Backup_2026-01-01_00-00-00").mkdir(parents=True)
            app.push_screen(hakudeck.ConfirmModal("test", "test"))
            await pilot.pause()
            app.pop_screen()
            await pilot.pause()

            assert app.focused is not None and app.focused.id == "left-pane"
            right = str(cockpit.query_one("#right-pane").content)
            assert "1 in ~/.backup" in right
            cockpit.cursor = 4  # Rollback row
            cockpit.render_panes()
            right = str(cockpit.query_one("#right-pane").content)
            assert "Backup_2026-01-01_00-00-00" in right

    asyncio.run(scenario())


def test_persist_shell_preference_rejects_unknown_values(deck):
    assert hakudeck.persist_shell_preference("bogus") == 1
    assert hakudeck.persist_shell_preference("classic") == 0
    state = deck["home"] / ".local/state/hakuspace/state/[shell].backend"
    assert state.read_text().strip() == "classic"


def row_key(cockpit) -> str:
    return hakudeck.CockpitScreen.MENU_ROWS[cockpit.cursor][0]


def test_cockpit_focuses_and_traverses_with_keyboard_only(deck):
    async def scenario():
        app = hakudeck.HakuSpaceDeck()
        async with app.run_test(size=(150, 48)) as pilot:
            cockpit = app.screen
            assert app.focused is not None and app.focused.id == "left-pane"
            assert row_key(cockpit) == "install"

            footer = str(cockpit.query_one("#footer-bar").content)
            assert "↑↓ / jk" in footer and "Enter / Space" in footer

            seen = [row_key(cockpit)]
            for _ in range(8):  # nine selectable rows; Switch is disabled
                await pilot.press("down")
                seen.append(row_key(cockpit))
            assert seen == [
                "install", "update", "repair", "rollback",
                "unlink", "wm", "mode", "shell", "exit",
            ]

            await pilot.press("down")  # wraps to the top
            assert row_key(cockpit) == "install"
            await pilot.press("up")  # wraps to the bottom
            assert row_key(cockpit) == "exit"

            await pilot.press("k")
            assert row_key(cockpit) == "shell"
            await pilot.press("j")
            assert row_key(cockpit) == "exit"

            await pilot.press("tab")
            assert row_key(cockpit) == "install"
            await pilot.press("shift+tab")
            assert row_key(cockpit) == "exit"

    asyncio.run(scenario())


def test_navigation_skips_switch_until_backend_is_installed(deck):
    async def scenario():
        app = hakudeck.HakuSpaceDeck()
        async with app.run_test(size=(150, 48)) as pilot:
            cockpit = app.screen
            cockpit.cursor = 2  # Repair
            cockpit.render_panes()
            assert "Install HakuSpace first" in str(cockpit.query_one("#left-pane").content)

            await pilot.press("down")
            assert row_key(cockpit) == "rollback"

            bindir = deck["home"] / ".local" / "bin"
            bindir.mkdir(parents=True)
            (bindir / "haku_backend_lib.sh").write_text("#!/bin/sh\n")
            (bindir / "haku_backend.sh").write_text("#!/bin/sh\n")

            cockpit.cursor = 2
            cockpit.render_panes()
            await pilot.press("down")
            assert row_key(cockpit) == "switch"

    asyncio.run(scenario())


def test_parameter_rows_cycle_and_refresh_preview(deck):
    async def scenario():
        app = hakudeck.HakuSpaceDeck()
        async with app.run_test(size=(150, 48)) as pilot:
            cockpit = app.screen
            for _ in range(5):  # install -> update -> repair -> rollback -> unlink -> wm
                await pilot.press("j")
            assert row_key(cockpit) == "wm"
            assert "Compositor : [bold]hyprland[/]" in str(cockpit.query_one("#right-pane").content)

            await pilot.press("right")
            assert hakudeck.CockpitScreen.WMS[cockpit.wm_idx] == "niri"
            assert "Compositor : [bold]niri[/]" in str(cockpit.query_one("#right-pane").content)

            await pilot.press("l")
            assert hakudeck.CockpitScreen.WMS[cockpit.wm_idx] == "mango"
            assert "Compositor : [bold]mango[/]" in str(cockpit.query_one("#right-pane").content)

            await pilot.press("h")
            assert hakudeck.CockpitScreen.WMS[cockpit.wm_idx] == "niri"

            await pilot.press("enter")
            assert hakudeck.CockpitScreen.WMS[cockpit.wm_idx] == "mango"

            await pilot.press("space")
            assert hakudeck.CockpitScreen.WMS[cockpit.wm_idx] == "labwc"

            await pilot.press("down")  # Mode
            assert row_key(cockpit) == "mode"
            await pilot.press("l")
            assert hakudeck.CockpitScreen.MODES[cockpit.mode_idx] == "copy"
            assert "Deploy Mode: [bold]copy[/]" in str(cockpit.query_one("#right-pane").content)

            await pilot.press("down")  # Shell UI
            await pilot.press("space")
            assert hakudeck.CockpitScreen.SHELLS[cockpit.shell_idx] == "classic"
            assert "Shell UI   : [bold]classic[/]" in str(cockpit.query_one("#right-pane").content)

    asyncio.run(scenario())


def test_unlink_modal_keyboard_navigation_and_cancel(deck):
    async def scenario():
        app = hakudeck.HakuSpaceDeck()
        async with app.run_test(size=(150, 48)) as pilot:
            cockpit = app.screen
            cockpit.cursor = 5  # Unlink
            cockpit.render_panes()

            await pilot.press("enter")
            await pilot.pause()
            modal = app.screen
            assert isinstance(modal, hakudeck.ConfirmModal)
            assert app.focused is not None and app.focused.id == "cancel"

            await pilot.press("right")
            assert app.focused.id == "deny"
            await pilot.press("l")
            assert app.focused.id == "ok"
            await pilot.press("right")  # wraps
            assert app.focused.id == "cancel"
            await pilot.press("left")  # wraps back
            assert app.focused.id == "ok"
            await pilot.press("down")
            assert app.focused.id == "cancel"
            await pilot.press("tab")
            assert app.focused.id == "deny"
            await pilot.press("shift+tab")
            assert app.focused.id == "cancel"

            await pilot.press("escape")
            await pilot.pause()
            assert app.screen is cockpit
            assert app.focused is not None and app.focused.id == "left-pane"

            await pilot.press("enter")
            await pilot.pause()
            await pilot.press("right")
            await pilot.press("right")
            assert app.focused.id == "ok"
            await pilot.press("enter")
            await pilot.pause()
            screen = app.screen
            assert isinstance(screen, hakudeck.ExecutionScreen)
            assert screen.steps[0][1] == ["./unlink.sh", "--all"]
            await wait()(screen)

    asyncio.run(scenario())


def test_wallpaper_modal_keyboard_navigation(deck):
    async def scenario():
        app = hakudeck.HakuSpaceDeck()
        async with app.run_test(size=(150, 48)) as pilot:
            await pilot.press("enter")
            await pilot.pause()
            modal = app.screen
            assert isinstance(modal, hakudeck.ConfirmModal)
            assert app.focused is not None and app.focused.id == "cancel"

            await pilot.press("right")
            assert app.focused.id == "deny"
            await pilot.press("down")
            assert app.focused.id == "ok"
            await pilot.press("l")  # wraps
            assert app.focused.id == "cancel"
            await pilot.press("left")  # wraps back
            assert app.focused.id == "ok"
            await pilot.press("h")
            assert app.focused.id == "deny"

            await pilot.press("space")  # "Without Wallpapers"
            await pilot.pause()
            screen = app.screen
            assert isinstance(screen, hakudeck.ExecutionScreen)
            assert "--no-wallpapers" in screen.steps[0][1]
            await wait()(screen)

    asyncio.run(scenario())
