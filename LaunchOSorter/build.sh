#!/bin/zsh
# Builds LaunchOSorter.app into ~/Applications. Requires Xcode (the SwiftUI macros are not in the Command Line Tools).
set -euo pipefail
cd "${0:A:h}"

# Use the full Xcode toolchain even when xcode-select points to the Command Line Tools.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == */CommandLineTools && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

APP="$HOME/Applications/LaunchOSorter.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -parse-as-library Sources/*.swift -lsqlite3 -o "$APP/Contents/MacOS/LaunchOSorter"

# Icon: regenerate AppIcon.icns from icon.swift when missing or older than the drawing code.
if [[ ! -f AppIcon.icns || icon.swift -nt AppIcon.icns ]]; then
    TMP=$(mktemp -d)
    swift icon.swift "$TMP/icon.png"
    mkdir -p screenshots && cp "$TMP/icon.png" screenshots/icon.png
    mkdir "$TMP/AppIcon.iconset"
    for s in 16 32 128 256 512; do
        sips -z $s $s "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
        sips -z $((s * 2)) $((s * 2)) "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$TMP/AppIcon.iconset" -o AppIcon.icns
    rm -rf "$TMP"
fi
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>LaunchOSorter</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>local.launchsorter</string>
    <key>CFBundleName</key><string>LaunchOSorter</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.1</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built: $APP"
