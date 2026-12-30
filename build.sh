#!/bin/bash
# AllDict 맥 앱 빌드 스크립트
# macOS 기본 도구(swiftc, iconutil, codesign)와 시스템 프레임워크만 사용합니다.
# 외부 패키지를 내려받거나 설치하지 않습니다.
#
# 사용법:
#   ./build.sh            # build/AllDict.app 생성 (유니버설: Apple 실리콘 + Intel)
#   ./build.sh --native   # 현재 Mac 아키텍처만 빌드 (더 빠름)
#   ./build.sh --install  # 빌드 후 /Applications 에 복사
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
APP_NAME="AllDict"
BUILD="$ROOT/build"
APP="$BUILD/$APP_NAME.app"
MIN_OS="13.0"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

ARCHS=(arm64 x86_64)
INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --native) ARCHS=("$(uname -m)") ;;
    --install) INSTALL=1 ;;
    *) echo "알 수 없는 옵션: $arg"; exit 1 ;;
  esac
done

mkdir -p "$BUILD"

# 1) 컴파일
BINARIES=()
for arch in "${ARCHS[@]}"; do
  echo "▸ 컴파일 ($arch)"
  swiftc -O -whole-module-optimization \
    -sdk "$SDK" \
    -target "$arch-apple-macos$MIN_OS" \
    -module-name "$APP_NAME" \
    "$ROOT"/Sources/*.swift \
    -o "$BUILD/$APP_NAME-$arch"
  BINARIES+=("$BUILD/$APP_NAME-$arch")
done

# 2) 아이콘 (한 번만 생성)
if [ ! -f "$BUILD/AppIcon.icns" ]; then
  echo "▸ 아이콘 생성"
  swiftc -O -sdk "$SDK" -target "$(uname -m)-apple-macos$MIN_OS" \
    "$ROOT/Scripts/make_icon.swift" -o "$BUILD/make_icon"
  rm -rf "$BUILD/AppIcon.iconset"
  "$BUILD/make_icon" "$BUILD/AppIcon.iconset" >/dev/null
  iconutil -c icns "$BUILD/AppIcon.iconset" -o "$BUILD/AppIcon.icns"
fi

# 3) .app 번들 구성
echo "▸ 앱 번들 구성"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [ "${#BINARIES[@]}" -gt 1 ]; then
  lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/$APP_NAME"
else
  cp "${BINARIES[0]}" "$APP/Contents/MacOS/$APP_NAME"
fi
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 4) 로컬 서명(ad-hoc) — 로그인 항목 등록에 필요
echo "▸ 서명 (ad-hoc)"
# runtime: 다른 프로그램이 앱에 코드를 끼워 넣지(DYLD_INSERT_LIBRARIES 등) 못하게 한다
codesign --force --sign - --options runtime --timestamp=none "$APP"

rm -f "${BINARIES[@]}"
echo "✓ 완료: $APP"

if [ "$INSTALL" -eq 1 ]; then
  echo "▸ /Applications 에 설치"
  osascript -e "tell application id \"local.alldict.app\" to quit" >/dev/null 2>&1 || true
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" "/Applications/$APP_NAME.app"
  echo "✓ 설치됨: /Applications/$APP_NAME.app"
fi
