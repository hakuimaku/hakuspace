#!/usr/bin/env python3
"""HakuSpace control deck — Textual TUI dispatcher.

Non-interactive pipelines stream into RichLog. Interactive maintenance steps
still hand the terminal over (app.suspend()) because the bash scripts prompt
through /dev/tty.
"""

import asyncio
import os
import platform
import shutil
import signal
import subprocess
import time
from pathlib import Path
from typing import Callable

from rich.markup import escape
from rich.text import Text
from textual.app import App, ComposeResult
from textual.containers import Horizontal, Vertical
from textual.screen import ModalScreen, Screen
from textual.widgets import Button, RichLog, Static

_here = Path(__file__).resolve().parent
# Works whether this file lives at the repo root or in scripts/.
HAKU_DIR = _here if (_here / "install.sh").exists() else _here.parent

BANNER_ART = """[bold #cba6f7]██╗  ██╗ █████╗ ██╗  ██╗██╗   ██╗███████╗██████╗  █████╗  ██████╗███████╗
██║  ██║██╔══██╗██║ ██╔╝██║   ██║██╔════╝██╔══██╗██╔══██╗██╔════╝██╔════╝
███████║███████║█████╔╝ ██║   ██║███████╗██████╔╝███████║██║     █████╗
██╔══██║██╔══██║██╔═██╗ ██║   ██║╚════██║██╔═══╝ ██╔══██║██║     ██╔══╝
██║  ██║██║  ██║██║  ██╗╚██████╔╝███████║██║     ██║  ██║╚██████╗███████╗
╚═╝  ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝ ╚═════╝ ╚══════╝╚═╝     ╚═╝  ╚═╝ ╚═════╝╚══════╝[/]
[bold #89b4fa]◈ ハクスペース (HAKU SPACE) // Wayland Desktop Control Deck ◈[/]"""


def installed_backend() -> str | None:
    """Live switching needs the deployed script *and* the library it sources.

    The checkout copy is ignored on purpose: a fresh HOME has no runtime to
    switch, and pretending otherwise is what the old detector did.
    """
    bin_dir = Path.home() / ".local" / "bin"
    script = bin_dir / "haku_backend.sh"
    lib = bin_dir / "haku_backend_lib.sh"
    if script.is_file() and lib.is_file():
        return str(script)
    return None


def backend_state_path() -> Path:
    return Path.home() / ".local" / "state" / "hakuspace" / "state" / "[shell].backend"


def persist_shell_preference(shell: str) -> int:
    """Record the next-login backend; never touches a running session.

    Install runs from a raw TTY before the first Wayland login, so the live
    switcher (haku_backend.sh set ...) would fail there. The state file is what
    the next session reads.
    """
    if shell not in ("hikai", "classic"):
        return 1
    target = backend_state_path()
    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        tmp = target.with_name(target.name + ".tmp")
        tmp.write_text(f"{shell}\n", encoding="utf-8")
        tmp.replace(target)
    except OSError:
        return 1
    return 0


def get_host_summary() -> dict[str, object]:
    os_name = "Linux"
    try:
        os_name = platform.freedesktop_os_release().get("NAME", "Linux")
    except Exception:
        pass

    aur = "yay" if shutil.which("yay") else ("paru" if shutil.which("paru") else "missing")
    backup_dir = Path.home() / ".backup"
    backups = sorted([p.name for p in backup_dir.glob("Backup_*")], reverse=True) if backup_dir.exists() else []

    git_rev = "unknown"
    try:
        git_rev = subprocess.check_output(
            ["git", "rev-parse", "--short", "HEAD"], cwd=HAKU_DIR, stderr=subprocess.DEVNULL
        ).decode().strip()
    except Exception:
        pass

    backend = installed_backend()

    return {
        "os": f"{os_name} ({platform.release().split('-')[0]})",
        "aur": aur,
        "backups": backups,
        "git_rev": git_rev,
        "backend": backend.replace(str(Path.home()), "~") if backend else "not installed",
    }


