#!/bin/bash
# Builds Dusk.app and installs it to ~/Applications. Usage: ./build.sh [--no-install]
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Dusk.app
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Universal binary (Apple silicon + Intel)
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macos14 -parse-as-library \
    -framework AppKit -framework SwiftUI -framework CoreGraphics -framework CoreLocation \
    Sources/*.swift -o "build/Dusk-$arch"
done
lipo -create build/Dusk-arm64 build/Dusk-x86_64 -output "$APP/Contents/MacOS/Dusk"
rm build/Dusk-arm64 build/Dusk-x86_64
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP" >/dev/null
echo "built $APP"
if [ "${1:-}" != "--no-install" ]; then
  pkill -x Dusk 2>/dev/null && sleep 1 || true
  mkdir -p ~/Applications
  rm -rf ~/Applications/Dusk.app
  cp -R "$APP" ~/Applications/Dusk.app
  echo "installed ~/Applications/Dusk.app"
fi
