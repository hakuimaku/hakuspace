# HakuSpace core scripts

`src/core/` is the canonical source tree for HakuSpace shell and Python runtime scripts. The source tree uses a flat one-level taxonomy organized by **shell scope and role**, while deployment intentionally remains flat into `$HAKU_BIN_DIR` (defaulting to `~/.local/bin`).

## Directory taxonomy

```text
src/core/
├── classic/   # Classic-only (Waybar, Rofi, SwayNC, Classic AppBar, Cava layer, Classic adapters)
├── hikai/     # Hikai-only (Quickshell controllers and services)
├── shared/    # Cross-shell backends, engines, theme, WM helpers, utilities
├── facade/    # Public entrypoints used by keybinds, startup, and user CLI
└── lib/       # Shared sourced libraries and schemas (haku_*.sh, haku_*.py)
```

### `classic/`

Classic-only interactive presentation adapters (`*_rofi.sh`, `hm_*_rofi.py`), Waybar/SwayNC/AppBar controllers (`waybar_ctl.sh`, `notif_ctl.sh`, `appbar_ctl.sh`), standalone Classic widgets (`appbar_layer.py`, `wlr_toplevel.py`, `cava_layer.py`), and Classic-specific helpers (`classic_palette.py`).

### `hikai/`

Hikai-only headless controllers and settings stores used by the Quickshell shell (`hikai_settings_ctl.py`, `display_ctl.py`, `dockbar_ctl.sh`, `hakucfg_editor_ctl.py`, `image_edit_ctl.py`, `task_manager_ctl.py`, `wallpaper_ctl.py`, etc.).

### `shared/`

Cross-shell domain controllers, theming/rendering engines (`gen_style.sh`, `apply_style.sh`, `theme_ctl.sh`, `appearance_ctl.sh`, `wallpaper_ctl.sh`, `haku_icon_accent.py`), standalone desktop widgets (`desktop_icons.py`), and shared utilities (`pinned_apps_ctl.py`, `taskbar_ctl.sh`, `record_ctl.sh`, `clipboard_ctl.sh`, `power_ctl.sh`, etc.).

### `facade/`

Stable public compatibility commands used by WM keybinds, startup files, and HakuMenu actions, for example:

```text
backend_switcher.sh
statusbar_manager.sh
taskbar_manager.sh
dockbar_manager.sh
change_theme.sh
niri_animation_switcher.sh
wallpaper_select.sh
settings_manager.sh
shutdown.sh
exit.sh
record.sh
display_share.sh
clipboard_menu.sh
emoji_menu.sh
shell_switcher.sh
gen_shortcut.sh
hakumenu.sh
launcher.sh
task_manager.sh
window_navigator.sh
notif.sh
```

A facade may route Classic interactive flows to `classic/` while exposing explicit headless subcommands through `shared/` or `hikai/`.

### `lib/`

Shared sourced helpers and schema libraries such as `haku_state.sh`, `haku_cache.sh`, `haku_state.py`, `haku_theme.sh`, `haku_backend_lib.sh`, `haku_appearance.sh`, and `haku_pick.sh`.

## Flattened deployment & `HAKU_BIN_DIR`

`scripts/core.sh` deploys the `registry_core_files` catalog into `$HAKU_BIN_DIR` (default `$HOME/.local/bin`). A checkout catalogs tracked `.sh` and `.py` files. A source archive enumerates regular `.sh` and `.py` files. Both exclude interpreter and tool cache directories. Copy mode preserves file content and symlink mode points to the source file.

```text
src/core/facade/wallpaper_select.sh   -> $HAKU_BIN_DIR/wallpaper_select.sh
src/core/shared/wallpaper_ctl.sh      -> $HAKU_BIN_DIR/wallpaper_ctl.sh
src/core/classic/wallpaper_rofi.sh    -> $HAKU_BIN_DIR/wallpaper_rofi.sh
```

Therefore source paths are **not** part of the runtime public API, and every file under `src/core/` must have a globally unique basename. A basename collision is a deployment error.

Runtime scripts and Quickshell (`Env.binDir`) resolve internal commands directly via `HAKU_BIN_DIR` (defaulting to `$HOME/.local/bin`) without multi-path fallback loops.

### Knowledge catalogs

`src/core/.hakuspace-core.json` lists the relative paths managed by HakuSpace. Its schema has `owner` (`hakuspace`), `version` (integer `1`) and `paths` (sorted, unique strings with a scope and basename). Doctor and deployment compare it with the live registry. Regenerate it after catalog changes using the command below. In a checkout, stage new core files before generating the catalog so the registry can see them.

```bash
HAKU_DIR="$PWD" bash -o pipefail -c 'source scripts/variables.sh; registry_core_files | python3 scripts/core_metadata.py "$SOURCE_CORE" --write-source-catalog'
```

Core deployment atomically publishes `$HAKU_BIN_DIR/.hakuspace-core.json` after verifying the destinations. The installation manifest has the same `owner` and `version`, a `mode` (`copy` or `symlink`), and `entries` mapping each catalog path to its SHA-256 metadata prefix digest. Symlink installs also contain the canonical `source_root` ending in `src/core`. The `revision` is the SHA-256 of the remaining JSON serialized with sorted keys, ASCII escaping, and no separator whitespace. Both catalogs are limited to 256 entries and 65,536 bytes. Each digest covers bytes through the metadata block plus the shortest lookahead needed to detect an adjacent metadata field, capped at 1,024 bytes. This excludes script bodies from validation and does not attest to runtime code or grant authority to invoke it.

