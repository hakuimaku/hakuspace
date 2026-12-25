#!/usr/bin/env python3
# HAKU-DESC: Manages Hikai wallpaper discovery, native video proxies and two-phase wallpaper selection.
# HAKU-META: {"v":1,"scope":"hikai","kind":"controller","domain":"wallpaper","interface":"wallpaper_ctl.py"}
# HAKU-TAGS: video, proxy, cache
"""Native Hikai discovery, proxy cache and two-phase wallpaper selection."""
import argparse
import concurrent.futures
import contextlib
import fcntl
import hashlib
import json
import math
import os
import signal
import subprocess
import sys
import tempfile
import time
from fractions import Fraction
from pathlib import Path

# Source and flattened installations use the same settings and state helpers.
SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.extend([str(SCRIPT_DIR), str(SCRIPT_DIR.parent / "lib")])
from hikai_wallpaper_settings_ctl import run as settings_run
from haku_state import bin_dir, state_path
from haku_cache import cache_root

# Recognized local media extensions never allow network URLs as sources.
IMAGES = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp", ".avif"}
VIDEOS = {".mp4", ".mkv", ".webm", ".mov", ".m4v"}
CACHE = cache_root() / "wallpaper"
CURRENT = state_path("desktop.wallpaper.current.json")
RUNTIME = state_path("desktop.wallpaper.runtime.json")
PENDING = CACHE / "pending.json"


class ProxyRequired(ValueError):
    """Report an unbuilt video without waiting for an encoder or changing selection."""


