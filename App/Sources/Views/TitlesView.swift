import SofalarkCore
import SwiftUI

struct PosterView: View {
    @EnvironmentObject var model: AppModel
    let kind: Kind
    @AppStorage private var group: String
    @AppStorage private var order: String
    @State private var year: Int?

    init(kind: Kind) {
        self.kind = kind
        _group = AppStorage(wrappedValue: "", "group.\(kind.rawValue)")
        _order = AppStorage(wrappedValue: "source", "order.\(kind.rawValue)")
    }

    private var groups: [SofalarkCore.Group] { model.shelves.groups[kind] ?? [] }
    private var baseList: [Entry] { model.shelves.titles(group) ?? groups.flatMap { model.shelves.byGroup[$0.id] ?? [] } }
    private func yearOf(_ e: Entry) -> Int? { Int(e.year?.prefix(4) ?? "") }
    /// A platform is chosen (not a plain group): release-year buckets make sense there.
    private var onPlatform: Bool { (model.shelves.platforms[kind] ?? []).contains { $0.id == Shelves.parts(group).group } }
    /// The recent-year buckets that actually have titles in what is shown.
    private var years: [Int] {
        guard onPlatform else { return [] }
        let have = Set(baseList.compactMap(yearOf))
        return RecentYears.list().filter(have.contains)
    }
    private var titles: [Entry] {
        var list = baseList
        if let year { list = list.filter { yearOf($0) == year } }
        switch order {
        case "name": return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case "new": return list.sorted { ($0.added ?? 0) > ($1.added ?? 0) }
        case "rating": return list.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }
        default: return list
        }
    }

    var body: some View {
        ScrollView {
            if groups.isEmpty {
                if model.loading { ProgressView().frame(maxWidth: .infinity, minHeight: 300) }
                else { EmptyPlace(title: kind == .movie ? "No movies" : "No series", text: model.problem ?? "This source has no \(kind == .movie ? "movies" : "series").") }
            } else {
                HStack {
                    GroupPick(kind: kind, all: kind == .movie ? "All movies" : "All series", chosen: $group)
                    Spacer()
                    Menu {
                        Picker("Order", selection: $order) {
                            Text("As in the source").tag("source"); Text("Newest first").tag("new"); Text("A to Z").tag("name"); Text("Best rated").tag("rating")
                        }
                    } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44) }
                    .accessibilityLabel("Order")
                }
                .padding(.horizontal, 16)
                QuickGroups(kind: kind, chosen: $group)
                InsidePlatform(chosen: $group)
                if onPlatform, !years.isEmpty { YearPick(year: $year, years: years) }
                Titles(entries: titles)
            }
        }
        .navigationTitle(kind == .movie ? "Movies" : "Series")
        .refreshable { model.refresh() }
        .navigationDestination(for: Entry.self) { DetailView(entry: $0) }
        .onChange(of: group) { _ in year = nil }
    }
}

/// The release-year buckets offered when browsing a platform. Raise `floor` over time to drop old years;
/// new years appear on their own as the clock moves forward.
enum RecentYears {
    static let floor = 2020
    static func list(now: Int = Calendar.current.component(.year, from: Date())) -> [Int] {
        guard now >= floor else { return [] }
        return Array((floor...now).reversed())
    }
}

/// A row of release years (newest first) with an "All" reset, shown while a platform is chosen.
struct YearPick: View {
    @Binding var year: Int?
    let years: [Int]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) {
                word("All", year == nil) { year = nil }
                ForEach(years, id: \.self) { y in word(String(y), year == y) { year = (year == y ? nil : y) } }
            }
            .padding(.horizontal, 20)
        }
    }
    private func word(_ name: String, _ on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(name).font(.subheadline.weight(on ? .bold : .regular)).lineLimit(1).foregroundStyle(on ? Color.lark : Color.quiet).frame(minHeight: 44)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct Titles: View {
    let entries: [Entry]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)], spacing: 16) {
            ForEach(entries) { e in
                NavigationLink(value: e) { Poster(entry: e) }.buttonStyle(.plain).contextMenu { FavouriteButton(entry: e) }
            }
        }
        .padding(16)
    }
}

struct SearchView: View {
    @EnvironmentObject var model: AppModel
    @State private var typed = ""
    @State private var found: [Entry] = []
    @State private var people: [Person] = []
    @State private var chosen: String?
    /// Nothing is called that: then it is the person that was meant.
    private var person: Person? { people.first { $0.name == chosen } ?? (found.isEmpty ? people.first : nil) }

