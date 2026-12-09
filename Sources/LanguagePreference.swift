import Cocoa

/// WebKit 은 앱 프로세스의 선호 언어로 Accept-Language 를 정한다.
/// 시스템 언어가 영어여도 네이버 사전이 한국어 UI 로 나오도록, 이 앱에 한해 한국어를 우선시킨다.
/// WebKit 이 초기화되기 전(앱 시작 직후)에 호출해야 한다.
enum LanguagePreference {
    private static let key = "AppleLanguages"

    static func apply(preferKorean: Bool) {
        let defaults = UserDefaults.standard
        if preferKorean {
            let global = (CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication,
                                                 kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]) ?? []
            let others = global.filter { !$0.lowercased().hasPrefix("ko") }
            defaults.set(["ko-KR"] + others, forKey: key)
        } else {
            // 앱 도메인 값을 지우면 시스템 언어 설정을 따른다
            defaults.removeObject(forKey: key)
        }
    }
}

enum AppRelauncher {
    /// 앱 시작 시점의 언어 설정 (설정 화면에서 변경 여부 판단용)
    static let launchPreferKorean = AppSettings.shared.preferKoreanContent

    static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.7; /usr/bin/open -n \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }
}
