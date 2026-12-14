#!/usr/bin/env bash
# HAKU-DESC: Launches the configured HTTPS browser desktop entry or falls back to xdg-open.
# HAKU-META: {"v":1,"scope":"shared","kind":"command","domain":"launcher","interface":"open_browser.sh"}
# HAKU-TAGS: browser, https, desktop

# This script opens the default web browser or the browser set for handling HTTPS links.

browser_desktop="$(xdg-mime query default x-scheme-handler/https 2>/dev/null)"
if [[ -n "$browser_desktop" ]]; then
    gtk-launch "$browser_desktop"
else
    xdg-open https:   # fallback
fi