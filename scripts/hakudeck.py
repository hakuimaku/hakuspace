#!/usr/bin/env python3
"""HakuSpace control deck — Textual TUI dispatcher.

Interactive steps are handed to the real terminal (app.suspend()) because the
bash scripts prompt through /dev/tty. Non-interactive steps stream into RichLog.
"""

import asyncio
import platform
import shutil
import subprocess
import time
from pathlib import Path

from textual.app import App, ComposeResult
from textual.containers import Horizontal, Vertical
from textual.screen import Screen
from rich.markup import escape
from textual.widgets import RichLog, Static

_here = Path(__file__).resolve().parent
# Works whether this file lives at the repo root or in scripts/.
HAKU_DIR = _here if (_here / "install.sh").exists() else _here.parent

# Installed by core.sh; present in the checkout before the first install.
BACKEND_CANDIDATES = (
    Path.home() / ".local" / "bin" / "haku_backend.sh",
    HAKU_DIR / "src" / "core" / "shared" / "haku_backend.sh",
)

BANNER_ART = """[bold #cba6f7]██╗  ██╗ █████╗ ██╗  ██╗██╗   ██╗███████╗██████╗  █████╗  ██████╗███████╗
██║  ██║██╔══██╗██║ ██╔╝██║   ██║██╔════╝██╔══██╗██╔══██╗██╔════╝██╔════╝
███████║███████║█████╔╝ ██║   ██║███████╗██████╔╝███████║██║     █████╗
██╔══██║██╔══██║██╔═██╗ ██║   ██║╚════██║██╔═══╝ ██╔══██║██║     ██╔══╝
██║  ██║██║  ██║██║  ██╗╚██████╔╝███████║██║     ██║  ██║╚██████╗███████╗
╚═╝  ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝ ╚═════╝ ╚══════╝╚═╝     ╚═╝  ╚═╝ ╚═════╝╚══════╝[/]
[bold #89b4fa]◈ ハクスペース (HAKU SPACE) // Wayland Desktop Control Deck ◈[/]"""


def backend_cmd() -> str | None:
    for candidate in BACKEND_CANDIDATES:
        if candidate.exists():
            return str(candidate)
    return None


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

    return {
        "os": f"{os_name} ({platform.release().split('-')[0]})",
        "aur": aur,
        "backups": backups,
        "git_rev": git_rev,
        "backend": backend_cmd() or "not installed",
    }


# (label, argv, mode) — "stream" pipes into the log, "tty" suspends the TUI.
Step = tuple[str, list[str], str]


class ExecutionScreen(Screen):
    """Pipeline execution screen with step timers and live output."""

    BINDINGS = [
        ("l", "toggle_log", "Toggle Log"),
        ("q", "go_back", "Back"),
    ]

    def __init__(self, title: str, steps: list[Step]):
        super().__init__()
        self.task_title = title
        self.steps = steps
        self.show_log = True
        self._running = False
        self._child: asyncio.subprocess.Process | None = None

    def compose(self) -> ComposeResult:
        yield Static(f"[bold #cba6f7]◈ HAKUSPACE EXECUTION // {self.task_title}[/]", id="exec-top")
        yield Vertical(id="step-list")
        yield RichLog(id="live-log", highlight=True, markup=True)
        yield Static("[bold]\\[l][/bold] Toggle Live Log    [bold]\\[q][/bold] Return to Cockpit", id="exec-bar")

    async def on_mount(self) -> None:
        container = self.query_one("#step-list", Vertical)
        for i, (label, _, _) in enumerate(self.steps):
            await container.mount(Static(f"  [dim]○ {label}[/]", id=f"st-{i}"))
        self._running = True
        self.run_worker(self.run_steps())

    def check_action(self, action: str, parameters: tuple) -> bool | None:
        # Leaving mid-pipeline would orphan the running child process.
        if action == "go_back" and self._running:
            return False
        return True

    async def run_steps(self) -> None:
        log = self.query_one("#live-log", RichLog)
        try:
            for i, (label, cmd, mode) in enumerate(self.steps):
                row = self.query_one(f"#st-{i}", Static)
                t0 = time.monotonic()
                row.update(f"  [bold #f9e2af]● {label} ...[/]")
                log.write(f"\n[bold #89b4fa]❯ {' '.join(cmd)}[/]")

                if mode == "tty":
                    log.write("[dim]Interactive step: terminal handed over to the script.[/]")
                    # Inside suspend() the TUI releases the terminal so the
                    # script's /dev/tty prompts work normally.
                    with self.app.suspend():
                        rc = await asyncio.to_thread(
                            lambda: subprocess.run(cmd, cwd=str(HAKU_DIR)).returncode
                        )
                else:
                    rc = await self.run_streamed(cmd, log)

                dt = time.monotonic() - t0
                if rc == 0:
                    row.update(f"  [bold #a6e3a1]✓ {label}[/] [dim]({dt:.1f}s)[/]")
                else:
                    row.update(f"  [bold #f38ba8]✖ {label} (Exit {rc})[/] [dim]({dt:.1f}s)[/]")
                    log.write(f"[bold #f38ba8]\n✖ Pipeline aborted at step: {label}[/]")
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
        )
        self._child = proc
        try:
            assert proc.stdout is not None
            while line := await proc.stdout.readline():
                log.write(escape(line.decode(errors="replace").rstrip()))
            await proc.wait()
        finally:
            self._child = None
        return proc.returncode or 0

    async def on_unmount(self) -> None:
        if self._child is not None and self._child.returncode is None:
            try:
                self._child.kill()
            except ProcessLookupError:
                pass

    def action_toggle_log(self) -> None:
        self.show_log = not self.show_log
        self.query_one("#live-log", RichLog).display = self.show_log

    def action_go_back(self) -> None:
        self.app.pop_screen()


