import Cocoa
import Combine
import CryptoKit

/// 최신 릴리스의 DMG 를 다운로드 폴더에 내려받아 연다. 설치(앱 교체)는 사용자가 한다.
final class UpdateDownloader: ObservableObject {
    static let shared = UpdateDownloader()

    enum State: Equatable {
        case idle
        case downloading(Double)
        case finished(URL)
        case failed
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
            /// "sha256:…"
            let digest: String?
        }
        let assets: [Asset]
    }

    @Published private(set) var state: State = .idle

    private let releaseURL: URL
    /// 이 주소로 시작하는 파일만 내려받는다
    private let assetPrefix: String
    private let directory: URL
    private let open: (URL) -> Void
    private let session = URLSession(configuration: .ephemeral)
    private var observation: NSKeyValueObservation?

    init(releaseURL: URL = AppInfo.latestReleaseAPIURL,
         assetPrefix: String = AppInfo.repositoryURL.absoluteString + "/releases/download/",
         directory: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0],
         open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.releaseURL = releaseURL
        self.assetPrefix = assetPrefix
        self.directory = directory
        self.open = open
    }

    func start() {
        if case .downloading = state { return }
        state = .downloading(0)

        var request = URLRequest(url: releaseURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { [weak self] data, response, _ in
            let asset = (response as? HTTPURLResponse)?.statusCode == 200
                ? data.flatMap { try? JSONDecoder().decode(Release.self, from: $0) }?
                    .assets.first { $0.name.hasPrefix("AllDict-") && $0.name.hasSuffix(".dmg") }
                : nil
            DispatchQueue.main.async { self?.download(asset) }
        }.resume()
    }

    /// 내려받은 파일 다시 열기. 그 사이 지웠으면 다시 내려받는다
    func openDownloaded() {
        guard case .finished(let file) = state else { return }
        if FileManager.default.fileExists(atPath: file.path) {
            open(file)
        } else {
            start()
        }
    }

    private func download(_ asset: Release.Asset?) {
        guard let asset, let digest = asset.digest,
              asset.browser_download_url.absoluteString.hasPrefix(assetPrefix),
              !asset.name.contains("/")
        else {
            state = .failed
            return
        }
        let task = session.downloadTask(with: asset.browser_download_url) { [weak self] location, response, _ in
            guard let self else { return }
            // 임시 파일은 이 블록이 끝나면 지워지므로 여기서 옮긴다
            let file = (response as? HTTPURLResponse)?.statusCode == 200
                ? location.flatMap { try? self.save($0, asset: asset, digest: digest) }
                : nil
            DispatchQueue.main.async { self.finish(file) }
        }
        observation = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            DispatchQueue.main.async {
                guard let self, case .downloading = self.state else { return }
                self.state = .downloading(progress.fractionCompleted)
            }
        }
        task.resume()
    }

    private func finish(_ file: URL?) {
        observation = nil
        guard let file else {
            state = .failed
            return
        }
        state = .finished(file)
        open(file)
    }

    /// 릴리스에 적힌 SHA-256 과 같은 파일만 저장한다
    private func save(_ location: URL, asset: Release.Asset, digest: String) throws -> URL {
        let hash = SHA256.hash(data: try Data(contentsOf: location))
            .map { String(format: "%02x", $0) }.joined()
        guard digest.lowercased() == "sha256:\(hash)" else { throw CocoaError(.fileReadCorruptFile) }

        // 브라우저로 받은 파일처럼 격리 표시를 남겨, 처음 열 때 macOS 의 확인(Gatekeeper)을 거치게 한다
        var source = location
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
            kLSQuarantineAgentNameKey as String: "AllDict",
            kLSQuarantineDataURLKey as String: asset.browser_download_url,
        ]
        try source.setResourceValues(values)

        // 같은 이름의 파일이 있으면 덮어쓰지 않고 번호를 붙인다
        let base = (asset.name as NSString).deletingPathExtension
        var file = directory.appendingPathComponent(asset.name)
        var number = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = directory.appendingPathComponent("\(base) \(number).dmg")
            number += 1
        }
        try FileManager.default.moveItem(at: source, to: file)
        return file
    }
}
