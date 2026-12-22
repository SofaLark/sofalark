import Combine
import SofalarkCore
import StoreKit
import UIKit

/// Sofalark Pro: bought once, no subscription, on up to five of the buyer's devices at a time.
@MainActor
final class Pro: ObservableObject {
    static let id = "com.sofalark.app.pro"
    /// Pro is on: bought, and this device has one of the five places.
    @Published private(set) var owned = UserDefaults.standard.bool(forKey: "pro")
    @Published private(set) var bought = false
    @Published private(set) var devices: [Seats.Device] = []
    @Published private(set) var seat = Seats.State.active
    private let seats: Seats
    @Published private(set) var product: Product?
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
        CloudSeats.shared.onChange = { [weak self] keys, account in
            guard let self = self else { return }
            self.seats.changed(keys: keys, account: account)
            Task { await self.refresh() }
        }
        updates = Task { [weak self] in
            for await r in Transaction.updates {
                if case .verified(let t) = r { await t.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh(); await load() }
    }
    deinit { updates?.cancel() }

    func load() async {
        if product == nil { product = try? await Product.products(for: [Self.id]).first }
    }

    func refresh() async {
        var has = false
        for await r in Transaction.currentEntitlements {
            if case .verified(let t) = r, t.productID == Self.id, t.revocationDate == nil { has = true }
        }
        #if DEBUG
        if Self.fiveOthers { has = true }
        #endif
        bought = has
        if has { seats.checkIn() }
        showSeats()
    }

    private func showSeats() {
        devices = seats.devices
        seat = seats.state
        owned = bought && seat == .active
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

    var me: String { seats.me }
    func remove(_ d: Seats.Device) { seats.remove(d.id); showSeats() }
    func rename(_ d: Seats.Device, _ name: String) { seats.rename(d.id, name); showSeats() }
    func useHere() { seats.takeSeat(); showSeats() }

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

    func restore() async {
        busy = true
        defer { busy = false }
        do { try await AppStore.sync() } catch { return } // the viewer closed Apple's sign-in
        await refresh()
        if !bought { message = "This Apple Account hasn't bought Sofalark Pro." }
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
