import Cocoa
import WebKit

/// 사이트 파비콘을 받아 메모리·디스크에 보관한다.
/// 페이지가 다 열리면 문서의 <link rel="icon"> 을 찾아 내려받고, 없으면 /favicon.ico 를 쓴다.
final class FaviconStore {
    static let shared = FaviconStore()

    /// 아이콘이 새로 준비되면 사이트 ID 와 함께 호출 (메인 스레드)
    var onUpdate: ((UUID) -> Void)?

    private var memory: [UUID: NSImage] = [:]
    private var inFlight = Set<UUID>()

    private var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "AllDict", isDirectory: true)
            .appendingPathComponent("Favicons", isDirectory: true)
    }

    private func fileURL(for site: Site) -> URL {
        folder.appendingPathComponent(site.id.uuidString + ".png")
    }

    func image(for site: Site) -> NSImage? {
        if let cached = memory[site.id] { return cached }
        if let data = try? Data(contentsOf: fileURL(for: site)), let image = NSImage(data: data) {
            memory[site.id] = image
            return image
        }
        return nil
    }

    /// 주소가 바뀐 사이트는 아이콘을 다시 받도록 지운다
    func invalidate(siteID: UUID) {
        memory[siteID] = nil
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(siteID.uuidString + ".png"))
    }

    /// 페이지 로드가 끝났을 때 호출. 아직 아이콘이 없을 때만 받는다.
    func fetchIfNeeded(for site: Site, from webView: WKWebView) {
        guard image(for: site) == nil, !inFlight.contains(site.id) else { return }
        inFlight.insert(site.id)

        let script = """
        (function() {
          var links = Array.from(document.querySelectorAll('link[rel~="icon"], link[rel="apple-touch-icon"], link[rel="shortcut icon"]'));
          var best = null, bestSize = 0;
          links.forEach(function(l) {
            var s = 0;
            if (l.sizes && l.sizes.value) { var m = l.sizes.value.match(/(\\d+)x/); if (m) s = parseInt(m[1]); }
            if (l.rel.indexOf('apple-touch-icon') >= 0 && s == 0) s = 180;
            if (s == 0) s = 32;
            if (s > bestSize && s <= 256) { best = l.href; bestSize = s; }
          });
          return best || (location.origin + '/favicon.ico');
        })()
        """
        webView.evaluateJavaScript(script) { [weak self] result, _ in
            guard let self else { return }
            let fallback = site.resolvedURL.flatMap { URL(string: "/favicon.ico", relativeTo: $0)?.absoluteURL }
            guard let url = (result as? String).flatMap(URL.init(string:)) ?? fallback,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                self.inFlight.remove(site.id)
                return
            }
            self.download(url, for: site, fallback: fallback)
        }
    }

    /// 아직 열지 않은 탭용: 페이지 HTML 에서 아이콘 주소를 찾아 미리 받아 둔다
    func prefetch(_ sites: [Site]) {
        for site in sites where image(for: site) == nil && !inFlight.contains(site.id) {
            guard let pageURL = site.resolvedURL else { continue }
            inFlight.insert(site.id)
            let fallback = URL(string: "/favicon.ico", relativeTo: pageURL)?.absoluteURL
            var request = URLRequest(url: pageURL, timeoutInterval: 15)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                             forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
                let base = response?.url ?? pageURL
                // 앞부분만 자르면 멀티바이트 글자(한글 등) 중간이 잘릴 수 있어, 깨진 바이트는 대체 문자로 두고 읽는다
                let html = data.map { String(decoding: $0.prefix(200_000), as: UTF8.self) } ?? ""
                let iconURL = Self.iconURL(inHTML: html, base: base) ?? fallback
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let iconURL { self.download(iconURL, for: site, fallback: fallback) }
                    else { self.inFlight.remove(site.id) }
                }
            }.resume()
        }
    }

    /// <link rel="...icon..." href="..."> 중 가장 큰(256px 이하) 아이콘 주소
    static func iconURL(inHTML html: String, base: URL) -> URL? {
        guard let linkRegex = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]) else { return nil }
        func attr(_ name: String, in tag: String) -> String? {
            let pattern = "\\b" + name + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
            for i in 1...3 {
                if let r = Range(m.range(at: i), in: tag) { return String(tag[r]) }
            }
            return nil
        }
        var best: (url: URL, size: Int)?
        let ns = html as NSString
        for match in linkRegex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: match.range)
            guard let rel = attr("rel", in: tag)?.lowercased(), rel.contains("icon"),
                  let href = attr("href", in: tag)?.replacingOccurrences(of: "&amp;", with: "&"),
                  let url = URL(string: href, relativeTo: base)?.absoluteURL else { continue }
            var size = 32
            if let sizes = attr("sizes", in: tag), let w = Int(sizes.lowercased().split(separator: "x").first ?? "") { size = w }
            else if rel.contains("apple-touch-icon") { size = 180 }
            guard size <= 256 else { continue }
            if best == nil || size > best!.size { best = (url, size) }
        }
        return best?.url
    }

    /// 이보다 큰 응답은 아이콘으로 보지 않는다 (페이지가 정한 주소의 내용을 앱 안에서 해석하므로 크기를 제한)
    private static let maxIconBytes = 1_000_000

    private func download(_ url: URL, for site: Site, fallback: URL?) {
        // 페이지 HTML 에 적힌 아이콘 주소가 file: 등이면 로컬 파일을 읽게 되므로 http(s) 만 받는다
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            if let fallback, fallback != url { download(fallback, for: site, fallback: nil) }
            else { inFlight.remove(site.id) }
            return
        }
        URLSession.shared.dataTask(with: url) { [weak self] data, response, _ in
            let statusOK = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            let data = statusOK ? data.flatMap { $0.count <= Self.maxIconBytes ? $0 : nil } : nil
            DispatchQueue.main.async {
                guard let self else { return }
                if let data, let image = NSImage(data: data), image.isValid {
                    self.store(image, for: site)
                    self.inFlight.remove(site.id)
                    self.onUpdate?(site.id)
                } else if let fallback, fallback != url {
                    self.download(fallback, for: site, fallback: nil)
                } else {
                    self.inFlight.remove(site.id)
                }
            }
        }.resume()
    }

    /// 32×32 PNG 로 줄여 저장
    private func store(_ image: NSImage, for site: Site) {
        let size = NSSize(width: 32, height: 32)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        let final = NSImage(size: NSSize(width: 16, height: 16))
        final.addRepresentation(rep)
        memory[site.id] = final

        if let png = rep.representation(using: .png, properties: [:]) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? png.write(to: fileURL(for: site), options: .atomic)
        }
    }
}
