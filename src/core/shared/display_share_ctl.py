#!/usr/bin/env python3
# HAKU-DESC: Discovers display outputs and applies, rolls back or stops wired screen projection.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"display","interface":"display_share_ctl.py"}
# HAKU-TAGS: projection, outputs, mirroring
"""Headless wired screen-sharing / display projection controller across Wayland WMs."""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

sys.path.append(str(Path(__file__).resolve().parents[1] / "lib"))
from haku_state import state_path
from haku_wm import detect_wm as detect_session_wm, display_name

MODE_ORDER = ("pc-only", "duplicate", "extend", "second-only")
INTERNAL_PREFIXES = ("eDP", "LVDS", "DSI")
IGNORED_BRAND_TOKENS = {"", "unknown", "none", "null", "n/a", "default"}


def _runtime_base_dir() -> Path:
    xdg_runtime = os.environ.get("XDG_RUNTIME_DIR")
    if xdg_runtime:
        return Path(xdg_runtime)
    return Path(f"/run/user/{os.getuid()}")


def _discover_wayland_display(base: Path) -> str:
    candidates = [
        p
        for p in base.glob("wayland-*")
        if not p.name.endswith(".lock") and "-awww-" not in p.name and p.is_socket()
    ]
    if not candidates:
        return ""
    candidates.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    return candidates[0].name


def attach_session_env_for_rollback() -> bool:
    """Populate WM/Wayland socket env vars from XDG_RUNTIME_DIR when invoked from a separate TTY."""
    if any(
        os.environ.get(k)
        for k in (
            "HYPRLAND_INSTANCE_SIGNATURE",
            "NIRI_SOCKET",
            "MANGO_INSTANCE_SIGNATURE",
            "LABWC_PID",
            "WAYLAND_DISPLAY",
        )
    ):
        return True

    base = _runtime_base_dir()
    if not base.is_dir():
        return False

    hypr_dir = base / "hypr"
    if hypr_dir.is_dir():
        hypr_socks = [p for p in hypr_dir.glob("*/.socket.sock") if p.is_socket()]
        if hypr_socks:
            hypr_socks.sort(key=lambda p: p.stat().st_mtime, reverse=True)
            os.environ["HYPRLAND_INSTANCE_SIGNATURE"] = hypr_socks[0].parent.name
            wd = _discover_wayland_display(base)
            if wd:
                os.environ["WAYLAND_DISPLAY"] = wd
            return True

    niri_socks = [p for p in base.glob("niri.*.sock") if p.is_socket()]
    if niri_socks:
        niri_socks.sort(key=lambda p: p.stat().st_mtime, reverse=True)
        os.environ["NIRI_SOCKET"] = str(niri_socks[0])
        wd = _discover_wayland_display(base)
        if wd:
            os.environ["WAYLAND_DISPLAY"] = wd
        return True

    mango_socks = [p for p in base.glob("mango-*.sock") if p.is_socket()]
    if mango_socks:
        mango_socks.sort(key=lambda p: p.stat().st_mtime, reverse=True)
        os.environ["MANGO_INSTANCE_SIGNATURE"] = str(mango_socks[0])
        wd = _discover_wayland_display(base)
        if wd:
            os.environ["WAYLAND_DISPLAY"] = wd
        return True

    wd = _discover_wayland_display(base)
    if wd:
        os.environ["WAYLAND_DISPLAY"] = wd
        return True
    return False


def detect_wm() -> str:
    wm = detect_session_wm()
    if wm != "unknown":
        return wm
    if os.environ.get("LABWC_PID"):
        return "labwc"
    return "wayland"


def runtime_dir() -> Path:
    override = os.environ.get("DISPLAY_SHARE_RUNTIME_DIR")
    if override:
        return Path(override)
    xdg_runtime = os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()
    return Path(xdg_runtime) / "hakuspace"


def mirror_state_path() -> Path:
    return runtime_dir() / "display-share-mirror.json"


def projection_state_path() -> Path:
    override = os.environ.get("DISPLAY_SHARE_STATE_FILE")
    if override:
        return Path(override)
    return state_path("system.display-projection.json")


