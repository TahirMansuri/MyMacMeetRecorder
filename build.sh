#!/bin/bash
# Builds MyMacMeetRecorder and creates the installer MyMacMeetRecorder.dmg.
# Nothing installed is touched until the build and the .dmg have both succeeded.
set -euo pipefail
cd "$(dirname "$0")"
ID="io.github.tahirmansuri.MyMacMeetRecorder"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/stage"
APP="$STAGE/MyMacMeetRecorder.app"

compile() {
  xcrun swiftc -O -swift-version 5 -suppress-warnings \
    -target "$1-apple-macos15.0" Sources/*.swift -o "$WORK/MyMacMeetRecorder-$1"
}

echo "Building MyMacMeetRecorder (this can take a few minutes)..."
NATIVE="$(uname -m)"
if ! compile "$NATIVE"; then
  echo
  echo "BUILD FAILED. Your installed MyMacMeetRecorder was not changed."
  exit 1
fi
if [ "$NATIVE" = arm64 ]; then OTHER=x86_64; else OTHER=arm64; fi
if compile "$OTHER" 2>/dev/null; then
  lipo -create "$WORK/MyMacMeetRecorder-$NATIVE" "$WORK/MyMacMeetRecorder-$OTHER" -output "$WORK/MyMacMeetRecorder"
else
  echo "Note: this copy will only run on $NATIVE Macs."
  cp "$WORK/MyMacMeetRecorder-$NATIVE" "$WORK/MyMacMeetRecorder"
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$WORK/MyMacMeetRecorder" "$APP/Contents/MacOS/MyMacMeetRecorder"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleName</key><string>My Mac Meet Recorder</string>
  <key>CFBundleExecutable</key><string>MyMacMeetRecorder</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSMicrophoneUsageDescription</key><string>To record your voice in the meeting.</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"

ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "MyMacMeetRecorder" -srcfolder "$STAGE" -format UDZO -ov "$WORK/MyMacMeetRecorder.dmg"
mv -f "$WORK/MyMacMeetRecorder.dmg" MyMacMeetRecorder.dmg

# On GitHub's build machine there is nothing installed to replace.
if [ -n "${GITHUB_ACTIONS:-}" ]; then exit 0; fi

if pgrep -x MyMacMeetRecorder >/dev/null; then
  echo "My Mac Meet Recorder is open. Quit it before you replace it."
fi
open MyMacMeetRecorder.dmg
echo "Done. Installer: $PWD/MyMacMeetRecorder.dmg"
echo "In the window that opened, drag MyMacMeetRecorder onto Applications, then open it from there."
