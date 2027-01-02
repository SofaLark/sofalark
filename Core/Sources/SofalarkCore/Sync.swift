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

public extension Source {
    /// The sync key for this source, or nil for the demo and picked files, which have nothing to sync.
    var fingerprint: String? {
        switch place {
        case .login(let server, let user): return Sync.fingerprint(server: server, user: user)
        case .playlist(let address): return Sync.fingerprint(server: address, user: "")
        case .file, .demo: return nil
        }
    }
}
