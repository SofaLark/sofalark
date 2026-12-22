import SofalarkCore
import SwiftUI

/// Remembers the chosen group of one page.
struct GroupPick: View {
    let groups: [SofalarkCore.Group]
    let all: String
    @Binding var chosen: String
    @State private var open = false
    @State private var typed = ""
    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 6) {
                Text(groups.first { $0.id == chosen }?.name ?? all).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).frame(minHeight: 44)
            .background(Color.velvet, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Group: \(groups.first { $0.id == chosen }?.name ?? all)")
        .sheet(isPresented: $open) {
            NavigationStack {
                List {
                    if typed.isEmpty { row("", all) }
                    ForEach(groups.filter { typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) }) { row($0.id, $0.name) }
                }
                .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a group")
                .navigationTitle("Groups").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { open = false } } }
            }
            .presentationDetents([.medium, .large])
        }
    }
    private func row(_ id: String, _ name: String) -> some View {
        Button { chosen = id; typed = ""; open = false } label: {
            HStack { Text(name).foregroundStyle(.white); Spacer(); if id == chosen { Image(systemName: "checkmark") } }
        }
    }
}

struct LiveView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("group.live") private var group = ""
    @State private var guide: Entry?

    private var groups: [SofalarkCore.Group] { model.shelves.groups[.live] ?? [] }
    private var channels: [Entry] {
        if let c = model.shelves.byGroup[group], groups.contains(where: { $0.id == group }) { return c }
        return groups.flatMap { model.shelves.byGroup[$0.id] ?? [] }
    }

    var body: some View {
        SwiftUI.Group {
            if groups.isEmpty {
                if model.loading { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { ScrollView { EmptyPlace(title: "No live channels", text: model.problem ?? "This source has no live channels.") } }
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { t in
                    List {
                        GroupPick(groups: groups, all: "All channels", chosen: $group)
                            .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        ForEach(channels) { c in
                            ChannelRow(entry: c, now: model.guide.now(c, at: t.date), next: model.guide.next(c, at: t.date), at: t.date) { guide = c }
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
        .navigationTitle("Live")
        .sheet(item: $guide) { DayGuide(entry: $0) }
    }
}

struct ChannelRow: View {
    @EnvironmentObject var model: AppModel
    let entry: Entry
    let now: Programme?
    let next: Programme?
    let at: Date
    let showGuide: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button { model.play(entry) } label: {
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
