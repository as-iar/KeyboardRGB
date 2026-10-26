#!/bin/sh
# Builds "Keyboard RGB.app" (menu bar app) into /Applications.
set -e
cd "$(dirname "$0")"
APP="/Applications/Keyboard RGB.app"
BUILD=$(mktemp -d)/Keyboard\ RGB.app

mkdir -p "$BUILD/Contents/MacOS" "$BUILD/Contents/Resources"
swiftc -O -o "$BUILD/Contents/MacOS/Keyboard RGB" KeyboardRGB.swift
cp ColorHoster URX_Core75_VIA.json AppIcon.icns styles.html "$BUILD/Contents/Resources/"
cat > "$BUILD/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Keyboard RGB</string>
<key>CFBundleIdentifier</key><string>in.aswin.keyboardrgb</string>
<key>CFBundleName</key><string>Keyboard RGB</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.0</string>
<key>LSMinimumSystemVersion</key><string>14.4</string>
<key>LSUIElement</key><true/>
<key>NSAudioCaptureUsageDescription</key><string>Reads what your Mac is playing to light up the keyboard. Audio is never saved or sent anywhere.</string>
</dict></plist>
PLIST
# Sign with a stable identity so macOS keeps the audio/input permissions across rebuilds
# (an ad-hoc signature changes every build and macOS treats it as a new app).
ID=$(security find-identity -v -p codesigning | grep -o '"Apple Development[^"]*"' | head -1 | tr -d '"')
codesign --force --deep -s "${ID:--}" "$BUILD"

osascript -e 'quit app "Keyboard RGB"' 2>/dev/null || true
pkill -INT -x ColorHoster 2>/dev/null || true
sleep 1
rm -rf "$APP"
mv "$BUILD" "$APP"
echo "Installed $APP"
