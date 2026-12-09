# AllDict — macOS 사전 앱

지정한 웹사이트들을 **탭**으로 보여주는 macOS 네이티브 앱입니다. 브라우저가 아니라, 정해진 사이트만 앱처럼 띄웁니다.

기본 탭:

| 탭 | 주소 |
|---|---|
| 국어사전 | https://ko.dict.naver.com/ |
| 영어사전 | https://en.dict.naver.com/ |
| 영영사전 | https://english.dict.naver.com/english-dictionary |

> **고지** — AllDict 는 개인이 만든 비공식 앱이며 네이버(NAVER Corp.)와 제휴하거나 네이버의 승인·후원을 받지 않았습니다. "네이버", "NAVER" 및 관련 명칭은 해당 회사의 상표입니다. 앱에 표시되는 모든 웹페이지와 콘텐츠의 권리는 각 사이트 운영자에게 있으며, 앱은 이를 복제·저장·수정하지 않고 일반 브라우저처럼 원래 사이트에서 그대로 불러와 보여줍니다. 각 사이트의 이용약관은 사용자에게 적용됩니다.

## 다운로드 및 설치

1. [Releases](https://github.com/biniruu/AllDict/releases/latest) 에서 `AllDict-x.y.z.dmg` 를 내려받습니다.
2. DMG 를 열고 **AllDict** 를 **Applications** 폴더로 끌어다 놓습니다.
3. 처음 실행할 때 한 번 허용이 필요합니다. 이 앱은 Apple 공증(notarization)을 받지 않았기 때문에 "Apple은 'AllDict'에 악성 코드가 없음을 확인할 수 없습니다" 경고가 나옵니다.
   - 경고 창에서 **완료**를 누른 뒤 **시스템 설정 › 개인정보 보호 및 보안** 으로 이동
   - 아래쪽 *"AllDict이(가) 차단되었습니다"* 옆 **그래도 열기** → 암호/Touch ID 확인 → 다시 **그래도 열기**
   - 이후로는 경고 없이 실행됩니다.

요구 사항: macOS 13 Ventura 이상, Apple 실리콘·Intel 모두 지원.

## 빌드

macOS에 기본으로 있는 Command Line Tools(`swiftc`, `iconutil`, `codesign`)와 시스템 프레임워크(AppKit, SwiftUI, WebKit, ServiceManagement, Carbon)만 사용합니다. **외부 패키지를 내려받거나 설치하지 않습니다.**

```bash
./build.sh             # build/AllDict.app 생성 (Apple 실리콘 + Intel 유니버설)
./build.sh --native    # 현재 Mac 아키텍처만 (더 빠름)
./build.sh --install   # 빌드 후 /Applications 에 복사
```

로그인 시 자동 실행은 앱이 `/Applications` 에 있을 때 가장 안정적으로 동작합니다.

## 기능

- **상단 검색창**: 툴바 가운데의 [검색할 탭 ▾] [검색어] [검색]
  - 드롭다운 기본값은 현재 탭이며, 다른 탭을 고르고 검색하면 그 탭으로 이동해 그 사이트에서 검색합니다.
  - 한 번 검색한 뒤에는 탭을 바꿀 때마다 검색창의 검색어로 그 탭에서도 바로 검색합니다.
  - 툴바 오른쪽 **초기화** 버튼: 검색어를 지우고, 열려 있는 모든 탭을 처음 페이지로 돌리고, 드롭다운을 현재 탭으로 맞춥니다.
  - `⌘L` 로 검색창으로 이동. 단축키·메뉴바로 창을 열면 검색창에 바로 입력할 수 있습니다.
  - 네이버 사전(`*.dict.naver.com`)은 검색 주소를 자동으로 알아냅니다. 다른 사이트는 웹사이트 편집에서 검색 주소(`{query}` 자리에 검색어)를 지정하거나, 비워 두면 페이지 안의 검색창을 찾아 검색합니다.
- **세로 탭(왼쪽 사이드바)**: 사이트별 탭이 창 왼쪽에 파비콘과 함께 세로로 표시됩니다.
  - 클릭 또는 `⌘1`~`⌘9`, `⌃⇥` / `⌃⇧⇥` 로 전환, 사이드바에서 위아래 화살표로도 이동
  - 드래그로 순서 변경, 오른쪽 클릭 메뉴(새로 고침·처음 페이지·편집·주소 복사·삭제)
  - 하단 **+ 웹사이트 추가** 로 바로 추가, 톱니바퀴로 설정 열기
  - 사이드바 접기/펼치기: 툴바 왼쪽 버튼 또는 `⌃⌘S`, 폭은 드래그로 조절(기억됨)
  - 탭마다 로딩 중이면 스피너 표시
- **탐색**: 뒤로 `⌘[`, 앞으로 `⌘]`, 새로 고침 `⌘R`(또는 탭 오른쪽 클릭), 처음 페이지 `⌘⇧H`, 확대/축소 `⌘+` `⌘-` `⌘0`
- **메뉴바 상주**: 창을 닫아도(`⌘W`) 앱은 종료되지 않습니다. 메뉴바 아이콘을 클릭하면 창을 열고 닫고, 오른쪽 클릭하면 사이트 목록·설정·종료 메뉴가 열립니다.
- **로그인 유지**: 한 번 로그인하면 앱을 종료했다 다시 실행해도 로그인이 유지됩니다. 사이트의 ‘로그인 상태 유지’를 선택하지 않아도 됩니다. (설정에서 끌 수 있음)
- **외부 링크**: 다른 도메인으로 가는 링크는 기본 브라우저에서 열립니다. `⌘+클릭`은 항상 기본 브라우저로 엽니다.

## 개인정보

- 앱은 사용자의 아이디·비밀번호나 방문 기록을 수집하거나 외부로 보내지 않습니다. 개발자 서버도 없습니다.
- 사이트 로그인은 각 사이트와 직접 이루어지며, 쿠키는 macOS WebKit 의 기본 저장소에 이 Mac 에만 저장됩니다.
- 로그인 유지를 위해 등록된 사이트 도메인의 세션 쿠키만 `~/Library/Application Support/local.alldict.app/session-cookies.plist` 에 본인만 읽을 수 있는 권한(600)으로 저장합니다. 로그아웃하거나 설정에서 로그인 유지를 끄면 지워집니다.
- 앱은 웹사이트에 자신을 `... Safari/605.1.15 AllDict/<버전>` 으로 밝힙니다.
- 소스 코드가 모두 공개되어 있어 직접 확인할 수 있습니다.

## 설정 (`⌘,`)

**일반**
- 로그인 시 자동 실행 (시스템 설정 > 로그인 항목에 등록)
- 앱을 실행할 때 창 열기 (끄면 메뉴바에서만 대기)
- 메뉴바 아이콘 / Dock 아이콘 표시 (둘 중 하나는 항상 켜져 있음)
- 단축키로 앱 열기/숨기기 + 단축키 지정 (기본값 `⌃⌥D`, 버튼을 누른 뒤 원하는 조합 입력)
- 외부 링크를 기본 브라우저에서 열기
- 시스템 언어와 관계없이 웹페이지를 한국어로 표시 (기본 켬, 재시작 후 적용)

**웹사이트**
- `+` 추가, `−` 삭제, `편집…`, 화살표 또는 드래그로 탭 순서 변경, 기본값으로 복원

**단축키**
- 앱에서 쓸 수 있는 모든 키보드 단축키와 설명 (전역 단축키, 검색, 탭, 페이지, 창, 편집)
- 전역 단축키와 탭별 `⌘1`~`⌘9` 는 현재 설정·탭 이름에 맞춰 표시

## 구조

```
Sources/
  main.swift                 진입점
  AppDelegate.swift          앱 수명주기, 메인 메뉴, 창 표시/숨김, 설정 반영
  MainWindowController.swift 사이드바+콘텐츠 분할 창, 툴바, 사이트별 WKWebView, 링크 처리
  SidebarViewController.swift 왼쪽 세로 탭 목록
  SearchBarView.swift        상단 검색창 (탭 선택 + 검색어)
  ShortcutsSettingsView.swift 설정창 '단축키' 탭
  FaviconStore.swift         탭 파비콘 받기·저장
  StatusBarController.swift  메뉴바 아이콘
  SettingsView.swift         설정 창 (SwiftUI)
  AppSettings.swift          설정 모델 (UserDefaults 저장)
  HotKeyManager.swift        전역 단축키 (Carbon, 손쉬운 사용 권한 불필요)
  HotKeyRecorder.swift       단축키 입력 버튼
  LoginItem.swift            로그인 시 자동 실행 (SMAppService)
  LanguagePreference.swift   웹페이지 한국어 우선 / 재시작
Resources/Info.plist
Scripts/make_icon.swift      앱 아이콘을 코드로 생성
build.sh                     빌드 스크립트
```

설정 초기화: `defaults delete local.alldict.app`

## 배포용 DMG 만들기

```bash
./package.sh   # dist/AllDict-<버전>.dmg 와 .sha256 생성
```

버전은 `Resources/Info.plist` 의 `CFBundleShortVersionString` 을 따릅니다.

## 라이선스

소스 코드는 [MIT 라이선스](LICENSE)를 따릅니다. 앱에 표시되는 웹사이트의 콘텐츠는 이 라이선스의 대상이 아니며 각 권리자에게 귀속됩니다.
