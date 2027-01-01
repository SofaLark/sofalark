import Combine
import SofalarkCore
import StoreKit
import UIKit

/// Where the sign-in server lives. Empty: the app has no sign-in and shows nothing about it.
enum SignIn {
    static let address = "https://sofalark-accounts.owenhouligan.workers.dev"
    static var url: URL? {
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--signin"), i + 1 < CommandLine.arguments.count { return URL(string: CommandLine.arguments[i + 1]) }
        #endif
        return address.isEmpty ? nil : URL(string: address)
    }
}

/// Sofalark Pro: bought once, no subscription, on up to five devices at a time.
/// Without a sign-in the list of devices is in the buyer's iCloud (Seats); with one it is on our server (Account).
@MainActor
final class Pro: ObservableObject {
    static let id = "com.sofalark.app.pro"
    /// One more device on the account. Can be bought again and again, so it is kept by our server and not by the App Store.
    static let screenID = "com.sofalark.app.screen"
    /// Pro is on: bought (or signed in with the buyer's email), and this device has one of the five places.
    @Published private(set) var owned = UserDefaults.standard.bool(forKey: "pro")
    @Published private(set) var bought = false
    @Published private(set) var devices: [Seats.Device] = []
    @Published private(set) var seat = Seats.State.active
    private let seats: Seats
    private let account: Account?
    /// How the sign-in stands. nil: not signed in.
    @Published private(set) var signIn: AccountState?
    /// The purchase on this phone is used with this other email.
    @Published private(set) var elsewhere: String?
    private var receipt: String?
    @Published private(set) var product: Product?
    @Published private(set) var screen: Product?
    @Published private(set) var busy = false
    @Published var message: String?
    private var updates: Task<Void, Never>?

    init() {
        #if DEBUG
        let store: SeatStore = Self.fiveOthers ? FiveOthers() : CloudSeats.shared
        #else
        let store: SeatStore = CloudSeats.shared
        #endif
        seats = Seats(store: store, me: Self.deviceID, name: UIDevice.current.name,
                      wasRemoved: { UserDefaults.standard.bool(forKey: "seat.removed") },
                      setRemoved: { UserDefaults.standard.set($0, forKey: "seat.removed") })
        account = SignIn.url.map { Account(base: $0, device: Self.deviceID, name: UIDevice.current.name, vault: Vault()) { r in
            let (d, a) = try await WebFetcher.session.data(for: r)
            return (d, (a as? HTTPURLResponse)?.statusCode ?? 0)
        } }
        CloudSeats.shared.onChange = { [weak self] keys, account in
            guard let self = self else { return }
            self.seats.changed(keys: keys, account: account)
            Task { await self.refresh() }
        }
        updates = Task { [weak self] in
            for await r in Transaction.updates {
                if case .verified(let t) = r, t.productID != Self.screenID { await t.finish() }
                await self?.refresh() // delivers screens too
            }
        }
        Task { await refresh(); await load() }
    }
    deinit { updates?.cancel() }

    func load() async {
        if product == nil { product = try? await Product.products(for: [Self.id]).first }
        if screen == nil, account != nil { screen = try? await Product.products(for: [Self.screenID]).first }
    }

    /// iOS keeps an app for days: a phone that was taken off the list notices when Sofalark is opened again.
    func lookAgain() {
        guard Date().timeIntervalSince(looked) > 3600 else { return }
        Task { await refresh() }
    }
    private var looked = Date()

    func refresh() async {
        looked = Date()
        var has = false, proof: String?
        #if DEBUG
        let ask = !Self.fiveOthers // the test shop took 93 s to answer on a slow Mac
        if Self.fiveOthers { has = true }
        #else
        let ask = true
        #endif
        if ask {
            for await r in Transaction.currentEntitlements {
                if case .verified(let t) = r, t.productID == Self.id, t.revocationDate == nil { has = true; proof = r.jwsRepresentation }
            }
        }
        bought = has
        receipt = proof
        showSeats() // what is known already, before anybody is asked
        await account?.refresh(receipt: proof)
        if ask { await deliverScreens() }
        if has, account?.signedIn != true { seats.checkIn() }
        showSeats()
    }

