import CryptoKit
import Foundation

/// 설치 파일의 서명(Ed25519). 앱과 서명 도구(Scripts/sign_update.swift)가 함께 쓴다.
enum UpdateSignature {
    /// 서명하는 내용. 버전도 넣어, 서명된 예전 설치 파일을 새 버전인 것처럼 내놓지 못하게 한다
    static func message(version: String, sha256: String) -> Data {
        Data("AllDict update\nversion: \(version)\nsha256: \(sha256)\n".utf8)
    }

    /// signature·publicKey 는 base64
    static func isValid(_ signature: String, version: String, sha256: String, publicKey: String) -> Bool {
        guard let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let signatureData = Data(base64Encoded: signature.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return false }
        return key.isValidSignature(signatureData, for: message(version: version, sha256: sha256))
    }

    static func sha256(of file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe))
            .map { String(format: "%02x", $0) }.joined()
    }
}
