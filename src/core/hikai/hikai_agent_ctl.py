#!/usr/bin/env python3
# HAKU-DESC: Manages the isolated Tensey checkout, launcher wrapper, environment settings and Agent metrics.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"agent","interface":"hikai_agent_ctl.py"}
# HAKU-TAGS: tensey, model, settings
"""Manage HakuSpace's isolated Tensey repository and ~/.config/tensey/.env."""
import copy
import errno
import fcntl
import json
import os
import re
import secrets
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from hikai_settings_ctl import open_parent, replace_file

DEFAULT_REPO_PATH = "~/.local/share/hakuspace/tensey"
DEFAULT_REPO_URL = "https://github.com/hakuimaku/tensey.git"
WRAPPER_MARKER = "# Managed by HakuSpace Agent (hikai_agent_ctl.py)"

LEGACY_MODEL_SELECTORS = {"1.5b": "fast", "3b": "balanced", "7b": "power"}
VALID_LEVELS = ("low", "medium", "high")
MODEL_SELECTOR_RE = re.compile(r"[a-z0-9][a-z0-9.-]*")

MODEL_METADATA_PROBE = """
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path.cwd()))
if Path("tensey/models.py").is_file():
    from tensey.models import MODELS
    print(json.dumps([
        {"id": model_id, "filename": spec.filename, "aliases": list(spec.aliases)}
        for model_id, spec in MODELS.items()
    ]))
else:
    from tensey.config import MODEL_FILES
    print(json.dumps([
        {"id": model_id, "filename": filename, "aliases": []}
        for model_id, filename in MODEL_FILES.items()
    ]))
"""

GPU_LAYER_ENV_KEYS = {
    "gpuLayers": "TENSEY_GPU_LAYERS",
    "fastGpuLayers": "TENSEY_FAST_GPU_LAYERS",
    "balancedGpuLayers": "TENSEY_BALANCED_GPU_LAYERS",
    "powerGpuLayers": "TENSEY_POWER_GPU_LAYERS",
}

ENV_DEFAULTS = {
    "storageDir": "",
    "model": "3b",
    "level": "medium",
    "llamaServer": "",
    "port": 8089,
    "maxTempC": 82,
    "minAvailRamMb": 3072,
    "threads": 0,
    "gpuLayers": "0",
    "fastGpuLayers": None,
    "balancedGpuLayers": None,
    "powerGpuLayers": None,
}

ENV_KEY_MAP = {
    "storageDir": "TENSEY_STORAGE_DIR",
    "model": "TENSEY_MODEL",
    "level": "TENSEY_LEVEL",
    "llamaServer": "TENSEY_LLAMA_SERVER",
    "port": "TENSEY_PORT",
    "maxTempC": "TENSEY_MAX_TEMP_C",
    "minAvailRamMb": "TENSEY_MIN_AVAIL_RAM_MB",
    "threads": "TENSEY_THREADS",
    **GPU_LAYER_ENV_KEYS,
}

ENV_LINE_RE = re.compile(r"^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=(.*)$")
GIT_PROGRESS_RE = re.compile(
    r"^(?:remote:\s*)?(Counting objects|Compressing objects|Receiving objects|Resolving deltas|Updating files):\s*(\d+)%"
)
GIT_PROGRESS_WEIGHTS = {
    "Counting objects": (0.0, 5.0),
    "Compressing objects": (5.0, 15.0),
    "Receiving objects": (15.0, 80.0),
    "Resolving deltas": (80.0, 92.0),
    "Updating files": (92.0, 98.0),
}
FORBIDDEN_REPO_TARGETS = frozenset({"/", "/bin", "/boot", "/dev", "/etc", "/lib", "/lib64", "/opt", "/proc", "/root", "/run", "/sbin", "/sys", "/tmp", "/usr", "/var"})


def agent_config_path() -> Path:
    return Path(os.path.abspath(os.environ.get("HAKUSPACE_AGENT_SETTINGS_FILE") or (Path.home() / "hakucfg/hikai/hikai-agent.json")))


def tensey_env_path() -> Path:
    override = os.environ.get("HAKUSPACE_TENSEY_ENV_FILE")
    if override:
        return Path(os.path.abspath(override))
    xdg_config = Path(os.environ.get("XDG_CONFIG_HOME") or (Path.home() / ".config"))
    return xdg_config / "tensey" / ".env"


def wrapper_path() -> Path:
    override = os.environ.get("HAKUSPACE_TENSEY_WRAPPER_FILE")
    if override:
        return Path(os.path.abspath(override))
    bin_dir = Path(os.environ.get("HAKU_BIN_DIR") or (Path.home() / ".local" / "bin"))
    return bin_dir / "tensey"


def default_tensey_storage_dir() -> Path:
    xdg_data = Path(os.environ.get("XDG_DATA_HOME") or (Path.home() / ".local" / "share"))
    return xdg_data / "tensey"


def default_repo_url() -> str:
    return (os.environ.get("HAKU_TENSEY_REPO_URL") or "").strip() or DEFAULT_REPO_URL


def lock_dir() -> Path:
    override = os.environ.get("HAKUSPACE_AGENT_LOCK_DIR")
    if override:
        return Path(os.path.abspath(override))
    xdg_runtime = os.environ.get("XDG_RUNTIME_DIR")
    if xdg_runtime and os.path.isdir(xdg_runtime) and os.access(xdg_runtime, os.W_OK):
        return Path(xdg_runtime) / "hakuspace"
    return Path(f"/tmp/hakuspace-{os.getuid()}")


