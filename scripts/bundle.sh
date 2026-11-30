#!/bin/sh
# Build MUFFIN.app (release) into ./build
set -e
cd "$(dirname "$0")/.."
swift build -c release --product MuffinApp
swift build -c release --product muffin
BIN=$(swift build -c release --show-bin-path)
APP=build/MUFFIN.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/MuffinApp" "$APP/Contents/MacOS/MUFFIN"
cp "$BIN/muffin" "$APP/Contents/MacOS/muffin-cli"  # case-insensitive FS: must not be "muffin"
cp -R "$BIN/Muffin_MuffinCore.bundle" "$APP/Contents/Resources/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
cp -R LICENSES "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>MUFFIN</string>
  <key>CFBundleDisplayName</key><string>MUFFIN</string>
  <key>CFBundleIdentifier</key><string>io.github.muffin-usb</string>
  <key>CFBundleExecutable</key><string>MUFFIN</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>GPLv3. Based on Rufus by Pete Batard.</string>
</dict></plist>
EOF
codesign --force --deep --sign - "$APP"
echo "Built $APP"