# (label, argv | callable, mode) — "stream" pipes into the log, "tty" hands the
# terminal over, "call" runs an in-process step (no subprocess at all).
Step = tuple[str, list[str] | Callable[[], int], str]


class FocusableStatic(Static):
    """Pane that can take focus, so keyboard bindings work without a mouse."""

    can_focus = True


class ConfirmModal(ModalScreen[bool | None]):
    """Gate for actions that change the machine: y = yes, n = no, Esc = cancel."""

    BINDINGS = [
        ("y", "confirm", "Yes"),
        ("n", "deny", "No"),
        ("escape", "cancel", "Cancel"),
        ("left", "app.focus_previous", ""),
        ("h", "app.focus_previous", ""),
        ("up", "app.focus_previous", ""),
        ("right", "app.focus_next", ""),
        ("l", "app.focus_next", ""),
        ("down", "app.focus_next", ""),
        ("tab", "app.focus_next", ""),
        ("shift+tab", "app.focus_previous", ""),
        ("space", "press_focused", "Press"),
    ]

    def __init__(self, title: str, body: str, confirm_label: str = "Confirm", deny_label: str = "No"):
        super().__init__()
        self._title = title
        self._body = body
        self._confirm_label = confirm_label
        self._deny_label = deny_label

    def compose(self) -> ComposeResult:
        with Vertical(id="modal-card"):
            yield Static(f"[bold #cba6f7]{escape(self._title)}[/]", id="modal-title")
            yield Static(escape(self._body), id="modal-body")
            with Horizontal(id="modal-buttons"):
                yield Button("Cancel", id="cancel")
                yield Button(self._deny_label, id="deny")
                yield Button(self._confirm_label, id="ok", variant="error")

    def on_mount(self) -> None:
        # Cancel is the safe default: Enter on open never changes the machine.
        self.query_one("#cancel", Button).focus()

    def on_button_pressed(self, event: Button.Pressed) -> None:
        self.dismiss({"ok": True, "deny": False}.get(event.button.id or "", None))

    def action_press_focused(self) -> None:
        if isinstance(self.focused, Button):
            self.focused.press()

    def action_confirm(self) -> None:
        self.dismiss(True)

    def action_deny(self) -> None:
        self.dismiss(False)

    def action_cancel(self) -> None:
        self.dismiss(None)


