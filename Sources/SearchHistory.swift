import Foundation

/// 검색 기록을 보관하는 기간
enum HistoryRetention: String, CaseIterable, Identifiable {
    case day, week, month, year, forever

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: return "1일"
        case .week: return "일주일"
        case .month: return "한 달"
        case .year: return "1년"
        case .forever: return "영구적"
        }
    }

    /// 이 시각보다 오래된 기록은 지운다. nil 이면 지우지 않는다
    func cutoff(from now: Date) -> Date? {
        let offset: DateComponents
        switch self {
        case .day: offset = DateComponents(day: -1)
        case .week: offset = DateComponents(day: -7)
        case .month: offset = DateComponents(month: -1)
        case .year: offset = DateComponents(year: -1)
        case .forever: return nil
        }
        return Calendar.current.date(byAdding: offset, to: now)
    }
}

/// 검색창에서 검색한 검색어 기록 (최근 것부터). UserDefaults 에 저장된다.
final class SearchHistory: ObservableObject {
    static let shared = SearchHistory()

    /// 넘으면 가장 오래된 것부터 지운다
    static let maxCount = 100
    private static let key = "searchHistory"

    struct Entry: Codable, Equatable {
        var query: String
        var date: Date
    }

    private let defaults: UserDefaults
    @Published private(set) var entries: [Entry]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// 같은 검색어가 이미 있으면 맨 앞으로 옮긴다
    func add(_ query: String, retention: HistoryRetention, now: Date = Date()) {
        guard !query.isEmpty else { return }
        entries.removeAll { $0.query == query }
        entries.insert(Entry(query: query, date: now), at: 0)
        if entries.count > Self.maxCount { entries.removeLast(entries.count - Self.maxCount) }
        removeExpired(retention: retention, now: now)
        save()
    }

    func remove(_ query: String) {
        entries.removeAll { $0.query == query }
        save()
    }

    func removeAll() {
        entries = []
        save()
    }

    /// 드롭다운에 보여줄 검색어 (보관 기간이 지난 것은 지우고)
    func queries(retention: HistoryRetention, now: Date = Date()) -> [String] {
        prune(retention: retention, now: now)
        return entries.map(\.query)
    }

    func prune(retention: HistoryRetention, now: Date = Date()) {
        let count = entries.count
        removeExpired(retention: retention, now: now)
        if entries.count != count { save() }
    }

    /// 입력한 글자가 들어간 검색어인지 (대소문자 무시). 한글은 조합 중인 글자도 맞춘다
    static func matches(_ query: String, filter: String) -> Bool {
        let needle = jamo(filter.trimmingCharacters(in: .whitespaces))
        if needle.isEmpty { return true }
        return (jamo(query) as NSString).range(of: needle, options: .literal).location != NSNotFound
    }

    /// 한글을 낱자로 푼다. 받침은 첫소리로, 겹받침·겹모음은 두 낱자로 바꿔
    /// "ㅅ" 이나 "샂" 처럼 입력 중인 모양도 "사전" 에 맞게 한다
    private static func jamo(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.lowercased().decomposedStringWithCompatibilityMapping.unicodeScalars {
            if let parts = splitJamo[scalar.value] {
                result.append(contentsOf: parts.compactMap(Unicode.Scalar.init))
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }

    private static let splitJamo: [UInt32: [UInt32]] = [
        // 받침 → 첫소리
        0x11A8: [0x1100], 0x11A9: [0x1101], 0x11AA: [0x1100, 0x1109], 0x11AB: [0x1102],
        0x11AC: [0x1102, 0x110C], 0x11AD: [0x1102, 0x1112], 0x11AE: [0x1103], 0x11AF: [0x1105],
        0x11B0: [0x1105, 0x1100], 0x11B1: [0x1105, 0x1106], 0x11B2: [0x1105, 0x1107],
        0x11B3: [0x1105, 0x1109], 0x11B4: [0x1105, 0x1110], 0x11B5: [0x1105, 0x1111],
        0x11B6: [0x1105, 0x1112], 0x11B7: [0x1106], 0x11B8: [0x1107], 0x11B9: [0x1107, 0x1109],
        0x11BA: [0x1109], 0x11BB: [0x110A], 0x11BC: [0x110B], 0x11BD: [0x110C], 0x11BE: [0x110E],
        0x11BF: [0x110F], 0x11C0: [0x1110], 0x11C1: [0x1111], 0x11C2: [0x1112],
        // 겹모음
        0x116A: [0x1169, 0x1161], 0x116B: [0x1169, 0x1162], 0x116C: [0x1169, 0x1175],
        0x116F: [0x116E, 0x1165], 0x1170: [0x116E, 0x1166], 0x1171: [0x116E, 0x1175],
        0x1174: [0x1173, 0x1175],
    ]

    private func removeExpired(retention: HistoryRetention, now: Date) {
        guard let cutoff = retention.cutoff(from: now) else { return }
        entries.removeAll { $0.date < cutoff }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
