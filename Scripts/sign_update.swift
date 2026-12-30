// 배포용 DMG 에 서명하는 도구 (package.sh 가 Sources/UpdateSignature.swift 와 함께 빌드해 쓴다)
//
//   sign_update key                             서명 키를 만들고(이미 있으면 그대로) 공개 키를 출력
//   sign_update sign <DMG> <버전> <공개 키>       서명을 출력
//
// 비밀 키는 로그인 키체인에만 있고 화면이나 파일로 내보내지 않는다.
import CryptoKit
import Foundation
import Security

@main
enum SignUpdate {
    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "AllDict update signing key",
        kSecAttrAccount: "ed25519",
    ]

    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        switch (arguments.first, arguments.count) {
        case ("key", 1):
            print(publicKey(of: loadKey() ?? createKey()))
        case ("sign", 4):
            sign(URL(fileURLWithPath: arguments[1]), version: arguments[2], publicKey: arguments[3])
        default:
            fail("사용법: sign_update key | sign_update sign <DMG> <버전> <공개 키>")
        }
    }

    private static func sign(_ file: URL, version: String, publicKey expected: String) {
        guard let key = loadKey() else { fail("키체인에 서명 키가 없습니다. ./package.sh --init-key 를 실행하세요.") }
        // 앱에 든 공개 키와 짝이 맞지 않으면 사용자의 앱이 서명을 거부한다
        guard publicKey(of: key) == expected else { fail("키체인의 서명 키가 Info.plist 의 공개 키와 맞지 않습니다.") }
        do {
            let hash = try UpdateSignature.sha256(of: file)
            let signature = try key.signature(for: UpdateSignature.message(version: version, sha256: hash))
                .base64EncodedString()
            guard UpdateSignature.isValid(signature, version: version, sha256: hash, publicKey: expected) else {
                fail("서명을 확인하지 못했습니다.")
            }
            print(signature)
        } catch {
            fail("서명하지 못했습니다: \(error.localizedDescription)")
        }
    }

    private static func publicKey(of key: Curve25519.Signing.PrivateKey) -> String {
        key.publicKey.rawRepresentation.base64EncodedString()
    }

    /// 키체인에 키가 없을 때만 nil. 읽지 못했을 때 새 키를 만들면 안 되므로 다른 오류는 바로 끝낸다
    private static func loadKey() -> Curve25519.Signing.PrivateKey? {
        var result: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let text = result as? Data, let raw = Data(base64Encoded: text),
              let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
        else { fail("키체인의 서명 키를 읽지 못했습니다 (\(status)).") }
        return key
    }

    private static func createKey() -> Curve25519.Signing.PrivateKey {
        let key = Curve25519.Signing.PrivateKey()
        let attributes = item.merging([
            kSecAttrLabel: "AllDict 업데이트 서명 키",
            kSecValueData: Data(key.rawRepresentation.base64EncodedString().utf8),
        ]) { $1 }
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { fail("서명 키를 키체인에 저장하지 못했습니다 (\(status)).") }
        return key
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}