class ExecutionScreen(Screen):
    """Pipeline execution screen with step timers and live output."""

    BINDINGS = [
        ("l", "toggle_log", "Toggle Log"),
        ("escape", "cancel_run", "Cancel"),
        ("q", "go_back", "Back"),
    ]

    def __init__(self, title: str, steps: list[Step]):
        super().__init__()
        self.task_title = title
        self.steps = steps
        self.show_log = True
        self._running = False
        self._cancelled = False
        self._child: asyncio.subprocess.Process | None = None

    @property
    def pipeline_active(self) -> bool:
        return self._running

    def compose(self) -> ComposeResult:
        yield Static(f"[bold #cba6f7]◈ HAKUSPACE EXECUTION // {escape(self.task_title)}[/]", id="exec-top")
        yield Vertical(id="step-list")
        yield RichLog(id="live-log", highlight=False, markup=True)
        yield Static(
            "[bold]\\[l][/bold] Toggle Log    [bold]\\[Esc][/bold] Cancel / Return    [bold]\\[q][/bold] Return",
            id="exec-bar",
        )

    async def on_mount(self) -> None:
        container = self.query_one("#step-list", Vertical)
        for i, (label, _, _) in enumerate(self.steps):
            await container.mount(Static(f"  [dim]○ {escape(label)}[/]", id=f"st-{i}"))
        self._running = True
        self.run_worker(self.run_steps())

    def check_action(self, action: str, parameters: tuple) -> bool | None:
        # Leaving mid-pipeline would orphan the running child; cancel first.
        if action == "go_back" and self._running:
            return False
        return True

    @staticmethod
    def _signal_tree(proc: asyncio.subprocess.Process, sig: int) -> None:
        try:
            os.killpg(os.getpgid(proc.pid), sig)
        except (ProcessLookupError, PermissionError):
            pass

    def action_cancel_run(self) -> None:
        if not self._running:
            self.app.pop_screen()
            return
        if self._child is None:
            return
        self._cancelled = True
        self._signal_tree(self._child, signal.SIGTERM)
        self.run_worker(self._escalate(self._child), exclusive=False)

    async def _escalate(self, proc: asyncio.subprocess.Process) -> None:
        # A child that ignores SIGTERM must not outlive the deck.
        await asyncio.sleep(2.0)
        if proc.returncode is None:
            self._signal_tree(proc, signal.SIGKILL)

    async def on_unmount(self) -> None:
        if self._child is not None and self._child.returncode is None:
            self._signal_tree(self._child, signal.SIGKILL)

    async def run_steps(self) -> None:
        log = self.query_one("#live-log", RichLog)
        try:
            for i, (label, cmd, mode) in enumerate(self.steps):
                row = self.query_one(f"#st-{i}", Static)
                t0 = time.monotonic()
                row.update(f"  [bold #f9e2af]● {escape(label)} ...[/]")

                if mode == "call":
                    rc = int(cmd()) if callable(cmd) else 1
                elif mode == "tty":
                    log.write(f"\n[bold #89b4fa]❯ {escape(label)}[/]")
                    log.write("[dim]Interactive step: terminal handed over to the script.[/]")
                    # Inside suspend() the TUI releases the terminal so the
                    # script's /dev/tty prompts work normally.
                    with self.app.suspend():
                        rc = await asyncio.to_thread(
                            lambda: subprocess.run(cmd, cwd=str(HAKU_DIR)).returncode
                        )
                else:
                    log.write(f"\n[bold #89b4fa]❯ {escape(' '.join(cmd))}[/]")
                    rc = await self.run_streamed(cmd, log)

                dt = time.monotonic() - t0
                if self._cancelled:
                    row.update(f"  [bold #f38ba8]✖ {escape(label)} (cancelled)[/] [dim]({dt:.1f}s)[/]")
                    log.write(f"[bold #f38ba8]\n✖ Pipeline cancelled at step: {escape(label)}[/]")
                    return
                if rc == 0:
                    row.update(f"  [bold #a6e3a1]✓ {escape(label)}[/] [dim]({dt:.1f}s)[/]")
                else:
                    row.update(f"  [bold #f38ba8]✖ {escape(label)} (Exit {rc})[/] [dim]({dt:.1f}s)[/]")
                    log.write(f"[bold #f38ba8]\n✖ Pipeline aborted at step: {escape(label)}[/]")
                    return
            log.write("[bold #a6e3a1]\n✔ All tasks completed successfully.[/]")
        finally:
            self._running = False
            self.refresh_bindings()

    async def run_streamed(self, cmd: list[str], log: RichLog) -> int:
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            cwd=str(HAKU_DIR),
            stdin=asyncio.subprocess.DEVNULL,  # prompts cannot hijack TUI keys
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT,
            # Own process group: cancelling kills the whole tree, no orphans.
            start_new_session=True,
        )
        self._child = proc
        try:
            stdout = proc.stdout
            if stdout is not None:
                while line := await stdout.readline():
                    text = line.decode(errors="replace").rstrip("\n\r")
                    if text:
                        log.write(Text.from_ansi(text))
            await proc.wait()
        finally:
            self._child = None
        return proc.returncode or 0

    def action_toggle_log(self) -> None:
        self.show_log = not self.show_log
        self.query_one("#live-log", RichLog).display = self.show_log

    def action_go_back(self) -> None:
        self.app.pop_screen()