    var body: some View {
        ScrollView {
            let live = found.filter { $0.kind == .live }, rest = found.filter { $0.kind != .live }, person = person
            if typed.isEmpty { EmptyPlace(title: "Looking for something?", text: "Search channels, movies and series by any word in the title, or by who is in them.") }
            else if found.isEmpty, people.isEmpty { EmptyPlace(title: "Nothing found", text: "No title or actor in \(model.current?.name ?? "this source") has “\(typed)” in it.") }
            if !people.isEmpty {
                Shelf("Actors") {
                    ForEach(people) { p in
                        Button { chosen = p.name == person?.name ? nil : p.name } label: { PersonChip(person: p, on: p.name == person?.name) }.buttonStyle(.plain)
                    }
                }
                .padding(.top, 12)
            }
            if let person {
                Text("With \(person.name)").font(.title3.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 12).accessibilityAddTraits(.isHeader)
                Titles(entries: person.entries)
            } else {
                if !live.isEmpty { Shelf("Channels") { ForEach(live) { ChannelCard(entry: $0) } }.padding(.top, 12) }
                if !rest.isEmpty { Titles(entries: rest) }
            }
        }
        .navigationTitle("Search")
        .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: "Titles, channels, actors")
        .autocorrectionDisabled()
        .navigationDestination(for: Entry.self) { DetailView(entry: $0) }
        .onChange(of: typed) { _ in chosen = nil }
        .task(id: typed) {
            guard !typed.isEmpty else { found = []; people = []; return }
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            let s = model.shelves, t = typed, kept = await PeopleFile.shared.kept(t)
            let r = await Task.detached(priority: .userInitiated) { (s.search.find(t, limit: 90), s.people.find(t, kept)) }.value
            guard !Task.isCancelled else { return }
            found = r.0; people = r.1
            // The names of who is in the films come from the website, a small piece at a time.
            guard s.people.hasNumbers, await PeopleFile.shared.wanted(t) else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let d = await PeopleFile.shared.fetch(t) else { return }
            let p = await Task.detached(priority: .userInitiated) { s.people.find(t, d) }.value
            if !Task.isCancelled { people = p }
        }
    }
}

