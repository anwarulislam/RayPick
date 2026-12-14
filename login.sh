#!/bin/bash
set -eu
label=io.github.anwarulislam.RayPick
plist="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
case "${1:-}" in
    enable)
        app="${2:-$HOME/Applications/RayPick.app}"
        test -x "$app/Contents/MacOS/RayPick" || { echo "Build RayPick first." >&2; exit 1; }
        mkdir -p "$HOME/Library/LaunchAgents"
        launchctl bootout "$domain/$label" 2>/dev/null || true
        plutil -create xml1 "$plist"
        plutil -insert Label -string "$label" "$plist"
        plutil -insert ProgramArguments -array "$plist"
        plutil -insert ProgramArguments.0 -string /usr/bin/open "$plist"
        plutil -insert ProgramArguments.1 -string -g "$plist"
        plutil -insert ProgramArguments.2 -string "$app" "$plist"
        plutil -insert RunAtLoad -bool true "$plist"
        launchctl bootstrap "$domain" "$plist" || { rm -f "$plist"; exit 1; }
        ;;
    disable)
        launchctl bootout "$domain/$label" 2>/dev/null || true
        rm -f "$plist"
        ;;
    *) echo "Usage: $0 enable|disable" >&2; exit 2 ;;
esac