class CockpitScreen(Screen):
    """Main split-pane dispatcher: controls on the left, dynamic context on the right."""

    BINDINGS = [
        ("up", "move_up", "Up"),
        ("k", "move_up", "Up"),
        ("down", "move_down", "Down"),
        ("j", "move_down", "Down"),
        ("left", "opt_prev", "Prev"),
        ("h", "opt_prev", "Prev"),
        ("right", "opt_next", "Next"),
        ("l", "opt_next", "Next"),
        ("enter", "trigger", "Execute"),
        ("space", "trigger", "Execute"),
        ("tab", "row_next", "Next row"),
        ("shift+tab", "row_prev", "Previous row"),
        ("q", "quit_app", "Quit"),
        ("ctrl+c", "quit_app", "Quit"),
    ]

    WMS = ["hyprland", "niri", "mango", "labwc"]
    MODES = ["symlink", "copy"]
    SHELLS = ["hikai", "classic"]

    MENU_ROWS = [
        ("install",    "Install ", "Full setup & dotfile deployment"),
        ("update",     "Update  ", "Pull upstream & sync configs"),
        ("repair",     "Repair  ", "Run system diagnostics (doctor)"),
        ("switch",     "Switch  ", "Toggle Hikai / Classic shell"),
        ("rollback",   "Rollback", "Restore previous backup snapshot"),
        ("unlink",     "Unlink  ", "Remove managed symlinks"),
        ("wm",         "Compositor", ""),
        ("mode",       "Mode    ", ""),
        ("shell",      "Shell UI  ", ""),
        ("exit",       "Exit    ", "Quit control deck"),
    ]

    def __init__(self):
        super().__init__()
        self.cursor = 0
        self.wm_idx = 0
        self.mode_idx = 0
        self.shell_idx = 0
        self.host = get_host_summary()

    def compose(self) -> ComposeResult:
        yield Static(BANNER_ART, id="banner")
        with Horizontal(id="split-body"):
            yield FocusableStatic(id="left-pane")
            yield Static(id="right-pane")
        yield Static(
            "  [b]↑↓ / jk[/b] Navigate    [b]←→ / hl[/b] Switch Option"
            "    [b]Enter / Space[/b] Execute    [b]q[/b] Quit",
            id="footer-bar",
        )

    def selectable_rows(self) -> list[int]:
        """Rows reachable by keyboard; Switch is inert until the backend lands."""
        ready = installed_backend() is not None
        return [i for i, (key, _, _) in enumerate(self.MENU_ROWS) if ready or key != "switch"]

    def _focus_pane(self) -> None:
        if self.is_mounted:
            self.query_one("#left-pane", FocusableStatic).focus()

    def on_mount(self) -> None:
        self.cursor = self.selectable_rows()[0]
        self.render_panes()
        self._focus_pane()

    def on_screen_resume(self) -> None:
        # A finished install, unlink or a new rollback snapshot changes context.
        self.host = get_host_summary()
        if self.cursor not in self.selectable_rows():
            self.cursor = self.selectable_rows()[0]
        if self.is_mounted:
            self.render_panes()
            self._focus_pane()

    def render_panes(self) -> None:
        wm = self.WMS[self.wm_idx]
        mode = self.MODES[self.mode_idx]
        shell = self.SHELLS[self.shell_idx]
        backend_ready = installed_backend() is not None

        # Left pane: Actions & Parameter Toggles
        left_lines = ["[bold #cba6f7]◈ CONTROL & DISPATCHER[/]", ""]
        for idx, (key, title, desc) in enumerate(self.MENU_ROWS):
            pointer = "[bold #cba6f7]❯[/]" if idx == self.cursor else " "
            if key == "wm":
                left_lines.append("  [dim]── Target Parameters ──────────────────[/]")

            if key == "wm":
                val = f"[bold reverse]◀ {wm:<8} ▶[/]" if idx == self.cursor else f"◀ {wm:<8} ▶"
                left_lines.append(f" {pointer} {title} : {val}")
            elif key == "mode":
                val = f"[bold reverse]◀ {mode:<8} ▶[/]" if idx == self.cursor else f"◀ {mode:<8} ▶"
                left_lines.append(f" {pointer} {title} : {val}")
            elif key == "shell":
                val = f"[bold reverse]◀ {shell:<8} ▶[/]" if idx == self.cursor else f"◀ {shell:<8} ▶"
                left_lines.append(f" {pointer} {title} : {val}\n")
            elif key == "switch" and not backend_ready:
                left_lines.append(f" {pointer} [dim]\\[ {title} ][/]  [dim]Install HakuSpace first[/]")
            else:
                # Reverse video stays legible on a 16-colour TTY (TERM=linux).
                tag = f"[bold reverse] {title} [/]" if idx == self.cursor else f"[bold #89b4fa]\\[ {title} ][/]"
                left_lines.append(f" {pointer} {tag}  [dim]{desc}[/]")

        self.query_one("#left-pane", Static).update("\n".join(left_lines))

        # Right pane: Dynamic Context Inspector
        active_key = self.MENU_ROWS[self.cursor][0]
        backups: list[str] = self.host["backups"]  # type: ignore
        backup_preview = "\n".join([f"    • {b}" for b in backups[:4]]) if backups else "    • (No backups found)"

        context_map = {
            "install": (
                "[bold #a6e3a1]◈ ACTION PREVIEW: FRESH INSTALL[/]\n"
                "  ────────────────────────────────────────\n"
                f"  • Target WM    : [bold]{wm}[/]\n"
                f"  • Deploy Mode  : [bold]{mode}[/]\n"
                f"  • Default UI   : [bold]{shell}[/] (next login)\n"
                "  • User Layer   : [bold]~/hakucfg[/] (preserved on update)\n"
                f"  • Command      : [dim]./install.sh --wm {wm} --mode {mode} -y[/]\n"
                "  • Wallpapers   : asked before the run starts"
            ),
            "update": (
                "[bold #89b4fa]◈ ACTION PREVIEW: UPDATE & SYNC[/]\n"
                "  ────────────────────────────────────────\n"
                f"  • Current HEAD : [bold]{self.host['git_rev']}[/]\n"
                "  • Target       : [bold]./update.sh[/]\n"
                "  • Action       : Pull repo, re-link configs & sync state\n"
                "  • Safety       : Overrides in ~/hakucfg remain intact"
            ),
            "repair": (
                "[bold #f9e2af]◈ ACTION PREVIEW: SYSTEM DOCTOR[/]\n"
                "  ────────────────────────────────────────\n"
                "  • Target       : [bold]./doctor.sh[/]\n"
                "  • Diagnostics  : Audit symlinks in ~/.config\n"
                "  • State Check  : Validate runtime state & ~/hakucfg\n"
                "  • Mode         : Read-only health inspection"
            ),
            "switch": (
                "[bold #cba6f7]◈ ACTION PREVIEW: SWITCH SHELL BACKEND[/]\n"
                "  ────────────────────────────────────────\n"
                f"  • Target Mode  : [bold]{shell.upper()}[/]\n"
                "  • Hikai        : Quickshell (integrated bar & HakuMenu)\n"
                "  • Classic      : Waybar + Rofi + SwayNC (retro UI)\n"
                f"  • Backend      : {self.host['backend']}\n"
                + (
                    "  • Live switch  : [bold #a6e3a1]available[/]"
                    if backend_ready
                    else "  • Live switch  : [bold #f38ba8]unavailable until install[/]"
                )
            ),
            "rollback": (
                "[bold #fab387]◈ ACTION PREVIEW: ROLLBACK SNAPSHOT[/]\n"
                "  ────────────────────────────────────────\n"
                "  • Target       : [bold]./rollback.sh[/]\n"
                f"  • Available Snapshots ({len(backups)}):\n{backup_preview}"
            ),
            "unlink": (
                "[bold #f38ba8]◈ ACTION PREVIEW: UNLINK CONFIGS[/]\n"
                "  ────────────────────────────────────────\n"
                "  • Target       : [bold]./unlink.sh --all[/] then [bold]./unlink.sh " + wm + "[/]\n"
                "  • Warning      : [bold]--all removes shared base configs and core script[/]\n"
                "                   [bold]symlinks used by every WM, not only " + wm + ".[/]\n"
                "  • Note         : Repo directory & ~/hakucfg stay intact"
            ),
        }

        top_info = context_map.get(
            active_key,
            "[bold #89b4fa]◈ TARGET PARAMETERS[/]\n"
            "  ────────────────────────────────────────\n"
            f"  • Compositor : [bold]{wm}[/]\n"
            f"  • Deploy Mode: [bold]{mode}[/]\n"
            f"  • Shell UI   : [bold]{shell}[/]\n"
            "  • Hint       : Use ← / → (or h / l) to cycle values",
        )

        host_info = (
            "\n\n[bold #cba6f7]◈ HOST TELEMETRY[/]\n"
            "  ────────────────────────────────────────\n"
            f"  • OS / Kernel  : {self.host['os']}\n"
            f"  • AUR Helper   : {self.host['aur']}\n"
            f"  • Backend      : {self.host['backend']}\n"
            f"  • Snapshots    : {len(backups)} in ~/.backup\n"
            "  • Maintainer   : @hakuimaku"
        )

        self.query_one("#right-pane", Static).update(top_info + host_info)

    def action_quit_app(self) -> None:
        self.app.exit()

    def action_move_up(self) -> None:
        self._move(-1)

    def action_move_down(self) -> None:
        self._move(1)

    def action_row_next(self) -> None:
        self._move(1)

    def action_row_prev(self) -> None:
        self._move(-1)

    def _move(self, step: int) -> None:
        rows = self.selectable_rows()
        pos = rows.index(self.cursor) if self.cursor in rows else 0
        self.cursor = rows[(pos + step) % len(rows)]
        self.render_panes()

    def _cycle(self, step: int) -> None:
        key = self.MENU_ROWS[self.cursor][0]
        if key == "wm":
            self.wm_idx = (self.wm_idx + step) % len(self.WMS)
        elif key == "mode":
            self.mode_idx = (self.mode_idx + step) % len(self.MODES)
        elif key in ("shell", "switch"):
            self.shell_idx = (self.shell_idx + step) % len(self.SHELLS)

    def action_opt_prev(self) -> None:
        self._cycle(-1)
        self.render_panes()

    def action_opt_next(self) -> None:
        self._cycle(1)
        self.render_panes()

    def action_trigger(self) -> None:
        key = self.MENU_ROWS[self.cursor][0]
        wm = self.WMS[self.wm_idx]
        mode = self.MODES[self.mode_idx]
        shell = self.SHELLS[self.shell_idx]

        if key == "exit":
            self.app.exit()
        elif key in ("wm", "mode", "shell"):
            self.action_opt_next()
        elif key == "install":
            self.app.push_screen(
                ConfirmModal(
                    "Optional wallpapers",
                    "Download the HakuSpace wallpaper archive as part of\n"
                    "this install?\n\n"
                    "It is a large archive and has nothing to do with the\n"
                    "desktop configuration.\n\n"
                    "Cancel aborts the install.",
                    confirm_label="With Wallpapers",
                    deny_label="Without Wallpapers",
                ),
                self._install_confirmed,
            )
        elif key == "update":
            self.app.push_screen(ExecutionScreen("Update & Sync", [("Run update.sh", ["./update.sh"], "tty")]))
        elif key == "repair":
            self.app.push_screen(ExecutionScreen("System Doctor", [("Run doctor.sh", ["./doctor.sh"], "stream")]))
        elif key == "switch":
            backend = installed_backend()
            if not backend:
                self.notify(
                    "haku_backend.sh is not installed in ~/.local/bin - install HakuSpace first.",
                    severity="error",
                )
                return
            self.app.push_screen(
                ExecutionScreen(f"Switch Shell -> {shell}", [(f"Set {shell}", [backend, "set", shell], "stream")])
            )
        elif key == "rollback":
            self.app.push_screen(ExecutionScreen("Rollback Snapshot", [("Run rollback.sh", ["./rollback.sh"], "tty")]))
        elif key == "unlink":
            self.app.push_screen(
                ConfirmModal(
                    "Unlink HakuSpace configs?",
                    "This runs ./unlink.sh --all before removing the selected compositor.\n"
                    "--all removes the shared base configs and the core script symlinks\n"
                    f"in ~/.local/bin used by every window manager, not only {wm}.\n"
                    "Your repo directory and ~/hakucfg are kept.\n\n"
                    "Continue?",
                    confirm_label="Unlink All",
                ),
                self._unlink_confirmed,
            )

    def _install_confirmed(self, wallpapers: bool | None) -> None:
        if wallpapers is None:
            return
        wm = self.WMS[self.wm_idx]
        mode = self.MODES[self.mode_idx]
        shell = self.SHELLS[self.shell_idx]
        cmd = ["./install.sh", "--wm", wm, "--mode", mode, "-y"]
        if not wallpapers:
            cmd.append("--no-wallpapers")
        steps: list[Step] = [
            (f"Install {wm} ({mode})", cmd, "stream"),
            (
                f"Prefer {shell} shell on next login",
                (lambda chosen=shell: persist_shell_preference(chosen)),
                "call",
            ),
        ]
        self.app.push_screen(ExecutionScreen(f"Install ({wm} + {shell})", steps))

    def _unlink_confirmed(self, confirmed: bool | None) -> None:
        if not confirmed:
            return
        wm = self.WMS[self.wm_idx]
        self.app.push_screen(
            ExecutionScreen(
                f"Unlink ({wm})",
                [
                    ("Unlink base configs", ["./unlink.sh", "--all"], "stream"),
                    (f"Unlink {wm}", ["./unlink.sh", wm], "stream"),
                ],
            )
        )


