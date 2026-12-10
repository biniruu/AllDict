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

    /// 사이트가 데스크톱 페이지를 주도록 사용자 에이전트에 붙이는 Safari 토큰
    static let safariToken = "Version/18.0 Safari/605.1.15"

    /// ~/Library/Application Support/<번들 ID> (파비콘·로그인 쿠키 저장)
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "AllDict", isDirectory: true)
    }
}
