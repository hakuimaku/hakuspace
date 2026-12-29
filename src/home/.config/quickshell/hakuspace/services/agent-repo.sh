#!/usr/bin/env bash
set -euo pipefail

action=$1
shift
export GIT_TERMINAL_PROMPT=0
url=https://github.com/hakuimaku/tensey-agent.git

fail() { echo "$*" >&2; exit 1; }

xdg_dir() {
    local var=$1 fallback=$2
    local base=${!var:-}
    if [[ "$base" == /* ]]; then
        printf '%s/tensey-agent\n' "$base"
    else
        printf '%s/%s/tensey-agent\n' "$HOME" "$fallback"
    fi
}

check_checkout() {
    [[ -d "$repo/.git" && ! -L "$repo" && ! -L "$repo/.git" ]] &&
        [[ $(git -C "$repo" remote get-url origin) == "$url" ]] &&
        [[ $(git -C "$repo" branch --show-current) == main ]] ||
        fail "Expected the Tensey Agent main checkout at $repo."
    local changes
    changes=$(git -C "$repo" status --porcelain --ignored)
    [[ -z "$changes" ]] || fail "Local files or changes found in $repo. Resolve them first."
}

stop_tensey_service() {
    if [[ -e "$repo/src/tensey_agent" && ! -L "$repo" ]]; then
        python3 -I -B "$repo/src/tensey_agent" --json stop >/dev/null 2>&1 || true
    fi
    if command -v systemctl >/dev/null 2>&1; then
        local props
        props=$(systemctl --user show tensey-agent.service --property=LoadState,Transient,Description 2>/dev/null || true)
        if grep -q '^Transient=yes$' <<<"$props" && grep -q '^Description=Tensey Agent ' <<<"$props"; then
            systemctl --user stop tensey-agent.service >/dev/null 2>&1 || true
        fi
    fi
}

remove_owned_dir() {
    local target=$1
    [[ -n "$target" && "$target" == /* && "$target" != "/" && "$target" != "$HOME" ]] || return 0
    if [[ -L "$target" ]]; then
        rm -f -- "$target"
    elif [[ -e "$target" ]]; then
        rm -rf -- "$target"
    fi
}

inspect_llm_targets() {
    python3 -I -B - "$@" <<'PY'
import json
import os
import sys
import tomllib
from pathlib import Path

repo = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 and sys.argv[1] else None
home = Path.home().resolve()

def xdg(var, fallback):
    raw = os.environ.get(var, "")
    base = Path(raw) if raw.startswith("/") else home / fallback
    return (base / "tensey-agent")

config_file = xdg("XDG_CONFIG_HOME", ".config") / "config.toml"
data_dir = xdg("XDG_DATA_HOME", ".local/share")

def protected_paths():
    paths = {
        Path("/"), home,
        Path("/bin"), Path("/sbin"), Path("/usr"), Path("/usr/bin"), Path("/usr/local"),
        Path("/usr/local/bin"), Path("/lib"), Path("/lib64"), Path("/etc"), Path("/var"),
        Path("/opt"), Path("/srv"), Path("/tmp"), Path("/boot"), Path("/dev"), Path("/proc"),
        Path("/sys"), Path("/root"), Path("/home"), Path("/mnt"), Path("/media"), Path("/run"),
    }
    for rel in (
        ".local", ".local/bin", ".local/share", ".local/state", ".config", ".cache",
        "bin", "Desktop", "Documents", "Downloads", "Music", "Pictures", "Public", "Templates", "Videos",
    ):
        paths.add((home / rel).resolve())
    for var in ("XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME", "XDG_RUNTIME_DIR"):
        raw = os.environ.get(var, "")
        if raw.startswith("/"):
            paths.add(Path(raw).resolve())
    return paths

PROTECTED = protected_paths()
UID = os.getuid()

def safe_user_dir(path: Path) -> bool:
    try:
        if path.is_symlink() or not path.is_dir():
            return False
        resolved = path.resolve()
        if resolved in PROTECTED or os.path.ismount(resolved):
            return False
        if resolved == home or home in resolved.parents:
            return False
        if repo is not None and (resolved == repo or repo in resolved.parents):
            return False
        st = resolved.stat()
        return st.st_uid == UID and os.access(resolved, os.W_OK)
    except OSError:
        return False

def safe_user_gguf(path: Path) -> bool:
    try:
        if path.is_symlink() or not path.is_file():
            return False
        if path.suffix.lower() != ".gguf":
            return False
        st = path.stat()
        return st.st_uid == UID and os.access(path.parent, os.W_OK)
    except OSError:
        return False

def resolve_entry(raw):
    if not isinstance(raw, str) or not raw.strip():
        return None
    try:
        p = Path(raw).expanduser()
        return p if p.is_absolute() else (data_dir / p)
    except RuntimeError:
        return None

targets = []
if config_file.is_file() and not config_file.is_symlink():
    try:
        cfg = tomllib.loads(config_file.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        cfg = {}
    model_path = resolve_entry(cfg.get("model", {}).get("path"))
    server_bin = resolve_entry(cfg.get("runtime", {}).get("server_bin"))

    if model_path is not None:
        model_dir = model_path.parent
        if safe_user_dir(model_dir):
            targets.append({"kind": "model_dir", "path": str(model_dir.resolve())})
        elif safe_user_gguf(model_path):
            targets.append({"kind": "model_file", "path": str(model_path.resolve())})

    if server_bin is not None:
        server_dir = server_bin.parent
        if safe_user_dir(server_dir):
            targets.append({"kind": "server_dir", "path": str(server_dir.resolve())})

# Deduplicate identical or nested directories while preserving order.
deduped = []
for item in targets:
    p = Path(item["path"])
    if any(p == Path(other["path"]) or Path(other["path"]) in p.parents for other in deduped if other["kind"] != "model_file"):
        continue
    deduped = [other for other in deduped if not (item["kind"] != "model_file" and p in Path(other["path"]).parents)]
    deduped.append(item)

print(json.dumps(deduped))
PY
}

filter_existing_targets() {
    python3 -I -B - "$@" <<'PY'
import json
import sys
from pathlib import Path

raw = sys.argv[1] if len(sys.argv) > 1 else "[]"
try:
    items = json.loads(raw)
except ValueError:
    items = []

existing = [item for item in items if isinstance(item, dict) and isinstance(item.get("path"), str) and Path(item["path"]).exists()]
print(json.dumps({"deleted": True, "llm_targets": existing}))
PY
}

delete_llm_targets() {
    python3 -I -B - "$@" <<'PY'
import os
import shutil
import sys
from pathlib import Path

home = Path.home().resolve()
UID = os.getuid()

def protected_paths():
    paths = {
        Path("/"), home,
        Path("/bin"), Path("/sbin"), Path("/usr"), Path("/usr/bin"), Path("/usr/local"),
        Path("/usr/local/bin"), Path("/lib"), Path("/lib64"), Path("/etc"), Path("/var"),
        Path("/opt"), Path("/srv"), Path("/tmp"), Path("/boot"), Path("/dev"), Path("/proc"),
        Path("/sys"), Path("/root"), Path("/home"), Path("/mnt"), Path("/media"), Path("/run"),
    }
    for rel in (
        ".local", ".local/bin", ".local/share", ".local/state", ".config", ".cache",
        "bin", "Desktop", "Documents", "Downloads", "Music", "Pictures", "Public", "Templates", "Videos",
    ):
        paths.add((home / rel).resolve())
    for var in ("XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME", "XDG_RUNTIME_DIR"):
        raw = os.environ.get(var, "")
        if raw.startswith("/"):
            paths.add(Path(raw).resolve())
    return paths

PROTECTED = protected_paths()

def looks_like_llm_dir(path: Path) -> bool:
    try:
        for entry in path.iterdir():
            name = entry.name.lower()
            if name.endswith(".gguf") or name == "llama-server" or name.startswith("libllama") or name.startswith("libggml"):
                return True
    except OSError:
        return False
    return False

targets = sys.argv[1:]
if not targets:
    print("No LLM targets provided.", file=sys.stderr)
    sys.exit(1)

removed = []
for raw in targets:
    p = Path(raw)
    if not p.is_absolute() or p.is_symlink():
        print(f"Refusing unsafe LLM target: {raw}", file=sys.stderr)
        sys.exit(1)
    if not p.exists():
        continue
    resolved = p.resolve()
    if resolved.is_dir():
        st = resolved.stat()
        if (resolved in PROTECTED or os.path.ismount(resolved)
                or resolved == home or home in resolved.parents
                or st.st_uid != UID or not os.access(resolved, os.W_OK)
                or not looks_like_llm_dir(resolved)):
            print(f"Refusing to remove protected or unrecognized directory: {resolved}", file=sys.stderr)
            sys.exit(1)
        shutil.rmtree(resolved)
        removed.append(str(resolved))
    elif resolved.is_file():
        st = resolved.stat()
        if resolved.suffix.lower() != ".gguf" or st.st_uid != UID or not os.access(resolved.parent, os.W_OK):
            print(f"Refusing to remove non-GGUF or unowned file: {resolved}", file=sys.stderr)
            sys.exit(1)
        resolved.unlink()
        removed.append(str(resolved))
    else:
        print(f"Unsupported LLM target: {resolved}", file=sys.stderr)
        sys.exit(1)

if removed:
    print("Deleted LLM files: " + ", ".join(removed))
else:
    print("LLM files were already removed.")
PY
}

check_llm_status() {
    python3 -I -B - <<'PY'
import json
import os
import tomllib
from pathlib import Path

home = Path.home().resolve()

def xdg(var, fallback):
    raw = os.environ.get(var, "")
    base = Path(raw) if raw.startswith("/") else home / fallback
    return base / "tensey-agent"

config_file = xdg("XDG_CONFIG_HOME", ".config") / "config.toml"
data_dir = xdg("XDG_DATA_HOME", ".local/share")

model_raw = "models/gemma-4-E2B-it-Q4_K_M.gguf"
server_raw = "bin/llama-server"

if config_file.is_file() and not config_file.is_symlink():
    try:
        cfg = tomllib.loads(config_file.read_text(encoding="utf-8"))
        if isinstance(cfg.get("model", {}).get("path"), str) and cfg["model"]["path"].strip():
            model_raw = cfg["model"]["path"].strip()
        if isinstance(cfg.get("runtime", {}).get("server_bin"), str) and cfg["runtime"]["server_bin"].strip():
            server_raw = cfg["runtime"]["server_bin"].strip()
    except (OSError, ValueError):
        pass

def resolve_entry(raw):
    p = Path(raw).expanduser()
    return p if p.is_absolute() else (data_dir / p)

model_path = resolve_entry(model_raw)
server_path = resolve_entry(server_raw)

def valid_gguf(p: Path) -> bool:
    try:
        if not p.is_file():
            return False
        with p.open("rb") as f:
            return f.read(4) == b"GGUF"
    except OSError:
        return False

def valid_server(p: Path) -> bool:
    try:
        if not p.is_file() or not os.access(p, os.X_OK):
            return False
        with p.open("rb") as f:
            return f.read(4) == b"\x7fELF"
    except OSError:
        return False

model_ok = valid_gguf(model_path)
server_ok = valid_server(server_path)
print(json.dumps({
    "model_exists": model_ok,
    "server_exists": server_ok,
    "ready": model_ok and server_ok,
    "model_path": str(model_path),
    "server_bin": str(server_path),
}))
PY
}

install_default_llm() {
    python3 -I -B - <<'PY'
import json
import os
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import time
import tomllib
from pathlib import Path

DEFAULT_SERVER_URL = os.environ.get(
    "TENSEY_LLM_SERVER_URL",
    "https://github.com/ggml-org/llama.cpp/releases/download/b12005/llama-b12005-bin-ubuntu-x64.tar.gz",
)
DEFAULT_MODEL_URL = os.environ.get(
    "TENSEY_LLM_MODEL_URL",
    "https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF/resolve/main/gemma-4-E2B-it-Q4_K_M.gguf",
)
DEFAULT_MODEL_REL = "models/gemma-4-E2B-it-Q4_K_M.gguf"
DEFAULT_SERVER_REL = "bin/llama-server"
EXPECTED_MODEL_BYTES = 3106738272
EXPECTED_SERVER_BYTES = 22860663
MIN_FREE_BYTES = int(os.environ.get("TENSEY_LLM_MIN_FREE_BYTES", str(3_500_000_000)))

home = Path.home().resolve()

def xdg(var, fallback):
    raw = os.environ.get(var, "")
    base = Path(raw) if raw.startswith("/") else home / fallback
    return base / "tensey-agent"

config_file = xdg("XDG_CONFIG_HOME", ".config") / "config.toml"
data_dir = xdg("XDG_DATA_HOME", ".local/share")
bin_dir = data_dir / "bin"
models_dir = data_dir / "models"
server_target = bin_dir / "llama-server"
model_target = models_dir / "gemma-4-E2B-it-Q4_K_M.gguf"

active_proc = None
cleanup_paths = []
cancelled = False

def emit(kind, stage, pct, message):
    print(json.dumps({"event": kind, "stage": stage, "percent": pct, "message": message}), flush=True)

def cleanup():
    for path in list(cleanup_paths):
        try:
            p = Path(path)
            if p.is_dir() and not p.is_symlink():
                shutil.rmtree(p, ignore_errors=True)
            elif p.exists() or p.is_symlink():
                p.unlink(missing_ok=True)
        except OSError:
            pass

def handle_signal(_signum, _frame):
    global cancelled
    cancelled = True
    if active_proc is not None and active_proc.poll() is None:
        try:
            active_proc.terminate()
            active_proc.wait(timeout=3)
        except Exception:
            try:
                active_proc.kill()
            except Exception:
                pass
    cleanup()
    print("LLM installation cancelled.", file=sys.stderr)
    sys.exit(130)

signal.signal(signal.SIGTERM, handle_signal)
signal.signal(signal.SIGINT, handle_signal)

if shutil.which("curl") is None:
    print("Missing required tool: curl.", file=sys.stderr)
    sys.exit(1)

def valid_gguf(p: Path) -> bool:
    try:
        if not p.is_file():
            return False
        with p.open("rb") as f:
            return f.read(4) == b"GGUF"
    except OSError:
        return False

def valid_server(p: Path) -> bool:
    try:
        if not p.is_file() or not os.access(p, os.X_OK):
            return False
        with p.open("rb") as f:
            return f.read(4) == b"\x7fELF"
    except OSError:
        return False

def format_size(num_bytes: int) -> str:
    if num_bytes >= 1_000_000_000:
        return f"{num_bytes / 1_000_000_000:.2f} GB"
    return f"{num_bytes / 1_000_000:.1f} MB"

def download_file(url: str, dest: Path, expected_bytes: int, stage: str, label: str):
    global active_proc
    part = dest.with_name(dest.name + ".part")
    cleanup_paths.append(part)
    dest.parent.mkdir(parents=True, exist_ok=True)
    if part.exists():
        part.unlink()
    emit("progress", stage, 0, f"Downloading {label}…")
    active_proc = subprocess.Popen(
        ["curl", "-fsSL", "--retry", "2", "--connect-timeout", "20", "-o", str(part), url],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
    )
    last_pct = -1
    last_emit = 0.0
    while active_proc.poll() is None:
        now = time.monotonic()
        if now - last_emit >= 0.35:
            size = part.stat().st_size if part.exists() else 0
            pct = min(99, int(size * 100 / expected_bytes)) if expected_bytes > 0 else 0
            if pct != last_pct or now - last_emit >= 1.0:
                detail = (
                    f"Downloading {label}… {pct}% ({format_size(size)} / {format_size(expected_bytes)})"
                    if expected_bytes > 0 else f"Downloading {label}… {format_size(size)}"
                )
                emit("progress", stage, pct, detail)
                last_pct = pct
                last_emit = now
        time.sleep(0.15)
    stderr_text = (active_proc.stderr.read() or "").strip() if active_proc.stderr else ""
    rc = active_proc.returncode
    active_proc = None
    if cancelled:
        sys.exit(130)
    if rc != 0:
        cleanup()
        print(stderr_text or f"Failed to download {label}.", file=sys.stderr)
        sys.exit(1)
    os.replace(part, dest)
    if part in cleanup_paths:
        cleanup_paths.remove(part)

def repair_missing_config_overrides():
    if not config_file.is_file() or config_file.is_symlink():
        return
    try:
        overrides = tomllib.loads(config_file.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return
    changed = False
    model_val = overrides.get("model", {}).get("path")
    if isinstance(model_val, str):
        p = Path(model_val).expanduser()
        resolved = p if p.is_absolute() else (data_dir / p)
        if not valid_gguf(resolved):
            overrides.setdefault("model", {})["path"] = DEFAULT_MODEL_REL
            changed = True
    server_val = overrides.get("runtime", {}).get("server_bin")
    if isinstance(server_val, str):
        p = Path(server_val).expanduser()
        resolved = p if p.is_absolute() else (data_dir / p)
        if not valid_server(resolved):
            overrides.setdefault("runtime", {})["server_bin"] = DEFAULT_SERVER_REL
            changed = True
    if not changed:
        return
    lines = []
    for section, values in overrides.items():
        if not isinstance(values, dict):
            continue
        lines.append(f"[{section}]")
        for key, value in values.items():
            lines.append(f"{key} = {json.dumps(value, ensure_ascii=False)}")
        lines.append("")
    tmp = config_file.with_name(config_file.name + ".tmp")
    tmp.write_text("\n".join(lines), encoding="utf-8")
    os.replace(tmp, config_file)

try:
    data_dir.mkdir(parents=True, exist_ok=True)
    need_server = not valid_server(server_target)
    need_model = not valid_gguf(model_target)
    if need_model:
        free_bytes = shutil.disk_usage(data_dir).free
        if free_bytes < MIN_FREE_BYTES:
            print(
                f"Not enough free disk space in {data_dir} "
                f"({format_size(free_bytes)} free, need at least {format_size(MIN_FREE_BYTES)}).",
                file=sys.stderr,
            )
            sys.exit(1)

    if need_server:
        stage_root = Path(tempfile.mkdtemp(prefix="llama-install.", dir=data_dir))
        cleanup_paths.append(stage_root)
        archive = stage_root / "llama.tar.gz"
        download_file(DEFAULT_SERVER_URL, archive, EXPECTED_SERVER_BYTES, "server", "llama-server (b12005)")
        emit("progress", "server", 100, "Extracting llama-server…")
        extracted = stage_root / "bin"
        extracted.mkdir(mode=0o755)
        with tarfile.open(archive, "r:gz") as tf:
            for member in tf.getmembers():
                parts = Path(member.name).parts
                if len(parts) < 2:
                    continue
                rel = Path(*parts[1:])
                if rel.is_absolute() or ".." in rel.parts:
                    raise RuntimeError("Unsafe path in llama.cpp archive")
                dest_member = (extracted / rel).resolve()
                if extracted.resolve() not in dest_member.parents and dest_member != extracted.resolve():
                    raise RuntimeError("Unsafe extraction target in llama.cpp archive")
                if member.isdir():
                    dest_member.mkdir(parents=True, exist_ok=True)
                elif member.isfile():
                    dest_member.parent.mkdir(parents=True, exist_ok=True)
                    src_f = tf.extractfile(member)
                    if src_f is not None:
                        with src_f, dest_member.open("wb") as out_f:
                            shutil.copyfileobj(src_f, out_f)
                        os.chmod(dest_member, member.mode & 0o777)
                elif member.issym():
                    if Path(member.linkname).is_absolute() or ".." in Path(member.linkname).parts:
                        continue
                    dest_member.parent.mkdir(parents=True, exist_ok=True)
                    if dest_member.exists() or dest_member.is_symlink():
                        dest_member.unlink()
                    os.symlink(member.linkname, dest_member)
        candidate = extracted / "llama-server"
        if not valid_server(candidate):
            raise RuntimeError("Downloaded archive did not contain a valid llama-server executable.")
        if bin_dir.is_symlink():
            bin_dir.unlink()
        elif bin_dir.exists():
            shutil.rmtree(bin_dir)
        os.replace(extracted, bin_dir)
        shutil.rmtree(stage_root, ignore_errors=True)
        if stage_root in cleanup_paths:
            cleanup_paths.remove(stage_root)
    else:
        emit("progress", "server", 100, "llama-server already installed.")

    if need_model:
        models_dir.mkdir(parents=True, exist_ok=True)
        download_file(DEFAULT_MODEL_URL, model_target, EXPECTED_MODEL_BYTES, "model", "Gemma 4 E2B")
        if not valid_gguf(model_target):
            model_target.unlink(missing_ok=True)
            raise RuntimeError("Downloaded model failed GGUF header verification.")
    else:
        emit("progress", "model", 100, "Default Gemma 4 E2B model already installed.")

    repair_missing_config_overrides()
    emit("done", "done", 100, "Default LLM installed (Gemma 4 E2B + llama-server b12005).")
except Exception as exc:
    cleanup()
    print(str(exc), file=sys.stderr)
    sys.exit(1)
PY
}

case "$action" in
    clone)
        repo=$1
        [[ ! -L "$repo" ]] || fail "Refusing to clone into a symlink."
        git clone --branch main -- "$url" "$repo"
        ;;
    update)
        repo=$1
        check_checkout
        git -C "$repo" pull --ff-only origin main || exit 20
        ;;
    reclone)
        repo=$1
        check_checkout
        stage=$(mktemp -d "$repo.tmp.XXXXXXXX")
        trap 'rm -rf -- "$stage/new"; rmdir "$stage" 2>/dev/null || true' EXIT
        git clone --branch main -- "$url" "$stage/new"
        python3 -I -B "$stage/new/src/tensey_agent" config schema >/dev/null ||
            fail "The new source cannot run yet. Kept the current checkout."
        check_checkout
        # Preserve local commits, branches and stashes even in a clean working tree.
        mv -T -- "$repo" "$stage/previous"
        if ! mv -T -- "$stage/new" "$repo"; then
            mv -T -- "$stage/previous" "$repo"
            exit 1
        fi
        echo "Previous checkout saved in $stage/previous"
        ;;
    delete)
        repo=$1
        [[ "$(basename -- "$repo")" == "tensey-agent" ]] || fail "Unexpected checkout path."
        llm_targets=$(inspect_llm_targets "$repo")
        stop_tensey_service
        remove_owned_dir "$repo"
        shopt -s nullglob
        for tmpdir in "$repo".tmp.*; do
            remove_owned_dir "$tmpdir"
        done
        shopt -u nullglob
        remove_owned_dir "$(xdg_dir XDG_CONFIG_HOME .config)"
        remove_owned_dir "$(xdg_dir XDG_DATA_HOME .local/share)"
        remove_owned_dir "$(xdg_dir XDG_STATE_HOME .local/state)"
        remove_owned_dir "$(xdg_dir XDG_CACHE_HOME .cache)"
        if [[ "${XDG_RUNTIME_DIR:-}" == /* ]]; then
            remove_owned_dir "${XDG_RUNTIME_DIR}/tensey-agent"
        fi
        filter_existing_targets "$llm_targets"
        ;;
    delete-llm)
        delete_llm_targets "$@"
        ;;
    check-llm)
        check_llm_status
        ;;
    install-llm)
        install_default_llm
        ;;
    *) fail "Unknown checkout action." ;;
esac
