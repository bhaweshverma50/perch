#!/bin/bash
# Build Perch as a minimal .app bundle, sign it with the stable Apple Development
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

# Release build, always: -Onone made every spring visibly hitch. Debug belongs in
# `swift test`, not on screen.
swift build -c release

APP="$HOME/Applications/Perch.app"
BIN=.build/release/Perch

osascript -e 'tell application "Perch" to quit' 2>/dev/null || true
pkill -x Perch 2>/dev/null || true
launchctl remove com.perch.app 2>/dev/null || true
sleep 0.5

# Vendored MediaRemote adapter (universal now-playing): compile the framework
# with bare clang when sources changed, stage script + framework into Resources.
VENDOR=vendor/mediaremote-adapter
MRA_OUT=.build/vendor/MediaRemoteAdapter.framework
if [ ! -f "$MRA_OUT/MediaRemoteAdapter" ] || \
   [ -n "$(find "$VENDOR/src" "$VENDOR/include" -newer "$MRA_OUT/MediaRemoteAdapter" -print -quit 2>/dev/null)" ]; then
    mkdir -p "$MRA_OUT"
    clang -dynamiclib -fobjc-arc \
        -I "$VENDOR/include" -I "$VENDOR/src" \
        "$VENDOR"/src/adapter/*.m "$VENDOR"/src/private/MediaRemote.m "$VENDOR"/src/utility/*.m \
        -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
        -o "$MRA_OUT/MediaRemoteAdapter"
    echo "built MediaRemoteAdapter.framework"
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Sources/Perch/Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN" "$APP/Contents/MacOS/Perch"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Pixel-pet sprite sheets (PNG + manifest), loaded at runtime via Bundle.main.resourcePath.
rm -rf "$APP/Contents/Resources/sprites"
mkdir -p "$APP/Contents/Resources/sprites"
cp -R assets/sprites/. "$APP/Contents/Resources/sprites/"
cp "$VENDOR/bin/mediaremote-adapter.pl" "$APP/Contents/Resources/"
cp "$VENDOR/LICENSE" "$APP/Contents/Resources/mediaremote-adapter-LICENSE"
rm -rf "$APP/Contents/Resources/MediaRemoteAdapter.framework"
cp -R "$MRA_OUT" "$APP/Contents/Resources/"

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
if [ -n "${IDENTITY:-}" ]; then
    codesign --force --sign "$IDENTITY" "$APP"
else
    echo "warning: no Apple Development identity — ad-hoc signing (TCC grants reset per build)"
    codesign --force --sign - "$APP"
fi

open "$APP"
echo "Perch running from $APP"
