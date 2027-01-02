import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sofalark's optional sign-in: one purchase, five places and more when extra screens are bought, on any phone of the buyer and of the people they add by email. The server side is in `server/`.
/// Nobody needs it to use or buy the app. Without it nothing here talks to a server.
public struct AccountState: Codable, Equatable, Sendable {
    public struct Device: Codable, Equatable, Identifiable, Sendable {
        public var id: String, name: String, added: Double, seen: Double, me: Bool
        /// The email of whoever uses it. Only the buyer sees this, and only for other people's phones.
        public var who: String?
    }
    /// Somebody the buyer shares Pro with. They sign in with this email of their own.
    public struct Member: Codable, Equatable, Identifiable, Sendable {
        public var id: String, email: String, joined: Bool, devices: Int
    }
    public enum Standing: String, Codable, Sendable { case active, full, removed, nopro }
    /// Whose sign-in this is. Partly hidden ("o•••n@example.com").
    public var email: String
    public var limit: Int
    /// This phone showed the App Store's receipt for the purchase.
    public var owner: Bool
    /// May change the list right now.
    public var manage: Bool
    public var state: Standing
    public var devices: [Device]
    /// Places in use, other people's too: `devices` shows somebody Pro is shared with only their own.
    public var used: Int?
    /// This phone may add and remove people.
    public var admin: Bool?
    /// Pro was bought with this email.
    public var bought: Bool?
    public var members: [Member]?
    public var most: Int?
    /// Who shares Pro with this email, partly hidden.
    public var plan: String?
    /// Somebody added this email to their Pro; it waits for a yes.
    public var invite: String?
    /// How many screens the buyer can still add, on a phone that may do so.
    public var screens: Int?
}

public enum AccountError: Error, Equatable, LocalizedError {
    case offline, said(String)
    public var errorDescription: String? {
        guard case .said(let what) = self else { return "Sofalark's sign-in can't be reached. Check your connection and try again." }
        switch what {
        case "email": return "That doesn't look like an email address."
        case "code": return "That's not the code. Look for the newest email from Sofalark."
        case "expired": return "That code no longer works. Ask for a new one."
        case "slow": return "That was a lot of tries. Wait an hour and try again."
        case "busy": return "Too many people are signing in today. Try again tomorrow; Pro stays on where it is."
        case "mail": return "The email couldn't be sent. Check the address and try again."
        case "signedout": return "This phone is no longer signed in."
        case "manage": return "Changing the devices needs a new code from the buyer's email."
        case "refunded": return "The App Store refunded this purchase, so it can't be used."
        case "self": return "That's your own email. Add the email of someone else."
        case "members": return "You already share Pro with the most people possible. Remove someone first."
        case "nopro", "member": return "Only the person who has Sofalark Pro can do that."
        case "gone": return "That is already off the list."
        default: return "Something went wrong on our side. Try again in a while."
        }
    }
}

/// Where the sign-in is kept: Keychain and iCloud in the app, memory in the tests.
@MainActor public protocol AccountVault: AnyObject {
    var token: String? { get set }
    var cache: Data? { get set }
    /// In the buyer's iCloud: this purchase is used with a sign-in, so the buyer's other phones ask the server too.
    var linked: Bool { get set }
}

@MainActor public final class Account {
    public typealias Wire = (URLRequest) async throws -> (Data, Int)
    private struct Kept: Codable { var at: Date, state: AccountState }
    private struct Problem: Decodable { var error: String, email: String? }
    private struct Fresh: Decodable { var token: String }
    /// How long Pro stays on without an answer from the server.
    public static let patience: TimeInterval = 30 * 86_400

    private let base: URL, device: String, name: String, vault: AccountVault, wire: Wire
    private var kept: Kept?
    private var running: Task<Void, Never>?
    /// The purchase on this phone is already used with another email.
    public private(set) var elsewhere: String?

