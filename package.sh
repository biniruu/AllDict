#!/bin/bash
# 배포용 DMG 만들기: build.sh 로 유니버설 앱을 빌드한 뒤
# 앱 + Applications 바로가기 + 설치 안내가 든 DMG 를 dist/ 에 만든다.
# macOS 기본 도구(hdiutil, swiftc)만 사용합니다.
#
# 사용법:
#   ./package.sh --init-key  # 처음 한 번: 서명 키를 로그인 키체인에 만들고 공개 키를 Info.plist 에 기록
#   ./package.sh             # DMG 와 .sha256, .sig(서명) 생성
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
APP_NAME="AllDict"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
DIST="$ROOT/dist"
STAGE="$ROOT/build/dmg-stage"
DMG="$DIST/$APP_NAME-$VERSION.dmg"
SIGNER="$ROOT/build/sign_update"

# 서명 도구. 바뀌지 않았으면 다시 빌드하지 않는다 (키체인 접근 허용이 유지되도록)
if [ ! -f "$SIGNER" ] || [ Scripts/sign_update.swift -nt "$SIGNER" ] || [ Sources/UpdateSignature.swift -nt "$SIGNER" ]; then
  mkdir -p "$ROOT/build"
  swiftc -O -parse-as-library Scripts/sign_update.swift Sources/UpdateSignature.swift -o "$SIGNER"
fi

if [ "${1:-}" = "--init-key" ]; then
  PUBLIC_KEY="$("$SIGNER" key)"
  /usr/bin/plutil -replace UpdatePublicKey -string "$PUBLIC_KEY" Resources/Info.plist
  echo "✓ 공개 키를 Info.plist 에 기록했습니다: $PUBLIC_KEY"
  echo "  비밀 키는 로그인 키체인의 'AllDict 업데이트 서명 키' 입니다. 잃어버리면 이미 설치된 앱이"
  echo "  새 버전을 내려받지 못하므로 안전한 곳에 백업하세요."
  exit 0
fi

PUBLIC_KEY="$(/usr/libexec/PlistBuddy -c 'Print :UpdatePublicKey' Resources/Info.plist)"
if [ -z "$PUBLIC_KEY" ]; then
  echo "서명 키가 없습니다. 먼저 ./package.sh --init-key 를 실행하세요."
  exit 1
fi

./build.sh

echo "▸ DMG 구성"
rm -rf "$STAGE"
mkdir -p "$STAGE" "$DIST"
ditto "$ROOT/build/$APP_NAME.app" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
cp "$ROOT/Resources/설치 방법.txt" "$STAGE/설치 방법.txt"
cp "$ROOT/LICENSE" "$STAGE/LICENSE.txt"

rm -f "$DMG" "$DMG.sig"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" \
  -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null
rm -rf "$STAGE"

( cd "$DIST" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256" )
"$SIGNER" sign "$DMG" "$VERSION" "$PUBLIC_KEY" > "$DMG.sig.tmp"
mv "$DMG.sig.tmp" "$DMG.sig"
echo "✓ 완료: $DMG"
cat "$DMG.sha256"
echo "릴리스에 DMG 와 함께 $(basename "$DMG").sig 도 올려야 앱에서 내려받을 수 있습니다."
