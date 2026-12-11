#!/bin/zsh
# Builds build/Coverlock.app. Pass --install to copy it to /Applications and relaunch it.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
app=build/Coverlock.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Coverlock "$app/Contents/MacOS/Coverlock"
cp Resources/Info.plist "$app/Contents/Info.plist"
ext="$app/Contents/PlugIns/AlbumSaver.appex"
mkdir -p "$ext/Contents/MacOS"
swiftc -target "$(uname -m)-apple-macos26.0" -O -parse-as-library -module-name AlbumSaver -import-objc-header AlbumSaver/Private.h \
  AlbumSaver/Extension.swift Sources/Coverlock/CompactLayout.swift Sources/Coverlock/MotionURL.swift -framework ScreenSaver -framework Foundation -Xlinker -e -Xlinker _NSExtensionMain \
  -o "$ext/Contents/MacOS/AlbumSaver"
cp AlbumSaver/Info.plist "$ext/Contents/"
codesign --force --sign - --entitlements AlbumSaver/Entitlements.plist "$ext"
codesign --force --sign - "$app"
echo "Built $app"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Coverlock || true
  rm -rf /Applications/Coverlock.app
  cp -R "$app" /Applications/Coverlock.app
  pluginkit -a /Applications/Coverlock.app/Contents/PlugIns/AlbumSaver.appex
  open /Applications/Coverlock.app
  echo "Installed and launched /Applications/Coverlock.app"
fi
