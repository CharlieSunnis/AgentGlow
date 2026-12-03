#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
MAC_DIR="$ROOT_DIR/native/macos"
OUT_DIR="$ROOT_DIR/dist-native"
APP_NAME="AgentIris"
VERSION="1.0.4"
BUILD_NUMBER="5"
APP_BUNDLE="$OUT_DIR/${APP_NAME}.app"
DMG_PATH="$OUT_DIR/AgentIris-${VERSION}-mac-arm64.dmg"

rm -rf "$APP_BUNDLE" "$OUT_DIR"/AgentGlow.app "$OUT_DIR"/AgentGlow-*-mac-*.dmg "$OUT_DIR"/AgentIris-*-mac-*.dmg "$OUT_DIR/dmg-stage"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

echo "1) Compiling pure ARM64 magsafe_led SMC helper..."
clang -O2 -Wall -Wextra -arch arm64 \
  -framework IOKit -framework CoreFoundation \
  "$MAC_DIR/Helper/magsafe_led.c" \
  -o "$APP_BUNDLE/Contents/Resources/magsafe_led"
chmod +x "$APP_BUNDLE/Contents/Resources/magsafe_led"

echo "2) Compiling pure ARM64 SwiftUI Liquid Glass macOS app..."
SOURCES=(
  "$MAC_DIR/Sources/Localization.swift"
  "$MAC_DIR/Sources/StateEngine.swift"
  "$MAC_DIR/Sources/HttpServer.swift"
  "$MAC_DIR/Sources/CustomPatterns.swift"
  "$MAC_DIR/Sources/QuietHours.swift"
  "$MAC_DIR/Sources/EdgeIrisOverlay.swift"
  "$MAC_DIR/Sources/UpdateChecker.swift"
  "$MAC_DIR/Sources/MagSafeDriver.swift"
  "$MAC_DIR/Sources/AgentIntegrations.swift"
  "$MAC_DIR/Sources/WorkBuddyDesktopProbe.swift"
  "$MAC_DIR/Sources/AgentIcons.swift"
  "$MAC_DIR/Sources/PhoneNotifier.swift"
  "$MAC_DIR/Sources/PhonePushView.swift"
  "$MAC_DIR/Sources/PatternEditorView.swift"
  "$MAC_DIR/Sources/AppMain.swift"
)

swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
  -framework AppKit -framework SwiftUI -framework Network -framework ServiceManagement -framework EventKit -framework IOKit \
  "${SOURCES[@]}" -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "3) Writing Info.plist & bundling AppIcon.icns..."
if [ -f "$MAC_DIR/Resources/AppIcon.icns" ]; then
  cp "$MAC_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
cat << EOF > "$APP_BUNDLE/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleLocalizations</key>
  <array>
    <string>en</string>
    <string>zh_CN</string>
  </array>
  <key>CFBundleExecutable</key>
  <string>AgentIris</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.agentiris.macos</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>AgentIris</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSArchitecturePriority</key>
  <array>
    <string>arm64</string>
  </array>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSRemindersFullAccessUsageDescription</key>
  <string>AgentIris uses a dedicated iCloud Reminders list ("AgentIris") to natively push agent alerts to your iPhone and Apple Watch without any third-party app.</string>
  <key>NSRemindersUsageDescription</key>
  <string>AgentIris uses a dedicated iCloud Reminders list ("AgentIris") to natively push agent alerts to your iPhone and Apple Watch without any third-party app.</string>
</dict>
</plist>
EOF

echo "4) Ad-hoc signing app bundle..."
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "5) Creating compressed ARM64 DMG..."
mkdir -p "$OUT_DIR/dmg-stage"
cp -R "$APP_BUNDLE" "$OUT_DIR/dmg-stage/"
ln -s /Applications "$OUT_DIR/dmg-stage/Applications"
hdiutil create -volname "AgentIris" -srcfolder "$OUT_DIR/dmg-stage" -ov -format UDZO "$DMG_PATH" >/dev/null
rm -rf "$OUT_DIR/dmg-stage"

echo "✅ Pure ARM64 Liquid Glass build complete!"
file "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
du -sh "$APP_BUNDLE" "$DMG_PATH"
