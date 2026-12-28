import SofalarkCore
import SwiftUI

/// The group a page shows: what is pinned first, then the platforms, then the source's own groups.
struct GroupPick: View {
    @EnvironmentObject var model: AppModel
    let kind: Kind
    let all: String
    @Binding var chosen: String
    @State private var open = false
    @State private var typed = ""
    @State private var opened: Set<String> = []

    private var platforms: [SofalarkCore.Group] { model.shelves.platforms[kind] ?? [] }
    private var groups: [SofalarkCore.Group] { model.shelves.groups[kind] ?? [] }
    private var name: String { (platforms + groups).first { $0.id == Shelves.parts(chosen).group }?.name ?? all }
    private func fits(_ g: SofalarkCore.Group) -> Bool { typed.isEmpty || g.name.localizedCaseInsensitiveContains(typed) }

    var body: some View {
        Button {
            opened = Set(Region.of(groups).filter { r in r.groups.contains { $0.id == Shelves.parts(chosen).group } }.map(\.name))
            open = true
        } label: {
            HStack(spacing: 6) {
                Text(name).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).frame(minHeight: 44)
            .background(Color.velvet, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Group: \(name)")
        .sheet(isPresented: $open) {
            NavigationStack {
                List {
                    if typed.isEmpty { choose("", all) }
                    section("Pinned", model.pinned(kind))
                    section("Platforms", platforms.filter { !model.isPinned($0) })
                    // Many groups: by the country or language they begin with. The one that is chosen lies open.
                    let regions = groups.count < 12 || !typed.isEmpty ? [] : Region.of(groups)
                    if regions.isEmpty { section(platforms.isEmpty && model.pinned(kind).isEmpty ? "" : "Groups of this source", groups.filter { !model.isPinned($0) }) }
                    ForEach(regions) { r in
                        DisclosureGroup(isExpanded: Binding(get: { opened.contains(r.name) }, set: { if $0 { opened.insert(r.name) } else { opened.remove(r.name) } })) {
                            ForEach(r.groups) { g in HStack { choose(g.id, g.name); PinButton(group: g) }.buttonStyle(.borderless) }
                        } label: { HStack { Text(r.name).font(.headline); Spacer(); Text("\(r.groups.count)").font(.footnote).foregroundStyle(Color.quiet) } }
                    }
                }
                .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a group")
                .navigationTitle("Groups").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { open = false } } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private func section(_ title: String, _ list: [SofalarkCore.Group]) -> some View {
        let shown = list.filter(fits)
        if !shown.isEmpty {
            Section {
                ForEach(shown) { g in
                    HStack {
                        choose(g.id, g.name)
                        PinButton(group: g)
                    }
                    .buttonStyle(.borderless)
                }
            } header: { Text(title) }
        }
    }
    private func choose(_ id: String, _ name: String) -> some View {
        Button { chosen = id; typed = ""; open = false } label: {
            HStack {
                Text(name).foregroundStyle(.white)
                Spacer()
                if id == chosen { Image(systemName: "checkmark").foregroundStyle(Color.lark) }
            }
            .contentShape(Rectangle())
        }
    }
}

struct Chip: View {
    let name: String
    let on: Bool
    var body: some View {
        Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
            .foregroundStyle(on ? Color.night : Color.white)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(on ? Color.lark : Color.panel, in: Capsule())
    }
}

/// With a platform chosen: the source's own groups its titles are in ("Action", "Comedy").
struct InsidePlatform: View {
    @EnvironmentObject var model: AppModel
    @Binding var chosen: String
    var body: some View {
        let p = Shelves.parts(chosen), list = model.shelves.inside[p.group] ?? []
        if list.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    word("All", p.inside == nil) { chosen = p.group }
                    ForEach(list) { g in word(g.name, p.inside == g.id) { chosen = p.group + "|" + g.id } }
                }
                .padding(.horizontal, 20)
            }
        }
    }
    private func word(_ name: String, _ on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(name).font(.subheadline.weight(on ? .bold : .regular)).lineLimit(1).foregroundStyle(on ? Color.lark : Color.quiet).frame(minHeight: 44)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct PinButton: View {
    @EnvironmentObject var model: AppModel
    let group: SofalarkCore.Group
    var body: some View {
        let on = model.isPinned(group)
        Button { model.togglePin(group) } label: { Image(systemName: on ? "pin.fill" : "pin").frame(width: 44, height: 36) }
            .foregroundStyle(on ? Color.lark : Color.quiet)
            .accessibilityLabel(on ? "Unpin \(group.name)" : "Pin \(group.name)")
    }
}

/// One tap to what is pinned and to the platforms. Not there when a source has neither.
struct QuickGroups: View {
    @EnvironmentObject var model: AppModel
    let kind: Kind
    @Binding var chosen: String
    var body: some View {
        let first = model.pinned(kind), list = first + (model.shelves.platforms[kind] ?? []).filter { !model.isPinned($0) }
        if !list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(list) { g in
                        let on = Shelves.parts(chosen).group == g.id
                        Button { chosen = on ? "" : g.id } label: { Chip(name: g.name, on: on) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .contextMenu {
                            Button { model.togglePin(g) } label: { Label(model.isPinned(g) ? "Unpin" : "Pin", systemImage: model.isPinned(g) ? "pin.slash" : "pin") }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

struct LiveView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var pro: Pro
    @AppStorage("group.live") private var group = ""
    /// "list" when that was chosen. Else the guide, as soon as there is Pro.
    @AppStorage("view.live") private var view = ""
    @State private var guide: Entry?

    private var groups: [SofalarkCore.Group] { model.shelves.groups[.live] ?? [] }
    private var channels: [Entry] {
        if let c = model.shelves.byGroup[group] { return c }
        return groups.flatMap { model.shelves.byGroup[$0.id] ?? [] }
    }

    private var grid: Bool { pro.owned && view != "list" }
    private var listOrGuide: Binding<Bool> {
        Binding(get: { grid }, set: { g in
            view = g ? "" : "list"
            if g, !pro.owned { model.offer = AppModel.Offer(reason: "The guide with all channels side by side comes with Pro.") }
        })
    }

    var body: some View {
        SwiftUI.Group {
            if groups.isEmpty {
                if model.loading { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { ScrollView { EmptyPlace(title: "No live channels", text: model.problem ?? "This source has no live channels.") } }
            } else if grid {
                TimelineView(.everyMinute) { t in
                    VStack(spacing: 0) {
                        if !model.pinned(.live).isEmpty { QuickGroups(kind: .live, chosen: $group) }
                        GuideGrid(all: channels, group: group, now: t.date) { GroupPick(kind: .live, all: "All channels", chosen: $group) }
                    }
                }
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { t in
                    List {
                        GroupPick(kind: .live, all: "All channels", chosen: $group)
                            .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        if !model.pinned(.live).isEmpty {
                            QuickGroups(kind: .live, chosen: $group)
                                .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 6, trailing: 0))
                                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        }
                        ForEach(channels) { c in
                            let l = model.listed(c)
                            ChannelRow(entry: c, now: Guide.now(l, at: t.date), next: l.first { $0.start > t.date }, at: t.date, among: channels) { guide = c }
                                .task(id: "\(model.loading || model.readingGuide)\(l.isEmpty)") { // a channel the guide knows nothing about is asked for alone, once somebody stays on it
                                    guard l.isEmpty, !model.loading, !model.readingGuide else { return }
                                    try? await Task.sleep(nanoseconds: 600_000_000)
                                    if !Task.isCancelled { model.ask(c) }
                                }
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 4))
                                .swipeActions { FavouriteButton(entry: c).tint(Color.velvet) }
                                .contextMenu { FavouriteButton(entry: c) }
                        }
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden)
                    .refreshable { model.refresh() }
                }
            }
        }
        .task(id: "\(group)\(model.loading)\(model.readingGuide)") { while !Task.isCancelled { await model.renew(group); try? await Task.sleep(nanoseconds: 60_000_000_000) } }
        .navigationTitle("Live")
        .navigationBarTitleDisplayMode(grid ? .inline : .automatic)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show as", selection: listOrGuide) { Text("List").tag(false); Text("Guide").tag(true) }.pickerStyle(.segmented).frame(width: 180)
            }
        }
        .sheet(item: $guide) { DayGuide(entry: $0) }
    }
}

struct ChannelRow: View {
    @EnvironmentObject var model: AppModel
    let entry: Entry
    let now: Programme?
    let next: Programme?
    let at: Date
    var among: [Entry] = []
    let showGuide: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button { model.play(entry, among: among) } label: {
                HStack(spacing: 12) {
                    Color.panel.frame(width: 64, height: 48)
                        .overlay { Picture(address: entry.art, size: 60, fill: false, fallback: entry.number.map(String.init) ?? String(entry.title.prefix(2))).padding(5) }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if model.isFavourite(entry) { Image(systemName: "heart.fill").font(.caption2).foregroundStyle(Color.lark) }
                        }
                        if let n = now {
                            Text(n.title).font(.footnote).foregroundStyle(Color.quiet).lineLimit(1)
                            ProgressView(value: n.progress(at: at)).tint(.lark).accessibilityHidden(true)
                        }
                        if let x = next {
                            Text("\(x.start.formatted(date: .omitted, time: .shortened)) \(x.title)").font(.caption2).foregroundStyle(Color.quiet).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Plays the channel")
            Button(action: showGuide) { Image(systemName: "calendar").frame(width: 44, height: 44) }
                .buttonStyle(.plain).foregroundStyle(Color.quiet)
                .accessibilityLabel("Guide for \(entry.title)")
        }
    }
}

/// What a channel shows today and tomorrow. Now and next are free, the rest is Pro.
struct DayGuide: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var pro: Pro
    @Environment(\.dismiss) private var dismiss
    let entry: Entry
    @State private var list: [Programme]?
    @State private var offer = false

    var body: some View {
        NavigationStack {
            List {
                if let l = list {
                    let coming = l.filter { $0.end > Date() }
                    if coming.isEmpty { Text("There is no guide for this channel.").foregroundStyle(Color.quiet).listRowBackground(Color.clear) }
                    ForEach(Array((pro.owned ? coming : Array(coming.prefix(2))).enumerated()), id: \.offset) { _, p in row(p) }
                    if !pro.owned, coming.count > 2 {
                        Button { offer = true } label: {
                            Label("See the whole day with Pro", systemImage: "lock.fill").font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        }
                        .listRowBackground(Color.velvet)
                    }
                } else { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
            }
            .scrollContentBackground(.hidden).nightBackground()
            .navigationTitle(entry.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Watch") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { model.play(entry) } } }
            }
            .task { list = await model.programmes(entry) }
            .sheet(isPresented: $offer) { ProView() }
        }
    }

    private func row(_ p: Programme) -> some View {
        let on = p.start <= Date()
        return VStack(alignment: .leading, spacing: 4) {
            Text(when(p)).font(.caption.weight(.medium)).foregroundStyle(on ? Color.lark : Color.quiet)
            Text(p.title).font(.subheadline.weight(.semibold))
            if let t = p.text { Text(t).font(.footnote).foregroundStyle(Color.quiet).lineLimit(4) }
        }
        .padding(.vertical, 4)
        .listRowBackground(on ? Color.panel : Color.clear)
    }
    private func when(_ p: Programme) -> String {
        let time = "\(p.start.formatted(date: .omitted, time: .shortened)) to \(p.end.formatted(date: .omitted, time: .shortened))"
        if p.start <= Date() { return "On now, until \(p.end.formatted(date: .omitted, time: .shortened))" }
        return Calendar.current.isDateInToday(p.start) ? time : "\(p.start.formatted(.dateTime.weekday(.wide))), \(time)"
    }
}
