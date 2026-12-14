#!/usr/bin/env bash
# HAKU-DESC: Starts the installed MATE Polkit authentication agent from the supported distro path.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"session","interface":"polkit_start.sh"}
# HAKU-TAGS: polkit, authentication, startup

# NixOS
if POLKIT_BIN=$(ls -d /nix/store/*-mate-polkit-*/libexec/polkit-mate-authentication-agent-1 2>/dev/null | head -n 1) && [ -n "$POLKIT_BIN" ]; then
    exec "$POLKIT_BIN"
# Arch Linux
elif [ -f /usr/lib/mate-polkit/polkit-mate-authentication-agent-1 ]; then
    exec /usr/lib/mate-polkit/polkit-mate-authentication-agent-1
# Fedora
elif [ -f /usr/libexec/polkit-mate-authentication-agent-1 ]; then
    exec /usr/libexec/polkit-mate-authentication-agent-1
else
    echo "Error: mate-polkit binary not found!" >&2
    notify-send "Error: mate-polkit binary not found!"
    exit 1
fi