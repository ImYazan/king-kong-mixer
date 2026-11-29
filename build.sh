#!/bin/bash
# Builds King Kong Mixer.app and installs it to /Applications.
# Requires only the Xcode Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

NAME="King Kong Mixer"
EXE="KingKongMixer"
APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling..."
swiftc -O -swift-version 5 -parse-as-library -module-name "$EXE" \
    -target "$(uname -m)-apple-macos15.0" \
    Sources/*.swift -o "$APP/Contents/MacOS/$EXE"

cp Info.plist "$APP/Contents/Info.plist"

if [ ! -f Resources/AppIcon.icns ]; then
    echo "Drawing app icon..."
    mkdir -p Resources
    swift Tools/make_icon.swift Resources/AppIcon.iconset >/dev/null
    iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
    rm -rf Resources/AppIcon.iconset
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"

if [ "${1:-}" != "--no-install" ]; then
    mkdir -p "/Applications"
    pkill -x "$EXE" 2>/dev/null && sleep 1 || true
    rm -rf "/Applications/$NAME.app"
    cp -R "$APP" "/Applications/"
    echo "Installed to /Applications/$NAME.app"
fi