    private func showSeats() {
        signIn = account?.state
        elsewhere = account?.elsewhere
        if let a = account, let s = signIn, s.state != .nopro || !bought {
            devices = s.devices.map { Seats.Device(id: $0.id, name: $0.name, added: Date(timeIntervalSince1970: $0.added / 1000), seen: Date(timeIntervalSince1970: $0.seen / 1000)) }
            seat = s.state == .full ? .full : s.state == .removed ? .removed : .active
            owned = a.allows(bought: bought)
        } else {
            devices = seats.devices
            seat = seats.state
            owned = bought && seat == .active
        }
        #if DEBUG
        if CommandLine.arguments.contains("--pro") { owned = true } // for the pictures of the screens
        #endif
        UserDefaults.standard.set(owned, forKey: "pro")
    }

    #if DEBUG
    /// For the test that walks through the screens: Pro is bought and in use on five other devices.
    private static let fiveOthers = CommandLine.arguments.contains("--five-others")
    private final class FiveOthers: SeatStore {
        private var d: [String: Data] = [:]
        init() {
            for (i, n) in ["Living room", "iPhone", "iPhone (2)", "Kitchen", "Old iPhone"].enumerated() {
                let at = Date().addingTimeInterval(Double(i - 9) * 86_400 * 7)
                d["device.\(i)"] = try? JSONEncoder().encode(Seats.Device(id: "\(i)", name: n, added: at, seen: at))
            }
        }
        func all() -> [String: Data] { d }
        func set(_ key: String, _ value: Data?) { d[key] = value }
    }
    #endif

    // MARK: devices

    /// The list comes from the server and not from iCloud.
    var shared: Bool { signIn.map { $0.state != .nopro || !bought } ?? false }
    var me: String { shared ? signIn?.devices.first { $0.me }?.id ?? "" : seats.me }
    var canSignIn: Bool { account != nil }
    /// Places in use, by everybody.
    var used: Int { shared ? signIn?.used ?? devices.count : devices.count }
    /// Places there are: five, and the screens that were added.
    var limit: Int { shared ? signIn?.limit ?? Seats.limit : Seats.limit }
    /// Who shares their Pro with this phone, partly hidden.
    var sharedBy: String? { signIn?.plan }
    func person(_ d: Seats.Device) -> String? { signIn?.devices.first { $0.id == d.id }?.who }
    /// Changing another device needs a code from the email first, on phones signed in before 1.4.
    func needsCode(_ d: Seats.Device) -> Bool { shared && d.id != me && signIn?.manage != true }

    func remove(_ d: Seats.Device) { change { try await $0.remove(d.id) } orCloud: { $0.remove(d.id) } }
    func rename(_ d: Seats.Device, _ name: String) { change { try await $0.rename(d.id, name) } orCloud: { $0.rename(d.id, name) } }
    func useHere() { change { try await $0.useHere() } orCloud: { $0.takeSeat() } }
    private func change(_ there: @escaping (Account) async throws -> Void, orCloud here: (Seats) -> Void) {
        guard shared else { here(seats); showSeats(); return }
        Task { message = await run(there) }
    }

    // MARK: sign-in

    /// Does something with the account and shows how things stand after it. Returns what went wrong, in words.
    private func run(_ work: (Account) async throws -> Void) async -> String? {
        guard let a = account else { return nil }
        busy = true
        defer { busy = false; showSeats() }
        do { try await work(a); return nil } catch { return error.localizedDescription }
    }
    func sendCode(to email: String) async -> String? { await run { try await $0.sendCode(to: email) } }
    func signIn(email: String, code: String) async -> String? {
        let r = receipt
        return await run { try await $0.signIn(email: email, code: code, receipt: r) }
    }
    func moveHere() async -> String? {
        guard let r = receipt else { return nil }
        return await run { try await $0.move(receipt: r) }
    }
    func sendManageCode() async -> String? { await run { try await $0.sendManageCode() } }
    func manage(code: String) async -> String? { await run { try await $0.manage(code: code) } }
    func add(member email: String) async -> String? { await run { try await $0.add(member: email) } }
    func remove(member id: String) async -> String? { await run { try await $0.remove(member: id) } }
    func join() async -> String? { await run { try await $0.join() } }
    func leave() async -> String? { await run { try await $0.leave() } }
    func signOut() async -> String? { await run { try await $0.signOut() } }
    func deleteSignIn() async -> String? {
        let why = await run { try await $0.delete() }
        if why == nil { await refresh() }
        return why
    }

    /// Kept in the Keychain, apart from the passwords: a reinstalled app is still the same device.
    private static let deviceID: String = {
        if let id = Keychain.get("id", in: "sofalark.device") { return id }
        let id = UUID().uuidString
        Keychain.set("id", id, in: "sofalark.device")
        return id
    }()

