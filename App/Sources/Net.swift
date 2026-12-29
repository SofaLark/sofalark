import Foundation
import Network
import Security
import SofalarkCore

/// Whether the way out is mobile data or a phone's hotspot.
enum WayOut {
    private static let monitor: NWPathMonitor = { let m = NWPathMonitor(); m.start(queue: DispatchQueue(label: "sofalark.way")); return m }()
    static func begin() { _ = monitor }
    static var dear: Bool { monitor.currentPath.isExpensive || monitor.currentPath.isConstrained }
}

/// The app's one way to the network.
struct WebFetcher: Fetcher {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 45
        c.timeoutIntervalForResource = 300
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.httpAdditionalHeaders = ["User-Agent": Playback.agent]
        return URLSession(configuration: c)
    }()

    func data(_ url: URL) async throws -> Data {
        do {
            let (d, r) = try await Self.session.data(from: url)
            try Self.check(r)
            return d
        } catch { throw Self.plain(error) }
    }

    /// Large files (TV guides) go to disk. The caller removes the file.
    static func download(_ url: URL) async throws -> URL {
        do {
            var q = URLRequest(url: url)
            q.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            let (f, r) = try await session.download(for: q)
            let to = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: f, to: to)
            do { try check(r) } catch { try? FileManager.default.removeItem(at: to); throw error }
            return to
        } catch { throw plain(error) }
    }

    private static func check(_ r: URLResponse) throws {
        guard let code = (r as? HTTPURLResponse)?.statusCode, !(200..<300).contains(code) else { return }
        throw code == 401 || code == 403 ? SourceError.wrongLogin : SourceError.server(code)
    }

    static func plain(_ e: Error) -> Error {
        guard let u = e as? URLError else { return e }
        switch u.code {
        case .cancelled: return CancellationError()
        case .notConnectedToInternet: return SourceError.offline("this iPhone is offline")
        case .timedOut: return SourceError.offline("it took too long to answer")
        case .cannotFindHost, .dnsLookupFailed: return SourceError.offline("no server with this name")
        case .serverCertificateUntrusted, .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot:
            return SourceError.offline("its security certificate isn't valid")
        default: return SourceError.offline("code \(u.code.rawValue)")
        }
    }
}

/// Passwords and the lock's code, on this phone only.
enum Keychain {
    static let service = "sofalark"
    private static func query(_ name: String, _ service: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name]
    }
    static func get(_ name: String, in s: String = service) -> String? {
        var q = query(name, s)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    /// iOS keeps these when the app is deleted: a fresh start must not find old ones.
    static func clear() { SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary) }
    @discardableResult
    static func set(_ name: String, _ value: String?, in s: String = service) -> Bool {
        SecItemDelete(query(name, s) as CFDictionary)
        guard let v = value else { return true }
        var q = query(name, s)
        q[kSecValueData] = Data(v.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

/// The app's own files.
enum Disk {
    static let support = folder(.applicationSupportDirectory), caches = folder(.cachesDirectory)
    private static func folder(_ d: FileManager.SearchPathDirectory) -> URL {
        let u = FileManager.default.urls(for: d, in: .userDomainMask)[0].appendingPathComponent("Sofalark", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func read<T: Decodable>(_ t: T.Type, _ u: URL) -> T? { (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(t, from: $0) } }
    static func write<T: Encodable>(_ v: T, _ u: URL) {
        guard let d = try? JSONEncoder().encode(v) else { return }
        try? d.write(to: u, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func age(_ u: URL) -> TimeInterval? {
        ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date).map { Date().timeIntervalSince($0) }
    }
}
