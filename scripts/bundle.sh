#!/bin/sh
# build/WiBrowser.app을 만든다. 사용법: scripts/bundle.sh [debug|release]
set -eu
cd "$(dirname "$0")/.."
config="${1:-debug}"
swift build -c "$config"
bin="$(swift build -c "$config" --show-bin-path)"
app=build/WiBrowser.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin/WiBrowser" "$bin/wi-mcp" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.wi.browser</string>
<key>CFBundleName</key><string>wi-browser</string>
<key>CFBundleExecutable</key><string>WiBrowser</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
</dict></plist>
P
codesign --force --sign - "$app/Contents/MacOS/wi-mcp"
codesign --force --sign - "$app"
echo "$app"
