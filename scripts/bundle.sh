#!/bin/sh
# Build MUFFIN.app (release, Universal: Apple Silicon + Intel) into ./build
set -e
cd "$(dirname "$0")/.."
ARCHS="--arch arm64 --arch x86_64"
swift build -c release $ARCHS --product MuffinApp
swift build -c release $ARCHS --product muffin
BIN=$(swift build -c release $ARCHS --show-bin-path)
APP=build/MUFFIN.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/MuffinApp" "$APP/Contents/MacOS/MUFFIN"
cp "$BIN/muffin" "$APP/Contents/MacOS/muffin-cli"  # case-insensitive FS: must not be "muffin"
cp -R "$BIN/Muffin_MuffinCore.bundle" "$BIN/Muffin_MuffinApp.bundle" "$APP/Contents/Resources/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
cp -R LICENSES "$APP/Contents/Resources/"
# One empty .lproj per language so macOS offers them (System Settings > Language & Region > Applications)
LANGS=$(ls -d Sources/MuffinApp/Resources/*.lproj | xargs -n1 basename | sed 's/\.lproj$//')
for l in $LANGS; do mkdir -p "$APP/Contents/Resources/$l.lproj"; done
LOCS=$(for l in $LANGS; do printf '    <string>%s</string>\n' "$l"; done)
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
  <key>CFBundleShortVersionString</key><string>1.1.1</string>
  <key>CFBundleVersion</key><string>7</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key>
  <array>
$LOCS
  </array>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>GPLv3. Based on Rufus by Pete Batard.</string>
</dict></plist>
EOF
codesign --force --deep --sign - "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/MUFFIN"))"