class HakuSpaceDeck(App):
    CSS = """
    Screen { background: #11111b; color: #cdd6f4; padding: 1 2; }
    #banner {
        border: double #cba6f7;
        content-align: center middle;
        height: 9;
        margin-bottom: 1;
    }
    #split-body { height: 1fr; margin-bottom: 1; }
    #left-pane {
        width: 48%;
        border: round #89b4fa;
        padding: 1 2;
        margin-right: 1;
    }
    #right-pane {
        width: 52%;
        border: round #585b70;
        padding: 1 2;
    }
    #footer-bar, #exec-bar {
        dock: bottom;
        height: 1;
        color: #a6adc8;
        content-align: center middle;
    }
    #exec-top {
        border: round #cba6f7;
        padding: 0 2;
        height: 3;
        content-align: left middle;
    }
    #step-list {
        border: round #a6e3a1;
        padding: 1 2;
        height: auto;
        margin: 1 0;
    }
    #live-log {
        border: round #585b70;
        height: 1fr;
        padding: 0 1;
    }
    #modal-card {
        width: 76;
        height: auto;
        border: thick #f38ba8;
        background: #1e1e2e;
        padding: 1 2;
    }
    #modal-title { margin-bottom: 1; }
    #modal-body { color: #cdd6f4; }
    #modal-buttons { height: auto; margin-top: 1; align-horizontal: right; }
    #modal-buttons Button { margin-left: 2; min-width: 14; }
    ConfirmModal { align: center middle; background: #11111b 85%; }
    #modal-buttons Button:focus { text-style: bold reverse; }
    """

    def on_mount(self) -> None:
        self.push_screen(CockpitScreen())

    async def action_quit(self) -> None:
        # Ctrl+Q is a priority app binding; it must obey the same rule as q.
        if any(isinstance(screen, ExecutionScreen) and screen.pipeline_active for screen in self.screen_stack):
            self.notify("A pipeline is running. Press Esc in the execution view to cancel it first.", severity="warning")
            return
        self.exit()


if __name__ == "__main__":
    HakuSpaceDeck().run()
