#!/bin/bash
# 배포용 DMG 만들기: build.sh 로 유니버설 앱을 빌드한 뒤
# 앱 + Applications 바로가기 + 설치 안내가 든 DMG 를 dist/ 에 만든다.
# macOS 기본 도구(hdiutil)만 사용합니다.
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
APP_NAME="AllDict"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
DIST="$ROOT/dist"
STAGE="$ROOT/build/dmg-stage"
DMG="$DIST/$APP_NAME-$VERSION.dmg"

./build.sh

echo "▸ DMG 구성"
rm -rf "$STAGE"
mkdir -p "$STAGE" "$DIST"
ditto "$ROOT/build/$APP_NAME.app" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
cp "$ROOT/Resources/설치 방법.txt" "$STAGE/설치 방법.txt"
cp "$ROOT/LICENSE" "$STAGE/LICENSE.txt"

rm -f "$DMG"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" \
  -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null
rm -rf "$STAGE"

( cd "$DIST" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256" )
echo "✓ 완료: $DMG"
cat "$DMG.sha256"