    func buy() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        await load()
        guard let p = product else { message = "The App Store didn't answer. Check your connection and try again."; return }
        do {
            switch try await p.purchase() {
            case .success(.verified(let t)): await t.finish(); await refresh()
            case .success(.unverified): message = "The App Store couldn't confirm this purchase. You can use Restore purchase to try again."
            case .pending: message = "Your purchase is waiting for approval. Pro turns on by itself once it's approved."
            case .userCancelled: break
            @unknown default: break
            }
        } catch { message = error.localizedDescription }
    }

    // MARK: extra screens

    /// For the buyer only: whoever Pro is shared with uses the buyer's screens.
    var mayAddScreens: Bool { account != nil && owned && sharedBy == nil }
    /// What this many screens cost, in the App Store's own words.
    func price(of n: Int) -> String? { screen.map { ($0.price * Decimal(n)).formatted($0.priceFormatStyle) } }

    /// True when they are on the account.
    func buyScreens(_ n: Int) async -> Bool {
        guard !busy, let a = account, a.signedIn else { return false }
        busy = true; message = nil
        defer { busy = false }
        await load()
        guard let p = screen else { message = "The App Store didn't answer. Check your connection and try again."; return false }
        do {
            switch try await p.purchase(options: [.quantity(n)]) {
            case .success(let r):
                guard case .verified = r else { message = "The App Store couldn't confirm this purchase. You haven't been given the screens yet; write to support@sofalark.com if you were charged."; return false }
                let done = await deliver(r)
                if !done { message = message ?? "You've paid, but Sofalark's sign-in can't be reached right now. The screens are added by themselves the next time you open Sofalark with a connection." }
                return done
            case .pending: message = "Your purchase is waiting for approval. The screens are added by themselves once it's approved."
            case .userCancelled: break
            @unknown default: break
            }
        } catch { message = error.localizedDescription }
        return false
    }
    /// Screens that were paid for and aren't on the account yet: bought without a connection, or approved by a parent later.
    private func deliverScreens() async {
        guard account?.signedIn == true else { return }
        for await r in Transaction.unfinished { if case .verified(let t) = r, t.productID == Self.screenID { _ = await deliver(r) } }
    }
    /// The App Store counts them as delivered only after our server has them. Until then it keeps showing them to us.
    private func deliver(_ r: VerificationResult<Transaction>) async -> Bool {
        guard case .verified(let t) = r, let a = account else { return false }
        do { try await a.addScreens(r.jwsRepresentation) } catch AccountError.said(let why) where why == "refunded" || why.hasPrefix("linked") {
            await t.finish() // used already, or the money went back
            message = why == "refunded" ? "The App Store refunded these screens." : "These screens are already used with another email."
            return false
        } catch { return false }
        await t.finish()
        showSeats()
        return true
    }

    func restore() async {
        busy = true
        defer { busy = false }
        do { try await AppStore.sync() } catch { return } // the viewer closed Apple's sign-in
        await refresh()
        if !bought { message = "This Apple Account hasn't bought Sofalark Pro." }
    }
}

/// The sign-in's key in the Keychain; the mark for the buyer's other phones in iCloud.
@MainActor final class Vault: AccountVault {
    private static let mark = "account.linked"
    var token: String? {
        get { Keychain.get("token", in: "sofalark.account") }
        set { Keychain.set("token", newValue, in: "sofalark.account") }
    }
    var cache: Data? {
        get { UserDefaults.standard.data(forKey: "account") }
        set { UserDefaults.standard.set(newValue, forKey: "account") }
    }
    var linked: Bool {
        get { NSUbiquitousKeyValueStore.default.bool(forKey: Self.mark) }
        set { NSUbiquitousKeyValueStore.default.set(newValue, forKey: Self.mark); NSUbiquitousKeyValueStore.default.synchronize() }
    }
}

/// The buyer's own iCloud (its small key-value store). Nothing goes to us. Without iCloud the list stays on this device.
final class CloudSeats: SeatStore {
    static let shared = CloudSeats()
    var onChange: (([String], Bool) -> Void)?
    private let store = NSUbiquitousKeyValueStore.default
    private init() {
        _ = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main) { [weak self] n in
            let keys = n.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            let why = n.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            self?.onChange?(keys, why == NSUbiquitousKeyValueStoreAccountChange)
        }
        store.synchronize()
    }
    func all() -> [String: Data] { store.dictionaryRepresentation.compactMapValues { $0 as? Data } }
    func set(_ key: String, _ value: Data?) {
        if let v = value { store.set(v, forKey: key) } else { store.removeObject(forKey: key) }
        store.synchronize()
    }
}
