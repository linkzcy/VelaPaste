#!/bin/bash
set -euo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd "$(dirname "$0")"
OUT="${1:-$PWD/build}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
APP="$OUT/VelaPaste.app"
mkdir -p "$APP/Contents/"{MacOS,Resources}
cp Info.plist "$APP/Contents/Info.plist"
if [[ ! -f "$OUT/AppIcon.icns" || Icon.swift.in -nt "$OUT/AppIcon.icns" ]]; then
  cp Icon.swift.in "$OUT/Icon.swift"
  swift -module-cache-path "$OUT/modules" "$OUT/Icon.swift" "$OUT/AppIcon.iconset"
  iconutil -c icns "$OUT/AppIcon.iconset" -o "$OUT/AppIcon.icns"
fi
cp "$OUT/AppIcon.icns" "$APP/Contents/Resources/"
swiftc -swift-version 5 -target arm64-apple-macos14 -module-cache-path "$OUT/modules" -O -whole-module-optimization *.swift -o "$APP/Contents/MacOS/VelaPaste"
codesign --force --deep --sign - --identifier local.shitie.Paste "$APP"
codesign --verify --deep --strict "$APP"