def notify_build(count):
    """Announce one build operation, including the size of a batch."""
    if not count:
        return
    try:
        subprocess.run(["notify-send", "--app-name=Wallpaper", "Preparing lively wallpapers",
                        f"Building {count} video{'s' if count != 1 else ''}. You can apply another wallpaper while this finishes."],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        pass


def read_json(path, default=None):
    """Treat absent cache entries as misses while surfacing malformed state."""
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return default


def atomic_json(path, value):
    """Publish complete JSON through a flushed sibling temporary file."""
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=".wallpaper-", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as stream:
            json.dump(value, stream, ensure_ascii=False)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


@contextlib.contextmanager
def locked(path, blocking=True):
    """Serialize cache mutations and deduplicate proxy jobs across processes."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a+") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | (0 if blocking else fcntl.LOCK_NB))
        yield


def directories():
    """Read existing shell preferences in one subprocess, without parsing shell syntax."""
    result = subprocess.run(["bash", "-c", 'if [ -f "$HOME/hakucfg/setting.sh" ]; then source "$HOME/hakucfg/setting.sh" >&2; fi; printf "%s\\0%s\\0" "${WALL_DIR:-$HOME/Pictures/Wallpapers}" "${WALL_MPV_DIR:-$HOME/Videos/Wallpapers}"'],
                            capture_output=True, check=True)
    return [Path(os.fsdecode(value)) for value in result.stdout.split(b"\0")[:2]]


def media_roots():
    """Attach the fixed media role to each configured root without changing preferences."""
    static_root, video_root = directories()
    return ((static_root, "static", IMAGES), (video_root, "video", VIDEOS))


def list_categories(directory):
    """List visible first-level category directories, including empty ones."""
    try:
        entries = list(directory.iterdir())
    except OSError:
        return []
    names = []
    for entry in entries:
        try:
            if not entry.name.startswith(".") and entry.is_dir():
                names.append(entry.name)
        except OSError:
            continue
    return sorted(names, key=str.casefold)


def iter_media_files(directory, extensions):
    """Scan root files before visible category files, isolating filesystem failures."""
    try:
        entries = list(directory.iterdir())
    except OSError:
        return
    # Preserve root-file precedence when a category contains a canonical alias.
    folders = [directory]
    for entry in entries:
        try:
            if not entry.name.startswith(".") and entry.is_dir():
                folders.append(entry)
        except OSError:
            continue
    for folder in folders:
        try:
            for path in entries if folder == directory else folder.iterdir():
                try:
                    if path.suffix.lower() in extensions and path.is_file():
                        yield path
                except OSError:
                    continue
        except OSError:
            continue


def resolve(source):
    """Resolve relative IDs against their media root and preserve absolute local paths."""
    path = Path(source).expanduser()
    if not path.is_absolute():
        directory = next((root for root, kind, extensions in media_roots() if path.suffix.lower() in extensions), None)
        if directory is None:
            raise ValueError("unsupported wallpaper source")
        path = directory / path
    path = path.resolve(strict=True)
    if not path.is_file() or path.suffix.lower() not in IMAGES | VIDEOS:
        raise ValueError("unsupported wallpaper source")
    return path


def fingerprint(path, info=None):
    """Invalidate artifacts when the canonical source size or nanosecond mtime changes."""
    if info is None:
        info = path.stat()
    return {"path": str(path.resolve()), "size": info.st_size, "mtimeNs": info.st_mtime_ns}


def digest(value):
    """Hash an ordered contract so equivalent requests share a cache identity."""
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()


def metadata_cache_path(path, source_fingerprint=None):
    key = source_fingerprint if source_fingerprint is not None else fingerprint(path)
    return CACHE / "metadata" / (digest(key) + ".json")


def cached_metadata(path, source_fingerprint=None):
    return read_json(metadata_cache_path(path, source_fingerprint))


def inspect(path):
    """Cache ffprobe results once per source fingerprint outside QML delegates."""
    key = fingerprint(path)
    target = metadata_cache_path(path, key)
    cached = read_json(target)
    if cached:
        return cached
    result = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                             "stream=width,height,avg_frame_rate,codec_name:format=duration", "-of", "json", str(path)],
                            capture_output=True, text=True, check=True, timeout=30)
    data = json.loads(result.stdout)
    stream = data["streams"][0]
    video = path.suffix.lower() in VIDEOS
    fps = float(Fraction(stream.get("avg_frame_rate", "0/1"))) if video else 0
    metadata = {"width": int(stream["width"]), "height": int(stream["height"]), "fps": fps,
                "durationMs": round(float(data.get("format", {}).get("duration", 0)) * 1000),
                "codec": stream.get("codec_name", ""), "fileSize": key["size"]}
    if min(metadata["width"], metadata["height"]) < (2 if video else 1) or not math.isfinite(fps) or (video and fps <= 0):
        raise ValueError("wallpaper has invalid dimensions or frame rate")
    atomic_json(target, metadata)
    return metadata


def profile_result(metadata, profile, width=1920, height=1080):
    """Fit source dimensions without upscaling and bound decoded frame rate."""
    if profile not in ("original", "screen", "low-memory"):
        raise ValueError("unknown playback profile")
    if not 2 <= width <= 32768 or not 2 <= height <= 32768:
        raise ValueError("invalid target output dimensions")
    source_w, source_h = metadata["width"], metadata["height"]
    cap_w, cap_h, fps = (1280, 720, 24) if profile == "low-memory" else (width, height, 60)
    scale = min(1, cap_w / source_w, cap_h / source_h)
    needed = profile != "original" and (scale < 1 or metadata["fps"] > fps)
    return {"width": max(2, int(source_w * scale) // 2 * 2) if needed else source_w,
            "height": max(2, int(source_h * scale) // 2 * 2) if needed else source_h,
            "fps": min(fps, metadata["fps"]) if needed else metadata["fps"], "needed": needed}


def proxy_identity(path, profile, width, height, metadata):
    """Include source, target caps, profile and encoder version in every proxy key."""
    return digest({"source": fingerprint(path), "profile": profile, "widthCap": 1280 if profile == "low-memory" else width,
                   "heightCap": 720 if profile == "low-memory" else height, "fpsCap": 24 if profile == "low-memory" else 60,
                   "codecVersion": "h264-yuv420p-v1", "output": profile_result(metadata, profile, width, height)})


def run_ffmpeg(arguments, output):
    """Bound workers and remove partial media on failure or termination."""
    temporary = output.with_name(output.stem + ".part" + output.suffix)
    process = None
    try:
        process = subprocess.Popen(["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-threads", "2",
                                    *arguments, str(temporary)], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        _, error = process.communicate()
        if process.returncode:
            raise ValueError("FFmpeg failed: " + error[-1500:])
        if not temporary.is_file() or temporary.stat().st_size == 0:
            raise ValueError("FFmpeg produced an empty file")
        return temporary
    except BaseException:
        if process is not None and process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
        temporary.unlink(missing_ok=True)
        raise


def thumbnail_cache_path(path, source_fingerprint=None):
    key = source_fingerprint if source_fingerprint is not None else fingerprint(path)
    return CACHE / "thumbnails" / (digest({"source": key, "preview": "2560x1440-lanczos-q2-444-v1"}) + ".jpg")


def thumbnail(path):
    """Version sharp carousel previews while bounding resolution and avoiding upscaling."""
    target = thumbnail_cache_path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    if not target.exists():
        with locked(target.with_suffix(".lock")):
            if not target.exists():
                temporary = run_ffmpeg(["-filter_threads", "1", "-i", str(path), "-frames:v", "1", "-vf",
                                        "scale=w='min(2560,iw)':h='min(1440,ih)':force_original_aspect_ratio=decrease:flags=lanczos",
                                        "-q:v", "2", "-pix_fmt", "yuvj444p", "-an", "-threads", "2"], target)
                os.replace(temporary, target)
    return str(target)


def ensure_proxy(path, profile, width, height, build, rebuild=False, notify=True):
    """Build once under a key lock, validate the output and publish it atomically."""
    if profile == "original":
        try:
            metadata = inspect(path)
            return str(path), metadata, profile_result(metadata, profile, width, height)
        except (OSError, ValueError, KeyError, IndexError, ZeroDivisionError, subprocess.SubprocessError):
            # Qt can play the original without the optional ffprobe/FFmpeg command-line tools.
            return str(path), {}, {"needed": False}
    metadata = inspect(path)
    result = profile_result(metadata, profile, width, height)
    if not result["needed"]:
        return str(path), metadata, result
    key = proxy_identity(path, profile, width, height, metadata)
    if rebuild:
        key = digest({"base": key, "rebuild": time.time_ns()})
    target = CACHE / "proxies" / (key + ".mp4")
    if not build and not target.exists():
        raise ProxyRequired("This video is not prepared. Open Wallpaper settings and choose Prepare all videos, or use Original quality.")
    with locked(target.with_suffix(".lock")):
        if not target.exists():
            if not build:
                raise ProxyRequired("This video is not prepared. Prepare it in Wallpaper settings or use Original quality.")
            # A single encoder worker bounds CPU and peak memory across distinct requests.
            with locked(CACHE / "encoder.lock"):
                if notify:
                    notify_build(1)
                temporary = run_ffmpeg(["-filter_threads", "1", "-i", str(path), "-map", "0:v:0", "-vf",
                                        f"scale={result['width']}:{result['height']},fps={result['fps']}",
                                        "-an", "-sn", "-dn", "-c:v", "libx264", "-profile:v", "main", "-pix_fmt", "yuv420p",
                                        "-preset", "veryfast", "-crf", "24", "-threads", "2", "-movflags", "+faststart"], target)
                try:
                    checked = inspect(temporary)
                    if (checked["width"], checked["height"]) != (result["width"], result["height"]) or checked["fps"] > result["fps"] + 0.02:
                        raise ValueError("proxy validation failed")
                    os.replace(temporary, target)
                finally:
                    temporary.unlink(missing_ok=True)
        os.utime(target, None)
        if not target.with_suffix(".json").exists():
            atomic_json(target.with_suffix(".json"), {"source": fingerprint(path), "profile": profile, "render": result})
    return str(target), metadata, result


def cached_sources(width, height):
    """Identify legacy hashes from cached probes without decoding or rebuilding media."""
    records = {}
    sizes = {(width, height)}
    for record in (read_json(CURRENT, {}), read_json(PENDING, {})):
        if record.get("kind") == "video" and record.get("proxyPath"):
            records[record["proxyPath"]] = {"source": {"path": record["path"]}, "profile": record.get("profile", "screen"), "render": record.get("render", {})}
            sizes.add((record.get("targetWidth", width), record.get("targetHeight", height)))
    for directory, kind, extensions in media_roots():
        if kind != "video":
            continue
        for path in iter_media_files(directory, extensions):
            try:
                source = fingerprint(path)
                metadata = read_json(CACHE / "metadata" / (digest(source) + ".json"))
                if not metadata:
                    continue
                for profile in ("low-memory", "screen"):
                    for target_width, target_height in sizes:
                        render = profile_result(metadata, profile, target_width, target_height)
                        key = proxy_identity(path, profile, target_width, target_height, metadata)
                        records[str(CACHE / "proxies" / (key + ".mp4"))] = {"source": source, "profile": profile, "render": render}
            except (OSError, ValueError, KeyError, TypeError):
                continue
    return records


def cache_summary(width=1920, height=1080):
    """Report completed copies and actual disk use, retaining active-cache identity."""
    current, pending = read_json(CURRENT, {}), read_json(PENDING, {})
    entries, legacy = [], None
    for path in (CACHE / "proxies").glob("*.mp4"):
        if path.name.endswith(".part.mp4"):
            continue
        try:
            size = path.stat().st_size
            try:
                details = read_json(path.with_suffix(".json"), {})
                if not isinstance(details, dict) or not isinstance(details.get("source"), dict):
                    details = {}
            except (OSError, ValueError):
                details = {}
            if not details:
                if legacy is None:
                    legacy = cached_sources(width, height)
                details = legacy.get(str(path), {})
            source = details.get("source", {})
            source_path = source.get("path", "")
            if not isinstance(source_path, str):
                source_path = ""
            render = details.get("render", {})
            if not isinstance(render, dict):
                render = {}
            profile = details.get("profile", "")
            if profile not in ("low-memory", "screen"):
                profile = ""
            changed = False
            if "mtimeNs" in source:
                try:
                    changed = fingerprint(Path(source_path)) != source
                except OSError:
                    changed = True
            entries.append({"path": source_path, "label": Path(source_path).name if source_path else "Unidentified cached copy",
                            "proxyPath": str(path), "bytes": size, "profile": profile, "render": render,
                            "active": str(path) == current.get("proxyPath"), "pending": str(path) == pending.get("proxyPath"), "sourceChanged": changed})
        except FileNotFoundError:
            continue
    sizes = {}
    # Include Classic's nested previews and derived images in the shared disk total.
    for folder in ("", "proxies", "thumbnails", "metadata"):
        sizes[folder] = 0
        for path in (CACHE / folder).rglob("*") if folder else CACHE.glob("*.jpg"):
            try:
                if path.is_file() and path.suffix != ".lock":
                    sizes[folder] += path.stat().st_size
            except FileNotFoundError:
                continue
    entries.sort(key=lambda entry: (not entry["active"], entry["label"].casefold(), entry["profile"]))
    return {"cacheBytes": sum(entry["bytes"] for entry in entries), "cacheTotalBytes": sum(sizes.values()),
            "cachePreviewBytes": sizes["thumbnails"], "cacheEntries": entries}


def evict(max_mib, clear=False):
    """Evict least recently used proxies while protecting committed and pending sources."""
    protected = {record.get("proxyPath") for record in (read_json(CURRENT, {}), read_json(PENDING, {}))}
    files = sorted((path for path in (CACHE / "proxies").glob("*.mp4") if not path.name.endswith(".part.mp4")), key=lambda file: file.stat().st_mtime)
    total = sum(file.stat().st_size for file in files)
    for file in files:
        if not clear and total <= max_mib * 1024 * 1024:
            break
        if str(file) in protected:
            continue
        try:
            with locked(file.with_suffix(".lock"), blocking=False):
                total -= file.stat().st_size
                file.unlink()
                file.with_suffix(".json").unlink(missing_ok=True)
        except BlockingIOError:
            continue
    return total


def prepare(source, profile, width, height, build=False, rebuild=False, probe=False, expected_state=None):
    """Resolve a candidate without replacing the working committed wallpaper."""
    path = resolve(source)
    preferences = settings_run("read")["values"]
    profile = profile or preferences["playback"]["profile"]
    record = {"path": str(path), "kind": "video" if path.suffix.lower() in VIDEOS else "static", "profile": profile,
              "proxyPath": "", "thumbnail": "", "targetWidth": width, "targetHeight": height}
    if record["kind"] == "video":
        allowed = build or preferences["proxy"]["buildPolicy"] != "manual"
        try:
            record["proxyPath"], record["metadata"], record["render"] = ensure_proxy(
                path, profile, width, height, allowed and not probe, rebuild)
        except ProxyRequired:
            if not probe:
                raise
            return dict(record, needsBuild=True, buildAllowed=allowed)
    else:
        record["proxyPath"] = str(path)
    try:
        record["thumbnail"] = thumbnail(path)
    except (OSError, ValueError, subprocess.SubprocessError):
        pass
    record["token"] = digest({"record": record, "created": time.time_ns()})
    with locked(CACHE / "cache.lock"):
        if expected_state is not None and expected_state != (read_json(CURRENT, {}).get("token"), read_json(PENDING, {}).get("token")):
            record["superseded"] = True
        else:
            atomic_json(PENDING, record)
        evict(preferences["proxy"]["maxCacheMiB"])
    return record


def commit(token):
    """Apply images through awww and persist videos only after native readiness."""
    pending = read_json(PENDING, {})
    if not token or pending.get("token") != token:
        raise ValueError("selection expired; select the wallpaper again")
    resolve(pending["path"])
    if not Path(pending["proxyPath"]).is_file():
        raise ValueError("prepared wallpaper has disappeared")
    setter = bin_dir() / "wallpaper_set.sh"
    applied = subprocess.run(["bash", str(setter), pending["path"]], capture_output=True, text=True,
                             env=dict(os.environ, HAKUSPACE_WALLPAPER_NATIVE_COMMIT="1"))
    if applied.returncode:
        raise ValueError(applied.stderr.strip() or "could not apply wallpaper")
    atomic_json(CURRENT, pending)
    PENDING.unlink(missing_ok=True)
    return pending


def discover(kind="all", fast=False, include_categories=False):
    """Discover root and first-level category media with optional fast cache-only lookup."""
    items = []
    seen = set()
    categories = {"static": [], "video": []}
    current = read_json(CURRENT, {}).get("path")
    for directory, media_kind, extensions in media_roots():
        if kind != "all" and media_kind != kind:
            continue
        if include_categories:
            categories[media_kind] = list_categories(directory)
        for path in iter_media_files(directory, extensions):
            try:
                canonical = str(path.resolve())
                info = path.stat()
            except OSError:
                continue
            if canonical in seen:
                continue
            seen.add(canonical)
            record = {"id": path.relative_to(directory).as_posix(), "path": canonical, "label": path.stem, "kind": media_kind,
                      "category": "[Root]" if path.parent == directory else path.parent.name,
                      "selected": canonical == current, "thumbnail": "", "fileSize": info.st_size,
                      "previewVersion": str(info.st_mtime_ns)}
            if fast:
                fp = {"path": canonical, "size": info.st_size, "mtimeNs": info.st_mtime_ns}
                thumb_path = thumbnail_cache_path(path, fp)
                if thumb_path.exists():
                    record["thumbnail"] = str(thumb_path)
                    record["thumbnailCached"] = True
                else:
                    record["thumbnail"] = canonical if media_kind == "static" else ""
                    record["thumbnailCached"] = False
                if media_kind == "video":
                    meta = cached_metadata(path, fp)
                    if meta:
                        record["metadata"] = meta
            else:
                try:
                    record["thumbnail"] = thumbnail(path)
                    record["thumbnailCached"] = True
                    if media_kind == "video":
                        record["metadata"] = inspect(path)
                except (OSError, ValueError, KeyError, IndexError, ZeroDivisionError, subprocess.SubprocessError) as error:
                    record["error"] = str(error)
            items.append(record)
    sorted_items = sorted(items, key=lambda item: item["label"].casefold())
    if include_categories:
        return {"items": sorted_items, "categories": categories}
    return sorted_items


def generate_thumbnails(sources):
    """Generate missing thumbnails and video metadata in bounded background workers."""
    unique_sources = list(dict.fromkeys(sources))

    def process_one(source):
        path = resolve(source)
        canonical = str(path)
        result = {"path": canonical, "thumbnail": thumbnail(path), "thumbnailCached": True}
        if path.suffix.lower() in VIDEOS:
            result["metadata"] = inspect(path)
        return result

    updated, errors = [], []
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        future_map = {pool.submit(process_one, source): source for source in unique_sources}
        for future in concurrent.futures.as_completed(future_map):
            try:
                updated.append(future.result())
            except (OSError, ValueError, KeyError, IndexError, ZeroDivisionError, subprocess.SubprocessError) as error:
                errors.append(str(error))
    return {"updated": updated, "errors": errors}


def current_source():
    """Read the sole persistent source shared by Classic and Hikai."""
    return read_json(CURRENT, {}).get("path", "")


def main():
    """Expose JSON commands and configure decoder policy before Qt initializes."""
    if len(sys.argv) > 1 and sys.argv[1] == "launch":
        environment = os.environ.copy()
        environment.setdefault("MALLOC_ARENA_MAX", "2")
        environment.setdefault("QSG_RENDER_LOOP", "basic")
        try:
            decode = settings_run("read")["values"]["playback"]["hardwareDecode"]
        except (ValueError, OSError) as error:
            print(error, file=sys.stderr)
            decode = "auto"
        environment.pop("QT_FFMPEG_DECODING_HW_DEVICE_TYPES", None)
        if decode == "software":
            environment["QT_FFMPEG_DECODING_HW_DEVICE_TYPES"] = ","
        # Prefer keeps Qt's validated platform ordering instead of forcing a GPU vendor.
        os.execvpe("qs", ["qs", *sys.argv[2:]], environment)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("list", "thumbnails", "inspect", "select", "commit", "cancel", "current", "status", "restore", "proxy", "runtime", "handoff", "warm", "clear-image", "restore-image", "source", "remember", "open-cache"))
    parser.add_argument("source", nargs="?", default="")
    parser.add_argument("--profile", choices=("original", "screen", "low-memory"))
    parser.add_argument("--kind", choices=("all", "static", "video"), default="all")
    parser.add_argument("--width", type=int, default=1920)
    parser.add_argument("--height", type=int, default=1080)
    parser.add_argument("--build", action="store_true")
    parser.add_argument("--probe", action="store_true")
    parser.add_argument("--fast", action="store_true")
    parser.add_argument("--with-categories", action="store_true")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    if args.action in ("current", "source", "remember", "restore", "restore-image", "status"):
        # Import legacy preferences before either frontend reads or changes selection.
        from haku_state_migrate import migrate_cached_state
        migrate_cached_state()
    if args.action == "source":
        return current_source()
    if args.action == "remember":
        path = Path(args.source).expanduser().resolve(strict=True)
        if not path.is_file():
            raise ValueError("unsupported wallpaper source")
        mime = subprocess.check_output(["file", "-b", "--mime-type", str(path)], text=True).strip()
        if not mime.startswith(("image/", "video/")):
            raise ValueError("unsupported wallpaper source")
        record = {"path": str(path), "kind": "video" if mime.startswith("video/") else "static"}
        atomic_json(CURRENT, record)
        return record
    if args.action == "open-cache":
        CACHE.mkdir(parents=True, exist_ok=True)
        subprocess.run(["xdg-open", str(CACHE)], check=True)
        return {"ok": True}
    if args.action == "list":
        return discover(args.kind, fast=args.fast, include_categories=args.with_categories)
    if args.action == "thumbnails":
        raw_sources = os.environ.get("HAKUSPACE_WALLPAPER_SOURCES_JSON")
        if raw_sources is not None:
            sources = json.loads(raw_sources)
            if type(sources) is not list or len(sources) > 10000 or any(type(path) is not str for path in sources):
                raise ValueError("invalid wallpaper thumbnail list")
        else:
            sources = [item["path"] for item in discover(args.kind, fast=True)
                       if not item.get("thumbnailCached") or (item.get("kind") == "video" and "metadata" not in item)]
        return generate_thumbnails(sources)
    if args.action == "inspect":
        return inspect(resolve(args.source))
    if args.action == "current":
        return read_json(CURRENT, {})
    if args.action == "status":
        return {"current": read_json(CURRENT, {}), "runtime": read_json(RUNTIME, {}),
                **cache_summary(args.width, args.height)}
    if args.action == "warm":
        sources = json.loads(os.environ.get("HAKUSPACE_WALLPAPER_SOURCES_JSON", "[]"))
        if type(sources) is not list or len(sources) > 10000 or any(type(path) is not str for path in sources):
            raise ValueError("invalid background wallpaper list")
        preferences = settings_run("read")["values"]
        sources = list(dict.fromkeys(sources))
        profile = args.profile or preferences["playback"]["profile"]
        pending = 0
        for source in sources:
            try:
                path = resolve(source)
                metadata = inspect(path)
                if profile_result(metadata, profile, args.width, args.height)["needed"] and not (CACHE / "proxies" / (proxy_identity(path, profile, args.width, args.height, metadata) + ".mp4")).exists():
                    pending += 1
            except (OSError, ValueError, KeyError, IndexError, ZeroDivisionError, subprocess.SubprocessError):
                pass
        notify_build(pending)
        errors, ready = [], []
        for source in sources:
            try:
                ensure_proxy(resolve(source), profile, args.width, args.height, True, notify=False)
                with locked(CACHE / "cache.lock"):
                    evict(preferences["proxy"]["maxCacheMiB"])
                ready.append(source)
            except (OSError, ValueError, KeyError, IndexError, ZeroDivisionError, subprocess.SubprocessError) as error:
                errors.append(str(error))
        return {"errors": errors, "readySources": ready}
    if args.action == "clear-image":
        try:
            if subprocess.run(["awww", "query"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False).returncode == 0:
                subprocess.run(["awww", "clear"], capture_output=True, text=True, check=True)
        except FileNotFoundError:
            pass
        return {"ok": True}
    if args.action == "restore-image":
        record = read_json(CURRENT, {})
        if record.get("kind") == "static" and record.get("path") and Path(record["path"]).is_file():
            setter = bin_dir() / "wallpaper_set.sh"
            subprocess.run(["bash", str(setter), record["path"]], capture_output=True, text=True, check=True,
                           env=dict(os.environ, HAKUSPACE_WALLPAPER_NATIVE_COMMIT="1"))
        return {"ok": True}
    if args.action == "runtime":
        data = json.loads(os.environ.get("HAKUSPACE_WALLPAPER_RUNTIME_JSON", "{}"))
        atomic_json(RUNTIME, data)
        return data
    if args.action == "handoff":
        # Called once after a ready native surface takes ownership during Hikai activation.
        if not os.environ.get("HAKUSPACE_WALLPAPER_TEST_NO_HANDOFF"):
            subprocess.run(["pkill", "-x", "mpvpaper"], check=False)
        return {"ok": True}
    if args.action == "restore":
        source = current_source()
        if not source:
            return {}
        try:
            resolve(source)
        except FileNotFoundError:
            return {}
        return prepare(source, args.profile, args.width, args.height, args.build, probe=args.probe)
    if args.action == "select":
        return prepare(args.source, args.profile, args.width, args.height, args.build, probe=args.probe) if args.source else {}
    if args.action == "proxy" and args.source == "rebuild-current":
        with locked(CACHE / "cache.lock"):
            record = read_json(CURRENT, {})
            expected = (record.get("token"), read_json(PENDING, {}).get("token"))
        source = os.environ.get("HAKUSPACE_WALLPAPER_REBUILD_SOURCE") or record["path"]
        return prepare(source, args.profile or record["profile"], args.width, args.height, True, rebuild=True, expected_state=expected)
    with locked(CACHE / "cache.lock"):
        if args.action == "cancel":
            if read_json(PENDING, {}).get("token") == args.source:
                PENDING.unlink(missing_ok=True)
            return {"ok": True}
        if args.action == "commit":
            return commit(args.source)
        if args.action == "proxy":
            preferences = settings_run("read")["values"]
            if args.source == "clear-unused":
                evict(preferences["proxy"]["maxCacheMiB"], clear=True)
                return cache_summary(args.width, args.height)
            raise ValueError("usage: proxy clear-unused|rebuild-current")


if __name__ == "__main__":
    # Termination unwinds FFmpeg cleanup instead of leaving an orphan encoder.
    signal.signal(signal.SIGTERM, lambda signum, frame: sys.exit(143))
    try:
        result = main()
        print(result if isinstance(result, str) else json.dumps(result, ensure_ascii=False))
    except (OSError, ValueError, KeyError, IndexError, ZeroDivisionError, subprocess.SubprocessError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