    public init(base: URL, device: String, name: String, vault: AccountVault, wire: @escaping Wire) {
        self.base = base; self.device = device; self.name = name; self.vault = vault; self.wire = wire
        if vault.token != nil { kept = vault.cache.flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } }
    }

    public var signedIn: Bool { vault.token != nil }
    public var state: AccountState? { signedIn ? kept?.state : nil }
    /// Whether Pro is on by this sign-in. `bought`: this phone has the App Store's purchase; it isn't switched off for our silence.
    public func allows(bought: Bool, now: Date = Date()) -> Bool {
        guard signedIn, let k = kept else { return false }
        switch k.state.state {
        case .active: return bought || now.timeIntervalSince(k.at) < Self.patience
        case .nopro: return bought
        case .full, .removed: return false
        }
    }

    // MARK: on every start

    /// Asks how things are. `receipt` is the App Store's signed text for the purchase, when this phone has it. One at a time.
    public func refresh(receipt: String?) async {
        let before = running
        let t = Task { @MainActor in
            await before?.value
            await self.look(receipt)
        }
        running = t
        await t.value
    }
    private func look(_ receipt: String?) async {
        if signedIn {
            do {
                try await ask("GET", "me")
                if let r = receipt, (state?.bought ?? state?.owner) == false { try await attach(r) }
                return
            } catch AccountError.said("signedout") {} // removed by the buyer, or the sign-in was deleted
            catch { return }
        }
        guard let r = receipt, vault.linked else { return }
        do { try await enter("join", ["receipt": r]) } catch AccountError.said("notlinked") { vault.linked = false } catch {}
    }

    // MARK: signing in

    public func sendCode(to email: String) async throws { _ = try await call("POST", "code", ["email": email, "v": 2], signed: false) }
    public func signIn(email: String, code: String, receipt: String?) async throws {
        await running?.value
        elsewhere = nil
        try await enter("signin", ["email": email, "code": code, "v": 2])
        // Signed in either way: a receipt that can't be tied to this email is told apart, not an error.
        if let r = receipt { try? await attach(r) }
    }
    private func attach(_ receipt: String, move: Bool = false) async throws {
        do {
            try await ask("POST", "purchase", ["receipt": receipt, "move": move])
            elsewhere = nil; vault.linked = true
        } catch AccountError.said(let e) where e.hasPrefix("linked ") { elsewhere = String(e.dropFirst(7)) }
    }
    /// Use the purchase with this email from now on, and no longer with the other one.
    public func move(receipt: String) async throws { try await attach(receipt, move: true) }

    // MARK: the list

    public func remove(_ id: String) async throws { try await ask("POST", "devices/remove", ["id": id]) }
    public func rename(_ id: String, _ name: String) async throws { try await ask("POST", "devices/rename", ["id": id, "name": name]) }
    public func useHere() async throws { try await ask("POST", "here", [:]) }
    public func sendManageCode() async throws { _ = try await call("POST", "manage/code", [:]) }
    public func manage(code: String) async throws { try await ask("POST", "manage", ["code": code, "v": 2]) }
    /// Shares Pro with whoever signs in with this email. Nothing is sent to them.
    public func add(member email: String) async throws { try await ask("POST", "members/add", ["email": email]) }
    public func remove(member id: String) async throws { try await ask("POST", "members/remove", ["id": id]) }
    /// Extra screens: `proof` is the App Store's signed text for them. The same one may be shown twice; it counts once.
    public func addScreens(_ proof: String) async throws { try await ask("POST", "screens", ["receipt": proof]) }
    public func join() async throws { try await ask("POST", "members/join", [:]) }
    public func leave() async throws { try await ask("POST", "members/leave", [:]) }
    public func signOut() async throws { try await ask("POST", "signout", [:]) }
    /// The email address, the list and every sign-in are deleted on the server.
    public func delete() async throws { try await ask("POST", "delete", [:]); vault.linked = false }

    // MARK: profiles & sync

    public struct Profile: Codable, Equatable, Identifiable, Sendable { public var id: String; public var name: String; public var created: Double }
    private struct Profiles: Decodable { var profiles: [Profile] }
    public struct SyncReply: Decodable, Sendable { public var items: [SyncItem]; public var more: Bool }

    public func profiles() async throws -> [Profile] { try decodeProfiles(await call("GET", "profiles")) }
    public func addProfile(name: String) async throws -> [Profile] { try decodeProfiles(await call("POST", "profiles", ["name": name])) }
    public func renameProfile(_ id: String, to name: String) async throws -> [Profile] { try decodeProfiles(await call("POST", "profiles/rename", ["id": id, "name": name])) }
    public func removeProfile(_ id: String) async throws -> [Profile] { try decodeProfiles(await call("POST", "profiles/remove", ["id": id])) }
    private func decodeProfiles(_ d: Data) throws -> [Profile] {
        guard let p = try? JSONDecoder().decode(Profiles.self, from: d) else { throw AccountError.said("server") }
        return p.profiles
    }

    /// Sends this device's changed items for one profile and source (the source as its fingerprint), and returns the
    /// profile's recent items to merge back. Watch data only — no address or credentials ever go up.
    public func sync(profile: String, source: String, items: [SyncItem]) async throws -> SyncReply {
        let wire = items.map { ["item": $0.item, "fav": $0.fav, "place": $0.place, "done": $0.done, "kind": $0.kind, "seen": $0.seen, "at": $0.at] as [String: Any] }
        let d = try await call("POST", "sync", ["profile": profile, "source": source, "items": wire])
        guard let r = try? JSONDecoder().decode(SyncReply.self, from: d) else { throw AccountError.said("server") }
        return r
    }

    // MARK: wire

    private func enter(_ path: String, _ body: [String: Any]) async throws {
        var b = body
        b["device"] = device; b["name"] = name; b["platform"] = "ios"
        let d = try await call("POST", path, b, signed: false)
        guard let t = try? JSONDecoder().decode(Fresh.self, from: d) else { throw AccountError.said("server") }
        vault.token = t.token
        if path == "join" { vault.linked = true }
        keep(d)
    }
    private func ask(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws { keep(try await call(method, path, body)) }
    private func keep(_ d: Data) {
        if let s = try? JSONDecoder().decode(AccountState.self, from: d) {
            kept = Kept(at: Date(), state: s)
            vault.cache = try? JSONEncoder().encode(kept)
        } else { forget() } // {"state":"signedout"}
    }
    private func forget() { vault.token = nil; vault.cache = nil; kept = nil; elsewhere = nil }

    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil, signed: Bool = true) async throws -> Data {
        var r = URLRequest(url: base.appendingPathComponent("v1/" + path))
        r.httpMethod = method
        r.timeoutInterval = 15
        if signed {
            guard let t = vault.token else { throw AccountError.said("signedout") }
            r.setValue("Bearer " + t, forHTTPHeaderField: "Authorization")
        }
        if let b = body {
            r.httpBody = try JSONSerialization.data(withJSONObject: b)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let used = vault.token
        let d: Data, code: Int
        do { (d, code) = try await wire(r) } catch { throw AccountError.offline }
        if (200..<300).contains(code) {
            // A Wi-Fi's own login page also answers "fine".
            guard (try? JSONSerialization.jsonObject(with: d)) is [String: Any] else { throw AccountError.offline }
            return d
        }
        // Only our own words count: a proxy's error page must not sign anybody out.
        guard let p = try? JSONDecoder().decode(Problem.self, from: d) else { throw AccountError.offline }
        if p.error == "signedout", signed, vault.token == used { forget() }
        throw AccountError.said(p.error == "linked" ? "linked " + (p.email ?? "another email") : p.error)
    }
}
