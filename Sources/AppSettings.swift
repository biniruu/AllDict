import Foundation
import Combine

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
        static let bubbleHotKeyEnabled = "bubbleHotKeyEnabled"
        static let bubbleHotKey = "bubbleHotKey"
        static let customShortcuts = "customShortcuts"
        static let openExternalLinksInBrowser = "openExternalLinksInBrowser"
        static let lastSelectedSiteID = "lastSelectedSiteID"
        static let preferKoreanContent = "preferKoreanContent"
        static let keepLoginAcrossLaunches = "keepLoginAcrossLaunches"
        static let historyRetention = "historyRetention"
        static let updateInterval = "updateInterval"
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
    /// 스팟라이트식 빠른 검색창을 여는 전역 단축키
    @Published var bubbleHotKeyEnabled: Bool {
        didSet { defaults.set(bubbleHotKeyEnabled, forKey: Key.bubbleHotKeyEnabled) }
    }
    @Published var bubbleHotKey: HotKey {
        didSet { saveCodable(bubbleHotKey, forKey: Key.bubbleHotKey) }
    }
    /// 기본값에서 바꾼 메뉴 단축키만 저장 (MenuCommand.rawValue → 단축키)
    @Published private(set) var customShortcuts: [String: HotKey] {
        didSet { saveCodable(customShortcuts, forKey: Key.customShortcuts) }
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

    /// 검색 기록 보관 기간. 줄이면 지난 기록은 바로 지운다
    @Published var historyRetention: HistoryRetention {
        didSet {
            defaults.set(historyRetention.rawValue, forKey: Key.historyRetention)
            SearchHistory.shared.prune(retention: historyRetention)
        }
    }

    /// 자동으로 업데이트를 확인하는 주기
    @Published var updateInterval: UpdateInterval {
        didSet { defaults.set(updateInterval.rawValue, forKey: Key.updateInterval) }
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
            Key.bubbleHotKeyEnabled: true,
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
        bubbleHotKeyEnabled = defaults.bool(forKey: Key.bubbleHotKeyEnabled)
        let storedBubbleKey: HotKey? = Self.loadCodable(from: defaults, forKey: Key.bubbleHotKey)
        if storedBubbleKey == .legacyBubbleDefault {
            // 예전 기본값(⇧Space)은 새 기본값(⌃⇧Space)으로
            defaults.removeObject(forKey: Key.bubbleHotKey)
            bubbleHotKey = .bubbleDefault
        } else {
            bubbleHotKey = storedBubbleKey ?? .bubbleDefault
        }
        customShortcuts = Self.loadCodable(from: defaults, forKey: Key.customShortcuts) ?? [:]
        openExternalLinksInBrowser = defaults.bool(forKey: Key.openExternalLinksInBrowser)
        preferKoreanContent = defaults.bool(forKey: Key.preferKoreanContent)
        keepLoginAcrossLaunches = defaults.bool(forKey: Key.keepLoginAcrossLaunches)
        historyRetention = defaults.string(forKey: Key.historyRetention)
            .flatMap(HistoryRetention.init(rawValue:)) ?? .forever
        updateInterval = defaults.string(forKey: Key.updateInterval)
            .flatMap(UpdateInterval.init(rawValue:)) ?? .never
        SearchHistory.shared.prune(retention: historyRetention)

        // 첫 실행: 기본 사이트 목록을 저장해 ID 가 실행마다 바뀌지 않게 한다
        if loadedSites?.isEmpty != false {
            saveCodable(sites, forKey: Key.sites)
        }

        // 메뉴바와 Dock 아이콘이 모두 꺼져 있으면 앱에 접근할 방법이 없으므로 메뉴바 아이콘을 켠다.
        if !showMenuBarIcon && !showDockIcon {
            showMenuBarIcon = true
        }
    }

    // MARK: - 웹사이트 개수 제한

    /// 등록할 수 있는 웹사이트 최대 개수
    static let maxSites = 10
    static let siteLimitMessage = "웹사이트는 최대 \(maxSites)개까지 추가할 수 있습니다."

    var canAddSite: Bool { sites.count < Self.maxSites }
    /// 최소한 한 개는 남겨 둔다
    var canRemoveSite: Bool { sites.count > 1 }

    func site(withID id: UUID) -> Site? {
        sites.first { $0.id == id }
    }

    /// 등록된 사이트들의 기본 도메인 (예: naver.com)
    var registeredBaseDomains: Set<String> {
        Set(sites.compactMap { $0.resolvedURL?.baseDomain })
    }

    @discardableResult
    func addSite(_ site: Site) -> Bool {
        guard canAddSite else { return false }
        sites.append(site)
        return true
    }

    /// 추가/편집 시트의 저장: 편집하던 사이트(id)가 있으면 고치고, 없으면 새로 추가한다.
    /// - Returns: 새로 추가한 사이트의 ID. 기존 사이트를 고쳤거나 개수 한도로 추가하지 못했으면 nil
    @discardableResult
    func saveSite(id: UUID?, name: String, url: String, searchURL: String?) -> UUID? {
        if let id, let index = sites.firstIndex(where: { $0.id == id }) {
            // 한 번에 바꿔야 변경 알림(탭·메뉴 다시 그리기, 저장)이 한 번만 나간다
            var site = sites[index]
            site.name = name
            site.url = url
            site.searchURL = searchURL
            sites[index] = site
            return nil
        }
        let site = Site(name: name, url: url, searchURL: searchURL)
        return addSite(site) ? site.id : nil
    }

    func removeSite(_ id: UUID) {
        guard canRemoveSite else { return }
        sites.removeAll { $0.id == id }
    }

    func resetSitesToDefault() {
        sites = Self.defaultSites.map { Site(name: $0.name, url: $0.url) }
    }

    // MARK: - 단축키

    func hotKey(for id: ShortcutID) -> HotKey {
        switch id {
        case .global(.window): return hotKey
        case .global(.bubble): return bubbleHotKey
        case .command(let command): return customShortcuts[command.rawValue] ?? command.defaultHotKey
        }
    }

    func isDefaultHotKey(_ id: ShortcutID) -> Bool {
        hotKey(for: id).matches(id.defaultHotKey)
    }

    /// 단축키를 바꾼다.
    /// - Returns: 다른 단축키와 겹쳐 바꾸지 못했으면 그 이유. 바꿨으면 nil
    func changeHotKey(_ newValue: HotKey, for id: ShortcutID) -> String? {
        if let owner = shortcutTitle(using: newValue, except: id) {
            return "‘\(newValue.displayString)’ 는 이미 ‘\(owner)’ 단축키로 쓰고 있습니다. 다른 키 조합을 지정하세요."
        }
        switch id {
        case .global(.window): hotKey = newValue
        case .global(.bubble): bubbleHotKey = newValue
        case .command(let command):
            let isDefault = ([command.defaultHotKey] + command.defaultAliases).contains { $0.matches(newValue) }
            customShortcuts[command.rawValue] = isDefault ? nil : newValue
        }
        return nil
    }

    /// 기본 단축키로 되돌린다. 그 사이 다른 기능이 그 키를 쓰고 있으면 되돌리지 못한 이유를 돌려준다
    func resetHotKey(_ id: ShortcutID) -> String? {
        changeHotKey(id.defaultHotKey, for: id)
    }

    /// 모든 단축키를 기본값으로 (전역 단축키를 켜고 끈 상태는 그대로)
    func resetAllHotKeys() {
        hotKey = .default
        bubbleHotKey = .bubbleDefault
        customShortcuts = [:]
    }

    /// 이 키 조합으로 바꿔 둔 메뉴 명령 (기본 단축키는 메뉴가 직접 처리하므로 제외)
    func customizedCommand(for hotKey: HotKey) -> MenuCommand? {
        customShortcuts.first { $0.value.matches(hotKey) }.flatMap { MenuCommand(rawValue: $0.key) }
    }

    /// 이 키 조합을 이미 쓰고 있는 다른 단축키의 이름
    private func shortcutTitle(using newValue: HotKey, except id: ShortcutID) -> String? {
        if let fixed = FixedShortcut.title(for: newValue) { return fixed }
        return ShortcutID.allCases.first { other in
            guard other != id else { return false }
            var keys = [hotKey(for: other)]
            if case .command(let command) = other, isDefaultHotKey(other) { keys += command.defaultAliases }
            return keys.contains { $0.matches(newValue) }
        }?.title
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
        guard let url = URL(string: s), url.isWebURL,
              let host = url.host, host.contains(".") || host == "localhost"
        else { return nil }
        return url.absoluteString
    }
}

extension Publisher where Failure == Never {
    /// 값이 바뀔 때마다(구독 시점의 현재 값은 건너뜀) 메인 스레드에서 실행한다
    func sinkChanges(_ action: @escaping (Output) -> Void) -> AnyCancellable {
        dropFirst().receive(on: RunLoop.main).sink(receiveValue: action)
    }
}
