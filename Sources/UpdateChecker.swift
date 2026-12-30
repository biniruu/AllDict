import Cocoa
import Combine

/// 자동으로 업데이트를 확인하는 주기
enum UpdateInterval: String, CaseIterable, Identifiable {
    case never, daily, weekly, monthly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: return "확인 안 함"
        case .daily: return "매일"
        case .weekly: return "일주일"
        case .monthly: return "매월"
        }
    }

    /// last 에 확인했을 때 다음 자동 확인 시각. nil 이면 자동으로 확인하지 않는다
    func nextCheck(after last: Date) -> Date? {
        let offset: DateComponents
        switch self {
        case .never: return nil
        case .daily: offset = DateComponents(day: 1)
        case .weekly: offset = DateComponents(day: 7)
        case .monthly: offset = DateComponents(month: 1)
        }
        return Calendar.current.date(byAdding: offset, to: last)
    }
}

/// GitHub 의 최신 릴리스와 지금 버전을 비교한다. 내려받거나 설치하지는 않는다.
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    private enum Key {
        static let lastChecked = "updateLastChecked"
        static let latestVersion = "updateLatestVersion"
    }

    private let defaults = UserDefaults.standard
    private let session = URLSession(configuration: .ephemeral)
    private var timer: Timer?

    @Published private(set) var isChecking = false
    /// 마지막 시도가 실패했는지
    @Published private(set) var didFail = false
    /// 마지막으로 확인에 성공한 시각
    @Published private(set) var lastChecked: Date?
    /// 마지막으로 확인한 최신 릴리스 버전
    @Published private var latestVersion: String?
    /// 알림 막대를 닫은 버전 (앱을 다시 실행하면 다시 보인다)
    @Published private var dismissedVersion: String?

    /// 지금보다 새 버전이 있으면 그 버전
    var availableVersion: String? {
        guard let latestVersion, let current = AppInfo.version,
              Self.isVersion(latestVersion, newerThan: current) else { return nil }
        return latestVersion
    }

    /// 사전 화면 위에 알림 막대를 보일지
    var showsBar: Bool { availableVersion != nil && availableVersion != dismissedVersion }

    func dismissBar() {
        dismissedVersion = availableVersion
    }

    private init() {
        lastChecked = defaults.object(forKey: Key.lastChecked) as? Date
        latestVersion = defaults.string(forKey: Key.latestVersion)
    }

    /// 지금 확인하고, 앱이 켜져 있는 동안 주기가 지나면 다시 확인한다
    func start() {
        checkIfDue()
        // 메뉴바에 며칠씩 켜 두는 앱이므로 실행할 때만 확인해서는 부족하다
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in self?.checkIfDue() }
        timer.tolerance = 5 * 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func checkIfDue(now: Date = Date()) {
        let interval = AppSettings.shared.updateInterval
        guard interval != .never else { return }
        // 시계를 뒤로 돌려 마지막 확인이 미래가 된 경우는 다시 확인
        if let lastChecked, lastChecked <= now,
           let next = interval.nextCheck(after: lastChecked), now < next { return }
        check()
    }

    func check() {
        guard !isChecking else { return }
        isChecking = true
        didFail = false

        var request = URLRequest(url: AppInfo.latestReleaseAPIURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { [weak self] data, response, _ in
            let version = Self.version(from: data, response: response)
            DispatchQueue.main.async { self?.finish(version) }
        }.resume()
    }

    func openDownloadPage() {
        NSWorkspace.shared.open(AppInfo.downloadURL)
    }

    /// 실패하면 확인 시각을 남기지 않아 다음 시간에 다시 시도한다
    private func finish(_ version: String?) {
        isChecking = false
        guard let version else {
            didFail = true
            return
        }
        latestVersion = version
        lastChecked = Date()
        defaults.set(version, forKey: Key.latestVersion)
        defaults.set(lastChecked, forKey: Key.lastChecked)
    }

    /// 응답의 태그(v1.9.1)에서 버전(1.9.1)을 꺼낸다. 숫자와 점이 아니면 nil
    static func version(from data: Data?, response: URLResponse?) -> String? {
        struct Release: Decodable { let tag_name: String }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let data,
              var tag = try? JSONDecoder().decode(Release.self, from: data).tag_name
        else { return nil }
        if tag.hasPrefix("v") { tag.removeFirst() }
        return numbers(in: tag) == nil ? nil : tag
    }

    /// 1.10.0 > 1.9.1, 1.9 == 1.9.0
    static func isVersion(_ lhs: String, newerThan rhs: String) -> Bool {
        guard var a = numbers(in: lhs), var b = numbers(in: rhs) else { return false }
        let count = max(a.count, b.count)
        a += Array(repeating: 0, count: count - a.count)
        b += Array(repeating: 0, count: count - b.count)
        return b.lexicographicallyPrecedes(a)
    }

    private static func numbers(in version: String) -> [Int]? {
        // 다운로드 주소와 화면에 그대로 쓰므로 짧은 숫자만 받는다 (Int 는 "+1" 도 숫자로 읽는다)
        guard version.utf8.count <= 20, version.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }) else { return nil }
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        return numbers.count == parts.count ? numbers : nil
    }
}