def read_projection_state() -> dict[str, Any] | None:
    path = projection_state_path()
    if not path.is_file() or path.is_symlink():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    if not isinstance(data, dict):
        return None
    mode = data.get("mode")
    if mode not in MODE_ORDER:
        return None
    external = data.get("external")
    clean_ext = external.strip() if isinstance(external, str) and external.strip() else None
    return {"mode": mode, "external": clean_ext}


def write_projection_state(mode: str, external: str | None = None) -> None:
    if mode not in MODE_ORDER:
        return
    target = projection_state_path()
    if target.is_symlink():
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".display-projection-", dir=target.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump({"mode": mode, "external": external or ""}, handle)
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp_name, target)
    finally:
        Path(tmp_name).unlink(missing_ok=True)


def notify_error(message: str) -> None:
    if shutil.which("notify-send"):
        subprocess.run(
            ["notify-send", "Screen Share", message],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )


def _clean_token(value: Any) -> str:
    if value is None:
        return ""
    text = str(value).strip()
    if text.lower() in IGNORED_BRAND_TOKENS:
        return ""
    return text


def build_output_label(name: str, make: Any, model: Any, description: Any) -> str:
    """Format a concise human-readable display label without repeating make/name."""
    clean_make = _clean_token(make)
    clean_model = _clean_token(model)
    detail = ""

    if clean_make and clean_model:
        if clean_model.lower().startswith(clean_make.lower()):
            detail = clean_model
        else:
            detail = f"{clean_make} {clean_model}"
    elif clean_model:
        detail = clean_model
    elif clean_make:
        detail = clean_make
    else:
        clean_desc = _clean_token(description)
        if clean_desc:
            clean_desc = re.sub(rf"\s*\({re.escape(name)}\)\s*$", "", clean_desc).strip()
            if clean_desc.lower() != name.lower():
                detail = clean_desc

    if detail and detail.lower() != name.lower():
        return f"{name} ({detail})"
    return name


def _normalize_output(
    name: str,
    make: Any,
    model: Any,
    description: Any,
    enabled: bool,
    mirror_of: str = "",
    focused: bool = False,
) -> dict[str, Any]:
    clean_make = _clean_token(make)
    clean_model = _clean_token(model)
    clean_desc = _clean_token(description)
    return {
        "name": name,
        "make": clean_make,
        "model": clean_model,
        "description": clean_desc,
        "label": build_output_label(name, clean_make, clean_model, clean_desc),
        "enabled": bool(enabled),
        "mirrorOf": mirror_of,
        "focused": bool(focused),
        "internal": name.startswith(INTERNAL_PREFIXES),
    }