Doctor checks the manifest and its current copies or symlink targets. Deploying core again refreshes a stale or missing manifest. A symlink manifest is removed with its source checkout's core links. Copy-mode unlink preserves installed regular files and their manifest. Older installations without a manifest remain usable as desktop installations and require an updated core deployment for verified discovery.

### Hikai Settings controller attestation

The Settings protocol uses `hikai_settings_ctl.py settings-protocol`. The source files `.hakuspace-settings.json` and `.hakuspace-settings-owner.json` identify the fixed read and mutation-owner providers and record the SHA-256 digest of `hikai_settings_ctl.py`. Core deployment verifies the digests and publishes corresponding per-bin attestations with the K2 manifest revision. Doctor checks the records. A source archive without an attestation can still install K2 metadata. Refresh the committed attestations after intentional controller edits.

```bash
HAKU_DIR="$PWD" bash -o pipefail -c 'source scripts/variables.sh; registry_core_files | python3 scripts/core_metadata.py "$SOURCE_CORE" --write-settings-attestation'
HAKU_DIR="$PWD" bash -o pipefail -c 'source scripts/variables.sh; registry_core_files | python3 scripts/core_metadata.py "$SOURCE_CORE" --write-settings-owner-attestation'
```

This attestation binds the local provider to the audited controller contents at publication. It relies on ownership and write permissions of the selected local files. It does not grant authority to invoke another script or any controller write action.

## Metadata version 1

Every cataloged source has three consecutive comment lines.

```text
# HAKU-DESC: Opens the application or emoji launcher for the active shell backend.
# HAKU-META: {"v":1,"scope":"facade","kind":"command","domain":"launcher","interface":"launcher.sh"}
# HAKU-TAGS: apps, emoji, picker
```

- Place the block at the start of the file or immediately after the original shebang. If Python declares an encoding on its original first or second line, keep that prologue in place and put the block immediately after it. Preserve a Python UTF-8 BOM if present. Keep existing notices, Python docstrings and file modes. Sourced files can retain their existing prologue.
- Encode the three lines in UTF-8 with a final LF. CRLF is accepted for existing files that use it. The preamble through the end of `HAKU-TAGS`, including any shebang or encoding lines and newline bytes, is at most **768 bytes**. Read at most **1,024 bytes** from a regular file, resolving deployed symlinks. The three fields appear in order, exactly once, with the shown prefixes, colon and space. The block ends after the tags line. An immediately following `# HAKU-*:` line is invalid.
- `HAKU-DESC` contains 1–180 printable characters with no leading or trailing whitespace. `HAKU-META` contains one JSON object with exactly the four required fields and the optional `interface` field. Duplicate JSON keys are invalid. `v` is the JSON integer `1`. `scope` is the first source directory below `src/core/`. `kind` uses the vocabulary below. `domain` is a lowercase ASCII slug of at most 32 characters.
- `HAKU-TAGS` contains 1–8 distinct lowercase ASCII slugs, each at most 32 characters, separated by a comma and a single space. A slug starts with a letter, uses letters and digits, and may have single hyphens between segments.
- `interface` is a lookup ID for a structured interface record, when available. It starts with a lowercase ASCII letter and contains at most 63 lowercase letters, digits, dots, underscores or hyphens. The initial IDs are flattened basenames, also used as `id` in the V6 cross-repository `core-inventory.json`.

| Role | Meaning | Allowed source scopes |
|---|---|---|
| `command` | Public interactive or CLI entrypoint, including keybind commands | `facade`, `shared` |
| `adapter` | Frontend or script-mode adapter for a separate controller | `classic`, `facade` |
| `controller` | Internal one-shot operation, query, launcher or migration | `classic`, `hikai`, `shared`, `lib` |
| `service` | Owner or provider of a long-running process, loop or stream | `classic`, `hikai`, `shared` |
| `library` | Primarily sourced or imported API, optionally with a secondary CLI | `classic`, `hikai`, `shared`, `lib` |

Treat discovery data as descriptive text. Execution authorization and provider capabilities belong to their own trusted policy. Scope describes the source role or placement. Consult the interface record for shell and compositor constraints on individual operations.

HakuSpace Doctor checks source headers and their flattened installed counterparts in copy and symlink modes. The following checkout command runs source-only metadata validation.

```bash
HAKU_DIR="$PWD" bash -o pipefail -c 'source scripts/variables.sh; registry_core_files | python3 scripts/core_metadata.py "$SOURCE_CORE"'
```

## Change rules

When adding or refactoring a command family:

1. keep an existing public basename stable unless an explicit compatibility facade remains;
2. place Classic-only UI/controllers in `classic/`, Hikai-only controllers in `hikai/`, and cross-shell logic in `shared/`;
3. keep public routing in `facade/` when a compatibility command already exists;
4. do not duplicate backend mutations in the frontend;
5. resolve sibling scripts via `HAKU_BIN_DIR` (`$HOME/.local/bin`);
6. verify no basename collision and run deployment/validation checks after moving or renaming files.
