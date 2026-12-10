import Foundation
import WebKit

/// 로그인 유지.
///
/// 많은 사이트(네이버 포함)는 "로그인 상태 유지"를 체크하지 않으면 로그인 쿠키를
/// 만료일 없는 *세션 쿠키*로 준다. WebKit 은 세션 쿠키를 디스크에 쓰지 않으므로
/// 앱을 종료하면 로그인이 풀린다.
///
/// 이 클래스는 등록된 사이트 도메인의 세션 쿠키만 골라 앱 지원 폴더에
/// (본인만 읽을 수 있는 권한으로) 저장해 두었다가, 다음 실행 때 페이지를
/// 불러오기 전에 다시 넣어 준다. 쿠키가 바뀌면(로그인·로그아웃) 자동으로 다시 저장한다.
final class SessionCookieKeeper: NSObject, WKHTTPCookieStoreObserver {
    static let shared = SessionCookieKeeper()

    private var cookieStore: WKHTTPCookieStore { WKWebsiteDataStore.default().httpCookieStore }
    private var pendingSave: DispatchWorkItem?
    private var observing = false

    var isEnabled: Bool { AppSettings.shared.keepLoginAcrossLaunches }

    private override init() {}

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "AllDict", isDirectory: true)
        return folder.appendingPathComponent("session-cookies.plist")
    }

    // MARK: - Restore

    /// 저장된 세션 쿠키를 WebKit 저장소에 넣은 뒤 completion 을 메인 스레드에서 호출한다.
    func restore(completion: @escaping () -> Void) {
        startObserving()
        guard isEnabled else {
            deleteSavedCookies()
            return completion()
        }
        // 지금 등록된 사이트의 만료되지 않은 쿠키만 되살린다
        let bases = allowedBases()
        let now = Date()
        let cookies = loadSavedCookies().filter { Self.shouldKeep($0, allowedBases: bases, now: now) }
        guard !cookies.isEmpty else { return completion() }

        let group = DispatchGroup()
        for cookie in cookies {
            group.enter()
            cookieStore.setCookie(cookie) { group.leave() }
        }
        group.notify(queue: .main, execute: completion)
    }

    private func loadSavedCookies() -> [HTTPCookie] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]]
        else { return [] }
        return list.compactMap { dict in
            var props: [HTTPCookiePropertyKey: Any] = [:]
            for (key, value) in dict { props[HTTPCookiePropertyKey(key)] = value }
            return HTTPCookie(properties: props)
        }
    }

    // MARK: - Save

    private func startObserving() {
        guard !observing else { return }
        observing = true
        cookieStore.add(self)
    }

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        scheduleSave()
    }

    /// 쿠키 변경이 몰려 들어오므로 잠시 모았다가 한 번에 저장
    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    /// 지금 바로 저장 (앱 종료 직전 등). completion 은 메인 스레드에서 호출된다.
    func saveNow(completion: (() -> Void)? = nil) {
        pendingSave?.cancel()
        pendingSave = nil
        guard isEnabled else {
            deleteSavedCookies()
            completion?()
            return
        }
        let bases = allowedBases()
        cookieStore.getAllCookies { [weak self] cookies in
            guard let self else { completion?(); return }
            let now = Date()
            let keep = cookies.filter { Self.shouldKeep($0, allowedBases: bases, now: now) }
            self.write(keep)
            DispatchQueue.main.async { completion?() }
        }
    }

    private func allowedBases() -> Set<String> {
        Set(AppSettings.shared.sites.compactMap { $0.resolvedURL?.host?.lowercased() }.map(Domain.base))
    }

    /// 저장·복원할 쿠키: 등록된 사이트 도메인의, 만료되지 않은 세션 쿠키만
    private static func shouldKeep(_ cookie: HTTPCookie, allowedBases: Set<String>, now: Date) -> Bool {
        guard cookie.isSessionOnly else { return false }          // 영구 쿠키는 WebKit 이 저장
        if let expires = cookie.expiresDate, expires < now { return false }
        let host = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        return allowedBases.contains(Domain.base(host))
    }

    private func write(_ cookies: [HTTPCookie]) {
        guard !cookies.isEmpty else { return deleteSavedCookies() }
        let list: [[String: Any]] = cookies.compactMap { cookie in
            guard let props = cookie.properties else { return nil }
            var dict: [String: Any] = [:]
            for (key, value) in props {
                switch value {
                case let v as String: dict[key.rawValue] = v
                case let v as Date: dict[key.rawValue] = v
                case let v as NSNumber: dict[key.rawValue] = v
                case let v as URL: dict[key.rawValue] = v.absoluteString
                default: dict[key.rawValue] = "\(value)"
                }
            }
            return dict
        }
        do {
            let folder = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            // 폴더가 이미 있으면(파비콘 저장 등으로 먼저 만들어졌으면) 위 권한이 적용되지 않으므로 다시 맞춘다.
            // 그래야 파일을 쓰는 순간(600 으로 바꾸기 전)에도 다른 사용자가 읽을 수 없다.
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            let data = try PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
            try data.write(to: fileURL, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            NSLog("AllDict: 세션 쿠키 저장 실패: \(error.localizedDescription)")
        }
    }

    func deleteSavedCookies() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// 도메인 비교용 도우미
enum Domain {
    /// "ko.dict.naver.com" → "naver.com", "www.example.co.kr" → "example.co.kr"
    static func base(_ host: String) -> String {
        // IP 주소는 그대로 비교한다 (끝 두 자리만 보면 192.168.0.1 과 10.0.0.1 이 같은 사이트가 됨)
        if host.contains(":") || host.split(separator: ".").allSatisfy({ Int($0) != nil }) { return host }
        let parts = host.split(separator: ".")
        guard parts.count > 2 else { return host }
        let secondLevel: Set<String> = ["co", "or", "go", "ac", "ne", "re", "com", "net", "org", "gov", "edu"]
        let tld = parts[parts.count - 1]
        let sld = String(parts[parts.count - 2])
        if tld.count == 2 && secondLevel.contains(sld) {
            return parts.suffix(3).joined(separator: ".")
        }
        return parts.suffix(2).joined(separator: ".")
    }
}