def _run_cmd(argv: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(argv, capture_output=True, text=True, check=False)


def query_outputs(wm: str) -> tuple[list[dict[str, Any]], str]:
    """Return normalized outputs for the active compositor and any discovery error."""
    if wm == "hyprland":
        if not shutil.which("hyprctl"):
            return [], "Missing dependency: hyprctl"
        res = _run_cmd(["hyprctl", "monitors", "all", "-j"])
        if res.returncode != 0:
            err = (res.stderr or res.stdout or "").strip() or f"hyprctl exited with {res.returncode}"
            return [], err
        try:
            raw = json.loads(res.stdout or "[]")
        except json.JSONDecodeError as exc:
            return [], f"Invalid JSON from hyprctl: {exc}"
        if not isinstance(raw, list):
            return [], "Unexpected hyprctl monitors output format"
        id_to_name = {
            str(item["id"]): str(item["name"])
            for item in raw
            if isinstance(item, dict) and "id" in item and item.get("name")
        }
        outputs = []
        for item in raw:
            if not isinstance(item, dict) or not item.get("name"):
                continue
            mirror_val = item.get("mirrorOf")
            if mirror_val in (None, "", "none"):
                mirror_of = ""
            else:
                mirror_str = str(mirror_val)
                mirror_of = id_to_name.get(mirror_str, mirror_str)
            outputs.append(
                _normalize_output(
                    name=str(item["name"]),
                    make=item.get("make"),
                    model=item.get("model"),
                    description=item.get("description"),
                    enabled=not bool(item.get("disabled", False)),
                    mirror_of=mirror_of,
                    focused=bool(item.get("focused", False)),
                )
            )
        return outputs, ""

    if wm == "niri":
        if not shutil.which("niri"):
            return [], "Missing dependency: niri"
        res = _run_cmd(["niri", "msg", "--json", "outputs"])
        if res.returncode != 0:
            err = (res.stderr or res.stdout or "").strip() or f"niri msg exited with {res.returncode}"
            return [], err
        try:
            raw = json.loads(res.stdout or "{}")
        except json.JSONDecodeError as exc:
            return [], f"Invalid JSON from niri: {exc}"
        if not isinstance(raw, dict):
            return [], "Unexpected niri outputs format"
        outputs = []
        for name, item in raw.items():
            if not isinstance(item, dict):
                continue
            outputs.append(
                _normalize_output(
                    name=str(item.get("name") or name),
                    make=item.get("make"),
                    model=item.get("model"),
                    description=item.get("description"),
                    enabled=item.get("logical") is not None,
                )
            )
        return outputs, ""

    if not shutil.which("wlr-randr"):
        return [], "Missing dependency: wlr-randr"
    res = _run_cmd(["wlr-randr", "--json"])
    if res.returncode != 0:
        err = (res.stderr or res.stdout or "").strip() or f"wlr-randr exited with {res.returncode}"
        return [], err
    try:
        raw = json.loads(res.stdout or "[]")
    except json.JSONDecodeError as exc:
        return [], f"Invalid JSON from wlr-randr: {exc}"
    if not isinstance(raw, list):
        return [], "Unexpected wlr-randr outputs format"
    outputs = []
    for item in raw:
        if not isinstance(item, dict) or not item.get("name"):
            continue
        outputs.append(
            _normalize_output(
                name=str(item["name"]),
                make=item.get("make"),
                model=item.get("model"),
                description=item.get("description"),
                enabled=bool(item.get("enabled", False)),
            )
        )
    return outputs, ""


def select_displays(
    outputs: list[dict[str, Any]], requested_external: str | None = None
) -> tuple[dict[str, Any] | None, dict[str, Any] | None, list[dict[str, Any]], str]:
    """Select primary and target external output, validating any explicit --external flag."""
    if not outputs:
        return None, None, [], ""

    primary = next((o for o in outputs if o["internal"]), None)
    if primary is None:
        primary = next((o for o in outputs if o["focused"]), None)
    if primary is None:
        primary = next((o for o in outputs if o["enabled"]), None)
    if primary is None:
        primary = outputs[0]

    externals = [o for o in outputs if o["name"] != primary["name"]]
    if not externals:
        if requested_external and requested_external != primary["name"]:
            return primary, None, [], f"External display '{requested_external}' is not connected"
        return primary, None, [], ""

    if requested_external:
        match = next((o for o in externals if o["name"] == requested_external), None)
        if match is None:
            return primary, None, externals, f"External display '{requested_external}' not found"
        return primary, match, externals, ""

    external = next((o for o in externals if o["enabled"]), externals[0])
    return primary, external, externals, ""


def is_mirror_pid_alive(pid: int) -> bool:
    """Verify PID exists, is not a zombie, and still belongs to wl-mirror before signaling."""
    if not isinstance(pid, int) or pid <= 0:
        return False

    proc_dir = Path(f"/proc/{pid}")
    stat_path = proc_dir / "stat"
    if not stat_path.exists():
        return False

    try:
        stat_text = stat_path.read_text(encoding="utf-8", errors="ignore")
        rparen = stat_text.rfind(")")
        if rparen == -1:
            return False
        after = stat_text[rparen + 2 :].split()
        if not after or after[0].startswith("Z"):
            return False

        cmdline_path = proc_dir / "cmdline"
        if cmdline_path.exists():
            raw_cmd = cmdline_path.read_bytes()
            tokens = [t.decode("utf-8", errors="ignore") for t in raw_cmd.split(b"\x00") if t]
            if any("wl-mirror" in Path(tok).name or "wl-mirror" in tok for tok in tokens):
                return True

        comm_path = proc_dir / "comm"
        if comm_path.exists():
            comm = comm_path.read_text(encoding="utf-8", errors="ignore").strip()
            if "wl-mirror" in comm:
                return True
    except OSError:
        return False

    return False


def read_mirror_state() -> dict[str, Any] | None:
    path = mirror_state_path()
    if not path.exists():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    if not isinstance(data, dict):
        return None
    pid = data.get("pid")
    if not isinstance(pid, int) or not is_mirror_pid_alive(pid):
        try:
            path.unlink(missing_ok=True)
        except OSError:
            pass
        return None
    return data


def write_mirror_state(payload: dict[str, Any]) -> None:
    target = mirror_state_path()
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".display-share-mirror-", dir=target.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(payload, handle)
        os.replace(tmp_name, target)
    finally:
        Path(tmp_name).unlink(missing_ok=True)


def stop_mirror() -> bool:
    state = read_mirror_state()
    path = mirror_state_path()
    stopped = False
    if state is not None:
        pid = state["pid"]
        try:
            os.kill(pid, signal.SIGTERM)
            stopped = True
        except ProcessLookupError:
            stopped = False
        except OSError:
            stopped = False

        if stopped:
            deadline = time.monotonic() + 0.5
            while time.monotonic() < deadline:
                if not is_mirror_pid_alive(pid):
                    break
                time.sleep(0.02)
            else:
                try:
                    os.kill(pid, signal.SIGKILL)
                except OSError:
                    pass
    try:
        path.unlink(missing_ok=True)
    except OSError:
        pass
    return stopped


def start_mirror(primary_name: str, external_name: str, wm: str) -> str:
    """Start a detached fullscreen wl-mirror window on the external output."""
    stop_mirror()
    mirror_bin = shutil.which("wl-mirror")
    if not mirror_bin:
        return "wl-mirror is not installed"

    proc = subprocess.Popen(
        [mirror_bin, "--fullscreen-output", external_name, primary_name],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    verify_delay = float(os.environ.get("DISPLAY_SHARE_MIRROR_VERIFY_DELAY", "0.1"))
    if verify_delay > 0:
        time.sleep(verify_delay)

    if proc.poll() is not None:
        return f"wl-mirror exited immediately with code {proc.returncode}"

    write_mirror_state(
        {
            "pid": proc.pid,
            "primary": primary_name,
            "external": external_name,
            "wm": wm,
        }
    )
    return ""


def detect_active_mode(
    wm: str,
    primary: dict[str, Any] | None,
    external: dict[str, Any] | None,
    mirror_state: dict[str, Any] | None,
) -> str:
    if primary is None:
        return ""
    if external is None:
        return "pc-only" if primary["enabled"] else ""

    if wm == "hyprland":
        mirror_active = (
            primary["enabled"]
            and external["enabled"]
            and (
                external["mirrorOf"] == primary["name"]
                or primary["mirrorOf"] == external["name"]
            )
        )
    else:
        mirror_active = (
            primary["enabled"]
            and external["enabled"]
            and mirror_state is not None
            and mirror_state.get("primary") == primary["name"]
            and mirror_state.get("external") == external["name"]
        )

    if mirror_active:
        return "duplicate"
    if primary["enabled"] and not external["enabled"]:
        return "pc-only"
    if not primary["enabled"] and external["enabled"]:
        return "second-only"
    if primary["enabled"] and external["enabled"]:
        return "extend"
    return ""


def build_status(requested_external: str | None = None) -> dict[str, Any]:
    wm = detect_wm()
    wm_display = "Wayland" if wm == "wayland" else display_name(wm)
    wl_mirror_available = shutil.which("wl-mirror") is not None
    duplicate_method = "native" if wm == "hyprland" else "wl-mirror"

    outputs, query_err = query_outputs(wm)
    if query_err:
        modes = [
            {
                "id": mode_id,
                "icon": meta["icon"],
                "label": meta["label"],
                "secondary": "Display query failed",
                "available": False,
                "active": False,
                "method": duplicate_method if mode_id == "duplicate" else "native",
                "reason": query_err,
            }
            for mode_id, meta in _MODE_META.items()
        ]
        return {
            "ok": False,
            "wm": wm,
            "wmDisplay": wm_display,
            "connected": False,
            "wlMirrorAvailable": wl_mirror_available,
            "duplicateMethod": duplicate_method,
            "primary": None,
            "external": None,
            "externals": [],
            "connectedSummary": f"{wm_display}: {query_err}",
            "activeMode": "",
            "error": query_err,
            "modes": modes,
        }

    primary, external, externals, sel_err = select_displays(outputs, requested_external)
    connected = primary is not None and external is not None

    if sel_err:
        connected_summary = sel_err
    elif primary and external:
        extra = f" (+{len(externals) - 1})" if len(externals) > 1 else ""
        connected_summary = f"{primary['name']} ↔ {external['label']}{extra}"
    elif primary:
        connected_summary = f"{primary['label']} · No external display"
    else:
        connected_summary = "No display outputs detected"

    mirror_state = read_mirror_state() if wm != "hyprland" else None
    active_mode = "" if sel_err else detect_active_mode(wm, primary, external, mirror_state)

    modes: list[dict[str, Any]] = []
    for mode_id in MODE_ORDER:
        meta = _MODE_META[mode_id]
        method = duplicate_method if mode_id == "duplicate" else "native"
        available = False
        secondary = ""
        reason = ""

        if sel_err:
            available = False
            secondary = "External display unavailable"
            reason = sel_err
        elif primary is None:
            available = False
            secondary = "No display detected"
            reason = "No display outputs detected"
        elif mode_id == "pc-only":
            available = True
            secondary = f"{primary['name']} only"
        elif not connected:
            available = False
            secondary = "No external display"
            reason = "Connect an external display first"
        elif mode_id == "duplicate":
            if wm == "hyprland":
                available = True
                secondary = "Mirror via Hyprland"
            elif wl_mirror_available:
                available = True
                secondary = "Mirror via wl-mirror"
            else:
                available = False
                secondary = "Requires wl-mirror"
                reason = f"Install wl-mirror for Duplicate mode on {wm_display}"
        elif mode_id == "extend":
            available = True
            secondary = f"{primary['name']} + {external['name']}"
        elif mode_id == "second-only":
            available = True
            secondary = f"{external['name']} only"

        modes.append(
            {
                "id": mode_id,
                "icon": meta["icon"],
                "label": meta["label"],
                "secondary": secondary,
                "available": available,
                "active": available and active_mode == mode_id,
                "method": method,
                "reason": reason,
            }
        )

    return {
        "ok": not bool(sel_err),
        "wm": wm,
        "wmDisplay": wm_display,
        "connected": connected,
        "wlMirrorAvailable": wl_mirror_available,
        "duplicateMethod": duplicate_method,
        "primary": primary,
        "external": external,
        "externals": externals,
        "connectedSummary": connected_summary,
        "activeMode": active_mode,
        "error": sel_err,
        "modes": modes,
    }


_MODE_META = {
    "pc-only": {"icon": "󰌢", "label": "PC Screen Only"},
    "duplicate": {"icon": "󰍺", "label": "Duplicate"},
    "extend": {"icon": "󰍹", "label": "Extend"},
    "second-only": {"icon": "󰹑", "label": "Second Screen Only"},
}


def _run_checked(argv: list[str]) -> str:
    res = _run_cmd(argv)
    if res.returncode != 0:
        detail = (res.stderr or res.stdout or "").strip() or f"Command failed ({res.returncode}): {' '.join(argv)}"
        return detail
    return ""


def _lua_quote(value: str) -> str:
    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def _hypr_apply_spec(
    output: str,
    *,
    disabled: bool = False,
    mirror: str | None = None,
) -> str:
    """Apply a Hyprland monitor rule via Lua hl.monitor, falling back to legacy keyword."""
    fields = [f"output = {_lua_quote(output)}"]
    if disabled:
        fields.append("disabled = true")
        fields.append('mirror = ""')
    else:
        fields.append("disabled = false")
        fields.append('mode = "preferred"')
        fields.append('position = "auto"')
        fields.append("scale = 1")
        fields.append(f"mirror = {_lua_quote(mirror or '')}")
    expr = "hl.monitor({ " + ", ".join(fields) + " })"

    res = _run_cmd(["hyprctl", "eval", expr])
    out = (res.stdout or "").strip()
    err = (res.stderr or "").strip()
    if res.returncode == 0 and out.lower() == "ok":
        return ""

    # Legacy Hyprland builds without Lua eval still accept `hyprctl keyword monitor`.
    if "unknown request" in out.lower() or "unknown request" in err.lower():
        if disabled:
            rule = f"{output},disable"
        elif mirror:
            rule = f"{output},preferred,auto,1,mirror,{mirror}"
        else:
            rule = f"{output},preferred,auto,1"
        legacy = _run_cmd(["hyprctl", "keyword", "monitor", rule])
        legacy_out = (legacy.stdout or "").strip()
        legacy_err = (legacy.stderr or "").strip()
        if legacy.returncode == 0 and legacy_out.lower() == "ok":
            return ""
        return legacy_err or legacy_out or f"hyprctl keyword monitor failed ({legacy.returncode})"

    return err or out or f"hyprctl eval failed ({res.returncode})"


def _apply_hyprland(mode: str, primary: dict[str, Any], external: dict[str, Any] | None) -> str:
    pri_name = primary["name"]
    pri_needs_enable = (not primary["enabled"]) or bool(primary["mirrorOf"])

    if mode == "pc-only":
        if pri_needs_enable:
            err = _hypr_apply_spec(pri_name)
            if err:
                return err
        if external is not None:
            return _hypr_apply_spec(external["name"], disabled=True)
        return ""

    assert external is not None
    ext_name = external["name"]

    if mode == "extend":
        if pri_needs_enable:
            err = _hypr_apply_spec(pri_name)
            if err:
                return err
        return _hypr_apply_spec(ext_name)

    if mode == "duplicate":
        if pri_needs_enable:
            err = _hypr_apply_spec(pri_name)
            if err:
                return err
        return _hypr_apply_spec(ext_name, mirror=pri_name)

    if mode == "second-only":
        # Enable the external monitor first so we never disable the sole active output.
        err = _hypr_apply_spec(ext_name)
        if err:
            return err
        return _hypr_apply_spec(pri_name, disabled=True)

    return f"Unsupported mode: {mode}"


def sync_awww_wallpaper(primary_name: str, external_name: str, settle: bool = False) -> None:
    """Copy the active awww image to a newly enabled output if it is showing blank black."""
    if not shutil.which("awww"):
        return
    if settle:
        time.sleep(0.25)
    res = _run_cmd(["awww", "query"])
    if res.returncode != 0:
        return
    primary_img = ""
    ext_displaying = ""
    for line in res.stdout.splitlines():
        match = re.match(r"^[^:]*:\s*([^:]+):.*currently displaying:\s*(.+)$", line.strip())
        if not match:
            continue
        out_name = match.group(1).strip()
        displaying = match.group(2).strip()
        if out_name == primary_name and displaying.startswith("image:"):
            primary_img = displaying[len("image:") :].strip()
        elif out_name == external_name:
            ext_displaying = displaying
    if primary_img and (not ext_displaying or ext_displaying.startswith("color:")) and Path(primary_img).is_file():
        subprocess.run(
            ["awww", "img", "-o", external_name, "--transition-type", "none", primary_img],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )


def _apply_niri(mode: str, primary: dict[str, Any], external: dict[str, Any] | None) -> str:
    pri_name = primary["name"]

    if mode == "pc-only":
        if not primary["enabled"]:
            err = _run_checked(["niri", "msg", "output", pri_name, "on"])
            if err:
                return err
        if external is not None and external["enabled"]:
            return _run_checked(["niri", "msg", "output", external["name"], "off"])
        return ""

    assert external is not None
    ext_name = external["name"]

    if mode == "extend":
        if not primary["enabled"]:
            err = _run_checked(["niri", "msg", "output", pri_name, "on"])
            if err:
                return err
        err = _run_checked(["niri", "msg", "output", ext_name, "on"])
        if err:
            return err
        return _run_checked(["niri", "msg", "output", ext_name, "position", "auto"])

    if mode == "second-only":
        # Turn the external display on before disabling primary so a failure leaves primary intact.
        err = _run_checked(["niri", "msg", "output", ext_name, "on"])
        if err:
            return err
        return _run_checked(["niri", "msg", "output", pri_name, "off"])

    if mode == "duplicate":
        turned_on = False
        if not primary["enabled"]:
            err = _run_checked(["niri", "msg", "output", pri_name, "on"])
            if err:
                return err
            turned_on = True
        if not external["enabled"]:
            err = _run_checked(["niri", "msg", "output", ext_name, "on"])
            if err:
                return err
            turned_on = True
        if turned_on:
            delay = float(os.environ.get("DISPLAY_SHARE_MIRROR_DELAY", "0.15"))
            if delay > 0:
                time.sleep(delay)
        return start_mirror(pri_name, ext_name, "niri")

    return f"Unsupported mode: {mode}"


def _apply_wlr_randr(wm: str, mode: str, primary: dict[str, Any], external: dict[str, Any] | None) -> str:
    pri_name = primary["name"]

    if mode == "pc-only":
        if external is None:
            return _run_checked(["wlr-randr", "--output", pri_name, "--on"])
        return _run_checked(
            ["wlr-randr", "--output", pri_name, "--on", "--output", external["name"], "--off"]
        )

    assert external is not None
    ext_name = external["name"]

    if mode == "extend":
        return _run_checked(
            [
                "wlr-randr",
                "--output",
                pri_name,
                "--on",
                "--output",
                ext_name,
                "--on",
                "--right-of",
                pri_name,
            ]
        )

    if mode == "second-only":
        return _run_checked(
            ["wlr-randr", "--output", ext_name, "--on", "--output", pri_name, "--off"]
        )

    if mode == "duplicate":
        both_already_on = primary["enabled"] and external["enabled"]
        err = _run_checked(
            [
                "wlr-randr",
                "--output",
                pri_name,
                "--on",
                "--output",
                ext_name,
                "--on",
                "--right-of",
                pri_name,
            ]
        )
        if err:
            return err
        if not both_already_on:
            delay = float(os.environ.get("DISPLAY_SHARE_MIRROR_DELAY", "0.15"))
            if delay > 0:
                time.sleep(delay)
        return start_mirror(pri_name, ext_name, wm)

    return f"Unsupported mode: {mode}"


def apply_mode(
    mode: str,
    requested_external: str | None = None,
    notify: bool = False,
    persist: bool = True,
) -> int:
    status = build_status(requested_external)
    if not status["ok"]:
        err = status["error"] or "Failed to inspect display outputs"
        print(err, file=sys.stderr)
        if notify:
            notify_error(err)
        return 1

    target_entry = next((m for m in status["modes"] if m["id"] == mode), None)
    if target_entry is None:
        err = f"Unknown display mode: {mode}"
        print(err, file=sys.stderr)
        if notify:
            notify_error(err)
        return 2

    if not target_entry["available"]:
        err = target_entry["reason"] or f"Mode '{mode}' is not available"
        print(err, file=sys.stderr)
        if notify:
            notify_error(err)
        return 1

    wm = status["wm"]
    primary = status["primary"]
    external = status["external"]
    assert primary is not None

    if wm != "hyprland" or mode != "duplicate":
        stop_mirror()

    if wm == "hyprland":
        err = _apply_hyprland(mode, primary, external)
    elif wm == "niri":
        err = _apply_niri(mode, primary, external)
    else:
        err = _apply_wlr_randr(wm, mode, primary, external)

    if err:
        print(err, file=sys.stderr)
        if notify:
            notify_error(err)
        return 1

    if persist:
        write_projection_state(mode, external["name"] if (external is not None and mode != "pc-only") else None)

    if external is not None and mode in ("extend", "second-only"):
        needs_settle = (not external["enabled"]) or bool(external["mirrorOf"])
        sync_awww_wallpaper(primary["name"], external["name"], settle=needs_settle)

    return 0


def _fallback_primary(status: dict[str, Any], notify: bool = False) -> int:
    if not status.get("ok") or status.get("primary") is None:
        return 0
    if status.get("activeMode") == "pc-only":
        return 0
    return apply_mode("pc-only", notify=notify, persist=False)


def restore_saved_mode(notify: bool = False) -> int:
    """Restore the last applied projection mode on login, falling back safely to primary."""
    saved = read_projection_state()
    if saved is None:
        status = build_status(None)
        primary = status.get("primary")
        any_enabled = bool(primary and primary["enabled"]) or any(
            ext["enabled"] for ext in status.get("externals", [])
        )
        return 0 if any_enabled else _fallback_primary(status, notify=notify)

    mode = saved["mode"]
    requested_external = saved["external"] if mode != "pc-only" else None
    status = build_status(requested_external)

    # Re-evaluate against any connected external if the previously saved port is absent.
    if requested_external and not status["ok"]:
        requested_external = None
        status = build_status(None)

    if not status["ok"] or status["primary"] is None:
        return 0

    target_entry = next((m for m in status["modes"] if m["id"] == mode), None)
    if target_entry is None or not target_entry["available"]:
        return _fallback_primary(status, notify=notify)

    if status["activeMode"] == mode:
        return 0

    rc = apply_mode(mode, requested_external=requested_external, notify=notify, persist=False)
    if rc != 0 and mode != "pc-only":
        return _fallback_primary(build_status(None), notify=notify)
    return rc


def rollback_pc_only(notify: bool = False) -> int:
    """Safely restore PC Screen Only from any shell or separate TTY."""
    attach_session_env_for_rollback()
    stop_mirror()

    wm = detect_wm()
    wm_display = "Wayland" if wm == "wayland" else display_name(wm)
    outputs, query_err = query_outputs(wm)
    if query_err:
        err = f"Rollback failed on {wm_display}: {query_err}"
        print(err, file=sys.stderr)
        if notify:
            notify_error(err)
        return 1

    primary, _external, externals, _ = select_displays(outputs)
    if primary is None:
        err = f"Rollback failed on {wm_display}: no display outputs found"
        print(err, file=sys.stderr)
        if notify:
            notify_error(err)
        return 1

    pri_name = primary["name"]
    if wm == "hyprland":
        err = _hypr_apply_spec(pri_name, disabled=False)
        if not err:
            for ext in externals:
                err = _hypr_apply_spec(ext["name"], disabled=True)
                if err:
                    break
    elif wm == "niri":
        err = _run_checked(["niri", "msg", "output", pri_name, "on"])
        if not err:
            for ext in externals:
                if ext["enabled"]:
                    err = _run_checked(["niri", "msg", "output", ext["name"], "off"])
                    if err:
                        break
    else:
        cmd = ["wlr-randr", "--output", pri_name, "--on"]
        for ext in externals:
            cmd.extend(["--output", ext["name"], "--off"])
        err = _run_checked(cmd)

    if err:
        print(err, file=sys.stderr)
        if notify:
            notify_error(err)
        return 1

    write_projection_state("pc-only", None)
    print(f"Rolled back to PC Screen Only ({pri_name}) on {wm_display}")
    return 0


def print_plain_status(status: dict[str, Any]) -> None:
    print(f"WM: {status['wmDisplay']} ({status['wm']})")
    print(f"Displays: {status['connectedSummary']}")
    if status["activeMode"]:
        print(f"Active Mode: {status['activeMode']}")
    if status["error"]:
        print(f"Error: {status['error']}")
    for mode in status["modes"]:
        state = "active" if mode["active"] else ("available" if mode["available"] else "unavailable")
        extra = f" - {mode['reason']}" if mode["reason"] else f" ({mode['secondary']})"
        print(f"  {mode['id']}: [{state}]{extra}")


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(prog="display_share_ctl.py")
    sub = parser.add_subparsers(dest="command", required=True)

    p_status = sub.add_parser("status", help="Inspect connected displays and available modes")
    p_status.add_argument("--json", action="store_true", help="Output JSON")
    p_status.add_argument("--external", default=None, help="Select specific external output name")

    p_apply = sub.add_parser("apply", help="Apply a display projection mode")
    p_apply.add_argument("mode", choices=MODE_ORDER, help="Target projection mode")
    p_apply.add_argument("--external", default=None, help="Select specific external output name")
    p_apply.add_argument("--notify", action="store_true", help="Send desktop notification on error")

    p_rollback = sub.add_parser("rollback", help="Safely restore PC Screen Only (works from another TTY)")
    p_rollback.add_argument("--notify", action="store_true", help="Send desktop notification on error")

    p_restore = sub.add_parser("restore", help="Restore saved display projection mode with primary fallback")
    p_restore.add_argument("--notify", action="store_true", help="Send desktop notification on error")

    sub.add_parser("stop-mirror", help="Stop any managed wl-mirror process")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    if args.command == "status":
        status = build_status(args.external)
        if args.json:
            print(json.dumps(status, ensure_ascii=False))
        else:
            print_plain_status(status)
        return 0 if status["ok"] else 1
    if args.command == "apply":
        return apply_mode(args.mode, requested_external=args.external, notify=args.notify)
    if args.command == "rollback":
        return rollback_pc_only(notify=args.notify)
    if args.command == "restore":
        return restore_saved_mode(notify=args.notify)
    if args.command == "stop-mirror":
        stop_mirror()
        return 0
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