struct PersonChip: View {
    let person: Person
    let on: Bool
    var body: some View {
        HStack(spacing: 8) {
            Text(person.name).font(.subheadline.weight(.semibold)).foregroundStyle(on ? Color.night : Color.white)
            Text("\(person.entries.count)").font(.footnote).foregroundStyle(on ? Color.night : Color.quiet)
        }
        .lineLimit(1).padding(.horizontal, 14).frame(minHeight: 44)
        .background(on ? Color.lark : Color.panel, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct DetailView: View {
    @EnvironmentObject var model: AppModel
    let entry: Entry
    @State private var details: Details?
    @State private var season = 1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    Color.panel.frame(width: 124, height: 186)
                        .overlay { Picture(address: entry.art, size: 186, fallback: entry.title) }
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 8) {
                        Text(entry.title).font(.title2.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                        if !facts.isEmpty { Text(facts).font(.subheadline).foregroundStyle(Color.quiet) }
                        if let g = details?.genre { Text(g).font(.footnote).foregroundStyle(Color.quiet) }
                    }
                }
                buttons
                if let p = details?.plot { Text(p).font(.body).fixedSize(horizontal: false, vertical: true) }
                if let c = details?.cast { fact("Cast", c) }
                if let d = details?.director { fact("Director", d) }
                if entry.kind == .series { episodes }
            }
            .padding(16)
        }
        .nightBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .navigationBarTrailing) { FavouriteIcon(entry: entry) } }
        .task {
            let d = await model.details(entry)
            details = d
            if let last = lastEpisode(d) { season = last.season } else { season = d.seasons.first ?? 1 }
        }
    }

    private var facts: String {
        var f: [String] = []
        if let y = entry.year ?? details?.year { f.append(y) }
        if let s = details?.seconds { let m = Int(s / 60); f.append(m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min") }
        if let r = entry.rating ?? details?.rating { f.append("rated " + String(format: "%.1f", r)) }
        return f.joined(separator: ", ")
    }
    private func fact(_ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(name).font(.footnote).foregroundStyle(Color.quiet); Text(text).font(.subheadline) }
    }
    private func lastEpisode(_ d: Details) -> Episode? {
        guard let w = model.history.watched.first(where: { $0.source == model.current?.id && $0.entry.id == entry.id }), let e = w.episode else { return nil }
        guard let here = d.episodes.first(where: { $0.id == e.id }) else { return nil }
        return w.share >= 0.95 ? d.after(here).first ?? here : here
    }
    private func place(_ id: String) -> Double { model.current.map { model.history.place($0.id, id) } ?? 0 }
    private func clock(_ s: Double) -> String { Duration.seconds(s).formatted(.time(pattern: s >= 3600 ? .hourMinuteSecond : .minuteSecond)) }

    @ViewBuilder private var buttons: some View {
        if entry.kind == .movie {
            let at = place(entry.id)
            let may = model.mayWatch(entry)
            Button { model.play(entry) } label: { Label(!may ? "Watch with Pro" : at > 0 ? "Continue from \(clock(at))" : "Play", systemImage: may ? "play.fill" : "lock.fill") }.buttonStyle(LarkButton())
            note(nil)
            if at > 0, may { Button { model.play(entry, fromStart: true) } label: { Label("Start from the beginning", systemImage: "arrow.counterclockwise") }.buttonStyle(LarkButton(strong: false)) }
        } else if let d = details, let e = lastEpisode(d) ?? d.episodes.first {
            Button { model.play(entry, e, d) } label: {
                if model.mayWatch(entry, e) { Label("\(place(e.id) > 0 ? "Continue" : "Play") season \(e.season), episode \(e.number)", systemImage: "play.fill") }
                else { Label("Watch with Pro", systemImage: "lock.fill") }
            }
            .buttonStyle(LarkButton())
            note(e)
        }
    }

    @ViewBuilder private func note(_ e: Episode?) -> some View {
        if let t = model.freeNote(entry, e) { Text(t).font(.footnote).foregroundStyle(Color.quiet).frame(maxWidth: .infinity) }
    }

    @ViewBuilder private var episodes: some View {
        if let d = details {
            if d.episodes.isEmpty { Text("No episodes were found for this series.").foregroundStyle(Color.quiet) }
            if d.seasons.count > 1 {
                Menu {
                    Picker("Season", selection: $season) { ForEach(d.seasons, id: \.self) { Text($0 == 0 ? "Specials" : "Season \($0)").tag($0) } }
                } label: {
                    HStack(spacing: 6) { Text(season == 0 ? "Specials" : "Season \(season)"); Image(systemName: "chevron.down").font(.caption.weight(.bold)) }
                        .font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(minHeight: 44).background(Color.velvet, in: Capsule())
                }
                .foregroundStyle(.white)
            }
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(d.episodes(season: season)) { e in
                    Button { model.play(entry, e, d) } label: { EpisodeRow(e: e, place: place(e.id), done: model.current.map { model.history.isDone($0.id, e.id) } ?? false, open: model.mayWatch(entry, e)) }
                        .buttonStyle(.plain)
                }
            }
        } else { ProgressView().frame(maxWidth: .infinity, minHeight: 80) }
    }
}

struct EpisodeRow: View {
    let e: Episode
    let place: Double
    let done: Bool
    var open = true
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(e.number)").font(.headline.monospacedDigit()).foregroundStyle(Color.quiet).frame(width: 30, alignment: .trailing)
            VStack(alignment: .leading, spacing: 4) {
                Text(e.title).font(.subheadline.weight(.semibold))
                if place > 0, let s = e.seconds, s > 0 { ProgressView(value: min(1, place / s)).tint(.lark) }
                if let p = e.plot { Text(p).font(.footnote).foregroundStyle(Color.quiet).lineLimit(3) }
            }
            Spacer(minLength: 0)
            Image(systemName: !open ? "lock.fill" : done ? "checkmark.circle.fill" : "play.circle").font(.title3).foregroundStyle(done || !open ? Color.quiet : Color.lark)
                .accessibilityLabel(!open ? "Needs Pro" : done ? "Seen" : "")
        }
        .frame(minHeight: 48)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

struct FavouriteIcon: View {
    @EnvironmentObject var model: AppModel
    let entry: Entry
    var body: some View {
        let on = model.isFavourite(entry)
        Button { model.toggleFavourite(entry) } label: { Image(systemName: on ? "heart.fill" : "heart") }
            .accessibilityLabel(on ? "Remove from favourites" : "Add to favourites")
    }
}
