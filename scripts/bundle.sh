#!/bin/sh
# 앱을 만든다. 사용법: scripts/bundle.sh [debug|release] [만들 위치]
# 위치를 생략하면 build/WiBrowser.app이다. WI_SIGN에 인증서 이름을 주면 그것으로 서명한다. 생략하면 임시 서명이다.
set -eu
cd "$(dirname "$0")/.."
config="${1:-debug}"
swift build -c "$config"
bin="$(swift build -c "$config" --show-bin-path)"
app="${2:-build/WiBrowser.app}"
case "$app" in /*) ;; *) app="$PWD/$app" ;; esac
if pgrep -f "$app/Contents/MacOS/WiBrowser" >/dev/null; then
  echo "앱이 실행 중입니다. 종료한 뒤 다시 만드세요: $app" >&2
  exit 1
fi
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin/WiBrowser" "$bin/wi-mcp" "$app/Contents/MacOS/"
version="0.1.0"
build="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.wi.browser</string>
<key>CFBundleName</key><string>wi-browser</string>
<key>CFBundleExecutable</key><string>WiBrowser</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSCameraUsageDescription</key><string>웹사이트의 영상 통화에 카메라를 씁니다.</string>
<key>NSMicrophoneUsageDescription</key><string>웹사이트의 통화에 마이크를 씁니다.</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
</dict></plist>
P
sign="${WI_SIGN:--}"
if [ "$sign" = "-" ]; then
  codesign --force --sign - "$app/Contents/MacOS/wi-mcp"
  codesign --force --sign - "$app"
else
  case "$sign" in "Developer ID"*) time="--timestamp" ;; *) time="--timestamp=none" ;; esac
  codesign --force --options runtime "$time" --sign "$sign" "$app/Contents/MacOS/wi-mcp"
  codesign --force --options runtime "$time" --entitlements scripts/WiBrowser.entitlements --sign "$sign" "$app"
fi
echo "$app"
