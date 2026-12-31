import CryptoKit
import Foundation
import Security

/// Random values and hashes for OAuth.
enum Secrets {
    static func random() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess)
        return Data(bytes).base64URL
    }

    static func sha256(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64URL
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString()
            .replacing("+", with: "-")
            .replacing("/", with: "_")
            .replacing("=", with: "")
    }

    init?(base64URL value: String) {
        let base64 = value.replacing("-", with: "+").replacing("_", with: "/")
        self.init(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
    }
}

/// Codable values in the Keychain. Tokens never leave this device. A synced
/// item follows the person to a new iPhone through iCloud Keychain.
struct KeychainItem<Value: Codable> {
    let name: String
    var isSynced = false

    private var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.mirageml.mirage",
            kSecAttrAccount: name,
            kSecAttrSynchronizable: isSynced,
        ]
    }

    func read() -> Value? {
        var result: CFTypeRef?
        let lookup = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    func write(_ value: Value?) throws {
        SecItemDelete(query as CFDictionary)
        guard let value else { return }
        let item = query.merging([
            kSecValueData: try JSONEncoder().encode(value),
            kSecAttrAccessible: isSynced
                ? kSecAttrAccessibleAfterFirstUnlock
                : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}

struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        "Your iPhone couldn’t save your sign-in securely (\(status)). Try again."
    }
}
