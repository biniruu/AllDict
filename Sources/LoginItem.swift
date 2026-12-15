import Cocoa
import ServiceManagement

/// 로그인 시 자동 실행 (macOS 13+ SMAppService).
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static var isEnabled: Bool { status == .enabled }

    static var requiresApproval: Bool { status == .requiresApproval }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if status != .enabled { try SMAppService.mainApp.register() }
        } else {
            if status != .notRegistered && status != .notFound {
                try SMAppService.mainApp.unregister()
            }
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    // MARK: - 로그인하면서 자동으로 실행됐는지

    /// 사용자가 연 것이 아니라 로그인(부팅)하면서 macOS 가 실행했는지.
    /// 실행 이벤트를 읽으므로 applicationDidFinishLaunching 안에서 바로 불러야 한다.
    static func wasLaunchedAtLogin() -> Bool {
        // 먼저 계산해야 이번 로그인의 첫 실행이라는 기록이 항상 남는다
        let isFirstLaunch = isFirstLaunchRightAfterLogin()
        return hasLoginItemLaunchEvent || (isFirstLaunch && isEnabled)
    }

    /// 로그인 항목으로 실행되면 macOS 가 실행 이벤트에 표시해 준다
    private static var hasLoginItemLaunchEvent: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
    }

    /// 재시동할 때 켜져 있던 앱은 로그인 항목 대신 '창 다시 열기'로 실행돼 위 표시가 없을 수 있다
    /// → 로그인 직후의 첫 실행인지로도 판단한다
    private static func isFirstLaunchRightAfterLogin() -> Bool {
        guard let loginTime = sessionLoginTime else { return false }
        let key = "lastLaunchedSession"
        let session = loginTime.timeIntervalSince1970
        guard UserDefaults.standard.double(forKey: key) != session else { return false }
        UserDefaults.standard.set(session, forKey: key)
        return Date().timeIntervalSince(loginTime) < 120
    }

    /// 현재 사용자가 이 Mac 화면에서 로그인한 시각
    private static var sessionLoginTime: Date? {
        setutxent()
        defer { endutxent() }
        var latest: Date?
        while let entry = getutxent()?.pointee {
            guard entry.ut_type == Int16(USER_PROCESS),
                  string(from: entry.ut_line) == "console", string(from: entry.ut_user) == NSUserName() else { continue }
            let time = Date(timeIntervalSince1970: TimeInterval(entry.ut_tv.tv_sec))
            latest = max(latest ?? time, time)
        }
        return latest
    }

    /// 고정 길이 C 문자 배열 → 문자열
    private static func string<T>(from field: T) -> String {
        withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
