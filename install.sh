#!/bin/sh
# Builds rgbviz and installs everything the Keyboard RGB app runs.
# Runtime files live outside ~/Documents: macOS blocks an app from reading Documents
# until you approve a prompt, which made the toggle hang.
set -e
cd "$(dirname "$0")"
DEST="$HOME/Library/Application Support/KeyboardRGB"
APP="/Applications/Keyboard RGB.app"

swiftc -O -o rgbviz rgbviz.swift -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Info.plist
mkdir -p "$DEST"
"$DEST/rgb.sh" off >/dev/null 2>&1 || true
cp ColorHoster rgbviz rgb.sh URX_Core75_VIA.json "$DEST/"

rm -rf "$APP"
osacompile -o "$APP" toggle.applescript
# osacompile pre-declares camera/contacts/photos/etc. prompts; the app needs none of them.
for k in $(plutil -convert xml1 -o - "$APP/Contents/Info.plist" | grep -oE 'NS[A-Za-z]+UsageDescription'); do
  plutil -remove "$k" "$APP/Contents/Info.plist"
done
plutil -insert NSAudioCaptureUsageDescription -string "Reads what your Mac is playing to light up the keyboard." "$APP/Contents/Info.plist"
plutil -insert LSUIElement -bool true "$APP/Contents/Info.plist" # no Dock icon
codesign --force --deep -s - "$APP"
echo "Installed. Open \"Keyboard RGB\" to turn the music lighting on or off."
