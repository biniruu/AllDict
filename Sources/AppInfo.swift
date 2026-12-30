import Foundation

/// 앱 번들 정보와 저장 위치
enum AppInfo {
    static var displayName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "AllDict"
    }

    /// 버전 (CFBundleShortVersionString, 예: 1.8.1)
    static var version: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// 빌드 번호 (CFBundleVersion)
    static var build: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    static let author = "biniruu"
    static let repositoryURL = URL(string: "https://github.com/biniruu/AllDict")!
    static let copyright = "Copyright © 2026 biniruu"
    /// 새 버전을 내려받는 곳
    static let downloadURL = repositoryURL.appendingPathComponent("releases/latest")
    /// 업데이트 확인에 쓰는 최신 릴리스 정보
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/biniruu/AllDict/releases/latest")!
    /// 설치 파일의 서명을 확인하는 공개 키 (base64). 짝이 되는 비밀 키는 배포자의 키체인에만 있다
    static var updatePublicKey: String? {
        (Bundle.main.object(forInfoDictionaryKey: "UpdatePublicKey") as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// 사이트가 데스크톱 페이지를 주도록 사용자 에이전트에 붙이는 Safari 토큰
    static let safariToken = "Version/18.0 Safari/605.1.15"

    /// ~/Library/Application Support/<번들 ID> (파비콘·로그인 쿠키 저장)
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "AllDict", isDirectory: true)
    }
}
