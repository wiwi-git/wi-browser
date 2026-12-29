#!/bin/sh
# 배포용 앱을 만든다. 사용법: scripts/release.sh [--install]
# --install은 응용 프로그램 폴더에 넣거나, 있던 앱을 새것으로 바꾼다. 이전 앱은 build/previous에 남긴다.
#
# 서명은 키체인에서 Developer ID → Apple Development → 임시 서명 순으로 고른다. WI_SIGN으로 정할 수도 있다.
# Developer ID로 서명했고 WI_NOTARY에 notarytool 키체인 프로필 이름을 주면 공증까지 한다.
set -eu
cd "$(dirname "$0")/.."
find_identity() { security find-identity -v -p codesigning | sed -n "s/.*\"\($1: .*\)\"/\1/p" | head -1; }
sign="${WI_SIGN:-$(find_identity 'Developer ID Application')}"
[ -n "$sign" ] || sign="$(find_identity 'Apple Development')"
[ -n "$sign" ] || sign="-"

app="build/release/WiBrowser.app"
WI_SIGN="$sign" scripts/bundle.sh release "$app"
codesign --verify --deep --strict "$app"

case "$sign" in
"Developer ID Application"*)
  if [ -n "${WI_NOTARY:-}" ]; then
    zip="build/release/WiBrowser.zip"
    ditto -c -k --keepParent "$app" "$zip"
    xcrun notarytool submit "$zip" --keychain-profile "$WI_NOTARY" --wait
    xcrun stapler staple "$app"
    ditto -c -k --keepParent "$app" "$zip"
  else
    echo "공증하지 않았습니다. WI_NOTARY에 키체인 프로필 이름을 주세요." >&2
  fi ;;
*) echo "이 맥에서만 쓸 수 있는 서명입니다. 다른 사람에게 주려면 Developer ID 인증서와 공증이 필요합니다." >&2 ;;
esac

[ "${1:-}" = "--install" ] || exit 0
target="${WI_INSTALL_DIR:-/Applications}/WiBrowser.app"
if pgrep -f "$target/Contents/MacOS/WiBrowser" >/dev/null; then
  echo "설치된 앱이 실행 중입니다. 종료한 뒤 다시 하세요: $target" >&2
  exit 1
fi
if [ -e "$target" ]; then
  id="$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist" 2>/dev/null || true)"
  # dev.wi.browser는 처음에 쓰던 ID다.
  if [ "$id" != "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" ] && [ "$id" != "dev.wi.browser" ]; then
    echo "이름이 같은 다른 앱이 있어 바꾸지 않았습니다: $target" >&2
    exit 1
  fi
fi
# 복사가 끝난 뒤에 바꿔치기해, 도중에 실패해도 쓰던 앱이 남는다.
new="$target.new"
rm -rf "$new"
ditto "$app" "$new"
if [ -e "$target" ]; then
  rm -rf build/previous
  mkdir -p build/previous
  mv "$target" build/previous/WiBrowser.app
fi
mv "$new" "$target"
echo "설치했습니다: $target"
