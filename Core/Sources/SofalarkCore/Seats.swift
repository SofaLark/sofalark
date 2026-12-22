import Foundation

/// Where the list of devices is kept: iCloud's small shared store in the app, a dictionary in the tests.
public protocol SeatStore: AnyObject {
    func all() -> [String: Data]
    func set(_ key: String, _ value: Data?)
}

/// Pro works on up to five devices at a time. Every device keeps its own entry in the buyer's iCloud, so two devices that sign
/// up at the same moment don't overwrite each other. If more than five got in, the ones that came first stay.
public final class Seats {
    public struct Device: Codable, Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var added: Date
        public var seen: Date
        public init(id: String, name: String, added: Date, seen: Date) { self.id = id; self.name = name; self.added = added; self.seen = seen }
    }
    public enum State: Equatable, Sendable {
        case active
        /// Five other devices were first.
        case full
        /// Taken off the list from another device.
        case removed
    }
    public static let limit = 5
    private static let prefix = "device."

    private let store: SeatStore
    public let me: String
    private let name: String
    /// Remembered on this device: it was taken off the list and must not put itself back.
    private let wasRemoved: () -> Bool
    private let setRemoved: (Bool) -> Void

    public init(store: SeatStore, me: String, name: String, wasRemoved: @escaping () -> Bool, setRemoved: @escaping (Bool) -> Void) {
        self.store = store; self.me = me; self.name = name; self.wasRemoved = wasRemoved; self.setRemoved = setRemoved
    }

    /// First come first.
    public var devices: [Device] {
        store.all().filter { $0.key.hasPrefix(Self.prefix) }.values.compactMap { try? JSONDecoder().decode(Device.self, from: $0) }
            .sorted { ($0.added, $0.id) < ($1.added, $1.id) }
    }
    public var state: State {
        if wasRemoved() { return .removed }
        let d = devices
        // Not on the list though there is room: the list can't be kept here. Someone who paid is never locked out for that.
        guard let i = d.firstIndex(where: { $0.id == me }) else { return d.count < Self.limit ? .active : .full }
        return i < Self.limit ? .active : .full
    }
    public var free: Int { max(0, Self.limit - devices.count) }

    /// On every start of the app, once Pro is there.
    public func checkIn(now: Date = Date()) {
        guard !wasRemoved() else { return }
        if var d = devices.first(where: { $0.id == me }) {
            if now.timeIntervalSince(d.seen) > 86_400 { d.seen = now; write(d) }
        } else if free > 0 { write(Device(id: me, name: freeName, added: now, seen: now)) }
    }

    /// iCloud reports changes made by other devices.
    public func changed(keys: [String], account: Bool, now: Date = Date()) {
        if account { setRemoved(false); checkIn(now: now); return } // someone else's iCloud: a new list
        if keys.contains(Self.prefix + me), store.all()[Self.prefix + me] == nil { setRemoved(true) }
        // Signed up before iCloud had answered, and there are five older ones: give the place back.
        if let i = devices.firstIndex(where: { $0.id == me }), i >= Self.limit { store.set(Self.prefix + me, nil) }
    }

    /// Taking another device off while Pro isn't on here means: put this one in its place.
    public func remove(_ id: String) {
        let waiting = state != .active
        store.set(Self.prefix + id, nil)
        if id == me { setRemoved(true) } else if waiting { takeSeat() }
    }
    public func rename(_ id: String, _ name: String) {
        guard var d = devices.first(where: { $0.id == id }) else { return }
        d.name = name
        write(d)
    }
    /// The viewer asks for a place for this device. False when all are taken.
    @discardableResult
    public func takeSeat(now: Date = Date()) -> Bool {
        if state == .active, devices.contains(where: { $0.id == me }) { return true }
        guard free > 0 else { return false }
        setRemoved(false)
        store.set(Self.prefix + me, nil)
        write(Device(id: me, name: freeName, added: now, seen: now))
        return true
    }
    /// iOS calls every phone just "iPhone": the second one becomes "iPhone (2)".
    private var freeName: String {
        let taken = Set(devices.filter { $0.id != me }.map(\.name))
        return ([name] + (2...Self.limit + 1).map { "\(name) (\($0))" }).first { !taken.contains($0) } ?? name
    }
    private func write(_ d: Device) { store.set(Self.prefix + d.id, try? JSONEncoder().encode(d)) }
}
