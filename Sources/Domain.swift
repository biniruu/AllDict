import Foundation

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

extension URL {
    /// http(s) 주소인지 (대소문자 무시)
    var isWebURL: Bool {
        guard let scheme = scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    /// 호스트의 기본 도메인 (예: https://ko.dict.naver.com/ → naver.com). 호스트가 없으면 nil
    var baseDomain: String? {
        host.map { Domain.base($0.lowercased()) }
    }
}
