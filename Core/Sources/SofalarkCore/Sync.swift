import CryptoKit
import Foundation

/// Sync identity shared across platforms. A source's fingerprint is a hash of its address + username, so the same
/// provider lines up across a person's devices for watch-history sync, without the address or credentials ever
/// leaving the device. The normalization and hash match the Kotlin and TypeScript versions byte for byte.
public enum Sync {
    public static func fingerprint(server: String, user: String) -> String {
        let place = server.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        let key = place + "\n" + user.trimmingCharacters(in: .whitespacesAndNewlines)
        let hex = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(32))
    }
}
