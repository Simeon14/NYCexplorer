#!/usr/bin/env bash
# Build the native macOS NYCExplorer app (no Xcode) and install it to /Applications.
# Reuses the tested Core engine + MapKit UI layer with JSON persistence.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/Core/.build/release/NYCExplorerDemo"
DB="$ROOT/Resources/manhattan_streets.sqlite"
APP="/Applications/NYCExplorer.app"

[ -f "$DB" ] || { echo "Missing $DB — run: python3 tools/build_street_db.py --source arcgis -o Resources/manhattan_streets.sqlite"; exit 1; }

echo "Building (release)..."
( cd "$ROOT/Core" && swift build -c release --product NYCExplorerDemo )

echo "Assembling ${APP} ..."
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/NYCExplorerDemo"
cp "$DB" "$APP/Contents/Resources/manhattan_streets.sqlite"
[ -f "$ROOT/Resources/AppIcon.icns" ] && cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
[ -f "$ROOT/Resources/subway_stations.json" ] && cp "$ROOT/Resources/subway_stations.json" "$APP/Contents/Resources/subway_stations.json"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>NYCExplorer</string>
    <key>CFBundleDisplayName</key><string>NYCExplorer</string>
    <key>CFBundleIdentifier</key><string>com.nycexplorer.mac</string>
    <key>CFBundleExecutable</key><string>NYCExplorerDemo</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.navigation</string>
</dict>
</plist>
PLIST

xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
codesign --force --sign - --identifier com.nycexplorer.mac "$APP"
echo "Installed $APP"
echo "Launch from Spotlight/Launchpad, or:  open \"$APP\""