class CockpitScreen(Screen):
    """Main split-pane dispatcher: controls on the left, dynamic context on the right."""

    BINDINGS = [
        ("up", "move_up", "Up"),
        ("down", "move_down", "Down"),
        ("left", "opt_prev", "Prev"),
        ("right", "opt_next", "Next"),
        ("enter", "trigger", "Execute"),
        ("q", "quit_app", "Quit"),
        ("ctrl+c", "quit_app", "Quit"),
    ]

    WMS = ["hyprland", "niri", "mango", "labwc"]
    SHELLS = ["hikai", "classic"]

    MENU_ROWS = [
        ("install",    "Install ", "Full setup & dotfile deployment"),
        ("update",     "Update  ", "Pull upstream & sync configs"),
        ("repair",     "Repair  ", "Run system diagnostics (doctor)"),
        ("switch",     "Switch  ", "Toggle Hikai / Classic shell"),
        ("rollback",   "Rollback", "Restore previous backup snapshot"),
        ("unlink",     "Unlink  ", "Remove managed symlinks"),
        ("wm",         "Compositor", ""),
        ("shell",      "Shell UI  ", ""),
        ("exit",       "Exit    ", "Quit control deck"),
    ]

    def __init__(self):
        super().__init__()
        self.cursor = 0
        self.wm_idx = 0
        self.shell_idx = 0
        self.host = get_host_summary()

    def compose(self) -> ComposeResult:
        yield Static(BANNER_ART, id="banner")
        with Horizontal(id="split-body"):
            yield Static(id="left-pane")
            yield Static(id="right-pane")
        yield Static(
            "  [b]↑↓[/b] Navigate    [b]←→[/b] Switch Option    [b]Enter[/b] Execute    [b]q[/b] Quit",
            id="footer-bar",
        )

    def on_mount(self) -> None:
        self.render_panes()

    def render_panes(self) -> None:
        wm = self.WMS[self.wm_idx]
        shell = self.SHELLS[self.shell_idx]

        # Left pane: Actions & Parameter Toggles
        left_lines = ["[bold #cba6f7]◈ CONTROL & DISPATCHER[/]", ""]
        for idx, (key, title, desc) in enumerate(self.MENU_ROWS):
            pointer = "[bold #cba6f7]❯[/]" if idx == self.cursor else " "
            if idx == 6:
                left_lines.append("  [dim]── Target Parameters ──────────────────[/]")

            if key == "wm":
                val = f"[bold #a6e3a1]◀ {wm:<8} ▶[/]" if idx == self.cursor else f"◀ {wm:<8} ▶"
                left_lines.append(f" {pointer} {title} : {val}")
            elif key == "shell":
                val = f"[bold #a6e3a1]◀ {shell:<8} ▶[/]" if idx == self.cursor else f"◀ {shell:<8} ▶"
                left_lines.append(f" {pointer} {title} : {val}\n")
            else:
                tag = f"[bold #11111b on #cba6f7] {title} [/]" if idx == self.cursor else f"[bold #89b4fa]\\[ {title} ][/]"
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
                f"  • Default UI   : [bold]{shell}[/]\n"
                "  • User Layer   : [bold]~/hakucfg[/] (preserved on update)\n"
                "  • Pipeline     : install.sh (interactive, terminal handed over)"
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
                f"  • Backend      : {self.host['backend']}"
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
                f"  • Target       : [bold]./unlink.sh --all[/] then [bold]./unlink.sh {wm}[/]\n"
                "  • Warning      : Removes managed symlinks from ~/.config\n"
                "  • Note         : Repo directory & ~/hakucfg stay intact"
            ),
        }

        top_info = context_map.get(
            active_key,
            "[bold #89b4fa]◈ TARGET PARAMETERS[/]\n"
            "  ────────────────────────────────────────\n"
            f"  • Compositor : [bold]{wm}[/]\n"
            f"  • Shell UI   : [bold]{shell}[/]\n"
            "  • Hint       : Use ← / → arrow keys to cycle values",
        )

        host_info = (
            "\n\n[bold #cba6f7]◈ HOST TELEMETRY[/]\n"
            "  ────────────────────────────────────────\n"
            f"  • OS / Kernel  : {self.host['os']}\n"
            f"  • AUR Helper   : {self.host['aur']}\n"
            f"  • Backend      : {self.host['backend']}\n"
            f"  • Snapshots    : {len(backups)} in ~/.backup"
        )

        self.query_one("#right-pane", Static).update(top_info + host_info)

    def action_quit_app(self) -> None:
        self.app.exit()

    def action_move_up(self) -> None:
        self.cursor = (self.cursor - 1) % len(self.MENU_ROWS)
        self.render_panes()

    def action_move_down(self) -> None:
        self.cursor = (self.cursor + 1) % len(self.MENU_ROWS)
        self.render_panes()

    def action_opt_prev(self) -> None:
        key = self.MENU_ROWS[self.cursor][0]
        if key == "wm":
            self.wm_idx = (self.wm_idx - 1) % len(self.WMS)
        elif key in ("shell", "switch"):
            self.shell_idx = (self.shell_idx - 1) % len(self.SHELLS)
        self.render_panes()

    def action_opt_next(self) -> None:
        key = self.MENU_ROWS[self.cursor][0]
        if key == "wm":
            self.wm_idx = (self.wm_idx + 1) % len(self.WMS)
        elif key in ("shell", "switch"):
            self.shell_idx = (self.shell_idx + 1) % len(self.SHELLS)
        self.render_panes()

    def action_trigger(self) -> None:
        key = self.MENU_ROWS[self.cursor][0]
        wm = self.WMS[self.wm_idx]
        shell = self.SHELLS[self.shell_idx]
        backend = backend_cmd()

        if key == "exit":
            self.app.exit()
        elif key in ("wm", "shell"):
            self.action_opt_next()
        elif key == "install":
            steps: list[Step] = [
                (f"Run install.sh ({wm})", ["./install.sh", "--wm", wm], "tty"),
            ]
            if backend:
                steps.append((f"Set default shell ({shell})", [backend, "set", shell], "stream"))
            self.app.push_screen(ExecutionScreen(f"Install ({wm} + {shell})", steps))
        elif key == "update":
            self.app.push_screen(ExecutionScreen("Update & Sync", [("Run update.sh", ["./update.sh"], "tty")]))
        elif key == "repair":
            self.app.push_screen(ExecutionScreen("System Doctor", [("Run doctor.sh", ["./doctor.sh"], "stream")]))
        elif key == "switch":
            if not backend:
                self.notify("haku_backend.sh not found — install HakuSpace first.", severity="error")
                return
            self.app.push_screen(
                ExecutionScreen(f"Switch Shell -> {shell}", [(f"Set {shell}", [backend, "set", shell], "stream")])
            )
        elif key == "rollback":
            self.app.push_screen(ExecutionScreen("Rollback Snapshot", [("Run rollback.sh", ["./rollback.sh"], "tty")]))
        elif key == "unlink":
            self.app.push_screen(
                ExecutionScreen(
                    f"Unlink ({wm})",
                    [
                        ("Unlink base configs", ["./unlink.sh", "--all"], "stream"),
                        (f"Unlink {wm}", ["./unlink.sh", wm], "stream"),
                    ],
                )
            )
            self.host = get_host_summary()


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
    """

    def on_mount(self) -> None:
        self.push_screen(CockpitScreen())


if __name__ == "__main__":
    HakuSpaceDeck().run()
