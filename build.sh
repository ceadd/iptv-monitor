#!/usr/bin/env bash
# Builds "IPTV Monitor.app" (universal: Apple Silicon + Intel) and a zip for sharing.
#   ./build.sh            build into ./build and ./dist
#   ./build.sh --install  also copy the app to /Applications
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="IPTV Monitor"
VERSION=$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/IPTVMonitorCore/Version.swift)
APP="build/$APP_NAME.app"

echo "→ Building IPTV Monitor $VERSION (release, universal)…"
swift build -c release --arch arm64 --arch x86_64 --product IPTVMonitor
BIN_DIR=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)

echo "→ Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/IPTVMonitor" "$APP/Contents/MacOS/IPTVMonitor"
sed "s/__VERSION__/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "→ Signing (ad-hoc)"
# Designated requirement = bundle identifier (not the per-build hash ad-hoc signing uses by default),
# so a Keychain "Always Allow" keeps working across updates instead of prompting after every one.
codesign --force --deep --options runtime --timestamp=none -s - \
  -r='designated => identifier "com.ceadd.iptvmonitor"' "$APP"
codesign --verify --strict "$APP"

mkdir -p dist
ZIP="dist/IPTV-Monitor-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "✓ Built $APP"
echo "✓ Packaged $ZIP"

if [[ "${1:-}" == "--install" ]]; then
  if pgrep -x IPTVMonitor >/dev/null; then
    echo "→ Quitting running IPTV Monitor"
    osascript -e 'tell application id "com.ceadd.iptvmonitor" to quit' || true
    sleep 1
  fi
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" "/Applications/"
  echo "✓ Installed to /Applications/$APP_NAME.app"
fi
