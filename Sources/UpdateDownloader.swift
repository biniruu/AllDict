import Cocoa
import Combine

/// 최신 릴리스의 DMG 를 다운로드 폴더에 내려받아 연다. 설치(앱 교체)는 사용자가 한다.
///
/// GitHub 계정이나 통신 경로가 뚫리면 DMG 와 거기 적힌 SHA-256 을 함께 바꿔치기할 수 있다. 그래서 GitHub 의 응답에서는
/// 버전 번호만 쓰고, 파일은 배포자만 가진 키로 만든 서명(.sig)을 앱에 든 공개 키로 확인한 뒤에만 연다.
final class UpdateDownloader: ObservableObject {
    static let shared = UpdateDownloader()

    enum State: Equatable {
        case idle
        case downloading(Double)
        case finished(URL)
        case failed
        /// 배포자가 서명한 파일이 아니다
        case untrusted
    }

    private struct UntrustedFile: Error {}

    @Published private(set) var state: State = .idle

    private static let maxInfoBytes: Int64 = 1_000_000
    private static let maxFileBytes: Int64 = 100_000_000

    private let releaseURL: URL
    private let repositoryURL: URL
    private let publicKey: String?
    private let currentVersion: String?
    private let directory: URL
    private let open: (URL) -> Void
    private let session = URLSession(configuration: .ephemeral)
    /// 서명을 확인한 파일의 SHA-256
    private var verifiedHash: String?

    init(releaseURL: URL = AppInfo.latestReleaseAPIURL,
         repositoryURL: URL = AppInfo.repositoryURL,
         publicKey: String? = AppInfo.updatePublicKey,
         currentVersion: String? = AppInfo.version,
         directory: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0],
         open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.releaseURL = releaseURL
        self.repositoryURL = repositoryURL
        self.publicKey = publicKey
        self.currentVersion = currentVersion
        self.directory = directory
        self.open = open
    }

    func start() {
        if case .downloading = state { return }
        state = .downloading(0)
        Task { @MainActor in
            do {
                let (file, hash) = try await fetch()
                verifiedHash = hash
                state = .finished(file)
                open(file)
            } catch is UntrustedFile {
                state = .untrusted
            } catch {
                state = .failed
            }
        }
    }

    /// 내려받은 파일 다시 열기. 그 사이 지웠거나 내용이 바뀌었으면 다시 내려받는다
    func openDownloaded() {
        guard case .finished(let file) = state else { return }
        if let verifiedHash, (try? UpdateSignature.sha256(of: file)) == verifiedHash {
            open(file)
        } else {
            start()
        }
    }

    /// 서명을 확인해 다운로드 폴더에 저장한 파일과 그 SHA-256
    private func fetch() async throws -> (URL, String) {
        guard let publicKey, let currentVersion else { throw URLError(.cancelled) }

        var request = URLRequest(url: releaseURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (info, infoResponse) = try await session.data(for: request, delegate: Transfer(maxBytes: Self.maxInfoBytes))
        guard let version = UpdateChecker.version(from: info, response: infoResponse),
              UpdateChecker.isVersion(version, newerThan: currentVersion) else { throw URLError(.badServerResponse) }

        // 주소와 파일 이름은 응답에 적힌 것을 쓰지 않고 버전으로 직접 만든다
        let name = "AllDict-\(version).dmg"
        let fileURL = repositoryURL.appendingPathComponent("releases/download/v\(version)/\(name)")

        let (signature, signatureResponse) = try await session.data(
            from: fileURL.appendingPathExtension("sig"), delegate: Transfer(maxBytes: Self.maxInfoBytes))
        // 서명이 없는 릴리스도 믿지 않는다 (공격자가 서명만 빼고 올릴 수 있다)
        if Self.status(signatureResponse) == 404 { throw UntrustedFile() }
        guard Self.status(signatureResponse) == 200 else { throw URLError(.badServerResponse) }

        let (temporary, response) = try await session.download(
            from: fileURL, delegate: Transfer(maxBytes: Self.maxFileBytes) { [weak self] fraction in
                DispatchQueue.main.async { [weak self] in
                    guard let self, case .downloading = self.state else { return }
                    self.state = .downloading(fraction)
                }
            })
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard Self.status(response) == 200 else { throw URLError(.badServerResponse) }

        let hash = try UpdateSignature.sha256(of: temporary)
        guard UpdateSignature.isValid(String(decoding: signature, as: UTF8.self),
                                      version: version, sha256: hash, publicKey: publicKey)
        else { throw UntrustedFile() }
        return (try save(temporary, name: name, from: fileURL), hash)
    }

    private static func status(_ response: URLResponse) -> Int? {
        (response as? HTTPURLResponse)?.statusCode
    }

    private func save(_ temporary: URL, name: String, from url: URL) throws -> URL {
        // 브라우저로 받은 파일처럼 격리 표시를 남겨, 처음 열 때 macOS 의 확인(Gatekeeper)을 거치게 한다
        var source = temporary
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
            kLSQuarantineAgentNameKey as String: "AllDict",
            kLSQuarantineDataURLKey as String: url,
        ]
        try source.setResourceValues(values)

        // 같은 이름의 파일이 있으면 덮어쓰지 않고 번호를 붙인다
        let base = (name as NSString).deletingPathExtension
        var file = directory.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = directory.appendingPathComponent("\(base) \(number).dmg")
            number += 1
        }
        try FileManager.default.moveItem(at: source, to: file)
        return file
    }
}

/// 요청 하나의 제한: GitHub 의 https 주소로만 리디렉션을 따라가고, 너무 큰 응답은 받다가 멈춘다
private final class Transfer: NSObject, URLSessionTaskDelegate {
    private let maxBytes: Int64
    private let onProgress: ((Double) -> Void)?
    private var observation: NSKeyValueObservation?

    init(maxBytes: Int64, onProgress: ((Double) -> Void)? = nil) {
        self.maxBytes = maxBytes
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [weak self, weak task] progress, _ in
            guard let self, let task else { return }
            if max(task.countOfBytesReceived, task.countOfBytesExpectedToReceive) > self.maxBytes {
                task.cancel()
            } else {
                self.onProgress?(progress.fractionCompleted)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let host = request.url?.host?.lowercased() ?? ""
        let isGitHub = host == "github.com" || host.hasSuffix(".github.com") || host.hasSuffix(".githubusercontent.com")
        completionHandler(request.url?.scheme?.lowercased() == "https" && isGitHub ? request : nil)
    }
}
