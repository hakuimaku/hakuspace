#!/usr/bin/env bash
# HAKU-DESC: Defines the HakuSpace cache and binary paths for shell callers.
# HAKU-META: {"v":1,"scope":"lib","kind":"library","domain":"storage","interface":"haku_cache.sh"}
# HAKU-TAGS: cache, xdg, paths

# Disposable HakuSpace data always lives below the XDG cache namespace.
HAKU_BIN_DIR="${HAKU_BIN_DIR:-$HOME/.local/bin}"
HAKUSPACE_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/hakuspace"
