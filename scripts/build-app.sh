#!/bin/bash
# Builds VoicePilot.app next to this folder. No Xcode needed, just the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP="VoicePilot.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/VoicePilot "$APP/Contents/MacOS/VoicePilot"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>VoicePilot</string>
  <key>CFBundleDisplayName</key><string>VoicePilot</string>
  <key>CFBundleIdentifier</key><string>local.voicepilot.app</string>
  <key>CFBundleExecutable</key><string>VoicePilot</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>VoicePilot listens only while you hold Right Option. Speech is turned into text on this Mac.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>VoicePilot turns your speech into text on this Mac.</string>
  <key>NSAppleEventsUsageDescription</key><string>VoicePilot can run your Shortcuts when you ask.</string>
</dict>
</plist>
PLIST
# Sign with the local "VoicePilot Local" certificate when it exists, so macOS sees
# every build as the same app and keeps its Accessibility permission. Otherwise
# sign ad hoc (then each rebuild needs the permission again).
IDENTITY=$(security find-identity -p codesigning 2>/dev/null | awk '/"VoicePilot Local"/ {print $2; exit}')
codesign --force --deep --sign "${IDENTITY:--}" --identifier local.voicepilot.app "$APP"
if [ -n "$IDENTITY" ]; then echo "Signed with VoicePilot Local"; else echo "Signed ad hoc"; fi
echo "Built $(pwd)/$APP"
