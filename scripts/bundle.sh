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
# 번들 ID, 버전, Info.plist는 Xcode 프로젝트와 함께 쓴다.
# 개발용은 이 맥의 링크를 가로채지 않게, 브라우저라고 적지 않은 것을 쓴다.
if [ "$config" = release ]; then plist=scripts/Info.plist; else plist=scripts/Info-Debug.plist; fi
setting() { sed -n "s/.*$1 = \([^;]*\);.*/\1/p" WiBrowser.xcodeproj/project.pbxproj | tr -d '"' | grep -v 'wi-mcp$' | head -1; }
sed -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$(setting PRODUCT_BUNDLE_IDENTIFIER)/" \
  -e "s/\$(MARKETING_VERSION)/$(setting MARKETING_VERSION)/" \
  -e "s/\$(CURRENT_PROJECT_VERSION)/$(git rev-list --count HEAD 2>/dev/null || echo 1)/" \
  "$plist" > "$app/Contents/Info.plist"
if grep -q '\$(' "$app/Contents/Info.plist"; then
  echo "Info.plist에 채우지 못한 값이 있습니다." >&2
  exit 1
fi
mkdir -p "$app/Contents/Resources"
# Finder와 Dock은 파일 이름 대신 여기 적힌 이름을 보인다. Info.plist의 CFBundleDisplayName이 파일 이름과 같아야 한다.
cp -R Sources/WiBrowser/ko.lproj "$app/Contents/Resources/"
if ! message="$(xcrun actool Sources/WiBrowser/AppIcon.icon --compile "$app/Contents/Resources" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist /dev/null 2>&1)" ||
  [ ! -f "$app/Contents/Resources/Assets.car" ]; then
  echo "아이콘을 만들지 못했습니다. $message" >&2
  exit 1
fi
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
