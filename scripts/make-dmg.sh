#!/bin/bash
# Builds VoicePilot.app and packs it into dist/VoicePilot-<version>.dmg:
# open the DMG, drag VoicePilot onto Applications, done.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh
VERSION=$(cat VERSION)
OUT="dist/VoicePilot-$VERSION.dmg"
STAGE=$(mktemp -d)
cp -R VoicePilot.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read me first.txt" <<TXT
VoicePilot $VERSION — control your Mac with your voice

1. Drag VoicePilot onto the Applications folder.
2. Open VoicePilot from Applications.
   If macOS says it can't check the app for malicious software:
   open System Settings → Privacy & Security, scroll down, and click "Open Anyway".
   (VoicePilot isn't notarized by Apple yet.)
3. The setup window walks you through the microphone, speech model and
   Accessibility, then lets you try it.

Needs: a Mac with Apple silicon, macOS 26 or later.
Apple Intelligence is optional; without it, built-in commands still work.

Hold Right Option (⌥) and talk. Press Esc to stop.
Everything — speech, screen reading, AI — runs on your Mac.
TXT
mkdir -p dist
rm -f "$OUT"
hdiutil create -volname "VoicePilot $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$OUT" -quiet
rm -rf "$STAGE"
IDENTITY=$(security find-identity -p codesigning 2>/dev/null | awk '/"VoicePilot Local"/ {print $2; exit}')
[ -n "$IDENTITY" ] && codesign --sign "$IDENTITY" "$OUT"
shasum -a 256 "$OUT"
echo "Built $OUT ($(du -h "$OUT" | cut -f1))"
