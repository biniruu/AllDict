import Foundation
import Combine
import Carbon.HIToolbox

/// 앱에서 탭으로 보여줄 웹사이트 하나.
struct Site: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String
    var url: String

    var resolvedURL: URL? { URL(string: url) }
}

/// 전역 단축키 (Carbon 키 코드 + Carbon 수정자 키).
struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var keyLabel: String

    static let `default` = HotKey(
        keyCode: UInt32(kVK_ANSI_D),
        modifiers: UInt32(controlKey | optionKey),
        keyLabel: "D"
    )

    var displayString: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyLabel
    }
}

/// 모든 사용자 설정. UserDefaults 에 저장된다.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    static let defaultSites: [Site] = [
        Site(name: "국어사전", url: "https://ko.dict.naver.com/"),
        Site(name: "영어사전", url: "https://en.dict.naver.com/"),
        Site(name: "영영사전", url: "https://english.dict.naver.com/english-dictionary"),
    ]

    private enum Key {
        static let sites = "sites"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let showDockIcon = "showDockIcon"
        static let showWindowOnLaunch = "showWindowOnLaunch"
        static let hotKeyEnabled = "hotKeyEnabled"
        static let hotKey = "hotKey"
        static let openExternalLinksInBrowser = "openExternalLinksInBrowser"
        static let lastSelectedSiteID = "lastSelectedSiteID"
        static let preferKoreanContent = "preferKoreanContent"
        static let keepLoginAcrossLaunches = "keepLoginAcrossLaunches"
    }

    private let defaults = UserDefaults.standard

    @Published var sites: [Site] {
        didSet { saveCodable(sites, forKey: Key.sites) }
    }
    @Published var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: Key.showMenuBarIcon) }
    }
    @Published var showDockIcon: Bool {
        didSet { defaults.set(showDockIcon, forKey: Key.showDockIcon) }
    }
    @Published var showWindowOnLaunch: Bool {
        didSet { defaults.set(showWindowOnLaunch, forKey: Key.showWindowOnLaunch) }
    }
    @Published var hotKeyEnabled: Bool {
        didSet { defaults.set(hotKeyEnabled, forKey: Key.hotKeyEnabled) }
    }
    @Published var hotKey: HotKey {
        didSet { saveCodable(hotKey, forKey: Key.hotKey) }
    }
    @Published var openExternalLinksInBrowser: Bool {
        didSet { defaults.set(openExternalLinksInBrowser, forKey: Key.openExternalLinksInBrowser) }
    }

    /// 웹페이지를 시스템 언어와 무관하게 한국어로 요청 (앱 재시작 후 적용)
    @Published var preferKoreanContent: Bool {
        didSet { defaults.set(preferKoreanContent, forKey: Key.preferKoreanContent) }
    }

    /// 세션 쿠키를 저장해 앱을 다시 실행해도 로그인 유지
    @Published var keepLoginAcrossLaunches: Bool {
        didSet { defaults.set(keepLoginAcrossLaunches, forKey: Key.keepLoginAcrossLaunches) }
    }

    var lastSelectedSiteID: UUID? {
        get { defaults.string(forKey: Key.lastSelectedSiteID).flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: Key.lastSelectedSiteID) }
    }

    private init() {
        defaults.register(defaults: [
            Key.showMenuBarIcon: true,
            Key.showDockIcon: true,
            Key.showWindowOnLaunch: true,
            Key.hotKeyEnabled: false,
            Key.openExternalLinksInBrowser: true,
            Key.preferKoreanContent: true,
            Key.keepLoginAcrossLaunches: true,
        ])

        let loadedSites: [Site]? = Self.loadCodable(from: defaults, forKey: Key.sites)
        sites = (loadedSites?.isEmpty == false) ? loadedSites! : Self.defaultSites
        showMenuBarIcon = defaults.bool(forKey: Key.showMenuBarIcon)
        showDockIcon = defaults.bool(forKey: Key.showDockIcon)
        showWindowOnLaunch = defaults.bool(forKey: Key.showWindowOnLaunch)
        hotKeyEnabled = defaults.bool(forKey: Key.hotKeyEnabled)
        hotKey = Self.loadCodable(from: defaults, forKey: Key.hotKey) ?? .default
        openExternalLinksInBrowser = defaults.bool(forKey: Key.openExternalLinksInBrowser)
        preferKoreanContent = defaults.bool(forKey: Key.preferKoreanContent)
        keepLoginAcrossLaunches = defaults.bool(forKey: Key.keepLoginAcrossLaunches)

        // 첫 실행: 기본 사이트 목록을 저장해 ID 가 실행마다 바뀌지 않게 한다
        if loadedSites?.isEmpty != false {
            saveCodable(sites, forKey: Key.sites)
        }

        // 메뉴바와 Dock 아이콘이 모두 꺼져 있으면 앱에 접근할 방법이 없으므로 메뉴바 아이콘을 켠다.
        if !showMenuBarIcon && !showDockIcon {
            showMenuBarIcon = true
        }
    }

    func resetSitesToDefault() {
        sites = Self.defaultSites.map { Site(name: $0.name, url: $0.url) }
    }

    // MARK: - Helpers

    private func saveCodable<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func loadCodable<T: Decodable>(from defaults: UserDefaults, forKey key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// 사용자가 입력한 주소를 http(s) URL 문자열로 정리한다. 올바르지 않으면 nil.
    static func normalizeURL(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "https://" + s
        }
        guard let url = URL(string: s),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, host.contains(".") || host == "localhost"
        else { return nil }
        return url.absoluteString
    }
}
