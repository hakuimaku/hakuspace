#!/usr/bin/env bash
# HAKU-DESC: Posts the configured startup greeting after the session notification service is available.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"notifications","interface":"welcome.sh"}
# HAKU-TAGS: welcome, startup, notification

[ -f "$HOME/hakucfg/setting.sh" ] && source "$HOME/hakucfg/setting.sh"

if [[ "$WELCOME_MSG" == true ]]; then
    sleep 2
    # Wait for the selected shell's server without activating a competing daemon.
    gdbus wait --session --timeout 10 org.freedesktop.Notifications || exit 1
    notify-send "My master, $USER!" "Have a good day ✨" -i face-smile
fi

