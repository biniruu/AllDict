#!/bin/bash
# 버전 올리기와 GitHub 배포를 한 번에 한다.
#
# 사용법:
#   ./release.sh bump 1.10.0         # 버전과 빌드 번호를 올리고 package.sh 실행
#   ./release.sh publish 설명.md     # 커밋된 코드로 다시 패키징해 GitHub 릴리스로 배포
#                                    # (DMG, .sig, .sha256 을 항상 함께 첨부)
#
# 설명 파일의 {sha256} 은 DMG 의 SHA-256 으로 바뀐다.
set -euo pipefail

cd "$(dirname "$0")"
PLIST="Resources/Info.plist"

fail() { echo "✗ $1" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST"; }

bump() {
  local new="$1" current newest
  current="$(plist CFBundleShortVersionString)"
  [[ "$new" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "버전은 1.10.0 처럼 적어 주세요: $new"
  newest="$(printf '%s\n%s\n' "$current" "$new" | sort -V | tail -1)"
  [ "$new" != "$current" ] && [ "$newest" = "$new" ] || fail "지금 버전($current)보다 새 버전이어야 합니다: $new"

  /usr/bin/plutil -replace CFBundleShortVersionString -string "$new" "$PLIST"
  /usr/bin/plutil -replace CFBundleVersion -string "$(( $(plist CFBundleVersion) + 1 ))" "$PLIST"
  echo "▸ 버전 $current → $new (빌드 $(plist CFBundleVersion))"
  ./package.sh
}

publish() {
  local notes="$1" version tag dmg status=0
  version="$(plist CFBundleShortVersionString)"
  tag="v$version"
  dmg="dist/AllDict-$version.dmg"

  [ -f "$notes" ] || fail "릴리스 설명 파일이 없습니다: $notes"
  [ "$(git branch --show-current)" = "main" ] || fail "main 브랜치에서 배포하세요."
  # 배포하는 앱과 공개된 소스가 달라지지 않게 한다
  [ -z "$(git status --porcelain --untracked-files=no)" ] &&
    [ -z "$(git status --porcelain -- Sources Scripts Resources)" ] || fail "커밋하지 않은 변경이 있습니다. 먼저 커밋하세요."
  git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null || status=$?
  case "$status" in
    0) fail "$tag 는 이미 배포했습니다. 먼저 버전을 올리세요." ;;
    2) ;;                                                   # 아직 없는 태그
    *) fail "GitHub 에 연결하지 못했습니다." ;;
  esac

  ./package.sh
  local files=("$dmg" "$dmg.sig" "$dmg.sha256") file
  for file in "${files[@]}"; do [ -s "$file" ] || fail "파일이 없습니다: $file"; done

  local body
  body="$(cat "$notes")"
  body="${body//\{sha256\}/$(cut -d' ' -f1 "$dmg.sha256")}"

  echo "▸ GitHub 에 올리는 중 ($tag)"
  git push origin main
  gh release create "$tag" "${files[@]}" --target "$(git rev-parse HEAD)" --title "AllDict $version" --notes "$body"

  # 하나라도 빠지면 앱에서 내려받을 수 없으므로 올라간 파일을 확인한다
  local uploaded
  uploaded="$(gh release view "$tag" --json assets --jq '.assets[].name')"
  for file in "${files[@]}"; do
    grep -qxF "$(basename "$file")" <<<"$uploaded" || fail "릴리스에 $(basename "$file") 이 빠졌습니다. 직접 올려 주세요."
  done
  git fetch -q origin "refs/tags/$tag:refs/tags/$tag" || true
  echo "✓ 배포 완료: $tag (DMG, .sig, .sha256 첨부 확인)"
}

case "${1:-}:$#" in
  bump:2) bump "$2" ;;
  publish:2) publish "$2" ;;
  *) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