def acquire_lock(name: str, non_blocking: bool = False):
    directory = lock_dir()
    directory.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(directory, 0o700)
    except OSError:
        pass
    path = directory / name
    fd = os.open(str(path), os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    stream = os.fdopen(fd, "r+")
    info = os.fstat(stream.fileno())
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
        stream.close()
        raise ValueError(f"unsafe lock file: {path}")
    flags = fcntl.LOCK_EX | (fcntl.LOCK_NB if non_blocking else 0)
    try:
        fcntl.flock(stream.fileno(), flags)
    except OSError as exc:
        stream.close()
        if exc.errno in (errno.EAGAIN, errno.EACCES):
            raise RuntimeError("Another Tensey repository operation is already in progress.") from exc
        raise
    return stream


def expand_user_path(raw: str) -> Path:
    """Expand leading ~, $HOME, or ${HOME} without evaluating arbitrary shell expressions."""
    text = str(raw or "").strip()
    if not text:
        raise ValueError("path cannot be empty")
    if any(ch in text for ch in "\r\n\0"):
        raise ValueError("path contains control characters")
    home = str(Path.home())
    for prefix in ("~", "$HOME", "${HOME}"):
        if text == prefix or text.startswith(prefix + "/"):
            text = home + text[len(prefix):]
            break
    return Path(os.path.abspath(text))


def display_home_path(path: Path) -> str:
    home = str(Path.home())
    raw = os.path.abspath(str(path))
    if raw == home:
        return "~"
    if raw.startswith(home + "/"):
        return "~" + raw[len(home):]
    return raw


def validate_repo_target(raw: str) -> Path:
    resolved = expand_user_path(raw)
    real_str = os.path.realpath(str(resolved))
    home_real = os.path.realpath(str(Path.home()))
    if real_str in FORBIDDEN_REPO_TARGETS or real_str == home_real:
        raise ValueError(f"Refusing to use protected directory as Tensey repo path: {resolved}")
    if len(Path(real_str).parts) < 3:
        raise ValueError(f"Tensey repo path must be inside a subdirectory, not: {resolved}")
    return resolved


def is_valid_tensey_repo(path: Path) -> bool:
    return (path / "tensey" / "cli.py").is_file() and (path / "tensey" / "__init__.py").is_file()


def read_agent_config() -> dict:
    cfg = {"version": 1, "repoPath": DEFAULT_REPO_PATH, "repoUrl": default_repo_url()}
    path = agent_config_path()
    try:
        parent = open_parent(path, False)
    except FileNotFoundError:
        return cfg
    try:
        try:
            fd = os.open(path.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
        except FileNotFoundError:
            return cfg
        with os.fdopen(fd, "r", encoding="utf-8") as stream:
            info = os.fstat(stream.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
                raise ValueError("agent settings must be a regular file owned by the current user")
            data = json.load(stream)
            if not isinstance(data, dict) or data.get("version") != 1:
                raise ValueError("invalid agent settings schema")
            repo_path = data.get("repoPath")
            if isinstance(repo_path, str) and repo_path.strip():
                validate_repo_target(repo_path)
                cfg["repoPath"] = repo_path.strip()
            repo_url = data.get("repoUrl")
            if isinstance(repo_url, str) and repo_url.strip() and not any(ch in repo_url for ch in "\r\n\0"):
                cfg["repoUrl"] = repo_url.strip()
            return cfg
    finally:
        os.close(parent)


def write_agent_config(cfg: dict) -> None:
    path = agent_config_path()
    parent = open_parent(path, True)
    try:
        payload = {
            "version": 1,
            "repoPath": str(cfg["repoPath"]),
            "repoUrl": str(cfg.get("repoUrl") or default_repo_url()),
        }
        replace_file(parent, path.name, payload, 0o600)
    finally:
        os.close(parent)


def parse_env_file(path: Path) -> dict:
    if not path.is_file():
        return {}
    lines = path.read_text(encoding="utf-8").splitlines()
    values = {}
    for raw_line in lines:
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        match = ENV_LINE_RE.match(raw_line)
        if not match:
            continue
        key, val = match.group(1), match.group(2).strip()
        if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"'):
            val = val[1:-1]
        values[key] = val
    return values


def _parse_int(raw, default: int, low: int, high: int) -> int:
    if raw is None or str(raw).strip() == "":
        return default
    try:
        num = int(round(float(str(raw).strip())))
    except ValueError:
        return default
    return max(low, min(high, num))


def read_env_values() -> dict:
    raw = parse_env_file(tensey_env_path())
    model = raw.get("TENSEY_MODEL", "").strip() or ENV_DEFAULTS["model"]
    level = raw.get("TENSEY_LEVEL", ENV_DEFAULTS["level"]).strip()
    if level not in VALID_LEVELS:
        level = ENV_DEFAULTS["level"]
    return {
        "storageDir": raw.get("TENSEY_STORAGE_DIR", "").strip(),
        "model": model,
        "level": level,
        "llamaServer": raw.get("TENSEY_LLAMA_SERVER", "").strip(),
        "port": _parse_int(raw.get("TENSEY_PORT"), ENV_DEFAULTS["port"], 1024, 65535),
        "maxTempC": _parse_int(raw.get("TENSEY_MAX_TEMP_C"), ENV_DEFAULTS["maxTempC"], 50, 100),
        "minAvailRamMb": _parse_int(raw.get("TENSEY_MIN_AVAIL_RAM_MB"), ENV_DEFAULTS["minAvailRamMb"], 512, 65536),
        "threads": _parse_int(raw.get("TENSEY_THREADS"), ENV_DEFAULTS["threads"], 0, 128),
        **{key: raw.get(env_key, ENV_DEFAULTS[key]) for key, env_key in GPU_LAYER_ENV_KEYS.items()},
    }


def validate_env_patch(patch: dict, model_registry: dict) -> dict:
    if type(patch) is not dict or set(patch) - set(ENV_DEFAULTS):
        raise ValueError("env: unknown fields or invalid object")
    clean = {}
    for key, value in patch.items():
        if key in ("storageDir", "llamaServer"):
            if type(value) is not str or any(ch in value for ch in "\r\n\0"):
                raise ValueError(f"env.{key}: must be a single-line string")
            trimmed = value.strip()
            if "'" in trimmed and '"' in trimmed:
                raise ValueError(f"env.{key}: cannot contain both single and double quotes")
            # Tensey reads Path(env_val) without expanduser(), so persist absolute expanded paths.
            clean[key] = str(expand_user_path(trimmed)) if trimmed else ""
        elif key == "model":
            if not isinstance(value, str):
                raise ValueError("env.model: invalid model")
            resolved = resolve_model_selector(value, model_registry)
            if model_registry["models"]:
                if not resolved:
                    raise ValueError("env.model: model is not supported by the selected Tensey checkout")
            elif value not in LEGACY_MODEL_SELECTORS and value not in LEGACY_MODEL_SELECTORS.values():
                raise ValueError("env.model: invalid model while Tensey model metadata is unavailable")
            clean[key] = resolved if model_registry["status"] == "legacy" else value
        elif key == "level":
            if type(value) is not str or value not in VALID_LEVELS:
                raise ValueError("env.level: invalid level")
            clean[key] = value
        elif key == "port":
            if type(value) is not int or not (1024 <= value <= 65535):
                raise ValueError("env.port: must be an integer between 1024 and 65535")
            clean[key] = value
        elif key == "maxTempC":
            if type(value) is not int or not (50 <= value <= 100):
                raise ValueError("env.maxTempC: must be an integer between 50 and 100")
            clean[key] = value
        elif key == "minAvailRamMb":
            if type(value) is not int or not (512 <= value <= 65536):
                raise ValueError("env.minAvailRamMb: must be an integer between 512 and 65536")
            clean[key] = value
        elif key == "threads":
            if type(value) is not int or not (0 <= value <= 128):
                raise ValueError("env.threads: must be an integer between 0 and 128")
            clean[key] = value
        elif key in GPU_LAYER_ENV_KEYS:
            if value is None and ENV_DEFAULTS[key] is None:
                clean[key] = None
            elif type(value) is str and re.fullmatch(r"[0-9]+", value):
                clean[key] = value
            else:
                raise ValueError(f"{GPU_LAYER_ENV_KEYS[key]}: must be a non-negative integer")
    return clean


def format_env_value(value: str) -> str:
    if any(ch in value for ch in (" ", "\t", "#", "=")):
        quote = "'" if '"' in value else '"'
        return f"{quote}{value}{quote}"
    return value


def write_env_updates(patch: dict) -> None:
    """Atomically update managed keys in ~/.config/tensey/.env while preserving comments and other keys."""
    path = tensey_env_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() or path.is_symlink():
        st = os.lstat(path)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid():
            raise ValueError(f"Refusing to modify unsafe .env file: {path}")
        existing_lines = path.read_text(encoding="utf-8").splitlines()
    else:
        existing_lines = [
            "# Managed by HakuSpace Agent & Tensey",
            "# CLI flags and process environment variables take precedence.",
        ]

    # Map each patched setting to either a formatted string value or None (unset/default).
    desired = {}
    for key, val in patch.items():
        env_key = ENV_KEY_MAP[key]
        if key in ("storageDir", "llamaServer"):
            desired[env_key] = str(val) if val else None
        elif key == "threads":
            desired[env_key] = str(val) if val > 0 else None
        elif key in GPU_LAYER_ENV_KEYS:
            desired[env_key] = val
        elif key == "maxTempC":
            desired[env_key] = f"{float(val):.1f}"
        else:
            desired[env_key] = str(val)

    output_lines = []
    seen = set()
    for line in existing_lines:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            output_lines.append(line)
            continue
        match = ENV_LINE_RE.match(line)
        if not match or match.group(1) not in desired:
            output_lines.append(line)
            continue
        env_key = match.group(1)
        new_val = desired[env_key]
        if new_val is None:
            # Drop the assignment to let Tensey resolve its fallback.
            seen.add(env_key)
            continue
        if env_key in seen:
            continue
        output_lines.append(f"{env_key}={format_env_value(new_val)}")
        seen.add(env_key)

    for env_key, new_val in desired.items():
        if env_key not in seen and new_val is not None:
            output_lines.append(f"{env_key}={format_env_value(new_val)}")

    content = "\n".join(output_lines).rstrip("\n") + "\n"
    fd, tmp_name = tempfile.mkstemp(prefix=".tensey-env-", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            os.fchmod(stream.fileno(), 0o600)
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(tmp_name, str(path))
        dir_fd = os.open(str(path.parent), os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(dir_fd)
        finally:
            os.close(dir_fd)
    finally:
        if os.path.exists(tmp_name):
            try:
                os.unlink(tmp_name)
            except OSError:
                pass


def is_managed_wrapper(path: Path) -> bool:
    if not path.exists() or path.is_symlink():
        return False
    st = os.lstat(path)
    if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid() or st.st_size > 4096:
        return False
    try:
        text = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        return False
    return WRAPPER_MARKER in text or ("PYTHONPATH=" in text and "exec python3 -m tensey" in text)


def sync_wrapper(repo_dir: Path) -> tuple[bool, str]:
    target = wrapper_path()
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists() or target.is_symlink():
        if not is_managed_wrapper(target):
            return False, f"Existing {target} is not managed by HakuSpace; leaving it untouched."
    quoted_repo = shlex.quote(str(repo_dir))
    script = (
        "#!/usr/bin/env bash\n"
        f"{WRAPPER_MARKER}\n"
        f'PYTHONPATH={quoted_repo}"${{PYTHONPATH:+:$PYTHONPATH}}" exec python3 -m tensey "$@"\n'
    )
    fd, tmp_name = tempfile.mkstemp(prefix=".tensey-bin-", dir=str(target.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            os.fchmod(stream.fileno(), 0o755)
            stream.write(script)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(tmp_name, str(target))
        dir_fd = os.open(str(target.parent), os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(dir_fd)
        finally:
            os.close(dir_fd)
    finally:
        if os.path.exists(tmp_name):
            try:
                os.unlink(tmp_name)
            except OSError:
                pass
    return True, ""


def wrapper_matches(repo_dir: Path) -> tuple[bool, str]:
    target = wrapper_path()
    if not target.exists() and not target.is_symlink():
        return False, ""
    if not is_managed_wrapper(target):
        return False, f"Existing {target} is not managed by HakuSpace."
    try:
        text = target.read_text(encoding="utf-8")
    except OSError:
        return False, ""
    expected_q = shlex.quote(str(repo_dir))
    expected_plain = f'"{repo_dir}'
    if f"PYTHONPATH={expected_q}" in text or f"PYTHONPATH={expected_plain}" in text:
        return True, ""
    return False, f"{target} points to a different Tensey path."


def inspect_repo_status(cfg: dict) -> dict:
    repo_dir = expand_user_path(cfg["repoPath"])
    installed = is_valid_tensey_repo(repo_dir)
    is_git = (repo_dir / ".git").exists()
    branch = ""
    commit = ""
    if is_git:
        try:
            res_branch = subprocess.run(
                ["git", "-C", str(repo_dir), "rev-parse", "--abbrev-ref", "HEAD"],
                capture_output=True, text=True, timeout=5, check=False,
            )
            if res_branch.returncode == 0:
                branch = res_branch.stdout.strip()
            res_commit = subprocess.run(
                ["git", "-C", str(repo_dir), "rev-parse", "--short", "HEAD"],
                capture_output=True, text=True, timeout=5, check=False,
            )
            if res_commit.returncode == 0:
                commit = res_commit.stdout.strip()
        except (OSError, subprocess.SubprocessError):
            pass
    synced, warn = wrapper_matches(repo_dir) if installed else (False, "")
    if repo_dir.exists() and not installed:
        if any(repo_dir.iterdir()) if repo_dir.is_dir() else True:
            warn = f"{repo_dir} exists but is not a valid Tensey repository."
    return {
        "path": str(repo_dir),
        "displayPath": display_home_path(repo_dir),
        "url": cfg["repoUrl"],
        "installed": installed,
        "isGitRepo": is_git,
        "branch": branch,
        "commit": commit,
        "wrapperPath": str(wrapper_path()),
        "wrapperSynced": synced,
        "warning": warn,
    }


def inspect_model_registry(repo_dir: Path) -> dict:
    if not is_valid_tensey_repo(repo_dir):
        return {"status": "not_installed", "models": [], "warning": "Tensey is not installed. Model discovery is unavailable."}

    canonical = (repo_dir / "tensey" / "models.py").is_file()
    try:
        result = subprocess.run(
            [sys.executable, "-I", "-B", "-c", MODEL_METADATA_PROBE],
            cwd=repo_dir, capture_output=True, encoding="utf-8", check=True, timeout=5,
        )
    except (OSError, UnicodeError, subprocess.SubprocessError):
        return {"status": "unavailable", "models": [], "warning": "Could not read the selected Tensey checkout's model metadata."}

    try:
        models = json.loads(result.stdout)
        if not isinstance(models, list) or not models:
            raise ValueError("Empty model metadata")
        selectors = set()
        for model in models:
            model_id, filename, aliases = model["id"], model["filename"], model["aliases"]
            if (not isinstance(filename, str) or Path(filename).name != filename
                    or any(ch in filename for ch in ("\\", "\r", "\n", "\0"))
                    or not filename.lower().endswith(".gguf") or not isinstance(aliases, list)):
                raise ValueError("Invalid model metadata")
            if not canonical and model_id in LEGACY_MODEL_SELECTORS:
                aliases.append(LEGACY_MODEL_SELECTORS[model_id])
            for selector in [model_id, *aliases]:
                if not isinstance(selector, str) or not MODEL_SELECTOR_RE.fullmatch(selector) or selector in selectors:
                    raise ValueError("Invalid or duplicate model selector")
                selectors.add(selector)
    except (ValueError, KeyError, TypeError):
        return {"status": "malformed", "models": [], "warning": "The selected Tensey checkout returned invalid model metadata."}
    return {"status": "canonical" if canonical else "legacy", "models": models, "warning": ""}


def resolve_model_selector(selector: str, registry: dict) -> str:
    return next((model["id"] for model in registry["models"]
                 if selector == model["id"] or selector in model["aliases"]), "")


def inspect_storage_status(env_values: dict, registry: dict) -> dict:
    configured = env_values["storageDir"]
    using_default = not bool(configured)
    if using_default:
        effective = default_tensey_storage_dir()
    else:
        effective = expand_user_path(configured)

    exists = effective.exists()
    is_dir = effective.is_dir()
    readable = is_dir and os.access(effective, os.R_OK | os.X_OK)

    models_found = []
    if readable:
        models_dir = effective / "models"
        for model in registry["models"]:
            if (models_dir / model["filename"]).is_file():
                models_found.append(model["id"])

    configured_server = env_values["llamaServer"]
    local_server = effective / "llama.cpp" / "build" / "bin" / "llama-server"
    server_warning = ""
    if configured_server:
        server_path = expand_user_path(configured_server)
        server_exists = server_path.is_file() and os.access(server_path, os.X_OK)
        if not server_exists:
            server_warning = f"Configured llama-server not found or not executable: {server_path}"
    elif local_server.is_file() and os.access(local_server, os.X_OK):
        server_path = local_server
        server_exists = True
    elif found_which := shutil.which("llama-server"):
        server_path = Path(found_which)
        server_exists = True
    else:
        server_path = local_server
        server_exists = False

    severity = "ok"
    warning = ""
    if not exists:
        severity = "error" if not using_default else "warning"
        if using_default:
            warning = f"Default Tensey storage folder does not exist yet ({effective}). Run Setup in Agent to download models."
        else:
            warning = f"Configured LLM path was not found: {effective}. Files are not moved automatically; check the path or run Setup."
    elif not is_dir or not readable:
        severity = "error"
        warning = f"LLM path is not a readable directory: {effective}"
    elif registry["warning"]:
        severity = "warning"
        warning = registry["warning"]
    elif registry["effectiveSelector"] not in models_found:
        severity = "warning"
        warning = f"Checkpoint for {registry['effectiveSelector']} was not found in {effective / 'models'}."
    elif not server_exists:
        severity = "warning"
        warning = server_warning or f"llama-server binary not found in {local_server} or PATH."
    elif server_warning:
        severity = "warning"
        warning = server_warning

    return {
        "configured": configured,
        "effectivePath": str(effective),
        "displayPath": display_home_path(effective),
        "usingDefault": using_default,
        "exists": exists,
        "readable": readable,
        "modelsFound": models_found,
        "llamaServerPath": str(server_path),
        "llamaServerExists": server_exists,
        "llamaServerWarning": server_warning,
        "severity": severity,
        "warning": warning,
    }


def build_response(cfg: dict, env_values: dict, extra: dict | None = None, *, model_registry: dict | None = None) -> dict:
    repo = inspect_repo_status(cfg)
    registry = dict(model_registry if model_registry is not None else inspect_model_registry(Path(repo["path"])))
    configured = env_values["model"]
    resolved = resolve_model_selector(configured, registry)
    selector = resolved or configured
    registry.update(
        configuredSelector=configured,
        effectiveSelector=resolved,
        settingsSelector=LEGACY_MODEL_SELECTORS.get(selector, selector),
    )
    if registry["models"] and not resolved:
        registry["warning"] = f"The configured model '{configured}' is unknown to the selected Tensey checkout."
    payload = {
        "ok": True,
        "values": {
            "version": 1,
            "repo": {"repoPath": cfg["repoPath"]},
            "env": env_values,
        },
        "status": {
            "repo": repo,
            "storage": inspect_storage_status(env_values, registry),
            "modelRegistry": registry,
        },
    }
    if extra:
        payload.update(extra)
    return payload


def find_active_tensey_pids(repo_dir: Path) -> list[int]:
    """Check /proc for running user processes executing tensey from repo_dir."""
    repo_real = os.path.realpath(str(repo_dir))
    my_uid = os.getuid()
    my_pid = os.getpid()
    active = []
    proc_root = Path("/proc")
    if not proc_root.is_dir():
        return active
    for entry in proc_root.iterdir():
        if not entry.name.isdigit():
            continue
        pid = int(entry.name)
        if pid == my_pid:
            continue
        try:
            st = entry.stat()
            if st.st_uid != my_uid:
                continue
            cmdline = (entry / "cmdline").read_bytes().decode("utf-8", errors="ignore")
            if "tensey" not in cmdline:
                continue
            environ = (entry / "environ").read_bytes().decode("utf-8", errors="ignore")
            if repo_real in environ or str(repo_dir) in environ or repo_real in cmdline or str(repo_dir) in cmdline:
                active.append(pid)
        except OSError:
            continue
    return active


def directory_size_bytes(path: Path) -> int:
    total = 0
    for root, _dirs, files in os.walk(path, followlinks=False):
        for name in files:
            try:
                total += os.lstat(os.path.join(root, name)).st_size
            except OSError:
                pass
    return total


def is_empty_dir(path: Path) -> bool:
    if not path.is_dir() or path.is_symlink():
        return False
    return next(path.iterdir(), None) is None


def is_same_filesystem(left: Path, right: Path) -> bool:
    return os.stat(left).st_dev == os.stat(right).st_dev


def paths_overlap(left: Path, right: Path) -> bool:
    l_real = Path(os.path.realpath(str(left)))
    r_real = Path(os.path.realpath(str(right)))
    return l_real == r_real or l_real in r_real.parents or r_real in l_real.parents


def action_read() -> dict:
    with acquire_lock("hikai-agent-config.lock"):
        cfg = read_agent_config()
        env_values = read_env_values()
        return build_response(cfg, env_values)


def action_write() -> dict:
    raw = os.environ.get("HAKUSPACE_AGENT_SETTINGS_JSON", "")
    patch = json.loads(raw)
    if type(patch) is not dict or set(patch) - {"env"}:
        raise ValueError("write accepts only an 'env' patch object; use move-repo for repoPath")
    with acquire_lock("hikai-agent-config.lock"):
        cfg = read_agent_config()
        registry = inspect_model_registry(expand_user_path(cfg["repoPath"]))
        env_patch = validate_env_patch(patch.get("env", {}), registry)
        if env_patch:
            write_env_updates(env_patch)
        env_values = read_env_values()
        return build_response(cfg, env_values, model_registry=registry)


def _emit_stream(event: str, **fields) -> None:
    payload = {"event": event, **fields}
    sys.stdout.write(json.dumps(payload) + "\n")
    sys.stdout.flush()


def _run_git_clone(repo_url: str, staging: Path, stream: bool) -> None:
    if not stream:
        proc = subprocess.run(
            ["git", "clone", "--", repo_url, str(staging)],
            capture_output=True, text=True, timeout=300, check=False,
        )
        if proc.returncode != 0:
            detail = (proc.stderr or proc.stdout or "").strip()
            raise RuntimeError(detail or f"git clone failed (exit {proc.returncode})")
        return

    proc = subprocess.Popen(
        ["git", "clone", "--progress", "--", repo_url, str(staging)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
    )
    assert proc.stderr is not None
    fd = proc.stderr.fileno()
    buf = ""
    last_lines: list[str] = []
    last_logged_stage = ""
    last_logged_bucket = -1
    last_percent = -1.0

    def handle_line(raw_line: str) -> None:
        nonlocal last_logged_stage, last_logged_bucket, last_percent
        line = raw_line.strip()
        if not line:
            return
        last_lines.append(line)
        if len(last_lines) > 20:
            del last_lines[:-20]
        match = GIT_PROGRESS_RE.match(line)
        if match:
            stage = match.group(1)
            pct = max(0, min(100, int(match.group(2))))
            low, high = GIT_PROGRESS_WEIGHTS[stage]
            mapped = round(low + (high - low) * (pct / 100.0), 1)
            if mapped >= last_percent:
                last_percent = mapped
                _emit_stream("progress", stage=stage, percent=mapped, message=line)
            bucket = pct // 25
            if stage != last_logged_stage or bucket != last_logged_bucket or pct == 100:
                last_logged_stage = stage
                last_logged_bucket = bucket
                _emit_stream("log", message=line)
        else:
            _emit_stream("log", message=line)

    try:
        while True:
            chunk = os.read(fd, 512)
            if not chunk:
                break
            buf += chunk.decode("utf-8", errors="replace")
            while True:
                idx_r = buf.find("\r")
                idx_n = buf.find("\n")
                positions = [p for p in (idx_r, idx_n) if p >= 0]
                if not positions:
                    break
                cut = min(positions)
                handle_line(buf[:cut])
                buf = buf[cut + 1:]
        if buf:
            handle_line(buf)
        rc = proc.wait(timeout=300)
    except BaseException:
        try:
            proc.kill()
            proc.wait(timeout=5)
        except OSError:
            pass
        raise
    finally:
        proc.stderr.close()

    if rc != 0:
        detail = last_lines[-1] if last_lines else f"git clone failed (exit {rc})"
        raise RuntimeError(detail)


def action_clone(stream: bool = False) -> dict | None:
    if not shutil.which("git"):
        raise RuntimeError("git is not installed. Install git to clone Tensey.")
    with acquire_lock("hikai-agent-repo.lock", non_blocking=True):
        with acquire_lock("hikai-agent-config.lock"):
            cfg = read_agent_config()
            repo_dir = validate_repo_target(cfg["repoPath"])
            repo_url = cfg["repoUrl"]

        if stream:
            _emit_stream("log", message=f"Target repository: {repo_dir}")

        if is_valid_tensey_repo(repo_dir):
            if stream:
                _emit_stream("log", message="Tensey repository already exists at target path.")
            synced, warn = sync_wrapper(repo_dir)
            if stream and warn:
                _emit_stream("log", message=f"Warning: {warn}")
            with acquire_lock("hikai-agent-config.lock"):
                env_values = read_env_values()
                result = build_response(cfg, env_values, {
                    "clone": {"alreadyInstalled": True, "wrapperSynced": synced, "warning": warn}
                })
                if stream:
                    _emit_stream("progress", stage="done", percent=100.0, message="Repository already installed")
                    _emit_stream("result", data=result)
                    return None
                return result

        if repo_dir.exists() or repo_dir.is_symlink():
            if not is_empty_dir(repo_dir):
                raise RuntimeError(f"Target path already exists and is not an empty directory: {repo_dir}")

        repo_dir.parent.mkdir(parents=True, exist_ok=True)
        if not os.access(repo_dir.parent, os.W_OK | os.X_OK):
            raise PermissionError(f"Destination parent is not writable: {repo_dir.parent}")

        staging = repo_dir.parent / f".tensey-clone-{os.getpid()}-{secrets.token_hex(6)}"
        try:
            if stream:
                _emit_stream("log", message=f"Cloning {repo_url} ...")
            _run_git_clone(repo_url, staging, stream=stream)
            if stream:
                _emit_stream("log", message="Verifying cloned tensey Python package...")
            if not is_valid_tensey_repo(staging):
                raise RuntimeError("Cloned repository does not contain a valid tensey Python package.")
            if is_empty_dir(repo_dir):
                os.rmdir(repo_dir)
            os.rename(staging, repo_dir)
        except BaseException:
            if staging.exists():
                shutil.rmtree(staging, ignore_errors=True)
            raise

        if stream:
            _emit_stream("log", message=f"Syncing CLI wrapper at {wrapper_path()}...")
        synced, warn = sync_wrapper(repo_dir)
        if stream and warn:
            _emit_stream("log", message=f"Warning: {warn}")
        with acquire_lock("hikai-agent-config.lock"):
            env_values = read_env_values()
            result = build_response(cfg, env_values, {
                "clone": {"alreadyInstalled": False, "wrapperSynced": synced, "warning": warn}
            })
            if stream:
                _emit_stream("progress", stage="done", percent=100.0, message="Clone complete")
                _emit_stream("result", data=result)
                return None
            return result


def action_move_repo() -> dict:
    raw_target = os.environ.get("HAKUSPACE_AGENT_REPO_PATH", "").strip()
    if not raw_target:
        raise ValueError("HAKUSPACE_AGENT_REPO_PATH is required")
    dest_dir = validate_repo_target(raw_target)
    dest_display = display_home_path(dest_dir)

    with acquire_lock("hikai-agent-repo.lock", non_blocking=True):
        with acquire_lock("hikai-agent-config.lock"):
            cfg = read_agent_config()
            src_dir = validate_repo_target(cfg["repoPath"])

        if os.path.realpath(str(src_dir)) == os.path.realpath(str(dest_dir)):
            with acquire_lock("hikai-agent-config.lock"):
                if cfg["repoPath"] != dest_display:
                    cfg["repoPath"] = dest_display
                    write_agent_config(cfg)
                env_values = read_env_values()
                return build_response(cfg, env_values, {"move": {"moved": False, "reason": "unchanged"}})

        src_installed = is_valid_tensey_repo(src_dir)
        if not src_installed:
            # Source repo is not cloned yet: just update the configured path safely.
            if (dest_dir.exists() or dest_dir.is_symlink()) and not is_empty_dir(dest_dir) and not is_valid_tensey_repo(dest_dir):
                raise RuntimeError(f"Destination exists and is not an empty directory or Tensey repo: {dest_dir}")
            with acquire_lock("hikai-agent-config.lock"):
                cfg["repoPath"] = dest_display
                write_agent_config(cfg)
                synced, warn = sync_wrapper(dest_dir) if is_valid_tensey_repo(dest_dir) else (False, "")
                env_values = read_env_values()
                return build_response(cfg, env_values, {
                    "move": {"moved": False, "wrapperSynced": synced, "warning": warn}
                })

        if paths_overlap(src_dir, dest_dir):
            raise ValueError("Destination path cannot be inside or contain the current Tensey repo path.")

        active_pids = find_active_tensey_pids(src_dir)
        if active_pids:
            raise RuntimeError(
                f"Tensey is currently running from {src_dir} (PID {', '.join(map(str, active_pids))}). "
                "Wait for it to finish before moving the repository."
            )

        if dest_dir.exists() or dest_dir.is_symlink():
            if not is_empty_dir(dest_dir):
                raise RuntimeError(f"Destination already exists and is not empty: {dest_dir}")

        dest_dir.parent.mkdir(parents=True, exist_ok=True)
        if not os.access(dest_dir.parent, os.W_OK | os.X_OK):
            raise PermissionError(f"Destination parent is not writable: {dest_dir.parent}")

        same_fs = is_same_filesystem(src_dir, dest_dir.parent)
        cleanup_warning = ""

        if same_fs:
            if is_empty_dir(dest_dir):
                os.rmdir(dest_dir)
            os.rename(src_dir, dest_dir)
            try:
                with acquire_lock("hikai-agent-config.lock"):
                    cfg["repoPath"] = dest_display
                    write_agent_config(cfg)
            except BaseException:
                # Roll back directory rename if config persistence fails.
                try:
                    os.rename(dest_dir, src_dir)
                except OSError:
                    pass
                raise
        else:
            needed = directory_size_bytes(src_dir) + 16 * 1024 * 1024
            vfs = os.statvfs(dest_dir.parent)
            avail = vfs.f_bavail * vfs.f_frsize
            if avail < needed:
                raise RuntimeError(
                    f"Not enough free space on destination filesystem ({avail // (1024 * 1024)} MiB available, "
                    f"{needed // (1024 * 1024)} MiB required)."
                )
            staging = dest_dir.parent / f".tensey-move-{os.getpid()}-{secrets.token_hex(6)}"
            renamed_to_dest = False
            try:
                shutil.copytree(src_dir, staging, symlinks=True)
                if not is_valid_tensey_repo(staging):
                    raise RuntimeError("Integrity check failed after copying Tensey repo to destination.")
                if (src_dir / ".git").exists() and not (staging / ".git").exists():
                    raise RuntimeError("Integrity check failed: .git metadata missing in copied repo.")
                if is_empty_dir(dest_dir):
                    os.rmdir(dest_dir)
                os.rename(staging, dest_dir)
                renamed_to_dest = True
                with acquire_lock("hikai-agent-config.lock"):
                    cfg["repoPath"] = dest_display
                    write_agent_config(cfg)
            except BaseException:
                if renamed_to_dest and dest_dir.exists():
                    shutil.rmtree(dest_dir, ignore_errors=True)
                elif staging.exists():
                    shutil.rmtree(staging, ignore_errors=True)
                raise

            # Config now points to dest_dir; removing old src_dir is safe and non-fatal if permission fails.
            try:
                shutil.rmtree(src_dir)
            except OSError as exc:
                cleanup_warning = f"Moved to {dest_dir}, but could not remove old copy at {src_dir}: {exc}"

        synced, wrapper_warn = sync_wrapper(dest_dir)
        combined_warn = " ".join(w for w in (cleanup_warning, wrapper_warn) if w)
        with acquire_lock("hikai-agent-config.lock"):
            env_values = read_env_values()
            return build_response(cfg, env_values, {
                "move": {
                    "moved": True,
                    "crossFilesystem": not same_fs,
                    "from": str(src_dir),
                    "to": str(dest_dir),
                    "wrapperSynced": synced,
                    "warning": combined_warn,
                }
            })


def action_update_repo() -> dict:
    if not shutil.which("git"):
        raise RuntimeError("git is not installed.")
    with acquire_lock("hikai-agent-repo.lock", non_blocking=True):
        with acquire_lock("hikai-agent-config.lock"):
            cfg = read_agent_config()
            repo_dir = validate_repo_target(cfg["repoPath"])

        if not is_valid_tensey_repo(repo_dir) or not (repo_dir / ".git").exists():
            raise RuntimeError(f"Tensey git repository not found at {repo_dir}. Clone it first.")

        active_pids = find_active_tensey_pids(repo_dir)
        if active_pids:
            raise RuntimeError(
                f"Tensey is currently running from {repo_dir} (PID {', '.join(map(str, active_pids))}). "
                "Wait for it to finish before updating."
            )

        before = subprocess.run(
            ["git", "-C", str(repo_dir), "rev-parse", "--short", "HEAD"],
            capture_output=True, text=True, timeout=10, check=False,
        ).stdout.strip()

        proc = subprocess.run(
            ["git", "-C", str(repo_dir), "pull", "--ff-only"],
            capture_output=True, text=True, timeout=120, check=False,
        )
        if proc.returncode != 0:
            detail = (proc.stderr or proc.stdout or "").strip()
            raise RuntimeError(detail or f"git pull --ff-only failed (exit {proc.returncode})")

        after = subprocess.run(
            ["git", "-C", str(repo_dir), "rev-parse", "--short", "HEAD"],
            capture_output=True, text=True, timeout=10, check=False,
        ).stdout.strip()

        synced, warn = sync_wrapper(repo_dir)
        with acquire_lock("hikai-agent-config.lock"):
            env_values = read_env_values()
            updated = bool(before and after and before != after)
            msg = f"Updated {before} → {after}" if updated else f"Already up to date ({after})"
            return build_response(cfg, env_values, {
                "update": {
                    "updated": updated,
                    "previousCommit": before,
                    "currentCommit": after,
                    "message": msg,
                    "wrapperSynced": synced,
                    "warning": warn,
                }
            })


def llama_memory(pid_file: Path, server_bin: Path) -> tuple[bool | None, int | None]:
    try:
        pid = int(pid_file.read_text(encoding="utf-8").strip())
        if pid <= 0:
            return None, None
        proc_fd = os.open(f"/proc/{pid}", os.O_RDONLY | os.O_DIRECTORY)
    except FileNotFoundError:
        return False, None
    except (OSError, ValueError):
        return None, None

    # Use the same proc directory for identity and memory even if the PID is reused.
    try:
        try:
            executable = os.stat("exe", dir_fd=proc_fd)
        except FileNotFoundError:
            return False, None
        if not os.path.samestat(executable, server_bin.stat()):
            return None, None
        try:
            with os.fdopen(os.open("smaps_rollup", os.O_RDONLY, dir_fd=proc_fd), encoding="utf-8") as rollup:
                for line in rollup:
                    field, _, value = line.partition(":")
                    if field == "Pss":
                        return True, int(value.split()[0])
        except (OSError, ValueError, IndexError):
            pass
        return True, None
    except OSError:
        return None, None
    finally:
        os.close(proc_fd)


def stream_metrics() -> None:
    from tensey.config import get_default_env_file, load_config
    from tensey.hardware import check_hardware

    env_file = get_default_env_file()
    config = None
    last_mtime = None
    while True:
        try:
            mtime = env_file.stat().st_mtime_ns
        except FileNotFoundError:
            mtime = None
        if config is None or mtime != last_mtime:
            config = load_config(env_file=env_file)
            last_mtime = mtime

        hw = check_hardware(config.max_temp_c, config.min_avail_ram_mb)
        temp_source = hw.temp_source or ""
        cpu_sensor = temp_source in ("x86_pkg_temp", "TCPU") or temp_source.startswith(
            ("hwmon:coretemp", "hwmon:k10temp", "hwmon:zenpower", "hwmon:cpu_thermal")
        )
        running, pss_kib = llama_memory(config.pid_file, config.server_bin)
        print(json.dumps({
            "cpu_temp_c": hw.cpu_temp_c if cpu_sensor else None,
            "temp_source": temp_source if cpu_sensor else None,
            "avail_ram_mb": hw.avail_ram_mb if hw.total_ram_mb else None,
            "can_run_local": hw.can_run_local,
            "llm_running": running,
            "llm_pss_kib": pss_kib,
        }), flush=True)
        time.sleep(2.0)


def main(argv: list[str]) -> int:
    action = argv[1] if len(argv) == 2 else ""
    if action == "metrics":
        stream_metrics()
        return 0
    if action == "clone-stream":
        try:
            action_clone(stream=True)
            return 0
        except (OSError, ValueError, RuntimeError, UnicodeError, json.JSONDecodeError) as error:
            _emit_stream("error", message=str(error))
            print(str(error), file=sys.stderr)
            return 1
    actions = {
        "read": action_read,
        "write": action_write,
        "clone": action_clone,
        "move-repo": action_move_repo,
        "update-repo": action_update_repo,
    }
    if action not in actions:
        raise ValueError("usage: hikai_agent_ctl.py read|write|clone|clone-stream|move-repo|update-repo|metrics")
    print(json.dumps(actions[action]()))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except (OSError, ValueError, RuntimeError, UnicodeError, json.JSONDecodeError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
