import Combine
import StoreKit

/// Sofalark Pro: bought once, no subscription.
@MainActor
final class Pro: ObservableObject {
    static let id = "com.sofalark.app.pro"
    @Published private(set) var owned = UserDefaults.standard.bool(forKey: "pro")
    @Published private(set) var product: Product?
    @Published private(set) var busy = false
    @Published var message: String?
    private var updates: Task<Void, Never>?

    init() {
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
        owned = has
        UserDefaults.standard.set(has, forKey: "pro")
    }

    func buy() async {
        await load()
        guard let p = product else { message = "The App Store didn't answer. Check your connection and try again."; return }
        busy = true
        defer { busy = false }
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
        if !owned { message = "This Apple Account hasn't bought Sofalark Pro." }
    }
}
