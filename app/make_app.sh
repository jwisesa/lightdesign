#!/bin/sh
# Wraps the SwiftPM executable in an .app bundle so macOS treats it as an application.
set -e
cd "$(dirname "$0")"
swift build -c release
A=build/SetLight.app
mkdir -p "$A/Contents/MacOS"
rm -f "$A/Contents/MacOS/SetLightApp"   # a new file: overwriting in place would crash a running copy
cp .build/release/SetLightApp "$A/Contents/MacOS/SetLightApp"
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SetLightApp</string>
<key>CFBundleIdentifier</key><string>local.setlight.app</string>
<key>CFBundleName</key><string>SetLight</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSMinimumSystemVersion</key><string>15.0</string>
</dict></plist>
P
codesign -s - --force "$A"
echo "$PWD/$A"
