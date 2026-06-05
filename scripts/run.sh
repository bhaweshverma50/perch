#!/bin/bash
# Build Islet as a minimal .app bundle, sign it with the stable Apple Development
# identity, and launch it via LaunchServices. Hard-won rules baked in:
#
# 1. `open` an .app — the process is its own TCC "responsible process", so
#    Calendar/Camera/Automation prompts actually appear (shell-launched binaries
#    get silently denied; launchd-submitted bare binaries deadlock in dyld when
#    the executable sits in a TCC-protected folder like ~/Downloads, and
#    dev-cert-signed BARE binaries get killed by taskgated — bundles don't).
# 2. Stable signature — TCC grants key on the signing identity; ad-hoc signing
#    resets every permission on every rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build

APP="$HOME/Applications/Islet.app"
BIN=.build/debug/Islet

osascript -e 'tell application "Islet" to quit' 2>/dev/null || true
pkill -x Islet 2>/dev/null || true
launchctl remove com.islet.poc 2>/dev/null || true
sleep 0.5

mkdir -p "$APP/Contents/MacOS"
cp Sources/Islet/Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN" "$APP/Contents/MacOS/Islet"

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
if [ -n "${IDENTITY:-}" ]; then
    codesign --force --sign "$IDENTITY" "$APP"
else
    echo "warning: no Apple Development identity — ad-hoc signing (TCC grants reset per build)"
    codesign --force --sign - "$APP"
fi

open "$APP"
echo "Islet running from $APP"
