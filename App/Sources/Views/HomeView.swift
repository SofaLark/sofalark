import SofalarkCore
import SwiftUI

struct HomeView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if let p = model.problem { Problem(text: p) }
                let watching = model.watching
                if !watching.isEmpty {
                    Shelf("Continue watching") {
                        ForEach(watching) { w in WatchingCard(w: w) }
                    }
                }
                let channels = unique(model.favourites([.live]) + model.recentChannels)
                if !channels.isEmpty { Shelf("Your channels") { ForEach(channels) { ChannelCard(entry: $0) } } }
                let favourites = model.favourites([.movie, .series])
                if !favourites.isEmpty { Shelf("Favourites") { posters(favourites) } }
                ForEach(model.pinned(.live)) { g in Shelf(g.name) { ForEach(some(g)) { ChannelCard(entry: $0) } } }
                ForEach(model.pinned(.movie)) { g in Shelf(g.name + ": movies") { posters(some(g)) } }
                ForEach(model.pinned(.series)) { g in Shelf(g.name + ": series") { posters(some(g)) } }
                if let m = model.shelves.newest[.movie], !m.isEmpty { Shelf("New movies") { posters(m) } }
                if let s = model.shelves.newest[.series], !s.isEmpty { Shelf("New episodes") { posters(s) } }

                if model.shelves.empty {
                    if model.loading { ProgressView("Loading \(model.current?.name ?? "")…").frame(maxWidth: .infinity, minHeight: 260) }
                } else if watching.isEmpty, channels.isEmpty, favourites.isEmpty, (model.shelves.newest[.movie] ?? []).isEmpty {
                    EmptyPlace(title: "Get comfortable", text: "What you watch and mark as a favourite shows up here. Start with Live, Movies or Series below.")
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle(model.activeProfileName.map { "Welcome, \($0)" } ?? model.current?.name ?? "Sofalark")
        .refreshable { model.refresh() }
        .navigationDestination(for: Entry.self) { DetailView(entry: $0) }
        .toolbar {
            if model.sources.count > 1 {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        ForEach(model.sources) { s in
                            Button { model.select(s) } label: { if s.id == model.current?.id { Label(s.name, systemImage: "checkmark") } else { Text(s.name) } }
                        }
                    } label: { Image(systemName: "square.stack.3d.up.fill") }
                    .accessibilityLabel("Choose a source")
                }
            }
        }
    }

    private func some(_ g: SofalarkCore.Group) -> [Entry] { Array((model.shelves.byGroup[g.id] ?? []).prefix(30)) }
    private func posters(_ e: [Entry]) -> some View {
        ForEach(e) { x in
            NavigationLink(value: x) { Poster(entry: x).frame(width: 112) }.buttonStyle(.plain)
        }
    }
    private func unique(_ e: [Entry]) -> [Entry] { var seen = Set<String>(); return e.filter { seen.insert($0.id).inserted } }
}

struct Problem: View {
    @EnvironmentObject var model: AppModel
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text).font(.subheadline)
            Button("Try again") { model.refresh() }.font(.subheadline.weight(.semibold))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 16)
    }
}

struct Shelf<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.weight(.bold)).padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) { LazyHStack(alignment: .top, spacing: 12) { content }.padding(.horizontal, 16) }
        }
    }
}

struct Poster: View {
    @EnvironmentObject var model: AppModel
    let entry: Entry
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.panel
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay { Picture(address: entry.art, size: 190, fallback: entry.title) }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    if model.isFavourite(entry) { Image(systemName: "heart.fill").font(.caption).padding(6).background(Color.night.opacity(0.8), in: Circle()).foregroundStyle(Color.lark).padding(5) }
                }
            Text(entry.title).font(.caption.weight(.medium)).lineLimit(2, reservesSpace: true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct WatchingCard: View {
    @EnvironmentObject var model: AppModel
    let w: History.Watched
    var body: some View {
        Button { Task { await model.resume(w) } } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.panel.frame(width: 208, height: 117)
                    .overlay { Picture(address: w.episode?.art ?? w.entry.art, size: 312, fallback: w.entry.title) }
                    .overlay(alignment: .bottom) {
                        GeometryReader { g in Rectangle().fill(Color.lark).frame(width: g.size.width * w.share) }.frame(height: 4).background(.black.opacity(0.5))
                    }
                    .overlay { Image(systemName: "play.circle.fill").font(.system(size: 38)).foregroundStyle(.white).shadow(radius: 6) }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                Text(w.entry.title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(line).font(.caption).foregroundStyle(Color.quiet).lineLimit(1)
            }
            .frame(width: 208)
        }
        .buttonStyle(.plain)
        .contextMenu { Button(role: .destructive) { model.forget(w) } label: { Label("Remove from this list", systemImage: "xmark") } }
    }
    private var line: String {
        let left = max(1, Int((w.length - w.seconds) / 60))
        guard let e = w.episode else { return "\(left) min left" }
        return w.share >= 0.95 ? "Next after S\(e.season) E\(e.number)" : "S\(e.season) E\(e.number), \(left) min left"
    }
}

struct ChannelCard: View {
    @EnvironmentObject var model: AppModel
    let entry: Entry
    var body: some View {
        Button { model.play(entry) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.panel.frame(width: 132, height: 74)
                    .overlay { Picture(address: entry.art, size: 110, fill: false, fallback: entry.title).padding(10) }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                Text(entry.title).font(.caption.weight(.medium)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 60)) { t in
                    Text(model.guide.now(entry, at: t.date)?.title ?? " ").font(.caption2).foregroundStyle(Color.quiet).lineLimit(1)
                }
            }
            .frame(width: 132)
        }
        .buttonStyle(.plain)
        .contextMenu { FavouriteButton(entry: entry) }
    }
}

struct FavouriteButton: View {
    @EnvironmentObject var model: AppModel
    let entry: Entry
    var body: some View {
        let on = model.isFavourite(entry)
        Button { model.toggleFavourite(entry) } label: { Label(on ? "Remove from favourites" : "Add to favourites", systemImage: on ? "heart.slash" : "heart") }
    }
}
