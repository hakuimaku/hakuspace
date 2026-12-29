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
    *) fail "Unknown checkout action." ;;
esac
