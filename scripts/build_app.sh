#!/bin/bash
# Builds "Personal Reminders.app" (release, x86_64) into ./build. Pass --install to also copy it to /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Reminders"               # executable name
DISPLAY_NAME="Personal Reminders"  # bundle name (avoids clashing with Apple's Reminders.app)
BUNDLE_ID="com.personal.reminders"
VERSION="1.0"
BUILD_DIR="build"
APP="$BUILD_DIR/$DISPLAY_NAME.app"
ARCH="$(uname -m)"

echo "==> Building ($ARCH, release)"
swift build -c release --arch "$ARCH"
BIN="$(swift build -c release --arch "$ARCH" --show-bin-path)/$APP_NAME"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"

cp Examples/PersonalAdmin.md "$APP/Contents/Resources/PersonalAdmin.md"

echo "==> Generating icon"
TMP="$(mktemp -d)"
swiftc -O -o "$TMP/make_icon" scripts/make_icon.swift
"$TMP/make_icon" "$TMP/AppIcon.iconset"
iconutil -c icns "$TMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$TMP"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$DISPLAY_NAME</string>
    <key>CFBundleDisplayName</key><string>$DISPLAY_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleDocumentTypes</key>
    <array><dict>
        <key>CFBundleTypeName</key><string>Markdown</string>
        <key>CFBundleTypeRole</key><string>Viewer</string>
        <key>LSHandlerRank</key><string>Alternate</string>
        <key>CFBundleTypeExtensions</key><array><string>md</string><string>markdown</string></array>
        <key>LSItemContentTypes</key><array><string>net.daringfireball.markdown</string></array>
    </dict></array>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing"
codesign --force --deep --sign - "$APP"
codesign --verify --verbose=1 "$APP"

echo "Built $APP"
if [[ "${1:-}" == "--install" ]]; then
    echo "==> Installing to /Applications"
    rm -rf "/Applications/$DISPLAY_NAME.app"
    cp -R "$APP" "/Applications/$DISPLAY_NAME.app"
    echo "Installed /Applications/$DISPLAY_NAME.app"
fi
