import SwiftUI
import UIKit

/// Checks on launch whether this build is too old. The server (GET /v1/version) says the minimum and latest build for iOS;
/// below the minimum the app shows a screen it can't get past, below the latest a banner it can wave away. It always fails
/// open: if the server can't be reached, or the answer can't be read, nothing is shown and the app carries on as normal.
@MainActor
final class Updater: ObservableObject {
    enum Need: Equatable { case none, suggested, required }
    @Published private(set) var need: Need = .none
    private(set) var storeURL: URL?

    /// This build's number (CFBundleVersion). If it can't be read, it counts as newest, so an odd build is never locked out.
    private let build = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? .max
    private static let dismissedKey = "update.suggested.dismissed"
    /// The newest build the server last named, remembered so a dismissal works without another request.
    private var seenLatest = 0

    private struct Policy: Decodable { let min: Int; let latest: Int; let url: String }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8     // short: the launch check shouldn't hang
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    private var checking = false

    func check() async {
        guard !checking, let url = versionURL else { return }
        checking = true
        defer { checking = false }
        guard let p = try? await fetch(url) else { return } // fail open on any error
        storeURL = URL(string: p.url)
        seenLatest = p.latest
        if build < p.min {
            need = .required
        } else if build < p.latest && UserDefaults.standard.integer(forKey: Self.dismissedKey) < p.latest {
            if need != .required { need = .suggested }
        } else if need != .required {
            need = .none
        }
    }

    private func fetch(_ url: URL) async throws -> Policy {
        let (d, r) = try await Self.session.data(from: url)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Policy.self, from: d)
    }

    /// Honours the DEBUG --signin override, so a test server answers too.
    private var versionURL: URL? {
        guard let base = SignIn.url, var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        c.path = "/v1/version"
        c.queryItems = [URLQueryItem(name: "platform", value: "ios")]
        return c.url
    }

    func openStore() {
        guard let u = storeURL else { return }
        UIApplication.shared.open(u)
    }

    /// A suggested update the person waved away: don't raise it again until a newer version ships.
    func dismissSuggested() {
        if seenLatest > 0 { UserDefaults.standard.set(seenLatest, forKey: Self.dismissedKey) }
        need = .none
    }
}

/// The full-screen block for a build below the minimum. No way past it but the App Store.
struct UpdateRequiredView: View {
    @EnvironmentObject var updater: Updater
    var body: some View {
        EmptyPlace(title: "Time to update Sofalark",
                   text: "This version is out of date and a few things have stopped working. Update to the latest Sofalark to keep watching.") {
            Button("Update now") { updater.openStore() }.buttonStyle(LarkButton())
        }
        .frame(maxHeight: .infinity)
        .nightBackground()
        .interactiveDismissDisabled()
    }
}

/// The gentle nudge for a build below the latest: a card at the top that can be waved away.
struct UpdateBanner: View {
    @EnvironmentObject var updater: Updater
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(Color.lark)
            VStack(alignment: .leading, spacing: 1) {
                Text("A new version is available").font(.subheadline.weight(.semibold))
                Text("Update for the latest fixes").font(.caption).foregroundStyle(Color.quiet)
            }
            Spacer(minLength: 8)
            Button("Update") { updater.openStore() }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.night)
                .padding(.horizontal, 14).padding(.vertical, 7).background(Color.lark, in: Capsule())
            Button { updater.dismissSuggested() } label: { Image(systemName: "xmark").font(.subheadline.weight(.bold)) }
                .foregroundStyle(Color.quiet).accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color.velvet, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 12)
        .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
    }
}
