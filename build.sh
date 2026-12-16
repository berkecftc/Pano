#!/bin/bash
# Pano.app paketini build/ altına üretir.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
bin="$(swift build -c release --show-bin-path)/Pano"
app=build/Pano.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build
if [ ! -f Resources/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
  rm -rf build/AppIcon.iconset
fi
cp "$bin" "$app/Contents/MacOS/Pano"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# PANO_SIGN_ID ile kendi sertifikan verilebilir; yoksa yerel (ad-hoc) imza.
codesign --force --sign "${PANO_SIGN_ID:--}" "$app"
echo "Hazır: $app"
