import SwiftUI

@main
struct SofalarkApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var pro = Pro()
    @StateObject private var playback = Playback.shared
    @StateObject private var updater = Updater()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Root()
                .environmentObject(model)
                .environmentObject(pro)
                .environmentObject(playback)
                .environmentObject(updater)
                .preferredColorScheme(.dark)
                .tint(.lark)
                .onChange(of: pro.owned) { playback.smallWindow = $0; model.hasPro = $0; if $0 { model.startSync() } }
                .onAppear { playback.smallWindow = pro.owned; model.hasPro = pro.owned }
                .onChange(of: phase) { if $0 == .active { pro.lookAgain(); model.lookAgain(); model.startSync(); Task { await Shelves.renewList() }; Task { await updater.check() } } }
                .task { await updater.check() }
                .task { model.startSync() }
                // A build below the minimum can't get past this; one below the latest sees a banner it can dismiss.
                .overlay(alignment: .top) { if updater.need == .suggested { UpdateBanner().environmentObject(updater).transition(.move(edge: .top).combined(with: .opacity)) } }
                .animation(.default, value: updater.need)
                .fullScreenCover(isPresented: Binding(get: { updater.need == .required }, set: { _ in })) {
                    UpdateRequiredView().environmentObject(updater)
                }
        }
    }
}

struct Root: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var playback: Playback
    @ObservedObject private var tvs = TVs.shared
    /// Set when the person dismisses the launch "Who's watching?" prompt, so it doesn't reopen until the next launch.
    @State private var skipWho = false

    var body: some View {
        if model.sources.isEmpty { Welcome() } else {
            TabView {
                tab(HomeView(), "Home", "house.fill")
                tab(LiveView(), "Live", "tv.fill")
                tab(PosterView(kind: .movie), "Movies", "film.fill")
                tab(PosterView(kind: .series), "Series", "rectangle.stack.fill")
                tab(SearchView(), "Search", "magnifyingglass")
            }
            .sheet(item: $model.offer) { ProView(reason: $0.reason) }
            .fullScreenCover(isPresented: Binding(get: { model.canSync && model.profile == nil && !skipWho }, set: { if !$0 { skipWho = true } })) {
                NavigationStack { ProfilesView(launch: true, onSkip: { skipWho = true }) }
            }
            .alert(tvs.note ?? "", isPresented: Binding(get: { tvs.note != nil && tvs.tv == nil }, set: { if !$0 { tvs.note = nil } })) { Button("OK") { tvs.note = nil } }
        }
    }

    private func tab<V: View>(_ v: V, _ name: String, _ icon: String) -> some View {
        NavigationStack { v.nightBackground().withSettings() }
            .safeAreaInset(edge: .bottom, spacing: 0) { if let p = playback.inBar { OnTV(item: p) } else { OnOtherTV() } }
            .tabItem { Label(name, systemImage: icon) }
    }
}

/// What plays on the TV while the app is used for something else.
struct OnTV: View {
    @EnvironmentObject var playback: Playback
    let item: Playable
    var body: some View {
        HStack(spacing: 4) {
            Button { playback.showFullScreen() } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("Playing on \(playback.device)").font(.caption).foregroundStyle(Color.quiet).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityHint("Opens the player")
            Button { playback.toggle() } label: { Image(systemName: playback.paused ? "play.fill" : "pause.fill").frame(width: 48, height: 48) }
                .accessibilityLabel(playback.paused ? "Play" : "Pause")
            Button { playback.stop() } label: { Image(systemName: "stop.fill").frame(width: 48, height: 48) }
                .accessibilityLabel("Stop on the TV")
        }
        .buttonStyle(.plain)
        .padding(.leading, 16).padding(.trailing, 4)
        .background(Color.velvet)
    }
}

private struct WithSettings: ViewModifier {
    @EnvironmentObject var model: AppModel
    @State private var open = false
    func body(content: Content) -> some View {
        content
            .toolbar {
                // Everything of the source once more: channels, movies, series and the guide.
                ToolbarItem(placement: .navigationBarTrailing) {
                    if model.loading || model.readingGuide { ProgressView().accessibilityLabel("Loading the list") }
                    else { Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Refresh the list") }
                }
                ToolbarItem(placement: .navigationBarTrailing) { Button { open = true } label: { Image(systemName: "gearshape.fill") }.accessibilityLabel("Settings") }
            }
            .sheet(isPresented: $open) { SettingsView() }
    }
}
extension View { func withSettings() -> some View { modifier(WithSettings()) } }
