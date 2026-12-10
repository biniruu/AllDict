import Foundation

/// 앱에서 탭으로 보여줄 웹사이트 하나.
struct Site: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String
    var url: String
    /// 검색 주소 템플릿. 검색어 자리에 {query}. nil 이면 자동 판단(SiteSearch)
    var searchURL: String? = nil

    var resolvedURL: URL? { URL(string: url) }
}

/// 사이트별 검색 방법
enum SiteSearch {
    static let placeholder = "{query}"

    /// 사용할 검색 주소 템플릿: 사용자가 지정한 것 → 알려진 사이트 규칙 → 없음(nil: 페이지 검색창 사용)
    static func template(for site: Site) -> String? {
        if let custom = site.searchURL?.trimmingCharacters(in: .whitespaces), !custom.isEmpty { return custom }
        return knownTemplate(for: site.url)
    }

    /// 네이버 사전(*.dict.naver.com)은 "<사전 주소>/#/search?query=검색어" 형식
    static func knownTemplate(for urlString: String) -> String? {
        guard let url = URL(string: urlString), let host = url.host?.lowercased(),
              host == "dict.naver.com" || host.hasSuffix(".dict.naver.com") else { return nil }
        var path = url.path
        while path.hasSuffix("/") { path.removeLast() }
        return "\(url.scheme ?? "https")://\(host)\(path)/#/search?query=\(placeholder)"
    }

    static func url(template: String, query: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#?/")
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: template.replacingOccurrences(of: placeholder, with: encoded))
    }

    /// 사용자가 입력한 검색 주소 검사: 비어 있으면 OK(자동), 아니면 http(s) + {query} 포함
    static func isValidTemplate(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return true }
        guard s.contains(placeholder),
              let url = URL(string: s.replacingOccurrences(of: placeholder, with: "test")),
              url.isWebURL, url.host != nil else { return false }
        return true
    }
}
