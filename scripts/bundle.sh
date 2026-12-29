#!/bin/sh
# 앱을 만든다. 사용법: scripts/bundle.sh [debug|release] [만들 위치]
# 위치를 생략하면 build/WiBrowser.app이다.
set -eu
cd "$(dirname "$0")/.."
config="${1:-debug}"
swift build -c "$config"
bin="$(swift build -c "$config" --show-bin-path)"
app="${2:-build/WiBrowser.app}"
if pgrep -f "$PWD/$app/Contents/MacOS/WiBrowser" >/dev/null; then
  echo "앱이 실행 중입니다. 종료한 뒤 다시 만드세요: $app" >&2
  exit 1
fi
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
<key>NSCameraUsageDescription</key><string>웹사이트의 영상 통화에 카메라를 씁니다.</string>
<key>NSMicrophoneUsageDescription</key><string>웹사이트의 통화에 마이크를 씁니다.</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
</dict></plist>
P
codesign --force --sign - "$app/Contents/MacOS/wi-mcp"
codesign --force --sign - "$app"
echo "$app"
